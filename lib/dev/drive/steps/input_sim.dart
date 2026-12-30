part of '../drive.dart';

void _pressMouse(Offset at, {int buttons = kPrimaryMouseButton}) {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, at);
  binding.handlePointerEvent(PointerHoverEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
  binding.handlePointerEvent(PointerDownEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
    position: at,
  ));
  binding.handlePointerEvent(PointerUpEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
}


void _typeInto(String text) {
  EditableTextState? field;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)) {
      field = state;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  field!.userUpdateTextEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
    SelectionChangedCause.keyboard,
  );
}

EditableTextState _focusedField() {
  EditableTextState? focused;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)
        when state.widget.focusNode.hasFocus) {
      focused = state;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return focused ?? (throw StateError('no text field has focus'));
}

Future<void> _frames([int count = 3]) async {
  for (var i = 0; i < count; i++) {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }
}

Future<void> _waitFor(bool Function() condition, num seconds) async {
  final deadline = DateTime.now().add(
    Duration(milliseconds: (seconds * 1000).round()),
  );
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('waited $seconds s');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> _seconds(num seconds) =>
    Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));

double _radians(Object? degrees) =>
    degrees == null ? 0 : (degrees as num) * math.pi / 180;

Offset _point(Map<String, dynamic> step, String key, [int at = 0]) {
  final xy = (step[key] as List).cast<num>();
  return Offset(xy[at].toDouble(), xy[at + 1].toDouble());
}

String? _textOf(Widget widget) => switch (widget) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      RichText(:final text) => text.toPlainText(),
      _ => null,
    };

bool _isText(Widget widget, String text) =>
    (widget is Text &&
        (widget.data ?? widget.textSpan?.toPlainText()) == text) ||
    (widget is RichText && widget.text.toPlainText() == text);

bool _hasKey(Widget widget, String key) => widget.key == ValueKey<String>(key);

Offset _leftEdgeOfKey(String key) {
  RenderBox? found;
  void visit(Element element) {
    if (found == null && _hasKey(element.widget, key)) {
      if (element.findRenderObject() case final RenderBox box
          when box.attached && box.hasSize) {
        found = box;
        return;
      }
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  final box = found;
  if (box == null) throw StateError('no widget keyed "$key"');
  return box.localToGlobal(Offset(12, box.size.height / 2));
}

int _countOf(bool Function(Widget) test) {
  var count = 0;
  void visit(Element element) {
    if (test(element.widget)) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) count++;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(visit);
  return count;
}

Offset _nearest(List<Offset> points, Offset to) {
  if (points.isEmpty) throw StateError('found 0');
  return points.reduce(
    (a, b) => (a - to).distanceSquared <= (b - to).distanceSquared ? a : b,
  );
}

Offset _centerOf(bool Function(Widget) test, {int nth = 0}) {
  final found = <Offset>[];
  void visit(Element element) {
    if (test(element.widget)) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        found.add(box.localToGlobal(box.size.center(Offset.zero)));
      }
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  if (found.length <= nth) throw StateError('found ${found.length}');
  return found[nth];
}

Offset _wordsPoint(String words, {int nth = 0, bool clickable = false}) {
  final found = <Offset>[];
  var covered = <Offset>[];
  void visit(RenderObject node) {
    if (node is RenderParagraph && node.attached && node.hasSize) {
      final at = node.text.toPlainText().indexOf(words);
      final boxes = at < 0
          ? const <ui.TextBox>[]
          : node.getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + words.length),
            );
      if (boxes.isNotEmpty) {
        final at = node.localToGlobal(boxes.first.toRect().center);
        if (!clickable || insideTheWindow(at)) {
          found.add(at);
        } else {
          covered = [...covered, at];
        }
      }
    }
    node.visitChildren(visit);
  }

  RendererBinding.instance.renderViews.forEach(visit);
  if (found.length <= nth) {
    if (covered.isNotEmpty) {
      throw StateError('"$words" drawn ${found.length + covered.length} times, '
          '${found.length} inside the window, asked for the ${ordinal(nth + 1)}; '
          'the first outside it: ${whyNotTapped(covered.first)}');
    }
    throw StateError(
        '"$words" drawn ${found.length} times, asked for the ${ordinal(nth + 1)}');
  }
  return found[nth];
}

