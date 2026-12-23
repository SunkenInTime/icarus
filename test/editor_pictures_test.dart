import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/widgets/editor_pictures.dart';

void main() {
  testWidgets('opening the editor can stop waiting for its pictures',
      (tester) async {
    await tester.pumpWidget(const SizedBox());
    final pictures =
        EditorPictures.decode(tester.element(find.byType(SizedBox)));
    var ready = false;
    pictures.timeout(Duration.zero, onTimeout: () {}).then((_) => ready = true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(ready, isTrue);
  });
}
