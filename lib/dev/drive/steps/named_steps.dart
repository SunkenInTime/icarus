part of '../drive.dart';

/// Steps that use the names inspect prints (controls.dart).
final Map<String, _StepHandler> _namedSteps = {
  'tap': (c, step, value, nth) async {
    await _tap(await _reach(value as String),
        times: (step['times'] ?? 1) as int);
  },
  'rtap': (c, step, value, nth) async {
    await _tap(await _reach(value as String), secondary: true);
  },
  'hover': (c, step, value, nth) async {
    await _hover(await _reach(value as String));
  },
  'drag': (c, step, value, nth) async {
    final from = await _reach(value as String);
    await _drag([
      from,
      step['to'] == null
          ? from + _point(step, 'by')
          : await _reach(step['to'] as String),
    ]);
  },
  'scroll': (c, step, value, nth) async {
    await _wheel(await _reach(value as String), (step['by'] as num).toDouble());
  },
  'type': (c, step, value, nth) =>
      _inputSteps['typeInFocused']!(c, step, value, nth),
  'waitShows': (c, step, value, nth) async {
    final name = value as String;
    final seconds = (step['seconds'] ?? 10) as num;
    try {
      await _waitFor(() => _shows(name), seconds);
    } on TimeoutException {
      final close = _closeTo(name, _readScreen());
      throw StateError('nothing on screen is called $name after $seconds s'
          '${close.isEmpty ? '' : '; close: ${close.join(' | ')}'}');
    }
  },
  'waitGone': (c, step, value, nth) async {
    final name = value as String;
    final seconds = (step['seconds'] ?? 10) as num;
    try {
      await _waitFor(() => !_shows(name), seconds);
    } on TimeoutException {
      throw StateError('$name is still on screen after $seconds s');
    }
  },
};
