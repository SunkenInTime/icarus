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
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/dialogs/map_theme_editor_dialog.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

final _at = DateTime.utc(2026, 9, 29);

RemoteEditorSnapshot _snapshot(String role) => RemoteEditorSnapshot(
      shell: RemoteStrategyShell(
        header: RemoteStrategyHeader(
          publicId: 'strategy-id',
          name: 'Split execute',
          mapData: 'ascent',
          revision: 3,
          createdAt: _at,
          updatedAt: _at,
          role: role,
        ),
        pages: const [],
      ),
      activePage: null,
    );

enum _Then { viewer, accessLost }

const _words = {
  _Then.viewer:
      "You can only view this strategy now, so that change wasn't made.",
  _Then.accessLost:
      "You no longer have access to this strategy, so that change wasn't made.",
};

class _Remote extends RemoteEditorSnapshotNotifier {
  @override
  Future<RemoteEditorSnapshot?> build() async => _snapshot('editor');

  void change(_Then then) => state = switch (then) {
        _Then.viewer => AsyncData(_snapshot('viewer')),
        _Then.accessLost => const AsyncError<RemoteEditorSnapshot?>(
            StrategyAccessLost('strategy-id'),
            StackTrace.empty,
          ),
      };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String clipboardText;
  late bool clipboardFails;
  late bool clipboardWriteFails;
  late ProviderContainer container;
  late _Remote remote;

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

    remote = _Remote();
    container = ProviderContainer(overrides: [
      remoteEditorSnapshotProvider.overrideWith(() => remote),
    ]);
    await container.read(remoteEditorSnapshotProvider.future);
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

  final settingsOpen = ValueNotifier(true);

  Future<void> pumpSection(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settingsOpen.value = true;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: ShadApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: settingsOpen,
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

  Future<void> pressAndAwaitProfile(
    WidgetTester tester,
    String button,
    String name,
  ) =>
      tester.runAsync(() async {
        await tester.tap(find.text(button));
        final patience = Stopwatch()..start();
        while (patience.elapsed < const Duration(seconds: 20) &&
            !container
                .read(mapThemeProfilesProvider)
                .profiles
                .any((profile) => profile.name == name)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

  Future<void> finishToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  Future<void> openStrategy(WidgetTester tester) async {
    await tester.runAsync(() => container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false));
    container.read(strategyProvider.notifier).setFromState(
          const StrategyState(
            strategyId: 'strategy-id',
            strategyName: 'Split execute',
            source: StrategySource.cloud,
            isOpen: true,
          ),
        );
  }

  for (final then in _Then.values) {
    testWidgets(
        'Use it on an imported profile after the player ${then.name} '
        'applies nothing and says why', (tester) async {
      await openStrategy(tester);
      clipboardText = MapThemeProfileCode.encode(
          name: 'Haven Dusk', colors: havenDusk.toJson());
      await pumpSection(tester);
      await tester.tap(find.text('Import profile code'));
      await settle(tester);
      await pressAndAwaitProfile(tester, 'Add profile', 'Haven Dusk');
      await settle(tester);
      final before = container.read(strategyThemeProvider).profileId;
      settingsOpen.value = false;
      await tester.pump(const Duration(milliseconds: 700));
      remote.change(then);
      await tester.tap(find.text('Use it'));
      await settle(tester);
      await settle(tester);

      expect(container.read(strategyThemeProvider).profileId, before);
      expect(find.text(_words[then]!), findsOneWidget);
      await finishToasts(tester);
    });

    testWidgets(
        'Apply in the theme editor after the player ${then.name} closes the '
        'editor, applies nothing and says why', (tester) async {
      await openStrategy(tester);
      await pumpSection(tester);
      showShadDialog<void>(
        context: tester.element(find.byType(MapThemeSettingsSection)),
        builder: (_) => MapThemeEditorDialog(
          mode: MapThemeEditorMode.customizeStrategy,
          initialPalette: havenDusk,
        ),
      );
      await settle(tester);
      remote.change(then);
      await tester.tap(find.text('Apply'));
      await settle(tester);
      await settle(tester);

      expect(find.byType(MapThemeEditorDialog), findsNothing);
      expect(container.read(strategyThemeProvider).overridePalette, isNull);
      expect(find.text(_words[then]!), findsOneWidget);
      await finishToasts(tester);
    });

    testWidgets(
        'Save profile in the theme editor after the player ${then.name} keeps '
        'the profile and says it was not applied', (tester) async {
      await openStrategy(tester);
      await pumpSection(tester);
      final before = container.read(strategyThemeProvider).profileId;
      showShadDialog<void>(
        context: tester.element(find.byType(MapThemeSettingsSection)),
        builder: (_) => MapThemeEditorDialog(
          mode: MapThemeEditorMode.createProfile,
          initialPalette: havenDusk,
        ),
      );
      await settle(tester);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(MapThemeEditorDialog),
              matching: find.byType(EditableText),
            )
            .first,
        'Haven Dusk',
      );
      remote.change(then);
      await pressAndAwaitProfile(tester, 'Save profile', 'Haven Dusk');
      await settle(tester);
      await settle(tester);

      expect(find.byType(MapThemeEditorDialog), findsNothing);
      expect(
        container.read(mapThemeProfilesProvider).profiles.map((p) => p.name),
        contains('Haven Dusk'),
      );
      expect(container.read(strategyThemeProvider).profileId, before);
      expect(
        find.text("Profile saved. You can't edit this strategy right now, "
            "so it wasn't applied."),
        findsOneWidget,
      );
      // Raised on the real clock, so the test's clock never closes it.
      toastification.dismissAll(delayForAnimation: false);
      await finishToasts(tester);
    });

    testWidgets(
        'discarding custom colors for a profile after the player ${then.name} '
        'closes the confirm, applies nothing and says why', (tester) async {
      await openStrategy(tester);
      container.read(strategyThemeProvider.notifier).setOverride(havenDusk);
      final before = container.read(strategyThemeProvider).profileId;
      await pumpSection(tester);
      await tester.tap(find.text('Night Market'));
      await settle(tester);
      expect(find.text('Discard custom colors?'), findsOneWidget);
      remote.change(then);
      await tester.tap(find.byKey(const ValueKey('confirm-alert-confirm')));
      await settle(tester);
      await settle(tester);

      expect(find.text('Discard custom colors?'), findsNothing);
      expect(container.read(strategyThemeProvider).profileId, before);
      expect(find.text(_words[then]!), findsOneWidget);
      await finishToasts(tester);
    });
  }
}
