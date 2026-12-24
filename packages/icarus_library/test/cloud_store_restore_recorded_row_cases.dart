import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_restored_row_older_build_cases.dart'
    show
        opened,
        pageBShownGone,
        reopened,
        restoreLandedThenOlderPageGone,
        restoredRowAsWritten,
        restoringAfterPageGone,
        rewritten,
        storedRow;
import 'cloud_server.dart' show Server, withoutPage;
import 'cloud_set_aside_cases.dart' show replaced, setAsideIds;
import 'cloud_store_restore_cases.dart'
    show
        answer,
        applied,
        before,
        commit,
        dropOp,
        listed,
        livePages,
        offered,
        pageIn,
        read,
        restoreOf,
        revisionOf,
        trashed,
        viewOf;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart' show element, strategyRows;

Future<List<String>> offeredNow(LibraryStore store) async => [
  for (final page in await offered(store, fixedClock())) page.publicId,
];

OpAnswer refused(StrategyOp op, RejectionReason reason) =>
    RejectedAnswer(op.opId, reason, const NoServerCopy());

Map<String, Object?> withoutRestoredRow(Map<String, Object?> row) => {
  for (final MapEntry(:key, :value) in row.entries)
    if (key != 'restoredRow') key: value,
};

Map<String, Object?> authoredWithoutRestoredRow(Map<String, Object?> row) => {
  ...row,
  'authored': withoutRestoredRow(row['authored']! as Map<String, Object?>),
};

