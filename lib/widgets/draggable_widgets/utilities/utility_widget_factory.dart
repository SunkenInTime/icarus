import 'package:flutter/widgets.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_circle_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_rectangle_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/image_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/role_icon_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/view_cone_widget.dart';

extension UtilityWidgetCreation on Utilities {
  Widget createWidget({
    String? id,
    bool isAlly = true,
    double? rotation,
    double? length,
    double? mapScale,
    double? agentSize,
    double? abilitySize,
    double? diameterMeters,
    double? widthMeters,
    double? rectLengthMeters,
    bool showCenterMarker = true,
    int? colorValue,
    int? opacityPercent,
  }) =>
      switch (this) {
        final ImageUtility utility => ImageUtilityWidget(
            imagePath: utility.imagePath,
            size: utility.size,
            id: id,
          ),
        final ViewConeUtility utility => ViewConeWidget(
            id: id,
            angle: utility.angle,
            rotation: rotation,
            length: length ?? utility.defaultLength,
            showCenterMarker: showCenterMarker,
          ),
        final CustomCircleUtility _ => () {
            assert(mapScale != null, 'mapScale must be provided');
            assert(diameterMeters != null, 'diameterMeters must be provided');
            assert(colorValue != null, 'colorValue must be provided');
            assert(opacityPercent != null, 'opacityPercent must be provided');
            return CustomCircleUtilityWidget(
              id: id,
              mapScale: mapScale,
              diameterMeters: diameterMeters,
              colorValue: colorValue,
              opacityPercent: opacityPercent,
              showCenterMarker: showCenterMarker,
            );
          }(),
        final CustomRectangleUtility _ => () {
            assert(mapScale != null, 'mapScale must be provided');
            assert(widthMeters != null, 'widthMeters must be provided');
            assert(
              rectLengthMeters != null,
              'rectLengthMeters must be provided',
            );
            assert(colorValue != null, 'colorValue must be provided');
            assert(opacityPercent != null, 'opacityPercent must be provided');
            return CustomRectangleUtilityWidget(
              id: id,
              mapScale: mapScale,
              widthMeters: widthMeters,
              rectLengthMeters: rectLengthMeters,
              colorValue: colorValue,
              opacityPercent: opacityPercent,
              showCenterMarker: showCenterMarker,
            );
          }(),
        final RoleIconUtility utility => () {
            assert(agentSize != null, 'agentSize must be provided');
            return RoleIconUtilityWidget(
              imagePath: utility.imagePath,
              isAlly: isAlly,
              size: agentSize!,
              id: id,
            );
          }(),
      };
}
