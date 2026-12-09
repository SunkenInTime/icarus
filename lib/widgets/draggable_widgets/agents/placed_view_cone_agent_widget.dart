import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/view_cone/page_occluders.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/const/weapons.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/const/utilities.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/duplicate_drag_modifier_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/draggable_widgets/ability/rotatable_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/view_cone_widget.dart';
import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/widgets/draggable_widgets/agents/agent_widget.dart';
import 'package:icarus/widgets/draggable_widgets/view_cone_drag_origin.dart';

Offset viewConeAgentCompositeAgentOffsetVirtual(double agentSize) {
  return Offset(
    ViewConeWidget.anchorPointVirtual.dx - (agentSize / 2),
    ViewConeWidget.anchorPointVirtual.dy - (agentSize / 2),
  );
}

Offset viewConeAgentCompositeAgentOffsetScreen({
  required CoordinateSystem coordinateSystem,
  required double agentSize,
}) {
  final offset = viewConeAgentCompositeAgentOffsetVirtual(agentSize);
  return Offset(
    coordinateSystem.scale(offset.dx),
    coordinateSystem.scale(offset.dy),
  );
}

Size viewConeAgentCompositeSizeVirtual(double agentSize) {
  return Size(
    ViewConeWidget.totalWidthVirtual,
    ViewConeWidget.anchorPointVirtual.dy + (agentSize / 2),
  );
}

class ViewConeAgentComposite extends ConsumerWidget {
  const ViewConeAgentComposite({
    super.key,
    required this.agent,
    required this.rotation,
    required this.length,
    this.forcedAgentSize,
    this.previousWeapon,
    this.weaponTransitionProgress = 1,
    this.applyRotation = true,
    this.clipToGeometry = true,
    this.isInteractive = true,
    this.worldOriginOverride,
    this.previewOpacity = 1,
  });

  final PlacedViewConeAgent agent;
  final double rotation;
  final double length;
  final double? forcedAgentSize;
  final WeaponType? previousWeapon;
  final double weaponTransitionProgress;
  final bool applyRotation;
  final bool clipToGeometry;
  final bool isInteractive;
  final Offset? worldOriginOverride;

  /// A drag preview fades to this. The cone paints at the alpha directly and
  /// only the small agent icon takes an opacity layer.
  final double previewOpacity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordinateSystem = CoordinateSystem.instance;
    final agentSize =
        forcedAgentSize ?? ref.watch(strategySettingsProvider).agentSize;
    final compositeSize = viewConeAgentCompositeSizeVirtual(agentSize);
    final scaledCompositeSize = Size(
      coordinateSystem.scale(compositeSize.width),
      coordinateSystem.scale(compositeSize.height),
    );
    final agentOffset = viewConeAgentCompositeAgentOffsetScreen(
      coordinateSystem: coordinateSystem,
      agentSize: agentSize,
    );
    final scaledAnchor = ViewConeWidget.anchorPointVirtual.scale(
      coordinateSystem.scaleFactor,
      coordinateSystem.scaleFactor,
    );

