import 'package:flutter_test/flutter_test.dart';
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
      expect(
        rows
            .where((row) => row.opId == 'move-1')
            .map((row) => row.coveredByMine),
        [isTrue],
      );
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
        kind: HeldKind.conflict,
        coveredByMine: covered,
        shown: shown,
      );

  test(
      '"not yet" leaves the button waiting until the read changes the rows, '
      'which closes the popover; reopened, it offers the version that read drew',
      () {
    final open = [row('held', shown: const Version(1))];
    final read = [row('held', shown: const Version(2))];
    final choice =
        KeepChoice(open).answered(const KeepNotYet(), connected: true);
    expect(keepOfferOf(choice, const {}).enabled, isFalse);
    expect(choice.shows(open), isTrue);
    expect(choice.shows(read), isFalse);

    final reopened = keepOfferOf(KeepChoice(read), const {});
    expect(reopened.enabled, isTrue);
    expect(reopened.rows.single.shown, const Version(2));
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
      final open = conflictRowsAsDrawn(world.seenNow(), pageId);
      final choice =
          KeepChoice(open).answered(const KeepNotYet(), connected: true);
      expect(keepOfferOf(choice, const {}).rows, isNotEmpty);
      expect(choice.waitsForRead, isTrue);

      deliver(world);
      final drawn = conflictRowsAsDrawn(world.seenNow(), pageId);
      expect(choice.shows(drawn), isFalse);

      KeepOutcome? kept;
      putMineBack(
        world.store,
        servedAccount,
        strategyId,
        keepOfferOf(KeepChoice(drawn), const {}).rows,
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

      var changes = 0;
      final counting = world.store.changes.listen((_) => changes++);
      KeepOutcome? outcome;
      putMineBack(world.store, servedAccount, strategyId, [
        (
          opId: move.opId,
          pageId: pageId,
          onScreen: true,
          kind: HeldKind.pageBack,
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

  test(
      'a keep answered changed again closes the popover once the newer '
      'version is drawn, and the keep from the reopened popover goes through '
      'with it', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      deliver(world);
      final open = conflictRowsAsDrawn(world.seenNow(), pageId);
      world.teammateMoves(2);
      deliver(world);

      KeepOutcome? first;
      putMineBack(
        world.store,
        servedAccount,
        strategyId,
        keepOfferOf(KeepChoice(open), const {}).rows,
      ).then((value) => first = value);
      world.settle(const Duration(seconds: 30));
      expect(first, isA<KeepChangedAgain>());

      final drawn = conflictRowsAsDrawn(world.seenNow(), pageId);
      expect(
        KeepChoice(open).answered(first!, connected: true).shows(drawn),
        isFalse,
      );

      KeepOutcome? again;
      putMineBack(
        world.store,
        servedAccount,
        strategyId,
        keepOfferOf(KeepChoice(drawn), const {}).rows,
      ).then((value) => again = value);
      world.settle(const Duration(seconds: 30));
      expect(again, isA<Kept>());
    });
  });
}
