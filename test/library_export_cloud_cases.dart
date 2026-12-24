import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:convex_flutter/convex_flutter.dart' as native;
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/convex_error_codes.dart';
import 'package:icarus/collab/replay_capture_record.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/archive_manifest.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/strategy/export_zip.dart';
import 'package:icarus/strategy/library_export_incomplete.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

import 'library_store/gated_engine.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'library_store/unit_harness.dart'
    show closeStoreLibraries, storedFolders, storedStrategies, useStoreLibrary;

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

final _png = Uint8List.fromList(
  img.encodePng(
    img.fill(img.Image(width: 4, height: 4), color: img.ColorRgb8(1, 2, 3)),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    appProviderContainer = ProviderContainer();
    registerIcarusAdapters(Hive);
  });

  tearDownAll(() {
    appProviderContainer.dispose();
  });

  late Directory tempDir;
  late _CloudRepository repository;
  late _Queue queue;
  late _Uploads uploads;
  late _MediaCache mediaCache;

  ProviderContainer signedIn({
    bool connected = true,
    AuthProvider Function() auth = _SignedIn.new,
    List<Override> more = const [],
  }) {
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(auth),
      // Signed in, My Library's workspace is the cloud one.
      libraryWorkspaceProvider.overrideWith(_CloudWorkspace.new),
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      convexConnectionSnapshotProvider.overrideWithValue(connected),
      strategyOpQueueProvider.overrideWith(() => queue),
      cloudMediaUploadQueueProvider.overrideWith(() => uploads),
      cloudMediaCacheProvider.overrideWith(() => mediaCache),
      ...more,
    ]);
    addTearDown(container.dispose);
    return container;
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-cloud-export-');
    // Cloud images are cached, and imports write theirs, under the app's
    // support folder; keep both inside this test's directory.
    final support =
        await Directory(path.join(tempDir.path, 'support')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => support.path);
    Hive.init(path.join(tempDir.path, 'hive'));
    await useStoreLibrary();
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    await MapThemeProfilesProvider.bootstrap();

    repository = _CloudRepository();
    queue = _Queue();
    uploads = _Uploads();
    mediaCache = _MediaCache({
      for (final id in ['cloud-picture', 'lineup-picture']) id: _png,
    });
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    await tempDir.delete(recursive: true);
  });

  test('library backup holds the cloud library and restores all of it',
      () async {
    await _storeLocalLibrary();
    final container = signedIn();

    final backup = await _zip(
      await StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      path.join(tempDir.path, 'library-backup.zip'),
    );
    expect(repository.scopes, everyElement('owned'));
    await _emptyLocalLibrary();

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(backup.path)]);

    expect(result.issues, isEmpty);
    expect(result.strategiesImported, 4);
    expect(result.foldersCreated, 3);

    // Everything lands in the local library, at the level it had.
    final cloudFolder = _folderByName('Cloud Plays');
    final retakes = _folderByName('Retakes');
    final localFolder = _folderByName('Local Plays');
    expect(cloudFolder.parentID, isNull);
    expect(cloudFolder.color, FolderColor.blue);
    expect(retakes.parentID, cloudFolder.id);
    expect(localFolder.parentID, isNull);
    expect(_strategyByName('Cloud Root').folderID, isNull);
    expect(_strategyByName('Cloud Deep').folderID, retakes.id);
    expect(_strategyByName('Local Root').folderID, isNull);
    expect(_strategyByName('Local In Folder').folderID, localFolder.id);

    await _expectCloudRootRestored(_strategyByName('Cloud Root'));
  });

  test('a backup restores an empty folder and pictures stored as written',
      () async {
    await _storeLocalLibrary();
    final empty = Folder(
      id: 'empty-folder',
      name: 'Empty Plays',
      dateCreated: DateTime.utc(2026, 1, 1),
    );
    await storedFolders.put(empty.id, empty);
    final container = signedIn();

    final backup = await _zip(
      await StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      path.join(tempDir.path, 'library-backup.zip'),
    );

    final entries = {
      for (final entry in ZipDecoder().decodeBytes(await backup.readAsBytes()))
        entry.name: entry,
    };
    expect(
      entries['$libraryBackupRootDirectoryName/folders/Empty Plays/']?.isFile,
      isFalse,
    );
    final cloudRoot = entries.values.singleWhere(
      (entry) =>
          entry.name.startsWith('$libraryBackupRootDirectoryName/') &&
          entry.name.endsWith('/Cloud Root.ica'),
    );
    expect(cloudRoot.compression, CompressionType.none);
    final pictures = ZipDecoder()
        .decodeBytes(cloudRoot.content)
        .where((entry) => entry.name.endsWith('.png'));
    expect(
      pictures.map((entry) => entry.name),
      unorderedEquals(['cloud-picture.png', 'lineup-picture.png']),
    );
    for (final picture in pictures) {
      expect(picture.compression, CompressionType.none, reason: picture.name);
      expect(picture.content, _png, reason: picture.name);
    }

    await _emptyLocalLibrary();
    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(backup.path)]);

    expect(result.issues, isEmpty);
    expect(result.strategiesImported, 4);
    expect(result.foldersCreated, 4);
    expect(_folderByName('Empty Plays').parentID, isNull);
    expect(
      storedStrategies.values.where(
        (strategy) => strategy.folderID == _folderByName('Empty Plays').id,
      ),
      isEmpty,
    );
    await _expectCloudRootRestored(_strategyByName('Cloud Root'));
  });

  test('cloud folder export restores the folder and everything under it',
      () async {
    final container = signedIn();

    final export = await _zip(
      await StrategyImportExportService(container)
          .buildFolderExportDirectoryForTest(
        'cloud-folder',
        store: LibraryWorkspace.cloud,
      ),
      path.join(tempDir.path, 'folder-export.zip'),
    );
    // The user's own folder is read from their inventory, not listed.
    expect(repository.scopes, everyElement('owned'));

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(export.path)]);

    expect(result.issues, isEmpty);
    expect(result.foldersCreated, 2);
    expect(result.strategiesImported, 1);
    final cloudFolder = _folderByName('Cloud Plays');
    final retakes = _folderByName('Retakes');
    expect(cloudFolder.parentID, isNull);
    expect(retakes.parentID, cloudFolder.id);
    expect(_strategyByName('Cloud Deep').folderID, retakes.id);
    expect(
      storedStrategies.values
          .where((strategy) => strategy.name == 'Cloud Root'),
      isEmpty,
    );
  });

  test('a shared cloud folder export lists what the user can open', () async {
    // Shared with the user, the folders are not in their own inventory.
    repository.ownedFolderIds = const {};
    final container = signedIn();

    final export = await _zip(
      await StrategyImportExportService(container)
          .buildFolderExportDirectoryForTest(
        'cloud-folder',
        store: LibraryWorkspace.cloud,
      ),
      path.join(tempDir.path, 'shared-folder-export.zip'),
    );
    expect(repository.scopes, contains('all'));

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(export.path)]);

    expect(result.issues, isEmpty);
    expect(result.foldersCreated, 2);
    expect(
      _strategyByName('Cloud Deep').folderID,
      _folderByName('Retakes').id,
    );
  });

  test('local folder export still finds the folder while signed in', () async {
    await _storeLocalLibrary();
    final container = signedIn();
    final localFolder = _folderByName('Local Plays');

    final export = await _zip(
      await StrategyImportExportService(container)
          .buildFolderExportDirectoryForTest(localFolder.id),
      path.join(tempDir.path, 'local-folder-export.zip'),
    );
    expect(repository.scopes, isEmpty);
    await _emptyLocalLibrary();

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(export.path)]);

    expect(result.issues, isEmpty);
    expect(result.foldersCreated, 1);
    expect(result.strategiesImported, 1);
    expect(
      _strategyByName('Local In Folder').folderID,
      _folderByName('Local Plays').id,
    );
  });

  group('with the library on this computer not opened', () {
    setUp(() => LocalLibrary.source = const LibraryNotOpened());
    tearDown(() => LocalLibrary.source = const NoLocalLibrary());

    test(
        'the backup, a local folder export and a strategy export are '
        'refused, and nothing is written', () async {
      await useStoreLibrary();
      await _storeLocalLibrary();
      final localFolder = _folderByName('Local Plays');
      final strategy = _strategyByName('Local Root');
      LocalLibrary.source = const LibraryNotOpened();
      final container = signedIn();
      final service = StrategyImportExportService(container);
      final out = path.join(tempDir.path, 'refused.ica');

      await expectLater(
        service.buildLibraryExportDirectoryForTest(),
        throwsA(isA<LibraryNotOpenedExport>()),
      );
      await expectLater(
        service.buildFolderExportDirectoryForTest(localFolder.id),
        throwsA(isA<LibraryNotOpenedExport>()),
      );
      Object? strategyRefused;
      try {
        await service.zipStrategy(id: strategy.id, outputFilePath: out);
      } on LibraryNotOpenedExport catch (error) {
        strategyRefused = error;
      }
      expect(strategyRefused, isNotNull);
      expect(File(out).existsSync(), isFalse);
      expect(repository.scopes, isEmpty);
    });
  });

  test(
      'an import whose write ends in doubt keeps its pictures, and the '
      'strategy the store kept has them after a reopen', () async {
    final container = signedIn();
    final staging = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();
    addTearDown(() => staging.delete(recursive: true));
    final ica = staging
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((file) => path.basename(file.path) == 'Cloud Root.ica');
    final storage = MemoryStorage();
    final gate = CommitGate();
    final store = switch (await LibraryStore.open(
      GatedEngine(MemoryEngine(storage), gate),
      canRead: appCanRead,
    )) {
      StoreOpened(:final store) => store,
      StoreNotOpened(:final problem) => fail('$problem'),
    };
    expect(
      await migrateLibraryIntoStore(store, strategies: [], folders: []),
      isA<MigrationFinishedNow>(),
    );
    LocalLibrary.source =
        switch (await StoreLibrary.load(store, lost: (_) {})) {
      StoreLibraryLoaded(:final library) => LibraryInStore(library),
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    addTearDown(() => LocalLibrary.source = const NoLocalLibrary());
    gate.doubtNext = true;

    final result = await StrategyImportExportService(container)
        .loadFromFileDrop([XFile(ica.path)]);

    expect(result.strategiesImported, 0);
    await store.close();
    final reopened = switch (await LibraryStore.open(
      MemoryEngine(storage),
      canRead: appCanRead,
    )) {
      StoreOpened(:final store) => store,
      StoreNotOpened(:final problem) => fail('$problem'),
    };
    addTearDown(reopened.close);
    final again = switch (await StoreLibrary.load(reopened, lost: (_) {})) {
      StoreLibraryLoaded(:final library) => library,
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    final kept = (await again.readStrategy(
      again.summaries.values
          .singleWhere((s) => s.name == 'Cloud Root')
          .publicId,
    ))!;
    await _expectCloudRootRestored(kept);
  });

  Future<void> expectBackupAndFolderExportStop(
    ProviderContainer container,
    String message,
  ) async {
    final service = StrategyImportExportService(container);
    final says = throwsA(
      isA<LibraryExportIncomplete>()
          .having((error) => error.userMessage, 'userMessage', message),
    );
    await expectLater(service.buildLibraryExportDirectoryForTest(), says);
    await expectLater(
      service.buildFolderExportDirectoryForTest(
        'cloud-folder',
        store: LibraryWorkspace.cloud,
      ),
      says,
    );
  }

  const checkConnection = "Couldn't read your cloud library, so nothing was "
      'exported. Check your connection and try again.';

  for (final (how, error) in [
    (
      'the server fails to read',
      const native.ClientError.serverError(
        msg: 'Function execution timed out (maximum duration: 1s)',
      ),
    ),
    ('this build cannot decode', const FormatException('bad row')),
  ]) {
    test('a cloud strategy $how stops an export and is named', () async {
      repository.fullReadErrors['cloud-deep'] = error;
      await expectBackupAndFolderExportStop(
        signedIn(),
        "Export stopped: “Cloud Deep” couldn't be read. Nothing was exported.",
      );
    });
  }

  test('a cloud strategy read that times out blames the connection', () async {
    repository.fullReadErrors['cloud-deep'] = TimeoutException('no answer');
    await expectBackupAndFolderExportStop(signedIn(), checkConnection);
  });

  test('a disk that cannot take the export is not blamed on the cloud',
      () async {
    final container = signedIn();
    mediaCache.onCloudRootImagesCached = () async {
      final images = await PlacedImageProvider.getImageFolder('cloud-root');
      await images.delete(recursive: true);
      await File(images.path).writeAsString('in the way');
    };

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a cloud drawing that cannot be read stops the backup and says where',
      () async {
    repository.damagedDrawingIn.add('cloud-deep');
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          allOf(contains('“Cloud Deep”'), contains('“Page 1”')),
        ),
      ),
    );
  });

  test(
      'a cloud image that cannot be downloaded stops the backup and says where',
      () async {
    mediaCache = _MediaCache({'cloud-picture': _png});
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          "An image in “Cloud Root” wasn't available, so nothing was exported. "
              'Try again later.',
        ),
      ),
    );
  });

  test('a cloud library the server fails to list stops the backup', () async {
    repository.listingError = const native.ClientError.serverError(msg: 'bad');
    await expectBackupAndFolderExportStop(
      signedIn(),
      "Your cloud library couldn't be read, so nothing was exported. Try again "
      'later.',
    );
  });

  test('a cloud library listing that times out blames the connection',
      () async {
    repository.listingError = TimeoutException('no answer');
    await expectBackupAndFolderExportStop(signedIn(), checkConnection);
  });

  test('offline, a signed-in backup stops before asking the cloud', () async {
    final container = signedIn(connected: false);

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(isA<LibraryExportIncomplete>()),
    );
    expect(repository.scopes, isEmpty);
  });

  test('an expired cloud session is not blamed on the connection', () async {
    final auth = _Switchable();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => auth),
      libraryWorkspaceProvider.overrideWith(_CloudWorkspace.new),
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      convexConnectionSnapshotProvider.overrideWithValue(true),
    ]);
    addTearDown(container.dispose);
    container.read(authProvider);
    auth.expireSession();

    await expectBackupAndFolderExportStop(
      container,
      'Your cloud session expired. Reconnect to resume syncing, or sign out.',
    );
  });

  test('a session that expires while strategies are read is said so', () async {
    repository.fullReadErrors['cloud-deep'] = const ConvexFunctionException(
      code: ConvexErrorCode.unauthenticated,
      rawCode: 'UNAUTHENTICATED',
      message: 'Unauthenticated',
    );
    await expectBackupAndFolderExportStop(
      signedIn(),
      'Your cloud session expired. Reconnect to resume syncing, or sign out.',
    );
  });

  test('another account signing in during the backup stops it', () async {
    final auth = _Switchable();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => auth),
      libraryWorkspaceProvider.overrideWith(_CloudWorkspace.new),
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      convexConnectionSnapshotProvider.overrideWithValue(true),
      strategyOpQueueProvider.overrideWith(() => queue),
      cloudMediaUploadQueueProvider.overrideWith(() => uploads),
      cloudMediaCacheProvider.overrideWith(() => mediaCache),
    ]);
    addTearDown(container.dispose);
    // The cloud strategies are read while the backup is written.
    repository.onSnapshotRead = () => auth.signInAs('account-b');

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(isA<LibraryExportIncomplete>()),
    );
  });

  test('signing out while the save dialog is open stops the backup', () async {
    final auth = _Switchable();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(() => auth),
      convexStrategyRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final chosen = path.join(tempDir.path, 'backup.zip');
    FilePicker.platform = _SaveDialogWhile(auth.signOutNow, chosen);

    await expectLater(
      StrategyImportExportService(container).exportLibrary(),
      throwsA(isA<LibraryExportIncomplete>()),
    );
    expect(File(chosen).existsSync(), isFalse);
  });

  test('cloud changes held for review stop the backup', () async {
    queue.unsent = {'cloud-root': _unsent('cloud-root', paused: 1)};
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          contains("haven't synced"),
        ),
      ),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  var replayPages = const ReplayCaptureQueueState();
  tearDown(() => replayPages = const ReplayCaptureQueueState());

  for (final (what, addIssue) in <(String, void Function())>[
    (
      'change',
      () => queue.loadIssues = const [
            DurableOutboxLoadIssue(
              storageKey: 'unreadable',
              error: 'bad record',
            ),
          ],
    ),
    (
      'picture upload',
      () => uploads.loadIssues = const [
            DurableCloudMediaOutboxLoadIssue(
              storageKey: 'unreadable',
              error: 'bad record',
            ),
          ],
    ),
    (
      'replay page',
      () => replayPages = const ReplayCaptureQueueState(unreadable: 1),
    ),
  ]) {
    test(
        'a saved $what that cannot be read is asked about once: the backup '
        'goes ahead without it, or reads nothing', () async {
      addIssue();
      final asked = <CloudStrategyCopy>[];
      var answer = false;
      final container = signedIn(more: [
        replayCaptureQueueProvider
            .overrideWith(() => _ReplayPages(replayPages)),
        copyWithoutUnreadableWorkProvider.overrideWithValue((copy) async {
          asked.add(copy);
          return answer;
        }),
      ]);
      final service = StrategyImportExportService(container);

      await expectLater(
        service.buildLibraryExportDirectoryForTest(),
        throwsA(isA<CloudCopyDeclined>()),
      );
      expect(repository.snapshotsRead, isEmpty);

      answer = true;
      final directory = await service.buildLibraryExportDirectoryForTest();
      addTearDown(() => directory.delete(recursive: true));
      expect(repository.snapshotsRead, isNotEmpty);
      expect(asked, [CloudStrategyCopy.export, CloudStrategyCopy.export]);
    });
  }

  test('a cloud change this device may not have saved stops the backup',
      () async {
    queue.savesFailed = true;
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          contains("can't tell whether every cloud change"),
        ),
      ),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  ReplayCaptureRecord replayPage() => ReplayCaptureRecord(
        id: 'capture',
        accountId: 'account-a',
        strategyId: 'cloud-deep',
        clientId: 'client',
        strategyName: 'Lotus replay',
        mapData: 'lotus',
        folderId: null,
        themeProfileId: null,
        index: 1,
        createsStrategy: false,
        createdAt: DateTime(2026, 12, 24),
        pageId: 'page',
        pageName: 'Round 1',
        isAttack: true,
        settings: const {},
        pageOpId: 'op',
        items: const [],
      );

  test('the backup waits for a replay page still going to the cloud', () async {
    final replayPages = _ReplayPages(
      ReplayCaptureQueueState(captures: [replayPage()]),
    );
    final container = signedIn(auth: _Switchable.new, more: [
      replayCaptureQueueProvider.overrideWith(() => replayPages),
    ]);
    final backup = StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(repository.snapshotsRead, isEmpty);

    replayPages.becomes(const ReplayCaptureQueueState());
    final directory = await backup;
    addTearDown(() => directory.delete(recursive: true));
    expect(repository.snapshotsRead, isNotEmpty);
  });

  test('a replay page that waits for the player stops the backup', () async {
    final container = signedIn(auth: _Switchable.new, more: [
      replayCaptureQueueProvider.overrideWith(
        () => _ReplayPages(ReplayCaptureQueueState(
          captures: [replayPage()],
          stuck: const {'capture': ReplayCaptureStuckCause.device},
        )),
      ),
    ]);

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(isA<LibraryExportIncomplete>()),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  test('changes kept for a strategy deleted elsewhere stop the backup',
      () async {
    // Edited offline, then deleted from another device: the work is not on
    // the server, and the listing no longer names the strategy.
    queue.deletedStrategies = const {'deleted-elsewhere': 2};
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          contains("haven't synced"),
        ),
      ),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  test('the backup holds a strategy folder-by-folder listing would miss',
      () async {
    // As when another device moves it between two folders' listings: the
    // per-folder lists leave it out, the one-moment inventory has it.
    repository.listingMisses.add('cloud-deep');
    final container = signedIn();

    final directory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();
    addTearDown(() => directory.delete(recursive: true));

    final manifest = await _manifest(directory);
    expect(
      manifest.strategies.map((entry) => entry.name),
      unorderedEquals(['Cloud Root', 'Cloud Deep']),
    );
    final retakes =
        manifest.folders.singleWhere((folder) => folder.name == 'Retakes');
    expect(
      manifest.strategies
          .singleWhere((entry) => entry.name == 'Cloud Deep')
          .folderManifestId,
      retakes.manifestId,
    );
  });

  test('a strategy deleted after the inventory was read stops the backup',
      () async {
    repository.deletedAfterInventory.add('cloud-deep');
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          contains('changed while exporting'),
        ),
      ),
    );
  });

  test('an edit held on a strategy the server no longer lists stops it',
      () async {
    // Held for review, the edit is never sent, so the deletion elsewhere is
    // never found: the strategy stays in this account's outbox, not among
    // its deleted strategies, and the server's listing no longer names it.
    queue.unsent = {
      'deleted-elsewhere': _unsent('deleted-elsewhere', paused: 1)
    };
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container)
          .buildLibraryExportDirectoryForTest(),
      throwsA(
        isA<LibraryExportIncomplete>().having(
          (error) => error.userMessage,
          'userMessage',
          contains("haven't synced"),
        ),
      ),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  test('a cloud strategy .ica refuses changes held for review', () async {
    queue.unsent = {'cloud-root': _unsent('cloud-root', paused: 1)};
    FilePicker.platform = _NoSaveDialog();
    final container = signedIn();

    await expectLater(
      StrategyImportExportService(container).exportCloudStrategy('cloud-root'),
      throwsA(isA<CloudWorkNotSent>()),
    );
    expect(repository.snapshotsRead, isEmpty);
  });

  test('signed out, the backup is the local library and asks no cloud',
      () async {
    await _storeLocalLibrary();
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      convexStrategyRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);

    final directory = await StrategyImportExportService(container)
        .buildLibraryExportDirectoryForTest();
    addTearDown(() => directory.delete(recursive: true));

    expect(repository.scopes, isEmpty);
    final manifest = await _manifest(directory);
    expect(
      manifest.strategies.map((entry) => entry.name),
      unorderedEquals(['Local Root', 'Local In Folder']),
    );
  });
}

