import 'dart:math' as math;
import 'dart:ui' show clampDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/widgets/drag_tilt_feedback.dart';
import 'package:icarus/widgets/folder_navigator.dart';

/// How long a finger rests on a card before it lifts. Shorter than
/// [kLongPressTimeout], so the hold is the card's before the long press of a
/// menu inside it.
const _liftDelay = Duration(milliseconds: 350);

/// How near the list's top or bottom edge a dragging finger scrolls it, and
/// how fast at the edge itself, in logical pixels a second.
const double _scrollEdge = 80;
const double _scrollSpeed = 1500;

/// How far above a finger the picked up card shows, so the finger doesn't
/// cover it.
const double _aboveFinger = 72;

/// A library card that can be dragged onto folders and other cards.
///
/// A mouse picks the card up as soon as it moves. A finger or a pen also
/// scrolls the library, so it has to rest on the card first: the card lifts,
/// and moving then picks it up. Letting go without moving is [onHold].
class LibraryDraggable extends StatefulWidget {
  const LibraryDraggable({
    super.key,
    required this.data,
    required this.enabled,
    required this.feedback,
    required this.onHold,
    required this.child,
    this.feedbackOpacity = 0.95,
  });

  final GridItem data;
  final bool enabled;
  final Widget feedback;
  final double feedbackOpacity;

  /// A finger held the card and let go at this point, in global coordinates.
  final ValueChanged<Offset> onHold;
  final Widget child;

  @override
  State<LibraryDraggable> createState() => _LibraryDraggableState();
}

class _LibraryDraggableState extends State<LibraryDraggable> {
  final _tilt = DragTiltController();
  bool _lifted = false;

  void _setLifted(bool lifted) {
    if (mounted) setState(() => _lifted = lifted);
  }

  Drag _hold(Offset position, GestureMultiDragStartCallback pickUp) {
    HapticFeedback.selectionClick();
    _setLifted(true);
    return _FingerDrag(
      heldAt: position,
      list: Scrollable.maybeOf(context),
      pickUp: (position) {
        _setLifted(false);
        return pickUp(position);
      },
      onLetGo: (position) {
        _setLifted(false);
        if (mounted && widget.enabled) widget.onHold(position);
      },
      onCancel: () => _setLifted(false),
    );
  }

  @override
  Widget build(BuildContext context) => _Draggable(
        data: widget.data,
        maxSimultaneousDrags: widget.enabled ? 1 : 0,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragUpdate: (details) => _tilt.addDelta(details.delta.dx),
        feedback: TiltDragFeedback(
          controller: _tilt,
          opacity: widget.feedbackOpacity,
          // A drag keeps the feedback it starts with, and only a finger's
          // starts lifted.
          child: Transform.translate(
            offset: Offset(0, _lifted ? -_aboveFinger : 0),
            child: widget.feedback,
          ),
        ),
        onFingerHold: _hold,
        child: AnimatedScale(
          scale: _lifted ? 1.05 : 1,
          duration: const Duration(milliseconds: 150),
          curve: Settings.easeOut,
          child: widget.child,
        ),
      );
}

class _Draggable extends Draggable<GridItem> {
  const _Draggable({
    required super.data,
    required super.maxSimultaneousDrags,
    required super.dragAnchorStrategy,
    required super.onDragUpdate,
    required super.feedback,
    required this.onFingerHold,
    required super.child,
  });

  final Drag Function(Offset position, GestureMultiDragStartCallback pickUp)
      onFingerHold;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      _CardDragRecognizer(super.createRecognizer(onStart))
        ..onStart = (position) => onFingerHold(position, onStart);
}

/// Drags at once with a mouse, and after a hold with anything else.
class _CardDragRecognizer extends DelayedMultiDragGestureRecognizer {
  _CardDragRecognizer(this._mouse) : super(delay: _liftDelay);

  final MultiDragGestureRecognizer _mouse;

  @override
  void addPointer(PointerDownEvent event) =>
      event.kind == PointerDeviceKind.mouse
          ? _mouse.addPointer(event)
          : super.addPointer(event);

  @override
  void dispose() {
    _mouse.dispose();
    super.dispose();
  }
}

/// A finger that has held a card: nothing is picked up until it moves further
/// than a resting finger does.
class _FingerDrag extends Drag {
  _FingerDrag({
    required this.heldAt,
    required this.list,
    required this.pickUp,
    required this.onLetGo,
    required this.onCancel,
  });

  final Offset heldAt;
  final ScrollableState? list;
  final GestureMultiDragStartCallback pickUp;
  final ValueChanged<Offset> onLetGo;
  final VoidCallback onCancel;

  late Offset _finger = heldAt;
  late final _ticker = Ticker(_onFrame);
  Duration _lastFrame = Duration.zero;
  Drag? _drag;

  @override
  void update(DragUpdateDetails details) {
    _finger += details.delta;
    if (_drag case final drag?) return drag.update(details);
    if ((_finger - heldAt).distance <= kTouchSlop) return;
    _drag = pickUp(_finger);
    if (_drag != null) _ticker.start();
  }

  void _onFrame(Duration elapsed) {
    _scrollNearEdge((elapsed - _lastFrame).inMicroseconds / 1e6);
    _lastFrame = elapsed;
    // Cards scroll by under a resting finger. The drag only looks for what it
    // is over when told of a move, and would drop on a card that has left.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _drag?.update(DragUpdateDetails(globalPosition: _finger));
    });
  }

  void _scrollNearEdge(double seconds) {
    final list = this.list;
    if (list == null || !list.mounted) return;
    final box = list.context.findRenderObject()! as RenderBox;
    final fromTop = box.globalToLocal(_finger).dy;
    final fromBottom = box.size.height - fromTop;
    final near = _scrollEdge - math.min(fromTop, fromBottom);
    if (near <= 0) return;
    final step = math.min(near / _scrollEdge, 1) * _scrollSpeed * seconds;
    final position = list.position;
    final to = clampDouble(
      position.pixels + (fromTop < fromBottom ? -step : step),
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to != position.pixels) position.jumpTo(to);
  }

  Drag? _finish() {
    _ticker.dispose();
    final drag = _drag;
    _drag = null;
    return drag;
  }

  @override
  void end(DragEndDetails details) {
    final drag = _finish();
    drag == null ? onLetGo(_finger) : drag.end(details);
  }

  @override
  void cancel() {
    final drag = _finish();
    drag == null ? onCancel() : drag.cancel();
  }
}
