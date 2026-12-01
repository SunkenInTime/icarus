import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart' show MaterialApp, SizedBox;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/convex_error_codes.dart';
import 'package:icarus/collab/pending_media_bytes_store.dart';
import 'package:icarus/const/image_scale_policy.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/cloud_collab_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:toastification/toastification.dart';

class _SignedOutAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: false,
        isConvexUserReady: false,
        convexAuthStatus: ConvexAuthStatus.signedOut,
        user: null,
      );
}

class _CloudReadyAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: null,
      );
}

class _DisabledCloudCollabMode extends CloudCollabModeNotifier {
  @override
  CloudCollabModeState build() => const CloudCollabModeState(
        featureFlagEnabled: false,
        forceLocalFallback: false,
      );
}

class _EnabledCloudCollabMode extends CloudCollabModeNotifier {
  @override
  CloudCollabModeState build() => const CloudCollabModeState(
        featureFlagEnabled: true,
        forceLocalFallback: false,
      );
}

class _ActiveCloudStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'strategy-a',
        strategyName: 'Strategy A',
        source: StrategySource.cloud,
        isOpen: true,
      );
}

class _NoOpenStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState();
}

class _SettledOpQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        clientId: 'client-a',
        durableLoaded: true,
      );
}

class _DrainingOpQueue extends _SettledOpQueue {
  void drained() => state = state.copyWith();
}

class _MutableMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() => const CloudMediaUploadQueueState(
        jobs: [],
        isProcessing: false,
      );

  void replaceJobs(List<CloudMediaUploadJob> jobs) {
    state = CloudMediaUploadQueueState(jobs: jobs, isProcessing: false);
  }
}

class _FixedOpQueue extends StrategyOpQueueNotifier {
  _FixedOpQueue(this.initialState);

  final StrategyOpQueueState initialState;

  @override
  StrategyOpQueueState build() => initialState;
}

class _UploadAskingRepository implements ConvexStrategyRepository {
  final List<String> uploadsAsked = [];

