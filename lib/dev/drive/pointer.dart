part of 'drive.dart';

/// How the mouse gets to where it presses. Sideways first reaches a submenu
/// that opened beside its item without crossing the items around it.
enum _Way { sidewaysFirst, straight, jump }

typedef _Route = ({_Way way, Offset? via, bool touch});

_Route _routeOf(Map<String, dynamic> step) => (
      way: switch (step['path']) {
        'straight' => _Way.straight,
        'jump' => _Way.jump,
        _ => _Way.sidewaysFirst,
      },
      via: step['via'] == null ? null : _point(step, 'via'),
      touch: step['touch'] == true,
    );

List<Offset> _corners(Offset from, Offset to, _Route route) {
  final stops = [if (route.via case final via?) via, to];
  final corners = [from];
  for (final stop in stops) {
    if (route.way == _Way.sidewaysFirst) {
      corners.add(Offset(stop.dx, corners.last.dy));
    }
    corners.add(stop);
  }
  return corners;
}

/// Points at most 8 apart along [corners], so that nothing a hand would cross
/// is stepped over.
List<Offset> _along(List<Offset> corners) => [
      for (var i = 1; i < corners.length; i++)
        for (var n = 1, steps = _hops(corners[i - 1], corners[i]);
            n <= steps;
            n++)
          Offset.lerp(corners[i - 1], corners[i], n / steps)!,
    ];

int _hops(Offset from, Offset to) => ((to - from).distance / 8).ceil();

/// Sends [points] over real time, those due in a frame together. Whatever the
/// mouse comes onto or leaves gets a frame to react in, as a slow hand gives
/// it. Without that, a gap that closes a menu could be crossed between frames.
Future<void> _move(
  List<Offset> points,
  PointerEvent Function(Offset at, Offset by) event,
) async {
  if (points.isEmpty) return;
  final time =
      Duration(milliseconds: (120 + points.length * 3).clamp(120, 450));
  final clock = Stopwatch()..start();
  var sent = 0;
  var frames = 0;
  while (sent < points.length || frames < 2) {
    final share = clock.elapsedMicroseconds / time.inMicroseconds;
    var due = (points.length * share).ceil().clamp(1, points.length);
    if (frames == 0) due = math.min(due, (points.length / 2).ceil());
    var over = _regionsAt(_mouseAt!);
    while (sent < due) {
      final at = points[sent++];
      GestureBinding.instance.handlePointerEvent(event(at, at - _mouseAt!));
      _mouseAt = at;
      final now = _regionsAt(at);
      if (!setEquals(over, now)) {
        over = now;
        await _frames(1);
      }
    }
    await _frames(1);
    frames++;
  }
}

/// What notices the mouse at [at].
Set<HitTestTarget> _regionsAt(Offset at) {
  final hit = HitTestResult();
  WidgetsBinding.instance.hitTestInView(
    hit,
    at,
    WidgetsBinding.instance.platformDispatcher.implicitView!.viewId,
  );
  return {
    for (final entry in hit.path)
      if (entry.target is MouseTrackerAnnotation) entry.target,
  };
}

Future<void> _travel(Offset to, _Route route) async {
  if (_mouseAt == null) {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView!;
    _addMouse(
      _pointer++,
      (view.physicalSize / view.devicePixelRatio).center(Offset.zero),
    );
  }
  final pointer = _pointer++;
  await _move(
    route.way == _Way.jump ? [to] : _along(_corners(_mouseAt!, to, route)),
    (at, by) => PointerHoverEvent(
      timeStamp: _pointerClock.elapsed,
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
      delta: by,
    ),
  );
  // A hand rests before it presses. Menus that open on hover do it here.
  await Future<void>.delayed(const Duration(milliseconds: 120));
  await _frames(1);
}

/// How long a control may take to show. A replay is quicker than whoever
/// recorded it, who had looked before pressing.
Duration _patience = Duration.zero;

