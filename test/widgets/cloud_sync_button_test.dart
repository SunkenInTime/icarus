import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/strategy/autosave_before_exit.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/const/update_checker.dart';
import 'package:icarus/l10n/cloud_sync_error_text.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/lineup_conflicts_provider.dart';
import 'package:icarus/providers/collab/strategy_conflict_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/desktop_update_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/update_status_provider.dart';
import 'package:icarus/strategy/lineup_group_changes.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/store_page_structure.dart'
    show OfferedPage, StorePageStructure, storePageStructureProvider;
import 'package:icarus/strategy/strategy_page_source.dart'
    show
        NotOwnedReason,
        NotStoreOwned,
        storeNotOwnedProvider,
        storeOwnedOpenProvider;
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus_library/icarus_library.dart'
    show DeletedByYou, DeviceFailure, NoAnswer, Released, Version;
import 'package:icarus/strategy/store_sync_face.dart' show HeldForYou, SendingStopped;
import 'package:icarus/strategy/store_choices.dart'
    show ConflictRow, HeldKind, Kept;
import 'package:icarus/widgets/client_upgrade_button.dart';
import 'package:icarus/widgets/cloud_sync_button.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

class _CloudStrategyProvider extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'cloud-strategy',
        strategyName: 'Cloud Strategy',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      );
}

/// Counts saves instead of writing; the outbox's state is the test's.
class _SavingStrategyProvider extends _CloudStrategyProvider {
  int saves = 0;

  @override
  Future<void> forceSaveNow(String id) async {
    saves += 1;
  }
}

class _HeldLocalSave extends StrategyProvider {
  final held = Completer<void>();

  @override
  StrategyState build() => const StrategyState(
        strategyId: 'asked-about',
        strategyName: 'Asked about',
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );

  @override
  Future<AutosaveBeforeExit> flushPendingAutosaveBeforeExit() async =>
      const NotAutosaved(NotAutosavedBecause.autosaveIsOff);

  @override
  Future<void> forceSaveNow(String id) => held.future;
}

class _ProtocolRepository extends Fake implements ConvexStrategyRepository {
  _ProtocolRepository({required this.accepts});

  final bool accepts;
  int asked = 0;

  @override
  Future<bool> serverAcceptsCloudProtocol() async {
    asked += 1;
    return accepts;
  }
}

class _SettledOpQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
      );
}

class _UnreliableOpQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        hasDurabilityFailure: true,
        lastError: 'Cloud work could not be verified in the durable outbox. '
            'Nothing was sent.',
      );
}

class _EmptyMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );
}

class _FixedMediaQueue extends CloudMediaUploadQueueNotifier {
  _FixedMediaQueue(this.initialState);

  final CloudMediaUploadQueueState initialState;

  @override
  CloudMediaUploadQueueState build() => initialState;
}

class _FixedOpQueue extends StrategyOpQueueNotifier {
  _FixedOpQueue(this.initialState);

  final StrategyOpQueueState initialState;

  @override
  StrategyOpQueueState build() => initialState;
}

class _FixedSaveState extends StrategySaveStateNotifier {
  _FixedSaveState(this.initialState);

  final StrategySaveState initialState;

  @override
  StrategySaveState build() => initialState;
}

class _AttentionOpQueue extends StrategyOpQueueNotifier {
  _AttentionOpQueue(
    this.rejectedCount, {
    this.hasOtherStrategyAttention = false,
    this.lastError,
    this.held = const {},
    this.paused = false,
  });

  /// Whether an element edit waits paused after failed sends.
  final bool paused;

  final int rejectedCount;
  final bool hasOtherStrategyAttention;
  final String? lastError;

  /// Page deletes held for review, waiting beside [rejectedCount] others.
  final Map<EntitySyncKey, ({String page, bool checked, String opId})> held;
  final List<Map<EntitySyncKey, String>> deletedAnyway = [];
  final List<Set<EntitySyncKey>> discarded = [];
  int retryRejectedCount = 0;
  int flushNowCount = 0;

  @override
  StrategyOpQueueState build() => StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        attentionByEntityKey: {
          for (var index = 0; index < rejectedCount; index++)
            EntitySyncKey.element('page-1', 'element-$index'):
                QueuedEntityIntent(
              entityKey: EntitySyncKey.element('page-1', 'element-$index'),
              pending: PendingOp(
                op: ElementPatchOp(
                  opId: 'rejected-$index',
                  elementPublicId: 'element-$index',
                  pagePublicId: 'page-1',
                  payload: const {'value': 'mine'},
                  expectedElementRevision: 1,
                ),
                clientId: 'client-a',
              ),
            ),
          for (final entry in held.entries)
            entry.key: QueuedEntityIntent(
              entityKey: entry.key,
              pending: PendingOp(
                op: PageDeleteOp(
                  opId: entry.value.opId,
                  pagePublicId: 'page-2',
                  expectedStrategyRevision: 1,
                ),
                clientId: 'client-a',
              ),
            ),
        },
        pausedByEntityKey: {
          if (paused)
            const EntitySyncKey.element('page-1', 'element-paused'):
                const QueuedEntityIntent(
              entityKey: EntitySyncKey.element('page-1', 'element-paused'),
              pending: PendingOp(
                op: ElementPatchOp(
                  opId: 'paused-1',
                  elementPublicId: 'element-paused',
                  pagePublicId: 'page-1',
                  payload: {'value': 'mine'},
                  expectedElementRevision: 1,
                ),
                clientId: 'client-a',
              ),
            ),
        },
        accountOutbox: hasOtherStrategyAttention
            ? const AccountStrategyOutboxSummary(
                accountId: 'account-a',
                strategies: {
                  'closed-strategy': StrategyOutboxSummary(
                    strategyPublicId: 'closed-strategy',
                    queuedCount: 0,
                    inFlightCount: 0,
                    pausedCount: 1,
                    attentionCount: 0,
                    successorCount: 0,
                  ),
                },
              )
            : const AccountStrategyOutboxSummary(),
        lastError: lastError ?? 'Some saved work needs attention.',
      );

  @override
  Future<void> retryPaused({bool flushImmediately = true}) async {}

  @override
  Future<void> retryRejected({bool flushImmediately = true}) async {
    retryRejectedCount += 1;
  }

  @override
  Map<EntitySyncKey, ({String page, bool checked, String opId})>
      heldPageDeletes() => held;

  @override
  Future<void> deleteHeldPagesAnyway(Map<EntitySyncKey, String> opIds) async {
    deletedAnyway.add(opIds);
  }

  @override
  Future<Set<EntitySyncKey>> discardRejected(
    Set<EntitySyncKey> entityKeys, {
    Map<EntitySyncKey, (String, String?)>? onlyIf,
  }) async {
    discarded.add(entityKeys);
    return entityKeys;
  }

  @override
  Future<void> flushNow() async {
    flushNowCount += 1;
  }
}

class _ConflictSession extends StrategyPageSessionNotifier {
  _ConflictSession({this.result = true, this.failure, this.keepBoth});

  final bool result;
  final Object? failure;

  /// What Keep both answers; by default what [result] says.
  final KeepBothOutcome? keepBoth;
  int useCloudCount = 0;
  int keepBothCount = 0;

  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-1',
        availablePageIds: ['page-1'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );

  @override
  Future<bool> useCloudVersionsForRejected() async {
    useCloudCount += 1;
    if (failure != null) throw failure!;
    return result;
  }

  @override
  Future<KeepBothOutcome> keepBothForRejected() async {
    keepBothCount += 1;
    if (failure != null) throw failure!;
    return keepBoth ??
        (result ? KeepBothOutcome.kept : KeepBothOutcome.unchanged);
  }
}

class _OfferedPages extends StorePageStructure {
  _OfferedPages(super.ref, this.offered);

  final List<String> offered;

  @override
  Future<List<OfferedPage>?> offeredForRestore() async => [
        for (final id in offered)
          OfferedPage(
            id,
            'A exec',
            deletedAt: null,
            restorableUntil: null,
            deletedBy: const DeletedByYou(),
          ),
      ];
}

class _DeletedPageSession extends StrategyPageSessionNotifier {
  _DeletedPageSession({
    required this.leaves,
    this.restore = const PageBack(),
    this.pageBackMeanwhile = false,
  });

  final bool leaves;
  final RestoreResult restore;
  final bool pageBackMeanwhile;
  int leaveCount = 0;
  int restoreCount = 0;

  @override
  StrategyPageSessionState build() => const StrategyPageSessionState(
        activePageId: 'page-1',
        availablePageIds: ['page-2'],
        transitionState: PageTransitionState.idle,
        isApplyingPage: false,
      );

