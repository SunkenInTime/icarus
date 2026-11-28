@TestOn('vm')
library;

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import '../cloud_store_support.dart';
import '../cloud_support.dart';
import '../crash_harness.dart';
import '../store_support.dart';
import '../support.dart';
import 'fault_disk.dart';
import 'fault_harness.dart';

Future<Contents> answeredOnDisk() async {
  final storage = MemoryStorage();
  final store = await openCloudStore(MemoryEngine(storage));
  await addCloud(store, initialRows());
  savedValue(
    await store.commitAs(
      testAccount,
      strategyId,
      movePatch('move', x: 40),
      seen: await seenIn(store),
    ),
  );
  final sent = await claimAll(store);
  await recordAll(store, [
    OpAnswered(
      sent.attempt,
      const AppliedAnswer('move', revision: 2, life: fixtureLife),
      point: tick(),
    ),
  ]);
  await store.close();
  return editable(storage.contents);
}

final area = strategyArea(strategyId);

String itemPiece(String id) =>
    'read/item/${digestOf('element:$id').substring(0, 2)}';

final newcomer = [
  for (var i = 0; i < 64; i++)
    if (!{
      for (final id in ['e1', 'e2', 'e3']) itemPiece(id),
    }.contains(itemPiece('n$i')))
      'n$i',
].first;

StrategyRowSet serverAfter() => withOp(
  withOp(initialRows(), movePatch('move', x: 40)),
  movePatch('teammate', elementId: 'e2', x: 70),
).withRows([element(newcomer, sortIndex: 5)]);

const replayed = Generation(client: testClient, connection: 1000);

Future<Recorded> sessionOpened(LibraryStore store) => recordAll(store, [
  const AppRestarted(build: build),
  const ConnectionReturned(replayed),
]);

Future<Saving<Recorded, CommitRefusal>> landing(
  LibraryStore store,
  BaseArrived arrival,
) => store.record(testAccount, strategyId, [arrival]);

void main() {
  late Contents answered;
  setUpAll(() async {
    answered = await answeredOnDisk();
  });

  for (final makeHarness in <CrashHarness Function()>[
    MemoryCrashHarness.new,
    () => SqliteCrashHarness(const DropsUnsynced()),
    () => SqliteCrashHarness(const TearsUnsynced(1)),
  ]) {
    final name = makeHarness().name;
    test('$name: a page result landing my answered move and a teammate\'s, '
        'killed at any step of its write, reopens with the rows, the queue, '
        'the read state and every results piece all from before it or all '
        'from after it', () async {
      final clean = MemoryStorage(answered);
      final cleanStore = await openCloudStore(MemoryEngine(clean));
      await sessionOpened(cleanStore);
      final before = editable(clean.contents);
      final arrival = BaseArrived(
        pageReadOf(serverAfter(), 'page-a'),
        session: (await syncOf(cleanStore)).queue.session.number,
        point: const ResultPoint(
          client: testClient,
          connection: 1000,
          snapshot: 1000000,
          serverTime: 1000000000,
        ),
      );
      expect(
        savedValue(await landing(cleanStore, arrival)).outcomes,
        isNotEmpty,
      );
      await cleanStore.close();
      final after = clean.contents;
      final changed = {
        for (final key in {...before[area]!.keys, ...after[area]!.keys})
          if (before[area]![key] != after[area]![key]) key,
      };
      expect(
        changed,
        containsAll([
          itemPiece('e1'),
          itemPiece('e2'),
          itemPiece(newcomer),
          'read/header',
          elementName('page-a', 'e1'),
          elementName('page-a', 'e2'),
        ]),
      );
      expect(changed.where((key) => key.startsWith('landed/')), isNotEmpty);
      expect(itemPiece('e1'), isNot(itemPiece('e2')));
      expect(before[area]!.containsKey(itemPiece(newcomer)), isFalse);
      final areas = {...before.keys, ...after.keys};

      final harness = makeHarness();
      addTearDown(harness.finish);
      await harness.start(answered);
      final counting = await openCloudStore(await harness.open());
      await sessionOpened(counting);
      harness.disarm();
      savedValue(await landing(counting, arrival));
      final steps = harness.stepsSinceArmed;
      expect(steps, greaterThan(harness is SqliteCrashHarness ? 1 : 0));

      var landedWhole = 0;
      var leftWhole = 0;
      for (var step = 1; step <= steps + 1; step++) {
        await harness.start(answered);
        final store = await openCloudStore(await harness.open());
        await sessionOpened(store);
        harness.arm(step);
        final result = await landing(store, arrival);
        expect(
          harness.crashed,
          step <= steps,
          reason: 'a crash at step $step of $steps',
        );
        await harness.crash();
        harness.disarm();
        final engine = await harness.open();
        final reopened = await openCloudStore(engine);
        await syncOf(reopened);
        await reopened.close();
        final lease = await leaseOf(engine);
        final rows = await contentsOf(lease, areas);
        await lease.release();
        final isBefore = sameContents(rows, before);
        final isAfter = sameContents(rows, after);
        expect(
          isBefore || isAfter,
          isTrue,
          reason: 'killed at step $step of $steps: neither before nor after',
        );
        if (result is Saved) {
          expect(isAfter, isTrue, reason: 'saved, then lost at step $step');
        }
        isAfter ? landedWhole++ : leftWhole++;
      }
      expect(leftWhole, steps, reason: 'every cut inside the commit');
      expect(landedWhole, 1, reason: 'the cut after the commit returned');
    });
  }
}
