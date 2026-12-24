import 'dart:async';

import 'package:icarus_library/icarus_library.dart';

sealed class StoreAheadOfServer {
  const StoreAheadOfServer();
}

final class StoreMatchesServer extends StoreAheadOfServer {
  const StoreMatchesServer();
}

enum SendingHow { sending, answerUnknown, awaitingRead }

final class StoreSending extends StoreAheadOfServer {
  const StoreSending(this.ops, {this.how = SendingHow.sending});

  final int ops;
  final SendingHow how;

  @override
  bool operator ==(Object other) =>
      other is StoreSending && other.ops == ops && other.how == how;

  @override
  int get hashCode => Object.hash(StoreSending, ops, how);

  @override
  String toString() => 'StoreSending($ops, ${how.name})';
}

enum HeldFor {
  notConfirmedHere,
  stoppedHere,
  stoppedHereAllSent,
  unreadable,
  resultRefused,
  upgradeRequired,
  strategyDeleted,
  accessLost,
  viewOnly,
  replaced,
  otherAccount,
  pageDeleted,
  pageBack,
  pageDeleteWaits,
  conflict,
  unsentConflict,
  refused,
  cannotTell,
  waitingBehind,
  picturesFailed,
  signInAgain,
  elsewhere,
}

final class StoreNeedsUser extends StoreAheadOfServer {
  StoreNeedsUser(this.ops, Map<HeldFor, int> held)
      : held = Map.unmodifiable(
          held.isEmpty
              ? {HeldFor.refused: ops}
              : {
                  for (final why in HeldFor.values)
                    if (held[why] case final count?) why: count,
                },
        );

  final int ops;
  final Map<HeldFor, int> held;

  HeldFor get leading => held.keys.first;

  @override
  bool operator ==(Object other) =>
      other is StoreNeedsUser &&
      other.ops == ops &&
      other.held.length == held.length &&
      held.entries.every((entry) => other.held[entry.key] == entry.value);

  @override
  int get hashCode => Object.hash(StoreNeedsUser, ops, held.length);

  @override
  String toString() => 'StoreNeedsUser($ops, $held)';
}

final class StoreUnverified extends StoreAheadOfServer {
  const StoreUnverified();
}

final class StoreOwnedSave {
  const StoreOwnedSave({
    required this.canvasAheadOfStore,
    required this.storeAheadOfServer,
    this.draftAheadOfSaved = false,
  });

  final bool canvasAheadOfStore;
  final StoreAheadOfServer storeAheadOfServer;

  final bool draftAheadOfSaved;

  StoreOwnedSave copyWith({
    bool? canvasAheadOfStore,
    StoreAheadOfServer? storeAheadOfServer,
    bool? draftAheadOfSaved,
  }) =>
      StoreOwnedSave(
        canvasAheadOfStore: canvasAheadOfStore ?? this.canvasAheadOfStore,
        storeAheadOfServer: storeAheadOfServer ?? this.storeAheadOfServer,
        draftAheadOfSaved: draftAheadOfSaved ?? this.draftAheadOfSaved,
      );
}

StoreAheadOfServer storeAheadOfServerOf(SummarySync sync, SignedIn signedIn) =>
    switch (sync) {
      KeptInCloud(:final owner, :final tally) => storeAheadOf(syncStateOf(
          owner,
          tally,
          network: Network.online,
          signedIn: signedIn,
        )),
      CloudUnverified() || KeptHere() => const StoreUnverified(),
    };

StoreAheadOfServer storeAheadOf(SyncState state) => switch (state) {
      AllSaved() => const StoreMatchesServer(),
      Outstanding(:final face, :final tally) => switch (face) {
          Face.offline || Face.sending => StoreSending(tally.unsentWork),
          Face.awaitingResult => StoreSending(
              tally.unsentWork,
              how: SendingHow.awaitingRead,
            ),
          Face.answerUnknown => StoreSending(
              tally.unsentWork,
              how: SendingHow.answerUnknown,
            ),
          Face.ownerUnreadable => _heldAll(tally, HeldFor.unreadable),
          Face.unreadableWork => _heldAll(tally, _notTakenOf(tally)),
          Face.signedOut => _heldAll(tally, HeldFor.signInAgain),
          Face.heldForAnotherAccount ||
          Face.notThisAccount =>
            _heldAll(tally, HeldFor.otherAccount),
          Face.deletedOnServer => _heldAll(tally, HeldFor.strategyDeleted),
          Face.editAccessLost => _heldAll(tally, HeldFor.accessLost),
          Face.upgradeRequired => _heldAll(tally, HeldFor.upgradeRequired),
          Face.strategyReplaced => StoreNeedsUser(tally.unsentWork, {
              ..._attentionHeld(tally),
              HeldFor.replaced: tally.setAside,
            }),
          Face.needsYou => StoreNeedsUser(tally.unsentWork, _heldOf(tally)),
        },
    };

StoreAheadOfServer heldAsRoleSays(
  StoreAheadOfServer ahead,
  StrategyRole role,
) =>
    switch ((ahead, role)) {
      (
        StoreNeedsUser(:final ops, :final held),
        RoleKnown(role: CloudRole.viewer),
      )
          when held.containsKey(HeldFor.accessLost) =>
        StoreNeedsUser(ops, {
          for (final MapEntry(:key, :value) in held.entries)
            key == HeldFor.accessLost ? HeldFor.viewOnly : key: value,
        }),
      _ => ahead,
    };

