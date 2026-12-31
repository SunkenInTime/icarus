part of '../drive_cloud_store.dart';

final class CloudStoreLine {
  const CloudStoreLine(
    this.text, {
    required this.problem,
    this.unjudgedPages = const [],
  });

  final String text;
  final bool problem;
  final List<String> unjudgedPages;
}

final class CloudStoreLog {
  CloudStoreLog({this.finalWait = const Duration(seconds: 30)});

  final Duration finalWait;

  StreamSubscription<SenderView>? _senderViews;
  CloudSender? _watched;
  var stopArmed = false;
  var recoversStops = false;

  bool get _stoppedByTheScript =>
      (stopArmed && SlowedEngine.doubtedACommit) || recoversStops;

  static bool _threwForTheScript(CloudSender sender) => switch (sender.threw) {
        (error: StateError(:final message), stack: _) =>
          message == SenderStepThrows.words,
        _ => false,
      };
  final _senderLines = <CloudStoreLine Function()>[];
  int _senderReportsRead = 0;
  final expected = <ExpectedStrategy>[];

  /// The script only looks, so there is no strategy for it to name.
  var onlyLooks = false;

  bool get _mayNameNone => onlyLooks || _comparedBeforeDeleting.isNotEmpty;
  final lagging = <LaggingRow>[];
  final _comparedBeforeDeleting = <String>{};
  final _heldForLostAccess = <String>{};

  final _leftUnsent = <String>{};
  final _keptUnsentItems = <String>{};
  bool Function() _stillStopped = () => false;

  Future<CloudStoreLine> sendingStopped(
    ProviderContainer c,
    String itemId,
  ) async {
    final run = c.read(senderRunProvider);
    if (run is! SenderStopped) throw StateError('sending runs: $run');
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final unsent = [
      for (final entry in cloud.queue.entries)
        if (entry case PendingOp(:final op)
            when op.toJson().values.contains(itemId))
          entry.id,
    ];
    if (unsent.isEmpty) {
      throw StateError('nothing in the queue of $strategyId for $itemId');
    }
    _leftUnsent.addAll(unsent);
    _keptUnsentItems.add(itemId);
    _stillStopped = () => c.read(senderRunProvider) is SenderStopped;
    return CloudStoreLine(
      'CLOUDSTORE sending stopped (${run.threw}); ${unsent.join(', ')} for '
      '$itemId kept in the store unsent; the run may end with them there',
      problem: false,
    );
  }

  Future<CloudStoreLine> heldForLostAccess(
    ProviderContainer c, {
    int? entries,
  }) async {
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    final standing = standingOf(cloud.queue);
    if (standing != Standing.editAccessLost ||
        cloud.queue.entries.isEmpty ||
        (entries != null && cloud.queue.entries.length != entries)) {
      throw StateError(
        '$strategyId is not held for lost edit access: standing '
        '${standing.name}, ${cloud.queue.entries.length} entries'
        '${entries == null ? '' : ', expected $entries'}',
      );
    }
    _heldForLostAccess.add(strategyId);
    return CloudStoreLine(
      'CLOUDSTORE $strategyId is held for lost edit access with '
      '${cloud.queue.entries.length} entries unsent; the run may end with '
      'them held',
      problem: false,
    );
  }

  Future<CloudStoreLine> nothingQueued(ProviderContainer c) async {
    final strategyId = storedCloudStrategy(c);
    final cloud = switch (await _storeOf(c).readStrategy(strategyId)) {
      Found(value: StrategyContent(sync: final CloudStrategy cloud)) => cloud,
      final other => throw StateError('$strategyId could not be read: $other'),
    };
    if (cloud.queue.entries.isNotEmpty) {
      throw StateError(
        '$strategyId still queues '
        '${[for (final entry in cloud.queue.entries) entry.id].join(', ')}',
      );
    }
    _heldForLostAccess.remove(strategyId);
    return CloudStoreLine(
      'CLOUDSTORE $strategyId queues nothing, standing '
      '${standingOf(cloud.queue).name}; the run must end with nothing held',
      problem: false,
    );
  }

