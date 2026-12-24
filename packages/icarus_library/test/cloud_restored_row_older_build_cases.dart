import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart' show withoutPage;
import 'cloud_store_restore_cases.dart'
    show
        answer,
        applied,
        before,
        commit,
        dropOp,
        listed,
        restoreOf,
        trashed,
        viewOf;
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'support.dart' show strategyId;

final storages = Expando<MemoryStorage>();

const restoredRowAsWritten = {
  'createdAt': 1767326400000,
  'deleted': true,
  'isAttack': true,
  'name': 'Page 2',
  'publicId': 'page-b',
  'revision': 1,
  'sortIndex': 1,
  'strategyPublicId': 'strategy-1',
};

Future<LibraryStore> opened(MemoryStorage storage) async {
  final store = await openCloudStore(MemoryEngine(storage));
  storages[store] = storage;
  return store;
}

Future<LibraryStore> reopened(LibraryStore store) async {
  await store.close();
  return opened(storages[store]!);
}

Future<void> pageBShownGone(LibraryStore store) async {
  await recordAll(store, [await arrivalIn(store, const PageGone('page-b'))]);
  await listed(store, withoutPage(trashed, 'page-b'));
}

Future<LibraryStore> restoringAfterPageGone() async {
  final store = await opened(MemoryStorage());
  await addCloud(store, initialRows());
  await commit(store, dropOp);
  await answer(store, (op) => applied(op, before));
  await commit(store, restoreOf('page-b'));
  await pageBShownGone(store);
  return store;
}

Future<LibraryStore> restoreLandedThenOlderPageGone() async {
  final store = await opened(MemoryStorage());
  await addCloud(store, initialRows());
  await commit(store, dropOp);
  await answer(store, (op) => applied(op, before));
  await commit(store, restoreOf('page-b'));
  await listed(store, withoutPage(trashed, 'page-b'));
  final readAt = tick();
  await answer(store, (op) => applied(op, before + 1));
  await recordAll(store, [
    BaseArrived(
      const PageGone('page-b'),
      session: await sessionOf(store),
      point: readAt,
    ),
  ]);
  return store;
}

Map<String, Object?> storedRow(LibraryStore store, String prefix) =>
    jsonDecode(
          storages[store]!.contents[strategyArea(strategyId)]!.entries
              .singleWhere((row) => row.key.startsWith(prefix))
              .value,
        )
        as Map<String, Object?>;

Future<LibraryStore> rewritten(
  LibraryStore store,
  String prefix,
  Map<String, Object?> Function(Map<String, Object?> row) rewrite,
) async {
  await store.close();
  final contents = {
    for (final MapEntry(:key, :value) in storages[store]!.contents.entries)
      key: {...value},
  };
  final area = contents[strategyArea(strategyId)]!;
  final key = area.keys.singleWhere((key) => key.startsWith(prefix));
  area[key] = jsonEncode(
    rewrite(jsonDecode(area[key]!) as Map<String, Object?>),
  );
  return opened(MemoryStorage(contents));
}

void main() {
  group('a build that does not know the restored row', () {
    test('reads a queued restore stored with it and keeps the queue: the '
        'restore is sent and lands', () async {
      final store = await rewritten(
        await restoringAfterPageGone(),
        'pending/',
        (row) => {
          ...row,
          'authored': {
            ...row['authored']! as Map<String, Object?>,
            'restoredRow': restoredRowAsWritten,
          },
        },
      );
      final queue = (await syncOf(store)).queue;
      expect(queue.entries.map((entry) => entry.id), ['restore']);
      expect((await viewOf(store, 'restore')).sendable, isTrue);
      final sent = await answer(store, (op) => applied(op, before + 1));
      expect(sent.ops.map((op) => op.opId), ['restore']);
      expect((await syncOf(store)).queue.entries, isEmpty);
    });

    test('reads a landed restore stored with it and keeps the queue: later '
        'work is sent', () async {
      final store = await rewritten(
        await restoreLandedThenOlderPageGone(),
        'landed/',
        (row) => {...row, 'restoredRow': restoredRowAsWritten},
      );
      expect((await syncOf(store)).queue.landed.map((work) => work.op.opId), [
        'restore',
      ]);
      final e1 = initialRows().element('e1')! as LiveElement;
      await commit(store, movePatch('move', expected: e1.revision));
      final sent = await answer(
        store,
        (op) => AppliedAnswer(
          op.opId,
          revision: e1.revision + 1,
          life: createdAtOf(e1)!,
        ),
      );
      expect(sent.ops.map((op) => op.opId), ['move']);
      expect((await syncOf(store)).queue.entries, isEmpty);
    });
  });
}
