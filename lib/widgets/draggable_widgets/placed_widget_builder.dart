// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_look.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_media_dimensions.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/ability_bar_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_resize_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/duplicate_drag_modifier_provider.dart';
import 'package:icarus/providers/hovered_delete_target_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/interaction_state_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/team_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/text_widget_height_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/canvas_selection_layer.dart';
import 'package:icarus/widgets/caption_read_region.dart';
import 'package:icarus/widgets/draggable_widgets/agents/placed_circle_agent_widget.dart';
import 'package:icarus/widgets/draggable_widgets/agents/placed_view_cone_agent_widget.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_vision_cone_composite.dart';
import 'package:icarus/widgets/draggable_widgets/image/placed_image_builder.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_ability_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_wall.dart';
import 'package:icarus/widgets/draggable_widgets/text/placed_text_builder.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/placed_custom_circle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/placed_custom_rectangle_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/utility_widget_builder.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/placed_view_cone_widget.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/line_up_line_painter.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/widgets/line_up_widget.dart';
import 'package:icarus/widgets/text_link_read_region.dart';
import 'package:uuid/uuid.dart';

class PlacedWidgetBuilder extends ConsumerStatefulWidget {
  const PlacedWidgetBuilder({super.key, this.touch = false});
  final bool touch;
  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _PlacedWidgetBuilderState();
}

class _PlacedWidgetBuilderState extends ConsumerState<PlacedWidgetBuilder> {
  /// The placed items, for a reader's click on a link in one of them.
  final _items = GlobalKey();

  PlacedAgent? _hoveredAgentAttachmentTarget() {
    final hoveredTarget = ref.read(hoveredDeleteTargetProvider);
    if (hoveredTarget == null || hoveredTarget.type != DeleteTargetType.agent) {
      return null;
    }

    for (final agent in ref.read(agentProvider)) {
      if (agent is PlacedAgent && agent.id == hoveredTarget.id) {
        return agent;
      }
    }
    return null;
  }

  void _convertToolbarConeToComposite({
    required PlacedAgent targetAgent,
    required VisionConeToolData toolData,
  }) {
    ref.read(actionProvider.notifier).performTransaction(
      groups: const [ActionGroup.agent],
      mutation: () {
        ref.read(agentProvider.notifier).convertPlainAgentToViewCone(
              id: targetAgent.id,
              presetType: toolData.type,
              rotation: 0,
              length: UtilityData.getViewConePreset(
                toolData.type,
              ).defaultLength,
            );
      },
    );
  }

