import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:math' show max;
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:icarus/strategy/cloud_page_rows.dart' show restackedIds;
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/lineup_group_order.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/strategy/autosave_before_exit.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/l10n/page_names.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auto_save_notifier.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/services/strategy_folders.dart';
import 'package:uuid/uuid.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/services/analytics_service.dart';
import 'package:icarus/services/cloud_library_action.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/strategy/strategy_part_marks.dart';
import 'package:icarus/strategy/store_page_commit.dart'
    show
        ChangedMeanwhileFace,
        CopyNotCheckedFace,
        CopyNotLoadedFace,
        EveryPageBlockedFace,
        EveryPageMissedFace,
        EveryPagePartlyHeldFace,
        ItemGoneFace,
        LeftBeforeSavedFace,
        OtherAccountFace,
        OtherPagesChangedMeanwhileFace,
        OtherPagesInDoubtFace,
        OtherPagesNotSavedFace,
        PageGoneFace,
        StrategyGoneFace,
        StrategyReplacedFace,
        faceOfRefusal,
        NotSavedHereFace,
        PageChangeInDoubtFace,
        PageChangeNotSavedFace,
        PageChangePageGoneFace,
        PageBlock,
        StoreCommitFace,
        StrategyNameInDoubtFace,
        UndoneFace,
        UndoneWhat,
        UndoneWhy,
        faceOfHeld,
        pageChangeFaceOf,
        storeOpOf,
        undoneWhyOf;
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus_library/icarus_library.dart' as store
    show LiveElement, LiveLineupGroup, PageContent;
import 'package:icarus/services/image_file_name.dart';

export 'package:icarus/strategy/strategy_models.dart'
    show StrategyData, StrategyState;

final strategyProvider =
    NotifierProvider<StrategyProvider, StrategyState>(StrategyProvider.new);

enum PageCopyResult {
  copied,

  /// The page already has the item, or a copy of it.
  alreadyThere,

  /// This device could not store the copy to send, so nothing was copied.
  notSaved,

  /// There was nothing to copy, or no page to copy it to.
  unavailable,

  toldOnScreen,
}

/// What a new cloud page may lack, and whether it has reached the cloud
/// yet (see StrategyProvider.addPage): edits to the page it copies that
/// the server refused, which its copy never had. [notSaved]: the copy this
/// computer made could not be stored, so no page was added.
typedef NewPageGaps = ({
  bool unsavedEdits,
  bool waitingForCloud,
  bool notSaved,
});


class StrategyProvider extends Notifier<StrategyState> {
  /// Runs one attempt to open a strategy. Every wait in [steps] goes through
  /// the attempt it is given (see [OpenAttempt]), so an open the reader left,
  /// or replaced by opening another strategy, stops at that wait and changes
  /// nothing after it. Giving way is not a failure, so nothing is thrown:
  /// the answer is whether the strategy opened. [GaveWay] means something
  /// else is open now (or nothing), and a caller that goes on to act on
  /// "its" strategy must look first.
  Future<OpenChange> _open(
    String strategyId,
    StrategySource source,
    Future<bool> Function(OpenAttempt opening) steps,
  ) async {
    final opens = ref.read(strategyOpeningProvider.notifier);
    final attempt = opens.begin(strategyId, source: source);
    try {
      return await steps(OpenAttempt(() => opens.isLatest(attempt)))
          ? Changed(_seen)
          : const GaveWay();
    } on OpenGaveWay {
      // The newer open, or the close, owns the outcome.
      return const GaveWay();
    } on Object {
      if (!opens.isLatest(attempt)) return const GaveWay();
      rethrow;
    } finally {
      opens.settle(attempt);
    }
  }

  OpenSeen get _seen => OpenSeen(
        state.strategyId,
        ref.read(openCountProvider),
        source: state.source,
      );

  OpenSeen askedByTheUserNow() => _seen;

  @useResult
  OpenSeen? claimForAnEditor(OpenSeen asked) {
    if (!asked.isNow(_seen)) return null;
    ref.read(strategyOpeningProvider.notifier).endAll();
    return _seen;
  }

  bool get isOpening => ref.read(strategyOpeningProvider) != null;

  @useResult
  CloseChange closeAfterFailedOpen({required OpenSeen asked}) {
    final now = _seen;
    if (now.opens != asked.opens + 1) return const GaveWay();
    return closeStrategy(asked: now);
  }

  @override
  StrategyState build() {
    ref.onDispose(cancelPendingSave);
    _registerPersistenceTrackingListeners();
    ref.listen(
      remoteEditorSnapshotProvider.select(
        (snapshot) => switch (snapshot.valueOrNull?.header) {
          final header? => (header.publicId, header.name),
          null => null,
        },
      ),
      (_, drawn) {
        if (drawn case (final strategyId, final name)
            when strategyId == state.strategyId &&
                name != state.strategyName &&
                _storeOwnsPages) {
          state = state.copyWith(strategyName: name);
        }
      },
    );
    ref.listen<AppAuthState>(authProvider, (previous, next) {
      final strategyId = state.strategyId;
      if (state.source != StrategySource.cloud || strategyId == null) {
        return;
      }
      final becameReady =
          !(previous?.isConvexUserReady ?? false) && next.isConvexUserReady;
      if (!becameReady) {
        return;
      }
      unawaited(
        ref.read(cloudMediaUploadQueueProvider.notifier).retryNow(
              ignoreBackoff: true,
            ),
      );
    });

    return const StrategyState(
      strategyId: null,
      strategyName: null,
      source: null,
      storageDirectory: null,
      isOpen: false,
    );
  }

  Timer? _saveTimer;

  Future<void>? _activeSave;
  String? _pendingSaveId;
  bool _cloudMutationSyncScheduled = false;
  bool _cloudStrategyMutationSyncScheduled = false;
  int _persistenceTrackingSuspensionCount = 0;

  void _registerPersistenceTrackingListeners() {
    _listenForPageBackedState(agentProvider, idsOf: _idsOf);
    _listenForPageBackedState(abilityProvider, idsOf: _idsOf);
    _listenForPageBackedState(
      drawingProvider.select((drawing) => drawing.elements),
      idsOf: (drawings) => [for (final drawing in drawings) drawing.id],
    );
    _listenForPageBackedState(textProvider, idsOf: _idsOf);
    _listenForPageBackedState(
      placedImageProvider.select((images) => images.images),
      idsOf: _idsOf,
    );
    _listenForPageBackedState(utilityProvider, idsOf: _idsOf);
    _listenForPageBackedState(
      lineUpProvider.select(
        (lineups) => (lineups.origins, lineups.landings, lineups.links),
      ),
    );
    _listenForPageBackedState(strategySettingsProvider);
    _listenForPageBackedState(mapProvider.select((map) => map.isAttack));

    _listenForStrategyBackedState(
      mapProvider.select((map) => map.currentMap),
      StrategyPart.map,
    );
    _listenForStrategyBackedState(strategyThemeProvider, StrategyPart.theme);
  }

  static List<String> _idsOf(List<PlacedWidget> items) =>
      [for (final item in items) item.id];

  void _listenForPageBackedState<T>(
    ProviderListenable<T> provider, {
    List<String> Function(T items)? idsOf,
  }) {
    ref.listen<T>(provider, (before, after) {
      if (!_shouldTrackPersistedEditorMutation()) {
        return;
      }
      final pageId = ref.read(strategyPageSessionProvider).activePageId;
      if (idsOf != null && before != null && pageId != null) {
        ref.read(activePageLiveSyncProvider.notifier).restacked(
              pageId,
              restackedIds(idsOf(before), idsOf(after)),
            );
      }
      setUnsaved();
    });
  }

  void _listenForStrategyBackedState<T>(
    ProviderListenable<T> provider,
    StrategyPart part,
  ) {
    ref.listen<T>(provider, (_, __) {
      if (!_shouldTrackPersistedEditorMutation()) {
        return;
      }
      if (_storeOwnsPages) ref.read(storeOwnedProvider.notifier).picked(part);
      _markStrategyBackedStateUnsaved();
    });
  }

  bool _shouldTrackPersistedEditorMutation() {
    if (_persistenceTrackingSuspensionCount > 0) {
      return false;
    }
    if (!state.isOpen || state.strategyId == null || state.source == null) {
      return false;
    }
    return !ref.read(strategyPageSessionProvider).isApplyingPage &&
        _currentStrategyCanEditPages();
  }

  T withoutMarkingUnsaved<T>(T Function() callback) =>
      _withoutPersistenceTracking(callback);

  T _withoutPersistenceTracking<T>(T Function() callback) {
    _persistenceTrackingSuspensionCount += 1;
    try {
      return callback();
    } finally {
      _persistenceTrackingSuspensionCount -= 1;
    }
  }

  //Used For Images
  void setFromState(StrategyState newState) {
    final hasIdentity =
        newState.strategyId != null || newState.strategyName != null;
    state = newState.isOpen || !hasIdentity
        ? newState
        : newState.copyWith(isOpen: true);
    final activePageId = newState.activePageId;
    if (activePageId != null) {
      final session = ref.read(strategyPageSessionProvider);
      ref.read(strategyPageSessionProvider.notifier).setStateForTest(
            session.copyWith(
              activePageId: activePageId,
              availablePageIds: session.availablePageIds.contains(activePageId)
                  ? session.availablePageIds
                  : [...session.availablePageIds, activePageId],
            ),
          );
    }
    final strategyId = state.strategyId;
    final shownPageId = ref.read(strategyPageSessionProvider).activePageId ??
        switch (strategyId) {
          final id? when LocalLibrary.isOpen =>
            const LocalLibrary().storedStrategy(id)?.pages.firstOrNull?.id,
          _ => null,
        };
    if (state.isOpen && strategyId != null && shownPageId != null) {
      ref.read(canvasShowsProvider.notifier).shown(strategyId, shownPageId);
    }
  }

  @Deprecated('Use strategyPageSessionProvider instead.')
  set activePageID(String pageId) {
    state = state.copyWith(activePageId: pageId);
    final session = ref.read(strategyPageSessionProvider);
    ref.read(strategyPageSessionProvider.notifier).setStateForTest(
          session.copyWith(
            activePageId: pageId,
            availablePageIds: session.availablePageIds.contains(pageId)
                ? session.availablePageIds
                : [...session.availablePageIds, pageId],
          ),
        );
  }

  void cancelPendingSave() {
    _saveTimer?.cancel();
    _saveTimer = null;
  }

  void refreshAutosaveScheduling() {
    cancelPendingSave();
    if (!state.isOpen || !ref.read(strategySaveStateProvider).isDirty) {
      return;
    }
    if (_currentStrategyIsCloud()) {
      return;
    }
    if (!ref.read(appPreferencesProvider).autosaveEnabled) {
      return;
    }

    _saveTimer = Timer(Settings.autoSaveOffset, () async {
      final strategyId = state.strategyId;
      if (strategyId == null) {
        return;
      }
      await _performSave(strategyId);
    });
  }

  Future<AutosaveBeforeExit> flushPendingAutosaveBeforeExit() async {
    final strategyId = state.strategyId;
    if (strategyId == null || state.strategyName == null) {
      return const NothingLeftUnsaved();
    }

    final hasTextDrafts = ref.read(textDraftProvider).isNotEmpty;
    final saveState = ref.read(strategySaveStateProvider);
    if (!saveState.isDirty && !hasTextDrafts) {
      return const NothingLeftUnsaved();
    }

    if (!_currentStrategyIsCloud() &&
        !ref.read(appPreferencesProvider).autosaveEnabled) {
      return const NotAutosaved(NotAutosavedBecause.autosaveIsOff);
    }

    final edits = ref.read(strategySaveStateProvider.notifier);
    final marks = edits.dirtyMarks;
    await forceSaveNow(strategyId);
    if (!ref.read(strategySaveStateProvider).isDirty) {
      return const NothingLeftUnsaved();
    }
    return edits.dirtyMarks != marks
        ? const EditedDuringTheAutosave()
        : const NotAutosaved(NotAutosavedBecause.stillUnsaved);
  }