bool _editing() {
  var editing = false;
  void visit(Element element) {
    if (element case StatefulElement(:final EditableTextState state)) {
      editing = editing || state.widget.focusNode.hasFocus;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return editing;
}

Offset _itemCenter(String id) {
  RenderEditorItemOutline? best;
  var bestDepth = -1;
  void walk(RenderObject node, int depth) {
    if (node is RenderEditorItemOutline && depth > bestDepth) {
      best = node;
      bestDepth = depth;
    }
    node.visitChildren((child) => walk(child, depth + 1));
  }

  var copies = false;
  bool named(Key? key) => switch (key) {
        ValueKey<String>(:final value) when value.startsWith('entity-') =>
          value == 'entity-$id' ||
              (copies && pageCopyRoot(value.substring(7)) == id),
        _ => false,
      };
  void visit(Element element) {
    if (named(element.widget.key)) {
      final box = element.findRenderObject();
      if (box != null) walk(box, 0);
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  if (best == null) {
    copies = true;
    WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  }
  final outline = best;
  if (outline == null) throw StateError('no outline for $id');
  return outline.localToGlobal(outline.size.center(Offset.zero));
}

Offset _doorPoint(String id) {
  final door = mapDoors.firstWhere((door) => door.id == id);
  final canvasMiddle = _centerOf((w) => _hasKey(w, 'map-door-$id'));
  final canvas = CoordinateSystem.instance.effectiveSize;
  final onCanvas = mapDoorMiddleOnCanvas(
    door,
    isAttack: appProviderContainer.read(mapProvider).isAttack,
  );
  return canvasMiddle - canvas.center(Offset.zero) + onCanvas;
}

var _pointer = 900;
final _pointerClock = Stopwatch()..start();

Future<void> _wheel(Offset at, double dy) async {
  GestureBinding.instance.handlePointerEvent(
    PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: at,
      scrollDelta: Offset(0, dy),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

Offset? _mouseAt;

void _addMouse(int pointer, Offset at) {
  final binding = GestureBinding.instance;
  // The machine's own mouse may have entered the window before the script
  // began. It is the same device, and a debug build asserts on adding it twice.
  final previous = _mouseAt ??
      (RendererBinding.instance.mouseTracker.mouseIsConnected
          ? Offset.zero
          : null);
  if (previous != null) {
    binding.handlePointerEvent(
      PointerRemovedEvent(kind: PointerDeviceKind.mouse, position: previous),
    );
  }
  _mouseAt = at;
  binding.handlePointerEvent(
    PointerAddedEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
    ),
  );
}

Future<void> _panScroll(Offset at, double dy, Duration over) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  final clock = Stopwatch()..start();
  Duration now() => _pointerClock.elapsed;
  binding.handlePointerEvent(
    PointerPanZoomStartEvent(
      timeStamp: now(),
      pointer: pointer,
      device: pointer,
      position: at,
    ),
  );
  var pan = Offset.zero;
  while (clock.elapsed < over) {
    await _frames(1);
    final share = clock.elapsed.inMicroseconds / over.inMicroseconds;
    final next = Offset(0, dy * share.clamp(0.0, 1.0));
    binding.handlePointerEvent(
      PointerPanZoomUpdateEvent(
        timeStamp: now(),
        pointer: pointer,
        device: pointer,
        position: at,
        pan: next,
        panDelta: next - pan,
      ),
    );
    pan = next;
  }
  binding.handlePointerEvent(
    PointerPanZoomEndEvent(
      timeStamp: now(),
      pointer: pointer,
      device: pointer,
      position: at,
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  await _frames();
}

Future<void> _hover(Offset at) async {
  final pointer = _pointer++;
  _addMouse(pointer, at);
  GestureBinding.instance.handlePointerEvent(
    PointerHoverEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: at,
    ),
  );
  await _frames();
}

Future<void> _tap(
  Offset at, {
  bool secondary = false,
  Duration hold = const Duration(milliseconds: 60),
  int times = 1,
  bool touch = false,
  String? markAtRelease,
}) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  final kind = touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
  if (!touch) {
    _addMouse(pointer, at);
    binding.handlePointerEvent(
      PointerHoverEvent(pointer: pointer, kind: kind, position: at),
    );
    await _frames(2);
  }
  for (var i = 0; i < times; i++) {
    if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 80));
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        kind: kind,
        buttons: secondary ? kSecondaryMouseButton : kPrimaryMouseButton,
        position: at,
      ),
    );
    await Future<void>.delayed(hold);
    if (markAtRelease != null) _marks[markAtRelease] = Stopwatch()..start();
    binding.handlePointerEvent(
      PointerUpEvent(pointer: pointer, kind: kind, position: at),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

void _click(Offset at) {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, at);
  binding.handlePointerEvent(PointerHoverEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
  binding.handlePointerEvent(PointerDownEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    buttons: kPrimaryMouseButton,
    position: at,
  ));
  binding.handlePointerEvent(PointerUpEvent(
    pointer: pointer,
    kind: PointerDeviceKind.mouse,
    position: at,
  ));
}


Future<void> _drag(
  List<Offset> points, {
  int stepsPerLeg = 30,
  String? shotWhileHeld,
  String? markAtRelease,
  Map<int, List<Map<String, Object?>>> stepsAt = const {},
}) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  _addMouse(pointer, points.first);
  binding.handlePointerEvent(
    PointerHoverEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      position: points.first,
    ),
  );
  await _frames(2);
  binding.handlePointerEvent(
    PointerDownEvent(
      pointer: pointer,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
      position: points.first,
    ),
  );
  var last = points.first;
  try {
    await _frames(2);
    for (final held in stepsAt[0] ?? const []) {
      await _run(held);
    }
    for (final (leg, to) in points.skip(1).indexed) {
      final from = last;
      for (var i = 1; i <= stepsPerLeg; i++) {
        final at = from + (to - from) * (i / stepsPerLeg);
        binding.handlePointerEvent(
          PointerMoveEvent(
            pointer: pointer,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryMouseButton,
            position: at,
            delta: at - last,
          ),
        );
        _mouseAt = last = at;
        await _frames(1);
      }
      for (final held in stepsAt[leg + 1] ?? const []) {
        await _run(held);
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (shotWhileHeld != null) await _run({'shot': shotWhileHeld});
    if (markAtRelease != null) _marks[markAtRelease] = Stopwatch()..start();
  } finally {
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        kind: PointerDeviceKind.mouse,
        position: last,
      ),
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 300));
  await _frames();
}

