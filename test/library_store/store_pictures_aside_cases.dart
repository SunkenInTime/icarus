import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_unused_images.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';

const _id = 'strategy-set';
const _trashed = 'page-attack';

StrategyData _sample() => generatedStrategy(Optionals.set)..folderID = null;

Set<String> _picturesOn(StrategyPage page) => {
      for (final image in page.imageData) image.pictureId,
      for (final link in page.lineUpLinks)
        for (final image in link.images) image.id,
    };

StrategyPage _pageOf(String id) =>
    _sample().pages.firstWhere((page) => page.id == id);

void main() {
  late MemoryStorage storage;
  late LibraryStore store;
  const library = LocalLibrary();

  Future<void> open() async {
    store = switch (await LibraryStore.open(
      MemoryEngine(storage),
      canRead: appCanRead,
      writesAt: Settings.versionNumber,
    )) {
      StoreOpened(:final store) => store,
      StoreNotOpened(:final problem) => fail('$problem'),
    };
    addTearDown(store.close);
    LocalLibrary.source = LibraryInStore(
      switch (await StoreLibrary.load(store, lost: (why) => fail(why))) {
        StoreLibraryLoaded(:final library) => library,
        StoreLibraryNotLoaded(:final why) => fail(why),
      },
    );
  }

  Future<void> trashThePage() async {
    expect(
      await store.commit(
        _id,
        const PageDeleteOp(
          opId: 'trash-the-page',
          pagePublicId: _trashed,
          expectedStrategyRevision: 1,
        ),
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
  }

  setUp(() async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    storage = MemoryStorage();
    await open();
    await migrateLibraryIntoStore(store, strategies: [_sample()], folders: []);
    await store.close();
    await open();
  });
  tearDown(() => LocalLibrary.source = const NoLocalLibrary());

  test('the sample page has pictures of both kinds', () {
    final page = _pageOf(_trashed);
    expect(page.imageData, isNotEmpty);
    expect(page.lineUpLinks.expand((link) => link.images), isNotEmpty);
  });

  test('with no trash and no draft, no picture is kept aside', () async {
    expect(await library.picturesKeptAside(_id), isEmpty);
    await library.readStrategy(_id);
    expect(await library.picturesKeptAside(_id), isEmpty);
  });

  test('the pictures on a trashed page are kept aside', () async {
    await trashThePage();
    await store.unload(_id);
    expect(await library.readStrategy(_id), isNotNull);
    expect(
      await library.picturesKeptAside(_id),
      _picturesOn(_pageOf(_trashed)),
    );
  });

  test(
      'a picture only the draft still uses is kept aside, and one only a '
      'trashed page of the draft uses', () async {
    expect(await store.makeDraft(_id), isA<Saved<int, LibraryRefusal>>());
    final picture = _pageOf(_trashed).imageData.single.pictureId;
    for (final page in _sample().pages) {
      final images = switch (await store.readPage(_id, page.id)) {
        Found(:final value) => value.elements
            .whereType<LiveElement>()
            .where((row) => row.payload.kind == ElementKind.image)
            .toList(),
        final other => fail('$other'),
      };
      for (final image in images) {
        expect(
          await store.commit(
            _id,
            ElementDeleteOp(
              opId: 'delete-${image.publicId}',
              elementPublicId: image.publicId,
              pagePublicId: page.id,
              expectedElementRevision: image.revision,
            ),
          ),
          isA<Saved<Committed, CommitRefusal>>(),
        );
      }
    }
    await store.unload(_id);
    final opened = (await library.readStrategy(_id))!;
    expect(opened.pages.expand((page) => page.imageData), isEmpty);
    expect(await library.picturesKeptAside(_id), contains(picture));
    final kept = <String>{};
    await deleteImagesNothingUses(
      opened,
      (_, used) async => kept.addAll(used),
    );
    expect(kept, contains(picture));

    for (final page in _sample().pages.skip(1)) {
      final image = switch (await store.readPage(_id, page.id, draft: true)) {
        Found(:final value) => value.elements
            .whereType<LiveElement>()
            .firstWhere((row) => row.payload.kind == ElementKind.image),
        final other => fail('$other'),
      };
      expect(
        await store.commit(
          _id,
          ElementDeleteOp(
            opId: 'draft-delete-${image.publicId}',
            elementPublicId: image.publicId,
            pagePublicId: page.id,
            expectedElementRevision: image.revision,
          ),
          draft: true,
        ),
        isA<Saved<Committed, CommitRefusal>>(),
      );
    }
    expect(_sample().pages.first.id, _trashed);
    expect(
      await store.commit(
        _id,
        const PageDeleteOp(
          opId: 'trash-in-the-draft',
          pagePublicId: _trashed,
          expectedStrategyRevision: 1,
        ),
        draft: true,
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
    expect(await library.picturesKeptAside(_id), contains(picture));

    expect(await store.discardDraft(_id), isA<Saved<int, LibraryRefusal>>());
    expect(await library.picturesKeptAside(_id), isEmpty);
  });

  Future<void> spoilAnItem(String area) async {
    await store.close();
    final name = storage.contents[area]!.keys.firstWhere(
      (key) => key.startsWith('content/${digestOf(_trashed)}/e/'),
    );
    final spoiled = storage.contents[area]![name]!.replaceFirst(
      RegExp('"payloadVersion":[0-9]+'),
      '"payloadVersion":999',
    );
    expect(spoiled, isNot(storage.contents[area]![name]));
    storage = MemoryStorage({
      ...storage.contents,
      area: {...storage.contents[area]!, name: spoiled},
    });
    await open();
  }

  test(
      'a strategy with an item that cannot be read on a trashed page does '
      'not open, so no file of it is deleted', () async {
    await trashThePage();
    await spoilAnItem(strategyArea(_id));
    expect(await library.readStrategy(_id), isNull);
  });

  test(
      'an item that cannot be read in the draft leaves the pictures not '
      'known', () async {
    expect(await store.makeDraft(_id), isA<Saved<int, LibraryRefusal>>());
    await spoilAnItem('d/${digestOf(_id)}');
    expect(await library.readStrategy(_id), isNotNull);
    expect(await library.picturesKeptAside(_id), isNull);
  });

  test(
      'a page row that cannot be read in the draft leaves the pictures not '
      'known', () async {
    expect(await store.makeDraft(_id), isA<Saved<int, LibraryRefusal>>());
    await store.close();
    final area = 'd/${digestOf(_id)}';
    storage = MemoryStorage({
      ...storage.contents,
      area: {
        ...storage.contents[area]!,
        'page/${digestOf(_trashed)}': '{"publicId": "half',
      },
    });
    await open();
    expect(await library.readStrategy(_id), isNotNull);
    expect(await library.picturesKeptAside(_id), isNull);
  });

  group('when a local strategy opens', () {
    test(
        'the files kept are the pictures on its pages and the ones kept '
        'aside', () async {
      await trashThePage();
      await store.unload(_id);
      final opened = (await library.readStrategy(_id))!;
      expect(opened.pages.map((page) => page.id), isNot(contains(_trashed)));
      final asked = <String, Set<String>>{};
      await deleteImagesNothingUses(
        opened,
        (id, used) async => asked[id] = used.toSet(),
      );
      expect(asked, {
        _id: {for (final page in _sample().pages) ..._picturesOn(page)},
      });
    });

    test('no file is deleted when the pictures kept aside are not known',
        () async {
      LocalLibrary.source = const NoLocalLibrary();
      var asked = 0;
      await deleteImagesNothingUses(_sample(), (_, __) async => asked++);
      expect(asked, 0);
    });
  });
}
