import 'dart:async';

import 'package:icarus_library/icarus_library.dart';

final class CommitGate {
  Completer<void>? _held;
  var failNext = false;
  var doubtNext = false;
  var doubtUnlandedNext = false;
  var commits = 0;
  var reads = 0;
  final puts = <(String, String)>[];
  final listed = <(String, String)>[];
  var ended = false;
  int? endAfter;

  bool get isHeld => _held != null;

  Completer<void>? _readsHeld;
  var readsWaiting = 0;

  void holdReads() => _readsHeld ??= Completer<void>();

  void releaseReads() {
    _readsHeld?.complete();
    _readsHeld = null;
  }

  Future<T> _reading<T>(Future<T> Function() read) async {
    final held = _readsHeld;
    if (held == null) return read();
    readsWaiting++;
    await held.future;
    readsWaiting--;
    return read();
  }

  void hold() => _held ??= Completer<void>();

  void release() {
    _held?.complete();
    _held = null;
  }

  var _waiting = 0;

  Future<void> releaseOne() async {
    while (_waiting == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final held = _held;
    _held = Completer<void>();
    held?.complete();
  }
}

final class GatedEngine implements StorageEngine {
  GatedEngine(this.inner, this.gate);

  final StorageEngine inner;
  final CommitGate gate;

  @override
  Future<Leasing> lease() async => switch (await inner.lease()) {
        Leased(:final lease) => Leased(_GatedLease(lease, gate)),
        final other => other,
      };
}

final class _GatedLease implements StorageLease {
  _GatedLease(this.inner, this.gate);

  final StorageLease inner;
  final CommitGate gate;

  @override
  int get maxKeyLength => inner.maxKeyLength;

  @override
  LeaseStatus get status => gate.ended ? const Ended() : inner.status;

  @override
  Future<KeyRead> read(String area, String key) {
    gate.reads++;
    return gate.ended
        ? Future.value(const KeyNotRead(LeaseEnded()))
        : gate._reading(() => inner.read(area, key));
  }

  @override
  Future<Stored<List<String>>> keys(String area, String prefix) {
    gate.reads++;
    return gate.ended
        ? Future.value(const StorageFailed(LeaseEnded()))
        : gate._reading(() => inner.keys(area, prefix));
  }

  @override
  Future<Stored<List<StoredEntry>>> entries(String area, String prefix) {
    gate.reads++;
    gate.listed.add((area, prefix));
    return gate.ended
        ? Future.value(const StorageFailed(LeaseEnded()))
        : gate._reading(() => inner.entries(area, prefix));
  }

  @override
  Future<Stored<List<String>>> areas(String prefix) => gate.ended
      ? Future.value(const StorageFailed(LeaseEnded()))
      : inner.areas(prefix);

  @override
  Future<Committing> commit(List<Change> changes) async {
    gate.commits++;
    gate.puts.addAll([
      for (final change in changes)
        if (change case Put(:final area, :final key)) (area, key),
    ]);
    if (gate.endAfter case final last? when gate.commits > last) {
      gate.ended = true;
    }
    if (gate._held case final held?) {
      gate._waiting++;
      await held.future;
      gate._waiting--;
    }
    if (gate.ended) return const CommitRefused(LeaseEnded());
    if (gate.failNext) {
      gate.failNext = false;
      return const CommitRefused(DeviceFailure('the disk is full'));
    }
    if (gate.doubtNext) {
      gate.doubtNext = false;
      await inner.commit(changes);
      return const CommitUnknown(DeviceFailure('the disk stopped answering'));
    }
    if (gate.doubtUnlandedNext) {
      gate.doubtUnlandedNext = false;
      return const CommitUnknown(DeviceFailure('the disk never got the write'));
    }
    return inner.commit(changes);
  }

  @override
  Future<Releasing> release() => inner.release();
}
