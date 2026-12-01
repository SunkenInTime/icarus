import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart'
    show RemoteEditorSnapshot, RemoteStrategyHeader, RemoteStrategyShell;
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart' show PlacedImage;
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart' show StrategySource;
import 'package:icarus/widgets/strategy_access_watcher.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        CloudStrategy,
        Found,
        LibraryStore,
        MemoryEngine,
        MemoryStorage,
        PendingOp,
        Released,
        StorageExisted,
        StoreOpened,
        StoreNotOpened;
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

import 'sender_world.dart';
import 'server_fixtures.dart' show serverRows, strategyId;

class _Removed extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async {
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
          role: 'editor',
        ),
        pages: const [],
      ),
      activePage: null,
    );
  }

  void loseAccess() {
    state = const AsyncError(StrategyAccessLost(strategyId), StackTrace.empty);
  }
}

class _NothingInTheOldQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        clientId: 'test-client',
        durableLoaded: true,
      );
}

class _Refused extends Fake implements ConvexStrategyRepository {
  @override
  Future<RemoteStrategyShell> fetchShell(
    String strategyPublicId, {
    String? shareToken,
  }) async =>
      throw const ConvexFunctionException(
        code: ConvexErrorCode.forbidden,
        rawCode: 'FORBIDDEN',
        message: 'Forbidden',
      );
}

class _UploadsTheStoreDecides extends CloudMediaUploadQueueNotifier {
  _UploadsTheStoreDecides(this.store, this.waiting);

  final LibraryStore store;
  final List<CloudMediaUploadJob> waiting;

  @override
  CloudMediaUploadQueueState build() =>
      CloudMediaUploadQueueState(jobs: waiting, isProcessing: false);

  @override
  Future<bool> discardUnreferencedJobs(
    String strategyPublicId, {
    required String accountId,
  }) async {
    final kept = <CloudMediaUploadJob>[];
    for (final job in state.jobs) {
      if (job.strategyPublicId != strategyPublicId) {
        kept.add(job);
        continue;
      }
      final held =
          await picturesHeld(store, strategyPublicId, {job.assetPublicId});
      if (held.holds(job.assetPublicId) != false) kept.add(job);
    }
    state = CloudMediaUploadQueueState(jobs: kept, isProcessing: false);
    return kept.every((job) => job.strategyPublicId != strategyPublicId);
  }
}

final class _Fixed extends LibraryStoreNotifier {
  _Fixed(this.fixed);

  final LibraryStoreState fixed;

  @override
  LibraryStoreState build() => fixed;
}

CloudMediaUploadJob _upload(String strategy) => CloudMediaUploadJob(
      jobId: 'upload-$strategy',
      accountId: 'account-a',
      strategyPublicId: strategy,
      assetPublicId: 'image-$strategy',
      fileExtension: '.png',
      mimeType: 'image/png',
      updatedAt: DateTime.utc(2026, 11, 30),
    );

MemoryStorage _accessLostWithWorkHeld({List<PlacedImage> images = const []}) {
  final storage = MemoryStorage();
  inWorld(
    (world) => world.loseAccessWithWorkHeld(),
    storage: storage,
    server: FakeServer()..rows[strategyId] = serverRows(images: images),
  );
  return storage;
}

Finder _toastContaining(String text) => find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data?.contains(text) ?? false),
      skipOffstage: false,
    );

