import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/canonical_json.dart' show cloudJsonEquivalent;
import 'package:icarus/collab/collab_models.dart' as app;
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/page_changes.dart' as app show SeenPage;
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/library_store/old_work_move.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus_library/icarus_library.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, servedAccount, serverRows, strategyId;

final _agent = ElementPayload(
  kind: ElementKind.agent,
  payloadVersion: 1,
  data: const {'id': 'a1'},
);

final _lineups = LineupGroupPayload(
  payloadVersion: lineupGroupPayloadVersion,
  data: const {'id': 'g1'},
);

final _everyOldOpKind = <app.StrategyOp>[
  const app.StrategyPatchOp(
    opId: 'strategy-patch',
    name: 'Renamed',
    expectedStrategyRevision: 4,
  ),
  const app.PageAddOp(
    opId: 'page-add',
    pagePublicId: 'page-2',
    name: 'Page 2',
    isAttack: true,
    sortIndex: 1,
    expectedStrategyRevision: 4,
  ),
  const app.PageAddOp(
    opId: 'page-copy',
    pagePublicId: 'page-3',
    name: 'Page 3',
    isAttack: true,
    sortIndex: 2,
    expectedStrategyRevision: 4,
    copyContentFromPagePublicId: 'page-1',
  ),
  const app.PagePatchOp(
    opId: 'page-patch',
    pagePublicId: 'page-1',
    name: 'B',
    isAutoNamed: false,
    expectedPageRevision: 2,
  ),
  const app.PageDeleteOp(
    opId: 'page-delete',
    pagePublicId: 'page-1',
    expectedStrategyRevision: 4,
  ),
  const app.PageReorderOp(
    opId: 'page-reorder',
    pagePublicId: 'page-1',
    sortIndex: 3,
    expectedStrategyRevision: 4,
  ),
  const app.PageSettingsPatchOp(
    opId: 'page-settings',
    pagePublicId: 'page-1',
    settings: PageSettings(
      agentSize: 30,
      abilitySize: 25,
      useNeutralTeamColors: false,
    ),
    expectedPageSettingsRevision: 1,
  ),
  app.ElementAddOp(
    opId: 'element-add',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    payload: _agent,
    sortIndex: 0,
  ),
  app.ElementAddOp(
    opId: 'element-restore',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    payload: _agent,
    sortIndex: 0,
    expectedElementRevision: 3,
  ),
  app.ElementPatchOp(
    opId: 'element-patch',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    payload: _agent,
    sortIndex: 0,
    expectedElementRevision: 1,
  ),
  app.ElementPatchOp(
    opId: 'element-merge',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    payload: _agent,
    expectedElementRevision: 1,
    merge: app.FieldMerge(fields: const ['id'], base: const {'id': 'a0'}),
  ),
  const app.ElementDeleteOp(
    opId: 'element-delete',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    expectedElementRevision: 1,
  ),
  const app.ElementDeleteOp(
    opId: 'element-delete-anyway',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    expectedElementRevision: 1,
    lastWriterWins: true,
  ),
  const app.ElementReorderOp(
    opId: 'element-reorder',
    elementPublicId: 'a1',
    pagePublicId: 'page-1',
    sortIndex: 4,
    expectedElementRevision: 1,
  ),
  app.LineupGroupAddOp(
    opId: 'lineup-add',
    lineupPublicId: 'g1',
    pagePublicId: 'page-1',
    payload: _lineups,
    sortIndex: 0,
  ),
  app.LineupGroupPatchOp(
    opId: 'lineup-patch',
    lineupPublicId: 'g1',
    pagePublicId: 'page-1',
    payload: _lineups,
    expectedLineupRevision: 1,
  ),
  const app.LineupGroupDeleteOp(
    opId: 'lineup-delete',
    lineupPublicId: 'g1',
    pagePublicId: 'page-1',
    expectedLineupRevision: 1,
  ),
  const app.LineupGroupReorderOp(
    opId: 'lineup-reorder',
    lineupPublicId: 'g1',
    pagePublicId: 'page-1',
    sortIndex: 2,
    expectedLineupRevision: 1,
  ),
];

app.ElementPatchOp _oldMove(
  LiveElement element,
  String opId, {
  required double x,
  int? expected,
}) =>
    app.ElementPatchOp(
      opId: opId,
      elementPublicId: element.publicId,
      pagePublicId: element.pagePublicId,
      payload: element.payload.withData({
        ...element.payload.data.toJson(),
        'position': {'dx': x, 'dy': x},
      }),
      expectedElementRevision: expected ?? element.revision,
    );

DurableOutboxRecord _record(
  app.StrategyOp op, {
  String accountId = 'account-a',
  DurableOutboxStatus status = DurableOutboxStatus.queued,
  DateTime? at,
  String? lastError,
}) {
  final made = at ?? DateTime.utc(2026, 11, 20);
  return DurableOutboxRecord(
    accountId: accountId,
    strategyPublicId: strategyId,
    entityKey: EntitySyncKey.forStrategyOp(op)!,
    pending: app.PendingOp(op: op, clientId: 'old-client', attempts: 1),
    status: status,
    createdAt: made,
    updatedAt: made,
    lastError: lastError,
  );
}

class _ReadyAuth extends AuthProvider {
  @override
  AppAuthState build() => AppAuthState(
        isLoading: false,
        isAuthenticated: true,
        isConvexUserReady: true,
        convexAuthStatus: ConvexAuthStatus.ready,
        user: User(
          id: servedAccount.subject,
          appMetadata: const <String, dynamic>{},
          userMetadata: const <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00.000Z',
        ),
      );
}

final class _RecordingRepository extends ConvexStrategyRepository {
  _RecordingRepository() : super(IcarusConvexApi(_NoTransport()));

  final sent = <List<String>>[];

  @override
  Future<List<app.OpAck>> applyBatch({
    required String strategyPublicId,
    required String clientId,
    required List<app.StrategyOp> ops,
    String? accountSubject,
  }) async {
    sent.add([for (final op in ops) op.opId]);
    throw StateError('the old queue sent a batch');
  }
}

final class _NoTransport implements ConvexTransport {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class _RemoveCrashes extends MemoryDurableStrategyOutboxStore {
  _RemoveCrashes(super.initialValues);

  @override
  Future<void> remove(String storageKey) =>
      Future.error(StateError('the app closed'));
}

final class _ListOutbox implements OldOutbox {
  _ListOutbox(this.records);

  List<DurableOutboxRecord> records;
  final left = <String>[];

