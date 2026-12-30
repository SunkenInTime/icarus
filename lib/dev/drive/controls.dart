part of 'drive.dart';

/// Something on screen a player can use, whatever widgets it is made of.
final class _Control {
  _Control(this.element, this.box, this.role, this.scope);

  final Element element;
  final RenderBox box;
  String role;
  final String? scope;
  String? key;
  String? said;
  final texts = <String>[];
  final can = <String>{};
  final state = <String>{};
  String? value;
  Object? data;
  var claimed = false;

  /// The map's own drags and presses aren't controls; what floats over it is.
  var onMap = false;
  late String name;

  Rect get rect => _rectOf(box);
  Offset get at => rect.center;

  /// For one that shows only a picture, the value it stands for.
  String? otherwise;

  String? get label => said ?? texts.firstOrNull ?? otherwise;

  String? get detail {
    final rest = [
      for (final text in texts)
        if (text != label) text,
    ];
    return rest.isEmpty ? null : rest.join(', ');
  }

  bool get row => role == 'card' || role == 'row';
}

final class _Item {
  _Item(this.kind, this.id, this.called, this.world, this.at);
  final String kind;
  final String id;
  final String called;
  final Offset world;
  final Offset? at;
  late String name;
}

final class _Screen {
  final controls = <_Control>[];

  /// There, but a press at the middle would not reach them.
  final covered = <_Control>[];
  final scopes = <String>[];
  final messages = <String>[];
  final texts = <String>[];

  /// Tooltips showing now. One goes when the mouse leaves what it is about.
  final tooltips = <Rect>[];
  var items = <_Item>[];
  String route = 'unknown';
  String? page;
}

/// What the way down to a widget says about it.
final class _Around {
  const _Around({
    this.owner,
    this.scope,
    this.inMenuItem = false,
    this.inTooltip = false,
    this.inMessage = false,
    this.onMap = false,
    this.part,
    this.said = const [],
  });

  final _Control? owner;
  final String? scope;
  final bool inMenuItem;
  final bool inTooltip;
  final bool inMessage;
  final bool onMap;

  /// What the setting or number a control belongs to is called.
  final String? part;

  /// Keys, labels and right-click menus of the widgets passed since the last
  /// control, with the box each is around.
  final List<({String what, String value, RenderBox box})> said;

  _Around copy({
    _Control? owner,
    String? scope,
    bool? inMenuItem,
    bool? inTooltip,
    bool? inMessage,
    bool? onMap,
    String? part,
    List<({String what, String value, RenderBox box})>? said,
  }) =>
      _Around(
        owner: owner ?? this.owner,
        scope: scope ?? this.scope,
        inMenuItem: inMenuItem ?? this.inMenuItem,
        inTooltip: inTooltip ?? this.inTooltip,
        inMessage: inMessage ?? this.inMessage,
        onMap: onMap ?? this.onMap,
        part: part ?? this.part,
        said: said ?? this.said,
      );
}

Rect _rectOf(RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );

RenderBox? _boxOf(Element element) => switch (element.findRenderObject()) {
      final RenderBox box when box.attached && box.hasSize => box,
      _ => null,
    };

/// Whether [inner] fills most of [outer], so that what is said about one is
/// said about the other.
bool _fills(RenderBox inner, RenderBox outer) {
  final (a, b) = (_rectOf(inner), _rectOf(outer));
  final area = b.width * b.height;
  if (area == 0) return false;
  final shared = a.intersect(b);
  if (shared.width <= 0 || shared.height <= 0) return false;
  return shared.width * shared.height / area > 0.7;
}

