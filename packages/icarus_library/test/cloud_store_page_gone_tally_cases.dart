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

  test('I reorder page B first, add page C, delete page A and then an item on '
      'page B; a teammate moves that item to page A and deletes page B; '
      'discarding page C brings page A back, and the library list counts it '
      'without the item', () async {
    final server = Server();
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, server.rows);
    final item = await drawnOn(store, 'page-b');
    await commit(
      store,
      const PageReorderOp(
        opId: 'first',
        pagePublicId: 'page-b',
        sortIndex: 0,
        expectedStrategyRevision: 1,
      ),
    );
    final sent = await claimAll(store);
    await commit(store, pageAdd('add-c', 'page-c', expected: 2));
    await commit(store, pageDelete('drop-a', 'page-a', expected: 3));
    await commit(
      store,
      elementDelete('drop-item', elementId: item.publicId, pageId: 'page-b'),
    );
    await recordAll(store, [
      OpAnswered(
        sent.attempt,
        server.apply(clientId, sent.ops.single),
        point: tick(),
      ),
    ]);
    server.rows = withOp(server.rows, moveTo('move', item, 'page-a'));
    server.rows = withOp(
      server.rows,
      pageDelete('drop-b', 'page-b', expected: 2),
    );
    await readServer(store, server.rows, pages: ['page-a']);
    await recordAll(store, [const UserDiscarded('add-c')]);
    final listed = listOf(store).strategies.single.itemCount;
    final page = pageOf(await store.readPage(strategyId, 'page-a'));
    expect(page.elements.whereType<LiveElement>(), hasLength(2));
    expect(listed, 2);
  });

  test('I delete page A and an item on it; a teammate adding page C hides '
      'page A and deleting page C brings it back, and the library list counts '
      'it without the item', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    var rows = initialRows();
    await addCloud(store, rows);
    await commit(store, pageDelete('drop-a', 'page-a'));
    rows = withOp(
      rows,
      const PagePatchOp(
        opId: 'rename',
        pagePublicId: 'page-a',
        expectedPageRevision: 1,
        name: 'Renamed',
      ),
    );
    rows = withOp(rows, pageDelete('drop-b', 'page-b'));
    await readServer(store, rows, pages: const []);
    await commit(store, elementDelete('drop-item'));
    rows = withOp(rows, pageAdd('add-c', 'page-c', expected: 2));
    await readServer(store, rows, pages: ['page-a']);
    rows = withOp(rows, pageDelete('drop-c', 'page-c', expected: 3));
    await readServer(store, rows, pages: const []);
    final listed = listOf(store).strategies.single.itemCount;
    final page = pageOf(await store.readPage(strategyId, 'page-a'));
    expect(page.elements.whereType<LiveElement>(), hasLength(1));
    expect(listed, 1);
  });

  test('an item I moved from page A to page D is counted once, on the page '
      'that draws it, as a teammate adding page C hides page A and deleting '
      'page C brings it back', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    var rows = initialRows();
    await addCloud(store, rows);
    await commit(store, pageDelete('drop-a', 'page-a'));
    rows = withOp(
      rows,
      const PagePatchOp(
        opId: 'rename',
        pagePublicId: 'page-a',
        expectedPageRevision: 1,
        name: 'Renamed',
      ),
    );
    rows = withOp(rows, pageDelete('drop-b', 'page-b'));
    await readServer(store, rows, pages: const []);
    await commit(store, pageAdd('add-d', 'page-d', expected: 2));
    await commit(
      store,
      moveTo('move', await drawnOn(store, 'page-a'), 'page-d'),
    );
    Future<void> countsAsDrawn() async {
      final listed = listOf(store).strategies.single.tallies;
      for (final id in ['page-a', 'page-d']) {
        final page = pageOf(await store.readPage(strategyId, id));
        expect(
          listed[id]?.toJson()['items'] ?? 0,
          page.elements.whereType<LiveElement>().length,
          reason: id,
        );
      }
    }

    rows = withOp(rows, pageAdd('add-c', 'page-c', expected: 2));
    await readServer(store, rows, pages: const []);
    await countsAsDrawn();
    rows = withOp(rows, pageDelete('drop-c', 'page-c', expected: 3));
    await readServer(store, rows, pages: const []);
    await countsAsDrawn();
  });
}