Future<(_Screen, Offset)> _lookFor(String name) async {
  final waited = Stopwatch()..start();
  while (true) {
    final screen = _readScreen();
    try {
      return (screen, _find(name, on: screen));
    } on StateError catch (error) {
      if (waited.elapsed >= _patience) {
        if (_patience == Duration.zero) rethrow;
        throw StateError('${error.message}, after ${_patience.inSeconds} s');
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Takes the mouse to [name] and looks again: it may have moved, or closed
/// because of what the mouse crossed.
Future<Offset> _goTo(String name, _Route route,
    {bool secondary = false, bool taps = false}) async {
  if (route.touch && !taps) throw StateError('a finger can only tap');
  final (before, found) = await _lookFor(name);
  var at = found;
  _noteTwins(name, before);
  if (secondary) _noteNoMenu(name, before);
  if (route.touch) return _clearOfTooltips(name);
  final set = _mouseAt;
  final way = set == null || route.way == _Way.jump
      ? const <Offset>[]
      : _along(_corners(set, at, route));
  for (var tries = 0; tries < 3; tries++) {
    await _travel(
        at, tries == 0 ? route : (way: route.way, via: null, touch: false));
    // Where it was and still taking the press there, it is what was found.
    if (_matching(name, before) case [final control]
        when tries == 0 &&
            control.element.mounted &&
            control.box.attached &&
            (control.at - at).distance < 4 &&
            !_underTooltip(at, before) &&
            _pressAt(control)) {
      return at;
    }
    final Offset now;
    try {
      now = await _clearOfTooltips(name);
    } on StateError catch (gone) {
      throw StateError(
        '$name was there when the mouse set off, and not when it arrived: '
        '${gone.message}${_crossed(way, before, name)}',
      );
    }
    if ((now - at).distance < 4) return now;
    at = now;
  }
  throw StateError('$name keeps moving away from the mouse');
}

String _crossed(List<Offset> way, _Screen before, String name) {
  const other = '. Another path may work: --straight or --via X,Y. If none '
      'does, nobody can reach it with a mouse';
  final list = _matching(name, before).firstOrNull?.scope;
  for (final at in way.reversed) {
    for (final control in before.controls) {
      if (control.name == name ||
          control.row ||
          // One in the same list didn't close it.
          (list != null && list != '' && control.scope == list) ||
          !control.wasAt.contains(at) ||
          // What the mouse was in all along isn't what it crossed.
          control.wasAt.contains(way.first)) {
        continue;
      }
      return '. The mouse last crossed ${control.name}, at '
          '${at.dx.round()},${at.dy.round()}$other';
    }
  }
  return '. The mouse crossed no other control, so it closed when the mouse '
      'left where it was$other';
}

/// Where [name] is, once no tooltip covers it.
Future<Offset> _clearOfTooltips(String name) async {
  final waited = Stopwatch()..start();
  while (true) {
    final screen = _readScreen();
    final at = _find(name, on: screen);
    if (!_underTooltip(at, screen)) return at;
    if (waited.elapsed > const Duration(seconds: 2)) {
      throw StateError('a tooltip covers it and stays');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<void> _pressHere({bool secondary = false, int times = 1}) async {
  final at = _mouseAt!;
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  for (var i = 0; i < times; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 80));
    binding.handlePointerEvent(
      PointerDownEvent(
        timeStamp: _pointerClock.elapsed,
        pointer: pointer + i,
        kind: PointerDeviceKind.mouse,
        buttons: secondary ? kSecondaryMouseButton : kPrimaryMouseButton,
        position: at,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    binding.handlePointerEvent(
      PointerUpEvent(
        timeStamp: _pointerClock.elapsed,
        pointer: pointer + i,
        kind: PointerDeviceKind.mouse,
        position: at,
      ),
    );
  }
  _pointer += times;
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await _frames();
}

Future<void> _pressOnName(String name, _Route route,
    {bool secondary = false, int times = 1}) async {
  final at = await _goTo(name, route, secondary: secondary, taps: !secondary);
  if (route.touch) {
    return _tap(at, touch: true, times: times);
  }
  await _pressHere(secondary: secondary, times: times);
}

/// Drags what is under the mouse to [to]. With an [onto], where it lets go is
/// looked up again first, because picking something up can move the rest.
Future<void> _dragHere(Offset to, {String? onto}) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  Future<void> carry(Offset to) => _move(
        _along([_mouseAt!, to]),
        (at, by) => PointerMoveEvent(
          timeStamp: _pointerClock.elapsed,
          pointer: pointer,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
          position: at,
          delta: by,
        ),
      );
  binding.handlePointerEvent(
    PointerDownEvent(
      timeStamp: _pointerClock.elapsed,
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
      position: _mouseAt!,
    ),
  );
  var dropped = false;
  try {
    await _frames(2);
    if (onto == null) {
      await carry(to);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } else {
      // Picking it up can move everything else.
      final way = to - _mouseAt!;
      await carry(_mouseAt! + way * math.min(1, 24 / way.distance));
      await _frames();
      var (:at, :size) = _dropPlace(onto);
      for (var tries = 0;; tries++) {
        await carry(at);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final now = _dropPlace(onto).at;
        // A row of a list steps aside for what is held over it.
        final moved = now - at;
        if (moved.dx.abs() <= size.width &&
            moved.dy.abs() <= size.height * 1.2) {
          break;
        }
        if (tries == 2) throw StateError('$onto keeps moving away');
        at = now;
      }
    }
    dropped = true;
  } on StateError catch (error) {
    throw StateError('nothing was dropped: ${error.message}');
  } finally {
    // Letting go in the wrong place would still do something there.
    binding.handlePointerEvent(
      dropped
          ? PointerUpEvent(
              timeStamp: _pointerClock.elapsed,
              pointer: pointer,
              kind: PointerDeviceKind.mouse,
              position: _mouseAt!,
            )
          : PointerCancelEvent(
              timeStamp: _pointerClock.elapsed,
              pointer: pointer,
              kind: PointerDeviceKind.mouse,
              position: _mouseAt!,
            ),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 100));
  await _frames();
}

/// Where to let go over [name], and how big it is. While something is held, a
/// list takes no presses, and what is held can cover the target, so it only has
/// to be there.
({Offset at, Size size}) _dropPlace(String name) {
  final screen = _readScreen();
  for (final item in screen.items) {
    if (item.name != name && 'item:${item.id}' != name) continue;
    if (item.at case final at?) return (at: at, size: const Size(40, 40));
  }
  for (final control in [
    ..._matching(name, screen),
    ..._pick(name, screen, screen.covered),
  ]) {
    if (control.sight == _Sight.away) continue;
    return (at: control.at, size: control.rect.size);
  }
  if (RegExp(r'^(at|map):').hasMatch(name)) {
    return (at: _find(name, on: screen), size: Size.zero);
  }
  throw StateError('$name was there, and went away once something was held');
}