final _cloudRootPalette = MapThemePalette(
  baseColorValue: 0xFF271406,
  detailColorValue: 0xFFB27C40,
  highlightColorValue: 0xFFF08234,
);

Future<void> _expectCloudRootRestored(StrategyData restored) async {
  expect(restored.mapData, MapValue.ascent);
  expect(restored.themeProfileId, isNull);
  expect(restored.themeOverridePalette, _cloudRootPalette);
  expect(restored.pages.map((page) => page.name), ['Opening', 'Retake']);

  final opening = restored.pages.first;
  expect(opening.imageData.single.pictureId, 'cloud-picture');

  final retake = restored.pages.last;
  final link = retake.lineUpLinks.single;
  expect(link.name, 'Garage smoke');
  expect(link.notes, 'jump throw');
  expect(link.images.single.id, 'lineup-picture');
  expect(retake.lineUpOrigins.single.id, 'origin-1');
  expect(retake.lineUpLandings.single.id, 'landing-1');

  final images = await PlacedImageProvider.getImageFolder(restored.id);
  for (final picture in ['cloud-picture', 'lineup-picture']) {
    final file = File(path.join(images.path, '$picture.png'));
    expect(await file.readAsBytes(), _png, reason: picture);
  }
}

/// A local folder "Local Plays" holding "Local In Folder", and "Local Root"
/// beside it.
Future<void> _storeLocalLibrary() async {
  final folder = Folder(
    id: 'local-folder',
    name: 'Local Plays',
    dateCreated: DateTime.utc(2026, 1, 1),
  );
  await storedFolders.put(folder.id, folder);
  for (final (id, name, folderId) in [
    ('local-root', 'Local Root', null),
    ('local-in-folder', 'Local In Folder', folder.id),
  ]) {
    await storedStrategies.put(
      id,
      StrategyData(
        id: id,
        name: name,
        mapData: MapValue.bind,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: folderId,
        pages: const [],
      ),
    );
  }
}

