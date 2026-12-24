import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icarus/collab/cloud_sync_error_message.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/library_store/old_work_move.dart'
    show OldOutbox, OldRecordsGone, OldRecordsNotRemoved, OldRecordsRemoved;
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/services/app_error_reporter.dart';

class StrategyOutboxSession {
  const StrategyOutboxSession({
    required this.accountId,
    required this.isReady,
    required this.hasAuthIncident,
  });

  final String? accountId;
  final bool isReady;
  final bool hasAuthIncident;
}

final strategyOutboxSessionProvider = Provider<StrategyOutboxSession>((ref) {
  final auth = ref.watch(authProvider);
  return StrategyOutboxSession(
    accountId: auth.user?.id,
    isReady: auth.isAuthenticated && auth.isConvexUserReady,
    hasAuthIncident: auth.hasActiveAuthIncident,
  );
});

class StrategyOutboxSummary {
  const StrategyOutboxSummary({
    required this.strategyPublicId,
    required this.queuedCount,
    required this.inFlightCount,
    required this.pausedCount,
    required this.attentionCount,
    required this.successorCount,
    this.reason,
  });

  final String strategyPublicId;
  final int queuedCount;
  final int inFlightCount;
  final int pausedCount;
  final int attentionCount;
  final int successorCount;
  final String? reason;

  int get workCount =>
      queuedCount +
      inFlightCount +
      pausedCount +
      attentionCount +
      successorCount;
  bool get hasRunnableWork => queuedCount > 0 || inFlightCount > 0;
  bool get needsAttention => pausedCount > 0 || attentionCount > 0;

  /// How many outbox records hold changes that have not landed: one per
  /// item, however many edits to it are waiting.
  int get unsentRecordCount =>
      queuedCount + inFlightCount + pausedCount + attentionCount;
}

class AccountStrategyOutboxSummary {
  const AccountStrategyOutboxSummary({
    this.accountId,
    this.strategies = const <String, StrategyOutboxSummary>{},
    this.deletedStrategies = const <String, int>{},
  });

  final String? accountId;

  /// Work that can still reach the server, by strategy.
  final Map<String, StrategyOutboxSummary> strategies;

  /// Unsent changes to strategies the server no longer has, counted by
  /// strategy. They wait for the user to discard them and never count as
  /// work, syncing, or attention for the strategies that still exist.
  final Map<String, int> deletedStrategies;

  int get workCount => strategies.values.fold<int>(
        0,
        (total, strategy) => total + strategy.workCount,
      );
  int get strategyCount => strategies.length;
  bool get hasWork => workCount > 0;
  bool get hasRunnableWork =>
      strategies.values.any((strategy) => strategy.hasRunnableWork);
  bool get needsAttention =>
      strategies.values.any((strategy) => strategy.needsAttention);
}

class StrategyOpQueueState {
  const StrategyOpQueueState({
    this.accountId,
    this.loadIssues = const <DurableOutboxLoadIssue>[],
    this.durableLoaded = false,
    this.hasDurabilityFailure = false,
    this.lastError,
    this.accountOutbox = const AccountStrategyOutboxSummary(),
    AccountStrategyOutboxSummary? stillMoving,
  }) : stillMoving = stillMoving ?? accountOutbox;

  final String? accountId;
  final List<DurableOutboxLoadIssue> loadIssues;
  final bool durableLoaded;
  final bool hasDurabilityFailure;
  final String? lastError;
  final AccountStrategyOutboxSummary accountOutbox;

  /// [accountOutbox] without the records in [loadIssues]: those stay where
  /// they are, so they are neither being sent nor waiting for the user.
  final AccountStrategyOutboxSummary stillMoving;

  bool get needsAttention => loadIssues.isNotEmpty || hasDurabilityFailure;

  bool get outboxIsReliable =>
      durableLoaded && loadIssues.isEmpty && !hasDurabilityFailure;
}

const unreadableOutboxMessage =
    'The cloud outbox contains unreadable saved work.';

const _unverifiedOutboxMessage =
    'Cloud work could not be verified in the durable outbox.';

