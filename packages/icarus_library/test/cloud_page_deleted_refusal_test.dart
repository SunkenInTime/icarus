import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/op_facts.dart' show renamed;
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final theyDeleted = withOp(initialRows(), pageDelete('their-drop', 'page-b'));

final theyRestored = initialRows().withRows([
  initialRows().strategy.rewritten(revision: theyDeleted.strategy.revision + 1),
]);

final purged = withoutPage(theyDeleted, 'page-b');

Future<void> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAs(testAccount, strategyId, op, seen: await seenIn(store)),
);

Future<void> listed(LibraryStore store, StrategyRowSet server) async {
  await recordAll(store, [await arrivalIn(store, headerReadOf(server))]);
  for (final page in server.pages) {
    if (page is LivePage) {
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(server, page.publicId)),
      ]);
    }
  }
}

Future<EntryView> viewOf(LibraryStore store, String id) async =>
    (await syncOf(store)).views[id]!;

Future<List<String>> sendable(LibraryStore store) async {
  final cloud = await syncOf(store);
  return [
    for (final entry in cloud.queue.entries)
      if (cloud.views[entry.id]?.sendable ?? false) entry.id,
  ];
}

Future<SendBatch> sendTo(LibraryStore store, Server server) async {
  final sent = await claimAll(store);
  await recordAll(store, [
    for (final op in sent.ops)
      OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
  ]);
  return sent;
}

Future<LibraryStore> refusedOnB([MemoryStorage? storage]) async {
  final store = await openCloudStore(MemoryEngine(storage ?? MemoryStorage()));
  await addCloud(store, initialRows());
  await commit(store, movePatch('mine', elementId: 'e3', pageId: 'page-b'));
  await sendTo(store, Server()..rows = theyDeleted);
  return store;
}

Future<void> keepMine(LibraryStore store, String opId, String newId) async {
  final queue = (await syncOf(store)).queue;
  final entry = queue.entry(opId)! as PendingOp;
  await recordAll(store, [
    UserKeptMine(
      opId,
      renamed(entry.op, newId),
      authored: const AuthoredNoRow(),
      shownVersion: serverVersionAsDrawn(queue, targetOf(entry.op)),
    ),
  ]);
}

final itemPurged =
    (Server()
          ..rows = withOp(
            initialRows(),
            elementDelete('their-delete', elementId: 'e3', pageId: 'page-b'),
          )
          ..purgeTombstone('e3'))
        .rows;

final drag = FieldMerge(fields: const ['position']);

ElementPatchOp dragOnB(String opId) =>
    movePatch(opId, elementId: 'e3', pageId: 'page-b', merge: drag);

Future<LibraryStore> dragRefusedOnB(StorageEngine engine, Server server) async {
  final store = await openCloudStore(engine);
  await addCloud(store, initialRows());
  await commit(store, dragOnB('mine'));
  await sendTo(store, server);
  return store;
}

Future<Inapplicable?> keepAnswer(LibraryStore store) async {
  final queue = (await syncOf(store)).queue;
  final entry = queue.entry('mine')! as PendingOp;
  final recorded = await recordAll(store, [
    UserKeptMine(
      'mine',
      renamed(entry.op, 'mine-kept'),
      authored: const AuthoredNoRow(),
      shownVersion: serverVersionAsDrawn(queue, targetOf(entry.op)),
    ),
  ]);
  return switch (recorded.outcomes.single) {
    ReportNotApplicable(:final why) => why,
    _ => null,
  };
}

final notReadYet = isA<RowNotReadYet>()
    .having((why) => why.opId, 'opId', 'mine')
    .having((why) => why.named, 'named', isNull)
    .having((why) => why.held, 'held', isNull);

final gone = isA<RowGone>()
    .having((why) => why.opId, 'opId', 'mine')
    .having((why) => why.held, 'held', isNull);

