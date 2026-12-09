import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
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

void main() {
  testWidgets(
    'zoom, marquee drag, and map overlay toggles do not rebuild CanvasSelectionLayer or placed agents',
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
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is CanvasSelectionLayer) selectionLayerBuilds++;
        if (element.widget is PlacedWidgetBuilder) placedBuilderBuilds++;
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // Zooming with no drawings selected must not rebuild CanvasSelectionLayer.
      for (var i = 0; i < 10; i++) {
        container.read(screenZoomProvider.notifier).updateZoom(1.0 + i * 0.1);
        await tester.pump();
      }
      expect(selectionLayerBuilds, 0);
      expect(placedBuilderBuilds, 0);

      // Toggling map overlays (callouts, spawn barrier) must not rebuild PlacedWidgetBuilder.
      await container.read(mapProvider.notifier).updateRegionNames(false);
      await tester.pump();
      await container.read(mapProvider.notifier).updateSpawnBarrier(false);
      await tester.pump();
      expect(placedBuilderBuilds, 0);

      // Marquee drag pointer updates after drag start must not rebuild
      // CanvasSelectionLayer or PlacedWidgetBuilder, and releasing the box
      // must select the covered agents.
      final gesture = await tester.startGesture(
        const Offset(20, 20),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      // First move crosses drag slop and triggers _onBoxStart once.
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
}
