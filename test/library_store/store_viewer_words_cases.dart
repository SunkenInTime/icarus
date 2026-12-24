import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart'
    show RemoteEditorSnapshot, RemoteStrategyHeader, RemoteStrategyShell;
import 'package:icarus/const/placed_classes.dart' show PlacedImage;
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_pictures.dart';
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
        ElementAddOp,
        ElementPayload,
        Found,
        LibraryStore,
        MemoryEngine,
        MemoryStorage,
        NoAnswer,
        PendingOp,
        Read,
        Released,
        StorageEngine,
        SignedInAs,
        StorageExisted,
        StoreNotOpened,
        StoreOpened,
        StrategyOp;
import 'package:icarus_library/icarus_library.dart' as kept;
import 'package:icarus/collab/store_batch.dart' as batches;
import 'package:icarus/collab/store_reads.dart' as reads;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:toastification/toastification.dart';

import '../collab/strategy_copy_fixtures.dart' show imageRow;
import 'gated_engine.dart';
import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, servedAccount, serverRows, strategyId;

MemoryStorage _demoted({
  required bool roleRead,
  List<PlacedImage> served = const [],
  List<StrategyOp> alsoHeld = const [],
}) {
  final storage = MemoryStorage();
  inWorld(
    (world) => world.demoteWithWorkHeld(roleRead: roleRead, alsoHeld: alsoHeld),
    storage: storage,
    server: FakeServer()..rows[strategyId] = serverRows(images: served),
  );
  return storage;
}

MemoryStorage _replacedWithWorkSetAside({
  List<StrategyOp> alsoSetAside = const [],
  bool otherStrategyToo = false,
}) {
  final storage = MemoryStorage();
  inWorld(
    (world) {
      world.replaceStrategyOnServer();
      world.commitMove(0);
      if (alsoSetAside.isNotEmpty) world.commit(alsoSetAside);
      if (otherStrategyToo) {
        world.addOtherStrategy();
        world.replaceStrategyOnServer(id: otherStrategy);
        world.commitRename(otherStrategy, 'rename-other');
      }
      world.settle(const Duration(minutes: 10));
      world.show(pageId);
      if (world.cloud().queue.strategy.setAside.count == 0) {
        throw StateError('nothing was set aside');
      }
    },
    storage: storage,
    server: FakeServer()..rows[strategyId] = serverRows(),
  );
  return storage;
}

MemoryStorage _resultRefused() {
  final storage = MemoryStorage();
  inWorld(
    (world) {
      final drawn = world.firstElement();
      world.server.answerNext(
        strategyId,
        (call) => Future.value(
          batches.StoreBatchAnswered(
            [
              kept.RejectedAnswer(
                call.opIds.single,
                kept.RejectionReason.rowReplaced,
                const kept.NoServerCopy(),
              ),
            ],
            complete: true,
            point: stampedWhenAnswered,
          ),
        ),
      );
      final page = world.server.rows[strategyId]!.page(drawn.pagePublicId)!;
      world.server.answerReadWith(
        strategyId,
        reads.StoreReadAnswered(
          kept.PageRead(
            page: lived(page),
            elements: [
              kept.LiveElement(
                publicId: drawn.publicId,
                pagePublicId: drawn.pagePublicId,
                payload: drawn.payload,
                sortIndex: drawn.sortIndex,
                revision: 1,
              ),
            ],
            lineupGroups: const [],
          ),
          point: stampedWhenAnswered,
        ),
      );
      world.commitMove(1);
      world.settle(const Duration(milliseconds: 1500));
    },
    storage: storage,
  );
  return storage;
}

ElementAddOp _placesPicture(String picture) => ElementAddOp(
      opId: 'add-$picture',
      elementPublicId: 'image-$picture',
      pagePublicId: pageId,
      payload: switch (ElementPayload.decode(
          imageRow('image-$picture', pageId, picture)['payload'])) {
        Read(:final value) => value,
        final other => throw StateError('$other'),
      },
      sortIndex: 99,
    );

CloudMediaUploadJob _upload(String picture) => CloudMediaUploadJob(
      jobId: 'upload-$picture',
      accountId: servedAccount.subject,
      strategyPublicId: strategyId,
      assetPublicId: picture,
      fileExtension: '.png',
      mimeType: 'image/png',
      updatedAt: DateTime.utc(2026, 11, 30),
    );

