import 'package:flutter/material.dart';
import 'package:icarus/strategy/local_open_failed.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/community_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/collab/strategy_copy_provider.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/cloud_strategy_export.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy_view.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/move_to_folder.dart';
import 'package:icarus/widgets/community/community_link.dart';
import 'package:icarus/widgets/dialogs/community/post_to_community_dialog.dart';
import 'package:icarus/widgets/dialogs/share_links_dialog.dart';
import 'package:icarus/widgets/dialogs/strategy/delete_strategy_alert_dialog.dart';
import 'package:icarus/widgets/dialogs/strategy/rename_strategy_dialog.dart';
import 'package:icarus/widgets/drag_tilt_feedback.dart';
import 'package:icarus/widgets/drop_insertion_indicator.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:icarus/widgets/role_badge.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile_sections.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const double strategyTileGridSpacing = 20;
const double strategyTileGutterOutset = strategyTileGridSpacing / 2;
const double strategyTileMainAxisExtent = 250;
const double strategyTileGridMainAxisExtent =
    strategyTileMainAxisExtent + strategyTileGridSpacing;
const double strategyTileOuterRadius = 16;
const double strategyTileInnerPadding = 8;
const double strategyTileInnerRadius =
    strategyTileOuterRadius - strategyTileInnerPadding;

class StrategyTile extends ConsumerStatefulWidget {
  const StrategyTile.local({
    super.key,
    required this.localStrategy,
    this.showDeviceBadge = false,
  })  : cloudStrategy = null,
        canRename = true,
        canDuplicate = true,
        canDelete = true,
        canMove = true;

  const StrategyTile.cloud({
    super.key,
    required this.cloudStrategy,
    required this.canRename,
    required this.canDuplicate,
    required this.canDelete,
    required this.canMove,
  })  : localStrategy = null,
        showDeviceBadge = false;

  final LocalStrategySummary? localStrategy;

  /// Marks a local strategy as not being in the cloud. Only meaningful while
  /// the cloud is reachable; signed out, every strategy is on this device.
  final bool showDeviceBadge;
  final CloudStrategyEntry? cloudStrategy;
  final bool canRename;
  final bool canDuplicate;
  final bool canDelete;
  final bool canMove;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _StrategyTileState();
}

class StrategyTileActionsButton extends StatelessWidget {
  const StrategyTileActionsButton({
    super.key,
    required this.strategyName,
    required this.onPressed,
  });

  final String strategyName;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.strategyTileMoreActions(strategyName);
    return Semantics(
      label: label,
      button: true,
      onTap: onPressed,
      excludeSemantics: true,
      child: ShadIconButton.secondary(
        width: 28,
        height: 28,
        onPressed: onPressed,
        icon: const Icon(LucideIcons.ellipsisVertical),
      ),
    );
  }
}

class StrategyTileMenuActionSemantics extends StatelessWidget {
  const StrategyTileMenuActionSemantics({
    super.key,
    required this.label,
    required this.enabled,
    required this.onPressed,
    required this.child,
  });

  final String label;
  final bool enabled;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      onTap: onPressed,
      excludeSemantics: true,
      child: child,
    );
  }
}

const double _ringWidth = 2;

class _StrategyTileState extends ConsumerState<StrategyTile> {
  bool _isHovered = false;
  bool _isLoading = false;
  bool _menuButtonWasOpenOnPointerDown = false;
  DropInsertionSide? _pinnedDropSide;

  final ShadContextMenuController _menuButtonController =
      ShadContextMenuController();
  final ShadContextMenuController _rightClickMenuController =
      ShadContextMenuController();
  final DragTiltController _dragTiltController = DragTiltController();

  bool get _isCloud => widget.cloudStrategy != null;
  bool get _canShare => _isCloud && widget.cloudStrategy?.role == 'owner';

