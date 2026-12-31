import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_range_fill.dart';

enum AbilityLookPart {
  rangeOutline,
  rangeFill,
  innerOutline,
  innerFill,
  visionCone;

  bool isShownIn(AbilityVisualState state) => switch (this) {
        rangeOutline => state.showRangeOutline,
        rangeFill => state.showRangeFill,
        innerOutline => state.showInnerOutline,
        innerFill => state.showInnerFill,
        visionCone => state.showVisionCone,
      };

  AbilityVisualState withShown(AbilityVisualState state, bool shown) =>
      switch (this) {
        rangeOutline => state.copyWith(showRangeOutline: shown),
        rangeFill => state.copyWith(showRangeFill: shown),
        innerOutline => state.copyWith(showInnerOutline: shown),
        innerFill => state.copyWith(showInnerFill: shown),
        visionCone => state.copyWith(showVisionCone: shown),
      };
}

enum AbilityLookException { iconOnly, full }

bool supportsAbilityInactiveState(Ability? ability) {
  return switch (ability) {
    ImageAbility() => ability.supportsInactiveState,
    SquareAbility() => ability.supportsInactiveState,
    _ => false,
  };
}

List<AbilityLookPart> abilityLookParts(
  AbilityInfo info, {
  required bool isLanding,
}) {
  final ability = info.abilityData;
  return [
    ..._shapeParts(ability),
    if (!isLanding && AbilityVisionConeSpec.forAbility(info) != null)
      AbilityLookPart.visionCone,
  ];
}

List<AbilityLookPart> _shapeParts(Ability? ability) {
  if (supportsAbilityInactiveState(ability)) return const [];
  return switch (ability) {
    CircleAbility(hasInnerRange: true) ||
    SectorCircleAbility(hasInnerRange: true) =>
      const [
        AbilityLookPart.rangeOutline,
        AbilityLookPart.innerOutline,
        AbilityLookPart.innerFill,
      ],
    CircleAbility() => [
        AbilityLookPart.rangeOutline,
        if (hasVisibleAbilityRangeFill(
          rangeOutlineColor: ability.rangeOutlineColor,
          rangeFillColor: ability.rangeFillColor,
          opacity: ability.opacity,
        ))
          AbilityLookPart.rangeFill,
      ],
    SectorCircleAbility() => [
        AbilityLookPart.rangeOutline,
        if (hasVisibleAbilityRangeFill(
          rangeOutlineColor: ability.rangeOutlineColor,
          rangeFillColor: ability.rangeFillColor,
          opacity: ability.opacity,
        ))
          AbilityLookPart.rangeFill,
      ],
    DeadlockBarrierMeshAbility() => const [],
    SquareAbility() || CenterSquareAbility() => const [
        AbilityLookPart.rangeFill
      ],
    _ => const [],
  };
}

List<AbilityLookPart> defaultableAbilityLookParts(
  AbilityInfo info, {
  required bool isLanding,
}) =>
    blocksSight(info) ? const [] : abilityLookParts(info, isLanding: isLanding);

/// Whether [info] draws anything but its icon, so strength means something.
bool hasAbilityRange(AbilityInfo info) => switch (info.abilityData) {
      GuidedWallAbility() => true,
      BaseAbility() => AbilityVisionConeSpec.forAbility(info) != null,
      RotatableImageAbility() || null => false,
      _ => true,
    };

/// Whether [placed] shows any of its range now.
bool showsAbilityRange(PlacedAbility placed) {
  final state = placed.visualState;
  final info = placed.data;
  return switch (info.abilityData) {
    _ when !hasAbilityRange(info) => false,
    GuidedWallAbility() => placed.wallPath?.isNotEmpty ?? false,
    ImageAbility() => true,
    final ability when supportsAbilityInactiveState(ability) => true,
    DeadlockBarrierMeshAbility() => state.showRangeFill,
    _ => abilityLookParts(info, isLanding: false)
        .any((part) => part.isShownIn(state)),
  };
}

String abilityLookKey(AbilityInfo info) => '${info.type.name}/${info.index}';

Set<AbilityLookPart> hiddenAbilityLookParts(AppPreferences preferences) => {
      for (final name in preferences.abilityLookHiddenParts)
        if (AbilityLookPart.values.asNameMap()[name] case final part?) part,
    };

AbilityLookException? abilityLookExceptionFor(
  AppPreferences preferences,
  AbilityInfo info,
) =>
    AbilityLookException.values
        .asNameMap()[preferences.abilityLookExceptions[abilityLookKey(info)]];

AbilityVisualState placedAbilityLook(
  AbilityInfo info,
  AppPreferences preferences, {
  required bool isLanding,
}) {
  final hidden = switch (abilityLookExceptionFor(preferences, info)) {
    AbilityLookException.iconOnly => AbilityLookPart.values.toSet(),
    AbilityLookException.full => const <AbilityLookPart>{},
    null => hiddenAbilityLookParts(preferences),
  };
  var state = const AbilityVisualState();
  for (final part in defaultableAbilityLookParts(info, isLanding: isLanding)) {
    if (hidden.contains(part)) state = part.withShown(state, false);
  }
  return state;
}
