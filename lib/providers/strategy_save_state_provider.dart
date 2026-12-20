import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_source.dart';

class StrategySaveState {
  const StrategySaveState({
    required this.isDirty,
    required this.isSaving,
    required this.hasPendingCloudSync,
    required this.cloudSyncError,
    required this.hasPendingMediaSync,
    required this.mediaSyncErrorCount,
    required this.lastPersistedAt,
    this.storeOwned,
  });

  final bool isDirty;
  final bool isSaving;
  final bool hasPendingCloudSync;
  final String? cloudSyncError;
  final bool hasPendingMediaSync;
  final int mediaSyncErrorCount;
  final DateTime? lastPersistedAt;

  final StoreOwnedSave? storeOwned;

  bool get leavingLosesEdits =>
      (storeOwned?.canvasAheadOfStore ?? false) || draftAheadOfSaved;

  bool get draftAheadOfSaved => storeOwned?.draftAheadOfSaved ?? false;

  bool get unsaved => isDirty || draftAheadOfSaved;

  bool get canLeaveSafely =>
      !isDirty &&
      !isSaving &&
      !hasPendingCloudSync &&
      !hasPendingMediaSync &&
      cloudSyncError == null &&
      mediaSyncErrorCount == 0;

  StrategySaveState copyWith({
    bool? isDirty,
    bool? isSaving,
    bool? hasPendingCloudSync,
    String? cloudSyncError,
    bool? hasPendingMediaSync,
    int? mediaSyncErrorCount,
    bool clearCloudSyncError = false,
    DateTime? lastPersistedAt,
    StoreOwnedSave? storeOwned,
  }) {
    return StrategySaveState(
      isDirty: isDirty ?? this.isDirty,
      isSaving: isSaving ?? this.isSaving,
      hasPendingCloudSync: hasPendingCloudSync ?? this.hasPendingCloudSync,
      cloudSyncError:
          clearCloudSyncError ? null : (cloudSyncError ?? this.cloudSyncError),
      hasPendingMediaSync: hasPendingMediaSync ?? this.hasPendingMediaSync,
      mediaSyncErrorCount: mediaSyncErrorCount ?? this.mediaSyncErrorCount,
      lastPersistedAt: lastPersistedAt ?? this.lastPersistedAt,
      storeOwned: storeOwned ?? this.storeOwned,
    );
  }
}

final strategySaveStateProvider =
    NotifierProvider<StrategySaveStateNotifier, StrategySaveState>(
  StrategySaveStateNotifier.new,
);

bool closingTabLosesEdits(ProviderContainer container) {
  final saved = container.read(strategySaveStateProvider);
  if (saved.leavingLosesEdits) return true;
  return saved.storeOwned != null &&
      container.read(textDraftProvider).isNotEmpty;
}

class StrategySaveStateNotifier extends Notifier<StrategySaveState> {
  @override
  StrategySaveState build() {
    ref.listen<StrategyOpQueueState>(strategyOpQueueProvider, (previous, next) {
      final source = ref.read(strategyProvider).source;
      if (source != StrategySource.cloud) {
        return;
      }
      if (state.storeOwned != null) return;

      final hasPendingSync = _canvasHeld;
      state = state.copyWith(
        isSaving: false,
        hasPendingCloudSync: hasPendingSync,
        cloudSyncError: next.lastError,
        clearCloudSyncError: next.lastError == null,
        isDirty: hasPendingSync ? true : state.isDirty,
      );

      if (!hasPendingSync && next.lastError == null) {
        state = state.copyWith(
          isDirty: false,
          lastPersistedAt: DateTime.now(),
        );
      }
    });

    ref.listen<CloudMediaUploadQueueState>(cloudMediaUploadQueueProvider, (
      previous,
      next,
    ) {
      final source = ref.read(strategyProvider).source;
      if (source != StrategySource.cloud) {
        return;
      }

      final strategyId = ref.read(strategyProvider).strategyId;
      final strategyJobs = next.jobsForStrategy(strategyId);
      final failedJobs = strategyJobs.where((job) => job.isFailed).length;
      final hasPendingMedia = strategyJobs.isNotEmpty;
      if (state.storeOwned != null) {
        state = state.copyWith(
          hasPendingMediaSync: hasPendingMedia,
          mediaSyncErrorCount: failedJobs,
        );
        return;
      }
      final hasPendingCloudSync =
          state.hasPendingCloudSync || hasPendingMedia || _canvasHeld;
      state = state.copyWith(
        hasPendingMediaSync: hasPendingMedia,
        mediaSyncErrorCount: failedJobs,
        isDirty: hasPendingCloudSync ? true : state.isDirty,
      );

      if (!hasPendingCloudSync &&
          state.cloudSyncError == null &&
          failedJobs == 0) {
        state = state.copyWith(
          isDirty: false,
          lastPersistedAt: DateTime.now(),
        );
      }
    });

    return const StrategySaveState(
      isDirty: false,
      isSaving: false,
      hasPendingCloudSync: false,
      cloudSyncError: null,
      hasPendingMediaSync: false,
      mediaSyncErrorCount: 0,
      lastPersistedAt: null,
    );
  }

