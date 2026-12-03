import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/store_reads.dart' show StoreReadRole;
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_strategy_parts.dart';
import 'package:icarus/strategy/strategy_part_marks.dart';
import 'package:icarus_library/icarus_library.dart' as store
    show
        ChangeAlreadyStored,
        ChangeHeldForUser,
        ChangeWritten,
        LeaseEnded,
        MadeChecked,
        OpRefusal,
        StoreClosed,
        StoreStopped,
        StrategyOp;
import 'package:icarus_library/icarus_library.dart'
    show
        Account,
        AnsweredBatch,
        CloudStrategy,
        Found,
        CommitRefusal,
        LibraryStore,
        NotSaved,
        NothingToSave,
        Refused,
        RoleKnown,
        RoleUnknown,
        SaveInDoubt,
        Saved,
        SignedInAs,
        StoreChange,
        StrategyContent;
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/cloud_page_rows.dart' show StoreEdit;
import 'package:meta/meta.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/strategy_capabilities.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/cloud_element_decoding.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/strategy/strategy_page_models.dart';

sealed class PageHandover {
  const PageHandover();
}

final class SavedToLibrary extends PageHandover {
  const SavedToLibrary(this.canvas);

  final CanvasOf canvas;
}

final class QueuedForServer extends PageHandover {
  const QueuedForServer();
}

final class NothingToHandOver extends PageHandover {
  const NothingToHandOver();
}

final class NothingShown extends PageHandover {
  const NothingShown();
}

final class HeldOnCanvas extends PageHandover {
  const HeldOnCanvas(this.reason);

  final HeldReason reason;
}

enum HeldReason {
  strategyMissing,
  pageMissing,
  libraryWriteFailed,
  noServerRead,
  outboxWriteFailed,
  noAccount,
  storeRefused,
  saveInDoubt,
}

StoreCommitFace faceOfHeldCanvas(HeldReason reason) => switch (reason) {
      HeldReason.saveInDoubt => const SaveInDoubtFace(),
      HeldReason.strategyMissing => const StrategyGoneFace(),
      HeldReason.noAccount => const OtherAccountFace(),
      HeldReason.pageMissing ||
      HeldReason.libraryWriteFailed ||
      HeldReason.noServerRead ||
      HeldReason.outboxWriteFailed ||
      HeldReason.storeRefused =>
        const NotSavedHereFace(),
    };

PageHandover _settled(PageHandover handover, {required bool anythingUnsaved}) =>
    (handover is HeldOnCanvas || handover is NothingShown) && !anythingUnsaved
        ? const NothingToHandOver()
        : handover;

bool _anythingUnsaved(Ref ref) =>
    ref.read(strategySaveStateProvider).isDirty ||
    ref.read(textDraftProvider).isNotEmpty;

sealed class OpenOwnership {
  const OpenOwnership();
}

final class StoreOwned extends OpenOwnership {
  const StoreOwned(this.strategyId, this.store, this.reader);

  final String strategyId;
  final LibraryStore store;
  final Account reader;
}

final class NotStoreOwned extends OpenOwnership {
  const NotStoreOwned(this.strategyId, this.reason);

  final String strategyId;
  final NotOwnedReason reason;
}

enum NotOwnedReason {
  draining,
  storeNotReady,
  notOnThisDevice,
  linkView,
  cannotEdit,
}

sealed class RoleHeard {
  const RoleHeard();
}

final class RoleOf extends RoleHeard {
  const RoleOf(this.role);

  final String? role;
}

final class NotKeptHere extends RoleHeard {
  const NotKeptHere();
}

