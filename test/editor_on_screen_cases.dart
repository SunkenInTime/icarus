import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/strategy/autosave_before_exit.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:flutter/gestures.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:icarus/services/cloud_sign_out_coordinator.dart';
import 'package:icarus/services/guarded_sign_out.dart';
import 'package:icarus/widgets/settings_tab.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/widgets/dialogs/create_lineup_dialog.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/shortcut_info.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/map_door_layer.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/app_navigator.dart';
import 'package:icarus/widgets/replay/replay_match_card.dart';
import 'package:icarus/replay/replay_playback.dart';
import 'package:icarus/replay/replay_map_projection.dart';
import 'package:icarus/replay/replay_drawing.dart';
import 'package:icarus/replay/replay_document.dart';
import 'package:icarus/replay/replay_capture.dart';
import 'package:icarus/providers/collab/replay_capture_queue_provider.dart';
import 'package:icarus/collab/replay_capture_record.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/const/routes.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:flutter/foundation.dart';
import 'package:icarus/widgets/community/open_community_post.dart';
import 'package:icarus/widgets/community/community_link.dart';
import 'package:icarus/widgets/community/community_post_view.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/collab/community_repository.dart';
import 'package:icarus/widgets/mouse_navigation.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/collab/community_models.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart' show StoreOwned;
import 'package:icarus/services/unsaved_strategy_guard.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_startup.dart';
import 'package:icarus/widgets/window_close_guard.dart';
import 'package:icarus/widgets/strategy_view_skeleton.dart';

import 'editor_on_screen_support.dart';
import 'replay_test_support.dart';
import 'library_rows/generated_strategies.dart';
import 'library_store/unit_harness.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);

  void signIn([String id = 'account-a', bool ready = false]) =>
      state = AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: ready,
        convexAuthStatus:
            ready ? ConvexAuthStatus.ready : ConvexAuthStatus.offline,
        user: User(
          id: id,
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );

  void sessionEnded() => state = AppAuthState.fromSession(null);
}

final class _HeldSaves extends StrategyProvider {
  Completer<void>? held;
  final saved = <String>[];

  @override
  Future<AutosaveBeforeExit> flushPendingAutosaveBeforeExit() async =>
      const NotAutosaved(NotAutosavedBecause.autosaveIsOff);

  @override
  Future<void> forceSaveNow(String id) async {
    saved.add(id);
    if (held case final held?) return held.future;
    return super.forceSaveNow(id);
  }
}

final class _ClosesTheLibrary extends LibraryStoreNotifier {
  var closes = 0;
  Completer<void>? held;

  @override
  Future<void> close() async {
    closes++;
    if (held case final held?) return held.future;
    await stopStoreLibrary();
  }
}

AppLifecycleListener _closesOnExit(_ClosesTheLibrary library) {
  final exits = ProviderContainer(
    overrides: [libraryStoreProvider.overrideWith(() => library)],
  );
  addTearDown(exits.dispose);
  final listener = closeLibraryStoreOnExit(
    exits,
    mayExit: WindowCloseGuard.exitMayGoAhead,
  );
  addTearDown(listener.dispose);
  return listener;
}

List<bool> _preventClose(List<MethodCall> calls) => [
      for (final call in calls)
        if (call.method == 'setPreventClose')
          (call.arguments as Map)['isPreventClose'] as bool,
    ];

Future<void> _stored(String id, {DateTime? lastEdited}) async {
  final strategy = generatedStrategy(Optionals.set)
      .copyWith(id: id, name: id, lastEdited: lastEdited);
  if (strategy.folderID case final folderId?
      when !storedFolders.containsKey(folderId)) {
    await storedFolders.put(
      folderId,
      Folder(name: folderId, id: folderId, dateCreated: DateTime.utc(2025)),
    );
  }
  await storedStrategies.put(strategy.id, strategy);
}

final _cloudReady = StateProvider<bool?>((ref) => null);

final class _HeldPost implements CommunityRepository {
  final asked = <String>[];
  final _held = Completer<void>();

  void release() => _held.complete();

