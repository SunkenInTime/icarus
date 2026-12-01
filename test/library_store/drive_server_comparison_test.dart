import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart' show RemotePageSnapshot;
import 'package:icarus/dev/drive/drive_cloud_store.dart';
import 'package:icarus/library_store/library_store_open.dart' show appCanRead;
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart'
    show
        at,
        openStore,
        pageList,
        pageSnapshot,
        secondPage,
        serverRows,
        servedAccount;

const point = ResultPoint(client: 1, connection: 1, snapshot: 1);

Future<LibraryStore> storeHolding(StrategyRowSet rows) async {
  final store = await openStore(MemoryStorage());
  final header = switch (pageListRead(pageList(rows))) {
    RowsRead(:final value) => value,
    RowsUnreadable(:final problem) => throw StateError(problem),
  };
  final page = switch (pageRead(pageSnapshot(rows), appCanRead)) {
    RowsRead(:final value) => value,
    RowsUnreadable(:final problem) => throw StateError(problem),
  };
  final added = await store.addCloudStrategy(
    servedAccount,
    StampedRead(header, point),
    [StampedRead(page, point)],
  );
  expect(added, isA<Saved<StrategySummary, LibraryRefusal>>());
  return store;
}

ServerReads serving(StrategyRowSet rows) => (
      pageList: (_) async => pageList(rows),
      page: (_, __) async => pageSnapshot(rows),
    );

Future<List<CloudStoreLine>> readBack(
  LibraryStore store,
  ServerReads server,
) async =>
    comparisonLines(
      when: 'after reopening the store',
      readAs: servedAccount.subject,
      held: await compareStoreWithServer(
        store,
        signedIn: servedAccount,
        server: server,
      ),
      expected: [(id: serverRows().strategy.publicId, name: 'Hand')],
      lagging: const [],
    );

List<String> problems(List<CloudStoreLine> lines) => [
      for (final line in lines)
        if (line.problem) line.text,
    ];

