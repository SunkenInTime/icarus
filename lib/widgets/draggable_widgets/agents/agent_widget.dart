import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/weapons.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_weapon_menu.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_weapon_badge.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/screenshot_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/svg_height_runtime_provider.dart';
import 'package:icarus/widgets/delete_helpers.dart';
import 'package:icarus/widgets/draggable_widgets/adjacent_page_copy_menu.dart';
import 'package:icarus/widgets/draggable_widgets/caption_menu.dart';
import 'package:icarus/widgets/draggable_widgets/agents/detach_from_agent.dart';
import 'package:icarus/view_cone/page_occluders.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/sightline_report_menu.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/svg_height_view_cone.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/view_cone_elevation_menu.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/mouse_watch.dart';
import 'package:icarus/config/platform_policy.dart';
import 'package:icarus/widgets/platform_feature_toast.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

const List<double> _identityColorMatrix = <double>[
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];

const List<double> _grayscaleColorMatrix = <double>[
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];

/// Muted background colors for dead agents
const Color _mutedAllyBGColor = Color.fromARGB(255, 60, 60, 60);
const Color _mutedEnemyBGColor = Color.fromARGB(255, 70, 50, 50);

/// Muted outline colors for dead agents
const Color _mutedAllyOutlineColor = Color.fromARGB(100, 100, 100, 100);
const Color _mutedEnemyOutlineColor = Color.fromARGB(100, 120, 80, 80);
const double _agentQuickActionSize = 36;
const double _agentQuickActionGap = 4;

class AgentWidget extends ConsumerWidget {
  const AgentWidget({
    super.key,
    required this.agent,
    required this.id,
    required this.isAlly,
    this.lineUpId,
    this.state = AgentState.none,
    this.weapon = WeaponType.none,
    this.previousWeapon,
    this.weaponTransitionProgress = 1,
    this.onWeaponSelected,
    this.forcedAgentSize,
    this.deadStateProgress,
    this.isInteractive = true,
  });

  final String? lineUpId;
  final String? id;
  final bool isAlly;
  final AgentData agent;
  final AgentState state;
  final WeaponType weapon;
  final WeaponType? previousWeapon;
  final double weaponTransitionProgress;

  /// Lineup drafts supply their own editor because they are not placed agents.
  final ValueChanged<WeaponType>? onWeaponSelected;
  final double? forcedAgentSize;
  final double? deadStateProgress;
  final bool isInteractive;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinateSystem = CoordinateSystem.instance;
    final strategySettings = ref.watch(strategySettingsProvider);
    final agentSize = forcedAgentSize ?? strategySettings.agentSize;
    final useNeutralTeamColors = strategySettings.useNeutralTeamColors;
    final isScreenshot = ref.watch(screenshotProvider);
    final canInteract = isInteractive &&
        !isScreenshot &&
        (lineUpId != null || (id?.isNotEmpty ?? false));
    final mapInfo = canInteract
        ? ref.watch(
            mapProvider.select(
              (state) => (currentMap: state.currentMap, isAttack: state.isAttack),
            ),
          )
        : null;
    final mapScale =
        mapInfo == null ? 1.0 : (Maps.mapScale[mapInfo.currentMap] ?? 1.0);
    final deadProgress =
        (deadStateProgress ?? (state == AgentState.dead ? 1.0 : 0.0))
            .clamp(0.0, 1.0);
    final hasDeadStyling = deadProgress > 0;
    final hoverTarget = canInteract && lineUpId != null
        ? ref.watch(hoveredLineUpTargetProvider)
        : null;
    final isLineUpHovered =
        lineUpId != null && (hoverTarget?.matchesOrigin(lineUpId!) ?? false);

    final agentImage = RepaintBoundary(child: Image.asset(agent.iconPath));

    Color bgColor = isAlly ? Settings.allyBGColor : Settings.enemyBGColor;
    if (useNeutralTeamColors) {
      bgColor = ShadTheme.of(context).colorScheme.secondary;
    }

    final deadBgColor = isAlly ? _mutedAllyBGColor : _mutedEnemyBGColor;
    bgColor = Color.lerp(bgColor, deadBgColor, deadProgress) ?? bgColor;

    if (isLineUpHovered) {
      bgColor = Settings.tacticalVioletTheme.primary;
    }

