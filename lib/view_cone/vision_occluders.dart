import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Something that blocks sight for a moment, on top of the map's walls: a
/// smoke, or a wall of smoke or fire. Positions are canonical world units,
/// as placed widgets store them. It blocks at every eye height.
sealed class VisionOccluder {
  const VisionOccluder();

  bool reaches(Offset origin, double reach);
}

/// The directions a cone shows: within [spread] radians of [heading].
typedef ConeView = ({double heading, double spread});

/// A smoke: a sphere seen from above.
@immutable
class CircleOccluder extends VisionOccluder {
  const CircleOccluder(this.centre, this.radius);

  final Offset centre;
  final double radius;

  CircleOccluder map(Offset Function(Offset) point, double scale) =>
      CircleOccluder(point(centre), radius * scale);

  @override
  bool reaches(Offset origin, double reach) {
    final dx = centre.dx - origin.dx;
    final dy = centre.dy - origin.dy;
    final limit = reach + radius;
    return dx * dx + dy * dy < limit * limit;
  }

  /// Whether [origin] stands inside (or on the rim of) this smoke.
  bool contains(Offset origin) {
    final dx = centre.dx - origin.dx;
    final dy = centre.dy - origin.dy;
    final limit = radius * 1.001;
    return dx * dx + dy * dy <= limit * limit;
  }

  /// What this smoke hides from [origin], within [reach] of it: the smoke
  /// and the shadow behind it, in the space [origin] is in. Null when
  /// [origin] is inside it (which hides everything) or when [view] cannot
  /// see any part of the smoke.
  List<Offset>? shadow(Offset origin, double reach, {ConeView? view}) {
    final dx = centre.dx - origin.dx;
    final dy = centre.dy - origin.dy;
    final distSq = dx * dx + dy * dy;
    final limit = radius * 1.001;
    // On its rim counts as inside: the shadow would be a half-plane.
    if (distSq <= limit * limit) return null;
    final distance = math.sqrt(distSq);
    final heading = math.atan2(dy, dx);
    final spread = math.asin(radius / distance);
    if (view != null && !LineOccluder._inView(view, heading - spread, spread * 2)) {
      return null;
    }
    final tangent = math.sqrt(distSq - radius * radius);
    // Far enough that the shadow's far edge lies beyond the cone's reach,
    // and no farther: path operations fail on runaway coordinates.
    final far = math.min(
        (reach + distance) * distance / tangent * 1.5, (reach + distance) * 50);
    Offset along(double angle, double length) =>
        origin + Offset(math.cos(angle), math.sin(angle)) * length;
    // The near side of the circle, tangent to tangent, then out along the
    // tangents. The far side of the circle lies inside the shadow.
    final points = <Offset>[];
    const steps = 16;
    final start = heading + spread + math.pi / 2;
    final sweep = math.pi - 2 * spread;
    for (var i = 0; i <= steps; i++) {
      final angle = start + sweep * i / steps;
      points.add(centre + Offset(math.cos(angle), math.sin(angle)) * radius);
    }
    points
      ..add(along(heading - spread, far))
      ..add(along(heading + spread, far));
    return points;
  }

  @override
  bool operator ==(Object other) =>
      other is CircleOccluder &&
      other.centre == centre &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(centre, radius);
}

/// A wall of smoke or fire, as a line through [points].
@immutable
class LineOccluder extends VisionOccluder {
  const LineOccluder(this.points);

  final List<Offset> points;

  LineOccluder map(Offset Function(Offset) point) =>
      LineOccluder([for (final p in points) point(p)]);

