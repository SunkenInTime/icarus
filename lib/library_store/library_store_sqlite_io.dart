import 'dart:io';

import 'package:icarus/config/drive_build.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/slowed_engine.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:icarus_library/sqlite_storage.dart';

Future<LibraryStoreOpened> openLibraryStore(
  StorePlace place, {
  String build = '',
  StorageEngine Function(StorageEngine engine)? wrapEngine,
}) async {
  final File file;
  switch (place) {
    case StoreFile(file: final onDisk):
      file = onDisk;
    case StoreDatabase():
      return LibraryStoreRefused(
        place,
        const DeviceFailure('a browser database opens only in the web build'),
      );
  }
  try {
    await file.parent.create(recursive: true);
  } on FileSystemException catch (error) {
    return LibraryStoreRefused(place, DeviceFailure('$error'));
  }
  final engine = SqliteEngine(file.path);
  final StorageEngine slowed = driveBuild ? SlowedEngine(engine) : engine;
  final opened = wrapEngine?.call(slowed) ?? slowed;
  switch (await LibraryStore.open(
    opened,
    canRead: appCanRead,
    build: build,
    writesAt: Settings.versionNumber,
  )) {
    case StoreOpened(:final store, :final origin, :final foreignNames):
      return LibraryStoreReady(place, store, origin, foreignNames, engine.close);
    case StoreNotOpened(:final problem):
      await engine.close();
      return switch (problem) {
        StoreAlreadyOpen() => LibraryStoreHeldElsewhere(place),
        OpenStorageFailed(:final failure) => LibraryStoreRefused(place, failure),
        EngineTooSmall(:final limit) => LibraryStoreTooSmall(place, limit),
      };
  }
}
