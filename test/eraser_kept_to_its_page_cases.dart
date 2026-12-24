import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/bounding_box.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/drawing_painter.dart';
import 'package:icarus/widgets/touch/canvas.dart';

class _OpenStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'strategy',
        strategyName: null,
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );

  @override
  void setUnsaved() {}
}

const _size = Size(800, 450);

void main() {
  late ProviderContainer container;

  void showPage(String id) {
    final world = CoordinateSystem.instance.screenToCoordinate;
    final session = container.read(strategyPageSessionProvider.notifier);
    session.setStateForTest(
      container.read(strategyPageSessionProvider).copyWith(activePageId: id),
    );
    container.read(drawingProvider.notifier).fromHive([
      for (final x in [200.0, 400.0, 600.0])
        Line(
          lineStart: world(Offset(x, 0)),
          lineEnd: world(Offset(x, 450)),
          boundingBox: BoundingBox(
            min: world(Offset(x, 0)),
            max: world(Offset(x, 450)),
          ),
          color: Colors.white,
          isDotted: false,
          hasArrow: false,
          id: '$id-$x',
        ),
    ]);
  }

  List<String> marks() =>
      [for (final mark in container.read(drawingProvider).elements) mark.id];

  final canvases = <String, (PointerDeviceKind, Widget)>{
    'the desktop': (
      PointerDeviceKind.mouse,
      InteractiveViewer(
        child: const InteractivePainter(
          mapScaleOverride: 1,
          isAttackOverride: true,
        ),
      ),
    ),
    'a phone': (
      PointerDeviceKind.touch,
      TouchCanvas(
        input: (
          tool: TouchTool.erase,
          sliding: false,
          placement: null,
          select: (_) {},
        ),
        viewport: _size,
        enabled: true,
        controller: TransformationController(),
        onViewChanged: () {},
        child: const SizedBox.expand(),
      ),
    ),
  };

  for (final (MapEntry(key: where, value: (kind, canvas)), moved) in [
    for (final canvas in canvases.entries)
      for (final moved in [true, false]) (canvas, moved),
  ]) {
    testWidgets(
        'on $where, an eraser held ${moved ? 'moving' : 'still'} while the '
        'page changes and changes back erases nothing until it is pressed '
        'again', (tester) async {
      tester.view
        ..physicalSize = _size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      CoordinateSystem(playAreaSize: _size);
      container = ProviderContainer(
        overrides: [strategyProvider.overrideWith(_OpenStrategy.new)],
      );
      addTearDown(container.dispose);
      container
          .read(interactionStateProvider.notifier)
          .update(InteractionState.erasing);
      showPage('one');
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: canvas),
      ));
      await tester.pump();

      final held = await tester.startGesture(const Offset(50, 200), kind: kind);
      await tester.pump();
      if (moved) {
        for (final x in [100.0, 150.0, 200.0, 250.0]) {
          await held.moveTo(Offset(x, 200));
          await tester.pump();
        }
      }
      showPage('two');
      await tester.pump();
      for (final x in [300.0, 400.0, 500.0]) {
        await held.moveTo(Offset(x, 200));
        await tester.pump();
      }
      expect(marks(), ['two-200.0', 'two-400.0', 'two-600.0']);
      showPage('one');
      await tester.pump();
      for (final x in [450.0, 400.0, 350.0]) {
        await held.moveTo(Offset(x, 200));
        await tester.pump();
      }
      await held.up();
      await tester.pump();
      expect(marks(), ['one-200.0', 'one-400.0', 'one-600.0']);

      final again =
          await tester.startGesture(const Offset(500, 200), kind: kind);
      for (final x in [550.0, 600.0, 650.0]) {
        await again.moveTo(Offset(x, 200));
        await tester.pump();
      }
      await again.up();
      await tester.pump();
      expect(marks(), ['one-200.0', 'one-400.0']);
    });
  }
}
