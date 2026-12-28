import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/widgets/eased_route_transition.dart';

void main() {
  testWidgets('a route leaves as it was last seen, whatever changes under it',
      (tester) async {
    final color = ValueNotifier(const Color(0xff0000ff));
    addTearDown(color.dispose);
    final navigator = GlobalKey<NavigatorState>();
    final screen = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: MaterialApp(
          navigatorKey: navigator,
          home: const ColoredBox(color: Color(0xff000000)),
        ),
      ),
    );

    Future<void> open() async {
      navigator.currentState!.push(
        PageRouteBuilder<void>(
          opaque: false,
          reverseTransitionDuration: const Duration(milliseconds: 150),
          pageBuilder: (_, __, ___) => ValueListenableBuilder(
            valueListenable: color,
            builder: (_, value, __) => ColoredBox(color: value),
          ),
          transitionsBuilder: (_, animation, __, child) => EasedRouteTransition(
            animation: animation,
            leavesAsLastSeen: true,
            child: child,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<Color> middle() async {
      final image = await tester.runAsync(
        () => (screen.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage(),
      );
      final bytes = (await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final at = (image!.height ~/ 2 * image.width + image.width ~/ 2) * 4;
      return Color.fromARGB(
        255,
        bytes.getUint8(at),
        bytes.getUint8(at + 1),
        bytes.getUint8(at + 2),
      );
    }

    // Twice: the second time over content a first exit already changed.
    for (final shown in const [Color(0xff0000ff), Color(0xff00ff00)]) {
      color.value = shown;
      await open();
      expect(await middle(), shown);

      color.value = const Color(0xffff0000);
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final leaving = await middle();
      expect(leaving.r, 0, reason: 'the change under it does not show');
      expect(leaving.b + leaving.g, greaterThan(0), reason: 'still fading');

      await tester.pumpAndSettle();
      expect(await middle(), const Color(0xff000000));
    }
  });
}
