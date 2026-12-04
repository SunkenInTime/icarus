import 'package:icarus/collab/cloud_lineup_rows.dart'
    show isRetiredCloudLineupOp;
import 'package:icarus/collab/cloud_sync_error_message.dart'
    show isIncompletePageCopyReason;
import 'package:icarus/collab/collab_models.dart' as old;
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart'
    show EntitySyncKeyKind;
import 'package:collection/collection.dart' show MapEquality;
import 'package:icarus_library/icarus_library.dart';

sealed class OldOpTranslation {
  const OldOpTranslation();
}

final class OldOpTranslated extends OldOpTranslation {
  const OldOpTranslated(this.op);

  final StrategyOp op;
}

final class OldOpNotTranslated extends OldOpTranslation {
  const OldOpNotTranslated(this.why);

  final String why;
}

OldOpTranslation translateOldOp(old.StrategyOp op) {
  if (isRetiredCloudLineupOp(op)) {
    return OldOpNotTranslated('${op.type.wireName} ${op.opId} is a lineup in '
        'the cloud format from before one row per lineup');
  }
  final Map<String, dynamic> wire;
  try {
    wire = op.toConvexJson();
  } catch (error) {
    return OldOpNotTranslated('${op.type.wireName} ${op.opId} did not encode: '
        '$error');
  }
  return switch (StrategyOp.decode(wire)) {
    Read(:final value) when value.opId == op.opId => OldOpTranslated(value),
    Read(:final value) => OldOpNotTranslated(
        '${op.type.wireName} ${op.opId} read back as ${value.opId}'),
    CouldNotRead(:final problem) => OldOpNotTranslated(
        '${op.type.wireName} ${op.opId} is not an op the store takes: '
        '$problem'),
  };
}

sealed class OldRecordTranslation {
  const OldRecordTranslation();
}

final class OldRecordTranslated extends OldRecordTranslation {
  OldRecordTranslated(List<StrategyOp> ops) : ops = List.unmodifiable(ops);

  final List<StrategyOp> ops;
}

final class OldRecordNotTranslated extends OldRecordTranslation {
  const OldRecordNotTranslated(this.why);

  final String why;
}

old.StrategyOp _behind(old.StrategyOp predecessor, old.StrategyOp successor) =>
    switch ((predecessor, successor)) {
      (
        old.ElementAddOp(:final expectedElementRevision),
        old.ElementAddOp(
          :final opId,
          :final elementPublicId,
          :final pagePublicId,
          :final payload,
          :final sortIndex,
        ),
      ) =>
        old.ElementPatchOp(
          opId: opId,
          elementPublicId: elementPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedElementRevision: (expectedElementRevision ?? 0) + 1,
        ),
      (
        old.LineupAddOp(:final expectedLineupRevision),
        old.LineupAddOp(
          :final opId,
          :final lineupPublicId,
          :final pagePublicId,
          :final payload,
          :final sortIndex,
        ),
      ) =>
        old.LineupPatchOp(
          opId: opId,
          lineupPublicId: lineupPublicId,
          pagePublicId: pagePublicId,
          payload: payload,
          sortIndex: sortIndex,
          expectedLineupRevision: (expectedLineupRevision ?? 0) + 1,
        ),
      _ => successor,
    };

OldRecordTranslation translateOldRecord(DurableOutboxRecord record) {
  final ops = <StrategyOp>[];
  for (final op in [
    record.pending.op,
    if (record.successorPending case final successor?)
      _behind(record.pending.op, successor.op),
  ]) {
    switch (translateOldOp(op)) {
      case OldOpTranslated(:final op):
        ops.add(op);
      case OldOpNotTranslated(:final why):
        return OldRecordNotTranslated(why);
    }
  }
  return OldRecordTranslated(ops);
}

