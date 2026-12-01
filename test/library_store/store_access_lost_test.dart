import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart'
    show RemoteEditorSnapshot, RemoteStrategyHeader, RemoteStrategyShell;
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/collab_models.dart' as old;
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart'
    as old;
import 'package:icarus/const/placed_classes.dart' show PlacedImage;
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart'
    show StoreMatchesServer, storeAheadOfServerIn;
import 'package:icarus/strategy/strategy_page_models.dart' show StrategySource;
import 'package:icarus/widgets/strategy_access_watcher.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        Account,
        BatchRefusal,
        CloudStrategy,
        Found,
        LibraryStore,
        MemoryEngine,
        MemoryStorage,
        NoAnswer,
        PendingOp,
        Released,
        SignedInAs,
        Standing,
        StorageExisted,
        StoreOpened,
        StoreNotOpened,
        standingOf,
        strategyArea;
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

class _OneChangeInTheOldQueue extends StrategyOpQueueNotifier {
  _OneChangeInTheOldQueue({this.discardWorks = true});

  final bool discardWorks;
  final discarded = <String>[];

  @override
  StrategyOpQueueState build() => StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        clientId: 'test-client',
        durableLoaded: true,
        pausedByEntityKey: {
          const old.EntitySyncKey.strategy(): const old.QueuedEntityIntent(
            entityKey: old.EntitySyncKey.strategy(),
            pending: old.PendingOp(
              op: old.StrategyPatchOp(
                opId: 'old-1',
                payload: <String, dynamic>{'name': 'kept'},
                expectedStrategyRevision: 1,
              ),
              clientId: 'test-client',
            ),
          ),
        },
      );

  @override
  Future<bool> discardUnsendableWork(
    String strategyPublicId, {
    required String accountId,
  }) async {
    discarded.add('$accountId/$strategyPublicId');
    return discardWorks;
  }
}

class _Refused extends Fake implements ConvexStrategyRepository {
  _Refused(this.code);

  final ConvexErrorCode code;

  @override
  Future<RemoteStrategyShell> fetchShell(
    String strategyPublicId, {
    String? shareToken,
  }) async =>
      throw ConvexFunctionException(
        code: code,
        rawCode: code.wireName,
        message: code.wireName,
      );
}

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
      if (job.strategyPublicId != strategyPublicId) {
        kept.add(job);
        continue;
      }
      final held =
          await picturesHeld(store, strategyPublicId, {job.assetPublicId});
      if (held.holds(job.assetPublicId) != false) kept.add(job);
    }
    state = CloudMediaUploadQueueState(jobs: kept, isProcessing: false);
    return kept.every((job) => job.strategyPublicId != strategyPublicId)
        ? UploadsDiscarded.allRemoved
        : UploadsDiscarded.someKept;
  }
}

final class _Stores extends LibraryStoreNotifier {
  _Stores(this.first);

  final LibraryStore first;

  @override
  LibraryStoreState build() => _ready(first);

  void use(LibraryStore store) => state = _ready(store);

  void stop() => state = LibraryStoreStopped(
        const StoreDatabase('icarus-library'),
        const NoAnswer('a write', Duration(seconds: 1)),
        () async => const Released(),
      );

  static LibraryStoreState _ready(LibraryStore store) => LibraryStoreReady(
        const StoreDatabase('icarus-library'),
        store,
        const StorageExisted(),
        const [],
        () async => const Released(),
      );
}

