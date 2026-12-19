import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/library_rows/strategy_comparison.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/library_store/stored_strategy.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';

const _id = 'strategy-set';
const _trashed = 'page-attack';
final _deletedAt = DateTime.utc(2026, 12, 18, 9);
var _now = _deletedAt;

StrategyData _sample() => generatedStrategy(Optionals.set)..folderID = null;

StrategyRowSet _rowsOf(StrategyData strategy) =>
    switch (strategyToRows(strategy)) {
      StrategyRowsMade(:final rows) => rows,
      StrategyRowsRefused(:final problems) => fail('$problems'),
    };

Future<LibraryStore> _open(MemoryStorage storage) async =>
    switch (await LibraryStore.open(
      MemoryEngine(storage),
      canRead: appCanRead,
      clock: () => _now,
      writesAt: Settings.versionNumber,
    )) {
      StoreOpened(:final store) => store,
      StoreNotOpened(:final problem) => fail('$problem'),
    };

Map<String, String> _rowsOn(MemoryStorage storage, String pageId) => {
      for (final MapEntry(:key, :value)
          in storage.contents[strategyArea(_id)]!.entries)
        if (key.contains(digestOf(pageId))) key: value,
    };

Future<StrategyData> _readBack(LibraryStore store) async =>
    switch (await readStoredRows(store, _id)) {
      StoredRowsRead(:final rows) => switch (strategyOfRows(rows)) {
          StoredAsData(:final strategy) => strategy,
          final other => fail('the rows read as $other'),
        },
      StoredRowsNot(:final stored) => fail('the strategy reads as $stored'),
    };

FreeDrawing _stroke(String id) => FreeDrawing(
      id: id,
      color: const Color(0xFFFFFFFF),
      isDotted: false,
      hasArrow: false,
      listOfPoints: const [Offset(1, 2), Offset(3, 4), Offset(5, 6)],
    );

StrategyPage _pageOf(StrategyData strategy, String id) =>
    strategy.pages.firstWhere((page) => page.id == id);

Iterable<StrategyDifference> _differencesFromTheSample(
  StrategyData read,
  Iterable<String> pageIds,
) =>
    strategyDifferences(
      _sample().copyWith(
        pages: [
          for (final id in pageIds)
            _pageOf(_sample(), id).copyWith(
              name: _pageOf(read, id).name,
              sortIndex: _pageOf(read, id).sortIndex,
            ),
        ],
        lastEdited: read.lastEdited,
        createdAt: read.createdAt,
      ),
      read.copyWith(pages: [for (final id in pageIds) _pageOf(read, id)]),
    ).where((difference) => difference.kind != DifferenceKind.boundingBoxFilled);

