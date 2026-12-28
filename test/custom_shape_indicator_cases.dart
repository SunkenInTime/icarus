import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/app_cursors.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/color_library_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screenshot_provider.dart';
import 'package:icarus/providers/svg_height_runtime_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/draggable_widgets/placed_widget_builder.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_circle_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/custom_rectangle_utility_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/placed_custom_circle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/placed_custom_rectangle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/shape_indicator_fade.dart';
import 'package:icarus/widgets/map_floor_clip.dart';
import 'package:icarus/widgets/mouse_watch.dart';

class _FixedMapProvider extends MapProvider {
  @override
  MapState build() => MapState(currentMap: MapValue.ascent, isAttack: true);

  @override
  void fromHive(MapValue map, bool isAttack) {}
}

class _DefenseMapProvider extends MapProvider {
  @override
  MapState build() => MapState(currentMap: MapValue.ascent, isAttack: false);

  @override
  void fromHive(MapValue map, bool isAttack) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    CoordinateSystem(playAreaSize: const Size(800, 600));
    CoordinateSystem.instance.setIsScreenshot(false);
  });

  testWidgets('circle hover reveals indicators without blocking drag',
      (tester) async {
    var dragEnded = false;
    final utility = _circle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomCircleWidget(
          utility: utility,
          id: utility.id,
          onDragEnd: (_) => dragEnded = true,
        ),
      ),
    );

    expect(
      tester
          .widget<ShapeIndicatorFade>(find.byType(ShapeIndicatorFade))
          .visible,
      isFalse,
    );

    final circleCenter =
        tester.getCenter(find.byType(CustomCircleUtilityWidget).first);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: circleCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      tester
          .widget<ShapeIndicatorFade>(find.byType(ShapeIndicatorFade))
          .visible,
      isTrue,
    );

    await mouse.down(circleCenter);
    await mouse.moveBy(const Offset(40, 0));
    await tester.pump();
    await mouse.up();
    await tester.pump();

    expect(dragEnded, isTrue);
  });

  for (final diameterMeters in [1.0, 2.0]) {
    testWidgets('a $diameterMeters m circle moves when grabbed at its center',
        (tester) async {
      var dragEnded = false;
      final utility = _circle()..customDiameter = diameterMeters;
      final container = _containerWith(utility);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _harness(
          container: container,
          child: PlacedCustomCircleWidget(
            utility: utility,
            id: utility.id,
            onDragEnd: (_) => dragEnded = true,
          ),
        ),
      );

      await _hoverThenDrag(
        tester,
        tester.getCenter(find.byType(CustomCircleUtilityWidget).first),
      );

      expect(dragEnded, isTrue);
      expect(container.read(utilityProvider).single.customDiameter,
          diameterMeters);
    });
  }

  for (final sideMeters in [1.0, 2.0]) {
    testWidgets('a $sideMeters m square moves when grabbed at its center',
        (tester) async {
      var dragEnded = false;
      final utility = _rectangle()
        ..customWidth = sideMeters
        ..customLength = sideMeters;
      final container = _containerWith(utility);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _harness(
          container: container,
          child: PlacedCustomRectangleWidget(
            utility: utility,
            id: utility.id,
            isAttack: true,
            onDragEnd: (_) => dragEnded = true,
          ),
        ),
      );

      await _hoverThenDrag(
        tester,
        tester.getCenter(find.byType(CustomRectangleUtilityWidget)),
      );

      expect(dragEnded, isTrue);
      final stored = container.read(utilityProvider).single;
      expect(stored.customWidth, sideMeters);
      expect(stored.customLength, sideMeters);
    });
  }

  testWidgets('a 1 m square still resizes from its edge handle',
      (tester) async {
    final utility = _rectangle()
      ..customWidth = 1
      ..customLength = 1;
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(CustomRectangleUtilityWidget)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final handle = tester.getCenter(
      find.byKey(const ValueKey('custom-rectangle-resize-right')),
    );
    await mouse.moveTo(handle);
    await mouse.down(handle);
    await mouse.moveBy(const Offset(40, 0));
    await tester.pump();
    await mouse.up();
    await tester.pump();

    expect(container.read(utilityProvider).single.customLength, greaterThan(1));
  });

  testWidgets('a 1 m circle still resizes from its arc handle', (tester) async {
    final utility = _circle()..customDiameter = 1;
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomCircleWidget(
          utility: utility,
          id: utility.id,
          onDragEnd: (_) {},
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(CustomCircleUtilityWidget).first),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final arc = tester.getCenter(find.byWidgetPredicate((widget) =>
        widget is MouseRegion &&
        widget.cursor == SystemMouseCursors.resizeUpLeftDownRight));
    await mouse.moveTo(arc);
    await mouse.down(arc);
    await mouse.moveBy(const Offset(30, 30));
    await tester.pump();
    await mouse.up();
    await tester.pump();

    expect(
        container.read(utilityProvider).single.customDiameter, greaterThan(1));
  });

  testWidgets('circle screenshot removes center marker immediately',
      (tester) async {
    final utility = _circle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomCircleWidget(
          utility: utility,
          id: utility.id,
          onDragEnd: (_) {},
        ),
      ),
    );
    expect(
      tester
          .widget<CustomCircleUtilityWidget>(
            find.byType(CustomCircleUtilityWidget).first,
          )
          .showCenterMarker,
      isTrue,
    );

    container.read(screenshotProvider.notifier).setIsScreenShot(true);
    await tester.pump();

    expect(
      tester
          .widget<CustomCircleUtilityWidget>(
            find.byType(CustomCircleUtilityWidget).first,
          )
          .showCenterMarker,
      isFalse,
    );
  });

  testWidgets('rectangle screenshot removes center marker immediately',
      (tester) async {
    final utility = _rectangle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );
    expect(
      tester
          .widget<CustomRectangleUtilityWidget>(
            find.byType(CustomRectangleUtilityWidget).first,
          )
          .showCenterMarker,
      isTrue,
    );

    container.read(screenshotProvider.notifier).setIsScreenShot(true);
    await tester.pump();

    expect(
      tester
          .widget<CustomRectangleUtilityWidget>(
            find.byType(CustomRectangleUtilityWidget).first,
          )
          .showCenterMarker,
      isFalse,
    );
  });

  testWidgets(
      'a zone shows only its center marker until the pointer reaches it',
      (tester) async {
    final utility = _rectangle(isZone: true);
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );
    bool handlesShow() => tester
        .widgetList<ShapeIndicatorFade>(find.byType(ShapeIndicatorFade))
        .every((indicator) => indicator.visible);
    CustomRectangleUtilityWidget shape() =>
        tester.widget<CustomRectangleUtilityWidget>(
          find.byType(CustomRectangleUtilityWidget),
        );
    final box = tester.getRect(find.byType(CustomRectangleUtilityWidget));
    final offMarker = box.center + Offset(box.width / 2 - 2, 0);

    // Passing over the shape: the marker, and nothing else.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: offMarker);
    await tester.pump();
    expect(shape().centerMarkerVisible, isTrue);
    expect(shape().outlineVisible, isFalse);
    expect(handlesShow(), isFalse);

    // Going for the marker brings the edge and the handles.
    await mouse.moveTo(box.center);
    await tester.pump();
    expect(shape().outlineVisible, isTrue);
    expect(handlesShow(), isTrue);

    // They stay while the pointer is on the shape, and through a slip past
    // its edge.
    await mouse.moveTo(offMarker);
    await tester.pump();
    expect(handlesShow(), isTrue);
    await mouse.moveTo(box.center + const Offset(0, 4000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(handlesShow(), isTrue);
    expect(shape().outlineVisible, isTrue);
    await mouse.moveTo(offMarker);
    await tester.pump();
    expect(handlesShow(), isTrue);

    // Gone for good, the shape goes back to rest, and coming back over it
    // shows the marker alone again.
    await mouse.moveTo(box.center + const Offset(0, 4000));
    await tester.pump(const Duration(seconds: 1));
    expect(handlesShow(), isFalse);
    expect(shape().outlineVisible, isFalse);
    await mouse.moveTo(offMarker);
    await tester.pump();
    expect(shape().centerMarkerVisible, isTrue);
    expect(handlesShow(), isFalse);
  });

  testWidgets(
      'a rectangle is drawn whole with its edge, and hover brings its handles',
      (tester) async {
    final utility = _rectangle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );
    bool handlesShow() => tester
        .widgetList<ShapeIndicatorFade>(find.byType(ShapeIndicatorFade))
        .every((indicator) => indicator.visible);
    final shape = find.byType(CustomRectangleUtilityWidget);

    // Not cut to the map's floor, and its edge shows at rest.
    expect(
      find.descendant(of: shape, matching: find.byType(MapFloorClip)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: shape,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).shape ==
                  BoxShape.rectangle &&
              (widget.decoration as BoxDecoration).border != null &&
              (widget.decoration as BoxDecoration).color != null,
        ),
      ),
      findsOneWidget,
    );
    expect(handlesShow(), isFalse);

    // Anywhere over it brings the handles, without going for the marker.
    final box = tester.getRect(shape);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: box.center + Offset(box.width / 2 - 2, 0));
    await tester.pump();
    expect(handlesShow(), isTrue);
  });

  testWidgets('a zone is cut to the map floor', (tester) async {
    final utility = _rectangle(isZone: true);
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(CustomRectangleUtilityWidget),
        matching: find.byType(MapFloorClip),
      ),
      findsOneWidget,
    );
  });

  testWidgets('crossing zones show only the top one where they overlap',
      (tester) async {
    const red = Color(0xFFFF0000);
    const blue = Color(0x800000FF);
    const captureKey = ValueKey('crossing-zones');
    Widget zone(Color color, int order) => MapFloorClip(
          order: order,
          child: ColoredBox(color: color),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          svgHeightRuntimeProvider.overrideWith((ref, map) async => null),
        ],
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: captureKey,
              child: SizedBox(
                width: 300,
                height: 200,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 200,
                    height: 200,
                    child: MapFloor(
                      map: MapValue.ascent,
                      isAttack: true,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 20,
                            top: 20,
                            width: 260,
                            height: 100,
                            child: zone(red, 0),
                          ),
                          Positioned(
                            left: 60,
                            top: 60,
                            width: 80,
                            height: 80,
                            child: Transform.rotate(
                              angle: math.pi / 4,
                              child: zone(blue, 1),
                            ),
                          ),
                          Positioned(
                            left: 170,
                            top: 40,
                            width: 100,
                            height: 40,
                            child: zone(blue, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final pixels = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      final image = await boundary.toImage();
      try {
        return (await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba))!;
      } finally {
        image.dispose();
      }
    });
    Color at(int x, int y) {
      final i = (y * 300 + x) * 4;
      return Color.fromARGB(pixels!.getUint8(i + 3), pixels.getUint8(i),
          pixels.getUint8(i + 1), pixels.getUint8(i + 2));
    }

    expect(at(30, 30), red);
    expect(at(100, 100), const Color(0x800000FF));
    expect(at(100, 60), const Color(0x800000FF));
    expect(at(180, 60), const Color(0x800000FF));
    expect(at(250, 60), const Color(0x800000FF));
    expect(at(250, 100), const Color(0x00000000));
  });

  testWidgets('rectangle rotation handle communicates hover and active states',
      (tester) async {
    final utility = _rectangle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: true,
          onDragEnd: (_) {},
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(CustomRectangleUtilityWidget)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      tester
          .widgetList<ShapeIndicatorFade>(find.byType(ShapeIndicatorFade))
          .every((indicator) => indicator.visible),
      isTrue,
    );
    expect(find.byIcon(LucideIcons.rotateCw), findsOneWidget);

    final handle = find.byKey(
      const ValueKey('custom-rectangle-rotate-top-center'),
    );
    final handleMouseRegion =
        find.ancestor(of: handle, matching: find.byType(MouseRegion)).first;
    expect(
      tester.widget<MouseRegion>(handleMouseRegion).cursor,
      shapeRotationMouseCursor(active: false),
    );

    final handleCenter = tester.getCenter(handle);
    await mouse.moveTo(handleCenter);
    await mouse.down(handleCenter);
    await mouse.moveBy(const Offset(30, 8));
    await tester.pump();

    expect(
      tester.widgetList<MouseRegion>(find.byType(MouseRegion)).any(
            (region) => region.cursor == shapeRotationMouseCursor(active: true),
          ),
      isTrue,
    );
    final activeBadgeIcon = tester.widget<Icon>(
      find.descendant(
        of: handle,
        matching: find.byIcon(LucideIcons.rotateCw),
      ),
    );
    // Thin violet glyphs carry the ink token, not the fill primary.
    expect(activeBadgeIcon.color, Settings.accentInk);

    await mouse.up();
    await tester.pump();

    expect(container.read(utilityProvider).single.rotation, greaterThan(0));
  });

  testWidgets(
      'defense rectangle projects rotation and stores rotation edits canonically',
      (tester) async {
    const canonicalRotation = 0.3;
    final utility = _rectangle()..rotation = canonicalRotation;
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomRectangleWidget(
          utility: utility,
          id: utility.id,
          isAttack: false,
          onDragEnd: (_) {},
        ),
      ),
    );

    final rotationTransform = tester.widget<Transform>(
      find.byKey(const ValueKey('custom-rectangle-rotation')),
    );
    const displayedRotation = canonicalRotation + math.pi;
    expect(
      rotationTransform.transform.storage[0],
      closeTo(math.cos(displayedRotation), 0.0001),
    );
    expect(
      rotationTransform.transform.storage[1],
      closeTo(math.sin(displayedRotation), 0.0001),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byType(CustomRectangleUtilityWidget)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final handle = find.byKey(
      const ValueKey('custom-rectangle-rotate-top-center'),
    );
    final handleCenter = tester.getCenter(handle);
    await mouse.moveTo(handleCenter);
    await mouse.down(handleCenter);
    await mouse.moveBy(const Offset(30, 8));
    await tester.pump();
    await mouse.up();
    await tester.pump();

    final storedRotation = container.read(utilityProvider).single.rotation;
    expect(storedRotation, isNot(closeTo(canonicalRotation, 0.0001)));
    expect(
      (storedRotation - canonicalRotation).abs(),
      lessThan(math.pi / 2),
      reason: 'The defense display half-turn must not be saved as canonical.',
    );
  });

  testWidgets('defense rectangle resize does not jump when committed',
      (tester) async {
    final utility = _rectangle();
    final container = _containerWith(utility, isAttack: false);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: const SizedBox(
          width: 800,
          height: 600,
          child: PlacedWidgetBuilder(),
        ),
      ),
    );

    final shape = find.byType(CustomRectangleUtilityWidget);
    final initialRect = tester.getRect(shape);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: initialRect.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final handle = find.byKey(
      const ValueKey('custom-rectangle-resize-right'),
    );
    final handleCenter = tester.getCenter(handle);
    final outwardVector = handleCenter - initialRect.center;
    final outwardDrag = outwardVector * (40 / outwardVector.distance);
    await mouse.moveTo(handleCenter);
    await mouse.down(handleCenter);
    await mouse.moveTo(handleCenter + outwardDrag);
    await tester.pump();

    final duringResizeRect = tester.getRect(shape);
    expect(duringResizeRect.size, isNot(initialRect.size));

    await mouse.up();
    await tester.pump();

    final committedRect = tester.getRect(shape);
    expect(
      (committedRect.topLeft - duringResizeRect.topLeft).distance,
      lessThan(0.1),
      reason: 'Initial: $initialRect, active: $duringResizeRect, '
          'committed: $committedRect.',
    );
    expect(
      (committedRect.bottomRight - duringResizeRect.bottomRight).distance,
      lessThan(0.1),
      reason: 'The committed defense rectangle must retain its resized bounds.',
    );
  });

  testWidgets('a rectangle resizes to the limit on both sides and stops there',
      (tester) async {
    final utility = _rectangle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: const SizedBox(
          width: 800,
          height: 600,
          child: PlacedWidgetBuilder(),
        ),
      ),
    );

    Future<void> pullOut(String side, Offset by) async {
      final shape = find.byType(CustomRectangleUtilityWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getRect(shape).center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final handle = tester.getCenter(
        find.byKey(ValueKey('custom-rectangle-resize-$side')),
      );
      await mouse.moveTo(handle);
      await mouse.down(handle);
      await mouse.moveTo(handle + by);
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
      await tester.pump();
    }

    await pullOut('right', const Offset(4000, 0));
    await pullOut('bottom', const Offset(0, 4000));

    final resized = container.read(utilityProvider).single;
    expect(resized.customLength, closeTo(110, 0.001));
    expect(resized.customWidth, closeTo(110, 0.001));
  });

  testWidgets('a large rectangle dropped near the top of the map is kept',
      (tester) async {
    final utility = _rectangle()
      ..customLength = 100
      ..customWidth = 100;
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: const SizedBox(
          width: 800,
          height: 600,
          child: PlacedWidgetBuilder(),
        ),
      ),
    );

    final middle =
        tester.getRect(find.byType(CustomRectangleUtilityWidget)).center;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: middle);
    await tester.pump();
    await mouse.down(middle);
    await mouse.moveTo(Offset(middle.dx, 80));
    await tester.pump();
    await mouse.moveTo(Offset(middle.dx, 40));
    await tester.pump();
    await mouse.up();
    await tester.pump();

    expect(container.read(utilityProvider), hasLength(1));
    final movedMiddle =
        tester.getRect(find.byType(CustomRectangleUtilityWidget)).center;
    expect(movedMiddle.dy, closeTo(40, 1));
  });

  testWidgets('a saved rectangle is drawn from its saved top-left',
      (tester) async {
    final utility = _rectangle()
      ..customLength = 60
      ..customWidth = 30;
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: const SizedBox(
          width: 800,
          height: 600,
          child: PlacedWidgetBuilder(),
        ),
      ),
    );

    final drawn = tester.getRect(find.byType(CustomRectangleUtilityWidget));
    final expected =
        CoordinateSystem.instance.coordinateToScreen(utility.position);
    expect((drawn.topLeft - expected).distance, lessThan(0.01));
  });

  testWidgets('shape center menu changes the placed shape color',
      (tester) async {
    final utility = _circle();
    final container = _containerWith(utility);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _harness(
        container: container,
        child: PlacedCustomCircleWidget(
          utility: utility,
          id: utility.id,
          onDragEnd: (_) {},
        ),
      ),
    );

    await _openShapeColorSubmenu(tester);
    await tester.tap(find.text('Red'));
    await tester.pumpAndSettle();

    expect(
      container.read(utilityProvider).single.customColorValue,
      Colors.red.toARGB32(),
    );
    expect(container.read(actionProvider), hasLength(1));

    await _openShapeColorSubmenu(tester);
    final selectedRedItem = tester
        .widgetList<ShadContextMenuItem>(find.byType(ShadContextMenuItem))
        .firstWhere(
          (item) => item.child is Text && (item.child as Text).data == 'Red',
        );
    expect(selectedRedItem.trailing, isA<MenuStateIcon>());

    await tester.tap(find.text('Custom color…'));
    await tester.pumpAndSettle();

    expect(find.text('Custom color'), findsOneWidget);
    expect(find.text('Apply'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), '120');
    await tester.enterText(find.byType(TextField).at(1), '100');
    await tester.enterText(find.byType(TextField).at(2), '100');
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(
      container.read(utilityProvider).single.customColorValue,
      const Color(0xFF00FF00).toARGB32(),
    );
    expect(container.read(actionProvider), hasLength(2));
  });
}