List<DurableOutboxRecord> inRecordOrder(Iterable<DurableOutboxRecord> records) {
  bool listed(DurableOutboxRecord record) =>
      record.entityKey.kind == EntitySyncKeyKind.pageChange;
  final changes = [...records.where(listed)]..sort((left, right) =>
      (left.pageChangeSequence ?? 0).compareTo(right.pageChangeSequence ?? 0));
  final others = [...records.where((record) => !listed(record))]
    ..sort((left, right) => left.createdAt.compareTo(right.createdAt));
  final ordered = <DurableOutboxRecord>[];
  var change = 0;
  var other = 0;
  while (change < changes.length || other < others.length) {
    if (other == others.length ||
        change < changes.length &&
            !changes[change].createdAt.isAfter(others[other].createdAt)) {
      ordered.add(changes[change++]);
    } else {
      ordered.add(others[other++]);
    }
  }
  final addOf = {
    for (final record in ordered)
      if (record.pending.op case old.PageAddOp(:final pagePublicId))
        pagePublicId: record,
  };
  final placed = <DurableOutboxRecord>[];
  final behindAdd = <DurableOutboxRecord, List<DurableOutboxRecord>>{};
  for (final record in ordered) {
    if (addOf[record.entityKey.pageId] case final add?
        when add != record && !listed(record) && !placed.contains(add)) {
      (behindAdd[add] ??= []).add(record);
      continue;
    }
    placed
      ..add(record)
      ..addAll(behindAdd.remove(record) ?? const []);
  }
  return placed;
}

sealed class OldRecordsRemoved {
  const OldRecordsRemoved();
}

final class OldRecordsGone extends OldRecordsRemoved {
  const OldRecordsGone();
}

final class OldRecordsNotRemoved extends OldRecordsRemoved {
  const OldRecordsNotRemoved(this.why);

  final String why;
}

abstract interface class OldOutbox {
  List<DurableOutboxRecord> workFor(
    String strategyPublicId, {
    required String accountId,
  });

  Set<String> strategiesWithWork({required String accountId});

  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> records);

  void leaveUnmoved(List<DurableOutboxRecord> records, String why);
}

sealed class OldWorkMove {
  const OldWorkMove();
}

final class NoOldWork extends OldWorkMove {
  const NoOldWork();
}

final class OldWorkMoved extends OldWorkMove {
  const OldWorkMoved(this.ops);

  final int ops;
}

final class OldWorkLeft extends OldWorkMove {
  const OldWorkLeft(this.why);

  final String why;
}

final class OldWorkWaits extends OldWorkMove {
  const OldWorkWaits(this.why);

  final String why;
}

final class OldWorkNeedsPages extends OldWorkMove {
  OldWorkNeedsPages(Set<String> pages) : pages = Set.unmodifiable(pages);

  final Set<String> pages;
}

bool sentByAnOlderBuild(DurableOutboxRecord record) =>
    record.status == DurableOutboxStatus.inFlight ||
    record.pending.attempts > 0 ||
    record.pending.lastAttemptAt != null;

final _heldAsChanged = SeenPage(
  pageDigest: '',
  pageRevision: 0,
  content: ContentSeen(const {}),
);

Map<String, int> _contentRevisions(PageContent page) => {
      if (page.settings
          case SettingsStored(row: ReadablePageSettings(:final revision)))
        'content': revision,
      for (final element in page.elements)
        if (element case LiveElement(:final publicId, :final revision))
          'element:$publicId': revision,
      for (final group in page.lineupGroups)
        if (group case LiveLineupGroup(:final publicId, :final revision))
          'lineup:$publicId': revision,
    };

bool _readsWhole(PageContent page) =>
    page.unknownKinds.isEmpty &&
    page.foreignNames.isEmpty &&
    page.unplaced.isEmpty &&
    switch (page.settings) {
      SettingsStored(row: ReadablePageSettings()) || NoSettingsStored() => true,
      SettingsStored() => false,
    } &&
    page.elements.every((row) => row is! UnreadableElement) &&
    page.lineupGroups.every((row) => row is! UnreadableLineupGroup);

bool _asSeen(
  ({String name, bool isAttack, Map<String, int> content}) seen,
  PageContent now,
) =>
    switch (now.page) {
      LivePage(:final name, :final isAttack) when _readsWhole(now) =>
        name == seen.name &&
            isAttack == seen.isAttack &&
            const MapEquality<String, int>()
                .equals(_contentRevisions(now), seen.content),
      _ => false,
    };

