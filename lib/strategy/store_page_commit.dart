import 'package:icarus/collab/collab_models.dart' as app;
import 'package:icarus/collab/store_editor_snapshot.dart';
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/strategy/cloud_page_rows.dart';
import 'package:icarus_library/icarus_library.dart';

final class StoreBatch {
  StoreBatch({
    required this.strategyPublicId,
    required this.pageId,
    required this.drawnFrom,
    required List<StoreEdit> edits,
    required Map<EntitySyncKey, NormalizedEntity?> builtOn,
  })  : edits = List.unmodifiable(edits),
        builtOn = Map.unmodifiable(builtOn);

  final String strategyPublicId;
  final String pageId;
  final app.RemoteEditorSnapshot drawnFrom;
  final List<StoreEdit> edits;
  final Map<EntitySyncKey, NormalizedEntity?> builtOn;
}

StrategyOp? storeOpOf(app.StrategyOp op) =>
    switch (StrategyOp.decode(op.toConvexJson())) {
      Read(:final value) => value,
      _ => null,
    };

RowKey? rowKeyOf(String strategyPublicId, EntitySyncKey key) =>
    switch ((key.kind, key.entityId, key.pageId)) {
      (EntitySyncKeyKind.element, final id?, _) => ElementKey(id),
      (EntitySyncKeyKind.lineup, final id?, _) =>
        LineupGroupKey(strategyPublicId, id),
      (EntitySyncKeyKind.pageDescriptor, _, final page?) => PageKey(page),
      (EntitySyncKeyKind.pageContent, _, final page?) => PageSettingsKey(page),
      (EntitySyncKeyKind.strategy, _, _) => StrategyKey(strategyPublicId),
      _ => null,
    };

Row? writtenRowOf(StrategyEdited edited, RowKey? key) {
  if (key == null) return null;
  for (final write in edited.writes) {
    if (write.after.key == key) return write.after;
  }
  return null;
}

NormalizedEntity? storedEntityOf(
  String strategyPublicId,
  EntitySyncKey key,
  Row? row,
) =>
    switch ((key.kind, key.pageId, row)) {
      (EntitySyncKeyKind.element, _, final ElementRow row) => switch (
            StoreRowsConverted().element(row, strategyPublicId)) {
          final element? => elementEntity(key, element),
          null => null,
        },
      (EntitySyncKeyKind.lineup, _, final LineupGroupRow row) => switch (
            StoreRowsConverted().lineup(row)) {
          final lineup? => lineupEntity(key, lineup),
          null => null,
        },
      (
        EntitySyncKeyKind.pageDescriptor,
        final page?,
        LivePage(:final isAttack, :final revision)
      ) =>
        pageSideEntity(page, isAttack: isAttack, revision: revision),
      (
        EntitySyncKeyKind.pageContent,
        final page?,
        ReadablePageSettings(:final settings, :final revision)
      ) =>
        pageSettingsEntity(
          page,
          settings: settings?.toJson(),
          revision: revision,
        ),
      _ => null,
    };

Set<EntitySyncKey> heldForPlayerOn(String pageId, CloudStrategy cloud) => {
      for (final entry in cloud.queue.entries)
        if ((entry, cloud.views[entry.id]?.state)
            case (PendingOp(:final op), NeedsUser()))
          if (switch (targetOf(op)) {
            ElementTarget(:final elementPublicId) =>
              EntitySyncKey.element(pageId, elementPublicId),
            LineupTarget(:final lineupPublicId) =>
              EntitySyncKey.lineup(pageId, lineupPublicId),
            SettingsTarget(:final pagePublicId) when pagePublicId == pageId =>
              EntitySyncKey.pageContent(pageId),
            PageTarget(:final pagePublicId) when pagePublicId == pageId =>
              EntitySyncKey.pageDescriptor(pageId),
            _ => null,
          }
              case final key?)
            key,
    };

