import 'package:icarus_library/icarus_library.dart';
import 'dart:convert';

import 'package:icarus_library/src/cloud/codec.dart'
    show
        restoreNotTakenProblem,
        ShownPiece,
        ShownRead,
        decodeEntry,
        entryToJson,
        landedToJson,
        shownFromGroups,
        shownToGroups;
import 'package:icarus_library/src/store/layout.dart' show LandedName;
import 'package:test/test.dart';

import 'cloud_page_deleted_refusal_test.dart' show refusedOnB;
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

ReadablePageRow inAnotherStrategy(TrashedPage page) => switch (PageRow.decode({
  ...listedInTheTrash(page).toJson(),
  'strategyPublicId': 'another',
  'createdAt': createdAtOf(page) ?? fixtureLife,
})) {
  Read(:final value) => value,
  final other => throw StateError('$other'),
};

Future<List<ConfirmedTrashedPage>> offered(
  LibraryStore store,
  DateTime now,
) async => trashOffered(
  (await syncOf(store)).queue.shown,
  (await read(store)).pages,
  now,
);

Matcher refusedAsNotTaken(String page) => isA<Refused<Object?, Object?>>()
    .having((result) => result.reason, 'reason', RestoreNotTaken(page));

Future<void> expectNothingStored(
  MemoryStorage storage,
  Future<Object?> Function() attempt,
  Matcher result,
) async {
  final before = editable(storage.contents);
  expect(await attempt(), result);
  expect(sameContents(storage.contents, before), isTrue);
}

