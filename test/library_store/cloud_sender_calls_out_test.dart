import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus/library_store/stall_exits.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show pageId, servedAccount, strategyId;
import 'sender_world.dart';

const closedAsLost = 'that no call answers';

void holdAnswer(World world, Duration after, {String id = strategyId}) =>
    world.server.answerNext(id, (call) async {
      final outcome = world.server.applyAll(call);
      await Future<void>.delayed(after);
      return outcome;
    });

final applied = <StoreBatchOutcome>[];

Completer<StoreBatchOutcome> neverAnswered(World world) {
  final answer = Completer<StoreBatchOutcome>();
  world.server.answerNext(strategyId, (call) {
    applied.add(world.server.applyAll(call));
    return answer.future;
  });
  return answer;
}

List<String> notesOf(World world, [String id = strategyId]) {
  final notes = <String>[];
  world.sender.views.listen((view) {
    if (view.strategies[id] case final note?) notes.add(note);
  });
  return notes;
}

List<String> endsOf(World world, int from) => [
      for (final event in world.written().skip(from))
        switch (event) {
          OpAnswered(:final answer) => 'answered ${answer.runtimeType}',
          TransportFailed(:final failure) => 'failed ${failure.name}',
          ConnectionLost() => 'connection lost',
          _ => null,
        },
    ].nonNulls.toList();

Map<String, Map<String, String>> storedNow(MemoryStorage storage) => {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };

({int revision, double? rotation}) heldRow(World world) {
  HeldOnPage? held;
  world.sender.store
      .heldOnPage(strategyId, pageId)
      .then((value) => held = value);
  world.async.flushMicrotasks();
  final row = held!.elements[world.firstElement().publicId]! as LiveElement;
  return (
    revision: row.revision,
    rotation: (row.payload.data.toJson() as Map)['rotation'] as double?,
  );
}

