import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show editPathProvider;
import 'package:icarus/widgets/edit_refused_words.dart';
import 'package:icarus/config/drive_build.dart';
import 'package:icarus/dev/drive/drive_screens.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/sort_index_order.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/l10n/page_names.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/trashed_pages_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/custom_text_field.dart';
import 'package:icarus/widgets/dialogs/delete_page_dialog.dart';
import 'package:icarus/widgets/dialogs/recently_deleted_dialog.dart';
import 'package:icarus/widgets/keybind_badge.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';
import 'package:icarus/widgets/new_page_copy_toast.dart';

part 'pages_panel.dart';

const double _pagesBarCornerRadius = 12;
const double _pagesBarFooterHeight = 48;
const double _pagesBarControlInset = 8;
const double _pagesBarControlSize =
    _pagesBarFooterHeight - (2 * _pagesBarControlInset);
const double _pagesBarInnerButtonRadius =
    _pagesBarCornerRadius - _pagesBarControlInset;

class PagesBar extends ConsumerStatefulWidget {
  const PagesBar({super.key, this.builder});

  final Widget Function(BuildContext context, PagesPanel panel)? builder;

  @override
  ConsumerState<PagesBar> createState() => _PagesBarState();
}

class _PagesBarState extends ConsumerState<PagesBar> {
  static const double _defaultExpandedHeight = 310;
  static const double _defaultWidth = 224;
  static const double _minWidth = 224;
  static const double _maxWidth = 420;
  static const double _widthResizeHandleWidth = 8;
  static final double _minExpandedHeight =
      _ExpandedPanel.minHeightForVisibleRows(
    2,
  );
  static const double _maxExpandedHeight = 520;

  bool _expanded = false;
  bool _isHeightResizing = false;
  bool _isWidthResizing = false;
  double? _liveExpandedHeight;
  double? _liveWidth;
  double? _persistedExpandedHeightCache;
  double? _persistedWidthCache;
  final GlobalKey _expandedPanelKey = GlobalKey();
  final GlobalKey _barKey = GlobalKey();

  double _clampExpandedHeight(double height) {
    return height.clamp(_minExpandedHeight, _maxExpandedHeight).toDouble();
  }

  double _clampWidth(double width) {
    return width.clamp(_minWidth, _maxWidth).toDouble();
  }

  double _effectiveExpandedHeight(double persistedHeight) {
    final baseHeight = _persistedExpandedHeightCache ?? persistedHeight;
    return _clampExpandedHeight(
      _isHeightResizing ? (_liveExpandedHeight ?? baseHeight) : baseHeight,
    );
  }

  double _effectiveWidth(double persistedWidth) {
    final baseWidth = _persistedWidthCache ?? persistedWidth;
    return _clampWidth(
        _isWidthResizing ? (_liveWidth ?? baseWidth) : baseWidth);
  }

  void _startHeightResize() {
    final context = _expandedPanelKey.currentContext;
    final renderBox = context?.findRenderObject() as RenderBox?;
    final renderedHeight = renderBox != null && renderBox.hasSize
        ? renderBox.size.height
        : (_persistedExpandedHeightCache ?? _defaultExpandedHeight);

    setState(() {
      _isHeightResizing = true;
      _liveExpandedHeight = _clampExpandedHeight(renderedHeight);
    });
  }

  void _updateHeightResize(Offset globalPosition) {
    final context = _expandedPanelKey.currentContext;
    if (context == null) return;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final localPosition = renderBox.globalToLocal(globalPosition);
    final nextHeight =
        _clampExpandedHeight(renderBox.size.height - localPosition.dy);
    final currentHeight = _liveExpandedHeight;
    if (currentHeight != null && (nextHeight - currentHeight).abs() < 0.5) {
      return;
    }

    setState(() {
      _liveExpandedHeight = nextHeight;
    });
  }

  Future<void> _endHeightResize() async {
    if (!_isHeightResizing) return;

    final height = _clampExpandedHeight(
      _liveExpandedHeight ??
          _persistedExpandedHeightCache ??
          _defaultExpandedHeight,
    );

    setState(() {
      _isHeightResizing = false;
      _liveExpandedHeight = null;
      _persistedExpandedHeightCache = height;
    });

    await ref
        .read(appPreferencesProvider.notifier)
        .setPagesBarExpandedHeight(height);

    if (!mounted) return;
    setState(() {
      _persistedExpandedHeightCache = null;
    });
  }

  void _startWidthResize() {
    final context = _barKey.currentContext;
    final renderBox = context?.findRenderObject() as RenderBox?;
    final renderedWidth = renderBox != null && renderBox.hasSize
        ? renderBox.size.width
        : (_persistedWidthCache ?? _defaultWidth);

    setState(() {
      _isWidthResizing = true;
      _liveWidth = _clampWidth(renderedWidth);
    });
  }

