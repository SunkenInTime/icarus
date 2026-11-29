import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

Future<void> commit(LibraryStore store, StrategyOp op) async => savedValue(
  await store.commitAs(testAccount, strategyId, op, seen: await seenIn(store)),
);

Future<List<String>> sendTo(LibraryStore store, Server server) async {
  final sent = await claimAll(store);
  final answers = [for (final op in sent.ops) (op, server.apply(clientId, op))];
  await recordAll(store, [
    for (final (_, answer) in answers)
      OpAnswered(sent.attempt, answer, point: tick()),
  ]);
  return [
    for (final (op, answer) in answers) '${op.opId} ${answer.runtimeType}',
  ];
}

Future<Set<ResultSubject>> readsAsked(LibraryStore store) async =>
    resultsNeeded((await syncOf(store)).queue, fixedClock());

void main() {
  test('#930: a teammate adds a page with items and I delete it before its '
      'read arrives: the delete is sent once, with no read and no '
      'question', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final server = Server()
      ..rows = withOp(
        withOp(initialRows(), pageAdd('their-page', 'page-c')),
        elementAdd('their-item', elementId: 'e9', pageId: 'page-c'),
      );
    await recordAll(store, [await arrivalIn(store, headerReadOf(server.rows))]);
    expect(await readsAsked(store), isEmpty);
    await commit(
      store,
      pageDelete('drop', 'page-c', expected: server.rows.strategy.revision),
    );
    final view = (await syncOf(store)).views['drop']!;
    expect(view.sendable, isTrue, reason: '$view');
    expect(await readsAsked(store), isEmpty);
    expect(await sendTo(store, server), ['drop AppliedAnswer']);
    expect(server.rows.page('page-c'), isA<TrashedPage>());
    await recordAll(store, [await arrivalIn(store, headerReadOf(server.rows))]);
    expect(await readsAsked(store), isEmpty);
    expect((await syncOf(store)).queue.entries, isEmpty);
    expect((await syncOf(store)).tally.attention, isEmpty);
  });

  test(
    'a page never read but with my own unsent item on it: the delete '
    'waits for that item as any delete does, then goes without asking',
    () async {
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, initialRows());
      final server = Server()
        ..rows = withOp(initialRows(), pageAdd('their-page', 'page-c'));
      await recordAll(store, [
        await arrivalIn(store, headerReadOf(server.rows)),
      ]);
      await commit(
        store,
        elementAdd('mine', elementId: 'e9', pageId: 'page-c'),
      );
      await commit(
        store,
        pageDelete('drop', 'page-c', expected: server.rows.strategy.revision),
      );
      final waiting = (await syncOf(store)).views['drop']!;
      expect(waiting.sendable, isFalse);
      expect(
        waiting.holds,
        contains(const BehindEntry('mine', Dependency.pageWork)),
      );
      expect(await sendTo(store, server), ['mine AppliedAnswer']);
      expect(await sendTo(store, server), ['drop AppliedAnswer']);
      await recordAll(store, [
        await arrivalIn(store, headerReadOf(server.rows)),
      ]);
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect((await syncOf(store)).tally.attention, isEmpty);
    },
  );

  test('a page read in an earlier session, deleted in this one before any '
      'read: the player has seen it, so the ordinary check applies, as on '
      'main: the delete waits for the page list and the page, then goes when '
      'the page is as it was', () async {
    final storage = MemoryStorage();
    var store = await openCloudStore(MemoryEngine(storage));
    await addCloud(store, initialRows());
    await store.close();
    store = await openCloudStore(MemoryEngine(storage));
    await recordAll(store, [const AppRestarted(build: build), reconnected()]);
    await commit(store, pageDelete('drop', 'page-b'));
    final waiting = (await syncOf(store)).views['drop']!;
    expect(waiting.sendable, isFalse);
    expect(await readsAsked(store), isNotEmpty);
    await readServer(store, initialRows());
    final view = (await syncOf(store)).views['drop']!;
    expect(view.sendable, isTrue, reason: '$view');
  });

  test('a never-read delete behind my landed reorder, the page deleted and '
      'another added by a teammate before my next list: the list shows the '
      'page gone, so the delete is already gone, sent and settled as a '
      'no-op with no read and no question', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    await addCloud(store, initialRows());
    final server = Server()
      ..rows = withOp(
        withOp(initialRows(), pageAdd('their-page', 'page-c')),
        elementAdd('their-item', elementId: 'e9', pageId: 'page-c'),
      );
    await recordAll(store, [await arrivalIn(store, headerReadOf(server.rows))]);
    final revision = server.rows.strategy.revision;
    await commit(
      store,
      PageReorderOp(
        opId: 'reorder',
        pagePublicId: 'page-a',
        sortIndex: 1,
        expectedStrategyRevision: revision,
      ),
    );
    await commit(store, pageDelete('drop', 'page-c', expected: revision + 1));
    expect(await sendTo(store, server), ['reorder AppliedAnswer']);
    server
      ..apply(
        'teammate',
        pageDelete('their-drop', 'page-c', expected: revision + 1),
      )
      ..apply(
        'teammate',
        pageAdd('their-add', 'page-d', expected: revision + 2, sortIndex: 3),
      );
    await recordAll(store, [await arrivalIn(store, headerReadOf(server.rows))]);
    final view = (await syncOf(store)).views['drop']!;
    expect(view.sendable, isTrue, reason: '$view');
    expect(await readsAsked(store), isEmpty);
    expect(await sendTo(store, server), ['drop NoopAnswer']);
    expect((await syncOf(store)).queue.entries, isEmpty);
    expect((await syncOf(store)).tally.attention, isEmpty);
  });
}
