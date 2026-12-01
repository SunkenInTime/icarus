import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart'
    show RemoteEditorSnapshot, RemoteStrategyHeader, RemoteStrategyShell;
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show StoreOwned, StoreOwnership, storeOwnedProvider;
import 'package:icarus/strategy/strategy_page_models.dart' show StrategySource;
import 'package:icarus/widgets/cloud_outbox_summary_banner.dart';
import 'package:icarus/widgets/cloud_sync_button.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:icarus/widgets/strategy_access_watcher.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        CloudStrategy,
        Found,
        LibraryStore,
        MemoryEngine,
        MemoryStorage,
        NoAnswer,
        PendingOp,
        Released,
        StorageExisted,
        StoreNotOpened,
        StoreOpened;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:toastification/toastification.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show servedAccount, strategyId;

MemoryStorage _demoted({required bool roleRead}) {
  final storage = MemoryStorage();
  inWorld(
    (world) => world.demoteWithWorkHeld(roleRead: roleRead),
    storage: storage,
  );
  return storage;
}

Future<LibraryStore> _storeOn(
        WidgetTester tester, MemoryStorage storage) async =>
    (await tester.runAsync(() async {
      final opened = await LibraryStore.open(
        MemoryEngine(storage),
        canRead: appCanRead,
        build: 'test-build',
      );
      return switch (opened) {
        StoreOpened(:final store) => store,
        StoreNotOpened(:final problem) => throw StateError('$problem'),
      };
    }))!;

final class _Stores extends LibraryStoreNotifier {
  _Stores(this.store, {this.stopped = false});

  final LibraryStore store;
  final bool stopped;

  @override
  LibraryStoreState build() => stopped
      ? LibraryStoreStopped(
          const StoreDatabase('icarus-library'),
          const NoAnswer('a write', Duration(seconds: 1)),
          () async => const Released(),
        )
      : LibraryStoreReady(
          const StoreDatabase('icarus-library'),
          store,
          const StorageExisted(),
          const [],
          () async => const Released(),
        );
}

class _Owned extends StoreOwnership {
  _Owned(this.store);

  final LibraryStore store;

  @override
  StoreOwned? build() => StoreOwned(strategyId, store, servedAccount);
}

class _OnePage extends StrategyPageSessionNotifier {
  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-1',
        availablePageIds: ['page-1'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );
}

class _OpenCloud extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: strategyId,
        strategyName: 'B split',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      );
}

Future<List<String>> _pending(WidgetTester tester, LibraryStore store) async =>
    (await tester.runAsync<List<String>>(() async {
      final read = await store.readStrategy(strategyId);
      final cloud = (read as Found).value.sync as CloudStrategy;
      return [
        for (final entry in cloud.queue.entries)
          if (entry is PendingOp) entry.id,
      ];
    }))!;

Future<void> _openChip(
  WidgetTester tester,
  LibraryStore store,
  HeldFor why, {
  bool storeStopped = false,
}) async {
  final container = ProviderContainer(overrides: [
    strategyProvider.overrideWith(_OpenCloud.new),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    strategyPageSessionProvider.overrideWith(_OnePage.new),
    cloudMediaUploadQueueProvider.overrideWith(_NoUploads.new),
    convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    convexConnectionSnapshotProvider.overrideWithValue(true),
    libraryStoreProvider
        .overrideWith(() => _Stores(store, stopped: storeStopped)),
    storeOwnedProvider.overrideWith(() => _Owned(store)),
    storeSyncFaceProvider.overrideWithValue(HeldForYou({why: 1})),
    storeConflictRowsProvider.overrideWith((ref) => const []),
    storeHeldGoneProvider.overrideWith((ref) => Stream.value(<String>{})),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const ShadApp(
      home: Scaffold(
        body: CloudSyncButton(style: kEditorToolbarButtonStyle),
      ),
    ),
  ));
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('cloud-sync-button-attention')));
  await tester.pumpAndSettle();
}

class _SignedIn extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: servedAccount.subject,
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

class _CloudWorkspace extends LibraryWorkspaceNotifier {
  @override
  LibraryWorkspace build() => LibraryWorkspace.cloud;
}

class _Home extends CloudLibrarySectionNotifier {
  @override
  CloudLibrarySection build() => CloudLibrarySection.home;
}

class _NothingInTheOldQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => StrategyOpQueueState(
        accountId: servedAccount.subject,
        strategyPublicId: strategyId,
        clientId: 'test-client',
        durableLoaded: true,
      );
}

class _NoUploads extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

Future<void> _pumpBanner(WidgetTester tester, LibraryStore store) async {
  final container = ProviderContainer(overrides: [
    authProvider.overrideWith(_SignedIn.new),
    libraryStoreProvider.overrideWith(() => _Stores(store)),
    libraryWorkspaceProvider.overrideWith(_CloudWorkspace.new),
    cloudLibrarySectionProvider.overrideWith(_Home.new),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    cloudMediaUploadQueueProvider.overrideWith(_NoUploads.new),
    convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    cloudStrategyNamesProvider.overrideWithValue(const {}),
    appUpdateStatusProvider.overrideWith(
      (ref) async => const UpdateCheckResult(
        isSupported: true,
        isUpdateAvailable: false,
        source: 'test',
      ),
    ),
    desktopUpdateControllerProvider.overrideWithValue(null),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const ShadApp(home: Scaffold(body: CloudOutboxSummaryBanner())),
  ));
  await _settle(tester);
}

