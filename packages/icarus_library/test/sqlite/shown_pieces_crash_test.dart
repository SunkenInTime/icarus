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

StrategyRowSet serverAfter() => withOp(
  withOp(initialRows(), movePatch('move', x: 40)),
  movePatch('teammate', elementId: 'e2', x: 70),
);

Future<Recorded> sessionOpened(LibraryStore store) =>
    recordAll(store, [const AppRestarted(build: build), reconnected()]);

Future<Saving<Recorded, CommitRefusal>> landing(LibraryStore store) async =>
    store.record(testAccount, strategyId, [
      await arrivalIn(store, pageReadOf(serverAfter(), 'page-a')),
    ]);

final area = strategyArea(strategyId);

String itemPiece(String id) =>
    'read/item/${digestOf('element:$id').substring(0, 2)}';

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
      expect(savedValue(await landing(cleanStore)).outcomes, isNotEmpty);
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
          elementName('page-a', 'e1'),
          elementName('page-a', 'e2'),
        ]),
      );
      expect(changed.where((key) => key.startsWith('landed/')), isNotEmpty);
      expect(itemPiece('e1'), isNot(itemPiece('e2')));
      final areas = {...before.keys, ...after.keys};

      final harness = makeHarness();
      addTearDown(harness.finish);
      await harness.start(answered);
      final counting = await openCloudStore(await harness.open());
      await sessionOpened(counting);
      harness.disarm();
      savedValue(await landing(counting));
      final steps = harness.stepsSinceArmed;
      expect(steps, greaterThan(harness is SqliteCrashHarness ? 1 : 0));

      var landedWhole = 0;
      var leftWhole = 0;
      for (var step = 1; step <= steps; step++) {
        await harness.start(answered);
        final store = await openCloudStore(await harness.open());
        await sessionOpened(store);
        harness.arm(step);
        final result = await landing(store);
        expect(harness.crashed, isTrue, reason: 'no crash at step $step');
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
      expect(leftWhole, greaterThan(0));
      expect(landedWhole + leftWhole, steps);
    });
  }
}