void main() {
  group('every way a call ends', () {
    test('an answer: written once, and the strategy has nothing out', () {
      inWorld((world) {
        final before = world.written().length;
        holdAnswer(world, const Duration(seconds: 5));
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(strategyId), isA<SendOut>());
        expect(endsOf(world, before), isEmpty);
        world.settle(const Duration(seconds: 5));
        expect(world.sender.callOf(strategyId), isA<NothingOut>());
        expect(endsOf(world, before), ['answered AppliedAnswer']);
        expect(world.queueLength(), 0);
      });
    });

    test(
        'no answer by the time the call is given up: the call ends as timed '
        'out, written by the call, and is never closed as lost', () {
      inWorld((world) {
        final notes = notesOf(world);
        final before = world.written().length;
        neverAnswered(world);
        world.commitMove(1);
        world.settle(timing.giveUpAfter - const Duration(seconds: 1));
        expect(world.sender.callOf(strategyId), isA<SendOut>());
        expect(endsOf(world, before), isEmpty);
        world.settle(const Duration(seconds: 2));
        expect(world.sender.callOf(strategyId), isA<NothingOut>());
        expect(endsOf(world, before).first, 'failed timeout');
        world.settle(const Duration(minutes: 1));
        expect(world.queueLength(), 0);
        expect(
          endsOf(world, before),
          ['failed timeout', 'answered NoopAnswer'],
          reason: 'one end for the timed-out attempt, one for the edit sent '
              'again',
        );
        final ended = {
          for (final event in world.written().skip(before))
            if (event case TransportFailed(:final attempt)) attempt,
          for (final event in world.written().skip(before))
            if (event case OpAnswered(:final attempt)) attempt,
        };
        expect(ended, hasLength(2), reason: 'two attempts, each ended once');
        expect(notes.where((note) => note.contains(closedAsLost)), isEmpty);
      });
    });

    for (final (name, failing)
        in <(String, Completer<StoreBatchOutcome> Function(World))>[
      ('never answers', neverAnswered),
      (
        'fails',
        (world) {
          final answer = Completer<StoreBatchOutcome>();
          world.server.answerNext(strategyId, (call) {
            world.server.applyAll(call);
            Timer(
              const Duration(seconds: 5),
              () => answer.completeError(StateError('the socket closed')),
            );
            return answer.future;
          });
          return answer;
        }
      ),
    ]) {
      test(
          'the connection drops while a send is out and the send $name: the '
          'call ends on its own, then the connection is recorded lost, and '
          'the same sender never closes it as lost', () {
        inWorld((world) {
          final notes = notesOf(world);
          final before = world.written().length;
          failing(world);
          world.commitMove(1);
          world.settle(const Duration(seconds: 1));
          world.connection = null;
          world.settle(const Duration(seconds: 1));
          expect(world.sender.callOf(strategyId), isA<SendOut>());
          expect(endsOf(world, before), isEmpty);
          world.settle(timing.giveUpAfter);
          expect(world.sender.callOf(strategyId), isA<NothingOut>());
          expect(endsOf(world, before), [
            name == 'fails' ? 'failed network' : 'failed timeout',
            'connection lost',
          ]);
          expect(notes.where((note) => note.contains(closedAsLost)), isEmpty);
        });
      });
    }

    for (final (name, end) in <(String, void Function(World))>[
      (
        'the sender is disposed, as sendOn does when it replaces it',
        (world) {
          world.sender.dispose();
        }
      ),
      (
        'the store shuts',
        (world) {
          unawaited(world.store.close());
          world.settle(const Duration(seconds: 1));
          expect(world.sender.ended, isNotNull);
        }
      ),
    ]) {
      test(
          '$name while a send is out: its late answer writes nothing, and the '
          'next sender closes the attempt as lost, as after a crash', () {
        final storage = MemoryStorage();
        final server = FakeServer();
        inWorld(
          (world) {
            world.addServedStrategy();
            final answer = neverAnswered(world);
            world.commitMove(1);
            world.settle(const Duration(seconds: 1));
            expect(world.sender.callOf(strategyId), isA<SendOut>());
            final open = openAttempts(world.cloud());
            expect(open, hasLength(1));
            end(world);
            expect(world.sender.busy, isFalse);
            final reports = world.sender.store.reports.length;
            final stored = storedNow(storage);
            answer.complete(applied.last);
            world.settle(const Duration(seconds: 5));
            expect(world.sender.store.reports, hasLength(reports));
            expect(
              storedNow(storage),
              stored,
              reason: 'the late answer changed nothing stored: the queue, '
                  'the open attempt and the rows are as they were',
            );
            expect(world.sender.callOf(strategyId), isA<NothingOut>());
            unawaited(world.store.close());
            world.async.flushMicrotasks();
          },
          storage: storage,
          server: server,
          addStrategy: false,
          keepOpen: true,
        );
        inWorld(
          (world) {
            world.settle(const Duration(minutes: 1));
            final written = [
              for (final event in world.written())
                if (event is AppRestarted || event is OpAnswered)
                  '${event.runtimeType}',
            ];
            expect(written.first, 'AppRestarted');
            expect(server.calls, hasLength(2));
            expect(world.queueLength(), 0);
            expect(server.anyAppliedTwice, isFalse);
          },
          storage: storage,
          server: server,
          addStrategy: false,
          clientId: 'client-2',
        );
      });
    }
  });

  test(
      'the sender is disposed while a send\'s answer is being prepared: it '
      'writes nothing once the lookup returns, and the next sender closes the '
      'attempt as lost and sends the edit once', () {
    final storage = MemoryStorage();
    final server = FakeServer();
    inWorld(
      (world) {
        world.addServedStrategy();
        final answer = neverAnswered(world);
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(strategyId), isA<SendOut>());
        final lookup = Completer<({int client, int connection})>();
        var looked = false;
        world.server.lookup = () {
          looked = true;
          return lookup.future;
        };
        answer.complete(applied.last);
        world.settle(const Duration(seconds: 1));
        expect(looked, isTrue, reason: 'the answer is being prepared');
        expect(world.sender.callOf(strategyId), isA<SendPreparing>());
        expect(world.sender.busy, isTrue);
        expect(
          world.written().whereType<OpAnswered>(),
          isEmpty,
          reason: 'the answer is not written while it is being prepared',
        );
        final reports = world.sender.store.reports.length;
        final stored = storedNow(storage);
        world.sender.dispose();
        world.server.lookup = null;
        lookup.complete(
          (client: world.server.client, connection: world.server.connection),
        );
        world.settle(const Duration(seconds: 5));
        expect(world.sender.callOf(strategyId), isA<NothingOut>());
        expect(world.sender.busy, isFalse);
        expect(world.sender.store.reports, hasLength(reports));
        expect(
          storedNow(storage),
          stored,
          reason: 'the answer prepared after the dispose changed nothing '
              'stored: the queue, the open attempt and the rows are as they '
              'were',
        );
        unawaited(world.store.close());
        world.async.flushMicrotasks();
      },
      storage: storage,
      server: server,
      addStrategy: false,
      keepOpen: true,
    );
    inWorld(
      (world) {
        world.settle(const Duration(minutes: 1));
        expect(
          [
            for (final event in world.written())
              if (event is AppRestarted) '${event.runtimeType}',
          ],
          ['AppRestarted'],
        );
        expect(server.calls, hasLength(2));
        expect(world.queueLength(), 0);
        expect(server.anyAppliedTwice, isFalse);
      },
      storage: storage,
      server: server,
      addStrategy: false,
      clientId: 'client-2',
    );
  });

  test(
      'a strategy\'s own call out is never closed as lost, however often its '
      'step runs while the call is out', () {
    inWorld((world) {
      final notes = notesOf(world);
      final before = world.written().length;
      holdAnswer(world, const Duration(seconds: 20));
      world.commitMove(1);
      world.settle(const Duration(seconds: 1));
      final open = openAttempts(world.cloud());
      expect(open, hasLength(1));
      for (var n = 0; n < 16; n++) {
        world.sender.wake();
        if (n.isEven) world.commitMove(2 + n);
        world.teammateRotates(n + 1);
        world.sender.liveArrived(
          strategyId,
          const ReadOfPage(pageId),
          servedAccount,
          world.server.answerNow(ReadCall(strategyId, pageId, servedAccount)),
        );
        world.settle(const Duration(milliseconds: 1100));
        expect(endsOf(world, before), isEmpty, reason: 'step $n');
        expect(openAttempts(world.cloud()), open, reason: 'step $n');
        final onServer = world.server.rows[strategyId]!
            .element(world.firstElement().publicId)! as LiveElement;
        expect(
          heldRow(world),
          (revision: onServer.revision, rotation: (n + 1).toDouble()),
          reason: 'step $n took the teammate\'s rotation while the send was '
              'out',
        );
      }
      world.settle(const Duration(seconds: 30));
      expect(endsOf(world, before).first, 'answered AppliedAnswer');
      expect(notes.where((note) => note.contains(closedAsLost)), isEmpty);
      expect(openAttempts(world.cloud()), isEmpty);
    });
  });

  group('one call out per strategy', () {
    test(
        'while a send is out the strategy gets no second batch and no read, '
        'and everything it owes goes after the answer', () {
      inWorld((world) {
        final sends = world.server.calls.length;
        final reads = world.server.readCalls.length;
        holdAnswer(world, const Duration(seconds: 10));
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        for (var n = 2; n < 6; n++) {
          world.commitMove(n);
          world.sender.owesFreshRead(strategyId, const ReadOfList());
          world.settle(const Duration(seconds: 1));
        }
        expect(world.server.calls.length - sends, 1);
        expect(world.server.readCalls.length - reads, 0);
        world.settle(const Duration(seconds: 30));
        expect(world.server.calls.length - sends, greaterThan(1));
        expect(
          [for (final call in world.server.readCalls.skip(reads)) '$call'],
          contains('list'),
        );
        expect(world.queueLength(), 0);
      });
    });

    for (final (shown, live) in [
      ('with its live result', true),
      ('with its watch silent', false),
    ]) {
      test(
          'a page shown $shown while its strategy\'s send is out at a normal '
          'answer time: the measured wait', () {
        inWorld(
          (world) {
            world.secondPageOnServer();
            world.sender.adopt(strategyId);
            world.settle();
            world.show(pageId);
            const answer = Duration(milliseconds: 300);
            const second = ReadOfPage('p2');
            final reads = world.server.readCalls.length;
            world.sender.liveOpened(strategyId, second);
            final opened = world.async.elapsed;
            if (!live) {
              world.settle(
                timing.firstLiveResult -
                    timing.wait -
                    const Duration(milliseconds: 100),
              );
            }
            holdAnswer(world, answer);
            world.commitMove(1);
            world.settle(timing.wait);
            expect(world.sender.callOf(strategyId), isA<SendOut>());
            final shownAt =
                live ? world.async.elapsed : opened + timing.firstLiveResult;
            if (!live) {
              world.settle(shownAt - world.async.elapsed);
              expect(
                world.cloud().queue.shown.content.containsKey('p2'),
                isFalse,
                reason: 'the page is not held before the first-result wait '
                    'ends',
              );
            }
            Duration? replied;
            if (live) {
              world.sender.liveArrived(
                strategyId,
                second,
                servedAccount,
                world.server.answerNow(
                  ReadCall(strategyId, 'p2', servedAccount),
                ),
              );
            }
            Duration? read;
            for (var tick = 0; tick < 400 && read == null; tick++) {
              world.async.elapse(const Duration(milliseconds: 10));
              if (replied == null &&
                  world.written().any((event) => event is OpAnswered)) {
                replied = world.async.elapsed;
              }
              if (world.cloud().queue.shown.content.containsKey('p2')) {
                read = world.async.elapsed - shownAt;
              }
            }
            final why = live
                ? 'the live result is taken while the send is out'
                : 'measured from the end of the first-result wait, with the '
                    'send answered ${answer.inMilliseconds} ms after it went '
                    'out';
            printOnFailure('$shown: page p2 held after $read ($why)');
            expect(read, isNotNull);
            if (live) {
              expect(read, lessThanOrEqualTo(const Duration(milliseconds: 10)));
              expect(world.server.readCalls.skip(reads), isEmpty);
            } else {
              expect(read, lessThanOrEqualTo(answer));
              final fetched = [
                for (final call in world.server.readCalls.skip(reads))
                  if (call.page == 'p2') call.at!.difference(start),
              ];
              expect(fetched, hasLength(1));
              expect(replied, isNotNull);
              expect(
                fetched.single,
                greaterThanOrEqualTo(
                    replied! - const Duration(milliseconds: 10)),
                reason: 'the fetch went out after the send\'s reply was '
                    'written',
              );
            }
            world.sender.liveClosed(strategyId, second);
            world.settle(const Duration(seconds: 30));
          },
          addStrategy: false,
        );
      });
    }
  });

  test(
      'while a read of a page is out, a live result of that page waits for the '
      'read\'s answer and one of the page list is taken at once', () {
    inWorld((world) {
      world.server.answerReadNext(strategyId, (call) async {
        await Future<void>.delayed(const Duration(seconds: 10));
        return world.server.answerNow(call);
      });
      world.sender.owesFreshRead(strategyId, const ReadOfPage(pageId));
      world.settle(const Duration(seconds: 1));
      expect(world.sender.callOf(strategyId), isA<ReadOut>());
      int pageResults() => world
          .written()
          .whereType<BaseArrived>()
          .where((result) => result.base is PageRead)
          .length;
      final pages = pageResults();
      final taken = world.sender.liveTaken;
      for (final read in const [ReadOfPage(pageId), ReadOfList()]) {
        world.sender.liveArrived(
          strategyId,
          read,
          servedAccount,
          world.server.answerNow(
            ReadCall(
              strategyId,
              switch (read) {
                ReadOfPage(:final page) => page,
                ReadOfList() => null,
              },
              servedAccount,
            ),
          ),
        );
      }
      world.settle(const Duration(seconds: 1));
      expect(world.sender.liveTaken - taken, 1);
      expect(pageResults(), pages);
      expect(world.sender.callOf(strategyId), isA<ReadOut>());
      world.settle(const Duration(seconds: 10));
      expect(pageResults() - pages, 2);
    });
  });

  group('the ceiling on calls out across strategies', () {
    test(
        'at most ${timing.callsOut} calls are out at once; a fifth '
        'strategy\'s send waits for an answer, then goes, the strategy '
        'served longest ago first', () {
      inWorld((world) {
        final others = [for (var n = 0; n < timing.callsOut; n++) 'other-$n'];
        for (final id in others) {
          world.addOtherStrategy(id: id);
        }
        world.settle();
        world.commitRename(others.first, 'served-first');
        world.settle();
        final before = world.server.calls.length;
        var most = 0;
        var out = 0;
        world.server.onCall = (call) {
          out++;
          if (out > most) most = out;
        };
        for (final id in [strategyId, ...others]) {
          world.server.answerNext(id, (call) async {
            final outcome = world.server.applyAll(call);
            await Future<void>.delayed(const Duration(seconds: 20));
            out--;
            return outcome;
          });
        }
        world.commitMove(1);
        for (final id in others) {
          world.commitRename(id, 'rename-$id');
        }
        world.settle(const Duration(seconds: 2));
        final first = [
          for (final call in world.server.calls.skip(before)) call.strategyId,
        ];
        expect(first, hasLength(timing.callsOut), reason: '$first');
        expect(first, isNot(contains(others.first)));
        expect(
          world.sender.waitingOn(others.first),
          StallExit.callsCeiling,
        );
        world.settle(const Duration(seconds: 17));
        expect(world.server.calls.skip(before), hasLength(timing.callsOut));
        world.settle(const Duration(seconds: 4));
        expect(
          [for (final call in world.server.calls.skip(before)) call.strategyId],
          [...first, others.first],
        );
        world.settle(const Duration(seconds: 30));
        expect(most, timing.callsOut);
        for (final id in [strategyId, ...others]) {
          expect(world.queueLength(id), 0, reason: id);
        }
      });
    });
  });

  group('nothing reads as idle or saved while a call is out', () {
    test(
        'a send out: the sender is busy, the stall row names the call, the '
        'published view says it waits, and none of it clears before the '
        'answer', () {
      inWorld((world) {
        holdAnswer(world, const Duration(seconds: 10));
        world.commitMove(1);
        world.settle(const Duration(seconds: 1));
        for (var n = 0; n < 8; n++) {
          expect(world.sender.busy, isTrue);
          expect(world.sender.waitingOn(strategyId), StallExit.callOut);
          expect(world.status(), contains('waiting for its answer'));
          expect(world.face(), isNotNull);
          world.settle(const Duration(seconds: 1));
        }
        world.settle(const Duration(seconds: 5));
        expect(world.sender.busy, isFalse);
        expect(world.sender.waitingOn(strategyId), isNot(StallExit.callOut));
        expect(world.face(), isNull);
      });
    });

    test('a read out: busy and named the same way, with the read\'s reason',
        () {
      inWorld((world) {
        world.server.answerReadNext(strategyId, (call) async {
          await Future<void>.delayed(const Duration(seconds: 10));
          return world.server.answerNow(call);
        });
        world.sender.owesFreshRead(strategyId, const ReadOfList());
        world.settle(const Duration(seconds: 1));
        expect(world.sender.callOf(strategyId), isA<ReadOut>());
        expect(world.sender.busy, isTrue);
        expect(world.sender.waitingOn(strategyId), StallExit.callOut);
        expect(world.sender.reading(strategyId), 'the queue asked for it');
        expect(
          world.status(),
          'reading the page list (the queue asked for it); waiting for its '
          'answer',
        );
        world.settle(const Duration(seconds: 10));
        expect(world.sender.busy, isFalse);
        expect(world.sender.reading(strategyId), isNull);
      });
    });
  });
}
