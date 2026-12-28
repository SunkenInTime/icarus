import 'dart:math' as math;
import 'dart:ui';

import 'package:icarus/view_cone/svg_height_visibility.dart';

/// Room for a player between two floors. Closer than this, two surfaces are
/// one floor measured twice, or a step.
const stackedFloorMeters = 2.0;

extension StackedFloors on SvgHeightVisibility {
  /// Whether a player at [point] could be on one floor or on another above
  /// it, so the map alone can't say which one they look from.
  bool hasStackedFloors(Offset point) {
    final localWalls = walls.where((wall) => wall.contains(point)).toList();
    bool clearEye(double floor) => !localWalls
        .any((wall) => wall.blocks(floor + defaultCameraHeightMeters));
    final reference = ground?.heightAt(point);
    final onGround = reference != null && clearEye(reference);
    var lowest = onGround ? reference : double.infinity;
    var highest = onGround ? reference : double.negativeInfinity;
    for (final support in supportsAt(point)) {
      final height = support.surfaceElevationAt(point);
      if (height == null || !clearEye(height)) continue;
      // The same buried surfaces [automaticSupportAt] passes over.
      if (onGround &&
          height < reference - SvgHeightVisibility.buriedSupportMeters &&
          !meetsGround(support)) continue;
      lowest = math.min(lowest, height);
      highest = math.max(highest, height);
    }
    return highest - lowest >= stackedFloorMeters;
  }
}
