import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/pending_media_bytes_store.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/canvas_pictures.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_collab_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

class CloudMediaUploadQueueState {
  const CloudMediaUploadQueueState({
    required this.jobs,
    required this.isProcessing,
    this.loadIssues = const <DurableCloudMediaOutboxLoadIssue>[],
    this.durableLoaded = true,
    this.durabilityError,
  });

  final List<CloudMediaUploadJob> jobs;
  final bool isProcessing;
  final List<DurableCloudMediaOutboxLoadIssue> loadIssues;
  final bool durableLoaded;
  final String? durabilityError;

  bool get outboxIsReliable =>
      durableLoaded && loadIssues.isEmpty && durabilityError == null;

  List<CloudMediaUploadJob> jobsForStrategy(String? strategyPublicId) {
    if (strategyPublicId == null) {
      return const [];
    }
    return jobs
        .where((job) => job.strategyPublicId == strategyPublicId)
        .toList(growable: false);
  }

  int pendingCountForStrategy(String? strategyPublicId) {
    return jobsForStrategy(strategyPublicId).length;
  }

  int errorCountForStrategy(String? strategyPublicId) {
    return jobsForStrategy(strategyPublicId)
        .where((job) => job.isFailed)
        .length;
  }

  CloudMediaUploadQueueState copyWith({
    List<CloudMediaUploadJob>? jobs,
    bool? isProcessing,
    String? durabilityError,
    bool clearDurabilityError = false,
  }) {
    return CloudMediaUploadQueueState(
      jobs: jobs ?? this.jobs,
      isProcessing: isProcessing ?? this.isProcessing,
      loadIssues: loadIssues,
      durableLoaded: durableLoaded,
      durabilityError: clearDurabilityError
          ? null
          : (durabilityError ?? this.durabilityError),
    );
  }
}

class _UploadProgressToastState {
  const _UploadProgressToastState({
    required this.message,
    required this.progress,
    required this.isComplete,
  });

  final String message;
  final double progress;
  final bool isComplete;
}

final cloudMediaUploadQueueProvider =
    NotifierProvider<CloudMediaUploadQueueNotifier, CloudMediaUploadQueueState>(
  CloudMediaUploadQueueNotifier.new,
);

/// Which of the images asked about a strategy's content shows on the
/// server, pages in its trash included (their images are wanted while the
/// page can be restored), or null while the server cannot tell. Asked before
/// a pending upload is dropped as no longer wanted.
typedef CloudMediaReferenceLoader = Future<Set<String>?> Function(
  String strategyPublicId,
  Iterable<String> assetPublicIds,
);

final cloudMediaReferenceLoaderProvider = Provider<CloudMediaReferenceLoader>(
  (ref) => ref.watch(convexStrategyRepositoryProvider).fetchReferencedAssetIds,
);

typedef StorePicturesReader = Future<PicturesHeld> Function(
  String strategyPublicId,
  Set<String> pictureIds,
);

final storePicturesHeldProvider = Provider<StorePicturesReader>(
  (ref) => (strategyPublicId, pictureIds) async {
    if (ref.read(cloudSenderProvider) case final sender?) {
      return picturesHeld(sender.store.store, strategyPublicId, pictureIds);
    }
    return switch (ref.read(cloudStoreSwitchProvider)) {
      CloudStoreOff() => PicturesHeld.nothing,
      CloudStoreSend() => PicturesHeld.unknown,
    };
  },
);

final cloudMediaAccountIdProvider = Provider<String?>(
  (ref) => ref.watch(authProvider.select((state) => state.user?.id)),
);

enum UploadsDiscarded { allRemoved, someKept, removalFailed }

enum _MediaOutboxMutation { write, remove }

final class CloudMediaDeadlines {
  const CloudMediaDeadlines({
    this.answer = const Duration(seconds: 30),
    this.uploadBytesPerSecond = 16 * 1024,
  });

  final Duration answer;
  final int uploadBytesPerSecond;

  Duration upload(int byteSize) =>
      answer + Duration(milliseconds: byteSize * 1000 ~/ uploadBytesPerSecond);
}

enum _Stop { stalled, stopped }

final class _Attempt {
  _Attempt(this.job);

  final CloudMediaUploadJob job;
  final _stopped = Completer<_Stop>();
  _Stop? stop;
  bool _answered = false;

  Future<_Stop> get stopped => _stopped.future;

  void halt(_Stop why) {
    if (_answered || stop != null) return;
    stop = why;
    _stopped.complete(why);
  }

  void answered() => _answered = true;
}

sealed class _Reply<T> {
  const _Reply();
}

final class _Answer<T> extends _Reply<T> {
  const _Answer(this.value);
  final T value;
}

sealed class _Unanswered<T> extends _Reply<T> {
  const _Unanswered();
}

final class _Refused<T> extends _Unanswered<T> {
  const _Refused(this.step, this.error, this.stackTrace);
  final String step;
  final Object error;
  final StackTrace stackTrace;
}

final class _NoAnswer<T> extends _Unanswered<T> {
  const _NoAnswer(this.step, this.within, this.stop);
  final String step;
  final Duration within;
  final _Stop stop;
}

final class _OutboxNotSaved extends StateError {
  _OutboxNotSaved(Object cause)
      : super('The media outbox could not save: $cause');
}

sealed class _Outcome {
  const _Outcome();
}

final class _Uploaded extends _Outcome {
  const _Uploaded(this.media);
  final UploadedMedia media;
}

final class _Attached extends _Outcome {
  const _Attached();
}

final class _Failed extends _Outcome {
  const _Failed(this.why, {this.media});
  final String why;
  final UploadedMedia? media;
}

final class _Unreferenced extends _Outcome {
  const _Unreferenced();
}

final class _AlreadyServed extends _Outcome {
  const _AlreadyServed();
}

final class _StrategyGone extends _Outcome {
  const _StrategyGone();
}

final class _Stopped extends _Outcome {
  const _Stopped();
}