  /// The Community post this strategy is the user's copy of, if it is one.
  String? get _copiedFromPost => _isCloud
      ? ref.watch(communityPostByCopyProvider.select((m) => m[_strategyId]))
      : null;
  String get _strategyId =>
      widget.localStrategy?.id ?? widget.cloudStrategy!.strategy.id;
  String get _strategyName =>
      widget.localStrategy?.name ?? widget.cloudStrategy!.strategy.name;
  String? get _folderId => _isCloud
      ? widget.cloudStrategy!.strategy.folderID
      : widget.localStrategy!.folderId;
  GridItem get _gridItem => _isCloud
      ? StrategyItem.cloud(_strategyId)
      : StrategyItem.local(_strategyId);
  MapValue? get _mapValue =>
      widget.localStrategy?.mapData ?? widget.cloudStrategy?.strategy.mapData;
  bool get _isAttack {
    final strategy = widget.localStrategy;
    if (strategy != null) return strategy.opensOnAttack;
    return widget.cloudStrategy?.attackLabel != 'Defend';
  }

  StrategyTileViewData get _viewData => widget.localStrategy != null
      ? StrategyTileViewData.fromStrategy(widget.localStrategy!, context.l10n)
      : StrategyTileViewData.fromCloudEntry(
          widget.cloudStrategy!,
          context.l10n,
        );

  @override
  void dispose() {
    _menuButtonController.dispose();
    _rightClickMenuController.dispose();
    super.dispose();
  }

  void _closeMenus() {
    _menuButtonController.hide();
    _rightClickMenuController.hide();
  }

  void _handleMenuButtonPressed() {
    if (_menuButtonWasOpenOnPointerDown) {
      _menuButtonWasOpenOnPointerDown = false;
      _closeMenus();
      return;
    }

    _menuButtonController.show();
  }

