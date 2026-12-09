import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/utility_provider.dart';

final pageUsesSightlinesProvider = Provider<bool>((ref) {
  final placingConeOrZone = ref.watch(
    interactionStateProvider.select(
      (state) =>
          state == InteractionState.visionCone ||
          state == InteractionState.customShapes,
    ),
  );
  final agentCone = ref.watch(
    agentProvider.select(
      (agents) => agents.any((agent) => agent is PlacedViewConeAgent),
    ),
  );
  final utilityConeOrZone = ref.watch(
    utilityProvider.select(
      (utilities) => utilities.any(
        (utility) => utility.isZone || UtilityData.isViewCone(utility.type),
      ),
    ),
  );
  final abilityCone = ref.watch(
    abilityProvider.select(
      (abilities) => abilities.any(
        (ability) =>
            ability.visualState.showVisionCone &&
            AbilityVisionConeSpec.forAbility(ability.data) != null,
      ),
    ),
  );
  return placingConeOrZone || agentCone || utilityConeOrZone || abilityCone;
});
