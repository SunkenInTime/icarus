import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus_library/icarus_library.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

const pageB = 'p2';

Future<StoreBatchOutcome> rowReplaced(ServerCall call) => Future.value(
      StoreBatchAnswered(
        [
          for (final op in call.opIds)
            RejectedAnswer(
                op, RejectionReason.rowReplaced, const NoServerCopy()),
        ],
        complete: true,
        point: stampedWhenAnswered,
      ),
    );

const forbidden = StoreReadRefused(
  StoreReadRefusal.forbidden,
  'forbidden',
  point: stampedWhenAnswered,
);

const lost = StoreReadLost(TransportFailure.network, 'lost');

List<String> readsSince(World world, Duration from) => [
      for (final call in world.server.readCalls)
        if (call.strategyId == strategyId && call.at!.difference(start) >= from)
          '${(call.at!.difference(start) - from).inSeconds} s $call',
    ];

void renamePageB(World world) {
  final page = world.server.rows[strategyId]!.page(pageB)!;
  world.commit([
    PagePatchOp(
      opId: 'rename-b',
      pagePublicId: pageB,
      expectedPageRevision: revisionOf(page)!,
      name: 'B renamed',
    ),
  ]);
}

void conflictOwesPageA(World world) {
  world.secondPageOnServer();
  world.addServedStrategy();
  world.server.overrideRead = (call) => call.page == pageId ? lost : null;
  world.server.answerNext(strategyId, rowReplaced);
  world.commitMove(1);
  world.settle(const Duration(seconds: 30));
  expect(owedReads(world.cloud().queue), {const PageResult(pageId)});
  expect(refusedReads(world.cloud().queue), 0);
}

void editOnBLosesAccess(World world) {
  world.server.answerWith(
    strategyId,
    const StoreBatchRefusedWhole(
      BatchRefusal.editAccessRemoved,
      point: stampedWhenAnswered,
    ),
  );
  renamePageB(world);
  world.settle(const Duration(minutes: 1));
  expect(standingOf(world.cloud().queue), Standing.editAccessLost);
}

List<String> pending(World world) => [
      for (final entry in world.cloud().queue.entries)
        if (entry is PendingOp) entry.id,
    ];

void discardHeld(World world) {
  HeldChoice? chosen;
  giveUpHeldWork(world.store, servedAccount, strategyId, confirmed: null)
      .then((value) => chosen = value);
  world.settle(const Duration(milliseconds: 1));
  expect(chosen, isA<ChoiceSaved>());
  expect(pending(world), isEmpty);
}

void discardInGoodStanding(World world, String opId) {
  Saving<Recorded, CommitRefusal>? discarded;
  world.store.record(servedAccount, strategyId, [
    UserDiscarded(opId),
  ]).then((value) => discarded = value);
  world.settle(const Duration(milliseconds: 1));
  expect(discarded, isA<Saved<Recorded, CommitRefusal>>());
  expect(pending(world), isEmpty);
}

void quietUntilAsked(World world, {required List<String> retried}) {
  final quiet = world.async.elapsed;
  world.settle(const Duration(hours: 3));
  expect(readsSince(world, quiet), isEmpty,
      reason: 'no read after the answer until a retry');
  final asked = world.async.elapsed;
  world.sender.retryNow(strategyId);
  world.settle(const Duration(seconds: 5));
  expect(readsSince(world, asked), retried);
}

List<String> timeline(World world, Duration from) => [
      for (final call in world.server.readCalls)
        if (call.strategyId == strategyId && call.at!.difference(start) >= from)
          '${(call.at!.difference(start) - from).inMilliseconds / 1000} s '
              '$call',
    ];

void owesTwoPages(World world) {
  world.secondPageOnServer();
  world.addServedStrategy();
  world.show(pageB);
  world.server.overrideRead = (call) => call.page != null ? lost : null;
  world.server.answerNext(strategyId, rowReplaced);
  final first = world.firstElement();
  world.commit([
    World.moveOf(first, 1, 'move-1'),
    ElementAddOp(
      opId: 'add-b',
      elementPublicId: 'added-b',
      pagePublicId: pageB,
      payload: first.payload,
      sortIndex: 100,
    ),
  ]);
  world.settle(const Duration(seconds: 30));
  expect(
    owedReads(world.cloud().queue),
    {const PageResult(pageId), const PageResult(pageB)},
  );
}