  void _convertToolbarCircleToComposite({
    required PlacedAgent targetAgent,
    required CustomShapeToolData toolData,
  }) {
    ref.read(actionProvider.notifier).performTransaction(
      groups: const [ActionGroup.agent],
      mutation: () {
        ref.read(agentProvider.notifier).convertPlainAgentToCircle(
              id: targetAgent.id,
              diameterMeters: toolData.diameterMeters,
              colorValue: toolData.colorValue,
              opacityPercent: toolData.opacityPercent,
            );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final coordinateSystem = CoordinateSystem.instance;
    final (mapScale, isAttack) = ref.watch(mapProvider.select(
        (map) => (Maps.mapScale[map.currentMap] ?? 1.0, map.isAttack)));

    final strategySettings = ref.watch(strategySettingsProvider);
    final agentSize = strategySettings.agentSize;
    final abilitySize = strategySettings.abilitySize;
    final canEditPages = ref.watch(
      currentStrategyCapabilitiesProvider.select(
        (capabilities) => capabilities.canEditPages,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final interactionState = ref.watch(interactionStateProvider);
        return DragTarget<DraggableData>(
          builder: (context, candidateData, rejectedData) {
            return RepaintBoundary(
              child: IgnorePointer(
                ignoring: !interactionState.itemsInReach,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Align(
                    //   alignment: Alignment.topRight,
                    //   child: const DeleteArea(),
                    // ),
                    // A viewer can't touch what is placed, but lineups stay
                    // live: opening one is how its media is seen.
                    Positioned.fill(
                      child: IgnorePointer(
                        key: const ValueKey('strategy-canvas-object-editor'),
                        ignoring: widget.touch || !canEditPages,
                        child: Stack(
                          key: _items,
                          clipBehavior: Clip.none,
                          children: [
                            _CustomShapeUtilityList(
                              coordinateSystem: coordinateSystem,
                              mapScale: mapScale,
                            ),
                            _ViewConeUtilityList(
                              coordinateSystem: coordinateSystem,
                              agentSize: agentSize,
                            ),
                            const PlacedWallList(),
                            _AbilityList(
                              coordinateSystem: coordinateSystem,
                              mapScale: mapScale,
                              abilitySize: abilitySize,
                            ),
                            _AgentList(
                              coordinateSystem: coordinateSystem,
                              agentSize: agentSize,
                            ),
                            _TextList(coordinateSystem: coordinateSystem),
                            _PlacedImageList(
                              coordinateSystem: coordinateSystem,
                            ),
                            _UtilityList(
                              coordinateSystem: coordinateSystem,
                              agentSize: agentSize,
                              abilitySize: abilitySize,
                              mapScale: mapScale,
                            ),
                            const PlacedWallHandleList(),
                          ],
                        ),
                      ),
                    ),
                    if (!canEditPages) ...[
                      const Positioned.fill(child: CaptionReadRegion()),
                      Positioned.fill(child: TextLinkReadRegion(items: _items)),
                    ],
                    const LineUpOverlay(),
                  ],
                ),
              ),
            );
          },
          onAcceptWithDetails: (details) {
            // A drag can outlive the edit access it started with.
            if (!ref.read(currentStrategyCapabilitiesProvider).canEditPages) {
              return;
            }
            RenderBox renderBox = context.findRenderObject() as RenderBox;
            Offset localOffset = renderBox.globalToLocal(details.offset);
            const uuid = Uuid();

            if (details.data is AgentData) {
              final agentPosition =
                  storedAgentPositionForRenderedScreenPosition(
                coordinateSystem: coordinateSystem,
                renderedScreenPosition: localOffset,
                agentSize: agentSize,
                isAttack: isAttack,
              );
              PlacedAgent placedAgent = PlacedAgent(
                id: uuid.v4(),
                type: (details.data as AgentData).type,
                position: agentPosition,
                isAlly: ref.read(teamProvider),
              );

              if (ref.read(interactionStateProvider) ==
                  InteractionState.lineUpPlacing) {
                ref.read(lineUpProvider.notifier).setDraftAgent(placedAgent);
                return;
              }
              ref.read(agentProvider.notifier).addAgent(placedAgent);
              ref
                  .read(abilityBarProvider.notifier)
                  .updateData(AgentData.agents[placedAgent.type]!);
            } else if (details.data
                case DraggedAbilityData() || AbilityInfo()) {
              final (abilityInfo, isAlly) = switch (details.data) {
                DraggedAbilityData(:final ability, :final isAlly) => (
                    ability,
                    isAlly
                  ),
                _ => (details.data as AbilityInfo, ref.read(teamProvider)),
              };
              final abilityPosition =
                  storedAbilityPositionForRenderedScreenPosition(
                ability: abilityInfo.abilityData!,
                coordinateSystem: coordinateSystem,
                renderedScreenPosition: localOffset,
                mapScale: mapScale,
                abilitySize: abilitySize,
                isAttack: isAttack,
              );
              final isLanding = ref.read(interactionStateProvider) ==
                  InteractionState.lineUpPlacing;
              PlacedAbility placedAbility = PlacedAbility(
                id: uuid.v4(),
                data: abilityInfo,
                position: abilityPosition,
                isAlly: isAlly,
                visualState: placedAbilityLook(
                  abilityInfo,
                  ref.read(appPreferencesProvider),
                  isLanding: isLanding,
                ),
              );

              if (isLanding) {
                ref
                    .read(lineUpProvider.notifier)
                    .setDraftAbility(placedAbility);
                return;
              }

              placedAbility.wallPath = defaultWallPath(
                abilityInfo.abilityData,
                mapScale: mapScale,
                isAttack: isAttack,
              );
              ref.read(abilityProvider.notifier).addAbility(placedAbility);
            } else if (details.data is VisionConeToolData) {
              final visionConeData = details.data as VisionConeToolData;
              // An agent's cone saves a preset, which has no full circle.
              final targetAgent = visionConeData.isFullCircle
                  ? null
                  : _hoveredAgentAttachmentTarget();
              if (targetAgent != null) {
                _convertToolbarConeToComposite(
                  targetAgent: targetAgent,
                  toolData: visionConeData,
                );
              } else {
                final placedUtility = PlacedUtility(
                  id: uuid.v4(),
                  type: visionConeData.type,
                  position: Offset.zero,
                  angle: visionConeData.angle,
                )..length = visionConeData.length;
                placedUtility.position =
                    storedUtilityPositionForRenderedScreenPosition(
                  utility: placedUtility,
                  coordinateSystem: coordinateSystem,
                  renderedScreenPosition: localOffset,
                  mapScale: mapScale,
                  agentSize: agentSize,
                  abilitySize: abilitySize,
                  isAttack: isAttack,
                );
                ref.read(utilityProvider.notifier).addUtility(placedUtility);
              }
            } else if (details.data is SpikeToolData) {
              final spikeData = details.data as SpikeToolData;
              final placedUtility = PlacedUtility(
                id: uuid.v4(),
                type: spikeData.type,
                position: Offset.zero,
              );
              placedUtility.position =
                  storedUtilityPositionForRenderedScreenPosition(
                utility: placedUtility,
                coordinateSystem: coordinateSystem,
                renderedScreenPosition: localOffset,
                mapScale: mapScale,
                agentSize: agentSize,
                abilitySize: abilitySize,
                isAttack: isAttack,
              );
              ref.read(utilityProvider.notifier).addUtility(placedUtility);
            } else if (details.data is RoleIconToolData) {
              final roleIconData = details.data as RoleIconToolData;
              final placedUtility = PlacedUtility(
                id: uuid.v4(),
                type: roleIconData.type,
                position: Offset.zero,
                isAlly: ref.read(teamProvider),
              );
              placedUtility.position =
                  storedUtilityPositionForRenderedScreenPosition(
                utility: placedUtility,
                coordinateSystem: coordinateSystem,
                renderedScreenPosition: localOffset,
                mapScale: mapScale,
                agentSize: agentSize,
                abilitySize: abilitySize,
                isAttack: isAttack,
              );
              ref.read(utilityProvider.notifier).addUtility(placedUtility);
            } else if (details.data is CustomShapeToolData) {
              final customData = details.data as CustomShapeToolData;
              final targetAgent = _hoveredAgentAttachmentTarget();
              if (targetAgent != null &&
                  customData.type == UtilityType.customCircle) {
                _convertToolbarCircleToComposite(
                  targetAgent: targetAgent,
                  toolData: customData,
                );
              } else {
                final placedUtility =
                    customData.type == UtilityType.customCircle
                        ? PlacedUtility(
                            id: uuid.v4(),
                            type: customData.type,
                            position: Offset.zero,
                            customDiameter: customData.diameterMeters,
                            customColorValue: customData.colorValue,
                            customOpacityPercent: customData.opacityPercent,
                          )
                        : PlacedUtility(
                            id: uuid.v4(),
                            type: customData.type,
                            position: Offset.zero,
                            customWidth: customData.widthMeters,
                            customLength: customData.rectLengthMeters,
                            customColorValue: customData.colorValue,
                            customOpacityPercent: customData.opacityPercent,
                            isZone: customData.isZone,
                          );
                placedUtility.position =
                    storedUtilityPositionForRenderedScreenPosition(
                  utility: placedUtility,
                  coordinateSystem: coordinateSystem,
                  renderedScreenPosition: localOffset,
                  mapScale: mapScale,
                  agentSize: agentSize,
                  abilitySize: abilitySize,
                  isAttack: isAttack,
                );
                ref.read(utilityProvider.notifier).addUtility(placedUtility);
              }
            } else if (details.data is TextToolData) {
              final textData = details.data as TextToolData;
              final attackScreenPosition =
                  coordinateSystem.screenPositionFromSide(
                sideScreenPosition: localOffset,
                reflectionOffset: Size(
                  coordinateSystem.worldWidthToScreen(textData.width),
                  48,
                ).bottomRight(Offset.zero),
                isAttack: isAttack,
              );
              final placedText = PlacedText(
                id: uuid.v4(),
                position:
                    coordinateSystem.screenToCoordinate(attackScreenPosition),
                size: textData.width,
                fontSize: 16,
                sizeVersion: worldSizedMediaVersion,
                tagColorValue: textData.tagColorValue,
              );
              ref.read(textProvider.notifier).addText(placedText);
            }
          },
          onLeave: (data) {},
        );
      },
    );
  }
}

PlacedAgent? _hoveredPlainAgentTarget(WidgetRef ref) {
  final hoveredTarget = ref.read(hoveredDeleteTargetProvider);
  if (hoveredTarget == null || hoveredTarget.type != DeleteTargetType.agent) {
    return null;
  }

  for (final agent in ref.read(agentProvider)) {
    if (agent is PlacedAgent && agent.id == hoveredTarget.id) {
      return agent;
    }
  }
  return null;
}

bool _convertFreeUtilityToComposite({
  required WidgetRef ref,
  required PlacedUtility utility,
  required PlacedAgent targetAgent,
}) {
  if (UtilityData.isViewCone(utility.type) && !utility.isFullCircleCone) {
    ref.read(actionProvider.notifier).performTransaction(
      groups: const [ActionGroup.agent, ActionGroup.utility],
      mutation: () {
        ref.read(utilityProvider.notifier).removeUtilityAsAction(utility.id);
        ref.read(agentProvider.notifier).convertPlainAgentToViewCone(
              id: targetAgent.id,
              presetType: utility.type,
              rotation: utility.rotation,
              length: utility.length,
              visionElevation: utility.visionElevation,
            );
      },
    );
    return true;
  }

  if (utility.type == UtilityType.customCircle &&
      utility.customDiameter != null &&
      utility.customColorValue != null &&
      utility.customOpacityPercent != null) {
    ref.read(actionProvider.notifier).performTransaction(
      groups: const [ActionGroup.agent, ActionGroup.utility],
      mutation: () {
        ref.read(utilityProvider.notifier).removeUtilityAsAction(utility.id);
        ref.read(agentProvider.notifier).convertPlainAgentToCircle(
              id: targetAgent.id,
              diameterMeters: utility.customDiameter!,
              colorValue: utility.customColorValue!,
              opacityPercent: utility.customOpacityPercent!,
            );
      },
    );
    return true;
  }

  return false;
}

class _AbilityList extends ConsumerWidget {
  const _AbilityList({
    required this.coordinateSystem,
    required this.mapScale,
    required this.abilitySize,
  });

