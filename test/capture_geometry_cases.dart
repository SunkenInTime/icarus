import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/svg_height_runtime_provider.dart';
import 'package:icarus/screenshot/capture_geometry.dart';
import 'package:icarus/screenshot/capture_images.dart';
import 'package:icarus/screenshot/offscreen_capture.dart';
import 'package:icarus/services/app_assets.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';

StrategyPage _page(
        {List<PlacedAgentNode> agents = const [],
        List<PlacedAbility> abilities = const [],
        List<PlacedUtility> utilities = const []}) =>
    StrategyPage(
      id: 'page',
      name: 'Page',
      sortIndex: 0,
      isAttack: true,
      agentData: agents,
      abilityData: abilities,
      utilityData: utilities,
      drawingData: const [],
      textData: const [],
      imageData: const [],
      settings: StrategySettings(),
    );

StrategyPage _conePage() => _page(utilities: [
      PlacedUtility(
        id: 'cone',
        type: UtilityType.viewCone90,
        position: Offset.zero,
      )
    ]);

SvgHeightRuntime _runtime(MapValue map) {
  final model = SvgHeightVisibility.fromJson({
    'version': 1,
    'coordinateSpace': 'svg',
    'verticalSpace': 'meters-above-local-floor',
    'walls': [],
    'supports': [],
    'receiver': [
      {
        'rings': [
          [-100, -100, 600, -100, 600, 600, -100, 600]
        ],
        'fillRule': 'evenodd',
      }
    ],
  });
  return SplitSvgHeightRuntime.forMap(map, model, model);
}

class _EditorRuntime extends SplitSvgHeightRuntime {
  _EditorRuntime(SvgHeightRuntime runtime)
      : super.forMap(runtime.map, runtime.attack, runtime.defense);