  bool _currentStrategyIsCloud() {
    return state.source == StrategySource.cloud;
  }

  bool _currentStrategyCanEditPages() =>
      ref.container.read(currentStrategyCapabilitiesProvider).canEditPages;

  EditGate _editGate(bool Function(StrategyCapabilities) allows) =>
      editGateOf(ref.container, allows: allows);

  /// Fails loudly instead of reading or writing the on-device library where
  /// the platform policy keeps it hidden. Its records stay untouched until
  /// local access returns.
  void _requireLocalLibrary(String action) {
    if (ref.read(platformPolicyProvider).allowsLocalLibrary) return;
    throw StateError(
      'Cannot $action a local strategy: the local library is not available '
      'on this platform.',
    );
  }

  /// A change to the cloud library asked for while the library shows this
  /// computer's copy: refused at once, with the reason on screen.
  bool _refuseCloudChangeOffline() => refuseCloudChangeWhileOffline(
        ref.read(l10nProvider),
        ref.read(cloudLibraryShowsCopyProvider),
      );

  bool _selectedWorkspaceIsCloud() {
    return ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud;
  }

  StrategySource _resolveLibraryMutationSource() {
    final currentSource = state.source;
    if (currentSource != null) {
      return currentSource;
    }
    return _selectedWorkspaceIsCloud()
        ? StrategySource.cloud
        : StrategySource.local;
  }

  Future<bool> _reportCloudUnauthenticated({
    required String source,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    if (!isConvexUnauthenticatedError(error)) {
      return false;
    }

    await ref.read(authProvider.notifier).reportConvexUnauthenticated(
          source: source,
          error: error,
          stackTrace: stackTrace,
        );
    return true;
  }

  /// Opens the cloud strategy [strategyID] in the editor, on [pageId] when
  /// it has that page. [GaveWay] when what is open is not what [asked] saw,
  /// or when it gave way to a newer open or a close before it finished (see
  /// [_open]); throws when it could not be read.
  @useResult
  Future<OpenChange> openCloud(
    String strategyID, {
    String? pageId,
    required OpenSeen asked,
    void Function()? whenShown,
  }) async {
    if (!asked.isNow(_seen)) return const GaveWay();
    // A cloud copy still being built by a move from this device is the
    // mover's: an edit made in it would be lost if the move fails.
    if (ref.read(movingToCloudProvider).contains(strategyID)) {
      throw StateError('This strategy is moving to the cloud.');
    }
    cancelPendingSave();
    ref.read(strategySaveStateProvider.notifier).reset();
    ref.read(storeOwnedProvider.notifier).release();

    return _open(strategyID, StrategySource.cloud, (opening) async {
      await opening.wait(
        ref
            .read(remoteEditorSnapshotProvider.notifier)
            .openStrategy(strategyID, activePagePublicId: pageId),
      );
      final snapshotState = ref.read(remoteEditorSnapshotProvider);
      final snapshot = snapshotState.valueOrNull;
      // A read that failed keeps what it held before beside the error: the
      // strategy that was open until now. Going on with that would show it
      // again while its edits are sent to the one that could not be read.
      if (snapshot == null || snapshot.header.publicId != strategyID) {
        // Returning silently here used to leave the editor on an eternal
        // skeleton with no feedback. Throw so callers can surface the
        // failure and back out.
        throw StateError(
          'Cloud strategy snapshot unavailable for $strategyID'
          '${snapshotState.hasError ? ': ${snapshotState.error}' : ''}',
        );
      }
      if (ref.read(storeOwnedProvider)?.strategyId == strategyID &&
          snapshotState.hasError) {
        throw StateError(
          'The store did not show $strategyID: ${snapshotState.error}',
        );
      }

      final storageDirectory = kIsWeb
          ? null
          : (await opening.wait(setStorageDirectory(snapshot.header.publicId)))
              .path;
      final drawnNow = ref.read(remoteEditorSnapshotProvider).valueOrNull;
      _becomeOpen(state.copyWith(
        strategyId: snapshot.header.publicId,
        strategyName: drawnNow?.header.publicId == snapshot.header.publicId
            ? drawnNow!.header.name
            : snapshot.header.name,
        source: StrategySource.cloud,
        storageDirectory: storageDirectory,
        isOpen: true,
      ));
      whenShown?.call();

      await opening.wait(
        ref.read(strategyPageSessionProvider.notifier).initializeForStrategy(
              strategyId: snapshot.header.publicId,
              source: StrategySource.cloud,
              selectFirstPageIfNeeded: true,
              preferredPageId: pageId,
              attempt: opening,
            ),
      );
      // Each page the editor reads is checked for images to upload as it
      // arrives (see RemoteEditorSnapshotNotifier).
      unawaited(
        ref.read(cloudMediaUploadQueueProvider.notifier).setActiveStrategy(
              snapshot.header.publicId,
            ),
      );
      return true;
    });
  }

  Future<void> switchPage(String pageID) async {
    await ref.read(strategyPageSessionProvider.notifier).setActivePageAnimated(
          pageID,
          direction: PageTransitionDirection.forward,
        );
  }

  Future<void> notifyCloudMutation() async {
    _cloudMutationSyncScheduled = false;
    if (!_currentStrategyIsCloud() || !_currentStrategyCanEditPages()) {
      return;
    }

    ref.read(strategySaveStateProvider.notifier)
      ..markDirty()
      ..setPendingCloudSync(true)
      ..setCloudSyncError(null);
    await ref
        .read(strategyPageSessionProvider.notifier)
        .handOverForSyncStatus();
  }

  Future<void> notifyCloudStrategyMutation() async {
    _cloudStrategyMutationSyncScheduled = false;
    if (!_currentStrategyIsCloud() || !_currentStrategyCanEditPages()) {
      return;
    }

    ref.read(strategySaveStateProvider.notifier)
      ..markDirty()
      ..setPendingCloudSync(true)
      ..setCloudSyncError(null);

    await ref
        .read(strategyPageSessionProvider.notifier)
        .handOverForSyncStatus();
  }

  void _scheduleCloudMutationSync() {
    if (_cloudMutationSyncScheduled) {
      return;
    }
    _cloudMutationSyncScheduled = true;
    scheduleMicrotask(() async {
      if (!_cloudMutationSyncScheduled) {
        return;
      }
      await notifyCloudMutation();
    });
  }

  void consumeScheduledCloudPageSync() {
    _cloudMutationSyncScheduled = false;
  }

  void consumeScheduledCloudStrategySync() {
    _cloudStrategyMutationSyncScheduled = false;
  }

  void _scheduleCloudStrategySync() {
    if (_cloudStrategyMutationSyncScheduled) {
      return;
    }
    _cloudStrategyMutationSyncScheduled = true;
    scheduleMicrotask(() async {
      if (!_cloudStrategyMutationSyncScheduled) {
        return;
      }
      await notifyCloudStrategyMutation();
    });
  }

  void _markStrategyBackedStateUnsaved() {
    if (!state.isOpen || state.strategyId == null || state.source == null) {
      return;
    }
    if (ref.read(strategyPageSessionProvider).isApplyingPage) {
      return;
    }
    if (!_currentStrategyCanEditPages()) {
      return;
    }

    if (_currentStrategyIsCloud()) {
      ref.read(strategySaveStateProvider.notifier)
        ..markDirty()
        ..setPendingCloudSync(true)
        ..setCloudSyncError(null);
      _scheduleCloudStrategySync();
      return;
    }

    ref.read(strategySaveStateProvider.notifier).markDirty();
    refreshAutosaveScheduling();
  }

  void setUnsaved() {
    if (!state.isOpen || state.strategyId == null || state.source == null) {
      return;
    }
    if (ref.read(strategyPageSessionProvider).isApplyingPage) {
      return;
    }
    if (!_currentStrategyCanEditPages()) {
      return;
    }

    state = state.copyWith(isSaved: false);

    if (_currentStrategyIsCloud()) {
      ref.read(strategySaveStateProvider.notifier)
        ..markDirty()
        ..setPendingCloudSync(true)
        ..setCloudSyncError(null);
      _scheduleCloudMutationSync();
      return;
    }

    ref.read(strategySaveStateProvider.notifier).markDirty();
    refreshAutosaveScheduling();
  }

  /// The open local strategy's text box has changed, and the change is only
  /// a draft until the box loses focus. Marked unsaved so autosave covers it;
  /// a timer already running stays, or steady typing would keep pushing the
  /// save back. A cloud strategy shows drafts on its sync button instead, and
  /// sends them when the box loses focus.
  void noteTextDraftChanged() {
    if (!state.isOpen || state.strategyId == null || state.source == null) {
      return;
    }
    if (_currentStrategyIsCloud() ||
        ref.read(strategyPageSessionProvider).isApplyingPage ||
        !_currentStrategyCanEditPages()) {
      return;
    }

    state = state.copyWith(isSaved: false);
    ref.read(strategySaveStateProvider.notifier).markDirty();
    if (_saveTimer?.isActive ?? false) return;
    refreshAutosaveScheduling();
  }

  Future<void> forceSaveNow(String id) async {
    if (!_currentStrategyCanEditPages()) {
      return;
    }
    cancelPendingSave();
    if (_currentStrategyIsCloud()) {
      ref.read(strategySaveStateProvider.notifier)
        ..markDirty()
        ..setPendingCloudSync(true);
    }
    await _performSave(id);
  }

  // Calls made during an active save wait for one coalesced follow-up save.
  Future<void> _performSave(String id) {
    _pendingSaveId = id;
    return _activeSave ??= _drainPendingSaves();
  }

  Future<void> _drainPendingSaves() async {
    final saveState = ref.read(strategySaveStateProvider.notifier);
    saveState.markSaving(true);
    try {
      String? cloudSaved;
      var handedOver = false;
      var marksSaved = 0;
      while (_pendingSaveId != null) {
        final id = _pendingSaveId!;
        _pendingSaveId = null;
        ref.read(autoSaveProvider.notifier).ping();
        if (_currentStrategyIsCloud()) {
          // Marks the strategy unsaved before its first await, so the count
          // read next includes the save's own mark and no later edit's.
          final strategySync = notifyCloudStrategyMutation();
          marksSaved = saveState.dirtyMarks;
          await strategySync;
          final handover = await ref
              .read(strategyPageSessionProvider.notifier)
              .flushCurrentPage();
          handedOver = switch (handover) {
            HeldOnCanvas() || NothingShown() => false,
            SavedToLibrary() ||
            QueuedForServer() ||
            NothingToHandOver() =>
              true,
          };
          cloudSaved = id;
        } else {
          cloudSaved = null;
          await saveToHive(id);
        }
      }
      // The save marked the strategy unsaved before it knew whether anything
      // had changed. When nothing had, no op stands behind the mark and no
      // queue change will come to clear it, so the button would say
      // "Syncing…" with nothing on its way. The mark stays when the canvas
      // could not be handed over (its edits may be held nowhere else), when
      // anything was marked unsaved since the save looked, or when another
      // strategy is open now.
      if (cloudSaved != null &&
          handedOver &&
          saveState.dirtyMarks == marksSaved &&
          _currentStrategyIsCloud() &&
          state.strategyId == cloudSaved) {
        saveState.clearStaleCloudMark();
      }
    } finally {
      ref.read(strategySaveStateProvider.notifier).markSaving(false);
      _activeSave = null;
    }
  }

  Future<Directory> setStorageDirectory(String strategyID) async {
    final directory = await strategyFoldersRoot();

    final customDirectory =
        Directory(strategyFolderPath(directory.path, strategyID));

    if (!await customDirectory.exists()) {
      await customDirectory.create(recursive: true);
    }

    return customDirectory;
  }

  void _becomeOpen(StrategyState opened) {
    _withoutPersistenceTracking(() {
      ref.read(actionProvider.notifier).resetActionState();
    });
    state = opened;
  }

  @useResult
  CloseChange closeStrategy({required OpenSeen asked}) {
    if (!asked.isNow(_seen)) return const GaveWay();
    ref.read(strategyOpeningProvider.notifier).endAll();
    cancelPendingSave();
    ref.read(canvasShowsProvider.notifier).emptied();
    ref.read(strategyThemeProvider.notifier).fromStrategy();
    ref.read(strategySaveStateProvider.notifier).reset();
    ref.read(storeOwnedProvider.notifier).release();
    ref.read(strategyPageSessionProvider.notifier).reset();
    state = StrategyState(
      strategyId: null,
      strategyName: null,
      source: null,
      storageDirectory: state.storageDirectory,
      isOpen: false,
    );
    ref.read(remoteEditorSnapshotProvider.notifier).clear();
    unawaited(
      ref.read(cloudMediaUploadQueueProvider.notifier).setActiveStrategy(null),
    );
    return Changed(_seen);
  }

  Future<void> setActivePage(String pageID) async {
    await ref.read(strategyPageSessionProvider.notifier).setActivePage(pageID);
    state = state.copyWith(activePageId: pageID);
  }

  CanvasOf? _canvasOnScreen() => switch (state.strategyId) {
        final strategyId? => _canvasOf(
            strategyId,
            ref.read(strategyPageSessionProvider).activePageId,
          ),
        null => null,
      };

  bool ignoresClick(String pageId) {
    if (!isOpening) return false;
    ref
        .read(canvasShowsProvider.notifier)
        .clickIgnored(state.strategyId, pageId);
    return true;
  }

  Future<void> selectPage(String pageId) async {
    if (ignoresClick(pageId)) return;
    await setActivePageAnimated(pageId);
  }

  Future<void> backwardPage() async {
    if (ignoresClick('previous')) return;
    await ref
        .read(strategyPageSessionProvider.notifier)
        .switchRelativePage(PageSwitchDirection.previous);
  }

  Future<void> forwardPage() async {
    if (ignoresClick('next')) return;
    await ref
        .read(strategyPageSessionProvider.notifier)
        .switchRelativePage(PageSwitchDirection.next);
  }

  static List<StrategyPage> reindexPagesAfterStructuralChange(
    List<StrategyPage> orderedPages,
  ) {
    return [
      for (var i = 0; i < orderedPages.length; i++)
        orderedPages[i].copyWith(
          sortIndex: i,
          name: orderedPages[i].isAutoNamed == true
              ? 'Page ${i + 1}'
              : orderedPages[i].name,
        ),
    ];
  }

  Future<void> reorderPage(int oldIndex, int newIndex) async {
    if (_storeOwnsPages) return _reorderPageThroughStore(oldIndex, newIndex);
    if (!_currentStrategyCanEditPages()) return;
    if (oldIndex == newIndex) return;

    const library = LocalLibrary();
    final strategyId = state.strategyId;
    if (strategyId == null) return;
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.isEmpty) return;

    final ordered = [...strat.pages]..sortBySortIndex((item) => item.sortIndex);

    if (oldIndex < 0 ||
        oldIndex >= ordered.length ||
        newIndex < 0 ||
        newIndex > ordered.length) {
      return;
    }

    final moved = ordered.removeAt(oldIndex);
    final targetIndex = newIndex.clamp(0, ordered.length);
    ordered.insert(targetIndex, moved);

    final reindexed = reindexPagesAfterStructuralChange(ordered);

    final updated =
        strat.copyWith(pages: reindexed, lastEdited: DateTime.now());
    (await const LocalLibrary().changePages(updated)).orThrow();
  }