final storeEditNoticeProvider = Provider<void Function(StoreCommitFace face)>(
  (ref) => (face) {
    try {
      Settings.showToast(
        message: face.words(ref.read(l10nProvider)),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } catch (_) {}
  },
);


final storeOwnedProvider = NotifierProvider<StoreOwnership, StoreOwned?>(
  StoreOwnership.new,
);

final storeNotOwnedProvider = StateProvider<NotStoreOwned?>((ref) => null);

final viewOnlyBecauseProvider = Provider<NotOwnedReason?>((ref) {
  if (ref.watch(oldPathTakesEditsProvider)) return null;
  final open = ref.watch(strategyProvider.select(
      (open) => open.source == StrategySource.cloud ? open.strategyId : null));
  return switch (ref.watch(storeNotOwnedProvider)) {
    NotStoreOwned(:final strategyId, :final reason)
        when strategyId == open && reason != NotOwnedReason.cannotEdit =>
      reason,
    _ => null,
  };
});

bool storeOwns(StoreOwned? owned, String? strategyId) =>
    strategyId != null && owned?.strategyId == strategyId;

final storeOwnedOpenProvider = Provider<bool>(
  (ref) => storeOwns(
    ref.watch(storeOwnedProvider),
    ref.watch(strategyProvider.select((open) =>
        open.source == StrategySource.cloud ? open.strategyId : null)),
  ),
);

class StoreOwnership extends Notifier<StoreOwned?> {
  StreamSubscription<StoreChange>? _aheadOfServer;
  Future<void> _turn = Future<void>.value();
  Type? _told;
  final _retried = <EntitySyncKey>{};

  Future<T> inTurn<T>(Future<T> Function() task) {
    final run = _turn.then((_) => task());
    _turn = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> turnsDone() => _turn;

  List<String> get handoverReports => List.unmodifiable(_handoverReports);
  final List<String> _handoverReports = [];

  bool firstTold(StoreCommitFace face) {
    if (_told == face.runtimeType) return false;
    _told = face.runtimeType;
    return true;
  }

  void storeHoldsCanvas() {
    _told = null;
    _retried.clear();
  }

  bool firstRefusal(EntitySyncKey change) => _retried.add(change);

  PartMarks get partMarks => _partMarks;
  PartMarks _partMarks = const PartMarks();

  void picked(StrategyPart part) => _partMarks = _partMarks.picked(part);

  void markParts(PartMarks Function(PartMarks marks) change) =>
      _partMarks = change(_partMarks);

  void undone(EntitySyncKey change) => _retried.remove(change);

  @override
  StoreOwned? build() {
    ref.onDispose(() => _aheadOfServer?.cancel());
    return null;
  }

  Future<RoleHeard> savedRoleOf(String strategyId) async {
    final sender = ref.read(cloudSenderProvider);
    final subject = ref.read(authProvider).user?.id;
    if (sender == null || subject == null) return const NotKeptHere();
    final reader = Account(subject);
    return switch (await sender.store.store.readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => switch (
            cloud.roleOf(reader)) {
          RoleKnown(:final role) when cloud.editsAs(reader) || !role.edits =>
            RoleOf(role.name),
          RoleKnown() || RoleUnknown() => const NotKeptHere(),
        },
      _ => const NotKeptHere(),
    };
  }

  OpenOwnership decide(String strategyId, {required RoleHeard heard}) {
    release();
    final sender = ref.read(cloudSenderProvider);
    final subject = ref.read(authProvider).user?.id;
    if (subject == null) {
      return _notOwned(strategyId, NotOwnedReason.cannotEdit);
    }
    if (heard case RoleOf(:final role)
        when StoreReadRole.of(role)?.edits != true) {
      return _notOwned(strategyId, NotOwnedReason.cannotEdit);
    }
    if (ref.read(shareLinkViewProvider)?.strategyPublicId == strategyId) {
      return _notOwned(strategyId, NotOwnedReason.linkView);
    }
    if (ref
        .read(strategyOpQueueProvider.notifier)
        .holdsWorkFor(strategyId, accountId: subject)) {
      return _notOwned(strategyId, NotOwnedReason.draining);
    }
    if (sender == null) {
      return _notOwned(strategyId, NotOwnedReason.storeNotReady);
    }
    if (heard is NotKeptHere) {
      return _notOwned(strategyId, NotOwnedReason.notOnThisDevice);
    }
    sender.adopt(strategyId);
    final saveState = ref.read(strategySaveStateProvider.notifier)
      ..beginStoreOwned();
    _aheadOfServer = feedStoreAheadOfServer(
      sender.store.store,
      strategyId,
      SignedInAs(Account(subject)),
      _tellingConflicts(saveState.noteStoreAheadOfServer),
    );
    return state = StoreOwned(strategyId, sender.store.store, Account(subject));
  }

  NotStoreOwned _notOwned(String strategyId, NotOwnedReason reason) =>
      ref.read(storeNotOwnedProvider.notifier).state =
          NotStoreOwned(strategyId, reason);

  void Function(StoreAheadOfServer) _tellingConflicts(
    void Function(StoreAheadOfServer) note,
  ) {
    Map<HeldFor, int>? before;
    return (ahead) {
      final now = switch (ahead) {
        StoreNeedsUser(:final held) => held,
        StoreMatchesServer() ||
        StoreSending() ||
        StoreUnverified() =>
          const <HeldFor, int>{},
      };
      if (before case final before?) {
        for (final (why, face) in const [
          (HeldFor.conflict, HeldChangedMeanwhileFace()),
          (HeldFor.unsentConflict, UnsentConflictFace()),
        ]) {
          if ((now[why] ?? 0) > (before[why] ?? 0) && firstTold(face)) {
            ref.read(storeEditNoticeProvider)(face);
          }
        }
      }
      before = now;
      note(ahead);
    };
  }

  void rebind(LibraryStore store) {
    final owned = state;
    if (owned == null || identical(owned.store, store)) return;
    unawaited(_aheadOfServer?.cancel());
    _aheadOfServer = feedStoreAheadOfServer(
      store,
      owned.strategyId,
      SignedInAs(owned.reader),
      _tellingConflicts(
        ref.read(strategySaveStateProvider.notifier).noteStoreAheadOfServer,
      ),
    );
    _told = null;
    state = StoreOwned(owned.strategyId, store, owned.reader);
  }

  int get session => _session;
  int _session = 0;

  void release() {
    _session++;
    unawaited(_aheadOfServer?.cancel());
    _aheadOfServer = null;
    _told = null;
    _retried.clear();
    _handoverReports.clear();
    _partMarks = const PartMarks();
    ref.read(storeNotOwnedProvider.notifier).state = null;
    state = null;
  }
}

abstract class StrategyPageSource {
  RemoteEditorSnapshot? get loadedRemoteSnapshot;
  Future<List<String>> listPageIds();
  Future<StrategyEditorPageData> loadPage(String pageId);

  /// Hands the page on screen to its store: the library, or the op queue.
  /// [HeldOnCanvas] when it could not and the canvas has unsaved edits:
  /// they may be held nowhere else.
  @useResult
  Future<PageHandover> flushCurrentPage();
}

class LocalStrategyPageSource implements StrategyPageSource {
  LocalStrategyPageSource(
    this.ref, {
    required this.strategyId,
    required this.activePageId,
  });

  final Ref ref;
  final String strategyId;
  final String? Function() activePageId;

  @override
  RemoteEditorSnapshot? get loadedRemoteSnapshot => null;

  @override
  Future<List<String>> listPageIds() async {
    final strategy =
        await ref.read(localLibraryViewProvider).readStrategy(strategyId);
    if (strategy == null) {
      return const [];
    }
    final pages = [...strategy.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    return pages.map((page) => page.id).toList(growable: false);
  }

  @override
  Future<StrategyEditorPageData> loadPage(String pageId) async {
    final current = const LocalLibrary().storedStrategy(strategyId);
    if (current == null) {
      throw StateError('Strategy $strategyId not found.');
    }

    final migrated = StrategyMigrator.migrateToCurrentVersion(current);
    if (!identical(current, migrated)) {
      (await const LocalLibrary().replaceAfterMigration(migrated)).orThrow();
    }
    return _pageOf(migrated, pageId);
  }

  static StrategyEditorPageData _pageOf(StrategyData migrated, String pageId) {
    final orderedPages = [...migrated.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    final page = orderedPages.firstWhere(
      (entry) => entry.id == pageId,
      orElse: () => orderedPages.first,
    );

    return StrategyEditorPageData(
      pageId: page.id,
      pageName: page.name,
      isAttack: page.isAttack,
      map: migrated.mapData,
      settings: page.settings,
      agents: page.agentData,
      abilities: page.abilityData,
      drawings: page.drawingData,
      texts: page.textData,
      images: page.imageData,
      utilities: page.utilityData,
      lineUpGraph: page.lineUpGraph,
      unshown: UnshownCloudContent.none,
    );
  }

  @override
  Future<PageHandover> flushCurrentPage() async {
    final stored = const LocalLibrary().storedStrategy(strategyId);
    final written = activePageId() ?? stored?.pages.firstOrNull?.id;
    return switch (readCanvas(ref, strategyId, written)) {
      CanvasNotShown() => const NothingShown(),
      final CanvasOf canvas => _settled(
          await _writeCurrentPage(canvas),
          anythingUnsaved: _anythingUnsaved(ref),
        ),
    };
  }

  Future<PageHandover> _writeCurrentPage(CanvasOf canvas) async {
    final strategy = const LocalLibrary().storedStrategy(strategyId);
    if (strategy == null) {
      return const HeldOnCanvas(HeldReason.strategyMissing);
    }

    final index = strategy.pages.indexWhere((page) => page.id == canvas.pageId);
    if (index < 0) {
      return const HeldOnCanvas(HeldReason.pageMissing);
    }

    final updatedPage = strategy.pages[index].copyWith(
      drawingData: canvas.drawings,
      agentData: canvas.agents,
      abilityData: canvas.abilities,
      textData: canvas.texts,
      imageData: canvas.images,
      utilityData: canvas.utilities,
      isAttack: canvas.isAttack,
      settings: canvas.settings,
      lineUpGraph: canvas.lineUpGraph,
    );

    final updatedPages = [...strategy.pages]..[index] = updatedPage;
    final updated = strategy.copyWith(
      pages: updatedPages,
      mapData: canvas.map,
      themeProfileId: canvas.themeProfileId,
      clearThemeProfileId: canvas.themeProfileId == null,
      themeOverridePalette: canvas.themeOverridePalette,
      clearThemeOverridePalette: canvas.themeOverridePalette == null,
      lastEdited: DateTime.now(),
    );
    try {
      (await const LocalLibrary().savePageOnScreen(updated)).orThrow();
    } on Object catch (error, stackTrace) {
      AppErrorReporter.reportWarning(
        'The page on screen could not be written to the library.',
        source: 'strategy_page_source',
        error: error,
        stackTrace: stackTrace,
      );
      return const HeldOnCanvas(HeldReason.libraryWriteFailed);
    }
    return SavedToLibrary(canvas);
  }
}

class CloudStrategyPageSource implements StrategyPageSource {
  CloudStrategyPageSource(
    this.ref, {
    required this.strategyId,
    required this.activePageId,
  });

  final Ref ref;
  final String strategyId;
  final String? Function() activePageId;
  RemoteEditorSnapshot? _loadedRemoteSnapshot;

  @override
  RemoteEditorSnapshot? get loadedRemoteSnapshot => _loadedRemoteSnapshot;

  bool get _drawsOldQueueWork => true;

  RemoteEditorSnapshot get _snapshot {
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (snapshot == null) {
      throw StateError('Remote snapshot unavailable for $strategyId.');
    }
    return snapshot;
  }

  @override
  Future<List<String>> listPageIds() async {
    final pages = [..._snapshot.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    return pages.map((page) => page.publicId).toList(growable: false);
  }

  @override
  Future<StrategyEditorPageData> loadPage(String pageId) => _loadPage(pageId);

  Future<StrategyEditorPageData> loadAuthoritativePage(
    String pageId, {
    required Set<EntitySyncKey> discardedEntities,
  }) =>
      _loadPage(pageId, excludedOverlays: discardedEntities);

  Future<StrategyEditorPageData> _loadPage(
    String pageId, {
    Set<EntitySyncKey> excludedOverlays = const {},
  }) async {
    if (ref
            .read(remoteEditorSnapshotProvider)
            .valueOrNull
            ?.activePage
            ?.page
            .publicId !=
        pageId) {
      await ref
          .read(remoteEditorSnapshotProvider.notifier)
          .setActivePage(pageId);
    }
    return shownPageData(pageId, excludedOverlays: excludedOverlays);
  }

  List<String> pageIdsNow() {
    final pages = [..._snapshot.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    return pages.map((page) => page.publicId).toList(growable: false);
  }

  StrategyEditorPageData shownPageData(
    String pageId, {
    Set<EntitySyncKey> excludedOverlays = const {},
  }) {
    final snapshot = _snapshot;
    _loadedRemoteSnapshot = snapshot;
    final pages = [...snapshot.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    final page = pages.firstWhere(
      (entry) => entry.publicId == pageId,
      orElse: () => pages.first,
    );

    if (_drawsOldQueueWork) {
      ref.read(activePageLiveSyncProvider.notifier).dropSatisfiedOverlays(
            page.publicId,
          );
    }
    final projected = !_drawsOldQueueWork
        ? null
        : ref.read(activePageLiveSyncProvider.notifier).projectPageState(
              strategyPublicId: strategyId,
              pageId: page.publicId,
              excludedOverlays: excludedOverlays,
            );
    if (projected != null &&
        (page.publicId == activePageId() ||
            projected.drawsQueuedWork ||
            ref
                .read(activePageLiveSyncProvider.notifier)
                .hasOverlayForPage(page.publicId))) {
      return _hydrateProjectedPage(snapshot, page, projected);
    }

    final pageSnapshot = snapshot.activePage;
    if (pageSnapshot == null || pageSnapshot.page.publicId != page.publicId) {
      throw StateError(
          'Remote page snapshot unavailable for ${page.publicId}.');
    }
    final mapData = drawnStrategyHeader(ref, snapshot.header).mapData;
    final elements = pageSnapshot.elements;
    final lineups = pageSnapshot.lineups;

    final canvas = _readElements(snapshot, [
      for (final element in elements)
        if (!element.deleted)
          ProjectedPageElement(
            publicId: element.publicId,
            elementType: element.elementType,
            payload: element.payload,
            sortIndex: element.sortIndex,
          ),
    ]);

    final cloudLineups = lineUpGraphFromCloudRows([
      for (final lineup in lineups)
        if (!lineup.deleted) CloudLineupRow.remote(lineup),
    ]);
    ref
        .read(activePageLiveSyncProvider.notifier)
        .noteLineupGroups(page.publicId, cloudLineups.groupOf);

    final mapValue = Maps.mapNames.entries.firstWhere(
      (entry) => entry.value == mapData,
      orElse: () => const MapEntry(MapValue.ascent, 'ascent'),
    );

    final settings = _readPageSettings(pageSnapshot.content.settings);

    return canvas.pageData(
      pageId: page.publicId,
      pageName: page.name,
      isAttack: page.isAttack,
      map: mapValue.key,
      settings: settings,
      lineUpGraph: cloudLineups.graph,
    );
  }

  /// The canvas can only be diffed against the server's version of the
  /// page it was drawn from. Without that version (a read failed or is
  /// reloading, the page is still loading, or a teammate deleted it) nothing
  /// is queued ([HeldReason.noServerRead]) and the save state keeps the
  /// edits on screen unsaved until a handover works.
  @override
  Future<PageHandover> flushCurrentPage() async {
    final saveState = ref.read(strategySaveStateProvider.notifier);
    final marksBefore = saveState.dirtyMarks;
    final dirtyBefore = ref.read(strategySaveStateProvider).isDirty;
    final handover = _settled(
      await _handOverCanvas(),
      anythingUnsaved: dirtyBefore || _anythingUnsaved(ref),
    );
    if (ref.read(strategyProvider).strategyId == strategyId) {
      saveState.noteCanvasHandover(handover, marksBefore: marksBefore);
    }
    return handover;
  }

  Future<PageHandover> _handOverCanvas() async {
    // Whether this work is made live is judged as the canvas hands it over,
    // before it waits on anything (see StrategyOpQueueNotifier.liveStamp).
    final pageId = activePageId();
    final madeLive = pageId == null
        ? null
        : ref
            .read(activePageLiveSyncProvider.notifier)
            .liveStampForEdits(pageId);
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (snapshot == null || snapshot.header.publicId != strategyId) {
      return const HeldOnCanvas(HeldReason.noServerRead);
    }
    final viewOnly = ref.read(viewOnlyBecauseProvider);
    if (!StrategyCapabilities.fromCloudRole(snapshot.header.role)
            .canEditPages ||
        viewOnly != null && viewOnly != NotOwnedReason.draining) {
      return const NothingToHandOver();
    }
    if (pageId == null) {
      return const HeldOnCanvas(HeldReason.pageMissing);
    }
    final canvas = switch (readCanvas(ref, strategyId, pageId)) {
      final CanvasOf shown => shown,
      CanvasNotShown() => null,
    };
    if (canvas == null) return const NothingShown();

    await ref.read(strategyProvider.notifier).syncStrategyMetadata(
          canvas: canvas,
        );

    final page = switch (readCanvas(ref, strategyId, pageId)) {
      final CanvasOf shown => shown,
      CanvasNotShown() => null,
    };
    if (page == null) return const NothingShown();
    final desiredOpsByEntityKey =
        ref.read(activePageLiveSyncProvider.notifier).syncLocalPage(
              strategyPublicId: strategyId,
              pageId: pageId,
              canvas: page,
            );
    if (desiredOpsByEntityKey == null) {
      return const HeldOnCanvas(HeldReason.noServerRead);
    }
    return switch (
        await ref.read(strategyOpQueueProvider.notifier).syncDesiredOpsForPage(
              strategyPublicId: strategyId,
              pageId: pageId,
              desiredOpsByEntityKey: desiredOpsByEntityKey,
              flushImmediately: false,
              madeLive: madeLive,
            )) {
      OutboxWrite.written => const QueuedForServer(),
      OutboxWrite.failed ||
      OutboxWrite.otherStrategy =>
        const HeldOnCanvas(HeldReason.outboxWriteFailed),
      OutboxWrite.noAccount => const HeldOnCanvas(HeldReason.noAccount),
    };
  }

  StrategyEditorPageData _hydrateProjectedPage(
    RemoteEditorSnapshot snapshot,
    RemotePage page,
    ActivePageProjectedState projected,
  ) {
    final canvas = _readElements(snapshot, projected.elements);

    final cloudLineups = lineUpGraphFromCloudRows([
      for (final lineup in projected.lineups)
        CloudLineupRow(publicId: lineup.publicId, payload: lineup.payload),
    ]);
    ref
        .read(activePageLiveSyncProvider.notifier)
        .noteLineupGroups(page.publicId, cloudLineups.groupOf);

    final mapValue = Maps.mapNames.entries.firstWhere(
      (entry) =>
          entry.value == drawnStrategyHeader(ref, snapshot.header).mapData,
      orElse: () => const MapEntry(MapValue.ascent, 'ascent'),
    );

    return canvas.pageData(
      pageId: projected.pageId,
      pageName: page.name,
      isAttack: projected.isAttack,
      map: mapValue.key,
      settings: _readPageSettings(projected.settingsPayload),
      lineUpGraph: cloudLineups.graph,
    );
  }

  _CanvasElements _readElements(
    RemoteEditorSnapshot snapshot,
    Iterable<ProjectedPageElement> rows,
  ) {
    final canvas = _CanvasElements();
    for (final row in rows) {
      final reading =
          readCloudElement(row.elementType, cloudPayloadData(row.payload));
      switch (reading) {
        case DrawnCloudElement(item: final PlacedAgentNode agent):
          canvas.agents.add(agent);
        case DrawnCloudElement(item: final PlacedAbility ability):
          canvas.abilities.add(ability);
        case DrawnCloudElement(item: final DrawingElement drawing):
          canvas.drawings.add(drawing);
        case DrawnCloudElement(item: final PlacedText text):
          canvas.texts.add(text);
        case DrawnCloudElement(item: final PlacedImage image):
          canvas.images.add(image);
          final remoteAsset = snapshot.assetsById[image.pictureId];
          if (remoteAsset != null) {
            ref.read(cloudMediaCacheProvider.notifier).ensureAssetCached(
                  strategyId: strategyId,
                  strategyPublicId: strategyId,
                  asset: remoteAsset,
                );
          }
        case DrawnCloudElement(item: final PlacedUtility utility):
          canvas.utilities.add(utility);
        case DrawnCloudElement() ||
              UnreadableCloudElement() ||
              UnknownKindCloudElement():
          if (reading case UnreadableCloudElement(:final error)) {
            AppErrorReporter.reportWarning(
              'Cloud element ${row.publicId} (${row.elementType}) '
              'could not be read.',
              source: 'strategy:cloud_hydration',
              error: error,
            );
          }
          canvas.unshown.add(UnshownCloudElement(
            publicId: row.publicId,
            payload: row.payload,
            sortIndex: row.sortIndex,
          ));
      }
    }
    return canvas;
  }

  ({StrategySettings shown, UnshownSettings? unshown}) _readPageSettings(
    CloudPayload? payload,
  ) {
    if (payload == null || payload.isEmpty) {
      return (shown: StrategySettings(), unshown: null);
    }
    try {
      return (shown: StrategySettings.fromJson(payload), unshown: null);
    } on Object catch (error) {
      AppErrorReporter.reportWarning(
        'Cloud page settings could not be read.',
        source: 'strategy:cloud_hydration',
        error: error,
      );
      final shown = StrategySettings();
      return (shown: shown, unshown: (payload: payload, shownInstead: shown));
    }
  }
}

class StorePageSource extends CloudStrategyPageSource {
  StorePageSource(
    super.ref, {
    required super.strategyId,
    required super.activePageId,
  });

  @override
  bool get _drawsOldQueueWork => false;

  @override
  Future<PageHandover> flushCurrentPage() {
    final ownership = ref.read(storeOwnedProvider.notifier);
    final session = ownership.session;
    return ownership.inTurn(() async {
      if (ownership.session != session) {
        return const HeldOnCanvas(HeldReason.strategyMissing);
      }
      final owned = ref.read(storeOwnedProvider);
      ownership._handoverReports.clear();
      final saveState = ref.read(strategySaveStateProvider.notifier);
      final marksBefore = saveState.dirtyMarks;
      final dirtyBefore = ref.read(strategySaveStateProvider).isDirty;
      final partsHeld = owned == null || !ownership.partMarks.anyMarked
          ? null
          : await StoreStrategyParts(
              ref,
              strategyId: strategyId,
              stillOwned: () => _stillOwned(session),
              report: _reportWarning,
              tell: _tell,
            ).handOver(owned);
      final (canvas, canvasInStore) = await _commitCanvas(owned, session);
      final handover = switch ((canvas, partsHeld)) {
        (HeldOnCanvas() || NothingShown(), _) || (_, null) => canvas,
        (_, final reason?) => HeldOnCanvas(reason),
      };
      final storeHoldsCanvas = canvasInStore && partsHeld == null;
      final settled = _settled(
        handover,
        anythingUnsaved: dirtyBefore || _anythingUnsaved(ref),
      );
      if (_stillOwned(session)) {
        if (storeHoldsCanvas) {
          saveState.noteStoreHoldsCanvas(marksBefore: marksBefore);
        } else {
          saveState.noteCanvasHandover(settled, marksBefore: marksBefore);
        }
      }
      return settled;
    });
  }

  bool _stillOwned(int session) =>
      ref.read(storeOwnedProvider.notifier).session == session &&
      ref.read(strategyProvider).strategyId == strategyId;

  Future<(PageHandover, bool)> _commitCanvas(
    StoreOwned? owned,
    int session,
  ) async {
    final ownership = ref.read(storeOwnedProvider.notifier);
    final undoneHere = <EntitySyncKey>{};
    var refused = false;
    for (;;) {
      final attempt = await _commitOnce(
        refused ? ref.read(storeOwnedProvider) : owned,
        session,
      );
      if (attempt is _ChangeRefused) refused = true;
      if (attempt is _ChangeRefused && !_stillOwned(session)) {
        return (const HeldOnCanvas(HeldReason.strategyMissing), false);
      }
      switch (attempt) {
        case _Ended(:final handover, :final storeHoldsCanvas):
          if (refused && storeHoldsCanvas) {
            await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
          }
          return (handover, storeHoldsCanvas);
        case _ChangeRefused(:final change, :final reason)
            when undoneHere.contains(change):
          return (_told(faceOfRefusal(reason), HeldReason.storeRefused), false);
        case _ChangeRefused(:final change) when ownership.firstRefusal(change):
          await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
          if (!_stillOwned(session)) {
            return (const HeldOnCanvas(HeldReason.strategyMissing), false);
          }
        case _ChangeRefused(
            :final edit,
            :final change,
            :final reason,
            :final withTextDrafts,
            :final storeRead
          ):
          final editor = ref.read(strategyPageSessionProvider.notifier);
          if (!editor.holdsRefusedChange(change)) {
            await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
          }
          if (!_stillOwned(session)) {
            return (const HeldOnCanvas(HeldReason.strategyMissing), false);
          }
          if (!_canvasStillSends(
            edit,
            withTextDrafts: withTextDrafts,
            storeRead: storeRead,
          )) {
            ownership.undone(change);
            return (
              _told(faceOfRefusal(reason), HeldReason.storeRefused),
              false
            );
          }
          final drawn = ref.read(remoteEditorSnapshotProvider).valueOrNull;
          if (drawn == null ||
              !editor.undoRefusedChange(change,
                  withTextDrafts: withTextDrafts)) {
            return (
              _told(faceOfRefusal(reason), HeldReason.storeRefused),
              false
            );
          }
          ref
              .read(activePageLiveSyncProvider.notifier)
              .takeStoreRow(drawn, change);
          ownership.undone(change);
          undoneHere.add(change);
          _tellUndone(change, reason);
      }
    }
  }

  Future<_Attempt> _commitOnce(
    StoreOwned? owned,
    int session,
  ) async {
    final pageId = activePageId();
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (owned == null || owned.strategyId != strategyId) {
      return const _Ended(HeldOnCanvas(HeldReason.strategyMissing), false);
    }
    if (snapshot == null || snapshot.header.publicId != strategyId) {
      return const _Ended(HeldOnCanvas(HeldReason.noServerRead), false);
    }
    final canEdit =
        StrategyCapabilities.fromCloudRole(snapshot.header.role).canEditPages;
    if (!canEdit &&
        !(ref.read(strategySaveStateProvider).storeOwned?.canvasAheadOfStore ??
            false)) {
      return const _Ended(NothingToHandOver(), false);
    }
    if (pageId == null) {
      return const _Ended(HeldOnCanvas(HeldReason.pageMissing), false);
    }
    if (ref.read(storePageNotReadProvider)?.pagePublicId == pageId) {
      return const _Ended(HeldOnCanvas(HeldReason.noServerRead), false);
    }
    final canvas =
        switch (readCanvas(ref, strategyId, pageId, withTextDrafts: canEdit)) {
      final CanvasOf shown => shown,
      CanvasNotShown() => null,
    };
    if (canvas == null) return const _Ended(NothingShown(), false);
    if (snapshot.activePage?.page.publicId != pageId ||
        !identical(
          ref.read(remoteEditorSnapshotProvider.notifier).storeOfRead(snapshot),
          owned.store,
        )) {
      return const _Ended(HeldOnCanvas(HeldReason.noServerRead), false);
    }
    final batch = ref.read(activePageLiveSyncProvider.notifier).storeBatch(
          strategyPublicId: strategyId,
          pageId: pageId,
          canvas: canvas,
          storeRead: snapshot,
        );
    final seen = batch == null
        ? null
        : ref
            .read(remoteEditorSnapshotProvider.notifier)
            .storeReadOf(batch.drawnFrom);
    if (batch == null || seen == null) {
      return const _Ended(HeldOnCanvas(HeldReason.noServerRead), false);
    }
    final made = [for (final edit in batch.edits) edit.op];
    if (made.isEmpty &&
        ref.read(activePageLiveSyncProvider.notifier).sentInDoubtOn(pageId)) {
      return _Ended(
        _told(const SaveInDoubtFace(), HeldReason.saveInDoubt),
        false,
      );
    }
    if (made.isEmpty) return const _Ended(NothingToHandOver(), true);
    final ops = <store.StrategyOp>[];
    for (final op in made) {
      final converted = storeOpOf(op);
      if (converted == null) {
        _reportError(
          'A ${op.kind} the canvas made for $strategyId did not read back as '
          'an op the store takes; nothing was saved.',
        );
        return _Ended(
          _told(const NotSavedHereFace(), HeldReason.storeRefused),
          false,
        );
      }
      ops.add(converted);
    }
    const dropped = _Ended(HeldOnCanvas(HeldReason.strategyMissing), false);
    final AnsweredBatch result;
    try {
      result = await owned.store.commitEachAs(
        owned.reader,
        strategyId,
        ops,
        seen: seen,
        made: store.MadeChecked(
          drawnLives: drawnLivesOf(
            strategyId,
            batch.drawnFrom.activePage,
            batch.builtOn,
          ),
        ),
      );
    } catch (error, stackTrace) {
      if (!_stillOwned(session)) return dropped;
      ref
          .read(activePageLiveSyncProvider.notifier)
          .storeInDoubt(batch, owned.store);
      _reportError(
        'Committing the canvas of $strategyId to the store threw.',
        error: error,
        stackTrace: stackTrace,
      );
      return _Ended(
        _told(const SaveInDoubtFace(), HeldReason.saveInDoubt),
        false,
      );
    }
    if (!_stillOwned(session)) return dropped;
    switch (result) {
      case Saved(value: final answers):
        ref.read(storeOwnedProvider.notifier).storeHoldsCanvas();
        ref
            .read(activePageLiveSyncProvider.notifier)
            .storeAnswered(batch, answers);
        if (answers.any((answer) => answer is! store.ChangeWritten)) {
          ref.read(strategyPageSessionProvider.notifier).redrawFromStore();
        }
        final held = [
          for (final answer in answers)
            if (answer case store.ChangeHeldForUser(:final reason)) reason,
        ];
        if (held.isNotEmpty) {
          _reportWarning(
            'The store held ${held.length} change(s) to $strategyId for the '
            'player: ${held.map((reason) => reason.wireName).join(', ')}.',
          );
          _tell(faceOfHeld(held.first));
        }
        return _Ended(
          answers.every((answer) => answer is store.ChangeAlreadyStored)
              ? const NothingToHandOver()
              : const QueuedForServer(),
          true,
        );
      case NothingToSave():
        ref.read(storeOwnedProvider.notifier).storeHoldsCanvas();
        return const _Ended(NothingToHandOver(), true);
      case Refused(:final reason):
        _reportWarning('The store refused the canvas of $strategyId: $reason.');
        final refused = switch (reason) {
          store.OpRefusal(opId: final opId?) =>
            batch.edits.where((edit) => edit.op.opId == opId).firstOrNull,
          _ => null,
        };
        if (refused != null) {
          return _ChangeRefused(
            refused,
            reason,
            withTextDrafts: canEdit,
            storeRead: snapshot,
          );
        }
        return _Ended(
          _told(faceOfRefusal(reason), HeldReason.storeRefused),
          false,
        );
      case NotSaved(:final failure):
        _reportWarning(
            'The store did not save the canvas of $strategyId: $failure.');
        return _Ended(
          switch (failure) {
            store.StoreStopped() ||
            store.StoreClosed() ||
            store.LeaseEnded() =>
              _told(const SaveInDoubtFace(), HeldReason.saveInDoubt),
            _ => _told(const NotSavedHereFace(), HeldReason.libraryWriteFailed),
          },
          false,
        );
      case SaveInDoubt(:final failure):
        ref
            .read(activePageLiveSyncProvider.notifier)
            .storeInDoubt(batch, owned.store);
        _reportWarning(
            'The store lost the answer to the canvas of $strategyId: $failure.');
        return _Ended(
          _told(const SaveInDoubtFace(), HeldReason.saveInDoubt),
          false,
        );
    }
  }

  void _reportWarning(String message) {
    ref.read(storeOwnedProvider.notifier)._handoverReports.add(message);
    AppErrorReporter.reportWarning(message,
        source: 'strategy_page_source:store');
  }

  void _reportError(String message, {Object? error, StackTrace? stackTrace}) {
    ref.read(storeOwnedProvider.notifier)._handoverReports.add(message);
    AppErrorReporter.reportError(
      message,
      error: error,
      stackTrace: stackTrace,
      source: 'strategy_page_source:store',
      promptUser: false,
    );
  }

  bool _canvasStillSends(
    StoreEdit edit, {
    required bool withTextDrafts,
    required RemoteEditorSnapshot storeRead,
  }) {
    final pageId = activePageId();
    if (pageId == null || pageId != edit.key.pageId) return false;
    return switch (
        readCanvas(ref, strategyId, pageId, withTextDrafts: withTextDrafts)) {
      final CanvasOf canvas => ref
          .read(activePageLiveSyncProvider.notifier)
          .canvasStillSends(canvas, edit, storeRead: storeRead),
      CanvasNotShown() => false,
    };
  }

  void _tellUndone(EntitySyncKey change, CommitRefusal reason) {
    _reportWarning(
      'The canvas of $strategyId undid ${change.kind.name} '
      '${change.entityId ?? ''}, refused twice: $reason.',
    );
    try {
      Settings.showToast(
        message: UndoneFace(undoneWhatOf(change), undoneWhyOf(reason))
            .words(ref.read(l10nProvider)),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } catch (_) {}
  }

  HeldOnCanvas _told(StoreCommitFace face, HeldReason reason) {
    _tell(face);
    return HeldOnCanvas(reason);
  }

  void _tell(StoreCommitFace face) {
    if (ref.read(storeOwnedProvider.notifier).firstTold(face)) {
      ref.read(storeEditNoticeProvider)(face);
    }
  }
}

sealed class _Attempt {
  const _Attempt();
}

final class _Ended extends _Attempt {
  const _Ended(this.handover, this.storeHoldsCanvas);

  final PageHandover handover;
  final bool storeHoldsCanvas;
}

final class _ChangeRefused extends _Attempt {
  const _ChangeRefused(
    this.edit,
    this.reason, {
    required this.withTextDrafts,
    required this.storeRead,
  });

  final StoreEdit edit;
  final CommitRefusal reason;
  final bool withTextDrafts;
  final RemoteEditorSnapshot storeRead;

  EntitySyncKey get change => edit.key;
}

class _CanvasElements {
  final agents = <PlacedAgentNode>[];
  final abilities = <PlacedAbility>[];
  final drawings = <DrawingElement>[];
  final texts = <PlacedText>[];
  final images = <PlacedImage>[];
  final utilities = <PlacedUtility>[];
  final unshown = <UnshownCloudElement>[];

  StrategyEditorPageData pageData({
    required String pageId,
    required String pageName,
    required bool isAttack,
    required MapValue map,
    required ({StrategySettings shown, UnshownSettings? unshown}) settings,
    required LineUpGraph lineUpGraph,
  }) =>
      StrategyEditorPageData(
        pageId: pageId,
        pageName: pageName,
        isAttack: isAttack,
        map: map,
        settings: settings.shown,
        agents: agents,
        abilities: abilities,
        drawings: drawings,
        texts: texts,
        images: images,
        utilities: utilities,
        lineUpGraph: lineUpGraph,
        unshown: UnshownCloudContent(
          elements: unshown,
          settings: settings.unshown,
        ),
      );
}
