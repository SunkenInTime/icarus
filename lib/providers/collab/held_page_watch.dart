import 'dart:async';

abstract final class HeldPageWatch {
  static Completer<void>? _hold;
  static final List<String> waiting = [];
  static var endDelay = Duration.zero;
  static void Function(String what, String pagePublicId)? told;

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
        told?.call('subscribed', pagePublicId);
        inner = watch.listen(
          (result) {
            told?.call('result', pagePublicId);
            held.add(result);
          },
          onError: held.addError,
          onDone: held.close,
        );
      },
      onPause: () => inner?.pause(),
      onResume: () => inner?.resume(),
      onCancel: () async {
        told?.call('cancel asked', pagePublicId);
        if (endDelay > Duration.zero) await Future<void>.delayed(endDelay);
        final hold = _hold;
        if (hold != null) {
          waiting.add(pagePublicId);
          await hold.future;
          waiting.remove(pagePublicId);
        }
        await inner?.cancel();
        told?.call('ended', pagePublicId);
      },
    );
    return held.stream;
  }
}
