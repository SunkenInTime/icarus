import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' show Scaffold;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/library_export_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/archive_manifest.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:icarus/startup/app_instance.dart';
import 'package:icarus/strategy/export_strategy_reads.dart';
import 'package:icarus/strategy/library_export_incomplete.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:path/path.dart' as path;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

import 'library_rows/generated_strategies.dart';
import 'library_store/unit_harness.dart'
    show closeStoreLibraries, storedFolders, storedStrategies, useStoreLibrary;

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

final _expectedFile = File(
  path.join('test', 'fixtures', 'library_export', 'expected.json'),
);

const _writeExpected = 'ICARUS_WRITE_EXPORT_EXPECTED';

List<Folder> _folders() => [
      Folder(
        name: 'Retakes',
        id: 'folder-1',
        dateCreated: DateTime.utc(2026, 1, 2),
      ),
      Folder(
        name: 'B site',
        id: 'folder-2',
        dateCreated: DateTime.utc(2026, 1, 3),
        parentID: 'folder-1',
      ),
      Folder(
        name: 'Empty',
        id: 'folder-3',
        dateCreated: DateTime.utc(2026, 1, 4),
      ),
    ];

List<StrategyData> _strategies() => [
      generatedStrategy(Optionals.set),
      generatedStrategy(Optionals.unset),
      generatedStrategy(Optionals.set)
          .copyWith(id: 'strategy-deep', name: 'Deep', folderID: 'folder-2'),
    ];

Object? _described(File file) {
  final name = path.basename(file.path);
  if (name == archiveMetadataFileName) {
    return _manifest(jsonDecode(file.readAsStringSync()));
  }
  if (path.extension(name) != '.ica') return 'file';
  final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
  return {
    for (final entry
        in archive.files.toList()..sort((a, b) => a.name.compareTo(b.name)))
      entry.name: path.extension(entry.name) == '.json'
          ? _currentVersion(jsonDecode(utf8.decode(entry.content as List<int>)))
          : 'file',
  };
}

Object? _currentVersion(Object? json) => switch (json) {
      {'versionNumber': final version}
          when version == '${Settings.versionNumber}' =>
        {...json as Map<String, Object?>, 'versionNumber': 'this build'},
      _ => json,
    };

Object? _manifest(Object? json) {
  final ids = <String, String>{};
  String label(Object? id) =>
      ids.putIfAbsent(id as String, () => 'folder ${ids.length + 1}');
  final manifest = {...json as Map<String, Object?>}..remove('exportedAt');
  if (manifest['appVersionNumber'] == Settings.versionNumber) {
    manifest['appVersionNumber'] = 'this build';
  }
  manifest['folders'] = [
    for (final folder in manifest['folders'] as List)
      {
        ...folder as Map<String, Object?>,
        'manifestId': label(folder['manifestId']),
        if (folder['parentManifestId'] case final parent?)
          'parentManifestId': label(parent),
      },
  ];
  manifest['strategies'] = [
    for (final strategy in manifest['strategies'] as List)
      {
        ...strategy as Map<String, Object?>,
        if (strategy['folderManifestId'] case final folder?)
          'folderManifestId': label(folder),
      },
  ];
  return manifest;
}

