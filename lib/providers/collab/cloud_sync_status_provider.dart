import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/l10n/l10n.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/client_upgrade_required_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart'
    show strategyPageSessionProvider;
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/strategy/store_choices.dart';
import 'package:icarus/strategy/local_draft.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_source.dart'
    show StoreOwned, storeOwnedProvider;
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_page_models.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        Account,
        CloudUnverified,
        KeptInCloud,
        LibraryOpen,
        LibraryStore,
        OwnedBy,
        RoleUnknown,
        SignedInAs,
        StoreChange,
        StrategyRole;

enum CloudSyncStatus { synced, editing, syncing, offline, attention }

/// Whether some cloud work may not be on this device: an outbox could not be
/// read, or a write to it could not be confirmed. That work may live only in
/// memory, so this outranks every other sync state, the server refusing this
/// build included: nothing may suggest throwing the session away.
final cloudWorkDurabilityUncertainProvider = Provider<bool>((ref) {
  final opQueueState = ref.watch(strategyOpQueueProvider);
  final mediaQueueState = ref.watch(cloudMediaUploadQueueProvider);
  return opQueueState.loadIssues.isNotEmpty ||
      opQueueState.hasDurabilityFailure ||
      mediaQueueState.loadIssues.isNotEmpty ||
      mediaQueueState.durabilityError != null;
});

/// Where the cloud session stands, for the chip: null when there is no
/// session state to read (a build without auth, as in some tests), which
/// leaves the chip to the socket and the queues.
final _sessionStatusForSyncProvider = Provider<ConvexAuthStatus?>((ref) {
  try {
    return ref.watch(authProvider.select((auth) => auth.convexAuthStatus));
  } catch (_) {
    return null;
  }
});

/// The copy on this computer the editor is drawing instead of the server's
/// answer, and when that page was last matched with the server (null when
/// unknown). Null while the editor shows live answers.
final editorShownCopyProvider = Provider<({DateTime? copiedAt})?>((ref) {
  final snapshot = ref.watch(remoteEditorSnapshotProvider).valueOrNull;
  if (snapshot == null) return null;
  final page = snapshot.activePage;
  if (!snapshot.shell.fromCopy && !(page?.fromCopy ?? false)) return null;
  return (copiedAt: page?.copiedAt);
});

typedef StoreStrategyWork = ({
  String strategyId,
  String name,
  StoreAheadOfServer ahead,
});

final storeAccountWorkProvider =
    NotifierProvider<StoreAccountWork, List<StoreStrategyWork>>(
  StoreAccountWork.new,
);

class StoreAccountWork extends Notifier<List<StoreStrategyWork>> {
  @override
  List<StoreStrategyWork> build() {
    final store = switch (ref.watch(libraryStoreProvider)) {
      LibraryStoreReady(:final store) => store,
      _ => null,
    };
    if (store == null) return const [];
    final subject = ref.watch(authProvider.select((auth) => auth.user?.id));
    if (subject == null || subject.isEmpty) return const [];
    final account = Account(subject);
    var roles = const <String, StrategyRole>{};
    var closed = false;
    List<StoreStrategyWork> seen() => [
          for (final work in _workIn(store, account))
            (
              strategyId: work.strategyId,
              name: work.name,
              ahead: heldAsRoleSays(
                work.ahead,
                roles[work.strategyId] ?? const RoleUnknown(),
              ),
            ),
        ];
    void show() {
      final now = seen();
      if (!listEquals(now, state)) state = now;
    }

    final readRoles = Rerun(() async {
      final lost = [
        for (final work in _workIn(store, account))
          if (holdsForLostAccess(work.ahead)) work.strategyId,
      ];
      final now = <String, StrategyRole>{};
      for (final strategyId in lost) {
        if (await storedRoleOf(store, account, strategyId) ?? roles[strategyId]
            case final role?) {
          now[strategyId] = role;
        }
      }
      if (closed || mapEquals(now, roles)) return;
      roles = now;
      show();
    });
    bool readsRoleFor(StoreChange change) => _workIn(store, account).any(
          (work) =>
              holdsForLostAccess(work.ahead) &&
              storeChangeTouches(change, work.strategyId),
        );
    final changes = store.changes.listen((change) {
      show();
      if (readsRoleFor(change)) readRoles();
    });
    ref.onDispose(() {
      closed = true;
      unawaited(changes.cancel());
    });
    final first = _workIn(store, account);
    if (first.any((work) => holdsForLostAccess(work.ahead))) readRoles();
    return first;
  }