  @override
  Future<CloudImageUploadIntent> generateImageUploadUrl({
    required String strategyPublicId,
    required String assetPublicId,
    required String mimeType,
    required String fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    uploadsAsked.add(assetPublicId);
    throw const SocketException('uploads are not served here');
  }

  @override
  Future<String?> getImageAssetUrl({
    required String strategyPublicId,
    required String assetPublicId,
    String? shareToken,
  }) async =>
      null;

  @override
  Future<bool> strategyIsDeleted(String strategyPublicId) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GoneUploadRepository implements ConvexStrategyRepository {
  final List<String?> attemptedUploadIds = [];
  @override
  Future<void> completeImageUpload({
    required String strategyPublicId,
    required String assetPublicId,
    String? provider,
    String? uploadId,
    String? objectKey,
    String? storageId,
    String? etag,
    String? mimeType,
    String? fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    attemptedUploadIds.add(uploadId);
    throw const ConvexFunctionException(
      code: ConvexErrorCode.uploadIntentNotFound,
      rawCode: 'UPLOAD_INTENT_NOT_FOUND',
      message: 'Upload intent not found.',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// completeImageUpload fails with NOT_FOUND; the shell check says whether
/// the strategy itself is gone.
class _NotFoundRepository implements ConvexStrategyRepository {
  _NotFoundRepository({required this.strategyDeleted});

  final bool strategyDeleted;
  int completeCalls = 0;
  final List<String> shellChecks = [];

  @override
  Future<void> completeImageUpload({
    required String strategyPublicId,
    required String assetPublicId,
    String? provider,
    String? uploadId,
    String? objectKey,
    String? storageId,
    String? etag,
    String? mimeType,
    String? fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    completeCalls += 1;
    throw ConvexFunctionException(
      code: ConvexErrorCode.notFound,
      rawCode: 'NOT_FOUND',
      message: strategyDeleted
          ? 'Strategy not found: $strategyPublicId'
          : 'Uploaded image not found: $objectKey',
    );
  }

  @override
  Future<bool> strategyIsDeleted(String strategyPublicId) async {
    shellChecks.add(strategyPublicId);
    return strategyDeleted;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingBatchStore extends MemoryDurableCloudMediaOutboxStore {
  bool failBatch = false;
  bool failRemove = false;

  @override
  Future<void> remove(CloudMediaUploadJob job) async {
    if (failRemove) throw StateError('delete failed');
    await super.remove(job);
  }

  @override
  Future<void> putAll(Iterable<CloudMediaUploadJob> jobs) async {
    if (failBatch) {
      throw StateError('batch write failed');
    }
    await super.putAll(jobs);
  }
}

ProviderContainer _container(
  MemoryDurableCloudMediaOutboxStore store, {
  MemoryDurableStrategyOutboxStore? strategyStore,
  StrategyOpQueueState? opQueueState,
  bool strategyOpen = true,
  bool cloudReady = false,
  bool cloudEnabled = false,
  String? accountId = 'account-a',
  CloudMediaReferenceLoader? referenceLoader,
  ConvexStrategyRepository? repository,
  StorePicturesReader? storePictures,
}) {
  final resolvedOpQueueState = opQueueState ??
      (strategyOpen
          ? const StrategyOpQueueState(
              accountId: 'account-a',
              strategyPublicId: 'strategy-a',
              clientId: 'client-a',
              durableLoaded: true,
            )
          : const StrategyOpQueueState(durableLoaded: true));
  return ProviderContainer(
    overrides: [
      durableCloudMediaOutboxStoreProvider.overrideWithValue(store),
      if (repository != null)
        convexStrategyRepositoryProvider.overrideWithValue(repository),
      durableStrategyOutboxStoreProvider.overrideWithValue(
        strategyStore ?? MemoryDurableStrategyOutboxStore(),
      ),
      authProvider.overrideWith(
        cloudReady ? _CloudReadyAuthProvider.new : _SignedOutAuthProvider.new,
      ),
      cloudMediaAccountIdProvider.overrideWithValue(accountId),
      cloudCollabModeProvider.overrideWith(
        cloudEnabled
            ? _EnabledCloudCollabMode.new
            : _DisabledCloudCollabMode.new,
      ),
      convexConnectionSnapshotProvider.overrideWithValue(cloudReady),
      convexConnectionProvider.overrideWith(
        (ref) => Stream.value(cloudReady),
      ),
      strategyProvider.overrideWith(
        strategyOpen ? _ActiveCloudStrategy.new : _NoOpenStrategy.new,
      ),
      strategyOpQueueProvider.overrideWith(
        () => _FixedOpQueue(resolvedOpQueueState),
      ),
      if (referenceLoader != null)
        cloudMediaReferenceLoaderProvider.overrideWithValue(
          referenceLoader,
        ),
      if (storePictures != null)
        storePicturesHeldProvider.overrideWithValue(storePictures),
    ],
  );
}

typedef _AfterRestart = ({
  List<String> uploadsAsked,
  int serverReads,
  List<(String, bool)> kept,
});

Future<_AfterRestart> _afterRestartWithBytes(
  CloudMediaUploadJob saved, {
  bool bytesKept = true,
  StorePicturesReader? storePictures,
  List<Override> overrides = const [],
}) async {
  final binding = TestWidgetsFlutterBinding.instance;
  binding.attachRootWidget(binding.wrapWithDefaultView(
    const ToastificationWrapper(child: MaterialApp(home: SizedBox.shrink())),
  ));
  final source = await PlacedImageProvider.getImageFile(
    strategyID: saved.strategyPublicId,
    imageID: saved.assetPublicId,
    fileExtension: saved.fileExtension,
  );
  if (bytesKept) {
    await source.create(recursive: true);
    await source.writeAsBytes([1, 2, 3]);
  }
  addTearDown(() async {
    if (await source.exists()) await source.delete();
  });
  final mediaStore = MemoryDurableCloudMediaOutboxStore();
  await mediaStore.put(saved);
  var serverReads = 0;
  final repository = _UploadAskingRepository();
  final restarted = _container(
    mediaStore,
    strategyStore: MemoryDurableStrategyOutboxStore(),
    strategyOpen: false,
    cloudReady: true,
    cloudEnabled: true,
    repository: repository,
    referenceLoader: (_, __) async {
      serverReads++;
      return <String>{};
    },
    storePictures: storePictures,
  );
  addTearDown(restarted.dispose);
  final container = overrides.isEmpty
      ? restarted
      : ProviderContainer(
          parent: restarted,
          overrides: [cloudMediaUploadQueueProvider, ...overrides],
        );
  if (!identical(container, restarted)) addTearDown(container.dispose);
  await container
      .read(cloudMediaUploadQueueProvider.notifier)
      .retryNow(ignoreBackoff: true);
  await Future<void>.delayed(const Duration(milliseconds: 300));
  return (
    uploadsAsked: repository.uploadsAsked,
    serverReads: serverReads,
    kept: [
      for (final job in mediaStore.load().jobs)
        (job.assetPublicId, job.referenceDurable),
    ],
  );
}

void _toastOverlay() {
  final binding = TestWidgetsFlutterBinding.instance;
  binding.attachRootWidget(binding.wrapWithDefaultView(
    const ToastificationWrapper(child: MaterialApp(home: SizedBox.shrink())),
  ));
}

DurableOutboxRecord _durableRecord(StrategyOp op) {
  final entityKey = EntitySyncKey.forStrategyOp(op)!;
  return DurableOutboxRecord(
    accountId: 'account-a',
    strategyPublicId: 'strategy-a',
    entityKey: entityKey,
    pending: PendingOp(op: op, clientId: 'client-a'),
    status: DurableOutboxStatus.queued,
    createdAt: DateTime.utc(2026, 9, 3),
    updatedAt: DateTime.utc(2026, 9, 3),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory strategyFiles;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    strategyFiles =
        await Directory.systemTemp.createTemp('icarus-media-queue-files-');
  });
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProvider, (_) async => strategyFiles.path));
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await strategyFiles.delete(recursive: true);
  });

  test('processing while signed out finds no job and does not throw', () async {
    // Signed out, the queue's job list is the shared `const []`; sorting it
    // in place threw on every web page load.
    final container = _container(
      MemoryDurableCloudMediaOutboxStore(),
      accountId: null,
      strategyOpen: false,
    );
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .retryNow(ignoreBackoff: true);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    expect(container.read(cloudMediaUploadQueueProvider).isProcessing, isFalse);
  });

  test('media durability recovers after a successful retry', () async {
    final store = _FailingBatchStore()..failBatch = true;
    final container = _container(store);
    addTearDown(container.dispose);
    final queue = container.read(cloudMediaUploadQueueProvider.notifier);
    final images = [SimpleImageData(id: 'retry-image', fileExtension: '.png')];
    await expectLater(
        queue.enqueueLineupMediaJobs(
          strategyPublicId: 'strategy-a',
          images: images,
        ),
        throwsStateError);
    store.failBatch = false;
    await queue.enqueueLineupMediaJobs(
        strategyPublicId: 'strategy-a', images: images);
    expect(store.load().issues, isEmpty);
    expect(store.load().jobs, hasLength(1));
    await queue.clearJobsForStrategy('strategy-a');
    expect(store.load().jobs, isEmpty);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    expect(
        container.read(cloudMediaUploadQueueProvider).outboxIsReliable, isTrue);
  });

  test('removed upload intent returns to durable upload recovery', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    await store.put(CloudMediaUploadJob(
      jobId: 'image-a',
      accountId: 'account-a',
      strategyPublicId: 'strategy-a',
      assetPublicId: 'image-a',
      fileExtension: '.png',
      mimeType: 'image/png',
      updatedAt: DateTime.now().subtract(const Duration(days: 2)),
      phase: const MediaUploadFailed(
        why: 'An earlier attach failed.',
        attempts: 1,
        media: R2UploadedMedia(
          uploadId: 'swept-upload',
          objectKey: 'old/image.png',
        ),
      ),
    ));
    final repository = _GoneUploadRepository();
    final container = _container(store,
        cloudReady: true, cloudEnabled: true, repository: repository);
    addTearDown(container.dispose);
    container.read(cloudMediaUploadQueueProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(repository.attemptedUploadIds, ['swept-upload']);
    final restored = store.load().jobs.single;
    expect(restored.phase, isA<MediaUploadFailed>());
    expect((restored.phase as MediaUploadFailed).media, isNull);
    expect(restored.referenceDurable, isTrue);
    expect(
        container.read(cloudMediaUploadQueueProvider).jobs.single.phase,
        isA<MediaUploadFailed>()
            .having((failed) => failed.media, 'media', isNull),
        reason:
            'A permanently deleted server intent must not be retried as if the object still exists.');
  });

  group('NOT_FOUND while attaching an image', () {
    CloudMediaUploadJob pendingAttach(String id) => CloudMediaUploadJob(
          jobId: id,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: id,
          fileExtension: '.png',
          mimeType: 'image/png',
          updatedAt: DateTime.now().subtract(const Duration(days: 2)),
          phase: MediaUploadFailed(
            why: 'An earlier attach failed.',
            attempts: 1,
            media: R2UploadedMedia(
              uploadId: 'upload-$id',
              objectKey: 'strategies/strategy-a/$id.png',
            ),
          ),
        );

    test('drops the jobs of a strategy the server no longer has', () async {
      final store = MemoryDurableCloudMediaOutboxStore();
      await store.put(pendingAttach('image-a'));
      await store.put(pendingAttach('image-b'));
      final repository = _NotFoundRepository(strategyDeleted: true);
      final container = _container(store,
          cloudReady: true, cloudEnabled: true, repository: repository);
      addTearDown(container.dispose);

      container.read(cloudMediaUploadQueueProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(repository.shellChecks, ['strategy-a']);
      expect(repository.completeCalls, 1, reason: 'never retried');
      expect(store.load().jobs, isEmpty);
      expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    });

    test('keeps retrying when the strategy still exists', () async {
      // e.g. the uploaded image went missing from storage.
      final store = MemoryDurableCloudMediaOutboxStore();
      await store.put(pendingAttach('image-a'));
      final repository = _NotFoundRepository(strategyDeleted: false);
      final container = _container(store,
          cloudReady: true, cloudEnabled: true, repository: repository);
      addTearDown(container.dispose);

      container.read(cloudMediaUploadQueueProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(repository.shellChecks, ['strategy-a']);
      final kept = store.load().jobs.single;
      expect(kept.failedAttempts, 2);
    });
  });

  test(
      'a staging promotion whose server answer comes after a discard writes '
      'nothing back', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    await store.put(CloudMediaUploadJob(
      jobId: 'staged-image',
      accountId: 'account-a',
      strategyPublicId: 'strategy-a',
      assetPublicId: 'staged-image',
      fileExtension: '.png',
      mimeType: 'image/png',
      referenceDurable: false,
      updatedAt: DateTime.utc(2026, 9, 3),
    ));
    var committing = false;
    final commitAsked = Completer<void>();
    final answer = Completer<Set<String>?>();
    final container = _container(
      store,
      cloudReady: true,
      referenceLoader: (_, ids) {
        if (committing && !commitAsked.isCompleted) commitAsked.complete();
        return answer.future;
      },
    );
    addTearDown(container.dispose);
    final queue = container.read(cloudMediaUploadQueueProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    committing = true;
    final commit = queue.commitStagedMediaReferences(
      strategyPublicId: 'strategy-a',
      assetPublicIds: ['staged-image'],
    );
    await commitAsked.future;
    await queue.clearJobsForStrategy('strategy-a');
    answer.complete({'staged-image'});
    await commit;

    expect(store.load().jobs, isEmpty);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
  });

  test(
      'discarding a lost strategy\'s uploads keeps one a change being sent '
      'still places', () async {
    CloudMediaUploadJob waiting(String id) => CloudMediaUploadJob(
          jobId: id,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: id,
          fileExtension: '.png',
          mimeType: 'image/png',
          updatedAt: DateTime.utc(2026, 10, 13),
        );
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    await mediaStore.put(waiting('sending-image'));
    await mediaStore.put(waiting('discarded-image'));
    // The placement of 'sending-image' is on the wire: it may land.
    final strategyStore = MemoryDurableStrategyOutboxStore();
    await strategyStore.put(_durableRecord(const ElementAddOp(
      opId: 'in-flight',
      elementPublicId: 'sending-image',
      pagePublicId: 'page-a',
      sortIndex: 0,
      payload: {'id': 'sending-image'},
    )).copyWith(status: DurableOutboxStatus.inFlight));
    final container = _container(mediaStore, strategyStore: strategyStore);
    addTearDown(container.dispose);

    final ok = await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .discardUnreferencedJobs('strategy-a', accountId: 'account-a');

    expect(ok, UploadsDiscarded.someKept);
    expect(
      mediaStore.load().jobs.map((job) => job.assetPublicId),
      ['sending-image'],
    );
  });

  test('discarding for an account no longer signed in drops nothing', () async {
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    await mediaStore.put(CloudMediaUploadJob(
      jobId: 'b-image',
      accountId: 'account-b',
      strategyPublicId: 'strategy-a',
      assetPublicId: 'b-image',
      fileExtension: '.png',
      mimeType: 'image/png',
      updatedAt: DateTime.utc(2026, 10, 13),
    ));
    final container = _container(mediaStore, accountId: 'account-b');
    addTearDown(container.dispose);

    // Account A asked; B is signed in now.
    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .discardUnreferencedJobs('strategy-a', accountId: 'account-a');

    expect(mediaStore.load().jobs.map((job) => job.assetPublicId), ['b-image']);
  });

  test('a successful write cannot clear another media key failure', () async {
    final store = _FailingBatchStore()..failBatch = true;
    final container = _container(store);
    addTearDown(container.dispose);
    final queue = container.read(cloudMediaUploadQueueProvider.notifier);
    final failed = [SimpleImageData(id: 'failed', fileExtension: '.png')];
    await expectLater(
        queue.enqueueLineupMediaJobs(
          strategyPublicId: 'strategy-a',
          images: failed,
        ),
        throwsStateError);
    store.failBatch = false;
    await queue.enqueueLineupMediaJobs(
      strategyPublicId: 'strategy-a',
      images: [SimpleImageData(id: 'other', fileExtension: '.png')],
    );
    expect(container.read(cloudMediaUploadQueueProvider).outboxIsReliable,
        isFalse);
    await queue.enqueueLineupMediaJobs(
      strategyPublicId: 'strategy-a',
      images: failed,
    );
    expect(
        container.read(cloudMediaUploadQueueProvider).outboxIsReliable, isTrue);
  });

  for (final restage in [false, true]) {
    test('server reads preserve new references and restaged=$restage media',
        () async {
      final store = MemoryDurableCloudMediaOutboxStore();
      final ops = MemoryDurableStrategyOutboxStore();
      final job = CloudMediaUploadJob(
        jobId: 'racing-image',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'racing-image',
        fileExtension: '.png',
        mimeType: 'image/png',
        referenceDurable: false,
        updatedAt: DateTime.utc(2026, 9, 4),
      );
      await store.put(job);
      final snapshot = Completer<Set<String>?>();
      final started = Completer<void>();
      final container = _container(
        store,
        strategyStore: ops,
        cloudReady: true,
        referenceLoader: (_, __) {
          if (!started.isCompleted) started.complete();
          return snapshot.future;
        },
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await started.future;
      if (restage) {
        await queue.enqueuePlacedImageUpload(
          strategyPublicId: 'strategy-a',
          imagePublicId: 'racing-image',
          fileExtension: '.jpg',
          width: 42,
        );
      }
      await ops.put(DurableOutboxRecord(
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        entityKey: const EntitySyncKey.element('page-a', 'racing-image'),
        pending: const PendingOp(
          clientId: 'client-a',
          op: ElementAddOp(
            opId: 'new-reference',
            elementPublicId: 'racing-image',
            pagePublicId: 'page-a',
            sortIndex: 0,
            payload: {'id': 'racing-image'},
          ),
        ),
        status: DurableOutboxStatus.queued,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ));
      snapshot.complete(<String>{});
      await queue.retryNow();
      expect(store.load().jobs.single.referenceDurable, isTrue);
      expect(store.load().jobs.single.width, restage ? 42 : null);
      expect(store.load().jobs.single.fileExtension, restage ? '.jpg' : '.png');
      expect(
          container
              .read(cloudMediaUploadQueueProvider)
              .jobs
              .single
              .assetPublicId,
          'racing-image');
    });
  }

  test(
      'an upload an earlier run staged, with no placement, uploads after a '
      'restart while the server answers none, and nothing removes it',
      () async {
    final after = await _afterRestartWithBytes(CloudMediaUploadJob(
      jobId: 'orphan',
      accountId: 'account-a',
      strategyPublicId: 'strategy-a',
      assetPublicId: 'orphan',
      fileExtension: '.png',
      mimeType: 'image/png',
      referenceDurable: false,
      updatedAt: DateTime.utc(2026, 9, 4),
    ));
    expect(after.uploadsAsked, contains('orphan'));
    expect(after.kept, [('orphan', false)]);
  });

  test('restart restores unfinished lineup media from the durable outbox',
      () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final first = _container(store);

    await first
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueueLineupMediaJobs(
      strategyPublicId: 'strategy-a',
      images: [
        SimpleImageData(id: 'lineup-image', fileExtension: '.png'),
      ],
    );
    first.dispose();

    final restarted = _container(store);
    addTearDown(restarted.dispose);
    final state = restarted.read(cloudMediaUploadQueueProvider);

    expect(state.outboxIsReliable, isTrue);
    expect(state.jobs, hasLength(1));
    expect(state.jobs.single.assetPublicId, 'lineup-image');
    expect(state.jobs.single.strategyPublicId, 'strategy-a');
    expect(state.jobs.single.fileExtension, '.png');
    expect(state.jobs.single.referenceDurable, isFalse);
  });

  test('account B cannot restore or reconcile account A media', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final accountA = _container(store, accountId: 'account-a');
    await accountA
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueuePlacedImageUpload(
          strategyPublicId: 'strategy-a',
          imagePublicId: 'account-a-image',
          fileExtension: '.png',
        );
    accountA.dispose();

    var snapshotReads = 0;
    final accountB = _container(
      store,
      accountId: 'account-b',
      cloudReady: true,
      referenceLoader: (_, __) async {
        snapshotReads += 1;
        return <String>{};
      },
    );
    addTearDown(accountB.dispose);
    final queue = accountB.read(cloudMediaUploadQueueProvider.notifier);

    await queue.retryNow(ignoreBackoff: true);

    expect(accountB.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    expect(snapshotReads, 0);
    final preserved = store.load().jobs.single;
    expect(preserved.accountId, 'account-a');
    expect(preserved.assetPublicId, 'account-a-image');
    expect(preserved.referenceDurable, isFalse);
  });

  test('enqueue fails before writing when no account owns the job', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final container = _container(store, accountId: null);
    addTearDown(container.dispose);

    await expectLater(
      container
          .read(cloudMediaUploadQueueProvider.notifier)
          .enqueuePlacedImageUpload(
            strategyPublicId: 'strategy-a',
            imagePublicId: 'unowned-image',
            fileExtension: '.png',
          ),
      throwsA(isA<StateError>()),
    );

    expect(store.values, isEmpty);
  });

  test('account-scoped keys isolate identical asset IDs and removal', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    CloudMediaUploadJob job(String accountId) => CloudMediaUploadJob(
          jobId: 'shared-image',
          accountId: accountId,
          strategyPublicId: 'strategy-a',
          assetPublicId: 'shared-image',
          fileExtension: '.png',
          mimeType: 'image/png',
          updatedAt: DateTime.utc(2026, 9, 3),
        );
    final accountAJob = job('account-a');
    final accountBJob = job('account-b');

    await store.putAll([accountAJob, accountBJob]);
    expect(
      store.values.keys,
      containsAll(['account-a|shared-image', 'account-b|shared-image']),
    );

    await store.remove(accountAJob);

    final remaining = store.load().jobs.single;
    expect(remaining.accountId, 'account-b');
    expect(remaining.assetPublicId, 'shared-image');
  });

  test('restart keeps an interrupted placement staged and non-runnable',
      () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final first = _container(store);

    await first
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueuePlacedImageUpload(
          strategyPublicId: 'strategy-a',
          imagePublicId: 'interrupted-image',
          fileExtension: '.png',
        );
    first.dispose();

    final restarted = _container(store);
    addTearDown(restarted.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final job = restarted.read(cloudMediaUploadQueueProvider).jobs.single;

    expect(job.assetPublicId, 'interrupted-image');
    expect(job.referenceDurable, isFalse);
    expect(job.failedAttempts, 0);
    expect(restarted.read(cloudMediaUploadQueueProvider).isProcessing, isFalse);
  });

  test('restart restores an image job without visiting its page', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final first = _container(store);

    await first
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueueJobForLocalBytes(
          strategyPublicId: 'strategy-a',
          assetPublicId: 'unvisited-page-image',
          fileExtension: '.webp',
          width: 640,
          height: 360,
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    first.dispose();

    final restarted = _container(store);
    addTearDown(restarted.dispose);
    final restored = restarted
        .read(cloudMediaUploadQueueProvider)
        .jobsForStrategy('strategy-a');
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(restored, hasLength(1));
    expect(restored.single.assetPublicId, 'unvisited-page-image');
    expect(restored.single.width, 640);
    expect(restored.single.height, 360);
    expect(restored.single.referenceDurable, isFalse);
  });

  test('local-file job waits for a durable strategy reference', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final container = _container(
      store,
      strategyStore: MemoryDurableStrategyOutboxStore(),
      cloudReady: true,
      cloudEnabled: true,
      referenceLoader: (_, __) async => <String>{},
    );
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueueJobForLocalBytes(
          strategyPublicId: 'strategy-a',
          assetPublicId: 'not-admitted-image',
          fileExtension: '.png',
        );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final job = container.read(cloudMediaUploadQueueProvider).jobs.single;
    expect(job.referenceDurable, isFalse);
    expect(job.failedAttempts, 0);
    expect(container.read(cloudMediaUploadQueueProvider).isProcessing, isFalse);
  });

  test('blocked uploads yield and keep their durable job pending', () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    final container = _container(store);
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueueJobForLocalBytes(
          strategyPublicId: 'strategy-a',
          assetPublicId: 'offline-image',
          fileExtension: '.jpg',
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final state = container.read(cloudMediaUploadQueueProvider);
    expect(state.isProcessing, isFalse);
    expect(state.jobs.single.failedAttempts, 0);
    expect(store.values, contains('account-a|offline-image'));
  });

  test('lineup staging is atomic when the durable batch write fails', () async {
    final store = _FailingBatchStore();
    final container = _container(store);
    addTearDown(container.dispose);
    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .enqueueJobForLocalBytes(
          strategyPublicId: 'strategy-a',
          assetPublicId: 'existing-image',
          fileExtension: '.png',
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    store.failBatch = true;

    await expectLater(
      container
          .read(cloudMediaUploadQueueProvider.notifier)
          .enqueueLineupMediaJobs(
        strategyPublicId: 'strategy-a',
        images: [
          SimpleImageData(id: 'lineup-image-1', fileExtension: '.png'),
          SimpleImageData(id: 'lineup-image-2', fileExtension: '.png'),
        ],
      ),
      throwsA(isA<StateError>()),
    );

    expect(store.values.keys, ['account-a|existing-image']);
    expect(
      container
          .read(cloudMediaUploadQueueProvider)
          .jobs
          .map((job) => job.assetPublicId),
      ['existing-image'],
    );
  });

  test('restart promotes a staged lineup batch without opening its strategy',
      () async {
    const lineupOp = LineupAddOp(
      opId: 'lineup-op',
      lineupPublicId: 'lineup-a',
      pagePublicId: 'page-a',
      payload: <String, dynamic>{
        'images': [
          {'id': 'lineup-image-1'},
          {'id': 'lineup-image-2'},
        ],
      },
      sortIndex: 0,
    );
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    await mediaStore.putAll([
      for (final assetId in ['lineup-image-1', 'lineup-image-2'])
        CloudMediaUploadJob(
          jobId: assetId,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: assetId,
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: false,
          updatedAt: DateTime.utc(2026, 9, 3),
        ),
    ]);
    final strategyStore = MemoryDurableStrategyOutboxStore();
    await strategyStore.put(_durableRecord(lineupOp));
    final container = _container(
      mediaStore,
      strategyStore: strategyStore,
      strategyOpen: false,
    );
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .retryNow(ignoreBackoff: true);

    expect(container.read(strategyProvider).isOpen, isFalse);
    expect(
      container
          .read(cloudMediaUploadQueueProvider)
          .jobs
          .map((job) => job.referenceDurable),
      everyElement(isTrue),
    );
  });

  test('restart recovers when the strategy op was acked before promotion',
      () async {
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    await mediaStore.put(
      CloudMediaUploadJob(
        jobId: 'acked-image',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'acked-image',
        fileExtension: '.png',
        mimeType: 'image/png',
        referenceDurable: false,
        updatedAt: DateTime.utc(2026, 9, 3),
      ),
    );
    var snapshotReads = 0;
    final snapshot = {'acked-image'};
    final container = _container(
      mediaStore,
      strategyStore: MemoryDurableStrategyOutboxStore(),
      strategyOpen: false,
      cloudReady: true,
      referenceLoader: (strategyId, _) async {
        snapshotReads += 1;
        expect(strategyId, 'strategy-a');
        return snapshot;
      },
    );
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .retryNow(ignoreBackoff: true);

    expect(snapshotReads, greaterThanOrEqualTo(1));
    expect(container.read(strategyProvider).isOpen, isFalse);
    expect(
      container
          .read(cloudMediaUploadQueueProvider)
          .jobs
          .single
          .referenceDurable,
      isTrue,
    );
  });

  test('restart uploads an unreferenced staged job and keeps its source',
      () async {
    const assetId = 'orphan-image';
    final after = await _afterRestartWithBytes(CloudMediaUploadJob(
      jobId: assetId,
      accountId: 'account-a',
      strategyPublicId: 'strategy-a',
      assetPublicId: assetId,
      fileExtension: '.png',
      mimeType: 'image/png',
      referenceDurable: false,
      updatedAt: DateTime.utc(2026, 9, 3),
    ));
    expect(after.uploadsAsked, [assetId]);
    expect(
      await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: assetId,
        fileExtension: '.png',
      ).then((source) => source.exists()),
      isTrue,
    );
  });

  group('a picture whose row only the library store holds', () {
    CloudMediaUploadJob job({required bool referenceDurable}) =>
        CloudMediaUploadJob(
          jobId: 'store-image',
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: 'store-image',
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: referenceDurable,
          updatedAt: DateTime.utc(2026, 11, 29),
        );

    Future<List<(String, bool)>> afterRestart(
      CloudMediaUploadJob saved,
      PicturesHeld store, {
      MemoryDurableStrategyOutboxStore? oldOutbox,
      bool storeAsked = true,
    }) async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(saved);
      final asked = <Set<String>>[];
      final container = _container(
        mediaStore,
        strategyStore: oldOutbox,
        strategyOpen: false,
        cloudReady: true,
        referenceLoader: (_, __) async => <String>{},
        storePictures: (strategy, pictures) async {
          asked.add(pictures);
          return store;
        },
      );
      addTearDown(container.dispose);
      await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (storeAsked) expect(asked, isNotEmpty);
      return [
        for (final kept in mediaStore.load().jobs)
          (kept.assetPublicId, kept.referenceDurable),
      ];
    }

    final held = PicturesHeld({'store-image'}, complete: false);
    final notHeld = PicturesHeld(const {}, complete: true);

    test('a staged upload is promoted after a restart, not removed', () async {
      expect(
        await afterRestart(job(referenceDurable: false), held),
        [('store-image', true)],
      );
    });

    test('a staged upload stays while the store cannot tell', () async {
      expect(
        await afterRestart(job(referenceDurable: false), PicturesHeld.unknown),
        [('store-image', false)],
      );
    });

    test(
        'a staged upload that only a change waiting in the old outbox shows '
        'is kept, though the store does not hold it', () async {
      final oldOutbox = MemoryDurableStrategyOutboxStore();
      await oldOutbox.put(_durableRecord(const ElementAddOp(
        opId: 'old-add',
        elementPublicId: 'store-image',
        pagePublicId: 'page-a',
        sortIndex: 0,
        payload: {'id': 'store-image'},
      )));
      expect(
        await afterRestart(
          job(referenceDurable: false),
          notHeld,
          oldOutbox: oldOutbox,
          storeAsked: false,
        ),
        [('store-image', true)],
      );
    });

    test('a staged upload nothing holds uploads after a restart', () async {
      final after = await _afterRestartWithBytes(
        job(referenceDurable: false),
        storePictures: (_, __) async => notHeld,
      );
      expect(after.uploadsAsked, ['store-image']);
      expect(after.kept, [('store-image', false)]);
    });

    test('a durable upload is kept by its reference check', () async {
      expect(
        await afterRestart(job(referenceDurable: true), held),
        [('store-image', true)],
      );
      expect(
        await afterRestart(job(referenceDurable: true), PicturesHeld.unknown),
        [('store-image', true)],
      );
    });

    test('a durable upload nothing holds is still removed', () async {
      expect(await afterRestart(job(referenceDurable: true), notHeld), isEmpty);
    });

    for (final referenceDurable in [true, false]) {
      test(
          'a ${referenceDurable ? 'saved' : 'staged'} upload whose picture the '
          'store comes to hold while the server is asked is kept', () async {
        final mediaStore = MemoryDurableCloudMediaOutboxStore();
        await mediaStore.put(job(referenceDurable: referenceDurable));
        var store = notHeld;
        final asked = Completer<void>();
        final answer = Completer<Set<String>?>();
        final container = _container(
          mediaStore,
          strategyOpen: false,
          cloudReady: true,
          referenceLoader: (_, __) {
            if (!asked.isCompleted) asked.complete();
            return answer.future;
          },
          storePictures: (_, __) async => store,
        );
        addTearDown(container.dispose);
        final retry = container
            .read(cloudMediaUploadQueueProvider.notifier)
            .retryNow(ignoreBackoff: true);
        await asked.future;
        store = held;
        answer.complete(<String>{});
        await retry;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(
          [for (final kept in mediaStore.load().jobs) kept.assetPublicId],
          ['store-image'],
        );
      });
    }

    test(
        'an upload whose bytes are gone and whose picture only the store '
        'holds ends failed, and a newer upload still goes', () async {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.attachRootWidget(binding.wrapWithDefaultView(
        const ToastificationWrapper(
          child: MaterialApp(home: SizedBox.shrink()),
        ),
      ));
      final older = CloudMediaUploadJob(
        jobId: 'gone-bytes-${DateTime.now().microsecondsSinceEpoch}',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'gone-bytes-${DateTime.now().microsecondsSinceEpoch}',
        fileExtension: '.png',
        mimeType: 'image/png',
        updatedAt: DateTime.utc(2026, 11, 1),
      );
      const newerId = 'newer-image';
      final newer = CloudMediaUploadJob(
        jobId: newerId,
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: newerId,
        fileExtension: '.png',
        mimeType: 'image/png',
        updatedAt: DateTime.utc(2026, 11, 2),
      );
      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: newerId,
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(older);
      await mediaStore.put(newer);
      final repository = _UploadAskingRepository();
      var olderChecked = 0;
      final container = _container(
        mediaStore,
        strategyOpen: false,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, ids) async {
          if (ids.contains(older.assetPublicId)) olderChecked++;
          return {newerId}.intersection(ids.toSet());
        },
        storePictures: (_, pictures) async => PicturesHeld(
          {older.assetPublicId}.intersection(pictures),
          complete: true,
        ),
      );
      addTearDown(container.dispose);
      await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(seconds: 1));

      expect(olderChecked, lessThanOrEqualTo(2));
      expect(repository.uploadsAsked, contains(newerId));
      final kept = mediaStore
          .load()
          .jobs
          .firstWhere((job) => job.assetPublicId == older.assetPublicId);
      expect(kept.isFailed, isTrue);
    });

    test(
        'with the library store on and the cloud store off, an interrupted '
        'placement nothing refers to uploads after a restart', () async {
      final after = await _afterRestartWithBytes(
        job(referenceDurable: false),
        overrides: [
          storePicturesHeldProvider,
          libraryStoreSwitchProvider
              .overrideWithValue(const StoreSwitchStore()),
          cloudStoreSwitchProvider.overrideWithValue(const CloudStoreOff()),
        ],
      );
      expect(after.uploadsAsked, ['store-image']);
    });

    test(
        'discarding a lost strategy\'s uploads reports one kept while the '
        'store could not tell', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(job(referenceDurable: true));
      final answers = [PicturesHeld.unknown, notHeld];
      final container = _container(
        mediaStore,
        strategyOpen: false,
        storePictures: (_, __) async =>
            answers.length > 1 ? answers.removeAt(0) : answers.single,
      );
      addTearDown(container.dispose);
      final discarded = await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .discardUnreferencedJobs('strategy-a', accountId: 'account-a');
      expect(mediaStore.load().jobs, hasLength(1));
      expect(discarded, UploadsDiscarded.someKept);
    });

    test(
        'a saved upload is kept while the open canvas is ahead of the store, '
        'then uploads once the store holds the picture', () async {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.attachRootWidget(binding.wrapWithDefaultView(
        const ToastificationWrapper(
          child: MaterialApp(home: SizedBox.shrink()),
        ),
      ));
      const id = 'undone-image';
      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: id,
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(CloudMediaUploadJob(
        jobId: id,
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: id,
        fileExtension: '.png',
        mimeType: 'image/png',
        updatedAt: DateTime.utc(2026, 11, 29),
      ));
      var store = notHeld;
      final repository = _UploadAskingRepository();
      final container = ProviderContainer(
        parent: _container(
          mediaStore,
          cloudReady: true,
          cloudEnabled: true,
          repository: repository,
          referenceLoader: (_, __) async => <String>{},
          storePictures: (_, __) async => store,
        ),
        overrides: [
          cloudMediaUploadQueueProvider,
          strategySaveStateProvider,
          cloudStoreSwitchProvider
              .overrideWithValue(const CloudStoreSend(ownsEditor: true)),
        ],
      );
      addTearDown(container.dispose);
      final save = container.read(strategySaveStateProvider.notifier)
        ..beginStoreOwned()
        ..markDirty();
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.recheckAfterDiscardedWork('strategy-a');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(mediaStore.load().jobs, hasLength(1));

      store = PicturesHeld({id}, complete: true);
      save.noteStoreHoldsCanvas(marksBefore: save.dirtyMarks);
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, contains(id));
    });

