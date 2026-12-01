import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show StoreFact, sameRows;
import 'package:icarus/strategy/store_save_facts.dart' show storeChangeTouches;
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/strategy/store_page_structure.dart'
    show StorePageStructure;
import 'package:icarus_library/icarus_library.dart'
    show
        CloudStrategy,
        ElementPatchOp,
        ElementDeleteOp,
        Found,
        LiveElement,
        NeedsUser,
        NoServerCopy,
        PageDeleteOp,
        PageRestoreOp,
        PendingOp,
        RefusedAsPageDeleted,
        RejectedAnswer,
        RejectionReason,
        Standing,
        readSinceRefusal,
        standingOf;

import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, secondPage, servedAccount, serverRows, strategyId;

void main() {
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
      'a change arriving while a store fact is read gives one more read, and '
      'the newer value is published', () {
    fakeAsync((async) {
      final changes = StreamController<Object?>.broadcast();
      final running = Completer<void>();
      var now = 1;
      var reads = 0;
      final published = <int>[];
      final fact = StoreFact<int>(
        changes: changes.stream,
        read: () async {
          reads++;
          final seen = now;
          if (reads == 2) await running.future;
          return seen;
        },
        same: (before, after) => before == after,
      );
      fact.values.listen(published.add);
      async.flushMicrotasks();
      changes.add(null);
      async.flushMicrotasks();
      now = 2;
      changes.add(null);
      running.complete();
      async.flushMicrotasks();
      expect(reads, 3);
      expect(published, [1, 2]);
      expect(fact.settled, isTrue);
      fact.close();
      changes.close();
    });
  });

  test(
      'a restore the server refused because the page is gone is not offered '
      'for restore again', () {
    inWorld((world) {
      world.settle();
      world.secondPageOnServer();
      listRead(world);
      world.commit([
        PageDeleteOp(
          opId: 'delete',
          pagePublicId: 'p2',
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      ]);
      world.settle(const Duration(seconds: 30));
      world.sender.hold('offline');
      world.commit([const PageRestoreOp(opId: 'restore', pagePublicId: 'p2')]);
      var restoreSent = false;
      world.server.answerNext(strategyId, (call) async {
        final applied = world.server.applyAll(call);
        if (applied is! StoreBatchAnswered) return applied;
        return StoreBatchAnswered(
          [
            for (final answer in applied.answers)
              if (answer.opId == 'restore')
                (() {
                  restoreSent = true;
                  return const RejectedAnswer(
                    'restore',
                    RejectionReason.notFound,
                    NoServerCopy(),
                  );
                })()
              else
                answer,
          ],
          complete: applied.complete,
          point: applied.point,
          serverTime: applied.serverTime,
        );
      });
      world.sender.release();
      world.settle(const Duration(seconds: 30));

      List<String>? offered;
      world.store.readStrategy(strategyId).then((read) {
        if (read case Found(:final value)) {
          offered = [
            for (final page in StorePageStructure.offeredIn(
              value.sync as CloudStrategy,
              value.pages,
              DateTime.now(),
            ))
              page.publicId,
          ];
        }
      });
      world.settle();

      expect(restoreSent, isTrue);
      expect(
        world.views().map((view) => view.state),
        contains(isA<NeedsUser>()),
      );
      expect(offered, isNot(contains('p2')));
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

  group(
      'a held change is held on the pages its queue entry holds it on, and '
      'drawn on one of them', () {
    final otherPage = secondPage().page.publicId;

    void refusedOnItsDeletedPage(World world) {
      world.settle();
      world.secondPageOnServer();
      listRead(world);
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.server.teammate(
        strategyId,
        PageDeleteOp(
          opId: 'their-delete',
          pagePublicId: pageId,
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      );
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      listRead(world);
      expect(
        world.views().map((view) => view.state),
        [const NeedsUser(RefusedAsPageDeleted())],
      );
    }

    void pageBackAndRead(World world) {
      world.server.teammate(
        strategyId,
        const PageRestoreOp(opId: 'their-restore', pagePublicId: pageId),
      );
      listRead(world);
      world.show(pageId);
      final cloud = world.cloud();
      expect(
        readSinceRefusal(cloud.queue, cloud.queue.entries.single as PendingOp),
        isTrue,
      );
    }

    void movedToOtherPageAndHeld(World world) {
      world.settle();
      world.secondPageOnServer();
      listRead(world);
      world.sender.hold('the move waits');
      final move = World.moveOf(world.firstElement(), 1, 'move-1');
      world.commit([
        ElementPatchOp(
          opId: move.opId,
          elementPublicId: move.elementPublicId,
          pagePublicId: otherPage,
          expectedElementRevision: move.expectedElementRevision,
          payload: move.payload,
        ),
      ]);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      expect(
        world.views().map((view) => view.state),
        [isA<NeedsUser>()],
      );
    }

    T awaited<T>(World world, Future<T> future) {
      late T value;
      future.then((done) => value = done);
      world.settle();
      return value;
    }

    final namesNoPage = (
      'a move that names no page, refused because its page was deleted',
      refusedOnItsDeletedPage,
    );
    final namedMove = (
      'a move named from its page to another, held',
      movedToOtherPageAndHeld,
    );
    final rows = <(
      (String, void Function(World world)),
      String,
      void Function(World world),
    )>[
      (
        namesNoPage,
        'its page back and read, it counts as page-back work',
        (
          world,
        ) {
          pageBackAndRead(world);
          expect(awaited(world, pageBackWork(world.store, strategyId)), 1);
        }
      ),
      (
        namesNoPage,
        'its page back and read, the popover offers Send mine for it on its '
            'page',
        (world) {
          pageBackAndRead(world);
          final offer = keepOfferOf(
            KeepChoice(conflictRowsAsDrawn(world.seenNow(), pageId)),
            const {},
          );
          expect(offer.button, KeepButton.sendMine);
          expect(offer.kinds, {HeldKind.pageBack});
          expect(offer.goToPage, isNull);
        }
      ),
      (
        namesNoPage,
        'its page back and read, from another page it is off screen and Go to '
            'that page goes to its page',
        (world) {
          pageBackAndRead(world);
          final offer = keepOfferOf(
            KeepChoice(
              conflictRowsAsDrawn(world.seenNow(), otherPage),
            ),
            const {},
          );
          expect(offer.button, KeepButton.none);
          expect(offer.goToPage, pageId);
        }
      ),
      (
        namesNoPage,
        'its page back and its item deleted there, it is held with its item '
            'gone',
        (world) {
          pageBackAndRead(world);
          final item = world.server.rows[strategyId]!.elements
              .whereType<LiveElement>()
              .firstWhere((row) => row.pagePublicId == pageId);
          world.server.teammate(
            strategyId,
            ElementDeleteOp(
              opId: 'their-item-delete',
              elementPublicId: item.publicId,
              pagePublicId: pageId,
              expectedElementRevision: item.revision,
            ),
          );
          world.show(pageId);
          expect(awaited(world, heldGone(world.store, strategyId)), {'move-1'});
        }
      ),
      (
        namesNoPage,
        'its page in the trash, its page has store work',
        (world) {
          expect(
            awaited(world, pagesWithStoreWork(world.store, strategyId)),
            {pageId},
          );
        }
      ),
      (
        namesNoPage,
        'its page in the trash, Discard changes for its page takes it',
        (world) {
          expect(
            awaited(
              world,
              discardPageWork(world.store, servedAccount, strategyId, pageId),
            ),
            isA<ChoiceSaved>(),
          );
          expect(world.queueLength(), 0);
        }
      ),
      (
        namedMove,
        'it is on screen only from the page it is drawn on',
        (world) {
          final there = keepOfferOf(
            KeepChoice(conflictRowsAsDrawn(world.seenNow(), otherPage)),
            const {},
          );
          expect(there.button, KeepButton.putMineBack);
          expect(there.goToPage, isNull);
          final left = keepOfferOf(
            KeepChoice(conflictRowsAsDrawn(world.seenNow(), pageId)),
            const {},
          );
          expect(left.button, KeepButton.none);
          expect(left.goToPage, otherPage);
        }
      ),
      (
        namedMove,
        'both pages show the work marker',
        (world) {
          expect(
            awaited(world, pagesWithStoreWork(world.store, strategyId)),
            {pageId, otherPage},
          );
        }
      ),
      for (final (page, which) in [
        (pageId, 'it leaves'),
        (otherPage, 'it goes to'),
      ])
        (
          namedMove,
          'Discard changes for the page $which takes it',
          (world) {
            expect(
              awaited(
                world,
                discardPageWork(world.store, servedAccount, strategyId, page),
              ),
              isA<ChoiceSaved>(),
            );
            expect(world.queueLength(), 0);
          }
        ),
    ];
    for (final ((held, fixture), name, check) in rows) {
      test('$held: $name', () {
        inWorld((world) {
          fixture(world);
          check(world);
        });
      });
    }

    test(
        'a page-back discard confirmed for a different count saves nothing '
        'and keeps the change', () {
      inWorld((world) {
        refusedOnItsDeletedPage(world);
        pageBackAndRead(world);
        expect(awaited(world, pageBackWork(world.store, strategyId)), 1);

        expect(
          awaited(
            world,
            discardPageBack(world.store, servedAccount, strategyId,
                confirmed: 2),
          ),
          isA<ChoiceNotSaved>(),
        );
        expect(world.queueLength(), 1);
      });
    });
  });

  test(
      'a store fact is read again on each change to its strategy and '
      'published only when it differs', () {
    inWorld((world) {
      world.settle();
      var reads = 0;
      final published = <Set<String>?>[];
      final fact = StoreFact<Set<String>?>(
        changes: world.store.changes
            .where((change) => storeChangeTouches(change, strategyId)),
        read: () {
          reads++;
          return undoBlockedRows(world.store, strategyId);
        },
        same: sameRows,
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

  group('giving up held work after access is lost', () {
    List<String> pending(World world, [String strategy = strategyId]) => [
          for (final entry in world.cloud(strategy).queue.entries)
            if (entry is PendingOp) entry.id,
        ];

    test(
        'gives up this strategy\'s held change in one record, and leaves '
        'another strategy\'s held change and this strategy\'s landed move', () {
      inWorld((world) {
        world.loseAccessWithWorkHeld();
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(
          standingOf(world.cloud(otherStrategy).queue),
          Standing.editAccessLost,
        );
        expect(pending(world), ['move-2']);
        expect(pending(world, otherStrategy), ['rename-other']);
        Object? position() =>
            world.firstElement().payload.data.toJson()['position'];

        int? counted;
        heldFromServer(world.store, servedAccount, strategyId)
            .then((value) => counted = value);
        final edits = <Object>[];
        final watching = world.store.changes.listen((change) {
          if (storeChangeTouches(change, strategyId)) edits.add(change);
        });
        expect(position(), {'dx': 102.0, 'dy': 52.0});
        HeldChoice? chosen;
        giveUpHeldWork(world.store, servedAccount, strategyId, confirmed: null)
            .then((value) => chosen = value);
        world.settle();
        watching.cancel();

        expect(counted, 1);
        expect(chosen, isA<ChoiceSaved>());
        expect((chosen! as ChoiceSaved).changes, 1);
        expect(edits, hasLength(1));
        expect(pending(world), isEmpty);
        expect(pending(world, otherStrategy), ['rename-other']);
        expect(position(), {'dx': 101.0, 'dy': 51.0});
        expect(
          (world.server.rows[strategyId]!.element(
            world.firstElement().publicId,
          )! as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 101.0, 'dy': 51.0},
        );
      });
    });

    test(
        'a view-only discard confirmed for a different count saves nothing '
        'and keeps the held change', () {
      inWorld((world) {
        world.loseAccessWithWorkHeld();
        expect(pending(world), ['move-2']);

        HeldChoice? chosen;
        giveUpHeldWork(world.store, servedAccount, strategyId, confirmed: 2)
            .then((value) => chosen = value);
        world.settle();

        expect(chosen, isA<ChoiceNotSaved>());
        expect(pending(world), ['move-2']);
      });
    });

    test(
        'gives up nothing while the strategy is in good standing, and says '
        'its waiting work was not given up', () {
      inWorld((world) {
        world.settle();
        world.sender.hold('the move waits');
        world.commitMove(1);
        world.settle();

        int? counted;
        heldFromServer(world.store, servedAccount, strategyId)
            .then((value) => counted = value);
        HeldChoice? chosen;
        giveUpHeldWork(world.store, servedAccount, strategyId, confirmed: null)
            .then((value) => chosen = value);
        world.settle();

        expect(counted, 0);
        expect(chosen, isA<ChoiceNotSaved>());
        expect(pending(world), ['move-1']);
        world.sender.release();
        world.settle(const Duration(seconds: 30));
      });
    });

    test('gives up nothing of a strategy another account owns', () {
      inWorld((world) {
        world.loseAccessWithWorkHeld();

        HeldChoice? chosen;
        giveUpHeldWork(world.store, otherAccount, strategyId, confirmed: null)
            .then((value) => chosen = value);
        world.settle();

        expect(chosen, isA<NothingHeld>());
        expect(pending(world), ['move-2']);
      });
    });
  });

  group('discarding what was set aside when the strategy was replaced', () {
    List<String> pending(World world) => [
          for (final entry in world.cloud().queue.entries)
            if (entry is PendingOp) entry.id,
        ];

    void replacedWithAMoveSetAside(World world) {
      world.replaceStrategyOnServer();
      world.commitMove(0);
      world.settle(const Duration(minutes: 10));
      expect(world.cloud().queue.strategy.setAside.count, 1);
    }

    HeldChoice? discard(World world, {int? confirmed}) {
      HeldChoice? chosen;
      discardSetAside(
        world.store,
        servedAccount,
        strategyId,
        confirmed: confirmed ?? world.cloud().queue.strategy.setAside.count,
      ).then((value) => chosen = value);
      world.settle();
      return chosen;
    }

    test('after the discard the page draws the new version, not the old work',
        () {
      inWorld((world) {
        final onServer = serverRows()
            .elements
            .whereType<LiveElement>()
            .first
            .payload
            .data
            .toJson()['position'];
        expect(onServer, isNot({'dx': 100.0, 'dy': 50.0}));
        replacedWithAMoveSetAside(world);

        expect(discard(world), isA<ChoiceSaved>());
        world.show(pageId);

        expect(world.cloud().queue.strategy.setAside.count, 0);
        expect(world.cloud().queue.entries, isEmpty);
        expect(
          world.firstElement().payload.data.toJson()['position'],
          onServer,
        );
      });
    });

    test('work made on the new version stays queued through the discard', () {
      inWorld((world) {
        replacedWithAMoveSetAside(world);
        world.show(pageId);
        world.sender.hold('the new move waits');
        world.commitMove(1);
        world.settle();
        expect(pending(world), ['move-1']);

        expect(discard(world), isA<ChoiceSaved>());

        expect(world.cloud().queue.strategy.setAside.count, 0);
        expect(pending(world), ['move-1']);
        expect(
          world.firstElement().payload.data.toJson()['position'],
          {'dx': 101.0, 'dy': 51.0},
        );
      });
    });

    test('with nothing set aside, the store refuses and nothing is saved', () {
      inWorld((world) {
        world.settle();
        expect(world.cloud().queue.strategy.setAside.count, 0);

        expect(discard(world), isA<ChoiceNotSaved>());
      });
    });

    test(
        'confirmed for one change while two are set aside, it removes '
        'nothing', () {
      inWorld((world) {
        world.replaceStrategyOnServer();
        world.commitMove(0);
        world.commitMove(1);
        world.settle(const Duration(minutes: 10));
        expect(world.cloud().queue.strategy.setAside.count, 2);

        expect(discard(world, confirmed: 1), isA<ChoiceNotSaved>());
        expect(world.cloud().queue.strategy.setAside.count, 2);
      });
    });

    test('a write that fails saves nothing and keeps what was set aside', () {
      inWorld((world) {
        replacedWithAMoveSetAside(world);
        world.lease.refuseNext = 1;

        expect(discard(world), isA<ChoiceNotSaved>());
        expect(world.cloud().queue.strategy.setAside.count, 1);
      });
    });
  });
}
