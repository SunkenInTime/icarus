import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/widgets/still_while_covered.dart';

void main() {
  testWidgets('a covered list waits, then shows what it missed',
      (tester) async {
    final names = ValueNotifier('first');
    addTearDown(names.dispose);
    final built = <String>[];
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: ValueListenableBuilder(
        valueListenable: names,
        builder: (_, name, __) => StillWhileCovered(
          child: Builder(builder: (_) {
            built.add(name);
            return Text(name);
          }),
        ),
      ),
    ));
    names.value = 'second';
    await tester.pump();
    expect(find.text('second'), findsOneWidget);

    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('editor')),
    );
    await tester.pumpAndSettle();
    built.clear();
    names.value = 'third';
    await tester.pump();
    names.value = 'fourth';
    await tester.pump();
    expect(built, isEmpty);

    navigator.currentState!.pop();
    await tester.pump();
    expect(built, ['fourth']);
    await tester.pumpAndSettle();
    expect(find.text('fourth'), findsOneWidget);
  });
}
