import 'package:icarus_library/icarus_library.dart';
import 'dart:convert';

import 'package:icarus_library/src/cloud/codec.dart'
    show ShownRead, decodeEntry, entryToJson, shownFromGroups, shownToGroups;
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final strategyLife = strategyCreatedAt.millisecondsSinceEpoch;

final trashed = withOp(initialRows(), pageDelete('drop', 'page-b'));

final restored = withOp(trashed, restoreOf('page-b', opId: 'theirs'));

final before = trashed.strategy.revision;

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
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
      final waiting = await pageIn(store, 'page-b');
      expect(waiting.content, isA<ContentNotRead>());
      expect(waiting.elements, isEmpty);
    });

    test('a restored auto-named page takes the name of the place it lands '
        'in, as the server names it', () {
      final rows = strategyRows(
        pages: [
          page('a', sortIndex: 0, isAutoNamed: true),
          page('b', sortIndex: 1, isAutoNamed: true),
          page('c', sortIndex: 2, isAutoNamed: true),
        ],
      );
      final gone = withOp(
        withOp(rows, pageDelete('drop-c', 'c')),
        pageDelete('drop-a', 'a', expected: 2),
      );
      final back = withOp(gone, restoreOf('c'));
      expect([
        for (final page in back.pages)
          if (page case LivePage(
            :final publicId,
            :final name,
            :final sortIndex,
          ))
            (publicId, name, sortIndex),
      ], unorderedEquals([('b', 'Page 1', 0), ('c', 'Page 2', 1)]));
      expect(
        (back.page('c')! as LivePage).revision,
        (gone.page('c')! as TrashedPage).revision + 1,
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

    test('lands whole as one batch by the server\'s rules', () {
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
        final row = (await syncOf(store)).queue.shown.trashListed.single;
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
      expect(await livePages(store), ['page-a', 'page-b']);
      await recordAll(store, [const UserDiscarded('restore')]);
      final cloud = await syncOf(store);
      expect(cloud.queue.entries, isEmpty);
      expect(cloud.queue.landed, isEmpty);
      expect(resultsNeeded(cloud.queue, now), isEmpty);
      expect(await livePages(store), ['page-a']);
      expect(await revisionOf(store), before);
      await listed(store, withoutPage(trashed, 'page-b'));
      expect(
        [for (final page in (await read(store)).pages) page.publicId],
        ['page-a'],
      );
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
    List<String> trashIn(CloudStrategy cloud) => [
      for (final page in cloud.queue.shown.trashListed) page.publicId,
    ];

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
      final kept = (await syncOf(store)).queue.shown.trashListed;
      expect(kept.map((page) => page.publicId), ['page-b']);
      await store.close();
      final reopened = await openCloudStore(MemoryEngine(storage));
      expect((await syncOf(reopened)).queue.shown.trashListed, kept);
      expect(
        (await offered(reopened, fixedClock())).map((page) => page.publicId),
        ['page-b'],
      );
    });

    test('a store written before the trash was kept reads it as empty and '
        'everything else as it was', () async {
      final store = await storeOver(trashed);
      final shown = (await syncOf(store)).queue.shown;
      final groups = shownToGroups(shown);
      final header = groups.entries.singleWhere(
        (group) => group.value.containsKey('trash'),
      );
      final older = {
        for (final MapEntry(:key, :value) in groups.entries)
          key: jsonEncode(
            key == header.key ? ({...value}..remove('trash')) : value,
          ),
      };
      final read = switch (shownFromGroups(older)) {
        ShownRead(:final shown) => shown,
        final other => fail('$other'),
      };
      expect(read.trashListed, isEmpty);
      expect(read.pages, shown.pages);
      expect(read.rows, shown.rows);
      expect(read.highest, shown.highest);
    });

    test('a newer page list replaces it whole', () async {
      final store = await storeOver(trashed);
      expect(trashIn(await syncOf(store)), ['page-b']);
      final otherTrashed = withOp(
        restored,
        pageDelete('drop-a', 'page-a', expected: before + 1),
      );
      await listed(store, otherTrashed);
      expect(trashIn(await syncOf(store)), ['page-a']);
      await listed(store, restored);
      expect(trashIn(await syncOf(store)), isEmpty);
    });

    test('an older page list leaves it as it was', () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      final older = tick();
      await recordAll(store, [await arrivalIn(store, headerReadOf(trashed))]);
      final session = (await syncOf(store)).queue.session.number;
      await recordAll(store, [
        BaseArrived(
          headerReadOf(initialRows()),
          session: session,
          point: older,
        ),
      ]);
      expect(trashIn(await syncOf(store)), ['page-b']);
    });

    test('no other answer touches it: a page result, a page gone, and an '
        'answered edit', () async {
      final store = await storeOver(trashed);
      final kept = (await syncOf(store)).queue.shown.trashListed;
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(trashed, 'page-a')),
      ]);
      await recordAll(store, [
        await arrivalIn(store, const PageGone('page-b')),
      ]);
      await commit(store, renamed(trashed));
      await answer(store, (op) => applied(op, before + 1));
      expect((await syncOf(store)).queue.shown.trashListed, kept);
    });
  });

  group('undo of my own page delete', () {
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

    test('draws the page back at once from the row my delete left, before '
        'any answer or list', () async {
      final store = await storeOver(initialRows());
      final done = await commit(store, pageDelete('drop', 'page-b'));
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
    });

    test('once a page list without the page drops my delete\'s row, it '
        'draws from the trash the list carries', () async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      expect((await syncOf(store)).queue.landed, isEmpty);
      await commit(store, restoreOf('page-b'));
      expect(await livePages(store), ['page-a', 'page-b']);
    });

    test('once a page list holds the page neither live nor in the trash, '
        'the restore is refused at commit and nothing is queued', () async {
      final store = await storeOver(initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      await answer(store, (op) => applied(op, before));
      await listed(store, withoutPage(trashed, 'page-b'));
      final refused = await store.commitAs(
        testAccount,
        strategyId,
        restoreOf('page-b'),
        seen: await seenIn(store),
      );
      expect(refused, isA<Refused<Object?, Object?>>());
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect(await livePages(store), ['page-a']);
    });
  });

  group('the server still judges', () {
    test('a page the trash still lists, though the server has purged it, is '
        'sent anyway and refused there', () async {
      final store = await storeOver(trashed);
      await commit(store, restoreOf('page-b'));
      final sent = await claimAll(store);
      final server = Server()..rows = withoutPage(trashed, 'page-b');
      expect(
        server.apply(clientId, sent.ops.single),
        isA<RejectedAnswer>().having(
          (answer) => answer.reason,
          'reason',
          RejectionReason.notFound,
        ),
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

    test(
      'a page in neither the list nor its trash is refused at commit',
      () async {
        final store = await storeOver(trashed);
        final refused = await store.commitAs(
          testAccount,
          strategyId,
          restoreOf('page-z'),
          seen: await seenIn(store),
        );
        expect(refused, isA<Refused<Object?, Object?>>());
        expect((await syncOf(store)).queue.entries, isEmpty);
      },
    );
  });

  group('a restored page before its page result', () {
    test('has no settings of its own: an edit of its settings and a copy of '
        'the page are refused at commit, so the defaults it draws are never '
        'saved as its own', () async {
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
      expect(settingsEdit, isA<Refused<Object?, Object?>>());
      final copy = await store.commitAs(
        testAccount,
        strategyId,
        pageAdd('copy', 'page-c', expected: before + 1, copyFrom: 'page-b'),
        seen: await seenIn(store),
      );
      expect(copy, isA<Refused<Object?, Object?>>());
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['restore'],
      );
      await answer(store, (op) => applied(op, before + 1));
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
}
