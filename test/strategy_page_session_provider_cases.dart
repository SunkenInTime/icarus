import 'dart:async';
import 'package:icarus/strategy/canvas_shows.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/transition_provider.dart'
    hide PageTransitionState;
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';

class _FakeRemoteEditorNotifier extends RemoteEditorSnapshotNotifier {
  _FakeRemoteEditorNotifier(
    this.initialSnapshot, {
    Map<String, RemotePageSnapshot>? pageCatalog,
  }) : pageCatalog = Map<String, RemotePageSnapshot>.from(
          pageCatalog ??
              <String, RemotePageSnapshot>{
                if (initialSnapshot.activePage != null)
                  initialSnapshot.activePage!.page.publicId:
                      initialSnapshot.activePage!,
              },
        );

  RemoteEditorSnapshot initialSnapshot;
  final Map<String, RemotePageSnapshot> pageCatalog;
  int refreshCount = 0;
  final List<String?> selectedPageIds = <String?>[];
  String? failingPageId;

  @override
  Future<RemoteEditorSnapshot?> build() async => initialSnapshot;

  void setSnapshot(RemoteEditorSnapshot snapshot) {
    initialSnapshot = snapshot;
    final active = snapshot.activePage;
    if (active != null) pageCatalog[active.page.publicId] = active;
    state = AsyncData(snapshot);
  }

  void loseAccess() => state =
      const AsyncError(StrategyAccessLost('cloud-strategy'), StackTrace.empty);

  /// Runs as each page is asked for, before it is read.
  void Function(String? pagePublicId)? onSetActivePage;

  Future<void> Function(String? pagePublicId)? holdSelectingAPage;

  /// While set, every page read fails, as with the connection down.
  bool offline = false;

  /// Runs while a page is read, before the read answers.
  Future<void> Function(String pagePublicId)? onFetchPage;

  @override
  Future<RemotePageSnapshot> fetchPage(String pagePublicId) async {
    await onFetchPage?.call(pagePublicId);
    if (offline || pagePublicId == failingPageId) {
      throw StateError('Failed to load $pagePublicId');
    }
    final page = pageCatalog[pagePublicId];
    if (page == null) throw StateError('No page $pagePublicId');
    return page;
  }

  @override
  Future<RemotePageSnapshot?> setActivePage(
    String? pagePublicId, {
    RemotePageSnapshot? fetched,
  }) async {
    selectedPageIds.add(pagePublicId);
    onSetActivePage?.call(pagePublicId);
    await holdSelectingAPage?.call(pagePublicId);
    if (pagePublicId == failingPageId) {
      throw StateError('Failed to load $pagePublicId');
    }
    final current = state.valueOrNull ?? initialSnapshot;
    if (offline && fetched == null) {
      // Like the real read: the page asked for is the active one, and its
      // read failed, so no page is held.
      state = AsyncData(
          RemoteEditorSnapshot(shell: current.shell, activePage: null));
      return null;
    }
    final page = pagePublicId == null ? null : pageCatalog[pagePublicId];
    state = AsyncData(RemoteEditorSnapshot(
      shell: current.shell,
      activePage: page,
    ));
    return page;
  }

  final List<String> watchedPageIds = <String>[];

  @override
  void showFetchedPage(RemotePageSnapshot fetched) {
    selectedPageIds.add(fetched.page.publicId);
    onSetActivePage?.call(fetched.page.publicId);
    final current = state.valueOrNull ?? initialSnapshot;
    state = AsyncData(RemoteEditorSnapshot(
      shell: current.shell,
      activePage: fetched,
    ));
  }

  @override
  Future<void> watchShownPage() async {
    final shown = state.valueOrNull?.activePage?.page.publicId;
    if (shown == null) return;
    watchedPageIds.add(shown);
    await holdSelectingAPage?.call(shown);
  }

  /// While set, a refresh reads nothing, as a read refused or cut off.
  bool readFails = false;

  /// While set, a refresh reads nothing when this holds for its count.
  bool Function(int refreshCount)? readFailsWhen;

  /// While set, the next refresh waits for it, then reads [initialSnapshot]
  /// as it is by then: a read still on its way.
  Completer<void>? refreshGate;

  /// While set, only a refresh made while this holds takes [refreshGate].
  bool Function()? gateWhen;

