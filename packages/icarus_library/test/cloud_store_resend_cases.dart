import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_set_aside_cases.dart' show replaced, setAsideIds;
import 'cloud_store_edit_made_cases.dart'
    show drawnRows, moveFromDrawn, movedByTeammate, movedTo;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final class LandsThenLosesTheAnswer extends ForwardingLease {
  LandsThenLosesTheAnswer(super.inner, this.losing);

  final bool Function() losing;

  @override
  Future<Committing> commit(List<Change> changes) async {
    final committed = await super.commit(changes);
    if (!losing()) return committed;
    return const CommitUnknown(DeviceFailure('the reply was lost'));
  }
}

Future<AnsweredBatch> drag(
  LibraryStore store,
  StrategyOp op, {
  StrategyRead? seen,
}) async => store.commitEachAs(
  testAccount,
  strategyId,
  [op],
  seen: seen ?? await seenIn(store),
  made: MadeChecked(),
);

Matcher alreadyStored(String opId) =>
    isA<Saved<List<ChangeAnswer>, CommitRefusal>>().having(
      (saved) => saved.value.single,
      'answer',
      isA<ChangeAlreadyStored>().having((answer) => answer.opId, 'op', opId),
    );

ElementPatchOp dragFromDrawn(String opId, double x) => movePatch(
  opId,
  x: x,
  merge: FieldMerge(
    fields: const ['position'],
    base: const {
      'position': {'dx': 0, 'dy': 0},
    },
  ),
);

Object? positionOf(QueueEntry entry) =>
    ((entry as PendingOp).op as ElementPatchOp).payload?.data
        .toJson()['position'];

int? setAsideTallied(StrategySummary summary) => switch (summary.sync) {
  KeptInCloud(:final tally) => tally.setAside,
  _ => null,
};

Future<LibraryStore> replacedUnder() async {
  final store = await openCloudStore(MemoryEngine(MemoryStorage()));
  await addCloud(store, initialRows());
  await recordAll(store, [const AppRestarted(build: build)]);
  return store;
}

Future<void> replace(LibraryStore store) async => recordAll(store, [
  await arrivalIn(store, headerReadOf(replaced(initialRows()))),
]);

void main() {
  test('a drag held for the player and sent again after its answer was lost '
      'is already stored, and held once', () async {
    final storage = MemoryStorage();
    var losing = false;
    var store = await openCloudStore(
      WrappingEngine(
        MemoryEngine(storage),
        (lease) => LandsThenLosesTheAnswer(lease, () => losing),
      ),
    );
    await addCloud(store, drawnRows());
    await readServer(store, movedByTeammate(), pages: ['page-a']);
    losing = true;
    expect(
      await drag(store, moveFromDrawn('drag')),
      isA<SaveInDoubt<List<ChangeAnswer>, CommitRefusal>>(),
    );
    losing = false;
    store = await openCloudStore(MemoryEngine(storage));
    await recordAll(store, [const AppRestarted(build: build)]);
    expect(
      [for (final entry in (await syncOf(store)).queue.entries) entry.id],
      ['drag'],
    );

    final again = await drag(store, moveFromDrawn('drag again'));
    expect(
      [for (final entry in (await syncOf(store)).queue.entries) entry.id],
      ['drag'],
    );
    expect(again, alreadyStored('drag again'));
  });

  test('a drag set aside when the strategy was replaced, sent again on the '
      'old view, is already stored, and set aside once', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    await recordAll(store, [const AppRestarted(build: build)]);
    final oldView = await seenIn(store);
    await recordAll(store, [
      await arrivalIn(store, headerReadOf(replaced(initialRows()))),
    ]);
    expect(
      await drag(store, movePatch('drag', x: 77), seen: oldView),
      isA<Refused<List<ChangeAnswer>, CommitRefusal>>().having(
        (refused) => refused.reason,
        'reason',
        isA<EditOfAReplacedStrategy>(),
      ),
    );

    final again = await drag(
      store,
      movePatch('drag again', x: 77),
      seen: oldView,
    );
    expect(setAsideIds((await syncOf(store)).queue), ['drag']);
    expect(again, alreadyStored('drag again'));
  });

  test('a drag held for the player, then another, then the first again, '
      'keeps all three, the last one last', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, drawnRows());
    await readServer(store, movedByTeammate(), pages: ['page-a']);
    for (final (id, x) in [('a', 20.0), ('b', 30.0), ('a again', 20.0)]) {
      await drag(store, dragFromDrawn(id, x));
    }
    final entries = (await syncOf(store)).queue.entries;
    expect([for (final entry in entries) entry.id], ['a', 'b', 'a again']);
    expect(positionOf(entries.last), {'dx': 20, 'dy': 0});
  });

  test('a drag held for the player, a drag written behind it, then the '
      'first again, is held again, last', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, drawnRows());
    await readServer(store, movedByTeammate(), pages: ['page-a']);
    expect(
      savedValue(await drag(store, dragFromDrawn('a', 20))).single,
      isA<ChangeHeldForUser>(),
    );
    expect(
      savedValue(
        await drag(
          store,
          movePatch(
            'b',
            x: 40,
            expected: 2,
            merge: FieldMerge(
              fields: const ['position'],
              base: const {'position': movedTo},
            ),
          ),
        ),
      ).single,
      isA<ChangeWritten>(),
    );
    final again = await drag(store, dragFromDrawn('a again', 20));
    final entries = (await syncOf(store)).queue.entries;
    expect([for (final entry in entries) entry.id], ['a', 'b', 'a again']);
    expect(positionOf(entries.last), {'dx': 20, 'dy': 0});
    expect(savedValue(again).single, isA<ChangeHeldForUser>());
  });

  test('a drag set aside, then another, then the first again, keeps all '
      'three, the last one last', () async {
    final store = await replacedUnder();
    final oldView = await seenIn(store);
    await replace(store);
    for (final (id, x) in [('a', 20.0), ('b', 30.0), ('a again', 20.0)]) {
      await drag(store, movePatch(id, x: x), seen: oldView);
    }
    final queue = (await syncOf(store)).queue;
    expect(setAsideIds(queue), ['a', 'b', 'a again']);
    expect(positionOf((queue.strategy.setAside as SetAside).entries.last), {
      'dx': 20,
      'dy': 0,
    });
  });

  test('work first set aside tells the store\'s changes that it needs the '
      'player, and a re-send of it leaves that so', () async {
    final store = await replacedUnder();
    final oldView = await seenIn(store);
    await replace(store);
    final told = <StoreChange>[];
    final listening = store.changes.listen(told.add);
    await drag(store, movePatch('drag', x: 77), seen: oldView);
    await Future<void>.delayed(Duration.zero);
    expect(
      [
        for (final change in told)
          if (change is StrategyRefreshed) setAsideTallied(change.summary),
      ],
      [1],
    );
    expect(
      await drag(store, movePatch('drag again', x: 77), seen: oldView),
      alreadyStored('drag again'),
    );
    await Future<void>.delayed(Duration.zero);
    await listening.cancel();
    expect(
      [
        for (final change in told)
          switch (change) {
            StrategyRefreshed(:final summary) => setAsideTallied(summary),
            StrategyEdited(:final summary) => setAsideTallied(summary),
            _ => change,
          },
      ],
      [1],
    );
    expect(setAsideTallied(listOf(store).strategies.single), 1);
  });
}
