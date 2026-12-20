import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/strategy/strategy_migrator.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';
import 'package:icarus/strategy/local_library.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus_library/icarus_library.dart';

final class LocalDraft {
  LocalDraft(
    this.strategyId,
    this.store, {
    required this.unsavedEdits,
    required this.edited,
  });

  final String strategyId;
  final LibraryStore store;

  final bool Function() unsavedEdits;

  final void Function() edited;

  bool heldBack = false;

  bool leftUnsaved = false;

  bool get inUse => !heldBack && store.hasDraft(strategyId);

  Future<Reading<StrategyContent>> readStrategy() async {
    final drafted = inUse;
    final read = await store.readStrategy(strategyId, draft: drafted);
    return drafted && read is NotFound && !store.hasDraft(strategyId)
        ? store.readStrategy(strategyId)
        : read;
  }

  Future<Reading<PageContent>> readPage(String pagePublicId) async {
    final drafted = inUse;
    final read = await store.readPage(strategyId, pagePublicId, draft: drafted);
    return drafted && read is NotFound && !store.hasDraft(strategyId)
        ? store.readPage(strategyId, pagePublicId)
        : read;
  }

  Future<AnsweredBatch> commitEach(List<StrategyOp> ops) async {
    if (heldBack || leftUnsaved) return Refused(NoDraft(strategyId));
    if (!store.hasDraft(strategyId) && unsavedEdits()) {
      switch (await store.makeDraft(strategyId)) {
        case Saved() || NothingToSave():
          break;
        case Refused(reason: final CommitRefusal reason):
          return Refused(reason);
        case Refused():
          return Refused(NoDraft(strategyId));
        case NotSaved(:final failure):
          return NotSaved(failure);
        case SaveInDoubt(:final failure):
          return SaveInDoubt(failure);
      }
    }
    final draft = store.hasDraft(strategyId);
    final answered = await store.commitEach(strategyId, ops, draft: draft);
    if (draft && answered is Saved) edited();
    return answered;
  }
}

extension StoreOwnedReads on StoreOwned {
  bool get onDraft => draft?.inUse ?? false;

  Future<Reading<StrategyContent>> readStrategy() =>
      draft?.readStrategy() ?? store.readStrategy(strategyId);

  Future<Reading<PageContent>> readPage(String pagePublicId) =>
      draft?.readPage(pagePublicId) ?? store.readPage(strategyId, pagePublicId);
}

bool draftChangeTouches(StoreChange change, StoreOwned owned) =>
    owned.draft != null &&
    change is DraftEdited &&
    change.strategyPublicId == owned.strategyId;

typedef Reads = T Function<T>(ProviderListenable<T> provider);

LocalDraft localDraftOf(Ref ref, String strategyId, LibraryStore store) =>
    LocalDraft(
      strategyId,
      store,
      unsavedEdits: () => !ref.read(appPreferencesProvider).autosaveEnabled,
      edited: () =>
          ref.read(strategySaveStateProvider.notifier).noteDraftAhead(true),
    );

final draftFoundProvider = StateProvider<String?>((ref) => null);

final draftSwitchedProvider = StateProvider<int>((ref) => 0);

void _notSaved(String what, String strategyId, Object result) =>
    AppErrorReporter.reportWarning(
      '$what the unsaved changes of $strategyId did not work: $result',
      source: 'local_draft',
    );

Future<bool> saveDraftOf(Reads read, StoreOwned? owned) async {
  if (owned == null || !owned.onDraft) return true;
  final saved = await owned.store.saveDraft(owned.strategyId);
  if (saved is! Saved && saved is! NothingToSave) {
    _notSaved('Saving', owned.strategyId, saved);
    return false;
  }
  if (identical(read(storeOwnedProvider), owned)) {
    read(strategySaveStateProvider.notifier).noteDraftAhead(false);
  }
  return true;
}

Future<bool> saveOpenDraft(Reads read) =>
    saveDraftOf(read, read(storeOwnedProvider));