final strategyOpQueueProvider =
    NotifierProvider<StrategyOpQueueNotifier, StrategyOpQueueState>(
  StrategyOpQueueNotifier.new,
);

class StrategyOpQueueNotifier extends Notifier<StrategyOpQueueState>
    implements OldOutbox {
  bool _isDisposed = false;
  late DurableStrategyOutboxStore _store;
  Map<String, DurableOutboxRecord> _recordsByStorageKey = {};
  final Set<String> _unverifiedStorageKeys = {};
  final Map<String, DurableOutboxRecord> _unverifiedRecords = {};
  List<DurableOutboxLoadIssue> _loadIssues = const [];
  String? _accountId;
  String? _writeError;
  Future<void> _writeTail = Future<void>.value();
  bool _connected = false;
  int _disconnects = 0;

  int? get liveStamp => _connected ? _disconnects : null;

  @override
  StrategyOpQueueState build() {
    _isDisposed = false;
    _store = ref.read(durableStrategyOutboxStoreProvider);
    final loaded = _store.load();
    _recordsByStorageKey = _holdIncompletePageCopies({
      for (final record in loaded.records)
        record.storageKey: _retiredAsAttention(_resumedAfterUpgrade(record)),
    });
    _loadIssues = loaded.issues;
    ref.onDispose(() {
      _isDisposed = true;
    });
    ref.listen<StrategyOutboxSession>(strategyOutboxSessionProvider,
        (previous, next) {
      if (previous?.accountId != next.accountId) {
        setCurrentAccount(next.accountId);
      }
    });
    void connectionIs(bool connected) {
      if (_connected && !connected) _disconnects++;
      _connected = connected;
    }

    ref.listen<bool>(
      convexConnectionSnapshotProvider,
      (_, next) => connectionIs(next),
      onError: (_, __) => connectionIs(false),
      fireImmediately: true,
    );
    _accountId = ref.read(strategyOutboxSessionProvider).accountId;
    return _stateNow();
  }

  /// [record] waiting in attention when it holds a lineup change in the
  /// cloud format before one row per lineup, whatever state an older build
  /// left it in (queued, paused, refused for another reason). It can never
  /// be sent; in attention it is shown, with its reason, and nothing but the
  /// user's discard removes it: reconciling the canvas's work never touches
  /// attention. Like [_resumedAfterUpgrade], only the copy in memory changes.
  static DurableOutboxRecord _retiredAsAttention(DurableOutboxRecord record) {
    if (!record.isRetiredLineup ||
        (record.status == DurableOutboxStatus.attention &&
            record.lastError == retiredLineupOpMessage)) {
      return record;
    }
    return record.copyWith(
      status: DurableOutboxStatus.attention,
      lastError: retiredLineupOpMessage,
    );
  }

  /// [record] as this build sends it. Work a build the server refused kept
  /// failing through no fault of its own, and may have been paused for it;
  /// it goes back in the queue with no failures counted. Only the copy in
  /// memory changes: the next write of the record saves it, and until then
  /// every start resumes it again.
  static DurableOutboxRecord _resumedAfterUpgrade(DurableOutboxRecord record) {
    if (record.isRetiredLineup ||
        !isClientUpgradeRequiredReason(record.lastError) ||
        (record.status != DurableOutboxStatus.paused &&
            record.status != DurableOutboxStatus.queued)) {
      return record;
    }
    return record.copyWith(
      status: DurableOutboxStatus.queued,
      pending: PendingOp(
        op: record.pending.op,
        clientId: record.pending.clientId,
        lastAttemptAt: record.pending.lastAttemptAt,
      ),
      clearError: true,
    );
  }

  @visibleForTesting
  void setCurrentAccount(String? accountId) {
    _accountId = accountId;
    _publish();
  }

  @override
  List<DurableOutboxRecord> workFor(
    String strategyPublicId, {
    required String accountId,
  }) =>
      [
        for (final record in _recordsByStorageKey.values)
          if (record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId)
            record,
      ];

  @override
  Set<String> strategiesWithWork({required String accountId}) => {
        for (final record in _recordsByStorageKey.values)
          if (record.accountId == accountId) record.strategyPublicId,
      };

  @override
  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> records) =>
      _serializeWrite(() async {
        final removed = <String>{};
        try {
          for (final record in records) {
            final current = _recordsByStorageKey[record.storageKey];
            if (current == null ||
                current.pending.op.opId != record.pending.op.opId ||
                current.successorPending?.op.opId !=
                    record.successorPending?.op.opId) {
              continue;
            }
            await _store.remove(record.storageKey);
            _recordsByStorageKey.remove(record.storageKey);
            removed.add(record.storageKey);
          }
        } catch (error, stackTrace) {
          log('Old outbox records were not removed: $error',
              name: 'strategy_outbox', error: error, stackTrace: stackTrace);
          return OldRecordsNotRemoved('$error');
        } finally {
          _loadIssues = [
            for (final issue in _loadIssues)
              if (!removed.contains(issue.storageKey)) issue,
          ];
          _publish();
        }
        return const OldRecordsGone();
      });

  @override
  void leaveUnmoved(List<DurableOutboxRecord> records, String why) {
    final known = {for (final issue in _loadIssues) issue.storageKey};
    final left = [
      for (final record in records)
        if (!known.contains(record.storageKey))
          DurableOutboxLoadIssue(storageKey: record.storageKey, error: why),
    ];
    if (left.isEmpty) return;
    AppErrorReporter.reportError(
      '${left.length} old outbox record(s) stay in the old outbox: $why',
      source: 'strategy_op_queue:not_moved',
      promptUser: false,
    );
    _loadIssues = [..._loadIssues, ...left];
    _publish();
  }

  bool holdsWorkFor(String strategyPublicId, {required String? accountId}) =>
      !state.durableLoaded ||
      state.hasDurabilityFailure ||
      [..._recordsByStorageKey.values, ..._unverifiedRecords.values].any(
          (record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId);

  /// Drops [accountId]'s changes to [strategyPublicId] that are waiting,
  /// after the server refused that account the strategy and the user chose
  /// to discard them. A change being sent right now is left to its answer:
  /// it may have landed. Returns whether every one was removed.
  Future<bool> discardUnsendableWork(
    String strategyPublicId, {
    required String accountId,
  }) async {
    var removedAll = false;
    await _serializeWrite(() async {
      final storageKeys = _recordsByStorageKey.values
          .where((record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId &&
              record.status != DurableOutboxStatus.inFlight)
          .map((record) => record.storageKey)
          .toList(growable: false);
      try {
        for (final storageKey in storageKeys) {
          await _removeRecordByStorageKey(storageKey);
        }
        removedAll = true;
        _writeError = null;
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
      }
      _publish();
    });
    return removedAll;
  }

  /// Drops every outbox record of [strategyPublicId] for the current
  /// account: a strategy the server no longer has, discarded by the user,
  /// or one they deleted on this device.
  Future<void> discardDeletedStrategy(String strategyPublicId) {
    return _serializeWrite(() async {
      final accountId = state.accountId;
      if (accountId == null) return;
      final storageKeys = _recordsByStorageKey.values
          .where((record) =>
              record.accountId == accountId &&
              record.strategyPublicId == strategyPublicId)
          .map((record) => record.storageKey)
          .toList(growable: false);
      try {
        for (final storageKey in storageKeys) {
          await _removeRecordByStorageKey(storageKey);
        }
      } catch (error, stackTrace) {
        _recordPersistenceFailure(error, stackTrace);
      }
      _publish();
    });
  }

  Future<void> _putRecord(DurableOutboxRecord record) async {
    try {
      await _store.put(record);
      _recordsByStorageKey[record.storageKey] = record;
      _unverifiedStorageKeys.remove(record.storageKey);
      _unverifiedRecords.remove(record.storageKey);
    } catch (_) {
      _unverifiedStorageKeys.add(record.storageKey);
      _unverifiedRecords[record.storageKey] = record;
      rethrow;
    }
  }

  /// [records] with every page copy that did not finish saving held back
  /// (see DurableOutboxRecord.pageCopyKeys): a write cut short can leave the
  /// add and only some of its items on disk, each readable. Such an add, and
  /// the items of it that are there, wait in attention with
  /// [incompletePageCopyMessage] instead of being sent as a smaller copy.
  /// [records] itself when nothing is held.
  Map<String, DurableOutboxRecord> _holdIncompletePageCopies(
    Map<String, DurableOutboxRecord> records,
  ) {
    final keysByStrategy = <(String, String), Set<String>>{};
    Set<String> keysOf(DurableOutboxRecord record) =>
        keysByStrategy.putIfAbsent(
          (record.accountId, record.strategyPublicId),
          () => {
            for (final other in records.values)
              if (other.accountId == record.accountId &&
                  other.strategyPublicId == record.strategyPublicId)
                '${other.entityKey}',
          },
        );
    Map<String, DurableOutboxRecord>? held;
    for (final add in records.values) {
      final copyKeys = add.pageCopyKeys;
      if (copyKeys == null ||
          add.status == DurableOutboxStatus.attention ||
          add.pending.op is! PageAddOp) {
        continue;
      }
      final present = keysOf(add);
      if (copyKeys.every(present.contains)) continue;
      final message = incompletePageCopyMessage(
        (add.pending.op as PageAddOp).name ?? 'a page',
      );
      held ??= Map.of(records);
      for (final record in [
        add,
        for (final other in records.values)
          if (other.accountId == add.accountId &&
              other.strategyPublicId == add.strategyPublicId &&
              copyKeys.contains('${other.entityKey}'))
            other,
      ]) {
        held[record.storageKey] = record.copyWith(
          status: DurableOutboxStatus.attention,
          lastError: message,
        );
      }
    }
    return held ?? records;
  }

  Future<void> _removeRecordByStorageKey(String storageKey) async {
    final removed = _recordsByStorageKey[storageKey];
    if (removed != null) {
      final key = '${removed.entityKey}';
      for (final add in _recordsByStorageKey.values.toList()) {
        final copyKeys = add.pageCopyKeys;
        if (copyKeys == null ||
            add.accountId != removed.accountId ||
            add.strategyPublicId != removed.strategyPublicId ||
            !copyKeys.contains(key)) {
          continue;
        }
        await _putRecord(add.copyWith(
          pageCopyKeys: [
            for (final other in copyKeys)
              if (other != key) other,
          ],
        ));
      }
    }
    try {
      await _store.remove(storageKey);
      _recordsByStorageKey.remove(storageKey);
      _unverifiedStorageKeys.remove(storageKey);
      _unverifiedRecords.remove(storageKey);
      if (removed != null) {
        _loadIssues = [
          for (final issue in _loadIssues)
            if (issue.storageKey != storageKey) issue,
        ];
      }
    } catch (_) {
      _unverifiedStorageKeys.add(storageKey);
      rethrow;
    }
  }

  void _recordPersistenceFailure(Object error, StackTrace stackTrace) {
    log('Durable outbox persistence failed: $error',
        name: 'strategy_outbox', error: error, stackTrace: stackTrace);
    _writeError = 'Cloud work could not be saved to the durable outbox: $error';
  }

  void _publish() {
    if (_isDisposed) return;
    state = _stateNow();
  }

  StrategyOpQueueState _stateNow() {
    final accountId = _accountId;
    final unverified = accountId != null &&
        _unverifiedStorageKeys
            .any((key) => key.startsWith('${Uri.encodeComponent(accountId)}|'));
    return StrategyOpQueueState(
      accountId: accountId,
      loadIssues: _loadIssues,
      durableLoaded: true,
      hasDurabilityFailure: unverified,
      lastError: _loadIssues.isNotEmpty
          ? unreadableOutboxMessage
          : unverified
              ? _writeError ?? _unverifiedOutboxMessage
              : null,
      accountOutbox: _accountSummary(accountId),
      stillMoving: _accountSummary(
        accountId,
        leaving: {for (final issue in _loadIssues) issue.storageKey},
      ),
    );
  }

  AccountStrategyOutboxSummary _accountSummary(
    String? accountId, {
    Set<String> leaving = const {},
  }) {
    if (accountId == null) return const AccountStrategyOutboxSummary();
    final recordsByStorageKey = <String, DurableOutboxRecord>{};
    for (final record in _recordsByStorageKey.values) {
      if (record.accountId != accountId) continue;
      recordsByStorageKey[record.storageKey] = record;
    }
    for (final record in _unverifiedRecords.values) {
      if (record.accountId != accountId) continue;
      recordsByStorageKey[record.storageKey] = record;
    }

    final storageKeysByStrategy = <String, Set<String>>{};
    for (final entry in recordsByStorageKey.entries) {
      (storageKeysByStrategy[entry.value.strategyPublicId] ??= <String>{})
          .add(entry.key);
    }
    for (final storageKey in _unverifiedStorageKeys) {
      final strategyPublicId = _strategyIdForStorageKey(
        storageKey,
        accountId: accountId,
      );
      if (strategyPublicId != null) {
        (storageKeysByStrategy[strategyPublicId] ??= <String>{})
            .add(storageKey);
      }
    }

    final summaries = <String, StrategyOutboxSummary>{};
    final deletedStrategies = <String, int>{};
    for (final entry in storageKeysByStrategy.entries) {
      final isDeleted = entry.value.any(
        (storageKey) =>
            recordsByStorageKey[storageKey]?.lastError ==
            cloudStrategyDeletedMessage,
      );
      if (isDeleted) {
        deletedStrategies[entry.key] = entry.value.length;
        continue;
      }
      final storageKeys = [
        for (final storageKey in entry.value)
          if (!leaving.contains(storageKey) ||
              _unverifiedStorageKeys.contains(storageKey))
            storageKey,
      ];
      if (storageKeys.isEmpty) continue;
      var queuedCount = 0;
      var inFlightCount = 0;
      var pausedCount = 0;
      var attentionCount = 0;
      var successorCount = 0;
      String? reason;
      for (final storageKey in storageKeys) {
        final record = recordsByStorageKey[storageKey];
        final uncertain = _unverifiedStorageKeys.contains(storageKey);
        if (record == null) {
          attentionCount += 1;
          reason ??= _unverifiedOutboxMessage;
          continue;
        }
        final oversized = cloudOperationExceedsPolicy(record.pending.op);
        if (uncertain || oversized) {
          attentionCount += 1;
          reason ??= uncertain
              ? _unverifiedOutboxMessage
              : cloudOperationTooLargeMessage;
        } else {
          switch (record.status) {
            case DurableOutboxStatus.queued:
              queuedCount += 1;
            case DurableOutboxStatus.inFlight:
              inFlightCount += 1;
            case DurableOutboxStatus.paused:
              pausedCount += 1;
            case DurableOutboxStatus.attention:
              attentionCount += 1;
          }
          reason ??= record.lastError;
        }
        if (record.successorPending != null) successorCount += 1;
      }
      summaries[entry.key] = StrategyOutboxSummary(
        strategyPublicId: entry.key,
        queuedCount: queuedCount,
        inFlightCount: inFlightCount,
        pausedCount: pausedCount,
        attentionCount: attentionCount,
        successorCount: successorCount,
        reason: reason,
      );
    }
    return AccountStrategyOutboxSummary(
      accountId: accountId,
      strategies: summaries,
      deletedStrategies: deletedStrategies,
    );
  }

  String? _strategyIdForStorageKey(
    String storageKey, {
    required String accountId,
  }) {
    final parts = storageKey.split('|');
    if (parts.length < 3 || Uri.decodeComponent(parts.first) != accountId) {
      return null;
    }
    return Uri.decodeComponent(parts[1]);
  }

  Future<void> get writesIdle async {
    while (true) {
      final tail = _writeTail;
      await tail;
      if (identical(tail, _writeTail)) return;
    }
  }

  Future<T> _serializeWrite<T>(Future<T> Function() action) {
    final next = _writeTail.then((_) => action());
    _writeTail = next.then<void>((_) {}).catchError(
      (Object error, StackTrace stackTrace) {
        log('Outbox write failed: $error',
            name: 'strategy_outbox', error: error, stackTrace: stackTrace);
      },
    );
    return next;
  }
}
