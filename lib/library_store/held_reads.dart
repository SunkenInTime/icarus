import 'dart:async';

import 'package:icarus/library_store/sender_store.dart';
import 'package:icarus_library/icarus_library.dart';

abstract final class HeldReads {
  static var _holding = false;
  static var _pagesOnly = false;
  static final _waiting = <void Function()>[];
  static void Function(String line)? timing;

  static int get waiting => _waiting.length;

  static bool get holding => _holding;

  static bool get pageFetchesFail => _holding && _pagesOnly;

  static void hold({bool pagesOnly = false}) {
    _holding = true;
    _pagesOnly = pagesOnly;
  }

  static void release() {
    _holding = false;
    final waiting = [..._waiting];
    _waiting.clear();
    for (final arrive in waiting) {
      arrive();
    }
  }

  static bool keep(void Function() arrive, {required bool page}) {
    if (!_holding || (_pagesOnly && !page)) return false;
    _waiting.add(arrive);
    return true;
  }
}

final class WireTimingSenderStore extends SenderStore {
  WireTimingSenderStore(super.store) : super(keepsAllReports: true);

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
