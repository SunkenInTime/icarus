import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_shape_context_menu.dart';
import 'package:icarus/widgets/map_floor_clip.dart';
import 'package:icarus/widgets/mouse_watch.dart';

class CustomRectangleUtilityWidget extends ConsumerWidget {
  const CustomRectangleUtilityWidget({
    super.key,
    required this.id,
    this.widthMeters,
    this.rectLengthMeters,
    this.colorValue,
    this.opacityPercent,
    this.mapScale,
    this.showCenterMarker = true,
    this.centerMarkerVisible = true,
    this.isZone = false,
    this.outlineVisible = false,
    this.order,
    this.onMarkerHover,
  });

  final String? id;
  final double? widthMeters;
  final double? rectLengthMeters;
  final int? colorValue;
  final int? opacityPercent;
  final double? mapScale;
  final bool showCenterMarker;

  /// When false the center marker fades out but keeps its hit area, so the
  /// shape can still be grabbed the moment hover reveals it.
  final bool centerMarkerVisible;

  /// A zone colours only the map's floor inside it ([PlacedUtility.isZone]).
  /// A plain rectangle is filled and edged over everything.
  final bool isZone;

  /// A zone's whole edge, walls and all. Off at rest, where only the map's
  /// floor takes the colour; on while the shape is being changed. A plain
  /// rectangle always shows its edge.
  final bool outlineVisible;

  /// Where this zone sits among the page's shapes, lowest first: a zone
  /// above this one colours the floor where the two cross.
  final int? order;

  /// The pointer reached the center marker: the user is going for the shape.
  final VoidCallback? onMarkerHover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coord = CoordinateSystem.instance;
    final utility = _getUtility(ref);
    final effectiveMapScale = mapScale ?? 1.0;

    final effectiveWidthMeters = widthMeters ?? utility?.customWidth;
    final effectiveLengthMeters = rectLengthMeters ?? utility?.customLength;
    final effectiveColorValue = colorValue ?? utility?.customColorValue;
    final effectiveOpacityPercent =
        opacityPercent ?? utility?.customOpacityPercent;
    final hasAllRequiredValues = effectiveWidthMeters != null &&
        effectiveLengthMeters != null &&
        effectiveColorValue != null &&
        effectiveOpacityPercent != null;
    assert(
      hasAllRequiredValues,
      'CustomRectangleUtilityWidget requires explicit width/length/color/opacity values.',
    );
    if (!hasAllRequiredValues) {
      return const SizedBox.shrink();
    }

    final color = Color(effectiveColorValue);
    final fillOpacity = (effectiveOpacityPercent / 100).clamp(0.0, 1.0);
    final widthInVirtual = effectiveWidthMeters *
        AgentData.inGameMetersDiameter *
        effectiveMapScale;
    final lengthInVirtual = effectiveLengthMeters *
        AgentData.inGameMetersDiameter *
        effectiveMapScale;
    final scaledWidth = coord.scale(widthInVirtual);
    final scaledLength = coord.scale(lengthInVirtual);
    final markerSize = coord.scale(Settings.shapeCenterMarkerSize);

    return SizedBox(
      width: scaledLength,
      height: scaledWidth,
      child: Stack(
        children: [
          if (isZone) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: MapFloorClip(
                  order: order,
                  child: ColoredBox(
                    color: color.withValues(alpha: fillOpacity),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: outlineVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  curve: Settings.easeOut,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: color, width: coord.scale(2)),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
          ] else
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: fillOpacity),
                    border: Border.all(color: color, width: coord.scale(2)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          if (showCenterMarker)
            Center(
              child: MouseWatch(
                cursor: SystemMouseCursors.click,
                deleteTarget: (id?.isNotEmpty ?? false)
                    ? HoveredDeleteTarget.utility(id: id!, ownerToken: Object())
                    : null,
                contextMenuItems: (id?.isNotEmpty ?? false) && utility != null
                    ? (context) =>
                        buildCustomShapeContextMenuItems(context, ref, utility)
                    : null,
                child: MouseRegion(
                  opaque: false,
                  onEnter: (_) => onMarkerHover?.call(),
                  child: AnimatedOpacity(
                    opacity: centerMarkerVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 150),
                    curve: Settings.easeOut,
                    child: Container(
                      width: markerSize,
                      height: markerSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.9),
                        border: Border.all(
                            color: Colors.white, width: coord.scale(2)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  PlacedUtility? _getUtility(WidgetRef ref) {
    if (id == null) return null;
    try {
      return ref
          .watch(utilityProvider)
          .firstWhere((element) => element.id == id);
    } catch (_) {
      return null;
    }
  }
}