Future<void> _emptyLocalLibrary() async {
  await _clearLibrary();
}

/// Zips [stagingDirectory] as the export actions do, then removes it.
Future<File> _zip(Directory stagingDirectory, String zipPath) async {
  await zipExportDirectory(zipPath, stagingDirectory.path);
  await stagingDirectory.delete(recursive: true);
  return File(zipPath);
}

Future<ArchiveManifest> _manifest(Directory stagingDirectory) async {
  final file = File(path.join(
    stagingDirectory.path,
    libraryBackupRootDirectoryName,
    archiveMetadataFileName,
  ));
  return ArchiveManifest.fromJson(
    jsonDecode(await file.readAsString()) as Map<String, dynamic>,
  );
}

Folder _folderByName(String name) =>
    storedFolders.values.singleWhere((folder) => folder.name == name);

StrategyData _strategyByName(String name) =>
    storedStrategies.values.singleWhere((strategy) => strategy.name == name);

StrategyOutboxSummary _unsent(String strategyId, {int paused = 0}) =>
    StrategyOutboxSummary(
      strategyPublicId: strategyId,
      queuedCount: paused == 0 ? 1 : 0,
      inFlightCount: 0,
      pausedCount: paused,
      attentionCount: 0,
      successorCount: 0,
    );

class _NoSaveDialog extends FilePicker {
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async =>
      null;
}

