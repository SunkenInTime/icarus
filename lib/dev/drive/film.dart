// Filming: the driver renders the app one frame at a time on a clock it steps
// itself, and saves every frame. The footage has no dropped frames and no
// screen recorder in it, at any size, however slow the machine is. The mouse
// is not drawn: where it is and when it presses is written beside the video,
// one line per frame, so the cursor is added afterwards and can be redrawn
// without filming again.
//
// Steps
//   {"film": path, "fps": 60?, "scale": 2?}   starts; writes path.mp4 through
//                                      ffmpeg and path.json when it stops.
//                                      scale: pixels drawn per logical pixel
//   {"filmStop": 1}
//   {"hold": s}                        s seconds of film
//   {"move": [x, y], "ms": n?}         the mouse travels there
//   {"moveText": t} {"moveKey": k}     to the middle of a widget
//   {"click": [x, y], "button": "secondary"?}   travels there and clicks
//   {"clickText": t, "nth": n?}  {"clickKey": k, "nth": n?}  {"clickIcon": name}
//   {"pull": [[x, y], ...], "ms": n?}  travels to the first point, presses,
//                                      moves through the rest, lets go
//   {"cue": name}                      names this frame in path.json
//   {"type": text, "cps": 14?}         types into the last text field on
//                                      screen, a letter at a time
//
// Animations the app runs on tickers follow the film's clock. Timers and
// stopwatches in the app still run on the wall clock, which is faster than
// the film, so a delay the app times that way looks shorter on film.
part of 'drive.dart';

_Film? _film;

class _Film {
  _Film(this.path, this.fps, this.scale);

  final String path;
  final int fps;
  final double scale;

  Process? _ffmpeg;
  RandomAccessFile? _pipe;
  final _mouse = <List<num>>[];
  final _cues = <Map<String, Object>>[];
  late final Duration _start;
  late final ui.FrameCallback? _engineBegin;
  late final ui.VoidCallback? _engineDraw;
  late final Size _logical;
  var _width = 0;
  var _height = 0;
  var _running = false;
  Completer<void>? _stopped;
  final _waiters = <(int, Completer<void>)>[];
  // Microseconds spent drawing, making the image, reading its pixels and
  // handing them to the encoder.
  final _spent = [0, 0, 0, 0];

  int get frame => _mouse.length;
  Duration get clock => Duration(microseconds: frame * 1000000 ~/ fps);

  Future<void> start() async {
    final binding = WidgetsBinding.instance;
    final view = RendererBinding.instance.renderViews.first;
    final ratio = view.flutterView.devicePixelRatio;
    _logical = view.size;
    // From here the engine's own frames do nothing: the film draws them.
    final dispatcher = binding.platformDispatcher;
    _engineBegin = dispatcher.onBeginFrame;
    _engineDraw = dispatcher.onDrawFrame;
    dispatcher.onBeginFrame = (_) {};
    dispatcher.onDrawFrame = () {};
    _start = binding.currentSystemFrameTimeStamp;
    _running = true;
    _stopped = Completer<void>();
    _log('FILM start $path at $fps, '
        'window ${_logical.width}x${_logical.height} ratio $ratio');
    unawaited(_roll(view, ratio));
  }

