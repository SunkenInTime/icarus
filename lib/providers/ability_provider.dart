import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';

import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus/strategy/remote_page_merge.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/action_history_models.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:uuid/uuid.dart';

final abilityProvider =
    NotifierProvider<AbilityProvider, List<PlacedAbility>>(AbilityProvider.new);

class AbilitySnapshot {
  final String id;
  final List<PlacedAbility> snapshot;

  AbilitySnapshot({required this.id, required this.snapshot});
}

class AbilityProvider extends Notifier<List<PlacedAbility>> {
  List<PlacedAbility> poppedAbility = [];
  final Map<String, ActionObjectState> _pendingEditBefore = {};

  /// Copies [duplicateAbilityAt] made for a Ctrl-drag that has not dropped.
  final Set<String> _draggedCopies = {};
  List<AbilitySnapshot> snapshots = [];
  static const _uuid = Uuid();

  @override
  List<PlacedAbility> build() {
    return [];
  }

  void addAbility(PlacedAbility placedAbility) {
    if (!ref.canEditPages) return;
    final action = UserAction(
        type: ActionType.addition,
        id: placedAbility.id,
        group: ActionGroup.ability,
        objectDelta: ObjectHistoryDelta(
          after: ActionObjectState.ability(placedAbility),
        ));
    ref.read(actionProvider.notifier).addAction(action);

    state = [...state, placedAbility];
  }

