import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeUndoBlockedProvider;
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/services/debug_breadcrumbs.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/weapons.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/action_history_models.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:uuid/uuid.dart';

final shownLineupGroupOfProvider =
    Provider<String? Function(String itemId)>((ref) => (itemId) {
          final pageId = ref.read(strategyPageSessionProvider).activePageId;
          if (pageId == null) return null;
          return ref
              .read(activePageLiveSyncProvider.notifier)
              .lineupGroupOf(pageId, itemId);
        });

enum ActionGroup {
  agent,
  ability,
  drawing,
  text,
  image,
  utility,
  lineUp,
  strategySettings,
  bulk,
}

enum ActionType {
  addition,
  deletion,
  edit,
  bulkDeletion,
  transaction,
}

class UserAction {
  final ActionGroup group;
  final String id;
  final ActionType type;
  final ObjectHistoryDelta? objectDelta;

  /// For a transaction or bulk clear (group [ActionGroup.bulk]): the change
  /// to each object, in the order they happened. Undo reverses them last to
  /// first and redo replays them, each against the page as it is now, so
  /// objects a teammate added or changed since are left alone.
  final List<UserAction> changes;

  UserAction({
    required this.type,
    required this.id,
    required this.group,
    this.objectDelta,
    this.changes = const [],
  });

  UserAction copy() {
    return UserAction(
      type: type,
      id: id,
      group: group,
      objectDelta: objectDelta?.clone(),
      changes: changes.map((change) => change.copy()).toList(),
    );
  }

  @override
  String toString() {
    return """
          Action Group: $group
          Item id: $id
          Action Type: $type
    """;
  }
}

final actionProvider =
    NotifierProvider<ActionProvider, List<UserAction>>(ActionProvider.new);

/// Records only the firearm, so undoing it never restores an older copy of an
/// agent's movement history or a lineup's graph. Shared by both agent groups.
class WeaponSelectionAction extends UserAction {
  WeaponSelectionAction({
    required super.id,
    required super.group,
    required this.before,
    required this.after,
  }) : super(type: ActionType.edit);

  final WeaponType before;
  final WeaponType after;

  // History stores copies, so the copy must stay a weapon action; a plain
  // edit would undo through the agent's movement history instead.
  @override
  WeaponSelectionAction copy() {
    return WeaponSelectionAction(
      id: id,
      group: group,
      before: before,
      after: after,
    );
  }
}

/// A change to the strategy settings. Undo and redo write only the settings
/// it changed, so a teammate's change to another setting is kept.
class StrategySettingsAction extends UserAction {
  StrategySettingsAction({
    required super.id,
    required this.before,
    required this.after,
  }) : super(type: ActionType.edit, group: ActionGroup.strategySettings);

  final StrategySettings before;
  final StrategySettings after;

  @override
  StrategySettingsAction copy() {
    return StrategySettingsAction(id: id, before: before, after: after);
  }
}

class ActionProvider extends Notifier<List<UserAction>> {
  static const List<ActionGroup> _clearableGroups = [
    ActionGroup.agent,
    ActionGroup.ability,
    ActionGroup.drawing,
    ActionGroup.text,
    ActionGroup.image,
    ActionGroup.utility,
    ActionGroup.lineUp,
  ];
  static const _uuid = Uuid();

  static const historyLimit = 200;

  List<UserAction> poppedItems = [];

  /// While a transaction's mutation runs, the changes it records.
  List<UserAction>? _transactionChanges;

  @override
  List<UserAction> build() {
    return [];
  }

  void addAction(UserAction action) {
    final transactionChanges = _transactionChanges;
    if (transactionChanges != null) {
      transactionChanges.add(action.copy());
      return;
    }
    DebugBreadcrumbs.add('canvas', '${action.type.name} ${action.group.name}');
    ref.read(strategyProvider.notifier).setUnsaved();
    final usingAnotherTool =
        ref.read(interactionStateProvider) != InteractionState.navigation;
    if (action.group != ActionGroup.ability && usingAnotherTool) {
      ref.read(abilityBarProvider.notifier).setAside();
    }
    poppedItems = [];
    final history = [...state, action.copy()];
    state = history.length > historyLimit
        ? history.sublist(history.length - historyLimit)
        : history;
  }

