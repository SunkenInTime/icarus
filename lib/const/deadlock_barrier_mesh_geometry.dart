import 'dart:math' as math;
import 'dart:ui';

import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';

const double deadlockBarrierMeshMinArmLengthMeters = 1.0;
const double deadlockBarrierMeshMaxArmLengthMeters = 10.0;
const List<double> deadlockBarrierMeshDefaultArmLengthsMeters = <double>[
  10.0,
  10.0,
  10.0,
  10.0,
];
const double deadlockBarrierMeshArmThicknessVirtual = 4.0;
const double deadlockBarrierMeshHandleDiameterVirtual = 15.0;
const double deadlockBarrierMeshHandleVisualDiameterVirtual = 11.0;
const double deadlockBarrierMeshOverflowPaddingVirtual = 6.0;

enum DeadlockBarrierMeshArm {
  topRight,
  topLeft,
  bottomLeft,
  bottomRight,
}

extension DeadlockBarrierMeshArmGeometry on DeadlockBarrierMeshArm {
  double get angle {
    switch (this) {
      case DeadlockBarrierMeshArm.topRight:
        return -math.pi / 4;
      case DeadlockBarrierMeshArm.topLeft:
        return -3 * math.pi / 4;
      case DeadlockBarrierMeshArm.bottomLeft:
        return 3 * math.pi / 4;
      case DeadlockBarrierMeshArm.bottomRight:
        return math.pi / 4;
    }
  }

  Offset get unitVector {
    const diagonal = math.sqrt1_2;
    switch (this) {
      case DeadlockBarrierMeshArm.topRight:
        return const Offset(diagonal, -diagonal);
      case DeadlockBarrierMeshArm.topLeft:
        return const Offset(-diagonal, -diagonal);
      case DeadlockBarrierMeshArm.bottomLeft:
        return const Offset(-diagonal, diagonal);
      case DeadlockBarrierMeshArm.bottomRight:
        return const Offset(diagonal, diagonal);
    }
  }
}

List<double> normalizeDeadlockBarrierMeshArmLengths(List<double>? armLengths) {
  final normalized =
      List<double>.from(deadlockBarrierMeshDefaultArmLengthsMeters);
  if (armLengths == null) {
    return normalized;
  }

  final safeLength = math.min(armLengths.length, normalized.length);
  for (var i = 0; i < safeLength; i++) {
    normalized[i] = armLengths[i]
        .clamp(
          deadlockBarrierMeshMinArmLengthMeters,
          deadlockBarrierMeshMaxArmLengthMeters,
        )
        .toDouble();
  }
  return normalized;
}

List<double> reorderDeadlockBarrierMeshArmLengthsForSideSwitch(
  List<double> armLengths,
) {
  final normalized = normalizeDeadlockBarrierMeshArmLengths(armLengths);
  return <double>[
    normalized[2],
    normalized[3],
    normalized[0],
    normalized[1],
  ];
}

double deadlockBarrierMeshArmLengthVirtual(
  double armLengthMeters,
  double mapScale,
) {
  return armLengthMeters * AgentData.inGameMetersDiameter * mapScale;
}

double deadlockBarrierMeshMaxExtent({
  required double mapScale,
  required double abilitySize,
}) {
  final meterScale = AgentData.inGameMetersDiameter * mapScale;
  final maxArmLengthVirtual =
      deadlockBarrierMeshMaxArmLengthMeters * meterScale;
  final projectedReachVirtual = maxArmLengthVirtual * math.cos(math.pi / 4);
  final contentExtent = math.max(abilitySize, projectedReachVirtual * 2) +
      deadlockBarrierMeshHandleDiameterVirtual;
  return contentExtent;
}

Offset deadlockBarrierMeshHandleCenter({
  required DeadlockBarrierMeshArm arm,
  required double armLengthMeters,
  required double mapScale,
  required double abilitySize,
  required CoordinateSystem coordinateSystem,
}) {
  final maxExtent = coordinateSystem.scale(
    deadlockBarrierMeshMaxExtent(
      mapScale: mapScale,
      abilitySize: abilitySize,
    ),
  );
  final center = maxExtent / 2;
  final armLength = coordinateSystem.scale(
    deadlockBarrierMeshArmLengthVirtual(armLengthMeters, mapScale),
  );
  final vector = arm.unitVector;
  return Offset(
    center + (vector.dx * armLength),
    center + (vector.dy * armLength),
  );
}

Offset deadlockBarrierMeshRotationHandleCenter({
  required double mapScale,
  required double abilitySize,
  required CoordinateSystem coordinateSystem,
}) {
  final maxExtent = coordinateSystem.scale(
    deadlockBarrierMeshMaxExtent(
      mapScale: mapScale,
      abilitySize: abilitySize,
    ),
  );
  final abilitySizePx = coordinateSystem.scale(abilitySize);
  final iconInset = (maxExtent - abilitySizePx) / 2;
  return Offset(maxExtent / 2, iconInset / 2);
}