const _keys = {
  'digit0': (LogicalKeyboardKey.digit0, PhysicalKeyboardKey.digit0, '0'),
  'digit1': (LogicalKeyboardKey.digit1, PhysicalKeyboardKey.digit1, '1'),
  'digit2': (LogicalKeyboardKey.digit2, PhysicalKeyboardKey.digit2, '2'),
  'digit3': (LogicalKeyboardKey.digit3, PhysicalKeyboardKey.digit3, '3'),
  'keyA': (LogicalKeyboardKey.keyA, PhysicalKeyboardKey.keyA, 'a'),
  'keyC': (LogicalKeyboardKey.keyC, PhysicalKeyboardKey.keyC, 'c'),
  'keyD': (LogicalKeyboardKey.keyD, PhysicalKeyboardKey.keyD, 'd'),
  'keyE': (LogicalKeyboardKey.keyE, PhysicalKeyboardKey.keyE, 'e'),
  'keyF': (LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF, 'f'),
  'keyQ': (LogicalKeyboardKey.keyQ, PhysicalKeyboardKey.keyQ, 'q'),
  'keyS': (LogicalKeyboardKey.keyS, PhysicalKeyboardKey.keyS, 's'),
  'keyV': (LogicalKeyboardKey.keyV, PhysicalKeyboardKey.keyV, 'v'),
  'keyZ': (LogicalKeyboardKey.keyZ, PhysicalKeyboardKey.keyZ, 'z'),
  'controlLeft': (
    LogicalKeyboardKey.controlLeft,
    PhysicalKeyboardKey.controlLeft,
    null,
  ),
  'shiftLeft': (
    LogicalKeyboardKey.shiftLeft,
    PhysicalKeyboardKey.shiftLeft,
    null,
  ),
  'altLeft': (
    LogicalKeyboardKey.altLeft,
    PhysicalKeyboardKey.altLeft,
    null,
  ),
  'digit4': (LogicalKeyboardKey.digit4, PhysicalKeyboardKey.digit4, '4'),
  'digit5': (LogicalKeyboardKey.digit5, PhysicalKeyboardKey.digit5, '5'),
  'digit6': (LogicalKeyboardKey.digit6, PhysicalKeyboardKey.digit6, '6'),
  'digit7': (LogicalKeyboardKey.digit7, PhysicalKeyboardKey.digit7, '7'),
  'digit8': (LogicalKeyboardKey.digit8, PhysicalKeyboardKey.digit8, '8'),
  'digit9': (LogicalKeyboardKey.digit9, PhysicalKeyboardKey.digit9, '9'),
  'keyB': (LogicalKeyboardKey.keyB, PhysicalKeyboardKey.keyB, 'b'),
  'keyG': (LogicalKeyboardKey.keyG, PhysicalKeyboardKey.keyG, 'g'),
  'keyH': (LogicalKeyboardKey.keyH, PhysicalKeyboardKey.keyH, 'h'),
  'keyI': (LogicalKeyboardKey.keyI, PhysicalKeyboardKey.keyI, 'i'),
  'keyJ': (LogicalKeyboardKey.keyJ, PhysicalKeyboardKey.keyJ, 'j'),
  'keyK': (LogicalKeyboardKey.keyK, PhysicalKeyboardKey.keyK, 'k'),
  'keyL': (LogicalKeyboardKey.keyL, PhysicalKeyboardKey.keyL, 'l'),
  'keyM': (LogicalKeyboardKey.keyM, PhysicalKeyboardKey.keyM, 'm'),
  'keyN': (LogicalKeyboardKey.keyN, PhysicalKeyboardKey.keyN, 'n'),
  'keyO': (LogicalKeyboardKey.keyO, PhysicalKeyboardKey.keyO, 'o'),
  'keyP': (LogicalKeyboardKey.keyP, PhysicalKeyboardKey.keyP, 'p'),
  'keyR': (LogicalKeyboardKey.keyR, PhysicalKeyboardKey.keyR, 'r'),
  'keyT': (LogicalKeyboardKey.keyT, PhysicalKeyboardKey.keyT, 't'),
  'keyU': (LogicalKeyboardKey.keyU, PhysicalKeyboardKey.keyU, 'u'),
  'keyW': (LogicalKeyboardKey.keyW, PhysicalKeyboardKey.keyW, 'w'),
  'keyX': (LogicalKeyboardKey.keyX, PhysicalKeyboardKey.keyX, 'x'),
  'keyY': (LogicalKeyboardKey.keyY, PhysicalKeyboardKey.keyY, 'y'),
  'enter': (LogicalKeyboardKey.enter, PhysicalKeyboardKey.enter, null),
  'tab': (LogicalKeyboardKey.tab, PhysicalKeyboardKey.tab, null),
  'backspace': (
    LogicalKeyboardKey.backspace,
    PhysicalKeyboardKey.backspace,
    null
  ),
  'arrowUp': (LogicalKeyboardKey.arrowUp, PhysicalKeyboardKey.arrowUp, null),
  'arrowDown': (
    LogicalKeyboardKey.arrowDown,
    PhysicalKeyboardKey.arrowDown,
    null
  ),
  'home': (LogicalKeyboardKey.home, PhysicalKeyboardKey.home, null),
  'end': (LogicalKeyboardKey.end, PhysicalKeyboardKey.end, null),
  'space': (LogicalKeyboardKey.space, PhysicalKeyboardKey.space, ' '),
  'escape': (LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape, null),
  'delete': (LogicalKeyboardKey.delete, PhysicalKeyboardKey.delete, null),
  'arrowLeft': (
    LogicalKeyboardKey.arrowLeft,
    PhysicalKeyboardKey.arrowLeft,
    null,
  ),
  'arrowRight': (
    LogicalKeyboardKey.arrowRight,
    PhysicalKeyboardKey.arrowRight,
    null,
  ),
};

