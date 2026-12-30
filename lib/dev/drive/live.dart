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
    await closeStoreLine(appProviderContainer);
    return {};
  }
  final earlier = _untold();
  Map<String, Object?>? ended;
  if (request['end'] == true) ended = await _endLive();
  String? failed;
  String? skipped;
  var settles = request['settle'] == true;
  if (request['step'] case final Map<String, dynamic> step) {
    _notes.clear();
    failed = _refusal(step);
    if (failed == null) {
      settles = request['settle'] != false;
      if (request['still'] == true) await _settle(const Duration(seconds: 2));
      final from = _entries.length;
      if (await _awaited(request['awaits'], step)) await _take(step);
      failed = _said('FAIL', step, from);
      skipped = _said('SKIP', step, from);
    }
  }
  if (settles) await _settle(const Duration(seconds: 2));
  if (request['compare'] == true) await _nameTheOpenStrategy();
  final shown = switch (request['inspect']) {
    null => null,
    final asked => _screenNow(texts: asked == 'text'),
  };
  final view = PlatformDispatcher.instance.implicitView!;
  final size = view.physicalSize / view.devicePixelRatio;
  return {
    'failed': failed,
    'skipped': skipped,
    'shortcut': switch (request['step']) {
      final Map<String, dynamic> step => _shortcut(step),
      _ => null,
    },
    'ended': ended,
    'notes': [..._notes],
    if (request['steps'] == true) 'steps': [..._stepHandlers.keys],
    'size': [size.width.round(), size.height.round()],
    'earlier': earlier,
    'errors': _untold(),
    'busy': _notStill(),
    'inspect': shown,
  };
}

/// Waits for the [names] that [step] uses. A replay is quicker than whoever
/// recorded it, who had looked before pressing.
Future<bool> _awaited(Object? names, Map<String, dynamic> step) async {
  try {
    for (final name in names as List? ?? const []) {
      await _waitShows(name as String, 10);
    }
    return true;
  } catch (error) {
    _failedSteps++;
    _log('FAIL ${jsonEncode(_expand(step))}: $error');
    return false;
  }
}

/// What [step] does that no player can: it changes something without the
/// screen, or its mouse jumps.
String? _shortcut(Map<String, dynamic> step) {
  final name = step.keys.first;
  if (_editorSteps.containsKey(name) ||
      _timingSteps.containsKey(name) ||
      _storeSteps.containsKey(name) ||
      const {'dropFiles', 'fakePick', 'clipboard'}.contains(name)) {
    return RegExp('^(expect|storeExpect|wait|storeWait)').hasMatch(name)
        ? null
        : 'setup';
  }
  return step['path'] == 'jump' ||
          _inputSteps.containsKey(name) &&
              RegExp('^(tap|hover|drag|path|scroll|pan)').hasMatch(name)
      ? 'jump'
      : null;
}

/// Has the closing checks compare the strategy that is open with the
/// server's copy. A strategy this fails for would look compared, so it counts
/// as a failure.
Future<void> _nameTheOpenStrategy() async {
  final c = appProviderContainer;
  if (!c.exists(strategyProvider)) return;
  final open = c.read(strategyProvider);
  if (open.strategyId == null || open.source != StrategySource.cloud) return;
  if (_cloudStore.expected.any((named) => named.id == open.strategyId)) return;
  try {
    await _waitFor(
      () =>
          c
              .read(remoteEditorSnapshotProvider)
              .valueOrNull
              ?.shell
              .header
              .publicId ==
          open.strategyId,
      30,
    );
    _cloudStore.expected
        .add(await expectStrategy(c, true, const Duration(seconds: 60)));
  } catch (error) {
    _failedSteps++;
    _log('FAIL naming "${open.strategyName}" for the comparison with the '
        'server: $error');
  }
}

/// Takes the closing checks and says how they went. The app is no use
/// afterwards.
Future<Map<String, Object?>> _endLive() async {
  _releaseHeldReads();
  _cloudStore.onlyLooks = _cloudStore.expected.isEmpty;
  final from = _entries.length;
  await _end();
  final lines = _entries.skip(from).join('\n');
  return {
    'clean': lines.contains(RegExp(r' SUMMARY .* CLEAN')),
    'compared': [
      for (final (:id, :name) in _cloudStore.expected)
        {
          'name': name,
          'pages': RegExp(
            'CLOUDSTORE compared [^\n]*: $id '
            "(?:equal to[^\n]*, (\\d+) pages|the (\\d+) pages compared equal)",
          )
              .allMatches(lines)
              .map((match) => int.parse(match[1] ?? match[2]!))
              .fold<int?>(null, (least, n) => math.min(least ?? n, n)),
          'left': RegExp('$id [^\n]*?(\\d+ of \\d+ pages not compared)')
              .firstMatch(lines)?[1],
        },
    ],
    'unjudged': _unjudgedPages.length,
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