  @override
  Future<({CommunityPost post, CommunityPostStatus status})?> fetchPost(
    String postPublicId,
  ) async {
    asked.add(postPublicId);
    await _held.future;
    return (post: _post(postPublicId), status: CommunityPostStatus.listed);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

final class _CloudCaptures implements ReplayCaptureStore {
  static const captured = (
    id: 'captured-cloud',
    name: 'Captured',
    map: MapValue.ascent,
    source: StrategySource.cloud,
    pageCount: 1,
    lastPageId: 'captured-page',
    lastPageIsAttack: true,
  );

  @override
  Future<CapturedStrategy> create(
    MapValue map,
    String name,
    CapturedPage page,
  ) async =>
      captured;

  @override
  Future<CapturedStrategy?> append(
    CapturedStrategy strategy,
    CapturedPage page,
  ) async =>
      captured;

  @override
  Future<CapturedStrategy?> find(CapturedStrategy strategy) async => captured;
}

final class _LandingCaptures extends ReplayCaptureQueue {
  @override
  ReplayCaptureQueueState build() => const ReplayCaptureQueueState();

  void waitFor(String strategyId, String pageId) =>
      state = ReplayCaptureQueueState(captures: [
        ReplayCaptureRecord(
          id: 'capture',
          accountId: 'account-a',
          strategyId: strategyId,
          clientId: 'client',
          strategyName: 'Captured',
          mapData: 'ascent',
          folderId: null,
          themeProfileId: null,
          index: 0,
          createsStrategy: true,
          createdAt: DateTime(2026, 11, 26),
          pageId: pageId,
          pageName: 'Round 1',
          isAttack: true,
          settings: const {},
          pageOpId: 'op',
          items: const [],
        ),
      ]);

  void land() => state = const ReplayCaptureQueueState();
}

final class _HeldPages extends StrategyPageSessionNotifier {
  final held = <String, Completer<void>>{};
  final fails = <String>{};

  @override
  Future<void> initializeForStrategy({
    required String strategyId,
    required StrategySource source,
    required bool selectFirstPageIfNeeded,
    String? preferredPageId,
    OpenAttempt? attempt,
  }) async {
    if (held[strategyId] case final hold?) await hold.future;
    if (fails.contains(strategyId)) {
      throw StateError('The pages of $strategyId could not be read.');
    }
    return super.initializeForStrategy(
      strategyId: strategyId,
      source: source,
      selectFirstPageIfNeeded: selectFirstPageIfNeeded,
      preferredPageId: preferredPageId,
      attempt: attempt,
    );
  }
}

final class _ReadsItsHeader extends RemoteEditorSnapshotNotifier {
  static final held = <String, Completer<void>>{};
  static final notKept = <String>{};
  var _reads = 0;

  @override
  Future<RemoteEditorSnapshot?> build() => SynchronousFuture(null);

  @override
  Future<void> openOnThisDevice(
    StoreOwned owned, {
    String? activePagePublicId,
  }) {
    _reads++;
    return super
        .openOnThisDevice(owned, activePagePublicId: activePagePublicId);
  }

  @override
  Future<void> openStrategy(
    String strategyPublicId, {
    String? activePagePublicId,
  }) async {
    final read = ++_reads;
    if (held[strategyPublicId] case final hold?) await hold.future;
    if (read != _reads) return;
    if (notKept.contains(strategyPublicId)) {
      state = AsyncError(
        StrategyNotKeptOffline(strategyPublicId),
        StackTrace.current,
      );
      return;
    }
    final at = DateTime.utc(2026);
    state = AsyncData(RemoteEditorSnapshot(
      shell: RemoteStrategyShell(
        header: RemoteStrategyHeader(
          publicId: strategyPublicId,
          name: strategyPublicId,
          mapData: Maps.mapNames[MapValue.ascent]!,
          revision: 1,
          createdAt: at,
          updatedAt: at,
        ),
        pages: const [],
      ),
      activePage: null,
    ));
  }

  @override
  void clear() => state = const AsyncData(null);
}

Finder _leaveButton() => find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == '_LeaveButton');

Future<T> _whilePumped<T>(
  WidgetTester tester,
  Future<T> Function() work,
) async {
  late T result;
  var done = false;
  unawaited(work().then((value) {
    result = value;
    done = true;
  }));
  await settleWithDisk(tester, until: () => done);
  return result;
}

void mainForShard(int shard, int shards) {
  late ProviderContainer container;
  var index = 0;
  void testOnScreen(String description, WidgetTesterCallback body) {
    if (index++ % shards != shard) return;
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          container.dispose();
          await closeUnitHive();
        });
      }
    });
  }

  TestWidgetsFlutterBinding.ensureInitialized();
  late _HeldSaves strategies;
  late _HeldPost posts;
  late _HeldPages pages;
  late _LandingCaptures captures;
  late Completer<bool> signOutEnds;
  late Directory disk;
  setUp(() async {
    signOutEnds = Completer<bool>();
    disk = await openUnitHive();
    strategies = _HeldSaves();
    posts = _HeldPost();
    pages = _HeldPages();
    captures = _LandingCaptures();
    container = ProviderContainer(overrides: [
      replayCaptureStoreProvider.overrideWithValue(_CloudCaptures.new),
      replayCaptureQueueProvider.overrideWith(() => captures),
      strategyPageSessionProvider.overrideWith(() => pages),
      remoteEditorSnapshotProvider.overrideWith(_ReadsItsHeader.new),
      communityRepositoryProvider.overrideWithValue(posts),
      authProvider.overrideWith(_SignedOut.new),
      guardedSignOutRequestProvider.overrideWith(
        (ref) => ref.watch(cloudSignOutRequestProvider),
      ),
      rawSignOutProvider.overrideWithValue(() => signOutEnds.future),
      strategyProvider.overrideWith(() => strategies),
      cloudWorkspaceOutcomeProvider
          .overrideWith((ref) => ref.watch(_cloudReady)),
    ]);
    container.read(strategyProvider);
    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false);
  });
  tearDown(() {
    _ReadsItsHeader.held.clear();
    _ReadsItsHeader.notKept.clear();
  });

  testOnScreen(
      'the window keeps asking before it closes while an editor is on '
      'screen, also after an editor that gave way left', (tester) async {
    await tester.runAsync(() async {
      await _stored('first');
      await _stored('second');
    });
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    final navigator = appNavigatorKey.currentState!;

    for (final id in ['first', 'second']) {
      expect(
        StrategyView.open(
          navigator,
          asked: strategies.askedByTheUserNow(),
          initialStrategyId: id,
          initialStrategyName: id,
        ),
        isA<Pushed>(),
      );
    }
    await settleUntilOpen(tester, container, 'second');

    expect(container.read(strategyProvider).strategyId, 'second');
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    expect(_preventClose(windowCalls), [true]);

    await leaveEditors(tester, container);
    expect(_preventClose(windowCalls), [true, false]);
  });

  testOnScreen(
      'a window close whose Save ends after another strategy opened asks '
      'again instead of closing over it', (tester) async {
    await tester.runAsync(() async {
      await _stored('asked-about');
      await _stored('opened-since');
    });
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'asked-about',
        initialStrategyName: 'asked-about',
      ),
      isA<Pushed>(),
    );
    await settleUntilOpen(tester, container, 'asked-about');
    container.read(strategySaveStateProvider.notifier).markDirty();
    final held = strategies.held = Completer<void>();

    closeTheWindow(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(
      await _whilePumped(
          tester,
          () => strategies.openLocal('opened-since',
              asked: strategies.askedByTheUserNow())),
      isA<Changed>(),
    );
    container.read(strategySaveStateProvider.notifier).markDirty();
    windowCalls.clear();
    held.complete();
    strategies.held = null;
    await settleUntilOpen(tester, container, 'opened-since');

    expect(container.read(strategyProvider).strategyId, 'opened-since');
    expect(container.read(strategySaveStateProvider).isDirty, isTrue);
    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(windowCalls, isEmpty);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a late editor push gives way whether it arrives while the wanted '
      'editor waits for its first frame or after it opened, and the wanted '
      'one opens', (tester) async {
    await tester.runAsync(() async {
      await _stored('wanted');
      await _stored('late');
    });
    await pumpLibraryWithEditors(tester, container);
    final navigator = appNavigatorKey.currentState!;
    final lateAsked = strategies.askedByTheUserNow();

    expect(
      StrategyView.open(
        navigator,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'wanted',
        initialStrategyName: 'wanted',
      ),
      isA<Pushed>(),
    );
    final beforeItsFirstFrame = StrategyView.open(
      navigator,
      asked: lateAsked,
      initialStrategyId: 'late',
      initialStrategyName: 'late',
    );
    await settleUntilOpen(tester, container, 'wanted');

    expect(beforeItsFirstFrame, isA<Refused>());
    expect(container.read(strategyProvider).strategyId, 'wanted');
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);

    final afterItOpened = StrategyView.open(
      navigator,
      asked: lateAsked,
      initialStrategyId: 'late',
      initialStrategyName: 'late',
    );
    await settleWithDisk(tester);

    expect(afterItOpened, isA<Refused>());
    expect(container.read(strategyProvider).strategyId, 'wanted');
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    await leaveEditors(tester, container);
  });

  for (final staleBeforeItsFirstFrame in [true, false]) {
    testOnScreen(
        staleBeforeItsFirstFrame
            ? 'a cloud editor whose answer went stale before its first frame '
                'leaves at once, while the cloud is not ready yet'
            : 'a cloud editor whose answer went stale while it waited for the '
                'cloud leaves without saying the strategy failed to load',
        (tester) async {
      container.read(_cloudReady.notifier).state = null;
      await pumpLibraryWithEditors(tester, container);
      expect(
        StrategyView.open(
          appNavigatorKey.currentState!,
          asked: strategies.askedByTheUserNow(),
          initialStrategyId: 'cloud-strategy',
          initialStrategyName: 'cloud-strategy',
          initialStrategySource: StrategySource.cloud,
        ),
        isA<Pushed>(),
      );
      if (!staleBeforeItsFirstFrame) await tester.pump();
      expect(strategies.closeStrategy(asked: strategies.askedByTheUserNow()),
          isA<Changed>());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      if (!staleBeforeItsFirstFrame) {
        container.read(_cloudReady.notifier).state = true;
        await settleWithDisk(tester);
      }

      expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
      expect(find.text('Could not load strategy.'), findsNothing);
      container.read(_cloudReady.notifier).state = null;
      await leaveEditors(tester, container);
    });
  }

  testOnScreen(
      'a quick switch whose Save ends after another strategy opened leaves '
      'that strategy open, with its tool and its edit, and the edit saves',
      (tester) async {
    await tester.runAsync(() async {
      await _stored('asked-about');
      await _stored('opened-since');
      await _stored('switch-target');
    });
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'asked-about',
        initialStrategyName: 'asked-about',
      ),
      isA<Pushed>(),
    );
    await settleUntilOpen(tester, container, 'asked-about');
    container.read(strategySaveStateProvider.notifier).markDirty();
    final held = strategies.held = Completer<void>();

    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey('strategy-quick-switcher-control')),
      matching: find.byType(ShadIconButton),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('switch-target'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(
      await _whilePumped(
          tester,
          () => strategies.openLocal('opened-since',
              asked: strategies.askedByTheUserNow())),
      isA<Changed>(),
    );
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.drawing);
    container.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: 'placed-on-opened-since',
          type: AgentType.jett,
          position: const Offset(500, 500),
        ));
    held.complete();
    strategies.held = null;
    await settleUntilOpen(tester, container, 'opened-since');

    expect(container.read(strategyProvider).strategyId, 'opened-since');
    expect(container.read(interactionStateProvider), InteractionState.drawing);
    expect(
      container.read(agentProvider).map((agent) => agent.id),
      contains('placed-on-opened-since'),
    );
    await _whilePumped(tester, () => strategies.forceSaveNow('opened-since'));
    final saved =
        await _whilePumped(tester, () => savedStrategy('opened-since'));
    expect(
      saved.pages.expand((page) => page.agentData).map((agent) => agent.id),
      contains('placed-on-opened-since'),
    );
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a Community post push moves the count at once, and a second post '
      'asked about what was open before it is refused and adds no route',
      (tester) async {
    container.read(_cloudReady.notifier).state = null;
    await pumpLibraryWithEditors(tester, container);
    final navigator = appNavigatorKey.currentState!;
    final asked = strategies.askedByTheUserNow();

    expect(
      StrategyView.openPost(navigator, _post('first-post'), asked: asked),
      isA<Pushed>(),
    );
    expect(asked.isNow(strategies.askedByTheUserNow()), isFalse);
    final top = mouseNavigationRouteObserver.topRoute;
    expect(
      StrategyView.openPost(navigator, _post('second-post'), asked: asked),
      isA<Refused>(),
    );
    expect(mouseNavigationRouteObserver.topRoute, same(top));

    await tester.pump();
    await leaveEditors(tester, container);
  });

  Future<void> openWithAnEdit(WidgetTester tester, String id) async {
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: id,
        initialStrategyName: id,
      ),
      isA<Pushed>(),
    );
    await settleUntilOpen(tester, container, id);
    expect(container.read(strategyProvider).strategyId, id);
    container.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: 'placed-on-$id',
          type: AgentType.jett,
          position: const Offset(500, 500),
        ));
  }

  Future<void> expectItsEditSaves(WidgetTester tester, String id) async {
    expect(container.read(strategyProvider).strategyId, id);
    expect(container.read(agentProvider).map((agent) => agent.id),
        contains('placed-on-$id'));
    await _whilePumped(tester, () => strategies.forceSaveNow(id));
    expect(
      (await _whilePumped(tester, () => savedStrategy(id)))
          .pages
          .expand((page) => page.agentData)
          .map((agent) => agent.id),
      contains('placed-on-$id'),
    );
  }

  testOnScreen(
      'a share link that joined the Home prompt, whose Save is still running '
      'when another strategy opens, leaves that strategy open with its edit, '
      'and the edit saves', (tester) async {
    await tester.runAsync(() async {
      await _stored('asked-about');
      await _stored('opened-next');
    });
    await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'asked-about');
    final held = strategies.held = Completer<void>();

    await tester.tap(_leaveButton());
    await tester.pumpAndSettle();
    container.read(sharedStrategyToOpenProvider.notifier).state = 'linked';
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await openWithAnEdit(tester, 'opened-next');
    held.complete();
    strategies.held = null;
    await settleWithDisk(tester);

    await expectItsEditSaves(tester, 'opened-next');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a post whose card was tapped before another strategy opened does not '
      'open over that strategy when its read comes back, and the strategy '
      'keeps its edit, which saves', (tester) async {
    await tester.runAsync(() => _stored('opened-meanwhile'));
    await pumpLibraryWithEditors(tester, container);

    unawaited(openCommunityPostFromCard(libraryRef, _post('card-post')));
    await tester.pump();
    expect(posts.asked, ['card-post']);
    await openWithAnEdit(tester, 'opened-meanwhile');
    final editorRoute = mouseNavigationRouteObserver.topRoute;

    posts.release();
    await settleWithDisk(tester);

    expect(mouseNavigationRouteObserver.topRoute, same(editorRoute));
    expect(container.read(communityPostViewProvider), isNull);
    await expectItsEditSaves(tester, 'opened-meanwhile');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "a tile's Export whose open gives way to a strategy opened meanwhile "
      'exports nothing and leaves that strategy with its edit, which saves',
      (tester) async {
    await tester.runAsync(() async {
      await _stored('tile-strategy');
      await _stored('opened-meanwhile');
    });
    final summary =
        container.read(localLibraryViewProvider).strategy('tile-strategy')!;
    await pumpLibraryWithEditors(
      tester,
      container,
      library: SizedBox(
        width: 400,
        height: 300,
        child: StrategyTile.local(localStrategy: summary),
      ),
    );
    final reached = Completer<void>();
    final held = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async {
      if (!reached.isCompleted) {
        reached.complete();
        await held.future;
      }
      return disk.path;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async => disk.path));

    await tester.tap(find.byType(StrategyTile), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    for (var turn = 0; turn < 20 && !reached.isCompleted; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(reached.isCompleted, isTrue);

    await openWithAnEdit(tester, 'opened-meanwhile');
    held.complete();
    await settleWithDisk(tester);

    expect(strategies.saved, isNot(contains('tile-strategy')));
    await expectItsEditSaves(tester, 'opened-meanwhile');
    await leaveEditors(tester, container);
  });

  Future<void> untilOpen(WidgetTester tester, String id) async {
    for (var turn = 0;
        turn < 40 && container.read(strategyProvider).strategyId != id;
        turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(container.read(strategyProvider).strategyId, id);
  }

  for (final inPlace in [true, false]) {
    testOnScreen(
        inPlace
            ? 'an editor whose first load gives way to an open in its place '
                'stays and shows that open'
            : 'an editor whose first load gives way to an open in an editor '
                'of its own leaves', (tester) async {
      await tester.runAsync(() async {
        await _stored('slow-a');
        await _stored('local-b');
      });
      await pumpLibraryWithEditors(tester, container);
      final slowA = pages.held['slow-a'] = Completer<void>();
      final b = inPlace ? 'cloud-b' : 'local-b';
      final heldB = Completer<void>();
      if (inPlace) {
        _ReadsItsHeader.held[b] = heldB;
      } else {
        pages.held[b] = heldB;
      }
      expect(
        StrategyView.open(
          appNavigatorKey.currentState!,
          asked: strategies.askedByTheUserNow(),
          initialStrategyId: 'slow-a',
          initialStrategyName: 'slow-a',
        ),
        isA<Pushed>(),
      );
      await untilOpen(tester, 'slow-a');
      final editorA = mouseNavigationRouteObserver.topRoute;

      if (inPlace) {
        container.read(sharedStrategyToOpenProvider.notifier).state = b;
      } else {
        expect(
          StrategyView.open(
            appNavigatorKey.currentState!,
            asked: strategies.askedByTheUserNow(),
            initialStrategyId: b,
            initialStrategyName: b,
          ),
          isA<Pushed>(),
        );
      }
      await settleWithDisk(tester);
      slowA.complete();
      await settleWithDisk(tester);
      heldB.complete();
      await untilOpen(tester, b);
      await settleWithDisk(tester);

      expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
      expect(mouseNavigationRouteObserver.topRoute?.settings.name,
          Routes.strategyView);
      if (inPlace) {
        expect(mouseNavigationRouteObserver.topRoute, same(editorA));
      } else {
        expect(mouseNavigationRouteObserver.topRoute, isNot(same(editorA)));
      }
      await leaveEditors(tester, container);
    });
  }

  testOnScreen(
      'a window close sends its release and its close together, so the '
      'window is never left released while it waits, and a second close '
      'meanwhile is no new question', (tester) async {
    await tester.runAsync(() => _stored('closing-edit'));
    await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'closing-edit');
    final calls = <String>[];
    final platformReplies = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'),
            (call) async {
      final allows = call.method == 'setPreventClose' &&
          (call.arguments as Map)['isPreventClose'] == false;
      calls.add(allows
          ? 'allow close'
          : call.method == 'setPreventClose'
              ? 'prevent close'
              : call.method);
      if (allows) await platformReplies.future;
      return null;
    });

    closeTheWindow(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Don't save"));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['allow close', 'close']);

    closeTheWindow(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Save changes?'), findsNothing);
    expect(calls, ['allow close', 'close']);
    platformReplies.complete();
    await tester.pump();
    await leaveEditors(tester, container);
  });

  for (final (order, exitFirst) in [('before', true), ('after', false)]) {
    testOnScreen(
      'a cancelled close leaves a library that still saves, and an answered '
      'one closes it once, when the platform asks to exit $order the window '
      'reports the close',
      (tester) async {
        await tester.runAsync(() => _stored('kept-open'));
        final windowCalls = await pumpLibraryWithEditors(tester, container);
        await openWithAnEdit(tester, 'kept-open');
        final library = _ClosesTheLibrary();
        final listener = _closesOnExit(library);
        Future<AppExitResponse> close() {
          if (!exitFirst) closeTheWindow(tester);
          final answer = listener.didRequestAppExit();
          if (exitFirst) closeTheWindow(tester);
          return answer;
        }

        final cancelled = close();
        await settleWithDisk(tester);
        expect(find.text('Save changes?'), findsOneWidget);
        expect(library.closes, 0);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await cancelled, AppExitResponse.cancel);
        expect(library.closes, 0);

        container.read(agentProvider.notifier).addAgent(
              PlacedAgent(
                id: 'after-cancel',
                type: AgentType.sova,
                position: const Offset(600, 500),
              ),
            );
        await expectItsEditSaves(tester, 'kept-open');

        container.read(agentProvider.notifier).addAgent(
              PlacedAgent(
                id: 'saved-by-the-prompt',
                type: AgentType.sage,
                position: const Offset(700, 500),
              ),
            );
        windowCalls.clear();
        final answered = close();
        await settleWithDisk(tester);
        expect(library.closes, 0);
        await tester.tap(find.text('Save'));
        await settleWithDisk(tester);
        expect(await answered, AppExitResponse.exit);
        expect(library.closes, 1);
        expect(_preventClose(windowCalls), [false]);

        await tester.runAsync(reloadStoreLibrary);
        expect(
          (await _whilePumped(
            tester,
            () => savedStrategy('kept-open'),
          ))
              .pages
              .expand((page) => page.agentData)
              .map((agent) => agent.id),
          containsAll([
            'placed-on-kept-open',
            'after-cancel',
            'saved-by-the-prompt',
          ]),
        );
        await leaveEditors(tester, container);
      },
    );
  }

  testOnScreen(
    'an exit with no editor on screen closes the library and asks nothing, '
    'and an editor that opens meanwhile does not hold the window',
    (tester) async {
      await tester.runAsync(() => _stored('opened-too-late'));
      final windowCalls = await pumpLibraryWithEditors(tester, container);
      final library = _ClosesTheLibrary()..held = Completer<void>();
      final exiting = _closesOnExit(library).didRequestAppExit();
      await tester.pump();
      expect(library.closes, 1);

      await openWithAnEdit(tester, 'opened-too-late');
      closeTheWindow(tester);
      await tester.pumpAndSettle();

      expect(find.text('Save changes?'), findsNothing);
      expect(_preventClose(windowCalls), isEmpty);
      library.held!.complete();
      expect(await exiting, AppExitResponse.exit);
      await leaveEditors(tester, container);
    },
  );

  testOnScreen(
      'an editor for a local strategy that is not stored leaves and says it '
      'could not load', (tester) async {
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'never-stored',
        initialStrategyName: 'never-stored',
      ),
      isA<Pushed>(),
    );
    await settleWithDisk(tester);

    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
    expect(find.text('Could not load strategy.'), findsOneWidget);
    expect(container.read(strategyProvider).strategyId, isNull);
    await leaveEditors(tester, container);
  });

  Future<void> settleUntilSaid(WidgetTester tester) async {
    await settleWithDisk(
      tester,
      until: () => find.text('Could not load strategy.').evaluate().isNotEmpty,
    );
    // The editor it failed in may still be sliding away.
    await settleWithDisk(tester);
  }

  testOnScreen(
      'a cloud editor whose open fails after it put the strategy on screen '
      'closes it, leaves and says it could not load', (tester) async {
    container.read(_cloudReady.notifier).state = true;
    pages.fails.add('broken-cloud');
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'broken-cloud',
        initialStrategyName: 'broken-cloud',
        initialStrategySource: StrategySource.cloud,
      ),
      isA<Pushed>(),
    );
    await settleUntilSaid(tester);

    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
    expect(find.text('Could not load strategy.'), findsOneWidget);
    expect(container.read(strategyProvider).strategyId, isNull);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "a replay card's Open whose captured page lands after another strategy "
      'opened gives way to it: that strategy keeps its edit, which saves, and '
      'the replay keeps playing', (tester) async {
    await tester.runAsync(() => _stored('opened-meanwhile'));
    final document = ReplayDocument.fromBytes(icrp(sampleJson()));
    final playback = ReplayPlayback(
      document: document,
      projection: ReplayMapProjection.forMapPath(document.match.mapPath)!,
      perspective: ReplayTeam.red,
    );
    addTearDown(playback.dispose);
    await pumpLibraryWithEditors(
      tester,
      container,
      library: SizedBox(
        width: 420,
        height: 700,
        child: ReplayMatchCard(
          playback: playback,
          drawing: ReplayDrawing(playback),
          map: MapValue.ascent,
          onReturnFromEditor: () {},
        ),
      ),
    );
    await tester.tap(find.text('Capture'));
    await settleWithDisk(tester);
    captures.waitFor('captured-cloud', 'captured-page');
    await tester.pump();
    await tester.tap(find.text('Open'));
    await tester.pump();

    playback.play();
    await openWithAnEdit(tester, 'opened-meanwhile');
    captures.land();
    await settleWithDisk(tester);

    expect(playback.playing, isTrue);
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    await expectItsEditSaves(tester, 'opened-meanwhile');
    playback.pause();
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "an editor that leaves while the close question's Save writes ends "
      'with the window closed once, with no second press', (tester) async {
    await tester.runAsync(() => _stored('leaves-during-close'));
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'leaves-during-close');
    final editor = mouseNavigationRouteObserver.topRoute!;

    final held = strategies.held = Completer<void>();
    closeTheWindow(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(strategies.closeStrategy(asked: strategies.askedByTheUserNow()),
        isA<Changed>());
    appNavigatorKey.currentState!.removeRoute(editor);
    await tester.pumpAndSettle();
    held.complete();
    strategies.held = null;
    await settleWithDisk(tester);

    expect(windowCalls.where((call) => call.method == 'close'), hasLength(1));
    await leaveEditors(tester, container);
  });

  testOnScreen('one close with two editors on screen asks once',
      (tester) async {
    await tester.runAsync(() async {
      await _stored('under');
      await _stored('over');
    });
    await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'under');
    await openWithAnEdit(tester, 'over');
    expect(find.byType(StrategyView, skipOffstage: false), findsNWidgets(2));

    closeTheWindow(tester);
    await tester.pumpAndSettle();

    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a second close while the close question is up is no new question, and '
      'Cancel closes nothing', (tester) async {
    await tester.runAsync(() => _stored('closed-twice'));
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'closed-twice');
    windowCalls.clear();

    closeTheWindow(tester);
    await tester.pumpAndSettle();
    closeTheWindow(tester);
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(windowCalls, isEmpty);
    expect(container.read(strategyProvider).strategyId, 'closed-twice');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a share link that arrives while a cloud open with no editor holds its '
      'first page opens in an editor of its own', (tester) async {
    await pumpLibraryWithEditors(tester, container);
    container.read(_cloudReady.notifier).state = true;
    final firstPage = pages.held['header-shown'] = Completer<void>();
    OpenChange? headerOpened;
    unawaited(strategies
        .openCloud('header-shown', asked: strategies.askedByTheUserNow())
        .then((change) => headerOpened = change));
    await untilOpen(tester, 'header-shown');
    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);

    container.read(sharedStrategyToOpenProvider.notifier).state =
        'linked-cloud';
    await settleWithDisk(tester);
    firstPage.complete();
    await untilOpen(tester, 'linked-cloud');
    await settleWithDisk(tester);
    expect(headerOpened, isA<GaveWay>());
    await settleWithDisk(tester);

    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    expect(mouseNavigationRouteObserver.topRoute?.settings.name,
        Routes.strategyView);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'an editor whose first load throws after a newer open took it in place '
      'shows that open, not its loading screen', (tester) async {
    await tester.runAsync(() => _stored('throws-a'));
    await pumpLibraryWithEditors(tester, container);
    final readA = pages.held['throws-a'] = Completer<void>();
    pages.fails.add('throws-a');
    final readB = _ReadsItsHeader.held['cloud-b'] = Completer<void>();
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'throws-a',
        initialStrategyName: 'throws-a',
      ),
      isA<Pushed>(),
    );
    await untilOpen(tester, 'throws-a');
    final editor = mouseNavigationRouteObserver.topRoute;

    container.read(sharedStrategyToOpenProvider.notifier).state = 'cloud-b';
    await settleWithDisk(tester);
    readA.complete();
    await settleWithDisk(tester);
    readB.complete();
    await untilOpen(tester, 'cloud-b');
    await settleWithDisk(tester);

    expect(mouseNavigationRouteObserver.topRoute, same(editor));
    expect(find.byType(StrategyViewSkeleton), findsNothing);
    await leaveEditors(tester, container);
  });

  Future<void> quickSwitchTo(WidgetTester tester, String id) async {
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey('strategy-quick-switcher-control')),
      matching: find.byType(ShadIconButton),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(id));
  }

  Future<void> openClean(WidgetTester tester, String id) async {
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: id,
        initialStrategyName: id,
      ),
      isA<Pushed>(),
    );
    await settleUntilOpen(tester, container, id);
    expect(container.read(strategyProvider).strategyId, id);
  }

  void expectSaidAndInTheLibrary() {
    expect(find.text('Could not load strategy.'), findsOneWidget);
    expect(container.read(strategyProvider).isOpen, isFalse);
    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
  }

  testOnScreen(
      'a quick switch whose strategy fails to load after it became the open '
      'one says so and goes back to the library', (tester) async {
    await tester.runAsync(() async {
      await _stored('switched-from');
      await _stored('fails', lastEdited: DateTime(2100));
    });
    await pumpLibraryWithEditors(tester, container);
    await openClean(tester, 'switched-from');
    pages.fails.add('fails');

    await quickSwitchTo(tester, 'fails');
    await settleUntilSaid(tester);

    expectSaidAndInTheLibrary();
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a quick switch that fails before the strategy on screen is let go says '
      'so and stays on it', (tester) async {
    await tester.runAsync(() async {
      await _stored('stays-open');
      await _stored('fails', lastEdited: DateTime(2100));
    });
    await pumpLibraryWithEditors(tester, container);
    await openClean(tester, 'stays-open');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider,
            (call) async => throw PlatformException(code: 'no-folder'));
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (call) async => disk.path));

    await quickSwitchTo(tester, 'fails');
    await settleUntilSaid(tester);

    expect(find.text('Could not load strategy.'), findsOneWidget);
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    container.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: 'placed-on-stays-open',
          type: AgentType.jett,
          position: const Offset(500, 500),
        ));
    await expectItsEditSaves(tester, 'stays-open');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'the back button to a strategy that fails to load says so and goes back '
      'to the library', (tester) async {
    await tester.runAsync(() async {
      await _stored('fails');
      await _stored('went-to', lastEdited: DateTime(2100));
    });
    await pumpLibraryWithEditors(tester, container);
    await openClean(tester, 'fails');
    await quickSwitchTo(tester, 'went-to');
    await settleUntilOpen(tester, container, 'went-to');
    expect(container.read(strategyProvider).strategyId, 'went-to');
    pages.fails.add('fails');

    await tester.tapAt(const Offset(1200, 700),
        buttons: kBackMouseButton, kind: PointerDeviceKind.mouse);
    await settleUntilSaid(tester);

    expectSaidAndInTheLibrary();
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "a tile's Export whose strategy fails to load says so and leaves "
      'nothing open', (tester) async {
    await tester.runAsync(() => _stored('fails'));
    final summary =
        container.read(localLibraryViewProvider).strategy('fails')!;
    await pumpLibraryWithEditors(
      tester,
      container,
      library: SizedBox(
        width: 400,
        height: 300,
        child: StrategyTile.local(localStrategy: summary),
      ),
    );
    pages.fails.add('fails');

    await tester.tap(find.byType(StrategyTile), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await settleUntilSaid(tester);

    expectSaidAndInTheLibrary();
    await leaveEditors(tester, container);
  });

  void viewThroughALink(String strategyId) {
    container.read(shareLinkViewProvider.notifier).state =
        (strategyPublicId: strategyId, token: '$strategyId-token');
  }

  Future<void> expectOpenInItsOwnEditor(
    WidgetTester tester,
    String id, {
    required Route<dynamic> notIn,
  }) async {
    await untilOpen(tester, id);
    await settleUntilOpen(tester, container, id);
    expect(container.read(strategyProvider).strategyId, id);
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    final editor = tester
        .widget<StrategyView>(find.byType(StrategyView, skipOffstage: false));
    expect(editor.initialStrategyId, id);
    expect(editor.communityPost, isNull);
    expect(mouseNavigationRouteObserver.editorRoute, isNot(same(notIn)));
    expect(notIn.isActive, isFalse);
  }

  void followLink(String id) => id.endsWith('-post')
      ? container.read(communityPostToOpenProvider.notifier).state =
          PostLinkArrived(id)
      : container.read(sharedStrategyToOpenProvider.notifier).state = id;

  for (final links in [
    ['older-post', 'older-link', 'newest-link'],
    ['older-post', 'older-link', 'newest-post'],
  ]) {
    testOnScreen(
        'links followed while a lineup is being written wait for it: Done '
        'saves the notes, then only ${links.last} opens, once, after its own '
        'question about unsaved work', (tester) async {
      await tester.runAsync(() => _stored('local-a'));
      await pumpLibraryWithEditors(tester, container);
      await openWithAnEdit(tester, 'local-a');
      container
          .read(interactionStateProvider.notifier)
          .update(InteractionState.lineUpPlacing);
      container.read(lineUpProvider.notifier)
        ..setDraftAgent(PlacedAgent(
          id: 'draft-agent',
          type: AgentType.jett,
          position: const Offset(400, 400),
        ))
        ..setDraftAbility(PlacedAbility(
          id: 'draft-ability',
          data: AgentData.agents[AgentType.jett]!.abilities.first,
          position: const Offset(600, 600),
        ));
      unawaited(showDialog<void>(
        context: appNavigatorKey.currentContext!,
        builder: (_) => const CreateLineupDialog(),
      ));
      await settleWithDisk(tester);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(CreateLineupDialog),
              matching: find.byType(EditableText),
            )
            .last,
        'jump, then throw',
      );
      final opening = <String>[];
      final openings = container.listen(strategyOpeningProvider, (_, now) {
        if (now != null) opening.add(now.strategyId);
      });
      addTearDown(openings.close);

      if (links.last == 'newest-link') {
        (container.read(authProvider.notifier) as _SignedOut).signIn();
        expect(container.read(isCloudWorkspaceAvailableProvider), isFalse);
      }
      for (final id in links) {
        followLink(id);
        await settleWithDisk(tester);
      }
      expect(container.read(strategyProvider).strategyId, 'local-a');
      expect(find.text('Save changes?'), findsNothing);
      expect(find.text('jump, then throw'), findsOneWidget);
      expect(
        find.text('The shared strategy will open once you close this.'),
        findsWidgets,
      );

      await tester.tap(find.descendant(
        of: find.byType(CreateLineupDialog),
        matching: find.text('Done'),
      ));
      await settleWithDisk(tester);
      expect(find.byType(CreateLineupDialog), findsNothing);
      expect(find.text('Save changes?'), findsOneWidget);
      expect(opening, isEmpty);

      await tester.tap(find.text('Save'));
      await settleWithDisk(tester);
      await settleWithDisk(tester);
      expect([...posts.asked, ...opening], [links.last]);
      if (links.last == 'newest-post') {
        posts.release();
        await settleWithDisk(tester);
        expect(
          container.read(communityPostViewProvider)?.publicId,
          'newest-post',
        );
        expect(
          find.byType(StrategyView, skipOffstage: false),
          findsOneWidget,
        );
      }
      expect(
        (await _whilePumped(tester, () => savedStrategy('local-a')))
            .pages
            .expand((page) => page.lineUpLinks)
            .map((link) => link.notes),
        contains('jump, then throw'),
      );
      await leaveEditors(tester, container);
    });
  }

  _SignedOut auth() => container.read(authProvider.notifier) as _SignedOut;

  void endSignOut({required bool signedOut}) {
    if (signedOut) auth().sessionEnded();
    signOutEnds.complete(signedOut);
  }

  Future<void> confirmSignOutInSettings(WidgetTester tester) async {
    auth().signIn();
    unawaited(showSettingsDialog(appNavigatorKey.currentContext!));
    await settleWithDisk(tester);
    await tester.tap(find.text('Profile').first);
    await settleWithDisk(tester);
    await tester.tap(find.byKey(const ValueKey('settings-sign-out')));
    await settleWithDisk(tester);
    await tester.tap(find.byKey(const ValueKey('sign-out-confirm')));
    await settleWithDisk(tester);
  }

  for (final signsOutFirst in [false, true]) {
    testOnScreen(
        'a link to one account\'s library that waits behind Settings while the '
        'player ${signsOutFirst ? 'signs out and into' : 'switches to'} '
        'another account does not open', (tester) async {
      await tester.runAsync(() => _stored('local-a'));
      await pumpLibraryWithEditors(tester, container);
      await openWithAnEdit(tester, 'local-a');
      if (signsOutFirst) {
        await confirmSignOutInSettings(tester);
      } else {
        auth().signIn();
        unawaited(showSettingsDialog(appNavigatorKey.currentContext!));
        await settleWithDisk(tester);
      }
      followLink('link-of-account-a');
      await settleWithDisk(tester);
      if (signsOutFirst) endSignOut(signedOut: true);
      auth().signIn('account-b', true);
      await settleWithDisk(tester);
      appNavigatorKey.currentState!.popUntil((route) =>
          route == mouseNavigationRouteObserver.editorRoute);
      await settleWithDisk(tester);

      expect(find.text('Save changes?'), findsNothing);
      await expectItsEditSaves(tester, 'local-a');
      await leaveEditors(tester, container);
    });
  }

  testOnScreen(
      'a slow Community link that a newer link has replaced does not promise '
      'to open once the dialog on screen closes', (tester) async {
    await tester.runAsync(() => _stored('local-a'));
    await pumpLibraryWithEditors(tester, container);
    followLink('slow-post');
    await settleWithDisk(tester);
    expect(posts.asked, ['slow-post']);
    followLink('newer-link');
    await settleWithDisk(tester);
    await openWithAnEdit(tester, 'local-a');
    unawaited(showDialog<void>(
      context: appNavigatorKey.currentContext!,
      builder: (_) => const Dialog(child: Text('typed notes')),
    ));
    await settleWithDisk(tester);

    posts.release();
    await settleWithDisk(tester);
    expect(find.text('typed notes'), findsOneWidget);
    expect(
      find.text('The shared strategy will open once you close this.'),
      findsNothing,
    );
    appNavigatorKey.currentState!.pop();
    await settleWithDisk(tester);
    await expectItsEditSaves(tester, 'local-a');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a Community link whose post loads after the player opened a strategy '
      'and a dialog waits for the dialog', (tester) async {
    await tester.runAsync(() => _stored('local-a'));
    await pumpLibraryWithEditors(tester, container);
    followLink('slow-post');
    await settleWithDisk(tester);
    expect(posts.asked, ['slow-post']);
    await openWithAnEdit(tester, 'local-a');
    unawaited(showDialog<void>(
      context: appNavigatorKey.currentContext!,
      builder: (_) => const Dialog(child: Text('typed notes')),
    ));
    await settleWithDisk(tester);

    posts.release();
    await settleWithDisk(tester);
    expect(find.text('typed notes'), findsOneWidget);
    expect(find.text('Save changes?'), findsNothing);

    appNavigatorKey.currentState!.pop();
    await settleWithDisk(tester);
    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await settleWithDisk(tester);
    expect(container.read(communityPostViewProvider)?.publicId, 'slow-post');
    await leaveEditors(tester, container);
  });

  for (final signedOut in [true, false]) {
    testOnScreen(
        'signing out of the account from Settings, '
        '${signedOut ? 'done' : 'failed'}, leaves a local strategy in its '
        'editor with its unsaved edit, which saves', (tester) async {
      await tester.runAsync(() => _stored('local-a'));
      await pumpLibraryWithEditors(tester, container);
      await openWithAnEdit(tester, 'local-a');
      await settleWithDisk(tester);
      final editor = mouseNavigationRouteObserver.editorRoute!;

      await confirmSignOutInSettings(tester);
      expect(editor.isActive, isTrue);
      endSignOut(signedOut: signedOut);
      await settleWithDisk(tester);

      expect(editor.isActive, isTrue);
      expect(find.text('Sign out failed'),
          signedOut ? findsNothing : findsOneWidget);
      expect(container.read(strategySaveStateProvider).unsaved, isTrue);
      await expectItsEditSaves(tester, 'local-a');
      await leaveEditors(tester, container);
    });

    testOnScreen(
        'a cloud editor closes when sign-out is confirmed, and a share link '
        'followed before sign-out ${signedOut ? 'is done' : 'fails'} opens '
        'only after that, and stays open', (tester) async {
      await pumpLibraryWithEditors(tester, container);
      viewThroughALink('cloud-open');
      container.read(sharedStrategyToOpenProvider.notifier).state =
          'cloud-open';
      await untilOpen(tester, 'cloud-open');
      await settleWithDisk(tester);

      await confirmSignOutInSettings(tester);
      expect(container.read(strategyProvider).isOpen, isFalse);
      expect(find.byType(StrategyView, skipOffstage: false), findsNothing);

      viewThroughALink('linked-cloud');
      container.read(sharedStrategyToOpenProvider.notifier).state =
          'linked-cloud';
      await settleWithDisk(tester);
      expect(container.read(strategyProvider).isOpen, isFalse);
      expect(find.byType(StrategyView, skipOffstage: false), findsNothing);

      endSignOut(signedOut: signedOut);
      await untilOpen(tester, 'linked-cloud');
      await settleWithDisk(tester);
      expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
      await leaveEditors(tester, container);
    });
  }

  for (final signsInAgain in [false, true]) {
    testOnScreen(
        'Settings opened after a cloud editor closed for a sign-out stays when '
        'that ends${signsInAgain ? ' after signing in again, which is not '
            'called a failed sign-out' : ''}', (tester) async {
      await pumpLibraryWithEditors(tester, container);
      viewThroughALink('cloud-open');
      container.read(sharedStrategyToOpenProvider.notifier).state =
          'cloud-open';
      await untilOpen(tester, 'cloud-open');
      await settleWithDisk(tester);
      await confirmSignOutInSettings(tester);
      auth().sessionEnded();
      unawaited(showSettingsDialog(appNavigatorKey.currentContext!));
      await settleWithDisk(tester);

      if (signsInAgain) auth().signIn();
      signOutEnds.complete(!signsInAgain);
      await settleWithDisk(tester);

      expect(find.byType(SettingsTab), findsOneWidget);
      expect(find.text('Sign out failed'), findsNothing);
      await leaveEditors(tester, container);
    });
  }

  testOnScreen(
      'a cloud strategy still being read when sign-out is confirmed never '
      'opens', (tester) async {
    await pumpLibraryWithEditors(tester, container);
    viewThroughALink('slow-cloud');
    final read = _ReadsItsHeader.held['slow-cloud'] = Completer<void>();
    container.read(sharedStrategyToOpenProvider.notifier).state = 'slow-cloud';
    await settleWithDisk(tester);

    await confirmSignOutInSettings(tester);
    read.complete();
    await settleWithDisk(tester);
    expect(container.read(strategyProvider).isOpen, isFalse);
    endSignOut(signedOut: true);
    await settleWithDisk(tester);

    expect(container.read(strategyProvider).isOpen, isFalse);
    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a cloud strategy still being read in the editor of a local one when '
      'sign-out is confirmed never opens, and the local one stays and saves '
      'edits', (tester) async {
    await tester.runAsync(() => _stored('local-a'));
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'local-a',
        initialStrategyName: 'local-a',
      ),
      isA<Pushed>(),
    );
    await settleUntilOpen(tester, container, 'local-a');
    final editor = mouseNavigationRouteObserver.editorRoute!;
    viewThroughALink('slow-cloud');
    final read = _ReadsItsHeader.held['slow-cloud'] = Completer<void>();
    container.read(sharedStrategyToOpenProvider.notifier).state = 'slow-cloud';
    await settleWithDisk(tester);
    expect(container.read(strategyOpeningProvider)?.strategyId, 'slow-cloud');

    await confirmSignOutInSettings(tester);
    read.complete();
    endSignOut(signedOut: true);
    await settleUntilOpen(tester, container, 'local-a');
    await settleWithDisk(tester);

    expect(editor.isActive, isTrue);
    container.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: 'placed-on-local-a',
          type: AgentType.jett,
          position: const Offset(500, 500),
        ));
    await expectItsEditSaves(tester, 'local-a');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a share link that arrives before a pushed editor drew its first frame '
      'opens in an editor of its own, and the pushed one leaves',
      (tester) async {
    await tester.runAsync(() => _stored('pushed-first'));
    await pumpLibraryWithEditors(tester, container);
    viewThroughALink('linked-cloud');
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'pushed-first',
        initialStrategyName: 'pushed-first',
      ),
      isA<Pushed>(),
    );
    final first = mouseNavigationRouteObserver.editorRoute!;
    container.read(sharedStrategyToOpenProvider.notifier).state =
        'linked-cloud';

    await expectOpenInItsOwnEditor(tester, 'linked-cloud', notIn: first);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a share link that arrives while a cloud editor waits for the cloud '
      'opens in an editor of its own, which stays when that wait ends '
      'without the cloud', (tester) async {
    container.read(_cloudReady.notifier).state = null;
    await pumpLibraryWithEditors(tester, container);
    viewThroughALink('linked-cloud');
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'waits-for-cloud',
        initialStrategyName: 'waits-for-cloud',
        initialStrategySource: StrategySource.cloud,
      ),
      isA<Pushed>(),
    );
    final first = mouseNavigationRouteObserver.editorRoute!;
    await tester.pump();
    container.read(sharedStrategyToOpenProvider.notifier).state =
        'linked-cloud';
    await untilOpen(tester, 'linked-cloud');
    container.read(_cloudReady.notifier).state = false;

    await expectOpenInItsOwnEditor(tester, 'linked-cloud', notIn: first);
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "a share link that arrives while a Community post's header is still "
      'being read opens in a plain editor, never in the post', (tester) async {
    container.read(_cloudReady.notifier).state = true;
    final header =
        _ReadsItsHeader.held['held-post-strategy'] = Completer<void>();
    await pumpLibraryWithEditors(tester, container);
    viewThroughALink('linked-cloud');
    expect(
      StrategyView.openPost(
        appNavigatorKey.currentState!,
        _post('held-post'),
        asked: strategies.askedByTheUserNow(),
      ),
      isA<Pushed>(),
    );
    final post = mouseNavigationRouteObserver.editorRoute!;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    container.read(sharedStrategyToOpenProvider.notifier).state =
        'linked-cloud';

    await expectOpenInItsOwnEditor(tester, 'linked-cloud', notIn: post);
    header.complete();
    await expectOpenInItsOwnEditor(tester, 'linked-cloud', notIn: post);
    await leaveEditors(tester, container);
  });

  testOnScreen('a route with no editor claim is never claimed in place',
      (tester) async {
    await pumpLibraryWithEditors(tester, container);
    final asked = strategies.askedByTheUserNow();

    expect(
      StrategyView.claimInPlace(
          ModalRoute.of(libraryContext)!, strategies, asked),
      isNull,
    );
    expect(asked.isNow(strategies.askedByTheUserNow()), isTrue);
  });

  testOnScreen(
      'a window close sent while the app stays open leaves the next close '
      'free to ask, once an editor is on screen again', (tester) async {
    await tester.runAsync(() async {
      await _stored('closed-once');
      await _stored('opened-after');
    });
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'closed-once');
    closeTheWindow(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Don't save"));
    await tester.pumpAndSettle();
    expect(windowCalls.map((call) => call.method), contains('close'));
    expect(strategies.closeStrategy(asked: strategies.askedByTheUserNow()),
        isA<Changed>());
    appNavigatorKey.currentState!.popUntil((route) => route.isFirst);
    await settleWithDisk(tester);
    expect(StrategyView.onScreen.value, 0);

    await openWithAnEdit(tester, 'opened-after');
    closeTheWindow(tester);
    await tester.pumpAndSettle();

    expect(find.text('Save changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a cloud editor whose strategy is not kept on this device says it needs '
      'a connection, not that it failed to load', (tester) async {
    container.read(_cloudReady.notifier).state = true;
    _ReadsItsHeader.notKept.add('not-kept');
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'not-kept',
        initialStrategyName: 'not-kept',
        initialStrategySource: StrategySource.cloud,
      ),
      isA<Pushed>(),
    );
    await settleWithDisk(tester);

    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
    expect(
      find.text(
        "This strategy isn't kept on this computer yet. Connect to open it.",
      ),
      findsOneWidget,
    );
    expect(find.text('Could not load strategy.'), findsNothing);
    await leaveEditors(tester, container);
  });

  for (final (name, first, second) in [
    ('two closes', 'close', 'close'),
    ('a close, then a link', 'close', 'link'),
    ('a link, then a close', 'link', 'close'),
  ]) {
    testOnScreen(
        "$name answered Don't save close the window once, and open no link",
        (tester) async {
      await tester.runAsync(() => _stored('closing'));
      final windowCalls = await pumpLibraryWithEditors(tester, container);
      await openWithAnEdit(tester, 'closing');
      void ask(String exit) {
        if (exit == 'close') {
          closeTheWindow(tester);
        } else {
          container.read(communityPostToOpenProvider.notifier).state =
              const PostLinkArrived('linked-post');
        }
      }

      ask(first);
      await tester.pumpAndSettle();
      ask(second);
      await tester.pumpAndSettle();
      expect(find.text('Save changes?'), findsOneWidget);
      windowCalls.clear();
      await tester.tap(find.text("Don't save"));
      await settleWithDisk(tester);

      expect(
        windowCalls.map((call) => call.method),
        ['setPreventClose', 'close'],
      );
      expect(posts.asked, isNot(contains('linked-post')));
      await leaveEditors(tester, container);
    });
  }

  testOnScreen(
      'an exit question whose editor leaves the screen while its prompt is '
      'up ends, and everyone waiting on it stays', (tester) async {
    await tester.runAsync(() => _stored('leaves-the-screen'));
    await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'leaves-the-screen');
    LeaveAnswer? answer;
    unawaited(guardUnsavedStrategyExit(
      context: tester.element(find.byType(StrategyView)),
      ref: libraryRef,
      source: 'editor-test-editor-leaves',
    ).then((answered) => answer = answered));
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);

    appNavigatorKey.currentState!
        .removeRoute(mouseNavigationRouteObserver.editorRoute!);
    await tester.pumpAndSettle();

    expect(find.byType(StrategyView, skipOffstage: false), findsNothing);
    expect(find.text('Save changes?'), findsNothing);
    expect(answer, isA<Superseded>());
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a window close that joined a question another strategy then took over '
      'closes the window once, that strategy having nothing unsaved',
      (tester) async {
    await tester.runAsync(() async {
      await _stored('asked-first');
      await _stored('took-over');
    });
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'asked-first');
    final editor = mouseNavigationRouteObserver.topRoute!;

    await tester.tap(_leaveButton());
    await tester.pumpAndSettle();
    closeTheWindow(tester);
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);

    final claimed = StrategyView.claimInPlace(
        editor, strategies, strategies.askedByTheUserNow())!;
    expect(
      await _whilePumped(
          tester, () => strategies.openLocal('took-over', asked: claimed)),
      isA<Changed>(),
    );
    await tester.pumpAndSettle();

    expect(find.text('Save changes?'), findsNothing);
    expect(windowCalls.where((call) => call.method == 'close'), hasLength(1));
    expect(container.read(strategyProvider).strategyId, 'took-over');
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a window close whose prompt is up when the last editor leaves closes '
      'the window once, with no second press', (tester) async {
    await tester.runAsync(() => _stored('last-editor-leaves'));
    final windowCalls = await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'last-editor-leaves');
    closeTheWindow(tester);
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);

    appNavigatorKey.currentState!
        .removeRoute(mouseNavigationRouteObserver.editorRoute!);
    await settleWithDisk(tester);

    expect(StrategyView.onScreen.value, 0);
    expect(find.text('Save changes?'), findsNothing);
    expect(windowCalls.where((call) => call.method == 'close'), hasLength(1));
    await leaveEditors(tester, container);
  });

  testOnScreen(
      "a Community link whose question another strategy took over gives way: "
      "the link's post is not read or opened", (tester) async {
    await tester.runAsync(() async {
      await _stored('asked-for-the-link');
      await _stored('took-the-link-over');
    });
    await pumpLibraryWithEditors(tester, container);
    await openWithAnEdit(tester, 'asked-for-the-link');
    final editor = mouseNavigationRouteObserver.topRoute!;
    container.read(communityPostToOpenProvider.notifier).state =
        const PostLinkArrived('superseded-post');
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsOneWidget);

    final claimed = StrategyView.claimInPlace(
        editor, strategies, strategies.askedByTheUserNow())!;
    expect(
      await _whilePumped(tester,
          () => strategies.openLocal('took-the-link-over', asked: claimed)),
      isA<Changed>(),
    );
    await settleWithDisk(tester);

    expect(find.text('Save changes?'), findsNothing);
    expect(posts.asked, isNot(contains('superseded-post')));
    expect(container.read(strategyProvider).strategyId, 'took-the-link-over');
    expect(mouseNavigationRouteObserver.topRoute, same(editor));
    await leaveEditors(tester, container);
  });

  testOnScreen(
      'a cloud editor that opened its strategy is claimed by the next open in '
      'its place, and no second editor is pushed', (tester) async {
    container.read(_cloudReady.notifier).state = true;
    await pumpLibraryWithEditors(tester, container);
    expect(
      StrategyView.open(
        appNavigatorKey.currentState!,
        asked: strategies.askedByTheUserNow(),
        initialStrategyId: 'opened-in-the-cloud',
        initialStrategyName: 'opened-in-the-cloud',
        initialStrategySource: StrategySource.cloud,
      ),
      isA<Pushed>(),
    );
    final editor = mouseNavigationRouteObserver.editorRoute!;
    await untilOpen(tester, 'opened-in-the-cloud');
    await settleWithDisk(tester);
    expect(container.read(strategyOpeningProvider), isNull);

    final claimed = StrategyView.claimInPlace(
        editor, strategies, strategies.askedByTheUserNow());
    expect(claimed, isNotNull);
    expect(
      await tester
          .runAsync(() => strategies.openCloud('opened-next', asked: claimed!)),
      isA<Changed>(),
    );
    await settleUntilOpen(tester, container, 'opened-next');

    expect(container.read(strategyProvider).strategyId, 'opened-next');
    expect(find.byType(StrategyView, skipOffstage: false), findsOneWidget);
    expect(mouseNavigationRouteObserver.editorRoute, same(editor));
    await leaveEditors(tester, container);
  });

  Future<void> openPhoneEditor(WidgetTester tester) async {
    FormFactor.debugOverride = FormFactor.phone;
    addTearDown(() => FormFactor.debugOverride = null);
    await pumpLibraryWithEditors(tester, container);
    tester.view.physicalSize = const Size(750, 340);
    final strategy = await tester.runAsync(
        () => strategies.createNewStrategy(map: MapValue.ascent, local: true));
    expect(
        StrategyView.open(appNavigatorKey.currentState!,
            asked: strategies.askedByTheUserNow(),
            initialStrategyId: strategy!.id),
        isA<Pushed>());
    await settleUntilOpen(tester, container, strategy.id);
  }

  testOnScreen('a held eraser or roster drag cannot edit the next page',
      (tester) async {
    await openPhoneEditor(tester);
    final centre = tester.getCenter(find.byKey(const ValueKey('touch-canvas')));
    await tester.tap(find.text('Pages'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('touch-page-add')));
    await settleWithDisk(tester);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    await tester.dragFrom(centre - const Offset(55, 0), const Offset(110, 0));
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(1));

    unawaited(strategies.backwardPage());
    await settleWithDisk(tester);
    expect(container.read(drawingProvider).elements, isEmpty);
    await tester.tap(find.byIcon(LucideIcons.eraser));
    await tester.pump();
    final eraser = await tester.startGesture(centre);
    unawaited(strategies.forwardPage());
    await settleWithDisk(tester);
    expect(container.read(drawingProvider).elements, hasLength(1));
    await eraser.up();
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(1));

    await tester.tap(find.text('Agents'));
    await tester.pump();
    final brim = find.byKey(const ValueKey('touch-agent-brimstone'));
    final drag = await tester.startGesture(tester.getCenter(brim));
    await drag.moveTo(centre);
    await tester.pump();
    unawaited(strategies.backwardPage());
    await settleWithDisk(tester);
    expect(container.read(drawingProvider).elements, isEmpty);
    await drag.up();
    await tester.pump();
    expect(container.read(agentProvider), isEmpty);
    await tester.tap(brim);
    await tester.pump();
    await tester.tapAt(centre);
    await tester.pump();
    expect(container.read(agentProvider).single.type, AgentType.brimstone);
    await leaveEditors(tester, container);
  });

  testOnScreen('a phone places one item per tap and pinches without editing',
      (tester) async {
    await openPhoneEditor(tester);
    final canvas = find.byKey(const ValueKey('touch-canvas'));
    final centre = tester.getCenter(canvas);
    expect(tester.getSize(canvas).height, 340);
    for (final size in [
      const Size(800, 282),
      const Size(667, 266),
      const Size(640, 240)
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.getSize(canvas).height, size.height);
      expect(find.byKey(const ValueKey('touch-agent-yoru')).hitTestable(),
          findsOneWidget);
    }
    tester.view.physicalSize = const Size(750, 340);
    await tester.pump();
    expect(find.byKey(const ValueKey('touch-agent-yoru')).hitTestable(),
        findsOneWidget);
    final brim = find.byKey(const ValueKey('touch-agent-brimstone'));
    final from = tester.getCenter(brim);
    final cancelled = await tester.startGesture(from);
    await cancelled.moveTo(centre);
    await tester.pump();
    await cancelled.moveTo(from);
    await cancelled.up();
    await tester.pump();
    expect(container.read(agentProvider), isEmpty);
    final door = mapDoorsOf(MapValue.ascent).first;
    final onDoor = tester.getTopLeft(find.byType(MapDoorLayer)) +
        mapDoorMiddleOnCanvas(door, isAttack: true);
    await tester.tapAt(onDoor);
    await tester.pump();
    expect(changedMapDoors(container.read(utilityProvider), MapValue.ascent),
        {door.id});
    await tester.tap(find.byKey(const ValueKey('touch-agent-astra')));
    await tester.pump();
    await tester.tapAt(onDoor);
    await tester.pump();
    final before = container.read(agentProvider).single.position;
    final wobble = await tester.startGesture(onDoor);
    await wobble.moveBy(const Offset(6, 2));
    await wobble.up();
    await tester.pump();
    expect(container.read(agentProvider).single.position, before);
    expect(changedMapDoors(container.read(utilityProvider), MapValue.ascent),
        {door.id});
    await tester.tap(find.byIcon(LucideIcons.trash2));
    await tester.pump();
    expect(container.read(agentProvider), isEmpty);
    await tester.dragFrom(from, centre - from);
    await tester.pump();
    expect(container.read(agentProvider).single.type, AgentType.brimstone);
    for (final dx in [-64.0, 64.0]) {
      final smoke = find.byKey(const ValueKey('touch-ability-2'));
      final target = centre + Offset(dx, 0);
      if (dx < 0) {
        await tester.dragFrom(
            tester.getCenter(smoke), target - tester.getCenter(smoke));
      } else {
        await tester.tap(smoke);
        await tester.pump();
        await tester.tapAt(target);
      }
      await tester.pump();
    }
    expect(container.read(abilityProvider), hasLength(2));
    await tester.tapAt(centre);
    await tester.pump();
    final original = container.read(agentProvider).single.position;
    final drag = await tester.startGesture(centre);
    await drag.moveBy(const Offset(0, -40));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(container.read(agentProvider).single.position.dy,
        lessThan(original.dy));
    await tester.tap(find.byIcon(LucideIcons.undo2));
    await tester.pump();
    expect(container.read(agentProvider).single.position, original);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    Actions.invoke(primaryFocus!.context!, const NavigationActionIntent());
    await tester.pump();
    await tester.dragFrom(centre, const Offset(0, 50));
    await tester.pump();
    expect(container.read(drawingProvider).elements, isEmpty);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    final interrupted = await tester.startGesture(centre);
    await interrupted.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(container.read(drawingProvider).currentElement, isNotNull);
    await strategies.switchSide(allPages: false);
    await tester.pump();
    await interrupted.moveBy(const Offset(15, 0));
    await interrupted.up();
    await tester.pump();
    expect(container.read(drawingProvider).currentElement, isNull);
    expect(container.read(drawingProvider).elements, isEmpty);
    await strategies.switchSide(allPages: false);
    await tester.pump();
    final first = await tester.startGesture(centre);
    await first.moveBy(const Offset(-20, 0));
    await tester.pump();
    expect(container.read(drawingProvider).currentElement, isNotNull);
    await tester.tapAt(tester.getCenter(find.text('Pages')));
    await tester.pump();
    expect(container.read(drawingProvider).currentElement, isNotNull);
    final second = await tester.startGesture(centre + const Offset(20, 0));
    await second.moveBy(const Offset(45, 0));
    await first.up();
    await second.up();
    await tester.pump();
    expect(container.read(screenZoomProvider), greaterThan(1));
    expect(container.read(drawingProvider).elements, isEmpty);
    expect(container.read(drawingProvider).currentElement, isNull);
    await tester.dragFrom(centre, const Offset(0, 70));
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(1));
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    final beforePages = tester.getRect(canvas);
    await tester.tap(find.text('Pages'));
    await tester.pump();
    expect(tester.getRect(canvas), beforePages);
    expect(find.byKey(const ValueKey('touch-page-add')), findsOneWidget);
    expect(container.read(agentProvider).single.position, original);
    await tester.tap(find.text('Draw'));
    await tester.pump();
    final unfinished = await tester.startGesture(tester.getCenter(canvas));
    await unfinished.moveBy(const Offset(35, 0));
    await tester.pump();
    expect(container.read(drawingProvider).currentElement, isNotNull);
    FormFactor.debugOverride = FormFactor.tablet;
    tester.view.physicalSize = const Size(1280, 800);
    tester.element(find.byType(StrategyView)).markNeedsBuild();
    await tester.pump();
    expect(canvas, findsNothing);
    expect(container.read(drawingProvider).currentElement, isNull);
    await unfinished.up();
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(1));
    await leaveEditors(tester, container);
  });
}

CommunityPost _post(String id) => CommunityPost(
      publicId: id,
      title: id,
      map: MapValue.ascent,
      side: CommunitySide.attack,
      agents: const [],
      authorName: null,
      authorAvatarUrl: null,
      starCount: 0,
      pageCount: 1,
      lineupCount: 0,
      publishedAt: DateTime.utc(2026, 1, 1),
      strategyPublicId: '$id-strategy',
      shareToken: '$id-token',
    );
