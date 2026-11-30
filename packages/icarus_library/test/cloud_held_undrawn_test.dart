import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

Future<LibraryStore> drawn(
  StrategyRowSet rows, {
  MemoryStorage? storage,
}) async {
  final store = await openCloudStore(MemoryEngine(storage ?? MemoryStorage()));
  await addCloud(store, rows);
  return store;
}

Future<void> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAllAs(testAccount, strategyId, [
    op,
  ], seen: await seenIn(store)),
);

Future<void> sendTo(LibraryStore store, Server server) async {
  final sent = await claimAll(store);
  await recordAll(store, [
    for (final op in sent.ops)
      OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
  ]);
}

Future<PendingState> stateOf(LibraryStore store, String id) async =>
    (await syncOf(store)).views[id]!.state;

Future<List<String>> queued(LibraryStore store) async => [
  for (final entry in (await syncOf(store)).queue.entries) entry.id,
];

Future<ElementRow?> shown(LibraryStore store, String page, String id) async {
  final content = pageOf(await store.readPage(strategyId, page));
  return content.elements.where((row) => row.publicId == id).firstOrNull;
}

Future<({double x, double? rotation})> placed(LibraryStore store) async {
  final data =
      ((await shown(store, 'page-a', 'e1'))! as LiveElement).payload.data;
  final position = data['position']! as JsonObject;
  return (
    x: (position['dx']! as num).toDouble(),
    rotation: (data['rotation'] as num?)?.toDouble(),
  );
}

Matcher rejected(RejectionReason reason) => isA<NeedsUser>().having(
  (state) => state.reason,
  'reason',
  isA<RefusedByServer>().having(
    (reason) => reason.refusal,
    'refusal',
    isA<RejectedByServer>().having(
      (refusal) => refusal.reason,
      'reason',
      reason,
    ),
  ),
);

StrategyRowSet movedByTeammate(StrategyRowSet rows) =>
    withOp(rows, movePatch('their-move', x: 70));

void main() {
  group('a change recorded as a conflict is not drawn', () {
    test('a delete the server refuses as revision_mismatch against a '
        'teammate\'s move: the page shows their moved item and the queue '
        'holds my delete', () async {
      final store = await drawn(initialRows());
      await commit(store, elementDelete('mine'));
      expect(await shown(store, 'page-a', 'e1'), isA<DeletedElement>());
      final server = Server()..rows = movedByTeammate(initialRows());
      await sendTo(store, server);
      expect(
        await stateOf(store, 'mine'),
        rejected(RejectionReason.revisionMismatch),
      );
      await readServer(store, server.rows, pages: ['page-a']);
      expect(await shown(store, 'page-a', 'e1'), server.rows.element('e1'));
      expect(await queued(store), ['mine']);
      expect((await syncOf(store)).tally.attention, {
        Attention.rejectedByServer: 1,
      });
    });

    test('a move refused with a turn queued on it: the page draws the turn '
        'over the teammate\'s item, the same from disk as from memory, and '
        'Use theirs leaves the page on theirs with nothing of mine '
        'queued', () async {
      final storage = MemoryStorage();
      final store = await drawn(initialRows(), storage: storage);
      await commit(store, movePatch('mine', x: 30));
      expect(await placed(store), (x: 30.0, rotation: null));
      await commit(
        store,
        ElementPatchOp(
          opId: 'turn',
          elementPublicId: 'e1',
          expectedElementRevision: 2,
          merge: FieldMerge(fields: const ['rotation']),
          payload: agentPayload('e1', const {'rotation': 45}),
        ),
      );
      expect(await placed(store), (x: 30.0, rotation: 45.0));
      final server = Server()..rows = movedByTeammate(initialRows());
      await sendTo(store, server);
      expect(
        await stateOf(store, 'mine'),
        rejected(RejectionReason.revisionMismatch),
      );
      await readServer(store, server.rows, pages: ['page-a']);
      expect(await queued(store), ['mine', 'turn']);
      expect(await placed(store), (x: 70.0, rotation: 45.0));
      await store.close();
      final reopened = await openCloudStore(MemoryEngine(storage));
      expect(await placed(reopened), (x: 70.0, rotation: 45.0));
      savedValue(
        await reopened.record(testAccount, strategyId, [
          const UserUsedCloud('mine'),
        ]),
      );
      expect(await queued(reopened), isEmpty);
      expect(await placed(reopened), (x: 70.0, rotation: null));
      expect(await shown(reopened, 'page-a', 'e1'), server.rows.element('e1'));
    });

    test('an edit of another item made while my delete is held is sent and '
        'lands', () async {
      final store = await drawn(initialRows());
      await commit(store, elementDelete('mine'));
      final server = Server()..rows = movedByTeammate(initialRows());
      await sendTo(store, server);
      await readServer(store, server.rows, pages: ['page-a']);
      await commit(store, movePatch('other', elementId: 'e2', x: 5));
      await sendTo(store, server);
      expect(server.landed('other'), isTrue);
      expect(await queued(store), ['mine']);
    });

    test('a whole write the queue only asks about because the row changed '
        'unseen stays drawn until the player answers, and draws the same '
        'after a restart', () async {
      final storage = MemoryStorage();
      final store = await drawn(initialRows(), storage: storage);
      final server = Server()
        ..rows = withOp(
          initialRows(),
          ElementPatchOp(
            opId: 'their-turn',
            elementPublicId: 'e1',
            expectedElementRevision: 1,
            payload: agentPayload('e1', const {'rotation': 90}),
          ),
        );
      await commit(
        store,
        movePatch('drag', x: 40, merge: FieldMerge(fields: const ['position'])),
      );
      await sendTo(store, server);
      await commit(store, movePatch('drop', x: 70, expected: 2));
      await readServer(store, server.rows, pages: ['page-a']);
      expect(await stateOf(store, 'drop'), const NeedsUser(ChangedUnseen()));
      expect(await placed(store), (x: 70.0, rotation: null));
      expect(await queued(store), ['drop']);
      await store.close();
      final reopened = await openCloudStore(MemoryEngine(storage));
      expect(await placed(reopened), (x: 70.0, rotation: null));
      expect(await queued(reopened), ['drop']);
    });

    test('a delete whose answer was lost is unanswered and stays drawn, '
        'the same after a restart', () async {
      final storage = MemoryStorage();
      final store = await drawn(initialRows(), storage: storage);
      await commit(store, elementDelete('mine'));
      final sent = await claimAll(store);
      await recordAll(store, [
        TransportFailed(
          sent.attempt,
          TransportFailure.network,
          at: fixedClock(),
        ),
      ]);
      expect(await stateOf(store, 'mine'), isA<Unanswered>());
      expect(await shown(store, 'page-a', 'e1'), isA<DeletedElement>());
      await store.close();
      final reopened = await openCloudStore(MemoryEngine(storage));
      expect(await stateOf(reopened, 'mine'), isA<Unanswered>());
      expect(await shown(reopened, 'page-a', 'e1'), isA<DeletedElement>());
    });
  });
}