  /// Redoes the most recent undone step that still changes something. Steps
  /// that no longer can (a teammate removed what they act on) are dropped on
  /// the way, so one keypress always does something visible while anything
  /// is left to redo. Each pass takes a step off the stack, so this ends.
  void redoAction() {
    if (!ref.canEditPages) return;
    if (_afterHeldRead(redoAction)) return;
    while (poppedItems.isNotEmpty) {
      if (_heldOffThePage(poppedItems.last)) return;
      final action = poppedItems.removeLast();
      final undo = _redo(action);
      if (undo == null) continue;
      DebugBreadcrumbs.add('canvas', 'redo ${action.group.name}');
      state = [...state, undo];
      return;
    }
  }

  /// Undoes the most recent step that still changes something, dropping the
  /// steps on the way that no longer can, as [redoAction] does.
  void undoAction() {
    if (!ref.canEditPages) return;
    if (_afterHeldRead(undoAction)) return;
    while (state.isNotEmpty) {
      if (_heldOffThePage(state.last)) return;
      final action = state.last;
      state = state.sublist(0, state.length - 1);
      final redo = _undo(action);
      if (redo == null) continue;
      DebugBreadcrumbs.add('canvas', 'undo ${action.group.name}');
      poppedItems.add(redo);
      return;
    }
  }

  bool _afterHeldRead(void Function() press) {
    if (!ref.read(storeOwnedOpenProvider)) return false;
    final held = ref.read(storeUndoBlockedProvider);
    if (held == null || held.settled) return false;
    final pressedOn = _history;
    unawaited(held.whenSettled.then((read) {
      if (read && _history == pressedOn) press();
    }));
    return true;
  }

  ({
    List<UserAction> undo,
    List<UserAction> redo,
    int redoCount
  }) get _history =>
      (undo: state, redo: poppedItems, redoCount: poppedItems.length);

  bool _heldOffThePage(UserAction action) {
    final held = ref.read(storeUndoBlockedProvider);
    if (held == null || !held.settled) return false;
    final blocked = held.value;
    if (blocked == null) {
      _sayWhyNot(ref.read(l10nProvider).storeHeldUnreadableBody);
      return true;
    }
    if (blocked.isEmpty) return false;
    final parts = {
      for (final each in [action, ...action.changes]) ...[
        each.id,
        if (each is LineUpEditAction) each.targetId,
        if (each is LineUpGraphAction)
          for (final graph in [each.before, each.after]) ...[
            for (final origin in graph.origins) origin.id,
            for (final landing in graph.landings) landing.id,
            for (final link in graph.links) link.id,
          ],
      ],
    };
    final groupOf = ref.read(shownLineupGroupOfProvider);
    final ids = {
      ...parts,
      for (final part in parts)
        if (groupOf(part) case final group?) group,
    };
    if (!ids.any(blocked.contains)) return false;
    _sayWhyNot(ref.read(l10nProvider).storeUndoHeld);
    return true;
  }

