import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class NearView extends ChangeNotifier {
  NearView(this._camera) {
    _camera.addListener(_cameraMoved);
  }

  static const _spareShareOfView = 0.25;

  final ValueListenable<Matrix4> _camera;
  var _scale = 1.0;

  Size? _view;
  set view(Size value) {
    if (value == _view) return;
    _view = value;
    _area = _areaNearView();
    notifyListeners();
  }

  Rect? _area;
  Rect? get area => _area;

  Rect? _inView() {
    final view = _view;
    if (view == null) return null;
    return MatrixUtils.transformRect(
      Matrix4.inverted(_camera.value),
      Offset.zero & view,
    );
  }

  Rect? _areaNearView() {
    final inView = _inView();
    _scale = _camera.value.getMaxScaleOnAxis();
    return inView == null
        ? null
        : Rect.fromCenter(
            center: inView.center,
            width: inView.width * (1 + 2 * _spareShareOfView),
            height: inView.height * (1 + 2 * _spareShareOfView),
          );
  }

  void _cameraMoved() {
    final area = _area, inView = _inView();
    if (area == null || inView == null) return;
    final sameZoom =
        (_camera.value.getMaxScaleOnAxis() - _scale).abs() < 0.0001;
    if (sameZoom &&
        area.contains(inView.topLeft) &&
        area.contains(inView.bottomRight)) {
      return;
    }
    _area = _areaNearView();
    notifyListeners();
  }

  @override
  void dispose() {
    _camera.removeListener(_cameraMoved);
    super.dispose();
  }
}

mixin PaintsNearView on RenderObject {
  NearView? _near;
  set near(NearView? value) {
    if (identical(value, _near)) return;
    if (attached) _near?.removeListener(markNeedsPaint);
    _near = value;
    if (attached) _near?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  Rect partNearView(Rect all, {Offset at = Offset.zero}) {
    final area = _near?.area?.shift(-at);
    return area == null ? all : all.intersect(area);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _near?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _near?.removeListener(markNeedsPaint);
    super.detach();
  }
}

class PaintedNearView extends SingleChildRenderObjectWidget {
  const PaintedNearView({
    super.key,
    required this.near,
    this.at = Offset.zero,
    required super.child,
  });

  final NearView near;
  final Offset at;

  @override
  RenderPaintedNearView createRenderObject(BuildContext context) =>
      RenderPaintedNearView()
        ..near = near
        ..at = at;

  @override
  void updateRenderObject(
    BuildContext context,
    RenderPaintedNearView renderObject,
  ) {
    renderObject
      ..near = near
      ..at = at;
  }
}

class RenderPaintedNearView extends RenderProxyBox with PaintsNearView {
  static const _reachPastItsBox = 4.0;

  Offset _at = Offset.zero;
  set at(Offset value) {
    if (value == _at) return;
    _at = value;
    markNeedsPaint();
  }

  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    final all = (Offset.zero & size).inflate(_reachPastItsBox);
    final part = partNearView(all, at: _at);
    if (part.isEmpty) {
      _clip.layer = null;
      return;
    }
    if (part == all) {
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      part,
      super.paint,
      clipBehavior: Clip.hardEdge,
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