void main() {
  group('a page-gone result while my restore is queued', () {
    test('after a reopen, a page added over the drawn strategy waits behind '
        'the restore and lands without asking', () async {
      final store = await reopened(await restoringAfterPageGone());
      await commit(
        store,
        pageAdd('add', 'page-c', expected: await revisionOf(store)),
      );
      final restoreSent = await answer(store, (op) => applied(op, before + 1));
      expect(restoreSent.ops.map((op) => op.opId), ['restore']);
      expect((await viewOf(store, 'add')).state, isNot(isA<NeedsUser>()));
      final addSent = await answer(store, (op) => applied(op, before + 2));
      expect(addSent.ops.map((op) => op.opId), ['add']);
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect(await livePages(store), ['page-a', 'page-b', 'page-c']);
    });

    test('draws the page from the row the restore recorded, before and after '
        'a reopen, its content not read', () async {
      final store = await restoringAfterPageGone();
      expect(await livePages(store), ['page-a', 'page-b']);
      expect(await revisionOf(store), before + 1);
      final again = await reopened(store);
      expect(await livePages(again), ['page-a', 'page-b']);
      expect(await revisionOf(again), before + 1);
      expect((await pageIn(again, 'page-b')).content, isA<ContentNotRead>());
      expect(
        (await syncOf(again)).queue.shown.rows.keys,
        isNot(contains(const PageTarget('page-b'))),
      );
    });

    test(
      'after a reopen, a refusal saying the page is not found, then the '
      'player discarding it, leave the page neither drawn nor offered',
      () async {
        final store = await reopened(await restoringAfterPageGone());
        await answer(store, (op) => refused(op, RejectionReason.notFound));
        expect(await livePages(store), ['page-a']);
        expect(await offeredNow(store), isEmpty);
        await recordAll(store, [const UserDiscarded('restore')]);
        expect((await syncOf(store)).queue.entries, isEmpty);
        expect(await livePages(store), ['page-a']);
        expect(await offeredNow(store), isEmpty);
        final again = await reopened(store);
        expect(await livePages(again), ['page-a']);
        expect(await offeredNow(again), isEmpty);
      },
    );

    test(
      'set aside under a replaced strategy, the restore is not drawn',
      () async {
        final store = await restoringAfterPageGone();
        await recordAll(store, [
          await arrivalIn(
            store,
            headerReadOf(withoutPage(replaced(initialRows()), 'page-b')),
          ),
        ]);
        expect(setAsideIds((await syncOf(store)).queue), ['restore']);
        expect(await livePages(store), ['page-a']);
        final again = await reopened(store);
        expect(setAsideIds((await syncOf(again)).queue), ['restore']);
        expect(await livePages(again), ['page-a']);
      },
    );
  });

  test('a page-gone result taken before my landed restore\'s answer does not '
      'take the restored page away, before or after a reopen', () async {
    final store = await restoreLandedThenOlderPageGone();
    expect(await livePages(store), ['page-a', 'page-b']);
    expect(await livePages(await reopened(store)), ['page-a', 'page-b']);
  });

  test('a page-gone result taken after my landed restore\'s answer, the page '
      'deleted again by a teammate, takes the page away at once, before and '
      'after a reopen, and its recorded row does not draw it back', () async {
    final store = await opened(MemoryStorage());
    await addCloud(store, initialRows());
    await commit(store, dropOp);
    await answer(store, (op) => applied(op, before));
    await commit(store, restoreOf('page-b'));
    await pageBShownGone(store);
    await answer(store, (op) => applied(op, before + 1));
    expect(await livePages(store), ['page-a', 'page-b']);
    expect(
      (await syncOf(store)).queue.landed.single.restoredRow,
      isA<TrashedPage>(),
    );
    await recordAll(store, [await arrivalIn(store, const PageGone('page-b'))]);
    expect(await livePages(store), ['page-a']);
    expect((await syncOf(store)).queue.landed, isEmpty);
    final again = await reopened(store);
    expect(await livePages(again), ['page-a']);
    expect((await syncOf(again)).queue.landed, isEmpty);
  });

  group('a page in the server\'s trash whose restore is refused for a '
      'reason other than the page being gone', () {
    Future<LibraryStore> refusedRestore() async {
      final store = await opened(MemoryStorage());
      await addCloud(store, initialRows());
      await commit(store, dropOp);
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      expect(await offeredNow(store), ['page-b']);
      await commit(store, restoreOf('page-b'));
      expect(await offeredNow(store), isEmpty);
      await answer(
        store,
        (op) => refused(op, RejectionReason.revisionMismatch),
      );
      return store;
    }

    Future<void> restoresAgain(LibraryStore store, String opId) async {
      expect(await livePages(store), ['page-a']);
      expect(await offeredNow(store), ['page-b']);
      await commit(store, restoreOf('page-b', opId: opId));
      expect(await livePages(store), ['page-a', 'page-b']);
      expect(await offeredNow(store), isEmpty);
    }

    for (final online in [true, false]) {
      final where = online ? 'online' : 'offline';
      test('is still offered while the refusal waits for the player, $where, '
          'and a restore after the player discards it lands', () async {
        final store = await refusedRestore();
        if (!online) await recordAll(store, [const ConnectionLost()]);
        await restoresAgain(store, 'again');
        expect((await viewOf(store, 'again')).sendable, isFalse);
        await recordAll(store, [const UserDiscarded('restore')]);
        expect((await syncOf(store)).queue.entries, isEmpty);
        await restoresAgain(store, 'third');
        if (!online) await recordAll(store, [reconnected()]);
        final sent = await answer(store, (op) => applied(op, before + 1));
        expect(sent.ops.map((op) => op.opId), ['third']);
        expect(await livePages(store), ['page-a', 'page-b']);
      });
    }
  });

  group('an entry stored without the restored row draws as before it', () {
    test(
      'a queued restore of a page a page-gone result took is not drawn',
      () async {
        final store = await rewritten(
          await restoringAfterPageGone(),
          'pending/',
          authoredWithoutRestoredRow,
        );
        expect(await livePages(store), ['page-a']);
        expect(await revisionOf(store), before);
      },
    );

    test('a queued restore of a page the page list\'s trash holds is drawn '
        'from that trash', () async {
      final store = await opened(MemoryStorage());
      await addCloud(store, initialRows());
      await commit(store, dropOp);
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      await commit(store, restoreOf('page-b'));
      final again = await rewritten(
        store,
        'pending/',
        authoredWithoutRestoredRow,
      );
      expect(await livePages(again), ['page-a', 'page-b']);
      expect(await revisionOf(again), before + 1);
    });

    test(
      'a landed restore under an older page-gone result is not drawn',
      () async {
        final store = await rewritten(
          await restoreLandedThenOlderPageGone(),
          'landed/',
          withoutRestoredRow,
        );
        expect(await livePages(store), ['page-a']);
      },
    );
  });

  test('this build records the row a restore was made against, in its entry '
      'and its landed work, as the older-build test reads it', () async {
    final queued = await restoringAfterPageGone();
    await queued.close();
    expect(
      (storedRow(queued, 'pending/')['authored']!
          as Map<String, Object?>)['restoredRow'],
      restoredRowAsWritten,
    );
    final landed = await restoreLandedThenOlderPageGone();
    await landed.close();
    expect(storedRow(landed, 'landed/')['restoredRow'], restoredRowAsWritten);
  });

  test('my restore and my nudge of one of its page\'s items landed, a drag of '
      'that item queued, and a page list taken before the restore\'s answer '
      'arriving without the page: nothing is asked, and the drag lands once '
      'the page is read', () async {
    final rows = strategyRows(
      elements: [
        element('e1'),
        element('e3', pageId: 'page-b'),
      ],
    );
    final e3 = rows.element('e3')! as LiveElement;
    final drop = pageDelete('drop', 'page-b', expected: rows.strategy.revision);
    final restore = restoreOf('page-b');
    final nudge = movePatch(
      'nudge',
      elementId: 'e3',
      expected: e3.revision,
      x: 20,
    );
    final dropped = withOp(rows, drop);
    final deleted = dropped.strategy.revision;
    OpAnswer onE3(StrategyOp op, int revision) =>
        AppliedAnswer(op.opId, revision: revision, life: createdAtOf(e3)!);
    Future<void> nothingAsked(LibraryStore store) async {
      final sync = await syncOf(store);
      for (final entry in sync.queue.entries) {
        expect(sync.views[entry.id]!.state, isNot(isA<NeedsUser>()));
      }
    }

    final store = await opened(MemoryStorage());
    await addCloud(store, rows);
    await commit(store, drop);
    await answer(store, (op) => applied(op, deleted));
    await commit(store, restore);
    await commit(store, nudge);
    final listAt = tick();
    await answer(store, (op) => applied(op, deleted + 1));
    await answer(store, (op) => onE3(op, e3.revision + 1));
    await commit(
      store,
      movePatch('drag', elementId: 'e3', expected: e3.revision + 1, x: 40),
    );
    await recordAll(store, [
      BaseArrived(
        headerReadOf(dropped),
        session: await sessionOf(store),
        point: listAt,
      ),
    ]);
    await nothingAsked(store);
    expect(await livePages(store), ['page-a', 'page-b']);
    await readServer(store, withOp(withOp(dropped, restore), nudge));
    await nothingAsked(store);
    final sent = await answer(store, (op) => onE3(op, e3.revision + 2));
    expect(sent.ops.map((op) => op.opId), ['drag']);
    expect((await syncOf(store)).queue.entries, isEmpty);
  });

  group('a restore whose page the drawn rows do not hold, with both a recorded '
      'row and a row in the page list\'s trash, draws from the later', () {
    Future<void> sentTo(Server server, LibraryStore store) async {
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
    }

    Future<void> listedFrom(
      Server server,
      LibraryStore store, {
      bool askingForTrash = true,
    }) async {
      await recordAll(store, [
        await arrivalIn(store, server.listed(asked: askingForTrash)),
      ]);
      for (final page in server.rows.pages) {
        if (page is LivePage) {
          await recordAll(store, [
            await arrivalIn(store, pageReadOf(server.rows, page.publicId)),
          ]);
        }
      }
    }

    Future<LivePage> drawnPage(LibraryStore store, String page) async =>
        (await read(store)).pages.singleWhere((row) => row.publicId == page)
            as LivePage;

    Future<void> nothingAsked(LibraryStore store) async {
      final sync = await syncOf(store);
      for (final entry in sync.queue.entries) {
        expect(sync.views[entry.id]!.state, isNot(isA<NeedsUser>()));
      }
    }

    test('a teammate restores, renames and deletes the page again while my '
        'restore waits, and the newer trash list arrives: the tab draws their '
        'name, my rename is made at their revision, and nothing is asked once '
        'my restore lands and the live list arrives', () async {
      final server = Server();
      final store = await opened(MemoryStorage());
      await addCloud(store, server.rows);
      await commit(store, dropOp);
      await sentTo(server, store);
      await commit(store, restoreOf('page-b'));
      server.apply('mate', restoreOf('page-b', opId: 'their-restore'));
      final back = server.rows.page('page-b')! as LivePage;
      server.apply(
        'mate',
        PagePatchOp(
          opId: 'their-name',
          pagePublicId: 'page-b',
          expectedPageRevision: back.revision,
          name: 'Their name',
        ),
      );
      server.apply(
        'mate',
        pageDelete(
          'their-drop',
          'page-b',
          expected: server.rows.strategy.revision,
        ),
      );
      final theirs = server.rows.page('page-b')! as TrashedPage;
      await listedFrom(server, store);
      final drawn = await drawnPage(store, 'page-b');
      expect((drawn.name, drawn.revision), ('Their name', theirs.revision));
      await commit(
        store,
        PagePatchOp(
          opId: 'my-name',
          pagePublicId: 'page-b',
          expectedPageRevision: drawn.revision,
          name: 'My name',
        ),
      );
      final mine = (await syncOf(store)).queue.entries
          .whereType<PendingOp>()
          .singleWhere((entry) => entry.id == 'my-name');
      expect((mine.authored as AuthoredRow).revision, theirs.revision);
      await sentTo(server, store);
      await nothingAsked(store);
      await listedFrom(server, store);
      await nothingAsked(store);
      await sentTo(server, store);
      await listedFrom(server, store);
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect((await drawnPage(store, 'page-b')).name, 'My name');
      expect(
        (await drawnPage(await reopened(store), 'page-b')).name,
        'My name',
      );
    });

    test('a trash list older than the row my restore recorded does not win: '
        'the tab draws the name it had when I deleted it again', () async {
      final server = Server();
      final store = await opened(MemoryStorage());
      await addCloud(store, server.rows);
      await commit(store, dropOp);
      await sentTo(server, store);
      await listedFrom(server, store);
      final listedRow = server.rows.page('page-b')! as TrashedPage;
      await commit(store, restoreOf('page-b', opId: 'back'));
      await sentTo(server, store);
      await listedFrom(server, store, askingForTrash: false);
      final back = await drawnPage(store, 'page-b');
      await commit(
        store,
        PagePatchOp(
          opId: 'my-name',
          pagePublicId: 'page-b',
          expectedPageRevision: back.revision,
          name: 'My name',
        ),
      );
      await sentTo(server, store);
      await listedFrom(server, store, askingForTrash: false);
      await commit(
        store,
        pageDelete('drop-again', 'page-b', expected: await revisionOf(store)),
      );
      await sentTo(server, store);
      await commit(store, restoreOf('page-b'));
      await recordAll(store, [
        await arrivalIn(store, const PageGone('page-b')),
      ]);
      await listedFrom(server, store, askingForTrash: false);
      final trash = (await syncOf(store)).queue.shown.trashListed.entries;
      expect(
        [for (final page in trash) (page.publicId, page.name, page.revision)],
        [('page-b', listedRow.name, listedRow.revision)],
      );
      final drawn = await drawnPage(store, 'page-b');
      expect(drawn.name, 'My name');
      expect(
        (await drawnPage(await reopened(store), 'page-b')).name,
        'My name',
      );
    });
  });
}
