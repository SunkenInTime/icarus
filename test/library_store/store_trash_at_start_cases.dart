import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_store/library_migration_start.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/sqlite_storage.dart';

import '../library_rows/generated_strategies.dart';
import 'hive_scratch.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

Future<int> _revision(LibraryStore store) async =>
    switch (await store.readStrategy('a')) {
      Found(value: StrategyContent(strategy: ReadableStrategy(:final revision))) =>
        revision,
      final other => fail('$other'),
    };

Future<Map<String, bool>> _pagesAndWhetherTrashed(LibraryStore store) async =>
    switch (await store.readStrategy('a')) {
      Found(:final value) => {
          for (final page in value.pages) page.publicId: page is TrashedPage,
        },
      final other => fail('$other'),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    directory = await Directory.systemTemp.createTemp('icarus-trash-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => directory.path);
    await openScratchHive(directory, strategies: [
      generatedStrategy(Optionals.set).copyWith(id: 'a', name: 'Alpha')
        ..folderID = null,
    ]);
  });
  tearDown(() async {
    LocalLibrary.source = const NoLocalLibrary();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    await directory.delete(recursive: true);
  });

  Future<void> started(Future<void> Function(LibraryStore store) served) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await openLibraryOnStore(
      container,
      hiveDirectory: directory.path,
      allowsLocalLibrary: true,
      build: '',
      bringUpToDate: () async {},
      servedAgain: () {},
      firstFrame: Future.value(),
    );
    expect(
      container.read(libraryOnStoreProvider),
      isA<LibraryServedFromStore>(),
    );
    final store = switch (container.read(libraryStoreProvider)) {
      LibraryStoreReady(:final store) => store,
      final other => fail('$other'),
    };
    await served(store);
    await container.read(libraryStoreProvider.notifier).close();
  }

  Future<void> trashedOnDisk(String pageId, {required Duration ago}) async {
    final engine = SqliteEngine(libraryStoreFile(directory.path).path);
    final store = switch (await LibraryStore.open(
      engine,
      canRead: appCanRead,
      clock: () => DateTime.now().toUtc().subtract(ago),
      writesAt: Settings.versionNumber,
    )) {
      StoreOpened(:final store) => store,
      StoreNotOpened(:final problem) => fail('$problem'),
    };
    expect(
      await store.commit(
        'a',
        PageDeleteOp(
          opId: 'trash-$pageId',
          pagePublicId: pageId,
          expectedStrategyRevision: await _revision(store),
        ),
      ),
      isA<Saved<Committed, CommitRefusal>>(),
    );
    await store.close();
    await engine.close();
  }

  test(
      'the store the app opens takes an op on a strategy this version wrote, '
      'and a page it trashes can be restored for as long as the server keeps '
      'one', () async {
    await started((store) async {
      expect(
        await store.commit(
          'a',
          PageDeleteOp(
            opId: 'trash',
            pagePublicId: 'page-attack',
            expectedStrategyRevision: await _revision(store),
          ),
        ),
        isA<Saved<Committed, CommitRefusal>>(),
      );
      final trashed = switch (await store.readStrategy('a')) {
        Found(:final value) =>
          value.pages.whereType<ConfirmedTrashedPage>().single,
        final other => fail('$other'),
      };
      expect(
        trashed.restorableUntil!.difference(trashed.deletedAt),
        const Duration(days: 30),
      );
    });
  });

  test(
      'after the library opens, a page whose time in the trash is up is gone '
      'and one whose time is not up is still in the trash', () async {
    await started((_) async {});
    await trashedOnDisk('page-attack', ago: const Duration(days: 31));
    await trashedOnDisk('page-defense', ago: const Duration(days: 29));

    await started((store) async {
      for (var waits = 0; waits < 100; waits++) {
        if ((await _pagesAndWhetherTrashed(store)).length == 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await _pagesAndWhetherTrashed(store), {
        'page-defense': true,
        'page-duplicated': false,
      });
      expect(
        (await const LocalLibrary().readStrategy('a'))!
            .pages
            .map((page) => page.id),
        ['page-duplicated'],
      );
    });
  });
}
