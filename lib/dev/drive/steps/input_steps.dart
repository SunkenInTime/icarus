part of '../drive.dart';

final Map<String, _StepHandler> _inputSteps = {
  'tapText': (c, step, value, nth) async {
    await _tap(
      clickableCenterOf(
        note: _log,
        (w) => _isText(w, value as String),
        what: 'tapText "$value"',
        disabled: step['disabled'] == true,
        nth: nth,
      ),
      secondary: step['button'] == 'secondary',
      markAtRelease: step['mark'] as String?,
      touch: step['touch'] == true,
    );
  },
  'tapKey': (c, step, value, nth) async {
    await _tap(
      clickableCenterOf(
        note: _log,
        (w) => _hasKey(w, value as String),
        what: 'tapKey "$value"',
        disabled: step['disabled'] == true,
        nth: nth,
      ),
      secondary: step['button'] == 'secondary',
      markAtRelease: step['mark'] as String?,
    );
  },
  // As before the first step that uses the mouse: it is over nothing.
  'mouseAway': (c, step, value, nth) async {
    if (_mouseAt case final at?) {
      GestureBinding.instance.handlePointerEvent(
        PointerRemovedEvent(kind: PointerDeviceKind.mouse, position: at),
      );
      _mouseAt = null;
    }
    await _frames(2);
  },
  'tapIcon': (c, step, value, nth) async {
    final icon = _icons[value as String]!;
    await _tap(clickableCenterOf(
      note: _log,
      (w) => w is Icon && w.icon == icon,
      what: 'tapIcon "$value"',
      disabled: step['disabled'] == true,
      nth: nth,
    ));
  },
  'tapAt': (c, step, value, nth) async {
    await _tap(
      _point(step, 'tapAt'),
      secondary: step['button'] == 'secondary',
      hold: Duration(
        milliseconds: (((step['hold'] ?? 0.06) as num) * 1000).round(),
      ),
    );
  },
  'backButton': (c, step, value, nth) async {
    _pressMouse(_point(step, 'backButton'), buttons: kBackMouseButton);
    await _frames();
  },
  'closeWindow': (c, step, value, nth) async {
    await windowManager.close();
    await _frames();
  },
  'hoverAt': (c, step, value, nth) async {
    await _hover(_point(step, 'hoverAt'));
  },
  'tapWords': (c, step, value, nth) async {
    await _tap(
      _wordsPoint(value as String, nth: nth, clickable: true),
      secondary: step['button'] == 'secondary',
      times: (step['times'] ?? 1) as int,
      touch: step['touch'] == true,
    );
  },
  'hoverWords': (c, step, value, nth) async {
    await _hover(_wordsPoint(value as String, nth: nth));
  },
  'dragKey': (c, step, value, nth) async {
    final from = _leftEdgeOfKey(value as String);
    await _drag([from, from + _point(step, 'by')]);
  },
  'dragWords': (c, step, value, nth) async {
    final from = _wordsPoint(value as String, nth: nth, clickable: true);
    await _drag([from, from + _point(step, 'by')]);
  },
  'tapDoor': (c, step, value, nth) async {
    await _tap(_doorPoint(value as String));
  },
  'hoverDoor': (c, step, value, nth) async {
    await _hover(_doorPoint(value as String));
  },
  'dragAt': (c, step, value, nth) async {
    await _drag(
      [_point(step, 'dragAt'), _point(step, 'dragAt', 2)],
      markAtRelease: step['mark'] as String?,
    );
  },
  'path': (c, step, value, nth) async {
    final points = <Offset>[];
    final stepsAt = <int, List<Map<String, Object?>>>{};
    for (final entry in value as List) {
      if (entry case final Map held) {
        (stepsAt[points.length - 1] ??= []).add(held.cast<String, Object?>());
      } else {
        final xy = (entry as List).cast<num>();
        points.add(Offset(xy[0].toDouble(), xy[1].toDouble()));
      }
    }
    await _drag(points,
        stepsPerLeg: 6,
        shotWhileHeld: step['held'] as String?,
        stepsAt: stepsAt);
  },
  'scrollAt': (c, step, value, nth) async {
    final xy = (value as List).cast<num>();
    await _wheel(
        Offset(xy[0].toDouble(), xy[1].toDouble()), xy[2].toDouble());
  },
  'scrollTo': (c, step, value, nth) async {
    final at = _point(step, 'at');
    final where = '(${at.dx.round()}, ${at.dy.round()})';
    bool tappable() {
      try {
        clickableCenterOf((w) => _isText(w, value as String),
            what: 'scrollTo "$value"');
        return true;
      } on StateError {
        return false;
      }
    }

    var scrolls = 0;
    while (!tappable()) {
      if (scrolls == 60) {
        throw StateError('"$value" could not be tapped after $scrolls '
            'wheel turns at $where');
      }
      await _wheel(at, 200);
      scrolls++;
    }
    _log('SCROLLED $scrolls wheel turns at $where to "$value"');
  },
  'panScroll': (c, step, value, nth) async {
    final v = (value as List).cast<num>();
    await _panScroll(
      Offset(v[0].toDouble(), v[1].toDouble()),
      v[2].toDouble(),
      Duration(milliseconds: v[3].toInt()),
    );
  },
  'key': (c, step, value, nth) async {
    await _expectKeyFocus();
    if (step['mark'] case final String mark) {
      _marks[mark] = Stopwatch()..start();
    }
    if (value == 'enter') {
      _pressEnter();
    } else {
      _press([value as String]);
      if (_keys[value]?.$3 != null && _editing()) {
        _notes.add('a key types nothing in a text field; type does');
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _frames();
  },
  'keyCombo': (c, step, value, nth) async {
    await _expectKeyFocus();
    _press((value as List).cast<String>());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _frames();
  },
  'holdKey': (c, step, value, nth) async {
    _sendKeys([_keyDown(value as String)]);
    await _frames();
  },
  'letGoKey': (c, step, value, nth) async {
    _sendKeys([_keyUp(value as String)]);
    await _frames();
  },
  'typeInFocused': (c, step, value, nth) async {
    final text = value as String;
    _focusedField().userUpdateTextEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    await _frames();
  },
  'submitFocused': (c, step, value, nth) async {
    _focusedField().performAction(TextInputAction.done);
    await _frames();
  },
  'typeText': (c, step, value, nth) async {
    _typeInto(value as String);
    await _frames();
  },
  'resize': (c, step, value, nth) async {
    final wh = (value as List).cast<num>();
    await windowManager.setSize(Size(wh[0].toDouble(), wh[1].toDouble()));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _frames();
  },
  'tapCheckboxBeside': (c, step, value, nth) async {
    final title = _centerOf((w) => _isText(w, value as String));
    final boxes = <Offset>[];
    for (var nth = 0;; nth++) {
      try {
        boxes.add(_centerOf((w) => w is ShadCheckbox, nth: nth));
      } on StateError {
        break;
      }
    }
    if (boxes.isEmpty) throw StateError('no checkbox is shown');
    boxes.sort(
        (a, b) => (a.dy - title.dy).abs().compareTo((b.dy - title.dy).abs()));
    await _tap(boxes.first);
  },
  'tapItem': (c, step, value, nth) async {
    await _tap(
      _itemCenter(_itemId(value as String)),
      secondary: step['button'] == 'secondary',
    );
  },
  'dragAgent': (c, step, value, nth) async {
    final id = _itemId(value as String);
    final from = _itemCenter(id);
    await _drag(
      [
        from,
        step['toWorld'] == null
            ? from + _point(step, 'by')
            : _canvasPointOnScreen(_point(step, 'toWorld')),
      ],
      stepsPerLeg: ((step['steps'] ?? 30) as num).toInt(),
      shotWhileHeld: step['held'] as String?,
      stepsAt: {
        1: [
          for (final held in (step['whileHeld'] ?? const []) as List)
            (held as Map).cast<String, Object?>(),
        ],
      },
    );
  },
  'hoverAgent': (c, step, value, nth) async {
    final id = value as String;
    final at = _centerOf(
        (w) => w is AgentWidget && (w.id == id || w.lineUpId == id));
    await _hover(at);
  },
  'tapAgent': (c, step, value, nth) async {
    final id = value as String;
    final at = _centerOf(
        (w) => w is AgentWidget && (w.id == id || w.lineUpId == id));
    await _tap(at, secondary: step['button'] == 'secondary');
  },
  'dropFiles': (c, step, value, nth) async {
    final at = _point(step, 'at');
    void send(String method, Object? arguments) => ui.channelBuffers.push(
          'desktop_drop',
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall(method, arguments)),
          (_) {},
        );
    send('entered', [at.dx, at.dy]);
    await _frames();
    send('performOperation', (value as List).cast<String>());
  },
  'fakeSaveDir': (c, step, value, nth) {
    FilePicker.platform = _FakeSaver(value as String, step['as'] as String?);
  },
  'fakePick': (c, step, value, nth) {
    FilePicker.platform = _FakeOpener(value as String);
  },
  'clipboard': (c, step, value, nth) async {
    final result = await Process.run('pwsh', [
      '-NoProfile',
      '-STA',
      '-File',
      Platform.environment['ICARUS_DRIVE_SET_CLIPBOARD']!,
      value as String,
      if (step['file'] == true) '-File',
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
  },
};
