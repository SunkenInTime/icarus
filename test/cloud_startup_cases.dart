import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/config/cloud_startup.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/welcome_tour_provider.dart';
import 'package:icarus/startup/cloud_bootstrap.dart';
import 'package:icarus/startup/strategy_outbox_files_io.dart'
    show versionKeyOnlyBoxBytes;
import 'package:icarus/startup/web_app_redirect.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart' show MemoryStorage;
import 'package:icarus/widgets/dialogs/auth/auth_dialog.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

import 'library_store/sender_world.dart' show inWorld;
import 'library_store/server_fixtures.dart' show openStore;
import 'library_store/unit_harness.dart'
    show closeStoreLibraries, storedStrategies, useStoreLibrary;

void main() {
  setUpAll(() {
    appProviderContainer = ProviderContainer();
    registerIcarusAdapters(Hive);
  });

  tearDownAll(() => appProviderContainer.dispose());

  group('startCloud', () {
    test('an outbox that will not open leaves the cloud off, unstarted',
        () async {
      var clientsStarted = false;
      final startup = await startCloud(
        openOutboxes: () async => throw HiveError('Wrong checksum'),
        initializeClients: () async => clientsStarted = true,
      );

      expect(startup.isAvailable, isFalse);
      expect(startup.unavailableReason, cloudOutboxUnavailableReason);
      expect(clientsStarted, isFalse);
    });

    test('clients that fail to start leave the cloud off', () async {
      final startup = await startCloud(
        openOutboxes: () async {},
        initializeClients: () async =>
            throw StateError('Failed to load the Convex library'),
      );

      expect(startup.isAvailable, isFalse);
      expect(startup.unavailableReason, cloudClientsUnavailableReason);
    });

    test('the cloud is up when every step succeeds', () async {
      final startup = await startCloud(
        openOutboxes: () async {},
        initializeClients: () async {},
      );

      expect(startup.isAvailable, isTrue);
    });
  });

  group('openCloudOutboxes', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('icarus-outbox-open-');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      await tempDir.delete(recursive: true);
    });

    test('beta protects outstanding strategy edits and media across reloads',
        () async {
      await openCloudOutboxes();
      final storage = MemoryStorage();
      inWorld((world) {
        world.connection = null;
        world.commitMove(1);
      }, storage: storage);
      final pending = await openStore(storage);
      expect(await betaWorkIsSynced(pending), isFalse);
      await pending.close();

      inWorld((world) => world.settle(), storage: storage, addStrategy: false);
      final synced = await openStore(storage);
      addTearDown(synced.close);
      expect(await betaWorkIsSynced(synced), isTrue);
      await Hive.box<dynamic>(HiveBoxNames.cloudMediaOutboxBox)
          .put('pending-image', 'unreadable');
      expect(await betaWorkIsSynced(synced), isFalse);
    });

    test('a write torn by a crash is trimmed and earlier ops survive',
        () async {
      // Two saved ops, then a crash partway through writing a third.
      final box = await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
      await box.put('first-op', 'saved');
      await box.put('second-op', 'also saved');
      await box.close();
      final file =
          File('${tempDir.path}/${HiveBoxNames.strategyOutboxBox}.hive');
      final saved = file.readAsBytesSync();

      final scratch = await Hive.openBox<dynamic>('scratch');
      await scratch.put('torn-op', 'never finished writing');
      await scratch.close();
      final tornFrame = File('${tempDir.path}/scratch.hive').readAsBytesSync();
      file.writeAsBytesSync([
        ...saved,
        ...tornFrame.sublist(0, tornFrame.length ~/ 2),
      ]);

      await openCloudOutboxes();

      final outbox = Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox);
      expect(outbox.get('first-op'), 'saved');
      expect(outbox.get('second-op'), 'also saved');
      expect(outbox.containsKey('torn-op'), isFalse);
    });

    File box() =>
        File('${tempDir.path}/${HiveBoxNames.strategyOutboxBox}.hive');

    Future<void> leaveOnlyTheVersionKey() async {
      await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
      await prepareDurableStrategyOutbox();
      await Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox).close();
      expect(box().lengthSync(), versionKeyOnlyBoxBytes);
    }

    DurableStrategyOutboxStore storeFor(StrategyOutboxOnDisk onDisk) {
      final container = ProviderContainer(overrides: [
        strategyOutboxOnDiskProvider.overrideWith((ref) => onDisk),
      ]);
      addTearDown(container.dispose);
      return container.read(durableStrategyOutboxStoreProvider);
    }

    test(
        'with no strategy outbox file the box is not opened and the outbox is '
        'empty and loaded', () async {
      final onDisk = await openCloudOutboxes(hiveDirectory: tempDir.path);

      expect(onDisk, isA<NoOldWorkOnDisk>());
      expect(Hive.isBoxOpen(HiveBoxNames.strategyOutboxBox), isFalse);
      expect(box().existsSync(), isFalse);
      expect(Hive.isBoxOpen(HiveBoxNames.cloudMediaOutboxBox), isTrue);
      final store = storeFor(onDisk);
      expect(store, isA<EmptyDurableStrategyOutboxStore>());
      expect(store.load().records, isEmpty);
      expect(store.load().issues, isEmpty);
    });

    test('a box holding only its version key is not opened', () async {
      await leaveOnlyTheVersionKey();
      final before = box().readAsBytesSync();

      final onDisk = await openCloudOutboxes(hiveDirectory: tempDir.path);

      expect(onDisk, isA<NoOldWorkOnDisk>());
      expect(Hive.isBoxOpen(HiveBoxNames.strategyOutboxBox), isFalse);
      expect(box().readAsBytesSync(), before);
      expect(storeFor(onDisk), isA<EmptyDurableStrategyOutboxStore>());
    });

    test('a box holding saved work is opened and read', () async {
      final outbox =
          await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
      await outbox.put('saved-op', 'saved');
      await outbox.close();

      final onDisk = await openCloudOutboxes(hiveDirectory: tempDir.path);

      expect(onDisk, isA<OldWorkMayBeOnDisk>());
      expect(
        Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox).get('saved-op'),
        'saved',
      );
      expect(storeFor(onDisk), isA<HiveDurableStrategyOutboxStore>());
    });

    test('a box with a compaction file beside it is opened', () async {
      await leaveOnlyTheVersionKey();
      File('${tempDir.path}/${HiveBoxNames.strategyOutboxBox}.hivec')
          .writeAsBytesSync(box().readAsBytesSync());

      final onDisk = await openCloudOutboxes(hiveDirectory: tempDir.path);

      expect(onDisk, isA<OldWorkMayBeOnDisk>());
      expect(Hive.isBoxOpen(HiveBoxNames.strategyOutboxBox), isTrue);
    });

    test('with no directory to look in, as on the web, the box is opened',
        () async {
      final onDisk = await openCloudOutboxes();

      expect(onDisk, isA<OldWorkMayBeOnDisk>());
      expect(Hive.isBoxOpen(HiveBoxNames.strategyOutboxBox), isTrue);
    });
  });

  group('with the cloud off', () {
    late Directory tempDir;

    setUp(() async {
      AuthProvider.resetTestOverrides();
      tempDir = await Directory.systemTemp.createTemp('icarus-cloud-off-');
      Hive.init(tempDir.path);
      // The local library opened; the cloud outboxes did not.
      await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
      await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
      await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      await MapThemeProfilesProvider.bootstrap();
      await useStoreLibrary();
      final at = DateTime(2026, 9, 1);
      await storedStrategies.put(
        'local-plan',
        StrategyData(
          id: 'local-plan',
          name: 'Local Plan',
          mapData: MapValue.ascent,
          versionNumber: Settings.versionNumber,
          folderID: null,
          pages: const [],
          createdAt: at,
          lastEdited: at,
        ),
      );
    });

    tearDown(() async {
      await closeStoreLibraries();
      await Hive.close();
      await tempDir.delete(recursive: true);
    });

    testWidgets(
        'the local library opens and sign-in says why it is unavailable',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Real auth and queues: none of them may reach Supabase, Convex, or an
      // outbox box, since none of those exist in this run.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cloudStartupProvider.overrideWith(
              (ref) => const CloudStartup.unavailable(
                cloudOutboxUnavailableReason,
              ),
            ),
            platformPolicyProvider.overrideWithValue(PlatformPolicy.desktop),
            appUpdateStatusProvider.overrideWith(
              (ref) async => const UpdateCheckResult(
                isSupported: false,
                isUpdateAvailable: false,
                source: 'test',
              ),
            ),
            desktopUpdateControllerProvider.overrideWithValue(null),
            // The tour has its own tests; here it would cover the library.
            welcomeTourLaunchCheckedProvider.overrideWith((ref) => true),
          ],
          child: const ToastificationWrapper(
            child: ShadApp(home: FolderNavigator()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // What MyApp reads at startup comes up without throwing.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      );
      expect(container.read(strategyOpQueueProvider).durableLoaded, isTrue);
      expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
      expect(container.read(authProvider).isAuthenticated, isFalse);

      expect(find.text('Local Plan'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('library-account-action')));
      await tester.pumpAndSettle();
      expect(find.byType(AuthDialog), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auth-discord-button')));
      await tester.pumpAndSettle();
      expect(find.text(cloudOutboxUnavailableReason), findsOneWidget);
    });
  });
}