  bool get leavingLosesEdits => state.leavingLosesEdits;

  void reset() {
    _canvasHeld = false;
    state = const StrategySaveState(
      isDirty: false,
      isSaving: false,
      hasPendingCloudSync: false,
      cloudSyncError: null,
      hasPendingMediaSync: false,
      mediaSyncErrorCount: 0,
      lastPersistedAt: null,
    );
  }

  /// Counts edits marked unsaved. A save reads this before it snapshots the
  /// canvas, and passes it to [markPersisted].
  int get dirtyMarks => _dirtyMarks;
  int _dirtyMarks = 0;

  void markDirty() {
    _dirtyMarks++;
    state = state.copyWith(
      isDirty: true,
      clearCloudSyncError: true,
      storeOwned: state.storeOwned?.copyWith(canvasAheadOfStore: true),
    );
  }

  void beginStoreOwned() {
    state = state.copyWith(
      storeOwned: StoreOwnedSave(
        canvasAheadOfStore: state.isDirty,
        storeAheadOfServer: const StoreUnverified(),
      ),
    );
  }

  void noteDraftAhead(bool ahead) {
    final owned = state.storeOwned;
    if (owned == null || owned.draftAheadOfSaved == ahead) return;
    state = state.copyWith(
      storeOwned: owned.copyWith(draftAheadOfSaved: ahead),
    );
  }

  void noteStoreAheadOfServer(StoreAheadOfServer ahead) {
    final owned = state.storeOwned;
    if (owned == null) return;
    state = state.copyWith(
      storeOwned: owned.copyWith(storeAheadOfServer: ahead),
    );
  }

  void noteStoreHoldsCanvas({required int marksBefore}) {
    final owned = state.storeOwned;
    if (owned == null) return;
    _canvasHeld = false;
    final editedSince = _dirtyMarks != marksBefore;
    state = state.copyWith(
      isDirty: editedSince,
      lastPersistedAt: editedSince ? null : DateTime.now(),
      storeOwned: owned.copyWith(canvasAheadOfStore: editedSince),
    );
  }

  /// Whether the canvas holds edits it could not hand to the op queue (see
  /// StrategyPageSource.flushCurrentPage). They are on screen only, so the
  /// strategy stays unsaved and pending, whatever the queue holds, until a
  /// handover works.
  bool get canvasHeld => _canvasHeld;
  bool _canvasHeld = false;

  /// Records how a handover that started when [dirtyMarks] was
  /// [marksBefore] ended.
  ///
  /// The queue can empty while a handover waits and clear the unsaved mark,
  /// so a hold puts it back.
  ///
  /// One that ends a hold may queue nothing, and then no queue change comes
  /// to settle the mark the hold kept, so it is settled here, unless
  /// something was marked unsaved since the handover looked.
  void noteCanvasHandover(PageHandover handover, {required int marksBefore}) {
    final wasHeld = _canvasHeld;
    _canvasHeld = handover is HeldOnCanvas || handover is NothingShown;
    if (_canvasHeld && (!state.isDirty || !state.hasPendingCloudSync)) {
      state = state.copyWith(isDirty: true, hasPendingCloudSync: true);
    }
    if (wasHeld && !_canvasHeld && _dirtyMarks == marksBefore) {
      clearStaleCloudMark();
    }
  }

  void markSaving(bool value) {
    state = state.copyWith(isSaving: value);
  }

  void setPendingCloudSync(bool value) {
    state = state.copyWith(hasPendingCloudSync: value);
  }

  void setCloudSyncError(String? error) {
    state = state.copyWith(
      cloudSyncError: error,
      clearCloudSyncError: error == null,
    );
  }

  /// Clears an unsaved mark no op stands behind. Edits to a page the server
  /// no longer has leave one: they produce no op, so the queue never changes
  /// to clear it. Callers have seen that the canvas holds nothing unsent,
  /// so it no longer counts as held, even while other work keeps the mark.
  void clearStaleCloudMark() {
    _canvasHeld = false;
    final queue = ref.read(strategyOpQueueProvider);
    if (!state.isDirty ||
        state.hasPendingMediaSync ||
        queue.lastError != null) {
      return;
    }
    state = state.copyWith(
      isDirty: false,
      isSaving: false,
      hasPendingCloudSync: false,
      clearCloudSyncError: true,
      lastPersistedAt: DateTime.now(),
    );
  }

  /// The library holds the canvas as of [dirtyMarksSaved]. An edit marked
  /// after that isn't in what was written, so it stays unsaved.
  void markPersisted({int? dirtyMarksSaved}) {
    final editedSince =
        dirtyMarksSaved != null && dirtyMarksSaved != _dirtyMarks;
    state = state.copyWith(
      isDirty: editedSince,
      isSaving: false,
      hasPendingCloudSync: false,
      hasPendingMediaSync: false,
      mediaSyncErrorCount: 0,
      clearCloudSyncError: true,
      lastPersistedAt: DateTime.now(),
    );
  }
}
