import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/canvas_resize_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

class PlacedLineupAgentWidget extends ConsumerWidget {
  const PlacedLineupAgentWidget({
    super.key,
    required this.agent,
    required this.draggable,
    this.onDragEnd,
  });

  final PlacedAgent agent;
  final bool draggable;
  final void Function(DraggableDetails details)? onDragEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(canvasResizeProvider);
    final coordinateSystem = CoordinateSystem.instance;
    final agentSize = ref.watch(strategySettingsProvider).agentSize;
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final screenPosition = screenPositionForWidget(
      widget: agent,
      coordinateSystem: coordinateSystem,
      agentSize: agentSize,
      isAttack: isAttack,
    );

    return Positioned(
      left: screenPosition.dx,
      top: screenPosition.dy,
      child: draggable
          ? CanvasDraggable<PlacedWidget>(
              dot: agent.position +
                  CoordinateSystem.virtualToWorld(storedAgentAnchor),
              maxSimultaneousDrags: itemDragLimit(context),
              data: agent,
              dragAnchorStrategy:
                  ref.read(screenZoomProvider.notifier).zoomDragAnchorStrategy,
              feedback: Opacity(
                opacity: Settings.feedbackOpacity,
                child: ZoomTransform(
                  child: AgentWidget(
                    isAlly: agent.isAlly,
                    id: '',
                    agent: AgentData.agents[agent.type]!,
                    weapon: agent.weapon,
                  ),
                ),
              ),
              childWhenDragging: const SizedBox.shrink(),
              onDragEnd: onDragEnd,
              child: RepaintBoundary(
                child: AgentWidget(
                  isAlly: agent.isAlly,
                  id: agent.id,
                  agent: AgentData.agents[agent.type]!,
                  weapon: agent.weapon,
                  onWeaponSelected:
                      ref.read(lineUpProvider.notifier).setDraftAgentWeapon,
                ),
              ),
            )
          : IgnorePointer(
              ignoring: true,
              child: AgentWidget(
                isAlly: agent.isAlly,
                id: agent.id,
                agent: AgentData.agents[agent.type]!,
                weapon: agent.weapon,
              ),
            ),
    );
  }
}
