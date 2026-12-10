import 'dart:io';

import 'package:icarus_library/icarus_library.dart';
import 'package:test/test.dart';

import 'cloud_support.dart';
import 'support.dart';

const tablePath = 'test/fixtures/cloud_transitions_snapshot.txt';

enum Kind {
  waiting,
  refusedAgain,
  heldBehindEntry,
  awaitingRowResult,
  awaitingPageResult,
  sending,
  unansweredUntilRetry,
  unansweredReady,
  rejected,
  failed,
  windowClosed,
  writtenLongAgo,
  retriesExhausted,
  deleteHeld,
  oversized,
  changedUnseen,
  refusedAsPageDeleted,
  retired,
}

Kind kindOf(QueueEntry entry, EntryView? view) => switch ((entry, view)) {
  (RetiredOp(), _) => Kind.retired,
  (PendingOp(), null) => throw StateError('a pending op always has a view'),
  (PendingOp(), final EntryView view) => switch (view.state) {
    Sending() => Kind.sending,
    NeedsUser(:final reason) => switch (reason) {
      RefusedByServer(refusal: RejectedByServer()) ||
      ChangedSinceDrawn() => Kind.rejected,
      RefusedByServer(refusal: FailedOnServer()) => Kind.failed,
      RefusedByServer(refusal: AnsweredWithoutLife()) => Kind.windowClosed,
      WindowClosed() => Kind.windowClosed,
      WrittenLongAgo() => Kind.writtenLongAgo,
      RetriesExhausted() => Kind.retriesExhausted,
      DeleteHeld() => Kind.deleteHeld,
      Oversized() => Kind.oversized,
      ChangedUnseen() => Kind.changedUnseen,
      RefusedAsPageDeleted() => Kind.refusedAsPageDeleted,
      RetiredFormat() => Kind.retired,
    },
    Waiting() || Unanswered() || RefusedAgain()
        when view.holds.any((hold) => hold is BehindEntry) =>
      Kind.heldBehindEntry,
    Waiting() || Unanswered() || RefusedAgain()
        when view.holds.any(
          (hold) => hold is AwaitingResult && hold.subject is RowResult,
        ) =>
      Kind.awaitingRowResult,
    Waiting() || Unanswered() || RefusedAgain()
        when view.holds.any(
          (hold) => hold is AwaitingResult && hold.subject is PageResult,
        ) =>
      Kind.awaitingPageResult,
    Unanswered() when view.holds.any((hold) => hold is UntilRetryTime) =>
      Kind.unansweredUntilRetry,
    Unanswered() => Kind.unansweredReady,
    RefusedAgain() => Kind.refusedAgain,
    Waiting() => Kind.waiting,
  },
};

final class Row {
  Row(this.label, this.build, {this.subject = 'x'});

  final String label;
  final Client Function() build;
  final String subject;
}

Client sentAndLost() {
  final client = Client()..edit(elementAdd('x'));
  final attempt = client.claim(['x']);
  return client
    ..must(TransportFailed(attempt, TransportFailure.network, at: now));
}

Client answered(OpAnswer answer, {StrategyOp? op}) {
  final client = Client()..edit(op ?? movePatch('x'));
  final attempt = client.claim(['x']);
  return client..must(OpAnswered(attempt, answer, point: tick()));
}

ElementAddOp putBack(String opId, StrategyRows rows) {
  final row = rows.element('e1')! as LiveElement;
  return ElementAddOp(
    opId: opId,
    elementPublicId: 'e1',
    pagePublicId: row.pagePublicId,
    payload: row.payload,
    sortIndex: row.sortIndex,
    expectedElementRevision: row.revision + 1,
  );
}

