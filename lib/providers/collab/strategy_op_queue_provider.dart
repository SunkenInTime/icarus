import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/canonical_json.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/field_merge.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/library_store/old_work_move.dart'
    show OldOutbox, OldRecordsGone, OldRecordsNotRemoved, OldRecordsRemoved;
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show
        NotOwnedReason,
        NotStoreOwned,
        storeNotOwnedProvider,
        storeOwnedProvider,
        storeOwns;
import 'package:uuid/uuid.dart';

class StrategyOutboxSession {
  const StrategyOutboxSession({
    required this.accountId,
    required this.isReady,
    required this.hasAuthIncident,
  });

  final String? accountId;
  final bool isReady;
  final bool hasAuthIncident;
}

final strategyOutboxSessionProvider = Provider<StrategyOutboxSession>((ref) {
  final auth = ref.watch(authProvider);
  return StrategyOutboxSession(
    accountId: auth.user?.id,
    isReady: auth.isAuthenticated && auth.isConvexUserReady,
    hasAuthIncident: auth.hasActiveAuthIncident,
  );
});

class StrategyOutboxSummary {
  const StrategyOutboxSummary({
    required this.strategyPublicId,
    required this.queuedCount,
    required this.inFlightCount,
    required this.pausedCount,
    required this.attentionCount,
    required this.successorCount,
    this.reason,
  });

  final String strategyPublicId;
  final int queuedCount;
  final int inFlightCount;
  final int pausedCount;
  final int attentionCount;
  final int successorCount;
  final String? reason;

  int get workCount =>
      queuedCount +
      inFlightCount +
      pausedCount +
      attentionCount +
      successorCount;
  bool get hasRunnableWork => queuedCount > 0 || inFlightCount > 0;
  bool get needsAttention => pausedCount > 0 || attentionCount > 0;

  /// How many outbox records hold changes that have not landed: one per
  /// item, however many edits to it are waiting.
  int get unsentRecordCount =>
      queuedCount + inFlightCount + pausedCount + attentionCount;
}

class AccountStrategyOutboxSummary {
  const AccountStrategyOutboxSummary({
    this.accountId,
    this.strategies = const <String, StrategyOutboxSummary>{},
    this.deletedStrategies = const <String, int>{},
  });

  final String? accountId;

  /// Work that can still reach the server, by strategy.
  final Map<String, StrategyOutboxSummary> strategies;

  /// Unsent changes to strategies the server no longer has, counted by
  /// strategy. They wait for the user to discard them and never count as
  /// work, syncing, or attention for the strategies that still exist.
  final Map<String, int> deletedStrategies;

  int get workCount => strategies.values.fold<int>(
        0,
        (total, strategy) => total + strategy.workCount,
      );
  int get strategyCount => strategies.length;
  bool get hasWork => workCount > 0;
  bool get hasRunnableWork =>
      strategies.values.any((strategy) => strategy.hasRunnableWork);
  bool get needsAttention =>
      strategies.values.any((strategy) => strategy.needsAttention);
}

class StrategyOpQueueState {
  const StrategyOpQueueState({
    this.accountId,
    this.strategyPublicId,
    this.clientId,
    this.queuedByEntityKey = const <EntitySyncKey, QueuedEntityIntent>{},
    this.inFlightByEntityKey = const <EntitySyncKey, InFlightEntityIntent>{},
    this.successorByEntityKey = const <EntitySyncKey, QueuedEntityIntent>{},
    this.pausedByEntityKey = const <EntitySyncKey, QueuedEntityIntent>{},
    this.attentionByEntityKey = const <EntitySyncKey, QueuedEntityIntent>{},
    this.loadIssues = const <DurableOutboxLoadIssue>[],
    this.durableLoaded = false,
    this.hasDurabilityFailure = false,
    this.isFlushing = false,
    this.lastError,
    this.lastFlushAt,
    this.lastAcks = const <OpAck>[],
    this.lastAckBatch = const <AckedEntityIntent>[],
    this.accountOutbox = const AccountStrategyOutboxSummary(),
  });

  final String? accountId;
  final String? strategyPublicId;
  final String? clientId;
  final Map<EntitySyncKey, QueuedEntityIntent> queuedByEntityKey;
  final Map<EntitySyncKey, InFlightEntityIntent> inFlightByEntityKey;
  final Map<EntitySyncKey, QueuedEntityIntent> successorByEntityKey;
  final Map<EntitySyncKey, QueuedEntityIntent> pausedByEntityKey;
  final Map<EntitySyncKey, QueuedEntityIntent> attentionByEntityKey;
  final List<DurableOutboxLoadIssue> loadIssues;
  final bool durableLoaded;

  /// A write in this process has not been verified. Persisted, unreadable
  /// records are reported separately by [loadIssues].
  final bool hasDurabilityFailure;
  final bool isFlushing;
  final String? lastError;
  final DateTime? lastFlushAt;
  final List<OpAck> lastAcks;
  final List<AckedEntityIntent> lastAckBatch;
  final AccountStrategyOutboxSummary accountOutbox;

  bool get needsAttention =>
      loadIssues.isNotEmpty ||
      hasDurabilityFailure ||
      pausedByEntityKey.isNotEmpty ||
      attentionByEntityKey.isNotEmpty;

  bool get outboxIsReliable =>
      durableLoaded && loadIssues.isEmpty && !hasDurabilityFailure;

  List<PendingOp> get pending => <PendingOp>[
        ...queuedByEntityKey.values.map((intent) => intent.pending),
        ...inFlightByEntityKey.values.map((intent) => intent.pending),
        ...successorByEntityKey.values.map((intent) => intent.pending),
        ...pausedByEntityKey.values.map((intent) => intent.pending),
        ...attentionByEntityKey.values.map((intent) => intent.pending),
      ];

  StrategyOpQueueState copyWith({
    Map<EntitySyncKey, QueuedEntityIntent>? queuedByEntityKey,
    Map<EntitySyncKey, InFlightEntityIntent>? inFlightByEntityKey,
    Map<EntitySyncKey, QueuedEntityIntent>? successorByEntityKey,
    Map<EntitySyncKey, QueuedEntityIntent>? pausedByEntityKey,
    Map<EntitySyncKey, QueuedEntityIntent>? attentionByEntityKey,
    bool? hasDurabilityFailure,
    bool? isFlushing,
    String? lastError,
    bool clearError = false,
    DateTime? lastFlushAt,
    List<OpAck>? lastAcks,
    List<AckedEntityIntent>? lastAckBatch,
    AccountStrategyOutboxSummary? accountOutbox,
    List<DurableOutboxLoadIssue>? loadIssues,
  }) {
    return StrategyOpQueueState(
      accountId: accountId,
      strategyPublicId: strategyPublicId,
      clientId: clientId,
      queuedByEntityKey: queuedByEntityKey ?? this.queuedByEntityKey,
      inFlightByEntityKey: inFlightByEntityKey ?? this.inFlightByEntityKey,
      successorByEntityKey: successorByEntityKey ?? this.successorByEntityKey,
      pausedByEntityKey: pausedByEntityKey ?? this.pausedByEntityKey,
      attentionByEntityKey: attentionByEntityKey ?? this.attentionByEntityKey,
      loadIssues: loadIssues ?? this.loadIssues,
      durableLoaded: durableLoaded,
      hasDurabilityFailure: hasDurabilityFailure ?? this.hasDurabilityFailure,
      isFlushing: isFlushing ?? this.isFlushing,
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastFlushAt: lastFlushAt ?? this.lastFlushAt,
      lastAcks: lastAcks ?? this.lastAcks,
      lastAckBatch: lastAckBatch ?? this.lastAckBatch,
      accountOutbox: accountOutbox ?? this.accountOutbox,
    );
  }
}

enum OutboxWrite { written, failed, noAccount, otherStrategy }

const unreadableOutboxMessage =
    'The cloud outbox contains unreadable saved work.';

final strategyOpQueueProvider =
    NotifierProvider<StrategyOpQueueNotifier, StrategyOpQueueState>(
  StrategyOpQueueNotifier.new,
);

/// The strategy-level change (map, theme) to [strategyPublicId] still
/// waiting in [queue]'s outbox, sent or not, paused or refused: the newest
/// one, the change queued behind one being sent included. Null when none
/// waits.
StrategyPatchOp? waitingStrategyPatch(
  StrategyOpQueueState queue,
  String strategyPublicId,
) {
  if (queue.strategyPublicId != strategyPublicId) return null;
  const key = EntitySyncKey.strategy();
  final op = (queue.successorByEntityKey[key] ??
          queue.queuedByEntityKey[key] ??
          queue.pausedByEntityKey[key] ??
          queue.attentionByEntityKey[key])
      ?.pending
      .op;
  final waiting = op ?? queue.inFlightByEntityKey[key]?.pending.op;
  return waiting is StrategyPatchOp ? waiting : null;
}

/// Whether a strategy-level change to [strategyPublicId] that [queue] can
/// no longer take back may still land: one being sent, one waiting behind
/// another, or one sent before with no answer (waiting to go again, or
/// paused). A canvas set back to the server's map and theme then needs that
/// written too, or the change landing undoes it.
bool strategyPatchMayLand(
  StrategyOpQueueState queue,
  String strategyPublicId,
) {
  if (queue.strategyPublicId != strategyPublicId) return false;
  const key = EntitySyncKey.strategy();
  bool sentBefore(QueuedEntityIntent? intent) =>
      intent != null &&
      (intent.pending.attempts > 0 || intent.pending.lastAttemptAt != null);
  return queue.inFlightByEntityKey.containsKey(key) ||
      queue.successorByEntityKey.containsKey(key) ||
      sentBefore(queue.queuedByEntityKey[key]) ||
      sentBefore(queue.pausedByEntityKey[key]);
}

/// [header], the server's as read, as this device knows the server holds
/// it: when the read is older than this device's own strategy-level change
/// that landed since, that change's map and theme at the revision it
/// landed at. A read at or past that revision shows what the server holds
/// then, a teammate's later change included.
RemoteStrategyHeader knownStrategyHeader(
  Ref ref,
  RemoteStrategyHeader header,
) {
  final landed = ref
      .read(strategyOpQueueProvider.notifier)
      .landedStrategyPatch(header.publicId);
  return landed == null || header.revision >= landed.revision
      ? header
      : header.withPatch(landed.payload, revision: landed.revision);
}

/// [header] as this device draws the strategy: as it knows the server holds
/// it (see knownStrategyHeader), with the strategy-level change still
/// waiting in the outbox on top, so a map or theme changed offline shows
/// until it lands (see waitingStrategyPatch).
RemoteStrategyHeader drawnStrategyHeader(
  Ref ref,
  RemoteStrategyHeader header,
) {
  final known = knownStrategyHeader(ref, header);
  final waiting =
      waitingStrategyPatch(ref.read(strategyOpQueueProvider), header.publicId);
  return waiting == null ? known : known.withPatch(waiting.payload);
}

