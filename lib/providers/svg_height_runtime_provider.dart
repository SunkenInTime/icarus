import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/map_artwork_registration.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/services/app_assets.dart';
import 'package:icarus/view_cone/map_door_walls.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/view_cone/sha256_digest.dart';
import 'package:icarus/view_cone/svg_height_cone_cache.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';
import 'package:icarus/view_cone/vision_world_gzip.dart';

/// A map enters the SVG-height runtime only through this reviewed registration.
/// Keep both model sides paired with the exact artwork used to build them.
class SvgHeightMapRegistration {
  const SvgHeightMapRegistration({
    required this.map,
    required this.attackModelAsset,
    required this.defenseModelAsset,
    required this.attackArtworkAsset,
    required this.defenseArtworkAsset,
  });

  final MapValue map;
  final String attackModelAsset;
  final String defenseModelAsset;
  final String attackArtworkAsset;
  final String defenseArtworkAsset;

  String modelAsset(bool isAttack) =>
      isAttack ? attackModelAsset : defenseModelAsset;
  String artworkAsset(bool isAttack) =>
      isAttack ? attackArtworkAsset : defenseArtworkAsset;
  Size get viewBox => Maps.mapViewBox[map]!;
  Offset get defenseArtworkOffset => mapDefenseArtworkOffsetSvg[map]!;
}

const svgHeightMapRegistrations = <MapValue, SvgHeightMapRegistration>{
  MapValue.ascent: SvgHeightMapRegistration(
    map: MapValue.ascent,
    attackModelAsset: 'assets/maps/ascent_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/ascent_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/ascent_map.svg',
    defenseArtworkAsset: 'assets/maps/ascent_map_defense.svg',
  ),
  MapValue.breeze: SvgHeightMapRegistration(
    map: MapValue.breeze,
    attackModelAsset: 'assets/maps/breeze_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/breeze_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/breeze_map.svg',
    defenseArtworkAsset: 'assets/maps/breeze_map_defense.svg',
  ),
  MapValue.lotus: SvgHeightMapRegistration(
    map: MapValue.lotus,
    attackModelAsset: 'assets/maps/lotus_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/lotus_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/lotus_map.svg',
    defenseArtworkAsset: 'assets/maps/lotus_map_defense.svg',
  ),
  MapValue.icebox: SvgHeightMapRegistration(
    map: MapValue.icebox,
    attackModelAsset: 'assets/maps/icebox_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/icebox_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/icebox_map.svg',
    defenseArtworkAsset: 'assets/maps/icebox_map_defense.svg',
  ),
  MapValue.sunset: SvgHeightMapRegistration(
    map: MapValue.sunset,
    attackModelAsset: 'assets/maps/sunset_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/sunset_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/sunset_map.svg',
    defenseArtworkAsset: 'assets/maps/sunset_map_defense.svg',
  ),
  MapValue.split: SvgHeightMapRegistration(
    map: MapValue.split,
    attackModelAsset: 'assets/maps/split_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/split_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/split_map.svg',
    defenseArtworkAsset: 'assets/maps/split_map_defense.svg',
  ),
  MapValue.haven: SvgHeightMapRegistration(
    map: MapValue.haven,
    attackModelAsset: 'assets/maps/haven_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/haven_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/haven_map.svg',
    defenseArtworkAsset: 'assets/maps/haven_map_defense.svg',
  ),
  MapValue.fracture: SvgHeightMapRegistration(
    map: MapValue.fracture,
    attackModelAsset: 'assets/maps/fracture_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/fracture_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/fracture_map.svg',
    defenseArtworkAsset: 'assets/maps/fracture_map_defense.svg',
  ),
  MapValue.abyss: SvgHeightMapRegistration(
    map: MapValue.abyss,
    attackModelAsset: 'assets/maps/abyss_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/abyss_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/abyss_map.svg',
    defenseArtworkAsset: 'assets/maps/abyss_map_defense.svg',
  ),
  MapValue.pearl: SvgHeightMapRegistration(
    map: MapValue.pearl,
    attackModelAsset: 'assets/maps/pearl_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/pearl_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/pearl_map.svg',
    defenseArtworkAsset: 'assets/maps/pearl_map_defense.svg',
  ),
  MapValue.bind: SvgHeightMapRegistration(
    map: MapValue.bind,
    attackModelAsset: 'assets/maps/bind_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/bind_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/bind_map.svg',
    defenseArtworkAsset: 'assets/maps/bind_map_defense.svg',
  ),
  MapValue.corrode: SvgHeightMapRegistration(
    map: MapValue.corrode,
    attackModelAsset: 'assets/maps/corrode_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/corrode_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/corrode_map.svg',
    defenseArtworkAsset: 'assets/maps/corrode_map_defense.svg',
  ),
  MapValue.summit: SvgHeightMapRegistration(
    map: MapValue.summit,
    attackModelAsset: 'assets/maps/summit_svg_height_attack.json.gz',
    defenseModelAsset: 'assets/maps/summit_svg_height_defense.json.gz',
    attackArtworkAsset: 'assets/maps/summit_map.svg',
    defenseArtworkAsset: 'assets/maps/summit_map_defense.svg',
  ),
};

