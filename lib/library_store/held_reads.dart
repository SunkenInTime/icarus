import 'dart:async';

import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus_library/icarus_library.dart';

abstract final class LostOldAnswers {
  static var _left = 0;

  static int get left => _left;

  static void lose(int answers) => _left = answers;

  static bool take() {
    if (_left == 0) return false;
    _left--;
    return true;
  }
}

abstract final class SenderStepThrows {
  static const words = 'the driver made a sender step throw';

  static var _left = 0;

  static int get left => _left;

  static void arm(int throws) => _left = throws;

  static bool take() {
    if (_left == 0) return false;
    _left--;
    return true;
  }
}

abstract final class HeldReads {
  static var _holding = false;
  static final _waiting = <void Function()>[];
  static void Function(String line)? timing;

  static int get waiting => _waiting.length;

  static bool get holding => _holding;

  static void hold() => _holding = true;

  static void release() {
    _holding = false;
    final waiting = [..._waiting];
    _waiting.clear();
    for (final arrive in waiting) {
      arrive();
    }
  }

  static bool keep(void Function() arrive) {
    if (!_holding) return false;
    _waiting.add(arrive);
    return true;
  }
}

abstract final class RefusedResults {
  static const words = 'the driver refused this result';
  static var refusing = false;
  static var refused = 0;
}

final class WireTimingSenderStore extends SenderStore {
  WireTimingSenderStore(super.store) : super(keepsAllReports: true);

  @override
  List<StoredStrategy> strategies() {
    if (SenderStepThrows.take()) {
      throw StateError(SenderStepThrows.words);
    }
    return super.strategies();
  }

  @override
  Future<Written> write(
    Account owner,
    String strategyId,
    List<QueueEvent> given, {
    ClaimedBatch? batch,
    bool readSession = false,
    Generation? onConnection,
  }) async {
    if (HeldReads.timing case final told?) {
      for (final event in given) {
        switch (event) {
          case OpAnswered(:final answer, :final point):
            told('WIRE ${DateTime.now().toIso8601String()} answer '
                '${answer.opId} ${answer.runtimeType} at connection '
                '${point.connection} snapshot ${point.snapshot}');
          case BaseArrived(:final point):
            told('WIRE ${DateTime.now().toIso8601String()} read of '
                '$strategyId at connection ${point.connection} snapshot '
                '${point.snapshot}');
          default:
        }
      }
    }
    if (RefusedResults.refusing && given.any((event) => event is BaseArrived)) {
      RefusedResults.refused++;
      const trouble = ResultNotStored(RefusedResults.words);
      report(WriteNotMade(strategyId, trouble));
      return const WriteTroubled(trouble);
    }
    return super.write(
      owner,
      strategyId,
      given,
      batch: batch,
      readSession: readSession,
      onConnection: onConnection,
    );
  }
}
