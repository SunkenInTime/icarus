part of '../drive.dart';

/// Steps that use the names inspect prints (controls.dart).
final Map<String, _StepHandler> _namedSteps = {
  'tap': (c, step, value, nth) async {
    await _pressOnName(
      value as String,
      _routeOf(step),
      times: (step['times'] ?? 1) as int,
    );
  },
  'rtap': (c, step, value, nth) async {
    await _pressOnName(value as String, _routeOf(step), secondary: true);
  },
  'hover': (c, step, value, nth) async {
    await _goTo(value as String, _routeOf(step));
  },
  'drag': (c, step, value, nth) async {
    final from = await _goTo(value as String, _routeOf(step));
    final onto = step['to'] as String?;
    await _dragHere(
      onto == null ? from + _point(step, 'by') : (await _lookFor(onto)).$2,
      onto: onto,
    );
  },
  'scroll': (c, step, value, nth) async {
    final at = await _goTo(value as String, _routeOf(step));
    await _wheel(at, (step['by'] as num).toDouble());
  },
  'type': (c, step, value, nth) =>
      _inputSteps['typeInFocused']!(c, step, value, nth),
  'waitShows': (c, step, value, nth) =>
      _waitShows(value as String, (step['seconds'] ?? 10) as num),
  'waitGone': (c, step, value, nth) async {
    final name = value as String;
    final seconds = (step['seconds'] ?? 10) as num;
    try {
      await _waitFor(() => _sightOf(name) == _Sight.away, seconds);
    } on TimeoutException {
      throw StateError(
        _sightOf(name) == _Sight.covered
            ? '$name is only covered, not gone, after $seconds s'
            : '$name is still on screen after $seconds s',
      );
    }
  },
};

Future<void> _waitShows(String name, num seconds) async {
  try {
    await _waitFor(() => _sightOf(name) == _Sight.shown, seconds);
  } on TimeoutException {
    if (_sightOf(name) == _Sight.covered) {
      throw StateError('$name is there, but covered, after $seconds s');
    }
    final close = _closeTo(name, _readScreen());
    throw StateError('nothing on screen is called $name after $seconds s'
        '${close.isEmpty ? '' : '; close: ${close.join(' | ')}'}');
  }
}
