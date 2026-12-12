import 'dart:ui';

import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';

enum UtilityType {
  spike,
  viewCone180,
  viewCone90,
  viewCone40,
  customCircle,
  customRectangle,
  controller,
  duelist,
  initiator,
  sentinel,
}

class UtilityData {
  final UtilityType type;

  UtilityData({required this.type});

  static Map<UtilityType, Utilities> utilityWidgets = {
    UtilityType.spike: ImageUtility(imagePath: 'assets/spike.svg', size: 20),
    UtilityType.viewCone180: ViewConeUtility(angle: 103, defaultLength: 50),
    UtilityType.viewCone90: ViewConeUtility(angle: 60, defaultLength: 50),
    UtilityType.viewCone40: ViewConeUtility(angle: 20, defaultLength: 50),
    UtilityType.customCircle: CustomCircleUtility(),
    UtilityType.customRectangle: CustomRectangleUtility(),
    UtilityType.controller: RoleIconUtility(
      imagePath: 'assets/agents/controller.webp',
    ),
    UtilityType.duelist: RoleIconUtility(
      imagePath: 'assets/agents/duelist.webp',
    ),
    UtilityType.initiator: RoleIconUtility(
      imagePath: 'assets/agents/initiator.webp',
    ),
    UtilityType.sentinel: RoleIconUtility(
      imagePath: 'assets/agents/sentinel.webp',
    ),
  };

  /// A view cone that sees all the way round, for finding where a flash would
  /// be seen from.
  ///
  /// It has no [UtilityType]: a build without the type refuses the whole
  /// strategy. It is saved as a [UtilityType.viewCone180] whose
  /// [PlacedUtility.angle] says 360. Older builds keep that field and draw a
  /// 103 degree cone.
  static final fullCircleCone = ViewConeUtility(
    angle: ViewConeUtility.fullCircleDegrees,
    defaultLength: 150,
  );

  static bool isViewCone(UtilityType type) {
    return type == UtilityType.viewCone180 ||
        type == UtilityType.viewCone90 ||
        type == UtilityType.viewCone40;
  }

  static double getViewConeAngle(UtilityType type) {
    switch (type) {
      case UtilityType.viewCone180:
        return 103;
      case UtilityType.viewCone90:
        return 60;
      case UtilityType.viewCone40:
        return 20;
      default:
        return 0;
    }
  }

  static bool isViewConePresetType(UtilityType type) => isViewCone(type);

  static bool isCustomShape(UtilityType type) {
    return type == UtilityType.customCircle ||
        type == UtilityType.customRectangle;
  }

  static bool isPlacedShape(PlacedUtility utility) =>
      utility.mapDoor == null && isCustomShape(utility.type);

  static bool isRoleIcon(UtilityType type) {
    return type == UtilityType.controller ||
        type == UtilityType.duelist ||
        type == UtilityType.initiator ||
        type == UtilityType.sentinel;
  }

  /// Whether [type] has a visible orientation on the canvas.
  ///
  /// Other utility types may retain a legacy rotation value in saved data,
  /// but their normal canvas widgets are deliberately rendered upright.
  static bool usesRotation(UtilityType type) {
    return isViewCone(type) || type == UtilityType.customRectangle;
  }

  static bool isAgentAttachable(UtilityType type) {
    return isViewCone(type) || type == UtilityType.customCircle;
  }

  static ViewConeUtility getViewConePreset(UtilityType type) {
    return utilityWidgets[type]! as ViewConeUtility;
  }

  static double getViewConeSpawnAngle(UtilityType type) {
    switch (type) {
      case UtilityType.viewCone180:
        return 180;
      case UtilityType.viewCone90:
        return 90;
      case UtilityType.viewCone40:
        return 40;
      default:
        return 0;
    }
  }
}

class VisionConeToolData implements DraggableData {
  final UtilityType type;
  final double angle;
  final Offset centerPoint;
  final double length;

  const VisionConeToolData({
    required this.type,
    required this.angle,
    required this.centerPoint,
    required this.length,
  });

  factory VisionConeToolData.fromType(UtilityType type) {
    final utility = UtilityData.getViewConePreset(type);
    return VisionConeToolData(
      type: type,
      angle: UtilityData.getViewConeSpawnAngle(type),
      centerPoint: utility.getCenterPoint(),
      length: utility.defaultLength,
    );
  }

  factory VisionConeToolData.fullCircle() {
    final utility = UtilityData.fullCircleCone;
    return VisionConeToolData(
      type: UtilityType.viewCone180,
      angle: utility.angle,
      centerPoint: utility.getCenterPoint(),
      length: utility.defaultLength,
    );
  }

  bool get isFullCircle => angle == ViewConeUtility.fullCircleDegrees;
}

class SpikeToolData implements DraggableData {
  final UtilityType type;
  final Offset centerPoint;

  const SpikeToolData({
    required this.type,
    required this.centerPoint,
  });

  factory SpikeToolData.fromUtility(ImageUtility utility) {
    return SpikeToolData(
      type: UtilityType.spike,
      centerPoint: utility.getAnchorPoint(),
    );
  }

