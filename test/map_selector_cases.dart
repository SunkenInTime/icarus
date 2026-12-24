import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show storeOwnedOpenProvider;
import 'package:icarus/widgets/map_selector.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class _Sides extends StrategyProvider {
  final allPages = <bool>[];

  @override
  Future<void> switchSide({required bool allPages, bool? toAttack}) async =>
      this.allPages.add(allPages);
}

void main() {
  late Directory tempDir;

  setUpAll(() => registerIcarusAdapters(Hive));

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('icarus-map-selector-');
    Hive.init(tempDir.path);
    await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  testWidgets('a map selector whose list was never opened leaves quietly',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: ShadApp(home: Scaffold(body: MapSelector())),
      ),
    );
    expect(find.byType(MapSelector), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());

    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a click on the side of a store-owned strategy switches every page, as '
      'its tooltip says', (tester) async {
    final sides = _Sides();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          strategyProvider.overrideWith(() => sides),
          storeOwnedOpenProvider.overrideWithValue(true),
        ],
        child: const ShadApp(home: Scaffold(body: MapSelector())),
      ),
    );

    await tester.tap(find.text('Attack'));
    await tester.pump();

    expect(sides.allPages, [true]);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (role, warned) in [('editor', true), ('viewer', false)]) {
    testWidgets(
        'a cloud strategy with pages on both sides '
        '${warned ? 'warns' : 'does not warn'} its $role', (tester) async {
      DrawnPage page(String id, {required bool isAttack}) => DrawnPage(
            publicId: id,
            name: id,
            isAutoNamed: false,
            isAttack: isAttack,
            revision: 1,
          );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            drawnCloudPagesProvider.overrideWithValue(DrawnPages([
              page('p1', isAttack: true),
              page('p2', isAttack: false),
            ])),
            currentStrategyCapabilitiesProvider.overrideWithValue(
              StrategyCapabilities.fromCloudRole(role),
            ),
          ],
          child: const ShadApp(home: Scaffold(body: MapSelector())),
        ),
      );

      expect(
        find.byWidgetPredicate((widget) =>
            widget is DecoratedBox &&
            widget.decoration ==
                const BoxDecoration(
                  color: Colors.orangeAccent,
                  shape: BoxShape.circle,
                )),
        warned ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
