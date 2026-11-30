import 'dart:async';

final class OpenPageWatch {
  OpenPageWatch(this.page, this.end, this.fail);

  final String page;
  final void Function() end;
  final void Function(Object? error) fail;
}

abstract final class HeldPageWatch {
  static Completer<void>? _hold;
  static final List<String> waiting = [];
  static var endDelay = Duration.zero;
  static void Function(String what, String pagePublicId)? told;
  static var down = false;
  static var started = 0;
  static OpenPageWatch? open;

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
    Object? failing;
    late final StreamController<T> held;
    late final OpenPageWatch handle;
    void forget() {
      if (identical(open, handle)) open = null;
    }

    handle = OpenPageWatch(
      pagePublicId,
      () {
        forget();
        unawaited(inner?.cancel());
        unawaited(held.close());
      },
      (error) {
        failing = error;
        if (error != null) held.addError(error);
      },
    );
    held = StreamController<T>(
      sync: true,
      onListen: () {
        told?.call('subscribed', pagePublicId);
        open = handle;
        inner = watch.listen(
          (result) {
            told?.call('result', pagePublicId);
            if (failing case final error?) {
              held.addError(error);
            } else {
              held.add(result);
            }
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
