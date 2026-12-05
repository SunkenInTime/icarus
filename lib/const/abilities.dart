import 'dart:math' as math;
import 'dart:ui';

import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/deadlock_barrier_mesh_geometry.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';

// Ability range inputs are gameplay measurements. CircleAbility and
// SectorCircleAbility treat size/innerRangeSize as radii and convert them with
// AgentData.inGameMetersDiameter; other shapes use AgentData.inGameMeters where
// their dimensions represent direct lengths.

bool isRotatable(Ability ability) {
  switch (ability) {
    case SquareAbility():
      return true;
    case CenterSquareAbility():
      return true;
    case RotatableImageAbility():
      return true;
    case SectorCircleAbility():
      return true;
    case DeadlockBarrierMeshAbility():
      return true;
    default:
      return false;
  }
}

/// Plain icons: no shape of their own, just a glyph in a tile.
bool turnsGlyph(Ability ability) =>
    ability is BaseAbility || ability is ImageAbility;

/// Whether a placed ability's rotation turns its glyph, so a directional icon
/// can point down a lane. A plain icon with a vision cone keeps its glyph
/// upright: its rotation is the cone's.
bool drawsGlyphRotation(PlacedAbility ability) {
  final data = ability.data.abilityData;
  return data != null &&
      turnsGlyph(data) &&
      AbilityVisionConeSpec.forAbility(ability.data) == null;
}

/// The rotation a glyph is drawn with, before the side flip. A turned glyph
/// points along the map, but an icon nobody turned stores 0 and must stay
/// upright on both sides, so on defense it draws as half a turn, which the
/// flip brings back upright.
double uprightGlyphRotation(double rotation, {required bool isAttack}) =>
    rotation == 0 && !isAttack ? math.pi : rotation;

double _squareRenderedWidth({
  required bool isWall,
  required double width,
  required double mapScale,
  required double abilitySize,
}) {
  return isWall ? abilitySize * 2 : width * mapScale;
}

double _squareRenderedHeight({
  required double height,
  required double distanceBetweenAOE,
  required double mapScale,
}) {
  return (height * mapScale) + (distanceBetweenAOE * mapScale) + 7.5;
}

sealed class Ability {
  Offset getAnchorPoint({double? mapScale, double? abilitySize});
  Offset getSize({double? mapScale, double? abilitySize});
}

class BaseAbility extends Ability {
  final String iconPath;

  BaseAbility({required this.iconPath});

  @override
  Offset getAnchorPoint({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    return Offset(abilitySize! / 2, abilitySize / 2);
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    return Offset(abilitySize!, abilitySize);
  }
}

/// An icon with a wall the user shapes (Harbor's High Tide). The wall is
/// drawn and hit on the canvas, not in this box, so the icon's box and the
/// positions saved with it stay as they were before abilities had walls.
class GuidedWallAbility extends BaseAbility {
  GuidedWallAbility({
    required super.iconPath,
    required this.maxLengthMeters,
    required this.defaultLengthMeters,
  });

  /// How far the wall can run along its path.
  final double maxLengthMeters;

  /// The straight wall a new one starts with.
  final double defaultLengthMeters;
}

class ImageAbility extends Ability {
  final String imagePath;
  final double size;
  final Color? inactiveTraceColor;

  ImageAbility({
    required this.imagePath,
    required this.size,
    this.inactiveTraceColor,
  });

  bool get supportsInactiveState => inactiveTraceColor != null;

  @override
  Offset getAnchorPoint({double? mapScale, double? abilitySize}) {
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(size * mapScale! / 2, size * mapScale / 2);
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(size * mapScale!, size * mapScale);
  }
}

class CircleAbility extends Ability {
  CircleAbility({
    required this.iconPath,
    required size,
    required this.rangeOutlineColor,
    this.hasCenterDot,
    this.rangeFillColor,
    this.innerRangeColor,
    this.opacity,
    double? innerRangeSize,
    double? storedSize,
  })  : assert(
          innerRangeSize == null || innerRangeColor != null,
          'innerRangeColor is required when innerRangeSize is set',
        ),
        size = size * AgentData.inGameMetersDiameter,
        storedSize = (storedSize ?? size) * AgentData.inGameMetersDiameter,
        innerRangeSize = innerRangeSize != null
            ? innerRangeSize * AgentData.inGameMetersDiameter
            : null;

