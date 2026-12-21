
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/text_provider.dart';

class _NoopActionProvider extends ActionProvider {
  @override
  List<UserAction> build() => [];

  @override
  void addAction(UserAction action) {
    state = [...state, action];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CoordinateSystem(playAreaSize: const Size(1920, 1080));

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [actionProvider.overrideWith(_NoopActionProvider.new)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('commitText updates committed text and records one edit action', () {
    final container = createContainer();
    final notifier = container.read(textProvider.notifier);

    notifier.fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
      )..text = 'before',
    ]);

    notifier.commitText('text-1', 'after');

    final texts = container.read(textProvider);
    expect(texts.single.text, 'after');
    expect(container.read(actionProvider), hasLength(1));
    expect(container.read(actionProvider).single.type, ActionType.edit);
    expect(container.read(actionProvider).single.group, ActionGroup.text);
  });

  test('commitText is a no-op when the committed text is unchanged', () {
    final container = createContainer();
    final notifier = container.read(textProvider.notifier);

    notifier.fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
      )..text = 'same',
    ]);

    notifier.commitText('text-1', 'same');

    expect(container.read(textProvider).single.text, 'same');
    expect(container.read(actionProvider), isEmpty);
  });

  test('undo and redo restore committed text edits', () {
    final container = createContainer();
    final notifier = container.read(textProvider.notifier);

    notifier.fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
      )..text = 'before',
    ]);

    notifier.commitText('text-1', 'after');
    final action = container.read(actionProvider).single;

    notifier.undoAction(action);
    expect(container.read(textProvider).single.text, 'before');

    notifier.redoAction(action);
    expect(container.read(textProvider).single.text, 'after');
  });

  test('removeText preserves the latest visible draft for undo-delete', () {
    final container = createContainer();
    final notifier = container.read(textProvider.notifier);

    notifier.fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
      )..text = 'before',
    ]);

    container
        .read(textDraftProvider.notifier)
        .setDraft('text-1', 'draft value');
    notifier.removeText('text-1');

    expect(container.read(textProvider), isEmpty);
    notifier.undoAction(
      UserAction(
        type: ActionType.deletion,
        id: 'text-1',
        group: ActionGroup.text,
      ),
    );

    expect(container.read(textProvider).single.text, 'draft value');
  });

  test('fromHive and clearAll clear transient drafts', () {
    final container = createContainer();
    final notifier = container.read(textProvider.notifier);

    container
        .read(textDraftProvider.notifier)
        .setDraft('text-1', 'draft value');
    notifier.fromHive([
      PlacedText(
        id: 'text-1',
        position: const Offset(10, 20),
      ),
    ]);

    expect(container.read(textDraftProvider), isEmpty);

    container
        .read(textDraftProvider.notifier)
        .setDraft('text-1', 'draft value');
    notifier.clearAll();

    expect(container.read(textDraftProvider), isEmpty);
    expect(container.read(textProvider), isEmpty);
  });
}
