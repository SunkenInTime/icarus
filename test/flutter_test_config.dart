import 'dart:async';

import 'package:icarus/config/local_ops.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  LocalOps.asked = false;
  await testMain();
}