  Future<void> setActivePageAnimated(String pageID,
      {PageTransitionDirection? direction,
      Duration duration = kPageTransitionDuration}) async {
    await ref.read(strategyPageSessionProvider.notifier).setActivePageAnimated(
          pageID,
          direction: direction ?? PageTransitionDirection.forward,
          duration: duration,
        );
    state = state.copyWith(activePageId: pageID);
  }

  static StrategyData migrateToCurrentVersion(
    StrategyData strategy, {
    bool forceAbilityScale = false,
  }) {
    return StrategyMigrator.migrateToCurrentVersion(
      strategy,
      forceAbilityScale: forceAbilityScale,
    );
  }

  static StrategyData migrateAbilityVisionCones(
    StrategyData strategy, {
    bool force = false,
  }) {
    return StrategyMigrator.migrateAbilityVisionCones(
      strategy,
      force: force,
    );
  }

  static String sanitizeFileName(String input) {
    final sanitized = input.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    return sanitized.isEmpty ? 'untitled' : sanitized;
  }

  List<PageTransitionDirection> copyDirectionsForPlacedWidget(
    String widgetId,
  ) {
    if (widgetId.isEmpty) return const [];
    if (_currentStrategyIsCloud()) return _cloudCopyDirections(widgetId);
    final neighbours = _localNeighbours();
    if (neighbours == null) return const [];
    final root = pageCopyRoot(widgetId);
    return [
      if (neighbours.backward case final page?
          when !page.placedRoots.contains(root))
        PageTransitionDirection.backward,
      if (neighbours.forward case final page?
          when !page.placedRoots.contains(root))
        PageTransitionDirection.forward,
    ];
  }

  _LocalNeighbours? _cachedLocalNeighbours;

  /// The pages next to the one on screen in a local strategy. Every item on
  /// the page asks for its copy directions each time it builds, so this is
  /// worked out once per saved strategy and page on screen: a save puts a
  /// new strategy in the box.
  _LocalNeighbours? _localNeighbours() {
    final strategyId = state.strategyId;
    final library = ref.read(localLibraryViewProvider);
    if (strategyId == null || !library.isOpen) {
      return null;
    }
    final strat = library.strategyImage(strategyId);
    final pageId = ref.read(strategyPageSessionProvider).activePageId;
    if (strat == null || pageId == null) return null;
    final cached = _cachedLocalNeighbours;
    if (cached != null &&
        identical(cached.strategy, strat) &&
        cached.pageId == pageId) {
      return cached;
    }

    final pages = [...strat.pages]..sortBySortIndex((item) => item.sortIndex);
    final index = pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return null;
    return _cachedLocalNeighbours = _LocalNeighbours(
      strategy: strat,
      pageId: pageId,
      backward: index > 0 ? _PageCopyRoots(pages[index - 1]) : null,
      forward:
          index < pages.length - 1 ? _PageCopyRoots(pages[index + 1]) : null,
    );
  }

  Future<PageCopyResult> copyPlacedWidgetToAdjacentPage({
    required String widgetId,
    required PageTransitionDirection direction,
  }) async {
    if (widgetId.isEmpty) return PageCopyResult.unavailable;
    if (_currentStrategyIsCloud()) {
      return _copyPlacedWidgetToAdjacentCloudPage(
        widgetId: widgetId,
        direction: direction,
      );
    }
    if (!LocalLibrary.isOpen) {
      return PageCopyResult.unavailable;
    }

    final handover = await _syncCurrentPageToHive();
    if (handover is HeldOnCanvas) return PageCopyResult.notSaved;
    if (handover is NothingShown) return PageCopyResult.unavailable;

    final strategyId = state.strategyId;
    if (strategyId == null) return PageCopyResult.unavailable;
    const library = LocalLibrary();
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.length < 2) {
      return PageCopyResult.unavailable;
    }

    final orderedPages = [...strat.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    final currentPageId = ref.read(strategyPageSessionProvider).activePageId;
    final currentIndex = orderedPages.indexWhere(
      (page) => page.id == currentPageId,
    );
    if (currentIndex < 0) return PageCopyResult.unavailable;

    final targetIndex = switch (direction) {
      PageTransitionDirection.backward => currentIndex - 1,
      PageTransitionDirection.forward => currentIndex + 1,
    };
    if (targetIndex < 0 || targetIndex >= orderedPages.length) {
      return PageCopyResult.unavailable;
    }

    final sourcePage = orderedPages[currentIndex];
    final targetPage = orderedPages[targetIndex];
    if (_pageContainsPlacedWidget(targetPage, widgetId)) {
      return PageCopyResult.alreadyThere;
    }

    final updatedTarget = _copyPlacedWidgetBetweenPages(
      widgetId: widgetId,
      source: sourcePage,
      target: targetPage,
    );
    if (updatedTarget == null) return PageCopyResult.unavailable;

    final updatedPages = [
      for (final page in strat.pages)
        if (page.id == targetPage.id) updatedTarget else page,
    ];
    final updated = strat.copyWith(
      pages: updatedPages,
      lastEdited: DateTime.now(),
    );
    (await const LocalLibrary().changePages(updated)).orThrow();
    return PageCopyResult.copied;
  }

  /// Whether [page] has [widgetId] or a copy of the same item (see
  /// page_copy_id.dart).
  static bool _pageContainsPlacedWidget(
    StrategyPage page,
    String widgetId,
  ) {
    final root = pageCopyRoot(widgetId);
    bool same(PlacedWidget widget) => pageCopyRoot(widget.id) == root;
    return page.agentData.any(same) ||
        page.abilityData.any(same) ||
        page.textData.any(same) ||
        page.imageData.any(same) ||
        page.utilityData.any(same);
  }

  /// The pages before and after the one on screen in a cloud strategy. Only
  /// the page on screen is read, so whether a neighbour already has the item
  /// is checked when the copy is made.
  List<PageTransitionDirection> _cloudCopyDirections(String widgetId) {
    if (_storeOwnsPages) {
      return _currentStrategyCanEditPages() && _idsOnScreen().contains(widgetId)
          ? _storeCopyDirections()
          : const [];
    }
    return const [];
  }

  /// The page next to the one on screen, as the pages bar lists them. None
  /// when that page is not in the cloud yet (its add is still waiting).
  List<PageTransitionDirection> _storeCopyDirections() => [
        for (final direction in PageTransitionDirection.values)
          if (_adjacentDrawnPageId(direction) != null) direction,
      ];

  String? _adjacentDrawnPageId(PageTransitionDirection direction) {
    final pages = ref.read(drawnCloudPagesProvider)?.pages ?? const [];
    final currentIndex = pages.indexWhere(
      (page) =>
          page.publicId == ref.read(strategyPageSessionProvider).activePageId,
    );
    if (currentIndex < 0) return null;
    final targetIndex = switch (direction) {
      PageTransitionDirection.backward => currentIndex - 1,
      PageTransitionDirection.forward => currentIndex + 1,
    };
    if (targetIndex < 0 || targetIndex >= pages.length) return null;
    return pages[targetIndex].publicId;
  }

  static const copyCheckWait = Duration(seconds: 5);

