import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_models.dart';
import 'package:icarus/widgets/drag_tilt_feedback.dart';
import 'package:icarus/widgets/folder_card.dart';
import 'package:icarus/widgets/folder_content.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'library_store/unit_harness.dart'
    show
        closeStoreLibraries,
        signedOut,
        storedFolders,
        storedStrategies,
        useStoreLibrary;

void main() {
  late Directory hiveDir;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('icarus_touch_drag');
    Hive.init(hiveDir.path);
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await useStoreLibrary();
    for (var i = 0; i < 3; i++) {
      final folder = Folder(
        name: 'Folder $i',
        id: 'folder-$i',
        dateCreated: DateTime.utc(2026, 1, 1 + i),
      );
      await storedFolders.put(folder.id, folder);
    }
    for (var i = 0; i < 24; i++) {
      final strategy = StrategyData(
        id: 'strategy-$i',
        name: 'Strategy $i',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 2, 1 + i),
        folderID: null,
      );
      await storedStrategies.put(strategy.id, strategy);
    }
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.deleteFromDisk();
    await hiveDir.delete(recursive: true);
  });

  Future<void> openLibrary(WidgetTester tester) async {
    tester.view.physicalSize = const Size(820, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [signedOut],
        child: ShadApp(
          themeMode: ThemeMode.dark,
          darkTheme: ShadThemeData(
            brightness: Brightness.dark,
            colorScheme: Settings.tacticalVioletTheme,
          ),
          home: Material(child: FolderContent(onCreateStrategy: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ScrollPosition list(WidgetTester tester) => tester
      .state<ScrollableState>(find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first)
      .position;

  Finder tile(String id) => find.byWidgetPredicate(
        (widget) => widget is StrategyTile && widget.localStrategy?.id == id,
      );
  Finder folder(String id) => find.byWidgetPredicate(
        (widget) => widget is FolderCard && widget.data.folder.id == id,
      );
  final picked = find.byType(TiltDragFeedback);
  final menu = find.text('Rename');

  late Offset at;

  Future<TestGesture> hold(WidgetTester tester, Finder card) async {
    at = tester.getCenter(card);
    final finger = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 600));
    return finger;
  }

  Future<void> glide(WidgetTester tester, TestGesture finger, Offset to) async {
    final from = at;
    for (var step = 1; step <= 10; step++) {
      await finger.moveTo(Offset.lerp(from, to, step / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// A drop saves to the library, whose store runs in real time.
  Future<void> letGo(WidgetTester tester, TestGesture finger) async {
    await tester.runAsync(() async {
      await finger.up();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  // Phones and tablets, where a menu also opens on its own long press.
  final touch = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets('a swipe that starts on a card scrolls', (tester) async {
    await openLibrary(tester);

    await tester.drag(find.byType(StrategyTile).first, const Offset(0, -300));
    await tester.pump();

    expect(list(tester).pixels, greaterThan(200));
    expect(picked, findsNothing);
    await tester.pumpAndSettle();
  }, variant: touch);

  testWidgets('a held card, moved, goes into a folder', (tester) async {
    await openLibrary(tester);
    final id = tester
        .widget<StrategyTile>(find.byType(StrategyTile).first)
        .localStrategy!
        .id;

    final finger = await hold(tester, find.byType(StrategyTile).first);
    await glide(tester, finger, tester.getCenter(folder('folder-1')));
    expect(picked, findsOneWidget);
    await letGo(tester, finger);

    expect(storedStrategies.get(id)!.folderID, 'folder-1');
    expect(list(tester).pixels, 0);
    expect(menu, findsNothing);
  }, variant: touch);

  testWidgets('a held folder, moved, goes into a folder', (tester) async {
    await openLibrary(tester);

    final finger = await hold(tester, folder('folder-0'));
    await glide(tester, finger, tester.getCenter(folder('folder-1')));
    await letGo(tester, finger);

    expect(storedFolders.get('folder-0')!.parentID, 'folder-1');
    expect(menu, findsNothing);
  }, variant: touch);

  testWidgets('a card held by an unsteady finger opens its menu when let go',
      (tester) async {
    await openLibrary(tester);

    final finger = await hold(tester, find.byType(StrategyTile).first);
    await finger.moveBy(const Offset(6, -8));
    await tester.pumpAndSettle();
    expect(picked, findsNothing);
    expect(menu, findsNothing);
    await letGo(tester, finger);

    expect(menu, findsOneWidget);
  }, variant: touch);

  testWidgets('a hold the system takes away does nothing', (tester) async {
    await openLibrary(tester);

    final held = await hold(tester, find.byType(StrategyTile).first);
    await held.cancel();
    await tester.pumpAndSettle();
    expect(menu, findsNothing);

    final id = tester
        .widget<StrategyTile>(find.byType(StrategyTile).first)
        .localStrategy!
        .id;
    final dragged = await hold(tester, find.byType(StrategyTile).first);
    await glide(tester, dragged, tester.getCenter(folder('folder-1')));
    await dragged.cancel();
    await tester.pumpAndSettle();

    expect(picked, findsNothing);
    expect(menu, findsNothing);
    expect(storedStrategies.get(id)!.folderID, isNull);
  }, variant: touch);

  testWidgets(
      'a finger resting at the edge scrolls to the folders and drops '
      'on the one under it', (tester) async {
    await openLibrary(tester);
    list(tester).jumpTo(list(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    final card = find.byType(StrategyTile).last;
    final id = tester.widget<StrategyTile>(card).localStrategy!.id;

    final finger = await hold(tester, card);
    await glide(tester, finger, const Offset(400, 50));
    for (var frame = 0; frame < 600 && list(tester).pixels > 0; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    expect(list(tester).pixels, 0);
    expect(tile(id), findsNothing);
    await letGo(tester, finger);

    final under = tester
        .widgetList<FolderCard>(find.byType(FolderCard))
        .map((card) => card.data.folder.id)
        .singleWhere(
          (id) => tester.getRect(folder(id)).contains(const Offset(400, 50)),
        );
    expect(storedStrategies.get(id)!.folderID, under);
  }, variant: touch);

  testWidgets('a mouse picks a card up at once', (tester) async {
    await openLibrary(tester);
    final id = tester
        .widget<StrategyTile>(find.byType(StrategyTile).first)
        .localStrategy!
        .id;

    at = tester.getCenter(find.byType(StrategyTile).first);
    final mouse = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
    );
    await glide(tester, mouse, tester.getCenter(folder('folder-1')));
    expect(picked, findsOneWidget);
    await letGo(tester, mouse);

    expect(storedStrategies.get(id)!.folderID, 'folder-1');
  },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.iOS,
      }));
}