MemoryStorage _copyOf(MemoryStorage storage) => MemoryStorage({
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    });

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
  MemoryStorage? storage,
  ConvexErrorCode refusal = ConvexErrorCode.forbidden,
  StrategyOpQueueNotifier Function()? oldQueue,
}) async {
  final store = await _storeOn(
    tester,
    storage ?? _accessLostWithWorkHeld(images: images),
  );
  final container = ProviderContainer(overrides: [
    remoteEditorSnapshotProvider.overrideWith(_Removed.new),
    strategyOpQueueProvider.overrideWith(oldQueue ?? _NothingInTheOldQueue.new),
    cloudMediaUploadQueueProvider.overrideWith(
      () => _UploadsTheStoreDecides(uploads?.call() ?? const []),
    ),
    convexStrategyRepositoryProvider.overrideWithValue(_Refused(refusal)),
    libraryStoreProvider.overrideWith(() => _Stores(store)),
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

  testWidgets(
      'a strategy deleted on the server, its edit held, is given up by '
      'Discard and then reads as saved', (tester) async {
    final storage = MemoryStorage();
    inWorld((world) {
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.server.rows.remove(strategyId);
      world.sender.release();
      world.settle(const Duration(minutes: 2));
      expect(standingOf(world.cloud().queue), Standing.deletedOnServer);
    }, storage: storage);
    final (:container, :store, :leaves) = await _open(
      tester,
      storage: storage,
      refusal: ConvexErrorCode.notFound,
    );
    expect(await _pending(tester, store, strategyId), ['move-1']);

    await _loseAccess(tester, container);
    await _discard(tester);

    expect(await _pending(tester, store, strategyId), isEmpty);
    expect(
      storeAheadOfServerIn(store, strategyId, SignedInAs(Account('account-a'))),
      isA<StoreMatchesServer>(),
    );
    expect(_toastContaining("Couldn't"), findsNothing);
    expect(leaves, [1]);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'a press before the store records the refusal gives up nothing and '
      'says so, and a press after it discards', (tester) async {
    final later = MemoryStorage();
    late final MemoryStorage early;
    inWorld((world) {
      world.settle();
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.settle();
      early = _copyOf(later);
      world.server
        ..answerWith(
          strategyId,
          const StoreBatchRefusedWhole(BatchRefusal.editAccessRemoved,
              point: stampedWhenAnswered),
        )
        ..overrideRead = (call) => const StoreReadRefused(
              StoreReadRefusal.forbidden,
              'forbidden',
              point: stampedWhenAnswered,
            );
      world.sender.release();
      world.settle(const Duration(minutes: 2));
      expect(standingOf(world.cloud().queue), Standing.editAccessLost);
    }, storage: later);
    final (:container, :store, :leaves) = await _open(
      tester,
      storage: early,
      uploads: () => [_upload(strategyId)],
    );

    await _loseAccess(tester, container);
    await _discard(tester);
    expect(
      _toastContaining(
        "Couldn't discard your changes. They're still on this computer.",
      ),
      findsOneWidget,
    );
    expect(find.text('Discard'), findsOneWidget);
    expect(await _pending(tester, store, strategyId), ['move-1']);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));
    expect(leaves, isEmpty);
    await _clearToasts(tester);

    await tester.runAsync(store.close);
    final refused = await _storeOn(tester, later);
    (container.read(libraryStoreProvider.notifier) as _Stores).use(refused);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.text(
        'The owner removed you from "Retake B", or stopped sharing it. '
        "2 changes you made here haven't reached the cloud and can't be "
        'saved.',
      ),
      findsOneWidget,
    );
    await _discard(tester);
    expect(await _pending(tester, refused, strategyId), isEmpty);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
    expect(_toastContaining("Couldn't"), findsNothing);
    expect(leaves, [1]);
    await _clearToasts(tester);
    await tester.runAsync(refused.close);
  });

  testWidgets(
      'with the store unable to read the strategy\'s work, the dialog says so, '
      'claims no number and offers no Discard', (tester) async {
    final contents = _accessLostWithWorkHeld().contents;
    final unreadable = MemoryStorage({
      ...contents,
      strategyArea(strategyId): {
        ...contents[strategyArea(strategyId)]!,
        'pending/${'7'.padLeft(16, '0')}': '{"version":99}',
      },
    });
    final (:container, :store, :leaves) =
        await _open(tester, storage: unreadable);

    await _loseAccess(tester, container);
    expect(
      find.text(
        'Icarus can\'t read some changes saved on this computer, so it can\'t '
        'send them. They stay on this computer.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
          'The owner removed you from "Retake B", or stopped sharing it.'),
      findsOneWidget,
    );
    expect(_toastContaining('0 changes'), findsNothing);
    expect(find.text('Discard'), findsNothing);
    await tester.tap(find.text('Back to library'));
    await tester.pumpAndSettle();
    expect(leaves, [1]);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'a store that stops before the press removes nothing and says the '
      'changes were not discarded', (tester) async {
    final (:container, :store, :leaves) = await _open(
      tester,
      uploads: () => [_upload(strategyId)],
    );

    await _loseAccess(tester, container);
    expect(find.text('Discard'), findsOneWidget);
    (container.read(libraryStoreProvider.notifier) as _Stores).stop();
    await tester.pump();
    await _discard(tester);

    expect(
      _toastContaining(
        "Couldn't discard your changes. They're still on this computer.",
      ),
      findsOneWidget,
    );
    expect(await _pending(tester, store, strategyId), ['move-2']);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));
    expect(leaves, isEmpty);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });

  MemoryStorage unreadableStorage() {
    final contents = _accessLostWithWorkHeld().contents;
    return MemoryStorage({
      ...contents,
      strategyArea(strategyId): {
        ...contents[strategyArea(strategyId)]!,
        'pending/${'7'.padLeft(16, '0')}': '{"version":99}',
      },
    });
  }

  testWidgets(
      'with the store\'s work unknown and one change in the old queue, no '
      'Discard is offered', (tester) async {
    final oldQueue = _OneChangeInTheOldQueue();
    final (:container, :store, :leaves) = await _open(
      tester,
      storage: unreadableStorage(),
      oldQueue: () => oldQueue,
    );

    await _loseAccess(tester, container);
    expect(find.text('Discard'), findsNothing);
    expect(
      find.text(
        'Icarus can\'t read some changes saved on this computer, so it can\'t '
        'send them. They stay on this computer.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Back to library'));
    await tester.pumpAndSettle();
    expect(oldQueue.discarded, isEmpty);
    expect(leaves, [1]);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'a store whose work becomes unknown at the press removes nothing from '
      'either queue and says not discarded', (tester) async {
    final oldQueue = _OneChangeInTheOldQueue();
    final (:container, :store, :leaves) = await _open(
      tester,
      oldQueue: () => oldQueue,
    );

    await _loseAccess(tester, container);
    expect(find.text('Discard'), findsOneWidget);
    final unknown = await _storeOn(tester, unreadableStorage());
    (container.read(libraryStoreProvider.notifier) as _Stores).use(unknown);
    await _discard(tester);

    expect(
      _toastContaining(
        "Couldn't discard your changes. They're still on this computer.",
      ),
      findsOneWidget,
    );
    expect(oldQueue.discarded, isEmpty);
    expect(await _pending(tester, store, strategyId), ['move-2']);
    expect(leaves, isEmpty);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
    await tester.runAsync(unknown.close);
  });

  testWidgets(
      'an old-queue discard that fails after the store gave up its work says '
      'the discard could not be confirmed, and leaves the uploads',
      (tester) async {
    final oldQueue = _OneChangeInTheOldQueue(discardWorks: false);
    final (:container, :store, :leaves) = await _open(
      tester,
      oldQueue: () => oldQueue,
      uploads: () => [_upload(strategyId)],
    );

    await _loseAccess(tester, container);
    await _discard(tester);

    expect(oldQueue.discarded, ['account-a/$strategyId']);
    expect(await _pending(tester, store, strategyId), isEmpty);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));
    expect(
      _toastContaining(
        "Couldn't confirm if your changes were discarded. They may still be on "
        'this computer.',
      ),
      findsOneWidget,
    );
    expect(_toastContaining("Couldn't discard your changes."), findsNothing);
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });

  testWidgets(
      'an old-queue discard that fails with nothing held in the store says '
      'nothing was discarded', (tester) async {
    final storage = MemoryStorage();
    inWorld((_) {}, storage: storage, addStrategy: false);
    final oldQueue = _OneChangeInTheOldQueue(discardWorks: false);
    final (:container, :store, :leaves) = await _open(
      tester,
      storage: storage,
      oldQueue: () => oldQueue,
      uploads: () => [_upload(strategyId)],
    );

    await _loseAccess(tester, container);
    await _discard(tester);

    expect(oldQueue.discarded, ['account-a/$strategyId']);
    expect(container.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));
    expect(
      _toastContaining(
        "Couldn't discard your changes. They're still on this computer.",
      ),
      findsOneWidget,
    );
    await _clearToasts(tester);
    await tester.runAsync(store.close);
  });
}
