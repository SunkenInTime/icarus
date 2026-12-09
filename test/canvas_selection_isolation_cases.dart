import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/bounding_box.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_resize_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/canvas_coordinates.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/draggable_widgets/placed_widget_builder.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class _TestPrefs extends AppPreferencesNotifier {
  @override
  AppPreferences build() => AppPreferences(
        defaultThemeProfileIdForNewStrategies:
            MapThemeProfilesProvider.immutableDefaultProfileId,
        canvasSelectionHintSeen: true,
      );

  @override
  Future<void> setShowRegionNames(bool value) async {
    state = state.copyWith(showRegionNames: value);
  }

  @override
  Future<void> setShowSpawnBarrier(bool value) async {
    state = state.copyWith(showSpawnBarrier: value);
  }
}

class _CanvasSizedToWindow extends ConsumerStatefulWidget {
  const _CanvasSizedToWindow();

  @override
  ConsumerState<_CanvasSizedToWindow> createState() =>
      _CanvasSizedToWindowState();
}

class _CanvasSizedToWindowState extends ConsumerState<_CanvasSizedToWindow>
    with CanvasCoordinates {
  Size? _announced;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final playArea =
              Size(constraints.maxHeight * 16 / 9, constraints.maxHeight);
          layOutCoordinates(playArea);
          if (_announced != playArea) {
            _announced = playArea;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => ref.read(canvasResizeProvider.notifier).increment(),
            );
          }
          return Align(
            alignment: Alignment.topLeft,
            child: CanvasSelectionLayer(
              enabled: true,
              child: SizedBox.fromSize(size: playArea),
            ),
          );
        },
      );
}

void main() {
  testWidgets(
    'zoom, a box being drawn and map overlay toggles rebuild neither the '
    'selection layer nor the placed items',
    (tester) async {
      const size = Size(1280, 720);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      CoordinateSystem(playAreaSize: size);

      final container = ProviderContainer(overrides: [
        appPreferencesProvider.overrideWith(_TestPrefs.new),
      ]);
      addTearDown(container.dispose);

      container.read(agentProvider.notifier).fromHive([
        for (var i = 0; i < 6; i++)
          PlacedAgent(
            id: 'agent-$i',
            type: AgentType.values[i % AgentType.values.length],
            position: Offset(250.0 + i * 90, 300.0),
            isAlly: i < 3,
          ),
      ]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: ShadApp(
            themeMode: ThemeMode.dark,
            darkTheme: ShadThemeData(
              brightness: Brightness.dark,
              colorScheme: Settings.tacticalVioletTheme,
            ),
            home: const Scaffold(
              body: SizedBox.expand(
                child: CanvasSelectionLayer(
                  enabled: true,
                  child: PlacedWidgetBuilder(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var selectionLayerBuilds = 0;
      var placedBuilderBuilds = 0;
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is CanvasSelectionLayer) selectionLayerBuilds++;
        if (element.widget is PlacedWidgetBuilder) placedBuilderBuilds++;
        previousHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previousHook);

      for (var i = 0; i < 10; i++) {
        container.read(screenZoomProvider.notifier).updateZoom(1.0 + i * 0.1);
        await tester.pump();
      }
      expect(selectionLayerBuilds, 0);
      expect(placedBuilderBuilds, 0);

      await container.read(mapProvider.notifier).updateRegionNames(false);
      await tester.pump();
      await container.read(mapProvider.notifier).updateSpawnBarrier(false);
      await tester.pump();
      expect(placedBuilderBuilds, 0);

      final gesture = await tester.startGesture(
        const Offset(20, 20),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(const Offset(50, 50));
      await tester.pump();
      selectionLayerBuilds = 0;
      placedBuilderBuilds = 0;
      for (var i = 2; i <= 15; i++) {
        await gesture.moveTo(Offset(20.0 + i * 50, 20.0 + i * 35));
        await tester.pump();
      }
      expect(selectionLayerBuilds, 0);
      expect(placedBuilderBuilds, 0);

      await gesture.up();
      await tester.pump();
      expect(container.read(canvasSelectionProvider), isNotEmpty);
    },
  );

  testWidgets("a selected drawing's outline follows a window resize", (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(overrides: [
      appPreferencesProvider.overrideWith(_TestPrefs.new),
    ]);
    addTearDown(container.dispose);

    final bounds = BoundingBox(
      min: const Offset(200, 200),
      max: const Offset(500, 400),
    );
    final line = Line(
      lineStart: bounds.min,
      lineEnd: bounds.max,
      color: Colors.white,
      boundingBox: bounds,
      isDotted: false,
      hasArrow: false,
      id: 'line',
    );
    RRect outlineAtCurrentSize() {
      final coordinates = CoordinateSystem.instance;
      final drawn = Rect.fromPoints(
        coordinates.coordinateToScreen(bounds.min),
        coordinates.coordinateToScreen(bounds.max),
      ).inflate(coordinates.scale(line.thickness) / 2);
      return RRect.fromRectAndRadius(
        drawn.inflate(4),
        const Radius.circular(6),
      );
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: _CanvasSizedToWindow()),
      ),
    );
    container.read(drawingProvider.notifier).fromHive([line]);
    container
        .read(canvasSelectionProvider.notifier)
        .select([(kind: SelectableKind.drawing, id: 'line')]);
    await tester.pump();
    await tester.pump();
    final before = outlineAtCurrentSize();
    expect(find.byType(CanvasSelectionLayer), paints..rrect(rrect: before));

    await tester.binding.setSurfaceSize(const Size(960, 540));
    await tester.pump();
    await tester.pump();
    final after = outlineAtCurrentSize();
    expect(after, isNot(before));
    expect(find.byType(CanvasSelectionLayer), paints..rrect(rrect: after));
  });
}
