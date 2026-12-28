import 'package:icarus/widgets/context_menu_region.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_widget_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/abilities.dart';
import 'package:icarus/const/ability_vision.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/duplicate_drag_modifier_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/widgets/canvas_draggable.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_visibility_context_menu.dart';
import 'package:icarus/widgets/draggable_widgets/ability/ability_vision_cone_composite.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_deadlock_barrier_mesh_widget.dart';
import 'package:icarus/widgets/draggable_widgets/ability/placed_wall.dart';
import 'package:icarus/widgets/draggable_widgets/ability/rotatable_widget.dart';
import 'package:icarus/widgets/draggable_widgets/utilities/view_cone_widget.dart';
import 'package:icarus/widgets/draggable_widgets/view_cone_drag_origin.dart';
import 'dart:math' as math;

import 'package:icarus/widgets/draggable_widgets/zoom_transform.dart';
import 'package:icarus/view_cone/page_occluders.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';

bool _shouldShowRotatableHandle(
  Ability ability,
  AbilityVisualState visualState,
) {
  return switch (ability) {
    CircleAbility() => ability.hasInnerRange
        ? visualState.showRangeOutline ||
            visualState.showInnerOutline ||
            visualState.showInnerFill
        : visualState.showRangeOutline || visualState.showRangeFill,
    SectorCircleAbility() => ability.hasInnerRange
        ? visualState.showRangeOutline ||
            visualState.showInnerOutline ||
            visualState.showInnerFill
        : visualState.showRangeOutline || visualState.showRangeFill,
    ResizableSquareAbility() => visualState.showRangeFill,
    SquareAbility() => visualState.showRangeFill,
    CenterSquareAbility() => visualState.showRangeFill,
    RotatableImageAbility() => true,
    _ => visualState.showRangeFill,
  };
}

