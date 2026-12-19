import 'engine.dart';
import 'layout.dart';

sealed class StorageOrigin {
  const StorageOrigin();
}

final class StorageExisted extends StorageOrigin {
  const StorageExisted();
}

final class StorageCreated extends StorageOrigin {
  const StorageCreated();
}

sealed class OpenProblem {
  const OpenProblem();
}

final class OpenStorageFailed extends OpenProblem {
  const OpenStorageFailed(this.failure);

  final StorageFailure failure;

  @override
  String toString() => 'OpenStorageFailed($failure)';
}

final class StoreAlreadyOpen extends OpenProblem {
  const StoreAlreadyOpen();

  @override
  String toString() => 'StoreAlreadyOpen()';
}

final class EngineTooSmall extends OpenProblem {
  const EngineTooSmall(this.limit);

  final int limit;

  int get needed => longestName;

  @override
  String toString() => 'EngineTooSmall($limit < $needed)';
}
