import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus_library/icarus_library.dart';

import 'live_pages.dart' show deliver;
import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

void main() {
  test(
      'Put mine back is not offered over a version the player never saw: '
      'their own later change is drawn over the item', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the first move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      world.commitMove(2);
      world.teammateMoves(2);
      deliver(world);
      world.settle(const Duration(seconds: 30));
      final element = world.firstElement().publicId;
      final teammates =
          world.server.rows[strategyId]!.element(element)! as LiveElement;

      final rows = conflictRowsAsDrawn(world.seenNow(), null);
      final offered = keepableRows(rows);
      if (offered.isNotEmpty) {
        putMineBack(world.store, servedAccount, strategyId, offered);
        world.settle(const Duration(seconds: 30));
      }

      expect(
        (world.server.rows[strategyId]!.element(element)! as LiveElement)
            .payload
            .data
            .toJson()['position'],
        teammates.payload.data.toJson()['position'],
      );
      expect(offered, isEmpty);
    });
  });

  ConflictRow row(String opId, {bool covered = false, Version? shown}) => (
        opId: opId,
        pageId: 'p1',
        onScreen: true,
        unsent: false,
        pageBack: false,
        coveredByMine: covered,
        shown: shown,
      );

  test(
      '"not yet" waits only for the read: the drawing it brings ends the wait '
      'and the rows come from it', () {
    final before = [row('held')];
    final after = [row('held', shown: null)];
    for (final reopened in [false, true]) {
      var choice = KeepChoice(before)
          .answered(const KeepNotYet(), before, connected: true);
      expect(choice.waitsForRead, isTrue);
      if (reopened) choice = KeepChoice(before);
      choice = choice.redrawn(after);
      expect(choice.waitsForRead, isFalse, reason: 'reopened: $reopened');
      expect(identical(choice.rows, after) || reopened, isTrue);
    }
  });

  test(
      'a held change whose item is gone is offered only the discard; the '
      'other held change on the page keeps Put mine back', () {
    final rows = [row('gone-item'), row('live-item')];
    expect(
      keepableRows(rows, gone: {'gone-item'}).map((each) => each.opId),
      ['live-item'],
    );
    expect(keepableRows([row('mine-over', covered: true)]), isEmpty);
  });

  test(
      'after the read the waiting press was missing, Put mine back lands with '
      'the version that read drew', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      var choice = KeepChoice(conflictRowsAsDrawn(world.seenNow(), null))
          .answered(const KeepNotYet(), const [], connected: true);
      expect(keepableRows(choice.rows), isNotEmpty);
      expect(choice.waitsForRead, isTrue);

      deliver(world);
      choice = choice.redrawn(conflictRowsAsDrawn(world.seenNow(), null));
      expect(choice.waitsForRead, isFalse);

      KeepOutcome? kept;
      putMineBack(
        world.store,
        servedAccount,
        strategyId,
        keepableRows(choice.rows),
      ).then((value) => kept = value);
      world.settle(const Duration(seconds: 30));
      expect(kept, isA<Kept>());
      final element = world.firstElement().publicId;
      expect(
        (world.server.rows[strategyId]!.element(element)! as LiveElement)
            .payload
            .data
            .toJson()['position'],
        {'dx': 101, 'dy': 51},
      );
    });
  });

  test(
      'Send for a change on a page that came back writes nothing until the '
      'page is read since the refusal, and says it waits for that read', () {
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

      var changes = 0;
      final counting = world.store.changes.listen((_) => changes++);
      KeepOutcome? outcome;
      putMineBack(world.store, servedAccount, strategyId, [
        (
          opId: move.opId,
          pageId: pageId,
          onScreen: true,
          unsent: false,
          pageBack: true,
          coveredByMine: false,
          shown: Version(element.revision),
        ),
      ]).then((value) => outcome = value);
      world.settle();
      counting.cancel();

      expect(outcome, isA<KeepNotYet>());
      expect(changes, 0);
    });
  });
}
