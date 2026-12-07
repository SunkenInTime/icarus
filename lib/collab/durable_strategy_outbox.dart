import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/adapters.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart'
    show isRetiredCloudLineupOp, isRetiredCloudLineupOpJson;
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/page_changes.dart';
import 'package:icarus/config/cloud_startup.dart';
import 'package:icarus/const/hive_boxes.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';

const durableOutboxRecordVersion = 2;
const _legacyDurableOutboxRecordVersion = 1;

/// The version of a record whose work merges by field (see FieldMerge):
/// a build from before field merging cannot read it, so it leaves the
/// record alone rather than send its op as a whole write. Every other record
/// stays at [durableOutboxRecordVersion], readable by those builds.
const fieldMergeOutboxRecordVersion = 3;

/// The version of a record holding one change in a strategy's ordered list
/// of page changes (see page_changes.dart), stored under its own
/// EntitySyncKey.pageChange key with its place in the list. A build from
/// before the list cannot read it, so it leaves the record alone and says
/// the outbox holds unreadable saved work, rather than send the change out
/// of order.
///
/// Work for a page whose add is still in that list is stored at this
/// version too (see [DurableOutboxRecord.waitsForPageAdd]), under its usual
/// key: a build from before the list would send it before the page exists.
const pageChangeOutboxRecordVersion = 4;
const durableOutboxVersionKey = '__outbox_record_version__';

Future<void> prepareDurableStrategyOutbox() async {
  final box = Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox);
  if (box.get(durableOutboxVersionKey) == durableOutboxRecordVersion) return;

  final storageKeys = box.keys
      .where((key) => key.toString() != durableOutboxVersionKey)
      .toList(growable: false);
  for (final key in storageKeys) {
    final storageKey = key.toString();
    DurableOutboxRecord record;
    try {
      final raw = box.get(key);
      final decoded = raw is String ? jsonDecode(raw) : raw;
      final json = decoded is Map<String, dynamic>
          ? decoded
          : Map<String, dynamic>.from(decoded as Map);
      record = DurableOutboxRecord.fromJson(json);
      if (record.storageKey != storageKey) continue;
    } catch (_) {
      // Keep unreadable records byte-for-byte. The store loader quarantines
      // them as load issues instead of risking deletion of saved cloud work.
      continue;
    }
    await box.put(key, record.toJson());
  }
  await box.put(durableOutboxVersionKey, durableOutboxRecordVersion);
}

enum DurableOutboxStatus { queued, inFlight, paused, attention }

class DurableOutboxRecord {
  const DurableOutboxRecord({
    required this.accountId,
    required this.strategyPublicId,
    required this.entityKey,
    required this.pending,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.successorPending,
    this.lastError,
    this.latestServerRevision,
    this.latestServerPayload,
    this.pageChangeSequence,
    this.waitsForPageAdd = false,
    this.pageCopyKeys,
    this.seenPage,
    this.retiredRawOp,
    this.retiredRawSuccessorOp,
  });

  final String accountId;
  final String strategyPublicId;
  final EntitySyncKey entityKey;
  final PendingOp pending;
  final DurableOutboxStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final PendingOp? successorPending;
  final String? lastError;
  final int? latestServerRevision;
  final Map<String, dynamic>? retiredRawOp;
  final Map<String, dynamic>? retiredRawSuccessorOp;

  bool get isRetiredLineup =>
      retiredRawOp != null ||
      retiredRawSuccessorOp != null ||
      isRetiredCloudLineupOp(pending.op) ||
      (successorPending != null &&
          isRetiredCloudLineupOp(successorPending!.op));

  /// What the server holds now, as it told a refusal: Keep mine after a
  /// field collision checks against it, so a teammate's later change still
  /// asks.
  final CloudPayload? latestServerPayload;

  /// This page change's place in its strategy's ordered list of them (lower
  /// goes first). Set for EntitySyncKey.pageChange records, and only them.
  final int? pageChangeSequence;

  /// Whether this is work for a page this device added whose add had not
  /// landed when it was saved, like the copy "+" makes on this computer
  /// (see page_made_here.dart). It is stored at
  /// [pageChangeOutboxRecordVersion], so a build from before the ordered
  /// list leaves it alone instead of sending it before its page exists.
  final bool waitsForPageAdd;

  /// For the add of a page "+" copied on this computer: the entity key of
  /// every item and lineup group the copy holds, stored with them in one
  /// write. The write can be cut short and leave only some of them on
  /// disk, so the add is only sent while every one it names is still
  /// there, or was removed by this device on purpose (see
  /// StrategyOpQueueNotifier._holdIncompletePageCopiesLocked).
  final List<String>? pageCopyKeys;

