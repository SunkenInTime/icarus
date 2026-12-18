import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/library_rows/strategy_comparison.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/library_store/stored_strategy.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import 'gated_engine.dart';
import 'hive_scratch.dart' show openStoreOn;
import 'unit_harness.dart' show readEveryStrategyOf;

const _id = 'strategy-set';

StrategyData _sample() => generatedStrategy(Optionals.set)..folderID = null;

FreeDrawing _stroke(String id, {int points = 3, double from = 0}) =>
    FreeDrawing(
      id: id,
      color: const Color(0xFFFFFFFF),
      isDotted: false,
      hasArrow: false,
      listOfPoints: [
        for (var point = 0; point < points; point++)
          Offset(from + point * 1.5, from + point * 0.5),
      ],
    );

StrategyData _withPage(
  StrategyData strategy,
  String pageId,
  StrategyPage Function(StrategyPage page) change,
) =>
    strategy.copyWith(
      pages: [
        for (final page in strategy.pages)
          page.id == pageId ? change(page) : page,
      ],
      lastEdited: strategy.lastEdited.add(const Duration(minutes: 1)),
    );

Map<String, String> _rowsOffPage(MemoryStorage storage, String pageId) => {
      for (final MapEntry(:key, :value)
          in storage.contents[strategyArea(_id)]!.entries)
        if (key.contains('/') && !key.contains(digestOf(pageId))) key: value,
    };

Future<StrategyData> _readBack(LibraryStore store) async =>
    switch (await readStoredRows(store, _id)) {
      StoredRowsRead(:final rows) => switch (strategyOfRows(rows)) {
          StoredAsData(:final strategy) => strategy,
          final other => fail('the rows read as $other'),
        },
      StoredRowsNot(:final stored) => fail('the strategy reads as $stored'),
    };

StrategyRowSet _wholeRows(StrategyData strategy) =>
    switch (strategyToRows(strategy)) {
      StrategyRowsMade(:final rows) => rows,
      StrategyRowsRefused(:final problems) => fail('$problems'),
    };

