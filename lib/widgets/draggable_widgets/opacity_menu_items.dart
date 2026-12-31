import 'package:flutter/widgets.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// The choices in a placed item's Opacity submenu, with [current] ticked.
class OpacityMenuItems extends StatelessWidget {
  const OpacityMenuItems({
    super.key,
    required this.steps,
    required this.current,
    required this.onPicked,
  });

  /// In percent.
  final List<int> steps;
  final int? current;
  final ValueChanged<int> onPicked;

  @override
  Widget build(BuildContext context) {
    final current = this.current;
    // An item set between two steps (a shape at 35% from the Shapes panel)
    // still finds its own value in the list, ticked.
    final choices = {...steps, if (current != null) current}.toList()..sort();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final percent in choices)
          ShadContextMenuItem(
            trailing: percent == current
                ? const MenuStateIcon(LucideIcons.check, size: 14)
                : null,
            onPressed: () => onPicked(percent),
            child: Text(context.l10n.shapeToolsOpacityPercent(percent)),
          ),
      ],
    );
  }
}
