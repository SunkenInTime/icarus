import 'dart:async';
import 'dart:developer';
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_payload_upgrade.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/field_merge.dart';
import 'package:icarus/collab/page_made_here.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_conflict_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        ChangeAlreadyStored,
        ChangeAnswer,
        ChangeHeldForUser,
        ChangeWritten,
        Committed,
        ContentSeen,
        ElementKey,
        LibraryStore,
        LineupGroupKey,
        PageContent,
        PageSettingsRow,
        Row,
        RowKey,
        SeenElement,
        SeenLineupGroup,
        SeenPart,
        SeenSettings,
        SettingsStored,
        contentSeenOf;

class ActivePageLiveSyncState {
  const ActivePageLiveSyncState({
    this.strategyPublicId,
    this.activePageId,
    this.hydratedPageId,
    this.hydratedEntityKeys = const <EntitySyncKey>{},
    this.remoteBaseRevisionByEntity = const <EntitySyncKey, int>{},
    this.overlayByEntityKey = const <EntitySyncKey, ActivePageOverlayEntry>{},
    this.lastAckBatch = const <AckedEntityIntent>[],
  });

  final String? strategyPublicId;
  final String? activePageId;
  final String? hydratedPageId;
  final Set<EntitySyncKey> hydratedEntityKeys;
  final Map<EntitySyncKey, int> remoteBaseRevisionByEntity;
  final Map<EntitySyncKey, ActivePageOverlayEntry> overlayByEntityKey;
  final List<AckedEntityIntent> lastAckBatch;

  ActivePageLiveSyncState copyWith({
    String? strategyPublicId,
    String? activePageId,
    bool clearActivePageId = false,
    String? hydratedPageId,
    bool clearHydratedPage = false,
    Set<EntitySyncKey>? hydratedEntityKeys,
    Map<EntitySyncKey, int>? remoteBaseRevisionByEntity,
    Map<EntitySyncKey, ActivePageOverlayEntry>? overlayByEntityKey,
    List<AckedEntityIntent>? lastAckBatch,
  }) {
    return ActivePageLiveSyncState(
      strategyPublicId: strategyPublicId ?? this.strategyPublicId,
      activePageId:
          clearActivePageId ? null : (activePageId ?? this.activePageId),
      hydratedPageId:
          clearHydratedPage ? null : (hydratedPageId ?? this.hydratedPageId),
      hydratedEntityKeys: hydratedEntityKeys ?? this.hydratedEntityKeys,
      remoteBaseRevisionByEntity:
          remoteBaseRevisionByEntity ?? this.remoteBaseRevisionByEntity,
      overlayByEntityKey: overlayByEntityKey ?? this.overlayByEntityKey,
      lastAckBatch: lastAckBatch ?? this.lastAckBatch,
    );
  }
}

/// Bumped whenever the lineup group memory learns a group (see
/// [ActivePageLiveSyncNotifier.lineupGroupOf]), so what reads it can read it
/// again.
final lineupGroupMemoryRevisionProvider = StateProvider<int>((ref) => 0);

enum DoubtResolved { landed, notLanded, changedSince }

DoubtResolved resolvedDoubt({
  required NormalizedEntity sent,
  required NormalizedEntity? base,
  required NormalizedEntity? row,
}) {
  if (row != null && sameStoredRow(sent, row)) {
    return DoubtResolved.landed;
  }
  final asBefore = base == null
      ? row == null || row.deleted
      : row != null && sameStoredRow(base, row);
  return asBefore ? DoubtResolved.notLanded : DoubtResolved.changedSince;
}

final activePageLiveSyncProvider =
    NotifierProvider<ActivePageLiveSyncNotifier, ActivePageLiveSyncState>(
  ActivePageLiveSyncNotifier.new,
);

class ActivePageLiveSyncNotifier extends Notifier<ActivePageLiveSyncState> {
  // Live reads can advance while local work blocks rehydration. Outbound diffs
  // must stay based on the server state that was actually loaded into canvas.
  final Map<EntitySyncKey, NormalizedEntity> _hydratedBaseByEntityKey = {};
  final Set<EntitySyncKey> _remoteAdoptionPending = {};

  /// Elements the player brought to the front of their canvas list, with the
  /// stamp of each one's latest restack.
  final Map<EntitySyncKey, int> _restacks = {};
  var _restackStamp = 0;

  Set<EntitySyncKey> get _restackedKeys => _restacks.keys.toSet();

  /// Items the user holds that the server deleted: still on screen until the
  /// hold ends, but no longer ordered against anything on the server.
  final Set<EntitySyncKey> _heldDeletedKeys = {};

  late final _lineupGroupMemories = LineupGroupMemories(
    () => ref.read(lineupGroupMemoryRevisionProvider.notifier).state++,
  );

  /// Work recovered from the outbox that the canvas drew on top of the
  /// server's version, by entity: work queued before the canvas was drawn
  /// (after a restart, or a trip to another strategy). See [_drawQueuedWork].
  final Map<EntitySyncKey, _DrawnWork> _drawnWorkByKey = {};

  final Map<EntitySyncKey, List<({int revision, StrategyOp op})>>
      _landedLineupOps = {};

  final Map<EntitySyncKey, Map<String, StrategyOp>> _sentLineupOps = {};

  /// What the page's last projection drew from the outbox, over the page
  /// answer [page]: taken as drawn when the canvas is hydrated from it.
  ({
    String pageId,
    RemotePageSnapshot? page,
    Map<EntitySyncKey, _DrawnWork> work,
  })? _projectedWork;

  /// Per page, whether the canvas was drawn from a live server answer
  /// received on the connection that is up now (see
  /// RemoteEditorSnapshotNotifier.answeredOnCurrentConnection): the
  /// connection's stamp then, or null.
  final Map<String, int?> _pageAnsweredOn = {};

  final Map<String, RemoteEditorSnapshot> _drawnFrom = {};

  final Map<EntitySyncKey,
      ({NormalizedEntity sent, LibraryStore doubtedOn})> _sentInDoubt = {};

  bool sentInDoubtOn(String pageId) =>
      _sentInDoubt.keys.any((key) => key.pageId == pageId);

  void _baseFromStore(EntitySyncKey key, NormalizedEntity? row) {
    _sentInDoubt.remove(key);
    if (row == null) {
      _hydratedBaseByEntityKey.remove(key);
    } else {
      _hydratedBaseByEntityKey[key] = row;
    }
  }

  void noteLineupGroups(String pageId, Map<String, String> groupOf) =>
      _lineupGroupMemories.noteLineupGroups(pageId, groupOf);

  /// The server's version of [key] the canvas was drawn from, which local
  /// edits to it were made against: its revision, and its payload (null
  /// when it was deleted). Null when the canvas was drawn without it.
  ({int revision, Object? payload})? hydratedBase(EntitySyncKey key) {
    final base = _hydratedBaseByEntityKey[key];
    if (base == null) return null;
    return (
      revision: base.revision,
      payload: base.deleted ? null : base.payload
    );
  }

  /// Whether the canvas drew [key] from outbox work (see [_drawQueuedWork]).
  /// Its [hydratedBase] is then what an edit of it is checked against,
  /// rebuilt over the server's version as it is now: it carries the
  /// revision the work was made against, not that version's content.
  bool drewFromOutbox(EntitySyncKey key) => _drawnWorkByKey.containsKey(key);

  String? lineupGroupOf(String pageId, String itemId) =>
      _lineupGroupMemories.lineupGroupOf(pageId, itemId);

  LineupGroupMemory lineupGroupMemory(String pageId) =>
      _lineupGroupMemories.lineupGroupMemory(
        pageId,
        snapshot: ref.read(remoteEditorSnapshotProvider).valueOrNull,
        hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
        overlayKeys: () => state.overlayByEntityKey.keys,
        drawnWorkKeys: _drawnWorkByKey.keys,
        knownSortIndex: _knownSortIndex,
      );

  int? _knownSortIndex(EntitySyncKey key) =>
      state.overlayByEntityKey[key]?.desiredSortIndex ??
      _drawnWorkByKey[key]?.drawn.sortIndex ??
      _hydratedBaseByEntityKey[key]?.sortIndex;

  @override
  ActivePageLiveSyncState build() {
    return const ActivePageLiveSyncState();
  }

  void reset() {
    _forgetDrawnState();
    state = const ActivePageLiveSyncState();
  }

  /// Drops the bases and overlays: the canvas is drawn fresh next, from the
  /// server, without any work still queued. The queue then marks that
  /// work's acks restored.
  void _forgetDrawnState() {
    _hydratedBaseByEntityKey.clear();
    _remoteAdoptionPending.clear();
    _restacks.clear();
    _lastRowsRead = null;
    _heldDeletedKeys.clear();
    _drawnWorkByKey.clear();
    _landedLineupOps.clear();
    _sentLineupOps.clear();
    _projectedWork = null;
    _pageAnsweredOn.clear();
    _drawnFrom.clear();
    _sentInDoubt.clear();
    if (ref.exists(strategyOpQueueProvider)) {
      ref.read(strategyOpQueueProvider.notifier).forgetCanvasWork();
    }
  }

  void setStateForTest(ActivePageLiveSyncState nextState) {
    state = nextState;
  }

  void setContext({
    required String? strategyPublicId,
    required String? activePageId,
  }) {
    final strategyChanged = strategyPublicId != state.strategyPublicId;
    final contextChanged = strategyPublicId != state.strategyPublicId ||
        activePageId != state.activePageId;
    if (strategyChanged) _forgetDrawnState();
    if (contextChanged) _sentInDoubt.clear();
    state = state.copyWith(
      strategyPublicId: strategyPublicId,
      activePageId: activePageId,
      clearActivePageId: activePageId == null,
      clearHydratedPage: contextChanged,
      hydratedEntityKeys:
          contextChanged ? const <EntitySyncKey>{} : state.hydratedEntityKeys,
      remoteBaseRevisionByEntity: strategyPublicId == state.strategyPublicId
          ? state.remoteBaseRevisionByEntity
          : const <EntitySyncKey, int>{},
      overlayByEntityKey: strategyPublicId == state.strategyPublicId
          ? state.overlayByEntityKey
          : const <EntitySyncKey, ActivePageOverlayEntry>{},
    );
  }

