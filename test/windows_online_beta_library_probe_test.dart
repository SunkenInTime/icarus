import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/sqlite_storage.dart';
import 'package:path/path.dart' as path;

import 'library_rows/library_sources.dart';
import 'library_store/unit_harness.dart' show readEveryStrategyOf;

const smokeTestName = 'the Windows upgrade smoke probes the library';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final supportDirectory =
      Platform.environment['ICARUS_WINDOWS_SMOKE_SUPPORT_DIR'];
  final probePath = Platform.environment['ICARUS_WINDOWS_SMOKE_PROBE_PATH'];
  final expectedStrategyName =
      Platform.environment['ICARUS_WINDOWS_SMOKE_EXPECTED_STRATEGY_NAME'];
  final source = Platform.environment['ICARUS_WINDOWS_SMOKE_LIBRARY'] ?? 'hive';
  final isWindowsSmoke = supportDirectory != null &&
      probePath != null &&
      expectedStrategyName != null;

  test(
    smokeTestName,
    () async {
      final probe = switch (source) {
        'hive' => await probeHiveLibrary(
            supportDirectory!,
            expectedStrategyName: expectedStrategyName!,
          ),
        'store' => await probeStoreLibrary(
            supportDirectory!,
            expectedStrategyName: expectedStrategyName!,
          ),
        _ => throw ArgumentError.value(
            source,
            'ICARUS_WINDOWS_SMOKE_LIBRARY',
            'must be hive or store',
          ),
      };
      final outputFile = File(probePath!);
      await outputFile.parent.create(recursive: true);
      await outputFile.writeAsString(
        jsonEncode(probe.toJson()),
        flush: true,
      );
    },
    skip: isWindowsSmoke
        ? false
        : 'Only runs inside the disposable Windows upgrade smoke.',
  );

  _storeProbeCases();
}

final class LibraryProbeFailed implements Exception {
  const LibraryProbeFailed(this.message);

  final String message;

  @override
  String toString() => 'LibraryProbeFailed: $message';
}

final class LibraryProbe {
  const LibraryProbe({
    required this.source,
    required this.strategyNames,
    required this.storedVersions,
    required this.preservationInvariants,
    required this.canonicalCurrentState,
    this.migration,
  });

  final String source;
  final List<String> strategyNames;
  final List<int> storedVersions;
  final String preservationInvariants;
  final String canonicalCurrentState;
  final Map<String, Object?>? migration;

  Map<String, Object?> toJson() => {
        'source': source,
        'strategyCount': strategyNames.length,
        'strategyNames': strategyNames,
        'storedVersions': storedVersions,
        'preservationInvariants': preservationInvariants,
        'canonicalCurrentState': canonicalCurrentState,
        if (migration case final migration?) 'migration': migration,
      };
}

Future<LibraryProbe> probeHiveLibrary(
  String supportDirectory, {
  required String expectedStrategyName,
}) async {
  try {
    Hive.init(supportDirectory);
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    if (!Hive.isAdapterRegistered(200)) {
      throw const LibraryProbeFailed(
        'The production Color adapter must be registered before opening a '
        'historical strategy box.',
      );
    }
    final box = await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
    return await _probeOf(
      'hive',
      box.values.toList(growable: false),
      expectedStrategyName: expectedStrategyName,
    );
  } finally {
    await Hive.close();
  }
}

