import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/navigation_geometry_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';

import 'library_rows/generated_strategies.dart';
import 'library_store/unit_harness.dart';
import 'navigation_geometry_provider_test.dart' show navigationFixture;
import 'opens_now_support.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

final class _HeldMesh extends CachingAssetBundle {
  final meshReads = <String>[];
  var held = Completer<void>();
  var failNextMeshRead = false;

  @override
  Future<ByteData> load(String key) async {
    final map = MapValue.values.firstWhere(
      (map) => key.endsWith('/${map.name}_navigation.json.gz'),
      orElse: () => MapValue.lotus,
    );
    final bytes = _meshOf(map);
    if (key.endsWith('/navigation_catalog.json')) {
      final hash = (await Sha256().hash(bytes))
          .bytes
          .map((value) => value.toRadixString(16).padLeft(2, '0'))
          .join();
      return ByteData.sublistView(Uint8List.fromList(utf8.encode(jsonEncode({
        'version': 1,
        'format': 'icarus-navigation-catalog-v1',
        'maps': {
          for (final each in MapValue.values)
            each.name: {
              'navigation': '${each.name}_navigation.json.gz',
              'navigationSha256': hash,
              'navigationBytes': bytes.length,
              'observerHeightCm': 175,
              'defaultFloorElevationCm': 300,
              'menuElevationsCm': [175, 475],
            }
        }
      }))));
    }
    meshReads.add(key);
    if (failNextMeshRead) {
      failNextMeshRead = false;
      throw StateError('Unable to load asset: "$key".');
    }
    await held.future;
    return ByteData.sublistView(bytes);
  }

  Uint8List _meshOf(MapValue map) {
    final data = navigationFixture()
      ..['map'] = map.name
      ..['observerHeightCm'] = 175
      ..['defaultFloorElevationCm'] = 300;
    return Uint8List.fromList(
        const GZipEncoder().encode(utf8.encode(jsonEncode(data))));
  }
}

