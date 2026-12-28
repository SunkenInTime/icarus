import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/l10n/cloud_sync_error_text.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/welcome_tour_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/dialogs/auth/auth_dialog.dart';
import 'package:icarus/widgets/dialogs/strategy/create_strategy_dialog.dart';
import 'package:icarus/widgets/dialogs/strategy/delete_strategy_alert_dialog.dart';
import 'package:icarus/widgets/dialogs/web_beta_dialog.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

import '../library_store/unit_harness.dart'
    show closeStoreLibraries, storedFolders, storedStrategies, useStoreLibrary;

/// The library as a user reaches it: the real FolderNavigator, workspace,
/// navigation, and create dialogs. Only auth and the Convex repository are
/// stand-ins.
/// A tile the dialog shows without opening Out of rotation, whichever maps
/// are in the pool this act.
Finder _tileInThePool() => find.byKey(
      ValueKey(
          'create-strategy-map-${Maps.mapNames[Maps.availableMaps.first]}'),
    );

final _english = lookupAppLocalizations(const Locale('en'));

void main() {
  late Directory tempDir;

  setUpAll(() => registerIcarusAdapters(Hive));

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-web-beta-');
    Hive.init(tempDir.path);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
    await Hive.openBox<dynamic>(HiveBoxNames.cloudMediaOutboxBox);
    // A new strategy takes the default theme and preferences.
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();
    await useStoreLibrary();
    // A strategy and folder already saved in this browser (or on this
    // computer).
    final local = _strategy('local-plan', 'Local Plan');
    await storedStrategies.put(local.id, local);
    final folder = Folder(
      name: 'Local Folder',
      id: 'local-folder',
      dateCreated: DateTime(2026, 9, 1),
      color: FolderColor.blue,
    );
    await storedFolders.put(folder.id, folder);
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<List<Object>> localLibrary(WidgetTester tester) async => [
        for (final strategy in storedStrategies.values)
          (
            strategy.id,
            strategy.name,
            strategy.folderID,
            strategy.lastEdited,
            strategy.pages.length,
          ),
        for (final folder in storedFolders.values)
          (folder.id, folder.name, folder.parentID, folder.color),
      ];

  group('web beta', () {
    testWidgets('a visitor with no account makes a strategy in this browser',
        (tester) async {
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
      );

      expect(find.text('Local Plan'), findsOneWidget);
      expect(find.byKey(const ValueKey('web-beta-tag')), findsOneWidget);
      // They're told where it lives, and how to keep it.
      await tester.tap(find.byKey(const ValueKey('guest-library-log-in')));
      await tester.pumpAndSettle();
      expect(find.byType(AuthDialog), findsOneWidget);
      Navigator.of(tester.element(find.byType(AuthDialog))).pop();
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      );
      await tester.runAsync(
        () => container
            .read(strategyProvider.notifier)
            .createNewStrategy(map: MapValue.ascent, name: 'Guest Plan'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Guest Plan'), findsOneWidget);
      expect(app.repository.calls, isEmpty);
    });

    testWidgets(
        'a visitor deletes a strategy in this browser and the dialog closes',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
        overrides: [imageFilesOnDeviceProvider.overrideWithValue(false)],
      );

      final context = tester.element(find.byType(FolderNavigator));
      final container = ProviderScope.containerOf(context);
      await tester.runAsync(
        () => container
            .read(pinnedItemsProvider.notifier)
            .togglePin('local-plan'),
      );

      showDialog<void>(
        context: context,
        builder: (_) => const DeleteStrategyAlertDialog(
          strategyID: 'local-plan',
          name: 'Local Plan',
          source: StrategySource.local,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DeleteStrategyAlertDialog), findsOneWidget);

      // The pin is written to disk, so the delete runs in real time.
      await tester.runAsync(
        () => tester.tap(find.byKey(const ValueKey('delete-strategy-confirm'))),
      );
      final failure = find.byKey(const ValueKey('delete-strategy-failure'));
      final waited = Stopwatch()..start();
      while (find.byType(DeleteStrategyAlertDialog).evaluate().isNotEmpty &&
          failure.evaluate().isEmpty &&
          waited.elapsed < const Duration(seconds: 30)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(failure, findsNothing);
      expect(find.byType(DeleteStrategyAlertDialog), findsNothing);
      expect(storedStrategies.get('local-plan'), isNull);
      expect(
          container.read(pinnedItemsProvider), isNot(contains('local-plan')));
    });

    testWidgets('a visitor deletes a folder holding a strategy in this browser',
        (tester) async {
      final nested = _strategy('nested-plan', 'Nested Plan')
          .copyWith(folderID: 'local-folder');
      await tester.runAsync(() => storedStrategies.put(nested.id, nested));

      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
        overrides: [imageFilesOnDeviceProvider.overrideWithValue(false)],
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      );
      await tester.runAsync(() async {
        await container
            .read(pinnedItemsProvider.notifier)
            .togglePin('nested-plan');
        await container
            .read(pinnedItemsProvider.notifier)
            .togglePin('local-folder');
      });

      final result = await tester.runAsync(
        () => container
            .read(folderProvider.notifier)
            .deleteFolder('local-folder'),
      );
      await tester.pumpAndSettle();

      expect(result!.didSucceed, isTrue);
      expect(storedFolders.get('local-folder'), isNull);
      expect(storedStrategies.get('nested-plan'), isNull);
      expect(
        container.read(pinnedItemsProvider),
        isNot(contains('nested-plan')),
      );
      expect(
        container.read(pinnedItemsProvider),
        isNot(contains('local-folder')),
      );
    });

    testWidgets('an empty guest library offers a start, not a login',
        (tester) async {
      await tester.runAsync(() async {
        await storedStrategies.delete('local-plan');
        await storedFolders.delete('local-folder');
      });
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
      );

      expect(
        find.byKey(const ValueKey('library-empty-create-strategy')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('guest-library-banner')), findsNothing);
    });

    testWidgets('restoring, then configuring, then ready lands on the cloud',
        (tester) async {
      final before = await localLibrary(tester);
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _restoring,
        settle: false,
      );

      // No login prompt flashes at a returning user.
      expect(find.byKey(const ValueKey('cloud-loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('library-empty-state')), findsNothing);

      app.auth.set(_configuring);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('cloud-loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('library-empty-state')), findsNothing);

      app.auth.set(_ready);
      await tester.pumpAndSettle();
      expect(app.workspace, LibraryWorkspace.cloud);
      expect(find.text('Cloud Plan'), findsOneWidget);
      // Not in the account yet, so it says where it is.
      expect(find.text('Local Plan'), findsOneWidget);
      expect(find.text('On this device'), findsOneWidget);
      expect(await localLibrary(tester), before);
    });

    testWidgets(
        'ready auth while the workspace is still local creates in the cloud',
        (tester) async {
      final before = await localLibrary(tester);
      // The real workspace notifier starts local; the navigator moves it.
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _ready,
      );
      expect(app.workspace, LibraryWorkspace.cloud);

      await tester.tap(find.byKey(const ValueKey('library-new-strategy')));
      await tester.pumpAndSettle();
      await tester.tap(_tileInThePool());
      await _settleToasts(tester);
      expect(app.repository.calls, ['createStrategyWithInitialPage']);

      await tester.tap(find.byKey(const ValueKey('library-new-menu')));
      await tester.pumpAndSettle();
      // Import and export stay in the desktop app.
      expect(find.text('Import .ica'), findsNothing);
      expect(find.text('Import Backup'), findsNothing);
      expect(find.text('Export Library'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('library-new-folder')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('folder-edit-submit')));
      await tester.pumpAndSettle();
      expect(
        app.repository.calls,
        ['createStrategyWithInitialPage', 'createFolder'],
      );

      expect(await localLibrary(tester), before);
    });

    testWidgets('losing the cloud with the map picker open saves nothing here',
        (tester) async {
      final before = await localLibrary(tester);
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _ready,
      );

      await tester.tap(find.byKey(const ValueKey('library-new-strategy')));
      await tester.pumpAndSettle();
      app.auth.set(_unreachable);
      await tester.pump();

      await tester.tap(_tileInThePool());
      await tester.pumpAndSettle();
      expect(find.text("Couldn't create strategy right now."), findsOneWidget);
      await _settleToasts(tester);

      expect(app.repository.calls, isEmpty);
      expect(await localLibrary(tester), before);
    });

    testWidgets('losing the cloud with the folder dialog open saves nothing here',
        (tester) async {
      final before = await localLibrary(tester);
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _ready,
      );

      await tester.tap(find.byKey(const ValueKey('library-new-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-new-folder')));
      await tester.pumpAndSettle();
      app.auth.set(_unreachable);
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('folder-edit-submit')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('folder-edit-failure')), findsOneWidget);
      expect(app.repository.calls, isEmpty);
      expect(await localLibrary(tester), before);
    });

    testWidgets('logging in from inside a guest folder lands on the account',
        (tester) async {
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      );
      container.read(folderProvider.notifier).openFolder(
            folderId: 'local-folder',
            store: LibraryWorkspace.local,
          );
      await tester.pumpAndSettle();

      app.auth.set(_ready);
      await tester.pumpAndSettle();

      expect(app.workspace, LibraryWorkspace.cloud);
      expect(container.read(folderProvider), isNull);
      expect(find.text('Cloud Plan'), findsOneWidget);
    });

    testWidgets('signed in without the cloud offers a retry, not a login',
        (tester) async {
      final app = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _unreachable,
      );

      expect(
        find.byKey(const ValueKey('library-cloud-unreachable')),
        findsOneWidget,
      );
      expect(find.text("Couldn't connect to cloud sync. Please retry."),
          findsOneWidget);
      expect(find.byType(AuthDialog), findsNothing);

      await tester.tap(find.byKey(const ValueKey('library-cloud-retry')));
      await tester.pumpAndSettle();
      expect(app.auth.reinitializeCalls, 1);

      // Shared cannot open either, and still never asks for a second login.
      await tester.tap(find.byKey(const ValueKey('library-tab-shared')));
      await tester.pumpAndSettle();
      expect(find.byType(AuthDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('library-cloud-unreachable')),
        findsOneWidget,
      );
    });

    testWidgets('a server that needs a newer Icarus offers no retry',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _unreachable.copyWith(
          errorMessage: clientUpgradeRequiredMessage(_english),
        ),
      );
      ProviderScope.containerOf(tester.element(find.byType(FolderNavigator)))
          .read(clientUpgradeRequiredProvider.notifier)
          .noteError(clientUpgradeRequiredQueueError);
      await tester.pumpAndSettle();

      expect(
          find.text('Your cloud library needs a newer Icarus'), findsOneWidget);
      // Tests run as desktop, where this harness knows of no update yet.
      expect(
        find.text(clientUpgradeRequiredMessage(
          _english,
          update: ClientUpdateAvailability.unavailable,
        )),
        findsOneWidget,
      );
      expect(find.text('Check again'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-cloud-retry')), findsNothing);
    });

    testWidgets('Beta tag explains what is desktop-only', (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.webBeta,
        auth: _signedOut,
      );

      await tester.tap(find.byKey(const ValueKey('web-beta-tag')));
      await tester.pumpAndSettle();

      expect(find.byType(WebBetaDialog), findsOneWidget);
      expect(find.text('Icarus web beta'), findsOneWidget);
      // Replays need the desktop's decoder and files on disk.
      expect(find.byKey(const ValueKey('library-tab-replays')), findsNothing);
      expect(find.text('Desktop-only for now'), findsOneWidget);
      expect(
        find.text(
          'Export · Import · Drag and drop · Replays',
        ),
        findsOneWidget,
      );
      // Nothing is waiting to come, so the list is not drawn.
      expect(find.text('Coming to the web beta'), findsNothing);
      expect(find.textContaining('Adding images'), findsNothing);
      expect(find.byKey(const ValueKey('web-beta-download')), findsOneWidget);
    });
  });

  group('desktop', () {
    testWidgets('signed out, the local library is listed with no Beta tag',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.desktop,
        auth: _signedOut,
      );

      expect(find.text('Local Plan'), findsOneWidget);
      expect(find.text('Local Folder'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-empty-state')), findsNothing);
      expect(find.byKey(const ValueKey('web-beta-tag')), findsNothing);
      expect(
          find.byKey(const ValueKey('library-new-strategy')), findsOneWidget);
      expect(find.byKey(const ValueKey('library-tab-replays')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('library-new-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Import .ica'), findsOneWidget);
      expect(find.text('Import Backup'), findsOneWidget);
      expect(find.text('Export Library'), findsOneWidget);
    });

    group('when the library on this computer could not be opened', () {
      final notOpened = [
        libraryOnStoreProvider.overrideWith(
          (ref) => LibraryNotServed(
            why: 'the copy stopped',
            oldLibraryFolder: '/home/me/icarus',
            tryAgain: () async {},
            tries: 1,
          ),
        ),
      ];
      bool offersNewStrategy(WidgetTester tester) => tester
          .widget<ShadButton>(
            find.byKey(const ValueKey('library-new-strategy')),
          )
          .enabled;
      final mapPicker = find.byType(CreateStrategyDialog);

      testWidgets('signed out, nothing new is offered that could not be saved',
          (tester) async {
        final library = await _pumpLibrary(
          tester,
          policy: PlatformPolicy.desktop,
          auth: _signedOut,
          overrides: notOpened,
        );
        expect(offersNewStrategy(tester), isFalse);
        await tester.tap(
          find.byKey(const ValueKey('library-new-strategy')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(mapPicker, findsNothing);

        library.auth.set(_ready);
        await tester.pumpAndSettle();
        expect(offersNewStrategy(tester), isTrue);
      });

      testWidgets('signed in, a cloud strategy can still be made',
          (tester) async {
        await _pumpLibrary(
          tester,
          policy: PlatformPolicy.desktop,
          auth: _ready,
          overrides: notOpened,
        );
        await tester.tap(find.byKey(const ValueKey('library-new-strategy')));
        await tester.pumpAndSettle();
        expect(mapPicker, findsOneWidget);
      });
    });

    testWidgets('signed in, local and cloud strategies sit side by side',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.desktop,
        auth: _ready,
      );

      expect(find.text('Cloud Plan'), findsOneWidget);
      expect(find.text('Local Plan'), findsOneWidget);
      expect(find.byKey(const ValueKey('web-beta-tag')), findsNothing);
    });

    testWidgets('signed in, local work offers to move to the cloud',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.desktop,
        auth: _ready,
      );

      // The folder says it is only on this computer, as the strategy does.
      expect(find.byTooltip('Saved only on this computer'), findsNWidgets(2));
      await tester.tap(find.text('Local Plan'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Move to cloud'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local Folder'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Move to cloud'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      // A cloud strategy is already there.
      await tester.tap(find.text('Cloud Plan'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Move to cloud'), findsNothing);
    });

    testWidgets('signed out, nothing offers to move to the cloud',
        (tester) async {
      await _pumpLibrary(
        tester,
        policy: PlatformPolicy.desktop,
        auth: _signedOut,
      );

      expect(find.byTooltip('Saved only on this computer'), findsNothing);
      await tester.tap(find.text('Local Plan'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Move to cloud'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local Folder'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Move to cloud'), findsNothing);
    });

    testWidgets('a local strategy asked for stays local while signed in',
        (tester) async {
      final library = await _pumpLibrary(
        tester,
        policy: PlatformPolicy.desktop,
        auth: _ready,
      );
      expect(library.workspace, LibraryWorkspace.cloud);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      );

      // A signed-out replay capture writes its pages into the local
      // library, so the strategy it starts must be there whichever store
      // the library has selected.
      final strategy = (await tester.runAsync(() => container
          .read(strategyProvider.notifier)
          .createNewStrategy(
              map: MapValue.ascent, name: 'Ascent replay', local: true)))!;

      expect(library.repository.calls, isEmpty);
      expect(
        storedStrategies.get(strategy.id),
        isNotNull,
      );
    });
  });

  group('PlatformPolicy', () {
    test('desktop offers every feature', () {
      for (final feature in PlatformFeature.values) {
        expect(PlatformPolicy.desktop.supports(feature), isTrue);
        expect(PlatformPolicy.desktop.unavailableMessage(_english, feature),
            isNull);
      }
    });

    test('web beta names the feature and why it is missing', () {
      const policy = PlatformPolicy.webBeta;
      expect(
        policy.unavailableMessage(_english, PlatformFeature.exportFiles),
        'Export is desktop-only for now.',
      );
    });

    test('web beta adds images and lineups', () {
      const policy = PlatformPolicy.webBeta;
      for (final feature in [
        PlatformFeature.addImages,
        PlatformFeature.addLineups,
      ]) {
        expect(policy.supports(feature), isTrue);
        expect(policy.unavailableMessage(_english, feature), isNull);
      }
      expect(policy.comingToWebBeta, isEmpty);
    });

    test('a feature coming to the web beta says so', () {
      const policy = PlatformPolicy(
        isWebBeta: true,
        allowsLocalLibrary: true,
        desktopOnly: {},
        comingToWebBeta: {PlatformFeature.addLineups},
      );
      expect(policy.supports(PlatformFeature.addLineups), isFalse);
      expect(
        policy.unavailableMessage(_english, PlatformFeature.addLineups),
        'Adding lineups is coming to the web beta.',
      );
    });
  });
}

const _signedOut = AppAuthState(
  isLoading: false,
  isAuthenticated: false,
  isConvexUserReady: false,
  convexAuthStatus: ConvexAuthStatus.signedOut,
  user: null,
);

const _restoring = AppAuthState(
  isLoading: true,
  isAuthenticated: false,
  isConvexUserReady: false,
  convexAuthStatus: ConvexAuthStatus.signedOut,
  user: null,
);

const _configuring = AppAuthState(
  isLoading: false,
  isAuthenticated: true,
  isConvexUserReady: false,
  convexAuthStatus: ConvexAuthStatus.configuring,
  user: null,
);

const _ready = AppAuthState(
  isLoading: false,
  isAuthenticated: true,
  isConvexUserReady: true,
  convexAuthStatus: ConvexAuthStatus.ready,
  user: null,
);

/// What auth_provider leaves behind when Convex setup fails: the session
/// stays, the cloud does not answer.
const _unreachable = AppAuthState(
  isLoading: false,
  isAuthenticated: true,
  isConvexUserReady: false,
  convexAuthStatus: ConvexAuthStatus.incident,
  user: null,
  errorMessage: "Couldn't connect to cloud sync. Please retry.",
);

class _Library {
  _Library(this.tester, this.auth, this.repository);

  final WidgetTester tester;
  final _TestAuth auth;
  final _RecordingRepository repository;

  LibraryWorkspace get workspace => ProviderScope.containerOf(
        tester.element(find.byType(FolderNavigator)),
      ).read(libraryWorkspaceProvider);
}

Future<_Library> _pumpLibrary(
  WidgetTester tester, {
  required PlatformPolicy policy,
  required AppAuthState auth,
  bool settle = true,
  List<Override> overrides = const [],
}) async {
  // The strip needs a desktop-width window; the test font is wide.
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final testAuth = _TestAuth(auth);
  final repository = _RecordingRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...overrides,
        platformPolicyProvider.overrideWithValue(policy),
        authProvider.overrideWith(() => testAuth),
        convexStrategyRepositoryProvider.overrideWithValue(repository),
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
        cloudFolderTreeProvider.overrideWith(
          (_) => Stream.value(const <CloudFolderEntry>[]),
        ),
        cloudStrategyListProvider.overrideWith(
          (_, __) => Stream.value([
            (
              strategy: _strategy('cloud-plan', 'Cloud Plan'),
              revision: 1,
              role: 'owner',
              attackLabel: 'Attack',
              agentTypes: const [],
            ),
          ]),
        ),
      ],
      child: const ToastificationWrapper(
        child: ShadApp(home: FolderNavigator()),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return _Library(tester, testAuth, repository);
}

/// Toasts close on a timer; let them run out so no timer outlives the test.
Future<void> _settleToasts(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

StrategyData _strategy(String id, String name) {
  final at = DateTime(2026, 9, 1);
  return StrategyData(
    id: id,
    name: name,
    mapData: MapValue.ascent,
    versionNumber: Settings.versionNumber,
    folderID: null,
    pages: const [],
    createdAt: at,
    lastEdited: at,
  );
}

class _TestAuth extends AuthProvider {
  _TestAuth(this._initial);

  final AppAuthState _initial;
  int reinitializeCalls = 0;

  @override
  AppAuthState build() => _initial;

  void set(AppAuthState next) => state = next;

  @override
  Future<void> reinitializeConvexAuth({String source = 'manual'}) async {
    reinitializeCalls++;
  }
}

/// Records cloud creates. Strategy creation then fails, so the test stays in
/// the library instead of opening the editor.
class _RecordingRepository extends Fake implements ConvexStrategyRepository {
  final calls = <String>[];

  @override
  Future<void> createStrategyWithInitialPage({
    required String publicId,
    required String name,
    required String mapData,
    required String initialPagePublicId,
    required String initialPageName,
    bool? initialPageIsAutoNamed,
    required bool initialPageIsAttack,
    String? folderPublicId,
    String? themeProfileId,
    Map<String, dynamic>? themeOverridePalette,
    Map<String, dynamic>? initialPageSettings,
    bool unfinishedMove = false,
  }) async {
    calls.add('createStrategyWithInitialPage');
    throw StateError('Test server does not open strategies.');
  }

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
    calls.add('createFolder');
  }
}
