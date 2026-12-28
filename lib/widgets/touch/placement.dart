import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/team_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_wall.dart';
import 'package:uuid/uuid.dart';

sealed class TouchPlacement {
  const TouchPlacement(this.label);
  final String label;
  SelectedItem place(WidgetRef ref, Offset point);
}

class AgentPlacement extends TouchPlacement {
  const AgentPlacement(this.agent, super.label);
  final AgentData agent;

  @override
  SelectedItem place(WidgetRef ref, Offset point) {
    final id = const Uuid().v4();
    ref.read(agentProvider.notifier).addAgent(PlacedAgent(
          id: id,
          type: agent.type,
          isAlly: ref.read(teamProvider),
          position: point - CoordinateSystem.virtualToWorld(storedAgentAnchor),
        ));
    return (kind: SelectableKind.agent, id: id);
  }
}

class AbilityPlacement extends TouchPlacement {
  const AbilityPlacement(this.ability, super.label);
  final AbilityInfo ability;

  @override
  SelectedItem place(WidgetRef ref, Offset point) {
    final id = const Uuid().v4();
    final map = ref.read(mapProvider);
    final scale = Maps.mapScale[map.currentMap]!;
    final anchor =
        storedAbilityAnchor(ability: ability.abilityData!, mapScale: scale);
    ref.read(abilityProvider.notifier).addAbility(PlacedAbility(
          id: id,
          data: ability,
          position: point - CoordinateSystem.virtualToWorld(anchor),
          isAlly: ref.read(teamProvider),
          visualState: placedAbilityLook(
              ability, ref.read(appPreferencesProvider),
              isLanding: false),
          rangeOpacityPercent: placedAbilityRangeOpacity(
              ability, ref.read(appPreferencesProvider),
              isLanding: false),
          wallPath: defaultWallPath(ability.abilityData,
              mapScale: scale, isAttack: map.isAttack),
        ));
    return (kind: SelectableKind.ability, id: id);
  }
}

class UtilityPlacement extends TouchPlacement {
  const UtilityPlacement(this.type, super.label);
  final UtilityType type;

  @override
  SelectedItem place(WidgetRef ref, Offset point) {
    final scale = Maps.mapScale[ref.read(mapProvider).currentMap]!;
    final cone =
        UtilityData.isViewCone(type) ? VisionConeToolData.fromType(type) : null;
    final utility = PlacedUtility(
      id: const Uuid().v4(),
      type: type,
      position: Offset.zero,
      isAlly: !UtilityData.isRoleIcon(type) || ref.read(teamProvider),
      angle: cone?.angle ?? 0,
    )..length = cone?.length ?? 0;
    utility.position = point -
        CoordinateSystem.virtualToWorld(
          storedUtilityAnchor(utility: utility, mapScale: scale),
        );
    ref.read(utilityProvider.notifier).addUtility(utility);
    return (kind: SelectableKind.utility, id: utility.id);
  }
}

class TextPlacement extends TouchPlacement {
  const TextPlacement(super.label);

  @override
  SelectedItem place(WidgetRef ref, Offset point) {
    final text = PlacedText(
      id: const Uuid().v4(),
      position: point - const Offset(PlacedText.defaultWidth / 2, 24),
      sizeVersion: PlacedText.currentSizeVersion,
    )..text = label;
    ref.read(textProvider.notifier).addText(text);
    return (kind: SelectableKind.text, id: text.id);
  }
}
