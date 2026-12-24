import 'dart:async';

sealed class LiveWatchState<K> {
  const LiveWatchState();

  K? get key => null;
  bool get onChip => false;
}

final class NothingToWatch<K> extends LiveWatchState<K> {
  const NothingToWatch();
}

final class WaitingForAnswer<K> extends LiveWatchState<K> {
  const WaitingForAnswer(this.key,
      {required this.failed, required this.onChip});

  @override
  final K key;
  final int failed;
  @override
  final bool onChip;
}

final class Listening<K> extends LiveWatchState<K> {
  const Listening(this.key);

  @override
  final K key;
}

final class AnswersWithAnError<K> extends LiveWatchState<K> {
  const AnswersWithAnError(
    this.key, {
    required this.failed,
    required this.onChip,
  });

  @override
  final K key;
  final int failed;
  @override
  final bool onChip;
}

enum UnheardBecause { startFailed, ended }

final class NotListening<K> extends LiveWatchState<K> {
  const NotListening(
    this.key, {
    required this.because,
    required this.failed,
    required this.onChip,
  });

  @override
  final K key;
  final UnheardBecause because;
  final int failed;
  @override
  final bool onChip;
}

typedef LiveWatchTimer = Timer Function(Duration after, void Function() then);

final class LiveWatch<K, V> {
  LiveWatch({
    required Stream<V> Function(K key) start,
    required bool Function(K key, V value) onValue,
    required void Function(K key, Object error) onError,
    bool Function(Object error)? isGoneOrRefused,
    void Function(K key, Object error)? onGoneOrRefused,
    required void Function(String what, Object? error) report,
    void Function(LiveWatchState<K> state)? onState,
    LiveWatchTimer? timer,
  })  : _start = start,
        _onValue = onValue,
        _onError = onError,
        _isGoneOrRefused = isGoneOrRefused,
        _onGoneOrRefused = onGoneOrRefused,
        _report = report,
        _onState = onState,
        _timer = timer ?? Timer.new;

  static const onChipAfter = Duration(seconds: 3);
  static const settledAfter = Duration(seconds: 30);

  static Duration retryAfter(int failed) => failed <= 6
      ? Duration(milliseconds: 500 << (failed - 1))
      : const Duration(seconds: 30);

  final Stream<V> Function(K key) _start;
  final bool Function(K key, V value) _onValue;
  final void Function(K key, Object error) _onError;
  final bool Function(Object error)? _isGoneOrRefused;
  final void Function(K key, Object error)? _onGoneOrRefused;
  final void Function(String what, Object? error) _report;
  final void Function(LiveWatchState<K> state)? _onState;
  final LiveWatchTimer _timer;

  LiveWatchState<K> _state = const NothingToWatch();
  StreamSubscription<V>? _handle;
  int _generation = 0;
  Timer? _retry;
  Timer? _chip;
  Timer? _settle;
  int _failed = 0;
  bool _toldGoneOrRefused = false;

  LiveWatchState<K> get state => _state;
  bool get hasLiveSubscription => _handle != null;
  bool get retryPending => _retry != null;
  bool get chipTimerPending => _chip != null;
  bool get settleTimerPending => _settle != null;

  void show(K? key) {
    if (key == _state.key) return;
    _endWatch();
    _cancelTimers();
    _toldGoneOrRefused = false;
    _failed = 0;
    if (key == null) {
      _become(const NothingToWatch());
      return;
    }
    _startWatch(key, onChip: false);
  }

  void online() {
    if (_state case NotListening(:final key, :final onChip)) {
      _retry?.cancel();
      _retry = null;
      _startWatch(key, onChip: onChip);
    }
  }

  void close() => show(null);

  void _startWatch(K key, {required bool onChip}) {
    final generation = ++_generation;
    _become(WaitingForAnswer(key, failed: _failed, onChip: onChip));
    _armChip(key);
    try {
      _handle = _start(key).listen(
        (value) {
          if (generation != _generation) return;
          _heard(key, value, generation);
        },
        onError: (Object error) {
          if (generation != _generation) return;
          _answeredWithAnError(key, error, generation);
        },
        onDone: () {
          if (generation != _generation) return;
          _handle = null;
          _report('The watch of $key ended.', null);
          _unheard(key, UnheardBecause.ended);
        },
      );
    } catch (error) {
      _report('Watching $key could not start.', error);
      _unheard(key, UnheardBecause.startFailed);
    }
  }

  void _heard(K key, V value, int generation) {
    final applied = _onValue(key, value);
    if (generation != _generation) return;
    if (!applied) {
      if (_state is! AnswersWithAnError<K>) {
        _cancelSettle();
        _become(
            AnswersWithAnError(key, failed: _failed, onChip: _state.onChip));
        _armChip(key);
      }
      return;
    }
    _cancelChip();
    _toldGoneOrRefused = false;
    if (_state is Listening<K>) return;
    _become(Listening(key));
    _settle = _timer(settledAfter, () {
      _settle = null;
      _failed = 0;
    });
  }

  void _answeredWithAnError(K key, Object error, int generation) {
    _onError(key, error);
    if (generation != _generation) return;
    if (!_toldGoneOrRefused && (_isGoneOrRefused?.call(error) ?? false)) {
      _toldGoneOrRefused = true;
      _onGoneOrRefused?.call(key, error);
      if (generation != _generation) return;
    }
    _cancelSettle();
    if (_state is AnswersWithAnError<K>) return;
    _report('$key answered with an error; it is still watched.', error);
    _become(AnswersWithAnError(key, failed: _failed, onChip: _state.onChip));
    _armChip(key);
  }

  void _unheard(K key, UnheardBecause because) {
    _failed++;
    _cancelSettle();
    _become(NotListening(
      key,
      because: because,
      failed: _failed,
      onChip: _state.onChip || _failed >= 2,
    ));
    _armChip(key);
    _retry?.cancel();
    _retry = _timer(retryAfter(_failed), () {
      _retry = null;
      if (_state case NotListening(key: final shown, :final onChip)
          when shown == key) {
        _startWatch(key, onChip: onChip);
      }
    });
  }

  void _armChip(K key) {
    if (_chip != null) return;
    _chip = _timer(onChipAfter, () {
      _chip = null;
      if (_state.key != key || _state.onChip) return;
      switch (_state) {
        case WaitingForAnswer(:final failed):
          _become(WaitingForAnswer(key, failed: failed, onChip: true));
        case AnswersWithAnError(:final failed):
          _become(AnswersWithAnError(key, failed: failed, onChip: true));
        case NotListening(:final because, :final failed):
          _become(NotListening(
            key,
            because: because,
            failed: failed,
            onChip: true,
          ));
        case NothingToWatch() || Listening():
          break;
      }
    });
  }

  void _endWatch() {
    _generation++;
    final ending = _handle;
    _handle = null;
    if (ending == null) return;
    ending.cancel().catchError((Object error) {
      _report('Ending a watch failed.', error);
    });
  }

  void _cancelSettle() {
    _settle?.cancel();
    _settle = null;
  }

  void _cancelChip() {
    _chip?.cancel();
    _chip = null;
  }

  void _cancelTimers() {
    _retry?.cancel();
    _retry = null;
    _cancelSettle();
    _cancelChip();
  }

  void _become(LiveWatchState<K> next) {
    _state = next;
    _onState?.call(next);
  }
}
