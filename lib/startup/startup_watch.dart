import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:icarus/services/app_error_reporter.dart';

/// Why the window is showing the startup screen instead of the app.
sealed class StartupTrouble {
  const StartupTrouble();
}

final class StartupStillGoing extends StartupTrouble {
  const StartupStillGoing(this.step);

  /// The startup step it is on, as written to the debug log.
  final String step;
}

final class StartupFailed extends StartupTrouble {
  const StartupFailed(this.error);

  final Object error;
}

/// Watches `main()` get Icarus ready, so a start that stalls or fails puts a
/// window on screen instead of leaving an invisible process behind.
///
/// On Windows the window stays hidden until startup finishes, so without
/// this a stalled start shows nothing, and opening Icarus again only brings
/// forward a window that never drew: an empty white rectangle.
class StartupWatch {
  StartupWatch({
    required this.showScreen,
    this.patience = const Duration(seconds: 15),
  });

  /// Puts the startup screen in the window and shows it. Called once.
  final void Function(ValueListenable<StartupTrouble?> trouble) showScreen;
  final Duration patience;

  final _trouble = ValueNotifier<StartupTrouble?>(null);
  final _appFirstFrame = Completer<void>();
  String _step = 'launch';
  Timer? _patienceTimer;
  bool _appRunning = false;

  /// Completes once the app itself has drawn, not the startup screen.
  Future<void> get appFirstFrame => _appFirstFrame.future;

  void begin() {
    _patienceTimer = Timer(patience, () {
      AppErrorReporter.reportWarning(
        'Startup is still on "$_step" after ${patience.inSeconds} s',
        source: 'startup',
      );
      _show(StartupStillGoing(_step));
    });
  }

  void step(String name) {
    _step = name;
    AppErrorReporter.reportInfo('Startup: $name', source: 'startup');
    if (_trouble.value is StartupStillGoing) {
      _trouble.value = StartupStillGoing(name);
    }
  }

  /// Icarus was opened again. Windows brings this window forward either way,
  /// so before the app runs it must have something to show.
  void openedAgain() {
    if (!_appRunning && _trouble.value == null) {
      _show(StartupStillGoing(_step));
    }
  }

  /// Runs [start], the whole of startup. An error before the app runs shows
  /// the startup screen; one after goes on to the zone like any other.
  Future<void> watch(Future<void> Function() start) async {
    try {
      await start();
    } catch (error, stackTrace) {
      if (_appRunning) rethrow;
      _patienceTimer?.cancel();
      AppErrorReporter.reportError(
        'Icarus could not start: it failed on "$_step"',
        error: error,
        stackTrace: stackTrace,
        source: 'startup',
        promptUser: false,
      );
      _show(StartupFailed(error));
    }
  }

  /// Call straight after the app's own `runApp`.
  void appRuns() {
    _appRunning = true;
    _patienceTimer?.cancel();
    final drawn = _trouble.value == null
        ? WidgetsBinding.instance.waitUntilFirstFrameRasterized
        : SchedulerBinding.instance.endOfFrame;
    unawaited(drawn.then((_) => _appFirstFrame.complete()));
  }

  void _show(StartupTrouble trouble) {
    final shownAlready = _trouble.value != null;
    _trouble.value = trouble;
    if (!shownAlready) showScreen(_trouble);
  }
}
