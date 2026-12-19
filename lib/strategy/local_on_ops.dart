import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/config/local_ops.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart' show pageItemsOf;
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart'
    show Done, StorageFailed, WrittenAt;

bool repeatsAnItemId(StrategyData strategy) {
  final items = <String>{};
  final lineups = <String>{};
  for (final page in strategy.pages) {
    for (final item in pageItemsOf(page)) {
      if (!items.add(item.id)) return true;
    }
    for (final id in [
      for (final origin in page.lineUpOrigins) origin.id,
      for (final landing in page.lineUpLandings) landing.id,
      for (final link in page.lineUpLinks) link.id,
    ]) {
      if (!lineups.add(id)) return true;
    }
  }
  return false;
}

Future<void> openOnOps(
  Ref ref,
  StrategyData strategy,
  String? pageId,
  OpenAttempt opening,
) async {
  const library = LocalLibrary();
  final store = library.store;
  if (!LocalOps.on ||
      store == null ||
      !ref.read(appPreferencesProvider).autosaveEnabled ||
      repeatsAnItemId(strategy)) {
    return;
  }
  final writtenNow = switch (await opening.wait(
    store.writtenOf([strategy.id]),
  )) {
    Done(:final value) => switch (value[strategy.id]) {
        WrittenAt(:final version) => version == Settings.versionNumber,
        _ => false,
      },
    StorageFailed() => false,
  };
  if (!writtenNow) {
    (await opening.wait(library.replaceAfterMigration(strategy))).orThrow();
  }
  if (!ref.read(appPreferencesProvider).autosaveEnabled) return;
  final owned =
      ref.read(storeOwnedProvider.notifier).ownOnThisDevice(strategy.id, store);
  await opening.wait(
    ref
        .read(remoteEditorSnapshotProvider.notifier)
        .openOnThisDevice(owned, activePagePublicId: pageId),
  );
}

Future<void> leaveOps(Ref ref, StoreOwnership ownership) async {
  final owned = ownership.owned;
  if (owned == null || owned.account != null) return;
  final session = ref.read(strategyPageSessionProvider.notifier);
  const library = LocalLibrary();
  bool edited() => ref.read(strategySaveStateProvider).isDirty;
  for (var tries = 0; tries < 8; tries++) {
    switch (await session.flushCurrentPage()) {
      case HeldOnCanvas() || NothingShown():
        return;
      case SavedToLibrary() || QueuedForServer() || NothingToHandOver():
        break;
    }
    await ownership.turnsDone();
    if (!identical(ownership.owned, owned)) return;
    if (edited()) continue;
    library.editedThroughOps(null);
    final held = await library.readStrategy(owned.strategyId);
    if (!identical(ownership.owned, owned)) return;
    if (held == null || edited()) {
      library.editedThroughOps(owned.strategyId);
      if (held == null) return;
      continue;
    }
    ownership.release();
    ref.read(remoteEditorSnapshotProvider.notifier).clear();
    ref.read(strategySaveStateProvider.notifier)
      ..reset()
      ..markPersisted();
    try {
      await session.initializeForStrategy(
        strategyId: owned.strategyId,
        source: StrategySource.local,
        selectFirstPageIfNeeded: true,
        preferredPageId: session.activePageId,
        attempt: OpenAttempt(
          () => ref.read(strategyProvider).strategyId == owned.strategyId,
        ),
      );
    } on OpenGaveWay {
      return;
    }
    return;
  }
}