/// The label fields the app's own buttons declare. Reading them builds
/// nothing, unlike a ShadTooltip's builder.
String? _declaredLabel(Widget widget) {
  if (widget is Tooltip) return widget.message;
  final type = widget.runtimeType;
  for (final (field, read) in <(String, String? Function(dynamic))>[
    ('semanticsLabel', (dynamic w) => w.semanticsLabel as String?),
    ('tooltip', (dynamic w) => w.tooltip as String?),
    ('tooltipMessage', (dynamic w) => w.tooltipMessage as String?),
  ]) {
    final lacks = _without[field] ??= {};
    if (lacks.contains(type)) continue;
    try {
      if (read(widget) case final label? when label.isNotEmpty) return label;
    } catch (_) {
      lacks.add(type);
    }
  }
  return null;
}

final _without = <String, Set<Type>>{};

/// Which keys are the same in every clean run. tool/drive/app reads them from
/// the source and sends them.
final class _StableKeys {
  _StableKeys(this.fixed, List<String> patterns)
      : patterns = [for (final pattern in patterns) RegExp('^$pattern\$')];

  final Set<String> fixed;
  final List<RegExp> patterns;

  bool holds(String key) =>
      fixed.contains(key) || patterns.any((pattern) => pattern.hasMatch(key));
}

var _stableKeys = _StableKeys(const {}, const []);