  final CoordinateSystem coordinateSystem;
  final double mapScale;
  final double abilitySize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final abilities = ref.watch(abilityProvider);
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final ability in abilities)
          EditorEntityLayer(
            key: ValueKey('entity-${ability.id}'),
            id: ability.id,
            kind: SelectableKind.ability,
            child: PlacedAbilityWidget(
              key: ValueKey(ability.id),
              rotation: ability.rotation,
              data: ability,
              ability: ability,
              id: ability.id,
              length: ability.length,
              onDragEnd: (details, draggedId) {
                final renderBox = context.findRenderObject() as RenderBox;
                final visionSpec =
                    AbilityVisionConeSpec.forAbility(ability.data);
                final coneChildOffset =
                    visionSpec != null && ability.visualState.showVisionCone
                        ? abilityVisionConeChildOffsetScreen(
                            coordinateSystem: coordinateSystem,
                            ability: ability.data.abilityData!,
                            mapScale: mapScale,
                            abilitySize: abilitySize,
                          )
                        : Offset.zero;
                final screenZoom = ref.read(screenZoomProvider);
                final localOffset = renderBox.globalToLocal(
                  details.offset +
                      coneChildOffset.scale(screenZoom, screenZoom),
                );
                final virtualOffset =
                    storedAbilityPositionForRenderedScreenPosition(
                  ability: ability.data.abilityData!,
                  coordinateSystem: coordinateSystem,
                  renderedScreenPosition: localOffset,
                  mapScale: mapScale,
                  abilitySize: abilitySize,
                  isAttack: isAttack,
                );
                final anchor = storedAbilityAnchor(
                  ability: ability.data.abilityData!,
                  mapScale: mapScale,
                );

                if (coordinateSystem.isAnchorOutOfBounds(
                  virtualOffset,
                  anchor,
                )) {
                  ref
                      .read(abilityProvider.notifier)
                      .removeAbilityAsAction(draggedId);
                  return;
                }

                ref.read(abilityProvider.notifier).updatePosition(
                      coordinateSystem.anchoredDrop(
                        virtualOffset,
                        anchor,
                        CanvasSelectionLayer.viewOf(context),
                        isAttack: isAttack,
                      ),
                      draggedId,
                    );
              },
            ),
          ),
      ],
    );
  }
}

