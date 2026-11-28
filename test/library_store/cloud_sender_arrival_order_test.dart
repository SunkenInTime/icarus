import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart'
    show pageId, servedAccount, serverRows, strategyId;
import 'sender_world.dart';

const answerAfter = Duration(seconds: 5);

const recordedOn = 'today is what main\'s loop wrote for each timeline: this '
    'file run unchanged at main 043d350b3 with `flutter test '
    'test/library_store/cloud_sender_arrival_order_test.dart`, each case '
    'missing from today, the written events and shapes it printed copied in, '
    'and checked equal again at main e67f6fd51. On main the checks made while '
    'the reply is out fail, since main acts on nothing until the reply; the '
    'recorded values hold there';

typedef Seen = ({
  List<String> written,
  String shape,
  List<String> otherWritten,
  String? otherShape,
  List<String> notes,
  List<String> problems,
});

typedef Arrival = ({
  String name,
  void Function(World world)? prepare,
  void Function(World world) during,
  void Function(World world)? whileOut,
  void Function(World world, Seen seen)? after,
  bool takenBeforeTheAnswer,
});

String _event(QueueEvent event) => switch (event) {
      OpAnswered(:final answer) => 'OpAnswered ${answer.runtimeType}',
      TransportFailed(:final failure) => 'TransportFailed ${failure.name}',
      BaseArrived(:final base) => 'BaseArrived ${base.runtimeType}',
      final other => '${other.runtimeType}',
    };

String shapeOf(World world, [String id = strategyId]) {
  final cloud = world.cloud(id);
  final queue = cloud.queue;
  return [
    'standing ${standingOf(queue).name}',
    'session ${queue.session.number} on ${queue.session.generation}',
    for (final entry in queue.entries)
      '${entry.id} ${cloud.views[entry.id]?.state.runtimeType} '
          '${[
        for (final hold in cloud.views[entry.id]?.holds ?? const <Hold>[])
          hold.runtimeType
      ]}',
    'landed ${[for (final work in queue.landed) work.op.opId]}',
    'list ${queue.shown.list}',
    'page ${queue.shown.pageRead(pageId)}',
  ].join('\n');
}

bool replyWritten(World world, [String id = strategyId]) => world
    .written(id)
    .any((event) => event is OpAnswered || event is TransportFailed);

Seen arrive(Arrival arrival) {
  late Seen seen;
  inWorld((world) {
    arrival.prepare?.call(world);
    world.settle();
    final notes = <String>[];
    world.sender.views.listen((view) {
      if (view.strategies[strategyId] case final note?
          when notes.lastOrNull != note) {
        notes.add(note);
      }
    });
    final before = world.written().length;
    final otherBefore =
        world.holds(otherStrategy) ? world.written(otherStrategy).length : 0;
    world.server.answerNext(strategyId, (call) async {
      final outcome = world.server.applyAll(call);
      await Future<void>.delayed(answerAfter);
      return outcome;
    });
    world.commitMove(1);
    world.settle(const Duration(seconds: 1));
    expect(
      [for (final call in world.server.calls) call.strategyId],
      [strategyId],
      reason: 'the send is out',
    );
    arrival.during(world);
    world.settle(const Duration(seconds: 1));
    final problems = <String>[];
    try {
      expect(replyWritten(world), isFalse, reason: 'the reply is still out');
      arrival.whileOut?.call(world);
    } on TestFailure catch (failure) {
      problems.add('while the reply was out: ${failure.message}');
    }
    world.settle(const Duration(seconds: 30));
    seen = (
      written: [
        for (final event in world.written().skip(before)) _event(event)
      ],
      shape: shapeOf(world),
      otherWritten: world.holds(otherStrategy)
          ? [
              for (final event
                  in world.written(otherStrategy).skip(otherBefore))
                _event(event),
            ]
          : const [],
      otherShape:
          world.holds(otherStrategy) ? shapeOf(world, otherStrategy) : null,
      notes: notes,
      problems: problems,
    );
    try {
      expect(
        world.server.appliedTimes.keys,
        contains((strategyId, 'move-1')),
        reason: 'the own move reached the server',
      );
      arrival.after?.call(world, seen);
    } on TestFailure catch (failure) {
      problems.add('after: ${failure.message}');
    }
  });
  return seen;
}

StoreReadOutcome _liveOf(World world, String? page) =>
    world.server.answerNow(ReadCall(strategyId, page, servedAccount));

void _otherSendAnswered(World world, StoreBatchOutcome outcome) {
  world.server.answerWith(otherStrategy, outcome);
  world.commitRename(otherStrategy, 'other-rename');
}