SvgHeightMapRegistration? svgHeightRegistrationFor(MapValue map) =>
    svgHeightMapRegistrations[map];

bool hasSvgHeightRuntime(MapValue map) =>
    svgHeightMapRegistrations.containsKey(map);

class SvgHeightRuntimeDependencies {
  const SvgHeightRuntimeDependencies();

  Future<Uint8List> loadModel(
          SvgHeightMapRegistration registration, bool isAttack) =>
      appAssets
          .load(registration.modelAsset(isAttack))
          .then((data) => Uint8List.sublistView(data));

  Future<List<int>> loadArtwork(
          SvgHeightMapRegistration registration, bool isAttack) =>
      appAssets.load(registration.artworkAsset(isAttack)).then((data) =>
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
}

final svgHeightRuntimeDependenciesProvider =
    Provider<SvgHeightRuntimeDependencies>(
        (ref) => const SvgHeightRuntimeDependencies());

typedef SvgHeightSideKey = ({MapValue map, bool isAttack});

bool _widgetNeedsViewCone(PlacedWidget widget) {
  if (widget is PlacedViewConeAgent) return true;
  if (widget is PlacedUtility && UtilityData.isViewCone(widget.type)) {
    return true;
  }
  if (widget is PlacedAbility &&
      widget.visualState.showVisionCone &&
      AbilityVisionConeSpec.forAbility(widget.data) != null) {
    return true;
  }
  return false;
}

bool _widgetNeedsFloor(PlacedWidget widget) =>
    widget is PlacedUtility && widget.isZone;

/// True when the active editor page (or a running page transition / active
/// tool) uses view cones, so the revealed-map cone layer should be active.
final pageNeedsViewConesProvider = Provider<bool>((ref) {
  if (ref.watch(
    interactionStateProvider.select((s) => s == InteractionState.visionCone),
  )) {
    return true;
  }
  if (ref.watch(
    agentProvider.select((agents) => agents.any((a) => a is PlacedViewConeAgent)),
  )) {
    return true;
  }
  if (ref.watch(
    utilityProvider
        .select((utilities) => utilities.any((u) => UtilityData.isViewCone(u.type))),
  )) {
    return true;
  }
  if (ref.watch(
    abilityProvider.select(
      (abilities) => abilities.any(
        (a) =>
            a.visualState.showVisionCone &&
            AbilityVisionConeSpec.forAbility(a.data) != null,
      ),
    ),
  )) {
    return true;
  }
  return ref.watch(
    transitionProvider.select(
      (t) => t.active && t.allWidgets.any(_widgetNeedsViewCone),
    ),
  );
});

/// True when the active editor page needs the map's SVG-height geometry
/// (either for view cones or to clip zone shapes to the painted floor).
/// Pages with neither skip downloading and parsing multi-MB sightline files.
final pageNeedsSightlinesProvider = Provider<bool>((ref) {
  if (ref.watch(pageNeedsViewConesProvider)) return true;
  if (ref.watch(
    interactionStateProvider.select((s) => s == InteractionState.customShapes),
  )) {
    return true;
  }
  if (ref.watch(
    utilityProvider.select((utilities) => utilities.any((u) => u.isZone)),
  )) {
    return true;
  }
  return ref.watch(
    transitionProvider.select(
      (t) => t.active && t.allWidgets.any(_widgetNeedsFloor),
    ),
  );
});

class _CachedSideEntry {
  _CachedSideEntry({required this.dependencies, required this.model});