  void _updateWidthResize(Offset globalPosition) {
    final context = _barKey.currentContext;
    if (context == null) return;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final localPosition = renderBox.globalToLocal(globalPosition);
    final nextWidth = _clampWidth(localPosition.dx);
    final currentWidth = _liveWidth;
    if (currentWidth != null && (nextWidth - currentWidth).abs() < 0.5) {
      return;
    }

    setState(() {
      _liveWidth = nextWidth;
    });
  }

  Future<void> _endWidthResize() async {
    if (!_isWidthResizing) return;

    final width =
        _clampWidth(_liveWidth ?? _persistedWidthCache ?? _defaultWidth);

    setState(() {
      _isWidthResizing = false;
      _liveWidth = null;
      _persistedWidthCache = width;
    });

    await ref.read(appPreferencesProvider.notifier).setPagesBarWidth(width);

    if (!mounted) return;
    setState(() {
      _persistedWidthCache = null;
    });
  }

  Future<void> _collapsePanel() async {
    if (_isHeightResizing) {
      await _endHeightResize();
    }
    if (_isWidthResizing) {
      await _endWidthResize();
    }
    if (!mounted) return;
    setState(() => _expanded = false);
  }

  Future<void> _addPage() async {
    final caps = ref.read(currentStrategyCapabilitiesProvider);
    if (!caps.canAddPage) return;
    showNewPageGaps(
      ref.read(l10nProvider),
      await ref.read(strategyProvider.notifier).addPage(),
    );
  }

  Future<void> _selectPage(String id) async {
    if (id == ref.read(strategyPageSessionProvider).activePageId) return;
    await ref.read(strategyProvider.notifier).selectPage(id);
  }

  Future<void> _renamePage(PageListItemViewModel page) async {
    final caps = ref.read(currentStrategyCapabilitiesProvider);
    if (!caps.canRenamePage) return;
    final shownName = page.shownName(context.l10n);
    final touch = widget.builder != null;
    final controller = TextEditingController.fromValue(TextEditingValue(
      text: shownName,
      selection: touch
          ? TextSelection(baseOffset: 0, extentOffset: shownName.length)
          : const TextSelection.collapsed(offset: -1),
    ));
    final newName = await showShadDialog<String>(
      context: context,
      builder: (ctx) => ShadDialog(
        title: Text(ctx.l10n.pagesBarRenameTitle),
        description: Text(ctx.l10n.pagesBarRenameDescription),
        actionsPinned: !touch,
        actions: [
          ShadButton.secondary(
            onPressed: () => Navigator.of(ctx).pop(),
            backgroundColor: Settings.tacticalVioletTheme.border,
            child: Text(ctx.l10n.commonCancel),
          ),
          ShadButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            leading: const Icon(LucideIcons.type, size: 16),
            child: Text(ctx.l10n.commonRename),
          ),
        ],
        child: CustomTextField(
          controller: controller,
          autofocus: touch,
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
      ),
    );
    controller.dispose();
    if (!mounted ||
        newName == null ||
        newName.isEmpty ||
        (newName == shownName && !page.isAutoNamed)) {
      return;
    }
    // An unnamed page confirmed under its translated name stays unnamed:
    // saving the translation would show it to teammates in this language.
    if (newName == shownName && shownName != page.name) return;
    final l10n = ref.read(l10nProvider);
    final gate =
        await ref.read(strategyProvider.notifier).renamePage(page.id, newName);
    tellEditRefused(l10n, gate);
  }

  Future<void> _deletePage(PageListItemViewModel page, int pageCount) async {
    final caps = ref.read(currentStrategyCapabilitiesProvider);
    if (!caps.canDeletePage || pageCount <= 1) return;
    // The page belongs to the strategy open now, whatever opens meanwhile.
    final strategyId = ref.read(strategyProvider).strategyId;

    final confirm = await confirmDeletePage(
      context,
      ref,
      pageId: page.id,
      pageName: page.shownName(context.l10n),
    );

    if (confirm != true || !_showing(strategyId)) return;
    final wasActive =
        ref.read(strategyPageSessionProvider).activePageId == page.id;
    final isCloud = ref.read(editPathProvider) == StrategySource.cloud;
    final l10n = ref.read(l10nProvider);
    final answer =
        await ref.read(strategyProvider.notifier).deletePage(page.id);
    if (answer case PageDeleteRefused(:final why)) {
      tellEditRefused(l10n, why);
      return;
    }
    final deleted = answer is PageDeleted;
    // Only a cloud page goes to the trash, so only it can be undone, and only
    // from the strategy it was deleted in.
    if (!deleted || !isCloud || !_showing(strategyId)) return;
    _dismissUndo();
    late final ToastificationItem toast;
    toast = Settings.showToast(
      message: l10n.pagesBarPageDeleted(page.shownName(l10n)),
      backgroundColor: Settings.tacticalVioletTheme.secondary,
      autoCloseDuration: const Duration(seconds: 6),
      actionLabel: l10n.pagesBarUndo,
      onActionPressed: () {
        // Taken once: a second tap finds nothing to undo.
        if (!identical(_undoToast, toast)) return;
        _dismissUndo();
        _undoDelete(page, strategyId: strategyId, wasActive: wasActive);
      },
    );
    _undoToast = toast;
  }

