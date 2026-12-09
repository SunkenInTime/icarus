import 'dart:ui' as ui;

import 'package:dash_painter/dash_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/drawing_painter.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class _FixedPreferences extends AppPreferencesNotifier {
  @override
  AppPreferences build() => AppPreferences(
        defaultThemeProfileIdForNewStrategies:
            MapThemeProfilesProvider.immutableDefaultProfileId,
      );
}

Future<List<int>> _renderRgba(
  Size size,
  void Function(Canvas canvas) paint,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return byteData!.buffer.asUint8List();
}

void main() {
  test('active stroke updates emit one notification without bumping committedCounter', () {
    final coord = CoordinateSystem(playAreaSize: const Size(1280, 720));
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(drawingProvider.notifier);
    final initialCommitted = container.read(drawingProvider).committedCounter;

    var notifications = 0;
    container.listen(drawingProvider, (_, __) => notifications++);

    notifier.startFreeDrawing(
      const Offset(200, 200),
      coord,
      Colors.white,
      5,
      true,
      false,
      false,
      TraversalSpeed.defaultProfile,
    );
    expect(notifications, 1);
    expect(container.read(drawingProvider).committedCounter, initialCommitted);

    for (var i = 1; i <= 5; i++) {
      notifier.updateFreeDrawing(Offset(200.0 + i * 20, 200.0 + i * 5), coord);
    }
    expect(notifications, 6);
    expect(container.read(drawingProvider).committedCounter, initialCommitted);

    notifier.finishFreeDrawing(null, coord);
    expect(notifications, 7);
    expect(
      container.read(drawingProvider).committedCounter,
      initialCommitted + 1,
    );
    expect(container.read(drawingProvider).currentElement, isNull);
    expect(container.read(drawingProvider).elements, hasLength(1));

    // Line, rectangle, and ellipse also keep committedCounter stable while active.
    final beforeShapes = container.read(drawingProvider).committedCounter;
    notifier.startLine(
      const Offset(100, 100),
      coord,
      Colors.amber,
      5,
      true,
      false,
      false,
      TraversalSpeed.defaultProfile,
    );
    notifier.updateCurrentLine(const Offset(240, 180), coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes);
    notifier.finishCurrentLine(null, coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes + 1);

    notifier.startRectangle(
      const Offset(100, 250),
      coord,
      Colors.cyan,
      5,
      true,
    );
    notifier.updateRectangle(const Offset(220, 350), coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes + 1);
    notifier.finishRectangle(null, coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes + 2);

    notifier.startEllipse(
      const Offset(300, 250),
      coord,
      Colors.green,
      5,
      true,
    );
    notifier.updateEllipse(const Offset(420, 360), coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes + 2);
    notifier.finishEllipse(null, coord);
    expect(container.read(drawingProvider).committedCounter, beforeShapes + 3);
  });

  testWidgets('InteractivePainter keeps committed CustomPaint stable while drawing',
      (tester) async {
    const size = Size(1280, 720);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final coord = CoordinateSystem(playAreaSize: size);

    final container = ProviderContainer(overrides: [
      appPreferencesProvider.overrideWith(_FixedPreferences.new),
    ]);
    addTearDown(container.dispose);

    final existing = Line(
      id: 'existing-line',
      lineStart: const Offset(100, 100),
      lineEnd: const Offset(400, 300),
      colorValue: Colors.white.toARGB32(),
      thickness: 5,
      isDotted: true,
      hasArrow: false,
    );
    container.read(drawingProvider.notifier).fromHive([existing]);
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.drawing);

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
              child: InteractivePainter(
                mapScaleOverride: 1.0,
                isAttackOverride: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    DrawingPainter committedPainter() {
      final painters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<DrawingPainter>()
          .where((p) => p.currentLine == null)
          .toList();
      expect(painters, hasLength(1));
      return painters.single;
    }

    final initialPainter = committedPainter();
    final notifier = container.read(drawingProvider.notifier);

    notifier.startFreeDrawing(
      const Offset(250, 250),
      coord,
      Colors.red,
      5,
      false,
      false,
      false,
      TraversalSpeed.defaultProfile,
    );
    await tester.pump();
    for (var i = 1; i <= 5; i++) {
      notifier.updateFreeDrawing(Offset(250.0 + i * 25, 250.0 + i * 10), coord);
      await tester.pump();
      expect(identical(committedPainter(), initialPainter), isTrue);
    }

    // Active stroke paints in its own CustomPaint while active.
    final activePainters = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<DrawingPainter>()
        .where((p) => p.currentLine != null)
        .toList();
    expect(activePainters, hasLength(1));

    // Finishing the stroke updates the committed layer and unmounts the active one.
    notifier.finishFreeDrawing(null, coord);
    await tester.pump();
    final finishedPainter = committedPainter();
    expect(finishedPainter.updateCounter, initialPainter.updateCounter + 1);
    expect(finishedPainter.elements, hasLength(2));
  });

  test('cached single-path dashed strokes match DashPainter pixel output', () async {
    const size = Size(400, 300);
    final coord = CoordinateSystem(playAreaSize: size);
    final space = coord.scale(10);

    final free = FreeDrawing(
      id: 'free-dotted',
      colorValue: Colors.white.toARGB32(),
      thickness: 5,
      isDotted: true,
      hasArrow: false,
    );
    for (var i = 0; i < 12; i++) {
      free.appendPoint(Offset(100.0 + i * 45, 180.0 + (i.isEven ? -35 : 35)));
    }
    free.rebuildPath(coord);

    final line = Line(
      id: 'line-dotted',
      lineStart: const Offset(80, 90),
      lineEnd: const Offset(620, 240),
      colorValue: Colors.amber.toARGB32(),
      thickness: 5,
      isDotted: true,
      hasArrow: false,
    );
    final rect = RectangleDrawing(
      id: 'rect-dotted',
      start: const Offset(120, 360),
      end: const Offset(480, 560),
      colorValue: Colors.cyan.toARGB32(),
      thickness: 5,
      isDotted: true,
      hasArrow: false,
    );
    final ellipse = EllipseDrawing(
      id: 'ellipse-dotted',
      start: const Offset(520, 360),
      end: const Offset(820, 580),
      colorValue: Colors.green.toARGB32(),
      thickness: 5,
      isDotted: true,
      hasArrow: false,
    );
    for (final entry in <(String, DrawingElement, void Function(Canvas, Paint))>[
      (
        'free',
        free,
        (c, p) => DashPainter(span: space, step: space).paint(c, free.path, p),
      ),
      (
        'line',
        line,
        (c, p) {
          final s = coord.coordinateToScreen(line.lineStart);
          final e = coord.coordinateToScreen(line.lineEnd);
          DashPainter(span: space, step: space).paint(
            c,
            Path()
              ..moveTo(s.dx, s.dy)
              ..lineTo(e.dx, e.dy),
            p,
          );
        },
      ),
      (
        'rect',
        rect,
        (c, p) => DashPainter(span: space, step: space).paint(
              c,
              Path()
                ..addRect(Rect.fromPoints(
                  coord.coordinateToScreen(rect.start),
                  coord.coordinateToScreen(rect.end),
                )),
              p,
            ),
      ),
      (
        'ellipse',
        ellipse,
        (c, p) => DashPainter(span: space, step: space).paint(
              c,
              Path()
                ..addOval(Rect.fromPoints(
                  coord.coordinateToScreen(ellipse.start),
                  coord.coordinateToScreen(ellipse.end),
                )),
              p,
            ),
      ),
    ]) {
      final (label, el, drawExpected) = entry;
      final actual = await _renderRgba(size, (canvas) {
        DrawingPainter(
          updateCounter: 1,
          currentLine: null,
          coordinateSystem: coord,
          elements: [el],
        ).paint(canvas, size);
      });
      final expected = await _renderRgba(size, (canvas) {
        final paint = Paint()
          ..color = el.color
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true
          ..strokeCap = StrokeCap.round
          ..strokeWidth = coord.scale(5);
        drawExpected(canvas, paint);
      });
      var binaryMismatch = 0;
      var misplacedPixels = 0;
      var actualOpaque = 0;
      for (var i = 0; i < actual.length; i += 4) {
        final aAlpha = actual[i + 3];
        final eAlpha = expected[i + 3];
        final aOn = aAlpha > 128;
        final eOn = eAlpha > 128;
        if (aOn) actualOpaque++;
        if (aOn != eOn) {
          binaryMismatch++;
          if (aAlpha == 0 || eAlpha == 0) misplacedPixels++;
        }
      }
      expect(
        misplacedPixels,
        0,
        reason: '$label had misplacedPixels=$misplacedPixels',
      );
      expect(
        binaryMismatch,
        lessThanOrEqualTo(4),
        reason: '$label had binaryMismatch=$binaryMismatch',
      );
      expect(
        actualOpaque,
        greaterThan(20),
        reason: '$label rendered too few pixels',
      );
    }
  });
}