  final SvgHeightRuntimeDependencies dependencies;
  final SvgHeightVisibility model;
}

class _SvgHeightSideLruCache {
  static const int _maxEntries = 2;

  final LinkedHashMap<SvgHeightSideKey, _CachedSideEntry> _entries =
      LinkedHashMap();

  SvgHeightVisibility? get(
    SvgHeightSideKey key,
    SvgHeightRuntimeDependencies dependencies,
  ) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    if (!identical(entry.dependencies, dependencies)) {
      entry.model.closeNativeAcceleration();
      return null;
    }
    _entries[key] = entry;
    return entry.model;
  }

  void put(
    SvgHeightSideKey key,
    SvgHeightRuntimeDependencies dependencies,
    SvgHeightVisibility model,
  ) {
    final previous = _entries.remove(key);
    if (previous != null && !identical(previous.model, model)) {
      previous.model.closeNativeAcceleration();
    }
    _entries[key] = _CachedSideEntry(dependencies: dependencies, model: model);
    while (_entries.length > _maxEntries) {
      final oldestKey = _entries.keys.first;
      final evicted = _entries.remove(oldestKey);
      evicted?.model.closeNativeAcceleration();
    }
  }

  void dispose() {
    for (final entry in _entries.values) {
      entry.model.closeNativeAcceleration();
    }
    _entries.clear();
  }
}

final _svgHeightSideCacheProvider = Provider<_SvgHeightSideLruCache>((ref) {
  final cache = _SvgHeightSideLruCache();
  ref.onDispose(cache.dispose);
  return cache;
});

Future<SvgHeightVisibility?> _loadAndPrepareSide({
  required SvgHeightMapRegistration registration,
  required bool isAttack,
  required SvgHeightRuntimeDependencies dependencies,
  required _SvgHeightSideLruCache cache,
  required bool Function() isDisposed,
}) async {
  final key = (map: registration.map, isAttack: isAttack);
  final cached = cache.get(key, dependencies);
  if (cached != null) return cached;

  final modelFuture = dependencies.loadModel(registration, isAttack);
  final artworkFuture = dependencies.loadArtwork(registration, isAttack);
  final modelBytes = await modelFuture;
  final artworkBytes = await artworkFuture;
  if (isDisposed()) return null;

  final side = await _loadSide(
    modelBytes,
    artworkBytes,
    registration: registration,
    expectedSide: isAttack ? 'attack' : 'defense',
  );
  if (isDisposed()) return null;

  if (!side.enableNativeAcceleration()) side.prepareDartQuery();
  cache.put(key, dependencies, side);
  return side;
}

