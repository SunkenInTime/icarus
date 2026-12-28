import 'package:icarus/const/placed_classes.dart';

/// The strengths an ability's ranges can be set to, in percent of their
/// authored look.
const abilityRangeOpacitySteps = [25, 50, 75, 100];

/// What a saved [PlacedAbility.rangeOpacityPercent] draws ranges at.
double abilityRangeStrength(int? percent) =>
    ((percent ?? 100) / 100).clamp(0.0, 1.0);

extension PlacedAbilityRangeOpacity on PlacedAbility {
  double get rangeOpacity => abilityRangeStrength(rangeOpacityPercent);
}
