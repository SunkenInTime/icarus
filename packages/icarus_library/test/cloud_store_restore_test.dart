import 'package:icarus_library/icarus_library.dart';
import 'dart:convert';

import 'package:icarus_library/src/cloud/codec.dart'
    show
        ShownPiece,
        ShownRead,
        decodeEntry,
        entryToJson,
        shownFromGroups,
        shownToGroups;
import 'package:icarus_library/src/store/summary.dart' show PageTally;
import 'package:test/test.dart';

import 'cloud_page_deleted_refusal_test.dart' show keepMine;
import 'cloud_server.dart';
import 'cloud_set_aside_test.dart' show replaced;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final strategyLife = strategyCreatedAt.millisecondsSinceEpoch;

final trashed = withOp(initialRows(), pageDelete('drop', 'page-b'));

final restored = withOp(trashed, restoreOf('page-b', opId: 'theirs'));

final before = trashed.strategy.revision;

final dropOp = pageDelete('drop', 'page-b');

PageRestoreOp restoreOf(String pageId, {String opId = 'restore'}) =>
    PageRestoreOp(opId: opId, pagePublicId: pageId);

StrategyPatchOp renamed(StrategyRowSet rows) => StrategyPatchOp(
  opId: 'their-name',
  expectedStrategyRevision: rows.strategy.revision,
  name: 'Renamed',
);

List<String> livePagesOf(StrategyRowSet rows) => [
  for (final page in rows.pages)
    if (page is LivePage) page.publicId,
];

Future<void> listed(
  LibraryStore store,
  StrategyRowSet server, {
  DateTime? deletedAt,
}) async {
  await recordAll(store, [
    await arrivalIn(store, headerReadOf(server, deletedAt: deletedAt)),
  ]);
  for (final page in livePagesOf(server)) {
    await recordAll(store, [await arrivalIn(store, pageReadOf(server, page))]);
  }
}

Future<LibraryStore> storeOver(
  StrategyRowSet server, {
  DateTime Function() clock = fixedClock,
  DateTime? deletedAt,
}) async {
  final store = await openCloudStore(
    MemoryEngine(MemoryStorage()),
    clock: clock,
  );
  savedValue(
    await store.addCloudStrategy(
      testAccount,
      stamped(headerReadOf(server, deletedAt: deletedAt)),
      stampedPages([
        for (final page in livePagesOf(server))
          pageReadOf(server, page) as PageRead,
      ]),
    ),
  );
  return store;
}

Future<Committed> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAs(testAccount, strategyId, op, seen: await seenIn(store)),
);

Future<SendBatch> answer(
  LibraryStore store,
  OpAnswer Function(StrategyOp) of,
) async {
  final sent = await claimAll(store);
  await recordAll(store, [
    for (final op in sent.ops) OpAnswered(sent.attempt, of(op), point: tick()),
  ]);
  return sent;
}

OpAnswer applied(StrategyOp op, int revision) =>
    AppliedAnswer(op.opId, revision: revision, life: strategyLife);

Future<StrategyContent> read(LibraryStore store) async =>
    strategyOf(await store.readStrategy(strategyId));

Future<List<String>> livePages(LibraryStore store) async => [
  for (final page in (await read(store)).pages)
    if (page is LivePage) page.publicId,
];

Future<int> revisionOf(LibraryStore store) async =>
    ((await read(store)).strategy as ReadableStrategy).revision;

Future<EntryView> viewOf(LibraryStore store, String id) async =>
    (await syncOf(store)).views[id]!;

Future<PageContent> pageIn(LibraryStore store, String page) async =>
    pageOf(await store.readPage(strategyId, page));

ReadablePageRow inAnotherStrategy(TrashedPage page) => switch (PageRow.decode({
  ...listedInTheTrash(page).toJson(),
  'strategyPublicId': 'another',
  'createdAt': createdAtOf(page) ?? fixtureLife,
})) {
  Read(:final value) => value,
  final other => throw StateError('$other'),
};

Future<List<String>> pagesHeld(LibraryStore store) async => [
  for (final page in (await read(store)).pages) page.publicId,
];

Future<List<ConfirmedTrashedPage>> offered(
  LibraryStore store,
  DateTime now,
) async => trashOffered(
  (await syncOf(store)).queue.shown,
  (await read(store)).pages,
  now,
);

