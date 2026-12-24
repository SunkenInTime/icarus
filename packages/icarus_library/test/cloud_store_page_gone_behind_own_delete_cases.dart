import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

var _clock = fixedClock();

Future<void> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAs(testAccount, strategyId, op, seen: await seenIn(store)),
);

Future<StrategyContent> drawn(LibraryStore store) async =>
    strategyOf(await store.readStrategy(strategyId));

Future<SendBatch> claim(LibraryStore store, String opId) async => effectsOf(
  await recordAll(store, [
    BatchClaimed(clientId: clientId, opIds: [opId], at: _clock),
  ]),
).whereType<SendBatch>().single;

List<QueueEvent> answersOf(Server server, SendBatch sent) => [
  for (final op in sent.ops)
    OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
];

enum Delete { answerLost, answeredNotListed }

Future<(LibraryStore, Server)> pageAGone(
  Delete delete, {
  StorageEngine? engine,
}) async {
  _clock = fixedClock();
  final server = Server();
  final store = await openCloudStore(
    engine ?? MemoryEngine(MemoryStorage()),
    clock: () => _clock,
  );
  await addCloud(store, server.rows);
  await commit(
    store,
    pageDelete('drop', 'page-a', expected: server.rows.strategy.revision),
  );
  final sent = await claim(store, 'drop');
  final answers = answersOf(server, sent);
  await recordAll(store, switch (delete) {
    Delete.answerLost => [
      TransportFailed(sent.attempt, TransportFailure.timeout, at: _clock),
    ],
    Delete.answeredNotListed => answers,
  });
  final gone = await recordAll(store, [
    await arrivalIn(store, const PageGone('page-a')),
  ]);
  expect(effectsOf(gone), [const PageResultDeferred('page-a')]);
  return (store, server);
}

Future<void> settle(LibraryStore store, Server server, Delete delete) async {
  await recordAll(store, [await arrivalIn(store, server.listed())]);
  if (delete == Delete.answeredNotListed) return;
  _clock = _clock.add(const Duration(minutes: 1));
  await recordAll(store, answersOf(server, await claim(store, 'drop')));
  await recordAll(store, [await arrivalIn(store, server.listed())]);
}

PagePatchOp renameOf(LivePage page, {String opId = 'mine'}) => PagePatchOp(
  opId: opId,
  pagePublicId: page.publicId,
  expectedPageRevision: page.revision,
  name: opId,
);

PagePatchOp theirRename(Server server) =>
    renameOf(server.rows.page('page-b')! as LivePage, opId: 'theirs');

Future<LivePage> tab(LibraryStore store, String page) async => (await drawn(
  store,
)).pages.whereType<LivePage>().singleWhere((row) => row.publicId == page);

Future<PagePatchOp> renamePageB(LibraryStore store) async =>
    renameOf(await tab(store, 'page-b'));

Future<StrategyPatchOp> renameStrategy(LibraryStore store) async =>
    StrategyPatchOp(
      opId: 'mine',
      expectedStrategyRevision:
          ((await drawn(store)).strategy as ReadableStrategy).revision,
      name: 'Retake',
    );

enum Change { deletePage, addThenDeletePage, movePage }

Future<void> renameNeighbour(
  Change change,
  Delete delete,
  List<ArrivedBase Function(Server server, String neighbour)> reads,
) async {
  _clock = fixedClock();
  final server = Server();
  final neighbour = change == Change.addThenDeletePage ? 'page-b' : 'page-ab';
  if (change != Change.addThenDeletePage) {
    server.rows = server.rows.withRows([
      page('page-ab', sortIndex: 2),
      settings('page-ab'),
    ]);
  }
  final store = await openCloudStore(
    MemoryEngine(MemoryStorage()),
    clock: () => _clock,
  );
  await addCloud(store, server.rows);
  if (change == Change.addThenDeletePage) {
    await commit(
      store,
      pageAdd(
        'add',
        'page-c',
        expected: server.rows.strategy.revision,
        sortIndex: 1,
      ),
    );
    await recordAll(store, answersOf(server, await claim(store, 'add')));
  }
  final expected = server.rows.strategy.revision;
  await commit(store, switch (change) {
    Change.deletePage => pageDelete('drop', 'page-a', expected: expected),
    Change.addThenDeletePage => pageDelete(
      'drop',
      'page-c',
      expected: expected,
    ),
    Change.movePage => PageReorderOp(
      opId: 'drop',
      pagePublicId: 'page-a',
      sortIndex: 2,
      expectedStrategyRevision: expected,
    ),
  });
  final sent = await claim(store, 'drop');
  final answers = answersOf(server, sent);
  await recordAll(store, switch (delete) {
    Delete.answerLost => [
      TransportFailed(sent.attempt, TransportFailure.timeout, at: _clock),
    ],
    Delete.answeredNotListed => answers,
  });
  for (final read in reads) {
    await recordAll(store, [await arrivalIn(store, read(server, neighbour))]);
  }
  final row = await tab(store, neighbour);
  final held = server.rows.page(neighbour)! as LivePage;
  expect((row.sortIndex, row.revision), (held.sortIndex, held.revision));
  await commit(store, renameOf(row));
  await settle(store, server, delete);
  await recordAll(store, answersOf(server, await claim(store, 'mine')));
  expect(server.landed('mine'), isTrue);
}

