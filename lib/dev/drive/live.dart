part of 'drive.dart';

/// Keeps the app open and takes one step each time tool/drive/app asks. The
/// closing checks never run, so the store stays open.
Future<void> _live(DriveHost host) async {
  if (!kDebugMode || !DriveHost.staysUp) return;
  FilePicker.platform = _NoDialog();
  // A blinking cursor would make two pictures of the same thing differ.
  EditableText.debugDeterministicCursor = true;
  await _begin(host);
  registerExtension('ext.icarus.drive', (_, parameters) async {
    final request = jsonDecode(parameters['request']!) as Map<String, dynamic>;
    return ServiceExtensionResponse.result(
      jsonEncode(await answerLive(request)),
    );
  });
}

/// Where the pointer has been: when, x, y and whether it was pressed.
final _track = <List<Object>>[];

void _trackPointer(PointerEvent event) => _track.add([
      DateTime.now().millisecondsSinceEpoch,
      event.position.dx.round(),
      event.position.dy.round(),
      event.down,
    ]);

/// Starts or stops following the pointer for a film. Answers where it has
/// been, and where the window is on the screen.
Future<Map<String, Object?>> _followPointer(bool on) async {
  final router = GestureBinding.instance.pointerRouter;
  if (on) {
    _track.clear();
    router.addGlobalRoute(_trackPointer);
  } else {
    router.removeGlobalRoute(_trackPointer);
  }
  final window = await windowManager.getPosition();
  return {
    'track': _track,
    'window': [window.dx.round(), window.dy.round()],
  };
}