class _SaveDialogWhile extends FilePicker {
  _SaveDialogWhile(this.itIsOpen, this.answer);

  final void Function() itIsOpen;
  final String answer;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    itIsOpen();
    return answer;
  }
}

class _SignedIn extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: null,
      );
}

class _Switchable extends AuthProvider {
  @override
  AppAuthState build() => _signedInAs('account-a');

  void signInAs(String accountId) => state = _signedInAs(accountId);

  void expireSession() => state = state.copyWith(
        isConvexUserReady: false,
        activeAuthIncidentId: 1,
      );

  void signOutNow() => state = AppAuthState.fromSession(null);
}

AppAuthState _signedInAs(String accountId) => AppAuthState(
      isLoading: false,
      isAuthenticated: true,
      isConvexUserReady: true,
      convexAuthStatus: ConvexAuthStatus.ready,
      user: User(
        id: accountId,
        appMetadata: const <String, dynamic>{},
        userMetadata: const <String, dynamic>{},
        aud: 'authenticated',
        createdAt: '2026-01-01T00:00:00.000Z',
      ),
    );

class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: false,
        isConvexUserReady: false,
        convexAuthStatus: ConvexAuthStatus.signedOut,
        user: null,
      );
}

class _CloudWorkspace extends LibraryWorkspaceNotifier {
  @override
  LibraryWorkspace build() => LibraryWorkspace.cloud;
}

