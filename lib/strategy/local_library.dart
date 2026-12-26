import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/strategy/library_records.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart'
    show BatchResult, LibraryStore, StrategyOp;

sealed class LibraryWrite {
  const LibraryWrite();

  void orThrow() {
    switch (this) {
      case LibraryWritten():
        return;
      case LibraryWriteFailed(:final error, :final stackTrace):
        Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

final class LibraryWritten extends LibraryWrite {
  const LibraryWritten();
}

final class LibraryWriteFailed extends LibraryWrite {
  const LibraryWriteFailed(
    this.error,
    this.stackTrace, {
    this.mayHaveLanded = false,
  });

  final Object error;
  final StackTrace stackTrace;
  final bool mayHaveLanded;
}

final class FolderPlaceRefused implements Exception {
  const FolderPlaceRefused(this.words);

  final String words;

  @override
  String toString() => words;
}

LibraryWriteFailed? folderPlaceRefused(
  Folder folder,
  String? parentId,
  LibraryRecords<Folder> folders,
) =>
    switch (_placeRefusal(folder, parentId, folders)) {
      final words? =>
        LibraryWriteFailed(FolderPlaceRefused(words), StackTrace.current),
      null => null,
    };

String? _placeRefusal(
  Folder folder,
  String? parentId,
  LibraryRecords<Folder> folders,
) {
  final seen = <String>{};
  for (String? at = parentId; at != null; at = folders.get(at)?.parentID) {
    if (at == folder.id) {
      return 'the folder ${folder.id} would be inside itself';
    }
    if (!folders.containsKey(at)) return 'the folder $at is not in the library';
    if (!seen.add(at)) return 'the folders above ${folder.id} form a loop';
  }
  return null;
}

sealed class LocalLibrarySource {
  const LocalLibrarySource();
}

final class LibraryInStore extends LocalLibrarySource {
  const LibraryInStore(this.library);

  final StoreLibrary library;
}

final class LibraryNotOpened extends LocalLibrarySource {
  const LibraryNotOpened();
}

final class NoLocalLibrary extends LocalLibrarySource {
  const NoLocalLibrary();
}

final class LibraryNotOpenedWrite implements Exception {
  const LibraryNotOpenedWrite();

  @override
  String toString() => 'the library could not be opened, so nothing was saved';
}

final class LibraryNotOpenedExport implements Exception {
  const LibraryNotOpenedExport();

  @override
  String toString() =>
      'the library could not be opened, so nothing was exported';
}

final _nothingHeld = StoreRecords<Never>();

final class LocalLibrary {
  const LocalLibrary();

  static LocalLibrarySource source = const NoLocalLibrary();

  Box<StrategyData> get _strategyBox =>
      Hive.box<StrategyData>(HiveBoxNames.strategiesBox);

  Box<Folder> get _folderBox => Hive.box<Folder>(HiveBoxNames.foldersBox);

  /// Whether Hive holds a library from before the store: files in
  /// [directory], or, with no directory, this browser's databases.
  static Future<bool> hiveLibraryIn(String? directory) async {
    for (final box in [HiveBoxNames.strategiesBox, HiveBoxNames.foldersBox]) {
      final exists = directory == null
          ? await Hive.boxExists(box)
          : File('$directory${Platform.pathSeparator}$box.hive').existsSync();
      if (exists) return true;
    }
    return false;
  }

  static Future<void> openHiveBoxes() async {
    await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
    await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
  }

  LibraryRecords<StrategyData> get strategyRecords => switch (source) {
        LibraryInStore(:final library) => library.strategies,
        LibraryNotOpened() || NoLocalLibrary() => _nothingHeld,
      };

  LibraryRecords<Folder> get folderRecords => switch (source) {
        LibraryInStore(:final library) => library.folders,
        LibraryNotOpened() || NoLocalLibrary() => _nothingHeld,
      };

  static bool get isOpen => switch (source) {
        LibraryInStore() => true,
        LibraryNotOpened() || NoLocalLibrary() => false,
      };

  StrategyData? storedStrategy(String id) => strategyRecords.get(id);

  bool holdsStrategy(String id) => switch (source) {
        LibraryInStore(:final library) => library.summaries.containsKey(id),
        LibraryNotOpened() || NoLocalLibrary() => false,
      };

  Iterable<StrategyData> get storedStrategies => strategyRecords.values;

  Folder? storedFolder(String id) => folderRecords.get(id);

  bool holdsFolder(String id) => folderRecords.containsKey(id);

  Iterable<Folder> get storedFolders => folderRecords.values;

  Iterable<({Object key, StrategyData strategy})> get hiveStrategyRecords => [
        for (final key in _strategyBox.keys)
          if (_strategyBox.get(key) case final strategy?)
            (key: key as Object, strategy: strategy),
      ];

  Iterable<({Object key, Folder folder})> get hiveFolderRecords => [
        for (final key in _folderBox.keys)
          if (_folderBox.get(key) case final folder?)
            (key: key as Object, folder: folder),
      ];

  List<Stream<String>> boxEvents() =>
      [strategyRecords.changes(), folderRecords.changes()];

  Future<LibraryWrite> changePages(StrategyData strategy) => _put(strategy);

  Future<LibraryWrite> replaceAfterMigration(StrategyData strategy) =>
      _put(strategy);

  Future<LibraryWrite> addStrategy(StrategyData strategy) => _put(strategy);

  Future<LibraryWrite> _put(StrategyData strategy) => switch (source) {
        LibraryInStore(:final library) => library.putStrategy(strategy),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  void editedThroughOps(String? id) {
    if (source case LibraryInStore(:final library)) {
      library.editedThroughOps(id);
    }
  }

  Future<BatchResult>? commitFromOutsideAnEditor(
    String id,
    List<StrategyOp> ops, {
    required bool draft,
  }) =>
      switch (source) {
        LibraryInStore(:final library) =>
          library.commitFromOutsideAnEditor(id, ops, draft: draft),
        LibraryNotOpened() || NoLocalLibrary() => null,
      };

  LibraryStore? get store => switch (source) {
        LibraryInStore(:final library) => library.store,
        LibraryNotOpened() || NoLocalLibrary() => null,
      };

  Future<Set<String>?> picturesKeptAside(String id) => switch (source) {
        LibraryInStore(:final library) => library.picturesKeptAside(id),
        LibraryNotOpened() || NoLocalLibrary() => SynchronousFuture(null),
      };

  Future<StrategyData?> readStrategy(String id) => switch (source) {
        LibraryInStore(:final library) => library.readStrategy(id),
        LibraryNotOpened() || NoLocalLibrary() => SynchronousFuture(null),
      };

  Future<LibraryWrite> renameStrategy(String id, String name) =>
      switch (source) {
        LibraryInStore(:final library) => library.renameStrategy(id, name),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> moveStrategy(String id, String? folderId) =>
      switch (source) {
        LibraryInStore(:final library) => library.moveStrategy(id, folderId),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> deleteStrategy(String strategyId) => switch (source) {
        LibraryInStore(:final library) => library.deleteStrategy(strategyId),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> addFolder(Folder folder) => switch (source) {
        LibraryInStore(:final library) => library.putFolder(folder),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> restyleFolder(
    Folder stored, {
    required String name,
    required int iconId,
    required Color? customColor,
    required FolderColor color,
  }) {
    void change() => stored
      ..name = name
      ..iconId = iconId
      ..customColor = customColor
      ..color = color;
    return switch (source) {
      LibraryInStore(:final library) => library.restyleFolder(stored, change),
      LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
    };
  }

  Future<LibraryWrite> moveFolder(Folder stored, String? parentId) =>
      switch (source) {
        LibraryInStore(:final library) => library.moveFolder(stored, parentId),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> deleteFolder(String folderId) => switch (source) {
        LibraryInStore(:final library) => library.deleteFoldersWithStrategies(
            folderIds: [folderId],
            strategyIds: const [],
          ),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> deleteFoldersWithStrategies({
    required List<String> folderIds,
    required List<String> strategyIds,
  }) =>
      switch (source) {
        LibraryInStore(:final library) => library.deleteFoldersWithStrategies(
            folderIds: folderIds,
            strategyIds: strategyIds,
          ),
        LibraryNotOpened() || NoLocalLibrary() => _notOpened(),
      };

  Future<LibraryWrite> _notOpened() async =>
      LibraryWriteFailed(const LibraryNotOpenedWrite(), StackTrace.current);
}
