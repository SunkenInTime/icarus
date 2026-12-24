/// What later launches handed to this running Icarus: a file double-clicked in
/// Explorer, say.
final secondInstanceArgs = SecondInstanceArgs();

/// Keeps what arrives while Icarus is still starting until the app can open
/// it.
class SecondInstanceArgs {
  final _waiting = <List<String>>[];
  void Function(List<String> args)? _open;

  bool get areWaiting => _waiting.isNotEmpty;

  void publish(List<String> args) {
    if (args.isEmpty) return;
    final open = _open;
    if (open == null) {
      _waiting.add(args);
    } else {
      open(args);
    }
  }

  /// Hands [open] what is waiting, oldest first, then everything that follows.
  void openWith(void Function(List<String> args) open) {
    _open = open;
    final waiting = List.of(_waiting);
    _waiting.clear();
    waiting.forEach(open);
  }

  void stopOpening() => _open = null;
}
