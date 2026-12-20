import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart' show pageItemsOf;
import 'package:icarus/migrations/item_ids_once_migration.dart';
import 'package:icarus/page_transition/transition_planner.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_on_ops.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import 'unit_harness.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

StrategyData _copiedPages() =>
    generatedStrategy(Optionals.set)..folderID = null;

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
        '${entry.kind.name} '
            '${entry.from == null ? '-' : pageCopyRoot(entry.from!.id)} > '
            '${entry.to == null ? '-' : pageCopyRoot(entry.to!.id)}',
    ]..sort();

void main() {
  test(
      'a later copy of a repeated id gets an id of its own that carries the '
      'first one, and the first keeps its id', () {
    final before = _copiedPages();
    expect(repeatsAnItemId(before), isTrue);

    final after = ItemIdsOnceMigration.migrate(before);

    expect(repeatsAnItemId(after), isFalse);
    expect(
      [for (final item in pageItemsOf(after.pages.first)) item.id],
      [for (final item in pageItemsOf(before.pages.first)) item.id],
    );
    for (var page = 1; page < before.pages.length; page++) {
      final was = [for (final item in pageItemsOf(before.pages[page])) item.id];
      final now = [for (final item in pageItemsOf(after.pages[page])) item.id];
      expect([for (final id in now) pageCopyRoot(id)], was);
      expect(now, everyElement(isNot(isIn(was))));
    }
  });

  test('a strategy whose ids are already one of a kind comes back as it is',
      () {
    final once = ItemIdsOnceMigration.migrate(_copiedPages());
    expect(
        identical(
            ItemIdsOnceMigration.migrate(once).pages.first, once.pages.first),
        isTrue);
    expect(
      [
        for (final page in ItemIdsOnceMigration.migrate(once).pages)
          for (final item in pageItemsOf(page)) item.id,
      ],
      [
        for (final page in once.pages)
          for (final item in pageItemsOf(page)) item.id,
      ],
    );
  });

  test('a renamed picture still shows the file it showed', () {
    final generated = _copiedPages().pages.first;
    expect(generated.imageData, isNotEmpty);
    final first = generated.copyWith(
      imageData: [
        for (final image in generated.imageData)
          PlacedImage(
            position: image.position,
            id: image.id,
            aspectRatio: image.aspectRatio,
            scale: image.scale,
            fileExtension: image.fileExtension,
            sizeVersion: image.sizeVersion,
            tagColorValue: image.tagColorValue,
          ),
      ],
    );
    expect(first.imageData.map((image) => image.assetId), everyElement(isNull));
    final before = _copiedPages().copyWith(
      pages: [first, first.copyWith(id: 'page-again', sortIndex: 1)],
    );
    final after = ItemIdsOnceMigration.migrate(before);
    for (var page = 0; page < before.pages.length; page++) {
      expect(
        [for (final image in after.pages[page].imageData) image.pictureId],
        [for (final image in before.pages[page].imageData) image.pictureId],
      );
    }
    expect(
      after.pages.last.imageData.map((image) => image.id),
      everyElement(isNot(isIn([
        for (final image in before.pages.last.imageData) image.id,
      ]))),
    );
  });

  test(
      'a renamed lineup keeps its ends: every link points at an origin and '
      'a landing on its own page, and each spot names its lineup', () {
    final after = ItemIdsOnceMigration.migrate(_copiedPages());
    final ids = <String>{};
    for (final page in after.pages) {
      final graph = page.lineUpGraph;
      expect(graph.links, isNotEmpty);
      final origins = {for (final origin in graph.origins) origin.id};
      final landings = {for (final landing in graph.landings) landing.id};
      for (final link in graph.links) {
        expect(origins, contains(link.originId));
        expect(landings, contains(link.landingId));
      }
      for (final origin in graph.origins) {
        expect(origin.agent.lineUpID, anyOf(isNull, origin.id));
      }
      for (final landing in graph.landings) {
        expect(landing.ability.lineUpID, anyOf(isNull, landing.id));
      }
      for (final id in [
        for (final origin in origins) 'origin $origin',
        for (final landing in landings) 'landing $landing',
        for (final link in graph.links) 'link ${link.id}',
      ]) {
        expect(ids.add(id), isTrue, reason: '$id is on two pages');
      }
    }
  });

  test(
      'a spot and a lineup that share an id, as older builds wrote them, are '
      'not a repeat, and on a copied page they are renamed together', () {
    final page = _copiedPages().pages.first;
    final graph = page.lineUpGraph;
    final link = graph.links.first;
    final shared = LineUpGraph(
      origins: graph.origins,
      landings: [
        for (final landing in graph.landings)
          landing.id == link.landingId
              ? landing.copyWith(id: link.id)
              : landing,
      ],
      links: [
        for (final each in graph.links)
          each.landingId == link.landingId
              ? each.copyWith(landingId: link.id)
              : each,
      ],
    );
    final first = page.copyWith(lineUpGraph: shared);
    final alone = _copiedPages().copyWith(pages: [first]);
    expect(repeatsAnItemId(alone), isFalse);
    expect(
      ItemIdsOnceMigration.migrate(alone).pages.single.lineUpLinks.first.id,
      link.id,
    );

    final copied = alone.copyWith(
      pages: [first, first.copyWith(id: 'page-again', sortIndex: 1)],
    );
    expect(repeatsAnItemId(copied), isTrue);
    final after = ItemIdsOnceMigration.migrate(copied);
    expect(repeatsAnItemId(after), isFalse);
    expect(after.pages.first.lineUpLinks.first.id, link.id);
    final renamed = after.pages.last.lineUpLinks.first;
    expect(renamed.id, isNot(link.id));
    expect(pageCopyRoot(renamed.id), link.id);
    expect(renamed.landingId, renamed.id);
    expect(
      after.pages.last.lineUpLandings.map((landing) => landing.id),
      contains(renamed.id),
    );
  });

  test('the same items move between two pages before and after', () {
    final before = _copiedPages();
    final after = ItemIdsOnceMigration.migrate(before);
    for (var page = 1; page < before.pages.length; page++) {
      final was = _transition(before.pages[page - 1], before.pages[page]);
      expect(was, isNotEmpty);
      expect(_transition(after.pages[page - 1], after.pages[page]), was);
      expect(_transition(after.pages[page], after.pages[page - 1]),
          _transition(before.pages[page], before.pages[page - 1]));
    }
  });

  group('a pasted copy beside the item it was copied from (#1189)', () {
    late StrategyData base;
    late PlacedAgent agent;
    late PlacedAgent pasted;
    late StrategyPage first;
    setUp(() {
      base = _copiedPages();
      final page = base.pages.first;
      agent = page.agentData.whereType<PlacedAgent>().first;
      pasted = agent.copyWith(id: newStorableCopyId(agent.id))
        ..updatePosition(agent.position + const Offset(50, 0));
      first = page.copyWith(agentData: [pasted, agent]);
    });

    test('gets a root of its own, and each still moves to its copy', () {
      const down = Offset(0, 80);
      final second = first.copyWith(
        id: 'page-again',
        sortIndex: 1,
        agentData: [
          for (final each in [pasted, agent])
            each.copyWith()..updatePosition(each.position + down),
        ],
      );
      final before = base.copyWith(pages: [first, second]);
      List<String> moves(StrategyData strategy) => [
            for (final entry in TransitionPlanner.diff(
              _placedOn(strategy.pages[0]),
              _placedOn(strategy.pages[1]),
            ))
              if (entry.from is PlacedAgent || entry.to is PlacedAgent)
                '${entry.kind.name} ${entry.from?.position} > '
                    '${entry.to?.position}',
          ]..sort();

      final after = ItemIdsOnceMigration.migrate(before);

      expect(
          moves(before),
          [
            'move ${agent.position} > ${agent.position + down}',
            'move ${pasted.position} > ${pasted.position + down}',
          ]..sort());
      expect(moves(after), moves(before));
      final [pastedNow, agentNow] = after.pages[0].agentData;
      expect(agentNow.id, agent.id);
      expect(pastedNow.id, isNot(pasted.id));
      expect(pageCopyRoot(pastedNow.id), pastedNow.id);
      final [pastedCopy, agentCopy] = after.pages[1].agentData;
      expect(pageCopyRoot(agentCopy.id), agent.id);
      expect(pageCopyRoot(pastedCopy.id), pastedNow.id);
      expect(repeatsAnItemId(after), isFalse);
      expect(ItemIdsOnceMigration.migrate(after), same(after));
    });

    test('gets one on a page that was never copied', () {
      final alone = base.copyWith(pages: [first]);
      expect(repeatsAnItemId(alone), isFalse);

      final after = ItemIdsOnceMigration.migrate(alone);

      final [pastedNow, agentNow] = after.pages.single.agentData;
      expect(agentNow.id, agent.id);
      expect(pageCopyRoot(pastedNow.id), pastedNow.id);
      expect(pastedNow.position, pasted.position);
      expect(ItemIdsOnceMigration.migrate(after), same(after));
    });

    test('keeps its root on a page the original is not on', () {
      final other = base.pages.first.copyWith(
        id: 'page-again',
        sortIndex: 1,
        agentData: [pasted],
        abilityData: const [],
        drawingData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        lineUpGraph: const LineUpGraph(),
      );
      final onlyAgents = base.copyWith(pages: [
        base.pages.first.copyWith(agentData: [agent]),
        other,
      ]);

      expect(ItemIdsOnceMigration.migrate(onlyAgents), same(onlyAgents));
    });
  });

  group('with the flag on', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late ProviderContainer container;

    setUp(() async {
      await openUnitHive();
      LocalOps.asked = true;
      container = appProviderContainer = ProviderContainer(
        overrides: [authProvider.overrideWith(_SignedOut.new)],
      );
    });
    tearDown(() async {
      LocalOps.asked = false;
      container.read(strategyProvider.notifier).cancelPendingSave();
      container.dispose();
      await closeUnitHive();
    });

    Future<void> settled(UnitHarness h) async {
      await h.settle();
      await container.read(storeOwnedProvider.notifier).turnsDone();
      await h.settle();
    }

    test(
        'a strategy with a repeated id opens through the store with its ids '
        'made one of a kind and saved, and an edit on its second page lands',
        () async {
      final copied = _copiedPages();
      final h = await openInEditor(container, copied);
      final store = const LocalLibrary().store!;
      expect(container.read(storeOwnedProvider)?.strategyId, copied.id);

      final saved = (await const LocalLibrary().readStrategy(copied.id))!;
      expect(repeatsAnItemId(saved), isFalse);
      expect(
        [for (final item in pageItemsOf(saved.pages.first)) item.id],
        [for (final item in pageItemsOf(copied.pages.first)) item.id],
      );

      final second = saved.pages[1].id;
      await container.read(strategyProvider.notifier).setActivePage(second);
      await settled(h);
      final spike = container.read(utilityProvider).first;
      final to = spike.position + const Offset(19, 23);
      container.read(utilityProvider.notifier).updatePosition(to, spike.id);
      await settled(h);

      final row = switch (await store.readPage(copied.id, second)) {
        Found(:final value) => value.elements
            .whereType<LiveElement>()
            .firstWhere((row) => row.publicId == spike.id),
        final other => fail('$other'),
      };
      expect(row.revision, 2);
      expect(
        container.read(strategyPageSessionProvider).activePageId,
        second,
      );
      final after = (await const LocalLibrary().readStrategy(copied.id))!;
      expect(
        after.pages[1].utilityData
            .firstWhere((utility) => utility.id == spike.id)
            .position,
        to,
      );
      expect(
        [for (final utility in after.pages[0].utilityData) utility.position],
        [for (final utility in saved.pages[0].utilityData) utility.position],
      );
    });

    test(
        'a strategy exported after its ids were made one of a kind imports '
        'again with those ids', () async {
      final copied = _copiedPages();
      await openInEditor(container, copied);
      final saved = (await const LocalLibrary().readStrategy(copied.id))!;
      final folder = await Directory.systemTemp.createTemp('ids-once-');
      addTearDown(() => folder.delete(recursive: true));
      final service = StrategyImportExportService(container);
      final file = await service.zipStrategy(id: copied.id, saveDir: folder);

      final before = storedStrategies.keys.toSet();
      await service.loadFromFilePath(file);
      final imported = storedStrategies
          .get(storedStrategies.keys.firstWhere((id) => !before.contains(id)))!;

      expect(repeatsAnItemId(imported), isFalse);
      expect(
        [
          for (final page in imported.pages)
            [for (final item in pageItemsOf(page)) item.id]..sort(),
        ],
        [
          for (final page in saved.pages)
            [for (final item in pageItemsOf(page)) item.id]..sort(),
        ],
      );
    });
  });
}
