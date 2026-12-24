import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/color_library_provider.dart';
import 'package:icarus/providers/favorite_agents_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/archive_manifest.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/export_zip.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/widgets/ica_drop_target.dart';
import 'package:path/path.dart' as path;
import 'library_store/unit_harness.dart'
    show closeStoreLibraries, storedFolders, storedStrategies, useStoreLibrary;

bool _adaptersRegistered = false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    appProviderContainer = ProviderContainer();
  });

  tearDownAll(() {
    appProviderContainer.dispose();
  });

  late Directory tempDir;
  late ProviderContainer container;

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-folder-import-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => tempDir.path);
    Hive.init(tempDir.path);
    if (!_adaptersRegistered) {
      registerIcarusAdapters(Hive);
      _adaptersRegistered = true;
    }
    await useStoreLibrary();
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOut.new)],
    );
    await MapThemeProfilesProvider.bootstrap();
  });

  tearDown(() async {
    container.dispose();
    await closeStoreLibraries();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('dropped real folder with nested .ica preserves hierarchy', () async {
    final currentFolder = await _createCurrentFolder(
      container,
      name: 'Current',
    );
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Team Strats'))
            .create(recursive: true);
    final childDir =
        await Directory(path.join(sourceRoot.path, 'Retakes')).create();

    await _writeStrategyFile(File(path.join(sourceRoot.path, 'default.ica')));
    await _writeStrategyFile(File(path.join(childDir.path, 'a-site.ica')));

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 2);
    expect(result.foldersCreated, 2);
    expect(result.issues, isEmpty);

    final importedRoot = _folderByName('Team Strats');
    final importedChild = _folderByName('Retakes');
    expect(importedRoot.parentID, currentFolder.id);
    expect(importedChild.parentID, importedRoot.id);

    final defaultStrategy = _strategyByName('default');
    final aSiteStrategy = _strategyByName('a-site');
    expect(defaultStrategy.folderID, importedRoot.id);
    expect(aSiteStrategy.folderID, importedChild.id);
  });

  test('dropped real folder with empty subfolders preserves them', () async {
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Utility Pack'))
            .create(recursive: true);
    final emptyChild =
        await Directory(path.join(sourceRoot.path, 'No Lineups')).create();
    final emptyGrandchild =
        await Directory(path.join(emptyChild.path, 'Deep Empty')).create();

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 0);
    expect(result.foldersCreated, 3);
    expect(result.issues, isEmpty);
    expect(_folderByName('Utility Pack').parentID, isNull);
    expect(
        _folderByName('No Lineups').parentID, _folderByName('Utility Pack').id);
    expect(
        _folderByName('Deep Empty').parentID, _folderByName('No Lineups').id);
    expect(storedStrategies.values, isEmpty);

    expect(await emptyGrandchild.exists(), isTrue);
  });

  test('dropped zip with single top-level directory matches folder import',
      () async {
    final currentFolder = await _createCurrentFolder(
      container,
      name: 'Current',
    );
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Exec Book'))
            .create(recursive: true);
    final nested = await Directory(path.join(sourceRoot.path, 'Mid')).create();

    await _writeStrategyFile(File(path.join(sourceRoot.path, 'hit.ica')));
    await _writeStrategyFile(File(path.join(nested.path, 'split.ica')));

    final zipFile = await _zipDirectory(
      sourceDirectory: sourceRoot,
      zipPath: path.join(tempDir.path, 'exec-book.zip'),
    );

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(zipFile.path)],
    );

    expect(result.strategiesImported, 2);
    expect(result.foldersCreated, 2);
    expect(result.issues, isEmpty);

    final importedRoot = _folderByName('Exec Book');
    final nestedFolder = _folderByName('Mid');
    expect(importedRoot.parentID, currentFolder.id);
    expect(nestedFolder.parentID, importedRoot.id);
    expect(_strategyByName('hit').folderID, importedRoot.id);
    expect(_strategyByName('split').folderID, nestedFolder.id);
  });

  test('dropped zip with loose top-level contents creates wrapper folder',
      () async {
    final currentFolder = await _createCurrentFolder(
      container,
      name: 'Current',
    );
    final staging =
        await Directory(path.join(tempDir.path, 'staging', 'loose')).create(
      recursive: true,
    );
    final nested = await Directory(path.join(staging.path, 'Nested')).create();

    final rootFile = File(path.join(staging.path, 'root.ica'));
    final nestedFile = File(path.join(nested.path, 'child.ica'));
    await _writeStrategyFile(rootFile);
    await _writeStrategyFile(nestedFile);

    final zipFile = File(path.join(tempDir.path, 'mixed.zip'));
    await zipExportDirectory(zipFile.path, staging.path);

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(zipFile.path)],
    );

    expect(result.strategiesImported, 2);
    expect(result.foldersCreated, 2);
    expect(result.issues, isEmpty);

    final wrapperFolder = _folderByName('mixed');
    final nestedFolder = _folderByName('Nested');
    expect(wrapperFolder.parentID, currentFolder.id);
    expect(nestedFolder.parentID, wrapperFolder.id);
    expect(_strategyByName('root').folderID, wrapperFolder.id);
    expect(_strategyByName('child').folderID, nestedFolder.id);
  });

  test('manifest zip apply failure does not fall back to legacy import',
      () async {
    final currentFolder = await _createCurrentFolder(
      container,
      name: 'Current',
    );
    final sourceRoot = await Directory(
      path.join(tempDir.path, 'source', 'Broken Manifest Zip'),
    ).create(recursive: true);
    final deepDirectory =
        await Directory(path.join(sourceRoot.path, 'b', 'c')).create(
      recursive: true,
    );

    await _writeStrategyFile(File(path.join(sourceRoot.path, 'root.ica')));
    await _writeStrategyFile(File(path.join(deepDirectory.path, 'deep.ica')));
    await _writeArchiveManifestFile(
      File(path.join(sourceRoot.path, archiveMetadataFileName)),
      _buildBrokenFolderTreeManifest(),
    );

    final zipFile = await _zipDirectory(
      sourceDirectory: sourceRoot,
      zipPath: path.join(tempDir.path, 'broken-manifest.zip'),
    );

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(zipFile.path)],
    );

    expect(result.strategiesImported, 0);
    expect(result.foldersCreated, 0);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, ImportIssueCode.ioError);
    expect(result.issues.single.path, zipFile.path);
    expect(_folderByName('Manifest Root').parentID, currentFolder.id);
    expect(
      storedFolders.values.map((folder) => folder.name),
      containsAll(['Current', 'Manifest Root']),
    );
    expect(storedFolders.values, hasLength(2));
    expect(
      storedFolders.values.where((folder) => folder.name == 'broken-manifest'),
      isEmpty,
    );
    expect(
      storedFolders.values
          .where((folder) => folder.name == 'b' || folder.name == 'c'),
      isEmpty,
    );
    expect(storedStrategies.values, isEmpty);
  });

  test('manifest directory apply failure does not fall back to legacy import',
      () async {
    final currentFolder = await _createCurrentFolder(
      container,
      name: 'Current',
    );
    final sourceRoot = await Directory(
      path.join(tempDir.path, 'source', 'broken-manifest-dir'),
    ).create(recursive: true);
    final deepDirectory =
        await Directory(path.join(sourceRoot.path, 'b', 'c')).create(
      recursive: true,
    );

    await _writeStrategyFile(File(path.join(sourceRoot.path, 'root.ica')));
    await _writeStrategyFile(File(path.join(deepDirectory.path, 'deep.ica')));
    await _writeArchiveManifestFile(
      File(path.join(sourceRoot.path, archiveMetadataFileName)),
      _buildBrokenFolderTreeManifest(),
    );

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 0);
    expect(result.foldersCreated, 0);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, ImportIssueCode.ioError);
    expect(result.issues.single.path, sourceRoot.path);
    expect(_folderByName('Manifest Root').parentID, currentFolder.id);
    expect(
      storedFolders.values.map((folder) => folder.name),
      containsAll(['Current', 'Manifest Root']),
    );
    expect(storedFolders.values, hasLength(2));
    expect(
      storedFolders.values
          .where((folder) => folder.name == 'broken-manifest-dir'),
      isEmpty,
    );
    expect(
      storedFolders.values
          .where((folder) => folder.name == 'b' || folder.name == 'c'),
      isEmpty,
    );
    expect(storedStrategies.values, isEmpty);
  });

  test('folder export manifest preserves folder visuals on round-trip',
      () async {
    final rootFolder = await _createFolder(
      container,
      name: 'Utility / Pack',
      parentID: null,
      icon: Icons.flag,
      color: FolderColor.custom,
      customColor: const Color(0xFF22C55E),
    );
    final childFolder = await _createFolder(
      container,
      name: 'Retakes',
      parentID: rootFolder.id,
      iconId: FolderIconRegistry.duelistRoleId,
      color: FolderColor.blue,
    );

    await _storeStrategy(name: 'default', folderID: rootFolder.id);
    await _storeStrategy(name: 'a-site', folderID: childFolder.id);

    final exportDirectory = await StrategyImportExportService(container)
        .buildFolderExportDirectoryForTest(rootFolder.id);

    try {
      final exportedRoot =
          exportDirectory.listSync().whereType<Directory>().single;
      final manifestFile =
          File(path.join(exportedRoot.path, archiveMetadataFileName));
      expect(await manifestFile.exists(), isTrue);

      final decoded = Map<String, dynamic>.from(
        jsonDecode(await manifestFile.readAsString()) as Map,
      );
      expect(decoded['archiveType'], ArchiveType.folderTree.jsonValue);
      expect((decoded['folders'] as List).length, 2);
      expect((decoded['strategies'] as List).length, 2);
      final decodedFolders = (decoded['folders'] as List)
          .map((entry) => Map<String, dynamic>.from(entry as Map))
          .toList();
      expect(
          decodedFolders.map((entry) => entry['iconId']),
          containsAll([
            FolderIconRegistry.idForLegacyIconData(Icons.flag),
            FolderIconRegistry.duelistRoleId,
          ]));

      final zipFile = await _zipDirectory(
        sourceDirectory: exportedRoot,
        zipPath: path.join(tempDir.path, 'folder-manifest.zip'),
      );

      await _clearLibrary();

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 2);
      expect(result.issues, isEmpty);

      final importedRoot = _folderByName('Utility / Pack');
      final importedChild = _folderByName('Retakes');
      expect(
        importedRoot.iconId,
        FolderIconRegistry.idForLegacyIconData(Icons.flag),
      );
      expect(importedRoot.color, FolderColor.custom);
      expect(importedRoot.customColor, const Color(0xFF22C55E));
      expect(importedChild.iconId, FolderIconRegistry.duelistRoleId);
      expect(importedChild.color, FolderColor.blue);
      expect(importedChild.parentID, importedRoot.id);
      expect(_strategyByName('default').folderID, importedRoot.id);
      expect(_strategyByName('a-site').folderID, importedChild.id);
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('library backup restores global state and theme profile links',
      () async {
    final themeProvider = container.read(mapThemeProfilesProvider.notifier);
    final palette = MapThemePalette(
      baseColorValue: 0xFF0F172A,
      detailColorValue: 0xFF38BDF8,
      highlightColorValue: 0xFFF97316,
    );
    final customProfile = await themeProvider.createProfile(
      name: 'Tournament',
      palette: palette,
    );
    expect(customProfile, isNotNull);
    await themeProvider.setDefaultProfileForNewStrategies(customProfile!.id);
    await container
        .read(appPreferencesProvider.notifier)
        .setCustomColorValues(const [0xFF22C55E, 0xFF38BDF8]);
    await container
        .read(appPreferencesProvider.notifier)
        .setBackgroundDotOpacity(0.25);
    await container
        .read(favoriteAgentsProvider.notifier)
        .toggleFavorite(AgentType.jett);

    final folder = await _createFolder(
      container,
      name: 'Plays',
      parentID: null,
    );
    await _storeStrategy(
      name: 'Root Backup',
      folderID: null,
      themeProfileId: customProfile.id,
    );
    await _storeStrategy(
      name: 'Folder Backup',
      folderID: folder.id,
      themeProfileId: customProfile.id,
    );

    final exportDirectory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();

    try {
      final rootDirectory = Directory(
        path.join(exportDirectory.path, libraryBackupRootDirectoryName),
      );
      final manifestFile =
          File(path.join(rootDirectory.path, archiveMetadataFileName));
      expect(await manifestFile.exists(), isTrue);

      final zipFile = await _zipDirectory(
        sourceDirectory: rootDirectory,
        zipPath: path.join(tempDir.path, 'library-backup.zip'),
      );

      await _clearLibrary();
      await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox).clear();
      await Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox).clear();
      await Hive.box<bool>(HiveBoxNames.favoriteAgentsBox).clear();
      await MapThemeProfilesProvider.bootstrap();

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 1);
      expect(result.themeProfilesImported, 1);
      expect(result.globalStateRestored, isTrue);
      expect(result.issues, isEmpty);

      final restoredProfile =
          Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
              .values
              .firstWhere((profile) => profile.name == 'Tournament');
      final restoredRoot = _strategyByName('Root Backup');
      final restoredFolderStrategy = _strategyByName('Folder Backup');
      expect(restoredRoot.themeProfileId, restoredProfile.id);
      expect(restoredFolderStrategy.themeProfileId, restoredProfile.id);
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.defaultThemeProfileIdForNewStrategies,
        restoredProfile.id,
      );
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.customColorValues,
        const [0xFF22C55E, 0xFF38BDF8],
      );
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.backgroundDotOpacity,
        0.25,
      );
      expect(
        Hive.box<bool>(HiveBoxNames.favoriteAgentsBox).containsKey('jett'),
        isTrue,
      );
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('library backup without custom colors preserves current color library',
      () async {
    await container
        .read(appPreferencesProvider.notifier)
        .setCustomColorValues(const [0xFF22C55E, 0xFF38BDF8]);
    await _storeStrategy(
      name: 'Legacy Backup',
      folderID: null,
    );

    final exportDirectory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();

    try {
      final rootDirectory = Directory(
        path.join(exportDirectory.path, libraryBackupRootDirectoryName),
      );
      final manifestFile =
          File(path.join(rootDirectory.path, archiveMetadataFileName));
      final decoded =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final globals = Map<String, dynamic>.from(
          decoded['globals'] as Map<dynamic, dynamic>);
      final appPreferences = Map<String, dynamic>.from(
          globals['appPreferences'] as Map<dynamic, dynamic>);
      // Backups from before these settings existed have neither key.
      appPreferences.remove('customColorValues');
      appPreferences.remove('backgroundDotOpacity');
      globals['appPreferences'] = appPreferences;
      decoded['globals'] = globals;
      await manifestFile.writeAsString(jsonEncode(decoded));

      final zipFile = await _zipDirectory(
        sourceDirectory: rootDirectory,
        zipPath: path.join(tempDir.path, 'legacy-library-backup.zip'),
      );

      await _clearLibrary();
      await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox).clear();
      await MapThemeProfilesProvider.bootstrap();
      await container
          .read(appPreferencesProvider.notifier)
          .setCustomColorValues(const [0xFFABCDEF, 0xFF123456]);
      await container
          .read(appPreferencesProvider.notifier)
          .setBackgroundDotOpacity(0.6);

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      expect(result.globalStateRestored, isTrue);
      expect(result.issues, isEmpty);
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.customColorValues,
        const [0xFFABCDEF, 0xFF123456],
      );
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.backgroundDotOpacity,
        0.6,
      );
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('colours restored from a backup survive the next colour edit', () async {
    final colors = container.read(colorLibraryControllerProvider.notifier);
    await colors.addColor(const Color(0xFF22C55E));
    await colors.addColor(const Color(0xFF38BDF8));
    await _storeStrategy(name: 'Colour Backup', folderID: null);

    final exportDirectory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();

    try {
      final zipFile = await _zipDirectory(
        sourceDirectory: Directory(
          path.join(exportDirectory.path, libraryBackupRootDirectoryName),
        ),
        zipPath: path.join(tempDir.path, 'colour-backup.zip'),
      );

      await colors.deleteColor(1);
      await colors.updateColor(0, const Color(0xFFABCDEF));
      expect(container.read(colorLibraryControllerProvider), [0xFFABCDEF]);

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );
      expect(result.globalStateRestored, isTrue);
      expect(
        container.read(customColorLibraryProvider),
        const [Color(0xFF22C55E), Color(0xFF38BDF8)],
      );

      await container
          .read(colorLibraryControllerProvider.notifier)
          .updateColor(0, const Color(0xFFF97316));
      await container
          .read(appPreferencesProvider.notifier)
          .flushPendingWrites();
      await Hive.close();
      await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);

      final reopened = ProviderContainer();
      addTearDown(reopened.dispose);
      expect(
        reopened.read(customColorLibraryProvider),
        const [Color(0xFFF97316), Color(0xFF38BDF8)],
      );
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('map layers restored from a backup show without moving the map',
      () async {
    await container
        .read(appPreferencesProvider.notifier)
        .setShowSpawnBarrier(true);
    await container.read(appPreferencesProvider.notifier).setShowUltOrbs(true);
    await _storeStrategy(name: 'Layers Backup', folderID: null);

    final exportDirectory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();

    try {
      final zipFile = await _zipDirectory(
        sourceDirectory: Directory(
          path.join(exportDirectory.path, libraryBackupRootDirectoryName),
        ),
        zipPath: path.join(tempDir.path, 'layers-backup.zip'),
      );

      final map = container.read(mapProvider.notifier);
      map.fromHive(MapValue.split, false);
      await map.updateSpawnBarrier(false);
      await map.updateUltOrbs(false);
      await map.updateRegionNames(true);

      await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      final mapState = container.read(mapProvider);
      expect(mapState.showSpawnBarrier, isTrue);
      expect(mapState.showUltOrbs, isTrue);
      expect(mapState.showRegionNames, isFalse);
      expect(mapState.currentMap, MapValue.split);
      expect(mapState.isAttack, isFalse);
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('library backup restores at most the colour library limit of colours',
      () async {
    await _storeStrategy(name: 'Colour Backup', folderID: null);

    final exportDirectory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();

    try {
      final rootDirectory = Directory(
        path.join(exportDirectory.path, libraryBackupRootDirectoryName),
      );
      final manifestFile =
          File(path.join(rootDirectory.path, archiveMetadataFileName));
      final decoded =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final globals = Map<String, dynamic>.from(
          decoded['globals'] as Map<dynamic, dynamic>);
      final appPreferences = Map<String, dynamic>.from(
          globals['appPreferences'] as Map<dynamic, dynamic>);
      // A hand-edited backup: values that are no colour, then far more
      // colours than the library holds.
      appPreferences['customColorValues'] = [
        -1,
        0x100000000,
        for (var i = 0; i < 1000; i++) 0xFF000000 + i,
      ];
      globals['appPreferences'] = appPreferences;
      decoded['globals'] = globals;
      await manifestFile.writeAsString(jsonEncode(decoded));

      final zipFile = await _zipDirectory(
        sourceDirectory: rootDirectory,
        zipPath: path.join(tempDir.path, 'colour-backup.zip'),
      );

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      expect(result.globalStateRestored, isTrue);
      expect(
        Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox)
            .get(MapThemeProfilesProvider.appPreferencesSingletonKey)
            ?.customColorValues,
        [
          for (var i = 0; i < ColorLibraryController.customColorLimit; i++)
            0xFF000000 + i,
        ],
      );
    } finally {
      if (await exportDirectory.exists()) {
        await exportDirectory.delete(recursive: true);
      }
    }
  });

  test('batch import skips newer-version strategies and keeps valid siblings',
      () async {
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Version Mix'))
            .create(recursive: true);
    await _writeStrategyFile(File(path.join(sourceRoot.path, 'valid.ica')));
    await _writeStrategyFile(
      File(path.join(sourceRoot.path, 'future.ica')),
      versionNumber: Settings.versionNumber + 1,
    );

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 1);
    expect(result.foldersCreated, 1);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, ImportIssueCode.newerVersion);
    expect(_strategyByName('valid').folderID, _folderByName('Version Mix').id);
    expect(
      storedStrategies.values.where((strategy) => strategy.name == 'future'),
      isEmpty,
    );
  });

  group('page names come home exactly as typed', () {
    const names = [
      'A "split"',
      r'C:\new plan',
      r'back\slash',
      'Line one\nLine two',
    ];
    final pages = [
      for (var i = 0; i < names.length; i++)
        StrategyPage(
          id: 'page-$i',
          name: names[i],
          drawingData: const [],
          agentData: const [],
          abilityData: const [],
          textData: const [],
          imageData: const [],
          utilityData: const [],
          sortIndex: i,
          isAttack: true,
          settings: StrategySettings(),
        ),
    ];
    List<String> pageNames(StrategyData strategy) => [
          for (final page in [
            ...strategy.pages
          ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
            page.name,
        ];

    for (final page in pages) {
      test('${jsonEncode(page.name)} through an .ica', () async {
        await _storeStrategy(name: 'Quoted', folderID: null, pages: [page]);
        final file = File(path.join(tempDir.path, 'Exported.ica'));
        await StrategyImportExportService(container).zipStrategyData(
          strategy: _strategyByName('Quoted'),
          outputFilePath: file.path,
        );

        final result =
            await StrategyImportExportService(container).loadFromFilePath(
          file.path,
        );

        expect(result.issues, isEmpty);
        expect(pageNames(_strategyByName('Exported')), [page.name]);
      });
    }

    test('in the form every shipped Icarus reads', () {
      final page = pages.last.copyWith(name: 'Retake');
      final json = page.toJson('strategy-1');

      expect(json['sortIndex'], '3');
      expect(json['isAttack'], 'true');
      expect(json.containsKey('isAutoNamed'), isFalse);
      expect(
        page.copyWith(isAutoNamed: false).toJson('strategy-1'),
        containsPair('isAutoNamed', false),
      );
    });

    test('through a library backup', () async {
      await _storeStrategy(name: 'Quoted', folderID: null, pages: pages);
      final exportDirectory = await StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest();
      final backup = await _zipDirectory(
        sourceDirectory: Directory(
          path.join(exportDirectory.path, libraryBackupRootDirectoryName),
        ),
        zipPath: path.join(tempDir.path, 'library-backup.zip'),
      );
      await exportDirectory.delete(recursive: true);
      await _clearLibrary();

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(backup.path)],
      );

      expect(result.issues, isEmpty);
      expect(pageNames(_strategyByName('Quoted')), names);
    });
  });

  group('a drawing that cannot be read', () {
    final damagedDrawings = <String, Map<String, dynamic>>{
      'of a kind this Icarus does not know': {
        'type': 'sprayDrawing',
        'id': 'spray',
      },
      'missing its end': Map<String, dynamic>.from(_line('broken-line'))
        ..remove('lineEnd'),
      'drawn freehand without its points': DrawingProvider.elementToJson(
        FreeDrawing(
          listOfPoints: const [Offset(120, 340), Offset(480, 360)],
          color: Colors.red,
          isDotted: false,
          hasArrow: false,
          id: 'broken-stroke',
        ),
      )..remove('listOfPoints'),
    };

    for (final MapEntry(key: description, value: damaged)
        in damagedDrawings.entries) {
      test('$description stops the import and names the page', () async {
        final file = File(path.join(tempDir.path, 'Damaged.ica'));
        await file.writeAsString(_strategyWithPageDrawings(
          pageName: 'Retake',
          drawings: [_line('kept-line'), damaged],
        ));
        FilePicker.platform = _PickedFile(file.path);

        final result =
            await StrategyImportExportService(container).importFromFilePicker();

        expect(result.hasImports, isFalse);
        expect(
          storedStrategies.values,
          isEmpty,
        );
        expect(result.issues.single.code, ImportIssueCode.unreadableDrawing);
        final message = buildImportSummaryMessage(
          lookupAppLocalizations(const Locale('en')),
          result,
        );
        expect(message, contains('“Retake”'));
        expect(message, contains('“Damaged”'));
      });
    }

    test('before pages existed stops the import', () async {
      final file = File(path.join(tempDir.path, 'Old.ica'));
      await file.writeAsString(jsonEncode({
        ...jsonDecode(_strategyJson(versionNumber: 15)) as Map,
        'drawingData': [_line('kept-line'), damagedDrawings.values.first],
      }));

      final result =
          await StrategyImportExportService(container).loadFromFilePath(
        file.path,
      );

      expect(result.hasImports, isFalse);
      expect(result.issues.single.code, ImportIssueCode.unreadableDrawing);
      expect(
        storedStrategies.values,
        isEmpty,
      );
    });

    test('in a dropped folder skips that strategy and keeps the rest',
        () async {
      final sourceRoot =
          await Directory(path.join(tempDir.path, 'source', 'Retakes'))
              .create(recursive: true);
      await _writeStrategyFile(File(path.join(sourceRoot.path, 'valid.ica')));
      await File(path.join(sourceRoot.path, 'Damaged.ica'))
          .writeAsString(_strategyWithPageDrawings(
        pageName: 'Retake',
        drawings: [_line('kept-line'), damagedDrawings.values.first],
      ));

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(sourceRoot.path)],
      );

      expect(result.strategiesImported, 1);
      expect(result.issues.single.code, ImportIssueCode.unreadableDrawing);
      expect(_strategyByName('valid').folderID, _folderByName('Retakes').id);
      expect(
        storedStrategies.values.where((strategy) => strategy.name == 'Damaged'),
        isEmpty,
      );
    });

    test('a page whose drawings all read imports every one', () async {
      final file = File(path.join(tempDir.path, 'Whole.ica'));
      await file.writeAsString(_strategyWithPageDrawings(
        pageName: 'Retake',
        drawings: [_line('first-line'), _line('second-line')],
      ));

      final result =
          await StrategyImportExportService(container).loadFromFilePath(
        file.path,
      );

      expect(result.issues, isEmpty);
      expect(
        _strategyByName('Whole').pages.single.drawingData.map((d) => d.id),
        ['first-line', 'second-line'],
      );
    });
  });

  test('a library backup brings each strategy home in the colors it showed',
      () async {
    const profileId = MapThemeProfilesProvider.immutableDefaultProfileId;
    final palette = MapThemePalette(
      baseColorValue: 0xFF271406,
      detailColorValue: 0xFFB27C40,
      highlightColorValue: 0xFFF08234,
    );
    // Releases through 5.2.1 saved the Default profile onto a strategy that
    // had only its own palette.
    await _storeStrategy(
      name: 'Both',
      folderID: null,
      themeProfileId: profileId,
      themeOverridePalette: palette,
    );
    await _storeStrategy(
      name: 'Only profile',
      folderID: null,
      themeProfileId: profileId,
    );
    await _storeStrategy(
      name: 'Only palette',
      folderID: null,
      themeOverridePalette: palette,
    );
    final backup = await _libraryBackupZip(container, tempDir);
    await _clearLibrary();

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(backup.path)]);

    expect(result.issues, isEmpty);
    expect(
      {
        for (final name in ['Both', 'Only profile', 'Only palette'])
          name: (
            _strategyByName(name).themeProfileId,
            _strategyByName(name).themeOverridePalette,
          ),
      },
      {
        'Both': (null, palette),
        'Only profile': (profileId, null),
        'Only palette': (null, palette),
      },
    );
  });

  test('a shared .ica keeps its colors when the receiver lacks the profile',
      () async {
    final palette = MapThemePalette(
      baseColorValue: 0xFF2A1B2E,
      detailColorValue: 0xFFC78B5A,
      highlightColorValue: 0xFF6FD3C4,
    );
    final profile = await container
        .read(mapThemeProfilesProvider.notifier)
        .createProfile(name: 'Haven Dusk', palette: palette);
    await _storeStrategy(
      name: 'Sender copy',
      folderID: null,
      themeProfileId: profile!.id,
    );
    final file = File(path.join(tempDir.path, 'shared.ica'));
    await StrategyImportExportService(container).zipStrategyData(
      strategy: _strategyByName('Sender copy'),
      outputFilePath: file.path,
    );
    // The receiver's machine has never seen this custom profile.
    await container
        .read(mapThemeProfilesProvider.notifier)
        .deleteProfile(profile.id);

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(file.path)],
    );

    expect(result.strategiesImported, 1);
    final imported = _strategyByName('shared');
    expect(imported.themeProfileId, isNull);
    expect(imported.themeOverridePalette, palette);
  });

  test('an .ica using a built-in theme still points at the built-in', () async {
    await _storeStrategy(
      name: 'Valorant colors',
      folderID: null,
      themeProfileId: MapThemeProfilesProvider.immutableValorantProfileId,
    );
    final file = File(path.join(tempDir.path, 'builtin.ica'));
    await StrategyImportExportService(container).zipStrategyData(
      strategy: _strategyByName('Valorant colors'),
      outputFilePath: file.path,
    );

    await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(file.path)],
    );

    final imported = _strategyByName('builtin');
    expect(
      imported.themeProfileId,
      MapThemeProfilesProvider.immutableValorantProfileId,
    );
    expect(imported.themeOverridePalette, isNull);
  });

  test('standalone .ica drop imports into the current folder', () async {
    final parentFolder = await _createFolder(
      container,
      name: 'Parent',
      parentID: null,
    );
    final currentFolder = await _createFolder(
      container,
      name: 'Current',
      parentID: parentFolder.id,
      setCurrent: true,
    );
    final file = File(path.join(tempDir.path, 'solo.ica'));
    await _writeStrategyFile(file);

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(file.path)],
    );

    expect(result.strategiesImported, 1);
    expect(result.foldersCreated, 0);
    expect(result.issues, isEmpty);
    expect(_strategyByName('solo').folderID, currentFolder.id);
  });

  test(
      'nested unsupported files are reported and valid strategies still import',
      () async {
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Mixed Folder'))
            .create(recursive: true);
    final nested =
        await Directory(path.join(sourceRoot.path, 'Nested')).create();

    await _writeStrategyFile(File(path.join(sourceRoot.path, 'valid.ica')));

    final nestedText = File(path.join(nested.path, 'notes.txt'));
    await nestedText.create(recursive: true);
    await nestedText.writeAsString('notes');

    final nestedZipSource =
        await Directory(path.join(tempDir.path, 'zip-source', 'bundle'))
            .create(recursive: true);
    await _writeStrategyFile(
        File(path.join(nestedZipSource.path, 'inside.ica')));
    final nestedZip = await _zipDirectory(
      sourceDirectory: nestedZipSource,
      zipPath: path.join(nested.path, 'nested.zip'),
    );

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 1);
    expect(result.foldersCreated, 1);
    expect(
      result.issues
          .where((issue) => issue.code == ImportIssueCode.unsupportedFile),
      hasLength(2),
    );
    expect(
      result.issues.map((issue) => issue.path),
      containsAll([nestedText.path, nestedZip.path]),
    );
    expect(_strategyByName('valid').folderID, _folderByName('Mixed Folder').id);
    expect(
      storedFolders.values.map((f) => f.name),
      ['Mixed Folder'],
      reason: 'nothing in Nested came in',
    );
  });

  group('a folder whose strategies all fail leaves no folder behind', () {
    void expectNoFolders() => expect(storedFolders.values, isEmpty);

    test('dropped', () async {
      final sourceRoot =
          await Directory(path.join(tempDir.path, 'source', 'Broken'))
              .create(recursive: true);
      await File(path.join(sourceRoot.path, 'broken.ica'))
          .writeAsString('{"mapData": ');

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(sourceRoot.path)],
      );

      expect(result.hasImports, isFalse);
      expect(result.issues.single.code, ImportIssueCode.invalidStrategy);
      expectNoFolders();
    });

    test('dropped, nested, with one from a newer Icarus', () async {
      final inner = await Directory(
        path.join(tempDir.path, 'source', 'Outer', 'Inner'),
      ).create(recursive: true);
      await _writeStrategyFile(
        File(path.join(inner.path, 'future.ica')),
        versionNumber: Settings.versionNumber + 1,
      );

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(path.join(tempDir.path, 'source', 'Outer'))],
      );

      expect(result.foldersCreated, 0);
      expect(result.issues.single.code, ImportIssueCode.newerVersion);
      expectNoFolders();
    });

    test('a zip of a folder', () async {
      final zip = File(path.join(tempDir.path, 'Team Strats.zip'));
      await zip
          .writeAsBytes(_zipOf({'Team Strats/broken.ica': '{"mapData": '}));

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zip.path)],
      );

      expect(result.hasImports, isFalse);
      expect(result.issues.single.code, ImportIssueCode.invalidStrategy);
      expectNoFolders();
    });

    test('but stays when the user moved work into it meanwhile', () async {
      final sourceRoot =
          await Directory(path.join(tempDir.path, 'source', 'Broken'))
              .create(recursive: true);
      await File(path.join(sourceRoot.path, 'broken.ica'))
          .writeAsString('{"mapData": ');
      final moved = const LocalLibrary()
          .folderRecords
          .changes()
          .first
          .then((id) => _storeStrategy(name: 'Mine', folderID: id));

      await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(sourceRoot.path)],
      );
      await moved;

      expect(_strategyByName('Mine').folderID, _folderByName('Broken').id);
    });

    test('a zip of loose files', () async {
      final zip = File(path.join(tempDir.path, 'Loose.zip'));
      await zip.writeAsBytes(
        _zipOf({'a.ica': '{"mapData": ', 'b.ica': '{"mapData": '}),
      );

      final result =
          await StrategyImportExportService(container).loadFromFileDrop(
        [XFile(zip.path)],
      );

      expect(result.hasImports, isFalse);
      expect(result.issues, hasLength(2));
      expectNoFolders();
    });
  });

  test('empty folder plus unsupported nested file reports one skipped file',
      () async {
    final sourceRoot =
        await Directory(path.join(tempDir.path, 'source', 'Folder Only'))
            .create(recursive: true);
    final emptyNested =
        await Directory(path.join(sourceRoot.path, 'Empty Nested')).create();
    final nestedText = File(path.join(sourceRoot.path, 'notes.txt'));
    await nestedText.create(recursive: true);
    await nestedText.writeAsString('notes');

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(sourceRoot.path)],
    );

    expect(result.strategiesImported, 0);
    expect(result.foldersCreated, 2);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, ImportIssueCode.unsupportedFile);
    expect(result.issues.single.path, nestedText.path);
    expect(_folderByName('Folder Only').parentID, isNull);
    expect(_folderByName('Empty Nested').parentID,
        _folderByName('Folder Only').id);
    expect(await emptyNested.exists(), isTrue);
  });

  test('unsupported dropped files are reported and ignored', () async {
    final file = File(path.join(tempDir.path, 'notes.txt'));
    await file.create(recursive: true);
    await file.writeAsString('not a strategy');

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(file.path)],
    );

    expect(result.strategiesImported, 0);
    expect(result.foldersCreated, 0);
    expect(result.issues, hasLength(1));
    expect(result.issues.single.code, ImportIssueCode.unsupportedFile);
    expect(storedStrategies.values, isEmpty);
    expect(storedFolders.values, isEmpty);
  });

  test('Import .ica lands in the local folder on screen', () async {
    final file = File(path.join(tempDir.path, 'Picked.ica'));
    await _writeStrategyFile(file);
    final current = await _createCurrentFolder(container, name: 'Current');
    FilePicker.platform = _PickedFile(file.path);

    await StrategyImportExportService(container).importFromFilePicker();

    expect(_strategyByName('Picked').folderID, current.id);
  });

  test('a library backup restored inside a folder keeps its top level',
      () async {
    final zipFile = await _libraryBackupZip(container, tempDir);
    await _createCurrentFolder(container, name: 'Current');

    final result =
        await StrategyImportExportService(container).loadFromFileDrop(
      [XFile(zipFile.path)],
    );

    expect(result.strategiesImported, 2);
    expect(result.foldersCreated, 1);
    final restoredFolder = _folderByName('Plays');
    expect(restoredFolder.parentID, isNull);
    expect(_strategyByName('Root Backup').folderID, isNull);
    expect(_strategyByName('Folder Backup').folderID, restoredFolder.id);
  });

  group('a file imports as what it holds, whatever its name', () {
    Future<ImportBatchResult> drop(File file) =>
        StrategyImportExportService(container)
            .loadFromFileDrop([XFile(file.path)]);

    void expectNothingCreated() {
      expect(
        storedStrategies.values,
        isEmpty,
      );
      expect(storedFolders.values, isEmpty);
    }

    test('every historical .ica imports with its extension gone', () async {
      final fixtures = Directory('test/fixtures/strategy_integrity')
          .listSync()
          .whereType<File>()
          .where((file) => path.extension(file.path) == '.ica')
          .toList();
      expect(fixtures, hasLength(3));

      for (final fixture in fixtures) {
        final name = path.basenameWithoutExtension(fixture.path);
        final renamed = await fixture.copy(path.join(tempDir.path, name));

        final named = await drop(fixture);
        const strategies = storedStrategies;
        final expectedPages = strategies.values.single.pages.length;
        await _clearLibrary();

        final result = await drop(renamed);

        expect(named.strategiesImported, 1);
        expect(result.strategiesImported, 1);
        expect(result.foldersCreated, 0);
        expect(result.issues, isEmpty);
        expect(_strategyByName(name).pages, hasLength(expectedPages));
        await _clearLibrary();
      }
    });

    test('a bare JSON .ica from before they were zipped', () async {
      final file = File(path.join(tempDir.path, 'oldest'));
      await _writeStrategyFile(file, versionNumber: 1);

      final result = await drop(file);

      expect(result.strategiesImported, 1);
      expect(result.foldersCreated, 0);
      expect(result.issues, isEmpty);
    });

    test('a strategy from a newer Icarus still asks for the update', () async {
      final file = File(path.join(tempDir.path, 'future'));
      await _writeStrategyFile(
        file,
        versionNumber: Settings.versionNumber + 1,
      );

      final result = await drop(file);

      expect(result.issues.single.code, ImportIssueCode.newerVersion);
      expectNothingCreated();
    });

    // A newer Icarus can lay a strategy out in a way this one doesn't read.
    test('a newer strategy without a map still asks for the update', () async {
      final future = {
        'versionNumber': '${Settings.versionNumber + 1}',
        'board': <String, dynamic>{},
      };
      final bare = File(path.join(tempDir.path, 'future'));
      await bare.writeAsString(jsonEncode(future));
      final zipped = File(path.join(tempDir.path, 'future-zipped'));
      await zipped.writeAsBytes(_zipOf({'future.json': jsonEncode(future)}));

      for (final file in [bare, zipped]) {
        final result = await drop(file);

        expect(result.issues.single.code, ImportIssueCode.newerVersion);
        expectNothingCreated();
      }
    });

    group('a backup from a newer Icarus', () {
      Future<Directory> newerBackup() async {
        final backup = await _libraryBackup(container, tempDir);
        final manifestFile =
            File(path.join(backup.path, archiveMetadataFileName));
        final manifest = jsonDecode(await manifestFile.readAsString())
            as Map<String, dynamic>;
        manifest['schemaVersion'] = archiveManifestSchemaVersion + 1;
        await manifestFile.writeAsString(jsonEncode(manifest));
        return backup;
      }

      test('asks for the update and imports nothing, picked', () async {
        final zip = await _zipDirectory(
          sourceDirectory: await newerBackup(),
          zipPath: path.join(tempDir.path, 'newer-backup.zip'),
        );
        FilePicker.platform = _PickedFile(zip.path);

        final result =
            await StrategyImportExportService(container).importFromFilePicker();

        expect(result.hasImports, isFalse);
        expect(result.issues.single.code, ImportIssueCode.newerVersion);
        expectNothingCreated();
      });

      test('asks for the update and imports nothing, dropped as a folder',
          () async {
        final result = await drop(File((await newerBackup()).path));

        expect(result.hasImports, isFalse);
        expect(result.issues.single.code, ImportIssueCode.newerVersion);
        expectNothingCreated();
      });
    });

    test('a dot in the name is not taken for an extension', () async {
      final file = File(path.join(tempDir.path, 'Bind v1.2'));
      await _writeStrategyFile(file);

      await drop(file);

      expect(_strategyByName('Bind v1.2').folderID, isNull);
    });

    test('a library backup', () async {
      final backup = await _libraryBackupZip(container, tempDir);
      final renamed = await backup.rename(path.join(tempDir.path, 'backup'));

      final result = await drop(renamed);

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 1);
      expect(result.issues, isEmpty);
      expect(
        _strategyByName('Folder Backup').folderID,
        _folderByName('Plays').id,
      );
    });

    test('a zip of .ica files with no manifest', () async {
      final source = await Directory(path.join(tempDir.path, 'zip', 'Retakes'))
          .create(recursive: true);
      await _writeStrategyFile(File(path.join(source.path, 'a-site.ica')));
      final zip = await _zipDirectory(
        sourceDirectory: source,
        zipPath: path.join(tempDir.path, 'retakes'),
      );

      final result = await drop(zip);

      expect(result.strategiesImported, 1);
      expect(result.foldersCreated, 1);
      expect(
        _strategyByName('a-site').folderID,
        _folderByName('Retakes').id,
      );
    });

    test('an .ica that lost its extension in a dropped folder', () async {
      final folder = await Directory(path.join(tempDir.path, 'Mine')).create();
      await _writeStrategyFile(File(path.join(folder.path, 'renamed')));

      final result = await StrategyImportExportService(container)
          .loadFromFileDrop([XFile(folder.path)]);

      expect(result.strategiesImported, 1);
      expect(result.issues, isEmpty);
      expect(_strategyByName('renamed').folderID, _folderByName('Mine').id);
    });

    test('a strategy saved under the manifest file\'s name', () async {
      final file = File(path.join(tempDir.path, 'icarus-metadata.ica'));
      await file.writeAsBytes(
        _zipOf({archiveMetadataFileName: _strategyJson()}),
      );

      final result = await drop(file);

      expect(result.strategiesImported, 1);
      expect(result.foldersCreated, 0);
      expect(_strategyByName('icarus-metadata').folderID, isNull);
    });

    test('Import Backup takes an .ica without making a folder', () async {
      final file = File(path.join(tempDir.path, 'renamed-ica'));
      await file.writeAsBytes(_zipOf({'renamed-ica.json': _strategyJson()}));
      FilePicker.platform = _PickedFile(file.path);

      final result =
          await StrategyImportExportService(container).importFromFilePicker();

      expect(result.strategiesImported, 1);
      expect(result.foldersCreated, 0);
      expect(storedFolders.values, isEmpty);
    });

    test('Import .ica takes a backup', () async {
      final backup = await _libraryBackupZip(container, tempDir);
      FilePicker.platform = _PickedFile(backup.path);

      final result =
          await StrategyImportExportService(container).importFromFilePicker();

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 1);
    });

    final unrecognised = <String, List<int>>{
      'a zip of something else': _zipOf({'notes.txt': 'notes'}),
      'a zip with one folder of something else': _zipOf({
        'renamed.json/notes.txt': 'notes',
      }),
      'a zip of JSON that is not a strategy': _zipOf({
        'package.json': '{"name": "icarus"}',
      }),
      'a zip holding only macOS leftovers': _zipOf({
        '__MACOSX/._strategy.ica': 'resource fork',
      }),
      'a zip cut off partway': _zipOf({
        'renamed.json': _strategyJson(),
      }).sublist(0, 40),
      'JSON that is not a strategy': utf8.encode('{"name": "icarus"}'),
      'broken JSON': utf8.encode('{"mapData": '),
      'an empty file': const [],
    };
    for (final MapEntry(key: description, value: bytes)
        in unrecognised.entries) {
      test('$description creates nothing and is reported', () async {
        final file = File(path.join(tempDir.path, 'renamed'));
        await file.writeAsBytes(bytes);

        final result = await drop(file);

        expect(result.hasImports, isFalse);
        expect(result.issues.single.code, ImportIssueCode.unsupportedFile);
        expectNothingCreated();

        FilePicker.platform = _PickedFile(file.path);
        final picked =
            await StrategyImportExportService(container).importFromFilePicker();
        expect(picked.hasImports, isFalse);
        expect(picked.issues.single.code, ImportIssueCode.unsupportedFile);
        expectNothingCreated();
      });
    }
  });

  // Imports write to the local library. Signed in, My Library opens on the
  // cloud store, and that must not pull an import's folders into the cloud.
  group('signed in, with the cloud store active', () {
    late _FolderRecordingRepository repository;
    late ProviderContainer cloudContainer;

    setUp(() {
      repository = _FolderRecordingRepository();
      cloudContainer = ProviderContainer(
        overrides: [
          libraryWorkspaceProvider.overrideWith(_CloudWorkspaceNotifier.new),
          convexStrategyRepositoryProvider.overrideWithValue(repository),
        ],
      );
    });

    tearDown(() => cloudContainer.dispose());

    test('Import .ica at the cloud top level stays in the local library',
        () async {
      final file = File(path.join(tempDir.path, 'Picked.ica'));
      await _writeStrategyFile(file);
      FilePicker.platform = _PickedFile(file.path);

      await StrategyImportExportService(cloudContainer).importFromFilePicker();

      expect(_strategyByName('Picked').folderID, isNull);
    });

    test('a dropped folder lands whole in the local library', () async {
      final sourceRoot =
          await Directory(path.join(tempDir.path, 'source', 'Team Strats'))
              .create(recursive: true);
      await _writeStrategyFile(File(path.join(sourceRoot.path, 'default.ica')));
      await _writeStrategyFile(
        File(path.join(sourceRoot.path, 'Retakes', 'a-site.ica')),
      );

      final result =
          await StrategyImportExportService(cloudContainer).loadFromFileDrop(
        [XFile(sourceRoot.path)],
      );

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 2);
      expect(repository.createdFolders, isEmpty);
      final importedRoot = _folderByName('Team Strats');
      final importedChild = _folderByName('Retakes');
      expect(importedRoot.parentID, isNull);
      expect(importedChild.parentID, importedRoot.id);
      expect(_strategyByName('default').folderID, importedRoot.id);
      expect(_strategyByName('a-site').folderID, importedChild.id);
    });

    test('a library backup lands whole in the local library', () async {
      final zipFile = await _libraryBackupZip(container, tempDir);

      final result =
          await StrategyImportExportService(cloudContainer).loadFromFileDrop(
        [XFile(zipFile.path)],
      );

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 1);
      expect(repository.createdFolders, isEmpty);
      final restoredFolder = _folderByName('Plays');
      expect(restoredFolder.parentID, isNull);
      expect(_strategyByName('Folder Backup').folderID, restoredFolder.id);
    });

    test('an unzipped library backup lands whole in the local library',
        () async {
      final backup = await _libraryBackup(container, tempDir);

      final result =
          await StrategyImportExportService(cloudContainer).loadFromFileDrop(
        [XFile(backup.path)],
      );

      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 1);
      expect(repository.createdFolders, isEmpty);
      final restoredFolder = _folderByName('Plays');
      expect(restoredFolder.parentID, isNull);
      expect(_strategyByName('Folder Backup').folderID, restoredFolder.id);
    });
  });
}

