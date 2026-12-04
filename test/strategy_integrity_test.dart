import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/bounding_box.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/const/traversal_speed.dart';
import 'package:icarus/hive/hive_adapters.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:path/path.dart' as path;
import 'opens_now_support.dart';
import 'library_store/unit_harness.dart'
    show
        StoredStrategies,
        closeStoreLibraries,
        storedStrategies,
        useStoreLibrary;

class _IcaFixture {
  const _IcaFixture({
    required this.name,
    required this.file,
    required this.decodedJson,
  });

  final String name;
  final File file;
  final Map<String, dynamic> decodedJson;
}

String get _fixtureDirectory =>
    path.join(Directory.current.path, 'test', 'fixtures', 'strategy_integrity');

Future<List<_IcaFixture>> _loadFixtureMatrix() async {
  final root = Directory(_fixtureDirectory);
  if (!root.existsSync()) {
    return [];
  }

  final candidates = root
      .listSync()
      .whereType<File>()
      .where((file) => path.extension(file.path).toLowerCase() == '.ica')
      .toList(growable: false)
    ..sort((a, b) => a.path.compareTo(b.path));

  final fixtures = <_IcaFixture>[];
  for (final file in candidates) {
    fixtures.add(
      _IcaFixture(
        name: path.basename(file.path),
        file: file,
        decodedJson: await _readIcaJson(file),
      ),
    );
  }

  return fixtures;
}

Future<Map<String, dynamic>> _readIcaJson(File file) async {
  final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
  ArchiveFile? jsonEntry;

  for (final entry in archive) {
    if (entry.isFile && path.extension(entry.name).toLowerCase() == '.json') {
      jsonEntry = entry;
      break;
    }
  }

  if (jsonEntry == null) {
    throw const FormatException('No JSON payload found in .ica archive');
  }

  final raw = utf8.decode(jsonEntry.content as List<int>);
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('ICA JSON payload must decode to an object');
  }

  return decoded;
}

/// Drives the app's real .ica import and export against a throwaway Hive
/// library, so these tests fail whenever production import or export does.
class _IcaHarness {
  _IcaHarness._(this.directory, this.container);

  static const _pathProvider =
      MethodChannel('plugins.flutter.io/path_provider');

  final Directory directory;
  final ProviderContainer container;

  static Future<_IcaHarness> open() async {
    final directory =
        await Directory.systemTemp.createTemp('icarus-strategy-integrity-');
    final harness = _IcaHarness._(directory, ProviderContainer());
    try {
      // Imported and exported images live under the app's support and temp
      // folders; point both into this library so close() removes them.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProvider, (_) async => directory.path);
      Hive.init(directory.path);
      _ensureAdaptersRegistered();
      await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
      await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
      await useStoreLibrary();
      await MapThemeProfilesProvider.bootstrap();
      return harness;
    } catch (_) {
      await harness.close();
      rethrow;
    }
  }

  StoredStrategies get strategies => storedStrategies;

  Future<void> close() async {
    container.dispose();
    await closeStoreLibraries();
    await Hive.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProvider, null);
    await directory.delete(recursive: true);
  }

  /// Imports [file] the way opening an .ica does and returns what was saved.
  Future<StrategyData> importIca(File file) async {
    final before = strategies.keys.toSet();
    await StrategyImportExportService(container).loadFromFilePath(file.path);
    final added = strategies.keys.where((key) => !before.contains(key));
    expect(added, hasLength(1), reason: path.basename(file.path));
    return strategies.get(added.single)!;
  }

  Future<StrategyData> importPayload(
    String name,
    Map<String, dynamic> payload,
  ) async {
    return importIca(await writeIca(name, payload));
  }

  Future<File> exportIca(StrategyData strategy) async {
    if (!strategies.containsKey(strategy.id)) {
      await strategies.put(strategy.id, strategy);
    }
    final exported = await StrategyImportExportService(container)
        .zipStrategy(id: strategy.id, saveDir: directory);
    return File(exported);
  }

  Future<File> writeIca(String name, Map<String, dynamic> payload) async {
    final bytes = utf8.encode(jsonEncode(payload));
    final archive = Archive()
      ..addFile(ArchiveFile('$name.json', bytes.length, bytes));
    final file = File(path.join(directory.path, '$name.ica'));
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));
    return file;
  }
}

Future<Map<String, List<int>>> _icaAttachments(File file) async {
  final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
  return {
    for (final entry in archive)
      if (entry.isFile && path.extension(entry.name).toLowerCase() != '.json')
        path.basename(entry.name): entry.content as List<int>,
  };
}

