import 'package:icarus/collab/durable_strategy_outbox.dart';

StrategyOutboxOnDisk strategyOutboxOnDisk(String hiveDirectory) =>
    const OldWorkMayBeOnDisk();
