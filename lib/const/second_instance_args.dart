final secondInstanceArgs = SecondInstanceArgs();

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

  void openWith(void Function(List<String> args) open) {
    _open = open;
    final waiting = List.of(_waiting);
    _waiting.clear();
    waiting.forEach(open);
  }

  void stopOpening() => _open = null;
}
