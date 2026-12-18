import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/library_rows/strategy_comparison.dart';
import 'package:icarus/library_store/library_migration.dart';
import 'package:icarus/library_store/store_library.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus_library/icarus_library.dart';

import '../library_rows/generated_strategies.dart';
import 'gated_engine.dart';
import 'hive_scratch.dart' show openStoreOn;

StrategyData _strategy(String id) => generatedStrategy(Optionals.set).copyWith(
      id: id,
      name: 'Strategy $id',
      createdAt: DateTime.utc(2026, 3, 4, 5, 6, 7, 8),
      lastEdited: DateTime.utc(2026, 3, 7, 5, 6, 7, 8),
    )..folderID = null;

void main() {
  late MemoryStorage storage;
  late CommitGate gate;
  late LibraryStore store;
  late StoreLibrary served;
  const library = LocalLibrary();

  Future<MemoryStorage> seeded() async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    final seeding = MemoryStorage();
    final writer = await openStoreOn(MemoryEngine(seeding));
    await migrateLibraryIntoStore(
      writer,
      strategies: [_strategy('a'), _strategy('b'), _strategy('c')],
      folders: [],
    );
    await writer.close();
    return seeding;
  }

  Future<void> serve(MemoryStorage from) async {
    storage = from;
    gate = CommitGate();
    store = await openStoreOn(GatedEngine(MemoryEngine(storage), gate));
    served = switch (await StoreLibrary.load(store, lost: (why) => fail(why))) {
      StoreLibraryLoaded(:final library) => library,
      StoreLibraryNotLoaded(:final why) => fail(why),
    };
    LocalLibrary.source = LibraryInStore(served);
  }

  tearDown(() async {
    LocalLibrary.source = const NoLocalLibrary();
    await store.close();
  });

  List<String> contentListed() => [
        for (final (_, prefix) in gate.listed)
          if (prefix.startsWith('content/')) prefix,
      ];

  test(
      'a start lists every strategy, holds none of them whole and reads no '
      'page; reading one reads the pages of that one alone', () async {
    await serve(await seeded());

    expect(
      [for (final listed in LocalLibraryView().strategies.value) listed.id],
      ['a', 'b', 'c'],
    );
    expect(served.strategies.values, isEmpty);
    expect(contentListed(), isEmpty);

    final read = (await library.readStrategy('b'))!;

    expect(strategyDifferences(_strategy('b'), read), isEmpty);
    expect([for (final held in served.strategies.values) held.id], ['b']);
    expect(
      {
        for (final (area, _) in gate.listed.where(
          (listing) => listing.$2.startsWith('content/'),
        ))
          area
      },
      {strategyArea('b')},
    );
    expect(identical(await library.readStrategy('b'), read), isTrue);
  });

  test(
      'a strategy with a row this build cannot read stays listed and does '
      'not stop the library opening; reading it answers nothing, and it '
      'can still be renamed and deleted', () async {
    final from = await seeded();
    final area = from.contents[strategyArea('b')]!;
    final damaged = area.keys.firstWhere((key) => key.contains('/e/'));
    final disk = {
      for (final MapEntry(:key, :value) in from.contents.entries)
        key: {...value},
    };
    disk[strategyArea('b')]![damaged] = '{"publicId": "half';
    await serve(MemoryStorage(disk));

    expect(LocalLibraryView().strategy('b')!.name, 'Strategy b');
    expect(await library.readStrategy('b'), isNull);
    expect(
      strategyDifferences(_strategy('a'), (await library.readStrategy('a'))!),
      isEmpty,
    );

    expect(
        await library.renameStrategy('b', 'Still mine'), isA<LibraryWritten>());
    expect(LocalLibraryView().strategy('b')!.name, 'Still mine');
    expect(storage.contents[strategyArea('b')]![damaged], '{"publicId": "half');
    expect(await library.deleteStrategy('b'), isA<LibraryWritten>());
    expect(LocalLibraryView().strategy('b'), isNull);
    expect(storage.contents[strategyArea('b')], anyOf(isNull, isEmpty));
  });

  test(
      'a library served again holds what the one before it held: a strategy '
      'still listed that cannot be read again stops it from being served, '
      'and one no longer listed does not', () async {
    final from = await seeded();
    final disk = {
      for (final MapEntry(:key, :value) in from.contents.entries)
        key: {...value},
    };
    final damaged =
        disk[strategyArea('b')]!.keys.firstWhere((key) => key.contains('/e/'));
    disk[strategyArea('b')]![damaged] = '{"publicId": "half';
    storage = MemoryStorage(disk);
    gate = CommitGate();
    store = await openStoreOn(GatedEngine(MemoryEngine(storage), gate));

    final again = await StoreLibrary.load(
      store,
      lost: (why) => fail(why),
      holding: ['a', 'never-landed'],
    );
    expect(
      [
        for (final held
            in (again as StoreLibraryLoaded).library.strategies.values)
          held.id,
      ],
      ['a'],
    );

    expect(
      await StoreLibrary.load(
        store,
        lost: (why) => fail(why),
        holding: ['a', 'b'],
      ),
      isA<StoreLibraryNotLoaded>().having(
        (notLoaded) => notLoaded.why,
        'why',
        contains('"Strategy b" (b)'),
      ),
    );
  });

  test(
      'a stored summary that disagrees with its strategy is listed as '
      'stored until the strategy is read, and from then on as its rows say',
      () async {
    final from = await seeded();
    final disk = {
      for (final MapEntry(:key, :value) in from.contents.entries)
        key: {...value},
    };
    final listing = disk['library']!;
    for (final MapEntry(:key, :value) in [...listing.entries]) {
      if (!key.startsWith('summary/')) continue;
      final summary = jsonDecode(value) as Map<String, Object?>;
      if (summary['publicId'] != 'b') continue;
      listing[key] = jsonEncode({...summary, 'name': 'Stale', 'itemCount': 0});
    }
    await serve(MemoryStorage(disk));
    expect(LocalLibraryView().strategy('b')!.name, 'Stale');

    final read = (await library.readStrategy('b'))!;

    expect(read.name, 'Strategy b');
    expect(LocalLibraryView().strategy('b')!.name, 'Strategy b');
    expect(served.summaries.get('b'), store.summaryOf('b'));
    expect(served.summaries.get('b')!.itemCount, greaterThan(0));
  });

  test(
      'a rename asked for while its strategy is being read is on the '
      'strategy the read answers, and in the store', () async {
    await serve(await seeded());

    final reading = library.readStrategy('a');
    final renaming = library.renameStrategy('a', 'Renamed meanwhile');

    expect((await reading)!.name, 'Renamed meanwhile');
    expect(await renaming, isA<LibraryWritten>());
    expect(library.storedStrategy('a')!.name, 'Renamed meanwhile');
    expect(
      jsonDecode(
        storage.contents[strategyArea('a')]!['strategy']!,
      ) as Map<String, Object?>,
      containsPair('name', 'Renamed meanwhile'),
    );
  });

  test(
      'a strategy deleted while it is being read is not held, and the read '
      'answers nothing', () async {
    await serve(await seeded());

    gate.holdReads();
    final reading = library.readStrategy('a');
    while (gate.readsWaiting == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final deleting = library.deleteStrategy('a');
    gate.releaseReads();

    expect(await reading, isNull);
    expect(await deleting, isA<LibraryWritten>());
    expect(library.storedStrategy('a'), isNull);
    expect(library.holdsStrategy('a'), isFalse);
  });

  test(
      'after a save fails, the strategies read so far are still held, as '
      'the store has them, and the others are still only listed', () async {
    await serve(await seeded());
    final held = (await library.readStrategy('a'))!;
    gate.failNext = true;

    expect(
      await library.changePages(held.copyWith(name: 'Not saved')),
      isA<LibraryWriteFailed>(),
    );

    expect([for (final each in served.strategies.values) each.id], ['a']);
    expect(library.storedStrategy('a')!.name, 'Strategy a');
    expect(
      strategyDifferences(_strategy('a'), library.storedStrategy('a')!),
      isEmpty,
    );
    expect(
      [for (final listed in LocalLibraryView().strategies.value) listed.id],
      ['a', 'b', 'c'],
    );
  });
}