class CloudMediaUploadQueueNotifier
    extends Notifier<CloudMediaUploadQueueState> {
  CloudMediaUploadQueueNotifier({this.deadlines = const CloudMediaDeadlines()});

  static const Duration _blockedRetryDelay = Duration(seconds: 30);
  final CloudMediaDeadlines deadlines;
  _Attempt? _attempt;
  Timer? _retryTimer;
  Timer? _uploadCompletionDismissTimer;
  ToastificationItem? _uploadProgressToast;
  ValueNotifier<_UploadProgressToastState>? _uploadProgressToastState;
  int _uploadProgressTotalJobs = 0;
  final Map<String, int> _uploadBytesSentByJob = {};
  final Map<String, int> _uploadBytesTotalByJob = {};
  final Set<String> _uploadCompletingJobs = {};
  final Set<String> _uploadCompletedJobs = {};
  final Map<String, CloudMediaUploadJob> _jobsByStorageKey = {};
  final Set<String> _leftByAnEarlierRun = {};
  final Map<String, _OwedDiscard> _discardOwed = {};
  final Map<String, ({int asks, DateTime next})> _askWaits = {};
  final Set<String> _refusedForAccess = {};
  final Map<String, _MediaOutboxMutation> _unverifiedByStorageKey = {};

  /// Jobs that wait, not uploading, until a check finds whether anything
  /// still references their image; if nothing does, they go with their
  /// bytes. See [recheckAfterDiscardedWork] and [_settleReferenceChecks].
  /// Held in memory only, so every job restored at launch with a durable
  /// reference starts marked: the work that referenced it may have been
  /// discarded before a restart. Restored staged jobs have their own check.
  final Set<String> _referenceCheckDue = {};
  Future<void>? _settling;
  Future<void> _writeTail = Future<void>.value();
  bool _disposed = false;
  late DurableCloudMediaOutboxStore _store;

  ConvexStrategyRepository get _repo =>
      ref.read(convexStrategyRepositoryProvider);

  @override
  CloudMediaUploadQueueState build() {
    _store = ref.read(durableCloudMediaOutboxStoreProvider);
    final loaded = _store.load();
    _jobsByStorageKey.addEntries(
      loaded.jobs.map(
        (job) => MapEntry(durableCloudMediaOutboxStorageKey(job), job),
      ),
    );
    _leftByAnEarlierRun.addAll(
      loaded.jobs
          .where((job) => !job.referenceDurable)
          .map(durableCloudMediaOutboxStorageKey),
    );
    _referenceCheckDue.addAll(
      loaded.jobs
          .where((job) => job.referenceDurable)
          .map(durableCloudMediaOutboxStorageKey),
    );
    // Unreadable records might name bytes, so only a clean load can prove
    // that stored bytes belong to no job of any account.
    if (loaded.issues.isEmpty) {
      final jobKeys = {
        for (final job in loaded.jobs) pendingMediaStorageKey(_bytesKey(job)),
      };
      unawaited(_pruneAbandonedMediaBytes(jobKeys));
    }
    ref.onDispose(() {
      _disposed = true;
      _attempt?.halt(_Stop.stopped);
      _retryTimer?.cancel();
      _uploadCompletionDismissTimer?.cancel();
      final toast = _uploadProgressToast;
      if (toast != null) {
        Settings.dismissToast(toast, showRemoveAnimation: false);
      }
      // Not disposed: see _resetUploadToastState.
    });

    ref.listen<AppAuthState>(authProvider, (previous, next) {
      final becameReady =
          !(previous?.isConvexUserReady ?? false) && next.isConvexUserReady;
      final authRecovered = (previous?.hasActiveAuthIncident ?? false) &&
          !next.hasActiveAuthIncident;
      if (becameReady || authRecovered) {
        retryNow(ignoreBackoff: true);
      }
    });

    ref.listen<String?>(cloudMediaAccountIdProvider, (previous, next) {
      if (previous == next) return;
      if (_attempt case final attempt? when attempt.job.accountId != next) {
        attempt.halt(_Stop.stopped);
      }
      _refreshState();
      if (next != null && next.isNotEmpty) {
        retryNow(ignoreBackoff: true);
      }
    });

    ref.listen<AsyncValue<bool>>(convexConnectionProvider, (previous, next) {
      if (next.valueOrNull == false) _attempt?.halt(_Stop.stopped);
      final reconnected =
          previous?.valueOrNull != true && next.valueOrNull == true;
      if (reconnected) {
        retryNow(ignoreBackoff: true);
      }
    });

    if (_jobsByStorageKey.isNotEmpty) {
      scheduleMicrotask(() {
        if (!_disposed) retryNow(ignoreBackoff: true);
      });
    }

    return CloudMediaUploadQueueState(
      jobs: _readJobs(),
      isProcessing: false,
      loadIssues: loaded.issues,
      durableLoaded: true,
    );
  }

  Future<void> enqueuePlacedImageUpload({
    required String imagePublicId,
    String? strategyPublicId,
    String? fileExtension,
    String? mimeType,
    int? width,
    int? height,
  }) async {
    final strategyState = ref.read(strategyProvider);
    final resolvedStrategyId = strategyPublicId ?? strategyState.strategyId;
    if (strategyState.source != StrategySource.cloud ||
        resolvedStrategyId == null) {
      _logMedia(
        'enqueue.skipped image=$imagePublicId '
        'strategy=$resolvedStrategyId '
        'source=${strategyState.source?.name ?? 'unknown'}',
      );
      return;
    }

    final accountId = _requireActiveAccountId();
    final normalizedExtension = normalizeImageExtension(fileExtension ?? '');
    await _upsertJob(
      CloudMediaUploadJob(
        jobId: imagePublicId,
        accountId: accountId,
        strategyPublicId: resolvedStrategyId,
        assetPublicId: imagePublicId,
        fileExtension: normalizedExtension,
        mimeType: mimeType ?? mimeTypeForImageExtension(normalizedExtension),
        width: width,
        height: height,
        referenceDurable: false,
        updatedAt: clock.now(),
      ),
    );
    _logMedia(
      'enqueue.placed_image_staged ${_describeJob(_getJob(imagePublicId))}',
    );
  }

  /// Queues an image whose bytes are already on this device: its file, or
  /// its pending bytes where images are not files.
  Future<void> enqueueJobForLocalBytes({
    required String strategyPublicId,
    required String assetPublicId,
    required String fileExtension,
    String? mimeType,
    int? width,
    int? height,
  }) async {
    final accountId = _requireActiveAccountId();
    final normalizedExtension = normalizeImageExtension(fileExtension);
    await _upsertJob(
      CloudMediaUploadJob(
        jobId: assetPublicId,
        accountId: accountId,
        strategyPublicId: strategyPublicId,
        assetPublicId: assetPublicId,
        fileExtension: normalizedExtension,
        mimeType: mimeType ?? mimeTypeForImageExtension(normalizedExtension),
        width: width,
        height: height,
        referenceDurable: false,
        updatedAt: clock.now(),
      ),
    );
    _logMedia('enqueue.local_bytes ${_describeJob(_getJob(assetPublicId))}');
    retryNow(ignoreBackoff: true);
  }

  /// Queues the images of a strategy moved from this device, once the
  /// content that shows them has landed. Their files are already in the
  /// cloud strategy's image folder.
  Future<void> enqueueMovedImages({
    required String strategyPublicId,
    required Iterable<({String assetPublicId, String fileExtension})> images,
  }) async {
    final accountId = _requireActiveAccountId();
    await _upsertJobsAtomically([
      for (final image in images)
        CloudMediaUploadJob(
          jobId: image.assetPublicId,
          accountId: accountId,
          strategyPublicId: strategyPublicId,
          assetPublicId: image.assetPublicId,
          fileExtension: normalizeImageExtension(image.fileExtension),
          mimeType: mimeTypeForImageExtension(image.fileExtension),
          referenceDurable: true,
          updatedAt: clock.now(),
        ),
    ]);
    await retryNow(ignoreBackoff: true);
  }

  Future<void> enqueueLineupMediaJobs({
    required String strategyPublicId,
    required Iterable<SimpleImageData> images,
  }) async {
    final accountId = _requireActiveAccountId();
    final imageList = images.toList(growable: false);
    final jobs = <CloudMediaUploadJob>[
      for (final image in imageList)
        CloudMediaUploadJob(
          jobId: image.id,
          accountId: accountId,
          strategyPublicId: strategyPublicId,
          assetPublicId: image.id,
          fileExtension: normalizeImageExtension(image.fileExtension),
          mimeType: mimeTypeForImageExtension(image.fileExtension),
          referenceDurable: false,
          updatedAt: clock.now(),
        ),
    ];
    await _upsertJobsAtomically(jobs);
    for (final image in imageList) {
      _logMedia('enqueue.lineup_image ${_describeJob(_getJob(image.id))}');
    }
  }

  Future<void> commitStagedMediaReferences({
    required String strategyPublicId,
    required Iterable<String> assetPublicIds,
  }) async {
    final accountId = _requireActiveAccountId();
    final requestedIds = assetPublicIds.toSet();
    final staged = _readJobs()
        .where(
          (job) =>
              job.accountId == accountId &&
              job.strategyPublicId == strategyPublicId &&
              requestedIds.contains(job.assetPublicId) &&
              !job.referenceDurable,
        )
        .toList(growable: false);
    if (staged.isEmpty) return;

    await ref
        .read(strategyProvider.notifier)
        .notifyCloudMutation(flushImmediately: false);
    final opQueueState = ref.read(strategyOpQueueProvider);
    if (!opQueueState.outboxIsReliable) {
      throw StateError(
        'The strategy reference could not be saved to the durable outbox.',
      );
    }
    final durableOps = ref.read(durableStrategyOutboxStoreProvider).load();
    if (durableOps.issues.isNotEmpty) {
      throw StateError(
        'The strategy reference outbox contains unreadable saved work.',
      );
    }
    final pendingOps = <StrategyOp>[
      for (final record in durableOps.records)
        if (record.accountId == accountId &&
            record.strategyPublicId == strategyPublicId) ...[
          record.pending.op,
          if (record.successorPending case final successor?) successor.op,
        ],
    ];
    final unqueued = staged
        .where(
          (job) => !pendingOps.any(
            (op) => _opReferencesAsset(op, job.assetPublicId),
          ),
        )
        .toList(growable: false);
    final inStore = await _storeHolds(strategyPublicId, unqueued);
    if (_disposed) return;
    final missingReferences = unqueued
        .where((job) => inStore.holds(job.assetPublicId) != true)
        .toList(growable: false);
    if (missingReferences.isNotEmpty) {
      Set<String>? serverReferences;
      if (ref.read(authProvider).isConvexUserReady &&
          ref.read(convexConnectionSnapshotProvider)) {
        try {
          serverReferences = await ref.read(cloudMediaReferenceLoaderProvider)(
            strategyPublicId,
            [for (final job in missingReferences) job.assetPublicId],
          );
        } catch (_) {
          serverReferences = null;
        }
      }
      if (serverReferences == null ||
          missingReferences.any(
            (job) => !serverReferences!.contains(job.assetPublicId),
          )) {
        _scheduleRetryForNextEligibleJob(
          minimumDelay: _blockedRetryDelay,
        );
        throw StateError(
          'The strategy reference was not admitted to the durable outbox.',
        );
      }
    }

    if (ref.read(cloudMediaAccountIdProvider) != accountId) {
      throw StateError('The active account changed before media was queued.');
    }

    for (final job in staged) {
      final promoted = job.copyWith(
        referenceDurable: true,
        updatedAt: clock.now(),
      );
      await _writeJobs(
        [promoted],
        () => _store.put(promoted),
        onlyIf: () => _isCurrent(job),
      );
    }
    _refreshState();
    await retryNow(ignoreBackoff: true);
  }

  Future<void> retryNow({bool ignoreBackoff = false}) async {
    if (_disposed) return;
    _retryTimer?.cancel();
    if (ignoreBackoff) {
      _askWaits.clear();
      _refusedForAccess.clear();
    }
    await _settleReferenceChecks();
    if (_disposed) return;
    await _reconcileStagedJobReferences();
    if (_disposed) return;
    _logMedia(
      'retry_now ignoreBackoff=$ignoreBackoff jobs=${_readJobs().length}',
    );
    unawaited(_processNextJob(ignoreBackoff: ignoreBackoff));
  }

  Future<void> setActiveStrategy(String? strategyPublicId) async {
    _refreshState();
    if (strategyPublicId != null) {
      await retryNow(ignoreBackoff: true);
    }
  }

  Future<void> reconcilePageMedia({
    required String strategyPublicId,
    required Iterable<PlacedImage> placedImages,
    required Map<String, RemoteImageAsset> assetsById,
  }) async {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) return;
    PendingMediaKey keyFor(String assetPublicId) => (
          accountId: accountId,
          strategyPublicId: strategyPublicId,
          assetPublicId: assetPublicId,
        );

    // By picture: a copy of an image shows its original's picture, which
    // is uploaded once, for the original.
    for (final image in placedImages) {
      final pictureId = image.pictureId;
      final asset = assetsById[pictureId];
      final hasActiveRemote =
          asset?.uploadStatus == 'active' && (asset?.url?.isNotEmpty ?? false);
      if (hasActiveRemote || _getJob(pictureId) != null) {
        continue;
      }

      final bytes = await _findMediaBytes(
        keyFor(pictureId),
        fileExtension: image.fileExtension ?? '',
      );
      if (bytes == null) {
        _logMedia(
          'reconcile.local_missing image=$pictureId '
          'strategy=$strategyPublicId status=${asset?.uploadStatus ?? 'none'}',
        );
        continue;
      }

      await enqueueJobForLocalBytes(
        strategyPublicId: strategyPublicId,
        assetPublicId: pictureId,
        fileExtension: image.fileExtension ?? '',
      );
    }

    // The page now paints these from the cloud. Bytes no job needs go now;
    // bytes whose upload is still attaching go when it lands.
    final pending = ref.read(pendingMediaBytesProvider.notifier);
    for (final asset in assetsById.values) {
      final servedFromCloud =
          asset.uploadStatus == 'active' && (asset.url?.isNotEmpty ?? false);
      final key = keyFor(asset.publicId);
      if (!servedFromCloud || pending.bytesFor(key) == null) continue;
      if (_getJob(asset.publicId) == null) {
        await _releaseMediaBytes(key);
      } else {
        pending.markServedFromCloud(key);
      }
    }
  }

  static PendingMediaKey _bytesKey(CloudMediaUploadJob job) => (
        accountId: job.accountId,
        strategyPublicId: job.strategyPublicId,
        assetPublicId: job.assetPublicId,
      );

  /// Where [key]'s bytes are on this device, or null when they are gone.
  /// Pending bytes (web) come first; otherwise the image file.
  Future<MediaBytesSource?> _findMediaBytes(
    PendingMediaKey key, {
    required String fileExtension,
  }) async {
    final pending = ref.read(pendingMediaBytesProvider.notifier).bytesFor(key);
    if (pending != null) return MemoryMediaBytes(pending);
    if (!ref.read(imageFilesOnDeviceProvider)) return null;
    if (!isSafeFileNameId(key.strategyPublicId) ||
        imageFileName(key.assetPublicId, fileExtension) == null) {
      return null;
    }
    final file = await PlacedImageProvider.getImageFile(
      strategyID: key.strategyPublicId,
      imageID: key.assetPublicId,
      fileExtension: fileExtension,
    );
    return await file.exists() ? FileMediaBytes(file.path) : null;
  }

  /// Drops the bytes held for [key], or when [attached] only their saved
  /// copy, so the editor keeps painting them until the cloud URL arrives.
  /// Image files are the strategy's own copy and stay.
  Future<void> _releaseMediaBytes(
    PendingMediaKey key, {
    bool attached = false,
  }) async {
    final pending = ref.read(pendingMediaBytesProvider.notifier);
    try {
      if (attached) {
        await pending.markAttached(key);
      } else {
        await pending.remove(key);
      }
    } catch (error, stackTrace) {
      // Costs browser storage only: a later launch prunes bytes no job
      // needs.
      AppErrorReporter.reportError(
        'Failed to release pending media bytes.',
        error: error,
        stackTrace: stackTrace,
        source: 'cloud_media.upload_queue',
        toastMessage: ref.read(l10nProvider).mediaUploadReleaseBytesFailed,
      );
    }
  }

  Future<void> _pruneAbandonedMediaBytes(Set<String> jobKeys) async {
    try {
      await ref.read(pendingMediaBytesProvider.notifier).pruneAbandoned(
            hasJob: (key) => jobKeys.contains(pendingMediaStorageKey(key)),
          );
    } catch (error, stackTrace) {
      AppErrorReporter.reportError(
        'Failed to prune pending media bytes.',
        error: error,
        stackTrace: stackTrace,
        source: 'cloud_media.upload_queue',
        toastMessage: ref.read(l10nProvider).mediaUploadPruneBytesFailed,
      );
    }
  }

  /// Unsaved work of [strategyPublicId] was discarded (a page the server
  /// deleted), so an image only it placed has nothing left to show it. Every
  /// upload of the strategy is checked before its next attempt, and goes if
  /// no queued change and no page on the server references its image.
  Future<void> recheckAfterDiscardedWork(String strategyPublicId) {
    _referenceCheckDue.addAll([
      for (final job in _readJobs())
        if (job.strategyPublicId == strategyPublicId)
          durableCloudMediaOutboxStorageKey(job),
    ]);
    return retryNow(ignoreBackoff: true);
  }

  /// Settles each pending reference check: a job whose image nothing
  /// references any more goes, with its bytes. One still referenced may
  /// upload. When it cannot be told, a job that could upload may (nothing
  /// the user made is lost that way), and a staged one keeps its check,
  /// which is its only way out. Needs the server, and waits while an upload
  /// runs (it may be one of these jobs, marked since it started). A removal
  /// that fails is reported and tried again later; the job keeps waiting
  /// and other jobs go on. One pass at a time, and every retry waits for
  /// it: two passes could decide the same job differently. A marked job
  /// never uploads, so no upload runs on a job a pass may delete.
  Future<void> _settleReferenceChecks() => _settling ??=
      _settleReferenceChecksOnce().whenComplete(() => _settling = null);

  Future<void> _settleReferenceChecksOnce() async {
    if (_referenceCheckDue.isEmpty ||
        state.isProcessing ||
        !ref.read(authProvider).isConvexUserReady ||
        !ref.read(convexConnectionSnapshotProvider)) {
      return;
    }
    for (final key in _referenceCheckDue.toList(growable: false)) {
      final job = _jobsByStorageKey[key];
      if (job == null) {
        _referenceCheckDue.remove(key);
        continue;
      }
      if (!_belongsToActiveAccount(job) || !_mayAsk(key)) continue;
      final bool? deleted;
      try {
        deleted = await _deleteJobWhenReferenceIsGone(job);
      } catch (_) {
        _askedWithoutAnswer(key);
        continue;
      }
      if (deleted == false || (deleted == null && job.referenceDurable)) {
        _referenceCheckDue.remove(key);
        _askWaits.remove(key);
      } else if (deleted == null) {
        _askedWithoutAnswer(key);
      }
    }
  }

  /// Drops the staged upload of [assetPublicId], with its bytes: the image
  /// it was queued for was never placed. A job saved work already
  /// references, or another account's, is left alone.
  Future<void> discardStagedUpload(String assetPublicId) async {
    final job = _getJob(assetPublicId);
    if (job == null || job.referenceDurable) return;
    if (!await _discardStaged(job) && identical(_getJob(job.jobId), job)) {
      _owe(durableCloudMediaOutboxStorageKey(job),
          _OwedDiscard.cancelledPlacement);
    }
  }

  Future<bool> _discardStaged(
    CloudMediaUploadJob job, {
    void Function(_Kept why)? kept,
  }) =>
      _deleteJob(
        job,
        when: (current) => identical(current, job) && _unreferenced(current),
        unlessTheStoreHolds: true,
        kept: kept,
      );

  Future<void> _finishOwedDiscards() async {
    for (final MapEntry(:key, value: owed)
        in _discardOwed.entries.toList(growable: false)) {
      final job = _jobsByStorageKey[key];
      if (job == null ||
          (owed == _OwedDiscard.cancelledPlacement && job.referenceDurable) ||
          _hasLocalReference(job) == true) {
        _discardOwed.remove(key);
        continue;
      }
      try {
        await _discardStaged(job, kept: (why) {
          if (why == _Kept.storeHolds) _discardOwed.remove(key);
        });
      } catch (_) {
        continue;
      }
      if (_disposed) return;
    }
  }

  /// Drops [accountId]'s uploads for [strategyPublicId] that no change on
  /// this device still places, with their bytes: the user just discarded
  /// the changes of a strategy that account lost. An upload a remaining
  /// change refers to stays. Nothing goes unless [accountId] is still the
  /// one signed in.
  Future<UploadsDiscarded> discardUnreferencedJobs(
    String strategyPublicId, {
    required String accountId,
  }) async {
    final jobs = _jobsByStorageKey.values
        .where((job) =>
            job.accountId == accountId &&
            job.strategyPublicId == strategyPublicId)
        .toList(growable: false);
    final owed = <String>{};
    try {
      for (final (index, job) in jobs.indexed) {
        final key = durableCloudMediaOutboxStorageKey(job);
        try {
          await _deleteJob(
            job,
            when: _unreferenced,
            unlessTheStoreHolds: true,
            kept: (why) {
              if (why == _Kept.storeCannotTell) owed.add(key);
            },
          );
        } catch (_) {
          owed.addAll(jobs.skip(index).map(durableCloudMediaOutboxStorageKey));
          rethrow;
        }
      }
      return jobs.any((job) => _jobsByStorageKey
              .containsKey(durableCloudMediaOutboxStorageKey(job)))
          ? UploadsDiscarded.someKept
          : UploadsDiscarded.allRemoved;
    } catch (_) {
      return UploadsDiscarded.removalFailed;
    } finally {
      for (final key in owed) {
        if (_jobsByStorageKey.containsKey(key)) {
          _owe(key, _OwedDiscard.discardedStrategy);
        }
      }
      _refreshState();
    }
  }

  Future<void> clearJobsForStrategy(String strategyPublicId) async {
    final jobs = _readJobs()
        .where((job) => job.strategyPublicId == strategyPublicId)
        .toList(growable: false);
    for (final job in jobs) {
      await _deleteJob(job, when: (_) => true);
    }
    _refreshState();
  }

  Future<void> _processNextJob({bool ignoreBackoff = false}) async {
    if (_attempt != null) return;

    final job = _nextRunnableJob(ignoreBackoff: ignoreBackoff);
    if (job == null) {
      _logMedia(
        'process.idle ignoreBackoff=$ignoreBackoff jobs=${_readJobs().length}',
      );
      _scheduleRetryForNextEligibleJob();
      return;
    }
    if (!_mayStart(job)) return;

    final attempt = _attempt = _Attempt(job);
    _refreshState();
    _logMedia('process.start ${_describeJob(job)}');
    var saved = true;
    try {
      final outcome = await switch (job.phase) {
        MediaWaitingToUpload() ||
        MediaUploadFailed(media: null) =>
          _upload(attempt),
        MediaUploaded(:final media) ||
        MediaUploadFailed(:final media?) =>
          _attach(attempt, media),
      };
      attempt.answered();
      await _settle(attempt, outcome);
    } on _OutboxNotSaved {
      saved = false;
    } finally {
      attempt.halt(_Stop.stopped);
      _attempt = null;
      _refreshState();
    }

    if (_disposed) return;
    _logMedia('process.finish saved=$saved jobs=${state.jobs.length}');
    if (!saved) {
      _scheduleRetryForNextEligibleJob(minimumDelay: _blockedRetryDelay);
      return;
    }
    if (_readJobs().isNotEmpty) {
      // Only bypass backoff for the initial user-triggered kick. Follow-up
      // attempts must honor retry timing so transient attach failures do not
      // hammer Convex in a tight loop.
      unawaited(_processNextJob(ignoreBackoff: false));
    }
  }

  bool _canUpload(CloudMediaUploadJob job) {
    final key = durableCloudMediaOutboxStorageKey(job);
    return (job.referenceDurable || _leftByAnEarlierRun.contains(key)) &&
        !_referenceCheckDue.contains(key) &&
        !_discardOwed.containsKey(key);
  }

  CloudMediaUploadJob? _nextRunnableJob({required bool ignoreBackoff}) {
    // A copy: _readJobs() may be the shared `const []` (signed out).
    final jobs = [..._readJobs()]
      ..sort((a, b) => switch ((a.referenceDurable, b.referenceDurable)) {
            (true, false) => -1,
            (false, true) => 1,
            _ => a.updatedAt.compareTo(b.updatedAt),
          });
    final now = clock.now();
    for (final job in jobs) {
      if (!_canUpload(job)) {
        continue;
      }
      if (ignoreBackoff || !_nextAttemptAt(job).isAfter(now)) {
        return job;
      }
    }
    return null;
  }

  bool _mayStart(CloudMediaUploadJob job) {
    if (!_belongsToActiveAccount(job)) {
      _logMedia('process.blocked account_mismatch ${_describeJob(job)}');
      return false;
    }
    final mode = ref.read(cloudCollabModeProvider);
    final auth = ref.read(authProvider);
    if (!mode.featureFlagEnabled || mode.forceLocalFallback) {
      _logMedia(
        'process.blocked featureFlag=${mode.featureFlagEnabled} '
        'forceLocalFallback=${mode.forceLocalFallback} ${_describeJob(job)}',
      );
      _scheduleRetryForNextEligibleJob(minimumDelay: _blockedRetryDelay);
      return false;
    }
    if (!auth.isAuthenticated ||
        !auth.isConvexUserReady ||
        auth.hasActiveAuthIncident ||
        !ref.read(convexConnectionSnapshotProvider)) {
      _logMedia(
        'process.blocked auth=${auth.isAuthenticated} '
        'userReady=${auth.isConvexUserReady} '
        'authIncident=${auth.hasActiveAuthIncident} '
        'connected=${ref.read(convexConnectionSnapshotProvider)} '
        '${_describeJob(job)}',
      );
      _scheduleRetryForNextEligibleJob(minimumDelay: _blockedRetryDelay);
      return false;
    }
    return true;
  }

  Future<_Reply<T>> _step<T>(
    _Attempt attempt,
    String step,
    Duration within,
    Future<T> Function() call,
  ) async {
    if (attempt.stop case final stop?) return _NoAnswer<T>(step, within, stop);
    final stall = Timer(within, () => attempt.halt(_Stop.stalled));
    try {
      return await Future.any<_Reply<T>>([
        Future.sync(call).then<_Reply<T>>(
          _Answer<T>.new,
          onError: (Object error, StackTrace stackTrace) =>
              _Refused<T>(step, error, stackTrace),
        ),
        attempt.stopped.then((stop) => _NoAnswer<T>(step, within, stop)),
      ]);
    } finally {
      stall.cancel();
    }
  }

  Future<_Outcome> _upload(_Attempt attempt) async {
    final job = attempt.job;
    _logMedia('upload.local_lookup ${_describeJob(job)}');
    final MediaBytesSource? bytes;
    switch (await _step(
      attempt,
      'reading the picture',
      deadlines.answer,
      () => _findMediaBytes(_bytesKey(job), fileExtension: job.fileExtension),
    )) {
      case _Answer(:final value):
        bytes = value;
      case final _Unanswered<MediaBytesSource?> unanswered:
        return _unansweredOutcome(attempt, unanswered);
    }
    if (bytes == null) return _whenBytesAreMissing(attempt);

    final int byteSize;
    switch (await _step(
      attempt,
      'reading the picture',
      deadlines.answer,
      bytes.length,
    )) {
      case _Answer(:final value):
        byteSize = value;
      case final _Unanswered<int> unanswered:
        return _unansweredOutcome(attempt, unanswered);
    }
    _setUploadByteProgress(job.jobId, sentBytes: 0, totalBytes: byteSize);

    _logMedia('upload.intent.request bytes=$byteSize ${_describeJob(job)}');
    final CloudImageUploadIntent intent;
    switch (await _step(
      attempt,
      'the upload URL',
      deadlines.answer,
      () => _repo.generateImageUploadUrl(
        strategyPublicId: job.strategyPublicId,
        assetPublicId: job.assetPublicId,
        mimeType: job.mimeType,
        fileExtension: job.fileExtension,
        byteSize: byteSize,
        width: job.width,
        height: job.height,
      ),
    )) {
      case _Answer(:final value):
        intent = value;
      case final _Unanswered<CloudImageUploadIntent> unanswered:
        return _unansweredOutcome(attempt, unanswered);
    }
    if (intent.uploadUrl.isEmpty) return const _Failed('Empty R2 upload URL');
    _logMedia(
      'upload.intent.received provider=${intent.provider} '
      'uploadId=${intent.uploadId} objectKey=${intent.objectKey} '
      'expiresAt=${intent.expiresAt.toIso8601String()} '
      'maxBytes=${intent.maxBytes} ${_describeJob(job)}',
    );
    if (intent.maxBytes > 0 && byteSize > intent.maxBytes) {
      return _Failed(
        'Image exceeds maximum upload size (${intent.maxBytes} bytes).',
      );
    }

    _logMedia('upload.put.start bytes=$byteSize ${_describeJob(job)}');
    final http.Response response;
    switch (await _step(
      attempt,
      'the upload',
      deadlines.upload(byteSize),
      () => _putBytesWithProgress(
        attempt: attempt,
        bytes: bytes!,
        uploadUrl: intent.uploadUrl,
        headers: intent.requiredHeaders,
        byteSize: byteSize,
      ),
    )) {
      case _Answer(:final value):
        response = value;
      case final _Unanswered<http.Response> unanswered:
        return _unansweredOutcome(attempt, unanswered);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _Failed(
          'Upload failed (${response.statusCode}): ${response.body}');
    }
    _logMedia(
      'upload.put.success status=${response.statusCode} '
      'etag=${response.headers['etag']} ${_describeJob(job)}',
    );
    return _Uploaded(R2UploadedMedia(
      uploadId: intent.uploadId,
      objectKey: intent.objectKey,
      etag: response.headers['etag'],
      byteSize: byteSize,
    ));
  }

  Future<_Outcome> _whenBytesAreMissing(_Attempt attempt) async {
    final job = attempt.job;
    _logMedia('upload.local_missing ${_describeJob(job)}');
    if (_pendingOpsReference(job) == false) {
      switch (await _step(
        attempt,
        'the reference check',
        deadlines.answer,
        () => ref.read(cloudMediaReferenceLoaderProvider)(
          job.strategyPublicId,
          [job.assetPublicId],
        ),
      )) {
        case _Answer(value: final references?)
            when !references.contains(job.assetPublicId):
          return const _Unreferenced();
        case _NoAnswer(stop: _Stop.stopped):
          return const _Stopped();
        case _:
      }
    }
    switch (await _step(
      attempt,
      'the served check',
      deadlines.answer,
      () => _repo.getImageAssetUrl(
        strategyPublicId: job.strategyPublicId,
        assetPublicId: job.assetPublicId,
      ),
    )) {
      case _Answer(value: final url?) when url.isNotEmpty:
        return const _AlreadyServed();
      case _NoAnswer(stop: _Stop.stopped):
        return const _Stopped();
      case _:
        return const _Failed('Local media file is missing.');
    }
  }

  Future<_Outcome> _attach(_Attempt attempt, UploadedMedia media) async {
    final job = attempt.job;
    _logMedia('attach.start ${_describeJob(job)}');
    Future<void> complete({
      String? provider,
      String? uploadId,
      String? objectKey,
      String? storageId,
      String? etag,
      int? byteSize,
    }) =>
        _repo.completeImageUpload(
          strategyPublicId: job.strategyPublicId,
          assetPublicId: job.assetPublicId,
          provider: provider,
          uploadId: uploadId,
          objectKey: objectKey,
          storageId: storageId,
          etag: etag,
          mimeType: job.mimeType,
          fileExtension: job.fileExtension,
          byteSize: byteSize,
          width: job.width,
          height: job.height,
        );
    switch (await _step(
      attempt,
      'attaching the picture',
      deadlines.answer,
      () => switch (media) {
        R2UploadedMedia() => complete(
            provider: 'r2',
            uploadId: media.uploadId,
            objectKey: media.objectKey,
            etag: media.etag,
            byteSize: media.byteSize,
          ),
        ConvexStoredMedia() => complete(storageId: media.storageId),
      },
    )) {
      case _Answer():
        return const _Attached();
      case final _Unanswered<void> unanswered:
        return _unansweredOutcome(attempt, unanswered, media: media);
    }
  }

  Future<_Outcome> _unansweredOutcome(
    _Attempt attempt,
    _Unanswered<Object?> unanswered, {
    UploadedMedia? media,
  }) async {
    switch (unanswered) {
      case _NoAnswer(stop: _Stop.stalled, :final step, :final within):
        return _Failed(
          'The upload stalled: no answer from $step in '
          '${within.inSeconds} s.',
          media: media,
        );
      case _NoAnswer():
        return const _Stopped();
      case _Refused(:final step, :final error, :final stackTrace):
        _reportMediaFailure(step, error, stackTrace, attempt.job);
        if (isTypedConvexNotFoundError(error) &&
            await _strategyIsGone(attempt)) {
          return const _StrategyGone();
        }
        if (isTypedConvexForbiddenError(error)) {
          _refusedForAccess.add(durableCloudMediaOutboxStorageKey(attempt.job));
        }
        return _Failed(
          '$error',
          media: isMissingImageUploadIntentError(error) ? null : media,
        );
    }
  }

  Future<bool> _strategyIsGone(_Attempt attempt) async => switch (await _step(
        attempt,
        'the strategy check',
        deadlines.answer,
        () => _repo.strategyIsDeleted(attempt.job.strategyPublicId),
      )) {
        _Answer(:final value) => value,
        _Unanswered() => false,
      };

  Future<void> _settle(_Attempt attempt, _Outcome outcome) async {
    final job = attempt.job;
    switch (outcome) {
      case _Stopped():
        _logMedia('attempt.stopped ${_describeJob(job)}');
      case _Uploaded(:final media):
        final uploaded = job.copyWith(
          phase: MediaUploaded(media),
          updatedAt: clock.now(),
        );
        final written = await _writeJobs(
          [uploaded],
          () => _store.put(uploaded),
          onlyIf: () => _owns(attempt),
        );
        if (!written) return;
        _markUploadCompleting(job.jobId);
        _logMedia('upload.pending_attach ${_describeJob(uploaded)}');
      case _Attached():
        if (!await _deleteJob(job,
            when: (_) => _owns(attempt), attached: true)) {
          return;
        }
        if (_uploadProgressToast != null) _markUploadComplete(job.jobId);
        _logMedia('attach.success image=${job.assetPublicId} '
            'strategy=${job.strategyPublicId}');
      case _Failed(:final why, :final media):
        await _recordFailure(attempt, why, media);
      case _Unreferenced():
        final removed = await _deleteJob(
          job,
          when: (current) => _owns(attempt) && _unreferenced(current),
          unlessTheStoreHolds: true,
          unlessTheCanvasNeeds: true,
        );
        if (removed) {
          _logMedia(
            'missing_source.removed_unreferenced job=${job.jobId} '
            'strategy=${job.strategyPublicId}',
          );
        } else {
          await _recordFailure(attempt, 'Local media file is missing.', null);
        }
      case _AlreadyServed():
        if (await _deleteJob(job, when: (_) => _owns(attempt))) {
          _logMedia('missing_source.served_by_server ${_describeJob(job)}');
        }
      case _StrategyGone():
        if (!_owns(attempt)) return;
        final count = _readJobs()
            .where(
                (pending) => pending.strategyPublicId == job.strategyPublicId)
            .length;
        AppErrorReporter.reportWarning(
          'Strategy ${job.strategyPublicId} was deleted on the server; dropped '
          '$count pending image upload(s) for it.',
          source: 'cloud_media.upload_queue',
        );
        await clearJobsForStrategy(job.strategyPublicId);
    }
  }

  bool _owns(_Attempt attempt) =>
      attempt.stop != _Stop.stopped && _isCurrent(attempt.job);

  bool _isCurrent(CloudMediaUploadJob job) =>
      identical(_getJob(job.jobId), job);

  Future<void> _recordFailure(
    _Attempt attempt,
    String why,
    UploadedMedia? media,
  ) async {
    final job = attempt.job;
    final failed = job.copyWith(
      phase: MediaUploadFailed(
        why: why,
        attempts: job.failedAttempts + 1,
        media: media,
      ),
      updatedAt: clock.now(),
    );
    final written = await _writeJobs(
      [failed],
      () => _store.put(failed),
      onlyIf: () => _owns(attempt),
    );
    if (!written) return;
    final showToast = job.failedAttempts == 0;
    _logMedia('job.failed showToast=$showToast ${_describeJob(failed)}');
    // The sync button explains a refusal of this build; Save cannot fix it.
    final upgradeRequired =
        ref.read(clientUpgradeRequiredProvider.notifier).noteError(why);
    if (showToast && !upgradeRequired) {
      Settings.showToast(
        message: ref.read(l10nProvider).mediaUploadFailedToast,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    }
    _scheduleRetryForNextEligibleJob();
  }

  /// Deletes [job] if nothing references its image any more. Returns true
  /// when it went, false when something still references the image, and
  /// null when that could not be told (offline, unreadable outbox, a failed
  /// read, the job changed meanwhile).
  Future<bool?> _deleteJobWhenReferenceIsGone(
    CloudMediaUploadJob job,
  ) async {
    final pendingReference = _pendingOpsReference(job);
    if (pendingReference != false)
      return pendingReference == null ? null : false;
    if (!ref.read(authProvider).isConvexUserReady ||
        !ref.read(convexConnectionSnapshotProvider)) {
      return null;
    }

    final Set<String>? serverReferences;
    try {
      serverReferences = await ref.read(cloudMediaReferenceLoaderProvider)(
        job.strategyPublicId,
        [job.assetPublicId],
      );
    } catch (error) {
      _logMedia(
        'missing_source.reference_check_deferred '
        'strategy=${job.strategyPublicId} error=$error',
      );
      return null;
    }
    final current = _getJob(job.jobId);
    if (serverReferences == null ||
        !_belongsToActiveAccount(job) ||
        current == null ||
        current.updatedAt != job.updatedAt) {
      return null;
    }
    if (serverReferences.contains(job.assetPublicId)) return false;

    final deleted = await _deleteJob(
      job,
      when: (current) => identical(current, job) && _unreferenced(current),
      unlessTheStoreHolds: true,
      unlessTheCanvasNeeds: true,
    );
    if (!deleted) return null;
    _refreshState();
    _logMedia(
      'missing_source.removed_unreferenced job=${job.jobId} '
      'strategy=${job.strategyPublicId}',
    );
    return true;
  }

  bool? _pendingOpsReference(CloudMediaUploadJob job) {
    final durableOps = ref.read(durableStrategyOutboxStoreProvider).load();
    if (durableOps.issues.isNotEmpty) return null;
    return durableOps.records.any(
      (record) =>
          record.accountId == job.accountId &&
          record.strategyPublicId == job.strategyPublicId &&
          (_opReferencesAsset(record.pending.op, job.assetPublicId) ||
              (record.successorPending != null &&
                  _opReferencesAsset(
                    record.successorPending!.op,
                    job.assetPublicId,
                  ))),
    );
  }

  Future<http.Response> _putBytesWithProgress({
    required _Attempt attempt,
    required MediaBytesSource bytes,
    required String uploadUrl,
    required Map<String, String> headers,
    required int byteSize,
  }) async {
    final job = attempt.job;
    final request = http.AbortableStreamedRequest(
      'PUT',
      Uri.parse(uploadUrl),
      abortTrigger: attempt.stopped,
    );
    request.headers.addAll(headers);
    if (!request.headers.containsKey('Content-Type')) {
      request.headers['Content-Type'] = job.mimeType;
    }
    request.contentLength = byteSize;

    final responseFuture = request.send();
    var sentBytes = 0;
    try {
      await for (final chunk in bytes.openRead()) {
        request.sink.add(chunk);
        sentBytes += chunk.length;
        _setUploadByteProgress(
          job.jobId,
          sentBytes: sentBytes,
          totalBytes: byteSize,
        );
      }
      if (sentBytes < byteSize) {
        _setUploadByteProgress(
          job.jobId,
          sentBytes: byteSize,
          totalBytes: byteSize,
        );
      }
      unawaited(request.sink.close().catchError((_) {}));
      final streamedResponse = await responseFuture;
      return http.Response.fromStream(streamedResponse);
    } catch (_) {
      unawaited(request.sink.close().catchError((_) {}));
      rethrow;
    }
  }

  DateTime _nextAttemptAt(CloudMediaUploadJob job) {
    final attempts = job.failedAttempts;
    if (attempts <= 0) {
      return job.updatedAt;
    }

    final waitsForAnEvent = _refusedForAccess.contains(
      durableCloudMediaOutboxStorageKey(job),
    );
    final cap = waitsForAnEvent ? _longestWait : const Duration(seconds: 300);
    final baseSeconds =
        5 * (1 << (attempts - 1).clamp(0, waitsForAnEvent ? 10 : 5));
    final cappedSeconds =
        baseSeconds > cap.inSeconds ? cap.inSeconds : baseSeconds;
    return job.updatedAt.add(Duration(seconds: cappedSeconds));
  }

  static const Duration _longestWait = Duration(hours: 1);

  bool _mayAsk(String key) => switch (_askWaits[key]) {
        null => true,
        (asks: _, :final next) => !clock.now().isBefore(next),
      };

  void _askedWithoutAnswer(String key) {
    final asks = (_askWaits[key]?.asks ?? 0) + 1;
    final seconds =
        _blockedRetryDelay.inSeconds * (1 << (asks - 1).clamp(0, 7));
    final wait = seconds > _longestWait.inSeconds
        ? _longestWait
        : Duration(seconds: seconds);
    _askWaits[key] = (asks: asks, next: clock.now().add(wait));
  }

  void _scheduleRetryForNextEligibleJob({Duration? minimumDelay}) {
    _retryTimer?.cancel();
    final allJobs = _readJobs();
    final jobs = allJobs.where(_canUpload).toList(growable: false);
    if (jobs.isEmpty) {
      if (allJobs.any((job) => !_canUpload(job))) {
        _retryTimer = Timer(
          minimumDelay ?? _blockedRetryDelay,
          () => unawaited(retryNow()),
        );
      }
      return;
    }

    final now = clock.now();
    DateTime? earliest;
    for (final job in jobs) {
      final candidate = _nextAttemptAt(job);
      if (earliest == null || candidate.isBefore(earliest)) {
        earliest = candidate;
      }
    }

    if (earliest == null) {
      return;
    }

    var delay =
        earliest.isAfter(now) ? earliest.difference(now) : Duration.zero;
    if (minimumDelay != null && delay < minimumDelay) {
      delay = minimumDelay;
    }
    if (jobs.length < allJobs.length && delay > _blockedRetryDelay) {
      delay = _blockedRetryDelay;
    }
    _logMedia(
        'retry.scheduled delayMs=${delay.inMilliseconds} jobs=${jobs.length}');
    _retryTimer = Timer(delay, () => unawaited(retryNow()));
  }

  Future<void> _reconcileStagedJobReferences() async {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) return;
    await _finishOwedDiscards();
    if (_disposed) return;
    final staged = _readJobs()
        .where(
          (job) => job.accountId == accountId && !job.referenceDurable,
        )
        .toList(growable: false);
    if (staged.isEmpty) return;

    final durableOps = ref.read(durableStrategyOutboxStoreProvider).load();
    final pendingOps =
        <({String accountId, String strategyPublicId, StrategyOp op})>[
      for (final record in durableOps.records) ...[
        (
          accountId: record.accountId,
          strategyPublicId: record.strategyPublicId,
          op: record.pending.op,
        ),
        if (record.successorPending case final successor?)
          (
            accountId: record.accountId,
            strategyPublicId: record.strategyPublicId,
            op: successor.op,
          ),
      ],
    ];
    final readyFromDurableOps = staged
        .where(
          (job) => pendingOps.any(
            (pending) =>
                pending.accountId == accountId &&
                pending.strategyPublicId == job.strategyPublicId &&
                _opReferencesAsset(pending.op, job.assetPublicId),
          ),
        )
        .toList(growable: false);
    for (final job in readyFromDurableOps) {
      if (ref.read(cloudMediaAccountIdProvider) != accountId) return;
      final promoted = job.copyWith(
        referenceDurable: true,
        updatedAt: clock.now(),
      );
      await _writeJobs(
        [promoted],
        () => _store.put(promoted),
        onlyIf: () => _isCurrent(job),
      );
    }

    final storeAnswers = <String, PicturesHeld>{};
    final notQueued = _readJobs()
        .where(
          (job) => job.accountId == accountId && !job.referenceDurable,
        )
        .toList(growable: false);
    for (final strategy in {
      for (final job in notQueued) job.strategyPublicId
    }) {
      storeAnswers[strategy] = await _storeHolds(strategy, [
        for (final job in notQueued)
          if (job.strategyPublicId == strategy) job,
      ]);
      if (_disposed) return;
    }
    for (final job in notQueued) {
      if (ref.read(cloudMediaAccountIdProvider) != accountId) return;
      if (storeAnswers[job.strategyPublicId]?.holds(job.assetPublicId) !=
          true) {
        continue;
      }
      final promoted = job.copyWith(
        referenceDurable: true,
        updatedAt: clock.now(),
      );
      await _writeJobs(
        [promoted],
        () => _store.put(promoted),
        onlyIf: () => _isCurrent(job),
      );
    }

    if (durableOps.issues.isNotEmpty) return;
    final unresolved = _readJobs()
        .where((job) =>
            !job.referenceDurable &&
            _mayAsk(durableCloudMediaOutboxStorageKey(job)))
        .toList(growable: false);
    if (unresolved.isEmpty ||
        !ref.read(authProvider).isConvexUserReady ||
        !ref.read(convexConnectionSnapshotProvider)) {
      return;
    }

    final byStrategy = <String, List<CloudMediaUploadJob>>{};
    for (final job in unresolved) {
      (byStrategy[job.strategyPublicId] ??= []).add(job);
    }
    for (final entry in byStrategy.entries) {
      final Set<String>? serverReferences;
      try {
        serverReferences = await ref.read(cloudMediaReferenceLoaderProvider)(
          entry.key,
          [for (final job in entry.value) job.assetPublicId],
        );
      } catch (error) {
        _logMedia(
          'reference_reconcile.deferred strategy=${entry.key} error=$error',
        );
        entry.value.map(durableCloudMediaOutboxStorageKey).forEach(
              _askedWithoutAnswer,
            );
        continue;
      }
      if (serverReferences == null) {
        entry.value.map(durableCloudMediaOutboxStorageKey).forEach(
              _askedWithoutAnswer,
            );
        continue;
      }

      if (ref.read(cloudMediaAccountIdProvider) != accountId) return;

      for (final job in entry.value) {
        if (ref.read(cloudMediaAccountIdProvider) != accountId) return;
        // Both jobs and op references may change while the server is read.
        // Never promote or delete using a stale copy of a media job.
        if (!identical(_getJob(job.jobId), job)) continue;
        final localReference = _hasLocalReference(job);
        if (!serverReferences.contains(job.assetPublicId) &&
            localReference != true) {
          _askedWithoutAnswer(durableCloudMediaOutboxStorageKey(job));
        }
        if (serverReferences.contains(job.assetPublicId) ||
            localReference == true) {
          final promoted = job.copyWith(
            referenceDurable: true,
            updatedAt: clock.now(),
          );
          await _writeJobs(
            [promoted],
            () => _store.put(promoted),
            onlyIf: () => _isCurrent(job),
          );
        }
      }
      _refreshState();
    }
  }

  Future<PicturesHeld> _storeHolds(
    String strategyPublicId,
    List<CloudMediaUploadJob> jobs,
  ) async {
    if (jobs.isEmpty) return PicturesHeld.nothing;
    try {
      final answer = await ref.read(storePicturesHeldProvider)(
        strategyPublicId,
        {for (final job in jobs) job.assetPublicId},
      );
      return _canvasAheadOn(strategyPublicId)
          ? PicturesHeld(answer.held, complete: false)
          : answer;
    } catch (error) {
      _logMedia('store_reference.unknown strategy=$strategyPublicId '
          'error=$error');
      return PicturesHeld.unknown;
    }
  }

  bool _canvasAheadOn(String strategyPublicId) {
    if (ref.read(cloudStoreSwitchProvider) is CloudStoreOff) return false;
    final open = ref.read(strategyProvider);
    if (!open.isOpen || open.strategyId != strategyPublicId) return false;
    final save = ref.container.read(strategySaveStateProvider);
    return save.storeOwned?.canvasAheadOfStore ?? save.isDirty;
  }

  bool _openCanvasNeeds(CloudMediaUploadJob job) {
    final open = ref.read(strategyProvider);
    if (!open.isOpen || open.strategyId != job.strategyPublicId) return false;
    return ref.read(cloudStoreSwitchProvider) is CloudStoreOff
        ? picturesOnCanvas(ref.read).contains(job.assetPublicId)
        : _canvasAheadOn(job.strategyPublicId);
  }

  bool _opReferencesAsset(StrategyOp op, String assetPublicId) {
    if (op is ElementAddOp) {
      return _pictureOf(op.elementPublicId, op.payload) == assetPublicId;
    }
    if (op is ElementPatchOp) {
      return _pictureOf(op.elementPublicId, op.payload) == assetPublicId;
    }
    if (op is LineupAddOp) {
      return _jsonContainsAssetId(op.payload, assetPublicId);
    }
    if (op is LineupPatchOp) {
      return _jsonContainsAssetId(op.payload, assetPublicId);
    }
    return false;
  }

  /// The picture an element op shows when it is an image: its payload's
  /// `assetId`, else the element's own id (see PlacedImage.pictureId).
  static String _pictureOf(String elementPublicId, CloudPayload? payload) {
    final assetId =
        payload == null ? null : cloudPayloadData(payload)['assetId'];
    return assetId is String && assetId.isNotEmpty ? assetId : elementPublicId;
  }

  bool _jsonContainsAssetId(Object? value, String assetPublicId) {
    if (value is Map) {
      if (value['id'] == assetPublicId) return true;
      return value.values.any(
        (child) => _jsonContainsAssetId(child, assetPublicId),
      );
    }
    if (value is Iterable) {
      return value.any(
        (child) => _jsonContainsAssetId(child, assetPublicId),
      );
    }
    return false;
  }

  Future<void> _upsertJob(CloudMediaUploadJob nextJob) async {
    await _putJob(_mergeJob(nextJob));
    _refreshState();
  }

  Future<void> _upsertJobsAtomically(
    Iterable<CloudMediaUploadJob> nextJobs,
  ) async {
    final mergedById = <String, CloudMediaUploadJob>{};
    for (final nextJob in nextJobs) {
      mergedById[nextJob.jobId] = _mergeJob(nextJob);
    }
    await _putJobsAtomically(mergedById.values);
    _refreshState();
  }

  CloudMediaUploadJob _mergeJob(CloudMediaUploadJob nextJob) {
    final existing =
        _jobsByStorageKey[durableCloudMediaOutboxStorageKey(nextJob)];
    if (existing == null) return nextJob;
    return existing.copyWith(
      strategyPublicId: nextJob.strategyPublicId,
      assetPublicId: nextJob.assetPublicId,
      fileExtension: nextJob.fileExtension,
      mimeType: nextJob.mimeType,
      width: nextJob.width,
      height: nextJob.height,
      phase: existing.isFailed ? nextJob.phase : existing.phase,
      referenceDurable: existing.isFailed
          ? nextJob.referenceDurable
          : existing.referenceDurable || nextJob.referenceDurable,
      updatedAt: clock.now(),
    );
  }

  List<CloudMediaUploadJob> _readJobs() {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) return const [];
    return _jobsByStorageKey.values
        .where((job) => job.accountId == accountId)
        .toList(growable: false);
  }

  CloudMediaUploadJob? _getJob(String jobId) {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) return null;
    final job = _jobsByStorageKey[durableCloudMediaOutboxStorageKeyFor(
      accountId: accountId,
      jobId: jobId,
    )];
    return job != null && _belongsToActiveAccount(job) ? job : null;
  }

  String _requireActiveAccountId() {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    if (accountId == null || accountId.isEmpty) {
      throw StateError(
        'Cloud media cannot be queued without an authenticated account.',
      );
    }
    return accountId;
  }

  bool _belongsToActiveAccount(CloudMediaUploadJob job) {
    final accountId = ref.read(cloudMediaAccountIdProvider);
    return accountId != null &&
        accountId.isNotEmpty &&
        job.accountId == accountId;
  }

  Future<void> _putJob(CloudMediaUploadJob job) async {
    await _writeJobs([job], () => _store.put(job));
  }

  Future<void> _putJobsAtomically(
    Iterable<CloudMediaUploadJob> jobs,
  ) async {
    final jobList = jobs.toList(growable: false);
    if (jobList.isEmpty) return;
    await _writeJobs(jobList, () => _store.putAll(jobList));
  }

  // Null means unreadable records or unverified writes prevent proving that
  // this asset is unreferenced. Include in-memory ops still being persisted.
  bool? _hasLocalReference(CloudMediaUploadJob job) {
    final durable = ref.read(durableStrategyOutboxStoreProvider).load();
    final queue = ref.read(strategyOpQueueProvider);
    if (durable.issues.isNotEmpty ||
        !queue.durableLoaded ||
        queue.hasDurabilityFailure) return null;
    final durableReference = durable.records.any((record) =>
        record.accountId == job.accountId &&
        record.strategyPublicId == job.strategyPublicId &&
        (_opReferencesAsset(record.pending.op, job.assetPublicId) ||
            (record.successorPending != null &&
                _opReferencesAsset(
                    record.successorPending!.op, job.assetPublicId))));
    if (durableReference) return true;
    final pendingReference = queue.accountId == job.accountId &&
        queue.strategyPublicId == job.strategyPublicId &&
        queue.pending.any(
            (pending) => _opReferencesAsset(pending.op, job.assetPublicId));
    return pendingReference ? null : false;
  }

  bool _unreferenced(CloudMediaUploadJob job) =>
      _belongsToActiveAccount(job) &&
      _unverifiedByStorageKey[durableCloudMediaOutboxStorageKey(job)] !=
          _MediaOutboxMutation.write &&
      _hasLocalReference(job) == false;

  Future<bool> _writeJobs(
    List<CloudMediaUploadJob> jobs,
    Future<void> Function() persist, {
    bool Function()? onlyIf,
  }) =>
      _serializeWrite(() async {
        if (onlyIf != null && !onlyIf()) return false;
        final keys = jobs.map(durableCloudMediaOutboxStorageKey).toSet();
        try {
          await persist();
          for (final job in jobs) {
            final key = durableCloudMediaOutboxStorageKey(job);
            _jobsByStorageKey[key] = job;
            if (job.referenceDurable) {
              _leftByAnEarlierRun.remove(key);
              if (_discardOwed[key] == _OwedDiscard.cancelledPlacement) {
                _discardOwed.remove(key);
              }
            }
          }
          for (final key in keys) {
            _unverifiedByStorageKey.remove(key);
          }
          _stopAttemptWhoseJobChanged();
          _refreshState();
          return true;
        } catch (error, stackTrace) {
          for (final key in keys) {
            _unverifiedByStorageKey[key] = _MediaOutboxMutation.write;
          }
          _recordDurabilityFailure(error, stackTrace);
          throw _OutboxNotSaved(error);
        }
      });

  Future<bool> _deleteJob(
    CloudMediaUploadJob job, {
    required bool Function(CloudMediaUploadJob current) when,
    bool attached = false,
    bool unlessTheStoreHolds = false,
    bool unlessTheCanvasNeeds = false,
    void Function(_Kept why)? kept,
  }) async {
    final key = durableCloudMediaOutboxStorageKey(job);
    final leftByAnEarlierRun = _leftByAnEarlierRun.contains(key);
    final removed = await _removeJobRecord(
      key,
      when,
      unlessTheStoreHolds: unlessTheStoreHolds,
      unlessTheCanvasNeeds: unlessTheCanvasNeeds,
      kept: kept,
    );
    if (removed == null) return false;
    if (unlessTheCanvasNeeds && _openCanvasNeeds(removed)) {
      await _writeJobs([removed], () => _store.put(removed));
      if (leftByAnEarlierRun) _leftByAnEarlierRun.add(key);
      _tryAgainSoon(removed);
      return false;
    }
    await _releaseMediaBytes(_bytesKey(removed), attached: attached);
    return true;
  }

  void _tryAgainSoon(CloudMediaUploadJob job) {
    if (job.referenceDurable) return;
    if (!(_retryTimer?.isActive ?? false)) {
      _scheduleRetryForNextEligibleJob();
    }
  }

  Future<CloudMediaUploadJob?> _removeJobRecord(
    String key,
    bool Function(CloudMediaUploadJob current) when, {
    required bool unlessTheStoreHolds,
    required bool unlessTheCanvasNeeds,
    void Function(_Kept why)? kept,
  }) =>
      _serializeWrite(() async {
        final current = _jobsByStorageKey[key];
        if (current == null || !when(current)) return null;
        if (unlessTheStoreHolds) {
          final store = await _storeHolds(current.strategyPublicId, [current]);
          if (_disposed ||
              !identical(_jobsByStorageKey[key], current) ||
              !when(current)) {
            return null;
          }
          switch (store.holds(current.assetPublicId)) {
            case false:
              break;
            case final holds:
              kept?.call(
                  holds == true ? _Kept.storeHolds : _Kept.storeCannotTell);
              _tryAgainSoon(current);
              return null;
          }
        }
        if (unlessTheCanvasNeeds && _openCanvasNeeds(current)) {
          _tryAgainSoon(current);
          return null;
        }
        try {
          await _store.remove(current);
          _jobsByStorageKey.remove(key);
          _leftByAnEarlierRun.remove(key);
          _discardOwed.remove(key);
          _askWaits.remove(key);
          _refusedForAccess.remove(key);
          _referenceCheckDue.remove(key);
          _unverifiedByStorageKey.remove(key);
          _stopAttemptWhoseJobChanged();
          _refreshState();
          return current;
        } catch (error, stackTrace) {
          _unverifiedByStorageKey[key] = _MediaOutboxMutation.remove;
          _recordDurabilityFailure(error, stackTrace);
          throw _OutboxNotSaved(error);
        }
      });

  void _owe(String key, _OwedDiscard owed) {
    _discardOwed[key] = owed;
    final attempt = _attempt;
    if (attempt != null &&
        durableCloudMediaOutboxStorageKey(attempt.job) == key) {
      attempt.halt(_Stop.stopped);
    }
  }

  void _stopAttemptWhoseJobChanged() {
    final attempt = _attempt;
    if (attempt == null) return;
    final key = durableCloudMediaOutboxStorageKey(attempt.job);
    if (!identical(_jobsByStorageKey[key], attempt.job)) {
      attempt.halt(_Stop.stopped);
    }
  }

  Future<T> _serializeWrite<T>(Future<T> Function() action) {
    final result = _writeTail.then((_) => action());
    _writeTail =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  void _recordDurabilityFailure(Object error, StackTrace stackTrace) {
    AppErrorReporter.reportError(
      'Failed to update the durable media outbox.',
      error: error,
      stackTrace: stackTrace,
      source: 'cloud_media.upload_queue',
      toastMessage: ref.read(l10nProvider).mediaUploadOutboxUpdateFailed,
    );
    _refreshState();
  }

  void _refreshState() {
    if (_disposed) return;
    final accountId = ref.read(cloudMediaAccountIdProvider);
    final prefix =
        accountId == null ? null : '${Uri.encodeComponent(accountId)}|';
    final hasUnverifiedWrites = prefix != null &&
        _unverifiedByStorageKey.keys.any((key) => key.startsWith(prefix));
    state = state.copyWith(
      jobs: _readJobs(),
      isProcessing: _attempt != null,
      durabilityError: hasUnverifiedWrites
          ? 'Media work could not be saved on this device.'
          : null,
      clearDurabilityError: !hasUnverifiedWrites,
    );
    _syncUploadProgressToast();
  }

  void _syncUploadProgressToast() {
    final activeUploadCount = state.jobs
        .where(
          (job) => !job.isFailed && job.referenceDurable,
        )
        .length;

    if (activeUploadCount > 0) {
      if (_uploadProgressToast == null) {
        final uploadHasStarted = _uploadBytesTotalByJob.isNotEmpty ||
            _uploadCompletingJobs.isNotEmpty;
        if (!uploadHasStarted) {
          return;
        }
        _uploadCompletionDismissTimer?.cancel();
        _uploadProgressTotalJobs = activeUploadCount;
        _uploadProgressToastState = ValueNotifier<_UploadProgressToastState>(
          _buildUploadToastState(activeUploadCount),
        );
        _uploadProgressToast = _showUploadProgressToast();
        return;
      }

      final inferredTotal = _uploadCompletedJobs.length + activeUploadCount;
      if (inferredTotal > _uploadProgressTotalJobs) {
        _uploadProgressTotalJobs = inferredTotal;
      }
      _uploadProgressToastState?.value =
          _buildUploadToastState(activeUploadCount);
      return;
    }

    final toast = _uploadProgressToast;
    if (toast == null) {
      _resetUploadToastState();
      return;
    }

    final toastState = _uploadProgressToastState;
    if (toastState != null && _uploadCompletedJobs.isNotEmpty) {
      toastState.value = _UploadProgressToastState(
        message: ref.read(l10nProvider).mediaUploadComplete,
        progress: 1,
        isComplete: true,
      );
      _uploadCompletionDismissTimer?.cancel();
      _uploadCompletionDismissTimer = Timer(
        const Duration(milliseconds: 1400),
        () {
          if (_uploadProgressToast == toast) {
            Settings.dismissToast(toast);
            _resetUploadToastState();
          }
        },
      );
      return;
    }

    Settings.dismissToast(toast);
    _resetUploadToastState();
  }

  _UploadProgressToastState _buildUploadToastState(int activeUploadCount) {
    final totalJobs = _uploadProgressTotalJobs <= 0
        ? activeUploadCount
        : _uploadProgressTotalJobs;
    final progress = totalJobs <= 0 ? 0.0 : _currentUploadProgress(totalJobs);
    return _UploadProgressToastState(
      message: ref.read(l10nProvider).mediaUploadProgress(activeUploadCount),
      progress: progress,
      isComplete: false,
    );
  }

  double _currentUploadProgress(int totalJobs) {
    var progressUnits = _uploadCompletedJobs.length.toDouble();
    final activeJobIds = state.jobs
        .where(
          (job) => !job.isFailed && job.referenceDurable,
        )
        .map((job) => job.jobId);

    for (final jobId in activeJobIds) {
      if (_uploadCompletedJobs.contains(jobId)) {
        continue;
      }
      if (_uploadCompletingJobs.contains(jobId)) {
        progressUnits += 0.94;
        continue;
      }

      final totalBytes = _uploadBytesTotalByJob[jobId] ?? 0;
      final sentBytes = _uploadBytesSentByJob[jobId] ?? 0;
      if (totalBytes <= 0) {
        continue;
      }
      final byteProgress = (sentBytes / totalBytes).clamp(0.0, 1.0).toDouble();
      progressUnits += byteProgress * 0.9;
    }

    return (progressUnits / totalJobs).clamp(0.0, 1.0).toDouble();
  }

  ToastificationItem _showUploadProgressToast() {
    final stateNotifier = _uploadProgressToastState!;
    return toastification.showCustom(
      autoCloseDuration: null,
      alignment: Alignment.bottomCenter,
      builder: (context, holder) {
        return ValueListenableBuilder<_UploadProgressToastState>(
          valueListenable: stateNotifier,
          builder: (context, toastState, _) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Settings.easeOut,
              width: 280,
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: toastState.isComplete
                    ? Settings.allyBGColor
                    : Settings.tacticalVioletTheme.primary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Settings.tacticalVioletTheme.border,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Settings.easeOut,
                    switchOutCurve: Settings.easeOut.flipped,
                    child: Text(
                      toastState.message,
                      key: ValueKey<String>(toastState.message),
                      style: ShadTheme.of(context)
                          .textTheme
                          .small
                          .copyWith(color: Colors.white),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(
                        begin: 0,
                        end: toastState.progress.clamp(0, 1),
                      ),
                      duration: const Duration(milliseconds: 350),
                      curve: Settings.easeOut,
                      builder: (context, value, _) {
                        return LinearProgressIndicator(
                          value: value,
                          minHeight: 4,
                          backgroundColor: Colors.white.withValues(alpha: 0.22),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _resetUploadToastState() {
    _uploadCompletionDismissTimer?.cancel();
    _uploadCompletionDismissTimer = null;
    _uploadProgressToast = null;
    // Not disposed: a dismissed toast can still build, or animate out, with
    // this state after the queue lets go of it. It holds nothing to release,
    // and the toast's builder removes its own listener.
    _uploadProgressToastState = null;
    _uploadProgressTotalJobs = 0;
    _uploadBytesSentByJob.clear();
    _uploadBytesTotalByJob.clear();
    _uploadCompletingJobs.clear();
    _uploadCompletedJobs.clear();
  }

  void _setUploadByteProgress(
    String jobId, {
    required int sentBytes,
    required int totalBytes,
  }) {
    _uploadBytesSentByJob[jobId] = sentBytes;
    _uploadBytesTotalByJob[jobId] = totalBytes;
    _publishUploadProgressToast();
  }

  void _markUploadCompleting(String jobId) {
    _uploadCompletingJobs.add(jobId);
    _publishUploadProgressToast();
  }

  void _markUploadComplete(String jobId) {
    _uploadCompletingJobs.remove(jobId);
    _uploadCompletedJobs.add(jobId);
    _uploadBytesSentByJob.remove(jobId);
    _uploadBytesTotalByJob.remove(jobId);
    _publishUploadProgressToast();
  }

  void _publishUploadProgressToast() {
    final activeUploadCount = state.jobs
        .where(
          (job) => !job.isFailed && job.referenceDurable,
        )
        .length;
    if (activeUploadCount <= 0) {
      return;
    }
    if (_uploadProgressToastState == null) {
      _syncUploadProgressToast();
    }
    if (_uploadProgressToastState == null) return;
    _uploadProgressToastState!.value =
        _buildUploadToastState(activeUploadCount);
  }

  void _logMedia(String message) {
    AppErrorReporter.reportInfo(
      redactSyncDiagnosticText(message),
      source: 'cloud_media.upload_queue',
    );
  }

  void _reportMediaFailure(
    String stage,
    Object error,
    StackTrace stackTrace,
    CloudMediaUploadJob job,
  ) {
    AppErrorReporter.reportWarning(
      redactSyncDiagnosticText('$stage.failed ${_describeJob(job)}'),
      source: 'cloud_media.upload_queue',
      error: redactSyncDiagnosticText(error),
      stackTrace: StackTrace.fromString(redactSyncDiagnosticText(stackTrace)),
    );
  }

  String _describeJob(CloudMediaUploadJob? job) {
    if (job == null) {
      return 'job=null';
    }
    final phase = switch (job.phase) {
      MediaWaitingToUpload() => 'waiting',
      MediaUploaded(:final media) => 'uploaded ${_describeMedia(media)}',
      MediaUploadFailed(:final why, :final attempts, :final media) =>
        'failed attempts=$attempts ${_describeMedia(media)} why=$why',
    };
    return 'job=${job.jobId} image=${job.assetPublicId} '
        'account=${job.accountId} '
        'strategy=${job.strategyPublicId} phase=$phase';
  }

  static String _describeMedia(UploadedMedia? media) => switch (media) {
        null => 'media=none',
        R2UploadedMedia(:final byteSize) => 'media=r2 byteSize=$byteSize',
        ConvexStoredMedia() => 'media=convex',
      };
}

enum _OwedDiscard { cancelledPlacement, discardedStrategy }

enum _Kept { storeHolds, storeCannotTell }
