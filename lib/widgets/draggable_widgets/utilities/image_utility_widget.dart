import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/widgets/draggable_widgets/adjacent_page_copy_menu.dart';
import 'package:icarus/widgets/draggable_widgets/caption_menu.dart';
import 'package:icarus/widgets/draggable_widgets/item_menu.dart';
import 'package:icarus/widgets/mouse_watch.dart';

class ImageUtilityWidget extends ConsumerWidget {
  const ImageUtilityWidget({
    super.key,
    required this.imagePath,
    required this.size,
    required this.id,
  });
  final String imagePath;
  final double size;
  final String? id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinateSystem = CoordinateSystem.instance;

    return MouseWatch(
      cursor: SystemMouseCursors.click,
      deleteTarget: (id?.isNotEmpty ?? false)
          ? HoveredDeleteTarget.utility(id: id!, ownerToken: Object())
          : null,
      contextMenuItems: (id?.isNotEmpty ?? false)
          ? (context) => itemMenu(
                edit: buildCaptionMenuItems(context, ref, id!),
                copy: buildAdjacentPageCopyMenuItems(ref, id!),
                delete: [buildDeletePlacedMenuItem(ref, id!)],
              )
          : null,
      child: AssetSvg(
        imagePath,
        width: coordinateSystem.scale(size),
        height: coordinateSystem.scale(size),
        fit: BoxFit.cover,
      ),
    );
  }
}
