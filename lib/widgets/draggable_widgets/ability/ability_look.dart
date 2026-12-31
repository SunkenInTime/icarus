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

/// How one ability starts instead of the look every ability gets. The ones
/// with a strength show every part, that strong. Saved by name, and a build
/// that doesn't know a name ignores it.
enum AbilityLookException {
  iconOnly(null),
  opacity25(25),
  opacity50(50),
  opacity75(75),
  full(100);

  const AbilityLookException(this.opacityPercent);

  /// Null leaves the strength every ability gets, for when its range is
  /// shown later.
  final int? opacityPercent;
}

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

/// The looks [info] can be given as an exception.
List<AbilityLookException> abilityLookExceptionsOf(AbilityInfo info) => [
      for (final look in AbilityLookException.values)
        if (look != AbilityLookException.iconOnly ||
            defaultableAbilityLookParts(info, isLanding: false).isNotEmpty)
          look,
    ];

String abilityLookKey(AbilityInfo info) => '${info.type.name}/${info.index}';

Set<AbilityLookPart> hiddenAbilityLookParts(AppPreferences preferences) => {
      for (final name in preferences.abilityLookHiddenParts)
        if (AbilityLookPart.values.asNameMap()[name] case final part?) part,
    };

/// The strength [info] starts at when it is no exception. What blocks sight
/// stays whole, as it does when parts are hidden: a faint smoke has no icon to
/// find it by.
int _everyAbilityRangeOpacity(AbilityInfo info, AppPreferences preferences) =>
    blocksSight(info) ? 100 : preferences.abilityLookRangeOpacityPercent;

/// What [info] starts as when it is first made an exception: unlike the look
/// every ability gets, so adding it changes something.
AbilityLookException firstAbilityLookException(
  AbilityInfo info,
  AppPreferences preferences,
) {
  final parts = defaultableAbilityLookParts(info, isLanding: false);
  if (_everyAbilityRangeOpacity(info, preferences) != 100 ||
      parts.any(hiddenAbilityLookParts(preferences).contains)) {
    return AbilityLookException.full;
  }
  return parts.isEmpty
      ? AbilityLookException.opacity50
      : AbilityLookException.iconOnly;
}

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
    // A landing can't carry the strength (see [placedAbilityRangeOpacity]), so
    // it doesn't take the full range that goes with it either.
    AbilityLookException() when !isLanding => const <AbilityLookPart>{},
    _ => hiddenAbilityLookParts(preferences),
  };
  var state = const AbilityVisualState();
  for (final part in defaultableAbilityLookParts(info, isLanding: isLanding)) {
    if (hidden.contains(part)) state = part.withShown(state, false);
  }
  return state;
}

/// The strength a newly placed [info] starts at, or null for full strength,
/// which is saved as nothing. Not for a lineup's landing: builds already
/// shipped rewrite lineups whole and would erase it for everyone.
int? placedAbilityRangeOpacity(
  AbilityInfo info,
  AppPreferences preferences, {
  required bool isLanding,
}) {
  if (isLanding || !hasAbilityRange(info)) return null;
  final percent = abilityLookExceptionFor(preferences, info)?.opacityPercent ??
      _everyAbilityRangeOpacity(info, preferences);
  return percent == 100 ? null : percent;
}
