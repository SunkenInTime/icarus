import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'opens_now_support.dart';
import 'library_store/unit_harness.dart';

// The provider's initial state carries this id, so a strategy stored under it
// can be activated without going through the file-backed load path.
const _strategyId = 'testID';

StrategyPage _page(
  String id,
  int index, {
  required bool isAttack,
  bool withAgent = true,
}) {
  return StrategyPage(
    id: id,
    sortIndex: index,
    name: 'Page ${index + 1}',
    isAutoNamed: true,
    drawingData: const [],
    agentData: [
      if (withAgent)
        PlacedAgent(
          id: '$id-agent',
          type: AgentType.sova,
          position: Offset(10.0 * (index + 1), 20),
        ),
    ],
    abilityData: const [],
    textData: const [],
    imageData: const [],
    utilityData: const [],
    isAttack: isAttack,
    settings: StrategySettings(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() async {
    await openUnitHive();
    const box = storedStrategies;
    await box.put(
      _strategyId,
      StrategyData(
        id: _strategyId,
        name: 'Mixed',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: null,
        pages: [
          // Activating a page first flushes the (empty) editor state into the
          // page that was active before, which defaults to the first page.
          _page('p1', 0, isAttack: false, withAgent: false),
          _page('p2', 1, isAttack: false),
          _page('p3', 2, isAttack: true),
        ],
      ),
    );

    container = ProviderContainer(overrides: [signedOut]);
    final notifier = container.read(strategyProvider.notifier);
    await notifier.loadFromHive(_strategyId);
    await notifier.setActivePage('p2');
  });

  tearDown(() async {
    container.dispose();
    await closeUnitHive();
  });

  Future<List<StrategyPage>> storedPages() async {
    final pages = [
      ...(await savedStrategy(_strategyId)).pages,
    ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    return pages;
  }

  test('switching side on all pages unifies a mixed strategy', () async {
    expect(container.read(mapProvider).isAttack, isFalse);
    expect(container.read(pagesMixSidesProvider), isTrue);

    await container.read(strategyProvider.notifier).switchSide(allPages: true);

    expect(container.read(mapProvider).isAttack, isTrue);
    await editsLanded(container);
    expect(
      (await storedPages()).map((p) => p.isAttack),
      everyElement(isTrue),
      reason: 'a side switch is saved as it is made',
    );
    expect(container.read(pagesMixSidesProvider), isFalse);

    final notifier = container.read(strategyProvider.notifier);
    await notifier.forceSaveNow(_strategyId);
    var pages = (await storedPages());
    expect(pages.map((p) => p.isAttack), everyElement(isTrue));
    expect(
      pages.skip(1).map((p) => p.agentData.single.position).toList(),
      [const Offset(20, 20), const Offset(30, 20)],
      reason: 'side is a view choice; canonical placements must not move',
    );

    await notifier.switchSide(allPages: true);
    expect(container.read(mapProvider).isAttack, isFalse);
    await editsLanded(container);
    pages = (await storedPages());
    expect(pages.map((p) => p.isAttack), everyElement(isFalse));
  });

  test('switching side on this page leaves the other pages alone', () async {
    await container.read(strategyProvider.notifier).switchSide(allPages: false);

    expect(container.read(mapProvider).isAttack, isTrue);
    await editsLanded(container);
    expect(
      (await storedPages()).map((p) => p.isAttack).toList(),
      [false, true, true],
    );
  });
}
