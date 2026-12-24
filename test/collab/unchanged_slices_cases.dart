import 'dart:convert';

import 'package:convex_flutter/convex_flutter.dart' as native;
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/src/convex_client_native.dart';
import 'package:icarus/collab/src/convex_client_types.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/collab/transport/convex_transport_adapter.dart';

import 'strategy_copy_fixtures.dart';

final class _Handle implements native.SubscriptionHandle {
  @override
  void cancel() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _DesktopBridge implements native.ConvexClient {
  late void Function(native.TimedAnswer) _whole;
  late void Function(native.TimedGroupUpdate) _parts;
  var _snapshot = 0;

  @override
  Future<native.SubscriptionHandle> subscribeTimed({
    required String name,
    required Map<String, dynamic> args,
    required void Function(native.TimedAnswer) onResult,
  }) async {
    _whole = onResult;
    return _Handle();
  }

  @override
  Future<native.SubscriptionHandle> subscribeGroupTimed({
    required List<({String name, Map<String, dynamic> args})> queries,
    required void Function(native.TimedGroupUpdate) onUpdate,
  }) async {
    _parts = onUpdate;
    return _Handle();
  }

  void answerWhole(Object page) => _whole(
        native.TimedAnswer(
          value: jsonEncode(page),
          snapshot: ++_snapshot,
          connection: 1,
          client: 1,
        ),
      );

  void answerParts(List<Object?> changed) => _parts(
        native.TimedGroupUpdate(
          values: [
            for (final part in changed) part == null ? null : jsonEncode(part),
          ],
          snapshot: ++_snapshot,
          connection: 1,
          client: 1,
        ),
      );

  void failParts() => _parts(
        native.TimedGroupUpdate(
          values: const [],
          error: const native.QueryFailure(message: 'refused'),
          snapshot: ++_snapshot,
          connection: 1,
          client: 1,
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _id(int index) => '${(index * 25).toRadixString(16).padLeft(2, '0')}-a';

void main() {
  late _DesktopBridge bridge;
  late List<Stamped<RemotePageSnapshot>> answers;

  Map<String, Object?> agent(int index, {int revision = 1}) =>
      agentRow(_id(index), 'p', revision: revision);
  Map<String, Object?> slice(Iterable<Map<String, Object?>> rows) => {
        'assets': <Object?>[],
        'elements': rows.toList(),
      };
  final frame = {
    'page': pageRow('p'),
    'content': contentRow(),
    'lineups': <Object?>[],
    'assets': <Object?>[],
  };
  Map<String, Object?> whole({required int revision}) => {
        ...frame,
        'elements': [
          agent(0, revision: revision),
          for (var index = 1; index < 10; index++) agent(index),
        ],
      };

  RemotePageSnapshot pageOf(Stamped<RemotePageSnapshot> answer) =>
      (answer as StampedValue<RemotePageSnapshot>).value;
  RemoteElement rowOf(Stamped<RemotePageSnapshot> answer, int index) =>
      pageOf(answer).elements.singleWhere((e) => e.publicId == _id(index));

  setUp(() async {
    bridge = _DesktopBridge();
    answers = [];
    final watching = ConvexStrategyRepository.stamped(
      StampedPlatformTransport(
        ConvexClient.over(
          bridge,
          const ConvexConfig(
            deploymentUrl: 'https://x',
            clientId: 'test',
          ),
        ),
      ),
    )
        .watchPageSnapshotStamped(
          strategyPublicId: 'strategy',
          pagePublicId: 'p',
        )
        .listen(answers.add);
    addTearDown(watching.cancel);
    await pumpEventQueue();
    bridge.answerWhole(whole(revision: 1));
    bridge.answerWhole(whole(revision: 2));
    await pumpEventQueue();
    bridge.answerParts([
      frame,
      slice([for (var index = 0; index < 6; index++) agent(index)]),
      slice([for (var index = 6; index < 10; index++) agent(index)]),
    ]);
    await pumpEventQueue();
  });

  test(
      'on desktop, a change in one slice decodes that slice and carries every '
      'other row over as it was', () async {
    final before = answers.last;

    bridge.answerParts([
      null,
      null,
      slice([
        agent(6, revision: 3),
        for (var index = 7; index < 10; index++) agent(index),
      ]),
    ]);
    await pumpEventQueue();
    final after = answers.last;

    expect(after.stamp.snapshot, greaterThan(before.stamp.snapshot));
    expect(pageOf(after).elements, hasLength(10));
    expect(rowOf(after, 6).revision, 3);
    for (var index = 0; index < 6; index++) {
      expect(rowOf(after, index).payload, same(rowOf(before, index).payload));
    }
    List<ConvexValue> kept(Stamped<RemotePageSnapshot> answer) =>
        (pageOf(answer).serverAnswer!.value['elements']! as ConvexArray).value;
    for (var index = 0; index < 6; index++) {
      expect(kept(after)[index], same(kept(before)[index]));
    }
    expect(
      (kept(after)[6] as ConvexObject).toDart(),
      containsPair('revision', 3),
    );
  });

  test(
    'on desktop, after a refusal every slice shows what it answers then',
    () async {
      bridge.failParts();
      await pumpEventQueue();
      expect(answers.last, isA<StampedError<RemotePageSnapshot>>());

      bridge.answerParts([
        frame,
        slice([
          for (var index = 0; index < 6; index++) agent(index, revision: 4),
        ]),
        slice([for (var index = 6; index < 10; index++) agent(index)]),
      ]);
      await pumpEventQueue();

      expect(
        [
          for (var index = 0; index < 10; index++) rowOf(answers.last, index),
        ].map((row) => row.revision),
        [4, 4, 4, 4, 4, 4, 1, 1, 1, 1],
      );
    },
  );
}