  Future<List<CloudStoreLine>> beforeDeleting(
    ProviderContainer c,
    String folderName,
  ) async {
    final sender = _sending(c);
    if (sender == null || expected.isEmpty) return const [];
    final repository = c.read(convexStrategyRepositoryProvider);
    final inFolder = {
      for (final entry in await repository.fetchFolders())
        if (entry.folder.name == folderName)
          for (final listed
              in await repository.fetchStrategiesForFolder(entry.folder.id))
            listed.strategy.id,
    };
    final named = [
      for (final wanted in expected)
        if (inFolder.contains(wanted.id)) wanted,
    ];
    if (named.isEmpty) return const [];
    final names = named.map((wanted) => '"${wanted.name}"').join(', ');
    final deadline = DateTime.now().add(finalWait);
    while (sender.busy && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (sender.busy) {
      return [
        CloudStoreLine(
          'CLOUDSTORE $names was not compared with the server before the '
          'script deleted it: the sender was still in a step or had a call out',
          problem: true,
        ),
      ];
    }
    expected.removeWhere(named.contains);
    _comparedBeforeDeleting.addAll(named.map((wanted) => wanted.id));
    return _compareWithServer(
      c,
      sender.store.store,
      when: 'before the script deleted $names',
      expected: named,
      lagging: lagging,
    );
  }

  Future<List<CloudStoreLine>> beforeLosingAccess(ProviderContainer c) async {
    final sender = _sending(c);
    if (sender == null || expected.isEmpty) return const [];
    final named = [...expected];
    final names = named.map((wanted) => '"${wanted.name}"').join(', ');
    final deadline = DateTime.now().add(finalWait);
    while (sender.busy && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (sender.busy) {
      return [
        CloudStoreLine(
          'CLOUDSTORE $names was not compared with the server before the '
          'account lost access: the sender was still in a step or had a call '
          'out',
          problem: true,
        ),
      ];
    }
    expected.clear();
    _comparedBeforeDeleting.addAll(named.map((wanted) => wanted.id));
    return _compareWithServer(
      c,
      sender.store.store,
      when: 'before the account lost access to $names',
      expected: named,
      lagging: lagging,
    );
  }

  void _watchSender(ProviderContainer c) {
    final sender = _sending(c);
    if (sender == null || identical(sender, _watched)) return;
    unawaited(_senderViews?.cancel());
    _watched = sender;
    _senderReportsRead = 0;
    final first = CloudStoreLine(
      'CLOUDSTORE sender: ${_viewWords(sender.view)}',
      problem: false,
    );
    _senderLines.add(() => first);
    _senderViews = sender.views.listen((next) {
      final said = 'CLOUDSTORE sender at ${_clockTime(DateTime.now())}: '
          '${_viewWords(next)}';
      final stop = next.run.startsWith('ended') &&
          !_stoppedByTheScript &&
          !_threwForTheScript(sender);
      _senderLines.add(
        () => stop && _nothingToSend(c, sender, next)
            ? CloudStoreLine('$said$_nothingToSendWords', problem: false)
            : CloudStoreLine(said, problem: stop),
      );
    });
  }

  List<CloudStoreLine> drain(ProviderContainer c) {
    return _senderDrain(c);
  }

  List<CloudStoreLine> _senderDrain(ProviderContainer c) {
    _watchSender(c);
    final sender = _sending(c);
    final senderReports = <SenderReport>[];
    if (sender != null) {
      final SenderStore(:reports, :reportsDropped) = sender.store;
      senderReports.addAll(
        reports.skip(max(0, _senderReportsRead - reportsDropped)),
      );
      _senderReportsRead = reportsDropped + reports.length;
    }
    final lines = [
      for (final line in _senderLines) line(),
      for (final report in senderReports)
        if (_senderReportLine(report) case final line?)
          switch (report) {
            WriteNotMade(trouble: StoreShut()) when _stoppedByTheScript =>
              CloudStoreLine(
                '${line.text} (the script stopped the store)',
                problem: false,
              ),
            WriteNotMade(
              trouble: ResultNotStored(why: RefusedResults.words),
            ) =>
              CloudStoreLine(
                '${line.text} (the script refused it)',
                problem: false,
              ),
            _ => line,
          },
    ];
    _senderLines.clear();
    return lines;
  }

  Future<List<CloudStoreLine>> end(
    ProviderContainer c, {
    required DateTime lastStep,
  }) async {
    return _senderEnd(c, lastStep);
  }

  Future<List<CloudStoreLine>> _senderEnd(
    ProviderContainer c,
    DateTime lastStep,
  ) async {
    final sender = _sending(c);
    if (sender == null) {
      return [
        CloudStoreLine(
          'CLOUDSTORE the sender never started: '
          '${switch (c.read(cloudSenderProvider.notifier)) {
            CloudSenderNotifier(opened: final opened?) => _opened(opened),
            CloudSenderNotifier(openingThrew: final error?) =>
              'opening the store threw: $error',
            _ => 'the store had not opened',
          }}',
          problem: true,
        ),
      ];
    }
    final deadline = lastStep.add(finalWait);
    final stopping = await _senderStopped(c, deadline);
    if (sender.busy) {
      return [
        ..._senderDrain(c),
        ...stopping,
        const CloudStoreLine(
          'CLOUDSTORE the store was not compared with the server: the sender '
          'was still in a step or had a call out, so the store could still '
          'change',
          problem: true,
        ),
      ];
    }
    final left = await _workLeftOrHeld(sender.store.store);
    final asLeft = _heldAheadExcused(await _compareWithServer(
      c,
      sender.store.store,
      when: 'as the run left the store',
      expected: expected,
      lagging: lagging,
      mayNameNone: _mayNameNone,
    ));
    final reads = <String, int>{};
    for (final report in sender.store.reports) {
      if (report case ReadRecorded(:final why)) {
        reads[why] = (reads[why] ?? 0) + 1;
      }
    }
    return [
      ..._senderDrain(c),
      ...stopping,
      ...left,
      ...asLeft,
      CloudStoreLine(
        'CLOUDSTORE the sender made ${sender.reads} named reads, '
        '${reads.values.fold(0, (a, b) => a + b)} recorded'
        '${[
          for (final MapEntry(:key, :value) in reads.entries)
            ', $value because $key'
        ].join()}',
        problem: false,
      ),
    ];
  }

  Future<List<CloudStoreLine>> _senderStopped(
    ProviderContainer c,
    DateTime deadline,
  ) async {
    final sender = _sending(c);
    if (sender == null) return const [];
    sender.hold('the run ended');
    while (sender.busy) {
      if (DateTime.now().isAfter(deadline)) {
        return [
          CloudStoreLine(
            'CLOUDSTORE the sender had not finished by the end: '
            '${_viewWords(sender.view)}',
            problem: true,
          ),
        ];
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return [
      if (sender.ended case final why?)
        _nothingToSend(c, sender, sender.view)
            ? CloudStoreLine(
                'CLOUDSTORE the sender ended: $why$_nothingToSendWords',
                problem: false,
              )
            : CloudStoreLine(
                'CLOUDSTORE the sender ended: $why',
                problem: !_threwForTheScript(sender),
              ),
    ];
  }

  Future<List<CloudStoreLine>> _workLeft(LibraryStore store) async => [
        for (final (strategyId, cloud) in await _cloudQueues(store)) ...[
          for (final entry in cloud.queue.entries)
            CloudStoreLine(
              'CLOUDSTORE work left in the queue of $strategyId: ${entry.id} '
              '${cloud.views[entry.id]?.state}',
              problem: true,
            ),
          ..._landedLines(strategyId, cloud),
        ],
      ];

  Future<List<CloudStoreLine>> _workLeftOrHeld(LibraryStore store) async {
    final queues = await _cloudQueues(store);
    final held = {
      for (final (strategyId, cloud) in queues)
        if (_heldForLostAccess.contains(strategyId) &&
            standingOf(cloud.queue) == Standing.editAccessLost)
          strategyId,
    };
    return [
      for (final line in await _workLeft(store))
        if (line.problem &&
            held.any((strategyId) => line.text.startsWith(
                'CLOUDSTORE work left in the queue of $strategyId:')))
          CloudStoreLine(
            '${line.text}, held for lost edit access as the script expects',
            problem: false,
          )
        else if (line.problem &&
            _stillStopped() &&
            _leftUnsent.any((opId) => line.text.contains(': $opId ')))
          CloudStoreLine(
            '${line.text}, kept unsent while sending is stopped, as the '
            'script expects',
            problem: false,
          )
        else
          line,
    ];
  }

  List<CloudStoreLine> _heldAheadExcused(List<CloudStoreLine> lines) => [
        for (final line in lines)
          if (line.problem && _heldAhead(line.text))
            CloudStoreLine(
              '${line.text}, ahead with work held for lost edit access as '
              'the script expects',
              problem: false,
            )
          else if (line.problem &&
              _stillStopped() &&
              _keptUnsentItems.any(
                (item) => line.text.endsWith('item $item: only in the store'),
              ))
            CloudStoreLine(
              '${line.text}, kept unsent while sending is stopped, as the '
              'script expects',
              problem: false,
            )
          else
            line,
      ];

  bool _heldAhead(String text) {
    for (final strategyId in _heldForLostAccess) {
      final prefix = RegExp(r'^CLOUDSTORE compared [^:]+: '
          '${RegExp.escape(strategyId)}: ');
      final match = prefix.firstMatch(text);
      if (match == null) continue;
      final ahead = _olderRevision.firstMatch(text.substring(match.end));
      if (ahead != null && int.parse(ahead[2]!) > int.parse(ahead[3]!)) {
        return true;
      }
    }
    return false;
  }

  static List<CloudStoreLine> _landedLines(
    String strategyId,
    CloudStrategy cloud,
  ) {
    final reading = Retiring.landedByPage(cloud)
        .values
        .fold(0, (count, works) => count + works.length);
    final onRecord = _onRecordForUndo(cloud);
    final waiting = cloud.queue.landed.length - reading - onRecord;
    return [
      if (onRecord > 0)
        CloudStoreLine(
          'CLOUDSTORE $onRecord deletes of $strategyId kept on record for an '
          'undo',
          problem: false,
        ),
      if (reading > 0)
        CloudStoreLine(
          'CLOUDSTORE $reading landed ops of $strategyId wait for a result '
          'to show them',
          problem: false,
        ),
      if (waiting > 0)
        CloudStoreLine(
          'CLOUDSTORE $waiting landed ops of $strategyId: '
          '${StallExit.landedItemNotShown.title.toLowerCase()}',
          problem: false,
        ),
    ];
  }

  List<CloudStoreLine> closeFailed(ProviderContainer c, Object error) {
    return [
      CloudStoreLine(
        'CLOUDSTORE closing the store failed: $error',
        problem: true,
      ),
    ];
  }

  Future<List<CloudStoreLine>> readBack(ProviderContainer c) async {
    return _heldAheadExcused(await _namedReadBack(
        c, expected, lagging, _mayNameNone));
  }
}

Future<List<CloudStoreLine>> _namedReadBack(
  ProviderContainer c,
  List<ExpectedStrategy> expected,
  List<LaggingRow> lagging,
  bool mayNameNone,
) async {
  final sender = _sending(c);
  final opened = c.read(cloudSenderProvider.notifier).opened;
  if (sender == null || opened is! LibraryStoreReady) return const [];
  if (c.read(libraryStoreProvider) is! LibraryStoreClosed) {
    return const [
      CloudStoreLine(
        'CLOUDSTORE read back skipped: the store was not closed',
        problem: true,
      ),
    ];
  }
  switch (await openLibraryStore(opened.place, build: sender.build)) {
    case LibraryStoreReady(:final store, :final closeEngine):
      try {
        return await _compareWithServer(
          c,
          store,
          when: 'after reopening the store',
          expected: expected,
          lagging: lagging,
          mayNameNone: mayNameNone,
        );
      } finally {
        await store.close();
        await closeEngine();
      }
    case final other:
      return [
        CloudStoreLine(
          'CLOUDSTORE read back could not reopen the store: ${_opened(other)}',
          problem: true,
        ),
      ];
  }
}


String _clockTime(DateTime time) => '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}:'
    '${time.second.toString().padLeft(2, '0')}.'
    '${time.millisecond.toString().padLeft(3, '0')}';

String _eventWords(QueueEvent event) => switch (event) {
      OpAnswered(
        :final attempt,
        answer: AppliedAnswer(:final opId, :final revision)
      ) =>
        'attempt $attempt: $opId applied at revision $revision',
      OpAnswered(
        :final attempt,
        answer: NoopAnswer(:final opId, :final revision, :final replay)
      ) =>
        'attempt $attempt: $opId changed nothing at revision $revision (${replay.name})',
      OpAnswered(:final attempt, answer: NoopWithoutRevision(:final opId)) =>
        'attempt $attempt: $opId changed nothing',
      OpAnswered(
        :final attempt,
        answer: RejectedAnswer(:final opId, :final reason)
      ) =>
        'attempt $attempt: $opId rejected (${reason.wireName})',
      OpAnswered(
        :final attempt,
        answer: FailedAnswer(:final opId, :final code)
      ) =>
        'attempt $attempt: $opId failed ($code)',
      TransportFailed(:final attempt, :final failure) =>
        'attempt $attempt: no answer (${failure.name})',
      BatchRefused(:final attempt, :final refusal) =>
        'attempt $attempt refused whole (${refusal.name})',
      BatchAccountMismatch(:final attempt) =>
        'attempt $attempt refused for another account',
      ClaimReleased(:final attempt) => 'attempt $attempt given back unsent',
      UserUsedCloud(:final opId) =>
        'the user took the cloud\'s version of $opId',
      ServerTimeHeld(:final serverTime, :final session) =>
        'server time $serverTime held for session $session',
      _ => '${event.runtimeType}',
    };

String _opened(LibraryStoreOpened opened) => switch (opened) {
      LibraryStoreReady() => 'opened',
      LibraryStoreHeldElsewhere() => 'held by another instance of the app',
      LibraryStoreRefused(:final failure) =>
        '${storageFailureWords(failure, StoreStep.opening)} ($failure)',
      LibraryStoreTooSmall(:final maxKeyLength) =>
        'the engine holds keys of only $maxKeyLength characters',
      LibraryStoreStopped(:final failure) => 'stopped: $failure',
    };