class _UploadsTheStoreDecides extends CloudMediaUploadQueueNotifier {
  _UploadsTheStoreDecides(this.waiting);

  final List<CloudMediaUploadJob> waiting;

  @override
  CloudMediaUploadQueueState build() =>
      CloudMediaUploadQueueState(jobs: waiting, isProcessing: false);

  @override
  Future<UploadsDiscarded> discardUnreferencedJobs(
    String strategyPublicId, {
    required String accountId,
  }) async {
    final store = (ref.read(libraryStoreProvider) as LibraryStoreReady).store;
    final kept = <CloudMediaUploadJob>[];
    for (final job in state.jobs) {
      if (job.strategyPublicId != strategyPublicId ||
          job.accountId != accountId) {
        kept.add(job);
        continue;
      }
      final held =
          await picturesHeld(store, strategyPublicId, {job.assetPublicId});
      if (held.holds(job.assetPublicId) != false) kept.add(job);
    }
    state = CloudMediaUploadQueueState(jobs: kept, isProcessing: false);
    return kept.any((job) => job.strategyPublicId == strategyPublicId)
        ? UploadsDiscarded.someKept
        : UploadsDiscarded.allRemoved;
  }
}

Future<LibraryStore> _storeOn(
  WidgetTester tester,
  MemoryStorage storage, {
  StorageEngine Function(StorageEngine engine) engine = _asIs,
}) async =>
    (await tester.runAsync(() async {
      final opened = await LibraryStore.open(
        engine(MemoryEngine(storage)),
        canRead: appCanRead,
        build: 'test-build',
      );
      return switch (opened) {
        StoreOpened(:final store) => store,
        StoreNotOpened(:final problem) => throw StateError('$problem'),
      };
    }))!;

StorageEngine _asIs(StorageEngine engine) => engine;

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

  var storeAsked = 0;

  @override
  StoreOwned? build() => StoreOwned(strategyId, store, servedAccount);

  @override
  Future<T> inTurn<T>(Future<T> Function() task) {
    storeAsked += 1;
    return super.inTurn(task);
  }

  void opens(String id) => state = StoreOwned(id, store, servedAccount);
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

Future<_Owned> _openChip(
  WidgetTester tester,
  LibraryStore store,
  HeldFor why, {
  bool storeStopped = false,
  StoreSyncFace? face,
}) async {
  final container = ProviderContainer(overrides: [
    authProvider.overrideWith(_SignedIn.new),
    strategyProvider.overrideWith(_OpenCloud.new),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    strategyPageSessionProvider.overrideWith(_OnePage.new),
    cloudMediaUploadQueueProvider.overrideWith(_NoUploads.new),
    convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    convexConnectionSnapshotProvider.overrideWithValue(true),
    libraryStoreProvider
        .overrideWith(() => _Stores(store, stopped: storeStopped)),
    storeOwnedProvider.overrideWith(() => _Owned(store)),
    storeSyncFaceProvider.overrideWithValue(face ?? HeldForYou({why: 1})),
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
  return container.read(storeOwnedProvider.notifier) as _Owned;
}

class _SignedIn extends AuthProvider {
  @override
  AppAuthState build() => _signedInAs(servedAccount.subject);

  void switchTo(String subject) => state = _signedInAs(subject);

  void sessionEnds() => state = const AppAuthState(
        isLoading: false,
        isAuthenticated: false,
        isConvexUserReady: false,
        convexAuthStatus: ConvexAuthStatus.signedOut,
        user: null,
      );
}

AppAuthState _signedInAs(String subject) => AppAuthState(
      isLoading: false,
      isAuthenticated: true,
      isConvexUserReady: true,
      convexAuthStatus: ConvexAuthStatus.ready,
      user: User(
        id: subject,
        appMetadata: const <String, dynamic>{},
        userMetadata: const <String, dynamic>{},
        aud: 'authenticated',
        createdAt: '2026-01-01T00:00:00.000Z',
      ),
    );

class _UploadsNotRemoved extends _UploadsTheStoreDecides {
  _UploadsNotRemoved(super.waiting);

  @override
  Future<UploadsDiscarded> discardUnreferencedJobs(
    String strategyPublicId, {
    required String accountId,
  }) async =>
      UploadsDiscarded.removalFailed;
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
        durableLoaded: true,
      );
}

class _NoUploads extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);

  @override
  Future<UploadsDiscarded> discardUnreferencedJobs(
    String strategyPublicId, {
    required String accountId,
  }) async =>
      UploadsDiscarded.allRemoved;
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

  void promote() => state = AsyncData(_snapshot('editor'));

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
  _StoreSaves(this.ahead, {this.canvasAhead = false});

  final StoreAheadOfServer ahead;
  final bool canvasAhead;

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
          canvasAheadOfStore: canvasAhead,
          storeAheadOfServer: ahead,
        ),
      );
}

