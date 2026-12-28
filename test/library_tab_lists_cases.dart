import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/library_navigation_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/replay_library_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/welcome_tour_provider.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

const _mine = CloudStrategyListing.owned(null);
const _shared = CloudStrategyListing.shared(null);
const _loading = ValueKey('cloud-loading-banner');
const _skeleton = ValueKey('cloud-loading');

CloudStrategyEntry _strategy(String name) => (
      strategy: StrategyData(
        id: name,
        name: name,
        mapData: MapValue.ascent,
        versionNumber: 1,
        lastEdited: DateTime(2026, 10, 1),
        folderID: null,
      ),
      revision: 1,
      role: 'owner',
      attackLabel: 'Attack',
      agentTypes: const [],
    );

class _Auth extends AuthProvider {
  @override
  AppAuthState build() => _ready;

  static const _ready = AppAuthState(
    isLoading: false,
    isAuthenticated: true,
    isConvexUserReady: true,
    convexAuthStatus: ConvexAuthStatus.ready,
    user: null,
  );

  void signOutNow() => state = AppAuthState.fromSession(null);
  void signInNow() => state = _ready;
}

class _NoReplays extends ReplayLibrary {
  @override
  Future<List<ReplayListing>> build() async => const [];
}

/// The server's strategy lists: each read waits until [answer].
class _Lists {
  final reads = <CloudStrategyListing>[];
  final _open =
      <CloudStrategyListing, StreamController<List<CloudStrategyEntry>>>{};

  Stream<List<CloudStrategyEntry>> read(CloudStrategyListing listing) {
    reads.add(listing);
    return (_open[listing] = StreamController()).stream;
  }

  void answer(CloudStrategyListing listing, List<String> names) =>
      _open[listing]!.add([for (final name in names) _strategy(name)]);
}

void main() {
  late Directory tempDir;
  late _Lists lists;
  late _Auth auth;
  late StreamController<bool> connected;

  setUpAll(() => registerIcarusAdapters(Hive));

  setUp(() async {
    lists = _Lists();
    auth = _Auth();
    connected = StreamController();
    addTearDown(connected.close);
    tempDir = await Directory.systemTemp.createTemp('icarus-tab-lists-');
    Hive.init(tempDir.path);
    await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
    await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
    await Hive.openBox<dynamic>(HiveBoxNames.cloudMediaOutboxBox);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<ProviderContainer> openLibrary(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformPolicyProvider.overrideWithValue(PlatformPolicy.desktop),
          authProvider.overrideWith(() => auth),
          convexConnectionProvider.overrideWith((_) => connected.stream),
          appUpdateStatusProvider.overrideWith(
            (ref) async => const UpdateCheckResult(
              isSupported: false,
              isUpdateAvailable: false,
              source: 'test',
            ),
          ),
          desktopUpdateControllerProvider.overrideWithValue(null),
          welcomeTourLaunchCheckedProvider.overrideWith((ref) => true),
          replayLibraryProvider.overrideWith(_NoReplays.new),
          cloudFolderTreeProvider.overrideWith(
            (_) => Stream.value(const <CloudFolderEntry>[]),
          ),
          cloudStrategyListProvider
              .overrideWith((_, listing) => lists.read(listing)),
        ],
        child: const ToastificationWrapper(
          child: ShadApp(home: FolderNavigator()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(FolderNavigator)),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('My Library is whole on the first frame back from Replays',
      (tester) async {
    final container = await openLibrary(tester);
    lists.answer(_mine, ['Market Rush']);
    await settle(tester);
    expect(find.text('Market Rush'), findsOneWidget);

    container.read(replaysTabOpenProvider.notifier).state = true;
    await settle(tester);
    expect(find.text('Market Rush'), findsNothing);
    // Changed on another device meanwhile.
    lists.answer(_mine, ['Market Rush', 'Hookah Hold']);
    await settle(tester);

    container.read(libraryNavigationProvider).showLibrary();
    await tester.pump();

    expect(find.text('Market Rush'), findsOneWidget);
    expect(find.text('Hookah Hold'), findsOneWidget);
    expect(find.byKey(_loading), findsNothing);
    expect(lists.reads.where((read) => read == _mine), hasLength(1));
  });

  testWidgets("a tab never shows another tab's strategies while it loads",
      (tester) async {
    final container = await openLibrary(tester);
    lists.answer(_mine, ['Market Rush']);
    await settle(tester);

    container.read(libraryNavigationProvider).showShared();
    await settle(tester);
    expect(find.text('Market Rush'), findsNothing);
    expect(find.byKey(_skeleton), findsOneWidget);

    lists.answer(_shared, ['Team Default']);
    await settle(tester);
    expect(find.text('Team Default'), findsOneWidget);

    container.read(libraryNavigationProvider).showLibrary();
    await tester.pump();
    expect(find.text('Market Rush'), findsOneWidget);
    expect(find.text('Team Default'), findsNothing);

    container.read(libraryNavigationProvider).showShared();
    await tester.pump();
    expect(find.text('Team Default'), findsOneWidget);
  });

  testWidgets('strategies kept up through a dropped connection say so',
      (tester) async {
    const offline = ValueKey('cloud-offline-banner');
    final container = await openLibrary(tester);
    connected.add(true);
    lists.answer(_mine, ['Market Rush']);
    await settle(tester);
    container.read(replaysTabOpenProvider.notifier).state = true;
    await settle(tester);

    connected.add(false);
    await settle(tester);
    container.read(libraryNavigationProvider).showLibrary();
    await tester.pump();
    expect(find.text('Market Rush'), findsOneWidget);
    expect(find.byKey(offline), findsOneWidget);

    connected.add(true);
    await settle(tester);
    expect(find.byKey(offline), findsNothing);
  });

  testWidgets('signing out lets the lists go, so the next sign-in loads',
      (tester) async {
    await openLibrary(tester);
    lists.answer(_mine, ['Market Rush']);
    await settle(tester);

    auth.signOutNow();
    await settle(tester);
    expect(find.text('Market Rush'), findsNothing);

    auth.signInNow();
    await settle(tester);
    expect(find.text('Market Rush'), findsNothing);
    expect(find.byKey(_skeleton), findsOneWidget);
    expect(lists.reads.where((read) => read == _mine), hasLength(2));
  });
}