void main() {
  group('a restore is drawn whole, as the server applies it', () {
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
  });

  group('the store takes no page restore yet (#931): every way in is '
      'refused at commit as RestoreNotTaken, with nothing stored, queued or '
      'drawn', () {
    Future<(LibraryStore, MemoryStorage)> heldDelete() async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      await addCloud(store, initialRows());
      await commit(store, pageDelete('drop', 'page-b'));
      return (store, storage);
    }

    Future<Object?> restoreIn(LibraryStore store, String page) async =>
        store.commitAs(
          testAccount,
          strategyId,
          restoreOf(page),
          seen: await seenIn(store),
        );

    test('the undo of my own page delete while the store still holds the '
        'page, the delete unsent', () async {
      final (store, storage) = await heldDelete();
      final content = await read(store);
      expect(
        buildUndo(
          StrategyRowSet(
            strategy: content.strategy as ReadableStrategy,
            pages: content.pages,
            settings: content.settings.values,
            elements: const [],
            lineupGroups: const [],
          ),
          const RestoreTrashedPage('page-b'),
          opId: 'undo',
          defaultSettings: defaultSettings,
        ),
        isA<RestoreFromTrash>(),
      );
      await expectNothingStored(
        storage,
        () => restoreIn(store, 'page-b'),
        refusedAsNotTaken('page-b'),
      );
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['drop'],
      );
      expect(await livePages(store), ['page-a']);
    });

    test('the undo once my delete has landed and the page list shows the '
        'page in the trash, the common online order', () async {
      final (store, storage) = await heldDelete();
      await answer(store, (op) => applied(op, before));
      await listed(store, trashed);
      await expectNothingStored(
        storage,
        () => restoreIn(store, 'page-b'),
        refusedAsNotTaken('page-b'),
      );
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect(await livePages(store), ['page-a']);
    });

    test('a restore of a page the side list offers', () async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      savedValue(
        await store.addCloudStrategy(
          testAccount,
          stamped(headerReadOf(trashed)),
          stampedPages([pageReadOf(trashed, 'page-a') as PageRead]),
        ),
      );
      expect(
        (await offered(store, fixedClock())).map((page) => page.publicId),
        ['page-b'],
      );
      await expectNothingStored(
        storage,
        () => restoreIn(store, 'page-b'),
        refusedAsNotTaken('page-b'),
      );
      expect(await livePages(store), ['page-a']);
    });

    test(
      'a restore in one batch with other edits refuses the whole batch',
      () async {
        final (store, storage) = await heldDelete();
        await expectNothingStored(
          storage,
          () async => store.commitAllAs(testAccount, strategyId, [
            elementAdd('add', elementId: 'e9'),
            restoreOf('page-b'),
          ], seen: await seenIn(store)),
          refusedAsNotTaken('page-b'),
        );
        expect(
          [for (final entry in (await syncOf(store)).queue.entries) entry.id],
          ['drop'],
        );
      },
    );

    test('a restore of a live page, or of a page the store has never held, '
        'is refused the same way', () async {
      final (store, storage) = await heldDelete();
      for (final page in ['page-a', 'page-z']) {
        await expectNothingStored(
          storage,
          () => restoreIn(store, page),
          refusedAsNotTaken(page),
        );
      }
    });

    test('a restore made on a strategy life the store no longer shows is '
        'refused at commit', () async {
      final (store, storage) = await heldDelete();
      final seen = await seenIn(store);
      await readServer(store, replaced(initialRows()));
      await expectNothingStored(
        storage,
        () => store.commitAs(
          testAccount,
          strategyId,
          restoreOf('page-b'),
          seen: seen,
        ),
        refusedAsNotTaken('page-b'),
      );
    });

    test('a restore cannot be made into an edit, so no recorded event '
        'carries one; an ordinary edit of another life handed to record is '
        'set aside, as on main', () async {
      expect(
        () => editOfAnotherLife(restoreOf('page-b')),
        throwsA(isA<StateError>()),
      );
      expect(
        () => editOf(restoreOf('page-b'), authored: const AuthoredNoRow()),
        throwsA(isA<StateError>()),
      );
      final (store, _) = await heldDelete();
      final seen = await seenIn(store);
      await readServer(store, replaced(initialRows()));
      final recorded = await recordAll(store, [
        EditOfAnotherLife(
          editOfAnotherLife(elementAdd('add', elementId: 'e9')),
          madeOn: seen.strategyLife,
        ),
      ]);
      expect(effectsOf(recorded), contains(const StrategySetAside(1)));
    });

    test('keep mine on a change refused as its page deleted cannot put a '
        'restore in its place', () async {
      final store = await refusedOnB();
      final recorded = await store.record(testAccount, strategyId, [
        UserKeptMine(
          'mine',
          restoreOf('page-b'),
          authored: const AuthoredNoRow(),
        ),
      ]);
      expect(
        recorded,
        isA<Saved<Recorded, CommitRefusal>>()
            .having((saved) => saved.value.outcomes, 'outcomes', [
              isA<ReportNotApplicable>().having(
                (outcome) => outcome.why,
                'why',
                isA<OtherEntity>(),
              ),
            ]),
      );
      expect(
        [for (final entry in (await syncOf(store)).queue.entries) entry.id],
        ['mine'],
      );
    });

    test('a local strategy', () async {
      final storage = MemoryStorage(await seededClean());
      final store = await openStore(MemoryEngine(storage));
      savedValue(
        await store.commit(
          strategyId,
          pageDelete('drop', 'page-b', expected: 1),
        ),
      );
      await expectNothingStored(
        storage,
        () => store.commit(strategyId, restoreOf('page-b')),
        refusedAsNotTaken('page-b'),
      );
    });
  });

  group('a stored queue row holding a page restore, which no build that '
      'reaches a player writes: the strategy\'s queue is held, as for any '
      'stored row this build cannot take', () {
    const restoreJson = {
      'opId': 'restore',
      'type': 'page.restore',
      'pagePublicId': 'page-b',
    };

    Future<Contents> storedAfter(
      Future<void> Function(LibraryStore store) work,
    ) async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      await addCloud(store, initialRows());
      await work(store);
      await store.close();
      return editable(storage.contents);
    }

    String keyWith(Contents contents, String prefix) =>
        contents[strategyArea(strategyId)]!.keys.firstWhere(
          (key) => key.startsWith(prefix),
        );

    Map<String, Object?> jsonAt(Contents contents, String key) =>
        jsonDecode(contents[strategyArea(strategyId)]![key]!)
            as Map<String, Object?>;

    void put(Contents contents, String key, Map<String, Object?> json) =>
        contents[strategyArea(strategyId)]![key] = jsonEncode(json);

    Future<void> expectHeld(Contents contents, String key) async {
      final disk = MemoryStorage(editable(contents));
      final store = await openCloudStore(MemoryEngine(disk));
      final read = strategyOf(await store.readStrategy(strategyId));
      expect(
        read.sync,
        isA<CloudHeld>().having(
          (held) => {for (final row in held.rows) row.ref.name: row.problem},
          'rows',
          {key: contains(restoreNotTakenProblem)},
        ),
      );
      expect(
        [
          for (final page in read.pages)
            if (page is LivePage) page.publicId,
        ],
        ['page-a', 'page-b'],
      );
      expect(
        await store.record(testAccount, strategyId, [
          BatchClaimed(clientId: clientId, opIds: const [], at: fixedClock()),
        ]),
        isA<Refused<Object?, Object?>>().having(
          (refused) => refused.reason,
          'reason',
          isA<QueueHeld>(),
        ),
      );
      expect(
        await store.commitAs(
          testAccount,
          strategyId,
          movePatch('after', x: 70),
          seen: read,
        ),
        isA<Refused<Object?, Object?>>().having(
          (refused) => refused.reason,
          'reason',
          isA<QueueHeld>(),
        ),
      );
      expect(sameContents(disk.contents, contents), isTrue);
      await store.close();
    }

    test(
      'pending, beside an ordinary entry left byte for byte as it was',
      () async {
        final contents = await storedAfter(
          (store) => commit(store, movePatch('mine', x: 40)),
        );
        final mine = keyWith(contents, 'pending/');
        final restore = 'pending/${'7'.padLeft(16, '0')}';
        put(contents, restore, {...jsonAt(contents, mine), 'op': restoreJson});
        await expectHeld(contents, restore);
      },
    );

    test('claimed, in the attempt that sent it', () async {
      final contents = await storedAfter((store) async {
        await commit(store, movePatch('mine', x: 40));
        await claimAll(store);
      });
      final attempt = keyWith(contents, 'attempt/');
      put(contents, attempt, {
        ...jsonAt(contents, attempt),
        'ops': [restoreJson],
      });
      await expectHeld(contents, attempt);
    });

    test('landed, waiting for a result that shows it', () async {
      final contents = await storedAfter((store) async {});
      final landed = const LandedName(1, 0).name;
      put(contents, landed, {
        ...landedToJson(
          LandedWork(
            attempt: 1,
            position: 0,
            op: movePatch('mine', x: 40),
            revision: 2,
            shape: LandedShape.whole,
            own: true,
            firstSentAt: fixedClock(),
            answeredAt: LandedWork.answeredBeforeAnyResult,
          ),
        ),
        'op': restoreJson,
      });
      await expectHeld(contents, landed);
    });

    test('set aside after the strategy was replaced: the set-aside record '
        'cannot be read, so it never comes back as work', () async {
      final contents = await storedAfter((store) async {
        await commit(store, movePatch('mine', x: 40));
        await readServer(store, replaced(initialRows()));
      });
      final facts = jsonAt(contents, 'cloud');
      final setAside = facts['setAside']! as List<Object?>;
      final generation = setAside.single! as Map<String, Object?>;
      final entries = generation['entries']! as List<Object?>;
      final stored = entries.single! as Map<String, Object?>;
      final entry = stored['entry']! as Map<String, Object?>;
      put(contents, 'cloud', {
        ...facts,
        'setAside': [
          {
            ...generation,
            'entries': [
              {
                ...stored,
                'entry': {...entry, 'op': restoreJson},
              },
            ],
          },
        ],
      });
      final disk = MemoryStorage(editable(contents));
      final store = await openCloudStore(MemoryEngine(disk));
      final read = strategyOf(await store.readStrategy(strategyId));
      expect(
        read.sync,
        isA<CloudHeld>().having(
          (held) => [for (final row in held.rows) row.ref.name],
          'rows',
          ['cloud'],
        ),
      );
      expect(sameContents(disk.contents, contents), isTrue);
      await store.close();
    });
  });

  group('the stored queue', () {
    PendingOp entryOf(QueueEntry entry) => switch (entry) {
      final PendingOp pending => pending,
      final other => fail('$other'),
    };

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

  group('the server still judges', () {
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
}