double? _rotation(World world) {
  HeldOnPage? held;
  world.sender.store
      .heldOnPage(strategyId, pageId)
      .then((value) => held = value);
  world.async.flushMicrotasks();
  final first = serverRows().elements.whereType<LiveElement>().first;
  final row = held!.elements[first.publicId]! as LiveElement;
  return (row.payload.data.toJson() as Map)['rotation'] as double?;
}

void _otherSentWhileOut(World world) => expect(
      [for (final call in world.server.calls) call.strategyId],
      [strategyId, otherStrategy],
      reason: 'the other strategy\'s send went out while the reply was out',
    );

void _otherRefusedWhileOut(World world, BatchRefusal refusal) => expect(
      [
        for (final event in world.written(otherStrategy))
          if (event is BatchRefused) event.refusal,
      ],
      [refusal],
      reason: 'the other strategy\'s refusal was written while the reply '
          'was out',
    );

void _firstReplyLanded(World world, Seen seen) => expect(
      seen.written,
      contains('OpAnswered AppliedAnswer'),
      reason: 'the first reply reached its own strategy',
    );

void _writtenBefore(Seen seen, String first, String then) {
  final at = seen.written.indexOf(first);
  expect(at, isNonNegative, reason: '$first written: ${seen.written}');
  expect(
    at,
    lessThan(seen.written.indexOf(then)),
    reason: '$first is written before $then: ${seen.written}',
  );
}

final arrivals = <Arrival>[
  (
    name: 'the connection is lost',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.connection = null,
    whileOut: null,
    after: null,
  ),
  (
    name: 'the connection is lost, and comes back after the reply',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) {
      world.connection = null;
      Timer(answerAfter, () => world.connection = 2);
    },
    whileOut: null,
    after: (world, seen) => _writtenBefore(
          seen,
          'ConnectionLost',
          'OpAnswered NoopAnswer',
        ),
  ),
  (
    name: 'the client reconnects',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.connection = 2,
    whileOut: null,
    after: null,
  ),
  (
    name: 'the account changes',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.signIn(otherAccount),
    whileOut: (world) => expect(world.sender.inputs.account, otherAccount),
    after: (world, seen) {
      expect(world.server.calls.single.account, servedAccount);
      expect(
        [
          for (final stored in world.sender.store.strategies())
            if (stored.id == strategyId) stored.ownerAccount,
        ],
        [servedAccount],
        reason: 'the reply is written to the strategy kept for the account '
            'it was sent as, not the one signed in when it arrived',
      );
      _firstReplyLanded(world, seen);
    },
  ),
  (
    name: 'the user signs out',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.signIn(null),
    whileOut: null,
    after: null,
  ),
  (
    name: 'another strategy\'s send asks for a newer build',
    prepare: (world) => world.addOtherStrategy(),
    takenBeforeTheAnswer: false,
    during: (world) => _otherSendAnswered(
          world,
          const StoreBatchRefusedWhole(
            BatchRefusal.upgradeRequired,
            point: stampedWhenAnswered,
          ),
        ),
    whileOut: (world) {
      _otherSentWhileOut(world);
      _otherRefusedWhileOut(world, BatchRefusal.upgradeRequired);
      expect(world.sender.upgradeAsked, isTrue);
    },
    after: _firstReplyLanded,
  ),
  (
    name: 'another strategy\'s send is refused for the sign-in',
    prepare: (world) => world.addOtherStrategy(),
    takenBeforeTheAnswer: false,
    during: (world) => _otherSendAnswered(
          world,
          const StoreBatchRefusedWhole(
            BatchRefusal.unauthenticated,
            point: stampedWhenAnswered,
          ),
        ),
    whileOut: (world) {
      _otherSentWhileOut(world);
      _otherRefusedWhileOut(world, BatchRefusal.unauthenticated);
      expect(world.sender.signInWaitFrom, world.sender.inputs.signIns);
    },
    after: _firstReplyLanded,
  ),
  (
    name: 'a live result the store cannot read leaves a write kept',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.sender.liveArrived(
          strategyId,
          const ReadOfPage(pageId),
          servedAccount,
          StoreReadUnreadable(
            'rows this build cannot read',
            point: world.server.stamp(),
          ),
        ),
    whileOut: (world) => expect(
          world.status(),
          contains('rows this build cannot read'),
          reason: 'the live result was taken and its write kept',
        ),
    after: (world, seen) {
      final kept = seen.notes.indexWhere(
        (note) => note.startsWith('wrote what it had kept'),
      );
      final answered = seen.notes.indexWhere(
        (note) => note.startsWith('sent attempt'),
      );
      expect(kept, isNonNegative, reason: '${seen.notes}');
      expect(kept, greaterThan(answered), reason: '${seen.notes}');
    },
  ),
  (
    name: 'a teammate\'s change arrives live for the same strategy',
    prepare: null,
    takenBeforeTheAnswer: true,
    during: (world) {
      world.teammateRotates(1);
      world.sender.liveArrived(
        strategyId,
        const ReadOfPage(pageId),
        servedAccount,
        _liveOf(world, pageId),
      );
    },
    whileOut: (world) => expect(_rotation(world), 1.0),
    after: (world, seen) {
      _writtenBefore(seen, 'BaseArrived PageRead', 'OpAnswered AppliedAnswer');
      expect(_rotation(world), 1.0);
    },
  ),
  (
    name: 'a live page list says the strategy is gone',
    prepare: null,
    takenBeforeTheAnswer: true,
    during: (world) {
      world.server.rows.remove(strategyId);
      world.sender.liveArrived(
        strategyId,
        const ReadOfList(),
        servedAccount,
        StoreReadAnswered(const StrategyGone(), point: world.server.stamp()),
      );
    },
    whileOut: (world) => expect(
          standingOf(world.cloud().queue),
          Standing.deletedOnServer,
        ),
    after: (world, seen) => _writtenBefore(
          seen,
          'BaseArrived StrategyGone',
          'OpAnswered AppliedAnswer',
        ),
  ),
];