void main() {
  for (final change in Change.values) {
    for (final delete in Delete.values) {
      test('${change.name}, ${delete.name}: whichever page reads arrive before '
          'the page list, the next page is drawn as the server has it and my '
          'rename of it lands without asking', () async {
        ArrivedBase gone(Server _, String _) =>
            PageGone(change == Change.addThenDeletePage ? 'page-c' : 'page-a');
        ArrivedBase next(Server server, String page) =>
            pageReadOf(server.rows, page);
        await renameNeighbour(change, delete, []);
        await renameNeighbour(change, delete, [next]);
        if (change == Change.movePage) return;
        await renameNeighbour(change, delete, [gone]);
        await renameNeighbour(change, delete, [gone, next]);
        await renameNeighbour(change, delete, [next, gone]);
      });
    }
  }

  for (final delete in Delete.values) {
    test('I delete page A (${delete.name}), page A then reads as gone before '
        'any page list, and a rename of the strategy made then lands without '
        'asking', () async {
      final (store, server) = await pageAGone(delete);
      await commit(store, await renameStrategy(store));
      await settle(store, server, delete);
      expect((await syncOf(store)).views['mine']?.state, isA<Waiting>());
      await recordAll(store, answersOf(server, await claim(store, 'mine')));
      expect(server.landed('mine'), isTrue);
    });

    test(
      'a teammate\'s rename of page B that only a read of page B has '
      'brought, no page list yet (${delete.name}): my own rename asks',
      () async {
        final (store, server) = await pageAGone(delete);
        server.rows = withOp(server.rows, theirRename(server));
        await recordAll(store, [
          await arrivalIn(store, pageReadOf(server.rows, 'page-b')),
        ]);
        await commit(store, await renamePageB(store));
        await settle(store, server, delete);
        expect((await syncOf(store)).views['mine']?.state, isA<NeedsUser>());
      },
    );

    test('a teammate renames page B while my delete of page A waits '
        '(${delete.name}): my own rename still asks', () async {
      final (store, server) = await pageAGone(delete);
      await commit(store, await renamePageB(store));
      server.rows = withOp(server.rows, theirRename(server));
      await settle(store, server, delete);
      expect((await syncOf(store)).views['mine']?.state, isA<NeedsUser>());
    });

    test('until the page list arrives page A stays off the tabs, and one list '
        'draws my delete once (${delete.name})', () async {
      final (store, server) = await pageAGone(delete);
      Future<(String, int, int)> tabs() async {
        final now = await drawn(store);
        final live = now.pages.whereType<LivePage>().toList();
        return (
          live.map((page) => page.publicId).join(','),
          live.single.revision,
          (now.strategy as ReadableStrategy).revision,
        );
      }

      final held = (
        'page-b',
        (server.rows.page('page-b')! as LivePage).revision,
        server.rows.strategy.revision,
      );
      expect(await tabs(), held);
      expect(owedReads((await syncOf(store)).queue), {const PageListResult()});
      await recordAll(store, [await arrivalIn(store, server.listed())]);
      expect(await tabs(), held);
      expect(owedReads((await syncOf(store)).queue), isEmpty);
      final again = await recordAll(store, [
        await arrivalIn(store, const PageGone('page-a')),
      ]);
      expect(effectsOf(again), isEmpty);
      expect(owedReads((await syncOf(store)).queue), isEmpty);
    });
  }

  test('the page list still owed is taken after the app restarts', () async {
    final storage = MemoryStorage();
    var (store, server) = await pageAGone(
      Delete.answerLost,
      engine: MemoryEngine(storage),
    );
    await store.close();
    store = await openCloudStore(MemoryEngine(storage), clock: () => _clock);
    await recordAll(store, [const AppRestarted(build: build), reconnected()]);
    await expectListTaken(store, server);
  });

  test('the page list still owed is taken after the time to resend the delete '
      'runs out and I discard it', () async {
    final (store, server) = await pageAGone(Delete.answerLost);
    _clock = _clock.add(resendWindow * 2);
    await recordAll(store, [const UserDiscarded('drop')]);
    expect((await syncOf(store)).queue.entries, isEmpty);
    await expectListTaken(store, server);
  });
}

Future<void> expectListTaken(LibraryStore store, Server server) async {
  expect((await syncOf(store)).queue.shown.list, isA<ReadOwed>());
  await recordAll(store, [await arrivalIn(store, server.listed())]);
  final shown = (await syncOf(store)).queue.shown;
  expect(shown.list, isA<ReadThisSession>());
  expect(shown.pages.keys, ['page-b']);
}