  final double size;

  /// The size saved positions were placed at. A saved circle's position is
  /// the top-left of a box this big, so when Riot changes the radius, this
  /// keeps the old one: the circle is drawn at [size], centered in the box,
  /// and stays centered where the user put it.
  final double storedSize;
  final Color rangeOutlineColor;
  final String iconPath;

  final bool? hasCenterDot;
  final Color? rangeFillColor;
  final Color? innerRangeColor;
  final int? opacity;
  final double? innerRangeSize;

  bool get hasInnerRange => innerRangeSize != null;

  @override
  Offset getAnchorPoint({
    double? mapScale,
    double? abilitySize,
  }) {
    assert(mapScale != null, 'mapScale must be provided');
    return Offset((storedSize * mapScale!) / 2, (storedSize * mapScale) / 2);
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(storedSize * mapScale!, storedSize * mapScale);
  }
}

class SectorCircleAbility extends Ability {
  static const double handleTopInsetVirtual = 7.5;
  SectorCircleAbility({
    required this.iconPath,
    required size,
    required this.rangeOutlineColor,
    required this.sweepAngleDegrees,
    this.hasCenterDot = true,
    this.rangeFillColor,
    this.innerRangeColor,
    this.opacity = 70,
    double? innerRangeSize,
  })  : assert(
          innerRangeSize == null || innerRangeColor != null,
          'innerRangeColor is required when innerRangeSize is set',
        ),
        size = size * AgentData.inGameMetersDiameter,
        innerRangeSize = innerRangeSize != null
            ? innerRangeSize * AgentData.inGameMetersDiameter
            : null;

  final double size;
  final Color rangeOutlineColor;
  final String iconPath;
  final double sweepAngleDegrees;

  final bool hasCenterDot;
  final Color? rangeFillColor;
  final Color? innerRangeColor;
  final int? opacity;
  final double? innerRangeSize;

  bool get hasInnerRange => innerRangeSize != null;

  @override
  Offset getAnchorPoint({
    double? mapScale,
    double? abilitySize,
  }) {
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(
      (size * mapScale!) / 2,
      (size * mapScale) / 2 + handleTopInsetVirtual,
    );
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(
      size * mapScale!,
      size * mapScale + handleTopInsetVirtual,
    );
  }
}

class SquareAbility extends Ability {
  final double width;
  final double height;
  final String iconPath;
  final Color color;

  final double distanceBetweenAOE;
  final bool isWall;
  final bool hasTopborder;
  final bool hasSideBorders;
  final bool isTransparent;
  final bool supportsInactiveState;

  SquareAbility({
    required this.width,
    required this.height,
    required this.iconPath,
    required this.color,
    this.distanceBetweenAOE = 0,
    this.isWall = false,
    this.hasTopborder = false,
    this.hasSideBorders = false,
    this.isTransparent = false,
    this.supportsInactiveState = false,
    double? minHeight,
  }) : assert(
          !supportsInactiveState || isWall,
          'Inactive square traces are only supported for walls',
        );

  @override
  Offset getAnchorPoint({
    double? mapScale,
    double? abilitySize,
  }) {
    assert(mapScale != null, 'mapScale must be provided');
    abilitySize ??= Settings.abilitySize;

    return Offset(
      _squareRenderedWidth(
            isWall: isWall,
            width: width,
            mapScale: mapScale!,
            abilitySize: abilitySize,
          ) /
          2,
      _squareRenderedHeight(
        height: height,
        distanceBetweenAOE: distanceBetweenAOE,
        mapScale: mapScale,
      ),
    );
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');

    return Offset(
      _squareRenderedWidth(
        isWall: isWall,
        width: width,
        mapScale: mapScale!,
        abilitySize: abilitySize!,
      ),
      _squareRenderedHeight(
        height: height,
        distanceBetweenAOE: distanceBetweenAOE,
        mapScale: mapScale,
      ),
    );
  }
}

class CenterSquareAbility extends Ability {
  final double width;
  final double height;
  final String iconPath;
  final Color color;

  CenterSquareAbility({
    required this.width,
    required this.height,
    required this.iconPath,
    required this.color,
    double? minHeight,
  });

