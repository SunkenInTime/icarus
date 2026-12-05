import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/caption_card_provider.dart';
import 'package:icarus/providers/caption_lookup.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

export 'package:icarus/providers/caption_lookup.dart';

List<ShadContextMenuItem> buildCaptionMenuItems(
  BuildContext context,
  WidgetRef ref,
  String id,
) {
  if (id.isEmpty) return const [];
  final container = ProviderScope.containerOf(context, listen: false);
  final current = placedItemById(container, id)?.caption ?? '';
  return [
    ShadContextMenuItem(
      leading: const Icon(LucideIcons.messageSquareText, size: 16),
      child: Text(current.isEmpty
          ? context.l10n.canvasItemCreateCaption
          : context.l10n.canvasItemEditCaption),
      onPressed: () => container
          .read(captionCardProvider.notifier)
          .startWriting(id, currentCaptionPlace(container)),
    ),
  ];
}