class _AgentList extends ConsumerStatefulWidget {
  const _AgentList({required this.coordinateSystem, required this.agentSize});

  final CoordinateSystem coordinateSystem;
  final double agentSize;

  @override
  ConsumerState<_AgentList> createState() => _AgentListState();
}

class _AgentListState extends ConsumerState<_AgentList> {
  final Map<String, String> _pendingDuplicateDragBySource = {};

  @override
  Widget build(BuildContext context) {
    final agents = ref.watch(agentProvider);
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final zoomDragAnchorStrategy =
        ref.read(screenZoomProvider.notifier).zoomDragAnchorStrategy;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final agent in agents)
          EditorEntityLayer(
            key: ValueKey('entity-${agent.id}'),
            id: agent.id,
            kind: SelectableKind.agent,
            child: switch (agent) {
              PlacedAgent() => Positioned(
                  key: ValueKey(agent.id),
                  left: screenPositionForWidget(
                    widget: agent,
                    coordinateSystem: widget.coordinateSystem,
                    agentSize: widget.agentSize,
                    isAttack: isAttack,
                  ).dx,
                  top: screenPositionForWidget(
                    widget: agent,
                    coordinateSystem: widget.coordinateSystem,
                    agentSize: widget.agentSize,
                    isAttack: isAttack,
                  ).dy,
                  child: CanvasDraggable<PlacedWidget>(
                    dot: agent.position +
                        CoordinateSystem.virtualToWorld(storedAgentAnchor),
                    // One of several selected: a drag on it moves them all.
                    maxSimultaneousDrags:
                        ref.watch(dragsWithSelectionProvider(agent.id))
                            ? 0
                            : null,
                    data: agent,
                    dragAnchorStrategy: zoomDragAnchorStrategy,
                    onDragStarted: () {
                      final shouldDuplicate = ref.read(
                        duplicateDragModifierProvider,
                      );
                      if (!shouldDuplicate) return;

                      final duplicatedId =
                          ref.read(agentProvider.notifier).duplicateAgentAt(
                                sourceId: agent.id,
                                position: agent.position,
                              );
                      if (duplicatedId != null) {
                        _pendingDuplicateDragBySource[agent.id] = duplicatedId;
                      }
                    },
                    feedback: Opacity(
                      opacity: Settings.feedbackOpacity,
                      child: ZoomTransform(
                        child: AgentWidget(
                          state: agent.state,
                          isAlly: agent.isAlly,
                          id: "",
                          agent: AgentData.agents[agent.type]!,
                          weapon: agent.weapon,
                        ),
                      ),
                    ),
                    childWhenDragging: const SizedBox.shrink(),
                    onDragEnd: (details) {
                      final renderBox = context.findRenderObject() as RenderBox;
                      final localOffset =
                          renderBox.globalToLocal(details.offset);
                      final virtualOffset =
                          storedAgentPositionForRenderedScreenPosition(
                        coordinateSystem: widget.coordinateSystem,
                        renderedScreenPosition: localOffset,
                        agentSize: widget.agentSize,
                        isAttack: isAttack,
                      );

                      final landed = widget.coordinateSystem.anchoredDrop(
                        virtualOffset,
                        storedAgentAnchor,
                        CanvasSelectionLayer.viewOf(context),
                        isAttack: isAttack,
                      );

                      final duplicateId = _pendingDuplicateDragBySource.remove(
                        agent.id,
                      );
                      if (duplicateId != null) {
                        ref
                            .read(agentProvider.notifier)
                            .updatePosition(landed, duplicateId);
                        return;
                      }

                      ref
                          .read(agentProvider.notifier)
                          .updatePosition(landed, agent.id);
                    },
                    child: AgentWidget(
                      state: agent.state,
                      isAlly: agent.isAlly,
                      id: agent.id,
                      agent: AgentData.agents[agent.type]!,
                      weapon: agent.weapon,
                    ),
                  ),
                ),
              PlacedViewConeAgent() => PlacedViewConeAgentWidget(
                  key: ValueKey(agent.id),
                  agent: agent,
                  onDragEnd: (details, draggedId) {
                    final renderBox = context.findRenderObject() as RenderBox;
                    final screenZoom = ref.read(screenZoomProvider);
                    final agentSize =
                        ref.read(strategySettingsProvider).agentSize;
                    final compositeOffset =
                        viewConeAgentCompositeAgentOffsetScreen(
                      coordinateSystem: widget.coordinateSystem,
                      agentSize: agentSize,
                    );
                    final localOffset = renderBox.globalToLocal(
                      details.offset +
                          compositeOffset.scale(screenZoom, screenZoom),
                    );
                    final virtualOffset =
                        storedAgentPositionForRenderedScreenPosition(
                      coordinateSystem: widget.coordinateSystem,
                      renderedScreenPosition: localOffset,
                      agentSize: agentSize,
                      isAttack: isAttack,
                    );
                    ref.read(agentProvider.notifier).updatePosition(
                          widget.coordinateSystem.anchoredDrop(
                            virtualOffset,
                            storedAgentAnchor,
                            CanvasSelectionLayer.viewOf(context),
                            isAttack: isAttack,
                          ),
                          draggedId,
                        );
                  },
                ),
              PlacedCircleAgent() => PlacedCircleAgentWidget(
                  key: ValueKey(agent.id),
                  agent: agent,
                  onDragEnd: (details, draggedId) {
                    final renderBox = context.findRenderObject() as RenderBox;
                    final screenZoom = ref.read(screenZoomProvider);
                    final agentSize =
                        ref.read(strategySettingsProvider).agentSize;
                    final mapScale =
                        Maps.mapScale[ref.read(mapProvider).currentMap] ?? 1.0;
                    final compositeOffset =
                        circleAgentCompositeAgentOffsetScreen(
                      coordinateSystem: widget.coordinateSystem,
                      agentSize: agentSize,
                      mapScale: mapScale,
                    );
                    final localOffset = renderBox.globalToLocal(
                      details.offset +
                          compositeOffset.scale(screenZoom, screenZoom),
                    );
                    final virtualOffset =
                        storedAgentPositionForRenderedScreenPosition(
                      coordinateSystem: widget.coordinateSystem,
                      renderedScreenPosition: localOffset,
                      agentSize: agentSize,
                      isAttack: isAttack,
                    );
                    ref.read(agentProvider.notifier).updatePosition(
                          widget.coordinateSystem.anchoredDrop(
                            virtualOffset,
                            storedAgentAnchor,
                            CanvasSelectionLayer.viewOf(context),
                            isAttack: isAttack,
                          ),
                          draggedId,
                        );
                  },
                ),
            },
          ),
      ],
    );
  }
}

