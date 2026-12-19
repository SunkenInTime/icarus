import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/strategy/local_library_view.dart';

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
