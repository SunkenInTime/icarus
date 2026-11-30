import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/op_facts.dart' show renamed;
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final drag = FieldMerge(fields: const ['position']);

StrategyRowSet startRows() => strategyRows(
  elements: [
    element(
      'e1',
      fields: const {
        'position': {'dx': 0.0, 'dy': 0},
      },
    ),
    element('e2'),
  ],
  lineupGroups: [bornIn(lineupGroup('g1'), fixtureLife) as LineupGroupRow],
);

Future<LibraryStore> drawn(StrategyRowSet rows) async {
  final store = await openCloudStore(MemoryEngine(MemoryStorage()));
  await addCloud(store, rows);
  return store;
}

Future<void> commit(LibraryStore store, StrategyOp op, {HowMade? made}) async =>
    savedValue(
      await store.commitAllAs(
        testAccount,
        strategyId,
        [op],
        seen: await seenIn(store),
        made: made,
      ),
    );

Future<void> sendTo(LibraryStore store, Server server) async {
  final sent = await claimAll(store);
  await recordAll(store, [
    for (final op in sent.ops)
      OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
  ]);
}

Future<List<String>> sendable(LibraryStore store) async {
  final cloud = await syncOf(store);
  return [
    for (final entry in cloud.queue.entries)
      if (cloud.views[entry.id]?.sendable ?? false) entry.id,
  ];
}

Future<List<String>> queued(LibraryStore store) async => [
  for (final entry in (await syncOf(store)).queue.entries) entry.id,
];

Future<PendingOp> entryOf(LibraryStore store, String id) async =>
    (await syncOf(store)).queue.entry(id)! as PendingOp;

Future<PendingState> stateOf(LibraryStore store, String id) async =>
    (await syncOf(store)).views[id]!.state;

double xOf(Row? row) => switch (row) {
  LiveElement(:final payload) =>
    ((payload.data['position']! as JsonObject)['dx']! as num).toDouble(),
  _ => fail('not a live element: $row'),
};

Future<Inapplicable?> keepMine(
  LibraryStore store,
  StrategyOp replacement, {
  List<QueueEvent> before = const [],
}) async {
  final recorded = await recordAll(store, [
    ...before,
    UserKeptMine('mine', replacement, authored: const AuthoredNoRow()),
  ]);
  return switch (recorded.outcomes.last) {
    ReportNotApplicable(:final why) => why,
    _ => null,
  };
}

Future<(LibraryStore, Server)> myDragRefused() async {
  final store = await drawn(startRows());
  await commit(
    store,
    movePatch('mine', x: 30, merge: drag),
    made: MadeChecked(),
  );
  final server = Server()
    ..rows = withOp(startRows(), movePatch('their-move', x: 70));
  await sendTo(store, server);
  expect(
    await stateOf(store, 'mine'),
    isA<NeedsUser>().having(
      (state) => state.reason,
      'reason',
      isA<RefusedByServer>().having(
        (reason) => (reason.refusal as RejectedByServer).reason,
        'reason',
        RejectionReason.fieldConflict,
      ),
    ),
  );
  return (store, server);
}

Matcher notYet({required int named, required int held}) => isA<RowNotReadYet>()
    .having((why) => why.opId, 'opId', 'mine')
    .having((why) => why.named?.revisionOnTheWire, 'named', named)
    .having((why) => why.held?.revisionOnTheWire, 'held', held);

Matcher keptAt(int revision, {required double base}) => isA<PendingOp>()
    .having((entry) => entry.id, 'id', 'kept')
    .having(
      (entry) => entry.authored,
      'authored',
      isA<KeptOverServer>().having(
        (kept) => kept.revision,
        'revision',
        revision,
      ),
    )
    .having((entry) => expectedOf(entry.op), 'expected revision', revision)
    .having(
      (entry) =>
          ((entry.op as ElementPatchOp).merge!.base!['position']!
              as JsonObject)['dx'],
      'field base x',
      base,
    );

