import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/pen_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/drawing_painter.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const _recordedSquiggleThatCrossesItself =
    '120,319 134,300 146,277 156,258 163,229 167,200 170,182 170,168 '
    '170,156 170,150 165,162 162,170 156,200 155,222 155,239 155,261 '
    '156,278 159,292 162,302 165,311 167,322 169,332 172,339 172,345 '
    '167,350 156,352 150,352 145,352 139,346 139,333 139,320 142,307 '
    '152,287 164,263 177,247 186,239 193,236 200,238 204,245 207,257 '
    '208,267 209,274 209,279 209,285 209,294 207,307 205,314 212,301 '
    '220,292 224,287 232,280 237,278 244,280 249,287 251,297 252,303 '
    '258,303 263,300 268,296 276,292 281,291 281,296 281,302 285,309 '
    '290,312 301,291 314,265 320,250 323,239 324,228 325,221 325,216 '
    '325,222 325,231 325,246 325,266 325,282 325,300 324,313 324,320 '
    '329,324 337,324 344,317 351,310 357,302 364,295 367,290 372,284 '
    '378,283 383,284 389,284 396,285 402,285 407,286 412,287 413,287';

const _recordedFastCircle =
    '580,228 585,210 593,199 605,187 620,176 663,161 686,155 709,151 '
    '730,150 754,150 780,153 803,162 825,171 846,183 866,198 883,217 '
    '896,240 906,265 911,290 912,313 912,342 904,369 893,394 878,416 '
    '859,435 839,451 817,460 793,468 768,474 743,476 718,476 693,476 '
    '670,470 650,462 630,450 613,435 597,419 584,402 574,383 566,363 '
    '562,344 560,321 560,298 562,271 571,245 585,219 585,219';

List<Offset> _screenPoints(String recorded, {Offset by = Offset.zero}) => [
      for (final point in recorded.split(' '))
        Offset(
              double.parse(point.split(',').first),
              double.parse(point.split(',').last),
            ) +
            by,
    ];

class _OpenLocalStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'drawing-layers',
        strategyName: null,
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );

  @override
  void setUnsaved() {}
}

class _FixedPreferences extends AppPreferencesNotifier {
  @override
  AppPreferences build() => AppPreferences(
        defaultThemeProfileIdForNewStrategies:
            MapThemeProfilesProvider.immutableDefaultProfileId,
      );
}

ProviderContainer _container() {
  final container = ProviderContainer(overrides: [
    strategyProvider.overrideWith(_OpenLocalStrategy.new),
    appPreferencesProvider.overrideWith(_FixedPreferences.new),
  ]);
  addTearDown(container.dispose);
  return container;
}

FreeDrawing _penStroke(
  List<Offset> screen,
  CoordinateSystem coordinates, {
  required Color color,
  required bool isDotted,
}) {
  final stroke = FreeDrawing(
    id: 'stroke-${color.toARGB32()}-$isDotted',
    color: color,
    thickness: Settings.defaultStrokeThickness,
    isDotted: isDotted,
    hasArrow: true,
  );
  for (final point in screen) {
    stroke.appendPoint(coordinates.screenToCoordinate(point));
  }
  return stroke;
}

List<DrawingElement> _pageOfStrokes(CoordinateSystem coordinates) {
  Offset world(double x, double y) =>
      coordinates.screenToCoordinate(Offset(x, y));
  return [
    _penStroke(
      _screenPoints(_recordedFastCircle),
      coordinates,
      color: Colors.red,
      isDotted: false,
    ),
    _penStroke(
      _screenPoints(_recordedSquiggleThatCrossesItself),
      coordinates,
      color: Colors.yellow,
      isDotted: true,
    ),
    Line(
      id: 'dotted-line',
      lineStart: world(100, 600),
      lineEnd: world(1150, 420),
      colorValue: Colors.green.toARGB32(),
      thickness: Settings.defaultStrokeThickness,
      isDotted: true,
      hasArrow: true,
    ),
    RectangleDrawing(
      id: 'dotted-rectangle',
      start: world(960, 80),
      end: world(1220, 300),
      colorValue: Colors.blue.toARGB32(),
      thickness: Settings.defaultStrokeThickness,
      isDotted: true,
      hasArrow: false,
    ),
    EllipseDrawing(
      id: 'dotted-ellipse',
      start: world(420, 470),
      end: world(820, 700),
      colorValue: Colors.white.toARGB32(),
      thickness: Settings.defaultStrokeThickness,
      isDotted: true,
      hasArrow: false,
    ),
  ];
}

