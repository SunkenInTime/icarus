import 'dart:math' show min;

import 'package:icarus/strategy/store_save_facts.dart';

sealed class StoreSyncFace {
  const StoreSyncFace();
}

final class AllOnServer extends StoreSyncFace {
  const AllOnServer();

  @override
  bool operator ==(Object other) => other is AllOnServer;

  @override
  int get hashCode => (AllOnServer).hashCode;

  @override
  String toString() => 'AllOnServer';
}

final class StillTyping extends StoreSyncFace {
  const StillTyping();

  @override
  bool operator ==(Object other) => other is StillTyping;

  @override
  int get hashCode => (StillTyping).hashCode;

  @override
  String toString() => 'StillTyping';
}

final class SendingWork extends StoreSyncFace {
  const SendingWork(this.changes);

  final int changes;

  @override
  bool operator ==(Object other) =>
      other is SendingWork && other.changes == changes;

  @override
  int get hashCode => Object.hash(SendingWork, changes);

  @override
  String toString() => 'SendingWork($changes)';
}

final class WaitingOffline extends StoreSyncFace {
  const WaitingOffline(this.changes);

  final int changes;

  @override
  bool operator ==(Object other) =>
      other is WaitingOffline && other.changes == changes;

  @override
  int get hashCode => Object.hash(WaitingOffline, changes);

  @override
  String toString() => 'WaitingOffline($changes)';
}

final class AnswerUnknown extends StoreSyncFace {
  const AnswerUnknown(this.changes);

  final int changes;

  @override
  bool operator ==(Object other) =>
      other is AnswerUnknown && other.changes == changes;

  @override
  int get hashCode => Object.hash(AnswerUnknown, changes);

  @override
  String toString() => 'AnswerUnknown($changes)';
}

final class HeldForYou extends StoreSyncFace {
  HeldForYou(Map<HeldFor, int> held)
      : held = Map.unmodifiable({
          for (final why in HeldFor.values)
            if (held.containsKey(why)) why: held[why]!,
        });

  final Map<HeldFor, int> held;

  HeldFor get leading => held.keys.first;

  int get changes => held.values.fold(0, (sum, count) => sum + count);

  @override
  bool operator ==(Object other) =>
      other is HeldForYou &&
      other.held.length == held.length &&
      held.entries.every((entry) => other.held[entry.key] == entry.value);

  @override
  int get hashCode => Object.hashAll([
        for (final MapEntry(:key, :value) in held.entries) ...[key, value],
      ]);

  @override
  String toString() => 'HeldForYou($held)';
}

final class AwaitingRead extends StoreSyncFace {
  const AwaitingRead(this.changes);

  final int changes;

  @override
  bool operator ==(Object other) =>
      other is AwaitingRead && other.changes == changes;

  @override
  int get hashCode => Object.hash(AwaitingRead, changes);

  @override
  String toString() => 'AwaitingRead($changes)';
}

final class ServerBehind extends StoreSyncFace {
  const ServerBehind(this.changes);

  final int changes;

  @override
  bool operator ==(Object other) =>
      other is ServerBehind && other.changes == changes;

  @override
  int get hashCode => Object.hash(ServerBehind, changes);

  @override
  String toString() => 'ServerBehind($changes)';
}

final class SavingStopped extends StoreSyncFace {
  const SavingStopped();

  @override
  bool operator ==(Object other) => other is SavingStopped;

  @override
  int get hashCode => (SavingStopped).hashCode;

  @override
  String toString() => 'SavingStopped';
}

final class SendingStopped extends StoreSyncFace {
  const SendingStopped();

  @override
  bool operator ==(Object other) => other is SendingStopped;

  @override
  int get hashCode => (SendingStopped).hashCode;

  @override
  String toString() => 'SendingStopped';
}

final class CannotTellYet extends StoreSyncFace {
  const CannotTellYet();

  @override
  bool operator ==(Object other) => other is CannotTellYet;

  @override
  int get hashCode => (CannotTellYet).hashCode;

  @override
  String toString() => 'CannotTellYet';
}

enum CloudSession { ready, offline, needsSignIn, starting }

final class StoreSyncFacts {
  const StoreSyncFacts({
    this.storeStopped = false,
    this.sendingStopped = false,
    this.writeUnconfirmed = false,
    this.workUnreadable = false,
    this.upgradeRequired = false,
    this.open,
    this.serverBehind = false,
    this.canvasAheadOfStore = false,
    this.typing = false,
    this.elsewhere = const [],
    this.uploadsWaiting = 0,
    this.uploadsFailed = 0,
    this.queuesLoaded = true,
    this.connected = true,
    this.session = CloudSession.ready,
    this.showsCopy = false,
    this.pageBack = 0,
  });