bool _refusedFor(CommitRefusal reason, List<StrategyOp> ops) =>
    switch (reason) {
      OpRefusal(:final opId?) => ops.any((op) => op.opId == opId),
      CopyStopped(:final pagePublicId) ||
      CopyLeavesRowsBehind(:final pagePublicId) =>
        ops.any((op) => switch (op) {
              PageAddOp(:final copyContentFromPagePublicId) =>
                copyContentFromPagePublicId == pagePublicId,
              _ => false,
            }),
      _ => false,
    };

String _leftAs(DurableOutboxRecord record) =>
    '${record.storageKey}|${record.pending.op.opId}|'
    '${record.successorPending?.op.opId}';

final class OldWorkMover {
  OldWorkMover(this._outbox);

  final OldOutbox _outbox;
  final _moving = <(String, Account), Future<OldWorkMove>>{};
  final _leftThisRun = <String>{};

  Future<OldWorkMove> move(
    LibraryStore store,
    Account account,
    String strategyPublicId,
  ) {
    final key = (strategyPublicId, account);
    if (_moving[key] case final running?) return running;
    final moving = _move(store, account, strategyPublicId).whenComplete(() {
      _moving.remove(key);
    });
    return _moving[key] = moving;
  }

  Set<String> strategiesWithWork(Account account) =>
      _outbox.strategiesWithWork(accountId: account.subject);

  bool holdsWorkFor(String strategyPublicId, Account account) => _outbox
      .workFor(strategyPublicId, accountId: account.subject)
      .any((record) => !_leftThisRun.contains(_leftAs(record)));

  void _leave(List<DurableOutboxRecord> records, String why) {
    _leftThisRun.addAll([for (final record in records) _leftAs(record)]);
    _outbox.leaveUnmoved(records, why);
  }

