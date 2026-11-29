import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/live_watch.dart';

const _keys = ['a', 'b', 'c'];
const _from = int.fromEnvironment('LIVE_WATCH_FROM');
const _seeds = int.fromEnvironment('LIVE_WATCH_SEEDS', defaultValue: 300);
const _steps = 400;

final class _Watched {
  _Watched(this.key, this.generation, this.at);

  final String key;
  final int generation;
  final Duration at;
  final controller = StreamController<int>();
}

final class _Model {
  _Model(this.async, this.random) {
    watch = LiveWatch<String, int>(
      start: (key) {
        if (throwNextStart) {
          throwNextStart = false;
          throw StateError('the start threw');
        }
        final watched = _Watched(key, watches.length, async.elapsed);
        watches.add(watched);
        return watched.controller.stream;
      },
      onValue: (key, value) {
        final applied = random.nextDouble() < 0.9;
        if (applied) appliedSinceShow = true;
        return applied;
      },
      isGoneOrRefused: (error) => error == 'gone',
      onGoneOrRefused: (key, error) => toldGone++,
      report: (_, __) {},
      timer: (after, then) => Timer(after, then),
    );
  }

  final FakeAsync async;
  final Random random;
  late final LiveWatch<String, int> watch;
  final watches = <_Watched>[];
  final log = <String>[];
  var throwNextStart = false;
  var appliedSinceShow = false;
  var toldGone = 0;
  String? shown;
  Duration? unheardSince;
  int? lastFailed;
  final shows = <Duration>[];
  final onlines = <Duration>[];
  final resets = <Duration>[];
  final counts = <String, int>{};

  _Watched? get current =>
      watches.where((w) => w.controller.hasListener).lastOrNull;

  void count(String shape) => counts[shape] = (counts[shape] ?? 0) + 1;

  void step() {
    final before = watch.state;
    final roll = random.nextInt(100);
    if (roll < 12) {
      final key = random.nextInt(5) == 0 ? null : _keys[random.nextInt(3)];
      log.add('show $key');
      if (key != shown) {
        shows.add(async.elapsed);
        appliedSinceShow = false;
        unheardSince = key == null ? null : async.elapsed;
        lastFailed = null;
        count('a page change');
      } else {
        count('show of the same page');
      }
      shown = key;
      watch.show(key);
    } else if (roll < 14) {
      log.add('close');
      if (shown != null) shows.add(async.elapsed);
      shown = null;
      appliedSinceShow = false;
      unheardSince = null;
      lastFailed = null;
      watch.close();
      count('close');
    } else if (roll < 17) {
      log.add('online');
      if (watch.state is NotListening<String>) {
        onlines.add(async.elapsed);
        count('online while not listening');
      }
      watch.online();
    } else if (roll < 20) {
      throwNextStart = true;
      log.add('next start throws');
    } else if (roll < 75) {
      final live = current;
      final stale =
          watches.isEmpty ? null : watches[random.nextInt(watches.length)];
      final target = random.nextInt(4) == 0 ? stale : live;
      if (target == null || target.controller.isClosed) return;
      final isStale = target != live;
      final stateBefore = watch.state;
      final retryBefore = watch.retryPending;
      final chipBefore = watch.chipTimerPending;
      final event = random.nextInt(10);
      if (event < 6) {
        log.add('value on ${target.key}#${target.generation}');
        target.controller.add(random.nextInt(1000));
        count(isStale ? 'a value from an old watch' : 'a value');
      } else if (event < 8) {
        final error = random.nextBool() ? 'gone' : 'other';
        log.add('$error on ${target.key}#${target.generation}');
        target.controller.addError(error);
        count(isStale ? 'an error from an old watch' : 'an error');
      } else {
        log.add('end of ${target.key}#${target.generation}');
        unawaited(target.controller.close());
        count(isStale ? 'the end of an old watch' : 'an end');
      }
      async.flushMicrotasks();
      if (isStale) {
        _check(
            identical(watch.state, stateBefore) || watch.state == stateBefore,
            'an old watch changed the state');
        _check(
            watch.retryPending == retryBefore &&
                watch.chipTimerPending == chipBefore,
            'an old watch changed the timers');
      }
    } else {
      final after = Duration(milliseconds: random.nextInt(6000));
      log.add('wait ${after.inMilliseconds} ms');
      async.elapse(after);
      count('time passing');
    }
    async.flushMicrotasks();
    _track(before);
  }