  /// For a page delete in the list: the page as this device saw it when the
  /// user deleted it. Before a delete that was not made and sent within one
  /// connection goes, the page is read again, and the delete waits for the
  /// user if it changed (see StrategyOpQueueNotifier). Every rebuild of the
  /// record keeps it; only the user's Delete anyway clears it. Null: sent
  /// unread.
  final SeenPage? seenPage;

  String get storageKey => createStorageKey(
        accountId: accountId,
        strategyPublicId: strategyPublicId,
        entityKey: entityKey,
      );

  static String createStorageKey({
    required String accountId,
    required String strategyPublicId,
    required EntitySyncKey entityKey,
  }) {
    return '${Uri.encodeComponent(accountId)}|'
        '${Uri.encodeComponent(strategyPublicId)}|$entityKey';
  }

  DurableOutboxRecord copyWith({
    PendingOp? pending,
    DurableOutboxStatus? status,
    DateTime? updatedAt,
    PendingOp? successorPending,
    bool clearSuccessorPending = false,
    String? lastError,
    bool clearError = false,
    int? latestServerRevision,
    bool clearLatestServerRevision = false,
    CloudPayload? latestServerPayload,
    bool? waitsForPageAdd,
    List<String>? pageCopyKeys,
    SeenPage? seenPage,
    bool clearSeenPage = false,
  }) {
    return DurableOutboxRecord(
      accountId: accountId,
      strategyPublicId: strategyPublicId,
      entityKey: entityKey,
      pending: pending ?? this.pending,
      status: status ?? this.status,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      successorPending: clearSuccessorPending
          ? null
          : (successorPending ?? this.successorPending),
      lastError: clearError ? null : (lastError ?? this.lastError),
      latestServerRevision: clearLatestServerRevision
          ? null
          : (latestServerRevision ?? this.latestServerRevision),
      latestServerPayload: clearLatestServerRevision
          ? null
          : (latestServerPayload ?? this.latestServerPayload),
      pageChangeSequence: pageChangeSequence,
      waitsForPageAdd: waitsForPageAdd ?? this.waitsForPageAdd,
      pageCopyKeys: pageCopyKeys ?? this.pageCopyKeys,
      seenPage: clearSeenPage ? null : (seenPage ?? this.seenPage),
      retiredRawOp: (pending == null || pending.op == this.pending.op)
          ? retiredRawOp
          : null,
      retiredRawSuccessorOp: clearSuccessorPending
          ? null
          : (successorPending == null ||
                  successorPending.op == this.successorPending?.op)
              ? retiredRawSuccessorOp
              : null,
    );
  }

  /// Whether this record holds work a build from before field merging must
  /// not send.
  bool get _mergesByField =>
      retiredRawOp?['merge'] != null ||
      retiredRawSuccessorOp?['merge'] != null ||
      [
        pending.op,
        if (successorPending case final successor?) successor.op,
      ].any((op) => switch (op) {
            ElementPatchOp(:final merge) ||
            LineupGroupPatchOp(:final merge) =>
              merge != null,
            ElementDeleteOp(:final lastWriterWins) ||
            LineupGroupDeleteOp(:final lastWriterWins) =>
              lastWriterWins,
            _ => false,
          });

