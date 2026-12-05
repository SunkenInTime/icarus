import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

final area = strategyArea(strategyId);

String pieceOf(String item) => digestOf(item).substring(0, 2);

String itemPiece(String item) => 'read/item/${pieceOf(item)}';

StrategyRowSet withoutE2() => strategyRows(
  elements: [
    element('e1'),
    element('e3', pageId: 'page-b'),
  ],
);

Future<Contents> e2LeftItsPage() async {
  final storage = MemoryStorage();
  final store = await openCloudStore(MemoryEngine(storage));
  await addCloud(store, initialRows());
  await readServer(store, withoutE2(), pages: ['page-a']);
  savedValue(
    await store.commitAs(
      testAccount,
      strategyId,
      movePatch('move', x: 40),
      seen: await seenIn(store),
    ),
  );
  await store.close();
  return editable(storage.contents);
}

List<Object?> entriesIn(Contents contents, String key) =>
    (jsonDecode(contents[area]![key]!) as Map<String, Object?>)['items']!
        as List<Object?>;

Future<void> expectDroppedAndOpen(Contents contents) async {
  final store = await openCloudStore(MemoryEngine(MemoryStorage(contents)));
  final changes = <StoreChange>[];
  final listening = store.changes.listen(changes.add);
  final sync = strategyOf(await store.readStrategy(strategyId)).sync;
  expect(sync, isA<CloudStrategy>());
  expect((sync as CloudStrategy).queue.entries.map((entry) => entry.id), [
    'move',
  ]);
  await pumpEventQueue();
  await listening.cancel();
  expect(changes.whereType<StoredResultsDropped>(), hasLength(1));
  expect(changes.whereType<StrategyRefused>(), isEmpty);
  await store.close();
}

void main() {
  test('the page list names exactly the item pieces stored', () async {
    final contents = await e2LeftItsPage();
    final header =
        jsonDecode(contents[area]!['read/header']!) as Map<String, Object?>;
    expect(
      header['items'],
      [
        for (final key in contents[area]!.keys)
          if (key.startsWith('read/item/')) key.substring('read/item/'.length),
      ]..sort(),
    );
    expect(entriesIn(contents, itemPiece('element:e2')), [
      ['element:e2', null, isA<List<Object?>>(), <Object?>[]],
    ]);
  });

  test('a missing piece that held only a removed item\'s highest version '
      'drops the stored results and reports it; the strategy opens with its '
      'pending edit', () async {
    final contents = await e2LeftItsPage();
    contents[area]!.remove(itemPiece('element:e2'));
    await expectDroppedAndOpen(contents);
  });

  test('a missing piece that held a live item\'s row drops the stored results '
      'and reports it, and does not refuse the strategy', () async {
    final contents = await e2LeftItsPage();
    contents[area]!.remove(itemPiece('element:e1'));
    await expectDroppedAndOpen(contents);
  });

  test('a piece the page list does not name drops the stored results and '
      'reports it', () async {
    final contents = await e2LeftItsPage();
    final extra = [
      for (var i = 0; i < 64; i++)
        if (!contents[area]!.containsKey(itemPiece('lineup:extra$i')))
          'lineup:extra$i',
    ].first;
    contents[area]![itemPiece(extra)] = jsonEncode({
      'version': 2,
      'items': [
        [
          extra,
          null,
          [3, null],
          <Object?>[],
        ],
      ],
    });
    await expectDroppedAndOpen(contents);
  });
}
