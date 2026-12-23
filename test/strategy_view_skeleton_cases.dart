import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/editor_pictures.dart';
import 'package:icarus/widgets/strategy_view_skeleton.dart';
import 'package:icarus/widgets/window_chrome.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class _FixedPreferences extends AppPreferencesNotifier {
  @override
  AppPreferences build() => AppPreferences(
        defaultThemeProfileIdForNewStrategies:
            MapThemeProfilesProvider.immutableDefaultProfileId,
      );
}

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

  testWidgets('the leave button works while the skeleton shows',
      (tester) async {
    // The rest of the skeleton takes no clicks. Without a live way out, a
    // load that never finished held the reader on this screen.
    CoordinateSystem(playAreaSize: const Size(1120, 630));
    var left = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWith(_FixedPreferences.new),
        ],
        child: ShadApp(
          themeMode: ThemeMode.dark,
          darkTheme: ShadThemeData(
            brightness: Brightness.dark,
            colorScheme: Settings.tacticalVioletTheme,
          ),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(800, 630),
              disableAnimations: true,
            ),
            child: StrategyViewSkeleton(
              leading: IconButton(
                onPressed: () => left++,
                icon: const Icon(Icons.home),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final button = tester.getRect(find.byType(IconButton));
    final strip = tester.getRect(find.byType(AppWindowStrip));
    expect(button.center.dy, closeTo(strip.center.dy, 0.5));
    await tester.tap(find.byType(IconButton));
    expect(left, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading skeleton fits the minimum desktop window',
      (tester) async {
    // DotGrid reads the play area at paint time.
    CoordinateSystem(playAreaSize: const Size(1120, 630));
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.binding.setSurfaceSize(const Size(800, 630));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appPreferencesProvider.overrideWith(_FixedPreferences.new),
          ],
          child: ShadApp(
            themeMode: ThemeMode.dark,
            darkTheme: ShadThemeData(
              brightness: Brightness.dark,
              colorScheme: Settings.tacticalVioletTheme,
            ),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(800, 630),
                disableAnimations: true,
              ),
              child: StrategyViewSkeleton(
                strategyName: 'SYNC BOUNDARY PROBE',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    final strip = tester.getRect(find.byType(AppWindowStrip));
    final mapThumbnail = tester.getRect(find.byType(Image).first);
    final strategyTitle = tester.getRect(find.text('SYNC BOUNDARY PROBE'));
    final captionButtons = tester.getRect(find.byType(WindowCaptionButtons));

    expect(strip.height, kWindowStripHeight);
    expect(strategyTitle.center.dy, closeTo(strip.center.dy, 0.5));
    expect(captionButtons.center.dy, closeTo(strip.center.dy, 0.5));
    expect(mapThumbnail.top, greaterThan(strip.bottom));
    expect(tester.takeException(), isNull);
  });
}
