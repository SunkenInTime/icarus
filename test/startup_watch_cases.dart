import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/startup/startup_watch.dart';
import 'package:icarus/widgets/startup_screen.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

final _theme = ShadThemeData(
  brightness: Brightness.dark,
  colorScheme: Settings.tacticalVioletTheme,
);

class _Screen {
  ValueListenable<StartupTrouble?>? shown;
  int times = 0;

  void show(ValueListenable<StartupTrouble?> trouble) {
    shown = trouble;
    times++;
  }

  StartupTrouble? get trouble => shown?.value;
}

void main() {
  late _Screen screen;
  late StartupWatch startup;

  setUp(() {
    screen = _Screen();
    startup = StartupWatch(
      showScreen: screen.show,
      patience: const Duration(seconds: 15),
    );
  });

  testWidgets('a start that never finishes shows the step it is stuck on',
      (tester) async {
    unawaited(startup.watch(() async {
      startup.begin();
      startup.step('library store');
      await Completer<void>().future;
    }));

    await tester.pump(const Duration(seconds: 14));
    expect(screen.shown, isNull);

    await tester.pump(const Duration(seconds: 2));
    expect(
      screen.trouble,
      isA<StartupStillGoing>().having((s) => s.step, 'step', 'library store'),
    );

    startup.step('cloud');
    expect(
      screen.trouble,
      isA<StartupStillGoing>().having((s) => s.step, 'step', 'cloud'),
    );
    expect(screen.times, 1);
  });

  testWidgets('a start that finishes in time never shows the screen',
      (tester) async {
    await startup.watch(() async {
      startup.begin();
      startup.step('cloud');
      startup.showApp(const SizedBox());
    });

    await tester.pump(const Duration(seconds: 30));
    expect(screen.shown, isNull);
  });

  testWidgets('opening Icarus again while it starts shows the screen at once',
      (tester) async {
    startup.begin();
    startup.step('cursors');

    startup.openedAgain();

    expect(
      screen.trouble,
      isA<StartupStillGoing>().having((s) => s.step, 'step', 'cursors'),
    );

    await tester.pump(const Duration(seconds: 16));
    expect(screen.times, 1);
  });

  testWidgets('opening Icarus again once it runs leaves the app alone',
      (tester) async {
    startup.begin();
    startup.showApp(const SizedBox());

    startup.openedAgain();

    expect(screen.shown, isNull);
  });

  testWidgets('an error before the app runs shows that Icarus could not start',
      (tester) async {
    startup.begin();
    await startup.watch(() async {
      startup.step('hive');
      throw StateError('the disk said no');
    });

    expect(
      screen.trouble,
      isA<StartupFailed>().having(
        (s) => '${s.error}',
        'error',
        contains('the disk said no'),
      ),
    );

    startup.openedAgain();
    await tester.pump(const Duration(seconds: 30));
    expect(screen.trouble, isA<StartupFailed>());
    expect(screen.times, 1);
  });

  testWidgets('an error after the app runs goes on to the zone',
      (tester) async {
    final failing = startup.watch(() async {
      startup.showApp(const SizedBox());
      throw StateError('later');
    });

    await expectLater(failing, throwsStateError);
    expect(screen.shown, isNull);
  });

  testWidgets(
      'the app first draws when it replaces the screen, even one not drawn yet',
      (tester) async {
    startup = StartupWatch(
      showScreen: (trouble) => runApp(
        StartupScreen(trouble: trouble, theme: _theme),
      ),
    );
    startup.begin();
    startup.openedAgain();

    bool? appOnScreenWhenDrawn;
    unawaited(startup.appFirstFrame.then((_) {
      appOnScreenWhenDrawn = find.text('the library').evaluate().isNotEmpty &&
          find.byType(StartupScreen).evaluate().isEmpty;
    }));
    startup.showApp(const Directionality(
      textDirection: TextDirection.ltr,
      child: Text('the library'),
    ));
    await tester.pump();
    await tester.pump();

    expect(appOnScreenWhenDrawn, isTrue);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the screen reads in ${locale.languageCode}', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final l10n = lookupAppLocalizations(locale);
      final trouble = ValueNotifier<StartupTrouble?>(
        const StartupStillGoing('library store'),
      );

      await tester.pumpWidget(StartupScreen(trouble: trouble, theme: _theme));
      expect(find.text(l10n.startupStillGoingTitle), findsOneWidget);
      expect(find.text(l10n.startupStillGoingDetail('library store')),
          findsOneWidget);
      expect(find.text(l10n.startupClose), findsOneWidget);

      trouble.value = StartupFailed(StateError('the disk said no\nat line 3'));
      await tester.pump();
      expect(find.text(l10n.startupFailedTitle), findsOneWidget);
      expect(
        find.text(l10n.startupFailedDetail('Bad state: the disk said no')),
        findsOneWidget,
      );
      expect(find.text(l10n.startupCopyReport), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