/// Where the words are that say how long ago something was, what they say, how
/// they look, and where they begin or end to show when a dialog covers the rest:
/// they change by themselves. What only dims the screen covers nothing.
List<List<Object?>> _agesOnScreen() {
  final age = RegExp(r'^(Just now|\d+ ?\w+ ago)$');
  final texts = <(RenderBox, RichText)>[];
  final dims = <RenderObject>[];
  void visit(Element element) {
    if (element.widget is ModalBarrier) {
      if (element.findRenderObject() case final dim?) dims.add(dim);
    }
    if (element.widget case final RichText words
        when age.hasMatch(words.text.toPlainText().trim())) {
      if (_boxOf(element) case final box?) texts.add((box, words));
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  bool shows(RenderBox box, Offset at) {
    final first = hitAt(at).firstOrNull;
    return first != null &&
        (isWithin(first, box) ||
            isWithin(box, first) ||
            dims.any((dim) => isWithin(first, dim)));
  }

  final found = <List<Object?>>[];
  for (final (box, words) in texts) {
    final rect = _rectOf(box);
    final columns = [
      for (var x = rect.left + 0.5; x < rect.right; x++) x,
    ];
    bool showsAt(double x) => shows(box, Offset(x, rect.center.dy));
    // Nothing smaller than an age covers one, so its ends and middle tell.
    final whole = [columns.first, rect.center.dx, columns.last].every(showsAt);
    final seen = whole ? columns : [...columns.where(showsAt)];
    if (seen.isEmpty) continue;
    found.add([
      rect.left,
      rect.top,
      rect.width,
      rect.height,
      words.text.toPlainText(),
      '${words.text.style}',
      seen.first < rect.left + 1 ? null : seen.first.ceil(),
      seen.last > rect.right - 1.5 ? null : seen.last.floor(),
    ]);
  }
  return found;
}

/// What is on screen for only a while, or only after one. A person pauses
/// between steps and a replay doesn't, so two looks can differ by it alone.
List<String> _passing() {
  final screen = _readScreen();
  final c = appProviderContainer;
  return [
    for (final words in screen.messages) 'the message "$words"',
    for (final words in screen.tooltipWords) 'the tooltip "$words"',
    for (final scope in screen.scopes) 'an open $scope',
    if (screen.route == 'editor' &&
        !_syncMayBeOld &&
        c.exists(cloudSyncStatusProvider))
      'the sync status "${c.read(cloudSyncStatusProvider).name}"',
  ]..sort();
}

/// Set while a look is taken. Has `before`, the path of the picture it is
/// compared with and what was told about that one, when there is one.
Map<String, dynamic>? _looking;

/// Whether the wait for stillness before this step ran out.
var _restless = false;

/// What is told about the frame a look is taken of.
Map<String, Object?>? _look;

/// Reads the frame a look is about to be taken of. When something passes that
/// didn't then, or the other way round, waits for it and reads again.
Future<void> _readLook(Map<String, dynamic>? before) async {
  // A message on its way out is there in words, and looks different each time.
  // Where something never stops, such as a spinner, one wait is enough: during
  // more of them a message could come and go.
  if (!_restless && _notStill() != null) {
    _restless = !await _settle(const Duration(seconds: 2));
    await _frames();
  }
  _look = _lookNow();
  if (before == null || _look == null) return;
  final passing = (before['passing'] as List).cast<String>();
  if (!listEquals(_look!['passing'] as List<String>, passing)) {
    _noteFresh(_look!['passing'] as List<String>, before);
    await _awaitWhatPasses(passing, before);
  }
  _look?['missed'] = [
    for (final one in _fresh)
      if (!(_look!['passing'] as List<String>).contains(one)) one,
  ];
}

/// Messages and tooltips the session before the edit had never shown.
final _fresh = <String>{};

void _noteFresh(List<String> now, Map<String, dynamic> before) =>
    _fresh.addAll(now.where((one) =>
        RegExp('^the (message|tooltip)').hasMatch(one) &&
        !(before['passing'] as List).contains(one) &&
        !(before['seen'] as List).contains(one)));

Future<void> _awaitWhatPasses(
  List<String> passing,
  Map<String, dynamic> before,
) async {
  try {
    await _waitUntilPassed(passing, before);
  } catch (error) {
    // The picture is taken without it, and says what it couldn't tell.
    _log('LOOK not awaited: ${_lines('$error', 1, '')}');
  }
  await _frames();
  _look = _lookNow();
}

/// Null when it can't be read. The look is still a picture then.
Map<String, Object?>? _lookNow() {
  try {
    return {'ages': _agesOnScreen(), 'passing': _passing()};
  } catch (error) {
    _log('LOOK not read: ${_lines('$error', 1, '')}');
    return null;
  }
}

/// Waits until only [passing] is there, as it was [before], for as long as a
/// message stays. A new one isn't waited out: the picture is there to show it.
Future<void> _waitUntilPassed(
  List<String> passing,
  Map<String, dynamic> before,
) async {
  final waited = Stopwatch()..start();
  final added = Stopwatch();
  while (waited.elapsed < const Duration(seconds: 4) &&
      added.elapsed < const Duration(seconds: 1)) {
    final now = _passing();
    if (listEquals(now, passing)) break;
    _noteFresh(now, before);
    if (now.any(_fresh.contains)) {
      // The second is for the rest of the screen to come to rest.
      if (_restless) break;
      added.start();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (!_restless) await _settle(const Duration(seconds: 2));
}

/// The log lines already told to the launcher.
var _told = 0;

/// Takes the step in [request], when it has one, and says how it went and
/// what went wrong in the app since the last answer. A request that only asks
/// whether the app is alive takes nothing from the answer after it.
@visibleForTesting
Future<Map<String, Object?>> answerLive(Map<String, dynamic> request) async {
  if (request['alive'] == true) return {};
  if (request['track'] case final bool on) return _followPointer(on);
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
  Map<String, Object?>? ended;
  // A strategy is named before anything can close it, and once the waits for
  // it are over.
  if (request['compare'] == true) await _nameTheOpenStrategy();
  if (request['end'] == true) ended = await _endLive();
  String? failed;
  String? skipped;
  var settles = request['settle'] == true;
  _look = null;
  if (request['step'] case final Map<String, dynamic> step) {
    _notes.clear();
    failed = _refusal(step);
    if (failed == null) {
      settles = request['settle'] != false;
      final before = ((request['look'] as Map?)?['before'] as Map?)
          ?.cast<String, dynamic>();
      _fresh.clear();
      if (before != null && _notStill() != null) {
        _noteFresh([...?_lookNow()?['passing'] as List<String>?], before);
      }
      _restless = request['still'] == true &&
          !await _settle(Duration(seconds: _fresh.isEmpty ? 2 : 1));
      final from = _entries.length;
      _patience = Duration(seconds: (request['patience'] ?? 0) as int);
      if (_shortcut(step) == 'jump' && step['path'] != 'jump') {
        _notes.add('this step jumps the mouse; tap, hover and drag move it as '
            'a hand does');
      }
      _looking = (request['look'] as Map?)?.cast();
      try {
        await _take(step);
      } finally {
        _looking = null;
      }
      failed = _said('FAIL', step, from);
      skipped = _said('SKIP', step, from);
    }
  }
  if (request['opening'] case final List<dynamic> steps) {
    _saidAtOpening.clear();
    failed = await _openWith(steps.cast());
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
    'shortcut': switch (request['step']) {
      final Map<String, dynamic> step => _shortcut(step),
      _ => null,
    },
    'ended': ended,
    'notes': [..._notes],
    if (request['opening'] != null) 'said': [..._saidAtOpening],
    if (request['steps'] == true) 'steps': [..._stepHandlers.keys],
    'size': [size.width.round(), size.height.round()],
    if (_look case final look?) 'look': look,
    'earlier': earlier,
    'errors': _untold(),
    'busy': _notStill(),
    'inspect': shown,
  };
}

/// As before the first step that uses the mouse: it is over nothing. Nobody else
/// gets to do this, because the next press would arrive without a way there.
Future<void> _takeMouseAway() async {
  if (_mouseAt case final at?) {
    GestureBinding.instance.handlePointerEvent(
      PointerRemovedEvent(kind: PointerDeviceKind.mouse, position: at),
    );
    _mouseAt = null;
  }
  await _frames(2);
}

/// What the app said while it opened. It would be in the first picture, so that
/// waits until it is gone, and the answer tells it.
final _saidAtOpening = <String>{};

Future<void> _untilNoToast(Duration longest) async {
  final waited = Stopwatch()..start();
  while (waited.elapsed < longest &&
      _countOf((w) => '${w.runtimeType}' == 'ToastHolderWidget') > 0) {
    _saidAtOpening.addAll(_readScreen().messages);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// Takes the launcher's own [steps] to where the work begins, all in one
/// request. It isn't a step, so nothing anybody records can hide in it. Answers
/// what went wrong, or null.
Future<String?> _openWith(List<Map<String, dynamic>> steps) async {
  for (final step in steps) {
    try {
      switch (step.keys.first) {
        case 'mouseAway':
          await _takeMouseAway();
        case 'untilNoToast':
          await _untilNoToast(Duration(seconds: step['untilNoToast'] as int));
        default:
          await _run(step);
      }
      _log('ok opening ${jsonEncode(step)}');
    } catch (error) {
      _log('${step['optional'] == true ? 'SKIP' : 'FAIL'} opening '
          '${jsonEncode(step)}: $error');
      if (step['optional'] != true) return '${step.keys.first}: $error';
    } finally {
      await _flush();
    }
  }
  return null;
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
Future<bool> _settle(Duration longest) async {
  final waited = Stopwatch()..start();
  while (_notStill() != null) {
    if (waited.elapsed >= longest) return false;
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  return true;
}
