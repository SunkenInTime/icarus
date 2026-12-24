import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/startup/storage_refusal.dart';

sealed class StartupTrouble {
  const StartupTrouble();
}

final class StartupStillGoing extends StartupTrouble {
  const StartupStillGoing(this.step);

  final String step;
}

final class StartupFailed extends StartupTrouble {
  const StartupFailed(this.error);

  final Object error;

  bool get storageRefused => browserRefusedStorage(error);
}

class StartupWatch {
  StartupWatch({
    required this.showScreen,
    this.patience = const Duration(seconds: 15),
  });

  final void Function(ValueListenable<StartupTrouble?> trouble) showScreen;
  final Duration patience;

  final _trouble = ValueNotifier<StartupTrouble?>(null);
  final _appFirstFrame = Completer<void>();
  String _step = 'launch';
  Timer? _patienceTimer;
  bool _appRunning = false;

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

  void openedAgain() {
    if (!_appRunning && _trouble.value == null) {
      _show(StartupStillGoing(_step));
    }
  }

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

  Widget app(Widget app) {
    _appRunning = true;
    _patienceTimer?.cancel();
    if (_trouble.value != null) {
      return _FirstBuild(built: _appFirstFrame, child: app);
    }
    unawaited(WidgetsBinding.instance.waitUntilFirstFrameRasterized
        .then((_) => _appFirstFrame.complete()));
    return app;
  }

  void _show(StartupTrouble trouble) {
    final shownAlready = _trouble.value != null;
    _trouble.value = trouble;
    if (!shownAlready) showScreen(_trouble);
  }
}

class _FirstBuild extends StatefulWidget {
  const _FirstBuild({required this.built, required this.child});

  final Completer<void> built;
  final Widget child;

  @override
  State<_FirstBuild> createState() => _FirstBuildState();
}

class _FirstBuildState extends State<_FirstBuild> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!widget.built.isCompleted) widget.built.complete();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
