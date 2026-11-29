import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/live_watch.dart';

final class _Harness {
  _Harness() {
    watch = LiveWatch<String, int>(
      start: (key) {
        starts.add(key);
        if (throwNext) {
          throwNext = false;
          throw StateError('the start threw');
        }
        final controller = StreamController<int>();
        streams.add(controller);
        return controller.stream;
      },
      onValue: (key, value) {
        applied.add((key, value));
        return applies;
      },
      isGoneOrRefused: (error) => error == 'gone',
      onGoneOrRefused: (key, error) => told.add(key),
      report: (what, _) => reports.add(what),
    );
  }

  late final LiveWatch<String, int> watch;
  final starts = <String>[];
  final streams = <StreamController<int>>[];
  final applied = <(String, int)>[];
  final told = <String>[];
  final reports = <String>[];
  var applies = true;
  var throwNext = false;

  StreamController<int> get current => streams.last;
}

void main() {
  void run(void Function(FakeAsync async, _Harness h) body) =>
      fakeAsync((async) => body(async, _Harness()));

  group('show', () {
    test('a page shown is watched at once, waiting for its first answer', () {
      run((async, h) {
        h.watch.show('a');
        expect(h.starts, ['a']);
        expect(h.watch.state, isA<WaitingForAnswer<String>>());
        expect(h.watch.hasLiveSubscription, isTrue);
        expect(h.watch.retryPending, isFalse);
      });
    });

    test('the same page shown again changes nothing, the retry included', () {
      run((async, h) {
        h.watch.show('a');
        unawaited(h.current.close());
        async.flushMicrotasks();
        final before = h.watch.state;
        h.watch.show('a');
        expect(h.watch.state, same(before));
        expect(h.starts, ['a']);
        async.elapse(const Duration(milliseconds: 499));
        expect(h.starts, ['a']);
        async.elapse(const Duration(milliseconds: 1));
        expect(h.starts, ['a', 'a'], reason: 'the retry kept its time');
      });
    });

    test('another page ends the watch before, both timers and its history', () {
      run((async, h) {
        h.watch.show('a');
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.retryPending, isTrue);
        h.watch.show('b');
        expect(
            h.watch.state,
            isA<WaitingForAnswer<String>>()
                .having((s) => s.key, 'key', 'b')
                .having((s) => s.failed, 'failed', 0));
        expect(h.watch.retryPending, isFalse);
        async.elapse(const Duration(seconds: 40));
        expect(h.starts, ['a', 'b']);
      });
    });

    test('no page (or one with nothing to watch yet) ends everything', () {
      run((async, h) {
        h.watch.show('a');
        final first = h.current;
        h.watch.show(null);
        async.flushMicrotasks();
        expect(h.watch.state, isA<NothingToWatch<String>>());
        expect(first.hasListener, isFalse);
        expect(h.watch.chipTimerPending, isFalse);
        expect(h.watch.retryPending, isFalse);
      });
    });
  });

  group('answers', () {
    test('an applied value is listening and ends the stretch', () {
      run((async, h) {
        h.watch.show('a');
        h.current.add(1);
        async.flushMicrotasks();
        expect(h.watch.state, isA<Listening<String>>());
        expect(h.watch.chipTimerPending, isFalse);
      });
    });

    test(
        'a value not applied leaves a waiting page waiting, and makes a '
        'listening page answer with an error', () {
      run((async, h) {
        h.applies = false;
        h.watch.show('a');
        h.current.add(1);
        async.flushMicrotasks();
        expect(h.watch.state, isA<WaitingForAnswer<String>>());
        h.applies = true;
        h.current.add(2);
        async.flushMicrotasks();
        h.applies = false;
        h.current.add(3);
        async.flushMicrotasks();
        expect(h.watch.state, isA<AnswersWithAnError<String>>());
      });
    });

    test(
        'an error answer is still watched, never restarted, and the next '
        'value clears it', () {
      run((async, h) {
        h.watch.show('a');
        h.current.add(1);
        h.current.addError('other');
        async.flushMicrotasks();
        expect(h.watch.state, isA<AnswersWithAnError<String>>());
        async.elapse(const Duration(minutes: 5));
        expect(h.starts, ['a']);
        expect(h.watch.retryPending, isFalse);
        h.current.add(2);
        async.flushMicrotasks();
        expect(h.watch.state, isA<Listening<String>>());
      });
    });

    test('a gone or refused answer is told once per stretch', () {
      run((async, h) {
        h.watch.show('a');
        h.current.addError('gone');
        h.current.addError('gone');
        async.flushMicrotasks();
        expect(h.told, ['a']);
        h.current.add(1);
        h.current.addError('gone');
        async.flushMicrotasks();
        expect(h.told, ['a', 'a']);
      });
    });
  });

  group('ends and retries', () {
    test(
        'an end is not listening, retried after 0.5, 1, 2, 4, 8, 16 and then '
        'every 30 s, with the count carried until a page is heard', () {
      run((async, h) {
        h.watch.show('a');
        final expected = [500, 1000, 2000, 4000, 8000, 16000, 30000, 30000];
        for (final (index, wait) in expected.indexed) {
          unawaited(h.current.close());
          async.flushMicrotasks();
          expect(
              h.watch.state,
              isA<NotListening<String>>()
                  .having((s) => s.failed, 'failed', index + 1));
          async.elapse(Duration(milliseconds: wait - 1));
          expect(h.starts, hasLength(index + 1));
          async.elapse(const Duration(milliseconds: 1));
          expect(h.starts, hasLength(index + 2));
        }
        h.current.add(1);
        async.flushMicrotasks();
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.state,
            isA<NotListening<String>>().having((s) => s.failed, 'failed', 1));
      });
    });

    test(
        'a start that answers with an error and then ends counts as one '
        'failure, and the next is backed off', () {
      run((async, h) {
        h.watch.show('a');
        h.current.addError('other');
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.state,
            isA<NotListening<String>>().having((s) => s.failed, 'failed', 1));
        async.elapse(const Duration(milliseconds: 500));
        h.current.addError('other');
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.state,
            isA<NotListening<String>>().having((s) => s.failed, 'failed', 2));
        async.elapse(const Duration(milliseconds: 999));
        expect(h.starts, hasLength(2));
      });
    });

    test('a start that throws is not listening and is retried', () {
      run((async, h) {
        h.throwNext = true;
        h.watch.show('a');
        expect(
            h.watch.state,
            isA<NotListening<String>>().having(
                (s) => s.because, 'because', UnheardBecause.startFailed));
        expect(h.watch.retryPending, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(
            h.watch.state,
            isA<WaitingForAnswer<String>>()
                .having((s) => s.failed, 'failed', 1));
      });
    });

    test(
        'back online starts a page not listened to at once, keeping its '
        'count', () {
      run((async, h) {
        h.watch.show('a');
        unawaited(h.current.close());
        async.flushMicrotasks();
        h.watch.online();
        expect(h.starts, ['a', 'a']);
        expect(h.watch.retryPending, isFalse);
        expect(
            h.watch.state,
            isA<WaitingForAnswer<String>>()
                .having((s) => s.failed, 'failed', 1));
      });
    });

    test('back online does nothing to a page listened to', () {
      run((async, h) {
        h.watch.show('a');
        h.current.add(1);
        async.flushMicrotasks();
        h.watch.online();
        expect(h.starts, ['a']);
      });
    });
  });

  group('the chip', () {
    test(
        'a page not heard for three seconds is on the chip, and a page '
        'heard clears it', () {
      run((async, h) {
        h.watch.show('a');
        async.elapse(const Duration(milliseconds: 2999));
        expect(h.watch.state.onChip, isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(h.watch.state.onChip, isTrue);
        h.current.add(1);
        async.flushMicrotasks();
        expect(h.watch.state.onChip, isFalse);
      });
    });

    test('a second failure in a row is on the chip at once', () {
      run((async, h) {
        h.watch.show('a');
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.state.onChip, isFalse);
        async.elapse(const Duration(milliseconds: 500));
        unawaited(h.current.close());
        async.flushMicrotasks();
        expect(h.watch.state.onChip, isTrue);
      });
    });

    test(
        'the three seconds run from the start of the stretch, not from '
        'each retry', () {
      run((async, h) {
        h.watch.show('a');
        h.current.add(1);
        async.flushMicrotasks();
        h.current.addError('other');
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 2));
        unawaited(h.current.close());
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 999));
        expect(h.watch.state.onChip, isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(h.watch.state.onChip, isTrue);
      });
    });
  });

  group('old watches', () {
    test(
        'an answer, an error or an end from a watch left behind changes '
        'nothing', () {
      run((async, h) {
        h.watch.show('a');
        final left = h.current;
        h.watch.show('b');
        h.current.add(1);
        async.flushMicrotasks();
        final before = h.watch.state;
        left
          ..add(2)
          ..addError('gone');
        unawaited(left.close());
        async.flushMicrotasks();
        expect(h.watch.state, same(before));
        expect(h.told, isEmpty);
        expect(h.applied, [('b', 1)]);
        expect(h.watch.retryPending, isFalse);
      });
    });

    test('closing ends the watch and every timer', () {
      run((async, h) {
        h.watch.show('a');
        unawaited(h.current.close());
        async.flushMicrotasks();
        h.watch.close();
        expect(h.watch.retryPending, isFalse);
        expect(h.watch.chipTimerPending, isFalse);
        async.elapse(const Duration(minutes: 1));
        expect(h.starts, ['a']);
      });
    });
  });
}
