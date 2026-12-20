import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_on_ops.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import '../opens_now_support.dart';
import 'unit_harness.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

const _id = 'strategy-set';

StrategyData _sample() {
  final generated = generatedStrategy(Optionals.set)..folderID = null;
  return generated.copyWith(
    pages: [
      generated.pages[0],
      generatedPage(
        id: 'page-two',
        sortIndex: 1,
        optionals: Optionals.set,
        isAttack: false,
        itemPrefix: 'page-two',
      ),
    ],
  );
}

StrategyData _withACopiedPage() =>
    generatedStrategy(Optionals.set)..folderID = null;

LibraryStore get _store => const LocalLibrary().store!;

Future<List<String>> _elementsOn(String page) async =>
    switch (await _store.readPage(_id, page)) {
      Found(:final value) => [
          for (final row in value.elements) row.publicId,
        ]..sort(),
      final other => fail('$other'),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;

  setUp(() async {
    await openUnitHive();
    LocalOps.asked = true;
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOut.new)],
    );
    appProviderContainer = container;
  });
  tearDown(() async {
    LocalOps.asked = false;
    container.dispose();
    await closeUnitHive();
  });

  test(
      'with the flag on, a local strategy opens owned by this device, shows '
      'its first page, and an edit is written to the store as an op', () async {
    final h = await openInEditor(container, _sample());
    addTearDown(h.dispose);

    final owned = container.read(storeOwnedProvider);
    expect(owned?.strategyId, _id);
    expect(owned?.account, isNull);
    expect(container.read(strategyProvider).source, StrategySource.local);
    final page = container.read(strategyPageSessionProvider).activePageId!;
    final first = _sample().pages.first;
    expect(page, first.id);
    expect(
      [for (final agent in container.read(agentProvider)) agent.id],
      [for (final agent in first.agentData) agent.id],
    );

    final spike = container.read(utilityProvider).first;
    final changes = <StoreChange>[];
    final watching = _store.changes.listen(changes.add);
    addTearDown(watching.cancel);
    container
        .read(utilityProvider.notifier)
        .updatePosition(spike.position + const Offset(21.5, 13.25), spike.id);
    await h.settle();
    await container.read(storeOwnedProvider.notifier).turnsDone();
    await h.settle();

    expect(changes.whereType<StrategyEdited>(), isNotEmpty);
    expect(container.read(strategySaveStateProvider).isDirty, isFalse);
    final stored = switch (await _store.readPage(_id, page)) {
      Found(:final value) => value.elements
          .whereType<LiveElement>()
          .firstWhere((row) => row.publicId == spike.id),
      final other => fail('$other'),
    };
    expect(stored.revision, 2);
    expect(await _elementsOn(page), hasLength(greaterThan(3)));
  });

  Future<UnitHarness> opened() async {
    final h = await openInEditor(container, _sample());
    addTearDown(h.dispose);
    expect(container.read(storeOwnedProvider)?.strategyId, _id);
    return h;
  }

  Future<void> settled(UnitHarness h) async {
    await h.settle();
    await container.read(storeOwnedProvider.notifier).turnsDone();
    await h.settle();
  }

  StrategyProvider strategies() => container.read(strategyProvider.notifier);

  List<String> pages() =>
      container.read(strategyPageSessionProvider).availablePageIds;

  test('a page switch draws the other page, and edits on both pages are stored',
      () async {
    final h = await opened();
    final sample = _sample();
    final first = container.read(utilityProvider).first;
    container
        .read(utilityProvider.notifier)
        .updatePosition(first.position + const Offset(5, 5), first.id);
    await strategies().setActivePage(sample.pages[1].id);
    await settled(h);

    expect(
      container.read(strategyPageSessionProvider).activePageId,
      sample.pages[1].id,
    );
    expect(
      [for (final agent in container.read(agentProvider)) agent.id],
      [for (final agent in sample.pages[1].agentData) agent.id],
    );
    final moved = container.read(agentProvider).first;
    container
        .read(agentProvider.notifier)
        .updatePosition(moved.position + const Offset(7, 7), moved.id);
    await settled(h);

    for (final (page, id) in [
      (sample.pages[0].id, first.id),
      (sample.pages[1].id, moved.id),
    ]) {
      final row = switch (await _store.readPage(_id, page)) {
        Found(:final value) => value.elements
            .whereType<LiveElement>()
            .firstWhere((row) => row.publicId == id),
        final other => fail('$other'),
      };
      expect(row.revision, 2, reason: '$id on $page');
    }
  });

  test('a page is added, renamed and deleted through the store', () async {
    final h = await opened();
    final before = pages();
    final spike = container.read(utilityProvider).first;
    container
        .read(utilityProvider.notifier)
        .updatePosition(spike.position + const Offset(9, 9), spike.id);
    await strategies().addPage('Extra');
    final shown = container.read(strategyPageSessionProvider).activePageId;
    expect(before, isNot(contains(shown)), reason: 'the added page is shown');
    await settled(h);
    expect(pages(), hasLength(before.length + 1));
    final added = pages().firstWhere((id) => !before.contains(id));
    expect(shown, added);
    expect(
      [for (final utility in container.read(utilityProvider)) utility.id],
      everyElement(startsWith(spike.id.split('-utility').first)),
    );
    expect(
      container
          .read(utilityProvider)
          .where((utility) => utility.id == spike.id),
      isEmpty,
      reason: 'the copies on the added page have ids of their own',
    );

    await strategies().renamePage(added, 'Renamed');
    await settled(h);
    final content = switch (await _store.readStrategy(_id)) {
      Found(:final value) => value,
      final other => fail('$other'),
    };
    expect(
      content.pages.whereType<LivePage>().map((page) => page.name),
      contains('Renamed'),
    );

    await strategies().deletePage(added);
    await settled(h);
    expect(pages(), before);
    final after = switch (await _store.readStrategy(_id)) {
      Found(:final value) => value,
      final other => fail('$other'),
    };
    expect(
      after.pages.whereType<TrashedPage>().map((page) => page.publicId),
      [added],
    );
  });

  test(
      'what the library reads and lists after an edit is what the store '
      'holds, not the copy it read at open', () async {
    final h = await opened();
    final spike = container.read(utilityProvider).first;
    final to = spike.position + const Offset(40, 2);
    container.read(utilityProvider.notifier).updatePosition(to, spike.id);
    await strategies().addPage('Extra');
    await settled(h);

    const library = LocalLibrary();
    final read = (await library.readStrategy(_id))!;
    expect(read.pages, hasLength(_sample().pages.length + 1));
    expect(
      read.pages.first.utilityData
          .firstWhere((utility) => utility.id == spike.id)
          .position,
      to,
    );
    expect(_store.summaryOf(_id)!.pageCount, _sample().pages.length + 1);
  });

  test('closing and opening again shows the edits', () async {
    final h = await opened();
    final spike = container.read(utilityProvider).first;
    final to = spike.position + const Offset(40, 2);
    container.read(utilityProvider.notifier).updatePosition(to, spike.id);
    await settled(h);
    expect(await strategies().clearCurrentStrategy(), isTrue);
    await settled(h);
    expect(container.read(storeOwnedProvider), isNull);

    expect(await strategies().loadFromHive(_id), isTrue);
    await settled(h);
    expect(
      container
          .read(utilityProvider)
          .firstWhere((utility) => utility.id == spike.id)
          .position,
      to,
    );
  });

  test('with Autosave off the strategy opens the old way', () async {
    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false);
    final migrated = _sample();
    (await const LocalLibrary().addStrategy(migrated)).orThrow();
    expect(await strategies().loadFromHive(_id), isTrue);
    expect(container.read(storeOwnedProvider), isNull);
  });

  test(
      'a strategy with one item id on two pages opens the old way until its '
      'ids are made one of a kind', () async {
    final copied = _withACopiedPage();
    expect(repeatsAnItemId(copied), isTrue);
    expect(repeatsAnItemId(_sample()), isFalse);
    (await const LocalLibrary().addStrategy(copied)).orThrow();
    expect(await strategies().loadFromHive(copied.id), isTrue);
    expect(container.read(storeOwnedProvider), isNull);
  });

  test(
      'turning Autosave off while a strategy is open hands the canvas over '
      'and carries on the old way, with the edit kept', () async {
    final h = await opened();
    final spike = container.read(utilityProvider).first;
    final to = spike.position + const Offset(40, 2);
    container.read(utilityProvider.notifier).updatePosition(to, spike.id);

    await container
        .read(appPreferencesProvider.notifier)
        .setAutosaveEnabled(false);
    await settled(h);
    await settled(h);

    expect(container.read(storeOwnedProvider), isNull);
    expect(container.read(strategySaveStateProvider).storeOwned, isNull);
    expect(container.read(strategySaveStateProvider).isDirty, isFalse);
    expect(
      container
          .read(utilityProvider)
          .firstWhere((utility) => utility.id == spike.id)
          .position,
      to,
    );

    final again = to + const Offset(3, 3);
    container.read(utilityProvider.notifier).updatePosition(again, spike.id);
    expect(container.read(strategySaveStateProvider).isDirty, isTrue);
    await strategies().forceSaveNow(_id);
    await settled(h);
    final row = switch (await _store.readPage(_id, _sample().pages.first.id)) {
      Found(:final value) => value.elements
          .whereType<LiveElement>()
          .firstWhere((row) => row.publicId == spike.id),
      final other => fail('$other'),
    };
    expect(row.payload.data.toJson().toString(), contains('${again.dx}'));
  });

  test(
      'a deleted page is offered for restore and comes back with what was on '
      'it', () async {
    final h = await opened();
    final second = _sample().pages[1];
    await strategies().deletePage(second.id);
    await settled(h);
    expect(pages(), isNot(contains(second.id)));

    final structure = container.read(storePageStructureProvider);
    final offered = (await structure.offeredForRestore())!;
    expect(offered.map((page) => page.publicId), [second.id]);
    expect(offered.single.restorableUntil, isNotNull);

    expect(await structure.restorePage(second.id), isA<PageRestored>());
    await settled(h);
    expect(pages(), contains(second.id));
    expect(await structure.offeredForRestore(), isEmpty);
    await strategies().setActivePage(second.id);
    await settled(h);
    expect(
      [for (final agent in container.read(agentProvider)) agent.id],
      [for (final agent in second.agentData) agent.id],
    );
  });

  test(
      'an open that gave way while the store was asked does not take the '
      'editor', () async {
    final strategy = _sample();
    (await const LocalLibrary().addStrategy(strategy)).orThrow();
    final ref = container.read(Provider((ref) => ref));
    var current = true;
    final opening = openOnOps(ref, strategy, null, OpenAttempt(() => current));
    current = false;

    await expectLater(opening, throwsA(isA<OpenGaveWay>()));
    expect(container.read(storeOwnedProvider), isNull);
    expect(container.read(remoteEditorSnapshotProvider).valueOrNull, isNull);
  });

  test(
      'copying an item to the next page puts a copy with an id of its own on '
      'that page, with no server asked', () async {
    final h = await opened();
    final sample = _sample();
    final agent = container.read(agentProvider).first;

    final result = await strategies().copyPlacedWidgetToAdjacentPage(
      widgetId: agent.id,
      direction: PageTransitionDirection.forward,
    );
    await settled(h);

    expect(result, PageCopyResult.copied);
    final copies = switch (await _store.readPage(_id, sample.pages[1].id)) {
      Found(:final value) => [
          for (final row in value.elements)
            if (pageCopyRoot(row.publicId) == agent.id) row.publicId,
        ],
      final other => fail('$other'),
    };
    expect(copies, hasLength(1));
    expect(copies.single, isNot(agent.id));
  });

  test(
      'sixty items added in one go are stored by one hand-over and drawn '
      'from the store no more than three times', () async {
    final h = await opened();
    final page = container.read(strategyPageSessionProvider).activePageId!;
    await settled(h);
    var drawn = 0;
    final drawing = container.listen(
      remoteEditorSnapshotProvider,
      (_, __) => drawn++,
    );
    addTearDown(drawing.close);
    final agents = container.read(agentProvider.notifier);
    container.read(actionProvider.notifier).performTransaction(
      groups: const [],
      mutation: () {
        for (var n = 0; n < 60; n++) {
          agents.addAgent(PlacedAgent(
            id: 'many-$n',
            type: AgentType.jett,
            position: Offset(60.0 + n, 60),
          ));
        }
      },
    );
    await settled(h);

    final stored = switch (await _store.readPage(_id, page)) {
      Found(:final value) => [
          for (final row in value.elements.whereType<LiveElement>())
            if (row.publicId.startsWith('many-')) row.revision,
        ],
      final other => fail('$other'),
    };
    expect(stored, List.filled(60, 1));
    expect(drawn, inInclusiveRange(1, 3));
  });

  ({StoreBatch batch, PlacedAgent moved}) movedNotHandedOver(String page) {
    final agents = container.read(agentProvider);
    final moved = (agents.first.deepCopy<PlacedAgentNode>() as PlacedAgent)
      ..updatePosition(agents.first.position + const Offset(40, 25));
    container.read(agentProvider.notifier).fromHive([moved, ...agents.skip(1)]);
    final canvas = readCanvas(
      container.read(Provider((ref) => ref)),
      _id,
      page,
    ) as CanvasOf;
    final batch =
        container.read(activePageLiveSyncProvider.notifier).storeBatch(
              strategyPublicId: _id,
              pageId: page,
              canvas: canvas,
              storeRead: container.read(remoteEditorSnapshotProvider).value!,
            )!;
    expect(batch.edits, hasLength(1));
    return (batch: batch, moved: moved);
  }

  test(
      'a change the store did not write is drawn back from the store, though '
      'the store holds the page it held before', () async {
    final h = await opened();
    await settled(h);
    final page = container.read(strategyPageSessionProvider).activePageId!;
    final stored = container.read(agentProvider).first.position;
    final (:batch, :moved) = movedNotHandedOver(page);
    container.read(activePageLiveSyncProvider.notifier).storeAnswered(batch, [
      ChangeLeftToServer(
        batch.edits.single.op.opId,
        const Rejected(RejectionReason.notFound),
      ),
    ]);

    container.read(strategyPageSessionProvider.notifier).redrawFromStore();
    await settled(h);

    expect(
      container
          .read(agentProvider)
          .firstWhere((agent) => agent.id == moved.id)
          .position,
      stored,
    );
  });

  test(
      'a newer drawing of the same page is not taken as what the canvas was '
      'drawn from while a change on it may or may not have landed', () async {
    final h = await opened();
    await settled(h);
    final page = container.read(strategyPageSessionProvider).activePageId!;
    final liveSync = container.read(activePageLiveSyncProvider.notifier);
    final drawn = container.read(remoteEditorSnapshotProvider).value!;
    expect(liveSync.drawnFromSame(_id, page, drawn), isTrue);

    liveSync.storeInDoubt(movedNotHandedOver(page).batch, _store);

    expect(liveSync.drawnFromSame(_id, page, drawn), isFalse);
    await settled(h);
  });

  test(
      'one saved edit brings the canvas up to the store once, and a page '
      'switch that finds nothing new not again', () async {
    final h = await opened();
    await settled(h);
    var hydrated = 0;
    final watching = container.listen(
      activePageLiveSyncProvider.select((state) => state.hydratedEntityKeys),
      (_, keys) => hydrated += keys.isEmpty ? 0 : 1,
    );
    addTearDown(watching.close);

    final spike = container.read(utilityProvider).first;
    container
        .read(utilityProvider.notifier)
        .updatePosition(spike.position + const Offset(12, 9), spike.id);
    await settled(h);
    expect(hydrated, 1);

    await strategies().setActivePage(_sample().pages[1].id);
    await settled(h);
    expect(hydrated, 2);
  });
}