Map<String, Object?> _tree(Directory root) => {
      for (final file
          in root.listSync(recursive: true).whereType<File>().toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
        path.posix
                .joinAll(path.split(path.relative(file.path, from: root.path))):
            _described(file),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late ProviderContainer container;

  setUpAll(() => appProviderContainer = ProviderContainer());
  tearDownAll(() => appProviderContainer.dispose());

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('icarus-export-contents-');
    final support = await Directory(path.join(temp.path, 'support')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async => support.path);
    Hive.init(path.join(temp.path, 'hive'));
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    await useStoreLibrary();
    const strategies = storedStrategies;
    const folders = storedFolders;
    for (final folder in _folders()) {
      await folders.put(folder.id, folder);
    }
    for (final strategy in _strategies()) {
      await strategies.put(strategy.id, strategy);
    }
    final pictures = await Directory(path.join(
      strategyFolderPath(support.path, 'strategy-set'),
      'images',
    )).create(recursive: true);
    File(path.join(pictures.path, 'strategy-set-picture.png'))
        .writeAsBytesSync([1, 2, 3]);
    File(path.join(pictures.path, 'left-behind.jpg')).writeAsBytesSync([4, 5]);
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOut.new)],
    );
  });

  tearDown(() async {
    container.dispose();
    await closeStoreLibraries();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    await temp.delete(recursive: true);
  });

  Future<Map<String, Object?>> exported([ProviderContainer? reading]) async {
    final service = StrategyImportExportService(reading ?? container);
    final library = await service.buildLibraryExportDirectoryForTest();
    final folder = await service.buildFolderExportDirectoryForTest('folder-1');
    final single = File(path.join(temp.path, 'single.ica'));
    await service.zipStrategy(id: 'strategy-set', outputFilePath: single.path);
    try {
      return {
        'backup': _tree(library),
        'folder export': _tree(folder),
        'single .ica': _described(single),
      };
    } finally {
      await library.delete(recursive: true);
      await folder.delete(recursive: true);
    }
  }

  test(
      'a backup, a folder export and a single .ica hold the same files, '
      'strategy JSON and manifest as main writes', () async {
    final written = await exported();
    if (Platform.environment[_writeExpected] == '1') {
      await _expectedFile.parent.create(recursive: true);
      await _expectedFile.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(written)}\n',
      );
    }
    expect(
      jsonDecode(jsonEncode(written)),
      jsonDecode(await _expectedFile.readAsString()),
    );
  });

  test(
      'a library backup holds the folders as they were when it listed them, '
      'so a folder moved into a new one while the backup is written is still '
      'in it with what it holds', () async {
    final support = path.join(temp.path, 'support');
    const folders = storedFolders;
    const library = LocalLibrary();
    final styled = folders.get('folder-1')!;
    (await library.restyleFolder(
      styled,
      name: styled.name,
      iconId: FolderIconRegistry.defaultId + 3,
      customColor: const Color(0xFF3B82F6),
      color: FolderColor.custom,
    ))
        .orThrow();
    var moved = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async {
      if (!moved) {
        moved = true;
        final scrims = Folder(
          name: 'Scrims',
          id: 'folder-scrims',
          dateCreated: DateTime.utc(2026, 3, 1),
        );
        await folders.put(scrims.id, scrims);
        (await library.moveFolder(folders.get('folder-1')!, scrims.id))
            .orThrow();
      }
      return support;
    });

    final backup = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();
    addTearDown(() => backup.delete(recursive: true));

    expect(moved, isTrue);
    expect(folders.get('folder-1')!.parentID, 'folder-scrims');
    final manifest = ArchiveManifest.fromJson(jsonDecode(File(path.join(
      backup.path,
      libraryBackupRootDirectoryName,
      archiveMetadataFileName,
    )).readAsStringSync()));
    final retakes =
        manifest.folders.singleWhere((folder) => folder.name == 'Retakes');
    final bSite =
        manifest.folders.singleWhere((folder) => folder.name == 'B site');
    expect(retakes.parentManifestId, isNull);
    expect(retakes.iconId, FolderIconRegistry.defaultId + 3);
    expect(retakes.color, FolderColor.custom);
    expect(retakes.customColorValue, 0xFF3B82F6);
    expect(bSite.parentManifestId, retakes.manifestId);
    for (final strategy in manifest.strategies) {
      expect(
        File(path.join(
          backup.path,
          libraryBackupRootDirectoryName,
          strategy.archivePath,
        )).existsSync(),
        isTrue,
        reason: strategy.archivePath,
      );
    }
    expect(
      {
        for (final strategy in manifest.strategies)
          strategy.name: strategy.folderManifestId,
      },
      containsPair('Deep', bSite.manifestId),
    );
    expect(
      manifest.folders.map((folder) => folder.name),
      isNot(contains('Scrims')),
    );
  });

  test(
      'a single .ica exported by a separate instance carries the pictures in '
      "that instance's folder, not the support folder's", () async {
    final instance = await Directory(path.join(temp.path, 'instance')).create();
    final pictures = await Directory(path.join(
      strategyFolderPath(instance.path, 'strategy-set'),
      'images',
    )).create(recursive: true);
    File(path.join(pictures.path, 'strategy-set-picture.png'))
        .writeAsBytesSync([9, 9, 9]);
    decideAppInstance(SeparateInstance(instance.path));
    addTearDown(() => decideAppInstance(const InstalledApp()));

    final single = File(path.join(temp.path, 'separate.ica'));
    await StrategyImportExportService(container)
        .zipStrategy(id: 'strategy-set', outputFilePath: single.path);

    final files = ZipDecoder().decodeBytes(single.readAsBytesSync()).files;
    expect(
      files
          .singleWhere((file) => file.name.endsWith('strategy-set-picture.png'))
          .content,
      [9, 9, 9],
    );
    expect(files.any((file) => file.name.endsWith('left-behind.jpg')), isFalse);
  });

  test(
      'a backup, a folder export and a single .ica read each strategy they '
      'write through the export reader, once', () async {
    final reads = _CountedReads();
    final reading = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      exportStrategyReadsProvider.overrideWithValue(reads),
    ]);
    addTearDown(reading.dispose);

    final written = await exported(reading);

    expect(reads.ids..sort(), [
      'strategy-deep',
      'strategy-deep',
      'strategy-set',
      'strategy-set',
      'strategy-set',
      'strategy-unset',
    ]);
    expect(
      jsonDecode(jsonEncode(written)),
      jsonDecode(await _expectedFile.readAsString()),
    );
  });

  test(
      'a backup or a folder export holding a strategy that cannot be read '
      'stops and names it', () async {
    final reading = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      exportStrategyReadsProvider
          .overrideWithValue(const _OneUnread('strategy-deep')),
    ]);
    addTearDown(reading.dispose);
    final service = StrategyImportExportService(reading);
    final says = isA<LibraryExportIncomplete>().having(
      (refused) => refused.userMessage,
      'userMessage',
      'Export stopped: “Deep” couldn\'t be read. Nothing was exported.',
    );

    await expectLater(
        service.buildLibraryExportDirectoryForTest(), throwsA(says));
    await expectLater(
      service.buildFolderExportDirectoryForTest('folder-1'),
      throwsA(says),
    );
  });

  test('cancelling the save dialog reads no strategy and writes nothing',
      () async {
    final reads = _CountedReads();
    final reading = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      exportStrategyReadsProvider.overrideWithValue(reads),
    ]);
    addTearDown(reading.dispose);
    final dialog = _SaveDialog()..answer.complete(null);
    FilePicker.platform = dialog;
    final service = StrategyImportExportService(reading);

    expect(await service.exportLibrary(), isNull);
    expect(await service.exportFolder(storedFolders.get('folder-1')!), isNull);

    expect(dialog.offered, [endsWith('.zip'), 'Retakes.zip']);
    expect(reads.ids, isEmpty);
  });

  testWidgets(
      'a backup shows its progress until it is saved, and a second press '
      'meanwhile does nothing', (tester) async {
    final reads = _HeldReads();
    final dialog = _SaveDialog();
    final reading = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      exportStrategyReadsProvider.overrideWithValue(reads),
    ]);
    addTearDown(reading.dispose);
    FilePicker.platform = dialog;
    final saved = path.join(temp.path, 'mine.zip');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: reading,
      child: const ToastificationWrapper(
        child: ShadApp(home: Scaffold()),
      ),
    ));
        final export = reading.read(libraryExportProvider);
    final running = export.exportLibrary();
    await export.exportLibrary();
    await tester.pumpAndSettle();
    expect(dialog.offered, hasLength(1));
    expect(find.text('Exporting library...'), findsNothing);

    dialog.answer.complete(saved);
    await _pumpUntilShown(tester, '0 of 3');
    expect(find.text('Exporting library...'), findsOneWidget);

    await export.exportFolder(
      storedFolders.get('folder-1')!,
      store: LibraryWorkspace.local,
    );
    expect(dialog.offered, hasLength(1));

    reads.release.complete();
    await _pumpUntilShown(tester, 'Saved to mine.zip');
    await running;
    expect(File(saved).existsSync(), isTrue);

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Saved to mine.zip'), findsNothing);
  });

  testWidgets('a backup that fails takes its progress away and can be retried',
      (tester) async {
    final reading = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      exportStrategyReadsProvider
          .overrideWithValue(const _OneUnread('strategy-deep')),
    ]);
    addTearDown(reading.dispose);
    final dialog = _SaveDialog()
      ..answer.complete(path.join(temp.path, 'mine.zip'));
    FilePicker.platform = dialog;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: reading,
      child: const ToastificationWrapper(
        child: ShadApp(home: Scaffold()),
      ),
    ));

    final export = reading.read(libraryExportProvider);
    for (var press = 1; press <= 2; press++) {
      await tester.runAsync(
        () => expectLater(
          export.exportLibrary(),
          throwsA(isA<LibraryExportIncomplete>()),
        ),
      );
      expect(dialog.offered, hasLength(press));
    }
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Exporting library...'), findsNothing);
  });
}

Future<void> _pumpUntilShown(WidgetTester tester, String text) async {
  final waited = Stopwatch()..start();
  while (find.text(text).evaluate().isEmpty) {
    if (waited.elapsed > const Duration(seconds: 30)) {
      fail('"$text" is not on screen after ${waited.elapsed}');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

class _SaveDialog extends FilePicker {
  final answer = Completer<String?>();
  final offered = <String?>[];

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) {
    offered.add(fileName);
    return answer.future;
  }
}

final class _HeldReads implements ExportStrategyReads {
  final release = Completer<void>();

  @override
  Future<StrategyData?> read(String strategyId) async {
    await release.future;
    return const HiveExportReads().read(strategyId);
  }
}

final class _OneUnread implements ExportStrategyReads {
  const _OneUnread(this.id);

  final String id;

  @override
  Future<StrategyData?> read(String strategyId) async =>
      strategyId == id ? null : await const HiveExportReads().read(strategyId);
}

final class _CountedReads implements ExportStrategyReads {
  final ids = <String>[];

  @override
  Future<StrategyData?> read(String strategyId) {
    ids.add(strategyId);
    return const HiveExportReads().read(strategyId);
  }
}
