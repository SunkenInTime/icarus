part of '../drive_cloud_store.dart';

Future<List<(String, CloudStrategy)>> _cloudQueues(LibraryStore store) async =>
    (await _cloudQueuesAndRefusals(store)).queues;

Future<({List<(String, CloudStrategy)> queues, List<String> refused})>
    _cloudQueuesAndRefusals(LibraryStore store) async {
  final queues = <(String, CloudStrategy)>[];
  for (final strategyId in _storedCloudStrategies(store)) {
    if (store.refusedStrategies.containsKey(strategyId)) continue;
    switch (await store.readStrategy(strategyId)) {
      case Found(value: StrategyContent(sync: final CloudStrategy cloud)):
        queues.add((strategyId, cloud));
      case InUnreadableStrategy(
          listing: UnreadableStrategyListing(refused: StoredRowsDisagree()),
        ):
        break;
      case final other:
        throw StateError('the queue of $strategyId could not be read: $other');
    }
  }
  final refused = store.refusedStrategies;
  return (
    queues: [
      for (final queue in queues)
        if (!refused.containsKey(queue.$1)) queue,
    ],
    refused: [
      for (final MapEntry(key: strategyId, value: refusal) in refused.entries)
        '$strategyId is refused by the store, so its work is not sent: '
            '${refusal.reason}',
    ],
  );
}

int _onRecordForUndo(CloudStrategy cloud) =>
    cloud.queue.landed.length - Retiring.waitingForAResult(cloud).length;

Future<String> waitStoreSent(
  ProviderContainer c,
  Duration within, {
  bool landedMayWait = false,
}) =>
    waitStoreSentIn(
      _storeOf(c),
      within,
      landedMayWait: landedMayWait,
      senderWords: () => _senderWords(c),
    );

Future<String> waitStoreSentIn(
  LibraryStore store,
  Duration within, {
  bool landedMayWait = false,
  required String Function() senderWords,
}) async {
  final until = DateTime.now().add(within);
  while (true) {
    final (:queues, :refused) = await _cloudQueuesAndRefusals(store);
    if (refused.isNotEmpty) throw StateError(refused.join('; '));
    if (queues.isEmpty) {
      throw StateError('the store lists no cloud queue to wait on');
    }
    final left = [
      for (final (strategyId, cloud) in queues)
        if (cloud.queue.entries.isNotEmpty ||
            (!landedMayWait && Retiring.waitingForAResult(cloud).isNotEmpty))
          '$strategyId: ${cloud.queue.entries.length} entries, '
              '${Retiring.waitingForAResult(cloud).length} landed',
    ];
    if (left.isEmpty) {
      final landed = [
        for (final (strategyId, cloud) in queues)
          if (Retiring.waitingForAResult(cloud).isNotEmpty)
            '${Retiring.waitingForAResult(cloud).length} landed ops of '
                '$strategyId',
      ];
      final onRecord = [
        for (final (strategyId, cloud) in queues)
          if (_onRecordForUndo(cloud) > 0)
            '${_onRecordForUndo(cloud)} deletes of $strategyId',
      ];
      return 'CLOUDSTORE every queue is empty and '
          '${landed.isEmpty ? 'no landed work waits for a result' : '${landed.join(', ')} wait for a result'}'
          '${onRecord.isEmpty ? '' : '; ${onRecord.join(', ')} kept on record for an undo'}'
          '; sender ${senderWords()}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'work left after ${within.inSeconds} s: ${left.join('; ')}; sender '
        '${senderWords()}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<List<String>> storeQueueRecords(ProviderContainer c) async => [
      for (final (strategyId, cloud) in await _cloudQueues(_storeOf(c)))
        'CLOUDSTORE record of $strategyId: written in strategy life '
            '${cloud.queue.shown.strategy?.life}; queued '
            '[${[
          for (final entry in cloud.queue.entries)
            if (entry is PendingOp)
              '${entry.id} ${entry.op.type.wireName} life '
                  '${expectedLifeOf(entry)} strategy life ${entry.strategyLife} '
                  '${cloud.views[entry.id]?.state}',
        ].join('; ')}]; set aside ${switch (cloud.queue.strategy.setAside) {
          SetAside(:final generations) => [
              for (final generation in generations)
                '$generation: '
                    '${generation.entries.map((entry) => entry.id).join(', ')}',
            ].join('; '),
          NothingSetAside() => 'nothing',
        }}; tally ${Tally.of(cloud.queue, DateTime.now()).toJson()}',
    ];