class _Demoted extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async => _snapshot('editor');

  void demote() => state = AsyncData(_snapshot('viewer'));

  static RemoteEditorSnapshot _snapshot(String role) {
    final now = DateTime.utc(2026);
    return RemoteEditorSnapshot(
      shell: RemoteStrategyShell(
        header: RemoteStrategyHeader(
          publicId: strategyId,
          name: 'Retake B',
          mapData: Maps.mapNames[MapValue.ascent]!,
          revision: 1,
          createdAt: now,
          updatedAt: now,
          role: role,
        ),
        pages: const [],
      ),
      activePage: null,
    );
  }
}

class _StoreSaves extends StrategySaveStateNotifier {
  _StoreSaves(this.ahead);

  final StoreAheadOfServer ahead;

  @override
  StrategySaveState build() => StrategySaveState(
        isDirty: false,
        isSaving: false,
        hasPendingCloudSync: false,
        cloudSyncError: null,
        hasPendingMediaSync: false,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
        storeOwned: StoreOwnedSave(
          canvasAheadOfStore: false,
          storeAheadOfServer: ahead,
        ),
      );
}

Future<void> _demoteWhile(
  WidgetTester tester,
  StoreAheadOfServer ahead,
) async {
  final container = ProviderContainer(overrides: [
    remoteEditorSnapshotProvider.overrideWith(_Demoted.new),
    strategySaveStateProvider.overrideWith(() => _StoreSaves(ahead)),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    cloudMediaUploadQueueProvider.overrideWith(_NoUploads.new),
  ]);
  addTearDown(container.dispose);
  await tester.runAsync(
    () => container.read(remoteEditorSnapshotProvider.future),
  );
  container.read(strategyProvider.notifier).setFromState(
        const StrategyState(
          strategyId: strategyId,
          strategyName: 'Retake B',
          source: StrategySource.cloud,
          storageDirectory: null,
          isOpen: true,
        ),
      );
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: ToastificationWrapper(
      child: ShadApp(
        home: StrategyAccessWatcher(
          onLeave: () async {},
          child: const Scaffold(),
        ),
      ),
    ),
  ));
  (container.read(remoteEditorSnapshotProvider.notifier) as _Demoted).demote();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Finder _toast(String text) => find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == text,
      skipOffstage: false,
    );

Future<void> _clearToasts(WidgetTester tester) async {
  toastification.dismissAll(delayForAnimation: false);
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

void main() {
  group('the library banner names why held work waits', () {
    testWidgets(
        'a player made a viewer, whose page list said so, reads that they can '
        'only view it', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      await _pumpBanner(tester, store);

      expect(find.textContaining('you no longer have access'), findsNothing);
      expect(
        find.text('B split: you can only view this strategy now'),
        findsOneWidget,
      );
      await tester.runAsync(store.close);
    });

    testWidgets(
        'a player removed from the strategy still reads that they no longer '
        'have access', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: false));
      await _pumpBanner(tester, store);

      expect(
        find.text('B split: you no longer have access'),
        findsOneWidget,
      );
      expect(find.textContaining('only view'), findsNothing);
      await tester.runAsync(store.close);
    });
  });

  group('the toast when the owner makes the player a viewer', () {
    testWidgets('says the change waiting was not saved', (tester) async {
      await _demoteWhile(tester, const StoreSending(1));
      try {
        expect(
          _toast('Your access to this strategy changed to view only.'),
          findsNothing,
        );
        expect(
          _toast(
            "You can only view this strategy now, so your latest changes "
            "weren't saved. They stay on this computer, and you can discard "
            'them from the sync button.',
          ),
          findsOneWidget,
        );
      } finally {
        await _clearToasts(tester);
      }
    });

    testWidgets('with nothing waiting, says only that access changed',
        (tester) async {
      await _demoteWhile(tester, const StoreMatchesServer());
      try {
        expect(
          _toast('Your access to this strategy changed to view only.'),
          findsOneWidget,
        );
      } finally {
        await _clearToasts(tester);
      }
    });
  });

  group('the sync popover for a change held after losing edit access', () {
    testWidgets(
        'a viewer is offered Discard changes, and the press gives the held '
        'change up through the store', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      expect(await _pending(tester, store), isNotEmpty);
      await _openChip(tester, store, HeldFor.viewOnly);

      expect(find.text('Discard changes'), findsOneWidget);
      expect(
        find.text(
          "You can only view this strategy now, so your latest changes "
          "weren't saved. They stay on this computer and are sent if you "
          'can edit again, or you can discard them.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await _settle(tester);
      await tester.pumpAndSettle();

      expect(await _pending(tester, store), isEmpty);
      expect(find.byKey(const ValueKey('view-only-discard')), findsNothing);
      await tester.runAsync(store.close);
    });

    testWidgets('nothing is offered while the store cannot be read',
        (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      await _openChip(tester, store, HeldFor.viewOnly, storeStopped: true);

      expect(find.byKey(const ValueKey('view-only-discard')), findsNothing);
      expect(find.text('Discard changes'), findsNothing);
      expect(await _pending(tester, store), isNotEmpty);
      await tester.runAsync(store.close);
    });

    testWidgets(
        'a removed player is not offered it here: the access-lost dialog '
        'is where they discard', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: false));
      await _openChip(tester, store, HeldFor.accessLost);

      expect(find.byKey(const ValueKey('view-only-discard')), findsNothing);
      expect(find.text('Discard changes'), findsNothing);
      await tester.runAsync(store.close);
    });
  });
}
