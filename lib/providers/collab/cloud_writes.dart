import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/strategy_page_source.dart';

sealed class CloudWrites {
  const CloudWrites();

  Future<void> metadataChanged({required bool flushImmediately});
}

final class OldQueueWrites extends CloudWrites {
  const OldQueueWrites(this._ref);

  final Ref _ref;

  @override
  Future<void> metadataChanged({required bool flushImmediately}) async {
    unawaited(_ref
        .read(strategyProvider.notifier)
        .syncStrategyMetadata(flushImmediately: flushImmediately));
    if (flushImmediately) {
      await _ref.read(strategyOpQueueProvider.notifier).flushNow();
    }
  }
}

final class StoreWrites extends CloudWrites {
  const StoreWrites(this._ref);

  final Ref _ref;

  @override
  Future<void> metadataChanged({required bool flushImmediately}) =>
      _ref.read(strategyPageSessionProvider.notifier).handOverForSyncStatus();
}

final cloudWritesProvider = Provider<CloudWrites>(
  (ref) => ref.watch(storeOwnedOpenProvider)
      ? StoreWrites(ref)
      : OldQueueWrites(ref),
);