Future<void> _demoteWhile(
  WidgetTester tester,
  StoreAheadOfServer ahead, {
  bool canvasAhead = false,
}) async {
  final container = ProviderContainer(overrides: [
    remoteEditorSnapshotProvider.overrideWith(_Demoted.new),
    strategySaveStateProvider
        .overrideWith(() => _StoreSaves(ahead, canvasAhead: canvasAhead)),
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

Finder _storeRow(String name, String reason) => find.descendant(
      of: find.ancestor(
        of: find.text(reason),
        matching: find.byType(ShadButton),
      ),
      matching: find.text(name),
    );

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
        'a result from the server the store would not keep reads that Icarus '
        'could not take the update, not that changes here cannot be read',
        (tester) async {
      final store = await _storeOn(tester, _resultRefused());
      await _pumpBanner(tester, store);

      expect(
        _storeRow(
          'B split',
          "Icarus couldn't take the latest update from the server",
        ),
        findsOneWidget,
      );
      expect(find.textContaining("can't be read"), findsNothing);
      await tester.runAsync(store.close);
    });

    testWidgets(
        'a player made a viewer, whose page list said so, reads that they can '
        'only view it', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      await _pumpBanner(tester, store);

      expect(find.textContaining('you no longer have access'), findsNothing);
      expect(
        _storeRow('B split', 'you can only view this strategy now'),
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
        _storeRow('B split', 'you no longer have access'),
        findsOneWidget,
      );
      expect(find.textContaining('only view'), findsNothing);
      await tester.runAsync(store.close);
    });
  });

  group('the sync button for a result from the server the store would not keep',
      () {
    final refused = storeSyncFaceOf(StoreSyncFacts(
      open: storeAheadOfServerOf(
        kept.KeptInCloud(
          kept.OwnedBy(servedAccount),
          kept.Tally(standing: kept.Standing.good, readsRefused: 1),
        ),
        SignedInAs(servedAccount),
      ),
    ));

    testWidgets(
        'its tooltip says Icarus could not take the update, not that changes '
        'here cannot be read', (tester) async {
      final store = await _storeOn(tester, _resultRefused());
      await _openChip(tester, store, HeldFor.unreadable, face: refused);

      expect(
        tester
            .widget<EditorToolbarButton>(find.byType(EditorToolbarButton))
            .tooltip,
        "Sync needs attention · Icarus couldn't take the latest update from "
        'the server',
      );
      await tester.runAsync(store.close);
    });

    testWidgets(
        'its popover says what that means and what Icarus does about it',
        (tester) async {
      final store = await _storeOn(tester, _resultRefused());
      await _openChip(tester, store, HeldFor.unreadable, face: refused);

      expect(
        find.text(
          "Icarus couldn't take the latest update from the server for this "
          'strategy, so this computer may be showing an older version of it. '
          'Icarus keeps trying, and this clears once an update comes through.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining("can't read"), findsNothing);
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

    testWidgets(
        'with an edit only on the canvas, which the store never takes from a '
        'viewer, says only that access changed', (tester) async {
      await _demoteWhile(
        tester,
        const StoreMatchesServer(),
        canvasAhead: true,
      );
      try {
        expect(
          _toast('Your access to this strategy changed to view only.'),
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
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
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

  group('the popover discards ask first', () {
    testWidgets(
        'Discard changes on pages that came back asks before the store is '
        'asked, and Cancel leaves it unasked', (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      final owned = await _openChip(tester, store, HeldFor.pageBack);

      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      await _settle(tester);

      expect(owned.storeAsked, 0);
      expect(
        find.text(
          "1 change that wasn't sent because its page was deleted will be "
          "removed from this computer, and you'll see the saved version "
          "there. This can't be undone.",
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-alert-cancel')));
      await tester.pumpAndSettle();
      await _settle(tester);

      expect(owned.storeAsked, 0);
      expect(find.byKey(const ValueKey('page-back-discard')), findsOneWidget);
      await tester.runAsync(store.close);
    });

    testWidgets(
        'Discard changes on a view-only strategy asks first: the press gives '
        'nothing up, and Cancel leaves the held change where it was',
        (tester) async {
      final store = await _storeOn(tester, _demoted(roleRead: true));
      final before = await _pending(tester, store);
      expect(before, isNotEmpty);
      await _openChip(tester, store, HeldFor.viewOnly);

      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await tester.pumpAndSettle();
      await _settle(tester);

      expect(await _pending(tester, store), before);
      expect(
        find.text(
          "${before.length} ${before.length == 1 ? "change that wasn't" : "changes that weren't"} "
          "saved will be removed from this computer. This can't be undone.",
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-alert-cancel')));
      await tester.pumpAndSettle();
      await _settle(tester);

      expect(await _pending(tester, store), before);
      expect(find.byKey(const ValueKey('view-only-discard')), findsOneWidget);
      await tester.runAsync(store.close);
    });
  });

  group('Discard changes in the sync popover and the uploads of the change',
      () {
    testWidgets(
        'an upload queued for a picture only the discarded change placed goes '
        'with it, and the chip ends on view only, synced', (tester) async {
      final store = await _storeOn(
        tester,
        _demoted(roleRead: true, alsoHeld: [_placesPicture('pic-new')]),
      );
      final container =
          await _openLiveChip(tester, store, [_upload('pic-new')]);
      expect(container.read(storeSyncFaceProvider), isA<HeldForYou>());

      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await _pending(tester, store), isEmpty);
      expect(
        [
          for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
            job.assetPublicId,
        ],
        isEmpty,
      );
      expect(container.read(storeSyncFaceProvider), const AllOnServer());
      expect(_tooltip(tester), startsWith('View only · Synced'));
      await tester.runAsync(store.close);
    });

    testWidgets(
        'edit access given back while the dialog is up: the uploads stay',
        (tester) async {
      final store = await _storeOn(
        tester,
        _demoted(roleRead: true, alsoHeld: [_placesPicture('pic-new')]),
      );
      final container = await _openLiveChip(
        tester,
        store,
        [_upload('pic-new')],
        reader: _Demoted.new,
      );
      final role =
          container.read(remoteEditorSnapshotProvider.notifier) as _Demoted;
      role.demote();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await tester.pumpAndSettle();
      role.promote();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await _pending(tester, store), isEmpty);
      expect(
        [
          for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
            job.assetPublicId,
        ],
        ['pic-new'],
      );
      await tester.runAsync(store.close);
    });

    testWidgets(
        'edit access given back while the discard is being saved: the uploads '
        'stay', (tester) async {
      final gate = CommitGate();
      final store = await _storeOn(
        tester,
        _demoted(roleRead: true, alsoHeld: [_placesPicture('pic-new')]),
        engine: (inner) => GatedEngine(inner, gate),
      );
      final container = await _openLiveChip(
        tester,
        store,
        [_upload('pic-new')],
        reader: _Demoted.new,
      );
      final role =
          container.read(remoteEditorSnapshotProvider.notifier) as _Demoted;
      role.demote();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await tester.pumpAndSettle();
      gate.hold();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await tester.pump(const Duration(milliseconds: 300));
      role.promote();
      gate.release();
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await _pending(tester, store), isEmpty);
      expect(
        [
          for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
            job.assetPublicId,
        ],
        ['pic-new'],
      );
      await tester.runAsync(store.close);
    });

    testWidgets(
        'an upload for a picture the strategy still shows from landed work '
        'stays, and the player is told why', (tester) async {
      final store = await _storeOn(
        tester,
        _demoted(
          roleRead: true,
          served: [
            PlacedImage(
              id: 'kept-image',
              position: const Offset(300, 300),
              aspectRatio: 1,
              scale: 100,
              fileExtension: '.png',
            ),
          ],
        ),
      );
      final container =
          await _openLiveChip(tester, store, [_upload('kept-image')]);

      await tester.tap(find.byKey(const ValueKey('view-only-discard')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await _pending(tester, store), isEmpty);
      expect(
        [
          for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
            job.assetPublicId,
        ],
        ['kept-image'],
      );
      expect(
        find.text(
          'Changes discarded. 1 image you added is kept because the strategy '
          'still uses it.',
        ),
        findsOneWidget,
      );
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 4));
      await tester.runAsync(store.close);
    });
  });

  group('work set aside when the strategy was replaced', () {
    Future<int> setAsideIn(WidgetTester tester, LibraryStore store) async =>
        (await tester.runAsync<int>(() async {
          final read = await store.readStrategy(strategyId);
          return ((read as Found).value.sync as CloudStrategy)
              .queue
              .strategy
              .setAside
              .count;
        }))!;

    Future<void> pressDiscard(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('replaced-discard')));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'the popover says the changes stay until discarded, and Discard asks '
        'first, then leaves the strategy synced', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      await _openLiveChip(tester, store, const [], reader: _Demoted.new);
      expect(
        find.text(
          'This strategy was replaced in the cloud, so 1 change made to the '
          'old version was set aside. That version no longer exists, so the '
          "change can't be sent. It stays on this computer until you discard "
          'it.',
        ),
        findsOneWidget,
      );

      await pressDiscard(tester);
      expect(
        find.text(
          '1 change made to the old version will be removed from this '
          "computer. This can't be undone.",
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await setAsideIn(tester, store), 0);
      expect(_tooltip(tester), startsWith('Synced'));
      await tester.runAsync(store.close);
    });

    testWidgets('Cancel leaves the set-aside changes as they were',
        (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      await _openLiveChip(tester, store, const [], reader: _Demoted.new);

      await pressDiscard(tester);
      await tester.tap(find.byKey(const ValueKey('confirm-alert-cancel')));
      await _settle(tester);

      expect(await setAsideIn(tester, store), 1);
      expect(_tooltip(tester), startsWith('Sync needs attention'));
      await tester.runAsync(store.close);
    });

    Future<int> setAsideOf(
      WidgetTester tester,
      LibraryStore store,
      String id,
    ) async =>
        (await tester.runAsync<int>(() async {
          final read = await store.readStrategy(id);
          return ((read as Found).value.sync as CloudStrategy)
              .queue
              .strategy
              .setAside
              .count;
        }))!;

    testWidgets(
        'another strategy opened while the dialog is up: confirming discards '
        'nothing in either', (tester) async {
      final store = await _storeOn(
        tester,
        _replacedWithWorkSetAside(otherStrategyToo: true),
      );
      final container =
          await _openLiveChip(tester, store, const [], reader: _Demoted.new);
      expect(await setAsideOf(tester, store, otherStrategy), 1);

      await pressDiscard(tester);
      (container.read(storeOwnedProvider.notifier) as _Owned)
          .opens(otherStrategy);
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);

      expect(await setAsideOf(tester, store, strategyId), 1);
      expect(await setAsideOf(tester, store, otherStrategy), 1);
      expect(find.text("Icarus couldn't save that choice. Try again."),
          findsOneWidget);
      await tester.runAsync(store.close);
    });

    testWidgets(
        'the sync button gone while the dialog is up: confirming discards '
        'nothing and says so', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      final buttonShown = ValueNotifier(true);
      await _openLiveChip(
        tester,
        store,
        const [],
        reader: _Demoted.new,
        buttonShown: buttonShown,
      );

      await pressDiscard(tester);
      buttonShown.value = false;
      await tester.pump();
      expect(find.byType(CloudSyncButton), findsNothing);
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(await setAsideIn(tester, store), 1);
      expect(find.text("Icarus couldn't save that choice. Try again."),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.runAsync(store.close);
    });

    testWidgets(
        'the session ending while the dialog is up: confirming discards '
        'nothing', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      final container =
          await _openLiveChip(tester, store, const [], reader: _Demoted.new);

      await pressDiscard(tester);
      (container.read(authProvider.notifier) as _SignedIn).sessionEnds();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);

      expect(await setAsideIn(tester, store), 1);
      expect(find.text("Icarus couldn't save that choice. Try again."),
          findsOneWidget);
      await tester.runAsync(store.close);
    });

    testWidgets(
        'the session ended with the editor open: pressing and confirming '
        'discards nothing', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      final container =
          await _openLiveChip(tester, store, const [], reader: _Demoted.new);
      (container.read(authProvider.notifier) as _SignedIn).sessionEnds();
      await tester.pump();

      await pressDiscard(tester);
      final confirm = find.byKey(const ValueKey('confirm-alert-confirm'));
      if (confirm.evaluate().isNotEmpty) await tester.tap(confirm);
      await _settle(tester);

      expect(await setAsideIn(tester, store), 1);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.runAsync(store.close);
    });

    testWidgets(
        'signed out at the press: no dialog opens, and the player is told '
        'to sign in again', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      final container =
          await _openLiveChip(tester, store, const [], reader: _Demoted.new);
      (container.read(authProvider.notifier) as _SignedIn).sessionEnds();
      await tester.pump();

      await pressDiscard(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const ValueKey('confirm-alert-confirm')), findsNothing);
      expect(
        find.text(
          'Your session ended. Sign in again to discard these changes.',
        ),
        findsOneWidget,
      );
      expect(await setAsideIn(tester, store), 1);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.runAsync(store.close);
    });

    testWidgets(
        'another account signed in while the dialog is up: confirming '
        'discards nothing', (tester) async {
      final store = await _storeOn(tester, _replacedWithWorkSetAside());
      final container =
          await _openLiveChip(tester, store, const [], reader: _Demoted.new);

      await pressDiscard(tester);
      (container.read(authProvider.notifier) as _SignedIn)
          .switchTo('someone-else');
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);

      expect(await setAsideIn(tester, store), 1);
      expect(find.text("Icarus couldn't save that choice. Try again."),
          findsOneWidget);
      await tester.runAsync(store.close);
    });

    for (final (role, reader, left) in [
      ('an editor keeps', _Demoted.new, ['pic-new']),
      ('a viewer drops', _Viewer.new, <String>[]),
    ]) {
      testWidgets(
          '$role the uploads of the strategy when discarding set-aside changes',
          (tester) async {
        final store = await _storeOn(
          tester,
          _replacedWithWorkSetAside(alsoSetAside: [_placesPicture('pic-new')]),
        );
        final container = await _openLiveChip(
          tester,
          store,
          [_upload('pic-new')],
          reader: reader,
        );

        await pressDiscard(tester);
        await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
        await _settle(tester);
        await tester.pump(const Duration(seconds: 1));

        expect(await setAsideIn(tester, store), 0);
        expect(
          [
            for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
              job.assetPublicId,
          ],
          left,
        );
        await tester.runAsync(store.close);
      });
    }

    testWidgets(
        'the sync button gone while the discard is being saved: the uploads '
        'are still cleaned up', (tester) async {
      final gate = CommitGate();
      final store = await _storeOn(
        tester,
        _replacedWithWorkSetAside(alsoSetAside: [_placesPicture('pic-new')]),
        engine: (inner) => GatedEngine(inner, gate),
      );
      final buttonShown = ValueNotifier(true);
      final container = await _openLiveChip(
        tester,
        store,
        [_upload('pic-new')],
        reader: _Viewer.new,
        buttonShown: buttonShown,
      );

      await pressDiscard(tester);
      gate.hold();
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      buttonShown.value = false;
      await tester.pump();
      expect(find.byType(CloudSyncButton), findsNothing);
      gate.release();
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(await setAsideIn(tester, store), 0);
      expect(
        [
          for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
            job.assetPublicId,
        ],
        isEmpty,
      );
      await tester.runAsync(store.close);
    });

    testWidgets(
        'uploads that could not be removed are told as the view-only discard '
        'tells them, not as synced', (tester) async {
      final store = await _storeOn(
        tester,
        _replacedWithWorkSetAside(alsoSetAside: [_placesPicture('pic-new')]),
      );
      await _openLiveChip(
        tester,
        store,
        [_upload('pic-new')],
        reader: _Viewer.new,
        uploadQueue: _UploadsNotRemoved.new,
      );

      await pressDiscard(tester);
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.text(
          "Icarus isn't sure that choice was saved. Keep Icarus open until "
          'the sync button says synced.',
        ),
        findsOneWidget,
      );
      expect(_tooltip(tester), isNot(startsWith('Synced')));
      await tester.runAsync(store.close);
    });

    testWidgets(
        'a discard the store could not write tells the player, and the changes '
        'stay set aside', (tester) async {
      RefusingEngine? refusing;
      final store = await _storeOn(
        tester,
        _replacedWithWorkSetAside(),
        engine: (inner) => refusing = RefusingEngine(inner),
      );
      await _openLiveChip(tester, store, const [], reader: _Demoted.new);

      await pressDiscard(tester);
      refusing!.leased!.refuseNext = 1;
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await _settle(tester);

      expect(find.text("Icarus couldn't save that choice. Try again."),
          findsOneWidget);
      expect(await setAsideIn(tester, store), 1);
      expect(_tooltip(tester), startsWith('Sync needs attention'));
      await tester.runAsync(store.close);
    });
  });
}

