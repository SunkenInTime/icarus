import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_library_models.dart';
import 'package:icarus/const/folder_icons.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/move_to_cloud_provider.dart';
import 'package:icarus/providers/collab/remote_library_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/draggable_widgets/item_menu.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Puts [item] in the folder [folderId] of [store], or at the top level when
/// it's null. Returns whether it moved. One on this device that goes to a
/// cloud folder returns false: that move takes a while and reports itself.
Future<bool> moveLibraryItem(
  WidgetRef ref,
  GridItem item, {
  required String? folderId,
  required LibraryWorkspace store,
}) async {
  if (item.store == LibraryWorkspace.local && store == LibraryWorkspace.cloud) {
    final moves = ref.read(moveToCloudProvider.notifier);
    switch (item) {
      case StrategyItem(:final strategyId):
        await moves.moveStrategy(strategyId, cloudFolderId: folderId);
      case FolderItem(:final folder):
        await moves.moveFolder(folder.id, cloudParentId: folderId);
    }
    return false;
  }
  final result = await switch (item) {
    StrategyItem(:final strategyId) =>
      ref.read(strategyProvider.notifier).moveToFolder(
            strategyID: strategyId,
            parentID: folderId,
            source: item.store == LibraryWorkspace.cloud
                ? StrategySource.cloud
                : StrategySource.local,
          ),
    FolderItem(:final folder) => ref.read(folderProvider.notifier).moveToFolder(
          folderID: folder.id,
          parentID: folderId,
          workspace: item.store,
        ),
  };
  return result.didSucceed;
}

/// The "Move to folder" item of a strategy's or folder's menu. With a mouse
/// the folders open beside the menu; for a finger they open in a dialog,
/// where the rows are big enough to tap.
class MoveToFolderMenuItem extends ConsumerStatefulWidget {
  const MoveToFolderMenuItem({
    super.key,
    required this.item,
    required this.name,
    required this.currentFolderId,
    required this.enabled,
    required this.closeMenus,
    required this.refusedOffline,
  });

  final GridItem item;
  final String name;

  /// The folder [item] is in now, null at the top level.
  final String? currentFolderId;
  final bool enabled;
  final VoidCallback closeMenus;
  final bool Function() refusedOffline;

  @override
  ConsumerState<MoveToFolderMenuItem> createState() =>
      _MoveToFolderMenuItemState();
}

class _MoveToFolderMenuItemState extends ConsumerState<MoveToFolderMenuItem> {
  static const _listWidth = 240.0;
  static const _rowHeight = 32.0;

  late final bool _byTouch = ContextMenuRegion.openedByTouch(context);

  /// Where the list opens, from the item's top-left corner.
  Offset? _listAt;

  /// Puts a list of [rows] beside this item and level with it, moved up only
  /// as far as it needs to fit. shadcn_ui would move a long list wholly above
  /// the item, and the way there crosses the items above, which closes it.
  void _placeList(int rows) {
    final item = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = item.localToGlobal(Offset.zero, ancestor: overlay);
    final height =
        math.min(rows * _rowHeight, _maxListHeight(overlay.size)) + 10;
    final right = at.dx + item.size.width - 4;
    final left = right + _listWidth <= overlay.size.width
        ? right
        : math.max(8.0, at.dx + 4 - _listWidth);
    final top = math.max(
      8.0,
      math.min(at.dy - 5, overlay.size.height - height - 8),
    );
    setState(() => _listAt = Offset(left, top) - at);
  }

  double _maxListHeight(Size window) => window.height * 0.6;

  void _move(_Place place) {
    widget.closeMenus();
    if (widget.refusedOffline()) return;
    _moveAndSay(ref, widget.item, place);
  }

  void _openDialog() {
    widget.closeMenus();
    if (widget.refusedOffline()) return;
    showShadDialog<void>(
      context: context,
      builder: (_) => MoveToFolderDialog(
        item: widget.item,
        name: widget.name,
        currentFolderId: widget.currentFolderId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final places = _places(ref, widget.item, widget.currentFolderId);
    final enabled = widget.enabled && places.any((place) => place.isOpen);
    if (_byTouch || !enabled) {
      return ShadContextMenuItem(
        leading: const Icon(LucideIcons.folderInput),
        enabled: enabled,
        onPressed: enabled ? _openDialog : null,
        child: Text(l10n.moveToFolder),
      );
    }
    return MouseRegion(
      onEnter: (_) => _placeList(places.length),
      child: ShadContextMenuItem(
        leading: const Icon(LucideIcons.folderInput),
        trailing: submenuArrow,
        constraints: const BoxConstraints.tightFor(width: _listWidth),
        anchor: switch (_listAt) {
          final at? => ShadAnchor(
              childAlignment: Alignment.topLeft,
              overlayAlignment: Alignment.topLeft,
              offset: at,
            ),
          null => null,
        },
        items: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: _maxListHeight(MediaQuery.sizeOf(context)),
            ),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final place in places)
                    ShadContextMenuItem(
                      key: place.key,
                      height: _rowHeight,
                      enabled: place.isOpen,
                      leading: _PlaceIcon(place),
                      trailing: _placeMark(context, place),
                      onPressed: () => _move(place),
                      child: _PlaceName(place),
                    ),
                ],
              ),
            ),
          ),
        ],
        child: Text(l10n.moveToFolder),
      ),
    );
  }
}

class MoveToFolderDialog extends ConsumerWidget {
  const MoveToFolderDialog({
    super.key,
    required this.item,
    required this.name,
    required this.currentFolderId,
  });

