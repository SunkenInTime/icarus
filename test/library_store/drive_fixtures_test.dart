import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/library_store/hive_library.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/sqlite_storage.dart';

import '../library_rows/generated_strategies.dart';
import 'aged_summaries.dart';
import 'hive_scratch.dart';
import 'unit_harness.dart';

final _resultsToMakeNewer = Platform.environment['ICARUS_NEWER_RESULTS_STORE'];
final _storeToAge = Platform.environment['ICARUS_AGE_STORE'];
final _agedStoreOut = Platform.environment['ICARUS_AGED_STORE_FIXTURE'];
final _leftBehindOut = Platform.environment['ICARUS_LEFT_BEHIND_FIXTURE'];
final _sixtyDrawingsOut =
    Platform.environment['ICARUS_SIXTY_DRAWINGS_FIXTURE'];
final _acceptanceLibraryOut =
    Platform.environment['ICARUS_ACCEPTANCE_LIBRARY_FIXTURE'];
final _storeHoldsOut =
    Platform.environment['ICARUS_STORE_HOLDS_LIBRARY_FIXTURE'];
final _styledFoldersOut =
    Platform.environment['ICARUS_STYLED_FOLDERS_FIXTURE'];

final _switchWindowOut = Platform.environment['ICARUS_SWITCH_WINDOW_FIXTURE'];

const newerBuildId = 'fixture-newer-build';

Future<void> writeLeftBehindFixture(Directory out) async {
  final bare = generatedStrategy(Optionals.unset).copyWith(
    pages: [
      for (final page in generatedStrategy(Optionals.unset).pages)
        page.copyWith(drawingData: const []),
    ],
  );
  final folder = Folder(
    name: 'Retakes',
    id: 'fixture-folder',
    dateCreated: DateTime.utc(2026, 2, 1),
  );
  final newer = bare.copyWith(
    id: newerBuildId,
    name: 'From a newer build',
    versionNumber: Settings.versionNumber + 1,
  );
  await openScratchHive(
    out,
    strategies: [
      bare.copyWith(
        id: 'fixture-moved-in-folder',
        name: 'Moved in a folder',
        folderID: folder.id,
      ),
      bare.copyWith(id: 'fixture-moved', name: 'Moved'),
      newer,
    ],
    folders: [folder],
  );
  await Hive.close();
  expect(strategyToRows(strategyAsHiveHoldsIt(newer)), isA<StrategyRowsRefused>());
}

Future<void> writeStyledFoldersFixture(Directory out) async {
  final outer = Folder(
    name: 'Outer',
    id: 'fixture-outer',
    dateCreated: DateTime.utc(2026, 2, 1),
    iconId: FolderIconRegistry.controllerRoleId,
    color: FolderColor.custom,
    customColor: const Color(0xFF3B82F6),
  );
  final inner = Folder(
    name: 'Inner',
    id: 'fixture-inner',
    dateCreated: DateTime.utc(2026, 2, 2),
    iconId: FolderIconRegistry.premierModeId,
    color: FolderColor.green,
    parentID: outer.id,
  );
  await openScratchHive(
    out,
    strategies: [
      for (final (id, name, folder) in [
        ('fixture-top', 'Top plan', null),
        ('fixture-in-outer', 'Outer plan', outer.id),
        ('fixture-in-inner', 'Inner plan', inner.id),
      ])
        generatedStrategy(Optionals.unset)
            .copyWith(id: id, name: name, folderID: folder),
    ],
    folders: [outer, inner],
  );
  await Hive.close();
}

StrategyPage _pageOfAbout(int items, {required String id, required int index}) {
  final parts = <StrategyPage>[];
  var held = 0;
  while (held < items) {
    final part = generatedPage(
      id: '$id-part-${parts.length}',
      sortIndex: index,
      optionals: Optionals.set,
      isAttack: true,
      itemPrefix: '$id-${parts.length}',
    );
    parts.add(part);
    held += part.agentData.length +
        part.abilityData.length +
        part.drawingData.length +
        part.textData.length +
        part.utilityData.length;
  }
  return parts.first.copyWith(
    id: id,
    agentData: [for (final part in parts) ...part.agentData],
    abilityData: [for (final part in parts) ...part.abilityData],
    drawingData: [for (final part in parts) ...part.drawingData],
    textData: [for (final part in parts) ...part.textData],
    utilityData: [for (final part in parts) ...part.utilityData],
    imageData: const [],
    lineUpGraph: LineUpGraph.empty,
  );
}

