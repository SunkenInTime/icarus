import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_store_support.dart';
import 'cloud_support.dart';
import 'store_support.dart';
import 'support.dart';

const answers = 20;

final class Refreshes {
  Refreshes(LibraryStore store) {
    store.changes.listen((change) {
      if (change is StrategyRefreshed &&
          change.strategyPublicId == strategyId) {
        count++;
      }
    });
  }

  int count = 0;
}

Future<void> settled() => Future<void>.delayed(Duration.zero);

Future<void> sameAnswersAgain(LibraryStore store, int times) async {
  for (var n = 0; n < times; n++) {
    await recordAll(store, [
      await arrivalIn(store, headerReadOf(initialRows())),
    ]);
    await recordAll(store, [
      await arrivalIn(store, pageReadOf(initialRows(), 'page-a')),
    ]);
  }
  await settled();
}

Future<LibraryStore> readOnce(MemoryStorage storage) async {
  final store = await openCloudStore(MemoryEngine(storage));
  await addCloud(store, initialRows());
  await readServer(store, initialRows());
  return store;
}

void main() {
  test('the same page list and page answered again at newer snapshots write '
      'nothing and refresh nothing', () async {
    final (engine, counts) = counting(MemoryEngine(MemoryStorage()));
    final store = await openCloudStore(engine);
    await addCloud(store, initialRows());
    await readServer(store, initialRows());
    await settled();
    final refreshes = Refreshes(store);
    counts.reset();

    await sameAnswersAgain(store, answers);

    expect(counts.commits, 0);
    expect(refreshes.count, 0);
  });

  test('an answer of the same page that reaches a nothing-to-do answer\'s '
      'mark clears it and refreshes', () async {
    final store = await readOnce(MemoryStorage());
    savedValue(
      await store.commitAs(
        testAccount,
        strategyId,
        movePatch('move', x: 0),
        seen: await seenIn(store),
      ),
    );
    final sent = await claimAll(store);
    await recordAll(store, [
      OpAnswered(
        sent.attempt,
        const NoopAnswer(
          'move',
          revision: 1,
          replay: NoopReplay.notApplied,
          life: fixtureLife,
        ),
        point: tick(),
      ),
    ]);
    expect((await syncOf(store)).queue.shown.marks.isEmpty, isFalse);
    await settled();
    final refreshes = Refreshes(store);

    await sameAnswersAgain(store, 1);

    expect((await syncOf(store)).queue.shown.marks.isEmpty, isTrue);
    expect(refreshes.count, greaterThan(0));
  });

  test('an answer of the same page pays the read owed after a refused one '
      'and refreshes', () async {
    final store = await readOnce(MemoryStorage());
    await recordAll(store, [
      await readRefusedIn(store, 'page-a', 'the page could not be read'),
    ]);
    expect(
      (await syncOf(store)).queue.shown.pageRead('page-a'),
      isA<ReadRefused>(),
    );
    await settled();
    final refreshes = Refreshes(store);

    await sameAnswersAgain(store, 1);

    expect(
      (await syncOf(store)).queue.shown.pageRead('page-a'),
      const ReadThisSession(),
    );
    expect(refreshes.count, greaterThan(0));
  });

  test('after a restart, the first answer of the same page marks the page '
      'read this session and refreshes', () async {
    final storage = MemoryStorage();
    await (await readOnce(storage)).close();
    final store = await openCloudStore(MemoryEngine(storage));
    await recordAll(store, [
      const AppRestarted(build: build),
      ConnectionReturned(currentGeneration),
    ]);
    expect(
      (await syncOf(store)).queue.shown.pageRead('page-a'),
      isNot(const ReadThisSession()),
    );
    await settled();
    final refreshes = Refreshes(store);

    await sameAnswersAgain(store, 1);

    expect(
      (await syncOf(store)).queue.shown.pageRead('page-a'),
      const ReadThisSession(),
    );
    expect(refreshes.count, greaterThan(0));
  });

  test('a page list that changes only the account\'s role refreshes', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    final rows = initialRows();
    savedValue(
      await store.addCloudStrategy(
        testAccount,
        stamped(listWithRole(rows, const RoleKnown(CloudRole.editor))),
        stampedPages(pageReadsOf(rows)),
      ),
    );
    await settled();
    final refreshes = Refreshes(store);

    await recordAll(store, [
      await arrivalIn(
        store,
        listWithRole(rows, const RoleKnown(CloudRole.viewer)),
      ),
    ]);
    await settled();

    expect(
      (await syncOf(store)).roleOf(testAccount),
      const RoleKnown(CloudRole.viewer),
    );
    expect(refreshes.count, greaterThan(0));
  });

  test('a page result whose rows are unchanged and whose picture finished '
      'uploading refreshes', () async {
    final store = await openCloudStore(MemoryEngine(MemoryStorage()));
    final rows = initialRows();
    savedValue(
      await store.addCloudStrategy(testAccount, stamped(headerReadOf(rows)), [
        stamped(withPictures(rows, 'page-a', {'p1': upload('pending')})),
        stamped(pageReadOf(rows, 'page-b') as PageRead),
      ]),
    );
    await settled();
    final refreshes = Refreshes(store);

    await recordAll(store, [
      await arrivalIn(
        store,
        withPictures(rows, 'page-a', {'p1': upload('active')}),
      ),
    ]);
    await settled();

    expect(switch (pageOf(await store.readPage(strategyId, 'page-a')).content) {
      ContentShown(:final pictures) => pictures['p1']?.uploadStatus,
      ContentNotRead() => null,
    }, 'active');
    expect(refreshes.count, greaterThan(0));
  });
}

HeaderRead listWithRole(StrategyRowSet rows, StrategyRole role) => HeaderRead(
  strategy: rows.strategy,
  pages: rows.pages.toList(),
  settings: rows.settings.toList(),
  role: role,
);

PictureAsset upload(String status) => PictureAsset(
  provider: 'r2',
  uploadStatus: status,
  fileExtension: 'png',
  url: status == 'active' ? 'https://images.example/p1.png' : null,
);

PageRead withPictures(
  StrategyRowSet rows,
  String page,
  Map<String, PictureAsset> pictures,
) {
  final read = pageReadOf(rows, page) as PageRead;
  return PageRead(
    page: read.page,
    elements: read.elements,
    lineupGroups: read.lineupGroups,
    pictures: pictures,
  );
}
