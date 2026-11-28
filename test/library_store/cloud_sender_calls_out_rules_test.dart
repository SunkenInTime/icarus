import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show pageId, servedAccount, strategyId;
import 'sender_world.dart';

void holdAnswer(World world, Duration after, {String id = strategyId}) =>
    world.server.answerNext(id, (call) async {
      final outcome = world.server.applyAll(call);
      await Future<void>.delayed(after);
      return outcome;
    });

void gatedAnswer(World world, Future<void> gate, String id) =>
    world.server.answerNext(id, (call) async {
      final outcome = world.server.applyAll(call);
      await gate;
      return outcome;
    });

double? heldRotation(World world) {
  HeldOnPage? held;
  world.sender.store
      .heldOnPage(strategyId, pageId)
      .then((value) => held = value);
  world.async.flushMicrotasks();
  final row = held!.elements[world.firstElement().publicId]! as LiveElement;
  return (row.payload.data.toJson() as Map)['rotation'] as double?;
}

void teammateLive(World world, int n) {
  world.teammateRotates(n);
  world.sender.liveArrived(
    strategyId,
    const ReadOfPage(pageId),
    servedAccount,
    world.server.answerNow(ReadCall(strategyId, pageId, servedAccount)),
  );
}

List<String> callsAfter(World world, int before) =>
    [for (final call in world.server.calls.skip(before)) call.strategyId];

List<String> answeredInOrder(World world, int before) => [
      for (final report in world.sender.store.reports.skip(before))
        if (report case EventsWritten(:final strategyId, :final events)
            when events.any((event) => event is OpAnswered))
          strategyId,
    ];