void main() {
  late ProviderContainer container;
  final mesh = _HeldMesh();

  setUpAll(() {
    container = ProviderContainer(overrides: [
      authProvider.overrideWith(_SignedOut.new),
      navigationGeometryBundleProvider.overrideWithValue(mesh),
    ]);
    appProviderContainer = container;
  });

  StrategyData written({required int pages}) {
    final base = generatedStrategy(Optionals.unset);
    return base.copyWith(
      id: 'mesh',
      mapData: MapValue.lotus,
      pages: [
        for (var index = 0; index < pages; index++)
          generatedPage(
            id: 'mesh-p$index',
            sortIndex: index,
            optionals: Optionals.unset,
            isAttack: true,
          ).copyWith(agentData: [
            PlacedAgent(
              type: AgentType.jett,
              position: Offset(200.0 + 150 * index, 300),
              id: 'the-agent',
            ),
          ]),
      ],
    );
  }

  Future<void> open(WidgetTester tester, {required int pages}) async {
    mesh.meshReads.clear();
    mesh.held = Completer<void>();
    mesh.failNextMeshRead = false;
    await tester.runAsync(() async {
      await openUnitHive();
      final strategy = written(pages: pages);
      await Hive.box<StrategyData>(HiveBoxNames.strategiesBox)
          .put(strategy.id, strategy);
      expect(
        await container
            .read(strategyProvider.notifier)
            .loadFromHive(strategy.id),
        isTrue,
      );
    });
  }

  Future<void> firstFrame(WidgetTester tester) => tester.pumpWidget(
        UncontrolledProviderScope(
            container: container, child: const SizedBox()),
      );

  Future<void> close(WidgetTester tester) async {
    if (!mesh.held.isCompleted) mesh.held.complete();
    await tester.runAsync(() async {
      await container.read(strategyProvider.notifier).clearCurrentStrategy();
      await closeUnitHive();
    });
    container.invalidate(navigationGeometryProvider);
    await tester.pump();
  }

  Future<void> switchTo(WidgetTester tester, int page) async {
    await tester.runAsync(() => container
        .read(strategyPageSessionProvider.notifier)
        .setActivePageAnimated(
          'mesh-p$page',
          direction: PageTransitionDirection.forward,
        ));
  }

  PageTransitionPhase phase() => container.read(transitionProvider).phase;

  testWidgets(
      'a switch that moves an agent while the movement mesh is loading starts '
      'its transition on the first frame after the swap, the agent moving '
      'straight', (tester) async {
    await open(tester, pages: 3);
    await firstFrame(tester);

    await switchTo(tester, 1);
    await tester.pump();
    expect(phase(), PageTransitionPhase.animating);
    expect(
      container.read(transitionProvider).agentPaths['the-agent']?.points,
      hasLength(2),
    );
    await tester.pump(const Duration(seconds: 1));

    await switchTo(tester, 2);
    await tester.pump();
    expect(phase(), PageTransitionPhase.animating);
    await tester.pump(const Duration(seconds: 1));

    await close(tester);
  });

  testWidgets(
      'the movement mesh of a strategy of two or more pages is loaded after '
      'its first frame, once, however many switches happen while it loads',
      (tester) async {
    await open(tester, pages: 3);
    expect(mesh.meshReads, isEmpty);
    await firstFrame(tester);
    expect(mesh.meshReads, hasLength(1));

    for (final page in [1, 2, 0]) {
      await switchTo(tester, page);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(mesh.meshReads, hasLength(1));

    await close(tester);
  });

  testWidgets(
      'a movement mesh whose load fails is loaded again by the next switch, '
      'which still starts on the first frame; the switch after the load has '
      'the mesh, and the failure is reported once', (tester) async {
    final printed = <String>[];
    final printBefore = debugPrint;
    final echoBefore = AppErrorReporter.echoToConsole;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) printed.add(message);
    };
    AppErrorReporter.echoToConsole = true;
    try {
      await open(tester, pages: 3);
      mesh.failNextMeshRead = true;
      await firstFrame(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(mesh.meshReads, hasLength(1));
      expect(
        container.exists(navigationGeometryProvider(MapValue.lotus)),
        isFalse,
        reason: 'a failed load is let go of, so the next read loads again',
      );

      await switchTo(tester, 1);
      await tester.pump();
      expect(phase(), PageTransitionPhase.animating);
      expect(
        container.read(transitionProvider).agentPaths['the-agent']?.points,
        hasLength(2),
      );
      expect(mesh.meshReads, hasLength(2), reason: 'the switch loads it again');
      await tester.pump(const Duration(seconds: 1));

      mesh.held.complete();
      for (var tries = 0;
          tries < 100 &&
              !container
                  .read(navigationGeometryProvider(MapValue.lotus))
                  .hasValue;
          tries++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(
        container.read(navigationGeometryProvider(MapValue.lotus)).hasValue,
        isTrue,
      );

      await switchTo(tester, 2);
      await tester.pump();
      expect(phase(), PageTransitionPhase.animating);
      expect(mesh.meshReads, hasLength(2));
      expect(
        printed.where((line) => line.contains('Could not load movement paths')),
        hasLength(1),
      );
      await tester.pump(const Duration(seconds: 1));

      await close(tester);
    } finally {
      debugPrint = printBefore;
      AppErrorReporter.echoToConsole = echoBefore;
    }
  });

  testWidgets(
      'a strategy of one page loads no movement mesh until a second page is '
      'added', (tester) async {
    await open(tester, pages: 1);
    await firstFrame(tester);
    await tester.pump();
    expect(mesh.meshReads, isEmpty);

    await tester
        .runAsync(() => container.read(strategyProvider.notifier).addPage());
    await tester.pump();
    await tester.pump();
    expect(mesh.meshReads, hasLength(1));

    await close(tester);
  });
}