  Offset getScaledCenterPoint({
    required double scaleFactor,
    required double screenZoom,
  }) {
    return centerPoint.scale(
        scaleFactor * screenZoom, scaleFactor * screenZoom);
  }
}

class CustomShapeToolData implements DraggableData {
  final UtilityType type;
  final Offset centerPoint;
  final double diameterMeters;
  final double widthMeters;
  final double rectLengthMeters;
  final int colorValue;
  final int opacityPercent;

  /// A rectangle that colours only the map's floor ([PlacedUtility.isZone]).
  final bool isZone;

  const CustomShapeToolData({
    required this.type,
    required this.centerPoint,
    required this.diameterMeters,
    required this.widthMeters,
    required this.rectLengthMeters,
    required this.colorValue,
    required this.opacityPercent,
    this.isZone = false,
  });

  factory CustomShapeToolData.circle({
    required double diameterMeters,
    required double mapScale,
    required int colorValue,
    required int opacityPercent,
  }) {
    final maxDiameter = CustomCircleUtility.maxDiameterInVirtual(mapScale);
    return CustomShapeToolData(
      type: UtilityType.customCircle,
      centerPoint: Offset(maxDiameter / 2, maxDiameter / 2),
      diameterMeters: diameterMeters,
      widthMeters: 0,
      rectLengthMeters: 0,
      colorValue: colorValue,
      opacityPercent: opacityPercent,
    );
  }

  factory CustomShapeToolData.rectangle({
    required double widthMeters,
    required double rectLengthMeters,
    required double mapScale,
    required int colorValue,
    required int opacityPercent,
    required bool isZone,
  }) {
    final width = widthMeters * AgentData.inGameMetersDiameter * mapScale;
    final rectLength =
        rectLengthMeters * AgentData.inGameMetersDiameter * mapScale;
    return CustomShapeToolData(
      type: UtilityType.customRectangle,
      centerPoint: Offset(rectLength / 2, width / 2),
      diameterMeters: 0,
      widthMeters: widthMeters,
      rectLengthMeters: rectLengthMeters,
      colorValue: colorValue,
      opacityPercent: opacityPercent,
      isZone: isZone,
    );
  }

  Offset getScaledCenterPoint({
    required double scaleFactor,
    required double screenZoom,
  }) {
    return centerPoint.scale(
        scaleFactor * screenZoom, scaleFactor * screenZoom);
  }
}

class RoleIconToolData implements DraggableData {
  final UtilityType type;
  final Offset centerPoint;

  const RoleIconToolData({
    required this.type,
    required this.centerPoint,
  });

  factory RoleIconToolData.fromType({
    required UtilityType type,
    required double agentSize,
  }) {
    return RoleIconToolData(
      type: type,
      centerPoint: UtilityData.utilityWidgets[type]!.getAnchorPoint(
        agentSize: agentSize,
      ),
    );
  }

  Offset getScaledCenterPoint({
    required double scaleFactor,
    required double screenZoom,
  }) {
    return centerPoint.scale(
      scaleFactor * screenZoom,
      scaleFactor * screenZoom,
    );
  }
}

class TextToolData implements DraggableData {
  final Offset centerPoint;
  final double width;
  final double height;
  final int? tagColorValue;

  const TextToolData({
    required this.centerPoint,
    required this.width,
    required this.height,
    required this.tagColorValue,
  });

  factory TextToolData.defaults({int? tagColorValue}) {
    const width = 185.0;
    const height = 40.0;
    return TextToolData(
      centerPoint: const Offset(width / 2, height / 2),
      width: width,
      height: height,
      tagColorValue: tagColorValue,
    );
  }

  Offset getScaledCenterPoint({
    required double scaleFactor,
    required double screenZoom,
  }) {
    final coordinateSystem = CoordinateSystem.instance;
    final scaledCenter = Offset(
      coordinateSystem.worldWidthToScreen(centerPoint.dx),
      coordinateSystem.worldHeightToScreen(centerPoint.dy),
    );
    return scaledCenter.scale(screenZoom, screenZoom);
  }
}

sealed class Utilities {
  Offset getAnchorPoint(
      {String? id,
      double? length,
      double? rotation,
      double? mapScale,
      double? agentSize,
      double? abilitySize,
      double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters});

  Offset getSize(
      {double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters,
      double? agentSize,
      double? abilitySize,
      double? mapScale});
}

class ImageUtility extends Utilities {
  final String imagePath;
  final double size;

  ImageUtility({required this.imagePath, required this.size});

  @override
  Offset getAnchorPoint(
      {String? id,
      double? length,
      double? rotation,
      double? mapScale,
      double? agentSize,
      double? abilitySize,
      double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters}) {
    return Offset(size / 2, size / 2);
  }

  @override
  Offset getSize(
      {double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters,
      double? agentSize,
      double? abilitySize,
      double? mapScale}) {
    return Offset(size, size);
  }
}