  void markPageUnhydrated({
    required String strategyPublicId,
    required String pageId,
  }) {
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    state = state.copyWith(
      clearHydratedPage: true,
      hydratedEntityKeys: const <EntitySyncKey>{},
    );
  }

  /// [keepBaseFor] names entities the canvas did not take from [snapshot]
  /// (the user is holding them). They keep the base they were drawn from, so
  /// an edit the user commits to one is checked against the version they saw.
  void markPageHydrated({
    required String strategyPublicId,
    required String pageId,
    required RemoteEditorSnapshot snapshot,
    Set<EntitySyncKey> keepBaseFor = const {},
  }) {
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    final matchesPage = snapshot.header.publicId == strategyPublicId &&
        snapshot.activePage?.page.publicId == pageId;
    final answeredOn = matchesPage &&
            ref
                .read(remoteEditorSnapshotProvider.notifier)
                .answeredOnCurrentConnection(snapshot.activePage)
        ? ref.read(strategyOpQueueProvider.notifier).liveStamp
        : null;
    _pageAnsweredOn[pageId] = answeredOn;
    if (matchesPage) {
      _drawnFrom[pageId] = snapshot;
    } else {
      _drawnFrom.remove(pageId);
    }
    final remoteEntities = {
      if (matchesPage)
        ...normalizedRemoteEntities(snapshot, pageId, receivedOn: answeredOn),
    };
    _heldDeletedKeys
      ..removeWhere((key) => key.pageId == pageId)
      ..addAll({
        for (final key in keepBaseFor)
          if (remoteEntities[key]?.deleted ?? true) key,
      });
    for (final key in keepBaseFor) {
      final drawnBase = _hydratedBaseByEntityKey[key];
      if (drawnBase == null) {
        remoteEntities.remove(key);
        continue;
      }
      // Its content and revision stay as drawn; its place is where the
      // merge put it on screen, the server's.
      final serverSortIndex = remoteEntities[key]?.sortIndex;
      remoteEntities[key] = drawnBase.copyWith(
        sortIndex: serverSortIndex ?? drawnBase.sortIndex,
      );
    }
    // A base never goes back to an older revision: a page read before this
    // client's own edit landed must not undo the base that edit set.
    for (final MapEntry(:key, value: base)
        in _hydratedBaseByEntityKey.entries) {
      if (key.pageId != pageId) continue;
      final remote = remoteEntities[key];
      // An added row the read does not hold yet keeps the base its ack set
      // while its overlay waits for it.
      final waitingAdd = remote == null &&
          !base.deleted &&
          state.overlayByEntityKey.containsKey(key);
      if (waitingAdd || (remote != null && remote.revision < base.revision)) {
        remoteEntities[key] = base;
      }
    }
    _takeProjectedWork(pageId, snapshot, keepBaseFor: keepBaseFor);
    // Work drawn from the outbox is checked against what it was made
    // against, not the server's version it was drawn over.
    for (final MapEntry(:key, value: drawn) in _drawnWorkByKey.entries) {
      if (key.pageId != pageId || keepBaseFor.contains(key)) continue;
      final base = drawn.base;
      if (base == null) {
        remoteEntities.remove(key);
      } else {
        remoteEntities[key] = base.copyWith(receivedOn: answeredOn);
      }
    }
    _hydratedBaseByEntityKey.removeWhere((key, _) => key.pageId == pageId);
    _hydratedBaseByEntityKey.addAll(remoteEntities);
    _sentInDoubt.removeWhere(
        (key, _) => key.pageId == pageId && !keepBaseFor.contains(key));
    _remoteAdoptionPending.removeWhere((key) => key.pageId == pageId);
    final remoteRevisions = Map<EntitySyncKey, int>.from(
      state.remoteBaseRevisionByEntity,
    )..removeWhere((key, _) => key.pageId == pageId);
    for (final entry in remoteEntities.entries) {
      remoteRevisions[entry.key] = entry.value.revision;
    }
    final canvas = canvasAsDrawn(ref, strategyPublicId, pageId);
    _restacks.removeWhere((key, _) => key.pageId == pageId);
    state = state.copyWith(
      hydratedPageId: pageId,
      hydratedEntityKeys: normalizedLocalEntities(
        pageId,
        canvas,
        hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
        overlayKeys: () => state.overlayByEntityKey.keys,
        drawnWorkKeys: _drawnWorkByKey.keys,
        knownSortIndex: _knownSortIndex,
        restackedKeys: _restackedKeys,
        storedPlaces: _placesThisPageKnows(pageId, _knownSortIndex),
        heldDeletedKeys: _heldDeletedKeys,
        lineupGroupMemories: _lineupGroupMemories,
      ).keys.toSet(),
      remoteBaseRevisionByEntity: remoteRevisions,
    );
  }

  /// Takes what the last projection of [pageId] drew from the outbox as
  /// what the canvas shows, if it was drawn over [snapshot]'s page: the
  /// canvas is being hydrated from it. Entities in [keepBaseFor] (held, so
  /// not taken from it) keep what they were drawn with.
  void _takeProjectedWork(
    String pageId,
    RemoteEditorSnapshot snapshot, {
    required Set<EntitySyncKey> keepBaseFor,
  }) {
    final projected = _projectedWork;
    if (projected == null ||
        projected.pageId != pageId ||
        !identical(projected.page, snapshot.activePage)) {
      return;
    }
    _projectedWork = null;
    _drawnWorkByKey.removeWhere(
      (key, _) => key.pageId == pageId && !keepBaseFor.contains(key),
    );
    for (final MapEntry(:key, :value) in projected.work.entries) {
      if (!keepBaseFor.contains(key)) _drawnWorkByKey[key] = value;
    }
    ref.read(strategyOpQueueProvider.notifier).noteDrawnWork([
      for (final MapEntry(:key, :value) in _drawnWorkByKey.entries)
        if (key.pageId == pageId)
          for (final layer in value.layers) layer.opId,
    ]);
  }

  /// The stamp to queue work made on [pageId] now with (see
  /// StrategyOpQueueNotifier.liveStamp): null, so it is sent checked, unless
  /// the connection is up and everything on the page was drawn from a live
  /// server answer received on it. A page drawn from this computer's copy,
  /// or before the connection last came back, keeps its conflict checks
  /// until a fresh answer for it is drawn.
  int? liveStampForEdits(String pageId) {
    final stamp = ref.read(strategyOpQueueProvider.notifier).liveStamp;
    if (stamp == null ||
        state.hydratedPageId != pageId ||
        _pageAnsweredOn[pageId] != stamp) {
      return null;
    }
    for (final MapEntry(:key, value: base)
        in _hydratedBaseByEntityKey.entries) {
      if (key.pageId == pageId && base.receivedOn != stamp) return null;
    }
    return stamp;
  }

  /// Takes [pageId] back as the hydrated page, with the base it was drawn
  /// from and the acks recorded since: the canvas never left it, only the
  /// live read did, as when a teammate deleted it and it was restored. Its
  /// unsent work is diffed against that base again.
  void resumePage({
    required String strategyPublicId,
    required String pageId,
  }) {
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    state = state.copyWith(hydratedPageId: pageId);
  }

  /// The entities of [pageId] whose server copy in [snapshot] differs from the
  /// one the canvas last drew.
  Set<EntitySyncKey> remoteChangesSinceHydration(
    RemoteEditorSnapshot snapshot,
    String pageId,
  ) {
    NormalizedEntity? live(NormalizedEntity? entity) =>
        entity == null || entity.deleted ? null : entity;
    final remote = normalizedRemoteEntities(snapshot, pageId);
    // What the projection of this page draws from the outbox now, against
    // what the canvas drew from it.
    final projected = _projectedWork;
    final projectedWork = projected != null &&
            projected.pageId == pageId &&
            identical(projected.page, snapshot.activePage)
        ? projected.work
        : null;
    final keys = {
      ...remote.keys,
      ..._hydratedBaseByEntityKey.keys.where((key) => key.pageId == pageId),
      ..._drawnWorkByKey.keys.where((key) => key.pageId == pageId),
      ...?projectedWork?.keys,
    };
    // An entity drawn with outbox work was drawn over the server's version
    // it then had.
    NormalizedEntity? drawnFrom(EntitySyncKey key) =>
        _drawnWorkByKey.containsKey(key)
            ? _drawnWorkByKey[key]!.over
            : _hydratedBaseByEntityKey[key];
    return {
      for (final key in keys)
        if (!_sameLiveEntity(live(remote[key]), live(drawnFrom(key))) ||
            (projectedWork != null &&
                !_sameLiveEntity(
                  live(projectedWork[key]?.drawn),
                  live(_drawnWorkByKey[key]?.drawn),
                )))
          key,
    };
  }

  bool _sameLiveEntity(NormalizedEntity? a, NormalizedEntity? b) =>
      a == null ? b == null : b != null && sameStoredRow(a, b);