  Future<PageCopyResult> _copyThroughStore(
    PageTransitionDirection direction, {
    required bool Function(store.PageContent page) holdsIt,
    required int Function(store.PageContent page) lastSortIndex,
    required ({bool holds, int last}) Function(RemotePageSnapshot page)
        onServer,
    required StrategyOp Function(String pageId, int sortIndex) op,
  }) async {
    if (!_currentStrategyCanEditPages()) return PageCopyResult.unavailable;
    final strategyId = state.strategyId;
    final pageId = _adjacentDrawnPageId(direction);
    if (strategyId == null) return PageCopyResult.unavailable;
    if (pageId == null) {
      ref.read(storeEditNoticeProvider)(const PageChangePageGoneFace());
      return PageCopyResult.toldOnScreen;
    }
    final check = await _checkOnServer(strategyId, pageId, onServer);
    if (state.strategyId != strategyId) {
      ref.read(storeEditNoticeProvider)(const PageChangeNotSavedFace());
      return PageCopyResult.toldOnScreen;
    }
    final change = await ref.read(storePageStructureProvider).copyOnto(
          pageId,
          check: check,
          holdsIt: holdsIt,
          lastSortIndex: lastSortIndex,
          op: (sortIndex) => storeOpOf(op(pageId, sortIndex)),
        );
    switch (change) {
      case PageChangeWritten():
        return PageCopyResult.copied;
      case PageChangeAlreadyStored():
        return PageCopyResult.alreadyThere;
      case PageChangeBlocked(:final pagePublicId, why: PageBlock.notLoaded):
        ref.read(storeEditNoticeProvider)(
          CopyNotLoadedFace(_shownPageName(pagePublicId)),
        );
        return PageCopyResult.toldOnScreen;
      case PageChangeBlocked(:final pagePublicId, why: PageBlock.notChecked):
        ref.read(storeEditNoticeProvider)(
          CopyNotCheckedFace(_shownPageName(pagePublicId)),
        );
        return PageCopyResult.toldOnScreen;
      case _:
        _toldOfPageChange(change);
        return PageCopyResult.toldOnScreen;
    }
  }

  Future<TargetCheck> _checkOnServer(
    String strategyId,
    String pageId,
    ({bool holds, int last}) Function(RemotePageSnapshot page) onServer,
  ) async {
    if (_cloudCannotAnswer()) return const NotAsked();
    final RemotePageSnapshot page;
    try {
      page = await ref
          .read(editorSubscriptionsProvider)
          .readPage(strategyPublicId: strategyId, pagePublicId: pageId)
          .timeout(copyCheckWait);
    } catch (error, stackTrace) {
      if (isTypedConvexNotFoundError(error)) return const NotOnServer();
      AppErrorReporter.reportWarning(
        'Could not read the page to copy onto it.',
        source: 'strategy.copyToPage',
        error: error,
        stackTrace: stackTrace,
      );
      return const NotChecked();
    }
    final (:holds, :last) = onServer(page);
    return CheckedOnServer(
      life: page.page.createdAt.millisecondsSinceEpoch,
      holdsIt: holds,
      lastSortIndex: last,
    );
  }

  /// [widgetId] on the page on screen as cloud element data, or null when it
  /// cannot go to another cloud page.
  ({String kind, Map<String, dynamic> data})? _cloudElementOnScreen(
    String widgetId,
  ) {
    ({String kind, Map<String, dynamic> data}) element(
      String kind,
      Map<String, dynamic> json,
    ) =>
        (
          kind: kind,
          data: Map<String, dynamic>.from(json)
            ..putIfAbsent('elementType', () => kind),
        );

    final canvas = _canvasOnScreen();
    if (canvas == null) return null;
    for (final agent in canvas.agents) {
      if (agent.id == widgetId) return element('agent', agent.toJson());
    }
    for (final ability in canvas.abilities) {
      if (ability.id == widgetId) return element('ability', ability.toJson());
    }
    for (final text in canvas.texts) {
      if (text.id == widgetId) return element('text', text.toJson());
    }
    for (final utility in canvas.utilities) {
      if (utility.id == widgetId) return element('utility', utility.toJson());
    }
    for (final image in canvas.images) {
      if (image.id == widgetId) {
        return element('image', cloudImagePayloadFromPlacedImage(image));
      }
    }
    return null;
  }

  ({List<List<PlacedWidget>> lists, Set<String> ids})? _cachedIdsOnScreen;

  /// The ids [_cloudElementOnScreen] finds. Every item on the page asks for
  /// its copy directions each time it builds, so they are gathered once for
  /// each version of the page's items: an edit replaces the list it is in.
  Set<String> _idsOnScreen() {
    final lists = <List<PlacedWidget>>[
      ref.read(agentProvider),
      ref.read(abilityProvider),
      ref.read(textProvider),
      ref.read(utilityProvider),
      ref.read(placedImageProvider).images,
    ];
    final cached = _cachedIdsOnScreen;
    if (cached != null &&
        Iterable.generate(lists.length)
            .every((i) => identical(cached.lists[i], lists[i]))) {
      return cached.ids;
    }
    final ids = {
      for (final list in lists)
        for (final widget in list) widget.id,
    };
    _cachedIdsOnScreen = (lists: lists, ids: ids);
    return ids;
  }

  /// Copies [widgetId] to the next or previous page of a cloud strategy, as
  /// a new item whose id carries the original's (see page_copy_id.dart).
  /// The target page is read from the server first: a copy goes after the
  /// page's items, and never beside the item or another copy of it. If the
  /// page cannot be read, nothing is copied. The item is taken as it is when
  /// the user asks; copies then run one at a time, so a second one sees the
  /// first already queued.
  Future<PageCopyResult> _copyPlacedWidgetToAdjacentCloudPage({
    required String widgetId,
    required PageTransitionDirection direction,
  }) {
    if (_storeOwnsPages) {
      final element = _cloudElementOnScreen(widgetId);
      if (element == null) return Future.value(PageCopyResult.unavailable);
      final root = pageCopyRoot(widgetId);
      final copyId = newPageCopyId(widgetId);
      return _copyThroughStore(
        direction,
        holdsIt: (page) => page.elements.any(
          (row) =>
              row is store.LiveElement && pageCopyRoot(row.publicId) == root,
        ),
        lastSortIndex: StorePageStructure.lastElementSortIndex,
        onServer: (page) {
          final live = [
            for (final row in page.elements)
              if (!row.deleted) row,
          ];
          return (
            holds: live.any((row) => pageCopyRoot(row.publicId) == root),
            last: live.map((row) => row.sortIndex).fold(-1, max),
          );
        },
        op: (pageId, sortIndex) => _elementCopyOp(
          widgetId: widgetId,
          copyId: copyId,
          pageId: pageId,
          element: element,
          sortIndex: sortIndex,
        ),
      );
    }
    return Future.value(PageCopyResult.unavailable);
  }

  static ElementAddOp _elementCopyOp({
    required String widgetId,
    required String copyId,
    required String pageId,
    required ({String kind, Map<String, dynamic> data}) element,
    required int sortIndex,
  }) =>
      ElementAddOp(
        opId: const Uuid().v4(),
        elementPublicId: copyId,
        pagePublicId: pageId,
        payload: cloudElementPayload(
          kind: element.kind,
          data: {
            ...element.data,
            'id': copyId,
            // A copied image shows its original's picture: nothing
            // is copied or uploaded, and nothing waits on an upload
            // still under way (see PlacedImage.assetId).
            if (element.kind == 'image')
              'assetId': element.data['assetId'] ?? widgetId,
          },
        ),
        sortIndex: sortIndex,
      );

  /// The pages next to the one on screen that the lineups [linkIds] can be
  /// copied to, as for a placed item: a local neighbour that already has
  /// one of them, or a copy of it, is left out. Only the page on screen of
  /// a cloud strategy is read, so there the check waits for the copy.
  List<PageTransitionDirection> copyDirectionsForLineUps(
    Set<String> linkIds,
  ) {
    if (linkIds.isEmpty) return const [];
    if (_storeOwnsPages) {
      return _currentStrategyCanEditPages() ? _storeCopyDirections() : const [];
    }
    if (_currentStrategyIsCloud()) return const [];
    final neighbours = _localNeighbours();
    if (neighbours == null) return const [];
    final roots = {for (final id in linkIds) pageCopyRoot(id)};
    bool has(_PageCopyRoots page) => roots.any(page.lineUpRoots.contains);
    return [
      if (neighbours.backward case final page? when !has(page))
        PageTransitionDirection.backward,
      if (neighbours.forward case final page? when !has(page))
        PageTransitionDirection.forward,
    ];
  }

  List<StrategyPage> _orderedLocalPages() {
    final strategyId = state.strategyId;
    if (strategyId == null || !LocalLibrary.isOpen) {
      return const [];
    }
    final strat = const LocalLibrary().storedStrategy(strategyId);
    if (strat == null) return const [];
    return [...strat.pages]..sortBySortIndex((item) => item.sortIndex);
  }

  /// Copies the lineups [linkIds] on screen, and the spots they aim at, to
  /// the next or previous page, as copying a placed item does. Each copied
  /// lineup and spot gets an id that carries the original's (see
  /// page_copy_id.dart), so a page that already has one of them, or a copy
  /// of it, gets no other. [linkIds] share a spot, as the menus pick them;
  /// on a cloud strategy lineups that don't are not copied. The copies keep
  /// their media: an image is only cleaned up once nothing in the strategy
  /// shows it. The lineups are taken as they are when the user asks.
  Future<PageCopyResult> copyLineUpsToAdjacentPage({
    required Set<String> linkIds,
    required PageTransitionDirection direction,
  }) async {
    final strategyId = state.strategyId;
    final canvas = _canvasOnScreen();
    if (canvas == null) return PageCopyResult.unavailable;
    final copy = canvas.lineUpGraph.copyOfLinks(linkIds);
    if (strategyId == null || copy.links.isEmpty) {
      return PageCopyResult.unavailable;
    }
    if (_storeOwnsPages) {
      final rows = cloudLineupRows(copy).rows;
      if (rows.length != 1) return PageCopyResult.unavailable;
      final group = rows.single;
      return _copyThroughStore(
        direction,
        holdsIt: (page) => _hasAnyOf(
          [
            for (final group
                in page.lineupGroups.whereType<store.LiveLineupGroup>())
              ..._linkIdsIn(group.payload.data.toJson()),
          ],
          copy,
        ),
        lastSortIndex: StorePageStructure.lastLineupSortIndex,
        onServer: (page) {
          final live = [
            for (final group in page.lineups)
              if (!group.deleted) group,
          ];
          return (
            holds: _hasAnyOf([
              for (final group in live)
                ..._linkIdsIn(cloudPayloadData(group.payload)),
            ], copy),
            last: live.map((group) => group.sortIndex).fold(-1, max),
          );
        },
        op: (pageId, sortIndex) => LineupAddOp(
          opId: const Uuid().v4(),
          lineupPublicId: group.publicId,
          pagePublicId: pageId,
          payload: group.payload,
          sortIndex: sortIndex,
        ),
      );
    }
    if (_currentStrategyIsCloud()) return PageCopyResult.unavailable;
    return _copyLineUpsToLocalPage(
      strategyId: strategyId,
      direction: direction,
      lineUps: copy,
    );
  }

  static Iterable<String> _linkIdsIn(Map<String, Object?> data) => [
        for (final link in data['links'] as List? ?? const [])
          if (link is Map && link['id'] is String) link['id'] as String,
      ];

