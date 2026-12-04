import 'package:icarus/collab/cloud_lineup_rows.dart'
    show isRetiredCloudLineupOp;
import 'package:icarus/collab/collab_models.dart' as old;
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart'
    show EntitySyncKeyKind;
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

OldRecordTranslation translateOldRecord(DurableOutboxRecord record) {
  final ops = <StrategyOp>[];
  for (final pending in [
    record.pending,
    if (record.successorPending case final successor?) successor,
  ]) {
    switch (translateOldOp(pending.op)) {
      case OldOpTranslated(:final op):
        ops.add(op);
      case OldOpNotTranslated(:final why):
        return OldRecordNotTranslated(why);
    }
  }
  return OldRecordTranslated(ops);
}

List<DurableOutboxRecord> inRecordOrder(Iterable<DurableOutboxRecord> records) {
  int placeOf(DurableOutboxRecord record) =>
      record.entityKey.kind == EntitySyncKeyKind.pageChange ? 0 : 1;
  return [...records]..sort((left, right) {
      final made = left.createdAt.compareTo(right.createdAt);
      if (made != 0) return made;
      final place = placeOf(left).compareTo(placeOf(right));
      if (place != 0) return place;
      return (left.pageChangeSequence ?? 0)
          .compareTo(right.pageChangeSequence ?? 0);
    });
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

  bool holdsWorkFor(String strategyPublicId, Account account) => _outbox
      .workFor(strategyPublicId, accountId: account.subject)
      .any((record) => !_leftThisRun.contains(record.storageKey));

  void _leave(List<DurableOutboxRecord> records, String why) {
    _leftThisRun.addAll([for (final record in records) record.storageKey]);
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
        if (!_leftThisRun.contains(record.storageKey)) record,
    ];
    if (records.isEmpty) return const NoOldWork();
    final moving = <DurableOutboxRecord>[];
    final ops = <StrategyOp>[];
    final untranslated = <String>[];
    for (final record in inRecordOrder(records)) {
      switch (translateOldRecord(record)) {
        case OldRecordTranslated(ops: final translated):
          moving.add(record);
          ops.addAll(translated);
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
    final held = {
      for (final entry in cloud.queue.entries) entry.id,
      for (final work in cloud.queue.landed) work.op.opId,
      if (cloud.queue.strategy.setAside case SetAside(:final entries))
        for (final entry in entries) entry.id,
    };
    final unmoved = [
      for (final op in ops)
        if (!held.contains(op.opId)) op,
    ];
    if (unmoved.isNotEmpty) {
      final AnsweredBatch answered;
      try {
        answered = await store.commitEachAs(
          account,
          strategyPublicId,
          unmoved,
          seen: seen,
          made: MadeByAnOlderBuild(),
        );
      } catch (error) {
        return OldWorkWaits('the store threw: $error');
      }
      switch (answered) {
        case Saved() || NothingToSave():
          break;
        case Refused(:final reason):
          _leave(moving, 'the store refused it: $reason');
          return OldWorkLeft('the store refused it: $reason');
        case NotSaved(:final failure):
          return OldWorkWaits('the store did not save it: $failure');
        case SaveInDoubt(:final failure):
          return OldWorkWaits('the store is in doubt whether it saved it: '
              '$failure');
      }
    }
    return switch (await _outbox.remove(moving)) {
      OldRecordsGone() => OldWorkMoved(unmoved.length),
      OldRecordsNotRemoved(:final why) =>
        OldWorkWaits('moved, but the old outbox kept it: $why'),
    };
  }
}
