import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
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

class _OpenStrategy extends StrategyProvider {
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

ProviderContainer _with(Future<Set<String>> Function() blocked) {
  final container = ProviderContainer(overrides: [
    strategyProvider.overrideWith(_OpenStrategy.new),
    storeUndoBlockedProvider
        .overrideWith((ref) => Stream.fromFuture(blocked())),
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
    await container.read(storeUndoBlockedProvider.future);
    final actions = container.read(actionProvider.notifier)
      ..addAction(_originMoved());
    actions.undoAction();
    expect(container.read(actionProvider), hasLength(1));
  });

  test('a bulk step holding a held lineup move cannot be undone either',
      () async {
    final container = _with(() async => {'origin-1'});
    await container.read(storeUndoBlockedProvider.future);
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
      storeUndoBlockedProvider.overrideWith(
        (ref) => Stream.value(ref.watch(blocked)),
      ),
      storeOwnedOpenProvider.overrideWithValue(true),
    ]);
    addTearDown(container.dispose);
    await container.read(storeUndoBlockedProvider.future);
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
    await container.read(storeUndoBlockedProvider.future);
    container.read(actionProvider.notifier).redoAction();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(agentProvider).single.position, const Offset(40, 50));
  });

  test(
      'a bulk clear holding a held lineup group\'s graph change cannot be '
      'undone', () async {
    final container = _with(() async => {'origin-1'});
    await container.read(storeUndoBlockedProvider.future);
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
}
