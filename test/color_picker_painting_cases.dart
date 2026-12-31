import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/widgets/better_color_picker.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const _side = 200;
const _size = Size(200, 200);
const _picked = Color(0xFF3FA7D6);

void main() {
  Future<CustomPainter> painter(
    WidgetTester tester,
    BetterColorPickerMode mode,
    String name,
  ) async {
    tester.view
      ..physicalSize = const Size(900, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ShadApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 320,
            child: BetterColorPicker(value: _picked, initialMode: mode),
          ),
        ),
      ),
    ));
    return tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<CustomPainter>()
        .firstWhere((painter) => '${painter.runtimeType}' == name);
  }

  Future<void> expectColors(
    WidgetTester tester,
    CustomPainter painter,
    Color Function(double x, double y) meant,
  ) async {
    final drawn = TestRecordingCanvas();
    painter.paint(drawn, _size);
    expect(drawn.invocations.length, lessThan(12));

    final bytes = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), _size);
      final image = await recorder.endRecording().toImage(_side, _side);
      return image.toByteData();
    }))!;
    for (var x = 5; x < _side; x += 19) {
      for (var y = 5; y < _side; y += 19) {
        final at = (y * _side + x) * 4;
        final wanted = meant((x + 0.5) / _side, (y + 0.5) / _side);
        for (final (channel, value) in [
          wanted.r,
          wanted.g,
          wanted.b,
          1.0,
        ].indexed) {
          expect(
            bytes.getUint8(at + channel),
            closeTo(value * 255, 3),
            reason: 'at $x, $y',
          );
        }
      }
    }
  }

  testWidgets('the HSV square shows the colour each point picks',
      (tester) async {
    final hue = HSVColor.fromColor(_picked).hue;
    await expectColors(
      tester,
      await painter(
          tester, BetterColorPickerMode.hsv, '_HSVColorSliderPainter'),
      (x, y) => HSVColor.fromAHSV(1, hue, y, x).toColor(),
    );
  });

  testWidgets('the HSL square shows the colour each point picks',
      (tester) async {
    final hue = HSLColor.fromColor(_picked).hue;
    await expectColors(
      tester,
      await painter(
          tester, BetterColorPickerMode.hsl, '_HSLColorSliderPainter'),
      (x, y) => HSLColor.fromAHSL(1, hue, y, x).toColor(),
    );
  });

  testWidgets('the hue strip shows the hue each point picks', (tester) async {
    await expectColors(
      tester,
      await painter(
          tester, BetterColorPickerMode.hsl, '_HSVColorSliderPainter'),
      (x, y) => HSVColor.fromAHSV(1, x * 360, 1, 1).toColor(),
    );
  });
}
