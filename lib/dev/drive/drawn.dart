part of 'drive.dart';

/// Whether a player can see something: it is shown, something solid is drawn
/// over it, or it isn't on the screen.
enum _Sight { shown, covered, away }

/// What is drawn where, and in which order. The shade behind a dialog and
/// other see-through layers cover nothing, and neither do tooltips.
final class _Drawn {
  _Drawn(this._tooltips) {
    final view = RendererBinding.instance.renderViews.first;
    view.visitChildren((child) => _visit(child, Offset.zero & view.size, 1));
  }

  final Set<RenderObject> _tooltips;
  final _clips = <RenderObject, Rect>{};
  final _ends = <RenderObject, int>{};
  final _solid = <(int, Rect)>[];
  var _count = 0;

  void _visit(RenderObject node, Rect clip, double around) {
    if (_tooltips.contains(node)) return;
    if (node is RenderOffstage && node.offstage) return;
    final opacity = around *
        switch (node) {
          RenderOpacity(:final opacity) => opacity,
          RenderAnimatedOpacity(:final opacity) => opacity.value,
          _ => 1,
        };
    if (opacity == 0) return;
    final order = _count++;
    _clips[node] = clip;
    if (node is RenderBox && node.hasSize) {
      final over = _rectOf(node).intersect(clip);
      if (over.width > 0 && over.height > 0 && _fill(node) * opacity > 0.9) {
        _solid.add((order, over));
      }
    }
    var i = 0;
    node.visitChildren((child) {
      // It keeps all of its children and shows one.
      if (node is RenderIndexedStack && i++ != node.index) return;
      var inner = clip;
      if (node.describeApproximatePaintClip(child) case final own?) {
        inner = clip.intersect(
          MatrixUtils.transformRect(node.getTransformTo(null), own),
        );
        if (inner.width <= 0 || inner.height <= 0) return;
      }
      _visit(child, inner, opacity);
    });
    _ends[node] = _count;
  }

  /// How solid the background [node] draws is, from 0 to 1.
  static double _fill(RenderBox node) =>
      switch (node) {
        RenderDecoratedBox(decoration: BoxDecoration(:final color)) => color,
        RenderDecoratedBox(decoration: ShapeDecoration(:final color)) => color,
        RenderPhysicalModel(:final color) => color,
        RenderPhysicalShape(:final color) => color,
        RenderProxyBoxWithHitTestBehavior()
            when '${node.runtimeType}' == '_RenderColoredBox' =>
          (node as dynamic).color as Color,
        _ => null,
      }
          ?.a ??
      0;

  /// Whether a player sees [box], or the point [at] of it. A sliver of a row
  /// at the edge of its list isn't enough.
  _Sight sightOf(RenderObject box, {Offset? at}) {
    final clip = _clips[box];
    if (clip == null) return _Sight.away;
    var point = at;
    if (point == null) {
      final whole = _rectOf(box as RenderBox);
      final shown = whole.intersect(clip);
      if (shown.width < math.min(whole.width / 2, 10) ||
          shown.height < math.min(whole.height / 2, 10)) {
        return _Sight.away;
      }
      point = shown.center;
    } else if (!clip.contains(point)) {
      return _Sight.away;
    }
    return _solid
            .any((over) => over.$1 >= _ends[box]! && over.$2.contains(point!))
        ? _Sight.covered
        : _Sight.shown;
  }
}
