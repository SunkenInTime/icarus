import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

void main() {
  test(
    'my add lands on page B, a teammate moves the item to page A and '
    'deletes page A before any read shows it, and a later read of page B '
    'without the item takes it off page B',
    () async {
      final server = Server();
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, server.rows);
      savedValue(
        await store.commitAs(
          testAccount,
          strategyId,
          elementAdd('add', pageId: 'page-b'),
          seen: await seenIn(store),
        ),
      );
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
      final added = server.rows.element('e9')! as LiveElement;
      server.rows = withOp(
        withOp(
          server.rows,
          ElementPatchOp(
            opId: 'their-move',
            elementPublicId: 'e9',
            expectedElementRevision: added.revision,
            pagePublicId: 'page-a',
            payload: added.payload,
            sortIndex: 0,
          ),
        ),
        pageDelete(
          'their-drop',
          'page-a',
          expected: server.rows.strategy.revision,
        ),
      );
      await recordAll(store, [
        await arrivalIn(store, const PageGone('page-a')),
      ]);
      await readServer(store, server.rows, pages: ['page-b']);
      expect(
        pageOf(
          await store.readPage(strategyId, 'page-b'),
        ).elements.map((row) => row.publicId),
        isNot(contains('e9')),
      );
    },
    skip:
        '#991: an own landed add a read shows missing is still drawn on its page; red until the fix',
  );
}