Future<LibraryProbe> probeStoreLibrary(
  String supportDirectory, {
  required String expectedStrategyName,
}) async {
  final file = libraryStoreFile(supportDirectory);
  if (!file.existsSync()) {
    throw LibraryProbeFailed(
      'The candidate build did not create its library store at ${file.path}.',
    );
  }
  final scratch = await Directory.systemTemp.createTemp('icarus-store-probe-');
  try {
    final copy = File(path.join(scratch.path, path.basename(file.path)));
    await file.copy(copy.path);
    final wal = File('${file.path}-wal');
    if (wal.existsSync()) await wal.copy('${copy.path}-wal');

    final engine = SqliteEngine(copy.path);
    try {
      final store = switch (await LibraryStore.open(
        engine,
        canRead: appCanRead,
      )) {
        StoreOpened(:final store) => store,
        StoreNotOpened(:final problem) => throw LibraryProbeFailed(
            'The candidate library store did not open: $problem',
          ),
      };
      try {
        final record = switch (store.migration) {
          final MigrationFinished finished => finished,
          final other => throw LibraryProbeFailed(
              'The candidate did not finish copying the Hive library into '
              'the store: $other',
            ),
        };
        final leftBehind = [...record.strategies, ...record.folders];
        if (leftBehind.isNotEmpty) {
          throw LibraryProbeFailed(
            'The copy into the store left records behind: '
            '${[
              for (final left in leftBehind)
                '${left.publicId} (${left.name}): ${left.reason}'
            ].join('; ')}',
          );
        }
        final library = switch (await StoreLibrary.load(store, lost: (_) {})) {
          StoreLibraryLoaded(:final library) => library,
          StoreLibraryNotLoaded(:final why) => throw LibraryProbeFailed(
              'The candidate library store could not be read: $why',
            ),
        };
        await readEveryStrategyOf(library);
        return await _probeOf(
          'store',
          library.strategies.values.toList(growable: false),
          expectedStrategyName: expectedStrategyName,
          migration: {
            'startedAt': record.startedAt.toIso8601String(),
            'finishedAt': record.finishedAt.toIso8601String(),
            'strategiesLeftBehind': record.strategies.length,
            'foldersLeftBehind': record.folders.length,
          },
        );
      } finally {
        await store.close();
      }
    } finally {
      await engine.close();
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}

Future<LibraryProbe> _probeOf(
  String source,
  List<StrategyData> stored, {
  required String expectedStrategyName,
  Map<String, Object?>? migration,
}) async {
  final strategies = [
    for (final strategy in stored) pagesInTheirShownOrder(strategy),
  ]..sort((left, right) => left.id.compareTo(right.id));
  if (strategies.isEmpty) {
    throw LibraryProbeFailed('The $source library holds no strategies.');
  }
  if (!strategies.any((strategy) => strategy.name == expectedStrategyName)) {
    throw LibraryProbeFailed(
      'The $source library does not hold "$expectedStrategyName"; it holds '
      '${strategies.map((strategy) => '"${strategy.name}"').join(', ')}.',
    );
  }
  for (final strategy in strategies) {
    if (strategy.pages.isEmpty) {
      throw LibraryProbeFailed(
        'The strategy "${strategy.name}" in the $source library has no pages.',
      );
    }
  }

  final canonicalStrategies = <Map<String, Object?>>[];
  for (final strategy in strategies) {
    final current = await StrategyMigrator.migrateLegacyData(strategy);
    canonicalStrategies.add({
      'id': current.id,
      'name': current.name,
      'map': current.mapData.name,
      'folderID': current.folderID,
      'themeProfileId': current.themeProfileId,
      'themeOverridePalette': current.themeOverridePalette?.toJson(),
      'pages': current.pages
          .map((page) => page.toJson(current.id))
          .toList(growable: false),
    });
  }

  return LibraryProbe(
    source: source,
    strategyNames: [for (final strategy in strategies) strategy.name],
    storedVersions: [for (final strategy in strategies) strategy.versionNumber],
    preservationInvariants: jsonEncode({
      'strategies': [
        for (final strategy in strategies) _invariantsOf(strategy),
      ],
    }),
    canonicalCurrentState: jsonEncode({'strategies': canonicalStrategies}),
    migration: migration,
  );
}

List<String> _ids(Iterable<dynamic> items) =>
    [for (final item in items) item.id as String];

