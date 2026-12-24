import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/loaded_media.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/domain/folder.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

import 'library_store/unit_harness.dart';

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

Offset _circleCentre(Offset topLeft, double boxMeters) {
  final half =
      CustomCircleUtility.diameterInVirtual(
        diameterMeters: boxMeters,
        mapScale: Maps.mapScale[MapValue.ascent]!,
      ) *
      (1000 / 831) /
      2;
  return topLeft + Offset(half, half);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  late ProviderContainer container;

  setUpAll(() => appProviderContainer = ProviderContainer());
  tearDownAll(() => appProviderContainer.dispose());

  setUp(() async {
    support = await Directory.systemTemp.createTemp('icarus-shipped-backup-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, (_) async => support.path);
    Hive.init(path.join(support.path, 'hive'));
    if (!Hive.isAdapterRegistered(20)) registerIcarusAdapters(Hive);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    await useStoreLibrary();
    await MapThemeProfilesProvider.bootstrap();
    container = ProviderContainer(overrides: [signedOut]);
  });

  tearDown(() async {
    container.dispose();
    await closeStoreLibraries();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    await support.delete(recursive: true);
  });

  img.Pixel picture(String strategyId, String name) => img
      .decodePng(
        File(
          path.join(
            strategyFolderPath(support.path, strategyId),
            'images',
            name,
          ),
        ).readAsBytesSync(),
      )!
      .getPixel(0, 0);

  for (final (version, circleBoxMeters) in [
    ('4.0.1', 40.0),
    ('4.6.2', 40.0),
    ('5.2.1', 110.0),
    ('6.1.0', 110.0),
  ]) {
    test('a library backup made by $version restores in full', () async {
      final result = await StrategyImportExportService(container)
          .loadFromFileDrop([
            XFile(
              path.join(
                'test',
                'fixtures',
                'library_backups',
                'icarus-$version.zip',
              ),
            ),
          ]);
      await readEveryStrategy();

      expect(result.issues, isEmpty);
      expect(result.strategiesImported, 2);
      expect(result.foldersCreated, 3);
      expect(result.globalStateRestored, isTrue);

      final folders = {for (final f in storedFolders.values) f.name: f};
      expect(folders.keys, unorderedEquals(['Ascent', 'Retakes', 'Empty']));
      expect(folders['Ascent']!.parentID, isNull);
      expect(folders['Retakes']!.parentID, folders['Ascent']!.id);
      expect(folders['Empty']!.parentID, isNull);
      expect(folders['Ascent']!.icon, Icons.flag);
      expect(folders['Retakes']!.icon, Icons.cake);
      expect(folders['Empty']!.icon, Icons.map);
      expect(
        folders.values.map((f) => f.color),
        everyElement(FolderColor.blue),
      );

      final strategies = {for (final s in storedStrategies.values) s.name: s};
      expect(strategies.keys, unorderedEquals(['Default setup', 'B retake']));
      final setup = strategies['Default setup']!;
      expect(setup.folderID, isNull);
      expect(setup.mapData, MapValue.bind);
      expect(setup.pages.single.name, 'Setup');
      expect(setup.pages.single.isAttack, isFalse);
      _expectDefenseAgent(setup.pages.single, version);

      final retake = strategies['B retake']!;
      expect(retake.folderID, folders['Retakes']!.id);
      expect(retake.mapData, MapValue.ascent);
      expect(
        [for (final p in retake.pages) (p.name, p.sortIndex, p.isAttack)],
        [('Execute', 0, true), ('Hold', 1, false)],
      );
      _expectDefenseAgent(retake.pages.last, version);
      _expectFullPage(retake.pages.first, circleBoxMeters);
      final (textWidth, pictureWidth) = version == '4.0.1'
          ? (203.70, 222.22)
          : (220.0, 240.0);
      expect(
        loadedText(retake.pages.first.textData.single).size,
        closeTo(textWidth, 0.01),
      );
      expect(
        loadedImage(retake.pages.first.imageData.single).scale,
        closeTo(pictureWidth, 0.01),
      );

      final drawn = picture(retake.id, 'picture.png');
      expect((drawn.r, drawn.g, drawn.b), (230, 40, 40));
      final lineup = picture(retake.id, 'lineup-picture.png');
      expect((lineup.r, lineup.g, lineup.b), (40, 90, 230));

      final theme = Hive.box<MapThemeProfile>(
        HiveBoxNames.mapThemeProfilesBox,
      ).get(retake.themeProfileId)!;
      expect(theme.name, 'Night');
      expect(theme.palette.baseColorValue, 0xFF101820);
      expect(Hive.box<bool>(HiveBoxNames.favoriteAgentsBox).keys, ['jett']);
      final preferences = Hive.box<AppPreferences>(
        HiveBoxNames.appPreferencesBox,
      ).get(MapThemeProfilesProvider.appPreferencesSingletonKey)!;
      expect(preferences.defaultThemeProfileIdForNewStrategies, theme.id);
      if (version == '4.0.1') return;
      expect(preferences.showSpawnBarrier, isTrue);
      expect(preferences.showRegionNames, isTrue);
      expect(preferences.customColorValues, [0xFF22C55E, 0xFF38BDF8]);
      if (version == '4.6.2') return;
      expect(preferences.backgroundDotOpacity, 0.25);
      expect(preferences.viewConeOpacity, 0.5);
    });
  }
}

void _expectDefenseAgent(StrategyPage page, String version) {
  final agent = page.agentData.single as PlacedAgent;
  expect(agent.type, AgentType.omen);
  const placed = Offset(450, 450);
  const placedAfterThatReleasesOwnSideSwitch = Offset(1285.66, 507.88);
  final savedAsSeenFromDefense = version == '4.0.1';
  final expected = savedAsSeenFromDefense
      ? placedAfterThatReleasesOwnSideSwitch
      : placed;
  expect((agent.position - expected).distance, lessThan(0.01));
}

void _expectFullPage(StrategyPage page, double circleBoxMeters) {
  expect(page.settings.agentSize, 40);

  final line = page.drawingData.first as Line;
  expect(line.lineStart, const Offset(100, 120));
  expect(line.lineEnd, const Offset(300, 320));
  expect(line.color.toARGB32(), 0xFFEF4444);
  expect((line.isDotted, line.hasArrow), (true, true));
  final freehand = page.drawingData.last as FreeDrawing;
  expect(freehand.listOfPoints, const [
    Offset(400, 400),
    Offset(420, 440),
    Offset(460, 450),
  ]);

  expect(
    [
      for (final agent in page.agentData.cast<PlacedAgent>())
        (agent.type, agent.position, agent.isAlly),
    ],
    [
      (AgentType.jett, const Offset(500, 300), true),
      (AgentType.sage, const Offset(700, 350), false),
    ],
  );
  final ability = page.abilityData.single;
  expect(ability.data, AgentData.agents[AgentType.brimstone]!.abilities.last);
  expect(ability.position, const Offset(600, 500));

  final text = page.textData.single;
  expect(text.text, 'Smoke first\nthen go');
  expect(text.position, const Offset(250, 600));
  final image = page.imageData.single;
  expect(image.id, 'picture');
  expect(image.position, const Offset(800, 200));
  expect(image.aspectRatio, 16 / 9);
  expect(image.fileExtension, '.png');

  final spike = page.utilityData.singleWhere(
    (u) => u.type == UtilityType.spike,
  );
  expect(spike.position, const Offset(900, 640));
  final circle = page.utilityData.singleWhere(
    (u) => u.type == UtilityType.customCircle,
  );
  expect(circle.customDiameter, 12);
  expect(circle.customColorValue, 0xFF3B82F6);
  expect(circle.customOpacityPercent, 40);
  expect(
    (_circleCentre(circle.position, CustomCircleUtility.maxDiameterMeters) -
            _circleCentre(const Offset(350, 250), circleBoxMeters))
        .distance,
    lessThan(0.01),
  );

  expect(page.lineUpOrigins.single.agent.type, AgentType.sova);
  expect(page.lineUpOrigins.single.agent.position, const Offset(200, 700));
  expect(
    page.lineUpLandings.single.ability.data,
    AgentData.agents[AgentType.sova]!.abilities[2],
  );
  expect(page.lineUpLandings.single.ability.position, const Offset(850, 420));
  final link = page.lineUpLinks.single;
  expect(link.originId, page.lineUpOrigins.single.id);
  expect(link.landingId, page.lineUpLandings.single.id);
  expect(link.notes, 'Aim at the corner');
  expect(link.youtubeLink, 'https://www.youtube.com/watch?v=aaaaaaaaaaa');
  expect(link.images.single.id, 'lineup-picture');
  expect(link.images.single.fileExtension, '.png');
}
