import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_range_opacity.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/dialogs/create_lineup_dialog.dart';
import 'package:icarus/widgets/dialogs/lineup_panel_dialog.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_wall.dart';
import 'package:icarus/widgets/draggable_widgets/adjacent_page_copy_menu.dart';
import 'package:icarus/widgets/draggable_widgets/caption_menu.dart';
import 'package:icarus/widgets/draggable_widgets/item_menu.dart';
import 'package:icarus/widgets/draggable_widgets/opacity_menu_items.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Context menu for a placed ability. With [landingId] the ability is a
/// lineup landing spot and gets the lineup actions.
List<Widget> buildAbilityContextMenuItems(
  WidgetRef ref,
  PlacedAbility ability, {
  String? landingId,
  required BuildContext context,
}) {
  final looks = _buildVisibilityItems(ref, ability, landingId: landingId);
  if (landingId != null) {
    return _buildLandingMenu(ref, landingId, looks: looks, context: context);
  }
  return itemMenu(
    add: buildCaptionMenuItems(context, ref, ability.id),
    edit: [
      ..._buildWallItems(ref, ability),
      ...looks,
      if (showsAbilityRange(ability)) _buildOpacityItem(ref, ability),
    ],
    copy: buildAdjacentPageCopyMenuItems(ref, ability.id),
    delete: [buildDeletePlacedMenuItem(ref, ability.id)],
  );
}

ShadContextMenuItem _buildOpacityItem(WidgetRef ref, PlacedAbility ability) {
  final l10n = ref.read(l10nProvider);
  return ShadContextMenuItem(
    leading: const Icon(LucideIcons.droplet, size: 16),
    trailing: submenuArrow,
    items: [
      OpacityMenuItems(
        steps: abilityRangeOpacitySteps,
        current: ability.rangeOpacityPercent ?? 100,
        onPicked: (percent) => ref
            .read(abilityProvider.notifier)
            .setRangeOpacity(ability.id, percent),
      ),
    ],
    child: Text(l10n.shapeToolsOpacityMenu),
  );
}

/// "Draw wall" on a guided wall that has none, "Remove wall" on one that has.
List<ShadContextMenuItem> _buildWallItems(WidgetRef ref, PlacedAbility ability) {
  final data = ability.data.abilityData;
  if (data is! GuidedWallAbility) return const [];
  final hasWall = ability.wallPath?.isNotEmpty ?? false;
  final l10n = ref.read(l10nProvider);
  return [
    ShadContextMenuItem(
      leading: menuIconSpace,
      child:
          Text(hasWall ? l10n.abilityMenuRemoveWall : l10n.abilityMenuDrawWall),
      onPressed: () {
        final map = ref.read(mapProvider);
        ref.read(abilityProvider.notifier).setWallPath(
              ability.id,
              hasWall
                  ? const []
                  : defaultWallPath(
                      data,
                      mapScale: Maps.mapScale[map.currentMap] ?? 1,
                      isAttack: map.isAttack,
                    )!,
            );
      },
    ),
  ];
}

/// Lineup actions for a landing spot: add another lineup into it from a new
/// throw spot, edit its media, placement or [looks], delete.
List<Widget> _buildLandingMenu(
  WidgetRef ref,
  String landingId, {
  required List<Widget> looks,
  required BuildContext context,
}) {
  final state = ref.read(lineUpProvider);
  final links = state.linksToLanding(landingId);
  final landing = state.landingById(landingId);
  final l10n = ref.read(l10nProvider);

  return itemMenu(
    add: [
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.plus, size: 16),
        child: Text(l10n.abilityMenuAddLineupHere),
        onPressed: () {
          if (landing == null) return;
          if (!ensureFeatureAvailable(ref, PlatformFeature.addLineups)) return;
          ref
              .read(abilityBarProvider.notifier)
              .updateData(AgentData.agents[landing.ability.data.type]!);
          ref.read(lineUpProvider.notifier).startToLanding(landingId);
          ref
              .read(interactionStateProvider.notifier)
              .update(InteractionState.lineUpPlacing);
        },
      ),
      if (links.length > 1)
        ShadContextMenuItem(
          leading: menuIconSpace,
          child: Text(l10n.abilityMenuShowLineups),
          onPressed: () => showLineUpPanel(context, landingId: landingId),
        ),
    ],
    edit: [
      if (links.length == 1)
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.image, size: 16),
          child: Text(l10n.abilityMenuEditMedia),
          onPressed: () => showDialog(
            context: context,
            builder: (context) => CreateLineupDialog(linkId: links.single.id),
          ),
        ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.move, size: 16),
        child: Text(l10n.abilityMenuEditPlacement),
        onPressed: () {
          if (links.isEmpty) return;
          ref
              .read(interactionStateProvider.notifier)
              .editLineUpPlacement(links.first.id);
        },
      ),
      ...looks,
    ],
    copy: buildLineUpAdjacentPageCopyMenuItems(ref, {
      for (final link in links) link.id,
    }),
    delete: [
      buildDeleteMenuItem(
        label: deleteLineUpEndLabel(l10n, links.length),
        onPressed: () =>
            ref.read(lineUpProvider.notifier).deleteLanding(landingId),
      ),
    ],
  );
}

