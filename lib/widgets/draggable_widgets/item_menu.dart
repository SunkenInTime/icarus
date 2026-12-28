import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/delete_helpers.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// The right-click menu of anything placed on the canvas: what [add]s or opens
/// something, what [edit]s this item, what [copy]s it, then [delete], with a
/// line between the groups that have anything in them (DESIGN.md, Menus).
/// [debug] is for us: only a debug build shows it.
List<Widget> itemMenu({
  List<Widget> add = const [],
  List<Widget> edit = const [],
  List<Widget> copy = const [],
  List<Widget> debug = const [],
  List<Widget> delete = const [],
}) {
  final groups = [add, edit, copy, if (kDebugMode) debug, delete]
      .where((group) => group.isNotEmpty);
  return [
    for (final (index, group) in groups.indexed) ...[
      if (index > 0) const MenuDivider(),
      ...group,
    ],
  ];
}

/// Holds an icon's place in a menu item that has none, so its label lines up
/// with the others.
const menuIconSpace = SizedBox(width: 16);

/// Marks an item that opens a submenu.
const submenuArrow = Icon(LucideIcons.chevronRight, size: 16);

ShadContextMenuItem buildDeleteMenuItem({
  required String label,
  required VoidCallback onPressed,
}) {
  final red = Settings.tacticalVioletTheme.destructive;
  return ShadContextMenuItem(
    leading: Icon(LucideIcons.trash2, size: 16, color: red),
    onPressed: onPressed,
    child: Text(label, style: TextStyle(color: red)),
  );
}

/// The Delete of a placed item, which is anything but a lineup.
ShadContextMenuItem buildDeletePlacedMenuItem(WidgetRef ref, String id) =>
    buildDeleteMenuItem(
      label: ref.read(l10nProvider).commonDelete,
      onPressed: () => deleteFromMenu(ref, id),
    );
