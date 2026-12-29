import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/strategy/remote_page_merge.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/loaded_media.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/action_history_models.dart';
import 'package:icarus/providers/text_draft_provider.dart';

final textProvider =
    NotifierProvider<TextProvider, List<PlacedText>>(TextProvider.new);

class TextProvider extends Notifier<List<PlacedText>> {
  List<PlacedText> poppedText = [];

  @override
  List<PlacedText> build() {
    return [];
  }

  void addText(PlacedText text) {
    if (!ref.canEditPages) return;
    final action = UserAction(
      type: ActionType.addition,
      id: text.id,
      group: ActionGroup.text,
      objectDelta: ObjectHistoryDelta(
        after: ActionObjectState.text(text),
      ),
    );

    ref.read(actionProvider.notifier).addAction(action);

    state = [...state, text];
  }

  void removeTextAsAction(String id) {
    if (!ref.canEditPages) return;
    final index = PlacedWidget.getIndexByID(id, state);
    if (index < 0) return;

    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.deletion,
            id: id,
            group: ActionGroup.text,
            objectDelta: ObjectHistoryDelta(
              before: ActionObjectState.text(state[index]),
            ),
          ),
        );
    removeText(id);
  }

  void updatePosition(Offset position, String id) {
    if (!ref.canEditPages) return;
    final newState = [...state];

    final index = PlacedWidget.getIndexByID(id, newState);

    if (index < 0) return;
    final before = ActionObjectState.text(newState[index]);

    newState[index].updatePosition(position);

    final temp = newState.removeAt(index);

    final action = UserAction(
      type: ActionType.edit,
      id: id,
      group: ActionGroup.text,
      objectDelta: ObjectHistoryDelta(
        before: before,
        after: ActionObjectState.text(temp),
      ),
    );
    ref.read(actionProvider.notifier).addAction(action);

    state = [...newState, temp];
  }

  void commitText(String id, String nextText) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);
    if (index < 0) return;

    if (newState[index].text == nextText) return;

    final before = ActionObjectState.text(newState[index]);
    newState[index].commitText(nextText);
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.text,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.text(newState[index]),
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
    final before = ActionObjectState.text(item);
    item.caption = caption;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.text,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.text(item),
            ),
          ),
        );
    state = newState;
  }

  void updateTagColor(String id, int? colorValue) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);
    if (index < 0 || newState[index].tagColorValue == colorValue) return;
    final item = newState[index];
    final before = ActionObjectState.text(item);
    item.tagColorValue = colorValue;
    ref.read(actionProvider.notifier).addAction(
          UserAction(
            type: ActionType.edit,
            id: id,
            group: ActionGroup.text,
            objectDelta: ObjectHistoryDelta(
              before: before,
              after: ActionObjectState.text(item),
            ),
          ),
        );
    state = newState;
  }

  void undoAction(UserAction action) {
    final delta = action.objectDelta;
    if (delta == null) {
      switch (action.type) {
        case ActionType.addition:
          removeText(action.id);
          return;
        case ActionType.deletion:
          if (poppedText.isEmpty) return;
          _upsertText(clonePlacedText(poppedText.removeLast()));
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
        removeText(action.id);
        return;
      case ActionType.deletion:
        final before = delta.before?.text;
        if (before == null) return;
        _upsertText(clonePlacedText(before));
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
      switch (action.type) {
        case ActionType.addition:
          if (poppedText.isEmpty) return;
          _upsertText(clonePlacedText(poppedText.removeLast()));
          return;
        case ActionType.deletion:
          removeText(action.id);
          return;
        case ActionType.edit:
          final index = PlacedWidget.getIndexByID(action.id, state);
          if (index < 0) return;
          final newState = [...state];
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
        final after = delta.after?.text;
        if (after == null) return;
        _upsertText(clonePlacedText(after));
        return;
      case ActionType.deletion:
        removeText(action.id);
        return;
      case ActionType.edit:
        _writeEdit(action.id, delta.redoOnto);
        return;
      case ActionType.bulkDeletion:
      case ActionType.transaction:
        return;
    }
  }

  /// Sets a text's width and position together: on defense a resize moves
  /// the stored position so the box's on-screen top-left stays put.
  void resize(
    String id, {
    required double size,
    required Offset position,
    bool amendsLastEdit = false,
  }) {
    if (!ref.canEditPages) return;
    final index = PlacedWidget.getIndexByID(id, state);
    if (index < 0) return;

    final newState = [...state];
    final item = newState[index];
    final before = ActionObjectState.text(item);
    item
      ..size = size
      ..position = position;
    final after = ActionObjectState.text(item);
    final history = ref.read(actionProvider.notifier);
    if (amendsLastEdit) {
      history.amendLastEdit(after);
    } else {
      history.addAction(
        UserAction(
          type: ActionType.edit,
          id: id,
          group: ActionGroup.text,
          objectDelta: ObjectHistoryDelta(before: before, after: after),
        ),
      );
    }
    state = newState;
  }

  void removeText(String id) {
    if (!ref.canEditPages) return;
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(id, newState);

    if (index < 0) return;

    final text = newState.removeAt(index);
    final draft = ref.read(textDraftProvider.notifier).draftFor(id);
    if (draft != null) {
      text.text = draft;
      ref.read(textDraftProvider.notifier).clearDraft(id);
    }
    poppedText.removeWhere((item) => item.id == id);
    poppedText.add(clonePlacedText(text));
    state = newState;
  }

  String toJson() {
    final List<Map<String, dynamic>> jsonList =
        state.map((text) => text.toJson()).toList();
    return jsonEncode(jsonList);
  }

  String toJsonFromData(List<PlacedText> elements) {
    final List<Map<String, dynamic>> jsonList =
        elements.map((text) => text.toJson()).toList();
    return jsonEncode(jsonList);
  }

  List<PlacedText> snapshotForPersistence() {
    final drafts = ref.read(textDraftProvider);
    return state
        .map(
          (text) => text.copyWith(
            text: drafts[text.id] ?? text.text,
          ),
        )
        .toList(growable: false);
  }

  void fromHive(List<PlacedText> hiveText) {
    ref.read(textDraftProvider.notifier).clearAllDrafts();
    poppedText = [];
    state = hiveText.map(loadedText).toList();
  }

  static List<PlacedText> fromJson(String jsonString) {
    final List<dynamic> jsonList = jsonDecode(jsonString);
    return jsonList
        .map((json) => PlacedText.fromJson(json as Map<String, dynamic>))
        .map(loadedText)
        .toList();
  }

  static String objectToJson(List<PlacedText> texts) {
    final List<Map<String, dynamic>> jsonList =
        texts.map((text) => text.toJson()).toList();
    return jsonEncode(jsonList);
  }

  /// Takes the server's copy of every item but those [keep] names; see
  /// [mergeRemoteItems].
  /// Open drafts stay open.
  void mergeRemote(List<PlacedText> incoming, bool Function(String id) keep) {
    state = mergeRemoteItems(
      current: state,
      incoming: incoming.map(loadedText).toList(),
      idOf: (text) => text.id,
      keep: keep,
      savedForm: (text) => text.toJson(),
    );
  }

  void clearAll() {
    ref.read(textDraftProvider.notifier).clearAllDrafts();
    poppedText = [];
    state = [];
  }

  /// Writes an edit onto the text as it is now. A text that is gone
  /// (a teammate deleted it) stays gone.
  void _writeEdit(
    String id,
    ActionObjectState Function(ActionObjectState current) write,
  ) {
    final index = PlacedWidget.getIndexByID(id, state);
    if (index < 0) return;
    _upsertText(write(ActionObjectState.text(state[index])).text!);
  }

  void _upsertText(PlacedText text) {
    final newState = [...state];
    final index = PlacedWidget.getIndexByID(text.id, newState);
    if (index < 0) {
      newState.add(text);
    } else {
      newState[index] = text;
    }
    state = newState;
  }
}
