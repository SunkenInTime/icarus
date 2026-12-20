import 'dart:async';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/layout.dart';
import 'package:test/test.dart';

import 'cloud_store_support.dart' show addCloud, openCloudStore;
import 'cloud_support.dart' show initialRows;
import 'local_ops_cases.dart';
import 'store_support.dart';
import 'support.dart';

final draftOfSample = draftArea(strategyId);

Map<String, String> areaIn(MemoryStorage storage, String area) => {
  ...?storage.contents[area],
};

String? summaryIn(MemoryStorage storage) =>
    storage.contents[libraryArea]![summaryName(strategyId)];

ElementAddOp addBreach(String page) => ElementAddOp(
  opId: 'add-breach-$page',
  elementPublicId: 'breach-$page',
  pagePublicId: page,
  payload: agentPayload('breach-$page', {'type': 'breach'}),
  sortIndex: 5,
);

ReadableFolder folder(String id) => ReadableFolder(publicId: id, name: id);

Future<DraftStanding> standingIn(LibraryStore store) async =>
    switch (await store.draftStanding(strategyId)) {
      Done(:final value) => value,
      StorageFailed(:final failure) => fail('not read: $failure'),
    };

Future<List<String>> elementsOn(
  LibraryStore store,
  String page, {
  bool draft = false,
}) async => [
  for (final row in pageOf(
    await store.readPage(strategyId, page, draft: draft),
  ).elements)
    row.publicId,
]..sort();

