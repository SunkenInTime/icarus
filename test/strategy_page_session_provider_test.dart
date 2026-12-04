import 'dart:async';
import 'package:icarus/strategy/canvas_shows.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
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

  /// Page answers received before the connection last came back.
  final Set<RemotePageSnapshot> _staleAnswers = Set.identity();

  /// Marks every page answer held now as received before the connection
  /// last came back: the connection dropped and returned, and no page has
  /// been read since.
  void markAnswersStale() {
    _staleAnswers.addAll(pageCatalog.values);
    if (state.valueOrNull?.activePage case final page?) {
      _staleAnswers.add(page);
    }
  }

  /// Every page this holds was read live, on the connection up now, unless
  /// [markAnswersStale] said otherwise.
  @override
  bool answeredOnCurrentConnection(RemotePageSnapshot? page) =>
      page != null && !page.fromCopy && !_staleAnswers.contains(page);
}

class _FakeStrategyOpQueueNotifier extends StrategyOpQueueNotifier {
  _FakeStrategyOpQueueNotifier();

  bool failDiscard = false;

  /// While set, page writes wait on it before publishing, like the real
  /// queue's durable write.
  Completer<void>? writeGate;
  int pageSyncCount = 0;

  final List<StrategyOp> everyOpAsked = [];

  @override
  StrategyOpQueueState build() => const StrategyOpQueueState(
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        clientId: 'test-client',
        durableLoaded: true,
      );

  @override
  void setActiveStrategy(
    String? strategyPublicId, {
    required String? accountId,
  }) {}