Map<String, Object?> _invariantsOf(StrategyData strategy) => {
      'id': strategy.id,
      'name': strategy.name,
      'map': strategy.mapData.name,
      'folderID': strategy.folderID,
      'pages': [
        for (final page in strategy.pages)
          {
            'id': page.id,
            'sortIndex': page.sortIndex,
            'name': page.name,
            'isAttack': page.isAttack,
            'drawingIDs': _ids(page.drawingData),
            'agentIDs': _ids(page.agentData),
            'abilityIDs': _ids(page.abilityData),
            'textIDs': _ids(page.textData),
            'imageIDs': _ids(page.imageData),
            'utilityIDs': _ids(page.utilityData),
            'lineups': [
              for (final group in page.lineUpGroups)
                {
                  'id': group.id,
                  'agentID': group.agent.id,
                  'items': [
                    for (final item in group.items)
                      {
                        'id': item.id,
                        'abilityID': item.ability.id,
                        'imageIDs': _ids(item.images),
                      },
                  ],
                },
            ],
          },
      ],
    };

const _fixtureName = 'base-test-v35';

final class _Library {
  _Library(this.supportDirectory);

  final Directory supportDirectory;

  String get dir => supportDirectory.path;

  Future<T> withStore<T>(Future<T> Function(LibraryStore store) use) async {
    final file = libraryStoreFile(dir);
    await file.parent.create(recursive: true);
    final engine = SqliteEngine(file.path);
    try {
      final store =
          switch (await LibraryStore.open(engine, canRead: appCanRead)) {
        StoreOpened(:final store) => store,
        StoreNotOpened(:final problem) => throw StateError('$problem'),
      };
      try {
        return await use(store);
      } finally {
        await store.close();
      }
    } finally {
      await engine.close();
    }
  }
}

Future<List<StrategyData>> _importFixtures(List<String> names) async {
  final staging = await Directory.systemTemp.createTemp('icarus-probe-ica-');
  try {
    final files = [
      for (final (index, name) in names.indexed)
        File('${staging.path}/$index/$name.ica'),
    ];
    for (final (index, file) in files.indexed) {
      await file.parent.create(recursive: true);
      await File(_fixtureSources[names[index]]!).copy(file.path);
    }
    return await importIcaFiles(files);
  } finally {
    await staging.delete(recursive: true);
  }
}

const _fixtureSources = {
  _fixtureName: 'base-test.ica',
  'base-test-v43': 'test/fixtures/strategy_integrity/base-test-v43.ica',
  'canvas-compatibility-v97':
      'test/fixtures/strategy_integrity/canvas-compatibility-v97.ica',
};

Future<_Library> _publicLibrary(List<StrategyData> strategies) async {
  final support = await Directory.systemTemp.createTemp('icarus-probe-lib-');
  Hive.init(support.path);
  if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
  final box = await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
  await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
  for (final strategy in strategies) {
    await box.put(strategy.id, strategy);
  }
  await Hive.close();
  return _Library(support);
}

Future<void> _copyIntoStore(_Library library) async {
  Hive.init(library.dir);
  try {
    final strategies =
        await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
    final folders = await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
    final migration = await library.withStore(
      (store) => migrateLibraryIntoStore(
        store,
        strategies: strategies.values.toList(),
        folders: folders.values.toList(),
      ),
    );
    expect(migration, isA<MigrationFinishedNow>());
  } finally {
    await Hive.close();
  }
}

Future<void> _rewrite(
  LibraryStore store,
  bool Function(StrategyData strategy) where,
  StrategyData Function(StrategyData strategy) change,
) async {
  final library = switch (await StoreLibrary.load(store, lost: (_) {})) {
    StoreLibraryLoaded(:final library) => library,
    StoreLibraryNotLoaded(:final why) => throw StateError(why),
  };
  await readEveryStrategyOf(library);
  final strategy = library.strategies.values.firstWhere(where);
  final rows = switch (strategyToRows(change(strategy))) {
    StrategyRowsMade(:final rows) => rows,
    final refused => throw StateError('$refused'),
  };
  expect(
    await store.putStrategy(rows, writtenAt: Settings.versionNumber),
    isA<Saved>(),
  );
}

