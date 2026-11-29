import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/store_waits_gate.dart';
import 'package:icarus_library/icarus_library.dart' show OutOfRoom;
import 'package:shadcn_ui/shadcn_ui.dart';

final class _Fixed extends LibraryStoreNotifier {
  _Fixed(this.fixed);

  final LibraryStoreState fixed;

  @override
  LibraryStoreState build() => fixed;
}

const _place = StoreDatabase('icarus-library');
final _noRoom = LibraryStoreRefused(_place, const OutOfRoom('full'));

void main() {
  late FocusNode under;
  late int pressed;

  setUp(() {
    under = FocusNode();
    pressed = 0;
  });
  tearDown(() => under.dispose());

  Future<void> show(WidgetTester tester, LibraryStoreState state) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [libraryStoreProvider.overrideWith(() => _Fixed(state))],
          child: ShadApp(
            home: StoreWaitsGate(
              appliesHere: true,
              child: Center(
                child: ShadButton(
                  focusNode: under,
                  onPressed: () => pressed++,
                  child: const Text('Under the card'),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets(
      'while the card is up, nothing under it takes focus, a press or a '
      'place in the semantics tree', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, const LibraryStoreHeldElsewhere(_place));

    expect(find.text('Icarus is open in another tab'), findsOneWidget);
    under.requestFocus();
    await tester.pump();
    expect(under.hasFocus, isFalse);
    await tester.tap(find.text('Under the card'), warnIfMissed: false);
    expect(pressed, 0);
    expect(find.bySemanticsLabel('Under the card'), findsNothing);
    semantics.dispose();
  });

  testWidgets(
      'a store that opens uncovers the app, which takes focus and presses '
      'again', (tester) async {
    await show(tester, const LibraryStoreOff());

    expect(find.text('Icarus is open in another tab'), findsNothing);
    under.requestFocus();
    await tester.pump();
    expect(under.hasFocus, isTrue);
    await tester.tap(find.text('Under the card'));
    expect(pressed, 1);
  });

  testWidgets(
      'trying again keeps the app covered, with the button busy, until the '
      'open has an answer', (tester) async {
    await show(
      tester,
      LibraryStoreOpening(_place, retryingAfter: _noRoom),
    );

    expect(find.text("This browser can't store your library"), findsOneWidget);
    final tryAgain = tester.widget<ShadButton>(
      find.ancestor(
        of: find.text('Try again'),
        matching: find.byType(ShadButton),
      ),
    );
    expect(tryAgain.enabled, isFalse);
    expect(
      find.ancestor(
          of: find.text('Try again'), matching: find.byType(PressScale)),
      findsOneWidget,
      reason: 'the card\'s button presses like every other Shad button',
    );
    under.requestFocus();
    await tester.pump();
    expect(under.hasFocus, isFalse);
  });

  testWidgets('a first open, with nothing to retry from, covers nothing',
      (tester) async {
    await show(tester, const LibraryStoreOpening(_place));

    expect(find.text("This browser can't store your library"), findsNothing);
    expect(find.text('Icarus is open in another tab'), findsNothing);
  });
}
