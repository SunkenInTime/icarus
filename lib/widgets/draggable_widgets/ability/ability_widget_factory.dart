import 'package:flutter/widgets.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_range_opacity.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_range_opacity.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/center_square_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/custom_circle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/custom_square_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/deadlock_barrier_mesh_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/resizable_square_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/rotatable_image_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/sector_circle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/simple_image_ability_widget.dart';
import 'package:icarus/widgets/context_menu_region.dart';

extension AbilityWidgetCreation on Ability {
  /// [rangeOpacityPercent] is the placement's own strength
  /// ([PlacedAbility.rangeOpacityPercent]).
  Widget createWidget({
    String? id,
    required bool isAlly,
    required double mapScale,
    double? rotation,
    double? length,
    List<double>? armLengthsMeters,
    AbilityVisualState? visualState,
    int? rangeOpacityPercent,
    String? landingId,
    bool watchMouse = true,
    ContextMenuItemsBuilder? contextMenuItems,
    double? forcedAbilitySize,
  }) =>
      ScaledAbilityRangeOpacity(
        opacity: abilityRangeStrength(rangeOpacityPercent),
        child: _artwork(
          id: id,
          isAlly: isAlly,
          mapScale: mapScale,
          rotation: rotation,
          length: length,
          armLengthsMeters: armLengthsMeters,
          visualState: visualState,
          landingId: landingId,
          watchMouse: watchMouse,
          contextMenuItems: contextMenuItems,
          forcedAbilitySize: forcedAbilitySize,
        ),
      );

  Widget _artwork({
    required String? id,
    required bool isAlly,
    required double mapScale,
    required double? rotation,
    required double? length,
    required List<double>? armLengthsMeters,
    required AbilityVisualState? visualState,
    required String? landingId,
    required bool watchMouse,
    required ContextMenuItemsBuilder? contextMenuItems,
    required double? forcedAbilitySize,
  }) =>
      switch (this) {
        final BaseAbility ability => AbilityWidget(
            isAlly: isAlly,
            iconPath: ability.iconPath,
            rotation: rotation,
            id: id,
            landingId: landingId,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final ImageAbility ability => SimpleImageAbilityWidget(
            landingId: landingId,
            imagePath: ability.imagePath,
            size: ability.size * mapScale,
            rotation: rotation,
            id: id,
            visualState: visualState,
            inactiveTraceColor: ability.inactiveTraceColor,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
          ),
        final CircleAbility ability => CustomCircleWidget(
            iconPath: ability.iconPath,
            size: ability.size * mapScale,
            boxSize: ability.storedSize * mapScale,
            rangeOutlineColor: ability.rangeOutlineColor,
            hasCenterDot: ability.hasCenterDot ?? true,
            opacity: ability.opacity,
            rangeFillColor: ability.rangeFillColor,
            innerRangeColor: ability.innerRangeColor,
            innerRangeSize: ability.innerRangeSize != null
                ? ability.innerRangeSize! * mapScale
                : null,
            id: id,
            isAlly: isAlly,
            landingId: landingId,
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final SectorCircleAbility ability => SectorCircleWidget(
            iconPath: ability.iconPath,
            size: ability.size * mapScale,
            rangeOutlineColor: ability.rangeOutlineColor,
            sweepAngleDegrees: ability.sweepAngleDegrees,
            hasCenterDot: ability.hasCenterDot,
            opacity: ability.opacity,
            rangeFillColor: ability.rangeFillColor,
            innerRangeColor: ability.innerRangeColor,
            innerRangeSize: ability.innerRangeSize != null
                ? ability.innerRangeSize! * mapScale
                : null,
            id: id,
            isAlly: isAlly,
            landingId: landingId,
            rotation: rotation,
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final ResizableSquareAbility ability => ResizableSquareWidget(
            isWall: ability.isWall,
            color: ability.color,
            width: ability.width * mapScale,
            length: ability.resolveLength(length ?? 0) * mapScale,
            maxLength: ability.height * mapScale,
            minLength: ability.minLength * mapScale,
            iconPath: ability.iconPath,
            distanceBetweenAOE: ability.distanceBetweenAOE * mapScale,
            id: id,
            isAlly: isAlly,
            hasTopborder: ability.hasTopborder,
            hasSideBorders: ability.hasSideBorders,
            isTransparent: ability.isTransparent,
            landingId: landingId,
            rotation: rotation,
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final SquareAbility ability => CustomSquareWidget(
            landingId: landingId,
            color: ability.color,
            width: ability.width * mapScale,
            height: ability.height * mapScale,
            iconPath: ability.iconPath,
            distanceBetweenAOE: ability.distanceBetweenAOE * mapScale,
            rotation: rotation,
            id: id,
            isAlly: isAlly,
            hasTopborder: ability.hasTopborder,
            hasSideBorders: ability.hasSideBorders,
            isWall: ability.isWall,
            isTransparent: ability.isTransparent,
            supportsInactiveState: ability.supportsInactiveState,
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final CenterSquareAbility ability => CenterSquareWidget(
            color: ability.color,
            width: ability.width * mapScale,
            height: ability.height * mapScale,
            iconPath: ability.iconPath,
            rotation: rotation,
            id: id,
            isAlly: isAlly,
            landingId: landingId,
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
        final RotatableImageAbility ability => RotatableImageWidget(
            landingId: landingId,
            imagePath: ability.imagePath,
            height: ability.height * mapScale,
            width: ability.width * mapScale,
            id: id,
          ),
        final DeadlockBarrierMeshAbility ability => DeadlockBarrierMeshWidget(
            landingId: landingId,
            iconPath: ability.iconPath,
            id: id,
            isAlly: isAlly,
            color: ability.color,
            mapScale: mapScale,
            armLengthsMeters:
                DeadlockBarrierMeshAbility.normalizeArmLengths(armLengthsMeters),
            visualState: visualState,
            watchMouse: watchMouse,
            contextMenuItems: contextMenuItems,
            forcedAbilitySize: forcedAbilitySize,
          ),
      };
}