class StrategyOpQueueNotifier extends Notifier<StrategyOpQueueState>
    implements OldOutbox {
  bool _isDisposed = false;
  late DurableStrategyOutboxStore _store;
  Map<String, DurableOutboxRecord> _recordsByStorageKey = {};
  final Set<EntitySyncKey> _awaitingRemoteAdoption = {};

  /// By strategy, this device's newest strategy-level change that the server
  /// took: its payload, and the revision the server held it at.
  final Map<String, ({CloudPayload payload, int revision})>
      _landedStrategyPatches = {};

  /// This device's newest strategy-level change to [strategyPublicId] that
  /// the server took, and the revision it held it at (see
  /// knownStrategyHeader). Null if none landed since the app started.
  ({CloudPayload payload, int revision})? landedStrategyPatch(
    String strategyPublicId,
  ) =>
      _landedStrategyPatches[strategyPublicId];

  /// Op IDs of the work the open canvas wrote: queued from its edits since
  /// it was last drawn fresh, or resent in their place. Any other op's ack
  /// is marked restored, since the canvas was drawn without it. Cleared by
  /// [forgetCanvasWork].
  final Set<String> _canvasOpIds = {};

  /// The canvas's last change to each item of the active strategy that
  /// landed, by storage key: the op, the revision it landed at, and the
  /// canvas session that drew it. Kept until the canvas makes an op from
  /// that revision or newer, or is drawn fresh (see [_behindOwnLanded]).
  final Map<String, ({StrategyOp op, int revision, int session})> _ownLanded =
      {};
  int _canvasSession = 0;
  ({String? strategyPublicId, String? accountId})? _wanted;
  var _movesAsked = 0;
  var _moveApplied = 0;
  Future<void>? _moving;

  /// Op IDs of work made while connected, with no disconnect since: it is
  /// sent as the last write (see StrategyOp.forSend). Work queued across a
  /// disconnect or recovered after a restart is not here, so it carries its
  /// merge's base and cannot silently overwrite a teammate's change made
  /// meanwhile. Cleared whenever the connection drops.
  final Set<String> _liveOpIds = {};

  /// Whether the Convex connection is up, as last reported. False until it
  /// reports, so work made before then is treated as made offline.
  bool _connected = false;

  /// How many times the connection has dropped. Work made while connected
  /// is stamped with it ([liveStamp]) and is live only if it has not moved
  /// on by the time the work is queued.
  int _disconnects = 0;

  /// [syncDesiredOpsForPage]'s default madeLive: judge it as the call is
  /// made. (Real stamps count disconnects, so are never negative.)
  static const _judgeLiveNow = -1;

  /// The stamp for work made now: null while disconnected. A caller that
  /// waits on anything before queueing its work takes this first and passes
  /// it on (syncDesiredOpsForPage's madeLive).
  int? get liveStamp => _connected ? _disconnects : null;

  /// Marks [op] live if it was made while connected ([madeLive], its stamp)
  /// with no disconnect since, and any work it merged in ([from]) was live
  /// too: an edit folded into work that waited offline still carries that
  /// work's earlier changes.
  void _markLive(StrategyOp op, {required int? madeLive, StrategyOp? from}) {
    if (madeLive == null || madeLive != _disconnects || !_connected) return;
    if (from != null && !_liveOpIds.contains(from.opId)) return;
    _liveOpIds.add(op.opId);
  }

  final Set<String> _uncertainOversizedParking = {};
  final Set<String> _uncertainDurableRecords = {};
  final Map<String, DurableOutboxRecord> _uncertainDurableIntents = {};
  String? _uncertainOversizedParkingMessage;
  Future<void> _writeTail = Future<void>.value();

  @override
  StrategyOpQueueState build() {
    _isDisposed = false;
    _store = ref.read(durableStrategyOutboxStoreProvider);
    final loaded = _store.load();
    _recordsByStorageKey = _holdIncompletePageCopies({
      for (final record in loaded.records)
        record.storageKey: _retiredAsAttention(_resumedAfterUpgrade(record)),
    });
    ref.onDispose(() {
      _isDisposed = true;
    });
    ref.listen<StrategyOutboxSession>(strategyOutboxSessionProvider,
        (previous, next) {
      if (previous?.accountId != next.accountId) {
        _accountChanged(next.accountId);
      }
    });
    void connectionIs(bool connected) {
      if (_connected && !connected) _disconnects++;
      _connected = connected;
      if (!connected) _liveOpIds.clear();
    }

    ref.listen<bool>(
      convexConnectionSnapshotProvider,
      (_, next) => connectionIs(next),
      onError: (_, __) => connectionIs(false),
      fireImmediately: true,
    );
    final session = ref.read(strategyOutboxSessionProvider);
    return StrategyOpQueueState(
      accountId: session.accountId,
      clientId: const Uuid().v4(),
      loadIssues: loaded.issues,
      durableLoaded: true,
      hasDurabilityFailure: false,
      lastError: loaded.issues.isEmpty
          ? null
          : unreadableOutboxMessage,
      accountOutbox: _accountSummary(session.accountId),
    );
  }

  /// [record] waiting in attention when it holds a lineup change in the
  /// cloud format before one row per lineup, whatever state an older build
  /// left it in (queued, paused, refused for another reason). It can never
  /// be sent; in attention it is shown, with its reason, and nothing but the
  /// user's discard removes it: reconciling the canvas's work never touches
  /// attention. Like [_resumedAfterUpgrade], only the copy in memory changes.
  static DurableOutboxRecord _retiredAsAttention(DurableOutboxRecord record) {
    if (!isRetiredCloudLineupOp(record.pending.op) ||
        (record.status == DurableOutboxStatus.attention &&
            record.lastError == retiredLineupOpMessage)) {
      return record;
    }
    return record.copyWith(
      status: DurableOutboxStatus.attention,
      lastError: retiredLineupOpMessage,
    );
  }

  /// [record] as this build sends it. Work a build the server refused kept
  /// failing through no fault of its own, and may have been paused for it;
  /// it goes back in the queue with no failures counted. Only the copy in
  /// memory changes: the next write of the record saves it, and until then
  /// every start resumes it again.
  static DurableOutboxRecord _resumedAfterUpgrade(DurableOutboxRecord record) {
    if (!isClientUpgradeRequiredReason(record.lastError) ||
        (record.status != DurableOutboxStatus.paused &&
            record.status != DurableOutboxStatus.queued)) {
      return record;
    }
    return record.copyWith(
      status: DurableOutboxStatus.queued,
      // Its count of attempts starts again, but an earlier send of it may
      // have landed (see _mayHaveLanded).
      pending: PendingOp(
        op: record.pending.op,
        clientId: record.pending.clientId,
        lastAttemptAt: record.pending.lastAttemptAt,
      ),
      clearError: true,
    );
  }

  Future<bool> moveWhenIdle(
    String? strategyPublicId, {
    required String? accountId,
  }) async {
    final asked = ++_movesAsked;
    _wanted = (strategyPublicId: strategyPublicId, accountId: accountId);
    await (_moving ??= _moveWhileWanted());
    return _moveApplied == asked;
  }

  Future<void> _moveWhileWanted() async {
    try {
      while (!_isDisposed) {
        final tail = _writeTail;
        await tail;
        if (_isDisposed) return;
        if (!identical(tail, _writeTail)) continue;
        final wanted = _wanted;
        if (wanted == null) return;
        _moveApplied = _movesAsked;
        _wanted = null;
        setActiveStrategy(
          wanted.strategyPublicId,
          accountId: wanted.accountId,
        );
      }
    } finally {
      _moving = null;
    }
  }

  void _accountChanged(String? accountId) {
    if (_moving == null && state.accountId == accountId) {
      _publishAccountSummary();
      return;
    }
    unawaited(moveWhenIdle(null, accountId: accountId));
  }

  @visibleForTesting
  void setCurrentAccount(String? accountId) {
    if (state.accountId == accountId) {
      _publishAccountSummary();
      return;
    }
    setActiveStrategy(null, accountId: accountId);
  }

  @visibleForTesting
  void setActiveStrategy(
    String? strategyPublicId, {
    required String? accountId,
  }) {
    if (state.strategyPublicId == strategyPublicId &&
        state.accountId == accountId) {
      _publishAccountSummary();
      return;
    }

    _awaitingRemoteAdoption.clear();
    _landedPageChanges.clear();
    _ownLanded.clear();
    final matching = accountId == null || strategyPublicId == null
        ? const <DurableOutboxRecord>[]
        : _recordsByStorageKey.values
            .where((record) =>
                record.accountId == accountId &&
                record.strategyPublicId == strategyPublicId)
            .toList(growable: false);
    final queued = <EntitySyncKey, QueuedEntityIntent>{};
    final inFlight = <EntitySyncKey, InFlightEntityIntent>{};
    final successors = <EntitySyncKey, QueuedEntityIntent>{};
    final paused = <EntitySyncKey, QueuedEntityIntent>{};
    final attention = <EntitySyncKey, QueuedEntityIntent>{};
    for (final record in matching) {
      final intent = QueuedEntityIntent(
        entityKey: record.entityKey,
        pending: record.pending,
      );
      final successor = record.successorPending;
      if (successor != null) {
        successors[record.entityKey] = QueuedEntityIntent(
          entityKey: record.entityKey,
          pending: successor,
        );
      }
      switch (record.status) {
        case DurableOutboxStatus.queued:
          if (cloudOperationExceedsPolicy(record.pending.op)) {
            attention[record.entityKey] = intent;
          } else {
            queued[record.entityKey] = intent;
          }
        case DurableOutboxStatus.inFlight:
          if (cloudOperationExceedsPolicy(record.pending.op)) {
            attention[record.entityKey] = intent;
          } else {
            queued[record.entityKey] = intent;
          }
        case DurableOutboxStatus.paused:
          if (cloudOperationExceedsPolicy(record.pending.op)) {
            attention[record.entityKey] = intent;
          } else {
            paused[record.entityKey] = intent;
          }
        case DurableOutboxStatus.attention:
          attention[record.entityKey] = intent;
      }
    }
    for (final record in _uncertainDurableIntents.values.where((record) =>
        record.accountId == accountId &&
        record.strategyPublicId == strategyPublicId)) {
      attention[record.entityKey] = QueuedEntityIntent(
        entityKey: record.entityKey,
        pending: record.pending,
      );
      queued.remove(record.entityKey);
      inFlight.remove(record.entityKey);
      paused.remove(record.entityKey);
      final successor = record.successorPending;
      if (successor != null) {
        successors[record.entityKey] = QueuedEntityIntent(
          entityKey: record.entityKey,
          pending: successor,
        );
      }
    }
    final clientId =
        matching.firstOrNull?.pending.clientId ?? const Uuid().v4();
    final hasDurabilityFailure = _hasDurabilityFailureForAccount(accountId);
    state = StrategyOpQueueState(
      accountId: accountId,
      strategyPublicId: strategyPublicId,
      clientId: clientId,
      queuedByEntityKey: queued,
      inFlightByEntityKey: inFlight,
      successorByEntityKey: successors,
      pausedByEntityKey: paused,
      attentionByEntityKey: attention,
      loadIssues: state.loadIssues,
      durableLoaded: true,
      hasDurabilityFailure: hasDurabilityFailure,
      lastError: hasDurabilityFailure
          ? (_uncertainOversizedParkingMessage ??
              'Cloud work could not be verified in the durable outbox.')
          : _loadedAttentionMessage(
              loadIssues: state.loadIssues,
              paused: paused,
              attention: attention,
              accountId: accountId,
              strategyPublicId: strategyPublicId,
            ),
      accountOutbox: _accountSummary(accountId),
    );
  }

  /// The canvas dropped everything it drew and is drawn fresh from the
  /// server (a strategy opened or left, local ones included): no work
  /// already queued is on it any more, so every ack from here on is marked
  /// restored until the canvas queues new work.
  void forgetCanvasWork() {
    _canvasSession++;
    _canvasOpIds.clear();
    _ownLanded.clear();
  }

  int get canvasWorkCount => _canvasOpIds.length;

  int get landedCanvasWorkCount => _ownLanded.length;

  /// Whether [opId] is work the canvas holds: queued from its edits, or
  /// drawn on it from the outbox ([noteDrawnWork]).
  bool isCanvasWork(String opId) => _canvasOpIds.contains(opId);

  /// The canvas now shows [opIds], work recovered from the outbox that it
  /// drew on load: their acks are the canvas's own from here on, as if it
  /// had queued them. Ops no longer in the outbox are left out.
  void noteDrawnWork(Iterable<String> opIds) {
    final pendingOpIds = {
      for (final pending in state.pending) pending.op.opId,
    };
    _canvasOpIds.addAll(opIds.where(pendingOpIds.contains));
  }

  Future<void> enqueue(
    StrategyOp op, {
    bool flushImmediately = false,
  }) async {
    if (isPageChangeOp(op)) {
      await enqueuePageChange(op, flushImmediately: flushImmediately);
      return;
    }
    final entityKey = EntitySyncKey.forStrategyOp(op);
    if (entityKey == null) return;
    final pageId = entityKey.pageId;
    final strategyPublicId = state.strategyPublicId;
    if (strategyPublicId == null) {
      await (pageId == null
          ? _syncGenericOp(
              entityKey: entityKey,
              desiredOp: op,
              flushImmediately: flushImmediately,
            )
          : _syncPage(
              pageId: pageId,
              desiredOpsByEntityKey: {entityKey: op},
              clearMissing: false,
              flushImmediately: flushImmediately,
            ));
      return;
    }
    if (pageId != null) {
      await syncDesiredOpsForPage(
        strategyPublicId: strategyPublicId,
        pageId: pageId,
        desiredOpsByEntityKey: {entityKey: op},
        clearMissing: false,
        flushImmediately: flushImmediately,
      );
      return;
    }
    await syncDesiredGenericOp(
      strategyPublicId: strategyPublicId,
      entityKey: entityKey,
      desiredOp: op,
      flushImmediately: flushImmediately,
    );
  }

  /// Queues [ops], work for [strategyPublicId]; false when any was refused.
  /// [seenPage] goes with a page delete among them (see [enqueuePageChange]).
  Future<bool> enqueueAll(
    Iterable<StrategyOp> ops, {
    required String strategyPublicId,
    bool flushImmediately = false,
    SeenPage? seenPage,
  }) async {
    if (_refusedFor(strategyPublicId, 'A change')) return false;
    final taking = <Future<bool>>[];
    final writing = <Future<OutboxWrite>>[];
    final byPage = <String, Map<EntitySyncKey, StrategyOp>>{};
    for (final op in ops) {
      if (isPageChangeOp(op)) {
        taking.add(enqueuePageChange(
          op,
          seenPage: op is PageDeleteOp ? seenPage : null,
        ));
        continue;
      }
      final key = EntitySyncKey.forStrategyOp(op);
      if (key == null) continue;
      if (key.pageId == null) {
        writing.add(_syncGenericOp(entityKey: key, desiredOp: op));
      } else {
        (byPage[key.pageId!] ??= <EntitySyncKey, StrategyOp>{})[key] = op;
      }
    }
    for (final entry in byPage.entries) {
      writing.add(syncDesiredOpsForPage(
        strategyPublicId: strategyPublicId,
        pageId: entry.key,
        desiredOpsByEntityKey: entry.value,
        clearMissing: false,
      ));
    }
    final pageChangesTaken = (await Future.wait(taking)).every((took) => took);
    final writes = await Future.wait(writing);
    final refused = [
      for (final write in writes)
        if (write != OutboxWrite.written) write.name,
    ];
    if (refused.isNotEmpty) {
      AppErrorReporter.reportError(
        '${refused.length} of ${writes.length} writes for '
        '$strategyPublicId were not queued (${refused.join(', ')}); '
        'the others were.',
        source: 'strategy_op_queue:enqueue_all',
      );
    }
    return pageChangesTaken && !writes.contains(OutboxWrite.otherStrategy);
  }

  /// Adds [op], a page change (see isPageChangeOp), to the end of the
  /// active strategy's ordered list of them, so no change to a page
  /// replaces another. Only a change the server has never been sent is folded into:
  /// a rename into the newest change to its page, if that is an add or a
  /// rename, and a move into the move of the same page made just before it.
  /// Anything else waits behind what is already there, a delete included:
  /// a change that was sent may have landed even when its answer never
  /// came, so nothing is taken back on the assumption it did not.
  ///
  /// A delete keeps [seenPage], the page as the user saw it, for the check
  /// it goes through when it was not made and sent within one connection
  /// (see [_pageChangedSinceDelete]).
  Future<bool> enqueuePageChange(
    StrategyOp op, {
    bool flushImmediately = false,
    SeenPage? seenPage,
  }) async {
    if (_refusedForItsOwn('A page change')) return false;
    assert(isPageChangeOp(op));
    final madeLive = liveStamp;
    return _serializeWrite(() async {
      await _appendPageChangeLocked(
        op,
        flushImmediately: flushImmediately,
        seenPage: seenPage,
        madeLive: madeLive,
      );
      return true;
    });
  }

  Future<void> _appendPageChangeLocked(
    StrategyOp op, {
    required bool flushImmediately,
    required SeenPage? seenPage,
    required int? madeLive,
  }) async {
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    final pageId = op.pagePublicId;
    if (accountId == null || strategyPublicId == null || pageId == null) {
      state = state.copyWith(
        lastError: 'Cloud work could not be queued without an active account.',
        hasDurabilityFailure: true,
      );
      return;
    }
    final list = _pageChangeRecords(accountId, strategyPublicId);
    bool forPage(DurableOutboxRecord record) =>
        record.pending.op.pagePublicId == pageId;
    bool neverSent(DurableOutboxRecord record) =>
        record.status == DurableOutboxStatus.queued &&
        !_mayHaveLanded(record) &&
        !_uncertainDurableRecords.contains(record.storageKey);
    try {
      final newest = list.where(forPage).lastOrNull;
      final last = list.lastOrNull;
      if (op is PageReorderOp &&
          last != null &&
          neverSent(last) &&
          last.pending.op is PageReorderOp &&
          forPage(last)) {
        // Moved again with nothing made since: the newer place stands.
        await _putRecord(last.copyWith(
          pending: PendingOp(
            op: PageReorderOp(
              opId: const Uuid().v4(),
              pagePublicId: pageId,
              sortIndex: op.sortIndex,
              expectedStrategyRevision: last.pending.op.expectedRevision!,
            ),
            clientId: last.pending.clientId,
          ),
          updatedAt: DateTime.now(),
        ));
      } else if (op is PagePatchOp &&
          newest != null &&
          neverSent(newest) &&
          (newest.pending.op is PageAddOp ||
              newest.pending.op is PagePatchOp)) {
        final waiting = newest.pending.op;
        final merged = waiting is PagePatchOp
            // Kept at the revision the waiting rename has: it may have
            // moved past this device's own changes since it was made.
            ? PagePatchOp(
                opId: const Uuid().v4(),
                pagePublicId: pageId,
                payload: {...waiting.payload, ...op.payload},
                expectedPageRevision: waiting.expectedPageRevision,
              )
            : _mergeQueuedIntent(waiting, op)!;
        await _putRecord(newest.copyWith(
          pending: PendingOp(op: merged, clientId: newest.pending.clientId),
          updatedAt: DateTime.now(),
        ));
      } else {
        final now = DateTime.now();
        final oversized = cloudOperationExceedsPolicy(op);
        await _putRecord(DurableOutboxRecord(
          accountId: accountId,
          strategyPublicId: strategyPublicId,
          entityKey: EntitySyncKey.pageChange(const Uuid().v4()),
          pending: PendingOp(op: op, clientId: state.clientId!),
          status: oversized
              ? DurableOutboxStatus.attention
              : DurableOutboxStatus.queued,
          createdAt: now,
          updatedAt: now,
          lastError: oversized ? cloudOperationTooLargeMessage : null,
          pageChangeSequence: list.fold<int>(
                0,
                (last, record) =>
                    math.max(last, record.pageChangeSequence ?? 0),
              ) +
              1,
          seenPage: op is PageDeleteOp ? seenPage : null,
        ));
        // A delete made while connected, and sent with no disconnect
        // since, goes as it always has: unread (see
        // [_pageChangedSinceDelete]).
        if (op is PageDeleteOp) _markLive(op, madeLive: madeLive);
      }
    } catch (error, stackTrace) {
      _recordPersistenceFailure(error, stackTrace);
      return;
    }
    _pruneCanvasOpIds();
    _refreshActiveQueueView();
  }

  static bool _isPageChange(DurableOutboxRecord record) =>
      record.entityKey.kind == EntitySyncKeyKind.pageChange;

  /// [strategyPublicId]'s page changes, in the order they were made: each
  /// as last saved, or as last asked for when that save failed.
  List<DurableOutboxRecord> _pageChangeRecords(
    String accountId,
    String strategyPublicId,
  ) {
    final byStorageKey = <String, DurableOutboxRecord>{
      for (final record in [
        ..._recordsByStorageKey.values,
        ..._uncertainDurableIntents.values,
      ])
        if (record.accountId == accountId &&
            record.strategyPublicId == strategyPublicId &&
            _isPageChange(record))
          record.storageKey: record,
    };
    return byStorageKey.values.toList()..sort(_inListOrder);
  }

  /// Whether [record] holds page changes as builds before the list saved
  /// them (outbox versions 1 to 3): in its page's descriptor slot, as its
  /// change or the one waiting behind it. Such a record is read, merged
  /// as those builds did, and the list's own changes wait for it. Nothing
  /// rewrites it into the list.
  static bool _isOldPageChange(DurableOutboxRecord record) =>
      record.entityKey.kind == EntitySyncKeyKind.pageDescriptor &&
      [record.pending.op, record.successorPending?.op]
          .any((op) => op != null && isPageChangeOp(op));

  /// [strategyPublicId]'s page changes saved by a build before the list
  /// (see [_isOldPageChange]), in the order those builds send them: the
  /// outbox's own order.
  List<DurableOutboxRecord> _oldPageChangeRecords(
    String accountId,
    String strategyPublicId,
  ) =>
      [
        for (final record in _recordsByStorageKey.values)
          if (record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId &&
              _isOldPageChange(record))
            record,
      ];

  static int _inListOrder(DurableOutboxRecord left, DurableOutboxRecord right) {
    final place =
        (left.pageChangeSequence ?? 0).compareTo(right.pageChangeSequence ?? 0);
    return place != 0 ? place : left.createdAt.compareTo(right.createdAt);
  }

  /// The active strategy's page changes that landed in this session, each
  /// with the revision it landed at, oldest first: drawn until a read shows
  /// them (see [pageChangesToDraw]).
  final List<({StrategyOp op, int revision, bool applied})> _landedPageChanges =
      [];

  /// The strategy revision [snapshot]'s pages are drawn at: its read's, or
  /// the revision this device's own add, delete or reorder was applied at
  /// since, if later. That one was checked against the revision before it,
  /// which this device knew, so the pages drawn are exactly the server's at
  /// it. A change made from them is made against it. (One the server found
  /// nothing to do for says nothing about who made its revision.)
  int drawnStrategyRevision(RemoteEditorSnapshot snapshot) {
    var revision = snapshot.header.revision;
    if (snapshot.header.publicId != state.strategyPublicId) return revision;
    for (final landed in _landedPageChanges) {
      if (landed.applied && renumbersPages(landed.op)) {
        revision = math.max(revision, landed.revision);
      }
    }
    return revision;
  }

  /// The page changes to draw over [snapshot]'s list of pages, oldest first
  /// (see drawPages): the active strategy's that landed but [snapshot]'s
  /// read does not show yet, then every one still waiting, sent or not,
  /// paused or refused, as the canvas draws waiting work.
  List<StrategyOp> pageChangesToDraw(RemoteEditorSnapshot snapshot) {
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    if (accountId == null ||
        strategyPublicId == null ||
        snapshot.header.publicId != strategyPublicId) {
      return const [];
    }
    final old = _oldPageChangeRecords(accountId, strategyPublicId);
    return [
      for (final landed in _landedPageChanges)
        if (!_readShows(snapshot, landed)) landed.op,
      for (final record in old)
        if (isPageChangeOp(record.pending.op)) record.pending.op,
      for (final record in old)
        if (record.successorPending?.op case final successor?
            when isPageChangeOp(successor))
          successor,
      for (final record in _pageChangeRecords(accountId, strategyPublicId))
        record.pending.op,
    ];
  }

  static bool _readShows(
    RemoteEditorSnapshot snapshot,
    ({StrategyOp op, int revision, bool applied}) landed,
  ) {
    if (renumbersPages(landed.op)) {
      return snapshot.header.revision >= landed.revision;
    }
    final page = snapshot.pages
        .where((page) => page.publicId == landed.op.pagePublicId)
        .firstOrNull;
    return page == null || page.revision >= landed.revision;
  }

  /// The revision of each page this device's own rename (or side change
  /// from the list) moved it to since [snapshot]'s read, as #331's
  /// knownStrategyHeader does for the strategy: a rename made from the page
  /// as drawn is made against it, and not refused for this device's own
  /// change.
  Map<String, int> landedPageRevisions(RemoteEditorSnapshot snapshot) {
    if (snapshot.header.publicId != state.strategyPublicId) return const {};
    final revisions = <String, int>{};
    for (final landed in _landedPageChanges) {
      final pageId = landed.op.pagePublicId;
      if (!landed.applied ||
          landed.op is! PagePatchOp ||
          pageId == null ||
          _readShows(snapshot, landed)) {
        continue;
      }
      revisions[pageId] = math.max(revisions[pageId] ?? 0, landed.revision);
    }
    return revisions;
  }

  /// Whether the active strategy's page [pageId] was deleted on this device
  /// and the delete has not landed yet.
  bool isDeletedHere(String pageId) {
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    if (accountId == null || strategyPublicId == null) return false;
    return [
      for (final record in [
        ..._oldPageChangeRecords(accountId, strategyPublicId),
        ..._pageChangeRecords(accountId, strategyPublicId),
      ]) ...[
        record.pending.op,
        if (record.successorPending case final successor?) successor.op,
      ],
    ].any((op) => op is PageDeleteOp && op.pagePublicId == pageId);
  }

  /// Queues the copy of a page this computer made for "+" (see
  /// page_made_here.dart) for [strategyPublicId], which must be the active
  /// strategy: [add], which copies nothing on the server, at the end of the
  /// page changes, then [content], what the copy holds, as work for its page
  /// made off the canvas (see [enqueueOffCanvas]). The add and its content
  /// are stored in one write, so the copy is kept whole or not at all. False,
  /// with nothing queued, when that write fails (the queue reports the
  /// failure) or another strategy is active.
  Future<bool> enqueuePageCopy(
    PageAddOp add,
    List<StrategyOp> content, {
    required String strategyPublicId,
  }) {
    assert(add.copyContentFromPagePublicId == null);
    if (_refusedFor(strategyPublicId, 'A page copy')) {
      return Future.value(false);
    }
    final accountId = state.accountId;
    final clientId = state.clientId;
    if (accountId == null ||
        clientId == null ||
        state.strategyPublicId != strategyPublicId) {
      return Future.value(false);
    }
    return _serializeWrite(() async {
      final list = _pageChangeRecords(accountId, strategyPublicId);
      final now = DateTime.now();
      final oversized = cloudOperationExceedsPolicy(add);
      final addRecord = DurableOutboxRecord(
        accountId: accountId,
        strategyPublicId: strategyPublicId,
        entityKey: EntitySyncKey.pageChange(const Uuid().v4()),
        pending: PendingOp(op: add, clientId: clientId),
        status: oversized
            ? DurableOutboxStatus.attention
            : DurableOutboxStatus.queued,
        createdAt: now,
        updatedAt: now,
        lastError: oversized ? cloudOperationTooLargeMessage : null,
        pageChangeSequence: list.fold<int>(
              0,
              (last, record) => math.max(last, record.pageChangeSequence ?? 0),
            ) +
            1,
      );
      return _putPageCopyLocked(addRecord, content, clientId: clientId);
    });
  }

  /// Turns the add of [pageId] in [strategyPublicId] that "+" queued for
  /// the server to copy the page into one that copies nothing, with
  /// [content], the copy this computer made, queued behind it, all in one
  /// write (see [enqueuePageCopy]). The add keeps its place among the page
  /// changes. Only an add never sent is changed, as enqueuePageChange
  /// judges it: one sent may have landed, copy and all. False, changing
  /// nothing, for any other, or when the write fails.
  Future<bool> copyWaitingPageAddHere(
    String pageId,
    List<StrategyOp> content, {
    required String strategyPublicId,
  }) {
    if (_refusedFor(strategyPublicId, 'A page copy')) {
      return Future.value(false);
    }
    final accountId = state.accountId;
    if (accountId == null || state.strategyPublicId != strategyPublicId) {
      return Future.value(false);
    }
    return _serializeWrite(() async {
      final waiting = _pageChangeRecords(accountId, strategyPublicId)
          .where((record) =>
              record.pending.op is PageAddOp &&
              record.pending.op.pagePublicId == pageId)
          .firstOrNull;
      final add = waiting?.pending.op;
      if (waiting == null ||
          add is! PageAddOp ||
          add.copyContentFromPagePublicId == null ||
          waiting.status != DurableOutboxStatus.queued ||
          _mayHaveLanded(waiting) ||
          _uncertainDurableRecords.contains(waiting.storageKey) ||
          !identical(_recordsByStorageKey[waiting.storageKey], waiting)) {
        return false;
      }
      final addRecord = waiting.copyWith(
        pending: PendingOp(
          op: PageAddOp(
            opId: const Uuid().v4(),
            pagePublicId: add.pagePublicId,
            payload: add.payload,
            sortIndex: add.sortIndex,
            expectedStrategyRevision: add.expectedStrategyRevision,
          ),
          clientId: waiting.pending.clientId,
        ),
        updatedAt: DateTime.now(),
      );
      return _putPageCopyLocked(
        addRecord,
        content,
        clientId: waiting.pending.clientId,
      );
    });
  }

  /// Stores [addRecord], naming the copy's items and lineup groups (see
  /// DurableOutboxRecord.pageCopyKeys), and a new record for each op of
  /// [content], work for the new page that waits for its add (see
  /// DurableOutboxRecord.waitsForPageAdd), in one write, then holds them.
  /// False, holding none of them, when the write fails.
  Future<bool> _putPageCopyLocked(
    DurableOutboxRecord addRecord,
    List<StrategyOp> content, {
    required String clientId,
  }) async {
    final records = [
      addRecord.copyWith(pageCopyKeys: [
        for (final op in content) '${EntitySyncKey.forStrategyOp(op)!}',
      ]),
      for (final op in content)
        DurableOutboxRecord(
          accountId: addRecord.accountId,
          strategyPublicId: addRecord.strategyPublicId,
          entityKey: EntitySyncKey.forStrategyOp(op)!,
          pending: PendingOp(op: op, clientId: clientId),
          status: cloudOperationExceedsPolicy(op)
              ? DurableOutboxStatus.attention
              : DurableOutboxStatus.queued,
          createdAt: addRecord.createdAt,
          updatedAt: addRecord.updatedAt,
          lastError: cloudOperationExceedsPolicy(op)
              ? cloudOperationTooLargeMessage
              : null,
          waitsForPageAdd: true,
        ),
    ];
    try {
      await _store.putAll(records);
    } catch (error, stackTrace) {
      _recordPersistenceFailure(error, stackTrace);
      return false;
    }
    for (final record in records) {
      _recordsByStorageKey[record.storageKey] = record;
    }
    _publishAccountSummary();
    _refreshActiveQueueView();
    return true;
  }

  /// Queues [op], work for a page the canvas did not draw it on (an item
  /// copied to another page). Its ack is marked restored: if that page is
  /// on screen by then, it shows the item from the server's copy, like a
  /// teammate's, instead of taking it as something the canvas removed.
  /// Returns whether the queue holds [op]: nothing on screen keeps it, so
  /// when the outbox could not store it, the caller must say so.
  Future<bool> enqueueOffCanvas(
    StrategyOp op, {
    required String strategyPublicId,
    bool flushImmediately = false,
  }) async {
    if (_refusedFor(strategyPublicId, 'A change')) return false;
    final key = EntitySyncKey.forStrategyOp(op)!;
    final canvasSession = _canvasSession;
    final madeLive = liveStamp;
    await _serializeWrite(() => _syncDesiredLocked(
          keys: <EntitySyncKey>{key},
          desiredOps: <EntitySyncKey, StrategyOp?>{key: op},
          flushImmediately: flushImmediately,
          canvasSession: canvasSession,
          madeLive: madeLive,
          onCanvas: false,
        ));
    return state.pending.any(
          (pending) => EntitySyncKey.forStrategyOp(pending.op) == key,
        ) ||
        state.lastAckBatch.any((acked) => acked.entityKey == key);
  }

  Future<OutboxWrite> syncDesiredGenericOp({
    required String strategyPublicId,
    required EntitySyncKey entityKey,
    required StrategyOp? desiredOp,
    bool flushImmediately = false,
  }) {
    if (_refusalOf(strategyPublicId, 'A change') case final refusal?) {
      return Future.value(refusal);
    }
    return _syncGenericOp(
      entityKey: entityKey,
      desiredOp: desiredOp,
      flushImmediately: flushImmediately,
    );
  }

  Future<OutboxWrite> _syncGenericOp({
    required EntitySyncKey entityKey,
    required StrategyOp? desiredOp,
    bool flushImmediately = false,
  }) {
    final canvasSession = _canvasSession;
    final madeLive = liveStamp;
    return _serializeWrite(() => _syncDesiredLocked(
          keys: <EntitySyncKey>{entityKey},
          desiredOps: <EntitySyncKey, StrategyOp?>{entityKey: desiredOp},
          flushImmediately: flushImmediately,
          canvasSession: canvasSession,
          madeLive: madeLive,
        ));
  }

  OutboxWrite? _refusalOf(String strategyPublicId, String what) {
    final boundTo = state.strategyPublicId;
    if (boundTo != null && boundTo != strategyPublicId) {
      AppErrorReporter.reportError(
        '$what of $strategyPublicId was written to the old cloud queue while '
        'it held $boundTo; nothing was queued.',
        source: 'strategy_op_queue:other_strategy',
        promptUser: false,
      );
      return OutboxWrite.otherStrategy;
    }
    if (storeOwns(ref.read(storeOwnedProvider), strategyPublicId)) {
      AppErrorReporter.reportError(
        '$what of $strategyPublicId, which the store owns, was written to the '
        'old cloud queue; nothing was queued.',
        source: 'strategy_op_queue:store_owned',
        promptUser: false,
      );
      return OutboxWrite.failed;
    }
    if (ref.read(storeNotOwnedProvider)
        case NotStoreOwned(strategyId: final open, :final reason)
        when open == strategyPublicId && reason != NotOwnedReason.cannotEdit) {
      AppErrorReporter.reportError(
        '$what of $strategyPublicId, which is open view only, was written to '
        'the old cloud queue; nothing was queued.',
        source: 'strategy_op_queue:view_only',
        promptUser: false,
      );
      return OutboxWrite.failed;
    }
    AppErrorReporter.reportError(
      '$what of $strategyPublicId was written to the old cloud queue, which '
      'takes no new work; nothing was queued.',
      source: 'strategy_op_queue:no_new_work',
      promptUser: false,
    );
    return OutboxWrite.failed;
  }

  bool _refusedFor(String strategyPublicId, String what) =>
      _refusalOf(strategyPublicId, what) != null;

  bool _refusedForItsOwn(String what) => switch (state.strategyPublicId) {
        final boundTo? => _refusedFor(boundTo, what),
        null => false,
      };

  @override
  List<DurableOutboxRecord> workFor(
    String strategyPublicId, {
    required String accountId,
  }) =>
      [
        for (final record in _recordsByStorageKey.values)
          if (record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId)
            record,
      ];

  @override
  Set<String> strategiesWithWork({required String accountId}) => {
        for (final record in _recordsByStorageKey.values)
          if (record.accountId == accountId) record.strategyPublicId,
      };

  @override
  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> records) =>
      _serializeWrite(() async {
        final removed = <String>{};
        try {
          for (final record in records) {
            final current = _recordsByStorageKey[record.storageKey];
            if (current == null ||
                current.pending.op.opId != record.pending.op.opId ||
                current.successorPending?.op.opId !=
                    record.successorPending?.op.opId) {
              continue;
            }
            await _store.remove(record.storageKey);
            _recordsByStorageKey.remove(record.storageKey);
            removed.add(record.storageKey);
          }
        } catch (error, stackTrace) {
          log('Old outbox records were not removed: $error',
              name: 'strategy_outbox', error: error, stackTrace: stackTrace);
          return OldRecordsNotRemoved('$error');
        } finally {
          if (state.loadIssues
              .any((issue) => removed.contains(issue.storageKey))) {
            state = state.copyWith(loadIssues: [
              for (final issue in state.loadIssues)
                if (!removed.contains(issue.storageKey)) issue,
            ]);
          }
          _publishAccountSummary();
        }
        return const OldRecordsGone();
      });

  @override
  void leaveUnmoved(List<DurableOutboxRecord> records, String why) {
    final known = {for (final issue in state.loadIssues) issue.storageKey};
    final left = [
      for (final record in records)
        if (!known.contains(record.storageKey))
          DurableOutboxLoadIssue(storageKey: record.storageKey, error: why),
    ];
    if (left.isEmpty) return;
    AppErrorReporter.reportError(
      '${left.length} old outbox record(s) stay in the old outbox: $why',
      source: 'strategy_op_queue:not_moved',
      promptUser: false,
    );
    state = state.copyWith(
      loadIssues: [...state.loadIssues, ...left],
      lastError: unreadableOutboxMessage,
    );
  }

  bool holdsWorkFor(String strategyPublicId, {required String? accountId}) =>
      !state.durableLoaded ||
      state.hasDurabilityFailure ||
      [..._recordsByStorageKey.values, ..._uncertainDurableIntents.values]
          .any((record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId);

  Future<OutboxWrite> syncDesiredOpsForPage({
    required String strategyPublicId,
    required String pageId,
    required Map<EntitySyncKey, StrategyOp> desiredOpsByEntityKey,
    bool clearMissing = true,
    bool flushImmediately = false,
    int? madeLive = _judgeLiveNow,
  }) {
    if (_refusalOf(strategyPublicId, 'A page') case final refusal?) {
      return Future.value(refusal);
    }
    return _syncPage(
      pageId: pageId,
      desiredOpsByEntityKey: desiredOpsByEntityKey,
      clearMissing: clearMissing,
      flushImmediately: flushImmediately,
      madeLive: madeLive,
    );
  }

  Future<OutboxWrite> _syncPage({
    required String pageId,
    required Map<EntitySyncKey, StrategyOp> desiredOpsByEntityKey,
    bool clearMissing = true,
    bool flushImmediately = false,
    int? madeLive = _judgeLiveNow,
  }) {
    final canvasSession = _canvasSession;
    // Whether this work is made live is judged now, as it is made, not when
    // its turn to be written comes, unless the caller judged it earlier
    // (null: made offline).
    if (madeLive == _judgeLiveNow) madeLive = liveStamp;
    // A desired op the queue already holds is work kept as it is (live sync
    // keeps recovered work this way), not a new edit. Read now: by the time
    // this write runs it may have landed and left the queue.
    final heldOpIds = {for (final pending in state.pending) pending.op.opId};
    return _serializeWrite(() async {
      final keys = clearMissing
          ? <EntitySyncKey>{
              ...state.queuedByEntityKey.keys
                  .where((key) => key.pageId == pageId),
              ...state.pausedByEntityKey.keys
                  .where((key) => key.pageId == pageId),
              ...state.inFlightByEntityKey.keys
                  .where((key) => key.pageId == pageId),
              ...state.successorByEntityKey.keys
                  .where((key) => key.pageId == pageId),
              ...desiredOpsByEntityKey.keys,
            }
          : desiredOpsByEntityKey.keys.toSet();
      final write = await _syncDesiredLocked(
        keys: keys,
        desiredOps: <EntitySyncKey, StrategyOp?>{
          for (final key in keys) key: desiredOpsByEntityKey[key],
        },
        flushImmediately: flushImmediately,
        canvasSession: canvasSession,
        heldOpIds: heldOpIds,
        madeLive: madeLive,
      );
      return write == OutboxWrite.written &&
              _hasUnstoredWrite(desiredOpsByEntityKey.keys)
          ? OutboxWrite.failed
          : write;
    });
  }

  bool _hasUnstoredWrite(Iterable<EntitySyncKey> keys) {
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    if (accountId == null || strategyPublicId == null) return false;
    return keys.any((key) => _uncertainDurableIntents.containsKey(
          DurableOutboxRecord.createStorageKey(
            accountId: accountId,
            strategyPublicId: strategyPublicId,
            entityKey: key,
          ),
        ));
  }

  /// [canvasSession] is the canvas's session when the desired ops were
  /// asked for: ops made from them are the canvas's work only if it has not
  /// been drawn fresh since. A desired op in [heldOpIds] was already queued
  /// then, so it is not the canvas's work; if it has landed or been
  /// replaced since, whatever the queue now holds for its entity is left as
  /// it is. Ops made with [onCanvas] false are never the canvas's work.
  /// [madeLive] is the live stamp the work was made with (see [_markLive]).
  Future<OutboxWrite> _syncDesiredLocked({
    required Set<EntitySyncKey> keys,
    required Map<EntitySyncKey, StrategyOp?> desiredOps,
    required bool flushImmediately,
    required int canvasSession,
    required int? madeLive,
    Set<String> heldOpIds = const {},
    bool onCanvas = true,
  }) async {
    void writtenByCanvas(
      PendingOp pending,
      StrategyOp desired, {
      StrategyOp? from,
    }) {
      // Work the queue already held (recovered after a restart, say) is
      // not newly made, live or not.
      if (!heldOpIds.contains(desired.opId)) {
        _markLive(pending.op, madeLive: madeLive, from: from);
      }
      if (onCanvas &&
          canvasSession == _canvasSession &&
          !heldOpIds.contains(desired.opId)) {
        _canvasOpIds.add(pending.op.opId);
      }
    }

    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    if (accountId == null || strategyPublicId == null) {
      final hasWork = desiredOps.values.any((op) => op != null);
      if (hasWork) {
        state = state.copyWith(
          lastError:
              'Cloud work could not be queued without an active account.',
          hasDurabilityFailure: true,
        );
      }
      return hasWork ? OutboxWrite.noAccount : OutboxWrite.written;
    }

    final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.queuedByEntityKey,
    );
    final paused = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.pausedByEntityKey,
    );
    final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.attentionByEntityKey,
    );
    final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.successorByEntityKey,
    );
    var changed = false;
    _storingMany = true;
    try {
      for (final key in keys) {
        if (_awaitingRemoteAdoption.contains(key)) continue;
        // Page changes wait in their list, which reconciling a page's
        // content never touches.
        if (key.kind == EntitySyncKeyKind.pageChange) continue;
        final made = desiredOps[key];
        final existing = queued[key];
        final inFlightIntent = state.inFlightByEntityKey[key];
        final inFlight = inFlightIntent?.pending.op;
        final successorIntent = successors[key];
        final pausedIntent = paused[key];
        final attentionIntent = attention[key];
        if (made != null && heldOpIds.contains(made.opId)) {
          // Kept work that has landed or been replaced since is not written
          // again.
          if (![
            existing?.pending,
            inFlightIntent?.pending,
            successorIntent?.pending,
            pausedIntent?.pending,
            attentionIntent?.pending,
          ].any((pending) => pending?.op.opId == made.opId)) {
            continue;
          }
          // Kept paused or refused work stays as it is, unless its record
          // could not be saved and is written again here.
          if ((pausedIntent != null || attentionIntent != null) &&
              !_uncertainDurableRecords.contains(
                DurableOutboxRecord.createStorageKey(
                  accountId: accountId,
                  strategyPublicId: strategyPublicId,
                  entityKey: key,
                ),
              )) {
            continue;
          }
        }
        final desired = made == null || heldOpIds.contains(made.opId)
            ? made
            : _behindOwnLanded(key, made);

        // A rejected op remains the durable authority until the user
        // explicitly retries it. Reconciliation may update its successor, but
        // it must never make rejected work eligible for an automatic flush.
        if (attentionIntent != null) {
          if (desired == null) continue;
          final storageKey = DurableOutboxRecord.createStorageKey(
            accountId: accountId,
            strategyPublicId: strategyPublicId,
            entityKey: key,
          );
          final current =
              _recordForActiveKey(key) ?? _uncertainDurableIntents[storageKey];
          if (current == null) {
            throw StateError('Durable attention record is missing for $key.');
          }
          if (_sameIntent(attentionIntent.pending.op, desired)) {
            final hasUncertainDurableRecord =
                _uncertainDurableRecords.contains(storageKey);
            if (successorIntent != null || hasUncertainDurableRecord) {
              final recoveredOversizedParking =
                  _uncertainOversizedParking.contains(storageKey);
              final isOversized =
                  cloudOperationExceedsPolicy(current.pending.op);
              final requeues = hasUncertainDurableRecord && !isOversized;
              // Dropping only the successor leaves the refused change as it
              // was, so it keeps the server's reason for refusing it.
              await _putRecord(current.copyWith(
                status: isOversized
                    ? DurableOutboxStatus.attention
                    : (requeues ? DurableOutboxStatus.queued : current.status),
                clearSuccessorPending: true,
                updatedAt: DateTime.now(),
                lastError: isOversized ? cloudOperationTooLargeMessage : null,
                clearError: requeues ||
                    current.lastError == cloudOperationTooLargeMessage,
              ));
              if (recoveredOversizedParking) {
                _uncertainOversizedParking.remove(storageKey);
                if (_uncertainOversizedParking.isEmpty) {
                  _uncertainOversizedParkingMessage = null;
                }
              }
              successors.remove(key);
              if (hasUncertainDurableRecord && !isOversized) {
                attention.remove(key);
                queued[key] = attentionIntent;
              }
              changed = true;
            }
            continue;
          }
          if (successorIntent != null &&
              _sameIntent(successorIntent.pending.op, desired) &&
              !_uncertainDurableRecords.contains(storageKey)) {
            continue;
          }
          final pending = PendingOp(
            op: successorIntent == null
                ? desired
                : _mergeQueuedIntent(successorIntent.pending.op, desired) ??
                    desired,
            clientId: successorIntent?.pending.clientId ??
                attentionIntent.pending.clientId,
          );
          writtenByCanvas(pending, desired, from: successorIntent?.pending.op);
          final recoveredOversizedParking =
              _uncertainOversizedParking.contains(current.storageKey);
          await _putRecord(current.copyWith(
            status: DurableOutboxStatus.attention,
            successorPending: pending,
            updatedAt: DateTime.now(),
            lastError: recoveredOversizedParking
                ? cloudOperationTooLargeMessage
                : null,
          ));
          if (recoveredOversizedParking) {
            _uncertainOversizedParking.remove(current.storageKey);
            if (_uncertainOversizedParking.isEmpty) {
              _uncertainOversizedParkingMessage = null;
            }
          }
          successors[key] = QueuedEntityIntent(
            entityKey: key,
            pending: pending,
          );
          changed = true;
          continue;
        }

        if (desired == null) {
          if (inFlight != null || successorIntent != null) {
            continue;
          }
          final current = existing ?? pausedIntent;
          if (current != null) {
            await _removeRecordIfCurrent(key, current.pending.op.opId);
            queued.remove(key);
            paused.remove(key);
            attention.remove(key);
            changed = true;
          }
          continue;
        }

        if (inFlight != null && _sameIntent(desired, inFlight)) {
          if (successorIntent != null) {
            await _putRecord(_recordFor(
              key: key,
              pending: inFlightIntent!.pending,
              status: DurableOutboxStatus.inFlight,
              clearSuccessorPending: true,
            ));
            successors.remove(key);
            changed = true;
          }
          continue;
        }

        if (inFlightIntent != null) {
          if (successorIntent != null &&
              _sameIntent(successorIntent.pending.op, desired)) {
            continue;
          }
          final predecessor = inFlightIntent.pending.op;
          final pending = PendingOp(
            op: _asSuccessorOf(
              successorIntent == null
                  ? desired
                  : _mergeQueuedIntent(successorIntent.pending.op, desired) ??
                      desired,
              predecessor,
              drawn: _canvasOpIds.contains(predecessor.opId),
            ),
            clientId: successorIntent?.pending.clientId ?? state.clientId!,
          );
          writtenByCanvas(pending, desired, from: successorIntent?.pending.op);
          await _putRecord(_recordFor(
            key: key,
            pending: inFlightIntent.pending,
            status: DurableOutboxStatus.inFlight,
            successorPending: pending,
          ));
          successors[key] = QueuedEntityIntent(
            entityKey: key,
            pending: pending,
          );
          queued.remove(key);
          changed = true;
          continue;
        }

        if (existing != null && successorIntent != null) {
          if (_sameIntent(existing.pending.op, desired)) {
            await _putRecord(_recordFor(
              key: key,
              pending: existing.pending,
              status: DurableOutboxStatus.queued,
              clearSuccessorPending: true,
            ));
            successors.remove(key);
            changed = true;
            continue;
          }
          if (_sameIntent(successorIntent.pending.op, desired)) {
            continue;
          }
          final pending = PendingOp(
            op: _asSuccessorOf(
              _mergeQueuedIntent(successorIntent.pending.op, desired) ??
                  desired,
              existing.pending.op,
              drawn: _canvasOpIds.contains(existing.pending.op.opId),
            ),
            clientId: successorIntent.pending.clientId,
          );
          writtenByCanvas(pending, desired, from: successorIntent.pending.op);
          await _putRecord(_recordFor(
            key: key,
            pending: existing.pending,
            status: DurableOutboxStatus.queued,
            successorPending: pending,
          ));
          successors[key] = QueuedEntityIntent(
            entityKey: key,
            pending: pending,
          );
          changed = true;
          continue;
        }

        if (existing != null && _sameIntent(existing.pending.op, desired)) {
          continue;
        }

        final base = pausedIntent ?? existing;
        final baseRecord = base == null ? null : _recordForActiveKey(key);
        if (base != null &&
            baseRecord?.pending.op.opId == base.pending.op.opId &&
            _mayHaveLanded(baseRecord!)) {
          // It was sent and no answer came, so it may have landed. It goes
          // again as it is, under its own op id, and this edit waits behind
          // it, as behind work being sent: folded into it under a new id,
          // the edit would be checked against what the server held before
          // the user's own change.
          if (successorIntent != null &&
              _sameIntent(successorIntent.pending.op, desired)) {
            continue;
          }
          final pending = PendingOp(
            op: _asSuccessorOf(
              successorIntent == null
                  ? desired
                  : _mergeQueuedIntent(successorIntent.pending.op, desired) ??
                      desired,
              base.pending.op,
              drawn: _canvasOpIds.contains(base.pending.op.opId),
            ),
            clientId: successorIntent?.pending.clientId ?? state.clientId!,
          );
          writtenByCanvas(pending, desired, from: successorIntent?.pending.op);
          await _putRecord(baseRecord.copyWith(
            successorPending: pending,
            updatedAt: DateTime.now(),
          ));
          successors[key] =
              QueuedEntityIntent(entityKey: key, pending: pending);
          changed = true;
          continue;
        }
        final merged = base == null
            ? desired
            : _mergeQueuedIntent(base.pending.op, desired);
        if (merged == null) {
          if (base != null) {
            await _removeRecordIfCurrent(key, base.pending.op.opId);
            queued.remove(key);
            paused.remove(key);
            attention.remove(key);
            changed = true;
          }
          continue;
        }

        final pending = PendingOp(
          op: merged,
          clientId: base?.pending.clientId ?? state.clientId!,
          attempts: base?.pending.attempts ?? 0,
          lastAttemptAt: base?.pending.lastAttemptAt,
        );
        writtenByCanvas(pending, desired, from: base?.pending.op);
        final record = _recordFor(
          key: key,
          pending: pending,
          status: cloudOperationExceedsPolicy(pending.op)
              ? DurableOutboxStatus.attention
              : DurableOutboxStatus.queued,
          lastError: cloudOperationExceedsPolicy(pending.op)
              ? cloudOperationTooLargeMessage
              : null,
        );
        await _putRecord(record);
        final intent = QueuedEntityIntent(entityKey: key, pending: pending);
        if (record.status == DurableOutboxStatus.attention) {
          attention[key] = intent;
          queued.remove(key);
        } else {
          queued[key] = intent;
          attention.remove(key);
        }
        paused.remove(key);
        changed = true;
      }
    } catch (error, stackTrace) {
      _storedMany();
      _recordPersistenceFailure(error, stackTrace);
      return OutboxWrite.failed;
    }
    _storedMany();
    if (!changed) return OutboxWrite.written;
    _pruneCanvasOpIds();
    final attentionMessage = _loadedAttentionMessage(
      loadIssues: state.loadIssues,
      paused: paused,
      attention: attention,
    );
    state = state.copyWith(
      queuedByEntityKey: queued,
      pausedByEntityKey: paused,
      attentionByEntityKey: attention,
      successorByEntityKey: successors,
      hasDurabilityFailure: _hasDurabilityFailureForCurrentAccount,
      lastError: attentionMessage,
      clearError: attentionMessage == null,
    );
    return OutboxWrite.written;
  }

  /// Holds the waiting work of each of [waiting]'s entities in attention,
  /// with [undrawableWorkMessage]: merged onto the server's version as it
  /// is now (at revision serverRevision), it can't be read. It is neither
  /// sent nor dropped until the user chooses: Keep mine saves the user's
  /// version whole over the server's at that revision, Use cloud drops it.
  /// Only work still waiting as the op the page tried to draw (opId) and
  /// not being sent is held; refused work keeps its own reason.
  Future<void> holdWorkThatNoLongerFits(
    Map<EntitySyncKey, ({String opId, int? serverRevision})> waiting,
  ) {
    return _serializeWrite(() async {
      var changed = false;
      try {
        for (final MapEntry(:key, value: (:opId, :serverRevision))
            in waiting.entries) {
          final record = _recordForActiveKey(key);
          if (record == null ||
              record.pending.op.opId != opId ||
              record.lastError == undrawableWorkMessage ||
              // Refused for a reason of its own (a deleted page, lost edit
              // access, an older format): that reason stands.
              (record.status == DurableOutboxStatus.attention &&
                  !_refusedAsConflict(record.lastError))) {
            continue;
          }
          await _putRecord(record.copyWith(
            status: DurableOutboxStatus.attention,
            updatedAt: DateTime.now(),
            lastError: undrawableWorkMessage,
            latestServerRevision: serverRevision ?? record.latestServerRevision,
          ));
          changed = true;
        }
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
        return;
      }
      if (changed) _refreshActiveQueueView(clearError: true);
    });
  }

  /// Whether [refusal] says the server refused the work because it collided
  /// with the row as it is now: what Keep mine resolves by sending the
  /// user's version over it.
  static bool _refusedAsConflict(String? refusal) => {
        OpRejectionReason.fieldConflict.wireName,
        OpRejectionReason.mergeInvalid.wireName,
        OpRejectionReason.revisionMismatch.wireName,
        OpRejectionReason.missingExpectedRevision.wireName,
      }.contains(refusal);

  void clearStaleError() {
    if (state.lastError == null ||
        state.isFlushing ||
        state.pending.isNotEmpty ||
        state.loadIssues.isNotEmpty) return;
    state = state.copyWith(clearError: true);
  }

  Future<void> retryPaused({bool flushImmediately = true}) {
    return _serializeWrite(() async {
      if (state.pausedByEntityKey.isEmpty) return;
      final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.queuedByEntityKey,
      );
      final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.attentionByEntityKey,
      );
      try {
        for (final entry in state.pausedByEntityKey.entries) {
          // A fresh count of attempts, but it keeps when it was last sent:
          // sent before, it may have landed (see _mayHaveLanded).
          final pending = PendingOp(
            op: entry.value.pending.op,
            clientId: entry.value.pending.clientId,
            lastAttemptAt: entry.value.pending.lastAttemptAt,
          );
          final isOversized = cloudOperationExceedsPolicy(pending.op);
          await _putRecord(_recordFor(
            key: entry.key,
            pending: pending,
            status: isOversized
                ? DurableOutboxStatus.attention
                : DurableOutboxStatus.queued,
            lastError: isOversized ? cloudOperationTooLargeMessage : null,
          ));
          final intent =
              QueuedEntityIntent(entityKey: entry.key, pending: pending);
          if (isOversized) {
            attention[entry.key] = intent;
            queued.remove(entry.key);
          } else {
            queued[entry.key] = intent;
          }
        }
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
        return;
      }
      state = state.copyWith(
        queuedByEntityKey: queued,
        pausedByEntityKey: const <EntitySyncKey, QueuedEntityIntent>{},
        attentionByEntityKey: attention,
        hasDurabilityFailure: _hasDurabilityFailureForCurrentAccount,
        clearError: attention.isEmpty && state.loadIssues.isEmpty,
      );
    });
  }

  /// Rebases server-rejected intents only after an explicit user action.
  ///
  /// The server revision is stored with the durable attention record, so the
  /// same recovery remains available after an app restart. Ordinary page
  /// reconciliation never removes these records.
  Future<void> retryRejected({bool flushImmediately = true}) =>
      _retryAttention(flushImmediately: flushImmediately);

  /// Sends again, as they were, the changes to [pageId] the server refused
  /// while the page was in its trash: it has just been restored. Each goes
  /// under a new op id, since the server answers a known one as it did
  /// before.
  Future<void> retryRestoredPage(String pageId) => retryRestoredPages({pageId});

  /// Re-sends the edits refused because their page was deleted, for the pages
  /// in [livePageIds], which are live again (restored here or by anyone).
  Future<void> retryRestoredPages(Set<String> livePageIds) => _retryAttention(
        flushImmediately: true,
        only: (key, record) =>
            livePageIds
                .contains(key.pageId ?? record?.pending.op.pagePublicId) &&
            record?.lastError == pageDeletedMessage,
      );

  Future<void> _retryAttention({
    required bool flushImmediately,
    bool Function(EntitySyncKey key, DurableOutboxRecord? record)? only,
  }) {
    return _serializeWrite(() async {
      if (state.attentionByEntityKey.isEmpty) return;
      final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.queuedByEntityKey,
      );
      final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.attentionByEntityKey,
      );
      final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.successorByEntityKey,
      );
      var changed = false;
      try {
        for (final entry in state.attentionByEntityKey.entries) {
          final record = _recordForActiveKey(entry.key);
          if (only != null && !only(entry.key, record)) continue;
          // Only Delete anyway sends it (see deleteHeldPagesAnyway).
          if (_isHeldPageDelete(record)) continue;
          // A copy cut short has nothing whole to send: copying the page
          // again, or Use cloud, are the ways out.
          if (isIncompletePageCopyReason(record?.lastError)) continue;
          final rejected = entry.value.pending;
          final rejectedOp = rejected.op;
          final successor = record?.successorPending;
          final retryOp = successor?.op ?? rejectedOp;
          // No server takes a lineup change in the old cloud format; sending
          // it again would only bring it back here.
          if (isRetiredCloudLineupOp(retryOp)) continue;
          final isPayloadPolicyAttention =
              record?.lastError == cloudOperationTooLargeMessage ||
                  cloudOperationExceedsPolicy(rejectedOp);
          // Nothing moved on the server: a change to a page in the trash is
          // re-sent as it was once the page is restored.
          final isOnDeletedPage = record?.lastError == pageDeletedMessage;
          final retriesAsSent = isPayloadPolicyAttention || isOnDeletedPage;
          final retryRevision =
              record?.latestServerRevision ?? rejectedOp.expectedRevision;
          if (!retriesAsSent && retryRevision == null) continue;
          final isTombstoneRestore =
              (retryOp is ElementAddOp || retryOp is LineupAddOp) &&
                  (record?.lastError == 'missing_expected_revision' ||
                      record?.lastError == 'revision_mismatch');
          // A teammate deleted what this change edits. Keeping mine brings
          // it back as the user has it: an add over the tombstone.
          final restoresDeleted =
              record?.lastError == OpRejectionReason.deleted.wireName;
          final StrategyOp rebasedOp;
          if (retriesAsSent) {
            rebasedOp = retryOp.withOpId(const Uuid().v4());
          } else if (restoresDeleted) {
            final restore = _restoreOp(retryOp, retryRevision!);
            if (restore == null) continue;
            rebasedOp = restore;
          } else {
            rebasedOp = _keptMine(
              _rebaseRejectedOp(
                retryOp,
                retryRevision!,
                preserveAdd: isTombstoneRestore,
              ),
              refusal: record?.lastError,
              serverHas: record?.latestServerPayload,
            );
          }
          _keepCanvasWritten(retryOp, rebasedOp);
          final pending = PendingOp(
            op: rebasedOp,
            clientId: successor?.clientId ?? rejected.clientId,
          );
          final isRetryOversized = cloudOperationExceedsPolicy(pending.op);
          await _putRecord(_recordFor(
            key: entry.key,
            pending: pending,
            status: isRetryOversized
                ? DurableOutboxStatus.attention
                : DurableOutboxStatus.queued,
            clearSuccessorPending: true,
            lastError: isRetryOversized ? cloudOperationTooLargeMessage : null,
          ));
          _uncertainOversizedParking.remove(
            DurableOutboxRecord.createStorageKey(
              accountId: state.accountId!,
              strategyPublicId: state.strategyPublicId!,
              entityKey: entry.key,
            ),
          );
          final intent = QueuedEntityIntent(
            entityKey: entry.key,
            pending: pending,
          );
          if (isRetryOversized) {
            attention[entry.key] = intent;
            queued.remove(entry.key);
          } else {
            queued[entry.key] = intent;
            attention.remove(entry.key);
          }
          successors.remove(entry.key);
          changed = true;
        }
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
        return;
      }
      if (!changed) {
        if (only != null) return;
        // Old-format lineup changes, held page deletes and copies cut short
        // are skipped on purpose, and keep their own reason.
        final onlyRetired = attention.entries.every(
          (entry) =>
              isRetiredCloudLineupOp(entry.value.pending.op) ||
              _isHeldPageDelete(_recordForActiveKey(entry.key)) ||
              isIncompletePageCopyReason(
                _recordForActiveKey(entry.key)?.lastError,
              ),
        );
        // Changes a teammate's delete refused that hold nothing to bring
        // the item back with.
        final cannotRestore = attention.keys.any(
          (key) =>
              _recordForActiveKey(key)?.lastError ==
              OpRejectionReason.deleted.wireName,
        );
        state = state.copyWith(
          lastError: onlyRetired
              ? _loadedAttentionMessage(
                  loadIssues: state.loadIssues,
                  paused: state.pausedByEntityKey,
                  attention: attention,
                )
              : cannotRestore
                  ? teammateDeletedCannotRestoreMessage
                  : 'Some retained cloud work cannot be retried '
                      'automatically because the server has no matching '
                      'revision.',
        );
        return;
      }
      if (_uncertainOversizedParking.isEmpty) {
        _uncertainOversizedParkingMessage = null;
      }
      _pruneCanvasOpIds();
      final attentionMessage = _loadedAttentionMessage(
        loadIssues: state.loadIssues,
        paused: state.pausedByEntityKey,
        attention: attention,
      );
      state = state.copyWith(
        queuedByEntityKey: queued,
        attentionByEntityKey: attention,
        successorByEntityKey: successors,
        hasDurabilityFailure: _hasDurabilityFailureForCurrentAccount,
        lastError: attentionMessage,
        clearError: attentionMessage == null,
      );
    });
  }

  /// Discards selected server-rejected intents after an explicit user choice.
  ///
  /// Each durable record contains both the rejected predecessor and any newer
  /// successor for that entity. Removing the record discards both, without
  /// changing unrelated queued, in-flight, paused, or rejected work.
  ///
  /// Given [onlyIf] (the refused op id and successor op id of each key, as
  /// the user last saw them), a key whose waiting work has changed since is
  /// left as it is: the user chose to discard that work, not a newer edit.
  Future<Set<EntitySyncKey>> discardRejected(
    Set<EntitySyncKey> entityKeys, {
    Map<EntitySyncKey, (String, String?)>? onlyIf,
  }) =>
      _dropAttention(entityKeys, adoptRemote: true, onlyIf: onlyIf);

  /// Whether the server refused [key]'s waiting work because a teammate
  /// deleted what it edits (rejection reason `deleted`).
  bool refusedAsDeleted(EntitySyncKey key) =>
      _recordForActiveKey(key)?.lastError == OpRejectionReason.deleted.wireName;

  /// Drops the refused work of entities the user has since deleted on the
  /// canvas, when the server refused it because a teammate deleted them
  /// ([refusedAsDeleted]). Both sides agree they are gone, so nothing is
  /// left to keep, and Keep mine must not bring them back. Work refused for
  /// any other reason stays: only that refusal says the server deleted the
  /// item, rather than never having it or holding it elsewhere. Unlike
  /// [discardRejected] the canvas is already the truth: there is nothing to
  /// adopt.
  Future<Set<EntitySyncKey>> settleAttention(Set<EntitySyncKey> entityKeys) =>
      _dropAttention(
        {
          for (final key in entityKeys)
            if (refusedAsDeleted(key)) key
        },
        adoptRemote: false,
      );

  Future<Set<EntitySyncKey>> _dropAttention(
    Set<EntitySyncKey> entityKeys, {
    required bool adoptRemote,
    Map<EntitySyncKey, (String, String?)>? onlyIf,
  }) {
    return _serializeWrite(() async {
      final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.attentionByEntityKey,
      );
      final successors = Map<EntitySyncKey, QueuedEntityIntent>.from(
        state.successorByEntityKey,
      );
      final discarded = <EntitySyncKey>{};
      Object? persistenceError;
      StackTrace? persistenceStackTrace;

      for (final key in entityKeys) {
        final rejected = attention[key];
        final accountId = state.accountId;
        final strategyPublicId = state.strategyPublicId;
        if (rejected == null || accountId == null || strategyPublicId == null) {
          continue;
        }
        if (onlyIf != null &&
            onlyIf[key] !=
                (
                  rejected.pending.op.opId,
                  successors[key]?.pending.op.opId,
                )) {
          continue;
        }
        final storageKey = DurableOutboxRecord.createStorageKey(
          accountId: accountId,
          strategyPublicId: strategyPublicId,
          entityKey: key,
        );
        final hasUncertainParking =
            _uncertainOversizedParking.contains(storageKey);
        final hasUncertainDurableRecord =
            _uncertainDurableRecords.contains(storageKey);
        final record = _recordForActiveKey(key);
        final hasMatchingAttentionRecord = record != null &&
            (record.status == DurableOutboxStatus.attention ||
                cloudOperationExceedsPolicy(record.pending.op)) &&
            record.pending.op.opId == rejected.pending.op.opId;
        if (!hasUncertainParking &&
            !hasUncertainDurableRecord &&
            !hasMatchingAttentionRecord) {
          continue;
        }
        try {
          await _removeRecordByStorageKey(storageKey);
          _uncertainOversizedParking.remove(storageKey);
          attention.remove(key);
          successors.remove(key);
          if (adoptRemote) _awaitingRemoteAdoption.add(key);
          discarded.add(key);
        } catch (error, stackTrace) {
          persistenceError = error;
          persistenceStackTrace = stackTrace;
          break;
        }
      }

      if (persistenceError != null) {
        log(
          'Durable outbox persistence failed: $persistenceError',
          name: 'strategy_outbox',
          error: persistenceError,
          stackTrace: persistenceStackTrace,
        );
      }
      if (_uncertainOversizedParking.isEmpty) {
        _uncertainOversizedParkingMessage = null;
      }
      _pruneCanvasOpIds();
      final attentionMessage = _loadedAttentionMessage(
        loadIssues: state.loadIssues,
        paused: state.pausedByEntityKey,
        attention: attention,
      );
      final errorMessage = persistenceError == null
          ? attentionMessage
          : 'Cloud work could not be removed from the durable outbox: '
              '$persistenceError';
      state = state.copyWith(
        attentionByEntityKey: attention,
        successorByEntityKey: successors,
        hasDurabilityFailure: _hasDurabilityFailureForCurrentAccount,
        lastError: errorMessage,
        clearError: errorMessage == null,
      );
      return Set<EntitySyncKey>.unmodifiable(discarded);
    });
  }

  void completeRemoteAdoption(Set<EntitySyncKey> entityKeys) {
    _awaitingRemoteAdoption.removeAll(entityKeys);
  }

  static bool _isHeldPageDelete(DurableOutboxRecord? record) =>
      record != null &&
      record.status == DurableOutboxStatus.attention &&
      record.pending.op is PageDeleteOp &&
      heldPageDelete(record.lastError ?? '') != null;

  /// The active strategy's page deletes held because their page changed
  /// since the user saw it, or could not be checked (see
  /// [_holdChangedPageDelete]): for each, the page's name as the user saw
  /// it, whether it could be checked, and the held op's id.
  Map<EntitySyncKey, ({String page, bool checked, String opId})>
      heldPageDeletes() => {
            for (final key in state.attentionByEntityKey.keys)
              if (_recordForActiveKey(key) case final record?
                  when _isHeldPageDelete(record))
                if (heldPageDelete(record.lastError!) case final held?)
                  key: (
                    page: held.page,
                    checked: held.checked && record.seenPage?.content != null,
                    opId: record.pending.op.opId,
                  ),
          };

  /// Delete anyway: sends the held page deletes in [opIds] (each key with
  /// the op id the user saw), unread. One that changed since is left.
  Future<void> deleteHeldPagesAnyway(Map<EntitySyncKey, String> opIds) =>
      _serializeWrite(() async {
        try {
          for (final entry in opIds.entries) {
            final record = _recordForActiveKey(entry.key);
            if (!_isHeldPageDelete(record) ||
                record!.pending.op.opId != entry.value) {
              continue;
            }
            await _putRecord(record.copyWith(
              // A new op id: the server answers a known one as it did.
              pending: PendingOp(
                op: record.pending.op.withOpId(const Uuid().v4()),
                clientId: record.pending.clientId,
              ),
              status: DurableOutboxStatus.queued,
              updatedAt: DateTime.now(),
              clearError: true,
              clearSeenPage: true,
            ));
          }
        } catch (error, stackTrace) {
          _recordPersistenceFailure(error, stackTrace);
          return;
        }
        _pruneCanvasOpIds();
        _refreshActiveQueueView(clearError: true);
      });

  /// Drops [accountId]'s changes to [strategyPublicId] that are waiting,
  /// after the server refused that account the strategy and the user chose
  /// to discard them. A change being sent right now is left to its answer:
  /// it may have landed. Returns whether every one was removed.
  Future<bool> discardUnsendableWork(
    String strategyPublicId, {
    required String accountId,
  }) async {
    var removedAll = false;
    await _serializeWrite(() async {
      final storageKeys = _recordsByStorageKey.values
          .where((record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId &&
              record.status != DurableOutboxStatus.inFlight)
          .map((record) => record.storageKey)
          .toList(growable: false);
      try {
        for (final storageKey in storageKeys) {
          await _removeRecordByStorageKey(storageKey);
        }
        removedAll = true;
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
      } finally {
        _pruneCanvasOpIds();
      }
      // The refusal described work that is gone now; keeping its error
      // would hold the editor's exit for nothing.
      _refreshActiveQueueView(clearError: removedAll);
    });
    return removedAll;
  }

  /// Drops every outbox record of [strategyPublicId] for the current
  /// account: a strategy the server no longer has, discarded by the user,
  /// or one they deleted on this device.
  Future<void> discardDeletedStrategy(String strategyPublicId) {
    return _serializeWrite(() async {
      final accountId = state.accountId;
      if (accountId == null) return;
      final storageKeys = _recordsByStorageKey.values
          .where((record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId)
          .map((record) => record.storageKey)
          .toList(growable: false);
      try {
        for (final storageKey in storageKeys) {
          await _removeRecordByStorageKey(storageKey);
        }
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
        return;
      } finally {
        _pruneCanvasOpIds();
      }
      _refreshActiveQueueView();
    });
  }

  /// Drops every outbox record of [pageId] in the active strategy, with any
  /// successor it holds, including work whose first save could not be
  /// verified: work for a page the server no longer has, which the user has
  /// been told cannot be saved. An op in flight stays until the server
  /// answers it; one marked in flight by a send that never finished (the app
  /// closed mid-request) is only waiting to be replayed, and goes. Returns
  /// whether nothing is left for the page.
  Future<bool> discardDeletedPage(String pageId) async {
    await _serializeWrite(() async {
      final accountId = state.accountId;
      final strategyPublicId = state.strategyPublicId;
      if (accountId == null || strategyPublicId == null) return;
      final storageKeys = {
        for (final record in [
          ..._recordsByStorageKey.values,
          ..._uncertainDurableIntents.values,
        ])
          if (record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId &&
              (record.entityKey.pageId == pageId ||
                  (_isPageChange(record) &&
                      record.pending.op.pagePublicId == pageId)))
            record.storageKey,
      };
      Object? persistenceError;
      for (final storageKey in storageKeys) {
        try {
          await _removeRecordByStorageKey(storageKey);
          _uncertainOversizedParking.remove(storageKey);
        } catch (error, stackTrace) {
          persistenceError = error;
          log(
            'Durable outbox persistence failed: $error',
            name: 'strategy_outbox',
            error: error,
            stackTrace: stackTrace,
          );
          break;
        }
      }
      if (_uncertainOversizedParking.isEmpty) {
        _uncertainOversizedParkingMessage = null;
      }
      _pruneCanvasOpIds();
      // The error shown was about the dropped work or about what remains;
      // what remains says it again.
      _refreshActiveQueueView(
        useProvidedError: true,
        lastError: persistenceError == null
            ? null
            : 'Cloud work could not be removed from the durable outbox: '
                '$persistenceError',
      );
    });
    final left = state;
    return ![
      left.queuedByEntityKey,
      left.inFlightByEntityKey,
      left.successorByEntityKey,
      left.pausedByEntityKey,
      left.attentionByEntityKey,
    ].any((intents) => intents.keys.any((key) => key.pageId == pageId));
  }

  DurableOutboxRecord _recordFor({
    required EntitySyncKey key,
    required PendingOp pending,
    required DurableOutboxStatus status,
    PendingOp? successorPending,
    bool clearSuccessorPending = false,
    String? lastError,
  }) {
    final current = _recordForActiveKey(key);
    final now = DateTime.now();
    return DurableOutboxRecord(
      accountId: state.accountId!,
      strategyPublicId: state.strategyPublicId!,
      entityKey: key,
      pending: pending,
      status: status,
      createdAt: current?.createdAt ?? now,
      updatedAt: now,
      successorPending: clearSuccessorPending
          ? null
          : (successorPending ?? current?.successorPending),
      lastError: lastError,
      pageChangeSequence: current?.pageChangeSequence,
      waitsForPageAdd: current?.waitsForPageAdd ?? false,
      pageCopyKeys: current?.pageCopyKeys,
      // Only the user's Delete anyway sends a delete unread.
      seenPage: current?.seenPage,
    );
  }

  DurableOutboxRecord? _recordForActiveKey(EntitySyncKey key) {
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    if (accountId == null || strategyPublicId == null) return null;
    return _recordsByStorageKey[DurableOutboxRecord.createStorageKey(
      accountId: accountId,
      strategyPublicId: strategyPublicId,
      entityKey: key,
    )];
  }

  Future<void> _putRecord(DurableOutboxRecord record) async {
    if (!record.waitsForPageAdd && _waitsForPageAdd(record)) {
      record = record.copyWith(waitsForPageAdd: true);
    }
    try {
      await _store.put(record);
      _recordsByStorageKey[record.storageKey] = record;
      _uncertainDurableRecords.remove(record.storageKey);
      _uncertainDurableIntents.remove(record.storageKey);
    } catch (_) {
      _uncertainDurableRecords.add(record.storageKey);
      _uncertainDurableIntents[record.storageKey] = record;
      if (cloudOperationExceedsPolicy(record.pending.op)) {
        _uncertainOversizedParking.add(record.storageKey);
        _uncertainOversizedParkingMessage =
            'Cloud work could not be verified in the durable outbox. '
            'Nothing was sent.';
      }
      _publishAccountSummary();
      rethrow;
    }
    _publishAccountSummary();
  }

  /// [records] with every page copy that did not finish saving held back
  /// (see DurableOutboxRecord.pageCopyKeys): a write cut short can leave the
  /// add and only some of its items on disk, each readable. Such an add, and
  /// the items of it that are there, wait in attention with
  /// [incompletePageCopyMessage] instead of being sent as a smaller copy.
  /// [records] itself when nothing is held.
  Map<String, DurableOutboxRecord> _holdIncompletePageCopies(
    Map<String, DurableOutboxRecord> records,
  ) {
    final keysByStrategy = <(String, String), Set<String>>{};
    Set<String> keysOf(DurableOutboxRecord record) =>
        keysByStrategy.putIfAbsent(
          (record.accountId, record.strategyPublicId),
          () => {
            for (final other in records.values)
              if (other.accountId == record.accountId &&
                  other.strategyPublicId == record.strategyPublicId)
                '${other.entityKey}',
          },
        );
    Map<String, DurableOutboxRecord>? held;
    for (final add in records.values) {
      final copyKeys = add.pageCopyKeys;
      if (copyKeys == null ||
          add.status == DurableOutboxStatus.attention ||
          add.pending.op is! PageAddOp) {
        continue;
      }
      final present = keysOf(add);
      if (copyKeys.every(present.contains)) continue;
      final message = incompletePageCopyMessage(
        (add.pending.op as PageAddOp).payload['name'] as String? ?? 'a page',
      );
      held ??= Map.of(records);
      for (final record in [
        add,
        for (final other in records.values)
          if (other.accountId == add.accountId &&
              other.strategyPublicId == add.strategyPublicId &&
              copyKeys.contains('${other.entityKey}'))
            other,
      ]) {
        held[record.storageKey] = record.copyWith(
          status: DurableOutboxStatus.attention,
          lastError: message,
        );
      }
    }
    return held ?? records;
  }

  /// Whether [record] is work for a page whose add, made on this device,
  /// is still in its strategy's page changes (see
  /// DurableOutboxRecord.waitsForPageAdd).
  bool _waitsForPageAdd(DurableOutboxRecord record) {
    final pageId = record.entityKey.pageId;
    if (pageId == null || _isPageChange(record)) return false;
    return _recordsByStorageKey.values.any((other) =>
        _isPageChange(other) &&
        other.accountId == record.accountId &&
        other.strategyPublicId == record.strategyPublicId &&
        other.pending.op is PageAddOp &&
        other.pending.op.pagePublicId == pageId);
  }

  Future<void> _removeRecordByStorageKey(String storageKey) async {
    // A copy's item removed here on purpose (cancelled before it was sent,
    // say) leaves its add's list first: missing from it, it would read as
    // a copy cut short. Done before the removal, a crash between the two
    // leaves an item the add no longer names, which is still sent.
    final removed = _recordsByStorageKey[storageKey];
    if (removed != null) {
      final key = '${removed.entityKey}';
      for (final add in _recordsByStorageKey.values.toList()) {
        final copyKeys = add.pageCopyKeys;
        if (copyKeys == null ||
            add.accountId != removed.accountId ||
            add.strategyPublicId != removed.strategyPublicId ||
            !copyKeys.contains(key)) {
          continue;
        }
        await _putRecord(add.copyWith(
          pageCopyKeys: [
            for (final other in copyKeys)
              if (other != key) other,
          ],
        ));
      }
    }
    try {
      await _store.remove(storageKey);
      _recordsByStorageKey.remove(storageKey);
      _uncertainDurableRecords.remove(storageKey);
      _uncertainDurableIntents.remove(storageKey);
      if (removed != null &&
          state.loadIssues.any((issue) => issue.storageKey == storageKey)) {
        state = state.copyWith(loadIssues: [
          for (final issue in state.loadIssues)
            if (issue.storageKey != storageKey) issue,
        ]);
      }
    } catch (_) {
      _uncertainDurableRecords.add(storageKey);
      _publishAccountSummary();
      rethrow;
    }
    _publishAccountSummary();
  }

  Future<void> _removeRecordIfCurrent(
    EntitySyncKey key,
    String opId,
  ) async {
    final record = _recordForActiveKey(key);
    if (record == null || record.pending.op.opId != opId) return;
    await _removeRecordByStorageKey(record.storageKey);
  }

  void _refreshActiveQueueView({
    bool? isFlushing,
    String? lastError,
    bool useProvidedError = false,
    DateTime? lastFlushAt,
    List<OpAck>? lastAcks,
    List<AckedEntityIntent>? lastAckBatch,
    bool clearError = false,
  }) {
    if (_isDisposed) return;
    final accountId = state.accountId;
    final strategyPublicId = state.strategyPublicId;
    final queued = <EntitySyncKey, QueuedEntityIntent>{};
    final inFlight = <EntitySyncKey, InFlightEntityIntent>{};
    final successors = <EntitySyncKey, QueuedEntityIntent>{};
    final paused = <EntitySyncKey, QueuedEntityIntent>{};
    final attention = <EntitySyncKey, QueuedEntityIntent>{};
    if (accountId != null && strategyPublicId != null) {
      for (final record in _recordsByStorageKey.values) {
        if (record.accountId != accountId ||
            record.strategyPublicId != strategyPublicId) {
          continue;
        }
        final intent = QueuedEntityIntent(
          entityKey: record.entityKey,
          pending: record.pending,
        );
        final successor = record.successorPending;
        if (successor != null) {
          successors[record.entityKey] = QueuedEntityIntent(
            entityKey: record.entityKey,
            pending: successor,
          );
        }
        switch (record.status) {
          case DurableOutboxStatus.queued:
            if (cloudOperationExceedsPolicy(record.pending.op)) {
              attention[record.entityKey] = intent;
            } else {
              queued[record.entityKey] = intent;
            }
          case DurableOutboxStatus.inFlight:
            if (cloudOperationExceedsPolicy(record.pending.op)) {
              attention[record.entityKey] = intent;
            } else {
              queued[record.entityKey] = intent;
            }
          case DurableOutboxStatus.paused:
            if (cloudOperationExceedsPolicy(record.pending.op)) {
              attention[record.entityKey] = intent;
            } else {
              paused[record.entityKey] = intent;
            }
          case DurableOutboxStatus.attention:
            attention[record.entityKey] = intent;
        }
      }
      for (final record in _uncertainDurableIntents.values.where((record) =>
          record.accountId == accountId &&
          record.strategyPublicId == strategyPublicId)) {
        attention[record.entityKey] = QueuedEntityIntent(
          entityKey: record.entityKey,
          pending: record.pending,
        );
        queued.remove(record.entityKey);
        inFlight.remove(record.entityKey);
        paused.remove(record.entityKey);
        final successor = record.successorPending;
        if (successor != null) {
          successors[record.entityKey] = QueuedEntityIntent(
            entityKey: record.entityKey,
            pending: successor,
          );
        }
      }
    }
    final attentionMessage = _loadedAttentionMessage(
      loadIssues: state.loadIssues,
      paused: paused,
      attention: attention,
    );
    final effectiveError = attentionMessage ??
        (useProvidedError ? lastError : (clearError ? null : state.lastError));
    state = state.copyWith(
      queuedByEntityKey: queued,
      inFlightByEntityKey: inFlight,
      successorByEntityKey: successors,
      pausedByEntityKey: paused,
      attentionByEntityKey: attention,
      accountOutbox: _accountSummary(accountId),
      hasDurabilityFailure: _hasDurabilityFailureForAccount(accountId),
      isFlushing: isFlushing,
      lastError: effectiveError,
      clearError: effectiveError == null,
      lastFlushAt: lastFlushAt,
      lastAcks: lastAcks,
      lastAckBatch: lastAckBatch,
    );
  }

  AccountStrategyOutboxSummary _accountSummary(String? accountId) {
    if (accountId == null) return const AccountStrategyOutboxSummary();
    final recordsByStorageKey = <String, DurableOutboxRecord>{};
    for (final record in _recordsByStorageKey.values) {
      if (record.accountId != accountId) continue;
      recordsByStorageKey[record.storageKey] = record;
    }
    for (final record in _uncertainDurableIntents.values) {
      if (record.accountId != accountId) continue;
      recordsByStorageKey[record.storageKey] = record;
    }

    final storageKeysByStrategy = <String, Set<String>>{};
    for (final entry in recordsByStorageKey.entries) {
      (storageKeysByStrategy[entry.value.strategyPublicId] ??= <String>{})
          .add(entry.key);
    }
    for (final storageKey in <String>{
      ..._uncertainDurableRecords,
      ..._uncertainOversizedParking,
    }) {
      final strategyPublicId = _strategyIdForStorageKey(
        storageKey,
        accountId: accountId,
      );
      if (strategyPublicId != null) {
        (storageKeysByStrategy[strategyPublicId] ??= <String>{})
            .add(storageKey);
      }
    }

    final summaries = <String, StrategyOutboxSummary>{};
    final deletedStrategies = <String, int>{};
    for (final entry in storageKeysByStrategy.entries) {
      final isDeleted = entry.value.any(
        (storageKey) =>
            recordsByStorageKey[storageKey]?.lastError ==
            cloudStrategyDeletedMessage,
      );
      if (isDeleted) {
        deletedStrategies[entry.key] = entry.value.length;
        continue;
      }
      var queuedCount = 0;
      var inFlightCount = 0;
      var pausedCount = 0;
      var attentionCount = 0;
      var successorCount = 0;
      String? reason;
      for (final storageKey in entry.value) {
        final record = recordsByStorageKey[storageKey];
        final uncertain = _uncertainDurableRecords.contains(storageKey) ||
            _uncertainOversizedParking.contains(storageKey);
        if (record == null) {
          attentionCount += 1;
          reason ??= 'Cloud work could not be verified in the durable outbox.';
          continue;
        }
        final oversized = cloudOperationExceedsPolicy(record.pending.op);
        if (uncertain || oversized) {
          attentionCount += 1;
          reason ??= uncertain
              ? 'Cloud work could not be verified in the durable outbox.'
              : cloudOperationTooLargeMessage;
        } else {
          switch (record.status) {
            case DurableOutboxStatus.queued:
              queuedCount += 1;
            case DurableOutboxStatus.inFlight:
              inFlightCount += 1;
            case DurableOutboxStatus.paused:
              pausedCount += 1;
            case DurableOutboxStatus.attention:
              attentionCount += 1;
          }
          reason ??= record.lastError;
        }
        if (record.successorPending != null) successorCount += 1;
      }
      summaries[entry.key] = StrategyOutboxSummary(
        strategyPublicId: entry.key,
        queuedCount: queuedCount,
        inFlightCount: inFlightCount,
        pausedCount: pausedCount,
        attentionCount: attentionCount,
        successorCount: successorCount,
        reason: reason,
      );
    }
    return AccountStrategyOutboxSummary(
      accountId: accountId,
      strategies: summaries,
      deletedStrategies: deletedStrategies,
    );
  }

  String? _strategyIdForStorageKey(
    String storageKey, {
    required String accountId,
  }) {
    final parts = storageKey.split('|');
    if (parts.length < 3 || Uri.decodeComponent(parts.first) != accountId) {
      return null;
    }
    return Uri.decodeComponent(parts[1]);
  }

  /// Publishes the outbox as its records now stand: the account's summary
  /// together with the open strategy's waiting work. Never one without the
  /// other: a state that counted a newly stored change in the summary while
  /// its waiting work still left it out read as nothing left to send, and
  /// the canvas was redrawn from the server over the edit just stored.
  ///
  /// While a page's work is being stored record by record ([_storingMany]),
  /// it waits until all of it is, so a page of many items publishes once.
  void _publishAccountSummary() {
    if (_storingMany) {
      _publishWaits = true;
      return;
    }
    _refreshActiveQueueView();
  }

  bool _storingMany = false;
  bool _publishWaits = false;

  void _storedMany() {
    _storingMany = false;
    if (!_publishWaits) return;
    _publishWaits = false;
    _refreshActiveQueueView();
  }

  Future<void> get writesIdle async {
    while (true) {
      final tail = _writeTail;
      await tail;
      if (identical(tail, _writeTail)) return;
    }
  }

  Future<T> _serializeWrite<T>(Future<T> Function() action) {
    final next = _writeTail.then((_) => action());
    _writeTail = next.then<void>((_) {}).catchError(
      (Object error, StackTrace stackTrace) {
        log('Outbox write failed: $error',
            name: 'strategy_outbox', error: error, stackTrace: stackTrace);
      },
    );
    return next;
  }

  bool _hasUncertainParkingFor({
    required String? accountId,
    required String? strategyPublicId,
  }) {
    if (accountId == null || strategyPublicId == null) return false;
    final prefix = '${Uri.encodeComponent(accountId)}|'
        '${Uri.encodeComponent(strategyPublicId)}|';
    return _uncertainOversizedParking.any((key) => key.startsWith(prefix));
  }

  bool get _hasUncertainParkingForActiveStrategy => _hasUncertainParkingFor(
        accountId: state.accountId,
        strategyPublicId: state.strategyPublicId,
      );

  bool _hasUncertainDurableRecordFor({
    required String? accountId,
    required String? strategyPublicId,
  }) {
    if (accountId == null || strategyPublicId == null) return false;
    final prefix = '${Uri.encodeComponent(accountId)}|'
        '${Uri.encodeComponent(strategyPublicId)}|';
    return _uncertainDurableRecords.any((key) => key.startsWith(prefix));
  }

  bool get _hasUncertainDurableRecordForActiveStrategy =>
      _hasUncertainDurableRecordFor(
        accountId: state.accountId,
        strategyPublicId: state.strategyPublicId,
      );

  bool _hasDurabilityFailureForAccount(String? accountId) {
    if (accountId == null) return false;
    final prefix = '${Uri.encodeComponent(accountId)}|';
    return _uncertainOversizedParking.any((key) => key.startsWith(prefix)) ||
        _uncertainDurableRecords.any((key) => key.startsWith(prefix));
  }

  bool get _hasDurabilityFailureForCurrentAccount =>
      _hasDurabilityFailureForAccount(state.accountId);

  /// How many times writing the outbox has failed, so a caller can tell
  /// whether its own save failed rather than an earlier one.
  int get persistenceFailureCount => _persistenceFailureCount;
  int _persistenceFailureCount = 0;

  void _recordPersistenceFailure(Object error, StackTrace stackTrace) {
    _persistenceFailureCount++;
    log('Durable outbox persistence failed: $error',
        name: 'strategy_outbox', error: error, stackTrace: stackTrace);
    if (_isDisposed) return;
    final queued = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.queuedByEntityKey,
    );
    final inFlight = Map<EntitySyncKey, InFlightEntityIntent>.from(
      state.inFlightByEntityKey,
    );
    final paused = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.pausedByEntityKey,
    );
    final attention = Map<EntitySyncKey, QueuedEntityIntent>.from(
      state.attentionByEntityKey,
    );
    for (final record in _uncertainDurableIntents.values.where((record) =>
        record.accountId == state.accountId &&
        record.strategyPublicId == state.strategyPublicId)) {
      attention[record.entityKey] = QueuedEntityIntent(
        entityKey: record.entityKey,
        pending: record.pending,
      );
      queued.remove(record.entityKey);
      inFlight.remove(record.entityKey);
      paused.remove(record.entityKey);
    }
    state = state.copyWith(
      queuedByEntityKey: queued,
      inFlightByEntityKey: inFlight,
      pausedByEntityKey: paused,
      attentionByEntityKey: attention,
      isFlushing: false,
      lastError: 'Cloud work could not be saved to the durable outbox: $error',
      hasDurabilityFailure: true,
    );
  }

  /// [op] for [key], made from a version older than the one this device's
  /// last change to the item landed at: the canvas made it before it heard
  /// that change landed (while the queue stored its answer, say). It goes
  /// as it would have had it been made a moment sooner, waiting behind that
  /// change: as its successor, promoted onto the revision it landed at
  /// ([_landedBehind]). An add behind this device's add is an edit of the
  /// added item, and a merge names the fields the landed change wrote, from
  /// what it wrote. A change the canvas never drew (recovered after a
  /// restart, or landed as the canvas was drawn fresh) is not what the user
  /// saw, so [op] keeps the version it was made from and is checked against
  /// it. Any other [op] as it is.
  StrategyOp _behindOwnLanded(EntitySyncKey key, StrategyOp op) {
    final storageKey = DurableOutboxRecord.createStorageKey(
      accountId: state.accountId!,
      strategyPublicId: state.strategyPublicId!,
      entityKey: key,
    );
    final landed = _ownLanded[storageKey];
    if (landed == null) return op;
    if (landed.session != _canvasSession ||
        (op.expectedRevision ?? 0) >= landed.revision) {
      // Drawn by another canvas, or this one has heard it landed.
      _ownLanded.remove(storageKey);
      return op;
    }
    return _landedBehind(
      _asSuccessorOf(op, landed.op, drawn: true),
      predecessor: landed.op,
      revision: landed.revision,
    );
  }

  /// Whether [record]'s op was sent and no answer came, so it may have
  /// landed: a send that failed counts an attempt and notes when it was
  /// made (which the user's Retry keeps, though it starts the count again),
  /// and one cut short (the app closed mid-send) leaves the record in
  /// flight.
  static bool _mayHaveLanded(DurableOutboxRecord record) =>
      record.status == DurableOutboxStatus.inFlight ||
      record.pending.attempts > 0 ||
      record.pending.lastAttemptAt != null;

  /// [successor], waiting behind [predecessor], once [predecessor] landed at
  /// [revision]: rebased onto it (an add behind an add becomes an edit),
  /// as [_onLandedPredecessor] allows.
  StrategyOp _landedBehind(
    StrategyOp successor, {
    required StrategyOp predecessor,
    required int revision,
  }) =>
      _onLandedPredecessor(
        _rebaseRejectedOp(
          successor,
          revision,
          preserveAdd:
              predecessor is! ElementAddOp && predecessor is! LineupAddOp,
        ),
        original: successor,
        predecessor: predecessor,
      );

  bool _sameIntent(StrategyOp left, StrategyOp right) {
    return left.kind == right.kind &&
        left.entityType == right.entityType &&
        left.entityPublicId == right.entityPublicId &&
        left.pagePublicId == right.pagePublicId &&
        cloudJsonEquivalent(left.payload, right.payload) &&
        left.sortIndex == right.sortIndex &&
        left.expectedRevision == right.expectedRevision;
  }

  StrategyOp? _mergeQueuedIntent(StrategyOp existing, StrategyOp desired) {
    if ((existing is PageAddOp && desired is PageDeleteOp) ||
        (existing is ElementAddOp && desired is ElementDeleteOp) ||
        (existing is LineupAddOp && desired is LineupDeleteOp)) {
      return null;
    }
    final replacementOpId = const Uuid().v4();
    if (existing case PageAddOp()) {
      if (desired case PagePatchOp()) {
        return PageAddOp(
          opId: replacementOpId,
          pagePublicId: existing.pagePublicId,
          payload: {...existing.payload, ...desired.payload},
          sortIndex: existing.sortIndex,
          expectedStrategyRevision: existing.expectedStrategyRevision,
          copyContentFromPagePublicId: existing.copyContentFromPagePublicId,
        );
      }
    }
    if (existing case ElementAddOp()) {
      if (desired case ElementPatchOp()) {
        return ElementAddOp(
          opId: replacementOpId,
          elementPublicId: existing.elementPublicId,
          pagePublicId: desired.pagePublicId ?? existing.pagePublicId,
          payload: desired.payload ?? existing.payload,
          sortIndex: desired.sortIndex ?? existing.sortIndex,
          expectedElementRevision: existing.expectedElementRevision,
        );
      }
    }
    if (existing case LineupAddOp()) {
      if (desired case LineupPatchOp()) {
        return LineupAddOp(
          opId: replacementOpId,
          lineupPublicId: existing.lineupPublicId,
          pagePublicId: desired.pagePublicId ?? existing.pagePublicId,
          payload: desired.payload ?? existing.payload,
          sortIndex: desired.sortIndex ?? existing.sortIndex,
          expectedLineupRevision: existing.expectedLineupRevision,
        );
      }
    }
    if (existing case StrategyPatchOp()) {
      if (desired case StrategyPatchOp()) {
        // The waiting change was made against its revision, and a strategy
        // patch has no field merge: carried into a newer edit, it keeps
        // that revision, so a teammate's header that landed since is
        // refused and the user asked, never written over in silence.
        return StrategyPatchOp(
          opId: replacementOpId,
          payload: {...existing.payload, ...desired.payload},
          expectedStrategyRevision: existing.expectedStrategyRevision,
        );
      }
    }
    if (existing case PagePatchOp()) {
      if (desired case PagePatchOp()) {
        return PagePatchOp(
          opId: replacementOpId,
          pagePublicId: desired.pagePublicId,
          payload: {...existing.payload, ...desired.payload},
          expectedPageRevision: desired.expectedPageRevision,
        );
      }
    }
    if (existing case ElementPatchOp()) {
      if (desired case ElementPatchOp()) {
        // Live sync names every field changed since the version both were
        // drawn from, so the newer merge covers the older one's too.
        return ElementPatchOp(
          opId: replacementOpId,
          elementPublicId: desired.elementPublicId,
          pagePublicId: desired.pagePublicId ?? existing.pagePublicId,
          payload: desired.payload ?? existing.payload,
          sortIndex: desired.sortIndex ?? existing.sortIndex,
          expectedElementRevision: desired.expectedElementRevision,
          merge: desired.merge,
        );
      }
    }
    if (existing case LineupPatchOp()) {
      if (desired case LineupPatchOp()) {
        return LineupPatchOp(
          opId: replacementOpId,
          lineupPublicId: desired.lineupPublicId,
          pagePublicId: desired.pagePublicId ?? existing.pagePublicId,
          payload: desired.payload ?? existing.payload,
          sortIndex: desired.sortIndex ?? existing.sortIndex,
          expectedLineupRevision: desired.expectedLineupRevision,
          merge: desired.merge,
        );
      }
    }
    return desired.withOpId(replacementOpId);
  }

  /// [resent] carries [original]'s work under a new op ID: the canvas's
  /// work stays the canvas's.
  void _keepCanvasWritten(
    StrategyOp original,
    StrategyOp resent, {
    bool keepLive = false,
  }) {
    if (_canvasOpIds.contains(original.opId)) _canvasOpIds.add(resent.opId);
    // Only a successor promoted behind its predecessor is the same live
    // work; a retry, made or chosen later, is sent checked.
    if (keepLive && _liveOpIds.contains(original.opId)) {
      _liveOpIds.add(resent.opId);
    }
  }

  /// Forgets the IDs of canvas work that landed or was dropped. Runs only
  /// inside a serialized write, so no op another write marked is still
  /// waiting for its record to be stored.
  void _pruneCanvasOpIds() {
    final pendingOpIds = {
      for (final record in [
        ..._recordsByStorageKey.values,
        ..._uncertainDurableIntents.values,
      ]) ...[
        record.pending.op.opId,
        if (record.successorPending case final successor?) successor.op.opId,
      ],
    };
    _canvasOpIds.retainAll(pendingOpIds);
    _liveOpIds.retainAll(pendingOpIds);
  }

  /// [op], refused for [refusal], as Keep mine sends it. After a field
  /// collision the user's fields win over what the server held when it
  /// refused ([serverHas]): the merge's base becomes that, so a teammate's
  /// change made after it still asks. (Its place is no longer named: a
  /// refusal does not say where the server has the row.) After a merge that
  /// left a group that can't stand, the user's whole group replaces the
  /// server's, revision-checked as any whole write is.
  static StrategyOp _keptMine(
    StrategyOp op, {
    required String? refusal,
    required CloudPayload? serverHas,
  }) {
    final merge = op.merge;
    if (merge == null) return op;
    if (refusal == OpRejectionReason.fieldConflict.wireName) {
      if (serverHas == null || merge.base == null) {
        return op.withMerge(merge.withoutBase());
      }
      final lineup = op is LineupPatchOp;
      final fields = [
        for (final field in merge.fields)
          if (field != placeMergeField) field,
      ];
      return op.withMerge(FieldMerge(
        fields: fields,
        base: mergeBaseValues(serverHas, fields, lineup: lineup),
      ));
    }
    // Merged onto the server's version it can't stand (or can't be read,
    // undrawableWorkMessage): the user's version replaces the server's
    // whole.
    if (refusal == OpRejectionReason.mergeInvalid.wireName ||
        refusal == undrawableWorkMessage) {
      return op.withMerge(null);
    }
    return op;
  }

  /// [successor] (rebased onto the revision [predecessor] landed at) once
  /// [predecessor] landed. After a merge, that revision may also hold a
  /// teammate's fields this client never drew, so a whole write or a delete
  /// keeps claiming the revision it was [original]ly made from. A merge
  /// already names its change from the predecessor (see [_asSuccessorOf]).
  static StrategyOp _onLandedPredecessor(
    StrategyOp successor, {
    required StrategyOp original,
    required StrategyOp predecessor,
  }) =>
      successor.merge == null && predecessor.merge != null
          ? original
          : successor;

  /// [op], made to wait behind [predecessor], which is sent first. When the
  /// predecessor is this canvas's own work ([drawn]) and merges by field,
  /// [op]'s merge also names every field the predecessor does, with the
  /// user's current values: a field the user set back meanwhile is written
  /// again, and should the predecessor be refused and the user keep theirs,
  /// this one change still carries all of it. Its base, for those fields, is
  /// what the predecessor writes, which the server holds once it lands.
  /// Behind a whole write, [op] is whole too. Work the canvas never drew (recovered after a restart) is left out:
  /// the user's edits were made against what the canvas showed. Worked out
  /// as the successor is made, while [drawn] is known, and saved with it.
  static StrategyOp _asSuccessorOf(
    StrategyOp op,
    StrategyOp predecessor, {
    required bool drawn,
  }) {
    final merge = op.merge;
    final written = predecessor.merge;
    final writtenPayload = predecessor.payload;
    if (merge == null || writtenPayload == null || !drawn) return op;
    // Behind a whole write of the canvas's own, the server holds exactly
    // what the canvas drew once it lands: this one is whole too, so a field
    // the user set back meanwhile is written again.
    if (written == null) return op.withMerge(null);
    final lineup = op is LineupPatchOp;
    final fields = {...written.fields, ...merge.fields}.toList()..sort();
    final base = merge.base;
    if (base == null) return op.withMerge(FieldMerge(fields: fields));
    final writtenFields = written.fields.toSet();
    final writtenValue = mergeFieldReader(writtenPayload, lineup: lineup);
    final rebased = <String, Object?>{};
    for (final field in fields) {
      if (!writtenFields.contains(field)) {
        if (base.containsKey(field)) rebased[field] = base[field];
      } else if (field == placeMergeField) {
        if (predecessor.sortIndex case final at?) rebased[field] = at;
      } else {
        final value = writtenValue(field);
        if (value.present) rebased[field] = value.value;
      }
    }
    return op.withMerge(FieldMerge(fields: fields, base: rebased));
  }

  /// [op] as an add bringing its element or lineup back over the tombstone
  /// at [revision], with the payload and place the user has. Null for a
  /// change that does not hold them (a reorder, a delete); live sync's
  /// patches always do.
  static StrategyOp? _restoreOp(StrategyOp op, int revision) {
    final opId = const Uuid().v4();
    return switch (op) {
      ElementAddOp(
        :final elementPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
      ) ||
      ElementPatchOp(
        :final elementPublicId,
        pagePublicId: final pagePublicId?,
        payload: final payload?,
        sortIndex: final sortIndex?,
      ) =>
        ElementAddOp(
          opId: opId,
          elementPublicId: elementPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedElementRevision: revision,
        ),
      LineupAddOp(
        :final lineupPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
      ) ||
      LineupPatchOp(
        :final lineupPublicId,
        pagePublicId: final pagePublicId?,
        payload: final payload?,
        sortIndex: final sortIndex?,
      ) =>
        LineupAddOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedLineupRevision: revision,
        ),
      _ => null,
    };
  }

  StrategyOp _rebaseRejectedOp(
    StrategyOp op,
    int revision, {
    required bool preserveAdd,
  }) {
    final opId = const Uuid().v4();
    return switch (op) {
      StrategyPatchOp(:final payload) => StrategyPatchOp(
          opId: opId,
          payload: payload,
          expectedStrategyRevision: revision,
        ),
      PageAddOp(
        :final pagePublicId,
        :final payload,
        :final sortIndex,
        :final copyContentFromPagePublicId,
      ) =>
        PageAddOp(
          opId: opId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedStrategyRevision: revision,
          copyContentFromPagePublicId: copyContentFromPagePublicId,
        ),
      PagePatchOp(:final pagePublicId, :final payload) => PagePatchOp(
          opId: opId,
          pagePublicId: pagePublicId,
          payload: payload,
          expectedPageRevision: revision,
        ),
      PageDeleteOp(:final pagePublicId) => PageDeleteOp(
          opId: opId,
          pagePublicId: pagePublicId,
          expectedStrategyRevision: revision,
        ),
      PageReorderOp(:final pagePublicId, :final sortIndex) => PageReorderOp(
          opId: opId,
          pagePublicId: pagePublicId,
          sortIndex: sortIndex,
          expectedStrategyRevision: revision,
        ),
      PageContentPatchOp(:final pagePublicId, :final settings) =>
        PageContentPatchOp(
          opId: opId,
          pagePublicId: pagePublicId,
          settings: settings,
          expectedPageContentRevision: revision,
        ),
      ElementAddOp(
        :final elementPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
      ) =>
        preserveAdd
            ? ElementAddOp(
                opId: opId,
                elementPublicId: elementPublicId,
                pagePublicId: pagePublicId,
                payload: payload,
                sortIndex: sortIndex,
                expectedElementRevision: revision,
              )
            : ElementPatchOp(
                opId: opId,
                elementPublicId: elementPublicId,
                pagePublicId: pagePublicId,
                payload: payload,
                sortIndex: sortIndex,
                expectedElementRevision: revision,
              ),
      ElementPatchOp(
        :final elementPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
        :final merge,
      ) =>
        ElementPatchOp(
          opId: opId,
          elementPublicId: elementPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedElementRevision: revision,
          merge: merge,
        ),
      ElementDeleteOp(:final elementPublicId, :final pagePublicId) =>
        ElementDeleteOp(
          opId: opId,
          elementPublicId: elementPublicId,
          pagePublicId: pagePublicId,
          expectedElementRevision: revision,
        ),
      ElementReorderOp(
        :final elementPublicId,
        :final pagePublicId,
        :final sortIndex,
      ) =>
        ElementReorderOp(
          opId: opId,
          elementPublicId: elementPublicId,
          pagePublicId: pagePublicId,
          sortIndex: sortIndex,
          expectedElementRevision: revision,
        ),
      LineupAddOp(
        :final lineupPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
      ) =>
        preserveAdd
            ? LineupAddOp(
                opId: opId,
                lineupPublicId: lineupPublicId,
                pagePublicId: pagePublicId,
                payload: payload,
                sortIndex: sortIndex,
                expectedLineupRevision: revision,
              )
            : LineupPatchOp(
                opId: opId,
                lineupPublicId: lineupPublicId,
                pagePublicId: pagePublicId,
                payload: payload,
                sortIndex: sortIndex,
                expectedLineupRevision: revision,
              ),
      LineupPatchOp(
        :final lineupPublicId,
        :final pagePublicId,
        :final payload,
        :final sortIndex,
        :final merge,
      ) =>
        LineupPatchOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedLineupRevision: revision,
          merge: merge,
        ),
      LineupDeleteOp(:final lineupPublicId, :final pagePublicId) =>
        LineupDeleteOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          expectedLineupRevision: revision,
        ),
      LineupReorderOp(
        :final lineupPublicId,
        :final pagePublicId,
        :final sortIndex,
      ) =>
        LineupReorderOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          sortIndex: sortIndex,
          expectedLineupRevision: revision,
        ),
    };
  }

  /// The queue's error for [attention] and [paused] work in a strategy:
  /// the active one unless [accountId] and [strategyPublicId] name the one
  /// being opened, whose state is not built yet.
  String? _loadedAttentionMessage({
    required List<DurableOutboxLoadIssue> loadIssues,
    required Map<EntitySyncKey, QueuedEntityIntent> paused,
    required Map<EntitySyncKey, QueuedEntityIntent> attention,
    String? accountId,
    String? strategyPublicId,
  }) {
    accountId ??= state.accountId;
    strategyPublicId ??= state.strategyPublicId;
    DurableOutboxRecord? recordFor(EntitySyncKey key) =>
        accountId == null || strategyPublicId == null
            ? null
            : _recordsByStorageKey[DurableOutboxRecord.createStorageKey(
                accountId: accountId,
                strategyPublicId: strategyPublicId,
                entityKey: key,
              )];
    if (loadIssues.isNotEmpty) {
      return unreadableOutboxMessage;
    }
    if (_hasUncertainParkingForActiveStrategy) {
      return _uncertainOversizedParkingMessage ??
          'Cloud work could not be verified in the durable outbox. '
              'Nothing was sent.';
    }
    if (_hasUncertainDurableRecordForActiveStrategy) {
      return 'Cloud work could not be verified in the durable outbox.';
    }
    // Nothing else here can land while edit access is gone, so that reason
    // speaks for all of it.
    final refusedForAccess = paused.keys.where(
      (key) => recordFor(key)?.lastError == editAccessRemovedMessage,
    );
    if (refusedForAccess.isNotEmpty) {
      return refusedForAccess.length < paused.length + attention.length
          ? '$editAccessRemovedMessage $otherWorkNeedsAttentionNote'
          : editAccessRemovedMessage;
    }
    if (attention.isNotEmpty) {
      final hasOversizedWork = attention.entries.any((entry) {
        if (cloudOperationExceedsPolicy(entry.value.pending.op)) return true;
        final record = recordFor(entry.key);
        return record?.pending.op.opId == entry.value.pending.op.opId &&
            record?.lastError == cloudOperationTooLargeMessage;
      });
      if (hasOversizedWork) return cloudOperationTooLargeMessage;
      // A change the server refused for its own reason (a lineup, a page
      // in the trash), or held because it no longer fits the page, keeps
      // that reason, so the sync button does not call it a conflict. Other attention beside it is noted so it is not left
      // unexplained.
      String? specificReason;
      String? heldDelete;
      var hasOtherWork = false;
      for (final entry in attention.entries) {
        final record = recordFor(entry.key);
        final lastError = record?.pending.op.opId == entry.value.pending.op.opId
            ? record?.lastError
            : null;
        final reason = lastError == OpRejectionReason.deleted.wireName
            ? teammateDeletedMessage
            : lastError;
        // A delete held for its page is shown apart, with its own choices
        // (see heldPageDeletes); its reason stands only when nothing else
        // waits.
        if (reason != null && heldPageDelete(reason) != null) {
          final seen = record?.seenPage;
          heldDelete ??= seen == null ? reason : heldPageDeleteReason(seen);
          continue;
        }
        if (reason == lineupPageMismatchMessage ||
            reason == lineupOverlapMessage ||
            reason == teammateDeletedMessage ||
            reason == retiredLineupOpMessage ||
            reason == undrawableWorkMessage ||
            reason == pageDeletedMessage ||
            isIncompletePageCopyReason(reason)) {
          // A second, different reason is other work too: one explanation
          // must not stand for both.
          if (specificReason != null && reason != specificReason) {
            hasOtherWork = true;
          }
          specificReason ??= reason;
        } else {
          hasOtherWork = true;
        }
      }
      if (specificReason != null) {
        return hasOtherWork
            ? withOtherWorkNeedsAttentionNote(specificReason)
            : specificReason;
      }
      if (hasOtherWork) return 'Some saved work needs attention.';
      // Paused work beside a held delete is explained and retried on its
      // own; the delete shows apart.
      if (paused.isNotEmpty) return 'Some saved work is paused after retries.';
      return heldDelete ?? 'Some saved work needs attention.';
    }
    if (paused.isNotEmpty) return 'Some saved work is paused after retries.';
    return null;
  }
}
