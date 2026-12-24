import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:icarus/library_store/call_governor.dart';

typedef SenderView = ({
  String run,
  Map<String, String> strategies,
  Set<String> stuckOnClock,
});

const SenderView viewBeforeStart =
    (run: 'starting', strategies: {}, stuckOnClock: {});

bool sameView(SenderView a, SenderView b) =>
    a.run == b.run &&
    mapEquals(a.strategies, b.strategies) &&
    setEquals(a.stuckOnClock, b.stuckOnClock);

bool stuckOn(Set<ReadOf> reads, ReadMemory memory, int rounds) =>
    reads.any((read) => (memory.settle['$read']?.count ?? 0) >= rounds);