void main() {
  test('a store holding what the server holds reads back equal', () async {
    final rows = serverRows();
    final store = await storeHolding(rows);
    final lines = await readBack(store, serving(rows));
    expect(problems(lines), isEmpty);
    expect(
      [for (final line in lines) line.text],
      [contains('equal to the server\'s copy read as account-a, 1 pages')],
    );
    await store.close();
  });

  test(
      'a store behind the server on an item reads back with that item as a '
      'difference', () async {
    final store = await storeHolding(serverRows());
    final moved = serverRows(agentAt: const Offset(300, 400));
    final lines = await readBack(store, serving(moved));
    expect(problems(lines), [matches(RegExp(r'^CLOUDSTORE .*: item \S+: '))]);
    await store.close();
  });

  Future<LibraryStore> storeHoldingTheFirstOfTwoPages(
    MemoryStorage storage,
  ) async {
    final rows = serverRows();
    final store = await openStore(storage);
    final header = switch (pageListRead(pageList(rows, more: [secondPage()]))) {
      RowsRead(:final value) => value,
      RowsUnreadable(:final problem) => throw StateError(problem),
    };
    final page = switch (pageRead(pageSnapshot(rows), appCanRead)) {
      RowsRead(:final value) => value,
      RowsUnreadable(:final problem) => throw StateError(problem),
    };
    await store.addCloudStrategy(
      servedAccount,
      StampedRead(header, point),
      [StampedRead(page, point)],
    );
    return store;
  }

  ({ServerReads reads, List<String> pagesRead}) servingTwoPages(
    StrategyRowSet rows,
  ) {
    final second = secondPage();
    final pagesRead = <String>[];
    return (
      pagesRead: pagesRead,
      reads: (
        pageList: (_) async => pageList(rows, more: [second]),
        page: (_, pageId) async {
          pagesRead.add(pageId);
          return pageId == second.page.publicId
              ? RemotePageSnapshot(
                  page: second.page,
                  content: second.content,
                  elements: const [],
                  lineups: const [],
                  assetsById: const {},
                )
              : pageSnapshot(rows);
        },
      ),
    );
  }

  List<String> textOf(List<CloudStoreLine> lines) =>
      [for (final line in lines) line.text];

  test(
      'a page the store never held is left out, named, and not read from the '
      'server; a held page that differs still fails', () async {
    final store = await storeHoldingTheFirstOfTwoPages(MemoryStorage());
    final server = servingTwoPages(serverRows(agentAt: const Offset(300, 400)));
    final lines = await readBack(store, server.reads);
    expect(problems(lines), [matches(RegExp(r'^CLOUDSTORE .*: item \S+: '))]);
    expect(
      textOf(lines),
      contains(endsWith('1 pages the store never held, not compared: p2')),
    );
    expect(server.pagesRead, isNot(contains('p2')));
    await store.close();
  });

  test(
      'with a page left out, an equal comparison says only the pages '
      'compared are equal, and how many', () async {
    final store = await storeHoldingTheFirstOfTwoPages(MemoryStorage());
    final lines = await readBack(store, servingTwoPages(serverRows()).reads);
    expect(problems(lines), isEmpty);
    expect(textOf(lines), [
      endsWith('1 pages the store never held, not compared: p2'),
      endsWith('the 1 pages compared equal to the server\'s copy read as '
          'account-a, 1 of 2 pages not compared'),
    ]);
    expect(textOf(lines), isNot(contains(contains(', 2 pages'))));
    await store.close();
  });

  test(
      'a strategy held in the queue is never left partly compared or called '
      'equal: with pages the store gives no content for, it is not compared',
      () async {
    final storage = MemoryStorage();
    await (await storeHoldingTheFirstOfTwoPages(storage)).close();
    final contents = {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };
    contents[strategyArea(serverRows().strategy.publicId)]![
        'pending/${'7'.padLeft(16, '0')}'] = '{"version":99}';
    final store = await openStore(MemoryStorage(contents));
    expect(
      switch (await store.readStrategy(serverRows().strategy.publicId)) {
        Found(:final value) => value.sync,
        _ => null,
      },
      isA<CloudHeld>(),
    );
    final server = servingTwoPages(serverRows());
    final lines = await readBack(store, server.reads);
    expect(problems(lines), [
      allOf(
        contains('got no verdict'),
        contains('held in the queue, and the store gives no content for '
            'p1, p2'),
      ),
    ]);
    expect(textOf(lines), isNot(contains(contains('equal'))));
    expect(server.pagesRead, isEmpty);
    await store.close();
  });

  test(
      'a page with stored item rows that reads as not read (saved before its '
      'pictures were kept) is never skipped: a teammate\'s change on it fails '
      'the comparison', () async {
    final storage = MemoryStorage();
    await (await storeHoldingTheFirstOfTwoPages(storage)).close();
    final contents = {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };
    contents[strategyArea(serverRows().strategy.publicId)]!
        .removeWhere((key, _) => key.startsWith('assets/'));
    final store = await openStore(MemoryStorage(contents));
    expect(
      switch (await store.readPage(serverRows().strategy.publicId, 'p1')) {
        Found(:final value) => value.content,
        _ => null,
      },
      isA<ContentNotRead>(),
    );
    final server = servingTwoPages(serverRows(agentAt: const Offset(300, 400)));
    final lines = await readBack(store, server.reads);
    expect(problems(lines), [
      allOf(
        contains('no verdict'),
        contains('page p1: the store holds rows or owes a read for it'),
      ),
    ]);
    expect(
      textOf(lines),
      contains(endsWith('1 pages the store never held, not compared: p2')),
    );
    expect(textOf(lines), isNot(contains(contains('equal'))));
    await store.close();
  });

  test(
      'a page holding only a row of a kind this build cannot read is never '
      'skipped: it has no verdict, and the run fails', () async {
    final storage = MemoryStorage();
    await (await storeHoldingTheFirstOfTwoPages(storage)).close();
    final contents = {
      for (final MapEntry(:key, :value) in storage.contents.entries)
        key: {...value},
    };
    contents[strategyArea(serverRows().strategy.publicId)]![
            'content/${digestOf('p2')}/z/${digestOf('a-newer-kind')}'] =
        '{"kind":"newer"}';
    final store = await openStore(MemoryStorage(contents));
    expect(
      switch (await store.readPage(serverRows().strategy.publicId, 'p2')) {
        Found(:final value) => value.content,
        _ => null,
      },
      isA<ContentNotRead>(),
    );
    final server = servingTwoPages(serverRows());
    final lines = await readBack(store, server.reads);
    expect(problems(lines), [
      allOf(
        contains('no verdict'),
        contains('page p2: the store holds rows or owes a read for it'),
      ),
    ]);
    expect(textOf(lines), isNot(contains(contains('never held'))));
    await store.close();
  });

  test('a server read that fails is a verdict, not a thrown error', () async {
    final store = await storeHolding(serverRows());
    final lines = await readBack(
      store,
      (
        pageList: (_) async => throw StateError('the network is down'),
        page: (_, __) async => throw StateError('never asked'),
      ),
    );
    expect(
      problems(lines),
      [contains('could not read the server\'s copy: Bad state: the network')],
    );
    await store.close();
  });

  group('a page no watch is open on at the comparison', () {
    final strategy = serverRows().strategy.publicId;

    List<String> unjudgedOf(List<CloudStoreLine> lines) =>
        [for (final line in lines) ...line.unjudgedPages];

    Future<List<CloudStoreLine>> readBackWatching(
      LibraryStore store,
      ServerReads server,
      Set<String> watched,
    ) async =>
        comparisonLines(
          when: 'as the run left the store',
          readAs: servedAccount.subject,
          held: await compareStoreWithServer(
            store,
            signedIn: servedAccount,
            server: server,
            watched: {strategy: watched},
          ),
          expected: [(id: strategy, name: 'Hand')],
          lagging: const [],
        );

    LiveElement a1Of(StrategyRowSet rows) =>
        rows.elements.whereType<LiveElement>().first;

    StrategyRowSet withTeammateItem(StrategyRowSet rows) {
      final a1 = a1Of(rows);
      return rows.withRows([
        LiveElement(
          publicId: 'teammate-item',
          pagePublicId: a1.pagePublicId,
          payload: a1.payload,
          sortIndex: 5,
          revision: 1,
          unknownFields: a1.unknownFields,
        ),
      ]);
    }

    StrategyRowSet withA1At(StrategyRowSet rows, int revision) {
      final a1 = a1Of(rows);
      return rows.withRows([
        LiveElement(
          publicId: a1.publicId,
          pagePublicId: a1.pagePublicId,
          payload: a1.payload,
          sortIndex: a1.sortIndex,
          revision: revision,
          unknownFields: a1.unknownFields,
        ),
      ]);
    }

    test(
        'with a row the server added since the store read it, and nothing '
        'of this side\'s on it, is not judged, counted and named', () async {
      final store = await storeHolding(serverRows());
      final lines = await readBackWatching(
        store,
        serving(withTeammateItem(serverRows())),
        const {},
      );
      expect(problems(lines), isEmpty);
      expect(unjudgedOf(lines), ['$strategy/p1']);
      expect(
        textOf(lines),
        contains(endsWith('1 page not judged: read before a teammate\'s '
            'change and not open since: p1')),
      );
      await store.close();
    });

    test('with a row the server holds at a newer revision is not judged',
        () async {
      final store = await storeHolding(serverRows());
      final lines = await readBackWatching(
        store,
        serving(withA1At(serverRows(), 2)),
        const {},
      );
      expect(problems(lines), isEmpty);
      expect(unjudgedOf(lines), ['$strategy/p1']);
      expect(textOf(lines), contains(contains('1 page not judged')));
      await store.close();
    });

    test('a watched page behind the server is still a mismatch', () async {
      final store = await storeHolding(serverRows());
      final lines = await readBackWatching(
        store,
        serving(withTeammateItem(serverRows())),
        {'p1'},
      );
      expect(
          problems(lines), [contains('teammate-item: missing from the store')]);
      expect(unjudgedOf(lines), isEmpty);
      await store.close();
    });

    test('a row the store holds and the server does not is a mismatch',
        () async {
      final store = await storeHolding(withTeammateItem(serverRows()));
      final lines =
          await readBackWatching(store, serving(serverRows()), const {});
      expect(problems(lines), [contains('teammate-item: only in the store')]);
      expect(unjudgedOf(lines), isEmpty);
      await store.close();
    });

    test('a store ahead of the server on a row is a mismatch', () async {
      final store = await storeHolding(withA1At(serverRows(), 3));
      final lines =
          await readBackWatching(store, serving(serverRows()), const {});
      expect(problems(lines), [matches(RegExp(r': item \S+: '))]);
      expect(unjudgedOf(lines), isEmpty);
      await store.close();
    });

    test('a row that differs at the same revision is a mismatch', () async {
      final store = await storeHolding(serverRows());
      final lines = await readBackWatching(
        store,
        serving(serverRows(agentAt: const Offset(300, 400))),
        const {},
      );
      expect(problems(lines), [matches(RegExp(r': item \S+: '))]);
      expect(unjudgedOf(lines), isEmpty);
      await store.close();
    });

    LiveElement landedItem(StrategyRowSet rows) {
      final a1 = a1Of(rows);
      return LiveElement(
        publicId: 'landed-item',
        pagePublicId: a1.pagePublicId,
        payload: a1.payload,
        sortIndex: 7,
        revision: 1,
        unknownFields: a1.unknownFields,
      );
    }

    Future<LiveElement> landedAdd(LibraryStore store) async {
      final read = switch (await store.readStrategy(strategy)) {
        Found(:final value) => value,
        final other => throw StateError('$other'),
      };
      final item = landedItem(serverRows());
      await store.commitAs(
        servedAccount,
        strategy,
        ElementAddOp(
          opId: 'landed-add',
          elementPublicId: item.publicId,
          pagePublicId: item.pagePublicId,
          payload: item.payload,
          sortIndex: item.sortIndex,
        ),
        seen: read,
      );
      Future<Recorded> record(List<QueueEvent> events) async =>
          switch (await store.record(servedAccount, strategy, events)) {
            Saved(:final value) => value,
            final other => throw StateError('$other'),
          };
      final claimed = await record([
        BatchClaimed(
          clientId: 'this-side',
          opIds: ['landed-add'],
          at: DateTime.utc(2026, 1, 2),
        ),
      ]);
      final sent = [
        for (final outcome in claimed.outcomes)
          if (outcome case ReportApplied(:final effects)) ...effects,
      ].whereType<SendBatch>().single;
      await record([
        OpAnswered(
          sent.attempt,
          AppliedAnswer(
            'landed-add',
            revision: 1,
            life: at.millisecondsSinceEpoch,
          ),
          point: const ResultPoint(client: 1, connection: 1, snapshot: 2),
        ),
      ]);
      final queue = switch (await store.readStrategy(strategy)) {
        Found(value: StrategyContent(sync: CloudStrategy(:final queue))) =>
          queue,
        final other => throw StateError('$other'),
      };
      expect(queue.landed, isNotEmpty);
      return switch (await store.readPage(strategy, item.pagePublicId)) {
        Found(:final value) => value.elements
            .whereType<LiveElement>()
            .singleWhere((row) => row.publicId == item.publicId),
        final other => throw StateError('$other'),
      };
    }

    LiveElement changed(LiveElement row, {int? revision, int? sortIndex}) =>
        LiveElement(
          publicId: row.publicId,
          pagePublicId: row.pagePublicId,
          payload: row.payload,
          sortIndex: sortIndex ?? row.sortIndex,
          revision: revision ?? row.revision,
          unknownFields: row.unknownFields,
        );

    test(
        'an item of this side\'s that landed, which a teammate changed '
        'since, is behind like any other and not judged', () async {
      final store = await storeHolding(serverRows());
      final landed = await landedAdd(store);
      final lines = await readBackWatching(
        store,
        serving(
          serverRows().withRows([
            changed(landed, revision: landed.revision + 1, sortIndex: 8),
          ]),
        ),
        const {},
      );
      expect(problems(lines), isEmpty);
      expect(unjudgedOf(lines), ['$strategy/p1']);
      expect(textOf(lines), contains(contains('1 page not judged')));
      await store.close();
    });

    test(
        'an item of this side\'s that landed, which the server holds at '
        'the same revision with other content, is a mismatch', () async {
      final store = await storeHolding(serverRows());
      final landed = await landedAdd(store);
      final lines = await readBackWatching(
        store,
        serving(serverRows().withRows([changed(landed, sortIndex: 8)])),
        const {},
      );
      expect(problems(lines), [contains('landed-item')]);
      expect(unjudgedOf(lines), isEmpty);
      expect(textOf(lines), isNot(contains(contains('not judged'))));
      await store.close();
    });

    test(
        'an unwatched page equal to the server is judged, and none is '
        'counted as not judged', () async {
      final store = await storeHolding(serverRows());
      final lines =
          await readBackWatching(store, serving(serverRows()), const {});
      expect(problems(lines), isEmpty);
      expect(textOf(lines), contains(contains('equal to the server')));
      expect(unjudgedOf(lines), isEmpty);
      await store.close();
    });

    test(
        'two strategies each with a page not judged count two pages, '
        'however many times they are compared', () {
      ServerComparison behindOn(String strategyId) => (
            strategyId: strategyId,
            name: strategyId,
            verdict: const Compared(
              pages: 2,
              unjudged: [],
              differences: [],
              compared: 1,
              behind: ['p1'],
            ),
          );
      List<CloudStoreLine> compared(String when) => comparisonLines(
            when: when,
            readAs: servedAccount.subject,
            held: [behindOn('first'), behindOn('second')],
            expected: const [],
            lagging: const [],
          );
      final counted = {
        ...unjudgedOf(compared('as the run left the store')),
        ...unjudgedOf(compared('after reopening the store')),
      };
      expect(counted, {'first/p1', 'second/p1'});
    });

    test(
        'a page this side has work queued on is a mismatch, even where a '
        'teammate\'s later change leaves the store looking behind', () async {
      final store = await storeHolding(serverRows());
      final read = switch (await store.readStrategy(strategy)) {
        Found(:final value) => value,
        final other => throw StateError('$other'),
      };
      final a1 = a1Of(serverRows());
      final saved = await store.commitAs(
        servedAccount,
        strategy,
        ElementDeleteOp(
          opId: 'queued-delete',
          elementPublicId: a1.publicId,
          pagePublicId: a1.pagePublicId,
          expectedElementRevision: a1.revision,
        ),
        seen: read,
      );
      expect(saved, isA<Saved<Committed, CommitRefusal>>());
      final lines = await readBackWatching(
        store,
        serving(withA1At(serverRows(), 3)),
        const {},
      );
      expect(problems(lines), isNotEmpty);
      expect(unjudgedOf(lines), isEmpty);
      expect(textOf(lines), isNot(contains(contains('not judged'))));
      await store.close();
    });
  });
}