  static bool _hasAnyOf(Iterable<String> links, LineUpGraph lineUps) {
    final roots = {for (final link in lineUps.links) pageCopyRoot(link.id)};
    return links.any((id) => roots.contains(pageCopyRoot(id)));
  }

  Future<PageCopyResult> _copyLineUpsToLocalPage({
    required String strategyId,
    required PageTransitionDirection direction,
    required LineUpGraph lineUps,
  }) async {
    final handover = await _syncCurrentPageToHive();
    if (handover is HeldOnCanvas) return PageCopyResult.notSaved;
    if (handover is NothingShown) return PageCopyResult.unavailable;
    if (state.strategyId != strategyId) return PageCopyResult.unavailable;
    final pages = _orderedLocalPages();
    final currentIndex = pages.indexWhere(
      (page) => page.id == ref.read(strategyPageSessionProvider).activePageId,
    );
    final targetIndex = switch (direction) {
      PageTransitionDirection.backward => currentIndex - 1,
      PageTransitionDirection.forward => currentIndex + 1,
    };
    if (currentIndex < 0 || targetIndex < 0 || targetIndex >= pages.length) {
      return PageCopyResult.unavailable;
    }
    final target = pages[targetIndex];
    if (_hasAnyOf(target.lineUpLinks.map((link) => link.id), lineUps)) {
      return PageCopyResult.alreadyThere;
    }

    const library = LocalLibrary();
    final strat = library.storedStrategy(strategyId);
    if (strat == null) return PageCopyResult.unavailable;
    final updated = strat.copyWith(
      pages: [
        for (final page in strat.pages)
          if (page.id == target.id)
            page.copyWith(
              lineUpGraph: lineUpsInGroupOrder(
                page.lineUpGraph.followedBy(lineUps),
              ),
            )
          else
            page,
      ],
      lastEdited: DateTime.now(),
    );
    try {
      (await const LocalLibrary().changePages(updated)).orThrow();
    } catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'Writing lineups to another page failed.',
        source: 'strategy.copyLineUps',
        error: error,
        stackTrace: stackTrace,
      );
      // Hive can store a write and then fail tidying its file, so what the
      // box holds decides whether the lineups are there.
      final stored = library
          .storedStrategy(strategyId)
          ?.pages
          .where((p) => p.id == target.id);
      final landed = stored != null &&
          stored.any((page) => page.lineUpLinks.any(
              (link) => lineUps.links.any((copied) => copied.id == link.id)));
      if (!landed) return PageCopyResult.notSaved;
    }
    return PageCopyResult.copied;
  }

  static StrategyPage? _copyPlacedWidgetBetweenPages({
    required String widgetId,
    required StrategyPage source,
    required StrategyPage target,
  }) {
    final agentIndex = source.agentData.indexWhere(
      (widget) => widget.id == widgetId,
    );
    if (agentIndex >= 0) {
      return target.copyWith(
        agentData: [...target.agentData, source.agentData[agentIndex]],
      );
    }

    final abilityIndex = source.abilityData.indexWhere(
      (widget) => widget.id == widgetId,
    );
    if (abilityIndex >= 0) {
      return target.copyWith(
        abilityData: [...target.abilityData, source.abilityData[abilityIndex]],
      );
    }

    final textIndex = source.textData.indexWhere(
      (widget) => widget.id == widgetId,
    );
    if (textIndex >= 0) {
      return target.copyWith(
        textData: [...target.textData, source.textData[textIndex]],
      );
    }

    final imageIndex = source.imageData.indexWhere(
      (widget) => widget.id == widgetId,
    );
    if (imageIndex >= 0) {
      return target.copyWith(
        imageData: [...target.imageData, source.imageData[imageIndex]],
      );
    }

    final utilityIndex = source.utilityData.indexWhere(
      (widget) => widget.id == widgetId,
    );
    if (utilityIndex >= 0) {
      return target.copyWith(
        utilityData: [...target.utilityData, source.utilityData[utilityIndex]],
      );
    }

    return null;
  }

  /// Adds a copy of the page on screen after it, and turns to it. In the
  /// cloud the server makes the copy (convex/lib/contentCopy.ts); what the
  /// copy may lack, or that it hasn't landed yet, is returned for the
  /// caller to say. When the server can't make it (offline, the page on
  /// screen not on the server yet, or no answer in [cloudPageAddWait] for
  /// an add that never left), this computer copies the page as drawn, and
  /// the new page opens and takes edits before its add lands (see
  /// page_made_here.dart).
  Future<NewPageGaps> addPage([String? name]) async {
    const none = (unsavedEdits: false, waitingForCloud: false, notSaved: false);
    if (_storeOwnsPages) return _addPageThroughStore(name);
    if (!_currentStrategyCanEditPages()) return none;
    const library = LocalLibrary();

    await _saveLocalPageOrThrow();

    final strategyId = state.strategyId;
    if (strategyId == null) return none;
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.isEmpty) return none;

    final orderedPages = [...strat.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    final currentPageId = ref.read(strategyPageSessionProvider).activePageId;
    final currentIndex = orderedPages.indexWhere(
      (page) => page.id == currentPageId,
    );
    final sourceIndex =
        currentIndex >= 0 ? currentIndex : orderedPages.length - 1;
    final insertionIndex = sourceIndex + 1;
    final isAutoNamed = name == null;
    name ??= 'Page ${insertionIndex + 1}';
    final source = orderedPages[sourceIndex];
    final newPage = source.copyWith(
      id: const Uuid().v4(),
      name: name,
      isAutoNamed: isAutoNamed,
      sortIndex: insertionIndex,
      lineUpGraph: lineUpsInGroupOrder(source.lineUpGraph),
    );

    orderedPages.insert(insertionIndex, newPage);
    final reindexed = reindexPagesAfterStructuralChange(orderedPages);

    final updated = strat.copyWith(
      pages: reindexed,
      lastEdited: DateTime.now(),
    );
    (await const LocalLibrary().changePages(updated)).orThrow();

    await setActivePageAnimated(newPage.id);
    return none;
  }

  bool get _storeOwnsPages =>
      _currentStrategyIsCloud() && ref.container.read(storeOwnedOpenProvider);

  StrategyCapabilities get _storeCapabilities =>
      ref.container.read(currentStrategyCapabilitiesProvider);

  Future<void> _reorderPageThroughStore(int oldIndex, int newIndex) async {
    final drawn = ref.read(drawnCloudPagesProvider)?.pages;
    if (!_storeCapabilities.canReorderPages ||
        oldIndex == newIndex ||
        drawn == null ||
        oldIndex < 0 ||
        oldIndex >= drawn.length ||
        newIndex < 0 ||
        newIndex > drawn.length) {
      return;
    }
    final ordered = [for (final page in drawn) page.publicId];
    final moved = ordered.removeAt(oldIndex);
    final at = newIndex.clamp(0, ordered.length);
    _toldOfPageChange(
      await ref.read(storePageStructureProvider).reorder(
            moved,
            after: ordered.take(at).toList().reversed.toList(),
          ),
    );
  }

  Future<PageDeleteAnswer> _deletePageThroughStore(String pageId) async {
    if (_editGate((can) => can.canDeletePage) case final EditRefused why) {
      return PageDeleteRefused(why);
    }
    final strategyId = state.strategyId;
    final pages = ref.read(drawnCloudPagesProvider)?.pages;
    if (strategyId == null || pages == null || pages.length <= 1) {
      return const PageNotDeleted();
    }
    final session = ref.read(strategyPageSessionProvider.notifier);
    final activePageId = ref.read(strategyPageSessionProvider).activePageId ??
        pages.first.publicId;
    final onScreen = activePageId == pageId;
    final nextActivePageId = onScreen
        ? pages
                .where((page) => page.publicId != pageId && page.opens)
                .firstOrNull
                ?.publicId ??
            activePageId
        : activePageId;
    if (onScreen) {
      final handover = await session.flushCurrentPage();
      if (state.strategyId != strategyId) return const PageNotDeleted();
      switch (handover) {
        case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
          break;
        case HeldOnCanvas(:final reason):
          ref.read(storeEditNoticeProvider)(faceOfHeldCanvas(reason));
          return const PageNotDeleted();
        case NothingShown():
          ref.read(storeEditNoticeProvider)(const NotSavedHereFace());
          return const PageNotDeleted();
      }
    }
    final sync = ref.read(activePageLiveSyncProvider.notifier);
    final deleted = _toldOfPageChange(
      await ref.read(storePageStructureProvider).delete(
            pageId,
            asDrawn: (stored) =>
                onScreen ? sync.contentSeenAsDrawn(strategyId, stored) : null,
          ),
      notMade: null,
    );
    if (deleted &&
        state.strategyId == strategyId &&
        nextActivePageId != activePageId) {
      await session.setActivePageAnimated(
        nextActivePageId,
        direction: PageTransitionDirection.forward,
      );
    }
    return deleted ? const PageDeleted() : const PageNotDeleted();
  }

  Future<NewPageGaps> _addPageThroughStore(String? name) async {
    const none = (unsavedEdits: false, waitingForCloud: false, notSaved: false);
    if (!_storeCapabilities.canAddPage) return none;
    final strategyId = state.strategyId;
    final sourcePageId = ref.read(strategyPageSessionProvider).activePageId;
    if (strategyId == null || sourcePageId == null) return none;
    final handover =
        await ref.read(strategyPageSessionProvider.notifier).flushCurrentPage();
    if (state.strategyId != strategyId) return none;
    final pageId = const Uuid().v4();
    final added = _toldOfPageChange(
      await ref.read(storePageStructureProvider).addCopy(
            newPageId: pageId,
            sourcePageId: sourcePageId,
            name: name,
          ),
      nameOf: _shownPageName,
    );
    if (!added || state.strategyId != strategyId) return none;
    await ref.read(strategyPageSessionProvider.notifier).setActivePageAnimated(
          pageId,
          direction: PageTransitionDirection.forward,
        );
    return (
      unsavedEdits: switch (handover) {
        HeldOnCanvas() || NothingShown() => true,
        SavedToLibrary() || QueuedForServer() || NothingToHandOver() => false,
      },
      waitingForCloud: false,
      notSaved: false,
    );
  }

  String _shownPageName(String pageId) {
    final page = ref.read(drawnCloudPagesProvider)?.byId(pageId);
    if (page == null) return pageId;
    return shownPageName(
      ref.read(l10nProvider),
      name: page.name,
      isAutoNamed: page.isAutoNamed,
    );
  }

  bool _toldOfPageChange(
    PageChange change, {
    StoreCommitFace? notMade = const PageChangePageGoneFace(),
    String Function(String pageId)? nameOf,
  }) {
    final StoreCommitFace? face;
    switch (change) {
      case PageChangeWritten():
        return true;
      case PageChangeAlreadyStored():
        return false;
      case PageChangeNotOwned():
        ref.read(storeEditNoticeProvider)(const LeftBeforeSavedFace());
        return false;
      case PageChangeNotMade():
        face = notMade;
      case PageChangeHeld(:final reason):
        face = faceOfHeld(reason);
      case PageChangeRefused(:final refusal):
        face = pageChangeFaceOf(refusal, nameOf: nameOf ?? _shownPageName);
      case PageChangeBlocked(:final pagePublicId, :final why):
        face = EveryPageBlockedFace(_shownPageName(pagePublicId), why);
      case PageChangeNotSaved():
        face = const PageChangeNotSavedFace();
      case PageChangeInDoubt():
        face = const PageChangeInDoubtFace();
    }
    if (face != null) ref.read(storeEditNoticeProvider)(face);
    unawaited(ref.read(remoteEditorSnapshotProvider.notifier).refresh());
    return false;
  }

  void _toldOfEveryPage(EveryPageChange change) {
    final StoreCommitFace face;
    switch (change) {
      case EveryPageSaved(:final held, :final missed)
          when held.isEmpty && missed.isEmpty:
        return;
      case EveryPageSaved(:final held, :final missed):
        if (held.isNotEmpty) {
          ref.read(storeEditNoticeProvider)(
            EveryPagePartlyHeldFace(held.keys.map(_shownPageName)),
          );
        }
        if (missed.isEmpty) {
          unawaited(
            ref.read(remoteEditorSnapshotProvider.notifier).refresh(),
          );
          return;
        }
        face = EveryPageMissedFace(missed.map(_shownPageName));
      case EveryPageNotChanged(change: PageChangeNotOwned()):
        ref.read(storeEditNoticeProvider)(const LeftBeforeSavedFace());
        return;
      case EveryPageNotChanged(
          change: PageChangeBlocked(:final pagePublicId, :final why),
        ):
        face = EveryPageBlockedFace(_shownPageName(pagePublicId), why);
      case EveryPageNotChanged(change: PageChangeRefused(:final refusal)):
        face = switch (faceOfRefusal(refusal)) {
          ChangedMeanwhileFace() ||
          ItemGoneFace() ||
          PageGoneFace() =>
            const OtherPagesChangedMeanwhileFace(),
          final StrategyReplacedFace face => face,
          final OtherAccountFace face => face,
          final StrategyGoneFace face => face,
          _ => const OtherPagesNotSavedFace(),
        };
      case EveryPageNotChanged(
          change: PageChangeNotSaved() || PageChangeNotMade(),
        ):
        face = const OtherPagesNotSavedFace();
      case EveryPageNotChanged(change: PageChangeInDoubt()):
        face = const OtherPagesInDoubtFace();
    }
    ref.read(storeEditNoticeProvider)(face);
    unawaited(ref.read(remoteEditorSnapshotProvider.notifier).refresh());
  }

  bool _toldOfStrategyRename(PageChange change) {
    final StoreCommitFace face;
    switch (change) {
      case PageChangeWritten() || PageChangeAlreadyStored():
        return true;
      case PageChangeNotOwned():
        ref.read(storeEditNoticeProvider)(const LeftBeforeSavedFace());
        return false;
      case PageChangeHeld(:final reason):
        face = faceOfHeld(reason);
      case PageChangeRefused(:final refusal):
        face = UndoneFace(UndoneWhat.strategyName, undoneWhyOf(refusal));
      case PageChangeNotSaved() || PageChangeBlocked() || PageChangeNotMade():
        face = const UndoneFace(UndoneWhat.strategyName, UndoneWhy.notSaved);
      case PageChangeInDoubt():
        face = const StrategyNameInDoubtFace();
    }
    ref.read(storeEditNoticeProvider)(face);
    unawaited(ref.read(remoteEditorSnapshotProvider.notifier).refresh());
    return false;
  }

  bool _cloudCannotAnswer() {
    try {
      return ref.read(cloudOfflineProvider) ||
          !ref.read(convexConnectionSnapshotProvider);
    } catch (_) {
      return false;
    }
  }

  Future<EditGate> renamePage(String pageId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return const EditAllowed();
    }
    if (_storeOwnsPages) {
      final gate = _editGate((can) => can.canRenamePage);
      if (gate is EditRefused) return gate;
      _toldOfPageChange(
        await ref.read(storePageStructureProvider).rename(pageId, trimmed),
      );
      return const EditAllowed();
    }
    final gate = _editGate((can) => can.canEditPages);
    if (gate is EditRefused) return gate;

    final strategyId = state.strategyId;
    if (strategyId == null) return const EditAllowed();
    const library = LocalLibrary();
    final strat = library.storedStrategy(strategyId);
    if (strat == null) return const EditAllowed();

    final updatedPages = [
      for (final page in strat.pages)
        if (page.id == pageId)
          page.copyWith(name: trimmed, isAutoNamed: false)
        else
          page,
    ];
    (await const LocalLibrary().changePages(
      strat.copyWith(pages: updatedPages, lastEdited: DateTime.now()),
    ))
        .orThrow();
    return const EditAllowed();
  }

  /// What this call did to the page. A cloud page it deleted sits in the
  /// server's trash, restorable for 30 days. A page someone else deleted
  /// first lands as a no-op, PageNotDeleted: this call did not delete it.
  Future<PageDeleteAnswer> deletePage(String pageId) async {
    if (_storeOwnsPages) return _deletePageThroughStore(pageId);
    if (_editGate((can) => can.canEditPages) case final EditRefused why) {
      return PageDeleteRefused(why);
    }
    final strategyId = state.strategyId;
    if (strategyId == null) return const PageNotDeleted();
    const library = LocalLibrary();
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.length <= 1) return const PageNotDeleted();

    final remaining = [...strat.pages]
      ..sortBySortIndex((item) => item.sortIndex)
      ..removeWhere((page) => page.id == pageId);
    final reindexed = reindexPagesAfterStructuralChange(remaining);
    final activePageId = ref.read(strategyPageSessionProvider).activePageId;
    final nextActivePageId =
        activePageId == pageId ? reindexed.first.id : activePageId;

    (await const LocalLibrary().changePages(
      strat.copyWith(pages: reindexed, lastEdited: DateTime.now()),
    ))
        .orThrow();
    if (nextActivePageId != null && nextActivePageId != activePageId) {
      await ref.read(strategyProvider.notifier).setActivePageAnimated(
            nextActivePageId,
          );
    }
    return const PageDeleted();
  }

  /// Opens strategy [id] on its first page, or on [pageId] when given.
  @useResult
  Future<LocalOpenChange> openLocal(
    String id, {
    String? pageId,
    required OpenSeen asked,
    void Function()? whenShown,
  }) async {
    if (!asked.isNow(_seen)) return const GaveWay();
    _requireLocalLibrary('open');
    // Edits made while a strategy moves to the cloud would go with the
    // local original the move deletes.
    if (ref.read(movingToCloudProvider).contains(id)) {
      throw StateError('This strategy is moving to the cloud.');
    }
    final newStrat = const LocalLibrary().firstStoredWithId(id);
    if (newStrat == null) return const Missing();
    cancelPendingSave();

    return _open(id, StrategySource.local, (opening) async {
      List<PlacedImage> pageImageData = [];
      for (final page in newStrat.pages) {
        pageImageData.addAll(page.imageData);
      }
      if (!kIsWeb) {
        List<String> allImageIds = [];
        for (final page in newStrat.pages) {
          allImageIds.addAll(page.imageData.map((image) => image.pictureId));
          for (final link in page.lineUpLinks) {
            allImageIds.addAll(link.images.map((image) => image.id));
          }
        }
        await opening.wait(
          ref
              .read(placedImageProvider.notifier)
              .deleteUnusedImages(newStrat.id, allImageIds),
        );
      }

      final migratedStrategy =
          StrategyMigrator.migrateToCurrentVersion(newStrat);

      if (migratedStrategy != newStrat) {
        await opening.wait(
          const LocalLibrary()
              .replaceAfterMigration(migratedStrategy)
              .then((written) => written.orThrow()),
        );
      }

      final newDir = kIsWeb
          ? null
          : await opening.wait(setStorageDirectory(migratedStrategy.id));
      // A cloud strategy still being read, or the one this replaces in
      // place, has no say in a local one: its late answer, or a link its
      // owner disables, must not reach this editor.
      final remote = ref.read(remoteEditorSnapshotProvider.notifier);
      if (remote.activeStrategyPublicId != null) remote.clear();
      _becomeOpen(StrategyState(
        strategyId: migratedStrategy.id,
        strategyName: migratedStrategy.name,
        source: StrategySource.local,
        storageDirectory: newDir?.path,
        isOpen: true,
      ));
      whenShown?.call();
      ref.read(strategySaveStateProvider.notifier).reset();
      ref.read(storeOwnedProvider.notifier).release();
      await opening.wait(
        ref.read(strategyPageSessionProvider.notifier).initializeForStrategy(
              strategyId: migratedStrategy.id,
              source: StrategySource.local,
              selectFirstPageIfNeeded: true,
              preferredPageId: pageId,
              attempt: opening,
            ),
      );
      ref.read(strategySaveStateProvider.notifier).markPersisted();
      return true;
    });
  }

  StrategySettings newStrategySettings() {
    final appPreferences = ref.read(appPreferencesProvider);
    return StrategySettings(
      agentSize: appPreferences.defaultAgentSizeForNewStrategies,
      abilitySize: appPreferences.defaultAbilitySizeForNewStrategies,
      useNeutralTeamColors:
          appPreferences.defaultNeutralTeamColorsForNewStrategies,
    );
  }

  /// Creates an empty strategy on [map] and returns it. Without [name] it
  /// is auto-named after the map ("Haven", then "Haven 2", ...). In the cloud
  /// workspace the strategy is created on the server; nothing is written to
  /// the local library. With [local] it goes to the local library
  /// (its open folder) whichever workspace is selected: a replay's Capture
  /// writes its pages there while the user is signed out.
  Future<StrategyData> createNewStrategy({
    required MapValue map,
    String? name,
    bool local = false,
  }) async {
    final isCloud = !local && _selectedWorkspaceIsCloud();
    if (isCloud && _refuseCloudChangeOffline()) {
      throw StateError(cloudNeedsConnectionMessage);
    }
    if (!isCloud) _requireLocalLibrary('create');
    final existingNames = isCloud
        ? (ref.read(cloudStrategiesProvider).valueOrNull ?? const [])
            .map((entry) => entry.strategy.name)
        : ref
            .read(localLibraryViewProvider)
            .strategies
            .value
            .map((strategy) => strategy.name);
    final strategyName = name ?? autoStrategyName(map, existingNames);
    final newID = const Uuid().v4();
    final pageID = const Uuid().v4();
    final defaultThemeProfileId =
        ref.read(mapThemeProfilesProvider).defaultProfileIdForNewStrategies;
    final defaultSettings = newStrategySettings();
    final newStrategy = StrategyData(
      mapData: map,
      versionNumber: Settings.versionNumber,
      id: newID,
      name: strategyName,
      pages: [
        StrategyPage(
          id: pageID,
          name: "Page 1",
          isAutoNamed: true,
          drawingData: [],
          agentData: [],
          abilityData: [],
          textData: [],
          imageData: [],
          utilityData: [],
          sortIndex: 0,
          isAttack: true,
          settings: defaultSettings,
        )
      ],
      lastEdited: DateTime.now(),

      // ignore: deprecated_member_use_from_same_package
      strategySettings: defaultSettings,
      folderID: local
          ? ref
              .read(folderProvider.notifier)
              .currentFolderIdForWorkspace(LibraryWorkspace.local)
          : ref.read(folderProvider),
      themeProfileId: defaultThemeProfileId,
    );

    if (isCloud) {
      try {
        await ref
            .read(convexStrategyRepositoryProvider)
            .createStrategyWithInitialPage(
              publicId: newID,
              name: strategyName,
              mapData: Maps.mapNames[map] ?? Maps.mapNames[MapValue.ascent]!,
              initialPagePublicId: pageID,
              initialPageName: "Page 1",
              initialPageIsAutoNamed: true,
              initialPageIsAttack: true,
              initialPageSettings: defaultSettings.toJson(),
              folderPublicId: ref.read(folderProvider),
              themeProfileId: defaultThemeProfileId,
            );
      } catch (error, stackTrace) {
        final handled = await _reportCloudUnauthenticated(
          source: 'strategy:create_new',
          error: error,
          stackTrace: stackTrace,
        );
        if (handled) {
          throw StateError('Cloud authentication required to create strategy.');
        }
        rethrow;
      }
      ref.invalidate(cloudStrategiesProvider);
      ref.invalidate(cloudFolderTreeProvider);
      unawaited(AnalyticsService.instance.capture('strategy_created'));
      return newStrategy;
    }

    (await const LocalLibrary().addStrategy(newStrategy)).orThrow();

    unawaited(AnalyticsService.instance.capture('strategy_created'));

    return newStrategy;
  }

  void pickMap(MapValue map) {
    if (!_currentStrategyCanEditPages()) return;
    if (ref.read(mapProvider).currentMap == map &&
        _storeOwnsPages &&
        _shouldTrackPersistedEditorMutation()) {
      ref.read(storeOwnedProvider.notifier).picked(StrategyPart.map);
      _markStrategyBackedStateUnsaved();
    }
    ref.read(mapProvider.notifier).updateMap(map);
  }

  EditGate setThemeProfileForCurrentStrategy(String profileId) {
    final gate = _editGate((can) => can.canEditPages);
    if (gate is EditAllowed) {
      ref.read(strategyThemeProvider.notifier).setProfile(profileId);
    }
    return gate;
  }

  EditGate setThemeOverrideForCurrentStrategy(MapThemePalette palette) {
    final gate = _editGate((can) => can.canEditPages);
    if (gate is EditAllowed) {
      ref.read(strategyThemeProvider.notifier).setOverride(palette);
    }
    return gate;
  }

  void clearThemeOverrideForCurrentStrategy() {
    ref.read(strategyThemeProvider.notifier).clearOverride();
  }

  Future<StrategyRenameAnswer> renameStrategy(
    String strategyID,
    String newName, {
    StrategySource? source,
  }) async {
    if (_storeOwnsPages &&
        ref.read(storeOwnedProvider)?.strategyId == strategyID) {
      final gate = _editGate((can) => can.canRenameStrategy);
      if (gate case final EditRefused why) return StrategyRenameRefused(why);
      final renamed = _toldOfStrategyRename(
        await ref.read(storePageStructureProvider).renameStrategy(newName),
      );
      if (!renamed) return const StrategyNotRenamedAndTold();
      if (state.strategyId == strategyID) {
        state = state.copyWith(strategyName: newName);
      }
      return const StrategyRenamed();
    }
    final resolvedSource = source ?? _resolveLibraryMutationSource();
    if (resolvedSource == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return const StrategyNotRenamedAndTold();
      }
      try {
        final shell = state.strategyId == strategyID &&
                state.source == StrategySource.cloud
            ? ref.read(remoteEditorSnapshotProvider).valueOrNull?.shell
            : await ref
                .read(convexStrategyRepositoryProvider)
                .fetchShell(strategyID);
        if (shell == null) return const StrategyNotRenamed();
        await ref.read(convexStrategyRepositoryProvider).updateStrategyName(
              strategyPublicId: strategyID,
              name: newName,
              expectedRevision: shell.header.revision,
            );
      } catch (error, stackTrace) {
        final handled = await _reportCloudUnauthenticated(
          source: 'strategy:rename',
          error: error,
          stackTrace: stackTrace,
        );
        if (!handled) rethrow;
        return const StrategyNotRenamedAndTold();
      }
      if (state.strategyId == strategyID &&
          state.source == StrategySource.cloud) {
        // The editor title reads the open strategy's name from this state;
        // the refreshed snapshot does not feed it back.
        state = state.copyWith(strategyName: newName);
        await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
      } else {
        ref.invalidate(cloudStrategiesProvider);
      }
      return const StrategyRenamed();
    }

    const library = LocalLibrary();
    final strategy = library.storedStrategy(strategyID);

    if (strategy == null) {
      log("Strategy with ID $strategyID not found.");
      return const StrategyNotRenamed();
    }
    (await const LocalLibrary().renameStrategy(strategy, newName)).orThrow();
    if (state.strategyId == strategyID) {
      state = state.copyWith(strategyName: newName);
    }
    return const StrategyRenamed();
  }

  Future<void> duplicateStrategy(
    String strategyID, {
    StrategySource? source,
  }) async {
    final resolvedSource = source ?? _resolveLibraryMutationSource();
    if (resolvedSource == StrategySource.cloud) {
      // The server copies everything, images included, in one transaction:
      // a copy's images need asset rows of their own, which only the server
      // can create for bytes that are already uploaded.
      if (_refuseCloudChangeOffline()) return;
      const sourceName = 'strategy:duplicate';
      final reporter = ref.read(cloudLibraryActionReporterProvider);
      final repository = ref.read(convexStrategyRepositoryProvider);
      final result = await reporter.run(
        action: () async {
          // The server copies what it has, so an edit or image this device
          // has not sent would be missing from the copy for good. The
          // server refuses the same case for uploads started on other
          // devices. Read through the container: sendCloudWork reads this
          // provider, which may not read itself.
          final RemoteStrategyShell shell;
          try {
            final sameAccount = await sendCloudWork(
              ref.container.read,
              strategyId: strategyID,
            );
            shell = await repository.fetchShell(strategyID);
            // The copy lands in whichever library is signed in when it is
            // asked for, so that must still be the account waited on.
            sameAccount();
          } on CloudWorkNotSent catch (error) {
            reporter.showMessage(
              cloudStrategyCopyRefusal(
                ref.read(l10nProvider),
                error,
                CloudStrategyCopy.duplicate,
              ),
            );
            return false;
          }
          try {
            await repository.duplicateStrategy(
              sourceStrategyPublicId: strategyID,
              publicId: const Uuid().v4(),
              name: "${shell.header.name} (Copy)",
              folderPublicId: ref.read(folderProvider),
            );
          } on Object catch (error) {
            // Not a failure to retry: the copy was refused whole, so nothing
            // was made. Say why.
            if (!isStrategyTooLargeToDuplicateError(error)) rethrow;
            reporter.showMessage(
              ref.read(l10nProvider).strategyMsgTooLargeToDuplicate,
            );
            return false;
          }
          return true;
        },
        source: sourceName,
        failureMessage: ref.read(l10nProvider).strategyMsgDuplicateFailed,
        showFailureMessage: true,
        reportAuthenticationFailure: (error, stackTrace) =>
            ref.read(authProvider.notifier).reportConvexUnauthenticated(
                  source: sourceName,
                  error: error,
                  stackTrace: stackTrace,
                ),
      );
      if (result.didSucceed) {
        ref.invalidate(cloudStrategiesProvider);
      }
      return;
    }

    const library = LocalLibrary();
    final originalStrategy = library.storedStrategy(strategyID);
    if (originalStrategy == null) {
      log("Original strategy with ID $strategyID not found.");
      return;
    }
    final newPages = originalStrategy.pages
        .map((page) => page.copyWith(id: const Uuid().v4()))
        .toList();

    final newID = const Uuid().v4();

    // The copy is saved only once it has its own copy of the original's
    // image files.
    final int missingPictures;
    try {
      missingPictures = await PlacedImageProvider.copyImageFiles(
        fromStrategyID: strategyID,
        toStrategyID: newID,
        pictures: [
          for (final page in originalStrategy.pages) ...[
            for (final image in page.imageData)
              (id: image.pictureId, fileExtension: image.fileExtension),
            for (final link in page.lineUpLinks)
              for (final image in link.images)
                (id: image.id, fileExtension: image.fileExtension),
          ],
        ],
      );
    } on FileSystemException catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'Failed to copy the images of a strategy being duplicated.',
        source: 'strategy.duplicate',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        final images = await PlacedImageProvider.getImageFolder(newID);
        await images.parent.delete(recursive: true);
      } on FileSystemException {
        // Only disk space; no strategy points at this folder.
      }
      ref.read(cloudLibraryActionReporterProvider).showMessage(
            ref.read(l10nProvider).strategyMsgDuplicateImagesFailed,
          );
      return;
    }

    final duplicatedStrategy = StrategyData(
      id: newID,
      name: "${originalStrategy.name} (Copy)",
      mapData: originalStrategy.mapData,
      versionNumber: originalStrategy.versionNumber,
      lastEdited: DateTime.now(),
      folderID: originalStrategy.folderID,
      pages: newPages,
      themeProfileId: originalStrategy.themeProfileId,
      themeOverridePalette: originalStrategy.themeOverridePalette,
    );

    (await const LocalLibrary().addStrategy(duplicatedStrategy)).orThrow();
    if (missingPictures > 0) {
      ref.read(cloudLibraryActionReporterProvider).showMessage(
            ref
                .read(l10nProvider)
                .strategyMsgDuplicatedMissingPictures(missingPictures),
          );
    }
  }

  Future<CloudLibraryActionResult> deleteStrategy(
    String strategyID, {
    StrategySource? source,
  }) async {
    final resolvedSource = source ?? _resolveLibraryMutationSource();
    if (resolvedSource == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return CloudLibraryActionResult.cancelled;
      }
      const sourceName = 'strategy:delete';
      final result = await ref.read(cloudLibraryActionReporterProvider).run(
            action: () async {
              final shell = await ref
                  .read(convexStrategyRepositoryProvider)
                  .fetchShell(strategyID);
              await ref.read(convexStrategyRepositoryProvider).deleteStrategy(
                    strategyPublicId: strategyID,
                    expectedRevision: shell.header.revision,
                  );
              return true;
            },
            source: sourceName,
            failureMessage: ref.read(l10nProvider).strategyMsgDeleteCloudFailed,
            reportAuthenticationFailure: (error, stackTrace) =>
                ref.read(authProvider.notifier).reportConvexUnauthenticated(
                      source: sourceName,
                      error: error,
                      stackTrace: stackTrace,
                    ),
          );
      if (!result.didSucceed) return result;

      await forgetDeletedCloudStrategy(strategyID);
      return result;
    }

    // Its move to the cloud deletes it once its cloud copy is complete. The
    // check and the removal run with nothing in between, so a move that
    // starts while this delete waits is never undercut.
    if (ref.read(movingToCloudProvider).contains(strategyID)) {
      return CloudLibraryActionResult.failed(
        ref.read(l10nProvider).strategyMsgDeleteWhileMoving,
      );
    }
    (await const LocalLibrary().deleteStrategy(strategyID)).orThrow();
    await forgetDeletedLocalStrategy(strategyID);
    return CloudLibraryActionResult.succeeded;
  }

  /// Removes what a deleted local strategy kept beside its record: its pin
  /// and its image files.
  Future<void> forgetDeletedLocalStrategy(String strategyID) async {
    await ref.read(pinnedItemsProvider.notifier).removePin(strategyID);

    final directory = await strategyFoldersRoot();

    final customDirectory =
        Directory(strategyFolderPath(directory.path, strategyID));

    if (!await customDirectory.exists()) return;

    await customDirectory.delete(recursive: true);
  }

  /// Lets go of what this device keeps for a cloud strategy the server has
  /// deleted.
  Future<void> forgetDeletedCloudStrategy(String strategyID) async {
    // Unsent edits to a strategy the user just deleted can never land.
    await ref
        .read(strategyOpQueueProvider.notifier)
        .discardDeletedStrategy(strategyID);
    await ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .clearJobsForStrategy(strategyID);
    await ref.read(pinnedItemsProvider.notifier).removePin(strategyID);
    ref.invalidate(cloudStrategiesProvider);
  }

  Future<void> saveToHive(String id) async {
    if (_currentStrategyIsCloud()) {
      return;
    }
    _requireLocalLibrary('save');
    final dirtyMarksSaved =
        ref.read(strategySaveStateProvider.notifier).dirtyMarks;
    final unsaved = ref.read(strategySaveStateProvider).isDirty ||
        ref.read(textDraftProvider).isNotEmpty;
    final pageId = ref.read(strategyPageSessionProvider).activePageId ??
        const LocalLibrary().storedStrategy(id)?.pages.firstOrNull?.id;
    if (_canvasOf(id, pageId) == null) {
      if (unsaved) {
        throw StateError(
          'The canvas does not show this strategy, so the work on the canvas '
          'was not saved to it.',
        );
      }
      return;
    }
    switch (await _syncCurrentPageToHive()) {
      case HeldOnCanvas(:final reason):
        throw StateError(
          'The page on screen could not be saved: ${reason.name}.',
        );
      case NothingShown():
        throw StateError('The canvas stopped showing the page being saved.');
      case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
        break;
    }

    final canvas = _canvasOf(id, pageId);
    if (canvas == null) return;
    final StrategyData? savedStrat = const LocalLibrary().storedStrategy(id);

    if (savedStrat == null) return;

    final currentStrategy = savedStrat.copyWith(
      mapData: canvas.map,
      lastEdited: DateTime.now(),
      themeProfileId: canvas.themeProfileId,
      clearThemeProfileId: canvas.themeProfileId == null,
      themeOverridePalette: canvas.themeOverridePalette,
      clearThemeOverridePalette: canvas.themeOverridePalette == null,
    );

    (await const LocalLibrary().saveStrategyFields(currentStrategy)).orThrow();

    ref
        .read(strategySaveStateProvider.notifier)
        .markPersisted(dirtyMarksSaved: dirtyMarksSaved);
    state = state.copyWith(
      isSaved: !ref.read(strategySaveStateProvider).isDirty,
    );
    log("Save to hive was called");
  }

  CanvasOf? _canvasOf(String strategyId, String? pageId) =>
      switch (readCanvas(ref, strategyId, pageId)) {
        final CanvasOf shown => shown,
        CanvasNotShown() => null,
      };

  Future<void> _saveLocalPageOrThrow() async {
    switch (await _syncCurrentPageToHive()) {
      case HeldOnCanvas(:final reason):
        throw StateError(
            'The page on screen could not be saved: ${reason.name}.');
      case NothingShown():
        throw StateError('No page of this strategy is on the canvas yet.');
      case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
        break;
    }
  }

  @useResult
  Future<PageHandover> _syncCurrentPageToHive() async {
    final strategyId = state.strategyId;
    if (_currentStrategyIsCloud() || strategyId == null) {
      return const NothingToHandOver();
    }
    return LocalStrategyPageSource(
      ref,
      strategyId: strategyId,
      activePageId: () => ref.read(strategyPageSessionProvider).activePageId,
    ).flushCurrentPage();
  }

  /// Copies current [strategySettingsProvider] marker sizes to every page in
  /// the open strategy (after flushing the active page to Hive).
  Future<void> applyMarkerSizesToAllPages() async {
    if (state.strategyName == null) return;

    final target = _canvasOnScreen()?.settings;
    if (target == null) return;
    if (_storeOwnsPages) {
      if (!_storeCapabilities.canChangeEveryPage) return;
      _toldOfEveryPage(
        await ref.read(storePageStructureProvider).markerSizesOfEveryPage(
              agentSize: target.agentSize,
              abilitySize: target.abilitySize,
              except: ref.read(strategyPageSessionProvider).activePageId,
            ),
      );
      return;
    }
    await _applySettingsToAllPages(
      (settings) => settings.copyWith(
        agentSize: target.agentSize,
        abilitySize: target.abilitySize,
      ),
    );
  }

  /// Flips the side the map is drawn from. Placements are stored
  /// attack-canonical, so the only thing that changes is each page's side.
  /// With [allPages] every page takes the active page's new side; otherwise
  /// only the active page changes and the strategy may become mixed.
  /// Flips the side of the active page, or of every page when [allPages].
  ///
  /// The active page's side lives in [mapProvider] and reaches Hive through
  /// the normal save, so "Don't save" still reverts it and none of its other
  /// pending edits are flushed here. The other pages are held in Hive
  /// between visits (a page switch writes there the same way), so they are
  /// flipped in place.
  Future<void> switchSide({required bool allPages}) async {
    final shown = _canvasOnScreen();
    if (shown == null || !_currentStrategyCanEditPages()) return;
    final isAttack = !shown.isAttack;
    ref.read(mapProvider.notifier).setAttack(isAttack);
    setUnsaved();
    final strategyId = state.strategyId;
    if (!allPages || strategyId == null) return;
    final activeId = ref.read(strategyPageSessionProvider).activePageId;

    if (_storeOwnsPages) {
      if (!_storeCapabilities.canChangeEveryPage) return;
      _toldOfEveryPage(
        await ref
            .read(storePageStructureProvider)
            .sideOfEveryPage(isAttack, except: activeId),
      );
      return;
    }

    const library = LocalLibrary();
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.isEmpty) return;

    final resolvedActiveId = activeId ?? strat.pages.first.id;
    final updated = strat.copyWith(
      pages: [
        for (final page in strat.pages)
          page.id == resolvedActiveId
              ? page
              : page.copyWith(isAttack: isAttack),
      ],
      lastEdited: DateTime.now(),
    );
    (await const LocalLibrary().changePages(updated)).orThrow();
  }

  Future<void> applyNeutralTeamColorsToAllPages(bool value) async {
    if (state.strategyName == null) return;
    if (_storeOwnsPages) {
      if (!_storeCapabilities.canChangeEveryPage) return;
      _toldOfEveryPage(
        await ref.read(storePageStructureProvider).neutralColoursOfEveryPage(
              value,
              except: ref.read(strategyPageSessionProvider).activePageId,
            ),
      );
      return;
    }

    await _applySettingsToAllPages(
      (settings) => settings.copyWith(useNeutralTeamColors: value),
    );
  }

  Future<void> _applySettingsToAllPages(
    StrategySettings Function(StrategySettings settings) transform,
  ) async {
    if (!_currentStrategyCanEditPages()) return;
    final startedOn = state.strategyId;
    await _saveLocalPageOrThrow();

    const library = LocalLibrary();
    final strategyId = state.strategyId;
    if (strategyId == null || strategyId != startedOn) return;
    final canvas = _canvasOnScreen();
    if (canvas == null) return;
    final strat = library.storedStrategy(strategyId);
    if (strat == null || strat.pages.isEmpty) return;

    final newPages = [
      for (final page in strat.pages)
        page.copyWith(settings: transform(page.settings)),
    ];

    final updated = strat.copyWith(
      pages: newPages,
      mapData: canvas.map,
      themeProfileId: canvas.themeProfileId,
      clearThemeProfileId: canvas.themeProfileId == null,
      themeOverridePalette: canvas.themeOverridePalette,
      clearThemeOverridePalette: canvas.themeOverridePalette == null,
      lastEdited: DateTime.now(),
    );
    (await const LocalLibrary().changePages(updated)).orThrow();
    setUnsaved();
  }

  Future<CloudLibraryActionResult> moveToFolder({
    required String strategyID,
    required String? parentID,
    StrategySource? source,
  }) async {
    final resolvedSource = source ?? _resolveLibraryMutationSource();
    if (resolvedSource == StrategySource.cloud) {
      if (_refuseCloudChangeOffline()) {
        return CloudLibraryActionResult.cancelled;
      }
      const sourceName = 'strategy:move';
      final result = await ref.read(cloudLibraryActionReporterProvider).run(
            action: () async {
              final shell = await ref
                  .read(convexStrategyRepositoryProvider)
                  .fetchShell(strategyID);
              await ref.read(convexStrategyRepositoryProvider).moveStrategy(
                    strategyPublicId: strategyID,
                    folderPublicId: parentID,
                    expectedRevision: shell.header.revision,
                  );
              return true;
            },
            source: sourceName,
            failureMessage: ref.read(l10nProvider).strategyMsgMoveCloudFailed,
            showFailureMessage: true,
            reportAuthenticationFailure: (error, stackTrace) =>
                ref.read(authProvider.notifier).reportConvexUnauthenticated(
                      source: sourceName,
                      error: error,
                      stackTrace: stackTrace,
                    ),
          );
      if (!result.didSucceed) return result;

      ref.invalidate(cloudStrategiesProvider);
      return result;
    }
    const library = LocalLibrary();
    final strategy = library.storedStrategy(strategyID);

    if (strategy != null) {
      (await const LocalLibrary().moveStrategy(strategy, parentID)).orThrow();
      return CloudLibraryActionResult.succeeded;
    } else {
      log("Strategy with ID $strategyID not found.");
      return CloudLibraryActionResult.failed(
        ref.read(l10nProvider).strategyMsgMoveFailed,
      );
    }
  }
}