  final GridItem item;
  final String name;
  final String? currentFolderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ShadDialog(
      title: Text(context.l10n.moveToFolder),
      description: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      titlePinned: true,
      descriptionPinned: true,
      constraints: BoxConstraints(
        maxWidth: 420,
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final place in _places(ref, item, currentFolderId))
            ShadButton.ghost(
              key: place.key,
              width: double.infinity,
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              enabled: place.isOpen,
              onPressed: () {
                Navigator.of(context).pop();
                _moveAndSay(ref, item, place);
              },
              child: Expanded(
                child: Row(
                  children: [
                    _PlaceIcon(place),
                    const SizedBox(width: 10),
                    Expanded(child: _PlaceName(place)),
                    if (_placeMark(context, place) case final mark?) ...[
                      const SizedBox(width: 8),
                      mark,
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Somewhere an item can be moved to: the top level, or a folder.
class _Place {
  const _Place({
    required this.folder,
    required this.store,
    required this.depth,
    required this.isHere,
    required this.isOpen,
    this.uploads = false,
  });

  /// Null for the top level.
  final Folder? folder;
  final LibraryWorkspace store;
  final int depth;

  /// Where the item is now.
  final bool isHere;

  /// Whether the item can go here.
  final bool isOpen;

  /// Whether going here takes the item off this device, into the cloud.
  final bool uploads;

  Key get key => ValueKey('move-to-${folder?.id ?? 'top-level'}');
}

/// Everywhere [item] could be dropped, each folder under the one it's in. The
/// places it can't go stay in the list, so the tree reads as it does in the
/// library.
List<_Place> _places(WidgetRef ref, GridItem item, String? currentFolderId) {
  final moving = ref.watch(movingToCloudProvider);
  final cloud = item.store == LibraryWorkspace.cloud ||
          ref.watch(isCloudWorkspaceAvailableProvider)
      ? ref.watch(cloudAllFoldersProvider).valueOrNull ??
          const <CloudFolderEntry>[]
      : const <CloudFolderEntry>[];
  final cloudFolders = [
    for (final entry in cloud)
      if (entry.role == 'owner') entry.folder,
  ];
  final places = [
    _Place(
      folder: null,
      store: item.store,
      depth: 0,
      isHere: currentFolderId == null,
      isOpen: currentFolderId != null,
    ),
  ];

  void addTree(Iterable<Folder> folders, LibraryWorkspace store) {
    final children = <String?, List<Folder>>{};
    for (final folder in folders) {
      (children[folder.parentID] ??= []).add(folder);
    }
    void addUnder(String? parentId, int depth, {required bool inItself}) {
      final here = children.remove(parentId) ?? <Folder>[];
      here.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      for (final folder in here) {
        final isHere = store == item.store && folder.id == currentFolderId;
        final isItself =
            inItself || item is FolderItem && item.folder.id == folder.id;
        places.add(_Place(
          folder: folder,
          store: store,
          depth: depth,
          isHere: isHere,
          isOpen: !isHere && !isItself && !moving.contains(folder.id),
          uploads: store != item.store,
        ));
        addUnder(folder.id, depth + 1, inItself: isItself);
      }
    }

    addUnder(null, 0, inItself: false);
  }

  if (item.store == LibraryWorkspace.local) {
    addTree(
      ref.watch(localLibraryViewProvider).folders.value,
      LibraryWorkspace.local,
    );
  }
  addTree(cloudFolders, LibraryWorkspace.cloud);
  return places;
}

Future<void> _moveAndSay(WidgetRef ref, GridItem item, _Place place) async {
  final l10n = ref.read(l10nProvider);
  try {
    final moved = await moveLibraryItem(
      ref,
      item,
      folderId: place.folder?.id,
      store: place.store,
    );
    if (!moved) return;
  } catch (error, stackTrace) {
    AppErrorReporter.reportError(
      item is FolderItem
          ? l10n.folderMsgMoveFailed
          : l10n.strategyMsgMoveFailed,
      error: error,
      stackTrace: stackTrace,
      source: 'library:move_to_folder',
    );
    return;
  }
  Settings.showToast(
    message: l10n.moveToFolderDone(
      place.folder?.name ?? l10n.libraryTabMyLibrary,
    ),
    backgroundColor: Settings.tacticalVioletTheme.secondary,
  );
}

class _PlaceIcon extends StatelessWidget {
  const _PlaceIcon(this.place);

  final _Place place;

  @override
  Widget build(BuildContext context) {
    final folder = place.folder;
    return Padding(
      padding: EdgeInsets.only(left: 16.0 * place.depth),
      child: folder == null
          ? const Icon(LucideIcons.library, size: 16)
          : FolderIconView(
              iconId: folder.iconId,
              size: 16,
              color: Color.lerp(
                folder.customColor ??
                    Folder.folderColorMap[folder.color] ??
                    Colors.grey,
                Colors.white,
                0.25,
              )!,
            ),
    );
  }
}

class _PlaceName extends StatelessWidget {
  const _PlaceName(this.place);

  final _Place place;

  @override
  Widget build(BuildContext context) => Text(
        place.folder?.name ?? context.l10n.libraryTabMyLibrary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.start,
        style: const TextStyle(fontWeight: FontWeight.w400),
      );
}

Widget? _placeMark(BuildContext context, _Place place) {
  if (place.isHere) {
    // Bright, as the row it's in is dimmed.
    return Text(
      context.l10n.moveToFolderHere,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: ShadTheme.of(context).colorScheme.foreground,
      ),
    );
  }
  return place.uploads ? const Icon(LucideIcons.cloudUpload, size: 14) : null;
}
