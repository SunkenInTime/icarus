import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/layout.dart';
import 'package:icarus_library/src/store/store.dart' show storeWork;
import 'package:test/test.dart';

import 'store_support.dart';
import 'support.dart';

const version = 113;

final class Clock {
  DateTime now = editedAt;

  DateTime call() => now;
}

Future<LibraryStore> openLocal(
  StorageEngine engine, {
  DateTime Function() clock = fixedClock,
  int? writesAt = version,
}) async => switch (await LibraryStore.open(
  engine,
  canRead: readsKnownKinds,
  clock: clock,
  writesAt: writesAt,
)) {
  StoreOpened(:final store) => store,
  StoreNotOpened(:final problem) => fail('store did not open: $problem'),
};

Future<MemoryStorage> seededAt(
  int? writtenAt, {
  StrategyRowSet? rows,
  DateTime Function() clock = fixedClock,
}) async {
  final storage = MemoryStorage();
  final store = await openLocal(MemoryEngine(storage), clock: clock);
  savedValue(
    await store.editLibrary([
      AddStrategy(rows ?? sampleStrategy(), writtenAt: writtenAt),
    ]),
  );
  await store.close();
  return storage;
}

Map<String, Object?> rowAt(MemoryStorage storage, String name) =>
    jsonDecode(storage.contents[sampleArea]![name]!) as Map<String, Object?>;

Map<String, String> rowsOnPage(MemoryStorage storage, String page) => {
  for (final MapEntry(:key, :value) in storage.contents[sampleArea]!.entries)
    if (key.contains(digestOf(page))) key: value,
};

Future<void> expectSummaryIsWhatTheRowsGive(MemoryStorage storage) async {
  final stored = storage.contents[libraryArea]![summaryName(strategyId)];
  final store = await openLocal(MemoryEngine(MemoryStorage(storage.contents)));
  expect(
    await store.rebuildSummary(strategyId),
    isA<NothingToSave<StrategySummary, CommitRefusal>>(),
    reason: 'the stored summary is $stored',
  );
  await store.close();
}

const deleteSova = ElementDeleteOp(
  opId: 'delete-sova',
  elementPublicId: 'sova',
  pagePublicId: 'page-a',
  expectedElementRevision: 1,
);

const deleteG1 = LineupGroupDeleteOp(
  opId: 'delete-g1',
  lineupPublicId: 'g1',
  pagePublicId: 'page-a',
  expectedLineupRevision: 1,
);

const deletePageB = PageDeleteOp(
  opId: 'delete-page-b',
  pagePublicId: 'page-b',
  expectedStrategyRevision: 1,
);

const restorePageB = PageRestoreOp(opId: 'restore-b', pagePublicId: 'page-b');

Matcher refusedWith(Matcher reason) => isA<Refused<Object?, Object?>>().having(
  (refused) => refused.reason,
  'reason',
  reason,
);

