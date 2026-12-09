import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/replay/replay_frame.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';
import 'package:icarus/view_cone/vision_occluders.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/svg_height_view_cone.dart';

/// Every view cone of a replay moment in one layer, drawn as the editor
/// draws placed cones (the same cut, opaque where each reaches, as the mask
/// a [RevealedFloor] shows the revealed map through; see
/// `lib/view_cone/cone_coverage.dart`), from cuts made off the UI thread. A
/// cut lagging its agent is carried along and turned with it. Smokes and
/// smoke walls are erased from each cone they hide part of.
///
/// Cones are not clipped to the painted floor here: the revealed map is,
/// once, with the map (see [RevealedFloor]). On Windows the engine can only
/// clip to a shape that complex with a mask drawn on the CPU, which with
/// cones moving every frame cost more than the cones themselves.
class ReplayConesPainter extends CustomPainter {
  ReplayConesPainter({
    required this.cones,
    required this.occluders,
    required this.model,
    required this.map,
    required this.isAttack,
    required this.apertureDegrees,
    this.repaintKey,
  });

  final Iterable<ReplayConeSource> cones;
  final List<VisionOccluder> occluders;

  /// The side's height model the cuts were made in.
  final SvgHeightVisibility model;
  final MapValue map;
  final bool isAttack;

  /// The cones' spread; cuts see all the way round.
  final double apertureDegrees;

  /// Optional frame identity; when two paints share the same key (e.g. a
  /// paused replay rebuilding for UI chrome), [shouldRepaint] skips work.
  final Object? repaintKey;

  static final _conePaths = Expando<Path>();

  /// Where a cone reaches, for [RevealedFloor] to show the revealed map.
  static final _reach = Paint()..color = const Color(0xFFFFFFFF);
  static final _layerPaint = Paint();
  static final _clearPaint = Paint()..blendMode = BlendMode.clear;

  @override
  void paint(Canvas canvas, Size size) {
    final coordinates = CoordinateSystem.instance;
    final transform = SvgHeightMapTransform.forMap(map);
    // Height-model space to the canvas: an even scale and an offset.
    final scale = coordinates.worldHeightToScreen(transform.scale);
    Offset toScreen(Offset source) => coordinates.coordinateToScreen(
        transform.sideWorldFromSource(source, isAttack: isAttack));
    final sourceToScreen = transform.sourceToScreen(isAttack: isAttack);
    // Transform occluders into height-model space once per frame instead of
    // repeating the map for every living agent's cone.
    final sourceOccluders = occluders.isEmpty
        ? const <VisionOccluder>[]
        : [
            for (final occluder in occluders)
              switch (occluder) {
                CircleOccluder() => occluder.map(
                    (p) => _source(p, transform),
                    1 / transform.scale,
                  ),
                LineOccluder() => occluder.map((p) => _source(p, transform)),
              },
          ];
    final maxReach = _range(transform);
    final spread = apertureDegrees * math.pi / 360;
    for (final (:aim, :cut, :sight) in cones) {
      final cone = cut?.cone;
      final origin = cut?.origin;
      if (cut == null || cone == null || origin == null) continue;
      if (cone.polygon.length < 3) continue;
      // A flashed player's cone reaches only as far as they can see.
      final reach = maxReach * sight;
      // Where the agent stands now, in height-model space. Smokes do not
      // move with a lagging cut, so they are judged from here.
      final standing = _source(aim.origin, transform);
      final facing =
          coordinates.rotationForSide(aim.rotation, isAttack: isAttack) -
              math.pi / 2;
      final shadows = sourceOccluders.isEmpty
          ? null
          : _shadows(
              standing,
              reach,
              sourceOccluders,
              (
                heading: facing,
                spread: spread,
              ),
            );
      if (shadows == _blind) continue;
      // The cut's origin lands on the agent, as the editor draws a cone,
      // whose apex is the agent even when its cut was made from a point
      // nudged out of wall ink. The cut sees all the way round; the wedge
      // the agent faces is cut from it here, so turning is never stale.
      final apex = toScreen(standing);
      final from = toScreen(origin);
      final wedge = _wedge(apex, facing, reach * scale);
      if (shadows != null) {
        canvas.saveLayer(wedge.getBounds().inflate(1), _layerPaint);
      }
      canvas.save();
      canvas.clipPath(wedge);
      canvas.translate(apex.dx - from.dx, apex.dy - from.dy);
      canvas.transform(sourceToScreen);
      // The wedge clip already stops the cut at reach.
      final reachRect = Rect.fromCircle(center: origin, radius: reach);
      paintSvgConeArea(
        canvas,
        cone,
        _conePaths[cone] ??= Path()..addPolygon(cone.polygon, true),
        _reach,
        reachRect,
      );
      canvas.restore();
      if (shadows != null) {
        canvas.save();
        canvas.transform(sourceToScreen);
        canvas.drawPath(shadows, _clearPaint);
        canvas.restore();
        canvas.restore();
      }
    }
  }

  /// The sector an agent at [apex] facing [facing] sees, out to [radius].
  Path _wedge(Offset apex, double facing, double radius) {
    final rect = Rect.fromCircle(center: apex, radius: radius);
    if (apertureDegrees >= 360) {
      return Path()..addOval(rect);
    }
    final aperture = apertureDegrees * math.pi / 180;
    return Path()
      ..moveTo(apex.dx, apex.dy)
      ..arcTo(rect, facing - aperture / 2, aperture, false)
      ..close();
  }

  /// A view cone's reach in height-model space.
  static double _range(SvgHeightMapTransform transform) =>
      CoordinateSystem.virtualLengthInWorld(ReplayFrameBuilder.coneLength) /
      transform.scale;

  Offset _source(Offset canonical, SvgHeightMapTransform transform) =>
      transform.sourceFromSideWorld(
        CoordinateSystem.instance.positionForSide(
          canonicalPosition: canonical,
          reflectionOffset: Offset.zero,
          isAttack: isAttack,
        ),
        isAttack: isAttack,
      );

  static final _blind = Path();

  /// What the occluders within reach hide from [origin], in height-model
  /// space, for a cone showing [view]; [_blind] when [origin] stands in a
  /// smoke. Height-model space and the screen differ by a scale and an
  /// offset, so a direction is the same in both.
  Path? _shadows(
    Offset origin,
    double reach,
    List<VisionOccluder> sourceOccluders,
    ConeView view,
  ) {
    final near = <VisionOccluder>[
      for (final occluder in sourceOccluders)
        if (occluder.reaches(origin, reach)) occluder,
    ];
    if (near.isEmpty) return null;
    if (standsInsideSmoke(origin, near)) return _blind;
    return occluderShadows(origin, reach, near, view: view);
  }

  @override
  bool shouldRepaint(ReplayConesPainter oldDelegate) {
    if (repaintKey != null &&
        identical(oldDelegate.repaintKey, repaintKey) &&
        oldDelegate.isAttack == isAttack &&
        oldDelegate.map == map &&
        oldDelegate.apertureDegrees == apertureDegrees &&
        identical(oldDelegate.model, model)) {
      return false;
    }
    return true;
  }
}