class _Viewer extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async => _Demoted._snapshot('viewer');
}

class _StoreFed extends StrategySaveStateNotifier {
  _StoreFed(this.store);

  final LibraryStore store;

  StrategySaveState _saved() => StrategySaveState(
        isDirty: false,
        isSaving: false,
        hasPendingCloudSync: false,
        cloudSyncError: null,
        hasPendingMediaSync: false,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
        storeOwned: StoreOwnedSave(
          canvasAheadOfStore: false,
          storeAheadOfServer: storeAheadOfServerIn(
            store,
            strategyId,
            SignedInAs(servedAccount),
          ),
        ),
      );

  @override
  StrategySaveState build() {
    final changes = store.changes.listen((_) => state = _saved());
    ref.onDispose(changes.cancel);
    return _saved();
  }
}

String _tooltip(WidgetTester tester) => tester
    .widget<EditorToolbarButton>(find.byType(EditorToolbarButton))
    .tooltip;

Future<ProviderContainer> _openLiveChip(
  WidgetTester tester,
  LibraryStore store,
  List<CloudMediaUploadJob> uploads, {
  RemoteEditorSnapshotNotifier Function() reader = _Viewer.new,
  CloudMediaUploadQueueNotifier Function(List<CloudMediaUploadJob> waiting)
      uploadQueue = _UploadsTheStoreDecides.new,
  ValueNotifier<bool>? buttonShown,
}) async {
  final container = ProviderContainer(overrides: [
    authProvider.overrideWith(_SignedIn.new),
    strategyProvider.overrideWith(_OpenCloud.new),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    strategyPageSessionProvider.overrideWith(_OnePage.new),
    cloudMediaUploadQueueProvider.overrideWith(() => uploadQueue(uploads)),
    convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    convexConnectionSnapshotProvider.overrideWithValue(true),
    libraryStoreProvider.overrideWith(() => _Stores(store)),
    storeOwnedProvider.overrideWith(() => _Owned(store)),
    strategySaveStateProvider.overrideWith(() => _StoreFed(store)),
    remoteEditorSnapshotProvider.overrideWith(reader),
    storeConflictRowsProvider.overrideWith((ref) => const []),
    storeHeldGoneProvider.overrideWith((ref) => Stream.value(<String>{})),
  ]);
  addTearDown(container.dispose);
  await tester.runAsync(
    () => container.read(remoteEditorSnapshotProvider.future),
  );
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: ToastificationWrapper(
      child: ShadApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: buttonShown ?? ValueNotifier(true),
            builder: (context, shown, _) => shown
                ? const CloudSyncButton(style: kEditorToolbarButtonStyle)
                : const SizedBox(),
          ),
        ),
      ),
    ),
  ));
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('cloud-sync-button-attention')));
  await tester.pumpAndSettle();
  return container;
}
