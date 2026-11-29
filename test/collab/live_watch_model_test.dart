import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/live_watch.dart';

const _keys = ['a', 'b', 'c'];
const _from = int.fromEnvironment('LIVE_WATCH_FROM');
const _seeds = int.fromEnvironment('LIVE_WATCH_SEEDS', defaultValue: 300);
const _steps = 400;

const _startsInAMinute = 7;
const _failuresAtTheSlowestStep = 7;
const _minute = Duration(seconds: 60);

final class _Watched {
  _Watched(this.key, this.generation, this.at);

  final String key;
  final int generation;
  final Duration at;
  final controller = StreamController<int>();
  var settled = false;
}

final class _Model {
  _Model(this.async, this.random) {
    watch = LiveWatch<String, int>(
      start: (key) {
        attempts.add(async.elapsed);
        attemptsSinceShow++;
        if (watch.state case WaitingForAnswer(:final failed)
            when failed >= _failuresAtTheSlowestStep) {
          final previous = slowestStepAt;
          _check(
              previous == null ||
                  async.elapsed - previous >= const Duration(seconds: 30),
              'starts at the slowest step less than 30 s apart');
          slowestStepAt = async.elapsed;
          count('a start at the slowest step');
        } else {
          slowestStepAt = null;
        }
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
        if (applied) {
          appliedSinceShow = true;
          goneToldThisStretch = false;
        }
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
  late final pageChangesRare = random.nextBool();
  late final LiveWatch<String, int> watch;
  final watches = <_Watched>[];
  final log = <String>[];
  var throwNextStart = false;
  var appliedSinceShow = false;
  var toldGone = 0;
  var goneToldThisStretch = false;
  var attemptsSinceShow = 0;
  var attemptsBefore = 0;
  var settledSinceLastFailed = false;
  String? shown;
  Duration? unheardSince;
  Duration? notListeningSince;
  int? lastFailed;
  final attempts = <Duration>[];
  final onlines = <(int, Duration)>[];
  int? countFreshFrom;
  Duration? slowestStepAt;
  final counts = <String, int>{};

  _Watched? get current =>
      watches.where((w) => w.controller.hasListener).lastOrNull;

  void count(String shape) => counts[shape] = (counts[shape] ?? 0) + 1;

  void _pageChanged(String? key) {
    appliedSinceShow = false;
    unheardSince = key == null ? null : async.elapsed;
    lastFailed = null;
    attemptsSinceShow = 0;
    goneToldThisStretch = false;
    countFreshFrom = attempts.length;
    slowestStepAt = null;
  }

  void step() {
    final before = watch.state;
    final liveBefore = current;
    final settleBefore = watch.settleTimerPending;
    attemptsBefore = attempts.length;
    var roll = random.nextInt(100);
    if (pageChangesRare && roll < 14 && random.nextInt(12) != 0) {
      roll = 20 + random.nextInt(80);
    }
    if (roll < 12) {
      final key = random.nextInt(5) == 0 ? null : _keys[random.nextInt(3)];
      log.add('show $key');
      final retryBefore = watch.retryPending;
      if (key != shown) {
        _pageChanged(key);
        count('a page change');
      } else {
        count('show of the same page');
      }
      final changed = key != shown;
      shown = key;
      watch.show(key);
      if (!changed) {
        _check(identical(watch.state, before),
            'a show of the same page changed the state');
        _check(watch.retryPending == retryBefore,
            'a show of the same page moved the retry');
      }
    } else if (roll < 14) {
      log.add('close');
      shown = null;
      _pageChanged(null);
      watch.close();
      count('close');
    } else if (roll < 17) {
      log.add('online');
      if (watch.state is NotListening<String>) {
        onlines.add((attempts.length, async.elapsed));
        slowestStepAt = null;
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
      final toldBefore = toldGone;
      var told = 0;
      final event = random.nextInt(10);
      if (event < 6) {
        log.add('value on ${target.key}#${target.generation}');
        target.controller.add(random.nextInt(1000));
        count(isStale ? 'a value from an old watch' : 'a value');
      } else {
        if (!isStale && !target.settled && before is Listening<String>) {
          count('a watch heard and failing before it settled');
        }
        if (!isStale && event >= 8 && target.settled) {
          count('the end of a settled watch');
        }
        if (event < 8) {
          final error = random.nextBool() ? 'gone' : 'other';
          if (!isStale && error == 'gone' && !goneToldThisStretch) {
            goneToldThisStretch = true;
            told = 1;
            count('a first gone in a stretch');
          }
          log.add('$error on ${target.key}#${target.generation}');
          target.controller.addError(error);
          count(isStale ? 'an error from an old watch' : 'an error');
        } else {
          log.add('end of ${target.key}#${target.generation}');
          unawaited(target.controller.close());
          count(isStale ? 'the end of an old watch' : 'an end');
        }
      }
      async.flushMicrotasks();
      _check(toldGone == toldBefore + told,
          'gone or refused not told exactly once a stretch');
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
      final after = random.nextInt(10) == 0
          ? Duration(milliseconds: 20000 + random.nextInt(20000))
          : Duration(milliseconds: random.nextInt(6000));
      log.add('wait ${after.inMilliseconds} ms');
      async.elapse(after);
      count('time passing');
      final live = current;
      if (settleBefore &&
          !watch.settleTimerPending &&
          live != null &&
          identical(live, liveBefore) &&
          watch.state is Listening<String>) {
        live.settled = true;
        settledSinceLastFailed = true;
        countFreshFrom = attempts.length;
        slowestStepAt = null;
        count('a watch settled');
      }
    }
    async.flushMicrotasks();
    _track(before);
  }

  void _track(LiveWatchState<String> before) {
    final now = watch.state;
    if (now is Listening<String>) {
      unheardSince = null;
    } else if (now.key != null && unheardSince == null) {
      unheardSince = async.elapsed;
    }
    if (now is NotListening<String>) {
      if (notListeningSince == null || attempts.length != attemptsBefore) {
        notListeningSince = async.elapsed;
      }
    } else {
      notListeningSince = null;
    }
    final failed = switch (now) {
      WaitingForAnswer(:final failed) ||
      AnswersWithAnError(:final failed) ||
      NotListening(:final failed) =>
        failed,
      Listening() || NothingToWatch() => null,
    };
    if (failed == null) return;
    if (lastFailed != null && before.key == now.key) {
      if (failed < lastFailed!) {
        _check(settledSinceLastFailed,
            'the failed count went down without a watch listening for 30 s');
      }
      _check(failed <= lastFailed! + 1,
          'one step counted more than one failed start');
    }
    _check(failed <= attemptsSinceShow,
        'more failed starts than starts since the page was shown');
    if (lastFailed != failed) settledSinceLastFailed = false;
    lastFailed = failed;
    if (failed >= 2) count('two or more failures in a row');
  }

  void checkInvariants() {
    final state = watch.state;
    final live = watches.where((w) => w.controller.hasListener).toList();
    _check(live.length <= 1, 'more than one live watch');
    if (live.isNotEmpty) {
      _check(live.single.key == state.key,
          'the live watch is not for the page shown');
    }
    _check(!watch.settleTimerPending || state is Listening<String>,
        'a settle timer outside listening');
    _check(state.key == shown, 'the state is not about the page shown');
    if (state is Listening<String>) {
      _check(appliedSinceShow, 'listening without a page heard');
    }
    _check((state is NotListening<String>) == watch.retryPending,
        'not listening without exactly one retry, or a retry otherwise');
    final down = notListeningSince;
    _check(down == null || async.elapsed - down <= const Duration(seconds: 30),
        'not listening for more than 30 s without a retry');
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
    _checkStarts();
  }

  void _checkStarts() {
    final fresh = countFreshFrom;
    if (fresh == null || attempts.length <= fresh) return;
    final last = attempts.last;
    final starts =
        attempts.skip(fresh).where((at) => at > last - _minute).length;
    final online = onlines
        .where((online) => online.$1 >= fresh && online.$2 > last - _minute)
        .length;
    _check(starts <= _startsInAMinute + online,
        '$starts starts in a minute with the count never reset');
  }

  void _check(bool holds, String what) {
    if (!holds) {
      fail('$what after: ${log.skip(max(0, log.length - 30)).join(' | ')}');
    }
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
        expect(model.watch.settleTimerPending, isFalse);
        for (final MapEntry(:key, :value) in model.counts.entries) {
          totals[key] = (totals[key] ?? 0) + value;
        }
      });
    }
    printOnFailure('$totals');
    if (_from == 0 && _seeds >= 300) {
      for (final MapEntry(key: shape, value: least) in const {
        'a page change': 5200,
        'show of the same page': 1700,
        'close': 1080,
        'a value': 11500,
        'a value from an old watch': 1900,
        'an error': 3900,
        'an error from an old watch': 620,
        'an end': 3900,
        'the end of an old watch': 650,
        'online while not listening': 700,
        'two or more failures in a row': 12500,
        'a watch heard and failing before it settled': 3300,
        'a watch settled': 340,
        'the end of a settled watch': 200,
        'a start at the slowest step': 400,
        'a first gone in a stretch': 1700,
        'time passing': 29000,
      }.entries) {
        expect(totals[shape] ?? 0, greaterThan(least), reason: shape);
      }
    }
  });
}
