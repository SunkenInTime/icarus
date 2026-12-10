import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_shape_context_menu.dart';
import 'package:icarus/widgets/mouse_watch.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

class CustomCircleUtilityWidget extends ConsumerWidget {
  const CustomCircleUtilityWidget({
    super.key,
    required this.id,
    this.diameterMeters,
    this.colorValue,
    this.opacityPercent,
    this.mapScale,
    this.showCenterMarker = true,
    this.centerMarkerVisible = true,
    this.outlinesCircle = true,
  });

  final String? id;
  final double? diameterMeters;
  final int? colorValue;
  final int? opacityPercent;
  final double? mapScale;
  final bool showCenterMarker;

  /// When false the center marker fades out but keeps its hit area, so the
  /// shape can still be grabbed the moment hover reveals it.
  final bool centerMarkerVisible;

  /// Whether this circle is an item on its own, laid out for the largest
  /// circle, so it outlines the one drawn. One around an agent leaves that to
  /// the agent's icon.
  final bool outlinesCircle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coord = CoordinateSystem.instance;
    final utility = _getUtility(ref);
    final effectiveMapScale = mapScale ?? 1.0;

    final effectiveDiameterMeters = diameterMeters ?? utility?.customDiameter;
    final effectiveColorValue = colorValue ?? utility?.customColorValue;
    final effectiveOpacityPercent =
        opacityPercent ?? utility?.customOpacityPercent;
    final hasAllRequiredValues = effectiveDiameterMeters != null &&
        effectiveColorValue != null &&
        effectiveOpacityPercent != null;
    assert(
      hasAllRequiredValues,
      'CustomCircleUtilityWidget requires explicit diameter/color/opacity values.',
    );
    if (!hasAllRequiredValues) {
      return const SizedBox.shrink();
    }

    final color = Color(effectiveColorValue);
    final fillOpacity = (effectiveOpacityPercent / 100).clamp(0.0, 1.0);
    final diameterInVirtual = CustomCircleUtility.diameterInVirtual(
      diameterMeters: effectiveDiameterMeters,
      mapScale: effectiveMapScale,
    );
    final maxDiameterInVirtual =
        CustomCircleUtility.maxDiameterInVirtual(effectiveMapScale);
    final scaledDiameter = coord.scale(diameterInVirtual);
    final scaledMaxDiameter = coord.scale(maxDiameterInVirtual);
    final markerSize = coord.scale(Settings.shapeCenterMarkerSize);

    final circle = SizedBox(
      width: scaledDiameter,
      height: scaledDiameter,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: fillOpacity),
          border: Border.all(color: color, width: coord.scale(2)),
        ),
      ),
    );

    return SizedBox(
      width: scaledMaxDiameter,
      height: scaledMaxDiameter,
      child: Stack(
        children: [
          Center(
            child: IgnorePointer(
              child: outlinesCircle ? EditorItemOutline(child: circle) : circle,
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