Future<List<String>> storeNeedsYou(ProviderContainer c) async {
  final lines = <String>[];
  for (final (strategyId, cloud) in await _cloudQueues(_storeOf(c))) {
    for (final entry in cloud.queue.entries) {
      if (cloud.views[entry.id]?.state case NeedsUser(:final reason)) {
        lines.add(
          'CLOUDSTORE needs you: ${entry.id} of $strategyId, ${reason.runtimeType} '
          '$reason',
        );
      }
    }
  }
  if (lines.isEmpty) throw StateError('no entry needs the user');
  return lines;
}

Future<String> storeUseCloud(ProviderContainer c, String itemId) async {
  final store = _storeOf(c);
  final strategyId = await _strategyHolding(store, itemId);
  final chosen = await useCloudAs(store, _signedIn(c), strategyId);
  return 'CLOUDSTORE used the cloud\'s version for ${chosen.join(', ')} of '
      '$strategyId';
}

Future<String> _strategyHolding(LibraryStore store, String itemId) async {
  for (final strategyId in _storedCloudStrategies(store)) {
    final read = await store.readStrategy(strategyId);
    if (read is! Found<StrategyContent>) continue;
    for (final page in read.value.pages) {
      final content = await store.readPage(strategyId, page.publicId);
      if (content is! Found<PageContent>) continue;
      if (content.value.elements.any((element) => element.publicId == itemId)) {
        return strategyId;
      }
    }
  }
  throw StateError('the store holds no item $itemId');
}

Future<List<String>> useCloudAs(
  LibraryStore store,
  Account signedIn,
  String strategyId,
) async {
  final CloudStrategy cloud;
  switch (await store.readStrategy(strategyId)) {
    case Found(value: StrategyContent(sync: final CloudStrategy found)):
      cloud = found;
    case final other:
      throw StateError('the queue of $strategyId could not be read: $other');
  }
  final chosen = [
    for (final entry in cloud.queue.entries)
      if (cloud.views[entry.id]?.state is NeedsUser) entry.id,
  ];
  if (chosen.isEmpty)
    throw StateError('no entry of $strategyId needs the user');
  for (final opId in chosen) {
    switch (await store.record(signedIn, strategyId, [UserUsedCloud(opId)])) {
      case Saved(:final value):
        for (final outcome in value.outcomes) {
          if (outcome case ReportNotApplicable(:final why)) {
            throw StateError('use cloud for $opId was not applied: $why');
          }
        }
      case NothingToSave():
        throw StateError('use cloud for $opId changed nothing');
      case Refused(:final reason):
        throw StateError('use cloud for $opId was refused: $reason');
      case NotSaved(:final failure):
        throw StateError(
          'use cloud for $opId was not written: '
          '${storageFailureWords(failure, StoreStep.refusedSave)}',
        );
      case SaveInDoubt(:final failure):
        throw StateError(
          'use cloud for $opId may not have been written: '
          '${storageFailureWords(failure, StoreStep.saveInDoubt)}',
        );
    }
  }
  return chosen;
}

