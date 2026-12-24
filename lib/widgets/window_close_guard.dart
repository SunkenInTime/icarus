import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/app_navigator.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/unsaved_strategy_guard.dart';
import 'package:icarus/strategy/open_seen.dart';
import 'package:icarus/strategy_view.dart';
import 'package:window_manager/window_manager.dart';

class WindowCloseGuard extends ConsumerStatefulWidget {
  const WindowCloseGuard({super.key, required this.child});

  final Widget child;

  static _WindowCloseGuardState? _mounted;

  static Future<bool> exitMayGoAhead() async =>
      await _mounted?._exitMayGoAhead() ?? true;

  @override
  ConsumerState<WindowCloseGuard> createState() => _WindowCloseGuardState();
}

enum _Closing { no, released, exiting }

class _WindowCloseGuardState extends ConsumerState<WindowCloseGuard>
    with WindowListener {
  var _closing = _Closing.no;

  Future<bool>? _asking;

  var _preventsClose = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    WindowCloseGuard._mounted = this;
    windowManager.addListener(this);
    StrategyView.onScreen.addListener(_preventCloseWhileAnEditorIsOnScreen);
    _preventCloseWhileAnEditorIsOnScreen();
  }

  @override
  void dispose() {
    if (!kIsWeb) {
      if (WindowCloseGuard._mounted == this) WindowCloseGuard._mounted = null;
      windowManager.removeListener(this);
      StrategyView.onScreen.removeListener(
        _preventCloseWhileAnEditorIsOnScreen,
      );
    }
    super.dispose();
  }

  void _preventCloseWhileAnEditorIsOnScreen() {
    if (_closing == _Closing.exiting) return;
    final prevents = StrategyView.onScreen.value > 0;
    if (prevents == _preventsClose) return;
    _preventsClose = prevents;
    if (prevents) _closing = _Closing.no;
    unawaited(windowManager.setPreventClose(prevents));
  }

  @override
  void onWindowClose() {
    if (_closing != _Closing.no || _asking != null) return;
    unawaited(_closeOnceAnswered());
  }

  Future<void> _closeOnceAnswered() async {
    if (await _ask()) unawaited(windowManager.close());
  }

  Future<bool> _exitMayGoAhead() async {
    final asks = _closing == _Closing.no && StrategyView.onScreen.value > 0;
    if (asks && !await _ask()) return false;
    _closing = _Closing.exiting;
    return true;
  }

  Future<bool> _ask() =>
      _asking ??= _releaseOnceLeft().whenComplete(() => _asking = null);

  Future<bool> _releaseOnceLeft() async {
    final strategies = ref.read(strategyProvider.notifier);
    while (StrategyView.onScreen.value > 0 && mounted) {
      final navigator = appNavigatorKey.currentState;
      if (navigator == null) return false;
      final answer = await guardUnsavedStrategyExit(
        context: navigator.context,
        ref: ref,
        source: 'WindowCloseGuard',
        closesWindow: true,
      );
      if (!mounted) return false;
      switch (answer) {
        case Stay():
          return false;
        case Leave(:final seen) when seen.isNow(strategies.askedByTheUserNow()):
          _release();
          return true;
        case Leave() || Superseded() when StrategyView.onScreen.value == 0:
          _release();
          return true;
        case Leave() || Superseded():
          break;
      }
    }
    return false;
  }

  void _release() {
    _closing = _Closing.released;
    _preventsClose = false;
    unawaited(windowManager.setPreventClose(false));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
