import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:meta/meta.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show storeWorkPagesProvider;
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/page_transition/agent_path.dart';
import 'package:icarus/page_transition/transition_planner.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/unshown_cloud_content_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/providers/navigation_geometry_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/strategy_page_apply.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/strategy/strategy_part_marks.dart';
import 'package:icarus/strategy/store_page_commit.dart'
    show
        PageChangeInDoubtFace,
        PageRestoreAccessLostFace,
        PageRestoreViewOnlyFace;
import 'package:icarus/strategy/store_page_structure.dart';

enum PageTransitionState {
  idle,
  animatingForward,
  animatingBackward,
}

enum PageSwitchDirection { next, previous }

/// The page on screen, which a teammate deleted while it held work the server
/// never got. [name] is its name when it was last loaded.
typedef DeletedPage = ({String pageId, String name});

enum DeletedPageRestore {
  /// The page is back on the server, and the work on it is saving as usual.
  /// The deleted page on screen is back on screen too.
  restored,

  /// The server can no longer restore the page: its time in the trash is
  /// over. Work on it cannot be saved.
  gone,

  /// The page could not be restored, or not loaded once it was. Nothing on
  /// this device changed; trying again is safe.
  failed,

  toldWhy,
}

sealed class RestoreResult {
  const RestoreResult();
}

final class RestoreQueued extends RestoreResult {
  const RestoreQueued();
}

final class RestoreGone extends RestoreResult {
  const RestoreGone();
}

final class RestoreToldWhy extends RestoreResult {
  const RestoreToldWhy();
}

final class RestoreFailed extends RestoreResult {
  const RestoreFailed();
}

final class RestoreViewOnly extends RestoreResult {
  const RestoreViewOnly();
}

final class RestoreAccessLost extends RestoreResult {
  const RestoreAccessLost();
}

class StrategyPageSessionState {
  const StrategyPageSessionState({
    required this.activePageId,
    required this.availablePageIds,
    required this.transitionState,
    required this.isApplyingPage,
    this.deletedPage,
  });

  final String? activePageId;
  final List<String> availablePageIds;
  final PageTransitionState transitionState;
  final bool isApplyingPage;

  /// Set until the user has read that their unsaved work on the deleted page
  /// on screen cannot be saved. The canvas stays on it until then.
  final DeletedPage? deletedPage;

  StrategyPageSessionState copyWith({
    String? activePageId,
    bool clearActivePageId = false,
    List<String>? availablePageIds,
    PageTransitionState? transitionState,
    bool? isApplyingPage,
    DeletedPage? deletedPage,
    bool clearDeletedPage = false,
  }) {
    return StrategyPageSessionState(
      activePageId:
          clearActivePageId ? null : (activePageId ?? this.activePageId),
      availablePageIds: availablePageIds ?? this.availablePageIds,
      transitionState: transitionState ?? this.transitionState,
      isApplyingPage: isApplyingPage ?? this.isApplyingPage,
      deletedPage: clearDeletedPage ? null : (deletedPage ?? this.deletedPage),
    );
  }
}

/// How a page switch ended: on the page asked for, on the page it started
/// from, or handed over to a newer switch (or another strategy) that
/// started while it waited.
enum _PageSwitch { switched, stayed, superseded }

class _RemotePageHydrationKey {
  const _RemotePageHydrationKey({
    required this.strategyPublicId,
    required this.pageId,
    required this.fingerprint,
  });

  final String strategyPublicId;
  final String pageId;
  final String fingerprint;

  @override
  bool operator ==(Object other) {
    return other is _RemotePageHydrationKey &&
        strategyPublicId == other.strategyPublicId &&
        pageId == other.pageId &&
        fingerprint == other.fingerprint;
  }

  @override
  int get hashCode => Object.hash(
        strategyPublicId,
        pageId,
        fingerprint,
      );
}

final strategyPageSessionProvider =
    NotifierProvider<StrategyPageSessionNotifier, StrategyPageSessionState>(
  StrategyPageSessionNotifier.new,
);

class StrategyPageSessionNotifier extends Notifier<StrategyPageSessionState> {
  _RemotePageHydrationKey? _lastHydratedRemotePageKey;
  RemoteEditorSnapshot? _lastAppliedRemoteSnapshot;
  bool _pendingRemoteReapply = false;
  bool _remoteReapplyInFlight = false;

  /// A remote change is waiting for the user to finish what it touches.
  /// Retried when the editor's holds change, not before: they may last a
  /// while, and retrying sooner would only hold the change back again.
  bool _remoteChangeWaitsForEditor = false;
  bool _disposed = false;
  int _pageSessionGeneration = 0;

  String? _pageOffTheList;

  @override
  StrategyPageSessionState build() {
    ref.onDispose(() => _disposed = true);
    ref.listen<AsyncValue<RemoteEditorSnapshot?>>(
      remoteEditorSnapshotProvider,
      (previous, next) {
        final strategyState = ref.read(strategyProvider);
        if (editPathOf(ref, strategyState) != StrategySource.cloud ||
            !strategyState.isOpen) {
          return;
        }

        final snapshot = next.valueOrNull;
        if (snapshot == null || snapshot.pages.isEmpty) {
          return;
        }
        if (snapshot.header.publicId == strategyState.strategyId) {
          _showPageBackOnTheList(snapshot);
          // Edits the canvas could not hand over while it had no read of
          // its page to diff them against go now.
          if (snapshot.activePage?.page.publicId == state.activePageId &&
              ref.read(strategySaveStateProvider.notifier).canvasHeld) {
            scheduleMicrotask(() {
              if (_disposed ||
                  !ref.read(strategySaveStateProvider.notifier).canvasHeld) {
                return;
              }
              unawaited(handOverForSyncStatus());
            });
          }
        }

        final pageIds = [...snapshot.pages]
          ..sortBySortIndex((item) => item.sortIndex);
        final orderedIds =
            pageIds.map((page) => page.publicId).toList(growable: false);
        if (!listEquals(orderedIds, state.availablePageIds)) {
          state = state.copyWith(availablePageIds: orderedIds);
        }

        final targetPageId = _resolveHydrationTargetPage(snapshot);
        if (targetPageId == null) {
          return;
        }

        final hydrationKey =
            _buildRemotePageHydrationKey(snapshot, targetPageId);
        if (hydrationKey == null) {
          return;
        }

        if (_lastHydratedRemotePageKey != hydrationKey) {
          _requestRemoteRehydrate(targetPageId);
        }
      },
    );

    if (meshDecodesOffTheMainThread) {
      listenSelf((previous, next) {
        if (next.availablePageIds.length >= 2 &&
            (previous?.availablePageIds.length ?? 0) < 2) {
          _loadMovementMeshAfterThisFrame();
        }
      });
      ref.listen(mapProvider.select((map) => map.currentMap), (_, __) {
        if (state.availablePageIds.length >= 2) {
          _loadMovementMeshAfterThisFrame();
        }
      });
    }

    ref.listen<StrategySaveState>(strategySaveStateProvider, (_, __) {
      _resumePendingRemoteReapplyIfPossible();
    });

    void editorChanged() {
      if (_remoteChangeWaitsForEditor) {
        _remoteChangeWaitsForEditor = false;
        _pendingRemoteReapply = true;
      }
      // Draft completion publishes its saved value and history in the same
      // call stack. Let those writes finish before inspecting save state.
      scheduleMicrotask(_resumePendingRemoteReapplyIfPossible);
    }

    ref.listen<bool>(editorBusyProvider, (_, __) => editorChanged());
    ref.listen<Set<String>?>(editorHeldEntitiesProvider, (before, now) {
      editorChanged();
      if (now != null && (before == null || !now.containsAll(before))) {
        _handOverHeldCanvas();
      }
    });

    return const StrategyPageSessionState(
      activePageId: null,
      availablePageIds: [],
      transitionState: PageTransitionState.idle,
      isApplyingPage: false,
    );
  }

