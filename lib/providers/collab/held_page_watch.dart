import 'dart:async';

abstract final class HeldPageWatch {
  static Completer<void>? _hold;
  static final List<String> waiting = [];

  static void hold() => _hold ??= Completer<void>();

  static void release() {
    final hold = _hold;
    _hold = null;
    hold?.complete();
  }

  static Stream<T> of<T>(Stream<T> watch, String pagePublicId) {
    StreamSubscription<T>? inner;
    late final StreamController<T> held;
    held = StreamController<T>(
      sync: true,
      onListen: () {
        inner = watch.listen(
          held.add,
          onError: held.addError,
          onDone: held.close,
        );
      },
      onPause: () => inner?.pause(),
      onResume: () => inner?.resume(),
      onCancel: () async {
        final hold = _hold;
        if (hold != null) {
          waiting.add(pagePublicId);
          await hold.future;
          waiting.remove(pagePublicId);
        }
        await inner?.cancel();
      },
    );
    return held.stream;
  }
}
