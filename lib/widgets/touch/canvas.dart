import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/map_doors.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/drawing_provider.dart';
import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/widgets/drawing_painter.dart';
import 'package:icarus/widgets/editor_operation_scope.dart';
import 'package:icarus/widgets/map_door_layer.dart';
import 'package:icarus/widgets/touch/placement.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

Matrix4 touchTransform(
    Size viewport, Size area, Offset focus, Offset scene, double scale) {
  final z = scale.clamp(1.0, Settings.canvasMaxZoom);
  final size = area * z;
  double bound(double offset, double room) =>
      room >= 0 ? room / 2 : offset.clamp(room, 0.0);
  final x = bound(focus.dx - scene.dx * z, viewport.width - size.width);
  final y = bound(focus.dy - scene.dy * z, viewport.height - size.height);
  return Matrix4.identity()
    ..translateByDouble(x, y, 0, 1)
    ..scaleByDouble(z, z, z, 1);
}

enum TouchTool { select, draw, erase }

typedef TouchInput = ({
  TouchTool tool,
  bool sliding,
  TouchPlacement? placement,
  ValueChanged<SelectedItem?> select,
});

typedef _Hit = ({SelectedItem item, Offset anchor});

class TouchCanvas extends ConsumerStatefulWidget {
  const TouchCanvas(
      {super.key,
      required this.input,
      required this.viewport,
      required this.enabled,
      required this.controller,
      required this.onViewChanged,
      required this.child});
  final TouchInput input;
  final Size viewport;
  final bool enabled;
  final TransformationController controller;
  final VoidCallback onViewChanged;
  final Widget child;

  @override
  ConsumerState<TouchCanvas> createState() => _TouchCanvasState();
}

class _TouchCanvasState extends ConsumerState<TouchCanvas> {
  final _points = <int, Offset>{};
  final _scene = GlobalKey();
  final _aim = ValueNotifier<Offset?>(null);
  Offset _down = Offset.zero;
  _Hit? _hit;
  _Hit? _moveTarget;
  bool get _moving => _moveTarget != null;
  Offset _slop = Offset.zero;
  late bool _startedOnAttack;
  late PageSeen _pressedOn;
  late TouchTool _tool;
  TouchPlacement? _placement;
  PageSeen get _onScreen =>
      ref.read(strategyProvider.notifier).pageAskedOnNow();
  bool get _changed =>
      !_pressedOn.isNow(_onScreen) ||
      _startedOnAttack != _attack ||
      _tool != widget.input.tool ||
      _placement != widget.input.placement;
  bool _navigating = false;
  bool _dragging = false;
  final _erased = <SelectedItem>{};
  double get _zoom => widget.controller.value.getMaxScaleOnAxis();
  CoordinateSystem get _coordinates => CoordinateSystem.instance;
  bool get _attack => ref.read(mapProvider).isAttack;
  Size get _size => widget.viewport;
  bool get _editable =>
      widget.enabled &&
      ref.read(currentStrategyCapabilitiesProvider).canEditPages;