  @override
  Future<void> refresh() async {
    refreshCount += 1;
    final count = refreshCount;
    final gate = (gateWhen?.call() ?? true) ? refreshGate : null;
    if (gate != null) refreshGate = null;
    await gate?.future;
    final fails = readFails || (readFailsWhen?.call(count) ?? false);
    state = fails ? const AsyncData(null) : AsyncData(initialSnapshot);
  }

  @override
  Future<void> showRestoredPage(String pagePublicId) async {
    selectedPageIds.add(pagePublicId);
    await refresh();
  }

  /// A live read refused for auth: no snapshot until a later read works.
  void failRead() => state = const AsyncData(null);
}

class _FakeStrategyOpQueueNotifier extends StrategyOpQueueNotifier {
  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        durableLoaded: true,
      );
}

class _RecordingMediaQueue extends CloudMediaUploadQueueNotifier {
  final List<String> rechecked = [];

  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);

  @override
  Future<void> recheckAfterDiscardedWork(String strategyPublicId) async {
    rechecked.add(strategyPublicId);
  }
}

Future<void> _settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _drawFrame() async {
  WidgetsBinding.instance
    ..handleBeginFrame(null)
    ..handleDrawFrame();
  await _settle();
}

RemotePage _page(String id, int index,
    {int revision = 1, String? name, bool isAttack = true}) {
  final now = DateTime.utc(2026);
  return RemotePage(
    publicId: id,
    strategyPublicId: 'cloud-strategy',
    name: name ?? 'Page ${index + 1}',
    sortIndex: index,
    isAttack: isAttack,
    revision: revision,
    createdAt: now,
    updatedAt: now,
  );
}

RemoteElement _textElement(
  String pageId,
  String id,
  String value, {
  int revision = 1,
  int sortIndex = 0,
  bool worldSized = true,
  bool deleted = false,
}) {
  final text = PlacedText(id: id, position: const Offset(10, 20))..text = value;
  if (worldSized) text.markSizeAsWorld();
  final payload = Map<String, dynamic>.from(text.toJson())
    ..['elementType'] = 'text';
  return RemoteElement(
    publicId: id,
    strategyPublicId: 'cloud-strategy',
    pagePublicId: pageId,
    elementType: 'text',
    payload: cloudElementPayload(kind: 'text', data: payload),
    sortIndex: sortIndex,
    revision: revision,
    deleted: deleted,
  );
}

RemotePageSnapshot _pageSnapshot(
  RemotePage page, {
  String? text,
  int contentRevision = 1,
  CloudPayload? settings,
  List<RemoteElement>? elements,
  List<RemoteLineup> lineups = const [],
  Map<String, RemoteImageAsset> assetsById = const {},
}) {
  final now = DateTime.utc(2026);
  return RemotePageSnapshot(
    page: page,
    content: RemotePageContent(
      settings: settings ?? StrategySettings().toJson(),
      revision: contentRevision,
      createdAt: now,
      updatedAt: now,
    ),
    elements: elements ??
        (text == null
            ? const []
            : [_textElement(page.publicId, 'text-${page.publicId}', text)]),
    lineups: lineups,
    assetsById: assetsById,
  );
}

RemoteEditorSnapshot _editorSnapshot({
  required List<RemotePage> pages,
  required RemotePageSnapshot activePage,
  int shellRevision = 1,
  String? mapData,
  String? themeProfileId,
  CloudPayload? themeOverridePalette,
  String? role = 'owner',
}) {
  final now = DateTime.utc(2026);
  return RemoteEditorSnapshot(
    shell: RemoteStrategyShell(
      header: RemoteStrategyHeader(
        publicId: 'cloud-strategy',
        name: 'Cloud Strategy',
        mapData: mapData ?? Maps.mapNames[MapValue.ascent]!,
        revision: shellRevision,
        createdAt: now,
        updatedAt: now,
        themeProfileId: themeProfileId,
        themeOverridePalette: themeOverridePalette,
        role: role,
      ),
      pages: pages,
    ),
    activePage: activePage,
  );
}

