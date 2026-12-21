import 'dart:async';

import 'package:flutter/material.dart' show Colors;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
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
import 'package:icarus/providers/transition_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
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

enum _Leaving { opensAnotherStrategy, closesTheStrategy }

enum _When {
  beforeTheSwitch,
  whileTheLeftPageIsWritten,
  afterTheTargetIsRead,
  afterTheSwitch,
}

final class _WritesOfTheStrategy {
  _WritesOfTheStrategy(this.library, this.gate, String strategyId)
      : _commitsBefore = gate.commits;

  final _Library library;
  final CommitGate gate;
  final int _commitsBefore;

  Future<int> stop() async {
    await Future<void>.delayed(Duration.zero);
    return gate.commits - _commitsBefore;
  }
}

void main() {
  setUp(oldLocalEditorOnly);
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  setUpAll(() {
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOut.new)],
    );
    appProviderContainer = container;
  });
  tearDown(() async {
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

  StrategyData stored() => const LocalLibrary().storedStrategy(strategy.id)!;
  StrategyPage storedPage(String id) =>
      stored().pages.firstWhere((page) => page.id == id);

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

  List<String> pagesHoldingTheEdit() => [
        for (final page in stored().pages)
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
        final writes = _WritesOfTheStrategy(library, gate, strategy.id);

        switch (when) {
          case _When.whileTheLeftPageIsWritten:
            await switchCallingWhileThePageLeftIsWritten(
                library, gate, target, addEdit);
          case _When.afterTheTargetIsRead:
            var preparing = 0;
            final reading = container.listen(transitionProvider, (_, now) {
              if (now.phase != PageTransitionPhase.preparing) return;
              if (++preparing == 2) addEdit();
            });
            await session().setActivePageAnimated(
              target,
              direction: PageTransitionDirection.forward,
            );
            reading.close();
          case _When.beforeTheSwitch || _When.afterTheSwitch:
            await session().setActivePage(target);
        }

        final inTheWindow = when == _When.whileTheLeftPageIsWritten ||
            when == _When.afterTheTargetIsRead;
        expect(
          await writes.stop(),
          inTheWindow ? 2 : 1,
          reason: 'the page left is written once, and once more for an edit '
              'made while it was written',
        );

        if (when == _When.afterTheSwitch) addEdit();
        await editor().saveToHive(strategy.id);

        expect(
          pagesHoldingTheEdit(),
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
      final leftBefore = storedPage(left).drawingData.length;
      final targetBefore = storedPage(target).drawingData.length;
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
      final writes = _WritesOfTheStrategy(library, gate, strategy.id);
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

      expect(await writes.stop(), 2);
      expect(finishedAtTheLastCheck, isNotNull);
      expect(container.read(drawingProvider).currentElement, isNull);
      drawings.updateFreeDrawing(const Offset(460, 430), coordinates);
      expect(container.read(drawingProvider).currentElement, isNull);
      drawings.finishFreeDrawing(const Offset(480, 440), coordinates);
      await editor().saveToHive(strategy.id);

      expect(storedPage(left).drawingData, hasLength(leftBefore + 1));
      expect(
        (storedPage(left).drawingData.last as FreeDrawing).listOfPoints,
        finishedAtTheLastCheck,
      );
      expect(storedPage(target).drawingData, hasLength(targetBefore));
      expect(container.read(drawingProvider).elements, hasLength(targetBefore));
    });

    test(
        'on ${library.name}, switching sides on every page after the page '
        'switched to was read shows the new side on it', () async {
      await open(library);
      final wasAttack = storedPage(target).isAttack;
      var preparing = 0;
      final reading = container.listen(transitionProvider, (_, now) {
        if (now.phase != PageTransitionPhase.preparing) return;
        if (++preparing == 2) {
          unawaited(editor().switchSide(allPages: true));
        }
      });

      await session().setActivePageAnimated(
        target,
        direction: PageTransitionDirection.forward,
      );
      reading.close();
      await editor().saveToHive(strategy.id);

      expect(container.read(mapProvider).isAttack, !wasAttack);
      expect(storedPage(target).isAttack, !wasAttack);
      expect(storedPage(left).isAttack, !wasAttack);
    });

    test(
        'on ${library.name}, a save writes the strategy once, with the page '
        'on screen and the map it is drawn on', () async {
      final gate = await open(library);
      final mapBefore = stored().mapData;
      final map = MapValue.values.firstWhere((map) => map != mapBefore);
      addEdit();
      container.read(mapProvider.notifier).updateMap(map);
      final writes = _WritesOfTheStrategy(library, gate, strategy.id);

      await editor().saveToHive(strategy.id);

      expect(await writes.stop(), 1);
      expect(pagesHoldingTheEdit(), [left]);
      expect(stored().mapData, map);
      expect(container.read(strategyProvider).isSaved, isTrue);
    });

    for (final leaving in _Leaving.values) {
      test(
          'on ${library.name}, a save still writing when the player '
          '${leaving.name} leaves what is open now marked as it was', () async {
        final gate = await open(library);
        addEdit();
        final commitsBefore = gate.commits;
        gate.hold();
        final saving = editor().saveToHive(strategy.id);
        while (gate.commits == commitsBefore) {
          await Future<void>.delayed(Duration.zero);
        }
        switch (leaving) {
          case _Leaving.opensAnotherStrategy:
            expect(await editor().loadFromHive(other.id), isTrue);
          case _Leaving.closesTheStrategy:
            expect(await editor().clearCurrentStrategy(), isTrue);
        }
        final saveState = container.read(strategySaveStateProvider.notifier);
        saveState.setPendingCloudSync(true);
        saveState.setCloudSyncError('waiting on the other strategy');
        final before = container.read(strategySaveStateProvider);

        gate.release();
        await saving;

        expect(pagesHoldingTheEdit(), [left]);
        final after = container.read(strategySaveStateProvider);
        expect(after.hasPendingCloudSync, before.hasPendingCloudSync);
        expect(after.cloudSyncError, before.cloudSyncError);
        expect(after.lastPersistedAt, before.lastPersistedAt);
      });
    }

    test(
        'on the store, a second write of the page left that fails keeps the '
        'player on that page with the edit still on the canvas', () async {
      final gate = await open(library);
      final commitsBefore = gate.commits;
      gate.hold();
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

      expect(gate.commits, commitsBefore + 2);
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        left,
      );
      expect(
        container.read(agentProvider).map((agent) => agent.id),
        contains('the-edit'),
      );
    });

    test(
        'on ${library.name}, a switch overtaken by another after reading its '
        'page never puts that page on the canvas', () async {
      await open(library);
      final shown = <String>[];
      final watching = container.listen(canvasShowsProvider, (_, now) {
        if (now case ShowsPage(:final pageId)) shown.add(pageId);
      });
      Future<void>? overtaking;
      var preparing = 0;
      final reading = container.listen(transitionProvider, (_, now) {
        if (now.phase != PageTransitionPhase.preparing) return;
        if (++preparing == 2) {
          overtaking = session().setActivePage(strategy.pages[2].id);
        }
      });

      await session().setActivePageAnimated(
        target,
        direction: PageTransitionDirection.forward,
      );
      await overtaking;
      reading.close();
      watching.close();

      expect(shown, isNot(contains(target)));
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        strategy.pages[2].id,
      );
    });
  }
}
