import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/dialogs/share_links_dialog.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/library_export_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/services/cloud_needs_connection.dart';
import 'package:icarus/providers/pinned_items_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/library_export_incomplete.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/widgets/dialogs/delete_folder_alert_dialog.dart';
import 'package:icarus/widgets/drag_tilt_feedback.dart';
import 'package:icarus/widgets/drop_insertion_indicator.dart';
import 'package:icarus/widgets/folder_edit_dialog.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:icarus/widgets/overflow_tooltip_text.dart';
import 'package:icarus/widgets/role_badge.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/loading_spinner.dart';

const double folderCardHeight = 124;

/// Half the gutter between cards in the library grid. Baked into each
/// card's drop hit area so hovering the gap itself targets a card and the
/// insertion caret never has a dead zone between neighbors. FolderContent
/// lays cards out with zero grid spacing to compensate. It matches the
/// strategy tiles' gutter so folders and strategies share columns.
const double folderCardGutterOutset = strategyTileGutterOutset;

/// The card fills the width it is given, a column in the library grid.
/// The edit dialog's preview has no column, so it uses this width.
const double folderCardPreviewWidth = 232 + 2 * folderCardGutterOutset;
const double _pocketTop = 52;
const double _peekInset = 12;
const double _peekHeight = 82;
const double _agentIconSize = 22;
const double _agentRowSpacing = 4;

const List<AgentRole> _roleOrder = [
  AgentRole.duelist,
  AgentRole.initiator,
  AgentRole.controller,
  AgentRole.sentinel,
];

/// Derived, render-time summary of a folder's contents.
class FolderCardViewData {
  FolderCardViewData({
    required this.folder,
    required List<LocalStrategySummary> strategies,
    required this.folderCount,
    this.local,
  })  : strategyCount = strategies.length,
        mapPeeks = _collectMapPeeks(strategies),
        agentTypes = _collectAgents(strategies);

  /// A folder summarised elsewhere, e.g. by the cloud: counts, map peeks, and
  /// agents arrive ready-made instead of being derived from strategies here.
  FolderCardViewData.summary({
    required this.folder,
    required this.folderCount,
    this.strategyCount,
    List<MapValue> maps = const [],
    this.agentTypes = const [],
  })  : local = null,
        mapPeeks = [
          for (final map in maps.take(2))
            'assets/maps/thumbnails/${Maps.mapNames[map]}_thumbnail.webp',
        ];

  final Folder folder;

  final LocalFolderEntry? local;

  /// Null when the folder's strategies are not known here.
  final int? strategyCount;
  final int folderCount;

  /// Distinct map thumbnail assets, most used first, capped at 2.
  final List<String> mapPeeks;

  /// Agents across all strategies in tactical role order, then frequency.
  final List<AgentType> agentTypes;

  static List<String> _collectMapPeeks(
      List<LocalStrategySummary> strategies) {
    final counts = <MapValue, int>{};
    for (final strategy in strategies) {
      counts[strategy.mapData] = (counts[strategy.mapData] ?? 0) + 1;
    }
    final ordered = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return [
      for (final map in ordered.take(2))
        'assets/maps/thumbnails/${Maps.mapNames[map]}_thumbnail.webp',
    ];
  }

  static List<AgentType> _collectAgents(
      List<LocalStrategySummary> strategies) {
    final counts = <AgentType, int>{};
    for (final strategy in strategies) {
      for (final type in strategy.agentTypes) {
        counts[type] = (counts[type] ?? 0) + 1;
      }
    }

    int roleRank(AgentType type) {
      final role = AgentData.agents[type]?.role;
      final index = role == null ? _roleOrder.length : _roleOrder.indexOf(role);
      return index < 0 ? _roleOrder.length : index;
    }

    final ordered = counts.keys.toList()
      ..sort((a, b) {
        final byRole = roleRank(a).compareTo(roleRank(b));
        if (byRole != 0) return byRole;
        final byCount = counts[b]!.compareTo(counts[a]!);
        if (byCount != 0) return byCount;
        return AgentData.agents[a]!.name
            .toLowerCase()
            .compareTo(AgentData.agents[b]!.name.toLowerCase());
      });
    return ordered;
  }
}