class _TextList extends ConsumerWidget {
  const _TextList({required this.coordinateSystem});

  final CoordinateSystem coordinateSystem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final placedTexts = ref.watch(textProvider);
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final placedText in placedTexts)
          EditorEntityLayer(
            key: ValueKey('entity-${placedText.id}'),
            id: placedText.id,
            kind: SelectableKind.text,
            child: PlacedTextBuilder(
              key: ValueKey(placedText.id),
              size: placedText.size,
              placedText: placedText,
              isAttack: isAttack,
              onDragEnd: (details) {
                final renderBox = context.findRenderObject() as RenderBox;
                final localOffset = renderBox.globalToLocal(details.offset);
                final renderedSize = ref
                    .read(textWidgetHeightProvider.notifier)
                    .getOffset(placedText.id);
                final attackScreenOffset =
                    coordinateSystem.screenPositionFromSide(
                  sideScreenPosition: localOffset,
                  reflectionOffset: renderedSize,
                  isAttack: isAttack,
                );
                final virtualOffset = coordinateSystem.screenToCoordinate(
                  attackScreenOffset,
                );

                if (coordinateSystem.isBoxOutOfBounds(
                  virtualOffset,
                  Size(renderedSize.dx, renderedSize.dy),
                )) {
                  ref
                      .read(textProvider.notifier)
                      .removeTextAsAction(placedText.id);
                  return;
                }

                ref.read(textProvider.notifier).updatePosition(
                      coordinateSystem.boxDrop(
                        virtualOffset,
                        Size(renderedSize.dx, renderedSize.dy),
                        CanvasSelectionLayer.viewOf(context),
                        isAttack: isAttack,
                      ),
                      placedText.id,
                    );
              },
            ),
          ),
      ],
    );
  }
}