  late final ProviderContainer _container;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  @override
  void dispose() {
    if (_points.isNotEmpty && _dragging && !_navigating) {
      final draft = _tool == TouchTool.draw
          ? _container.read(drawingProvider).currentElement
          : null;
      final drag = _moving ? _container.read(canvasGroupDragProvider) : null;
      final erased =
          _erased.isEmpty ? null : _container.read(canvasSelectionProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (draft != null &&
            identical(draft, _container.read(drawingProvider).currentElement)) {
          _container.read(drawingProvider.notifier).cancelCurrentDrawing();
        }
        if (drag != null &&
            identical(
                drag.ids, _container.read(canvasGroupDragProvider)?.ids)) {
          _container.read(canvasGroupDragProvider.notifier).set(null);
        }
        if (erased != null &&
            identical(erased, _container.read(canvasSelectionProvider))) {
          _container.read(canvasSelectionProvider.notifier).clear();
        }
      });
    }
    _aim.dispose();
    super.dispose();
  }

  Offset _paint(Offset local) {
    final point = widget.controller.toScene(local);
    return _attack
        ? point
        : _coordinates.playAreaSize.bottomRight(Offset.zero) - point;
  }

  Offset _world(Offset local) => _coordinates.screenToCoordinate(_paint(local));

  Iterable<_Hit> _targets() sync* {
    final map = ref.read(mapProvider);
    final scale = Maps.mapScale[map.currentMap]!;
    for (final a in ref.read(agentProvider).reversed) {
      yield (
        item: (kind: SelectableKind.agent, id: a.id),
        anchor: screenAnchorForAgent(
            agent: a, coordinateSystem: _coordinates, isAttack: _attack)
      );
    }
    for (final a in ref.read(abilityProvider).reversed) {
      yield (
        item: (kind: SelectableKind.ability, id: a.id),
        anchor: screenAnchorForAbility(
            ability: a,
            coordinateSystem: _coordinates,
            mapScale: scale,
            isAttack: _attack)
      );
    }
    for (final u in ref.read(utilityProvider).reversed) {
      if (mapDoorOfRow(u, map.currentMap) != null) continue;
      final dot = u.position +
          CoordinateSystem.virtualToWorld(
              storedUtilityAnchor(utility: u, mapScale: scale));
      yield (
        item: (kind: SelectableKind.utility, id: u.id),
        anchor: _coordinates.coordinateToScreen(_coordinates.positionForSide(
            canonicalPosition: dot,
            reflectionOffset: Offset.zero,
            isAttack: _attack))
      );
    }
  }

  _Hit? _nearest(Offset local) {
    final point = widget.controller.toScene(local);
    var distance = 22 / _zoom;
    _Hit? best;
    for (final hit in _targets()) {
      final d = (hit.anchor - point).distance;
      if (d >= distance) continue;
      best = hit;
      distance = d;
    }
    if (best != null) return best;
    final canvas = _scene.currentContext!.findRenderObject() as RenderBox;
    for (final (:item, :corners)
        in ref.read(canvasItemRegistryProvider).itemsIn(canvas)) {
      if (item.kind != SelectableKind.text && item.kind != SelectableKind.image)
        continue;
      final box = Rect.fromPoints(corners.first, corners[2]);
      if (box.inflate(6 / _zoom).contains(point))
        return (item: item, anchor: box.center);
    }
    return _stroke(local);
  }

  _Hit? _stroke(Offset local) {
    final point = _world(local);
    for (final d in ref.read(drawingProvider).elements.reversed) {
      if (isNearDrawing(
          d, point, _coordinates.screenHeightToWorld(9 / _zoom))) {
        return (
          item: (kind: SelectableKind.drawing, id: d.id),
          anchor: widget.controller.toScene(local)
        );
      }
    }
    return null;
  }

  void _start(PointerDownEvent e) {
    _points[e.pointer] = e.localPosition;
    if (_points.length > 1) {
      _cancelEdit();
      _navigating = true;
      return;
    }
    _down = e.localPosition;
    _dragging = false;
    _navigating = !_editable;
    _hit = null;
    _moveTarget = null;
    _startedOnAttack = _attack;
    _pressedOn = _onScreen;
    _tool = widget.input.tool;
    _placement = widget.input.placement;
    if (_navigating ||
        widget.input.placement != null ||
        widget.input.tool != TouchTool.select) return;
    _hit = _nearest(_down);
    if (_hit case final hit?) {
      final selection = ref.read(canvasSelectionProvider);
      if (selection.contains(hit.item)) {
        _moveTarget = hit;
      } else if (selection.isNotEmpty) {
        final scene = widget.controller.toScene(_down);
        _moveTarget = _targets()
            .where((t) =>
                selection.contains(t.item) &&
                (t.anchor - scene).distance <= 22 / _zoom)
            .firstOrNull;
      }
      final holds = ref.read(editorPointersProvider.notifier);
      holds.holdEntity(e.pointer, hit.item.id);
      if (_moving) holds.holdEntity(e.pointer, _moveTarget!.item.id);
    }
  }

  void _view(Offset focus, Offset scene, double scale) {
    widget.controller.value =
        touchTransform(_size, _coordinates.playAreaSize, focus, scene, scale);
    widget.onViewChanged();
  }

  void _move(PointerMoveEvent e) {
    if (!mounted) return;
    final old = _points[e.pointer];
    if (old == null) return;
    final now = e.localPosition;
    _points[e.pointer] = now;
    if (_points.length == 2) {
      final other =
          _points.entries.firstWhere((entry) => entry.key != e.pointer).value;
      final span = (old - other).distance;
      if (span > 0)
        _view((now + other) / 2, widget.controller.toScene((old + other) / 2),
            _zoom * (now - other).distance / span);
      return;
    }
    if (_points.length != 1 || _navigating) return;
    final first = !_dragging;
    if (!_editable || _changed) {
      _cancelEdit();
      _navigating = true;
      return;
    }
    final delta = now - _down;
    if (first) {
      final slop =
          _tool == TouchTool.select && _placement == null ? kTouchSlop : 5.0;
      if (delta.distance < slop) return;
      _slop = delta * (slop / delta.distance);
      _dragging = true;
    }
    if (widget.input.placement != null) {
      _aim.value = now;
    } else if (widget.input.tool == TouchTool.draw) {
      if (first) startPenStroke(ref, _paint(_down));
      updatePenStroke(ref, _paint(now));
    } else if (widget.input.tool == TouchTool.erase) {
      _erase(now);
    } else if (_moving) {
      final hit = _moveTarget!;
      final by = (delta - _slop) / _zoom;
      final target = hit.anchor + by;
      final bounds = (Offset.zero & _coordinates.playAreaSize)
          .deflate(_coordinates.worldHeightToScreen(12));
      final clamped = Offset(target.dx.clamp(bounds.left, bounds.right),
          target.dy.clamp(bounds.top, bounds.bottom));
      ref
          .read(canvasGroupDragProvider.notifier)
          .set((ids: {hit.item.id}, by: clamped - hit.anchor));
      _aim.value = MatrixUtils.transformPoint(widget.controller.value, clamped);
    } else {
      _view(now, widget.controller.toScene(first ? _down + _slop : old), _zoom);
    }
  }

  void _erase(Offset position) {
    final hit = _stroke(position);
    if (hit != null && _erased.add(hit.item)) {
      ref.read(canvasSelectionProvider.notifier).select(_erased);
    }
  }

  void _cancelEdit() {
    _aim.value = null;
    if (_moving) ref.read(canvasGroupDragProvider.notifier).set(null);
    if (_erased.isNotEmpty) {
      _erased.clear();
      ref.read(canvasSelectionProvider.notifier).clear();
    }
    if (ref.read(drawingProvider).currentElement != null) {
      ref.read(drawingProvider.notifier).cancelCurrentDrawing();
    }
  }

  void _end(PointerEvent e) {
    if (!mounted) return;
    if (_points.remove(e.pointer) == null || _points.isNotEmpty) return;
    _aim.value = null;
    if (_navigating || e is PointerCancelEvent || !_editable || _changed) {
      _cancelEdit();
      return;
    }
    final point = e.localPosition;
    final inside = (Offset.zero & _size).contains(point);
    final selection = ref.read(canvasSelectionProvider.notifier);
    if (widget.input.placement case final placement?) {
      _place(placement, point);
    } else if (widget.input.tool == TouchTool.draw) {
      ref.read(drawingProvider.notifier).finishCurrentDrawing(_coordinates);
    } else if (widget.input.tool == TouchTool.erase) {
      _erase(point);
      selection.deleteItems(_erased);
      _erased.clear();
      selection.clear();
    } else if (!_dragging) {
      if (_hit == null) {
        final door = mapDoorAt(ref, widget.controller.toScene(_down));
        if (door != null)
          ref.read(utilityProvider.notifier).toggleMapDoor(door);
      }
      widget.input.select(_hit?.item);
    } else if (_moving) {
      final drag = ref.read(canvasGroupDragProvider);
      ref.read(canvasGroupDragProvider.notifier).set(null);
      if (inside && drag != null)
        selection.moveItems(drag.ids,
            _coordinates.screenToCoordinate(_attack ? drag.by : -drag.by));
    }
  }

  void _place(TouchPlacement placement, Offset point) {
    if (!_editable || !(Offset.zero & _size).contains(point)) return;
    final world = _world(point);
    if (!_coordinates.isOutOfBounds(world)) {
      widget.input.select(placement.place(ref, world));
    }
  }

  Offset _local(DragTargetDetails<TouchPlacement> details) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(details.offset);

  @override
  Widget build(BuildContext context) {
    final size = _coordinates.playAreaSize;
    final controller = widget.controller;
    return DragTarget<TouchPlacement>(
        onMove: (details) => _aim.value = _local(details),
        onLeave: (_) => _aim.value = null,
        onAcceptWithDetails: (details) {
          _aim.value = null;
          _place(details.data, _local(details));
        },
        builder: (context, candidates, rejected) => AbsorbPointer(
            absorbing: widget.input.sliding,
            child: ClipRect(
                child: Stack(fit: StackFit.expand, children: [
              EditorCanvasRegion(
                  child: Listener(
                key: const ValueKey('touch-canvas'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _start,
                onPointerMove: _move,
                onPointerUp: _end,
                onPointerCancel: _end,
                child: AnimatedBuilder(
                  animation: controller,
                  builder: (context, child) =>
                      Transform(transform: controller.value, child: child),
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: size.width,
                    maxWidth: size.width,
                    minHeight: size.height,
                    maxHeight: size.height,
                    child: IgnorePointer(
                      key: _scene,
                      ignoring: widget.input.placement != null ||
                          widget.input.tool != TouchTool.select,
                      child: widget.child,
                    ),
                  ),
                ),
              )),
              AnimatedBuilder(
                  animation: controller,
                  builder: (context, _) {
                    final centred = _size.width / 2;
                    if (_zoom <= 1.001 &&
                        (controller.toScene(Offset(centred, 0)).dx -
                                    size.width / 2)
                                .abs() <
                            1) return const SizedBox.shrink();
                    return Align(
                        alignment: Alignment.topRight,
                        child: Semantics(
                            label: context.l10n.touchFit,
                            child: ShadIconButton.secondary(
                              width: 44,
                              height: 44,
                              onPressed: () => _view(_size.center(Offset.zero),
                                  size.center(Offset.zero), 1),
                              icon: const Icon(LucideIcons.scan, size: 20),
                            )));
                  }),
              IgnorePointer(
                  child: ValueListenableBuilder(
                      valueListenable: _aim,
                      builder: (context, aim, _) {
                        if (aim == null || _size.shortestSide < 100)
                          return const SizedBox.shrink();
                        const radius = 41.0;
                        final centre = Offset(
                            aim.dx.clamp(radius, _size.width - radius),
                            aim.dy < 98 ? aim.dy + 76 : aim.dy - 68);
                        return Stack(children: [
                          Positioned(
                              left: centre.dx - radius,
                              top: centre.dy - radius,
                              child: RawMagnifier(
                                size: const Size.square(radius * 2),
                                magnificationScale: 2,
                                focalPointOffset: aim - centre,
                                decoration: const MagnifierDecoration(
                                    shape: CircleBorder(
                                        side: BorderSide(
                                            color: Colors.white, width: 2))),
                                child: const Center(
                                    child: Icon(LucideIcons.plus,
                                        size: 18, color: Colors.white)),
                              ))
                        ]);
                      })),
            ]))));
  }
}