  void removeAbilityAsAction(String id) {
    if (!ref.canEditPages) return;
    final droppedCopy = _draggedCopies.remove(id);
    final index = PlacedWidget.getIndexByID(id, state);
    if (index < 0) return;

    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.deletion,
            id: id,
            group: ActionGroup.ability,
            objectDelta: ObjectHistoryDelta(
              before: ActionObjectState.ability(state[index]),
            ),
          ),
        );
    removeAbility(id);
    _joinDroppedCopy(droppedCopy, id);
  }

  /// A dropped Ctrl-drag copy undoes in one step with the drop.
  void _joinDroppedCopy(bool droppedCopy, String id) {
    if (droppedCopy) ref.read(actionProvider.notifier).joinToAddition(id);
  }

  void updatePosition(Offset position, String id) {
    if (!ref.canEditPages) return;
    // Taken on every drop, so a copy undone mid-drag leaves no marker for a
    // later move to find.
    final droppedCopy = _draggedCopies.remove(id);
    final newState = [...state];

    final index = PlacedWidget.getIndexByID(id, newState);

    if (index < 0) return;

    final ability = newState[index];
    final before = ActionObjectState.ability(ability);

    final coordinateSystem = CoordinateSystem.instance;
    final mapState = ref.read(mapProvider);
    final mapScale = Maps.mapScale[mapState.currentMap] ?? 1.0;

    final anchor = storedAbilityAnchor(
      ability: ability.data.abilityData!,
      mapScale: mapScale,
    );

    if (coordinateSystem.isAnchorOutOfBounds(position, anchor)) {
      removeAbilityAsAction(id);
      _joinDroppedCopy(droppedCopy, id);
      return;
    }

    newState[index].updatePosition(position);

    final temp = newState.removeAt(index);

    final action = UserAction(
      type: ActionType.edit,
      id: id,
      group: ActionGroup.ability,
      objectDelta: ObjectHistoryDelta(
        before: before,
        after: ActionObjectState.ability(temp),
      ),
    );
    ref.read(actionProvider.notifier).addAction(action);

    state = [...newState, temp];
    _joinDroppedCopy(droppedCopy, id);
  }

  String? duplicateAbilityAt({
    required String sourceId,
    required Offset position,
  }) {
    if (!ref.canEditPages) return null;
    final sourceIndex = PlacedWidget.getIndexByID(sourceId, state);
    if (sourceIndex < 0) return null;

    final sourceAbility = state[sourceIndex];
    final coordinateSystem = CoordinateSystem.instance;
    final mapState = ref.read(mapProvider);
    final mapScale = Maps.mapScale[mapState.currentMap] ?? 1.0;
    final anchor = storedAbilityAnchor(
      ability: sourceAbility.data.abilityData!,
      mapScale: mapScale,
    );

    if (coordinateSystem.isAnchorOutOfBounds(position, anchor)) return null;

    final duplicatedAbility = sourceAbility.copyWith(
      id: _uuid.v4(),
      position: position,
    );
    addAbility(duplicatedAbility);
    _draggedCopies.add(duplicatedAbility.id);
    // The drag that made the copy moves the copy: hold it like the source.
    ref
        .read(editorPointersProvider.notifier)
        .holdAlongside(sourceId, duplicatedAbility.id);
    return duplicatedAbility.id;
  }

  void updateRotation(int index, double rotation, double length) {
    updateGeometry(index, rotation: rotation, length: length);
  }

  void updateGeometry(
    int index, {
    double? rotation,
    double? length,
    List<double>? armLengthsMeters,
  }) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final before = _pendingEditBefore.remove(newState[index].id) ??
        ActionObjectState.ability(newState[index]);
    newState[index].updateGeometry(
      newRotation: rotation,
      newLength: length,
      newArmLengthsMeters: armLengthsMeters,
    );
    final action = UserAction(
      type: ActionType.edit,
      id: newState[index].id,
      group: ActionGroup.ability,
      objectDelta: ObjectHistoryDelta(
        before: before,
        after: ActionObjectState.ability(newState[index]),
      ),
    );
    ref.read(actionProvider.notifier).addAction(action);
    state = newState;
  }

  void updateArmLengths(int index, List<double> armLengthsMeters) {
    updateGeometry(index, armLengthsMeters: armLengthsMeters);
  }

  void updateVisualState(int index, AbilityVisualState visualState) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    if (index < 0 || index >= newState.length) {
      return;
    }

    final before = ActionObjectState.ability(newState[index]);
    newState[index].updateVisualState(visualState);
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: newState[index].id,
            group: ActionGroup.ability,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.ability(newState[index]),
            ),
          ),
        );
    state = newState;
  }

  /// Saves [path] as the wall of the ability [id], as one undo step. An empty
  /// path removes the wall.
  void setWallPath(String id, List<Offset> path) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);
    if (index < 0 || listEquals(newState[index].wallPath ?? const [], path)) {
      return;
    }
    // Written empty before the snapshot, so undoing a first wall sends []:
    // a write that left the field out would keep it on the server.
    final item = newState[index]..wallPath ??= const [];
    final before = ActionObjectState.ability(item);
    item.wallPath = List<Offset>.of(path);
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.ability,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.ability(item),
            ),
          ),
        );
    state = newState;
  }

  /// Draws the ranges of the ability [id] at [percent] of their full strength,
  /// as one undo step.
  void setRangeOpacity(String id, int percent) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);
    if (index < 0 || (newState[index].rangeOpacityPercent ?? 100) == percent) {
      return;
    }
    // Written full before the snapshot, so undoing a first change sends 100:
    // a write that left the field out would keep it on the server.
    final item = newState[index]..rangeOpacityPercent ??= 100;
    final before = ActionObjectState.ability(item);
    item.rangeOpacityPercent = percent;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.ability,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.ability(item),
            ),
          ),
        );
    state = newState;
  }

  void setCaption(String id, String caption) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);
    if (index < 0 || (newState[index].caption ?? '') == caption) return;
    // Written empty before the snapshot, so undoing a first caption sends "":
    // a write that left the field out would keep it on the server.
    final item = newState[index]..caption ??= '';
    final before = ActionObjectState.ability(item);
    item.caption = caption;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.ability,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.ability(item),
            ),
          ),
        );
    state = newState;
  }

  void updateRotationHistory(int index) {
    updateGeometryHistory(index);
  }

  void updateGeometryHistory(int index) {
    if (index < 0 || index >= state.length) return;
    _pendingEditBefore[state[index].id] =
        ActionObjectState.ability(state[index]);
  }

  void undoAction(UserAction action) {
    final delta = action.objectDelta;
    if (delta == null) {
      switch (action.type) {
        case ActionType.addition:
          removeAbility(action.id);
          return;
        case ActionType.deletion:
          if (poppedAbility.isEmpty) return;
          final newState = [...state];
          newState.add(clonePlacedAbility(poppedAbility.removeLast()));
          state = newState;
          return;
        case ActionType.edit:
          final index = PlacedWidget.getIndexByID(action.id, state);
          if (index < 0) return;
          final newState = [...state];
          newState[index].undoAction();
          state = newState;
          return;
        case ActionType.bulkDeletion:
        case ActionType.transaction:
          return;
      }
    }
    switch (action.type) {
      case ActionType.addition:
        removeAbility(action.id);
        return;
      case ActionType.deletion:
        final before = delta.before?.ability;
        if (before == null) return;
        _upsertAbility(clonePlacedAbility(before));
        return;
      case ActionType.edit:
        _writeEdit(action.id, delta.undoOnto);
        return;
      case ActionType.bulkDeletion:
      case ActionType.transaction:
        return;
    }
  }

  void redoAction(UserAction action) {
    final delta = action.objectDelta;
    if (delta == null) {
      final newState = [...state];
      switch (action.type) {
        case ActionType.addition:
          if (poppedAbility.isEmpty) return;
          newState.add(clonePlacedAbility(poppedAbility.removeLast()));
          state = newState;
          return;
        case ActionType.deletion:
          final index = PlacedWidget.getIndexByID(action.id, newState);
          if (index < 0) return;
          poppedAbility.add(clonePlacedAbility(newState.removeAt(index)));
          state = newState;
          return;
        case ActionType.edit:
          final index = PlacedWidget.getIndexByID(action.id, newState);
          if (index < 0) return;
          newState[index].redoAction();
          state = newState;
          return;
        case ActionType.bulkDeletion:
        case ActionType.transaction:
          return;
      }
    }
    switch (action.type) {
      case ActionType.addition:
        final after = delta.after?.ability;
        if (after == null) return;
        _upsertAbility(clonePlacedAbility(after));
        return;
      case ActionType.deletion:
        removeAbility(action.id);
        return;
      case ActionType.edit:
        _writeEdit(action.id, delta.redoOnto);
        return;
      case ActionType.bulkDeletion:
      case ActionType.transaction:
        return;
    }
  }

  void removeAbility(String id) {
    if (!ref.canEditPages) return;
    // A copy taken away mid-drag (undo while it is held) may never see its
    // drop: the dragged widget can be gone by then.
    _draggedCopies.remove(id);
    final newState = [...state];

    final index = PlacedWidget.getIndexByID(id, newState);

    if (index < 0) return;
    final removedAbility = newState.removeAt(index);
    poppedAbility.removeWhere((item) => item.id == id);
    poppedAbility.add(clonePlacedAbility(removedAbility));

    state = newState;
  }

  void fromHive(List<PlacedAbility> hiveAbilities) {
    poppedAbility = [];
    _pendingEditBefore.clear();
    _draggedCopies.clear();
    state = [for (final item in hiveAbilities) item.deepCopy<PlacedAbility>()];
  }

  /// Takes the server's copy of every item but those [keep] names; see
  /// [mergeRemoteItems].
  void mergeRemote(
      List<PlacedAbility> incoming, bool Function(String id) keep) {
    state = mergeRemoteItems(
      current: state,
      incoming: incoming,
      idOf: (ability) => ability.id,
      keep: keep,
      savedForm: (ability) => ability.toJson(),
    );
  }

  void clearAll() {
    poppedAbility = [];
    _pendingEditBefore.clear();
    _draggedCopies.clear();
    state = [];
  }

  /// Writes an edit onto the ability as it is now. An ability that is gone
  /// (a teammate deleted it) stays gone.
  void _writeEdit(
    String id,
    ActionObjectState Function(ActionObjectState current) write,
  ) {
    final index = PlacedWidget.getIndexByID(id, state);
    if (index < 0) return;
    _upsertAbility(write(ActionObjectState.ability(state[index])).ability!);
  }

  void _upsertAbility(PlacedAbility ability) {
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(ability.id, newState);
    if (index < 0) {
      newState.add(ability);
    } else {
      newState[index] = ability;
    }
    state = newState;
  }

  String toJson() {
    final List<Map<String, dynamic>> jsonList =
        state.map((ability) => ability.toJson()).toList();
    return jsonEncode(jsonList);
  }

  static String objectToJson(List<PlacedAbility> abilities) {
    final List<Map<String, dynamic>> jsonList =
        abilities.map((ability) => ability.toJson()).toList();
    return jsonEncode(jsonList);
  }

  static List<PlacedAbility> fromJson(String jsonString) {
    final List<dynamic> jsonList = jsonDecode(jsonString);
    return jsonList
        .map((json) => PlacedAbility.fromJson(json as Map<String, dynamic>))
        .toList();
  }
}