void main() {
  group('the ceiling', () {
    test(
        'two strategies wait at the ceiling: when calls free up, the one '
        'served longer ago goes first, whatever order their edits came in', () {
      inWorld((world) {
        const busy = [strategyId, 'other-0', 'other-1', 'other-2'];
        for (final id in [...busy.skip(1), 'waiter-a', 'waiter-z']) {
          world.addOtherStrategy(id: id);
        }
        world.settle();
        world.commitRename('waiter-z', 'served-z');
        world.settle();
        world.commitRename('waiter-a', 'served-a');
        world.settle();
        final before = world.server.calls.length;
        for (final id in busy) {
          holdAnswer(world, const Duration(seconds: 20), id: id);
        }
        world.commitMove(1);
        for (final id in busy.skip(1)) {
          world.commitRename(id, 'busy-$id');
        }
        world.settle();
        expect(callsAfter(world, before), unorderedEquals(busy));
        world.commitRename('waiter-a', 'waiting-a');
        world.commitRename('waiter-z', 'waiting-z');
        world.settle();
        expect(callsAfter(world, before), hasLength(timing.callsOut));
        expect(world.sender.waitingOn('waiter-z'), StallExit.callsCeiling);
        expect(world.sender.waitingOn('waiter-a'), StallExit.callsCeiling);
        world.settle(const Duration(seconds: 20));
        expect(
          callsAfter(world, before).skip(timing.callsOut),
          ['waiter-z', 'waiter-a'],
        );
      });
    });

    test(
        'sends and reads both count toward the ceiling: two of each out, and a '
        'fifth strategy\'s send waits for one of them', () {
      inWorld((world) {
        for (final id in ['other-0', 'other-1', 'other-2', 'other-3']) {
          world.addOtherStrategy(id: id);
        }
        world.settle();
        final sends = world.server.calls.length;
        for (final id in [strategyId, 'other-0']) {
          holdAnswer(world, const Duration(seconds: 20), id: id);
        }
        for (final id in ['other-1', 'other-2']) {
          world.server.answerReadNext(id, (call) async {
            await Future<void>.delayed(const Duration(seconds: 20));
            return world.server.answerNow(call);
          });
          world.sender.owesFreshRead(id, const ReadOfList());
        }
        world.commitMove(1);
        world.commitRename('other-0', 'busy-0');
        world.settle();
        expect(world.sender.callOf(strategyId), isA<SendOut>());
        expect(world.sender.callOf('other-0'), isA<SendOut>());
        expect(world.sender.callOf('other-1'), isA<ReadOut>());
        expect(world.sender.callOf('other-2'), isA<ReadOut>());
        world.commitRename('other-3', 'waiting');
        world.settle(const Duration(seconds: 5));
        expect(world.sender.waitingOn('other-3'), StallExit.callsCeiling);
        expect(callsAfter(world, sends), isNot(contains('other-3')));
        world.settle(const Duration(seconds: 16));
        expect(callsAfter(world, sends), contains('other-3'));
      });
    });
  });

  group('no new call while an answer waits to be written', () {
    test(
        'an answer that arrives while another strategy is claiming: the claim '
        'is given back, and that strategy\'s send goes only after the answer '
        'is written', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        final otherCalls = world.server.calls.length;
        DateTime? written;
        world.sender.views.listen((view) {
          if (view.strategies[strategyId] case final note?
              when written == null &&
                  note.startsWith('sent attempt') &&
                  !note.contains('waiting for its answer')) {
            written = start.add(world.async.elapsed);
          }
        });
        holdAnswer(world, const Duration(seconds: 3));
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        world.slowStore.claimWaits = const Duration(seconds: 2);
        world.commitRename(otherStrategy, 'claimed-across');
        world.settle(const Duration(seconds: 10));
        expect(
          world.written(otherStrategy).whereType<ClaimReleased>(),
          hasLength(1),
        );
        final sent = [
          for (final call in world.server.calls.skip(otherCalls))
            if (call.strategyId == otherStrategy) call,
        ];
        expect(sent, hasLength(1));
        expect(sent.single.opIds, ['claimed-across']);
        expect(written, isNotNull);
        expect(sent.single.at!.isBefore(written!), isFalse);
        expect(world.queueLength(otherStrategy), 0);
      });
    });

    test(
        'a pausing answer whose preparation is slow holds every other call '
        'until it is written, and then sending stays held', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        final before = world.server.calls.length;
        world.server.answerNext(strategyId, (call) async {
          await Future<void>.delayed(const Duration(seconds: 2));
          world.server.lookup = () async {
            await Future<void>.delayed(const Duration(seconds: 3));
            return (
              client: world.server.client,
              connection: world.server.connection,
            );
          };
          return const StoreBatchRefusedWhole(
            BatchRefusal.upgradeRequired,
            point: stampedWhenAnswered,
          );
        });
        world.commitMove(1);
        world.settle(const Duration(seconds: 2));
        expect(world.sender.callOf(strategyId), isA<SendOut>());
        world.settle(const Duration(milliseconds: 300));
        expect(world.sender.callOf(strategyId), isA<SendPreparing>());
        expect(world.sender.busy, isTrue,
            reason: 'the answer is being prepared');
        world.commitRename(otherStrategy, 'ready');
        world.settle(const Duration(seconds: 2));
        expect(world.sender.upgradeAsked, isFalse, reason: 'still preparing');
        expect(callsAfter(world, before), [strategyId]);
        world.settle(const Duration(seconds: 10));
        world.server.lookup = null;
        expect(world.sender.upgradeAsked, isTrue);
        world.settle(const Duration(seconds: 30));
        expect(callsAfter(world, before), [strategyId]);
      });
    });
  });

  test(
      'answers waiting together are written in the order their strategies '
      'were last served, not the order their calls went out', () {
    inWorld((world) {
      for (final id in ['other-0', 'other-1']) {
        world.addOtherStrategy(id: id);
      }
      world.settle();
      final gate = Completer<void>();
      final before = world.sender.store.reports.length;
      gatedAnswer(world, gate.future, strategyId);
      world.commitMove(1);
      world.settle(const Duration(milliseconds: 500));
      for (final id in ['other-0', 'other-1']) {
        gatedAnswer(world, gate.future, id);
        world.commitRename(id, 'gated-$id');
        world.settle(const Duration(milliseconds: 500));
      }
      expect(world.sender.callOf('other-1'), isA<SendOut>());
      teammateLive(world, 1);
      world.settle(const Duration(milliseconds: 500));
      expect(heldRotation(world), 1.0, reason: 'taken, so served last');
      world.slowStore.answerWritesWait = const Duration(seconds: 1);
      gate.complete();
      world.settle(const Duration(seconds: 5));
      expect(
        answeredInOrder(world, before),
        ['other-0', 'other-1', strategyId],
      );
    });
  });

  group('a wake is never lost while answers are being written', () {
    test(
        'a live result for a strategy whose answer was just written with a '
        'retry time, arriving while another strategy\'s answer is being '
        'written, is taken at once', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        final gate = Completer<void>();
        world.server.answerReadNext(strategyId, (call) async {
          await gate.future;
          return const StoreReadLost(TransportFailure.network, 'lost');
        });
        world.sender.owesFreshRead(strategyId, const ReadOfList());
        world.settle(const Duration(milliseconds: 100));
        expect(world.sender.callOf(strategyId), isA<ReadOut>());
        gatedAnswer(world, gate.future, otherStrategy);
        world.commitRename(otherStrategy, 'gated');
        world.settle(const Duration(milliseconds: 500));
        expect(world.sender.callOf(otherStrategy), isA<SendOut>());
        world.slowStore.answerWritesWait = const Duration(seconds: 1);
        Timer(const Duration(milliseconds: 300), () => teammateLive(world, 7));
        gate.complete();
        world.settle(const Duration(milliseconds: 1500));
        expect(
          heldRotation(world),
          7.0,
          reason: 'taken without waiting for the lost read\'s retry',
        );
      });
    });

    test(
        'a live result held behind a read of the same page is taken as soon '
        'as that read times out, not after the read\'s retry', () {
      inWorld((world) {
        world.server.answerReadNext(
          strategyId,
          (call) => Completer<StoreReadOutcome>().future,
        );
        world.sender.owesFreshRead(strategyId, const ReadOfPage(pageId));
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(strategyId), isA<ReadOut>());
        world.settle(const Duration(seconds: 9));
        teammateLive(world, 3);
        world.settle(const Duration(seconds: 1));
        expect(heldRotation(world), isNot(3.0), reason: 'held behind the read');
        world.settle(timing.giveUpAfter - const Duration(seconds: 12));
        expect(world.sender.callOf(strategyId), isA<ReadOut>());
        world.settle(const Duration(milliseconds: 2100));
        expect(world.sender.callOf(strategyId), isNot(isA<ReadOut>()));
        expect(heldRotation(world), 3.0);
      });
    });
  });

  group('whatever throws, a call ends as answered or lost', () {
    test(
        'the report of a send throws: nothing goes out, the claim is given '
        'back, and the edit is sent exactly once', () {
      inWorld((world) {
        var once = true;
        world.slowStore.reportThrows = (report) {
          if (report is BatchSentAs && once) {
            once = false;
            return true;
          }
          return false;
        };
        final before = world.written().length;
        final sends = world.server.calls.length;
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        expect(once, isFalse, reason: 'the report threw');
        expect(world.server.calls.length - sends, 1);
        expect(world.server.calls.last.opIds, ['move-1']);
        expect(
          [
            for (final event in world.written().skip(before))
              switch (event) {
                BatchClaimed() => 'claimed',
                ClaimReleased() => 'given back',
                TransportFailed(:final failure) => 'failed ${failure.name}',
                OpAnswered(:final answer) => 'answered ${answer.runtimeType}',
                _ => null,
              },
          ].nonNulls,
          ['claimed', 'given back', 'claimed', 'answered AppliedAnswer'],
        );
        expect(world.server.appliedTimes[(strategyId, 'move-1')], 1);
        expect(world.sender.busy, isFalse);
        expect(world.queueLength(), 0);
      });
    });

    test(
        'the continuation throws after the answer: the call ends as lost, the '
        'edit is sent again once, and the server applies it once', () {
      inWorld((world) {
        world.server.answerNext(strategyId, (call) async {
          final outcome = world.server.applyAll(call);
          world.elapsedThrows.value = true;
          return outcome;
        });
        final before = world.written().length;
        final sends = world.server.calls.length;
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        expect(world.elapsedThrows.value, isFalse, reason: 'it threw');
        expect(
          [
            for (final event in world.written().skip(before))
              switch (event) {
                TransportFailed(:final failure) => 'failed ${failure.name}',
                OpAnswered(:final answer) => 'answered ${answer.runtimeType}',
                _ => null,
              },
          ].nonNulls,
          ['failed network', 'answered NoopAnswer'],
        );
        expect(world.server.calls.length - sends, 2);
        expect(world.server.appliedTimes[(strategyId, 'move-1')], 1);
        expect(world.sender.busy, isFalse);
        expect(world.queueLength(), 0);
      });
    });
  });

  group('a strategy removed from the store while its call is out', () {
    LibraryEditResult remove(World world) {
      LibraryEditResult? removed;
      world.store.editLibrary([const RemoveStrategy(otherStrategy)]).then(
        (value) => removed = value,
      );
      world.async.flushMicrotasks();
      return removed!;
    }

    test(
        'with a send out: the store refuses the removal, since the strategy '
        'has work outstanding, and the answer lands', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.settle();
        holdAnswer(world, const Duration(seconds: 3), id: otherStrategy);
        world.commitRename(otherStrategy, 'removed-while-out');
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(otherStrategy), isA<SendOut>());
        expect(
          remove(world),
          isA<Refused<LibraryEdited, LibraryRefusal>>().having(
            (refused) => refused.reason,
            'reason',
            isA<CloudWorkOutstanding>(),
          ),
        );
        world.settle(const Duration(seconds: 5));
        expect(world.holds(otherStrategy), isTrue);
        expect(world.queueLength(otherStrategy), 0);
        expect(world.sender.busy, isFalse);
      });
    });

    test(
        'with a read out and nothing queued: the removal is saved, the read\'s '
        'answer is handed to the store, which holds nothing for it, and the '
        'sender goes on with the rest', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        world.server.answerReadNext(otherStrategy, (call) async {
          await Future<void>.delayed(const Duration(seconds: 3));
          return world.server.answerNow(call);
        });
        world.sender.owesFreshRead(otherStrategy, const ReadOfList());
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(otherStrategy), isA<ReadOut>());
        expect(remove(world), isA<Saved<LibraryEdited, LibraryRefusal>>());
        world.settle(const Duration(seconds: 5));
        expect(
          world.sender.view.strategies[otherStrategy],
          contains('NoSuchStrategy($otherStrategy)'),
          reason: 'the store refuses a write for a strategy it does not hold',
        );
        expect(
          world.sender.store.reports.whereType<WriteNotMade>().where(
                (report) => report.strategyId == otherStrategy,
              ),
          hasLength(1),
        );
        expect(world.sender.callOf(otherStrategy), isA<NothingOut>());
        expect(world.holds(otherStrategy), isFalse);
        expect(world.sender.ended, isNull);
        expect(world.sender.busy, isFalse);
        final sends = world.server.calls.length;
        world.commitMove(1);
        world.settle();
        expect(world.server.calls.length - sends, 1);
        expect(world.queueLength(), 0);
      });
    });
  });

  test(
      'the connection drops and comes back while a send is out: the other '
      'strategies record the loss at once, the one with the call out after '
      'its answer if at all', () {
    inWorld((world) {
      world.addOtherStrategy();
      world.commitRename(otherStrategy, 'served');
      world.settle();
      final mine = world.written().length;
      final theirs = world.written(otherStrategy).length;
      holdAnswer(world, const Duration(seconds: 5));
      world.commitMove(1);
      world.settle(const Duration(seconds: 1));
      world.connection = null;
      world.settle(const Duration(seconds: 1));
      expect(
        world.written(otherStrategy).skip(theirs).whereType<ConnectionLost>(),
        hasLength(1),
        reason: 'recorded while the call was out',
      );
      world.connection = 2;
      world.settle(const Duration(seconds: 1));
      expect(world.sender.callOf(strategyId), isA<SendOut>());
      expect(world.written().skip(mine).whereType<ConnectionLost>(), isEmpty);
      world.settle(const Duration(seconds: 10));
      expect(world.written().skip(mine).whereType<ConnectionLost>(), isEmpty);
      expect(world.queueLength(), 0);
    });
  });

  for (final out in [true, false]) {
    test(
        'a live result while the user is still editing waits for the edits '
        'to settle, ${out ? 'with' : 'without'} a send out', () {
      inWorld((world) {
        if (out) {
          holdAnswer(world, const Duration(seconds: 10));
          world.commitMove(1);
          world.settle(const Duration(seconds: 1));
          expect(world.sender.callOf(strategyId), isA<SendOut>());
        }
        world.commitMove(2);
        teammateLive(world, 5);
        world.settle(timing.wait - const Duration(milliseconds: 80));
        expect(heldRotation(world), isNot(5.0), reason: 'still settling');
        world.settle(const Duration(milliseconds: 200));
        expect(heldRotation(world), 5.0);
        expect(
          world.sender.callOf(strategyId),
          out ? isA<SendOut>() : isNot(isA<CallOut>()),
        );
        world.settle(const Duration(seconds: 15));
      });
    });
  }
  preparationRules();
}