const today = <String,
    ({
  List<String> written,
  String shape,
  List<String> otherWritten,
  String? otherShape
})>{
  'the connection is lost': (
    written: [
      'BatchClaimed',
      'TransportFailed network',
      'ConnectionLost',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'move-1 Unanswered []\n'
        'landed []\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'the connection is lost, and comes back after the reply': (
    written: [
      'BatchClaimed',
      'TransportFailed network',
      'ConnectionLost',
      'ConnectionReturned',
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered NoopAnswer',
      'ServerTimeHeld',
    ],
    shape: 'standing good\n'
        'session 3 on client 1, connection 2\n'
        'landed [move-1]\n'
        'list not read this session\n'
        'page not read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'the client reconnects': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
      'ConnectionReturned',
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered NoopAnswer',
      'ServerTimeHeld',
    ],
    shape: 'standing good\n'
        'session 3 on client 1, connection 2\n'
        'landed [move-1]\n'
        'list not read this session\n'
        'page not read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'the account changes': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'the user signs out': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
      'ConnectionLost',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'another strategy\'s send asks for a newer build': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [
      'AppRestarted',
      'ConnectionReturned',
      'BatchClaimed',
      'ConnectionReturned',
      'BatchRefused',
    ],
    otherShape: 'standing upgradeRequired\n'
        'session 5 on client 1, connection 1\n'
        'other-rename Waiting []\n'
        'landed []\n'
        'list not read this session\n'
        'page not read this session',
  ),
  'another strategy\'s send is refused for the sign-in': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [
      'AppRestarted',
      'ConnectionReturned',
      'BatchClaimed',
      'ConnectionReturned',
      'BatchRefused',
    ],
    otherShape: 'standing good\n'
        'session 5 on client 1, connection 1\n'
        'other-rename Waiting []\n'
        'landed []\n'
        'list not read this session\n'
        'page not read this session',
  ),
  'a live result the store cannot read leaves a write kept': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
      'ConnectionReturned',
      'ConnectionReturned',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'a teammate\'s change arrives live for the same strategy': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
      'ConnectionReturned',
      'BaseArrived PageRead',
    ],
    shape: 'standing good\n'
        'session 2 on client 1, connection 1\n'
        'landed []\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
  'a live page list says the strategy is gone': (
    written: [
      'BatchClaimed',
      'ConnectionReturned',
      'OpAnswered AppliedAnswer',
      'ServerTimeHeld',
      'ConnectionReturned',
      'BaseArrived StrategyGone',
    ],
    shape: 'standing deletedOnServer\n'
        'session 2 on client 1, connection 1\n'
        'landed [move-1]\n'
        'list read this session\n'
        'page read this session',
    otherWritten: [],
    otherShape: null,
  ),
};

void main() {
  for (final arrival in arrivals) {
    test(
        '${arrival.name} while a send is out: the queue ends as main\'s loop '
        'left it for the same timeline', () {
      final seen = arrive(arrival);
      final expected = today[arrival.name];
      printOnFailure('${arrival.name}\n${seen.written}\n${seen.shape}\n'
          'other ${seen.otherWritten}\n${seen.otherShape}');
      expect(expected, isNotNull, reason: recordedOn);
      expect(seen.shape, expected!.shape, reason: recordedOn);
      expect(seen.otherShape, expected.otherShape, reason: recordedOn);
      if (arrival.takenBeforeTheAnswer) {
        expect(seen.written, unorderedEquals(expected.written));
      } else {
        expect(seen.written, expected.written, reason: recordedOn);
      }
      expect(seen.otherWritten, expected.otherWritten, reason: recordedOn);
      expect(seen.problems, isEmpty);
    });
  }
}