Future<bool> discardDraftOf(
  Reads read,
  StoreOwned? owned, {
  bool leaving = false,
}) async {
  if (owned == null || owned.draft == null) return true;
  if (leaving) {
    owned.draft!.leftUnsaved = true;
    await read(storeOwnedProvider.notifier).turnsDone();
  }
  if (owned.store.hasDraft(owned.strategyId)) {
    final dropped = await owned.store.discardDraft(owned.strategyId);
    if (dropped is! Saved && dropped is! NothingToSave) {
      _notSaved('Discarding', owned.strategyId, dropped);
      if (leaving) owned.draft!.leftUnsaved = false;
      return false;
    }
  }
  owned.draft!.heldBack = false;
  if (identical(read(storeOwnedProvider), owned)) {
    read(strategySaveStateProvider.notifier).noteDraftAhead(false);
    if (read(draftFoundProvider) == owned.strategyId) {
      read(draftFoundProvider.notifier).state = null;
    }
  }
  return true;
}

Future<bool> discardFoundDraft(Reads read) =>
    discardDraftOf(read, read(storeOwnedProvider));

Future<bool> draftDiffersNow(Reads read, StoreOwned? owned) async {
  if (owned == null || !owned.onDraft) return false;
  final standing = await owned.store.draftStanding(owned.strategyId);
  final differs = standing is! Done<DraftStanding> ||
      standing.value == DraftStanding.differs;
  if (!differs && identical(read(storeOwnedProvider), owned)) {
    read(strategySaveStateProvider.notifier).noteDraftAhead(false);
  }
  return differs;
}

Future<bool> keepDraftNow(Reads read, StoreOwned? owned) =>
    read(storeOwnedProvider.notifier).inTurn(() async {
      if (owned == null || !owned.onDraft) return true;
      return await saveDraftOf(read, owned) &&
          await discardDraftOf(read, owned);
    });

Future<bool> holdsUnsavedDraft(String strategyId) async {
  final store = const LocalLibrary().store;
  if (store == null || !store.hasDraft(strategyId)) return false;
  return switch (await store.draftStanding(strategyId)) {
    Done(value: DraftStanding.same || DraftStanding.none) => false,
    Done(value: DraftStanding.differs) || StorageFailed() => true,
  };
}

Future<void> dropDraftIfSame(
  Ref ref,
  LibraryStore store,
  String strategyId,
) async {
  if (!store.hasDraft(strategyId)) return;
  if (await store.draftStanding(strategyId)
      case Done(value: DraftStanding.same)) {
    await store.discardDraft(strategyId);
  }
}

Future<bool> recoverFoundDraft(Reads read) async {
  final owned = read(storeOwnedProvider);
  final draft = owned?.draft;
  if (owned == null || draft == null || !draft.heldBack) return false;
  final store = owned.store;
  final id = owned.strategyId;
  final written = await store.draftWrittenOf(id);
  if (written is! Done<StrategyWritten?>) return false;
  final editable = switch (written.value) {
    WrittenAt(:final version) => version == Settings.versionNumber,
    _ => false,
  };
  draft.heldBack = false;
  if (!editable || read(appPreferencesProvider).autosaveEnabled) {
    if (!await keepDraftNow(read, owned)) {
      draft.heldBack = true;
      return false;
    }
  }
  read(draftFoundProvider.notifier).state = null;
  if (!editable) {
    const library = LocalLibrary();
    final saved = await library.readStrategy(id);
    if (saved != null) {
      (await library.replaceAfterMigration(
        StrategyMigrator.migrateToCurrentVersion(saved),
      ))
          .orThrow();
    }
  } else if (!read(appPreferencesProvider).autosaveEnabled) {
    read(strategySaveStateProvider.notifier).noteDraftAhead(true);
  }
  await read(remoteEditorSnapshotProvider.notifier).refresh();
  read(draftSwitchedProvider.notifier).state++;
  return true;
}