/// This device's op queue, holding [unsent] of the account's work when it
/// is first read.
class _Queue extends StrategyOpQueueNotifier {
  Map<String, StrategyOutboxSummary> unsent = const {};
  List<DurableOutboxLoadIssue> loadIssues = const [];
  bool savesFailed = false;

  /// Unsent changes kept for strategies deleted elsewhere, by strategy.
  Map<String, int> deletedStrategies = const {};

  @override
  StrategyOpQueueState build() => StrategyOpQueueState(
        durableLoaded: true,
        loadIssues: loadIssues,
        hasDurabilityFailure: savesFailed,
        accountOutbox: AccountStrategyOutboxSummary(
          strategies: unsent,
          deletedStrategies: deletedStrategies,
        ),
      );
}

class _ReplayPages extends ReplayCaptureQueue {
  _ReplayPages(this._now);

  ReplayCaptureQueueState _now;

  void becomes(ReplayCaptureQueueState next) => state = _now = next;

  @override
  ReplayCaptureQueueState build() => _now;
}

class _Uploads extends CloudMediaUploadQueueNotifier {
  List<DurableCloudMediaOutboxLoadIssue> loadIssues = const [];

  @override
  CloudMediaUploadQueueState build() => CloudMediaUploadQueueState(
        jobs: const [],
        isProcessing: false,
        loadIssues: loadIssues,
      );
}

