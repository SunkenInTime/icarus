import 'dart:async';

final _awake = Stopwatch()..start();

class AwakeClock {
  const AwakeClock();

  Duration now() => _awake.elapsed;

  Timer after(Duration wait, void Function() fire) => Timer(wait, fire);
}

const lateEnoughToHaveSlept = Duration(seconds: 1);

const waitsBeforeGivingUp = 6;

Future<T> answeredWhileAwake<T>(
  Future<T> answer,
  Duration patience,
  T Function() ranOut, {
  AwakeClock clock = const AwakeClock(),
}) {
  final settled = Completer<T>();
  Timer? waiting;
  var waits = 0;
  void wait() {
    waits++;
    final due = clock.now() + patience;
    waiting = clock.after(patience, () {
      if (settled.isCompleted) return;
      final slept = clock.now() - due > lateEnoughToHaveSlept;
      if (slept && waits < waitsBeforeGivingUp) {
        wait();
      } else {
        settled.complete(ranOut());
      }
    });
  }

  unawaited(
    answer.then(
      (value) {
        waiting?.cancel();
        if (!settled.isCompleted) settled.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        waiting?.cancel();
        if (!settled.isCompleted) settled.completeError(error, stack);
      },
    ),
  );
  wait();
  return settled.future;
}
