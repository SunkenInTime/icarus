import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/library_store/call_governor.dart';
import 'package:icarus_library/icarus_library.dart';

import 'server_fixtures.dart' show pageId, servedAccount, strategyId;
import 'sender_world.dart';

const answerAfter = Duration(seconds: 5);

typedef Arrival = ({
  String name,
  void Function(World world)? prepare,
  void Function(World world) during,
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

({List<String> written, String shape, Set<String> applied}) arrive(
  Arrival arrival,
) {
  late ({List<String> written, String shape, Set<String> applied}) seen;
  inWorld((world) {
    arrival.prepare?.call(world);
    world.settle();
    final before = world.written().length;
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
    world.settle(const Duration(seconds: 30));
    seen = (
      written: [
        for (final event in world.written().skip(before)) _event(event)
      ],
      shape: shapeOf(world),
      applied: {
        for (final (strategy, op) in world.server.appliedTimes.keys)
          '$strategy $op',
      },
    );
  });
  return seen;
}

StoreReadOutcome _liveOf(World world, String? page) =>
    world.server.answerNow(ReadCall(strategyId, page, servedAccount));

void _otherSendAnswered(World world, StoreBatchOutcome outcome) {
  world.server.answerWith(otherStrategy, outcome);
  world.commitRename(otherStrategy, 'other-rename');
}

final arrivals = <Arrival>[
  (
    name: 'the connection is lost',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.connection = null,
  ),
  (
    name: 'the connection is lost and comes back',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) {
      world.connection = null;
      world.settle(const Duration(seconds: 1));
      world.connection = 2;
    },
  ),
  (
    name: 'the client reconnects',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.connection = 2,
  ),
  (
    name: 'the account changes',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.signIn(otherAccount),
  ),
  (
    name: 'the user signs out',
    prepare: null,
    takenBeforeTheAnswer: false,
    during: (world) => world.signIn(null),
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
  ),
];

const today = <String, ({List<String> written, String shape})>{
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
  ),
  'the connection is lost and comes back': (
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
  ),
};

void main() {
  for (final arrival in arrivals) {
    test(
        '${arrival.name} while a send is out: the queue ends as it does when '
        'the loop waits for the answer', () {
      final seen = arrive(arrival);
      final expected = today[arrival.name];
      printOnFailure('${arrival.name}\n${seen.written}\n${seen.shape}');
      expect(expected, isNotNull, reason: seen.written.join(', '));
      expect(seen.shape, expected!.shape);
      if (arrival.takenBeforeTheAnswer) {
        expect(seen.written, unorderedEquals(expected.written));
      } else {
        expect(seen.written, expected.written);
      }
      expect(seen.applied, contains('$strategyId move-1'));
    });
  }
}