/// Serves the pictures in [bytesById] as downloads; any other fails.
class _MediaCache extends CloudMediaCacheNotifier {
  _MediaCache(this.bytesById);

  final Map<String, Uint8List> bytesById;

  Future<void> Function()? onCloudRootImagesCached;

  @override
  Future<bool> ensureAssetIdsCached({
    required String strategyId,
    required String strategyPublicId,
    required Map<String, RemoteImageAsset> assetsById,
    required Iterable<String> assetIds,
  }) async {
    final cached = await super.ensureAssetIdsCached(
      strategyId: strategyId,
      strategyPublicId: strategyPublicId,
      assetsById: assetsById,
      assetIds: assetIds,
    );
    if (strategyId == 'cloud-root') await onCloudRootImagesCached?.call();
    return cached;
  }

  @override
  Future<File?> ensureAssetCached({
    required String strategyId,
    required String strategyPublicId,
    required RemoteImageAsset asset,
  }) async {
    final bytes = bytesById[asset.publicId];
    if (bytes == null) return null;
    final file = File(await localAssetPath(
      strategyId: strategyId,
      assetId: asset.publicId,
      fileExtension: asset.fileExtension,
    ));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return file;
  }
}

/// The signed-in user's cloud library: "Cloud Root" at the top level, with
/// two pages, an image and a lineup, and the folder "Cloud Plays" holding
/// "Retakes", which holds "Cloud Deep".
class _CloudRepository extends Fake implements ConvexStrategyRepository {
  final scopes = <String>[];
  final snapshotsRead = <String>[];

