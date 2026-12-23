import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/custom_icons.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/widgets/custom_segmented_tabs.dart';
import 'package:icarus/widgets/editor_toolbar.dart';
import 'package:icarus/widgets/map_tile.dart';
import 'package:icarus/widgets/pages_bar.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/settings_tab.dart';
import 'package:icarus/widgets/strategy_edit_boundary.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const double _touchSize = 44;

const double _panelInset = 8;
const double _rowGap = 6;
const double _rowExtent = _touchSize + _rowGap;

class TouchPages extends StatelessWidget {
  const TouchPages({super.key});

  @override
  Widget build(BuildContext context) => PagesBar(
        builder: (context, panel) => _PagesPanel(panel: panel),
      );
}

class _PagesPanel extends StatefulWidget {
  const _PagesPanel({required this.panel});

  final PagesPanel panel;

  @override
  State<_PagesPanel> createState() => _PagesPanelState();
}

class _PagesPanelState extends State<_PagesPanel> {
  final _scroll = ScrollController();

  int get _activeIndex => widget.panel.pages
      .indexWhere((page) => page.id == widget.panel.activePageId);

  @override
  void initState() {
    super.initState();
    _showActive();
  }

  @override
  void didUpdateWidget(_PagesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.panel.activePageId != widget.panel.activePageId) {
      _showActive();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final index = _activeIndex;
      if (!mounted || index < 0 || !_scroll.hasClients) return;
      final position = _scroll.position;
      final top = index * _rowExtent;
      final bottom = top + _touchSize;
      final to = switch (position.pixels) {
        final at when top < at => top,
        final at when bottom > at + position.viewportDimension =>
          bottom - position.viewportDimension,
        _ => null,
      };
      if (to == null) return;
      unawaited(position.animateTo(
        to.clamp(position.minScrollExtent, position.maxScrollExtent),
        duration: const Duration(milliseconds: 200),
        curve: Settings.easeOut,
      ));
    });
  }

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    final l10n = context.l10n;
    final onReorder = panel.onReorder;
    return Padding(
      padding: const EdgeInsets.all(_panelInset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ReorderableListView.builder(
              scrollController: _scroll,
              buildDefaultDragHandles: false,
              itemExtent: _rowExtent,
              itemCount: panel.pages.length,
              onReorderItem: (oldIndex, newIndex) =>
                  onReorder?.call(oldIndex, newIndex),
              proxyDecorator: (child, _, __) => Material(
                type: MaterialType.transparency,
                child: child,
              ),
              itemBuilder: (context, index) {
                final page = panel.pages[index];
                return Padding(
                  key: ValueKey(page.id),
                  padding: const EdgeInsets.only(bottom: _rowGap),
                  child: _PageRow(
                    page: page,
                    index: index,
                    active: page.id == panel.activePageId,
                    panel: panel,
                  ),
                );
              },
            ),
          ),
          if (panel.onAdd != null || panel.onOpenRecentlyDeleted != null) ...[
            const SizedBox(width: _panelInset),
            Column(
              children: [
                if (panel.onAdd case final onAdd?)
                  Semantics(
                    label: l10n.pagesBarAddPageTooltip,
                    button: true,
                    child: ShadIconButton(
                      key: const ValueKey('touch-page-add'),
                      width: _touchSize,
                      height: _touchSize,
                      onPressed: onAdd,
                      icon: const Icon(LucideIcons.plus, size: 22),
                    ),
                  ),
                if (panel.onOpenRecentlyDeleted case final onOpen?) ...[
                  const SizedBox(height: _panelInset),
                  Semantics(
                    label: l10n.pagesBarRecentlyDeletedTooltip,
                    button: true,
                    child: ShadIconButton.ghost(
                      key: const ValueKey('touch-pages-deleted'),
                      width: _touchSize,
                      height: _touchSize,
                      foregroundColor:
                          ShadTheme.of(context).colorScheme.mutedForeground,
                      onPressed: onOpen,
                      icon: const Icon(LucideIcons.archiveRestore, size: 20),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

enum _PageAction { rename, delete }

class _PageRow extends StatelessWidget {
  const _PageRow({
    required this.page,
    required this.index,
    required this.active,
    required this.panel,
  });

  static const double _radius = 8;

  final PageListItemViewModel page;
  final int index;
  final bool active;
  final PagesPanel panel;

  Future<void> _openActions(BuildContext context) async {
    final l10n = context.l10n;
    final action = await _showTouchSheet<_PageAction>(
      context,
      builder: (context) => _TouchSheet(
        title: page.shownName(l10n),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SheetAction(
              icon: LucideIcons.pencil,
              label: l10n.commonRename,
              onPressed: panel.onRename == null
                  ? null
                  : () => Navigator.of(context).pop(_PageAction.rename),
            ),
            _SheetAction(
              icon: LucideIcons.trash2,
              label: l10n.commonDelete,
              color: ShadTheme.of(context).colorScheme.destructive,
              onPressed: panel.onDelete == null
                  ? null
                  : () => Navigator.of(context).pop(_PageAction.delete),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case _PageAction.rename:
        panel.onRename?.call(page);
      case _PageAction.delete:
        panel.onDelete?.call(page);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context).colorScheme;
    final name = page.shownName(context.l10n);
    final glyph = active ? theme.primaryForeground : theme.mutedForeground;
    final canReorder = panel.onReorder != null;
    final hasActions = panel.onRename != null || panel.onDelete != null;
    return DecoratedBox(
      decoration: active
          ? Settings.raised(theme.primary, _radius)
          : BoxDecoration(
              color: theme.card,
              borderRadius: BorderRadius.circular(_radius),
              border: Border.all(color: theme.border),
            ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (canReorder)
              ExcludeSemantics(
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox(
                    key: ValueKey('touch-page-grip-${page.id}'),
                    width: 36,
                    child: ColoredBox(
                      color: Colors.transparent,
                      child: Icon(
                        LucideIcons.gripVertical,
                        size: 18,
                        color: glyph,
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Semantics(
                button: true,
                selected: active,
                child: PressScale(
                  child: InkWell(
                    key: ValueKey('touch-page-${page.id}'),
                    borderRadius: BorderRadius.circular(_radius),
                    onTap: () => panel.onSelect(page.id),
                    child: Padding(
                      padding: EdgeInsets.only(left: canReorder ? 0 : 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: active
                                ? theme.primaryForeground
                                : theme.foreground,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (hasActions)
              Semantics(
                label: context.l10n.strategyTileMoreActions(name),
                button: true,
                child: ShadIconButton.ghost(
                  key: ValueKey('touch-page-more-${page.id}'),
                  width: _touchSize,
                  height: _touchSize,
                  foregroundColor: glyph,
                  onPressed: () => _openActions(context),
                  icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _DocumentAction { exportFile, exportVideo, screenshot, settings }

class TouchStrategyTitle extends ConsumerWidget {
  const TouchStrategyTitle({super.key, this.compact = false});
  final bool compact;

  static const double _sideWordWidth = 140;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    if (ref.read(strategyOpeningProvider) != null) return;
    final action = await _showTouchSheet<_DocumentAction>(
      context,
      builder: (_) => const _DocumentSheet(),
    );
    if (!context.mounted) return;
    switch (action) {
      case _DocumentAction.exportFile:
        await exportOpenStrategy(ref);
      case _DocumentAction.exportVideo:
        openVideoExport(context, ref);
      case _DocumentAction.screenshot:
        openScreenshotDialog(context, ref);
      case _DocumentAction.settings:
        await showSettingsDialog(context);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ShadTheme.of(context).colorScheme;
    final l10n = context.l10n;
    final name = ref.watch(
          strategyProvider.select((strategy) => strategy.strategyName),
        ) ??
        l10n.quickSwitcherUntitled;
    final (map, isAttack) = ref.watch(
      mapProvider.select((state) => (state.currentMap, state.isAttack)),
    );
    final mapName = l10n.mapName(map);
    final side = isAttack ? l10n.mapSelectorAttack : l10n.mapSelectorDefense;
    return Semantics(
      label: '$name, $mapName, $side',
      button: true,
      onTap: () => _open(context, ref),
      excludeSemantics: true,
      child: SizedBox(
        height: compact ? 56 : _touchSize,
        width: compact ? double.infinity : null,
        child: PressScale(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('touch-strategy-title'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => _open(context, ref),
              child: compact
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                          Icon(
                              isAttack ? CustomIcons.sword : LucideIcons.shield,
                              size: 18,
                              color: isAttack
                                  ? Colors.redAccent
                                  : Colors.blueAccent),
                          FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(mapName,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: theme.foreground))),
                        ])
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: LayoutBuilder(
                        builder: (context, constraints) => Row(
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: theme.foreground,
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      Icon(
                                        isAttack
                                            ? CustomIcons.sword
                                            : LucideIcons.shield,
                                        size: 12,
                                        color: isAttack
                                            ? Colors.redAccent
                                            : Colors.blueAccent,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          constraints.maxWidth < _sideWordWidth
                                              ? mapName
                                              : '$mapName · $side',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: theme.mutedForeground,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              LucideIcons.chevronDown,
                              size: 16,
                              color: theme.mutedForeground,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DocumentSheet extends ConsumerStatefulWidget {
  const _DocumentSheet();

  @override
  ConsumerState<_DocumentSheet> createState() => _DocumentSheetState();
}

class _DocumentSheetState extends ConsumerState<_DocumentSheet> {
  bool _choosingMap = false;

  bool _everyPage = true;

  void _close([_DocumentAction? action]) => Navigator.of(context).pop(action);

  void _pickMap(MapValue map) {
    ref.read(strategyProvider.notifier)
      ..pickMap(map)
      ..setUnsaved();
    _close();
  }

  static List<MapValue> _byName(Iterable<MapValue> maps) => maps.toList()
    ..sort((a, b) => Maps.mapNames[a]!.compareTo(Maps.mapNames[b]!));

  static List<Widget> _inRows(int perRow, List<Widget> children) => [
        for (var start = 0; start < children.length; start += perRow)
          Row(
            spacing: 8,
            children: [
              for (var i = start; i < start + perRow; i++)
                Expanded(
                  child: i < children.length
                      ? children[i]
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ];

  Widget _mapChoice(MapValue map, {required bool current}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          key: ValueKey('touch-map-${map.name}'),
          height: 52,
          foregroundDecoration: current
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: ShadTheme.of(context).colorScheme.primary,
                    width: 2,
                  ),
                )
              : null,
          child: MapTile(
            name: Maps.mapNames[map]!,
            borderRadius: 8,
            onTap: () => _pickMap(map),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context).colorScheme;
    final l10n = context.l10n;
    ref.listen(strategyOpeningProvider, (_, opening) {
      if (opening != null && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _close();
      }
    });
    final (map, isAttack) = ref.watch(
      mapProvider.select((state) => (state.currentMap, state.isAttack)),
    );
    final canChangeEveryPage = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canChangeEveryPage,
      ),
    );
    final everyPage = _everyPage && canChangeEveryPage;
    final activePageId = ref.watch(
      strategyPageSessionProvider.select((session) => session.activePageId),
    );
    final mixed = ref.watch(drawnCloudPagesProvider)?.pages.any((page) =>
            page.publicId != activePageId && page.isAttack != isAttack) ??
        false;
    final policy = ref.watch(platformPolicyProvider);
    final wide = _TouchSheet.widthFor(MediaQuery.sizeOf(context)) >= 368;

    return _TouchSheet(
      title: ref.watch(
            strategyProvider.select((strategy) => strategy.strategyName),
          ) ??
          l10n.quickSwitcherUntitled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StrategyEditBoundary(
            disabledOpacity: 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_choosingMap) ...[
                  ..._inRows(wide ? 3 : 2, [
                    for (final choice in _byName(Maps.availableMaps))
                      _mapChoice(choice, current: choice == map),
                  ]),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      l10n.mapSelectorOutOfRotation,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: theme.mutedForeground,
                      ),
                    ),
                  ),
                  ..._inRows(wide ? 3 : 2, [
                    for (final choice in _byName(Maps.outofplayMaps))
                      _mapChoice(choice, current: choice == map),
                  ]),
                ] else ...[
                  SizedBox(
                    height: 56,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MapTile(
                          key: const ValueKey('touch-map-current'),
                          name: Maps.mapNames[map]!,
                          borderRadius: 8,
                          onTap: () => setState(() => _choosingMap = true),
                        ),
                        const Positioned(
                          right: 12,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Icon(
                              LucideIcons.chevronDown,
                              size: 20,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      CustomSegmentedTabs<bool>(
                        value: isAttack,
                        items: [
                          for (final (attack, icon, label) in [
                            (true, CustomIcons.sword, l10n.mapSelectorAttack),
                            (
                              false,
                              LucideIcons.shield,
                              l10n.mapSelectorDefense,
                            ),
                          ])
                            SegmentedTabItem(
                              value: attack,
                              child: SizedBox(
                                key: ValueKey(
                                  attack
                                      ? 'touch-side-attack'
                                      : 'touch-side-defense',
                                ),
                                width: 100,
                                height: 24,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  spacing: 8,
                                  children: [
                                    Icon(icon, size: 16),
                                    Flexible(
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        onChanged: (attack) {
                          if (attack != isAttack || (everyPage && mixed)) {
                            unawaited(ref
                                .read(strategyProvider.notifier)
                                .switchSide(
                                    allPages: everyPage, toAttack: attack));
                          }
                        },
                      ),
                      if (mixed)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.orangeAccent,
                                shape: BoxShape.circle,
                              ),
                              child: SizedBox.square(dimension: 6),
                            ),
                            Text(
                              l10n.strategyTileSideMixed,
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  SizedBox(
                    height: _touchSize,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ShadCheckbox(
                        key: const ValueKey('touch-side-every-page'),
                        value: everyPage,
                        enabled: canChangeEveryPage,
                        onChanged: (value) =>
                            setState(() => _everyPage = value),
                        label: Text(l10n.touchSideEveryPage),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!_choosingMap) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: theme.border),
            ),
            ..._inRows(wide ? 2 : 1, [
              if (policy.supports(PlatformFeature.exportFiles))
                _SheetAction(
                  icon: LucideIcons.upload,
                  label: l10n.editorToolbarExportIca,
                  onPressed: () => _close(_DocumentAction.exportFile),
                ),
              if (policy.supports(PlatformFeature.videoExport))
                _SheetAction(
                  icon: LucideIcons.clapperboard,
                  label: l10n.editorToolbarExportVideo,
                  onPressed: () => _close(_DocumentAction.exportVideo),
                ),
              if (policy.supports(PlatformFeature.screenshot))
                _SheetAction(
                  icon: LucideIcons.camera,
                  label: l10n.editorToolbarScreenshot,
                  onPressed: () => _close(_DocumentAction.screenshot),
                ),
              _SheetAction(
                icon: LucideIcons.settings,
                label: l10n.editorToolbarSettings,
                onPressed: () => _close(_DocumentAction.settings),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}

Future<T?> _showTouchSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) =>
    showShadSheet<T>(
      context: context,
      side: MediaQuery.orientationOf(context) == Orientation.landscape
          ? ShadSheetSide.right
          : ShadSheetSide.bottom,
      barrierColor: const Color(0x80000000),
      builder: builder,
    );

class _TouchSheet extends StatelessWidget {
  const _TouchSheet({required this.title, required this.child});

  static double widthFor(Size screen) => screen.width > screen.height
      ? (screen.width * .46).clamp(292.0, 440.0)
      : screen.width.clamp(0.0, 480.0);

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final beside = screen.width > screen.height;
    final width = widthFor(screen);
    return ShadSheet(
      expandCrossSide: false,
      constraints: BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: beside ? screen.height : screen.height * 0.9,
      ),
      backgroundColor: theme.card,
      radius: beside
          ? BorderRadius.zero
          : const BorderRadius.vertical(top: Radius.circular(16)),
      removeBorderRadiusWhenTiny: false,
      padding: const EdgeInsets.all(16),
      gap: 12,
      closeIcon: const SizedBox.shrink(),
      titlePinned: true,
      titleTextAlign: TextAlign.start,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: theme.foreground,
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => ShadButton.ghost(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        mainAxisAlignment: MainAxisAlignment.start,
        gap: 12,
        enabled: onPressed != null,
        foregroundColor: color ?? ShadTheme.of(context).colorScheme.foreground,
        onPressed: onPressed,
        leading: Icon(icon, size: 18),
        child: Text(label),
      );
}