Future<void> writeSwitchWindowFixture(Directory out) async {
  await openScratchHive(
    out,
    strategies: [
      for (final (items, name) in [
        (300, 'Three hundred items'),
        (3000, 'Three thousand items'),
      ])
        generatedStrategy(Optionals.unset).copyWith(
          id: 'fixture-switch-$items',
          name: name,
          pages: [
            for (final index in [0, 1])
              _pageOfAbout(items, id: 'switch-$items-p$index', index: index),
          ],
        ),
    ],
  );
  await Hive.close();
}

Future<void> writeStoreHoldsLibraryFixture(Directory out) async {
  await writeLeftBehindFixture(out);
  final file = libraryStoreFile(out.path);
  file.parent.createSync(recursive: true);
  final engine = SqliteEngine(file.path);
  final store = switch (await LibraryStore.open(engine, canRead: appCanRead)) {
    StoreOpened(:final store) => store,
    StoreNotOpened(:final problem) => fail('$problem'),
  };
  expect(
    await store.editLibrary([
      PutFolder(ReadableFolder(
        publicId: 'fixture-already-here',
        name: 'Already here',
        createdAt: DateTime.utc(2026, 2, 1),
      )),
    ]),
    isA<Saved<LibraryEdited, Object>>(),
  );
  await store.close();
  await engine.close();
}

Future<void> writeAgedStoreFixture(Directory out) async {
  final strategies = [
    for (var index = 0; index < 3; index++)
      generatedStrategy(Optionals.unset)
          .copyWith(id: 'aged-$index', name: 'Aged $index'),
  ];
  await openScratchHive(out, strategies: strategies);
  await Hive.close();
  final file = libraryStoreFile(out.path);
  file.parent.createSync(recursive: true);
  final engine = SqliteEngine(file.path);
  final store = switch (await LibraryStore.open(engine, canRead: appCanRead)) {
    StoreOpened(:final store) => store,
    StoreNotOpened(:final problem) => fail('$problem'),
  };
  expect(
    await migrateLibraryIntoStore(
      store,
      strategies: strategies,
      folders: const [],
    ),
    isA<MigrationFinishedNow>(),
  );
  await store.close();
  expect(await ageSummaries(engine), strategies.length);
  await engine.close();
}

Future<void> writeSixtyDrawingsFixture(Directory out) async {
  final parts = [
    for (var index = 0; index < 40; index++)
      generatedPage(
        id: 'part-$index',
        sortIndex: index,
        optionals: Optionals.set,
        isAttack: true,
        itemPrefix: 'sixty-$index',
      ),
  ];
  final page = parts.first.copyWith(
    drawingData: [
      for (final part in parts) ...part.drawingData,
    ].take(60).toList(),
    agentData: [for (final part in parts.take(3)) ...part.agentData],
    abilityData: [for (final part in parts.take(3)) ...part.abilityData],
    imageData: const [],
  );
  final strategy = generatedStrategy(Optionals.unset).copyWith(
    id: 'fixture-sixty-drawings',
    name: 'Sixty drawings',
    pages: [page],
  );
  await openScratchHive(out, strategies: [strategy]);
  await Hive.close();
}

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