  @override
  Offset getAnchorPoint({double? mapScale, double? abilitySize}) {
    return Offset(
      (abilitySize!) / 2,
      (height * mapScale!) / 2,
    );
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(abilitySize!, height * mapScale! / 2);
  }
}

class RotatableImageAbility extends Ability {
  final String imagePath;
  final double height;
  final double width;

  RotatableImageAbility({
    required this.imagePath,
    required this.height,
    required this.width,
  });

  @override
  Offset getAnchorPoint({double? mapScale, double? abilitySize}) {
    return Offset(width * mapScale! / 2, (height * mapScale / 2) + 30);
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(abilitySize != null, 'abilitySize must be provided');
    assert(mapScale != null, 'mapScale must be provided');
    return Offset(width * mapScale!, (height * mapScale / 2) + 30);
  }
}

class ResizableSquareAbility extends SquareAbility {
  final double minLength;
  final bool defaultToMaxLength;

  ResizableSquareAbility({
    required super.width,
    required super.height,
    required super.iconPath,
    required super.color,
    super.distanceBetweenAOE,
    super.isWall,
    super.hasTopborder,
    super.hasSideBorders,
    super.isTransparent,
    super.minHeight,
    required this.minLength,
    this.defaultToMaxLength = false,
  });

  double resolveLength(double rawLength) {
    if (rawLength <= 0) {
      return defaultToMaxLength ? height : minLength;
    }

    return rawLength.clamp(minLength, height);
  }

  Offset getLengthAnchor(double mapScale, double abilitySize) {
    return Offset(
      _squareRenderedWidth(
            isWall: isWall,
            width: width,
            mapScale: mapScale,
            abilitySize: abilitySize,
          ) /
          2,
      (height * mapScale) + 7.5,
    );
  }

  @override
  Offset getAnchorPoint({
    double? mapScale,
    double? abilitySize,
  }) {
    return Offset(
      _squareRenderedWidth(
            isWall: isWall,
            width: width,
            mapScale: mapScale!,
            abilitySize: abilitySize!,
          ) /
          2,
      _squareRenderedHeight(
        height: height,
        distanceBetweenAOE: distanceBetweenAOE,
        mapScale: mapScale,
      ),
    );
  }
}

class DeadlockBarrierMeshAbility extends Ability {
  DeadlockBarrierMeshAbility({
    required this.iconPath,
    required this.color,
  });

  final String iconPath;
  final Color color;

  static const double minArmLengthMeters =
      deadlockBarrierMeshMinArmLengthMeters;
  static const double maxArmLengthMeters =
      deadlockBarrierMeshMaxArmLengthMeters;
  static const List<double> defaultArmLengthsMeters =
      deadlockBarrierMeshDefaultArmLengthsMeters;

  static List<double> normalizeArmLengths(List<double>? armLengthsMeters) {
    return normalizeDeadlockBarrierMeshArmLengths(armLengthsMeters);
  }

  static List<double> reorderArmLengthsForSideSwitch(
      List<double> armLengthsMeters) {
    return reorderDeadlockBarrierMeshArmLengthsForSideSwitch(armLengthsMeters);
  }

  static double maxExtentVirtual({
    required double mapScale,
    required double abilitySize,
  }) {
    // Deadlock side-switch, anchor, and render bounds must all derive from the
    // same outer extent to avoid mirrored placement drift.
    return deadlockBarrierMeshMaxExtent(
      mapScale: mapScale,
      abilitySize: abilitySize,
    );
  }

  @override
  Offset getAnchorPoint({double? mapScale, double? abilitySize}) {
    assert(mapScale != null, 'mapScale must be provided');
    assert(abilitySize != null, 'abilitySize must be provided');
    final extent = maxExtentVirtual(
      mapScale: mapScale!,
      abilitySize: abilitySize!,
    );
    return Offset(extent / 2, extent / 2);
  }

  @override
  Offset getSize({double? mapScale, double? abilitySize}) {
    assert(mapScale != null, 'mapScale must be provided');
    assert(abilitySize != null, 'abilitySize must be provided');
    final extent = maxExtentVirtual(
      mapScale: mapScale!,
      abilitySize: abilitySize!,
    );
    return Offset(extent, extent);
  }
}