  void _handOverHeldCanvas() {
    if (ref.read(storeOwnedProvider) == null ||
        !ref.read(strategySaveStateProvider.notifier).canvasHeld) {
      return;
    }
    scheduleMicrotask(() {
      if (_disposed ||
          !ref.read(strategySaveStateProvider.notifier).canvasHeld) {
        return;
      }
      unawaited(handOverForSyncStatus());
    });
  }

  void _showPageBackOnTheList(RemoteEditorSnapshot snapshot) {
    final pageId = _pageOffTheList;
    if (pageId == null ||
        pageId != state.activePageId ||
        ref.read(strategySaveStateProvider).storeOwned == null ||
        !snapshot.pages.any((page) => page.publicId == pageId)) {
      return;
    }
    _pageOffTheList = null;
    if (state.deletedPage?.pageId == pageId) {
      state = state.copyWith(clearDeletedPage: true);
    }
    if (snapshot.activePage?.page.publicId != pageId) {
      unawaited(
        ref.read(remoteEditorSnapshotProvider.notifier).showRestoredPage(pageId),
      );
    }
  }

  String? get activePageId => state.activePageId;

  /// Opens [strategyId]'s pages on [preferredPageId] when it has one, else
  /// on the page already active, else (with [selectFirstPageIfNeeded]) the
  /// first.
  Future<void> initializeForStrategy({
    required String strategyId,
    required StrategySource source,
    required bool selectFirstPageIfNeeded,
    String? preferredPageId,
    OpenAttempt? attempt,
  }) async {
    // The open this is a step of, if any. It stops here too when the open
    // gave way (see [OpenAttempt]).
    final opening = attempt ?? OpenAttempt.unchallenged;
    _pageSessionGeneration++;
    _pageOffTheList = null;
    // As in reset: a switch this supersedes leaves its transition here.
    ref.read(transitionProvider.notifier).complete();
    state = state.copyWith(transitionState: PageTransitionState.idle);
    final pageSource = _resolvePageSource(strategyId, source);
    final pageIds = await opening.wait(pageSource.listPageIds());
    // Drawn from this computer's copy, the page the copy could show is the
    // only one there is to open (see RemoteEditorSnapshotNotifier).
    final copiedPage = source == StrategySource.cloud
        ? ref.read(remoteEditorSnapshotProvider).valueOrNull?.activePage
        : null;
    final initialPageId = copiedPage != null &&
            copiedPage.fromCopy &&
            pageIds.contains(copiedPage.page.publicId)
        ? copiedPage.page.publicId
        : pageIds.contains(preferredPageId)
            ? preferredPageId
            : pageIds.contains(state.activePageId)
                ? state.activePageId
                : null;
    final selected = initialPageId ??
        (selectFirstPageIfNeeded && pageIds.isNotEmpty ? pageIds.first : null);

    state = state.copyWith(
      availablePageIds: pageIds,
      activePageId: selected,
      clearActivePageId: selected == null,
      transitionState: PageTransitionState.idle,
      isApplyingPage: false,
      clearDeletedPage: true,
    );
    ref.read(activePageLiveSyncProvider.notifier).setContext(
          strategyPublicId: strategyId,
          activePageId: selected,
        );

    if (selected != null) {
      await opening.wait(
        _rehydrateActivePageFromSource(selected, attempt: opening),
      );
    }
  }

  Future<void> setActivePage(String pageId) async {
    if (pageId == state.activePageId || _deletedPageHoldsWork()) {
      return;
    }
    // An animated switch still waiting gives way to this one and leaves its
    // transition (see _PageSwitch.superseded): this switch ends it.
    if (state.transitionState != PageTransitionState.idle) {
      ref.read(transitionProvider.notifier).complete();
      state = state.copyWith(transitionState: PageTransitionState.idle);
    }
    final outcome = await _switchToPage(pageId, animated: false);
    if (outcome == _PageSwitch.stayed) _resumePendingRemoteReapplyIfPossible();
  }

