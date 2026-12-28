import 'package:flutter/material.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/view_cone/stacked_floors.dart';
import 'package:icarus/view_cone/svg_height_visibility.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/draggable_widgets/item_menu.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Whether a cone at [origin] has an elevation worth asking about: the floors
/// there overlap, or it already looks from a height someone picked, which they
/// need the menu to undo.
bool offersViewElevation(
  SvgHeightVisibility model,
  Offset origin,
  double? selectedElevationCm,
) =>
    selectedElevationCm != null || model.hasStackedFloors(origin);

ShadContextMenuItem buildSvgHeightElevationMenuItem({
  required AppLocalizations l10n,
  required SvgHeightVisibility model,
  required Offset origin,
  required double? selectedElevationCm,
  required ValueChanged<double?> onChanged,
}) {
  final support =
      model.supportForAbsoluteEyeElevation(origin, selectedElevationCm);
  final choices = model
      .supportsAt(origin)
      .where((candidate) => candidate.surfaceElevationMeters != null)
      .toList(growable: false);
  final automatic = model.automaticSupportAt(origin);
  final groundEye = model.groundEyeElevationAt(origin);
  final groundSelected =
      model.isGroundEyeElevation(origin, selectedElevationCm);
  final unmatched =
      selectedElevationCm != null && support == null && !groundSelected;
  final automaticSelected = selectedElevationCm == null || unmatched;
  final automaticSurface =
      automatic?.label ?? l10n.canvasItemViewElevationGround;
  return ShadContextMenuItem(
    leading: menuIconSpace,
    trailing: Row(spacing: 8, children: [
      Text(automaticSelected
          ? (unmatched
              ? l10n.canvasItemViewElevationAutoUnmatchedTrailing(
                  automaticSurface)
              : l10n.canvasItemViewElevationAutoTrailing(automaticSurface))
          : support?.label ?? l10n.canvasItemViewElevationGround),
      submenuArrow
    ]),
    items: [
      _elevationItem(
        label: unmatched
            ? l10n.canvasItemViewElevationAutomaticUnavailable
            : l10n.canvasItemViewElevationAutomatic(automaticSurface),
        selected: automaticSelected,
        onPressed: () => onChanged(null),
      ),
      if (groundEye != null && automatic != null)
        _elevationItem(
          label: l10n.canvasItemViewElevationGroundHeight(
              formatVisionElevation(groundEye * 100)),
          selected: groundSelected && !automaticSelected,
          onPressed: () => onChanged(groundEye * 100),
        ),
      for (final choice in choices)
        _elevationItem(
          label: l10n.canvasItemViewElevationSurfaceHeight(
              choice.label ?? choice.id,
              formatVisionElevation(choice.surfaceElevationAt(origin)! * 100 +
                  model.defaultCameraHeightMeters * 100)),
          selected: !automaticSelected && identical(choice, support),
          onPressed: () => onChanged(
            choice.surfaceElevationAt(origin)! * 100 +
                model.defaultCameraHeightMeters * 100,
          ),
        ),
    ],
    child: Text(l10n.canvasItemViewElevationMenu),
  );
}

String formatVisionElevation(double elevation) {
  final meters = elevation / 100;
  final wholeMeters = meters.roundToDouble() == meters;
  return '${meters >= 0 ? '+' : ''}'
      '${meters.toStringAsFixed(wholeMeters ? 0 : 2)} m';
}

ShadContextMenuItem _elevationItem({
  required String label,
  required bool selected,
  required VoidCallback onPressed,
}) {
  return ShadContextMenuItem(
    leading: MenuStateIcon(
      selected ? LucideIcons.circleDot : LucideIcons.circle,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}
