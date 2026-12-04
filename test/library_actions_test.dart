import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/library_workspace_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/widgets/dialogs/strategy/rename_strategy_dialog.dart';
import 'package:icarus/widgets/folder_content.dart';
import 'package:icarus/widgets/folder_edit_dialog.dart';
import 'package:icarus/widgets/folder_navigator.dart';
import 'package:icarus/widgets/library_breadcrumb.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

import 'library_rows/generated_strategies.dart';
import 'library_store/unit_harness.dart'
    show
        StoredFolders,
        StoredStrategies,
        closeStoreLibraries,
        storedFolders,
        storedStrategies,
        useStoreLibrary;

StoredStrategies get _strategies => storedStrategies;

StoredFolders get _folders => storedFolders;

Folder _folder(String id, {String? name, String? parent}) => Folder(
      name: name ?? 'Folder $id',
      id: id,
      dateCreated: DateTime.utc(2026),
      parentID: parent,
    );

StrategyData _strategy(String id, {String? folder}) =>
    generatedStrategy(Optionals.unset).copyWith(
      id: id,
      name: 'Strategy $id',
      mapData: MapValue.bind,
      folderID: folder,
    );

enum _Record { live, missing, replaced }

const _moveRefused =
    "Couldn't move this folder there. It's still where it was.";