Future<void> _clearToasts(WidgetTester tester) async {
  toastification.dismissAll(delayForAnimation: false);
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

typedef _Opened = ({
  ProviderContainer container,
  LibraryStore store,
  List<int> leaves,
});

Future<_Opened> _open(
  WidgetTester tester, {
  List<CloudMediaUploadJob> Function()? uploads,
  List<PlacedImage> images = const [],
}) async {
  final storage = _accessLostWithWorkHeld(images: images);
  final store = (await tester.runAsync(() async {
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
  final container = ProviderContainer(overrides: [
    remoteEditorSnapshotProvider.overrideWith(_Removed.new),
    strategyOpQueueProvider.overrideWith(_NothingInTheOldQueue.new),
    cloudMediaUploadQueueProvider.overrideWith(
      () => _UploadsTheStoreDecides(store, uploads?.call() ?? const []),
    ),
    convexStrategyRepositoryProvider.overrideWithValue(_Refused()),
    libraryStoreProvider.overrideWith(
      () => _Fixed(LibraryStoreReady(
        const StoreDatabase('icarus-library'),
        store,
        const StorageExisted(),
        const [],
        () async => const Released(),
      )),
    ),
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
  final leaves = <int>[];
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: ToastificationWrapper(
      child: ShadApp(
        home: StrategyAccessWatcher(
          onLeave: () async => leaves.add(1),
          child: const Scaffold(),
        ),
      ),
    ),
  ));
  return (container: container, store: store, leaves: leaves);
}

Future<List<String>> _pending(
  WidgetTester tester,
  LibraryStore store,
  String strategy,
) async =>
    (await tester.runAsync<List<String>>(() async {
      final read = await store.readStrategy(strategy);
      final cloud = (read as Found).value.sync as CloudStrategy;
      return [
        for (final entry in cloud.queue.entries)
          if (entry is PendingOp) entry.id,
      ];
    }))!;

Future<void> _loseAccess(
    WidgetTester tester, ProviderContainer container) async {
  (container.read(remoteEditorSnapshotProvider.notifier) as _Removed)
      .loseAccess();
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

Future<void> _discard(WidgetTester tester) async {
  await tester.tap(find.text('Discard'));
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets(
      'with only store work waiting, the dialog counts it and its Discard '
      'gives it up', (tester) async {
    final (:container, :store, :leaves) = await _open(tester);
    expect(await _pending(tester, store, strategyId), ['move-2']);

    await _loseAccess(tester, container);
    expect(find.text('Discard'), findsOneWidget);
    expect(
      find.text(
        'The owner removed you from "Retake B", or stopped sharing it. '
        "1 change you made here hasn't reached the cloud and can't be saved.",
      ),
      findsOneWidget,
    );

    await _discard(tester);
    expect(await _pending(tester, store, strategyId), isEmpty);
    expect(await _pending(tester, store, otherStrategy), ['rename-other']);
    expect(leaves, [1]);
    expect(_toastContaining("Couldn't"), findsNothing);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'with an upload also waiting, Discard gives up both and never sends the '
      'player to the library', (tester) async {
    final (:container, :store, :leaves) = await _open(
      tester,
      uploads: () => [_upload(strategyId), _upload(otherStrategy)],
    );

    await _loseAccess(tester, container);
    final counted = find
        .text(
          'The owner removed you from "Retake B", or stopped sharing it. '
          "2 changes you made here haven't reached the cloud and can't be "
          'saved.',
        )
        .evaluate()
        .length;

    await _discard(tester);
    expect(_toastContaining('Try again from the library'), findsNothing);
    expect(_toastContaining("Couldn't"), findsNothing);
    expect(await _pending(tester, store, strategyId), isEmpty);
    expect(await _pending(tester, store, otherStrategy), ['rename-other']);
    expect(
      [
        for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
          job.strategyPublicId,
      ],
      [otherStrategy],
    );
    expect(counted, 1);
    expect(leaves, [1]);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'an upload the strategy still uses stays queued after Discard, and the '
      'toast says the strategy still uses it', (tester) async {
    final (:container, :store, :leaves) = await _open(
      tester,
      images: [
        PlacedImage(
          id: 'kept-image',
          position: const Offset(300, 300),
          aspectRatio: 1,
          scale: 100,
          fileExtension: '.png',
        ),
      ],
      uploads: () => [
        CloudMediaUploadJob(
          jobId: 'upload-kept',
          accountId: 'account-a',
          strategyPublicId: strategyId,
          assetPublicId: 'kept-image',
          fileExtension: '.png',
          mimeType: 'image/png',
          updatedAt: DateTime.utc(2026, 11, 30),
        ),
      ],
    );

    await _loseAccess(tester, container);
    await _discard(tester);

    expect(await _pending(tester, store, strategyId), isEmpty);
    expect(
      [
        for (final job in container.read(cloudMediaUploadQueueProvider).jobs)
          job.assetPublicId,
      ],
      ['kept-image'],
    );
    expect(
      _toastContaining(
        'Changes discarded. 1 image you added is kept because the strategy '
        'still uses it.',
      ),
      findsOneWidget,
    );
    expect(leaves, [1]);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });
}