  final bool storeStopped;
  final bool sendingStopped;
  final bool writeUnconfirmed;
  final bool workUnreadable;
  final bool upgradeRequired;
  final StoreAheadOfServer? open;
  final bool serverBehind;
  final bool canvasAheadOfStore;
  final bool typing;
  final List<StoreAheadOfServer> elsewhere;
  final int uploadsWaiting;
  final int uploadsFailed;
  final bool queuesLoaded;
  final bool connected;
  final CloudSession session;
  final bool showsCopy;
  final int? pageBack;
}

StoreSyncFace storeSyncFaceOf(StoreSyncFacts facts) {
  if (facts.storeStopped) return const SavingStopped();
  if (facts.sendingStopped &&
      !facts.canvasAheadOfStore &&
      !facts.typing &&
      !facts.writeUnconfirmed &&
      !facts.workUnreadable &&
      facts.pageBack != null &&
      facts.queuesLoaded) {
    return const SendingStopped();
  }
  final open = facts.open;
  final openOps = switch (open) {
    StoreSending(:final ops) || StoreNeedsUser(:final ops) => ops,
    StoreMatchesServer() || StoreUnverified() || null => 0,
  };
  final held = <HeldFor, int>{};
  void hold(HeldFor why, int count) => held[why] = (held[why] ?? 0) + count;
  if (facts.writeUnconfirmed) hold(HeldFor.notConfirmedHere, 0);
  if (facts.workUnreadable ||
      (facts.pageBack == null && !isStoppedHere(open))) {
    hold(HeldFor.unreadable, 0);
  }
  if (facts.upgradeRequired) hold(HeldFor.upgradeRequired, openOps);
  if (open case StoreNeedsUser(:final held)) {
    for (final MapEntry(key: why, value: count) in held.entries) {
      switch (why) {
        case HeldFor.pageDeleted when (facts.pageBack ?? 0) > 0:
          final back = min(facts.pageBack!, count);
          hold(HeldFor.pageBack, back);
          if (count > back) hold(HeldFor.pageDeleted, count - back);
        case _:
          hold(why, count);
      }
    }
  }
  if (facts.uploadsFailed > 0)
    hold(HeldFor.picturesFailed, facts.uploadsFailed);
  for (final other in facts.elsewhere.whereType<StoreNeedsUser>()) {
    hold(HeldFor.elsewhere, other.ops);
  }
  if (held.isNotEmpty) return HeldForYou(held);
  if (!facts.connected ||
      facts.session == CloudSession.offline ||
      facts.showsCopy) {
    return WaitingOffline(openOps + facts.uploadsWaiting);
  }
  if (facts.session == CloudSession.needsSignIn) {
    return HeldForYou({HeldFor.signInAgain: openOps});
  }
  if (facts.typing) return const StillTyping();
  if (open case StoreSending(:final ops, how: SendingHow.answerUnknown)) {
    return AnswerUnknown(ops);
  }
  if (open case StoreSending(:final ops)
      when facts.serverBehind && !facts.canvasAheadOfStore) {
    return ServerBehind(ops);
  }
  if (open case StoreSending(:final ops, how: SendingHow.awaitingRead)
      when !facts.canvasAheadOfStore && facts.uploadsWaiting == 0) {
    return AwaitingRead(ops);
  }
  if (facts.canvasAheadOfStore ||
      open is StoreSending ||
      facts.uploadsWaiting > 0 ||
      facts.elsewhere.any((other) => other is StoreSending)) {
    return SendingWork(openOps + facts.uploadsWaiting);
  }
  if (open is StoreUnverified ||
      !facts.queuesLoaded ||
      facts.session == CloudSession.starting) {
    return const CannotTellYet();
  }
  return const AllOnServer();
}

enum HeldAction {
  discardMine,
  dontSend,
  discardPageBack,
  discardViewOnly,
  discardSetAside,
  retryPictures,
}

List<HeldAction> heldActionsOf(
  Map<HeldFor, int> held, {
  int? givesUp = 0,
}) =>
    [
      if (held.containsKey(HeldFor.conflict))
        HeldAction.discardMine
      else if (held.containsKey(HeldFor.unsentConflict))
        HeldAction.dontSend,
      if (held.containsKey(HeldFor.pageBack)) HeldAction.discardPageBack,
      if (held.containsKey(HeldFor.viewOnly) && (givesUp ?? 0) > 0)
        HeldAction.discardViewOnly,
      if ((held[HeldFor.replaced] ?? 0) > 0) HeldAction.discardSetAside,
      if (held.containsKey(HeldFor.picturesFailed)) HeldAction.retryPictures,
    ];