void sendRefusedForAccess(World world) {
  world.server.answerWith(
    strategyId,
    const StoreBatchRefusedWhole(
      BatchRefusal.editAccessRemoved,
      point: stampedWhenAnswered,
    ),
  );
  world.commitRename(strategyId, 'rename');
}

const accessChecks = [
  '600.18 s list',
  '1200.18 s list',
  '1800.18 s list',
  '2400.18 s list',
  '3000.18 s list',
];

void main() {
  group('a viewer whose page read is owed when edit access is lost', () {
    test(
        'reads the owed page once, at once, and ends saved; the access check '
        'makes its six list reads and then nothing until a retry', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.roles[strategyId] = StoreReadRole.viewer;
        editOnBLosesAccess(world);
        final lostAt = world.async.elapsed;
        discardHeld(world);
        world.server.overrideRead = null;
        world.settle(const Duration(hours: 2));
        expect(readsSince(world, lostAt), [
          '2 s page p1',
          '540 s list',
          '1140 s list',
          '1740 s list',
          '2340 s list',
          '2940 s list',
        ]);
        expect(owedReads(world.cloud().queue), isEmpty);
        expect(world.face(), isNull);
        quietUntilAsked(world, retried: ['0 s list']);
        expect(world.face(), isNull);
      }, addStrategy: false);
    });

    test(
        'whose owed read keeps being lost shows waiting while the answer is '
        'unknown, and its reads stop with the access check', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.roles[strategyId] = StoreReadRole.viewer;
        editOnBLosesAccess(world);
        final lostAt = world.async.elapsed;
        discardHeld(world);
        world.settle(const Duration(hours: 2));
        final reads = readsSince(world, lostAt);
        expect(reads.where((read) => read.endsWith('list')), hasLength(5));
        expect(reads.where((read) => read.endsWith('page p1')),
            hasLength(lessThanOrEqualTo(12)));
        expect(owedReads(world.cloud().queue), {const PageResult(pageId)});
        expect(refusedReads(world.cloud().queue), 0);
        expect(world.face(), Face.awaitingResult);
        final quiet = world.async.elapsed;
        world.settle(const Duration(hours: 3));
        expect(readsSince(world, quiet), isEmpty);
      }, addStrategy: false);
    });

    test(
        'whose owed read keeps being lost while the strategy is open in the '
        'editor goes on being read every ten minutes, as a lost read does on '
        'main, and stops once the strategy is closed', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.roles[strategyId] = StoreReadRole.viewer;
        world.openInEditor(strategyId);
        editOnBLosesAccess(world);
        discardHeld(world);
        world.settle(const Duration(hours: 1));
        final open = world.async.elapsed;
        world.settle(const Duration(hours: 2));
        expect(readsSince(world, open), [
          for (var n = 0; n < 12; n++) ...[
            '${362 + 600 * n} s page p1',
            '${540 + 600 * n} s list',
          ],
        ]);
        world.openInEditor(null);
        final closed = world.async.elapsed;
        world.settle(const Duration(hours: 3));
        expect(readsSince(world, closed), isEmpty);
        expect(world.face(), Face.awaitingResult);
      }, addStrategy: false);
    });

    test(
        'whose owed read comes back as rows the store will not keep has it '
        'recorded as refused and ends saved; each later list saying viewer '
        'asks for it again on the read ladder, which stops with the access '
        'check', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.roles[strategyId] = StoreReadRole.viewer;
        editOnBLosesAccess(world);
        final lostAt = world.async.elapsed;
        discardHeld(world);
        world.server.overrideRead = (call) => call.page == pageId
            ? const StoreReadUnreadable('unreadable rows',
                point: stampedWhenAnswered)
            : null;
        world.settle(const Duration(hours: 2));
        expect(
          readsSince(world, lostAt).where((read) => read.endsWith('page p1')),
          [
            '2 s page p1',
            '540 s page p1',
            '542 s page p1',
            '546 s page p1',
            '554 s page p1',
            '570 s page p1',
            '602 s page p1',
            '666 s page p1',
            '794 s page p1',
            '1050 s page p1',
            '1562 s page p1',
            '2162 s page p1',
            '2762 s page p1',
          ],
        );
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());
        expect(world.face(), isNull);
        quietUntilAsked(
          world,
          retried: ['0 s list', '0 s page p1', '2 s page p1'],
        );
      }, addStrategy: false);
    });
  });

  group('someone removed, with a read owed', () {
    test(
        'after a refused send: the refused access check records the owed page '
        'as refused, the held change stays outstanding with its reason, and '
        'after Discard it ends saved', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.overrideRead = (call) => forbidden;
        final from = world.async.elapsed;
        editOnBLosesAccess(world);
        expect(readsSince(world, from), ['0 s list']);
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());
        expect(pending(world), ['move-1', 'rename-b']);
        expect(world.face(), Face.editAccessLost);
        int? held;
        heldFromServer(world.store, servedAccount, strategyId)
            .then((value) => held = value);
        world.settle(const Duration(milliseconds: 1));
        expect(held, 2);

        final lostAt = world.async.elapsed;
        discardHeld(world);
        world.settle(const Duration(hours: 2));
        expect(readsSince(world, lostAt), [
          '540 s list',
          '1140 s list',
          '1740 s list',
          '2340 s list',
          '2940 s list',
        ]);
        expect(world.face(), isNull);
        quietUntilAsked(world, retried: ['0 s list']);
        expect(world.face(), isNull);
      }, addStrategy: false);
    });

    test(
        'with no send since the removal: the owed page read refused as '
        'FORBIDDEN marks edit access lost and records the page as refused, '
        'and the strategy ends saved', () {
      inWorld((world) {
        conflictOwesPageA(world);
        discardInGoodStanding(world, 'move-1');
        expect(standingOf(world.cloud().queue), Standing.good);
        final confirmed = world.cloud().queue.strategy.accessConfirmedAt;
        final next = world.cloud().queue.nextAttempt;
        world.server.overrideRead = (call) => forbidden;
        final from = world.async.elapsed;
        world.settle(const Duration(hours: 2));
        final facts = world.cloud().queue.strategy;
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(facts.accessLostAt, next);
        expect(facts.accessLostAt, greaterThan(confirmed));
        expect(world.cloud().queue.attempts.containsKey(next), isFalse);
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());
        expect(readsSince(world, from).first, endsWith('page p1'));
        expect(readsSince(world, from), hasLength(lessThanOrEqualTo(7)));
        expect(world.face(), isNull);
        quietUntilAsked(world, retried: ['0 s list']);
        expect(world.face(), isNull);
      }, addStrategy: false);
    });

    test(
        'with work unsent and no send since the removal: the refused read '
        'leaves the work outstanding as edit access lost, with Discard', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.overrideRead = (call) => forbidden;
        world.settle(const Duration(minutes: 1));
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(pending(world), ['move-1']);
        expect(world.face(), Face.editAccessLost);
        int? held;
        heldFromServer(world.store, servedAccount, strategyId)
            .then((value) => held = value);
        world.settle(const Duration(milliseconds: 1));
        expect(held, 1);
        discardHeld(world);
        expect(world.face(), isNull);
      }, addStrategy: false);
    });

    test(
        'shared again as an editor: the next list read confirms access and '
        'pays the list, the page read the sender makes again pays the page, '
        'and an edit is sent and lands', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.overrideRead = (call) => forbidden;
        editOnBLosesAccess(world);
        discardHeld(world);
        world.settle(const Duration(hours: 2));
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());

        world.server
          ..overrideRead = null
          ..roles[strategyId] = StoreReadRole.editor;
        final shared = world.async.elapsed;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(minutes: 1));
        expect(readsSince(world, shared), ['0 s list', '0 s page p1']);
        expect(standingOf(world.cloud().queue), Standing.good);
        expect(owedReads(world.cloud().queue), isEmpty);
        expect(refusedReads(world.cloud().queue), 0);
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
        expect(world.face(), isNull);

        world.commitMove(2);
        world.settle(const Duration(minutes: 1));
        expect(pending(world), isEmpty);
        expect(world.face(), isNull);
      }, addStrategy: false);
    });
  });

  group('reads counted on the test clock, from the moment access is lost', () {
    test(
        'a viewer with two owed pages: one list read, each page once, then '
        'nothing past the ten-minute mark but the next access check; on main '
        'the pages are never read', () {
      inWorld((world) {
        owesTwoPages(world);
        world.server
          ..roles[strategyId] = StoreReadRole.viewer
          ..overrideRead = null;
        final from = world.async.elapsed;
        sendRefusedForAccess(world);
        world.settle(const Duration(minutes: 11));
        expect(timeline(world, from), [
          '0.18 s list',
          '0.18 s page p1',
          '0.18 s page p2',
          '600.18 s list',
        ]);
        world.settle(const Duration(hours: 3));
        expect(timeline(world, from), [
          '0.18 s list',
          '0.18 s page p1',
          '0.18 s page p2',
          ...accessChecks,
        ]);
        expect(owedReads(world.cloud().queue), isEmpty);
        quietUntilAsked(world, retried: ['0 s list']);
      }, addStrategy: false);
    });

    test(
        'a viewer whose stored role still says owner reads no page until the '
        'access read stores viewer, then each owed page once', () {
      inWorld((world) {
        owesTwoPages(world);
        world.server
          ..roles[strategyId] = StoreReadRole.viewer
          ..overrideRead = null
          ..answerReadNext(strategyId, (call) async {
            await Future<void>.delayed(const Duration(seconds: 5));
            return world.server
                .answerNow(ReadCall(strategyId, null, call.account));
          });
        final from = world.async.elapsed;
        sendRefusedForAccess(world);
        world.settle(const Duration(seconds: 4));
        expect(world.cloud().role, const RoleKnown(CloudRole.owner));
        expect(timeline(world, from), ['0.18 s list']);
        world.settle(const Duration(minutes: 11));
        expect(world.cloud().role, const RoleKnown(CloudRole.viewer));
        expect(timeline(world, from), [
          '0.18 s list',
          '5.18 s page p1',
          '5.18 s page p2',
          '605.18 s list',
        ]);
        expect(owedReads(world.cloud().queue), isEmpty);
      }, addStrategy: false);
    });

    test(
        'someone removed, after a refused send: six list reads and no page '
        'read, as on main, and both owed pages recorded as refused', () {
      inWorld((world) {
        owesTwoPages(world);
        world.server.overrideRead = (call) => forbidden;
        final from = world.async.elapsed;
        sendRefusedForAccess(world);
        world.settle(const Duration(hours: 3));
        expect(timeline(world, from), ['0.18 s list', ...accessChecks]);
        expect(refusedReads(world.cloud().queue), 2);
        quietUntilAsked(world, retried: ['0 s list']);
      }, addStrategy: false);
    });

    test(
        'someone removed, with no send since: the refused page read is made '
        'once and never asked again from that record, then the access check '
        'reads the list at once and on its rung; seven reads, where main '
        'makes six of page p1', () {
      inWorld((world) {
        owesTwoPages(world);
        final from = world.async.elapsed;
        world.server.overrideRead = (call) => forbidden;
        world.settle(const Duration(hours: 3));
        expect(timeline(world, from), [
          '0.18 s page p1',
          '0.18 s list',
          ...accessChecks,
        ]);
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(refusedReads(world.cloud().queue), 2);
        quietUntilAsked(world, retried: ['0 s list']);
      }, addStrategy: false);
    });
  });

  group('a page read refused as FORBIDDEN while the page list says owner', () {
    List<String> eventsOf(World world, int from) => [
          for (final event in world.written().skip(from))
            switch (event) {
              BaseArrived(:final base) => 'BaseArrived ${base.runtimeType}',
              _ => '${event.runtimeType}',
            },
        ];

    ({List<String> events, List<String> reads}) race({required bool live}) {
      late ({List<String> events, List<String> reads}) seen;
      inWorld((world) {
        world.server.overrideRead = (call) => call.page != null ? lost : null;
        world.server.answerNext(strategyId, rowReplaced);
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        expect(owedReads(world.cloud().queue), {const PageResult(pageId)});
        discardInGoodStanding(world, 'move-1');
        world.server.overrideRead = null;
        final events = world.written().length;
        final from = world.async.elapsed;
        StoreReadRefused refusedNow() => StoreReadRefused(
              StoreReadRefusal.forbidden,
              'forbidden',
              point: world.server.stamp(),
            );
        if (live) {
          world.sender
            ..liveOpened(strategyId, const ReadOfPage(pageId))
            ..liveArrived(
              strategyId,
              const ReadOfPage(pageId),
              servedAccount,
              refusedNow(),
            )
            ..liveClosed(strategyId, const ReadOfPage(pageId));
        } else {
          world.server.answerReadWith(strategyId, refusedNow());
          world.sender.retryNow(strategyId);
        }
        world.settle(const Duration(minutes: 11));
        expect(standingOf(world.cloud().queue), Standing.good);
        expect(owedReads(world.cloud().queue), isEmpty);
        expect(refusedReads(world.cloud().queue), 0);
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
        expect(world.face(), isNull);
        seen = (
          events: eventsOf(world, events),
          reads: timeline(world, from),
        );
      });
      return seen;
    }

    test(
        'once (a role that changed between the two reads), one-shot or live: '
        'the list is read at once and confirms, the page is read again and '
        'paid, and both end in good standing with nothing refused stored; '
        'the page is read again 2 s after a one-shot refusal and 32 s after a '
        'live one, the time p1\'s own ladder gives after its earlier lost '
        'reads', () {
      final oneShot = race(live: false);
      final live = race(live: true);
      expect(oneShot.events, [
        'ConnectionReturned',
        'ReadRefusedForAccess',
        'ConnectionReturned',
        'BaseArrived HeaderRead',
        'EditAccessConfirmed',
        'ConnectionReturned',
        'BaseArrived PageRead',
      ]);
      expect(live.events, oneShot.events);
      expect(oneShot.reads, ['0.0 s page p1', '0.0 s list', '2.0 s page p1']);
      expect(live.reads, ['0.0 s list', '32.0 s page p1']);
    });

    test(
        'every time: six page reads and six list reads, then none for the '
        'rest of the hour; standing is good, sends go, and the chip shows the '
        'refused read until a retry asks again', () {
      inWorld((world) {
        world.server.overrideRead = (call) => call.page != null ? lost : null;
        world.server.answerNext(strategyId, rowReplaced);
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        discardInGoodStanding(world, 'move-1');
        world.server.overrideRead =
            (call) => call.page == pageId ? forbidden : null;
        final from = world.async.elapsed;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(hours: 1));
        final reads = timeline(world, from);
        expect(reads.where((read) => read.endsWith('page p1')), hasLength(6));
        expect(reads.where((read) => read.endsWith('list')), hasLength(6));
        expect(reads, hasLength(12));
        final stopped = world.async.elapsed;
        world.settle(const Duration(hours: 2));
        expect(timeline(world, stopped), isEmpty);
        expect(standingOf(world.cloud().queue), Standing.good);
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());
        expect(world.face(), Face.unreadableWork);
        final sends = world.server.calls.length;
        world.commitRename(strategyId, 'after-the-stop');
        world.settle(const Duration(seconds: 5));
        expect(world.server.calls, hasLength(sends + 1));
        expect(pending(world), isEmpty);
        final asked = world.async.elapsed;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(seconds: 1));
        expect(timeline(world, asked).first, '0.0 s page p1');
      });
    });

    test(
        'stopped after six refusals, then a live answer of the page is taken: '
        'the stop is cleared, and new work landed on the page is read', () {
      inWorld((world) {
        world.server.overrideRead = (call) => call.page != null ? lost : null;
        world.server.answerNext(strategyId, rowReplaced);
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        discardInGoodStanding(world, 'move-1');
        world.server.overrideRead =
            (call) => call.page == pageId ? forbidden : null;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(hours: 1));
        expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());

        world.server.overrideRead = null;
        const page = ReadOfPage(pageId);
        world.sender
          ..liveOpened(strategyId, page)
          ..liveArrived(
            strategyId,
            page,
            servedAccount,
            world.server.answerNow(ReadCall(strategyId, pageId, servedAccount)),
          );
        world.settle(const Duration(seconds: 1));
        world.sender.liveClosed(strategyId, page);
        world.settle(const Duration(seconds: 1));
        expect(owedReads(world.cloud().queue), isEmpty);

        final from = world.async.elapsed;
        world.commitMove(2);
        world.settle(const Duration(minutes: 2));
        expect(pending(world), isEmpty);
        expect(
          timeline(world, from).where((read) => read.endsWith('page p1')),
          isNotEmpty,
        );
      });
    });

    test(
        'five lost reads and then one FORBIDDEN refusal count one refusal: the '
        'list says viewer, and the page is read again and answered', () {
      inWorld((world) {
        world.server.overrideRead = (call) => call.page != null ? lost : null;
        world.server.answerNext(strategyId, rowReplaced);
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        discardInGoodStanding(world, 'move-1');
        var pageReads = 0;
        world.server.overrideRead = (call) {
          if (call.page != pageId) return null;
          pageReads++;
          return switch (pageReads) {
            <= 5 => lost,
            6 => forbidden,
            _ => null,
          };
        };
        world.server.roles[strategyId] = StoreReadRole.viewer;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(minutes: 10));
        expect(pageReads, 7);
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(world.cloud().role, const RoleKnown(CloudRole.viewer));
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
        expect(world.sender.readMemory(strategyId).settle['page p1'], isNull);
        expect(world.face(), isNull);
      });
    });

    test(
        'two pages refused every time: six refusals each, twelve page reads '
        'and twelve list reads, then none', () {
      inWorld((world) {
        owesTwoPages(world);
        world.store.record(servedAccount, strategyId, [
          const UserDiscarded('move-1'),
          const UserDiscarded('add-b'),
        ]);
        world.settle(const Duration(milliseconds: 1));
        expect(pending(world), isEmpty);
        world.server.overrideRead =
            (call) => call.page != null ? forbidden : null;
        final from = world.async.elapsed;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(hours: 1));
        final reads = timeline(world, from);
        expect(reads.where((read) => read.endsWith('page p1')), hasLength(6));
        expect(reads.where((read) => read.endsWith('page p2')), hasLength(6));
        expect(reads.where((read) => read.endsWith('list')), hasLength(12));
        final stopped = world.async.elapsed;
        world.settle(const Duration(hours: 2));
        expect(timeline(world, stopped), isEmpty);
        expect(standingOf(world.cloud().queue), Standing.good);
      }, addStrategy: false);
    });

    test(
        'every time, with a reconnect every ten minutes: each connection '
        'buys one round of six page reads and six list reads, 72 in the '
        'hour', () {
      inWorld((world) {
        world.server.overrideRead = (call) => call.page != null ? lost : null;
        world.server.answerNext(strategyId, rowReplaced);
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        discardInGoodStanding(world, 'move-1');
        world.server.overrideRead =
            (call) => call.page == pageId ? forbidden : null;
        final from = world.async.elapsed;
        world.sender.retryNow(strategyId);
        for (var n = 0; n < 6; n++) {
          world.settle(const Duration(minutes: 10));
          world.connection = world.connection! + 1;
        }
        final reads = timeline(world, from);
        expect(reads.where((read) => read.endsWith('page p1')), hasLength(36));
        expect(reads, hasLength(72));
        for (var n = 0; n < 6; n++) {
          final round = [
            for (final read in reads)
              if (double.parse(read.split(' ').first) ~/ 600 == n) read,
          ];
          expect(round, hasLength(12), reason: 'connection ${n + 1}');
        }
      });
    });

    test(
        'with a lost send backing off: the held resend goes at its own retry '
        'time or at the confirmation, whichever is later, not at the '
        'ten-minute access mark', () {
      inWorld((world) {
        world.settle();
        world.server.answerWith(
          strategyId,
          const StoreBatchLost(TransportFailure.network, 'lost'),
        );
        world.commitMove(1);
        world.settle(const Duration(milliseconds: 500));
        expect(world.server.calls, hasLength(1));
        world.server.answerReadWith(strategyId, forbidden);
        world.sender.owesFreshRead(strategyId, const ReadOfPage(pageId));
        world.settle(const Duration(milliseconds: 100));
        final retryAt = [
          for (final view in world.views())
            for (final hold in view.holds)
              if (hold case UntilRetryTime(:final at)) at,
        ].single;
        world.settle(const Duration(seconds: 10));
        final confirmedAt = [
          for (final call in world.server.readCalls)
            if (call.page == null) call.at!,
        ].last;
        expect(world.server.calls, hasLength(2));
        expect(
          world.server.calls[1].at,
          retryAt.isAfter(confirmedAt) ? retryAt : confirmedAt,
        );
        expect(world.queueLength(), 0);
      });
    });
  });

  group('someone removed and given access back', () {
    void removedAndStopped(World world) {
      conflictOwesPageA(world);
      world.server.overrideRead = (call) => forbidden;
      editOnBLosesAccess(world);
      discardHeld(world);
      world.settle(const Duration(hours: 1));
      expect(world.sender.accessCheckStopped(strategyId), isTrue);
      expect(world.cloud().queue.shown.pageRead(pageId), isA<ReadRefused>());
    }

    void sharedBack(World world, StoreReadRole role) {
      world.server
        ..overrideRead = null
        ..roles[strategyId] = role;
      final page = world.server.rows[strategyId]!.page(pageId)!;
      world.server.teammate(
        strategyId,
        PagePatchOp(
          opId: 'owner-renames-${role.name}',
          pagePublicId: pageId,
          expectedPageRevision: revisionOf(page)!,
          name: 'Shared back',
        ),
      );
    }

    test(
        'as an editor while the strategy is open: the live list that says '
        'editor sends the access read at once, which confirms access', () {
      inWorld((world) {
        conflictOwesPageA(world);
        world.server.overrideRead = (call) => forbidden;
        world.openInEditor(strategyId);
        editOnBLosesAccess(world);
        discardHeld(world);
        world.settle(const Duration(minutes: 20));
        sharedBack(world, StoreReadRole.editor);
        final from = world.async.elapsed;
        world.sender
          ..liveOpened(strategyId, const ReadOfList())
          ..liveArrived(
            strategyId,
            const ReadOfList(),
            servedAccount,
            world.server.answerNow(ReadCall(strategyId, null, servedAccount)),
          );
        world.settle(const Duration(seconds: 5));
        expect(timeline(world, from), ['2.0 s list', '2.0 s page p1']);
        expect(world.written().whereType<EditAccessConfirmed>(), hasLength(1));
        expect(standingOf(world.cloud().queue), Standing.good);
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
      }, addStrategy: false);
    });

    test(
        'as a viewer after the access check stopped: nothing is read until a '
        'retry, which reads the list and then the refused page once', () {
      inWorld((world) {
        removedAndStopped(world);
        sharedBack(world, StoreReadRole.viewer);
        final from = world.async.elapsed;
        world.settle(const Duration(hours: 1));
        expect(timeline(world, from), isEmpty);
        expect(world.face(), isNull);
        final asked = world.async.elapsed;
        world.sender.retryNow(strategyId);
        world.settle(const Duration(minutes: 1));
        expect(timeline(world, asked), ['0.0 s list', '0.0 s page p1']);
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(world.cloud().role, const RoleKnown(CloudRole.viewer));
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
        expect(world.face(), isNull);
      }, addStrategy: false);
    });

    test(
        'as an editor after the access check stopped: the strategy stays lost '
        'until the player opens it or presses retry, then one list read '
        'confirms access', () {
      inWorld((world) {
        removedAndStopped(world);
        sharedBack(world, StoreReadRole.editor);
        final from = world.async.elapsed;
        world.settle(const Duration(hours: 1));
        expect(timeline(world, from), isEmpty);
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(world.face(), isNull);
        final opened = world.async.elapsed;
        world.openInEditor(strategyId);
        world.settle(const Duration(minutes: 1));
        expect(timeline(world, opened), ['0.0 s list', '0.0 s page p1']);
        expect(standingOf(world.cloud().queue), Standing.good);
        expect(
          world.cloud().queue.shown.pageRead(pageId),
          const ReadThisSession(),
        );
        expect(world.face(), isNull);
      }, addStrategy: false);
    });
  });
}
