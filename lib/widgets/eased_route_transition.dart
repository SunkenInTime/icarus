import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:icarus/const/settings.dart';

/// A route's fade, with an optional grow from [scaleFrom], on
/// [Settings.easeOut] both ways in and out.
///
/// It holds one [CurvedAnimation] for the route's life: a CurvedAnimation
/// keeps its forward curve when a route is popped mid-entry, so the motion
/// turns around smoothly; a new one built on the way out would jump to the
/// exit curve.
class EasedRouteTransition extends StatefulWidget {
  const EasedRouteTransition({
    super.key,
    required this.animation,
    required this.child,
    this.scaleFrom,
    this.leavesAsLastSeen = false,
  });

  final Animation<double> animation;
  final Widget child;
  final double? scaleFrom;

  /// Shows the route's last frame while it leaves. The editor closes its
  /// strategy before its route has gone, and what is drawn from that state
  /// (the map's colours, the panels a reader has) would change on the way out.
  final bool leavesAsLastSeen;

  @override
  State<EasedRouteTransition> createState() => _EasedRouteTransitionState();
}

class _EasedRouteTransitionState extends State<EasedRouteTransition> {
  late CurvedAnimation _eased = _ease(widget.animation);
  final _content = GlobalKey();
  bool _drawn = false;
  ui.Image? _lastFrame;

  @override
  void initState() {
    super.initState();
    if (!widget.leavesAsLastSeen) return;
    widget.animation.addStatusListener(_onStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _drawn = true);
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse || _lastFrame != null) return;
    final content = _content.currentContext?.findRenderObject();
    if (!_drawn || content is! RenderRepaintBoundary) return;
    var changedSinceDrawn = false;
    assert(() {
      changedSinceDrawn = content.debugNeedsPaint;
      return true;
    }());
    // Only debug builds refuse to picture a frame that is about to change.
    if (changedSinceDrawn) return;
    setState(() {
      _lastFrame = content.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
    });
  }

  static CurvedAnimation _ease(Animation<double> parent) => CurvedAnimation(
        parent: parent,
        curve: Settings.easeOut,
        reverseCurve: Settings.easeOut.flipped,
      );

  @override
  void didUpdateWidget(EasedRouteTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      if (widget.leavesAsLastSeen) {
        oldWidget.animation.removeStatusListener(_onStatus);
        widget.animation.addStatusListener(_onStatus);
      }
      _eased.dispose();
      _eased = _ease(widget.animation);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    _lastFrame?.dispose();
    _eased.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaleFrom = widget.scaleFrom;
    final child = widget.leavesAsLastSeen ? _asLastSeen() : widget.child;
    return FadeTransition(
      opacity: _eased,
      child: scaleFrom == null
          ? child
          : ScaleTransition(
              scale: Tween<double>(begin: scaleFrom, end: 1).animate(_eased),
              child: child,
            ),
    );
  }

  /// The content stays mounted under its last frame: it still has a close to
  /// finish.
  Widget _asLastSeen() => Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: _lastFrame != null,
            child: RepaintBoundary(key: _content, child: widget.child),
          ),
          if (_lastFrame case final frame?)
            RawImage(image: frame, fit: BoxFit.fill),
        ],
      );
}
