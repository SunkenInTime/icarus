import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/local_library_view.dart';
import 'package:icarus/strategy/open_seen.dart';

Future<LocalOpenChange> openLocalOrSay(
  BuildContext context,
  WidgetRef ref,
  String strategyId, {
  required OpenSeen asked,
  Route<dynamic>? editor,
}) async {
  final l10n = context.l10n;
  final strategies = ref.read(strategyProvider.notifier);
  void say(String message) => Settings.showToast(
        message: message,
        backgroundColor: Settings.tacticalVioletTheme.destructive,
      );
  try {
    final opened = await strategies.openLocal(strategyId, asked: asked);
    if (opened is Missing && context.mounted) {
      say(localOpenFailedMessage(l10n, ref, strategyId));
    }
    return opened;
  } catch (error, stackTrace) {
    AppErrorReporter.reportWarning(
      'Opening a strategy on this device failed.',
      source: 'openLocalOrSay',
      error: error,
      stackTrace: stackTrace,
    );
    say(l10n.strategyViewLoadFailed);
    if (strategies.askedByTheUserNow().strategyId != strategyId) {
      return const Missing();
    }
    switch (strategies.closeAfterFailedOpen(asked: asked)) {
      case Changed():
        final navigator = editor?.navigator;
        if (editor != null && editor.isCurrent) {
          navigator?.pop();
        } else if (editor != null && editor.isActive) {
          navigator?.removeRoute(editor);
        }
      case GaveWay():
        break;
    }
    return const Missing();
  }
}

String localOpenFailedMessage(
  AppLocalizations l10n,
  WidgetRef ref,
  String strategyId,
) =>
    localOpenFailedWords(
      l10n,
      ref.read(localLibraryViewProvider).onDisk.strategies.value,
      strategyId,
    );

String localOpenFailedWords(
  AppLocalizations l10n,
  Iterable<LocalStrategySummary> listed,
  String strategyId,
) {
  for (final strategy in listed) {
    if (strategy.id == strategyId) {
      return l10n.strategyViewLocalLoadFailed(strategy.name);
    }
  }
  return l10n.strategyViewLoadFailed;
}