  void Function()? onSnapshotRead;
  final fullReadErrors = <String, Object>{};
  final damagedDrawingIn = <String>{};
  Object? listingError;

  /// The folders the user owns, and so their inventory holds; any other is
  /// shared with them.
  Set<String> ownedFolderIds = {'cloud-folder', 'cloud-subfolder'};

  /// Strategies the per-folder listings leave out.
  final listingMisses = <String>{};

  /// Strategies deleted once the inventory was read.
  final deletedAfterInventory = <String>{};

  static final _created = DateTime.utc(2026, 9, 1);

  static final _folders = <CloudFolderEntry>[
    _folderEntry(Folder(
      id: 'cloud-folder',
      name: 'Cloud Plays',
      dateCreated: _created,
      color: FolderColor.blue,
    )),
    _folderEntry(Folder(
      id: 'cloud-subfolder',
      name: 'Retakes',
      dateCreated: _created,
      parentID: 'cloud-folder',
    )),
  ];

  static final _strategies = <CloudStrategyEntry>[
    _strategyEntry('cloud-root', 'Cloud Root', null),
    _strategyEntry('cloud-deep', 'Cloud Deep', 'cloud-subfolder'),
  ];

  static CloudFolderEntry _folderEntry(Folder folder) => (
        folder: folder,
        role: 'owner',
        strategyCount: 1,
        mapPeeks: const <MapValue>[],
        agentTypes: const <AgentType>[],
        newestEditAt: null,
      );

  static CloudStrategyEntry _strategyEntry(
    String id,
    String name,
    String? folderId,
  ) =>
      (
        strategy: StrategyData(
          id: id,
          name: name,
          mapData: MapValue.ascent,
          versionNumber: Settings.versionNumber,
          lastEdited: _created,
          folderID: folderId,
        ),
        revision: 1,
        role: 'owner',
        attackLabel: 'attack',
        agentTypes: const [],
      );

  @override
  Future<List<CloudFolderEntry>> fetchFolders({String scope = 'owned'}) async {
    scopes.add(scope);
    if (listingError case final error?) throw error;
    return _folders;
  }

  @override
  Future<List<CloudStrategyEntry>> fetchStrategiesForFolder(
    String? folderPublicId, {
    String scope = 'owned',
  }) async {
    scopes.add(scope);
    return [
      for (final entry in _strategies)
        if (entry.strategy.folderID == folderPublicId &&
            !listingMisses.contains(entry.strategy.id))
          entry,
    ];
  }

  @override
  Future<CloudLibraryInventory> fetchInventory() async {
    if (listingError case final error?) throw error;
    bool owned(String? folderId) =>
        folderId == null || ownedFolderIds.contains(folderId);
    return (
      folders: {
        for (final entry in _folders)
          if (owned(entry.folder.id)) entry.folder.id: entry.folder.parentID,
      },
      strategies: {
        for (final entry in _strategies)
          if (owned(entry.strategy.folderID))
            entry.strategy.id: entry.strategy.folderID,
      },
    );
  }

