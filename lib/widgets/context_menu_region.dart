import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart' show Divider;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:icarus/const/form_factor.dart';
import 'package:icarus/widgets/right_click_detector.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

typedef ContextMenuItemsBuilder = List<Widget> Function(BuildContext context);

/// A right-click menu on [child]. Use this, not [ShadContextMenuRegion].
///
/// A right-click or long press opens the menu with its top-left corner at the
/// pointer, like a desktop menu ([ContextMenuAtPoint]). shadcn_ui's region
/// centers it on the pointer instead. A menu opened through [controller],
/// like one a button opens, still opens below [child].
///
/// shadcn_ui puts every context menu and every region that opens one in a
/// single tap group, so a press on another region isn't a press outside the
/// open menu and leaves it open. This closes it, so one menu shows at a time.
class ContextMenuRegion extends StatefulWidget {
  const ContextMenuRegion({
    super.key,
    required List<Widget> this.items,
    required this.child,
    this.controller,
  }) : itemsBuilder = null;

  const ContextMenuRegion.builder({
    super.key,
    required ContextMenuItemsBuilder this.itemsBuilder,
    required this.child,
    this.controller,
  }) : items = null;

  final List<Widget>? items;
  final ContextMenuItemsBuilder? itemsBuilder;
  final Widget child;

  /// For a menu something else opens too, like a button on [child].
  final ShadContextMenuController? controller;

  @override
  State<ContextMenuRegion> createState() => ContextMenuRegionState();

  static void closeOpen() {
    ContextMenuRegionState._closes += 1;
    ContextMenuRegionState._open?.hide();
  }

  /// Whether a finger or a pencil opened the menu [context] is in, rather
  /// than a mouse.
  static bool openedByTouch(BuildContext context) => switch (
          context.dependOnInheritedWidgetOfExactType<_PressedWith>()?.kind) {
        PointerDeviceKind.mouse || PointerDeviceKind.trackpad => false,
        null => FormFactor.of(context).isTouch,
        _ => true,
      };
}

class ContextMenuRegionState extends State<ContextMenuRegion> {
  static ShadContextMenuController? _open;
  static var _closes = 0;

  final _ownController = ShadContextMenuController();

  /// Never opens. Of the menu below [child] and the menu at the pointer,
  /// the one not showing holds this, so the controller opens only one.
  final _idle = ShadContextMenuController();

  final _pointerLayer = OverlayPortalController();

  /// Where the menu opens, in global coordinates, while it opens at the
  /// pointer.
  Offset? _pointer;

  Offset? _longPressAt;

  /// What last pressed [child]. Null until something does.
  PointerDeviceKind? _pressedWith;

  final _browserMenuWasOff = kIsWeb && !BrowserContextMenu.enabled;

  /// Whether this region turned the browser's own menu off for a right-click
  /// that hasn't ended yet.
  bool _browserMenuOff = false;

  Future<void> _offerBrowserMenu() async {
    if (!_browserMenuOff) return;
    _browserMenuOff = false;
    await BrowserContextMenu.enableContextMenu();
  }

  ShadContextMenuController get _controller =>
      widget.controller ?? _ownController;