Future<void> _inRealTime(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  await tester.runAsync(() async {
    await action();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _closeToasts(WidgetTester tester) async {
  toastification.dismissAll(delayForAnimation: false);
  await tester.pump(const Duration(seconds: 4));
}

Future<void> _seed() async {
  const library = LocalLibrary();
  for (final id in ['source', 'destination', 'removed']) {
    await library.addFolder(_folder(id));
  }
  await library.addStrategy(_strategy('split'));
}

Future<void> _make(_Record record,
    {String? strategyId, String? folderId}) async {
  const library = LocalLibrary();
  switch (record) {
    case _Record.live:
      return;
    case _Record.missing:
      if (strategyId != null) await library.deleteStrategy(strategyId);
      if (folderId != null) await library.deleteFolder(folderId);
    case _Record.replaced:
      if (strategyId != null) {
        await library.addStrategy(_strategy(strategyId));
      }
      if (folderId != null) await library.addFolder(_folder(folderId));
  }
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget child,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ToastificationWrapper(
        child: ShadApp(home: Scaffold(body: child)),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _drag(
  WidgetTester tester, {
  required Folder destination,
  required Future<void> Function() whileHeld,
}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byKey(const ValueKey('drag-source'))),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(20, 0));
  await tester.pump();
  await gesture.moveTo(tester.getCenter(find.text(destination.name)));
  await tester.pump();
  await tester.runAsync(whileHeld);
  await tester.pump();
  await _inRealTime(tester, gesture.up);
}

Widget _dragScene(GridItem item, Folder destination) => Column(
      children: [
        Draggable<GridItem>(
          data: item,
          feedback: const SizedBox(width: 10, height: 10),
          child: const SizedBox(
            key: ValueKey('drag-source'),
            width: 80,
            height: 40,
            child: Text('drag me'),
          ),
        ),
        const SizedBox(height: 80),
        FolderTab(
          folder: destination,
          store: LibraryWorkspace.local,
          onOpen: () {},
        ),
      ],
    );

Future<void> _openEditFromCard(WidgetTester tester, String name) async {
  await tester.tap(find.text(name), buttons: kSecondaryButton);
  await _settle(tester);
  await tester.tap(find.text('Edit'));
  await _settle(tester);
  expect(find.byType(FolderEditDialog), findsOneWidget);
}

Future<void> _saveEdit(WidgetTester tester, String name) async {
  await tester.enterText(
    find
        .descendant(
          of: find.byType(FolderEditDialog),
          matching: find.byType(EditableText),
        )
        .first,
    name,
  );
  await tester.runAsync(
    () => tester.tap(find.byKey(const ValueKey('folder-edit-submit'))),
  );
  bool answered() =>
      find.byType(FolderEditDialog).evaluate().isEmpty ||
      find.text("Couldn't save this folder. Try again.").evaluate().isNotEmpty;
  for (var wait = 0; wait < 250 && !answered(); wait++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await _inRealTime(tester, () async {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late ProviderContainer container;
  setUpAll(() async {
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    directory = await Directory.systemTemp.createTemp('icarus-actions-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => directory.path,
    );
    Hive.init(directory.path);
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    container = ProviderContainer(
      overrides: [authProvider.overrideWith(_SignedOutAuthProvider.new)],
    );
    appProviderContainer = container;
  });
  tearDownAll(() async {
    await closeStoreLibraries();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<void> start(WidgetTester tester,
      [Future<void> Function() seed = _seed]) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await closeStoreLibraries();
      await useStoreLibrary();
      await seed();
    });
  }

  Future<void> pumpLibrary(WidgetTester tester) => _pump(
        tester,
        container,
        FolderContent(onCreateStrategy: () {}),
      );

  for (final record in _Record.values) {
    testWidgets('renaming a strategy from its dialog, ${record.name} record',
        (tester) async {
      await start(tester);
      await _pump(
        tester,
        container,
        const RenameStrategyDialog(
          strategyId: 'split',
          currentName: 'Strategy split',
          source: StrategySource.local,
        ),
      );
      await tester.runAsync(() => _make(record, strategyId: 'split'));
      await tester.enterText(find.byType(EditableText), 'B split');
      await _inRealTime(tester, () => tester.tap(find.text('Rename')));

      expect(
        _strategies.get('split')?.name,
        switch (record) {
          _Record.live || _Record.replaced => 'B split',
          _Record.missing => null,
        },
      );
      await _closeToasts(tester);
    });

    testWidgets(
        'dragging a strategy onto a folder crumb, ${record.name} record',
        (tester) async {
      await start(tester);
      final destination = _folders.get('destination')!;
      await _pump(
        tester,
        container,
        _dragScene(StrategyItem.local('split'), destination),
      );
      await _drag(
        tester,
        destination: destination,
        whileHeld: () => _make(record, strategyId: 'split'),
      );

      expect(
        _strategies.get('split')?.folderID,
        switch (record) {
          _Record.live || _Record.replaced => 'destination',
          _Record.missing => null,
        },
      );
    });

    testWidgets('dragging a folder onto a folder crumb, ${record.name} record',
        (tester) async {
      await start(tester);
      final source = _folders.get('source')!;
      final destination = _folders.get('destination')!;
      await _pump(
        tester,
        container,
        _dragScene(
            FolderItem(source, store: LibraryWorkspace.local), destination),
      );
      await _drag(
        tester,
        destination: destination,
        whileHeld: () => _make(record, folderId: 'source'),
      );

      expect(
        _folders.get('source')?.parentID,
        switch (record) {
          _Record.live || _Record.replaced => 'destination',
          _Record.missing => null,
        },
      );
      expect(_folders.containsKey('source'), record != _Record.missing);
    });

    testWidgets(
        'saving a folder from its card\'s Edit dialog, ${record.name} record',
        (tester) async {
      await start(tester);
      await pumpLibrary(tester);
      await _openEditFromCard(tester, 'Folder source');
      await tester.runAsync(() => _make(record, folderId: 'source'));
      await _saveEdit(tester, 'Retakes');

      switch (record) {
        case _Record.live:
          expect(_folders.get('source')!.name, 'Retakes');
          expect(find.byType(FolderEditDialog), findsNothing);
        case _Record.missing:
          expect(_folders.containsKey('source'), isFalse);
          expect(find.byType(FolderEditDialog), findsOneWidget);
          expect(find.text("Couldn't save this folder. Try again."),
              findsOneWidget);
        case _Record.replaced:
          expect(_folders.get('source')!.name, 'Folder source');
          expect(find.byType(FolderEditDialog), findsOneWidget);
          expect(find.text("Couldn't save this folder. Try again."),
              findsOneWidget);
      }
    });
  }

  testWidgets(
      'a folder edit dialog handed an object Hive has already replaced fails and stays open',
      (tester) async {
    await start(tester);
    final stale = _folders.get('source')!;
    await tester.runAsync(() => _make(_Record.replaced, folderId: 'source'));
    await _pump(tester, container, FolderEditDialog(folder: stale));
    await _saveEdit(tester, 'Retakes');

    expect(_folders.get('source')!.name, 'Folder source');
    expect(find.byType(FolderEditDialog), findsOneWidget);
    expect(find.text("Couldn't save this folder. Try again."), findsOneWidget);
  });

  testWidgets(
      'a folder dropped on a crumb whose folder is removed while it is held stays where it was (#708)',
      (tester) async {
    await start(tester);
    final source = _folders.get('source')!;
    final removed = _folders.get('removed')!;
    await _pump(
      tester,
      container,
      _dragScene(FolderItem(source, store: LibraryWorkspace.local), removed),
    );
    await _drag(
      tester,
      destination: removed,
      whileHeld: () => const LocalLibrary().deleteFolder('removed'),
    );

    expect(_folders.containsKey('removed'), isFalse);
    expect(_folders.get('source')!.parentID, isNull);
    expect(
      find.text(_moveRefused),
      findsOneWidget,
    );
  });

  group('a folder never goes inside itself', () {
    Future<void> seed() async {
      await _folders.put('outer', _folder('outer', name: 'Outer'));
      await _folders.put(
          'inner', _folder('inner', name: 'Inner', parent: 'outer'));
      await _folders.put('beside', _folder('beside', name: 'Beside'));
    }

    for (final (onto, name) in [('outer', 'its own'), ('inner', 'an inner')]) {
      testWidgets(
          'dragging a folder onto $name folder\'s crumb moves nothing and '
          'writes nothing', (tester) async {
        await start(tester, seed);
        final outer = _folders.get('outer')!;
        await _pump(
          tester,
          container,
          _dragScene(
            FolderItem(outer, store: LibraryWorkspace.local),
            _folders.get(onto)!,
          ),
        );
        final writes = <String>[];
        final watching =
            const LocalLibrary().folderRecords.changes().listen(writes.add);
        addTearDown(watching.cancel);

        await _drag(
          tester,
          destination: _folders.get(onto)!,
          whileHeld: () async {},
        );

        expect(_folders.get('outer')!.parentID, isNull);
        expect(writes, isEmpty);
        expect(find.text(_moveRefused), findsNothing,
            reason: 'the crumb itself does not take the drop');
      });
    }

    testWidgets(
        'the library refuses a move that would put a folder inside itself, '
        'or under a folder it does not hold, and writes nothing',
        (tester) async {
      await start(tester, seed);
      final outer = _folders.get('outer')!;
      final writes = <String>[];
      final watching =
          const LocalLibrary().folderRecords.changes().listen(writes.add);
      addTearDown(watching.cancel);

      for (final parent in ['outer', 'inner', 'gone']) {
        final write = await tester
            .runAsync(() => const LocalLibrary().moveFolder(outer, parent));
        expect(
          write,
          isA<LibraryWriteFailed>().having(
            (failed) => failed.error,
            'error',
            isA<FolderPlaceRefused>(),
          ),
          reason: parent,
        );
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      expect(_folders.get('outer')!.parentID, isNull);
      expect(writes, isEmpty);
    });

    testWidgets('the library still moves a folder into one beside it',
        (tester) async {
      await start(tester, seed);
      final write = await tester.runAsync(
        () => const LocalLibrary().moveFolder(_folders.get('outer')!, 'beside'),
      );

      expect(write, isA<LibraryWritten>());
      expect(_folders.get('outer')!.parentID, 'beside');
    });
  });
}

class _SignedOutAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: false,
        isConvexUserReady: false,
        convexAuthStatus: ConvexAuthStatus.signedOut,
        user: null,
      );
}