void main() {
  late MemoryStorage storage;
  late LibraryStore store;
  late StoreLibrary served;
  const library = LocalLibrary();

  Future<void> serve() async {
    served = switch (await StoreLibrary.load(store, lost: (why) => fail(why))) {
      StoreLibraryLoaded(:final library) => library,
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    LocalLibrary.source = LibraryInStore(served);
  }

  Future<void> storeWithThePageTrashed() async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    storage = MemoryStorage();
    store = await _open(storage);
    addTearDown(store.close);
    await migrateLibraryIntoStore(store, strategies: [_sample()], folders: []);
    expect(
      await store.commit(
        _id,
        const PageDeleteOp(
          opId: 'trash-the-first-page',
          pagePublicId: _trashed,
          expectedStrategyRevision: 1,
        ),
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
    await store.unload(_id);
  }

  Future<void> expectRestoredAsItWas() async {
    await store.unload(_id);
    final header = switch (await store.readStrategy(_id)) {
      Found(:final value) => value.strategy as ReadableStrategy,
      final other => fail('$other'),
    };
    expect(header.revision, greaterThan(0));
    expect(
      await store.commit(
        _id,
        const PageRestoreOp(opId: 'restore', pagePublicId: _trashed),
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
    final back = await _readBack(store);
    expect(back.pages.map((page) => page.id), contains(_trashed));
    expect(_differencesFromTheSample(back, [_trashed]), isEmpty);
  }

  setUp(() => _now = _deletedAt);
  tearDown(() => LocalLibrary.source = const NoLocalLibrary());

  test(
      'a strategy with a page in the trash opens as its other pages, a page '
      'of it saves, and the trashed page is still there, as it was', () async {
    await storeWithThePageTrashed();
    final inTrash = _rowsOn(storage, _trashed);
    expect(inTrash.length, greaterThan(5));
    await serve();

    final opened = (await library.readStrategy(_id))!;

    expect(
      opened.pages.map((page) => page.id),
      ['page-defense', 'page-duplicated'],
    );
    expect(
      _differencesFromTheSample(opened, ['page-defense', 'page-duplicated']),
      isEmpty,
    );
    final shared = _pageOf(_sample(), _trashed).agentData.first.id;
    expect(
      opened.pages.every(
        (page) => page.agentData.any((agent) => agent.id == shared),
      ),
      isTrue,
    );

    final saved = opened.copyWith(
      pages: [
        for (final page in opened.pages)
          page.id == 'page-defense'
              ? page.copyWith(
                  drawingData: [...page.drawingData, _stroke('a-new-stroke')],
                )
              : page,
      ],
      lastEdited: _deletedAt.add(const Duration(minutes: 5)),
    );
    expect(await library.savePageOnScreen(saved), isA<LibraryWritten>());

    expect(_rowsOn(storage, _trashed), inTrash);
    expect(strategyDifferences(saved, await _readBack(store)), isEmpty);
    expect(served.summaries.get(_id), store.summaryOf(_id));
    expect(
      await store.rebuildSummary(_id),
      isA<NothingToSave<StrategySummary, CommitRefusal>>(),
    );
    await expectRestoredAsItWas();
  });

  test(
      'a strategy written by the version before, with a page in the trash, '
      'takes no op until it is saved; saved whole at this version, it keeps '
      'the trashed page', () async {
    await storeWithThePageTrashed();
    final inTrash = _rowsOn(storage, _trashed);
    await store.close();
    final area = strategyArea(_id);
    storage = MemoryStorage({
      ...storage.contents,
      area: {
        ...storage.contents[area]!,
        'written': '${Settings.versionNumber - 1}',
      },
    });
    store = await _open(storage);
    addTearDown(store.close);
    await serve();

    final opened = (await library.readStrategy(_id))!;
    expect(opened.versionNumber, Settings.versionNumber);
    expect(
      await store.commit(
        _id,
        const PageRestoreOp(opId: 'too-early', pagePublicId: _trashed),
      ),
      isA<Refused<Committed, CommitRefusal>>().having(
        (refused) => refused.reason,
        'reason',
        isA<WrittenAtAnotherVersion>(),
      ),
    );

    expect(await library.replaceAfterMigration(opened), isA<LibraryWritten>());

    expect(
      storage.contents[area]!['written'],
      '${Settings.versionNumber}',
    );
    expect(_rowsOn(storage, _trashed), inTrash);
    expect(strategyDifferences(opened, await _readBack(store)), isEmpty);
    expect(served.summaries.get(_id), store.summaryOf(_id));
    await expectRestoredAsItWas();
  });

  test(
      'a whole read that listed a trashed page just before the purge removed '
      'it reads the strategy without that page', () async {
    await storeWithThePageTrashed();
    _now = _deletedAt.add(pageTrashRetention);

    final reading = readStoredRows(store, _id);
    final purging = store.purgeExpiredTrash();

    expect(await purging, isA<Saved<int, Never>>());
    final rows = switch (await reading) {
      StoredRowsRead(:final rows) => rows,
      StoredRowsNot(:final stored) => fail('the strategy reads as $stored'),
    };
    expect(
      rows.pages.map((page) => page.publicId),
      unorderedEquals(['page-defense', 'page-duplicated']),
    );
    expect(rows.settings.map((row) => row.pagePublicId), hasLength(2));
    expect(strategyOfRows(rows), isA<StoredAsData>());
    expect(_rowsOn(storage, _trashed), isEmpty);
  });

  test(
      'a local page stays in the trash for as long as the server keeps a '
      'cloud page', () {
    final server = File('convex/lib/entities.ts').readAsStringSync();
    final kept = RegExp(r'export const TRASH_RETENTION_MS = ([0-9 *]+);')
        .firstMatch(server)![1]!
        .split('*')
        .map((factor) => int.parse(factor.trim()))
        .reduce((product, factor) => product * factor);

    expect(
      server,
      contains('export const PAGE_TRASH_RETENTION_MS = TRASH_RETENTION_MS;'),
    );
    expect(pageTrashRetention.inMilliseconds, kept);
  });

  test(
      'a row marked deleted that is not a trashed page still makes the '
      'strategy unreadable', () async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    storage = MemoryStorage();
    store = await _open(storage);
    addTearDown(store.close);
    final rows = _rowsOf(_sample());
    final gone = rows.elements.whereType<LiveElement>().first;
    expect(
      await store.putStrategy(
        rows.withRows([
          DeletedElement(
            publicId: gone.publicId,
            pagePublicId: gone.pagePublicId,
            payload: gone.payload,
            sortIndex: gone.sortIndex,
            revision: 2,
          ),
        ]),
        writtenAt: Settings.versionNumber,
      ),
      isA<Saved<LibraryEdited, LibraryRefusal>>(),
    );

    final read = switch (await readStoredRows(store, _id)) {
      StoredRowsRead(:final rows) => strategyOfRows(rows),
      StoredRowsNot(:final stored) => stored,
    };
    expect(
      read,
      isA<StoredUnreadable>().having(
        (unreadable) => unreadable.problems,
        'problems',
        ['not in the strategy: ${gone.key}'],
      ),
    );
  });
}
