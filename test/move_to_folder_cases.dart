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
import 'package:icarus/widgets/folder_card.dart';
import 'package:icarus/widgets/folder_content.dart';
import 'package:icarus/widgets/move_to_folder.dart';
import 'package:icarus/widgets/strategy_tile/strategy_tile.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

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
    hiveDir = await Directory.systemTemp.createTemp('icarus_move_to_folder');
    Hive.init(hiveDir.path);
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    await Hive.openBox<int>(HiveBoxNames.pinnedItemsBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await useStoreLibrary();
    // Scrims holds Night, which holds Late. Attack is on its own.
    for (final (id, parent) in [
      ('Attack', null),
      ('Scrims', null),
      ('Night', 'Scrims'),
      ('Late', 'Night'),
    ]) {
      await storedFolders.put(
        id,
        Folder(
          name: id,
          id: id,
          parentID: parent,
          dateCreated: DateTime.utc(2026),
        ),
      );
    }
    await storedStrategies.put(
      'plan',
      StrategyData(
        id: 'plan',
        name: 'Plan',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 2),
        folderID: null,
      ),
    );
  });

  tearDown(() async {
    await closeStoreLibraries();
    await Hive.deleteFromDisk();
    await hiveDir.delete(recursive: true);
  });

  Future<void> openLibrary(WidgetTester tester, {Folder? inside}) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [signedOut],
        child: ToastificationWrapper(
          child: ShadApp(
            home: Material(
              child: FolderContent(folder: inside, onCreateStrategy: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder folderCard(String id) => find.byWidgetPredicate(
        (widget) => widget is FolderCard && widget.data.folder.id == id,
      );
  Finder place(String id) => find.byKey(ValueKey('move-to-$id'));
  final item = find.text('Move to folder');

  Future<void> press(
    WidgetTester tester,
    Finder target,
    PointerDeviceKind kind,
  ) async {
    // A move saves to the library, whose store runs in real time.
    await tester.runAsync(() async {
      await tester.tap(target, kind: kind);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle(const Duration(milliseconds: 20));
  }

  Future<void> openDots(
    WidgetTester tester,
    Finder card,
    PointerDeviceKind kind,
  ) =>
      press(
        tester,
        find.descendant(
          of: card,
          matching: find.byIcon(LucideIcons.ellipsisVertical),
        ),
        kind,
      );

  bool canGo(WidgetTester tester, String id) => tester
      .widget<ShadButton>(find.descendant(
        of: place(id),
        matching: find.byType(ShadButton),
        matchRoot: true,
      ))
      .enabled;

  testWidgets('a mouse picks the folder beside the menu', (tester) async {
    await openLibrary(tester);
    await openDots(tester, find.byType(StrategyTile), PointerDeviceKind.mouse);
    // The press leaves the mouse on the dots. Moving onto the item is enough.
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      pointer: 90,
    );
    await mouse.moveTo(tester.getCenter(item));
    await tester.pumpAndSettle();

    expect(find.byType(MoveToFolderDialog), findsNothing);
    expect(canGo(tester, 'top-level'), isFalse);
    await press(tester, place('Night'), PointerDeviceKind.mouse);

    expect(storedStrategies.get('plan')!.folderID, 'Night');
    expect(find.text('Moved to Night'), findsOneWidget);
    expect(item, findsNothing);
    toastification.dismissAll(delayForAnimation: false);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });

  testWidgets('a finger picks the folder in a dialog', (tester) async {
    await openLibrary(tester);
    await openDots(tester, find.byType(StrategyTile), PointerDeviceKind.touch);
    await press(tester, item, PointerDeviceKind.touch);

    expect(find.byType(MoveToFolderDialog), findsOneWidget);
    await press(tester, place('Attack'), PointerDeviceKind.touch);

    expect(storedStrategies.get('plan')!.folderID, 'Attack');
    expect(find.byType(MoveToFolderDialog), findsNothing);
    expect(find.text('Moved to Attack'), findsOneWidget);
    toastification.dismissAll(delayForAnimation: false);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });

  testWidgets('a folder moves out, and never into itself', (tester) async {
    await openLibrary(tester, inside: storedFolders.get('Scrims'));
    await openDots(tester, folderCard('Night'), PointerDeviceKind.touch);
    await press(tester, item, PointerDeviceKind.touch);

    expect(canGo(tester, 'Scrims'), isFalse, reason: 'it is there now');
    expect(canGo(tester, 'Night'), isFalse, reason: 'it is that folder');
    expect(canGo(tester, 'Late'), isFalse, reason: 'it holds that folder');
    expect(canGo(tester, 'Attack'), isTrue);
    await press(tester, place('top-level'), PointerDeviceKind.touch);

    expect(storedFolders.get('Night')!.parentID, isNull);
    expect(storedFolders.get('Late')!.parentID, 'Night');
    expect(find.text('Moved to My Library'), findsOneWidget);
    toastification.dismissAll(delayForAnimation: false);
    await tester.pumpAndSettle(const Duration(seconds: 4));
  });

  testWidgets('each opening goes by what opened it', (tester) async {
    await openLibrary(tester);
    final tile = find.byType(StrategyTile);
    final arrow = find.byIcon(LucideIcons.chevronRight);

    await tester.tap(tile,
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(arrow, findsOneWidget);

    // A finger holds the same card while the mouse's menu is still open.
    final finger = await tester
        .startGesture(tester.getTopLeft(tile) + const Offset(40, 40));
    await tester.pump(const Duration(milliseconds: 700));
    await finger.up();
    await tester.pumpAndSettle();
    expect(item, findsOneWidget);
    expect(arrow, findsNothing);

    await tester.tapAt(tester.getTopLeft(tile) + const Offset(30, 30),
        kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(arrow, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