class _PlacedImageList extends ConsumerWidget {
  const _PlacedImageList({required this.coordinateSystem});

  final CoordinateSystem coordinateSystem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final images = ref.watch(placedImageProvider).images;
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final placedImage in images)
          EditorEntityLayer(
            key: ValueKey('entity-${placedImage.id}'),
            id: placedImage.id,
            kind: SelectableKind.image,
            child: PlacedImageBuilder(
              key: ValueKey(placedImage.id),
              placedImage: placedImage,
              isAttack: isAttack,
              scale: placedImage.scale,
              onDragEnd: (details) {
                final renderBox = context.findRenderObject() as RenderBox;
                final localOffset = renderBox.globalToLocal(details.offset);
                final size = PlacedImageDimensions.screenSize(
                  coordinateSystem: coordinateSystem,
                  scale: placedImage.scale,
                  aspectRatio: placedImage.aspectRatio,
                );
                final attackScreenOffset =
                    coordinateSystem.screenPositionFromSide(
                  sideScreenPosition: localOffset,
                  reflectionOffset: size.bottomRight(Offset.zero),
                  isAttack: isAttack,
                );
                final virtualOffset = coordinateSystem.screenToCoordinate(
                  attackScreenOffset,
                );

                if (coordinateSystem.isBoxOutOfBounds(virtualOffset, size)) {
                  ref
                      .read(placedImageProvider.notifier)
                      .removeImageAsAction(placedImage.id);
                  return;
                }

                ref.read(placedImageProvider.notifier).updatePosition(
                      coordinateSystem.boxDrop(
                        virtualOffset,
                        size,
                        CanvasSelectionLayer.viewOf(context),
                        isAttack: isAttack,
                      ),
                      placedImage.id,
                    );
              },
            ),
          ),
      ],
    );
  }
}

class _ViewConeUtilityList extends ConsumerWidget {
  const _ViewConeUtilityList({
    required this.coordinateSystem,
    required this.agentSize,
  });

  final CoordinateSystem coordinateSystem;
  final double agentSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final utilities =
        ref.watch(utilityProvider).where(PageLayering.isViewConeUtility);
    final (mapScale, isAttack) = ref.watch(mapProvider.select(
        (map) => (Maps.mapScale[map.currentMap] ?? 1.0, map.isAttack)));
    final settings = ref.watch(strategySettingsProvider);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final placedUtility in utilities)
          EditorEntityLayer(
            key: ValueKey('entity-${placedUtility.id}'),
            id: placedUtility.id,
            kind: SelectableKind.utility,
            child: PlacedViewConeWidget(
              key: ValueKey(placedUtility.id),
              utility: placedUtility,
              id: placedUtility.id,
              rotation: placedUtility.rotation,
              length: placedUtility.length,
              isAttack: isAttack,
              onDragEnd: (details) {
                final renderBox = context.findRenderObject() as RenderBox;
                final localOffset = renderBox.globalToLocal(details.offset);
                final virtualOffset =
                    storedUtilityPositionForRenderedScreenPosition(
                  utility: placedUtility,
                  coordinateSystem: coordinateSystem,
                  renderedScreenPosition: localOffset,
                  mapScale: mapScale,
                  agentSize: settings.agentSize,
                  abilitySize: settings.abilitySize,
                  isAttack: isAttack,
                );

                final targetAgent = _hoveredPlainAgentTarget(ref);
                if (targetAgent != null &&
                    _convertFreeUtilityToComposite(
                      ref: ref,
                      utility: placedUtility,
                      targetAgent: targetAgent,
                    )) {
                  return;
                }

                // Nothing deletes a view cone, so one dropped off the map
                // comes back to where it can be seen too.
                ref.read(utilityProvider.notifier).updatePosition(
                      coordinateSystem.showing(
                        virtualOffset,
                        CoordinateSystem.virtualToWorld(
                          storedUtilityAnchor(
                            utility: placedUtility,
                            mapScale: mapScale,
                          ),
                        ),
                        CanvasSelectionLayer.viewOf(context),
                        isAttack: isAttack,
                      ),
                      placedUtility.id,
                    );
              },
            ),
          ),
      ],
    );
  }
}

class _UtilityList extends ConsumerWidget {
  const _UtilityList({
    required this.coordinateSystem,
    required this.agentSize,
    required this.abilitySize,
    required this.mapScale,
  });