  /// Drops [pageId]'s overlays that no op in the queue carries any more and
  /// that the server's copy on hand already shows.
  ///
  /// An overlay holds local intent until the server has it. Once its op has
  /// landed and the snapshot shows it, the server's snapshot is the truth,
  /// and it may already hold a teammate's newer change to that entity;
  /// painting the overlay would show the older local version and the next
  /// sync would write it back. Until the snapshot shows it (its refresh after
  /// the ack is still on its way), the overlay stays, or the page would paint
  /// the old version for a moment. Call this before projecting a page for
  /// hydration. Acks usually clear overlays in syncLocalPage, but that skips a
  /// page that is being rehydrated or is not the active one. A page only
  /// rehydrates once its local edits are queued (the session waits for
  /// pending cloud sync), so this never drops unsent work.
  void dropSatisfiedOverlays(String pageId) {
    final queue = ref.read(strategyOpQueueProvider);
    bool isPending(EntitySyncKey key) =>
        queue.queuedByEntityKey.containsKey(key) ||
        queue.inFlightByEntityKey.containsKey(key) ||
        queue.successorByEntityKey.containsKey(key) ||
        queue.pausedByEntityKey.containsKey(key) ||
        queue.attentionByEntityKey.containsKey(key);
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    final remote = snapshot == null
        ? const <EntitySyncKey, NormalizedEntity>{}
        : normalizedRemoteEntities(snapshot, pageId);
    // Where the overlay's work landed: the revision its last ack names,
    // read from the queue itself, since the session records acks only after
    // the save state that can bring a reapply here has already changed (see
    // recordAckBatch), and the overlay's base, which acks recorded earlier
    // moved there. A row the server no longer has shows nothing to wait
    // for.
    final landedRevisions = {
      for (final acked in queue.lastAckBatch)
        if (acked.ack.appliedRevision case final revision?)
          acked.entityKey: revision,
    };
    bool shownByServer(EntitySyncKey key, ActivePageOverlayEntry overlay) {
      final landedAt = max(
        overlay.baseRevision ?? 0,
        landedRevisions[key] ?? 0,
      );
      final row = remote[key];
      // An added row the page read does not hold yet waits for it, as an
      // edit waits for its revision.
      if (row == null) return overlay.deletion || landedAt == 0;
      return row.revision >= landedAt;
    }

    final overlays = Map<EntitySyncKey, ActivePageOverlayEntry>.from(
      state.overlayByEntityKey,
    )..removeWhere((key, overlay) =>
        key.pageId == pageId && !isPending(key) && shownByServer(key, overlay));
    if (overlays.length == state.overlayByEntityKey.length) return;
    state = state.copyWith(overlayByEntityKey: overlays);
  }

  /// Whether the server lacks work the canvas holds for [pageId]: an entity
  /// that differs from the one last drawn from (or accepted by) the server,
  /// or an op for the page still in the queue.
  bool hasUnsentWork(String pageId) {
    final strategyPublicId = state.strategyPublicId;
    final canvas = strategyPublicId == null
        ? const CanvasNotShown()
        : readCanvas(ref, strategyPublicId, pageId);
    if (canvas is! CanvasOf) return true;
    final local = normalizedLocalEntities(
      pageId,
      canvas,
      hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
      overlayKeys: () => state.overlayByEntityKey.keys,
      drawnWorkKeys: _drawnWorkByKey.keys,
      knownSortIndex: _knownSortIndex,
      restackedKeys: _restackedKeys,
      storedPlaces: _placesThisPageKnows(pageId, _knownSortIndex),
      heldDeletedKeys: _heldDeletedKeys,
      lineupGroupMemories: _lineupGroupMemories,
    );
    final keys = {
      ...local.keys,
      ..._hydratedBaseByEntityKey.keys.where((key) => key.pageId == pageId),
    };
    if (keys.any(
      (key) => !unchangedOnCanvas(local[key], _hydratedBaseByEntityKey[key]),
    )) {
      return true;
    }
    final queue = ref.read(strategyOpQueueProvider);
    return [
      queue.queuedByEntityKey,
      queue.inFlightByEntityKey,
      queue.successorByEntityKey,
      queue.pausedByEntityKey,
      queue.attentionByEntityKey,
    ].any((intents) => intents.keys.any((key) => key.pageId == pageId));
  }

  /// [pageId]'s items and lineup groups as the canvas draws them, in cloud
  /// form, each with the place it is synced at: what "+" copies when this
  /// computer makes the copy (see StrategyProvider.addPage). Null unless
  /// the canvas shows [pageId].
  ({List<DrawnRow> elements, List<DrawnRow> lineups})? drawnRows(
    String pageId,
  ) {
    if (state.hydratedPageId != pageId) return null;
    final strategyPublicId = state.strategyPublicId;
    if (strategyPublicId == null) return null;
    final canvas = readCanvas(ref, strategyPublicId, pageId);
    if (canvas is! CanvasOf) return null;
    final elements = <DrawnRow>[];
    final lineups = <DrawnRow>[];
    DrawnRow row(NormalizedEntity entity) => (
          publicId: entity.key.entityId!,
          payload: Map<String, dynamic>.from(entity.payload as Map),
          sortIndex: entity.sortIndex ?? 0,
        );
    for (final entity in normalizedLocalEntities(
      pageId,
      canvas,
      hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
      overlayKeys: () => state.overlayByEntityKey.keys,
      drawnWorkKeys: _drawnWorkByKey.keys,
      knownSortIndex: _knownSortIndex,
      restackedKeys: _restackedKeys,
      storedPlaces: _placesThisPageKnows(pageId, _knownSortIndex),
      heldDeletedKeys: _heldDeletedKeys,
      lineupGroupMemories: _lineupGroupMemories,
    ).values) {
      switch (entity.overlayEntityType) {
        case ActivePageOverlayEntityType.element:
          elements.add(row(entity));
        case ActivePageOverlayEntityType.lineup:
          lineups.add(row(entity));
        case ActivePageOverlayEntityType.pageDescriptor:
        case ActivePageOverlayEntityType.pageContent:
          break;
      }
    }
    return (elements: elements, lineups: lineups);
  }

  bool hasOverlayForPage(String pageId) {
    return state.overlayByEntityKey.keys.any((key) => key.pageId == pageId);
  }

  void recordAckBatch(List<AckedEntityIntent> intents) {
    final overlays = Map<EntitySyncKey, ActivePageOverlayEntry>.from(
      state.overlayByEntityKey,
    );
    final remoteRevisions = Map<EntitySyncKey, int>.from(
      state.remoteBaseRevisionByEntity,
    );
    // An ack is a live answer, received on the connection up now.
    final receivedOn = ref.read(strategyOpQueueProvider.notifier).liveStamp;
    for (final intent in intents) {
      final revision = intent.ack.appliedRevision;
      final key = intent.entityKey;
      _sentLineupOps[key]?.remove(intent.op.opId);
      if (revision == null) {
        continue;
      }
      if (key.kind == EntitySyncKeyKind.pageChange) {
        // Only a rename the server applied moved the page from the revision
        // before it; a no-change answer carries the page's revision now,
        // which may be a teammate's.
        if (intent.ack is AppliedOpAck) {
          _followOwnRename(intent.op, revision, overlays, remoteRevisions);
        }
        continue;
      }
      final drawnLayer = _landDrawnWork(
        key,
        intent.op,
        untouched: !overlays.containsKey(key),
        revision: revision,
      );
      final normalized = drawnLayer?.copyWith(
            revision: revision,
            receivedOn: receivedOn,
          ) ??
          _normalizedAcceptedEntity(
            key: key,
            op: intent.op,
            revision: revision,
          )?.copyWith(receivedOn: receivedOn);
      if (normalized == null) continue;
      // A merge landed onto whatever the row held, which this client may
      // not have drawn: a whole write still claims only the revision before.
      final accepted = intent.op.merge == null
          ? normalized
          : normalized.withClaimableRevision(
              _hydratedBaseByEntityKey[key]?.claimableRevision ?? revision - 1,
            );
      if (_drawnWorkByKey[key] case final landed?
          when landed.landedAt == revision) {
        _drawnWorkByKey[key] = _DrawnWork(
          over: landed.over,
          layers: landed.layers,
          base: accepted,
          landedAt: revision,
        );
      }

      // The user's newer edit to it, if any, follows the op onto this
      // revision, as the queue's successor does.
      final overlay = overlays[key];
      if (overlay != null) {
        overlays[key] = overlay.copyWith(
          baseRevision: revision,
          baseDeleted: accepted.deleted,
        );
      }
      // The canvas was drawn without an op recovered from the outbox and
      // still shows the version before it. Its landing is a server change
      // like a teammate's: the next merge draws it, and until then an edit
      // to the item is checked against the version on screen, so it
      // conflicts instead of replacing the recovered work. Work it drew
      // from the outbox is on screen, and is no such change.
      if (intent.restored && drawnLayer == null) continue;
      if (key.kind == EntitySyncKeyKind.lineup) {
        (_landedLineupOps[key] ??= []).add((revision: revision, op: intent.op));
      }
      _hydratedBaseByEntityKey[key] = accepted;
      remoteRevisions[key] = revision;
    }
    state = state.copyWith(
      overlayByEntityKey: overlays,
      remoteBaseRevisionByEntity: remoteRevisions,
      lastAckBatch: intents,
    );
  }

  /// [op], a page change of this device's, landed at [revision]. A rename
  /// moves on the revision of the page row whose side the canvas tracks
  /// (its descriptor), and nothing the canvas draws. A side the canvas
  /// holds at the revision just before knows everything in [revision], so
  /// it follows onto it, as the queue moves its waiting side change on;
  /// held at any older revision, it stays, so a teammate's side change in
  /// between is still checked. Other page changes are not the canvas's.
  void _followOwnRename(
    StrategyOp op,
    int revision,
    Map<EntitySyncKey, ActivePageOverlayEntry> overlays,
    Map<EntitySyncKey, int> remoteRevisions,
  ) {
    if (op is! PagePatchOp) return;
    final key = EntitySyncKey.pageDescriptor(op.pagePublicId);
    final base = _hydratedBaseByEntityKey[key];
    if (base != null && base.revision == revision - 1) {
      _hydratedBaseByEntityKey[key] = base.copyWith(revision: revision);
      remoteRevisions[key] = revision;
    }
    final overlay = overlays[key];
    if (overlay != null && overlay.baseRevision == revision - 1) {
      overlays[key] = overlay.copyWith(baseRevision: revision);
    }
  }

