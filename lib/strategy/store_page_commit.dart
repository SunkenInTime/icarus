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
    Map<EntitySyncKey, int> restacks = const {},
  })  : edits = List.unmodifiable(edits),
        builtOn = Map.unmodifiable(builtOn),
        restacks = Map.unmodifiable(restacks);

  final String strategyPublicId;
  final String pageId;
  final app.RemoteEditorSnapshot drawnFrom;
  final List<StoreEdit> edits;
  final Map<EntitySyncKey, NormalizedEntity?> builtOn;
  final Map<EntitySyncKey, int> restacks;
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

Map<RowKey, int> drawnLivesOf(
  String strategyPublicId,
  app.RemotePageSnapshot? page,
  Map<EntitySyncKey, NormalizedEntity?> builtOn,
) {
  if (page == null) return const {};
  final elements = {
    for (final element in page.elements)
      element.publicId: (element.createdAt, element.deleted),
  };
  final lineups = {
    for (final lineup in page.lineups)
      lineup.publicId: (lineup.createdAt, lineup.deleted),
  };
  return {
    for (final MapEntry(:key, value: base) in builtOn.entries)
      if (key.entityId case final id?)
        if (switch (key.kind) {
          EntitySyncKeyKind.element => elements[id],
          EntitySyncKeyKind.lineup => lineups[id],
          _ => null,
        }
            case (final DateTime life, final deleted)
            when !deleted || base?.deleted == false)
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

final class UnsentConflictFace extends StoreCommitFace {
  const UnsentConflictFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeEditUnsentConflict;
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

final class MapThemeInDoubtFace extends StoreCommitFace {
  const MapThemeInDoubtFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeMapThemeInDoubt;
}

final class StrategyNameInDoubtFace extends StoreCommitFace {
  const StrategyNameInDoubtFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeStrategyNameInDoubt;
}

enum PageBlock { notLoaded, unreadable, notChecked }

final class EveryPageBlockedFace extends StoreCommitFace {
  const EveryPageBlockedFace(this.pageName, this.why);

  final String pageName;
  final PageBlock why;

  @override
  String words(AppLocalizations l10n) => switch (why) {
        PageBlock.notLoaded => l10n.storeEveryPageNotLoaded(pageName),
        PageBlock.unreadable => l10n.storeEveryPageUnreadable(pageName),
        PageBlock.notChecked => l10n.storePageChangeNotSaved,
      };
}

final class CopyNotLoadedFace extends StoreCommitFace {
  const CopyNotLoadedFace(this.pageName);

  final String pageName;

  @override
  String words(AppLocalizations l10n) => l10n.storeCopyPageNotLoaded(pageName);
}

final class CopyNotCheckedFace extends StoreCommitFace {
  const CopyNotCheckedFace(this.pageName);

  final String pageName;

  @override
  String words(AppLocalizations l10n) => l10n.storeCopyNotChecked(pageName);
}

final class EveryPagePartlyHeldFace extends StoreCommitFace {
  EveryPagePartlyHeldFace(Iterable<String> pageNames)
      : pageNames = List.unmodifiable(pageNames);

  final List<String> pageNames;

  @override
  String words(AppLocalizations l10n) =>
      l10n.storeEveryPagePartlyHeld(_quoted(l10n, pageNames));
}

final class LeftBeforeSavedFace extends StoreCommitFace {
  const LeftBeforeSavedFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeLeftBeforeSaved;
}

final class OtherPagesChangedMeanwhileFace extends StoreCommitFace {
  const OtherPagesChangedMeanwhileFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeOtherPagesChangedMeanwhile;
}

final class OtherPagesNotSavedFace extends StoreCommitFace {
  const OtherPagesNotSavedFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeOtherPagesNotSaved;
}

final class OtherPagesInDoubtFace extends StoreCommitFace {
  const OtherPagesInDoubtFace();

  @override
  String words(AppLocalizations l10n) => l10n.storeOtherPagesInDoubt;
}

final class EveryPageMissedFace extends StoreCommitFace {
  EveryPageMissedFace(Iterable<String> pageNames)
      : pageNames = List.unmodifiable(pageNames);

  final List<String> pageNames;

  @override
  String words(AppLocalizations l10n) => l10n.storeEveryPageMissed(
        _quoted(l10n, pageNames),
      );
}

String _quoted(AppLocalizations l10n, List<String> pageNames) =>
    pageNames.map(l10n.storeQuotedPageName).join(l10n.storePageNameSeparator);

final class PagesChangedMeanwhileFace extends StoreCommitFace {
  const PagesChangedMeanwhileFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePagesChangedMeanwhile;
}

final class PageChangePageGoneFace extends StoreCommitFace {
  const PageChangePageGoneFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePageChangePageGone;
}

final class PageChangeNotSavedFace extends StoreCommitFace {
  const PageChangeNotSavedFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePageChangeNotSaved;
}

final class PageRestoreViewOnlyFace extends StoreCommitFace {
  const PageRestoreViewOnlyFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePageRestoreViewOnly;
}

final class PageRestoreAccessLostFace extends StoreCommitFace {
  const PageRestoreAccessLostFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePageRestoreAccessLost;
}

final class PageChangeInDoubtFace extends StoreCommitFace {
  const PageChangeInDoubtFace();

  @override
  String words(AppLocalizations l10n) => l10n.storePageChangeInDoubt;
}

final class CopyNeedsContentFace extends StoreCommitFace {
  const CopyNeedsContentFace(this.pageName);

  final String pageName;

  @override
  String words(AppLocalizations l10n) => l10n.storeCopyNeedsContent(pageName);
}

final class CopyCannotCopyFace extends StoreCommitFace {
  const CopyCannotCopyFace(this.pageName);

  final String pageName;

  @override
  String words(AppLocalizations l10n) => l10n.storeCopyCannotCopy(pageName);
}

StoreCommitFace pageChangeFaceOf(
  CommitRefusal refusal, {
  required String Function(String pageId) nameOf,
}) =>
    switch (refusal) {
      CopyNeedsContent(:final pagePublicId) =>
        CopyNeedsContentFace(nameOf(pagePublicId)),
      CopyStopped(:final pagePublicId) ||
      CopyLeavesRowsBehind(:final pagePublicId) =>
        CopyCannotCopyFace(nameOf(pagePublicId)),
      _ => switch (faceOfRefusal(refusal)) {
          ChangedMeanwhileFace() => const PagesChangedMeanwhileFace(),
          ItemGoneFace() || PageGoneFace() => const PageChangePageGoneFace(),
          final StrategyReplacedFace face => face,
          final OtherAccountFace face => face,
          final StrategyGoneFace face => face,
          _ => const PageChangeNotSavedFace(),
        },
    };

enum UndoneWhat { item, lineup, side, settings, mapOrTheme, strategyName }

enum UndoneWhy { gone, changed, pageGone, tooBig, notSaved }

UndoneWhat undoneWhatOf(EntitySyncKey change) => switch (change.kind) {
      EntitySyncKeyKind.element => UndoneWhat.item,
      EntitySyncKeyKind.lineup => UndoneWhat.lineup,
      EntitySyncKeyKind.pageDescriptor ||
      EntitySyncKeyKind.pageChange =>
        UndoneWhat.side,
      EntitySyncKeyKind.pageContent => UndoneWhat.settings,
      EntitySyncKeyKind.strategy => UndoneWhat.mapOrTheme,
    };

UndoneWhy undoneWhyOf(CommitRefusal refusal) =>
    switch (faceOfRefusal(refusal)) {
      ItemGoneFace() => UndoneWhy.gone,
      ChangedMeanwhileFace() => UndoneWhy.changed,
      PageGoneFace() => UndoneWhy.pageGone,
      TooBigFace() => UndoneWhy.tooBig,
      _ => UndoneWhy.notSaved,
    };

final class UndoneFace extends StoreCommitFace {
  const UndoneFace(this.what, this.why);

  final UndoneWhat what;
  final UndoneWhy why;

  @override
  String words(AppLocalizations l10n) => l10n.storeEditUndone(
        switch (what) {
          UndoneWhat.item => l10n.storeEditUndoneItem,
          UndoneWhat.lineup => l10n.storeEditUndoneLineup,
          UndoneWhat.side => l10n.storeEditUndoneSide,
          UndoneWhat.settings => l10n.storeEditUndoneSettings,
          UndoneWhat.mapOrTheme => l10n.storeEditUndoneMapOrTheme,
          UndoneWhat.strategyName => l10n.storeEditUndoneStrategyName,
        },
        switch (why) {
          UndoneWhy.gone => l10n.storeEditUndoneGone,
          UndoneWhy.changed => l10n.storeEditUndoneChanged,
          UndoneWhy.pageGone => l10n.storeEditUndonePageGone,
          UndoneWhy.tooBig => l10n.storeEditUndoneTooBig,
          UndoneWhy.notSaved => l10n.storeEditUndoneNotSaved,
        },
      );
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
