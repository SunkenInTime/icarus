import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/page_transition/transition_planner.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/replay/local_capture_ops.dart';
import 'package:icarus/replay/replay_capture.dart';
import 'package:icarus/replay/replay_frame.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_on_ops.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import '../replay_test_support.dart';
import 'unit_harness.dart';

final class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

ReplayFrame _frame(Offset position) => ReplayFrame(
      timeMs: 1000,
      round: null,
      isAttack: false,
      agents: [
        PlacedViewConeAgent(
          id: 'replay-player-a',
          type: AgentType.jett,
          position: position,
          presetType: UtilityType.viewCone180,
          rotation: 1,
          length: 100,
        ),
      ],
      abilities: const [],
      utilities: const [],
    );

LibraryStore get _store => const LocalLibrary().store!;

Future<StrategyContent> _content(String id, {bool draft = false}) async =>
    switch (await _store.readStrategy(id, draft: draft)) {
      Found(:final value) => value,
      final other => fail('$other'),
    };

Future<List<String>> _pageNames(String id, {bool draft = false}) async => [
      for (final page
          in (await _content(id, draft: draft))
              .pages
              .whereType<LivePage>()
              .toList()
            ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
        page.name,
    ];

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

  ReplayCapture capture() => ReplayCapture(
        newStore: () => LocalReplayCaptureStore(createBlankStrategy),
        map: MapValue.sunset,
        name: 'Sunset replay',
      );

  test(
      'a second capture is written as ops: a page after the last, its '
      'player under a copy id of the replay id, moving from page to page',
      () async {
    final session = capture();
    final first = await session.capture(
      _frame(const Offset(500, 500)),
      pageName: 'one',
    );
    final revision =
        ((await _content(first.id)).strategy as ReadableStrategy).revision;
    final changes = <StoreChange>[];
    final watching = _store.changes.listen(changes.add);
    addTearDown(watching.cancel);

    final second = await session.capture(
      _frame(const Offset(600, 520)),
      pageName: 'two',
    );

    expect(
      const LocalLibrary().storedStrategy(first.id)?.pages,
      anyOf(isNull, hasLength(2)),
      reason: 'the library holds no copy from before the capture',
    );
    expect(second.id, first.id);
    expect(second.pageCount, 2);
    expect(await _pageNames(first.id), ['one', 'two']);
    expect(
      ((await _content(first.id)).strategy as ReadableStrategy).revision,
      greaterThan(revision),
    );
    expect(changes.whereType<StrategyEdited>(), isNotEmpty);
    final stored = (await const LocalLibrary().readStrategy(first.id))!;
    expect(stored.pages.map((page) => page.name), ['one', 'two']);
    expect(stored.pages.last.id, second.lastPageId);
    expect(session.pageIds, [first.lastPageId, second.lastPageId]);
    final [one, two] = stored.pages;
    expect(one.agentData.single.id, 'replay-player-a');
    expect(two.agentData.single.id, isNot('replay-player-a'));
    expect(pageCopyRoot(two.agentData.single.id), 'replay-player-a');
    expect(two.agentData.single.position, const Offset(600, 520));
    expect(two.isAttack, isFalse);
    expect(repeatsAnItemId(stored), isFalse);
    final move = TransitionPlanner.diff(
      TransitionPlanner.placedWidgetMapForPage(one, stored.mapData),
      TransitionPlanner.placedWidgetMapForPage(two, stored.mapData),
    ).single;
    expect(move.kind, TransitionKind.move);

    final third = await session.capture(
      _frame(const Offset(700, 540)),
      pageName: 'three',
    );
    expect(third.pageCount, 3);
    expect(await _pageNames(first.id), ['one', 'two', 'three']);
    expect(
      repeatsAnItemId((await const LocalLibrary().readStrategy(first.id))!),
      isFalse,
    );
  });

  test(
      "a capture goes into the strategy's draft too, so neither keeping nor "
      'dropping the draft loses the page', () async {
    final session = capture();
    final first = await session.capture(
      _frame(const Offset(500, 500)),
      pageName: 'one',
    );
    expect(await _store.makeDraft(first.id), isA<Saved>());

    final second = await session.capture(
      _frame(const Offset(600, 520)),
      pageName: 'two',
    );

    expect(await _pageNames(first.id), ['one', 'two']);
    expect(await _pageNames(first.id, draft: true), ['one', 'two']);
    final drafted = (await _content(first.id, draft: true))
        .pages
        .whereType<LivePage>()
        .map((page) => page.publicId);
    expect(drafted, contains(second.lastPageId));
    final kept = storedText(first.id);
    final draft = storedText(first.id, draft: true);
    expect(
      [
        for (final key in {...kept.keys, ...draft.keys})
          if (kept[key] != draft[key]) key,
      ],
      anyOf(isEmpty, ['strategy']),
      reason: 'the two writes differ at most in when the header was updated',
    );
    Map<String, Object?> header(Map<String, String> rows) =>
        (jsonDecode(rows['strategy']!) as Map<String, Object?>)
          ..remove('updatedAt');
    expect(header(draft), header(kept));

    expect(await _store.discardDraft(first.id), isA<Saved>());
    expect(await _pageNames(first.id), ['one', 'two']);
  });

  test('a page the store refuses is reported, and nothing is added', () async {
    final session = capture();
    final first = await session.capture(
      _frame(const Offset(500, 500)),
      pageName: 'one',
    );
    final held = (await const LocalLibrary().readStrategy(first.id))!;

    await expectLater(
      appendCapturedPage(
        _store,
        first.id,
        held.pages.single.copyWith(name: 'again', sortIndex: 1),
      ),
      throwsA(isA<CaptureNotWritten>()),
    );

    expect(await _pageNames(first.id), ['one']);
  });

  test('a strategy that is gone gets no page: the capture starts another',
      () async {
    final session = capture();
    final first = await session.capture(
      _frame(const Offset(500, 500)),
      pageName: 'one',
    );
    (await const LocalLibrary().deleteStrategy(first.id)).orThrow();

    final second = await session.capture(
      _frame(const Offset(600, 520)),
      pageName: 'two',
    );

    expect(second.id, isNot(first.id));
    expect(await _pageNames(second.id), ['two']);
  });

  test(
      'an editor that has the strategy open lists the captured page, shows '
      'it, and still saves its own edits', () async {
    final sample = generatedStrategy(Optionals.set)..folderID = null;
    final h = await openInEditor(container, sample);
    addTearDown(h.dispose);
    expect(container.read(storeOwnedProvider)?.strategyId, sample.id);
    Future<void> settled() async {
      await h.settle();
      await container.read(storeOwnedProvider.notifier).turnsDone();
      await h.settle();
    }

    List<String> pages() =>
        container.read(strategyPageSessionProvider).availablePageIds;
    final before = pages();
    final store = LocalReplayCaptureStore(createBlankStrategy);

    final captured = await store.append(
      (
        id: sample.id,
        name: sample.name,
        map: sample.mapData,
        source: StrategySource.local,
        pageCount: sample.pages.length,
        lastPageId: sample.pages.last.id,
        lastPageIsAttack: sample.pages.last.isAttack,
      ),
      (name: 'captured', frame: _frame(const Offset(600, 520)), drawings: []),
    );
    await settled();

    expect(captured, isNotNull);
    expect(pages(), [...before, captured!.lastPageId]);

    final spike = container.read(utilityProvider).first;
    final to = spike.position + const Offset(21.5, 13.25);
    container.read(utilityProvider.notifier).updatePosition(to, spike.id);
    await settled();
    final after = (await const LocalLibrary().readStrategy(sample.id))!;
    expect(
      after.pages.first.utilityData
          .firstWhere((utility) => utility.id == spike.id)
          .position,
      to,
    );
    expect(after.pages.last.name, 'captured');

    await container
        .read(strategyProvider.notifier)
        .setActivePage(captured.lastPageId);
    await settled();
    expect(
      [
        for (final agent in container.read(agentProvider))
          pageCopyRoot(agent.id),
      ],
      ['replay-player-a'],
    );
  });
}
