part of '../drive.dart';

final Map<String, _StepHandler> _waitSteps = {
  'wait': (c, step, value, nth) async {
    await _seconds(value as num);
  },
  'soak': (c, step, value, nth) async {
    final until = DateTime.now().add(
      Duration(milliseconds: ((value as num) * 1000).round()),
    );
    while (DateTime.now().isBefore(until)) {
      await _checkItems();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  },
  'waitText': (c, step, value, nth) async {
    final gone = step['gone'] == true;
    final containing = step['containing'] == true;
    await _waitFor(() {
      try {
        _centerOf((w) => containing
            ? _textOf(w)?.contains(value as String) ?? false
            : _isText(w, value as String));
        return !gone;
      } on StateError {
        return gone;
      }
    }, (step['seconds'] ?? 120) as num);
  },
  'waitSettled': (c, step, value, nth) async {
    try {
      await _waitFor(_settled, value as num);
    } on TimeoutException {
      throw StateError('not settled: ${_probe()}');
    }
  },
  'waitAppReady': (c, step, value, nth) async {
    await _waitUntilReady(_appNotReady, value as num);
  },
  'waitEditor': (c, step, value, nth) async {
    await _waitUntilReady(
      () => _editorNotReady(value is String ? value : null),
      (step['seconds'] ?? 60) as num,
    );
  },
  'waitStill': (c, step, value, nth) async {
    await _waitUntilReady(_notStill, value as num);
  },
  // Several steps as one, for the way to where the work begins.
  'all': (c, step, value, nth) async {
    for (final raw in value as List) {
      final one = (raw as Map).cast<String, dynamic>();
      try {
        await _run(one);
      } catch (error) {
        if (one['optional'] == true) continue;
        throw StateError('${one.keys.first}: $error');
      }
    }
  },
  'waitNoToast': (c, step, value, nth) async {
    await _waitFor(
      () => _countOf((w) => '${w.runtimeType}' == 'ToastHolderWidget') == 0,
      value as num,
    );
  },
  'waitFile': (c, step, value, nth) async {
    await _waitUntil(
      () => _host.exists(value as String),
      (step['seconds'] ?? 300) as num,
    );
  },
  'signal': (c, step, value, nth) async {
    await _host.signal(value as String);
  },
  'waitSignal': (c, step, value, nth) async {
    await _waitUntil(
      () => _host.signalled(value as String),
      (step['seconds'] ?? 300) as num,
    );
  },
  'afterChecks': (c, step, value, nth) {
    _afterChecks.addAll([
      for (final later in value as List)
        (later as Map).cast<String, dynamic>(),
    ]);
  },
  'killNow': (c, step, value, nth) async {
    _log('KILLED by the script');
    await _flush();
    _host.quit(9);
  },
  'writeText': (c, step, value, nth) async {
    await _host.writeText(step['file'] as String, value as String);
    _log('WROTE ${step['file']}');
  },
  'continueRun': (c, step, value, nth) async {
    _runId = (await _host.readText(value as String)).trim();
    _log('RUN continues $_runId');
  },
};
