import 'dart:async';

abstract final class HeldPageWatch {
  static Completer<void>? _hold;
  static final List<String> waiting = [];
  static var endDelay = Duration.zero;
  static void Function(String what, String pagePublicId)? told;
  static var down = false;
  static var started = 0;
  static ({String page, void Function() end, void Function(Object) fail})? open;

  static void hold() => _hold ??= Completer<void>();

  static void release() {
    final hold = _hold;
    _hold = null;
    hold?.complete();
  }

  static Stream<T> of<T>(Stream<T> watch, String pagePublicId) {
    started++;
    if (down) {
      told?.call('refused', pagePublicId);
      return Stream<T>.error(
        StateError('the driver keeps page watches from starting'),
      );
    }
    StreamSubscription<T>? inner;
    late final StreamController<T> held;
    late final ({
      String page,
      void Function() end,
      void Function(Object) fail
    }) handle;
    void forget() {
      if (identical(open, handle)) open = null;
    }

    handle = (
      page: pagePublicId,
      end: () {
        forget();
        unawaited(inner?.cancel());
        unawaited(held.close());
      },
      fail: (error) => held.addError(error),
    );
    held = StreamController<T>(
      sync: true,
      onListen: () {
        told?.call('subscribed', pagePublicId);
        open = handle;
        inner = watch.listen(
          (result) {
            told?.call('result', pagePublicId);
            held.add(result);
          },
          onError: held.addError,
          onDone: () {
            forget();
            unawaited(held.close());
          },
        );
      },
      onPause: () => inner?.pause(),
      onResume: () => inner?.resume(),
      onCancel: () async {
        forget();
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