  bool get _isPageChange => entityKey.kind == EntitySyncKeyKind.pageChange;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'outboxVersion': _isPageChange || waitsForPageAdd
            ? pageChangeOutboxRecordVersion
            : _mergesByField
                ? fieldMergeOutboxRecordVersion
                : durableOutboxRecordVersion,
        'accountId': accountId,
        'strategyPublicId': strategyPublicId,
        'entityKey': entityKey.toString(),
        'clientId': pending.clientId,
        'opId': pending.op.opId,
        'op': retiredRawOp ?? pending.op.toJson(),
        'attempts': pending.attempts,
        if (pending.lastAttemptAt != null)
          'lastAttemptAt': pending.lastAttemptAt!.toUtc().toIso8601String(),
        if (successorPending != null)
          'successorPending': _pendingToJson(
            successorPending!,
            retiredRaw: retiredRawSuccessorOp,
          ),
        'status': status.name,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (lastError != null) 'lastError': lastError,
        if (latestServerRevision != null)
          'latestServerRevision': latestServerRevision,
        if (latestServerPayload != null)
          'latestServerPayload': latestServerPayload,
        if (_isPageChange)
          'pageChangeSequence': pageChangeSequence ??
              (throw StateError('A page change needs its place in the list')),
        if (_isPageChange && pageCopyKeys != null) 'pageCopyKeys': pageCopyKeys,
        if (seenPage != null) 'seenPage': seenPage!.toJson(),
      };

  factory DurableOutboxRecord.fromJson(Map<String, dynamic> json) {
    final version = (json['outboxVersion'] as num?)?.toInt();
    if (version != _legacyDurableOutboxRecordVersion &&
        version != durableOutboxRecordVersion &&
        version != fieldMergeOutboxRecordVersion &&
        version != pageChangeOutboxRecordVersion) {
      throw FormatException('Unsupported outbox record version: $version');
    }
    final opJson = _object(json['op'], field: 'op');
    final (op, retiredRawOp) = _decodeOutboxOp(opJson);
    if (json['opId'] != op.opId) {
      throw const FormatException('Outbox opId does not match serialized op');
    }
    const pageChangePrefix = 'pagechange:';
    final isPageChange = version == pageChangeOutboxRecordVersion &&
        json['entityKey'] is String &&
        (json['entityKey'] as String).startsWith(pageChangePrefix);
    final pageChangeSequence = (json['pageChangeSequence'] as num?)?.toInt();
    final EntitySyncKey? entityKey;
    if (isPageChange) {
      const prefix = pageChangePrefix;
      final rawKey = json['entityKey'];
      if (rawKey is! String ||
          !rawKey.startsWith(prefix) ||
          rawKey.length == prefix.length ||
          !isPageChangeOp(op) ||
          pageChangeSequence == null ||
          json['successorPending'] != null) {
        throw const FormatException('Outbox page change is malformed');
      }
      entityKey = EntitySyncKey.pageChange(
        Uri.decodeComponent(rawKey.substring(prefix.length)),
      );
    } else {
      entityKey = EntitySyncKey.forStrategyOp(op);
    }
    if (entityKey == null || entityKey.toString() != json['entityKey']) {
      throw const FormatException('Outbox entity key does not match op');
    }
    final decodedSuccessor = json['successorPending'] == null
        ? null
        : _pendingFromJson(
            _object(json['successorPending'], field: 'successorPending'),
          );
    final successor = decodedSuccessor?.$1;
    final retiredRawSuccessorOp = decodedSuccessor?.$2;
    if (successor != null &&
        EntitySyncKey.forStrategyOp(successor.op) != entityKey) {
      throw const FormatException(
        'Outbox successor entity key does not match op',
      );
    }
    return DurableOutboxRecord(
      accountId: _nonEmptyString(json['accountId'], field: 'accountId'),
      strategyPublicId:
          _nonEmptyString(json['strategyPublicId'], field: 'strategyPublicId'),
      entityKey: entityKey,
      pending: PendingOp(
        op: op,
        clientId: _nonEmptyString(json['clientId'], field: 'clientId'),
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
        lastAttemptAt: _optionalDate(json['lastAttemptAt']),
      ),
      successorPending: successor,
      status: DurableOutboxStatus.values.byName(
        _nonEmptyString(json['status'], field: 'status'),
      ),
      createdAt: _requiredDate(json['createdAt'], field: 'createdAt'),
      updatedAt: _requiredDate(json['updatedAt'], field: 'updatedAt'),
      lastError: json['lastError'] as String?,
      latestServerRevision: (json['latestServerRevision'] as num?)?.toInt(),
      latestServerPayload: json['latestServerPayload'] is Map
          ? Map<String, dynamic>.from(json['latestServerPayload'] as Map)
          : null,
      pageChangeSequence: isPageChange ? pageChangeSequence : null,
      waitsForPageAdd:
          version == pageChangeOutboxRecordVersion && !isPageChange,
      pageCopyKeys: isPageChange && json['pageCopyKeys'] is List
          ? [
              for (final key in json['pageCopyKeys'] as List)
                if (key is String) key,
            ]
          : null,
      seenPage: isPageChange && json['seenPage'] != null
          ? SeenPage.fromJson(json['seenPage'])
          : null,
      retiredRawOp: retiredRawOp,
      retiredRawSuccessorOp: retiredRawSuccessorOp,
    );
  }

  static (StrategyOp, Map<String, dynamic>?) _decodeOutboxOp(
    Map<String, dynamic> opJson,
  ) {
    try {
      return (decodeStrategyOp(opJson), null);
    } on FormatException {
      if (!isRetiredCloudLineupOpJson(opJson)) rethrow;
      final opId = _nonEmptyString(opJson['opId'], field: 'opId');
      final lineupPublicId =
          _nonEmptyString(opJson['lineupPublicId'], field: 'lineupPublicId');
      final pagePublicId =
          _nonEmptyString(opJson['pagePublicId'], field: 'pagePublicId');
      return (
        LineupGroupDeleteOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          expectedLineupRevision: 0,
        ),
        Map<String, dynamic>.from(opJson),
      );
    }
  }

  static Map<String, dynamic> _pendingToJson(
    PendingOp value, {
    Map<String, dynamic>? retiredRaw,
  }) =>
      <String, dynamic>{
        'clientId': value.clientId,
        'opId': value.op.opId,
        'op': retiredRaw ?? value.op.toJson(),
        'attempts': value.attempts,
        if (value.lastAttemptAt != null)
          'lastAttemptAt': value.lastAttemptAt!.toUtc().toIso8601String(),
      };

  static (PendingOp, Map<String, dynamic>?) _pendingFromJson(
    Map<String, dynamic> json,
  ) {
    final (op, retiredRaw) = _decodeOutboxOp(
      _object(json['op'], field: 'successor op'),
    );
    if (json['opId'] != op.opId) {
      throw const FormatException(
        'Outbox successor opId does not match serialized op',
      );
    }
    return (
      PendingOp(
        op: op,
        clientId: _nonEmptyString(json['clientId'], field: 'successor clientId'),
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
        lastAttemptAt: _optionalDate(json['lastAttemptAt']),
      ),
      retiredRaw,
    );
  }

  static Map<String, dynamic> _object(Object? value, {required String field}) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw FormatException('Outbox $field must be an object');
  }

  static String _nonEmptyString(Object? value, {required String field}) {
    if (value is String && value.isNotEmpty) return value;
    throw FormatException('Outbox $field must be a non-empty string');
  }

  static DateTime _requiredDate(Object? value, {required String field}) {
    final parsed = _optionalDate(value);
    if (parsed != null) return parsed;
    throw FormatException('Outbox $field must be an ISO-8601 date');
  }

  static DateTime? _optionalDate(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toLocal();
  }
}