Future<ProviderContainer> _cloudContainer({
  required _FakeRemoteEditorNotifier remote,
  required _FakeStrategyOpQueueNotifier queue,
  _RecordingMediaQueue? mediaQueue,
  ConvexStrategyRepository? repository,
  List<Override> overrides = const [],
}) async {
  final container = ProviderContainer(overrides: [
    ...overrides,
    remoteEditorSnapshotProvider.overrideWith(() => remote),
    strategyOpQueueProvider.overrideWith(() => queue),
    cloudMediaAccountIdProvider.overrideWithValue('account-a'),
    cloudCopyScopeProvider.overrideWithValue(null),
    cloudMediaUploadQueueProvider
        .overrideWith(() => mediaQueue ?? _RecordingMediaQueue()),
    if (repository != null)
      convexStrategyRepositoryProvider.overrideWithValue(repository),
  ]);
  addTearDown(container.dispose);
  container.read(strategyProvider.notifier).setFromState(const StrategyState(
        strategyId: 'cloud-strategy',
        strategyName: 'Cloud Strategy',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      ));
  container.listen(strategyPageSessionProvider, (_, __) {});
  await container.read(remoteEditorSnapshotProvider.future);
  final shownPage = container.read(strategyPageSessionProvider).activePageId ??
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .publicId;
  if (shownPage != null) {
    container
        .read(canvasShowsProvider.notifier)
        .shown('cloud-strategy', shownPage);
  }
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => CoordinateSystem(playAreaSize: const Size(1920, 1080)));

  late Directory strategyFiles;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    strategyFiles =
        await Directory.systemTemp.createTemp('icarus-page-session-files-');
  });
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProvider, (_) async => strategyFiles.path));
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await strategyFiles.delete(recursive: true);
  });

  test('failed animated page switch restores the previous idle page', () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final pageOneSnapshot = _pageSnapshot(pageOne, text: 'one');
    final pageTwoSnapshot = _pageSnapshot(pageTwo, text: 'two');
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(
        pages: [pageOne, pageTwo],
        activePage: pageOneSnapshot,
      ),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: pageTwoSnapshot,
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    remote.failingPageId = pageTwo.publicId;

    await container
        .read(strategyPageSessionProvider.notifier)
        .setActivePageAnimated(
          pageTwo.publicId,
          direction: PageTransitionDirection.forward,
        );

    final session = container.read(strategyPageSessionProvider);
    expect(session.activePageId, pageOne.publicId);
    expect(session.transitionState, PageTransitionState.idle);
    expect(container.read(transitionProvider).active, isFalse);
    // The page that could not be read was never made the active one.
    expect(remote.selectedPageIds, isEmpty);
    expect(
      container.read(activePageLiveSyncProvider).hydratedPageId,
      pageOne.publicId,
    );
  });

  test('two pages that differ only by a door still animate, from that door',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final door = mapDoors.firstWhere((door) => door.id == 'summit-mid');
    final row = door.row(id: 'door-row');
    final pageOneSnapshot = _pageSnapshot(pageOne, elements: [
      RemoteElement(
        publicId: row.id,
        strategyPublicId: 'cloud-strategy',
        pagePublicId: pageOne.publicId,
        elementType: 'utility',
        payload: cloudElementPayload(
          kind: 'utility',
          data: {...row.toJson(), 'elementType': 'utility'},
        ),
        sortIndex: 0,
        revision: 1,
        deleted: false,
      ),
    ]);
    final pageTwoSnapshot = _pageSnapshot(pageTwo, elements: const []);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(
        pages: [pageOne, pageTwo],
        activePage: pageOneSnapshot,
        mapData: Maps.mapNames[MapValue.summit]!,
      ),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: pageTwoSnapshot,
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    expect(container.read(utilityProvider).single.mapDoor, door.id);

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );
    await _drawFrame();

    final transition = container.read(transitionProvider);
    expect(transition.active, isTrue);
    expect(transition.entries, isEmpty);
    expect(transition.fromDoors, {door.id});
    expect(container.read(utilityProvider), isEmpty);
  });

  test('a cloud page with other drawings fades them in, as the video does',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final stroke = FreeDrawing(
      id: 'stroke',
      listOfPoints: const [Offset(10, 20), Offset(40, 50)],
      color: Colors.white,
      isDotted: false,
      hasArrow: false,
    );
    final strokeJson =
        (jsonDecode(DrawingProvider.objectToJson([stroke])) as List).single
            as Map<String, dynamic>;
    final pageOneSnapshot = _pageSnapshot(pageOne, elements: const []);
    final pageTwoSnapshot = _pageSnapshot(pageTwo, elements: [
      RemoteElement(
        publicId: stroke.id,
        strategyPublicId: 'cloud-strategy',
        pagePublicId: pageTwo.publicId,
        elementType: 'drawing',
        payload: cloudElementPayload(
          kind: 'drawing',
          data: {...strokeJson, 'elementType': 'drawing'},
        ),
        sortIndex: 0,
        revision: 1,
        deleted: false,
      ),
    ]);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [pageOne, pageTwo], activePage: pageOneSnapshot),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: pageTwoSnapshot,
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    expect(container.read(drawingProvider).elements, isEmpty);

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );
    expect(container.read(drawingProvider).elements.single.id, stroke.id);
    expect(container.read(drawingsTransitionOpacityProvider), 0);
    await _drawFrame();

    final transition = container.read(transitionProvider);
    expect(transition.active, isTrue);
    expect(transition.fadeInDrawings, isTrue);
    expect(container.read(drawingsTransitionOpacityProvider), 0);
  });

  test('two pages of only lineups animate between their marker sizes',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    RemotePageSnapshot withLineup(RemotePage page, double abilitySize) {
      final row = cloudLineupRows(
        LineUpGraph(
          origins: [
            LineUpOrigin(
              id: 'origin-${page.publicId}',
              agent: PlacedAgent(
                id: 'origin-${page.publicId}',
                type: AgentType.brimstone,
                position: const Offset(180, 220),
              ),
            ),
          ],
          landings: [
            LineUpLanding(
              id: 'landing-${page.publicId}',
              ability: PlacedAbility(
                id: 'landing-${page.publicId}',
                data: AgentData.agents[AgentType.brimstone]!.abilities[1],
                position: const Offset(320, 360),
              ),
            ),
          ],
          links: [
            LineUpLink(
              id: 'link-${page.publicId}',
              originId: 'origin-${page.publicId}',
              landingId: 'landing-${page.publicId}',
            ),
          ],
        ),
      ).rows.single;
      return _pageSnapshot(
        page,
        settings: StrategySettings(abilitySize: abilitySize).toJson(),
        lineups: [
          RemoteLineup(
            publicId: row.publicId,
            strategyPublicId: 'cloud-strategy',
            pagePublicId: page.publicId,
            payload: row.payload,
            sortIndex: 0,
            revision: 1,
            deleted: false,
          ),
        ],
      );
    }

    final pageOneSnapshot = withLineup(pageOne, 20);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [pageOne, pageTwo], activePage: pageOneSnapshot),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: withLineup(pageTwo, 35),
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );
    await _drawFrame();

    final transition = container.read(transitionProvider);
    expect(transition.active, isTrue);
    expect(transition.startAbilitySize, 20);
    expect(transition.endAbilitySize, 35);
  });

  test('two pages with the same doors and nothing else do not animate',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final pageOneSnapshot = _pageSnapshot(pageOne, elements: const []);
    final pageTwoSnapshot = _pageSnapshot(pageTwo, elements: const []);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [pageOne, pageTwo], activePage: pageOneSnapshot),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: pageTwoSnapshot,
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );
    await _drawFrame();

    final transition = container.read(transitionProvider);
    expect(transition.active, isFalse);
    expect(transition.phase, PageTransitionPhase.idle);
  });

  test('a switch still reading its page gives way to a newer one', () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    final three = _page('page-3', 2);
    final loadedOne = _pageSnapshot(one, text: 'one');
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [one, two, three], activePage: loadedOne),
      pageCatalog: {
        one.publicId: loadedOne,
        two.publicId: _pageSnapshot(two, text: 'two'),
        three.publicId: _pageSnapshot(three, text: 'three'),
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    final hold = Completer<void>();
    remote.onFetchPage = (pageId) async {
      if (pageId == two.publicId) await hold.future;
    };

    final first = session.setActivePageAnimated(
      two.publicId,
      direction: PageTransitionDirection.forward,
    );
    await _settle();
    await session.setActivePageAnimated(
      three.publicId,
      direction: PageTransitionDirection.forward,
    );
    hold.complete();
    await first;
    await _settle();

    final state = container.read(strategyPageSessionProvider);
    expect(state.activePageId, three.publicId);
    expect(remote.selectedPageIds, [three.publicId]);
    expect(
      container.read(activePageLiveSyncProvider).hydratedPageId,
      three.publicId,
    );
  });

  test('a direct switch overtaking an animated one ends its transition',
      () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    final three = _page('page-3', 2);
    final loadedOne = _pageSnapshot(one, text: 'one');
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [one, two, three], activePage: loadedOne),
      pageCatalog: {
        one.publicId: loadedOne,
        two.publicId: _pageSnapshot(two, text: 'two'),
        three.publicId: _pageSnapshot(three, text: 'three'),
      },
    );
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    final hold = Completer<void>();
    remote.onFetchPage = (pageId) async {
      if (pageId == two.publicId) await hold.future;
    };

    final animated = session.setActivePageAnimated(
      two.publicId,
      direction: PageTransitionDirection.forward,
    );
    await _settle();
    await session.setActivePage(three.publicId);
    hold.complete();
    await animated;
    await _settle();

    final transition = container.read(transitionProvider);
    expect(transition.hideView, isFalse);
    expect(transition.phase, PageTransitionPhase.idle);
    final state = container.read(strategyPageSessionProvider);
    expect(state.activePageId, three.publicId);
    expect(state.transitionState, PageTransitionState.idle);
  });

  for (final readWorks in [true, false]) {
    test(
        'closing and reopening while a switch reads its page leaves no '
        'transition behind (read works: $readWorks)', () async {
      final one = _page('page-1', 0);
      final two = _page('page-2', 1);
      final loadedOne = _pageSnapshot(one, text: 'one');
      final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(pages: [one, two], activePage: loadedOne),
        pageCatalog: {
          one.publicId: loadedOne,
          two.publicId: _pageSnapshot(two, text: 'two'),
        },
      );
      final container = await _cloudContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      final session = container.read(strategyPageSessionProvider.notifier);
      Future<void> open() => session.initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      await open();
      final hold = Completer<void>();
      remote.onFetchPage = (_) => hold.future;
      if (!readWorks) remote.failingPageId = two.publicId;

      final switching = session.setActivePageAnimated(
        two.publicId,
        direction: PageTransitionDirection.forward,
      );
      await _settle();
      expect(container.read(transitionProvider).hideView, isTrue);
      session.reset();
      await open();
      hold.complete();
      await switching;
      await _settle();

      final transition = container.read(transitionProvider);
      expect(transition.hideView, isFalse);
      expect(transition.phase, PageTransitionPhase.idle);
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        one.publicId,
      );
    });
  }

  for (final (what, edit) in <(String, void Function(ProviderContainer))>[
    (
      'a page edit',
      (container) => container.read(strategyProvider.notifier).setUnsaved(),
    ),
    (
      'a map change',
      (container) =>
          container.read(mapProvider.notifier).updateMap(MapValue.bind),
    ),
  ]) {
    test('$what just before the container goes leaves nothing running',
        () async {
      final page = _page('page-1', 0);
      final container = await _cloudContainer(
        remote: _FakeRemoteEditorNotifier(_editorSnapshot(
          pages: [page],
          activePage: _pageSnapshot(page, text: 'one'),
        )),
        queue: _FakeStrategyOpQueueNotifier(),
        overrides: [
          currentStrategyCapabilitiesProvider
              .overrideWithValue(StrategyCapabilities.fullAccess()),
        ],
      );
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      await _settle();

      edit(container);
      expect(
        container.read(strategySaveStateProvider).hasPendingCloudSync,
        isTrue,
      );
      container.dispose();
      await _settle();
    });
  }

  test('a viewer whose read fails holds nothing on the canvas', () async {
    final page = _page('page-1', 0);
    final viewerSnapshot = _editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote'),
      role: 'viewer',
    );
    final remote = _FakeRemoteEditorNotifier(viewerSnapshot);
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    expect(await session.flushCurrentPage(), isA<NothingToHandOver>());

    remote.failRead();
    expect(await session.flushCurrentPage(), isA<NothingToHandOver>());

    remote.setSnapshot(viewerSnapshot);
    expect(await session.flushCurrentPage(), isA<NothingToHandOver>());
  });

}