_Screen _readScreen() {
  final screen = _Screen();
  final made = <_Control>[];

  _Control make(Element element, RenderBox box, String role, _Around around) {
    final control = _Control(element, box, role, around.scope)
      ..onMap = around.onMap
      ..otherwise = around.part;
    for (final (:what, :value, box: outer) in around.said) {
      if (!_fills(box, outer)) continue;
      switch (what) {
        case 'key':
          control.key = value;
        case 'label':
          control.said = value;
        case 'menu':
          control.can.add('rtap');
      }
    }
    made.add(control);
    return control;
  }

  void visit(Element element, _Around around) {
    final widget = element.widget;
    var next = around;
    if (widget is TickerMode && !widget.enabled) return;
    if (widget is Offstage && widget.offstage) return;
    if (_invisible(element)) return;
    // Placed items have names of their own.
    if (widget is PlacedWidgetBuilder) return;
    if (widget is InteractiveMap) next = next.copy(onMap: true);
    final box = _boxOf(element);

    if (widget is ShadTooltip || widget is Tooltip) {
      next = next.copy(inTooltip: true);
    } else if (widget is ShadPortal && !around.inTooltip) {
      next = next.copy(inTooltip: false);
    }
    if ('${widget.runtimeType}' == '_DeferredLayout') {
      if (around.inTooltip) {
        // Its layer fills the window; its words and their padding don't.
        void words(Element element) {
          if (element.widget is! RichText) {
            return element.visitChildElements(words);
          }
          if (_boxOf(element) case final box?) {
            screen.tooltips.add(_rectOf(box).inflate(12));
          }
        }

        words(element);
        return;
      }
      final scope = around.inMenuItem ? 'submenu' : 'menu';
      if (!screen.scopes.contains(scope)) screen.scopes.add(scope);
      next = _Around(scope: scope);
    }
    if (widget is ShadDialog || widget is Dialog || widget is AlertDialog) {
      if (!screen.scopes.contains('dialog')) screen.scopes.add('dialog');
      next = _Around(scope: 'dialog');
    }
    switch ('${widget.runtimeType}') {
      case 'ToastHolderWidget' || 'LibraryBanner':
        next = next.copy(inMessage: true);
      case 'StrategyView':
        screen.route = 'editor';
      case '_CollapsedPill':
        screen.page = (widget as dynamic).activeName as String;
      case 'ReplayView':
        screen.route = 'replay';
      case 'FolderNavigator' when screen.route == 'unknown':
        screen.route = 'library';
      case 'SettingsTab':
        screen.route = 'settings';
    }

    if (box == null) {
      element.visitChildElements((child) => visit(child, next));
      return;
    }

    void say(String what, String value) {
      final owner = next.owner;
      if (owner != null && _fills(box, owner.box)) {
        // The key nearest to what takes the press says the most.
        if (what == 'key' &&
            !(owner.key != null && owner.can.contains('tap'))) {
          owner.key = value;
        }
        if (what == 'label') owner.said ??= value;
        if (what == 'menu') owner.can.add('rtap');
      }
      next = next.copy(
        said: [...next.said, (what: what, value: value, box: box)],
      );
    }

    if (widget.key case ValueKey<String>(:final value)
        when _stableKeys.holds(value)) {
      say('key', value);
    }
    if (widget case Semantics(:final properties)
        when (properties.label ?? '').isNotEmpty &&
            (properties.button == true ||
                properties.onTap != null ||
                widget.excludeSemantics)) {
      say('label', properties.label!);
    } else if (_declaredLabel(widget) case final label?) {
      say('label', label);
    }
    if (widget is ContextMenuRegion) say('menu', '');
    if (widget is NumericDragInput) {
      next = next.copy(part: 'drag ${widget.hintText}');
    }
    if ('${widget.runtimeType}'.startsWith('_Settings')) {
      try {
        next = next.copy(part: (widget as dynamic).title as String);
      } catch (_) {
        // Not one of the settings with a title.
      }
    }

    void own(String role, {Iterable<String> can = const []}) {
      final owner = next.owner;
      final _Control control;
      if (owner != null &&
          _fills(box, owner.box) &&
          (owner.role == 'area' ||
              owner.role == 'tile' ||
              !owner.claimed ||
              role == 'area')) {
        control = owner;
        if (owner.role == 'area') control.role = role;
      } else {
        control = make(element, box, role, next);
      }
      control.can.addAll(can);
      if (role == 'area') control.claimed = true;
      next = next.copy(owner: control, said: const []);
    }

    void off(bool disabled) {
      if (disabled) next.owner!.state.add('disabled');
    }

    switch (widget) {
      case StrategyTile() || FolderCard():
        own('card');
        next = next.copy(scope: '');
      case MapThemeTile(:final name, :final isSelected):
        own('card');
        next.owner!.said = name;
        if (isSelected) next.owner!.state.add('selected');
        next = next.copy(scope: '');
      case Widget() when '${widget.runtimeType}' == '_PageRow':
        own('row');
        if ((widget as dynamic).active == true) {
          next.owner!.state.add('selected');
        }
        next = next.copy(scope: '');
      case SelectableIconButton(:final isSelected):
        own('button');
        if (isSelected) next.owner!.state.add('selected');
      case ShadContextMenuItem(:final enabled, :final items):
        own('menuitem', can: ['tap', if (items.isNotEmpty) 'hover']);
        off(!enabled);
        next = next.copy(inMenuItem: true);
      case ShadCheckbox(:final value, :final enabled):
        own('checkbox', can: ['tap']);
        if (value) next.owner!.state.add('checked');
        off(!enabled);
      case ShadButton(:final enabled, :final onPressed):
        own('button', can: ['tap']);
        off(!enabled || onPressed == null);
      case ColorButtons(:final color, :final isSelected):
        own('button');
        next.owner!.said ??= 'color ${_hex(color)}';
        if (isSelected) next.owner!.state.add('selected');
      case ShadIconButton(icon: Icon(icon: LucideIcons.x))
          when next.scope == 'dialog':
        own('button');
        next.owner!.said ??= 'Close';
      case Widget() when '${widget.runtimeType}'.startsWith('_TabButton<'):
        own('button');
        next.owner!.otherwise = '${(widget as dynamic).item.value}';
        if ((widget as dynamic).isSelected == true) {
          next.owner!.state.add('selected');
        }
      case IconButton(:final onPressed):
        own('button', can: ['tap']);
        off(onPressed == null);
      case ButtonStyleButton(:final onPressed):
        own('button', can: ['tap']);
        off(onPressed == null);
      case Slider() || ShadSlider():
        own('slider', can: ['drag']);
      case ShadInput(:final placeholder):
        own('field');
        if (placeholder case Text(:final data?)) next.owner!.said ??= data;
      case TextField(:final decoration):
        own('field');
        next.owner!.said ??= decoration?.labelText ?? decoration?.hintText;
      case EditableText(
          :final obscureText,
          :final controller,
          :final focusNode
        ):
        own('field', can: ['tap', 'type']);
        next.owner!
          ..role = 'field'
          ..value = obscureText ? 'hidden' : controller.text;
        if (focusNode.hasFocus) next.owner!.state.add('focused');
        return;
      case Draggable(:final data, :final maxSimultaneousDrags)
          when maxSimultaneousDrags != 0:
        own('area', can: ['drag']);
        if (data is DraggableData) {
          next.owner!
            ..role = 'tile'
            ..data = data
            ..said ??= _tileName(data);
        }
      case Widget() when '${widget.runtimeType}'.startsWith('ShadSelect<'):
        own('select', can: ['tap']);
      case ShadOption(:final value):
        own('option', can: ['tap']);
        next.owner!.otherwise = '$value';
      case ShadGestureDetector()
          when widget.onTap != null ||
              widget.onTapDown != null ||
              widget.onTapUp != null:
        own('area', can: ['tap']);
      case InkResponse()
          when widget.onTap != null ||
              widget.onTapDown != null ||
              widget.onDoubleTap != null:
        own('area', can: ['tap']);
      case GestureDetector()
          when widget.onTap != null ||
              widget.onTapDown != null ||
              widget.onTapUp != null:
        own('area', can: ['tap']);
      case GestureDetector()
          when widget.onPanUpdate != null ||
              widget.onPanStart != null ||
              widget.onHorizontalDragUpdate != null ||
              widget.onVerticalDragUpdate != null:
        own('area', can: ['drag']);
      case Text():
        final text =
            (widget.data ?? widget.textSpan?.toPlainText() ?? '').trim();
        if (text.isNotEmpty && _seen(box)) {
          next.owner?.texts.add(text);
          if (_scrolledAway(box)) return;
          screen.texts.add(text);
          if (next.inMessage) screen.messages.add(text);
        }
        return;
      case RichText():
        final text = widget.text.toPlainText().trim();
        // An icon is a RichText of one private character.
        if (text.isNotEmpty && text.runes.first < 0xE000 && _seen(box)) {
          next.owner?.texts.add(text);
          if (_scrolledAway(box)) return;
          screen.texts.add(text);
          if (next.inMessage) screen.messages.add(text);
        }
        return;
      default:
        break;
    }
    element.visitChildElements((child) => visit(child, next));
  }

  WidgetsBinding.instance.rootElement
      ?.visitChildElements((child) => visit(child, const _Around()));

  screen.items = _itemsOnPage();
  screen.page ??= [
    for (final control in made)
      if (control.role == 'row' && control.state.contains('selected'))
        control.label,
  ].firstOrNull;
  for (final control in made) {
    if (control.can.isEmpty && !control.state.contains('disabled')) continue;
    if (!_seen(control.box) || _backdrop(control)) continue;
    if (control.onMap && control.label == null && control.key == null) continue;
    final press = _pressAt(control) || _underTooltip(control.at, screen);
    (press ? screen.controls : screen.covered).add(control);
  }
  screen.controls.sort((a, b) {
    final (one, other) = (a.rect, b.rect);
    final down = one.top.compareTo(other.top);
    return (one.top - other.top).abs() < 8
        ? one.left.compareTo(other.left)
        : down;
  });
  _nameControls(screen);
  return screen;
}