  /// The Undo offer for the last delete here. It goes when this bar does
  /// (the strategy closed); the page stays in Recently deleted.
  ToastificationItem? _undoToast;

  void _dismissUndo() {
    final toast = _undoToast;
    _undoToast = null;
    if (toast != null) toastification.dismiss(toast);
  }

  @override
  void dispose() {
    // The toast list rebuilds on dismiss, which a tree being torn down
    // cannot take: dismiss after this frame.
    final toast = _undoToast;
    _undoToast = null;
    if (toast != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => toastification.dismiss(toast));
    }
    super.dispose();
  }

  /// Whether this bar is still up, showing the strategy [strategyId]. Checked
  /// after every wait before anything is read.
  bool _showing(String? strategyId) =>
      mounted && ref.read(strategyProvider).strategyId == strategyId;

  /// Takes [page] back out of the trash; the delete was just made here, in
  /// the strategy [strategyId].
  Future<void> _undoDelete(
    PageListItemViewModel page, {
    required String? strategyId,
    required bool wasActive,
  }) async {
    bool stillHere() => _showing(strategyId);
    if (!stillHere()) return;
    final l10n = context.l10n;
    final session = ref.read(strategyPageSessionProvider.notifier);
    final strategyName = ref.read(strategyProvider).strategyName;
    final outcome = await session.restorePageFromTrash(page.id);
    if (outcome == DeletedPageRestore.toldWhy) return;
    if (outcome != DeletedPageRestore.restored) {
      // Said even after leaving, so no one thinks Undo worked.
      Settings.showToast(
        message: undoFailedMessage(
          l10n,
          page.shownName(l10n),
          outcome,
          strategyName: stillHere() ? null : (strategyName ?? ''),
        ),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
      return;
    }
    if (!wasActive || !stillHere()) return;
    // Back to the page the delete moved you off, once the list has it.
    await ref.read(remoteEditorSnapshotProvider.notifier).refresh();
    if (!stillHere()) return;
    if (!_lists(page.id)) {
      // The server has it back; the list shows it when it next loads.
      Settings.showToast(
        message: l10n.pagesBarRestored(page.shownName(l10n)),
        backgroundColor: Settings.tacticalVioletTheme.secondary,
      );
      return;
    }
    if (ref.read(strategyProvider.notifier).ignoresClick(page.id)) return;
    try {
      await session.setActivePageAnimated(
        page.id,
        direction: PageTransitionDirection.backward,
      );
    } catch (_) {
      if (!stillHere()) return;
      Settings.showToast(
        message: _lists(page.id)
            ? l10n.pagesBarRestoredNotOpenedListed(page.shownName(l10n))
            : l10n.pagesBarRestoredNotOpened(page.shownName(l10n)),
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
    }
  }

  bool _lists(String pageId) =>
      ref
          .read(remoteEditorSnapshotProvider)
          .valueOrNull
          ?.pages
          .any((page) => page.publicId == pageId) ??
      false;

  Future<void> _openRecentlyDeleted() async {
    final strategyId = ref.read(strategyProvider).strategyId;
    if (strategyId == null) return;
    await RecentlyDeletedDialog.show(context, strategyId);
  }

  @override
  Widget build(BuildContext context) {
    final activePageId = ref.watch(
      strategyPageSessionProvider.select((state) => state.activePageId),
    );
    final caps = ref.watch(currentStrategyCapabilitiesProvider);
    final persistedExpandedHeight = ref.watch(
      appPreferencesProvider.select((prefs) => prefs.pagesBarExpandedHeight),
    );
    final persistedWidth = ref.watch(
      appPreferencesProvider.select((prefs) => prefs.pagesBarWidth),
    );
    final isCloud = ref.watch(editPathProvider) == StrategySource.cloud;

    if (!isCloud) {
      final strategyId = ref.watch(strategyProvider).strategyId;
      if (strategyId == null) {
        return const SizedBox.shrink();
      }
      final library = ref.watch(localLibraryViewProvider);
      return ValueListenableBuilder(
        valueListenable: driveBuild
            ? countedForDrive(
                library.strategyImageChanges(strategyId), 'pages-bar')
            : library.strategyImageChanges(strategyId),
        builder: (context, LocalStrategyImage image, _) {
          if (driveBuild) countDriveBuild('pages-bar');
          final data = _buildLocalData(image.current, activePageId);
          if (data == null || data.pages.isEmpty) {
            return const SizedBox.shrink();
          }
          return _buildPageBar(
            data: data,
            caps: caps,
            hasTrash: false,
            persistedExpandedHeight: persistedExpandedHeight,
            persistedWidth: persistedWidth,
          );
        },
      );
    }

    final data = _buildCloudData(activePageId);
    if (data == null || data.pages.isEmpty) {
      return const SizedBox.shrink();
    }
    return _buildPageBar(
      data: data,
      caps: caps,
      hasTrash: true,
      persistedExpandedHeight: persistedExpandedHeight,
      persistedWidth: persistedWidth,
    );
  }

  /// [hasTrash]: deleted pages go to a trash they can be restored from (a
  /// cloud strategy's server keeps one).
  Widget _buildPageBar({
    required _PageBarData data,
    required StrategyCapabilities caps,
    required bool hasTrash,
    required double persistedExpandedHeight,
    required double persistedWidth,
  }) {
    final onOpenRecentlyDeleted = (widget.builder != null || _expanded) &&
            hasTrash &&
            caps.canDeletePage &&
            (ref.watch(hasTrashedPagesProvider).valueOrNull ?? false)
        ? _openRecentlyDeleted
        : null;
    void reorder(int oldIndex, int newIndex) =>
        ref.read(strategyProvider.notifier).reorderPage(oldIndex, newIndex);

    if (widget.builder case final builder?) {
      final pageCount = data.pages.length;
      return builder(
        context,
        PagesPanel(
          pages: data.pages,
          activePageId: data.activePageId,
          onSelect: _selectPage,
          onAdd: caps.canAddPage ? _addPage : null,
          onRename: caps.canRenamePage ? _renamePage : null,
          onDelete: caps.canDeletePage && pageCount > 1
              ? (page) => _deletePage(page, pageCount)
              : null,
          onReorder: caps.canReorderPages && pageCount > 1 ? reorder : null,
          onOpenRecentlyDeleted: onOpenRecentlyDeleted,
        ),
      );
    }
    final width = _effectiveWidth(persistedWidth);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          key: _barKey,
          decoration: BoxDecoration(
            color: Settings.tacticalVioletTheme.card,
            borderRadius: BorderRadius.circular(_pagesBarCornerRadius),
            border: Border.all(
              color: Settings.tacticalVioletTheme.border,
              width: 2,
            ),
          ),
          width: width,
          padding: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.only(right: _widthResizeHandleWidth),
            child: _expanded
                ? _ExpandedPanel(
                    pages: data.pages,
                    activePageId: data.activePageId,
                    canAddPage: caps.canAddPage,
                    canRenamePage: caps.canRenamePage,
                    canDeletePage: caps.canDeletePage,
                    canReorderPages: caps.canReorderPages,
                    height: _effectiveExpandedHeight(persistedExpandedHeight),
                    panelKey: _expandedPanelKey,
                    onSelect: _selectPage,
                    onRename: caps.canRenamePage ? _renamePage : null,
                    onDelete: caps.canDeletePage ? _deletePage : null,
                    onAdd: _addPage,
                    onOpenRecentlyDeleted: onOpenRecentlyDeleted,
                    onCollapse: _collapsePanel,
                    onReorder: caps.canReorderPages ? reorder : null,
                    onResizeStart: _startHeightResize,
                    onResizeUpdate: _updateHeightResize,
                    onResizeEnd: _endHeightResize,
                    isResizeActive: _isHeightResizing,
                  )
                : _CollapsedPill(
                    activeName: data.activeName,
                    onAdd: caps.canAddPage ? _addPage : null,
                    onToggle: () => setState(() => _expanded = true),
                  ),
          ),
        ),
        Positioned(
          top: 0,
          right: 2,
          bottom: 0,
          child: _ResizeHandle(
            width: _widthResizeHandleWidth,
            axis: Axis.horizontal,
            onResizeStart: _startWidthResize,
            onResizeUpdate: _updateWidthResize,
            onResizeEnd: _endWidthResize,
            isActive: _isWidthResizing,
          ),
        ),
      ],
    );
  }

  _PageBarData? _buildLocalData(
    StrategyData? strategy,
    String? activePageId,
  ) {
    if (strategy == null || strategy.pages.isEmpty) {
      return null;
    }
    final pages = [...strategy.pages]
      ..sortBySortIndex((item) => item.sortIndex);
    final items = pages
        .map(
          (page) => PageListItemViewModel(
            id: page.id,
            name: page.name,
            isAutoNamed: page.isAutoNamed == true,
          ),
        )
        .toList(growable: false);
    return _pageBarData(context.l10n, items, activePageId);
  }

  /// The pages as this device draws them: the server's, with this device's
  /// page changes that have not reached it (or a read) on top.
  _PageBarData? _buildCloudData(String? activePageId) {
    final pages = ref.watch(drawnCloudPagesProvider)?.pages;
    if (pages == null || pages.isEmpty) {
      return null;
    }
    final items = pages
        .map(
          (page) => PageListItemViewModel(
            id: page.publicId,
            name: page.name,
            isAutoNamed: page.isAutoNamed,
          ),
        )
        .toList(growable: false);
    return _pageBarData(context.l10n, items, activePageId);
  }
}

