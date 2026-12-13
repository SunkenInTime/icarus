import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/summary.dart' show PageTally;
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

Future<void> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAs(testAccount, strategyId, op, seen: await seenIn(store)),
);

Future<LiveElement> drawnOn(LibraryStore store, String page) async => pageOf(
  await store.readPage(strategyId, page),
).elements.whereType<LiveElement>().first;

ElementPatchOp moveTo(String opId, LiveElement row, String page) =>
    ElementPatchOp(
      opId: opId,
      elementPublicId: row.publicId,
      expectedElementRevision: row.revision,
      pagePublicId: page,
      payload: row.payload,
      sortIndex: 0,
    );

void main() {
  for (final (told, by) in <(String, ArrivedBase Function(StrategyRowSet))>[
    ('a page-gone answer', (_) => const PageGone('copy-1')),
    ('a page list without the copy', headerReadOf),
  ]) {
    test('I copy page A, move a copied item to page B and page B\'s item into '
        'the copy; a teammate deletes the copy, I learn it by $told, and the '
        'library list counts page B as the page draws it', () async {
      final server = Server();
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, server.rows);
      await commit(
        store,
        pageAdd(
          'copy',
          'copy-1',
          copyFrom: 'page-a',
          expected: server.rows.strategy.revision,
        ),
      );
      final sent = effectsOf(
        await recordAll(store, [
          BatchClaimed(clientId: clientId, opIds: ['copy'], at: fixedClock()),
        ]),
      ).whereType<SendBatch>().single;
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
      await commit(
        store,
        moveTo('out', await drawnOn(store, 'copy-1'), 'page-b'),
      );
      final item = pageOf(await store.readPage(strategyId, 'page-b')).elements
          .whereType<LiveElement>()
          .singleWhere((row) => row.publicId == 'e3');
      await commit(store, moveTo('in', item, 'copy-1'));
      server.rows = withOp(
        server.rows,
        pageDelete(
          'their-drop',
          'copy-1',
          expected: server.rows.strategy.revision,
        ),
      );
      await recordAll(store, [await arrivalIn(store, by(server.rows))]);
      final listed = listOf(store).strategies.single.tallies['page-b'];
      final page = pageOf(await store.readPage(strategyId, 'page-b'));
      expect(
        listed?.toJson(),
        PageTally.count(
          elements: page.elements,
          lineupGroups: page.lineupGroups,
          damaged: page.unplaced.length,
          newer: page.unknownKinds.length,
        ).toJson(),
      );
    });
  }

  test('a teammate moves an item I deleted onto page B, I delete page B, and '
      'when my page delete lands the library list counts page B as the page '
      'draws it', () async {
    final server = Server();
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, server.rows);
    final item = await drawnOn(store, 'page-a');
    await commit(
      store,
      elementDelete(
        'drop-item',
        elementId: item.publicId,
        expected: item.revision,
      ),
    );
    server.rows = withOp(server.rows, moveTo('their-move', item, 'page-b'));
    await commit(
      store,
      pageDelete(
        'drop-page',
        'page-b',
        expected: server.rows.strategy.revision,
      ),
    );
    final sent = effectsOf(
      await recordAll(store, [
        BatchClaimed(
          clientId: clientId,
          opIds: ['drop-page'],
          at: fixedClock(),
        ),
      ]),
    ).whereType<SendBatch>().single;
    await readServer(store, server.rows);
    expect(
      pageOf(
        await store.readPage(strategyId, 'page-b'),
      ).elements.singleWhere((row) => row.publicId == item.publicId),
      isA<DeletedElement>(),
    );
    await recordAll(store, [
      for (final op in sent.ops)
        OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
    ]);
    final listed = listOf(store).strategies.single.tallies['page-b'];
    final page = pageOf(await store.readPage(strategyId, 'page-b'));
    expect(
      (listed ?? PageTally.empty).toJson(),
      PageTally.count(
        elements: page.elements,
        lineupGroups: page.lineupGroups,
        damaged: page.unplaced.length,
        newer: page.unknownKinds.length,
      ).toJson(),
    );
  });
}