  void teammateDeletes() => setStateForTest(
        state.copyWith(deletedPage: (pageId: 'page-1', name: 'A exec')),
      );

  @override
  Future<bool> leaveDeletedPage() async {
    leaveCount += 1;
    if (leaves || pageBackMeanwhile) {
      setStateForTest(state.copyWith(clearDeletedPage: true));
    }
    return leaves;
  }

  @override
  Future<RestoreResult> restoreDeletedPage() async {
    restoreCount += 1;
    if (restore is PageBack || pageBackMeanwhile) {
      setStateForTest(state.copyWith(clearDeletedPage: true));
    }
    return restore;
  }
}

class _FixedLiveSync extends ActivePageLiveSyncNotifier {
  _FixedLiveSync(this.fixed);

  final ActivePageLiveSyncState fixed;

  @override
  ActivePageLiveSyncState build() => fixed;
}

ProviderContainer _createContainer({
  bool connected = true,
  StrategyOpQueueState? opQueueState,
  CloudMediaUploadQueueState? mediaQueueState,
  StrategySaveState? saveState,
  ActivePageLiveSyncState? liveSyncState,
  ConvexAuthStatus? sessionStatus,
  ({DateTime? copiedAt})? shownCopy,
  LibraryStoreState? libraryStore,
}) {
  return ProviderContainer(
    overrides: [
      if (libraryStore != null)
        libraryStoreProvider.overrideWith(() => _FixedLibrary(libraryStore)),
      if (shownCopy != null)
        editorShownCopyProvider.overrideWithValue(shownCopy),
      if (sessionStatus != null)
        authProvider.overrideWith(() => _FixedSessionAuth(sessionStatus)),
      strategyProvider.overrideWith(_CloudStrategyProvider.new),
      if (liveSyncState != null)
        activePageLiveSyncProvider.overrideWith(
          () => _FixedLiveSync(liveSyncState),
        ),
      strategyOpQueueProvider.overrideWith(
        opQueueState == null
            ? _SettledOpQueue.new
            : () => _FixedOpQueue(opQueueState),
      ),
      cloudMediaUploadQueueProvider.overrideWith(
        mediaQueueState == null
            ? _EmptyMediaQueue.new
            : () => _FixedMediaQueue(mediaQueueState),
      ),
      convexConnectionProvider.overrideWith((ref) => Stream.value(connected)),
      if (saveState != null)
        strategySaveStateProvider.overrideWith(
          () => _FixedSaveState(saveState),
        ),
    ],
  );
}

ProviderContainer _createConflictContainer({
  required _AttentionOpQueue queue,
  required _ConflictSession session,
  List<LineupGroupConflict>? lineupConflicts,
}) {
  return ProviderContainer(
    overrides: [
      strategyProvider.overrideWith(_CloudStrategyProvider.new),
      strategyOpQueueProvider.overrideWith(() => queue),
      strategyPageSessionProvider.overrideWith(() => session),
      lineupConflictsProvider.overrideWithValue(lineupConflicts),
      cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue('account-a'),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
    ],
  );
}

final class _FixedLibrary extends LibraryStoreNotifier {
  _FixedLibrary(this.fixed);

  final LibraryStoreState fixed;

  @override
  LibraryStoreState build() => fixed;
}

Finder _syncButton(String status) =>
    find.byKey(ValueKey('cloud-sync-button-$status'));

String _syncTooltip(WidgetTester tester) {
  final button = tester.widget<EditorToolbarButton>(
    find.byType(EditorToolbarButton),
  );
  return button.tooltip;
}

final _english = lookupAppLocalizations(const Locale('en'));