  Future<OldWorkMove> _move(
    LibraryStore store,
    Account account,
    String strategyPublicId,
  ) async {
    final records = [
      for (final record
          in _outbox.workFor(strategyPublicId, accountId: account.subject))
        if (!_leftThisRun.contains(_leftAs(record))) record,
    ];
    if (records.isEmpty) return const NoOldWork();
    final moving = <DurableOutboxRecord>[];
    final untranslated = <String>[];
    for (final record in inRecordOrder(records)) {
      if (record.lastError case final why?
          when isIncompletePageCopyReason(why)) {
        _leave([record], why);
        untranslated.add(why);
        continue;
      }
      switch (translateOldRecord(record)) {
        case OldRecordTranslated():
          moving.add(record);
        case OldRecordNotTranslated(:final why):
          _leave([record], why);
          untranslated.add(why);
      }
    }
    if (moving.isEmpty) return OldWorkLeft(untranslated.join('; '));
    final StrategyContent seen;
    final CloudStrategy cloud;
    switch (await store.readStrategy(strategyPublicId)) {
      case Found(value: final content):
        switch (content.sync) {
          case final CloudStrategy held when held.owner == account:
            seen = content;
            cloud = held;
          case CloudStrategy():
            return const OldWorkWaits('the store holds it for another account');
          case LocalStrategy() || CloudHeld():
            return const OldWorkWaits('the store does not hold it as cloud '
                'work it can send');
        }
      case NotFound():
        return const OldWorkWaits('the store does not hold it yet');
      case NotRead(:final failure):
        return OldWorkWaits('the store could not read it: $failure');
      case InUnreadableStrategy():
        return const OldWorkWaits('the store cannot read it');
    }
    final landed = <DurableOutboxRecord>[];
    final copyLanded = <DurableOutboxRecord>{};
    for (final record in [...moving]) {
      if ((record.pending.op, sentByAnOlderBuild(record))
          case (old.PageAddOp(copyContentFromPagePublicId: _?), true)) {
        switch (await store.readPage(
          strategyPublicId,
          record.pending.op.pagePublicId!,
        )) {
          case Found() when record.successorPending != null:
            copyLanded.add(record);
          case Found():
            moving.remove(record);
            landed.add(record);
          case NotFound() || InUnreadableStrategy():
            moving.remove(record);
            _leave(
              [record],
              'a page copy an older build may have sent, which the server '
              'may have made already',
            );
          case NotRead(:final failure):
            return OldWorkWaits('the store could not read page '
                '${record.pending.op.pagePublicId}: $failure');
        }
      }
    }
    final pagesAsSeen = <String, SeenPage>{};
    final needed = <String>{};
    for (final record in moving) {
      if (copyLanded.contains(record)) continue;
      final op = record.pending.op;
      final (page, seenThen) = switch (op) {
        old.PageAddOp(:final copyContentFromPagePublicId?) => (
            copyContentFromPagePublicId,
            null,
          ),
        old.PageDeleteOp(:final pagePublicId) when record.seenPage != null => (
            pagePublicId,
            record.seenPage,
          ),
        _ => (null, null),
      };
      if (page == null) continue;
      switch (await store.readPage(strategyPublicId, page)) {
        case Found(value: PageContent(content: ContentNotRead())):
          needed.add(page);
        case Found(value: final content) when seenThen != null:
          final revisions = seenThen.content;
          pagesAsSeen[page] = revisions != null &&
                  _asSeen(
                    (
                      name: seenThen.name,
                      isAttack: seenThen.isAttack,
                      content: revisions,
                    ),
                    content,
                  )
              ? seenPageOf(
                  content.page,
                  contentSeenOf([
                    if (content.settings case SettingsStored(:final row)) row,
                    ...content.elements,
                    ...content.lineupGroups,
                  ]),
                )
              : _heldAsChanged;
        case Found() || NotFound():
          break;
        case NotRead(:final failure):
          return OldWorkWaits('the store could not read page $page: $failure');
        case InUnreadableStrategy():
          return const OldWorkWaits('the store cannot read it');
      }
    }
    if (needed.isNotEmpty) return OldWorkNeedsPages(needed);
    final held = {
      for (final entry in cloud.queue.entries) entry.id,
      for (final work in cloud.queue.landed) work.op.opId,
      if (cloud.queue.strategy.setAside case SetAside(:final entries))
        for (final entry in entries) entry.id,
    };
    var committed = 0;
    while (true) {
      final opsOf = {
        for (final record in moving)
          record: switch (translateOldRecord(record)) {
            OldRecordTranslated(:final ops) => [
                for (final op
                    in copyLanded.contains(record) ? ops.skip(1) : ops)
                  if (!held.contains(op.opId)) op,
              ],
            OldRecordNotTranslated() => const <StrategyOp>[],
          },
      };
      final unmoved = [for (final ops in opsOf.values) ...ops];
      if (unmoved.isEmpty) break;
      final ids = {for (final op in unmoved) op.opId};
      final AnsweredBatch answered;
      try {
        answered = await store.commitEachAs(
          account,
          strategyPublicId,
          unmoved,
          seen: seen,
          made: MadeByAnOlderBuild(
            pagesAsSeen: pagesAsSeen,
            sent: {
              for (final record in moving)
                if (sentByAnOlderBuild(record) &&
                    ids.contains(record.pending.op.opId))
                  record.pending.op.opId: SentByAnOlderBuild(
                    record.pending.op.opId,
                    clientId: record.pending.clientId,
                    at: (record.pending.lastAttemptAt ?? record.updatedAt)
                        .toUtc(),
                  ),
            },
          ),
        );
      } catch (error) {
        return OldWorkWaits('the store threw: $error');
      }
      switch (answered) {
        case Saved() || NothingToSave():
          committed = unmoved.length;
        case Refused(
            reason: CopyNeedsContent(:final pagePublicId) ||
                SettingsNeedContent(:final pagePublicId)
          ):
          return OldWorkNeedsPages({pagePublicId});
        case Refused(:final reason):
          final refused = [
            for (final record in moving)
              if (_refusedFor(reason, opsOf[record]!)) record,
          ];
          final left = refused.isEmpty ? [...moving] : refused;
          _leave(left, 'the store refused it: $reason');
          moving.removeWhere(left.contains);
          continue;
        case NotSaved(:final failure):
          return OldWorkWaits('the store did not save it: $failure');
        case SaveInDoubt(:final failure):
          return OldWorkWaits('the store is in doubt whether it saved it: '
              '$failure');
      }
      break;
    }
    if (moving.isEmpty && landed.isEmpty) {
      return const OldWorkLeft('the store refused it');
    }
    return switch (await _outbox.remove([...moving, ...landed])) {
      OldRecordsGone() => OldWorkMoved(committed),
      OldRecordsNotRemoved(:final why) =>
        OldWorkWaits('moved, but the old outbox kept it: $why'),
    };
  }
}