    test(
        'discarding a lost strategy\'s uploads says so when removing a record '
        'fails, apart from one kept on purpose', () async {
      final mediaStore = _FailingBatchStore();
      await mediaStore.put(job(referenceDurable: true));
      mediaStore.failRemove = true;
      final container = _container(
        mediaStore,
        strategyOpen: false,
        storePictures: (_, __) async => notHeld,
      );
      addTearDown(container.dispose);
      final discarded = await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .discardUnreferencedJobs('strategy-a', accountId: 'account-a');
      expect(discarded, UploadsDiscarded.removalFailed);
      expect(mediaStore.load().jobs, hasLength(1));
    });

    test(
        'discarding a lost strategy\'s uploads keeps one whose picture the '
        'store still holds', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(job(referenceDurable: true));
      final container = _container(
        mediaStore,
        strategyOpen: false,
        storePictures: (_, __) async => held,
      );
      addTearDown(container.dispose);
      final discarded = await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .discardUnreferencedJobs('strategy-a', accountId: 'account-a');
      expect(
        [for (final kept in mediaStore.load().jobs) kept.assetPublicId],
        ['store-image'],
      );
      expect(discarded, UploadsDiscarded.someKept);
    });
  });

  test('missing source job is removed after its reference is deleted',
      () async {
    final assetId = 'deleted-image-${DateTime.now().microsecondsSinceEpoch}';
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    await mediaStore.put(
      CloudMediaUploadJob(
        jobId: assetId,
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: assetId,
        fileExtension: '.png',
        mimeType: 'image/png',
        phase: const MediaUploadFailed(
          why: 'Local media file is missing.',
          attempts: 3,
        ),
        referenceDurable: true,
        updatedAt: DateTime.utc(2026, 9, 3),
      ),
    );
    final container = _container(
      mediaStore,
      strategyStore: MemoryDurableStrategyOutboxStore(),
      cloudReady: true,
      cloudEnabled: true,
      referenceLoader: (_, __) async => <String>{},
    );
    addTearDown(container.dispose);

    await container
        .read(cloudMediaUploadQueueProvider.notifier)
        .retryNow(ignoreBackoff: true);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    expect(mediaStore.values, isEmpty);
  });

  test('a newly staged job is not pruned before its mutation is admitted',
      () async {
    final mediaStore = MemoryDurableCloudMediaOutboxStore();
    final container = _container(
      mediaStore,
      strategyStore: MemoryDurableStrategyOutboxStore(),
      cloudReady: true,
      referenceLoader: (_, __) async => <String>{},
    );
    addTearDown(container.dispose);
    final queue = container.read(cloudMediaUploadQueueProvider.notifier);

    await queue.enqueuePlacedImageUpload(
      strategyPublicId: 'strategy-a',
      imagePublicId: 'new-image',
      fileExtension: '.png',
    );
    await queue.retryNow(ignoreBackoff: true);

    final job = container.read(cloudMediaUploadQueueProvider).jobs.single;
    expect(job.assetPublicId, 'new-image');
    expect(job.referenceDurable, isFalse);
    expect(mediaStore.values, contains('account-a|new-image'));
  });

  test('restart preserves an uploaded object that still needs attachment',
      () async {
    final store = MemoryDurableCloudMediaOutboxStore();
    await store.put(
      CloudMediaUploadJob(
        jobId: 'pending-attach-image',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'pending-attach-image',
        fileExtension: '.png',
        mimeType: 'image/png',
        updatedAt: DateTime.utc(2026, 9, 3),
        phase: MediaUploaded(R2UploadedMedia(
            uploadId: 'upload-a',
            objectKey: 'strategies/strategy-a/images/pending-attach-image.png',
            etag: 'etag-a',
            byteSize: 1024)),
      ),
    );

    final restarted = _container(store);
    addTearDown(restarted.dispose);
    final job = restarted.read(cloudMediaUploadQueueProvider).jobs.single;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final media = (job.phase as MediaUploaded).media as R2UploadedMedia;
    expect(media.uploadId, 'upload-a');
    expect(media.objectKey, contains('pending-attach-image.png'));
    expect(media.etag, 'etag-a');
  });

  test('media from another strategy does not affect the active save state', () {
    final mediaQueue = _MutableMediaQueue();
    final container = ProviderContainer(
      overrides: [
        strategyProvider.overrideWith(_ActiveCloudStrategy.new),
        strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(() => mediaQueue),
      ],
    );
    addTearDown(container.dispose);
    container.read(strategySaveStateProvider);

    mediaQueue.replaceJobs([
      CloudMediaUploadJob(
        jobId: 'other-image',
        accountId: 'account-a',
        strategyPublicId: 'strategy-b',
        assetPublicId: 'other-image',
        fileExtension: '.png',
        mimeType: 'image/png',
        updatedAt: DateTime.utc(2026, 9, 3),
        phase:
            MediaUploadFailed(why: 'Local media file is missing.', attempts: 1),
      ),
    ]);

    final saveState = container.read(strategySaveStateProvider);
    expect(saveState.hasPendingMediaSync, isFalse);
    expect(saveState.mediaSyncErrorCount, 0);
    expect(saveState.isDirty, isFalse);
  });

  group('work discarded with a page the server deleted', () {
    PendingMediaKey key(String assetId) => (
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: assetId,
        );

    CloudMediaUploadJob job(String assetId, {bool referenceDurable = true}) =>
        CloudMediaUploadJob(
          jobId: assetId,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: assetId,
          fileExtension: '.png',
          mimeType: 'image/png',
          phase: const MediaUploadFailed(
            why: 'Local media file is missing.',
            attempts: 3,
          ),
          referenceDurable: referenceDurable,
          updatedAt: DateTime.utc(2026, 9, 3),
        );

    /// Offline until [goOnline]; the server has 'server-image' on a page.
    ({
      ProviderContainer container,
      _UploadRecordingRepository repository,
      void Function() goOnline,
    }) setUp({
      required MemoryDurableCloudMediaOutboxStore mediaStore,
      required MemoryDurableStrategyOutboxStore strategyStore,
      PendingMediaBytesStore? bytesStore,
      CloudMediaReferenceLoader? referenceLoader,
      _UploadRecordingRepository? serverRepository,
    }) {
      var online = false;
      final repository = serverRepository ?? _UploadRecordingRepository();
      final container = ProviderContainer(overrides: [
        durableCloudMediaOutboxStoreProvider.overrideWithValue(mediaStore),
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        durableStrategyOutboxStoreProvider.overrideWithValue(strategyStore),
        authProvider.overrideWith(_CloudReadyAuthProvider.new),
        cloudMediaAccountIdProvider.overrideWithValue('account-a'),
        cloudCollabModeProvider.overrideWith(_EnabledCloudCollabMode.new),
        convexConnectionSnapshotProvider.overrideWith((ref) => online),
        convexConnectionProvider.overrideWith((ref) => Stream.value(false)),
        strategyProvider.overrideWith(_ActiveCloudStrategy.new),
        strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
        imageFilesOnDeviceProvider.overrideWithValue(false),
        pendingMediaBytesStoreProvider
            .overrideWithValue(bytesStore ?? MemoryPendingMediaBytesStore()),
        // With [serverRepository], its answers are the server's.
        if (serverRepository == null)
          cloudMediaReferenceLoaderProvider.overrideWithValue(
            referenceLoader ?? (_, __) async => {'server-image'},
          ),
      ]);
      return (
        container: container,
        repository: repository,
        goOnline: () {
          online = true;
          container.invalidate(convexConnectionSnapshotProvider);
        },
      );
    }

    test('drops an upload only that work referenced, and its bytes', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      for (final assetId in ['page-image', 'queued-image', 'server-image']) {
        await mediaStore.put(job(assetId));
      }
      // Another page's change, still queued, places 'queued-image'.
      final strategyStore = MemoryDurableStrategyOutboxStore();
      await strategyStore.put(_durableRecord(const ElementAddOp(
        opId: 'other-page',
        elementPublicId: 'queued-image',
        pagePublicId: 'page-b',
        sortIndex: 0,
        payload: {'id': 'queued-image'},
      )));
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: strategyStore,
      );
      addTearDown(container.dispose);
      // The other two have no bytes here: an upload missing its bytes goes
      // unless something references its image, so they stay only if the
      // references hold them.
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);

      // Offline when the page's work goes; checked once the server answers.
      await queue.recheckAfterDiscardedWork('strategy-a');
      goOnline();
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId).toSet(),
        {'queued-image', 'server-image'},
      );
      expect(bytes.bytesFor(key('page-image')), isNull);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test(
        'keeps an upload whose image the server still names, whatever the '
        'full snapshot shows', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(job('page-image'));
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        // The full snapshot shows only the pages on screen; the reference
        // list counts every image the server's content still shows.
        serverRepository: _ReferencingRepository({'page-image'}),
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);

      await queue.recheckAfterDiscardedWork('strategy-a');
      goOnline();
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId),
        ['page-image'],
      );
      expect(bytes.bytesFor(key('page-image')), [1, 2, 3]);
    });

    test(
        'a staged upload keeps its check, and its bytes, while the server '
        'cannot tell', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      // Staged: the change placing its image has not landed, so only the
      // server can say whether anything still shows it.
      await mediaStore.put(job('page-image', referenceDurable: false));
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        serverRepository: _ReferencingRepository(null),
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);

      await queue.recheckAfterDiscardedWork('strategy-a');
      goOnline();
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId),
        ['page-image'],
      );
      expect(bytes.bytesFor(key('page-image')), [1, 2, 3]);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test('a restart before the server answers still checks', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(job('page-image'));
      final bytesStore = MemoryPendingMediaBytesStore();
      final first = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        bytesStore: bytesStore,
      );
      await first.container
          .read(pendingMediaBytesProvider.notifier)
          .put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      await first.container
          .read(cloudMediaUploadQueueProvider.notifier)
          .recheckAfterDiscardedWork('strategy-a');
      first.container.dispose();

      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        bytesStore: bytesStore,
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      goOnline();
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(mediaStore.load().jobs, isEmpty);
      expect(bytesStore.load(), isEmpty);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test('a failed removal is tried again, never uploaded, and waits alone',
        () async {
      final mediaStore = _FailingBatchStore()..failRemove = true;
      await mediaStore.put(job('page-image'));
      await mediaStore.put(job('queued-image'));
      final strategyStore = MemoryDurableStrategyOutboxStore();
      await strategyStore.put(_durableRecord(const ElementAddOp(
        opId: 'other-page',
        elementPublicId: 'queued-image',
        pagePublicId: 'page-b',
        sortIndex: 0,
        payload: {'id': 'queued-image'},
      )));
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: strategyStore,
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      goOnline();

      // Restored at launch, so already marked for the check.
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final jobs = {
        for (final job in mediaStore.load().jobs) job.assetPublicId: job,
      };
      expect(jobs.keys, containsAll(['page-image', 'queued-image']));
      expect(jobs['page-image']!.failedAttempts, 3);
      // The other upload was tried meanwhile (its bytes are gone here).
      expect(jobs['queued-image']!.failedAttempts, 4);

      mediaStore.failRemove = false;
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId),
        ['queued-image'],
      );
      expect(bytes.bytesFor(key('page-image')), isNull);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test('a staged upload whose removal fails keeps retrying', () async {
      final mediaStore = _FailingBatchStore()..failRemove = true;
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'late-image',
        fileExtension: '.png',
      );
      goOnline();

      await queue.recheckAfterDiscardedWork('strategy-a');
      expect(mediaStore.load().jobs, hasLength(1));

      mediaStore.failRemove = false;
      await queue.retryNow(ignoreBackoff: true);
      expect(mediaStore.load().jobs, isEmpty);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test('a staged upload keeps its check through a failed server read',
        () async {
      var reads = 0;
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        referenceLoader: (_, __) async {
          reads += 1;
          if (reads == 1) throw StateError('read failed');
          return <String>{};
        },
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'late-image',
        fileExtension: '.png',
      );
      goOnline();

      await queue.recheckAfterDiscardedWork('strategy-a');
      expect(mediaStore.load().jobs, hasLength(1));

      await queue.retryNow(ignoreBackoff: true);
      expect(mediaStore.load().jobs, isEmpty);
    });

    test('a retry during a check waits for it, uploading nothing', () async {
      final snapshot = Completer<Set<String>?>();
      var reads = 0;
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(job('page-image'));
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        referenceLoader: (_, __) {
          reads += 1;
          // A second, overlapping check could not tell and let it upload.
          if (reads > 1) throw StateError('read failed');
          return snapshot.future;
        },
      );
      addTearDown(container.dispose);
      await container
          .read(pendingMediaBytesProvider.notifier)
          .put(key('page-image'), Uint8List.fromList([1, 2, 3]));
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      goOnline();

      final first = queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(Duration.zero);
      final second = queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(repository.uploadedAssetIds, isEmpty);

      snapshot.complete(<String>{});
      await Future.wait([first, second]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(reads, 1);
      expect(mediaStore.load().jobs, isEmpty);
      expect(repository.uploadedAssetIds, isEmpty);
    });

    test('drops an image placed after the delete that never got a change',
        () async {
      // Nothing can send a change for a page the server no longer has, so
      // this upload's reference is never admitted.
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      final (:container, :repository, :goOnline) = setUp(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'late-image',
        fileExtension: '.png',
      );

      await queue.recheckAfterDiscardedWork('strategy-a');
      goOnline();
      await queue.retryNow(ignoreBackoff: true);

      expect(mediaStore.load().jobs, isEmpty);
      expect(repository.uploadedAssetIds, isEmpty);
    });
  });

  group('a picture back on the canvas before the old queue hears of it', () {
    const assetId = 'page-image';
    const key = (
      accountId: 'account-a',
      strategyPublicId: 'strategy-a',
      assetPublicId: assetId,
    );
    final picture = PlacedImage(
      id: assetId,
      position: const Offset(360, 380),
      aspectRatio: 1.0,
      scale: ImageScalePolicy.defaultWidth,
      fileExtension: '.png',
    );

    setUp(() {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.attachRootWidget(binding.wrapWithDefaultView(
        const ToastificationWrapper(
          child: MaterialApp(home: SizedBox.shrink()),
        ),
      ));
    });

    CloudMediaUploadJob restored({required bool referenceDurable}) =>
        CloudMediaUploadJob(
          jobId: assetId,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: assetId,
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: referenceDurable,
          updatedAt: DateTime.utc(2026, 9, 3),
        );

    ProviderContainer oldModeContainer({
      required MemoryDurableCloudMediaOutboxStore mediaStore,
      required MemoryDurableStrategyOutboxStore strategyStore,
      required _UploadRecordingRepository repository,
      required CloudMediaReferenceLoader referenceLoader,
      _SettledOpQueue Function() opQueue = _SettledOpQueue.new,
    }) =>
        ProviderContainer(overrides: [
          durableCloudMediaOutboxStoreProvider.overrideWithValue(mediaStore),
          convexStrategyRepositoryProvider.overrideWithValue(repository),
          durableStrategyOutboxStoreProvider.overrideWithValue(strategyStore),
          authProvider.overrideWith(_CloudReadyAuthProvider.new),
          cloudMediaAccountIdProvider.overrideWithValue('account-a'),
          cloudCollabModeProvider.overrideWith(_EnabledCloudCollabMode.new),
          convexConnectionSnapshotProvider.overrideWithValue(true),
          convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
          strategyProvider.overrideWith(_ActiveCloudStrategy.new),
          currentStrategyCapabilitiesProvider
              .overrideWithValue(StrategyCapabilities.fullAccess()),
          strategyOpQueueProvider.overrideWith(opQueue),
          imageFilesOnDeviceProvider.overrideWithValue(false),
          pendingMediaBytesStoreProvider
              .overrideWithValue(MemoryPendingMediaBytesStore()),
          cloudMediaReferenceLoaderProvider.overrideWithValue(referenceLoader),
        ]);

    Future<
        ({
          ProviderContainer container,
          MemoryDurableCloudMediaOutboxStore mediaStore,
          _UploadRecordingRepository repository,
          Completer<Set<String>?> serverAnswer,
          Future<void> checking,
        })> restoredUploadWhoseCheckWaits() async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(restored(referenceDurable: true));
      final serverAnswer = Completer<Set<String>?>();
      final asked = Completer<void>();
      final repository = _UploadRecordingRepository();
      final container = oldModeContainer(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        repository: repository,
        referenceLoader: (_, __) {
          if (!asked.isCompleted) asked.complete();
          return serverAnswer.future;
        },
      );
      await container
          .read(pendingMediaBytesProvider.notifier)
          .put(key, Uint8List.fromList([1, 2, 3]));
      final checking = container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await asked.future;
      return (
        container: container,
        mediaStore: mediaStore,
        repository: repository,
        serverAnswer: serverAnswer,
        checking: checking,
      );
    }

    Future<void> expectUploadKept(
      ProviderContainer container,
      MemoryDurableCloudMediaOutboxStore mediaStore,
      _UploadRecordingRepository repository,
    ) async {
      expect(
        [
          for (final image in container.read(placedImageProvider).images)
            image.pictureId
        ],
        [assetId],
      );
      expect(container.read(strategySaveStateProvider.notifier).canvasHeld,
          isTrue);
      expect(
        {
          'jobs': [for (final job in mediaStore.load().jobs) job.assetPublicId],
          'bytes':
              container.read(pendingMediaBytesProvider.notifier).bytesFor(key),
        },
        {
          'jobs': [assetId],
          'bytes': [1, 2, 3],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(repository.uploadedAssetIds, [assetId]);
    }

    test('an Undo of its delete keeps its upload', () async {
      final (:container, :mediaStore, :repository, :serverAnswer, :checking) =
          await restoredUploadWhoseCheckWaits();
      addTearDown(container.dispose);
      final images = container.read(placedImageProvider.notifier);
      images.fromHive([picture]);
      images.removeImageAsAction(assetId);

      container.read(actionProvider.notifier).undoAction();
      serverAnswer.complete(<String>{});
      await checking;

      await expectUploadKept(container, mediaStore, repository);
    });

    test('a paste of it keeps its upload', () async {
      final (:container, :mediaStore, :repository, :serverAnswer, :checking) =
          await restoredUploadWhoseCheckWaits();
      addTearDown(container.dispose);

      container.read(placedImageProvider.notifier).addImageCopy(PlacedImage(
            id: 'pasted-copy',
            position: const Offset(400, 420),
            aspectRatio: 1.0,
            scale: ImageScalePolicy.defaultWidth,
            fileExtension: '.png',
            assetId: assetId,
          ));
      serverAnswer.complete(<String>{});
      await checking;

      await expectUploadKept(container, mediaStore, repository);
    });

    test(
        'a paste the queue settles around, then handed over with no page '
        'read as nothing to hand over, keeps its upload', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(restored(referenceDurable: true));
      final serverAnswer = Completer<Set<String>?>();
      final asked = Completer<void>();
      final container = oldModeContainer(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        repository: _UploadRecordingRepository(),
        opQueue: _DrainingOpQueue.new,
        referenceLoader: (_, __) {
          if (!asked.isCompleted) asked.complete();
          return serverAnswer.future;
        },
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key, Uint8List.fromList([1, 2, 3]));
      final checking = container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await asked.future;

      container.read(placedImageProvider.notifier).addImageCopy(PlacedImage(
            id: 'pasted-copy',
            position: const Offset(400, 420),
            aspectRatio: 1.0,
            scale: ImageScalePolicy.defaultWidth,
            fileExtension: '.png',
            assetId: assetId,
          ));
      (container.read(strategyOpQueueProvider.notifier) as _DrainingOpQueue)
          .drained();
      expect(container.read(strategySaveStateProvider).isDirty, isFalse,
          reason: 'the queue settling cleared the mark');
      expect(
        await container
            .read(strategyPageSessionProvider.notifier)
            .flushCurrentPage(),
        isA<NothingToHandOver>(),
      );
      serverAnswer.complete(<String>{});
      await checking;

      expect(
        {
          'jobs': [for (final job in mediaStore.load().jobs) job.assetPublicId],
          'bytes': bytes.bytesFor(key),
        },
        {
          'jobs': [assetId],
          'bytes': [1, 2, 3],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('a paste during the removal of its upload keeps the upload', () async {
      final mediaStore = _HeldRemoveStore();
      await mediaStore.put(restored(referenceDurable: true));
      final repository = _UploadRecordingRepository();
      final container = oldModeContainer(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        repository: repository,
        referenceLoader: (_, __) async => <String>{},
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key, Uint8List.fromList([1, 2, 3]));
      final removing = mediaStore.removing = Completer<void>();

      final checking = container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await mediaStore.removeStarted.future;
      container.read(placedImageProvider.notifier).addImageCopy(PlacedImage(
            id: 'pasted-copy',
            position: const Offset(400, 420),
            aspectRatio: 1.0,
            scale: ImageScalePolicy.defaultWidth,
            fileExtension: '.png',
            assetId: assetId,
          ));
      removing.complete();
      await checking;

      expect(
        {
          'jobs': [for (final job in mediaStore.load().jobs) job.assetPublicId],
          'bytes': bytes.bytesFor(key),
        },
        {
          'jobs': [assetId],
          'bytes': [1, 2, 3],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(repository.uploadedAssetIds, [assetId]);
    });

    test(
        'a Discard after access is lost removes the upload of a picture the '
        'canvas still shows', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(restored(referenceDurable: true));
      final container = oldModeContainer(
        mediaStore: mediaStore,
        strategyStore: MemoryDurableStrategyOutboxStore(),
        repository: _UploadRecordingRepository(),
        referenceLoader: (_, __) async => <String>{},
      );
      addTearDown(container.dispose);
      final bytes = container.read(pendingMediaBytesProvider.notifier);
      await bytes.put(key, Uint8List.fromList([1, 2, 3]));
      container.read(placedImageProvider.notifier).fromHive([picture]);
      container.read(strategyProvider.notifier).setUnsaved();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(strategySaveStateProvider.notifier).canvasHeld,
          isTrue);

      final discarded = await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .discardUnreferencedJobs('strategy-a', accountId: 'account-a');

      expect(discarded, UploadsDiscarded.allRemoved);
      expect(
        {
          'jobs': [for (final job in mediaStore.load().jobs) job.assetPublicId],
          'bytes': bytes.bytesFor(key),
          'uploads waiting': container
              .read(cloudMediaUploadQueueProvider)
              .jobsForStrategy('strategy-a')
              .length,
          'media sync pending':
              container.read(strategySaveStateProvider).hasPendingMediaSync,
        },
        {
          'jobs': [],
          'bytes': null,
          'uploads waiting': 0,
          'media sync pending': false,
        },
      );
    });

    for (final referencedOnceSaved in [true, false]) {
      test(
          'an upload staged by an earlier run whose picture the canvas shows '
          'tries to upload at once, and '
          '${referencedOnceSaved ? 'is saved once a change refers to it' : 'keeps trying, with its bytes, once the picture is off the canvas'}',
          () {
        fakeAsync((async) {
          final mediaStore = MemoryDurableCloudMediaOutboxStore();
          final strategyStore = MemoryDurableStrategyOutboxStore();
          final repository = _UploadRecordingRepository();
          final container = oldModeContainer(
            mediaStore: mediaStore,
            strategyStore: strategyStore,
            repository: repository,
            referenceLoader: (_, __) async => <String>{},
          );
          addTearDown(container.dispose);
          unawaited(mediaStore.put(restored(referenceDurable: false)));
          async.flushMicrotasks();
          final bytes = container.read(pendingMediaBytesProvider.notifier);
          unawaited(bytes.put(key, Uint8List.fromList([1, 2, 3])));
          container.read(placedImageProvider.notifier).fromHive([picture]);
          container.read(strategyProvider.notifier).setUnsaved();
          async.flushMicrotasks();
          final queue = container.read(cloudMediaUploadQueueProvider.notifier);
          unawaited(queue.retryNow(ignoreBackoff: true));
          async.elapse(const Duration(seconds: 1));
          expect(
            [
              for (final job in mediaStore.load().jobs)
                (job.assetPublicId, job.referenceDurable)
            ],
            [(assetId, false)],
          );

          if (referencedOnceSaved) {
            unawaited(strategyStore.put(_durableRecord(const ElementAddOp(
              opId: 'placed',
              elementPublicId: assetId,
              pagePublicId: 'page-a',
              sortIndex: 0,
              payload: {'id': assetId},
            ))));
          } else {
            container.read(placedImageProvider.notifier).removeImage(assetId);
          }
          async.elapse(const Duration(seconds: 31));

          expect(
            {
              'jobs': [
                for (final job in mediaStore.load().jobs)
                  (job.assetPublicId, job.referenceDurable)
              ],
              'bytes': bytes.bytesFor(key),
              'uploads': repository.uploadedAssetIds.toSet(),
            },
            {
              'jobs': [(assetId, referencedOnceSaved)],
              'bytes': [1, 2, 3],
              'uploads': {assetId},
            },
          );
          expect(repository.uploadedAssetIds.length, greaterThan(1));
        });
      });
    }
  });

  group('an upload with no placement yet', () {
    CloudMediaUploadJob staged({bool referenceDurable = false}) =>
        CloudMediaUploadJob(
          jobId: 'orphan',
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: 'orphan',
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: referenceDurable,
          updatedAt: DateTime.utc(2026, 12, 1),
        );

    test(
        'staged in this run does not upload while it waits for its placement, '
        'and is kept though the server answers none', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      var serverReads = 0;
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, __) async {
          serverReads++;
          return <String>{};
        },
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'orphan',
        fileExtension: '.png',
      );
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, isEmpty);
      expect(serverReads, greaterThan(0));
      expect(
        [for (final job in mediaStore.load().jobs) job.referenceDurable],
        [false],
      );
    });

    test(
        'left by an earlier run with its bytes gone takes the missing-bytes '
        'check and ends', () async {
      final after = await _afterRestartWithBytes(
        staged(),
        bytesKept: false,
        storePictures: (_, __) async => PicturesHeld.nothing,
      );
      expect(after.uploadsAsked, isEmpty);
      expect(after.serverReads, greaterThan(0));
      expect(after.kept, isEmpty);
    });

    for (final placedAfterAll in [false, true]) {
      test(
          'cancelled while the canvas is ahead of the store is kept as long as '
          'the store cannot tell, and then '
          '${placedAfterAll ? 'kept once a change places it' : 'goes, though the server only ever answers none'}',
          () async {
        final mediaStore = MemoryDurableCloudMediaOutboxStore();
        final oldOutbox = MemoryDurableStrategyOutboxStore();
        var serverReads = 0;
        var shown = true;
        final repository = _UploadAskingRepository();
        final container = _container(
          mediaStore,
          strategyStore: oldOutbox,
          cloudReady: true,
          cloudEnabled: true,
          repository: repository,
          referenceLoader: (_, __) async {
            serverReads++;
            return <String>{};
          },
          storePictures: (_, __) async =>
              shown ? PicturesHeld.unknown : PicturesHeld.nothing,
        );
        addTearDown(container.dispose);
        final queue = container.read(cloudMediaUploadQueueProvider.notifier);
        await queue.enqueuePlacedImageUpload(
          strategyPublicId: 'strategy-a',
          imagePublicId: 'orphan',
          fileExtension: '.png',
        );
        await queue.discardStagedUpload('orphan');
        for (var pass = 0; pass < 3; pass++) {
          await queue.retryNow(ignoreBackoff: true);
        }
        expect(
          [for (final job in mediaStore.load().jobs) job.assetPublicId],
          ['orphan'],
        );

        if (placedAfterAll) {
          await oldOutbox.put(_durableRecord(const ElementAddOp(
            opId: 'placed',
            elementPublicId: 'orphan',
            pagePublicId: 'page-a',
            sortIndex: 0,
            payload: {'id': 'orphan'},
          )));
        }
        shown = false;
        await queue.retryNow(ignoreBackoff: true);
        await queue.retryNow(ignoreBackoff: true);
        expect(
          [for (final job in mediaStore.load().jobs) job.assetPublicId],
          placedAfterAll ? ['orphan'] : isEmpty,
        );
        expect(serverReads, greaterThan(0));
      });
    }

    test(
        'left by an earlier run, whose removal is undone because the canvas '
        'comes to show its picture, still uploads in that run', () async {
      _toastOverlay();
      final mediaStore = _HeldRemoveStore();
      await mediaStore.put(CloudMediaUploadJob(
        jobId: 'shown-orphan',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'shown-orphan',
        fileExtension: '.png',
        mimeType: 'image/png',
        referenceDurable: false,
        updatedAt: DateTime.utc(2026, 11, 1),
      ));
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, __) async => <String>{},
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      mediaStore.removing = Completer<void>();
      unawaited(queue.retryNow(ignoreBackoff: true));
      await mediaStore.removeStarted.future;
      container.read(placedImageProvider.notifier).fromHive([
        PlacedImage(
          id: 'shown-orphan',
          position: const Offset(10, 10),
          aspectRatio: 1,
          scale: 1,
          fileExtension: '.png',
        ),
      ]);
      mediaStore.removing!.complete();
      mediaStore.removing = null;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        [for (final job in mediaStore.load().jobs) job.assetPublicId],
        ['shown-orphan'],
      );
      expect(repository.uploadsAsked, isEmpty);

      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: 'shown-orphan',
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, contains('shown-orphan'));
    });

    test(
        'left by an earlier run waits behind a newer picture whose placement '
        'is saved', () async {
      _toastOverlay();
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      for (final (id, saved, at) in [
        ('older-orphan', false, DateTime.utc(2026, 11, 1)),
        ('newer-placed', true, DateTime.utc(2026, 12, 1)),
      ]) {
        final source = await PlacedImageProvider.getImageFile(
          strategyID: 'strategy-a',
          imageID: id,
          fileExtension: '.png',
        );
        await source.create(recursive: true);
        await source.writeAsBytes([1, 2, 3]);
        addTearDown(() async {
          if (await source.exists()) await source.delete();
        });
        await mediaStore.put(CloudMediaUploadJob(
          jobId: id,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: id,
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: saved,
          updatedAt: at,
        ));
      }
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        strategyOpen: false,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, ids) async =>
            {'newer-placed'}.intersection(ids.toSet()),
      );
      addTearDown(container.dispose);
      await container
          .read(cloudMediaUploadQueueProvider.notifier)
          .retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked.first, 'newer-placed');
    });

    test(
        'staged by the page repair in this run, with the store off, is saved '
        'once the server shows its picture, and uploads', () async {
      _toastOverlay();
      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: 'picture-r',
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, __) async => {'picture-r'},
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.reconcilePageMedia(
        strategyPublicId: 'strategy-a',
        placedImages: [
          PlacedImage(
            id: 'picture-r',
            position: const Offset(10, 10),
            aspectRatio: 1,
            scale: 1,
            fileExtension: '.png',
          ),
        ],
        assetsById: const {},
      );
      expect(
        [for (final job in mediaStore.load().jobs) job.assetPublicId],
        ['picture-r'],
      );
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, contains('picture-r'));
    });

    test(
        'cancelled, whose removal throws on a later pass, stays owed and does '
        'not stop an unrelated upload', () async {
      _toastOverlay();
      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: 'picture-other',
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
      final mediaStore = _FailingBatchStore();
      await mediaStore.put(CloudMediaUploadJob(
        jobId: 'picture-other',
        accountId: 'account-a',
        strategyPublicId: 'strategy-a',
        assetPublicId: 'picture-other',
        fileExtension: '.png',
        mimeType: 'image/png',
        referenceDurable: true,
        updatedAt: DateTime.utc(2026, 12, 1),
      ));
      var shown = true;
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, ids) async =>
            {'picture-other'}.intersection(ids.toSet()),
        storePictures: (_, pictures) async =>
            shown && pictures.contains('picture-cancelled')
                ? PicturesHeld.unknown
                : PicturesHeld.nothing,
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'picture-cancelled',
        fileExtension: '.png',
      );
      await queue.discardStagedUpload('picture-cancelled');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      repository.uploadsAsked.clear();
      shown = false;
      mediaStore.failRemove = true;
      await queue
          .retryNow(ignoreBackoff: true)
          .then((_) {}, onError: (Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, contains('picture-other'));
      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId).toSet(),
        {'picture-other', 'picture-cancelled'},
      );

      mediaStore.failRemove = false;
      await queue.retryNow(ignoreBackoff: true);
      expect(
        mediaStore.load().jobs.map((job) => job.assetPublicId).toSet(),
        {'picture-other'},
      );
    });
  });

  group('a question nobody can answer yet', () {
    int callsOver(
      _Undecidable kind, {
      required bool storeOn,
      required Duration over,
      bool storeBusy = false,
      Future<void> Function(CloudMediaUploadQueueNotifier queue)? thenAfter,
    }) {
      var calls = 0;
      fakeAsync((async) {
        const key = (
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: 'undecided',
        );
        final mediaStore = MemoryDurableCloudMediaOutboxStore();
        final repository = kind == _Undecidable.forbiddenIntent
            ? _ForbiddenRepository()
            : _UploadRecordingRepository();
        final bytes = MemoryPendingMediaBytesStore();
        if (kind == _Undecidable.forbiddenIntent) {
          unawaited(mediaStore.put(CloudMediaUploadJob(
            jobId: 'undecided',
            accountId: 'account-a',
            strategyPublicId: 'strategy-a',
            assetPublicId: 'undecided',
            fileExtension: '.png',
            mimeType: 'image/png',
            updatedAt: DateTime.utc(2026, 12, 1),
          )));
        }
        async.flushMicrotasks();
        final container = ProviderContainer(overrides: [
          durableCloudMediaOutboxStoreProvider.overrideWithValue(mediaStore),
          convexStrategyRepositoryProvider.overrideWithValue(repository),
          durableStrategyOutboxStoreProvider
              .overrideWithValue(MemoryDurableStrategyOutboxStore()),
          authProvider.overrideWith(_CloudReadyAuthProvider.new),
          cloudMediaAccountIdProvider.overrideWithValue('account-a'),
          cloudCollabModeProvider.overrideWith(_EnabledCloudCollabMode.new),
          convexConnectionSnapshotProvider.overrideWithValue(true),
          convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
          strategyProvider.overrideWith(_ActiveCloudStrategy.new),
          currentStrategyCapabilitiesProvider
              .overrideWithValue(StrategyCapabilities.fullAccess()),
          strategyOpQueueProvider.overrideWith(_SettledOpQueue.new),
          imageFilesOnDeviceProvider.overrideWithValue(false),
          pendingMediaBytesStoreProvider.overrideWithValue(bytes),
          cloudMediaReferenceLoaderProvider.overrideWithValue((_, ids) async {
            if (kind == _Undecidable.forbiddenIntent) return ids.toSet();
            if (ids.contains('undecided')) calls++;
            return kind == _Undecidable.nullAnswer ? null : <String>{};
          }),
          if (storeOn) ...[
            cloudStoreSwitchProvider
                .overrideWithValue(const CloudStoreSend(ownsEditor: true)),
            storePicturesHeldProvider
                .overrideWithValue((_, __) async => PicturesHeld.unknown),
          ],
        ]);
        final queue = container.read(cloudMediaUploadQueueProvider.notifier);
        unawaited(container
            .read(pendingMediaBytesProvider.notifier)
            .put(key, Uint8List.fromList([1, 2, 3])));
        async.flushMicrotasks();
        if (kind != _Undecidable.forbiddenIntent) {
          unawaited(queue.enqueuePlacedImageUpload(
            strategyPublicId: 'strategy-a',
            imagePublicId: 'undecided',
            fileExtension: '.png',
          ));
          async.flushMicrotasks();
          unawaited(queue.commitStagedMediaReferences(
            strategyPublicId: 'strategy-a',
            assetPublicIds: ['undecided'],
          ).then((_) {}, onError: (Object _) {}));
          async.flushMicrotasks();
          if (kind == _Undecidable.nullAnswer) {
            unawaited(queue.recheckAfterDiscardedWork('strategy-a'));
          }
        }
        async.flushMicrotasks();
        const step = Duration(seconds: 10);
        for (var waited = Duration.zero; waited < over; waited += step) {
          if (storeBusy) {
            unawaited(queue.reconcilePageMedia(
              strategyPublicId: 'strategy-a',
              placedImages: const [],
              assetsById: const {},
            ));
          }
          async.elapse(step);
        }
        if (thenAfter != null) {
          int asked() => kind == _Undecidable.forbiddenIntent
              ? repository.uploadedAssetIds.length
              : calls;
          final before = asked();
          unawaited(thenAfter(queue));
          async.elapse(const Duration(seconds: 10));
          calls = asked() - before;
        } else if (kind == _Undecidable.forbiddenIntent) {
          calls = repository.uploadedAssetIds.length;
        }
        container.dispose();
        async.flushMicrotasks();
      });
      return calls;
    }

    test(
        'asks again at once, after an hour of waiting, on a manual retry or a '
        'new job', () {
      _toastOverlay();
      const hour = Duration(hours: 1);
      Future<void> manualRetry(CloudMediaUploadQueueNotifier queue) =>
          queue.retryNow(ignoreBackoff: true);
      Future<void> newJob(CloudMediaUploadQueueNotifier queue) =>
          queue.enqueueJobForLocalBytes(
            strategyPublicId: 'strategy-a',
            assetPublicId: 'another',
            fileExtension: '.png',
          );
      expect(
        {
          for (final kind in _Undecidable.values)
            kind.name: [
              callsOver(kind,
                  storeOn: false, over: hour, thenAfter: manualRetry),
              callsOver(kind, storeOn: false, over: hour, thenAfter: newJob),
            ],
        },
        {
          'forbiddenIntent': [1, 1],
          'nullAnswer': [1, 1],
          'stagedWithNoReference': [1, 1],
        },
      );
    });

    for (final storeOn in [false, true]) {
      test(
          'asks the server less and less, an idle hour and an idle day, with '
          'the store ${storeOn ? 'on' : 'off'}, and a busy store changes '
          'nothing', () {
        _toastOverlay();
        const hour = Duration(hours: 1);
        const day = Duration(days: 1);
        expect(
          {
            for (final kind in _Undecidable.values)
              kind.name: [
                callsOver(kind, storeOn: storeOn, over: hour),
                callsOver(kind, storeOn: storeOn, over: day),
                callsOver(kind, storeOn: storeOn, over: hour, storeBusy: true),
              ],
          },
          {
            'forbiddenIntent': [10, 33, 10],
            'nullAnswer': [8, 31, 8],
            'stagedWithNoReference': [8, 31, 8],
          },
        );
      });
    }
  });

  group('a discard the app could not finish', () {
    CloudMediaUploadJob saved(String id) => CloudMediaUploadJob(
          jobId: id,
          accountId: 'account-a',
          strategyPublicId: 'strategy-a',
          assetPublicId: id,
          fileExtension: '.png',
          mimeType: 'image/png',
          referenceDurable: true,
          updatedAt: DateTime.utc(2026, 12, 1),
        );

    Future<void> withBytes(String id) async {
      final source = await PlacedImageProvider.getImageFile(
        strategyID: 'strategy-a',
        imageID: id,
        fileExtension: '.png',
      );
      await source.create(recursive: true);
      await source.writeAsBytes([1, 2, 3]);
      addTearDown(() async {
        if (await source.exists()) await source.delete();
      });
    }

    List<String> queued(MemoryDurableCloudMediaOutboxStore store) =>
        [for (final job in store.load().jobs) job.assetPublicId]..sort();

    test('leaves an upload whose picture the store holds free to upload',
        () async {
      _toastOverlay();
      await withBytes('held-image');
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      await mediaStore.put(saved('held-image'));
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        strategyOpen: false,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, ids) async => ids.toSet(),
        storePictures: (_, pictures) async =>
            PicturesHeld(pictures, complete: true),
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      repository.uploadsAsked.clear();
      expect(
        await queue.discardUnreferencedJobs(
          'strategy-a',
          accountId: 'account-a',
        ),
        UploadsDiscarded.someKept,
      );
      await queue.retryNow(ignoreBackoff: true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(queued(mediaStore), ['held-image']);
      expect(repository.uploadsAsked, contains('held-image'));
    });

    test(
        'whose removal threw, with uploads it never reached, removes them all '
        'on a later pass and uploads none of them', () async {
      _toastOverlay();
      await withBytes('first-image');
      await withBytes('second-image');
      final mediaStore = _FailingBatchStore();
      await mediaStore.put(saved('first-image'));
      await mediaStore.put(saved('second-image'));
      final repository = _UploadAskingRepository();
      final container = _container(
        mediaStore,
        strategyOpen: false,
        cloudReady: true,
        cloudEnabled: true,
        repository: repository,
        referenceLoader: (_, ids) async => ids.toSet(),
        storePictures: (_, __) async => PicturesHeld.nothing,
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      mediaStore.failRemove = true;
      expect(
        await queue.discardUnreferencedJobs(
          'strategy-a',
          accountId: 'account-a',
        ),
        UploadsDiscarded.removalFailed,
      );
      repository.uploadsAsked.clear();
      await queue.retryNow().then((_) {}, onError: (Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(repository.uploadsAsked, isEmpty);

      mediaStore.failRemove = false;
      await queue.retryNow();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(queued(mediaStore), isEmpty);
      expect(repository.uploadsAsked, isEmpty);
    });

    test(
        'that kept an upload staged in this run because the store could not '
        'tell removes it once the store can tell nothing holds it', () async {
      final mediaStore = MemoryDurableCloudMediaOutboxStore();
      var storeCanTell = false;
      final container = _container(
        mediaStore,
        cloudReady: true,
        referenceLoader: (_, __) async => <String>{},
        storePictures: (_, __) async =>
            storeCanTell ? PicturesHeld.nothing : PicturesHeld.unknown,
      );
      addTearDown(container.dispose);
      final queue = container.read(cloudMediaUploadQueueProvider.notifier);
      await queue.enqueuePlacedImageUpload(
        strategyPublicId: 'strategy-a',
        imagePublicId: 'kept-image',
        fileExtension: '.png',
      );
      expect(
        await queue.discardUnreferencedJobs(
          'strategy-a',
          accountId: 'account-a',
        ),
        UploadsDiscarded.someKept,
      );
      await queue.retryNow();
      expect(queued(mediaStore), ['kept-image']);

      storeCanTell = true;
      await queue.retryNow();
      expect(queued(mediaStore), isEmpty);
    });
  });
}

class _ForbiddenRepository extends _UploadRecordingRepository {
  @override
  Future<CloudImageUploadIntent> generateImageUploadUrl({
    required String strategyPublicId,
    required String assetPublicId,
    required String mimeType,
    required String fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    uploadedAssetIds.add(assetPublicId);
    throw const ConvexFunctionException(
      code: ConvexErrorCode.forbidden,
      rawCode: 'FORBIDDEN',
      message: 'Only an editor can upload to this strategy.',
    );
  }
}

enum _Undecidable { forbiddenIntent, nullAnswer, stagedWithNoReference }

class _HeldRemoveStore extends MemoryDurableCloudMediaOutboxStore {
  Completer<void>? removing;
  final removeStarted = Completer<void>();

  @override
  Future<void> remove(CloudMediaUploadJob job) async {
    final held = removing;
    if (held != null) {
      if (!removeStarted.isCompleted) removeStarted.complete();
      await held.future;
    }
    await super.remove(job);
  }
}

/// Records each upload the queue starts and refuses it, as if the network
/// dropped, so the job stays.
class _UploadRecordingRepository implements ConvexStrategyRepository {
  final List<String> uploadedAssetIds = [];

  @override
  Future<CloudImageUploadIntent> generateImageUploadUrl({
    required String strategyPublicId,
    required String assetPublicId,
    required String mimeType,
    required String fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    uploadedAssetIds.add(assetPublicId);
    throw StateError('network dropped');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A server whose content shows [referenced] images (null: it cannot tell
/// yet) and whose full snapshot shows none.
class _ReferencingRepository extends _UploadRecordingRepository {
  _ReferencingRepository(this.referenced);

  final Set<String>? referenced;

  @override
  Future<Set<String>?> fetchReferencedAssetIds(
    String strategyPublicId,
    Iterable<String> assetPublicIds,
  ) async =>
      referenced?.intersection(assetPublicIds.toSet());

  @override
  Future<RemoteFullStrategySnapshot> fetchFullSnapshot(
    String strategyPublicId, {
    String? shareToken,
    bool forOfflineCopy = false,
  }) async {
    final now = DateTime.utc(2026, 9, 3);
    return RemoteFullStrategySnapshot(
      header: RemoteStrategyHeader(
        publicId: strategyPublicId,
        name: 'Strategy A',
        mapData: 'ascent',
        revision: 1,
        createdAt: now,
        updatedAt: now,
      ),
      pages: const [],
      elementsByPage: const {},
      lineupsByPage: const {},
      assetsById: const {},
    );
  }
}