void main() {
  test('each pointer move of every tool tells the canvas once', () {
    final coordinates = CoordinateSystem(playAreaSize: const Size(1280, 720));
    final container = _container();
    final drawing = container.read(drawingProvider.notifier);
    var notifications = 0;
    container.listen(drawingProvider, (_, __) => notifications++);
    final points = _screenPoints(_recordedSquiggleThatCrossesItself);

    void expectOneEach(String tool, void Function(Offset) move) {
      for (final point in points.skip(1)) {
        notifications = 0;
        move(point);
        expect(notifications, 1, reason: '$tool at $point');
      }
    }

    drawing.startFreeDrawing(points.first, coordinates, Colors.white, 5, true,
        false, false, TraversalSpeed.defaultProfile);
    expectOneEach(
        'freehand', (point) => drawing.updateFreeDrawing(point, coordinates));
    drawing.finishFreeDrawing(null, coordinates);

    drawing.startLine(points.first, coordinates, Colors.white, 5, true, false,
        false, TraversalSpeed.defaultProfile);
    expectOneEach(
        'line', (point) => drawing.updateCurrentLine(point, coordinates));
    drawing.finishCurrentLine(null, coordinates);

    drawing.startRectangle(points.first, coordinates, Colors.white, 5, true);
    expectOneEach(
        'rectangle', (point) => drawing.updateRectangle(point, coordinates));
    drawing.finishRectangle(null, coordinates);

    drawing.startEllipse(points.first, coordinates, Colors.white, 5, true);
    expectOneEach(
        'ellipse', (point) => drawing.updateEllipse(point, coordinates));
    drawing.finishEllipse(null, coordinates);

    expect(container.read(drawingProvider).elements, hasLength(4));
  });

  testWidgets(
      'the page\'s strokes are painted once while a stroke is drawn, and the '
      'canvas shows what one painter of every stroke would', (tester) async {
    const surface = Size(1280, 720);
    await tester.binding.setSurfaceSize(surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final coordinates = CoordinateSystem(playAreaSize: surface);
    final container = _container();
    container.read(drawingProvider.notifier).fromHive(
          _pageOfStrokes(coordinates),
        );
    container
        .read(interactionStateProvider.notifier)
        .update(InteractionState.drawing);
    container
        .read(penProvider.notifier)
        .updateValue(color: Colors.cyan, isDotted: true, hasArrow: true);

    final canvasKey = GlobalKey();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ShadApp(
          themeMode: ThemeMode.dark,
          darkTheme: ShadThemeData(
            brightness: Brightness.dark,
            colorScheme: Settings.tacticalVioletTheme,
          ),
          home: LayoutBuilder(
            builder: (context, constraints) {
              CoordinateSystem(playAreaSize: constraints.biggest);
              return RepaintBoundary(
                key: canvasKey,
                child: InteractivePainter(
                  mapScaleOverride: 1,
                  isAttackOverride: true,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    RenderRepaintBoundary committedLayer() {
      final boundaries = tester
          .renderObjectList<RenderRepaintBoundary>(find.descendant(
            of: find.byType(InteractivePainter),
            matching: find.byType(RepaintBoundary),
          ))
          .toList();
      expect(boundaries, hasLength(2));
      return boundaries.last;
    }

    Layer? committedPicture() => committedLayer().debugLayer!.firstChild;

    Future<Uint8List> pixels(
        void Function(Canvas canvas, Size size) paint, Size size) async {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder), size);
      final image = await recorder
          .endRecording()
          .toImage(size.width.toInt(), size.height.toInt());
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }

    Future<void> expectCanvasMatchesOnePainter(String moment) async {
      final state = container.read(drawingProvider);
      final size = tester.getSize(find.byKey(canvasKey));
      await tester.runAsync(() async {
        final boundary = canvasKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final shown = await boundary.toImage();
        final shownBytes =
            await shown.toByteData(format: ui.ImageByteFormat.rawRgba);
        shown.dispose();
        final expected = await pixels(
          (canvas, size) => DrawingPainter(
            revision: 0,
            coordinateSystem: CoordinateSystem.instance,
            elements: state.elements,
            currentLine: state.currentElement,
          ).paint(canvas, size),
          size,
        );
        final shownPixels = shownBytes!.buffer.asUint8List();
        expect(shownPixels.length, expected.length, reason: moment);
        var differing = 0;
        var inked = 0;
        for (var i = 0; i < expected.length; i++) {
          if (shownPixels[i] != expected[i]) differing++;
          if (i % 4 == 3 && expected[i] != 0) inked++;
        }
        expect(differing, 0, reason: '$moment: RGBA bytes that differ');
        expect(inked, greaterThan(20000), reason: '$moment: inked pixels');
      });
    }

    final pictureBefore = committedPicture();
    final stroke = _screenPoints(
      _recordedSquiggleThatCrossesItself,
      by: const Offset(600, 150),
    );
    final gesture = await tester.startGesture(stroke.first);
    for (final point in stroke.skip(1)) {
      await gesture.moveTo(point);
      await tester.pump();
    }
    expect(container.read(drawingProvider).currentElement, isA<FreeDrawing>());
    expect(committedPicture(), same(pictureBefore),
        reason: 'the page\'s strokes repainted during the stroke');
    await expectCanvasMatchesOnePainter('mid-stroke');

    await gesture.up();
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(6));
    expect(committedPicture(), isNot(same(pictureBefore)));
    await expectCanvasMatchesOnePainter('after the stroke is put down');

    container.read(actionProvider.notifier).undoAction();
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(5));
    await expectCanvasMatchesOnePainter('after undo');

    container.read(actionProvider.notifier).redoAction();
    await tester.pump();
    expect(container.read(drawingProvider).elements, hasLength(6));
    await expectCanvasMatchesOnePainter('after redo');

    const resized = Size(1600, 900);
    await tester.binding.setSurfaceSize(resized);
    await tester.pump();
    await tester.pump();
    expect(container.read(drawingProvider).pathsRebuilds, greaterThan(1));
    await expectCanvasMatchesOnePainter('after the window grows');
  });
}
