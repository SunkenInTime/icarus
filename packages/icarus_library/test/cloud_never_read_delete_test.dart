import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

void main() {
  test('#930, known behaviour, not the fixed case: a teammate adds a page '
      'with items, I delete it before its read arrives, and once the read '
      'brings the items the delete asks "page changed", though nothing '
      'changed since the page was listed', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final theirs = withOp(
      withOp(initialRows(), pageAdd('their-page', 'page-c')),
      elementAdd('their-item', elementId: 'e9', pageId: 'page-c'),
    );
    await recordAll(store, [await arrivalIn(store, headerReadOf(theirs))]);
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        pageDelete('drop', 'page-c', expected: theirs.strategy.revision),
        seen: await seenIn(store),
      ),
    );
    await readServer(store, theirs, pages: ['page-c']);
    expect(
      (await syncOf(store)).views['drop']!.state,
      const NeedsUser(DeleteHeld(HeldDeleteCause.pageChanged)),
    );
  });
}
