import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show StoreFact;
import 'package:icarus/strategy/store_save_facts.dart' show storeChangeTouches;
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus_library/icarus_library.dart'
    show ElementPatchOp, NeedsUser, PageDeleteOp, Version;

import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

void main() {
  group('the re-send after a restore', () {
    late List<Resend> answers;
    late int attempts;
    late StreamController<Object?> changes;
    late Completer<void> closed;

    Future<Resend> attempt() async {
      attempts++;
      return answers.length > 1 ? answers.removeAt(0) : answers.single;
    }

    ResendEnd? endOf(void Function(FakeAsync async) meanwhile) {
      ResendEnd? end;
      var finished = false;
      fakeAsync((async) {
        changes = StreamController<Object?>.broadcast();
        closed = Completer<void>();
        resendWhenRead(
          attempt: attempt,
          changes: changes.stream,
          until: closed.future,
        ).then((value) {
          end = value;
          finished = true;
        });
        async.flushMicrotasks();
        meanwhile(async);
        async.flushMicrotasks();
      });
      expect(finished, isTrue, reason: 'the listener never ended');
      return end;
    }

    setUp(() => attempts = 0);

    test('ends once its changes are sent, after the read it waited for', () {
      answers = [const ResendWaitsForRead(1), const Resent(1)];
      final end = endOf((async) => changes.add(null));
      expect(end, isA<ResendLanded>().having((e) => e.changes, 'changes', 1));
      expect(attempts, 2);
    });

    test('ends when nothing it waited to send is left in the queue', () {
      answers = [const ResendWaitsForRead(1), const NothingToResend()];
      final end = endOf((async) => changes.add(null));
      expect(end, isA<ResendLanded>().having((e) => e.changes, 'changes', 0));
    });

    test(
        'ends on any answer but "not read yet", and tries nothing after it, '
        'leaving the change held with its own reason', () {
      answers = [
        const ResendWaitsForRead(1),
        const ResendNotSaved('RowChangedAgain'),
      ];
      final end = endOf((async) {
        changes.add(null);
        async.flushMicrotasks();
        changes.add(null);
        changes.add(null);
      });
      expect(end, isA<ResendAnswered>());
      expect(attempts, 2);
    });

    test('ends when the strategy closes, and tries nothing after it', () {
      answers = [const ResendWaitsForRead(1)];
      final end = endOf((async) {
        closed.complete();
        async.flushMicrotasks();
        changes.add(null);
      });
      expect(end, isNull);
      expect(attempts, 1);
    });
  });

  void listRead(World world) {
    world.sender
      ..liveOpened(strategyId, const ReadOfList())
      ..liveArrived(
        strategyId,
        const ReadOfList(),
        servedAccount,
        world.server.answerNow(ReadCall(strategyId, null, servedAccount))
            as StoreReadAnswered,
      );
    world.settle(const Duration(seconds: 1));
  }

  test(
      'a re-send waiting for its page to be read writes nothing, so its own '
      'answer cannot wake it into another try', () {
    inWorld((world) {
      world.sender.hold('the move waits');
      final element = world.firstElement();
      final move = World.moveOf(element, 1, 'move-1');
      world.commit([
        ElementPatchOp(
          opId: move.opId,
          elementPublicId: move.elementPublicId,
          pagePublicId: pageId,
          expectedElementRevision: move.expectedElementRevision,
          payload: move.payload,
        ),
      ]);
      world.secondPageOnServer();
      world.server.teammate(
        strategyId,
        PageDeleteOp(
          opId: 'teammate-deletes',
          pagePublicId: pageId,
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      );
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      listRead(world);

      var attempts = 0;
      var changes = 0;
      final counting = world.store.changes.listen((_) => changes++);
      ResendEnd? end;
      resendWhenRead(
        attempt: () async {
          if (++attempts > 40) return const ResendNotSaved('gave up counting');
          return resendRefusedOnPage(
            world.store,
            servedAccount,
            strategyId,
            pageId,
            {move.opId: Version(element.revision)},
          );
        },
        changes: world.store.changes,
        until: Future<void>.delayed(const Duration(seconds: 5)),
      ).then((value) => end = value);
      world.async.flushMicrotasks();
      listRead(world);
      world.settle(const Duration(seconds: 10));
      counting.cancel();

      expect(attempts, 2);
      expect(changes, 1);
      expect(end, isNull);
    });
  });

  test(
      'a change arriving while a wait\'s check runs is checked again once '
      'that check finishes', () {
    fakeAsync((async) {
      final changes = StreamController<Object?>.broadcast();
      final running = Completer<void>();
      var ready = false;
      var checks = 0;
      String? answer;
      firstAnswer<String>(
        check: () async {
          checks++;
          final seen = ready;
          if (checks == 2) await running.future;
          return seen ? 'read' : null;
        },
        changes: changes.stream,
        giveUp: Future<void>.delayed(const Duration(seconds: 15)),
      ).then((value) => answer = value);
      async.flushMicrotasks();
      changes.add(null);
      async.flushMicrotasks();
      ready = true;
      changes.add(null);
      running.complete();
      async.flushMicrotasks();
      expect(answer, 'read');
      expect(checks, 3);
      async.elapse(const Duration(seconds: 16));
    });
  });

  test(
      'discarding a page\'s work saves, though the first discard already took '
      'the later change to the same item', () {
    inWorld((world) {
      world.sender.hold('the moves wait');
      final element = world.firstElement();
      ElementPatchOp onPage(int n) {
        final move = World.moveOf(element, n, 'move-$n');
        return ElementPatchOp(
          opId: move.opId,
          elementPublicId: move.elementPublicId,
          pagePublicId: pageId,
          expectedElementRevision: move.expectedElementRevision + n - 1,
          payload: move.payload,
        );
      }

      world.commit([onPage(1)]);
      world.commit([onPage(2)]);
      world.teammateDeletesPage(pageId);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      expect(world.queueLength(), 2);
      expect(
        world.views().map((view) => view.state),
        contains(isA<NeedsUser>()),
      );

      HeldChoice? chosen;
      discardPageWork(world.store, servedAccount, strategyId, pageId)
          .then((value) => chosen = value);
      world.settle();

      expect(chosen, isA<ChoiceSaved>());
      expect(world.queueLength(), 0);
    });
  });

  test(
      'a store fact is read again on each change to its strategy and '
      'published only when it differs', () {
    inWorld((world) {
      world.settle();
      var reads = 0;
      final published = <Set<String>>[];
      final fact = StoreFact<Set<String>>(
        changes: world.store.changes
            .where((change) => storeChangeTouches(change, strategyId)),
        read: () {
          reads++;
          return undoBlockedRows(world.store, strategyId);
        },
        same: setEquals,
      );
      final watching = fact.values.listen(published.add);
      world.settle();
      expect(published, [<String>{}]);

      world.sender.hold('the move waits');
      world.commitMove(1);
      world.settle();
      expect(reads, greaterThan(1));
      expect(published, [<String>{}]);

      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      expect(published, [
        <String>{},
        {world.firstElement().publicId},
      ]);
      watching.cancel();
      fact.close();
    });
  });

  test(
      'a held change keeps its item blocked from undo after a later change to '
      'the same item', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      expect(
        world.views().map((view) => view.state),
        contains(isA<NeedsUser>()),
      );
      final element = world.firstElement().publicId;
      Set<String>? blocked;
      undoBlockedRows(world.store, strategyId).then((v) => blocked = v);
      world.settle();
      expect(blocked, contains(element));

      world.sender.hold('the later move waits');
      world.commitMove(2);
      undoBlockedRows(world.store, strategyId).then((v) => blocked = v);
      world.settle();
      expect(blocked, contains(element));
    });
  });
}