class _CollapsedPill extends StatelessWidget {
  const _CollapsedPill({
    required this.activeName,
    required this.onAdd,
    required this.onToggle,
  });

  final String activeName;
  final VoidCallback? onAdd;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _pagesBarFooterHeight,
      child: Row(
        children: [
          const SizedBox(width: _pagesBarControlInset),
          _SquareIconButton(
            icon: LucideIcons.plus,
            onTap: onAdd,
            tooltip: context.l10n.pagesBarAddPageTooltip,
            color: Settings.tacticalVioletTheme.primary,
            shortcutLabel: 'C',
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              activeName,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w500,
                  fontSize: 14),
            ),
          ),
          ShadIconButton.ghost(
            key: const ValueKey('pages-bar-toggle'),
            width: _pagesBarControlSize,
            height: _pagesBarControlSize,
            padding: EdgeInsets.zero,
            foregroundColor: Colors.white,
            onPressed: onToggle,
            icon: const Icon(LucideIcons.chevronDown,
                size: 20, color: Colors.white),
            decoration: ShadDecoration(
              border: ShadBorder(
                radius: BorderRadius.circular(_pagesBarInnerButtonRadius),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandedPanel extends ConsumerWidget {
  const _ExpandedPanel({
    required this.pages,
    required this.activePageId,
    required this.canAddPage,
    required this.canRenamePage,
    required this.canDeletePage,
    required this.canReorderPages,
    required this.height,
    required this.panelKey,
    required this.onSelect,
    required this.onRename,
    required this.onDelete,
    required this.onAdd,
    required this.onOpenRecentlyDeleted,
    required this.onCollapse,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.isResizeActive,
    this.onReorder,
  });

  final List<PageListItemViewModel> pages;
  final String activePageId;
  final bool canAddPage;
  final bool canRenamePage;
  final bool canDeletePage;
  final bool canReorderPages;
  final double height;
  final GlobalKey panelKey;
  final ValueChanged<String> onSelect;
  final ValueChanged<PageListItemViewModel>? onRename;
  final Future<void> Function(PageListItemViewModel page, int pageCount)?
      onDelete;
  final VoidCallback onAdd;

  /// Opens Recently deleted; null where there is no trash to open.
  final VoidCallback? onOpenRecentlyDeleted;
  final VoidCallback onCollapse;
  final VoidCallback onResizeStart;
  final ValueChanged<Offset> onResizeUpdate;
  final Future<void> Function() onResizeEnd;
  final bool isResizeActive;
  final void Function(int oldIndex, int newIndex)? onReorder;

  static const double _rowHeight = 40;
  static const double _verticalSpacing = 10;
  static const double _resizeHandleHeight = 8;
  static const double _headerFooterHeight =
      _pagesBarFooterHeight + 1; // bottom bar + divider
  static const double _topPadding = 0;
  static const double _bottomPadding = 0;

  static double minHeightForVisibleRows(int visibleRows) {
    final clampedRows = visibleRows < 1 ? 1 : visibleRows;
    final rowsHeight = clampedRows * _rowHeight;
    final spacersHeight = (clampedRows - 1) * 8.0;
    final listSection =
        _topPadding + rowsHeight + spacersHeight + _bottomPadding + 8;
    return _resizeHandleHeight + listSection + _headerFooterHeight;
  }

  Widget proxyDecorator(Widget child, int index, Animation<double> animation) {
    return child;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listViewportHeight =
        height - _resizeHandleHeight - _headerFooterHeight - _topPadding - 8;
    final availableListHeight = listViewportHeight > 0 ? listViewportHeight : 0;
    final contentListHeight = pages.isEmpty
        ? 56.0
        : (pages.length * _rowHeight) + ((pages.length - 1) * _verticalSpacing);
    final needsScroll = contentListHeight > availableListHeight + 0.5;
    final activeIndex = pages.indexWhere((p) => p.id == activePageId);
    final transitionState = ref.watch(transitionProvider);

    int? backwardIndex;
    int? forwardIndex;
    if (activeIndex >= 0 && pages.isNotEmpty) {
      backwardIndex = activeIndex - 1;
      if (backwardIndex < 0) backwardIndex = pages.length - 1;

      forwardIndex = activeIndex + 1;
      if (forwardIndex >= pages.length) forwardIndex = 0;
    }

    return SizedBox(
      key: panelKey,
      height: height,
      child: Column(
        children: [
          _ResizeHandle(
            height: _resizeHandleHeight,
            axis: Axis.vertical,
            onResizeStart: onResizeStart,
            onResizeUpdate: onResizeUpdate,
            onResizeEnd: onResizeEnd,
            isActive: isResizeActive,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: _topPadding),
              child: ScrollConfiguration(
                behavior:
                    ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: ReorderableListView.builder(
                  onReorder: (oldIndex, newIndex) {
                    if (oldIndex < newIndex) {
                      newIndex -= 1;
                    }
                    (onReorder ?? (_, __) {})(oldIndex, newIndex);
                  },
                  padding: const EdgeInsets.fromLTRB(8, 0, 0, 8),
                  shrinkWrap: false,
                  physics:
                      needsScroll ? null : const NeverScrollableScrollPhysics(),
                  itemCount: pages.length,
                  buildDefaultDragHandles: false,
                  proxyDecorator: proxyDecorator,
                  itemBuilder: (ctx, i) {
                    bool showForwardIndicator = false;
                    bool showBackwardIndicator = false;
                    final p = pages[i];

                    if (pages.length != 1) {
                      if (pages.length == 2) {
                        if (activeIndex == 0 && activeIndex != i) {
                          showForwardIndicator = true;
                        } else if (activeIndex == 1 && activeIndex != i) {
                          showBackwardIndicator = true;
                        }
                      } else {
                        if (forwardIndex != null && i == forwardIndex) {
                          showForwardIndicator = true;
                        }
                        if (backwardIndex != null &&
                            i == backwardIndex &&
                            forwardIndex != backwardIndex) {
                          showBackwardIndicator = true;
                        }
                      }
                    }

                    final row = Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PageRow(
                        page: p,
                        active: p.id == activePageId,
                        showBackwardIndicator: showBackwardIndicator,
                        showForwardIndicator: showForwardIndicator,
                        transitionProgress:
                            _rowTransitionProgress(transitionState, p.id),
                        onSelect: onSelect,
                        onRename: onRename,
                        onDelete: onDelete,
                        pageCount: pages.length,
                        canRename: canRenamePage,
                        disableDelete: !canDeletePage || pages.length == 1,
                      ),
                    );
                    if (!canReorderPages) {
                      return KeyedSubtree(
                        key: ValueKey(p.id),
                        child: row,
                      );
                    }
                    return ReorderableDragStartListener(
                      key: ValueKey(p.id),
                      index: i,
                      child: row,
                    );
                  },
                ),
              ),
            ),
          ),
          Divider(height: 1, color: Settings.tacticalVioletTheme.border),
          SizedBox(
            height: _pagesBarFooterHeight,
            child: Row(
              children: [
                const SizedBox(width: _pagesBarControlInset),
                _SquareIconButton(
                  icon: LucideIcons.plus,
                  onTap: canAddPage ? onAdd : null,
                  tooltip: context.l10n.pagesBarAddPageTooltip,
                  color: Settings.tacticalVioletTheme.primary,
                  shortcutLabel: 'C',
                ),
                const Spacer(),
                if (onOpenRecentlyDeleted != null)
                  ShadTooltip(
                    builder: (context) =>
                        Text(context.l10n.pagesBarRecentlyDeletedTooltip),
                    child: ShadIconButton.ghost(
                      key: const ValueKey('pages-bar-deleted'),
                      width: _pagesBarControlSize,
                      height: _pagesBarControlSize,
                      padding: EdgeInsets.zero,
                      foregroundColor:
                          Settings.tacticalVioletTheme.mutedForeground,
                      hoverForegroundColor: Colors.white,
                      onPressed: onOpenRecentlyDeleted,
                      icon: const Icon(LucideIcons.archiveRestore, size: 18),
                      decoration: ShadDecoration(
                        border: ShadBorder(
                          radius: BorderRadius.circular(
                            _pagesBarInnerButtonRadius,
                          ),
                        ),
                      ),
                    ),
                  ),
                ShadIconButton.ghost(
                  key: const ValueKey('pages-bar-toggle'),
                  width: _pagesBarControlSize,
                  height: _pagesBarControlSize,
                  padding: EdgeInsets.zero,
                  foregroundColor: Colors.white,
                  onPressed: onCollapse,
                  icon: const Icon(LucideIcons.chevronUp,
                      size: 20, color: Colors.white),
                  decoration: ShadDecoration(
                    border: ShadBorder(
                      radius: BorderRadius.circular(
                        _pagesBarInnerButtonRadius,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  double? _rowTransitionProgress(PageTransitionState state, String pageId) {
    if (state.phase != PageTransitionPhase.preparing &&
        state.phase != PageTransitionPhase.animating) {
      return null;
    }
    if (state.sourcePageId == pageId) return (1 - state.progress).toDouble();
    if (state.targetPageId == pageId) return state.progress.toDouble();
    return null;
  }
}

class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({
    this.height,
    this.width,
    required this.axis,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.isActive,
  });

  final double? height;
  final double? width;
  final Axis axis;
  final VoidCallback onResizeStart;
  final ValueChanged<Offset> onResizeUpdate;
  final Future<void> Function() onResizeEnd;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return _ResizeHandleStateful(
      key: ValueKey('pages-bar-resize-${axis.name}'),
      height: height,
      width: width,
      axis: axis,
      onResizeStart: onResizeStart,
      onResizeUpdate: onResizeUpdate,
      onResizeEnd: onResizeEnd,
      isActive: isActive,
    );
  }
}

class _ResizeHandleStateful extends StatefulWidget {
  const _ResizeHandleStateful({
    super.key,
    this.height,
    this.width,
    required this.axis,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.isActive,
  });

  final double? height;
  final double? width;
  final Axis axis;
  final VoidCallback onResizeStart;
  final ValueChanged<Offset> onResizeUpdate;
  final Future<void> Function() onResizeEnd;
  final bool isActive;

  @override
  State<_ResizeHandleStateful> createState() => _ResizeHandleStatefulState();
}

class _ResizeHandleStatefulState extends State<_ResizeHandleStateful> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isHighlighted = widget.isActive || _isHovered;
    final handleColor = isHighlighted ? Settings.accentInk : Colors.transparent;
    final isHorizontalResize = widget.axis == Axis.horizontal;

    return MouseRegion(
      cursor: isHorizontalResize
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => widget.onResizeStart(),
        onPanUpdate: (details) => widget.onResizeUpdate(details.globalPosition),
        onPanEnd: (_) {
          widget.onResizeEnd();
        },
        onPanCancel: () {
          widget.onResizeEnd();
        },
        child: SizedBox(
          height: widget.height ?? double.infinity,
          width: widget.width ?? double.infinity,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Settings.easeOut,
              width: isHorizontalResize ? 2 : 36,
              height: isHorizontalResize ? 36 : 2,
              decoration: BoxDecoration(
                color: handleColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageRow extends StatefulWidget {
  const _PageRow({
    required this.page,
    required this.active,
    required this.showBackwardIndicator,
    required this.showForwardIndicator,
    required this.transitionProgress,
    required this.onSelect,
    required this.onRename,
    required this.onDelete,
    required this.pageCount,
    required this.canRename,
    required this.disableDelete,
  });

  final PageListItemViewModel page;
  final bool active;
  final bool showBackwardIndicator;
  final bool showForwardIndicator;
  final double? transitionProgress;
  final ValueChanged<String> onSelect;
  final ValueChanged<PageListItemViewModel>? onRename;
  final Future<void> Function(PageListItemViewModel page, int pageCount)?
      onDelete;
  final int pageCount;
  final bool canRename;
  final bool disableDelete;

  static const double _rowHeight = 40;
  static const double _rowRadius = 6;

  @override
  State<_PageRow> createState() => _PageRowState();
}

class _PageRowState extends State<_PageRow> {
  bool _hovered = false;

  void _rename() => widget.onRename?.call(widget.page);

  void _delete() => widget.onDelete?.call(widget.page, widget.pageCount);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const colors = Settings.tacticalVioletTheme;
    final fillProgress = widget.transitionProgress?.clamp(0.0, 1.0);
    final showActions =
        _hovered || widget.active || widget.transitionProgress != null;
    final isRaised = widget.active && fillProgress == null;
    // The chosen page, or one the page change's violet sweep is crossing.
    final onViolet = widget.active || fillProgress != null;
    final row = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_PageRow._rowRadius),
        ),
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(_PageRow._rowRadius),
          onTap: () => widget.onSelect(widget.page.id),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_PageRow._rowRadius),
            // Every layer is a Positioned.fill over one fixed-size box, so
            // the surface, the transition sweep, and the content share the
            // same rect in every state. (A Container would inset its child
            // by the resting border's width and shift everything 1px when
            // the row turns active, which has no border.)
            child: SizedBox(
              height: _PageRow._rowHeight,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: isRaised
                          ? Settings.raisedPrimary(_PageRow._rowRadius)
                          : BoxDecoration(
                              borderRadius:
                                  BorderRadius.circular(_PageRow._rowRadius),
                              border: Border.all(
                                color: Settings.tacticalVioletTheme.border,
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                    color: Settings.tacticalVioletTheme.card
                                        .withValues(alpha: 0.2),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4))
                              ],
                              color: Settings.tacticalVioletTheme.card,
                            ),
                    ),
                  ),
                  if (fillProgress != null)
                    Positioned.fill(
                      child: FractionallySizedBox(
                        widthFactor: fillProgress,
                        alignment: Alignment.centerLeft,
                        // The same surface as the active row, so the
                        // sweep's corners match at every width and it
                        // lands exactly on the active state.
                        child: DecoratedBox(
                          decoration:
                              Settings.raisedPrimary(_PageRow._rowRadius),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, right: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.page.shownName(context.l10n),
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          if (widget.showBackwardIndicator ||
                              widget.showForwardIndicator) ...[
                            const SizedBox(width: 6),
                            if (widget.showBackwardIndicator)
                              const KeybindBadge(label: "A"),
                            if (widget.showBackwardIndicator &&
                                widget.showForwardIndicator)
                              const SizedBox(width: 4),
                            if (widget.showForwardIndicator)
                              const KeybindBadge(label: "D"),
                            const SizedBox(width: 2),
                          ],
                          // The editor toolbar's glyphs: the light stroke,
                          // resting a step under white, white on hover.
                          if (showActions) ...[
                            ShadTooltip(
                              builder: (context) =>
                                  Text(context.l10n.commonRename),
                              child: ShadIconButton.ghost(
                                key: const ValueKey('page-rename'),
                                width: 24,
                                enabled: widget.canRename,
                                hoverBackgroundColor: Colors.transparent,
                                foregroundColor: widget.canRename
                                    ? Settings.toolbarGlyph
                                    : Colors.white24,
                                hoverForegroundColor: colors.foreground,
                                icon: const Icon(LucideIcons.pen200, size: 18),
                                onPressed: widget.canRename ? _rename : null,
                              ),
                            ),
                            const SizedBox(width: 2),
                            ShadTooltip(
                              builder: (context) =>
                                  Text(context.l10n.commonDelete),
                              // Red is barely there on violet (1.5:1), so on
                              // a violet row the trash lights up as a red
                              // button instead.
                              child: ShadIconButton.ghost(
                                key: const ValueKey('page-delete'),
                                width: 24,
                                height: onViolet ? 24 : null,
                                enabled: !widget.disableDelete,
                                hoverBackgroundColor: onViolet
                                    ? colors.destructive
                                    : Colors.transparent,
                                hoverForegroundColor: onViolet
                                    ? colors.foreground
                                    : colors.destructive,
                                foregroundColor: widget.disableDelete
                                    ? Colors.white24
                                    : Settings.toolbarGlyph,
                                icon:
                                    const Icon(LucideIcons.trash200, size: 18),
                                onPressed:
                                    widget.disableDelete ? null : _delete,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // What the row's buttons do, for whoever may use them. The last page
    // keeps a greyed Delete, as its button does.
    final menuItems = [
      if (widget.onRename != null)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.pencil, size: 16),
          onPressed: _rename,
          child: Text(context.l10n.commonRename),
        ),
      if (widget.onDelete != null)
        ShadContextMenuItem(
          leading: Icon(
            LucideIcons.trash2,
            size: 16,
            color: Settings.tacticalVioletTheme.destructive,
          ),
          enabled: !widget.disableDelete,
          onPressed: widget.disableDelete ? null : _delete,
          child: Text(context.l10n.commonDelete),
        ),
    ];
    if (menuItems.isEmpty) return row;
    return ContextMenuRegion(items: menuItems, child: row);
  }
}

class _SquareIconButton extends StatelessWidget {
  const _SquareIconButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    required this.color,
    this.shortcutLabel,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String tooltip;
  final Color color;
  final String? shortcutLabel;

  @override
  Widget build(BuildContext context) {
    final button = ShadTooltip(
      builder: (context) => Text(tooltip),
      // The primary button theme already raises this; the color is the base.
      child: ShadIconButton(
        backgroundColor: color,
        hoverBackgroundColor: color,
        foregroundColor: Colors.white,
        icon: Icon(icon, size: 20),
        width: _pagesBarControlSize,
        height: _pagesBarControlSize,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        decoration: ShadDecoration(
          border: ShadBorder(
            radius: BorderRadius.circular(_pagesBarInnerButtonRadius),
          ),
        ),
      ),
    );

    if (shortcutLabel == null || shortcutLabel!.isEmpty) {
      return button;
    }

    return SizedBox(
      width: _pagesBarControlSize,
      height: _pagesBarControlSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: button),
          Positioned(
            right: 6,
            bottom: 5,
            child: Text(
              shortcutLabel!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 7,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.9),
                    height: 1.0,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What Undo can say about [pageName] when it did not confirm a restore.
/// [strategyName] is null while the user is still in the page's strategy,
/// and names it (or is empty when unknown) once they have left. A failure
/// may be a reply that never arrived, so it says what it does not know.
@visibleForTesting
String undoFailedMessage(
  AppLocalizations l10n,
  String pageName,
  DeletedPageRestore outcome, {
  required String? strategyName,
}) {
  if (outcome == DeletedPageRestore.gone) {
    return l10n.pagesBarRestoreGone(pageName);
  }
  return switch (strategyName) {
    null => l10n.pagesBarRestoreUnconfirmed(pageName),
    '' => l10n.pagesBarRestoreUnconfirmedLeft(pageName),
    final name => l10n.pagesBarRestoreUnconfirmedIn(pageName, name),
  };
}