void main() {
  group('a restore is drawn whole, as the server applies it', () {
    test('the page is back at once in its place with the strategy one '
        'revision on, its content not read until the server\'s page result '
        'fills it', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      expect(await revisionOf(store), before + 1);
      final waiting = await pageIn(store, 'page-b');
      expect(waiting.content, isA<ContentNotRead>());
      expect(waiting.elements, isEmpty);
      await answer(store, (op) => applied(op, before + 1));
      await listed(store, restored);
      final filled = await pageIn(store, 'page-b');
      expect(filled.content, isA<ContentShown>());
      expect(filled.elements.map((row) => row.publicId), ['e3']);
    });

    test('the trash the page list carries beside the live pages is what the '
        'restore applies from once the list has dropped the page: the page '
        'is back at once, with no items until its page result', () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      expect(await livePages(store), ['page-a']);
      expect(
        (await offered(store, fixedClock())).map((page) => page.publicId),
        ['page-b'],
      );
      expect(await pagesHeld(store), ['page-a']);
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      final waiting = await pageIn(store, 'page-b');
      expect(waiting.content, isA<ContentNotRead>());
      expect(waiting.elements, isEmpty);
    });

    test('a restored auto-named page goes back into the middle, at the '
        'place it left, and takes that place\'s name from the live page now '
        'holding it, which moves on one, as the server names them', () {
      final rows = strategyRows(
        pages: [
          page('a', sortIndex: 0, isAutoNamed: true),
          page('b', sortIndex: 1, isAutoNamed: true),
          page('c', sortIndex: 2, isAutoNamed: true),
          page('d', sortIndex: 3, isAutoNamed: true),
        ],
      );
      List<(String, String, int)> named(StrategyRowSet rows) => [
        for (final page in rows.pages)
          if (page case LivePage(
            :final publicId,
            :final name,
            :final sortIndex,
          ))
            (publicId, name, sortIndex),
      ]..sort((x, y) => x.$3.compareTo(y.$3));
      final gone = withOp(rows, pageDelete('drop-b', 'b'));
      expect(named(gone), [
        ('a', 'Page 1', 0),
        ('c', 'Page 2', 1),
        ('d', 'Page 3', 2),
      ]);
      final back = withOp(gone, restoreOf('b'));
      expect(named(back), [
        ('a', 'Page 1', 0),
        ('b', 'Page 2', 1),
        ('c', 'Page 3', 2),
        ('d', 'Page 4', 3),
      ]);
      expect(
        (back.page('b')! as LivePage).revision,
        (gone.page('b')! as TrashedPage).revision,
      );
      expect(
        (back.page('c')! as LivePage).revision,
        (gone.page('c')! as LivePage).revision + 1,
      );
      expect(back.strategy.revision, gone.strategy.revision + 1);
    });
  });

  group('a page add made after a restore', () {
    test(
      'lands, with no teammate involved: it expects the revision the '
      'restore raises and is checked against the list the server holds',
      () async {
        final store = await storeOver(trashed);
        await commit(store, restoreOf('page-b'));
        await commit(store, pageAdd('add', 'page-c', expected: before + 1));
        expect((await viewOf(store, 'add')).holds, [
          const BehindEntry('restore', Dependency.strategyChange),
        ]);
        final first = await answer(store, (op) => applied(op, before + 1));
        expect(first.ops.map((op) => op.opId), ['restore']);
        await listed(store, restored);
        final view = await viewOf(store, 'add');
        expect(view.state, const Waiting(), reason: '$view');
        expect(view.sendable, isTrue, reason: '$view');
        final second = await answer(store, (op) => applied(op, before + 2));
        expect(second.ops, [pageAdd('add', 'page-c', expected: before + 1)]);
        expect((await syncOf(store)).queue.entries, isEmpty);
      },
    );

    test('the server accepts the add at the strategy revision the restore '
        'produced', () {
      final server = Server()..rows = trashed;
      expect(server.apply(clientId, restoreOf('page-b')), isA<AppliedAnswer>());
      expect(
        server.apply(clientId, pageAdd('add', 'page-c', expected: before + 1)),
        isA<AppliedAnswer>(),
      );
      expect(
        livePagesOf(server.rows),
        unorderedEquals(['page-a', 'page-b', 'page-c']),
      );
    });
  });

  group('a teammate restored the page first', () {
    Future<EntryView> addAfterTheirs(
      StrategyRowSet base,
      StrategyOp mine,
      StrategyRowSet server,
    ) async {
      final store = await storeOver(base);
      await commit(store, mine);
      await commit(
        store,
        pageAdd('add', 'page-c', expected: await revisionOf(store)),
      );
      await answer(
        store,
        (op) => NoopAnswer(
          op.opId,
          revision: server.strategy.revision,
          replay: NoopReplay.notApplied,
          life: strategyLife,
        ),
      );
      await listed(store, server);
      return viewOf(store, 'add');
    }

    test('and nothing else: the no-op is at the revision this device '
        'predicted, and the add goes', () async {
      final view = await addAfterTheirs(trashed, restoreOf('page-b'), restored);
      expect(view.state, const Waiting(), reason: '$view');
      expect(view.sendable, isTrue, reason: '$view');
    });

    test('and renamed the strategy: the add waits on the user, as an add '
        'behind a page delete a teammate made first does', () async {
      final restoreThenRename = await addAfterTheirs(
        trashed,
        restoreOf('page-b'),
        withOp(restored, renamed(restored)),
      );
      final deletedByThem = withOp(
        initialRows(),
        pageDelete('their-drop', 'page-b'),
      );
      final deleteThenRename = await addAfterTheirs(
        initialRows(),
        pageDelete('mine', 'page-b'),
        withOp(deletedByThem, renamed(deletedByThem)),
      );
      expect(restoreThenRename.state, deleteThenRename.state);
      expect(restoreThenRename.holds, deleteThenRename.holds);
      expect(restoreThenRename.state, const NeedsUser(ChangedUnseen()));
    });
  });

  test('Q3: a page list that still shows the page in the trash while the '
      'restore waits leaves the page drawn back', () async {
    final store = await storeOver(trashed);
    await commit(store, restoreOf('page-b'));
    await listed(store, trashed);
    expect(await livePages(store), ['page-a', 'page-b']);
    expect((await viewOf(store, 'restore')).sendable, isTrue);
  });

  group('Q2: a restore of a page past its time in the trash', () {
    final now = fixedClock();
    final expiredAt = now.subtract(trashRetention + const Duration(days: 1));

    test(
      'is not offered: the listed row says it cannot be restored now',
      () async {
        final store = await storeOver(trashed, deletedAt: expiredAt);
        expect(await offered(store, now), isEmpty);
        final row = (await syncOf(
          store,
        )).queue.shown.trashListed.entries.single;
        expect(row.restorableUntil!.isBefore(now), isTrue);
        expect(row.restorableAt(now), isFalse);
        expect(row.restorableAt(row.restorableUntil!), isFalse);
        expect(
          row.restorableAt(
            row.restorableUntil!.subtract(const Duration(milliseconds: 1)),
          ),
          isTrue,
        );
      },
    );

    test('sent anyway, is refused as not found and asks the user; once the '
        'user lets it go, nothing is left behind, and a page list without '
        'the purged row drops it', () async {
      final store = await storeOver(trashed, deletedAt: expiredAt);
      await commit(store, restoreOf('page-b'));
      await answer(
        store,
        (op) => RejectedAnswer(
          op.opId,
          RejectionReason.notFound,
          const NoServerCopy(),
        ),
      );
      const refused = NeedsUser(
        RefusedByServer(
          RejectedByServer(RejectionReason.notFound, NoServerCopy()),
        ),
      );
      expect((await viewOf(store, 'restore')).state, refused);
      expect(await livePages(store), ['page-a']);
      await recordAll(store, [const UserDiscarded('restore')]);
      final cloud = await syncOf(store);
      expect(cloud.queue.entries, isEmpty);
      expect(cloud.queue.landed, isEmpty);
      expect(resultsNeeded(cloud.queue, now), isEmpty);
      expect(await livePages(store), ['page-a']);
      expect(await revisionOf(store), before);
      expect(
        (await syncOf(
          store,
        )).queue.shown.trashListed.entries.map((page) => page.publicId),
        ['page-b'],
      );
      await listed(store, withoutPage(trashed, 'page-b'));
      expect(
        [for (final page in (await read(store)).pages) page.publicId],
        ['page-a'],
      );
      expect((await syncOf(store)).queue.shown.trashListed, TrashKnown([]));
      expect(resultsNeeded((await syncOf(store)).queue, now), isEmpty);
    });
  });

  test('Q4: undo right after a restore deletes the page again, as undo '
      'after adding a page does', () async {
    Future<UndoBuild> undoAfter(StrategyRowSet base, StrategyOp op) async {
      final store = await storeOver(base);
      final done = await commit(store, op);
      final content = await read(store);
      return buildUndo(
        StrategyRowSet(
          strategy: content.strategy as ReadableStrategy,
          pages: content.pages,
          settings: content.settings.values,
          elements: const [],
          lineupGroups: const [],
        ),
        done.undo,
        opId: 'undo',
        defaultSettings: defaultSettings,
      );
    }

    final afterRestore = await undoAfter(trashed, restoreOf('page-b'));
    final afterAdd = await undoAfter(
      initialRows(),
      pageAdd('add', 'page-c', expected: 1),
    );
    expect(
      afterRestore,
      isA<UndoReady>().having(
        (undo) => undo.op,
        'op',
        pageDelete('undo', 'page-b', expected: before + 1),
      ),
    );
    expect(
      afterAdd,
      isA<UndoReady>().having(
        (undo) => undo.op,
        'op',
        pageDelete('undo', 'page-c', expected: 2),
      ),
    );
  });

  test('a restore sent again after its answer was lost lands once and '
      'draws the page', () async {
    var clock = fixedClock();
    final store = await storeOver(trashed, clock: () => clock);
    await commit(store, restoreOf('page-b'));
    final lost = await claimAll(store);
    await recordAll(store, [
      TransportFailed(lost.attempt, TransportFailure.network, at: clock),
    ]);
    clock = clock.add(const Duration(minutes: 10));
    final server = Server()..rows = trashed;
    expect(server.apply(clientId, lost.ops.single), isA<AppliedAnswer>());
    final again = await claimAll(store);
    expect(again.ops, lost.ops);
    final replayed = server.apply(clientId, again.ops.single);
    expect(
      replayed,
      isA<NoopAnswer>()
          .having((noop) => noop.revision, 'revision', before + 1)
          .having(
            (noop) => noop.replay,
            'replay',
            NoopReplay.appliedWhenFirstReceived,
          ),
    );
    final effects = effectsOf(
      await recordAll(store, [
        OpAnswered(again.attempt, replayed, point: tick()),
      ]),
    );
    expect(
      effects,
      contains(const OpRemoved('restore', Delivered(Delivery.applied))),
    );
    await listed(store, server.rows);
    expect(await livePages(store), ['page-a', 'page-b']);
    expect((await syncOf(store)).queue.entries, isEmpty);
  });

  test('an edit to the page made after the restore waits for it', () async {
    final store = await storeOver(trashed);
    await commit(store, restoreOf('page-b'));
    await listed(store, trashed);
    await commit(store, elementAdd('edit', elementId: 'e9', pageId: 'page-b'));
    expect(
      (await viewOf(store, 'edit')).holds,
      contains(const BehindEntry('restore', Dependency.pageRestore)),
    );
    final first = await answer(store, (op) => applied(op, before + 1));
    expect(first.ops.map((op) => op.opId), ['restore']);
    await listed(store, restored);
    expect((await viewOf(store, 'edit')).sendable, isTrue);
  });

  group('the stored queue', () {
    PendingOp entryOf(QueueEntry entry) => switch (entry) {
      final PendingOp pending => pending,
      final other => fail('$other'),
    };

    test('a queued restore and a landed one read back as written', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      final entry = entryOf((await syncOf(store)).queue.entries.single);
      expect(entryToJson(entry)['op'], {
        'opId': 'restore',
        'type': 'page.restore',
        'pagePublicId': 'page-b',
      });
      expect(
        decodeEntry(entry.place, entryToJson(entry), sendable: true),
        isA<Read<QueueEntry>>().having((read) => read.value, 'entry', entry),
      );
      await answer(store, (op) => applied(op, before + 1));
      final work = (await syncOf(store)).queue.landed.single;
      expect(work.op, restoreOf('page-b'));
      expect(work.shape, LandedShape.partial);
    });

    test('a page delete recorded before the restore op existed reads as '
        'it did', () {
      const recorded = {
        'version': 1,
        'kind': 'op',
        'op': {
          'opId': 'drop',
          'type': 'page.delete',
          'pagePublicId': 'page-b',
          'expectedStrategyRevision': 1,
        },
        'scope': {'page': 'page-b'},
        'authored': {'revision': 1, 'life': fixtureLife, 'digest': 'd'},
        'authoredIn': 2,
        'authoredAt': 1795737600000,
        'retriedAfter': 0,
        'work': 'op',
        'refusal': null,
      };
      expect(
        decodeEntry(3, recorded, sendable: true),
        isA<Read<QueueEntry>>()
            .having(
              (read) => entryOf(read.value).op,
              'op',
              pageDelete('drop', 'page-b'),
            )
            .having((read) => entryToJson(read.value), 'written', recorded),
      );
    });

    test('a trashed row stored before restorableUntil was kept reads as '
        'not offered for restore', () {
      final listedRow = listedInTheTrash(
        trashed.page('page-b')! as TrashedPage,
      );
      final older = {...listedRow.toJson()}..remove('restorableUntil');
      final read = PageRow.decode(older);
      expect(
        read,
        isA<Read<ReadablePageRow>>().having(
          (read) => read.value,
          'row',
          isA<ConfirmedTrashedPage>()
              .having((row) => row.restorableUntil, 'until', isNull)
              .having((row) => row.restorableAt(fixedClock()), 'now', isFalse),
        ),
      );
      expect(
        listedRow.toJson()['restorableUntil'],
        listedRow.restorableUntil!.millisecondsSinceEpoch,
      );
    });
  });

  group('the trash beside the page list', () {
    for (final (name, entry, problem) in [
      (
        'belongs to another strategy',
        inAnotherStrategy(trashed.page('page-b')! as TrashedPage)
            as ConfirmedTrashedPage,
        'page page-b in the trash belongs to another strategy',
      ),
      (
        'is listed live in the same reply',
        listedInTheTrash(
          withOp(initialRows(), pageDelete('x', 'page-a')).page('page-a')!
              as TrashedPage,
        ),
        'page page-a is in the trash and listed live',
      ),
    ]) {
      test('a page list whose trash holds a page that $name is taken for its '
          'live pages, with the trash unreadable and reported', () async {
        final store = await openCloudStore(MemoryEngine(MemoryStorage()));
        await addCloud(store, initialRows());
        final server = withOp(initialRows(), pageAdd('add', 'page-c'));
        final listed = headerReadOf(server, asked: false);
        final recorded = await recordAll(store, [
          await arrivalIn(
            store,
            HeaderRead(
              strategy: listed.strategy,
              pages: listed.pages,
              settings: listed.settings,
              trash: TrashKnown([entry]),
            ),
          ),
        ]);
        final shown = (await syncOf(store)).queue.shown;
        expect(shown.pages.keys, contains('page-c'));
        expect(shown.trashListed, TrashUnreadable(problem));
        expect(effectsOf(recorded), contains(ReportTrashUnreadable(problem)));
      });
    }

    TrashListed trashOf(CloudStrategy cloud) => cloud.queue.shown.trashListed;

    Future<TrashListed> trashIn(LibraryStore store) async =>
        trashOf(await syncOf(store));

    TrashKnown known(StrategyRowSet rows) =>
        headerReadOf(rows).trash as TrashKnown;

    Future<Recorded> listAt(
      LibraryStore store,
      HeaderRead list,
      ResultPoint point,
    ) async => recordAll(store, [
      BaseArrived(
        list,
        session: (await syncOf(store)).queue.session.number,
        point: point,
      ),
    ]);

    final otherTrashed = withOp(
      restored,
      pageDelete('drop-a', 'page-a', expected: before + 1),
    );

    Future<LibraryStore> storeListedAs(HeaderRead list) async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(list),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      return store;
    }

    test('is stored with the list and read back after the store opens '
        'again', () async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      final kept = await trashIn(store);
      expect(kept, known(trashed));
      await store.close();
      final reopened = await openCloudStore(MemoryEngine(storage));
      expect(await trashIn(reopened), kept);
      expect(
        (await offered(reopened, fixedClock())).map((page) => page.publicId),
        ['page-b'],
      );
    });

    Map<ShownPiece, String> storedWith(
      Shown shown,
      Map<String, Object?> Function(Map<String, Object?> header) change,
    ) {
      final groups = shownToGroups(shown);
      final header = groups.entries.singleWhere(
        (group) => group.value.containsKey('trash'),
      );
      return {
        for (final MapEntry(:key, :value) in groups.entries)
          key: jsonEncode(key == header.key ? change({...value}) : value),
      };
    }

    Shown readBack(Map<ShownPiece, String> groups) =>
        switch (shownFromGroups(groups)) {
          ShownRead(:final shown) => shown,
          final other => fail('$other'),
        };

    test('a store written before the trash was kept reads it as not known, '
        'and everything else as it was', () async {
      final shown = (await syncOf(await storeOver(trashed))).queue.shown;
      final read = readBack(
        storedWith(shown, (header) => header..remove('trash')),
      );
      expect(read.trashListed, const TrashNotKnown());
      expect(read.pages, shown.pages);
      expect(read.rows, shown.rows);
      expect(read.highest, shown.highest);
    });

    test('a stored trash entry that cannot be read costs only the trash: the '
        'rest reads as it was, and nothing is offered', () async {
      final shown = (await syncOf(await storeOver(trashed))).queue.shown;
      final read = readBack(
        storedWith(
          shown,
          (header) => header
            ..['trash'] = [
              {'publicId': 'page-b', 'deleted': true},
            ],
        ),
      );
      expect(read.trashListed, isA<TrashUnreadable>());
      expect(read.trashListed.entries, isEmpty);
      expect(read.pages, shown.pages);
      expect(read.rows, shown.rows);
      expect(read.highest, shown.highest);
    });

    test('a stored trash this build cannot read is reported once the stored '
        'copy loads, and the rest of the copy loads as it was', () async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      final pagesBefore = (await syncOf(store)).queue.shown.pages;
      await store.close();
      final area = strategyArea(strategyId);
      final contents = {
        for (final MapEntry(:key, :value) in storage.contents.entries)
          key: {...value},
      };
      final header = jsonDecode(contents[area]!['read/header']!) as Map;
      contents[area]!['read/header'] = jsonEncode({
        ...header,
        'trash': [
          {'publicId': 'page-b', 'deleted': true},
        ],
      });
      final reopened = await openCloudStore(
        MemoryEngine(MemoryStorage(contents)),
      );
      final changes = <StoreChange>[];
      final listening = reopened.changes.listen(changes.add);
      final cloud = await syncOf(reopened);
      await Future<void>.delayed(Duration.zero);
      await listening.cancel();
      expect(cloud.queue.shown.trashListed, isA<TrashUnreadable>());
      expect(cloud.queue.shown.pages, pagesBefore);
      expect(changes.whereType<StoredTrashUnreadable>(), hasLength(1));
    });

    test('a stored mark of unreadable trash that is not text reads as '
        'trash that cannot be read, and is reported once the stored copy '
        'loads', () async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      await store.close();
      final area = strategyArea(strategyId);
      final contents = {
        for (final MapEntry(:key, :value) in storage.contents.entries)
          key: {...value},
      };
      final header = jsonDecode(contents[area]!['read/header']!) as Map;
      contents[area]!['read/header'] = jsonEncode({
        ...header,
        'trashUnreadable': 7,
      });
      final reopened = await openCloudStore(
        MemoryEngine(MemoryStorage(contents)),
      );
      final changes = <StoreChange>[];
      final listening = reopened.changes.listen(changes.add);
      final cloud = await syncOf(reopened);
      await Future<void>.delayed(Duration.zero);
      await listening.cancel();
      expect(
        cloud.queue.shown.trashListed,
        const TrashUnreadable('the stored trash marker is not text'),
      );
      expect(changes.whereType<StoredTrashUnreadable>(), hasLength(1));
    });

    for (final (name, newerFirst) in [
      ('the older first', false),
      ('the newer first', true),
    ]) {
      test('two page lists delivered $name end with the newer one\'s trash, '
          'whole, straight after the later reply', () async {
        final store = await openCloudStore(MemoryEngine(MemoryStorage()));
        await addCloud(store, initialRows());
        final older = tick();
        final newer = tick();
        final deliveries = [
          (headerReadOf(trashed), older),
          (headerReadOf(otherTrashed), newer),
        ];
        for (final (list, point)
            in newerFirst ? deliveries.reversed : deliveries) {
          await listAt(store, list, point);
        }
        expect(await trashIn(store), known(otherTrashed));
      });
    }

    test('a newer page list that did not ask for the trash leaves the trash '
        'as it was', () async {
      final store = await storeOver(trashed);
      final kept = await trashIn(store);
      await listAt(store, headerReadOf(trashed, asked: false), tick());
      expect(await trashIn(store), kept);
    });

    for (final (name, askingFirst) in [
      ('the one that asked first', true),
      ('the one that did not ask first', false),
    ]) {
      test('two page lists at one point, one that asked for the trash and one '
          'that did not, delivered $name, end with the trash the asking one '
          'carried', () async {
        final store = await storeListedAs(headerReadOf(trashed, asked: false));
        expect(await trashIn(store), const TrashNotKnown());
        final point = tick();
        final asking = headerReadOf(trashed);
        final notAsking = headerReadOf(trashed, asked: false);
        final effects = <QueueEffect>[];
        for (final list
            in askingFirst ? [asking, notAsking] : [notAsking, asking]) {
          effects.addAll(effectsOf(await listAt(store, list, point)));
        }
        expect(await trashIn(store), known(trashed));
        expect(effects.whereType<ReportSameOrderDiffers>(), isEmpty);
      });
    }

    test('two page lists at one point that both asked and differ in their '
        'trash are reported, and the first stays', () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      final point = tick();
      await listAt(store, headerReadOf(trashed), point);
      final second = HeaderRead(
        strategy: trashed.strategy,
        pages: headerReadOf(trashed).pages,
        settings: headerReadOf(trashed).settings,
        trash: TrashKnown(const []),
      );
      final effects = effectsOf(await listAt(store, second, point));
      expect(effects, contains(const ReportSameOrderDiffers(null)));
      expect(await trashIn(store), known(trashed));
    });

    test('a page list whose trash cannot be read is taken for its live pages, '
        'with the trash not known and reported', () async {
      final store = await storeOver(trashed);
      final unreadable = HeaderRead(
        strategy: restored.strategy,
        pages: headerReadOf(restored).pages,
        settings: headerReadOf(restored).settings,
        trash: const TrashUnreadable('a trashed page with no deletedBy'),
      );
      final effects = effectsOf(await listAt(store, unreadable, tick()));
      expect(
        effects,
        contains(
          const ReportTrashUnreadable('a trashed page with no deletedBy'),
        ),
      );
      expect(await livePages(store), ['page-a', 'page-b']);
      expect(await trashIn(store), isA<TrashUnreadable>());
      expect(await offered(store, fixedClock()), isEmpty);
    });

    test('no other answer touches it: a page result, a page gone, and an '
        'answered edit each leave it as it was', () async {
      final store = await storeOver(trashed);
      final kept = await trashIn(store);
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(trashed, 'page-a')),
      ]);
      expect(await trashIn(store), kept);
      await recordAll(store, [
        await arrivalIn(store, const PageGone('page-b')),
      ]);
      expect(await trashIn(store), kept);
      await commit(store, renamed(trashed));
      expect(await trashIn(store), kept);
      await answer(store, (op) => applied(op, before + 1));
      expect(await trashIn(store), kept);
    });
  });

  group('a restore the server refused', () {
    test('is not drawn: the tab goes, the refusal waits for the user, and an '
        'item added on the tab before the refusal waits behind it; once the '
        'user lets the restore go the item is sent, and the server\'s '
        'page-deleted answer asks the user about it', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      await commit(store, elementAdd('add', elementId: 'e9', pageId: 'page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      final sent = await answer(
        store,
        (op) => RejectedAnswer(
          op.opId,
          RejectionReason.notFound,
          const NoServerCopy(),
        ),
      );
      expect(sent.ops.map((op) => op.opId), ['restore']);
      expect(await livePages(store), ['page-a']);
      expect(
        (await viewOf(store, 'restore')).state,
        const NeedsUser(
          RefusedByServer(
            RejectedByServer(RejectionReason.notFound, NoServerCopy()),
          ),
        ),
      );
      final add = await viewOf(store, 'add');
      expect(add.holds, [const BehindEntry('restore', Dependency.pageRestore)]);
      expect(add.sendable, isFalse);
      await recordAll(store, [const UserDiscarded('restore')]);
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['add'],
      );
      expect(await livePages(store), ['page-a']);
      final next = await claimAll(store);
      expect(next.ops.map((op) => op.opId), ['add']);
      final server = Server()..rows = trashed;
      await recordAll(store, [
        OpAnswered(
          next.attempt,
          server.apply(clientId, next.ops.single),
          point: tick(),
        ),
      ]);
      expect(
        (await viewOf(store, 'add')).state,
        const NeedsUser(RefusedAsPageDeleted()),
      );
    });
  });

  group('undo of my own page delete, committed here as the op the store-owned '
      'editor\'s Undo will send (the app\'s Undo does not send it yet)', () {
    Future<UndoBuild> undoOf(LibraryStore store, Committed done) async {
      final content = await read(store);
      return buildUndo(
        StrategyRowSet(
          strategy: content.strategy as ReadableStrategy,
          pages: content.pages,
          settings: content.settings.values,
          elements: const [],
          lineupGroups: const [],
        ),
        done.undo,
        opId: 'undo',
        defaultSettings: defaultSettings,
      );
    }

    PageSettingsPatchOp settingsEdit(int revision) => PageSettingsPatchOp(
      opId: 'settings',
      pagePublicId: 'page-b',
      settings: const PageSettings(
        agentSize: 2,
        abilitySize: 2,
        useNeutralTeamColors: true,
      ),
      expectedPageSettingsRevision: revision,
    );

    test('with my delete already sent, while the store still holds the '
        'page\'s content (no list has cleared my delete\'s row), it draws that '
        'content and those settings at once, and a settings edit is the '
        'page\'s own and is taken', () async {
      final store = await storeOver(initialRows());
      final held = await pageIn(store, 'page-b');
      final done = await commit(store, pageDelete('drop', 'page-b'));
      expect((await claimAll(store)).ops.map((op) => op.opId), ['drop']);
      expect(await livePages(store), ['page-a']);
      expect(
        await undoOf(store, done),
        isA<RestoreFromTrash>().having(
          (undo) => undo.pagePublicId,
          'page',
          'page-b',
        ),
      );
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      final back = await pageIn(store, 'page-b');
      expect(back.content, isA<ContentShown>());
      expect(
        back.elements.map((row) => row.publicId),
        held.elements.map((row) => row.publicId),
      );
      final stored = back.settings as SettingsStored;
      expect(stored.row, (held.settings as SettingsStored).row);
      await commit(
        store,
        settingsEdit((stored.row as ReadablePageSettings).revision),
      );
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['drop', 'restore', 'settings'],
      );
    });

    test('once a page list without the page has cleared my delete\'s row, '
        'it draws from the trash the list carries: unread, with no settings '
        'of its own, and a settings edit is refused', () async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      expect((await syncOf(store)).queue.landed, isEmpty);
      expect(await pagesHeld(store), ['page-a']);
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      final back = await pageIn(store, 'page-b');
      expect(back.content, isA<ContentNotRead>());
      expect(back.elements, isEmpty);
      expect(back.settings, isA<NoSettingsStored>());
      final refused = await store.commitAs(
        testAccount,
        strategyId,
        settingsEdit(1),
        seen: await seenIn(store),
      );
      expect(
        refused,
        isA<Refused<Object?, Object?>>().having(
          (result) => result.reason,
          'reason',
          isA<SettingsNeedContent>().having(
            (refusal) => refusal.pagePublicId,
            'page',
            'page-b',
          ),
        ),
      );
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['restore'],
      );
    });

    test('once a page list holds the page neither live nor in the trash, '
        'the restore is refused at commit and nothing is queued', () async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await answer(store, (op) => applied(op, before));
      await listed(store, withoutPage(trashed, 'page-b'));
      expect(await pagesHeld(store), ['page-a']);
      final refused = await store.commitAs(
        testAccount,
        strategyId,
        restoreOf('page-b'),
        seen: await seenIn(store),
      );
      expect(
        refused,
        isA<Refused<Object?, Object?>>().having(
          (result) => result.reason,
          'reason',
          RestoreNotTaken('page-b'),
        ),
      );
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect(await livePages(store), ['page-a']);
    });
  });

  group('the server still judges', () {
    test('a page the trash still lists, though the server has purged it, is '
        'sent anyway; the server refuses it, the refusal is recorded, and '
        'the page is not drawn', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      final sent = await claimAll(store);
      final server = Server()..rows = withoutPage(trashed, 'page-b');
      final reply = server.apply(clientId, sent.ops.single);
      expect(
        reply,
        isA<RejectedAnswer>().having(
          (answer) => answer.reason,
          'reason',
          RejectionReason.notFound,
        ),
      );
      await recordAll(store, [OpAnswered(sent.attempt, reply, point: tick())]);
      expect(
        (await viewOf(store, 'restore')).state,
        const NeedsUser(
          RefusedByServer(
            RejectedByServer(RejectionReason.notFound, NoServerCopy()),
          ),
        ),
      );
      expect(await livePages(store), ['page-a']);
    });

    test('the pretend server refuses a restore at the end of the trash\'s '
        'time and for another strategy\'s page, as Convex does', () {
      final server = Server()..rows = trashed;
      server.now = listedDeletedAt.add(trashRetention);
      expect(
        server.apply(clientId, restoreOf('page-b', opId: 'late')),
        isA<RejectedAnswer>().having(
          (answer) => answer.reason,
          'reason',
          RejectionReason.notFound,
        ),
      );
      final elsewhere = Server()
        ..rows = StrategyRowSet(
          strategy: trashed.strategy,
          pages: [
            for (final page in trashed.pages)
              if (page case final TrashedPage trashedPage)
                inAnotherStrategy(trashedPage)
              else
                page,
          ],
          settings: trashed.settings,
          elements: trashed.elements,
          lineupGroups: trashed.lineupGroups,
        );
      expect(
        elsewhere.apply(clientId, restoreOf('page-b', opId: 'theirs')),
        isA<RejectedAnswer>().having(
          (answer) => answer.reason,
          'reason',
          RejectionReason.notFound,
        ),
      );
      final inTime = Server()..rows = trashed;
      inTime.now = listedDeletedAt.add(
        trashRetention - const Duration(minutes: 1),
      );
      expect(
        inTime.apply(clientId, restoreOf('page-b', opId: 'in-time')),
        isA<AppliedAnswer>(),
      );
    });

    test('a live page needs no restore: nothing is queued', () async {
      final store = await storeOver(trashed);
      final result = await store.commitAs(
        testAccount,
        strategyId,
        restoreOf('page-a'),
        seen: await seenIn(store),
      );
      expect(result, isNot(isA<Refused<Object?, Object?>>()));
      expect((await syncOf(store)).queue.entries, isEmpty);
    });

    test('a page in neither the drawn rows nor the trash is refused at '
        'commit', () async {
      final store = await storeOver(trashed);
      final refused = await store.commitAs(
        testAccount,
        strategyId,
        restoreOf('page-z'),
        seen: await seenIn(store),
      );
      expect(
        refused,
        isA<Refused<Object?, Object?>>().having(
          (result) => result.reason,
          'reason',
          RestoreNotTaken('page-z'),
        ),
      );
      expect((await syncOf(store)).queue.entries, isEmpty);
    });
  });

  group('a restored page the store holds no content for, before its read', () {
    test('has no settings of its own: a settings edit and a copy are '
        'refused at commit for that reason, nothing of either is stored or '
        'claimed, and the page then takes the server\'s settings from its '
        'read', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      expect((await pageIn(store, 'page-b')).settings, isA<NoSettingsStored>());
      final settingsEdit = await store.commitAs(
        testAccount,
        strategyId,
        const PageSettingsPatchOp(
          opId: 'settings',
          pagePublicId: 'page-b',
          settings: defaultSettings,
          expectedPageSettingsRevision: 1,
        ),
        seen: await seenIn(store),
      );
      expect(
        settingsEdit,
        isA<Refused<Object?, Object?>>().having(
          (result) => result.reason,
          'reason',
          isA<SettingsNeedContent>().having(
            (refusal) => refusal.pagePublicId,
            'page',
            'page-b',
          ),
        ),
      );
      final copy = await store.commitAs(
        testAccount,
        strategyId,
        pageAdd('copy', 'page-c', expected: before + 1, copyFrom: 'page-b'),
        seen: await seenIn(store),
      );
      expect(
        copy,
        isA<Refused<Object?, Object?>>().having(
          (result) => result.reason,
          'reason',
          isA<CopyNeedsContent>().having(
            (stop) => stop.pagePublicId,
            'page',
            'page-b',
          ),
        ),
      );
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['restore'],
      );
      expect((await pageIn(store, 'page-b')).settings, isA<NoSettingsStored>());
      expect(await livePages(store), ['page-a', 'page-b']);
      final sent = await answer(store, (op) => applied(op, before + 1));
      expect(sent.ops, [restoreOf('page-b')]);
      await listed(store, restored);
      final filled = await pageIn(store, 'page-b');
      expect(
        filled.settings,
        isA<SettingsStored>().having(
          (stored) => stored.row,
          'row',
          restored.settingsOf('page-b'),
        ),
      );
    });

    test('offline, the page is back at once, empty, and the restore waits '
        'to be sent under the offline face', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      expect((await pageIn(store, 'page-b')).content, isA<ContentNotRead>());
      final cloud = await syncOf(store);
      expect(cloud.views['restore']!.sendable, isTrue);
      expect(
        syncStateOf(
          OwnedBy(cloud.owner),
          cloud.tally,
          network: Network.offline,
          signedIn: SignedInAs(testAccount),
        ),
        isA<Outstanding>().having((state) => state.face, 'face', Face.offline),
      );
    });
  });

  group('an unsent page delete undone before it is sent', () {
    Future<List<String>> queued(LibraryStore store) async => [
      for (final entry in (await syncOf(store)).queue.entries) entry.id,
    ];

    test(
      'offline: the delete is taken back and the restore is not queued, '
      'so nothing is sent, nothing is read, and the page is as it was',
      () async {
        final store = await storeOver(initialRows());
        await recordAll(store, [const ConnectionLost()]);
        final held = await pageIn(store, 'page-b');
        await commit(store, pageDelete('drop', 'page-b'));
        expect(await livePages(store), ['page-a']);
        final recorded = await store.commitAs(
          testAccount,
          strategyId,
          restoreOf('page-b'),
          seen: await seenIn(store),
        );
        expect(recorded, isA<Saved<Committed, CommitRefusal>>());
        expect(await queued(store), isEmpty);
        expect(await livePages(store), ['page-a', 'page-b']);
        final back = await pageIn(store, 'page-b');
        expect(back.content, isA<ContentShown>());
        expect(
          back.elements.map((row) => row.publicId),
          held.elements.map((row) => row.publicId),
        );
        expect(
          resultsNeeded((await syncOf(store)).queue, fixedClock()),
          isEmpty,
        );
      },
    );

    test('the removal is recorded as undone before sending, naming the '
        'restore', () async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      final queue = (await syncOf(store)).queue;
      final step = transition(
        queue,
        UserEdited(editOfAnotherLife(restoreOf('page-b'))),
        now: fixedClock(),
      );
      expect(
        (step as Stepped).effects,
        contains(const OpRemoved('drop', UndoneBeforeSending('restore'))),
      );
    });

    test('my unsent edit on the page, queued before the delete, simply goes, '
        'in order, and the page never left', () async {
      final store = await storeOver(initialRows());
      final server = Server()..rows = initialRows();
      await commit(store, movePatch('mine', elementId: 'e3', pageId: 'page-b'));
      await commit(store, pageDelete('drop', 'page-b'));
      await commit(store, restoreOf('page-b'));
      expect(await queued(store), ['mine']);
      final sent = await answer(store, (op) => server.apply(clientId, op));
      expect(sent.ops.map((op) => op.opId), ['mine']);
      expect(server.rows.page('page-b'), isA<LivePage>());
      expect(await queued(store), isEmpty);
    });

    test(
      'a reopen between the delete and the undo still takes it back',
      () async {
        final storage = MemoryStorage();
        var store = await openCloudStore(MemoryEngine(storage));
        await addCloud(store, initialRows());
        await commit(store, pageDelete('drop', 'page-b'));
        await store.close();
        store = await openCloudStore(MemoryEngine(storage));
        await recordAll(store, [const AppRestarted(build: build)]);
        await commit(store, restoreOf('page-b'));
        expect(await queued(store), isEmpty);
        expect(await livePages(store), ['page-a', 'page-b']);
      },
    );

    group('cannot be taken back, so both are sent, as main does', () {
      test(
        'a rename of another page queued after the delete: the delete renumbered '
        'that page, so the rename names a revision only the delete gives it',
        () async {
          final store = await storeOver(initialRows());
          await commit(store, pageDelete('drop', 'page-b'));
          final pageA =
              (await read(
                    store,
                  )).pages.firstWhere((page) => page.publicId == 'page-a')
                  as LivePage;
          await commit(
            store,
            PagePatchOp(
              opId: 'rename',
              pagePublicId: 'page-a',
              expectedPageRevision: pageA.revision,
              name: 'Renamed',
            ),
          );
          await commit(store, restoreOf('page-b'));
          expect(await queued(store), ['drop', 'rename', 'restore']);
        },
      );

      test('the delete is already claimed', () async {
        final store = await storeOver(initialRows());
        await commit(store, pageDelete('drop', 'page-b'));
        await claimAll(store);
        await commit(store, restoreOf('page-b'));
        expect(await queued(store), ['drop', 'restore']);
      });

      test('the delete was refused and waits for the player', () async {
        final store = await storeOver(initialRows());
        await commit(store, pageDelete('drop', 'page-b'));
        await answer(
          store,
          (op) => RejectedAnswer(
            op.opId,
            RejectionReason.revisionMismatch,
            const NoServerCopy(),
          ),
        );
        await commit(store, restoreOf('page-b'));
        expect(await queued(store), ['drop', 'restore']);
      });

      test(
        'a page add queued after the delete moved the strategy on',
        () async {
          final store = await storeOver(initialRows());
          await commit(store, pageDelete('drop', 'page-b'));
          await commit(
            store,
            pageAdd('add', 'page-c', expected: await revisionOf(store)),
          );
          await commit(store, restoreOf('page-b'));
          expect(await queued(store), ['drop', 'add', 'restore']);
        },
      );

      test(
        'a strategy rename queued after the delete moved the strategy on',
        () async {
          final store = await storeOver(initialRows());
          await commit(store, pageDelete('drop', 'page-b'));
          await commit(
            store,
            StrategyPatchOp(
              opId: 'rename',
              expectedStrategyRevision: await revisionOf(store),
              name: 'Renamed',
            ),
          );
          await commit(store, restoreOf('page-b'));
          expect(await queued(store), ['drop', 'rename', 'restore']);
        },
      );
    });
  });

  group('my own work on a restored page whose content is not read (the '
      'shapes of the model\'s seeds 378 and 142)', () {
    Future<LibraryStore> restoredUnreadWithMyWork(
      List<StrategyOp> Function(int revision) work,
    ) async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await claimAll(store);
      await commit(store, restoreOf('page-b'));
      for (final op in work(1)) {
        await commit(store, op);
      }
      final queue = (await syncOf(store)).queue;
      final attempt = queue.attempts.values.single;
      await recordAll(store, [
        OpAnswered(attempt.number, applied(dropOp, before), point: tick()),
      ]);
      await listed(store, trashed);
      expect(await livePages(store), ['page-a', 'page-b']);
      expect((await pageIn(store, 'page-b')).content, isA<ContentNotRead>());
      return store;
    }

    test('378: my delete of an item, its put-back and a move are queued; '
        'once the page is unread, the item is not drawn, an edit of it is '
        'refused as not found, and nothing goes out at a revision it '
        'guessed', () async {
      final store = await restoredUnreadWithMyWork(
        (revision) => [
          elementDelete('gone', elementId: 'e3', pageId: 'page-b'),
          ElementAddOp(
            opId: 'back',
            elementPublicId: 'e3',
            pagePublicId: 'page-b',
            payload: agentPayload('e3', const {}),
            sortIndex: 0,
            expectedElementRevision: 2,
          ),
          movePatch('moved', elementId: 'e3', pageId: 'page-b', expected: 3),
        ],
      );
      expect((await pageIn(store, 'page-b')).elements, isEmpty);
      final edit = await store.commitAs(
        testAccount,
        strategyId,
        movePatch('later', elementId: 'e3', pageId: 'page-b', expected: 3),
        seen: await seenIn(store),
      );
      expect(edit, isA<Refused<Object?, Object?>>());
      final server = Server()..rows = trashed;
      final first = await answer(store, (op) => server.apply(clientId, op));
      expect(first.ops.map((op) => op.opId), ['restore']);
      await listed(store, server.rows);
      final sent = <String>[];
      for (var round = 0; round < 6; round++) {
        if ((await syncOf(store)).queue.entries.isEmpty) break;
        final batch = await answer(store, (op) => server.apply(clientId, op));
        sent.addAll(batch.ops.map((op) => op.opId));
        await listed(store, server.rows);
      }
      expect(sent, ['gone', 'back', 'moved']);
      expect([for (final id in sent) server.landed(id)], everyElement(isTrue));
      expect((await syncOf(store)).queue.entries, isEmpty);
    });

    test('142: my move of an item to another page is queued; once the page '
        'is unread, the item is not drawn on either page and the move goes '
        'out as made', () async {
      final store = await restoredUnreadWithMyWork(
        (revision) => [
          ElementPatchOp(
            opId: 'across',
            elementPublicId: 'e3',
            expectedElementRevision: 1,
            payload: agentPayload('e3', const {
              'position': {'dx': 9, 'dy': 0},
            }),
            pagePublicId: 'page-a',
            sortIndex: 0,
          ),
        ],
      );
      expect((await pageIn(store, 'page-b')).elements, isEmpty);
      final server = Server()..rows = trashed;
      final first = await answer(store, (op) => server.apply(clientId, op));
      expect(first.ops.map((op) => op.opId), ['restore']);
      await listed(store, server.rows);
      final then = await answer(store, (op) => server.apply(clientId, op));
      expect(then.ops.map((op) => op.opId), ['across']);
      expect(server.landed('across'), isTrue);
    });
  });

  group('my restore landing, against the page list and the page result in '
      'either order', () {
    for (final listFirst in [true, false]) {
      test('${listFirst ? 'the list' : 'the page'} first: the tab stays, the '
          'content arrives with the page result, and nothing is left '
          'waiting', () async {
        final store = await storeOver(trashed);
        await commit(store, restoreOf('page-b'));
        await answer(store, (op) => applied(op, before + 1));
        Future<void> list() async =>
            recordAll(store, [await arrivalIn(store, headerReadOf(restored))]);
        Future<void> page() async => recordAll(store, [
          await arrivalIn(store, pageReadOf(restored, 'page-b')),
        ]);
        if (listFirst) {
          await list();
          expect(await livePages(store), ['page-a', 'page-b']);
          await page();
        } else {
          await page();
          await list();
          expect(await livePages(store), ['page-a', 'page-b']);
          expect(
            (await pageIn(store, 'page-b')).content,
            isA<ContentNotRead>(),
          );
          await page();
        }
        expect(await livePages(store), ['page-a', 'page-b']);
        final filled = await pageIn(store, 'page-b');
        expect(filled.content, isA<ContentShown>());
        expect(filled.elements.map((row) => row.publicId), ['e3']);
        final cloud = await syncOf(store);
        expect(cloud.queue.entries, isEmpty);
        expect(cloud.queue.landed, isEmpty);
      });
    }
  });

  group('the stored queue holding a restore', () {
    test('a queued restore loads as an entry and is sent once the store '
        'opens again', () async {
      final storage = MemoryStorage();
      var store = await openCloudStore(MemoryEngine(storage));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      await commit(store, restoreOf('page-b'));
      await store.close();
      store = await openCloudStore(MemoryEngine(storage));
      await recordAll(store, [const AppRestarted(build: build), reconnected()]);
      expect((await syncOf(store)).queue.entries.map((entry) => entry.id), [
        'restore',
      ]);
      expect(await livePages(store), ['page-a', 'page-b']);
      expect((await answer(store, (op) => applied(op, before + 1))).ops, [
        restoreOf('page-b'),
      ]);
    });
  });

  group('RestoreNotTaken, only for a page the side list does not offer and '
      'for a local strategy; nothing is queued', () {
    test(
      'a batch that holds a restore of such a page is refused whole',
      () async {
        final store = await storeOver(trashed);
        expect(
          await store.commitAllAs(testAccount, strategyId, [
            elementAdd('add', elementId: 'e9'),
            restoreOf('page-z'),
          ], seen: await seenIn(store)),
          isA<Refused<Object?, Object?>>().having(
            (refused) => refused.reason,
            'reason',
            const RestoreNotTaken('page-z'),
          ),
        );
        expect((await syncOf(store)).queue.entries, isEmpty);
      },
    );

    test('a local strategy', () async {
      final storage = MemoryStorage(await seededClean());
      final store = await openStore(MemoryEngine(storage));
      savedValue(await store.commit(strategyId, pageDelete('drop', 'page-b')));
      final before = editable(storage.contents);
      expect(
        await store.commit(strategyId, restoreOf('page-b')),
        isA<Refused<Object?, Object?>>().having(
          (refused) => refused.reason,
          'reason',
          const RestoreNotTaken('page-b'),
        ),
      );
      expect(sameContents(storage.contents, before), isTrue);
    });
  });

  test('item 15: a page deleted and brought back while my delete is in '
      'flight, then an item on it changed: the saved tally is what counting '
      'the page whole gives', () async {
    final checked = shownTakesChecked;
    shownTakesChecked = false;
    addTearDown(() => shownTakesChecked = checked);
    final sova = element('e3', pageId: 'page-b', fields: {'type': 'sova'});
    final store = await storeOver(initialRows().withRows([sova]));
    await commit(store, pageDelete('drop', 'page-b'));
    await claimAll(store);
    await commit(store, restoreOf('page-b'));
    await commit(
      store,
      ElementPatchOp(
        opId: 'omen',
        elementPublicId: 'e3',
        expectedElementRevision: 1,
        payload: agentPayload('e3', {'type': 'omen'}),
        sortIndex: 0,
      ),
    );
    final summary = listOf(
      store,
    ).strategies.firstWhere((summary) => summary.publicId == strategyId);
    expect(
      summary.tallies['page-b']?.toJson(),
      PageTally.count(
        elements: [
          element('e3', pageId: 'page-b', fields: {'type': 'omen'}),
        ],
        lineupGroups: const <LineupGroupRow>[],
      ).toJson(),
    );
  });

  group('the trash register: two replies in either order end the same', () {
    final entryA = (headerReadOf(trashed).trash as TrashKnown).pages.single;
    final entryB =
        (headerReadOf(
                  withOp(
                    withOp(
                      trashed,
                      pageAdd('add-c', 'page-c', expected: before),
                    ),
                    pageDelete('drop-c', 'page-c', expected: before + 1),
                  ),
                ).trash
                as TrashKnown)
            .pages
            .firstWhere((page) => page.publicId == 'page-c');
    final kinds = <String, TrashListed>{
      'asked, [A]': TrashKnown([entryA]),
      'asked, [B]': TrashKnown([entryB]),
      'asked, empty': TrashKnown(const []),
      'did not ask': const TrashNotKnown(),
      'unreadable': const TrashUnreadable('a bad entry'),
    };
    HeaderRead listCarrying(TrashListed trash) => HeaderRead(
      strategy: trashed.strategy,
      pages: headerReadOf(trashed).pages,
      settings: headerReadOf(trashed).settings,
      trash: trash,
    );

    Future<(TrashListed, bool)> deliver(
      List<(TrashListed, ResultPoint)> replies,
    ) async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed, asked: false)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      var reported = false;
      for (final (trash, point) in replies) {
        final recorded = await recordAll(store, [
          BaseArrived(
            listCarrying(trash),
            session: (await syncOf(store)).queue.session.number,
            point: point,
          ),
        ]);
        reported =
            reported ||
            effectsOf(recorded).contains(const ReportSameOrderDiffers(null));
      }
      return ((await syncOf(store)).queue.shown.trashListed, reported);
    }

    TrashListed expectedAfter(List<(TrashListed, int)> delivered) {
      TrashListed ended = const TrashNotKnown();
      int? at;
      for (final (trash, rank) in delivered) {
        if (trash is TrashNotKnown) continue;
        if (at == null || rank > at) {
          ended = trash;
          at = rank;
        }
      }
      return ended;
    }

    for (final MapEntry(key: firstName, value: first) in kinds.entries) {
      for (final MapEntry(key: secondName, value: second) in kinds.entries) {
        for (final stamps in ['older', 'equal', 'newer']) {
          final conflict =
              stamps == 'equal' &&
              first is! TrashNotKnown &&
              second is! TrashNotKnown &&
              first != second;
          final firstRank = stamps == 'older' ? 1 : 0;
          final secondRank = stamps == 'newer' ? 1 : 0;
          test(
            '$firstName then $secondName at an $stamps stamp: '
            '${conflict ? 'reported in both orders, each keeping the first delivered' : 'each order ends as the rule says, with nothing reported'}',
            () async {
              final low = tick();
              final high = stamps == 'equal' ? low : tick();
              final firstAt = firstRank == 1 ? high : low;
              final secondAt = secondRank == 1 ? high : low;
              final (forward, forwardReported) = await deliver([
                (first, firstAt),
                (second, secondAt),
              ]);
              final (backward, backwardReported) = await deliver([
                (second, secondAt),
                (first, firstAt),
              ]);
              expect(
                forward,
                expectedAfter([(first, firstRank), (second, secondRank)]),
              );
              expect(
                backward,
                expectedAfter([(second, secondRank), (first, firstRank)]),
              );
              expect(forwardReported, conflict);
              expect(backwardReported, conflict);
            },
          );
        }
      }
    }

    test('[A] at 1, a reply that did not ask at 2, then [B] at 2 ends [B] '
        'with nothing reported, as [B] at 2 first does', () async {
      final one = tick();
      final two = tick();
      final (ended, reported) = await deliver([
        (TrashKnown([entryA]), one),
        (const TrashNotKnown(), two),
        (TrashKnown([entryB]), two),
      ]);
      expect(ended, TrashKnown([entryB]));
      expect(reported, isFalse);
    });
  });

  group('across a strategy being replaced, two replies of the new life, the '
      'older carrying its trash and the newer not asking', () {
    final firstLife = headerReadOf(trashed, deletedAt: listedDeletedAt);
    final newLife = replaced(trashed);
    final olderOfNewLife = headerReadOf(
      newLife,
      deletedAt: listedDeletedAt.add(const Duration(hours: 1)),
    );
    final newerOfNewLife = headerReadOf(newLife, asked: false);
    final newLifeTrash = olderOfNewLife.trash;

    TrashListed afterBoth({required bool newerFirst}) {
      final client = Client();
      client.arrive(firstLife);
      expect(client.queue.shown.trashListed, firstLife.trash);
      final older = tick();
      final newer = tick();
      final replies = [(olderOfNewLife, older), (newerOfNewLife, newer)];
      for (final (reply, point) in newerFirst ? replies.reversed : replies) {
        client.step(
          BaseArrived(
            reply,
            session: client.queue.session.number,
            point: point,
          ),
        );
      }
      expect(client.queue.shown.strategy?.life, createdAtOf(newLife.strategy));
      return client.queue.shown.trashListed;
    }

    test('the older first: the new life\'s trash is taken, and the newer '
        'reply that did not ask leaves it', () {
      expect(newLifeTrash, isNot(firstLife.trash));
      expect(afterBoth(newerFirst: false), newLifeTrash);
    });

    test('known behaviour, not the fixed case: the newer first adopts the new '
        'life with the trash not known, and the older reply\'s trash is not '
        'taken, so the trash stays not known until a read that asks for it; '
        'in neither order is anything from the first life kept', () {
      final ended = afterBoth(newerFirst: true);
      expect(ended, isNot(firstLife.trash));
      expect(ended, const TrashNotKnown());
    });
  });

  group('without a backward hold: an unsent edit on page A, A deleted by a '
      'teammate, and the player bringing A back', () {
    final threePages = initialRows().withRows([
      page('page-c', sortIndex: 2),
      settings('page-c'),
    ]);

    ElementPatchOp moveOnA(String opId) => movePatch(
      opId,
      elementId: 'e1',
      x: 25,
      merge: FieldMerge(fields: ['position']),
    );

    ElementPatchOp moveToB(String opId) => ElementPatchOp(
      opId: opId,
      elementPublicId: 'e1',
      expectedElementRevision: 1,
      pagePublicId: 'page-b',
      sortIndex: 0,
      payload: (initialRows().element('e1')! as LiveElement).payload,
    );

    String faces(CloudStrategy cloud) => [
      for (final entry in cloud.queue.entries)
        '${entry.id}: ${cloud.views[entry.id]?.state}'
            '${cloud.views[entry.id]?.holds.isEmpty ?? true ? '' : ' ${cloud.views[entry.id]?.holds}'}',
      'tally ${cloud.tally.toJson()}',
    ].join('; ');

    void everyEntryAccountedFor(CloudStrategy cloud) {
      final counted =
          cloud.tally.waiting.values.fold(0, (a, b) => a + b) +
          cloud.tally.attention.values.fold(0, (a, b) => a + b);
      expect(
        counted,
        cloud.queue.entries.length,
        reason: 'every entry is asking or counted: ${faces(cloud)}',
      );
    }

    Future<List<String>> sendRound(LibraryStore store, Server server) async {
      final sent = await claimAll(store);
      final answers = [
        for (final op in sent.ops) (op, server.apply(clientId, op)),
      ];
      await recordAll(store, [
        for (final (_, answer) in answers)
          OpAnswered(sent.attempt, answer, point: tick()),
      ]);
      await recordAll(store, [await arrivalIn(store, server.listed())]);
      for (final page in livePagesOf(server.rows)) {
        await recordAll(store, [
          await arrivalIn(store, pageReadOf(server.rows, page)),
        ]);
      }
      return [
        for (final (op, answer) in answers) '${op.opId} ${answer.runtimeType}',
      ];
    }

    Future<List<String>> idsIn(LibraryStore store) async => [
      for (final entry in (await syncOf(store)).queue.entries) entry.id,
    ];

    for (final restoreFirst in [true, false]) {
      test('only page A: with the restore queued '
          '${restoreFirst ? 'before' : 'after'} the edit\'s refusal comes '
          'back, the edit is asked about once, and kept it lands because A '
          'is back', () async {
        final store = await openCloudStore(MemoryEngine(MemoryStorage()));
        await addCloud(store, threePages);
        final server = Server()
          ..rows = withOp(threePages, pageDelete('their-drop', 'page-a'));
        await commit(store, moveOnA('edit'));
        await recordAll(store, [await arrivalIn(store, server.listed())]);
        everyEntryAccountedFor(await syncOf(store));
        if (restoreFirst) {
          await commit(store, restoreOf('page-a'));
          everyEntryAccountedFor(await syncOf(store));
          expect(await sendRound(store, server), [
            'edit FailedAnswer',
            'restore AppliedAnswer',
          ]);
        } else {
          expect(await sendRound(store, server), ['edit FailedAnswer']);
          everyEntryAccountedFor(await syncOf(store));
          await commit(store, restoreOf('page-a'));
          everyEntryAccountedFor(await syncOf(store));
          expect(await sendRound(store, server), ['restore AppliedAnswer']);
        }
        expect(await idsIn(store), ['edit']);
        expect(
          (await viewOf(store, 'edit')).state,
          const NeedsUser(RefusedAsPageDeleted()),
        );
        everyEntryAccountedFor(await syncOf(store));
        await keepMine(store, 'edit', 'kept');
        expect(await sendRound(store, server), ['kept AppliedAnswer']);
        expect(await idsIn(store), isEmpty);
      });

      test('with page B deleted in between, which the move also works on: '
          'with the restore queued ${restoreFirst ? 'before' : 'after'} the '
          'refusal, B\'s delete waits on the asking move, the restore waits on '
          'B\'s delete, every entry is asking or counted, and a kept move is '
          'refused again, so the way out is to let it go; then B\'s delete '
          'asks "page changed" about the player\'s own let-go move (the '
          'held-delete question to be fixed on its own), and B\'s delete, sent, is '
          'refused because the teammate\'s delete moved the strategy on; kept, '
          'it goes, then A comes back', () async {
        final store = await openCloudStore(MemoryEngine(MemoryStorage()));
        await addCloud(store, threePages);
        final server = Server()
          ..rows = withOp(threePages, pageDelete('their-drop', 'page-a'));
        await commit(store, moveToB('move'));
        await commit(
          store,
          pageDelete('drop-b', 'page-b', expected: await revisionOf(store)),
        );
        await recordAll(store, [await arrivalIn(store, server.listed())]);
        if (restoreFirst) await commit(store, restoreOf('page-a'));
        everyEntryAccountedFor(await syncOf(store));
        expect(await sendRound(store, server), ['move FailedAnswer']);
        if (!restoreFirst) await commit(store, restoreOf('page-a'));
        expect(await idsIn(store), ['move', 'drop-b', 'restore']);
        expect(
          (await viewOf(store, 'move')).state,
          const NeedsUser(RefusedAsPageDeleted()),
        );
        expect(
          (await viewOf(store, 'drop-b')).holds,
          contains(const BehindEntry('move', Dependency.pageWork)),
        );
        expect(
          (await viewOf(store, 'restore')).holds,
          contains(const BehindEntry('drop-b', Dependency.strategyChange)),
        );
        expect((await syncOf(store)).tally.attention, {
          Attention.refusedAsPageDeleted: 1,
          Attention.waitingOnRefused: 1,
        });
        everyEntryAccountedFor(await syncOf(store));
        await keepMine(store, 'move', 'kept');
        expect(await sendRound(store, server), ['kept FailedAnswer']);
        expect(
          (await viewOf(store, 'kept')).state,
          const NeedsUser(RefusedAsPageDeleted()),
        );
        everyEntryAccountedFor(await syncOf(store));
        await recordAll(store, [const UserDiscarded('kept')]);
        expect(
          (await viewOf(store, 'drop-b')).state,
          isA<NeedsUser>().having(
            (state) => state.reason,
            'reason',
            isA<DeleteHeld>(),
          ),
        );
        everyEntryAccountedFor(await syncOf(store));
        await recordAll(store, [const UserDeletedAnyway('drop-b')]);
        expect(await sendRound(store, server), ['drop-b RejectedAnswer']);
        expect(
          (await viewOf(store, 'drop-b')).state,
          isA<NeedsUser>().having(
            (state) => state.reason,
            'reason',
            isA<RefusedByServer>(),
          ),
        );
        everyEntryAccountedFor(await syncOf(store));
        await recordAll(store, [
          UserKeptMine(
            'drop-b',
            pageDelete(
              'drop-b-again',
              'page-b',
              expected: server.rows.strategy.revision,
            ),
            authored: const AuthoredNoRow(),
          ),
        ]);
        expect(await sendRound(store, server), ['drop-b-again AppliedAnswer']);
        expect(await sendRound(store, server), ['restore AppliedAnswer']);
        expect(await idsIn(store), isEmpty);
        expect(
          (server.rows.element('e1')! as LiveElement).pagePublicId,
          'page-a',
        );
        expect(server.rows.page('page-a'), isA<LivePage>());
      });
    }
  });
}