bool holdsForLostAccess(StoreAheadOfServer ahead) =>
    ahead is StoreNeedsUser && ahead.held.containsKey(HeldFor.accessLost);

HeldFor _notTakenOf(Tally tally) =>
    tally.unreadable == 0 && tally.readsRefused > 0
        ? HeldFor.resultRefused
        : HeldFor.unreadable;

StoreNeedsUser _heldAll(Tally tally, HeldFor why) =>
    StoreNeedsUser(tally.unsentWork, {why: tally.unsentWork});

Map<HeldFor, int> _heldOf(Tally tally) => switch (_attentionHeld(tally)) {
      final held when held.isEmpty => {HeldFor.refused: tally.needingYou},
      final held => held,
    };

Map<HeldFor, int> _attentionHeld(Tally tally) {
  final held = <HeldFor, int>{};
  for (final MapEntry(key: reason, value: count) in tally.attention.entries) {
    final why = switch (reason) {
      Attention.rejectedByServer => HeldFor.conflict,
      Attention.changedUnseen => HeldFor.unsentConflict,
      Attention.refusedAsPageDeleted => HeldFor.pageDeleted,
      Attention.heldPageDelete => HeldFor.pageDeleteWaits,
      Attention.failedOnServer ||
      Attention.oversized ||
      Attention.retiredFormat ||
      Attention.retriesExhausted =>
        HeldFor.refused,
      Attention.serverForgotAnswer ||
      Attention.writtenLongAgo =>
        HeldFor.cannotTell,
      Attention.waitingOnRefused => HeldFor.waitingBehind,
    };
    held[why] = (held[why] ?? 0) + count;
  }
  return held;
}

StoreAheadOfServer storeAheadOfServerIn(
  LibraryStore store,
  String strategyPublicId,
  SignedIn signedIn,
) {
  if (store.library case LibraryOpen(:final list)) {
    for (final summary in list.strategies) {
      if (summary.publicId == strategyPublicId) {
        return storeAheadOfServerOf(summary.sync, signedIn);
      }
    }
  }
  return const StoreUnverified();
}

/// The strategy, when the store refuses it for the rest of the run because its
/// rows and its queue disagree. Nothing is sent, read or saved for it, and the
/// changes it had left to send stay on disk.
StoreNeedsUser? stoppedHereIn(
  LibraryStore store,
  String strategyPublicId,
  SignedIn signedIn,
) {
  if (!store.refusedStrategies.containsKey(strategyPublicId)) return null;
  return switch (storeAheadOfServerIn(store, strategyPublicId, signedIn)) {
    StoreMatchesServer() =>
      StoreNeedsUser(0, const {HeldFor.stoppedHereAllSent: 0}),
    StoreSending(:final ops) ||
    StoreNeedsUser(:final ops) =>
      StoreNeedsUser(ops, {HeldFor.stoppedHere: ops}),
    StoreUnverified() => StoreNeedsUser(0, const {HeldFor.stoppedHere: 0}),
  };
}

bool isStoppedHere(StoreAheadOfServer? ahead) =>
    ahead is StoreNeedsUser &&
    (ahead.held.containsKey(HeldFor.stoppedHere) ||
        ahead.held.containsKey(HeldFor.stoppedHereAllSent));

bool storeChangeTouches(StoreChange change, String strategyPublicId) =>
    switch (change) {
      StrategyEdited(:final summary) ||
      StrategyRefreshed(:final summary) =>
        summary.publicId == strategyPublicId,
      LibraryEdited(:final summaries, :final removedStrategies) =>
        summaries.any((summary) => summary.publicId == strategyPublicId) ||
            removedStrategies.contains(strategyPublicId),
      StrategyRefused(strategyPublicId: final refused) =>
        refused == strategyPublicId,
      StoredResultsDropped() ||
      StoredTrashUnreadable() ||
      DraftEdited() =>
        false,
    };

StreamSubscription<StoreChange> feedStoreAheadOfServer(
  LibraryStore store,
  String strategyPublicId,
  SignedIn signedIn,
  void Function(StoreAheadOfServer ahead) note,
) {
  StoreAheadOfServer now() =>
      stoppedHereIn(store, strategyPublicId, signedIn) ??
      storeAheadOfServerIn(store, strategyPublicId, signedIn);
  note(now());
  return store.changes.listen((change) {
    switch (change) {
      case StrategyEdited(:final summary) || StrategyRefreshed(:final summary)
          when summary.publicId == strategyPublicId:
        note(storeAheadOfServerOf(summary.sync, signedIn));
      case LibraryEdited(:final summaries):
        for (final summary in summaries) {
          if (summary.publicId == strategyPublicId) {
            note(storeAheadOfServerOf(summary.sync, signedIn));
          }
        }
      case StrategyRefused(strategyPublicId: final refused)
          when refused == strategyPublicId:
        note(now());
      case StrategyEdited() ||
            StrategyRefreshed() ||
            StrategyRefused() ||
            StoredResultsDropped() ||
            StoredTrashUnreadable() ||
            DraftEdited():
        break;
    }
  });
}