void slowFirstLookup(
  World world,
  Completer<({int client, int connection})> lookup,
) {
  var first = true;
  world.server.lookup = () {
    if (first) {
      first = false;
      return lookup.future;
    }
    return Future.value(
      (client: world.server.client, connection: world.server.connection),
    );
  };
}

void preparationRules() {
  group('a send\'s answer being prepared', () {
    test(
        'one strategy\'s slow preparation holds new calls, but not another '
        'strategy\'s live take', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        final sends = world.server.calls.length;
        final lookup = Completer<({int client, int connection})>();
        world.server.answerNext(otherStrategy, (call) async {
          final outcome = world.server.applyAll(call);
          slowFirstLookup(world, lookup);
          return outcome;
        });
        world.commitRename(otherStrategy, 'slow-to-prepare');
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(otherStrategy), isA<SendPreparing>());
        expect(world.sender.waitingOn(otherStrategy), StallExit.callOut);
        final reads = world.readsRecorded().length;
        world.sender.owesFreshRead(strategyId, const ReadOfList());
        world.settle(const Duration(seconds: 1));
        expect(
          world.readsRecorded().skip(reads),
          isEmpty,
          reason: 'no new call while an answer is being prepared',
        );
        teammateLive(world, 4);
        world.settle(const Duration(seconds: 1));
        expect(heldRotation(world), 4.0, reason: 'the live take went on');
        expect(world.sender.callOf(otherStrategy), isA<SendPreparing>());
        lookup.complete(
          (client: world.server.client, connection: world.server.connection),
        );
        world.settle(const Duration(seconds: 3));
        expect(world.sender.callOf(otherStrategy), isA<NothingOut>());
        expect(world.readsRecorded().skip(reads), contains('the page list'));
        expect(world.server.calls.length - sends, 1);
        expect(world.queueLength(otherStrategy), 0);
        world.server.lookup = null;
      });
    });

    test(
        'a ready answer for one strategy is written while another\'s answer '
        'is still being prepared', () {
      inWorld((world) {
        world.addOtherStrategy();
        world.commitRename(otherStrategy, 'served');
        world.settle();
        final lookup = Completer<({int client, int connection})>();
        world.server.answerNext(otherStrategy, (call) async {
          final outcome = world.server.applyAll(call);
          await Future<void>.delayed(const Duration(milliseconds: 500));
          slowFirstLookup(world, lookup);
          return outcome;
        });
        world.server.answerReadNext(strategyId, (call) async {
          await Future<void>.delayed(const Duration(seconds: 1));
          return world.server.answerNow(call);
        });
        final reads = world.readsRecorded().length;
        world.sender.owesFreshRead(strategyId, const ReadOfList());
        world.settle(const Duration(milliseconds: 100));
        expect(world.sender.callOf(strategyId), isA<ReadOut>());
        world.commitRename(otherStrategy, 'slow-to-prepare');
        world.settle(const Duration(seconds: 2));
        expect(world.sender.callOf(otherStrategy), isA<SendPreparing>());
        expect(world.readsRecorded().skip(reads), ['the page list']);
        expect(world.sender.callOf(strategyId), isA<NothingOut>());
        lookup.complete(
          (client: world.server.client, connection: world.server.connection),
        );
        world.settle(const Duration(seconds: 3));
        expect(world.queueLength(otherStrategy), 0);
        world.server.lookup = null;
      });
    });

    test(
        'the lost answer itself throws: the entry is removed, the claim is '
        'closed as lost on the next look, and the edit is sent once', () {
      inWorld((world) {
        final notes = <String>[];
        world.sender.views.listen((view) {
          if (view.strategies[strategyId] case final note?) notes.add(note);
        });
        world.server.answerNext(strategyId, (call) async {
          final outcome = world.server.applyAll(call);
          world.elapsedThrows.value = true;
          world.clockThrows.value = true;
          return outcome;
        });
        final sends = world.server.calls.length;
        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        expect(world.elapsedThrows.value, isFalse, reason: 'the reply threw');
        expect(world.clockThrows.value, isFalse, reason: 'the fallback threw');
        expect(
          notes.where((note) => note.contains('that no call answers')),
          hasLength(1),
          reason: 'the open claim was closed as lost, as after a restart',
        );
        expect(world.server.calls.length - sends, 2);
        expect(world.server.appliedTimes[(strategyId, 'move-1')], 1);
        expect(world.sender.busy, isFalse);
        expect(world.queueLength(), 0);
      });
    });
  });
}