  static List<StoreStrategyWork> _workIn(LibraryStore store, Account account) {
    final library = store.library;
    if (library is! LibraryOpen) return const [];
    return [
      for (final summary in library.list.strategies)
        if (summary.sync
            case KeptInCloud(owner: OwnedBy(account: final owner)) ||
                CloudUnverified(owner: OwnedBy(account: final owner))
            when owner == account)
          if (stoppedHereIn(store, summary.publicId, SignedInAs(account)) ??
                  storeAheadOfServerOf(summary.sync, SignedInAs(account))
              case final ahead
              when ahead is StoreSending || ahead is StoreNeedsUser)
            (strategyId: summary.publicId, name: summary.name, ahead: ahead),
    ];
  }
}

StoreAheadOfServer? viewOnlyIn(
  List<StoreStrategyWork> work,
  String? strategyId,
) =>
    [
      for (final work in work)
        if (work.strategyId == strategyId)
          if (work.ahead case final StoreNeedsUser held
              when held.held.containsKey(HeldFor.viewOnly))
            held,
    ].firstOrNull;

final storeSyncFaceProvider = Provider<StoreSyncFace?>((ref) {
  final owned = ref.watch(
    strategySaveStateProvider.select((state) => state.storeOwned),
  );
  if (owned == null) {
    final openId =
        ref.watch(strategyProvider.select((state) => state.strategyId));
    return [
      for (final work in ref.watch(storeAccountWorkProvider))
        if (work.strategyId == openId && isStoppedHere(work.ahead))
          HeldForYou((work.ahead as StoreNeedsUser).held),
    ].firstOrNull;
  }
  return storeSyncFaceOf(ref.watch(storeSyncFactsProvider));
});

final storeSendingStoppedProvider = Provider<bool>(
  (ref) => storeSyncFaceOf(ref.watch(storeSyncFactsProvider)) is SendingStopped,
);

final storeSyncFactsProvider = Provider<StoreSyncFacts>((ref) {
  final owned = ref.watch(
    strategySaveStateProvider.select((state) => state.storeOwned),
  );
  final opQueue = ref.watch(strategyOpQueueProvider);
  final media = ref.watch(cloudMediaUploadQueueProvider);
  final openId =
      ref.watch(strategyProvider.select((state) => state.strategyId));
  final sessionStatus = ref.watch(_sessionStatusForSyncProvider);
  final accountWork = ref.watch(storeAccountWorkProvider);
  return StoreSyncFacts(
    storeStopped: ref.watch(libraryStoreStoppedProvider) != null,
    sendingStopped: ref.watch(senderRunProvider) is SenderStopped,
    writeUnconfirmed:
        opQueue.hasDurabilityFailure || media.durabilityError != null,
    workUnreadable:
        opQueue.loadIssues.isNotEmpty || media.loadIssues.isNotEmpty,
    upgradeRequired: ref.watch(clientUpgradeRequiredProvider),
    open: viewOnlyIn(accountWork, openId) ?? owned?.storeAheadOfServer,
    serverBehind: ref.watch(
      storeStuckOnClockProvider.select((stuck) => stuck.contains(openId)),
    ),
    canvasAheadOfStore: owned?.canvasAheadOfStore ?? false,
    typing: ref.watch(textDraftProvider.select((drafts) => drafts.isNotEmpty)),
    elsewhere: [
      for (final work in accountWork)
        if (work.strategyId != openId && !isStoppedHere(work.ahead)) work.ahead,
      if (opQueue.stillMoving.needsAttention)
        StoreNeedsUser(opQueue.stillMoving.workCount, {
          HeldFor.elsewhere: opQueue.stillMoving.workCount,
        })
      else if (opQueue.stillMoving.hasWork)
        StoreSending(opQueue.stillMoving.workCount),
    ],
    uploadsWaiting: media.jobs.where((job) => !job.isFailed).length,
    uploadsFailed: media.jobs.where((job) => job.isFailed).length,
    queuesLoaded: opQueue.durableLoaded && media.durableLoaded,
    connected: ref.watch(convexConnectionProvider).valueOrNull ?? true,
    session: switch (sessionStatus) {
      ConvexAuthStatus.offline => CloudSession.offline,
      ConvexAuthStatus.incident => CloudSession.needsSignIn,
      ConvexAuthStatus.ready || null => CloudSession.ready,
      _ => CloudSession.starting,
    },
    showsCopy: ref.watch(editorShownCopyProvider) != null,
    pageBack: switch (ref.watch(storePageBackProvider)) {
      AsyncData(:final value) => value,
      _ => 0,
    },
  );
});