class PlacedAbilityWidget extends ConsumerStatefulWidget {
  final PlacedAbility ability;
  final void Function(DraggableDetails details, String draggedId) onDragEnd;
  final String id;
  final PlacedWidget data;
  final double rotation;
  final double length;
  final bool isLineUp;
  const PlacedAbilityWidget({
    super.key,
    required this.ability,
    required this.onDragEnd,
    required this.id,
    required this.data,
    required this.rotation,
    required this.length,
    this.isLineUp = false,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _PlacedAbilityWidgetState();
}

class _PlacedAbilityWidgetState extends ConsumerState<PlacedAbilityWidget> {
  Offset rotationOrigin = Offset.zero;

  Offset lengthOrigin = Offset.zero;
  GlobalKey globalKey = GlobalKey();

  double? localRotation;
  double? localLength;
  bool isDragging = false;
  String? _activeDragId;
  final _dragOrigin = ViewConeDragOrigin();
  ProviderContainer? _container;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container ??= ProviderScope.containerOf(context, listen: false);
  }

  @override
  void dispose() {
    // Flutter skips onDragEnd once the Draggable has gone, which would leave
    // the wall hidden for good.
    if (_activeDragId case final id?) {
      final container = _container!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        container.read(wallCarriedProvider.notifier).drop(id);
      });
    }
    _dragOrigin.dispose();
    super.dispose();
  }

  double _resolvedLengthFor(PlacedAbility ability, double rawLength) {
    final abilityData = ability.data.abilityData;
    if (abilityData is ResizableSquareAbility) {
      return abilityData.resolveLength(rawLength);
    }

    return rawLength;
  }

  @override
  void initState() {
    super.initState();
    localRotation ??= widget.rotation;
    localLength ??= _resolvedLengthFor(widget.ability, widget.length);
  }

  Offset rotateOffset(Offset point, Offset origin, double angle) {
    final dx = point.dx - origin.dx;
    final dy = point.dy - origin.dy;

    final rotatedX = dx * math.cos(angle) - dy * math.sin(angle);
    final rotatedY = dx * math.sin(angle) + dy * math.cos(angle);

    return Offset(rotatedX + origin.dx, rotatedY + origin.dy);
  }

  void _startDrag(Offset dot, bool isAttack) => _dragOrigin.start(
        origin: dot,
        coordinates: CoordinateSystem.instance,
        zoom: ref.read(screenZoomProvider),
        isAttack: isAttack,
      );

  int? _dragLimit(PlacedAbility ability) =>
      itemDragLimit(context) ?? (blocksSight(ability.data) ? 1 : null);

  Widget _heldWhileOnPage(PlacedAbility held, Widget preview) {
    if (!blocksSight(held.data)) return preview;
    return Consumer(
      child: preview,
      builder: (context, ref, preview) => ref.watch(abilityProvider.select(
              (abilities) => abilities.any((ability) => ability.id == held.id)))
          ? preview!
          : const SizedBox.shrink(),
    );
  }

  void _endDrag(DraggableDetails details, String id) {
    _dragOrigin.end();
    widget.onDragEnd(details, id);
  }

  Widget _blockingAsDrawn({
    required PlacedAbility saved,
    required Offset dot,
    required double mapScale,
    required bool isAttack,
    required Widget child,
  }) {
    if (widget.isLineUp || !blocksSight(saved.data)) return child;
    final carried = carriedBySelection(context);
    final draft = ref.watch(wallDraftProvider
        .select((draft) => draft?.id == saved.id ? draft!.path : null));
    return ValueListenableBuilder<Offset?>(
      valueListenable: _dragOrigin,
      child: child,
      builder: (context, _, child) {
        final dragged = _dragOrigin.anchorSeenFrom(isAttack: isAttack);
        final turn = dragged == null
            ? 0.0
            : _dragOrigin.turnSeenFrom(isAttack: isAttack);
        final position = dragged != null
            ? saved.position + dragged - dot
            : carried != null
                ? saved.position +
                    selectionDragInWorld(carried, isAttack: isAttack)
                : saved.position;
        return SightBlocker(
          block: sightBlockOf(
            saved.copyWith(
              position: position,
              rotation: localRotation! + turn,
              wallPath: draft,
            ),
            mapScale: mapScale,
          ),
          child: child!,
        );
      },
    );
  }

  /// Looks the ability up now, not at build: a teammate's change may have
  /// moved it in the list while the handle was held.
  void _commitRotation() {
    final index =
        PlacedWidget.getIndexByID(widget.id, ref.read(abilityProvider));
    if (index < 0) return;
    ref
        .read(abilityProvider.notifier)
        .updateRotation(index, localRotation!, localLength ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    final coordinateSystem = CoordinateSystem.instance;

    final abilitySize = ref.watch(strategySettingsProvider).abilitySize;
    final abilityData = widget.ability.data.abilityData;

    if (localRotation == null || abilityData == null) {
      return const SizedBox.shrink();
    }

    final index = PlacedWidget.getIndexByID(
      widget.id,
      ref.watch(abilityProvider),
    );
    final bool isAlly = widget.ability.isAlly;

    final abilityRef = widget.isLineUp
        ? ref.watch(lineUpProvider).placement!.draftAbility!
        : index >= 0
            ? ref.watch(abilityProvider)[index]
            : widget.ability;
    final currentMap =
        ref.watch(mapProvider.select((state) => state.currentMap));
    final mapScale = Maps.mapScale[currentMap] ?? 1;
    final isAttack = ref.watch(mapProvider.select((state) => state.isAttack));
    final ContextMenuItemsBuilder? contextMenuItems = widget.isLineUp
        ? null
        : (context) =>
            buildAbilityContextMenuItems(ref, abilityRef, context: context);
    final dot = abilityRef.position +
        CoordinateSystem.virtualToWorld(
          storedAbilityAnchor(ability: abilityData, mapScale: mapScale),
        );

    if (abilityData is DeadlockBarrierMeshAbility) {
      return PlacedDeadlockBarrierMeshWidget(
        ability: abilityRef,
        onDragEnd: widget.onDragEnd,
        id: widget.id,
        data: widget.data,
        isLineUp: widget.isLineUp,
        contextMenuItems: contextMenuItems,
      );
    }

    //Linking the local rotation with global rotation for things like undo redo
    if (!widget.isLineUp) {
      if (abilityRef.rotation != localRotation! &&
          rotationOrigin == Offset.zero) {
        localRotation = ref.read(abilityProvider)[index].rotation;
      }

      if (abilityRef.length != localLength! && rotationOrigin == Offset.zero) {
        localLength = _resolvedLengthFor(
          ref.read(abilityProvider)[index],
          ref.read(abilityProvider)[index].length,
        );
      }

      if (index < 0) {
        return CanvasDraggable<PlacedWidget>(
          dot: dot,
          maxSimultaneousDrags: itemDragLimit(context),
          dragAnchorStrategy:
              ref.read(screenZoomProvider.notifier).zoomDragAnchorStrategy,
          data: widget.data,
          feedback: Opacity(
            opacity: Settings.feedbackOpacity,
            child: ZoomTransform(
              child: widget.ability.data.abilityData!.createWidget(
                id: null,
                isAlly: isAlly,
                mapScale: mapScale,
                armLengthsMeters: widget.ability.armLengthsMeters,
                visualState: widget.ability.visualState,
                rangeOpacityPercent: widget.ability.rangeOpacityPercent,
                watchMouse: false,
              ),
            ),
          ),
          childWhenDragging: const SizedBox.shrink(),
          onDragEnd: (details) => widget.onDragEnd(details, widget.id),
          child: EditorItemOutline(
            child: widget.ability.data.abilityData!.createWidget(
              id: widget.id,
              isAlly: isAlly,
              mapScale: mapScale,
              armLengthsMeters: widget.ability.armLengthsMeters,
              visualState: widget.ability.visualState,
              rangeOpacityPercent: widget.ability.rangeOpacityPercent,
              watchMouse: true,
              contextMenuItems: contextMenuItems,
            ),
          ),
        );
      }
    }

    final displayRotation = coordinateSystem.rotationForSide(
      localRotation!,
      isAttack: isAttack,
    );

    final visionSpec = AbilityVisionConeSpec.forAbility(abilityRef.data);
    if (!widget.isLineUp &&
        visionSpec != null &&
        abilityRef.visualState.showVisionCone) {
      return _buildVisionConeAbility(
        visionSpec: visionSpec,
        abilityRef: abilityRef,
        abilityData: abilityData,
        contextMenuItems: contextMenuItems,
        coordinateSystem: coordinateSystem,
        mapScale: mapScale,
        abilitySize: abilitySize,
        isAttack: isAttack,
        index: index,
        isAlly: isAlly,
      );
    }

    if (isRotatable(abilityData)) {
      final screenPosition = screenPositionForWidget(
        widget: widget.ability,
        coordinateSystem: coordinateSystem,
        mapScale: mapScale,
        abilitySize: abilitySize,
        isAttack: isAttack,
      );
      final isCenterSquare = abilityData is CenterSquareAbility;
      final isResizableSquare = abilityData is ResizableSquareAbility;
      final double? buttonTop;
      if (isCenterSquare) {
        buttonTop = abilityData
                .getAnchorPoint(mapScale: mapScale, abilitySize: abilitySize)
                .dy -
            abilitySize -
            30;
      } else if (isResizableSquare) {
        final resizeWidget = abilityData;
        final resolvedLength = resizeWidget.resolveLength(localLength ?? 0);

        final double clampedLength = resizeWidget.height -
            resolvedLength.clamp(resizeWidget.minLength, resizeWidget.height);

        final double anchorLength = (clampedLength * mapScale);

        buttonTop = anchorLength;
      } else {
        buttonTop = null;
      }
      final drawn = Positioned(
        left: screenPosition.dx,
        top: screenPosition.dy,
        child: RotatableWidget(
          buttonTop: buttonTop,
          rotation: displayRotation,
          isDragging: isDragging,
          showHandle: _shouldShowRotatableHandle(
            abilityData,
            abilityRef.visualState,
          ),
          origin: abilityData.getAnchorPoint(
            mapScale: mapScale,
            abilitySize: abilitySize,
          ),
          onPanStart: (details) {

            final box = context.findRenderObject() as RenderBox;
            final bottomCenter = abilityData
                .getAnchorPoint(mapScale: mapScale, abilitySize: abilitySize)
                .scale(
                  coordinateSystem.scaleFactor,
                  coordinateSystem.scaleFactor,
                );

            rotationOrigin = box.localToGlobal(bottomCenter);
            if (isResizableSquare) {
              final resizeAbility = abilityData;
              lengthOrigin = box.localToGlobal(
                resizeAbility.getLengthAnchor(mapScale, abilitySize).scale(
                      coordinateSystem.scaleFactor,
                      coordinateSystem.scaleFactor,
                    ),
              );
            }
          },
          onPanUpdate: (details) {
            if (rotationOrigin == Offset.zero) return;

            final currentPosition = details.globalPosition;

            final Offset currentPositionNormalized =
                (currentPosition - rotationOrigin);

            double currentAngle = math.atan2(
              currentPositionNormalized.dy,
              currentPositionNormalized.dx,
            );

            final sideRotation = currentAngle + (math.pi / 2);
            final newRotation = coordinateSystem.rotationFromSide(
              sideRotation,
              isAttack: isAttack,
            );

            setState(() {
              localRotation = newRotation;
            });
            if (isResizableSquare) {
              final Offset currentPosLength = (currentPosition -
                  rotateOffset(lengthOrigin, rotationOrigin, sideRotation));
              double currentLength =
                  coordinateSystem.normalize(currentPosLength.distance) /
                      mapScale /
                      ref.read(screenZoomProvider);

              setState(() {
                localLength = currentLength;
              });
            }
          },
          onPanEnd: (details) {
            if (widget.isLineUp) {
              ref.read(lineUpProvider.notifier).updateDraftAbilityGeometry(
                    rotation: localRotation!,
                    length: localLength ?? 0,
                  );
            } else {
              _commitRotation();
            }

            setState(() {
              rotationOrigin = Offset.zero;
              lengthOrigin = Offset.zero;
            });
          },
          child: CanvasDraggable<PlacedWidget>(
            dot: dot,
            maxSimultaneousDrags: _dragLimit(abilityRef),
            data: widget.data,
            dragAnchorStrategy: (draggable, context, position) {
              _startDrag(dot, isAttack);
              final RenderBox renderObject =
                  context.findRenderObject()! as RenderBox;
              final anchorPoint = abilityData
                  .getAnchorPoint(mapScale: mapScale, abilitySize: abilitySize)
                  .scale(
                    coordinateSystem.scaleFactor,
                    coordinateSystem.scaleFactor,
                  );
              Offset rotatedPos = rotateOffset(
                renderObject.globalToLocal(position),
                anchorPoint,
                displayRotation,
              );

              return ref
                  .read(screenZoomProvider.notifier)
                  .zoomOffset(rotatedPos);
            },
            feedback: _heldWhileOnPage(
                abilityRef,
                Opacity(
                  opacity: Settings.feedbackOpacity,
                  child: ZoomTransform.rotated(
                    rotation: displayRotation,
                    rotationOrigin: abilityData
                        .getAnchorPoint(
                          mapScale: mapScale,
                          abilitySize: abilitySize,
                        )
                        .scale(
                          coordinateSystem.scaleFactor,
                          coordinateSystem.scaleFactor,
                        ),
                    child: abilityData.createWidget(
                      id: widget.id,
                      isAlly: isAlly,
                      mapScale: mapScale,
                      rotation: displayRotation,
                      length: localLength!,
                      armLengthsMeters: abilityRef.armLengthsMeters,
                      visualState: abilityRef.visualState,
                      rangeOpacityPercent: abilityRef.rangeOpacityPercent,
                      watchMouse: false,
                    ),
                  ),
                )),
            childWhenDragging: const SizedBox.shrink(),
            onDragUpdate: _dragOrigin.update,
            onDragStarted: () {
              final shouldDuplicate =
                  !widget.isLineUp && ref.read(duplicateDragModifierProvider);
              final duplicateId = shouldDuplicate
                  ? ref.read(abilityProvider.notifier).duplicateAbilityAt(
                        sourceId: abilityRef.id,
                        position: abilityRef.position,
                      )
                  : null;
              setState(() {
                isDragging = true;
                _activeDragId = duplicateId ?? abilityRef.id;
              });
            },
            onDragEnd: (DraggableDetails details) {
              final dragId = _activeDragId ?? abilityRef.id;
              setState(() {
                isDragging = false;
                _activeDragId = null;
              });
              _endDrag(details, dragId);
            },
            child: EditorItemOutline(
              child: abilityData.createWidget(
                id: widget.id,
                isAlly: isAlly,
                mapScale: mapScale,
                rotation: displayRotation,
                length: localLength!,
                armLengthsMeters: abilityRef.armLengthsMeters,
                visualState: abilityRef.visualState,
                rangeOpacityPercent: abilityRef.rangeOpacityPercent,
                watchMouse: true,
                contextMenuItems: contextMenuItems,
              ),
            ),
          ),
        ),
      );
      return _blockingAsDrawn(
        saved: abilityRef,
        dot: dot,
        mapScale: mapScale,
        isAttack: isAttack,
        child: drawn,
      );
    }
    final screenPosition = screenPositionForWidget(
      widget: widget.ability,
      coordinateSystem: coordinateSystem,
      mapScale: mapScale,
      abilitySize: abilitySize,
      isAttack: isAttack,
    );
    final glyphRotation = drawsGlyphRotation(abilityRef)
        ? coordinateSystem.rotationForSide(
            uprightGlyphRotation(localRotation!, isAttack: isAttack),
            isAttack: isAttack,
          )
        : null;
    final drawn = Positioned(
      left: screenPosition.dx,
      top: screenPosition.dy,
      child: CanvasDraggable<PlacedWidget>(
        dot: dot,
        maxSimultaneousDrags: _dragLimit(abilityRef),
        dragAnchorStrategy: (draggable, context, position) {
          _startDrag(dot, isAttack);
          return ref
              .read(screenZoomProvider.notifier)
              .zoomDragAnchorStrategy(draggable, context, position);
        },
        data: widget.data,
        feedback: _heldWhileOnPage(
              abilityRef,
              Opacity(
          opacity: Settings.feedbackOpacity,
          child: ZoomTransform(
            child: WallFeedback(
              ability: abilityRef,
              child: widget.ability.data.abilityData!.createWidget(
                id: null,
                isAlly: isAlly,
                mapScale: mapScale,
                rotation: glyphRotation,
                armLengthsMeters: widget.ability.armLengthsMeters,
                visualState: widget.ability.visualState,
                rangeOpacityPercent: widget.ability.rangeOpacityPercent,
                watchMouse: false,
              ),
            ),
          ),
        )),
        childWhenDragging: const SizedBox.shrink(),
        onDragUpdate: _dragOrigin.update,
        onDragStarted: () {
          final shouldDuplicate =
              !widget.isLineUp && ref.read(duplicateDragModifierProvider);
          final duplicateId = shouldDuplicate
              ? ref.read(abilityProvider.notifier).duplicateAbilityAt(
                    sourceId: abilityRef.id,
                    position: abilityRef.position,
                  )
              : null;
          setState(() {
            _activeDragId = duplicateId ?? abilityRef.id;
          });
          ref.read(wallCarriedProvider.notifier).carry(_activeDragId!);
        },
        onDragEnd: (details) {
          final dragId = _activeDragId ?? abilityRef.id;
          setState(() {
            _activeDragId = null;
          });
          _endDrag(details, dragId);
          ref.read(wallCarriedProvider.notifier).drop(dragId);
        },
        child: EditorItemOutline(
          child: widget.ability.data.abilityData!.createWidget(
            id: widget.id,
            isAlly: isAlly,
            mapScale: mapScale,
            rotation: glyphRotation,
            armLengthsMeters: widget.ability.armLengthsMeters,
            visualState: abilityRef.visualState,
            rangeOpacityPercent: abilityRef.rangeOpacityPercent,
            watchMouse: true,
            contextMenuItems: contextMenuItems,
          ),
        ),
      ),
    );
    return _blockingAsDrawn(
      saved: abilityRef,
      dot: dot,
      mapScale: mapScale,
      isAttack: isAttack,
      child: drawn,
    );
  }

  Widget _buildVisionConeAbility({
    required AbilityVisionConeSpec visionSpec,
    required PlacedAbility abilityRef,
    required Ability abilityData,
    required ContextMenuItemsBuilder? contextMenuItems,
    required CoordinateSystem coordinateSystem,
    required double mapScale,
    required double abilitySize,
    required bool isAttack,
    required int index,
    required bool isAlly,
  }) {
    final screenPosition = screenPositionForWidget(
      widget: abilityRef,
      coordinateSystem: coordinateSystem,
      mapScale: mapScale,
      abilitySize: abilitySize,
      isAttack: isAttack,
    );
    final displayRotation = coordinateSystem.rotationForSide(
      localRotation!,
      isAttack: isAttack,
    );
    const coneAnchor = ViewConeWidget.anchorPointVirtual;
    final scaledConeAnchor = coneAnchor.scale(
      coordinateSystem.scaleFactor,
      coordinateSystem.scaleFactor,
    );
    final childOffset = abilityVisionConeChildOffsetScreen(
      coordinateSystem: coordinateSystem,
      ability: abilityData,
      mapScale: mapScale,
      abilitySize: abilitySize,
    );
    final resolvedLength = visionSpec.resolveLength(
      storedLength: localLength ?? 0,
      mapScale: mapScale,
    );
    final dot = abilityRef.position +
        CoordinateSystem.virtualToWorld(
          storedAbilityAnchor(ability: abilityData, mapScale: mapScale),
        );

    Widget buildAbilityChild({required bool watchMouse}) {
      return abilityData.createWidget(
        id: watchMouse ? widget.id : null,
        isAlly: isAlly,
        mapScale: mapScale,
        armLengthsMeters: abilityRef.armLengthsMeters,
        visualState: abilityRef.visualState,
        rangeOpacityPercent: abilityRef.rangeOpacityPercent,
        watchMouse: watchMouse,
        contextMenuItems: watchMouse ? contextMenuItems : null,
      );
    }

    return Positioned(
      left: screenPosition.dx - childOffset.dx,
      top: screenPosition.dy - childOffset.dy,
      child: RotatableWidget(
        rotation: displayRotation,
        isDragging: isDragging,
        origin: coneAnchor,
        buttonTop: coneAnchor.dy - resolvedLength - 7.5,
        buttonLeft: coneAnchor.dx - 7.5,
        onPanStart: (_) {
          final box = context.findRenderObject() as RenderBox;
          rotationOrigin = box.localToGlobal(scaledConeAnchor);
        },
        onPanUpdate: (details) {
          if (rotationOrigin == Offset.zero) return;

          final delta = details.globalPosition - rotationOrigin;
          final sideRotation = math.atan2(delta.dy, delta.dx) + (math.pi / 2);
          final nextRotation = coordinateSystem.rotationFromSide(
            sideRotation,
            isAttack: isAttack,
          );
          final nextLength = visionSpec.storedLengthFromRendered(
            renderedLength: coordinateSystem.normalize(delta.distance) /
                ref.read(screenZoomProvider),
            mapScale: mapScale,
          );

          setState(() {
            localRotation = nextRotation;
            localLength = nextLength;
          });
        },
        onPanEnd: (_) {
          _commitRotation();
          setState(() {
            rotationOrigin = Offset.zero;
          });
        },
        child: CanvasDraggable<PlacedWidget>(
          dot: dot,
          maxSimultaneousDrags: itemDragLimit(context),
          data: widget.data,
          dragAnchorStrategy: (draggable, context, position) {
            _dragOrigin.start(
                origin: abilityRef.position +
                    coordinateSystem.virtualOffsetToWorld(storedAbilityAnchor(
                        ability: abilityData, mapScale: mapScale)),
                coordinates: coordinateSystem,
                zoom: ref.read(screenZoomProvider),
                isAttack: isAttack);
            final renderObject = context.findRenderObject()! as RenderBox;
            final rotatedPosition = rotateOffset(
              renderObject.globalToLocal(position),
              scaledConeAnchor,
              displayRotation,
            );

            return ref
                .read(screenZoomProvider.notifier)
                .zoomOffset(rotatedPosition);
          },
          feedback: SightBlockersScope(
            blockers: SightBlockersScope.of(context),
            child: Opacity(
            opacity: Settings.feedbackOpacity,
            child: ZoomTransform(
              child: ValueListenableBuilder<Offset?>(
                valueListenable: _dragOrigin,
                builder: (context, origin, child) => AbilityVisionConeComposite(
                  ability: abilityRef,
                  spec: visionSpec,
                  rotation: displayRotation,
                  length: localLength ?? 0,
                  mapScale: mapScale,
                  abilitySize: abilitySize,
                  worldOriginOverride: origin,
                  child: buildAbilityChild(watchMouse: false),
                ),
              ),
            ),
          )),
          childWhenDragging: const SizedBox.shrink(),
          onDragUpdate: _dragOrigin.update,
          onDragStarted: () {
            final shouldDuplicate = ref.read(duplicateDragModifierProvider);
            final duplicateId = shouldDuplicate
                ? ref.read(abilityProvider.notifier).duplicateAbilityAt(
                      sourceId: abilityRef.id,
                      position: abilityRef.position,
                    )
                : null;
            setState(() {
              isDragging = true;
              _activeDragId = duplicateId ?? abilityRef.id;
            });
          },
          onDragEnd: (details) {
            _dragOrigin.end();
            final dragId = _activeDragId ?? abilityRef.id;
            setState(() {
              isDragging = false;
              _activeDragId = null;
            });
            widget.onDragEnd(details, dragId);
          },
          child: EditorItemOutline(
            child: AbilityVisionConeComposite(
              ability: abilityRef,
              spec: visionSpec,
              rotation: displayRotation,
              length: localLength ?? 0,
              mapScale: mapScale,
              abilitySize: abilitySize,
              applyRotation: false,
              child: buildAbilityChild(watchMouse: true),
            ),
          ),
        ),
      ),
    );
  }
}