  /// What the canvas drew [key] as once [op], outbox work it drew, lands:
  /// the server now holds that for it, and the work queued behind [op], if
  /// any, stays drawn over it. Null when [op] is not work the canvas drew.
  /// An op the queue sends in place of drawn work ([untouched], the user has
  /// not edited it since: a newer change promoted behind the one that
  /// landed, a retry) lands what was drawn last.
  NormalizedEntity? _landDrawnWork(
    EntitySyncKey key,
    StrategyOp op, {
    required bool untouched,
    required int revision,
  }) {
    final drawn = _drawnWorkByKey[key];
    if (drawn == null) return null;
    var index = drawn.layers.indexWhere((layer) => layer.opId == op.opId);
    if (index < 0) {
      if (!untouched) {
        // The canvas's own edit replaced the drawn work.
        _drawnWorkByKey.remove(key);
        return null;
      }
      index = drawn.layers.length - 1;
    }
    final landed = drawn.layers[index].entity;
    final rest = drawn.layers.sublist(index + 1);
    if (rest.isEmpty && !untouched) {
      // The canvas's own edit since is in its overlay, which keeps it drawn
      // until the server's read shows it.
      _drawnWorkByKey.remove(key);
    } else if (rest.isEmpty) {
      // Its base is set once the ack's is (see recordAckBatch).
      _drawnWorkByKey[key] = _DrawnWork(
        over: landed,
        layers: [(opId: op.opId, entity: landed)],
        base: null,
        landedAt: revision,
      );
    } else {
      _drawnWorkByKey[key] =
          _DrawnWork(over: landed, layers: rest, base: drawn.base);
    }
    return landed;
  }