final class StoreFact<T> {
  StoreFact({
    required Stream<Object?> changes,
    required Future<T> Function() read,
    required bool Function(T before, T now) same,
  })  : _read = read,
        _same = same {
    _watching = changes.listen((_) => _reread());
    _reread();
  }

  final Future<T> Function() _read;
  final bool Function(T before, T now) _same;
  late final StreamSubscription<Object?> _watching;
  late final _reread = Rerun(() async {
    final now = await _read();
    if (_closed || (_hasValue && _same(_last as T, now))) return;
    _hasValue = true;
    _last = now;
    _values.add(now);
  });
  final _values = StreamController<T>.broadcast();
  var _closed = false;
  var _hasValue = false;
  T? _last;

  Stream<T> get values => _values.stream;

  bool get settled => _hasValue && !_reread.running;

  T get value => _last as T;

  Future<bool> get whenSettled async {
    while (_reread.running) {
      await _reread.idle;
    }
    return _hasValue;
  }

  void close() {
    _closed = true;
    unawaited(_watching.cancel());
    unawaited(_values.close());
  }
}

StoreFact<T> storeFactOf<T>(
  Ref ref,
  StoreOwned owned,
  Future<T> Function() read, {
  required bool Function(T before, T now) same,
}) {
  ref.watch(draftSwitchedProvider);
  final fact = StoreFact<T>(
    changes: owned.store.changes.where(
      (change) =>
          storeChangeTouches(change, owned.strategyId) ||
          draftChangeTouches(change, owned),
    ),
    read: read,
    same: same,
  );
  ref.onDispose(fact.close);
  return fact;
}

Stream<Set<String>?> _storeRows(
  Ref ref,
  Future<Set<String>?> Function(StoreOwned owned) read,
) {
  final owned = ref.watch(storeOwnedProvider);
  if (owned == null) return Stream.value(const {});
  return storeFactOf(ref, owned, () => read(owned), same: sameRows).values;
}

bool sameRows(Set<String>? before, Set<String>? now) =>
    before == null || now == null ? before == now : setEquals(before, now);

final storeUndoBlockedProvider = Provider<StoreFact<Set<String>?>?>((ref) {
  final owned = ref.watch(storeOwnedProvider);
  if (owned == null || owned.account == null) return null;
  return storeFactOf(
    ref,
    owned,
    () => undoBlockedRows(owned.store, owned.strategyId),
    same: sameRows,
  );
});

final storeWorkPagesProvider = StreamProvider<Set<String>?>(
  (ref) => _storeRows(
    ref,
    (owned) => pagesWithStoreWork(owned.store, owned.strategyId),
  ),
);

