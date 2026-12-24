import 'dart:async';
import 'dart:io';
import 'dart:math' show max;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:icarus/strategy/cloud_page_rows.dart' show restackedIds;
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/local_on_ops.dart';
import 'package:icarus/strategy/local_unused_images.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/strategy/autosave_before_exit.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/l10n/page_names.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auto_save_notifier.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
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
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/signing_out_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/services/cloud_library_action.dart';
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
        undoneWhyOf;
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus_library/icarus_library.dart' as store
    show LiveElement, LiveLineupGroup, PageContent;
import 'package:icarus/providers/strategy_library_actions.dart';
import 'package:icarus/services/image_file_name.dart';

export 'package:icarus/providers/strategy_library_actions.dart'
    show
        StrategyLibraryActions,
        StrategyNotRenamed,
        StrategyNotRenamedAndTold,
        StrategyRenameAnswer,
        StrategyRenameRefused,
        StrategyRenamed,
        autoStrategyName,
        strategyLibraryActionsProvider;
export 'package:icarus/strategy/strategy_models.dart'
    show StrategyData, StrategyState;

final strategyProvider =
    NotifierProvider<StrategyProvider, StrategyState>(StrategyProvider.new);

enum PageCopyResult {
  copied,

  /// The page already has the item, or a copy of it.
  alreadyThere,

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
    ref.onDispose(() {
      consumeScheduledCloudPageSync();
      consumeScheduledCloudStrategySync();
    });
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

  Future<AutosaveBeforeExit> flushPendingAutosaveBeforeExit() async {
    final strategyId = state.strategyId;
    if (strategyId == null || state.strategyName == null) {
      return const NothingLeftUnsaved();
    }

    final hasTextDrafts = ref.read(textDraftProvider).isNotEmpty;
    final saveState = ref.read(strategySaveStateProvider);
    if (!saveState.unsaved && !hasTextDrafts) {
      return const NothingLeftUnsaved();
    }

    if (state.source != StrategySource.cloud &&
        !ref.read(appPreferencesProvider).autosaveEnabled) {
      return const NotAutosaved(NotAutosavedBecause.autosaveIsOff);
    }

    final edits = ref.read(strategySaveStateProvider.notifier);
    final marks = edits.dirtyMarks;
    await forceSaveNow(strategyId);
    if (!ref.read(strategySaveStateProvider).unsaved) {
      return const NothingLeftUnsaved();
    }
    return edits.dirtyMarks != marks
        ? const EditedDuringTheAutosave()
        : const NotAutosaved(NotAutosavedBecause.stillUnsaved);
  }

  bool _currentStrategyIsCloud() =>
      state.source == StrategySource.cloud || _storeOwnsPages;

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

  bool _selectedWorkspaceIsCloud() =>
      ref.read(libraryWorkspaceProvider) == LibraryWorkspace.cloud;

  StrategySource _resolveLibraryMutationSource() {
    final currentSource = state.source;
    if (currentSource != null) {
      return currentSource;
    }
    return _selectedWorkspaceIsCloud()
        ? StrategySource.cloud
        : StrategySource.local;
  }

  /// Opens the cloud strategy [strategyID] in the editor, on [pageId] when
  /// it has that page. [GaveWay] when what is open is not what [asked] saw,
  /// or when it gave way to a newer open or a close before it finished (see
  /// [_open]), or while the account is signing out; throws when it could not
  /// be read.
  @useResult
  Future<OpenChange> openCloud(
    String strategyID, {
    String? pageId,
    required OpenSeen asked,
    void Function()? whenShown,
  }) async {
    if (!asked.isNow(_seen)) return const GaveWay();
    if (ref.read(signingOutProvider)) return const GaveWay();
    // A cloud copy still being built by a move from this device is the
    // mover's: an edit made in it would be lost if the move fails.
    if (ref.read(movingToCloudProvider).contains(strategyID)) {
      throw StateError('This strategy is moving to the cloud.');
    }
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

  void consumeScheduledCloudStrategySync() =>
      _cloudStrategyMutationSyncScheduled = false;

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

    if (!_currentStrategyIsCloud()) return;
    ref.read(strategySaveStateProvider.notifier)
      ..markDirty()
      ..setPendingCloudSync(true)
      ..setCloudSyncError(null);
    _scheduleCloudStrategySync();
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
    if (!_currentStrategyIsCloud()) return;
    ref.read(strategySaveStateProvider.notifier)
      ..markDirty()
      ..setPendingCloudSync(true)
      ..setCloudSyncError(null);
    _scheduleCloudMutationSync();
  }