var _keyTime = 0;

void _ignoreOsFocus() {
  final binding = WidgetsBinding.instance;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  binding.platformDispatcher.onViewFocusChange = (_) {};
  SystemChannels.lifecycle.setMessageHandler((_) async => null);
  if (kDebugMode) binding.platformDispatcher.onPointerDataPacket = (_) {};
}

Future<void> _expectKeyFocus() async {
  try {
    await _waitFor(
      () => FocusManager.instance.primaryFocus?.context != null,
      2,
    );
  } on TimeoutException {
    throw StateError(
      'no keyboard focus for this key: ${FocusManager.instance.primaryFocus}',
    );
  }
}

void _press(List<String> names) {
  _sendKeys([
    for (final name in names) _keyDown(name),
    for (final name in names.reversed) _keyUp(name),
  ]);
}

KeyEvent _keyDown(String name) => KeyDownEvent(
      physicalKey: _keys[name]!.$2,
      logicalKey: _keys[name]!.$1,
      character: _keys[name]!.$3,
      timeStamp: Duration(milliseconds: _keyTime += 20),
    );

KeyEvent _keyUp(String name) => KeyUpEvent(
      physicalKey: _keys[name]!.$2,
      logicalKey: _keys[name]!.$1,
      timeStamp: Duration(milliseconds: _keyTime += 20),
    );

