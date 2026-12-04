import 'dart:async';
import 'package:icarus/strategy/canvas_shows.dart';
import 'dart:math';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/collab/field_merge.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/pending_media_bytes_store.dart';
import 'package:icarus/const/bounding_box.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/const/image_scale_policy.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/migrations/paranoia_range_migration.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/weapons.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_collab_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_conflict_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/collab/unshown_cloud_content_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/transition_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/copied_page_check.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/strategy/store_page_commit.dart'
    show PageRestoreAccessLostFace, PageRestoreViewOnlyFace, StoreCommitFace;
import 'package:icarus/const/page_copy_id.dart';
import 'package:toastification/toastification.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'package:icarus/strategy/cloud_page_rows.dart' show localEnvelopeOf;
import 'older_rows_support.dart';
import 'package:uuid/uuid.dart';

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

/// Plays the server's page restore: [onRestore] runs for each call, and
/// may throw as the server would.
class _RestoringRepository implements ConvexStrategyRepository {
  _RestoringRepository(this.onRestore);

  FutureOr<void> Function(String pagePublicId) onRestore;
  final List<String> restoredPageIds = [];

  @override
  Future<void> restorePage({
    required String strategyPublicId,
    required String pagePublicId,
  }) async {
    restoredPageIds.add(pagePublicId);
    await onRestore(pagePublicId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CloudReadyAuthProvider extends AuthProvider {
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

final _online = StateProvider<bool>((ref) => true);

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

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('The condition never held.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Plays the server for the real queue: [server] answers every batch, and
/// [afterBatch] runs once it has, before the answers reach the queue (as
/// the live read showing the batch can arrive before its answers).
class _ServerRepository implements ConvexStrategyRepository {
  _ServerRepository(this.server, {required this.afterBatch});

  final _FakeServer server;
  final void Function() afterBatch;
  final List<List<StrategyOp>> batches = [];

  /// While set, a batch waits for it before it reaches the server.
  Completer<void>? hold;

  /// While set, a batch's answers wait for it once the server has taken
  /// the batch and the live read can show it: the read arrives first.
  Completer<void>? holdAnswer;

  /// While set, the next batch reaches the server, then this runs and the
  /// answer is lost on its way back: the send fails as if offline.
  void Function()? loseNextAnswer;

  /// While set, an op it answers for never reaches [server]; that answer
  /// is returned instead, as a validation the server fails.
  OpAck? Function(StrategyOp op)? refuse;

  /// Reads a page as the server holds it, for a copy to another page.
  RemotePageSnapshot Function(String pageId)? readPage;

  @override
  Future<RemotePageSnapshot> fetchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) async =>
      readPage!(pagePublicId);

  @override
  Future<List<OpAck>> applyBatch({
    required String strategyPublicId,
    required String clientId,
    required List<StrategyOp> ops,
    String? accountSubject,
  }) async {
    batches.add(ops);
    await hold?.future;
    server.beginBatch();
    final acks = [
      for (final op in ops) refuse?.call(op) ?? server.apply(op),
    ];
    if (loseNextAnswer case final lose?) {
      loseNextAnswer = null;
      lose();
      throw const SocketException('The answer was lost.');
    }
    afterBatch();
    await holdAnswer?.future;
    return acks;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

Map<String, dynamic> _agentJson(String id, Offset position) => {
      'id': 'agent-$id',
      'isDeleted': false,
      'position': {'dx': position.dx, 'dy': position.dy},
      'type': 'sova',
      'isAlly': true,
      'state': 'none',
      'kind': 'plain',
      'lineUpID': id,
    };

Map<String, dynamic> _abilityJson(
  String id, [
  Offset position = const Offset(30, 40),
]) =>
    {
      'id': 'ability-$id',
      'isDeleted': false,
      'data': {'type': 'sova', 'index': 2.0},
      'position': {'dx': position.dx, 'dy': position.dy},
      'isAlly': true,
      'rotation': 0,
      'length': 0,
      'lineUpID': id,
      'visualState': {
        'showRangeOutline': true,
        'showRangeFill': true,
        'showInnerOutline': true,
        'showInnerFill': true,
      },
      'armLengthsMeters': [10, 10, 10, 10],
    };

Map<String, dynamic> _originJson(
  String id, [
  Offset position = const Offset(10, 20),
]) =>
    {'id': id, 'agent': _agentJson(id, position)};

Map<String, dynamic> _landingJson(
  String id, [
  Offset position = const Offset(30, 40),
]) =>
    {'id': id, 'ability': _abilityJson(id, position)};

Map<String, dynamic> _linkJson(
  String id, {
  required String originId,
  required String landingId,
  String name = '',
  String notes = 'remote lineup',
}) =>
    {
      'id': id,
      'originId': originId,
      'landingId': landingId,
      'name': name,
      'youtubeLink': '',
      'notes': notes,
      'images': <Object?>[],
    };

RemoteLineup _groupRow(
  String pageId,
  String id, {
  required List<Map<String, dynamic>> origins,
  required List<Map<String, dynamic>> landings,
  required List<Map<String, dynamic>> links,
  int revision = 1,
  int sortIndex = 0,
  bool deleted = false,
}) {
  return RemoteLineup(
    publicId: id,
    strategyPublicId: 'cloud-strategy',
    pagePublicId: pageId,
    payload: cloudLineupsPayload({
      'id': id,
      'origins': origins,
      'landings': landings,
      'links': links,
    }),
    sortIndex: sortIndex,
    revision: revision,
    deleted: deleted,
  );
}

/// A lineup on spots of its own, alone in its group: the link `link-[id]`
/// from the origin [id] to the landing `landing-[id]`, in the group named
/// after it.
RemoteLineup _lineup(
  String pageId,
  String id, {
  Offset agentPosition = const Offset(10, 20),
  String linkName = '',
  int revision = 1,
  int sortIndex = 0,
}) {
  return _groupRow(
    pageId,
    'link-$id',
    origins: [_originJson(id, agentPosition)],
    landings: [_landingJson('landing-$id')],
    links: [
      _linkJson('link-$id',
          originId: id, landingId: 'landing-$id', name: linkName),
    ],
    revision: revision,
    sortIndex: sortIndex,
  );
}

/// The key of the group row [_lineup] builds for [id].
EntitySyncKey _lineupKey(String pageId, String id) =>
    EntitySyncKey.lineup(pageId, 'link-$id');

List<Map> _entries(Map data, String field) =>
    [for (final entry in data[field] as List) entry as Map];

Map _entry(Map data, String field, String id) =>
    _entries(data, field).singleWhere((entry) => entry['id'] == id);

void Function(Map<String, dynamic> data) _eachLink(
  void Function(Map link) edit,
) =>
    (data) => _entries(data, 'links').forEach(edit);

void Function(Map<String, dynamic> data) _eachAgent(
  void Function(Map agent) edit,
) =>
    (data) => [
          for (final origin in _entries(data, 'origins'))
            origin['agent'] as Map,
        ].forEach(edit);

void Function(Map<String, dynamic> data) _eachAbility(
  void Function(Map ability) edit,
) =>
    (data) => [
          for (final landing in _entries(data, 'landings'))
            landing['ability'] as Map,
        ].forEach(edit);

Map _linkIn(CloudPayload? payload, String id) =>
    _entry(cloudPayloadData(payload!), 'links', id);

Map _onlyLinkIn(CloudPayload? payload) =>
    _entries(cloudPayloadData(payload!), 'links').single;

/// [row] as a teammate left it: its group data changed by [edit], one
/// revision on.
RemoteLineup _editedGroup(
  RemoteLineup row,
  void Function(Map<String, dynamic> data) edit, {
  bool deleted = false,
}) {
  final payload = jsonDecode(jsonEncode(row.payload)) as CloudPayload;
  edit(payload['data'] as Map<String, dynamic>);
  return RemoteLineup(
    publicId: row.publicId,
    strategyPublicId: row.strategyPublicId,
    pagePublicId: row.pagePublicId,
    payload: payload,
    sortIndex: row.sortIndex,
    revision: row.revision + 1,
    deleted: deleted,
  );
}

/// [row] as a teammate left it: its one lineup changed by [edit], one
/// revision on.
RemoteLineup _editedLineup(RemoteLineup row, void Function(Map link) edit) =>
    _editedGroup(row, (data) => edit(_entries(data, 'links').single));

/// What each of [rows] holds, by group id: its origin, landing and lineup
/// ids, in order.
Map<String, Map<String, List<Object?>>> _groupsOf(
        Iterable<RemoteLineup> rows) =>
    {
      for (final row in rows)
        row.publicId: {
          for (final field in ['origins', 'landings', 'links'])
            field: [
              for (final entry
                  in _entries(cloudPayloadData(row.payload), field))
                entry['id'],
            ],
        },
    };

/// Plays the server's element and lineup rows of one page as convex/ops.ts
/// keeps them (applyElementOp, applyLineupOp).
///
/// Every row has its own revision, which each change it takes moves on by
/// one. A delete leaves a tombstone: still listed, deleted, one revision on.
/// A write expecting another revision than the row's is refused with the
/// row as it is. A patch or reorder of a tombstone is refused as `deleted`;
/// an add expecting the tombstone's revision brings the row back. A write
/// that would change nothing is a noop, whatever revision it expected. An op
/// sent again (its answer lost) is answered as a noop at the revision it
/// landed at, or refused again. While [recordsRevisions] is off, an op taken
/// is recorded with no revision (as events written before the server kept
/// one), and sent again it is answered as a noop with none.
class _FakeServer {
  _FakeServer(
    this.pageId, {
    Iterable<RemoteLineup> lineups = const [],
    Iterable<RemoteElement> elements = const [],
  }) {
    for (final row in lineups) {
      _lineups[row.publicId] = _Row.lineup(row);
    }
    for (final row in elements) {
      _elements[row.publicId] = _Row.element(row);
    }
  }

  final String pageId;
  final Map<String, _Row> _lineups = {};
  final Map<String, _Row> _elements = {};

  final Map<String, OpAck> _answers = {};

  /// The strategy's map, theme and revision as this server holds them. A
  /// strategy patch, and a page added, deleted or reordered, is checked
  /// against the revision and moves it on, as the real server does (see
  /// applyStrategyOp and applyPageOp in convex/ops.ts): strategy patches
  /// have no field merge.
  String strategyMap = 'ascent';
  String? strategyThemeProfileId;
  CloudPayload? strategyThemePalette;
  int strategyRevision = 1;

  final List<StrategyPatchOp> strategyPatches = [];

  final List<RemotePage> addedPages = [];

  /// Pages a teammate deleted: the server no longer lists them.
  final Set<String> deletedPageIds = {};

  /// The revision the batch being applied was made from, once one of its
  /// ops landed from it: later ops made from it too land after it, as the
  /// real server chains them (see applyBatch in convex/ops.ts).
  int? _batchBase;

  void beginBatch() => _batchBase = null;

  /// The answer to [op], which takes the strategy's revision, given what it
  /// [changes]: refused if made from another revision, else [land] runs and
  /// the strategy moves on.
  OpAck _checkStrategyRevision(
    StrategyOp op, {
    required bool changes,
    required void Function() land,
  }) {
    switch (_answers[op.opId]) {
      case final RejectedOpAck refused:
        return refused;
      case final OpAck accepted?:
        return NoopOpAck(
          opId: op.opId,
          currentRevision: accepted.appliedRevision,
        );
      case null:
        break;
    }
    final expected = op.expectedRevision == _batchBase
        ? strategyRevision
        : op.expectedRevision;
    final OpAck answer;
    if (!changes) {
      answer = NoopOpAck(opId: op.opId, currentRevision: strategyRevision);
    } else if (expected != strategyRevision) {
      answer = RejectedOpAck(
        opId: op.opId,
        rejectionReason: OpRejectionReason.revisionMismatch,
        current: StrategyCurrentSnapshot(
          revision: strategyRevision,
          value: {
            'mapData': strategyMap,
            if (strategyThemeProfileId != null)
              'themeProfileId': strategyThemeProfileId,
            if (strategyThemePalette != null)
              'themeOverridePalette': strategyThemePalette,
          },
        ),
      );
    } else {
      if (op.expectedRevision == strategyRevision) {
        _batchBase ??= op.expectedRevision;
      }
      land();
      strategyRevision += 1;
      answer = AppliedOpAck(opId: op.opId, revision: strategyRevision);
    }
    _answers[op.opId] = answer;
    return answer;
  }

  void teammateSetsMap(String mapData) {
    strategyMap = mapData;
    strategyRevision += 1;
  }

  OpAck _applyStrategyPatch(StrategyPatchOp op) {
    strategyPatches.add(op);
    final payload = op.payload;
    final map = payload['mapData'] as String? ?? strategyMap;
    final profileId = payload['clearThemeProfileId'] == true
        ? null
        : payload['themeProfileId'] as String? ?? strategyThemeProfileId;
    final palette = payload['clearThemeOverridePalette'] == true
        ? null
        : (payload['themeOverridePalette'] as Map?)?.cast<String, dynamic>() ??
            strategyThemePalette;
    return _checkStrategyRevision(
      op,
      changes: map != strategyMap ||
          profileId != strategyThemeProfileId ||
          !_sameJson(palette, strategyThemePalette),
      land: () {
        strategyMap = map;
        strategyThemeProfileId = profileId;
        strategyThemePalette = palette;
      },
    );
  }

  /// Whether a patch that names its fields (FieldMerge) is merged onto the
  /// row as it is now, and a delete with lastWriterWins goes through, as the
  /// real server does (see convex/lib/fieldMerge.ts). Off, every op is
  /// revision-checked whole, as before field merging, which is how most
  /// conflict tests make their conflicts.
  bool mergesByField = false;

  /// Whether an op taken is recorded with the revision it landed at.
  bool recordsRevisions = true;

  /// Ops taken while [recordsRevisions] was off.
  final Set<String> _unrecorded = {};

  /// Every lineup op this server answered, in order.
  final List<StrategyOp> received = [];

  /// Every lineup row, tombstones included, in stored order.
  List<RemoteLineup> get rows => [
        for (final MapEntry(:key, :value) in _sorted(_lineups))
          RemoteLineup(
            publicId: key,
            strategyPublicId: 'cloud-strategy',
            pagePublicId: pageId,
            payload: value.payload,
            sortIndex: value.sortIndex,
            revision: value.revision,
            deleted: value.deleted,
          ),
      ];

  /// The lineup rows lineups are drawn from.
  List<RemoteLineup> get liveRows => [
        for (final row in rows)
          if (!row.deleted) row,
      ];

  RemoteLineup row(String id) => rows.singleWhere((row) => row.publicId == id);

  /// Every element row, tombstones included, in stored order.
  List<RemoteElement> get elements => [
        for (final MapEntry(:key, :value) in _sorted(_elements))
          RemoteElement(
            publicId: key,
            strategyPublicId: 'cloud-strategy',
            pagePublicId: pageId,
            elementType: value.elementType!,
            payload: value.payload,
            sortIndex: value.sortIndex,
            revision: value.revision,
            deleted: value.deleted,
          ),
      ];

  RemoteElement element(String id) =>
      elements.singleWhere((element) => element.publicId == id);

  /// The server's answer to each of [ops], applied in order. An op on
  /// anything but an element or a lineup is applied as sent.
  List<OpAck> applyBatch(Iterable<StrategyOp> ops) =>
      [for (final op in ops) apply(op)];

  OpAck apply(StrategyOp op) {
    if (op is StrategyPatchOp) return _applyStrategyPatch(op);
    if (op is PageAddOp || op is PageDeleteOp || op is PageReorderOp) {
      return _checkStrategyRevision(op, changes: true, land: () {
        if (op is PageAddOp) {
          addedPages.add(_page(op.pagePublicId, op.sortIndex));
        }
      });
    }
    final (rows, change) = switch (op) {
      LineupAddOp(:final payload, :final sortIndex) => (
          _lineups,
          (kind: StrategyOpKind.add, payload: payload, sortIndex: sortIndex),
        ),
      LineupPatchOp(:final payload, :final sortIndex) => (
          _lineups,
          (kind: StrategyOpKind.patch, payload: payload, sortIndex: sortIndex),
        ),
      LineupReorderOp(:final sortIndex) => (
          _lineups,
          (kind: StrategyOpKind.reorder, payload: null, sortIndex: sortIndex),
        ),
      LineupDeleteOp() => (
          _lineups,
          (kind: StrategyOpKind.delete, payload: null, sortIndex: null),
        ),
      ElementAddOp(:final payload, :final sortIndex) => (
          _elements,
          (kind: StrategyOpKind.add, payload: payload, sortIndex: sortIndex),
        ),
      ElementPatchOp(:final payload, :final sortIndex) => (
          _elements,
          (kind: StrategyOpKind.patch, payload: payload, sortIndex: sortIndex),
        ),
      ElementReorderOp(:final sortIndex) => (
          _elements,
          (kind: StrategyOpKind.reorder, payload: null, sortIndex: sortIndex),
        ),
      ElementDeleteOp() => (
          _elements,
          (kind: StrategyOpKind.delete, payload: null, sortIndex: null),
        ),
      _ => (null, null),
    };
    if (rows == null || change == null) {
      return AppliedOpAck(
        opId: op.opId,
        revision: (op.expectedRevision ?? 0) + 1,
      );
    }
    if (identical(rows, _lineups)) received.add(op);
    final id = op.entityPublicId!;
    final existing = rows[id];
    OpAck refused(OpRejectionReason reason) => RejectedOpAck(
          opId: op.opId,
          rejectionReason: reason,
          current: existing == null
              ? null
              : identical(rows, _lineups)
                  ? LineupCurrentSnapshot(
                      revision: existing.revision,
                      value: existing.payload,
                    )
                  : ElementCurrentSnapshot(
                      revision: existing.revision,
                      value: existing.payload,
                    ),
        );
    OpAck? stale() => op.expectedRevision == null
        ? refused(OpRejectionReason.missingExpectedRevision)
        : op.expectedRevision != existing!.revision
            ? refused(OpRejectionReason.revisionMismatch)
            : null;
    OpAck store(CloudPayload payload, int sortIndex, {bool deleted = false}) {
      final revision = (existing?.revision ?? 0) + 1;
      rows[id] = _Row(
        payload: payload,
        sortIndex: sortIndex,
        revision: revision,
        deleted: deleted,
        elementType: identical(rows, _lineups)
            ? null
            : existing?.elementType ?? payload['kind'] as String,
      );
      return AppliedOpAck(opId: op.opId, revision: revision);
    }

    OpAck noop() =>
        NoopOpAck(opId: op.opId, currentRevision: existing?.revision);

    // An op already answered is answered again as it was: an accepted one
    // as a noop at the revision it landed at, not the row's latest.
    switch (_answers[op.opId]) {
      case RejectedOpAck(:final rejectionReason):
        return refused(rejectionReason);
      case final OpAck accepted?:
        return NoopOpAck(
          opId: op.opId,
          currentRevision:
              _unrecorded.contains(op.opId) ? null : accepted.appliedRevision,
        );
      case null:
        break;
    }

    OpAck answer() {
      switch (change.kind) {
        case StrategyOpKind.add:
          final payload = change.payload!;
          final sortIndex = change.sortIndex!;
          if (existing == null) return store(payload, sortIndex);
          if (existing.deleted) return stale() ?? store(payload, sortIndex);
          return _sameJson(existing.payload, payload)
              ? noop()
              : refused(OpRejectionReason.alreadyExists);
        case StrategyOpKind.delete:
          if (existing == null || existing.deleted) return noop();
          final unchecked = mergesByField &&
              switch (op) {
                ElementDeleteOp(:final lastWriterWins) ||
                LineupDeleteOp(:final lastWriterWins) =>
                  lastWriterWins,
                _ => false,
              };
          return (unchecked ? null : stale()) ??
              store(existing.payload, existing.sortIndex, deleted: true);
        case StrategyOpKind.patch || StrategyOpKind.reorder:
          if (existing == null) return refused(OpRejectionReason.notFound);
          if (existing.deleted) return refused(OpRejectionReason.deleted);
          if (op.merge case final merge? when mergesByField) {
            final merged = _mergedPayload(
              existing.payload,
              change.payload ?? existing.payload,
              merge,
              lineup: identical(rows, _lineups),
            );
            if (merged == null) {
              return refused(OpRejectionReason.fieldConflict);
            }
            final sortIndex = merge.fields.contains(placeMergeField)
                ? change.sortIndex ?? existing.sortIndex
                : existing.sortIndex;
            if (_sameJson(merged, existing.payload) &&
                sortIndex == existing.sortIndex) {
              return noop();
            }
            return store(merged, sortIndex);
          }
          final payload = change.payload ?? existing.payload;
          final sortIndex = change.sortIndex ?? existing.sortIndex;
          if (_sameJson(payload, existing.payload) &&
              sortIndex == existing.sortIndex) {
            return noop();
          }
          return stale() ?? store(payload, sortIndex);
      }
    }

    if (!recordsRevisions) _unrecorded.add(op.opId);
    return _answers[op.opId] = answer();
  }

  /// [merge]'s fields of [desired] written onto [current], as the server
  /// merges them; null when a field it names changed since its base.
  static CloudPayload? _mergedPayload(
    CloudPayload current,
    CloudPayload desired,
    FieldMerge merge, {
    required bool lineup,
  }) {
    final fields =
        merge.fields.where((field) => field != placeMergeField).toList();
    bool same(({bool present, Object? value}) a,
            ({bool present, Object? value}) b) =>
        a.present == b.present && (!a.present || _sameJson(a.value, b.value));
    if (merge.base case final base?) {
      for (final field in fields) {
        final now = mergeFieldValue(current, field, lineup: lineup);
        final wanted = mergeFieldValue(desired, field, lineup: lineup);
        final was = (present: base.containsKey(field), value: base[field]);
        if (!same(now, was) && !same(now, wanted)) return null;
      }
    }
    final merged = jsonDecode(jsonEncode(current)) as CloudPayload;
    final data = merged['data'] as Map<String, dynamic>;
    final desiredData = desired['data'] as Map<String, dynamic>;
    if (!lineup) {
      for (final field in fields) {
        if (desiredData.containsKey(field)) {
          data[field] = desiredData[field];
        } else {
          data.remove(field);
        }
      }
      return merged;
    }
    for (final field in fields) {
      final slash = field.indexOf('/');
      final collection = field.substring(0, slash);
      final id = field.substring(slash + 1);
      final items = data[collection] as List;
      final index = items.indexWhere((item) => (item as Map)['id'] == id);
      final wanted = (desiredData[collection] as List)
          .cast<Map>()
          .where((item) => item['id'] == id)
          .firstOrNull;
      if (wanted == null) {
        if (index >= 0) items.removeAt(index);
      } else if (index >= 0) {
        items[index] = wanted;
      } else {
        items.add(wanted);
      }
    }
    final links = (data['links'] as List).cast<Map>();
    (data['origins'] as List).removeWhere((origin) =>
        !links.any((link) => link['originId'] == (origin as Map)['id']));
    (data['landings'] as List).removeWhere((landing) =>
        !links.any((link) => link['landingId'] == (landing as Map)['id']));
    return merged;
  }

  /// A teammate's change to element row [id] lands: [edit] changes its
  /// data, one revision on.
  void teammateEditElement(
    String id,
    void Function(Map<String, dynamic> data) edit,
  ) {
    final row = _elements[id]!;
    final payload = jsonDecode(jsonEncode(row.payload)) as CloudPayload;
    edit(payload['data'] as Map<String, dynamic>);
    if (_sameJson(payload, row.payload)) return;
    _elements[id] = row.next(payload: payload);
  }

  /// A teammate's change to lineup group row [id] lands: [edit] changes its
  /// data, one revision on.
  void teammateEdit(String id, void Function(Map<String, dynamic> data) edit) {
    final row = _lineups[id]!;
    final payload = jsonDecode(jsonEncode(row.payload)) as CloudPayload;
    edit(payload['data'] as Map<String, dynamic>);
    if (_sameJson(payload, row.payload)) return;
    _lineups[id] = row.next(payload: payload);
  }

  void teammateDelete(String id) =>
      _lineups[id] = _lineups[id]!.next(deleted: true);

  void teammateDeleteElement(String id) =>
      _elements[id] = _elements[id]!.next(deleted: true);

  static Iterable<MapEntry<String, _Row>> _sorted(Map<String, _Row> rows) {
    final made = [...rows.entries.indexed]..sort((a, b) =>
        a.$2.value.sortIndex != b.$2.value.sortIndex
            ? a.$2.value.sortIndex.compareTo(b.$2.value.sortIndex)
            : a.$1.compareTo(b.$1));
    return [for (final (_, row) in made) row];
  }

  static bool _sameJson(Object? left, Object? right) =>
      canonicalCloudJsonEncode(jsonDecode(jsonEncode(left))) ==
      canonicalCloudJsonEncode(jsonDecode(jsonEncode(right)));
}

class _Row {
  _Row({
    required CloudPayload payload,
    required this.sortIndex,
    required this.revision,
    required this.deleted,
    this.elementType,
  }) : payload = jsonDecode(jsonEncode(payload)) as CloudPayload;

  _Row.lineup(RemoteLineup row)
      : this(
          payload: row.payload,
          sortIndex: row.sortIndex,
          revision: row.revision,
          deleted: row.deleted,
        );

  _Row.element(RemoteElement row)
      : this(
          payload: row.payload,
          sortIndex: row.sortIndex,
          revision: row.revision,
          deleted: row.deleted,
          elementType: row.elementType,
        );

  final CloudPayload payload;
  final int sortIndex;
  final int revision;
  final bool deleted;
  final String? elementType;

  _Row next({CloudPayload? payload, bool? deleted}) => _Row(
        payload: payload ?? this.payload,
        sortIndex: sortIndex,
        revision: revision + 1,
        deleted: deleted ?? this.deleted,
        elementType: elementType,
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

RemotePageSnapshot _fromCopy(RemotePageSnapshot page) => RemotePageSnapshot(
      page: page.page,
      content: page.content,
      elements: page.elements,
      lineups: page.lineups,
      assetsById: page.assetsById,
      fromCopy: true,
    );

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

Future<ProviderContainer> _syncContainer({
  required _FakeRemoteEditorNotifier remote,
  required _FakeStrategyOpQueueNotifier queue,
}) async {
  final container = ProviderContainer(overrides: [
    remoteEditorSnapshotProvider.overrideWith(() => remote),
    strategyOpQueueProvider.overrideWith(() => queue),
  ]);
  addTearDown(container.dispose);
  await container.read(remoteEditorSnapshotProvider.future);
  return container;
}

Future<Box<StrategyData>> _openStrategyBox() async {
  final temp = await Directory.systemTemp.createTemp('icarus-page-session-');
  Hive.init(temp.path);
  if (!Hive.isAdapterRegistered(9)) registerIcarusAdapters(Hive);
  final box = await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
  addTearDown(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });
  return box;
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

  test('cloud strategy metadata patch carries the remote shell revision',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page),
      shellRevision: 17,
      mapData: Maps.mapNames[MapValue.haven],
      themeProfileId: 'remote-theme',
    ));
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );

    container.read(mapProvider.notifier).updateMap(MapValue.bind);
    await container
        .read(strategyProvider.notifier)
        .notifyCloudStrategyMutation();

    final op = container.read(strategyOpQueueProvider).pending.single.op;
    expect(op.entityType, StrategyOpEntityType.strategy);
    expect(op.expectedRevision, 17);
    expect(op.toConvexJson()['expectedStrategyRevision'], 17);
    expect(
      op.payload,
      containsPair('mapData', Maps.mapNames[MapValue.bind]),
    );
    // Only what the user changed goes: the theme is the server's to keep.
    expect((op.payload! as Map).keys, ['mapData']);
  });

  QueuedEntityIntent refusedOnPage2() => const QueuedEntityIntent(
        entityKey: EntitySyncKey.element('page-2', 'text-2'),
        pending: PendingOp(
          op: ElementDeleteOp(
            opId: 'refused-op',
            pagePublicId: 'page-2',
            elementPublicId: 'text-2',
            expectedElementRevision: 1,
          ),
          clientId: 'test-client',
        ),
      );

  test('opening a strategy re-sends edits for pages that came back meanwhile',
      () async {
    final first = _page('page-1', 0);
    final second = _page('page-2', 1);
    // Restored while the strategy was closed: already live on first load.
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [first, second],
      activePage: _pageSnapshot(first),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    queue.state = queue.state.copyWith(attentionByEntityKey: {
      const EntitySyncKey.element('page-2', 'text-2'): refusedOnPage2(),
    });

    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    await _settle();
    expect(queue.livePageRetries.last, contains('page-2'));
  });

  test('a strategy drawn from the copy opens on the page the copy could show',
      () async {
    final first = _page('page-1', 0);
    final second = _page('page-2', 1);
    // Offline, page-1 isn't kept on this computer; page-2 is.
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [first, second],
      activePage: _fromCopy(_pageSnapshot(second, text: 'kept')),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);

    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
          preferredPageId: 'page-1',
        );

    expect(container.read(strategyPageSessionProvider).activePageId, 'page-2');
    expect(remote.selectedPageIds, isNot(contains('page-1')));
    expect(
      container.read(textProvider).map((text) => text.text),
      ['kept'],
    );
  });