  Future<void> setActivePageAnimated(
    String pageId, {
    required PageTransitionDirection direction,
    Duration duration = kPageTransitionDuration,
  }) async {
    if (pageId == state.activePageId || _deletedPageHoldsWork()) {
      return;
    }
    final previousPageId = state.activePageId;

    final transitionState = ref.read(transitionProvider);
    final transitionNotifier = ref.read(transitionProvider.notifier);
    if (transitionState.active ||
        transitionState.phase == PageTransitionPhase.preparing) {
      transitionNotifier.complete();
    }

    state = state.copyWith(
      transitionState: direction == PageTransitionDirection.forward
          ? PageTransitionState.animatingForward
          : PageTransitionState.animatingBackward,
    );

    final startSettings = ref.read(strategySettingsProvider);
    final previous = _snapshotAllPlaced();
    final previousDoors = _changedDoors();
    final sourcePageId = state.activePageId;
    transitionNotifier.prepare(
      previous.values.toList(),
      direction: direction,
      startAgentSize: startSettings.agentSize,
      startAbilitySize: startSettings.abilitySize,
      sourcePageId: sourcePageId,
      targetPageId: pageId,
      fromDoors: previousDoors,
    );

    var fadeInDrawings = false;
    try {
      final outcome = await _switchToPage(
        pageId,
        animated: true,
        direction: direction,
        onTargetRead: (target) {
          fadeInDrawings = TransitionPlanner.drawingsChanged(
            ref.read(drawingProvider).elements,
            target.drawings,
          );
          transitionNotifier.targetRead(
            pageId,
            fadeInDrawings: fadeInDrawings,
          );
        },
      );
      // A newer switch took over while this one waited: the transition is
      // that switch's now.
      if (outcome == _PageSwitch.superseded) return;
      if (outcome == _PageSwitch.stayed) {
        transitionNotifier.complete();
        state = state.copyWith(transitionState: PageTransitionState.idle);
        _resumePendingRemoteReapplyIfPossible();
        _handOverHeldCanvas();
        return;
      }
    } catch (error, stackTrace) {
      transitionNotifier.complete();
      final strategyState = ref.read(strategyProvider);
      state = state.copyWith(
        activePageId: previousPageId,
        clearActivePageId: previousPageId == null,
        transitionState: PageTransitionState.idle,
      );
      ref.read(activePageLiveSyncProvider.notifier).setContext(
            strategyPublicId: strategyState.strategyId,
            activePageId: previousPageId,
          );
      if (editPathOf(ref, strategyState) == StrategySource.cloud) {
        try {
          await ref
              .read(remoteEditorSnapshotProvider.notifier)
              .setActivePage(previousPageId);
          final strategyId = strategyState.strategyId;
          if (strategyId != null && previousPageId != null) {
            final snapshot = _lastAppliedRemoteSnapshot;
            if (snapshot != null &&
                snapshot.header.publicId == strategyId &&
                snapshot.activePage?.page.publicId == previousPageId) {
              ref.read(activePageLiveSyncProvider.notifier).markPageHydrated(
                    strategyPublicId: strategyId,
                    pageId: previousPageId,
                    snapshot: snapshot,
                  );
            }
          }
        } catch (_) {
          // Preserve the original switch failure; the live read can recover
          // independently without leaving the transition state stuck.
        }
      }
      _resumePendingRemoteReapplyIfPossible();
      Error.throwWithStackTrace(error, stackTrace);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      final currentTransition = ref.read(transitionProvider);
      if (currentTransition.phase != PageTransitionPhase.preparing ||
          currentTransition.sourcePageId != sourcePageId ||
          currentTransition.targetPageId != pageId) {
        return;
      }

      final entries = _diffToTransitions(previous, _snapshotAllPlaced());
      final doorsMove = !setEquals(previousDoors, _changedDoors());
      if (entries.isEmpty && !fadeInDrawings && !doorsMove) {
        transitionNotifier.complete();
        state = state.copyWith(transitionState: PageTransitionState.idle);
        _resumePendingRemoteReapplyIfPossible();
        return;
      }

      final needsAgentRouting = entries.any(
        (entry) =>
            entry.kind == TransitionKind.move &&
            entry.visualWidget is PlacedAgentNode,
      );
      // Agent routes load the small movement mesh independently of sightlines.
      // Unchanged agents, abilities and drawings need no route initialization.
      final transitionNavigation = needsAgentRouting
          ? ref
              .read(
                  navigationGeometryProvider(ref.read(mapProvider).currentMap))
              .valueOrNull
          : null;

      final endSettings = ref.read(strategySettingsProvider);
      final agentPaths = AgentTransitionPathPlanner.plan(
        entries: entries,
        navigation: transitionNavigation,
        coordinateSystem: CoordinateSystem.instance,
      );
      transitionNotifier.start(
        entries,
        duration: duration,
        direction: direction,
        startAgentSize: startSettings.agentSize,
        endAgentSize: endSettings.agentSize,
        startAbilitySize: startSettings.abilitySize,
        endAbilitySize: endSettings.abilitySize,
        sourcePageId: sourcePageId,
        targetPageId: pageId,
        agentPaths: agentPaths,
        fadeInDrawings: fadeInDrawings,
      );
      state = state.copyWith(transitionState: PageTransitionState.idle);
      _resumePendingRemoteReapplyIfPossible();
    });
  }

  var _movementMeshAsked = false;

  void _loadMovementMeshAfterThisFrame() {
    if (_movementMeshAsked) return;
    _movementMeshAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _movementMeshAsked = false;
      if (_disposed || state.availablePageIds.length < 2) return;
      ref.read(navigationGeometryProvider(ref.read(mapProvider).currentMap));
    });
  }

  /// The pages in order, as the pages bar lists them: a cloud strategy's
  /// with this device's page changes that have not landed on top.
  List<String> get _pageOrder {
    if (ref.read(strategyProvider).source == StrategySource.cloud) {
      final drawn = ref.read(drawnCloudPagesProvider)?.pages;
      if (drawn != null) return [for (final page in drawn) page.publicId];
    }
    return state.availablePageIds;
  }

  Future<void> switchRelativePage(PageSwitchDirection direction) async {
    final pageIds = _pageOrder;
    if (pageIds.isEmpty) {
      return;
    }

    final active = state.activePageId ?? pageIds.first;
    final currentIndex = pageIds.indexOf(active);
    if (currentIndex < 0) {
      return;
    }

    final nextIndex = direction == PageSwitchDirection.next
        ? (currentIndex + 1) % pageIds.length
        : (currentIndex - 1 + pageIds.length) % pageIds.length;
    final nextPageId = pageIds[nextIndex];
    await setActivePageAnimated(
      nextPageId,
      direction: direction == PageSwitchDirection.next
          ? PageTransitionDirection.forward
          : PageTransitionDirection.backward,
    );
  }

  /// Hands the page on screen to its store (see
  /// [StrategyPageSource.flushCurrentPage]). With no strategy open there is
  /// nothing to hand over.
  @useResult
  Future<PageHandover> flushCurrentPage() async {
    final strategyState = ref.read(strategyProvider);
    if (!strategyState.isOpen || strategyState.strategyId == null) {
      return const NothingToHandOver();
    }

    final source = _resolvePageSource(
      strategyState.strategyId!,
      strategyState.source ?? StrategySource.local,
    );
    if (editPathOf(ref, strategyState) == StrategySource.cloud) {
      ref.read(strategyProvider.notifier).consumeScheduledCloudPageSync();
    }
    return source.flushCurrentPage();
  }

  Future<void> handOverForSyncStatus() async {
    switch (await flushCurrentPage()) {
      case HeldOnCanvas(:final reason):
        AppErrorReporter.reportInfo(
          'The canvas of page ${state.activePageId} is held: ${reason.name}.',
          source: 'strategy_page_session',
        );
      case NothingShown():
        AppErrorReporter.reportInfo(
          'The canvas does not show page ${state.activePageId}; its unsaved '
          'edits were not handed over.',
          source: 'strategy_page_session',
        );
      case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
    }
  }

  Future<void> retakeStoreBase() async {
    if (ref.read(storeOwnedProvider) == null) return;
    await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
    if (_disposed) return;
    await handOverForSyncStatus();
  }

  bool holdsRefusedChange(EntitySyncKey change) {
    final pageId = state.activePageId;
    final holding = ref.read(editorHeldEntitiesProvider);
    if (pageId == null ||
        holding == null ||
        state.isApplyingPage ||
        state.transitionState != PageTransitionState.idle) {
      return true;
    }
    final liveSync = ref.read(activePageLiveSyncProvider.notifier);
    return switch (change) {
      EntitySyncKey(kind: EntitySyncKeyKind.element, :final entityId?) =>
        holding.contains(entityId),
      EntitySyncKey(kind: EntitySyncKeyKind.lineup, :final entityId?) =>
        holding.any((id) => liveSync.lineupGroupOf(pageId, id) == entityId),
      _ => false,
    };
  }

  bool undoRefusedChange(
    EntitySyncKey change, {
    bool withTextDrafts = true,
  }) {
    final pageId = state.activePageId;
    final strategyId = ref.read(strategyProvider).strategyId;
    if (pageId == null || strategyId == null || holdsRefusedChange(change)) {
      return false;
    }
    final canvas = switch (
        readCanvas(ref, strategyId, pageId, withTextDrafts: withTextDrafts)) {
      final CanvasOf shown => shown,
      CanvasNotShown() => null,
    };
    final source = _resolvePageSource(strategyId, StrategySource.cloud);
    if (canvas == null || source is! CloudStrategyPageSource) return false;
    final StrategyEditorPageData stored;
    try {
      stored = source.shownPageData(pageId);
    } on StateError {
      return false;
    }
    if (stored.pageId != pageId) return false;
    final liveSync = ref.read(activePageLiveSyncProvider.notifier);
    final undone = switch (change) {
      EntitySyncKey(kind: EntitySyncKeyKind.element, :final entityId?) => {
          entityId
        },
      EntitySyncKey(kind: EntitySyncKeyKind.lineup, :final entityId?) => {
          for (final id in _lineupIdsOf(canvas.lineUpGraph, stored.lineUpGraph))
            if (liveSync.lineupGroupOf(pageId, id) == entityId) id,
        },
      _ => const <String>{},
    };
    final restacked = liveSync.restackedOn(pageId);
    List<T> swap<T>(
      List<T> shown,
      List<T> inStore,
      String Function(T item) idOf,
    ) {
      final storeHolds = {
        for (final item in inStore)
          if (undone.contains(idOf(item))) idOf(item): item,
      };
      final storeIds = {for (final item in inStore) idOf(item)};
      final swapped = [
        for (final item in shown)
          if (!undone.contains(idOf(item))) item,
      ];
      for (final (index, item) in inStore.indexed) {
        if (!storeHolds.containsKey(idOf(item))) continue;
        final after = {
          for (final later in inStore.skip(index + 1)) idOf(later)
        };
        final at = swapped.indexWhere(
          (each) =>
              after.contains(idOf(each)) ||
              !storeIds.contains(idOf(each)) ||
              restacked.contains(idOf(each)),
        );
        swapped.insert(at < 0 ? swapped.length : at, item);
      }
      return swapped;
    }

    final mapOrTheme = change.kind == EntitySyncKeyKind.strategy;
    state = state.copyWith(isApplyingPage: true);
    try {
      mergeRemoteStrategyEditorPageData(
        ref,
        StrategyEditorPageData(
          pageId: pageId,
          pageName: stored.pageName,
          isAttack: change.kind == EntitySyncKeyKind.pageDescriptor
              ? stored.isAttack
              : canvas.isAttack,
          map: stored.map,
          settings: change.kind == EntitySyncKeyKind.pageContent
              ? stored.settings
              : canvas.settings,
          agents: swap(canvas.agents, stored.agents, (item) => item.id),
          abilities:
              swap(canvas.abilities, stored.abilities, (item) => item.id),
          drawings: swap(canvas.drawings, stored.drawings, (item) => item.id),
          texts: swap(canvas.texts, stored.texts, (item) => item.id),
          images: swap(canvas.images, stored.images, (item) => item.id),
          utilities:
              swap(canvas.utilities, stored.utilities, (item) => item.id),
          lineUpGraph: LineUpGraph(
            origins: swap(
              canvas.lineUpGraph.origins,
              stored.lineUpGraph.origins,
              (item) => item.id,
            ),
            landings: swap(
              canvas.lineUpGraph.landings,
              stored.lineUpGraph.landings,
              (item) => item.id,
            ),
            links: swap(
              canvas.lineUpGraph.links,
              stored.lineUpGraph.links,
              (item) => item.id,
            ),
          ),
          unshown: UnshownCloudContent(
            elements: swap(
              canvas.unshown.elements,
              stored.unshown.elements,
              (item) => item.publicId,
            ),
            settings: change.kind == EntitySyncKeyKind.pageContent
                ? stored.unshown.settings
                : canvas.unshown.settings,
          ),
        ),
        changed: {change},
        holding: ref.read(editorHeldEntitiesProvider) ?? const {},
        themeProfileId: mapOrTheme
            ? _resolveThemeProfileId(StrategySource.cloud, strategyId)
            : canvas.themeProfileId,
        themeOverridePalette: mapOrTheme
            ? _resolveThemeOverridePalette(StrategySource.cloud, strategyId)
            : canvas.themeOverridePalette,
        mapOverride: mapOrTheme ? null : canvas.map,
      );
    } finally {
      state = state.copyWith(isApplyingPage: false);
    }
    return true;
  }

  static Iterable<String> _lineupIdsOf(LineUpGraph a, LineUpGraph b) => [
        for (final graph in [a, b]) ...[
          for (final origin in graph.origins) origin.id,
          for (final landing in graph.landings) landing.id,
          for (final link in graph.links) link.id,
        ],
      ];

  bool _anythingUnsavedOnCanvas() =>
      ref.read(strategySaveStateProvider).isDirty ||
      ref.read(textDraftProvider).isNotEmpty;

  bool get isApplyingPage => state.isApplyingPage;

  void setStateForTest(StrategyPageSessionState newState) {
    state = newState;
    final strategyId = ref.read(strategyProvider).strategyId;
    final pageId = newState.activePageId;
    if (strategyId != null && pageId != null) {
      ref.read(canvasShowsProvider.notifier).shown(strategyId, pageId);
    }
  }

  void reset() {
    _remoteChangeWaitsForEditor = false;
    _pageSessionGeneration++;
    // A switch still waiting gives way without ending its transition (see
    // _PageSwitch.superseded): ending the session ends it.
    ref.read(transitionProvider.notifier).complete();
    state = const StrategyPageSessionState(
      activePageId: null,
      availablePageIds: [],
      transitionState: PageTransitionState.idle,
      isApplyingPage: false,
    );
    _lastHydratedRemotePageKey = null;
    _lastAppliedRemoteSnapshot = null;
    _pendingRemoteReapply = false;
    ref.read(activePageLiveSyncProvider.notifier).reset();
    ref.read(unshownCloudContentProvider.notifier).state =
        UnshownCloudContent.none;
  }

  /// Stays on the page on screen ([_PageSwitch.stayed]) if its edits could
  /// not be handed over, if a teammate deleted it while its work was being
  /// flushed, or if the server can't send the cloud page asked for.
  Future<_PageSwitch> _switchToPage(
    String pageId, {
    required bool animated,
    PageTransitionDirection? direction,
    void Function(StrategyEditorPageData target)? onTargetRead,
  }) async {
    final generation = ++_pageSessionGeneration;
    final strategyState = ref.read(strategyProvider);
    final strategyId = strategyState.strategyId;
    final source = editPathOf(ref, strategyState);
    if (strategyId == null || source == null) {
      return _PageSwitch.switched;
    }

    final pageSource = _resolvePageSource(strategyId, source);
    if (source == StrategySource.cloud) {
      ref.read(strategyProvider.notifier).consumeScheduledCloudPageSync();
    }
    bool superseded() =>
        generation != _pageSessionGeneration ||
        ref.read(strategyProvider).strategyId != strategyId;
    final leftPageId = state.activePageId;
    bool staysFor(PageHandover handover) {
      switch (handover) {
        case HeldOnCanvas(reason: HeldReason.pageMissing)
            when source == StrategySource.local:
          break;
        case HeldOnCanvas(:final reason):
          AppErrorReporter.reportInfo(
            'The edits on page $leftPageId could not be saved '
            '(${reason.name}); staying on it.',
            source: 'strategy_page_session',
          );
          _showToast(ref.read(l10nProvider).strategyMsgPageEditsNotSaved);
          return true;
        case NothingShown() when !_anythingUnsavedOnCanvas():
          break;
        case NothingShown():
          AppErrorReporter.reportInfo(
            'Page $leftPageId is not on the canvas, and the canvas has unsaved '
            'edits; staying on it.',
            source: 'strategy_page_session',
          );
          _showToast(ref.read(l10nProvider).strategyMsgPageEditsNotSaved);
          return true;
        case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
          break;
      }
      return false;
    }

    int edits() => ref.read(strategySaveStateProvider.notifier).dirtyMarks;
    Map<String, String> drafts() => ref.read(textDraftProvider);
    var written = edits();
    var writtenDrafts = drafts();
    bool editedSinceWritten() {
      ref
          .read(drawingProvider.notifier)
          .finishCurrentDrawing(CoordinateSystem.instance);
      return edits() != written || !identical(drafts(), writtenDrafts);
    }

    final handover = await pageSource.flushCurrentPage();
    if (superseded()) return _PageSwitch.superseded;
    if (staysFor(handover)) return _PageSwitch.stayed;
    if (source == StrategySource.cloud) {
      if (_deletedPageHoldsWork()) return _PageSwitch.stayed;
      // Read the page before leaving this one. Leaving first dropped this
      // page's server copy, and with it every later edit's way into the
      // queue, whenever the read then failed (offline, say).
      final remote = ref.read(remoteEditorSnapshotProvider.notifier);
      final RemotePageSnapshot target;
      try {
        target = await remote.fetchPage(pageId);
      } catch (error) {
        if (superseded()) return _PageSwitch.superseded;
        AppErrorReporter.reportInfo(
          'Page $pageId could not be read; staying on this page: $error',
          source: 'strategy_page_session',
        );
        _showPageUnreachable(pageId);
        return _PageSwitch.stayed;
      }
      if (superseded()) return _PageSwitch.superseded;
      // Or deleted while the page was read.
      if (_deletedPageHoldsWork()) return _PageSwitch.stayed;
      while (editedSinceWritten()) {
        written = edits();
        writtenDrafts = drafts();
        final again = await pageSource.flushCurrentPage();
        if (superseded()) return _PageSwitch.superseded;
        if (staysFor(again)) return _PageSwitch.stayed;
      }
      if (_deletedPageHoldsWork()) return _PageSwitch.stayed;
      final cloudSource = pageSource as CloudStrategyPageSource;
      if (!target.madeHere && !cloudSource.pageIdsNow().contains(pageId)) {
        AppErrorReporter.reportInfo(
          'Page $pageId was deleted while the switch to it handed over this '
          'page; staying on this page.',
          source: 'strategy_page_session',
        );
        _showPageUnreachable(pageId);
        return _PageSwitch.stayed;
      }
      final checked = edits();
      state = state.copyWith(activePageId: pageId);
      ref.read(activePageLiveSyncProvider.notifier).setContext(
            strategyPublicId: strategyId,
            activePageId: pageId,
          );
      remote.showFetchedPage(target);
      final pageData = cloudSource.shownPageData(pageId);
      onTargetRead?.call(pageData);
      final shownPageId = await _applyLoadedPageData(
        pageData,
        strategyId: strategyId,
        source: source,
        loadedRemoteSnapshot: cloudSource.loadedRemoteSnapshot,
        pageIds: cloudSource.pageIdsNow(),
        canApply: () {
          if (edits() != checked) _reportEditAfterTheLastCheck(leftPageId);
          return true;
        },
      );
      if (shownPageId == null) return _PageSwitch.superseded;
      unawaited(remote.watchShownPage());
      if (superseded()) return _PageSwitch.superseded;
      if (animated && direction != null) {
        _updateHydrationBookkeeping(shownPageId);
      }
      return _PageSwitch.switched;
    }

    while (true) {
      final pageData = await pageSource.loadPage(pageId);
      onTargetRead?.call(pageData);
      final shownPageId = await _applyLoadedPageData(
        pageData,
        strategyId: strategyId,
        source: source,
        loadedRemoteSnapshot: pageSource.loadedRemoteSnapshot,
        canApply: () => !superseded() && !editedSinceWritten(),
      );
      if (shownPageId != null) {
        if (animated && direction != null) {
          _updateHydrationBookkeeping(shownPageId);
        }
        return _PageSwitch.switched;
      }
      if (superseded()) return _PageSwitch.superseded;
      written = edits();
      writtenDrafts = drafts();
      final again = await pageSource.flushCurrentPage();
      if (superseded()) return _PageSwitch.superseded;
      if (staysFor(again)) return _PageSwitch.stayed;
    }
  }

  void _reportEditAfterTheLastCheck(String? leftPageId) {
    AppErrorReporter.reportWarning(
      'An edit made on page $leftPageId during the page switch\'s swap '
      'could not be kept.',
      source: 'strategy_page_session',
    );
    assert(false, 'the canvas changed inside a page switch\'s swap');
  }

  /// Says the page the user asked for could not be read, by the name the
  /// pages bar shows it under: with page changes waiting (a rename, or a
  /// move that renumbers automatic names), the server's last read names it
  /// differently.
  void _showPageUnreachable(String pageId) {
    final name = ref.read(drawnCloudPagesProvider)?.byId(pageId)?.name;
    _showToast(name == null
        ? ref.read(l10nProvider).strategyMsgPageUnreachableUnnamed
        : ref.read(l10nProvider).strategyMsgPageUnreachable(name));
  }

  void _showToast(String message) {
    try {
      Settings.showToast(
        message: message,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    } catch (error) {}
  }

  /// Reads the page an open starts on and puts it on the canvas. A step of
  /// the open [attempt] belongs to, so it stops like one (see [OpenAttempt]).
  Future<void> _rehydrateActivePageFromSource(
    String pageId, {
    required OpenAttempt attempt,
    _RemotePageHydrationKey? hydrationKey,
    bool preserveTextDrafts = false,
  }) async {
    final opening = attempt;
    final strategyState = ref.read(strategyProvider);
    final strategyId = strategyState.strategyId;
    final source = editPathOf(ref, strategyState);
    if (strategyId == null || source == null) {
      return;
    }

    ref.read(activePageLiveSyncProvider.notifier).setContext(
          strategyPublicId: strategyId,
          activePageId: pageId,
        );
    if (source == StrategySource.cloud) {
      ref.read(activePageLiveSyncProvider.notifier).markPageUnhydrated(
            strategyPublicId: strategyId,
            pageId: pageId,
          );
    }
    final pageSource = _resolvePageSource(strategyId, source);
    final pageData = await opening.wait(pageSource.loadPage(pageId));
    await opening.wait(
      _applyLoadedPageData(
        pageData,
        strategyId: strategyId,
        source: source,
        hydrationKey: hydrationKey,
        preserveTextDrafts: preserveTextDrafts,
        loadedRemoteSnapshot: pageSource.loadedRemoteSnapshot,
        attempt: opening,
      ),
    );
  }

  Future<String?> _applyLoadedPageData(
    StrategyEditorPageData pageData, {
    required String strategyId,
    required StrategySource source,
    _RemotePageHydrationKey? hydrationKey,
    bool preserveTextDrafts = false,
    RemoteEditorSnapshot? loadedRemoteSnapshot,
    ({MapValue? map, StrategyThemeState? theme})? preservedMetadata,
    bool Function()? canApply,
    OpenAttempt? attempt,
    List<String>? pageIds,
  }) async {
    // The open this page is read for, if it is one: a page read for an open
    // that gave way must not replace the canvas of what took its place.
    final opening = attempt ?? OpenAttempt.unchallenged;
    final availablePageIds = pageIds ??
        await opening.wait(
          _resolvePageSource(strategyId, source).listPageIds(),
        );
    if (canApply != null && !canApply()) return null;
    final preserveHistory = source == StrategySource.cloud &&
        _lastHydratedRemotePageKey?.strategyPublicId == strategyId &&
        _lastHydratedRemotePageKey?.pageId == pageData.pageId;
    final kept = preservedMetadata ?? _pickedOnCanvas();
    final preservedTheme = kept?.theme;
    final themeProfileId = preservedTheme != null
        ? preservedTheme.profileId
        : _resolveThemeProfileId(source, strategyId);
    final themeOverridePalette = preservedTheme != null
        ? preservedTheme.overridePalette
        : _resolveThemeOverridePalette(source, strategyId);

    final shownPageId = pageData.pageId;
    try {
      state = state.copyWith(
        isApplyingPage: true,
        activePageId: pageData.pageId,
        availablePageIds: availablePageIds,
      );

      final retainedTextDrafts = preserveTextDrafts
          ? Map<String, String>.from(ref.read(textDraftProvider))
          : const <String, String>{};
      await opening.wait(
        applyStrategyEditorPageData(
          ref,
          pageData,
          strategyId: strategyId,
          themeProfileId: themeProfileId,
          themeOverridePalette: themeOverridePalette,
          preserveHistory: preserveHistory,
          mapOverride: kept?.map,
        ),
      );
      for (final entry in retainedTextDrafts.entries) {
        ref.read(textDraftProvider.notifier).setDraft(entry.key, entry.value);
      }
      if (source == StrategySource.cloud) {
        if (loadedRemoteSnapshot == null) {
          throw StateError(
            'Cloud page loaded without its source snapshot.',
          );
        }
        ref.read(activePageLiveSyncProvider.notifier).markPageHydrated(
              strategyPublicId: strategyId,
              pageId: shownPageId,
              snapshot: loadedRemoteSnapshot,
            );
        _lastAppliedRemoteSnapshot = loadedRemoteSnapshot;
      }
      _updateHydrationBookkeeping(
        shownPageId,
        hydrationKey: source == StrategySource.cloud
            ? _buildRemotePageHydrationKey(
                loadedRemoteSnapshot!,
                shownPageId,
              )
            : hydrationKey,
      );
    } finally {
      // After an open gave way the session belongs to what replaced it.
      if (opening.isCurrent) {
        state = state.copyWith(
          activePageId: shownPageId,
          isApplyingPage: false,
        );
        _resumePendingRemoteReapplyIfPossible();
      }
    }
    return shownPageId;
  }

  StrategyPageSource _resolvePageSource(
    String strategyId,
    StrategySource source,
  ) {
    switch (source) {
      case _ when ref.read(storeOwnedProvider)?.strategyId == strategyId:
        return StorePageSource(
          ref,
          strategyId: strategyId,
          activePageId: () => state.activePageId,
        );
      case StrategySource.local:
        return LocalStrategyPageSource(
          ref,
          strategyId: strategyId,
          activePageId: () => state.activePageId,
        );
      case StrategySource.cloud:
        return CloudStrategyPageSource(
          ref,
          strategyId: strategyId,
          activePageId: () => state.activePageId,
        );
    }
  }

  /// The theme profile the strategy names. A cloud strategy may name none
  /// (a custom palette alone, say): the canvas keeps none too, so it
  /// compares equal to the header it was drawn from, and the palette shown
  /// falls back to the default (see effectiveMapThemePaletteProvider).
  ({MapValue? map, StrategyThemeState? theme})? _pickedOnCanvas() {
    if (!ref.read(storeOwnedOpenProvider)) return null;
    final marks = ref.read(storeOwnedProvider.notifier).partMarks;
    if (!marks.anyMarked) return null;
    return (
      map: marks.of(StrategyPart.map).marked
          ? ref.read(mapProvider).currentMap
          : null,
      theme: marks.of(StrategyPart.theme).marked
          ? ref.read(strategyThemeProvider)
          : null,
    );
  }

  String? _resolveThemeProfileId(StrategySource source, String strategyId) {
    if (source == StrategySource.cloud) {
      final header = ref.read(remoteEditorSnapshotProvider).valueOrNull?.header;
      return header?.themeProfileId;
    }

    final strategy = ref.read(localLibraryViewProvider).strategyImage(
      strategyId,
    );
    return strategy?.themeProfileId ??
        MapThemeProfilesProvider.immutableDefaultProfileId;
  }

  MapThemePalette? _resolveThemeOverridePalette(
    StrategySource source,
    String strategyId,
  ) {
    if (source == StrategySource.cloud) {
      final header = ref.read(remoteEditorSnapshotProvider).valueOrNull?.header;
      return _cloudThemeOverridePalette(header);
    }

    return ref
        .read(localLibraryViewProvider)
        .strategyImage(strategyId)
        ?.themeOverridePalette;
  }

  static MapThemePalette? _cloudThemeOverridePalette(
    RemoteStrategyHeader? header,
  ) {
    final payload = header?.themeOverridePalette;
    if (payload == null || payload.isEmpty) {
      return null;
    }
    try {
      return MapThemePalette.fromJson(payload);
    } catch (_) {
      return null;
    }
  }

  bool _canSafelyReapplyRemotePage() {
    final saveState = ref.read(strategySaveStateProvider);
    if (saveState.storeOwned case final owned?) {
      return state.deletedPage == null &&
          !state.isApplyingPage &&
          state.transitionState == PageTransitionState.idle &&
          ref.read(editorHeldEntitiesProvider) != null &&
          !owned.canvasAheadOfStore;
    }
    return state.deletedPage == null &&
        !state.isApplyingPage &&
        state.transitionState == PageTransitionState.idle &&
        ref.read(editorHeldEntitiesProvider) != null &&
        !saveState.isDirty &&
        !saveState.isSaving &&
        !saveState.hasPendingCloudSync;
  }

  void _requestRemoteRehydrate(String pageId) {
    if (_canSafelyReapplyRemotePage()) {
      unawaited(_reapplyRemotePage(pageId));
    } else {
      _pendingRemoteReapply = true;
      _checkActivePageOnServer();
    }
  }

  /// A replace of the page on screen is waiting. If it waits on work for a
  /// page a teammate deleted, the user is told now, unless they are
  /// mid-gesture: the gesture ending asks again.
  void _checkActivePageOnServer() {
    if (state.isApplyingPage ||
        state.transitionState != PageTransitionState.idle ||
        ref.read(editorBusyProvider)) {
      return;
    }
    _deletedPageHoldsWork();
  }

  /// Whether the canvas is on a page a teammate deleted, holding work the
  /// server never got. That work can never be sent, so waiting for it would
  /// wait forever and replacing the page would drop it unseen: the user is
  /// told first ([StrategyPageSessionState.deletedPage]). Checked before the
  /// canvas leaves the page, and while a replace of it waits. With nothing
  /// unsent, the unsaved mark its edits left is stale and is dropped.
  bool _deletedPageHoldsWork() {
    if (state.deletedPage != null) return true;
    final pageId = state.activePageId;
    final strategy = ref.read(strategyProvider);
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (pageId == null ||
        !strategy.isOpen ||
        editPathOf(ref, strategy) != StrategySource.cloud ||
        snapshot == null ||
        snapshot.header.publicId != strategy.strategyId ||
        snapshot.pages.any((page) => page.publicId == pageId) ||
        _lastHydratedRemotePageKey?.pageId != pageId) {
      return false;
    }
    if (ref.read(strategySaveStateProvider).storeOwned != null) {
      switch (ref.read(storeWorkPagesProvider)) {
        case AsyncData(:final value)
            when value != null && !value.contains(pageId):
          return false;
        case AsyncData():
          break;
        case _:
          return false;
      }
    } else {
      ref.read(strategySaveStateProvider.notifier).clearStaleCloudMark();
      return false;
    }
    final lastSeen = _lastAppliedRemoteSnapshot?.pages
        .where((page) => page.publicId == pageId)
        .firstOrNull;
    state = state.copyWith(
      deletedPage: (
        pageId: pageId,
        name: lastSeen?.name ??
            ref.read(l10nProvider).strategyMsgDeletedPageFallbackName,
      ),
    );
    _pageOffTheList = pageId;
    return true;
  }

  /// Lets the deleted page on screen go, with the unsaved work on it, and
  /// puts a page the server has on screen. Returns false, staying on the
  /// deleted page, while some of that work is still on its way and cannot be
  /// taken back, or if no other page could be loaded.
  Future<bool> leaveDeletedPage() async {
    final deleted = state.deletedPage;
    final strategyId = ref.read(strategyProvider).strategyId;
    if (deleted == null || strategyId == null) return false;
    final withdrawn = switch (ref.read(storeOwnedProvider)) {
      final owned? when ref.read(storeOwnedOpenProvider) => switch (
            await ref.read(storeOwnedProvider.notifier).inTurn(
                  () => discardPageWork(
                    owned.store,
                    owned.reader,
                    owned.strategyId,
                    deleted.pageId,
                  ),
                )) {
          ChoiceSaved() || NothingHeld() => true,
          ChoiceNotSaved() || ChoiceInDoubt() => false,
        },
      _ => true,
    };
    if (!withdrawn || state.deletedPage != deleted) return false;
    // Images only that work placed have nothing left to show them.
    unawaited(ref
        .read(cloudMediaUploadQueueProvider.notifier)
        .recheckAfterDiscardedWork(strategyId));
    // A read that failed earlier would otherwise fail every retry.
    final remote = ref.read(remoteEditorSnapshotProvider.notifier);
    await remote.refresh();
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    final target =
        snapshot == null ? null : _resolveHydrationTargetPage(snapshot);
    if (target == null || state.deletedPage != deleted) return false;
    // Loaded here, not through the reapply that waits for pending cloud
    // work: work queued for other pages is not on this canvas, and the
    // deleted page must not stay editable while it waits. If the page is
    // back (restored meanwhile), this is its server copy, without the
    // discarded work.
    try {
      await remote.setActivePage(target);
      final source = _resolvePageSource(strategyId, StrategySource.cloud);
      final pageData = await source.loadPage(target);
      if (state.deletedPage != deleted) return false;
      await _applyLoadedPageData(
        pageData,
        strategyId: strategyId,
        source: StrategySource.cloud,
        loadedRemoteSnapshot: source.loadedRemoteSnapshot,
      );
    } catch (error, stackTrace) {
      AppErrorReporter.reportError(
        'Could not load a page to replace the deleted one.',
        error: error,
        stackTrace: stackTrace,
        source: 'strategy_page_session:leave_deleted_page',
        promptUser: false,
      );
      return false;
    }
    ref.read(strategySaveStateProvider.notifier).clearStaleCloudMark();
    _pageOffTheList = null;
    state = state.copyWith(clearDeletedPage: true);
    return true;
  }

  Future<RestoreResult> _restoreDeletedPageInStore(
    DeletedPage deleted,
  ) async {
    switch (await ref.read(storePageStructureProvider).restorePage(
      deleted.pageId,
    )) {
      case PageRestored():
        await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
        if (state.deletedPage == deleted) {
          state = state.copyWith(clearDeletedPage: true);
        }
        return const RestoreQueued();
      case PageNotRestorable():
        return const RestoreGone();
      case RestoreNotSaved(:final face):
        ref.read(storeEditNoticeProvider)(face);
        return const RestoreToldWhy();
      case RestoreInDoubt():
        ref.read(storeEditNoticeProvider)(const PageChangeInDoubtFace());
        return const RestoreToldWhy();
    }
  }

  EditRefusedWithReason? _restoreRefusal() =>
      switch (editGateOf(ref.container, allows: (can) => can.canAddPage)) {
        final EditRefusedWithReason why => why,
        EditRefusedWithoutReason() || EditAllowed() => null,
      };

  Future<RestoreResult> restoreDeletedPage() async {
    final deleted = state.deletedPage;
    final strategyId = ref.read(strategyProvider).strategyId;
    if (deleted == null || strategyId == null) return const RestoreFailed();
    switch (_restoreRefusal()) {
      case EditRefusedViewOnly():
        return const RestoreViewOnly();
      case EditRefusedAccessLost():
        return const RestoreAccessLost();
      case null:
    }
    return ref.read(storeOwnedOpenProvider)
        ? _restoreDeletedPageInStore(deleted)
        : const RestoreFailed();
  }

  /// Brings [pageId] back from the server's trash, from Recently deleted: at
  /// the place it was deleted from, with everything on it. Changes to it the
  /// server refused while it was in the trash are sent again, once any
  /// still on their way have been answered, and again once the page's
  /// queued sends have gone: a send whose answer was lost replays under its
  /// own op id, and may bring back the refusal. Refusals not answered in
  /// time stay in the sync status, where Keep mine sends them.
  Future<DeletedPageRestore> restorePageFromTrash(String pageId) async {
    final strategyId = ref.read(strategyProvider).strategyId;
    if (strategyId == null) return DeletedPageRestore.failed;
    if (_restoreRefusal() case final refusal?) {
      ref.read(storeEditNoticeProvider)(switch (refusal) {
        EditRefusedViewOnly() => const PageRestoreViewOnlyFace(),
        EditRefusedAccessLost() => const PageRestoreAccessLostFace(),
      });
      return DeletedPageRestore.toldWhy;
    }
    if (ref.read(storeOwnedOpenProvider)) {
      final restored =
          await ref.read(storePageStructureProvider).restorePage(pageId);
      switch (restored) {
        case PageRestored():
          return DeletedPageRestore.restored;
        case PageNotRestorable():
          return DeletedPageRestore.gone;
        case RestoreNotSaved(:final face):
          ref.read(storeEditNoticeProvider)(face);
          return DeletedPageRestore.toldWhy;
        case RestoreInDoubt():
          ref.read(storeEditNoticeProvider)(const PageChangeInDoubtFace());
          unawaited(ref.read(remoteEditorSnapshotProvider.notifier).refresh());
          return DeletedPageRestore.toldWhy;
      }
    }
    return DeletedPageRestore.failed;
  }

  Future<void> _reapplyRemotePage(String pageId) async {
    if (_remoteReapplyInFlight || !_canSafelyReapplyRemotePage()) {
      _pendingRemoteReapply = true;
      return;
    }
    final strategy = ref.read(strategyProvider);
    final strategyId = strategy.strategyId;
    if (!strategy.isOpen ||
        editPathOf(ref, strategy) != StrategySource.cloud ||
        strategyId == null) return;
    final generation = _pageSessionGeneration;
    final startingPageId = state.activePageId;
    // The clean canvas is about to consume the server copy. A previously
    // scheduled diff must not re-author that already-saved work while loading.
    ref.read(strategyProvider.notifier).consumeScheduledCloudPageSync();
    _remoteReapplyInFlight = true;
    _pendingRemoteReapply = false;
    try {
      if (ref.read(storeOwnedProvider)?.strategyId == strategyId) {
        await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
        if (_disposed || generation != _pageSessionGeneration) return;
      }
      final source = _resolvePageSource(strategyId, StrategySource.cloud);
      final pageData = await source.loadPage(pageId);
      if (_disposed || generation != _pageSessionGeneration) return;
      if (source.loadedRemoteSnapshot?.header.publicId != strategyId) return;
      bool canApply() {
        if (_disposed || generation != _pageSessionGeneration) return false;
        final current = ref.read(strategyProvider);
        if (!current.isOpen ||
            current.strategyId != strategyId ||
            editPathOf(ref, current) != StrategySource.cloud ||
            state.activePageId != startingPageId) return false;
        // Loading yields. A new gesture, local commit, or newer remote
        // snapshot may have arrived since the request started.
        final loadedKey = _buildRemotePageHydrationKey(
          source.loadedRemoteSnapshot!,
          pageId,
        );
        if (!_canSafelyReapplyRemotePage() ||
            loadedKey != _currentRemotePageHydrationKey(pageId)) {
          _pendingRemoteReapply = true;
          return false;
        }
        return true;
      }

      final loadedSnapshot = source.loadedRemoteSnapshot!;
      final alreadyOnScreen =
          _lastHydratedRemotePageKey?.strategyPublicId == strategyId &&
              _lastHydratedRemotePageKey?.pageId == pageId &&
              ref.read(activePageLiveSyncProvider).hydratedPageId == pageId;
      if (alreadyOnScreen) {
        if (canApply()) {
          _mergeRemotePage(
            pageData,
            strategyId: strategyId,
            snapshot: loadedSnapshot,
          );
        }
        return;
      }
      await _applyLoadedPageData(
        pageData,
        strategyId: strategyId,
        source: StrategySource.cloud,
        loadedRemoteSnapshot: loadedSnapshot,
        // Replacing the page (say a teammate deleted the one on screen)
        // clears everything, so it waits until nothing is mid-way.
        canApply: () {
          if (ref.read(editorBusyProvider)) {
            _remoteChangeWaitsForEditor = true;
            return false;
          }
          if (_deletedPageHoldsWork()) return false;
          return canApply();
        },
      );
    } finally {
      _remoteReapplyInFlight = false;
      if (!_disposed) _resumePendingRemoteReapplyIfPossible();
    }
  }

  /// Brings the page on screen up to [snapshot] item by item, leaving what
  /// the user is in the middle of changing. A held item's change applies once
  /// the hold ends. [holding] defaults to what the editor holds now;
  /// [preservedMetadata] is as for [_applyLoadedPageData].
  void _mergeRemotePage(
    StrategyEditorPageData pageData, {
    required String strategyId,
    required RemoteEditorSnapshot snapshot,
    Set<String>? holding,
    ({MapValue? map, StrategyThemeState? theme})? preservedMetadata,
  }) {
    final pageId = pageData.pageId;
    final liveSync = ref.read(activePageLiveSyncProvider.notifier);
    final kept = preservedMetadata ?? _pickedOnCanvas();
    // Marks these writes as the server's, not edits to send back.
    state = state.copyWith(isApplyingPage: true);
    final Set<EntitySyncKey> heldBack;
    try {
      heldBack = mergeRemoteStrategyEditorPageData(
        ref,
        pageData,
        changed: liveSync.remoteChangesSinceHydration(snapshot, pageId),
        holding: holding ?? ref.read(editorHeldEntitiesProvider)!,
        themeProfileId: kept?.theme != null
            ? kept!.theme!.profileId
            : _resolveThemeProfileId(StrategySource.cloud, strategyId),
        themeOverridePalette: kept?.theme != null
            ? kept!.theme!.overridePalette
            : _resolveThemeOverridePalette(StrategySource.cloud, strategyId),
        mapOverride: kept?.map,
      );
    } finally {
      state = state.copyWith(isApplyingPage: false);
    }
    liveSync.markPageHydrated(
      strategyPublicId: strategyId,
      pageId: pageId,
      snapshot: snapshot,
      keepBaseFor: heldBack,
    );
    _lastAppliedRemoteSnapshot = snapshot;
    _updateHydrationBookkeeping(
      pageId,
      hydrationKey: _buildRemotePageHydrationKey(snapshot, pageId),
    );
    if (heldBack.isNotEmpty) _remoteChangeWaitsForEditor = true;
  }

  String? _resolveHydrationTargetPage(RemoteEditorSnapshot snapshot) {
    if (snapshot.pages.isEmpty) {
      return null;
    }

    final activePageId = state.activePageId;
    if (activePageId != null &&
        snapshot.pages.any((page) => page.publicId == activePageId)) {
      return activePageId;
    }
    // The page the snapshot opened on: the first one the pages bar lists
    // (see RemoteEditorSnapshotNotifier), which a page deleted here is not.
    final opened = snapshot.activePage?.page.publicId;
    if (opened != null &&
        snapshot.pages.any((page) => page.publicId == opened)) {
      return opened;
    }

    final pages = [...snapshot.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    return pages.first.publicId;
  }

  void _updateHydrationBookkeeping(
    String pageId, {
    _RemotePageHydrationKey? hydrationKey,
  }) {
    final key = hydrationKey ?? _currentRemotePageHydrationKey(pageId);
    if (key == null) {
      return;
    }
    _lastHydratedRemotePageKey = key;
  }

  _RemotePageHydrationKey? _currentRemotePageHydrationKey(String pageId) {
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    if (snapshot == null) {
      return null;
    }
    return _buildRemotePageHydrationKey(snapshot, pageId);
  }

  _RemotePageHydrationKey? _buildRemotePageHydrationKey(
    RemoteEditorSnapshot snapshot,
    String pageId,
  ) {
    RemotePage? page;
    for (final candidate in snapshot.pages) {
      if (candidate.publicId == pageId) {
        page = candidate;
        break;
      }
    }
    if (page == null) {
      return null;
    }
    final pageSnapshot = snapshot.activePage;
    if (pageSnapshot == null || pageSnapshot.page.publicId != pageId) {
      return null;
    }

    final elements = [
      ...snapshot.elementsByPage[pageId] ?? const <RemoteElement>[]
    ]..sort(_compareRemoteElements);
    final lineups = [
      ...snapshot.lineupsByPage[pageId] ?? const <RemoteLineup>[]
    ]..sort(_compareRemoteLineups);
    final assets = snapshot.assetsById.values.toList()
      ..sort((a, b) => a.publicId.compareTo(b.publicId));

    final header = snapshot.header;
    final fingerprint = jsonEncode({
      'strategy': {
        'mapData': header.mapData,
        'themeProfileId': header.themeProfileId,
        'themeOverridePalette': header.themeOverridePalette,
      },
      'page': {
        'publicId': page.publicId,
        'name': page.name,
        'sortIndex': page.sortIndex,
        'isAttack': page.isAttack,
        'revision': page.revision,
        'contentRevision': pageSnapshot.content.revision,
        'settings': pageSnapshot.content.settings,
      },
      'elements': [
        for (final element in elements)
          {
            'publicId': element.publicId,
            'elementType': element.elementType,
            'payload': element.payload,
            'sortIndex': element.sortIndex,
            'revision': element.revision,
            'deleted': element.deleted,
          },
      ],
      'lineups': [
        for (final lineup in lineups)
          {
            'publicId': lineup.publicId,
            'payload': lineup.payload,
            'sortIndex': lineup.sortIndex,
            'revision': lineup.revision,
            'deleted': lineup.deleted,
          },
      ],
      'assets': [
        for (final asset in assets)
          {
            'publicId': asset.publicId,
            'fileExtension': asset.fileExtension,
            'mimeType': asset.mimeType,
            'width': asset.width,
            'height': asset.height,
            'url': asset.url,
            'legacyStoragePath': asset.legacyStoragePath,
          },
      ],
    });

    return _RemotePageHydrationKey(
      strategyPublicId: snapshot.header.publicId,
      pageId: pageId,
      fingerprint: fingerprint,
    );
  }

  int _compareRemoteElements(RemoteElement a, RemoteElement b) {
    final sortCompare = a.sortIndex.compareTo(b.sortIndex);
    if (sortCompare != 0) {
      return sortCompare;
    }
    return a.publicId.compareTo(b.publicId);
  }

  int _compareRemoteLineups(RemoteLineup a, RemoteLineup b) {
    final sortCompare = a.sortIndex.compareTo(b.sortIndex);
    if (sortCompare != 0) {
      return sortCompare;
    }
    return a.publicId.compareTo(b.publicId);
  }

  void redrawFromStore() {
    _pendingRemoteReapply = true;
    _resumePendingRemoteReapplyIfPossible();
  }

  void _resumePendingRemoteReapplyIfPossible() {
    if (_disposed || _remoteReapplyInFlight || !_pendingRemoteReapply) {
      return;
    }
    if (!_canSafelyReapplyRemotePage()) {
      _checkActivePageOnServer();
      return;
    }
    _pendingRemoteReapply = false;
    final snapshot = ref.read(remoteEditorSnapshotProvider).valueOrNull;
    final pageId =
        snapshot == null ? null : _resolveHydrationTargetPage(snapshot);
    if (pageId != null) {
      unawaited(
        _reapplyRemotePage(pageId),
      );
    }
  }

  Map<String, PlacedWidget> _snapshotAllPlaced() {
    final map = <String, PlacedWidget>{};
    for (final agent in ref.read(agentProvider)) {
      map[agent.id] = agent;
    }
    for (final ability in ref.read(abilityProvider)) {
      map[ability.id] = ability;
    }
    for (final text in ref.read(textProvider)) {
      map[text.id] = text;
    }
    for (final image in ref.read(placedImageProvider).images) {
      map[image.id] = image;
    }
    final currentMap = ref.read(mapProvider).currentMap;
    for (final utility in ref.read(utilityProvider)) {
      // A door turns in its own layer.
      if (mapDoorOfRow(utility, currentMap) == null) map[utility.id] = utility;
    }
    return map;
  }

  Set<String> _changedDoors() => changedMapDoors(
        ref.read(utilityProvider),
        ref.read(mapProvider).currentMap,
      );

  List<PageTransitionEntry> _diffToTransitions(
    Map<String, PlacedWidget> previous,
    Map<String, PlacedWidget> next,
  ) =>
      TransitionPlanner.diff(previous, next);
}