  @override
  Future<RemoteFullStrategySnapshot> fetchFullSnapshot(
    String strategyPublicId, {
    String? shareToken,
    bool forOfflineCopy = false,
  }) async {
    if (fullReadErrors[strategyPublicId] case final error?) throw error;
    if (deletedAfterInventory.contains(strategyPublicId)) {
      throw const ConvexFunctionException(
        code: ConvexErrorCode.notFound,
        rawCode: 'NOT_FOUND',
        message: 'Strategy not found',
      );
    }
    snapshotsRead.add(strategyPublicId);
    onSnapshotRead?.call();
    final name = _strategies
        .singleWhere((entry) => entry.strategy.id == strategyPublicId)
        .strategy
        .name;
    final isRoot = strategyPublicId == 'cloud-root';

    RemoteFullPage page(String id, String name, int sortIndex) =>
        RemoteFullPage(
          page: RemotePage(
            publicId: id,
            strategyPublicId: strategyPublicId,
            name: name,
            sortIndex: sortIndex,
            isAttack: true,
            revision: 1,
            createdAt: _created,
            updatedAt: _created,
          ),
          content: RemotePageContent(
            revision: 1,
            createdAt: _created,
            updatedAt: _created,
          ),
        );

    RemoteImageAsset asset(String id) => RemoteImageAsset(
          publicId: id,
          fileExtension: '.png',
          width: 4,
          height: 4,
          url: 'https://media.example.com/$id.png',
          legacyStoragePath: null,
        );

    if (!isRoot) {
      return RemoteFullStrategySnapshot(
        header: _header(strategyPublicId, name),
        pages: [page('$strategyPublicId-page', 'Page 1', 0)],
        elementsByPage: {
          if (damagedDrawingIn.contains(strategyPublicId))
            '$strategyPublicId-page': [
              RemoteElement(
                publicId: 'spray',
                strategyPublicId: strategyPublicId,
                pagePublicId: '$strategyPublicId-page',
                elementType: 'drawing',
                payload: cloudElementPayload(
                  kind: 'drawing',
                  data: {'type': 'sprayDrawing', 'id': 'spray'},
                ),
                sortIndex: 0,
                revision: 1,
                deleted: false,
              ),
            ],
        },
        lineupsByPage: const {},
        assetsById: const {},
      );
    }

    final lineups = cloudLineupRows(LineUpGraph(
      origins: [
        LineUpOrigin(
          id: 'origin-1',
          agent: PlacedAgent(
            id: 'agent-1',
            type: AgentType.sova,
            position: const Offset(10, 20),
            lineUpID: 'origin-1',
          ),
        ),
      ],
      landings: [
        LineUpLanding(
          id: 'landing-1',
          ability: PlacedAbility(
            id: 'ability-1',
            data: AgentData.agents[AgentType.sova]!.abilities[2],
            position: const Offset(30, 40),
            lineUpID: 'landing-1',
          ),
        ),
      ],
      links: [
        LineUpLink(
          id: 'link-1',
          originId: 'origin-1',
          landingId: 'landing-1',
          name: 'Garage smoke',
          notes: 'jump throw',
          images: [
            SimpleImageData(id: 'lineup-picture', fileExtension: '.png'),
          ],
        ),
      ],
    )).rows;

    return RemoteFullStrategySnapshot(
      header: RemoteStrategyHeader(
        publicId: strategyPublicId,
        name: name,
        mapData: Maps.mapNames[MapValue.ascent]!,
        revision: 1,
        createdAt: _created,
        updatedAt: _created,
        themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        themeOverridePalette: _cloudRootPalette.toJson(),
      ),
      // Out of order on purpose: the backup keeps the strategy's order.
      pages: [page('retake', 'Retake', 1), page('opening', 'Opening', 0)],
      elementsByPage: {
        'opening': [
          RemoteElement(
            publicId: 'cloud-picture',
            strategyPublicId: strategyPublicId,
            pagePublicId: 'opening',
            elementType: 'image',
            payload: cloudElementPayload(
              kind: 'image',
              data: cloudImagePayloadFromPlacedImage(PlacedImage(
                id: 'cloud-picture',
                position: const Offset(500, 500),
                aspectRatio: 1,
                scale: 100,
                fileExtension: '.png',
              )),
            ),
            sortIndex: 0,
            revision: 1,
            deleted: false,
          ),
        ],
      },
      lineupsByPage: {
        'retake': [
          for (final row in lineups)
            RemoteLineup(
              publicId: row.publicId,
              strategyPublicId: strategyPublicId,
              pagePublicId: 'retake',
              payload: row.payload,
              sortIndex: 0,
              revision: 1,
              deleted: false,
            ),
        ],
      },
      assetsById: {
        for (final id in ['cloud-picture', 'lineup-picture']) id: asset(id),
      },
    );
  }

  RemoteStrategyHeader _header(String id, String name) => RemoteStrategyHeader(
        publicId: id,
        name: name,
        mapData: Maps.mapNames[MapValue.ascent]!,
        revision: 1,
        createdAt: _created,
        updatedAt: _created,
      );
}

Future<void> _clearLibrary() async {
  await closeStoreLibraries();
  await useStoreLibrary();
}
