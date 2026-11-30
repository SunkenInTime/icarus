import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

void main() {
  test('an item put back and then moved to a page whose content is known '
      'stays drawn there when its first page\'s content is forgotten', () {
    final server = Server();
    final client = Client()..must(reconnected());
    client.read(initialRows());
    client.edit(
      onVisible(
        client.visible,
        pageDelete('del', 'page-b', expected: client.visible.strategy.revision),
      ),
    );
    client.edit(const PageRestoreOp(opId: 'back', pagePublicId: 'page-b'));
    final attempt = client.claim(['del']);
    client.must(
      OpAnswered(
        attempt,
        server.apply(clientId, client.lastSent().single),
        point: tick(),
      ),
    );
    client.edit(elementAdd('add', elementId: 'x', pageId: 'page-b'));
    final added = client.visible.element('x')! as LiveElement;
    client.edit(
      elementDelete(
        'remove',
        elementId: 'x',
        pageId: 'page-b',
        expected: added.revision,
      ),
    );
    client.edit(
      ElementAddOp(
        opId: 'put-back',
        elementPublicId: 'x',
        pagePublicId: 'page-b',
        payload: added.payload,
        sortIndex: added.sortIndex,
        expectedElementRevision: added.revision + 1,
      ),
    );
    final putBack = client.visible.element('x')! as LiveElement;
    client.edit(
      movePatch(
        'move',
        elementId: 'x',
        expected: putBack.revision,
        pageId: 'page-a',
      ),
    );
    expect(
      client.visible.element('x'),
      isA<LiveElement>().having((row) => row.pagePublicId, 'page', 'page-a'),
    );
    client.arrive(headerReadOf(server.rows));
    expect(client.queue.shown.content.containsKey('page-a'), isTrue);
    expect(
      client.visible.element('x'),
      isA<LiveElement>().having((row) => row.pagePublicId, 'page', 'page-a'),
    );
  });

  test('a copy of a page holding my queued edit of an item the store can no '
      'longer draw is refused as needing that page\'s content, and nothing '
      'is queued', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        movePatch('move', elementId: 'e1', pageId: 'page-a'),
        seen: await seenIn(store),
      ),
    );
    final theirs = withOp(
      initialRows(),
      elementDelete('their-drop', elementId: 'e1', pageId: 'page-a'),
    );
    await readServer(store, theirs, pages: ['page-a']);
    final copy = await store.commitAs(
      testAccount,
      strategyId,
      pageAdd('copy', 'page-c', copyFrom: 'page-a'),
      seen: await seenIn(store),
    );
    expect(
      copy,
      isA<Refused<Object?, Object?>>().having(
        (result) => result.reason,
        'reason',
        const CopyNeedsContent('page-a'),
      ),
    );
    expect(
      [for (final entry in (await syncOf(store)).queue.entries) entry.id],
      ['move'],
    );
  });

  test('an item put back on a page whose content is not read stays drawn '
      'once the server takes the put-back', () async {
    final server = Server();
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, server.rows);
    Future<void> commit(StrategyOp op) async => savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        op,
        seen: await seenIn(store),
      ),
    );
    Future<void> land() async {
      while ((await syncOf(store)).queue.entries.isNotEmpty) {
        final sent = await claimAll(store);
        await recordAll(store, [
          for (final op in sent.ops)
            OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
        ]);
      }
    }

    Future<Row?> drawn() async => [
      for (final row in pageOf(
        await store.readPage(strategyId, 'page-c'),
      ).elements)
        if (row.publicId == 'x') row,
    ].firstOrNull;

    server.rows = withOp(
      server.rows,
      pageAdd('their-page', 'page-c', expected: server.rows.strategy.revision),
    );
    await readServer(store, server.rows, pages: const []);
    await commit(elementAdd('add', elementId: 'x', pageId: 'page-c'));
    final added = (await drawn())! as LiveElement;
    await commit(
      elementDelete(
        'remove',
        elementId: 'x',
        pageId: 'page-c',
        expected: added.revision,
      ),
    );
    await land();
    expect(server.rows.element('x'), isA<DeletedElement>());
    await commit(
      ElementAddOp(
        opId: 'put-back',
        elementPublicId: 'x',
        pagePublicId: 'page-c',
        payload: added.payload,
        sortIndex: added.sortIndex,
        expectedElementRevision: added.revision + 1,
      ),
    );
    expect(await drawn(), isA<LiveElement>());
    await land();
    expect(server.rows.element('x'), isA<LiveElement>());
    expect(await drawn(), isA<LiveElement>());
  });
}