  group('items on a cloud page this build cannot draw', () {
    RemoteElement row(String id, String elementType, Map<String, dynamic> data,
            {int sortIndex = 1}) =>
        RemoteElement(
          publicId: id,
          strategyPublicId: 'cloud-strategy',
          pagePublicId: 'page-1',
          elementType: elementType,
          payload: cloudElementPayload(kind: elementType, data: {
            ...data,
            'elementType': elementType,
          }),
          sortIndex: sortIndex,
          revision: 3,
          deleted: false,
        );

    final unreadable = row('broken', 'text', {'id': 'broken', 'size': 'wide'});
    final unknownKind = row('hologram', 'hologram', {
      'id': 'hologram',
      'position': {'dx': 5.0, 'dy': 5.0},
    });

    Future<(ProviderContainer, _FakeStrategyOpQueueNotifier)> open(
      RemoteElement undrawable, {
      CloudPayload? settings,
    }) async {
      final page = _page('page-1', 0);
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(
        remote: _FakeRemoteEditorNotifier(_editorSnapshot(
          pages: [page],
          activePage: _pageSnapshot(
            page,
            settings: settings ?? StrategySettings().toJson(),
            elements: [
              _textElement('page-1', 'kept', 'kept'),
              undrawable,
            ],
          ),
        )),
        queue: queue,
      );
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      await _settle();
      expect(
        [for (final text in container.read(textProvider)) text.id],
        ['kept'],
      );
      return (container, queue);
    }

    Future<Map<EntitySyncKey, QueuedEntityIntent>> editTheOtherItem(
      ProviderContainer container,
    ) async {
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'kept');
      await container
          .read(strategyPageSessionProvider.notifier)
          .handOverForSyncStatus();
      return container.read(strategyOpQueueProvider).queuedByEntityKey;
    }

    for (final (name, undrawable) in [
      ('a row that fails to decode', unreadable),
      ('a row of a kind this build does not know', unknownKind),
    ]) {
      test('$name is not deleted by an edit of something else', () async {
        final (container, _) = await open(undrawable);

        final queued = await editTheOtherItem(container);

        expect(
          queued.keys,
          contains(const EntitySyncKey.element('page-1', 'kept')),
        );
        expect(
          queued.keys,
          isNot(contains(EntitySyncKey.element('page-1', undrawable.publicId))),
        );
        expect(
          [for (final intent in queued.values) intent.pending.op],
          everyElement(isNot(isA<ElementDeleteOp>())),
        );
      });

      test('$name is in a copy of the page', () async {
        final (container, _) = await open(undrawable);

        final copied = container
            .read(activePageLiveSyncProvider.notifier)
            .drawnRows('page-1')!
            .elements;

        expect(
          {for (final copy in copied) copy.publicId},
          {'kept', undrawable.publicId},
        );
        final copy = copied.firstWhere(
          (copy) => copy.publicId == undrawable.publicId,
        );
        expect(copy.payload, undrawable.payload);
        expect(copy.sortIndex, undrawable.sortIndex);
      });

      test('$name is listed as an item the page cannot show', () async {
        final (container, _) = await open(undrawable);

        expect(
          [
            for (final item
                in container.read(unshownCloudContentProvider).elements)
              item.publicId
          ],
          [undrawable.publicId],
        );
      });
    }

    test('page settings that fail to read are not rewritten by an edit',
        () async {
      final (container, _) = await open(
        unknownKind,
        settings: {'agentSize': 'large'},
      );

      final queued = await editTheOtherItem(container);

      expect(
        queued.keys,
        isNot(contains(const EntitySyncKey.pageContent('page-1'))),
      );
    });
  });

  group('a copied page is drawable exactly when hydration draws it:', () {
    // One real row of each kind, as the canvas writes it.
    final rows = <String, Map<String, dynamic>>{
      'agent': {
        'kind': 'plain',
        'id': 'agent',
        'isDeleted': false,
        'position': {'dx': 75.0, 'dy': 90.0},
        'type': 'jett',
        'isAlly': true,
        'state': 'none',
        'lineUpID': null,
      },
      'ability': {
        'id': 'ability',
        'isDeleted': false,
        'position': {'dx': 510.0, 'dy': 210.0},
        'data': {'type': 'breach', 'index': 2},
        'isAlly': true,
        'rotation': -0.78,
        'length': 184.96,
        'lineUpID': null,
        'armLengthsMeters': [10.0, 10.0, 10.0, 10.0],
      },
      'drawing': {
        'type': 'lineDrawing',
        'colorValue': 4294626325,
        'thickness': 8.0,
        'isDotted': true,
        'hasArrow': true,
        'id': 'drawing',
        'boundingBox': {
          'min': {'dx': 80.0, 'dy': 690.0},
          'max': {'dx': 620.0, 'dy': 840.0},
        },
        'lineStart': {'dx': 80.0, 'dy': 840.0},
        'lineEnd': {'dx': 620.0, 'dy': 690.0},
      },
      'text': {
        'id': 'text',
        'isDeleted': false,
        'position': {'dx': 1450.0, 'dy': 90.0},
        'text': 'Dynamic text',
        'size': 250.0,
        'fontSize': 19.0,
        'sizeVersion': 1,
      },
      'image': {
        'id': 'image',
        'isDeleted': false,
        'position': {'dx': 1390.0, 'dy': 400.0},
        'aspectRatio': 1.77,
        'fileExtension': '.png',
        'scale': 280.0,
        'sizeVersion': 1,
        'link': '',
      },
      'utility': {
        'id': 'utility',
        'isDeleted': false,
        'position': {'dx': 690.0, 'dy': 650.0},
        'type': 'viewCone40',
        'rotation': 2.67,
        'length': 135.0,
        'angle': 40.0,
        'isAlly': true,
      },
    };

    /// The ids hydration drew from a page holding [data] as one [kind] row.
    Future<Set<String>> hydrated(String kind, Map<String, dynamic> data) async {
      final first = _page('page-1', 0);
      final page = _pageSnapshot(first, elements: [
        RemoteElement(
          publicId: kind,
          strategyPublicId: 'cloud-strategy',
          pagePublicId: 'page-1',
          elementType: kind,
          payload: cloudElementPayload(kind: kind, data: data),
          sortIndex: 0,
          revision: 1,
          deleted: false,
        ),
      ]);
      expect(page.elements.single.payload['payloadVersion'], isNotNull);
      final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(pages: [first], activePage: page),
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
      return {
        for (final item in container.read(agentProvider)) item.id,
        for (final item in container.read(abilityProvider)) item.id,
        for (final item in container.read(drawingProvider).elements) item.id,
        for (final item in container.read(textProvider)) item.id,
        for (final item in container.read(placedImageProvider).images) item.id,
        for (final item in container.read(utilityProvider)) item.id,
      };
    }

    bool drawable(String kind, Map<String, dynamic> data) =>
        copiedPageIsDrawable(_pageSnapshot(_page('page-1', 0), elements: [
          RemoteElement(
            publicId: kind,
            strategyPublicId: 'cloud-strategy',
            pagePublicId: 'page-1',
            elementType: kind,
            payload: cloudElementPayload(kind: kind, data: data),
            sortIndex: 0,
            revision: 1,
            deleted: false,
          ),
        ]));

    for (final MapEntry(key: kind, value: data) in rows.entries) {
      test('a whole $kind', () async {
        expect(await hydrated(kind, data), {kind});
        expect(drawable(kind, data), isTrue);
      });
      test('a $kind without its position or type', () async {
        final broken = Map<String, dynamic>.of(data)
          ..remove('position')
          ..remove('type');
        final drawn = (await hydrated(kind, broken)).contains(kind);
        expect(drawable(kind, broken), drawn);
      });
    }
  });

  test('"Use cloud" is not overridden when its refresh finds the page back',
      () async {
    final first = _page('page-1', 0);
    final second = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [first],
      activePage: _pageSnapshot(first),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    queue.state = queue.state.copyWith(attentionByEntityKey: {
      const EntitySyncKey.element('page-2', 'text-2'): refusedOnPage2(),
    });
    // A teammate restored page-2; "Use cloud"'s refresh is what shows it.
    remote.initialSnapshot = _editorSnapshot(
      pages: [first, second],
      activePage: _pageSnapshot(first, contentRevision: 2),
    );

    await session.useCloudVersionsForRejected();
    await _settle();
    expect(queue.livePageRetries, isEmpty);
  });

  test('edits refused for a deleted page go out again once it is live',
      () async {
    final first = _page('page-1', 0);
    final second = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [first],
      activePage: _pageSnapshot(first),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    // An edit to page-2 was refused while page-2 was in the trash.
    const refused = ElementDeleteOp(
      opId: 'refused-op',
      pagePublicId: 'page-2',
      elementPublicId: 'text-2',
      expectedElementRevision: 1,
    );
    const key = EntitySyncKey.element('page-2', 'text-2');
    queue.state = queue.state.copyWith(attentionByEntityKey: {
      key: const QueuedEntityIntent(
        entityKey: key,
        pending: PendingOp(op: refused, clientId: 'test-client'),
      ),
    });

    // Still deleted: nothing to re-send.
    remote.setSnapshot(_editorSnapshot(
      pages: [first],
      activePage: _pageSnapshot(first, contentRevision: 2),
    ));
    await _settle();
    expect(queue.livePageRetries, isEmpty);

    // Restored, say by a teammate: its refused edits go out again.
    remote.setSnapshot(_editorSnapshot(
      pages: [first, second],
      activePage: _pageSnapshot(first, contentRevision: 3),
    ));
    await _settle();
    expect(queue.livePageRetries.single, contains('page-2'));
  });

  test('tombstone restore op carries the remote entity revision', () async {
    final page = _page('page-1', 0);
    final element = _textElement(
      page.publicId,
      'restored-text',
      'deleted remotely',
      revision: 4,
      deleted: true,
    );
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, elements: [element]),
    ));
    final container = await _syncContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: element.publicId, position: const Offset(10, 20))
        ..text = 'restored locally',
    ]);
    container.read(activePageLiveSyncProvider.notifier).markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
        );

    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));

    final op = desired![EntitySyncKey.element(page.publicId, element.publicId)];
    expect(op, isNotNull);
    expect(op!.kind, StrategyOpKind.add);
    expect(op.expectedRevision, 4);
    expect(op.toConvexJson()['expectedElementRevision'], 4);
  });

  test('syncLocalPage diffs the canvas it was given, not the one drawn since',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page),
    ));
    final container = await _syncContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    container.read(activePageLiveSyncProvider.notifier).markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
        );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'in-the-read', position: const Offset(10, 20))
        ..text = 'read',
    ]);
    final read = _drawn(container, 'cloud-strategy', page.publicId);
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'drawn-after', position: const Offset(30, 40))
        ..text = 'later',
    ]);

    final desired =
        container.read(activePageLiveSyncProvider.notifier).syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: read,
            );

    expect(
      [for (final key in desired!.keys) key.entityId],
      contains('in-the-read'),
    );
    expect(
      [for (final key in desired.keys) key.entityId],
      isNot(contains('drawn-after')),
    );
  });

  group('the rows a page syncs take ids and places from all it knows', () {
    for (final highest in ['base', 'overlay', 'drawn work']) {
      test('the highest place known only to the $highest', () async {
        final page = _page('page-1', 0);
        int elementPlace(String source) => source == highest
            ? 12
            : source == 'base'
                ? 8
                : 9;
        int lineupPlace(String source) => source == highest
            ? 30
            : source == 'base'
                ? 20
                : 21;
        RemoteElement text(String id, int sortIndex,
                {int revision = 1, bool deleted = false}) =>
            _textElement(page.publicId, id, id,
                sortIndex: sortIndex,
                revision: revision,
                worldSized: true,
                deleted: deleted);
        PlacedText placed(String id) =>
            PlacedText(id: id, position: const Offset(10, 20))
              ..text = id
              ..markSizeAsWorld();
        RemoteLineup group(String id,
                {int sortIndex = 0, bool deleted = false}) =>
            _groupRow(
              page.publicId,
              id,
              origins: [_originJson('origin-$id')],
              landings: [_landingJson('landing-$id')],
              links: [
                _linkJson(id, originId: 'origin-$id', landingId: 'landing-$id'),
              ],
              sortIndex: sortIndex,
              deleted: deleted,
            );
        RemoteEditorSnapshot snapshot({required bool heldDeleted}) =>
            _editorSnapshot(
              pages: [page],
              activePage: _pageSnapshot(
                page,
                settings: const {
                  'agentSize': 35.0,
                  'abilitySize': 25.0,
                  'useNeutralTeamColors': false,
                },
                elements: [
                  text('a', 3),
                  text('b', 3),
                  text('c', 3),
                  text('h', 1,
                      revision: heldDeleted ? 2 : 1, deleted: heldDeleted),
                  text('m', elementPlace('base'), deleted: true),
                ],
                lineups: [
                  group('r', sortIndex: 5),
                  group('g1', sortIndex: lineupPlace('base'), deleted: true),
                ],
              ),
            );
        final kept = CloudLineupRow.remote(group('r', sortIndex: 5));

        final remote = _FakeRemoteEditorNotifier(snapshot(heldDeleted: false));
        final queue = _FakeStrategyOpQueueNotifier();
        final container = await _syncContainer(remote: remote, queue: queue);
        final sync = container.read(activePageLiveSyncProvider.notifier);
        container.read(textProvider.notifier).fromHive([
          for (final id in ['a', 'b', 'c', 'h']) placed(id)
        ]);
        final keptLineups = lineUpGraphFromCloudRows([kept]);
        container.read(lineUpProvider.notifier).fromHive(keptLineups.graph);
        sync.noteLineupGroups(page.publicId, keptLineups.groupOf);
        sync.markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
        );

        remote.setSnapshot(snapshot(heldDeleted: true));
        QueuedEntityIntent paused(EntitySyncKey key, StrategyOp op) =>
            QueuedEntityIntent(
              entityKey: key,
              pending: PendingOp(op: op, clientId: 'test-client'),
            );
        queue.state = queue.state.copyWith(pausedByEntityKey: {
          EntitySyncKey.element(page.publicId, 'd'): paused(
            EntitySyncKey.element(page.publicId, 'd'),
            ElementAddOp(
              opId: 'recovered-d',
              elementPublicId: 'd',
              pagePublicId: page.publicId,
              payload: text('d', 0).payload,
              sortIndex: elementPlace('drawn work'),
            ),
          ),
          EntitySyncKey.lineup(page.publicId, 'g3'): paused(
            EntitySyncKey.lineup(page.publicId, 'g3'),
            LineupAddOp(
              opId: 'recovered-g3',
              lineupPublicId: 'g3',
              pagePublicId: page.publicId,
              payload: group('g3').payload,
              sortIndex: lineupPlace('drawn work'),
            ),
          ),
        });
        expect(
          sync.projectPageState(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
          ),
          isNotNull,
        );
        sync.markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
          keepBaseFor: {EntitySyncKey.element(page.publicId, 'h')},
        );
        expect(sync.drewFromOutbox(EntitySyncKey.element(page.publicId, 'd')),
            isTrue);
        expect(sync.drewFromOutbox(EntitySyncKey.lineup(page.publicId, 'g3')),
            isTrue);

        final now = DateTime.utc(2026);
        final live = container.read(activePageLiveSyncProvider);
        sync.setStateForTest(live.copyWith(overlayByEntityKey: {
          ...live.overlayByEntityKey,
          EntitySyncKey.element(page.publicId, 'o'): ActivePageOverlayEntry(
            entityKey: EntitySyncKey.element(page.publicId, 'o'),
            entityType: ActivePageOverlayEntityType.element,
            desiredPayload: text('o', 0).payload,
            desiredSortIndex: elementPlace('overlay'),
            deletion: false,
            baseRevision: null,
            baseDeleted: false,
            dirtyAt: now,
          ),
          EntitySyncKey.lineup(page.publicId, 'g2'): ActivePageOverlayEntry(
            entityKey: EntitySyncKey.lineup(page.publicId, 'g2'),
            entityType: ActivePageOverlayEntityType.lineup,
            desiredPayload: group('g2').payload,
            desiredSortIndex: lineupPlace('overlay'),
            deletion: false,
            baseRevision: null,
            baseDeleted: false,
            dirtyAt: now,
          ),
        }));

        container.read(textProvider.notifier).fromHive([
          for (final id in ['a', 'c', 'o', 'b', 'h', 'n']) placed(id)
        ]);
        container.read(lineUpProvider.notifier).fromHive(
              lineUpGraphFromCloudRows([
                kept,
                CloudLineupRow.remote(_groupRow(
                  page.publicId,
                  'canvas',
                  origins: [_originJson('origin-new')],
                  landings: [
                    for (final id in ['g1', 'g2', 'g3', 'g4'])
                      _landingJson('landing-new-$id'),
                  ],
                  links: [
                    for (final id in ['g4', 'g3', 'g2', 'g1'])
                      _linkJson(id,
                          originId: 'origin-new', landingId: 'landing-new-$id'),
                  ],
                )),
              ]).graph,
            );

        sync.restacked(page.publicId, ['b']);
        final learnedBefore = container.read(lineupGroupMemoryRevisionProvider);
        final desired = sync.syncLocalPage(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          canvas: _drawn(container, 'cloud-strategy', page.publicId),
        )!;
        expect(
          container.read(lineupGroupMemoryRevisionProvider) - learnedBefore,
          1,
        );
        final restacked = desired[EntitySyncKey.element(page.publicId, 'b')]!
            as ElementPatchOp;
        expect(restacked.merge?.fields, [placeMergeField]);
        expect(restacked.merge?.base, {placeMergeField: 3});
        final ranked = [
          ('r', 5),
          ('g1', lineupPlace('base')),
          ('g3', lineupPlace('drawn work')),
          ('g4', 31),
        ]..sort((a, b) => a.$2.compareTo(b.$2));
        expect(sync.lineupGroupMemory(page.publicId).places, {
          for (final (rank, (id, _)) in ranked.indexed) id: rank,
        });

        expect(
          {
            for (final MapEntry(:key, value: op) in desired.entries)
              key: (op.runtimeType, op.sortIndex, op.expectedRevision),
          },
          {
            EntitySyncKey.element(page.publicId, 'o'): (
              ElementAddOp,
              elementPlace('overlay'),
              null
            ),
            EntitySyncKey.element(page.publicId, 'b'): (ElementPatchOp, 13, 1),
            EntitySyncKey.element(page.publicId, 'n'): (ElementAddOp, 14, null),
            EntitySyncKey.lineup(page.publicId, 'g4'): (LineupAddOp, 31, null),
          },
        );
        expect(
          [
            for (final link in cloudPayloadData(
                desired[EntitySyncKey.lineup(page.publicId, 'g4')]!
                    .payload)['links'] as List)
              (link as Map)['id'],
          ],
          ['g4', 'g3', 'g2', 'g1'],
        );
        expect(sync.lineupGroupOf(page.publicId, 'g1'), 'g4');
        expect(sync.lineupGroupOf(page.publicId, 'landing-new-g1'), 'g4');
      });
    }

    test('a rehydrate gives a new lineup no id an overlay holds', () async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, settings: const {
          'agentSize': 35.0,
          'abilitySize': 25.0,
          'useNeutralTeamColors': false,
        }),
      ));
      final container = await _syncContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      final sync = container.read(activePageLiveSyncProvider.notifier);
      void hydrate() => sync.markPageHydrated(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            snapshot:
                container.read(remoteEditorSnapshotProvider).requireValue!,
          );
      hydrate();
      final live = container.read(activePageLiveSyncProvider);
      sync.setStateForTest(live.copyWith(overlayByEntityKey: {
        EntitySyncKey.lineup(page.publicId, 'g2'): ActivePageOverlayEntry(
          entityKey: EntitySyncKey.lineup(page.publicId, 'g2'),
          entityType: ActivePageOverlayEntityType.lineup,
          desiredPayload: _groupRow(
            page.publicId,
            'g2',
            origins: [_originJson('origin-g2')],
            landings: [_landingJson('landing-g2')],
            links: [
              _linkJson('g2', originId: 'origin-g2', landingId: 'landing-g2'),
            ],
          ).payload,
          desiredSortIndex: 0,
          deletion: false,
          baseRevision: null,
          baseDeleted: false,
          dirtyAt: DateTime.utc(2026),
        ),
      }));
      container.read(lineUpProvider.notifier).fromHive(
            lineUpGraphFromCloudRows([
              CloudLineupRow.remote(_groupRow(
                page.publicId,
                'canvas',
                origins: [_originJson('origin-new')],
                landings: [_landingJson('landing-new')],
                links: [
                  _linkJson('g2',
                      originId: 'origin-new', landingId: 'landing-new'),
                ],
              )),
            ]).graph,
          );

      hydrate();

      expect(sync.lineupGroupOf(page.publicId, 'g2'), isNotNull);
      expect(sync.lineupGroupOf(page.publicId, 'g2'), isNot('g2'));
    });
  });

  test('active page update rehydrates without a strategy revision change',
      () async {
    final page = _page('page-1', 0);
    final before = _editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
      shellRevision: 4,
    );
    final remote = _FakeRemoteEditorNotifier(before);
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
    expect(container.read(textProvider).single.text, 'before');

    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'after', contentRevision: 2),
      shellRevision: 4,
    ));
    await _settle();
    expect(container.read(textProvider).single.text, 'after');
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

  test(
      'a page switch that cannot read its target hands the page over before '
      'it would leave, stays, and keeps the record of the move', () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final pageOneSnapshot = _pageSnapshot(pageOne, elements: [
      for (final (at, id) in ['a', 'b', 'c'].indexed)
        _textElement('page-1', id, id, sortIndex: at),
    ]);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [pageOne, pageTwo], activePage: pageOneSnapshot),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: _pageSnapshot(pageTwo, text: 'two'),
      },
    );
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    await _settle();
    container
        .read(textProvider.notifier)
        .updatePosition(const Offset(400, 300), 'a');
    expect(
      container
          .read(activePageLiveSyncProvider.notifier)
          .restackedOn(pageOne.publicId),
      {'a'},
    );
    remote.failingPageId = pageTwo.publicId;

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );

    expect(container.read(strategyPageSessionProvider).activePageId,
        pageOne.publicId);
    expect(
      [for (final text in container.read(textProvider)) text.id],
      ['b', 'c', 'a'],
    );
    expect(
      [
        for (final op in queue.everyOpAsked)
          if (op case ElementPatchOp(elementPublicId: 'a', :final merge?)
              when merge.fields.contains(placeMergeField))
            op.sortIndex,
      ],
      [3],
    );
    expect(
      container
          .read(activePageLiveSyncProvider.notifier)
          .restackedOn(pageOne.publicId),
      {'a'},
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

  test('a page switch while offline keeps saving the page on screen', () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final pageOneSnapshot = _pageSnapshot(pageOne, text: 'one');
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(
        pages: [pageOne, pageTwo],
        activePage: pageOneSnapshot,
      ),
      pageCatalog: {
        pageOne.publicId: pageOneSnapshot,
        pageTwo.publicId: _pageSnapshot(pageTwo, text: 'two'),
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
    remote.offline = true;

    await session.setActivePageAnimated(
      pageTwo.publicId,
      direction: PageTransitionDirection.forward,
    );
    container.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: 'agent-1',
          type: AgentType.jett,
          position: const Offset(40, 40),
        ));
    await session.handOverForSyncStatus();

    expect(
      container.read(strategyPageSessionProvider).activePageId,
      pageOne.publicId,
    );
    expect(
      container.read(strategyOpQueueProvider).queuedByEntityKey.keys,
      contains(EntitySyncKey.element(pageOne.publicId, 'agent-1')),
    );
  });

  group('an edit made while a cloud page switch is under way', () {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    final agentOnOne = EntitySyncKey.element(one.publicId, 'agent-1');
    final agentOnTwo = EntitySyncKey.element(two.publicId, 'agent-1');

    Future<
        ({
          ProviderContainer container,
          _FakeRemoteEditorNotifier remote,
          _FakeStrategyOpQueueNotifier queue,
        })> openOnPageOne() async {
      final loadedOne = _pageSnapshot(one, text: 'one');
      final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(pages: [one, two], activePage: loadedOne),
        pageCatalog: {
          one.publicId: loadedOne,
          two.publicId: _pageSnapshot(two, text: 'two'),
        },
      );
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      await _settle();
      return (container: container, remote: remote, queue: queue);
    }

    void placeAgent(ProviderContainer container) {
      container.read(agentProvider.notifier).addAgent(PlacedAgent(
            id: 'agent-1',
            type: AgentType.jett,
            position: const Offset(40, 40),
          ));
      expect(
          container.read(agentProvider).map((agent) => agent.id), ['agent-1']);
    }

    Future<void> expectAgentQueuedForPageOne(
      ProviderContainer container,
      _FakeStrategyOpQueueNotifier queue,
    ) async {
      await _settle();
      final queued = container.read(strategyOpQueueProvider).queuedByEntityKey;
      expect(
        queued.keys,
        contains(agentOnOne),
        reason: 'the agent placed while page 1 was on screen is queued for '
            'page 1; queued: ${queued.keys.toList()}',
      );
      expect(queued.keys, isNot(contains(agentOnTwo)));
    }

    test('before the switch selects the page it is kept for the page left',
        () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      final reading = Completer<void>();
      final hold = Completer<void>();
      remote.onFetchPage = (pageId) async {
        if (pageId != two.publicId) return;
        reading.complete();
        await hold.future;
      };

      final switching = container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      await reading.future;
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        one.publicId,
      );
      placeAgent(container);
      await _settle();
      hold.complete();
      await switching;
      await _settle();

      expect(
        container.read(strategyPageSessionProvider).activePageId,
        two.publicId,
      );
      await expectAgentQueuedForPageOne(container, queue);
    });

    test(
        'once the switch has selected the page, that page is already on the '
        'canvas, and an edit made then is queued for it', () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      final watching = Completer<void>();
      final hold = Completer<void>();
      remote.holdSelectingAPage = (pageId) async {
        if (pageId != two.publicId || watching.isCompleted) return;
        watching.complete();
        await hold.future;
      };

      final switching = container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      await watching.future;
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        two.publicId,
      );
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', two.publicId),
      );
      var switched = false;
      unawaited(switching.then((_) => switched = true));
      placeAgent(container);
      await _settle();
      expect(switched, isTrue,
          reason: 'the switch ends, and its transition can start, while the '
              'page is still being watched');
      hold.complete();
      await _settle();

      final queued = container.read(strategyOpQueueProvider).queuedByEntityKey;
      expect(queued.keys, contains(agentOnTwo));
      expect(queued.keys, isNot(contains(agentOnOne)));
    });

    test(
        'text typed on the page left while the page switched to is read is '
        'handed over for the page left, and the page is read once', () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      final textOnOne = 'text-${one.publicId}';
      var reads = 0;
      remote.onFetchPage = (pageId) async {
        if (pageId != two.publicId) return;
        reads++;
        container
            .read(textDraftProvider.notifier)
            .setDraft(textOnOne, 'one, typed');
      };

      await container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      await _settle();

      expect(
        container.read(strategyPageSessionProvider).activePageId,
        two.publicId,
      );
      expect(reads, 1);
      final queued = container.read(strategyOpQueueProvider).queuedByEntityKey;
      expect(
        jsonEncode(queued[EntitySyncKey.element(one.publicId, textOnOne)]
            ?.pending
            .op
            .toConvexJson()),
        contains('one, typed'),
      );
    });

    Future<void> deleteWhileThePageLeftIsHandedOverAgain(
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      _FakeStrategyOpQueueNotifier queue,
      RemoteEditorSnapshot afterTheDelete,
    ) async {
      final handingOver = Completer<void>();
      var writesBefore = 0;
      remote.onFetchPage = (pageId) async {
        if (pageId != two.publicId) return;
        placeAgent(container);
        writesBefore = queue.pageSyncCount;
        queue.writeGate = handingOver;
      };
      final switching = container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      while (queue.writeGate == null || queue.pageSyncCount == writesBefore) {
        await Future<void>.delayed(Duration.zero);
      }
      remote.setSnapshot(afterTheDelete);
      queue.writeGate = null;
      handingOver.complete();
      await switching;
      await _settle();
    }

    test(
        'a page switched to that a teammate deletes while the page left is '
        'handed over again is never shown, and the editor stays on the page '
        'left with its edit', () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      await deleteWhileThePageLeftIsHandedOverAgain(
        container,
        remote,
        queue,
        _editorSnapshot(
          pages: [one],
          activePage: _pageSnapshot(one, text: 'one'),
        ),
      );

      expect(
        container.read(strategyPageSessionProvider).activePageId,
        one.publicId,
      );
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', one.publicId),
      );
      expect(remote.selectedPageIds, isNot(contains(two.publicId)));
      expect(
        container
            .read(remoteEditorSnapshotProvider)
            .valueOrNull
            ?.activePage
            ?.page
            .publicId,
        one.publicId,
      );
      await expectAgentQueuedForPageOne(container, queue);
    });

    test(
        'a page left that a teammate deletes while it is handed over again '
        'keeps the editor on it and says so', () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      await deleteWhileThePageLeftIsHandedOverAgain(
        container,
        remote,
        queue,
        _editorSnapshot(
          pages: [two],
          activePage: _pageSnapshot(two, text: 'two'),
        ),
      );

      final session = container.read(strategyPageSessionProvider);
      expect(session.deletedPage?.pageId, one.publicId);
      expect(session.activePageId, one.publicId);
      expect(
          container.read(agentProvider).map((agent) => agent.id), ['agent-1']);
    });

    test(
        'a page clicked as the switch puts its page on the canvas, whose own '
        'switch stays, leaves the page on the canvas watched', () async {
      final (:container, :remote, queue: _) = await openOnPageOne();
      remote.onFetchPage = (pageId) async {
        if (pageId == one.publicId) {
          throw StateError('page 1 cannot be read');
        }
      };
      final session = container.read(strategyPageSessionProvider.notifier);
      Future<void>? clickingBack;
      final swapping = container.listen(canvasShowsProvider, (_, now) {
        if (now case ShowsPage(:final pageId)
            when pageId == two.publicId && clickingBack == null) {
          scheduleMicrotask(
            () => clickingBack = session.setActivePage(one.publicId),
          );
        }
      });
      addTearDown(swapping.close);

      await session.setActivePageAnimated(
        two.publicId,
        direction: PageTransitionDirection.forward,
      );
      await clickingBack;
      await _settle();

      expect(clickingBack, isNotNull);
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        two.publicId,
      );
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', two.publicId),
      );
      expect(remote.watchedPageIds, contains(two.publicId));
    });

    test(
        'a canvas change queued on a microtask as the switch flips lands after '
        'the swap, on the page switched to, and is handed over for it',
        () async {
      final (:container, remote: _, :queue) = await openOnPageOne();
      final flipping = container.listen(
        strategyPageSessionProvider.select((state) => state.activePageId),
        (_, now) {
          if (now == two.publicId) {
            scheduleMicrotask(() => placeAgent(container));
          }
        },
      );
      addTearDown(flipping.close);

      await container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      await _settle();
      expect(
        container.read(canvasShowsProvider),
        isA<ShowsPage>().having((shows) => shows.pageId, 'page', two.publicId),
      );
      expect(
          container.read(agentProvider).map((agent) => agent.id), ['agent-1']);
      await container
          .read(strategyPageSessionProvider.notifier)
          .handOverForSyncStatus();
      await _settle();

      final queued = container.read(strategyOpQueueProvider).queuedByEntityKey;
      expect(queued.keys, contains(agentOnTwo));
      expect(queued.keys, isNot(contains(agentOnOne)));
    });

    test(
        'an edit made as the page is read, before its own handover has run, '
        'is handed over for the page left by the last check', () async {
      final (:container, :remote, :queue) = await openOnPageOne();
      remote.onFetchPage = (pageId) async {
        if (pageId == two.publicId) placeAgent(container);
      };

      await container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            two.publicId,
            direction: PageTransitionDirection.forward,
          );
      await _settle();

      expect(
        container.read(strategyPageSessionProvider).activePageId,
        two.publicId,
      );
      await expectAgentQueuedForPageOne(container, queue);
    });
  });

  test('remote hydration waits until an unchanged text draft is dismissed',
      () async {
    final page = _page('page-1', 0);
    final before = _editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
    );
    final remote = _FakeRemoteEditorNotifier(before);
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

    const textId = 'text-page-1';
    container.read(textDraftProvider.notifier).setDraft(textId, 'before');
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'after', contentRevision: 2),
    ));
    await _settle();

    expect(container.read(textProvider).single.text, 'before');
    expect(container.read(textDraftProvider)[textId], 'before');

    container.read(textDraftProvider.notifier).clearDraft(textId);
    await _settle();

    expect(container.read(textProvider).single.text, 'after');
  });

  test(
      'a streamed update lands while a stroke is drawn, and the stroke is kept',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    container.read(editorPointersProvider.notifier)
      ..markCanvas(1)
      ..down(1);
    final drawing = container.read(drawingProvider.notifier);
    drawing.startFreeDrawing(
        const Offset(10, 20),
        CoordinateSystem.instance,
        Colors.white,
        2,
        false,
        false,
        false,
        TraversalSpeedProfile.values.first);
    final draft = container.read(drawingProvider).currentElement;
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'after', contentRevision: 2),
    ));
    await _settle();
    expect(container.read(drawingProvider).currentElement, same(draft));
    expect(container.read(textProvider).single.text, 'after');

    drawing.finishFreeDrawing(const Offset(40, 50), CoordinateSystem.instance);
    container.read(editorPointersProvider.notifier).release(1);
    await _settle();
    expect(container.read(drawingProvider).elements.single.id, draft!.id);
    expect(
        container
            .read(strategyOpQueueProvider)
            .pending
            .map((item) => item.op.entityPublicId),
        contains(draft.id));
    expect(container.read(textProvider).single.text, 'after');
  });

  test('a streamed update lands during lineup placement and keeps it',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
    ));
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
    container.read(lineUpProvider.notifier).startFresh();
    final placement = container.read(lineUpProvider).placement;
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'after', contentRevision: 2),
    ));
    await _settle();
    expect(container.read(lineUpProvider).placement, same(placement));
    expect(container.read(textProvider).single.text, 'after');
    expect(container.read(strategyOpQueueProvider).pending, isEmpty);
  });

  /// Page one on screen with a stroke finished after a teammate deleted it:
  /// work live sync can no longer send anywhere.
  Future<
      ({
        ProviderContainer container,
        _FakeRemoteEditorNotifier remote,
        _FakeStrategyOpQueueNotifier queue,
        RemotePage one,
        RemotePage two,
        String strokeId,
      })> strokeOnDeletedPage({
    /// Clears the unsaved mark before the pointer lifts, as an unrelated op
    /// landing does.
    bool unrelatedAckFirst = false,
    _RecordingMediaQueue? mediaQueue,
    ConvexStrategyRepository? repository,
    List<Override> overrides = const [],
  }) async {
    final one = _page('page-1', 0, name: 'A exec');
    final two = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [one, two],
          activePage: _pageSnapshot(one, text: 'one'),
          themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        ),
        pageCatalog: {
          one.publicId: _pageSnapshot(one, text: 'one'),
          two.publicId: _pageSnapshot(two, text: 'two'),
        });
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(
      remote: remote,
      queue: queue,
      mediaQueue: mediaQueue,
      repository: repository,
      overrides: overrides,
    );
    container.read(strategyPageSessionProvider.notifier).pageWorkSettleTimeout =
        const Duration(milliseconds: 100);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    container.read(editorPointersProvider.notifier)
      ..markCanvas(1)
      ..down(1);
    container.read(drawingProvider.notifier).startFreeDrawing(
        const Offset(10, 20),
        CoordinateSystem.instance,
        Colors.white,
        2,
        false,
        false,
        false,
        TraversalSpeedProfile.values.first);
    final draft = container.read(drawingProvider).currentElement;

    remote.setSnapshot(_editorSnapshot(
      pages: [two],
      activePage: _pageSnapshot(two, text: 'two'),
      themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
    ));
    await _settle();
    // Replacing the page waits for the stroke in progress.
    expect(container.read(drawingProvider).currentElement, same(draft));
    expect(container.read(textProvider).single.text, 'one');

    container
        .read(drawingProvider.notifier)
        .finishFreeDrawing(const Offset(40, 50), CoordinateSystem.instance);
    if (unrelatedAckFirst) {
      await _settle();
      container.read(strategySaveStateProvider.notifier).markPersisted();
    }
    container.read(editorPointersProvider.notifier).release(1);
    await _settle();
    return (
      container: container,
      remote: remote,
      queue: queue,
      one: one,
      two: two,
      strokeId: draft!.id,
    );
  }

  test(
      'a teammate deleting the page on screen says the unsaved stroke '
      'cannot be saved', () async {
    final (:container, :one, :strokeId, queue: _, remote: _, two: _) =
        await strokeOnDeletedPage();

    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, (pageId: one.publicId, name: 'A exec'));
    expect(session.activePageId, one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
    expect(
        container
            .read(strategyOpQueueProvider)
            .pending
            .where((pending) => pending.op.pagePublicId == one.publicId),
        isEmpty);

    // Leaving before then would drop the stroke unseen.
    await container
        .read(strategyPageSessionProvider.notifier)
        .setActivePage('page-2');
    expect(
        container.read(strategyPageSessionProvider).activePageId, one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
  });

  test('switching pages before the notice shows still tells the user first',
      () async {
    final (:container, :remote, :one, :strokeId, queue: _, two: _) =
        await strokeOnDeletedPage();
    // Take back the notice: as if the finished stroke landed while the
    // replacement page was still loading, before anything asked.
    container.read(strategyPageSessionProvider.notifier).setStateForTest(
        container
            .read(strategyPageSessionProvider)
            .copyWith(clearDeletedPage: true));
    // The tap on the page selector is still down when it switches.
    container.read(editorPointersProvider.notifier).down(2);

    await container
        .read(strategyPageSessionProvider.notifier)
        .setActivePageAnimated(
          'page-2',
          direction: PageTransitionDirection.forward,
        );

    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage?.pageId, one.publicId);
    expect(session.activePageId, one.publicId);
    expect(session.transitionState, PageTransitionState.idle);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
    expect(remote.selectedPageIds, isNot(contains('page-2')));
  });

  test('strokes on a deleted page are not reported handed over', () async {
    final (:container, queue: _, remote: _, one: _, two: _, strokeId: _) =
        await strokeOnDeletedPage();
    // As if the stroke finished while the replacement page was still
    // loading, before anything asked: nothing is queued for it.
    container.read(strategyPageSessionProvider.notifier).setStateForTest(
        container
            .read(strategyPageSessionProvider)
            .copyWith(clearDeletedPage: true));

    // A copy of the strategy must not take the empty queue as proof.
    expect(
      await container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage(),
      isA<HeldOnCanvas>(),
    );
  });

  test('an unrelated op landing does not let the page go unseen', () async {
    final (:container, :one, :strokeId, queue: _, remote: _, two: _) =
        await strokeOnDeletedPage(unrelatedAckFirst: true);

    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage?.pageId, one.publicId);
    expect(session.activePageId, one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
  });

  test("the user's own deletion of the page on screen says nothing", () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    final loadedOne = _pageSnapshot(
      one,
      settings: StrategySettings().toJson(),
      elements: const [],
    );
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [one, two],
          activePage: loadedOne,
          themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        ),
        pageCatalog: {
          one.publicId: loadedOne,
          two.publicId: _pageSnapshot(two, text: 'two'),
        });
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    // The delete has landed and the live read shows it before its ack.
    queue.holdInFlight(
      EntitySyncKey.pageDescriptor(one.publicId),
      PageDeleteOp(
        opId: 'delete-page',
        pagePublicId: one.publicId,
        expectedStrategyRevision: 1,
      ),
    );
    remote.setSnapshot(_editorSnapshot(
      pages: [two],
      activePage: _pageSnapshot(two, text: 'two'),
      themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
    ));
    await _settle();
    expect(container.read(strategyPageSessionProvider).deletedPage, isNull);

    queue.clearInFlight();
    await _settle();
    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, two.publicId);
  });

  test('a deletion landing while a switch reads the next page tells the user',
      () async {
    final one = _page('page-1', 0, name: 'A exec');
    final two = _page('page-2', 1);
    final loadedOne = _pageSnapshot(
      one,
      settings: StrategySettings().toJson(),
      elements: const [],
    );
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [one, two],
          activePage: loadedOne,
          themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        ),
        pageCatalog: {
          one.publicId: loadedOne,
          two.publicId: _pageSnapshot(two, text: 'two'),
        });
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    container.read(editorPointersProvider.notifier)
      ..markCanvas(1)
      ..down(1);
    container.read(drawingProvider.notifier)
      ..startFreeDrawing(
          const Offset(10, 20),
          CoordinateSystem.instance,
          Colors.white,
          2,
          false,
          false,
          false,
          TraversalSpeedProfile.values.first)
      ..finishFreeDrawing(const Offset(40, 50), CoordinateSystem.instance);
    container.read(editorPointersProvider.notifier).release(1);
    await _settle();
    final stroke = container.read(drawingProvider).elements.single.id;
    // The teammate's delete lands while page 2 is being read.
    remote.onFetchPage = (_) async {
      remote.onFetchPage = null;
      remote.setSnapshot(_editorSnapshot(
        pages: [two],
        activePage: loadedOne,
        themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
      ));
    };

    await container
        .read(strategyPageSessionProvider.notifier)
        .setActivePageAnimated(
          two.publicId,
          direction: PageTransitionDirection.forward,
        );
    await _settle();

    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, (pageId: one.publicId, name: 'A exec'));
    expect(session.activePageId, one.publicId);
    expect(session.transitionState, PageTransitionState.idle);
    expect(container.read(drawingProvider).elements.map((d) => d.id), [stroke]);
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

  test('reading the notice moves to a page that exists', () async {
    final mediaQueue = _RecordingMediaQueue();
    final (:container, :queue, :one, :two, remote: _, strokeId: _) =
        await strokeOnDeletedPage(mediaQueue: mediaQueue);
    // Work queued before the deletion goes too.
    await queue.syncDesiredGenericOp(
      strategyPublicId: 'cloud-strategy',
      entityKey: EntitySyncKey.element(one.publicId, 'old'),
      desiredOp: ElementDeleteOp(
        opId: 'old-op',
        pagePublicId: one.publicId,
        elementPublicId: 'old',
        expectedElementRevision: 1,
      ),
    );

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();
    await _settle();

    expect(left, isTrue);
    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, two.publicId);
    expect(container.read(drawingProvider).elements, isEmpty);
    expect(container.read(textProvider).single.text, 'two');
    expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    expect(container.read(strategySaveStateProvider).isDirty, isFalse);
    // Images only the dropped work placed are checked before they upload.
    expect(mediaQueue.rechecked, ['cloud-strategy']);
  });

  test("reading the notice moves on while another page's work waits", () async {
    final (:container, :queue, :two, one: _, remote: _, strokeId: _) =
        await strokeOnDeletedPage();
    // Another page's edit, waiting on the server (paused, say).
    const otherKey = EntitySyncKey.element('page-3', 'other');
    await queue.syncDesiredGenericOp(
      strategyPublicId: 'cloud-strategy',
      entityKey: otherKey,
      desiredOp: const ElementDeleteOp(
        opId: 'other-op',
        pagePublicId: 'page-3',
        elementPublicId: 'other',
        expectedElementRevision: 1,
      ),
    );

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();
    await _settle();

    expect(left, isTrue);
    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, two.publicId);
    expect(container.read(drawingProvider).elements, isEmpty);
    expect(container.read(textProvider).single.text, 'two');
    expect(
      container
          .read(strategyOpQueueProvider)
          .pending
          .map((pending) => pending.op.pagePublicId),
      ['page-3'],
    );
  });

  test('reading the notice keeps a map change still on its way', () async {
    final (:container, :queue, :two, one: _, remote: _, strokeId: _) =
        await strokeOnDeletedPage();
    container.read(mapProvider.notifier).updateMap(MapValue.haven);
    await queue.syncDesiredGenericOp(
      strategyPublicId: 'cloud-strategy',
      entityKey: const EntitySyncKey.strategy(),
      desiredOp: StrategyPatchOp(
        opId: 'map-change',
        expectedStrategyRevision: 1,
        payload: {'mapData': Maps.mapNames[MapValue.haven]},
      ),
    );

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();

    expect(left, isTrue);
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
    expect(container.read(mapProvider).currentMap, MapValue.haven);
  });

  test('reading the notice reads the server again after a failed read',
      () async {
    final (:container, :remote, :two, one: _, queue: _, strokeId: _) =
        await strokeOnDeletedPage();
    remote.failRead();

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();

    expect(left, isTrue);
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
  });

  test('leaving waits for work already sent for the page', () async {
    final (:container, :queue, :one, :two, remote: _, strokeId: _) =
        await strokeOnDeletedPage();
    final key = EntitySyncKey.element(one.publicId, 'sent');
    queue.holdInFlight(
      key,
      ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: one.publicId,
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );
    Future<void>.delayed(
        const Duration(milliseconds: 10), () => queue.clearInFlight());

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();
    await _settle();

    expect(left, isTrue);
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
  });

  test('work sent for the page that never comes back keeps the choice open',
      () async {
    final (:container, :queue, :one, :strokeId, remote: _, two: _) =
        await strokeOnDeletedPage();
    queue.holdInFlight(
      EntitySyncKey.element(one.publicId, 'sent'),
      ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: one.publicId,
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();

    expect(left, isFalse);
    expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
        one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
  });

  /// The server's copy once page one is restored: back in the shell, and
  /// what fresh reads return.
  void serverRestoresPageOne(
    _FakeRemoteEditorNotifier remote,
    RemotePage one,
    RemotePage two,
  ) {
    final restored = _pageSnapshot(one, text: 'one');
    remote.pageCatalog[one.publicId] = restored;
    remote.initialSnapshot = _editorSnapshot(
      pages: [one, two],
      activePage: restored,
      themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
    );
  }

  bool strokeIsQueued(ProviderContainer container, String pageId, String id) =>
      container
          .read(strategyOpQueueProvider)
          .queuedByEntityKey[EntitySyncKey.element(pageId, id)]
          ?.pending
          .op is ElementAddOp;

  test(
      'old queue: two hundred saves with a teammate\'s reorder arriving while '
      'the canvas is ahead, and a refused or landed edit, ask for the place '
      'of no text the player did not move', () async {
    final random = Random(1077);
    final named = <String>[];
    for (var run = 0; run < 200; run++) {
      final one = _page('page-1', 0);
      final ids = [for (var n = 0; n < 3 + random.nextInt(4); n++) 't$n'];
      final places = {for (final (at, id) in ids.indexed) id: (at, 1)};
      RemotePageSnapshot page() => _pageSnapshot(one, elements: [
            for (final MapEntry(key: id, value: (sortIndex, revision))
                in places.entries)
              _textElement('page-1', id, id,
                  sortIndex: sortIndex, revision: revision),
          ]);
      final remote = _FakeRemoteEditorNotifier(
          _editorSnapshot(pages: [one], activePage: page()));
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      final session = container.read(strategyPageSessionProvider.notifier);
      await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true,
      );
      await _settle();
      List<String> some(int most) =>
          ([...ids]..shuffle(random)).take(random.nextInt(most + 1)).toList();
      final moved = some(2);
      final fronted = some(ids.length);
      final refused = random.nextBool();
      final touched = ids[random.nextInt(ids.length)];
      final texts = container.read(textProvider.notifier);

      for (final id in moved) {
        texts.updatePosition(Offset(400, 300.0 + ids.indexOf(id)), id);
      }
      texts.commitText(touched, refused ? 'x' * (950 * 1024) : 'retyped');
      await session.handOverForSyncStatus(flushImmediately: true);
      await _settle();
      final sent = queue.everyOpAsked
          .whereType<ElementPatchOp>()
          .where((op) => op.elementPublicId == touched);
      if (sent.isNotEmpty && refused) queue.reject(sent.last);
      if (sent.isNotEmpty && !refused) {
        queue.answer(
          {EntitySyncKey.element('page-1', touched): sent.last},
          [AppliedOpAck(opId: sent.last.opId, revision: 2)],
        );
      }
      var top = places.values.map((place) => place.$1).reduce(max);
      for (final id in fronted) {
        places[id] = (++top, places[id]!.$2 + 1);
      }
      remote.setSnapshot(_editorSnapshot(pages: [one], activePage: page()));
      await _settle();
      texts.commitText(ids[random.nextInt(ids.length)], 'retyped again');
      await session.handOverForSyncStatus(flushImmediately: true);
      await container
          .read(strategyOpQueueProvider.notifier)
          .retryRejected(flushImmediately: false);
      await session.handOverForSyncStatus(flushImmediately: true);
      await _settle();

      final strays = {
        for (final op in queue.everyOpAsked)
          if (op case ElementPatchOp(:final elementPublicId, :final merge)
              when !moved.contains(elementPublicId) &&
                  (merge == null || merge.fields.contains(placeMergeField)))
            elementPublicId,
      };
      if (strays.isNotEmpty) {
        named.add('run $run: ${refused ? 'refused' : 'landed'} $touched, '
            'moved $moved, teammate fronted $fronted, named $strays');
      }
    }
    expect(named, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test(
      'old queue: a text brought to the front and saved while the player '
      'presses, then a teammate\'s front not drawn, and an edit that '
      'restacks nothing, asks no place for the saved text', () async {
    final one = _page('page-1', 0);
    RemotePageSnapshot pageWith(Map<String, (int, int)> placeAndRevision) =>
        _pageSnapshot(one, elements: [
          for (final MapEntry(key: id, value: (sortIndex, revision))
              in placeAndRevision.entries)
            _textElement('page-1', id, id,
                sortIndex: sortIndex, revision: revision),
        ]);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [one],
      activePage: pageWith({'a': (0, 1), 'b': (1, 1), 'c': (2, 1)}),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    await _settle();
    final texts = container.read(textProvider.notifier);

    texts.updatePosition(const Offset(400, 300), 'a');
    await session.handOverForSyncStatus(flushImmediately: true);
    await _settle();
    final movedA = queue.everyOpAsked
        .whereType<ElementPatchOp>()
        .where((op) => op.elementPublicId == 'a')
        .last;
    expect(movedA.sortIndex, 3);
    container.read(editorPointersProvider.notifier).down(2);
    queue.answer(
      {const EntitySyncKey.element('page-1', 'a'): movedA},
      [AppliedOpAck(opId: movedA.opId, revision: 2)],
    );
    remote.setSnapshot(_editorSnapshot(
      pages: [one],
      activePage: pageWith({'a': (3, 2), 'b': (4, 2), 'c': (2, 1)}),
    ));
    await _settle();
    expect(
      container.read(activePageLiveSyncProvider.notifier).restackedOn('page-1'),
      {'a'},
    );
    final askedBefore = queue.everyOpAsked.length;
    texts.commitText('c', 'retyped');
    await session.handOverForSyncStatus(flushImmediately: true);
    container.read(editorPointersProvider.notifier).release(2);
    await _settle();

    final asked = queue.everyOpAsked.skip(askedBefore).toList();
    expect(
      asked.whereType<ElementPatchOp>().map((op) => op.elementPublicId),
      ['c'],
    );
    expect(
      [
        for (final op in asked)
          if (op case ElementPatchOp(:final elementPublicId, :final merge)
              when merge == null || merge.fields.contains(placeMergeField))
            elementPublicId,
      ],
      isEmpty,
    );
  });

  test(
      'old queue: a text made too big and refused, while a teammate brings '
      'two texts to the front, asks nothing for the text neither of them '
      'touched', () async {
    final one = _page('page-1', 0);
    RemotePageSnapshot pageWith(Map<String, (int, int)> placeAndRevision) =>
        _pageSnapshot(one, elements: [
          for (final MapEntry(key: id, value: (sortIndex, revision))
              in placeAndRevision.entries)
            _textElement('page-1', id, id,
                sortIndex: sortIndex, revision: revision),
        ]);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [one],
      activePage: pageWith({'a': (0, 1), 'b': (1, 1), 'c': (2, 1)}),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    await _settle();
    expect(
        [for (final text in container.read(textProvider)) text.id],
        ['a', 'b', 'c']);

    container.read(textProvider.notifier).commitText('a', 'x' * (950 * 1024));
    await session.handOverForSyncStatus(flushImmediately: true);
    await _settle();
    final sentForA = queue.everyOpAsked.whereType<ElementPatchOp>().where(
        (op) => op.elementPublicId == 'a');
    expect(sentForA, isNotEmpty);
    queue.reject(sentForA.last);
    await _settle();

    remote.setSnapshot(_editorSnapshot(
      pages: [one],
      activePage: pageWith({'a': (3, 2), 'b': (4, 2), 'c': (2, 1)}),
    ));
    await _settle();
    await session.handOverForSyncStatus(flushImmediately: true);
    await _settle();
    final beforeRetry = queue.everyOpAsked.length;
    await container
        .read(strategyOpQueueProvider.notifier)
        .retryRejected(flushImmediately: false);
    await session.handOverForSyncStatus(flushImmediately: true);
    await _settle();

    printOnFailure('asked ${[
      for (final op in queue.everyOpAsked) op.toConvexJson()
    ].map((op) => '$op'.replaceAll(RegExp('x{40,}'), 'x…'))}, '
        'after retry from $beforeRetry, canvas '
        '${[for (final text in container.read(textProvider)) text.id]}');
    expect(
      [
        for (final op in queue.everyOpAsked)
          if (op case ElementPatchOp(elementPublicId: 'c') ||
              ElementAddOp(elementPublicId: 'c'))
            op.toConvexJson(),
      ],
      isEmpty,
    );
  });

  test('restoring the deleted page saves the unsent stroke on it', () async {
    late _FakeRemoteEditorNotifier server;
    late RemotePage pageOne;
    late RemotePage pageTwo;
    final repository = _RestoringRepository(
        (_) => serverRestoresPageOne(server, pageOne, pageTwo));
    final (:container, :remote, :queue, :one, :two, :strokeId) =
        await strokeOnDeletedPage(repository: repository);
    (server, pageOne, pageTwo) = (remote, one, two);

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();
    await _settle();

    expect(outcome, isA<PageBack>());
    expect(repository.restoredPageIds, [one.publicId]);
    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
    // The stroke is queued against the restored page and sent now, with
    // the changes the server refused while the page was in its trash.
    expect(strokeIsQueued(container, one.publicId, strokeId), isTrue);
    expect(queue.restoredPageRetries,
        [(pageId: one.publicId, inFlight: false, refused: false)]);
    expect(
      container
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.activePage
          ?.page
          .publicId,
      one.publicId,
    );
  });

  test(
      'a page that can no longer be restored says so, saves nothing, and '
      'discarding still works', () async {
    final repository = _RestoringRepository(
      (_) => throw const ConvexFunctionException(
        code: ConvexErrorCode.notFound,
        rawCode: 'NOT_FOUND',
        message: 'Page not found: page-1',
      ),
    );
    final (:container, :queue, :one, :two, :strokeId, remote: _) =
        await strokeOnDeletedPage(repository: repository);

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();

    expect(outcome, isA<RestoreGone>());
    expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
        one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
    expect(strokeIsQueued(container, one.publicId, strokeId), isFalse);
    expect(queue.restoredPageRetries, isEmpty);

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();
    await _settle();
    expect(left, isTrue);
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
    expect(container.read(drawingProvider).elements, isEmpty);
  });

  Future<
      ({
        ProviderContainer container,
        _FakeRemoteEditorNotifier remote,
        _FakeStrategyOpQueueNotifier queue,
        RemotePage one,
        RemotePage two,
        String strokeId,
        _RestoringRepository repository,
        List<StoreCommitFace> told,
      })> deletedPageWhenTheRole({
    String? turnsTo,
    bool accessLost = false,
  }) async {
    final repository = _RestoringRepository((_) {});
    final told = <StoreCommitFace>[];
    final (:container, :remote, :queue, :one, :two, :strokeId) =
        await strokeOnDeletedPage(
      repository: repository,
      overrides: [storeEditNoticeProvider.overrideWithValue(told.add)],
    );
    remote.setSnapshot(_editorSnapshot(
      pages: [two],
      activePage: _pageSnapshot(two, text: 'two'),
      themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
      role: turnsTo,
    ));
    if (accessLost) remote.loseAccess();
    await _settle();
    return (
      container: container,
      remote: remote,
      queue: queue,
      one: one,
      two: two,
      strokeId: strokeId,
      repository: repository,
      told: told,
    );
  }

  void expectNothingRestored(
    ({
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      _FakeStrategyOpQueueNotifier queue,
      RemotePage one,
      RemotePage two,
      String strokeId,
      _RestoringRepository repository,
      List<StoreCommitFace> told,
    }) deleted,
  ) {
    expect(deleted.repository.restoredPageIds, isEmpty);
    expect(
      deleted.container.read(strategyPageSessionProvider).deletedPage?.pageId,
      deleted.one.publicId,
    );
    expect(
      deleted.container.read(drawingProvider).elements.map((d) => d.id),
      [deleted.strokeId],
    );
    expect(
      strokeIsQueued(deleted.container, deleted.one.publicId, deleted.strokeId),
      isFalse,
    );
    expect(deleted.queue.restoredPageRetries, isEmpty);
  }

  test(
      'a player made a viewer cannot restore the deleted page or take it from '
      'Recently deleted: nothing is sent, the stroke stays unsent, and each '
      'says they can only view', () async {
    final deleted = await deletedPageWhenTheRole(turnsTo: 'viewer');
    final session =
        deleted.container.read(strategyPageSessionProvider.notifier);

    final fromDialog = await session.restoreDeletedPage();
    final fromTrash = await session.restorePageFromTrash(deleted.one.publicId);
    await _settle();

    expect(fromDialog, isA<RestoreViewOnly>());
    expect(fromTrash, DeletedPageRestore.toldWhy);
    expect(deleted.told, [isA<PageRestoreViewOnlyFace>()]);
    expectNothingRestored(deleted);
  });

  test(
      'a player whose access was removed cannot restore the deleted page or '
      'take it from Recently deleted: nothing is sent, and each says they no '
      'longer have access', () async {
    final deleted =
        await deletedPageWhenTheRole(turnsTo: 'editor', accessLost: true);
    final session =
        deleted.container.read(strategyPageSessionProvider.notifier);

    final fromDialog = await session.restoreDeletedPage();
    final fromTrash = await session.restorePageFromTrash(deleted.one.publicId);
    await _settle();

    expect(fromDialog, isA<RestoreAccessLost>());
    expect(fromTrash, DeletedPageRestore.toldWhy);
    expect(deleted.told, [isA<PageRestoreAccessLostFace>()]);
    expectNothingRestored(deleted);
  });

  test(
      'an editor whose role is not known yet restores the deleted page as '
      'before: the restore goes to the server, which decides', () async {
    final deleted = await deletedPageWhenTheRole();
    final session =
        deleted.container.read(strategyPageSessionProvider.notifier);

    final outcome = await session.restoreDeletedPage();
    await _settle();

    expect(outcome, isNot(isA<RestoreViewOnly>()));
    expect(outcome, isNot(isA<RestoreAccessLost>()));
    expect(deleted.repository.restoredPageIds, [deleted.one.publicId]);
    expect(deleted.told, isEmpty);
  });

  test('a restore that fails changes nothing and can be tried again', () async {
    late _FakeRemoteEditorNotifier server;
    late RemotePage pageOne;
    late RemotePage pageTwo;
    var offline = true;
    final repository = _RestoringRepository((_) {
      if (offline) throw StateError('Cloud connection is offline.');
      serverRestoresPageOne(server, pageOne, pageTwo);
    });
    final (:container, :remote, :queue, :one, :two, :strokeId) =
        await strokeOnDeletedPage(repository: repository);
    (server, pageOne, pageTwo) = (remote, one, two);

    final failed = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();

    expect(failed, isA<RestoreFailed>());
    expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
        one.publicId);
    expect(
        container.read(drawingProvider).elements.map((d) => d.id), [strokeId]);
    expect(strokeIsQueued(container, one.publicId, strokeId), isFalse);
    expect(queue.restoredPageRetries, isEmpty);

    offline = false;
    final restored = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();
    await _settle();
    expect(restored, isA<PageBack>());
    expect(strokeIsQueued(container, one.publicId, strokeId), isTrue);
  });

  test('a restored page that cannot be read yet keeps the notice', () async {
    // The server restores it, but the read that follows still lacks it.
    final repository = _RestoringRepository((_) {});
    final (:container, :queue, :one, :strokeId, remote: _, two: _) =
        await strokeOnDeletedPage(repository: repository);

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();

    expect(outcome, isA<RestoreFailed>());
    expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
        one.publicId);
    expect(strokeIsQueued(container, one.publicId, strokeId), isFalse);
    expect(queue.restoredPageRetries, isEmpty);
  });

  test(
      'a change still on its way when the page is restored is answered '
      'before refused changes are sent again', () async {
    late _FakeRemoteEditorNotifier server;
    late RemotePage pageOne;
    late RemotePage pageTwo;
    final repository = _RestoringRepository(
        (_) => serverRestoresPageOne(server, pageOne, pageTwo));
    final (:container, :remote, :queue, :one, :two, strokeId: _) =
        await strokeOnDeletedPage(repository: repository);
    (server, pageOne, pageTwo) = (remote, one, two);
    queue.holdInFlight(
      EntitySyncKey.element(one.publicId, 'sent'),
      ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: one.publicId,
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );
    Future<void>.delayed(
        const Duration(milliseconds: 10), () => queue.clearInFlight());

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();

    expect(outcome, isA<PageBack>());
    expect(queue.restoredPageRetries,
        [(pageId: one.publicId, inFlight: false, refused: false)]);
  });

  /// Page two on screen; page one, deleted earlier, is in the server's
  /// trash.
  Future<
      ({
        ProviderContainer container,
        _FakeStrategyOpQueueNotifier queue,
      })> pageInTrash(_RestoringRepository repository) async {
    final one = _page('page-1', 0, name: 'A exec');
    final two = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [two],
          activePage: _pageSnapshot(two, text: 'two'),
          themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        ),
        pageCatalog: {two.publicId: _pageSnapshot(two, text: 'two')});
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(
      remote: remote,
      queue: queue,
      repository: repository,
    );
    container.read(strategyPageSessionProvider.notifier).pageWorkSettleTimeout =
        const Duration(milliseconds: 100);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
    expect(one.publicId, 'page-1');
    return (container: container, queue: queue);
  }

  test(
      'restoring from Recently deleted sends again what the server refused '
      'while the page was in the trash, once its sends have answered',
      () async {
    final repository = _RestoringRepository((_) {});
    final (:container, :queue) = await pageInTrash(repository);
    queue.holdInFlight(
      const EntitySyncKey.element('page-1', 'sent'),
      const ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: 'page-1',
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );
    Future<void>.delayed(
        const Duration(milliseconds: 10), () => queue.clearInFlight());

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restorePageFromTrash('page-1');

    expect(outcome, DeletedPageRestore.restored);
    expect(repository.restoredPageIds, ['page-1']);
    // Once its sends answered, and again once nothing of it is queued.
    expect(queue.restoredPageRetries, [
      (pageId: 'page-1', inFlight: false, refused: false),
      (pageId: 'page-1', inFlight: false, refused: false),
    ]);
    // The page on screen stays; the restored one comes back in the list.
    expect(container.read(strategyPageSessionProvider).activePageId, 'page-2');
  });

  test(
      'a send whose answer was lost, refused on replay after a restore from '
      'Recently deleted, is sent again', () async {
    final repository = _RestoringRepository((_) {});
    final (:container, :queue) = await pageInTrash(repository);
    // Sent while the page was in the trash; the server refused it, but the
    // answer was lost, so it waits to be replayed under its own op id.
    const lost = EntitySyncKey.element('page-1', 'lost');
    await queue.syncDesiredGenericOp(
      strategyPublicId: 'cloud-strategy',
      entityKey: lost,
      desiredOp: const ElementDeleteOp(
        opId: 'lost-op',
        pagePublicId: 'page-1',
        elementPublicId: 'lost',
        expectedElementRevision: 1,
      ),
    );
    // The replay brings back the refusal the server recorded.
    Future<void>.delayed(const Duration(milliseconds: 10), () {
      final replayed = queue.state.queuedByEntityKey[lost]!;
      queue.state = queue.state.copyWith(
        queuedByEntityKey: {...queue.state.queuedByEntityKey}..remove(lost),
        attentionByEntityKey: {lost: replayed},
      );
    });

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restorePageFromTrash('page-1');

    expect(outcome, DeletedPageRestore.restored);
    expect(queue.restoredPageRetries, [
      (pageId: 'page-1', inFlight: false, refused: false),
      (pageId: 'page-1', inFlight: false, refused: true),
    ]);
  });

  test(
      'a page restored from Recently deleted whose sends never answer is '
      'restored, its refusals left to Keep mine', () async {
    final repository = _RestoringRepository((_) {});
    final (:container, :queue) = await pageInTrash(repository);
    queue.holdInFlight(
      const EntitySyncKey.element('page-1', 'sent'),
      const ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: 'page-1',
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restorePageFromTrash('page-1');

    expect(outcome, DeletedPageRestore.restored);
    expect(queue.restoredPageRetries, isEmpty);
  });

  test(
      'restoring from Recently deleted says when the page is gone, and when '
      'it failed', () async {
    var gone = true;
    final repository = _RestoringRepository((_) {
      if (gone) {
        throw const ConvexFunctionException(
          code: ConvexErrorCode.notFound,
          rawCode: 'NOT_FOUND',
          message: 'Page not found: page-1',
        );
      }
      throw StateError('Cloud connection is offline.');
    });
    final (:container, :queue) = await pageInTrash(repository);
    final session = container.read(strategyPageSessionProvider.notifier);

    expect(
        await session.restorePageFromTrash('page-1'), DeletedPageRestore.gone);
    gone = false;
    expect(await session.restorePageFromTrash('page-1'),
        DeletedPageRestore.failed);
    expect(queue.restoredPageRetries, isEmpty);
  });

  test('a restore whose earlier sends never answer keeps the notice', () async {
    late _FakeRemoteEditorNotifier server;
    late RemotePage pageOne;
    late RemotePage pageTwo;
    final repository = _RestoringRepository(
        (_) => serverRestoresPageOne(server, pageOne, pageTwo));
    final (:container, :remote, :queue, :one, :two, strokeId: _) =
        await strokeOnDeletedPage(repository: repository);
    (server, pageOne, pageTwo) = (remote, one, two);
    // Sent before the delete landed; its refusal may still be on its way.
    queue.holdInFlight(
      EntitySyncKey.element(one.publicId, 'sent'),
      ElementDeleteOp(
        opId: 'sent-op',
        pagePublicId: one.publicId,
        elementPublicId: 'sent',
        expectedElementRevision: 1,
      ),
    );

    final outcome = await container
        .read(strategyPageSessionProvider.notifier)
        .restoreDeletedPage();

    expect(outcome, isA<RestoreFailed>());
    expect(queue.restoredPageRetries, isEmpty);
    expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
        one.publicId);
  });

  test('discarding once the page is back shows its server copy', () async {
    final (:container, :remote, :one, :two, queue: _, strokeId: _) =
        await strokeOnDeletedPage();
    // Restored meanwhile: by this device's restore whose read then failed,
    // or by a teammate.
    serverRestoresPageOne(remote, one, two);

    final left = await container
        .read(strategyPageSessionProvider.notifier)
        .leaveDeletedPage();
    await _settle();

    expect(left, isTrue);
    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, one.publicId);
    expect(container.read(drawingProvider).elements, isEmpty);
    expect(container.read(textProvider).single.text, 'one');
  });

  // How the server answers this device's delete: applied at once; on a
  // replay after its first answer was lost, before the restore; or only
  // after the teammate's second delete, applied (published late) or on the
  // replay.
  for (final answer in [
    'applied',
    'replayed',
    'applied last',
    'replayed last',
  ]) {
    test(
        "a page this device deleted, restored, then deleted by a teammate "
        'still tells the user (delete $answer)', () async {
      final one = _page('page-1', 0, name: 'A exec');
      final two = _page('page-2', 1);
      final loadedOne = _pageSnapshot(
        one,
        settings: StrategySettings().toJson(),
        elements: const [],
      );
      final loadedTwo = _pageSnapshot(
        two,
        settings: StrategySettings().toJson(),
        elements: const [],
      );
      RemoteEditorSnapshot shell(
        List<RemotePage> pages,
        RemotePageSnapshot on, {
        int revision = 1,
      }) =>
          _editorSnapshot(
            pages: pages,
            activePage: on,
            shellRevision: revision,
            themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
          );
      final remote = _FakeRemoteEditorNotifier(shell([one, two], loadedOne),
          pageCatalog: {one.publicId: loadedOne, two.publicId: loadedTwo});
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      final session = container.read(strategyPageSessionProvider.notifier);
      await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true,
      );

      await queue.syncDesiredGenericOp(
        strategyPublicId: 'cloud-strategy',
        entityKey: EntitySyncKey.pageDescriptor(one.publicId),
        desiredOp: PageDeleteOp(
          opId: 'delete-one',
          pagePublicId: one.publicId,
          expectedStrategyRevision: 1,
        ),
      );
      // A delete whose first answer was lost is answered on replay with a
      // no-op at the strategy's revision by then.
      if (answer == 'applied') {
        queue.ackQueued(ack: (opId) => AppliedOpAck(opId: opId, revision: 2));
      } else if (answer == 'replayed') {
        queue.ackQueued(
            ack: (opId) => NoopOpAck(opId: opId, currentRevision: 3));
      }
      remote.setSnapshot(shell([two], loadedTwo, revision: 2));
      await _settle();
      await _settle();
      // With its delete unanswered, the canvas waits on page one; otherwise
      // it moves on, and comes back once a teammate restores the page.
      final waiting = answer.endsWith('last');
      expect(container.read(strategyPageSessionProvider).activePageId,
          waiting ? one.publicId : two.publicId);
      remote.setSnapshot(shell([one, two], loadedTwo, revision: 3));
      await _settle();
      if (!waiting) await session.setActivePage(one.publicId);
      await _settle();
      expect(container.read(strategyPageSessionProvider).activePageId,
          one.publicId);

      // A teammate deletes it mid-stroke.
      container.read(editorPointersProvider.notifier)
        ..markCanvas(1)
        ..down(1);
      container.read(drawingProvider.notifier).startFreeDrawing(
          const Offset(10, 20),
          CoordinateSystem.instance,
          Colors.white,
          2,
          false,
          false,
          false,
          TraversalSpeedProfile.values.first);
      remote.setSnapshot(shell([two], loadedTwo, revision: 4));
      await _settle();
      container
          .read(drawingProvider.notifier)
          .finishFreeDrawing(const Offset(40, 50), CoordinateSystem.instance);
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      final stroke = container.read(drawingProvider).elements.single.id;
      if (waiting) {
        queue.ackQueued(
          ack: (opId) => answer == 'applied last'
              ? AppliedOpAck(opId: opId, revision: 2)
              : NoopOpAck(opId: opId, currentRevision: 4),
        );
        await _settle();
      }

      expect(container.read(strategyPageSessionProvider).deletedPage?.pageId,
          one.publicId);
      await session.setActivePage(two.publicId);
      expect(container.read(strategyPageSessionProvider).activePageId,
          one.publicId);
      expect(
          container.read(drawingProvider).elements.map((d) => d.id), [stroke]);
    });
  }

  test('a deleted page with nothing unsent gives way to one that exists',
      () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    // Page one as this client writes it, so loading it changes nothing.
    final loadedOne = _pageSnapshot(
      one,
      settings: StrategySettings().toJson(),
      elements: const [],
    );
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [one, two],
          activePage: loadedOne,
          themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
        ),
        pageCatalog: {
          one.publicId: loadedOne,
          two.publicId: _pageSnapshot(two, text: 'two'),
        });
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
    container.read(editorPointersProvider.notifier)
      ..markCanvas(1)
      ..down(1);
    remote.setSnapshot(_editorSnapshot(
      pages: [two],
      activePage: _pageSnapshot(two, text: 'two'),
      themeProfileId: MapThemeProfilesProvider.immutableDefaultProfileId,
    ));
    await _settle();
    // An edit that changed nothing still marks the page unsaved.
    await container.read(strategyProvider.notifier).notifyCloudMutation();
    container.read(editorPointersProvider.notifier).release(1);
    await _settle();
    await _settle();

    final session = container.read(strategyPageSessionProvider);
    expect(session.deletedPage, isNull);
    expect(session.activePageId, two.publicId);
    expect(container.read(textProvider).single.text, 'two');
    expect(container.read(strategySaveStateProvider).isDirty, isFalse);
  });

  test('an edit to a held lineup is checked against the version the user saw',
      () async {
    final page = _page('page-1', 0);
    final row = _lineup(page.publicId, 'a');
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before', lineups: [row]),
    ));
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
    container.read(editorPointersProvider.notifier)
      ..holdEntity(1, 'a')
      ..down(1);
    // A teammate's notes edit to the same lineup lands mid-drag.
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage:
          _pageSnapshot(page, text: 'after', contentRevision: 2, lineups: [
        _editedLineup(row, (link) => link['notes'] = 'teammate notes'),
      ]),
    ));
    await _settle();
    expect(container.read(textProvider).single.text, 'after');
    expect(container.read(lineUpProvider).links.single.notes, 'remote lineup');
    container
        .read(lineUpProvider.notifier)
        .updateOriginAgentPosition('a', const Offset(400, 400));
    final ops = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId))!;
    final op = ops[_lineupKey(page.publicId, 'a')];
    // Revision 1, not the teammate's 2: the server refuses it as a conflict
    // instead of the move silently overwriting their notes.
    expect(op, isA<LineupPatchOp>());
    expect(op!.expectedRevision, 1);
    await _settle();
  });

  group('stacking order across merges', () {
    final page = _page('page-1', 0);
    RemoteElement text(String id, int sortIndex,
            {int revision = 1, bool deleted = false}) =>
        _textElement(page.publicId, id, id,
            sortIndex: sortIndex,
            revision: revision,
            deleted: deleted,
            worldSized: true);
    RemoteEditorSnapshot snapshot(List<RemoteElement> elements,
            {int contentRevision = 1}) =>
        _editorSnapshot(
          pages: [page],
          activePage: _pageSnapshot(page,
              contentRevision: contentRevision, elements: elements),
        );

    Future<ProviderContainer> open(_FakeRemoteEditorNotifier remote) async {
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
      return container;
    }

    Map<String?, StrategyOp> elementOps(ProviderContainer container) {
      final ops = container
          .read(activePageLiveSyncProvider.notifier)
          .syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId))!;
      return {
        for (final entry in ops.entries)
          if (entry.key.kind == EntitySyncKeyKind.element)
            entry.key.entityId: entry.value,
      };
    }

    test('an acked edit the canvas never showed is still taken', () async {
      final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      expect(container.read(textProvider).single.text, 'a');
      // A patch restored from the outbox lands after the page was drawn.
      final landed = _textElement(page.publicId, 'a', 'restored',
          revision: 2, worldSized: true);
      final op = ElementPatchOp(
        opId: 'restored-patch',
        pagePublicId: page.publicId,
        elementPublicId: 'a',
        expectedElementRevision: 1,
        payload: landed.payload,
        sortIndex: 0,
      );
      remote.setSnapshot(snapshot([landed], contentRevision: 2));
      final ack = AckedEntityIntent(
        entityKey: EntitySyncKey.element(page.publicId, 'a'),
        op: op,
        ack: const AppliedOpAck(opId: 'restored-patch', revision: 2),
      );
      queue.state = queue.state.copyWith(
        lastAcks: [ack.ack],
        lastAckBatch: [ack],
      );
      await _settle();
      expect(container.read(textProvider).single.text, 'restored');
      expect(elementOps(container), isEmpty);
      await _settle();
    });

    Future<(ProviderContainer, _FakeStrategyOpQueueNotifier)> openWithQueue(
        _FakeRemoteEditorNotifier remote) async {
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      return (container, queue);
    }

    void land(_FakeStrategyOpQueueNotifier queue, ElementPatchOp op, int rev) {
      final ack = AckedEntityIntent(
        entityKey: EntitySyncKey.element(page.publicId, op.elementPublicId),
        op: op,
        ack: AppliedOpAck(opId: op.opId, revision: rev),
      );
      queue.state = queue.state.copyWith(
        queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
        lastAcks: [ack.ack],
        lastAckBatch: [ack],
      );
    }

    test('grabbing an item again as its own edit lands is no conflict',
        () async {
      final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
      final (container, queue) = await openWithQueue(remote);
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(200, 200), 'a');
      await _settle();
      final sent = queue
          .state
          .queuedByEntityKey[EntitySyncKey.element(page.publicId, 'a')]!
          .pending
          .op as ElementPatchOp;
      container.read(editorPointersProvider.notifier)
        ..holdEntity(1, 'a')
        ..down(1);
      land(queue, sent, 2);
      container.read(strategySaveStateProvider.notifier).markPersisted();
      remote.setSnapshot(snapshot([
        RemoteElement(
          publicId: 'a',
          strategyPublicId: 'cloud-strategy',
          pagePublicId: page.publicId,
          elementType: 'text',
          payload: sent.payload!,
          sortIndex: 0,
          revision: 2,
          deleted: false,
        ),
      ], contentRevision: 2));
      await _settle();
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'a');
      expect(elementOps(container)['a']!.expectedRevision, 2);
      await _settle();
    });

    test('typing into an item before its own move lands is no conflict',
        () async {
      final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
      final (container, queue) = await openWithQueue(remote);
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(200, 200), 'a');
      await _settle();
      final sent = queue
          .state
          .queuedByEntityKey[EntitySyncKey.element(page.publicId, 'a')]!
          .pending
          .op as ElementPatchOp;
      container.read(textDraftProvider.notifier).setDraft('a', 'typing');
      land(queue, sent, 2);
      container.read(strategySaveStateProvider.notifier).markPersisted();
      remote.setSnapshot(snapshot([
        RemoteElement(
          publicId: 'a',
          strategyPublicId: 'cloud-strategy',
          pagePublicId: page.publicId,
          elementType: 'text',
          payload: sent.payload!,
          sortIndex: 0,
          revision: 2,
          deleted: false,
        ),
      ], contentRevision: 2));
      await _settle();
      container.read(textDraftProvider.notifier).commitDraft('a');
      await _settle();
      // Against the user's own move (revision 2), not the version before it.
      expect(elementOps(container)['a']!.expectedRevision, 2);
      await _settle();
    });

    test('typing into an item whose move the live read shows before its ack',
        () async {
      final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
      final (container, queue) = await openWithQueue(remote);
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(200, 200), 'a');
      await _settle();
      final sent = queue
          .state
          .queuedByEntityKey[EntitySyncKey.element(page.publicId, 'a')]!
          .pending
          .op as ElementPatchOp;
      container.read(textDraftProvider.notifier).setDraft('a', 'typing');
      remote.setSnapshot(snapshot([
        RemoteElement(
          publicId: 'a',
          strategyPublicId: 'cloud-strategy',
          pagePublicId: page.publicId,
          elementType: 'text',
          payload: sent.payload!,
          sortIndex: 0,
          revision: 2,
          deleted: false,
        ),
      ], contentRevision: 2));
      // The waiting reload starts as the queue empties, before the session
      // hears the ack.
      land(queue, sent, 2);
      await _settle();
      container.read(textDraftProvider.notifier).commitDraft('a');
      await _settle();
      expect(elementOps(container)['a']!.expectedRevision, 2);
      await _settle();
    });

    group('an edit recovered from the outbox', () {
      final key = EntitySyncKey.element(page.publicId, 'a');
      final landed = _textElement(page.publicId, 'a', 'recovered',
          revision: 2, worldSized: true);
      final recovered = ElementPatchOp(
        opId: 'recovered-edit',
        pagePublicId: page.publicId,
        elementPublicId: 'a',
        expectedElementRevision: 1,
        payload: landed.payload,
        sortIndex: 0,
      );

      /// Opens the page while [recovered] waits in the outbox, as after a
      /// restart: queued, or already sent if [inFlight].
      Future<(ProviderContainer, _FakeStrategyOpQueueNotifier)> openRecovering(
        _FakeRemoteEditorNotifier remote, {
        bool inFlight = false,
      }) async {
        final queue = _FakeStrategyOpQueueNotifier();
        final container = await _cloudContainer(remote: remote, queue: queue);
        if (inFlight) {
          queue.holdInFlight(key, recovered);
        } else {
          queue.state = queue.state.copyWith(queuedByEntityKey: {
            key: QueuedEntityIntent(
              entityKey: key,
              pending: PendingOp(op: recovered, clientId: 'test-client'),
            ),
          });
        }
        await container
            .read(strategyPageSessionProvider.notifier)
            .initializeForStrategy(
              strategyId: 'cloud-strategy',
              source: StrategySource.cloud,
              selectFirstPageIfNeeded: true,
            );
        return (container, queue);
      }

      void landRecovered(_FakeStrategyOpQueueNotifier queue) {
        final ack = AckedEntityIntent(
          entityKey: key,
          op: recovered,
          ack: const AppliedOpAck(opId: 'recovered-edit', revision: 2),
          restored: true,
        );
        queue.state = queue.state.copyWith(
          queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
          inFlightByEntityKey: const <EntitySyncKey, InFlightEntityIntent>{},
          lastAcks: [ack.ack],
          lastAckBatch: [ack],
        );
      }

      test('opening the page draws it, and sends nothing over it', () async {
        final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
        final (container, queue) = await openRecovering(remote);
        expect(container.read(textProvider).single.text, 'recovered');
        await container.read(strategyProvider.notifier).forceSaveNow(
              'cloud-strategy',
            );
        await _settle();
        expect(queue.state.queuedByEntityKey[key]?.pending.op.opId,
            'recovered-edit');
      });

      for (final ackFirst in [false, true]) {
        test(
            'a drop on it after it lands goes against what landed '
            '(${ackFirst ? 'ack' : 'live read'} first)', () async {
          final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
          final (container, queue) = await openRecovering(remote);
          expect(container.read(textProvider).single.text, 'recovered');
          container.read(editorPointersProvider.notifier)
            ..holdEntity(1, 'a')
            ..down(1);
          if (ackFirst) landRecovered(queue);
          remote.setSnapshot(snapshot([landed], contentRevision: 2));
          if (!ackFirst) landRecovered(queue);
          await _settle();
          // Nothing re-sends the version on screen over the recovered edit.
          expect(queue.state.queuedByEntityKey[key], isNull);
          expect(container.read(textProvider).single.text, 'recovered');
          // The user saw the recovered edit all along, which is what landed.
          container
              .read(textProvider.notifier)
              .updatePosition(const Offset(300, 300), 'a');
          expect(elementOps(container)['a']!.expectedRevision, 2);
          await _settle();
        });
      }

      test(
          'an edit after it lands, before the page reloads, goes against '
          'what landed', () async {
        final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
        final (container, queue) = await openRecovering(remote);
        // The live read has not caught up with the landed edit yet.
        landRecovered(queue);
        await _settle();
        expect(queue.state.queuedByEntityKey[key], isNull);
        expect(container.read(textProvider).single.text, 'recovered');
        container
            .read(textProvider.notifier)
            .updatePosition(const Offset(300, 300), 'a');
        expect(elementOps(container)['a']!.expectedRevision, 2);
        await _settle();
      });

      test('landing with nothing held is taken from the next read', () async {
        final remote = _FakeRemoteEditorNotifier(snapshot([text('a', 0)]));
        final (container, queue) = await openRecovering(remote);
        landRecovered(queue);
        remote.setSnapshot(snapshot([landed], contentRevision: 2));
        await _settle();
        expect(container.read(textProvider).single.text, 'recovered');
        expect(elementOps(container), isEmpty);
        await _settle();
      });

      test('while it is in flight, other edits leave it as it is', () async {
        final remote =
            _FakeRemoteEditorNotifier(snapshot([text('a', 0), text('b', 1)]));
        final (container, queue) = await openRecovering(remote, inFlight: true);
        container
            .read(textProvider.notifier)
            .updatePosition(const Offset(300, 300), 'b');
        expect(elementOps(container)['a']?.opId, 'recovered-edit');
        // The server applied it; its answer is still on the way.
        remote
            .setSnapshot(snapshot([landed, text('b', 1)], contentRevision: 2));
        await _settle();
        container
            .read(textProvider.notifier)
            .updatePosition(const Offset(320, 320), 'b');
        expect(elementOps(container)['a']?.opId, 'recovered-edit');
        await _settle();
      });
    });

    test('moving past an element with the same sortIndex is sent', () async {
      final container = await open(
          _FakeRemoteEditorNotifier(snapshot([text('a', 3), text('b', 3)])));
      expect(elementOps(container), isEmpty);
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'a');
      final ops = elementOps(container);
      expect(ops.keys, ['a']);
      expect((ops['a']! as ElementPatchOp).sortIndex, 4);
      await _settle();
    });

    test('a teammate restacking a held item re-sends nothing else', () async {
      final remote =
          _FakeRemoteEditorNotifier(snapshot([text('a', 0), text('b', 1)]));
      final container = await open(remote);
      container.read(textDraftProvider.notifier).setDraft('a', 'typing');
      remote.setSnapshot(snapshot(
          [text('b', 1), text('a', 2, revision: 2), text('c', 3)],
          contentRevision: 2));
      await _settle();
      expect(container.read(textProvider).map((t) => t.id), ['b', 'a', 'c']);
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'b');
      final ops = elementOps(container);
      // The user's move, and the open draft on 'a' (the user's words): sent
      // from the revision they saw, naming only its text, so the
      // teammate's restacking stands; it carries the server's place without
      // naming it. 'c' is not re-sent.
      expect(ops.keys.toSet(), {'b', 'a'});
      expect(ops['a']!.expectedRevision, 1);
      expect(ops['a']!.merge?.fields, ['text']);
      expect((ops['a']! as ElementPatchOp).sortIndex, 2);
      await _settle();
    });

    test('a held item the server deleted re-sends nothing else', () async {
      final remote = _FakeRemoteEditorNotifier(snapshot(
          [text('mover', 0), text('a', 1), text('held', 2), text('b', 3)]));
      final container = await open(remote);
      container.read(editorPointersProvider.notifier)
        ..holdEntity(1, 'held')
        ..down(1);
      remote.setSnapshot(snapshot([
        text('mover', 0),
        text('held', 2, revision: 2, deleted: true),
        text('b', 3),
        text('a', 4, revision: 2),
      ], contentRevision: 2));
      await _settle();
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(400, 400), 'mover');
      expect(elementOps(container).keys, ['mover']);
      await _settle();
    });
  });

  group('holding an item while a teammate edits the page', () {
    RemotePageSnapshot texts(
      RemotePage page,
      Map<String, (String, int)> byId, {
      required int contentRevision,
    }) =>
        _pageSnapshot(
          page,
          contentRevision: contentRevision,
          elements: [
            for (final (index, entry) in byId.entries.indexed)
              _textElement(page.publicId, entry.key, entry.value.$1,
                  revision: entry.value.$2, sortIndex: index, worldSized: true),
          ],
        );

    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        open() async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: texts(
            page, {'held': ('held v1', 1), 'other': ('other v1', 1)},
            contentRevision: 1),
      ));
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
      // The app-wide scope sees the press last, after the item's layer.
      container.read(editorPointersProvider.notifier)
        ..holdEntity(1, 'held')
        ..down(1);
      return (container, remote, page);
    }

    String textOf(ProviderContainer container, String id) =>
        container.read(textProvider).firstWhere((text) => text.id == id).text;

    test('only the held item waits; it updates on release', () async {
      final (container, remote, page) = await open();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: texts(
            page, {'held': ('held v2', 2), 'other': ('other v2', 2)},
            contentRevision: 2),
      ));
      await _settle();
      expect(textOf(container, 'other'), 'other v2');
      expect(textOf(container, 'held'), 'held v1');

      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      expect(textOf(container, 'held'), 'held v2');
      expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    });

    test('an edit committed to it is checked against the version the user saw',
        () async {
      final (container, remote, page) = await open();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: texts(
            page, {'held': ('held v2', 2), 'other': ('other v1', 1)},
            contentRevision: 2),
      ));
      await _settle();
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'held');
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();

      final sent = container
          .read(strategyOpQueueProvider)
          .pending
          .singleWhere((item) => item.op.entityPublicId == 'held');
      // Revision 1, not the teammate's 2: the server rejects it as a
      // conflict instead of the move silently overwriting their edit.
      expect(sent.op.expectedRevision, 1);
    });

    void teammateMakesHeldUnreadable(
      _FakeRemoteEditorNotifier remote,
      RemotePage page,
    ) =>
        remote.setSnapshot(_editorSnapshot(
          pages: [page],
          activePage: _pageSnapshot(
            page,
            contentRevision: 2,
            elements: [
              RemoteElement(
                publicId: 'held',
                strategyPublicId: 'cloud-strategy',
                pagePublicId: page.publicId,
                elementType: 'text',
                payload: cloudElementPayload(kind: 'text', data: {
                  'id': 'held',
                  'elementType': 'text',
                  'size': 'from a newer build',
                }),
                sortIndex: 0,
                revision: 2,
                deleted: false,
              ),
              _textElement(page.publicId, 'other', 'other v1',
                  sortIndex: 1, worldSized: true),
            ],
          ),
        ));

    StrategyOp sentFor(ProviderContainer container, String id) => container
        .read(strategyOpQueueProvider)
        .pending
        .singleWhere((item) => item.op.entityPublicId == id)
        .op;

    test(
        'an edit committed to it is sent when a teammate made it unreadable '
        'here', () async {
      final (container, remote, page) = await open();
      teammateMakesHeldUnreadable(remote, page);
      await _settle();
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'held');
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();

      final sent = sentFor(container, 'held');
      expect(sent, isA<ElementPatchOp>());
      expect(sent.expectedRevision, 1);
      expect(
        cloudPayloadData(sent.payload)['position'],
        {'dx': 300.0, 'dy': 300.0},
      );
    });

    test(
        'let go untouched after a teammate made it unreadable here, it is '
        'kept unshown and no element op is sent', () async {
      final (container, remote, page) = await open();
      teammateMakesHeldUnreadable(remote, page);
      await _settle();
      expect(textOf(container, 'held'), 'held v1');

      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      await container
          .read(strategyPageSessionProvider.notifier)
          .handOverForSyncStatus();

      expect(container.read(textProvider).map((text) => text.id), ['other']);
      expect(
        container
            .read(unshownCloudContentProvider)
            .elements
            .map((element) => element.publicId),
        ['held'],
      );
      expect(
        [
          for (final item in container.read(strategyOpQueueProvider).pending)
            if (item.op.entityType == StrategyOpEntityType.element)
              '${item.op.runtimeType} ${item.op.entityPublicId}',
        ],
        isEmpty,
      );
    });

    test(
        'deleting it is sent when a teammate made it unreadable here, '
        'checked against the version the user saw', () async {
      final (container, remote, page) = await open();
      teammateMakesHeldUnreadable(remote, page);
      await _settle();
      container.read(textProvider.notifier).removeText('held');
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();

      final sent = sentFor(container, 'held');
      expect(sent, isA<ElementDeleteOp>());
      expect(sent.expectedRevision, 1);
    });

    test('a teammate deleting it leaves it under the pointer until release',
        () async {
      final (container, remote, page) = await open();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: texts(page, {'other': ('other v1', 1)}, contentRevision: 2),
      ));
      await _settle();
      expect(container.read(textProvider).map((text) => text.id),
          containsAll(['held', 'other']));

      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      expect(container.read(textProvider).map((text) => text.id), ['other']);
      expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    });

    test('a teammate deleting an item re-sends no other item', () async {
      final (container, remote, page) = await open();
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        // The server keeps 'other' at sortIndex 1; it never renumbers.
        activePage: _pageSnapshot(page, contentRevision: 2, elements: [
          _textElement(page.publicId, 'other', 'other v1',
              sortIndex: 1, worldSized: true),
        ]),
      ));
      await _settle();
      final ops = container
          .read(activePageLiveSyncProvider.notifier)
          .syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId))!;
      expect(
          ops.keys
              .where((key) => key.kind == EntitySyncKeyKind.element)
              .map((key) => key.entityId),
          isEmpty);
      await _settle();
    });

    test('moving an item brings it forward and sends only its sortIndex',
        () async {
      final (container, remote, page) = await open();
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      // A move re-appends the item: it now stacks above 'other'.
      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'held');
      final ops = container
          .read(activePageLiveSyncProvider.notifier)
          .syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId))!;
      final elementOps = {
        for (final entry in ops.entries)
          if (entry.key.kind == EntitySyncKeyKind.element)
            entry.key.entityId: entry.value,
      };
      expect(elementOps.keys, ['held']);
      expect((elementOps['held']! as ElementPatchOp).sortIndex, 2);
      await _settle();

      // The move lands and comes back: it stays on top.
      final queue = container.read(strategyOpQueueProvider.notifier)
          as _FakeStrategyOpQueueNotifier;
      queue.state = queue.state.copyWith(
          queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{});
      container.read(strategySaveStateProvider.notifier).markPersisted();
      final moved =
          container.read(textProvider).firstWhere((text) => text.id == 'held');
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, contentRevision: 2, elements: [
          _textElement(page.publicId, 'other', 'other v1',
              sortIndex: 1, worldSized: true),
          RemoteElement(
            publicId: 'held',
            strategyPublicId: 'cloud-strategy',
            pagePublicId: page.publicId,
            elementType: 'text',
            payload: cloudElementPayload(
                kind: 'text', data: {...moved.toJson(), 'elementType': 'text'}),
            sortIndex: 2,
            revision: 2,
            deleted: false,
          ),
        ]),
      ));
      await _settle();
      expect(container.read(textProvider).map((text) => text.id),
          ['other', 'held']);
    });

    test('an open text draft holds its text the same way', () async {
      final (container, remote, page) = await open();
      container.read(editorPointersProvider.notifier).release(1);
      await _settle();
      container.read(textDraftProvider.notifier).setDraft('held', 'typing');
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: texts(
            page, {'held': ('held v2', 2), 'other': ('other v2', 2)},
            contentRevision: 2),
      ));
      await _settle();
      expect(textOf(container, 'other'), 'other v2');
      expect(textOf(container, 'held'), 'held v1');
      expect(container.read(textDraftProvider)['held'], 'typing');

      container.read(textDraftProvider.notifier).clearDraft('held');
      await _settle();
      expect(textOf(container, 'held'), 'held v2');
    });
  });

  group('holding a lineup spot while a teammate edits the page', () {
    const moved = Offset(500, 500);

    /// Lineup `link-a` from origin `a` and lineup `link-a2` from the same
    /// origin, one group, and lineup `link-b` on spots of its own, its own
    /// group; each origin at [at]. With [teammateLineup], a teammate's
    /// lineup `link-c` from origin `a` has joined `a`'s group.
    List<RemoteLineup> lineups(
      RemotePage page, {
      Offset at = const Offset(10, 20),
      int revision = 1,
      String notes = 'remote lineup',
      bool teammateLineup = false,
    }) =>
        [
          _groupRow(
            page.publicId,
            'link-a',
            origins: [_originJson('a', at)],
            landings: [
              _landingJson('landing-a'),
              _landingJson('landing-a2', const Offset(60, 60)),
              if (teammateLineup)
                _landingJson('landing-c', const Offset(90, 90)),
            ],
            links: [
              _linkJson('link-a',
                  originId: 'a', landingId: 'landing-a', notes: notes),
              _linkJson('link-a2',
                  originId: 'a', landingId: 'landing-a2', notes: notes),
              if (teammateLineup)
                _linkJson('link-c', originId: 'a', landingId: 'landing-c'),
            ],
            revision: revision,
          ),
          _groupRow(
            page.publicId,
            'link-b',
            origins: [_originJson('b', at)],
            landings: [_landingJson('landing-b')],
            links: [
              _linkJson('link-b',
                  originId: 'b', landingId: 'landing-b', notes: notes),
            ],
            revision: revision,
            sortIndex: 1,
          ),
        ];

    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        open() async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, text: 'before', lineups: lineups(page)),
      ));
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
      return (container, remote, page);
    }

    Offset originAt(ProviderContainer container, String id) =>
        container.read(lineUpProvider).originById(id)!.agent.position;

    test('dragging a spot holds only its lineup group until release', () async {
      final (container, remote, page) = await open();
      container.read(editorPointersProvider.notifier)
        ..holdEntity(1, 'landing-a')
        ..down(1);

      // A teammate moves every origin, edits every lineup's notes, and adds
      // a lineup to the held lineup's origin, so to its group.
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page,
            text: 'after',
            contentRevision: 2,
            lineups: lineups(page,
                at: moved,
                revision: 2,
                notes: 'teammate notes',
                teammateLineup: true)),
      ));
      await _settle();

      // The dragged landing's lineup waits, and so does every lineup in its
      // group: the group is one row, so it takes one side whole.
      final lineUps = container.read(lineUpProvider);
      expect(container.read(textProvider).single.text, 'after');
      expect(originAt(container, 'a'), const Offset(10, 20));
      expect(lineUps.linkById('link-a')!.notes, 'remote lineup');
      expect(lineUps.linkById('link-a2')!.notes, 'remote lineup');
      expect(lineUps.linkById('link-c'), isNull);
      // The unrelated lineup on the same page takes the change at once.
      expect(originAt(container, 'b'), moved);
      expect(lineUps.linkById('link-b')!.notes, 'teammate notes');

      container.read(editorPointersProvider.notifier).release(1);
      await _settle();

      final released = container.read(lineUpProvider);
      expect(originAt(container, 'a'), moved);
      expect(released.linkById('link-a')!.notes, 'teammate notes');
      expect(released.linkById('link-a2')!.notes, 'teammate notes');
      expect(released.links.map((link) => link.id),
          ['link-a', 'link-a2', 'link-c', 'link-b']);
      expect(released.origins, hasLength(2));
      expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    });

    test('a placement pinned to an origin holds only that origin\'s group',
        () async {
      final (container, remote, page) = await open();
      container.read(lineUpProvider.notifier).startFromOrigin('a');
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page,
            text: 'after',
            contentRevision: 2,
            lineups: lineups(page, at: moved, revision: 2)),
      ));
      await _settle();
      expect(container.read(textProvider).single.text, 'after');
      expect(originAt(container, 'a'), const Offset(10, 20));
      expect(originAt(container, 'b'), moved);
      expect(container.read(lineUpProvider).placement?.pinnedOriginId, 'a');

      container.read(lineUpProvider.notifier).clearPlacement();
      await _settle();
      expect(originAt(container, 'a'), moved);
      expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    });
  });

  for (final startDuringLoad in [false, true]) {
    test(
        'remote hydration waits for pointer, started during load=$startDuringLoad',
        () async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, text: 'before'),
      ));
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
      final pointers = container.read(editorPointersProvider.notifier);
      if (!startDuringLoad) pointers.down(1);
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, text: 'after', contentRevision: 2),
      ));
      if (startDuringLoad) pointers.down(1);
      await _settle();
      expect(container.read(textProvider).single.text, 'before');
      expect(container.read(activePageLiveSyncProvider).hydratedPageId,
          page.publicId);
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, text: 'latest', contentRevision: 3),
      ));
      await _settle();
      expect(container.read(textProvider).single.text, 'before');
      pointers.release(1);
      await _settle();
      expect(container.read(textProvider).single.text, 'latest');
      expect(container.read(strategyOpQueueProvider).pending, isEmpty);
    });
  }

  test('a page switch supersedes a remote reload already in progress',
      () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [one, two],
          activePage: _pageSnapshot(one, text: 'one'),
        ),
        pageCatalog: {
          one.publicId: _pageSnapshot(one, text: 'one'),
          two.publicId: _pageSnapshot(two, text: 'two'),
        });
    final container = await _cloudContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true);
    remote.setSnapshot(_editorSnapshot(
        pages: [one, two],
        activePage: _pageSnapshot(one, text: 'stale', contentRevision: 2)));
    await session.setActivePage(two.publicId);
    await _settle();
    expect(
        container.read(strategyPageSessionProvider).activePageId, two.publicId);
    expect(container.read(textProvider).single.text, 'two');
  });

  test('remote hydration preserves and queues a committed text draft',
      () async {
    final page = _page('page-1', 0);
    final before = _editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
    );
    final remote = _FakeRemoteEditorNotifier(before);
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

    const textId = 'text-page-1';
    container.read(textDraftProvider.notifier).setDraft(textId, 'local-intent');
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage:
          _pageSnapshot(page, text: 'remote-change', contentRevision: 2),
    ));
    await _settle();

    container.read(textDraftProvider.notifier).commitDraft(textId);
    await _settle();

    expect(container.read(textProvider).single.text, 'local-intent');
    expect(container.read(textDraftProvider), isEmpty);
    final pending = container.read(strategyOpQueueProvider).pending;
    expect(pending, isNotEmpty);
    expect(
      pending.any((item) =>
          item.op.entityPublicId == textId &&
          item.op.payload.toString().contains('local-intent')),
      isTrue,
    );
  });

  test('rejected local intent stays visible and requires attention', () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'server-before'),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );

    container.read(textProvider.notifier).commitText(
          'text-page-1',
          'local-losing-intent',
        );
    await _settle();
    final op = container
        .read(strategyOpQueueProvider)
        .pending
        .map((pending) => pending.op)
        .firstWhere((op) => op.entityPublicId == 'text-page-1');

    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        text: 'server-winner',
        contentRevision: 2,
      ),
    ));
    queue.reject(op);
    await _settle();

    expect(container.read(textProvider).single.text, 'local-losing-intent');
    expect(container.read(strategyOpQueueProvider).needsAttention, isTrue);
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      hasLength(1),
    );
    expect(container.read(strategyConflictProvider), hasLength(1));
    expect(container.read(strategyConflictProvider).single.opId, op.opId);
  });

  test(
      'using cloud after a conflict replaces the canvas without resubmitting it',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        elements: [
          _textElement(page.publicId, 'text-page-1', 'server-before',
              worldSized: true),
        ],
      ),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );

    const textId = 'text-page-1';
    const key = EntitySyncKey.element('page-1', textId);
    container.read(textProvider.notifier).commitText(
          textId,
          'local-losing-intent',
        );
    await _settle();
    final rejectedOp = container
        .read(strategyOpQueueProvider)
        .pending
        .map((pending) => pending.op)
        .firstWhere((op) => op.entityPublicId == textId);
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        elements: [
          _textElement(page.publicId, textId, 'server-winner',
              worldSized: true),
        ],
        contentRevision: 2,
      ),
    ));
    queue.reject(rejectedOp);
    await _settle();
    container
        .read(textDraftProvider.notifier)
        .setDraft(textId, 'draft-in-progress');
    container
        .read(textDraftProvider.notifier)
        .setDraft('unrelated-text', 'keep-this-draft');

    final resolved = await container
        .read(strategyPageSessionProvider.notifier)
        .useCloudVersionsForRejected();
    await _settle();

    expect(resolved, isTrue);
    expect(container.read(textProvider).single.text, 'server-winner');
    expect(container.read(textDraftProvider), {
      'unrelated-text': 'keep-this-draft',
    });
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      isNot(contains(key)),
    );
    expect(
      container.read(activePageLiveSyncProvider).overlayByEntityKey,
      isNot(contains(key)),
    );
    expect(
      container
          .read(strategyOpQueueProvider)
          .pending
          .map((pending) => pending.op.entityPublicId),
      isNot(contains(textId)),
    );

    container.read(textDraftProvider.notifier).clearDraft(textId);
    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));
    expect(desired, isNotNull);
    expect(desired, isNot(contains(key)));
    await queue.syncDesiredOpsForPage(
      strategyPublicId: 'cloud-strategy',
      pageId: page.publicId,
      desiredOpsByEntityKey: desired!,
      flushImmediately: false,
    );
    expect(
      container
          .read(strategyOpQueueProvider)
          .pending
          .map((pending) => pending.op.entityPublicId),
      isNot(contains(textId)),
    );
  });

  for (final failDiscard in [false, true]) {
    test('use cloud preserves unrelated edits when discard fails=$failDiscard',
        () async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, elements: [
          _textElement(page.publicId, 'conflicted', 'server-before',
              worldSized: true),
          _textElement(page.publicId, 'unrelated', 'server-original',
              worldSized: true),
        ]),
      ));
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      final session = container.read(strategyPageSessionProvider.notifier);
      queue.failDiscard = failDiscard;
      await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true,
      );
      container
          .read(textProvider.notifier)
          .commitText('conflicted', 'local-loser');
      await _settle();
      final rejected = container
          .read(strategyOpQueueProvider)
          .pending
          .map((p) => p.op)
          .firstWhere((op) => op.entityPublicId == 'conflicted');
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, contentRevision: 2, elements: [
          _textElement(page.publicId, 'conflicted', 'server-winner',
              worldSized: true),
          _textElement(page.publicId, 'unrelated', 'server-original',
              worldSized: true),
        ]),
      ));
      queue.reject(rejected);
      await _settle();
      container
          .read(textProvider.notifier)
          .commitText('unrelated', 'keep-my-edit');
      container.read(mapProvider.notifier).fromHive(MapValue.haven, true);
      container
          .read(strategyThemeProvider.notifier)
          .fromStrategy(profileId: 'local-theme');
      await _settle();
      expect(container.read(strategyOpQueueProvider).queuedByEntityKey,
          contains(const EntitySyncKey.element('page-1', 'unrelated')));
      expect(await session.useCloudVersionsForRejected(), !failDiscard);
      await _settle();
      final canvas = {
        for (final text in container.read(textProvider)) text.id: text.text
      };
      final desired = container
          .read(activePageLiveSyncProvider.notifier)
          .syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: 'page-1',
              canvas: _drawn(container, 'cloud-strategy', 'page-1'))!;
      await queue.syncDesiredOpsForPage(
          strategyPublicId: 'cloud-strategy',
          pageId: 'page-1',
          desiredOpsByEntityKey: desired);
      expect(canvas['unrelated'], 'keep-my-edit');
      expect(
          canvas['conflicted'], failDiscard ? 'local-loser' : 'server-winner');
      expect(container.read(mapProvider).currentMap, MapValue.haven);
      expect(container.read(strategyThemeProvider).profileId, 'local-theme');
      final queued = container.read(strategyOpQueueProvider).queuedByEntityKey;
      expect(
          queued[const EntitySyncKey.element('page-1', 'unrelated')]!
              .pending
              .op
              .payload
              .toString(),
          contains('keep-my-edit'));
      expect(queued,
          isNot(contains(const EntitySyncKey.element('page-1', 'conflicted'))));
    });
  }

  test('using cloud with no remaining attention is a silent no-op', () async {
    final page = _page('page-1', 0);
    final container = await _cloudContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, text: 'remote'),
      )),
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );

    expect(await session.useCloudVersionsForRejected(), isTrue);
  });

  test('failed cloud hydration keeps the rejected work available', () async {
    final page = _page('page-1', 0);
    const textId = 'text-page-1';
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'before'),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    container.read(textProvider.notifier).commitText(textId, 'local-edit');
    await _settle();
    final rejectedOp = container
        .read(strategyOpQueueProvider)
        .pending
        .map((pending) => pending.op)
        .firstWhere((op) => op.entityPublicId == textId);
    final malformedLineup = RemoteLineup(
      publicId: 'bad-lineup',
      strategyPublicId: 'cloud-strategy',
      pagePublicId: page.publicId,
      payload: const {
        'kind': 'lineup',
        'payloadVersion': 1,
        'data': {'id': 'bad-lineup', 'broken': true},
      },
      sortIndex: 0,
      revision: 1,
      deleted: false,
    );
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        elements: [
          _textElement(page.publicId, textId, 'server-winner'),
        ],
        lineups: [malformedLineup],
      ),
    ));
    queue.reject(rejectedOp);
    await _settle();

    await expectLater(
      session.useCloudVersionsForRejected(),
      throwsA(isA<FormatException>()),
    );

    final key = EntitySyncKey.element(page.publicId, textId);
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      contains(key),
    );
    expect(
      container.read(activePageLiveSyncProvider).overlayByEntityKey,
      contains(key),
    );
  });

  test('using cloud for a strategy conflict restores remote map and theme',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page),
      shellRevision: 3,
      mapData: Maps.mapNames[MapValue.haven],
      themeProfileId: 'remote-theme',
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );

    container.read(mapProvider.notifier).updateMap(MapValue.ascent);
    container.read(strategyThemeProvider.notifier).setProfile('local-theme');
    await _settle();
    final rejectedOp = container
        .read(strategyOpQueueProvider)
        .pending
        .map((pending) => pending.op)
        .firstWhere((op) => op.entityType == StrategyOpEntityType.strategy);
    queue.reject(rejectedOp);
    await _settle();

    final resolved = await container
        .read(strategyPageSessionProvider.notifier)
        .useCloudVersionsForRejected();
    await _settle();

    expect(resolved, isTrue);
    expect(container.read(mapProvider).currentMap, MapValue.haven);
    expect(container.read(strategyThemeProvider).profileId, 'remote-theme');
    expect(
      container.read(strategyOpQueueProvider).attentionByEntityKey,
      isNot(contains(const EntitySyncKey.strategy())),
    );

    await container
        .read(strategyProvider.notifier)
        .notifyCloudStrategyMutation(flushImmediately: false);
    expect(
      container
          .read(strategyOpQueueProvider)
          .pending
          .map((pending) => pending.op.entityType),
      isNot(contains(StrategyOpEntityType.strategy)),
    );
  });

  test('inactive page shell update does not rehydrate the active canvas',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final before = _editorSnapshot(
      pages: [pageOne, pageTwo],
      activePage: _pageSnapshot(pageOne, text: 'remote'),
    );
    final remote = _FakeRemoteEditorNotifier(before);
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
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'local', position: const Offset(5, 5))..text = 'local',
    ]);

    remote.setSnapshot(_editorSnapshot(
      pages: [pageOne, _page('page-2', 1, revision: 2, name: 'Renamed')],
      activePage: _pageSnapshot(pageOne, text: 'remote'),
      shellRevision: 2,
    ));
    await _settle();
    expect(container.read(textProvider).single.text, 'local');
  });

  test('outbound diff waits for the matching active-page remote base',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [pageOne, pageTwo],
      activePage: _pageSnapshot(pageTwo, text: 'remote-two'),
    ));
    final container = await _syncContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'local-one', position: const Offset(5, 5))
        ..text = 'local-one',
    ]);

    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: 'page-1',
            canvas: _drawn(container, 'cloud-strategy', 'page-1'));

    expect(desired, isNull);
  });

  test('final side is emitted while the opposite side is in flight', () async {
    final page = _page('page-1', 0, revision: 7);
    final queue = _FakeStrategyOpQueueNotifier();
    const key = EntitySyncKey.pageDescriptor('page-1');
    final container = await _syncContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page),
      )),
      queue: queue,
    );
    container.read(strategyOpQueueProvider);
    final sync = container.read(activePageLiveSyncProvider.notifier)
      ..markPageHydrated(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
      );
    container.read(mapProvider.notifier).setAttack(false);
    final defense = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        canvas: _drawn(container, 'cloud-strategy', page.publicId))![key]!;
    expect(defense.payload, {'isAttack': false});
    queue.holdInFlight(key, defense);
    container.read(mapProvider.notifier).setAttack(true);

    final desired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        canvas: _drawn(container, 'cloud-strategy', page.publicId));

    final sideOp = desired![key] as PagePatchOp;
    expect(sideOp.payload, {'isAttack': true});
    expect(sideOp.expectedPageRevision, 7);
    expect(
      desired.keys.where((candidate) =>
          candidate.kind == EntitySyncKeyKind.element ||
          candidate.kind == EntitySyncKeyKind.lineup),
      isEmpty,
    );
  });

  test('final text is emitted while an earlier edit is in flight', () async {
    final page = _page('page-1', 0);
    const textId = 'text-page-1';
    final remoteText = _textElement(
      page.publicId,
      textId,
      'before',
      worldSized: true,
    );
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, elements: [remoteText]),
      )),
      queue: queue,
    );
    await container
        .read(strategyPageSessionProvider.notifier)
        .initializeForStrategy(
          strategyId: 'cloud-strategy',
          source: StrategySource.cloud,
          selectFirstPageIfNeeded: true,
        );
    const key = EntitySyncKey.element('page-1', textId);
    final firstEdit = ElementPatchOp(
      opId: 'first-edit-in-flight',
      elementPublicId: textId,
      pagePublicId: page.publicId,
      payload: _textElement(
        page.publicId,
        textId,
        'first-edit',
        worldSized: true,
      ).payload,
      sortIndex: 0,
      expectedElementRevision: 1,
    );
    queue.holdInFlight(key, firstEdit);
    container.read(textDraftProvider.notifier).setDraft(textId, 'final-edit');

    final beforeAck = container
            .read(activePageLiveSyncProvider.notifier)
            .syncLocalPage(
                strategyPublicId: 'cloud-strategy',
                pageId: page.publicId,
                canvas:
                    _drawn(container, 'cloud-strategy', page.publicId))![key]
        as ElementPatchOp;
    expect(beforeAck.payload.toString(), contains('final-edit'));
    expect(beforeAck.expectedElementRevision, 1);

    container.read(activePageLiveSyncProvider.notifier).recordAckBatch([
      AckedEntityIntent(
        entityKey: key,
        op: firstEdit,
        ack: const AppliedOpAck(
          opId: 'first-edit-in-flight',
          revision: 2,
        ),
      ),
    ]);
    queue.clearInFlight();

    final afterAck = container
            .read(activePageLiveSyncProvider.notifier)
            .syncLocalPage(
                strategyPublicId: 'cloud-strategy',
                pageId: page.publicId,
                canvas:
                    _drawn(container, 'cloud-strategy', page.publicId))![key]
        as ElementPatchOp;
    expect(afterAck.payload.toString(), contains('final-edit'));
    expect(afterAck.expectedElementRevision, 2);
  });

  test('an ack after leaving a page advances its retained overlay revision',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, elements: [
        _textElement('page-1', 'text-a', 'before', worldSized: true),
      ]),
    ));
    final container = await _syncContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final sync = container.read(activePageLiveSyncProvider.notifier);
    sync.markPageHydrated(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-1',
        snapshot: remote.initialSnapshot);
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-a', position: const Offset(10, 20))
        ..text = 'my edit'
        ..markSizeAsWorld(),
    ]);
    const key = EntitySyncKey.element('page-1', 'text-a');
    final op = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-1',
        canvas: _drawn(container, 'cloud-strategy', 'page-1'))![key]!;
    sync.setContext(strategyPublicId: 'cloud-strategy', activePageId: 'page-2');
    sync.recordAckBatch([
      AckedEntityIntent(
          entityKey: key, op: op, ack: AppliedOpAck(opId: op.opId, revision: 2))
    ]);
    expect(
        container
            .read(activePageLiveSyncProvider)
            .overlayByEntityKey[key]!
            .baseRevision,
        2);

    remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, elements: [
          _textElement('page-1', 'text-a', 'my edit',
              revision: 2, worldSized: true),
        ])));
    sync.markPageHydrated(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-1',
        snapshot: remote.initialSnapshot);
    container.read(textProvider.notifier).commitText('text-a', 'next edit');
    final next = sync.syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: 'page-1',
            canvas: _drawn(container, 'cloud-strategy', 'page-1'))![key]
        as ElementPatchOp;
    expect(next.expectedElementRevision, 2);
    expect(next.payload.toString(), contains('next edit'));
  });

  test('rename acks preserve the side baseline during a remote side change',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page),
    ));
    final container = await _syncContainer(
      remote: remote,
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final sync = container.read(activePageLiveSyncProvider.notifier);
    container.read(mapProvider.notifier).fromHive(MapValue.ascent, true);
    sync.markPageHydrated(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-1',
        snapshot: remote.initialSnapshot);
    const key = EntitySyncKey.pageDescriptor('page-1');
    sync.recordAckBatch([
      const AckedEntityIntent(
        entityKey: key,
        op: PagePatchOp(
            opId: 'rename',
            pagePublicId: 'page-1',
            payload: {'name': 'Renamed'},
            expectedPageRevision: 1),
        ack: AppliedOpAck(opId: 'rename', revision: 2),
      )
    ]);
    final changed =
        _page('page-1', 0, revision: 3, name: 'Renamed', isAttack: false);
    remote.setSnapshot(_editorSnapshot(
      pages: [changed],
      activePage: _pageSnapshot(changed),
    ));
    final desired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-1',
        canvas: _drawn(container, 'cloud-strategy', 'page-1'))!;
    expect(desired, isNot(contains(key)));
    expect(
        sync
            .projectPageState(
              strategyPublicId: 'cloud-strategy',
              pageId: 'page-1',
            )!
            .isAttack,
        isFalse);
  });

  for (final (label, ack, base) in [
    (
      'an applied rename moves the side base on with it',
      const AppliedOpAck(opId: 'rename', revision: 2) as OpAck,
      2,
    ),
    (
      'a rename answered with no change leaves the side base where it was',
      const NoopOpAck(opId: 'rename', currentRevision: 2) as OpAck,
      1,
    ),
  ]) {
    test(label, () async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page),
      ));
      final container = await _syncContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      final sync = container.read(activePageLiveSyncProvider.notifier);
      container.read(mapProvider.notifier).fromHive(MapValue.ascent, true);
      sync.markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: 'page-1',
          snapshot: remote.initialSnapshot);
      // This device's rename, from the list of page changes. A no-change
      // answer carries the page's revision now, which may be a teammate's
      // side change the canvas has not read.
      sync.recordAckBatch([
        AckedEntityIntent(
          entityKey: const EntitySyncKey.pageChange('change-1'),
          op: const PagePatchOp(
              opId: 'rename',
              pagePublicId: 'page-1',
              payload: {'name': 'Renamed', 'isAutoNamed': false},
              expectedPageRevision: 1),
          ack: ack,
        )
      ]);

      container.read(mapProvider.notifier).fromHive(MapValue.ascent, false);
      final side = sync.syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: 'page-1',
              canvas: _drawn(container, 'cloud-strategy', 'page-1'))![
          const EntitySyncKey.pageDescriptor('page-1')]!;

      expect(side.expectedRevision, base);
    });
  }

  test('a final delete is emitted behind an in-flight local add', () async {
    final page = _page('page-1', 0);
    const textId = 'new-local-text';
    const key = EntitySyncKey.element('page-1', textId);
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _syncContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page),
      )),
      queue: queue,
    );
    final sync = container.read(activePageLiveSyncProvider.notifier);
    sync.markPageHydrated(
      strategyPublicId: 'cloud-strategy',
      pageId: page.publicId,
      snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
    );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: textId, position: const Offset(10, 20))
        ..text = 'first'
        ..markSizeAsWorld(),
    ]);

    final firstDesired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        canvas: _drawn(container, 'cloud-strategy', page.publicId));
    final add = firstDesired![key] as ElementAddOp;
    queue.holdInFlight(key, add);
    container.read(textProvider.notifier).removeText(textId);

    final finalDesired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        canvas: _drawn(container, 'cloud-strategy', page.publicId));

    final delete = finalDesired![key] as ElementDeleteOp;
    expect(delete.expectedElementRevision, 0);
  });

  test('restart retains a queued add missing from canvas and remote', () async {
    final page = _page('page-1', 0);
    const textId = 'queued-before-restart';
    const key = EntitySyncKey.element('page-1', textId);
    final add = ElementAddOp(
      opId: 'add-before-restart',
      elementPublicId: textId,
      pagePublicId: page.publicId,
      payload: _textElement(page.publicId, textId, 'unsent').payload,
      sortIndex: 0,
    );
    final store = MemoryDurableStrategyOutboxStore();
    await store.put(DurableOutboxRecord(
      accountId: 'account-a',
      strategyPublicId: 'cloud-strategy',
      entityKey: key,
      pending: PendingOp(op: add, clientId: 'client-before-restart'),
      status: DurableOutboxStatus.queued,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ));
    expect(store.load().records.single.pending.op.opId, 'add-before-restart');

    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page),
    ));
    final restarted = ProviderContainer(overrides: [
      durableStrategyOutboxStoreProvider.overrideWithValue(store),
      strategyOutboxSessionProvider.overrideWithValue(
        const StrategyOutboxSession(
          accountId: null,
          isReady: false,
          hasAuthIncident: false,
        ),
      ),
      remoteEditorSnapshotProvider.overrideWith(() => remote),
    ]);
    addTearDown(restarted.dispose);
    restarted
        .read(cloudCollabModeProvider.notifier)
        .setForceLocalFallback(true);
    final restartedQueue = restarted.read(strategyOpQueueProvider.notifier)
      ..setActiveStrategy('cloud-strategy', accountId: 'account-a');
    await restarted.read(remoteEditorSnapshotProvider.future);
    final sync = restarted.read(activePageLiveSyncProvider.notifier);
    sync.markPageHydrated(
      strategyPublicId: 'cloud-strategy',
      pageId: page.publicId,
      snapshot: restarted.read(remoteEditorSnapshotProvider).requireValue!,
    );

    final desired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: page.publicId,
        canvas: _drawn(restarted, 'cloud-strategy', page.publicId));

    final retained = desired![key] as ElementAddOp;
    expect(retained.opId, 'add-before-restart');
    expect(retained.payload, add.payload);
    await restartedQueue.syncDesiredOpsForPage(
      strategyPublicId: 'cloud-strategy',
      pageId: page.publicId,
      desiredOpsByEntityKey: desired,
      flushImmediately: false,
    );
    expect(
      restarted
          .read(strategyOpQueueProvider)
          .queuedByEntityKey[key]!
          .pending
          .op,
      isA<ElementAddOp>(),
    );
    final durable = store.load().records.singleWhere(
          (record) => record.entityKey == key,
        );
    expect(durable.pending.op.opId, 'add-before-restart');
  });

  test('hydration keeps the exact snapshot used to load the canvas', () async {
    const textId = 'text-page-1';
    final hydratedPage = _page('page-1', 0);
    final hydratedSnapshot = _editorSnapshot(
      pages: [hydratedPage],
      activePage: _pageSnapshot(
        hydratedPage,
        elements: [
          _textElement(
            hydratedPage.publicId,
            textId,
            'hydrated-value',
            worldSized: true,
          ),
        ],
      ),
    );
    final newerPage = _page('page-1', 0, revision: 2);
    final container = await _syncContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [newerPage],
        activePage: _pageSnapshot(
          newerPage,
          elements: [
            _textElement(
              newerPage.publicId,
              textId,
              'newer-remote-value',
              revision: 2,
              worldSized: true,
            ),
          ],
        ),
      )),
      queue: _FakeStrategyOpQueueNotifier(),
    );
    final hydratedText = PlacedText(
      id: textId,
      position: const Offset(10, 20),
    )
      ..text = 'hydrated-value'
      ..markSizeAsWorld();
    container.read(textProvider.notifier).fromHive([hydratedText]);

    final sync = container.read(activePageLiveSyncProvider.notifier);
    sync.markPageHydrated(
      strategyPublicId: 'cloud-strategy',
      pageId: hydratedPage.publicId,
      snapshot: hydratedSnapshot,
    );
    container.read(textDraftProvider.notifier).setDraft(textId, 'local-edit');

    final desired = sync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: hydratedPage.publicId,
        canvas: _drawn(container, 'cloud-strategy', hydratedPage.publicId));

    final op = desired![EntitySyncKey.element(hydratedPage.publicId, textId)]
        as ElementPatchOp;
    expect(op.payload.toString(), contains('local-edit'));
    expect(op.expectedElementRevision, 1);
  });

  test('side switch authors exactly one Page descriptor operation', () async {
    final page = _page('page-1', 0, revision: 11);
    final container = await _syncContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(
          page,
          settings: const {
            'agentSize': 35.0,
            'abilitySize': 25.0,
            'useNeutralTeamColors': false,
          },
        ),
      )),
      queue: _FakeStrategyOpQueueNotifier(),
    );
    container.read(activePageLiveSyncProvider.notifier).markPageHydrated(
          strategyPublicId: 'cloud-strategy',
          pageId: page.publicId,
          snapshot: container.read(remoteEditorSnapshotProvider).requireValue!,
        );

    container.read(mapProvider.notifier).switchSide();
    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));

    expect(desired, hasLength(1));
    final entry = desired!.entries.single;
    expect(entry.key, const EntitySyncKey.pageDescriptor('page-1'));
    final op = entry.value as PagePatchOp;
    expect(op.payload, {'isAttack': false});
    expect(op.expectedPageRevision, 11);
  });

  Future<ProviderContainer> openCloudPage(
    RemotePage page,
    List<RemoteLineup> lineups,
  ) async {
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote', lineups: lineups),
    ));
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
    return container;
  }

  Map<EntitySyncKey, StrategyOp> lineupOpsAfterTextEdit(
    ProviderContainer container,
    RemotePage page,
  ) {
    container.read(textProvider).single.position = const Offset(50, 60);
    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));
    expect(desired, isNotNull);
    expect(
      desired![EntitySyncKey.element(page.publicId, 'text-page-1')]?.kind,
      StrategyOpKind.patch,
    );
    return {
      for (final entry in desired.entries)
        if (entry.key.kind == EntitySyncKeyKind.lineup) entry.key: entry.value,
    };
  }

  test('remote lineup survives hydration and an unrelated outbound diff',
      () async {
    final page = _page('page-1', 0);
    final container =
        await openCloudPage(page, [_lineup(page.publicId, 'lineup-1')]);

    final lineUps = container.read(lineUpProvider);
    expect(lineUps.origins.single.id, 'lineup-1');
    expect(lineUps.landings.single.id, 'landing-lineup-1');
    expect(lineUps.links.single.id, 'link-lineup-1');

    expect(lineupOpsAfterTextEdit(container, page), isEmpty);
    await _settle();
  });

  test(
      'a group row draws its shared spots once, opening the page writes '
      'nothing, and an edit writes the whole group', () async {
    final page = _page('page-1', 0);
    // link-1 and link-2 share an origin, link-2 and link-3 a landing: one
    // group, one row.
    final container = await openCloudPage(page, [
      _groupRow(
        page.publicId,
        'link-1',
        origins: [
          _originJson('origin', const Offset(100, 100)),
          _originJson('origin-3'),
        ],
        landings: [
          _landingJson('landing-1'),
          _landingJson('landing', const Offset(220, 220)),
        ],
        links: [
          _linkJson('link-1', originId: 'origin', landingId: 'landing-1'),
          _linkJson('link-2', originId: 'origin', landingId: 'landing'),
          _linkJson('link-3', originId: 'origin-3', landingId: 'landing'),
        ],
        revision: 9,
      ),
    ]);

    final lineUps = container.read(lineUpProvider);
    expect(lineUps.origins.map((origin) => origin.id), ['origin', 'origin-3']);
    expect(lineUps.landings.map((landing) => landing.id),
        ['landing-1', 'landing']);
    expect([
      for (final link in lineUps.links) (link.id, link.originId, link.landingId)
    ], [
      ('link-1', 'origin', 'landing-1'),
      ('link-2', 'origin', 'landing'),
      ('link-3', 'origin-3', 'landing'),
    ]);
    expect(
        lineUps.originById('origin')!.agent.position, const Offset(100, 100));
    expect(lineUps.landingById('landing')!.ability.position,
        const Offset(220, 220));

    await _settle();
    Map<EntitySyncKey, StrategyOp> queuedLineupOps() => {
          for (final entry in container
              .read(strategyOpQueueProvider)
              .queuedByEntityKey
              .entries)
            if (entry.key.kind == EntitySyncKeyKind.lineup)
              entry.key: entry.value.pending.op,
        };
    expect(queuedLineupOps(), isEmpty);
    expect(lineupOpsAfterTextEdit(container, page), isEmpty);

    // An edit to link-2 writes the group's row, every lineup and spot in it
    // under the same ids, against the group's revision.
    container
        .read(lineUpProvider.notifier)
        .updateLink(lineUps.linkById('link-2')!.copyWith(notes: 'jump throw'));
    await _settle();
    final group = EntitySyncKey.lineup(page.publicId, 'link-1');
    expect(queuedLineupOps().keys, [group]);
    final patch = queuedLineupOps()[group]! as LineupPatchOp;
    expect(patch.expectedLineupRevision, 9);
    final data = cloudPayloadData(patch.payload);
    expect(data['id'], 'link-1');
    expect(_entries(data, 'links').map((link) => link['id']),
        ['link-1', 'link-2', 'link-3']);
    expect(_entry(data, 'links', 'link-2')['notes'], 'jump throw');
    expect(_entry(data, 'links', 'link-1')['notes'], 'remote lineup');
    final origin = _entry(data, 'origins', 'origin');
    expect((origin['agent'] as Map)['lineUpID'], 'origin');
    expect((origin['agent'] as Map)['position'], {'dx': 100.0, 'dy': 100.0});
    final landing = _entry(data, 'landings', 'landing');
    expect((landing['ability'] as Map)['lineUpID'], 'landing');
    expect((landing['ability'] as Map)['position'], {'dx': 220.0, 'dy': 220.0});
    await _settle();
  });

  test(
      'a page duplicated before cloud sync writes its lineups to its own '
      'group rows, never the other page\'s', () async {
    final one = _page('page-1', 0);
    final two = _page('page-2', 1);
    // Page 2 repeats page 1's lineup ids. A group's id is unique in the
    // strategy, so its group took another id. It also has a group a
    // teammate deleted, named after a lineup id.
    final oneSnapshot =
        _pageSnapshot(one, lineups: [_lineup(one.publicId, 'a')]);
    final twoSnapshot = _pageSnapshot(two, lineups: [
      _groupRow(
        two.publicId,
        'dup-group',
        origins: [_originJson('a', const Offset(50, 50))],
        landings: [_landingJson('landing-a')],
        links: [_linkJson('link-a', originId: 'a', landingId: 'landing-a')],
      ),
      _groupRow(
        two.publicId,
        'link-b',
        origins: [_originJson('b')],
        landings: [_landingJson('landing-b')],
        links: [_linkJson('link-b', originId: 'b', landingId: 'landing-b')],
        revision: 2,
        sortIndex: 1,
        deleted: true,
      ),
    ]);
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [one, two], activePage: oneSnapshot),
      pageCatalog: {one.publicId: oneSnapshot, two.publicId: twoSnapshot},
    );
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    final liveSync = container.read(activePageLiveSyncProvider.notifier);
    Map<EntitySyncKey, StrategyOp> lineupOps() => {
          for (final MapEntry(:key, :value)
              in queue.state.queuedByEntityKey.entries)
            if (key.kind == EntitySyncKeyKind.lineup) key: value.pending.op,
        };
    void editNotes(String notes) {
      container.read(lineUpProvider.notifier).updateLink(container
          .read(lineUpProvider)
          .linkById('link-a')!
          .copyWith(notes: notes));
    }

    final oneKey = EntitySyncKey.lineup(one.publicId, 'link-a');
    final twoKey = EntitySyncKey.lineup(two.publicId, 'dup-group');

    editNotes('on one');
    await _settle();
    expect(lineupOps().keys, [oneKey]);

    // On page 2, the same lineup id is page 2's lineup, in page 2's group.
    await session.setActivePage(two.publicId);
    await _settle();
    expect(container.read(lineUpProvider).originById('a')!.agent.position,
        const Offset(50, 50));
    editNotes('on two');
    await _settle();
    expect(lineupOps().keys, unorderedEquals([oneKey, twoKey]));
    final patch = lineupOps()[twoKey]! as LineupPatchOp;
    expect(cloudPayloadData(patch.payload)['id'], 'dup-group');
    expect(_onlyLinkIn(patch.payload)['notes'], 'on two');
    expect(_onlyLinkIn(lineupOps()[oneKey]!.payload as CloudPayload)['notes'],
        'on one');
    expect(liveSync.lineupGroupOf(one.publicId, 'link-a'), 'link-a');
    expect(liveSync.lineupGroupOf(two.publicId, 'link-a'), 'dup-group');

    await session.setActivePage(one.publicId);
    await _settle();
    expect(container.read(lineUpProvider).originById('a')!.agent.position,
        const Offset(10, 20));
    editNotes('on one again');
    await _settle();
    expect(_onlyLinkIn(lineupOps()[oneKey]!.payload as CloudPayload)['notes'],
        'on one again');
    expect(lineupOps().keys, unorderedEquals([oneKey, twoKey]));

    // On page 2, lineups added under an id a group this page deleted is
    // named after (an old copy brought back, say) start a new group under
    // another id, never landing on the teammate's deleted group.
    await session.setActivePage(two.publicId);
    await _settle();
    container.read(lineUpProvider.notifier).addRecovered(
        lineUpGraphFromRemoteLineups([_lineup(two.publicId, 'b')]));
    final desired = liveSync.syncLocalPage(
        strategyPublicId: 'cloud-strategy',
        pageId: two.publicId,
        canvas: _drawn(container, 'cloud-strategy', two.publicId))!;
    final added = {
      for (final MapEntry(:key, :value) in desired.entries)
        if (key.kind == EntitySyncKeyKind.lineup && value is LineupAddOp)
          key: value,
    };
    final newKey = added.keys.single;
    expect(newKey.pageId, two.publicId);
    expect(newKey.entityId, isNot(anyOf('link-b', 'link-a', 'dup-group')));
    expect(added[newKey]!.expectedLineupRevision, isNull);
    expect(_onlyLinkIn(added[newKey]!.payload)['id'], 'link-b');
    await _settle();
  });

  test(
      'a Paranoia saved at the old size opens corrected and sends nothing, '
      'and a move of another item sends only that move', () async {
    final page = _page('page-1', 0);
    final paranoia = PlacedAbility(
      id: 'paranoia',
      data: AgentData.agents[AgentType.omen]!.abilities[1],
      position: const Offset(400, 300),
    );
    // As a 4.6.3-era client wrote it: payload version 1, the old 25 m size.
    final saved = {
      ...cloudElementPayload(
        kind: 'ability',
        data: {...paranoia.toJson(), 'elementType': 'ability'},
      ),
      'payloadVersion': 1,
    };
    // What the editor snapshot holds once the read path has upgraded it.
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: upgradeRemotePageSnapshot(
        _pageSnapshot(page, elements: [
          _textElement(page.publicId, 'text-page-1', 'remote'),
          RemoteElement(
            publicId: paranoia.id,
            strategyPublicId: 'cloud-strategy',
            pagePublicId: page.publicId,
            elementType: 'ability',
            payload: saved,
            sortIndex: 1,
            revision: 1,
            deleted: false,
          ),
        ]),
        Maps.mapNames[MapValue.ascent]!,
      ),
    ));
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

    expect(
      container.read(abilityProvider).single.position,
      ParanoiaRangeMigration.migrateAbility(paranoia, MapValue.ascent).position,
    );

    Map<EntitySyncKey, StrategyOp>? desired() =>
        container.read(activePageLiveSyncProvider.notifier).syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));
    expect(desired(), isEmpty);

    container.read(textProvider).single.position = const Offset(50, 60);
    expect(
      desired()!.keys,
      [EntitySyncKey.element(page.publicId, 'text-page-1')],
    );
    await _settle();
  });

  group('a page nobody edits, whatever an older build left out of its rows',
      () {
    final elements = currentElementRows();
    final lineup = cloudLineupRows(
      lineUpGraphFromCloudRows(
          [CloudLineupRow.remote(_lineup('page-1', 'origin-row'))]).graph,
    ).rows.single;

    bool lineupReads(Map<String, dynamic> payload) {
      try {
        lineUpGraphFromCloudRows(
            [CloudLineupRow(publicId: lineup.publicId, payload: payload)]);
        return true;
      } on FormatException {
        return false;
      }
    }

    Future<List<String>> opsAfterVisiting({
      List<RemoteElement> elements = const [],
      List<RemoteLineup> lineups = const [],
      CloudPayload? settings,
      bool settingsAbsent = false,
    }) async {
      final one = _page('page-1', 0);
      final two = _page('page-2', 1);
      final map = Maps.mapNames[MapValue.ascent]!;
      final base = _pageSnapshot(one, elements: elements, lineups: lineups);
      final first = upgradeRemotePageSnapshot(
        RemotePageSnapshot(
          page: base.page,
          content: RemotePageContent(
            settings: settingsAbsent ? null : settings ?? base.content.settings,
            revision: 1,
            createdAt: base.content.createdAt,
            updatedAt: base.content.updatedAt,
          ),
          elements: base.elements,
          lineups: base.lineups,
          assetsById: base.assetsById,
        ),
        map,
      );
      final second = upgradeRemotePageSnapshot(_pageSnapshot(two), map);
      final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(pages: [one, two], activePage: first),
        pageCatalog: {one.publicId: first, two.publicId: second},
      );
      final queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      addTearDown(container.dispose);
      final session = container.read(strategyPageSessionProvider.notifier);
      await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true,
      );
      unawaited(session.flushCurrentPage());
      await session.setActivePage(two.publicId);
      await _settle();
      await session.setActivePage(one.publicId);
      await _settle();
      unawaited(session.flushCurrentPage(flushImmediately: true));
      await session.handOverForSyncStatus(flushImmediately: true);
      await _settle();
      return [
        for (final op in queue.everyOpAsked)
          '${op.type.name} ${op.entityPublicId} ${jsonEncode(op.payload)}',
      ];
    }

    RemoteElement elementRow(Map<String, dynamic> payload) => RemoteElement(
          publicId: 'row',
          strategyPublicId: 'cloud-strategy',
          pagePublicId: 'page-1',
          elementType: payload['kind']! as String,
          payload: payload,
          sortIndex: 0,
          revision: 1,
          deleted: false,
        );

    RemoteLineup lineupRow(Map<String, dynamic> payload) => RemoteLineup(
          publicId: lineup.publicId,
          strategyPublicId: 'cloud-strategy',
          pagePublicId: 'page-1',
          payload: payload,
          sortIndex: 0,
          revision: 1,
          deleted: false,
        );

    Future<ProviderContainer> openOn(RemoteEditorSnapshot snapshot) async {
      final container = await _cloudContainer(
        remote: _FakeRemoteEditorNotifier(snapshot),
        queue: _FakeStrategyOpQueueNotifier(),
      );
      addTearDown(container.dispose);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      return container;
    }

    RemoteEditorSnapshot olderPage({CloudPayload? row}) {
      final one = _page('page-1', 0);
      final base =
          _pageSnapshot(one, elements: [if (row != null) elementRow(row)]);
      return _editorSnapshot(
        pages: [one],
        activePage: upgradeRemotePageSnapshot(
          RemotePageSnapshot(
            page: base.page,
            content: RemotePageContent(
              revision: 1,
              createdAt: base.content.createdAt,
              updatedAt: base.content.updatedAt,
            ),
            elements: base.elements,
            lineups: base.lineups,
            assetsById: base.assetsById,
          ),
          Maps.mapNames[MapValue.ascent]!,
        ),
      );
    }

    Future<List<Object?>> sentFor(ProviderContainer container) async {
      unawaited(container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage(flushImmediately: true));
      await _settle();
      return [
        for (final pending in container.read(strategyOpQueueProvider).pending)
          oldQueueOpShape(pending.op),
      ];
    }

    Future<List<Object?>> askedFor(ProviderContainer container) async {
      await sentFor(container);
      return [
        for (final op in (container.read(strategyOpQueueProvider.notifier)
                as _FakeStrategyOpQueueNotifier)
            .everyOpAsked)
          oldQueueOpShape(op),
      ];
    }

    test(
        'an edit of each older shape writes the op main writes for it, merge '
        'and expected revision included, and nothing else'
        'nothing else', () async {
      final edits = <String, void Function(ProviderContainer)>{
        'text': (c) => c
            .read(textProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'image': (c) => c
            .read(placedImageProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'paranoia': (c) => c
            .read(abilityProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'circle': (c) => c
            .read(utilityProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'settings': (c) =>
            c.read(strategySettingsProvider.notifier).updateAgentSize(40),
      };
      for (final MapEntry(key: name, value: edit) in edits.entries) {
        final container = await openOn(olderPage(row: olderShapesToEdit[name]));
        edit(container);
        await _settle();
        expect(
          await sentFor(container),
          [oldQueueWritesOnMainForTheEdit[name]],
          reason: name,
        );
      }
    });

    test(
        'every editor who opens an older page draws it converted and writes '
        'nothing', () async {
      final page = olderPage(row: olderShapesToEdit['text']);
      for (final editor in ['first', 'next']) {
        final container = await openOn(page);
        expect(await askedFor(container), isEmpty, reason: editor);
        expect(
          container.read(textProvider).single.sizeVersion,
          isNotNull,
          reason: 'the $editor editor draws it at world size',
        );
      }
    });

    test(
        'two editors with the same older page open at once both send '
        'nothing', () async {
      final page = olderPage(row: olderShapesToEdit['image']);
      final first = await openOn(page);
      final second = await openOn(page);
      expect(await askedFor(first), isEmpty);
      expect(await askedFor(second), isEmpty);
    });

    test(
        'an agent made alive is still sent when a newer build has meanwhile '
        'written a state this build reads as alive', () async {
      final one = _page('page-1', 0);
      RemoteElement agent(String state, int revision) => RemoteElement(
            publicId: 'agent-x',
            strategyPublicId: 'cloud-strategy',
            pagePublicId: one.publicId,
            elementType: 'agent',
            payload: cloudElementPayload(
              kind: 'agent',
              data: {..._agentJson('x', const Offset(40, 50)), 'state': state},
            ),
            sortIndex: 0,
            revision: revision,
            deleted: false,
          );
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [one],
        activePage: _pageSnapshot(one, elements: [agent('dead', 1)]),
      ));
      final container = await _cloudContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      addTearDown(container.dispose);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      container.read(agentProvider.notifier).toggleAgentState('agent-x');
      remote.setSnapshot(_editorSnapshot(
        pages: [one],
        activePage: _pageSnapshot(one, elements: [agent('frozen', 2)]),
      ));
      await _settle();
      unawaited(container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage(flushImmediately: true));
      await _settle();

      expect(
        [
          for (final pending in container.read(strategyOpQueueProvider).pending)
            if (pending.op.entityPublicId == 'agent-x')
              cloudPayloadData(pending.op.payload)['state'],
        ],
        ['none'],
      );
    });

    test(
        'renaming one lineup names only that lineup when a newer build has '
        'meanwhile added a field to another in the same group', () async {
      final one = _page('page-1', 0);
      RemoteLineup group(int revision, {bool newer = false}) => _groupRow(
            one.publicId,
            'link-a',
            origins: [_originJson('o')],
            landings: [_landingJson('land-a'), _landingJson('land-b')],
            links: [
              _linkJson('link-a', originId: 'o', landingId: 'land-a'),
              {
                ..._linkJson('link-b', originId: 'o', landingId: 'land-b'),
                if (newer) 'fromANewerBuild': 1,
              },
            ],
            revision: revision,
          );
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [one],
        activePage: _pageSnapshot(one, lineups: [group(1)]),
      ));
      final container = await _cloudContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      addTearDown(container.dispose);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      final lineups = container.read(lineUpProvider.notifier);
      lineups.updateLink(
          lineups.linkById('link-a')!.copyWith(name: 'Window smoke'));
      remote.setSnapshot(_editorSnapshot(
        pages: [one],
        activePage: _pageSnapshot(one, lineups: [group(2, newer: true)]),
      ));
      await _settle();
      unawaited(container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage(flushImmediately: true));
      await _settle();

      expect(
        [
          for (final pending in container.read(strategyOpQueueProvider).pending)
            if (pending.op case LineupPatchOp(:final merge)) merge?.fields,
        ],
        [
          ['links/link-a'],
        ],
      );
    });

    test(
        'the canvas writes each item, lineup group and page settings as plain '
        'JSON, drawings with the bytes main wrote', () {
      final drawings = <DrawingElement>[
        FreeDrawing(
          id: 'free',
          listOfPoints: const [Offset(10, 10), Offset(40, 30)],
          boundingBox: BoundingBox(
            min: const Offset(10, 10),
            max: const Offset(40, 30),
          ),
          colorValue: 0xFFEF4444,
          isDotted: false,
          hasArrow: false,
        ),
        Line(
          id: 'line',
          lineStart: const Offset(100, 100),
          lineEnd: const Offset(200, 120),
          boundingBox: BoundingBox(
            min: const Offset(100, 100),
            max: const Offset(200, 120),
          ),
          colorValue: 0xFFFFFFFF,
          isDotted: false,
          hasArrow: true,
        ),
      ];
      for (final drawing in drawings) {
        final asMainWroteIt = {
          ...(jsonDecode(DrawingProvider.objectToJson([drawing])) as List)
              .single as Map<String, dynamic>,
          'elementType': 'drawing',
        };
        final payload = localEnvelopeOf(drawing).payload;
        expect(payload, asMainWroteIt, reason: drawing.id);
        expect(jsonDecode(jsonEncode(payload)), payload, reason: drawing.id);
      }
      for (final MapEntry(key: name, value: written)
          in currentElementRows().entries) {
        expect(jsonDecode(jsonEncode(written)), written, reason: name);
      }
      expect(jsonDecode(jsonEncode(lineup.payload)), lineup.payload,
          reason: 'a lineup group');
      final settings = StrategySettings(
        agentSize: 40,
        abilitySize: 30,
        useNeutralTeamColors: true,
      ).toJson();
      expect(jsonDecode(jsonEncode(settings)), settings,
          reason: 'page settings');
    });

    test('the shapes named on #1057 send nothing', () async {
      for (final (name, run) in <(String, Future<List<String>> Function())>[
        ('absent settings', () => opsAfterVisiting(settingsAbsent: true)),
        (
          'an item this build cannot read',
          () => opsAfterVisiting(elements: [
                elementRow({
                  ...elements['agent']!,
                  'data': {
                    ...elements['agent']!['data']! as Map<String, dynamic>,
                    'position': 'not an offset',
                  },
                }),
              ]),
        ),
        (
          'a field from a newer build',
          () => opsAfterVisiting(elements: [
                elementRow({
                  ...elements['text']!,
                  'data': {
                    ...elements['text']!['data']! as Map<String, dynamic>,
                    'fromANewerBuild': 7,
                  },
                }),
              ]),
        ),
        ('empty settings', () => opsAfterVisiting(settings: const {})),
        (
          'text without sizeVersion',
          () => opsAfterVisiting(elements: [elementRow(legacyTextRow())]),
        ),
        (
          'image without sizeVersion',
          () => opsAfterVisiting(elements: [elementRow(legacyImageRow())]),
        ),
        (
          'Paranoia at payload version 1',
          () => opsAfterVisiting(elements: [
                elementRow({...elements['paranoia']!, 'payloadVersion': 1}),
              ]),
        ),
        (
          'custom circle at payload version 1',
          () => opsAfterVisiting(elements: [
                elementRow(
                    {...elements['custom circle']!, 'payloadVersion': 1}),
              ]),
        ),
      ]) {
        expect(await run(), isEmpty, reason: name);
      }
    });

    test(
        'four hundred rows with keys left out, and half with a field from a '
        'newer build at any depth, at every released payload version, send '
        'nothing', () async {
      final random = Random(1057);
      final kinds = [
        for (final MapEntry(:key, :value) in elements.entries)
          (key, value, droppable(value, elementReadsAs(value))),
        ('lineup', lineup.payload, droppable(lineup.payload, lineupReads)),
        (
          'settings',
          <String, dynamic>{'data': StrategySettings().toJson()},
          [
            for (final key in StrategySettings().toJson().keys)
              <Object>['data', key],
          ],
        ),
      ];
      final sent = <String>[];
      for (var run = 0; run < 400; run++) {
        final (name, payload, keys) = kinds[run % kinds.length];
        final dropped = [
          for (final path in keys)
            if (random.nextBool()) path,
        ];
        final written = payload['payloadVersion'];
        final version = written is int ? 1 + random.nextInt(written) : null;
        final newer = random.nextBool()
            ? withAFieldFromANewerBuild(
                dropping(payload, dropped, version), random)
            : null;
        final row = newer?.row ?? dropping(payload, dropped, version);
        final ops = switch (name) {
          'lineup' => await opsAfterVisiting(lineups: [lineupRow(row)]),
          'settings' => await opsAfterVisiting(
              settings: row['data']! as Map<String, dynamic>),
          _ => await opsAfterVisiting(elements: [elementRow(row)]),
        };
        if (ops.isNotEmpty) {
          sent.add('$name at version $version without '
              '${[for (final path in dropped) path.skip(1).join('.')]}'
              '${newer == null ? '' : ', a newer field at ${newer.at}'}');
        }
      }
      expect(sent, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('lineup history through cloud sync', () {
    const placedAt = Offset(100, 100);
    late _FakeStrategyOpQueueNotifier queue;
    late _FakeServer server;
    late _ServerRepository repository;

    /// Page settings that round-trip exactly, so live sync authors nothing
    /// for them; the agent size marks which server revision is on screen.
    CloudPayload settingsFor(int contentRevision) =>
        StrategySettings(agentSize: 30 + contentRevision.toDouble()).toJson();

    /// Opens page-1 with the lineup [rows] the server holds.
    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        openEmpty([List<RemoteLineup> rows = const []]) async {
      final page = _page('page-1', 0);
      server = _FakeServer(page.publicId, lineups: rows);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage:
            _pageSnapshot(page, settings: settingsFor(1), lineups: server.rows),
      ));
      queue = _FakeStrategyOpQueueNotifier();
      final container = await _cloudContainer(remote: remote, queue: queue);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      return (container, remote, page);
    }

    /// Places a lineup the way the editor does.
    LineUpLink place(ProviderContainer container) {
      final lineUps = container.read(lineUpProvider.notifier)..startFresh();
      lineUps.setDraftAgent(PlacedAgent(
        id: 'agent-x',
        type: AgentType.sova,
        position: placedAt,
      ));
      lineUps.setDraftAbility(PlacedAbility(
        id: 'ability-x',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(300, 300),
      ));
      return lineUps.commitPlacement()!;
    }

    Map<EntitySyncKey, StrategyOp> desiredOps(
      ProviderContainer container,
      RemotePage page,
    ) {
      return container.read(activePageLiveSyncProvider.notifier).syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId)) ??
          const {};
    }

    RemoteEditorSnapshot serverSnapshot(
      RemotePage page,
      List<RemoteLineup> lineups,
      int contentRevision, {
      List<RemotePage>? pages,
    }) {
      return _editorSnapshot(
        pages: pages ?? [page],
        activePage: _pageSnapshot(
          page,
          settings: settingsFor(contentRevision),
          contentRevision: contentRevision,
          lineups: lineups,
        ),
      );
    }

    Future<void> settleSync(
        ProviderContainer container, int contentRevision) async {
      for (var i = 0; i < 10; i++) {
        await _settle();
      }
      expect(
        container.read(strategySettingsProvider).agentSize,
        30 + contentRevision,
        reason: 'the page rehydrated from the server',
      );
    }

    Map<EntitySyncKey, StrategyOp> queuedOps() => {
          for (final entry in queue.state.queuedByEntityKey.entries)
            entry.key: entry.value.pending.op,
        };

    Map<EntitySyncKey, StrategyOp> lineupOps(
            Map<EntitySyncKey, StrategyOp> ops) =>
        {
          for (final entry in ops.entries)
            if (entry.key.kind == EntitySyncKeyKind.lineup)
              entry.key: entry.value,
        };

    EntitySyncKey keyOf(RemotePage page, String id) =>
        EntitySyncKey.lineup(page.publicId, id);

    /// The group lineup or spot [id] was last drawn from or written to.
    String groupOf(ProviderContainer container, RemotePage page, String id) =>
        container
            .read(activePageLiveSyncProvider.notifier)
            .lineupGroupOf(page.publicId, id)!;

    /// The id a group of lineups [ids], new together, is named after.
    String firstOf(Iterable<String> ids) =>
        ids.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);

    /// Every row the server holds reads back whole: each lineup in it is
    /// drawn, from that row.
    void expectEveryRowDrawn(List<RemoteLineup> lineups) {
      final drawn = lineUpGraphFromCloudRows(
          [for (final row in lineups) CloudLineupRow.remote(row)]);
      expect(
        {for (final link in drawn.graph.links) link.id: drawn.groupOf[link.id]},
        {
          for (final MapEntry(key: group, value: held)
              in _groupsOf(lineups).entries)
            for (final id in held['links']!) id: group,
        },
      );
    }

    /// The server answers [sent]; the session's refresh after the answers
    /// reads the server as it then is, at [contentRevision]. [teammate]
    /// edits every live row's lineup data in the same round, as a teammate's
    /// change landing alongside ours would. One queue update then takes the
    /// answers (which also marks the page saved once nothing is left).
    void send(
      _FakeRemoteEditorNotifier remote,
      RemotePage page,
      Map<EntitySyncKey, StrategyOp> sent, {
      required int contentRevision,
      void Function(Map<String, dynamic> data)? teammate,
    }) {
      final acks = server.applyBatch(sent.values);
      if (teammate != null) {
        for (final row in server.liveRows) {
          server.teammateEdit(row.publicId, teammate);
        }
      }
      expectEveryRowDrawn(server.liveRows);
      remote.initialSnapshot =
          serverSnapshot(page, server.rows, contentRevision);
      queue.answer(sent, acks);
    }

    /// The edits' scheduled sync queues ops; the server answers all of them
    /// ([send]), and the session reconciles the answers, refreshes from the
    /// server and rehydrates, as in production. Returns the live rows the
    /// server holds.
    Future<List<RemoteLineup>> land(
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      RemotePage page, {
      required int contentRevision,
      void Function(Map<String, dynamic> data)? teammate,
    }) async {
      await _settle();
      send(remote, page, queuedOps(),
          contentRevision: contentRevision, teammate: teammate);
      await settleSync(container, contentRevision);
      return server.liveRows;
    }

    /// Every lineup write is one whole group row, keyed by its group.
    void expectLineupRows(Map<EntitySyncKey, StrategyOp> ops) {
      for (final op in ops.values) {
        final payload = switch (op) {
          LineupAddOp(:final payload) => payload,
          LineupPatchOp(:final payload) => payload,
          _ => null,
        };
        if (payload == null) continue;
        expect(payload['kind'], cloudLineupsPayloadKind, reason: '$op');
        expect(cloudPayloadData(payload)['id'], op.entityPublicId,
            reason: '$op');
      }
    }

    test('undoing a details edit made before the first hydration', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      container
          .read(lineUpProvider.notifier)
          .updateLink(link.copyWith(notes: 'jump throw'));
      await land(container, remote, page, contentRevision: 2);

      container.read(actionProvider.notifier).undoAction();

      final lineUps = container.read(lineUpProvider);
      expect(lineUps.links.single.notes, '');
      expect(lineUps.landingById(lineUps.links.single.landingId), isNotNull);
      expect(lineUps.landings, hasLength(1));
      final afterUndo = desiredOps(container, page);
      expectLineupRows(afterUndo);
      expect(afterUndo.values.whereType<LineupDeleteOp>(), isEmpty);
      expect(afterUndo.values.whereType<LineupPatchOp>(), hasLength(1));
      expect(afterUndo.keys.single, keyOf(page, link.id));
      await _settle();
    });

    test('a landing keeps its id through sync and hydration', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      container
          .read(lineUpProvider.notifier)
          .updateLandingPosition(link.landingId, const Offset(320, 340));
      await land(container, remote, page, contentRevision: 2);

      expect(container.read(lineUpProvider).landings.single.id, link.landingId);

      // The pre-hydration landing move still undoes, onto the same landing.
      container.read(actionProvider.notifier).undoAction();
      expect(
        container.read(lineUpProvider).landings.single.ability.position,
        const Offset(300, 300),
      );
      container.read(actionProvider.notifier).undoAction();
      final empty = container.read(lineUpProvider);
      expect(empty.links, isEmpty);
      expect(empty.origins, isEmpty);
      expect(empty.landings, isEmpty);
      await _settle();
    });

    test('undoing a move keeps a teammate weapon on the same origin', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      container
          .read(lineUpProvider.notifier)
          .updateOriginAgentPosition(link.originId, const Offset(500, 500));
      await land(container, remote, page, contentRevision: 3);

      server.teammateEdit(
          link.id, _eachAgent((agent) => agent['weapon'] = 'vandal'));
      remote.setSnapshot(serverSnapshot(page, server.rows, 4));
      await settleSync(container, 4);
      expect(
        container.read(lineUpProvider).originById(link.originId)!.agent.weapon,
        WeaponType.vandal,
      );

      container.read(actionProvider.notifier).undoAction();

      final origin = container.read(lineUpProvider).originById(link.originId)!;
      expect(origin.agent.position, placedAt);
      expect(origin.agent.weapon, WeaponType.vandal);
      final patch =
          desiredOps(container, page).values.whereType<LineupPatchOp>().single;
      final sent =
          _entry(cloudPayloadData(patch.payload), 'origins', link.originId);
      expect((sent['agent'] as Map)['weapon'], 'vandal');
      await _settle();
    });

    test('an edit before a deletion stays undoable after the deletion lands',
        () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      final lineUps = container.read(lineUpProvider.notifier);
      const moved = Offset(500, 500);

      lineUps.updateOriginAgentPosition(link.originId, moved);
      lineUps.deleteOrigin(link.originId);
      final after = await land(container, remote, page, contentRevision: 3);
      expect(after, isEmpty);
      expect(server.row(link.id).deleted, isTrue);

      final history = container.read(actionProvider.notifier);
      Offset? originPosition() => container
          .read(lineUpProvider)
          .originById(link.originId)
          ?.agent
          .position;

      history.undoAction();
      expect(originPosition(), moved);
      history.undoAction();
      expect(originPosition(), placedAt);
      history.redoAction();
      expect(originPosition(), moved);
      history.redoAction();
      expect(originPosition(), isNull);
      await _settle();
    });

    /// Places lineup A, then B from a second origin into A's landing, each
    /// link named, the way the editor does.
    (LineUpLink, LineUpLink) placeFanIn(ProviderContainer container) {
      final a = place(container);
      final lineUps = container.read(lineUpProvider.notifier)
        ..updateLink(a.copyWith(name: 'From heaven'))
        ..startToLanding(a.landingId);
      lineUps.setDraftAgent(PlacedAgent(
        id: 'agent-y',
        type: AgentType.sova,
        position: const Offset(150, 150),
      ));
      final b = lineUps.commitPlacement(name: 'From mid')!;
      expect(b.landingId, a.landingId, reason: 'B fans in to A\'s landing');
      return (container.read(lineUpProvider).linkById(a.id)!, b);
    }

    /// Places lineup A, then B from A's origin to a second landing, each
    /// link named, the way the editor does.
    (LineUpLink, LineUpLink) placeFanOut(ProviderContainer container) {
      final a = place(container);
      final lineUps = container.read(lineUpProvider.notifier)
        ..updateLink(a.copyWith(name: 'Short'))
        ..startFromOrigin(a.originId);
      lineUps.setDraftAbility(PlacedAbility(
        id: 'ability-y',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(450, 450),
      ));
      final b = lineUps.commitPlacement(name: 'Long')!;
      expect(b.originId, a.originId, reason: 'B fans out from A\'s origin');
      return (container.read(lineUpProvider).linkById(a.id)!, b);
    }

    List<(String, String, String, String)> linkShape(LineUpState state) => [
          for (final link in state.links)
            (link.id, link.originId, link.landingId, link.name),
        ];

    test('a fan-in lineup keeps its shared landing, ids and names', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanIn(container);
      final before = container.read(lineUpProvider);
      final originIds = before.origins.map((origin) => origin.id).toList();

      final lineups = await land(container, remote, page, contentRevision: 2);

      // One row for the group, holding the landing once, named after its
      // smaller lineup id.
      final group = firstOf([a.id, b.id]);
      expect(_groupsOf(lineups), {
        group: {
          'origins': [a.originId, b.originId],
          'landings': [a.landingId],
          'links': [a.id, b.id],
        },
      });
      expect(groupOf(container, page, b.id), group);

      final hydrated = container.read(lineUpProvider);
      expect(hydrated.origins.map((origin) => origin.id), originIds);
      expect(hydrated.landings.single.id, a.landingId);
      expect(linkShape(hydrated), [
        (a.id, a.originId, a.landingId, 'From heaven'),
        (b.id, b.originId, a.landingId, 'From mid'),
      ]);
      expect(desiredOps(container, page), isEmpty);
      await _settle();
    });

    Map<String, List<String>> lineupOrder(LineUpState state) => {
          'origins': [for (final origin in state.origins) origin.id],
          'landings': [for (final landing in state.landings) landing.id],
          'links': [for (final link in state.links) link.id],
        };

    var placedFrom = 0;
    LineUpLink placeFrom(ProviderContainer container, String originId) {
      final lineUps = container.read(lineUpProvider.notifier)
        ..startFromOrigin(originId);
      lineUps.setDraftAbility(PlacedAbility(
        id: 'ability-from-${placedFrom++}',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(320, 320),
      ));
      return lineUps.commitPlacement()!;
    }

    LineUpLink placeInto(ProviderContainer container, String landingId) {
      final lineUps = container.read(lineUpProvider.notifier)
        ..startToLanding(landingId);
      lineUps.setDraftAgent(PlacedAgent(
        id: 'agent-into-${placedFrom++}',
        type: AgentType.sova,
        position: const Offset(150, 150),
      ));
      return lineUps.commitPlacement()!;
    }

    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        openMerging() async {
      final opened = await openEmpty();
      server.mergesByField = true;
      return opened;
    }

    test(
        'a lineup from a standing spot already there lands as the editor '
        'shows it', () async {
      final (container, remote, page) = await openMerging();
      final a1 = place(container);
      final b1 = place(container);
      await land(container, remote, page, contentRevision: 2);

      final a2 = placeFrom(container, a1.originId);
      final drawn = lineupOrder(container.read(lineUpProvider));
      expect(drawn['links'], [a1.id, a2.id, b1.id]);
      final ops = lineupOps(desiredOps(container, page));
      expect(ops.keys, [keyOf(page, groupOf(container, page, a1.id))]);
      final patch = ops.values.single as LineupPatchOp;
      expect(
        _entries(cloudPayloadData(patch.payload), 'links')
            .map((link) => link['id']),
        [a1.id, a2.id],
      );

      await land(container, remote, page, contentRevision: 3);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    Future<(LineUpLink, LineUpLink, LineUpLink, LineUpLink)> landJoinedRow(
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      RemotePage page,
    ) async {
      final a = place(container);
      final b = placeFrom(container, a.originId);
      final c = placeInto(container, b.landingId);
      final d = placeFrom(container, a.originId);
      await land(container, remote, page, contentRevision: 2);
      expect(
        lineupOrder(container.read(lineUpProvider))['links'],
        [a.id, b.id, c.id, d.id],
      );
      container.read(lineUpProvider.notifier).deleteLink(b.id);
      return (a, b, c, d);
    }

    test('deleting the lineup that joined a row keeps the row and its order',
        () async {
      final (container, remote, page) = await openMerging();
      final (a, _, c, d) = await landJoinedRow(container, remote, page);

      final drawn = lineupOrder(container.read(lineUpProvider));
      expect(drawn['links'], [a.id, c.id, d.id]);
      final group = groupOf(container, page, a.id);
      expect(lineupOps(desiredOps(container, page)).keys, [keyOf(page, group)]);

      final lineups = await land(container, remote, page, contentRevision: 3);
      expect(_groupsOf(lineups)[group]!['links'], [a.id, c.id, d.id]);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test('an add queues nothing for a row whose lineups did not change',
        () async {
      final (container, remote, page) = await openMerging();
      final (a, _, _, _) = await landJoinedRow(container, remote, page);
      await land(container, remote, page, contentRevision: 3);
      final e = place(container);
      await land(container, remote, page, contentRevision: 4);
      expect(lineupOps(desiredOps(container, page)), isEmpty);

      placeFrom(container, e.originId);

      final ops = lineupOps(desiredOps(container, page));
      expect(ops.keys, [keyOf(page, groupOf(container, page, e.id))]);
      expect(ops.keys,
          isNot(contains(keyOf(page, groupOf(container, page, a.id)))));
      final drawn = lineupOrder(container.read(lineUpProvider));
      await land(container, remote, page, contentRevision: 5);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test('an undone deletion of a whole row lands back in its place', () async {
      final (container, remote, page) = await openMerging();
      final a1 = place(container);
      final a2 = placeFrom(container, a1.originId);
      final b1 = place(container);
      final c1 = place(container);
      await land(container, remote, page, contentRevision: 2);
      final placed = lineupOrder(container.read(lineUpProvider));
      expect(placed['links'], [a1.id, a2.id, b1.id, c1.id]);

      container.read(lineUpProvider.notifier).deleteLink(b1.id);
      await land(container, remote, page, contentRevision: 3);
      expect(server.row(groupOf(container, page, b1.id)).deleted, isTrue);
      container.read(actionProvider.notifier).undoAction();
      expect(lineupOrder(container.read(lineUpProvider)), placed);

      await land(container, remote, page, contentRevision: 4);
      expect(lineupOrder(container.read(lineUpProvider)), placed);
      await _settle();
    });

    test('a lineup an undo restores into its row comes back last in it',
        () async {
      final (container, remote, page) = await openMerging();
      final a = place(container);
      final b = placeFrom(container, a.originId);
      await land(container, remote, page, contentRevision: 2);
      container.read(lineUpProvider.notifier).deleteLink(a.id);
      await land(container, remote, page, contentRevision: 3);

      container.read(actionProvider.notifier).undoAction();
      final drawn = lineupOrder(container.read(lineUpProvider));
      final lineups = await land(container, remote, page, contentRevision: 4);

      expect(drawn['links'], [b.id, a.id]);
      expect(
        _groupsOf(lineups)[groupOf(container, page, a.id)]!['links'],
        [b.id, a.id],
      );
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test(
        'undo and redo over and over, with lineups added between, land as '
        'the editor shows them', () async {
      final (container, remote, page) = await openMerging();
      final history = container.read(actionProvider.notifier);
      final a = place(container);
      final a2 = placeFrom(container, a.originId);
      final b = place(container);
      var revision = 2;
      Future<void> landed(String step) async {
        final drawn = lineupOrder(container.read(lineUpProvider));
        await land(container, remote, page, contentRevision: revision++);
        expect(
          lineupOrder(container.read(lineUpProvider)),
          drawn,
          reason: step,
        );
        expect(
          [
            for (final link
                in lineUpGraphFromRemoteLineups(server.liveRows).links)
              link.id,
          ],
          drawn['links'],
          reason: step,
        );
      }

      await landed('placed');
      container.read(lineUpProvider.notifier).deleteLink(a.id);
      await landed('deleted A');
      history.undoAction();
      await landed('undo');
      history.redoAction();
      await landed('redo');
      placeFrom(container, a2.originId);
      await landed('added after A2');
      history.undoAction();
      await landed('undo the add');
      history.undoAction();
      await landed('undo the delete again');
      placeFrom(container, b.originId);
      await landed('added to B');
      history.undoAction();
      await landed('undo the add to B');
      history.redoAction();
      await landed('redo the add to B');
      await _settle();
    });

    List<String> serverOrder() => [
          for (final link
              in lineUpGraphFromRemoteLineups(server.liveRows).links)
            link.id,
        ];

    test('two rows with one sort index keep the order the server reads them in',
        () async {
      final (container, remote, page) = await openEmpty([
        _groupRow('page-1', 'zz',
            origins: [_originJson('oz')],
            landings: [_landingJson('lz')],
            links: [_linkJson('zz', originId: 'oz', landingId: 'lz')]),
        _groupRow('page-1', 'aa',
            origins: [_originJson('oa')],
            landings: [_landingJson('la')],
            links: [_linkJson('aa', originId: 'oa', landingId: 'la')]),
      ]);
      server.mergesByField = true;
      expect(
          lineupOrder(container.read(lineUpProvider))['links'], ['zz', 'aa']);

      final added = placeFrom(container, 'oz');
      await _settle();
      final drawn = lineupOrder(container.read(lineUpProvider));
      expect(drawn['links'], ['zz', added.id, 'aa']);
      await land(container, remote, page, contentRevision: 2);
      expect(serverOrder(), drawn['links']);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test('undoing the delete of a standing spot lands as the editor shows it',
        () async {
      final (container, remote, page) = await openEmpty([
        _groupRow('page-1', 'keep', origins: [
          _originJson('o-keep'),
          _originJson('o-gone')
        ], landings: [
          _landingJson('l1'),
          _landingJson('l2')
        ], links: [
          _linkJson('keep', originId: 'o-keep', landingId: 'l1'),
          _linkJson('z', originId: 'o-gone', landingId: 'l1'),
          _linkJson('a', originId: 'o-gone', landingId: 'l2'),
        ]),
      ]);
      server.mergesByField = true;
      container.read(lineUpProvider.notifier).deleteOrigin('o-gone');
      await land(container, remote, page, contentRevision: 2);
      container.read(actionProvider.notifier).undoAction();
      await _settle();
      final drawn = lineupOrder(container.read(lineUpProvider));
      await land(container, remote, page, contentRevision: 3);
      expect(serverOrder(), drawn['links']);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test('undoing a delete before it is sent lands as the editor shows it',
        () async {
      final (container, remote, page) = await openMerging();
      final a = place(container);
      final b = placeFrom(container, a.originId);
      await land(container, remote, page, contentRevision: 2);

      container.read(lineUpProvider.notifier).deleteLink(a.id);
      await _settle();
      container.read(actionProvider.notifier).undoAction();
      await _settle();
      final drawn = lineupOrder(container.read(lineUpProvider));
      await land(container, remote, page, contentRevision: 3);

      expect(serverOrder(), drawn['links']);
      expect(serverOrder(), [a.id, b.id]);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    Iterable<String> mergeFieldsOf(Iterable<StrategyOp> ops) => [
          for (final op in ops)
            if (op is LineupPatchOp) ...?op.merge?.fields,
        ];

    test('a group made here is written whole, in the order the editor shows',
        () async {
      final (container, remote, page) = await openMerging();
      final a = place(container);
      final b = placeFrom(container, a.originId);
      await _settle();

      final drawn = lineupOrder(container.read(lineUpProvider));
      final add = lineupOps(queuedOps()).values.single as LineupAddOp;
      expect(
        _entries(cloudPayloadData(add.payload), 'links').map((l) => l['id']),
        drawn['links'],
      );
      expect(drawn['links'], [a.id, b.id]);
      await land(container, remote, page, contentRevision: 2);
      expect(serverOrder(), drawn['links']);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    test(
        'the order settles in one step after the queue takes the work, which '
        'queues nothing and sends no order', () async {
      final (container, remote, page) = await openMerging();
      final a = place(container);
      final b = placeFrom(container, a.originId);
      await land(container, remote, page, contentRevision: 2);
      container.read(lineUpProvider.notifier).deleteLink(a.id);
      await _settle();

      var changes = 0;
      final listening = container.listen(
        lineUpProvider.select((s) => [for (final link in s.links) link.id]),
        (_, __) => changes++,
      );
      addTearDown(listening.close);
      final syncsBefore = queue.pageSyncCount;
      queue.writeGate = Completer<void>();
      container.read(actionProvider.notifier).undoAction();
      expect(
          lineupOrder(container.read(lineUpProvider))['links'], [b.id, a.id]);
      await _settle();
      expect(lineupOrder(container.read(lineUpProvider))['links'], [b.id, a.id],
          reason: 'the outbox write has not finished');
      queue.writeGate!.complete();
      queue.writeGate = null;
      await _settle();

      expect(
          lineupOrder(container.read(lineUpProvider))['links'], [a.id, b.id]);
      expect(changes, 2, reason: 'the undo, then the one step that settles it');
      expect(queue.pageSyncCount - syncsBefore, 1);
      final queued = lineupOps(queuedOps()).values;
      expect(queued, hasLength(1));
      expect(queued.single, isA<LineupPatchOp>());
      expect((queued.single as LineupPatchOp).merge, isNotNull);
      expect(mergeFieldsOf(queued), isEmpty);
      final drawn = lineupOrder(container.read(lineUpProvider));
      await land(container, remote, page, contentRevision: 3);
      expect(serverOrder(), drawn['links']);
      expect(lineupOrder(container.read(lineUpProvider)), drawn);
      await _settle();
    });

    for (var seed = 0; seed < 12; seed++) {
      test('generated cloud edits settle where the server puts them ($seed)',
          () async {
        final random = Random(seed);
        final (container, remote, page) = await openMerging();
        final history = container.read(actionProvider.notifier);
        final steps = <String>[];
        T pick<T>(List<T> from) => from[random.nextInt(from.length)];
        var revision = 2;
        place(container);
        for (var step = 0; step < 18; step++) {
          final state = container.read(lineUpProvider);
          final lineUps = container.read(lineUpProvider.notifier);
          switch (state.links.isEmpty ? 0 : random.nextInt(8)) {
            case 0:
              place(container);
              steps.add('fresh');
            case 1 || 2:
              placeFrom(container, pick(state.origins).id);
              steps.add('from origin');
            case 3:
              placeInto(container, pick(state.landings).id);
              steps.add('into landing');
            case 4:
              lineUps.deleteLink(pick(state.links).id);
              steps.add('delete lineup');
            case 5:
              lineUps.deleteOrigin(pick(state.origins).id);
              steps.add('delete standing spot');
            case 6:
              history.undoAction();
              steps.add('undo');
            case _:
              history.redoAction();
              steps.add('redo');
          }
          await _settle();
          final reason = 'seed $seed: ${steps.join(', ')}';
          final drawn = lineupOrder(container.read(lineUpProvider));
          if (random.nextInt(3) == 0 && queuedOps().isNotEmpty) {
            await land(container, remote, page, contentRevision: revision++);
            steps.add('landed');
            expect(serverOrder(), drawn['links'], reason: reason);
            expect(lineupOrder(container.read(lineUpProvider)), drawn,
                reason: '$reason, reloaded');
          }
        }
        if (queuedOps().isNotEmpty) {
          await land(container, remote, page, contentRevision: revision++);
        }
        final drawn = lineupOrder(container.read(lineUpProvider));
        expect(serverOrder(), drawn['links'], reason: steps.join(', '));
        await _settle();
      });
    }

    test('a fan-out lineup keeps its shared origin, ids and names', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanOut(container);
      final landingIds = container
          .read(lineUpProvider)
          .landings
          .map((landing) => landing.id)
          .toList();

      final lineups = await land(container, remote, page, contentRevision: 2);

      expect(_groupsOf(lineups), {
        firstOf([a.id, b.id]): {
          'origins': [a.originId],
          'landings': [a.landingId, b.landingId],
          'links': [a.id, b.id],
        },
      });

      final hydrated = container.read(lineUpProvider);
      expect(hydrated.origins.single.id, a.originId);
      expect(hydrated.origins.single.agent.position, placedAt);
      expect(hydrated.landings.map((landing) => landing.id), landingIds);
      expect(linkShape(hydrated), [
        (a.id, a.originId, a.landingId, 'Short'),
        (b.id, a.originId, b.landingId, 'Long'),
      ]);
      expect(desiredOps(container, page), isEmpty);
      await _settle();
    });

    test('moving a shared spot patches its group and nothing else', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanIn(container);
      final other = place(container);
      var lineups = await land(container, remote, page, contentRevision: 2);
      final group = firstOf([a.id, b.id]);
      container.read(lineUpProvider.notifier).updateLink(
          container.read(lineUpProvider).linkById(a.id)!.copyWith(notes: 'x'));
      lineups = await land(container, remote, page, contentRevision: 3);
      expect(
        {for (final row in lineups) row.publicId: row.revision},
        {group: 2, other.id: 1},
      );

      const moved = Offset(320, 340);
      container
          .read(lineUpProvider.notifier)
          .updateLandingPosition(a.landingId, moved);

      final ops = desiredOps(container, page);
      expectLineupRows(ops);
      expect(ops.keys, [keyOf(page, group)]);
      final patch = ops.values.single as LineupPatchOp;
      expect(patch.expectedLineupRevision, 2);
      final landing =
          _entry(cloudPayloadData(patch.payload), 'landings', a.landingId);
      expect((landing['ability'] as Map)['position'],
          {'dx': moved.dx, 'dy': moved.dy});

      lineups = await land(container, remote, page, contentRevision: 4);
      expect(
        {for (final row in lineups) row.publicId: row.revision},
        {group: 3, other.id: 1},
      );
      Offset landingAt(RemoteLineup row) {
        final ability = _entries(cloudPayloadData(row.payload), 'landings')
            .single['ability'] as Map;
        final position = ability['position'] as Map;
        return Offset((position['dx'] as num).toDouble(),
            (position['dy'] as num).toDouble());
      }

      expect(
        {for (final row in lineups) row.publicId: landingAt(row)},
        {group: moved, other.id: const Offset(300, 300)},
      );
      final hydrated = container.read(lineUpProvider);
      expect(hydrated.landingById(a.landingId)!.ability.position, moved);
      expect(hydrated.landings, hasLength(2));
      expect(desiredOps(container, page), isEmpty);
      await _settle();
    });

    test('undoing a deletion rejoins the surviving shared landing', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanIn(container);
      var lineups = await land(container, remote, page, contentRevision: 2);
      final group = firstOf([a.id, b.id]);
      container.read(lineUpProvider.notifier).deleteOrigin(a.originId);
      lineups = await land(container, remote, page, contentRevision: 3);
      expect(_groupsOf(lineups), {
        group: {
          'origins': [b.originId],
          'landings': [a.landingId],
          'links': [b.id],
        },
      });

      container.read(actionProvider.notifier).undoAction();

      final restored = container.read(lineUpProvider);
      expect(restored.landings.single.id, a.landingId);
      expect(linkShape(restored), [
        (b.id, b.originId, a.landingId, 'From mid'),
        (a.id, a.originId, a.landingId, 'From heaven'),
      ]);
      final ops = desiredOps(container, page);
      expectLineupRows(ops);
      expect(ops.keys, [keyOf(page, group)]);
      expect(
        (ops.values.single as LineupPatchOp).expectedLineupRevision,
        server.row(group).revision,
      );
      lineups = await land(container, remote, page, contentRevision: 4);
      expect(_groupsOf(lineups)[group]!['links'], [b.id, a.id]);
      expect(_groupsOf(lineups)[group]!['landings'], [a.landingId]);
      expect(server.row(group).revision, 3);
      expect(linkShape(container.read(lineUpProvider)), hasLength(2));
      await _settle();
    });

    test(
        'deleting a lineup takes the spots nothing else uses and keeps a '
        'shared one', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanIn(container);
      var lineups = await land(container, remote, page, contentRevision: 2);
      final group = firstOf([a.id, b.id]);

      container.read(lineUpProvider.notifier).deleteLink(a.id);

      var graph = container.read(lineUpProvider).graph;
      expect(graph.origins.map((origin) => origin.id), [b.originId]);
      expect(graph.landings.map((landing) => landing.id), [a.landingId]);
      final ops = desiredOps(container, page);
      expect(ops.keys, [keyOf(page, group)]);
      expect(ops.values.single, isA<LineupPatchOp>());
      lineups = await land(container, remote, page, contentRevision: 3);
      expect(_groupsOf(lineups), {
        group: {
          'origins': [b.originId],
          'landings': [a.landingId],
          'links': [b.id],
        },
      });
      graph = container.read(lineUpProvider).graph;
      expect(graph.links.map((link) => link.id), [b.id]);
      expect(graph.landings.map((landing) => landing.id), [a.landingId]);

      container.read(lineUpProvider.notifier).deleteLink(b.id);
      graph = container.read(lineUpProvider).graph;
      expect(graph.origins, isEmpty);
      expect(graph.landings, isEmpty);
      expect(desiredOps(container, page).values.single, isA<LineupDeleteOp>());
      lineups = await land(container, remote, page, contentRevision: 4);
      expect(lineups, isEmpty);
      expect(server.row(group).deleted, isTrue);
      expect(container.read(lineUpProvider).graph.landings, isEmpty);
      await _settle();
    });

    test(
        'a teammate editing the other lineup of a group first makes my edit '
        'a conflict that overwrites neither', () async {
      final (container, remote, page) = await openEmpty();
      final (a, b) = placeFanIn(container);
      await land(container, remote, page, contentRevision: 2);
      final group = firstOf([a.id, b.id]);
      final key = keyOf(page, group);
      container
          .read(lineUpProvider.notifier)
          .updateLink(container.read(lineUpProvider).linkById(a.id)!.copyWith(
                notes: 'jump throw',
              ));
      await _settle();
      // The group's row is written, against the revision both started from.
      final mine = queuedOps();
      expect(
        mine.keys.where((key) => key.kind == EntitySyncKeyKind.lineup),
        [key],
      );
      expect((mine[key]! as LineupPatchOp).expectedLineupRevision, 1);

      server.teammateEdit(group,
          (data) => _entry(data, 'links', b.id)['notes'] = 'teammate notes');
      send(remote, page, queuedOps(), contentRevision: 3);
      for (var i = 0; i < 10; i++) {
        await _settle();
      }

      expect(
        queue.state.lastAckBatch
            .singleWhere((acked) => acked.entityKey == key)
            .ack,
        isA<RejectedOpAck>().having((ack) => ack.rejectionReason, 'reason',
            OpRejectionReason.revisionMismatch),
      );
      final stored = server.row(group);
      expect(stored.revision, 2);
      expect(_linkIn(stored.payload, b.id)['notes'], 'teammate notes');
      expect(_linkIn(stored.payload, a.id)['notes'], '');
      expect(
          container.read(lineUpProvider).linkById(a.id)!.notes, 'jump throw');
      expect(queue.state.attentionByEntityKey.keys, [key]);
      expect(container.read(strategyConflictProvider), hasLength(1));
      await _settle();
    });

    test('a stale edit to a lineup a teammate changed conflicts', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      container
          .read(lineUpProvider.notifier)
          .updateLink(link.copyWith(notes: 'mine'));
      await _settle();
      final key = keyOf(page, link.id);
      final mine = queuedOps()[key]! as LineupPatchOp;
      expect(mine.expectedLineupRevision, 1);

      server.teammateEdit(
          link.id, _eachLink((link) => link['notes'] = 'theirs'));
      remote.setSnapshot(serverSnapshot(page, server.rows, 3));
      await _settle();
      // Still checked against the version the user saw: never re-based onto
      // theirs, which would overwrite it in silence.
      expect(
        (queuedOps()[key]! as LineupPatchOp).expectedLineupRevision,
        1,
      );

      send(remote, page, queuedOps(), contentRevision: 3);
      await _settle();
      expect(
        queue.state.lastAckBatch
            .singleWhere((acked) => acked.entityKey == key)
            .ack,
        isA<RejectedOpAck>().having((ack) => ack.rejectionReason, 'reason',
            OpRejectionReason.revisionMismatch),
      );
      expect(_onlyLinkIn(server.row(link.id).payload)['notes'], 'theirs');
      expect(container.read(lineUpProvider).links.single.notes, 'mine');
      expect(queue.state.needsAttention, isTrue);
      expect(queue.state.attentionByEntityKey.keys, [key]);
      expect(container.read(strategyConflictProvider), hasLength(1));

      final resolved = await container
          .read(strategyPageSessionProvider.notifier)
          .useCloudVersionsForRejected();
      await _settle();
      expect(resolved, isTrue);
      expect(container.read(lineUpProvider).links.single.notes, 'theirs');
      expect(queue.state.attentionByEntityKey, isEmpty);
      expect(
        queuedOps().keys.where((key) => key.kind == EntitySyncKeyKind.lineup),
        isEmpty,
      );
    });

    test(
        'deleting a spot while a teammate adds a lineup to its group is '
        'refused, and theirs stays whole', () async {
      final (container, remote, page) = await openEmpty();
      final first = place(container);
      await land(container, remote, page, contentRevision: 2);
      final key = keyOf(page, first.id);

      // A teammate's lineup from the same origin lands in the origin's
      // group; this canvas has not drawn it yet.
      server.teammateEdit(first.id, (data) {
        (data['landings'] as List)
            .add(_landingJson('their-landing', const Offset(80, 80)));
        (data['links'] as List).add(_linkJson('their-link',
            originId: first.originId,
            landingId: 'their-landing',
            name: 'Theirs'));
      });

      // The user deletes the origin, which takes their only lineup on it:
      // the group, as they see it, is gone.
      container.read(lineUpProvider.notifier).deleteOrigin(first.originId);
      await _settle();
      final sent = queuedOps();
      expect(lineupOps(sent).keys, [key]);
      expect(lineupOps(sent).values.single, isA<LineupDeleteOp>());

      // The server refuses the delete: the group changed since. Their
      // lineup is untouched and the user's delete waits.
      send(remote, page, sent, contentRevision: 3);
      for (var i = 0; i < 10; i++) {
        await _settle();
      }
      expect(server.row(first.id).deleted, isFalse);
      expect(server.row(first.id).revision, 2);
      expect(queue.state.attentionByEntityKey.keys, [key]);

      final resolved = await container
          .read(strategyPageSessionProvider.notifier)
          .useCloudVersionsForRejected();
      await _settle();
      expect(resolved, isTrue);
      final graph = container.read(lineUpProvider).graph;
      expect(graph.links.map((link) => link.id), [first.id, 'their-link']);
      expect(graph.origins.map((origin) => origin.id), [first.originId]);
      expect(graph.origins.single.agent.position, placedAt);
      expect(graph.landings.map((landing) => landing.id),
          [first.landingId, 'their-landing']);
      expect(queue.state.attentionByEntityKey, isEmpty);
      expect(desiredOps(container, page), isEmpty);
      await _settle();
    });

    test(
        'a lineup placed from an origin whose group a teammate deleted '
        'meanwhile waits in attention, nothing lost', () async {
      final (container, remote, page) = await openEmpty();
      final first = place(container);
      await land(container, remote, page, contentRevision: 2);
      final key = keyOf(page, first.id);

      final lineUps = container.read(lineUpProvider.notifier)
        ..startFromOrigin(first.originId);
      lineUps.setDraftAbility(PlacedAbility(
        id: 'ability-y',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(500, 500),
      ));
      // ...while a teammate deletes that lineup's group, origin included.
      // The placement holds the group, so the canvas keeps it as it was.
      server.teammateDelete(first.id);
      remote.setSnapshot(serverSnapshot(page, server.rows, 3));
      await _settle();
      expect(container.read(lineUpProvider).linkById(first.id), isNotNull);
      expect(desiredOps(container, page), isNot(contains(key)));

      final second = lineUps.commitPlacement()!;
      await _settle();

      // The new lineup joins the origin's group: the group's row, as the user
      // has it, against the revision they saw, not the teammate's tombstone.
      final queued = lineupOps(queuedOps());
      expect(groupOf(container, page, second.id), first.id);
      expect(queued.keys, [key]);
      final patch = queued.values.single as LineupPatchOp;
      expect(patch.expectedLineupRevision, 1);
      final data = cloudPayloadData(patch.payload);
      expect(_entries(data, 'origins').single['id'], first.originId);
      expect(_entries(data, 'links').map((link) => link['id']),
          [first.id, second.id]);

      // The server refuses it as deleted: the teammate's delete stands, and
      // the user's lineups wait, still on screen, for them to choose.
      send(remote, page, queuedOps(), contentRevision: 4);
      for (var i = 0; i < 10; i++) {
        await _settle();
      }
      expect(
        queue.state.lastAckBatch
            .singleWhere((acked) => acked.entityKey == key)
            .ack,
        isA<RejectedOpAck>().having(
            (ack) => ack.rejectionReason, 'reason', OpRejectionReason.deleted),
      );
      expect(server.row(first.id).deleted, isTrue);
      expect(server.liveRows, isEmpty);
      expect(queue.state.attentionByEntityKey.keys, [key]);
      expect(container.read(lineUpProvider).links.map((link) => link.id),
          [first.id, second.id]);
      await _settle();
    });

    test('each lineup action undoes after hydration, one write at a time',
        () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      var contentRevision = 2;
      var lineups = await land(container, remote, page,
          contentRevision: contentRevision++);
      Future<void> landNext() async {
        lineups = await land(container, remote, page,
            contentRevision: contentRevision++);
      }

      final lineUps = container.read(lineUpProvider.notifier);
      LineUpState state() => container.read(lineUpProvider);
      lineUps.updateLink(state().linkById(link.id)!.copyWith(name: 'Heaven'));
      await landNext();
      lineUps.updateOriginAgentPosition(link.originId, const Offset(500, 500));
      await landNext();
      lineUps.updateLandingPosition(link.landingId, const Offset(320, 340));
      await landNext();
      lineUps.updateLandingAbilityVisualState(
        landingId: link.landingId,
        visualState: state()
            .landingById(link.landingId)!
            .ability
            .visualState
            .copyWith(showRangeOutline: false),
      );
      await landNext();
      lineUps.setOriginWeapon(link.originId, WeaponType.vandal);
      await landNext();
      expect(state().linkById(link.id)!.name, 'Heaven');

      final key = keyOf(page, link.id);
      final history = container.read(actionProvider.notifier);
      Future<StrategyOp> undoAndLand() async {
        history.undoAction();
        final ops = desiredOps(container, page);
        expectLineupRows(ops);
        expect(ops.keys, [key]);
        await landNext();
        return ops.values.single;
      }

      expect(await undoAndLand(), isA<LineupPatchOp>());
      expect(state().originById(link.originId)!.agent.weapon,
          isNot(WeaponType.vandal));
      expect(await undoAndLand(), isA<LineupPatchOp>());
      expect(
        state()
            .landingById(link.landingId)!
            .ability
            .visualState
            .showRangeOutline,
        isTrue,
      );
      expect(await undoAndLand(), isA<LineupPatchOp>());
      expect(state().landingById(link.landingId)!.ability.position,
          const Offset(300, 300));
      expect(await undoAndLand(), isA<LineupPatchOp>());
      expect(state().originById(link.originId)!.agent.position, placedAt);
      expect(await undoAndLand(), isA<LineupPatchOp>());
      expect(state().linkById(link.id)!.name, '');
      expect(await undoAndLand(), isA<LineupDeleteOp>());
      expect(state().links, isEmpty);
      expect(lineups, isEmpty);

      history.redoAction();
      expect(state().links.single.id, link.id);
      expect(state().landings.single.id, link.landingId);
      expect(state().origins.single.id, link.originId);
      await _settle();
    });

    test('undoing a notes edit keeps an image a teammate added', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      container
          .read(lineUpProvider.notifier)
          .updateLink(link.copyWith(notes: 'jump throw'));
      await land(
        container,
        remote,
        page,
        contentRevision: 3,
        teammate: _eachLink((link) {
          link['images'] = [
            {'id': 'teammate-image', 'fileExtension': '.png'},
          ];
        }),
      );
      expect(
        container.read(lineUpProvider).links.single.images.map((i) => i.id),
        ['teammate-image'],
      );

      container.read(actionProvider.notifier).undoAction();

      final restored = container.read(lineUpProvider).links.single;
      expect(restored.notes, '');
      expect(restored.images.map((image) => image.id), ['teammate-image']);
      final patch =
          desiredOps(container, page).values.whereType<LineupPatchOp>().single;
      final item = _linkIn(patch.payload, link.id);
      expect(patch.lineupPublicId, link.id);
      expect(item['notes'], '');
      expect(
        (item['images'] as List).map((image) => (image as Map)['id']),
        ['teammate-image'],
      );
      await _settle();
    });

    List<String> imageIds(ProviderContainer container) => container
        .read(lineUpProvider)
        .links
        .single
        .images
        .map((image) => image.id)
        .toList();

    List<SimpleImageData> images(List<String> ids) => [
          for (final id in ids) SimpleImageData(id: id, fileExtension: '.png'),
        ];

    test('undo and redo of image removals keep the image order', () async {
      final (container, remote, page) = await openEmpty();
      final placed = place(container);
      final lineUps = container.read(lineUpProvider.notifier);
      lineUps.updateLink(placed.copyWith(images: images(['a', 'b', 'c', 'd'])));
      await land(container, remote, page, contentRevision: 2);
      lineUps.updateLink(container
          .read(lineUpProvider)
          .links
          .single
          .copyWith(images: images(['b', 'c', 'd'])));
      lineUps.updateLink(container
          .read(lineUpProvider)
          .links
          .single
          .copyWith(images: images(['d'])));
      await land(container, remote, page, contentRevision: 3);
      final history = container.read(actionProvider.notifier);

      history.undoAction();
      expect(imageIds(container), ['b', 'c', 'd']);
      history.undoAction();
      expect(imageIds(container), ['a', 'b', 'c', 'd']);
      final patch =
          desiredOps(container, page).values.whereType<LineupPatchOp>().single;
      expect(
        (_onlyLinkIn(patch.payload)['images'] as List)
            .map((image) => (image as Map)['id']),
        ['a', 'b', 'c', 'd'],
      );
      history.redoAction();
      expect(imageIds(container), ['b', 'c', 'd']);
      history.redoAction();
      expect(imageIds(container), ['d']);
      history.undoAction();
      history.undoAction();
      expect(imageIds(container), ['a', 'b', 'c', 'd']);
      await _settle();
    });

    test('undoing an image removal keeps an image a teammate added between',
        () async {
      final (container, remote, page) = await openEmpty();
      final placed = place(container);
      final lineUps = container.read(lineUpProvider.notifier);
      lineUps.updateLink(placed.copyWith(images: images(['a', 'b', 'c'])));
      await land(container, remote, page, contentRevision: 2);
      lineUps.updateLink(container
          .read(lineUpProvider)
          .links
          .single
          .copyWith(images: images(['a', 'c'])));
      await land(
        container,
        remote,
        page,
        contentRevision: 3,
        teammate: _eachLink((link) {
          (link['images'] as List)
              .insert(1, {'id': 'x', 'fileExtension': '.png'});
        }),
      );
      expect(imageIds(container), ['a', 'x', 'c']);
      final history = container.read(actionProvider.notifier);

      history.undoAction();
      expect(imageIds(container), ['a', 'x', 'b', 'c']);
      history.redoAction();
      expect(imageIds(container), ['a', 'x', 'c']);
      history.undoAction();
      expect(imageIds(container), ['a', 'x', 'b', 'c']);
      await _settle();
    });

    test('undoing a visibility toggle keeps a teammate toggle', () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      final landing = container.read(lineUpProvider).landings.single;
      container.read(lineUpProvider.notifier).updateLandingAbilityVisualState(
            landingId: link.landingId,
            visualState:
                landing.ability.visualState.copyWith(showRangeOutline: false),
          );
      await land(
        container,
        remote,
        page,
        contentRevision: 3,
        teammate: _eachAbility((ability) {
          (ability['visualState'] as Map)['showRangeFill'] = false;
        }),
      );

      container.read(actionProvider.notifier).undoAction();

      final visual = container
          .read(lineUpProvider)
          .landingById(link.landingId)!
          .ability
          .visualState;
      expect(visual.showRangeOutline, isTrue);
      expect(visual.showRangeFill, isFalse);
      await _settle();
    });

    test('an ack refresh that already holds a teammate change shows it',
        () async {
      final (container, remote, page) = await openEmpty();
      final link = place(container);
      await land(container, remote, page, contentRevision: 2);
      const moved = Offset(500, 500);
      container
          .read(lineUpProvider.notifier)
          .updateOriginAgentPosition(link.originId, moved);
      await land(
        container,
        remote,
        page,
        contentRevision: 3,
        teammate: _eachAgent((agent) => agent['weapon'] = 'vandal'),
      );

      final origin = container.read(lineUpProvider).originById(link.originId)!;
      expect(origin.agent.position, moved);
      expect(origin.agent.weapon, WeaponType.vandal);
      final ops = desiredOps(container, page);
      expect(ops[keyOf(page, link.id)], isNull);
      await _settle();
    });

    test('an ack while another page is active does not revive the old lineup',
        () async {
      final first = _page('page-1', 0);
      final second = _page('page-2', 1);
      final secondSnapshot = _pageSnapshot(second, settings: settingsFor(9));
      final remote = _FakeRemoteEditorNotifier(
        _editorSnapshot(
          pages: [first, second],
          activePage: _pageSnapshot(first, settings: settingsFor(1)),
        ),
        pageCatalog: {
          first.publicId: _pageSnapshot(first, settings: settingsFor(1)),
          second.publicId: secondSnapshot,
        },
      );
      queue = _FakeStrategyOpQueueNotifier();
      server = _FakeServer(first.publicId);
      final container = await _cloudContainer(remote: remote, queue: queue);
      final session = container.read(strategyPageSessionProvider.notifier);
      await session.initializeForStrategy(
        strategyId: 'cloud-strategy',
        source: StrategySource.cloud,
        selectFirstPageIfNeeded: true,
      );
      final link = place(container);
      await _settle();
      var ops = queuedOps();
      var acks = server.applyBatch(ops.values);
      remote.initialSnapshot =
          serverSnapshot(first, server.rows, 2, pages: [first, second]);
      remote.pageCatalog[first.publicId] = remote.initialSnapshot.activePage!;
      queue.answer(ops, acks);
      await settleSync(container, 2);

      const moved = Offset(500, 500);
      container
          .read(lineUpProvider.notifier)
          .updateOriginAgentPosition(link.originId, moved);
      await session.setActivePage(second.publicId);
      await _settle();
      expect(container.read(strategySettingsProvider).agentSize, 39);

      // Page 1's move lands with a teammate's weapon change while page 2 is
      // on screen.
      ops = queuedOps();
      expect(ops.keys.where((key) => key.pageId == first.publicId), isNotEmpty);
      acks = server.applyBatch(ops.values);
      server.teammateEdit(
          link.id, _eachAgent((agent) => agent['weapon'] = 'vandal'));
      remote.pageCatalog[first.publicId] = _pageSnapshot(
        first,
        settings: settingsFor(3),
        contentRevision: 3,
        lineups: server.rows,
      );
      remote.initialSnapshot = _editorSnapshot(
        pages: [first, second],
        activePage: secondSnapshot,
      );
      queue.answer(ops, acks);
      await settleSync(container, 9);

      await session.setActivePage(first.publicId);
      await settleSync(container, 3);

      final origin = container.read(lineUpProvider).originById(link.originId)!;
      expect(origin.agent.position, moved);
      expect(origin.agent.weapon, WeaponType.vandal);
      expect(
        desiredOps(container, first)[keyOf(first, link.id)],
        isNull,
      );
      await _settle();
    });

    const newer = Offset(330, 330);

    /// Lineups A ('Heaven') and B ('Mid') from their own origins into one
    /// landing at [newer]: one group, its row `link-a` at revision 7.
    RemoteLineup fanIn(String pageId) => _groupRow(
          pageId,
          'link-a',
          origins: [
            _originJson('origin-a'),
            _originJson('origin-b', const Offset(60, 20)),
          ],
          landings: [_landingJson('landing', newer)],
          links: [
            _linkJson('link-a',
                originId: 'origin-a', landingId: 'landing', name: 'Heaven'),
            _linkJson('link-b',
                originId: 'origin-b', landingId: 'landing', name: 'Mid'),
          ],
          revision: 7,
        );

    List<(String, String, String)> drawnLinks(ProviderContainer container) => [
          for (final link in container.read(lineUpProvider).links)
            (link.id, link.originId, link.landingId),
        ];

    test('opening a page with a shared landing writes no lineup', () async {
      final (container, remote, page) = await openEmpty([fanIn('page-1')]);
      await _settle();
      expect(container.read(lineUpProvider).landings.map((l) => l.id),
          ['landing']);
      expect(drawnLinks(container), [
        ('link-a', 'origin-a', 'landing'),
        ('link-b', 'origin-b', 'landing'),
      ]);
      expect(lineupOps(queuedOps()), isEmpty);

      remote.setSnapshot(serverSnapshot(page, server.rows, 2));
      await settleSync(container, 2);
      expect(lineupOps(queuedOps()), isEmpty);
      expect(server.received, isEmpty);
    });

    /// The live read of the page [openOnRealQueue] opened.
    late _FakeRemoteEditorNotifier liveRead;

    /// Opens [page] on the real queue, its outbox kept in [store], which
    /// sends to [server] through [repository] and reads it back after every
    /// batch. A batch waits for [hold] while it is set. The queue reaches
    /// the server while [_online] holds. Returns the container and the
    /// batches sent. The live read's strategy header is [server]'s; it names
    /// [themeProfileId], if given.
    Future<(ProviderContainer, List<List<StrategyOp>>)> openOnRealQueue(
      RemotePage page, {
      DurableStrategyOutboxStore? store,
      Completer<void>? hold,
      List<RemotePage> otherPages = const [],
      Map<String, List<RemoteElement>> otherElements = const {},
      Map<String, List<RemoteLineup>> otherLineups = const {},
      String? themeProfileId,
      bool online = true,
      CloudMediaUploadQueueNotifier Function()? mediaQueue,
      List<Override> overrides = const [],
    }) async {
      final others = {
        for (final other in otherPages)
          other.publicId: _pageSnapshot(
            other,
            settings: settingsFor(1),
            elements: otherElements[other.publicId] ?? const [],
            lineups: otherLineups[other.publicId] ?? const [],
          ),
      };
      if (themeProfileId != null)
        server.strategyThemeProfileId = themeProfileId;
      var shown = page.publicId;
      RemoteEditorSnapshot read() => _editorSnapshot(
            pages: [
              for (final listed in [page, ...otherPages, ...server.addedPages])
                if (!server.deletedPageIds.contains(listed.publicId)) listed,
            ],
            mapData: server.strategyMap,
            shellRevision: server.strategyRevision,
            themeProfileId: server.strategyThemeProfileId,
            themeOverridePalette: server.strategyThemePalette,
            activePage: others[shown] ??
                _pageSnapshot(
                  page,
                  settings: settingsFor(1),
                  elements: server.elements,
                  lineups: server.rows,
                ),
          );
      final remote = liveRead = _FakeRemoteEditorNotifier(read(), pageCatalog: {
        page.publicId: read().activePage!,
        ...others,
      });
      void reread() {
        for (final added in server.addedPages) {
          remote.pageCatalog[added.publicId] =
              _pageSnapshot(added, settings: settingsFor(1));
        }
        final shownBefore = shown;
        shown = page.publicId;
        remote.pageCatalog[page.publicId] = read().activePage!;
        shown = shownBefore;
        remote.initialSnapshot = read();
      }

      repository = _ServerRepository(server, afterBatch: reread)
        ..hold = hold
        ..readPage = (pageId) => pageId == page.publicId
            ? _pageSnapshot(
                page,
                settings: settingsFor(1),
                elements: server.elements,
                lineups: server.rows,
              )
            : others[pageId]!;
      final container = ProviderContainer(overrides: [
        remoteEditorSnapshotProvider.overrideWith(() => remote),
        durableStrategyOutboxStoreProvider
            .overrideWithValue(store ?? MemoryDurableStrategyOutboxStore()),
        convexStrategyRepositoryProvider.overrideWithValue(repository),
        authProvider.overrideWith(_CloudReadyAuthProvider.new),
        convexConnectionSnapshotProvider
            .overrideWith((ref) => ref.watch(_online)),
        cloudMediaAccountIdProvider.overrideWithValue('account-a'),
        cloudMediaUploadQueueProvider
            .overrideWith(mediaQueue ?? () => _RecordingMediaQueue()),
        ...overrides,
      ]);
      addTearDown(container.dispose);
      container.read(_online.notifier).state = online;
      container.listen(strategyPageSessionProvider, (_, __) {});
      await container.read(remoteEditorSnapshotProvider.future);
      container
          .read(strategyOpQueueProvider.notifier)
          .setActiveStrategy('cloud-strategy', accountId: 'account-a');
      container
          .read(strategyProvider.notifier)
          .setFromState(const StrategyState(
            strategyId: 'cloud-strategy',
            strategyName: 'Cloud Strategy',
            source: StrategySource.cloud,
            storageDirectory: null,
            isOpen: true,
          ));
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      return (container, repository.batches);
    }

    group('a restored upload whose picture the canvas shows', () {
      const assetId = 'page-image';
      const key = (
        accountId: 'account-a',
        strategyPublicId: 'cloud-strategy',
        assetPublicId: assetId,
      );

      List<String> queuedAdds(ProviderContainer container) => [
            for (final pending
                in container.read(strategyOpQueueProvider).pending)
              if (pending.op case ElementAddOp(:final elementPublicId))
                elementPublicId,
          ];

      void paste(ProviderContainer container) =>
          container.read(placedImageProvider.notifier).addImageCopy(PlacedImage(
                id: 'pasted-copy',
                position: const Offset(400, 420),
                aspectRatio: 1.0,
                scale: ImageScalePolicy.defaultWidth,
                fileExtension: '.png',
                assetId: assetId,
              ));

      Future<
          ({
            ProviderContainer container,
            List<List<StrategyOp>> batches,
            MemoryDurableCloudMediaOutboxStore mediaStore,
            Completer<Set<String>?> serverAnswer,
            Completer<void> asked,
          })> openWithRestoredUpload({
        DurableStrategyOutboxStore? store,
        Completer<void>? hold,
      }) async {
        final binding = TestWidgetsFlutterBinding.instance;
        binding.attachRootWidget(binding.wrapWithDefaultView(
          const ToastificationWrapper(
            child: MaterialApp(home: SizedBox.shrink()),
          ),
        ));
        final page = _page('page-1', 0);
        server = _FakeServer(page.publicId);
        final mediaStore = MemoryDurableCloudMediaOutboxStore();
        await mediaStore.put(CloudMediaUploadJob(
          jobId: assetId,
          accountId: 'account-a',
          strategyPublicId: 'cloud-strategy',
          assetPublicId: assetId,
          fileExtension: '.png',
          mimeType: 'image/png',
          updatedAt: DateTime.utc(2026, 9, 3),
        ));
        final serverAnswer = Completer<Set<String>?>();
        final asked = Completer<void>();
        final (container, batches) = await openOnRealQueue(
          page,
          store: store,
          mediaQueue: CloudMediaUploadQueueNotifier.new,
          overrides: [
            durableCloudMediaOutboxStoreProvider.overrideWithValue(mediaStore),
            pendingMediaBytesStoreProvider
                .overrideWithValue(MemoryPendingMediaBytesStore()),
            imageFilesOnDeviceProvider.overrideWithValue(false),
            cloudMediaReferenceLoaderProvider.overrideWithValue((_, __) {
              if (!asked.isCompleted) asked.complete();
              return serverAnswer.future;
            }),
          ],
        );
        await container
            .read(pendingMediaBytesProvider.notifier)
            .put(key, Uint8List.fromList([1, 2, 3]));
        for (var i = 0; i < 10; i++) {
          await _settle();
        }
        return (
          container: container,
          batches: batches,
          mediaStore: mediaStore,
          serverAnswer: serverAnswer,
          asked: asked,
        );
      }

      Future<void> serverAnswersNoReferences(
        ProviderContainer container,
        Completer<Set<String>?> serverAnswer,
        Completer<void> asked,
      ) async {
        final checking = container
            .read(cloudMediaUploadQueueProvider.notifier)
            .retryNow(ignoreBackoff: true);
        await asked.future;
        serverAnswer.complete(<String>{});
        await checking;
      }

      Future<void> expectKept(
        ProviderContainer container,
        MemoryDurableCloudMediaOutboxStore mediaStore,
      ) async {
        expect(
          [
            for (final image in container.read(placedImageProvider).images)
              image.pictureId
          ],
          [assetId],
        );
        expect(
          {
            'jobs': [
              for (final job in mediaStore.load().jobs) job.assetPublicId
            ],
            'bytes': container
                .read(pendingMediaBytesProvider.notifier)
                .bytesFor(key),
          },
          {
            'jobs': [assetId],
            'bytes': [1, 2, 3],
          },
        );
        await _until(
            () => !container.read(cloudMediaUploadQueueProvider).isProcessing);
      }

      test('is kept when the strategy turns view-only while the paste is held',
          () async {
        final (:container, :batches, :mediaStore, :serverAnswer, :asked) =
            await openWithRestoredUpload();
        final editable = liveRead.initialSnapshot;
        paste(container);
        liveRead.failRead();
        for (var i = 0; i < 10; i++) {
          await _settle();
        }
        liveRead.setSnapshot(_editorSnapshot(
          pages: editable.shell.pages,
          activePage: editable.activePage!,
          role: 'viewer',
        ));
        for (var i = 0; i < 10; i++) {
          await _settle();
        }
        expect(
          await container
              .read(strategyPageSessionProvider.notifier)
              .flushCurrentPage(),
          isA<NothingToHandOver>(),
        );

        await serverAnswersNoReferences(container, serverAnswer, asked);

        expect(queuedAdds(container), isEmpty);
        await expectKept(container, mediaStore);
      });
    });
  });

  group('lineup history across rehydration', () {
    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        openWithLineup() async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(
          page,
          lineups: [_lineup(page.publicId, 'lineup-a')],
        ),
      ));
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
      expect(container.read(lineUpProvider).origins.single.id, 'lineup-a');
      return (container, remote, page);
    }

    /// The server accepted the local edit and the page rehydrates from the
    /// new snapshot, keeping history (a cloud ack).
    Future<void> ackAndRehydrate(
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      RemotePage page,
      List<RemoteLineup> lineups,
    ) async {
      container.read(strategySaveStateProvider.notifier).markPersisted();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(page, contentRevision: 2, lineups: lineups),
      ));
      await _settle();
    }

    test('undoing a lineup delete still restores it after an ack', () async {
      final (container, remote, page) = await openWithLineup();

      container.read(lineUpProvider.notifier).deleteOrigin('lineup-a');
      expect(container.read(lineUpProvider).origins, isEmpty);
      await ackAndRehydrate(container, remote, page, const []);
      expect(container.read(lineUpProvider).origins, isEmpty);

      container.read(actionProvider.notifier).undoAction();

      final lineUps = container.read(lineUpProvider);
      expect(lineUps.origins.single.id, 'lineup-a');
      expect(lineUps.links.single.id, 'link-lineup-a');
      expect(lineUps.landings, hasLength(1));

      container.read(actionProvider.notifier).redoAction();
      expect(container.read(lineUpProvider).links, isEmpty);
      await _settle();
    });

    test('undoing a marker move keeps a teammate lineup that arrived since',
        () async {
      final (container, remote, page) = await openWithLineup();
      const moved = Offset(200, 220);

      container
          .read(lineUpProvider.notifier)
          .updateOriginAgentPosition('lineup-a', moved);
      await ackAndRehydrate(container, remote, page, [
        _lineup(page.publicId, 'lineup-a', agentPosition: moved, revision: 2),
        _lineup(page.publicId, 'lineup-b', sortIndex: 1),
      ]);
      expect(
        container.read(lineUpProvider).origins.map((origin) => origin.id),
        ['lineup-a', 'lineup-b'],
      );

      container.read(actionProvider.notifier).undoAction();

      final lineUps = container.read(lineUpProvider);
      expect(
        lineUps.origins.map((origin) => origin.id),
        ['lineup-a', 'lineup-b'],
      );
      expect(
        lineUps.originById('lineup-a')!.agent.position,
        const Offset(10, 20),
      );
      final desired = container
          .read(activePageLiveSyncProvider.notifier)
          .syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId));
      expect(desired, isNotNull);
      expect(desired!.values.whereType<LineupDeleteOp>(), isEmpty);
      expect(
        desired[_lineupKey(page.publicId, 'lineup-a')],
        isA<LineupPatchOp>(),
      );
      expect(
        desired.keys
            .where((key) => key.entityId?.endsWith('lineup-b') ?? false),
        isEmpty,
      );
      await _settle();
    });
  });

  test('unhydrated canvas cannot author a remote lineup deletion', () async {
    final page = _page('page-1', 0);
    final container = await _syncContainer(
      remote: _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(
          page,
          lineups: [_lineup(page.publicId, 'lineup-1')],
        ),
      )),
      queue: _FakeStrategyOpQueueNotifier(),
    );
    container.read(activePageLiveSyncProvider.notifier).setContext(
          strategyPublicId: 'cloud-strategy',
          activePageId: page.publicId,
        );

    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));

    expect(desired, isNull);
  });

  test('new remote lineup is not inferred as a local deletion', () async {
    final page = _page('page-1', 0);
    final before = _editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote'),
    );
    final remote = _FakeRemoteEditorNotifier(before);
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

    container.read(strategySaveStateProvider.notifier).markDirty();
    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        text: 'remote',
        contentRevision: 2,
        lineups: [_lineup(page.publicId, 'lineup-1')],
      ),
    ));

    final desired = container
        .read(activePageLiveSyncProvider.notifier)
        .syncLocalPage(
            strategyPublicId: 'cloud-strategy',
            pageId: page.publicId,
            canvas: _drawn(container, 'cloud-strategy', page.publicId));

    expect(desired, isNotNull);
    expect(
      desired!.keys.where((key) => key.kind == EntitySyncKeyKind.lineup),
      isEmpty,
    );
  });

  test('page switch persists old intent and never waits indefinitely',
      () async {
    final pageOne = _page('page-1', 0);
    final pageTwo = _page('page-2', 1);
    final first = _pageSnapshot(pageOne, text: 'one');
    final second = _pageSnapshot(pageTwo, text: 'two');
    final remote = _FakeRemoteEditorNotifier(
      _editorSnapshot(pages: [pageOne, pageTwo], activePage: first),
      pageCatalog: {'page-1': first, 'page-2': second},
    );
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'text-page-1', position: const Offset(5, 5))..text = 'one',
    ]);
    container
        .read(textDraftProvider.notifier)
        .setDraft('text-page-1', 'unsent draft');

    await session.setActivePage('page-2').timeout(const Duration(seconds: 2));
    expect(session.activePageId, 'page-2');
    expect(remote.selectedPageIds, contains('page-2'));
    expect(container.read(textProvider).single.text, 'two');
    expect(container.read(textDraftProvider), isEmpty);
    expect(
      container.read(strategyOpQueueProvider).pending.any((pending) =>
          pending.op.entityPublicId == 'text-page-1' &&
          pending.op.payload.toString().contains('unsent draft')),
      isTrue,
    );
  });

  test('an edit is not reported handed over while the page cannot be read',
      () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote'),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    expect(await session.flushCurrentPage(), isA<QueuedForServer>());

    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'local', position: const Offset(5, 5))..text = 'edit',
    ]);
    container.read(strategyProvider.notifier).setUnsaved();
    remote.failRead();

    expect(
      await session.flushCurrentPage(),
      isA<HeldOnCanvas>()
          .having((held) => held.reason, 'reason', HeldReason.noServerRead),
    );
  });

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

  test('persisted overlay wins over a late remote active-page base', () async {
    final page = _page('page-1', 0);
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote-before'),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );
    container.read(textProvider.notifier).fromHive([
      PlacedText(id: 'local', position: const Offset(5, 5))
        ..text = 'local-intent',
    ]);
    await session.handOverForSyncStatus();

    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(page, text: 'remote-after'),
    ));
    await _settle();
    expect(container.read(textProvider).single.text, 'local-intent');
    expect(container.read(strategyOpQueueProvider).pending, isNotEmpty);
  });

  test(
      'collaborator edits stay based on the page this client actually hydrated',
      () async {
    final page = _page('page-1', 0);
    const localTextId = 'local-text';
    const collaboratorTextId = 'collaborator-text';
    final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        elements: [
          _textElement(
            page.publicId,
            localTextId,
            'shared-before',
            worldSized: true,
          ),
          _textElement(
            page.publicId,
            collaboratorTextId,
            'collaborator-before',
            sortIndex: 1,
            worldSized: true,
          ),
        ],
      ),
    ));
    final queue = _FakeStrategyOpQueueNotifier();
    final container = await _cloudContainer(remote: remote, queue: queue);
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'cloud-strategy',
      source: StrategySource.cloud,
      selectFirstPageIfNeeded: true,
    );

    container.read(textProvider.notifier).commitText(
          localTextId,
          'this-client-edit',
        );
    await _settle();

    remote.setSnapshot(_editorSnapshot(
      pages: [page],
      activePage: _pageSnapshot(
        page,
        elements: [
          _textElement(
            page.publicId,
            localTextId,
            'collaborator-winner',
            revision: 2,
            worldSized: true,
          ),
          _textElement(
            page.publicId,
            collaboratorTextId,
            'collaborator-after',
            revision: 2,
            sortIndex: 1,
            worldSized: true,
          ),
        ],
      ),
    ));
    await _settle();

    expect(
      container
          .read(textProvider)
          .firstWhere((text) => text.id == collaboratorTextId)
          .text,
      'collaborator-before',
    );

    await session.handOverForSyncStatus();

    final elementOps = container
        .read(strategyOpQueueProvider)
        .queuedByEntityKey
        .entries
        .where((entry) => entry.key.kind == EntitySyncKeyKind.element)
        .toList(growable: false);
    expect(elementOps, hasLength(1));
    expect(elementOps.single.key.entityId, localTextId);
    expect(elementOps.single.value.pending.op.expectedRevision, 1);
    expect(
      elementOps.single.value.pending.op.payload.toString(),
      contains('this-client-edit'),
    );
  });

  test('local mode page switching keeps its shipped Hive shape', () async {
    final box = await _openStrategyBox();
    final now = DateTime.utc(2026);
    StrategyPage localPage(String id, int index, String value) => StrategyPage(
          id: id,
          name: 'Page ${index + 1}',
          drawingData: const [],
          agentData: const [],
          abilityData: const [],
          textData: [
            PlacedText(id: 'text-$id', position: const Offset(1, 2))
              ..text = value,
          ],
          imageData: const [],
          utilityData: const [],
          sortIndex: index,
          isAttack: true,
          settings: StrategySettings(),
        );
    await box.put(
      'local-strategy',
      StrategyData(
        id: 'local-strategy',
        name: 'Local',
        mapData: MapValue.ascent,
        versionNumber: 1,
        lastEdited: now,
        folderID: null,
        pages: [
          localPage('page-1', 0, 'one'),
          localPage('page-2', 1, 'two'),
        ],
      ),
    );
    final container = ProviderContainer(overrides: [
      strategyOpQueueProvider.overrideWith(
        () => _FakeStrategyOpQueueNotifier(),
      ),
    ]);
    addTearDown(container.dispose);
    container.read(strategyProvider.notifier).setFromState(const StrategyState(
          strategyId: 'local-strategy',
          strategyName: 'Local',
          source: StrategySource.local,
          storageDirectory: null,
          isOpen: true,
        ));
    final session = container.read(strategyPageSessionProvider.notifier);
    await session.initializeForStrategy(
      strategyId: 'local-strategy',
      source: StrategySource.local,
      selectFirstPageIfNeeded: true,
    );
    expect(container.read(textProvider).single.text, 'one');
    await session.setActivePage('page-2');
    expect(container.read(textProvider).single.text, 'two');
    expect(box.get('local-strategy')!.pages, hasLength(2));
  });

  group('undo on a shared page keeps teammates\' work', () {
    /// Page settings that round-trip exactly, so live sync authors nothing
    /// for them unless undo changes them.
    CloudPayload settingsWith({
      double agentSize = 30,
      double abilitySize = 20,
    }) =>
        StrategySettings(agentSize: agentSize, abilitySize: abilitySize)
            .toJson();

    Map<String, dynamic> payloadOf(Object value) {
      return switch (value) {
        PlacedAgentNode() => {...value.toJson(), 'elementType': 'agent'},
        PlacedAbility() => {...value.toJson(), 'elementType': 'ability'},
        DrawingElement() => {
            ...(jsonDecode(DrawingProvider.objectToJson([value])) as List)
                .single as Map<String, dynamic>,
            'elementType': 'drawing',
          },
        PlacedText() => {...value.toJson(), 'elementType': 'text'},
        PlacedImage() => {
            ...cloudImagePayloadFromPlacedImage(value),
            'elementType': 'image',
          },
        PlacedUtility() => {...value.toJson(), 'elementType': 'utility'},
        _ => throw ArgumentError(value.runtimeType),
      };
    }

    String idOf(Object value) => switch (value) {
          PlacedWidget() => value.id,
          DrawingElement() => value.id,
          _ => throw ArgumentError(value.runtimeType),
        };

    RemoteElement element(
      RemotePage page,
      Object value, {
      int revision = 1,
      int sortIndex = 0,
    }) {
      final payload = payloadOf(value);
      final kind = payload['elementType'] as String;
      return RemoteElement(
        publicId: idOf(value),
        strategyPublicId: 'cloud-strategy',
        pagePublicId: page.publicId,
        elementType: kind,
        payload: cloudElementPayload(kind: kind, data: payload),
        sortIndex: sortIndex,
        revision: revision,
        deleted: false,
      );
    }

    List<Object> canvasOf(ProviderContainer container) => [
          ...container.read(agentProvider),
          ...container.read(abilityProvider),
          ...container.read(drawingProvider).elements,
          ...container.read(textProvider),
          ...container.read(placedImageProvider).images,
          ...container.read(utilityProvider),
        ];

    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)> open(
      List<Object> objects, {
      List<RemoteLineup> lineups = const [],
    }) async {
      final page = _page('page-1', 0);
      final remote = _FakeRemoteEditorNotifier(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(
          page,
          settings: settingsWith(),
          elements: [
            for (var i = 0; i < objects.length; i++)
              element(page, objects[i], sortIndex: i),
          ],
          lineups: lineups,
        ),
      ));
      final container = await _cloudContainer(
        remote: remote,
        queue: _FakeStrategyOpQueueNotifier(),
      );
      addTearDown(_settle);
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
          );
      return (container, remote, page);
    }

    /// This client's edits land and the page rehydrates with the server's
    /// copy: the local canvas as sent, with [teammate] applied on top (a
    /// teammate's change arriving in the same round).
    Future<void> land(
      ProviderContainer container,
      _FakeRemoteEditorNotifier remote,
      RemotePage page, {
      List<Object> Function(List<Object> canvas)? teammate,
      CloudPayload? settings,
      List<RemoteLineup> lineups = const [],
    }) async {
      final canvas = canvasOf(container);
      final stored = teammate == null ? canvas : teammate(canvas);
      container.read(strategySaveStateProvider.notifier).markPersisted();
      remote.setSnapshot(_editorSnapshot(
        pages: [page],
        activePage: _pageSnapshot(
          page,
          contentRevision: 2,
          settings:
              settings ?? container.read(strategySettingsProvider).toJson(),
          elements: [
            for (var i = 0; i < stored.length; i++)
              element(page, stored[i], revision: 2, sortIndex: i),
          ],
          lineups: lineups,
        ),
      ));
      await _settle();
    }

    Map<EntitySyncKey, StrategyOp> desiredOps(
      ProviderContainer container,
      RemotePage page,
    ) {
      return container.read(activePageLiveSyncProvider.notifier).syncLocalPage(
              strategyPublicId: 'cloud-strategy',
              pageId: page.publicId,
              canvas: _drawn(container, 'cloud-strategy', page.publicId)) ??
          const {};
    }

    /// [id] is on the canvas and live sync authors no deletion for it.
    void expectKept(ProviderContainer container, RemotePage page, String id) {
      expect(canvasOf(container).map(idOf), contains(id));
      expect(
        desiredOps(container, page)[EntitySyncKey.element(page.publicId, id)],
        isNot(isA<ElementDeleteOp>()),
      );
    }

    PlacedAgent jett(String id) => PlacedAgent(
          id: id,
          type: AgentType.jett,
          position: const Offset(10, 20),
        );

    PlacedUtility cone(String id) => PlacedUtility(
          id: id,
          type: UtilityType.viewCone90,
          position: const Offset(40, 40),
        );

    ActionProvider history(ProviderContainer container) =>
        container.read(actionProvider.notifier);

    test('undoing an agent move keeps an agent a teammate added', () async {
      final (container, remote, page) = await open([jett('jett')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(200, 200), 'jett');
      await land(container, remote, page,
          teammate: (canvas) => [...canvas, jett('sova')]);

      history(container).undoAction();

      expect(
        container
            .read(agentProvider)
            .firstWhere((a) => a.id == 'jett')
            .position,
        const Offset(10, 20),
      );
      expectKept(container, page, 'sova');
    });

    test('undoing an agent move keeps a teammate marking it dead', () async {
      final (container, remote, page) = await open([jett('jett')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(200, 200), 'jett');
      await land(container, remote, page,
          teammate: (canvas) => [
                for (final object in canvas)
                  if (object is PlacedAgent)
                    (object.copyWith()..state = AgentState.dead)
                  else
                    object,
              ]);

      history(container).undoAction();

      final agent = container.read(agentProvider).single;
      expect(agent.position, const Offset(10, 20));
      expect(agent.state, AgentState.dead);

      history(container).redoAction();
      final redone = container.read(agentProvider).single;
      expect(redone.position, const Offset(200, 200));
      expect(redone.state, AgentState.dead);
    });

    // A move, undone and redone, against a teammate's change to another
    // field of the same object: [field] set to [value] in its payload.
    final moveCases = <(String, Object, String, Object)>[
      (
        'ability',
        PlacedAbility(
          id: 'mine',
          data: AgentData.agents[AgentType.jett]!.abilities.first,
          position: const Offset(10, 20),
        ),
        'isAlly',
        false,
      ),
      (
        'text',
        PlacedText(id: 'mine', position: const Offset(10, 20))..text = 'mine',
        'text',
        'theirs',
      ),
      (
        'image',
        PlacedImage(
          id: 'mine',
          position: const Offset(10, 20),
          aspectRatio: 1,
          scale: ImageScalePolicy.defaultWidth,
          fileExtension: '.png',
        ),
        'scale',
        ImageScalePolicy.defaultWidth + 40,
      ),
      (
        'utility',
        PlacedUtility(
          id: 'mine',
          type: UtilityType.viewCone90,
          position: const Offset(10, 20),
        ),
        'isAlly',
        false,
      ),
    ];
    for (final (kind, object, field, value) in moveCases) {
      test('undoing a $kind move keeps a teammate change to its $field',
          () async {
        final (container, remote, page) = await open([object]);
        void move(Offset to) => switch (kind) {
              'ability' => container
                  .read(abilityProvider.notifier)
                  .updatePosition(to, 'mine'),
              'text' => container
                  .read(textProvider.notifier)
                  .updatePosition(to, 'mine'),
              'image' => container
                  .read(placedImageProvider.notifier)
                  .updatePosition(to, 'mine'),
              _ => container
                  .read(utilityProvider.notifier)
                  .updatePosition(to, 'mine'),
            };
        Map<String, dynamic> mine() => payloadOf(
            canvasOf(container).singleWhere((o) => idOf(o) == 'mine'));
        Object withField(Object source) {
          final json = {...payloadOf(source), field: value};
          return switch (kind) {
            'ability' => PlacedAbility.fromJson(json),
            'text' => PlacedText.fromJson(json),
            'image' => PlacedImage.fromJson(json),
            _ => PlacedUtility.fromJson(json),
          };
        }

        move(const Offset(200, 200));
        await land(container, remote, page,
            teammate: (canvas) => [for (final o in canvas) withField(o)]);
        expect(mine()[field], value);

        history(container).undoAction();
        expect(mine()['position'], {'dx': 10.0, 'dy': 20.0});
        expect(mine()[field], value);

        history(container).redoAction();
        expect(mine()['position'], {'dx': 200.0, 'dy': 200.0});
        expect(mine()[field], value);
      });
    }

    test('undoing a view cone conversion keeps an agent a teammate added',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      history(container).performTransaction(
        groups: const [ActionGroup.agent],
        mutation: () =>
            container.read(agentProvider.notifier).convertPlainAgentToViewCone(
                  id: 'jett',
                  presetType: UtilityType.viewCone90,
                  rotation: 0,
                  length: 50,
                ),
      );
      await land(container, remote, page,
          teammate: (canvas) => [...canvas, jett('sova')]);

      history(container).undoAction();

      expect(
        container.read(agentProvider).firstWhere((a) => a.id == 'jett'),
        isNot(isA<PlacedViewConeAgent>()),
      );
      expectKept(container, page, 'sova');

      history(container).redoAction();
      expect(
        container.read(agentProvider).firstWhere((a) => a.id == 'jett'),
        isA<PlacedViewConeAgent>(),
      );
      expectKept(container, page, 'sova');
    });

    test('undoing a cone dropped on an agent keeps a teammate utility',
        () async {
      final (container, remote, page) =
          await open([jett('jett'), cone('cone')]);

      history(container).performTransaction(
        groups: const [ActionGroup.agent, ActionGroup.utility],
        mutation: () {
          container
              .read(utilityProvider.notifier)
              .removeUtilityAsAction('cone');
          container.read(agentProvider.notifier).convertPlainAgentToViewCone(
                id: 'jett',
                presetType: UtilityType.viewCone90,
                rotation: 0,
                length: 50,
              );
        },
      );
      await land(container, remote, page,
          teammate: (canvas) => [...canvas, cone('teammate-cone')]);

      history(container).undoAction();

      expect(
        container.read(utilityProvider).map((u) => u.id),
        containsAll(['cone', 'teammate-cone']),
      );
      expect(
        container.read(agentProvider).single,
        isNot(isA<PlacedViewConeAgent>()),
      );
      expectKept(container, page, 'teammate-cone');

      history(container).redoAction();
      expect(
        container.read(utilityProvider).map((u) => u.id),
        ['teammate-cone'],
      );
      expectKept(container, page, 'teammate-cone');
    });

    test('undoing a size change keeps a teammate size change', () async {
      final (container, remote, page) = await open([jett('jett')]);

      final settings = container.read(strategySettingsProvider.notifier);
      history(container).performTransaction(
        groups: const [ActionGroup.strategySettings],
        mutation: () => settings.updateAgentSize(40),
      );
      await land(container, remote, page,
          settings: settingsWith(agentSize: 40, abilitySize: 28));
      expect(container.read(strategySettingsProvider).abilitySize, 28);

      history(container).undoAction();

      expect(container.read(strategySettingsProvider).agentSize, 30);
      expect(container.read(strategySettingsProvider).abilitySize, 28);

      history(container).redoAction();
      expect(container.read(strategySettingsProvider).agentSize, 40);
      expect(container.read(strategySettingsProvider).abilitySize, 28);
    });

    test('undoing a utility elevation change still works after it lands',
        () async {
      final (container, remote, page) = await open([cone('cone')]);

      container
          .read(utilityProvider.notifier)
          .updateViewConeElevation('cone', 150);
      await land(container, remote, page);

      history(container).undoAction();
      expect(container.read(utilityProvider).single.visionElevation, isNull);

      history(container).redoAction();
      expect(container.read(utilityProvider).single.visionElevation, 150);
    });

    test('an edit before a deletion stays undoable after the deletion lands',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(200, 200), 'jett');
      container.read(agentProvider.notifier).removeAgentAsAction('jett');
      await land(container, remote, page);
      expect(container.read(agentProvider), isEmpty);

      history(container).undoAction();
      expect(
        container.read(agentProvider).single.position,
        const Offset(200, 200),
      );

      history(container).undoAction();
      expect(
        container.read(agentProvider).single.position,
        const Offset(10, 20),
      );
    });

    test('undo and redo skip an edit whose object a teammate deleted',
        () async {
      final (container, remote, page) =
          await open([jett('jett'), jett('sova')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(200, 200), 'jett');
      await land(container, remote, page,
          teammate: (canvas) => [
                for (final object in canvas)
                  if (idOf(object) != 'jett') object,
              ]);

      history(container).undoAction();
      history(container).redoAction();

      expect(container.read(agentProvider).map((a) => a.id), ['sova']);
      expect(
        desiredOps(
            container, page)[EntitySyncKey.element(page.publicId, 'jett')],
        isNull,
      );
    });

    // Bulk clear, per group: a teammate's object of the cleared kind arrives
    // after the clear lands.
    final clearCases = <(ActionGroup, Object Function(String id))>[
      (ActionGroup.agent, jett),
      (
        ActionGroup.ability,
        (id) => PlacedAbility(
              id: id,
              data: AgentData.agents[AgentType.jett]!.abilities.first,
              position: const Offset(60, 60),
            ),
      ),
      (
        ActionGroup.drawing,
        (id) => FreeDrawing(
              id: id,
              color: Colors.red,
              isDotted: false,
              hasArrow: false,
              listOfPoints: const [Offset.zero, Offset(10, 10)],
            ),
      ),
      (
        ActionGroup.text,
        (id) => PlacedText(id: id, position: const Offset(70, 70))..text = id,
      ),
      (
        ActionGroup.image,
        (id) => PlacedImage(
              id: id,
              position: const Offset(80, 80),
              aspectRatio: 1,
              scale: ImageScalePolicy.defaultWidth,
              fileExtension: '.png',
            ),
      ),
      (ActionGroup.utility, cone),
    ];
    for (final (group, build) in clearCases) {
      test('undoing a ${group.name} clear keeps one a teammate added',
          () async {
        final (container, remote, page) = await open([
          build('mine'),
          if (group != ActionGroup.agent) jett('jett'),
        ]);

        history(container).clearGroupAsAction(group);
        expect(canvasOf(container).map(idOf), isNot(contains('mine')));
        await land(container, remote, page,
            teammate: (canvas) => [...canvas, build('theirs')]);

        history(container).undoAction();
        expect(
          canvasOf(container).map(idOf),
          containsAll(['mine', 'theirs']),
        );
        expectKept(container, page, 'theirs');

        history(container).redoAction();
        expect(canvasOf(container).map(idOf), isNot(contains('mine')));
        expectKept(container, page, 'theirs');
      });
    }

    List<Object> editing(
      List<Object> canvas,
      String id,
      Object Function(Object object) edit,
    ) =>
        [for (final o in canvas) idOf(o) == id ? edit(o) : o];

    List<Object> without(List<Object> canvas, String id) => [
          for (final o in canvas)
            if (idOf(o) != id) o
        ];

    Object dead(Object agent) =>
        (agent as PlacedAgent).copyWith()..state = AgentState.dead;

    PlacedAgent agentOn(ProviderContainer container, String id) =>
        container.read(agentProvider).singleWhere((a) => a.id == id)
            as PlacedAgent;

    test('undoing an ability visibility toggle keeps teammate toggles',
        () async {
      final ability = PlacedAbility(
        id: 'mine',
        data: AgentData.agents[AgentType.jett]!.abilities.first,
        position: const Offset(10, 20),
      );
      final (container, remote, page) = await open([ability]);
      AbilityVisualState visual() =>
          container.read(abilityProvider).single.visualState;
      Object toggled(Object object, String toggle) => PlacedAbility.fromJson({
            ...payloadOf(object),
            'visualState': {
              ...(object as PlacedAbility).visualState.toJson(),
              toggle: false,
            },
          });

      container.read(abilityProvider.notifier).updateVisualState(
            0,
            visual().copyWith(showRangeOutline: false),
          );
      await land(container, remote, page,
          teammate: (canvas) =>
              editing(canvas, 'mine', (o) => toggled(o, 'showRangeFill')));

      history(container).undoAction();
      expect(visual().showRangeOutline, isTrue);
      expect(visual().showRangeFill, isFalse);

      await land(container, remote, page,
          teammate: (canvas) =>
              editing(canvas, 'mine', (o) => toggled(o, 'showInnerFill')));
      history(container).redoAction();
      expect(visual().showRangeOutline, isFalse);
      expect(visual().showRangeFill, isFalse);
      expect(visual().showInnerFill, isFalse);

      history(container).undoAction();
      expect(visual().showRangeOutline, isTrue);
      expect(visual().showRangeFill, isFalse);
      expect(visual().showInnerFill, isFalse);
    });

    test('undoing a deletion leaves a teammate copy that is still there',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      container.read(agentProvider.notifier).removeAgentAsAction('jett');
      // The teammate's edited copy wins on the server.
      final teammateCopy = dead(jett('jett'));
      await land(container, remote, page,
          teammate: (canvas) => [...canvas, teammateCopy]);
      expect(agentOn(container, 'jett').state, AgentState.dead);

      history(container).undoAction();
      expect(agentOn(container, 'jett').state, AgentState.dead);

      // The undo restored nothing, so there is nothing for redo to remove.
      history(container).redoAction();
      expect(agentOn(container, 'jett').state, AgentState.dead);
      expect(
        desiredOps(
            container, page)[EntitySyncKey.element(page.publicId, 'jett')],
        isNot(isA<ElementDeleteOp>()),
      );
    });

    test('redoing an addition brings back the copy the undo took away',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      container.read(agentProvider.notifier).addAgent(jett('sova'));
      await land(container, remote, page,
          teammate: (canvas) => editing(canvas, 'sova', dead));

      history(container).undoAction();
      expect(container.read(agentProvider).map((a) => a.id), ['jett']);
      await land(container, remote, page);

      history(container).redoAction();
      expect(agentOn(container, 'sova').state, AgentState.dead);

      history(container).undoAction();
      history(container).redoAction();
      expect(agentOn(container, 'sova').state, AgentState.dead);
    });

    test('a clear undone and redone around a teammate edit keeps the edit',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      history(container).clearGroupAsAction(ActionGroup.agent);
      history(container).undoAction();
      await land(container, remote, page,
          teammate: (canvas) => editing(canvas, 'jett', dead));

      history(container).redoAction();
      expect(container.read(agentProvider), isEmpty);
      await land(container, remote, page);

      history(container).undoAction();
      expect(agentOn(container, 'jett').state, AgentState.dead);
    });

    test('undoing an addition a teammate deleted gives redo nothing to add',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      container.read(agentProvider.notifier).addAgent(jett('sova'));
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'sova'));

      history(container).undoAction();
      history(container).redoAction();

      expect(container.read(agentProvider).map((a) => a.id), ['jett']);
      expect(
        desiredOps(
            container, page)[EntitySyncKey.element(page.publicId, 'sova')],
        isNull,
      );
    });

    test(
        'redoing a clear after a teammate deleted a restored object '
        'does not bring it back on the next undo', () async {
      final (container, remote, page) =
          await open([jett('jett'), jett('sova')]);

      history(container).clearGroupAsAction(ActionGroup.agent);
      history(container).undoAction();
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'sova'));

      history(container).redoAction();
      expect(container.read(agentProvider), isEmpty);
      await land(container, remote, page);

      history(container).undoAction();
      expect(container.read(agentProvider).map((a) => a.id), ['jett']);
      expect(
        desiredOps(
            container, page)[EntitySyncKey.element(page.publicId, 'sova')],
        isNull,
      );
    });

    test('a transaction whose object a teammate deleted leaves history',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      history(container).performTransaction(
        groups: const [ActionGroup.agent],
        mutation: () =>
            container.read(agentProvider.notifier).convertPlainAgentToViewCone(
                  id: 'jett',
                  presetType: UtilityType.viewCone90,
                  rotation: 0,
                  length: 50,
                ),
      );
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'jett'));

      expect(container.read(actionProvider), isEmpty);
    });

    test('undoing a clear leaves out history hydration dropped since',
        () async {
      final (container, remote, page) = await open([
        jett('jett'),
        PlacedText(id: 'note', position: const Offset(70, 70))..text = 'note',
      ]);

      container
          .read(textProvider.notifier)
          .updatePosition(const Offset(300, 300), 'note');
      history(container).clearGroupAsAction(ActionGroup.agent);
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'note'));

      history(container).undoAction();
      expect(container.read(agentProvider).map((a) => a.id), ['jett']);
      expect(container.read(actionProvider), isEmpty);
      expect(container.read(textProvider), isEmpty);
    });

    List<RemoteLineup> withNotes(RemoteLineup lineup, String notes) =>
        [_editedLineup(lineup, (link) => link['notes'] = notes)];

    test(
        'redoing a lineup clear a teammate already undid by deleting '
        'does not resurrect it on the next undo', () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      history(container).clearGroupAsAction(ActionGroup.lineUp);
      history(container).undoAction();
      expect(container.read(lineUpProvider).origins, hasLength(1));
      await land(container, remote, page); // the teammate deleted it

      history(container).redoAction();
      history(container).undoAction();

      expect(container.read(lineUpProvider).links, isEmpty);
      expect(
        desiredOps(container, page)
            .keys
            .where((key) => key == _lineupKey(page.publicId, 'mine')),
        isEmpty,
      );
    });

    test('a lineup clear redone and undone keeps a teammate notes edit',
        () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      history(container).clearGroupAsAction(ActionGroup.lineUp);
      history(container).undoAction();
      await land(container, remote, page,
          lineups: withNotes(mine, 'teammate notes'));
      expect(
          container.read(lineUpProvider).links.single.notes, 'teammate notes');

      history(container).redoAction();
      expect(container.read(lineUpProvider).links, isEmpty);
      await land(container, remote, page);

      history(container).undoAction();
      expect(
          container.read(lineUpProvider).links.single.notes, 'teammate notes');
    });

    test(
        'undoing a lineup clear leaves a lineup a teammate restored, '
        'and redo does not remove it', () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      history(container).clearGroupAsAction(ActionGroup.lineUp);
      await land(container, remote, page, lineups: withNotes(mine, 'restored'));
      expect(container.read(lineUpProvider).links.single.notes, 'restored');

      history(container).undoAction();
      history(container).redoAction();

      expect(container.read(lineUpProvider).links.single.notes, 'restored');
      expect(
        desiredOps(container, page).values.whereType<LineupDeleteOp>(),
        isEmpty,
      );
    });

    test(
        'redoing a lineup deletion a teammate already made removes nothing '
        'and the next undo does not resurrect it', () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      container.read(lineUpProvider.notifier).deleteOrigin('mine');
      history(container).undoAction();
      expect(container.read(lineUpProvider).links, hasLength(1));
      await land(container, remote, page); // the teammate deleted it

      history(container).redoAction();
      expect(container.read(lineUpProvider).links, isEmpty);
      history(container).undoAction();

      expect(container.read(lineUpProvider).links, isEmpty);
      expect(
        desiredOps(container, page)
            .keys
            .where((key) => key == _lineupKey(page.publicId, 'mine')),
        isEmpty,
      );
    });

    test('undoing a weapon change on an agent a teammate deleted does nothing',
        () async {
      final (container, remote, page) = await open([jett('jett')]);

      container
          .read(agentProvider.notifier)
          .setWeapon('jett', WeaponType.classic);
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'jett'));

      history(container).undoAction();

      expect(container.read(agentProvider), isEmpty);
      expect(history(container).poppedItems, isEmpty);
    });

    test(
        'a weapon change on an agent a teammate deleted leaves history, '
        'so the next undo undoes the change before it', () async {
      final (container, remote, page) =
          await open([jett('jett'), jett('sova')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(200, 200), 'sova');
      container
          .read(agentProvider.notifier)
          .setWeapon('jett', WeaponType.classic);
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'jett'));
      expect(container.read(actionProvider), hasLength(1));

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
    });

    test('a lineup weapon change a teammate deleted leaves history', () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      container
          .read(lineUpProvider.notifier)
          .setOriginWeapon('mine', WeaponType.classic);
      await land(container, remote, page);

      expect(container.read(actionProvider), isEmpty);
    });

    test('undoing a lineup weapon change a teammate deleted does nothing',
        () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);

      container
          .read(lineUpProvider.notifier)
          .setOriginWeapon('mine', WeaponType.classic);
      await land(container, remote, page);

      history(container).undoAction();

      expect(container.read(lineUpProvider).origins, isEmpty);
      expect(history(container).poppedItems, isEmpty);
    });

    test(
        'undoing a lineup notes edit whose link a teammate deleted does '
        'nothing', () async {
      final mine = _lineup('page-1', 'mine');
      final (container, remote, page) = await open(const [], lineups: [mine]);
      final lineUps = container.read(lineUpProvider.notifier);

      lineUps.updateLink(
        container.read(lineUpProvider).links.single.copyWith(notes: 'mine'),
      );
      lineUps.deleteOrigin('mine');
      history(container).undoAction(); // the deletion
      await land(container, remote, page); // the teammate deleted it

      // Nothing left can change anything: undo never reaches the deletion on
      // the redo stack, so the edit's link cannot come back for it, and
      // redoing the deletion would remove nothing. Both steps go.
      expect(container.read(actionProvider), isEmpty);
      expect(history(container).poppedItems, isEmpty);

      history(container).undoAction();
      expect(container.read(lineUpProvider).links, isEmpty);
    });

    Map<String, dynamic> image(String id) =>
        {'id': id, 'fileExtension': '.png'};

    List<String> linkImages(ProviderContainer container) => [
          for (final image
              in container.read(lineUpProvider).links.single.images)
            image.id,
        ];

    test(
        'redoing an image removal a teammate already made, then undoing, '
        'does not bring the image back', () async {
      final mine = _editedLineup(
        _lineup('page-1', 'mine'),
        (link) => link['images'] = [image('x'), image('y')],
      );
      final (container, remote, page) = await open(const [], lineups: [mine]);
      final link = container.read(lineUpProvider).links.single;

      container.read(lineUpProvider.notifier).updateLink(
            link.copyWith(
              images: link.images.where((i) => i.id != 'x').toList(),
            ),
          );
      history(container).undoAction();
      expect(linkImages(container), ['x', 'y']);
      await land(container, remote, page, lineups: [
        _editedLineup(mine, (link) => link['images'] = [image('y')]),
      ]);
      expect(linkImages(container), ['y']);

      history(container).redoAction();
      expect(linkImages(container), ['y']);
      history(container).undoAction();
      expect(linkImages(container), ['y']);
    });

    test(
        'an edit that removed an image and changed notes replays only the '
        'notes once a teammate removed the image', () async {
      final mine = _editedLineup(
        _lineup('page-1', 'mine'),
        (link) => link['images'] = [image('x'), image('y')],
      );
      final (container, remote, page) = await open(const [], lineups: [mine]);
      final link = container.read(lineUpProvider).links.single;

      container.read(lineUpProvider.notifier).updateLink(
            link.copyWith(
              notes: 'mine',
              images: link.images.where((i) => i.id != 'x').toList(),
            ),
          );
      history(container).undoAction();
      await land(container, remote, page, lineups: [
        _editedLineup(mine, (link) => link['images'] = [image('y')]),
      ]);

      history(container).redoAction();
      expect(container.read(lineUpProvider).links.single.notes, 'mine');
      expect(linkImages(container), ['y']);

      history(container).undoAction();
      expect(
        container.read(lineUpProvider).links.single.notes,
        'remote lineup',
      );
      expect(linkImages(container), ['y']);
    });

    test(
        'an agent a teammate deleted does not swallow the next undo: it '
        'undoes the move made before', () async {
      final (container, remote, page) = await open([jett('sova')]);
      final agents = container.read(agentProvider.notifier);

      agents.addAgent(jett('jett'));
      agents.updatePosition(const Offset(300, 300), 'sova');
      agents.updatePosition(const Offset(200, 200), 'jett');
      await land(container, remote, page,
          teammate: (canvas) => without(canvas, 'jett'));

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
    });

    test(
        'a lineup a teammate deleted does not swallow the next undo: it '
        'undoes the move made before', () async {
      final (container, remote, page) = await open([jett('sova')]);
      final lineUps = container.read(lineUpProvider.notifier)..startFresh();
      lineUps.setDraftAgent(PlacedAgent(
        id: 'agent-new',
        type: AgentType.sova,
        position: const Offset(100, 100),
      ));
      lineUps.setDraftAbility(PlacedAbility(
        id: 'ability-new',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(300, 300),
      ));
      final placed = lineUps.commitPlacement()!;
      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 300), 'sova');
      lineUps.setOriginWeapon(placed.originId, WeaponType.classic);
      // The teammate deletes the new lineup.
      await land(container, remote, page, lineups: const []);
      expect(container.read(lineUpProvider).links, isEmpty);

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
    });

    test(
        'a weapon change a teammate already reverted is skipped: undo '
        'undoes the move made before', () async {
      final (container, remote, page) = await open([
        jett('jett')..weapon = WeaponType.classic,
        jett('sova'),
      ]);
      final agents = container.read(agentProvider.notifier);

      agents.updatePosition(const Offset(300, 300), 'sova');
      agents.setWeapon('jett', WeaponType.vandal);
      await land(container, remote, page,
          teammate: (canvas) => editing(
                canvas,
                'jett',
                (o) =>
                    (o as PlacedAgent).copyWith()..weapon = WeaponType.classic,
              ));
      expect(agentOn(container, 'jett').weapon, WeaponType.classic);

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
      expect(agentOn(container, 'jett').weapon, WeaponType.classic);
    });

    test(
        'a visibility toggle a teammate already reverted is skipped: undo '
        'undoes the move made before', () async {
      final ability = PlacedAbility(
        id: 'mine',
        data: AgentData.agents[AgentType.jett]!.abilities.first,
        position: const Offset(60, 60),
      );
      final (container, remote, page) = await open([ability, jett('sova')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 300), 'sova');
      final abilities = container.read(abilityProvider.notifier);
      abilities.updateVisualState(
        0,
        container
            .read(abilityProvider)
            .single
            .visualState
            .copyWith(showRangeOutline: false),
      );
      await land(container, remote, page,
          teammate: (canvas) => editing(
                canvas,
                'mine',
                (o) => PlacedAbility.fromJson({
                  ...payloadOf(o),
                  'visualState': {
                    ...(o as PlacedAbility).visualState.toJson(),
                    'showRangeOutline': true,
                  },
                }),
              ));
      expect(
        container.read(abilityProvider).single.visualState.showRangeOutline,
        isTrue,
      );

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
    });

    test(
        'an edit a teammate partly reverted undoes and redoes only the '
        'fields they left alone', () async {
      const white = 0xFFFFFFFF;
      const red = 0xFFFF0000;
      final (container, remote, page) = await open([
        PlacedCircleAgent(
          id: 'circle',
          type: AgentType.jett,
          position: const Offset(10, 20),
          diameterMeters: 5,
          colorValue: white,
          opacityPercent: 60,
        ),
      ]);
      PlacedCircleAgent circle() =>
          container.read(agentProvider).single as PlacedCircleAgent;

      container.read(agentProvider.notifier).updateCircleGeometry(
            id: 'circle',
            diameterMeters: 8,
            colorValue: red,
            opacityPercent: 60,
          );
      await land(container, remote, page,
          teammate: (canvas) => [
                for (final o in canvas)
                  PlacedAgentNode.fromJson({
                    ...payloadOf(o)..remove('elementType'),
                    'colorValue': white,
                  }),
              ]);
      expect((circle().diameterMeters, circle().colorValue), (8.0, white));

      history(container).undoAction();
      expect((circle().diameterMeters, circle().colorValue), (5.0, white));

      history(container).redoAction();
      expect((circle().diameterMeters, circle().colorValue), (8.0, white));

      history(container).undoAction();
      expect((circle().diameterMeters, circle().colorValue), (5.0, white));
    });

    test('a tiny move is still a move: undo puts the agent back', () async {
      final (container, remote, page) = await open([jett('jett')]);

      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(10.001, 20), 'jett');
      await land(container, remote, page);
      expect(agentOn(container, 'jett').position, const Offset(10.001, 20));

      history(container).undoAction();
      expect(agentOn(container, 'jett').position, const Offset(10, 20));
      expect(
        desiredOps(
            container, page)[EntitySyncKey.element(page.publicId, 'jett')],
        isA<ElementPatchOp>(),
      );

      history(container).redoAction();
      expect(agentOn(container, 'jett').position, const Offset(10.001, 20));
    });

    PlacedAgentNode jettNode(ProviderContainer container) =>
        container.read(agentProvider).singleWhere((a) => a.id == 'jett');

    /// Drops a view cone utility onto Jett as one step, the way the editor
    /// does, after moving Sova.
    Future<(ProviderContainer, _FakeRemoteEditorNotifier, RemotePage)>
        coneOnJettAfterSovaMove() async {
      final opened = await open([jett('jett'), jett('sova'), cone('cone')]);
      final container = opened.$1;
      container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 300), 'sova');
      history(container).performTransaction(
        groups: const [ActionGroup.agent, ActionGroup.utility],
        mutation: () {
          container
              .read(utilityProvider.notifier)
              .removeUtilityAsAction('cone');
          container.read(agentProvider.notifier).convertPlainAgentToViewCone(
                id: 'jett',
                presetType: UtilityType.viewCone90,
                rotation: 0,
                length: 50,
              );
        },
      );
      return opened;
    }

    test(
        'a transaction a teammate partly reverted undoes only what they '
        'left', () async {
      final (container, remote, page) = await coneOnJettAfterSovaMove();
      // A teammate puts the cone back; Jett stays a view cone agent.
      await land(container, remote, page,
          teammate: (canvas) => [...canvas, cone('cone')]);

      history(container).undoAction();

      expect(jettNode(container), isNot(isA<PlacedViewConeAgent>()));
      expect(container.read(utilityProvider).map((u) => u.id), ['cone']);
      // Sova's move is the next step, still to undo.
      expect(agentOn(container, 'sova').position, const Offset(300, 300));
      expect(
        desiredOps(container, page).values.whereType<ElementDeleteOp>(),
        isEmpty,
      );

      history(container).redoAction();
      expect(jettNode(container), isA<PlacedViewConeAgent>());
      expect(container.read(utilityProvider).map((u) => u.id), ['cone']);
    });

    test(
        'a transaction a teammate fully reverted is skipped: undo undoes '
        'the step before', () async {
      final (container, remote, page) = await coneOnJettAfterSovaMove();
      await land(container, remote, page,
          teammate: (canvas) => [
                for (final o in canvas)
                  if (idOf(o) == 'jett') jett('jett') else o,
                cone('cone'),
              ]);

      history(container).undoAction();

      expect(agentOn(container, 'sova').position, const Offset(10, 20));
      expect(jettNode(container), isNot(isA<PlacedViewConeAgent>()));
      expect(container.read(utilityProvider).map((u) => u.id), ['cone']);
    });

    test('undoing a lineup clear keeps a lineup a teammate added', () async {
      final (container, remote, page) =
          await open(const [], lineups: [_lineup('page-1', 'mine')]);

      history(container).clearGroupAsAction(ActionGroup.lineUp);
      expect(container.read(lineUpProvider).origins, isEmpty);
      await land(container, remote, page,
          lineups: [_lineup(page.publicId, 'theirs')]);

      history(container).undoAction();
      expect(
        container.read(lineUpProvider).origins.map((o) => o.id),
        containsAll(['mine', 'theirs']),
      );
      expect(
        desiredOps(container, page).values.whereType<LineupDeleteOp>(),
        isEmpty,
      );

      history(container).redoAction();
      expect(
        container.read(lineUpProvider).origins.map((o) => o.id),
        ['theirs'],
      );
    });
  });

  group('copying to the next or previous cloud page', () {
    final pages = [_page('page-1', 0), _page('page-2', 1), _page('page-3', 2)];

    /// Opens the strategy on page 2, which holds text [onScreenId]; the
    /// repository reads page 3 with [nextPage] on it.
    Future<(ProviderContainer, _FakeStrategyOpQueueNotifier, _PageReader)>
        open({
      String onScreenId = 'text-page-2',
      List<RemoteElement> nextPage = const [],
    }) async {
      final onScreen = _pageSnapshot(
        pages[1],
        elements: [_textElement('page-2', onScreenId, 'two')],
      );
      final queue = _FakeStrategyOpQueueNotifier();
      final reader = _PageReader({
        'page-3': _pageSnapshot(pages[2], elements: nextPage),
      });
      final container = await _cloudContainer(
        remote: _FakeRemoteEditorNotifier(
          _editorSnapshot(pages: pages, activePage: onScreen),
        ),
        queue: queue,
        repository: reader,
      );
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
            preferredPageId: 'page-2',
          );
      return (container, queue, reader);
    }

    Iterable<ElementAddOp> adds(ProviderContainer container) => container
        .read(strategyOpQueueProvider)
        .queuedByEntityKey
        .values
        .map((intent) => intent.pending.op)
        .whereType<ElementAddOp>();

    test('an item placed after the menus were worked out is offered too',
        () async {
      final (container, _, _) = await open();
      final notifier = container.read(strategyProvider.notifier);
      expect(
          notifier.copyDirectionsForPlacedWidget('text-page-2'), hasLength(2));
      expect(notifier.copyDirectionsForPlacedWidget('placed-later'), isEmpty);

      container.read(textProvider.notifier).addText(
            PlacedText(id: 'placed-later', position: const Offset(30, 40)),
          );

      expect(notifier.copyDirectionsForPlacedWidget('placed-later'), [
        PageTransitionDirection.forward,
        PageTransitionDirection.backward,
      ]);
      await pumpEventQueue();
    });

    test('offers both neighbours, and sends a copy with an id of its own',
        () async {
      final (container, queue, _) = await open(nextPage: [
        _textElement('page-3', 'other', 'other', sortIndex: 4),
      ]);
      final notifier = container.read(strategyProvider.notifier);
      expect(notifier.copyDirectionsForPlacedWidget('text-page-2'), [
        PageTransitionDirection.forward,
        PageTransitionDirection.backward,
      ]);

      expect(
        await notifier.copyPlacedWidgetToAdjacentPage(
          widgetId: 'text-page-2',
          direction: PageTransitionDirection.forward,
        ),
        PageCopyResult.copied,
      );

      final add = adds(container).single;
      expect(add.pagePublicId, 'page-3');
      expect(add.elementPublicId, isNot('text-page-2'));
      expect(pageCopyRoot(add.elementPublicId), 'text-page-2');
      expect(add.sortIndex, 5);
      expect(add.payload['kind'], 'text');
      final data = cloudPayloadData(add.payload);
      expect(data['id'], add.elementPublicId);
      expect(data['text'], 'two');
      expect(container.read(textProvider).map((t) => t.id), ['text-page-2']);
    });

    test('a copy of a copy keeps the first item as its root', () async {
      final copyId = 'text-page-2~cp1~${const Uuid().v4()}';
      final (container, _, _) = await open(onScreenId: copyId);

      await container
          .read(strategyProvider.notifier)
          .copyPlacedWidgetToAdjacentPage(
            widgetId: copyId,
            direction: PageTransitionDirection.forward,
          );

      final add = adds(container).single;
      expect(pageCopyRoot(add.elementPublicId), 'text-page-2');
      expect(add.elementPublicId.split('~cp1~'), hasLength(2));
    });

    test('a page that already has a copy of the item gets no other', () async {
      final (container, _, _) = await open(nextPage: [
        _textElement('page-3', 'text-page-2~cp1~${const Uuid().v4()}', 'two'),
      ]);

      expect(
        await container
            .read(strategyProvider.notifier)
            .copyPlacedWidgetToAdjacentPage(
              widgetId: 'text-page-2',
              direction: PageTransitionDirection.forward,
            ),
        PageCopyResult.alreadyThere,
      );
      expect(adds(container), isEmpty);
    });

    test('copying twice at once sends one copy', () async {
      final (container, queue, _) = await open();
      final notifier = container.read(strategyProvider.notifier);

      // The first copy's write to the outbox takes a while.
      final write = queue.writeGate = Completer<void>();
      final copies = Future.wait([
        for (var i = 0; i < 2; i++)
          notifier.copyPlacedWidgetToAdjacentPage(
            widgetId: 'text-page-2',
            direction: PageTransitionDirection.forward,
          ),
      ]);
      await _settle();
      queue.writeGate = null;
      write.complete();
      final results = await copies;

      expect(results, [PageCopyResult.copied, PageCopyResult.alreadyThere]);
      expect(adds(container), hasLength(1));
    });

    test('a refused copy waiting for the user still counts as there', () async {
      final (container, queue, _) = await open();
      final notifier = container.read(strategyProvider.notifier);
      Future<PageCopyResult> copy() => notifier.copyPlacedWidgetToAdjacentPage(
            widgetId: 'text-page-2',
            direction: PageTransitionDirection.forward,
          );

      expect(await copy(), PageCopyResult.copied);
      // The server refuses it; it waits in attention for the user's choice.
      final (key, intent) = queue.state.queuedByEntityKey.entries
          .map((e) => (e.key, e.value))
          .single;
      queue.state = queue.state.copyWith(
        queuedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
        attentionByEntityKey: {key: intent},
      );

      expect(await copy(), PageCopyResult.alreadyThere);
    });

    test(
        'an item whose id is too long to store a copy of is not offered or '
        'copied', () async {
      final longId = 'x' * 200;
      final (container, _, _) = await open(onScreenId: longId);

      expect(
        container
            .read(strategyProvider.notifier)
            .copyDirectionsForPlacedWidget(longId),
        isEmpty,
      );
      expect(
        await container
            .read(strategyProvider.notifier)
            .copyPlacedWidgetToAdjacentPage(
              widgetId: longId,
              direction: PageTransitionDirection.forward,
            ),
        PageCopyResult.unavailable,
      );
      expect(adds(container), isEmpty);
    });

    test('the item is copied as it was when the user asked', () async {
      final (container, _, reader) = await open();
      final read = reader.gate = Completer<void>();

      final copied = container
          .read(strategyProvider.notifier)
          .copyPlacedWidgetToAdjacentPage(
            widgetId: 'text-page-2',
            direction: PageTransitionDirection.forward,
          );
      container.read(textProvider.notifier).fromHive([
        PlacedText(id: 'text-page-2', position: const Offset(10, 20))
          ..text = 'edited',
      ]);
      read.complete();

      expect(await copied, PageCopyResult.copied);
      expect(cloudPayloadData(adds(container).single.payload)['text'], 'two');
      await _settle();
    });

    test('a copy this device cannot store is not reported as copied', () async {
      final (container, queue, _) = await open();
      queue.offCanvasStoreFails = true;

      expect(
        await container
            .read(strategyProvider.notifier)
            .copyPlacedWidgetToAdjacentPage(
              widgetId: 'text-page-2',
              direction: PageTransitionDirection.forward,
            ),
        PageCopyResult.notSaved,
      );
      expect(container.read(strategySaveStateProvider).hasPendingCloudSync,
          isFalse);
    });

    test('a copy whose reader loses edit access during the read is not sent',
        () async {
      final (container, _, reader) = await open();
      final read = reader.gate = Completer<void>();
      final copied = container
          .read(strategyProvider.notifier)
          .copyPlacedWidgetToAdjacentPage(
            widgetId: 'text-page-2',
            direction: PageTransitionDirection.forward,
          );
      await _settle();

      // The owner makes them a viewer while the next page is being read.
      // ignore: invalid_use_of_protected_member
      container.read(remoteEditorSnapshotProvider.notifier).state = AsyncData(
        _editorSnapshot(
          pages: pages,
          activePage: _pageSnapshot(
            pages[1],
            elements: [_textElement('page-2', 'text-page-2', 'two')],
          ),
          role: 'viewer',
        ),
      );
      read.complete();

      expect(await copied, PageCopyResult.unavailable);
      expect(adds(container), isEmpty);
    });

    test('a page that cannot be read gets nothing', () async {
      final (container, _, reader) = await open();
      reader.fails = true;

      expect(
        await container
            .read(strategyProvider.notifier)
            .copyPlacedWidgetToAdjacentPage(
              widgetId: 'text-page-2',
              direction: PageTransitionDirection.forward,
            ),
        PageCopyResult.unreachable,
      );
      expect(adds(container), isEmpty);
    });

    test('an item deleted from the next page but not yet sent can be copied',
        () async {
      final (container, queue, _) = await open(nextPage: [
        _textElement('page-3', 'text-page-2', 'two'),
      ]);
      await queue.syncDesiredOpsForPage(
        strategyPublicId: 'cloud-strategy',
        pageId: 'page-3',
        desiredOpsByEntityKey: {
          const EntitySyncKey.element('page-3', 'text-page-2'):
              const ElementDeleteOp(
            opId: 'delete',
            elementPublicId: 'text-page-2',
            pagePublicId: 'page-3',
            expectedElementRevision: 1,
          ),
        },
        clearMissing: false,
      );

      expect(
        await container
            .read(strategyProvider.notifier)
            .copyPlacedWidgetToAdjacentPage(
              widgetId: 'text-page-2',
              direction: PageTransitionDirection.forward,
            ),
        PageCopyResult.copied,
      );
      expect(adds(container).single.pagePublicId, 'page-3');
    });

    group('an image', () {
      /// Opens page 2 with a placed image on it, showing picture
      /// [assetId] when given (it is itself a copy), else its own.
      Future<ProviderContainer> openWithImage({String? assetId}) async {
        final (container, _, _) = await open();
        container.read(placedImageProvider.notifier).fromHive([
          PlacedImage(
            id: 'image',
            position: const Offset(12, 34),
            aspectRatio: 1.5,
            scale: 100,
            fileExtension: '.png',
            assetId: assetId,
          ),
        ]);
        await _settle();
        return container;
      }

      Iterable<ElementAddOp> copies(ProviderContainer container) =>
          adds(container).where((op) => op.pagePublicId == 'page-3');

      Future<PageCopyResult> copy(ProviderContainer container) => container
          .read(strategyProvider.notifier)
          .copyPlacedWidgetToAdjacentPage(
            widgetId: 'image',
            direction: PageTransitionDirection.forward,
          );

      test('is copied showing its picture, however far its upload has got',
          () async {
        final container = await openWithImage();
        expect(
          container
              .read(strategyProvider.notifier)
              .copyDirectionsForPlacedWidget('image'),
          [PageTransitionDirection.forward, PageTransitionDirection.backward],
        );

        expect(await copy(container), PageCopyResult.copied);

        final add = copies(container).single;
        expect(add.payload['kind'], 'image');
        final data = cloudPayloadData(add.payload);
        expect(data['id'], add.elementPublicId);
        expect(pageCopyRoot(add.elementPublicId), 'image');
        // The copy shows the original's picture.
        expect(data['assetId'], 'image');
        expect(data['aspectRatio'], 1.5);
        await _settle();
      });

      test("a copy's copy shows the first picture", () async {
        final container = await openWithImage(assetId: 'first-image');

        expect(await copy(container), PageCopyResult.copied);

        expect(cloudPayloadData(copies(container).single.payload)['assetId'],
            'first-image');
        await _settle();
      });
    });
  });

  group('copying lineups to the next or previous cloud page', () {
    final pages = [_page('page-1', 0), _page('page-2', 1), _page('page-3', 2)];

    // On page 2, lineups a and b meet at one landing; solo is on its own.
    final shared = _groupRow(
      'page-2',
      'link-a',
      origins: [_originJson('stand-a'), _originJson('stand-b')],
      landings: [_landingJson('land-ab')],
      links: [
        _linkJson('link-a',
            originId: 'stand-a', landingId: 'land-ab', name: 'Bolt A'),
        _linkJson('link-b',
            originId: 'stand-b', landingId: 'land-ab', name: 'Bolt B'),
      ],
    );

    /// Opens the strategy on page 2; the repository reads page 3 with
    /// [nextPage] on it.
    Future<(ProviderContainer, _FakeStrategyOpQueueNotifier, _PageReader)> open(
        {List<RemoteLineup>? nextPage}) async {
      final onScreen = _pageSnapshot(
        pages[1],
        lineups: [shared, _lineup('page-2', 'solo', sortIndex: 1)],
      );
      final queue = _FakeStrategyOpQueueNotifier();
      final reader = _PageReader({
        'page-3': _pageSnapshot(
          pages[2],
          lineups: nextPage ?? [_lineup('page-3', 'there', sortIndex: 6)],
        ),
      });
      final container = await _cloudContainer(
        remote: _FakeRemoteEditorNotifier(
          _editorSnapshot(pages: pages, activePage: onScreen),
        ),
        queue: queue,
        repository: reader,
      );
      await container
          .read(strategyPageSessionProvider.notifier)
          .initializeForStrategy(
            strategyId: 'cloud-strategy',
            source: StrategySource.cloud,
            selectFirstPageIfNeeded: true,
            preferredPageId: 'page-2',
          );
      return (container, queue, reader);
    }

    Iterable<LineupAddOp> adds(ProviderContainer container) => container
        .read(strategyOpQueueProvider)
        .queuedByEntityKey
        .values
        .map((intent) => intent.pending.op)
        .whereType<LineupAddOp>()
        .where((op) => op.pagePublicId == 'page-3');

    Set<String> linksHere(ProviderContainer container) =>
        {for (final link in container.read(lineUpProvider).links) link.id};

    Future<PageCopyResult> copyBolts(ProviderContainer container) =>
        container.read(strategyProvider.notifier).copyLineUpsToAdjacentPage(
          linkIds: {'link-a', 'link-b'},
          direction: PageTransitionDirection.forward,
        );

    test('offers both neighbours', () async {
      final (container, _, _) = await open();
      expect(
        container
            .read(strategyProvider.notifier)
            .copyDirectionsForLineUps({'link-a', 'link-b'}),
        [PageTransitionDirection.forward, PageTransitionDirection.backward],
      );
    });

    test(
        'a copy is sent as one group after the page\'s own, with ids that '
        'carry the originals\'', () async {
      final (container, queue, _) = await open();

      expect(await copyBolts(container), PageCopyResult.copied);

      final add = adds(container).single;
      expect(add.sortIndex, 7);
      final data = cloudPayloadData(add.payload);
      expect(data['id'], add.lineupPublicId);
      final links = _entries(data, 'links');
      expect(links.map((link) => link['name']), ['Bolt A', 'Bolt B']);
      expect(
        links.map((link) => pageCopyRoot(link['id'] as String)),
        ['link-a', 'link-b'],
      );
      expect(
        _entries(data, 'origins').map((o) => pageCopyRoot(o['id'] as String)),
        ['stand-a', 'stand-b'],
      );
      final landing = _entries(data, 'landings').single;
      expect(pageCopyRoot(landing['id'] as String), 'land-ab');
      expect(links.map((link) => link['landingId']).toSet(), {landing['id']});
      expect(add.lineupPublicId, isNot('link-a'));
      expect(linksHere(container), {'link-a', 'link-b', 'link-solo'});
    });

    test('a page that already has a copy of the lineups gets no other',
        () async {
      final copyId = 'link-b~cp1~${const Uuid().v4()}';
      final (container, _, _) = await open(nextPage: [
        _groupRow(
          'page-3',
          copyId,
          origins: [_originJson('stand-copy')],
          landings: [_landingJson('land-copy')],
          links: [
            _linkJson(copyId, originId: 'stand-copy', landingId: 'land-copy'),
          ],
        ),
      ]);

      expect(await copyBolts(container), PageCopyResult.alreadyThere);
      expect(adds(container), isEmpty);
    });

    test('copying twice at once sends one copy', () async {
      final (container, queue, _) = await open();

      // The first copy's write to the outbox takes a while.
      final write = queue.writeGate = Completer<void>();
      final copies = Future.wait([copyBolts(container), copyBolts(container)]);
      await _settle();
      queue.writeGate = null;
      write.complete();

      expect(
          await copies, [PageCopyResult.copied, PageCopyResult.alreadyThere]);
      expect(adds(container), hasLength(1));
    });

    test('a lineup whose copy could not be stored to send is not offered',
        () async {
      final (container, _, _) = await open();
      final long = 'x' * 200;
      container.read(lineUpProvider.notifier).mergeRemote(
            lineUpGraphFromCloudRows([
              CloudLineupRow.remote(_lineup('page-2', long)),
            ]).graph,
          );

      expect(
        container
            .read(strategyProvider.notifier)
            .copyDirectionsForLineUps({'link-$long'}),
        isEmpty,
      );
      await _settle();
    });

    test('a page that cannot be read gets nothing', () async {
      final (container, _, reader) = await open();
      reader.fails = true;

      expect(await copyBolts(container), PageCopyResult.unreachable);
      expect(adds(container), isEmpty);
    });

    test('a copy this device cannot store is not reported as copied', () async {
      final (container, queue, _) = await open();
      queue.offCanvasStoreFails = true;

      expect(await copyBolts(container), PageCopyResult.notSaved);
      expect(container.read(strategySaveStateProvider).hasPendingCloudSync,
          isFalse);
    });

    test('lineups that share no spot are not copied, so none goes half-way',
        () async {
      final (container, _, _) = await open();

      expect(
        await container
            .read(strategyProvider.notifier)
            .copyLineUpsToAdjacentPage(
          linkIds: {'link-a', 'link-solo'},
          direction: PageTransitionDirection.forward,
        ),
        PageCopyResult.unavailable,
      );
      expect(adds(container), isEmpty);
    });

    test('the lineups are copied as they were when the user asked', () async {
      final (container, _, reader) = await open();
      final read = reader.gate = Completer<void>();

      final copied = copyBolts(container);
      // While page 3 is read, a teammate's edit renames Bolt A.
      final now = container.read(lineUpProvider);
      container.read(lineUpProvider.notifier).mergeRemote(LineUpGraph(
            origins: now.origins,
            landings: now.landings,
            links: [
              for (final link in now.links)
                link.id == 'link-a' ? link.copyWith(name: 'Renamed') : link,
            ],
          ));
      read.complete();

      expect(await copied, PageCopyResult.copied);
      expect(
        _entries(cloudPayloadData(adds(container).single.payload), 'links')
            .map((link) => link['name']),
        ['Bolt A', 'Bolt B'],
      );
      await _settle();
    });
  });
}

/// Reads cloud pages for a copy to another page.
class _PageReader extends Fake implements ConvexStrategyRepository {
  _PageReader(this.pages);

  final Map<String, RemotePageSnapshot> pages;

  /// While set, a read fails as when offline.
  bool fails = false;

  /// While set, a read waits for it.
  Completer<void>? gate;

  @override
  Future<RemotePageSnapshot> fetchPageSnapshot({
    required String strategyPublicId,
    required String pagePublicId,
    String? shareToken,
  }) async {
    await gate?.future;
    if (fails) throw const SocketException('offline');
    return pages[pagePublicId]!;
  }
}

final _refForTests = Provider<Ref>((ref) => ref);

CanvasOf _drawn(
  ProviderContainer container,
  String strategyId,
  String pageId,
) =>
    canvasAsDrawn(container.read(_refForTests), strategyId, pageId);