  void _sayWhyNot(String message) {
    try {
      Settings.showToast(
        message: message,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } catch (_) {}
  }

  /// Undoes [action] against the page as it is now. Returns the entry that
  /// redoes exactly what this undo did, or null when it changed nothing.
  UserAction? _undo(UserAction action) => _replay(action, undo: true);

  /// Redoes [action] against the page as it is now. Returns the entry that
  /// undoes exactly what this redo did, or null when it changed nothing.
  UserAction? _redo(UserAction action) => _replay(action, undo: false);

  UserAction? _replay(UserAction action, {required bool undo}) {
    if (action.group == ActionGroup.bulk) {
      final order = undo ? action.changes.reversed : action.changes;
      final replayed = [
        for (final change in order)
          if (_replay(change, undo: undo) case final done?) done,
      ];
      if (replayed.isEmpty) return null;
      return _withChanges(
        action,
        undo ? replayed.reversed.toList() : replayed,
      );
    }

    if (action is LineUpGraphAction) {
      return ref
          .read(lineUpProvider.notifier)
          .replayGraphAction(action, undo: undo);
    }
    if (action is LineUpEditAction) {
      return ref.read(lineUpProvider.notifier).replayEdit(action, undo: undo);
    }
    if (action is WeaponSelectionAction) {
      return _replayWeapon(action, undo: undo);
    }
    if (action is StrategySettingsAction) {
      return _replaySettings(action, undo: undo);
    }

    final delta = action.objectDelta;
    if (delta != null) {
      final current = _currentObjectState(
        delta.id,
        delta.after?.kind ?? delta.before?.kind,
      );
      switch (action.type) {
        case ActionType.addition:
        case ActionType.deletion:
          final removes = (action.type == ActionType.addition) == undo;
          if (removes) {
            if (current == null) return null;
            _apply(action, undo: undo);
            // The opposite step puts back the object as it was when taken
            // away, a teammate's edits included.
            return _holding(action, current);
          }
          // An object that is already there is left as it is.
          if (current != null) return null;
        case ActionType.edit:
          // An object a teammate deleted stays deleted.
          if (current == null) return null;
          final written =
              undo ? delta.undoOnto(current) : delta.redoOnto(current);
          // A teammate already put the fields back where this would.
          if (cloudJsonEquivalent(written.toJson(), current.toJson())) {
            return null;
          }
          _apply(action, undo: undo);
          return UserAction(
            type: ActionType.edit,
            id: action.id,
            group: action.group,
            objectDelta: _between(undo: undo, from: current, to: written),
          );
        case ActionType.bulkDeletion:
        case ActionType.transaction:
          break;
      }
    }
    _apply(action, undo: undo);
    return action;
  }

  /// The edit for the opposite stack after a replay moved an object from
  /// [from] to [to]: undo writes an edit's `before`, redo its `after`, so
  /// after an undo the entry's redo returns to [from] and after a redo its
  /// undo does.
  static ObjectHistoryDelta _between({
    required bool undo,
    required ActionObjectState from,
    required ActionObjectState to,
  }) {
    return undo
        ? ObjectHistoryDelta(before: to, after: from)
        : ObjectHistoryDelta(before: from, after: to);
  }

  /// Sets the weapon of an agent or lineup origin, unless it is already
  /// that weapon or the agent or origin is gone.
  UserAction? _replayWeapon(
    WeaponSelectionAction action, {
    required bool undo,
  }) {
    final current = action.group == ActionGroup.lineUp
        ? ref.read(lineUpProvider).originById(action.id)?.agent.weapon
        : _currentObjectState(action.id, ActionObjectKind.agent)?.agent?.weapon;
    final target = undo ? action.before : action.after;
    if (current == null || current == target) return null;
    _apply(action, undo: undo);
    return WeaponSelectionAction(
      id: action.id,
      group: action.group,
      before: undo ? target : current,
      after: undo ? current : target,
    );
  }

  /// Writes only the settings [action] changed, unless they already hold
  /// the values it would write.
  UserAction? _replaySettings(
    StrategySettingsAction action, {
    required bool undo,
  }) {
    final current = ref.read(strategySettingsProvider);
    final (to, from) =
        undo ? (action.before, action.after) : (action.after, action.before);
    final written = StrategySettings.fromJson(writeChangedFields(
      to: to.toJson(),
      from: from.toJson(),
      onto: current.toJson(),
    ));
    if (cloudJsonEquivalent(written.toJson(), current.toJson())) return null;
    ref.read(strategySettingsProvider.notifier).fromHive(written);
    return StrategySettingsAction(
      id: action.id,
      before: undo ? written : current,
      after: undo ? current : written,
    );
  }

  /// [action], an addition or deletion, holding [object] as the copy to put
  /// back.
  static UserAction _holding(UserAction action, ActionObjectState object) {
    return UserAction(
      type: action.type,
      id: action.id,
      group: action.group,
      objectDelta: action.type == ActionType.addition
          ? ObjectHistoryDelta(after: object)
          : ObjectHistoryDelta(before: object),
    );
  }

  static UserAction _withChanges(UserAction action, List<UserAction> changes) {
    return UserAction(
      type: action.type,
      id: action.id,
      group: action.group,
      changes: changes,
    );
  }

  void _apply(UserAction action, {required bool undo}) {
    switch (action.group) {
      case ActionGroup.agent:
        final agents = ref.read(agentProvider.notifier);
        undo ? agents.undoAction(action) : agents.redoAction(action);
      case ActionGroup.ability:
        final abilities = ref.read(abilityProvider.notifier);
        undo ? abilities.undoAction(action) : abilities.redoAction(action);
      case ActionGroup.drawing:
        final drawings = ref.read(drawingProvider.notifier);
        undo ? drawings.undoAction(action) : drawings.redoAction(action);
      case ActionGroup.text:
        final texts = ref.read(textProvider.notifier);
        undo ? texts.undoAction(action) : texts.redoAction(action);
      case ActionGroup.image:
        final images = ref.read(placedImageProvider.notifier);
        undo ? images.undoAction(action) : images.redoAction(action);
      case ActionGroup.utility:
        final utilities = ref.read(utilityProvider.notifier);
        undo ? utilities.undoAction(action) : utilities.redoAction(action);
      case ActionGroup.lineUp:
        final lineUps = ref.read(lineUpProvider.notifier);
        undo ? lineUps.undoAction(action) : lineUps.redoAction(action);
      case ActionGroup.strategySettings:
      case ActionGroup.bulk:
        break;
    }
  }

  // Hard reset used by strategy/page lifecycle flows. This is not undoable.
  void resetActionState() {
    ref.read(canvasShowsProvider.notifier).emptied();
    poppedItems = [];
    ref.read(agentProvider.notifier).clearAll();
    ref.read(abilityProvider.notifier).clearAll();
    ref.read(drawingProvider.notifier).clearAll();
    ref.read(textProvider.notifier).clearAll();
    ref.read(placedImageProvider.notifier).clearAll();
    ref.read(utilityProvider.notifier).clearAll();
    ref.read(lineUpProvider.notifier).clearAll();

    state = [];
  }

  void clearActionHistory() {
    poppedItems = [];
    state = [];
  }

  /// Drops the steps that can no longer change anything after the page was
  /// rehydrated. Each stack is followed in the order it would replay from the
  /// page as it is now, so a step is kept only if what it acts on will be
  /// there when its turn comes: an object a teammate deleted is recoverable
  /// for an undo step only through a deletion undo reaches first, and for a
  /// redo step only through an addition redo reaches first.
  void reconcileHistory() {
    state = _stillReplayable(state, undo: true);
    poppedItems = _stillReplayable(poppedItems, undo: false);
  }

  List<UserAction> _stillReplayable(
    List<UserAction> stack, {
    required bool undo,
  }) {
    final page = _PagePresence(
      objects: {
        ...ref.read(agentProvider).map((agent) => agent.id),
        ...ref.read(abilityProvider).map((ability) => ability.id),
        ...ref.read(drawingProvider).elements.map((drawing) => drawing.id),
        ...ref.read(textProvider).map((text) => text.id),
        ...ref.read(placedImageProvider).images.map((image) => image.id),
        ...ref.read(utilityProvider).map((utility) => utility.id),
      },
      links: {
        for (final link in ref.read(lineUpProvider).links) link.id: link,
      },
    );
    final kept = [
      for (final action in stack.reversed)
        if (_replayableOn(page, action, undo: undo) case final step?) step,
    ];
    return kept.reversed.toList();
  }

  /// [action] as far as replaying it on [page] would still change something,
  /// with [page] moved on to what that replay leaves; null when it would
  /// change nothing. Mirrors [_replay] without touching the canvas.
  UserAction? _replayableOn(
    _PagePresence page,
    UserAction action, {
    required bool undo,
  }) {
    if (action.group == ActionGroup.bulk) {
      final order = undo ? action.changes.reversed : action.changes;
      final kept = [
        for (final change in order)
          if (_replayableOn(page, change, undo: undo) case final step?) step,
      ];
      if (kept.isEmpty) return null;
      return _withChanges(action, undo ? kept.reversed.toList() : kept);
    }

    if (action is LineUpGraphAction) {
      final from = undo ? action.after : action.before;
      final to = undo ? action.before : action.after;
      final kept = to.links.map((link) => link.id).toSet();
      final removing = [
        for (final link in from.links)
          if (!kept.contains(link.id) && page.links.containsKey(link.id))
            link.id,
      ];
      final inserting = [
        for (final link in to.links)
          if (!page.links.containsKey(link.id)) link,
      ];
      if (removing.isEmpty && inserting.isEmpty) return null;
      removing.forEach(page.links.remove);
      for (final link in inserting) {
        page.links[link.id] = link;
      }
      return action.copy();
    }

    final delta = action.objectDelta;
    if (delta != null && action.type != ActionType.edit) {
      final removes = (action.type == ActionType.addition) == undo;
      // Taking away needs the object there; putting back needs it gone.
      if (removes != page.objects.contains(delta.id)) return null;
      removes ? page.objects.remove(delta.id) : page.objects.add(delta.id);
      return action.copy();
    }

    final target = switch (action) {
      _ when delta != null => delta.id,
      WeaponSelectionAction() => action.id,
      LineUpEditAction() => action.targetId,
      _ => null,
    };
    if (target != null && !page.has(target)) return null;
    return action.copy();
  }

  /// Joins the last step, a move or removal of [id], to the step before it
  /// when that one added [id], so one undo takes both back. A Ctrl-drag
  /// adds its copy when the drag starts and moves the copy on drop. A copy
  /// dropped off the map leaves no step at all.
  void joinToAddition(String id) {
    if (state.length < 2) return;
    final added = state[state.length - 2];
    final last = state.last;
    if (added.type != ActionType.addition ||
        added.id != id ||
        last.id != id ||
        last.group != added.group) {
      return;
    }
    final earlier = state.sublist(0, state.length - 2);
    final placed = last.objectDelta?.after;
    if (last.type == ActionType.deletion) {
      state = earlier;
    } else if (last.type == ActionType.edit && placed != null) {
      state = [
        ...earlier,
        UserAction(
          type: ActionType.addition,
          id: id,
          group: added.group,
          objectDelta: ObjectHistoryDelta(after: placed),
        ),
      ];
    }
  }

  /// Joins the last two steps when both are edits of [id], so one undo takes
  /// both back. A resize stores its box on release and again once that is
  /// laid out.
  void joinLastEdits(String id) {
    if (state.length < 2) return;
    final first = state[state.length - 2];
    final last = state.last;
    final before = first.objectDelta?.before;
    final after = last.objectDelta?.after;
    if (first.type != ActionType.edit ||
        last.type != ActionType.edit ||
        first.id != id ||
        last.id != id ||
        before == null ||
        after == null) {
      return;
    }
    state = [
      ...state.sublist(0, state.length - 2),
      UserAction(
        type: ActionType.edit,
        id: id,
        group: last.group,
        objectDelta: ObjectHistoryDelta(before: before, after: after),
      ),
    ];
  }

  void clearAllAsAction() {
    if (!ref.canEditPages) return;
    _performBulkClear(_clearableGroups);
  }

  void clearGroupAsAction(ActionGroup group) {
    if (!ref.canEditPages || !_clearableGroups.contains(group)) return;
    _performBulkClear([group]);
  }

  /// Runs [mutation] as one undo step made of the per-object changes it
  /// records. Changing strategy settings records nothing, so when [groups]
  /// names them they are compared before and after instead.
  void performTransaction({
    required List<ActionGroup> groups,
    required void Function() mutation,
  }) {
    if (!ref.canEditPages) return;
    final settingsBefore = groups.contains(ActionGroup.strategySettings)
        ? ref.read(strategySettingsProvider)
        : null;

    final outerChanges = _transactionChanges;
    final changes = _transactionChanges = <UserAction>[];
    try {
      mutation();
    } finally {
      _transactionChanges = outerChanges;
    }

    if (settingsBefore != null) {
      final settingsAfter = ref.read(strategySettingsProvider);
      if (!cloudJsonEquivalent(
          settingsBefore.toJson(), settingsAfter.toJson())) {
        changes.add(StrategySettingsAction(
          id: _uuid.v4(),
          before: settingsBefore,
          after: settingsAfter,
        ));
      }
    }
    if (changes.isEmpty) return;

    addAction(
      UserAction(
        type: ActionType.transaction,
        id: _uuid.v4(),
        group: ActionGroup.bulk,
        changes: changes,
      ),
    );
  }

  void _performBulkClear(List<ActionGroup> groups) {
    final targetGroups = <ActionGroup>[];
    for (final group in groups) {
      if (_clearableGroups.contains(group) && !targetGroups.contains(group)) {
        targetGroups.add(group);
      }
    }

    final changes = [
      for (final group in targetGroups) ..._clearChanges(group),
    ];
    if (changes.isEmpty) return;

    _clearProvidersForGroups(targetGroups);
    addAction(
      UserAction(
        type: ActionType.bulkDeletion,
        id: _uuid.v4(),
        group: ActionGroup.bulk,
        changes: changes,
      ),
    );
  }

  /// The deletions that clear [group]: one per object, topmost first, so
  /// undo (last to first) puts them back in their order. Lineups are
  /// removed as one graph change.
  List<UserAction> _clearChanges(ActionGroup group) {
    if (group == ActionGroup.lineUp) {
      final graph = ref.read(lineUpProvider).graph;
      return [
        if (graph.links.isNotEmpty)
          LineUpGraphAction(
            type: ActionType.deletion,
            id: _uuid.v4(),
            before: graph.deepCopy(),
          ),
      ];
    }

    final Iterable<ActionObjectState> objects = switch (group) {
      ActionGroup.agent => ref.read(agentProvider).map(ActionObjectState.agent),
      ActionGroup.ability =>
        ref.read(abilityProvider).map(ActionObjectState.ability),
      ActionGroup.drawing =>
        ref.read(drawingProvider).elements.map(ActionObjectState.drawing),
      ActionGroup.text => ref.read(textProvider).map(ActionObjectState.text),
      ActionGroup.image =>
        ref.read(placedImageProvider).images.map(ActionObjectState.image),
      ActionGroup.utility =>
        ref.read(utilityProvider).map(ActionObjectState.utility),
      ActionGroup.lineUp ||
      ActionGroup.strategySettings ||
      ActionGroup.bulk =>
        const [],
    };
    return [
      for (final object in objects.toList().reversed)
        UserAction(
          type: ActionType.deletion,
          id: object.id,
          group: group,
          objectDelta: ObjectHistoryDelta(before: object),
        ),
    ];
  }

  void _clearProvidersForGroups(List<ActionGroup> groups) {
    for (final group in groups) {
      switch (group) {
        case ActionGroup.agent:
          ref.read(agentProvider.notifier).clearAll();
        case ActionGroup.ability:
          ref.read(abilityProvider.notifier).clearAll();
        case ActionGroup.drawing:
          ref.read(drawingProvider.notifier).clearAll();
        case ActionGroup.text:
          ref.read(textProvider.notifier).clearAll();
        case ActionGroup.image:
          ref.read(placedImageProvider.notifier).clearAll();
        case ActionGroup.utility:
          ref.read(utilityProvider.notifier).clearAll();
        case ActionGroup.lineUp:
          ref.read(lineUpProvider.notifier).clearAll();
        case ActionGroup.strategySettings:
          break;
        case ActionGroup.bulk:
          break;
      }
    }
  }

  ActionObjectState? _currentObjectState(String id, ActionObjectKind? kind) {
    if (kind == null) {
      return null;
    }
    switch (kind) {
      case ActionObjectKind.agent:
        final index = PlacedWidget.getIndexByID(id, ref.read(agentProvider));
        if (index < 0) return null;
        return ActionObjectState.agent(ref.read(agentProvider)[index]);
      case ActionObjectKind.ability:
        final index = PlacedWidget.getIndexByID(id, ref.read(abilityProvider));
        if (index < 0) return null;
        return ActionObjectState.ability(ref.read(abilityProvider)[index]);
      case ActionObjectKind.drawing:
        final index =
            DrawingElement.getIndexByID(id, ref.read(drawingProvider).elements);
        if (index < 0) return null;
        return ActionObjectState.drawing(
            ref.read(drawingProvider).elements[index]);
      case ActionObjectKind.text:
        final index = PlacedWidget.getIndexByID(id, ref.read(textProvider));
        if (index < 0) return null;
        return ActionObjectState.text(ref.read(textProvider)[index]);
      case ActionObjectKind.image:
        final images = ref.read(placedImageProvider).images;
        final index = PlacedWidget.getIndexByID(id, images);
        if (index < 0) return null;
        return ActionObjectState.image(images[index]);
      case ActionObjectKind.utility:
        final index = PlacedWidget.getIndexByID(id, ref.read(utilityProvider));
        if (index < 0) return null;
        return ActionObjectState.utility(ref.read(utilityProvider)[index]);
      case ActionObjectKind.lineUp:
        // Lineup history is graph snapshots keyed by action id; the lineup
        // graph never records per-object deltas, so there is nothing to keep.
        return null;
    }
  }
}

/// The canvas objects and lineup links a page holds, followed step by step
/// while history is reconciled.
class _PagePresence {
  _PagePresence({required this.objects, required this.links});

  final Set<String> objects;
  final Map<String, LineUpLink> links;

  /// Whether [id] names an object, a link, or an origin or landing a link
  /// joins (they exist only while a link uses them).
  bool has(String id) =>
      objects.contains(id) ||
      links.containsKey(id) ||
      links.values.any((link) => link.originId == id || link.landingId == id);
}