void main() {
  test('making a draft copies every row of the strategy beside it, and the '
      'strategy is not written', () async {
    final storage = await seededAt(version);
    final before = editable(storage.contents);
    final store = await openLocal(MemoryEngine(storage));
    expect(store.hasDraft(strategyId), isFalse);
    expect(await standingIn(store), DraftStanding.none);

    final copied = savedValue(await store.makeDraft(strategyId));

    expect(copied, before[sampleArea]!.length);
    expect(areaIn(storage, draftOfSample), before[sampleArea]);
    expect(areaIn(storage, sampleArea), before[sampleArea]);
    expect(storage.contents[libraryArea], before[libraryArea]);
    expect(store.hasDraft(strategyId), isTrue);
    expect(await standingIn(store), DraftStanding.same);
    expect(
      await store.makeDraft(strategyId),
      isA<NothingToSave<int, LibraryRefusal>>(),
    );
    await store.close();
  });

  test('an op on the draft changes the draft and nothing a reader of the '
      'strategy sees', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    final saved = areaIn(storage, sampleArea);
    final summary = summaryIn(storage);
    final listed = store.summaryOf(strategyId);
    final changes = <StoreChange>[];
    final watching = store.changes.listen(changes.add);

    final committed = savedValue(
      await store.commitAll(strategyId, [
        deleteSova,
        addBreach('page-b'),
      ], draft: true),
    );
    await pumpEventQueue();

    expect(committed, hasLength(2));
    expect(changes, everyElement(isA<DraftEdited>()));
    expect(changes.cast<DraftEdited>().map((change) => change.opId), [
      'delete-sova',
      'add-breach-page-b',
    ]);
    expect(areaIn(storage, sampleArea), saved);
    expect(summaryIn(storage), summary);
    expect(store.summaryOf(strategyId), listed);
    expect(await elementsOn(store, 'page-a'), ['jett', 'line', 'sova']);
    expect(await elementsOn(store, 'page-b'), ['omen']);
    expect(await elementsOn(store, 'page-a', draft: true), ['jett', 'line']);
    expect(await elementsOn(store, 'page-b', draft: true), [
      'breach-page-b',
      'omen',
    ]);
    expect(await standingIn(store), DraftStanding.differs);
    expect(
      await store.writeBackRebuiltSummaries(),
      isA<NothingToSave<int, Never>>(),
    );
    await watching.cancel();
    await store.close();
  });

  test('saving the draft leaves the strategy with exactly the draft\'s rows '
      'and the summary those rows give, and keeps the draft', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    await elementsOn(store, 'page-a');
    savedValue(
      await store.commitAll(strategyId, [
        deleteSova,
        addBreach('page-b'),
        deletePageB,
      ], draft: true),
    );
    final changes = <StoreChange>[];
    final watching = store.changes.listen(changes.add);

    final edited = savedValue(await store.saveDraft(strategyId));
    await pumpEventQueue();

    expect(changes.single, same(edited));
    expect(edited.summaries.single, store.summaryOf(strategyId));
    expect(store.summaryOf(strategyId)!.pageCount, 2);
    expect(areaIn(storage, sampleArea), areaIn(storage, draftOfSample));
    expect(await elementsOn(store, 'page-a'), ['jett', 'line']);
    expect(
      strategyOf(await store.readStrategy(strategyId)).pages,
      contains(isA<TrashedPage>()),
    );
    expect(store.hasDraft(strategyId), isTrue);
    expect(await standingIn(store), DraftStanding.same);
    expect(
      await store.saveDraft(strategyId),
      isA<NothingToSave<LibraryEdited, LibraryRefusal>>(),
    );
    await watching.cancel();
    await store.close();
    await expectSummaryIsWhatTheRowsGive(storage);
  });

  test(
    'discarding the draft removes it and never writes the strategy',
    () async {
      final storage = await seededAt(version);
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.makeDraft(strategyId));
      savedValue(
        await store.commitAll(strategyId, [
          deleteSova,
          deletePageB,
        ], draft: true),
      );
      final rows = areaIn(storage, draftOfSample).length;

      expect(savedValue(await store.discardDraft(strategyId)), rows);

      expect(sameContents(storage.contents, before), isTrue);
      expect(store.hasDraft(strategyId), isFalse);
      expect(await standingIn(store), DraftStanding.none);
      expect(await elementsOn(store, 'page-a'), ['jett', 'line', 'sova']);
      expect(
        await store.commit(strategyId, deleteSova, draft: true),
        refusedWith(isA<NoDraft>()),
      );
      expect(
        await store.readStrategy(strategyId, draft: true),
        isA<NotFound<StrategyContent>>(),
      );
      await store.close();
    },
  );

  test(
    'with no draft, a save is refused and a discard has nothing to do',
    () async {
      final storage = await seededAt(version);
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));

      expect(await store.saveDraft(strategyId), refusedWith(isA<NoDraft>()));
      expect(
        await store.discardDraft(strategyId),
        isA<NothingToSave<int, LibraryRefusal>>(),
      );
      expect(
        await store.readPage(strategyId, 'page-a', draft: true),
        isA<NotFound<PageContent>>(),
      );
      expect(sameContents(storage.contents, before), isTrue);
      await store.close();
    },
  );

  test('a draft says which version wrote it, to a store that writes at '
      'another one too, and no draft says nothing', () async {
    final storage = await seededAt(version);
    var store = await openLocal(MemoryEngine(storage));
    expect(savedValue(await store.makeDraft(strategyId)), greaterThan(0));
    Future<StrategyWritten?> written() async =>
        switch (await store.draftWrittenOf(strategyId)) {
          Done(:final value) => value,
          final other => fail('$other'),
        };
    expect(
      await written(),
      isA<WrittenAt>().having((at) => at.version, 'version', version),
    );
    await store.close();

    store = await openLocal(MemoryEngine(storage), writesAt: version + 1);
    expect(
      await written(),
      isA<WrittenAt>().having((at) => at.version, 'version', version),
    );
    savedValue(await store.discardDraft(strategyId));
    expect(await written(), isNull);
    await store.close();
  });

  group('a draft is not made', () {
    test('of a strategy that is not there', () async {
      final store = await openLocal(MemoryEngine(MemoryStorage()));
      expect(
        await store.makeDraft(strategyId),
        refusedWith(isA<NoSuchStrategy>()),
      );
      await store.close();
    });

    test('of a strategy written by another version', () async {
      final storage = await seededAt(version - 1);
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));
      expect(
        await store.makeDraft(strategyId),
        refusedWith(isA<WrittenAtAnotherVersion>()),
      );
      expect(sameContents(storage.contents, before), isTrue);
      await store.close();
    });

    test('of a cloud strategy', () async {
      final storage = MemoryStorage();
      final store = await openCloudStore(MemoryEngine(storage));
      await addCloud(store, initialRows());
      final before = editable(storage.contents);
      expect(
        await store.makeDraft(strategyId),
        refusedWith(isA<KeptInTheCloud>()),
      );
      expect(sameContents(storage.contents, before), isTrue);
      await store.close();
    });
  });

  test('a draft is not saved over a strategy that has cloud rows', () async {
    final storage = await seededAt(version);
    final first = await openLocal(MemoryEngine(storage));
    savedValue(await first.makeDraft(strategyId));
    savedValue(await first.commit(strategyId, deleteSova, draft: true));
    await first.close();
    final withCloud = MemoryStorage({
      ...storage.contents,
      sampleArea: {...storage.contents[sampleArea]!, 'cloud': '{"base":1}'},
    });
    final before = editable(withCloud.contents);
    final store = await openLocal(MemoryEngine(withCloud));
    expect(
      await store.saveDraft(strategyId),
      refusedWith(isA<KeptInTheCloud>()),
    );
    expect(sameContents(withCloud.contents, before), isTrue);
    await store.close();
  });

  test('a draft whose strategy row cannot be read takes no op and no save, '
      'does not make the strategy unreadable, and discards', () async {
    final storage = await seededAt(version);
    final first = await openLocal(MemoryEngine(storage));
    savedValue(await first.makeDraft(strategyId));
    await first.close();
    final garbled = MemoryStorage({
      ...storage.contents,
      draftOfSample: {
        ...storage.contents[draftOfSample]!,
        'strategy': garbledJson,
      },
    });
    final before = editable(garbled.contents);
    final store = await openLocal(MemoryEngine(garbled));
    final listed = store.summaryOf(strategyId);

    expect(
      strategyOf(await store.readStrategy(strategyId, draft: true)).strategy,
      isA<UnreadableStrategy>(),
    );
    expect(
      await store.commit(strategyId, deleteSova, draft: true),
      refusedWith(isA<UnreadableRowInTheWay>()),
    );
    expect(
      await store.saveDraft(strategyId),
      refusedWith(isA<UnreadableRowInTheWay>()),
    );
    expect(sameContents(garbled.contents, before), isTrue);
    expect(store.summaryOf(strategyId), listed);
    expect(listOf(store).unreadableStrategies, isEmpty);
    expect(await elementsOn(store, 'page-a'), ['jett', 'line', 'sova']);
    expect(await standingIn(store), DraftStanding.differs);

    savedValue(await store.discardDraft(strategyId));
    expect(garbled.contents.keys, isNot(contains(draftOfSample)));
    expect(garbled.contents[sampleArea], before[sampleArea]);
    await store.close();
  });

  test('a draft with no strategy row is no draft to a read, an op or a save, '
      'and the strategy stays listed', () async {
    final storage = await seededAt(version);
    final first = await openLocal(MemoryEngine(storage));
    savedValue(await first.makeDraft(strategyId));
    await first.close();
    final headless = MemoryStorage({
      ...storage.contents,
      draftOfSample: {...storage.contents[draftOfSample]!}..remove('strategy'),
    });
    final before = editable(headless.contents);
    final store = await openLocal(MemoryEngine(headless));
    final listed = store.summaryOf(strategyId);

    expect(
      await store.readStrategy(strategyId, draft: true),
      isA<NotFound<StrategyContent>>(),
    );
    expect(
      await store.commit(strategyId, deleteSova, draft: true),
      refusedWith(isA<NoDraft>()),
    );
    expect(await store.saveDraft(strategyId), refusedWith(isA<NoDraft>()));
    expect(sameContents(headless.contents, before), isTrue);
    expect(store.summaryOf(strategyId), listed);
    expect(listOf(store).unreadableStrategies, isEmpty);
    expect(await elementsOn(store, 'page-a'), ['jett', 'line', 'sova']);

    savedValue(await store.discardDraft(strategyId));
    expect(headless.contents.keys, isNot(contains(draftOfSample)));
    await store.close();
  });

  group('a draft with a row that cannot be read', () {
    Future<MemoryStorage> spoiled({required bool alsoSaved}) async {
      final storage = await seededAt(version);
      final first = await openLocal(MemoryEngine(storage));
      savedValue(await first.makeDraft(strategyId));
      savedValue(
        await first.commit(strategyId, addBreach('page-b'), draft: true),
      );
      await first.close();
      final name = elementName('page-a', 'sova');
      return MemoryStorage({
        ...storage.contents,
        draftOfSample: {...storage.contents[draftOfSample]!, name: garbledJson},
        if (alsoSaved)
          sampleArea: {...storage.contents[sampleArea]!, name: garbledJson},
      });
    }

    test('is not saved over a strategy that reads, and discards', () async {
      final storage = await spoiled(alsoSaved: false);
      final before = editable(storage.contents);
      final store = await openLocal(MemoryEngine(storage));

      expect(
        await store.saveDraft(strategyId),
        refusedWith(isA<DraftDamaged>()),
      );
      expect(sameContents(storage.contents, before), isTrue);
      expect(await elementsOn(store, 'page-a'), ['jett', 'line', 'sova']);

      savedValue(await store.discardDraft(strategyId));
      expect(storage.contents[sampleArea], before[sampleArea]);
      await store.close();
    });

    test('is saved when the strategy has the same row unreadable', () async {
      final storage = await spoiled(alsoSaved: true);
      final store = await openLocal(MemoryEngine(storage));

      savedValue(await store.saveDraft(strategyId));
      expect(storage.contents[sampleArea], storage.contents[draftOfSample]);
      expect(await elementsOn(store, 'page-b'), ['breach-page-b', 'omen']);
      await store.close();
    });
  });

  test('a draft left by a stop is found at the next open, reads as it was '
      'left, takes more ops and saves with the right summary', () async {
    final storage = await seededAt(version);
    final first = await openLocal(MemoryEngine(storage));
    savedValue(await first.makeDraft(strategyId));
    savedValue(await first.commit(strategyId, deleteSova, draft: true));
    await first.close();
    final saved = areaIn(storage, sampleArea);
    final summary = summaryIn(storage);

    final store = await openLocal(MemoryEngine(storage));
    expect(store.hasDraft(strategyId), isTrue);
    expect(await standingIn(store), DraftStanding.differs);
    final listed = store.summaryOf(strategyId);
    for (final page in ['page-a', 'page-b', 'page-c']) {
      await elementsOn(store, page, draft: true);
    }
    expect(await elementsOn(store, 'page-a', draft: true), ['jett', 'line']);
    expect(store.summaryOf(strategyId), listed);
    expect(
      await store.writeBackRebuiltSummaries(),
      isA<NothingToSave<int, Never>>(),
    );
    savedValue(
      await store.commit(strategyId, addBreach('page-c'), draft: true),
    );
    expect(areaIn(storage, sampleArea), saved);
    expect(summaryIn(storage), summary);

    savedValue(await store.saveDraft(strategyId));
    expect(store.summaryOf(strategyId)!.itemCount, listed!.itemCount);
    expect(await elementsOn(store, 'page-c'), ['breach-page-c', 'kayo']);
    await store.close();
    await expectSummaryIsWhatTheRowsGive(storage);
  });

  test('a draft made by another version takes no op, and still saves or '
      'discards', () async {
    final storage = await seededAt(version);
    final first = await openLocal(MemoryEngine(storage));
    savedValue(await first.makeDraft(strategyId));
    savedValue(await first.commit(strategyId, deleteSova, draft: true));
    await first.close();

    final store = await openLocal(MemoryEngine(storage), writesAt: version + 1);
    final before = editable(storage.contents);
    expect(
      await store.commit(strategyId, addBreach('page-a'), draft: true),
      refusedWith(isA<WrittenAtAnotherVersion>()),
    );
    expect(sameContents(storage.contents, before), isTrue);
    final branch = await openLocal(
      MemoryEngine(MemoryStorage(storage.contents)),
      writesAt: version + 1,
    );
    savedValue(await branch.discardDraft(strategyId));
    expect(await elementsOn(branch, 'page-a'), ['jett', 'line', 'sova']);
    await branch.close();
    savedValue(await store.saveDraft(strategyId));
    expect(await elementsOn(store, 'page-a'), ['jett', 'line']);
    await store.close();
  });

  test('a page deleted in the draft is trash in the draft: a save carries '
      'it over, a restore in the draft brings it back', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    savedValue(await store.commit(strategyId, deletePageB, draft: true));
    expect(
      strategyOf(await store.readStrategy(strategyId)).pages,
      everyElement(isA<LivePage>()),
    );
    expect(
      await store.commit(strategyId, restorePageB),
      isNot(isA<Saved<Committed, CommitRefusal>>()),
    );
    savedValue(await store.saveDraft(strategyId));
    expect(
      strategyOf(
        await store.readStrategy(strategyId),
      ).pages.whereType<TrashedPage>().map((page) => page.publicId),
      ['page-b'],
    );
    savedValue(await store.commit(strategyId, restorePageB, draft: true));
    savedValue(await store.saveDraft(strategyId));
    expect(
      strategyOf(await store.readStrategy(strategyId)).pages,
      everyElement(isA<LivePage>()),
    );
    expect(await elementsOn(store, 'page-b'), ['omen']);
    await store.close();
    await expectSummaryIsWhatTheRowsGive(storage);
  });

  test('removing the strategy removes its draft', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    savedValue(await store.commit(strategyId, deleteSova, draft: true));

    savedValue(await store.editLibrary([const RemoveStrategy(strategyId)]));

    expect(storage.contents.keys, isNot(contains(draftOfSample)));
    expect(store.hasDraft(strategyId), isFalse);
    savedValue(
      await store.editLibrary([
        AddStrategy(sampleStrategy(), writtenAt: version),
      ]),
    );
    expect(store.hasDraft(strategyId), isFalse);
    expect(await standingIn(store), DraftStanding.none);
    await store.close();
    final reopened = await openLocal(MemoryEngine(storage));
    expect(reopened.hasDraft(strategyId), isFalse);
    await reopened.close();
  });

  test('a library edit that is refused leaves the draft as it was', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    savedValue(await store.commit(strategyId, deleteSova, draft: true));
    final before = editable(storage.contents);

    expect(
      await store.editLibrary([
        const RenameStrategy(strategyId, 'Again'),
        const RemoveStrategy(strategyId),
        AddStrategy(sampleStrategy(), writtenAt: version),
      ]),
      refusedWith(isA<StrategyAlreadyInStore>()),
    );

    expect(sameContents(storage.contents, before), isTrue);
    expect(store.hasDraft(strategyId), isTrue);
    expect(await elementsOn(store, 'page-a', draft: true), ['jett', 'line']);
    await store.close();
  });

  group('a rename or a move from the library reaches the draft', () {
    Future<(MemoryStorage, LibraryStore)> drafted() async {
      final storage = await seededAt(version);
      final store = await openLocal(MemoryEngine(storage));
      savedValue(await store.editLibrary([PutFolder(folder('f'))]));
      savedValue(await store.makeDraft(strategyId));
      return (storage, store);
    }

    Future<ReadableStrategy> header(
      LibraryStore store, {
      bool draft = false,
    }) async => headerOf(
      strategyOf(await store.readStrategy(strategyId, draft: draft)),
    );

    test('so a save after it keeps the new name and folder', () async {
      final (storage, store) = await drafted();
      savedValue(await store.commit(strategyId, deleteSova, draft: true));

      savedValue(
        await store.editLibrary([
          const RenameStrategy(strategyId, 'Renamed'),
          const MoveStrategy(strategyId, 'f'),
        ]),
      );
      expect((await header(store, draft: true)).name, 'Renamed');
      expect((await header(store, draft: true)).folderPublicId, 'f');

      savedValue(await store.saveDraft(strategyId));
      expect((await header(store)).name, 'Renamed');
      expect((await header(store)).folderPublicId, 'f');
      expect(store.summaryOf(strategyId)!.name, 'Renamed');
      expect(store.summaryOf(strategyId)!.folderPublicId, 'f');
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('and a draft that matched still matches', () async {
      final (_, store) = await drafted();
      savedValue(
        await store.editLibrary([const RenameStrategy(strategyId, 'Renamed')]),
      );
      expect(await standingIn(store), DraftStanding.same);
      await store.close();
    });

    test('and a move leaves a name the draft changed alone', () async {
      final (storage, store) = await drafted();
      savedValue(
        await store.commit(
          strategyId,
          const StrategyPatchOp(
            opId: 'rename-in-draft',
            expectedStrategyRevision: 1,
            name: 'Named in the draft',
          ),
          draft: true,
        ),
      );
      savedValue(
        await store.editLibrary([const MoveStrategy(strategyId, 'f')]),
      );
      expect((await header(store, draft: true)).name, 'Named in the draft');
      expect((await header(store, draft: true)).folderPublicId, 'f');
      expect((await header(store)).name, 'Retake B');

      savedValue(await store.saveDraft(strategyId));
      expect((await header(store)).name, 'Named in the draft');
      expect((await header(store)).folderPublicId, 'f');
      await store.close();
      await expectSummaryIsWhatTheRowsGive(storage);
    });

    test('when the draft is not in memory', () async {
      final (storage, first) = await drafted();
      await first.close();
      final store = await openLocal(MemoryEngine(storage));
      savedValue(
        await store.editLibrary([const RenameStrategy(strategyId, 'Renamed')]),
      );
      expect((await header(store, draft: true)).name, 'Renamed');
      expect(await standingIn(store), DraftStanding.same);
      await store.close();
    });
  });

  test('unloading the strategy forgets the draft in memory and the next op '
      'reads it again', () async {
    final storage = await seededAt(version);
    final store = await openLocal(MemoryEngine(storage));
    savedValue(await store.makeDraft(strategyId));
    savedValue(await store.commit(strategyId, deleteSova, draft: true));
    await store.unload(strategyId);
    savedValue(
      await store.commit(strategyId, addBreach('page-a'), draft: true),
    );
    expect(await elementsOn(store, 'page-a', draft: true), [
      'breach-page-a',
      'jett',
      'line',
    ]);
    savedValue(await store.saveDraft(strategyId));
    await store.close();
    await expectSummaryIsWhatTheRowsGive(storage);
  });
}
