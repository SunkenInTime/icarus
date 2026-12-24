import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/page_transition/navigation_geometry.dart';
import 'package:icarus/page_transition/navigation_geometry_map.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/view_cone/navigation_catalog.dart';
import 'package:icarus/view_cone/sightline_model_decode.dart';

final navigationGeometryBundleProvider =
    Provider<AssetBundle>((ref) => rootBundle);

final navigationGeometryProvider = FutureProvider.autoDispose
    .family<NavigationGeometryMap?, MapValue>((ref, map) async {
  final retain = ref.keepAlive();
  var loaded = false;
  var disposed = false;
  ref.onDispose(() => disposed = true);
  ref.listen(mapProvider.select((state) => state.currentMap),
      (before, current) {
    if (loaded && current != map) retain.close();
  });
  try {
    return await loadNavigationGeometry(map,
        bundle: ref.watch(navigationGeometryBundleProvider));
  } catch (error, stackTrace) {
    AppErrorReporter.reportError(
      'Could not load movement paths for ${map.name}.',
      error: error,
      stackTrace: stackTrace,
      source: 'navigationGeometryProvider.${map.name}',
      promptUser: !kIsWeb,
    );
    // Don't hold on to the failure, so the next page switch tries again.
    retain.close();
    rethrow;
  } finally {
    loaded = true;
    if (!disposed && ref.read(mapProvider).currentMap != map) retain.close();
  }
});

Future<NavigationGeometryMap> loadNavigationGeometry(MapValue map,
    {AssetBundle? bundle}) async {
  final entry = (await loadNavigationCatalog(bundle: bundle))[map]!;
  final data =
      await loadVerifiedNavigation(map, bundle: bundle, catalogEntry: entry);
  final source = (
    map: map,
    bytes: data,
    defenseOffset: entry.defenseOffsetCanvas,
  );
  return kIsWeb
      ? _buildNavigation(source, await decodeNavigationOffThread(data),
          NavigationGeometry.fromJsonYieldingToFrames)
      : compute(_decodeNavigation, source);
}

typedef _NavigationSource = ({
  MapValue map,
  Uint8List bytes,
  Offset defenseOffset,
});

Future<NavigationGeometryMap> _decodeNavigation(
        _NavigationSource source) async =>
    _buildNavigation(source, await decodeSightlineModel(source.bytes),
        NavigationGeometry.fromJson);

Future<NavigationGeometryMap> _buildNavigation(
    _NavigationSource source,
    Map<String, dynamic> decoded,
    FutureOr<NavigationGeometry> Function(Map<String, dynamic> data,
            {required Offset Function(Offset) projectUv})
        build) async {
  if (decoded['map'] != source.map.name) {
    throw const FormatException('Navigation geometry map mismatch.');
  }
  final eye = decoded['observerHeightCm'];
  final floor = decoded['defaultFloorElevationCm'];
  if (eye is! num ||
      !eye.isFinite ||
      eye <= 0 ||
      floor is! num ||
      !floor.isFinite) {
    throw const FormatException('Invalid navigation standing-height defaults.');
  }
  final geometry =
      await build(decoded, projectUv: (uv) => Maps.projectUv(source.map, uv));
  // Every map ships one ground chart; a reference beyond it is corrupt data.
  if (geometry.maximumGroundChartId > 0) {
    throw const FormatException(
        'Navigation refers to an unavailable ground chart.');
  }
  return NavigationGeometryMap(
    geometry: geometry,
    observerHeightCm: eye.toDouble(),
    defaultFloorElevationCm: floor.toDouble(),
    defenseOffsetCanvas: source.defenseOffset,
  );
}