/// The name a new strategy gets when the user doesn't type one: the map's
/// name, with the first free number appended if that name is already taken.
@visibleForTesting
String autoStrategyName(MapValue map, Iterable<String> existingNames) {
  final base = Maps.displayName(map);
  final taken = existingNames.map((name) => name.trim().toLowerCase()).toSet();
  if (!taken.contains(base.toLowerCase())) return base;
  for (var n = 2;; n++) {
    final candidate = '$base $n';
    if (!taken.contains(candidate.toLowerCase())) return candidate;
  }
}

/// The pages either side of [pageId] in [strategy] as saved, or null where
/// there is none.
class _LocalNeighbours {
  const _LocalNeighbours({
    required this.strategy,
    required this.pageId,
    required this.backward,
    required this.forward,
  });

  final StrategyData strategy;
  final String pageId;
  final _PageCopyRoots? backward;
  final _PageCopyRoots? forward;
}

/// What a page holds, by the id each item and lineup shares with its copies
/// (see page_copy_id.dart).
class _PageCopyRoots {
  _PageCopyRoots(StrategyPage page)
      : placedRoots = {
          for (final PlacedWidget widget in [
            ...page.agentData,
            ...page.abilityData,
            ...page.textData,
            ...page.imageData,
            ...page.utilityData,
          ])
            pageCopyRoot(widget.id),
        },
        lineUpRoots = {
          for (final link in page.lineUpLinks) pageCopyRoot(link.id),
        };

  final Set<String> placedRoots;
  final Set<String> lineUpRoots;
}

sealed class PageDeleteAnswer {
  const PageDeleteAnswer();
}

final class PageDeleted extends PageDeleteAnswer {
  const PageDeleted();
}

final class PageNotDeleted extends PageDeleteAnswer {
  const PageNotDeleted();
}

final class PageDeleteRefused extends PageDeleteAnswer {
  const PageDeleteRefused(this.why);

  final EditRefused why;
}

sealed class StrategyRenameAnswer {
  const StrategyRenameAnswer();
}

final class StrategyRenamed extends StrategyRenameAnswer {
  const StrategyRenamed();
}

final class StrategyNotRenamed extends StrategyRenameAnswer {
  const StrategyNotRenamed();
}

final class StrategyNotRenamedAndTold extends StrategyRenameAnswer {
  const StrategyNotRenamedAndTold();
}

final class StrategyRenameRefused extends StrategyRenameAnswer {
  const StrategyRenameRefused(this.why);

  final EditRefused why;
}
