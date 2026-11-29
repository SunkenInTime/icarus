import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/widgets/press_scale.dart';
import 'package:icarus/widgets/store_waits_gate.dart';
import 'package:icarus_library/icarus_library.dart'
    show NoAnswer, OutOfRoom, Released, StoreStopped;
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

  late int triedAgain;
  setUp(() => triedAgain = 0);

  Future<void> show(WidgetTester tester, LibraryStoreState state) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStoreProvider.overrideWith(() => _Fixed(state)),
            tryStoreAgainProvider.overrideWithValue(() async => triedAgain++),
          ],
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

  testWidgets(
      'a stopped store shows the saving-stopped bar on every platform without '
      'covering the app, and its Try again tries the store again',
      (tester) async {
    await show(
      tester,
      LibraryStoreStopped(
        _place,
        const StoreStopped(NoAnswer('committing', Duration(seconds: 10))),
        () async => const Released(),
      ),
    );

    expect(find.text('Saving stopped'), findsOneWidget);
    under.requestFocus();
    await tester.pump();
    expect(under.hasFocus, isTrue);
    await tester.tap(find.text('Under the card'));
    expect(pressed, 1);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(triedAgain, 1);
  });

  testWidgets(
      'the bar steps aside while the local library\'s could-not-open face is '
      'on screen, and shows again when another screen covers that face',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryStoreProvider.overrideWith(
            () => _Fixed(
              LibraryStoreStopped(
                _place,
                const StoreStopped(
                  NoAnswer('committing', Duration(seconds: 10)),
                ),
                () async => const Released(),
              ),
            ),
          ),
          tryStoreAgainProvider.overrideWithValue(() async => triedAgain++),
        ],
        child: ShadApp(
          builder: (context, child) =>
              StoreWaitsGate(appliesHere: true, child: child!),
          home: const StoppedFaceOnScreen(child: Text('Library not opened')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Library not opened'), findsOneWidget);
    expect(find.text('Saving stopped'), findsNothing);

    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const Text('Editor'))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Saving stopped'), findsOneWidget);
  });
}
