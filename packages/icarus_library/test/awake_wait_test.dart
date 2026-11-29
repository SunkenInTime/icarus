import 'dart:async';

import 'package:icarus_library/src/indexed_db/awake_wait.dart';
import 'package:test/test.dart';

final class _Clock implements AwakeClock {
  Duration at = Duration.zero;
  final armed = <(Duration, void Function())>[];

  @override
  Duration now() => at;

  @override
  Timer after(Duration wait, void Function() fire) {
    armed.add((at + wait, fire));
    return Timer(Duration.zero, () {});
  }

  void fireAt(Duration lateBy) {
    final (due, fire) = armed.removeAt(0);
    at = due + lateBy;
    fire();
  }
}

const _patience = Duration(seconds: 10);

void main() {
  test('a wait whose timer fires on time has run out after one wait', () async {
    final clock = _Clock();
    final answer = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out',
      clock: clock,
    );
    clock.fireAt(const Duration(milliseconds: 200));
    expect(await answer, 'ran out');
    expect(clock.armed, isEmpty);
  });

  test(
    'a timer that fires more than a second late means the page slept, so '
    'it waits again, and the answer that comes meanwhile is the answer',
    () async {
      final clock = _Clock();
      final coming = Completer<String>();
      final answer = answeredWhileAwake(
        coming.future,
        _patience,
        () => 'ran out',
        clock: clock,
      );
      clock.fireAt(const Duration(seconds: 7));
      expect(clock.armed, hasLength(1));
      coming.complete('landed');
      expect(await answer, 'landed');
    },
  );

  test('a page that sleeps through every wait runs out after six', () async {
    final clock = _Clock();
    var ranOut = 0;
    final answer = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out ${++ranOut}',
      clock: clock,
    );
    for (var wait = 1; wait <= waitsBeforeGivingUp; wait++) {
      expect(clock.armed, hasLength(1), reason: 'wait $wait');
      clock.fireAt(const Duration(seconds: 3));
    }
    expect(clock.armed, isEmpty);
    expect(await answer, 'ran out 1');
  });

  test(
    'an answer before the timer is the answer, and an error is passed on',
    () async {
      final clock = _Clock();
      expect(
        await answeredWhileAwake(
          Future.value('soon'),
          _patience,
          () => 'ran out',
          clock: clock,
        ),
        'soon',
      );
      await expectLater(
        answeredWhileAwake(
          Future<String>.error(StateError('broken')),
          _patience,
          () => 'ran out',
          clock: clock,
        ),
        throwsStateError,
      );
    },
  );
}
