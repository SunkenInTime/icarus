import 'package:icarus_library/icarus_library.dart';

final class SlowedEngine implements StorageEngine {
  SlowedEngine(this._inner);

  static var commitDelay = Duration.zero;
  static var waitedMicros = 0;
  static String? doubtCommitOf;
  static var doubtedACommit = false;
  static var refuseNextLease = false;

  final StorageEngine _inner;

  @override
  Future<Leasing> lease() async {
    if (refuseNextLease) {
      refuseNextLease = false;
      return const LeaseFailed(DeviceFailure('the driver refused this lease'));
    }
    return switch (await _inner.lease()) {
      Leased(:final lease) => Leased(_SlowedLease(lease)),
      final other => other,
    };
  }
}

final class _SlowedLease implements StorageLease {
  _SlowedLease(this._inner);

  final StorageLease _inner;

  Future<T> _waited<T>(Future<T> asked) async {
    final clock = Stopwatch()..start();
    try {
      return await asked;
    } finally {
      SlowedEngine.waitedMicros += clock.elapsedMicroseconds;
    }
  }

  @override
  int get maxKeyLength => _inner.maxKeyLength;

  @override
  LeaseStatus get status => _inner.status;

  @override
  Future<KeyRead> read(String area, String key) =>
      _waited(_inner.read(area, key));

  @override
  Future<Stored<List<String>>> keys(String area, String prefix) =>
      _waited(_inner.keys(area, prefix));

  @override
  Future<Stored<List<StoredEntry>>> entries(String area, String prefix) =>
      _waited(_inner.entries(area, prefix));

  @override
  Future<Stored<List<String>>> areas(String prefix) => _inner.areas(prefix);

  @override
  Future<Committing> commit(List<Change> changes) async {
    final delay = SlowedEngine.commitDelay;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final committed = await _waited(_inner.commit(changes));
    final holding = SlowedEngine.doubtCommitOf;
    if (holding == null ||
        committed is! CommitApplied ||
        !changes.any((change) =>
            change is Put && change.value.contains(holding))) {
      return committed;
    }
    SlowedEngine.doubtCommitOf = null;
    SlowedEngine.doubtedACommit = true;
    return const CommitUnknown(
      DeviceFailure('the driver doubted a commit that landed'),
    );
  }

  @override
  Future<Releasing> release() => _inner.release();
}
