import 'package:icarus/collab/transport/convex_transport.dart';

final class SocketLog {
  SocketLog._();

  static SocketLog install() => SocketLog._();

  static const checks = false;

  void uninstall() {}

  void expectStampsMatch(Iterable<ResultStamp> stamps, String what) {}

  void expectValuesMatch(
    String udfPath,
    Map<String, Object?> args,
    Iterable<({ResultStamp stamp, Object? value})> answers,
    String what,
  ) {}

  void expectWatchStampsMatch(
    String udfPath,
    Iterable<ResultStamp> stamps,
    String what,
  ) {}

  void expectMutationStampsMatch(
    String udfPath,
    List<ResultStamp> answered,
    String what, {
    int sentBefore = 0,
  }) {}
}