  final CoordinateSystem coordinateSystem;
  final double agentSize;
  final double abilitySize;
  final double mapScale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final utilities =
        ref.watch(utilityProvider).where(PageLayering.isTopUtility);
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final placedUtility in utilities)
          EditorEntityLayer(
            key: ValueKey('entity-${placedUtility.id}'),
            id: placedUtility.id,
            kind: SelectableKind.utility,
            child: Positioned(
              key: ValueKey(placedUtility.id),
              left: screenPositionForWidget(
                widget: placedUtility,
                coordinateSystem: coordinateSystem,
                mapScale: mapScale,
                agentSize: agentSize,
                abilitySize: abilitySize,
                isAttack: isAttack,
              ).dx,
              top: screenPositionForWidget(
                widget: placedUtility,
                coordinateSystem: coordinateSystem,
                mapScale: mapScale,
                agentSize: agentSize,
                abilitySize: abilitySize,
                isAttack: isAttack,
              ).dy,
              child: UtilityWidgetBuilder(
                rotation: placedUtility.rotation,
                length: placedUtility.length,
                utility: placedUtility,
                id: placedUtility.id,
                onDragEnd: (details) {
                  final renderBox = context.findRenderObject() as RenderBox;
                  final localOffset = renderBox.globalToLocal(details.offset);
                  final virtualOffset =
                      storedUtilityPositionForRenderedScreenPosition(
                    utility: placedUtility,
                    coordinateSystem: coordinateSystem,
                    renderedScreenPosition: localOffset,
                    mapScale: mapScale,
                    agentSize: agentSize,
                    abilitySize: abilitySize,
                    isAttack: isAttack,
                  );

                  final anchor = storedUtilityAnchor(
                    utility: placedUtility,
                    mapScale: mapScale,
                  );

                  if (coordinateSystem.isAnchorOutOfBounds(
                    virtualOffset,
                    anchor,
                  )) {
                    ref
                        .read(utilityProvider.notifier)
                        .removeUtilityAsAction(placedUtility.id);
                    return;
                  }

                  ref.read(utilityProvider.notifier).updatePosition(
                        coordinateSystem.anchoredDrop(
                          virtualOffset,
                          anchor,
                          CanvasSelectionLayer.viewOf(context),
                          isAttack: isAttack,
                        ),
                        placedUtility.id,
                      );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _CustomShapeUtilityList extends ConsumerWidget {
  const _CustomShapeUtilityList({
    required this.coordinateSystem,
    required this.mapScale,
  });

  final CoordinateSystem coordinateSystem;
  final double mapScale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final map = ref.watch(mapProvider.select((state) => state.currentMap));
    final customShapes = ref.watch(utilityProvider).where(
          (utility) =>
              PageLayering.isCustomShapeUtility(utility) &&
              mapDoorOfRow(utility, map) == null,
        );
    final settings = ref.watch(strategySettingsProvider);
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final placedUtility in customShapes)
          EditorEntityLayer(
            key: ValueKey('entity-${placedUtility.id}'),
            id: placedUtility.id,
            kind: SelectableKind.utility,
            child: Positioned(
              key: ValueKey('custom-shape-${placedUtility.id}'),
              left: screenPositionForWidget(
                widget: placedUtility,
                coordinateSystem: coordinateSystem,
                mapScale: mapScale,
                agentSize: settings.agentSize,
                abilitySize: settings.abilitySize,
                isAttack: isAttack,
              ).dx,
              top: screenPositionForWidget(
                widget: placedUtility,
                coordinateSystem: coordinateSystem,
                mapScale: mapScale,
                agentSize: settings.agentSize,
                abilitySize: settings.abilitySize,
                isAttack: isAttack,
              ).dy,
              child: placedUtility.type == UtilityType.customCircle
                  ? PlacedCustomCircleWidget(
                      utility: placedUtility,
                      id: placedUtility.id,
                      onDragEnd: (details) {
                        final renderBox =
                            context.findRenderObject() as RenderBox;
                        final localOffset = renderBox.globalToLocal(
                          details.offset,
                        );
                        final virtualOffset =
                            storedUtilityPositionForRenderedScreenPosition(
                          utility: placedUtility,
                          coordinateSystem: coordinateSystem,
                          renderedScreenPosition: localOffset,
                          mapScale: mapScale,
                          agentSize: settings.agentSize,
                          abilitySize: settings.abilitySize,
                          isAttack: isAttack,
                        );

                        final diameterMeters = placedUtility.customDiameter;
                        if (diameterMeters == null) {
                          ref
                              .read(utilityProvider.notifier)
                              .removeUtility(placedUtility.id);
                          return;
                        }

                        final anchor = UtilityData
                            .utilityWidgets[placedUtility.type]!
                            .getAnchorPoint(
                          mapScale: mapScale,
                          diameterMeters: diameterMeters,
                        );

                        if (coordinateSystem.isAnchorOutOfBounds(
                          virtualOffset,
                          anchor,
                        )) {
                          ref
                              .read(utilityProvider.notifier)
                              .removeUtilityAsAction(placedUtility.id);
                          return;
                        }

                        final targetAgent = _hoveredPlainAgentTarget(ref);
                        if (targetAgent != null &&
                            _convertFreeUtilityToComposite(
                              ref: ref,
                              utility: placedUtility,
                              targetAgent: targetAgent,
                            )) {
                          return;
                        }

                        ref.read(utilityProvider.notifier).updatePosition(
                              coordinateSystem.anchoredDrop(
                                virtualOffset,
                                anchor,
                                CanvasSelectionLayer.viewOf(context),
                                isAttack: isAttack,
                              ),
                              placedUtility.id,
                            );
                      },
                    )
                  : PlacedCustomRectangleWidget(
                      utility: placedUtility,
                      id: placedUtility.id,
                      isAttack: isAttack,
                      onDragEnd: (details) {
                        final renderBox =
                            context.findRenderObject() as RenderBox;
                        final localOffset = renderBox.globalToLocal(
                          details.offset,
                        );
                        final virtualOffset =
                            storedUtilityPositionForRenderedScreenPosition(
                          utility: placedUtility,
                          coordinateSystem: coordinateSystem,
                          renderedScreenPosition: localOffset,
                          mapScale: mapScale,
                          agentSize: settings.agentSize,
                          abilitySize: settings.abilitySize,
                          isAttack: isAttack,
                        );

                        final widthMeters = placedUtility.customWidth;
                        final lengthMeters = placedUtility.customLength;
                        if (widthMeters == null || lengthMeters == null) {
                          ref
                              .read(utilityProvider.notifier)
                              .removeUtility(placedUtility.id);
                          return;
                        }

                        final anchor = UtilityData
                            .utilityWidgets[placedUtility.type]!
                            .getAnchorPoint(
                          mapScale: mapScale,
                          widthMeters: widthMeters,
                          rectLengthMeters: lengthMeters,
                        );

                        if (coordinateSystem.isAnchorOutOfBounds(
                          virtualOffset,
                          anchor,
                        )) {
                          ref
                              .read(utilityProvider.notifier)
                              .removeUtilityAsAction(placedUtility.id);
                          return;
                        }

                        ref.read(utilityProvider.notifier).updatePosition(
                              coordinateSystem.anchoredDrop(
                                virtualOffset,
                                anchor,
                                CanvasSelectionLayer.viewOf(context),
                                isAttack: isAttack,
                              ),
                              placedUtility.id,
                            );
                      },
                    ),
            ),
          ),
      ],
    );
  }
}