  var disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a capture paints with the editor\'s sightlines and leaves them loaded',
      () async {
    final editor = _EditorRuntime(_runtime(MapValue.ascent));
    final container = createCaptureContainer(sightlines: editor);

    final lease =
        await prepareCaptureGeometry(container, MapValue.ascent, [_conePage()]);
    expect(
      await container.read(svgHeightRuntimeProvider(MapValue.ascent).future),
      same(editor),
    );
    lease!.close();
    container.dispose();

    expect(editor.disposed, isFalse);
  });

  for (final video in [false, true]) {
    test(
        '${video ? 'Video with a cone on a later page' : 'PNG'} waits for a cold SVG runtime and retains it',
        () async {
      CoordinateSystem(playAreaSize: const Size(1600, 900));
      final completion = Completer<SvgHeightRuntime?>();
      var disposed = false;
      final container = ProviderContainer(overrides: [
        svgHeightRuntimeProvider.overrideWith((ref, map) {
          ref.onDispose(() => disposed = true);
          return completion.future;
        }),
      ]);
      addTearDown(container.dispose);
      var ready = false;
      final preparation = prepareCaptureGeometry(
              container, MapValue.ascent, [if (video) _page(), _conePage()])
          .then((lease) {
        ready = true;
        return lease;
      });
      await Future<void>.delayed(Duration.zero);
      expect(ready, isFalse);
      expect(CoordinateSystem.instance.effectiveSize, const Size(1600, 900));
      expect(
          CoordinateSystem.instance.screenToCoordinate(const Offset(800, 450)),
          Offset(CoordinateSystem.instance.worldNormalizedWidth / 2, 500),
          reason:
              'A live drag keeps its canvas coordinates during cold loading.');
      completion.complete(_runtime(MapValue.ascent));
      final lease = await preparation;
      expect(ready, isTrue);
      await container.pump();
      expect(disposed, isFalse,
          reason: 'No mounted cone exists between video pages.');
      expect(
          container
              .read(svgHeightRuntimeProvider(MapValue.ascent))
              .requireValue,
          isNotNull);
      lease!.close();
      await container.pump();
      expect(disposed, isTrue);
    });
  }

  for (final fails in [false, true]) {
    test(
        'a capture draws in its own coordinates and never in the editor\'s'
        '${fails ? ', even when it fails' : ''}', () async {
      CoordinateSystem(playAreaSize: const Size(1600, 900));
      final editorMidway = Completer<void>();
      final capture = CoordinateSystem.runInCapture(() async {
        expect(CoordinateSystem.instance.effectiveSize,
            CoordinateSystem.screenShotSize);
        // Across the capture's own awaits too.
        await editorMidway.future;
        expect(CoordinateSystem.instance.effectiveSize,
            CoordinateSystem.screenShotSize);
        if (fails) throw StateError('capture failed');
        return 'pixels';
      });

      // Meanwhile the editor is untouched, and re-laying itself out (as a
      // side switch does) replaces its coordinates without reaching the
      // capture's.
      expect(CoordinateSystem.instance.isScreenshot, isFalse);
      CoordinateSystem(playAreaSize: const Size(1200, 800));
      editorMidway.complete();

      if (fails) {
        await expectLater(capture, throwsStateError);
      } else {
        expect(await capture, 'pixels');
      }
      expect(CoordinateSystem.instance.isScreenshot, isFalse);
      expect(CoordinateSystem.instance.effectiveSize, const Size(1200, 800));
      expect(
          CoordinateSystem.instance.screenToCoordinate(const Offset(600, 400)),
          Offset(CoordinateSystem.instance.worldNormalizedWidth / 2, 500));
    });
  }

  for (final missing in [false, true]) {
    test(
        'capture aborts for a ${missing ? 'missing' : 'failed'} SVG runtime and releases the provider',
        () async {
      var disposed = false;
      final container = ProviderContainer(overrides: [
        svgHeightRuntimeProvider.overrideWith((ref, map) async {
          ref.onDispose(() => disposed = true);
          if (missing) return null;
          throw const FormatException('bad asset');
        }),
      ]);
      addTearDown(container.dispose);
      await expectLater(
          prepareCaptureGeometry(container, MapValue.ascent, [_conePage()]),
          throwsA(missing ? isA<StateError>() : isA<FormatException>()));
      await container.pump();
      expect(disposed, isTrue);
    });
  }

  group('while sightlines are on their way', () {
    final file = svgHeightRegistrationFor(MapValue.ascent)!.attackModelAsset;
    ProviderContainer loadingForever() {
      final container = ProviderContainer(overrides: [
        svgHeightRuntimeProvider.overrideWith(
          (ref, map) => Completer<SvgHeightRuntime?>().future,
        ),
      ]);
      addTearDown(container.dispose);
      addTearDown(() => appAssets.missing.value = const {});
      return container;
    }

    test('a capture stops as soon as one of their files is missing', () async {
      final container = loadingForever();
      final capture =
          prepareCaptureGeometry(container, MapValue.ascent, [_conePage()]);
      appAssets.missing.value = {file};

      await expectLater(capture, throwsA(isA<CaptureImagesUnavailable>()));
    });

    test('an unrelated missing picture does not stop it', () async {
      final container = loadingForever();
      var stopped = false;
      unawaited(
        prepareCaptureGeometry(container, MapValue.ascent, [_conePage()])
            .then<void>((_) {}, onError: (Object _) => stopped = true),
      );
      appAssets.missing.value = {'assets/agents/Neon/1.webp'};
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(stopped, isFalse);
    });
  });

  test('pages without sightlines do not request geometry', () async {
    var svgRequested = false;
    final container = ProviderContainer(overrides: [
      svgHeightRuntimeProvider.overrideWith((ref, map) async {
        svgRequested = true;
        throw StateError('must not load');
      }),
    ]);
    addTearDown(container.dispose);
    expect(await prepareCaptureGeometry(container, MapValue.ascent, [_page()]),
        isNull);
    expect(svgRequested, isFalse);
  });

  test('all cone owners are detected, while a hidden ability cone is ignored',
      () {
    final turret = PlacedAbility(
        id: 'turret',
        position: Offset.zero,
        data: AgentData.agents[AgentType.killjoy]!.abilities[2]);
    expect(pageNeedsCaptureGeometry(_page(abilities: [turret])), isTrue);
    expect(
        pageNeedsCaptureGeometry(_page(abilities: [
          turret.copyWith(
              visualState: const AbilityVisualState(showVisionCone: false))
        ])),
        isFalse);
    expect(
        pageNeedsCaptureGeometry(_page(agents: [
          PlacedViewConeAgent(
            id: 'agent',
            type: AgentType.sova,
            position: Offset.zero,
            presetType: UtilityType.viewCone90,
          )
        ])),
        isTrue);
    expect(pageNeedsCaptureGeometry(_conePage()), isTrue);
  });
}
