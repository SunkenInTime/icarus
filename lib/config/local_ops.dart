import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:icarus/config/drive_build.dart';

abstract final class LocalOps {
  static bool asked = const bool.fromEnvironment('ICARUS_LOCAL_OPS');

  static bool get on => asked && (kDebugMode || driveBuild);
}