typedef LineUpMarkerSizes = ({double agent, double ability});

class LineUpOverlay extends StatelessWidget {
  const LineUpOverlay({super.key}) : transitionSizes = null;

  /// The page's lineups during a page transition, live and in exported
  /// video: out of reach, and at the transition's marker sizes instead of
  /// the page's own.
  const LineUpOverlay.inTransition({
    super.key,
    required LineUpMarkerSizes this.transitionSizes,
  });

  final LineUpMarkerSizes? transitionSizes;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Positioned.fill(child: LineUpLinePainter()),
        _LineUpAgents(transitionSizes),
        _LineUpAbilities(transitionSizes),
      ],
    );
  }
}

class _LineUpAgents extends ConsumerWidget {
  const _LineUpAgents(this.transitionSizes);

  final LineUpMarkerSizes? transitionSizes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(canvasResizeProvider);
    final origins = ref.watch(lineUpProvider.select((state) => state.origins));
    // Placement editing draws the origins it moves on its own layer.
    final edited =
        ref.watch(lineUpProvider.select((state) => state.edit?.originIds)) ??
            const <String>{};

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final origin in origins)
          if (!edited.contains(origin.id))
            if (transitionSizes case final sizes?)
              LineUpOriginAgentWidget(
                origin: origin,
                interactive: false,
                forcedAgentSize: sizes.agent,
              )
            else
              EditorEntityLayer(
                key: ValueKey('entity-${origin.id}'),
                id: origin.id,
                kind: SelectableKind.lineup,
                child: LineUpOriginAgentWidget(origin: origin),
              ),
      ],
    );
  }
}

class _LineUpAbilities extends ConsumerWidget {
  const _LineUpAbilities(this.transitionSizes);

  final LineUpMarkerSizes? transitionSizes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(canvasResizeProvider);
    final landings =
        ref.watch(lineUpProvider.select((state) => state.landings));
    // Placement editing draws the landings it moves on its own layer.
    final edited =
        ref.watch(lineUpProvider.select((state) => state.edit?.landingIds)) ??
            const <String>{};

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final landing in landings)
          if (!edited.contains(landing.id))
            if (transitionSizes case final sizes?)
              LineUpLandingAbilityWidget(
                landing: landing,
                interactive: false,
                forcedAbilitySize: sizes.ability,
              )
            else
              EditorEntityLayer(
                key: ValueKey('entity-${landing.id}'),
                id: landing.id,
                kind: SelectableKind.lineup,
                child: LineUpLandingAbilityWidget(landing: landing),
              ),
      ],
    );
  }
}