final storeHeldGoneProvider = StreamProvider.autoDispose<Set<String>?>(
  (ref) => _storeRows(
    ref,
    (owned) => heldGone(owned.store, owned.strategyId),
  ),
);
final storePageBackProvider = StreamProvider<int?>((ref) {
  final owned = ref.watch(storeOwnedProvider);
  if (owned == null) return Stream.value(0);
  return storeFactOf(
    ref,
    owned,
    () => pageBackWork(owned.store, owned.strategyId),
    same: (before, now) => before == now,
  ).values;
});

typedef AccountStrategy = ({String strategyId, String accountId});

final storeHeldFromServerProvider =
    StreamProvider.autoDispose.family<int?, AccountStrategy>((ref, held) {
  final LibraryStore store;
  switch (ref.watch(libraryStoreProvider)) {
    case LibraryStoreReady(store: final ready):
      store = ready;
    case LibraryStoreOff():
      return Stream.value(0);
    case LibraryStoreOpening() ||
          LibraryStoreClosed() ||
          LibraryStoreHeldElsewhere() ||
          LibraryStoreRefused() ||
          LibraryStoreTooSmall() ||
          LibraryStoreStopped():
      return Stream.value(null);
  }
  final fact = StoreFact<int?>(
    changes: store.changes
        .where((change) => storeChangeTouches(change, held.strategyId)),
    read: () => heldFromServer(store, Account(held.accountId), held.strategyId),
    same: (before, now) => before == now,
  );
  ref.onDispose(fact.close);
  return fact.values;
});

CloudSyncStatus cloudSyncStatusOf(StoreSyncFace face) => switch (face) {
      AllOnServer() => CloudSyncStatus.synced,
      StillTyping() => CloudSyncStatus.editing,
      SendingWork() ||
      AnswerUnknown() ||
      AwaitingRead() ||
      CannotTellYet() =>
        CloudSyncStatus.syncing,
      WaitingOffline() => CloudSyncStatus.offline,
      HeldForYou() ||
      ServerBehind() ||
      SavingStopped() ||
      SendingStopped() =>
        CloudSyncStatus.attention,
    };

typedef _QueueFacts = ({
  bool needsAttention,
  String? error,
  bool isSending,
  bool hasWorkWaiting,
  bool durableLoaded,
});

final cloudSyncStatusProvider = Provider<CloudSyncStatus>((ref) {
  if (ref.watch(storeSyncFaceProvider) case final face?) {
    return cloudSyncStatusOf(face);
  }
  final saveState = ref.watch(strategySaveStateProvider);
  final opQueueState = ref.watch(strategyOpQueueProvider);
  return _cloudSyncStatus(ref, saveState, (
    needsAttention: opQueueState.needsAttention ||
        opQueueState.accountOutbox.needsAttention,
    error: saveState.cloudSyncError,
    isSending: saveState.isSaving || saveState.hasPendingCloudSync,
    hasWorkWaiting: opQueueState.accountOutbox.hasWork,
    durableLoaded: opQueueState.durableLoaded,
  ));
});

