import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus_library/icarus_library.dart';

/// [oldLibraryFolder] is null in a browser, which has no folder to name.
typedef MigrationAtStart = ({
  LibraryMigration migration,
  String? oldLibraryFolder,
});

final libraryMigrationProvider = StateProvider<MigrationAtStart?>(
  (ref) => null,
);

sealed class LibraryOnStore {
  const LibraryOnStore();
}

final class LibraryServedFromStore extends LibraryOnStore {
  const LibraryServedFromStore(this.loading);

  final Duration loading;
}

final class LibraryNotServed extends LibraryOnStore {
  const LibraryNotServed({
    required this.why,
    required this.oldLibraryFolder,
    required this.tryAgain,
    required this.tries,
  });

  final String why;
  final int tries;
  final String? oldLibraryFolder;
  final Future<void> Function() tryAgain;
}

final libraryOnStoreProvider = StateProvider<LibraryOnStore?>((ref) => null);

final tryStoreAgainProvider = Provider<Future<void> Function()>(
  (ref) => () async => ref.read(libraryStoreProvider.notifier).tryAgain(),
);

Future<Future<LibraryStoreOpened>?> openLibraryOnStore(
  ProviderContainer container, {
  required String? hiveDirectory,
  required bool allowsLocalLibrary,
  required String build,
  required Future<void> Function() bringUpToDate,
  required void Function() servedAgain,
  required Future<void> firstFrame,
}) async {
  Future<Future<LibraryStoreOpened>?> move() => moveLibraryIntoStore(
        container,
        hiveDirectory: hiveDirectory,
        allowsLocalLibrary: allowsLocalLibrary,
        build: build,
      );
  var tries = 1;
  late final Future<void> Function() tryAgain;
  Future<void>? trying;
  Future<void> tryOnce() async {
    tries++;
    await container.read(libraryStoreProvider.notifier).close();
    await move();
    if (await _serve(container, tryAgain, tries, firstFrame)
        is LibraryServedFromStore) {
      await bringUpToDate();
      servedAgain();
    }
  }

  final notifier = container.read(libraryStoreProvider.notifier);
  Future<void> reopen() async => notifier.tryAgain();
  tryAgain = () => trying ??= switch (container.read(libraryStoreProvider)) {
        LibraryStoreStopped() => reopen(),
        _ => tryOnce(),
      }
          .whenComplete(() => trying = null);
  final opening = await move();
  if (opening != null) {
    notifier.attachAfterReopen((store) async {
      switch (
          await _serve(container, tryAgain, tries, firstFrame, from: store)) {
        case LibraryServedFromStore():
          await bringUpToDate();
          servedAgain();
        case LibraryNotServed(:final why):
          switch (container.read(libraryMigrationProvider)?.migration) {
            case MigrationWasFinished() || MigrationFinishedNow():
              throw StateError(why);
            case MigrationStopped() ||
                  MigrationRecordUnreadable() ||
                  MigrationNotRun() ||
                  null:
              break;
          }
      }
    });
    await _serve(container, tryAgain, tries, firstFrame);
  }
  return opening;
}

var _heldBefore = const <String>[];

Future<LibraryOnStore> _serve(
  ProviderContainer container,
  Future<void> Function() tryAgain,
  int tries,
  Future<void> firstFrame, {
  LibraryStore? from,
}) async {
  final atStart = container.read(libraryMigrationProvider)!;
  final String why;
  switch (atStart.migration) {
    case MigrationWasFinished() || MigrationFinishedNow():
      final opened = container.read(libraryStoreProvider);
      final serving = from ??
          switch (opened) {
            LibraryStoreReady(:final store) => store,
            _ => null,
          };
      if (serving == null) {
        why = 'the store is not open: $opened';
      } else {
        final loading = Stopwatch()..start();
        _heldBefore = switch (LocalLibrary.source) {
          LibraryInStore(:final library) => library.strategies.ids,
          LibraryNotOpened() => _heldBefore,
          NoLocalLibrary() => const [],
        };
        StoreLibrary? served;
        switch (await StoreLibrary.load(
          serving,
          holding: _heldBefore,
          lost: (why) {
            _heldBefore = served?.strategies.ids ?? _heldBefore;
            _notServed(container, atStart, why, tryAgain, tries);
          },
        )) {
          case StoreLibraryLoaded(:final library):
            served = library;
            LocalLibrary.source = LibraryInStore(library);
            bool stillServed() => switch (LocalLibrary.source) {
                  LibraryInStore(library: final served) =>
                    identical(served, library),
                  _ => false,
                };
            unawaited(firstFrame.then((_) async {
              await library.writeBackRebuiltSummaries(stillServed: stillServed);
              await library.purgeExpiredTrash(stillServed: stillServed);
            }));
            return container.read(libraryOnStoreProvider.notifier).state =
                LibraryServedFromStore(loading.elapsed);
          case StoreLibraryNotLoaded(why: final notLoaded):
            why = notLoaded;
        }
      }
    case MigrationStopped(:final failure):
      why = 'the copy stopped: $failure';
    case MigrationRecordUnreadable(:final problem):
      why = 'the record of the copy cannot be read: $problem';
    case MigrationNotRun(why: final notRun):
      why = notRun;
  }
  return _notServed(container, atStart, why, tryAgain, tries);
}