final rows = <Row>[
  Row('waiting, nothing ahead of it', () => Client()..edit(movePatch('x'))),
  Row('held behind an earlier edit of the row', () {
    final client = Client()..edit(movePatch('first'));
    client.claim(['first']);
    return client..edit(movePatch('x', expected: 2, x: 30));
  }),
  Row('a whole write behind a merge that landed where this device did not '
      'predict, waiting for the row\'s result', () {
    final client = Client()
      ..edit(movePatch('first', merge: FieldMerge(fields: ['position'])));
    final attempt = client.claim(['first']);
    client.must(
      OpAnswered(
        attempt,
        const AppliedAnswer('first', revision: 3, life: fixtureLife),
        point: tick(),
      ),
    );
    return client..edit(onVisible(client.visible, movePatch('x', x: 70)));
  }),
  Row(
    'page delete waiting for its page after this device\'s work landed where it did not predict',
    () {
      final client = Client()..edit(movePatch('first'));
      final attempt = client.claim(['first']);
      client.must(
        OpAnswered(
          attempt,
          const AppliedAnswer('first', revision: 3, life: fixtureLife),
          point: tick(),
        ),
      );
      return client..edit(pageDelete('x', 'page-a'));
    },
  ),
  Row('nothing queued, the page list owed', () {
    final client = Client()
      ..edit(
        const StrategyPatchOp(
          opId: 'x',
          expectedStrategyRevision: 1,
          name: 'Renamed',
        ),
      );
    final attempt = client.claim(['x']);
    return client
      ..must(
        OpAnswered(
          attempt,
          const RejectedAnswer(
            'x',
            RejectionReason.rowReplaced,
            NoServerCopy(),
          ),
          point: tick(),
        ),
      )
      ..must(const UserDiscarded('x'));
  }),
  Row('refused whole as STRATEGY_REPLACED, waiting for a page list of a '
      'later strategy life', () {
    final client = Client()..edit(movePatch('x'));
    final attempt = client.claim(['x']);
    return client..must(
      BatchRefused(attempt, BatchRefusal.strategyReplaced, point: tick()),
    );
  }),
  Row('set aside after the strategy was replaced', () {
    final client = Client()..edit(movePatch('x'));
    return client..arrive(
      headerReadOf(
        StrategyRowSet(
          strategy: strategyRow(
            createdAt: strategyCreatedAt.add(const Duration(days: 1)),
          ),
          pages: client.base.pages,
          settings: client.base.settings,
          elements: const [],
          lineupGroups: const [],
        ),
      ),
    );
  }),
  Row('sending in attempt 1', () {
    final client = Client()..edit(movePatch('x'));
    client.claim(['x']);
    return client;
  }),
  Row('unanswered, waiting for its retry time', sentAndLost),
  Row(
    'unanswered, ready to send again',
    () => sentAndLost()..clock = now.add(const Duration(minutes: 1)),
  ),
  Row(
    'refused whole as UNCHECKED_OUTSIDE_WINDOW, waiting to be sent again',
    () {
      final client = Client()..edit(movePatch('x'));
      final attempt = client.claim(['x']);
      return client..must(
        BatchRefused(
          attempt,
          BatchRefusal.uncheckedTooLate,
          at: now,
          point: tick(),
        ),
      );
    },
  ),
  Row(
    'needs user: rejected with revision_mismatch',
    () => answered(
      const RejectedAnswer(
        'x',
        RejectionReason.revisionMismatch,
        NoServerCopy(),
      ),
    ),
  ),
  Row(
    'needs user: failed on the server with INTERNAL_ERROR',
    () => answered(
      FailedAnswer('x', OtherFailure('INTERNAL_ERROR'), 'unexpected'),
    ),
  ),
  Row(
    'needs user: refused because its page was deleted',
    () => answered(
      const FailedAnswer('x', KnownFailure(FailureCode.pageDeleted), 'deleted'),
    ),
  ),
  Row('needs user: unanswered for 29 days', () {
    final client = sentAndLost()..clock = now.add(resendWindow);
    return client..queue = look(client.queue, client.at).queue;
  }),
  Row('needs user: written 29 days ago against a revision, never sent', () {
    final client = Client()..edit(movePatch('x'));
    client.clock = now.add(resendWindow);
    return client..queue = look(client.queue, client.at).queue;
  }),
  Row('needs user: retries exhausted', () {
    final client = Client()..edit(movePatch('x'));
    for (var i = 0; i < retriesBeforePause; i++) {
      final attempt = client.claim(['x']);
      client.must(TransportFailed(attempt, TransportFailure.network, at: now));
      client.clock = now.add(Duration(minutes: i + 1));
    }
    return client..clock = null;
  }),
  Row('needs user: page delete held, page changed (until #670)', () {
    final client = Client()..edit(pageDelete('x', 'page-a'));
    return client..read(
      withOp(
        withOp(initialRows(), movePatch('t', rotation: 45)),
        movePatch('u', expected: 2, rotation: 90),
      ),
    );
  }),
  Row('needs user: oversized', () {
    return Client()..edit(
      ElementPatchOp(
        opId: 'x',
        elementPublicId: 'e1',
        expectedElementRevision: 1,
        payload: agentPayload('e1', {'points': List.filled(8001, 0)}),
      ),
    );
  }),
  Row('needs user: a put-back after someone else deleted the row', () {
    final client = Client();
    final drawn = client.visible;
    client
      ..edit(elementDelete('del'))
      ..edit(putBack('x', drawn));
    final attempt = client.claim(['del']);
    return client..must(
      OpAnswered(
        attempt,
        const NoopAnswer(
          'del',
          revision: 2,
          replay: NoopReplay.notApplied,
          life: fixtureLife,
        ),
        point: tick(),
      ),
    );
  }),
  Row('a format this build no longer sends', () {
    final client = Client();
    client.queue = CloudQueue(
      entries: [
        RetiredOp(
          place: 0,
          opId: 'x',
          clientId: clientId,
          landing: Landing.mayHaveLanded,
          stored: const {'type': 'lineup.link.add'},
        ),
      ],
      attempts: const {},
      landed: const [],
      nextAttempt: 1,
      nextSession: client.queue.nextSession,
      shown: client.queue.shown,
      strategy: StrategyFacts.fresh,
      session: client.queue.session,
    );
    return client;
  }),
  Row('waiting, strategy deleted on the server', () {
    return Client()
      ..edit(movePatch('x'))
      ..arrive(const StrategyGone());
  }),
  Row('waiting, edit access lost', () {
    final client = Client()
      ..edit(movePatch('x'))
      ..edit(movePatch('y', elementId: 'e2'));
    final attempt = client.claim(['y']);
    return client..must(
      BatchRefused(attempt, BatchRefusal.editAccessRemoved, point: tick()),
    );
  }),
  Row('waiting, upgrade required', () {
    final client = Client()
      ..edit(movePatch('x'))
      ..edit(movePatch('y', elementId: 'e2'));
    final attempt = client.claim(['y']);
    return client..must(
      BatchRefused(attempt, BatchRefusal.upgradeRequired, point: tick()),
    );
  }),
];

