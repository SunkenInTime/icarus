import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/asset_svg.dart';
import 'package:icarus/widgets/better_color_picker.dart';
import 'package:icarus/widgets/dialogs/map_theme_editor_dialog.dart';
import 'package:icarus/widgets/map_svg_color_mapper.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:toastification/toastification.dart';

void main() {
  late Directory tempDir;
  late ProviderContainer container;

  final start = MapThemePalette(
    baseColorValue: 0xFF2A1B2E,
    detailColorValue: 0xFFC78B5A,
    highlightColorValue: 0xFF6FD3C4,
  );

  setUpAll(() {
    registerIcarusAdapters(Hive);
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-theme-preview-');
    Hive.init(tempDir.path);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await MapThemeProfilesProvider.bootstrap();
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await Hive.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  MapSvgColorMapper? previewMapper(WidgetTester tester) => tester
      .widget<AssetSvg>(find.descendant(
        of: find.byType(MapThemeEditorDialog),
        matching: find.byType(AssetSvg),
      ))
      .colorMapper as MapSvgColorMapper?;

  Future<void> openEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: ShadApp(
            themeMode: ThemeMode.dark,
            darkTheme: ShadThemeData(brightness: Brightness.dark),
            home: Builder(
              builder: (context) => Center(
                child: ShadButton(
                  onPressed: () => showMapThemeEditorDialog(
                    context,
                    mode: MapThemeEditorMode.customizeStrategy,
                    initialPalette: start,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Rect colourSlider(WidgetTester tester) => tester.getRect(find
      .byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_HSVColorSlider',
      )
      .first);

  Future<void> settleLoads(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  testWidgets(
      'dragging a colour redraws the map at most every 65ms, ends on the '
      'colour let go of, and cancelling leaves no previews in the picture '
      'cache', (tester) async {
    await openEditor(tester);
    await settleLoads(tester);
    final cachedBefore = svg.cache.count;
    expect(previewMapper(tester), MapSvgColorMapper.forPalette(start));

    final box = colourSlider(tester);
    final drag = await tester.startGesture(box.center);
    final shown = <MapSvgColorMapper?>{};
    const moves = 40;
    for (var i = 0; i < moves; i++) {
      await drag.moveTo(Offset(
        box.left + box.width * (0.1 + 0.8 * i / moves),
        box.top + box.height * (0.9 - 0.8 * i / moves),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      shown.add(previewMapper(tester));
    }
    expect(shown.length, greaterThan(3));
    expect(shown.length, lessThanOrEqualTo((moves * 16 / 65).ceil() + 2));

    await drag.up();
    await tester.pump();
    await settleLoads(tester);
    final picked = tester.widget<BetterColorPicker>(
      find.byType(BetterColorPicker),
    );
    final letGo = start.copyWith(baseColorValue: picked.value.toARGB32());
    expect(letGo, isNot(start));
    expect(previewMapper(tester), MapSvgColorMapper.forPalette(letGo));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await settleLoads(tester);

    expect(find.byType(MapThemeEditorDialog), findsNothing);
    expect(svg.cache.count, cachedBefore);
  });

  testWidgets(
      'a colour left while its map is still drawing, then picked again and '
      'applied, stays in the picture cache once that drawing finishes',
      (tester) async {
    await openEditor(tester);
    await settleLoads(tester);

    final box = colourSlider(tester);
    final a = Offset(box.left + box.width * 0.2, box.top + box.height * 0.3);
    final b = Offset(box.left + box.width * 0.7, box.top + box.height * 0.6);
    Future<void> pick(Offset at) async {
      await tester.tapAt(at);
      await tester.pump();
    }

    await pick(a);
    await settleLoads(tester);
    final preview = find.descendant(
      of: find.byType(MapThemeEditorDialog),
      matching: find.byType(AssetSvg),
    );
    final shownA = tester.widget<AssetSvg>(preview);
    final keyA = AssetSvg.cacheKeyOf(
      tester.element(preview),
      shownA.assetName,
      colorMapper: shownA.colorMapper,
    );
    final bytesA = await svg.cache.putIfAbsent(keyA, () => fail('not cached'));
    await pick(b);
    await settleLoads(tester);
    expect(svg.cache.evict(keyA), isFalse);

    final loadA = Completer<ByteData>();
    svg.cache.putIfAbsent(keyA, () => loadA.future);
    await pick(a);
    await pick(b);
    await pick(a);
    expect(previewMapper(tester), shownA.colorMapper);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.byType(MapThemeEditorDialog), findsNothing);

    loadA.complete(bytesA);
    await settleLoads(tester);
    expect(svg.cache.evict(keyA), isTrue);
  });
}