void main() {
  group('a change the server refuses as its page deleted', () {
    test('needs the user with its own reason, counted on its own, and is '
        'never sent again by the queue', () async {
      final store = await refusedOnB();
      final view = await viewOf(store, 'mine');
      expect(view.state, const NeedsUser(RefusedAsPageDeleted()));
      expect(view.sendable, isFalse);
      final cloud = await syncOf(store);
      expect(cloud.tally.attention, {Attention.refusedAsPageDeleted: 1});
      expect(cloud.tally.waiting, isEmpty);
      for (final server in [theyDeleted, theyRestored, purged]) {
        await listed(store, server);
        expect(
          (await viewOf(store, 'mine')).state,
          const NeedsUser(RefusedAsPageDeleted()),
          reason: 'after a list of ${server.pages.map((p) => p.publicId)}',
        );
        expect(await sendable(store), isEmpty);
      }
    });

    test('a teammate restoring the page changes nothing by itself: the '
        'question stays until the player answers', () async {
      final store = await refusedOnB();
      await listed(store, theyRestored);
      final cloud = await syncOf(store);
      expect(cloud.queue.entries.map((entry) => entry.id), ['mine']);
      expect(cloud.tally.attention, {Attention.refusedAsPageDeleted: 1});
    });

    test('it reads the same after a restart: the reason comes from the '
        'stored refusal', () async {
      final storage = MemoryStorage();
      var store = await refusedOnB(storage);
      await store.close();
      store = await openCloudStore(MemoryEngine(storage));
      await recordAll(store, [const AppRestarted(build: build)]);
      expect(
        (await viewOf(store, 'mine')).state,
        const NeedsUser(RefusedAsPageDeleted()),
      );
    });

    test('restore: once the page is live again, keep mine sends the change '
        'under its new id and it lands once', () async {
      final store = await refusedOnB();
      final server = Server()..rows = theyRestored;
      await listed(store, theyRestored);
      await keepMine(store, 'mine', 'mine-kept');
      expect(await sendable(store), ['mine-kept']);
      final sent = await sendTo(store, server);
      expect(sent.ops.map((op) => op.opId), ['mine-kept']);
      expect(server.landed('mine-kept'), isTrue);
      expect(server.landed('mine'), isFalse);
      expect(
        (server.rows.element('e3')! as LiveElement).payload,
        movePatch('mine', elementId: 'e3', pageId: 'page-b').payload,
      );
      await listed(store, server.rows);
      expect((await syncOf(store)).queue.entries, isEmpty);
    });

    test('keep mine while the page is still in the trash is refused the '
        'same way and asks again', () async {
      final store = await refusedOnB();
      await keepMine(store, 'mine', 'mine-kept');
      await sendTo(store, Server()..rows = theyDeleted);
      expect(
        (await viewOf(store, 'mine-kept')).state,
        const NeedsUser(RefusedAsPageDeleted()),
      );
    });

    test('after a purge, keep mine is sent, refused as not found, and reaches '
        'the user like any refusal', () async {
      final store = await refusedOnB();
      await listed(store, purged);
      await keepMine(store, 'mine', 'mine-kept');
      expect(await sendable(store), ['mine-kept']);
      await sendTo(store, Server()..rows = purged);
      final view = await viewOf(store, 'mine-kept');
      expect(
        view.state,
        const NeedsUser(
          RefusedByServer(
            RejectedByServer(RejectionReason.notFound, NoServerCopy()),
          ),
        ),
        reason: '$view',
      );
    });

    test('discard lets it go and leaves nothing behind', () async {
      final store = await refusedOnB();
      await recordAll(store, [const UserDiscarded('mine')]);
      final cloud = await syncOf(store);
      expect(cloud.queue.entries, isEmpty);
      expect(cloud.tally.attention, isEmpty);
    });

    test('other work goes on: an edit on a live page sends and lands, and a '
        'later edit of the same item waits behind the question', () async {
      final store = await refusedOnB();
      await commit(store, movePatch('on-a', elementId: 'e1', x: 30));
      await commit(
        store,
        movePatch(
          'again-on-b',
          elementId: 'e3',
          expected: 2,
          x: 40,
          pageId: 'page-b',
        ),
      );
      expect(await sendable(store), ['on-a']);
      expect((await viewOf(store, 'again-on-b')).holds, [
        const BehindEntry('mine', Dependency.sameRow),
      ]);
      final server = Server()..rows = theyDeleted;
      await sendTo(store, server);
      expect(server.landed('on-a'), isTrue);
      final cloud = await syncOf(store);
      expect(cloud.tally.attention, {
        Attention.refusedAsPageDeleted: 1,
        Attention.waitingOnRefused: 1,
      });
    });
  });

  group('keep mine on a field move refused with no server row named', () {
    test('refused as its page deleted, the page restored: before the page '
        'is read again the item is not yet read, not gone, and nothing is '
        'written; after the read mine is kept', () async {
      final store = await dragRefusedOnB(
        MemoryEngine(MemoryStorage()),
        Server()..rows = theyDeleted,
      );
      await readServer(store, theyDeleted, pages: []);
      await recordAll(store, [
        await arrivalIn(store, headerReadOf(theyRestored)),
      ]);
      final before = (await syncOf(store)).queue.entries;
      expect(await keepAnswer(store), notReadYet);
      expect((await syncOf(store)).queue.entries, before);
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(theyRestored, 'page-b')),
      ]);
      expect(await keepAnswer(store), isNull);
      expect(await sendable(store), ['mine-kept']);
    });

    final kinds =
        <
          String,
          ({StrategyRowSet refusing, StrategyRowSet read, PendingState refused})
        >{
          'refused as its page deleted, the page in the trash': (
            refusing: theyDeleted,
            read: theyDeleted,
            refused: const NeedsUser(RefusedAsPageDeleted()),
          ),
          'refused as its page deleted, the page purged': (
            refusing: theyDeleted,
            read: purged,
            refused: const NeedsUser(RefusedAsPageDeleted()),
          ),
          'refused as not found, the item purged': (
            refusing: itemPurged,
            read: itemPurged,
            refused: const NeedsUser(
              RefusedByServer(
                RejectedByServer(RejectionReason.notFound, NoServerCopy()),
              ),
            ),
          ),
        };
    for (final MapEntry(key: name, value: kind) in kinds.entries) {
      test('$name: once this session has read it, the item is gone; after '
          'a reopen it is not yet until it is read again', () async {
        final storage = MemoryStorage();
        var store = await dragRefusedOnB(
          MemoryEngine(storage),
          Server()..rows = kind.refusing,
        );
        expect((await viewOf(store, 'mine')).state, kind.refused);
        await readServer(store, kind.read);
        expect(await keepAnswer(store), gone);
        await store.close();
        store = await openCloudStore(MemoryEngine(storage));
        await recordAll(store, [const AppRestarted(build: build)]);
        expect(await keepAnswer(store), notReadYet);
        await readServer(store, kind.read);
        expect(await keepAnswer(store), gone);
        expect((await syncOf(store)).queue.entries.map((e) => e.id), ['mine']);
      });
    }

    test('a list that showed the page in the trash before the refusal is no '
        'read since it: the item is not yet read until a list or the page '
        'arrives after the refusal', () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      await commit(store, dragOnB('mine'));
      final sent = await claimAll(store);
      await readServer(store, theyDeleted, pages: []);
      final server = Server()..rows = theyDeleted;
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
      expect(
        (await viewOf(store, 'mine')).state,
        const NeedsUser(RefusedAsPageDeleted()),
      );
      expect(await keepAnswer(store), notReadYet);
      await readServer(store, theyDeleted, pages: []);
      expect(await keepAnswer(store), gone);
    });

    test('a move to another page waits for both pages: after a list without '
        'the page it left, not yet until the page it goes to is read since '
        'the refusal, then gone', () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      await commit(
        store,
        movePatch('mine', elementId: 'e3', pageId: 'page-a', merge: drag),
      );
      expect(
        (await syncOf(store)).queue.entry('mine'),
        isA<PendingOp>().having(
          (entry) => entry.scope,
          'scope',
          const Moving(from: 'page-b', to: 'page-a'),
        ),
      );
      await sendTo(store, Server()..rows = theyDeleted);
      expect(
        (await viewOf(store, 'mine')).state,
        const NeedsUser(RefusedAsPageDeleted()),
      );
      await readServer(store, theyDeleted, pages: []);
      expect(await keepAnswer(store), notReadYet);
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(theyDeleted, 'page-a')),
      ]);
      expect(await keepAnswer(store), gone);
    });
  });

  group('a record announces a change only when there is one', () {
    test('a refused keep writes nothing and announces nothing, however '
        'often it is pressed', () async {
      final (engine, counts) = counting(MemoryEngine(MemoryStorage()));
      final store = await dragRefusedOnB(engine, Server()..rows = theyDeleted);
      await readServer(store, theyDeleted);
      final told = <StoreChange>[];
      final listening = store.changes.listen(told.add);
      counts.reset();
      for (var press = 0; press < 3; press++) {
        expect(await keepAnswer(store), gone);
      }
      await Future<void>.delayed(Duration.zero);
      await listening.cancel();
      expect(counts.commits, 0);
      expect(counts.keyWrites, 0);
      expect(told, isEmpty);
    });

    test('a record with a refused keep and a page list that is taken saves '
        'and announces once, with the summary after the list', () async {
      final (engine, counts) = counting(MemoryEngine(MemoryStorage()));
      final store = await dragRefusedOnB(engine, Server()..rows = theyDeleted);
      await readServer(store, theyDeleted);
      final queue = (await syncOf(store)).queue;
      final entry = queue.entry('mine')! as PendingOp;
      final told = <StoreChange>[];
      final listening = store.changes.listen(told.add);
      counts.reset();
      final recorded = await recordAll(store, [
        UserKeptMine(
          'mine',
          renamed(entry.op, 'mine-kept'),
          authored: const AuthoredNoRow(),
          shownVersion: serverVersionAsDrawn(queue, targetOf(entry.op)),
        ),
        await arrivalIn(store, headerReadOf(theyRestored)),
      ]);
      await Future<void>.delayed(Duration.zero);
      await listening.cancel();
      expect(recorded.outcomes, [
        isA<ReportNotApplicable>().having((o) => o.why, 'why', gone),
        isA<ReportApplied>(),
      ]);
      expect(counts.commits, 1);
      expect(told, [
        isA<StrategyRefreshed>()
            .having((c) => c.strategyPublicId, 'strategy', strategyId)
            .having((c) => c.summary, 'summary', recorded.summary),
      ]);
    });
    test('a look in which only the clock moved still announces the sync '
        'state it changed: an undo waiting for its row needs the player once '
        'its delete\'s resend window closes', () async {
      var clock = fixedClock();
      final store = await openCloudStore(
        MemoryEngine(MemoryStorage()),
        clock: () => clock,
      );
      await addCloud(store, initialRows());
      await commit(store, elementDelete('del'));
      await sendTo(store, Server()..rows = initialRows());
      clock = clock.add(const Duration(days: 28));
      await recordAll(store, [reconnected()]);
      final row = initialRows().element('e1')! as LiveElement;
      await commit(
        store,
        ElementAddOp(
          opId: 'back',
          elementPublicId: 'e1',
          pagePublicId: row.pagePublicId,
          payload: row.payload,
          sortIndex: row.sortIndex,
          expectedElementRevision: row.revision + 1,
        ),
      );
      expect((await viewOf(store, 'back')).state, const Waiting());
      final told = <StoreChange>[];
      final listening = store.changes.listen(told.add);
      clock = clock.add(const Duration(days: 2));
      final looked = await recordAll(store, []);
      await Future<void>.delayed(Duration.zero);
      await listening.cancel();
      expect(
        (await viewOf(store, 'back')).state,
        const NeedsUser(ChangedUnseen()),
      );
      expect(told, [
        isA<StrategyRefreshed>().having(
          (c) => (c.summary.sync as KeptInCloud).tally.attention,
          'attention',
          {Attention.changedUnseen: 1},
        ),
      ]);
      expect(looked.summary, (told.single as StrategyRefreshed).summary);
    });
  });
}