class DurableOutboxLoadIssue {
  const DurableOutboxLoadIssue({required this.storageKey, required this.error});

  final String storageKey;
  final String error;
}

class DurableOutboxLoadResult {
  const DurableOutboxLoadResult({required this.records, required this.issues});

  final List<DurableOutboxRecord> records;
  final List<DurableOutboxLoadIssue> issues;
}

abstract class DurableStrategyOutboxStore {
  DurableOutboxLoadResult load();
  Future<void> put(DurableOutboxRecord record);

  /// Stores [records] in one write. It is not all-or-nothing: a crash or a
  /// failed write can leave the first records on disk without the rest, so
  /// a page copy checks its own records on load (see
  /// DurableOutboxRecord.pageCopyKeys).
  Future<void> putAll(List<DurableOutboxRecord> records);
  Future<void> remove(String storageKey);
}

class HiveDurableStrategyOutboxStore implements DurableStrategyOutboxStore {
  Box<dynamic> get _box => Hive.box<dynamic>(HiveBoxNames.strategyOutboxBox);

  @override
  DurableOutboxLoadResult load() {
    final records = <DurableOutboxRecord>[];
    final issues = <DurableOutboxLoadIssue>[];
    for (final key in _box.keys) {
      final storageKey = key.toString();
      if (storageKey == durableOutboxVersionKey) continue;
      try {
        final raw = _box.get(key);
        final decoded = raw is String ? jsonDecode(raw) : raw;
        final json = decoded is Map<String, dynamic>
            ? decoded
            : Map<String, dynamic>.from(decoded as Map);
        final record = DurableOutboxRecord.fromJson(json);
        if (record.storageKey != storageKey) {
          throw const FormatException(
              'Outbox storage key does not match record');
        }
        records.add(record);
      } catch (error) {
        issues.add(DurableOutboxLoadIssue(
          storageKey: storageKey,
          error: error.toString(),
        ));
      }
    }
    return DurableOutboxLoadResult(records: records, issues: issues);
  }

  @override
  Future<void> put(DurableOutboxRecord record) {
    final jsonSafe = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(record.toJson())) as Map,
    );
    return _box.put(record.storageKey, jsonSafe);
  }

  /// One Hive write: every record goes to the file in one buffer. Hive
  /// checksums each record on its own, so a write cut short leaves the
  /// records before the cut readable and the rest gone.
  @override
  Future<void> putAll(List<DurableOutboxRecord> records) => _box.putAll({
        for (final record in records)
          record.storageKey: Map<String, dynamic>.from(
            jsonDecode(jsonEncode(record.toJson())) as Map,
          ),
      });

  @override
  Future<void> remove(String storageKey) => _box.delete(storageKey);
}