  @override
  Widget build(BuildContext context) {
    final viewData = _viewData;
    final id = _strategyId;
    final isPinned =
        ref.watch(pinnedItemsProvider.select((pins) => pins.containsKey(id)));
    final menuItems = _buildMenuItems(isPinned: isPinned);
    // Moving to the cloud, it can't be opened, changed or moved elsewhere.
    final isMoving = !_isCloud &&
        ref.watch(movingToCloudProvider.select((ids) => ids.contains(id)));
    final stoppedSyncing = _isCloud &&
        ref.watch(storeAccountWorkProvider.select((work) => work.any(
            (work) => work.strategyId == id && isStoppedHere(work.ahead))));
    final needsConnection = _needsConnection;
    final isPosted = _canShare &&
        ref.watch(
          myPostsByStrategyProvider.select((posts) => posts.containsKey(id)),
        );
    final isCommunityCopy = _copiedFromPost != null;

    final tile = DragTarget<GridItem>(
      onWillAcceptWithDetails: (details) {
        final item = details.data;
        return item is StrategyItem &&
            item.strategyId != id &&
            isPinned &&
            ref.read(pinnedItemsProvider).containsKey(item.strategyId);
      },
      onMove: (details) {
        final item = details.data;
        final nextSide = item is StrategyItem &&
                item.strategyId != id &&
                isPinned &&
                ref.read(pinnedItemsProvider).containsKey(item.strategyId)
            ? resolveDropInsertionSide(
                context: context,
                globalOffset: details.offset,
                current: _pinnedDropSide,
              )
            : null;
        if (nextSide != _pinnedDropSide) {
          setState(() => _pinnedDropSide = nextSide);
        }
      },
      onLeave: (_) {
        if (_pinnedDropSide != null) {
          setState(() => _pinnedDropSide = null);
        }
      },
      onAcceptWithDetails: (details) async {
        final item = details.data;
        if (item is! StrategyItem) return;

        // Commit whatever the indicator was showing so the drop always
        // matches what the user saw.
        final insertionSide = _pinnedDropSide ??
            resolveDropInsertionSide(
              context: context,
              globalOffset: details.offset,
            );
        if (mounted) {
          setState(() => _pinnedDropSide = null);
        }
        if (insertionSide == null) return;

        await ref.read(pinnedItemsProvider.notifier).movePin(
              id: item.strategyId,
              targetId: id,
              insertAfterTarget: insertionSide == DropInsertionSide.after,
            );
      },
      builder: (context, candidateData, rejectedData) {
        final pinned = ref.read(pinnedItemsProvider);
        final isPinDropTarget = candidateData.any(
          (item) =>
              item is StrategyItem &&
              item.strategyId != id &&
              isPinned &&
              pinned.containsKey(item.strategyId),
        );

        return Padding(
          padding: const EdgeInsets.all(strategyTileGutterOutset),
          child: Draggable<GridItem>(
            data: _isCloud
                ? StrategyItem.cloud(_strategyId)
                : StrategyItem.local(_strategyId),
            // A finger on a card scrolls the library; it never picks the card up.
            maxSimultaneousDrags:
                widget.canMove && !isMoving && !FormFactor.of(context).isTouch
                    ? null
                    : 0,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragUpdate: (details) =>
                _dragTiltController.addDelta(details.delta.dx),
            feedback: TiltDragFeedback(
              controller: _dragTiltController,
              child: StrategyTileDragPreview(data: viewData),
            ),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _isHovered = true),
              onExit: (_) => setState(() => _isHovered = false),
              child: AbsorbPointer(
                absorbing: _isLoading || isMoving,
                child: ContextMenuRegion(
                  controller: _rightClickMenuController,
                  items: menuItems,
                  child: GestureDetector(
                    onTap: () => _openStrategy(context),
                    child: Builder(
                      builder: (context) {
                        final dropSide = _pinnedDropSide;
                        final slotKey = dropSide == null
                            ? null
                            : dropInsertionSlotKey(
                                itemId: id,
                                side: dropSide,
                                pinnedOrder: pinnedIdsInManualOrder(pinned),
                              );
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            // The ring is the outer box showing through a
                            // 2px inset: flat zinc at rest, and on hover the
                            // lit violet gradient, since a Border cannot
                            // take a gradient.
                            AnimatedContainer(
                                duration: const Duration(milliseconds: 100),
                                curve: Settings.easeOut,
                                decoration: BoxDecoration(
                                  color: Settings.tacticalVioletTheme.border,
                                  gradient: !isPinDropTarget && _isHovered
                                      ? Settings.raisedPrimaryFill
                                      : null,
                                  borderRadius: BorderRadius.circular(
                                      strategyTileOuterRadius),
                                ),
                                padding: const EdgeInsets.all(_ringWidth),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color:
                                        ShadTheme.of(context).colorScheme.card,
                                    borderRadius: BorderRadius.circular(
                                        strategyTileOuterRadius - _ringWidth),
                                  ),
                                  padding: const EdgeInsets.all(8 - _ringWidth),
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: StrategyTileThumbnail(
                                          assetPath: viewData.thumbnailAsset,
                                          borderRadius: strategyTileInnerRadius,
                                          overlay: isMoving
                                              ? const MovingToCloudBadge()
                                              : stoppedSyncing
                                                  ? const StoppedSyncingBadge()
                                                  : needsConnection
                                                      ? const NeedsConnectionBadge()
                                                      : widget.showDeviceBadge
                                                          ? const DeviceOnlyBadge()
                                                          : viewData
                                                                  .sharedBadge ??
                                                              (isPosted
                                                                  ? const CommunityPostedBadge()
                                                                  : isCommunityCopy
                                                                      ? const CommunityCopyBadge()
                                                                      : null),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Expanded(
                                        child: StrategyTileDetails(
                                          data: viewData,
                                          borderRadius: strategyTileInnerRadius,
                                        ),
                                      ),
                                    ],
                                  ),
                                )),
                            if (isPinned)
                              Align(
                                alignment: Alignment.topLeft,
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Settings
                                          .tacticalVioletTheme.background
                                          .withValues(alpha: 0.78),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color:
                                            Settings.tacticalVioletTheme.border,
                                      ),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(5),
                                      child: Icon(LucideIcons.pin, size: 15),
                                    ),
                                  ),
                                ),
                              ),
                            Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: ContextMenuRegion(
                                  controller: _menuButtonController,
                                  items: menuItems,
                                  child: Listener(
                                    onPointerDown: (_) {
                                      _menuButtonWasOpenOnPointerDown =
                                          _menuButtonController.isOpen;
                                    },
                                    child: ShadIconButton.secondary(
                                      width: 28,
                                      height: 28,
                                      onPressed: _handleMenuButtonPressed,
                                      icon: const Icon(
                                          LucideIcons.ellipsisVertical),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (dropSide != null && slotKey != null)
                              Positioned.fill(
                                child: DropInsertionIndicator(
                                  key: ValueKey(slotKey),
                                  slotKey: slotKey,
                                  side: dropSide,
                                  // Matches the grid spacing in FolderContent
                                  // so the caret sits centered in the gutter.
                                  gap: strategyTileGridSpacing,
                                  topInset: 6,
                                  bottomInset: 6,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      curve: Settings.easeOut,
      // Dimmed like a move: readable, plainly not available.
      opacity: isMoving || needsConnection ? movingToCloudOpacity : 1,
      child: tile,
    );
  }

  /// A cloud action while the library shows this computer's copy: refused
  /// at once, with the reason. Each of these needs the server.
  bool _refusedOffline() =>
      _isCloud &&
      refuseCloudChangeWhileOffline(
        ref.read(l10nProvider),
        ref.read(cloudLibraryShowsCopyProvider),
      );

  List<Widget> _buildMenuItems({required bool isPinned}) {
    final l10n = context.l10n;
    final id = _strategyId;
    return [
      ShadContextMenuItem(
        leading: Icon(isPinned ? LucideIcons.pinOff : LucideIcons.pin),
        child: Text(isPinned ? l10n.strategyTileUnpin : l10n.strategyTilePin),
        onPressed: () {
          _closeMenus();
          ref.read(pinnedItemsProvider.notifier).togglePin(id);
        },
      ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.pencil),
        enabled: widget.canRename,
        onPressed: widget.canRename
            ? () {
                _closeMenus();
                if (_refusedOffline()) return;
                _showRenameDialog();
              }
            : null,
        child: Text(l10n.commonRename),
      ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.copy),
        enabled: widget.canDuplicate,
        onPressed: widget.canDuplicate
            ? () {
                _closeMenus();
                if (_refusedOffline()) return;
                _duplicateStrategy();
              }
            : null,
        child: Text(l10n.strategyTileDuplicate),
      ),
      MoveToFolderMenuItem(
        item: _gridItem,
        name: _strategyName,
        currentFolderId: _folderId,
        enabled: widget.canMove,
        closeMenus: _closeMenus,
        refusedOffline: _refusedOffline,
      ),
      // Signed in, a strategy on this device can join the cloud library.
      if (widget.showDeviceBadge)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.cloudUpload),
          child: Text(l10n.strategyTileMoveToCloud),
          onPressed: () {
            _closeMenus();
            ref.read(moveToCloudProvider.notifier).moveStrategy(_strategyId);
          },
        ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.upload),
        child: Text(l10n.commonExport),
        onPressed: () {
          _closeMenus();
          if (_refusedOffline()) return;
          _exportStrategy();
        },
      ),
      if (_canShare)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.link2),
          child: Text(l10n.commonShare),
          onPressed: () {
            _closeMenus();
            if (_refusedOffline()) return;
            _showShareDialog();
          },
        ),
      if (_copiedFromPost case final postPublicId?)
        ShadContextMenuItem(
          key: const ValueKey('strategy-tile-open-community-post'),
          leading: const Icon(LucideIcons.arrowUpRight),
          child: Text(l10n.communityOpenThePost),
          onPressed: () {
            _closeMenus();
            ref.read(communityPostToOpenProvider.notifier).state = PostTapped(
              postPublicId,
              ref.read(strategyProvider.notifier).askedByTheUserNow(),
            );
          },
        ),
      if (_canShare)
        ShadContextMenuItem(
          key: const ValueKey('strategy-tile-post-to-community'),
          leading: const Icon(LucideIcons.globe),
          child: Text(l10n.communityPostToCommunity),
          onPressed: () {
            _closeMenus();
            if (_refusedOffline()) return;
            showPostToCommunityDialog(context, _strategyId);
          },
        ),
      if (_isCloud && !_canShare && isAtSharedRoot(ref))
        ShadContextMenuItem(
          key: const ValueKey('strategy-tile-leave'),
          leading: const Icon(LucideIcons.logOut),
          child: Text(l10n.commonLeave),
          onPressed: () {
            _closeMenus();
            if (_refusedOffline()) return;
            leaveSharedItem(
              context: context,
              ref: ref,
              targetType: 'strategy',
              targetPublicId: _strategyId,
              name: _strategyName,
            );
          },
        ),
      ShadContextMenuItem(
        leading: Icon(LucideIcons.trash2,
            color: Settings.tacticalVioletTheme.destructive),
        enabled: widget.canDelete,
        onPressed: widget.canDelete
            ? () {
                _closeMenus();
                if (_refusedOffline()) return;
                _showDeleteDialog();
              }
            : null,
        child: Text(l10n.commonDelete,
            style: TextStyle(color: Settings.tacticalVioletTheme.destructive)),
      ),
    ];
  }

  /// Offline, a cloud strategy this computer keeps no copy of can't open.
  bool get _needsConnection =>
      _isCloud &&
      ref.watch(cloudOfflineProvider) &&
      !ref.watch(strategyKeptOfflineProvider(_strategyId));

  Future<void> _openStrategy(BuildContext context) async {
    final asked = ref.read(strategyProvider.notifier).askedByTheUserNow();
    if (_isLoading) {
      return;
    }
    if (_isCloud &&
        ref.read(cloudOfflineProvider) &&
        !ref.read(strategyKeptOfflineProvider(_strategyId))) {
      Settings.showToast(
        message: stoppedHereWords(
              context.l10n,
              ref.read(storeAccountWorkProvider),
              _strategyId,
              canDuplicate: false,
            ) ??
            context.l10n.syncStatusStrategyNeedsConnection,
        // Not an error: the neutral surface, as for other offline refusals.
        backgroundColor: Settings.tacticalVioletTheme.secondary,
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final push = StrategyView.open(
        Navigator.of(context),
        asked: asked,
        initialStrategyId: _strategyId,
        initialStrategyName: _strategyName,
        initialStrategySource:
            _isCloud ? StrategySource.cloud : StrategySource.local,
        initialMapValue: _mapValue,
        initialIsAttack: _isAttack,
      );
      switch (push) {
        case Pushed(:final closed):
          await closed;
        case Refused():
          break;
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _duplicateStrategy() async {
    await ref.read(strategyProvider.notifier).duplicateStrategy(
          _strategyId,
          source: _isCloud ? StrategySource.cloud : StrategySource.local,
        );
  }

  Future<void> _exportStrategy() async {
    if (!ensureFeatureAvailable(ref, PlatformFeature.exportFiles)) return;

    if (_isCloud) {
      await runCloudStrategyExport(ref, _strategyId);
      return;
    }

    // The export saves the open canvas first, so it must be this
    // strategy's: not one the reader opened while this one loaded.
    final asked = ref.read(strategyProvider.notifier).askedByTheUserNow();
    switch (await openLocalOrSay(context, ref, _strategyId, asked: asked)) {
      case GaveWay() || Missing():
        return;
      case Changed():
        break;
    }
    await StrategyImportExportService(ref).exportFile(_strategyId);
  }

  Future<void> _showRenameDialog() async {
    await showShadDialog<void>(
      context: context,
      builder: (_) => RenameStrategyDialog(
        strategyId: _strategyId,
        currentName: _strategyName,
        source: _isCloud ? StrategySource.cloud : StrategySource.local,
      ),
    );
  }

  Future<void> _showShareDialog() async {
    await showShadDialog<void>(
      context: context,
      builder: (_) => ShareLinksDialog(
        targetType: 'strategy',
        targetPublicId: _strategyId,
        title: _strategyName,
      ),
    );
  }

  void _showDeleteDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => DeleteStrategyAlertDialog(
        strategyID: _strategyId,
        name: _strategyName,
        source: _isCloud ? StrategySource.cloud : StrategySource.local,
      ),
    );
  }
}