  @override
  List<DurableOutboxRecord> workFor(
    String strategyPublicId, {
    required String accountId,
  }) =>
      [
        for (final record in records)
          if (record.strategyPublicId == strategyPublicId &&
              record.accountId == accountId)
            record,
      ];

  @override
  Set<String> strategiesWithWork({required String accountId}) => {
        for (final record in records)
          if (record.accountId == accountId) record.strategyPublicId,
      };

  @override
  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> gone) async {
    records = [
      for (final record in records)
        if (!gone.contains(record)) record,
    ];
    return const OldRecordsGone();
  }

  @override
  void leaveUnmoved(List<DurableOutboxRecord> unmoved, String why) =>
      left.addAll([for (final record in unmoved) record.pending.op.opId]);
}

ProviderContainer _oldQueueOver(
  DurableStrategyOutboxStore outbox, {
  ConvexStrategyRepository? repository,
  bool online = false,
}) =>
    ProviderContainer(overrides: [
      durableStrategyOutboxStoreProvider.overrideWithValue(outbox),
      convexStrategyRepositoryProvider
          .overrideWithValue(repository ?? _RecordingRepository()),
      authProvider.overrideWith(_ReadyAuth.new),
      convexConnectionSnapshotProvider.overrideWithValue(online),
      convexConnectionProvider.overrideWith((ref) => Stream.value(online)),
    ]);

OldWorkMover _moverOver(World world, ProviderContainer container) {
  final mover = OldWorkMover(container.read(strategyOpQueueProvider.notifier));
  world.moveOldWork = (id, account) => mover.move(world.store, account, id);
  return mover;
}

LiveElement _served() => serverRows().elements.whereType<LiveElement>().first;

List<List<String>> _sentFor(World world) => [
      for (final call in world.server.calls)
        if (call.strategyId == strategyId) call.opIds,
    ];

