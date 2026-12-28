import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cross_file/cross_file.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:icarus/collab/field_merge.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_range_opacity.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/action_history_models.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_page.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/strategy_import_export.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_range_opacity.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_wall.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/view_cone_widget.dart';
import 'package:icarus/widgets/mouse_watch.dart';
import 'package:icarus/widgets/page_transition_overlay.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'desktop_4_6_3_adapters_test_support.dart';
import 'library_store/unit_harness.dart'
    show
        closeStoreLibraries,
        reloadStoreLibrary,
        storedStrategies,
        useStoreLibrary;

class _SignedOut extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState.fromSession(null);
}

class _TestActionProvider extends ActionProvider {
  @override
  List<UserAction> build() => [];

  @override
  void addAction(UserAction action) {
    poppedItems = [];
    state = [...state, action];
  }
}

class _FixedMapProvider extends MapProvider {
  @override
  MapState build() => MapState(currentMap: MapValue.bind, isAttack: true);
}

AbilityInfo _info(AgentType agent, int index) =>
    AgentData.agents[agent]!.abilities[index];

/// Chamber's Rendezvous unless [data] says otherwise.
PlacedAbility _placed(
  String id, {
  AbilityInfo? data,
  int? percent,
  AbilityVisualState visualState = const AbilityVisualState(),
  List<Offset>? wallPath,
}) =>
    PlacedAbility(
      id: id,
      data: data ?? _info(AgentType.chamber, 2),
      position: const Offset(300, 200),
      visualState: visualState,
      wallPath: wallPath,
      rangeOpacityPercent: percent,
    );

const _fillOff = AbilityVisualState(showRangeFill: false);

HiveImpl _registry() {
  final registry = HiveImpl();
  registerIcarusAdapters(registry);
  return registry;
}

HiveImpl _desktop463Registry() {
  final previous = Logger.level;
  Logger.level = LoggerLevel.error;
  try {
    return _registry()
      ..registerAdapter(Desktop463PlacedAbilityAdapter(), override: true);
  } finally {
    Logger.level = previous;
  }
}

Uint8List _bytes(HiveImpl registry, Object value) =>
    Uint8List.fromList((BinaryWriterImpl(registry)..write(value)).toBytes());

T _across<T extends Object>(HiveImpl from, HiveImpl to, T value) =>
    BinaryReaderImpl(_bytes(from, value), to).read() as T;

StrategyData _strategy() => StrategyData(
      id: 'opacity-strategy',
      name: 'Opacity',
      mapData: MapValue.ascent,
      versionNumber: Settings.versionNumber,
      lastEdited: DateTime.utc(2026, 12, 1),
      folderID: null,
      pages: [
        StrategyPage(
          id: 'page',
          name: 'Page 1',
          sortIndex: 0,
          isAttack: true,
          drawingData: const [],
          agentData: const [],
          abilityData: [
            _placed('faint', percent: 25, visualState: _fillOff),
            _placed('untouched', data: _info(AgentType.fade, 2)),
          ],
          textData: const [],
          imageData: const [],
          utilityData: const [],
          settings: StrategySettings(),
        ),
      ],
    );

void _expectStrengths(StrategyData strategy) {
  final abilities = strategy.pages.single.abilityData;
  expect(abilities, hasLength(2));
  final faint = abilities.singleWhere((a) => a.data.type == AgentType.chamber);
  expect(faint.rangeOpacityPercent, 25);
  expect(faint.visualState.showRangeFill, isFalse);
  final haunt = abilities.singleWhere((a) => a.data.type == AgentType.fade);
  expect(haunt.rangeOpacityPercent, isNull);
}

Widget _harness(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: ShadApp(home: Scaffold(body: child)),
    );

/// [placed] drawn alone, as page transitions, screenshots and video draw it.
Widget _preview(PlacedAbility placed) => PlacedWidgetPreview.build(
      placed,
      1,
      agentSize: Settings.agentSize,
      abilitySize: Settings.abilitySize,
    );

