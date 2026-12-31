import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/hive/hive_adapters.dart';
import 'package:icarus/hive/hive_registration.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';

class _PreAbilityLookAdapter extends TypeAdapter<AppPreferences> {
  @override
  final typeId = 28;

  @override
  AppPreferences read(BinaryReader reader) => throw UnimplementedError();

  @override
  void write(BinaryWriter writer, AppPreferences obj) {
    writer
      ..writeByte(2)
      ..writeByte(0)
      ..write(obj.defaultThemeProfileIdForNewStrategies)
      ..writeByte(28)
      ..write(obj.languageCode);
  }
}

AbilityInfo _ability(AgentType agent, int index) =>
    AgentData.agents[agent]!.abilities[index];

AppPreferences _preferences({
  Set<AbilityLookPart> hidden = const {},
  Map<String, String> exceptions = const {},
}) =>
    AppPreferences(
      defaultThemeProfileIdForNewStrategies: 'profile',
      abilityLookHiddenParts: [for (final part in hidden) part.name],
      abilityLookExceptions: exceptions,
    );

final _iconsOnly = _preferences(hidden: AbilityLookPart.values.toSet());

void main() {
  group('preferences saved before the setting', () {
    late Directory tempDir;

    setUpAll(() => registerIcarusAdapters(Hive));

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('icarus-ability-look-');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      Hive.registerAdapter(AppPreferencesAdapter(), override: true);
      await tempDir.delete(recursive: true);
    });

    test('place abilities with every part shown, as they always did', () async {
      Hive.registerAdapter(_PreAbilityLookAdapter(), override: true);
      var box =
          await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      await box.put(
        MapThemeProfilesProvider.appPreferencesSingletonKey,
        AppPreferences(
          defaultThemeProfileIdForNewStrategies: 'old-profile',
          languageCode: 'ja',
        ),
      );
      await box.close();
      Hive.registerAdapter(AppPreferencesAdapter(), override: true);

      box = await Hive.openBox<AppPreferences>(HiveBoxNames.appPreferencesBox);
      final read =
          box.get(MapThemeProfilesProvider.appPreferencesSingletonKey)!;
      expect(read.languageCode, 'ja');
      expect(read.abilityLookHiddenParts, isEmpty);
      expect(read.abilityLookExceptions, isEmpty);
      expect(read.abilityLookRangeOpacityPercent, 100);
      for (final agent in AgentData.agents.values) {
        for (final info in agent.abilities) {
          final look = placedAbilityLook(info, read, isLanding: false);
          expect(look.toJson(), const AbilityVisualState().toJson(),
              reason: '${agent.name} ${info.name}');
          expect(
              placedAbilityRangeOpacity(info, read, isLanding: false), isNull,
              reason: '${agent.name} ${info.name}');
        }
      }
    });
  });

  test('icons only takes Haunt down to its icon', () {
    final look = placedAbilityLook(
      _ability(AgentType.fade, 2),
      _iconsOnly,
      isLanding: false,
    );
    expect(look.showRangeOutline, isFalse);
    expect(look.showRangeFill, isFalse);
  });

  test('icons only never places an ability inactive', () {
    for (final agent in AgentData.agents.values) {
      for (final info in agent.abilities) {
        if (!supportsAbilityInactiveState(info.abilityData)) continue;
        final look = placedAbilityLook(info, _iconsOnly, isLanding: false);
        expect(look.showRangeFill, isTrue,
            reason: '${agent.name} ${info.name} would be placed inactive');
      }
    }
  });

  test('icons only leaves smokes and walls that block sight whole', () {
    for (final agent in AgentData.agents.values) {
      for (final info in agent.abilities) {
        if (!blocksSight(info)) continue;
        expect(
          placedAbilityLook(info, _iconsOnly, isLanding: false).toJson(),
          const AbilityVisualState().toJson(),
          reason: '${agent.name} ${info.name} would stop blocking sight',
        );
      }
    }
  });

  test("Alarmbot's outer fill, which has no menu item, stays on", () {
    final look = placedAbilityLook(
      _ability(AgentType.killjoy, 1),
      _iconsOnly,
      isLanding: false,
    );
    expect(look.showRangeOutline, isFalse);
    expect(look.showInnerOutline, isFalse);
    expect(look.showInnerFill, isFalse);
    expect(look.showRangeFill, isTrue);
  });

  test('a lineup landing keeps its vision cone, which its menu cannot show',
      () {
    final turret = _ability(AgentType.killjoy, 2);
    expect(
      placedAbilityLook(turret, _iconsOnly, isLanding: false).showVisionCone,
      isFalse,
    );
    expect(
      placedAbilityLook(turret, _iconsOnly, isLanding: true).showVisionCone,
      isTrue,
    );
  });

  test('an exception wins over the look above, both ways', () {
    final haunt = _ability(AgentType.fade, 2);
    final seize = _ability(AgentType.fade, 1);
    final full = _preferences(exceptions: {
      abilityLookKey(haunt): AbilityLookException.iconOnly.name,
    });
    expect(placedAbilityLook(haunt, full, isLanding: false).showRangeOutline,
        isFalse);
    expect(placedAbilityLook(seize, full, isLanding: false).showRangeOutline,
        isTrue);

    final iconsOnly = _preferences(
      hidden: AbilityLookPart.values.toSet(),
      exceptions: {abilityLookKey(haunt): AbilityLookException.full.name},
    );
    expect(
        placedAbilityLook(haunt, iconsOnly, isLanding: false).showRangeOutline,
        isTrue);
    expect(
        placedAbilityLook(seize, iconsOnly, isLanding: false).showRangeOutline,
        isFalse);
  });

  test('a part or exception a later build wrote is ignored, not misread', () {
    final haunt = _ability(AgentType.fade, 2);
    final preferences = _preferences(exceptions: {
      abilityLookKey(haunt): 'somethingNew',
    }).copyWith(abilityLookHiddenParts: ['rangeOutline', 'somethingNew']);
    final look = placedAbilityLook(haunt, preferences, isLanding: false);
    expect(look.showRangeOutline, isFalse);
    expect(look.showRangeFill, isTrue);
  });
}