/// Whether nothing in [element] is drawn, like a star that only shows while the
/// mouse is over its tile.
bool _invisible(Element element) =>
    element is RenderObjectElement &&
    switch (element.renderObject) {
      RenderOpacity(:final opacity) => opacity == 0,
      RenderAnimatedOpacity(:final opacity) => opacity.value == 0,
      _ => false,
    };

/// What closes a menu or dialog when the rest of the window is pressed.
bool _backdrop(_Control control) {
  final window = WidgetsBinding.instance.platformDispatcher.implicitView!;
  final size = window.physicalSize / window.devicePixelRatio;
  final rect = control.rect;
  return control.role == 'area' &&
      control.label == null &&
      control.key == null &&
      rect.width >= size.width &&
      rect.height >= size.height * 0.9;
}

String _hex(Color color) =>
    (color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');

bool _seen(RenderBox box) {
  final window = WidgetsBinding.instance.platformDispatcher.implicitView!;
  return _rectOf(box)
      .overlaps(Offset.zero & window.physicalSize / window.devicePixelRatio);
}

/// Whether something around [box], such as a list it was scrolled out of,
/// clips away too much to read it. A list keeps the rows just outside it.
bool _scrolledAway(RenderBox box) {
  final whole = _rectOf(box);
  final (width, height) =
      (math.min(whole.width / 2, 10), math.min(whole.height / 2, 10));
  var shown = whole;
  RenderObject child = box;
  for (var parent = box.parent; parent != null; parent = parent.parent) {
    if (parent.describeApproximatePaintClip(child) case final clip?) {
      shown = shown.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
      if (shown.width < width || shown.height < height) return true;
    }
    child = parent;
  }
  return false;
}

bool _underTooltip(Offset at, _Screen screen) =>
    screen.tooltips.any((tooltip) => tooltip.contains(at));

/// Where [name] is, once no tooltip covers it.
Future<Offset> _reach(String name) async {
  final screen = _readScreen();
  final at = _find(name, on: screen);
  if (!_underTooltip(at, screen)) return at;
  await _hover(at);
  try {
    await _waitFor(
      () => !_underTooltip(at, _readScreen()),
      2,
    );
  } on TimeoutException {
    throw StateError('a tooltip covers $name and stays');
  }
  return _find(name);
}

/// Whether a press at the middle of [control] reaches it, or would if it
/// weren't disabled.
bool _pressAt(_Control control) =>
    takesTheTap(control.box, control.at) ||
    takesTheTapBelow(control.box, control.at) ||
    control.state.contains('disabled') && isOnTop(control.box, control.at);

String? _tileName(Object data) => switch (data) {
      AbilityInfo(:final name) || AgentData(:final name) => name,
      DraggedAbilityData(:final ability) => ability.name,
      VisionConeToolData(:final angle) => 'Vision cone ${angle.round()}',
      SpikeToolData() => 'Spike',
      CustomShapeToolData(:final type, :final isZone) =>
        isZone ? 'Zone' : type.name,
      RoleIconToolData(:final type) => type.name,
      TextToolData() => 'Text',
      _ => null,
    };

List<_Item> _itemsOnPage() {
  final c = appProviderContainer;
  if (!c.exists(strategyProvider) || _canvasSize() == null) return [];
  final canvas = _canvasLayer();
  final drawn = {
    for (final (:item, :corners)
        in c.read(canvasItemRegistryProvider).itemsIn(canvas))
      item.id: canvas.localToGlobal(
        corners.reduce((a, b) => a + b) / corners.length.toDouble(),
      ),
  };
  String agent(AgentType type) => AgentData.agents[type]?.name ?? type.name;
  final items = [
    for (final item in _placedItems())
      _Item(
        switch (item) {
          PlacedAgentNode() => 'agent',
          PlacedAbility() => 'ability',
          PlacedText() => 'text',
          PlacedImage() => 'image',
          _ => 'utility',
        },
        item.id,
        switch (item) {
          PlacedAgentNode(:final type) => agent(type),
          PlacedAbility(:final data) => '${agent(data.type)}/${data.name}',
          PlacedText(:final text) => text.split('\n').first.trim(),
          PlacedImage() => 'picture',
          PlacedUtility(:final type) => type.name,
          _ => item.id,
        },
        item.position,
        drawn[item.id],
      ),
    for (final link in c.read(lineUpProvider).links)
      _Item(
        'lineup',
        link.id,
        link.name,
        c.read(lineUpProvider).originById(link.originId)?.agent.position ??
            Offset.zero,
        drawn[link.id] ?? drawn[link.originId],
      ),
  ];
  for (final item in items) {
    final alike = [
      for (final other in items)
        if (other.kind == item.kind && other.called == item.called) other,
    ];
    item.name = '${item.kind}:${item.called}'
        '${alike.length > 1 ? '@${alike.indexOf(item) + 1}' : ''}';
  }
  return items;
}

final _otherForm = RegExp(
  r'^(key|label|row|tile|agent|ability|text|image|utility|lineup|at|map|item):'
  r'|::|@\d+$|^(menu|submenu|dialog)$|^then$|^\{|^-',
);

String _asLabel(String label) =>
    _otherForm.hasMatch(label) ? 'label:$label' : label;

/// The row a control inside one belongs to.
_Control? _rowOf(_Control control, List<_Control> all) {
  if (control.row) return null;
  for (final row in all) {
    if (row.row && _within(control.box, row.box) && row.label != null) {
      return row;
    }
  }
  return null;
}

bool _within(RenderObject inner, RenderObject outer) {
  for (RenderObject? at = inner; at != null; at = at.parent) {
    if (identical(at, outer)) return true;
  }
  return false;
}

/// Gives every control the shortest name only it has.
void _nameControls(_Screen screen) {
  final all = screen.controls;
  for (final control in all) {
    final names = _namesOf(control, screen);
    control.name = names.firstWhere(
      (name) => _matching(name, screen).length == 1,
      orElse: () {
        if (names.isEmpty) {
          return 'at:${control.at.dx.round()},${control.at.dy.round()}';
        }
        final name = names.last;
        return '$name@${_matching(name, screen).indexOf(control) + 1}';
      },
    );
  }
}

List<String> _namesOf(_Control control, _Screen screen) {
  final label = control.label;
  final scope = switch (control.scope) {
    null || '' => _rowOf(control, screen.controls) == null
        ? null
        : 'row:${_rowOf(control, screen.controls)!.label}',
    final scope => scope,
  };
  final floating = control.scope != null && control.scope != '';
  return [
    if (control.key case final key?) ...[
      'key:$key',
      if (scope != null) '$scope::key:$key',
    ],
    if (label != null) ...[
      if (control.row)
        'row:$label'
      else if (control.role == 'tile')
        'tile:$label'
      else ...[
        if (!floating) _asLabel(label),
        if (scope != null) '$scope::$label',
      ],
    ],
  ];
}

/// The controls [name] means, usable or not covered.
List<_Control> _matching(String name, _Screen screen) =>
    _pick(name, screen, screen.controls);

List<_Control> _pick(String name, _Screen screen, List<_Control> from) {
  if (name.startsWith('label:')) {
    final label = name.substring(6);
    return [
      for (final control in from)
        if (control.label == label) control,
    ];
  }
  bool means(_Control control) => switch (name.split(':')) {
        ['key', ...] => 'key:${control.key}' == name,
        ['row', ...] => control.row && 'row:${control.label}' == name,
        ['tile', ...] =>
          control.role == 'tile' && 'tile:${control.label}' == name,
        _ => control.label == name,
      };
  final exact = [
    for (final control in from)
      if (means(control)) control,
  ];
  // A player may have named something "Phase@2" or "Left::Right".
  if (exact.isNotEmpty) return exact;
  if (RegExp(r'^(.+)@(\d+)$').firstMatch(name) case final match?) {
    final alike = _pick(match[1]!, screen, from);
    final n = int.parse(match[2]!);
    return n >= 1 && n <= alike.length ? [alike[n - 1]] : [];
  }
  final split = name.lastIndexOf('::');
  if (split > 0) {
    final (scope, inner) =
        (name.substring(0, split), name.substring(split + 2));
    final inside = scope.startsWith('row:')
        ? [
            for (final control in from)
              if (_rowOf(control, screen.controls) case final row?
                  when row.label == scope.substring(4))
                control,
          ]
        : [
            for (final control in from)
              if (control.scope == scope) control,
          ];
    return [
      for (final control in inside)
        if (control.label == inner || 'key:${control.key}' == inner) control,
    ];
  }
  return [];
}

/// Where [name] is, or why it can't be used.
Offset _find(String name, {_Screen? on}) {
  final screen = on ?? _readScreen();
  if (RegExp(r'^(at|map):(-?[\d.]+),(-?[\d.]+)$').firstMatch(name)
      case final match?) {
    final point = Offset(double.parse(match[2]!), double.parse(match[3]!));
    return match[1] == 'at' ? point : _canvasPointOnScreen(point);
  }
  final items = [
    for (final item in screen.items)
      if (item.name == name || 'item:${item.id}' == name) item,
  ];
  if (items case [final item]) {
    return item.at ?? (throw StateError('$name is on the page but not drawn'));
  }
  final alike = [
    for (final item in screen.items)
      if ('${item.kind}:${item.called}' == name) item.name,
  ];
  if (alike.length > 1) throw StateError(_several(name, alike));
  switch (_matching(name, screen)) {
    case [final control] when control.state.contains('disabled'):
      throw StateError('$name is disabled');
    case [final control]:
      return control.at;
    case [_, _, ...] && final several:
      throw StateError(_several(name, [for (final c in several) c.name]));
  }
  if (name.startsWith('key:')) {
    return clickableCenterOf((w) => _hasKey(w, name.substring(4)), what: name);
  }
  if (_pick(name, screen, screen.covered) case [final control, ...]) {
    throw StateError(
      '$name is there, but a press at its middle does not reach it: '
      '${whyNotTapped(control.at)}',
    );
  }
  final close = _closeTo(name, screen);
  throw StateError(
    'nothing on screen is called $name'
    '${close.isEmpty ? '' : '; close: ${close.join(' | ')}'}',
  );
}

String _several(String name, List<String> names) =>
    '${names.length} things are called $name: ${names.join(' | ')}';

List<String> _closeTo(String name, _Screen screen) {
  String plain(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'^\w+::?|@\d+$'), '');
  int apart(String a, String b) {
    var row = [for (var i = 0; i <= b.length; i++) i];
    for (var i = 1; i <= a.length; i++) {
      final above = row;
      row = [i];
      for (var j = 1; j <= b.length; j++) {
        row.add([
          above[j] + 1,
          row[j - 1] + 1,
          above[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
        ].reduce(math.min));
      }
    }
    return row.last;
  }

  final wanted = plain(name);
  final all = [
    for (final control in screen.controls) control.name,
    for (final item in screen.items) item.name,
  ];
  final scored = [
    for (final other in all)
      (
        other,
        plain(other).contains(wanted) ? 0 : apart(wanted, plain(other)),
      ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [
    for (final (other, distance) in scored.take(3))
      if (distance <= math.max(2, wanted.length ~/ 3)) other,
  ];
}

/// Whether [name] is a control, an item, a message or any other text on
/// screen.
bool _shows(String name) {
  final screen = _readScreen();
  return _matching(name, screen).isNotEmpty ||
      screen.items.any((item) =>
          item.name == name || '${item.kind}:${item.called}' == name) ||
      screen.texts.contains(
        name.startsWith('label:') ? name.substring(6) : name,
      );
}

/// The frozen contract, version 1.
Map<String, Object?> _inspect({bool texts = false}) {
  final c = appProviderContainer;
  final screen = _readScreen();
  T? made<T>(ProviderBase<T> provider) =>
      c.exists(provider) ? c.read(provider) : null;
  final unknown = <String>[];
  T? fact<T>(String name, T? Function() read) {
    try {
      final value = read();
      if (value == null) unknown.add(name);
      return value;
    } catch (_) {
      unknown.add(name);
      return null;
    }
  }

  final strategy = made(strategyProvider);
  final open = screen.route == 'editor' && strategy?.strategyId != null;
  final queue = made(strategyOpQueueProvider);
  final sync = {
    'status': fact('status', () => made(cloudSyncStatusProvider)?.name),
    'queued': fact('queued', () => queue?.accountOutbox.workCount),
    'attention': fact(
      'attention',
      () => queue?.accountOutbox.strategies.values
          .fold<int>(0, (sum, strategy) => sum + strategy.attentionCount),
    ),
    'media': fact(
      'media',
      () => made(cloudMediaUploadQueueProvider)?.jobs.length,
    ),
    'session': fact('session', () => made(authProvider)?.convexAuthStatus.name),
    'store': fact(
      'store',
      () => switch (made(libraryStoreProvider)) {
        LibraryStoreReady() => 'ready',
        LibraryStoreStopped() => 'stopped',
        null => null,
        final other => '${other.runtimeType}',
      },
    ),
    'unsaved': fact('unsaved', () => made(strategySaveStateProvider)?.unsaved),
  };
  if (unknown.isNotEmpty) sync['status'] = 'unknown';
  final selected = {
    for (final item in made(canvasSelectionProvider) ?? <SelectedItem>{})
      item.id,
  };
  final view = WidgetsBinding.instance.platformDispatcher.implicitView!;
  final size = view.physicalSize / view.devicePixelRatio;
  final busy = _notStill();
  List<int> box(Rect rect) => [
        rect.left.round(),
        rect.top.round(),
        rect.width.round(),
        rect.height.round(),
      ];
  double tenth(double value) => (value * 10).roundToDouble() / 10;
  return {
    'v': 1,
    'window': {
      'w': size.width.round(),
      'h': size.height.round(),
      'still': busy == null,
      'busy': busy,
      'pointer': switch (_mouseAt) {
        final at? => [at.dx.round(), at.dy.round()],
        null => null,
      },
    },
    'screen': {
      'route': screen.route,
      'scopes': screen.scopes,
      'strategy': open
          ? {
              'name': strategy!.strategyName,
              'page': screen.page,
              'map': made(mapProvider)?.currentMap.name,
              'canEdit':
                  made(currentStrategyCapabilitiesProvider)?.canEditPages,
            }
          : null,
      'focus': screen.controls
          .where((control) => control.state.contains('focused'))
          .firstOrNull
          ?.name,
    },
    'sync': {...sync, 'unknown': unknown},
    'tool': open ? made(interactionStateProvider)?.name : null,
    'selection': [
      for (final item in screen.items)
        if (selected.contains(item.id)) item.name,
    ],
    'items': [
      for (final item in screen.items)
        {
          'name': item.name,
          'kind': item.kind,
          'id': item.id,
          'at': [tenth(item.world.dx), tenth(item.world.dy)],
        },
    ],
    'messages': screen.messages,
    'controls': [
      for (final control in screen.controls)
        {
          'name': control.name,
          'role': control.role,
          'label': control.label,
          'detail': control.detail,
          'key': control.key,
          'scope': _scopeOf(control, screen),
          'can': control.state.contains('disabled')
              ? const <String>[]
              : control.can.toList(),
          'state': control.state.toList(),
          'value': control.value,
          'rect': box(control.rect),
        },
    ],
    if (texts) 'texts': screen.texts,
  };
}

String? _scopeOf(_Control control, _Screen screen) => switch (control.scope) {
      null || '' => switch (_rowOf(control, screen.controls)) {
          final row? => 'row:${row.label}',
          null => null,
        },
      final scope => scope,
    };