/// What Delete says on a throw or landing spot with [lineUps] lineups, which
/// all go with it.
String deleteLineUpEndLabel(AppLocalizations l10n, int lineUps) =>
    lineUps > 1 ? l10n.abilityMenuDeleteSpot : l10n.abilityMenuDeleteLineup;

List<ShadContextMenuItem> _buildVisibilityItems(
  WidgetRef ref,
  PlacedAbility ability, {
  String? landingId,
}) {
  final l10n = ref.read(l10nProvider);
  final controls = _buildVisibilityControls(
    l10n,
    ability.data,
    ability.visualState,
    isLanding: landingId != null,
  );
  return controls
      .map(
        (control) => _buildToggleItem(
          label: control.label,
          isEnabled: control.isEnabled,
          onPressed: () => _updateVisualState(
            ref,
            ability,
            control.toggle(ability.visualState),
            landingId: landingId,
          ),
        ),
      )
      .toList();
}

List<_AbilityVisibilityControl> _buildVisibilityControls(
  AppLocalizations l10n,
  AbilityInfo info,
  AbilityVisualState visualState, {
  required bool isLanding,
}) {
  final abilityData = info.abilityData;
  if (supportsAbilityInactiveState(abilityData)) {
    return [
      _AbilityVisibilityControl(
        label: l10n.abilityMenuActive,
        isEnabled: visualState.showRangeFill,
        toggle: (state) => state.copyWith(
          showRangeFill: !state.showRangeFill,
        ),
      ),
    ];
  }

  if (abilityData is DeadlockBarrierMeshAbility) {
    return [
      _AbilityVisibilityControl(
        label: l10n.abilityMenuMesh,
        isEnabled: visualState.showRangeFill,
        toggle: (state) => state.copyWith(
          showRangeFill: !state.showRangeFill,
        ),
      ),
    ];
  }

  final isArea =
      abilityData is SquareAbility || abilityData is CenterSquareAbility;
  return [
    for (final part in abilityLookParts(info, isLanding: isLanding))
      _AbilityVisibilityControl(
        label: switch (part) {
          AbilityLookPart.rangeOutline => l10n.abilityMenuRangeOutline,
          AbilityLookPart.rangeFill =>
            isArea ? l10n.abilityMenuRange : l10n.abilityMenuRangeFill,
          AbilityLookPart.innerOutline => l10n.abilityMenuInnerOutline,
          AbilityLookPart.innerFill => l10n.abilityMenuInnerFill,
          AbilityLookPart.visionCone => l10n.abilityMenuVisionCone,
        },
        isEnabled: part.isShownIn(visualState),
        toggle: (state) => part.withShown(state, !part.isShownIn(state)),
      ),
  ];
}

ShadContextMenuItem _buildToggleItem({
  required String label,
  required bool isEnabled,
  required VoidCallback onPressed,
}) {
  return ShadContextMenuItem(
    onPressed: onPressed,
    leading: MenuStateIcon(
      isEnabled ? LucideIcons.squareCheck : LucideIcons.square,
    ),
    // The box glyph is the only sign of the state; this says it to a screen
    // reader. It merges into the item's node.
    child: Semantics(checked: isEnabled, child: Text(label)),
  );
}

void _updateVisualState(
  WidgetRef ref,
  PlacedAbility ability,
  AbilityVisualState visualState, {
  String? landingId,
}) {
  if (landingId != null) {
    ref.read(lineUpProvider.notifier).updateLandingAbilityVisualState(
          landingId: landingId,
          visualState: visualState,
        );
    return;
  }

  final abilities = ref.read(abilityProvider);
  final index = PlacedWidget.getIndexByID(ability.id, abilities);
  if (index < 0) {
    return;
  }

  ref.read(abilityProvider.notifier).updateVisualState(index, visualState);
}

class _AbilityVisibilityControl {
  const _AbilityVisibilityControl({
    required this.label,
    required this.isEnabled,
    required this.toggle,
  });

  final String label;
  final bool isEnabled;
  final AbilityVisualState Function(AbilityVisualState state) toggle;
}