final events = <String, QueueEvent Function(Client)>{
  'user edits another item': (c) =>
      c.editEvent(movePatch('z', elementId: 'e2')),
  'user edits the same item': (c) =>
      c.editEvent(movePatch('w', expected: 2, x: 30)),
  'claimed': (c) => BatchClaimed(clientId: clientId, opIds: ['x'], at: c.at),
  'claimed under another client id': (c) =>
      BatchClaimed(clientId: 'client-2', opIds: ['x'], at: c.at),
  'attempt 1 released': (c) => const ClaimReleased(1),
  'attempt 1 transport failed': (c) =>
      TransportFailed(1, TransportFailure.network, at: c.at),
  'applied at 2': (c) => OpAnswered(
    1,
    AppliedAnswer('x', revision: 2, life: fixtureLife),
    point: tick(),
  ),
  'noop at 2, applied when first received': (c) => OpAnswered(
    1,
    NoopAnswer(
      'x',
      revision: 2,
      replay: NoopReplay.appliedWhenFirstReceived,
      life: fixtureLife,
    ),
    point: tick(),
  ),
  'noop at 2, not applied': (c) => OpAnswered(
    1,
    NoopAnswer(
      'x',
      revision: 2,
      replay: NoopReplay.notApplied,
      life: fixtureLife,
    ),
    point: tick(),
  ),
  'noop without a revision': (c) =>
      OpAnswered(1, NoopWithoutRevision('x'), point: tick()),
  'answered at 2 with no life': (c) =>
      OpAnswered(1, AnswerWithoutLife('x', revision: 2), point: tick()),
  for (final reason in RejectionReason.values)
    'rejected: ${reason.wireName}': (c) => OpAnswered(
      1,
      RejectedAnswer('x', reason, const NoServerCopy()),
      point: tick(),
    ),
  'failed: PAGE_DELETED': (c) => OpAnswered(
    1,
    const FailedAnswer('x', KnownFailure(FailureCode.pageDeleted), 'deleted'),
    point: tick(),
  ),
  'failed: INTERNAL_ERROR': (c) => OpAnswered(
    1,
    FailedAnswer('x', OtherFailure('INTERNAL_ERROR'), 'unexpected'),
    point: tick(),
  ),
  'answer from an attempt that did not hold it': (c) => OpAnswered(
    99,
    AppliedAnswer('x', revision: 2, life: fixtureLife),
    point: tick(),
  ),
  for (final refusal in BatchRefusal.values)
    'attempt 1 refused whole: ${refusal.name}': (c) =>
        BatchRefused(1, refusal, point: tick()),
  'app restarted, same build': (c) => const AppRestarted(build: build),
  'app restarted, new build': (c) => const AppRestarted(build: 'build-2'),
  'connection lost': (c) => const ConnectionLost(),
  'connection returned': (c) => reconnected(),
  'server time held': (c) => ServerTimeHeld(
    1764000000000,
    at: Duration.zero,
    session: c.queue.session.number,
    point: lastPoint,
  ),
  'account changed': (c) => const AccountChanged(),
  'read refused for access': (c) =>
      ReadRefusedForAccess(session: c.queue.session.number, point: tick()),
  'edit access confirmed after attempt 5': (c) => EditAccessConfirmed(
    afterAttempt: 5,
    session: c.queue.session.number,
    point: tick(),
  ),
  'user: retry': (c) => const UserRetried('x'),
  'user: keep mine, same item': (c) => UserKeptMine(
    'x',
    movePatch('x2', expected: 1),
    authored: authoredFor(c.base, movePatch('x2')),
    shownVersion: null,
  ),
  'user: use cloud': (c) => const UserUsedCloud('x'),
  'user: delete anyway': (c) => const UserDeletedAnyway('x'),
  'user: discard': (c) => const UserDiscarded('x'),
  'result: header as it is': (c) => BaseArrived(
    headerReadOf(c.base),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: page-a with the item at revision 2': (c) => BaseArrived(
    PageRead(
      page: page('page-a', sortIndex: 0),
      elements: [element('e1', revision: 2), element('e2')],
      lineupGroups: const [],
    ),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: page-a with the item as this device wrote it at 2': (c) =>
      BaseArrived(
        pageReadOf(withOp(initialRows(), movePatch('m')), 'page-a'),
        session: c.queue.session.number,
        point: tick(),
      ),
  'result: page-a from a session that ended': (c) => BaseArrived(
    pageReadOf(initialRows(), 'page-a'),
    session: c.queue.session.number - 1,
    point: tick(),
  ),
  'result: page-b gone': (c) => BaseArrived(
    const PageGone('page-b'),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: strategy gone': (c) => BaseArrived(
    const StrategyGone(),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: page list the store would not keep': (c) =>
      c.readRefused(null, 'ResultWithoutLife(page-a)'),
  'user: discard what was set aside': (c) => const UserDiscardedReplaced(),
  'result: page-a of another life': (c) => BaseArrived(
    PageRead(
      page: LivePage(
        publicId: 'page-a',
        strategyPublicId: strategyId,
        name: 'Page 1',
        sortIndex: 0,
        isAttack: true,
        revision: 1,
        unknownFields: jsonObject({'createdAt': fixtureLife + 86400000}),
      ),
      elements: c.base.elementsOn('page-a').toList(),
      lineupGroups: const [],
    ),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: page list of an earlier strategy life': (c) => BaseArrived(
    headerReadOf(
      StrategyRowSet(
        strategy: strategyRow(
          createdAt: strategyCreatedAt.subtract(const Duration(days: 1)),
        ),
        pages: c.base.pages,
        settings: c.base.settings,
        elements: const [],
        lineupGroups: const [],
      ),
    ),
    session: c.queue.session.number,
    point: tick(),
  ),
  'result: page list of a later strategy life': (c) => BaseArrived(
    headerReadOf(
      StrategyRowSet(
        strategy: strategyRow(
          createdAt: strategyCreatedAt.add(const Duration(days: 1)),
        ),
        pages: c.base.pages,
        settings: c.base.settings,
        elements: const [],
        lineupGroups: const [],
      ),
    ),
    session: c.queue.session.number,
    point: tick(),
  ),
};

String describe(Client client, String id) {
  final entry = client.queue.entry(id);
  if (entry == null) {
    return switch (client.queue.strategy.setAside) {
      SetAside(:final entries) when entries.any((kept) => kept.id == id) =>
        'set aside',
      _ => 'gone',
    };
  }
  final view = entryViews(client.queue, client.at)[id];
  return switch (entry) {
    PendingOp() =>
      '${view!.state}${view.holds.isEmpty ? '' : ', ${view.holds.join(', ')}'}',
    RetiredOp() => 'retired format',
  };
}

String outcome(Client before, Step result) {
  switch (result) {
    case NotApplicable():
      return '';
    case Stepped(:final queue, :final effects):
      final after = Client()
        ..base = before.base
        ..clock = before.clock
        ..queue = queue;
      final ids = {
        for (final entry in before.queue.entries) entry.id,
        for (final entry in queue.entries) entry.id,
      };
      final parts = <String>[
        for (final id in ids)
          if (describe(before, id) != describe(after, id))
            '$id: ${describe(after, id)}',
        if (standingOf(queue) != standingOf(before.queue))
          'standing ${standingOf(queue).name}',
        if (queue.shown.list != before.queue.shown.list)
          'page list ${queue.shown.list}',
        if (queue.shown.trashListed != before.queue.shown.trashListed)
          'the page list\'s trash: ${queue.shown.trashListed}',
        for (final page in {
          ...queue.shown.pageReads.keys,
          ...before.queue.shown.pageReads.keys,
        })
          if (queue.shown.pageRead(page) != before.queue.shown.pageRead(page))
            '$page ${queue.shown.pageRead(page)}',
        for (final work in queue.landed)
          if (!before.queue.landed.contains(work))
            'draws ${work.op.opId} as landed at ${work.revision} '
                '(${work.shape.name})',
        for (final work in before.queue.landed)
          if (!queue.landed.contains(work))
            'stops drawing ${work.op.opId} as landed',
        ...effects.map(
          (effect) => switch (effect) {
            OpRemoved(:final opId, :final cause) => 'removes $opId ($cause)',
            SendBatch(:final attempt, :final ops) =>
              'sends attempt $attempt (${ops.map((op) => op.opId).join(', ')})',
            SessionOpened(:final session) => 'opens session $session',
            ReportUnauthenticated() => 'reports unauthenticated',
            HoldSendingForUpgrade() => 'holds sending until upgrade',
            ReportSameOrderDiffers(:final page) =>
              'reports two results at one point that differ for '
                  '${page ?? 'the page list'}',
            ReportAccountMismatch() => 'reports another account',
            ReportTrashUnreadable(:final problem) =>
              'reports the page list\'s trash unreadable: $problem',
            AnswerAdmitted(:final attempt, :final opId) =>
              'admits attempt $attempt\'s answer'
                  '${opId == null ? '' : ' for $opId'}',
            StrategySetAside(:final count) => 'sets $count aside',
            ReportReplacedWithoutLife(:final attempt) =>
              'reports attempt $attempt replaced without a life',
            PageResultDeferred(:final page) => 'defers $page for the page list',
            SetAsideDiscarded(:final count) => 'discards $count set aside',
          },
        ),
      ];
      return parts.isEmpty ? 'unchanged' : parts.join('; ');
  }
}

String renderTable() {
  final out = StringBuffer();
  for (final row in rows) {
    final client = row.build();
    out
      ..writeln()
      ..writeln('## ${row.label}')
      ..writeln()
      ..writeln(
        'Starts as: ${describe(client, row.subject)}'
        '${isDebt(client.queue.shown.list) ? '; page list ${client.queue.shown.list}' : ''}.',
      )
      ..writeln()
      ..writeln('| Event | Result |')
      ..writeln('| --- | --- |');
    final ignored = <String>[];
    for (final MapEntry(key: name, value: make) in events.entries) {
      final fresh = row.build();
      final event = make(fresh);
      final result = outcome(
        fresh,
        transition(fresh.queue, event, now: fresh.at),
      );
      if (result.isEmpty) {
        ignored.add(name);
      } else {
        out.writeln('| $name | $result |');
      }
    }
    out
      ..writeln()
      ..writeln('Does not apply: ${ignored.join('; ')}.');
  }
  return out.toString();
}

void main() {
  test('every row answers every event without throwing', () {
    for (final row in rows) {
      for (final make in events.values) {
        final client = row.build();
        final event = make(client);
        transition(client.queue, event, now: client.at);
      }
    }
  });

  test('every kind of entry and every standing the queue can reach has a '
      'row', () {
    final kinds = <Kind>{};
    final standings = <Standing>{};
    for (final row in rows) {
      final client = row.build();
      final views = entryViews(client.queue, client.at);
      if (client.queue.entry(row.subject) case final entry?) {
        kinds.add(kindOf(entry, views[row.subject]));
      }
      standings.add(standingOf(client.queue));
    }
    expect(kinds, Kind.values.toSet());
    expect(standings, {
      for (final standing in Standing.values)
        if (standing != Standing.held) standing,
    });
  });

  test('the table in $tablePath is the one the code gives', () {
    final rendered = renderTable();
    final file = File(tablePath);
    if (Platform.environment['UPDATE_TRANSITIONS'] == '1') {
      file.writeAsStringSync(rendered);
    }
    expect(file.readAsStringSync().replaceAll('\r\n', '\n'), rendered);
  });
}