/// How strongly the layers of the picture on screen are drawn, icon aside.
Set<double> _layerOpacities(WidgetTester tester) => {
      for (final layer in tester.widgetList<Opacity>(find.byType(Opacity)))
        if (layer.opacity > 0) layer.opacity,
      for (final cone
          in tester.widgetList<ViewConeWidget>(find.byType(ViewConeWidget)))
        cone.opacity,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerIcarusAdapters(Hive);
    appProviderContainer = ProviderContainer();
  });
  tearDownAll(() => appProviderContainer.dispose());
  setUp(() => CoordinateSystem(playAreaSize: const Size(1920, 1080)));

  group('saved with the ability', () {
    test('through JSON, Hive and every kind of copy', () {
      final item = _placed('a', percent: 25)..caption = 'Second TP';
      final registry = _registry();
      final json = jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>;

      expect(json['rangeOpacityPercent'], 25);
      for (final copy in [
        PlacedAbility.fromJson(json),
        _across(registry, registry, item),
        item.copyWith(id: 'b'),
        clonePlacedAbility(item),
        item.deepCopy<PlacedAbility>(),
      ]) {
        expect(copy.rangeOpacityPercent, 25);
        expect(copy.caption, 'Second TP');
      }
    });

    test('beside a wall in Hive', () {
      final registry = _registry();
      const wall = [Offset(40, -30)];
      final opened = _across(
        registry,
        registry,
        _placed('a',
            data: _info(AgentType.harbor, 1), wallPath: wall, percent: 50),
      );
      expect(opened.wallPath, wall);
      expect(opened.rangeOpacityPercent, 50);
    });

    test('a library reload and a real .ica keep it', () async {
      final directory = await Directory.systemTemp.createTemp('icarus-faint-');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
          _pathProvider, (_) async => directory.path);
      addTearDown(
          () => messenger.setMockMethodCallHandler(_pathProvider, null));
      Hive.init(directory.path);
      final container = ProviderContainer(
        overrides: [authProvider.overrideWith(_SignedOut.new)],
      );
      addTearDown(() async {
        container.dispose();
        await closeStoreLibraries();
        await Hive.close();
        await directory.delete(recursive: true);
      });
      await Hive.openBox<MapThemeProfile>(HiveBoxNames.mapThemeProfilesBox);
      await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      await Hive.openBox<bool>(HiveBoxNames.favoriteAgentsBox);
      await useStoreLibrary();
      const box = storedStrategies;
      await MapThemeProfilesProvider.bootstrap();
      await box.put('opacity-strategy', _strategy());
      await reloadStoreLibrary();
      _expectStrengths(box.get('opacity-strategy')!);

      final service = StrategyImportExportService(container);
      final exported = await service.zipStrategy(
        id: 'opacity-strategy',
        saveDir: directory,
      );
      final result = await service.loadFromFileDrop([XFile(exported)]);

      expect(result.issues, isEmpty);
      expect(result.strategiesImported, 1);
      expect(box.length, 2);
      box.values.forEach(_expectStrengths);
    });
  });

  group('an ability nobody has faded', () {
    test('is written as it always was, byte for byte', () {
      expect(
          _placed('a').toJson().containsKey('rangeOpacityPercent'), isFalse);
      expect(
        _bytes(_registry(), _placed('a')),
        _bytes(_desktop463Registry(), _placed('a')),
      );
    });

    test('saved by an older build, opens at full strength', () {
      final opened =
          _across(_desktop463Registry(), _registry(), _placed('a'));
      expect(opened.rangeOpacityPercent, isNull);
      expect(opened.rangeOpacity, 1);
      expect(PlacedAbility.fromJson(_placed('a').toJson()).rangeOpacity, 1);
    });
  });

  test('an older build opens a faded ability whole', () {
    final opened = _across(
      _registry(),
      _desktop463Registry(),
      _placed('a', percent: 25, visualState: _fillOff),
    );
    expect(opened.id, 'a');
    expect(opened.position, const Offset(300, 200));
    expect(opened.visualState.showRangeFill, isFalse);
  });

  test('a fade merges in the cloud as its own field, apart from a move', () {
    Map<String, Object?> payload(PlacedAbility item) => {
          'kind': 'ability',
          'payloadVersion': 1,
          'data': jsonDecode(jsonEncode(item.toJson())),
        };
    final full = _placed('a');
    final faint = _placed('a', percent: 25);

    expect(elementMergeFields(payload(full), payload(faint)),
        ['rangeOpacityPercent']);
    expect(
      elementMergeFields(
        payload(faint),
        payload(faint.copyWith(position: const Offset(9, 9))),
      ),
      ['position'],
    );
  });

  group('setting it', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer(overrides: [
        actionProvider.overrideWith(_TestActionProvider.new),
      ]);
      addTearDown(container.dispose);
      container.read(abilityProvider.notifier).fromHive([_placed('a')]);
    });

    PlacedAbility item() => container.read(abilityProvider).single;
    AbilityProvider abilities() => container.read(abilityProvider.notifier);

    test('is one undo step, and undoing the first writes full strength', () {
      abilities().setRangeOpacity('a', 25);
      expect(item().rangeOpacityPercent, 25);
      expect(container.read(actionProvider), hasLength(1));

      container.read(actionProvider.notifier).undoAction();
      // Not left out: the server keeps a field a write leaves out.
      expect(item().toJson()['rangeOpacityPercent'], 100);

      container.read(actionProvider.notifier).redoAction();
      expect(item().rangeOpacityPercent, 25);
    });

    test('picking the strength it has is no edit', () {
      abilities().setRangeOpacity('a', 100);
      expect(container.read(actionProvider), isEmpty);
      expect(item().rangeOpacityPercent, isNull);
    });

    test('hiding a part and showing it again leaves the strength', () {
      abilities().setRangeOpacity('a', 50);
      abilities().updateVisualState(0, _fillOff);
      expect(item().rangeOpacityPercent, 50);
      abilities().updateVisualState(0, const AbilityVisualState());
      expect(item().rangeOpacityPercent, 50);
      container.read(actionProvider.notifier).undoAction();
      expect(item().rangeOpacityPercent, 50);
    });
  });

  group('drawn', () {
    testWidgets('every ability with a range fades it, and never its icon',
        (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      for (final agent in AgentData.agents.values) {
        for (final info in agent.abilities) {
          if (!hasAbilityRange(info) || info.abilityData is GuidedWallAbility) {
            continue;
          }
          final reason = '${agent.name} ${info.name}';
          for (final (percent, strength) in [(null, 1.0), (25, 0.25)]) {
            await tester.pumpWidget(_harness(
              container,
              Center(child: _preview(_placed('a', data: info, percent: percent))),
            ));
            expect(_layerOpacities(tester), {strength}, reason: reason);
          }
          expect(
            find.ancestor(
              of: find.byType(AbilityWidget),
              matching: find.byWidgetPredicate(
                  (widget) => widget is Opacity && widget.opacity < 1),
            ),
            findsNothing,
            reason: reason,
          );
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets("a replay's faint ranges get no stronger", (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(_harness(
        container,
        Center(
          child: AbilityRangeOpacity(
            opacity: 0.3,
            child: _preview(_placed('a')),
          ),
        ),
      ));
      expect(_layerOpacities(tester), {0.3});
    });

    test("a wall fades as one picture, its team edge not showing through",
        () async {
      Future<Color> middle(double strength) async {
        final recorder = ui.PictureRecorder();
        WallPainter(
          line: const [Offset(5, 20), Offset(35, 20)],
          team: const Color(0xFFFF0000),
          width: 8,
          edge: 3,
          strength: strength,
        ).paint(Canvas(recorder), const Size(40, 40));
        final image = await recorder.endRecording().toImage(40, 40);
        final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba))!;
        final at = (20 * 40 + 20) * 4;
        return Color.fromARGB(data.getUint8(at + 3), data.getUint8(at),
            data.getUint8(at + 1), data.getUint8(at + 2));
      }

      final full = await middle(1);
      final faint = await middle(0.25);
      expect(faint.a, closeTo(full.a * 0.25, 0.02));
      expect(faint.r, closeTo(full.r, 0.03));
      expect(faint.g, closeTo(full.g, 0.03));
      expect(faint.b, closeTo(full.b, 0.03));
    });

    test('a page change fades between two strengths', () {
      final from = _placed('a');
      final to = _placed('a', percent: 50);
      expect(PageTransitionEntry.visualsDiffer(from, to), isTrue);
      expect(
        PageTransitionEntry.visualsDiffer(from, _placed('a', percent: 100)),
        isFalse,
      );
      final entry = PageTransitionEntry.move(from: from, to: to);
      expect((entry.shownAt(0) as PlacedAbility).rangeOpacity, 1);
      expect((entry.shownAt(0.5) as PlacedAbility).rangeOpacity, 0.75);
      expect((entry.shownAt(1) as PlacedAbility).rangeOpacity, 0.5);
    });
  });

  group('in the right-click menu', () {
    Future<ProviderContainer> open(
      WidgetTester tester,
      PlacedAbility ability,
    ) async {
      final container = ProviderContainer(overrides: [
        actionProvider.overrideWith(_TestActionProvider.new),
        mapProvider.overrideWith(_FixedMapProvider.new),
      ]);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      });
      container.read(abilityProvider.notifier).fromHive([ability]);
      await tester.pumpWidget(_harness(
        container,
        Consumer(builder: (context, ref, _) {
          final placed = ref.watch(abilityProvider).single;
          return Stack(children: [
            PlacedAbilityWidget(
              ability: placed,
              onDragEnd: (_, __) {},
              id: placed.id,
              data: placed,
              rotation: placed.rotation,
              length: placed.length,
            ),
          ]);
        }),
      ));
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getCenter(find.byType(MouseWatch).first),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> openOpacity(WidgetTester tester) async {
      await tester.sendEventToBinding(PointerHoverEvent(
        position: tester.getCenter(find.text('Opacity')),
      ));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    List<String> percents(WidgetTester tester, {required bool ticked}) => [
          for (final item in tester.widgetList<ShadContextMenuItem>(
              find.byType(ShadContextMenuItem)))
            if (item.child case Text(:final data?)
                when data.endsWith('%') &&
                    (!ticked || item.trailing is MenuStateIcon))
              data,
        ];

    testWidgets('four strengths, the current one ticked, and one picks',
        (tester) async {
      final container = await open(tester, _placed('a'));
      await openOpacity(tester);
      expect(percents(tester, ticked: false), ['25%', '50%', '75%', '100%']);
      expect(percents(tester, ticked: true), ['100%']);

      await tester.tap(find.text('25%'));
      await tester.pumpAndSettle();
      expect(container.read(abilityProvider).single.rangeOpacityPercent, 25);
    });

    for (final (name, ability, offered) in [
      ('a smoke', _placed('a', data: _info(AgentType.omen, 2)), true),
      (
        'a turret whose cone shows',
        _placed('a', data: _info(AgentType.killjoy, 2)),
        true
      ),
      ('an icon with no range', _placed('a', data: _info(AgentType.jett, 1)),
          false),
      (
        'a range with every part hidden',
        _placed('a',
            visualState: const AbilityVisualState(
              showRangeFill: false,
              showRangeOutline: false,
            )),
        false
      ),
      (
        'a High Tide without its wall',
        _placed('a', data: _info(AgentType.harbor, 1)),
        false
      ),
    ]) {
      testWidgets('$name ${offered ? 'offers' : 'does not offer'} it',
          (tester) async {
        await open(tester, ability);
        expect(find.text('Delete'), findsOneWidget);
        expect(find.text('Opacity'), offered ? findsOneWidget : findsNothing);
      });
    }
  });

  group('the Ability look exceptions', () {
    AppPreferences preferences(AbilityInfo info, AbilityLookException look) =>
        AppPreferences(
          defaultThemeProfileIdForNewStrategies: 'profile',
          abilityLookHiddenParts: [AbilityLookPart.rangeFill.name],
          abilityLookExceptions: {abilityLookKey(info): look.name},
        );

    test('start a new ability at a strength, showing all of it', () {
      final rendezvous = _info(AgentType.chamber, 2);
      final saved = preferences(rendezvous, AbilityLookException.opacity25);
      expect(
        placedAbilityRangeOpacity(rendezvous, saved, isLanding: false),
        25,
      );
      expect(
        placedAbilityLook(rendezvous, saved, isLanding: false).toJson(),
        const AbilityVisualState().toJson(),
      );
    });

    test('leave every other ability and full strength unwritten', () {
      final rendezvous = _info(AgentType.chamber, 2);
      final haunt = _info(AgentType.fade, 2);
      for (final (info, look) in [
        (haunt, AbilityLookException.opacity25),
        (rendezvous, AbilityLookException.full),
        (rendezvous, AbilityLookException.iconOnly),
      ]) {
        expect(
          placedAbilityRangeOpacity(info, preferences(rendezvous, look),
              isLanding: false),
          isNull,
        );
      }
    });

    // Builds already shipped rewrite a lineup whole and would erase it.
    test('never put a strength on a lineup landing', () {
      final rendezvous = _info(AgentType.chamber, 2);
      expect(
        placedAbilityRangeOpacity(
          rendezvous,
          preferences(rendezvous, AbilityLookException.opacity25),
          isLanding: true,
        ),
        isNull,
      );
    });

    test('offer icon only just where there are parts to hide', () {
      expect(abilityLookExceptionsOf(_info(AgentType.omen, 2)),
          isNot(contains(AbilityLookException.iconOnly)));
      expect(abilityLookExceptionsOf(_info(AgentType.chamber, 2)),
          AbilityLookException.values);
    });
  });
}

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');