class FolderCard extends ConsumerStatefulWidget {
  const FolderCard({
    super.key,
    required this.data,
    this.store = LibraryWorkspace.local,
    this.cloudRole,
    this.isDemo = false,
  });

  final FolderCardViewData data;

  /// Which library the folder belongs to. My Library lists both stores, so
  /// the card cannot infer this from the active workspace.
  final LibraryWorkspace store;

  /// The signed-in user's role on a cloud folder; null for local folders.
  final String? cloudRole;
  final bool isDemo;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _FolderCardState();
}

class _FolderCardState extends ConsumerState<FolderCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _openController;
  late final Animation<double> _open;
  bool _isHovered = false;
  bool _isMenuButtonHovered = false;
  bool _menuButtonWasOpenOnPointerDown = false;
  DropInsertionSide? _pinnedDropSide;
  final ShadContextMenuController _contextMenuController =
      ShadContextMenuController();
  final ShadContextMenuController _rightClickMenuController =
      ShadContextMenuController();
  final DragTiltController _dragTiltController = DragTiltController();

  Folder get _folder => widget.data.folder;
  bool get _isCloud => widget.store == LibraryWorkspace.cloud;

  /// Shared cloud folders can be opened but only their owner reshapes them.
  bool get _canManage => !_isCloud || widget.cloudRole == 'owner';

  // Moving to the cloud, it can't be opened, changed or moved elsewhere.
  // Read in build.
  bool _isMovingToCloud = false;

  @override
  void initState() {
    super.initState();
    _openController = AnimationController(
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
      vsync: this,
    );
    _open = CurvedAnimation(
      parent: _openController,
      curve: Settings.easeOut,
      reverseCurve: Settings.easeOut.flipped,
    );
  }

  @override
  void dispose() {
    _openController.dispose();
    _contextMenuController.dispose();
    _rightClickMenuController.dispose();
    super.dispose();
  }

  void _closeMenus() {
    _contextMenuController.hide();
    _rightClickMenuController.hide();
  }

  void _handleMenuButtonPressed() {
    if (_menuButtonWasOpenOnPointerDown) {
      _menuButtonWasOpenOnPointerDown = false;
      _closeMenus();
      return;
    }

    _contextMenuController.show();
  }

  Color get _baseColor =>
      _folder.customColor ??
      Folder.folderColorMap[_folder.color] ??
      Colors.grey;

  // Folder body tones: the raw preset colors are too loud for a large
  // surface, so they are pulled toward the workbench darks. The front
  // panel stays one step lighter than the back so the pocket reads.
  Color get _backTone => Color.lerp(_baseColor, const Color(0xff0c0c0e), 0.72)!;
  Color get _frontTone =>
      Color.lerp(_baseColor, const Color(0xff141416), 0.55)!;
  Color get _edgeTone => Color.lerp(_baseColor, Colors.white, 0.25)!;

  bool _isPinnedFolderReorderCandidate(
    GridItem item,
    Map<String, int> pinned,
    String id,
    bool isPinned,
  ) {
    return item is FolderItem &&
        item.folder.id != id &&
        isPinned &&
        pinned.containsKey(item.folder.id);
  }

  bool _isParentFolder(String folderId) {
    String? currentParentId = _folder.parentID;
    while (currentParentId != null) {
      if (currentParentId == folderId) return true;
      final folders = ref.read(folderProvider.notifier);
      final parentFolder = _isCloud
          ? folders.findCloudFolderByID(
              currentParentId,
              ref.read(cloudAllFoldersProvider).valueOrNull ?? const [],
            )
          : folders.findLocalFolderByID(currentParentId);
      currentParentId = parentFolder?.parentID;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final id = _folder.id;
    final isPinned =
        ref.watch(pinnedItemsProvider.select((pins) => pins.containsKey(id)));
    _isMovingToCloud = !_isCloud &&
        !widget.isDemo &&
        ref.watch(movingToCloudProvider.select((ids) => ids.contains(id)));

    // The DragTarget wraps the gutter padding (not just the card) so drops
    // register while hovering the gap between cards; the Draggable sits
    // inside so drags can only start from the card itself.
    return DragTarget<GridItem>(onWillAcceptWithDetails: (details) {
      final item = details.data;
      if (widget.isDemo || _isMovingToCloud) return false;
      if (!_canManage) return false;
      if (_movesToCloud(item)) return true;
      if (item.store != widget.store) return false;
      if (item is FolderItem) {
        return item.folder.id != id && !_isParentFolder(item.folder.id);
      }
      return true;
    }, onMove: (details) {
      final item = details.data;
      final pinned = ref.read(pinnedItemsProvider);
      final nextSide =
          _isPinnedFolderReorderCandidate(item, pinned, id, isPinned)
              ? resolveDropInsertionSide(
                  context: context,
                  globalOffset: details.offset,
                  current: _pinnedDropSide,
                )
              : null;
      if (nextSide != _pinnedDropSide) {
        setState(() => _pinnedDropSide = nextSide);
      }
    }, onLeave: (_) {
      if (_pinnedDropSide != null) {
        setState(() => _pinnedDropSide = null);
      }
      _syncOpenState(isDropTarget: false);
    }, onAcceptWithDetails: (details) async {
      if (widget.isDemo) return;
      final item = details.data;
      final pinned = ref.read(pinnedItemsProvider);
      if (item is FolderItem &&
          item.folder.id != id &&
          isPinned &&
          pinned.containsKey(item.folder.id)) {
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
              id: item.folder.id,
              targetId: id,
              insertAfterTarget: insertionSide == DropInsertionSide.after,
            );
        return;
      }

      if (_movesToCloud(item)) {
        final moves = ref.read(moveToCloudProvider.notifier);
        switch (item) {
          case StrategyItem(:final strategyId):
            await moves.moveStrategy(strategyId, cloudFolderId: _folder.id);
          case FolderItem(:final folder):
            await moves.moveFolder(folder.id, cloudParentId: _folder.id);
        }
        return;
      }

      if (item is StrategyItem) {
        await ref.read(strategyProvider.notifier).moveToFolder(
              strategyID: item.strategyId,
              parentID: _folder.id,
              source: item.store == LibraryWorkspace.cloud
                  ? StrategySource.cloud
                  : StrategySource.local,
            );
      } else if (item is FolderItem) {
        await ref.read(folderProvider.notifier).moveToFolder(
              folderID: item.folder.id,
              parentID: _folder.id,
              workspace: widget.store,
            );
      }
    }, builder: (context, candidateData, rejectedData) {
      final pinned = ref.read(pinnedItemsProvider);
      final isPinnedDropTarget = candidateData.any(
        (item) =>
            item is FolderItem &&
            item.folder.id != id &&
            isPinned &&
            pinned.containsKey(item.folder.id),
      );
      final isDropTarget = candidateData.isNotEmpty;
      final isMoveIntoFolderTarget = isDropTarget && !isPinnedDropTarget;
      _syncOpenState(isDropTarget: isMoveIntoFolderTarget);
      final menuItems = _buildMenuItems(isPinned: isPinned);
      final dropSide = _pinnedDropSide;
      final slotKey = dropSide == null
          ? null
          : dropInsertionSlotKey(
              itemId: id,
              side: dropSide,
              pinnedOrder: pinnedIdsInManualOrder(pinned),
            );

      return AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        curve: Settings.easeOut,
        opacity: _isMovingToCloud ? movingToCloudOpacity : 1,
        child: Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: folderCardGutterOutset),
          child: Draggable<GridItem>(
            feedback: TiltDragFeedback(
              controller: _dragTiltController,
              opacity: 0.9,
              child: _buildDragFeedback(),
            ),
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragUpdate: (details) =>
                _dragTiltController.addDelta(details.delta.dx),
            data: FolderItem(_folder, store: widget.store),
            // A finger on a card scrolls the library; it never picks the card up.
            maxSimultaneousDrags:
                _isMovingToCloud || FormFactor.of(context).isTouch ? 0 : null,
            child: AbsorbPointer(
              absorbing: _isMovingToCloud,
              child: MouseRegion(
                onEnter: (_) {
                  _isHovered = true;
                  _openController.forward();
                },
                onExit: (_) {
                  _isHovered = false;
                  if (candidateData.isEmpty) _openController.reverse();
                },
                cursor: SystemMouseCursors.click,
                child: ContextMenuRegion(
                  controller: _rightClickMenuController,
                  items: menuItems,
                  child: GestureDetector(
                    onTap: () {
                      if (widget.isDemo) return;
                      ref.read(folderProvider.notifier).openFolder(
                            folderId: _folder.id,
                            store: widget.store,
                          );
                    },
                    child: AnimatedBuilder(
                      animation: _open,
                      child: _buildFolderLabel(
                        isPinned: isPinned,
                        menuItems: menuItems,
                      ),
                      builder: (context, label) {
                        return Transform.scale(
                          scale:
                              isPinnedDropTarget ? 1 : 1 + 0.015 * _open.value,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              _buildFolderBody(
                                isMoveIntoFolderTarget: isMoveIntoFolderTarget,
                                label: label!,
                              ),
                              if (dropSide != null && slotKey != null)
                                Positioned.fill(
                                  child: DropInsertionIndicator(
                                    key: ValueKey(slotKey),
                                    slotKey: slotKey,
                                    side: dropSide,
                                    // Matches the grid gutter in FolderContent
                                    // so the caret sits centered in it.
                                    gap: 2 * folderCardGutterOutset,
                                    // Aligns with the folder body below the tab.
                                    topInset: 14,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  /// The folder opens on hover and when it is an active drop target.
  void _syncOpenState({required bool isDropTarget}) {
    final shouldOpen = _isHovered || isDropTarget;
    if (shouldOpen &&
        _openController.status != AnimationStatus.forward &&
        _openController.status != AnimationStatus.completed) {
      _openController.forward();
    } else if (!shouldOpen &&
        _openController.status != AnimationStatus.reverse &&
        _openController.status != AnimationStatus.dismissed) {
      _openController.reverse();
    }
  }

  Widget _buildFolderLabel({
    required bool isPinned,
    required List<ShadContextMenuItem> menuItems,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _buildNameRow(isPinned: isPinned, menuItems: menuItems),
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: _buildFooterRow(),
        ),
      ],
    );
  }

  Widget _buildFolderBody({
    required bool isMoveIntoFolderTarget,
    required Widget label,
  }) {
    final t = _open.value;
    final borderColor = isMoveIntoFolderTarget
        ? Colors.white
        : Colors.white.withValues(alpha: 0.10 + 0.15 * t);

    return SizedBox(
      width: double.infinity,
      height: folderCardHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 14,
            bottom: 0,
            child: CustomPaint(
              painter: _FolderBackPainter(
                color: _backTone,
                borderColor: borderColor,
              ),
            ),
          ),
          ..._buildMapPeeks(t),
          Positioned(
            left: 0,
            right: 0,
            top: _pocketTop,
            bottom: 0,
            child: Transform(
              alignment: Alignment.bottomCenter,
              // Squash slightly on open so the pocket appears to gape.
              transform: Matrix4.diagonal3Values(1.0, 1.0 - 0.045 * t, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  color: _frontTone,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 10,
                      offset: const Offset(0, -3),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                child: label,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildMapPeeks(double t) {
    final peeks = widget.data.mapPeeks;
    if (peeks.isEmpty) return const [];

    Widget photo(String asset) {
      return Container(
        height: _peekHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.asset(asset, fit: BoxFit.cover),
      );
    }

    if (peeks.length == 1) {
      return [
        Positioned(
          left: _peekInset,
          right: _peekInset,
          top: 22 - 14 * t,
          child: Transform.rotate(
            angle: -0.02 - 0.03 * t,
            child: photo(peeks[0]),
          ),
        ),
      ];
    }

    // Depth 0 is the front (most used) sheet. It stays anchored in the
    // pocket; only the sheets behind it rise on hover, so the contents
    // appear to slide up from behind the cover map.
    const tops = [22.0, 15.0, 9.0];
    const lifts = [0.0, 13.0, 17.0];
    const lefts = [-7.0, 7.0, 0.0];
    const restAngles = [-0.022, 0.022, -0.012];
    const openAngles = [0.0, 0.03, -0.022];

    return [
      for (var depth = peeks.length - 1; depth >= 0; depth--)
        Positioned(
          left: _peekInset + lefts[depth],
          right: _peekInset - lefts[depth],
          top: tops[depth] - lifts[depth] * t,
          child: Transform.rotate(
            angle: restAngles[depth] + openAngles[depth] * t,
            child: photo(peeks[depth]),
          ),
        ),
    ];
  }

  Widget _buildNameRow({
    required bool isPinned,
    required List<ShadContextMenuItem> menuItems,
  }) {
    return Row(
      children: [
        FolderIconView(
          iconId: _folder.iconId,
          color: _edgeTone,
          size: 16,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: OverflowTooltipText(
            _folder.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (isPinned) ...[
          const SizedBox(width: 4),
          Icon(
            LucideIcons.pin,
            color: Colors.white.withValues(alpha: 0.78),
            size: 13,
          ),
        ],
        _buildMenuButton(menuItems),
      ],
    );
  }

  Widget _buildFooterRow() {
    final agents = widget.data.agentTypes;
    final footerStyle = TextStyle(
      color: Colors.white.withValues(alpha: 0.55),
      fontSize: 11,
      fontWeight: FontWeight.w500,
    );
    if (_isMovingToCloud) {
      return Row(
        children: [
          SizedBox.square(
            dimension: 10,
            child: LoadingSpinner(
              strokeWidth: 1.5,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 6),
          Text(context.l10n.folderCardMovingToCloud, style: footerStyle),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: agents.isEmpty
              ? Text(
                  switch (widget.data.strategyCount) {
                    null => '',
                    0 => context.l10n.folderCardEmpty,
                    final count => context.l10n.folderCardStrategyCount(count),
                  },
                  style: footerStyle,
                )
              : _AgentComposition(agents: agents),
        ),
        // Signed in, a folder only on this computer says so, as local
        // strategies do.
        if (!_isCloud &&
            !widget.isDemo &&
            ref.watch(isCloudWorkspaceAvailableProvider)) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: context.l10n.folderCardLocalOnlyTooltip,
            child: Icon(
              LucideIcons.monitor,
              size: 13,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ],
        if ((widget.data.strategyCount ?? 0) > 0 ||
            widget.data.folderCount > 0) ...[
          const SizedBox(width: 6),
          _CountBadge(
            strategyCount: widget.data.strategyCount ?? 0,
            folderCount: widget.data.folderCount,
          ),
        ],
      ],
    );
  }

  Widget _buildMenuButton(List<ShadContextMenuItem> menuItems) {
    final backgroundAlpha = _isMenuButtonHovered ? 0.16 : 0.04;
    final iconAlpha = _isMenuButtonHovered ? 0.96 : 0.74;

    return ContextMenuRegion(
      controller: _contextMenuController,
      items: menuItems,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isMenuButtonHovered = true),
        onExit: (_) => setState(() => _isMenuButtonHovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Settings.easeOut,
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: backgroundAlpha),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Listener(
            onPointerDown: (_) {
              _menuButtonWasOpenOnPointerDown = _contextMenuController.isOpen;
            },
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              mouseCursor: SystemMouseCursors.click,
              hoverColor: Colors.transparent,
              splashColor: Colors.white.withValues(alpha: 0.12),
              highlightColor: Colors.white.withValues(alpha: 0.08),
              onTap: _handleMenuButtonPressed,
              child: Icon(
                LucideIcons.ellipsisVertical,
                color: Colors.white.withValues(alpha: iconAlpha),
                size: 16,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Whether dropping [item] here moves it from this device into this cloud
  /// folder.
  bool _movesToCloud(GridItem item) =>
      _isCloud &&
      item.store == LibraryWorkspace.local &&
      ref.read(isCloudWorkspaceAvailableProvider) &&
      !ref.read(movingToCloudProvider).contains(switch (item) {
            StrategyItem(:final strategyId) => strategyId,
            FolderItem(:final folder) => folder.id,
          });

  /// A change to this cloud folder while the library shows this computer's
  /// copy: refused at once, with the reason.
  bool _refusedOffline() =>
      _isCloud &&
      refuseCloudChangeWhileOffline(
        ref.read(l10nProvider),
        ref.read(cloudLibraryShowsCopyProvider),
      );

  List<ShadContextMenuItem> _buildMenuItems({required bool isPinned}) {
    final id = _folder.id;
    final l10n = context.l10n;
    return [
      ShadContextMenuItem(
        leading: Icon(isPinned ? LucideIcons.pinOff : LucideIcons.pin),
        child: Text(isPinned ? l10n.folderCardUnpin : l10n.folderCardPin),
        onPressed: () {
          _closeMenus();
          if (widget.isDemo) return;
          ref.read(pinnedItemsProvider.notifier).togglePin(id);
        },
      ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.pencil),
        enabled: _canManage,
        onPressed: !_canManage
            ? null
            : () async {
                _closeMenus();
                if (widget.isDemo || _refusedOffline()) return;
                final HiveFolderRecord? record;
                switch (widget.data.local) {
                  case null:
                    record = null;
                  case final entry:
                    record =
                        ref.read(localLibraryViewProvider).recordFor(entry);
                    if (record == null) {
                      AppErrorReporter.reportError(
                        l10n.folderEditSaveFailed,
                        error: StateError(
                          'the library holds no folder under ${_folder.id}',
                        ),
                        stackTrace: StackTrace.current,
                        source: 'FolderCard.edit',
                      );
                      return;
                    }
                }
                await showDialog<String>(
                  context: context,
                  builder: (context) {
                    return FolderEditDialog(
                      folder: _folder,
                      local: record,
                      store: widget.store,
                    );
                  },
                );
              },
        child: Text(l10n.commonEdit),
      ),
      if (_isCloud && widget.cloudRole == 'owner')
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.link2),
          child: Text(l10n.commonShare),
          onPressed: () async {
            _closeMenus();
            if (_refusedOffline()) return;
            await showShadDialog<void>(
              context: context,
              builder: (_) => ShareLinksDialog(
                targetType: 'folder',
                targetPublicId: _folder.id,
                title: _folder.name,
              ),
            );
          },
        ),
      if (_isCloud &&
          widget.cloudRole != 'owner' &&
          !widget.isDemo &&
          isAtSharedRoot(ref))
        ShadContextMenuItem(
          key: const ValueKey('folder-card-leave'),
          leading: const Icon(LucideIcons.logOut),
          child: Text(l10n.commonLeave),
          onPressed: () {
            _closeMenus();
            if (_refusedOffline()) return;
            leaveSharedItem(
              context: context,
              ref: ref,
              targetType: 'folder',
              targetPublicId: _folder.id,
              name: _folder.name,
            );
          },
        ),
      // Signed in, a folder on this device can join the cloud library.
      if (!_isCloud &&
          !widget.isDemo &&
          ref.watch(isCloudWorkspaceAvailableProvider))
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.cloudUpload),
          child: Text(l10n.folderCardMoveToCloud),
          onPressed: () {
            _closeMenus();
            ref.read(moveToCloudProvider.notifier).moveFolder(id);
          },
        ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.upload),
        child: Text(l10n.commonExport),
        onPressed: () async {
          _closeMenus();
          if (!ensureFeatureAvailable(ref, PlatformFeature.exportFiles)) {
            return;
          }
          // A cloud folder exports what the server holds.
          if (_refusedOffline()) return;
          try {
            await ref
                .read(libraryExportProvider)
                .exportFolder(_folder, store: widget.store);
          } catch (error, stackTrace) {
            AppErrorReporter.reportError(
              error is LibraryExportIncomplete
                  ? error.userMessage
                  : l10n.folderCardExportFailed,
              error: error,
              stackTrace: stackTrace,
              source: 'FolderCard.export',
            );
          }
        },
      ),
      ShadContextMenuItem(
        leading: Icon(LucideIcons.trash2,
            color: Settings.tacticalVioletTheme.destructive),
        enabled: _canManage,
        onPressed: !_canManage
            ? null
            : () async {
                _closeMenus();
                if (widget.isDemo || _refusedOffline()) return;
                await showShadDialog<void>(
                  context: context,
                  builder: (_) => DeleteFolderAlertDialog(
                    folder: _folder,
                    workspace: widget.store,
                  ),
                );
              },
        child: Text(l10n.commonDelete,
            style: TextStyle(color: Settings.tacticalVioletTheme.destructive)),
      ),
    ];
  }

  Widget _buildDragFeedback() {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: _frontTone,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FolderIconView(
            iconId: _folder.iconId,
            color: Colors.white,
            size: 20,
          ),
          const SizedBox(width: 10),
          Text(
            _folder.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws the folder back: a rounded rect with a classic tab on the left.
class _FolderBackPainter extends CustomPainter {
  _FolderBackPainter({required this.color, required this.borderColor});

  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    const tabWidth = 78.0;
    const tabHeight = 14.0;
    const r = 10.0;

    final path = Path()
      ..moveTo(0, size.height - r)
      ..lineTo(0, tabHeight + r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..lineTo(tabWidth - 12, 0)
      ..quadraticBezierTo(tabWidth - 4, 0, tabWidth, tabHeight * 0.55)
      ..quadraticBezierTo(tabWidth + 4, tabHeight, tabWidth + 14, tabHeight)
      ..lineTo(size.width - r, tabHeight)
      ..quadraticBezierTo(size.width, tabHeight, size.width, tabHeight + r)
      ..lineTo(size.width, size.height - r)
      ..quadraticBezierTo(size.width, size.height, size.width - r, size.height)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..close();

    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_FolderBackPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.borderColor != borderColor;
}

/// Agent icons sized to the folder footer, frequency-ordered, with +N
/// overflow when the row runs out of room.
class _AgentComposition extends StatelessWidget {
  const _AgentComposition({required this.agents});

  final List<AgentType> agents;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxSlots = ((constraints.maxWidth + _agentRowSpacing) /
                (_agentIconSize + _agentRowSpacing))
            .floor();
        if (maxSlots <= 0) return const SizedBox.shrink();

        final hasOverflow = agents.length > maxSlots;
        final visibleCount = hasOverflow ? maxSlots - 1 : agents.length;

        return Row(
          spacing: _agentRowSpacing,
          children: [
            ...agents.take(visibleCount).map(
                  (agent) => Container(
                    height: _agentIconSize,
                    width: _agentIconSize,
                    decoration: BoxDecoration(
                      color: Settings.tacticalVioletTheme.card,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                          color: Settings.tacticalVioletTheme.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.asset(AgentData.agents[agent]!.iconPath),
                  ),
                ),
            if (hasOverflow)
              Container(
                height: _agentIconSize,
                width: _agentIconSize,
                decoration: BoxDecoration(
                  color: Settings.tacticalVioletTheme.card,
                  borderRadius: BorderRadius.circular(4),
                  border:
                      Border.all(color: Settings.tacticalVioletTheme.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  '+${agents.length - visibleCount}',
                  style: const TextStyle(
                    color: Color.fromARGB(190, 210, 214, 219),
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.strategyCount, required this.folderCount});

  final int strategyCount;
  final int folderCount;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.55);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (folderCount > 0) ...[
          Icon(LucideIcons.folder, size: 12, color: muted),
          const SizedBox(width: 2),
          Text(
            '$folderCount',
            style: TextStyle(
                color: muted, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
        if (folderCount > 0 && strategyCount > 0) const SizedBox(width: 6),
        if (strategyCount > 0) ...[
          Icon(LucideIcons.fileText, size: 12, color: muted),
          const SizedBox(width: 2),
          Text(
            '$strategyCount',
            style: TextStyle(
                color: muted, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ],
    );
  }
}
