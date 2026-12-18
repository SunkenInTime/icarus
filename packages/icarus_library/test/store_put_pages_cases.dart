import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/layout.dart';
import 'package:test/test.dart';

import 'store_put_strategy_cases.dart' show imageOf, movedJett, withElements;
import 'store_support.dart';
import 'support.dart';

StrategyRowSet onlyPages(StrategyRowSet rows, Set<String> pages) =>
    StrategyRowSet(
      strategy: rows.strategy,
      pages: [
        for (final page in rows.pages)
          if (pages.contains(page.publicId)) page,
      ],
      settings: [
        for (final row in rows.settings)
          if (pages.contains(row.pagePublicId)) row,
      ],
      elements: [
        for (final row in rows.elements)
          if (pages.contains(row.pagePublicId)) row,
      ],
      lineupGroups: [
        for (final row in rows.lineupGroups)
          if (pages.contains(row.pagePublicId)) row,
      ],
    );

StrategyRowSet withHeader(StrategyRowSet rows, ReadableStrategy strategy) =>
    StrategyRowSet(
      strategy: strategy,
      pages: rows.pages,
      settings: rows.settings,
      elements: rows.elements,
      lineupGroups: rows.lineupGroups,
    );

Map<String, String> otherPagesOf(Contents contents, String page) => {
  for (final MapEntry(:key, :value) in contents[sampleArea]!.entries)
    if (key.contains('/') && !key.contains(digestOf(page))) key: value,
};