  @override
  Future<OutboxWrite> syncDesiredGenericOp({
    required String strategyPublicId,
    required EntitySyncKey entityKey,
    required StrategyOp? desiredOp,
    bool flushImmediately = false,
  }) async {
    if (desiredOp != null) everyOpAsked.add(desiredOp);
    final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.queuedByEntityKey,
    );
    final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.successorByEntityKey,
    );
    if (desiredOp != null &&
        state.attentionByEntityKey.containsKey(entityKey)) {
      _keepBehindRefusal(successors, entityKey, desiredOp);
      state = state.copyWith(successorByEntityKey: successors);
      return OutboxWrite.written;
    }
    if (desiredOp == null) {
      // Like the real queue: nothing changed, nothing published.
      if (!queued.containsKey(entityKey)) return OutboxWrite.written;
      queued.remove(entityKey);
    } else {
      queued[entityKey] = QueuedEntityIntent(
        entityKey: entityKey,
        pending: PendingOp(op: desiredOp, clientId: 'test-client'),
      );
    }
    state = state.copyWith(queuedByEntityKey: queued);
    return OutboxWrite.written;
  }

  @override
  Future<OutboxWrite> syncDesiredOpsForPage({
    required String strategyPublicId,
    required String pageId,
    required Map<EntitySyncKey, StrategyOp> desiredOpsByEntityKey,
    bool clearMissing = true,
    bool flushImmediately = false,
    int? madeLive,
  }) async {
    pageSyncCount++;
    everyOpAsked.addAll(desiredOpsByEntityKey.values);
    final gate = writeGate;
    if (gate != null) await gate.future;
    final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.queuedByEntityKey,
    );
    final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.successorByEntityKey,
    );
    if (clearMissing) {
      queued.removeWhere((key, _) =>
          key.pageId == pageId && !desiredOpsByEntityKey.containsKey(key));
    }
    for (final entry in desiredOpsByEntityKey.entries) {
      if (state.attentionByEntityKey.containsKey(entry.key)) {
        _keepBehindRefusal(successors, entry.key, entry.value);
        continue;
      }
      queued[entry.key] = QueuedEntityIntent(
        entityKey: entry.key,
        pending: PendingOp(op: entry.value, clientId: 'test-client'),
      );
    }
    state = state.copyWith(
      queuedByEntityKey: queued,
      successorByEntityKey: successors,
    );
    return OutboxWrite.written;
  }

  /// Like the real queue, keeps [desired] behind [key]'s refused op: work
  /// the same as the refused op needs nothing behind it, and work the same
  /// as the one already behind it leaves that one, op id and all.
  void _keepBehindRefusal(
    Map<EntitySyncKey, QueuedEntityIntent> successors,
    EntitySyncKey key,
    StrategyOp desired,
  ) {
    bool same(StrategyOp left, StrategyOp right) =>
        left.kind == right.kind &&
        left.entityType == right.entityType &&
        left.entityPublicId == right.entityPublicId &&
        left.pagePublicId == right.pagePublicId &&
        cloudJsonEquivalent(left.payload, right.payload) &&
        left.sortIndex == right.sortIndex &&
        left.expectedRevision == right.expectedRevision;
    if (same(state.attentionByEntityKey[key]!.pending.op, desired)) {
      successors.remove(key);
      return;
    }
    final behind = successors[key]?.pending.op;
    if (behind != null && same(behind, desired)) return;
    successors[key] = QueuedEntityIntent(
      entityKey: key,
      pending: PendingOp(op: desired, clientId: 'test-client'),
    );
  }

  /// Like the real queue, keeps each page change apart, in the order made.
  @override
  Future<bool> enqueuePageChange(
    StrategyOp op, {
    bool flushImmediately = false,
    SeenPage? seenPage,
  }) async {
    everyOpAsked.add(op);
    final gate = writeGate;
    if (gate != null) await gate.future;
    final key = EntitySyncKey.pageChange(op.opId);
    state = state.copyWith(queuedByEntityKey: {
      ...state.queuedByEntityKey,
      key: QueuedEntityIntent(
        entityKey: key,
        pending: PendingOp(op: op, clientId: 'test-client'),
      ),
    });
    return true;
  }

  /// The page changes this fake holds, wherever a test put them.
  @override
  List<StrategyOp> pageChangesToDraw(RemoteEditorSnapshot snapshot) => [
        for (final pending in state.pending)
          if (isPageChangeOp(pending.op)) pending.op,
      ];

  @override
  bool isDeletedHere(String pageId) => state.pending.any((pending) =>
      pending.op is PageDeleteOp && pending.op.pagePublicId == pageId);

  @override
  int drawnStrategyRevision(RemoteEditorSnapshot snapshot) =>
      snapshot.header.revision;

  /// While set, work that only the queue would keep cannot be stored.
  bool offCanvasStoreFails = false;

  @override
  Future<bool> enqueueOffCanvas(
    StrategyOp op, {
    required String strategyPublicId,
    bool flushImmediately = false,
  }) async {
    if (offCanvasStoreFails) return false;
    final key = EntitySyncKey.forStrategyOp(op)!;
    await syncDesiredOpsForPage(
      strategyPublicId: strategyPublicId,
      pageId: key.pageId!,
      desiredOpsByEntityKey: {key: op},
      clearMissing: false,
    );
    return true;
  }

  /// Lands every queued op, as the server accepting them all, each with
  /// [ack] if given.
  void ackQueued({OpAck Function(String opId)? ack}) {
    final landed = state.queuedByEntityKey.values.toList();
    final acks = [
      for (final intent in landed)
        AckedEntityIntent(
          entityKey: intent.entityKey,
          op: intent.pending.op,
          ack: ack?.call(intent.pending.op.opId) ??
              AppliedOpAck(opId: intent.pending.op.opId, revision: 1),
        ),
    ];
    state = state.copyWith(
      queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
      lastAcks: [for (final acked in acks) acked.ack],
      lastAckBatch: acks,
    );
  }

  /// Takes the server's [acks] for the ops [sent], as the real queue does,
  /// in one update: an op the server took leaves the queue, a refused one
  /// waits in attention, and one it never answered (its send failed) stays
  /// queued.
  void answer(Map<EntitySyncKey, StrategyOp> sent, List<OpAck> acks) {
    final ackByOpId = {for (final ack in acks) ack.opId: ack};
    final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.queuedByEntityKey,
    );
    final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.attentionByEntityKey,
    );
    final answered = <AckedEntityIntent>[];
    for (final MapEntry(:key, value: op) in sent.entries) {
      final ack = ackByOpId[op.opId];
      if (ack == null) continue;
      if (queued[key]?.pending.op.opId == op.opId) queued.remove(key);
      if (!ack.isAck) {
        attention[key] = QueuedEntityIntent(
          entityKey: key,
          pending: PendingOp(op: op, clientId: 'test-client'),
        );
      }
      answered.add(AckedEntityIntent(entityKey: key, op: op, ack: ack));
    }
    state = state.copyWith(
      queuedByEntityKey: queued,
      attentionByEntityKey: attention,
      lastError: attention.isEmpty ? null : 'Some saved work needs attention.',
      clearError: attention.isEmpty,
      lastAcks: [for (final acked in answered) acked.ack],
      lastAckBatch: answered,
    );
  }

  @override
  Future<Set<EntitySyncKey>> discardRejected(
    Set<EntitySyncKey> entityKeys, {
    Map<EntitySyncKey, (String, String?)>? onlyIf,
  }) async {
    if (failDiscard) return {};
    final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.attentionByEntityKey,
    );
    final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.successorByEntityKey,
    );
    final discarded = {
      for (final key in attention.keys.toSet().intersection(entityKeys))
        if (onlyIf == null ||
            onlyIf[key] ==
                (
                  attention[key]!.pending.op.opId,
                  successors[key]?.pending.op.opId,
                ))
          key,
    };
    for (final key in discarded) {
      attention.remove(key);
      successors.remove(key);
    }
    state = state.copyWith(
      attentionByEntityKey: attention,
      successorByEntityKey: successors,
      clearError: attention.isEmpty,
    );
    return discarded;
  }

  @override
  Future<bool> discardDeletedPage(String pageId) async {
    Map<EntitySyncKey, QueuedEntityIntent> withoutPage(
            Map<EntitySyncKey, QueuedEntityIntent> intents) =>
        {
          for (final entry in intents.entries)
            if (entry.key.pageId != pageId) entry.key: entry.value,
        };
    state = state.copyWith(
      queuedByEntityKey: withoutPage(state.queuedByEntityKey),
      pausedByEntityKey: withoutPage(state.pausedByEntityKey),
      attentionByEntityKey: withoutPage(state.attentionByEntityKey),
      successorByEntityKey: withoutPage(state.successorByEntityKey),
    );
    return !state.inFlightByEntityKey.keys.any((key) => key.pageId == pageId);
  }

  void reject(StrategyOp op) {
    final key = EntitySyncKey.forStrategyOp(op)!;
    final pending = PendingOp(op: op, clientId: 'test-client');
    final ack = RejectedOpAck(
      opId: op.opId,
      rejectionReason: OpRejectionReason.revisionMismatch,
      current: const ElementCurrentSnapshot(revision: 2, value: {}),
    );
    state = state.copyWith(
      queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
      attentionByEntityKey: {
        key: QueuedEntityIntent(entityKey: key, pending: pending),
      },
      isFlushing: false,
      lastError: 'Some saved work needs attention.',
      lastAcks: [ack],
      lastAckBatch: [
        AckedEntityIntent(entityKey: key, op: op, ack: ack),
      ],
    );
  }

  /// Parks [op] after too many failed sends, as paused work.
  void pause(StrategyOp op) {
    final key = EntitySyncKey.forStrategyOp(op)!;
    state = state.copyWith(
      pausedByEntityKey: {
        ...state.pausedByEntityKey,
        key: QueuedEntityIntent(
          entityKey: key,
          pending: PendingOp(op: op, clientId: 'test-client'),
        ),
      },
      lastError: 'Some saved work is paused.',
    );
  }

  /// Pages [retryRestoredPage] was asked for, with whether any of the
  /// page's work was still in flight then, and whether any was refused.
  final List<({String pageId, bool inFlight, bool refused})>
      restoredPageRetries = [];

  @override
  Future<void> retryRestoredPage(String pageId) async {
    bool onPage(EntitySyncKey key) => key.pageId == pageId;
    restoredPageRetries.add((
      pageId: pageId,
      inFlight: state.inFlightByEntityKey.keys.any(onPage),
      refused: state.attentionByEntityKey.keys.any(onPage),
    ));
  }

  final List<Set<String>> livePageRetries = [];

  @override
  Future<void> retryRestoredPages(Set<String> livePageIds) async =>
      livePageRetries.add(livePageIds);

  void holdInFlight(EntitySyncKey key, StrategyOp op) {
    state = state.copyWith(
      inFlightByEntityKey: {
        key: InFlightEntityIntent(
          entityKey: key,
          pending: PendingOp(op: op, clientId: 'test-client'),
          sentAt: DateTime.utc(2026),
        ),
      },
    );
  }

  void clearInFlight() {
    state = state.copyWith(
      inFlightByEntityKey: const <EntitySyncKey, InFlightEntityIntent>{},
    );
  }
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
  runZonedGuarded(
    () => WidgetsBinding.instance
      ..handleBeginFrame(null)
      ..handleDrawFrame(),
    (_, __) {},
  );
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