LibraryNotServed _notServed(
  ProviderContainer container,
  MigrationAtStart atStart,
  String why,
  Future<void> Function() tryAgain,
  int tries,
) {
  LocalLibrary.source = const LibraryNotOpened();
  AppErrorReporter.reportError(
    "The library couldn't be opened from its new storage: $why",
    source: 'main.libraryOnStore',
    promptUser: false,
  );
  return container.read(libraryOnStoreProvider.notifier).state =
      LibraryNotServed(
    why: why,
    oldLibraryFolder: atStart.oldLibraryFolder,
    tryAgain: tryAgain,
    tries: tries,
  );
}

Future<Future<LibraryStoreOpened>?> moveLibraryIntoStore(
  ProviderContainer container, {
  required String? hiveDirectory,
  required bool allowsLocalLibrary,
  required String build,
}) async {
  final place = storePlaceOf(hiveDirectory);
  if (!allowsLocalLibrary || place == null) return null;
  final opening =
      container.read(libraryStoreProvider.notifier).open(place, build: build);
  final migration = switch (await opening) {
    LibraryStoreReady(
      store: LibraryStore(migration: final MigrationFinished record)
    ) =>
      MigrationWasFinished(record),
    LibraryStoreReady(
      store: LibraryStore(migration: MigrationUnreadable(:final problem)),
    ) =>
      MigrationRecordUnreadable(problem),
    LibraryStoreReady(:final store) =>
      await _copyFromHive(store, hiveDirectory),
    final notReady => MigrationNotRun('the store did not open: $notReady'),
  };
  container.read(libraryMigrationProvider.notifier).state = (
    migration: migration,
    oldLibraryFolder: hiveDirectory,
  );
  return opening;
}

Future<LibraryMigration> _copyFromHive(
  LibraryStore store,
  String? hiveDirectory,
) async {
  if (!await LocalLibrary.hiveLibraryIn(hiveDirectory)) {
    return migrateLibraryIntoStore(store, strategies: [], folders: []);
  }
  await LocalLibrary.openHiveBoxes();
  return migrateLibraryIntoStore(
    store,
    strategies: _ownIdFirst([
      for (final (:key, :strategy) in const LocalLibrary().hiveStrategyRecords)
        (own: '$key' == strategy.id, record: strategy),
    ]),
    folders: _ownIdFirst([
      for (final (:key, :folder) in const LocalLibrary().hiveFolderRecords)
        (own: '$key' == folder.id, record: folder),
    ]),
  );
}

Future<void> recordLeftBehindClosed(
  ProviderContainer container,
  MigrationFinished record,
) async {
  if (container.read(libraryStoreProvider)
      case LibraryStoreReady(:final store)) {
    switch (await store.recordMigration(record.closedLeftBehind())) {
      case Saved() || NothingToSave():
        break;
      case Refused() || NotSaved() || SaveInDoubt():
        AppErrorReporter.reportError(
          "Couldn't record that the left-behind dialog was closed; it shows "
          'again next start',
          source: 'main.libraryOnStore',
          promptUser: false,
        );
    }
  }
}

List<T> _ownIdFirst<T>(List<({bool own, T record})> records) => [
      for (final entry in records)
        if (entry.own) entry.record,
      for (final entry in records)
        if (!entry.own) entry.record,
    ];
