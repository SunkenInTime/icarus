import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final e1 = initialRows().element('e1')! as LiveElement;

OpAnswer appliedMove(StrategyOp op, int step) => AppliedAnswer(
  op.opId,
  revision: e1.revision + step,
  life: createdAtOf(e1)!,
);

Future<LibraryStore> storeIn(MemoryStorage storage) =>
    openCloudStore(MemoryEngine(storage));

Future<void> move(LibraryStore store, String opId, int step) async =>
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        movePatch(opId, expected: e1.revision + step - 1, x: 10.0 + step),
        seen: await seenIn(store),
      ),
    );

Future<void> refusedForAccess(LibraryStore store) async => recordAll(store, [
  ReadRefusedForAccess(session: await sessionOf(store), point: tick()),
]);

Future<void> accessConfirmed(LibraryStore store) async {
  final queue = (await syncOf(store)).queue;
  await recordAll(store, [
    EditAccessConfirmed(
      afterAttempt: queue.strategy.accessLostAt,
      session: queue.session.number,
      point: tick(),
    ),
  ]);
}

Future<SendBatch> claimed(LibraryStore store) => claimAll(store);

Future<void> answered(LibraryStore store, SendBatch sent, int step) =>
    recordAll(store, [
      for (final op in sent.ops)
        OpAnswered(sent.attempt, appliedMove(op, step), point: tick()),
    ]);

Future<Standing> standing(LibraryStore store) async =>
    standingOf((await syncOf(store)).queue);

SyncState syncState(CloudStrategy cloud) => syncStateOf(
  OwnedBy(testAccount),
  cloud.tally,
  network: Network.online,
  signedIn: SignedInAs(testAccount),
);