Future<void> _remove(LibraryStore store, String name) async {
  final id = switch (store.library) {
    LibraryOpen(:final list) =>
      list.strategies.singleWhere((summary) => summary.name == name).publicId,
    LibraryShut(:final failure) => throw StateError('$failure'),
  };
  expect(await store.editLibrary([RemoveStrategy(id)]), isA<Saved>());
}

bool _hasAgents(StrategyData strategy) =>
    strategy.pages.any((page) => page.agentData.isNotEmpty);

void _storeProbeCases() {
  group('the store probe against a migrated SQLite store', () {
    final names = _fixtureSources.keys.toList()..sort();
    late _Library library;
    late LibraryProbe hive;

    setUpAll(() => appProviderContainer = ProviderContainer());
    tearDownAll(() => appProviderContainer.dispose());

    setUp(() async {
      library = await _publicLibrary(await _importFixtures(names));
      hive = await probeHiveLibrary(
        library.dir,
        expectedStrategyName: _fixtureName,
      );
      await _copyIntoStore(library);
    });

    tearDown(() async {
      await Hive.close();
      await library.supportDirectory.delete(recursive: true);
    });

    Future<LibraryProbe> store() =>
        probeStoreLibrary(library.dir, expectedStrategyName: _fixtureName);

    void expectChanged(LibraryProbe read) {
      expect(read.preservationInvariants, isNot(hive.preservationInvariants));
      expect(read.canonicalCurrentState, isNot(hive.canonicalCurrentState));
    }

    test('reads the historical fixtures back the same as the Hive library',
        () async {
      final read = await store();
      expect([...read.strategyNames]..sort(), names);
      expect(read.preservationInvariants, hive.preservationInvariants);
      expect(read.canonicalCurrentState, hive.canonicalCurrentState);
      expect(read.migration, containsPair('strategiesLeftBehind', 0));
      expect(read.storedVersions, everyElement(Settings.versionNumber));
    });

    test('leaves the store file as it found it', () async {
      final file = libraryStoreFile(library.dir);
      final before = await file.readAsBytes();
      await store();
      expect(await file.readAsBytes(), before);
    });

    test('fails when the store was never created', () async {
      await libraryStoreFile(library.dir).parent.delete(recursive: true);
      await expectLater(store(), throwsA(isA<LibraryProbeFailed>()));
    });

    test('fails when the fixture strategy is missing', () async {
      await library.withStore((store) => _remove(store, _fixtureName));
      await expectLater(store(), throwsA(isA<LibraryProbeFailed>()));
    });

    test('tells another missing strategy apart', () async {
      await library.withStore(
        (store) => _remove(store, 'canvas-compatibility-v97'),
      );
      expectChanged(await store());
    });

    test('tells a missing page apart', () async {
      await library.withStore(
        (store) => _rewrite(
          store,
          (strategy) => strategy.pages.length > 1,
          (strategy) => strategy.copyWith(
            pages: strategy.pages.sublist(0, strategy.pages.length - 1),
          ),
        ),
      );
      expectChanged(await store());
    });

    test('tells a missing item apart', () async {
      await library.withStore(
        (store) => _rewrite(store, _hasAgents, (strategy) {
          final at = strategy.pages.indexWhere((p) => p.agentData.isNotEmpty);
          final page = strategy.pages[at];
          return strategy.copyWith(pages: [
            for (final (index, each) in strategy.pages.indexed)
              index == at
                  ? page.copyWith(agentData: page.agentData.sublist(1))
                  : each,
          ]);
        }),
      );
      expectChanged(await store());
    });

    test('tells a moved item apart from the one the public build saved',
        () async {
      await library.withStore(
        (store) => _rewrite(store, _hasAgents, (strategy) {
          final agent = strategy.pages
              .firstWhere((page) => page.agentData.isNotEmpty)
              .agentData
              .first;
          agent.position += const Offset(7, 3);
          return strategy;
        }),
      );
      final read = await store();
      expect(read.preservationInvariants, hive.preservationInvariants,
          reason: 'A moved item keeps its identity and place in the order.');
      expect(read.canonicalCurrentState, isNot(hive.canonicalCurrentState));
    });
  });
}
