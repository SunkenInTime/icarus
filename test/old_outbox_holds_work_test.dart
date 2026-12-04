import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

ElementPatchOp _move(String opId) => ElementPatchOp(
      opId: opId,
      elementPublicId: 'a1',
      pagePublicId: 'page-1',
      payload: const {
        'kind': 'agent',
        'payloadVersion': 1,
        'data': {'id': 'a1'},
      },
      expectedElementRevision: 3,
    );

DurableOutboxRecord _record(
  String accountId,
  String strategyId, {
  DurableOutboxStatus status = DurableOutboxStatus.queued,
  int attempts = 0,
}) {
  final op = _move('$accountId-$strategyId');
  return DurableOutboxRecord(
    accountId: accountId,
    strategyPublicId: strategyId,
    entityKey: EntitySyncKey.forStrategyOp(op)!,
    pending: PendingOp(op: op, clientId: 'old-client', attempts: attempts),
    status: status,
    createdAt: DateTime.utc(2026, 10, 1),
    updatedAt: DateTime.utc(2026, 10, 1),
  );
}

Future<StrategyOpQueueNotifier> _queueOver(
  DurableStrategyOutboxStore outbox,
) async {
  final container = ProviderContainer(overrides: [
    durableStrategyOutboxStoreProvider.overrideWithValue(outbox),
    convexStrategyRepositoryProvider.overrideWithValue(_Offline()),
    authProvider.overrideWith(_ReadyAuthProvider.new),
    convexConnectionSnapshotProvider.overrideWithValue(false),
    convexConnectionProvider.overrideWith((ref) => Stream.value(false)),
  ]);
  addTearDown(container.dispose);
  return container.read(strategyOpQueueProvider.notifier);
}

DurableOutboxRecord _refused(String element, {String strategy = 'strategy-1'}) {
  final op = ElementPatchOp(
    opId: 'refused-$element',
    elementPublicId: element,
    pagePublicId: 'page-1',
    payload: const {
      'kind': 'agent',
      'payloadVersion': 1,
      'data': {'id': 'kept'},
    },
    expectedElementRevision: 3,
  );
  return DurableOutboxRecord(
    accountId: 'account-a',
    strategyPublicId: strategy,
    entityKey: EntitySyncKey.forStrategyOp(op)!,
    pending: PendingOp(op: op, clientId: 'old-client', attempts: 1),
    status: DurableOutboxStatus.attention,
    createdAt: DateTime.utc(2026, 10, 1),
    updatedAt: DateTime.utc(2026, 10, 1),
    lastError: 'refused',
  );
}

List<String> _drainOnlyReports() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source == 'strategy_op_queue:drain_only') entry.message,
    ];

void main() {
  setUpAll(() => appProviderContainer = ProviderContainer());

  test(
      'the old queue only drains: a new write for a strategy it holds no work '
      'for is refused, reported and never stored, while Discard and Retry on '
      'the work it holds still go through', () async {
    final outbox = MemoryDurableStrategyOutboxStore();
    final kept = _refused('a1');
    final dropped = _refused('a2');
    await outbox.putAll([kept, dropped]);
    final queue = await _queueOver(outbox);

    queue.setActiveStrategy('strategy-2', accountId: 'account-a');
    final write = await queue.syncDesiredOpsForPage(
      strategyPublicId: 'strategy-2',
      pageId: 'page-1',
      desiredOpsByEntityKey: {
        EntitySyncKey.forStrategyOp(_move('new-edit'))!: _move('new-edit'),
      },
      clearMissing: false,
    );
    final offCanvas = await queue.enqueueOffCanvas(
      _move('copied-here'),
      strategyPublicId: 'strategy-2',
    );
    expect(write, OutboxWrite.failed);
    expect(offCanvas, isFalse);
    expect(_drainOnlyReports(), hasLength(2));
    expect(
        outbox.values.keys.where((key) => key.contains('strategy-2')), isEmpty);
    expect(queue.holdsWorkFor('strategy-2', accountId: 'account-a'), isFalse);

    queue.setActiveStrategy('strategy-1', accountId: 'account-a');
    expect(queue.state.attentionByEntityKey, hasLength(2));
    expect(
        await queue.discardRejected({dropped.entityKey}), {dropped.entityKey});
    expect(outbox.values.containsKey(dropped.storageKey), isFalse);

    await queue.retryRejected(flushImmediately: false);
    expect(queue.state.attentionByEntityKey, isEmpty);
    expect(queue.state.queuedByEntityKey.keys, [kept.entityKey]);
    expect(
      DurableOutboxRecord.fromJson(Map<String, dynamic>.from(
        outbox.values[kept.storageKey]! as Map,
      )).status,
      DurableOutboxStatus.queued,
    );
    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isTrue);
    expect(_drainOnlyReports(), hasLength(2));
  });

  test(
      'an unreadable record does not keep every cloud strategy on the old path',
      () async {
    final queue = await _queueOver(MemoryDurableStrategyOutboxStore({
      'account-a|strategy-z|element:page-1:a1': {'outboxVersion': 1},
    }));

    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isFalse);
  });

  test("another account's record does not keep mine on the old path", () async {
    final outbox = MemoryDurableStrategyOutboxStore();
    await outbox.put(_record('account-b', 'strategy-1'));
    final queue = await _queueOver(outbox);

    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isFalse);
    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-b'), isTrue);
  });

  test("my own record keeps that strategy, and only it, on the old path",
      () async {
    final outbox = MemoryDurableStrategyOutboxStore();
    await outbox.put(_record('account-a', 'strategy-1'));
    final queue = await _queueOver(outbox);

    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isTrue);
    expect(queue.holdsWorkFor('strategy-2', accountId: 'account-a'), isFalse);
  });

  test('a failed outbox write keeps every strategy on the old path', () async {
    final waiting = _refused('a2', strategy: 'strategy-2');
    final queue = await _queueOver(
      _FailingOutbox({waiting.storageKey: waiting.toJson()}),
    );
    queue.setActiveStrategy('strategy-2', accountId: 'account-a');
    await queue.enqueue(_move('write-fails'));

    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isTrue);
  });

  test(
      'work paused after eight failed attempts keeps its strategy on the old '
      'path while it is there', () async {
    final outbox = MemoryDurableStrategyOutboxStore();
    await outbox.put(_record(
      'account-a',
      'strategy-1',
      status: DurableOutboxStatus.paused,
      attempts: 8,
    ));
    final queue = await _queueOver(outbox);

    expect(queue.holdsWorkFor('strategy-1', accountId: 'account-a'), isTrue);
  });
}

final class _FailingOutbox extends MemoryDurableStrategyOutboxStore {
  _FailingOutbox(super.initialValues);

  @override
  Future<void> put(DurableOutboxRecord record) =>
      Future.error(StateError('the disk is full'));

  @override
  Future<void> putAll(List<DurableOutboxRecord> records) =>
      Future.error(StateError('the disk is full'));
}

final class _Offline extends ConvexStrategyRepository {
  _Offline() : super(IcarusConvexApi(_NoTransport()));
}

final class _NoTransport implements ConvexTransport {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _ReadyAuthProvider extends AuthProvider {
  @override
  AppAuthState build() => const AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: 'account-a',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}