  @override
  bool reaches(Offset origin, double reach) {
    final reachSq = reach * reach;
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i], b = points[i + 1];
      final edx = b.dx - a.dx, edy = b.dy - a.dy;
      final lengthSq = edx * edx + edy * edy;
      final t = lengthSq == 0
          ? 0.0
          : (((origin.dx - a.dx) * edx + (origin.dy - a.dy) * edy) / lengthSq)
              .clamp(0.0, 1.0);
      final dx = a.dx + edx * t - origin.dx;
      final dy = a.dy + edy * t - origin.dy;
      if (dx * dx + dy * dy < reachSq) return true;
    }
    return false;
  }

  /// What each segment hides from [origin], within [reach] of it. With
  /// [view], only the segments it can see: a long wall has many, and each
  /// costs raster time for every cone near it.
  List<List<Offset>> shadows(Offset origin, double reach, {ConeView? view}) {
    final out = <List<Offset>>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i], b = points[i + 1];
      final toA = a - origin, toB = b - origin;
      // Seen edge on, a segment hides nothing.
      if ((toA.dx * toB.dy - toA.dy * toB.dx).abs() < 1e-9) continue;
      // Out along both ends, then round between them at a radius past
      // the cone's reach: a straight far edge between the two ends cuts
      // back inside the reach when the wall is close.
      final far = (reach + math.max(toA.distance, toB.distance)) * 2;
      final fromAngle = math.atan2(toA.dy, toA.dx);
      var sweep = math.atan2(toB.dy, toB.dx) - fromAngle;
      if (sweep > math.pi) sweep -= 2 * math.pi;
      if (sweep < -math.pi) sweep += 2 * math.pi;
      if (view != null && !_inView(view, fromAngle, sweep)) continue;
      final steps = math.max(1, (sweep.abs() / (math.pi / 36)).ceil());
      out.add([
        a,
        b,
        for (var step = steps; step >= 0; step--)
          origin +
              Offset(math.cos(fromAngle + sweep * step / steps),
                      math.sin(fromAngle + sweep * step / steps)) *
                  far,
      ]);
    }
    return out;
  }

  /// Whether the directions from [angle] through [sweep] meet [view].
  static bool _inView(ConeView view, double angle, double sweep) {
    final from = angle - view.heading;
    final low = math.min(from, from + sweep);
    final high = math.max(from, from + sweep);
    // Angles repeat: try the arc a turn either way as well.
    final turns = ((view.spread - low) / (2 * math.pi)).floor();
    return high + turns * 2 * math.pi >= -view.spread;
  }

  @override
  bool operator ==(Object other) =>
      other is LineOccluder && listEquals(other.points, points);

  @override
  int get hashCode => Object.hashAll(points);
}

/// Whether [origin] stands inside a smoke, where nothing beyond it shows.
bool standsInsideSmoke(Offset origin, List<VisionOccluder> occluders) {
  for (final occluder in occluders) {
    if (occluder is CircleOccluder && occluder.contains(origin)) return true;
  }
  return false;
}

/// What [occluders] hide from [origin], within [reach] of it: one path, in
/// the space [origin] is in, for the cone painter to erase. Null when they
/// hide nothing. Erasing at paint time keeps path operations, which cost a
/// millisecond or more against a cone's wall cut, off the UI thread. With
/// [view], smokes and walls leave out what the cone can't see of them.
Path? occluderShadows(
  Offset origin,
  double reach,
  List<VisionOccluder> occluders, {
  ConeView? view,
}) {
  final shadows = Path()..fillType = PathFillType.nonZero;
  var any = false;
  for (final occluder in occluders) {
    final polygons = switch (occluder) {
      CircleOccluder() => [occluder.shadow(origin, reach, view: view)],
      LineOccluder() => occluder.shadows(origin, reach, view: view),
    };
    for (final polygon in polygons) {
      if (polygon == null) continue;
      // One winding for all, so overlapping shadows add up rather than
      // cancel under the non-zero rule.
      shadows.addPolygon(
          _signedArea(polygon) < 0 ? polygon.reversed.toList() : polygon, true);
      any = true;
    }
  }
  return any ? shadows : null;
}

double _signedArea(List<Offset> polygon) {
  var area = 0.0;
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i], b = polygon[(i + 1) % polygon.length];
    area += a.dx * b.dy - b.dx * a.dy;
  }
  return area / 2;
}

@immutable
class SightBlock {
  const SightBlock({required this.name, required this.shape});

  final String name;
  final VisionOccluder shape;

  @override
  bool operator ==(Object other) =>
      other is SightBlock && other.name == name && other.shape == shape;

  @override
  int get hashCode => Object.hash(name, shape);
}

class SightBlockers extends ChangeNotifier {
  final _byOwner = <Object, SightBlock>{};
  var _disposed = false;
  var _version = 0;

  Iterable<SightBlock> get all => _byOwner.values;

  int get version => _version;

  void declare(Object owner, SightBlock? block) {
    if (_disposed || _byOwner[owner] == block) return;
    if (block == null) {
      _byOwner.remove(owner);
    } else {
      _byOwner[owner] = block;
    }
    _version++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
