part of 'pages_bar.dart';

class PageListItemViewModel {
  const PageListItemViewModel({
    required this.id,
    required this.name,
    this.isAutoNamed = false,
  });

  final String id;
  final String name;
  final bool isAutoNamed;

  String shownName(AppLocalizations l10n) =>
      shownPageName(l10n, name: name, isAutoNamed: isAutoNamed);
}

class PagesPanel {
  const PagesPanel({
    required this.pages,
    required this.activePageId,
    required this.onSelect,
    required this.onAdd,
    required this.onRename,
    required this.onDelete,
    required this.onReorder,
    required this.onOpenRecentlyDeleted,
  });

  final List<PageListItemViewModel> pages;
  final String activePageId;
  final ValueChanged<String> onSelect;
  final VoidCallback? onAdd;
  final ValueChanged<PageListItemViewModel>? onRename;

  final ValueChanged<PageListItemViewModel>? onDelete;

  final void Function(int oldIndex, int newIndex)? onReorder;

  final VoidCallback? onOpenRecentlyDeleted;
}

class _PageBarData {
  const _PageBarData({
    required this.pages,
    required this.activePageId,
    required this.activeName,
  });

  final List<PageListItemViewModel> pages;
  final String activePageId;
  final String activeName;
}

_PageBarData _pageBarData(
  AppLocalizations l10n,
  List<PageListItemViewModel> pages,
  String? activePageId,
) {
  final resolvedActiveId = activePageId ?? pages.first.id;
  final activeName = pages
      .firstWhere(
        (page) => page.id == resolvedActiveId,
        orElse: () => pages.first,
      )
      .shownName(l10n);
  return _PageBarData(
    pages: pages,
    activePageId: resolvedActiveId,
    activeName: activeName,
  );
}
