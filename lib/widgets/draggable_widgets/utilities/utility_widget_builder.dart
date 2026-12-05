import 'package:icarus/widgets/draggable_widgets/utilities/utility_widget_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

class UtilityWidgetBuilder extends ConsumerStatefulWidget {
  final PlacedUtility utility;
  final Function(DraggableDetails details) onDragEnd;
  final String id;
  final double rotation;
  final double length;
  const UtilityWidgetBuilder({
    required this.utility,
    required this.onDragEnd,
    required this.id,
    required this.rotation,
    required this.length,
    super.key,
  });
  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _UtilityWidgetBuilderState();
}

class _UtilityWidgetBuilderState extends ConsumerState<UtilityWidgetBuilder> {
  @override
  Widget build(BuildContext context) {
    final currentMap =
        ref.watch(mapProvider.select((state) => state.currentMap));
    final mapScale = Maps.mapScale[currentMap] ?? 1.0;
    final agentSize =
        ref.watch(strategySettingsProvider.select((state) => state.agentSize));
    final abilitySize = ref
        .watch(strategySettingsProvider.select((state) => state.abilitySize));
    return CanvasDraggable<PlacedUtility>(
      dot: widget.utility.position +
          CoordinateSystem.virtualToWorld(
            storedUtilityAnchor(utility: widget.utility, mapScale: mapScale),
          ),
      maxSimultaneousDrags: itemDragLimit(context),
      dragAnchorStrategy:
          ref.read(screenZoomProvider.notifier).zoomDragAnchorStrategy,
      data: widget.utility,
      childWhenDragging: const SizedBox.shrink(),

      feedback: Opacity(
        opacity: Settings.feedbackOpacity,
        child: ZoomTransform(
          child: UtilityData.utilityWidgets[widget.utility.type]!.createWidget(
            id: null,
            isAlly: widget.utility.isAlly,
            rotation: widget.rotation,
            length: widget.length,
            mapScale: mapScale,
            agentSize: agentSize,
            abilitySize: abilitySize,
            diameterMeters: widget.utility.customDiameter,
            widthMeters: widget.utility.customWidth,
            rectLengthMeters: widget.utility.customLength,
            colorValue: widget.utility.customColorValue,
            opacityPercent: widget.utility.customOpacityPercent,
          ),
        ),
      ),
      onDragEnd: (details) {
        widget.onDragEnd(details);
      },
      child: EditorItemOutline(
        child: UtilityData.utilityWidgets[widget.utility.type]!.createWidget(
          id: widget.id,
          isAlly: widget.utility.isAlly,
          mapScale: mapScale,
          agentSize: agentSize,
          abilitySize: abilitySize,
          diameterMeters: widget.utility.customDiameter,
          widthMeters: widget.utility.customWidth,
          rectLengthMeters: widget.utility.customLength,
          colorValue: widget.utility.customColorValue,
          opacityPercent: widget.utility.customOpacityPercent,
        ),
      ),
    );
  }
}