  List<Widget> get _items => switch (widget.itemsBuilder) {
        null => widget.items!,
        final itemsBuilder => [
            _ItemsBuiltOnOpen(() => itemsBuilder(context)),
          ],
      };

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onOpenChanged);
  }

  @override
  void didUpdateWidget(covariant ContextMenuRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.controller ?? _ownController;
    if (identical(previous, _controller)) return;
    previous.removeListener(_onOpenChanged);
    if (identical(_open, previous)) _open = null;
    _controller.addListener(_onOpenChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onOpenChanged);
    if (identical(_open, _controller)) _open = null;
    _ownController.dispose();
    _idle.dispose();
    _offerBrowserMenu();
    super.dispose();
  }

  void _onOpenChanged() {
    if (_controller.isOpen) {
      _closeOtherMenu();
      _open = _controller;
      return;
    }
    if (identical(_open, _controller)) _open = null;
    if (_pointer != null) {
      setState(() => _pointer = null);
      _pointerLayer.hide();
    }
  }

  void _closeOtherMenu() {
    if (!identical(_open, _controller)) _open?.hide();
  }

  /// Opens the menu with its top-left corner at [pointer], in global
  /// coordinates, as a right-click or long press there does.
  void openAt(Offset pointer) {
    // Frees the controller from a menu already showing, below [child] or at
    // an earlier point.
    _controller.hide();
    setState(() => _pointer = pointer);
    _pointerLayer.show();
    final closes = _closes;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pointer != pointer) return;
      if (closes == _closes) {
        _controller.show();
      } else {
        _pointerLayer.hide();
        setState(() => _pointer = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pointer = _pointer;
    final items = [
      for (final item in _items) _PressedWith(kind: _pressedWith, child: item),
    ];
    final longPress = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    // Windows opens a context menu when the button comes up.
    final onButtonUp = defaultTargetPlatform == TargetPlatform.windows;

    return Listener(
      onPointerDown: (event) {
        if (event.kind != _pressedWith) {
          setState(() => _pressedWith = event.kind);
        }
        _closeOtherMenu();
      },
      child: OverlayPortal(
        controller: _pointerLayer,
        overlayChildBuilder: (_) => Positioned.fill(
          child: ContextMenuAtPoint(
            controller: pointer == null ? _idle : _controller,
            position: pointer ?? Offset.zero,
            items: items,
          ),
        ),
        child: ShadContextMenu(
          controller: pointer == null ? _controller : _idle,
          items: _quiet(items),
          // Not ShadGestureDetector: it gives positions in the nearest
          // Navigator's overlay, and [ContextMenuAtPoint] takes global ones.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => _controller.hide(),
            onLongPressStart: longPress
                ? (details) => _longPressAt = details.globalPosition
                : null,
            onLongPress: longPress ? () => openAt(_longPressAt!) : null,
            child: RightClickDetector(
              behavior: HitTestBehavior.opaque,
              onDown: (details) async {
                if (kIsWeb && !_browserMenuWasOff) {
                  _browserMenuOff = true;
                  await BrowserContextMenu.disableContextMenu();
                }
                if (!onButtonUp) openAt(details.globalPosition);
              },
              onUp: (details) async {
                if (onButtonUp) openAt(details.globalPosition);
                await Future<void>.delayed(Duration.zero);
                await _offerBrowserMenu();
              },
              // Held and dragged away: no menu, so text fields get the
              // browser's Cut, Copy and Paste again.
              onCancel: _offerBrowserMenu,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Tells a menu item what last pressed the region its menu is for.
class _PressedWith extends InheritedWidget {
  const _PressedWith({required this.kind, required super.child});

  final PointerDeviceKind? kind;

  @override
  bool updateShouldNotify(_PressedWith oldWidget) => kind != oldWidget.kind;
}

class _ItemsBuiltOnOpen extends StatelessWidget {
  const _ItemsBuiltOnOpen(this.items);

  final List<Widget> Function() items;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: items(),
      );
}

List<Widget> _quiet(List<Widget> items) =>
    [for (final item in items) _QuietIcons(child: item)];

/// Draws the icons of menu items, and of their submenus, muted until the item
/// is hovered (DESIGN.md, Icons). An icon with a color of its own keeps it.
class _QuietIcons extends StatelessWidget {
  const _QuietIcons({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return ShadTheme(
      // A menu item is a ghost button, and its text has a color of its own.
      data: theme.copyWith(
        ghostButtonTheme: theme.ghostButtonTheme.copyWith(
          foregroundColor: theme.colorScheme.mutedForeground,
          hoverForegroundColor: theme.colorScheme.foreground,
        ),
      ),
      child: child,
    );
  }
}

/// A menu icon that shows a state, like a tick or a checkbox, so it is as
/// bright as the label.
class MenuStateIcon extends StatelessWidget {
  const MenuStateIcon(this.icon, {super.key, this.size = 16});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Icon(
        icon,
        size: size,
        color: ShadTheme.of(context).colorScheme.foreground,
      );
}

/// The line between two groups of menu items.
class MenuDivider extends StatelessWidget {
  const MenuDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Divider(
        height: 1,
        color: ShadTheme.of(context).colorScheme.border,
      ),
    );
  }
}

/// A context menu with its top-left corner at [position], a point in global
/// coordinates, the way desktop menus open. Near the bottom of the window it
/// opens upward from the point, and near the right edge it moves left until
/// it fits.
///
/// It fills the [Overlay] it's in, so build it where that's the whole
/// overlay: in an [OverlayPortal]'s overlay child or as a route's page.
class ContextMenuAtPoint extends StatelessWidget {
  const ContextMenuAtPoint({
    super.key,
    required this.controller,
    required this.position,
    required this.items,
  });

  final ShadContextMenuController controller;
  final Offset position;
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    return ShadContextMenu(
      controller: controller,
      // shadcn_ui centers a menu on the point it's given, below the point or
      // above when it doesn't fit below, then moves it sideways into the
      // window. Measured from the bottom right, the point it's given is half
      // the menu's width right of [position], so its left edge lands there.
      anchor: ShadAnchorAuto(
        targetAnchor: Alignment.topLeft,
        followerAnchor: Alignment.bottomRight,
        offset: overlay.globalToLocal(position),
      ),
      items: _quiet(items),
      child: const SizedBox.expand(),
    );
  }
}
