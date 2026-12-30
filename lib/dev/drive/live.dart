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
/// what went wrong in the app since the last answer.
@visibleForTesting
Future<Map<String, Object?>> answerLive(Map<String, dynamic> request) async {
  if (request['keys']
      case {'fixed': final List fixed, 'patterns': final List patterns}) {
    _stableKeys =
        _StableKeys({...fixed.cast<String>()}, patterns.cast<String>());
  }
  if (request['close'] == true) {
    await closeStoreLine(appProviderContainer);
    return {};
  }
  final earlier = _untold();
  String? failed;
  var refused = false;
  if (request['step'] case final Map<String, dynamic> step) {
    failed = _refusal(step);
    refused = failed != null;
    if (failed == null) {
      final failedBefore = _failedSteps;
      await _take(step);
      if (_failedSteps > failedBefore) failed = _stepFailure(step);
    }
  }
  if (!refused && (request['step'] != null || request['settle'] == true)) {
    await _settle(const Duration(seconds: 2));
  }
  return {
    'failed': failed,
    'refused': refused,
    'earlier': earlier,
    'errors': _untold(),
    'busy': _notStill(),
    if (request['inspect'] case final asked?)
      'inspect': _inspect(texts: asked == 'text'),
  };
}

/// Why a live session never takes [step]. Nothing about it is logged.
String? _refusal(Map<String, dynamic> step) {
  if (step.containsKey('exit')) {
    return 'exit ends a script, and this is a live session; '
        'use tool/drive/app down';
  }
  if (_types(step) && _passwordOnScreen()) {
    return 'a password field is on screen, and what is typed gets logged; '
        'sign in with {"signIn": true}';
  }
  return null;
}

bool _types(Object? value) => switch (value) {
      Map() => value.containsKey('typeText') ||
          value.containsKey('typeInFocused') ||
          value.containsKey('type') ||
          value.values.any(_types),
      List() => value.any(_types),
      _ => false,
    };

bool _passwordOnScreen() =>
    _elementOrNull((widget) => widget is EditableText && widget.obscureText) !=
    null;

String? _stepFailure(Map<String, dynamic> step) {
  final said = ' FAIL ${jsonEncode(_expand(step))}: ';
  for (final line in _entries.reversed) {
    final at = line.indexOf(said);
    if (at < 0) continue;
    return _withoutStack(line.substring(at + said.length))
        .replaceFirst('Bad state: ', '');
  }
  return null;
}

final _wrong = RegExp(
  r'^\S+ (?:(FLUTTER-ERROR)|(MISPLACED)|REPORT (?:ERROR|WARN)|FAIL (?!\{)) ?(.*)$',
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

String _withoutStack(String line) => line.split(RegExp(r' @ #0\s')).first;

/// Waits until nothing moves, or [longest] has passed.
Future<void> _settle(Duration longest) async {
  final waited = Stopwatch()..start();
  while (_notStill() != null && waited.elapsed < longest) {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
}
