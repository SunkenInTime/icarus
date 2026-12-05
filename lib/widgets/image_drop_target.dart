import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';

class ImageDropTarget extends ConsumerStatefulWidget {
  const ImageDropTarget({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _ImageDropTargetState();
}

class _ImageDropTargetState extends ConsumerState<ImageDropTarget> {
  bool isDragging = false;

  @override
  Widget build(BuildContext context) {
    final canEditPages = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canEditPages,
      ),
    );
    final canDrop = canEditPages &&
        ref.watch(platformPolicyProvider).supports(PlatformFeature.fileDrop);
    final showsDrop =
        isDragging && canDrop && ref.watch(strategyOpeningProvider) == null;

    return DropTarget(
      onDragEntered: (details) {
        setState(() {
          isDragging = true;
        });
      },
      onDragExited: (details) {
        setState(() {
          isDragging = false;
        });
      },
      onDragDone: (details) async {
        setState(() => isDragging = false);
        if (!ref.read(currentStrategyCapabilitiesProvider).canEditPages ||
            ref.read(strategyOpeningProvider) != null) {
          return;
        }
        if (!ensureFeatureAvailable(ref, PlatformFeature.fileDrop)) return;
        if (!ensureFeatureAvailable(ref, PlatformFeature.addImages)) return;
        final files = details.files;

        for (final file in files) {
          final parts = file.name.split('.');
          if (parts.length < 2) continue;
          final rawExtension = parts.last.toLowerCase();
          if (['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp']
              .contains(rawExtension)) {
            final fileExtension = '.$rawExtension';
            final imageBytes = await file.readAsBytes();
            if (!mounted) return;
            final strategyState = ref.read(strategyProvider);
            await ref.read(placedImageProvider.notifier).addImage(
                  imageBytes: imageBytes,
                  strategyId: strategyState.strategyId,
                  strategySource: strategyState.source,
                  fileExtension: fileExtension,
                );
          }
        }
      },
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (showsDrop)
            const Positioned.fill(
              child: ColoredBox(
                color: Color.fromARGB(118, 2, 2, 2),
              ),
            ),
          if (showsDrop)
            Positioned.fill(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(LucideIcons.download, size: 60),
                    const SizedBox(
                      height: 10,
                    ),
                    Text(
                      context.l10n.imageDropOverlayLabel,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.bold),
                    )
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