CloudSyncStatus _cloudSyncStatus(
  Ref ref,
  StrategySaveState saveState,
  _QueueFacts queue,
) {
  final mediaQueueState = ref.watch(cloudMediaUploadQueueProvider);
  final strategy = ref.watch(strategyProvider);
  final activeMediaJobs = mediaQueueState.jobsForStrategy(
    strategy.source == StrategySource.cloud ? strategy.strategyId : null,
  );
  final accountMediaErrorCount =
      mediaQueueState.jobs.where((job) => job.isFailed).length;
  final hasTextDrafts = ref.watch(
    textDraftProvider.select((drafts) => drafts.isNotEmpty),
  );
  final isConnected = ref.watch(convexConnectionProvider).valueOrNull ?? true;
  final sessionStatus = ref.watch(_sessionStatusForSyncProvider);

  if (ref.watch(libraryStoreStoppedProvider) != null) {
    return CloudSyncStatus.attention;
  }
  if (ref.watch(cloudWorkDurabilityUncertainProvider)) {
    return CloudSyncStatus.attention;
  }
  // The server refuses this build: nothing syncs until it is reloaded or
  // updated, whatever the queue holds.
  if (ref.watch(clientUpgradeRequiredProvider)) {
    return CloudSyncStatus.attention;
  }
  if (queue.needsAttention ||
      saveState.mediaSyncErrorCount > 0 ||
      accountMediaErrorCount > 0) {
    return CloudSyncStatus.attention;
  }
  // The socket can be back while the session is still offline, waiting on
  // a retry: nothing syncs until the session is ready again.
  if (!isConnected || sessionStatus == ConvexAuthStatus.offline) {
    return CloudSyncStatus.offline;
  }
  // Drawn from this computer's copy, because a read went unanswered: the
  // server hasn't confirmed what is on screen, so nothing is "Synced".
  if (ref.watch(editorShownCopyProvider) != null) {
    return CloudSyncStatus.offline;
  }
  // The session needs the user (expired, or refused by the server).
  if (sessionStatus == ConvexAuthStatus.incident) {
    return CloudSyncStatus.attention;
  }
  if (queue.error != null) {
    return CloudSyncStatus.attention;
  }
  if (hasTextDrafts) {
    return CloudSyncStatus.editing;
  }
  if (queue.isSending ||
      saveState.hasPendingMediaSync ||
      activeMediaJobs.isNotEmpty ||
      queue.hasWorkWaiting ||
      mediaQueueState.jobs.isNotEmpty ||
      !queue.durableLoaded ||
      !mediaQueueState.durableLoaded) {
    return CloudSyncStatus.syncing;
  }
  // Synced is a promise the work is on the server, which only a ready
  // session can keep.
  if (sessionStatus != null && sessionStatus != ConvexAuthStatus.ready) {
    return CloudSyncStatus.syncing;
  }
  return CloudSyncStatus.synced;
}

/// How many outbox records of the open cloud strategy, for the signed-in
/// account, hold changes that have not landed.
final openStrategyUnsentChangesProvider = Provider<int>((ref) {
  final strategy = ref.watch(strategyProvider);
  if (strategy.source != StrategySource.cloud) return 0;
  final owned = ref.watch(
    strategySaveStateProvider.select((state) => state.storeOwned),
  );
  if (owned != null) {
    return switch (owned.storeAheadOfServer) {
      StoreSending(:final ops) || StoreNeedsUser(:final ops) => ops,
      StoreMatchesServer() || StoreUnverified() => 0,
    };
  }
  return ref.watch(strategyOpQueueProvider.select(
    (queue) =>
        queue
            .accountOutbox.strategies[strategy.strategyId]?.unsentRecordCount ??
        0,
  ));
});

/// The sync status while offline, with [waiting] changes saved on this
/// computer that have not reached the server.
String offlineSyncLabel(AppLocalizations l10n, int waiting) => waiting == 0
    ? l10n.syncStatusOfflineNothingWaiting
    : l10n.syncStatusOfflineChangesSaved(waiting);

final storeConflictRowsProvider = Provider<List<ConflictRow>>((ref) {
  final drawn = ref.watch(remoteEditorSnapshotProvider).valueOrNull;
  if (drawn == null) return const [];
  return conflictRowsAsDrawn(
    ref.read(remoteEditorSnapshotProvider.notifier).storeReadOf(drawn),
    ref.watch(
      strategyPageSessionProvider.select((state) => state.activePageId),
    ),
  );
});

final storeKeepProvider =
    Provider<Future<KeepOutcome> Function(List<ConflictRow> rows)>(
  (ref) => (rows) async {
    final owned = ref.read(storeOwnedProvider);
    if (owned == null) return const KeepNotSaved('the store owns no strategy');
    return ref.read(storeOwnedProvider.notifier).inTurn(
          () => putMineBack(owned.store, owned.reader, owned.strategyId, rows),
        );
  },
);
