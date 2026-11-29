import 'dart:async';

final _awake = Stopwatch()..start();

class AwakeClock {
  const AwakeClock();

  Duration now() => _awake.elapsed;

  Timer after(Duration wait, void Function() fire) => Timer(wait, fire);
}

const lateEnoughToHaveSlept = Duration(seconds: 1);

const waitsBeforeGivingUp = 6;

final class AwakeBudget {
  AwakeBudget(this.left);

  Duration left;

  void spend(Duration awake) {
    left = awake >= left ? Duration.zero : left - awake;
  }
}

Future<T> answeredWhileAwake<T>(
  Future<T> answer,
  Duration patience,
  T Function() ranOut, {
  AwakeBudget? budget,
  AwakeClock clock = const AwakeClock(),
}) {
  final settled = Completer<T>();
  Timer? waiting;
  var waits = 0;
  var armedAt = Duration.zero;
  var armedFor = Duration.zero;
  void wait() {
    waits++;
    armedFor = switch (budget?.left) {
      final left? when left < patience => left,
      _ => patience,
    };
    armedAt = clock.now();
    final due = armedAt + armedFor;
    waiting = clock.after(armedFor, () {
      if (settled.isCompleted) return;
      budget?.spend(armedFor);
      final slept = clock.now() - due > lateEnoughToHaveSlept;
      final left = budget?.left ?? patience;
      if (slept && waits < waitsBeforeGivingUp && left > Duration.zero) {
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
        if (settled.isCompleted) return;
        final awake = clock.now() - armedAt;
        budget?.spend(awake < armedFor ? awake : armedFor);
        settled.complete(value);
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