    Color outlineColor =
        isAlly ? Settings.allyOutlineColor : Settings.enemyOutlineColor;
    if (useNeutralTeamColors) {
      outlineColor = Settings.neutralTeamShade(outlineColor);
    }

    final deadOutlineColor =
        isAlly ? _mutedAllyOutlineColor : _mutedEnemyOutlineColor;
    outlineColor = Color.lerp(outlineColor, deadOutlineColor, deadProgress) ??
        outlineColor;

    if (isLineUpHovered) {
      outlineColor = Settings.accentInk;
    }

    Widget agentDisplay = agentImage;
    if (hasDeadStyling) {
      final xOpacity = Curves.easeIn.transform(
        ((deadProgress - 0.45) / 0.55).clamp(0.0, 1.0),
      );
      agentDisplay = Stack(
        children: [
          ColorFiltered(
            colorFilter: ColorFilter.matrix(_lerpColorMatrix(deadProgress)),
            child: agentImage,
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: xOpacity,
                child: const CustomPaint(
                  painter: _DeadXOverlayPainter(),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final bool isLineUp = lineUpId != null;

    final decoration = BoxDecoration(
      color: bgColor,
      border: Border.all(
        color: outlineColor,
      ),
      borderRadius: const BorderRadius.all(
        Radius.circular(3),
      ),
    );

    final scaledSize = coordinateSystem.scale(agentSize);
    final deleteTarget = !canInteract
        ? null
        : lineUpId != null
            ? HoveredDeleteTarget.lineup(id: lineUpId!, ownerToken: Object())
            : (id?.isNotEmpty ?? false)
                ? HoveredDeleteTarget.agent(id: id!, ownerToken: Object())
                : null;
    // A draft from Create lineup has the id of the placed agent it started from
    // and is not that agent, so nothing here may look that agent up.
    final isLineUpDraft = onWeaponSelected != null;
    final placedAgentNode = canInteract &&
            !isLineUpDraft &&
            lineUpId == null &&
            (id?.isNotEmpty ?? false)
        ? ref.watch(
            agentProvider.select((agents) {
              for (final entry in agents) {
                if (entry.id == id) return entry;
              }
              return null;
            }),
          )
        : null;
    final plainAgent = placedAgentNode is PlacedAgent ? placedAgentNode : null;
    final viewConeAgent =
        placedAgentNode is PlacedViewConeAgent ? placedAgentNode : null;
    final circleAgent =
        placedAgentNode is PlacedCircleAgent ? placedAgentNode : null;
    final svgHeightMap = mapInfo?.currentMap;
    final svgHeightRuntime = viewConeAgent != null &&
            svgHeightMap != null &&
            hasSvgHeightRuntime(svgHeightMap)
        ? ref.watch(svgHeightRuntimeProvider(svgHeightMap)).asData?.value
        : null;
    List<Widget> contextMenuItems(BuildContext context) {
      final svgHeightModel = svgHeightRuntime?.model(mapInfo!.isAttack);
      final svgHeightOrigin = svgHeightModel == null
          ? null
          : SvgHeightMapTransform.forMap(svgHeightMap!).sourceFromSideWorld(
              coordinateSystem.positionForSide(
                canonicalPosition: viewConeAgent!.position +
                    coordinateSystem.virtualOffsetToWorld(
                      storedAgentAnchor,
                    ),
                reflectionOffset: Offset.zero,
                isAttack: mapInfo!.isAttack,
              ),
              isAttack: mapInfo.isAttack,
            );
      final adjacentPageCopyItems = !canInteract
          ? const <ShadContextMenuItem>[]
          : lineUpId != null
              ? buildLineUpAdjacentPageCopyMenuItems(ref, {
                  for (final link in ref
                      .read(lineUpProvider.notifier)
                      .linksFromOrigin(lineUpId!))
                    link.id,
                })
              : placedAgentNode != null
                  ? buildAdjacentPageCopyMenuItems(ref, placedAgentNode.id)
                  : const <ShadContextMenuItem>[];
      final captionItems = canInteract && placedAgentNode != null
          ? buildCaptionMenuItems(context, ref, placedAgentNode.id)
          : const <ShadContextMenuItem>[];
      final hasContextMenuItemsBelow = canInteract &&
          (lineUpId != null || isLineUpDraft || placedAgentNode != null);
      final l10n = context.l10n;
      return <ShadContextMenuItem>[
        if (canInteract)
          ShadContextMenuItem.raw(
            variant: ShadContextMenuItemVariant.primary,
            height: _agentQuickActionSize,
            closeOnTap: false,
            padding: hasContextMenuItemsBelow
                ? const EdgeInsets.only(bottom: _agentQuickActionGap)
                : EdgeInsets.zero,
            insetPadding: EdgeInsets.zero,
            backgroundColor: Colors.transparent,
            selectedBackgroundColor: Colors.transparent,
            child: _AgentAbilityContextMenuRow(
              agent: agent,
              isAlly: isAlly,
              mapScale: mapScale,
            ),
          ),
        if (canInteract && lineUpId != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.plus, size: 16),
            child: Text(l10n.agentMenuAddLineup),
            onPressed: () {
              if (!ensureFeatureAvailable(ref, PlatformFeature.addLineups)) {
                return;
              }
              final origin =
                  ref.read(lineUpProvider.notifier).originById(lineUpId!);
              if (origin == null) return;
              ref
                  .read(abilityBarProvider.notifier)
                  .updateData(AgentData.agents[origin.agent.type]!);
              ref.read(lineUpProvider.notifier).startFromOrigin(lineUpId!);
              ref
                  .read(interactionStateProvider.notifier)
                  .update(InteractionState.lineUpPlacing);
            },
          ),
        if (canInteract && lineUpId != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.move, size: 16),
            child: Text(l10n.agentMenuEditPlacement),
            onPressed: () {
              final links =
                  ref.read(lineUpProvider.notifier).linksFromOrigin(lineUpId!);
              if (links.isEmpty) return;
              ref
                  .read(interactionStateProvider.notifier)
                  .editLineUpPlacement(links.first.id);
            },
          ),
        if (canInteract && lineUpId != null)
          ShadContextMenuItem(
            leading: Icon(
              LucideIcons.trash2,
              size: 16,
              color: Settings.tacticalVioletTheme.destructive,
            ),
            child: Text(l10n.agentMenuDeleteOrigin),
            onPressed: () {
              ref.read(lineUpProvider.notifier).deleteOrigin(lineUpId!);
            },
          ),
        if (canInteract && viewConeAgent != null)
          if (svgHeightModel != null && svgHeightOrigin != null)
            buildSvgHeightElevationMenuItem(
              l10n: l10n,
              model: svgHeightModel,
              origin: svgHeightOrigin,
              selectedElevationCm: viewConeAgent.visionElevation,
              onChanged: (elevation) =>
                  ref.read(agentProvider.notifier).updateViewConeElevation(
                        id: viewConeAgent.id,
                        elevation: elevation,
                      ),
            ),
        if (canInteract && viewConeAgent != null && mapInfo != null)
          buildSightlineReportMenuItem(
            l10n: l10n,
            map: mapInfo.currentMap,
            isAttack: mapInfo.isAttack,
            model: svgHeightModel,
            canonicalOrigin: viewConeAgent.position +
                coordinateSystem.virtualOffsetToWorld(
                  storedAgentAnchor,
                ),
            rotation: coordinateSystem.rotationForSide(
              viewConeAgent.rotation,
              isAttack: mapInfo.isAttack,
            ),
            coneAngleDegrees:
                UtilityData.getViewConeAngle(viewConeAgent.presetType),
            lengthVirtual: viewConeAgent.length,
            visionElevationCm: viewConeAgent.visionElevation,
            blockers: SightBlockersScope.of(context),
          ),
        if (canInteract && viewConeAgent != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.unlink, size: 16),
            child: Text(l10n.agentMenuDetachViewCone),
            onPressed: () => detachFromAgent(ref.read, viewConeAgent),
          ),
        if (canInteract && viewConeAgent != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.eyeOff, size: 16),
            child: Text(l10n.agentMenuRemoveViewCone),
            onPressed: () {
              ref.read(actionProvider.notifier).performTransaction(
                groups: const [ActionGroup.agent],
                mutation: () {
                  ref
                      .read(agentProvider.notifier)
                      .convertViewConeAgentToPlain(id: viewConeAgent.id);
                },
              );
            },
          ),
        if (canInteract && circleAgent != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.unlink, size: 16),
            child: Text(l10n.agentMenuDetachCircle),
            onPressed: () => detachFromAgent(ref.read, circleAgent),
          ),
        if (canInteract && circleAgent != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.circleOff, size: 16),
            child: Text(l10n.agentMenuRemoveCircle),
            onPressed: () {
              ref.read(actionProvider.notifier).performTransaction(
                groups: const [ActionGroup.agent],
                mutation: () {
                  ref
                      .read(agentProvider.notifier)
                      .convertCircleAgentToPlain(id: circleAgent.id);
                },
              );
            },
          ),
        if (canInteract &&
            lineUpId == null &&
            plainAgent != null &&
            plainAgent.id.isNotEmpty)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.plus, size: 16),
            child: Text(l10n.agentMenuCreateLineup),
            onPressed: () {
              ref.read(abilityBarProvider.notifier).updateData(agent);
              final lineUps = ref.read(lineUpProvider.notifier);
              lineUps.startFresh();
              lineUps.setDraftAgent(plainAgent);
              ref
                  .read(interactionStateProvider.notifier)
                  .update(InteractionState.lineUpPlacing);
            },
          ),
        if (canInteract &&
            (placedAgentNode != null ||
                lineUpId != null ||
                onWeaponSelected != null))
          ...buildAgentWeaponMenu(
            l10n: l10n,
            selectedWeapon: weapon,
            onSelected: (selectedWeapon) {
              if (onWeaponSelected != null) {
                onWeaponSelected!(selectedWeapon);
              } else if (lineUpId != null) {
                ref.read(lineUpProvider.notifier).setOriginWeapon(
                      lineUpId!,
                      selectedWeapon,
                    );
              } else if (id != null) {
                ref.read(agentProvider.notifier).setWeapon(id!, selectedWeapon);
              }
            },
          ),
        ...captionItems,
        ...adjacentPageCopyItems,
        if (placedAgentNode != null)
          ShadContextMenuItem(
            leading: Icon(
              LucideIcons.trash2,
              size: 16,
              color: Settings.tacticalVioletTheme.destructive,
            ),
            child: Text(l10n.commonDelete),
            onPressed: () => deleteAgentFromMenu(ref, placedAgentNode.id),
          ),
      ];
    }

    Widget agentCard;
    // Use Ink + InkWell so the ripple shows on top of the background

    if (isLineUp || !canInteract) {
      agentCard = Container(
        decoration: decoration,
        width: scaledSize,
        height: scaledSize,
        child: agentDisplay,
      );
    } else {
      agentCard = Material(
        color: Colors.transparent,
        child: Ink(
          decoration: decoration,
          width: scaledSize,
          height: scaledSize,
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            borderRadius: const BorderRadius.all(Radius.circular(3)),
            highlightColor: Colors.white.withValues(alpha: 0.2),
            splashColor: Colors.white.withValues(alpha: 0.3),
            onLongPress: isLineUpDraft
                ? null
                : () {
                    if (id == null) return;
                    ref.read(agentProvider.notifier).toggleAgentState(id!);
                  },
            child: agentDisplay,
          ),
        ),
      );
    }

    // Only the square portrait participates in layout and hit testing.
    // A positioned decoration can paint outside it without moving its anchor.
    if (weapon != WeaponType.none ||
        (previousWeapon != null && previousWeapon != WeaponType.none)) {
      agentCard = Stack(
        clipBehavior: Clip.none,
        children: [
          agentCard,
          Positioned(
            right: -scaledSize * Settings.agentWeaponRightOverhangRatio,
            bottom: -scaledSize * Settings.agentWeaponBottomOverhangRatio,
            child: AgentWeaponBadge(
              weapon: weapon,
              agentSize: scaledSize,
              previousWeapon: previousWeapon,
              transitionProgress: weaponTransitionProgress,
            ),
          ),
        ],
      );
    }

    // The icon a teammate holds is what their outline goes around.
    agentCard = EditorItemOutline(child: agentCard);
    if (!canInteract) {
      return RepaintBoundary(child: agentCard);
    }

    return MouseWatch(
      lineUpOriginId: lineUpId,
      cursor: SystemMouseCursors.click,
      deleteTarget: deleteTarget,
      contextMenuItems: contextMenuItems,
      child: agentCard,
    );
  }
}

