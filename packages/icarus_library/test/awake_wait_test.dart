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
    final entry = (at + wait, fire);
    armed.add(entry);
    return _Armed(() => armed.remove(entry));
  }

  void fireAt(Duration lateBy) {
    final (due, fire) = armed.removeAt(0);
    at = due + lateBy;
    fire();
  }
}

final class _Armed implements Timer {
  _Armed(this._disarm);

  final void Function() _disarm;

  @override
  void cancel() => _disarm();

  @override
  bool get isActive => true;

  @override
  int get tick => 0;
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

  test('the waits of one save share its budget: a wait is armed for only what '
      'is left, and the answer\'s time is spent from it', () async {
    final clock = _Clock();
    final budget = AwakeBudget(const Duration(seconds: 15));
    final first = Completer<String>();
    final answered = answeredWhileAwake(
      first.future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    clock.at = const Duration(seconds: 4);
    first.complete('soon');
    expect(await answered, 'soon');
    expect(budget.left, const Duration(seconds: 11));
    final second = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    expect(clock.armed.single.$1, clock.at + _patience);
    clock.fireAt(Duration.zero);
    expect(await second, 'ran out');
    expect(budget.left, const Duration(seconds: 1));
    final third = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    expect(clock.armed.single.$1, clock.at + const Duration(seconds: 1));
    clock.fireAt(Duration.zero);
    expect(await third, 'ran out');
    expect(budget.left, Duration.zero);
  });

  test('a page asleep through every wait is charged only the time it was '
      'awake, and still runs out after six waits', () async {
    final clock = _Clock();
    final budget = AwakeBudget(const Duration(seconds: 25));
    final answer = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    for (final armed in [10, 10, 10, 4, 3, 3]) {
      expect(clock.armed.single.$1 - clock.at, Duration(seconds: armed));
      clock.fireAt(const Duration(seconds: 3));
    }
    expect(clock.armed, isEmpty);
    expect(await answer, 'ran out');
    expect(budget.left, const Duration(seconds: 3));
  });

  test('a timer 25 s late charges nothing for the sleep', () async {
    final clock = _Clock();
    final budget = AwakeBudget(const Duration(seconds: 40));
    unawaited(
      answeredWhileAwake(
        Completer<String>().future,
        _patience,
        () => 'ran out',
        budget: budget,
        clock: clock,
      ),
    );
    clock.fireAt(const Duration(seconds: 25));
    expect(budget.left, const Duration(seconds: 40));
    expect(clock.armed, hasLength(1));
  });

  test('a save that slept as p10-1 did keeps most of its budget: the record '
      'and the rows each answer on their second wait', () async {
    final clock = _Clock();
    final budget = AwakeBudget(const Duration(seconds: 40));
    Future<String> step(Duration late, Duration answeredAfter) async {
      final coming = Completer<String>();
      final answer = answeredWhileAwake(
        coming.future,
        _patience,
        () => 'ran out',
        budget: budget,
        clock: clock,
      );
      clock.fireAt(late);
      clock.at += answeredAfter;
      coming.complete('landed');
      return answer;
    }

    expect(
      await step(
        const Duration(milliseconds: 7000),
        const Duration(milliseconds: 9100),
      ),
      'landed',
    );
    expect(budget.left, const Duration(milliseconds: 34900));
    expect(
      await step(
        const Duration(milliseconds: 25800),
        const Duration(milliseconds: 15800),
      ),
      'landed',
    );
    expect(budget.left, const Duration(milliseconds: 34900));
  });

  test('a page awake the whole time is charged as before: an answer its time, '
      'an on-time timer its slice', () async {
    final clock = _Clock();
    final budget = AwakeBudget(const Duration(seconds: 40));
    final coming = Completer<String>();
    final answer = answeredWhileAwake(
      coming.future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    clock.at += const Duration(seconds: 4);
    coming.complete('soon');
    expect(await answer, 'soon');
    expect(budget.left, const Duration(seconds: 36));
    final ranOut = answeredWhileAwake(
      Completer<String>().future,
      _patience,
      () => 'ran out',
      budget: budget,
      clock: clock,
    );
    clock.fireAt(Duration.zero);
    expect(await ranOut, 'ran out');
    expect(budget.left, const Duration(seconds: 26));
  });
}
