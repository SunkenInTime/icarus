import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps until every picture on screen is decoded and drawn. Decoding ends on
/// the real clock, so one pump can leave a picture out of a capture.
Future<void> untilPicturesDrawn(WidgetTester tester) async {
  final waited = Stopwatch()..start();
  while (true) {
    final pictures = tester.widgetList<RawImage>(find.byType(RawImage));
    if (pictures.isNotEmpty && pictures.every((p) => p.image != null)) return;
    if (waited.elapsed > const Duration(seconds: 30)) {
      fail('A picture was still not drawn after ${waited.elapsed}.');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}
