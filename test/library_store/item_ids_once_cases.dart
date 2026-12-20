import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/app_provider_container.dart';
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
        ...origins,
        ...landings,
        for (final link in graph.links) link.id,
      ]) {
        expect(ids.add(id), isTrue, reason: '$id is on two places');
      }
    }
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
