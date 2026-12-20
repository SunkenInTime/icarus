import 'dart:convert';

import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:uuid/uuid.dart';

class ItemIdsOnceMigration {
  static StrategyData migrate(StrategyData strategy) {
    final items = _ItemIds(_copiesBesideTheirRoot(strategy.pages));
    final lineups = LineupIdsSeen();
    final inOrder = [...strategy.pages]
      ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
    final migrated = {
      for (final page in inOrder) page.id: _page(page, items, lineups),
    };
    if (strategy.pages.every((page) => identical(migrated[page.id], page))) {
      return strategy;
    }
    return strategy.copyWith(
      pages: [for (final page in strategy.pages) migrated[page.id]!],
    );
  }

  static Set<String> _copiesBesideTheirRoot(List<StrategyPage> pages) {
    final beside = <String>{};
    for (final page in pages) {
      final byRoot = <String, Set<String>>{};
      for (final id in [
        for (final agent in page.agentData) agent.id,
        for (final ability in page.abilityData) ability.id,
        for (final drawing in page.drawingData) drawing.id,
        for (final text in page.textData) text.id,
        for (final image in page.imageData) image.id,
        for (final utility in page.utilityData) utility.id,
      ]) {
        (byRoot[pageCopyRoot(id)] ??= {}).add(id);
      }
      for (final MapEntry(key: root, value: ids) in byRoot.entries) {
        if (ids.length > 1) beside.addAll(ids.where((id) => id != root));
      }
    }
    return beside;
  }

  static StrategyPage _page(
    StrategyPage page,
    _ItemIds items,
    LineupIdsSeen lineups,
  ) {
    var changed = false;
    T once<T>(T item, String id, T Function(String id) withId) {
      final renamed = items.renamed(id);
      if (renamed == null) return item;
      changed = true;
      return withId(renamed);
    }

    final agents = [
      for (final agent in page.agentData)
        once<PlacedAgentNode>(
          agent,
          agent.id,
          (id) => switch (agent) {
            PlacedAgent() => agent.copyWith(id: id),
            PlacedViewConeAgent() => agent.copyWith(id: id),
            PlacedCircleAgent() => agent.copyWith(id: id),
          },
        ),
    ];
    final abilities = [
      for (final ability in page.abilityData)
        once(ability, ability.id, (id) => ability.copyWith(id: id)),
    ];
    final drawings = [
      for (final drawing in page.drawingData)
        once(drawing, drawing.id, (id) => _drawingAs(drawing, id)),
    ];
    final texts = [
      for (final text in page.textData)
        once(text, text.id, (id) => text.copyWith(id: id, text: text.text)),
    ];
    final images = [
      for (final image in page.imageData)
        once(
          image,
          image.id,
          (id) => image.copyWith(id: id, assetId: image.pictureId),
        ),
    ];
    final utilities = [
      for (final utility in page.utilityData)
        once(utility, utility.id, (id) => utility.copyWith(id: id)),
    ];

    final graph = page.lineUpGraph;
    final lineupIds = lineups.renamedOn(graph);
    if (!changed && lineupIds.isEmpty) return page;
    String now(String id) => lineupIds[id] ?? id;
    return page.copyWith(
      agentData: agents,
      abilityData: abilities,
      drawingData: drawings,
      textData: texts,
      imageData: images,
      utilityData: utilities,
      lineUpGraph: lineupIds.isEmpty
          ? graph
          : LineUpGraph(
              origins: [
                for (final origin in graph.origins)
                  if (lineupIds[origin.id] case final id?)
                    origin.copyWith(
                      id: id,
                      agent: origin.agent.lineUpID == null
                          ? origin.agent
                          : origin.agent.copyWith(lineUpID: id),
                    )
                  else
                    origin,
              ],
              landings: [
                for (final landing in graph.landings)
                  if (lineupIds[landing.id] case final id?)
                    landing.copyWith(
                      id: id,
                      ability: landing.ability.lineUpID == null
                          ? landing.ability
                          : landing.ability.copyWith(lineUpID: id),
                    )
                  else
                    landing,
              ],
              links: [
                for (final link in graph.links)
                  link.copyWith(
                    id: now(link.id),
                    originId: now(link.originId),
                    landingId: now(link.landingId),
                  ),
              ],
            ),
    );
  }

  static DrawingElement _drawingAs(DrawingElement drawing, String id) =>
      DrawingProvider.elementFromJson({
        ...jsonDecode(jsonEncode(DrawingProvider.elementToJson(drawing)))
            as Map<String, dynamic>,
        'id': id,
      });
}

final class _ItemIds {
  _ItemIds(this._besideTheirRoot);

  final Set<String> _besideTheirRoot;
  final _seen = <String>{};
  final _rootOfItsOwn = <String, String>{};

  String? renamed(String id) {
    final first = _seen.add(id);
    if (first && !_besideTheirRoot.contains(id)) return null;
    final now = first
        ? (_rootOfItsOwn[id] = const Uuid().v4())
        : newStorableCopyId(_rootOfItsOwn[id] ?? id);
    _seen.add(now);
    return now;
  }
}

final class LineupIdsSeen {
  final _origins = <String>{};
  final _landings = <String>{};
  final _links = <String>{};

  bool holdsOneOf(LineUpGraph graph) =>
      graph.origins.any((origin) => _origins.contains(origin.id)) ||
      graph.landings.any((landing) => _landings.contains(landing.id)) ||
      graph.links.any((link) => _links.contains(link.id));

  Map<String, String> renamedOn(LineUpGraph graph) {
    final renamed = {
      for (final id in {
        for (final origin in graph.origins)
          if (_origins.contains(origin.id)) origin.id,
        for (final landing in graph.landings)
          if (_landings.contains(landing.id)) landing.id,
        for (final link in graph.links)
          if (_links.contains(link.id)) link.id,
      })
        id: newStorableCopyId(id),
    };
    String now(String id) => renamed[id] ?? id;
    _origins.addAll([for (final origin in graph.origins) now(origin.id)]);
    _landings.addAll([for (final landing in graph.landings) now(landing.id)]);
    _links.addAll([for (final link in graph.links) now(link.id)]);
    return renamed;
  }
}
