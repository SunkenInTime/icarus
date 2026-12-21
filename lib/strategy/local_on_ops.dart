import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/library_rows/strategy_as_rows.dart' show pageItemsOf;
import 'package:icarus/migrations/item_ids_once_migration.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/open_attempt.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        Done,
        DraftStanding,
        NothingToSave,
        Saved,
        StorageFailed,
        WrittenAt;

bool repeatsAnItemId(StrategyData strategy) {
  final items = <String>{};
  final lineups = LineupIdsSeen();
  for (final page in strategy.pages) {
    for (final item in pageItemsOf(page)) {
      if (!items.add(item.id)) return true;
    }
    final graph = page.lineUpGraph;
    if (lineups.holdsOneOf(graph)) return true;
    lineups.renamedOn(graph);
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
  if (store == null) {
    throw StateError('The library is not open, so ${strategy.id} cannot be.');
  }
  final once = ItemIdsOnceMigration.migrate(strategy);
  if (repeatsAnItemId(once)) {
    throw StateError('${strategy.id} holds one id twice, so it was not opened.');
  }
  final renamed = !identical(once, strategy);
  strategy = once;
  var found = false;
  if (store.hasDraft(strategy.id)) {
    switch (await opening.wait(store.draftStanding(strategy.id))) {
      case Done(value: DraftStanding.same):
        final dropped = await opening.wait(store.discardDraft(strategy.id));
        found = dropped is! Saved && dropped is! NothingToSave;
      case Done(value: DraftStanding.none):
        break;
      case Done(value: DraftStanding.differs) || StorageFailed():
        found = true;
    }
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
  if (!writtenNow || renamed) {
    (await opening.wait(library.replaceAfterMigration(strategy))).orThrow();
  }
  final owned =
      ref.read(storeOwnedProvider.notifier).ownOnThisDevice(strategy.id, store);
  owned.draft!.heldBack = found;
  ref.read(draftFoundProvider.notifier).state = found ? strategy.id : null;
  await opening.wait(
    ref
        .read(remoteEditorSnapshotProvider.notifier)
        .openOnThisDevice(owned, activePagePublicId: pageId),
  );
}