  Future<void> _roll(RenderView view, double ratio) async {
    final binding = WidgetsBinding.instance;
    try {
      while (_running) {
        final stamp = _start +
            Duration(microseconds: (frame + 1) * 1000000 ~/ fps);
        final watch = Stopwatch()..start();
        binding.handleBeginFrame(stamp);
        binding.handleDrawFrame();
        _spent[0] += watch.elapsedMicroseconds;
        watch.reset();
        final layer =
            // The root layer is what the window shows.
            // ignore: invalid_use_of_protected_member
            view.debugLayer as OffsetLayer? ?? (view.layer as OffsetLayer);
        final image = await layer.toImage(
          Offset.zero & (_logical * ratio),
          pixelRatio: scale / ratio,
        );
        _spent[1] += watch.elapsedMicroseconds;
        watch.reset();
        final bytes = await image.toByteData();
        _spent[2] += watch.elapsedMicroseconds;
        watch.reset();
        final ffmpeg = _ffmpeg ??= await _encoder(image.width, image.height);
        image.dispose();
        // Straight into the pipe: a process's stdin takes a quarter of a
        // second to pass a 4K frame along.
        _pipe!.writeFromSync(bytes!.buffer.asUint8List());
        _spent[3] += watch.elapsedMicroseconds;
        final at = _mouseAt;
        _mouse.add([
          at == null ? -1 : _round(at.dx),
          at == null ? -1 : _round(at.dy),
          _filmButtons,
        ]);
        for (final waiter in [..._waiters]) {
          if (frame >= waiter.$1) {
            _waiters.remove(waiter);
            waiter.$2.complete();
          }
        }
        // Lets timers, the network and the script run between frames.
        await Future<void>.delayed(Duration.zero);
      }
    } catch (error, stack) {
      _log('FILM FAILED $error\n$stack');
      _failedSteps++;
    } finally {
      _stopped!.complete();
    }
  }

  Future<Process> _encoder(int width, int height) async {
    _width = width;
    _height = height;
    final pipe = '$path.frames';
    if (File(pipe).existsSync()) File(pipe).deleteSync();
    final made = Process.runSync('mkfifo', [pipe]);
    if (made.exitCode != 0) throw StateError('mkfifo: ${made.stderr}');
    final ffmpeg = await Process.start('ffmpeg', [
      '-y', '-loglevel', 'error',
      '-f', 'rawvideo', '-pix_fmt', 'rgba',
      '-s', '${width}x$height', '-r', '$fps', '-i', pipe,
      // The encoder refuses odd sizes.
      if (width.isOdd || height.isOdd) ...['-vf', 'pad=ceil(iw/2)*2:ceil(ih/2)*2'],
      '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '6',
      '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
      '$path.mp4',
    ]);
    unawaited(ffmpeg.stderr.transform(utf8.decoder).forEach(_log));
    // Waits here until ffmpeg has the other end open.
    _pipe = File(pipe).openSync(mode: FileMode.writeOnly);
    return ffmpeg;
  }

  /// Completes [frames] frames of film from now.
  Future<void> wait(int frames) {
    if (frames <= 0 || !_running) return Future.value();
    final done = Completer<void>();
    _waiters.add((frame + frames, done));
    return done.future;
  }

  Future<void> seconds(num seconds) => wait((seconds * fps).round());

  void cue(String name) => _cues.add({'frame': frame, 'name': name});

  Future<void> stop() async {
    _running = false;
    await _stopped!.future;
    for (final waiter in _waiters) {
      waiter.$2.complete();
    }
    _waiters.clear();
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    dispatcher.onBeginFrame = _engineBegin;
    dispatcher.onDrawFrame = _engineDraw;
    WidgetsBinding.instance.resetEpoch();
    // A frame the app asked for while the film was drawing them reached the
    // engine and came back to nothing, so the binding still thinks one is on
    // its way and asks for no more. Asking the engine itself gets one.
    dispatcher.scheduleFrame();
    final ffmpeg = _ffmpeg;
    if (ffmpeg == null) throw StateError('no frame was filmed');
    _pipe!.closeSync();
    final code = await ffmpeg.exitCode;
    File('$path.frames').deleteSync();
    await File('$path.json').writeAsString(jsonEncode({
      'fps': fps,
      'scale': scale,
      'window': [_logical.width, _logical.height],
      'video': [_width, _height],
      // One per frame: where the mouse is in window points, and the buttons
      // held (1 primary, 2 secondary).
      'mouse': _mouse,
      'cues': _cues,
    }));
    final each = [for (final us in _spent) (us / 1000 / frame).round()];
    _log('FILM stop $path frames=$frame ffmpeg=$code, ms a frame: '
        'draw ${each[0]} image ${each[1]} pixels ${each[2]} encode ${each[3]}');
    if (code != 0) throw StateError('ffmpeg exited $code');
  }
}