  void _track(LiveWatchState<String> before) {
    final now = watch.state;
    if (now is Listening<String> &&
        before.key == now.key &&
        before is! Listening<String> &&
        before is! NothingToWatch<String>) {
      resets.add(async.elapsed);
    }
    if (now is Listening<String>) {
      unheardSince = null;
    } else if (now.key != null && unheardSince == null) {
      unheardSince = async.elapsed;
    }
    switch (now) {
      case WaitingForAnswer(:final failed) ||
            AnswersWithAnError(:final failed) ||
            NotListening(:final failed):
        if (lastFailed != null &&
            failed < lastFailed! &&
            before.key == now.key) {
          _check(before is Listening<String> || appliedSinceShow,
              'the failed count went down without a page heard');
        }
        lastFailed = failed;
        if (failed >= 2) count('two or more failures in a row');
      case Listening():
        lastFailed = 0;
      case NothingToWatch():
        lastFailed = null;
    }
  }

  void checkInvariants() {
    final state = watch.state;
    final live = watches.where((w) => w.controller.hasListener).toList();
    _check(live.length <= 1, 'more than one live watch');
    if (live.isNotEmpty) {
      _check(live.single.key == state.key,
          'the live watch is not for the page shown');
    }
    _check(state.key == shown, 'the state is not about the page shown');
    if (state is Listening<String>) {
      _check(appliedSinceShow, 'listening without a page heard');
    }
    _check((state is NotListening<String>) == watch.retryPending,
        'not listening without exactly one retry, or a retry otherwise');
    if (state is NothingToWatch<String> || state is Listening<String>) {
      _check(!watch.chipTimerPending, 'a chip timer outlived its stretch');
    }
    if (state.onChip) {
      final failed = switch (state) {
        WaitingForAnswer(:final failed) ||
        AnswersWithAnError(:final failed) ||
        NotListening(:final failed) =>
          failed,
        _ => 0,
      };
      final since = unheardSince;
      _check(
          failed >= 2 ||
              (since != null && async.elapsed - since >= LiveWatch.onChipAfter),
          'on the chip too early');
    }
    final since = unheardSince;
    if (since != null &&
        state is! Listening<String> &&
        async.elapsed - since >
            LiveWatch.onChipAfter + const Duration(milliseconds: 1)) {
      _check(state.onChip, 'unheard past the delay and not on the chip');
    }
    final starts = watches.map((w) => w.at).toList();
    if (starts.isNotEmpty) {
      final last = starts.last;
      final window = last - const Duration(seconds: 60);
      final inWindow = starts.where((at) => at >= window).length;
      final allowed = 8 +
          shows.where((at) => at >= window).length +
          onlines.where((at) => at >= window).length +
          resets.where((at) => at >= window).length * 8;
      _check(inWindow <= allowed, 'too many starts in a minute: $inWindow');
    }
  }

  void _check(bool holds, String what) {
    if (!holds)
      fail('$what after: ${log.skip(max(0, log.length - 30)).join(' | ')}');
  }
}

void main() {
  test('a live watch keeps its promises through $_seeds random runs', () {
    final totals = <String, int>{};
    for (var seed = _from; seed < _from + _seeds; seed++) {
      fakeAsync((async) {
        final model = _Model(async, Random(seed));
        for (var i = 0; i < _steps; i++) {
          model.step();
          model.checkInvariants();
        }
        model.watch.close();
        async.flushMicrotasks();
        expect(model.watch.retryPending, isFalse);
        expect(model.watch.chipTimerPending, isFalse);
        for (final MapEntry(:key, :value) in model.counts.entries) {
          totals[key] = (totals[key] ?? 0) + value;
        }
      });
    }
    printOnFailure('$totals');
    if (_from == 0 && _seeds >= 300) {
      for (final MapEntry(key: shape, value: least) in const {
        'a page change': 9100,
        'show of the same page': 2950,
        'a value': 13000,
        'a value from an old watch': 3300,
        'an error': 4200,
        'an error from an old watch': 1100,
        'an end': 4350,
        'the end of an old watch': 1050,
        'online while not listening': 490,
        'two or more failures in a row': 4000,
        'time passing': 25500,
        'close': 2000,
      }.entries) {
        expect(totals[shape] ?? 0, greaterThan(least), reason: shape);
      }
    }
  });
}
