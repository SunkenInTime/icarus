import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/image_scale_policy.dart';
import 'package:icarus/const/placed_classes.dart';

final double _legacyWidthToWorldFactor =
    (1000.0 * (16 / 9)) / CoordinateSystem.screenShotSize.width;
final double _legacyFontToWorldFactor =
    1000.0 / CoordinateSystem.screenShotSize.height;

PlacedText loadedText(PlacedText text) {
  final migrated = text.copyWith();
  if (!migrated.usesWorldSize) {
    migrated.size = migrated.size * _legacyWidthToWorldFactor;
    migrated.fontSize = migrated.fontSize * _legacyFontToWorldFactor;
    migrated.markSizeAsWorld();
  }
  return migrated;
}

PlacedImage loadedImage(PlacedImage image) {
  final migrated = image.copyWith(scale: ImageScalePolicy.clamp(image.scale));
  if (!migrated.usesWorldSize) {
    migrated.scale =
        ImageScalePolicy.clamp(migrated.scale * _legacyWidthToWorldFactor);
    migrated.markSizeAsWorld();
  }
  return migrated;
}