  NormalizedEntity? _normalizedAcceptedEntity({
    required EntitySyncKey key,
    required StrategyOp op,
    required int revision,
  }) {
    final previous = _hydratedBaseByEntityKey[key];
    return switch (op) {
      PagePatchOp(:final payload) => NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.pageDescriptor,
          // The canvas tracks side only. Rename acks must not replace that
          // baseline, or introduce fields the canvas never compares.
          payload: <String, dynamic>{
            if (previous != null) ...decodeObject(previous.payload),
            if (payload.containsKey('isAttack'))
              'isAttack': payload['isAttack'],
          },
          sortIndex: null,
          revision: revision,
          deleted: false,
        ),
      PageContentPatchOp(:final settings) => NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.pageContent,
          payload: <String, dynamic>{'settings': settings},
          sortIndex: null,
          revision: revision,
          deleted: false,
        ),
      ElementAddOp(:final payload, :final sortIndex) ||
      ElementPatchOp(:final payload?, :final sortIndex?) =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: payload,
          sortIndex: sortIndex,
          revision: revision,
          deleted: false,
        ),
      ElementPatchOp(:final payload, :final sortIndex) when previous != null =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: payload ?? previous.payload,
          sortIndex: sortIndex ?? previous.sortIndex,
          revision: revision,
          deleted: false,
        ),
      ElementReorderOp(:final sortIndex) when previous != null =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: previous.payload,
          sortIndex: sortIndex,
          revision: revision,
          deleted: previous.deleted,
        ),
      ElementDeleteOp() when previous != null => NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: previous.payload,
          sortIndex: previous.sortIndex,
          revision: revision,
          deleted: true,
        ),
      LineupAddOp(:final payload, :final sortIndex) ||
      LineupPatchOp(:final payload?, :final sortIndex?) =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.lineup,
          payload: payload,
          sortIndex: sortIndex,
          revision: revision,
          deleted: false,
        ),
      LineupPatchOp(:final payload, :final sortIndex) when previous != null =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.lineup,
          payload: payload ?? previous.payload,
          sortIndex: sortIndex ?? previous.sortIndex,
          revision: revision,
          deleted: false,
        ),
      LineupReorderOp(:final sortIndex) when previous != null =>
        NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.lineup,
          payload: previous.payload,
          sortIndex: sortIndex,
          revision: revision,
          deleted: previous.deleted,
        ),
      LineupDeleteOp() when previous != null => NormalizedEntity(
          key: key,
          overlayEntityType: ActivePageOverlayEntityType.lineup,
          payload: previous.payload,
          sortIndex: previous.sortIndex,
          revision: revision,
          deleted: true,
        ),
      _ => null,
    };
  }

  /// Stops local projection and reconciliation for explicitly discarded work
  /// until the affected page has loaded the authoritative remote snapshot.
  void adoptRemoteForEntities(
    Set<EntitySyncKey> entityKeys, {
    String? hydratedPageId,
  }) {
    if (entityKeys.isEmpty) return;
    final overlays = Map<EntitySyncKey, ActivePageOverlayEntry>.from(
      state.overlayByEntityKey,
    );
    for (final key in entityKeys) {
      overlays.remove(key);
      _drawnWorkByKey.remove(key);
      if (key.pageId != null && key.pageId != hydratedPageId) {
        _remoteAdoptionPending.add(key);
      } else {
        _remoteAdoptionPending.remove(key);
      }
    }
    state = state.copyWith(overlayByEntityKey: overlays);
  }

  Map<EntitySyncKey, StrategyOp>? syncLocalPage({
    required String strategyPublicId,
    required String pageId,
    required CanvasOf canvas,
  }) {
    if (canvas.strategyId != strategyPublicId || canvas.pageId != pageId) {
      return null;
    }
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    if (state.hydratedPageId != pageId) {
      _debugLog('sync.skip page=$pageId reason=page_not_hydrated');
      return null;
    }
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    final remotePage = snapshot?.activePage;
    if (snapshot == null ||
        snapshot.header.publicId != strategyPublicId ||
        remotePage == null ||
        remotePage.page.publicId != pageId) {
      _debugLog(
        'sync.skip page=$pageId reason=missing_matching_remote_base',
      );
      return null;
    }

    final queueState = ref.read(strategyOpQueueProvider);
    final remoteEntities = normalizedRemoteEntities(snapshot, pageId);
    final localEntities = normalizedLocalEntities(
      pageId,
      canvas,
      hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
      overlayKeys: () => state.overlayByEntityKey.keys,
      drawnWorkKeys: _drawnWorkByKey.keys,
      knownSortIndex: _knownSortIndex,
      restackedKeys: _restackedKeys,
      storedPlaces: _placesThisPageKnows(pageId, _knownSortIndex),
      heldDeletedKeys: _heldDeletedKeys,
      lineupGroupMemories: _lineupGroupMemories,
    );

    final pageKeys = <EntitySyncKey>{
      ...remoteEntities.keys,
      ...localEntities.keys,
      ..._hydratedBaseByEntityKey.keys.where((key) => key.pageId == pageId),
      ...state.overlayByEntityKey.keys.where((key) => key.pageId == pageId),
      ...queueState.queuedByEntityKey.keys.where((key) => key.pageId == pageId),
      ...queueState.inFlightByEntityKey.keys
          .where((key) => key.pageId == pageId),
      ...queueState.successorByEntityKey.keys
          .where((key) => key.pageId == pageId),
      ..._drawnWorkByKey.keys.where((key) => key.pageId == pageId),
      ..._remoteAdoptionPending.where((key) => key.pageId == pageId),
    };

    final nextOverlay = Map<EntitySyncKey, ActivePageOverlayEntry>.from(
      state.overlayByEntityKey,
    );
    final retainedDesiredOps = <EntitySyncKey, StrategyOp>{};
    final settledAttention = <EntitySyncKey>{};

    for (final key in pageKeys) {
      if (_remoteAdoptionPending.contains(key)) {
        nextOverlay.remove(key);
        _debugLog('overlay.remove $key reason=adopting_remote');
        continue;
      }
      final remote = remoteEntities[key];
      final local = localEntities[key];
      final hydratedBase = _hydratedBaseByEntityKey[key];
      final hasQueued = queueState.queuedByEntityKey.containsKey(key);
      final hasInFlight = queueState.inFlightByEntityKey.containsKey(key);
      final hasSuccessor = queueState.successorByEntityKey.containsKey(key);
      final existingOverlay = state.overlayByEntityKey[key];
      final retainedOp = queueState.successorByEntityKey[key]?.pending.op ??
          queueState.inFlightByEntityKey[key]?.pending.op ??
          queueState.queuedByEntityKey[key]?.pending.op;

      final shouldPreserveTouched = hasQueued || hasInFlight || hasSuccessor;
      final matchesRemote = sameStoredRow(local, remote);
      final matchesHydratedBase = unchangedOnCanvas(local, hydratedBase);
      final drawn = _drawnWorkByKey[key];
      // The canvas shows the outbox's work for it as drawn: that work, as
      // the queue holds it (sent, paused or refused alike), is the intent.
      if (drawn != null &&
          existingOverlay == null &&
          sameStoredRow(local, drawn.drawn)) {
        final held = retainedOp ??
            queueState.pausedByEntityKey[key]?.pending.op ??
            queueState.attentionByEntityKey[key]?.pending.op;
        if (held != null) retainedDesiredOps[key] = held;
        _debugLog('overlay.keep $key reason=drawn_from_outbox');
        continue;
      }
      // A restored queue entry the canvas never drew has no in-memory
      // overlay. If the canvas still matches its hydrated base, the durable
      // op is the only local intent and must remain desired until it lands
      // or the user changes that entity, whether it is queued or already
      // sent: the version on screen is older than it, not a change to send
      // after it.
      if (drawn == null &&
          existingOverlay == null &&
          retainedOp != null &&
          matchesHydratedBase) {
        retainedDesiredOps[key] = retainedOp;
        _debugLog('overlay.keep $key reason=durable_queue_only');
        continue;
      }

      // The user deleted, on the canvas, an item whose change the server
      // refused because a teammate deleted it: both sides have it deleted,
      // so the refused change has nothing left to keep, and Keep mine must
      // not bring the item back.
      if (local == null &&
          existingOverlay != null &&
          (remote == null || remote.deleted) &&
          queueState.attentionByEntityKey.containsKey(key) &&
          ref.read(strategyOpQueueProvider.notifier).refusedAsDeleted(key)) {
        settledAttention.add(key);
      }

      if (matchesHydratedBase && !shouldPreserveTouched) {
        if (nextOverlay.remove(key) != null) {
          _debugLog('overlay.remove $key reason=unchanged_since_hydration');
        }
        continue;
      }

      if (matchesRemote && !shouldPreserveTouched) {
        if (nextOverlay.remove(key) != null) {
          _debugLog('overlay.remove $key reason=matched_remote');
        }
        continue;
      }

      if (local == null && remote == null && !shouldPreserveTouched) {
        if (nextOverlay.remove(key) != null) {
          _debugLog('overlay.remove $key reason=missing_local_and_remote');
        }
        continue;
      }

      if (matchesRemote && shouldPreserveTouched && local != null) {
        final overlay = overlayFromDesiredEntity(
          key: key,
          desired: local,
          hydratedBase: hydratedBase,
          existingOverlay: existingOverlay,
        );
        nextOverlay[key] = overlay;
        _debugLog('overlay.keep $key reason=pending_reconciliation');
        continue;
      }

      if (matchesRemote && existingOverlay != null && !shouldPreserveTouched) {
        nextOverlay.remove(key);
        _debugLog('overlay.remove $key reason=stale_overlay_cleared');
        continue;
      }

      if (local == null) {
        if (hydratedBase == null &&
            existingOverlay == null &&
            !shouldPreserveTouched) {
          _debugLog(
            'overlay.skip $key reason=not_in_hydrated_base',
          );
          continue;
        }
        final entityType = existingOverlay?.entityType ??
            hydratedBase?.overlayEntityType ??
            remote?.overlayEntityType ??
            key.overlayType;
        if (entityType == null) {
          _debugLog('overlay.skip $key reason=unsupported_entity_key');
          continue;
        }
        final overlay = ActivePageOverlayEntry(
          entityKey: key,
          entityType: entityType,
          desiredPayload: null,
          desiredSortIndex: null,
          deletion: true,
          baseRevision: existingOverlay?.baseRevision ?? hydratedBase?.revision,
          baseDeleted:
              existingOverlay?.baseDeleted ?? hydratedBase?.deleted ?? false,
          dirtyAt: DateTime.now(),
        );
        nextOverlay[key] = overlay;
        _debugLog('overlay.upsert $key deletion=true');
        continue;
      }

      final overlay = overlayFromDesiredEntity(
        key: key,
        desired: local,
        hydratedBase: hydratedBase,
        existingOverlay: existingOverlay,
      );
      nextOverlay[key] = overlay;
      _debugLog(
        'overlay.upsert $key deletion=false baseRevision=${overlay.baseRevision}',
      );
    }

    if (settledAttention.isNotEmpty) {
      // A refusal still waiting to be announced is moot too, as when the
      // user chooses Use cloud.
      for (final key in settledAttention) {
        final refused = queueState.attentionByEntityKey[key]!.pending.op.opId;
        ref.read(strategyConflictProvider.notifier).clear(refused);
      }
      unawaited(
        ref
            .read(strategyOpQueueProvider.notifier)
            .settleAttention(settledAttention),
      );
    }

    final desiredOpsByEntityKey = <EntitySyncKey, StrategyOp>{
      ...retainedDesiredOps,
    };
    for (final entry in nextOverlay.entries) {
      final key = entry.key;
      if (key.pageId != pageId) {
        continue;
      }
      final remote = remoteEntities[key];
      final overlay = entry.value;
      if (_overlayMatchesRemote(overlay, remote) &&
          !_needsSuccessor(
            pageId: pageId,
            key: key,
            overlay: overlay,
            queueState: queueState,
          )) {
        continue;
      }
      final op = strategyOpFromOverlay(
        pageId: pageId,
        overlay: overlay,
        hydratedBaseByEntityKey: _hydratedBaseByEntityKey,
      );
      if (op != null) {
        desiredOpsByEntityKey[key] = op;
      }
    }

    state = state.copyWith(
      strategyPublicId: strategyPublicId,
      activePageId: pageId,
      overlayByEntityKey: nextOverlay,
    );

    return desiredOpsByEntityKey;
  }

  StoreBatch? storeBatch({
    required String strategyPublicId,
    required String pageId,
    required CanvasOf canvas,
    required RemoteEditorSnapshot storeRead,
  }) {
    if (canvas.strategyId != strategyPublicId || canvas.pageId != pageId) {
      return null;
    }
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    final drawnFrom = _drawnFrom[pageId];
    if (state.hydratedPageId != pageId ||
        drawnFrom == null ||
        drawnFrom.header.publicId != strategyPublicId) {
      return null;
    }
    final local = normalizedLocalEntities(
      pageId,
      canvas,
      hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
      overlayKeys: () => const [],
      drawnWorkKeys: const [],
      knownSortIndex: (key) => _hydratedBaseByEntityKey[key]?.sortIndex,
      restackedKeys: _restackedKeys,
      storedPlaces: _placesTheStoreHolds(storeRead, pageId),
      heldDeletedKeys: _heldDeletedKeys,
      lineupGroupMemories: _lineupGroupMemories,
    );
    _retakeBase(pageId, local, drawnFrom);
    final edits = storeEditsOf(
      pageId: pageId,
      local: local,
      base: _hydratedBaseByEntityKey,
    );
    return StoreBatch(
      strategyPublicId: strategyPublicId,
      pageId: pageId,
      drawnFrom: drawnFrom,
      edits: edits,
      builtOn: {
        for (final edit in edits) edit.key: _hydratedBaseByEntityKey[edit.key],
      },
      restacks: {
        for (final edit in edits)
          if (_restacks[edit.key] case final stamp?) edit.key: stamp,
      },
    );
  }

  ContentSeen? contentSeenAsDrawn(
    String strategyPublicId,
    PageContent stored,
  ) {
    final pageId = stored.page.publicId;
    if (state.strategyPublicId != strategyPublicId ||
        state.hydratedPageId != pageId) {
      return null;
    }
    final drawn = <RowKey, (EntitySyncKey, NormalizedEntity)>{
      for (final MapEntry(:key, :value) in _hydratedBaseByEntityKey.entries)
        if (key.pageId == pageId)
          if (rowKeyOf(strategyPublicId, key) case final row?)
            row: (key, value),
    };
    SeenPart partOf(RowKey key) => switch (key) {
          ElementKey(:final id) => SeenElement(id),
          LineupGroupKey(:final id) => SeenLineupGroup(id),
          _ => const SeenSettings(),
        };
    const notAsDrawn = 'not as drawn';
    final digests = <SeenPart, String>{};
    final storedLive = <RowKey>{};
    for (final row in [
      if (stored.settings case SettingsStored(:final row)) row,
      ...stored.elements,
      ...stored.lineupGroups,
    ]) {
      final live = contentSeenOf([row]).digests;
      if (live.isEmpty) continue;
      storedLive.add(row.key);
      final part = partOf(row.key);
      switch (drawn[row.key]) {
        case null when row is PageSettingsRow:
          digests[part] = live.values.single;
        case null:
          break;
        case (final key, final base):
          final now = storedEntityOf(strategyPublicId, key, row);
          digests[part] =
              sameStoredRow(base, now) ? live.values.single : notAsDrawn;
      }
    }
    for (final MapEntry(key: row, value: (_, base)) in drawn.entries) {
      if (!storedLive.contains(row) &&
          !base.deleted &&
          (row is ElementKey || row is LineupGroupKey)) {
        digests[partOf(row)] = notAsDrawn;
      }
    }
    return ContentSeen(digests);
  }

  (RemoteEditorSnapshot, String, Map<EntitySyncKey, NormalizedEntity>)?
      _lastRowsRead;

  Map<EntitySyncKey, NormalizedEntity> _rowsOf(
    RemoteEditorSnapshot read,
    String pageId,
  ) {
    if (_lastRowsRead case (final last, final page, final rows)
        when identical(last, read) && page == pageId) {
      return rows;
    }
    final rows = normalizedRemoteEntities(read, pageId);
    _lastRowsRead = (read, pageId, rows);
    return rows;
  }

  Map<EntitySyncKey, StoredPlace> Function() _placesTheStoreHolds(
    RemoteEditorSnapshot storeRead,
    String pageId,
  ) =>
      () => {
            for (final MapEntry(:key, value: row)
                in _rowsOf(storeRead, pageId).entries)
              if (key.kind == EntitySyncKeyKind.element && !row.deleted)
                if (row.sortIndex case final sortIndex?)
                  key: (kind: elementTypeOf(row.payload), sortIndex: sortIndex),
          };

  Map<EntitySyncKey, StoredPlace> Function() _placesThisPageKnows(
    String pageId,
    int? Function(EntitySyncKey key) drawnSortIndex,
  ) =>
      () => {
            for (final key in {
              ..._hydratedBaseByEntityKey.keys,
              ...state.overlayByEntityKey.keys,
              ..._drawnWorkByKey.keys,
            })
              if (key.pageId == pageId &&
                  key.kind == EntitySyncKeyKind.element &&
                  !(state.overlayByEntityKey[key]?.deletion ??
                      _hydratedBaseByEntityKey[key]?.deleted ??
                      false))
                if (drawnSortIndex(key) case final sortIndex?)
                  key: (
                    kind: elementTypeOf(
                        state.overlayByEntityKey[key]?.desiredPayload ??
                            _drawnWorkByKey[key]?.drawn.payload ??
                            _hydratedBaseByEntityKey[key]?.payload),
                    sortIndex: sortIndex,
                  ),
          };

  void restacked(String pageId, Iterable<String> elementIds) {
    for (final id in elementIds) {
      _restacks[EntitySyncKey.element(pageId, id)] = ++_restackStamp;
    }
  }

  Set<String> restackedOn(String pageId) => {
        for (final key in _restacks.keys)
          if (key.pageId == pageId) key.entityId!,
      };

  void takeStoreRow(RemoteEditorSnapshot drawn, EntitySyncKey key) {
    final pageId = key.pageId;
    if (pageId == null) return;
    _baseFromStore(key, normalizedRemoteEntities(drawn, pageId)[key]);
    _restacks.remove(key);
  }

  bool canvasStillSends(
    CanvasOf canvas,
    StoreEdit edit, {
    required RemoteEditorSnapshot storeRead,
  }) {
    final shown = normalizedLocalEntities(
      canvas.pageId,
      canvas,
      hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
      overlayKeys: () => const [],
      drawnWorkKeys: const [],
      knownSortIndex: (key) => _hydratedBaseByEntityKey[key]?.sortIndex,
      restackedKeys: _restackedKeys,
      storedPlaces: _placesTheStoreHolds(storeRead, canvas.pageId),
      heldDeletedKeys: _heldDeletedKeys,
      lineupGroupMemories: _lineupGroupMemories,
    )[edit.key];
    final sent = edit.after;
    return shown == null
        ? sent == null
        : sent != null && sameStoredRow(shown, sent);
  }

  void _retakeBase(
    String pageId,
    Map<EntitySyncKey, NormalizedEntity> local,
    RemoteEditorSnapshot drawnFrom,
  ) {
    final newest = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (newest == null ||
        identical(newest, drawnFrom) ||
        newest.header.publicId != drawnFrom.header.publicId ||
        newest.activePage?.page.publicId != pageId) {
      return;
    }
    final reads = ref.read(remoteEditorSnapshotProvider.notifier);
    final drawnLife = reads.storeReadOf(drawnFrom)?.strategyLife;
    if (drawnLife == null ||
        reads.storeReadOf(newest)?.strategyLife != drawnLife) {
      _sentInDoubt.removeWhere((key, _) => key.pageId == pageId);
      return;
    }
    final rows = _rowsOf(newest, pageId);
    int? lifeIn(RemoteEditorSnapshot snapshot, EntitySyncKey key) =>
        drawnLivesOf(
          newest.header.publicId,
          snapshot.activePage,
          {key: _hydratedBaseByEntityKey[key]},
        )
            .values
            .firstOrNull;
    for (final key in {
      ...local.keys,
      ..._hydratedBaseByEntityKey.keys.where((key) => key.pageId == pageId),
      ..._sentInDoubt.keys.where((key) => key.pageId == pageId),
    }) {
      final shown = local[key];
      final base = _hydratedBaseByEntityKey[key];
      final row = rows[key];
      if (_sentInDoubt[key] case final doubt?) {
        final resolved = resolvedDoubt(sent: doubt.sent, base: base, row: row);
        if (resolved == DoubtResolved.landed) {
          _baseFromStore(key, row);
          continue;
        }
        if (identical(reads.storeOfRead(newest), doubt.doubtedOn)) continue;
        _sentInDoubt.remove(key);
        if (resolved == DoubtResolved.changedSince) {
          final over = sameStoredRow(shown, doubt.sent) ? base : doubt.sent;
          if (over != null) {
            _hydratedBaseByEntityKey[key] = over.copyWith(mergeable: false);
          }
          continue;
        }
      }
      if (row == null || sameStoredRow(shown, base)) continue;
      if (base != null && row.revision < base.revision) continue;
      final lifeDrawn = lifeIn(drawnFrom, key);
      if (lifeDrawn != null && lifeDrawn != lifeIn(newest, key)) continue;
      if (sameStoredRow(shown, row) || sameStoredRow(base, row)) {
        _baseFromStore(key, row);
      }
    }
  }

  void storeInDoubt(StoreBatch batch, LibraryStore doubtedOn) {
    if (state.strategyPublicId != batch.strategyPublicId) return;
    for (final edit in batch.edits) {
      final before = _hydratedBaseByEntityKey[edit.key];
      if (!identical(before, batch.builtOn[edit.key])) continue;
      if (_sent(edit, before) case final sent?) {
        _sentInDoubt[edit.key] = (sent: sent, doubtedOn: doubtedOn);
      }
    }
  }

  void storeAnswered(StoreBatch batch, List<ChangeAnswer> answers) {
    if (state.strategyPublicId != batch.strategyPublicId) return;
    final byOp = {for (final answer in answers) answer.opId: answer};
    _forgetRestacksTheStoreTook(batch, byOp);
    for (final edit in batch.edits) {
      _sentInDoubt.remove(edit.key);
      final before = _hydratedBaseByEntityKey[edit.key];
      if (!identical(before, batch.builtOn[edit.key])) continue;
      NormalizedEntity? stored(Row? row) =>
          storedEntityOf(batch.strategyPublicId, edit.key, row);
      final base = switch (byOp[edit.op.opId]) {
        ChangeWritten(committed: Committed(:final change)) => _sentOver(
            edit,
            before,
            stored(writtenRowOf(
              change,
              rowKeyOf(batch.strategyPublicId, edit.key),
            )),
          ),
        ChangeAlreadyStored(stored: final row) => switch (stored(row)) {
            final store? when sameStoredRow(edit.after, store) => store,
            _ => _sent(edit, before),
          },
        ChangeHeldForUser() => _sent(edit, before),
        null => null,
      };
      if (base != null) _baseFromStore(edit.key, base);
    }
  }

  void _forgetRestacksTheStoreTook(
    StoreBatch batch,
    Map<String, ChangeAnswer> byOp,
  ) {
    for (final edit in batch.edits) {
      final taken = byOp[edit.op.opId] is ChangeWritten ||
          byOp[edit.op.opId] is ChangeAlreadyStored;
      if (taken && _restacks[edit.key] == batch.restacks[edit.key]) {
        _restacks.remove(edit.key);
      }
    }
  }

  static NormalizedEntity? _sent(StoreEdit edit, NormalizedEntity? before) =>
      switch ((edit.after, before)) {
        (final after?, final drawn?) => drawn.copyWith(
            payload: after.payload,
            sortIndex: after.sortIndex,
            deleted: false,
          ),
        (final after?, null) => after,
        (null, final drawn?) => drawn.copyWith(deleted: true),
        (null, null) => null,
      };

  static NormalizedEntity? _sentOver(
    StoreEdit edit,
    NormalizedEntity? before,
    NormalizedEntity? stored,
  ) {
    final sent = edit.after ?? before?.copyWith(deleted: true);
    if (stored == null || sent == null) return null;
    final base = NormalizedEntity(
      key: edit.key,
      overlayEntityType: sent.overlayEntityType,
      payload: sent.payload,
      sortIndex: sent.sortIndex,
      revision: stored.revision,
      deleted: sent.deleted,
    );
    return sameStoredRow(edit.after, stored)
        ? base
        : base.withClaimableRevision(
            before?.claimableRevision ?? stored.revision - 1,
          );
  }

  ActivePageProjectedState? projectPageState({
    required String strategyPublicId,
    required String pageId,
    Set<EntitySyncKey> excludedOverlays = const {},
  }) {
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (snapshot == null ||
        snapshot.header.publicId != strategyPublicId ||
        snapshot.activePage?.page.publicId != pageId) {
      return null;
    }

    final page = remotePageById(snapshot: snapshot, pageId: pageId);
    if (page == null) {
      return null;
    }

    final remoteElements = {
      for (final element in (snapshot.elementsByPage[page.publicId] ??
          const <RemoteElement>[]))
        if (!element.deleted)
          EntitySyncKey.element(page.publicId, element.publicId):
              ProjectedPageElement(
            publicId: element.publicId,
            elementType: element.elementType,
            payload: element.payload,
            sortIndex: element.sortIndex,
          ),
    };
    final remoteLineups = {
      for (final lineup
          in (snapshot.lineupsByPage[page.publicId] ?? const <RemoteLineup>[]))
        if (!lineup.deleted)
          EntitySyncKey.lineup(page.publicId, lineup.publicId):
              ProjectedPageLineup(
            publicId: lineup.publicId,
            payload: lineup.payload,
            sortIndex: lineup.sortIndex,
          ),
    };

    var projectedSettingsPayload = snapshot.activePage?.content.settings;
    var projectedIsAttack = page.isAttack;

    final drawnWork = _drawQueuedWork(
      snapshot,
      page.publicId,
      excluded: excludedOverlays,
    );
    _projectedWork = (
      pageId: page.publicId,
      page: snapshot.activePage,
      work: drawnWork,
    );
    for (final MapEntry(:key, value: work) in drawnWork.entries) {
      final drawn = work.drawn;
      switch (drawn.overlayEntityType) {
        case ActivePageOverlayEntityType.pageDescriptor:
          final isAttack = decodeObject(drawn.payload)['isAttack'];
          if (isAttack is bool) projectedIsAttack = isAttack;
        case ActivePageOverlayEntityType.pageContent:
          projectedSettingsPayload = cloudObjectPayloadOrNull(
              decodeObject(drawn.payload)['settings']);
        case ActivePageOverlayEntityType.element:
          final elementType = elementTypeOf(drawn.payload);
          if (drawn.deleted || elementType == null) {
            remoteElements.remove(key);
          } else {
            remoteElements[key] = ProjectedPageElement(
              publicId: key.entityId!,
              elementType: elementType,
              payload: Map<String, dynamic>.from(drawn.payload as Map),
              sortIndex: drawn.sortIndex ?? 0,
            );
          }
        case ActivePageOverlayEntityType.lineup:
          if (drawn.deleted) {
            remoteLineups.remove(key);
          } else {
            remoteLineups[key] = ProjectedPageLineup(
              publicId: key.entityId!,
              payload: Map<String, dynamic>.from(drawn.payload as Map),
              sortIndex: drawn.sortIndex ?? 0,
            );
          }
      }
    }

    final received = normalizedRemoteEntities(snapshot, page.publicId);
    final pageOverlays = state.overlayByEntityKey.entries.where(
      (entry) =>
          entry.key.pageId == page.publicId &&
          !excludedOverlays.contains(entry.key),
    );
    for (final entry in pageOverlays) {
      final overlay = entry.value;
      switch (overlay.entityType) {
        case ActivePageOverlayEntityType.pageDescriptor:
          if (overlay.desiredPayload == null) {
            continue;
          }
          final decoded = decodeObject(overlay.desiredPayload!);
          final isAttack = decoded['isAttack'];
          if (isAttack is bool) {
            projectedIsAttack = isAttack;
          }
          continue;
        case ActivePageOverlayEntityType.pageContent:
          if (overlay.desiredPayload != null) {
            final decoded = decodeObject(overlay.desiredPayload!);
            projectedSettingsPayload =
                cloudObjectPayloadOrNull(decoded['settings']);
          }
          continue;
        case ActivePageOverlayEntityType.element:
          if (overlay.deletion) {
            remoteElements.remove(entry.key);
            continue;
          }
          final elementId = entry.key.entityId;
          if (elementId == null || overlay.desiredPayload == null) {
            continue;
          }
          final elementType = elementTypeOf(overlay.desiredPayload);
          if (elementType == null) {
            _debugLog(
              'projected.skip_overlay ${entry.key} reason=missing_element_type',
            );
            continue;
          }
          remoteElements[entry.key] = ProjectedPageElement(
            publicId: elementId,
            elementType: elementType,
            payload: Map<String, dynamic>.from(overlay.desiredPayload! as Map),
            sortIndex: overlay.desiredSortIndex ?? 0,
          );
          continue;
        case ActivePageOverlayEntityType.lineup:
          if (overlay.deletion) {
            remoteLineups.remove(entry.key);
            continue;
          }
          final lineupId = entry.key.entityId;
          if (lineupId == null || overlay.desiredPayload == null) {
            continue;
          }
          final willHold = _lineupAsServerWillHold(
            entry.key,
            received[entry.key],
            mapData: snapshot.header.mapData,
          );
          remoteLineups[entry.key] = ProjectedPageLineup(
            publicId: lineupId,
            payload: _inOrderOf(
              Map<String, dynamic>.from(overlay.desiredPayload! as Map),
              willHold?.payload,
            ),
            sortIndex: overlay.desiredSortIndex ?? 0,
          );
          continue;
      }
    }

    _debugLog(
      'projected.rehydrate page=${page.publicId} '
      'overlays=${pageOverlays.length} outbox=${drawnWork.length}',
    );

    return ActivePageProjectedState(
      pageId: page.publicId,
      pageName: page.name,
      drawsQueuedWork: drawnWork.isNotEmpty,
      isAttack: projectedIsAttack,
      settingsPayload: projectedSettingsPayload,
      elements: remoteElements.values.toList(growable: false)
        ..sortBySortIndex((item) => item.sortIndex),
      lineups: remoteLineups.values.toList(growable: false)
        ..sortBySortIndex((item) => item.sortIndex),
    );
  }

  /// The outbox's work for [pageId] to draw on top of [snapshot]'s version
  /// of it, by entity: what each entity looks like once its waiting work
  /// lands, queued, sent, paused or refused alike, its newer change behind
  /// the one sent included. A patch merged by field draws only the fields it
  /// names, over the server's version as it is now. Work the canvas already
  /// holds as its own (in its overlays, or queued from its edits) is left
  /// to the canvas, as is work the user chose to discard ([excluded]).
  Map<EntitySyncKey, _DrawnWork> _drawQueuedWork(
    RemoteEditorSnapshot snapshot,
    String pageId, {
    required Set<EntitySyncKey> excluded,
  }) {
    final queue = ref.read(strategyOpQueueProvider);
    final queueNotifier = ref.read(strategyOpQueueProvider.notifier);
    final remote = normalizedRemoteEntities(snapshot, pageId);
    final mapData = snapshot.header.mapData;
    final work = <EntitySyncKey, _DrawnWork>{};
    final noLongerFits =
        <EntitySyncKey, ({String opId, int? serverRevision})>{};
    final keys = {
      for (final intents in [
        queue.queuedByEntityKey,
        queue.inFlightByEntityKey,
        queue.pausedByEntityKey,
        queue.attentionByEntityKey,
      ])
        ...intents.keys.where((key) => key.pageId == pageId),
      for (final MapEntry(:key, :value) in _drawnWorkByKey.entries)
        if (key.pageId == pageId && value.landedAt != null) key,
    };
    for (final key in keys) {
      if (excluded.contains(key) ||
          _remoteAdoptionPending.contains(key) ||
          state.overlayByEntityKey.containsKey(key)) {
        continue;
      }
      final waiting = queue.inFlightByEntityKey[key]?.pending ??
          queue.queuedByEntityKey[key]?.pending ??
          queue.pausedByEntityKey[key]?.pending ??
          queue.attentionByEntityKey[key]?.pending;
      if (waiting == null) {
        // Work drawn here that has landed stays until a read at or past
        // the revision it landed at shows it.
        final landed = _drawnWorkByKey[key]!;
        final row = remote[key];
        final shown = landed.drawn.deleted
            ? row == null || row.revision >= landed.landedAt!
            : row != null && row.revision >= landed.landedAt!;
        if (!shown) work[key] = landed;
        continue;
      }
      final head = waiting.op;
      final ops = [
        head,
        if (queue.successorByEntityKey[key]?.pending.op case final next?) next,
      ];
      if (!_drawnWorkByKey.containsKey(key) &&
          ops.every((op) => queueNotifier.isCanvasWork(op.opId))) {
        continue;
      }
      if (ops.any(isRetiredCloudLineupOp)) continue;
      final over = remote[key];
      _DrawnWork? drawnFrom(Iterable<StrategyOp> ops) =>
          _drawnOver(key, ops, over, mapData: mapData);

      final drawn = drawnFrom(ops);
      if (drawn == null) continue;
      if (drawable(drawn.drawn)) {
        work[key] = drawn;
        continue;
      }
      // Merged field by field onto the server's version it can't be read
      // (a teammate removed what it relies on, say a lineup's landing).
      // Drawing must never leave the page unable to open, nor hide the
      // work: it is drawn as the user had it, whole, and waits in
      // attention, where Keep mine saves that version over the server's
      // and Use cloud drops it. Edits made on top of it are whole too, so
      // they keep it. An element that can't be read even so is kept unshown.
      final whole = drawnFrom([for (final op in ops) op.withMerge(null)]);
      if (whole != null &&
          !drawable(whole.drawn) &&
          whole.drawn.overlayEntityType ==
              ActivePageOverlayEntityType.element) {
        work[key] = whole;
        continue;
      }
      noLongerFits[key] = (opId: head.opId, serverRevision: over?.revision);
      if (whole != null && drawable(whole.drawn)) work[key] = whole;
    }
    if (noLongerFits.isNotEmpty) {
      unawaited(queueNotifier.holdWorkThatNoLongerFits(noLongerFits));
    }
    return work;
  }

  _DrawnWork? _drawnOver(
    EntitySyncKey key,
    Iterable<StrategyOp> ops,
    NormalizedEntity? over, {
    required String mapData,
  }) {
    var onto = over;
    NormalizedEntity? base;
    final layers = <({String opId, NormalizedEntity entity})>[];
    for (final op in ops) {
      final drawn = _drawQueuedOp(key, op, onto, mapData: mapData);
      if (drawn == null) return null;
      layers.add((opId: op.opId, entity: drawn.entity));
      base = drawn.base;
      onto = drawn.entity;
    }
    return _DrawnWork(over: over, layers: layers, base: base);
  }

  NormalizedEntity? _lineupAsServerWillHold(
    EntitySyncKey key,
    NormalizedEntity? row, {
    required String mapData,
  }) {
    final queue = ref.read(strategyOpQueueProvider);
    if (queue.attentionByEntityKey.containsKey(key)) return null;
    final landed = <StrategyOp>[
      for (final landed
          in _landedLineupOps[key] ?? const <({int revision, StrategyOp op})>[])
        if (row == null || landed.revision > row.revision) landed.op,
    ];
    if (row != null && landed.isEmpty) _landedLineupOps.remove(key);
    final inFlight = queue.inFlightByEntityKey[key]?.pending.op;
    final next = (queue.successorByEntityKey[key] ??
            queue.queuedByEntityKey[key] ??
            queue.pausedByEntityKey[key])
        ?.pending
        .op;
    final sent = _sentLineupOps[key] ??= {};
    if (!queue.isFlushing) sent.clear();
    if (inFlight != null) sent[inFlight.opId] = inFlight;
    final waitingIds = {inFlight?.opId, next?.opId};
    final unanswered = [
      for (final op in sent.values)
        if (!waitingIds.contains(op.opId)) op,
    ];
    final waiting = <StrategyOp>[
      ...landed,
      ...unanswered,
      if (inFlight != null) inFlight,
      if (next != null && next.opId != inFlight?.opId) next,
    ];
    if (waiting.isEmpty) return row;
    return _drawnOver(key, waiting, row, mapData: mapData)?.drawn;
  }

  static Map<String, dynamic> _inOrderOf(
    Map<String, dynamic> payload,
    Object? order,
  ) {
    if (order == null) return payload;
    final orderData = cloudPayloadData(order);
    final data = Map<String, dynamic>.from(cloudPayloadData(payload));
    for (final collection in const ['origins', 'landings', 'links']) {
      final place = <Object?, int>{};
      for (final (index, item)
          in (orderData[collection] as List? ?? const []).indexed) {
        if (item is Map) place.putIfAbsent(item['id'], () => index);
      }
      final items = [...data[collection] as List? ?? const []];
      final placed = [
        for (final item in items)
          if (item is Map && place.containsKey(item['id'])) item,
      ]..sort((a, b) => place[a['id']]!.compareTo(place[b['id']]!));
      data[collection] = [
        ...placed,
        for (final item in items)
          if (item is! Map || !place.containsKey(item['id'])) item,
      ];
    }
    return {...payload, 'data': data};
  }

  LineUpGraph? lineupsAsServerWillHold(String pageId, LineUpGraph editor) {
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (state.hydratedPageId != pageId ||
        snapshot == null ||
        snapshot.activePage?.page.publicId != pageId) {
      return null;
    }
    final mapData = snapshot.header.mapData;
    final queue = ref.read(strategyOpQueueProvider);
    final received = normalizedRemoteEntities(snapshot, pageId);
    final serverOrder = {
      for (final (index, row)
          in (snapshot.lineupsByPage[pageId] ?? const <RemoteLineup>[]).indexed)
        EntitySyncKey.lineup(pageId, row.publicId): index,
    };
    bool onPage(EntitySyncKey key) =>
        key.pageId == pageId && key.kind == EntitySyncKeyKind.lineup;
    final keys = {
      ...received.keys.where(onPage),
      for (final intents in [
        queue.inFlightByEntityKey,
        queue.queuedByEntityKey,
        queue.successorByEntityKey,
        queue.pausedByEntityKey,
        queue.attentionByEntityKey,
      ])
        ...intents.keys.where(onPage),
      ..._landedLineupOps.keys.where(onPage),
    };

    final rows = <({
      String id,
      List<String>? items,
      int sortIndex,
      int serverIndex,
    })>[];
    for (final key in keys) {
      final row = received[key];
      final projected = _lineupAsServerWillHold(key, row, mapData: mapData);
      if (projected?.deleted ?? false) continue;
      rows.add((
        id: key.entityId!,
        items: projected == null
            ? null
            : [
                for (final collection in const ['origins', 'landings', 'links'])
                  for (final item
                      in cloudPayloadData(projected.payload)[collection]
                              as List? ??
                          const [])
                    if (item is Map && item['id'] is String)
                      '$collection/${item['id']}',
              ],
        sortIndex: projected?.sortIndex ?? row?.sortIndex ?? 1 << 30,
        serverIndex: serverOrder[key] ?? 1 << 30,
      ));
    }
    final made = {for (final (index, row) in rows.indexed) row.id: index};
    rows.sort((a, b) => a.sortIndex != b.sortIndex
        ? a.sortIndex.compareTo(b.sortIndex)
        : a.serverIndex != b.serverIndex
            ? a.serverIndex.compareTo(b.serverIndex)
            : made[a.id]!.compareTo(made[b.id]!));

    final groupOf = _lineupGroupMemories.lineupGroupOfByPage[pageId] ??
        const <String, String>{};
    String? groupOfLink(LineUpLink link) =>
        groupOf[link.id] ?? groupOf[link.originId] ?? groupOf[link.landingId];
    final editorItems = <String, List<String>>{};
    final linkGroups = {
      for (final link in editor.links)
        if (groupOfLink(link) case final group?) link.id: group,
    };
    for (final link in editor.links) {
      final group = linkGroups[link.id];
      if (group == null) continue;
      editorItems.putIfAbsent(group, () => []).add('links/${link.id}');
    }
    for (final origin in editor.origins) {
      final group = groupOf[origin.id] ??
          editor.links
              .where((link) => link.originId == origin.id)
              .map((link) => linkGroups[link.id])
              .nonNulls
              .firstOrNull;
      if (group != null) {
        editorItems.putIfAbsent(group, () => []).add('origins/${origin.id}');
      }
    }
    for (final landing in editor.landings) {
      final group = groupOf[landing.id] ??
          editor.links
              .where((link) => link.landingId == landing.id)
              .map((link) => linkGroups[link.id])
              .nonNulls
              .firstOrNull;
      if (group != null) {
        editorItems.putIfAbsent(group, () => []).add('landings/${landing.id}');
      }
    }
    final order = <String>[
      for (final row in rows) ...[
        ...?row.items,
        ...?editorItems[row.id],
      ],
    ];
    List<T> ordered<T>(
        List<T> items, String collection, String Function(T) id) {
      final place = <String, int>{};
      for (final (index, item) in order.indexed) {
        place.putIfAbsent(item, () => index);
      }
      final placed = [
        for (final item in items)
          if (place.containsKey('$collection/${id(item)}')) item,
      ]..sort((a, b) => place['$collection/${id(a)}']!
          .compareTo(place['$collection/${id(b)}']!));
      return [
        ...placed,
        for (final item in items)
          if (!place.containsKey('$collection/${id(item)}')) item,
      ];
    }

    return LineUpGraph(
      origins: ordered(editor.origins, 'origins', (origin) => origin.id),
      landings: ordered(editor.landings, 'landings', (landing) => landing.id),
      links: ordered(editor.links, 'links', (link) => link.id),
    );
  }

  /// [op] drawn over [onto] (the entity as the server, or the op before it,
  /// has it): the entity once [op] lands, and the version [op] was made
  /// against, which an edit of what is drawn is checked against. Null for
  /// work that draws nothing on the page. Element payloads it writes are
  /// read as server rows are, on the strategy's map [mapData] (see
  /// upgradeCloudPayload): an older build may have queued them.
  ({NormalizedEntity entity, NormalizedEntity? base})? _drawQueuedOp(
    EntitySyncKey key,
    StrategyOp op,
    NormalizedEntity? onto, {
    required String mapData,
  }) {
    final live = onto == null || onto.deleted ? null : onto;
    final type = key.overlayType;
    if (type == null) return null;
    final map = Maps.mapNames.entries
        .where((entry) => entry.value == mapData)
        .firstOrNull
        ?.key;
    CloudPayload asRead(CloudPayload payload) =>
        map == null || key.kind != EntitySyncKeyKind.element
            ? payload
            : upgradeCloudPayload(payload, map);
    NormalizedEntity entity(Object payload, int? sortIndex) =>
        NormalizedEntity(
          key: key,
          overlayEntityType: type,
          payload: payload,
          sortIndex: sortIndex,
          revision: onto?.revision ?? 0,
          deleted: false,
        );
    switch (op) {
      case PagePatchOp(:final payload, :final expectedPageRevision):
        final isAttack = payload['isAttack'];
        // A rename: the page name is not drawn from here.
        if (live == null || isAttack is! bool) return null;
        return (
          entity: live.copyWith(payload: <String, dynamic>{
            ...decodeObject(live.payload),
            'isAttack': isAttack,
          }),
          base: live.copyWith(revision: expectedPageRevision, mergeable: false),
        );
      case PageContentPatchOp(
          :final settings,
          :final expectedPageContentRevision
        ):
        if (live == null) return null;
        return (
          entity: live.copyWith(payload: <String, dynamic>{
            'settings': settings,
          }),
          base: live.copyWith(
            revision: expectedPageContentRevision,
            mergeable: false,
          ),
        );
      case ElementAddOp(:final payload, :final sortIndex) ||
            LineupAddOp(:final payload, :final sortIndex):
        return (entity: entity(asRead(payload), sortIndex), base: onto);
      case ElementPatchOp() || LineupPatchOp():
        final sent = op.payload;
        final written =
            sent == null ? live?.payload : asRead(cloudObjectPayload(sent));
        final expected = op.expectedRevision!;
        if (written == null) return null;
        final lineup = op is LineupPatchOp;
        final merge = op.merge;
        if (merge != null) {
          // Over a row the server no longer has (the patch will be refused
          // as deleted), the user's version as they have it.
          final merged = live == null
              ? written
              : mergedPayload(live.payload, written, merge, lineup: lineup);
          final drawnOver = live ?? entity(written, op.sortIndex);
          final baseOfFields =
              payloadAtMergeBase(drawnOver.payload, merge, lineup: lineup);
          if (merged != null && baseOfFields != null) {
            final moves = merge.fields.contains(placeMergeField);
            final basePlace = merge.base?[placeMergeField];
            return (
              entity: drawnOver.copyWith(
                payload: merged,
                sortIndex: moves || live == null
                    ? op.sortIndex ?? drawnOver.sortIndex
                    : drawnOver.sortIndex,
              ),
              base: drawnOver.copyWith(
                payload: baseOfFields,
                sortIndex:
                    moves && basePlace is int ? basePlace : drawnOver.sortIndex,
                revision: expected,
                deleted: false,
              ),
            );
          }
        }
        // A whole write: the item as the user has it, and every edit of
        // it after this one whole too, claiming the revision this one did.
        final whole = entity(written, op.sortIndex ?? live?.sortIndex ?? 0);
        return (
          entity: whole,
          base: (live ?? whole).copyWith(
            revision: expected,
            deleted: false,
            mergeable: false,
          ),
        );
      case ElementReorderOp(:final sortIndex) ||
            LineupReorderOp(:final sortIndex):
        if (live == null) return null;
        return (
          entity: live.copyWith(sortIndex: sortIndex),
          base: live.copyWith(revision: op.expectedRevision, mergeable: false),
        );
      case ElementDeleteOp() || LineupDeleteOp():
        if (live == null) return null;
        return (
          entity: live.copyWith(deleted: true),
          base: live.copyWith(revision: op.expectedRevision, mergeable: false),
        );
      default:
        return null;
    }
  }

  bool _overlayMatchesRemote(
    ActivePageOverlayEntry overlay,
    NormalizedEntity? remote,
  ) {
    if (overlay.deletion) {
      return remote == null || remote.deleted;
    }
    if (remote == null || remote.deleted) {
      return false;
    }
    return payloadsEquivalent(overlay.desiredPayload, remote.payload) &&
        overlay.desiredSortIndex == remote.sortIndex;
  }

  /// Whether the canvas, though it matches the server, still has a change
  /// to write: the newest one waiting for [key] writes something else, and
  /// would undo it on landing. That includes one waiting behind another
  /// being sent.
  bool _needsSuccessor({
    required String pageId,
    required EntitySyncKey key,
    required ActivePageOverlayEntry overlay,
    required StrategyOpQueueState queueState,
  }) {
    final waiting = queueState.successorByEntityKey[key]?.pending.op ??
        queueState.inFlightByEntityKey[key]?.pending.op ??
        queueState.queuedByEntityKey[key]?.pending.op;
    if (waiting == null) return false;
    final desired = strategyOpFromOverlay(
      pageId: pageId,
      overlay: overlay,
      hydratedBaseByEntityKey: _hydratedBaseByEntityKey,
    );
    return desired != null && !opsEquivalent(waiting, desired);
  }

  void _debugLog(String message) {
    assert(() {
      log(message, name: 'active_page_live_sync');
      return true;
    }());
  }
}

/// Outbox work for one entity that the canvas drew over the server's
/// version of it ([over], null when the server has none): what the entity
/// looks like once each op lands ([layers], the op sent first, then the one
/// queued behind it), and [base], the version the newest op was made
/// against.
class _DrawnWork {
  const _DrawnWork({
    required this.over,
    required this.layers,
    required this.base,
    this.landedAt,
  });

  final NormalizedEntity? over;
  final List<({String opId, NormalizedEntity entity})> layers;
  final NormalizedEntity? base;

  /// Set once the last of the work has landed: the revision it landed at.
  /// It stays drawn until a server read at or past that revision shows it,
  /// so an older answer arriving late can't take it off the page.
  final int? landedAt;

  NormalizedEntity get drawn => layers.last.entity;
}