/// Hovers first so the resize handles are live, as they are for a user.
Future<void> _hoverThenDrag(WidgetTester tester, Offset start) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: start);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await mouse.down(start);
  await mouse.moveBy(const Offset(40, 0));
  await tester.pump();
  await mouse.up();
  await tester.pump();
}

Future<void> _openShapeColorSubmenu(WidgetTester tester) async {
  final centerHandle = find.byType(MouseWatch).first;
  await tester.tapAt(
    tester.getCenter(centerHandle),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();

  final colorItem = find.text('Color');
  expect(colorItem, findsOneWidget);
  await tester.sendEventToBinding(
    PointerHoverEvent(position: tester.getCenter(colorItem)),
  );
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pumpAndSettle();
}

ProviderContainer _containerWith(
  PlacedUtility utility, {
  bool isAttack = true,
}) {
  final container = ProviderContainer(
    overrides: [
      mapProvider.overrideWith(
        isAttack ? _FixedMapProvider.new : _DefenseMapProvider.new,
      ),
      colorLibraryProvider.overrideWith(
        (ref) => const [
          ColorLibraryEntry(color: Colors.white, isCustom: false),
          ColorLibraryEntry(color: Colors.red, isCustom: false),
        ],
      ),
    ],
  );
  container.read(utilityProvider.notifier).fromHive([utility]);
  return container;
}

Widget _harness({
  required ProviderContainer container,
  required Widget child,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: ShadApp(
      themeMode: ThemeMode.dark,
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: Settings.tacticalVioletTheme,
      ),
      // Unconstrained, as the canvas lays out placed items: a circle's box
      // is as wide as the largest circle, wider than this test's screen.
      home: Scaffold(
        body: OverflowBox(
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: child,
        ),
      ),
    ),
  );
}

PlacedUtility _circle() => PlacedUtility(
      id: 'circle',
      type: UtilityType.customCircle,
      position: const Offset(400, 300),
      customDiameter: 12,
      customColorValue: 0xff8b5cf6,
      customOpacityPercent: 40,
    );

PlacedUtility _rectangle({bool isZone = false}) => PlacedUtility(
      id: 'rectangle',
      type: UtilityType.customRectangle,
      position: const Offset(400, 300),
      customWidth: 8,
      customLength: 16,
      customColorValue: 0xff8b5cf6,
      customOpacityPercent: 40,
      isZone: isZone,
    );
