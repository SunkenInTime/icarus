import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/cloud/codec.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'cloud_take_store_model_test.dart' show differences;
import 'old_shown_form.dart';
import 'store_support.dart';
import 'support.dart';

final area = strategyArea(strategyId);

Future<Contents> storedNow() async {
  final storage = MemoryStorage();
  final store = await openCloudStore(MemoryEngine(storage));
  savedValue(
    await store.addCloudStrategy(
      testAccount,
      stamped(headerReadOf(initialRows(), asked: false)),
      stampedPages(pageReadsOf(initialRows())),
    ),
  );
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

Map<ShownPiece, String> piecesIn(Map<String, String> keys) => {
  for (final MapEntry(:key, :value) in keys.entries)
    if (key == 'read/header')
      const ListPiece(): value
    else if (key.startsWith('read/page/'))
      PagePiece((jsonDecode(value) as Map<String, Object?>)['page']! as String):
          value
    else if (key.startsWith('read/item/'))
      ItemsPiece(key.substring('read/item/'.length)): value,
};

Shown shownIn(Map<String, String> keys) =>
    switch (shownFromGroups(piecesIn(keys))) {
      ShownRead(:final shown) => shown,
      final other => fail('the stored results do not read: $other'),
    };

Contents inOldForm(Contents contents) {
  final keys = contents[area]!;
  final old = oldFormGroups(shownIn(keys));
  return {
    ...contents,
    area: {
      for (final MapEntry(:key, :value) in keys.entries)
        if (!key.startsWith('read/')) key: value,
      for (final MapEntry(:key, :value) in old.entries)
        switch (key) {
          ListPiece() => 'read/header',
          PagePiece(:final page) => 'read/page/${digestOf(page)}',
          ItemsPiece() => fail('the old form has no item pieces'),
        }: jsonEncode(
          value,
        ),
    },
  };
}

Future<void> sessionAndResult(LibraryStore store) async {
  await recordAll(store, [const AppRestarted(build: build), reconnected()]);
  await readServer(
    store,
    withOp(initialRows(), movePatch('teammate', elementId: 'e2', x: 70)),
  );
}

void main() {
  test('a header record written before confirmedStrategy existed reads with '
      'no floor, and otherwise as the same results', () async {
    final storage = MemoryStorage();
    final store = await openCloudStore(MemoryEngine(storage));
    savedValue(
      await store.addCloudStrategy(
        testAccount,
        stamped(headerReadOf(initialRows(), asked: false)),
        stampedPages(pageReadsOf(initialRows())),
      ),
    );
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        pageDelete('drop', 'page-b'),
        seen: await seenIn(store),
      ),
    );
    final server = Server()..rows = initialRows();
    final sent = await claimAll(store);
    await recordAll(store, [
      for (final op in sent.ops)
        OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
    ]);
    await store.close();
    final keys = storage.contents[area]!;
    final header = jsonDecode(keys['read/header']!) as Map<String, Object?>;
    expect(header, contains('confirmedStrategy'));
    final before = {
      ...keys,
      'read/header': jsonEncode({...header}..remove('confirmedStrategy')),
    };
    final read = shownIn(before);
    expect(read.confirmedStrategy, isNull);
    expect(
      shownToGroups(read)[const ListPiece()],
      {...header}..remove('confirmedStrategy'),
    );
    final reopened = await openCloudStore(
      MemoryEngine(MemoryStorage({...storage.contents, area: before})),
    );
    expect((await syncOf(reopened)).queue.shown.confirmedStrategy, isNull);
    await reopened.close();
  });

  test('results stored in the form of 347826100 open as the same results, '
      'and the first write moves them whole to the pieced form, the same as '
      'a store that never held the old form', () async {
    final now = await storedNow();
    final old = inOldForm(now);
    final oldKeys = old[area]!;
    expect(oldKeys.keys.where((key) => key.startsWith('read/item/')), isEmpty);
    expect(
      oldKeys.keys.where((key) => key.startsWith('read/page/')),
      isNotEmpty,
    );
    for (final MapEntry(:key, :value) in oldKeys.entries) {
      if (key.startsWith('read/')) {
        expect(jsonDecode(value), containsPair('version', 1), reason: key);
      }
    }
    expect([
      for (final MapEntry(:key, :value) in oldKeys.entries)
        if (key.startsWith('read/page/'))
          ...(jsonDecode(value) as Map<String, Object?>)['rows']!
              as List<Object?>,
    ], hasLength(3));
    expect(shownIn(oldKeys), shownIn(now[area]!));

    final oldDisk = MemoryStorage(old);
    final (engine, counts) = counting(MemoryEngine(oldDisk));
    final fromOld = await openCloudStore(engine);
    final nowDisk = MemoryStorage(now);
    final fromNow = await openCloudStore(MemoryEngine(nowDisk));
    counts.reset();
    final oldQueue = (await syncOf(fromOld)).queue;
    expect(counts.commits, 0);
    expect(sameContents(oldDisk.contents, old), isTrue);
    expect(oldQueue.shown, (await syncOf(fromNow)).queue.shown);
    expect(oldQueue.entries, (await syncOf(fromNow)).queue.entries);

    await sessionAndResult(fromOld);
    await sessionAndResult(fromNow);
    await fromOld.close();
    await fromNow.close();
    expect(
      differences(oldDisk.contents, nowDisk.contents),
      isEmpty,
      reason: 'the old store, once written, holds what the new one holds',
    );
    for (final MapEntry(:key, :value) in oldDisk.contents[area]!.entries) {
      if (key.startsWith('read/')) {
        expect(jsonDecode(value), containsPair('version', 2), reason: key);
      }
    }
  });

  test(
    'results of both forms in one strategy are not read as either: they '
    'are dropped and reported, and the strategy loads from its stored rows',
    () async {
      final now = await storedNow();
      final mixed = editable(now);
      mixed[area]!['read/header'] = inOldForm(now)[area]!['read/header']!;
      final store = await openCloudStore(MemoryEngine(MemoryStorage(mixed)));
      final dropped = store.changes
          .where((change) => change is StoredResultsDropped)
          .cast<StoredResultsDropped>()
          .first;
      expect(
        strategyOf(await store.readStrategy(strategyId)).sync,
        isA<CloudStrategy>(),
      );
      expect(
        (await dropped).problem,
        anyOf(
          contains('stored results of two versions'),
          contains('shown items beside results of version 1'),
        ),
      );
      await store.close();
    },
  );
}