void main() {
  group('keep mine on a refused field merge takes its base from the row the '
      'store holds from the server', () {
    test('the teammate moves the item back to the old value: before the page '
        'is read again keep mine is not yet allowed and writes nothing; after '
        'it, mine lands over the row the player sees', () async {
      final (store, server) = await myDragRefused();
      server.rows = withOp(
        server.rows,
        movePatch('their-back', x: 0, expected: 2),
      );
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
        ),
        notYet(named: 2, held: 1),
      );
      expect((await syncOf(store)).queue.entries, before);
      expect(await sendable(store), isEmpty);
      expect(server.landed('kept'), isFalse);
      expect(xOf(server.rows.element('e1')), 0);
      await readServer(store, server.rows, pages: ['page-a']);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(3, base: 0));
      await sendTo(store, server);
      expect(server.landed('kept'), isTrue);
      expect(xOf(server.rows.element('e1')), 30);
      await readServer(store, server.rows, pages: ['page-a']);
      expect(await queued(store), isEmpty);
    });

    test(
      'a later move of the same field queued behind the held one does not '
      'supply the base: keep mine lands over the teammate\'s position',
      () async {
        final (store, server) = await myDragRefused();
        await readServer(store, server.rows, pages: ['page-a']);
        await commit(
          store,
          movePatch('next', x: 5, expected: 2, merge: drag),
          made: MadeChecked(),
        );
        expect(await queued(store), ['mine', 'next']);
        expect(
          await keepMine(
            store,
            movePatch('kept', x: 30, expected: 2, merge: drag),
          ),
          isNull,
        );
        expect(await queued(store), ['kept', 'next']);
        expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
        final sent = await claimAll(store);
        expect(sent.ops.first.opId, 'kept');
        final answer = server.apply(clientId, sent.ops.first);
        expect(answer, isA<AppliedAnswer>());
        expect(xOf(server.rows.element('e1')), 30);
        await recordAll(store, [
          OpAnswered(sent.attempt, answer, point: tick()),
          for (final op in sent.ops.skip(1))
            OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
        ]);
        expect(server.landed('kept'), isTrue);
        expect(await queued(store), isNot(contains('kept')));
      },
    );

    test('a page result earlier in the same record call is the base keep mine '
        'reads', () async {
      final (store, server) = await myDragRefused();
      await recordAll(store, [
        await arrivalIn(store, headerReadOf(server.rows)),
      ]);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
          before: [await arrivalIn(store, pageReadOf(server.rows, 'page-a'))],
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
      await sendTo(store, server);
      expect(server.landed('kept'), isTrue);
      expect(xOf(server.rows.element('e1')), 30);
    });

    test('keep mine is never accepted over a revision the store had not read: '
        'a teammate move after the read is refused by the server\'s field '
        'check, and asking again waits for the next read', () async {
      final (store, server) = await myDragRefused();
      await readServer(store, server.rows, pages: ['page-a']);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
      server.rows = withOp(
        server.rows,
        movePatch('their-again', x: 90, expected: 2),
      );
      await sendTo(store, server);
      expect(server.landed('kept'), isFalse);
      expect(xOf(server.rows.element('e1')), 90);
      expect(
        await stateOf(store, 'kept'),
        isA<NeedsUser>().having(
          (state) => state.reason,
          'reason',
          isA<RefusedByServer>().having(
            (reason) => (reason.refusal as RejectedByServer).reason,
            'reason',
            RejectionReason.fieldConflict,
          ),
        ),
      );
      final recorded = await recordAll(store, [
        UserKeptMine(
          'kept',
          movePatch('again', x: 30, expected: 3, merge: drag),
          authored: const AuthoredNoRow(),
        ),
      ]);
      expect(
        (recorded.outcomes.single as ReportNotApplicable).why,
        isA<RowNotReadYet>()
            .having((why) => why.named?.revisionOnTheWire, 'named', 3)
            .having((why) => why.held?.revisionOnTheWire, 'held', 2),
      );
      expect(await queued(store), ['kept']);
      expect(await sendable(store), isEmpty);
      expect(server.landed('again'), isFalse);
      expect(xOf(server.rows.element('e1')), 90);
    });

    test('the not-yet answer is typed, stores nothing, and survives a '
        'reopen as the same question', () async {
      final storage = MemoryStorage();
      var store = await openCloudStore(MemoryEngine(storage));
      await addCloud(store, startRows());
      await commit(
        store,
        movePatch('mine', x: 30, merge: drag),
        made: MadeChecked(),
      );
      final server = Server()
        ..rows = withOp(startRows(), movePatch('their-move', x: 70));
      await sendTo(store, server);
      final before = await entryOf(store, 'mine');
      final why = await keepMine(
        store,
        movePatch('kept', x: 30, expected: 2, merge: drag),
      );
      expect(why, notYet(named: 2, held: 1));
      expect(await queued(store), ['mine']);
      expect(await entryOf(store, 'mine'), before);
      await store.close();
      store = await openCloudStore(MemoryEngine(storage));
      expect(await entryOf(store, 'mine'), before);
      await recordAll(store, [const AppRestarted(build: build)]);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
        ),
        notYet(named: 2, held: 1),
      );
      await readServer(store, server.rows, pages: ['page-a']);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: drag),
        ),
        isNull,
      );
      expect(await queued(store), ['kept']);
    });
  });

  group('keep mine on a refused whole write is named at the revision the '
      'store read, and not before', () {
    final pageSides = PagePatchOp(
      opId: 'their',
      pagePublicId: 'page-a',
      expectedPageRevision: 1,
      name: 'Theirs',
    );
    final kinds = <String, (StrategyOp, StrategyOp, List<String>)>{
      'an item moved whole': (
        movePatch('mine', x: 30),
        movePatch('their', x: 70),
        ['page-a'],
      ),
      'an item deleted': (
        elementDelete('mine'),
        movePatch('their', x: 70),
        ['page-a'],
      ),
      'an item reordered': (
        const ElementReorderOp(
          opId: 'mine',
          elementPublicId: 'e1',
          pagePublicId: 'page-a',
          sortIndex: 5,
          expectedElementRevision: 1,
        ),
        movePatch('their', x: 70),
        ['page-a'],
      ),
      'a lineup edited': (
        LineupGroupPatchOp(
          opId: 'mine',
          lineupPublicId: 'g1',
          expectedLineupRevision: 1,
          payload: lineupPayload('g1', notes: 'mine'),
        ),
        LineupGroupPatchOp(
          opId: 'their',
          lineupPublicId: 'g1',
          expectedLineupRevision: 1,
          payload: lineupPayload('g1', notes: 'theirs'),
        ),
        ['page-a'],
      ),
      'a lineup deleted': (
        const LineupGroupDeleteOp(
          opId: 'mine',
          lineupPublicId: 'g1',
          pagePublicId: 'page-a',
          expectedLineupRevision: 1,
        ),
        LineupGroupPatchOp(
          opId: 'their',
          lineupPublicId: 'g1',
          expectedLineupRevision: 1,
          payload: lineupPayload('g1', notes: 'theirs'),
        ),
        ['page-a'],
      ),
      'a lineup reordered': (
        const LineupGroupReorderOp(
          opId: 'mine',
          lineupPublicId: 'g1',
          pagePublicId: 'page-a',
          sortIndex: 5,
          expectedLineupRevision: 1,
        ),
        LineupGroupPatchOp(
          opId: 'their',
          lineupPublicId: 'g1',
          expectedLineupRevision: 1,
          payload: lineupPayload('g1', notes: 'theirs'),
        ),
        ['page-a'],
      ),
      'a page renamed': (
        const PagePatchOp(
          opId: 'mine',
          pagePublicId: 'page-a',
          expectedPageRevision: 1,
          name: 'Mine',
        ),
        pageSides,
        const [],
      ),
      'a page side changed': (
        const PagePatchOp(
          opId: 'mine',
          pagePublicId: 'page-a',
          expectedPageRevision: 1,
          isAttack: false,
        ),
        pageSides,
        const [],
      ),
      'page settings changed': (
        const PageSettingsPatchOp(
          opId: 'mine',
          pagePublicId: 'page-a',
          expectedPageSettingsRevision: 1,
          settings: PageSettings(
            agentSize: 2,
            abilitySize: 1,
            useNeutralTeamColors: false,
          ),
        ),
        const PageSettingsPatchOp(
          opId: 'their',
          pagePublicId: 'page-a',
          expectedPageSettingsRevision: 1,
          settings: PageSettings(
            agentSize: 1,
            abilitySize: 3,
            useNeutralTeamColors: false,
          ),
        ),
        const [],
      ),
      'the strategy renamed': (
        const StrategyPatchOp(
          opId: 'mine',
          expectedStrategyRevision: 1,
          name: 'Mine',
        ),
        const StrategyPatchOp(
          opId: 'their',
          expectedStrategyRevision: 1,
          name: 'Theirs',
        ),
        const [],
      ),
      'the strategy\'s map changed': (
        const StrategyPatchOp(
          opId: 'mine',
          expectedStrategyRevision: 1,
          mapData: 'bind',
        ),
        const StrategyPatchOp(
          opId: 'their',
          expectedStrategyRevision: 1,
          name: 'Theirs',
        ),
        const [],
      ),
      'the strategy\'s theme changed': (
        const StrategyPatchOp(
          opId: 'mine',
          expectedStrategyRevision: 1,
          themeProfile: SetValue('ember'),
        ),
        const StrategyPatchOp(
          opId: 'their',
          expectedStrategyRevision: 1,
          name: 'Theirs',
        ),
        const [],
      ),
    };
    for (final MapEntry(key: name, value: (mine, theirs, pages))
        in kinds.entries) {
      test(name, () async {
        final store = await drawn(startRows());
        await commit(store, mine);
        final server = Server()..rows = withOp(startRows(), theirs);
        await sendTo(store, server);
        expect(server.landed('mine'), isFalse);
        final replacement = renamed(mine, 'kept');
        expect(await keepMine(store, replacement), notYet(named: 2, held: 1));
        expect(await queued(store), ['mine']);
        await readServer(store, server.rows, pages: pages);
        expect(await keepMine(store, replacement), isNull);
        final kept = await entryOf(store, 'kept');
        expect(expectedOf(kept.op), 2);
        expect(
          kept.authored,
          isA<KeptOverServer>().having((kept) => kept.revision, 'revision', 2),
        );
        await sendTo(store, server);
        expect(server.landed('kept'), isTrue);
        await readServer(store, server.rows, pages: pages);
        expect(await queued(store), isEmpty);
      });
    }
  });

  test('a page restore is never taken as a keep-mine replacement', () async {
    final store = await drawn(startRows());
    await commit(
      store,
      movePatch('mine', x: 30, merge: drag),
      made: MadeChecked(),
    );
    final server = Server()
      ..rows = withOp(startRows(), movePatch('their-move', x: 70));
    await sendTo(store, server);
    await readServer(store, server.rows, pages: ['page-a']);
    expect(
      await keepMine(
        store,
        const PageRestoreOp(opId: 'kept', pagePublicId: 'page-a'),
      ),
      isA<OtherEntity>(),
    );
    expect(await queued(store), ['mine']);
  });
}