class _AgentAbilityContextMenuRow extends ConsumerWidget {
  const _AgentAbilityContextMenuRow({
    required this.agent,
    required this.isAlly,
    required this.mapScale,
  });

  final AgentData agent;
  final bool isAlly;
  final double mapScale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: (agent.abilities.length * _agentQuickActionSize) +
            ((agent.abilities.length + 1) * _agentQuickActionGap),
      ),
      child: Row(
        spacing: _agentQuickActionGap,
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final ability in agent.abilities)
            _AgentAbilityContextMenuButton(
              ability: ability,
              isAlly: isAlly,
              mapScale: mapScale,
            ),
        ],
      ),
    );
  }
}

class _AgentAbilityContextMenuButton extends ConsumerStatefulWidget {
  const _AgentAbilityContextMenuButton({
    required this.ability,
    required this.isAlly,
    required this.mapScale,
  });

  final AbilityInfo ability;
  final bool isAlly;
  final double mapScale;

  @override
  ConsumerState<_AgentAbilityContextMenuButton> createState() =>
      _AgentAbilityContextMenuButtonState();
}

class _AgentAbilityContextMenuButtonState
    extends ConsumerState<_AgentAbilityContextMenuButton> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final ability = widget.ability;
    final background = _isHovered || _isPressed
        ? theme.colorScheme.accent
        : theme.colorScheme.secondary;
    final borderColor = _isHovered || _isPressed
        ? theme.colorScheme.ring
        : theme.colorScheme.border;

    return Draggable<DraggedAbilityData>(
      data: DraggedAbilityData(
        ability: ability,
        isAlly: widget.isAlly,
      ),
      onDragStarted: () {
        setState(() => _isPressed = false);
        final interactionState = ref.read(interactionStateProvider);
        if (interactionState == InteractionState.drawing ||
            interactionState == InteractionState.erasing) {
          ref
              .read(interactionStateProvider.notifier)
              .update(InteractionState.navigation);
        }
      },
      dragAnchorStrategy: (draggable, context, position) {
        final info = (draggable.data as DraggedAbilityData).ability;
        final scaleFactor = CoordinateSystem.instance.scaleFactor *
            ref.read(screenZoomProvider);
        final abilitySize = ref.read(strategySettingsProvider).abilitySize;

        return info.abilityData!
            .getAnchorPoint(
              mapScale: widget.mapScale,
              abilitySize: abilitySize,
            )
            .scale(scaleFactor, scaleFactor);
      },
      feedback: Opacity(
        opacity: Settings.feedbackOpacity,
        child: ZoomTransform(
          child: ability.abilityData!.createWidget(
            id: null,
            isAlly: widget.isAlly,
            mapScale: widget.mapScale,
            visualState: placedAbilityLook(
              ability,
              ref.watch(appPreferencesProvider),
              isLanding: ref.watch(interactionStateProvider) ==
                  InteractionState.lineUpPlacing,
            ),
          ),
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() {
          _isHovered = false;
          _isPressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _isPressed = true),
          onTapCancel: () => setState(() => _isPressed = false),
          onTapUp: (_) => setState(() => _isPressed = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Settings.easeOut,
            width: _agentQuickActionSize,
            height: _agentQuickActionSize,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: borderColor),
            ),
            child: Image.asset(ability.iconPath),
          ),
        ),
      ),
    );
  }
}

List<double> _lerpColorMatrix(double t) {
  return List<double>.generate(
    _identityColorMatrix.length,
    (index) =>
        _identityColorMatrix[index] +
        (_grayscaleColorMatrix[index] - _identityColorMatrix[index]) * t,
  );
}

class _DeadXOverlayPainter extends CustomPainter {
  const _DeadXOverlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.red.withValues(alpha: 0.8)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    const padding = 4.0;

    canvas.drawLine(
      const Offset(padding, padding),
      Offset(size.width - padding, size.height - padding),
      paint,
    );

    canvas.drawLine(
      Offset(size.width - padding, padding),
      Offset(padding, size.height - padding),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
