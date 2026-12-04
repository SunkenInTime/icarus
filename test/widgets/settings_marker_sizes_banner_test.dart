import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/marker_sizes_sync.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/widgets/settings_tab.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../library_rows/generated_strategies.dart';

import '../library_store/unit_harness.dart'
    show closeStoreLibraries, storedStrategies, useStoreLibrary;

class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

class _OpenLocalStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'local-strategy',
        strategyName: 'Local Strategy',
        source: StrategySource.local,
        storageDirectory: null,
        isOpen: true,
      );
}

class _OpenCloudStrategy extends StrategyProvider {
  @override
  StrategyState build() => const StrategyState(
        strategyId: 'cloud-strategy',
        strategyName: 'Cloud Strategy',
        source: StrategySource.cloud,
        storageDirectory: null,
        isOpen: true,
      );
}

const MarkerSizes _defaults =
    (agentSize: Settings.agentSize, abilitySize: Settings.abilitySize);
const MarkerSizes _larger =
    (agentSize: Settings.agentSize + 6, abilitySize: Settings.abilitySize);

final _applyButton = find.text('Apply to all pages').hitTestable();

Future<StreamController<Map<String, MarkerSizes>>> _openSettings(
  WidgetTester tester, {
  required bool storeOwned,
  bool canChangeEveryPage = true,
  bool local = false,
  Map<String, MarkerSizes> stored = const {},
}) async {
  tester.view.physicalSize = const Size(1440, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  tester.platformDispatcher.textScaleFactorTestValue = 0.5;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final pages = StreamController<Map<String, MarkerSizes>>.broadcast();
  addTearDown(pages.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(_SignedOut.new),
        if (local)
          strategyProvider.overrideWith(_OpenLocalStrategy.new)
        else ...[
          strategyProvider.overrideWith(_OpenCloudStrategy.new),
          currentStrategyCapabilitiesProvider.overrideWithValue(
            StrategyCapabilities.fromCloudRole(
              canChangeEveryPage ? 'owner' : 'viewer',
            ),
          ),
        ],
        storePageSizesProvider.overrideWith(
          (ref) async* {
            yield stored;
            yield* pages.stream;
          },
        ),
      ],
      child: const ShadApp(home: Scaffold(body: SettingsTab())),
    ),
  );
  final container =
      ProviderScope.containerOf(tester.element(find.byType(SettingsTab)));
  if (storeOwned) {
    container.read(strategySaveStateProvider.notifier).beginStoreOwned();
  }
  await tester.pumpAndSettle();
  return pages;
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    registerIcarusAdapters(Hive);
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-marker-banner-');
    Hive.init(tempDir.path);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();
    await useStoreLibrary();
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  testWidgets(
      'in a store-owned editor, Apply to all pages shows when a page the store '
      'holds has other marker sizes than the page on screen', (tester) async {
    await _openSettings(tester, storeOwned: true, stored: {'p2': _larger});
    expect(_applyButton, findsOneWidget);
  });

  testWidgets('a viewer never sees it', (tester) async {
    await _openSettings(
      tester,
      storeOwned: true,
      canChangeEveryPage: false,
      stored: {'p2': _larger},
    );
    expect(_applyButton, findsNothing);
  });

  testWidgets(
      'it follows the store: it appears when another page\'s sizes change '
      'and goes once every page has the same sizes again', (tester) async {
    final pages = await _openSettings(
      tester,
      storeOwned: true,
      stored: {'p2': _defaults},
    );
    expect(_applyButton, findsNothing);

    pages.add({'p2': _larger});
    await tester.pumpAndSettle();
    expect(_applyButton, findsOneWidget);

    pages.add({'p2': _defaults});
    await tester.pumpAndSettle();
    expect(_applyButton, findsNothing);
  });

  testWidgets(
      'a page whose settings the store has not loaded does not show it on its '
      'own', (tester) async {
    await _openSettings(tester, storeOwned: true);
    expect(_applyButton, findsNothing);
  });

  testWidgets(
      'a local strategy with two pages at different sizes still shows it, '
      'through the real capabilities, which give every local strategy the '
      'every-page gate', (tester) async {
    final base = StrategyMigrator.migrateToCurrentVersion(
      generatedStrategy(Optionals.unset),
    );
    final [first, second, ...rest] = base.pages;
    await tester.runAsync(() => storedStrategies.put(
          'local-strategy',
          base.copyWith(
            id: 'local-strategy',
            pages: [
              first,
              second.copyWith(
                settings: second.settings
                    .copyWith(agentSize: first.settings.agentSize + 6),
              ),
              ...rest,
            ],
          ),
        ));
    await _openSettings(tester, storeOwned: false, local: true);
    expect(_applyButton, findsOneWidget);
  });

  testWidgets(
      'a cloud strategy on the old path has no button, as on main, whatever '
      'the store holds', (tester) async {
    await _openSettings(tester, storeOwned: false, stored: {'p2': _larger});
    expect(_applyButton, findsNothing);
  });
}