void main() {
  setUp(() => StrategyView.onScreen.value = 1);
  tearDown(() => StrategyView.onScreen.value = 0);
  group('a store-owned strategy reads its chip from store ahead of server', () {
    StrategySaveState storeOwned(
      StoreAheadOfServer ahead, {
      bool canvasAhead = false,
    }) =>
        StrategySaveState(
          isDirty: canvasAhead,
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

    Future<(CloudSyncStatus, int)> chipFor(
      StrategySaveState saveState, {
      bool connected = true,
      ({DateTime? copiedAt})? shownCopy,
      CloudMediaUploadQueueState? mediaQueueState,
    }) async {
      final container = _createContainer(
        connected: connected,
        saveState: saveState,
        sessionStatus: ConvexAuthStatus.ready,
        shownCopy: shownCopy,
        mediaQueueState: mediaQueueState,
      );
      addTearDown(container.dispose);
      await container.read(convexConnectionProvider.future);
      return (
        container.read(cloudSyncStatusProvider),
        container.read(openStrategyUnsentChangesProvider),
      );
    }

    test('nothing ahead is synced', () async {
      expect(
        await chipFor(storeOwned(const StoreMatchesServer())),
        (CloudSyncStatus.synced, 0),
      );
    });

    test('work the old queue never held is still sending', () async {
      expect(
        await chipFor(storeOwned(const StoreSending(2))),
        (CloudSyncStatus.syncing, 2),
      );
    });

    test('offline, it counts what the store holds unsent', () async {
      expect(
        await chipFor(storeOwned(const StoreSending(2)), connected: false),
        (CloudSyncStatus.offline, 2),
      );
    });

    test('work refused by the server needs attention', () async {
      expect(
        (await chipFor(
                storeOwned(StoreNeedsUser(1, const {HeldFor.refused: 1}))))
            .$1,
        CloudSyncStatus.attention,
      );
    });

    test('a store it cannot vouch for is never synced', () async {
      expect(
        (await chipFor(storeOwned(const StoreUnverified()))).$1,
        CloudSyncStatus.syncing,
      );
    });

    test('a canvas ahead of the store is not synced yet', () async {
      expect(
        (await chipFor(
          storeOwned(const StoreMatchesServer(), canvasAhead: true),
        ))
            .$1,
        CloudSyncStatus.syncing,
      );
    });

    test("a page drawn from this computer's copy is not synced", () async {
      expect(
        (await chipFor(
          storeOwned(const StoreMatchesServer()),
          shownCopy: (copiedAt: null),
        ))
            .$1,
        CloudSyncStatus.offline,
      );
    });

    test('a media outbox not read back yet is not synced', () async {
      expect(
        (await chipFor(
          storeOwned(const StoreMatchesServer()),
          mediaQueueState: const CloudMediaUploadQueueState(
            jobs: [],
            isProcessing: false,
            durableLoaded: false,
          ),
        ))
            .$1,
        CloudSyncStatus.syncing,
      );
    });

    test('a media write it could not confirm needs attention', () async {
      expect(
        (await chipFor(
          storeOwned(const StoreMatchesServer()),
          mediaQueueState: const CloudMediaUploadQueueState(
            jobs: [],
            isProcessing: false,
            durabilityError: 'Media work could not be saved on this device.',
          ),
        ))
            .$1,
        CloudSyncStatus.attention,
      );
    });
  });
  test('restored active-strategy media renders as syncing', () {
    final container = _createContainer(
      mediaQueueState: CloudMediaUploadQueueState(
        jobs: [
          CloudMediaUploadJob(
            jobId: 'restored-image',
            accountId: 'account-a',
            strategyPublicId: 'cloud-strategy',
            assetPublicId: 'restored-image',
            fileExtension: 'png',
            mimeType: 'image/png',
            referenceDurable: false,
            updatedAt: DateTime.utc(2026),
          ),
        ],
        isProcessing: false,
      ),
    );
    addTearDown(container.dispose);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.syncing);
    expect(
      container.read(cloudSyncStatusProvider),
      isNot(CloudSyncStatus.synced),
    );
  });

  test('restored active-strategy media errors remain visible offline',
      () async {
    final container = _createContainer(
      connected: false,
      mediaQueueState: CloudMediaUploadQueueState(
        jobs: [
          CloudMediaUploadJob(
            jobId: 'missing-image',
            accountId: 'account-a',
            strategyPublicId: 'cloud-strategy',
            assetPublicId: 'missing-image',
            fileExtension: 'png',
            mimeType: 'image/png',
            updatedAt: DateTime.utc(2026),
            phase: MediaUploadFailed(
                why: 'Local media file is missing.', attempts: 1),
          ),
        ],
        isProcessing: false,
      ),
    );
    addTearDown(container.dispose);
    await container.read(convexConnectionProvider.future);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.attention);
  });

  test(
      'nothing is synced until the session is ready, even with the socket '
      'back', () async {
    Future<CloudSyncStatus> statusFor(ConvexAuthStatus session) async {
      final container = _createContainer(sessionStatus: session);
      addTearDown(container.dispose);
      await container.read(convexConnectionProvider.future);
      return container.read(cloudSyncStatusProvider);
    }

    // Socket connected, queues settled: only the session differs.
    expect(await statusFor(ConvexAuthStatus.ready), CloudSyncStatus.synced);
    expect(
      await statusFor(ConvexAuthStatus.offline),
      CloudSyncStatus.offline,
    );
    expect(
      await statusFor(ConvexAuthStatus.configuring),
      CloudSyncStatus.syncing,
    );
    expect(
      await statusFor(ConvexAuthStatus.incident),
      CloudSyncStatus.attention,
    );
  });

  testWidgets(
      'an editor kept view only by an open the store does not own reads why '
      'in one line; a viewer and a link view keep their own words',
      (tester) async {
    for (final (reason, label) in [
      (NotOwnedReason.draining, 'View only · Sending your earlier changes…'),
      (
        NotOwnedReason.storeNotReady,
        'View only · Waiting for your library to open',
      ),
      (
        NotOwnedReason.notOnThisDevice,
        'View only · Go online to edit this strategy',
      ),
      (NotOwnedReason.cannotEdit, 'Synced'),
      (NotOwnedReason.linkView, 'Synced'),
    ]) {
      final container = _createContainer(
        sessionStatus: ConvexAuthStatus.ready,
        libraryStore: const LibraryStoreOpening(StoreDatabase('icarus-library')),
      );
      await container.read(convexConnectionProvider.future);
      container.read(storeNotOwnedProvider.notifier).state =
          NotStoreOwned('cloud-strategy', reason);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
                body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
          ),
        ),
      );
      await tester.pump();
      expect(_syncTooltip(tester), label, reason: '$reason');
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    }
  });

  testWidgets(
      'an editor kept view only because the library on this device stopped '
      'or could not open is never told it is waiting for it', (tester) async {
    for (final (store, label) in [
      (
        LibraryStoreStopped(
          const StoreDatabase('icarus-library'),
          const NoAnswer('a write', Duration(seconds: 1)),
          () async => const Released(),
        ),
        'View only · Saving stopped',
      ),
      (
        const LibraryStoreRefused(
          StoreDatabase('icarus-library'),
          DeviceFailure('the disk is full'),
        ),
        'View only',
      ),
      (
        const LibraryStoreTooSmall(StoreDatabase('icarus-library'), 64),
        'View only',
      ),
    ]) {
      final container = _createContainer(
        sessionStatus: ConvexAuthStatus.ready,
        libraryStore: store,
      );
      await container.read(convexConnectionProvider.future);
      container.read(storeNotOwnedProvider.notifier).state =
          const NotStoreOwned('cloud-strategy', NotOwnedReason.storeNotReady);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
                body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
          ),
        ),
      );
      await tester.pump();
      expect(_syncTooltip(tester), label, reason: '$store');
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    }
  });

  testWidgets(
      "a page drawn from this computer's copy is never Synced, and says "
      'how old the copy is', (tester) async {
    final copiedAt = _recentCopyTime();
    // Connected and ready, queues settled: only the copy differs.
    final container = _createContainer(
      sessionStatus: ConvexAuthStatus.ready,
      shownCopy: (copiedAt: copiedAt),
    );
    addTearDown(container.dispose);
    await container.read(convexConnectionProvider.future);
    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.offline);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();

    expect(_syncButton('offline'), findsOneWidget);
    final time = MaterialLocalizations.of(
      tester.element(find.byType(CloudSyncButton)),
    ).formatTimeOfDay(TimeOfDay.fromDateTime(copiedAt));
    expect(
      _syncTooltip(tester),
      "Offline. Showing this computer's copy from $time; changes stay on "
      'this device',
    );
  });

  testWidgets("the copy's tooltip counts the changes saved on this computer",
      (tester) async {
    final copiedAt = _recentCopyTime();
    final container = _createContainer(
      connected: false,
      shownCopy: (copiedAt: copiedAt),
      opQueueState: const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'cloud-strategy': StrategyOutboxSummary(
              strategyPublicId: 'cloud-strategy',
              queuedCount: 1,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(_syncButton('offline'), findsOneWidget);
    final time = MaterialLocalizations.of(
      tester.element(find.byType(CloudSyncButton)),
    ).formatTimeOfDay(TimeOfDay.fromDateTime(copiedAt));
    expect(
      _syncTooltip(tester),
      "Offline. Showing this computer's copy from $time · 1 change saved on "
      'this computer',
    );
  });

  testWidgets('an active text draft can never appear synced', (tester) async {
    final container = _createContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();

    expect(_syncButton('synced'), findsOneWidget);

    container
        .read(textDraftProvider.notifier)
        .setDraft('text-1', 'visible local edit');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(_syncButton('editing'), findsOneWidget);
    expect(_syncButton('synced'), findsNothing);

    expect(_syncTooltip(tester), 'Edit not synced yet');
  });

  testWidgets('offline remains visible while a text draft is active',
      (tester) async {
    final container = _createContainer(connected: false);
    addTearDown(container.dispose);
    container
        .read(textDraftProvider.notifier)
        .setDraft('text-1', 'offline edit');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(_syncButton('offline'), findsOneWidget);
    expect(_syncButton('editing'), findsNothing);
    expect(_syncButton('synced'), findsNothing);
  });

  test('status provider prioritizes connectivity over an offline flush error',
      () async {
    final container = _createContainer(
      connected: false,
      saveState: const StrategySaveState(
        isDirty: true,
        isSaving: false,
        hasPendingCloudSync: true,
        cloudSyncError: 'Cloud connection is offline.',
        hasPendingMediaSync: false,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
      ),
    );
    addTearDown(container.dispose);
    await container.read(convexConnectionProvider.future);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.offline);
  });

  test('real queue attention remains visible while offline', () async {
    const entityKey = EntitySyncKey.strategy();
    const intent = QueuedEntityIntent(
      entityKey: entityKey,
      pending: PendingOp(
        op: StrategyPatchOp(
          opId: 'conflicted-op',
          payload: <String, dynamic>{'name': 'conflicted'},
          expectedStrategyRevision: 1,
        ),
        clientId: 'client-a',
      ),
    );
    final container = _createContainer(
      connected: false,
      opQueueState: StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        attentionByEntityKey: <EntitySyncKey, QueuedEntityIntent>{
          entityKey: intent,
        },
        durableLoaded: true,
      ),
    );
    addTearDown(container.dispose);
    await container.read(convexConnectionProvider.future);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.attention);
  });

  test('queued work in another strategy prevents a synced status', () {
    final container = _createContainer(
      opQueueState: const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'closed-strategy': StrategyOutboxSummary(
              strategyPublicId: 'closed-strategy',
              queuedCount: 1,
              inFlightCount: 0,
              pausedCount: 0,
              attentionCount: 0,
              successorCount: 0,
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.syncing);
  });

  testWidgets('inactive attention directs the user to the cloud library',
      (tester) async {
    final container = _createContainer(
      opQueueState: const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        accountOutbox: AccountStrategyOutboxSummary(
          accountId: 'account-a',
          strategies: {
            'closed-strategy': StrategyOutboxSummary(
              strategyPublicId: 'closed-strategy',
              queuedCount: 0,
              inFlightCount: 0,
              pausedCount: 1,
              attentionCount: 0,
              successorCount: 0,
              reason: 'Retry limit reached',
            ),
          },
        ),
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();

    expect(_syncButton('attention'), findsOneWidget);
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Saved work in another strategy needs attention. Open it from the '
        'Cloud library to review the reason.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retry sync'), findsNothing);
  });

  test('media errors remain visible while offline', () async {
    final container = _createContainer(
      connected: false,
      saveState: const StrategySaveState(
        isDirty: false,
        isSaving: false,
        hasPendingCloudSync: true,
        cloudSyncError: null,
        hasPendingMediaSync: true,
        mediaSyncErrorCount: 1,
        lastPersistedAt: null,
      ),
    );
    addTearDown(container.dispose);
    await container.read(convexConnectionProvider.future);

    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.attention);
  });

  testWidgets('offline flush errors render Offline instead of Needs attention',
      (tester) async {
    final container = _createContainer(
      connected: false,
      saveState: const StrategySaveState(
        isDirty: true,
        isSaving: false,
        hasPendingCloudSync: true,
        cloudSyncError: 'Cloud connection is offline.',
        hasPendingMediaSync: false,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
      ),
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(_syncButton('offline'), findsOneWidget);
    expect(_syncButton('attention'), findsNothing);
  });

  testWidgets('offline, it counts the changes saved on this computer',
      (tester) async {
    StrategyOpQueueState waiting(int queued, {int inFlight = 0}) =>
        StrategyOpQueueState(
          accountId: 'account-a',
          strategyPublicId: 'cloud-strategy',
          clientId: 'client-a',
          durableLoaded: true,
          accountOutbox: AccountStrategyOutboxSummary(
            accountId: 'account-a',
            strategies: {
              'cloud-strategy': StrategyOutboxSummary(
                strategyPublicId: 'cloud-strategy',
                queuedCount: queued,
                inFlightCount: inFlight,
                pausedCount: 0,
                attentionCount: 0,
                // A newer change behind one being sent is the same item.
                successorCount: inFlight,
              ),
              // Another strategy's changes are not this one's.
              'other-strategy': const StrategyOutboxSummary(
                strategyPublicId: 'other-strategy',
                queuedCount: 4,
                inFlightCount: 0,
                pausedCount: 0,
                attentionCount: 0,
                successorCount: 0,
              ),
            },
          ),
        );
    for (final (state, label) in [
      (waiting(5, inFlight: 1), 'Offline · 6 changes saved on this computer'),
      (waiting(1), 'Offline · 1 change saved on this computer'),
      (waiting(0), 'Offline, changes stay on this device'),
    ]) {
      final container = _createContainer(connected: false, opQueueState: state);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
                body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_syncButton('offline'), findsOneWidget);
      expect(_syncTooltip(tester), label);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    }
  });

  testWidgets('durability uncertainty never appears synced or reliable',
      (tester) async {
    final container = ProviderContainer(
      overrides: [
        strategyProvider.overrideWith(_CloudStrategyProvider.new),
        strategyOpQueueProvider.overrideWith(_UnreliableOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
        convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();

    final queue = container.read(strategyOpQueueProvider);
    expect(queue.outboxIsReliable, isFalse);
    expect(_syncButton('attention'), findsOneWidget);
    expect(_syncButton('synced'), findsNothing);

    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();
    expect(find.text('Retry sync'), findsOneWidget);
    expect(find.textContaining('safely stored'), findsNothing);
  });

  group('when the server needs a newer Icarus', () {
    ProviderContainer upgradeContainer({
      bool updateWaiting = false,
      StrategyOpQueueState? queue,
      StrategyProvider? strategy,
      _ProtocolRepository? repository,
      void Function()? onUpdateCheck,
    }) {
      final container = ProviderContainer(
        overrides: [
          strategyProvider.overrideWith(
            strategy == null ? _CloudStrategyProvider.new : () => strategy,
          ),
          strategyOpQueueProvider.overrideWith(
            queue == null ? _SettledOpQueue.new : () => _FixedOpQueue(queue),
          ),
          cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
          authProvider.overrideWith(_ReadyAuthProvider.new),
          convexConnectionSnapshotProvider.overrideWithValue(true),
          convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
          appUpdateStatusProvider.overrideWith((ref) async {
            onUpdateCheck?.call();
            return UpdateCheckResult(
              isSupported: true,
              isUpdateAvailable: updateWaiting,
              source: 'test',
            );
          }),
          desktopUpdateControllerProvider.overrideWithValue(null),
          if (repository != null)
            convexStrategyRepositoryProvider.overrideWithValue(repository),
        ],
      );
      container.read(clientUpgradeRequiredProvider.notifier).noteError(
            clientUpgradeRequiredQueueError,
          );
      return container;
    }

    Future<void> pump(
      WidgetTester tester,
      ProviderContainer container,
      Widget child,
    ) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: ToastificationWrapper(
            child: ShadApp(home: Scaffold(body: child)),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> openPopover(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      await pump(
        tester,
        container,
        const CloudSyncButton(style: kEditorToolbarButtonStyle),
      );
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
    }

    test('nothing appears synced, even with nothing queued', () async {
      final container = upgradeContainer();
      addTearDown(container.dispose);
      await container.read(convexConnectionProvider.future);

      expect(
        container.read(cloudSyncStatusProvider),
        CloudSyncStatus.attention,
      );
    });

    testWidgets('says so and offers the update in place of a retry',
        (tester) async {
      final container = upgradeContainer(updateWaiting: true);
      addTearDown(container.dispose);

      await openPopover(tester, container);

      expect(
        find.text('Icarus was updated. Install the update to keep syncing.'),
        findsOneWidget,
      );
      expect(find.text('Update'), findsOneWidget);
      expect(find.text('Retry sync'), findsNothing);
      expect(find.text('Keep mine'), findsNothing);
    });

    test('looks for the update again once refused', () async {
      var checks = 0;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final previous = UpdateChecker.windowsStoreCheckOverride;
      UpdateChecker.windowsStoreCheckOverride = () async {
        checks += 1;
        return <String, dynamic>{
          'isSupported': true,
          'isUpdateAvailable': false,
        };
      };
      addTearDown(() => UpdateChecker.windowsStoreCheckOverride = previous);

      await container.read(appUpdateStatusProvider.future);
      expect(checks, 1);
      container
          .read(clientUpgradeRequiredProvider.notifier)
          .noteError(clientUpgradeRequiredQueueError);
      await container.read(appUpdateStatusProvider.future);

      expect(checks, 2);
    });

    testWidgets(
        'says honestly when no update is there yet, and can check again',
        (tester) async {
      var checks = 0;
      final repository = _ProtocolRepository(accepts: true);
      final container = upgradeContainer(
        repository: repository,
        onUpdateCheck: () => checks += 1,
      );
      addTearDown(container.dispose);

      await openPopover(tester, container);

      expect(
        find.textContaining("the update isn't available for this app yet"),
        findsOneWidget,
      );
      expect(find.textContaining('Your saved work stays on this device'),
          findsOneWidget);
      expect(find.textContaining('Install the update'), findsNothing);
      expect(find.text('Retry sync'), findsNothing);
      final checksBefore = checks;

      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      // The update is looked for again, and the server asked whether it
      // accepts this build again (a rolled-back deploy), which it does.
      expect(checks, greaterThan(checksBefore));
      expect(repository.asked, 1);
      expect(container.read(clientUpgradeRequiredProvider), isFalse);
    });

    testWidgets('unsaved work outranks the refusal and is never reloaded away',
        (tester) async {
      final container = upgradeContainer(
        updateWaiting: true,
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          strategyPublicId: 'cloud-strategy',
          clientId: 'client-a',
          durableLoaded: true,
          hasDurabilityFailure: true,
          lastError: 'Cloud work could not be verified in the durable '
              'outbox. Nothing was sent.',
        ),
      );
      addTearDown(container.dispose);

      await openPopover(tester, container);

      expect(find.text('Retry sync'), findsOneWidget);
      expect(find.textContaining('Icarus was updated'), findsNothing);
      expect(find.byKey(const ValueKey('client-upgrade-button')), findsNothing);
    });

    testWidgets('the web reloads when no work is waiting to be kept',
        (tester) async {
      final strategy = _SavingStrategyProvider();
      final container = upgradeContainer(strategy: strategy);
      addTearDown(container.dispose);
      var reloads = 0;

      await pump(
        tester,
        container,
        ClientUpgradeNotice(
          isWeb: true,
          onReload: () => reloads += 1,
          builder: (context, message, action) =>
              Column(children: [Text(message), action!]),
        ),
      );
      expect(find.text('Icarus was updated. Reload to keep syncing.'),
          findsOneWidget);
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();

      expect(reloads, 1);
    });

    testWidgets(
        'a reload whose Save ends after another strategy opened asks again '
        'instead of reloading over it', (tester) async {
      final strategy = _HeldLocalSave();
      final container = upgradeContainer(strategy: strategy);
      addTearDown(container.dispose);
      container.read(strategySaveStateProvider.notifier).markDirty();
      var reloads = 0;

      await pump(
        tester,
        container,
        ClientUpgradeNotice(
          isWeb: true,
          onReload: () => reloads += 1,
          builder: (context, message, action) =>
              Column(children: [Text(message), action!]),
        ),
      );
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pump();
      strategy.setFromState(const StrategyState(
        strategyId: 'opened-since',
        strategyName: 'Opened since',
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      ));
      strategy.held.complete();
      await tester.pumpAndSettle();

      expect(reloads, 0);
      expect(find.text('Save changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(reloads, 0);
    });

    testWidgets('reload asks first while the outbox is uncertain',
        (tester) async {
      final strategy = _SavingStrategyProvider();
      final container = upgradeContainer(
        strategy: strategy,
        queue: const StrategyOpQueueState(
          accountId: 'account-a',
          strategyPublicId: 'cloud-strategy',
          clientId: 'client-a',
          durableLoaded: true,
          hasDurabilityFailure: true,
        ),
      );
      addTearDown(container.dispose);
      var reloads = 0;

      await pump(
        tester,
        container,
        ClientUpgradeNotice(
          isWeb: true,
          onReload: () => reloads += 1,
          builder: (context, message, action) =>
              Column(children: [Text(message), action!]),
        ),
      );
      await tester.tap(find.text('Reload'));
      await tester.pumpAndSettle();

      // The same guard as leaving the strategy: it can't confirm the work
      // is kept on this device, so it offers to stay, never to leave.
      expect(reloads, 0);
      expect(find.text('Cloud sync pending'), findsOneWidget);
      expect(find.text('Leave anyway'), findsNothing);
      await tester.tap(find.text('Stay here'));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('conflict popover offers an explicit cloud choice',
      (tester) async {
    final queue = _AttentionOpQueue(2);
    final session = _ConflictSession();
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.text('Use cloud'), findsOneWidget);
    expect(find.text('Keep mine'), findsOneWidget);
    expect(
      find.textContaining('applies to all 2 conflicting changes'),
      findsOneWidget,
    );
    // An element conflict has no lineup changes to list and nothing to keep
    // beside the cloud's version.
    expect(find.text('Keep both'), findsNothing);
    expect(find.text('Your changes'), findsNothing);

    await tester.tap(find.text('Use cloud'));
    await tester.pumpAndSettle();

    expect(session.useCloudCount, 1);
    expect(queue.retryRejectedCount, 0);
    expect(queue.flushNowCount, 0);
  });

  group('lineup conflicts', () {
    LineupChange change(String name, LineupChangeKind kind) =>
        LineupChange(name: name, kinds: [kind]);

    final conflicts = [
      LineupGroupConflict(
        key: const EntitySyncKey.lineup('page-1', 'link-a'),
        yours: [change('Heaven', LineupChangeKind.notesEdited)],
        cloud: [
          change('Mid', LineupChangeKind.renamed),
          change('Short', LineupChangeKind.added),
          change('Long', LineupChangeKind.landingMoved),
          change('Deep', LineupChangeKind.deleted),
          const LineupChange(
            agent: 'Sova',
            kinds: [LineupChangeKind.imagesChanged],
          ),
        ],
      ),
    ];

    Future<void> openPopover(
        WidgetTester tester, ProviderContainer container) async {
      // The test font sets every glyph a full em wide, so the lists wrap far
      // more than in the app; a desktop-sized window gives them the room.
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
                body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
    }

    Finder line(String text) => find.text(text, findRichText: true);

    testWidgets(
        'without the version both sides started from, list one section of '
        'how yours differs from the cloud', (tester) async {
      final queue = _AttentionOpQueue(1);
      final session = _ConflictSession();
      final container = _createConflictContainer(
        queue: queue,
        session: session,
        lineupConflicts: [
          LineupGroupConflict(
            key: const EntitySyncKey.lineup('page-1', 'link-a'),
            yours: [
              change('Heaven', LineupChangeKind.notesEdited),
              change('Mid', LineupChangeKind.notesEdited),
            ],
            cloud: null,
          ),
          // One conflict without that version is enough to show none of
          // the sides' changes apart.
          LineupGroupConflict(
            key: const EntitySyncKey.lineup('page-1', 'link-z'),
            yours: [change('Long', LineupChangeKind.landingMoved)],
            cloud: [change('Short', LineupChangeKind.added)],
          ),
        ],
      );
      addTearDown(container.dispose);
      await openPopover(tester, container);

      expect(
          find.text('How your version differs from the cloud'), findsOneWidget);
      expect(line('Heaven · notes edited'), findsOneWidget);
      expect(line('Mid · notes edited'), findsOneWidget);
      expect(line('Long · landing moved'), findsOneWidget);
      expect(find.text('Your changes'), findsNothing);
      expect(find.text('Cloud changes'), findsNothing);
      expect(line('Short · added'), findsNothing);
      expect(find.text('Keep both'), findsOneWidget);
    });

    testWidgets('list what each side changed and offer Keep both',
        (tester) async {
      final queue = _AttentionOpQueue(1);
      final session = _ConflictSession();
      final container = _createConflictContainer(
        queue: queue,
        session: session,
        lineupConflicts: conflicts,
      );
      addTearDown(container.dispose);
      await openPopover(tester, container);

      expect(
        find.textContaining('A teammate changed these lineups'),
        findsOneWidget,
      );
      expect(find.text('Your changes'), findsOneWidget);
      expect(line('Heaven · notes edited'), findsOneWidget);
      expect(find.text('Cloud changes'), findsOneWidget);
      expect(line('Mid · renamed'), findsOneWidget);
      expect(line('Short · added'), findsOneWidget);
      expect(line('Long · landing moved'), findsOneWidget);
      expect(line('Deep · deleted'), findsOneWidget);
      // Past four lines the rest are counted.
      expect(line('Sova lineup · images changed'), findsNothing);
      expect(find.text('and 1 more lineup'), findsOneWidget);
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep mine'), findsOneWidget);
      expect(find.text('Keep both'), findsOneWidget);

      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();

      expect(session.keepBothCount, 1);
      expect(session.useCloudCount, 0);
      expect(queue.retryRejectedCount, 0);
      expect(queue.flushNowCount, 0);
    });

    testWidgets(
        'a change that no longer fits lists what the teammate changed and '
        'says Keep mine replaces all of it', (tester) async {
      final queue = _AttentionOpQueue(1);
      final session = _ConflictSession();
      // The user edited Heaven's notes offline; a teammate deleted Heaven
      // and edited Mid's notes. The page shows the user's whole group.
      final container = _createConflictContainer(
        queue: queue,
        session: session,
        lineupConflicts: [
          LineupGroupConflict(
            key: const EntitySyncKey.lineup('page-1', 'link-a'),
            yours: [change('Heaven', LineupChangeKind.notesEdited)],
            cloud: [
              change('Mid', LineupChangeKind.notesEdited),
              change('Heaven', LineupChangeKind.deleted),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);
      container
          .read(strategySaveStateProvider.notifier)
          .setCloudSyncError(undrawableWorkMessage);
      await openPopover(tester, container);

      expect(
        find.textContaining(
          'so your change was not sent. The page shows your version, still '
          'saved on this device.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Keep mine saves these lineups exactly as shown, replacing all of '
          'their changes, even to lineups you did not edit.',
        ),
        findsOneWidget,
      );
      expect(find.text('Your changes'), findsOneWidget);
      expect(line('Heaven · notes edited'), findsOneWidget);
      expect(find.text('Cloud changes'), findsOneWidget);
      expect(line('Mid · notes edited'), findsOneWidget);
      expect(line('Heaven · deleted'), findsOneWidget);
      expect(find.text('No lineup changes'), findsNothing);
      // The field-by-field wording, and the reason told twice, are not.
      expect(find.textContaining('Keep mine replaces their changes'),
          findsNothing);
      expect(
          find.textContaining('A saved change no longer fits'), findsNothing);
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep both'), findsOneWidget);

      // Nothing is replaced until the user chooses Keep mine.
      expect(queue.retryRejectedCount, 0);
      await tester.tap(find.text('Keep mine'));
      await tester.pumpAndSettle();
      expect(queue.retryRejectedCount, 1);
      expect(session.useCloudCount, 0);
    });

    testWidgets(
        'a copy that did not finish saving offers Use cloud, not Keep mine',
        (tester) async {
      final queue = _AttentionOpQueue(3);
      final session = _ConflictSession();
      final container = _createConflictContainer(
        queue: queue,
        session: session,
      );
      addTearDown(container.dispose);
      container
          .read(strategySaveStateProvider.notifier)
          .setCloudSyncError(incompletePageCopyMessage('Page 2'));
      await openPopover(tester, container);

      expect(find.textContaining("didn't finish saving"), findsOneWidget);
      expect(find.text('Keep mine'), findsNothing);
      expect(find.text('Retry sync'), findsNothing);
      expect(find.text('Use cloud'), findsOneWidget);
    });

    testWidgets('a Keep both that cannot load the cloud version says so',
        (tester) async {
      final queue = _AttentionOpQueue(1);
      final session = _ConflictSession(result: false);
      final container = _createConflictContainer(
        queue: queue,
        session: session,
        lineupConflicts: conflicts,
      );
      addTearDown(container.dispose);
      await openPopover(tester, container);

      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();

      expect(session.keepBothCount, 1);
      expect(
        find.text('Could not load the cloud version. Nothing was changed.'),
        findsOneWidget,
      );
      expect(find.text('Keep both'), findsOneWidget);
    });

    testWidgets(
        'a Keep both that copied but could not resolve says the conflict '
        'is still open', (tester) async {
      final queue = _AttentionOpQueue(1);
      final session = _ConflictSession(keepBoth: KeepBothOutcome.copiesOnly);
      final container = _createConflictContainer(
        queue: queue,
        session: session,
        lineupConflicts: conflicts,
      );
      addTearDown(container.dispose);
      await openPopover(tester, container);

      await tester.tap(find.text('Keep both'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Your version was added as a copy'),
        findsOneWidget,
      );
      expect(find.textContaining('the conflict is still open'), findsOneWidget);
    });
  });

  testWidgets(
      'active conflict controls remain when another strategy needs attention',
      (tester) async {
    final queue = _AttentionOpQueue(
      1,
      hasOtherStrategyAttention: true,
    );
    final session = _ConflictSession();
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.text('Use cloud'), findsOneWidget);
    expect(find.text('Keep mine'), findsOneWidget);
    expect(find.textContaining('Choose which version to keep'), findsOneWidget);
    expect(
      find.textContaining('another strategy also needs attention'),
      findsOneWidget,
    );
    expect(find.textContaining('Cloud library'), findsOneWidget);
  });

  group('a page delete held because its page changed', () {
    const heldKey = EntitySyncKey.pageChange('change-1');

    Future<_AttentionOpQueue> open(
      WidgetTester tester, {
      required int otherRejected,
      _ConflictSession? session,
      bool paused = false,
      String? savedError,
      bool checked = true,
    }) async {
      final queue = _AttentionOpQueue(
        otherRejected,
        paused: paused,
        held: {heldKey: (page: 'B main', checked: checked, opId: 'held-1')},
        lastError: otherRejected > 0
            ? 'Some saved work needs attention.'
            : checked
                ? 'B main $pageChangedSinceDeleteReason'
                : 'B main $pageUncheckedBeforeDeleteReason',
      );
      final container = _createConflictContainer(
        queue: queue,
        session: session ?? _ConflictSession(),
      );
      addTearDown(container.dispose);
      // An edit since cleared the save state's copy of the reason.
      container.read(strategySaveStateProvider.notifier).markDirty();
      if (savedError != null) {
        container
            .read(strategySaveStateProvider.notifier)
            .setCloudSyncError(savedError);
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
              body: CloudSyncButton(style: kEditorToolbarButtonStyle),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
      return queue;
    }

    const warning =
        'B main changed since you deleted it. Review before deleting.';

    testWidgets('says why and offers Keep the page and Delete anyway',
        (tester) async {
      final queue = await open(tester, otherRejected: 0);

      expect(find.textContaining(warning), findsOneWidget);
      expect(find.textContaining('Another edit reached'), findsNothing);
      expect(find.text('Use cloud'), findsNothing);
      expect(find.text('Keep mine'), findsNothing);
      expect(
        find.widgetWithText(ShadButton, 'Delete anyway'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ShadButton>(
                find.widgetWithText(ShadButton, 'Delete anyway'))
            .variant,
        ShadButtonVariant.destructive,
      );
      expect(
        tester
            .widget<ShadButton>(
                find.widgetWithText(ShadButton, 'Keep the page'))
            .variant,
        ShadButtonVariant.primary,
      );

      await tester.tap(find.text('Delete anyway'));
      await tester.pumpAndSettle();
      expect(queue.deletedAnyway, [
        {heldKey: 'held-1'},
      ]);
      expect(queue.retryRejectedCount, 0);

      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep the page'));
      await tester.pumpAndSettle();
      expect(queue.discarded, [
        {heldKey},
      ]);
    });

    testWidgets(
        'a page this computer could not check is not said to have changed, '
        'and keeps both choices', (tester) async {
      final queue = await open(tester, otherRejected: 0, checked: false);

      expect(
        find.textContaining(
          "Icarus couldn't check B main for a teammate's changes. Review it "
          'before deleting.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('changed since'), findsNothing);
      expect(find.text('Use cloud'), findsNothing);

      await tester.tap(find.text('Delete anyway'));
      await tester.pumpAndSettle();
      expect(queue.deletedAnyway, [
        {heldKey: 'held-1'},
      ]);

      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep the page'));
      await tester.pumpAndSettle();
      expect(queue.discarded, [
        {heldKey},
      ]);
    });

    testWidgets('leaves Retry sync to paused work beside it', (tester) async {
      final queue = await open(
        tester,
        otherRejected: 0,
        paused: true,
      );

      expect(find.textContaining(warning), findsOneWidget);
      expect(find.textContaining('Retry to send them now.'), findsOneWidget);
      expect(find.text('Delete anyway'), findsOneWidget);
      expect(find.text('Keep the page'), findsOneWidget);
      expect(find.text('Keep mine'), findsNothing);

      await tester.tap(find.text('Retry sync'));
      await tester.pumpAndSettle();
      expect(queue.retryRejectedCount, 1);
      expect(queue.deletedAnyway, isEmpty);
    });

    testWidgets('shows beside a copy that did not finish saving',
        (tester) async {
      await open(
        tester,
        otherRejected: 1,
        savedError: incompletePageCopyMessage('Page 3'),
      );

      expect(find.textContaining(warning), findsOneWidget);
      expect(find.textContaining("The copy of Page 3 didn't finish saving"),
          findsOneWidget);
      expect(find.text('Delete anyway'), findsOneWidget);
      expect(find.text('Keep the page'), findsOneWidget);
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep mine'), findsNothing);
      expect(find.text('Retry sync'), findsNothing);
    });

    testWidgets('keeps its warning and choices beside other attention',
        (tester) async {
      final session = _ConflictSession();
      final queue = await open(tester, otherRejected: 1, session: session);

      expect(find.textContaining(warning), findsOneWidget);
      expect(find.text('Delete anyway'), findsOneWidget);
      expect(find.text('Keep the page'), findsOneWidget);
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep mine'), findsOneWidget);

      await tester.tap(find.text('Keep mine'));
      await tester.pumpAndSettle();
      expect(queue.retryRejectedCount, 1);
      expect(queue.deletedAnyway, isEmpty);
    });
  });

  testWidgets('keep mine remains an explicit rejected retry', (tester) async {
    final queue = _AttentionOpQueue(1);
    final session = _ConflictSession();
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.text('Use cloud'), findsOneWidget);
    expect(find.text('Keep mine'), findsOneWidget);

    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();

    expect(queue.retryRejectedCount, 1);
    expect(queue.flushNowCount, 1);
    expect(session.useCloudCount, 0);
  });

  testWidgets('work refused for lost edit access says so and offers Retry',
      (tester) async {
    const key = EntitySyncKey.element('page-1', 'element-1');
    final container = _createContainer(
      opQueueState: StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'client-a',
        durableLoaded: true,
        pausedByEntityKey: {
          key: const QueuedEntityIntent(
            entityKey: key,
            pending: PendingOp(
              op: ElementPatchOp(
                opId: 'refused',
                elementPublicId: 'element-1',
                pagePublicId: 'page-1',
                payload: {'value': 'mine'},
                expectedElementRevision: 1,
              ),
              clientId: 'client-a',
            ),
          ),
        },
        lastError: editAccessRemovedMessage,
      ),
    );
    addTearDown(container.dispose);
    // As the queue's error reaches the save state when the batch is paused.
    container
        .read(strategySaveStateProvider.notifier)
        .setCloudSyncError(editAccessRemovedMessage);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    expect(container.read(cloudSyncStatusProvider), CloudSyncStatus.attention);
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.textContaining(editAccessRemovedMessage), findsOneWidget);
    expect(find.textContaining('Another edit reached'), findsNothing);
    expect(find.text('Retry sync'), findsOneWidget);
    expect(find.text('Use cloud'), findsNothing);
  });

  testWidgets('oversized saved work shows its durable attention reason',
      (tester) async {
    final queue = _AttentionOpQueue(1);
    final session = _ConflictSession();
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);
    container
        .read(strategySaveStateProvider.notifier)
        .setCloudSyncError(cloudOperationTooLargeMessage);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('too large for cloud sync'),
      findsOneWidget,
    );
    expect(find.textContaining('Another edit reached'), findsNothing);
    expect(find.text('Use cloud'), findsOneWidget);
    expect(find.text('Keep mine'), findsOneWidget);
  });

  for (final (name, reason, expected) in [
    (
      'another page',
      lineupPageMismatchMessage,
      'clashes with one on another page',
    ),
    (
      'its old cloud format',
      retiredLineupOpMessage,
      'saved by an older version of Icarus',
    ),
  ]) {
    testWidgets('a lineup refused for $name says why, not "another edit"',
        (tester) async {
      final queue = _AttentionOpQueue(1);
      final container = _createConflictContainer(
        queue: queue,
        session: _ConflictSession(),
      );
      addTearDown(container.dispose);
      container
          .read(strategySaveStateProvider.notifier)
          .setCloudSyncError(reason);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
              body: CloudSyncButton(style: kEditorToolbarButtonStyle),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();

      expect(find.textContaining(expected), findsOneWidget);
      expect(find.textContaining('Another edit reached'), findsNothing);
      expect(find.textContaining('Choose which version'), findsNothing);
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep mine'), findsOneWidget);
    });
  }

  testWidgets(
      'a lineup group the server refused as overlapping another says why, '
      'not that a teammate changed it', (tester) async {
    tester.view.physicalSize = const Size(1280, 1024);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queue = _AttentionOpQueue(1);
    final container = _createConflictContainer(
      queue: queue,
      session: _ConflictSession(),
      // Even with lineup changes to list, the specific reason comes first.
      lineupConflicts: const [
        LineupGroupConflict(
          key: EntitySyncKey.lineup('page-1', 'link-a'),
          yours: [
            const LineupChange(
              name: 'Heaven',
              kinds: [LineupChangeKind.added],
            )
          ],
          cloud: [],
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(strategySaveStateProvider.notifier)
        .setCloudSyncError(lineupOverlapMessage);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('shares a spot with lineups saved separately'),
      findsOneWidget,
    );
    expect(
        find.textContaining('Keep mine replaces their changes'), findsNothing);
    expect(
        find.textContaining('A teammate changed these lineups'), findsNothing);
    expect(find.textContaining('Another edit reached'), findsNothing);
    expect(find.text('Your changes'), findsNothing);
    expect(find.text('Keep both'), findsNothing);
    expect(find.text('Use cloud'), findsOneWidget);
  });

  for (final (name, error, keepMine) in [
    ('alone', lineupOverlapMessage, true),
    (
      'beside other work',
      '$lineupOverlapMessage. $otherWorkNeedsAttentionNote',
      true,
    ),
  ]) {
    testWidgets(
        'an overlap refusal $name still offers Keep mine, saying when it '
        'helps', (tester) async {
      final queue = _AttentionOpQueue(keepMine ? 2 : 1);
      final container = _createConflictContainer(
        queue: queue,
        session: _ConflictSession(),
      );
      addTearDown(container.dispose);
      container.read(strategySaveStateProvider.notifier).setCloudSyncError(
            error,
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
              body: CloudSyncButton(style: kEditorToolbarButtonStyle),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('shares a spot with lineups saved separately'),
        findsOneWidget,
      );
      expect(
        find.textContaining('refused while the spot is still shared'),
        findsOneWidget,
      );
      expect(find.text('Use cloud'), findsOneWidget);
      expect(find.text('Keep mine'), keepMine ? findsOneWidget : findsNothing);
      expect(find.text('Retry sync'), findsNothing);
      expect(find.text('Keep both'), findsNothing);
    });
  }

  testWidgets(
      'a lineup refusal among several changes says the choice covers all '
      'of them', (tester) async {
    final queue = _AttentionOpQueue(2);
    final container = _createConflictContainer(
      queue: queue,
      session: _ConflictSession(),
    );
    addTearDown(container.dispose);
    container
        .read(strategySaveStateProvider.notifier)
        .setCloudSyncError(lineupPageMismatchMessage);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.textContaining('another page'), findsOneWidget);
    expect(
      find.textContaining('applies to all 2 changes that need attention'),
      findsOneWidget,
    );
  });

  testWidgets('a lineup refusal beside other refused work mentions both',
      (tester) async {
    final queue = _AttentionOpQueue(2);
    final container = _createConflictContainer(
      queue: queue,
      session: _ConflictSession(),
    );
    addTearDown(container.dispose);
    container.read(strategySaveStateProvider.notifier).setCloudSyncError(
          '$lineupPageMismatchMessage. $otherWorkNeedsAttentionNote',
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();

    expect(find.textContaining('another page'), findsOneWidget);
    expect(
      find.textContaining('Other changes here were not saved either'),
      findsOneWidget,
    );
    expect(find.textContaining('Another edit reached'), findsNothing);
    expect(
      find.textContaining('applies to all 2 changes that need attention'),
      findsOneWidget,
    );
  });

  group('refusal toast', () {
    Finder toast(String text) => find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == text,
          skipOffstage: false,
        );

    Future<ProviderContainer> pumpButton(WidgetTester tester) async {
      final container = _createConflictContainer(
        queue: _AttentionOpQueue(1),
        session: _ConflictSession(),
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: ShadApp(
              home: Scaffold(
                body: CloudSyncButton(style: kEditorToolbarButtonStyle),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return container;
    }

    Future<void> drainToasts(WidgetTester tester) async {
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }

    testWidgets('a lineup refusal toasts its own reason', (tester) async {
      final container = await pumpButton(tester);

      container.read(strategyConflictProvider.notifier).push(
            const ConflictResolution(
              type: ConflictResolutionType.rebase,
              opId: 'refused-link',
              message: lineupPageMismatchMessage,
            ),
          );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        toast(friendlyCloudSyncError(_english, lineupPageMismatchMessage)),
        findsOneWidget,
      );
      expect(
        find.textContaining('Another edit reached', skipOffstage: false),
        findsNothing,
      );
      await drainToasts(tester);
    });

    testWidgets('an edit that lost a race still toasts as a conflict',
        (tester) async {
      final container = await pumpButton(tester);

      container.read(strategyConflictProvider.notifier).push(
            const ConflictResolution(
              type: ConflictResolutionType.rebase,
              opId: 'stale-edit',
              message: 'revision_mismatch',
            ),
          );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('Another edit reached', skipOffstage: false),
        findsOneWidget,
      );
      await drainToasts(tester);
    });
  });

  testWidgets('failed cloud load keeps attention and explains the failure',
      (tester) async {
    final queue = _AttentionOpQueue(1);
    final session = _ConflictSession(result: false);
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use cloud'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Could not load the cloud version. Your saved version was not changed.',
      ),
      findsOneWidget,
    );
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      hasLength(1),
    );
  });

  testWidgets('thrown cloud load keeps attention and explains the failure',
      (tester) async {
    final queue = _AttentionOpQueue(1);
    final session = _ConflictSession(failure: StateError('refresh failed'));
    final container = _createConflictContainer(
      queue: queue,
      session: session,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home:
              Scaffold(body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use cloud'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Could not load the cloud version. Your saved version was not changed.',
      ),
      findsOneWidget,
    );
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      hasLength(1),
    );
  });

  test('an image still uploading keeps the unsaved mark', () {
    final container = _createContainer(
      saveState: const StrategySaveState(
        isDirty: true,
        isSaving: false,
        hasPendingCloudSync: false,
        cloudSyncError: null,
        hasPendingMediaSync: true,
        mediaSyncErrorCount: 0,
        lastPersistedAt: null,
      ),
    );
    addTearDown(container.dispose);

    container.read(strategySaveStateProvider.notifier).clearStaleCloudMark();

    expect(container.read(strategySaveStateProvider).isDirty, isTrue);
  });

  group('unsaved work on a page a teammate deleted', () {
    Future<_DeletedPageSession> pumpButton(
      WidgetTester tester, {
      required bool leaves,
      bool deletedBeforeMount = false,
      RestoreResult restore = const PageBack(),
      List<String>? offered,
      bool pageBackMeanwhile = false,
    }) async {
      final session = _DeletedPageSession(
        leaves: leaves,
        restore: restore,
        pageBackMeanwhile: pageBackMeanwhile,
      );
      final container = ProviderContainer(overrides: [
        strategyProvider.overrideWith(_CloudStrategyProvider.new),
        strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
        strategyPageSessionProvider.overrideWith(() => session),
        cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
        convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
        if (offered != null) ...[
          storeOwnedOpenProvider.overrideWithValue(true),
          storePageStructureProvider
              .overrideWith((ref) => _OfferedPages(ref, offered)),
        ],
      ]);
      addTearDown(container.dispose);
      if (deletedBeforeMount) {
        container.read(strategyPageSessionProvider);
        session.teammateDeletes();
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: ShadApp(
              home: Scaffold(
                  body: CloudSyncButton(style: kEditorToolbarButtonStyle)),
            ),
          ),
        ),
      );
      await tester.pump();
      if (!deletedBeforeMount) session.teammateDeletes();
      await tester.pumpAndSettle();
      return session;
    }

    testWidgets('says so until the user has read it', (tester) async {
      final session = await pumpButton(tester, leaves: true);

      expect(find.text('This page was deleted'), findsOneWidget);
      expect(
        find.textContaining('“A exec” was deleted while you were editing it'),
        findsOneWidget,
      );
      // Only reading it closes it.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('This page was deleted'), findsOneWidget);

      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(session.leaveCount, 1);
      expect(session.restoreCount, 0);
      expect(find.text('This page was deleted'), findsNothing);
    });

    testWidgets('restoring the page keeps the work and closes the notice',
        (tester) async {
      final session = await pumpButton(tester, leaves: true);
      expect(find.text('Restore page'), findsOneWidget);

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(session.restoreCount, 1);
      expect(session.leaveCount, 0);
      expect(find.text('This page was deleted'), findsNothing);
    });

    testWidgets(
        'a page that can no longer be restored says so and leaves discard',
        (tester) async {
      final session = await pumpButton(
        tester,
        leaves: true,
        restore: const RestoreGone(),
      );

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
            '“A exec” can no longer be restored, so your latest changes'),
        findsOneWidget,
      );
      expect(find.text('Restore page'), findsNothing);
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(session.leaveCount, 1);
      expect(find.text('This page was deleted'), findsNothing);
    });

    testWidgets(
        'in the store\'s editor, a restore saved in the store closes the '
        'notice and says the changes wait in the sync button', (tester) async {
      final session = await pumpButton(
        tester,
        leaves: true,
        restore: const RestoreQueued(),
        offered: ['page-1'],
      );

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(session.restoreCount, 1);
      expect(find.text('This page was deleted'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data ==
                  'The page is being restored. Your changes on it are waiting '
                      'in the sync button.',
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'in the store\'s editor, a page the store no longer offers for '
        'restore offers only the discard', (tester) async {
      final session = await pumpButton(tester, leaves: true, offered: []);

      expect(find.text('Restore page'), findsNothing);
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(session.restoreCount, 0);
      expect(session.leaveCount, 1);
    });

    testWidgets(
        'a page back on the list while Discard changes is under way closes '
        'the notice without an error', (tester) async {
      final session = await pumpButton(
        tester,
        leaves: false,
        pageBackMeanwhile: true,
      );

      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();

      expect(session.leaveCount, 1);
      expect(find.text('This page was deleted'), findsNothing);
      expect(find.textContaining('Could not'), findsNothing);
    });

    testWidgets(
        'a page back on the list while Restore page is under way closes the '
        'notice without an error, though the restore says it failed',
        (tester) async {
      final session = await pumpButton(
        tester,
        leaves: false,
        restore: const RestoreFailed(),
        pageBackMeanwhile: true,
      );

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(session.restoreCount, 1);
      expect(find.text('This page was deleted'), findsNothing);
      expect(find.textContaining('Could not'), findsNothing);
    });

    testWidgets('a restore that fails says so and keeps both choices',
        (tester) async {
      final session = await pumpButton(
        tester,
        leaves: true,
        restore: const RestoreFailed(),
      );

      await tester.tap(find.text('Restore page'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Could not confirm the page was restored'),
        findsOneWidget,
      );
      expect(find.text('This page was deleted'), findsOneWidget);
      expect(find.text('Restore page'), findsOneWidget);
      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();
      expect(session.leaveCount, 1);
      expect(find.text('This page was deleted'), findsNothing);
    });

    testWidgets('shows when the button mounts after the page was deleted',
        (tester) async {
      await pumpButton(tester, leaves: true, deletedBeforeMount: true);

      expect(find.text('This page was deleted'), findsOneWidget);
    });

    testWidgets('stays while changes are still being sent', (tester) async {
      final session = await pumpButton(tester, leaves: false);

      await tester.tap(find.text('Discard changes'));
      await tester.pumpAndSettle();

      expect(session.leaveCount, 1);
      expect(
        find.textContaining('Could not leave this page yet'),
        findsOneWidget,
      );
      expect(find.text('This page was deleted'), findsOneWidget);
    });
  });

  testWidgets(
      'when sending has stopped, the chip needs attention and its popover '
      'says the changes are saved on this computer and that reopening Icarus '
      'sends them', (tester) async {
    final container = ProviderContainer(overrides: [
      strategyProvider.overrideWith(_CloudStrategyProvider.new),
      strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      storeSyncFaceProvider.overrideWithValue(const SendingStopped()),
      storeConflictRowsProvider.overrideWith((ref) => const []),
      convexConnectionSnapshotProvider.overrideWithValue(true),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ShadApp(
          home: Scaffold(
            body: CloudSyncButton(style: kEditorToolbarButtonStyle),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(_syncButton('attention'));
    await tester.pumpAndSettle();
    expect(find.text('Sync stopped'), findsOneWidget);
    expect(
      find.text("Your changes are still saved on this computer, but they "
          "aren't reaching the cloud. Close and reopen Icarus to send them."),
      findsOneWidget,
    );
  });

  group('a held change the store owns', () {
    ConflictRow held({bool onScreen = true, int shown = 1}) => (
          opId: 'held-move',
          pageId: 'page-1',
          onScreen: onScreen,
          kind: HeldKind.conflict,
          coveredByMine: false,
          shown: Version(shown),
        );

    Future<(StateController<List<ConflictRow>>, List<List<ConflictRow>>)>
        pumpHeld(WidgetTester tester) async {
      final rows = StateProvider<List<ConflictRow>>((ref) => [held()]);
      final kept = <List<ConflictRow>>[];
      final container = ProviderContainer(overrides: [
        strategyProvider.overrideWith(_CloudStrategyProvider.new),
        strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
        strategyPageSessionProvider
            .overrideWith(() => _DeletedPageSession(leaves: true)),
        cloudMediaUploadQueueProvider.overrideWith(_EmptyMediaQueue.new),
        convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
        storeSyncFaceProvider.overrideWithValue(
          HeldForYou(const {HeldFor.conflict: 1}),
        ),
        storeConflictRowsProvider.overrideWith((ref) => ref.watch(rows)),
        storeHeldGoneProvider.overrideWith((ref) => Stream.value(<String>{})),
        convexConnectionSnapshotProvider.overrideWithValue(true),
        storeKeepProvider.overrideWithValue((pressed) async {
          kept.add(pressed);
          return const Kept();
        }),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ShadApp(
            home: Scaffold(
              body: CloudSyncButton(style: kEditorToolbarButtonStyle),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(_syncButton('attention'));
      await tester.pumpAndSettle();
      return (container.read(rows.notifier), kept);
    }

    testWidgets(
        'a held change on screen offers Put mine back, and the press hands '
        'that change to the keep', (tester) async {
      final (_, kept) = await pumpHeld(tester);
      expect(find.text('Put mine back'), findsOneWidget);
      await tester.tap(find.text('Put mine back'));
      await tester.pumpAndSettle();
      expect(kept.single.single.opId, 'held-move');
    });

    testWidgets(
        'a page switch while the popover is open closes it, and nothing is '
        'kept', (tester) async {
      final (rows, kept) = await pumpHeld(tester);
      expect(find.text('Discard mine'), findsOneWidget);
      rows.state = [held(onScreen: false)];
      await tester.pumpAndSettle();
      expect(find.text('Discard mine'), findsNothing);
      expect(find.text('Put mine back'), findsNothing);
      expect(kept, isEmpty);
    });

    testWidgets(
        'a press after the rows changed under the open popover keeps nothing',
        (tester) async {
      final (rows, kept) = await pumpHeld(tester);
      final button = find.text('Put mine back');
      expect(button, findsOneWidget);
      rows.state = [held(shown: 2)];
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(kept, isEmpty);
    });
  });
}

class _FixedSessionAuth extends AuthProvider {
  _FixedSessionAuth(this.status);

  final ConvexAuthStatus status;

  @override
  AppAuthState build() => AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: status == ConvexAuthStatus.ready,
        convexAuthStatus: status,
        user: null,
      );
}

class _ReadyAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: null,
      );
}

/// A few minutes ago, but never yesterday: the tooltip names a copy from
/// another day by its date, and a run just after midnight would cross it.
DateTime _recentCopyTime() {
  final now = DateTime.now();
  final fiveMinutesAgo = now.subtract(const Duration(minutes: 5));
  final midnight = DateTime(now.year, now.month, now.day);
  return fiveMinutesAgo.isBefore(midnight) ? midnight : fiveMinutesAgo;
}
