import 'dart:convert';

import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/src/store/layout.dart' show LandedName;
import 'package:test/test.dart';

import 'cloud_server.dart';
import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

void main() {
  test('my add lands on page B, a teammate moves the item to page A and '
      'deletes page A before any read shows it, and a later read of page B '
      'without the item takes it off page B and out of the queue, and an undo '
      'of the add then has nothing to remove', () async {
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
    await recordAll(store, [await arrivalIn(store, const PageGone('page-a'))]);
    await readServer(store, server.rows, pages: ['page-b']);
    expect(
      pageOf(
        await store.readPage(strategyId, 'page-b'),
      ).elements.map((row) => row.publicId),
      isNot(contains('e9')),
    );
    expect((await syncOf(store)).queue.landed, isEmpty);
    final undo = await store.commitAs(
      testAccount,
      strategyId,
      elementDelete(
        'undo',
        elementId: 'e9',
        pageId: 'page-b',
        expected: added.revision,
      ),
      seen: await seenIn(store),
    );
    expect(undo, isA<NothingToSave<Object?, Object?>>());
    expect((await syncOf(store)).queue.entries, isEmpty);
    expect(
      pageOf(
        await store.readPage(strategyId, 'page-b'),
      ).elements.map((row) => row.publicId),
      isNot(contains('e9')),
    );
  });

  test('my add lands on page B, a teammate moves the item to page A before '
      'my edit of it lands, I delete it on page B, and the teammate puts '
      'page B in the trash and back: once the list and page B are read again '
      'my delete asks me, instead of waiting for a read of page B '
      'forever', () async {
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
    Future<void> land(StrategyOp op) async {
      await commit(op);
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
    }

    await land(elementAdd('add', pageId: 'page-b'));
    final added = server.rows.element('e9')! as LiveElement;
    server.rows = withOp(
      server.rows,
      ElementPatchOp(
        opId: 'their-move',
        elementPublicId: 'e9',
        expectedElementRevision: added.revision,
        pagePublicId: 'page-a',
        payload: added.payload,
        sortIndex: 0,
      ),
    );
    await land(
      movePatch(
        'edit',
        elementId: 'e9',
        expected: added.revision,
        x: 40,
        merge: FieldMerge(fields: ['position']),
      ),
    );
    final drawn = pageOf(await store.readPage(strategyId, 'page-b')).elements
        .whereType<LiveElement>()
        .singleWhere((row) => row.publicId == 'e9');
    await commit(
      elementDelete(
        'drop',
        elementId: 'e9',
        pageId: 'page-b',
        expected: drawn.revision,
      ),
    );
    server.rows = withOp(
      server.rows,
      pageDelete(
        'their-trash',
        'page-b',
        expected: server.rows.strategy.revision,
      ),
    );
    await readServer(store, server.rows, pages: const []);
    server.rows = withOp(
      server.rows,
      const PageRestoreOp(opId: 'their-restore', pagePublicId: 'page-b'),
    );
    await readServer(store, server.rows, pages: ['page-b']);
    expect(
      (await syncOf(store)).views['drop']?.state,
      isA<NeedsUser>().having(
        (state) => state.reason,
        'reason',
        isA<ChangedUnseen>(),
      ),
    );
  });

  void deletedAndCleared(Server server) => server
    ..rows = withOp(
      server.rows,
      elementDelete(
        'their-delete',
        elementId: 'e3',
        pageId: 'page-b',
        expected: 2,
      ),
    )
    ..purgeAfterThirtyDays();

  for (final (name, already, mine, theirs) in [
    (
      'my drag of an item on page B lands, and a teammate deletes the item, '
          'which the server clears away after 30 days',
      const <StrategyOp>[],
      movePatch(
        'mine',
        elementId: 'e3',
        pageId: 'page-b',
        x: 40,
        merge: FieldMerge(fields: ['position']),
      ),
      deletedAndCleared,
    ),
    (
      'a teammate makes the same drag of an item on page B before mine lands, '
          'and deletes the item, which the server clears away after 30 days',
      [movePatch('same', elementId: 'e3', pageId: 'page-b', x: 40)],
      movePatch(
        'mine',
        elementId: 'e3',
        pageId: 'page-b',
        x: 40,
        merge: FieldMerge(fields: ['position']),
      ),
      deletedAndCleared,
    ),
    (
      'my move of an item from page A to page B lands, and a teammate moves '
          'it back and deletes page A',
      const <StrategyOp>[],
      movePatch('mine', pageId: 'page-b'),
      (Server server) => server
        ..rows = withOp(
          withOp(
            server.rows,
            movePatch('their-move', expected: 2, pageId: 'page-a'),
          ),
          pageDelete(
            'their-drop',
            'page-a',
            expected: server.rows.strategy.revision,
          ),
        ),
    ),
  ]) {
    test('$name: a later read of page B without the item takes it off page B '
        'and out of the queue', () async {
      final server = Server();
      final store = await openCloudStore(MemoryEngine(MemoryStorage()));
      await addCloud(store, server.rows);
      savedValue(
        await store.commitAs(
          testAccount,
          strategyId,
          mine,
          seen: await seenIn(store),
        ),
      );
      server.rows = already.fold(server.rows, withOp);
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
      theirs(server);
      await readServer(store, server.rows, pages: ['page-b']);
      expect(
        pageOf(
          await store.readPage(strategyId, 'page-b'),
        ).elements.map((row) => row.publicId),
        isNot(contains(mine.elementPublicId)),
      );
      expect((await syncOf(store)).queue.landed, isEmpty);
    });
  }

  test('working alone, I add an item to page A, move it to page B, reconnect, '
      'and move it back: a read of page A taken before the move back is sent '
      'does not ask me about someone else\'s change, and the move back lands '
      'after a read of page B', () async {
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
    Future<void> send() async {
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
    }

    await commit(elementAdd('add'));
    await send();
    await commit(movePatch('there', elementId: 'e9', pageId: 'page-b'));
    await send();
    await recordAll(store, [const ConnectionLost(), reconnected()]);
    await commit(
      movePatch('back', elementId: 'e9', expected: 2, pageId: 'page-a'),
    );
    await readServer(store, server.rows, pages: ['page-a']);
    final waiting = (await syncOf(store)).views['back']!;
    expect(waiting.state, isA<Waiting>());
    expect(waiting.holds, [
      awaitingResult(RowResult(const ElementTarget('e9'), 'page-b')),
    ]);
    await readServer(store, server.rows, pages: ['page-b']);
    await send();
    expect((await syncOf(store)).queue.entries, isEmpty);
    expect(
      server.rows.element('e9'),
      isA<LiveElement>().having((row) => row.pagePublicId, 'page', 'page-a'),
    );
  });

  for (final readFirst in [false, true]) {
    test('working alone, I move an item from page B to page A and undo it, and '
        'page A is read ${readFirst ? 'before' : 'after'} the undo is '
        'answered: my next edit of the item is made on the revision the moves '
        'left it at, and lands after a read of page B without asking me about '
        'someone else\'s change', () async {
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
      Future<Future<void> Function()> reachServer() async {
        final sent = await claimAll(store);
        final answers = [
          for (final op in sent.ops)
            OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
        ];
        return () => recordAll(store, answers);
      }

      await commit(movePatch('there', elementId: 'e3', pageId: 'page-a'));
      await (await reachServer())();
      final before = initialRows().element('e3')! as LiveElement;
      await commit(
        ElementPatchOp(
          opId: 'back',
          elementPublicId: 'e3',
          pagePublicId: 'page-b',
          payload: before.payload,
          sortIndex: before.sortIndex,
          expectedElementRevision: 2,
        ),
      );
      final answerBack = await reachServer();
      if (!readFirst) await answerBack();
      await readServer(store, server.rows, pages: ['page-a']);
      final drawn = pageOf(await store.readPage(strategyId, 'page-b')).elements
          .whereType<LiveElement>()
          .singleWhere((row) => row.publicId == 'e3');
      expect(drawn.revision, 3);
      await commit(
        movePatch('next', elementId: 'e3', expected: drawn.revision, x: 70),
      );
      if (readFirst) await answerBack();
      await readServer(store, server.rows, pages: ['page-b']);
      expect((await syncOf(store)).views['next']!.state, isA<Waiting>());
      await (await reachServer())();
      expect((await syncOf(store)).queue.entries, isEmpty);
      expect(server.landed('next'), isTrue);
    });
  }

  test('I add an item to page B and drag it, both land, and I drag it again '
      'offline while a teammate deletes it and the server clears it away: a '
      'read of page B takes it off my page, and it stays off once I give up '
      'my last drag', () async {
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
    ElementPatchOp drag(String opId, int expected, double x) => movePatch(
      opId,
      elementId: 'e9',
      pageId: 'page-b',
      expected: expected,
      x: x,
    );
    for (final op in [
      elementAdd('add', pageId: 'page-b'),
      drag('one', 1, 40),
    ]) {
      await commit(op);
      final sent = await claimAll(store);
      await recordAll(store, [
        for (final op in sent.ops)
          OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
      ]);
    }
    await commit(drag('two', 2, 70));
    server
      ..rows = withOp(
        server.rows,
        elementDelete(
          'their-delete',
          elementId: 'e9',
          pageId: 'page-b',
          expected: 2,
        ),
      )
      ..purgeAfterThirtyDays();
    await recordAll(store, [const ConnectionLost(), reconnected()]);
    await readServer(store, server.rows, pages: ['page-b']);
    await recordAll(store, [const UserDiscarded('two')]);
    expect((await syncOf(store)).queue.entries, isEmpty);
    expect(
      pageOf(
        await store.readPage(strategyId, 'page-b'),
      ).elements.map((row) => row.publicId),
      isNot(contains('e9')),
    );
  });

  test('a read of page B taken before my add landed, arriving after the '
      'answer, does not take the item off page B', () async {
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
    final before = server.rows;
    final readAt = tick();
    final sent = await claimAll(store);
    await recordAll(store, [
      for (final op in sent.ops)
        OpAnswered(sent.attempt, server.apply(clientId, op), point: tick()),
    ]);
    final session = (await syncOf(store)).queue.session.number;
    await recordAll(store, [
      BaseArrived(
        pageReadOf(before, 'page-b'),
        session: session,
        point: readAt,
      ),
    ]);
    expect(
      pageOf(
        await store.readPage(strategyId, 'page-b'),
      ).elements.map((row) => row.publicId),
      contains('e9'),
    );
    expect(
      (await syncOf(store)).queue.landed.where((work) => work.shownWithout),
      isEmpty,
    );
  });

  test('my add stored before answers carried their read point, with a mark '
      'saying a read showed it missing, stays drawn and in the queue, and is '
      'not taken away by a later read of another page', () async {
    final server = Server();
    final storage = MemoryStorage();
    final store = await openCloudStore(MemoryEngine(storage));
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
    await store.close();
    final area = strategyArea(strategyId);
    final contents = {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };
    final landed = const LandedName(1, 0).name;
    final stored = jsonDecode(contents[area]![landed]!) as Map;
    contents[area]![landed] = jsonEncode({
      for (final MapEntry(:key, :value) in stored.entries)
        if (key != 'answeredAt') key: value,
      'shownWithout': true,
    });
    final legacy = await openCloudStore(MemoryEngine(MemoryStorage(contents)));
    expect((await syncOf(legacy)).queue.landed.single.shownWithout, isTrue);
    Future<List<String>> onPageB() async => [
      for (final row in pageOf(
        await legacy.readPage(strategyId, 'page-b'),
      ).elements)
        if (row is LiveElement) row.publicId,
    ];
    expect(await onPageB(), contains('e9'));
    await readServer(legacy, server.rows, pages: ['page-a']);
    expect(await onPageB(), contains('e9'));
    expect((await syncOf(legacy)).queue.landed, hasLength(1));
  });
}
