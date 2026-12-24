import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/drawing_element.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/folder_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/services/image_file_name.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

import '../test/library_store/unit_harness.dart';

class _SaveTo extends FilePicker {
  _SaveTo(this.file);
  final String file;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => file;
}

final _saved = DateTime.utc(2026, 1, 2, 3, 4, 5);

Uint8List _png(int red, int green, int blue) => img.encodePng(
  img.fill(
    img.Image(width: 16, height: 9),
    color: img.ColorRgb8(red, green, blue),
  ),
);

PlacedAgent _agent(String id, AgentType type, Offset at, {bool ally = true}) =>
    PlacedAgent(id: id, type: type, position: at, isAlly: ally);

StrategyPage _fullPage() => StrategyPage(
  id: 'page-execute',
  name: 'Execute',
  sortIndex: 0,
  isAttack: true,
  settings: StrategySettings(agentSize: 40, abilitySize: 30),
  drawingData: [
    Line(
      id: 'line',
      lineStart: const Offset(100, 120),
      lineEnd: const Offset(300, 320),
      color: const Color(0xFFEF4444),
      isDotted: true,
      hasArrow: true,
    ),
    FreeDrawing(
      id: 'freehand',
      listOfPoints: const [
        Offset(400, 400),
        Offset(420, 440),
        Offset(460, 450),
      ],
      color: const Color(0xFF22C55E),
      isDotted: false,
      hasArrow: false,
    ),
  ],
  agentData: [
    _agent('agent-ally', AgentType.jett, const Offset(500, 300)),
    _agent('agent-enemy', AgentType.sage, const Offset(700, 350), ally: false),
  ],
  abilityData: [
    PlacedAbility(
      id: 'ability',
      data: AgentData.agents[AgentType.brimstone]!.abilities.last,
      position: const Offset(600, 500),
    ),
  ],
  textData: [
    PlacedText(
      id: 'text',
      position: const Offset(250, 600),
      size: 220,
      sizeVersion: PlacedText.currentSizeVersion,
    )..text = 'Smoke first\nthen go',
  ],
  imageData: [
    PlacedImage(
      id: 'picture',
      position: const Offset(800, 200),
      aspectRatio: 16 / 9,
      scale: 240,
      fileExtension: '.png',
      sizeVersion: PlacedImage.currentSizeVersion,
    ),
  ],
  utilityData: [
    PlacedUtility(
      id: 'spike',
      type: UtilityType.spike,
      position: const Offset(900, 640),
    ),
    PlacedUtility(
      id: 'circle',
      type: UtilityType.customCircle,
      position: const Offset(350, 250),
      customDiameter: 12,
      customColorValue: 0xFF3B82F6,
      customOpacityPercent: 40,
    ),
  ],
  lineUps: [
    LineUp(
      id: 'lineup',
      agent: _agent('lineup-agent', AgentType.sova, const Offset(200, 700)),
      ability: PlacedAbility(
        id: 'lineup-ability',
        data: AgentData.agents[AgentType.sova]!.abilities[2],
        position: const Offset(850, 420),
      ),
      youtubeLink: 'https://www.youtube.com/watch?v=aaaaaaaaaaa',
      images: [SimpleImageData(id: 'lineup-picture', fileExtension: '.png')],
      notes: 'Aim at the corner',
    ),
  ],
);

StrategyPage _plainPage(String id, String name, int index) => StrategyPage(
  id: id,
  name: name,
  sortIndex: index,
  isAttack: false,
  settings: StrategySettings(),
  drawingData: const [],
  agentData: [_agent('$id-agent', AgentType.omen, const Offset(450, 450))],
  abilityData: const [],
  textData: const [],
  imageData: const [],
  utilityData: const [],
);

StrategyData _strategy(
  String id,
  String name,
  MapValue map,
  String? folder,
  List<StrategyPage> pages, {
  String? theme,
}) => StrategyData(
  id: id,
  name: name,
  mapData: map,
  versionNumber: Settings.versionNumber,
  lastEdited: _saved,
  createdAt: _saved,
  folderID: folder,
  themeProfileId: theme,
  pages: pages,
);

Folder _folder(String id, String name, IconData icon, {String? parent}) =>
    Folder(
      id: id,
      name: name,
      dateCreated: _saved,
      icon: icon,
      parentID: parent,
      color: FolderColor.blue,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('writes the backup', () async {
    final temp = await Directory.systemTemp.createTemp('icarus-make-backup-');
    addTearDown(() => temp.delete(recursive: true));
    final support = await Directory(path.join(temp.path, 'support')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => support.path,
        );
    CoordinateSystem(playAreaSize: const Size(1920, 1080));
    Hive.init(path.join(temp.path, 'hive'));
    registerIcarusAdapters(Hive);
    await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
    await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
    await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
    await useStoreLibrary();
    const strategies = storedStrategies;
    const folders = storedFolders;
    await MapThemeProfilesProvider.bootstrap();
    await Hive.box<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox).put(
      'theme-night',
      MapThemeProfile(
        id: 'theme-night',
        name: 'Night',
        palette: MapThemePalette(
          baseColorValue: 0xFF101820,
          detailColorValue: 0xFF445566,
          highlightColorValue: 0xFFFEE715,
        ),
        isBuiltIn: false,
      ),
    );
    await Hive.box<AppPreferences>(HiveBoxNames.appPreferencesBox).put(
      MapThemeProfilesProvider.appPreferencesSingletonKey,
      AppPreferences(
        defaultThemeProfileIdForNewStrategies: 'theme-night',
        showSpawnBarrier: true,
        showRegionNames: true,
        customColorValues: const [0xFF22C55E, 0xFF38BDF8],
        backgroundDotOpacity: 0.25,
        viewConeOpacity: 0.5,
      ),
    );
    await Hive.box<bool>(HiveBoxNames.favoriteAgentsBox).put('jett', true);

    for (final folder in [
      _folder('folder-ascent', 'Ascent', Icons.flag),
      _folder('folder-retakes', 'Retakes', Icons.cake, parent: 'folder-ascent'),
      _folder('folder-empty', 'Empty', Icons.map),
    ]) {
      await folders.put(folder.id, folder);
    }
    for (final strategy in [
      _strategy('strategy-root', 'Default setup', MapValue.bind, null, [
        _plainPage('page-only', 'Setup', 0),
      ]),
      _strategy(
        'strategy-deep',
        'B retake',
        MapValue.ascent,
        'folder-retakes',
        [_fullPage(), _plainPage('page-hold', 'Hold', 1)],
        theme: 'theme-night',
      ),
    ]) {
      await strategies.put(strategy.id, strategy);
    }
    for (final (name, bytes) in [
      ('picture.png', _png(230, 40, 40)),
      ('lineup-picture.png', _png(40, 90, 230)),
    ]) {
      final file = File(
        path.join(
          strategyFolderPath(support.path, 'strategy-deep'),
          'images',
          name,
        ),
      );
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }

    final output = Platform.environment['ICARUS_BACKUP_OUT']!;
    FilePicker.platform = _SaveTo(output);
    appProviderContainer = ProviderContainer();
    final container = ProviderContainer(overrides: [signedOut]);
    await StrategyImportExportService(container).exportLibrary();
    await closeStoreLibraries();
    expect(File(output).existsSync(), isTrue);
    container.dispose();
    await Hive.close();
  });
}