    Widget composite = SizedBox(
      width: scaledCompositeSize.width,
      height: scaledCompositeSize.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: ViewConeWidget(
              id: null,
              angle: UtilityData.getViewConeAngle(agent.presetType),
              rotation: rotation,
              length: length,
              worldOrigin: worldOriginOverride ??
                  (clipToGeometry
                      ? agent.position +
                          coordinateSystem.virtualOffsetToWorld(
                            storedAgentAnchor,
                          )
                      : null),
              visionElevation: agent.visionElevation,
              showCenterMarker: false,
              opacity: previewOpacity,
            ),
          ),
          Positioned(
            left: agentOffset.dx,
            top: agentOffset.dy,
            child: Transform.rotate(
              angle: -rotation,
              alignment: Alignment.center,
              child: Opacity(
                opacity: previewOpacity,
                child: AgentWidget(
                  state: agent.state,
                  isAlly: agent.isAlly,
                  id: agent.id,
                  agent: AgentData.agents[agent.type]!,
                  weapon: agent.weapon,
                  previousWeapon: previousWeapon,
                  weaponTransitionProgress: weaponTransitionProgress,
                  forcedAgentSize: agentSize,
                  isInteractive: isInteractive,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!applyRotation || rotation == 0) {
      return composite;
    }

    return Transform.rotate(
      angle: rotation,
      alignment: Alignment.topLeft,
      origin: scaledAnchor,
      child: composite,
    );
  }
}

class PlacedViewConeAgentWidget extends ConsumerStatefulWidget {
  const PlacedViewConeAgentWidget({
    super.key,
    required this.agent,
    required this.onDragEnd,
  });

  final PlacedViewConeAgent agent;
  final void Function(DraggableDetails details, String draggedId) onDragEnd;

  @override
  ConsumerState<PlacedViewConeAgentWidget> createState() =>
      _PlacedViewConeAgentWidgetState();
}

class _PlacedViewConeAgentWidgetState
    extends ConsumerState<PlacedViewConeAgentWidget> {
  Offset _rotationOrigin = Offset.zero;
  double? _localRotation;
  double? _localLength;
  bool _isDragging = false;
  String? _activeDragId;
  final _dragOrigin = ViewConeDragOrigin();

  @override
  void dispose() {
    _dragOrigin.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _localRotation = widget.agent.rotation;
    _localLength = widget.agent.length;
  }

  Offset _rotateOffset(Offset point, Offset origin, double angle) {
    final dx = point.dx - origin.dx;
    final dy = point.dy - origin.dy;

    final rotatedX = dx * math.cos(angle) - dy * math.sin(angle);
    final rotatedY = dx * math.sin(angle) + dy * math.cos(angle);

    return Offset(rotatedX + origin.dx, rotatedY + origin.dy);
  }

  @override
  Widget build(BuildContext context) {
    final coordinateSystem = CoordinateSystem.instance;
    final agents = ref.watch(agentProvider);
    final index = PlacedWidget.getIndexByID(widget.agent.id, agents);
    if (index < 0) {
      return const SizedBox.shrink();
    }

    final current = agents[index];
    if (current is! PlacedViewConeAgent) {
      return const SizedBox.shrink();
    }

    final agentSize = ref.watch(strategySettingsProvider).agentSize;
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    const anchorVirtual = ViewConeWidget.anchorPointVirtual;
    final anchorScaled = anchorVirtual.scale(
      coordinateSystem.scaleFactor,
      coordinateSystem.scaleFactor,
    );
    final compositeAgentOffset = viewConeAgentCompositeAgentOffsetScreen(
      coordinateSystem: coordinateSystem,
      agentSize: agentSize,
    );
    final agentScreenPosition = screenPositionForWidget(
      widget: current,
      coordinateSystem: coordinateSystem,
      agentSize: agentSize,
      isAttack: isAttack,
    );

    if (!_isDragging && _rotationOrigin == Offset.zero) {
      if (_localRotation != current.rotation) {
        _localRotation = current.rotation;
      }
      if (_localLength != current.length) {
        _localLength = current.length;
      }
    }

    final localRotation = _localRotation ?? current.rotation;
    final localLength = _localLength ?? current.length;
    final displayRotation = coordinateSystem.rotationForSide(
      localRotation,
      isAttack: isAttack,
    );

    return Positioned(
      left: agentScreenPosition.dx - compositeAgentOffset.dx,
      top: agentScreenPosition.dy - compositeAgentOffset.dy,
      child: RotatableWidget(
        rotation: displayRotation,
        isDragging: _isDragging,
        origin: anchorVirtual,
        buttonTop: anchorVirtual.dy - localLength - 7.5,
        buttonLeft: anchorVirtual.dx - 7.5,
        onPanStart: (_) {
          ref.read(agentProvider.notifier).updateViewConeHistory(current.id);
          final box = context.findRenderObject() as RenderBox;
          _rotationOrigin = box.localToGlobal(anchorScaled);
        },
        onPanUpdate: (details) {
          if (_rotationOrigin == Offset.zero) return;

          final delta = details.globalPosition - _rotationOrigin;
          final currentAngle = math.atan2(delta.dy, delta.dx);
          final sideRotation = currentAngle + (math.pi / 2);
          final nextRotation = coordinateSystem.rotationFromSide(
            sideRotation,
            isAttack: isAttack,
          );
          final nextLength = (coordinateSystem.normalize(delta.distance) /
                  ref.watch(screenZoomProvider))
              .clamp(ViewConeUtility.minLength, ViewConeUtility.maxLength);

          setState(() {
            _localRotation = nextRotation;
            _localLength = nextLength.toDouble();
          });
        },
        onPanEnd: (_) {
          ref.read(agentProvider.notifier).updateViewConeGeometry(
                id: current.id,
                rotation: _localRotation ?? current.rotation,
                length: _localLength ?? current.length,
              );
          setState(() {
            _rotationOrigin = Offset.zero;
          });
        },
        child: CanvasDraggable<PlacedWidget>(
          dot: current.position +
              CoordinateSystem.virtualToWorld(storedAgentAnchor),
          maxSimultaneousDrags: itemDragLimit(context),
          data: current,
          dragAnchorStrategy: (draggable, context, position) {
            _dragOrigin.start(
                origin: current.position +
                    coordinateSystem.virtualOffsetToWorld(storedAgentAnchor),
                coordinates: coordinateSystem,
                zoom: ref.read(screenZoomProvider),
                isAttack: isAttack);
            final renderObject = context.findRenderObject()! as RenderBox;
            final rotatedPosition = _rotateOffset(
              renderObject.globalToLocal(position),
              anchorScaled,
              displayRotation,
            );

            return ref
                .read(screenZoomProvider.notifier)
                .zoomOffset(rotatedPosition);
          },
          // No Opacity wrapper: the cone paints at the preview alpha itself,
          // so the engine does not composite the whole preview offscreen on
          // every drag frame.
          feedback: SightBlockersScope(
            blockers: SightBlockersScope.of(context),
            child: ZoomTransform(
            child: ValueListenableBuilder<Offset?>(
              valueListenable: _dragOrigin,
              builder: (context, origin, child) => ViewConeAgentComposite(
                agent: current,
                rotation: displayRotation,
                length: localLength,
                forcedAgentSize: agentSize,
                worldOriginOverride: origin,
                isInteractive: false,
                previewOpacity: Settings.feedbackOpacity,
              ),
            ),
          )),
          childWhenDragging: const SizedBox.shrink(),
          onDragUpdate: _dragOrigin.update,
          onDragStarted: () {
            final shouldDuplicate = ref.read(duplicateDragModifierProvider);
            final duplicateId = shouldDuplicate
                ? ref.read(agentProvider.notifier).duplicateAgentAt(
                      sourceId: current.id,
                      position: current.position,
                    )
                : null;
            setState(() {
              _isDragging = true;
              _activeDragId = duplicateId ?? current.id;
            });
          },
          onDragEnd: (details) {
            _dragOrigin.end();
            final dragId = _activeDragId ?? current.id;
            setState(() {
              _isDragging = false;
              _activeDragId = null;
            });
            widget.onDragEnd(details, dragId);
          },
          child: ViewConeAgentComposite(
            agent: current,
            rotation: displayRotation,
            length: localLength,
            forcedAgentSize: agentSize,
            applyRotation: false,
          ),
        ),
      ),
    );
  }
}