/// Loads only the requested side (`attack` or `defense`) of a map's SVG-height
/// visibility model, halving download size and parse time compared to loading
/// both sides eagerly.
final svgHeightSideModelProvider = FutureProvider.autoDispose
    .family<SvgHeightVisibility?, SvgHeightSideKey>((ref, key) async {
  final registration = svgHeightRegistrationFor(key.map);
  if (registration == null) return null;
  var disposed = false;
  ref.onDispose(() => disposed = true);
  try {
    final dependencies = ref.watch(svgHeightRuntimeDependenciesProvider);
    final cache = ref.read(_svgHeightSideCacheProvider);
    return await _loadAndPrepareSide(
      registration: registration,
      isAttack: key.isAttack,
      dependencies: dependencies,
      cache: cache,
      isDisposed: () => disposed,
    );
  } catch (error, stack) {
    AppErrorReporter.reportError(
      'Could not load ${Maps.mapNames[key.map] ?? key.map.name} sightlines. View cones are hidden for this map.',
      error: error,
      stackTrace: stack,
      source: 'svgHeightSideModelProvider.${key.map.name}',
    );
    rethrow;
  }
});

/// Single-side runtime for web view cones so opening an Attack strategy only
/// downloads and prepares the Attack sightline model (halving download size
/// and main-thread decode/BVH work compared to loading both sides eagerly).
final svgHeightSideRuntimeProvider = FutureProvider.autoDispose
    .family<SvgHeightRuntime?, SvgHeightSideKey>((ref, key) async {
  final model = await ref.watch(svgHeightSideModelProvider(key).future);
  if (model == null) return null;
  final runtime = SplitSvgHeightRuntime.singleSide(
    key.map,
    model,
    isAttack: key.isAttack,
  );
  ref.onDispose(runtime.dispose);
  return runtime;
});

final svgHeightRuntimeProvider = FutureProvider.autoDispose
    .family<SvgHeightRuntime?, MapValue>((ref, map) async {
  final registration = svgHeightRegistrationFor(map);
  if (registration == null) return null;
  var disposed = false;
  SvgHeightRuntime? currentRuntime;
  ref.onDispose(() {
    disposed = true;
    currentRuntime?.dispose();
  });
  try {
    final dependencies = ref.watch(svgHeightRuntimeDependenciesProvider);
    final cache = ref.read(_svgHeightSideCacheProvider);
    final attackFuture = _loadAndPrepareSide(
      registration: registration,
      isAttack: true,
      dependencies: dependencies,
      cache: cache,
      isDisposed: () => disposed,
    );
    final defenseFuture = _loadAndPrepareSide(
      registration: registration,
      isAttack: false,
      dependencies: dependencies,
      cache: cache,
      isDisposed: () => disposed,
    );
    final attack = await attackFuture;
    final defense = await defenseFuture;
    // These can land long after the user left the map, offline. Don't decode
    // a map nobody is on.
    if (disposed || attack == null || defense == null) return null;
    final runtime = SplitSvgHeightRuntime.forMap(
      map,
      attack,
      defense,
      ownsModels: false,
    );
    currentRuntime = runtime;
    return runtime;
  } catch (error, stack) {
    AppErrorReporter.reportError(
      'Could not load ${Maps.mapNames[map] ?? map.name} sightlines. View cones are hidden for this map.',
      error: error,
      stackTrace: stack,
      source: 'svgHeightRuntimeProvider.${map.name}',
    );
    rethrow;
  }
});

