import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_filter_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/widgets/dialogs/share_links_dialog.dart';
import 'package:icarus/widgets/custom_search_field.dart';
import 'package:icarus/widgets/folder_content.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
import 'package:icarus/widgets/text_editing_shortcut_scope.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../library_store/unit_harness.dart'
    show closeStoreLibraries, storedStrategies, useStoreLibrary;

void main() {
  late Directory tempDir;

  setUpAll(() => registerIcarusAdapters(Hive));

  setUp(() async {
    CoordinateSystem(playAreaSize: const Size(1280, 720));
    tempDir = await Directory.systemTemp.createTemp('icarus-library-');
    Hive.init(tempDir.path);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    await useStoreLibrary();
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  testWidgets('empty library leads to creating a strategy', (tester) async {
    var createCount = 0;
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () => createCount++),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('library-empty-state')), findsOneWidget);
    expect(find.text('Your library is empty'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-empty-create-strategy')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('library-empty-create-strategy')),
    );
    expect(createCount, 1);
  });

  testWidgets('local work shows while the cloud library loads', (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    final cloudStrategies = StreamController<List<CloudStrategyEntry>>();
    addTearDown(cloudStrategies.close);
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        strategies: cloudStrategies.stream,
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading')), findsNothing);

    cloudStrategies.add([
      (
        strategy: _strategy('cloud-plan', 'Cloud Plan'),
        revision: 1,
        role: 'owner',
        attackLabel: 'Attack',
        agentTypes: const [],
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.text('Cloud Plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsNothing);
  });

  testWidgets(
      'a local strategy can move to my cloud folders, not to shared ones',
      (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    CloudFolderEntry folder(String name, String role) => (
          folder: Folder(
            name: name,
            id: name,
            dateCreated: DateTime.utc(2026),
          ),
          role: role,
          strategyCount: 0,
          mapPeeks: const [],
          agentTypes: const [],
          newestEditAt: null,
        );
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        folders:
            Stream.value([folder('Mine', 'owner'), folder('Theirs', 'editor')]),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(
      of: find.byType(StrategyTile),
      matching: find.byIcon(LucideIcons.ellipsisVertical),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to folder'));
    await tester.pumpAndSettle();

    final uploads = find.descendant(
      of: find.byKey(const ValueKey('move-to-Mine')),
      matching: find.byIcon(LucideIcons.cloudUpload),
    );
    expect(uploads, findsOneWidget);
    expect(find.byKey(const ValueKey('move-to-Theirs')), findsNothing);
  });

  testWidgets('cloud folders wait for cloud strategies before showing',
      (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    final cloudFolders = StreamController<List<CloudFolderEntry>>();
    final cloudStrategies = StreamController<List<CloudStrategyEntry>>();
    addTearDown(cloudFolders.close);
    addTearDown(cloudStrategies.close);
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        folders: cloudFolders.stream,
        strategies: cloudStrategies.stream,
      ),
    );
    cloudFolders.add([
      (
        folder: Folder(
          name: 'Cloud Folder',
          id: 'cloud-folder',
          dateCreated: DateTime(2026, 9, 1),
          color: FolderColor.blue,
        ),
        role: 'owner',
        strategyCount: 0,
        mapPeeks: const <MapValue>[],
        agentTypes: const <AgentType>[],
        newestEditAt: null,
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.text('Cloud Folder'), findsNothing);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsOneWidget);

    cloudStrategies.add(const []);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Cloud Folder'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsNothing);
  });

  testWidgets(
      'Date updated puts the cloud folder with the newest edit first, and '
      'uses the creation date where the server sends no edit', (tester) async {
    CloudFolderEntry folder(String name, int createdDay, {int? editedDay}) => (
          folder: Folder(
            name: name,
            id: name,
            dateCreated: DateTime(2026, 9, createdDay),
          ),
          role: 'owner',
          strategyCount: 0,
          mapPeeks: const <MapValue>[],
          agentTypes: const <AgentType>[],
          newestEditAt:
              editedDay == null ? null : DateTime(2026, 9, editedDay),
        );
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        folders: Stream.value([
          folder('Edited last', 1, editedDay: 20),
          folder('No edit sent', 10),
          folder('Edited first', 2, editedDay: 5),
        ]),
        extraOverrides: [
          strategyFilterProvider.overrideWith(_NewestUpdateFirst.new),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final names = ['Edited last', 'No edit sent', 'Edited first'];
    final places = {
      for (final name in names) name: tester.getTopLeft(find.text(name)),
    };
    expect(
      names.toList()
        ..sort((a, b) {
          final (left, right) = (places[a]!, places[b]!);
          return left.dy == right.dy
              ? left.dx.compareTo(right.dx)
              : left.dy.compareTo(right.dy);
        }),
      names,
    );
  });

  testWidgets('a session still connecting to the cloud counts as loading',
      (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        auth: const AppAuthState(
          isLoading: false,
          isAuthenticated: true,
          isConvexUserReady: false,
          convexAuthStatus: ConvexAuthStatus.configuring,
          user: null,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsOneWidget);
  });

  testWidgets('a session that gave up connecting says so, and Retry reconnects',
      (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    final auth = _TestAuthProvider(_cloudUnreachable);
    await tester.pumpWidget(
      _cloudApp(FolderContent(onCreateStrategy: () {}), authNotifier: auth),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-error-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-loading-banner')), findsNothing);

    await tester.tap(find.text('Retry'));
    expect(auth.reconnects, ['library_root_retry']);
  });

  testWidgets('a build the server refuses asks for the update above the root',
      (tester) async {
    final local = _strategy('local-plan', 'Local Plan');
    await tester.runAsync(() async {
      await storedStrategies.put(local.id, local);
    });
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        auth: _cloudUnreachable,
        extraOverrides: [
          appUpdateStatusProvider.overrideWith(
            (ref) async => const UpdateCheckResult(
              isSupported: true,
              isUpdateAvailable: false,
              source: 'test',
            ),
          ),
          desktopUpdateControllerProvider.overrideWithValue(null),
        ],
      ),
    );
    ProviderScope.containerOf(tester.element(find.byType(FolderContent)))
        .read(clientUpgradeRequiredProvider.notifier)
        .noteError(clientUpgradeRequiredQueueError);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Local Plan'), findsOneWidget);
    expect(find.byKey(const ValueKey('cloud-upgrade-banner')), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('an empty computer waits for the cloud before saying empty',
      (tester) async {
    final cloudStrategies = StreamController<List<CloudStrategyEntry>>();
    addTearDown(cloudStrategies.close);
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        strategies: cloudStrategies.stream,
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('cloud-loading')), findsOneWidget);
    expect(find.text('Your library is empty'), findsNothing);
  });

  testWidgets('empty Shared leads to adding a link or code', (tester) async {
    await tester.pumpWidget(
      _cloudApp(
        FolderContent(onCreateStrategy: () {}),
        section: CloudLibrarySection.sharedWithMe,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shared-empty-state')), findsOneWidget);
    expect(find.text('Nothing shared with you yet'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('shared-empty-add-item')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('shared-empty-add-item')));
    await tester.pumpAndSettle();

    expect(find.byType(AddSharedItemDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AddSharedItemDialog),
        matching: find.byType(TextEditingShortcutScope),
      ),
      findsOneWidget,
    );
  });

  group('when the library on this computer could not be opened', () {
    final notServed = LibraryNotServed(
      why: 'the copy stopped',
      oldLibraryFolder: '/home/me/icarus',
      tryAgain: () async {},
      tries: 1,
    );
    final overrides = [
      libraryOnStoreProvider.overrideWith((ref) => notServed),
    ];
    setUp(() => LocalLibrary.source = const LibraryNotOpened());
    tearDown(() => LocalLibrary.source = const NoLocalLibrary());

    testWidgets(
        'the cloud library still shows at the root, under a banner about the '
        'library on this computer', (tester) async {
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(onCreateStrategy: () {}),
          strategies: Stream.value([
            (
              strategy: _strategy('cloud-plan', 'Cloud Plan'),
              revision: 1,
              role: 'owner',
              attackLabel: 'Attack',
              agentTypes: const [],
            ),
          ]),
          extraOverrides: overrides,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cloud Plan'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-not-opened-banner')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library-not-opened')), findsNothing);
    });

    testWidgets(
        'a search that matches nothing in the cloud keeps the root, not the '
        'could-not-open screen', (tester) async {
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(onCreateStrategy: () {}),
          strategies: Stream.value([
            (
              strategy: _strategy('cloud-plan', 'Cloud Plan'),
              revision: 1,
              role: 'owner',
              attackLabel: 'Attack',
              agentTypes: const [],
            ),
          ]),
          extraOverrides: [
            ...overrides,
            strategySearchQueryProvider.overrideWith(_NothingMatches.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('library-not-opened')), findsNothing);
      expect(
        find.byKey(const ValueKey('library-not-opened-banner')),
        findsOneWidget,
      );
    });

    testWidgets(
        'a cloud that failed to load keeps its own state and retry beside the '
        'banner', (tester) async {
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(onCreateStrategy: () {}),
          strategies: Stream.error(StateError('the cloud is down')),
          extraOverrides: overrides,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('library-not-opened')), findsNothing);
      expect(
        find.byKey(const ValueKey('library-not-opened-banner')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cloud-error-banner')), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets(
        'while the cloud library loads with nothing yet, the banner and its '
        'Try again show above the loading cards', (tester) async {
      final loading = StreamController<List<CloudStrategyEntry>>();
      addTearDown(loading.close);
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(onCreateStrategy: () {}),
          strategies: loading.stream,
          extraOverrides: overrides,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('cloud-loading')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-not-opened-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('library-not-opened-banner-try-again')),
        findsOneWidget,
      );
    });

    testWidgets('inside a cloud folder the cloud folder shows', (tester) async {
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(
            folder: Folder(
              name: 'Cloud Folder',
              id: 'cloud-folder',
              dateCreated: DateTime(2026, 9, 1),
            ),
            onCreateStrategy: () {},
          ),
          extraOverrides: overrides,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('library-not-opened')), findsNothing);
      expect(
        find.byKey(const ValueKey('library-not-opened-banner')),
        findsNothing,
      );
    });

    testWidgets(
        'with nothing in the cloud either, the root says the library could '
        'not be opened', (tester) async {
      await tester.pumpWidget(
        _cloudApp(
          FolderContent(onCreateStrategy: () {}),
          extraOverrides: overrides,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('library-not-opened')), findsOneWidget);
      expect(find.text("Your library couldn't be opened"), findsOneWidget);
    });
  });
}

Widget _cloudApp(
  Widget child, {
  CloudLibrarySection section = CloudLibrarySection.home,
  Stream<List<CloudFolderEntry>>? folders,
  Stream<List<CloudStrategyEntry>>? strategies,
  AppAuthState auth = _cloudReady,
  _TestAuthProvider? authNotifier,
  List<Override> extraOverrides = const [],
}) {
  return ProviderScope(
    overrides: [
      ...extraOverrides,
      authProvider.overrideWith(() => authNotifier ?? _TestAuthProvider(auth)),
      libraryWorkspaceProvider.overrideWith(_CloudWorkspaceNotifier.new),
      cloudLibrarySectionProvider.overrideWith(
        () => _CloudSectionNotifier(section),
      ),
      cloudFolderTreeProvider.overrideWith(
        (_) => folders ?? Stream.value(const <CloudFolderEntry>[]),
      ),
      cloudStrategyListProvider.overrideWith(
        (_, __) => strategies ?? Stream.value(const <CloudStrategyEntry>[]),
      ),
    ],
    child: ShadApp(home: Scaffold(body: child)),
  );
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

const _cloudReady = AppAuthState(
  isLoading: false,
  isAuthenticated: true,
  isConvexUserReady: true,
  convexAuthStatus: ConvexAuthStatus.ready,
  user: null,
);

/// Signed in, and setting up the cloud gave up.
const _cloudUnreachable = AppAuthState(
  isLoading: false,
  isAuthenticated: true,
  isConvexUserReady: false,
  convexAuthStatus: ConvexAuthStatus.incident,
  user: null,
);

class _TestAuthProvider extends AuthProvider {
  _TestAuthProvider(this._state);

  final AppAuthState _state;
  final reconnects = <String>[];

  @override
  AppAuthState build() => _state;

  @override
  Future<void> reinitializeConvexAuth({String source = 'manual'}) async {
    reconnects.add(source);
  }
}

class _CloudWorkspaceNotifier extends LibraryWorkspaceNotifier {
  @override
  LibraryWorkspace build() => LibraryWorkspace.cloud;
}

class _CloudSectionNotifier extends CloudLibrarySectionNotifier {
  _CloudSectionNotifier(this._section);

  final CloudLibrarySection _section;

  @override
  CloudLibrarySection build() => _section;
}

class _NothingMatches extends StrategySearchQueryNotifier {
  @override
  String build() => 'nothing is called this';
}

class _NewestUpdateFirst extends StrategyFilterProvider {
  @override
  StrategyFilterState build() => StrategyFilterState(
        sortBy: SortBy.dateUpdated,
        sortOrder: SortOrder.descending,
      );
}
