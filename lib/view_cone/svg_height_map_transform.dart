import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/map_artwork_registration.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';
import 'package:icarus/view_cone/vision_occluders.dart';

Path svgHeightRingsPath(List<List<Offset>> rings, {required bool evenOdd}) {
  final path = Path()
    ..fillType = evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
  for (final ring in rings) {
    if (ring.isNotEmpty) path.addPolygon(ring, true);
  }
  return path;
}

class SvgHeightMapTransform {
  SvgHeightMapTransform._(this.map)
      : viewBox = Maps.mapViewBox[map]!,
        defenseArtworkOffset = mapDefenseArtworkOffsetSvg[map]! {
    scale = math.min(mapWidth / viewBox.width, worldHeight / viewBox.height);
    offset = Offset(
      (worldWidth - viewBox.width * scale) / 2,
      (worldHeight - viewBox.height * scale) / 2,
    );
  }

  static const worldHeight = 1000.0;
  static const mapWidth = worldHeight * CoordinateSystem.defaultMapAspectRatio;
  static const worldWidth = worldHeight * 16 / 9;
  static final _transforms = <MapValue, SvgHeightMapTransform>{};

  factory SvgHeightMapTransform.forMap(MapValue map) =>
      _transforms.putIfAbsent(map, () => SvgHeightMapTransform._(map));

  final MapValue map;
  final Size viewBox;
  final Offset defenseArtworkOffset;
  late final double scale;
  late final Offset offset;

  Offset sourceFromSideWorld(Offset point, {required bool isAttack}) =>
      (point - offset) / scale +
      (isAttack ? Offset.zero : defenseArtworkOffset);

  Offset sideWorldFromSource(Offset point, {required bool isAttack}) =>
      offset +
      (point - (isAttack ? Offset.zero : defenseArtworkOffset)) * scale;

  Float64List sourceToScreen({required bool isAttack}) {
    final coordinates = CoordinateSystem.instance;
    final screenScale = coordinates.worldHeightToScreen(scale);
    final shift = coordinates.coordinateToScreen(
        sideWorldFromSource(Offset.zero, isAttack: isAttack));
    return Float64List(16)
      ..[0] = screenScale
      ..[5] = screenScale
      ..[10] = 1
      ..[12] = shift.dx
      ..[13] = shift.dy
      ..[15] = 1;
  }

  Path floorOnScreen(SvgHeightVisibility model, {required bool isAttack}) {
    final toScreen = sourceToScreen(isAttack: isAttack);
    final cached = _floors[model];
    if (cached != null &&
        cached.$1[0] == toScreen[0] &&
        cached.$1[12] == toScreen[12] &&
        cached.$1[13] == toScreen[13]) {
      return cached.$2;
    }
    Path? floor;
    for (final receiver in model.receivers) {
      final next = svgHeightRingsPath(receiver.rings, evenOdd: receiver.evenOdd);
      floor =
          floor == null ? next : Path.combine(PathOperation.union, floor, next);
    }
    final screen = (floor ?? Path()).transform(toScreen);
    _floors[model] = (toScreen, screen);
    return screen;
  }

  static final _floors = Expando<(Float64List, Path)>();
}

class SplitSvgMapTransform {
  const SplitSvgMapTransform._();

  static final _transform = SvgHeightMapTransform.forMap(MapValue.split);
  static Size get viewBox => _transform.viewBox;
  static double get worldHeight => SvgHeightMapTransform.worldHeight;
  static double get mapWidth => SvgHeightMapTransform.mapWidth;
  static double get worldWidth => SvgHeightMapTransform.worldWidth;
  static double get scale => _transform.scale;
  static Offset get offset => _transform.offset;

  static Offset sourceFromSideWorld(Offset point, {required bool isAttack}) =>
      _transform.sourceFromSideWorld(point, isAttack: isAttack);

  static Offset sideWorldFromSource(Offset point, {required bool isAttack}) =>
      _transform.sideWorldFromSource(point, isAttack: isAttack);
}

VisionOccluder occluderInSource(
  VisionOccluder canonical,
  SvgHeightMapTransform map, {
  required bool isAttack,
  Offset carriedBy = Offset.zero,
}) {
  Offset source(Offset point) => map.sourceFromSideWorld(
        CoordinateSystem.instance.positionForSide(
          canonicalPosition: point - carriedBy,
          reflectionOffset: Offset.zero,
          isAttack: isAttack,
        ),
        isAttack: isAttack,
      );
  return switch (canonical) {
    CircleOccluder() => canonical.map(source, 1 / map.scale),
    LineOccluder() => canonical.map(source),
  };
}
