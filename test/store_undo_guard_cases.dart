import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart' show Scaffold, SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:shadcn_ui/shadcn_ui.dart' show ShadApp;
import 'package:toastification/toastification.dart' show ToastificationWrapper;

class _OpenStrategy extends StrategyProvider {
  @override
  void refreshAutosaveScheduling() {}

  @override
  StrategyState build() => const StrategyState(
        strategyId: 'test-strategy',
        strategyName: null,
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );
}

LineUpEditAction _originMoved() => LineUpEditAction(
      id: 'a-fresh-uuid',
      targetId: 'origin-1',
      field: LineUpEditField.originPosition,
      before: const Offset(10, 10),
      after: const Offset(40, 40),
    );

StoreFact<Set<String>?> _held(
  Future<Set<String>?> Function() read, {
  Stream<Object?> changes = const Stream.empty(),
}) =>
    StoreFact(changes: changes, read: read, same: sameRows);

ProviderContainer _with(
  Future<Set<String>?> Function() blocked, {
  Stream<Object?> changes = const Stream.empty(),
  Map<String, String> groupOf = const {},
}) {
  final container = ProviderContainer(overrides: [
    strategyProvider.overrideWith(_OpenStrategy.new),
    storeUndoBlockedProvider.overrideWith((ref) {
      final held = _held(blocked, changes: changes);
      ref.onDispose(held.close);
      return held;
    }),
    shownLineupGroupOfProvider.overrideWithValue((id) => groupOf[id]),
    storeOwnedOpenProvider.overrideWithValue(true),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a held lineup move cannot be undone: its edit names the origin',
      () async {
    final container = _with(() async => {'origin-1'});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final actions = container.read(actionProvider.notifier)
      ..addAction(_originMoved());
    actions.undoAction();
    expect(container.read(actionProvider), hasLength(1));
  });

  test('a bulk step holding a held lineup move cannot be undone either',
      () async {
    final container = _with(() async => {'origin-1'});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final actions = container.read(actionProvider.notifier)
      ..addAction(UserAction(
        type: ActionType.deletion,
        id: 'clear',
        group: ActionGroup.bulk,
        changes: [_originMoved()],
      ));
    actions.undoAction();
    expect(container.read(actionProvider), hasLength(1));
  });

  test(
      'an undo pressed before the held set is read waits for it, and then '
      'leaves a held change alone', () async {
    final read = Completer<Set<String>>();
    final container = _with(() => read.future);
    container.read(storeUndoBlockedProvider);
    final actions = container.read(actionProvider.notifier)
      ..addAction(_originMoved());
    actions.undoAction();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(actionProvider), hasLength(1));
    read.complete({'origin-1'});
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(actionProvider), hasLength(1));
  });

  test('a redo of a change to a held item does nothing', () async {
    final blocked = StateProvider<Set<String>>((ref) => const {});
    final container = ProviderContainer(overrides: [
      strategyProvider.overrideWith(_OpenStrategy.new),
      storeUndoBlockedProvider.overrideWith((ref) {
        final now = ref.watch(blocked);
        final held = _held(() async => now);
        ref.onDispose(held.close);
        return held;
      }),
      shownLineupGroupOfProvider.overrideWithValue((_) => null),
      storeOwnedOpenProvider.overrideWithValue(true),
    ]);
    addTearDown(container.dispose);
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final agents = container.read(agentProvider.notifier)
      ..addAgent(PlacedAgent(
        id: 'a1',
        type: AgentType.jett,
        position: const Offset(40, 50),
      ));
    agents.updatePosition(const Offset(140, 150), 'a1');
    container.read(actionProvider.notifier).undoAction();
    expect(container.read(agentProvider).single.position, const Offset(40, 50));

    container.read(blocked.notifier).state = {'a1'};
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    container.read(actionProvider.notifier).redoAction();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(agentProvider).single.position, const Offset(40, 50));
  });

  test(
      'a bulk clear holding a held lineup group\'s graph change cannot be '
      'undone', () async {
    final container = _with(() async => {'origin-1'});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final actions = container.read(actionProvider.notifier)
      ..addAction(UserAction(
        type: ActionType.bulkDeletion,
        id: 'clear-all',
        group: ActionGroup.bulk,
        changes: [
          LineUpGraphAction(
            type: ActionType.deletion,
            id: 'a-fresh-uuid',
            before: LineUpGraph(
              origins: [
                LineUpOrigin(
                  id: 'origin-1',
                  agent: PlacedAgent(
                    id: 'origin-1',
                    type: AgentType.jett,
                    position: const Offset(10, 10),
                    lineUpID: 'origin-1',
                  ),
                ),
              ],
            ),
          ),
        ],
      ));
    actions.undoAction();
    expect(container.read(actionProvider), hasLength(1));
  });

  PlacedAgent agent(String id) => PlacedAgent(
        id: id,
        type: AgentType.jett,
        position: const Offset(40, 50),
      );

  test(
      'an undo pressed while the held set is read again after a conflict '
      'appears waits for that read and leaves the held change alone', () async {
    final changes = StreamController<Object?>.broadcast();
    addTearDown(changes.close);
    var reread = Completer<Set<String>>()..complete(<String>{});
    final container = _with(() => reread.future, changes: changes.stream);
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final agents = container.read(agentProvider.notifier)
      ..addAgent(agent('a1'));
    agents.updatePosition(const Offset(140, 150), 'a1');

    reread = Completer<Set<String>>();
    changes.add(null);
    await Future<void>.delayed(Duration.zero);
    container.read(actionProvider.notifier).undoAction();
    await Future<void>.delayed(Duration.zero);
    expect(
        container.read(agentProvider).single.position, const Offset(140, 150));

    reread.complete({'a1'});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    await Future<void>.delayed(Duration.zero);
    expect(
        container.read(agentProvider).single.position, const Offset(140, 150));
  });

  test(
      'an undo of a free change pressed during that read runs once the read '
      'lands', () async {
    final changes = StreamController<Object?>.broadcast();
    addTearDown(changes.close);
    var reread = Completer<Set<String>>()..complete(<String>{});
    final container = _with(() => reread.future, changes: changes.stream);
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final agents = container.read(agentProvider.notifier)
      ..addAgent(agent('a1'))
      ..addAgent(agent('a2'));
    agents
      ..updatePosition(const Offset(140, 150), 'a1')
      ..updatePosition(const Offset(240, 250), 'a2');

    reread = Completer<Set<String>>();
    changes.add(null);
    await Future<void>.delayed(Duration.zero);
    container.read(actionProvider.notifier).undoAction();
    reread.complete({'a1'});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    await Future<void>.delayed(Duration.zero);

    Offset at(String id) => container
        .read(agentProvider)
        .firstWhere((each) => each.id == id)
        .position;
    expect(at('a2'), const Offset(40, 50));
    expect(at('a1'), const Offset(140, 150));
  });

  test(
      'a bulk clear of a lineup group whose namesake link is gone cannot be '
      'undone while the group\'s delete is held', () async {
    final container = _with(
      () async => {'group-1'},
      groupOf: {'origin-1': 'group-1'},
    );
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    final actions = container.read(actionProvider.notifier)
      ..addAction(UserAction(
        type: ActionType.bulkDeletion,
        id: 'clear-all',
        group: ActionGroup.bulk,
        changes: [
          LineUpGraphAction(
            type: ActionType.deletion,
            id: 'a-fresh-uuid',
            before: LineUpGraph(
              origins: [
                LineUpOrigin(
                  id: 'origin-1',
                  agent: PlacedAgent(
                    id: 'origin-1',
                    type: AgentType.jett,
                    position: const Offset(10, 10),
                    lineUpID: 'origin-1',
                  ),
                ),
              ],
            ),
          ),
        ],
      ));
    actions.undoAction();
    expect(container.read(actionProvider), hasLength(1));
  });

  test(
      'an undo pressed before the held set is first read runs once that read '
      'finds nothing held', () async {
    final read = Completer<Set<String>>();
    final container = _with(() => read.future);
    container.read(storeUndoBlockedProvider);
    container.read(agentProvider.notifier)
      ..addAgent(agent('a1'))
      ..updatePosition(const Offset(140, 150), 'a1');
    container.read(actionProvider.notifier).undoAction();
    await Future<void>.delayed(Duration.zero);
    expect(
        container.read(agentProvider).single.position, const Offset(140, 150));

    read.complete(<String>{});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentProvider).single.position, const Offset(40, 50));
  });

  test(
      'an undo pressed during the read is dropped when the player makes '
      'another change before the read lands', () async {
    final read = Completer<Set<String>>();
    final container = _with(() => read.future);
    container.read(storeUndoBlockedProvider);
    final agents = container.read(agentProvider.notifier)
      ..addAgent(agent('a1'))
      ..updatePosition(const Offset(140, 150), 'a1');
    container.read(actionProvider.notifier).undoAction();
    agents.addAgent(agent('a2'));

    read.complete(<String>{});
    await container.read(storeUndoBlockedProvider)!.whenSettled;
    await Future<void>.delayed(Duration.zero);
    expect(container.read(agentProvider).map((each) => each.id),
        containsAll(['a1', 'a2']));
    expect(
        container
            .read(agentProvider)
            .firstWhere((each) => each.id == 'a1')
            .position,
        const Offset(140, 150));
  });

  test(
      'a held set closed before its first read answers that it never '
      'settled, and the waiting press does nothing', () async {
    final read = Completer<Set<String>>();
    final held = _held(() => read.future);
    final settled = held.whenSettled;
    held.close();
    read.complete({'a1'});
    expect(await settled, isFalse);
  });

  testWidgets(
      'with a change held and the store unreadable, undo and redo change '
      'nothing and say the work can\'t be read; once the store reads again, '
      'undo elsewhere runs and the held item stays blocked', (tester) async {
    final changes = StreamController<Object?>.broadcast();
    addTearDown(changes.close);
    Set<String>? held = {};
    final container = _with(() async => held, changes: changes.stream);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const ToastificationWrapper(
        child: ShadApp(home: Scaffold(body: SizedBox())),
      ),
    ));
    container.read(storeUndoBlockedProvider);
    Future<void> reread(Set<String>? now) async {
      held = now;
      changes.add(null);
      await tester.pump();
      await tester.pump();
    }

    Offset at(String id) => container
        .read(agentProvider)
        .firstWhere((each) => each.id == id)
        .position;
    await reread({});
    container.read(agentProvider.notifier)
      ..addAgent(agent('a1'))
      ..addAgent(agent('a2'))
      ..updatePosition(const Offset(140, 150), 'a1')
      ..updatePosition(const Offset(240, 250), 'a2');
    final history = container.read(actionProvider.notifier)..undoAction();
    expect(at('a2'), const Offset(40, 50));

    await reread(null);
    history.undoAction();
    expect(at('a1'), const Offset(140, 150));
    history.redoAction();
    expect(at('a2'), const Offset(40, 50));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.textContaining(
        'Icarus can\'t read some changes saved on this computer',
        skipOffstage: false,
      ),
      findsWidgets,
    );

    await reread({'a1'});
    history.redoAction();
    expect(at('a2'), const Offset(240, 250));
    history
      ..undoAction()
      ..undoAction();
    expect(at('a2'), const Offset(40, 50));
    expect(at('a1'), const Offset(140, 150));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });
}
