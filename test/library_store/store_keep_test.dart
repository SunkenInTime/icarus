import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart'
    show
        RemoteEditorSnapshot,
        RemotePageSnapshot,
        RemoteStrategyHeader,
        RemoteStrategyShell;
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeConflictRowsProvider;
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus_library/icarus_library.dart';

import 'live_pages.dart' show deliver, remotePageOf;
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
      '"not yet" waits only for the read: the drawing it brings ends the wait '
      'and the version is taken again from it, as a reopened popover takes it',
      () {
    final open = [row('held', shown: const Version(1))];
    final read = [row('held', shown: const Version(2))];
    var choice = const KeepChoice()
        .seen(open)
        .answered(const KeepNotYet(), connected: true);
    expect(choice.waitsForRead, isTrue);
    expect(keepOfferOf(open, choice, const {}).enabled, isFalse);

    choice = choice.redrawn(read);
    expect(choice.waitsForRead, isFalse);
    expect(choice.shown, {'held': const Version(2)});
    expect(const KeepChoice().seen(read).shown, {'held': const Version(2)});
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
      final open = conflictRowsAsDrawn(world.seenNow(), null);
      var choice = const KeepChoice()
          .seen(open)
          .answered(const KeepNotYet(), connected: true);
      expect(keepOfferOf(open, choice, const {}).rows, isNotEmpty);
      expect(choice.waitsForRead, isTrue);

      deliver(world);
      final drawn = conflictRowsAsDrawn(world.seenNow(), null);
      choice = choice.redrawn(drawn);
      expect(choice.waitsForRead, isFalse);

      KeepOutcome? kept;
      putMineBack(
        world.store,
        servedAccount,
        strategyId,
        keepOfferOf(drawn, choice, const {}).rows,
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
      'a press with the version frozen when the popover opened, after a '
      'newer one was drawn, writes nothing and answers changed again', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      deliver(world);
      final open = conflictRowsAsDrawn(world.seenNow(), null);
      final choice = const KeepChoice().seen(open);

      world.teammateMoves(2);
      deliver(world);
      final drawn = conflictRowsAsDrawn(world.seenNow(), null);
      final offer = keepOfferOf(drawn, choice, const {});
      expect(
        offer.rows.map((row) => row.shown),
        open.map((row) => row.shown),
      );
      expect(
        drawn.map((row) => row.shown),
        isNot(open.map((row) => row.shown)),
      );

      KeepOutcome? kept;
      putMineBack(world.store, servedAccount, strategyId, offer.rows)
          .then((value) => kept = value);
      world.settle(const Duration(seconds: 30));
      expect(kept, isA<KeepChangedAgain>());
    });
  });

  test(
      'the rows the popover offers come from the snapshot the canvas applied, '
      'not a newer one, and change when the canvas applies that one', () {
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      deliver(world);
      final readA = world.seenNow();
      world.teammateMoves(2);
      deliver(world);
      final readB = world.seenNow();
      RemoteEditorSnapshot snapshotOf(RemotePageSnapshot page) =>
          RemoteEditorSnapshot(
            shell: RemoteStrategyShell(
              header: RemoteStrategyHeader(
                publicId: strategyId,
                name: 'Strategy',
                mapData: 'ascent',
                revision: 1,
                createdAt: page.page.createdAt,
                updatedAt: page.page.updatedAt,
              ),
              pages: [page.page],
            ),
            activePage: page,
          );
      final applied = snapshotOf(remotePageOf(world));
      final newer = snapshotOf(remotePageOf(world));
      final container = ProviderContainer(overrides: [
        canvasSnapshotProvider.overrideWith((ref) => applied),
        strategyPageSessionProvider.overrideWith(_OnPage.new),
        remoteEditorSnapshotProvider.overrideWith(
          () => _Drawn(newer, {applied: readA, newer: readB}),
        ),
      ]);
      addTearDown(container.dispose);
      final shownA =
          conflictRowsAsDrawn(readA, pageId).map((row) => row.shown).toList();
      final shownB =
          conflictRowsAsDrawn(readB, pageId).map((row) => row.shown).toList();
      expect(shownA, isNot(shownB));

      expect(
        container.read(storeConflictRowsProvider).map((row) => row.shown),
        shownA,
      );
      container.read(canvasSnapshotProvider.notifier).state = newer;
      expect(
        container.read(storeConflictRowsProvider).map((row) => row.shown),
        shownB,
      );
    });
  });
}

class _OnPage extends StrategyPageSessionNotifier {
  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: pageId,
        availablePageIds: [pageId],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );
}

class _Drawn extends RemoteEditorSnapshotNotifier {
  _Drawn(this.latest, this.reads);

  final RemoteEditorSnapshot latest;
  final Map<RemoteEditorSnapshot, StrategyRead> reads;

  @override
  Future<RemoteEditorSnapshot?> build() async => latest;

  @override
  StrategyRead? storeReadOf(RemoteEditorSnapshot snapshot) => reads[snapshot];
}
