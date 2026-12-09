import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/services/app_assets.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/widgets/dot_painter.dart';
import 'package:icarus/widgets/map_tile.dart';

/// Pre-fetches and decodes the web editor's small startup artwork so opening a
/// strategy draws every agent portrait, role icon, tool icon, and map tile on
/// its first painted frame instead of popping them in one by one.
class EditorAssetPreloader {
  EditorAssetPreloader._();

  static const List<String> _roleAndToolImages = [
    'assets/agents/controller.webp',
    'assets/agents/duelist.webp',
    'assets/agents/initiator.webp',
    'assets/agents/sentinel.webp',
    'assets/eye.webp',
  ];

  static bool _coreWarmed = false;
  static Future<void>? _coreWarmFuture;
  static final Set<AgentType> _warmedAbilities = <AgentType>{};

  /// True once all 30 agent portraits, role icons, `eye.webp`, `spike.svg`,
  /// and `dot_lattice.frag` have been warmed for this session.
  static bool get isCoreWarmed => !kIsWeb || _coreWarmed;

  /// Starts warming core editor icons in the background once the library is on
  /// screen. Safe to call multiple times; work runs once per session.
  static Future<void> prewarmCore(BuildContext context) {
    if (!kIsWeb || _coreWarmed) return Future<void>.value();
    return _coreWarmFuture ??= _runCoreWarm(context);
  }

  static Future<void> _runCoreWarm(BuildContext context) async {
    try {
      // Single HTTP request (~185 KB) unpacks all 30 agent portraits, 4 role
      // icons, eye.webp, and spike.svg into appAssets.
      await appAssets.warmWebIconPack();
      if (!context.mounted) return;

      final imagePaths = <String>[
        ..._roleAndToolImages,
        for (final agent in AgentData.agents.values) agent.iconPath,
      ];

      // Warm the lattice shader and spike SVG alongside decoding raster icons.
      final sideFutures = <Future<void>>[
        DotGrid.warmUp(),
        AssetSvg.precache(context, 'assets/spike.svg').catchError((_) {}),
      ];

      // Decode in small batches so idle warming never drops library frames.
      const batchSize = 6;
      for (var i = 0; i < imagePaths.length; i += batchSize) {
        if (!context.mounted) return;
        final end =
            (i + batchSize < imagePaths.length) ? i + batchSize : imagePaths.length;
        await Future.wait([
          for (var j = i; j < end; j++)
            precacheImage(
              AssetImage(imagePaths[j], bundle: appAssets),
              context,
            ).catchError((_) {}),
        ]);
        await Future<void>.delayed(Duration.zero);
      }

      await Future.wait(sideFutures);
      _coreWarmed = true;
    } catch (_) {
      // Any individual failure falls back to normal lazy widget loading.
    } finally {
      if (!_coreWarmed) {
        _coreWarmFuture = null;
      }
    }
  }

  /// Warms core editor icons plus the target map's SVG and top-left selector
  /// thumbnail while the strategy is opening. Bounded by [timeout] so offline
  /// or slow assets never hold the skeleton indefinitely.
  static Future<void> prewarmForStrategyOpen(
    BuildContext context, {
    MapValue? mapValue,
    required bool isAttack,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    if (!kIsWeb) return;

    final tasks = <Future<void>>[
      prewarmCore(context),
    ];

    if (mapValue != null) {
      final mapName = Maps.mapNames[mapValue];
      if (mapName != null) {
        final svgAsset =
            'assets/maps/${mapName}_map${isAttack ? "" : "_defense"}.svg';
        tasks.add(
          AssetSvg.precache(context, svgAsset).catchError((_) {}),
        );
        tasks.add(
          MapTile.precache(context, mapName).catchError((_) {}),
        );
      }
    }

    try {
      await Future.wait(tasks).timeout(timeout, onTimeout: () => const []);
    } catch (_) {
      // Never block opening a strategy on asset warmup errors.
    }
  }

  /// Pre-caches an agent's ability icons when the user hovers or selects that
  /// agent in the sidebar so the ability bar opens with icons ready.
  static void prewarmAgentAbilities(BuildContext context, AgentData agent) {
    if (!kIsWeb) return;
    if (!_warmedAbilities.add(agent.type)) return;
    for (final ability in agent.abilities) {
      unawaited(
        precacheImage(
          AssetImage(ability.iconPath, bundle: appAssets),
          context,
        ).catchError((_) {}),
      );
    }
  }
}
