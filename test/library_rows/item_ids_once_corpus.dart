import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart';
import 'package:icarus/migrations/item_ids_once_migration.dart';
import 'package:icarus/page_transition/transition_planner.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/local_on_ops.dart';
import 'package:icarus/strategy/strategy_models.dart';

import 'library_sources.dart';
import 'round_trip.dart';

Map<String, PlacedWidget> _placedOn(StrategyPage page) => {
      for (final item in <PlacedWidget>[
        ...page.agentData,
        ...page.abilityData,
        ...page.textData,
        ...page.imageData,
        ...page.utilityData,
      ])
        item.id: item,
    };

List<String> _transition(StrategyPage from, StrategyPage to) => [
      for (final entry
          in TransitionPlanner.diff(_placedOn(from), _placedOn(to)))
        '${entry.kind.name} ${entry.from?.runtimeType} '
            '${entry.from?.position} > ${entry.to?.position}',
    ]..sort();

List<String> _shapes(StrategyPage page) => [
      for (final item in _placedOn(page).values)
        '${item.runtimeType} ${item.position}',
      for (final drawing in page.drawingData) '${drawing.runtimeType}',
    ];

int _rootsHeldTwice(StrategyPage page) {
  final roots = <String>{};
  return _ids(page).where((id) => !roots.add(pageCopyRoot(id))).length;
}

List<String> _ids(StrategyPage page) =>
    [for (final item in pageItemsOf(page)) item.id];

List<String> _lineupIds(StrategyPage page) => [
      for (final origin in page.lineUpOrigins) origin.id,
      for (final landing in page.lineUpLandings) landing.id,
      for (final link in page.lineUpLinks) link.id,
    ];

List<String> _problems(StrategyData before, StrategyData after) {
  final problems = <String>[];
  if (repeatsAnItemId(after)) problems.add('an id is still repeated');
  final again = ItemIdsOnceMigration.migrate(after);
  for (var index = 0; index < before.pages.length; index++) {
    final was = before.pages[index];
    final now = after.pages[index];
    final page = 'page ${index + 1}';
    if (now.id != was.id) problems.add('$page changed places');
    if (_shapes(now).join('|') != _shapes(was).join('|')) {
      problems.add('$page holds other items');
    }
    if (_rootsHeldTwice(now) > 0) problems.add('$page holds a root twice');
    if (_lineupIds(now).map(pageCopyRoot).join('|') !=
        _lineupIds(was).map(pageCopyRoot).join('|')) {
      problems.add('$page holds other lineups');
    }
    if ([for (final image in now.imageData) image.pictureId].join('|') !=
        [for (final image in was.imageData) image.pictureId].join('|')) {
      problems.add('$page shows other pictures');
    }
    final origins = {for (final origin in now.lineUpOrigins) origin.id};
    final landings = {for (final landing in now.lineUpLandings) landing.id};
    final wasOrigins = {for (final origin in was.lineUpOrigins) origin.id};
    final wasLandings = {for (final landing in was.lineUpLandings) landing.id};
    for (final (at, link) in now.lineUpLinks.indexed) {
      final old = was.lineUpLinks[at];
      if (origins.contains(link.originId) !=
              wasOrigins.contains(old.originId) ||
          landings.contains(link.landingId) !=
              wasLandings.contains(old.landingId)) {
        problems.add('$page has a lineup that lost an end');
      }
    }
    if (_ids(again.pages[index]).join('|') != _ids(now).join('|')) {
      problems.add('$page is renamed again by a second run');
    }
  }
  final inOrder = [...before.pages]
    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
  final nowById = {for (final page in after.pages) page.id: page};
  for (var index = 1; index < inOrder.length; index++) {
    final from = inOrder[index - 1];
    final to = inOrder[index];
    if (_transition(nowById[from.id]!, nowById[to.id]!).join('|') !=
        _transition(from, to).join('|')) {
      problems.add('pages $index to ${index + 1} animate otherwise');
    }
  }
  if (roundTrip(before) is RoundTripSame &&
      roundTrip(after) is! RoundTripSame) {
    problems.add('no longer converts to rows and back the same');
  }
  return problems;
}

void idsOnceInTheCorpus(String corpusVariable, String? corpus) {
  test(
    'every strategy in the corpus has its ids made one of a kind and is '
    'otherwise what it was',
    skip: corpus == null ? '$corpusVariable is not set' : false,
    () async {
      final strategies = <StrategyData>[];
      final root = Directory(corpus!);
      for (final store in hiveStoresUnder(root)) {
        strategies.addAll((await loadHiveStore(store)).strategies);
      }
      final files = icaFilesUnder(root);
      if (files.isNotEmpty) strategies.addAll(await importIcaFiles(files));

      var repeated = 0;
      var besideTheirRoot = 0;
      var renamed = 0;
      var items = 0;
      final problems = <String>[];
      for (final (ordinal, before) in strategies.indexed) {
        final after = ItemIdsOnceMigration.migrate(before);
        final had = repeatsAnItemId(before);
        if (had) repeated++;
        for (var index = 0; index < before.pages.length; index++) {
          final was = [
            ..._ids(before.pages[index]),
            ..._lineupIds(before.pages[index])
          ];
          final now = [
            ..._ids(after.pages[index]),
            ..._lineupIds(after.pages[index])
          ];
          items += was.length;
          for (var at = 0; at < was.length; at++) {
            if (was[at] != now[at]) renamed++;
          }
        }
        if (before.pages.any((page) => _rootsHeldTwice(page) > 0)) {
          besideTheirRoot++;
        }
        for (final problem in _problems(before, after)) {
          problems.add(
              'strategy $ordinal (${before.pages.length} pages): $problem');
        }
      }
      // ignore: avoid_print
      print('strategies: ${strategies.length}, with a repeated id: $repeated, '
          'with a copy beside its original: $besideTheirRoot, '
          'items and lineup parts: $items, renamed: $renamed, '
          'problems: ${problems.isEmpty ? 'none' : problems.take(12).toList()}');
      expect(strategies, isNotEmpty);
      expect(problems, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
