
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/strategy_models.dart';

import 'library_rows/generated_strategies.dart';

String mainsSideLabel(StrategyData strategy) {
  final pages = strategy.pages;
  if (pages.isEmpty) return 'Unknown';
  final first = pages.first.isAttack;
  if (pages.any((page) => page.isAttack != first)) return 'Mixed';
  return first ? 'Attack' : 'Defend';
}

List<AgentType> mainsTileAgents(StrategyData strategy) {
  final result = <AgentType>{};
  for (final page in strategy.pages) {
    for (final agent in page.agentData) {
      result.add(agent.type);
    }
    for (final origin in page.lineUpOrigins) {
      result.add(origin.agent.type);
    }
  }
  return result.toList();
}

String sideLabel(LocalSides sides) => switch (sides) {
      LocalSides.attack => 'Attack',
      LocalSides.defend => 'Defend',
      LocalSides.mixed => 'Mixed',
      LocalSides.unknown => 'Unknown',
    };

List<StrategyData> varied() {
  final full = generatedStrategy(Optionals.set);
  final bare = generatedStrategy(Optionals.unset);
  return [
    full,
    bare.copyWith(id: 'bare'),
    full.copyWith(id: 'no-pages', pages: const []),
    full.copyWith(
      id: 'attack-only',
      pages: [for (final page in full.pages) page.copyWith(isAttack: true)],
    ),
    full.copyWith(
      id: 'defend-only',
      pages: [for (final page in full.pages) page.copyWith(isAttack: false)],
    ),
    full.copyWith(
      id: 'mixed',
      pages: [
        for (final (index, page) in full.pages.indexed)
          page.copyWith(isAttack: index.isEven),
      ],
    ),
  ];
}

void main() {
  test('a summary shows what main derived from the strategy for each screen',
      () {
    final strategies = varied();
    expect(strategies.map(mainsSideLabel).toSet(),
        {'Attack', 'Defend', 'Mixed', 'Unknown'});
    for (final strategy in strategies) {
      final summary = LocalStrategySummary.fromHive(strategy);
      expect(summary.id, strategy.id);
      expect(summary.name, strategy.name);
      expect(summary.mapData, strategy.mapData);
      expect(summary.folderId, strategy.folderID);
      expect(summary.createdAt, strategy.createdAt);
      expect(summary.lastEdited, strategy.lastEdited);
      expect(sideLabel(summary.sides), mainsSideLabel(strategy),
          reason: strategy.id);
      expect(summary.opensOnAttack,
          strategy.pages.isEmpty || strategy.pages.first.isAttack,
          reason: strategy.id);
      expect(summary.agentTypes, mainsTileAgents(strategy),
          reason: strategy.id);
    }
  });
}
