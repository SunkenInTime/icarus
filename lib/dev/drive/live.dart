part of 'drive.dart';

/// Keeps the app open and takes one step each time tool/drive/app asks. The
/// closing checks never run, so the store stays open.
Future<void> _live(DriveHost host) async {
  if (!kDebugMode || !DriveHost.staysUp) return;
  FilePicker.platform = _NoDialog();
  await _begin(host);
  registerExtension('ext.icarus.drive', (_, parameters) async {
    final request = jsonDecode(parameters['request']!) as Map<String, dynamic>;
    return ServiceExtensionResponse.result(
      jsonEncode(await answerLive(request)),
    );
  });
}

/// The log lines already told to the launcher.
var _told = 0;

/// Takes the step in [request], when it has one, and says how it went and
/// what went wrong in the app since the last answer. A request that only asks
/// whether the app is alive takes nothing from the answer after it.
@visibleForTesting
Future<Map<String, Object?>> answerLive(Map<String, dynamic> request) async {
  if (request['alive'] == true) return {};
  if (request['keys']
      case {'fixed': final List fixed, 'patterns': final List patterns}) {
    _stableKeys =
        _StableKeys({...fixed.cast<String>()}, patterns.cast<String>());
  }
  if (request['close'] == true) {
    final line = await closeStoreLine(appProviderContainer);
    return {
      if (line != null && line.startsWith('FAIL')) 'failed': line.substring(5),
    };
  }
  final earlier = _untold();
  String? failed;
  String? skipped;
  var settles = request['settle'] == true;
  if (request['step'] case final Map<String, dynamic> step) {
    _notes.clear();
    failed = _refusal(step);
    if (failed == null) {
      settles = true;
      final from = _entries.length;
      await _take(step);
      failed = _said('FAIL', step, from);
      skipped = _said('SKIP', step, from);
    }
  }
  if (settles) await _settle(const Duration(seconds: 2));
  final shown = switch (request['inspect']) {
    null => null,
    final asked => _screenNow(texts: asked == 'text'),
  };
  final view = PlatformDispatcher.instance.implicitView!;
  final size = view.physicalSize / view.devicePixelRatio;
  return {
    'failed': failed,
    'skipped': skipped,
    'notes': [..._notes],
    if (request['steps'] == true) 'steps': [..._stepHandlers.keys],
    'size': [size.width.round(), size.height.round()],
    'earlier': earlier,
    'errors': _untold(),
    'busy': _notStill(),
    'inspect': shown,
  };
}

/// What is on screen. A screen that can't be read is an error like any other,
/// so the answer still says how the step went.
Map<String, Object?>? _screenNow({required bool texts}) {
  try {
    return _inspect(texts: texts);
  } catch (error, stack) {
    _log('FAIL reading the screen: $error @ ${_lines('$stack', 8, ' | ')}');
    return null;
  }
}

/// Why a live session never takes [step]. Nothing about it is logged.
String? _refusal(Map<String, dynamic> step) {
  if (step.containsKey('exit')) {
    return 'exit ends a script, and this is a live session; '
        'use tool/drive/app down';
  }
  if (step.containsKey('afterChecks')) {
    return 'afterChecks steps are taken when a script ends, and a live session '
        'has no such end; take them as steps of their own';
  }
  if (_types(step) && _passwordOnScreen()) {
    return 'a password field is on screen, and what is typed gets logged; '
        'sign in with {"signIn": true}';
  }
  // It could be a misspelled step that types, so it isn't logged.
  if (step.keys.firstOrNull case final name?
      when !_stepHandlers.containsKey(name)) {
    return 'no step called $name';
  }
  return null;
}

/// Whether [value] is a step that types, even with its name misspelled.
bool _types(Object? value) => switch (value) {
      Map() =>
        value.keys.any((key) => '$key'.toLowerCase().startsWith('type')) ||
            value.values.any(_types),
      List() => value.any(_types),
      _ => false,
    };

bool _passwordOnScreen() =>
    _elementOrNull((widget) => widget is EditableText && widget.obscureText) !=
    null;

/// Why [step] ended as [outcome], from the log since [from]. Null when it
/// didn't.
String? _said(String outcome, Map<String, dynamic> step, int from) {
  final said = ' $outcome ${jsonEncode(_expand(step))}: ';
  for (final line in _entries.skip(from)) {
    final at = line.indexOf(said);
    if (at < 0) continue;
    return _withoutStack(line.substring(at + said.length))
        .replaceFirst('Bad state: ', '');
  }
  return null;
}

final _wrong = RegExp(
  r'^\S+ (?:(FLUTTER-ERROR)|(MISPLACED)|REPORT (?:ERROR|WARN)|FAIL (?!\{)) ?(.*)$',
  // Many of Flutter's own errors have line breaks.
  dotAll: true,
);

List<Map<String, String>> _untold() {
  final lines = _entries.sublist(_told);
  _told = _entries.length;
  return [
    for (final line in lines)
      if (_wrong.firstMatch(line) case final match?)
        {
          'kind': match[1] != null
              ? 'flutter'
              : match[2] != null
                  ? 'misplaced'
                  : line.contains(' REPORT ')
                      ? 'report'
                      : 'store',
          'text': _withoutStack(match[3]!),
        },
  ];
}

String _withoutStack(String line) => line.split(RegExp(r' @ (?:#0\s|$)')).first;

/// Waits until nothing moves, or [longest] has passed.
Future<void> _settle(Duration longest) async {
  final waited = Stopwatch()..start();
  while (_notStill() != null && waited.elapsed < longest) {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
}
