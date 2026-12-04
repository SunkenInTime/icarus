import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:icarus/const/settings.dart';
import 'library_store/unit_harness.dart'
    show
        closeStoreLibraries,
        reloadStoreLibrary,
        storedStrategies,
        useStoreLibrary;
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'opens_now_support.dart';

/// Where the platform policy hides the on-device library, nothing may read
/// or rewrite it: its records wait, untouched, for local access to return.
void main() {
  late Directory tempDir;

  setUpAll(() => registerIcarusAdapters(Hive));

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-local-policy-');
    Hive.init(tempDir.path);
    await useStoreLibrary();
    final local = _localStrategy();
    await storedStrategies.put(local.id, local);
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<List<int>> storedBytes() async {
    await reloadStoreLibrary();
    return (BinaryWriterImpl(Hive)..write(storedStrategies.get('old-plan')))
        .toBytes();
  }

  group('strategy provider on the web beta', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer(
        overrides: [
          platformPolicyProvider.overrideWithValue(PlatformPolicy.webBeta),
        ],
      );
    });

    tearDown(() => container.dispose());

    test('refuses to open a local strategy and leaves it untouched', () async {
      final before = await storedBytes();

      await expectLater(
        container.read(strategyProvider.notifier).loadFromHive('old-plan'),
        throwsStateError,
      );

      expect(container.read(strategyProvider).strategyId, isNull);
      expect(await storedBytes(), before);
    });

    test('refuses to save a local strategy', () async {
      final before = await storedBytes();

      await expectLater(
        container.read(strategyProvider.notifier).saveToHive('old-plan'),
        throwsStateError,
      );

      expect(await storedBytes(), before);
    });
  });
}

StrategyData _localStrategy() {
  return StrategyData(
    id: 'old-plan',
    name: 'Old Plan',
    mapData: MapValue.ascent,
    versionNumber: Settings.versionNumber,
    lastEdited: DateTime.utc(2025, 1, 1),
    folderID: null,
    pages: [
      StrategyPage(
        id: 'page-1',
        sortIndex: 0,
        name: 'Page 1',
        drawingData: const [],
        agentData: const [],
        abilityData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        isAttack: true,
        settings: StrategySettings(),
      ),
    ],
  );
}