/// Backs up a library holding the folder "Plays" with "Folder Backup" in it
/// and "Root Backup" beside it, then empties the library. Returns the
/// backup's folder, as Export Library zips it, moved into [tempDir].
Future<Directory> _libraryBackup(
  ProviderContainer container,
  Directory tempDir,
) async {
  final folder = await _createFolder(container, name: 'Plays', parentID: null);
  await _storeStrategy(name: 'Root Backup', folderID: null);
  await _storeStrategy(name: 'Folder Backup', folderID: folder.id);

  final exportDirectory = await StrategyImportExportService(container)
      .buildLibraryExportDirectoryForTest();
  try {
    final backup = await Directory(
      path.join(exportDirectory.path, libraryBackupRootDirectoryName),
    ).rename(path.join(tempDir.path, libraryBackupRootDirectoryName));
    await _clearLibrary();
    return backup;
  } finally {
    await exportDirectory.delete(recursive: true);
  }
}

Future<File> _libraryBackupZip(
  ProviderContainer container,
  Directory tempDir,
) async {
  return _zipDirectory(
    sourceDirectory: await _libraryBackup(container, tempDir),
    zipPath: path.join(tempDir.path, 'library-backup.zip'),
  );
}

/// Signed out: a library backup is the local library alone.
class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