/// Every page of [fixture], and every element placed on it, survives import.
void _expectFixtureContent(StrategyData imported, _IcaFixture fixture) {
  final pages = (fixture.decodedJson['pages'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final importedPages = {for (final page in imported.pages) page.id: page};
  expect(importedPages.keys, unorderedEquals(pages.map((page) => page['id'])),
      reason: fixture.name);

  for (final page in pages) {
    final importedPage = importedPages[page['id']]!;
    List<dynamic> ids(String key) => [
          for (final item in page[key] as List<dynamic>? ?? const [])
            (item as Map<String, dynamic>)['id'],
        ];
    final placed = <String, Iterable<String>>{
      'drawingData': importedPage.drawingData.map((item) => item.id),
      'agentData': importedPage.agentData.map((item) => item.id),
      'abilityData': importedPage.abilityData.map((item) => item.id),
      'textData': importedPage.textData.map((item) => item.id),
      'imageData': importedPage.imageData.map((item) => item.id),
      'utilityData': importedPage.utilityData.map((item) => item.id),
    };
    for (final MapEntry(:key, :value) in placed.entries) {
      expect(value, unorderedEquals(ids(key)),
          reason: '${fixture.name} page ${page['id']} $key');
    }
  }
}

void _expectCustomShapes(StrategyData strategy, String fixtureName) {
  final utilities = [
    for (final page in strategy.pages) ...page.utilityData,
  ];

  final circle = utilities.firstWhere(
    (utility) => utility.type == UtilityType.customCircle,
    orElse: () =>
        throw StateError('Missing custom circle in fixture $fixtureName'),
  );
  final rectangle = utilities.firstWhere(
    (utility) => utility.type == UtilityType.customRectangle,
    orElse: () =>
        throw StateError('Missing custom rectangle in fixture $fixtureName'),
  );

  expect(circle.customDiameter, 14.0, reason: fixtureName);
  expect(circle.customColorValue, 0xFF3B82F6, reason: fixtureName);
  expect(circle.customOpacityPercent, 35, reason: fixtureName);

  expect(rectangle.customWidth, 6.0, reason: fixtureName);
  expect(rectangle.customLength, 18.0, reason: fixtureName);
  expect(rectangle.customColorValue, 0xFF22C55E, reason: fixtureName);
  expect(rectangle.customOpacityPercent, 30, reason: fixtureName);
}

LineUp _buildLegacyLineUp({
  String id = 'legacy-lineup',
  String groupId = 'legacy-group',
}) {
  return LineUp(
    id: id,
    agent: PlacedAgent(
      id: 'legacy-agent-$id',
      type: AgentType.sova,
      position: const Offset(10, 20),
      lineUpID: groupId,
    ),
    ability: PlacedAbility(
      id: 'legacy-ability-$id',
      data: AgentData.agents[AgentType.sova]!.abilities.first,
      position: const Offset(30, 40),
      lineUpID: groupId,
    ),
    youtubeLink: 'https://example.com/$id',
    notes: 'note-$id',
    images: const [],
  );
}

void _writeLegacyStrategyPagePayload(
  BinaryWriterImpl writer, {
  required List<LineUp> lineUps,
}) {
  writer
    ..writeByte(12)
    ..writeByte(0)
    ..write('legacy-page')
    ..writeByte(1)
    ..write(0)
    ..writeByte(2)
    ..write('Legacy Page')
    ..writeByte(3)
    ..write(<DrawingElement>[])
    ..writeByte(4)
    ..write(<PlacedAgentNode>[])
    ..writeByte(5)
    ..write(<PlacedAbility>[])
    ..writeByte(6)
    ..write(<PlacedText>[])
    ..writeByte(7)
    ..write(<PlacedImage>[])
    ..writeByte(8)
    ..write(<PlacedUtility>[])
    ..writeByte(9)
    ..write(true)
    ..writeByte(10)
    ..write(StrategySettings())
    ..writeByte(11)
    ..write(lineUps);
}

void _ensureAdaptersRegistered() {
  if (!Hive.isAdapterRegistered(20)) {
    registerIcarusAdapters(Hive);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => appProviderContainer = ProviderContainer());
  tearDownAll(() => appProviderContainer.dispose());

  group('Strategy fixture matrix', () {
    test('loads historical fixtures including base-test.ica', () async {
      final fixtures = await _loadFixtureMatrix();

      expect(fixtures, isNotEmpty);
      expect(fixtures.map((f) => f.name), contains('base-test.ica'));
      expect(fixtures.map((f) => f.name), contains('base-test-v43.ica'));

      for (final fixture in fixtures) {
        expect(
          fixture.decodedJson,
          containsPair('mapData', isA<Object>()),
          reason: 'Fixture ${fixture.name} is missing required mapData',
        );

        expect(
          jsonEncode(fixture.decodedJson),
          contains('customCircle'),
          reason: 'Fixture ${fixture.name} must include a custom circle',
        );
        expect(
          jsonEncode(fixture.decodedJson),
          contains('customRectangle'),
          reason: 'Fixture ${fixture.name} must include a custom rectangle',
        );
      }
    });

    test(
        'every historical fixture imports to the current schema and round-trips',
        () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final fixtures = await _loadFixtureMatrix();

      for (final fixture in fixtures) {
        final imported = await harness.importIca(fixture.file);

        expect(imported.pages, isNotEmpty, reason: fixture.name);
        expect(imported.versionNumber, Settings.versionNumber,
            reason: fixture.name);
        _expectFixtureContent(imported, fixture);
        _expectCustomShapes(imported, fixture.name);

        final exported = await harness.exportIca(imported);
        expect(await _icaAttachments(exported),
            await _icaAttachments(fixture.file),
            reason: '${fixture.name} images');

        final reImported = await harness.importIca(exported);
        _expectCustomShapes(reImported, fixture.name);
        final reExported = await harness.exportIca(reImported);
        expect(await _readIcaJson(reExported), await _readIcaJson(exported),
            reason: fixture.name);
        expect(
            await _icaAttachments(reExported), await _icaAttachments(exported),
            reason: '${fixture.name} images');
      }
    });
  });

  group('Strategy round-trip integrity', () {
    test('legacy Hive ability visual state defaults vision cones on', () {
      final writer = BinaryWriterImpl(Hive)
        ..writeByte(4)
        ..writeByte(2)
        ..write(true)
        ..writeByte(3)
        ..write(false)
        ..writeByte(4)
        ..write(true)
        ..writeByte(5)
        ..write(false);
      final reader = BinaryReaderImpl(
        Uint8List.fromList(writer.toBytes()),
        Hive,
      );

      final restored = AbilityVisualStateAdapter().read(reader);

      expect(restored.showRangeOutline, isTrue);
      expect(restored.showRangeFill, isFalse);
      expect(restored.showInnerOutline, isTrue);
      expect(restored.showInnerFill, isFalse);
      expect(restored.showVisionCone, isTrue);
    });

    test('vision cone visibility survives current .ica export and import',
        () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final source = StrategyData(
        id: 'vision-cone-source',
        name: 'Vision cone source',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: null,
        pages: [
          StrategyPage(
            id: 'page-1',
            sortIndex: 0,
            name: 'Page 1',
            drawingData: const [],
            agentData: const [],
            abilityData: [
              PlacedAbility(
                id: 'hidden-turret',
                data: AgentData.agents[AgentType.killjoy]!.abilities[2],
                position: const Offset(100, 200),
                rotation: 0.75,
                length: 80,
                visualState: const AbilityVisualState(
                  showVisionCone: false,
                ),
              ),
            ],
            textData: const [],
            imageData: const [],
            utilityData: const [],
            isAttack: true,
            settings: StrategySettings(),
          ),
        ],
      );
      final exportedFile = await harness.exportIca(source);
      final exported = await _readIcaJson(exportedFile);

      final imported = await harness.importIca(exportedFile);
      final ability = imported.pages.single.abilityData.single;

      expect(ability.visualState.showVisionCone, isFalse);
      expect(ability.rotation, 0.75);
      expect(ability.length, 80);
      expect(
        (await _readIcaJson(await harness.exportIca(imported)))['pages'],
        exported['pages'],
      );
    });

    test('legacy Hive field 11 lineUps still deserialize into lineUpGroups',
        () {
      _ensureAdaptersRegistered();
      final writer = BinaryWriterImpl(Hive);
      final legacyLineUp = _buildLegacyLineUp();

      _writeLegacyStrategyPagePayload(
        writer,
        lineUps: [legacyLineUp],
      );

      final reader = BinaryReaderImpl(
        Uint8List.fromList(writer.toBytes()),
        Hive,
      );
      final restored = StrategyPageAdapter().read(reader);

      expect(restored.lineUps, hasLength(1));
      expect(restored.lineUps.single.id, legacyLineUp.id);
      expect(restored.lineUpGroups, hasLength(1));
      expect(restored.isAutoNamed, isNull);
      expect(restored.lineUpGroups.single.id, legacyLineUp.id);
      expect(restored.lineUpGroups.single.items, hasLength(1));
      expect(
        restored.lineUpGroups.single.items.single.ability.lineUpID,
        restored.lineUpGroups.single.id,
      );
    });

    test('StrategyPage keeps lineUps and lineUpGroups synchronized', () {
      final legacyLineUp = _buildLegacyLineUp();
      final fromLegacy = StrategyPage(
        id: 'page-sync',
        sortIndex: 0,
        name: 'Sync',
        drawingData: const [],
        agentData: const [],
        abilityData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        isAttack: true,
        settings: StrategySettings(),
        lineUps: [legacyLineUp],
      );

      expect(fromLegacy.lineUps, hasLength(1));
      expect(fromLegacy.lineUpGroups, hasLength(1));
      expect(fromLegacy.lineUpGroups.single.items.single.id, legacyLineUp.id);

      final updatedGroups = [
        fromLegacy.lineUpGroups.single.copyWith(
          items: [
            ...fromLegacy.lineUpGroups.single.items,
            LineUpItem(
              id: 'legacy-lineup-2',
              ability: PlacedAbility(
                id: 'legacy-ability-2',
                data: AgentData.agents[AgentType.sova]!.abilities.first,
                position: const Offset(50, 60),
                lineUpID: fromLegacy.lineUpGroups.single.id,
              ),
              youtubeLink: 'https://example.com/legacy-lineup-2',
              notes: 'note-legacy-lineup-2',
            ),
          ],
        ),
      ];
      final updated = fromLegacy.copyWith(lineUpGroups: updatedGroups);

      expect(updated.lineUpGroups.single.items, hasLength(2));
      expect(updated.lineUps, hasLength(2));
      expect(
          updated.lineUps.map((lineUp) => lineUp.id),
          containsAll([
            'legacy-lineup',
            'legacy-lineup-2',
          ]));
    });

    test('custom Page N provenance round-trips through export JSON', () async {
      final page = StrategyPage(
        id: 'custom-page-2',
        sortIndex: 1,
        name: 'Page 2',
        isAutoNamed: false,
        drawingData: const [],
        agentData: const [],
        abilityData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        isAttack: true,
        settings: StrategySettings(),
      );

      final restored = await StrategyPage.fromJson(
        json: page.toJson('strategy-id'),
        strategyID: 'strategy-id',
        strategyName: 'Imported',
        isZip: true,
      );

      expect(restored.name, 'Page 2');
      expect(restored.isAutoNamed, isFalse);
    });

    test('legacy custom Page N stays unresolved and is never renumbered',
        () async {
      final page = StrategyPage(
        id: 'legacy-custom-page-2',
        sortIndex: 1,
        name: 'Page 2',
        drawingData: const [],
        agentData: const [],
        abilityData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        isAttack: true,
        settings: StrategySettings(),
      );
      final legacyJson = page.toJson('strategy-id');
      expect(legacyJson, isNot(contains('isAutoNamed')));
      final restored = await StrategyPage.fromJson(
        json: legacyJson,
        strategyID: 'strategy-id',
        strategyName: 'Imported',
        isZip: true,
      );
      final oldStrategy = StrategyData(
        id: 'legacy-strategy',
        name: 'Legacy Strategy',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber - 1,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: null,
        pages: [restored],
      );

      final migrated = StrategyProvider.migrateToCurrentVersion(oldStrategy);
      final reindexed = StrategyProvider.reindexPagesAfterStructuralChange(
        migrated.pages,
      );

      expect(migrated.pages.single.isAutoNamed, isNull);
      expect(reindexed.single.name, 'Page 2');
    });

    test('page-name provenance rejects non-boolean export values', () async {
      final page = StrategyPage(
        id: 'invalid-provenance',
        sortIndex: 0,
        name: 'Page 1',
        drawingData: const [],
        agentData: const [],
        abilityData: const [],
        textData: const [],
        imageData: const [],
        utilityData: const [],
        isAttack: true,
        settings: StrategySettings(),
      );

      for (final invalidValue in <Object?>['true', 'yes', 1, null]) {
        final json = page.toJson('strategy-id')..['isAutoNamed'] = invalidValue;

        await expectLater(
          StrategyPage.fromJson(
            json: json,
            strategyID: 'strategy-id',
            strategyName: 'Imported',
            isZip: true,
          ),
          throwsFormatException,
          reason: 'accepted invalid isAutoNamed value: $invalidValue',
        );
      }
    });

    test('current schema export -> import preserves canonical structure',
        () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final currentPayload = <String, dynamic>{
        'versionNumber': '${Settings.versionNumber}',
        'mapData': 'ascent',
        'pages': [
          {
            'id': 'page-1',
            'sortIndex': '0',
            'name': 'Page 1',
            'isAutoNamed': true,
            'drawingData': [
              {
                'type': 'lineDrawing',
                'id': 'line-1',
                'color': '#FFFF0000',
                'isDotted': true,
                'hasArrow': true,
                'showTraversalTime': true,
                'traversalSpeedProfile': 'walking',
                'boundingBox': {
                  'min': {'dx': 10.0, 'dy': 20.0},
                  'max': {'dx': 30.0, 'dy': 40.0},
                },
                'lineStart': {'dx': 10.0, 'dy': 20.0},
                'lineEnd': {'dx': 30.0, 'dy': 40.0},
              },
            ],
            'agentData': [
              {
                'id': 'agent-1',
                'isDeleted': false,
                'position': {'dx': 10.0, 'dy': 20.0},
                'type': 'jett',
                'isAlly': true,
                'state': 'none',
                'lineUpID': null,
              },
            ],
            'abilityData': [
              {
                'id': 'ability-1',
                'isDeleted': false,
                'position': {'dx': 100.0, 'dy': 200.0},
                'data': {'type': 'jett', 'index': 0},
                'isAlly': true,
                'rotation': 0.0,
                'length': 0.0,
                'lineUpID': null,
              },
            ],
            'textData': [
              {
                'id': 'text-1',
                'isDeleted': false,
                'position': {'dx': 300.0, 'dy': 400.0},
                'text': 'entry',
                'size': 120.0,
                'tagColorValue': null,
              },
            ],
            'imageData': [
              {
                'id': 'img-1',
                'isDeleted': false,
                'position': {'dx': 500.0, 'dy': 600.0},
                'aspectRatio': 1.0,
                'fileExtension': '.png',
                'scale': 220.0,
                'tagColorValue': null,
              },
            ],
            'utilityData': [
              {
                'id': 'utility-circle',
                'isDeleted': false,
                'position': {'dx': 700.0, 'dy': 800.0},
                'type': 'customCircle',
                'rotation': 0.0,
                'length': 0.0,
                'angle': 0.0,
                'attachedAgentId': null,
                'customDiameter': 14.0,
                'customWidth': null,
                'customLength': null,
                'customColorValue': 0xFF3B82F6,
                'customOpacityPercent': 35,
              },
              {
                'id': 'utility-rectangle',
                'isDeleted': false,
                'position': {'dx': 780.0, 'dy': 820.0},
                'type': 'customRectangle',
                'rotation': 0.0,
                'length': 0.0,
                'angle': 0.0,
                'attachedAgentId': null,
                'customDiameter': null,
                'customWidth': 6.0,
                'customLength': 18.0,
                'customColorValue': 0xFF22C55E,
                'customOpacityPercent': 30,
              },
            ],
            'isAttack': 'true',
            'settings': {'agentSize': 35.0, 'abilitySize': 25.0},
            'lineUpData': <dynamic>[],
          },
        ],
      };

      final imported =
          await harness.importPayload('CurrentTest', currentPayload);

      final exportedFile = await harness.exportIca(imported);
      final exported = await _readIcaJson(exportedFile);
      final exportedLine = ((exported['pages'] as List).single
          as Map<String, dynamic>)['drawingData'] as List<dynamic>;
      expect(exportedLine, hasLength(1));
      expect(
        exportedLine.single,
        containsPair('type', 'lineDrawing'),
      );
      expect(
        exportedLine.single,
        containsPair('traversalSpeedProfile', 'walking'),
      );
      expect(
        exportedLine.single,
        containsPair('showTraversalTime', true),
      );
      final reImported = await harness.importIca(exportedFile);
      final reExported =
          await _readIcaJson(await harness.exportIca(reImported));

      _expectCustomShapes(
        reImported,
        'current schema export -> import preserves custom shapes',
      );
      expect(reExported, equals(exported));
    });

    test(
        'an image showing another image\'s picture round-trips, and opening '
        'keeps the picture while only the copy shows it', () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      Map<String, dynamic> image(String id, {String? assetId}) => {
            'id': id,
            'isDeleted': false,
            'position': {'dx': 500.0, 'dy': 600.0},
            'aspectRatio': 1.0,
            'fileExtension': '.png',
            'scale': 220.0,
            'tagColorValue': null,
            if (assetId != null) 'assetId': assetId,
          };
      final payload = <String, dynamic>{
        'versionNumber': '${Settings.versionNumber}',
        'mapData': 'ascent',
        'pages': [
          {
            'id': 'page-1',
            'sortIndex': '0',
            'name': 'Page 1',
            'isAutoNamed': true,
            'drawingData': <dynamic>[],
            'agentData': <dynamic>[],
            'abilityData': <dynamic>[],
            'textData': <dynamic>[],
            'imageData': [image('img-1'), image('img-copy', assetId: 'img-1')],
            'utilityData': <dynamic>[],
            'isAttack': 'true',
            'settings': {'agentSize': 35.0, 'abilitySize': 25.0},
            'lineUpData': <dynamic>[],
          },
        ],
      };
      final picture = [137, 80, 78, 71, 13, 10, 26, 10];
      final json = utf8.encode(jsonEncode(payload));
      final archive = Archive()
        ..addFile(ArchiveFile('Pictures.json', json.length, json))
        ..addFile(ArchiveFile('img-1.png', picture.length, picture));
      final file = File(path.join(harness.directory.path, 'Pictures.ica'));
      await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

      final imported = await harness.importIca(file);
      final images = {
        for (final image in imported.pages.single.imageData) image.id: image,
      };
      expect(images['img-1']!.pictureId, 'img-1');
      expect(images['img-copy']!.assetId, 'img-1');
      expect(images['img-copy']!.pictureId, 'img-1');

      // Exported: the copy names the picture, which is packed once.
      final exported = await harness.exportIca(imported);
      final exportedImages = ((await _readIcaJson(exported))['pages'] as List)
          .cast<Map<String, dynamic>>()
          .single['imageData'] as List;
      expect(
        {for (final image in exportedImages) image['id']: image['assetId']},
        {'img-1': null, 'img-copy': 'img-1'},
      );
      expect((await _icaAttachments(exported)).keys, ['img-1.png']);
      final reImported = await harness.importIca(exported);
      expect(
        reImported.pages.single.imageData
            .singleWhere((image) => image.id == 'img-copy')
            .pictureId,
        'img-1',
      );

      // The original is deleted; opening the strategy keeps the picture the
      // copy still shows.
      final onlyCopy = reImported.copyWith(pages: [
        reImported.pages.single.copyWith(
          imageData: [
            reImported.pages.single.imageData
                .singleWhere((image) => image.id == 'img-copy'),
          ],
        ),
      ]);
      await harness.strategies.put(onlyCopy.id, onlyCopy);
      CoordinateSystem(playAreaSize: const Size(1920, 1080));
      await harness.container
          .read(strategyProvider.notifier)
          .loadFromHive(onlyCopy.id);
      expect(
        File(path.join(
          harness.directory.path,
          onlyCopy.id,
          'images',
          'img-1.png',
        )).existsSync(),
        isTrue,
      );
    });

    test('custom shape utility dimensions support undo and redo', () {
      final rectangle = PlacedUtility(
        id: 'rectangle-undo',
        type: UtilityType.customRectangle,
        position: const Offset(10, 10),
        customWidth: 6.0,
        customLength: 18.0,
      );
      rectangle.updateCustomShapeSize(newWidth: 9.0, newLength: 22.0);

      rectangle.undoAction();
      expect(rectangle.customWidth, 6.0);
      expect(rectangle.customLength, 18.0);

      rectangle.redoAction();
      expect(rectangle.customWidth, 9.0);
      expect(rectangle.customLength, 22.0);

      final circle = PlacedUtility(
        id: 'circle-undo',
        type: UtilityType.customCircle,
        position: const Offset(20, 20),
        customDiameter: 10.0,
      );
      circle.updateCustomShapeSize(newDiameter: 14.0);

      circle.undoAction();
      expect(circle.customDiameter, 10.0);

      circle.redoAction();
      expect(circle.customDiameter, 14.0);
    });

    test('derived fields are recomputed on import', () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final payload = <String, dynamic>{
        'versionNumber': '${Settings.versionNumber}',
        'mapData': 'ascent',
        'pages': [
          {
            'id': 'p-1',
            'sortIndex': '42',
            'name': 'Misindexed',
            'drawingData': <DrawingElement>[],
            'agentData': <PlacedAgent>[],
            'abilityData': <PlacedAbility>[],
            'textData': <PlacedText>[],
            'imageData': [
              {
                'id': 'img-oversized',
                'isDeleted': false,
                'position': {'dx': 1.0, 'dy': 2.0},
                'aspectRatio': 1.0,
                'fileExtension': '.png',
                'scale': 9999.0,
              },
            ],
            'utilityData': <PlacedUtility>[],
            'isAttack': 'true',
            'settings': {'agentSize': 35.0, 'abilitySize': 25.0},
            'lineUpData': <LineUp>[],
          },
        ],
      };

      final imported = await harness.importPayload('DerivedFieldTest', payload);

      expect(imported.pages.single.sortIndex, 0);
      expect(
        imported.pages.single.imageData.single.scale,
        closeTo(425.92592592592587, 0.0001),
      );
      expect(imported.createdAt, imported.lastEdited);
    });
  });

  group('Strategy drawing migration', () {
    test('world 16:9 migration shifts drawings and preserves metadata', () {
      final source = StrategyData(
        id: 'migration-test',
        name: 'Migration Test',
        mapData: MapValue.ascent,
        versionNumber: 1,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: null,
        pages: [
          StrategyPage(
            id: 'page-1',
            name: 'Page 1',
            sortIndex: 0,
            drawingData: [
              Line(
                id: 'line-1',
                lineStart: const Offset(10, 20),
                lineEnd: const Offset(30, 40),
                color: Colors.red,
                boundingBox: BoundingBox(
                  min: const Offset(10, 20),
                  max: const Offset(30, 40),
                ),
                isDotted: true,
                hasArrow: true,
                showTraversalTime: true,
                traversalSpeedProfile: TraversalSpeedProfile.walking,
              ),
              FreeDrawing(
                id: 'free-1',
                color: Colors.blue,
                boundingBox: BoundingBox(
                  min: const Offset(50, 60),
                  max: const Offset(70, 80),
                ),
                isDotted: false,
                hasArrow: true,
                listOfPoints: const [
                  Offset(50, 60),
                  Offset(70, 80),
                ],
                showTraversalTime: true,
                traversalSpeedProfile: TraversalSpeedProfile.neonRun,
              ),
              RectangleDrawing(
                id: 'rect-1',
                start: const Offset(90, 100),
                end: const Offset(110, 120),
                color: Colors.green,
                boundingBox: BoundingBox(
                  min: const Offset(90, 100),
                  max: const Offset(110, 120),
                ),
                isDotted: true,
                hasArrow: false,
              ),
            ],
            agentData: const [],
            abilityData: const [],
            textData: const [],
            imageData: const [],
            utilityData: const [],
            isAttack: true,
            settings: StrategySettings(),
            lineUps: const [],
          ),
        ],
      );

      final migrated = StrategyMigrator.migrateToWorld16x9(source, force: true);
      final page = migrated.pages.single;

      final migratedLine = page.drawingData.first as Line;
      final migratedFree = page.drawingData[1] as FreeDrawing;
      final migratedRectangle = page.drawingData[2] as RectangleDrawing;

      const expectedShift = 268.8888888888889;
      expect(migratedLine.lineStart.dx, closeTo(10 + expectedShift, 0.0001));
      expect(migratedLine.lineEnd.dx, closeTo(30 + expectedShift, 0.0001));
      expect(migratedLine.boundingBox!.min.dx,
          closeTo(10 + expectedShift, 0.0001));
      expect(migratedLine.showTraversalTime, isTrue);
      expect(
        migratedLine.traversalSpeedProfile,
        TraversalSpeedProfile.walking,
      );

      expect(
        migratedFree.listOfPoints.first.dx,
        closeTo(50 + expectedShift, 0.0001),
      );
      expect(
        migratedFree.boundingBox!.max.dx,
        closeTo(70 + expectedShift, 0.0001),
      );
      expect(migratedFree.showTraversalTime, isTrue);
      expect(
        migratedFree.traversalSpeedProfile,
        TraversalSpeedProfile.neonRun,
      );

      expect(migratedRectangle.start.dx, closeTo(90 + expectedShift, 0.0001));
      expect(migratedRectangle.end.dx, closeTo(110 + expectedShift, 0.0001));
      expect(
        migratedRectangle.boundingBox!.max.dx,
        closeTo(110 + expectedShift, 0.0001),
      );
      expect(migratedRectangle.isDotted, isTrue);
    });
  });

  group('Negative integrity handling', () {
    test('missing required mapData fails loudly without saving', () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final file = await harness.writeIca('MissingMapData', {
        'versionNumber': '${Settings.versionNumber}',
        'pages': <dynamic>[],
      });

      await expectLater(
        StrategyImportExportService(harness.container)
            .loadFromFilePath(file.path),
        throwsA(isA<StateError>()),
      );
      expect(harness.strategies.isEmpty, isTrue);
    });

    group('a failed import leaves no image folder behind', () {
      final image = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

      Future<void> expectNoFolderAfter(
        Map<String, List<int>> files,
        Matcher error,
      ) async {
        final harness = await _IcaHarness.open();
        addTearDown(harness.close);
        final archive = Archive();
        files.forEach((name, bytes) {
          archive.addFile(ArchiveFile(name, bytes.length, bytes));
        });
        final file = File(path.join(harness.directory.path, 'failed.ica'));
        await file.writeAsBytes(ZipEncoder().encode(archive));

        await expectLater(
          StrategyImportExportService(harness.container)
              .loadFromFilePath(file.path),
          throwsA(error),
        );

        expect(harness.strategies.isEmpty, isTrue);
        final folders = harness.directory
            .listSync()
            .whereType<Directory>()
            .where((d) => path.basename(d.path) != 'xyz_icarus_strats');
        expect(folders, isEmpty);
      }

      test('from a newer version', () async {
        await expectNoFolderAfter(
          {
            'newer.json': utf8.encode(jsonEncode({
              'versionNumber': Settings.versionNumber + 1,
              'mapData': 'ascent',
            })),
            'picture.png': image,
          },
          isA<NewerVersionImportException>(),
        );
      });

      test('with no strategy in it', () async {
        await expectNoFolderAfter(
          {'picture.png': image},
          isA<Exception>(),
        );
      });

      test('with a broken strategy', () async {
        await expectNoFolderAfter(
          {
            'broken.json': utf8.encode(jsonEncode({
              'versionNumber': '${Settings.versionNumber}',
              'mapData': 'ascent',
              'pages': 'not-a-list',
            })),
            'picture.png': image,
          },
          anyOf(isA<TypeError>(), isA<FormatException>()),
        );
      });
    });

    test('corrupt pages shape fails loudly without saving', () async {
      final harness = await _IcaHarness.open();
      addTearDown(harness.close);
      final file = await harness.writeIca('CorruptPages', {
        'versionNumber': '${Settings.versionNumber}',
        'mapData': 'ascent',
        'pages': 'not-a-list',
      });

      await expectLater(
        StrategyImportExportService(harness.container)
            .loadFromFilePath(file.path),
        throwsA(anyOf(isA<TypeError>(), isA<FormatException>())),
      );
      expect(harness.strategies.isEmpty, isTrue);
    });
  });

  group('Strategy Hive round-trip', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'icarus-strategy-integrity-hive',
      );
      Hive.init(tempDir.path);
      _ensureAdaptersRegistered();
      await Hive.openBox<StrategyData>(HiveBoxNames.strategiesBox);
      await Hive.openBox<Folder>(HiveBoxNames.foldersBox);
      await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
      await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    });

    tearDown(() async {
      await Hive.box<StrategyData>(HiveBoxNames.strategiesBox).clear();
    });

    tearDownAll(() async {
      await Hive.close();
      await tempDir.delete(recursive: true);
    });

    test('grouped lineUps round-trip through Hive without losing sync',
        () async {
      final group = LineUpGroup(
        id: 'group-1',
        agent: PlacedAgent(
          id: 'group-agent',
          type: AgentType.sova,
          position: const Offset(10, 20),
          lineUpID: 'group-1',
        ),
        items: [
          LineUpItem(
            id: 'item-1',
            ability: PlacedAbility(
              id: 'group-ability',
              data: AgentData.agents[AgentType.sova]!.abilities.first,
              position: const Offset(30, 40),
              lineUpID: 'group-1',
            ),
            youtubeLink: 'https://example.com/item-1',
            notes: 'grouped',
          ),
        ],
      );

      final strategy = StrategyData(
        id: 'strategy-hive-sync',
        name: 'Hive Sync',
        mapData: MapValue.ascent,
        versionNumber: Settings.versionNumber,
        lastEdited: DateTime.utc(2026, 1, 1),
        folderID: null,
        pages: [
          StrategyPage(
            id: 'page-1',
            sortIndex: 0,
            name: 'Page 1',
            isAutoNamed: true,
            drawingData: const [],
            agentData: const [],
            abilityData: const [],
            textData: const [],
            imageData: const [],
            utilityData: const [],
            isAttack: true,
            settings: StrategySettings(),
            lineUpGroups: [group],
          ),
        ],
      );

      final box = Hive.box<StrategyData>(HiveBoxNames.strategiesBox);
      await box.put(strategy.id, strategy);

      final restored = box.get(strategy.id)!;
      final page = restored.pages.single;

      expect(page.lineUpGroups, hasLength(1));
      expect(page.isAutoNamed, isTrue);
      expect(page.lineUpGroups.single.items, hasLength(1));
      expect(page.lineUps, hasLength(1));
      expect(page.lineUps.single.id, 'item-1');
      expect(page.lineUps.single.agent.lineUpID, 'group-1');
      expect(page.lineUps.single.ability.lineUpID, 'group-1');
    });
  });
}
