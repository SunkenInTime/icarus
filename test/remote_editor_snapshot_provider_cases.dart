import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/providers/collab/editor_subscriptions_provider.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/library_store/library_store_open.dart' show appCanRead;
import 'package:icarus/library_store/live_results.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/live_watch.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/open_seen.dart' show Changed;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'opens_now_support.dart';

EditorSubscriptions _subscriptions(Ref ref) => StampedSubscriptions(
      ref.watch(convexStrategyRepositoryProvider),
      accountSubject: () => null,
      live: const NoLiveResults(),
      canRead: appCanRead,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'the end of the shown page\'s watch is reported, and changes nothing '
      'else', () async {
    final printed = <String>[];
    final printBefore = debugPrint;
    final echoBefore = AppErrorReporter.echoToConsole;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) printed.add(message);
    };
    AppErrorReporter.echoToConsole = true;
    addTearDown(() {
      debugPrint = printBefore;
      AppErrorReporter.echoToConsole = echoBefore;
    });
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'a');
    final watches = repository.watchedPages.length;
    final shown = container.read(remoteEditorSnapshotProvider);

    await repository.pageStreams['a']!.close();
    await _settle();

    expect(
      printed,
      contains(contains('The watch of a ended')),
    );
    expect(repository.watchedPages, hasLength(watches));
    expect(container.read(remoteEditorSnapshotProvider), same(shown));
  });

  test('a refresh after a failed page selection keeps its one live read',
      () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'a');

    // A teammate deletes page a; reading b, where the editor moves, fails.
    repository.failPageReads = true;
    repository.shells.add(_shell(['b']));
    await _settle();
    expect(remote.activePagePublicId, 'b');
    expect(repository.watchedPages.where((id) => id == 'b'), hasLength(1));

    repository.failPageReads = false;
    await Future.wait([remote.refresh(), remote.refresh()]);
    expect(repository.watchedPages.where((id) => id == 'b'), hasLength(1));
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .revision,
      1,
    );

    repository.pageStreams['b']!.add(_page('b', revision: 2));
    await _settle();
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .revision,
      2,
    );
  });

  test('a strategy closed while it was still opening stays closed', () async {
    // The editor's loading screen has a working home button, so a reader can
    // leave before the first read answers. The late answer used to open the
    // strategy anyway, with no editor showing it, and start its live reads.
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);

    final gate = Completer<void>();
    repository.pageReadGate = gate;
    final opening = remote.openStrategy('strategy', activePagePublicId: 'a');
    await _settle();
    remote.clear();
    gate.complete();
    await opening;

    expect(container.read(remoteEditorSnapshotProvider).valueOrNull, isNull);
    expect(repository.shells.hasListener, isFalse);
    expect(repository.watchedPages, isEmpty);
  });

  test('a server source closed while its watch is starting watches nothing',
      () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    final source = ServerDrawSource(
      remote,
      strategyPublicId: 'strategy',
      activePagePublicId: 'a',
    );

    final watching = source.watch();
    source.close();
    await watching;
    await _settle();

    expect(repository.shells.hasListener, isFalse);
    expect(repository.watchedPages, isEmpty);
  });

  test(
      'a strategy whose page list has arrived and whose shown page has not is '
      'still opening: the editor shows its loading face, not a page', () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);

    final gate = Completer<void>();
    repository.pageReadGate = gate;
    final opening = remote.openStrategy('strategy', activePagePublicId: 'a');
    await _settle();
    expect(container.read(remoteEditorSnapshotProvider).isLoading, isTrue);
    expect(container.read(remoteEditorSnapshotProvider).valueOrNull, isNull);
    gate.complete();
    await opening;
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .publicId,
      'a',
    );
  });

  test('a restored page is read fresh with the shell and watched again',
      () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'a');
    // A teammate deletes page a; the editor's live read moves to b.
    repository.shells.add(_shell(['b']));
    await _settle();
    expect(remote.activePagePublicId, 'b');

    // Restored on the server; the shell watched has not caught up yet.
    await remote.showRestoredPage('a');

    final snapshot = container.read(remoteEditorSnapshotProvider).valueOrNull;
    expect(snapshot?.activePage?.page.publicId, 'a');
    expect(snapshot?.pages.map((page) => page.publicId), ['a', 'b']);
    expect(repository.watchedPages.last, 'a');
    repository.pageStreams['a']!.add(_page('a', revision: 2));
    await _settle();
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .revision,
      2,
    );
  });

  test('a read from before a restore finishing late changes nothing', () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'a');
    repository.shells.add(_shell(['b'], revision: 2));
    await _settle();

    // Restoring bumped the strategy's revision.
    repository.shellRevision = 3;
    // A refresh starts while the page is still deleted...
    final gate = Completer<void>();
    repository.staleShellGate = gate;
    final stale = remote.refresh();
    await remote.showRestoredPage('a');
    gate.complete();
    await stale;
    // The watched shell's last push, from before the restore, arrives late.
    repository.shells.add(_shell(['b'], revision: 2));
    await _settle();

    final snapshot = container.read(remoteEditorSnapshotProvider).valueOrNull;
    expect(snapshot?.activePage?.page.publicId, 'a');
    expect(snapshot?.pages.map((page) => page.publicId), ['a', 'b']);
    expect(remote.activePagePublicId, 'a');
  });

  test('a refresh never replaces a newer shell the live read brought',
      () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'b');

    // A refresh reads the shell from while a was deleted, then waits on b.
    repository.shellRevision = 2;
    repository.failPageReads = false;
    final gate = Completer<void>();
    repository.pageReadGate = gate;
    final refresh = remote.refresh();
    await _settle();
    // Meanwhile a teammate restores a; the live read brings it.
    repository.shells.add(_shell(['a', 'b'], revision: 3));
    await _settle();
    gate.complete();
    await refresh;

    final snapshot = container.read(remoteEditorSnapshotProvider).valueOrNull;
    expect(snapshot?.header.revision, 3);
    expect(snapshot?.pages.map((page) => page.publicId), ['a', 'b']);
  });

  test('a page read a restore overtook failing late changes nothing', () async {
    final repository = _Repository();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(_ReadyAuthProvider.new),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);
    await remote.openStrategy('strategy', activePagePublicId: 'a');

    // A is deleted: the editor starts reading b, slowly, and it will fail.
    final gate = Completer<void>();
    repository.pageReadGate = gate;
    repository.failNextRead.add('b');
    final selectB = remote.setActivePage('b');
    await _settle();
    await remote.showRestoredPage('a');
    gate.complete();
    await selectB;

    final state = container.read(remoteEditorSnapshotProvider);
    expect(state.hasError, isFalse);
    expect(state.valueOrNull?.activePage?.page.publicId, 'a');
    repository.pageStreams['a']!.add(_page('a', revision: 2));
    await _settle();
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .revision,
      2,
    );
  });

  test('a signed-out reader on a share link reads through the link', () async {
    final repository = _Repository();
    final auth = _SignedOutAuthProvider();
    final container = ProviderContainer(overrides: [
      convexStrategyRepositoryProvider.overrideWithValue(repository),
      editorSubscriptionsProvider.overrideWith(
        _subscriptions,
      ),
      authProvider.overrideWith(() => auth),
      strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    container.read(shareLinkViewProvider.notifier).state =
        (strategyPublicId: 'strategy', token: 'ICR-LINK');
    final remote = container.read(remoteEditorSnapshotProvider.notifier);
    await container.read(remoteEditorSnapshotProvider.future);

    await remote.openStrategy('strategy');
    expect(repository.readTokens, isNotEmpty);
    expect(repository.readTokens, everyElement('ICR-LINK'));

    // A refusal is the link's, not a broken session: there is no session,
    // so no auth incident opens, and the editor sees the error itself.
    repository.shellError = const ConvexFunctionException(
      code: ConvexErrorCode.unauthenticated,
      rawCode: 'UNAUTHENTICATED',
      message: 'Unauthenticated',
    );
    await remote.refresh();
    expect(auth.unauthenticatedReports, 0);
    expect(container.read(remoteEditorSnapshotProvider).hasError, isTrue);

    repository.shellError = const ConvexFunctionException(
      code: ConvexErrorCode.shareLinkRevoked,
      rawCode: 'SHARE_LINK_REVOKED',
      message: 'Share link revoked',
    );
    await remote.refresh();
    expect(auth.unauthenticatedReports, 0);
    expect(
      isShareLinkRevokedError(
        container.read(remoteEditorSnapshotProvider).error!,
      ),
      isTrue,
    );

    // A strategy opened any other way reads with the reader's own access.
    repository.shellError = null;
    repository.readTokens.clear();
    await remote.openStrategy('another-strategy');
    expect(repository.readTokens, everyElement(isNull));
  });

  group('checking which images to upload', () {
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

    // The editor lays out the pages it opens.
    setUpAll(() => CoordinateSystem(playAreaSize: const Size(1920, 1080)));

    // Like every desktop, this one keeps the image files of the strategy.
    Future<(ProviderContainer, _EnqueueRecordingMediaQueue)> desktop(
      _Repository repository, {
      StrategyOpQueueNotifier Function()? queue,
      List<Override> overrides = const [],
    }) async {
      final dir = await Directory.systemTemp.createTemp('remote_editor_media');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(pathProvider, (_) async => dir.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(pathProvider, null);
        await pumpEventQueue();
        await dir.delete(recursive: true);
      });
      for (final id in ['image-a', 'image-b']) {
        await PlacedImageProvider.writeImageBytes(
          imageBytes: Uint8List.fromList([137, 80, 78, 71]),
          strategyID: 'strategy',
          imageID: id,
          fileExtension: '.png',
        );
      }
      final mediaQueue = _EnqueueRecordingMediaQueue();
      final container = ProviderContainer(overrides: [
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        editorSubscriptionsProvider.overrideWith(
          _subscriptions,
        ),
        authProvider.overrideWith(_ReadyAuthProvider.new),
        strategyOpQueueProvider.overrideWith(queue ?? _IdleOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(() => mediaQueue),
        cloudMediaAccountIdProvider.overrideWithValue('account-a'),
        durableCloudMediaOutboxStoreProvider
            .overrideWithValue(MemoryDurableCloudMediaOutboxStore()),
        imageFilesOnDeviceProvider.overrideWithValue(true),
        convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
        ...overrides,
      ]);
      addTearDown(container.dispose);
      return (container, mediaQueue);
    }

    // Page a shows image-a, whose picture the server already serves.
    Future<(ProviderContainer, _EnqueueRecordingMediaQueue)> openOnPageA(
      _Repository repository,
    ) async {
      final (container, mediaQueue) = await desktop(repository);
      repository.pageSnapshots['a'] = _page(
        'a',
        images: [_image('image-a')],
        assets: [_activeAsset('image-a')],
      );
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      await container.read(remoteEditorSnapshotProvider.future);
      await remote.openStrategy('strategy', activePagePublicId: 'a');
      container
          .read(placedImageProvider.notifier)
          .fromHive([_image('image-a')]);
      await mediaQueue.reconciled();
      expect(mediaQueue.enqueued, isEmpty);
      return (container, mediaQueue);
    }

    test('switching from a page with an image to one without uploads nothing',
        () async {
      final repository = _Repository();
      final (container, mediaQueue) = await openOnPageA(repository);

      // While page b is read, the canvas still shows page a.
      await container
          .read(remoteEditorSnapshotProvider.notifier)
          .setActivePage('b');
      await mediaQueue.reconciled();

      expect(container.read(placedImageProvider).images.map((i) => i.id),
          ['image-a']);
      expect(mediaQueue.checked.last, 'images [], assets []');
      expect(mediaQueue.enqueued, isEmpty);
    });

    test("switching pages checks the next page's own images", () async {
      final repository = _Repository();
      final (container, mediaQueue) = await openOnPageA(repository);
      // Page b shows a copy of image-a, so its assets are page a's, and
      // image-b, whose upload never reached the server.
      repository.pageSnapshots['b'] = _page(
        'b',
        images: [
          _image('image-a-copy', assetId: 'image-a'),
          _image('image-b'),
        ],
        assets: [_activeAsset('image-a')],
      );

      await container
          .read(remoteEditorSnapshotProvider.notifier)
          .setActivePage('b');
      await mediaQueue.reconciled();

      expect(mediaQueue.enqueued, ['image-b']);
    });

    test('opening a strategy on a later page uploads nothing again', () async {
      final repository = _Repository();
      // Page b, not the first page, shows image-b, already on the server.
      repository.pageSnapshots['b'] = _page(
        'b',
        images: [_image('image-b')],
        assets: [_activeAsset('image-b')],
      );
      final (container, mediaQueue) = await desktop(repository);
      await container.read(remoteEditorSnapshotProvider.future);

      await container
          .read(strategyProvider.notifier)
          .openCloudStrategy('strategy', pageId: 'b');
      await mediaQueue.reconciled();

      expect(container.read(placedImageProvider).images.map((i) => i.id),
          ['image-b']);
      expect(mediaQueue.enqueued, isEmpty);
    });

    test(
        'a page of the strategy being left, clicked while a cloud open of '
        'another strategy reads, leaves that open to finish and queues '
        'nothing for the strategy opened', () async {
      final repository = _Repository();
      repository.pageSnapshots['a'] = _page(
        'a',
        images: [_image('image-a')],
        assets: [_activeAsset('image-a')],
      );
      final (container, _) = await desktop(repository);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);
      expect(container.read(placedImageProvider).images, isNotEmpty);
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>()
            .having((shows) => shows.strategyId, 'strategy', 'strategy')
            .having((shows) => shows.pageId, 'page', 'a'),
      );

      final disk = await Directory.systemTemp.createTemp('cloud_open_window');
      addTearDown(() => disk.delete(recursive: true));
      final reached = Completer<void>();
      final held = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, (_) async {
        if (!reached.isCompleted) {
          reached.complete();
          await held.future;
        }
        return disk.path;
      });
      final opening = strategies.openCloudStrategy('other');
      await reached.future;
      expect(container.read(strategyProvider).strategyId, 'strategy',
          reason: 'while the open waits, the strategy left is still open');
      final switching = strategies.selectPage('b');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      held.complete();
      await opening;
      await switching;

      expect(
        container.read(strategyOpQueueProvider).accountOutbox.workCount,
        0,
      );
      expect(container.read(strategyProvider).strategyId, 'other');
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        'other-a',
      );
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>()
            .having((shows) => shows.strategyId, 'strategy', 'other')
            .having((shows) => shows.pageId, 'page', 'other-a'),
      );
    });

    test(
        'a change to the page left that arrives on its old watch after the '
        'page switched to is shown never replaces it', () async {
      final repository = _Repository()..pageIds = ['a', 'b'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      expect(
        await container
            .read(strategyProvider.notifier)
            .openCloudStrategy('strategy'),
        isTrue,
      );
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      expect(repository.pageStreams['a']?.hasListener, isTrue);

      final canvasBefore = container.read(canvasShowsProvider);
      remote.showFetchedPage(await remote.fetchPage('b'));
      repository.pageStreams['a']!.add(_page(
        'a',
        revision: 2,
        images: [_image('added-to-a-elsewhere')],
        assets: [_activeAsset('added-to-a-elsewhere')],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final shown =
          container.read(remoteEditorSnapshotProvider).valueOrNull!.activePage!;
      expect(shown.page.publicId, 'b');
      expect(container.read(canvasShowsProvider), canvasBefore);
      expect(
        container.read(placedImageProvider).images.map((image) => image.id),
        isNot(contains('added-to-a-elsewhere')),
      );
    });

    test(
        'showing a page made on this device and not on the server yet stops '
        'watching the page left, and watches nothing in its place', () async {
      final repository = _Repository()..pageIds = ['a', 'b'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      expect(
        await container
            .read(strategyProvider.notifier)
            .openCloudStrategy('strategy'),
        isTrue,
      );
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      expect(repository.pageStreams['a']?.hasListener, isTrue);
      final drawn = _page('made-here');
      final watchesBefore = repository.watchedPages.length;

      remote.showFetchedPage(RemotePageSnapshot(
        page: drawn.page,
        content: drawn.content,
        elements: drawn.elements,
        lineups: drawn.lineups,
        assetsById: drawn.assetsById,
        madeHere: true,
      ));

      await remote.watchShownPage();
      expect(repository.pageStreams['a']!.hasListener, isFalse);
      expect(repository.watchedPages.skip(watchesBefore), isEmpty);
    });

    test(
        'when the page switched to cannot start being watched, twice, it is '
        'watched on the next try, and a refresh keeps it watched', () async {
      final repository = _Repository()..pageIds = ['a', 'b'];
      repository.failingWatches['b'] = 2;
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      await container
          .read(strategyPageSessionProvider.notifier)
          .setActivePage('b');
      await _until(() => repository.pageStreams['b']?.hasListener ?? false);
      expect(repository.failingWatches['b'], 0);
      expect(repository.pageStreams['b']!.hasListener, isTrue);

      await container.read(remoteEditorSnapshotProvider.notifier).refresh();
      expect(repository.pageStreams['b']!.hasListener, isTrue);
      repository.pageStreams['b']!.add(_page(
        'b',
        revision: 2,
        images: [_image('added-by-a-teammate')],
        assets: [_activeAsset('added-by-a-teammate')],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        container.read(placedImageProvider).images.map((image) => image.id),
        contains('added-by-a-teammate'),
      );
    });

    test(
        'a page switched to while the watch of the page before last is still '
        'ending, whose end then fails, is watched, and stops being watched '
        'on the next switch', () async {
      final repository = _Repository()..pageIds = ['a', 'b', 'c'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);
      final session = container.read(strategyPageSessionProvider.notifier);

      final endingA = Completer<void>();
      repository.unwatchGate = endingA;
      await session.setActivePage('b');
      await repository.unwatchHeld.future;
      await session.setActivePage('c');
      endingA.completeError(StateError('the server did not let go of a'));
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(container.read(strategyPageSessionProvider).activePageId, 'c');
      expect(repository.pageStreams['c']!.hasListener, isTrue);
      expect(repository.pageStreams['b']?.hasListener ?? false, isFalse);

      await session.setActivePage('a');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(repository.pageStreams['c']!.hasListener, isFalse);
      expect(repository.pageStreams['a']!.hasListener, isTrue);
    });

    test(
        'a page shown while the watch of a page left for one made here is '
        'still ending, whose end then fails, is watched, and stops being '
        'watched on the next switch', () async {
      final repository = _Repository()..pageIds = ['a', 'b', 'c'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      expect(
        await container
            .read(strategyProvider.notifier)
            .openCloudStrategy('strategy'),
        isTrue,
      );
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      final drawn = _page('made-here');

      final endingA = Completer<void>();
      repository.unwatchGate = endingA;
      remote.showFetchedPage(RemotePageSnapshot(
        page: drawn.page,
        content: drawn.content,
        elements: drawn.elements,
        lineups: drawn.lineups,
        assetsById: drawn.assetsById,
        madeHere: true,
      ));
      final watchingMadeHere = remote.watchShownPage();
      await repository.unwatchHeld.future;
      remote.showFetchedPage(await remote.fetchPage('c'));
      final watchingC = remote.watchShownPage();
      endingA.completeError(StateError('the server did not let go of a'));
      await watchingMadeHere;
      await watchingC;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(repository.pageStreams['c']!.hasListener, isTrue);

      remote.showFetchedPage(await remote.fetchPage('a'));
      await remote.watchShownPage();
      expect(repository.pageStreams['c']!.hasListener, isFalse);
      expect(repository.pageStreams['a']!.hasListener, isTrue);
    });

    test(
        'when the page switched to cannot start being watched, it is watched '
        'again, and a teammate\'s change to it reaches the canvas', () async {
      final repository = _Repository()
        ..pageIds = ['a', 'b']
        ..failingWatches['b'] = 1;
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      await container
          .read(strategyPageSessionProvider.notifier)
          .setActivePage('b');
      await _until(() => repository.pageStreams['b']?.hasListener ?? false);
      expect(container.read(strategyPageSessionProvider).activePageId, 'b');
      expect(repository.failingWatches['b'], 0);
      repository.pageStreams['b']!.add(_page(
        'b',
        revision: 2,
        images: [_image('added-by-a-teammate')],
        assets: [_activeAsset('added-by-a-teammate')],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(
        container.read(placedImageProvider).images.map((image) => image.id),
        contains('added-by-a-teammate'),
      );
    });

    test('a clean page switch reads the page once and watches it once',
        () async {
      final repository = _Repository()..pageIds = ['a', 'b'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);
      final readsBefore = repository.pageReads.length;
      final watchesBefore = repository.watchedPages.length;

      await strategies.selectPage('b');
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(container.read(strategyPageSessionProvider).activePageId, 'b');
      expect(repository.pageReads.skip(readsBefore), ['b']);
      expect(repository.watchedPages.skip(watchesBefore), ['b']);
    });

    test(
        'a change to the page switched to, made after it was read and before '
        'it is watched, reaches the canvas', () async {
      final repository = _Repository()
        ..pageIds = ['a', 'b']
        ..replaysOnWatch = true;
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      final unwatching = Completer<void>();
      repository.unwatchGate = unwatching;
      final selecting = container
          .read(strategyPageSessionProvider.notifier)
          .setActivePage('b');
      await repository.unwatchHeld.future;
      expect(container.read(placedImageProvider).images, isEmpty);
      repository.pageSnapshots['b'] = _page(
        'b',
        revision: 2,
        images: [_image('added-by-a-teammate')],
        assets: [_activeAsset('added-by-a-teammate')],
      );
      repository.pageStreams['b']?.add(repository.pageSnapshots['b']!);
      unwatching.complete();
      await selecting;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(container.read(strategyPageSessionProvider).activePageId, 'b');
      final shown =
          container.read(remoteEditorSnapshotProvider).valueOrNull!.activePage!;
      expect(shown.page.publicId, 'b');
      expect(shown.page.revision, 2);
      expect(
        container.read(placedImageProvider).images.map((image) => image.id),
        contains('added-by-a-teammate'),
      );
    });

    test(
        'when watching the page switched to fails, the page stays on the '
        'canvas and is watched again', () async {
      final repository = _Repository()..pageIds = ['a', 'b'];
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      final unwatching = Completer<void>();
      repository.unwatchGate = unwatching;
      final selecting = strategies.selectPage('b');
      await repository.unwatchHeld.future;
      unwatching.completeError(StateError('the server did not let go of a'));
      await selecting;
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(container.read(strategyPageSessionProvider).activePageId, 'b');
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', 'b'),
      );
      expect(repository.watchedPages.where((page) => page == 'b'), isNotEmpty);
    });

    test(
        'a page clicked while the page clicked before it is drawn and being '
        'watched ends the editor on the page last clicked', () async {
      final repository = _Repository()..pageIds = ['a', 'b', 'c'];
      repository.pageSnapshots['a'] = _page(
        'a',
        images: [_image('image-a')],
        assets: [_activeAsset('image-a')],
      );
      final (container, _) =
          await desktop(repository, queue: _IdleOpQueue.new);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      final drawingB = Completer<void>();
      repository.unwatchGate = drawingB;
      final first = strategies.selectPage('b');
      await repository.unwatchHeld.future;
      expect(container.read(strategyPageSessionProvider).activePageId, 'b');
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', 'b'),
      );
      final second = strategies.selectPage('c');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      drawingB.complete();
      for (final click in [first, second]) {
        await click.then((_) {}, onError: (Object _) {});
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(container.read(strategyPageSessionProvider).activePageId, 'c');
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', 'c'),
      );
      expect(container.read(placedImageProvider).images, isEmpty);
    });

    test(
        'a refresh asked for while an open\'s first read is out waits for that '
        'read, and the strategy opening is drawn', () async {
      final repository = _Repository();
      final (container, _) = await desktop(repository);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      final otherRead = Completer<void>();
      repository.pageReadGate = otherRead;
      final opening = strategies.openCloud(
        'other',
        asked: strategies.askedByTheUserNow(),
      );
      await pumpEventQueue();
      final refreshRead = Completer<void>();
      repository.pageReadGate = refreshRead;
      final refreshing =
          container.read(remoteEditorSnapshotProvider.notifier).refresh();
      otherRead.complete();
      final opened = await opening;
      refreshRead.complete();
      await refreshing;

      expect(opened, isA<Changed>());
      expect(
        container
            .read(remoteEditorSnapshotProvider)
            .valueOrNull
            ?.header
            .publicId,
        'other',
      );
    });

    test('a strategy that cannot be read does not open as the one before it',
        () async {
      final repository = _Repository();
      final (container, _) = await desktop(repository);
      await container.read(remoteEditorSnapshotProvider.future);
      final strategies = container.read(strategyProvider.notifier);
      expect(await strategies.openCloudStrategy('strategy'), isTrue);

      // Its owner deleted it, say. The failed read leaves what was read
      // before beside the error, and the open used to go on with that: the
      // first strategy on screen, its edits addressed to this one.
      repository.shellError = StateError('not found');

      await expectLater(
        strategies.openCloudStrategy('deleted'),
        throwsStateError,
      );
    });
    group('a teammate\'s change to the page shown still reaches the canvas',
        () {
      void teammateChanges(_Repository repository, String pageId) {
        final changed = _page(
          pageId,
          revision: 2,
          images: [_image('added-by-a-teammate')],
          assets: [_activeAsset('added-by-a-teammate')],
        );
        repository.pageSnapshots[pageId] = changed;
        repository.pageStreams[pageId]?.add(changed);
      }

      Iterable<String> imagesOnCanvas(ProviderContainer container) =>
          container.read(placedImageProvider).images.map((image) => image.id);

      Future<ProviderContainer> openOn(
        _Repository repository,
        String pageId,
      ) async {
        final (container, _) =
            await desktop(repository, queue: _IdleOpQueue.new);
        await container.read(remoteEditorSnapshotProvider.future);
        expect(
          await container
              .read(strategyProvider.notifier)
              .openCloudStrategy('strategy'),
          isTrue,
        );
        if (pageId != 'a') {
          await container
              .read(strategyPageSessionProvider.notifier)
              .setActivePage(pageId);
        }
        return container;
      }

      test('after its watch fails to start twice', () async {
        final repository = _Repository()
          ..pageIds = ['a', 'b']
          ..failingWatches['b'] = 2;
        final container = await openOn(repository, 'b');
        await _until(() => repository.pageStreams['b']?.hasListener ?? false);

        teammateChanges(repository, 'b');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test('after its watch fails once it started', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        final failing = repository.pageStreams.remove('a')!;
        failing.addError(StateError('the transport failed'));
        await failing.close();
        await _until(() => repository.pageStreams['a']?.hasListener ?? false);

        teammateChanges(repository, 'a');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test(
          'when the shell answers with an error while its watch waits to '
          'start again', () async {
        final repository = _Repository()
          ..pageIds = ['a', 'b']
          ..failingWatches['b'] = 1;
        final container = await openOn(repository, 'b');
        repository.shells.addError(StateError('the shell watch failed'));
        await _until(() => repository.pageStreams['b']?.hasListener ?? false);

        teammateChanges(repository, 'b');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test('after its watch ends', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        await repository.pageStreams.remove('a')!.close();
        await _until(() => repository.pageStreams['a']?.hasListener ?? false);

        teammateChanges(repository, 'a');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test(
          'when a teammate deleted the page left and the first read of the '
          'page picked instead failed', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        repository.failNextRead.add('b');
        repository.shells.add(_shell(['b'], revision: 2));
        await Future<void>.delayed(const Duration(milliseconds: 200));

        teammateChanges(repository, 'b');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(container.read(strategyPageSessionProvider).activePageId, 'b');
        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test(
          'when a teammate deleted the page left and the first read of the '
          'page picked instead answers after its watch did', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        final read = repository.pageReadGate = Completer<void>();
        repository.shells.add(_shell(['b'], revision: 2));
        await _settle();
        teammateChanges(repository, 'b');
        await _settle();
        repository.pageSnapshots.remove('b');
        read.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test('after a sign-in incident starts and clears', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        final auth =
            container.read(authProvider.notifier) as _ReadyAuthProvider;
        auth.startIncident();
        await container.read(remoteEditorSnapshotProvider.notifier).refresh();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        auth.clearIncident();
        await _until(() => repository.pageStreams['a']?.hasListener ?? false);

        teammateChanges(repository, 'a');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test(
          'and leaves the chip, after the page answered during a sign-in '
          'incident that then cleared, though a read of the pages never '
          'answers', () async {
        final repository = _Repository()
          ..pageIds = ['a', 'b']
          ..replaysOnWatch = true;
        final container = await openOn(repository, 'a');
        final auth =
            container.read(authProvider.notifier) as _ReadyAuthProvider;
        auth.startIncident();
        teammateChanges(repository, 'a');
        await _settle();
        expect(container.read(shownPageListeningProvider),
            isA<AnswersWithAnError<String>>());
        repository.staleShellGate = Completer<void>();
        auth.clearIncident();
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
        expect(container.read(shownPageListeningProvider),
            isA<Listening<String>>());
      });

      test(
          'after a sign-in incident clears, though a read from before it '
          'fails late', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        final auth =
            container.read(authProvider.notifier) as _ReadyAuthProvider;
        final readFromBefore = repository.staleShellGate = Completer<void>();
        final refreshed =
            container.read(remoteEditorSnapshotProvider.notifier).refresh();
        await _settle();
        auth.startIncident();
        auth.clearIncident();
        await _until(() => repository.pageStreams['a']?.hasListener ?? false);
        teammateChanges(repository, 'a');
        await _settle();
        readFromBefore.completeError(const ConvexFunctionException(
          code: ConvexErrorCode.forbidden,
          rawCode: 'FORBIDDEN',
          message: 'Forbidden',
        ));
        await refreshed;
        await _settle();

        expect(container.read(remoteEditorSnapshotProvider).hasError, isFalse);
        expect(imagesOnCanvas(container), contains('added-by-a-teammate'));
      });

      test('and a teammate\'s new name for the strategy the title', () async {
        final repository = _Repository()..pageIds = ['a', 'b'];
        final container = await openOn(repository, 'a');
        repository.shells
            .add(_shell(['a', 'b'], revision: 2, name: 'Renamed'));
        await _settle();

        expect(container.read(strategyProvider).strategyName, 'Renamed');
      });

      test(
          'when it was made here and the shell listed it while the switch '
          'to it waited', () async {
        final repository = _Repository()..pageIds = ['a'];
        final container = await openOn(repository, 'a');
        final remote = container.read(remoteEditorSnapshotProvider.notifier);
        final drawn = _page('b');
        repository.shells.add(_shell(['a', 'b'], revision: 2));
        await Future<void>.delayed(const Duration(milliseconds: 300));

        remote.showFetchedPage(RemotePageSnapshot(
          page: drawn.page,
          content: drawn.content,
          elements: drawn.elements,
          lineups: drawn.lineups,
          assetsById: drawn.assetsById,
          madeHere: true,
        ));
        await remote.watchShownPage();
        await _until(() => repository.pageStreams['b']?.hasListener ?? false);

        teammateChanges(repository, 'b');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        final shown = container
            .read(remoteEditorSnapshotProvider)
            .valueOrNull!
            .activePage!;
        expect(shown.page.publicId, 'b');
        expect(shown.page.revision, 2);
      });
    });
  });

  group('the watch of the strategy\'s pages and header', () {
    Future<(ProviderContainer, _Repository)> openStrategy() async {
      final repository = _Repository();
      final container = ProviderContainer(overrides: [
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        editorSubscriptionsProvider.overrideWith(
          (ref) => StampedSubscriptions(
            ref.watch(convexStrategyRepositoryProvider),
            accountSubject: () => 'account-a',
            live: const NoLiveResults(),
            canRead: appCanRead,
          ),
        ),
        authProvider.overrideWith(_ReadyAuthProvider.new),
        strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
        cloudMediaAccountIdProvider.overrideWithValue(null),
      ]);
      addTearDown(container.dispose);
      await container.read(remoteEditorSnapshotProvider.future);
      await container
          .read(remoteEditorSnapshotProvider.notifier)
          .openStrategy('strategy', activePagePublicId: 'a');
      return (container, repository);
    }

    Iterable<String> pagesOf(ProviderContainer container) => container
        .read(remoteEditorSnapshotProvider)
        .valueOrNull!
        .pages
        .map((page) => page.publicId);

    test(
        'starts again after it ended and could not start, and a page a '
        'teammate added is listed', () async {
      final (container, repository) = await openStrategy();
      bool onChip() => container.read(strategyListeningProvider).onChip;
      repository.failingShellWatches = 1;
      await repository.endShellWatch();
      await _until(onChip);
      expect(onChip(), isTrue);
      expect(container.read(shownPageListeningProvider).onChip, isFalse);
      await _until(() => repository.shells.hasListener);

      repository.shells.add(_shell(['a', 'b', 'c'], revision: 2));
      await _settle();

      expect(pagesOf(container), ['a', 'b', 'c']);
      expect(onChip(), isFalse);
    });

    test('answering with an error leaves the strategy shown as it was',
        () async {
      final (container, repository) = await openStrategy();
      repository.shellError = StateError('offline');
      repository.shells.addError(StateError('the query failed'));
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(container.read(remoteEditorSnapshotProvider).hasError, isFalse);

      repository.shells.add(_shell(['a', 'b', 'c'], revision: 2));
      await _settle();
      expect(pagesOf(container), ['a', 'b', 'c']);
    });
  });

  group('a refused read of the open strategy', () {
    const forbidden = ConvexFunctionException(
      code: ConvexErrorCode.forbidden,
      rawCode: 'FORBIDDEN',
      message: 'Forbidden',
    );

    Future<(ProviderContainer, RemoteEditorSnapshotNotifier, _Repository)>
        openStrategy({AuthProvider Function()? auth}) async {
      final repository = _Repository();
      final container = ProviderContainer(overrides: [
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        editorSubscriptionsProvider.overrideWith(
          _subscriptions,
        ),
        authProvider.overrideWith(auth ?? _ReadyAuthProvider.new),
        strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
        cloudMediaAccountIdProvider.overrideWithValue(null),
      ]);
      addTearDown(container.dispose);
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      await container.read(remoteEditorSnapshotProvider.future);
      await remote.openStrategy('strategy', activePagePublicId: 'a');
      return (container, remote, repository);
    }

    test('means access is gone once a fresh read confirms it', () async {
      final (container, _, repository) = await openStrategy();

      // The live read is refused; the editor reads the shell again.
      repository.shellError = forbidden;
      repository.shells.addError(forbidden);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final state = container.read(remoteEditorSnapshotProvider);
      expect(state.error, isA<StrategyAccessLost>());
      expect(container.read(strategyAccessLostProvider), isTrue);
      expect(repository.shells.hasListener, isFalse);
      expect(repository.pageStreams['a']!.hasListener, isFalse);
      repository.shellError = null;
      repository.shells.add(_shell(['a', 'b'], revision: 5));
      await _settle();
      expect(container.read(strategyAccessLostProvider), isTrue);
    });

    test(
        'means access is gone when the first fresh read went unanswered and '
        'the live read is refused again', () async {
      final (container, _, repository) = await openStrategy();

      repository.shellError = StateError('offline');
      repository.shells.addError(forbidden);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(container.read(strategyAccessLostProvider), isFalse);

      repository.shellError = forbidden;
      repository.shells.addError(forbidden);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(container.read(strategyAccessLostProvider), isTrue);
    });

    test('is not lost access when the fresh read works', () async {
      final (container, _, repository) = await openStrategy();

      repository.shells.addError(forbidden);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final state = container.read(remoteEditorSnapshotProvider);
      expect(state.hasError, isFalse);
      expect(state.valueOrNull?.header.role, 'owner');
      expect(container.read(strategyAccessLostProvider), isFalse);
    });

    test('is not lost access when the network fails', () async {
      final (container, remote, repository) = await openStrategy();

      repository.shellError = StateError('offline');
      await remote.refresh();

      expect(container.read(remoteEditorSnapshotProvider).hasError, isTrue);
      expect(container.read(strategyAccessLostProvider), isFalse);
    });

    test('opens no lost-access state when the session broke', () async {
      final auth = _ReportingAuthProvider();
      final (container, remote, repository) =
          await openStrategy(auth: () => auth);

      repository.shellError = const ConvexFunctionException(
        code: ConvexErrorCode.unauthenticated,
        rawCode: 'UNAUTHENTICATED',
        message: 'Unauthenticated',
      );
      await remote.refresh();

      expect(auth.unauthenticatedReports, 1);
      expect(container.read(strategyAccessLostProvider), isFalse);
    });

    test('is the share link\'s for a reader on one, not lost access', () async {
      final auth = _SignedOutAuthProvider();
      final repository = _Repository();
      final container = ProviderContainer(overrides: [
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        editorSubscriptionsProvider.overrideWith(
          _subscriptions,
        ),
        authProvider.overrideWith(() => auth),
        strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
        cloudMediaAccountIdProvider.overrideWithValue(null),
      ]);
      addTearDown(container.dispose);
      container.read(shareLinkViewProvider.notifier).state =
          (strategyPublicId: 'strategy', token: 'ICR-LINK');
      final remote = container.read(remoteEditorSnapshotProvider.notifier);
      await container.read(remoteEditorSnapshotProvider.future);
      await remote.openStrategy('strategy');

      repository.shellError = forbidden;
      await remote.refresh();

      expect(container.read(remoteEditorSnapshotProvider).hasError, isTrue);
      expect(container.read(strategyAccessLostProvider), isFalse);
    });

    test('opening a strategy this account was refused is lost access',
        () async {
      final repository = _Repository()..shellError = forbidden;
      final container = ProviderContainer(overrides: [
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        editorSubscriptionsProvider.overrideWith(
          _subscriptions,
        ),
        authProvider.overrideWith(_ReadyAuthProvider.new),
        strategyOpQueueProvider.overrideWith(_IdleOpQueue.new),
        cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
        cloudMediaAccountIdProvider.overrideWithValue(null),
      ]);
      addTearDown(container.dispose);
      await container.read(remoteEditorSnapshotProvider.future);

      await container
          .read(remoteEditorSnapshotProvider.notifier)
          .openStrategy('strategy');

      expect(container.read(remoteEditorSnapshotProvider).error,
          isA<StrategyAccessLost>());
      expect(container.read(strategyAccessLostProvider), isTrue);
    });

    test('stays lost through an offline read, and ends when a read works',
        () async {
      final (container, remote, repository) = await openStrategy();
      repository.shellError = forbidden;
      await remote.refresh();
      expect(container.read(strategyAccessLostProvider), isTrue);

      repository.shellError = StateError('offline');
      await remote.refresh();
      expect(container.read(strategyAccessLostProvider), isTrue);

      // The owner added them back.
      repository.shellError = null;
      await remote.refresh();
      expect(container.read(strategyAccessLostProvider), isFalse);
      expect(
        container.read(remoteEditorSnapshotProvider).valueOrNull?.header.role,
        'owner',
      );
    });
  });
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i += 1) {
    await Future<void>.delayed(Duration.zero);
  }
}

RemotePage _remotePage(
  String id, {
  int revision = 1,
  String strategyPublicId = 'strategy',
}) =>
    RemotePage(
      publicId: id,
      strategyPublicId: strategyPublicId,
      name: id,
      sortIndex: 0,
      isAttack: true,
      revision: revision,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

RemoteStrategyShell _shell(
  List<String> pageIds, {
  int revision = 1,
  String publicId = 'strategy',
  String role = 'owner',
  String name = 'Strategy',
}) =>
    RemoteStrategyShell(
      header: RemoteStrategyHeader(
        publicId: publicId,
        name: name,
        mapData: 'ascent',
        revision: revision,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        role: role,
      ),
      pages: [
        for (final id in pageIds) _remotePage(id, strategyPublicId: publicId),
      ],
    );

RemotePageSnapshot _page(
  String id, {
  int revision = 1,
  List<PlacedImage> images = const [],
  List<RemoteImageAsset> assets = const [],
}) =>
    RemotePageSnapshot(
      page: _remotePage(id, revision: revision),
      content: RemotePageContent(
        revision: 1,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      elements: [
        for (final image in images)
          RemoteElement(
            publicId: image.id,
            strategyPublicId: 'strategy',
            pagePublicId: id,
            elementType: 'image',
            payload: cloudElementPayload(
              kind: 'image',
              data: cloudImagePayloadFromPlacedImage(image),
            ),
            sortIndex: 0,
            revision: 1,
            deleted: false,
          ),
      ],
      lineups: const [],
      assetsById: {for (final asset in assets) asset.publicId: asset},
    );

PlacedImage _image(String id, {String? assetId}) => PlacedImage(
      position: const Offset(100, 100),
      id: id,
      aspectRatio: 16 / 9,
      scale: 1,
      fileExtension: '.png',
      assetId: assetId,
    );

RemoteImageAsset _activeAsset(String id) => RemoteImageAsset(
      publicId: id,
      fileExtension: '.png',
      width: 16,
      height: 9,
      url: 'https://media.example.com/$id.png',
      legacyStoragePath: null,
      uploadStatus: 'active',
    );

class _Repository extends ConvexStrategyRepository {
  _Repository() : super(IcarusConvexApi(_UnusedTransport()));

  static const _stamp = ResultStamp(client: 1, connection: 1, snapshot: 1);

  @override
  Future<RemoteStrategyShell> fetchShellOfPageList(
    String strategyPublicId, {
    String? shareToken,
    String? accountSubject,
  }) =>
      fetchShell(strategyPublicId, shareToken: shareToken);

  @override
  Future<RemotePageSnapshot> fetchPageSnapshotAs({
    required String strategyPublicId,
    required String pagePublicId,
    required String? shareToken,
    required String? accountSubject,
  }) =>
      fetchPageSnapshot(
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        shareToken: shareToken,
      );

  @override
  Stream<Stamped<ShellAndPageList>> watchPageListStamped(
    String strategyPublicId, {
    String? shareToken,
    String? accountSubject,
  }) =>
      watchShell(strategyPublicId, shareToken: shareToken).map(
        (shell) => StampedValue(
          (
            shell: shell,
            list: RemotePageList(header: shell.header, pages: const [])
          ),
          _stamp,
        ),
      );

  @override
  Stream<Stamped<RemotePageSnapshot>> watchPageSnapshotStamped({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
    String? accountSubject,
  }) =>
      watchPageSnapshot(
        strategyPublicId: strategyPublicId,
        pagePublicId: pagePublicId,
        shareToken: shareToken,
      ).map((page) => StampedValue(page, _stamp));

  var shells = StreamController<RemoteStrategyShell>.broadcast();

  int failingShellWatches = 0;

  Future<void> endShellWatch() {
    final ending = shells;
    shells = StreamController<RemoteStrategyShell>.broadcast();
    return ending.close();
  }
  final pageStreams = <String, StreamController<RemotePageSnapshot>>{};
  final watchedPages = <String>[];

  /// The share token each read carried, in order.
  final readTokens = <String?>[];
  bool failPageReads = false;
  Object? shellError;

  /// While set, a shell read answers from before page a was restored, once
  /// the gate opens.
  Completer<void>? staleShellGate;

  int shellRevision = 1;

  List<String> pageIds = ['a', 'b'];

  /// While set, the next page read waits for it, then answers as usual.
  Completer<void>? pageReadGate;

  Completer<void>? fullReadGate;

  final fullReadHeld = Completer<void>();

  @override
  Future<RemoteFullStrategySnapshot> fetchFullSnapshot(
    String strategyPublicId, {
    String? shareToken,
    bool forOfflineCopy = false,
  }) async {
    if (fullReadGate case final gate?) {
      fullReadGate = null;
      fullReadHeld.complete();
      await gate.future;
    }
    final at = DateTime.utc(2026);
    return RemoteFullStrategySnapshot(
      header: _shell(pageIds).header,
      pages: [
        for (final id in pageIds)
          RemoteFullPage(
            page: _remotePage(id),
            content:
                RemotePageContent(revision: 1, createdAt: at, updatedAt: at),
          ),
      ],
      elementsByPage: const {},
      lineupsByPage: const {},
      assetsById: const {},
    );
  }

  final pageReadHeld = Completer<void>();

  final failNextRead = <String>{};

  /// What reads of a page answer; an empty page when it has none.
  final pageSnapshots = <String, RemotePageSnapshot>{};

  /// While set, page reads answer from this computer's copy.
  bool pagesFromCopy = false;

  @override
  Future<RemoteStrategyShell> fetchShell(
    String strategyPublicId, {
    String? shareToken,
  }) async {
    readTokens.add(shareToken);
    if (shellError case final error?) throw error;
    final gate = staleShellGate;
    if (gate != null) {
      staleShellGate = null;
      await gate.future;
      return _shell(['b'], revision: 2);
    }
    if (strategyPublicId != 'strategy') {
      return _shell(
        ['$strategyPublicId-a', '$strategyPublicId-b'],
        revision: shellRevision,
        publicId: strategyPublicId,
      );
    }
    return _shell(failPageReads ? ['b'] : pageIds, revision: shellRevision);
  }

  @override
  Stream<RemoteStrategyShell> watchShell(
    String strategyPublicId, {
    String? shareToken,
  }) {
    readTokens.add(shareToken);
    if (failingShellWatches > 0) {
      failingShellWatches -= 1;
      throw StateError('the server did not start watching the strategy');
    }
    return shells.stream;
  }

  @override
  Future<RemotePageSnapshot> fetchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) async {
    readTokens.add(shareToken);
    pageReads.add(pagePublicId);
    final gate = pageReadGate;
    if (gate != null) {
      pageReadGate = null;
      if (!pageReadHeld.isCompleted) pageReadHeld.complete();
      await gate.future;
    }
    if (failPageReads || failNextRead.remove(pagePublicId)) {
      throw StateError('offline');
    }
    final page = pageSnapshots[pagePublicId] ?? _page(pagePublicId);
    return pagesFromCopy
        ? RemotePageSnapshot(
            page: page.page,
            content: page.content,
            elements: page.elements,
            lineups: page.lineups,
            assetsById: page.assetsById,
            fromCopy: true,
          )
        : page;
  }

  @override
  Stream<RemotePageSnapshot> watchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) {
    readTokens.add(shareToken);
    watchedPages.add(pagePublicId);
    final failures = failingWatches[pagePublicId] ?? 0;
    if (failures > 0) {
      failingWatches[pagePublicId] = failures - 1;
      throw StateError('the server did not start watching $pagePublicId');
    }
    final watched = (pageStreams[pagePublicId] ??=
            StreamController<RemotePageSnapshot>.broadcast())
        .stream;
    late final StreamSubscription<RemotePageSnapshot> forwarding;
    late final StreamController<RemotePageSnapshot> watch;
    watch = StreamController<RemotePageSnapshot>(
      onListen: () {
        final current = pageSnapshots[pagePublicId];
        if (replaysOnWatch && current != null) watch.add(current);
      },
      onCancel: () async {
        await forwarding.cancel();
        final gate = unwatchGate;
        if (gate != null) {
          unwatchGate = null;
          unwatchHeld.complete();
          await gate.future;
        }
      },
    );
    forwarding =
        watched.listen(watch.add, onError: watch.addError, onDone: watch.close);
    return watch.stream;
  }

  Completer<void>? unwatchGate;

  final List<String> pageReads = [];

  bool replaysOnWatch = false;

  final Map<String, int> failingWatches = {};

  final unwatchHeld = Completer<void>();
}

class _ReadyAuthProvider extends AuthProvider {
  void startIncident() => state = state.copyWith(
        activeAuthIncidentId: 1,
        convexAuthStatus: ConvexAuthStatus.incident,
        isConvexUserReady: false,
      );

  void clearIncident() => state = build();

  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: 'account-a',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

class _ReportingAuthProvider extends _ReadyAuthProvider {
  int unauthenticatedReports = 0;

  @override
  Future<void> reportConvexUnauthenticated({
    required String source,
    Object? error,
    StackTrace? stackTrace,
  }) async {
    unauthenticatedReports += 1;
  }
}

class _SignedOutAuthProvider extends AuthProvider {
  int unauthenticatedReports = 0;

  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: false,
        isConvexUserReady: false,
        convexAuthStatus: ConvexAuthStatus.signedOut,
        user: null,
      );

  @override
  Future<void> reportConvexUnauthenticated({
    required String source,
    Object? error,
    StackTrace? stackTrace,
  }) async {
    unauthenticatedReports += 1;
  }
}

class _IdleOpQueue extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
      );
}

class _IdleMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);
}

/// The real queue deciding which pictures need uploading. It records each
/// upload it queues instead of sending it.
class _EnqueueRecordingMediaQueue extends CloudMediaUploadQueueNotifier {
  final List<String> enqueued = [];
  final List<String> checked = [];
  final List<Future<void>> _reconciles = [];

  /// Waits for every page check started so far, file reads included.
  Future<void> reconciled() => Future.wait(_reconciles);

  @override
  Future<void> reconcilePageMedia({
    required String strategyPublicId,
    required Iterable<PlacedImage> placedImages,
    required Map<String, RemoteImageAsset> assetsById,
  }) {
    checked.add('images ${[for (final image in placedImages) image.id]}, '
        'assets ${assetsById.keys.toList()}');
    final reconcile = super.reconcilePageMedia(
      strategyPublicId: strategyPublicId,
      placedImages: placedImages,
      assetsById: assetsById,
    );
    _reconciles.add(reconcile);
    return reconcile;
  }

  @override
  Future<void> enqueueJobForLocalBytes({
    required String strategyPublicId,
    required String assetPublicId,
    required String fileExtension,
    String? mimeType,
    int? width,
    int? height,
  }) async {
    enqueued.add(assetPublicId);
  }
}

class _UnusedTransport implements ConvexTransport {
  @override
  Future<ConvexValue> action(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> mutation(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Future<ConvexValue> query(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Stream<ConvexValue> subscribe(String name, ConvexObject args) =>
      throw UnimplementedError();

  @override
  Stream<List<ConvexValue>> subscribeTogether(
    List<(String, ConvexObject)> queries,
  ) =>
      throw UnimplementedError();
}

Future<void> _until(
  bool Function() holds, {
  Duration within = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(within);
  while (!holds() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