void main() {
  final movedOnA = withElements(sampleStrategy(), [
    for (final row in sampleStrategy().elements)
      row.publicId == 'jett' ? movedJett() : row,
  ]);

  test('a moved item is one commit of that row and the summary, and leaves '
      'what putting the whole strategy leaves', () async {
    final storage = MemoryStorage(await seededClean());
    final (engine, counts) = counting(MemoryEngine(storage));
    final store = await openStore(engine);
    counts.reset();
    savedValue(await store.putPages(onlyPages(movedOnA, {'page-a'})));
    expect(counts.commits, 1);
    expect(
      counts.written,
      unorderedEquals([
        (sampleArea, elementName('page-a', 'jett')),
        ('library', summaryName(strategyId)),
      ]),
    );
    expect(counts.deleted, isEmpty);
    await store.close();
    expect(sameContents(storage.contents, await imageOf(movedOnA)), isTrue);
  });

  test('it reads the content of the named page and of no other', () async {
    final (engine, counts) = counting(
      MemoryEngine(MemoryStorage(await seededClean())),
    );
    final store = await openStore(engine);
    counts.reset();
    savedValue(await store.putPages(onlyPages(movedOnA, {'page-a'})));
    expect(
      [
        for (final (_, prefix) in counts.entryListings)
          if (prefix.startsWith('content/')) prefix,
      ],
      [pageContentPrefix(digestOf('page-a'))],
    );
    await store.close();
  });

  test('the same rows again write nothing', () async {
    final (engine, counts) = counting(
      MemoryEngine(MemoryStorage(await seededClean())),
    );
    final store = await openStore(engine);
    counts.reset();
    expect(
      await store.putPages(onlyPages(sampleStrategy(), {'page-a'})),
      isA<NothingToSave<LibraryEdited, LibraryRefusal>>(),
    );
    expect(counts.commits, 0);
    await store.close();
  });

  test('rows left out of the named page are deleted, and every row of the '
      'other pages stays as stored', () async {
    final disk = await seededClean();
    final storage = MemoryStorage(disk);
    final (engine, counts) = counting(MemoryEngine(storage));
    final store = await openStore(engine);
    final sample = sampleStrategy();
    final fewer = StrategyRowSet(
      strategy: sample.strategy,
      pages: sample.pages,
      settings: sample.settings,
      elements: [
        for (final row in sample.elements)
          if (row.publicId != 'sova') row,
      ],
    );
    counts.reset();
    savedValue(await store.putPages(onlyPages(fewer, {'page-a'})));
    expect(counts.commits, 1);
    expect(
      counts.deleted,
      unorderedEquals([
        (sampleArea, elementName('page-a', 'sova')),
        (sampleArea, lineupName('page-a', 'g1')),
      ]),
    );
    await store.close();
    expect(
      otherPagesOf(storage.contents, 'page-a'),
      otherPagesOf(disk, 'page-a'),
    );
    expect(sameContents(storage.contents, await imageOf(fewer)), isTrue);
  });

  test(
    'the summary it keeps is the summary of every row the strategy now has',
    () async {
      final storage = MemoryStorage(await seededClean());
      final store = await openStore(MemoryEngine(storage));
      final sample = sampleStrategy();
      final more = StrategyRowSet(
        strategy: strategyRow(name: 'Retake A', mapData: 'bind'),
        pages: [
          for (final row in sample.pages)
            row.publicId == 'page-b'
                ? LivePage(
                    publicId: 'page-b',
                    strategyPublicId: strategyId,
                    name: 'Page 2',
                    sortIndex: 1,
                    isAttack: false,
                    revision: 1,
                  )
                : row,
        ],
        settings: sample.settings,
        elements: [
          ...sample.elements,
          agent('raze', type: 'raze', pageId: 'page-b', sortIndex: 1),
        ],
        lineupGroups: sample.lineupGroups,
      );
      savedValue(await store.putPages(onlyPages(more, {'page-b'})));
      expect(store.summaryOf(strategyId), summaryOfRows(more));
      expect(
        await store.rebuildSummary(strategyId),
        isA<NothingToSave<StrategySummary, CommitRefusal>>(),
      );
      await store.close();
      expect(sameContents(storage.contents, await imageOf(more)), isTrue);
    },
  );

  test('what it saved is what the next read gives', () async {
    final store = await openStore(
      MemoryEngine(MemoryStorage(await seededClean())),
    );
    savedValue(await store.putPages(onlyPages(movedOnA, {'page-a'})));
    final page = pageOf(await store.readPage(strategyId, 'page-a'));
    expect(
      (elementOn(page, 'jett') as LiveElement).payload.data.toJson(),
      movedJett().payload.data.toJson(),
    );
    final other = pageOf(await store.readPage(strategyId, 'page-b'));
    expect([for (final row in other.elements) row.publicId], ['omen']);
    await store.close();
  });

  test('the version it was written at is recorded with the page', () async {
    final storage = MemoryStorage(await seededClean());
    final store = await openStore(MemoryEngine(storage));
    savedValue(
      await store.putPages(onlyPages(movedOnA, {'page-a'}), writtenAt: 47),
    );
    expect(switch (await store.writtenOf([strategyId])) {
      Done(:final value) => value[strategyId],
      StorageFailed(:final failure) => fail('$failure'),
    }, isA<WrittenAt>().having((written) => written.version, 'version', 47));
    await store.close();
  });

  group('Nothing is written, and the store is as it was, for', () {
    Future<void> expectRefused(
      Contents disk,
      StrategyRowSet rows,
      Matcher refusal,
    ) async {
      final storage = MemoryStorage(disk);
      final (engine, counts) = counting(MemoryEngine(storage));
      final store = await openStore(engine);
      counts.reset();
      expect(
        await store.putPages(rows),
        isA<Refused<LibraryEdited, LibraryRefusal>>().having(
          (refused) => refused.reason,
          'reason',
          refusal,
        ),
      );
      expect(counts.commits, 0);
      await store.close();
      expect(sameContents(storage.contents, disk), isTrue);
    }

    test('a strategy the store does not hold', () async {
      await expectRefused(
        const {},
        onlyPages(sampleStrategy(), {'page-a'}),
        isA<NoSuchStrategy>(),
      );
    });

    test('a page the store does not hold', () async {
      final sample = sampleStrategy();
      await expectRefused(
        await seededClean(),
        StrategyRowSet(
          strategy: sample.strategy,
          pages: [page('page-new', sortIndex: 3)],
          settings: [settings('page-new')],
        ),
        isA<PutNeedsWholeStrategy>().having(
          (refusal) => refusal.key,
          'key',
          const PageKey('page-new'),
        ),
      );
    });

    test('an item whose id a page not named already holds', () async {
      final sample = sampleStrategy();
      await expectRefused(
        await seededClean(),
        onlyPages(
          withElements(sample, [
            ...sample.elements.where((row) => row.publicId != 'omen'),
            agent('omen', type: 'omen', pageId: 'page-a', sortIndex: 2),
          ]),
          {'page-a'},
        ),
        isA<PutNeedsWholeStrategy>().having(
          (refusal) => refusal.key,
          'key',
          const ElementKey('omen'),
        ),
      );
    });

    test('a tombstone on the named page', () async {
      final sample = sampleStrategy();
      await expectRefused(
        await imageOf(
          withElements(sample, [...sample.elements, deletedElement('gone')]),
        ),
        onlyPages(sample, {'page-a'}),
        isA<PutWouldDrop>().having(
          (refusal) => refusal.dropped,
          'dropped',
          Dropped.tombstone,
        ),
      );
    });

    test('the rows of a cloud strategy', () async {
      final disk = await seededClean();
      await expectRefused(
        {
          ...disk,
          sampleArea: {...disk[sampleArea]!, 'cloud': '{"base":1}'},
        },
        onlyPages(sampleStrategy(), {'page-a'}),
        isA<KeptInTheCloud>(),
      );
    });
  });

  test('an item may move between two named pages', () async {
    final storage = MemoryStorage(await seededClean());
    final store = await openStore(MemoryEngine(storage));
    final sample = sampleStrategy();
    final moved = withElements(sample, [
      ...sample.elements.where((row) => row.publicId != 'omen'),
      agent('omen', type: 'omen', pageId: 'page-a', sortIndex: 2),
    ]);
    savedValue(await store.putPages(onlyPages(moved, {'page-a', 'page-b'})));
    await store.close();
    expect(sameContents(storage.contents, await imageOf(moved)), isTrue);
  });

  test(
    'a tombstone on a page not named is not read and stays as stored',
    () async {
      final sample = sampleStrategy();
      final disk = await imageOf(
        withElements(sample, [
          ...sample.elements,
          deletedElement('gone', pageId: 'page-c'),
        ]),
      );
      final storage = MemoryStorage(disk);
      final store = await openStore(MemoryEngine(storage));
      savedValue(await store.putPages(onlyPages(movedOnA, {'page-a'})));
      await store.close();
      expect(
        otherPagesOf(storage.contents, 'page-a'),
        otherPagesOf(disk, 'page-a'),
      );
    },
  );
}
