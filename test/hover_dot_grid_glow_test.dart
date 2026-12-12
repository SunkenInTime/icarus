import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/hover_dot_grid.dart';

// Its own file: HoverDotGrid caches the shader load in a static, and a load
// started inside another test's fake clock never finishes for this one.
void main() {
  late Directory tempDir;

  setUpAll(() {
    registerIcarusAdapters(Hive);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-hover-glow-');
    Hive.init(tempDir.path);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<void> pumpGrid(WidgetTester tester, Widget app) async {
    await tester.runAsync(() => tester.pumpWidget(ProviderScope(child: app)));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
  }

  Finder gridPaint() => find.descendant(
        of: find.byType(HoverDotGrid),
        matching: find.byType(CustomPaint),
      );

  double glowOf(WidgetTester tester) =>
      (tester.widget<CustomPaint>(gridPaint()).painter as dynamic).hover
          as double;

  Future<void> frames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  const grid = Center(
    child: SizedBox(width: 200, height: 200, child: HoverDotGrid()),
  );

  testWidgets('the glow follows the mouse without rebuilding the grid',
      (tester) async {
    await pumpGrid(
      tester,
      const Directionality(textDirection: TextDirection.ltr, child: grid),
    );
    final before = tester.widget<CustomPaint>(gridPaint());
    expect(
      find.ancestor(of: gridPaint(), matching: find.byType(RepaintBoundary)),
      findsWidgets,
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(380, 280));
    await mouse.moveTo(const Offset(400, 300));
    await frames(tester, 30);

    expect(glowOf(tester), greaterThan(0.5));
    expect(tester.widget<CustomPaint>(gridPaint()), same(before));
    await mouse.removePointer();
    await frames(tester, 90);
  });

  testWidgets(
      'a grid under another route fades its glow, stops, and ignores the '
      'mouse', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await pumpGrid(
      tester,
      MaterialApp(navigatorKey: navigator, home: const Material(child: grid)),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(380, 280));
    await mouse.moveTo(const Offset(400, 300));
    await frames(tester, 30);
    expect(glowOf(tester), greaterThan(0.5));

    navigator.currentState!.push(PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (context, animation, secondary) => const SizedBox.shrink(),
    ));
    await frames(tester, 120);
    expect(glowOf(tester), 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await mouse.moveTo(const Offset(420, 320));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(glowOf(tester), 0);

    await mouse.removePointer();
  });

  testWidgets('turning hidden dots back on shows no stale glow',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Future<void> setOpacity(double value) => tester.runAsync(() => container
        .read(appPreferencesProvider.notifier)
        .setBackgroundDotOpacity(value));
    Future<void> frames() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(width: 200, height: 200, child: HoverDotGrid()),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    double glow() {
      final paint = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(HoverDotGrid),
        matching: find.byType(CustomPaint),
      ));
      return (paint.painter as dynamic).hover as double;
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(50, 50));
    await mouse.moveTo(const Offset(80, 80));
    await frames();
    expect(glow(), greaterThan(0.5));

    await setOpacity(0);
    await tester.pump();
    await mouse.moveTo(const Offset(400, 400));
    await mouse.removePointer();

    await setOpacity(1);
    await frames();
    expect(glow(), 0);
  });
}
