import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/screen_zoom_provider.dart';

class ZoomTransform extends ConsumerWidget {
  const ZoomTransform({
    super.key,
    required this.child,
  })  : rotation = null,
        rotationOrigin = Offset.zero;

  const ZoomTransform.rotated({
    super.key,
    required double this.rotation,
    required this.rotationOrigin,
    required this.child,
  });

  final double? rotation;
  final Offset rotationOrigin;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zoom = ref.watch(screenZoomProvider);
    final zoomed = Transform.scale(
      scale: zoom,
      alignment: Alignment.topLeft,
      child: child,
    );
    final rotation = this.rotation;
    if (rotation == null) return zoomed;
    return Transform.rotate(
      angle: rotation,
      alignment: Alignment.topLeft,
      origin: rotationOrigin * zoom,
      child: zoomed,
    );
  }
}
