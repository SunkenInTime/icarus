import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/deadlock_barrier_mesh_geometry.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_range_opacity.dart';
import 'package:icarus/widgets/context_menu_region.dart';

export 'package:icarus/const/deadlock_barrier_mesh_geometry.dart';

class DeadlockBarrierMeshWidget extends ConsumerWidget {
  const DeadlockBarrierMeshWidget({
    super.key,
    this.forcedAbilitySize,
    required this.iconPath,
    required this.id,
    required this.isAlly,
    required this.color,
    required this.mapScale,
    required this.armLengthsMeters,
    this.landingId,
    this.showCenterAbility = true,
    this.visualState,
    this.watchMouse = true,
    this.contextMenuItems,
  });

  final String iconPath;
  final String? id;
  final bool isAlly;
  final Color color;
  final double mapScale;
  final List<double> armLengthsMeters;
  final String? landingId;
  final bool showCenterAbility;
  final AbilityVisualState? visualState;
  final bool watchMouse;
  final ContextMenuItemsBuilder? contextMenuItems;

  final double? forcedAbilitySize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rangeOpacity = AbilityRangeOpacity.of(context);
    final coordinateSystem = CoordinateSystem.instance;
    final abilitySize =
        forcedAbilitySize ?? ref.watch(strategySettingsProvider).abilitySize;
    final normalizedArmLengths =
        normalizeDeadlockBarrierMeshArmLengths(armLengthsMeters);
    final maxExtentVirtual = deadlockBarrierMeshMaxExtent(
      mapScale: mapScale,
      abilitySize: abilitySize,
    );
    final maxExtent = coordinateSystem.scale(maxExtentVirtual);
    final center = maxExtent / 2;
    final armThickness =
        coordinateSystem.scale(deadlockBarrierMeshArmThicknessVirtual);
    final showMesh = visualState?.showRangeFill ?? true;

    return SizedBox.square(
      dimension: maxExtent,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Opacity(
            key: const ValueKey('deadlock-mesh-layer'),
            opacity: showMesh ? rangeOpacity : 0,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final arm in DeadlockBarrierMeshArm.values)
                  _BarrierArm(
                    center: center,
                    arm: arm,
                    length: coordinateSystem.scale(
                      deadlockBarrierMeshArmLengthVirtual(
                        normalizedArmLengths[arm.index],
                        mapScale,
                      ),
                    ),
                    thickness: armThickness,
                    color: color,
                  ),
              ],
            ),
          ),
          if (showCenterAbility)
            Positioned.fill(
              child: Align(
                alignment: Alignment.center,
                child: AbilityWidget(
                  forcedAbilitySize: forcedAbilitySize,
                  landingId: landingId,
                  iconPath: iconPath,
                  id: id,
                  isAlly: isAlly,
                  watchMouse: watchMouse,
                  contextMenuItems: contextMenuItems,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BarrierArm extends StatelessWidget {
  const _BarrierArm({
    required this.center,
    required this.arm,
    required this.length,
    required this.thickness,
    required this.color,
  });

  final double center;
  final DeadlockBarrierMeshArm arm;
  final double length;
  final double thickness;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final vector = arm.unitVector;
    final bodyCenter = Offset(
      center + (vector.dx * (length / 2)),
      center + (vector.dy * (length / 2)),
    );

    return Positioned(
      left: bodyCenter.dx - (length / 2),
      top: bodyCenter.dy - (thickness / 2),
      child: IgnorePointer(
        child: Transform.rotate(
          angle: arm.angle,
          alignment: Alignment.center,
          child: Container(
            width: length,
            height: thickness,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }
}