class MemoryDurableStrategyOutboxStore implements DurableStrategyOutboxStore {
  MemoryDurableStrategyOutboxStore([
    Map<String, Object?>? initialValues,
  ]) : values = Map<String, Object?>.from(initialValues ?? const {});

  final Map<String, Object?> values;

  @override
  DurableOutboxLoadResult load() {
    final records = <DurableOutboxRecord>[];
    final issues = <DurableOutboxLoadIssue>[];
    for (final entry in values.entries) {
      try {
        final value = entry.value;
        final json = value is Map<String, dynamic>
            ? value
            : Map<String, dynamic>.from(value as Map);
        final record = DurableOutboxRecord.fromJson(json);
        if (record.storageKey != entry.key) {
          throw const FormatException(
              'Outbox storage key does not match record');
        }
        records.add(record);
      } catch (error) {
        issues.add(DurableOutboxLoadIssue(
          storageKey: entry.key,
          error: error.toString(),
        ));
      }
    }
    return DurableOutboxLoadResult(records: records, issues: issues);
  }

  @override
  Future<void> put(DurableOutboxRecord record) async {
    values[record.storageKey] = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(record.toJson())) as Map,
    );
  }

  @override
  Future<void> putAll(List<DurableOutboxRecord> records) async {
    final encoded = {
      for (final record in records)
        record.storageKey: Map<String, dynamic>.from(
          jsonDecode(jsonEncode(record.toJson())) as Map,
        ),
    };
    values.addAll(encoded);
  }

  @override
  Future<void> remove(String storageKey) async {
    values.remove(storageKey);
  }
}

/// The outbox in a run where cloud sync did not start. It reads nothing and
/// writes nothing, so the box file stays exactly as the last run left it.
/// Its one load issue keeps everything that waits on a clean load waiting.
class UnavailableDurableStrategyOutboxStore
    implements DurableStrategyOutboxStore {
  const UnavailableDurableStrategyOutboxStore(this.reason);

  final String reason;

  @override
  DurableOutboxLoadResult load() => DurableOutboxLoadResult(
        records: const [],
        issues: [
          DurableOutboxLoadIssue(
            storageKey: HiveBoxNames.strategyOutboxBox,
            error: reason,
          ),
        ],
      );

  @override
  Future<void> put(DurableOutboxRecord record) =>
      Future.error(CloudUnavailableException(reason));

  @override
  Future<void> putAll(List<DurableOutboxRecord> records) =>
      Future.error(CloudUnavailableException(reason));

  @override
  Future<void> remove(String storageKey) =>
      Future.error(CloudUnavailableException(reason));
}

class EmptyDurableStrategyOutboxStore implements DurableStrategyOutboxStore {
  const EmptyDurableStrategyOutboxStore();

  @override
  DurableOutboxLoadResult load() =>
      const DurableOutboxLoadResult(records: [], issues: []);

  @override
  Future<void> put(DurableOutboxRecord record) => _notOpened();

  @override
  Future<void> putAll(List<DurableOutboxRecord> records) => _notOpened();

  @override
  Future<void> remove(String storageKey) => _notOpened();

  static Future<void> _notOpened() =>
      Future.error(StateError('The old outbox was not opened in this run.'));
}

sealed class StrategyOutboxOnDisk {
  const StrategyOutboxOnDisk();
}

final class NoOldWorkOnDisk extends StrategyOutboxOnDisk {
  const NoOldWorkOnDisk();
}

final class OldWorkMayBeOnDisk extends StrategyOutboxOnDisk {
  const OldWorkMayBeOnDisk();
}

final strategyOutboxOnDiskProvider = StateProvider<StrategyOutboxOnDisk>(
  (ref) => const OldWorkMayBeOnDisk(),
);

final durableStrategyOutboxStoreProvider = Provider<DurableStrategyOutboxStore>(
  (ref) {
    final unavailableReason = ref.watch(cloudStartupProvider).unavailableReason;
    if (unavailableReason != null) {
      return UnavailableDurableStrategyOutboxStore(unavailableReason);
    }
    return switch (ref.watch(strategyOutboxOnDiskProvider)) {
      NoOldWorkOnDisk() => const EmptyDurableStrategyOutboxStore(),
      OldWorkMayBeOnDisk() => HiveDurableStrategyOutboxStore(),
    };
  },
);
