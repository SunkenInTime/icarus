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

const asDrawnNow = Object();

Future<Version?> drawnVersion(LibraryStore store, StrategyOp op) async =>
    serverVersionAsDrawn((await syncOf(store)).queue, checkTargetOf(op));

Version born(int revision) => Version(revision, life: fixtureLife);

FieldMerge dragFrom(double x) => FieldMerge(
  fields: const ['position'],
  base: {
    'position': {'dx': x, 'dy': 0},
  },
);

Future<Inapplicable?> keepMine(
  LibraryStore store,
  StrategyOp replacement, {
  String opId = 'mine',
  Object? shown = asDrawnNow,
  List<QueueEvent> before = const [],
}) async {
  final shownVersion = identical(shown, asDrawnNow)
      ? await drawnVersion(store, replacement)
      : shown as Version?;
  final recorded = await recordAll(store, [
    ...before,
    UserKeptMine(
      opId,
      replacement,
      authored: const AuthoredNoRow(),
      shownVersion: shownVersion,
    ),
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

const contentUnread = DeviceFailure('page content is unreadable for this test');

final class ContentFailingLease extends ForwardingLease {
  ContentFailingLease(super.inner, this.failing);

  final bool Function() failing;

  @override
  Future<Stored<List<StoredEntry>>> entries(String area, String prefix) async =>
      prefix.startsWith('content/') && failing()
      ? const StorageFailed(contentUnread)
      : super.entries(area, prefix);
}

final refusedAsFieldConflict = isA<NeedsUser>().having(
  (state) => state.reason,
  'reason',
  isA<RefusedByServer>().having(
    (reason) => (reason.refusal as RejectedByServer).reason,
    'reason',
    RejectionReason.fieldConflict,
  ),
);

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
        'is read again keep mine is not yet allowed and writes nothing, even '
        'with the screen\'s base supplied; after it, mine lands over the row '
        'the player sees', () async {
      final (store, server) = await myDragRefused();
      server.rows = withOp(
        server.rows,
        movePatch('their-back', x: 0, expected: 2),
      );
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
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
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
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

    test('a later move of the same field queued behind the held one does not '
        'supply the base: keep mine lands over the teammate\'s position, and '
        'the later move, made on their position, is sent on its own and asked '
        'about with its own face', () async {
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
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(5)),
        ),
        isNull,
      );
      expect(await queued(store), ['kept', 'next']);
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
      final sent = await claimAll(store);
      expect(sent.ops.map((op) => op.opId), ['kept']);
      await recordAll(store, [
        OpAnswered(
          sent.attempt,
          server.apply(clientId, sent.ops.single),
          point: tick(),
        ),
      ]);
      expect(server.landed('kept'), isTrue);
      expect(xOf(server.rows.element('e1')), 30);
      expect(await queued(store), ['next']);
      expect(await stateOf(store, 'next'), const Waiting());
      final after = await claimAll(store);
      expect(after.ops.map((op) => op.opId), ['next']);
      await recordAll(store, [
        OpAnswered(
          after.attempt,
          server.apply(clientId, after.ops.single),
          point: tick(),
        ),
      ]);
      expect(
        ((after.ops.single as ElementPatchOp).merge!.base!['position']!
            as JsonObject)['dx'],
        70,
      );
      expect(server.landed('next'), isFalse);
      expect(xOf(server.rows.element('e1')), 30);
      expect(await queued(store), ['next']);
      expect(await stateOf(store, 'next'), refusedAsFieldConflict);
      expect(await sendable(store), isEmpty);
    });

    test('a page result earlier in the same record call is the base keep mine '
        'reads, when it is the row the player was shown', () async {
      final (store, server) = await myDragRefused();
      await recordAll(store, [
        await arrivalIn(store, headerReadOf(server.rows)),
      ]);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
          shown: born(2),
          before: [await arrivalIn(store, pageReadOf(server.rows, 'page-a'))],
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
      await sendTo(store, server);
      expect(server.landed('kept'), isTrue);
      expect(xOf(server.rows.element('e1')), 30);
    });

    test('a newer teammate edit taken earlier in the same record call is not '
        'written over: keep mine answers that the row changed again, and goes '
        'ahead once the player is shown it', () async {
      final store = await drawn(startRows());
      await commit(store, movePatch('mine', x: 30));
      final server = Server()
        ..rows = withOp(startRows(), movePatch('their-move', x: 70));
      await sendTo(store, server);
      await readServer(store, server.rows, pages: ['page-a']);
      final shown = await drawnVersion(store, movePatch('kept'));
      expect(shown, born(2));
      server.rows = withOp(
        server.rows,
        movePatch('their-again', x: 90, expected: 2),
      );
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2),
          shown: shown,
          before: [await arrivalIn(store, pageReadOf(server.rows, 'page-a'))],
        ),
        isA<RowChangedAgain>()
            .having((why) => why.opId, 'opId', 'mine')
            .having((why) => why.shown, 'shown', born(2))
            .having((why) => why.held, 'held', born(3)),
      );
      expect((await syncOf(store)).queue.entries, before);
      expect(await sendable(store), isEmpty);
      expect(xOf(server.rows.element('e1')), 90);
      expect(
        await keepMine(store, movePatch('kept', x: 30, expected: 2)),
        isNull,
      );
      final kept = await entryOf(store, 'kept');
      expect(expectedOf(kept.op), 3);
      await sendTo(store, server);
      expect(server.landed('kept'), isTrue);
      expect(xOf(server.rows.element('e1')), 30);
    });

    test('the teammate moves the item away and back to the shown position at '
        'a newer revision before the press: the keep answers that the row '
        'changed again, since the version differs', () async {
      final (store, server) = await myDragRefused();
      await readServer(store, server.rows, pages: ['page-a']);
      final shown = await drawnVersion(store, movePatch('kept'));
      expect(shown, born(2));
      server.rows = withOp(
        withOp(server.rows, movePatch('their-away', x: 90, expected: 2)),
        movePatch('their-back', x: 70, expected: 3),
      );
      await readServer(store, server.rows, pages: ['page-a']);
      expect(xOf(server.rows.element('e1')), 70);
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(70)),
          shown: shown,
        ),
        isA<RowChangedAgain>()
            .having((why) => why.shown, 'shown', born(2))
            .having((why) => why.held, 'held', born(4)),
      );
      expect((await syncOf(store)).queue.entries, before);
      expect(await sendable(store), isEmpty);
      expect(server.landed('kept'), isFalse);
    });

    test('a keep that says nothing was shown is refused while the store holds '
        'a row', () async {
      final (store, server) = await myDragRefused();
      await readServer(store, server.rows, pages: ['page-a']);
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(70)),
          shown: null,
        ),
        isA<RowChangedAgain>()
            .having((why) => why.shown, 'shown', isNull)
            .having((why) => why.held, 'held', born(2)),
      );
      expect((await syncOf(store)).queue.entries, before);
      expect(await sendable(store), isEmpty);
    });

    test('after a teammate moves the item again past the read, the kept move '
        'is refused by the server\'s field check, and pressing again waits '
        'for the read that refusal owes', () async {
      final (store, server) = await myDragRefused();
      await readServer(store, server.rows, pages: ['page-a']);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(70)),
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
      expect(await stateOf(store, 'kept'), refusedAsFieldConflict);
      expect(
        await keepMine(
          store,
          movePatch('again', x: 30, expected: 3, merge: dragFrom(70)),
          opId: 'kept',
        ),
        isA<RowNotReadYet>()
            .having((why) => why.named, 'named', born(3))
            .having((why) => why.held, 'held', born(2)),
      );
      expect(await queued(store), ['kept']);
      expect(await sendable(store), isEmpty);
      expect(server.landed('again'), isFalse);
      expect(xOf(server.rows.element('e1')), 90);
    });

    test('the not-yet answer is typed and stores nothing; the refusal owes '
        'its page a read, which is still owed after a reopen with the '
        'strategy never opened, and keep mine goes ahead once that read '
        'alone arrives', () async {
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
      expect(
        owedReads((await syncOf(store)).queue),
        contains(const PageResult('page-a')),
      );
      final before = await entryOf(store, 'mine');
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
        ),
        notYet(named: 2, held: 1),
      );
      expect(await queued(store), ['mine']);
      expect(await entryOf(store, 'mine'), before);
      expect(await stateOf(store, 'mine'), refusedAsFieldConflict);
      expect(await sendable(store), isEmpty);
      await store.close();
      store = await openCloudStore(MemoryEngine(storage));
      expect(await entryOf(store, 'mine'), before);
      await recordAll(store, [const AppRestarted(build: build)]);
      final queue = (await syncOf(store)).queue;
      expect(owedReads(queue), contains(const PageResult('page-a')));
      expect(resultsNeeded(queue, now), contains(const PageResult('page-a')));
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
        ),
        notYet(named: 2, held: 1),
      );
      expect(await stateOf(store, 'mine'), refusedAsFieldConflict);
      await recordAll(store, [
        await arrivalIn(store, pageReadOf(server.rows, 'page-a')),
      ]);
      expect(owedReads((await syncOf(store)).queue), isEmpty);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
      await sendTo(store, server);
      expect(server.landed('kept'), isTrue);
    });

    test('a page read that fails once while keep mine looks for its base '
        'answers with the store\'s failure and writes nothing', () async {
      final storage = MemoryStorage();
      var failures = 0;
      Future<LibraryStore> open() => openCloudStore(
        WrappingEngine(
          MemoryEngine(storage),
          (lease) => ContentFailingLease(lease, () {
            if (failures == 0) return false;
            failures--;
            return true;
          }),
        ),
      );
      var store = await open();
      await addCloud(store, startRows());
      await commit(
        store,
        movePatch('mine', x: 30, merge: drag),
        made: MadeChecked(),
      );
      final server = Server()
        ..rows = withOp(startRows(), movePatch('their-move', x: 70));
      await sendTo(store, server);
      await readServer(store, server.rows, pages: ['page-a']);
      final before = await entryOf(store, 'mine');
      await store.close();
      store = await open();
      failures = 1;
      final result = await store.record(testAccount, strategyId, [
        UserKeptMine(
          'mine',
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(70)),
          authored: const AuthoredNoRow(),
          shownVersion: born(2),
        ),
      ]);
      expect(failures, 0);
      expect(
        result,
        isA<NotSaved<Recorded, CommitRefusal>>().having(
          (saved) => saved.failure,
          'failure',
          contentUnread,
        ),
      );
      expect(await queued(store), ['mine']);
      expect(await entryOf(store, 'mine'), before);
      expect(await stateOf(store, 'mine'), refusedAsFieldConflict);
      expect(
        await keepMine(
          store,
          movePatch('kept', x: 30, expected: 2, merge: dragFrom(70)),
        ),
        isNull,
      );
      expect(await entryOf(store, 'kept'), keptAt(2, base: 70));
    });

    test('a replacement that names another page is refused before anything '
        'is written', () async {
      final (store, server) = await myDragRefused();
      await readServer(store, server.rows, pages: ['page-a']);
      final before = (await syncOf(store)).queue.entries;
      expect(
        await keepMine(
          store,
          movePatch(
            'kept',
            x: 30,
            expected: 2,
            pageId: 'page-b',
            merge: dragFrom(70),
          ),
        ),
        isA<ReplacementOutOfScope>().having((why) => why.opId, 'opId', 'kept'),
      );
      expect((await syncOf(store)).queue.entries, before);
    });
  });

  test('while the refusal\'s read is owed, another edit on its page is drawn '
      'at once and waits for the read, shown as waiting or offline and never '
      'as sending, and goes once the read arrives', () async {
    final (store, server) = await myDragRefused();
    await commit(
      store,
      movePatch('other', elementId: 'e2', x: 40),
      made: MadeChecked(),
    );
    final other = (await syncOf(store)).views['other']!;
    expect(other.holds, [const AwaitingResult(PageResult('page-a'))]);
    expect(other.sendable, isFalse);
    expect(
      xOf(
        pageOf(
          await store.readPage(strategyId, 'page-a'),
        ).elements.firstWhere((row) => row.publicId == 'e2'),
      ),
      40,
    );
    Face? face(CloudStrategy cloud, Network network) => switch (syncStateOf(
      OwnedBy(testAccount),
      cloud.tally,
      network: network,
      signedIn: SignedInAs(testAccount),
    )) {
      Outstanding(:final face) => face,
      AllSaved() => null,
    };
    var cloud = await syncOf(store);
    expect(cloud.tally.waiting, {Underway.awaitingResult: 1});
    expect(face(cloud, Network.online), Face.needsYou);
    await recordAll(store, [const UserDiscarded('mine')]);
    cloud = await syncOf(store);
    expect(cloud.tally.waiting, {Underway.awaitingResult: 1});
    expect(face(cloud, Network.online), Face.awaitingResult);
    expect(face(cloud, Network.offline), Face.offline);
    expect(await sendable(store), isEmpty);
    await recordAll(store, [
      await arrivalIn(store, pageReadOf(server.rows, 'page-a')),
    ]);
    expect(await sendable(store), ['other']);
    await sendTo(store, server);
    expect(server.landed('other'), isTrue);
  });

  test('a second refusal on the same page while its read is owed adds to the '
      'one debt: a read taken before the second refusal that does not show '
      'its row does not pay it, one read after both does; an edit on that '
      'page cannot be sent meanwhile, so only work already in flight can be '
      'refused again', () async {
    final store = await drawn(startRows());
    await commit(
      store,
      movePatch('mine', x: 30, merge: drag),
      made: MadeChecked(),
    );
    await commit(
      store,
      movePatch('second', elementId: 'e2', x: 40, merge: drag),
      made: MadeChecked(),
    );
    final server = Server()
      ..rows = withOp(
        withOp(startRows(), movePatch('their-move', x: 70)),
        movePatch('their-e2', elementId: 'e2', x: 80),
      );
    final sent = await claimAll(store);
    expect(sent.ops.map((op) => op.opId), ['mine', 'second']);
    final answers = [for (final op in sent.ops) server.apply(clientId, op)];
    await recordAll(store, [
      OpAnswered(sent.attempt, answers.first, point: tick()),
    ]);
    expect(owedReads((await syncOf(store)).queue), {
      const PageResult('page-a'),
    });
    final early = tick();
    await recordAll(store, [
      OpAnswered(sent.attempt, answers.last, point: tick()),
    ]);
    expect(owedReads((await syncOf(store)).queue), {
      const PageResult('page-a'),
    });
    await commit(store, movePatch('third', elementId: 'e1', x: 5, expected: 2));
    final third = (await syncOf(store)).views['third']!;
    expect(third.holds, contains(const AwaitingResult(PageResult('page-a'))));
    expect(third.sendable, isFalse);
    final session = (await syncOf(store)).queue.session.number;
    await recordAll(store, [
      BaseArrived(
        pageReadOf(
          withOp(startRows(), movePatch('their-move', x: 70)),
          'page-a',
        ),
        session: session,
        point: early,
      ),
    ]);
    expect(owedReads((await syncOf(store)).queue), {
      const PageResult('page-a'),
    });
    expect(
      await keepMine(
        store,
        movePatch('kept-second', elementId: 'e2', x: 40, expected: 2),
        opId: 'second',
      ),
      isA<RowNotReadYet>(),
    );
    await recordAll(store, [
      await arrivalIn(store, pageReadOf(server.rows, 'page-a')),
    ]);
    expect(owedReads((await syncOf(store)).queue), isEmpty);
    expect(
      await keepMine(
        store,
        movePatch('kept-second', elementId: 'e2', x: 40, expected: 2),
        opId: 'second',
      ),
      isNull,
    );
    expect(
      await keepMine(store, movePatch('kept', x: 30, expected: 2)),
      isNull,
    );
  });

  test('a purged item: once the read the refusal owes arrives without the '
      'row, keep mine answers that the item is gone, the same after a '
      'reopen', () async {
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
    server.rows = withOp(
      server.rows,
      elementDelete('their-delete', expected: 2),
    );
    server.purgeTombstone('e1');
    expect(server.rows.element('e1'), isNull);
    expect(
      await keepMine(
        store,
        movePatch('kept', x: 30, expected: 2, merge: dragFrom(0)),
      ),
      notYet(named: 2, held: 1),
    );
    await readServer(store, server.rows, pages: ['page-a']);
    final before = await entryOf(store, 'mine');
    final gone = isA<RowGone>()
        .having((why) => why.opId, 'opId', 'mine')
        .having((why) => why.held, 'held', isNull);
    expect(
      await keepMine(store, movePatch('kept', x: 30, expected: 2, merge: drag)),
      gone,
    );
    expect(await entryOf(store, 'mine'), before);
    await store.close();
    store = await openCloudStore(MemoryEngine(storage));
    await recordAll(store, [const AppRestarted(build: build)]);
    expect(
      await keepMine(store, movePatch('kept', x: 30, expected: 2, merge: drag)),
      gone,
    );
    expect(await queued(store), ['mine']);
  });

  group('keep mine over an item the read shows deleted answers that the item '
      'is gone and writes nothing', () {
    final linkNotes = FieldMerge(fields: const ['links/g1-k']);
    LineupGroupPatchOp notes(String opId, String text, {int expected = 1}) =>
        LineupGroupPatchOp(
          opId: opId,
          lineupPublicId: 'g1',
          expectedLineupRevision: expected,
          payload: lineupPayload('g1', notes: text),
          merge: linkNotes,
        );
    final kinds =
        <
          String,
          ({
            StrategyOp mine,
            StrategyOp theirs,
            StrategyOp deleted,
            StrategyOp kept,
          })
        >{
          'an item dragged': (
            mine: movePatch('mine', x: 30, merge: drag),
            theirs: movePatch('their', x: 70),
            deleted: elementDelete('their-delete', expected: 2),
            kept: movePatch('kept', x: 30, expected: 3, merge: dragFrom(70)),
          ),
          'an item moved whole': (
            mine: movePatch('mine', x: 30),
            theirs: movePatch('their', x: 70),
            deleted: elementDelete('their-delete', expected: 2),
            kept: movePatch('kept', x: 30, expected: 3),
          ),
          'an item reordered': (
            mine: const ElementReorderOp(
              opId: 'mine',
              elementPublicId: 'e1',
              pagePublicId: 'page-a',
              sortIndex: 5,
              expectedElementRevision: 1,
            ),
            theirs: movePatch('their', x: 70),
            deleted: elementDelete('their-delete', expected: 2),
            kept: const ElementReorderOp(
              opId: 'kept',
              elementPublicId: 'e1',
              pagePublicId: 'page-a',
              sortIndex: 5,
              expectedElementRevision: 3,
            ),
          ),
          'a lineup edited by field': (
            mine: notes('mine', 'mine'),
            theirs: LineupGroupPatchOp(
              opId: 'their',
              lineupPublicId: 'g1',
              expectedLineupRevision: 1,
              payload: lineupPayload('g1', notes: 'theirs'),
            ),
            deleted: const LineupGroupDeleteOp(
              opId: 'their-delete',
              lineupPublicId: 'g1',
              pagePublicId: 'page-a',
              expectedLineupRevision: 2,
            ),
            kept: notes('kept', 'mine', expected: 3),
          ),
          'a lineup reordered': (
            mine: const LineupGroupReorderOp(
              opId: 'mine',
              lineupPublicId: 'g1',
              pagePublicId: 'page-a',
              sortIndex: 5,
              expectedLineupRevision: 1,
            ),
            theirs: LineupGroupPatchOp(
              opId: 'their',
              lineupPublicId: 'g1',
              expectedLineupRevision: 1,
              payload: lineupPayload('g1', notes: 'theirs'),
            ),
            deleted: const LineupGroupDeleteOp(
              opId: 'their-delete',
              lineupPublicId: 'g1',
              pagePublicId: 'page-a',
              expectedLineupRevision: 2,
            ),
            kept: const LineupGroupReorderOp(
              opId: 'kept',
              lineupPublicId: 'g1',
              pagePublicId: 'page-a',
              sortIndex: 5,
              expectedLineupRevision: 3,
            ),
          ),
        };
    for (final MapEntry(key: name, value: kind) in kinds.entries) {
      test(name, () async {
        final store = await drawn(startRows());
        await commit(store, kind.mine, made: MadeChecked());
        final server = Server()..rows = withOp(startRows(), kind.theirs);
        await sendTo(store, server);
        expect(server.landed('mine'), isFalse);
        server.rows = withOp(server.rows, kind.deleted);
        await readServer(store, server.rows, pages: ['page-a']);
        final before = await entryOf(store, 'mine');
        final why = await keepMine(store, kind.kept);
        expect(
          why,
          isA<RowGone>()
              .having((why) => why.opId, 'opId', 'mine')
              .having((why) => why.held?.revisionOnTheWire, 'held', 3),
        );
        expect(await queued(store), ['mine']);
        expect(await entryOf(store, 'mine'), before);
        expect(await sendable(store), isEmpty);
        expect(server.landed('kept'), isFalse);
      });
    }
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
}
