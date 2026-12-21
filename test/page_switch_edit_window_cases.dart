import 'package:flutter/material.dart' show Colors;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    hide PageTransitionState;
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus_library/icarus_library.dart'
    show MemoryEngine, MemoryStorage;

import 'library_rows/generated_strategies.dart';
import 'library_store/gated_engine.dart';
import 'library_store/hive_scratch.dart' show openStoreOn;
import 'library_store/unit_harness.dart';
import 'opens_now_support.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

enum _Library { store }

enum _When { beforeTheSwitch, whileTheLeftPageIsWritten, afterTheSwitch }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  setUpAll(() {
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOut.new)],
    );
    appProviderContainer = container;
  });
  tearDown(() async {
    await editsLanded(container);
    await container.read(strategyProvider.notifier).clearCurrentStrategy();
    LocalLibrary.source = const NoLocalLibrary();
    await closeUnitHive();
  });

  StrategyProvider editor() => container.read(strategyProvider.notifier);
  StrategyPageSessionNotifier session() =>
      container.read(strategyPageSessionProvider.notifier);

  StrategyData written() => generatedStrategy(Optionals.set).copyWith(
        id: 'window',
        pages: [
          for (final index in [0, 1, 2])
            generatedPage(
              id: 'window-p$index',
              sortIndex: index,
              optionals: Optionals.set,
              isAttack: true,
              itemPrefix: 'window-p$index',
            ),
        ],
      );

  final strategy = written();
  final other = generatedStrategy(Optionals.set).copyWith(
    id: 'other',
    pages: [
      generatedPage(
        id: 'other-p0',
        sortIndex: 0,
        optionals: Optionals.set,
        isAttack: true,
        itemPrefix: 'other-p0',
      ),
    ],
  );
  final left = strategy.pages[0].id;
  final target = strategy.pages[1].id;

  Future<StrategyData> stored() => savedStrategy(strategy.id);
  Future<StrategyPage> storedPage(String id) async =>
      (await stored()).pages.firstWhere((page) => page.id == id);

  Future<CommitGate> open(_Library library) async {
    await openUnitHive();
    final gate = CommitGate();
    final store =
        await openStoreOn(GatedEngine(MemoryEngine(MemoryStorage()), gate));
    await migrateLibraryIntoStore(
      store,
      strategies: [written(), other],
      folders: const [],
    );
    LocalLibrary.source =
        switch (await StoreLibrary.load(store, lost: (_) {})) {
      StoreLibraryLoaded(:final library) => LibraryInStore(library),
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    await readEveryStrategy();
    expect(await editor().loadFromHive(strategy.id), isTrue);
    return gate;
  }

  Future<void> switchCallingWhileThePageLeftIsWritten(
    _Library library,
    CommitGate gate,
    String to,
    void Function() during,
  ) async {
    final commitsBefore = gate.commits;
    gate.hold();
    container.read(agentProvider.notifier).addAgent(
          PlacedAgent(
            type: AgentType.sova,
            position: const Offset(500, 500),
            id: 'written-by-the-switch',
          ),
        );
    final switching = session().setActivePage(to);
    while (gate.commits == commitsBefore) {
      await Future<void>.delayed(Duration.zero);
    }
    during();
    gate.release();
    await switching;
  }

  void addEdit() => container.read(agentProvider.notifier).addAgent(
        PlacedAgent(
          type: AgentType.jett,
          position: const Offset(300, 300),
          id: 'the-edit',
        ),
      );

  Future<List<String>> pagesHoldingTheEdit() async => [
        for (final page in (await stored()).pages)
          if (page.agentData.any((agent) => agent.id == 'the-edit')) page.id,
      ];

  for (final library in _Library.values) {
    for (final when in _When.values) {
      final belongsTo = when == _When.afterTheSwitch
          ? 'the page switched to'
          : 'the page left';
      test(
          'on ${library.name}, an edit made ${when.name} ends on $belongsTo, '
          'and only there', () async {
        final gate = await open(library);
        if (when == _When.beforeTheSwitch) addEdit();

        switch (when) {
          case _When.whileTheLeftPageIsWritten:
            await switchCallingWhileThePageLeftIsWritten(
                library, gate, target, addEdit);
          case _When.beforeTheSwitch || _When.afterTheSwitch:
            await session().setActivePage(target);
        }

        if (when == _When.afterTheSwitch) addEdit();
        await editor().forceSaveNow(strategy.id);

        expect(
          await pagesHoldingTheEdit(),
          [when == _When.afterTheSwitch ? target : left],
        );
      });
    }

    test(
        'on ${library.name}, a stroke held across a switch ends on the page '
        'left as drawn when the switch last looked, and the rest of the '
        'gesture draws nothing', () async {
      final gate = await open(library);
      final coordinates = CoordinateSystem.instance;
      final drawings = container.read(drawingProvider.notifier);
      final leftBefore = (await storedPage(left)).drawingData.length;
      final targetBefore = (await storedPage(target)).drawingData.length;
      drawings.startFreeDrawing(
        const Offset(400, 400),
        coordinates,
        Colors.red,
        4,
        false,
        false,
        false,
        TraversalSpeedProfile.running,
      );
      drawings.updateFreeDrawing(const Offset(420, 410), coordinates);
      List<Offset>? finishedAtTheLastCheck;
      final finishing = container.listen(
        drawingProvider.select((drawing) => drawing.elements),
        (_, elements) {
          if (finishedAtTheLastCheck != null ||
              elements.length != leftBefore + 1) {
            return;
          }
          if (elements.last case final FreeDrawing stroke) {
            finishedAtTheLastCheck = [...stroke.listOfPoints];
          }
        },
      );
      addTearDown(finishing.close);

      await switchCallingWhileThePageLeftIsWritten(
        library,
        gate,
        target,
        () => drawings.updateFreeDrawing(const Offset(440, 420), coordinates),
      );

      expect(finishedAtTheLastCheck, isNotNull);
      expect(container.read(drawingProvider).currentElement, isNull);
      drawings.updateFreeDrawing(const Offset(460, 430), coordinates);
      expect(container.read(drawingProvider).currentElement, isNull);
      drawings.finishFreeDrawing(const Offset(480, 440), coordinates);
      await editor().forceSaveNow(strategy.id);

      final leftAfter = (await storedPage(left)).drawingData;
      expect(leftAfter, hasLength(leftBefore + 1));
      expect(
        (leftAfter.last as FreeDrawing).listOfPoints,
        finishedAtTheLastCheck,
      );
      expect((await storedPage(target)).drawingData, hasLength(targetBefore));
      expect(container.read(drawingProvider).elements, hasLength(targetBefore));
    });

    test(
        'on ${library.name}, a save writes the page on screen and the map it '
        'is drawn on', () async {
      await open(library);
      final mapBefore = (await stored()).mapData;
      final map = MapValue.values.firstWhere((map) => map != mapBefore);
      addEdit();
      container.read(mapProvider.notifier).updateMap(map);

      await editor().forceSaveNow(strategy.id);

      expect(await pagesHoldingTheEdit(), [left]);
      expect((await stored()).mapData, map);
    });

    test(
        'on ${library.name}, a save still writing when the player closes '
        'the strategy leaves what is open now marked as it was', () async {
      final gate = await open(library);
      addEdit();
      final commitsBefore = gate.commits;
      gate.hold();
      final saving = editor().forceSaveNow(strategy.id);
      while (gate.commits == commitsBefore) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(await editor().clearCurrentStrategy(), isTrue);
      final saveState = container.read(strategySaveStateProvider.notifier);
      saveState.setPendingCloudSync(true);
      saveState.setCloudSyncError('waiting on the other strategy');
      final before = container.read(strategySaveStateProvider);

      gate.release();
      await saving;

      expect(await pagesHoldingTheEdit(), [left]);
      final after = container.read(strategySaveStateProvider);
      expect(after.hasPendingCloudSync, before.hasPendingCloudSync);
      expect(after.cloudSyncError, before.cloudSyncError);
      expect(after.lastPersistedAt, before.lastPersistedAt);
    });

    test(
        'on the store, a second write of the page left that fails once is '
        'tried again, so the edit ends on the page left and the switch goes '
        'on', () async {
      final gate = await open(library);
      final commitsBefore = gate.commits;
      gate.hold();
      container.read(agentProvider.notifier).addAgent(
            PlacedAgent(
              type: AgentType.sova,
              position: const Offset(500, 500),
              id: 'written-by-the-switch',
            ),
          );
      final switching = session().setActivePage(target);
      while (gate.commits == commitsBefore) {
        await Future<void>.delayed(Duration.zero);
      }
      addEdit();
      await gate.releaseOne();
      while (gate.commits == commitsBefore + 1) {
        await Future<void>.delayed(Duration.zero);
      }
      gate.failNext = true;
      gate.release();
      await switching;

      expect(
        container.read(strategyPageSessionProvider).activePageId,
        target,
      );
      expect(await pagesHoldingTheEdit(), [left]);
      expect(
        container.read(agentProvider).map((agent) => agent.id),
        isNot(contains('the-edit')),
      );
    });
  }
}