Future<SvgHeightVisibility> _loadSide(Uint8List source, List<int> artworkBytes,
    {required SvgHeightMapRegistration registration,
    required String expectedSide}) async {
  final decoded = await compute(_decodeModel, source);
  final expectedMap = Maps.mapNames[registration.map]!;
  if (decoded['map'] != expectedMap || decoded['side'] != expectedSide) {
    throw FormatException(
        'Invalid $expectedMap $expectedSide sightline asset.');
  }
  if ((decoded['version'] != 2 && decoded['version'] != 3) ||
      decoded['coordinateSpace'] != 'svg' ||
      decoded['verticalSpace'] != 'meters-source-elevation') {
    throw FormatException(
        '$expectedMap $expectedSide sightline asset uses an unsupported schema.');
  }
  final ground = decoded['ground'];
  if (ground is! Map ||
      ground['vertices'] is! List ||
      (ground['vertices'] as List).isEmpty ||
      ground['triangles'] is! List ||
      (ground['triangles'] as List).isEmpty) {
    throw FormatException(
        '$expectedMap $expectedSide sightline asset has no source ground model.');
  }
  final supports = decoded['supports'];
  if (supports is! List ||
      supports.any((row) =>
          row is! Map ||
          row['label'] is! String ||
          row['floorElevationMeters'] is! num ||
          row['surfaceElevationMeters'] is! num)) {
    throw FormatException(
        '$expectedMap $expectedSide sightline supports lack explicit elevations.');
  }
  final viewBox = decoded['viewBox'];
  final registeredViewBox = registration.viewBox;
  if (viewBox is! List ||
      viewBox.length != 4 ||
      viewBox[0] != 0 ||
      viewBox[1] != 0 ||
      viewBox[2] != registeredViewBox.width ||
      viewBox[3] != registeredViewBox.height) {
    throw FormatException('Invalid $expectedMap $expectedSide SVG view box.');
  }
  final sourceSvg = decoded['sourceSvg'];
  final expectedHash = sourceSvg is Map ? sourceSvg['sha256'] : null;
  // The SVG is text, so a checkout may carry it with either line ending.
  // The recorded hash is of the LF form, which is what git stores.
  if (expectedHash is! String ||
      await _sha256(_withLineFeeds(artworkBytes)) !=
          expectedHash.toLowerCase()) {
    throw FormatException(
        '$expectedMap $expectedSide artwork does not match its sightline data.');
  }
  final model = SvgHeightVisibility.fromJson(
    decoded,
    doorWalls: mapDoorWalls(registration.map, isAttack: expectedSide == 'attack'),
  );
  if (model.receivers.isEmpty) {
    throw FormatException(
        '$expectedMap $expectedSide must contain a receiver footprint.');
  }
  return model;
}

Future<Map<String, dynamic>> _decodeModel(Uint8List source) async {
  final decoded = jsonDecode(utf8.decode(await inflateWorldGzip(source)));
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('SVG sightline asset must be an object.');
  }
  return decoded;
}

List<int> _withLineFeeds(List<int> bytes) => bytes.contains(13)
    ? [
        for (final b in bytes)
          if (b != 13) b
      ]
    : bytes;

Future<String> _sha256(List<int> bytes) => sha256Hex(bytes);

class SplitSvgHeightRuntime {
  SplitSvgHeightRuntime(SvgHeightVisibility attack, SvgHeightVisibility defense)
      : this.forMap(MapValue.split, attack, defense);

  SplitSvgHeightRuntime.forMap(
    this.map,
    this.attack,
    this.defense, {
    bool ownsModels = true,
  })  : _ownsModels = ownsModels,
        attackCache = SvgHeightConeCache(attack),
        defenseCache = SvgHeightConeCache(defense);

  /// Creates a runtime backed by a single loaded side (from the container LRU
  /// cache). Callers keyed by `(map, isAttack)` only read that side's model
  /// and cache.
  SplitSvgHeightRuntime.singleSide(
    this.map,
    SvgHeightVisibility side, {
    required bool isAttack,
  })  : _ownsModels = false,
        attack = side,
        defense = side,
        attackCache = SvgHeightConeCache(side),
        defenseCache = SvgHeightConeCache(side);

  final MapValue map;
  final SvgHeightVisibility attack, defense;
  final SvgHeightConeCache attackCache, defenseCache;
  final bool _ownsModels;

  SvgHeightVisibility model(bool isAttack) => isAttack ? attack : defense;
  SvgHeightConeCache cache(bool isAttack) =>
      isAttack ? attackCache : defenseCache;

  void dispose() {
    attackCache.clear();
    defenseCache.clear();
    if (_ownsModels) {
      attack.closeNativeAcceleration();
      defense.closeNativeAcceleration();
    }
  }
}

typedef SvgHeightRuntime = SplitSvgHeightRuntime;