double _round(double value) => (value * 100).round() / 100;

// The film's mouse: one device that travels, as a hand moves it.

var _filmButtons = 0;
int? _filmPointer;

/// A pause the film and the script both feel: film time while filming, the
/// wall clock otherwise.
Future<void> _beat(num seconds) async {
  final film = _film;
  if (film != null) return film.seconds(seconds);
  await Future<void>.delayed(
    Duration(milliseconds: (seconds * 1000).round()),
  );
}

Future<void> _nextFrame() async {
  final film = _film;
  if (film != null) return film.wait(1);
  await _frames(1);
}

Duration _filmStamp() => _film?.clock ?? _pointerClock.elapsed;

void _mouseEvent(Offset at) {
  final binding = GestureBinding.instance;
  final from = _mouseAt;
  if (from == null) {
    binding.handlePointerEvent(
      PointerAddedEvent(kind: PointerDeviceKind.mouse, position: at),
    );
  }
  final delta = from == null ? Offset.zero : at - from;
  _mouseAt = at;
  final pointer = _filmPointer;
  if (pointer == null) {
    binding.handlePointerEvent(
      PointerHoverEvent(
        timeStamp: _filmStamp(),
        kind: PointerDeviceKind.mouse,
        position: at,
        delta: delta,
      ),
    );
  } else {
    binding.handlePointerEvent(
      PointerMoveEvent(
        timeStamp: _filmStamp(),
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        buttons: _filmButtons,
        position: at,
        delta: delta,
      ),
    );
  }
}

/// Moves the mouse to [to] the way a hand does: it speeds up and slows down
/// with no jolt at either end, along a path that bows a little. The time it
/// takes grows with the distance unless [over] says.
Future<void> _travel(Offset to, {Duration? over}) async {
  final from = _mouseAt;
  if (from == null) {
    _mouseEvent(to);
    await _nextFrame();
    return;
  }
  final distance = (to - from).distance;
  if (distance < 0.5) return;
  final fps = _film?.fps ?? 60;
  final ms = over?.inMilliseconds ??
      (220 + 9.5 * _sqrt(distance)).clamp(180, 900).round();
  final steps = (ms * fps / 1000).round().clamp(2, 100000);
  // The path bows to one side of the straight line, more over a longer
  // reach, and always the same way for the same move.
  final along = (to - from) / distance;
  final across = Offset(-along.dy, along.dx);
  final bow = (distance * 0.06).clamp(0.0, 38.0) * (along.dx >= 0 ? 1 : -1);
  final bend = from + (to - from) * 0.5 + across * bow;
  for (var i = 1; i <= steps; i++) {
    final t = i / steps;
    // Least-jerk timing: the speed and its rate of change are both nothing
    // at the start and at the end.
    final s = t * t * t * (10 + t * (-15 + 6 * t));
    final a = Offset.lerp(from, bend, s)!;
    final b = Offset.lerp(bend, to, s)!;
    _mouseEvent(Offset.lerp(a, b, s)!);
    await _nextFrame();
  }
}

double _sqrt(double value) {
  // dart:math is not imported by the driver; Newton's steps are enough here.
  if (value <= 0) return 0;
  var guess = value;
  for (var i = 0; i < 24; i++) {
    guess = (guess + value / guess) / 2;
  }
  return guess;
}

void _mouseDown({bool secondary = false}) {
  final at = _mouseAt!;
  final pointer = _pointer++;
  _filmPointer = pointer;
  _filmButtons = secondary ? kSecondaryMouseButton : kPrimaryMouseButton;
  GestureBinding.instance.handlePointerEvent(
    PointerDownEvent(
      timeStamp: _filmStamp(),
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      buttons: _filmButtons,
      position: at,
    ),
  );
}

