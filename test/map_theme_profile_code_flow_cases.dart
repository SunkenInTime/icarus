import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/map_theme_profile_code.dart';
import 'package:icarus/widgets/map_theme_settings_section.dart';
import 'package:icarus/widgets/map_theme_tile.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

Finder _tile(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(MapThemeTile));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String clipboardText;
  late bool clipboardFails;
  late bool clipboardWriteFails;
  late ProviderContainer container;

  final nightMarket = MapThemePalette(
    baseColorValue: 0xFF141B2D,
    detailColorValue: 0xFF6C8EBF,
    highlightColorValue: 0xFFE05C9C,
  );
  final havenDusk = MapThemePalette(
    baseColorValue: 0xFF2A1B2E,
    detailColorValue: 0xFFC78B5A,
    highlightColorValue: 0xFF6FD3C4,
  );

  setUpAll(() {
    registerIcarusAdapters(Hive);
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-profile-code-');
    Hive.init(tempDir.path);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();

    clipboardText = '';
    clipboardFails = false;
    clipboardWriteFails = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          if (clipboardFails) {
            throw PlatformException(code: 'denied');
          }
          return <String, dynamic>{'text': clipboardText};
        case 'Clipboard.setData':
          if (clipboardWriteFails) {
            throw PlatformException(code: 'busy');
          }
          final arguments = call.arguments as Map<dynamic, dynamic>;
          clipboardText = arguments['text'] as String? ?? '';
        case 'Clipboard.hasStrings':
          return <String, bool>{'value': clipboardText.isNotEmpty};
      }
      return null;
    });

    container = ProviderContainer();
    await container
        .read(mapThemeProfilesProvider.notifier)
        .createProfile(name: 'Night Market', palette: nightMarket);
  });

  tearDown(() async {
    container.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await Hive.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  // Flip to false to take the section down while the app (and its toasts)
  // stay up, the way closing Settings does.
  final showSection = ValueNotifier(true);

  Future<void> pumpSection(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    showSection.value = true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: ShadApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: showSection,
                builder: (context, show, _) => show
                    ? const SingleChildScrollView(
                        child: MapThemeSettingsSection(),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> addPastedProfile(WidgetTester tester, String name) =>
      tester.runAsync(() async {
        await tester.tap(find.text('Add profile'));
        final patience = Stopwatch()..start();
        while (patience.elapsed < const Duration(seconds: 20) &&
            !container
                .read(mapThemeProfilesProvider)
                .profiles
                .any((profile) => profile.name == name)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

  /// The default is a write to disk, so it needs real time to finish, and a
  /// menu item only runs once frames have closed its menu.
  Future<void> tapUntilNewStrategiesUse(
    WidgetTester tester,
    Finder target,
    String name,
  ) async {
    bool used() {
      final state = container.read(mapThemeProfilesProvider);
      return state.profiles.any((profile) =>
          profile.name == name &&
          profile.id == state.defaultProfileIdForNewStrategies);
    }

    await tester.runAsync(() async {
      await tester.tap(target);
      for (var i = 0; i < 400 && !used(); i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
  }

  Future<void> finishToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  testWidgets('Copy profile code puts the profile on the clipboard',
      (tester) async {
    await pumpSection(tester);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical).last);
    await settle(tester);
    await tester.tap(find.text('Copy profile code'));
    await settle(tester);

    final copied = MapThemeProfileCode.parse(clipboardText);
    expect(copied, isA<MapThemeProfileCodeValid>());
    copied as MapThemeProfileCodeValid;
    expect(copied.name, 'Night Market');
    expect(MapThemePalette.fromJson(copied.colors), nightMarket);
    expect(find.text('Profile code copied'), findsOneWidget);
    await finishToasts(tester);
  });

  testWidgets('a code on the clipboard imports in two clicks', (tester) async {
    clipboardText = 'try ours: '
        '${MapThemeProfileCode.encode(name: 'Haven Dusk', colors: havenDusk.toJson())}';
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);
    expect(find.text('Pasted from your clipboard.'), findsOneWidget);
    expect(find.text('Haven Dusk'), findsOneWidget);

    await addPastedProfile(tester, 'Haven Dusk');
    await settle(tester);

    final added = Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox)
        .values
        .where((profile) => profile.name == 'Haven Dusk')
        .single;
    expect(added.palette, havenDusk);
    expect(added.isBuiltIn, isFalse);
    expect(find.text('Haven Dusk added'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester.widgetList<MapThemeTile>(find.byType(MapThemeTile)).last.name,
      'Haven Dusk',
    );
    await finishToasts(tester);
  });

  testWidgets('in the library, clicking a theme starts new strategies with it',
      (tester) async {
    await pumpSection(tester);
    expect(
      find.text('New strategies start with the one you pick. '
          'Strategies you already have keep theirs.'),
      findsOneWidget,
    );

    await tapUntilNewStrategiesUse(
        tester, find.text('Night Market'), 'Night Market');
    await settle(tester);

    final state = container.read(mapThemeProfilesProvider);
    final picked = state.profiles.singleWhere((p) => p.name == 'Night Market');
    expect(state.defaultProfileIdForNewStrategies, picked.id);
    expect(tester.widget<MapThemeTile>(_tile('Night Market')).isSelected, true);
    expect(tester.widget<MapThemeTile>(_tile('Default')).isSelected, false);
  });

  testWidgets(
      'with a strategy open, Use for new strategies leaves the open one alone',
      (tester) async {
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            storageDirectory: null,
            isOpen: true,
          ),
        );
    await pumpSection(tester);
    final before = container.read(strategyThemeProvider).profileId;

    await tester.tap(find.descendant(
      of: _tile('Night Market'),
      matching: find.byIcon(LucideIcons.ellipsisVertical),
    ));
    await tester.pumpAndSettle();
    await tapUntilNewStrategiesUse(
        tester, find.text('Use for new strategies'), 'Night Market');
    await settle(tester);

    final state = container.read(mapThemeProfilesProvider);
    final picked = state.profiles.singleWhere((p) => p.name == 'Night Market');
    expect(state.defaultProfileIdForNewStrategies, picked.id);
    expect(container.read(strategyThemeProvider).profileId, before);
    expect(tester.widget<MapThemeTile>(_tile('Default')).isSelected, true);
    toastification.dismissAll(delayForAnimation: false);
    await finishToasts(tester);
  });

  testWidgets('in a narrow window the actions wrap below the title',
      (tester) async {
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            storageDirectory: null,
            isOpen: true,
          ),
        );
    container.read(strategyThemeProvider.notifier).setOverride(havenDusk);
    await pumpSection(tester);
    tester.view.physicalSize = const Size(400, 900);
    await tester.pump();

    expect(tester.takeException(), isNull);
    for (final action in [
      'Save as profile',
      'Customize',
      'Import profile code',
    ]) {
      expect(tester.getTopRight(find.text(action)).dx, lessThanOrEqualTo(400));
      expect(
        tester.getTopLeft(find.text(action)).dy,
        greaterThan(tester.getBottomLeft(find.text('Map theme')).dy),
      );
    }
  });

  testWidgets('Use it still applies the profile after Settings closes',
      (tester) async {
    // Applying a theme marks the strategy unsaved; this test has no
    // strategy box for an autosave to write to.
    await tester.runAsync(() => container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false));
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            storageDirectory: null,
            isOpen: true,
          ),
        );
    clipboardText = MapThemeProfileCode.encode(
        name: 'Haven Dusk', colors: havenDusk.toJson());
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);
    await addPastedProfile(tester, 'Haven Dusk');
    await settle(tester);

    showSection.value = false;
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(MapThemeSettingsSection), findsNothing);

    await tester.tap(find.text('Use it'));
    await tester.pump();
    final added = container
        .read(mapThemeProfilesProvider)
        .profiles
        .singleWhere((profile) => profile.name == 'Haven Dusk');
    expect(container.read(strategyThemeProvider).profileId, added.id);
    await finishToasts(tester);
  });

  testWidgets('a clipboard that refuses the copy says so', (tester) async {
    clipboardWriteFails = true;
    await pumpSection(tester);

    await tester.tap(find.byIcon(LucideIcons.ellipsisVertical).last);
    await settle(tester);
    await tester.tap(find.text('Copy profile code'));
    await settle(tester);

    expect(find.text("Couldn't copy the profile code."), findsOneWidget);
    expect(find.text('Profile code copied'), findsNothing);
    await finishToasts(tester);
  });

  testWidgets('Use it does nothing once the profile was deleted',
      (tester) async {
    await tester.runAsync(() => container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false));
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            storageDirectory: null,
            isOpen: true,
          ),
        );
    clipboardText = MapThemeProfileCode.encode(
        name: 'Haven Dusk', colors: havenDusk.toJson());
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);
    await addPastedProfile(tester, 'Haven Dusk');
    await settle(tester);

    final added = container
        .read(mapThemeProfilesProvider)
        .profiles
        .singleWhere((profile) => profile.name == 'Haven Dusk');
    await tester.runAsync(() => container
        .read(mapThemeProfilesProvider.notifier)
        .deleteProfile(added.id));
    await tester.pump(const Duration(milliseconds: 700));

    await tester.tap(find.text('Use it'));
    await settle(tester);
    expect(container.read(strategyThemeProvider).profileId, isNull);
    expect(find.text('Haven Dusk was deleted.'), findsOneWidget);
    await finishToasts(tester);
  });

  testWidgets('at the custom profile cap, Save as profile looks disabled',
      (tester) async {
    await tester.runAsync(() => container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false));
    final profiles = container.read(mapThemeProfilesProvider.notifier);
    for (var i = 2; i <= MapThemeProfilesProvider.customProfilesSoftCap; i++) {
      await tester.runAsync(() => profiles.createProfile(
            name: 'Profile $i',
            palette: nightMarket.copyWith(baseColorValue: 0xFF000000 + i),
          ));
    }
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            storageDirectory: null,
            isOpen: true,
          ),
        );
    container.read(strategyThemeProvider.notifier).setOverride(havenDusk);
    await pumpSection(tester);

    final save = tester.widget<ShadButton>(find.ancestor(
      of: find.text('Save as profile'),
      matching: find.byType(ShadButton),
    ));
    expect(save.enabled, isFalse);
  });

  testWidgets('a clipboard that cannot be read still opens the dialog',
      (tester) async {
    clipboardFails = true;
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);

    expect(find.text('Import profile code'), findsWidgets);
    expect(find.text('The colors show here once you paste a code.'),
        findsOneWidget);
  });

  testWidgets('text far longer than a code is not read as one', (tester) async {
    final oversized = '${MapThemeProfileCode.prefix}${'A' * 100000}';
    clipboardText = oversized;
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
    expect(find.text('The colors show here once you paste a code.'),
        findsOneWidget);

    await tester.enterText(find.byType(EditableText), oversized);
    await tester.pump();
    expect(find.text("That isn't an Icarus profile code."), findsOneWidget);
  });

  testWidgets('colors you already have cannot be added twice', (tester) async {
    clipboardText =
        MapThemeProfileCode.encode(name: 'Copy', colors: nightMarket.toJson());
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);

    expect(
      find.text('You already have these colors as “Night Market”.'),
      findsOneWidget,
    );
    final addButton = tester.widget<ShadButton>(
      find.ancestor(
        of: find.text('Add profile'),
        matching: find.byType(ShadButton),
      ),
    );
    expect(addButton.enabled, isFalse);
  });

  testWidgets('pasting something else explains itself', (tester) async {
    await pumpSection(tester);

    await tester.tap(find.text('Import profile code'));
    await settle(tester);
    expect(find.text('The colors show here once you paste a code.'),
        findsOneWidget);

    await tester.enterText(find.byType(EditableText), 'hello');
    await tester.pump();
    expect(find.text("That isn't an Icarus profile code."), findsOneWidget);

    // The longest message wraps onto a second line instead of clipping.
    await tester.enterText(
      find.byType(EditableText),
      '${MapThemeProfileCode.prefix}eyJ2IjoyfQ',
    );
    await tester.pump();
    const newer =
        'This code is from a newer version of Icarus. Update Icarus to import it.';
    expect(tester.getSize(find.text(newer)).height, greaterThan(16));
  });
}
