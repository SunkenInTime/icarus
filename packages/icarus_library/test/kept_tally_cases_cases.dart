import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/codec.dart' show landedToJson;
import 'package:icarus_library/src/store/layout.dart' show LandedName;
import 'package:icarus_library/src/store/summary.dart'
    show PageTally, PageTallyIndex;
import 'package:test/test.dart';

import 'cloud_queue_cases.dart' show putBackOf;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final area = strategyArea(strategyId);

LiveElement agent(String id, String type, {int sortIndex = 0}) =>
    element(id, sortIndex: sortIndex, fields: {'type': type});

LiveLineupGroup lineup(String id, List<String> types, {int sortIndex = 0}) =>
    LiveLineupGroup(
      publicId: id,
      strategyPublicId: strategyId,
      pagePublicId: 'page-a',
      payload: LineupGroupPayload(
        payloadVersion: lineupGroupPayloadVersion,
        data: {
          'origins': [
            for (final type in types)
              {
                'agent': {'type': type},
              },
          ],
        },
      ),
      sortIndex: sortIndex,
      revision: 1,
    );

PageTally kept(PageTallyIndex index) => index.tally(damaged: 0, newer: 0);

Future<PageTally> listedTally(LibraryStore store, String page) async {
  final summary = listOf(
    store,
  ).strategies.firstWhere((summary) => summary.publicId == strategyId);
  return summary.tallies[page] ?? PageTally.empty;
}

Future<PageTally> wholeTally(LibraryStore store, String page) async {
  final drawn = pageOf(await store.readPage(strategyId, page));
  return PageTally.count(
    elements: drawn.elements,
    lineupGroups: drawn.lineupGroups,
  );
}

void main() {
  late bool checked;
  setUp(() => checked = shownTakesChecked);
  tearDown(() => shownTakesChecked = checked);

  group('the kept page tally', () {
    test('follows an agent that changes type', () {
      final index = PageTallyIndex([
        agent('a1', 'jett'),
        agent('a2', 'sova', sortIndex: 1),
      ], const []);
      final switched = agent('a1', 'omen');
      index.setElement(switched.key, switched);
      expect(
        kept(index),
        PageTally.count(
          elements: [switched, agent('a2', 'sova', sortIndex: 1)],
          lineupGroups: const [],
        ),
      );
      expect(kept(index).order, ['omen', 'sova']);
    });

    test('orders lineup origins that tie on place by id, then by their place '
        'in the group', () {
      final groups = [
        lineup('g2', ['sova', 'omen']),
        lineup('g1', ['omen', 'jett', 'omen']),
        lineup('g3', ['jett'], sortIndex: -1),
      ];
      final index = PageTallyIndex(const [], groups);
      expect(
        kept(index),
        PageTally.count(elements: const [], lineupGroups: groups),
      );
      final moved = lineup('g3', ['jett'], sortIndex: 5);
      index.setLineupGroup(moved.key, moved);
      expect(
        kept(index),
        PageTally.count(
          elements: const [],
          lineupGroups: [groups[0], groups[1], moved],
        ),
      );
    });
  });

  test('two changes to one item in one commit leave the summary equal to '
      'counting its page again', () async {
    shownTakesChecked = false;
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    await recordAll(store, [reconnected()]);
    await readServer(store, initialRows());
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        movePatch('warm', x: 5),
        seen: await seenIn(store),
      ),
    );
    final result = await store.commitAllAs(testAccount, strategyId, [
      movePatch('first', x: 20, expected: 2),
      elementDelete('second', expected: 3),
    ], seen: await seenIn(store));
    expect(result, isA<Saved<List<Committed>, CommitRefusal>>());
    final listed = await listedTally(store, 'page-a');
    expect(listed.toJson(), (await wholeTally(store, 'page-a')).toJson());
    expect(listed.items, 1);
  });

  test('a page copy held as landed work is drawn whole for an edit of one '
      'of its copied items, which saves', () async {
    shownTakesChecked = false;
    final storage = MemoryStorage();
    var store = await openCloudStore(MemoryEngine(storage));
    await addCloud(store, initialRows());
    await store.close();
    final contents = editable(storage.contents);
    contents[area]![const LandedName(1, 0).name] = jsonEncode(
      landedToJson(
        LandedWork(
          attempt: 1,
          position: 0,
          op: pageAdd('copy', 'page-c', copyFrom: 'page-a'),
          revision: 2,
          shape: LandedShape.whole,
          own: true,
          firstSentAt: fixedClock(),
          answeredAt: LandedWork.answeredBeforeAnyResult,
        ),
      ),
    );
    store = await openCloudStore(MemoryEngine(MemoryStorage(contents)));
    await recordAll(store, [const AppRestarted(build: build), reconnected()]);
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        movePatch('move', elementId: 'e2', pageId: 'page-c'),
        seen: await seenIn(store),
      ),
    );
    final copied = pageOf(await store.readPage(strategyId, 'page-c')).elements
        .whereType<LiveElement>()
        .firstWhere((row) => row.publicId != 'e2');
    expect(
      await store.commitAs(
        testAccount,
        strategyId,
        ElementReorderOp(
          opId: 'reorder',
          elementPublicId: copied.publicId,
          pagePublicId: 'page-c',
          sortIndex: 9,
          expectedElementRevision: copied.revision,
        ),
        seen: await seenIn(store),
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
    await store.close();
  });

  test('the summary a call keeps and the one the check counts read the clock '
      'once, so a put-back whose deadline passes between them cannot fail a '
      'valid call', () async {
    shownTakesChecked = true;
    final sent = DateTime.utc(2026, 3, 1);
    final before = sent.add(resendWindow - const Duration(minutes: 1));
    final after = sent.add(resendWindow + const Duration(minutes: 1));
    var reads = 0;
    var switchAt = 0;
    DateTime clock() => reads++ < switchAt ? before : after;
    final failed = <int>[];
    var reached = 0;
    for (switchAt = 0; switchAt < 12; switchAt++) {
      reads = -(1 << 30);
      final store = await openCloudStore(
        MemoryEngine(MemoryStorage()),
        clock: clock,
      );
      await addCloud(store, initialRows());
      await recordAll(store, [reconnected()]);
      await readServer(store, initialRows());
      savedValue(
        await store.commitAs(
          testAccount,
          strategyId,
          elementDelete('del'),
          seen: await seenIn(store),
        ),
      );
      savedValue(
        await store.commitAs(
          testAccount,
          strategyId,
          putBackOf('back', initialRows(), 'e1'),
          seen: await seenIn(store),
        ),
      );
      final batch = effectsOf(
        await recordAll(store, [
          BatchClaimed(clientId: clientId, opIds: const ['del'], at: sent),
        ]),
      ).whereType<SendBatch>().single;
      await recordAll(store, [
        OpAnswered(
          batch.attempt,
          const AppliedAnswer('del', revision: 2, life: fixtureLife),
          point: tick(),
        ),
      ]);
      reads = 0;
      try {
        await store.record(testAccount, strategyId, const []);
      } on StateError {
        failed.add(switchAt);
      }
      if (reads > switchAt) reached++;
      await store.close();
    }
    expect(failed, isEmpty);
    expect(reached, greaterThan(1));
  });
}