void _mouseUp() {
  final pointer = _filmPointer;
  if (pointer == null) return;
  _filmPointer = null;
  _filmButtons = 0;
  GestureBinding.instance.handlePointerEvent(
    PointerUpEvent(
      timeStamp: _filmStamp(),
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: _mouseAt!,
    ),
  );
}

Future<void> _click(Offset at, {bool secondary = false}) async {
  await _travel(at);
  await _beat(0.08);
  _mouseDown(secondary: secondary);
  await _beat(0.09);
  _mouseUp();
  await _beat(0.12);
}

Future<void> _pull(List<Offset> points, {Duration? over}) async {
  await _travel(points.first);
  await _beat(0.08);
  _mouseDown();
  // No pause with the button down: the app times a long press on the wall
  // clock, which runs several times faster than the film, and would take a
  // held press on an agent for one.
  await _nextFrame();
  for (final to in points.skip(1)) {
    await _travel(to, over: over);
  }
  await _beat(0.1);
  _mouseUp();
  await _beat(0.12);
}

/// Runs a filming step. False when [name] is not one.
Future<bool> _runFilmStep(
  String name,
  Object? value,
  Map<String, dynamic> step,
) async {
  final nth = (step['nth'] ?? 0) as int;
  final secondary = step['button'] == 'secondary';
  Duration? over() => step['ms'] == null
      ? null
      : Duration(milliseconds: (step['ms'] as num).round());
  switch (name) {
    case 'film':
      if (_film != null) throw StateError('already filming');
      final film = _Film(
        value as String,
        (step['fps'] ?? 60) as int,
        ((step['scale'] ?? 2) as num).toDouble(),
      );
      await film.start();
      _film = film;
    case 'filmStop':
      final film = _film;
      if (film == null) throw StateError('not filming');
      _film = null;
      await film.stop();
    case 'hold':
      await _beat(value as num);
    case 'cue':
      _film?.cue(value as String);
    case 'type':
      EditableTextState? field;
      void visit(Element element) {
        if (element case StatefulElement(:final EditableTextState state)) {
          field = state;
        }
        element.visitChildElements(visit);
      }
      WidgetsBinding.instance.rootElement?.visitChildElements(visit);
      final text = value as String;
      final each = 1 / ((step['cps'] ?? 14) as num);
      for (var i = 1; i <= text.length; i++) {
        field!.userUpdateTextEditingValue(
          TextEditingValue(
            text: text.substring(0, i),
            selection: TextSelection.collapsed(offset: i),
          ),
          SelectionChangedCause.keyboard,
        );
        _film?.cue('key');
        // People don't type evenly: a little longer after a space.
        await _beat(text[i - 1] == ' ' ? each * 1.6 : each);
      }
    case 'move':
      await _travel(_point(step, name), over: over());
    case 'moveText':
      await _travel(
        _centerOf((w) => _isText(w, value as String), nth: nth),
        over: over(),
      );
    case 'moveKey':
      await _travel(
        _centerOf((w) => _hasKey(w, value as String), nth: nth),
        over: over(),
      );
    case 'click':
      await _click(_point(step, name), secondary: secondary);
    case 'clickText':
      await _click(
        _centerOf((w) => _isText(w, value as String), nth: nth),
        secondary: secondary,
      );
    case 'clickKey':
      await _click(
        _centerOf((w) => _hasKey(w, value as String), nth: nth),
        secondary: secondary,
      );
    case 'clickIcon':
      final icon = _icons[value as String]!;
      await _click(_centerOf((w) => w is Icon && w.icon == icon, nth: nth));
    case 'pull':
      await _pull([
        for (final p in (value as List).cast<List>())
          Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
      ], over: over());
    default:
      return false;
  }
  return true;
}