/// Whether the app took any of [events].
bool _sendKeys(List<KeyEvent> events) {
  var taken = false;
  for (final event in events) {
    if (HardwareKeyboard.instance.handleKeyEvent(event)) taken = true;
    if (ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(
          KeyMessage([event], null),
        ) ??
        false) {
      taken = true;
    }
  }
  return taken;
}

/// Presses Enter. When the app doesn't take it, the platform's text input
/// would turn it into a submit, or a new line in a field with room for one.
void _pressEnter() {
  if (_sendKeys([_keyDown('enter')]) || !_editing()) {
    _sendKeys([_keyUp('enter')]);
    return;
  }
  final field = _focusedField();
  if (field.widget.maxLines == 1) {
    field.performAction(field.widget.textInputAction ?? TextInputAction.done);
  } else {
    final value = field.textEditingValue;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    field.userUpdateTextEditingValue(
      value.replaced(at, '\n'),
      SelectionChangedCause.keyboard,
    );
  }
  _sendKeys([_keyUp('enter')]);
}

const _icons = {
  'x': LucideIcons.x,
  'house300': LucideIcons.house300,
  'chevronLeft300': LucideIcons.chevronLeft300,
  'chevronDown': LucideIcons.chevronDown,
  'pencil': LucideIcons.pencil,
  'eye': LucideIcons.eye,
  'radar': LucideIcons.radar,
  'square': LucideIcons.square,
  'type': LucideIcons.type,
  'camera': LucideIcons.camera,
  'settings200': LucideIcons.settings200,
  'play': LucideIcons.play,
  'pause': LucideIcons.pause,
  'image': LucideIcons.image,
  'clipboard': LucideIcons.clipboard,
  'plus': LucideIcons.plus,
  'archiveRestore': LucideIcons.archiveRestore,
  'dottedLine': CustomIcons.dottedline,
};


Element? _elementOrNull(bool Function(Widget) test) {
  Element? found;
  void visit(Element element) {
    if (test(element.widget)) found = element;
    if (found == null) element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return found;
}

Element _elementOf(bool Function(Widget) test) =>
    _elementOrNull(test) ?? (throw StateError('nothing on screen matches'));

String _itemId(String id) => id == 'lastImage'
    ? appProviderContainer.read(placedImageProvider).images.last.id
    : id;

Offset _canvasPointOnScreen(Offset world) => _canvasLayer()
    .localToGlobal(CoordinateSystem.instance.coordinateToScreen(world));

RenderBox _canvasLayer() => _renderOf<CanvasSelectionLayer>();

RenderBox _renderOf<T extends Widget>() {
  RenderBox? box;
  void visit(Element element) {
    if (element.widget is T) {
      box = element.findRenderObject() as RenderBox?;
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return box ?? (throw StateError('no $T on screen'));
}

Size? _canvasSize() {
  Size? size;
  void visit(Element element) {
    if (element.widget is InteractiveMap) {
      final box = element.findRenderObject();
      if (box is RenderBox && box.hasSize) size = box.size;
      return;
    }
    element.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return size;
}

String _size(Size? size) => size == null
    ? 'none'
    : '${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)}';