void main() {
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());

  group('an old op reads as the store\'s op with its op ID', () {
    for (final op in _everyOldOpKind) {
      test('${op.type.wireName} ${op.opId}', () {
        final translated = translateOldOp(op);
        expect(
          translated,
          isA<OldOpTranslated>(),
          reason: switch (translated) {
            OldOpNotTranslated(:final why) => why,
            OldOpTranslated() => null,
          },
        );
        final store = (translated as OldOpTranslated).op;
        expect(store.opId, op.opId);
        expect(store.type.wireName, op.type.wireName);
        expect(cloudJsonEquivalent(store.toJson(), op.toJson()), isTrue);
      });
    }

    test('every op kind an older build queued is covered', () {
      expect(
        {for (final op in _everyOldOpKind) op.type},
        OpType.values.toSet()..remove(OpType.pageRestore),
      );
    });

    test(
        'a lineup in the cloud format from before one row per lineup, and an '
        'element the store cannot read, are not translated', () {
      expect(
        translateOldOp(const app.LineupGroupDeleteOp(
          opId: 'retired-delete',
          lineupPublicId: 'lineupOrigin:o1',
          pagePublicId: 'page-1',
          expectedLineupRevision: 1,
        )),
        isA<OldOpNotTranslated>(),
      );
      expect(
        StrategyOp.decode(const {
          'opId': 'retired-add',
          'type': 'lineup.add',
          'lineupPublicId': 'g1',
          'pagePublicId': 'page-1',
          'payload': {
            'kind': 'lineupOrigin',
            'payloadVersion': 1,
            'data': {'id': 'g1'},
          },
          'sortIndex': 0,
        }),
        isA<CouldNotRead<StrategyOp>>(),
      );
      expect(
        StrategyOp.decode(const {
          'opId': 'unknown-kind',
          'type': 'element.add',
          'elementPublicId': 'a1',
          'pagePublicId': 'page-1',
          'payload': {
            'kind': 'hologram',
            'payloadVersion': 1,
            'data': {'id': 'a1'},
          },
          'sortIndex': 0,
        }),
        isA<CouldNotRead<StrategyOp>>(),
      );
    });

    test('a record reads as its op, then the op that waited behind it', () {
      final first = app.ElementPatchOp(
        opId: 'first',
        elementPublicId: 'a1',
        pagePublicId: 'page-1',
        payload: _agent,
        expectedElementRevision: 1,
      );
      final then = app.ElementPatchOp(
        opId: 'then',
        elementPublicId: 'a1',
        pagePublicId: 'page-1',
        payload: _agent,
        expectedElementRevision: 1,
      );
      final record = _record(first).copyWith(
        successorPending: app.PendingOp(op: then, clientId: 'old-client'),
      );
      expect(
        switch (translateOldRecord(record)) {
          OldRecordTranslated(:final ops) => [for (final op in ops) op.opId],
          OldRecordNotTranslated(:final why) => fail(why),
        },
        ['first', 'then'],
      );
    });
  });

  group('the old outbox\'s records as the migration reads them', () {
    test('page descriptor and page content cannot coalesce together', () {
      const descriptor = EntitySyncKey.pageDescriptor('page:1');
      const content = EntitySyncKey.pageContent('page:1');
      expect(descriptor, isNot(content));
      expect(descriptor.kind, EntitySyncKeyKind.pageDescriptor);
      expect(content.kind, EntitySyncKeyKind.pageContent);
      expect(
        descriptor.overlayType,
        ActivePageOverlayEntityType.pageDescriptor,
      );
      expect(content.overlayType, ActivePageOverlayEntityType.pageContent);
      expect(descriptor.toString(), 'page:page%3A1:descriptor');
    });

    test('corrupt persisted record produces attention and remains present', () {
      final store = MemoryDurableStrategyOutboxStore();
      store.values['broken'] = {'outboxVersion': 999};
      final container = _oldQueueOver(store);
      addTearDown(container.dispose);
      final loaded = container.read(strategyOpQueueProvider);
      expect(loaded.durableLoaded, isTrue);
      expect(loaded.needsAttention, isTrue);
      expect(loaded.loadIssues.single.storageKey, 'broken');
      expect(store.values, contains('broken'));
    });

    test('unknown future outbox records fail closed instead of converting', () {
      final future = _record(_oldMoveOf('op-1')).toJson()
        ..['outboxVersion'] = pageChangeOutboxRecordVersion + 1;

      expect(
        () => DurableOutboxRecord.fromJson(future),
        throwsA(isA<FormatException>()),
      );
    });

    test('its record keeps the page as seen through JSON', () {
      final record = DurableOutboxRecord(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        entityKey: const EntitySyncKey.pageChange('change-1'),
        pending: const app.PendingOp(
          op: app.PageDeleteOp(
            opId: 'delete-page-2',
            pagePublicId: 'page-2',
            expectedStrategyRevision: 1,
          ),
          clientId: 'client',
        ),
        status: DurableOutboxStatus.queued,
        createdAt: DateTime.utc(2026, 10, 18),
        updatedAt: DateTime.utc(2026, 10, 18),
        pageChangeSequence: 1,
        seenPage: const app.SeenPage(
          name: 'Page 2',
          isAttack: true,
          content: {'content': 1, 'element:element-1': 3},
        ),
      );
      final read = DurableOutboxRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())) as Map<String, dynamic>,
      );
      expect(read.seenPage!.toJson(), record.seenPage!.toJson());
    });

    test(
        'records go in the order they were made, page changes in their list '
        'order', () {
      final at = DateTime.utc(2026, 11, 20);
      DurableOutboxRecord pageChange(String opId, int place, DateTime made) =>
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: EntitySyncKey.pageChange(opId),
            pending: app.PendingOp(
              op: app.PageReorderOp(
                opId: opId,
                pagePublicId: 'page-1',
                sortIndex: place,
                expectedStrategyRevision: 1,
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.queued,
            createdAt: made,
            updatedAt: made,
            pageChangeSequence: place,
          );
      final records = [
        _record(_oldMoveOf('item-later'),
            at: at.add(const Duration(minutes: 2))),
        pageChange('second-change', 2, at),
        _record(_oldMoveOf('item-first'), at: at),
        pageChange('first-change', 1, at),
      ];
      expect(
        [
          for (final record in inRecordOrder(records)) record.pending.op.opId,
        ],
        ['first-change', 'second-change', 'item-first', 'item-later'],
      );
    });

    test(
        'page changes keep their list order even when the clock went back '
        'between them', () {
      final at = DateTime.utc(2026, 11, 20);
      DurableOutboxRecord move(String opId, int place, DateTime made) =>
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: EntitySyncKey.pageChange(opId),
            pending: app.PendingOp(
              op: app.PageReorderOp(
                opId: opId,
                pagePublicId: 'page-1',
                sortIndex: place,
                expectedStrategyRevision: 1,
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.queued,
            createdAt: made,
            updatedAt: made,
            pageChangeSequence: place,
          );
      expect(
        [
          for (final record in inRecordOrder([
            move('second', 2, at),
            move('first', 1, at.add(const Duration(minutes: 1))),
          ]))
            record.pending.op.opId,
        ],
        ['first', 'second'],
      );
    });

    test(
        'a copied item goes after the add of its page even when the clock '
        'went back between them', () {
      final at = DateTime.utc(2026, 11, 20);
      final add = DurableOutboxRecord(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        entityKey: const EntitySyncKey.pageChange('copy-add'),
        pending: const app.PendingOp(
          op: app.PageAddOp(
            opId: 'copy-add',
            pagePublicId: 'p3',
            name: 'Copy',
            isAttack: true,
            sortIndex: 2,
            expectedStrategyRevision: 1,
          ),
          clientId: 'old-client',
        ),
        status: DurableOutboxStatus.queued,
        createdAt: at.add(const Duration(minutes: 1)),
        updatedAt: at.add(const Duration(minutes: 1)),
        pageChangeSequence: 1,
      );
      expect(
        [
          for (final record in inRecordOrder([
            _record(
              app.ElementAddOp(
                opId: 'copied-item',
                elementPublicId: 'copied-a1',
                pagePublicId: 'p3',
                payload: _agent,
                sortIndex: 0,
              ),
              at: at,
            ),
            _record(_oldMoveOf('other-item'),
                at: at.add(const Duration(seconds: 30))),
            add,
          ]))
            record.pending.op.opId,
        ],
        ['other-item', 'copy-add', 'copied-item'],
      );
    });

    test(
        'an item goes after the add of its page saved before the ordered '
        'page list, even when the clock went back between them', () {
      final at = DateTime.utc(2026, 11, 20);
      final add = _record(
        const app.PageAddOp(
          opId: 'legacy-add',
          pagePublicId: 'p3',
          name: 'Added',
          isAttack: true,
          sortIndex: 2,
          expectedStrategyRevision: 1,
        ),
        at: at.add(const Duration(minutes: 1)),
      );
      expect(add.entityKey, const EntitySyncKey.pageDescriptor('p3'));
      expect(
        [
          for (final record in inRecordOrder([
            _record(
              app.ElementAddOp(
                opId: 'item',
                elementPublicId: 'placed-a1',
                pagePublicId: 'p3',
                payload: _agent,
                sortIndex: 0,
              ),
              at: at,
            ),
            add,
          ]))
            record.pending.op.opId,
        ],
        ['legacy-add', 'item'],
      );
    });
  });

  group('old work moves into the store\'s queue', () {
    test(
        'once the store\'s sender has read the strategy, before anything is '
        'sent for it: the old move goes out through the store\'s sender with '
        'its op ID, lands, and leaves the old outbox', () {
      inWorld((world) {
        final outbox = MemoryDurableStrategyOutboxStore();
        unawaited(outbox.put(_record(_oldMove(_served(), 'old-move', x: 300))));
        world.async.flushMicrotasks();
        final container = _oldQueueOver(outbox);
        addTearDown(container.dispose);
        final queue = container.read(strategyOpQueueProvider.notifier);
        expect(queue.holdsWorkFor(strategyId, accountId: 'account-a'), isTrue);
        _moverOver(world, container);
        bool? movedBeforeFirstSend;
        world.server.onCall =
            (call) => movedBeforeFirstSend ??= outbox.values.isEmpty;

        world.addServedStrategy();
        world.settle(const Duration(seconds: 15));
        expect(movedBeforeFirstSend, isTrue);
        expect(_sentFor(world), [
          ['old-move'],
        ]);
        expect(outbox.values, isEmpty);
        expect(queue.holdsWorkFor(strategyId, accountId: 'account-a'), isFalse);
        expect(world.queueLength(), 0);
        expect(world.server.anyAppliedTwice, isFalse);
        expect(
          (world.server.rows[strategyId]!.element(_served().publicId)!
                  as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 300.0, 'dy': 300.0},
        );
        expect(container.read(strategyOpQueueProvider).loadIssues, isEmpty);
      }, addStrategy: false);
    });

    test(
        'with nothing sent, every old record of a strategy the store holds '
        'goes into its queue in record order, in one commit, and leaves the '
        'old outbox', () {
      inWorld((world) {
        final at = DateTime.utc(2026, 11, 20);
        final outbox = MemoryDurableStrategyOutboxStore();
        unawaited(outbox.putAll([
          _record(
            _oldMove(world.firstElement(), 'old-later', x: 320),
            at: at.add(const Duration(minutes: 1)),
          ),
          _record(
            app.ElementAddOp(
              opId: 'old-add',
              elementPublicId: 'added-here',
              pagePublicId: pageId,
              payload: _agent,
              sortIndex: 9,
            ),
            at: at,
          ),
        ]));
        world.async.flushMicrotasks();
        final container = _oldQueueOver(outbox);
        addTearDown(container.dispose);
        final mover = OldWorkMover(
          container.read(strategyOpQueueProvider.notifier),
        );
        world.account = null;
        world.settle();
        final commits = world.lease.commits;

        OldWorkMove? moved;
        mover
            .move(world.store, servedAccount, strategyId)
            .then((value) => moved = value);
        world.settle();
        expect(moved, isA<OldWorkMoved>());
        expect(world.lease.commits, commits + 1);
        expect(
          [for (final entry in world.cloud().queue.entries) entry.id],
          ['old-add', 'old-later'],
        );
        expect(outbox.values, isEmpty);
        expect(world.server.calls, isEmpty);
      });
    });

    test(
        'the app closing between the commit and the removal commits nothing '
        'twice: the next launch finds the ops in the store\'s queue, removes '
        'the records, and the move is sent once', () {
      inWorld((world) {
        final record = _record(_oldMove(_served(), 'old-move', x: 300));
        final crashing = _RemoveCrashes({
          record.storageKey: Map<String, dynamic>.from(
            jsonDecode(jsonEncode(record.toJson())) as Map,
          ),
        });
        final before = _oldQueueOver(crashing);
        _moverOver(world, before);
        world.addServedStrategy();
        world.settle(const Duration(seconds: 15));
        expect(
          [for (final entry in world.cloud().queue.entries) entry.id],
          ['old-move'],
        );
        expect(_sentFor(world), isEmpty);
        expect(crashing.values.keys, [record.storageKey]);
        before.dispose();

        final relaunched = MemoryDurableStrategyOutboxStore(crashing.values);
        final after = _oldQueueOver(relaunched);
        addTearDown(after.dispose);
        _moverOver(world, after);
        world.sender.wake();
        world.settle(const Duration(seconds: 15));
        expect(relaunched.values, isEmpty);
        expect(_sentFor(world), [
          ['old-move'],
        ]);
        expect(world.queueLength(), 0);
        expect(world.server.anyAppliedTwice, isFalse);
      }, addStrategy: false);
    });

    test(
        'another account\'s records wait in the old outbox, and the store '
        'sends nothing of theirs', () {
      inWorld((world) {
        final theirs = _record(
          _oldMove(_served(), 'their-move', x: 300),
          accountId: 'account-b',
        );
        final outbox = MemoryDurableStrategyOutboxStore();
        unawaited(outbox.put(theirs));
        world.async.flushMicrotasks();
        final container = _oldQueueOver(outbox);
        addTearDown(container.dispose);
        _moverOver(world, container);

        world.addServedStrategy();
        world.commitMove(1);
        world.settle(const Duration(seconds: 15));
        expect(_sentFor(world), [
          ['move-1'],
        ]);
        expect(outbox.values.keys, [theirs.storageKey]);
        expect(
          container
              .read(strategyOpQueueProvider.notifier)
              .holdsWorkFor(strategyId, accountId: 'account-b'),
          isTrue,
        );
      }, addStrategy: false);
    });

    test(
        'a refused old record, waiting for Keep mine or Use cloud, goes out '
        'as it was made and is refused again, for the store\'s own faces to '
        'show', () {
      inWorld((world) {
        world.teammateMoves(1);
        final refused = _record(
          _oldMove(_served(), 'old-refused', x: 300),
          status: DurableOutboxStatus.attention,
          lastError: 'revision_mismatch',
        );
        final outbox = MemoryDurableStrategyOutboxStore();
        unawaited(outbox.put(refused));
        world.async.flushMicrotasks();
        final container = _oldQueueOver(outbox);
        addTearDown(container.dispose);
        _moverOver(world, container);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 15));
        expect(_sentFor(world), [
          ['old-refused'],
        ]);
        expect(outbox.values, isEmpty);
        expect(
          world.views().single.state,
          isA<NeedsUser>().having(
            (state) => state.reason,
            'reason',
            isA<RefusedByServer>().having(
              (reason) => (reason.refusal as RejectedByServer).reason,
              'reason',
              RejectionReason.revisionMismatch,
            ),
          ),
        );
      }, addStrategy: false);
    });

    test(
        'a record that does not translate stays in the old outbox, unmoved, '
        'and the old outbox tells it as work it cannot read', () {
      inWorld((world) {
        final kept = _record(const app.LineupGroupDeleteOp(
          opId: 'retired-delete',
          lineupPublicId: 'lineupOrigin:o1',
          pagePublicId: pageId,
          expectedLineupRevision: 1,
        ));
        final outbox = MemoryDurableStrategyOutboxStore();
        unawaited(outbox.putAll([
          kept,
          _record(_oldMove(_served(), 'old-move', x: 300)),
        ]));
        world.async.flushMicrotasks();
        final container = _oldQueueOver(outbox);
        addTearDown(container.dispose);
        _moverOver(world, container);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 15));
        expect(_sentFor(world), [
          ['old-move'],
        ]);
        expect(outbox.values.keys, [kept.storageKey]);
        final state = container.read(strategyOpQueueProvider);
        expect(state.loadIssues.single.storageKey, kept.storageKey);
        expect(state.outboxIsReliable, isFalse);
      }, addStrategy: false);
    });
  });

  group('what a past build left unsent reaches the server as it was made', () {
    LiveElement onSecondPage(World world) {
      world.secondPageOnServer();
      world.server.teammate(
        strategyId,
        ElementAddOp(
          opId: 'teammate-adds-on-p2',
          elementPublicId: 'on-p2',
          pagePublicId: 'p2',
          payload: _served().payload,
          sortIndex: 0,
        ),
      );
      return world.server.rows[strategyId]!.element('on-p2')! as LiveElement;
    }

    ProviderContainer moverOver(
        World world, List<DurableOutboxRecord> records) {
      final outbox = MemoryDurableStrategyOutboxStore();
      unawaited(outbox.putAll(records));
      world.async.flushMicrotasks();
      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);
      _moverOver(world, container);
      return container;
    }

    test(
        'an old delete of an item on a page the store has not read is sent, '
        'not taken as already stored', () {
      inWorld((world) {
        final element = onSecondPage(world);
        final container = moverOver(world, [
          _record(app.ElementDeleteOp(
            opId: 'old-delete',
            elementPublicId: element.publicId,
            pagePublicId: 'p2',
            expectedElementRevision: element.revision,
          )),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(
          world.server.rows[strategyId]!.element('on-p2'),
          isA<DeletedElement>(),
        );
        expect(
          container
              .read(strategyOpQueueProvider.notifier)
              .holdsWorkFor(strategyId, accountId: 'account-a'),
          isFalse,
        );
        expect(world.queueLength(), 0);
      }, addStrategy: false);
    });

    test(
        'an old page delete is checked against the page as the player saw '
        'it: a page a teammate changed since is held for the player, not '
        'deleted', () {
      inWorld((world) {
        world.secondPageOnServer();
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        const seenThen = app.SeenPage(
          name: 'Page 2',
          isAttack: false,
          content: {'content': 1},
        );
        onSecondPage(world);
        moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.pageChange('old-page-delete'),
            pending: app.PendingOp(
              op: app.PageDeleteOp(
                opId: 'old-page-delete',
                pagePublicId: 'p2',
                expectedStrategyRevision: strategyRevision,
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.queued,
            createdAt: DateTime.utc(2026, 11, 20),
            updatedAt: DateTime.utc(2026, 11, 20),
            pageChangeSequence: 1,
            seenPage: seenThen,
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(world.server.rows[strategyId]!.page('p2'), isA<LivePage>());
        expect(world.views().single.state, isA<NeedsUser>());
      }, addStrategy: false);
    });

    test(
        'an old edit the server took before its answer was lost, then a '
        'teammate changed, is sent again under the past build\'s client and '
        'lands, not asked about', () {
      inWorld((world) {
        final oldMove = _oldMove(_served(), 'old-move', x: 300);
        expect(
          world.server.sentByAnOlderBuild(
            strategyId,
            'old-client',
            (translateOldOp(oldMove) as OldOpTranslated).op,
          ),
          isA<AppliedAnswer>(),
        );
        world.teammateMoves(1);
        final sentAt = start.add(world.async.elapsed);
        moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
            pending: app.PendingOp(
              op: oldMove,
              clientId: 'old-client',
              attempts: 1,
              lastAttemptAt: sentAt,
            ),
            status: DurableOutboxStatus.inFlight,
            createdAt: sentAt,
            updatedAt: sentAt,
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(world.views(), isEmpty);
        expect(world.face(), isNull);
        expect(
          [
            for (final call in world.server.calls)
              if (call.strategyId == strategyId)
                '${call.clientId}: ${call.opIds.join(', ')}',
          ],
          ['old-client: old-move'],
        );
        expect(world.server.anyAppliedTwice, isFalse);
      }, addStrategy: false);
    });

    for (final (taken, says) in [
      (false, 'the server never took, goes out under its client and lands'),
      (
        true,
        'the server took from that build before its answer was lost, is '
            'recognised from the server\'s replay and lands once',
      ),
    ]) {
      test(
          'an old edit an older build sent, which $says, and nothing is left '
          'to sync', () {
        inWorld((world) {
          final oldMove = _oldMove(_served(), 'old-move', x: 300);
          if (taken) {
            world.server.sentByAnOlderBuild(
              strategyId,
              'old-client',
              (translateOldOp(oldMove) as OldOpTranslated).op,
            );
          }
          final sentAt = start.add(world.async.elapsed);
          moverOver(world, [
            DurableOutboxRecord(
              accountId: 'account-a',
              strategyPublicId: strategyId,
              entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
              pending: app.PendingOp(
                op: oldMove,
                clientId: 'old-client',
                attempts: 1,
                lastAttemptAt: sentAt,
              ),
              status: DurableOutboxStatus.inFlight,
              createdAt: sentAt,
              updatedAt: sentAt,
            ),
          ]);

          world.addServedStrategy();
          world.settle(const Duration(seconds: 30));
          expect(world.views(), isEmpty);
          expect(world.queueLength(), 0);
          expect(world.face(), isNull);
          expect(
            (world.server.rows[strategyId]!.element(_served().publicId)!
                    as LiveElement)
                .payload
                .data
                .toJson()['position'],
            {'dx': 300.0, 'dy': 300.0},
          );
          expect(world.server.anyAppliedTwice, isFalse);
          expect(
            [
              for (final call in world.server.calls)
                if (call.strategyId == strategyId) call.clientId,
            ],
            ['old-client'],
          );
        }, addStrategy: false);
      });
    }

    test(
        'an old page copy whose source page the store has not read waits for '
        'that page to be read, and every old edit then moves and lands', () {
      inWorld((world) {
        world.secondPageOnServer();
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        final at = DateTime.utc(2026, 11, 20);
        final container = moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.pageChange('old-copy'),
            pending: app.PendingOp(
              op: app.PageAddOp(
                opId: 'old-copy',
                pagePublicId: 'p3',
                name: 'Copy',
                isAttack: false,
                sortIndex: 2,
                expectedStrategyRevision: strategyRevision,
                copyContentFromPagePublicId: 'p2',
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.queued,
            createdAt: at,
            updatedAt: at,
            pageChangeSequence: 1,
          ),
          _record(
            _oldMove(_served(), 'old-move', x: 300),
            at: at.add(const Duration(minutes: 1)),
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(
          (world.server.rows[strategyId]!.element(_served().publicId)!
                  as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 300.0, 'dy': 300.0},
        );
        expect(world.server.rows[strategyId]!.page('p3'), isA<LivePage>());
        expect(
          container
              .read(strategyOpQueueProvider.notifier)
              .holdsWorkFor(strategyId, accountId: 'account-a'),
          isFalse,
        );
        expect(container.read(strategyOpQueueProvider).loadIssues, isEmpty);
      }, addStrategy: false);
    });

    test(
        'an old page copy an older build may have sent is never expanded '
        'over a list that does not show its page: it stays on the banner, '
        'and the page the server made keeps one copy of its contents', () {
      inWorld((world) {
        world.addServedStrategy();
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        final copy = app.PageAddOp(
          opId: 'old-copy',
          pagePublicId: 'p3',
          name: 'Copy',
          isAttack: true,
          sortIndex: 2,
          expectedStrategyRevision: strategyRevision,
          copyContentFromPagePublicId: pageId,
        );
        expect(
          world.server.applyAll(ServerCall(
            strategyId,
            'old-client',
            servedAccount,
            [
              PageAddOp(
                opId: 'old-copy',
                pagePublicId: 'p3',
                name: 'Copy',
                isAttack: true,
                sortIndex: 2,
                expectedStrategyRevision: strategyRevision,
              ),
            ],
            const ServerTimeNotAsked(),
            const {},
            null,
          )),
          isA<StoreBatchAnswered>(),
        );
        world.server.teammate(
          strategyId,
          ElementAddOp(
            opId: 'copied-by-the-server',
            elementPublicId: 'copied-a1',
            pagePublicId: 'p3',
            payload: _served().payload,
            sortIndex: 0,
          ),
        );
        final sentAt = start.add(world.async.elapsed);
        final container = moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.pageChange('old-copy'),
            pending: app.PendingOp(
              op: copy,
              clientId: 'old-client',
              attempts: 1,
              lastAttemptAt: sentAt,
            ),
            status: DurableOutboxStatus.inFlight,
            createdAt: sentAt,
            updatedAt: sentAt,
            pageChangeSequence: 1,
          ),
        ]);

        world.commitMove(1);
        world.settle(const Duration(seconds: 30));
        expect(
          world.server.rows[strategyId]!
              .elementsOn('p3')
              .whereType<LiveElement>()
              .map((element) => element.publicId),
          ['copied-a1'],
        );
        expect(
          container.read(strategyOpQueueProvider).loadIssues.single.storageKey,
          contains('old-copy'),
        );
      });
    });

    test(
        'an old page copy an older build sent, whose page the server made, '
        'still moves the rename waiting behind it', () {
      inWorld((world) {
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        world.server.applyAll(ServerCall(
          strategyId,
          'old-client',
          servedAccount,
          [
            PageAddOp(
              opId: 'old-copy',
              pagePublicId: 'p3',
              name: 'Copy',
              isAttack: true,
              sortIndex: 2,
              expectedStrategyRevision: strategyRevision,
            ),
          ],
          const ServerTimeNotAsked(),
          const {},
          null,
        ));
        final sentAt = start.add(world.async.elapsed);
        final container = moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.pageDescriptor('p3'),
            pending: app.PendingOp(
              op: app.PageAddOp(
                opId: 'old-copy',
                pagePublicId: 'p3',
                name: 'Copy',
                isAttack: true,
                sortIndex: 2,
                expectedStrategyRevision: strategyRevision,
                copyContentFromPagePublicId: pageId,
              ),
              clientId: 'old-client',
              attempts: 1,
              lastAttemptAt: sentAt,
            ),
            successorPending: app.PendingOp(
              op: const app.PagePatchOp(
                opId: 'old-rename',
                pagePublicId: 'p3',
                name: 'Retake B',
                expectedPageRevision: 1,
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.inFlight,
            createdAt: sentAt,
            updatedAt: sentAt,
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(
          (world.server.rows[strategyId]!.page('p3')! as LivePage).name,
          'Retake B',
        );
        expect(
          container
              .read(strategyOpQueueProvider.notifier)
              .holdsWorkFor(strategyId, accountId: 'account-a'),
          isFalse,
        );
        expect(container.read(strategyOpQueueProvider).loadIssues, isEmpty);
        expect(world.views(), isEmpty);
      }, addStrategy: false);
    });

    test(
        'an old page delete is held for the player when the page holds a row '
        'this build cannot read', () {
      inWorld((world) {
        world.secondPageOnServer();
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        world.server.rows[strategyId] =
            world.server.rows[strategyId]!.withRows([
          UnreadableElement(
            publicId: 'from-a-newer-build',
            pagePublicId: 'p2',
            stored: const {
              'publicId': 'from-a-newer-build',
              'pagePublicId': 'p2',
              'payload': {
                'kind': 'agent',
                'payloadVersion': 999,
                'data': {'id': 'from-a-newer-build'},
              },
              'sortIndex': 0,
              'revision': 1,
              'deleted': false,
              'createdAt': firstLife + 7,
            },
            problem: 'an element from a newer build',
            reason: const Damaged(),
          ),
        ]);
        moverOver(world, [
          DurableOutboxRecord(
            accountId: 'account-a',
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.pageChange('old-page-delete'),
            pending: app.PendingOp(
              op: app.PageDeleteOp(
                opId: 'old-page-delete',
                pagePublicId: 'p2',
                expectedStrategyRevision: strategyRevision,
              ),
              clientId: 'old-client',
            ),
            status: DurableOutboxStatus.queued,
            createdAt: DateTime.utc(2026, 11, 20),
            updatedAt: DateTime.utc(2026, 11, 20),
            pageChangeSequence: 1,
            seenPage: const app.SeenPage(
              name: 'Page 2',
              isAttack: false,
              content: {'content': 1},
            ),
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(world.server.rows[strategyId]!.page('p2'), isA<LivePage>());
        expect(world.views().single.state, isA<NeedsUser>());
      }, addStrategy: false);
    });

    test(
        'a page copy a crash cut short in the old outbox is not moved: it and '
        'its items stay on the banner, and no part of it reaches the server',
        () {
      inWorld((world) {
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        final at = DateTime.utc(2026, 11, 20);
        final copied = app.ElementAddOp(
          opId: 'copied-a',
          elementPublicId: 'copied-a',
          pagePublicId: 'p3',
          payload: _served().payload,
          sortIndex: 0,
        );
        final add = DurableOutboxRecord(
          accountId: 'account-a',
          strategyPublicId: strategyId,
          entityKey: const EntitySyncKey.pageChange('copy-add'),
          pending: app.PendingOp(
            op: app.PageAddOp(
              opId: 'copy-add',
              pagePublicId: 'p3',
              name: 'Copy',
              isAttack: true,
              sortIndex: 2,
              expectedStrategyRevision: strategyRevision,
            ),
            clientId: 'old-client',
          ),
          status: DurableOutboxStatus.queued,
          createdAt: at,
          updatedAt: at,
          pageChangeSequence: 1,
          pageCopyKeys: [
            '${const EntitySyncKey.element('p3', 'copied-a')}',
            '${const EntitySyncKey.element('p3', 'copied-b')}',
          ],
        );
        final item = _record(copied, at: at);
        final container = moverOver(world, [add, item]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(world.server.rows[strategyId]!.page('p3'), isNull);
        expect(
          {
            for (final issue
                in container.read(strategyOpQueueProvider).loadIssues)
              issue.storageKey,
          },
          {add.storageKey, item.storageKey},
        );
      }, addStrategy: false);
    });

    test(
        'a page copy the store refuses for good stays on the banner, and the '
        'rest of the strategy\'s old work moves and lands', () {
      inWorld((world) {
        world.secondPageOnServer();
        world.server.rows[strategyId] =
            world.server.rows[strategyId]!.withRows([
          UnreadableLineupGroup(
            publicId: 'from-a-newer-build',
            strategyPublicId: strategyId,
            pagePublicId: 'p2',
            stored: const {
              'publicId': 'from-a-newer-build',
              'strategyPublicId': strategyId,
              'pagePublicId': 'p2',
              'payload': {
                'kind': 'lineups',
                'payloadVersion': 2,
                'data': {'id': 'from-a-newer-build'},
              },
              'sortIndex': 0,
              'revision': 1,
              'deleted': false,
              'createdAt': firstLife + 9,
            },
            problem: 'a lineup group from a newer build',
          ),
        ]);
        final strategyRevision =
            world.server.rows[strategyId]!.strategy.revision;
        final at = DateTime.utc(2026, 11, 20);
        final copy = DurableOutboxRecord(
          accountId: 'account-a',
          strategyPublicId: strategyId,
          entityKey: const EntitySyncKey.pageChange('old-copy'),
          pending: app.PendingOp(
            op: app.PageAddOp(
              opId: 'old-copy',
              pagePublicId: 'p3',
              name: 'Copy',
              isAttack: false,
              sortIndex: 2,
              expectedStrategyRevision: strategyRevision,
              copyContentFromPagePublicId: 'p2',
            ),
            clientId: 'old-client',
          ),
          status: DurableOutboxStatus.queued,
          createdAt: at,
          updatedAt: at,
          pageChangeSequence: 1,
        );
        final container = moverOver(world, [
          copy,
          _record(
            _oldMove(_served(), 'old-move', x: 300),
            at: at.add(const Duration(minutes: 1)),
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(
          (world.server.rows[strategyId]!.element(_served().publicId)!
                  as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 300.0, 'dy': 300.0},
        );
        expect(
          container.read(strategyOpQueueProvider).loadIssues.single.storageKey,
          copy.storageKey,
        );
      }, addStrategy: false);
    });

    test(
        'an old item added, then changed before its add was answered, lands '
        'with the change, not as a second add the server refuses', () {
      inWorld((world) {
        final payload = _served().payload;
        ElementPayload at(double x) => payload.withData({
              ...payload.data.toJson(),
              'id': 'added-then-moved',
              'position': {'dx': x, 'dy': x},
            });
        final added = app.ElementAddOp(
          opId: 'old-add',
          elementPublicId: 'added-then-moved',
          pagePublicId: pageId,
          payload: at(40),
          sortIndex: 9,
        );
        moverOver(world, [
          _record(added).copyWith(
            successorPending: app.PendingOp(
              op: app.ElementAddOp(
                opId: 'old-add-again',
                elementPublicId: 'added-then-moved',
                pagePublicId: pageId,
                payload: at(80),
                sortIndex: 9,
              ),
              clientId: 'old-client',
            ),
          ),
        ]);

        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(world.views(), isEmpty);
        expect(
          (world.server.rows[strategyId]!.element('added-then-moved')!
                  as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 80.0, 'dy': 80.0},
        );
      }, addStrategy: false);
    });

    test(
        'a record left on the banner and then rewritten with a new op is '
        'moved again in the same run', () {
      inWorld((world) {
        final outbox = _ListOutbox([
          _record(
            const app.LineupGroupDeleteOp(
              opId: 'old-format-add',
              lineupPublicId: 'lineupOrigin:o1',
              pagePublicId: pageId,
              expectedLineupRevision: 1,
            ),
          ),
        ]);
        final mover = OldWorkMover(outbox);
        world.moveOldWork =
            (strategy, account) => mover.move(world.store, account, strategy);
        world.addServedStrategy();
        world.settle(const Duration(seconds: 30));
        expect(outbox.left, ['old-format-add']);

        outbox.records = [
          _record(
            app.ElementAddOp(
              opId: 'rewritten-add',
              elementPublicId: 'added-here',
              pagePublicId: pageId,
              payload: _served().payload,
              sortIndex: 9,
            ),
          ),
        ];
        OldWorkMove? again;
        mover
            .move(world.store, servedAccount, strategyId)
            .then((value) => again = value);
        world.settle();
        expect(again, isA<OldWorkMoved>());
        world.sender.wake();
        world.settle(const Duration(seconds: 30));
        expect(world.server.rows[strategyId]!.element('added-here'), isNotNull);
        expect(outbox.records, isEmpty);
      }, addStrategy: false);
    });
  });

  group('the old queue never sends', () {
    test(
        'signed in and online with work in its outbox, it sends nothing and '
        'keeps the work', () async {
      final outbox = MemoryDurableStrategyOutboxStore();
      await outbox.put(_record(_oldMoveOf('old-move')));
      final repository = _RecordingRepository();
      final container = _oldQueueOver(
        outbox,
        repository: repository,
        online: true,
      );
      addTearDown(container.dispose);
      container.read(strategyOpQueueProvider);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(repository.sent, isEmpty);
      expect(outbox.values.keys, [_record(_oldMoveOf('old-move')).storageKey]);
    });

    test(
        'a record rewritten while its move was being saved stays in the old '
        'outbox for the next move', () async {
      final moved = _record(_oldMoveOf('moved-op'));
      final rewritten = _record(_oldMoveOf('rewritten-op'));
      final outbox = MemoryDurableStrategyOutboxStore();
      await outbox.put(rewritten);
      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);

      await container.read(strategyOpQueueProvider.notifier).remove([moved]);
      expect(outbox.values.keys, [rewritten.storageKey]);
      expect(
        container
            .read(strategyOpQueueProvider.notifier)
            .workFor(strategyId, accountId: 'account-a')
            .single
            .pending
            .op
            .opId,
        'rewritten-op',
      );
    });

    test(
        'a rewritten record that moves clears the warning its earlier version '
        'left on the banner', () async {
      final left = _record(_oldMoveOf('left-op'));
      final rewritten = _record(_oldMoveOf('rewritten-op'));
      final outbox = MemoryDurableStrategyOutboxStore();
      await outbox.put(rewritten);
      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);
      final queue = container.read(strategyOpQueueProvider.notifier)
        ..setCurrentAccount('account-a');
      queue.leaveUnmoved([left], 'refused');
      expect(container.read(strategyOpQueueProvider).loadIssues, hasLength(1));

      expect(await queue.remove([rewritten]), isA<OldRecordsGone>());
      expect(outbox.values, isEmpty);
      expect(container.read(strategyOpQueueProvider).loadIssues, isEmpty);
      expect(container.read(strategyOpQueueProvider).outboxIsReliable, isTrue);
    });

    test(
        'a record the move left behind counts as neither being sent nor '
        'waiting for the player', () async {
      final left = _record(_oldMoveOf('left-op'));
      final outbox = MemoryDurableStrategyOutboxStore();
      await outbox.put(left);
      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);
      final queue = container.read(strategyOpQueueProvider.notifier)
        ..setCurrentAccount('account-a');
      expect(
        container.read(strategyOpQueueProvider).stillMoving.workCount,
        1,
      );
      queue.leaveUnmoved([left], 'refused');

      final state = container.read(strategyOpQueueProvider);
      expect(state.stillMoving.hasWork, isFalse);
      expect(state.accountOutbox.workCount, 1);
      expect(state.outboxIsReliable, isFalse);
      expect(outbox.values, hasLength(1));
    });

    test('discarding a record the move left on the banner clears its warning',
        () async {
      final retired = _record(
        const app.LineupGroupDeleteOp(
          opId: 'retired-delete',
          lineupPublicId: 'lineupOrigin:o1',
          pagePublicId: pageId,
          expectedLineupRevision: 1,
        ),
        status: DurableOutboxStatus.attention,
        lastError: 'retired',
      );
      final outbox = MemoryDurableStrategyOutboxStore();
      await outbox.put(retired);
      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);
      final queue = container.read(strategyOpQueueProvider.notifier)
        ..setCurrentAccount('account-a');
      queue.leaveUnmoved([retired], 'not translated');
      expect(container.read(strategyOpQueueProvider).loadIssues, hasLength(1));

      await queue.discardDeletedStrategy(strategyId);
      expect(outbox.values, isEmpty);
      expect(container.read(strategyOpQueueProvider).loadIssues, isEmpty);
      expect(container.read(strategyOpQueueProvider).outboxIsReliable, isTrue);
    });

    test(
        'retired pre-group lineup adds and patches load into attention, keep '
        'their raw op, do not translate, and can be discarded', () async {
      final at = DateTime.utc(2026, 11, 20).toIso8601String();
      final addOp = <String, dynamic>{
        'opId': 'retired-add',
        'type': 'lineup.add',
        'lineupPublicId': 'k1',
        'pagePublicId': pageId,
        'payload': {
          'kind': 'lineupOrigin',
          'payloadVersion': 1,
          'data': {'id': 'k1'},
        },
        'sortIndex': 0,
      };
      final patchOp = <String, dynamic>{
        'opId': 'retired-patch',
        'type': 'lineup.patch',
        'lineupPublicId': 'k2',
        'pagePublicId': pageId,
        'payload': {
          'kind': 'lineupLink',
          'payloadVersion': 1,
          'data': {'id': 'k2'},
        },
        'expectedLineupRevision': 2,
      };
      final addKey = DurableOutboxRecord.createStorageKey(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        entityKey: const EntitySyncKey.lineup(pageId, 'k1'),
      );
      final patchKey = DurableOutboxRecord.createStorageKey(
        accountId: 'account-a',
        strategyPublicId: strategyId,
        entityKey: const EntitySyncKey.lineup(pageId, 'k2'),
      );
      final outbox = MemoryDurableStrategyOutboxStore({
        addKey: {
          'outboxVersion': durableOutboxRecordVersion,
          'accountId': 'account-a',
          'strategyPublicId': strategyId,
          'entityKey': '${const EntitySyncKey.lineup(pageId, 'k1')}',
          'clientId': 'old-client',
          'opId': 'retired-add',
          'op': addOp,
          'attempts': 1,
          'status': DurableOutboxStatus.paused.name,
          'lastError': 'CLIENT_UPGRADE_REQUIRED: update Icarus',
          'createdAt': at,
          'updatedAt': at,
        },
        patchKey: {
          'outboxVersion': durableOutboxRecordVersion,
          'accountId': 'account-a',
          'strategyPublicId': strategyId,
          'entityKey': '${const EntitySyncKey.lineup(pageId, 'k2')}',
          'clientId': 'old-client',
          'opId': 'retired-patch',
          'op': patchOp,
          'attempts': 1,
          'status': DurableOutboxStatus.queued.name,
          'createdAt': at,
          'updatedAt': at,
        },
      });
      final loaded = outbox.load();
      expect(loaded.issues, isEmpty);
      expect(loaded.records, hasLength(2));
      for (final record in loaded.records) {
        expect(record.isRetiredLineup, isTrue);
        expect(translateOldRecord(record), isA<OldRecordNotTranslated>());
      }
      expect(
        loaded.records
            .firstWhere((r) => r.storageKey == addKey)
            .toJson()['op'],
        addOp,
      );
      expect(
        loaded.records
            .firstWhere((r) => r.storageKey == patchKey)
            .toJson()['op'],
        patchOp,
      );

      final container = _oldQueueOver(outbox);
      addTearDown(container.dispose);
      final queue = container.read(strategyOpQueueProvider.notifier)
        ..setCurrentAccount('account-a');
      final state = container.read(strategyOpQueueProvider);
      expect(state.loadIssues, isEmpty);
      expect(state.outboxIsReliable, isTrue);
      final summary = state.accountOutbox.strategies[strategyId]!;
      expect(summary.attentionCount, 2);
      expect(summary.queuedCount, 0);
      final live = queue.workFor(strategyId, accountId: 'account-a');
      expect(live, hasLength(2));
      for (final record in live) {
        expect(record.isRetiredLineup, isTrue);
        expect(record.status, DurableOutboxStatus.attention);
        expect(translateOldRecord(record), isA<OldRecordNotTranslated>());
      }
      expect(
        live.firstWhere((r) => r.storageKey == addKey).toJson()['op'],
        addOp,
      );

      await queue.discardDeletedStrategy(strategyId);
      expect(outbox.values, isEmpty);
      expect(container.read(strategyOpQueueProvider).outboxIsReliable, isTrue);
    });
  });
}

app.ElementPatchOp _oldMoveOf(String opId) => app.ElementPatchOp(
      opId: opId,
      elementPublicId: 'a1',
      pagePublicId: pageId,
      payload: _agent,
      expectedElementRevision: 1,
    );
