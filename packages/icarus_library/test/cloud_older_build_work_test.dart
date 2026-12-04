import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

Future<(LibraryStore, Server)> teammateMovedE1() async {
  final store = await openCloudStore(MemoryEngine(MemoryStorage()));
  await addCloud(store, initialRows());
  final server = Server()
    ..rows = withOp(initialRows(), movePatch('their-move', x: 70));
  await readServer(store, server.rows, pages: ['page-a']);
  return (store, server);
}

Future<List<String>> answersOf(
  LibraryStore store,
  List<StrategyOp> ops,
) async => [
  for (final answer in savedValue(
    await store.commitEachAs(
      testAccount,
      strategyId,
      ops,
      seen: await seenIn(store),
      made: MadeByAnOlderBuild(),
    ),
  ))
    switch (answer) {
      ChangeWritten() => 'written ${answer.opId}',
      ChangeAlreadyStored() => 'already stored ${answer.opId}',
      ChangeHeldForUser(:final reason) => 'held ${answer.opId}: ${reason.name}',
      ChangeLeftToServer(:final refusedHere) =>
        'left to the server ${answer.opId}: ${refusedHere.reason.name}',
    },
];

Future<void> sendTo(LibraryStore store, Server server) async {
  final sent = await claimAll(store);
  await recordAll(store, [
    for (final op in sent.ops)
      OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
  ]);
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

void main() {
  test('a whole write an older build made on a revision the store has moved '
      'past is refused by a checked commit, and queued by one made by an '
      'older build: it is sent as it was made and refused again by the '
      'server, for the player to decide', () async {
    final (store, server) = await teammateMovedE1();
    final old = movePatch('old-move', x: 30);
    expect(
      await store.commitAllAs(
        testAccount,
        strategyId,
        [old],
        seen: await seenIn(store),
        made: MadeChecked(),
      ),
      isA<Refused<List<Committed>, CommitRefusal>>(),
    );
    expect(await queued(store), isEmpty);

    expect(await answersOf(store, [old]), [
      'left to the server old-move: revisionMismatch',
    ]);
    expect(await queued(store), ['old-move']);
    final entry = await entryOf(store, 'old-move');
    expect(entry.op.toJson(), old.toJson());
    expect(entry.madeAs, MadeAs.checked);

    await sendTo(store, server);
    expect(server.landed('old-move'), isFalse);
    expect(
      await stateOf(store, 'old-move'),
      isA<NeedsUser>().having(
        (state) => state.reason,
        'reason',
        isA<RefusedByServer>().having(
          (reason) => (reason.refusal as RejectedByServer).reason,
          'reason',
          RejectionReason.revisionMismatch,
        ),
      ),
    );
    expect(xOf(server.rows.element('e1')), 70);
  });

  test('a change to an item the store has never read is queued and lands when '
      'sent', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final server = Server()
      ..rows = withOp(initialRows(), elementAdd('their-add'));
    final old = movePatch('old-move', elementId: 'e9', x: 40, pageId: 'page-a');

    expect(await answersOf(store, [old]), [
      'left to the server old-move: notFound',
    ]);
    expect(await queued(store), ['old-move']);
    await sendTo(store, server);
    expect(server.landed('old-move'), isTrue);
    expect(xOf(server.rows.element('e9')), 40);
  });

  test('a change the store already holds from the server, as after an older '
      'build\'s answer was lost, queues nothing', () async {
    final (store, _) = await teammateMovedE1();
    expect(await answersOf(store, [movePatch('their-move', x: 70)]), [
      'already stored their-move',
    ]);
    expect(await queued(store), isEmpty);
  });

  test('changes that still apply are written and go out checked, in the order '
      'given', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final server = Server();

    expect(
      await answersOf(store, [
        elementAdd('old-add'),
        movePatch('old-move', elementId: 'e2', x: 25),
      ]),
      ['written old-add', 'written old-move'],
    );
    expect(await queued(store), ['old-add', 'old-move']);
    expect((await entryOf(store, 'old-add')).madeAs, MadeAs.checked);
    expect((await entryOf(store, 'old-move')).madeAs, MadeAs.checked);
    await sendTo(store, server);
    expect(server.landed('old-add'), isTrue);
    expect(server.landed('old-move'), isTrue);
  });

  test('two field edits an older build left on one item stay two entries, '
      'each with its own op ID, so a later launch finds both', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final drag = FieldMerge(fields: const ['position']);

    expect(
      await answersOf(store, [
        movePatch('old-first', x: 20, pageId: 'page-a', merge: drag),
        movePatch('old-then', x: 30, pageId: 'page-a', merge: drag),
      ]),
      ['written old-first', 'written old-then'],
    );
    expect(await queued(store), ['old-first', 'old-then']);
  });

  test('an older build\'s send is kept as a sent attempt under its client, '
      'so the op goes out again under that client', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final at = DateTime.utc(2026, 11, 20, 9);

    await store.commitEachAs(
      testAccount,
      strategyId,
      [movePatch('old-move', elementId: 'e2', x: 25)],
      seen: await seenIn(store),
      made: MadeByAnOlderBuild(
        sent: {
          'old-move': SentByAnOlderBuild(
            'old-move',
            clientId: 'old-client',
            at: at,
          ),
        },
      ),
    );
    final attempt = (await syncOf(store)).queue.attempts.values.single;
    expect(attempt.clientId, 'old-client');
    expect(attempt.ops.single.opId, 'old-move');
    expect(
      await stateOf(store, 'old-move'),
      isA<Unanswered>().having(
        (state) => state.clientId,
        'client',
        'old-client',
      ),
    );
    expect(
      (await claimAll(store, client: 'old-client')).ops.single.opId,
      'old-move',
    );
  });

  test('a delete of an item the store holds no row for is left to the '
      'server, never taken as already stored', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());

    expect(
      await answersOf(store, [elementDelete('old-delete', elementId: 'e9')]),
      ['left to the server old-delete: notFound'],
    );
    expect(await queued(store), ['old-delete']);
  });

  test('a delete of an item the store holds as deleted is left to the server, '
      'which may have it back', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, withOp(initialRows(), elementDelete('their-delete')));

    expect(await answersOf(store, [elementDelete('old-delete')]), [
      'left to the server old-delete: notFound',
    ]);
    expect(await queued(store), ['old-delete']);
  });

  test('an edit an older build sent is never held at commit: it is left to '
      'the server, whose replay under that build\'s client says whether it '
      'landed', () async {
    final (store, _) = await teammateMovedE1();
    final drag = movePatch(
      'old-drag',
      x: 30,
      pageId: 'page-a',
      merge: FieldMerge(
        fields: const ['position'],
        base: {
          'position': {'dx': 0.0, 'dy': 0},
        },
      ),
    );

    expect(
      [
        for (final answer in savedValue(
          await store.commitEachAs(
            testAccount,
            strategyId,
            [drag],
            seen: await seenIn(store),
            made: MadeByAnOlderBuild(
              sent: {
                'old-drag': SentByAnOlderBuild(
                  'old-drag',
                  clientId: 'old-client',
                  at: DateTime.utc(2026, 11, 20, 9),
                ),
              },
            ),
          ),
        ))
          answer.runtimeType,
      ],
      [ChangeLeftToServer],
    );
    expect(
      await stateOf(store, 'old-drag'),
      isA<Unanswered>().having(
        (state) => state.clientId,
        'client',
        'old-client',
      ),
    );
  });
}
