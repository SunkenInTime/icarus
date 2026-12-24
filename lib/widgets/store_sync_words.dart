import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart'
    show StoreStrategyWork;
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/store_choices.dart' show HeldKind;

String heldReasonWords(AppLocalizations l10n, HeldFor why) => switch (why) {
      HeldFor.notConfirmedHere => l10n.storeHeldNotConfirmed,
      HeldFor.stoppedHere => l10n.storeHeldStoppedHere,
      HeldFor.unreadable => l10n.storeHeldUnreadable,
      HeldFor.resultRefused => l10n.storeHeldResultRefused,
      HeldFor.upgradeRequired => l10n.storeHeldUpgrade,
      HeldFor.strategyDeleted => l10n.storeHeldStrategyDeleted,
      HeldFor.accessLost => l10n.storeHeldAccessLost,
      HeldFor.viewOnly => l10n.storeHeldViewOnly,
      HeldFor.replaced => l10n.storeHeldReplaced,
      HeldFor.otherAccount => l10n.storeHeldOtherAccount,
      HeldFor.pageDeleted => l10n.storeHeldPageDeleted,
      HeldFor.pageBack => l10n.storeHeldPageBack,
      HeldFor.pageDeleteWaits => l10n.storeHeldPageDeleteWaits,
      HeldFor.conflict => l10n.storeHeldConflict,
      HeldFor.unsentConflict => l10n.storeHeldUnsentConflict,
      HeldFor.refused => l10n.storeHeldRefused,
      HeldFor.cannotTell => l10n.storeHeldCannotTell,
      HeldFor.waitingBehind => l10n.storeHeldWaitingBehind,
      HeldFor.picturesFailed => l10n.storeHeldPictures,
      HeldFor.signInAgain => l10n.storeHeldSignIn,
      HeldFor.elsewhere => l10n.storeHeldElsewhere,
    };

String heldBody(
  AppLocalizations l10n,
  HeldFor why,
  int count, {
  Set<HeldKind> offered = const {},
  bool givesUp = false,
  bool canDuplicate = false,
}) =>
    switch (why) {
      HeldFor.notConfirmedHere => l10n.storeHeldNotConfirmedBody,
      HeldFor.stoppedHere => [
          l10n.storeHeldStoppedHereBody,
          if (canDuplicate) l10n.storeHeldStoppedHereDuplicate,
        ].join(l10n.commonSentenceSpace),
      HeldFor.unreadable => l10n.storeHeldUnreadableBody,
      HeldFor.resultRefused => l10n.storeHeldResultRefusedBody,
      HeldFor.upgradeRequired => l10n.storeHeldUpgradeBody,
      HeldFor.strategyDeleted => l10n.storeHeldStrategyDeletedBody(count),
      HeldFor.accessLost => l10n.storeHeldAccessLostBody(count),
      HeldFor.viewOnly => givesUp
          ? l10n.storeHeldViewOnlyDiscardBody
          : l10n.storeHeldViewOnlyBody,
      HeldFor.replaced => l10n.storeHeldReplacedBody(count),
      HeldFor.otherAccount => l10n.storeHeldOtherAccountBody,
      HeldFor.pageDeleted => l10n.storeHeldPageDeletedBody(count),
      HeldFor.pageBack => offered.contains(HeldKind.pageBack)
          ? l10n.storeHeldPageBackSendBody(count)
          : l10n.storeHeldPageBackBody(count),
      HeldFor.pageDeleteWaits => l10n.storeHeldPageDeleteWaitsBody,
      HeldFor.conflict => offered.contains(HeldKind.conflict)
          ? l10n.storeHeldConflictKeepBody(count)
          : l10n.storeHeldConflictBody(count),
      HeldFor.unsentConflict => offered.contains(HeldKind.unsentConflict)
          ? l10n.storeHeldUnsentConflictSendBody(count)
          : l10n.storeHeldUnsentConflictBody(count),
      HeldFor.refused => l10n.storeHeldRefusedBody(count),
      HeldFor.cannotTell => l10n.storeHeldCannotTellBody(count),
      HeldFor.waitingBehind => l10n.storeHeldWaitingBehindBody,
      HeldFor.picturesFailed => l10n.syncButtonImagesFailed(count),
      HeldFor.signInAgain => l10n.storeHeldSignInBody,
      HeldFor.elsewhere => l10n.syncButtonOtherStrategyNeedsAttention,
    };

String storeSyncExplanation(
  AppLocalizations l10n,
  StoreSyncFace face, {
  Set<HeldKind> offered = const {},
  bool givesUp = false,
  bool canDuplicate = false,
}) =>
    switch (face) {
      AllOnServer() => l10n.syncButtonSyncedExplanation,
      StillTyping() => l10n.syncButtonEditingExplanation,
      SendingWork() => l10n.syncButtonSyncingExplanation,
      WaitingOffline() => l10n.syncButtonOfflineExplanation,
      AnswerUnknown(:final changes) => l10n.storeSyncAnswerUnknownBody(changes),
      CannotTellYet() => l10n.storeSyncCheckingBody,
      AwaitingRead(:final changes) => l10n.storeSyncAwaitingReadBody(changes),
      ServerBehind(:final changes) => kIsWeb
          ? l10n.storeSyncServerBehindWebBody(changes)
          : l10n.storeSyncServerBehindBody(changes),
      SavingStopped() => l10n.storeSavingStoppedBody,
      SendingStopped() => l10n.storeSendingStoppedBody,
      HeldForYou(:final held) => [
          for (final MapEntry(key: why, value: count) in held.entries)
            heldBody(
              l10n,
              why,
              count,
              offered: offered,
              givesUp: givesUp,
              canDuplicate: canDuplicate,
            ),
        ].join(l10n.commonSentenceSpace),
    };

String? stoppedHereWords(
  AppLocalizations l10n,
  List<StoreStrategyWork> work,
  String? strategyId, {
  required bool canDuplicate,
}) {
  for (final work in work) {
    if (work.strategyId != strategyId || !isStoppedHere(work.ahead)) continue;
    return storeSyncExplanation(
      l10n,
      HeldForYou((work.ahead as StoreNeedsUser).held),
      canDuplicate: canDuplicate,
    );
  }
  return null;
}