void main() {
  group('a read refused for access', () {
    test(
      'after an answered attempt spends the next order number: the '
      'strategy reads as lost, before and after a reopen, with no attempt '
      'row behind the number, and the number is never issued again',
      () async {
        final storage = MemoryStorage();
        var store = await storeIn(storage);
        await addCloud(store, initialRows());
        await move(store, 'move-1', 1);
        await answered(store, await claimed(store), 1);
        var facts = (await syncOf(store)).queue.strategy;
        expect(facts.accessConfirmedAt, 1);
        expect(await standing(store), Standing.good);

        await refusedForAccess(store);
        for (final reopened in [false, true]) {
          if (reopened) {
            await store.close();
            store = await storeIn(storage);
          }
          final cloud = await syncOf(store);
          facts = cloud.queue.strategy;
          expect(facts.accessLostAt, 2, reason: 'reopened: $reopened');
          expect(cloud.queue.attempts.containsKey(2), isFalse);
          expect(cloud.queue.nextAttempt, 3);
          expect(standingOf(cloud.queue), Standing.editAccessLost);
          expect(cloud.tally.standing, Standing.editAccessLost);
          expect(cloud.editsAs(testAccount), isFalse);
          expect(syncState(cloud), isA<AllSaved>());
        }

        await recordAll(store, [
          const AppRestarted(build: build),
          reconnected(),
        ]);
        await refusedForAccess(store);
        expect((await syncOf(store)).queue.strategy.accessLostAt, 2);
        expect((await syncOf(store)).queue.nextAttempt, 3);

        await accessConfirmed(store);
        expect(await standing(store), Standing.good);
        final e2 = initialRows().element('e2')! as LiveElement;
        savedValue(
          await store.commitAs(
            testAccount,
            strategyId,
            movePatch('move-e2', elementId: 'e2', expected: e2.revision),
            seen: await seenIn(store),
          ),
        );
        final sent = await claimed(store);
        expect(sent.attempt, 3);
        await recordAll(store, [
          OpAnswered(
            3,
            AppliedAnswer(
              'move-e2',
              revision: e2.revision + 1,
              life: createdAtOf(e2)!,
            ),
            point: tick(),
          ),
        ]);
        expect((await syncOf(store)).queue.entries, isEmpty);
      },
    );

    test('with no attempt ever made spends number 1', () async {
      final store = await storeIn(MemoryStorage());
      await addCloud(store, initialRows());
      await refusedForAccess(store);
      final queue = (await syncOf(store)).queue;
      expect(queue.strategy.accessLostAt, 1);
      expect(queue.nextAttempt, 2);
      expect(queue.attempts, isEmpty);
      expect(standingOf(queue), Standing.editAccessLost);
    });

    test('an applied answer from an attempt numbered below the spent number '
        'leaves the loss; the access confirmation ends it, and an applied '
        'answer from an attempt after it keeps it ended', () async {
      final store = await storeIn(MemoryStorage());
      await addCloud(store, initialRows());
      await move(store, 'move-1', 1);
      final open = await claimed(store);
      expect(open.attempt, 1);
      await refusedForAccess(store);
      expect((await syncOf(store)).queue.strategy.accessLostAt, 2);

      await answered(store, open, 1);
      var facts = (await syncOf(store)).queue.strategy;
      expect(facts.accessConfirmedAt, 1);
      expect(await standing(store), Standing.editAccessLost);

      await accessConfirmed(store);
      expect(await standing(store), Standing.good);
      await move(store, 'move-2', 2);
      final later = await claimed(store);
      expect(later.attempt, 3);
      await answered(store, later, 2);
      facts = (await syncOf(store)).queue.strategy;
      expect(facts.accessConfirmedAt, 3);
      expect(await standing(store), Standing.good);
    });

    test(
      'a refusal for access of an attempt below the spent number, arriving '
      'after the confirmation, is taken and leaves access confirmed',
      () async {
        final store = await storeIn(MemoryStorage());
        await addCloud(store, initialRows());
        await move(store, 'move-1', 1);
        final open = await claimed(store);
        expect(open.attempt, 1);
        await refusedForAccess(store);
        await accessConfirmed(store);
        expect(await standing(store), Standing.good);

        final late = await recordAll(store, [
          BatchRefused(1, BatchRefusal.editAccessRemoved, point: tick()),
        ]);
        expect(late.outcomes.single, isA<ReportApplied>());
        final facts = (await syncOf(store)).queue.strategy;
        expect(facts.accessLostAt, 2);
        expect(facts.accessConfirmedAt, 2);
        expect(await standing(store), Standing.good);
        expect(
          (await syncOf(store)).queue.attempts[1]?.outcome,
          isA<AttemptRefusedWhole>(),
        );
      },
    );

    test('records every owed read as refused and none that was paid; with '
        'work unsent it is outstanding as edit access lost, and once the work '
        'is discarded it is saved', () async {
      final store = await storeIn(MemoryStorage());
      await addCloud(store, initialRows());
      await move(store, 'move-1', 1);
      final sent = await claimed(store);
      await recordAll(store, [
        OpAnswered(
          sent.attempt,
          const RejectedAnswer(
            'move-1',
            RejectionReason.rowReplaced,
            NoServerCopy(),
          ),
          point: tick(),
        ),
      ]);
      var cloud = await syncOf(store);
      final owed = owedReads(cloud.queue);
      expect(owed, isNotEmpty);
      expect(refusedReads(cloud.queue), 0);

      await refusedForAccess(store);
      cloud = await syncOf(store);
      expect(owedReads(cloud.queue), owed);
      expect(refusedReads(cloud.queue), owed.length);
      expect(cloud.tally.readsOwed, 0);
      expect(
        syncState(cloud),
        isA<Outstanding>().having(
          (state) => state.face,
          'face',
          Face.editAccessLost,
        ),
      );

      await recordAll(store, [const UserDiscarded('move-1')]);
      cloud = await syncOf(store);
      expect(cloud.queue.entries.whereType<PendingOp>(), isEmpty);
      expect(syncState(cloud), isA<AllSaved>());
    });

    test('from a session that has ended changes nothing', () async {
      final store = await storeIn(MemoryStorage());
      await addCloud(store, initialRows());
      final session = await sessionOf(store);
      await recordAll(store, [const AppRestarted(build: build)]);
      final recorded = await recordAll(store, [
        ReadRefusedForAccess(session: session, point: tick()),
      ]);
      expect(recorded.outcomes.single, isA<ReportNotApplicable>());
      expect(await standing(store), Standing.good);
      expect((await syncOf(store)).queue.strategy.accessLostAt, 0);
    });
  });

  group('the sync state of a strategy whose edit access is lost', () {
    Tally lost({int readsOwed = 0, int readsRefused = 0, int unsent = 0}) =>
        Tally(
          standing: Standing.editAccessLost,
          waiting: {Underway.unsent: unsent},
          readsOwed: readsOwed,
          readsRefused: readsRefused,
        );

    SyncState of(Tally tally) => syncStateOf(
      OwnedBy(testAccount),
      tally,
      network: Network.online,
      signedIn: SignedInAs(testAccount),
    );

    test('waits while a read is owed that has not been refused', () {
      expect(
        of(lost(readsOwed: 1)),
        isA<Outstanding>().having(
          (state) => state.face,
          'face',
          Face.awaitingResult,
        ),
      );
    });

    test('is saved once nothing is unsent and every owed read was refused', () {
      expect(of(lost(readsRefused: 2)), isA<AllSaved>());
      expect(of(lost()), isA<AllSaved>());
    });

    test('is edit access lost while work is unsent', () {
      expect(
        of(lost(unsent: 1, readsRefused: 1)),
        isA<Outstanding>().having(
          (state) => state.face,
          'face',
          Face.editAccessLost,
        ),
      );
    });
  });
}