Future<String> waitStoreHeld(
  ProviderContainer c,
  Duration within, {
  bool bySender = false,
}) async {
  final strategyId = storedCloudStrategy(c);
  final until = DateTime.now().add(within);
  while (true) {
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final sender = _sender(c);
    final viewer = sender.readWord(strategyId);
    if (standingOf(cloud.queue) == Standing.editAccessLost &&
        sender.callOf(strategyId) is NothingOut &&
        cloud.queue.entries.isNotEmpty &&
        viewer != null &&
        viewer.cannot == null &&
        (!bySender ||
            (viewer.from == WordFrom.accessCheck &&
                viewer.connection == sender.inputs.connection))) {
      return 'CLOUDSTORE $strategyId is held for lost edit access with '
          '${cloud.queue.entries.length} entries unsent, and its page list '
          'said this account can only view it'
          '${bySender ? ' (the sender\'s own read on connection ${viewer.connection}, check ${sender.accessChecks(strategyId)?.count})' : ''}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        '$strategyId was not held for lost edit access with a viewer\'s '
        '${bySender ? 'answer from the sender\'s own read ' : 'answer '}within ${within.inSeconds} s: standing '
        '${standingOf(cloud.queue).name}, ${cloud.queue.entries.length} '
        'entries, viewer answer $viewer; sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

Future<String> waitStoreSending(ProviderContainer c, Duration within) async {
  final sender = _sender(c);
  final until = DateTime.now().add(within);
  while (true) {
    if (sender.callOf(storedCloudStrategy(c))
        case SendOut(:final batch, :final session)) {
      return 'CLOUDSTORE the sender had a send in flight when this step '
          'looked: ${batch.ops.length} ops in session $session; sender '
          '${_senderWords(c)}';
    }
    if (DateTime.now().isAfter(until)) {
      throw StateError(
        'the sender had no send in flight within ${within.inSeconds} s; '
        'sender ${_senderWords(c)}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

List<String> storeSessionOpenings(
  ProviderContainer c, {
  required bool stampExpected,
}) =>
    [
      reconnectSessionOpening(
        _sender(c).store.reports,
        storedCloudStrategy(c),
        stampExpected: stampExpected,
      ),
    ];

({int cut, int session}) _cutIn(List<SenderReport> reports, String strategyId) {
  final binds = [
    for (final (index, report) in reports.indexed)
      if (report
          case SessionOpenedFor(
            strategyId: final id,
            :final session,
            :final stamp,
          ) when id == strategyId)
        (index: index, session: session, connection: stamp.connection),
  ];
  final connections = {for (final bind in binds) bind.connection};
  if (binds.isEmpty || connections.length != 2) {
    throw StateError(
      'the sender bound $strategyId on ${connections.length} connections, '
      'not two, so the cut cannot be told apart',
    );
  }
  final first = binds.first.connection;
  final at = binds.indexWhere((bind) => bind.connection != first);
  return (cut: binds[at - 1].index, session: binds[at].session);
}

String reconnectSessionOpening(
  List<SenderReport> reports,
  String strategyId, {
  required bool stampExpected,
}) {
  final (:cut, :session) = _cutIn(reports, strategyId);
  final opened = [
    for (final report in reports.sublist(cut + 1))
      if (report
          case EventsWritten(
            strategyId: final id,
            :final events,
            :final effects
          ) when id == strategyId)
        for (final opening in effects.whereType<SessionOpened>())
          (session: opening.session, by: _openedBy(events)),
  ];
  String words(({int session, String? by}) opening) =>
      'session ${opening.session} by ${opening.by ?? 'a result\'s stamp'}';
  if (opened case [final only] when only.session == session) {
    if (stampExpected && only.by != null) {
      throw StateError(
        'the reconnect after the cut bound $strategyId to ${words(only)}, '
        'not by a result\'s stamp',
      );
    }
    return 'CLOUDSTORE the reconnect after the cut bound $strategyId to '
        '${words(only)}, the one session opened from the cut to the end of '
        'the run';
  }
  throw StateError(
    'the reconnect after the cut bound session $session of $strategyId, and '
    'from the cut to the end of the run the store opened '
    '${opened.isEmpty ? 'no session' : opened.map(words).join(', ')}, not '
    'that session alone',
  );
}

String storeResultsDropped(ProviderContainer c) {
  final strategyId = storedCloudStrategy(c);
  final dropped = [
    for (final report in _sender(c).store.reports)
      if (report case StoredResultsDroppedReport(:final dropped)
          when report.strategyId == strategyId)
        dropped,
  ];
  if (dropped case [final only]) {
    return 'CLOUDSTORE the sender reported once that the stored results of '
        '$strategyId were dropped: ${only.group}: ${only.problem}';
  }
  throw StateError(
    'the sender reported ${dropped.length} drops of the stored results of '
    '$strategyId, not one',
  );
}

List<String> storeAnswerLostAndResent(ProviderContainer c) => [
      lostAnswerResent(_sender(c).store.reports, storedCloudStrategy(c)),
    ];

String storeResentAsApplied(ProviderContainer c) {
  final strategyId = storedCloudStrategy(c);
  final answers = [
    for (final report in _sender(c).store.reports)
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        for (final event in report.events)
          if (event case OpAnswered(:final attempt, :final answer)
              when report.effects
                  .contains(AnswerAdmitted(attempt, opId: answer.opId)))
            (attempt: attempt, answer: answer),
  ];
  for (final (:attempt, :answer) in answers) {
    if (answer case NoopAnswer(replay: NoopReplay.appliedWhenFirstReceived)) {
      return 'CLOUDSTORE ${answer.opId} was sent again in attempt $attempt, '
          'and the server answered it as applied when first received';
    }
  }
  throw StateError(
    'did not reach the case: no op this page sent was answered as applied '
    'when first received; answers admitted: '
    '${answers.isEmpty ? 'none' : answers.map((a) => '${a.answer.opId} '
        '${_answerWords(a.answer)} in attempt ${a.attempt}').join(', ')}',
  );
}

String _answerWords(OpAnswer answer) => switch (answer) {
      AppliedAnswer(:final revision) => 'applied at revision $revision',
      NoopAnswer(:final replay) => 'changed nothing (${replay.name})',
      NoopWithoutRevision() => 'changed nothing, with no revision',
      RejectedAnswer(:final reason) => 'rejected (${reason.name})',
      FailedAnswer(:final message) => 'failed ($message)',
      AnswerWithoutLife(replay: NoopReplay.appliedWhenFirstReceived) =>
        'applied when first received, answered with no life',
      AnswerWithoutLife() => 'answered with no life',
    };

sealed class _Resend {
  const _Resend(this.words);

  final String words;
}

final class _AnsweredAsApplied extends _Resend {
  const _AnsweredAsApplied(super.words);
}

final class _NeverReceived extends _Resend {
  const _NeverReceived(super.words);
}

final class _ResendWrong extends _Resend {
  const _ResendWrong(super.words);
}

String lostAnswerResent(List<SenderReport> reports, String strategyId) {
  final sent = <int, ClaimedBatch>{
    for (final report in reports)
      if (report case BatchSentAs(strategyId: final id, :final batch)
          when id == strategyId)
        batch.attempt: batch,
  };
  final writes = [
    for (final report in reports)
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        report,
  ];
  final (:cut, session: _) = _cutIn(reports, strategyId);
  final lost = <int, String>{};
  for (final write in [
    for (final report in reports.sublist(cut + 1))
      if (report case EventsWritten(strategyId: final id) when id == strategyId)
        report,
  ]) {
    final admitted = {
      for (final effect in write.effects)
        if (effect case AnswerAdmitted(:final attempt)) attempt,
    };
    for (final event in write.events) {
      switch (event) {
        case TransportFailed(:final attempt, :final failure)
            when sent.containsKey(attempt):
          lost[attempt] ??= 'no answer came (${failure.name})';
        case OpAnswered(:final attempt, :final point) ||
                BatchRefused(:final attempt, :final point) ||
                BatchAccountMismatch(:final attempt, :final point)
            when sent.containsKey(attempt) && !admitted.contains(attempt):
          lost[attempt] ??= 'its answer came on connection '
              '${point.connection}, which had ended';
        case _:
          break;
      }
    }
  }
  if (lost.isEmpty) {
    throw StateError(
      'did not reach the case: none of the ${sent.length} batches sent for '
      '$strategyId had its answer closed as lost after the cut',
    );
  }
  OpAnswer? admittedAnswer(int attempt, String opId) {
    for (final write in writes) {
      if (!write.effects.contains(AnswerAdmitted(attempt, opId: opId))) {
        continue;
      }
      for (final event in write.events) {
        if (event case OpAnswered(attempt: final at, :final answer)
            when at == attempt && answer.opId == opId) {
          return answer;
        }
      }
    }
    return null;
  }

  final resends = <_Resend>[];
  for (final MapEntry(key: attempt, value: how) in lost.entries) {
    final ops = {for (final op in sent[attempt]!.ops) op.opId};
    final again = [
      for (final later in sent.values)
        if (later.attempt > attempt)
          for (final op in later.ops)
            if (ops.contains(op.opId)) (attempt: later.attempt, opId: op.opId),
    ];
    if (again.isEmpty) {
      resends.add(
        _ResendWrong(
          'attempt $attempt was closed as lost ($how), and none of its ops '
          'was sent again',
        ),
      );
    }
    for (final (attempt: resent, :opId) in again) {
      final first = 'attempt $attempt was closed as lost ($how); $opId was '
          'sent again in attempt $resent';
      resends.add(switch (admittedAnswer(resent, opId)) {
        NoopAnswer(replay: NoopReplay.appliedWhenFirstReceived) =>
          _AnsweredAsApplied(
            '$first, and the server answered it as applied when first '
            'received',
          ),
        AppliedAnswer() => _NeverReceived(
            '$first, and that send applied it: the server never received '
            'attempt $attempt',
          ),
        null => _ResendWrong('$first, and no answer to it was admitted'),
        final other => _ResendWrong(
            '$first, and the server answered ${other.runtimeType}',
          ),
      });
    }
  }
  if (resends.whereType<_AnsweredAsApplied>().firstOrNull case final done?) {
    return 'CLOUDSTORE ${done.words}';
  }
  final words = resends.map((resend) => resend.words).join('; ');
  if (resends.every((resend) => resend is _NeverReceived)) {
    throw StateError('did not reach the case: $words');
  }
  throw StateError(words);
}

String? _openedBy(List<QueueEvent> events) => switch (events
        .where(
          (event) =>
              event is ConnectionReturned ||
              event is AppRestarted ||
              event is AccountChanged,
        )
        .firstOrNull) {
      ConnectionReturned() => 'the reconnect event',
      AppRestarted() => 'the app start',
      AccountChanged() => 'an account change',
      _ => null,
    };

Future<List<String>> storeSyncStates(ProviderContainer c) async {
  final signedIn = switch (c.read(authProvider).user?.id) {
    final String id when id.isNotEmpty => SignedInAs(Account(id)),
    _ => const SignedOut(),
  };
  final library = _storeOf(c).library;
  if (library is! LibraryOpen) throw StateError('the store is shut');
  return [
    for (final summary in library.list.strategies)
      if (summary.sync case KeptInCloud(:final owner, :final tally))
        'CLOUDSTORE sync of ${summary.publicId} for $signedIn: '
            '${syncStateOf(owner, tally, network: Network.online, signedIn: signedIn)}, '
            'the work of $owner; run hold ${_sender(c).runHold ?? 'none'}; '
            'read hold ${_sender(c).cannotRead(summary.publicId) ?? 'none'}; '
            'could not resolve '
            '${_sender(c).couldNotResolve(summary.publicId) ?? 'nothing'}; '
            'inputs ${_sender(c).inputs}; '
            'sender ${_senderWords(c)}',
  ];
}

List<String> _storedCloudStrategies(LibraryStore store) {
  final library = store.library;
  if (library is! LibraryOpen) throw StateError('the store is shut');
  return [
    for (final summary in library.list.strategies)
      if (summary.sync is KeptInCloud || summary.sync is CloudUnverified)
        summary.publicId,
  ];
}

String storedCloudStrategy(ProviderContainer c) {
  final cloud = _storedCloudStrategies(_storeOf(c));
  if (cloud.length != 1) {
    throw StateError('the store holds ${cloud.length} cloud strategies');
  }
  return cloud.single;
}

Future<String> pageListRefusal(
  ProviderContainer c,
  String accountSubject,
) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final signedIn = c.read(authProvider).user?.id;
  if (signedIn == null || signedIn == accountSubject) {
    throw StateError(
      'a refusal needs a sign-in other than $accountSubject, and this one '
      'is $signedIn',
    );
  }
  try {
    await c
        .read(convexStrategyRepositoryProvider)
        .watchPageList(strategyId, accountSubject: accountSubject)
        .first
        .timeout(const Duration(seconds: 20));
  } catch (error) {
    if (!isAccountMismatchError(error)) rethrow;
    return 'CLOUDSTORE a page list read naming $accountSubject, signed in as '
        '$signedIn, was refused: $error';
  }
  throw StateError(
    'a page list read naming $accountSubject was answered while signed in '
    'as $signedIn',
  );
}

Future<String> batchRefusal(
  ProviderContainer c,
  String accountSubject, {
  required bool readsAccountMismatch,
}) async {
  final strategyId =
      c.read(remoteEditorSnapshotProvider).valueOrNull?.shell.header.publicId;
  if (strategyId == null) throw StateError('no cloud strategy is open');
  final signedIn = c.read(authProvider).user?.id;
  if (signedIn == null || signedIn == accountSubject) {
    throw StateError(
      'a refusal needs a sign-in other than $accountSubject, and this one '
      'is $signedIn',
    );
  }
  final expected = readsAccountMismatch
      ? isAccountMismatchError
      : isTypedConvexForbiddenError;
  try {
    await c
        .read(convexStrategyRepositoryProvider)
        .sendEmptyBatch(
          strategyPublicId: strategyId,
          accountSubject: accountSubject,
          readsAccountMismatch: readsAccountMismatch,
        )
        .timeout(const Duration(seconds: 20));
  } catch (error) {
    if (!expected(error)) rethrow;
    return 'CLOUDSTORE a batch naming $accountSubject, signed in as '
        '$signedIn, ${readsAccountMismatch ? 'reading' : 'not reading'} '
        'the mismatch, was refused: $error';
  }
  throw StateError(
    'a batch naming $accountSubject was answered while signed in as '
    '$signedIn',
  );
}