void main() {
  late MemoryStorage storage;
  late CommitGate gate;
  late LibraryStore store;
  late StoreLibrary served;
  const library = LocalLibrary();

  Future<void> serve(
    StrategyData strategy, {
    List<StrategyData> beside = const [],
  }) async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    storage = MemoryStorage();
    gate = CommitGate();
    store = await openStoreOn(GatedEngine(MemoryEngine(storage), gate));
    await migrateLibraryIntoStore(
      store,
      strategies: [strategy, ...beside],
      folders: [],
    );
    served = switch (await StoreLibrary.load(store, lost: (why) => fail(why))) {
      StoreLibraryLoaded(:final library) => library,
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    LocalLibrary.source = LibraryInStore(served);
    await readEveryStrategyOf(served);
    gate.puts.clear();
  }

  tearDown(() async {
    LocalLibrary.source = const NoLocalLibrary();
    await store.close();
  });

  StrategyData held() => library.storedStrategy(_id)!;

  test(
      'a page save writes that page\'s changed row, the strategy\'s own row '
      'and its summary, and no row of another page', () async {
    await serve(_sample());
    final before = _rowsOffPage(storage, 'page-attack');
    final saved = _withPage(
      held(),
      'page-attack',
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke('new-stroke')],
      ),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    final content = 'content/${digestOf('page-attack')}/';
    expect(
      [
        for (final (area, key) in gate.puts)
          if (area == strategyArea(_id) && key.startsWith('content/')) key,
      ],
      [startsWith(content)],
    );
    expect(_rowsOffPage(storage, 'page-attack'), before);
    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  test(
      'removing from the first page an item its copies also hold leaves the '
      'copies\' rows as stored', () async {
    await serve(_sample());
    final first = held().pages.first;
    final shared = first.agentData.first.id;
    expect(
      held().pages.skip(1).any(
            (page) => page.agentData.any((agent) => agent.id == shared),
          ),
      isTrue,
    );
    final before = _rowsOffPage(storage, first.id);
    final saved = _withPage(
      held(),
      first.id,
      (page) => page.copyWith(agentData: [...page.agentData.skip(1)]),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    expect(_rowsOffPage(storage, first.id), before);
    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  test(
      'an item that takes an id another page holds is stored under an id of '
      'its own, and both read back', () async {
    await serve(_sample());
    final [first, second, ...] = held().pages;
    final taken = _stroke('only-on-the-first', from: 4);
    expect(
      await library.savePageOnScreen(
        _withPage(
          held(),
          first.id,
          (page) => page.copyWith(drawingData: [...page.drawingData, taken]),
        ),
      ),
      isA<LibraryWritten>(),
    );
    final before = _rowsOffPage(storage, second.id);
    final saved = _withPage(
      held(),
      second.id,
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke(taken.id, from: 9)],
      ),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    expect(_rowsOffPage(storage, second.id), before);
    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  test(
      'the map, the theme, the side and the settings saved with a page read '
      'back', () async {
    await serve(_sample());
    final page = held().pages[1];
    final saved = held().copyWith(
      pages: [
        for (final each in held().pages)
          each.id == page.id
              ? each.copyWith(
                  isAttack: !each.isAttack,
                  settings: each.settings.copyWith(agentSize: 44),
                )
              : each,
      ],
      mapData: MapValue.bind,
      clearThemeProfileId: true,
      clearThemeOverridePalette: true,
      lastEdited: DateTime.utc(2026, 12, 18, 9),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  test(
      'the summary listed after a page save is the summary of every row of '
      'the strategy, on screen and in the store', () async {
    await serve(_sample());
    final page = held().pages.last;
    final saved = _withPage(
      held(),
      page.id,
      (page) => page.copyWith(
        agentData: [...page.agentData.skip(1)],
        isAttack: !page.isAttack,
      ),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    final whole = summaryOfRows(_wholeRows(saved));
    expect(served.summaries.get(_id), whole);
    expect(store.summaryOf(_id), whole);
    expect(
      await store.rebuildSummary(_id),
      isA<NothingToSave<StrategySummary, CommitRefusal>>(),
    );
  });

  test('a save that changed another page as well is written whole', () async {
    await serve(_sample());
    final [first, second, ...] = held().pages;
    final saved = held().copyWith(
      pages: [
        first.copyWith(drawingData: [...first.drawingData, _stroke('one')]),
        second.copyWith(drawingData: [...second.drawingData, _stroke('two')]),
        ...held().pages.skip(2),
      ],
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  test(
      'after a save that failed, a page save still waiting behind it lands '
      'the whole strategy it showed', () async {
    await serve(_sample());
    final [first, second, ...] = held().pages;
    gate.hold();
    final failing = library.savePageOnScreen(
      _withPage(
        held(),
        first.id,
        (page) => page.copyWith(
          drawingData: [...page.drawingData, _stroke('in-the-failed-save')],
        ),
      ),
    );
    final behind = _withPage(
      held(),
      second.id,
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke('in-the-save-behind')],
      ),
    );
    final waiting = library.savePageOnScreen(behind);
    gate.failNext = true;
    gate.release();

    expect(await failing, isA<LibraryWriteFailed>());
    expect(await waiting, isA<LibraryWritten>());

    expect(strategyDifferences(behind, held()), isEmpty);
    expect(strategyDifferences(behind, await _readBack(store)), isEmpty);
  });

  test(
      'a page save asked for while the library is read again after a failed '
      'save lands the whole strategy it showed', () async {
    await serve(
      _sample(),
      beside: [_sample().copyWith(id: 'read-from-disk-again')],
    );
    final [first, second, ...] = held().pages;
    gate.hold();
    final commitsBefore = gate.commits;
    final failing = library.changePages(
      _withPage(
        held(),
        second.id,
        (page) => page.copyWith(
          drawingData: [...page.drawingData, _stroke('in-the-failed-save')],
        ),
      ),
    );
    while (gate.commits == commitsBefore) {
      await Future<void>.delayed(Duration.zero);
    }
    gate
      ..failNext = true
      ..holdReads()
      ..release();
    while (gate.readsWaiting == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final during = _withPage(
      held(),
      first.id,
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke('during-the-read')],
      ),
    );
    final asked = library.savePageOnScreen(during);
    gate.releaseReads();

    expect(await failing, isA<LibraryWriteFailed>());
    expect(await asked, isA<LibraryWritten>());

    expect(strategyDifferences(during, held()), isEmpty);
    expect(strategyDifferences(during, await _readBack(store)), isEmpty);
  });

  test(
      'a page save the store refuses because another page holds one of its '
      'ids is written whole instead', () async {
    await serve(_sample());
    final [first, second, ...] = held().pages;
    final behindItsBack = _withPage(
      held(),
      second.id,
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke('unseen')],
      ),
    );
    expect(
      await store.putStrategy(
        _wholeRows(behindItsBack),
        writtenAt: behindItsBack.versionNumber,
      ),
      isA<Saved<LibraryEdited, LibraryRefusal>>(),
    );
    final saved = _withPage(
      held(),
      first.id,
      (page) => page.copyWith(
        drawingData: [...page.drawingData, _stroke('unseen', from: 7)],
      ),
    );

    expect(
      await library.savePageOnScreen(saved),
      isA<LibraryWritten>(),
    );

    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
  });

  group('a change to the page list writes what changed and reads no more:', () {
    List<StrategyPage> placedInOrder(List<StrategyPage> pages) => [
          for (final (index, page) in pages.indexed)
            page.placed(sortIndex: index),
        ];

    Map<String, String> contentRows() => {
          for (final MapEntry(:key, :value)
              in storage.contents[strategyArea(_id)]!.entries)
            if (key.startsWith('content/')) key: value,
        };

    List<String> contentPut() => [
          for (final (area, key) in gate.puts)
            if (area == strategyArea(_id) && key.startsWith('content/')) key,
        ];

    Set<String> contentRead() => {
          for (final (area, prefix) in gate.listed)
            if (area == strategyArea(_id) && prefix.startsWith('content/'))
              prefix,
        };

    setUp(() async {
      await serve(_sample());
      await store.unload(_id);
      gate.listed.clear();
    });

    test('a reorder writes page rows only', () async {
      final before = contentRows();
      final saved = held().copyWith(
        pages: placedInOrder([...held().pages.reversed]),
      );

      expect(await library.changePages(saved), isA<LibraryWritten>());

      expect(contentPut(), isEmpty);
      expect(contentRead(), isEmpty);
      expect(contentRows(), before);
      expect(
        [
          for (final (area, key) in gate.puts)
            if (area == strategyArea(_id) && key.startsWith('page/')) key,
        ],
        hasLength(2),
      );
      expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
    });

    test('a rename writes that page\'s own row', () async {
      final renamed = held().pages[1];
      final saved = held().copyWith(
        pages: [
          for (final page in held().pages)
            page.id == renamed.id
                ? page.placed(name: 'Retake', isAutoNamed: false)
                : page,
        ],
      );

      expect(await library.changePages(saved), isA<LibraryWritten>());

      expect(
        [
          for (final (area, key) in gate.puts)
            if (area == strategyArea(_id)) key,
        ],
        ['page/${digestOf(renamed.id)}'],
      );
      expect(contentRead(), isEmpty);
      expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
    });

    test('settings changed on every page write the settings rows and no item',
        () async {
      final saved = held().copyWith(
        pages: [
          for (final page in held().pages)
            page.placed(settings: page.settings.copyWith(agentSize: 51)),
        ],
      );

      expect(await library.changePages(saved), isA<LibraryWritten>());

      expect(contentPut(), isEmpty);
      expect(contentRead(), isEmpty);
      expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
    });

    test(
        'a page added as a copy of the first writes its own items and '
        'leaves every other page\'s items as stored', () async {
      final before = contentRows();
      final source = held().pages.first;
      final added = source.copyWith(id: 'added-page', name: 'Added');
      final saved = held().copyWith(
        pages: placedInOrder([source, added, ...held().pages.skip(1)]),
      );

      expect(await library.changePages(saved), isA<LibraryWritten>());

      final ownContent = 'content/${digestOf('added-page')}/';
      expect(contentPut(), everyElement(startsWith(ownContent)));
      expect(contentPut(), isNotEmpty);
      expect(contentRead(), isEmpty);
      expect(
        {
          for (final MapEntry(:key, :value) in contentRows().entries)
            if (!key.startsWith(ownContent)) key: value,
        },
        before,
      );
      expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
      expect(store.summaryOf(_id), summaryOfRows(_wholeRows(saved)));
    });

    test(
        'a deleted page takes its own rows with it and leaves the others as '
        'stored', () async {
      final before = contentRows();
      final deleted = held().pages[1];
      final saved = held().copyWith(
        pages: placedInOrder([
          for (final page in held().pages)
            if (page.id != deleted.id) page,
        ]),
      );

      expect(await library.changePages(saved), isA<LibraryWritten>());

      final itsContent = 'content/${digestOf(deleted.id)}/';
      expect(contentPut(), isEmpty);
      expect(contentRead(), {itsContent});
      expect(
        contentRows(),
        {
          for (final MapEntry(:key, :value) in before.entries)
            if (!key.startsWith(itsContent)) key: value,
        },
      );
      expect(
        storage.contents[strategyArea(_id)]!.keys,
        isNot(contains('page/${digestOf(deleted.id)}')),
      );
      expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
      expect(store.summaryOf(_id), summaryOfRows(_wholeRows(saved)));
    });
  });

  test(
      'page saves mixed with reorders, added, deleted and renamed pages, over '
      'pages that share ids, always read back as the strategy last saved',
      () async {
    final random = Random(20261218);
    await serve(_sample());
    final spare = [
      for (var index = 0; index < 6; index++)
        generatedPage(
          id: 'spare-$index',
          sortIndex: 0,
          optionals: Optionals.set,
          isAttack: true,
          itemPrefix: 'spare-$index',
          lineups: sharedSpotLineups('spare-$index'),
        ),
    ];
    for (var step = 0; step < 240; step++) {
      final pages = held().pages;
      final page = pages[random.nextInt(pages.length)];
      final other = pages[random.nextInt(pages.length)];
      final donor = spare[random.nextInt(spare.length)];
      StrategyPage change(StrategyPage page) => switch (random.nextInt(8)) {
            0 => page.copyWith(
                drawingData: [...page.drawingData, _stroke('step-$step')],
              ),
            1 => page.copyWith(agentData: [...page.agentData.skip(1)]),
            2 => page.copyWith(
                drawingData: [...page.drawingData.reversed],
              ),
            3 => page.copyWith(
                agentData: [...page.agentData, ...other.agentData.take(1)],
              ),
            4 => page.copyWith(
                abilityData: [...donor.abilityData, ...page.abilityData],
              ),
            5 => page.copyWith(
                drawingData: [
                  for (final drawing in page.drawingData)
                    drawing is FreeDrawing
                        ? _stroke(drawing.id, from: step.toDouble())
                        : drawing,
                ],
              ),
            6 => page.copyWith(
                lineUpGraph: page.lineUpLinks.isEmpty
                    ? donor.lineUpGraph
                    : LineUpGraph.empty,
              ),
            _ => page.copyWith(
                textData: [...page.textData.skip(1), ...donor.textData],
                utilityData: [...page.utilityData.reversed],
              ),
          };
      List<StrategyPage> placed(List<StrategyPage> pages) => [
            for (final (index, page) in pages.indexed)
              page.placed(sortIndex: index),
          ];
      final saved = switch (random.nextInt(12)) {
        8 => held().copyWith(pages: placed([...pages]..shuffle(random))),
        9 => held().copyWith(
            pages: placed([
              ...pages,
              page.copyWith(id: 'added-$step', name: 'Added $step'),
            ]..shuffle(random)),
          ),
        10 when pages.length > 2 => held().copyWith(
            pages: placed([
              for (final each in pages)
                if (each.id != page.id) each,
            ]),
          ),
        11 => held().copyWith(
            pages: [
              for (final each in pages)
                each.id == page.id
                    ? each.placed(name: 'Renamed $step', isAutoNamed: false)
                    : each,
            ],
          ),
        _ => _withPage(held(), page.id, change),
      };
      final written = random.nextInt(5) == 0
          ? await library.changePages(saved)
          : await library.savePageOnScreen(saved);
      if (written is LibraryWriteFailed) {
        expect(strategyDifferences(held(), await _readBack(store)), isEmpty,
            reason: 'step $step, refused: ${written.error}');
        continue;
      }
      expect(
        strategyDifferences(saved, await _readBack(store)),
        isEmpty,
        reason: 'step $step',
      );
      expect(
        store.summaryOf(_id),
        summaryOfRows(_wholeRows(saved)),
        reason: 'step $step',
      );
    }
  });
}