class ViewConeUtility extends Utilities {
  final double angle;
  final double defaultLength;

  static const double maxLength = 300;
  static const double minLength = 40;
  static const double iconTopOffset = 7.5;
  static const double fullCircleDegrees = 360;
  static const Offset anchorPointVirtual = Offset(
    maxLength,
    maxLength + iconTopOffset,
  );
  static const double totalWidthVirtual = maxLength * 2;
  static double get totalHeightVirtual =>
      anchorPointVirtual.dy + (Settings.utilityIconSize / 2);

  ViewConeUtility({
    required this.angle,
    this.defaultLength = 50,
  });

  @override
  Offset getAnchorPoint(
      {String? id,
      double? length,
      double? rotation,
      double? mapScale,
      double? agentSize,
      double? abilitySize,
      double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters}) {
    return anchorPointVirtual;
  }

  /// Center point of the eye icon used as canonical placement anchor.
  Offset getCenterPoint() {
    return getAnchorPoint();
  }

  /// Returns the drag anchor point in physical pixels.
  Offset getScaledCenterPoint({
    required double scaleFactor,
    required double screenZoom,
  }) {
    final center = getCenterPoint();
    return center.scale(scaleFactor * screenZoom, scaleFactor * screenZoom);
  }

  @override
  Offset getSize(
      {double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters,
      double? agentSize,
      double? abilitySize,
      double? mapScale}) {
    return Offset(
      totalWidthVirtual,
      totalHeightVirtual,
    );
  }
}

class CustomCircleUtility extends Utilities {
  // Brimstone's and Clove's smokes reach 55 m from them (5500 cm in the game
  // files), the largest circle a player has a reason to draw. Saved circles
  // are placed by a box this wide, so changing it needs a migration
  // (CustomCircleBoxMigration).
  static const double maxDiameterMeters = 110.0;

  static double diameterInVirtual({
    required double diameterMeters,
    required double mapScale,
  }) {
    return diameterMeters * AgentData.inGameMetersDiameter * mapScale;
  }

  static double maxDiameterInVirtual(double mapScale) {
    return diameterInVirtual(
      diameterMeters: maxDiameterMeters,
      mapScale: mapScale,
    );
  }

  @override
  Offset getAnchorPoint(
      {String? id,
      double? length,
      double? rotation,
      double? mapScale,
      double? agentSize,
      double? abilitySize,
      double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters}) {
    assert(mapScale != null, 'mapScale must be provided');
    final diameter = maxDiameterInVirtual(mapScale!);
    return Offset(diameter / 2, diameter / 2);
  }

  @override
  Offset getSize(
      {double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters,
      double? agentSize,
      double? abilitySize,
      double? mapScale}) {
    assert(mapScale != null, 'mapScale must be provided');
    final diameter = maxDiameterInVirtual(mapScale!);
    return Offset(diameter, diameter);
  }
}

class CustomRectangleUtility extends Utilities {
  // Bind is the widest map at 107 m, and the limit matches the largest circle.
  // A rectangle is saved by its own top-left, so changing this moves nothing.
  static const double maxSideMeters = 110.0;

  @override
  Offset getAnchorPoint(
      {String? id,
      double? length,
      double? rotation,
      double? mapScale,
      double? agentSize,
      double? abilitySize,
      double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters}) {
    assert(mapScale != null, 'mapScale must be provided');
    if (widthMeters == null || rectLengthMeters == null) return Offset.zero;
    final width = widthMeters * AgentData.inGameMetersDiameter * mapScale!;
    final rectLength =
        rectLengthMeters * AgentData.inGameMetersDiameter * mapScale;
    return Offset(rectLength / 2, width / 2);
  }

  @override
  Offset getSize(
      {double? diameterMeters,
      double? widthMeters,
      double? rectLengthMeters,
      double? agentSize,
      double? abilitySize,
      double? mapScale}) {
    assert(widthMeters != null, 'widthMeters must be provided');
    assert(rectLengthMeters != null, 'rectLengthMeters must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    final width = widthMeters! * AgentData.inGameMetersDiameter * mapScale!;
    final rectLength =
        rectLengthMeters! * AgentData.inGameMetersDiameter * mapScale;
    return Offset(rectLength, width);
  }
}

class RoleIconUtility extends Utilities {
  final String imagePath;

  RoleIconUtility({required this.imagePath});

  @override
  Offset getAnchorPoint({
    String? id,
    double? length,
    double? rotation,
    double? mapScale,
    double? agentSize,
    double? abilitySize,
    double? diameterMeters,
    double? widthMeters,
    double? rectLengthMeters,
  }) {
    assert(agentSize != null, 'agentSize must be provided');
    return Offset(agentSize! / 2, agentSize / 2);
  }

  @override
  Offset getSize({
    double? diameterMeters,
    double? widthMeters,
    double? rectLengthMeters,
    double? agentSize,
    double? abilitySize,
    double? mapScale,
  }) {
    assert(agentSize != null, 'agentSize must be provided');
    return Offset(agentSize!, agentSize);
  }
}