class _CloudWorkspaceNotifier extends LibraryWorkspaceNotifier {
  @override
  LibraryWorkspace build() => LibraryWorkspace.cloud;
}

class _FolderRecordingRepository extends ConvexStrategyRepository {
  _FolderRecordingRepository() : super(IcarusConvexApi(_UnusedTransport()));

  final createdFolders = <String>[];

  @override
  Future<void> createFolder({
    required String publicId,
    required String name,
    String? parentFolderPublicId,
    int? iconId,
    int? iconCodePoint,
    String? iconFontFamily,
    String? iconFontPackage,
    String? color,
    int? customColorValue,
  }) async {
    createdFolders.add(name);
  }
}

class _UnusedTransport implements ConvexTransport {
  @override
  Future<ConvexValue> action(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> mutation(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> query(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Stream<ConvexValue> subscribe(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Stream<List<ConvexValue>> subscribeTogether(
    List<(String, ConvexObject)> queries,
  ) =>
      throw UnimplementedError();
}

class _PickedFile extends FilePicker {
  _PickedFile(this.filePath);

  final String filePath;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    // A filter would hide the files that lost their extension.
    expect(type, FileType.any);
    expect(allowedExtensions, isNull);
    final file = File(filePath);
    return FilePickerResult([
      PlatformFile(
        path: filePath,
        name: path.basename(filePath),
        size: file.lengthSync(),
      ),
    ]);
  }
}

List<int> _zipOf(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return ZipEncoder().encodeBytes(archive);
}

String _strategyJson({int? versionNumber}) => jsonEncode({
      'versionNumber': versionNumber ?? Settings.versionNumber,
      'mapData': 'ascent',
      'drawingData': const [],
      'agentData': const [],
      'abilityData': const [],
      'textData': const [],
      'imageData': const [],
      'utilityData': const [],
      'pages': const [],
    });

Map<String, dynamic> _line(String id) => DrawingProvider.elementToJson(Line(
      lineStart: const Offset(120, 340),
      lineEnd: const Offset(480, 360),
      color: Colors.red,
      isDotted: false,
      hasArrow: true,
      id: id,
    ));

String _strategyWithPageDrawings({
  required String pageName,
  required List<Map<String, dynamic>> drawings,
}) {
  final page = StrategyPage(
    id: 'page-1',
    name: pageName,
    drawingData: const [],
    agentData: const [],
    abilityData: const [],
    textData: const [],
    imageData: const [],
    utilityData: const [],
    sortIndex: 0,
    isAttack: true,
    settings: StrategySettings(),
  ).toJson('strategy-1');
  return jsonEncode({
    ...jsonDecode(_strategyJson()) as Map,
    'pages': [
      {...page, 'drawingData': drawings},
    ],
  });
}

Future<void> _writeStrategyFile(
  File file, {
  int? versionNumber,
}) async {
  await file.parent.create(recursive: true);
  await file.writeAsString(_strategyJson(versionNumber: versionNumber));
}

Future<File> _zipDirectory({
  required Directory sourceDirectory,
  required String zipPath,
}) async {
  final staging = await sourceDirectory.parent.createTemp('zip-staging-');
  final staged = await sourceDirectory.rename(
    path.join(staging.path, path.basename(sourceDirectory.path)),
  );
  try {
    await zipExportDirectory(zipPath, staging.path);
  } finally {
    await staged.rename(sourceDirectory.path);
    await staging.delete(recursive: true);
  }
  return File(zipPath);
}

Future<void> _writeArchiveManifestFile(
  File file,
  ArchiveManifest manifest,
) async {
  await file.parent.create(recursive: true);
  await file.writeAsString(
    const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
  );
}

ArchiveManifest _buildBrokenFolderTreeManifest() {
  final defaultIcon = ArchiveIconDescriptor.fromIconData(Icons.folder);

  return ArchiveManifest(
    schemaVersion: archiveManifestSchemaVersion,
    archiveType: ArchiveType.folderTree,
    exportedAt: DateTime.utc(2026, 1, 1),
    appVersionNumber: Settings.versionNumber,
    folders: [
      ArchiveFolderEntry(
        manifestId: 'root',
        name: 'Manifest Root',
        parentManifestId: null,
        archivePath: '',
        iconId: FolderIconRegistry.idForLegacyIconData(Icons.folder),
        icon: defaultIcon,
        color: FolderColor.red,
        customColorValue: null,
      ),
      ArchiveFolderEntry(
        manifestId: 'broken-child',
        name: 'Broken Child',
        parentManifestId: 'deep-parent',
        archivePath: 'b',
        iconId: FolderIconRegistry.idForLegacyIconData(Icons.folder),
        icon: defaultIcon,
        color: FolderColor.red,
        customColorValue: null,
      ),
      ArchiveFolderEntry(
        manifestId: 'deep-parent',
        name: 'Deep Parent',
        parentManifestId: 'root',
        archivePath: 'b/c',
        iconId: FolderIconRegistry.idForLegacyIconData(Icons.folder),
        icon: defaultIcon,
        color: FolderColor.red,
        customColorValue: null,
      ),
    ],
    strategies: const [
      ArchiveStrategyEntry(
        name: 'root',
        archivePath: 'root.ica',
        folderManifestId: 'root',
      ),
      ArchiveStrategyEntry(
        name: 'deep',
        archivePath: 'b/c/deep.ica',
        folderManifestId: 'deep-parent',
      ),
    ],
    globals: null,
  );
}

Future<Folder> _createCurrentFolder(
  ProviderContainer container, {
  required String name,
}) async {
  return _createFolder(
    container,
    name: name,
    parentID: null,
    setCurrent: true,
  );
}

Future<Folder> _createFolder(
  ProviderContainer container, {
  required String name,
  required String? parentID,
  IconData icon = Icons.folder,
  int? iconId,
  FolderColor color = FolderColor.red,
  Color? customColor,
  bool setCurrent = false,
}) async {
  final notifier = container.read(folderProvider.notifier);
  final folder = await notifier.createFolder(
    name: name,
    iconId: iconId ?? FolderIconRegistry.idForLegacyIconData(icon),
    color: color,
    customColor: customColor,
    parentID: parentID,
  );

  if (setCurrent) {
    notifier.updateID(folder.id);
  }

  return folder;
}

Future<void> _storeStrategy({
  required String name,
  required String? folderID,
  String? themeProfileId,
  MapThemePalette? themeOverridePalette,
  List<StrategyPage> pages = const [],
}) async {
  final strategy = StrategyData(
    id: 'strategy-$name-${DateTime.now().microsecondsSinceEpoch}',
    name: name,
    mapData: MapValue.ascent,
    versionNumber: Settings.versionNumber,
    lastEdited: DateTime.utc(2026, 1, 1),
    folderID: folderID,
    pages: pages,
    themeProfileId: themeProfileId,
    themeOverridePalette: themeOverridePalette,
  );
  await storedStrategies.put(strategy.id, strategy);
}

Folder _folderByName(String name) {
  return storedFolders.values.firstWhere((folder) => folder.name == name);
}

StrategyData _strategyByName(String name) {
  return storedStrategies.values
      .firstWhere((strategy) => strategy.name == name);
}

Future<void> _clearLibrary() async {
  await closeStoreLibraries();
  await useStoreLibrary();
}