Map<RowKey, int> drawnLivesOf(
  String strategyPublicId,
  app.RemotePageSnapshot? page,
  Iterable<EntitySyncKey> keys,
) {
  if (page == null) return const {};
  final elements = {
    for (final element in page.elements)
      if (!element.deleted) element.publicId: element.createdAt,
  };
  final lineups = {
    for (final lineup in page.lineups)
      if (!lineup.deleted) lineup.publicId: lineup.createdAt,
  };
  return {
    for (final key in keys)
      if (key.entityId case final id?)
        if (switch (key.kind) {
          EntitySyncKeyKind.element => elements[id],
          EntitySyncKeyKind.lineup => lineups[id],
          _ => null,
        }
            case final life?)
          if (rowKeyOf(strategyPublicId, key) case final row?)
            row: life.millisecondsSinceEpoch,
  };
}

sealed class StoreCommitFace {
  const StoreCommitFace();

  String words(AppLocalizations l10n);
}

final class ItemGoneFace extends StoreCommitFace {
  const ItemGoneFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditItemGone;
}

final class ChangedMeanwhileFace extends StoreCommitFace {
  const ChangedMeanwhileFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditChangedMeanwhile;
}

final class HeldItemGoneFace extends StoreCommitFace {
  const HeldItemGoneFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditHeldItemGone;
}

final class HeldChangedMeanwhileFace extends StoreCommitFace {
  const HeldChangedMeanwhileFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditHeldChangedMeanwhile;
}

StoreCommitFace faceOfHeld(RejectionReason reason) => switch (reason) {
      RejectionReason.deleted ||
      RejectionReason.notFound ||
      RejectionReason.rowReplaced =>
        const HeldItemGoneFace(),
      _ => const HeldChangedMeanwhileFace(),
    };

final class PageGoneFace extends StoreCommitFace {
  const PageGoneFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditPageGone;
}

final class StrategyReplacedFace extends StoreCommitFace {
  const StrategyReplacedFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditStrategyReplaced;
}

final class OtherAccountFace extends StoreCommitFace {
  const OtherAccountFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditOtherAccount;
}

final class StrategyGoneFace extends StoreCommitFace {
  const StrategyGoneFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditStrategyGone;
}

final class TooBigFace extends StoreCommitFace {
  const TooBigFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditTooBig;
}

final class NotSavedHereFace extends StoreCommitFace {
  const NotSavedHereFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditNotSavedHere;
}

final class SaveInDoubtFace extends StoreCommitFace {
  const SaveInDoubtFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditSaveInDoubt;
}

StoreCommitFace faceOfRefusal(CommitRefusal refusal) => switch (refusal) {
      OpRefusal(
        refusal: Rejected(
          reason: RejectionReason.deleted ||
              RejectionReason.notFound ||
              RejectionReason.rowReplaced
        )
      ) =>
        const ItemGoneFace(),
      OpRefusal(
        refusal: Rejected(
          reason: RejectionReason.alreadyExists ||
              RejectionReason.revisionMismatch ||
              RejectionReason.fieldConflict ||
              RejectionReason.missingExpectedRevision ||
              RejectionReason.mergeInvalid ||
              RejectionReason.elementStrategyMismatch ||
              RejectionReason.lineupStrategyMismatch ||
              RejectionReason.pageStrategyMismatch
        )
      ) =>
        const ChangedMeanwhileFace(),
      OpRefusal(refusal: Failed(code: FailureCode.pageDeleted)) =>
        const PageGoneFace(),
      OpRefusal(refusal: Failed(code: FailureCode.invalidPayload)) =>
        const TooBigFace(),
      OpRefusal() => const NotSavedHereFace(),
      EditOfAReplacedStrategy() => const StrategyReplacedFace(),
      WorkOfAnotherAccount() ||
      AccountNeeded() ||
      NotACloudStrategy() ||
      OwnerNotRead() =>
        const OtherAccountFace(),
      NoSuchStrategy() => const StrategyGoneFace(),
      UnreadableRowInTheWay() ||
      StoredRowsDisagree() ||
      UnplacedRowInTheWay() ||
      StrategyNotReadable() ||
      QueueRefusal() ||
      QueueHeld() ||
      ResultOutOfPlace() ||
      ResultWithoutLife() ||
      QueueNotHeld() ||
      NumbersUnreadable() ||
      RestoreNotTaken() ||
      SettingsNeedContent() ||
      CopyStopped() ||
      CopyLeavesRowsBehind() =>
        const NotSavedHereFace(),
    };