void main() {
  test('commitEach answers each op of a local strategy as written', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    final answers = savedValue(
      await store.commitEach(strategyId, [deleteSova, deleteG1]),
    );
    expect(answers.map((answer) => answer.opId), ['delete-sova', 'delete-g1']);
    expect(answers, everyElement(isA<ChangeWritten>()));
    expect(
      storage.contents[sampleArea]!.keys,
      isNot(contains(elementName('page-a', 'sova'))),
    );
    await store.close();
  });

  test('each op of a batch carries the summary a store given the ops one at '
      'a time has after that op, and the batch leaves the summary the rows '
      'give', () async {
    ElementAddOp add(String id, String type, String page, int at) =>
        ElementAddOp(
          opId: 'add-$id',
          elementPublicId: id,
          pagePublicId: page,
          payload: agentPayload(id, {'type': type}),
          sortIndex: at,
        );
    final ops = <StrategyOp>[
      add('viper', 'viper', 'page-a', 5),
      add('sage', 'sage', 'page-a', 6),
      add('raze', 'raze', 'page-b', 5),
      ElementPatchOp(
        opId: 'move-viper',
        elementPublicId: 'viper',
        expectedElementRevision: 1,
        pagePublicId: 'page-b',
        payload: agentPayload('viper', {'type': 'viper'}),
        sortIndex: 0,
      ),
      const ElementDeleteOp(
        opId: 'delete-sage',
        elementPublicId: 'sage',
        pagePublicId: 'page-a',
        expectedElementRevision: 1,
      ),
      deleteSova,
      deleteG1,
      add('sage', 'sage', 'page-b', 9),
    ];
    Future<List<String>> summariesOf(
      Future<void> Function(LibraryStore store) commit,
    ) async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      final seen = <String>[];
      final heard = store.changes.listen((change) {
        if (change case StrategyEdited(:final opId, :final summary)) {
          seen.add('$opId ${jsonEncode(summary.toJson())}');
        }
      });
      await commit(store);
      await pumpEventQueue();
      await heard.cancel();
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
      return seen;
    }

    final oneAtATime = await summariesOf((store) async {
      for (final op in ops) {
        savedValue(await store.commit(strategyId, op));
      }
    });
    final batched = await summariesOf(
      (store) async => savedValue(await store.commitEach(strategyId, ops)),
    );
    expect(oneAtATime, hasLength(ops.length));
    expect(batched, oneAtATime);
  });

  group('a delete on a local strategy removes the row', () {
    test('an element', () async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      final committed = savedValue(await store.commit(strategyId, deleteSova));

      expect(committed.change.removed, [const ElementKey('sova')]);
      expect(
        committed.change.writes.map((write) => write.after),
        everyElement(isA<ReadableStrategy>()),
      );
      expect(
        storage.contents[sampleArea]!.keys,
        isNot(contains(elementName('page-a', 'sova'))),
      );
      expect(
        pageOf(
          await store.readPage(strategyId, 'page-a'),
        ).elements.map((row) => row.publicId),
        unorderedEquals(['jett', 'line']),
      );
      expect(store.summaryOf(strategyId)!.itemCount, 4);
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('a lineup group', () async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      final committed = savedValue(await store.commit(strategyId, deleteG1));

      expect(committed.change.removed, [
        const LineupGroupKey(strategyId, 'g1'),
      ]);
      expect(
        storage.contents[sampleArea]!.keys,
        isNot(contains(lineupName('page-a', 'g1'))),
      );
      expect(
        pageOf(await store.readPage(strategyId, 'page-a')).lineupGroups,
        isEmpty,
      );
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('an element deleted and added again in one batch is stored as a new '
        'row; one added and deleted in one batch is not stored', () async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      savedValue(
        await store.commitAll(strategyId, [
          deleteSova,
          ElementAddOp(
            opId: 'add-sova',
            elementPublicId: 'sova',
            pagePublicId: 'page-b',
            payload: agent('sova', type: 'sova').payload,
            sortIndex: 3,
          ),
          ElementAddOp(
            opId: 'add-raze',
            elementPublicId: 'raze',
            pagePublicId: 'page-a',
            payload: agent('raze', type: 'raze').payload,
            sortIndex: 5,
          ),
          const ElementDeleteOp(
            opId: 'delete-raze',
            elementPublicId: 'raze',
            pagePublicId: 'page-a',
            expectedElementRevision: 1,
          ),
        ]),
      );

      final names = storage.contents[sampleArea]!.keys;
      expect(names, isNot(contains(elementName('page-a', 'sova'))));
      expect(names, isNot(contains(elementName('page-a', 'raze'))));
      expect(rowAt(storage, elementName('page-b', 'sova')), {
        'publicId': 'sova',
        'pagePublicId': 'page-b',
        'payload': agent('sova', type: 'sova').payload.toJson(),
        'sortIndex': 3,
        'revision': 1,
        'deleted': false,
      });
      expect(
        pageOf(
          await store.readPage(strategyId, 'page-b'),
        ).elements.map((row) => row.publicId),
        unorderedEquals(['omen', 'sova']),
      );
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('undoing it stores the item again', () async {
      for (final (op, name) in [
        (deleteSova as StrategyOp, elementName('page-a', 'sova')),
        (deleteG1, lineupName('page-a', 'g1')),
      ]) {
        final storage = await seededAt(version);
        final before = rowAt(storage, name);
        final store = await openLocal(MemoryEngine(storage));
        final committed = savedValue(await store.commit(strategyId, op));
        final undo = switch (await undoIn(store, committed.undo)) {
          UndoReady(:final op) => op,
          final other => fail('$name: $other'),
        };
        savedValue(await store.commit(strategyId, undo));
        expect(
          await undoIn(store, committed.undo),
          isA<NothingToUndo>(),
          reason: name,
        );
        await store.close();

        expect(rowAt(storage, name), {
          for (final MapEntry(:key, :value) in before.entries)
            if (key != 'createdAt') key: value,
        }, reason: name);
      }
    });
  });

  group('a page of a local strategy in the trash', () {
    test('a delete keeps the page and everything on it, dated, restorable for '
        'as long as the server keeps a cloud page', () async {
      final storage = await seededAt(version);
      final onPage = rowsOnPage(storage, 'page-b');
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.commit(strategyId, deletePageB));
      await store.close();

      expect(pageTrashRetention, const Duration(days: 30));
      final at = editedAt.millisecondsSinceEpoch;
      expect(rowAt(storage, pageName('page-b')), {
        ...jsonDecode(onPage[pageName('page-b')]!) as Map<String, Object?>,
        'deleted': true,
        'deletedAt': at,
        'deletedBy': 'you',
        'restorableUntil': at + pageTrashRetention.inMilliseconds,
      });
      expect(rowsOnPage(storage, 'page-b'), {
        ...onPage,
        pageName('page-b'): storage.contents[sampleArea]![pageName('page-b')],
      });
      expect(rowAt(storage, pageName('page-c'))['sortIndex'], 1);
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('a restore brings it back as it was', () async {
      final storage = await seededAt(version);
      final onPage = rowsOnPage(storage, 'page-b');
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.commit(strategyId, deletePageB));
      final committed = savedValue(
        await store.commit(strategyId, restorePageB),
      );

      expect(
        committed.change.writes.map((write) => write.after),
        contains(isA<LivePage>().having((p) => p.publicId, 'id', 'page-b')),
      );
      expect(rowsOnPage(storage, 'page-b'), onPage);
      expect(
        [
          for (final page in strategyOf(
            await store.readStrategy(strategyId),
          ).pages)
            (page.publicId, (page as LivePage).sortIndex),
        ],
        [('page-a', 0), ('page-b', 1), ('page-c', 2)],
      );
      expect(store.summaryOf(strategyId)!.pageCount, 3);
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('a restore is taken until its time is up and refused from then on, '
        'purged or not', () async {
      final clock = Clock();
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage), clock: clock.call);
      savedValue(await store.commit(strategyId, deletePageB));
      final trashed = editable(storage.contents);

      clock.now = editedAt.add(pageTrashRetention);
      expect(
        await store.commit(strategyId, restorePageB),
        refusedWith(
          isA<OpRefusal>().having(
            (refusal) => refusal.refusal,
            'refusal',
            const Rejected(RejectionReason.notFound),
          ),
        ),
      );
      expect(sameContents(storage.contents, trashed), isTrue);

      clock.now = editedAt.add(
        pageTrashRetention - const Duration(milliseconds: 1),
      );
      savedValue(await store.commit(strategyId, restorePageB));
      await store.close();
      expect(rowAt(storage, pageName('page-b'))['deleted'], false);
    });

    test('an item on it cannot be edited, deleted or added to', () async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.commit(strategyId, deletePageB));
      final before = editable(storage.contents);

      for (final op in <StrategyOp>[
        const ElementDeleteOp(
          opId: 'delete-omen',
          elementPublicId: 'omen',
          pagePublicId: 'page-b',
          expectedElementRevision: 1,
        ),
        ElementAddOp(
          opId: 'add-neon',
          elementPublicId: 'neon',
          pagePublicId: 'page-b',
          payload: agent('neon', type: 'neon').payload,
          sortIndex: 2,
        ),
      ]) {
        expect(
          await store.commit(strategyId, op),
          refusedWith(
            isA<OpRefusal>().having(
              (refusal) => refusal.refusal,
              'refusal',
              const Failed(FailureCode.pageDeleted),
            ),
          ),
          reason: op.opId,
        );
      }
      expect(sameContents(storage.contents, before), isTrue);
      await store.close();
    });
  });

  group('an op is taken only for a strategy written at the version this '
      'store writes', () {
    Future<Object?> deleting({
      required int? writtenAt,
      required int? writesAt,
    }) async {
      final storage = await seededAt(writtenAt);
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage), writesAt: writesAt);
      final result = await store.commit(strategyId, deleteSova);
      await store.close();
      if (result is! Saved) {
        expect(sameContents(storage.contents, before), isTrue);
      }
      return result;
    }

    Matcher anotherVersion(Matcher written) => refusedWith(
      isA<WrittenAtAnotherVersion>()
          .having((r) => r.strategyPublicId, 'strategy', strategyId)
          .having((r) => r.written, 'written', written),
    );

    test('the same version: taken', () async {
      expect(
        await deleting(writtenAt: version, writesAt: version),
        isA<Saved<Committed, CommitRefusal>>(),
      );
    });

    test('an older version: refused, nothing written', () async {
      expect(
        await deleting(writtenAt: version - 1, writesAt: version),
        anotherVersion(
          isA<WrittenAt>().having((w) => w.version, 'version', version - 1),
        ),
      );
    });

    test('a newer version: refused, nothing written', () async {
      expect(
        await deleting(writtenAt: version + 1, writesAt: version),
        anotherVersion(isA<WrittenAt>()),
      );
    });

    test('no version recorded: refused, nothing written', () async {
      expect(
        await deleting(writtenAt: null, writesAt: version),
        anotherVersion(isA<WrittenNotRecorded>()),
      );
    });

    test('a store told no version takes no op on a strategy that records '
        'one', () async {
      expect(
        await deleting(writtenAt: version, writesAt: null),
        anotherVersion(isA<WrittenAt>()),
      );
    });

    test('an unreadable record: refused', () async {
      final seeded = await seededAt(version);
      final storage = MemoryStorage({
        ...seeded.contents,
        sampleArea: {...seeded.contents[sampleArea]!, 'written': 'eleven'},
      });
      final store = await openLocal(MemoryEngine(storage));
      expect(
        await store.commit(strategyId, deleteSova),
        anotherVersion(isA<WrittenUnreadable>()),
      );
      await store.close();
    });
  });

  group('trash past its time is removed', () {
    Future<(MemoryStorage, Clock)> withPageBTrashed() async {
      final clock = Clock();
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage), clock: clock.call);
      savedValue(await store.commit(strategyId, deletePageB));
      await store.close();
      return (storage, clock);
    }

    test('a day before its time is up, nothing is written', () async {
      final (storage, clock) = await withPageBTrashed();
      final before = editable(storage.contents);
      clock.now = editedAt.add(pageTrashRetention - const Duration(days: 1));
      final (engine, counts) = counting(MemoryEngine(storage));
      final store = await openLocal(engine, clock: clock.call);
      counts.reset();

      expect(await store.purgeExpiredTrash(), isA<NothingToSave<int, Never>>());
      expect(counts.commits, 0);
      expect(counts.entryListings, [(sampleArea, 'page/')]);
      expect(counts.reads, isEmpty);
      await store.close();
      expect(sameContents(storage.contents, before), isTrue);
    });

    test('when its time is up, the page, its settings and everything on it '
        'go, and nothing else changes', () async {
      final (storage, clock) = await withPageBTrashed();
      final before = editable(storage.contents);
      clock.now = editedAt.add(pageTrashRetention);
      final store = await openLocal(MemoryEngine(storage), clock: clock.call);
      final changes = <StoreChange>[];
      store.changes.listen(changes.add);

      expect(savedValue(await store.purgeExpiredTrash()), 1);
      expect(storeWork.strategiesInMemory(), isEmpty);
      await store.close();

      expect(rowsOnPage(storage, 'page-b'), isEmpty);
      expect(storage.contents[sampleArea], {
        for (final MapEntry(:key, :value) in before[sampleArea]!.entries)
          if (!key.contains(digestOf('page-b'))) key: value,
      });
      expect(changes, [isA<LibraryEdited>()]);
      await expectSummaryIsWhatTheRowsGive(storage);

      final again = await openLocal(MemoryEngine(storage), clock: clock.call);
      expect(await again.purgeExpiredTrash(), isA<NothingToSave<int, Never>>());
      expect(
        await again.commit(strategyId, restorePageB),
        refusedWith(
          isA<OpRefusal>().having(
            (refusal) => refusal.refusal,
            'refusal',
            const Rejected(RejectionReason.notFound),
          ),
        ),
      );
      await again.close();
    });

    test(
      'a strategy already read is purged the same, and stays read',
      () async {
        final (storage, clock) = await withPageBTrashed();
        clock.now = editedAt.add(pageTrashRetention);
        final store = await openLocal(MemoryEngine(storage), clock: clock.call);
        expect(
          strategyOf(await store.readStrategy(strategyId)).pages.length,
          3,
        );

        expect(savedValue(await store.purgeExpiredTrash()), 1);
        expect(
          strategyOf(
            await store.readStrategy(strategyId),
          ).pages.map((page) => page.publicId),
          ['page-a', 'page-c'],
        );
        expect(storeWork.strategiesInMemory(), {digestOf(strategyId)});
        await store.close();
        expect(rowsOnPage(storage, 'page-b'), isEmpty);
      },
    );

    test('a trashed page with no time recorded is left', () async {
      final sample = sampleStrategy();
      final storage = await seededAt(
        version,
        rows: StrategyRowSet(
          strategy: sample.strategy,
          pages: [
            ...sample.pages,
            page('page-pending', sortIndex: 3, deleted: true),
            ConfirmedTrashedPage(
              publicId: 'page-undated',
              strategyPublicId: strategyId,
              name: 'Old',
              sortIndex: 3,
              isAttack: true,
              revision: 1,
              deletedAt: strategyCreatedAt,
              deletedBy: const DeletedByYou(),
            ),
          ],
          settings: sample.settings,
          elements: sample.elements,
          lineupGroups: sample.lineupGroups,
        ),
      );
      final before = editable(storage.contents);
      final clock = Clock()..now = editedAt.add(const Duration(days: 4000));
      final store = await openLocal(MemoryEngine(storage), clock: clock.call);

      expect(await store.purgeExpiredTrash(), isA<NothingToSave<int, Never>>());
      await store.close();
      expect(sameContents(storage.contents, before), isTrue);
    });
  });

  group('a save of a strategy with a page in the trash', () {
    Future<MemoryStorage> withPageBTrashed() async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.commit(strategyId, deletePageB));
      await store.close();
      return storage;
    }

    StrategyRowSet liveRowsOf(StrategyRowSet rows) => StrategyRowSet(
      strategy: rows.strategy,
      pages: rows.pages.whereType<LivePage>(),
      settings: [
        for (final row in rows.settings)
          if (rows.page(row.pagePublicId) is LivePage) row,
      ],
      elements: [
        for (final row in rows.elements)
          if (rows.page(row.pagePublicId) is LivePage) row,
      ],
      lineupGroups: [
        for (final row in rows.lineupGroups)
          if (rows.page(row.pagePublicId) is LivePage) row,
      ],
    );

    test('a whole save of the pages not in the trash writes nothing', () async {
      final storage = await withPageBTrashed();
      final before = editable(storage.contents);
      final (engine, counts) = counting(MemoryEngine(storage));
      final store = await openLocal(engine);
      final live = liveRowsOf(await rowsIn(store, strategyId));
      expect(live.page('page-b'), isNull);
      counts.reset();

      expect(
        await store.putStrategy(live, writtenAt: version),
        isA<NothingToSave<LibraryEdited, LibraryRefusal>>(),
      );
      expect(counts.commits, 0);
      await store.close();
      expect(sameContents(storage.contents, before), isTrue);
    });

    test('a whole save that changes a page keeps the trashed page, what is on '
        'it, and its count in the summary', () async {
      final storage = await withPageBTrashed();
      final trashed = rowsOnPage(storage, 'page-b');
      final store = await openLocal(MemoryEngine(storage));
      final live = liveRowsOf(await rowsIn(store, strategyId));

      savedValue(
        await store.putStrategy(
          live.withRows([
            agent('fade', type: 'fade', pageId: 'page-c', sortIndex: 4),
          ]),
          writtenAt: version,
        ),
      );
      await store.close();

      expect(rowsOnPage(storage, 'page-b'), trashed);
      expect(
        storage.contents[sampleArea]!.keys,
        contains(elementName('page-c', 'fade')),
      );
      await expectSummaryIsWhatTheRowsGive(storage);

      final again = await openLocal(MemoryEngine(storage));
      savedValue(await again.commit(strategyId, restorePageB));
      expect(
        pageOf(
          await again.readPage(strategyId, 'page-b'),
        ).elements.map((row) => row.publicId),
        ['omen'],
      );
      await again.close();
    });

    test(
      'a save of one page keeps the trashed page and what is on it',
      () async {
        final storage = await withPageBTrashed();
        final trashed = rowsOnPage(storage, 'page-b');
        final store = await openLocal(MemoryEngine(storage));
        final live = liveRowsOf(await rowsIn(store, strategyId));

        savedValue(
          await store.putPages(
            StrategyRowSet(
              strategy: live.strategy,
              pages: live.pages,
              settings: live.settings,
              elements: [
                ...live.elementsOn('page-c'),
                agent('fade', type: 'fade', pageId: 'page-c', sortIndex: 4),
              ],
              lineupGroups: live.lineupGroupsOn('page-c'),
            ),
            content: {'page-c'},
            writtenAt: version,
          ),
        );
        await store.close();

        expect(rowsOnPage(storage, 'page-b'), trashed);
        expect(
          storage.contents[sampleArea]!.keys,
          contains(elementName('page-c', 'fade')),
        );
        await expectSummaryIsWhatTheRowsGive(storage);
      },
    );

    test('a save holding an item with the id of one on the trashed page is '
        'refused, and nothing is written', () async {
      final storage = await withPageBTrashed();
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));
      final live = liveRowsOf(await rowsIn(store, strategyId));
      final taking = live.withRows([agent('omen', pageId: 'page-c')]);
      final dropsTrash = refusedWith(
        isA<PutWouldDrop>()
            .having((r) => r.dropped, 'dropped', Dropped.rowOfTrashedPage)
            .having(
              (r) => r.ref,
              'ref',
              StoredRowRef(sampleArea, elementName('page-c', 'omen')),
            ),
      );

      expect(await store.putStrategy(taking, writtenAt: version), dropsTrash);
      expect(
        await store.putPages(
          StrategyRowSet(
            strategy: taking.strategy,
            pages: taking.pages,
            settings: taking.settings,
            elements: taking.elementsOn('page-c'),
          ),
          content: {'page-c'},
          writtenAt: version,
        ),
        refusedWith(isA<PutNeedsWholeStrategy>()),
      );
      await store.close();
      expect(sameContents(storage.contents, before), isTrue);
    });

    test('a save that names the trashed page is refused and nothing is '
        'written: handed back as a live page, handed back as trash, or listed '
        'as removed', () async {
      final storage = await withPageBTrashed();
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));
      final all = await rowsIn(store, strategyId);
      final live = liveRowsOf(all);
      final asLive = live.withRows([
        page('page-b', sortIndex: 2),
        settings('page-b'),
        agent('fade', type: 'fade', pageId: 'page-b'),
      ]);
      final asTrash = live.withRows([
        all.page('page-b')!,
        all.settingsOf('page-b')!,
      ]);
      final dropsTrash = refusedWith(
        isA<PutWouldDrop>()
            .having((r) => r.dropped, 'dropped', Dropped.trashedPage)
            .having(
              (r) => r.ref,
              'ref',
              StoredRowRef(sampleArea, pageName('page-b')),
            ),
      );

      for (final given in [asLive, asTrash]) {
        expect(await store.putStrategy(given, writtenAt: version), dropsTrash);
        expect(
          await store.putPages(
            StrategyRowSet(
              strategy: given.strategy,
              pages: given.pages,
              settings: given.settings,
              elements: given.elementsOn('page-b'),
            ),
            content: {'page-b'},
            writtenAt: version,
          ),
          dropsTrash,
        );
      }
      expect(
        await store.putPages(
          StrategyRowSet(
            strategy: live.strategy,
            pages: live.pages,
            settings: live.settings,
          ),
          content: const {},
          removed: {'page-b'},
          writtenAt: version,
        ),
        dropsTrash,
      );
      await store.close();
      expect(sameContents(storage.contents, before), isTrue);
    });

    test(
      'a row marked deleted that is not a trashed page is still refused',
      () async {
        final sample = sampleStrategy();
        final storage = await seededAt(
          version,
          rows: sample.withRows([deletedElement('gone')]),
        );
        final store = await openLocal(MemoryEngine(storage));

        expect(
          await store.putStrategy(sample, writtenAt: version),
          refusedWith(
            isA<PutWouldDrop>().having(
              (r) => r.dropped,
              'dropped',
              Dropped.tombstone,
            ),
          ),
        );
        await store.close();
      },
    );
  });
}
