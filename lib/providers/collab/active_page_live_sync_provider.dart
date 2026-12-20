
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        ChangeAlreadyStored,
        ChangeAnswer,
        ChangeHeldForUser,
        ChangeLeftToServer,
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
  });

  final String? strategyPublicId;
  final String? activePageId;
  final String? hydratedPageId;
  final Set<EntitySyncKey> hydratedEntityKeys;
  final Map<EntitySyncKey, int> remoteBaseRevisionByEntity;

  ActivePageLiveSyncState copyWith({
    String? strategyPublicId,
    String? activePageId,
    bool clearActivePageId = false,
    String? hydratedPageId,
    bool clearHydratedPage = false,
    Set<EntitySyncKey>? hydratedEntityKeys,
    Map<EntitySyncKey, int>? remoteBaseRevisionByEntity,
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

  /// Elements the player brought to the front of their canvas list since the
  /// page was last hydrated, as each local edit made it.
  final Set<EntitySyncKey> _restackedKeys = {};

  /// Items the user holds that the server deleted: still on screen until the
  /// hold ends, but no longer ordered against anything on the server.
  final Set<EntitySyncKey> _heldDeletedKeys = {};

  late final _lineupGroupMemories = LineupGroupMemories(
    () => ref.read(lineupGroupMemoryRevisionProvider.notifier).state++,
  );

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

  String? lineupGroupOf(String pageId, String itemId) =>
      _lineupGroupMemories.lineupGroupOf(pageId, itemId);

  LineupGroupMemory lineupGroupMemory(String pageId) =>
      _lineupGroupMemories.lineupGroupMemory(
        pageId,
        snapshot: ref.read(remoteEditorSnapshotProvider).valueOrNull,
        hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
        knownSortIndex: _knownSortIndex,
      );

  int? _knownSortIndex(EntitySyncKey key) =>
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
    _restackedKeys.clear();
    _lastRowsRead = null;
    _heldDeletedKeys.clear();
    _drawnFrom.clear();
    _sentInDoubt.clear();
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
  bool drawnFromSame(
    String strategyPublicId,
    String pageId,
    RemoteEditorSnapshot snapshot,
  ) {
    if (state.hydratedPageId != pageId ||
        sentInDoubtOn(pageId) ||
        snapshot.header.publicId != strategyPublicId ||
        snapshot.activePage?.page.publicId != pageId) {
      return false;
    }
    _drawnFrom[pageId] = snapshot;
    return true;
  }

  void markPageHydrated({
    required String strategyPublicId,
    required String pageId,
    required RemoteEditorSnapshot snapshot,
    Set<EntitySyncKey> keepBaseFor = const {},
  }) {
    setContext(strategyPublicId: strategyPublicId, activePageId: pageId);
    final matchesPage = snapshot.header.publicId == strategyPublicId &&
        snapshot.activePage?.page.publicId == pageId;
    if (matchesPage) {
      _drawnFrom[pageId] = snapshot;
    } else {
      _drawnFrom.remove(pageId);
    }
    final remoteEntities = {
      if (matchesPage)
        ...normalizedRemoteEntities(snapshot, pageId),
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
      if (remote != null && remote.revision < base.revision) {
        remoteEntities[key] = base;
      }
    }
    _hydratedBaseByEntityKey.removeWhere((key, _) => key.pageId == pageId);
    _hydratedBaseByEntityKey.addAll(remoteEntities);
    _sentInDoubt.removeWhere(
        (key, _) => key.pageId == pageId && !keepBaseFor.contains(key));
    final remoteRevisions = Map<EntitySyncKey, int>.from(
      state.remoteBaseRevisionByEntity,
    )..removeWhere((key, _) => key.pageId == pageId);
    for (final entry in remoteEntities.entries) {
      remoteRevisions[entry.key] = entry.value.revision;
    }
    final canvas = canvasAsDrawn(ref, strategyPublicId, pageId);
    _restackedKeys.removeWhere((key) => key.pageId == pageId);
    state = state.copyWith(
      hydratedPageId: pageId,
      hydratedEntityKeys: normalizedLocalEntities(
        pageId,
        canvas,
        hydratedBaseKeys: _hydratedBaseByEntityKey.keys,
        knownSortIndex: _knownSortIndex,
        restackedKeys: _restackedKeys,
        storedPlaces: _placesThisPageKnows(pageId, _knownSortIndex),
        heldDeletedKeys: _heldDeletedKeys,
        lineupGroupMemories: _lineupGroupMemories,
        elementPayloads: false,
      ).keys.toSet(),
      remoteBaseRevisionByEntity: remoteRevisions,
    );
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
    final keys = {
      ...remote.keys,
      ..._hydratedBaseByEntityKey.keys.where((key) => key.pageId == pageId),
    };
    return {
      for (final key in keys)
        if (!_sameLiveEntity(
          live(remote[key]),
          live(_hydratedBaseByEntityKey[key]),
        ))
          key,
    };
  }

  bool _sameLiveEntity(NormalizedEntity? a, NormalizedEntity? b) =>
      a == null ? b == null : b != null && sameStoredRow(a, b);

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
            for (final MapEntry(:key, value: base)
                in _hydratedBaseByEntityKey.entries)
              if (key.pageId == pageId &&
                  key.kind == EntitySyncKeyKind.element &&
                  !base.deleted)
                if (drawnSortIndex(key) case final sortIndex?)
                  key: (kind: elementTypeOf(base.payload), sortIndex: sortIndex),
          };

  void restacked(String pageId, Iterable<String> elementIds) =>
      _restackedKeys.addAll([
        for (final id in elementIds) EntitySyncKey.element(pageId, id),
      ]);

  Set<String> restackedOn(String pageId) => {
        for (final key in _restackedKeys)
          if (key.pageId == pageId) key.entityId!,
      };

  void takeStoreRow(RemoteEditorSnapshot drawn, EntitySyncKey key) {
    final pageId = key.pageId;
    if (pageId == null) return;
    _baseFromStore(key, normalizedRemoteEntities(drawn, pageId)[key]);
    _restackedKeys.remove(key);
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
        ChangeHeldForUser() || ChangeLeftToServer() => _sent(edit, before),
        null => null,
      };
      if (base != null) _baseFromStore(edit.key, base);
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

}
