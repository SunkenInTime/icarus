import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus_library/icarus_library.dart'
    show LibraryStore, MemoryEngine, MemoryStorage;
import 'package:icarus_library/src/store/layout.dart'
    show draftArea, strategyArea;
import '../opens_now_support.dart';
import 'hive_scratch.dart' show openStoreOn;

final class UnitHarness {
  UnitHarness._(this.container);

  UnitHarness.of(this.container);

  final ProviderContainer container;

  Future<void> settle() async {
    for (var turn = 0; turn < 6; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> dispose() async {
    container.read(strategyProvider.notifier).cancelPendingSave();
  }
}

final _unitHives = <Directory>[];
final _unitStores = <LibraryStore>[];

MemoryStorage? _unitStorage;

Map<String, String> storedText(String strategyId, {bool draft = false}) =>
    Map.of(
      _unitStorage!.contents[
              draft ? draftArea(strategyId) : strategyArea(strategyId)] ??
          const {},
    );

void writeStoredText(
  String strategyId,
  String name,
  String text, {
  bool draft = false,
}) {
  final contents = {
    for (final MapEntry(:key, :value) in _unitStorage!.contents.entries)
      key: Map.of(value),
  };
  contents[draft ? draftArea(strategyId) : strategyArea(strategyId)]![name] =
      text;
  _unitStorage = MemoryStorage(contents);
}

Future<StoreLibrary> useStoreLibrary() async {
  final storage = _unitStorage = MemoryStorage();
  final store = await openStoreOn(MemoryEngine(storage));
  _unitStores.add(store);
  await migrateLibraryIntoStore(store, strategies: [], folders: []);
  return _serve(store);
}

Future<StoreLibrary> reloadStoreLibrary() async {
  final storage = _unitStorage!;
  for (final store in [..._unitStores]) {
    _unitStores.remove(store);
    await store.close();
  }
  final store = await openStoreOn(MemoryEngine(storage));
  _unitStores.add(store);
  return _serve(store);
}

Future<StoreLibrary> _serve(LibraryStore store) async {
  final library = switch (await StoreLibrary.load(store, lost: (_) {})) {
    StoreLibraryLoaded(:final library) => library,
    StoreLibraryNotLoaded(:final why) => throw StateError(why),
  };
  LocalLibrary.source = LibraryInStore(library);
  await readEveryStrategy();
  return library;
}

Future<void> readEveryStrategy() async {
  if (LocalLibrary.source case LibraryInStore(:final library)) {
    await readEveryStrategyOf(library);
  }
}

Future<void> readEveryStrategyOf(StoreLibrary library) async {
  for (final id in library.summaries.ids) {
    await library.readStrategy(id);
  }
}

Future<Directory> openUnitHive() async {
  CoordinateSystem(playAreaSize: const Size(1920, 1080));
  final directory = await Directory.systemTemp.createTemp('icarus-units-');
  _unitHives.add(directory);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => directory.path,
  );
  Hive.init(directory.path);
  if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
  await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
  await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
  await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
  await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
  await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
  await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
  await Hive.openBox<dynamic>(HiveBoxNames.strategyOutboxBox);
  await Hive.openBox<dynamic>(HiveBoxNames.cloudMediaOutboxBox);
  await useStoreLibrary();
  return directory;
}

final class SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

final signedOut = authProvider.overrideWith(SignedOut.new);

void oldLocalEditorOnly() {
  final was = LocalOps.asked;
  LocalOps.asked = false;
  addTearDown(() => LocalOps.asked = was);
}

Future<void> editsLanded(ProviderContainer container) async {
  final harness = UnitHarness.of(container);
  await harness.settle();
  await container.read(storeOwnedProvider.notifier).turnsDone();
  await harness.settle();
}

Future<StrategyData> savedStrategy(String id) async =>
    (await const LocalLibrary().readStrategy(id))!;

const storedStrategies = StoredStrategies();
const storedFolders = StoredFolders();

final class StoredStrategies {
  const StoredStrategies();

  LocalLibrary get _library => const LocalLibrary();

  StrategyData? get(String id) => _library.storedStrategy(id);

  bool containsKey(String id) => _library.holdsStrategy(id);

  Iterable<StrategyData> get values => _library.storedStrategies;

  Iterable<String> get keys => {
        ...values.map((strategy) => strategy.id),
        ...switch (LocalLibrary.source) {
          LibraryInStore(:final library) => library.summaries.ids,
          LibraryNotOpened() || NoLocalLibrary() => const <String>[],
        },
      };

  int get length => values.length;

  bool get isEmpty => values.isEmpty;

  bool get isNotEmpty => values.isNotEmpty;

  Future<void> put(String id, StrategyData strategy) async {
    if (id != strategy.id) throw ArgumentError.value(id, 'id', 'not its id');
    (await _library.addStrategy(strategy)).orThrow();
  }

  Future<void> delete(String id) async =>
      (await _library.deleteStrategy(id)).orThrow();
}

final class StoredFolders {
  const StoredFolders();

  LocalLibrary get _library => const LocalLibrary();

  Folder? get(String id) => _library.storedFolder(id);

  bool containsKey(String id) => _library.holdsFolder(id);

  Iterable<Folder> get values => _library.storedFolders;

  Iterable<String> get keys => values.map((folder) => folder.id);

  int get length => values.length;

  bool get isEmpty => values.isEmpty;

  bool get isNotEmpty => values.isNotEmpty;

  Future<void> put(String id, Folder folder) async {
    if (id != folder.id) throw ArgumentError.value(id, 'id', 'not its id');
    (await _library.addFolder(folder)).orThrow();
  }

  Future<void> delete(String id) async =>
      (await _library.deleteFolder(id)).orThrow();
}

Future<void> closeStoreLibraries() async {
  LocalLibrary.source = const NoLocalLibrary();
  _unitStorage = null;
  for (final store in [..._unitStores]) {
    _unitStores.remove(store);
    await store.close();
  }
}

Future<void> closeUnitHive() async {
  await closeStoreLibraries();
  await Hive.close();
  for (final directory in [..._unitHives]) {
    _unitHives.remove(directory);
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}

Future<UnitHarness> openInEditor(
  ProviderContainer container,
  StrategyData strategy,
) async {
  final migrated = StrategyMigrator.migrateToCurrentVersion(strategy);
  const library = LocalLibrary();
  if (migrated.folderID case final folderId?
      when !library.holdsFolder(folderId)) {
    (await library.addFolder(
      Folder(name: folderId, id: folderId, dateCreated: DateTime.utc(2025)),
    ))
        .orThrow();
  }
  (await library.addStrategy(migrated)).orThrow();
  final harness = UnitHarness._(container);
  expect(
    await container.read(strategyProvider.notifier).loadFromHive(migrated.id),
    isTrue,
  );
  await harness.settle();
  return harness;
}