Future<void> writeAcceptanceLibraryFixture(Directory out) async {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProvider, (_) async => out.path);
  final folders = [
    for (var index = 0; index < 6; index++)
      Folder(
        name: 'Folder ${index + 1}',
        id: 'acceptance-folder-$index',
        dateCreated: DateTime.utc(2026, 2, 1),
      ),
  ];
  await openScratchHive(
    out,
    folders: folders,
    strategies: [
      for (var index = 0; index < 100; index++)
        generatedStrategy(index.isEven ? Optionals.set : Optionals.unset)
            .copyWith(
          id: 'acceptance-$index',
          name: 'Generated ${index.toString().padLeft(3, '0')}',
          folderID: index % 3 == 0 ? folders[index % folders.length].id : null,
        ),
    ],
  );
  await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
  await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
  await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
  await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
  await MapThemeProfilesProvider.bootstrap();
  appProviderContainer = ProviderContainer();
  final container = ProviderContainer(
    overrides: [authProvider.overrideWith(_SignedOut.new)],
  );
  try {
    await useStoreLibrary();
    final imported = await StrategyImportExportService(container)
        .loadFromFilePath(
      'test/fixtures/strategy_integrity/canvas-compatibility-v97.ica',
    );
    expect(imported.issues, isEmpty);
    final strategies = Hive.box<StrategyData>(HiveBoxNames.strategiesBox);
    for (final strategy in storedStrategies.values) {
      await strategies.put(strategy.id, strategy);
    }
    expect(storedStrategies.values, hasLength(1));
  } finally {
    await closeStoreLibraries();
    container.dispose();
    appProviderContainer.dispose();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'writes the library the acceptance set starts its library scripts on: '
    'a hundred generated strategies in and out of folders, and the canvas '
    'compatibility strategy imported',
    () async {
      final out = Directory(_acceptanceLibraryOut!)
        ..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeAcceptanceLibraryFixture(out);
    },
    skip: _acceptanceLibraryOut == null
        ? 'set ICARUS_ACCEPTANCE_LIBRARY_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes a library of one strategy whose page holds sixty drawings',
    () async {
      final out = Directory(_sixtyDrawingsOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeSixtyDrawingsFixture(out);
    },
    skip: _sixtyDrawingsOut == null
        ? 'set ICARUS_SIXTY_DRAWINGS_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes a library of two strategies and a folder that move into the store, '
    'and one from a newer build that stays behind',
    () async {
      final out = Directory(_leftBehindOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeLeftBehindFixture(out);
    },
    skip: _leftBehindOut == null
        ? 'set ICARUS_LEFT_BEHIND_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes that library beside a store that already holds a folder and has '
    'no record of a copy',
    () async {
      final out = Directory(_storeHoldsOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeStoreHoldsLibraryFixture(out);
    },
    skip: _storeHoldsOut == null
        ? 'set ICARUS_STORE_HOLDS_LIBRARY_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes a library of a styled folder holding a styled folder, with a '
    'strategy at the top level and one in each folder',
    () async {
      final out = Directory(_styledFoldersOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeStyledFoldersFixture(out);
    },
    skip: _styledFoldersOut == null
        ? 'set ICARUS_STYLED_FOLDERS_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes a library of two strategies of two pages each, one of about 300 '
    'items a page and one of about 3,000',
    () async {
      final out = Directory(_switchWindowOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeSwitchWindowFixture(out);
    },
    skip: _switchWindowOut == null
        ? 'set ICARUS_SWITCH_WINDOW_FIXTURE to a new folder'
        : false,
  );

  test(
    'writes the stored page list results of every cloud strategy in a store '
    'as a newer build would, in a shape this build cannot read',
    () async {
      final engine = SqliteEngine(_resultsToMakeNewer!);
      final changed = await resultsAsANewerBuildWroteThem(engine);
      await engine.close();
      expect(changed, greaterThan(0));
      debugPrint('made $changed stored results newer in $_resultsToMakeNewer');
    },
    skip: _resultsToMakeNewer == null
        ? 'set ICARUS_NEWER_RESULTS_STORE to a scratch copy of a library store'
        : false,
  );

  test(
    'ages every summary in a store to the version the build before wrote',
    () async {
      final engine = SqliteEngine(_storeToAge!);
      final aged = await ageSummaries(engine);
      await engine.close();
      expect(aged, greaterThan(0));
      debugPrint('aged $aged summaries in $_storeToAge');
    },
    skip: _storeToAge == null
        ? 'set ICARUS_AGE_STORE to a scratch copy of a library store'
        : false,
  );

  test(
    'writes a library already moved into a store whose summaries the build '
    'before wrote',
    () async {
      final out = Directory(_agedStoreOut!)..createSync(recursive: true);
      expect(out.listSync(), isEmpty, reason: 'give the fixture a new folder');
      await writeAgedStoreFixture(out);
    },
    skip: _agedStoreOut == null
        ? 'set ICARUS_AGED_STORE_FIXTURE to a new folder'
        : false,
  );
}