  Future<void> forceSaveNow(String id) async {
    if (!_currentStrategyCanEditPages() || !_currentStrategyIsCloud()) {
      return;
    }
    ref.read(strategySaveStateProvider.notifier)
      ..markDirty()
      ..setPendingCloudSync(true);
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
        if (!_currentStrategyIsCloud()) {
          cloudSaved = null;
          continue;
        }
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
          QueuedForServer() || NothingToHandOver() => true,
        };
        cloudSaved = id;
        if (handedOver) await saveOpenDraft(ref.read);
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

  /// Closes the cloud strategy that is open or being opened, for a sign-out.
  /// A local strategy stays open.
  Future<void> closeCloudForSignOut() async {
    final openingCloud =
        ref.read(strategyOpeningProvider)?.source == StrategySource.cloud;
    if (state.source != StrategySource.cloud && !openingCloud) return;
    if (state case StrategyState(source: StrategySource.local, :final id)) {
      // The cloud open has already let go of the local strategy it was to
      // replace (see [openCloud]), so ending it takes opening that one again.
      try {
        final reopened = await openLocal(
          id,
          pageId: ref.read(strategyPageSessionProvider).activePageId,
          asked: _seen,
        );
        if (reopened is! Missing) return;
      } catch (error, stackTrace) {
        AppErrorReporter.reportWarning(
          'Going back to the local strategy before signing out failed.',
          source: 'StrategyProvider.closeCloudForSignOut',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    switch (closeStrategy(asked: _seen)) {
      case Changed():
        break;
      case GaveWay():
        throw StateError(
          'The open cloud strategy was not closed before signing out.',
        );
    }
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
    return _storeOwnsPages &&
            _currentStrategyCanEditPages() &&
            _idsOnScreen().contains(widgetId)
        ? _storeCopyDirections()
        : const [];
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
          op: (sortIndex) => op(pageId, sortIndex),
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

  /// Copies [widgetId] to the next or previous page, as
  /// a new item whose id carries the original's (see page_copy_id.dart).
  /// The target page is read from the server first: a copy goes after the
  /// page's items, and never beside the item or another copy of it. If the
  /// page cannot be read, nothing is copied. The item is taken as it is when
  /// the user asks; copies then run one at a time, so a second one sees the
  /// first already queued.
  Future<PageCopyResult> copyPlacedWidgetToAdjacentPage({
    required String widgetId,
    required PageTransitionDirection direction,
  }) async {
    if (widgetId.isEmpty || !_storeOwnsPages) return PageCopyResult.unavailable;
    final element = _cloudElementOnScreen(widgetId);
    if (element == null) return PageCopyResult.unavailable;
    final root = pageCopyRoot(widgetId);
    final copyId = newPageCopyId(widgetId);
    return _copyThroughStore(
      direction,
      holdsIt: (page) => page.elements.any(
        (row) => row is store.LiveElement && pageCopyRoot(row.publicId) == root,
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
        payload: decodeElementPayload(
          cloudElementPayload(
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
        ),
        sortIndex: sortIndex,
      );

  /// The pages next to the one on screen that the lineups [linkIds] can be
  /// copied to, as for a placed item. Only the page on screen is read, so
  /// whether a neighbour already has one of them waits for the copy.
  List<PageTransitionDirection> copyDirectionsForLineUps(
    Set<String> linkIds,
  ) {
    if (linkIds.isEmpty) return const [];
    return _storeOwnsPages && _currentStrategyCanEditPages()
        ? _storeCopyDirections()
        : const [];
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
        op: (pageId, sortIndex) => LineupGroupAddOp(
          opId: const Uuid().v4(),
          lineupPublicId: group.publicId,
          pagePublicId: pageId,
          payload: decodeLineupGroupPayload(group.payload),
          sortIndex: sortIndex,
        ),
      );
    }
    return PageCopyResult.unavailable;
  }

  static Iterable<String> _linkIdsIn(Map<String, Object?> data) => [
        for (final link in data['links'] as List? ?? const [])
          if (link is Map && link['id'] is String) link['id'] as String,
      ];

  static bool _hasAnyOf(Iterable<String> links, LineUpGraph lineUps) {
    final roots = {for (final link in lineUps.links) pageCopyRoot(link.id)};
    return links.any((id) => roots.contains(pageCopyRoot(id)));
  }

  /// Adds a copy of the page on screen after it, and turns to it. In the
  /// cloud the server makes the copy (convex/lib/contentCopy.ts); what the
  /// copy may lack, or that it hasn't landed yet, is returned for the
  /// caller to say. When the server can't make it (offline, the page on
  /// screen not on the server yet, or no answer in [cloudPageAddWait] for
  /// an add that never left), this computer copies the page as drawn, and
  /// the new page opens and takes edits before its add lands (see
  /// page_made_here.dart).
  bool get _storeOwnsPages => ref.container.read(storeOwnedOpenProvider);

  StrategyCapabilities get _storeCapabilities =>
      ref.container.read(currentStrategyCapabilitiesProvider);

  Future<void> reorderPage(int oldIndex, int newIndex) async {
    final drawn = ref.read(drawnCloudPagesProvider)?.pages;
    if (!_storeOwnsPages ||
        !_storeCapabilities.canReorderPages ||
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

  /// What this call did to the page. A cloud page it deleted sits in the
  /// server's trash, restorable for 30 days. A page someone else deleted
  /// first lands as a no-op, PageNotDeleted: this call did not delete it.
  Future<PageDeleteAnswer> deletePage(String pageId) async {
    final owned = _storeOwnsPages;
    if (_editGate((can) => owned ? can.canDeletePage : can.canEditPages)
        case final EditRefused why) {
      return PageDeleteRefused(why);
    }
    if (!owned) return const PageNotDeleted();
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
        case QueuedForServer() || NothingToHandOver():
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

  Future<NewPageGaps> addPage([String? name]) async {
    const none = (unsavedEdits: false, waitingForCloud: false, notSaved: false);
    if (!_storeOwnsPages || !_storeCapabilities.canAddPage) return none;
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
        QueuedForServer() || NothingToHandOver() => false,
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

  bool _cloudCannotAnswer() =>
      state.source != StrategySource.cloud ||
      ref.read(cloudOfflineProvider) ||
      !ref.read(convexConnectionSnapshotProvider);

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
    return _editGate((can) => can.canEditPages);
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
    if (!const LocalLibrary().holdsStrategy(id)) return const Missing();

    var missing = false;
    return _open(id, StrategySource.local, (opening) async {
      final newStrat =
          await opening.wait(const LocalLibrary().readStrategy(id));
      if (newStrat == null) {
        missing = true;
        return false;
      }
      if (!kIsWeb) {
        await opening.wait(deleteImagesNothingUses(
          newStrat,
          ref.read(placedImageProvider.notifier).deleteUnusedImages,
        ));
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
      await opening.wait(openOnOps(ref, migratedStrategy, pageId, opening));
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
    }).then<LocalOpenChange>((opened) => missing ? const Missing() : opened);
  }

  StrategySettings newStrategySettings() =>
      ref.read(strategyLibraryActionsProvider).newStrategySettings();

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
  }) =>
      ref.read(strategyLibraryActionsProvider).createNewStrategy(
            map: map,
            name: name,
            local: local,
          );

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
    return ref.read(strategyLibraryActionsProvider).renameLibraryStrategy(
          strategyID,
          newName,
          source: resolvedSource,
          isOpenCloudStrategy: () =>
              state.strategyId == strategyID &&
              state.source == StrategySource.cloud,
          onRenamed: (name) {
            if (state.strategyId == strategyID) {
              state = state.copyWith(strategyName: name);
            }
          },
        );
  }

  Future<void> duplicateStrategy(
    String strategyID, {
    StrategySource? source,
  }) =>
      ref.read(strategyLibraryActionsProvider).duplicateStrategy(
            strategyID,
            source: source ?? _resolveLibraryMutationSource(),
          );

  Future<CloudLibraryActionResult> deleteStrategy(
    String strategyID, {
    StrategySource? source,
  }) =>
      ref.read(strategyLibraryActionsProvider).deleteStrategy(
            strategyID,
            source: source ?? _resolveLibraryMutationSource(),
            onDeletedCloud: forgetDeletedCloudStrategy,
            onDeletedLocal: forgetDeletedLocalStrategy,
          );

  /// Removes what a deleted local strategy kept beside its record: its pin
  /// and its image files.
  Future<void> forgetDeletedLocalStrategy(String strategyID) => ref
      .read(strategyLibraryActionsProvider)
      .forgetDeletedLocalStrategy(strategyID);

  /// Lets go of what this device keeps for a cloud strategy the server has
  /// deleted.
  Future<void> forgetDeletedCloudStrategy(String strategyID) => ref
      .read(strategyLibraryActionsProvider)
      .forgetDeletedCloudStrategy(strategyID);

  CanvasOf? _canvasOf(String strategyId, String? pageId) =>
      switch (readCanvas(ref, strategyId, pageId)) {
        final CanvasOf shown => shown,
        CanvasNotShown() => null,
      };

  /// Copies current [strategySettingsProvider] marker sizes to every page in
  /// the open strategy.
  Future<void> applyMarkerSizesToAllPages() async {
    if (state.strategyName == null) return;

    final target = _canvasOnScreen()?.settings;
    if (target == null) return;
    if (!_storeOwnsPages || !_storeCapabilities.canChangeEveryPage) return;
    _toldOfEveryPage(
      await ref.read(storePageStructureProvider).markerSizesOfEveryPage(
            agentSize: target.agentSize,
            abilitySize: target.abilitySize,
            except: ref.read(strategyPageSessionProvider).activePageId,
          ),
    );
  }

  /// Flips the side the map is drawn from. Placements are stored
  /// attack-canonical, so the only thing that changes is each page's side.
  /// With [allPages] every page takes the active page's new side; otherwise
  /// only the active page changes and the strategy may become mixed.
  /// Flips the side of the active page, or of every page when [allPages].
  ///
  /// The active page's side lives in [mapProvider] and is saved with the
  /// page's other edits. The other pages are flipped in the store.
  Future<void> switchSide({required bool allPages, bool? toAttack}) async {
    final shown = _canvasOnScreen();
    if (shown == null || !_currentStrategyCanEditPages()) return;
    final isAttack = toAttack ?? !shown.isAttack;
    ref.read(mapProvider.notifier).setAttack(isAttack);
    setUnsaved();
    final strategyId = state.strategyId;
    if (!allPages || strategyId == null) return;
    final activeId = ref.read(strategyPageSessionProvider).activePageId;

    if (!_storeOwnsPages || !_storeCapabilities.canChangeEveryPage) return;
    _toldOfEveryPage(
      await ref
          .read(storePageStructureProvider)
          .sideOfEveryPage(isAttack, except: activeId),
    );
  }

  Future<void> applyNeutralTeamColorsToAllPages(bool value) async {
    if (state.strategyName == null) return;
    if (!_storeOwnsPages || !_storeCapabilities.canChangeEveryPage) return;
    _toldOfEveryPage(
      await ref.read(storePageStructureProvider).neutralColoursOfEveryPage(
            value,
            except: ref.read(strategyPageSessionProvider).activePageId,
          ),
    );
  }

  Future<CloudLibraryActionResult> moveToFolder({
    required String strategyID,
    required String? parentID,
    StrategySource? source,
  }) =>
      ref.read(strategyLibraryActionsProvider).moveToFolder(
            strategyID: strategyID,
            parentID: parentID,
            source: source ?? _resolveLibraryMutationSource(),
          );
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
