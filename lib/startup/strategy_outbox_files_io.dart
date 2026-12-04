import 'dart:io';

import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/const/hive_boxes.dart';

const versionKeyOnlyBoxBytes = 44;

StrategyOutboxOnDisk strategyOutboxOnDisk(String hiveDirectory) {
  const name = HiveBoxNames.strategyOutboxBox;
  final box = File('$hiveDirectory/$name.hive');
  if (File('$hiveDirectory/$name.hivec').existsSync()) {
    return const OldWorkMayBeOnDisk();
  }
  if (!box.existsSync() || box.lengthSync() == versionKeyOnlyBoxBytes) {
    return const NoOldWorkOnDisk();
  }
  return const OldWorkMayBeOnDisk();
}
