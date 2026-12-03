import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_results.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/store_batch.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/maps.dart';
import 'package:icarus/const/placed_classes.dart' show PlacedText;
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/library_store/call_governor.dart' show ReadOfList;
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/utility_provider.dart';
import 'package:icarus/providers/text_draft_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/ability_provider.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/share_link_provider.dart';
import 'package:icarus/providers/strategy_opening_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        CommitRefusal,
        BatchRefusal,
        Committed,
        CouldNotRead,
        Read,
        ElementPayload,
        LineupGroupPayload,
        LineupGroupRow,
        ElementRow,
        LibraryStore,
        LiveElement,
        MemoryStorage,
        NeedsUser,
        ReadablePageSettings,
        Released,
        SaveInDoubt,
        Saving,
        Standing,
        StorageExisted,
        StrategyRowSet,
        standingOf;
import 'package:icarus_library/icarus_library.dart' as store
    show
        PendingOp,
        ElementAddOp,
        ElementPatchOp,
        LineupGroupPatchOp,
        StrategyPatchOp;
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../opens_now_support.dart';
import 'cloud_sender_live_test.dart' show LivePageServer, stampOf, theList;
import '../older_rows_support.dart';
import 'live_pages.dart' show elementFrom, jsonOf;
import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, pageList, secondPage, servedAccount, serverRows, strategyId;

final class _TwoStrategiesServer extends LivePageServer {
  _TwoStrategiesServer(super.world);

  static Object? _renamed(Object? value, String strategy) => switch (value) {
        strategyId => strategy,
        final Map<Object?, Object?> map => {
            for (final MapEntry(:key, :value) in map.entries)
              key: _renamed(value, strategy),
          },
        final List<Object?> list => [
            for (final item in list) _renamed(item, strategy),
          ],
        _ => value,
      };

  static String _subjectOf(String name, ConvexObject args) =>
      name == 'strategy:getPageList'
          ? theList
          : args.value['pagePublicId']!.toDart()! as String;

  Stamped<ConvexValue> _answerFor(String subject, ConvexObject args) {
    final strategy = args.value['strategyPublicId']!.toDart()! as String;
    return switch (answerOf(subject)) {
      StampedValue(:final value, :final stamp) when strategy != strategyId =>
        StampedValue(
          ConvexValue.fromDart(_renamed(value.toDart(), strategy)),
          stamp,
        ),
      final answer => answer,
    };
  }

  String? refusing;

  void refuseEverything(String code) {
    refusing = code;
    for (final (_, _, controller) in [...watched]) {
      controller.add(StampedError(
        ConvexTransportError(rawCode: code, message: 'refused'),
        stampOf(world.server.stamp()),
      ));
    }
  }

  Completer<void>? readsHeld;

  @override
  Future<ConvexValue> query(String name, ConvexObject args) async {
    calls.add('query $name');
    await readsHeld?.future;
    if (refusing case final code?) {
      throw ConvexTransportError(rawCode: code, message: 'refused');
    }
    return switch (_answerFor(_subjectOf(name, args), args)) {
      StampedValue(:final value) => value,
      StampedError(:final error) => throw error,
    };
  }

  @override
  Future<Stamped<ConvexValue>> queryStamped(
    String name,
    ConvexObject args,
  ) async {
    calls.add('queryStamped $name');
    await readsHeld?.future;
    if (refusing case final code?) {
      throw ConvexTransportError(rawCode: code, message: 'refused');
    }
    return _answerFor(_subjectOf(name, args), args);
  }

  @override
  Stream<Stamped<ConvexValue>> subscribeStamped(
    String name,
    ConvexObject args,
  ) {
    calls.add('subscribeStamped $name');
    final subject = _subjectOf(name, args);
    late final StreamController<Stamped<ConvexValue>> controller;
    controller = StreamController<Stamped<ConvexValue>>(
      onListen: () {
        watched.add((subject, args, controller));
        if (!silent.contains(subject)) {
          controller.add(_answerFor(subject, args));
        }
      },
      onCancel: () => watched.removeWhere((each) => each.$3 == controller),
    );
    return controller.stream;
  }

  final watched =
      <(String, ConvexObject, StreamController<Stamped<ConvexValue>>)>[];
  final silent = <String>{};

  void push(String subject) {
    for (final (each, args, controller) in [...watched]) {
      if (each == subject) controller.add(_answerFor(subject, args));
    }
  }
}

final class _OldQueueServer extends ConvexStrategyRepository {
  _OldQueueServer(super.api);

  var accepts = false;
  var refuses = false;
  Completer<void>? answersLater;
  void Function()? lands;
  final sent = <String>[];

  @override
  Future<List<OpAck>> applyBatch({
    required String strategyPublicId,
    required String clientId,
    required List<StrategyOp> ops,
    String? accountSubject,
  }) async {
    sent.add(strategyPublicId);
    await answersLater?.future;
    if (!accepts) throw const SocketException('the old queue is offline');
    if (refuses) {
      return [
        for (final op in ops)
          RejectedOpAck(
            opId: op.opId,
            rejectionReason: OpRejectionReason.revisionMismatch,
          ),
      ];
    }
    lands?.call();
    return [for (final op in ops) AppliedOpAck(opId: op.opId, revision: 9)];
  }
}

class _SignedIn extends AuthProvider {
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

class _Running extends CloudSenderNotifier {
  _Running(this.sender);

  final CloudSender? sender;

  @override
  CloudSender? build() => sender;

  void replace(CloudSender next) => state = next;
}

class _Owned extends StoreOwnership {
  _Owned(this.owner);

  final StateProvider<StoreOwned?> owner;

  @override
  StoreOwned? build() => ref.watch(owner);
}

final class _WorldLibrary extends LibraryStoreNotifier {
  _WorldLibrary(this.store);

  final LibraryStore store;

  @override
  LibraryStoreState build() => LibraryStoreReady(
        const StoreDatabase('icarus-library'),
        store,
        const StorageExisted(),
        const [],
        () async => const Released(),
      );
}

class _IdleMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);
}

class _Strategies extends StrategyProvider {
  @override
  Future<Directory> setStorageDirectory(String strategyID) async =>
      Directory.systemTemp;
}

DurableOutboxRecord _oldOutboxRecord({
  String strategy = strategyId,
  DurableOutboxStatus status = DurableOutboxStatus.queued,
  String element = 'a1',
  int attempts = 0,
}) {
  final at = DateTime.utc(2026, 11, 20);
  final op = ElementPatchOp(
    opId: 'old-$strategy-${status.name}',
    elementPublicId: element,
    pagePublicId: pageId,
    payload: const {'value': 'kept'},
    expectedElementRevision: 1,
  );
  return DurableOutboxRecord(
    accountId: servedAccount.subject,
    strategyPublicId: strategy,
    entityKey: EntitySyncKey.element(pageId, element),
    pending: PendingOp(op: op, clientId: 'old-client', attempts: attempts),
    status: status,
    createdAt: at,
    updatedAt: at,
    lastError: status == DurableOutboxStatus.attention ? 'needs you' : null,
  );
}

final class _Editor {
  _Editor._(this.world, this.server, this.oldQueue, this.container);

  final World world;
  final _TwoStrategiesServer server;
  final _OldQueueServer oldQueue;
  final ProviderContainer container;

  static _Editor over(
    World world, {
    List<DurableOutboxRecord> outbox = const [],
    bool libraryReady = false,
    bool senderReady = true,
    bool oldPathTakesEdits = false,
    Completer<void>? answersLater,
    MemoryDurableStrategyOutboxStore? outboxStore,
  }) {
    TestWidgetsFlutterBinding.ensureInitialized();
    final server = _TwoStrategiesServer(world);
    final oldQueue = _OldQueueServer(IcarusConvexApi(server))
      ..answersLater = answersLater;
    final store = outboxStore ?? MemoryDurableStrategyOutboxStore();
    for (final record in outbox) {
      unawaited(store.put(record));
    }
    world.async.flushMicrotasks();
    final container = ProviderContainer(overrides: [
      oldPathTakesEditsProvider.overrideWithValue(oldPathTakesEdits),
      convexStrategyRepositoryProvider.overrideWithValue(oldQueue),
      storeRepositoryProvider.overrideWithValue(
        ConvexStrategyRepository.stamped(server),
      ),
      durableStrategyOutboxStoreProvider.overrideWithValue(store),
      authProvider.overrideWith(_SignedIn.new),
      cloudSenderProvider
          .overrideWith(() => _Running(senderReady ? world.sender : null)),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
      cloudCopyScopeProvider.overrideWithValue(null),
      convexConnectionSnapshotProvider.overrideWithValue(true),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      cloudOfflineProvider.overrideWithValue(false),
      strategyProvider.overrideWith(_Strategies.new),
      if (libraryReady)
        libraryStoreProvider.overrideWith(() => _WorldLibrary(world.store)),
    ]);
    container.read(storeLiveResultsProvider).attach(world.sender);
    final oldWork = container.read(oldOutboxWorkProvider);
    world.oldWorkFirst = oldWork.holds;
    oldWork.changes(world.sender.wake);
    container.read(strategyOpQueueProvider);
    container.read(remoteEditorSnapshotProvider);
    world.settle();
    return _Editor._(world, server, oldQueue, container);
  }

  StrategyProvider get strategies => container.read(strategyProvider.notifier);

  bool open([String id = strategyId]) {
    world.openInEditor(id);
    bool? opened;
    Object? threw;
    strategies.openCloudStrategy(id).then(
      (value) => opened = value,
      onError: (Object error) {
        threw = error;
        return false;
      },
    );
    world.settle(const Duration(seconds: 2));
    if (threw != null) throw threw!;
    return opened ?? (throw StateError('the open did not finish'));
  }

  void switchTo(String page) {
    var done = false;
    strategies.setActivePage(page).then((_) => done = true);
    world.settle(const Duration(seconds: 2));
    expect(done, isTrue, reason: 'the page switch did not finish');
  }

  String? get shownPage =>
      container.read(strategyPageSessionProvider).activePageId;

  StorePageNotRead? get notRead => container.read(storePageNotReadProvider);

  List<String> get agents =>
      [for (final agent in container.read(agentProvider)) agent.id];

  Offset? agentAt(String id) {
    for (final agent in container.read(agentProvider)) {
      if (agent.id == id) return agent.position;
    }
    return null;
  }

  ({List<String> editor, List<String> sender}) callsDuring(
      void Function() act) {
    final before = server.calls.length;
    final senderBefore =
        world.server.readCalls.length + world.server.calls.length;
    act();
    world.settle(const Duration(seconds: 30));
    return (
      editor: server.calls.skip(before).toList(),
      sender: [
        for (final call in world.server.readCalls) 'read $call',
        for (final call in world.server.calls) 'send ${call.opIds.join(',')}',
      ].skip(senderBefore).toList(),
    );
  }

  void close() {
    unawaited(strategies.clearCurrentStrategy());
    world.openInEditor(null);
    world.settle();
  }

  StoreOwned? get owned => container.read(storeOwnedProvider);

  StrategySaveState get saveState => container.read(strategySaveStateProvider);

  bool get oldQueueHoldsWork => container
      .read(strategyOpQueueProvider.notifier)
      .holdsWorkFor(strategyId, accountId: servedAccount.subject);

  List<String> get senderCalls => [
        for (final call in world.server.readCalls)
          if (call.strategyId == strategyId) 'read $call (${call.why})',
        for (final call in world.server.calls)
          if (call.strategyId == strategyId) 'send ${call.opIds}',
      ];

  void dispose() {
    container.dispose();
    world.settle();
  }
}

final class _GatedOutbox extends MemoryDurableStrategyOutboxStore {
  Completer<void>? gate;

  @override
  Future<void> put(DurableOutboxRecord record) async {
    await gate?.future;
    return super.put(record);
  }
}

final class _HoldingOldQueue extends StrategyOpQueueNotifier {
  var holding = true;

  @override
  StrategyOpQueueState build() => const StrategyOpQueueState();

  @override
  bool holdsWorkFor(String strategyPublicId, {required String? accountId}) =>
      holding && strategyPublicId == strategyId;

  void drained() {
    holding = false;
    state = state.copyWith(isFlushing: false);
  }
}

List<String> _tripwireReports() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source == 'strategy_op_queue:store_owned') entry.message,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());

  test(
      'opened under own with nothing in the old outbox, a cloud strategy is '
      'store-owned and taken up by the sender, its save facts begun, its page '
      'and its pages editable, the strategy\'s name and every-page controls '
      'on, not view-only, and its role the server\'s', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      expect(editor.owned?.strategyId, strategyId);
      expect(world.holds(), isTrue);
      expect(editor.saveState.storeOwned, isNotNull);
      expect(editor.saveState.storeOwned!.canvasAheadOfStore, isFalse);
      final capabilities =
          editor.container.read(currentStrategyCapabilitiesProvider);
      expect(capabilities.canEditPages, isTrue);
      expect(capabilities.canAddPage, isTrue);
      expect(capabilities.canRenamePage, isTrue);
      expect(capabilities.canDeletePage, isTrue);
      expect(capabilities.canReorderPages, isTrue);
      expect(capabilities.canRenameStrategy, isTrue);
      expect(capabilities.canChangeEveryPage, isTrue);
      expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
      expect(editor.container.read(lastKnownCloudRoleProvider), 'owner');
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'closing a store-owned strategy and opening one the old queue owns '
      'clears its save facts, and so does opening that one with no close '
      'between', () {
    inWorld((world) {
      final editor = _Editor.over(
        world,
        outbox: [_oldOutboxRecord(strategy: 'hand-2')],
      );
      editor.open();
      expect(editor.saveState.storeOwned, isNotNull);
      editor.close();
      expect(editor.saveState.storeOwned, isNull);
      editor.open('hand-2');
      expect(editor.owned, isNull);
      expect(editor.saveState.storeOwned, isNull);

      editor.open();
      expect(editor.saveState.storeOwned, isNotNull);
      editor.open('hand-2');
      expect(editor.owned, isNull);
      expect(editor.saveState.storeOwned, isNull);
      expect(editor.container.read(isViewOnlyStrategyProvider), isTrue);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'new unsent work on a page counts as that page\'s work while a conflict '
      'held on another page leaves the sync face as it was', () {
    inWorld((world) {
      world.secondPageOnServer();
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final pages = <Set<String>>[];
      editor.container.listen(
        storeWorkPagesProvider,
        (_, next) => pages.add(next.valueOrNull ?? const {}),
        fireImmediately: true,
      );
      world.sender.hold('the move waits');
      world.commitMove(1);
      world.teammateMoves(1);
      world.sender.release();
      world.settle(const Duration(seconds: 30));
      final face = editor.container.read(storeSyncFaceProvider);
      expect(face, isA<HeldForYou>());

      final element = world.firstElement();
      final second = secondPage().page.publicId;
      world.sender.hold('the add waits');
      world.commit([
        store.ElementAddOp(
          opId: 'add-on-second-page',
          elementPublicId: 'agent-on-second-page',
          pagePublicId: second,
          payload: element.payload,
          sortIndex: 0,
        ),
      ]);
      world.settle(const Duration(seconds: 5));

      expect(editor.container.read(storeSyncFaceProvider), face);
      expect(pages.last, contains(second));
      editor.dispose();
    });
  });

  test(
      'a strategy with unsent work in the old outbox opens on the old path, '
      'also when the store holds unsent work for it', () {
    inWorld((world) {
      final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
      editor.dispose();
    });
    inWorld((world) {
      world.sender.hold('the store\'s rename waits');
      world.commitRename(strategyId, 'store-rename');
      final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
      expect(editor.oldQueueHoldsWork, isTrue);
      expect(world.queueLength(), 1);
      editor.dispose();
    });
  });

  test(
      'a write to the old queue for the store-owned strategy is refused and '
      'reported, and nothing is kept or sent; the page on screen is handed to '
      'nothing', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.open();
      PageHandover? handover;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage()
          .then((value) => handover = value);
      world.settle();
      expect(handover, isA<NothingToHandOver>());
      expect(_tripwireReports(), isEmpty);

      OutboxWrite? write;
      editor.container
          .read(strategyOpQueueProvider.notifier)
          .syncDesiredOpsForPage(
              strategyPublicId: strategyId,
              pageId: pageId,
              desiredOpsByEntityKey: {
            const EntitySyncKey.element(pageId, 'a1'):
                _oldOutboxRecord().pending.op,
          }).then((value) => write = value);
      world.settle();
      expect(write, OutboxWrite.failed);
      expect(_tripwireReports(), hasLength(1));
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(editor.oldQueue.sent, isEmpty);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'with work in both queues the strategy opens on the old path and the '
      'store sends nothing while the old queue holds work; once the old change '
      'has landed, the store\'s edit goes out with the strategy still open '
      'there, checked against the version it was made on, and comes back '
      'held; the open is then the store\'s, and the old queue sends no new '
      'edit for it', () {
    inWorld((world) {
      final element = world.firstElement();
      final answers = Completer<void>();
      final order = <String>[];
      final storeSends = <ServerCall>[];
      world.commitMove(1);
      final editor = _Editor.over(
        world,
        outbox: [_oldOutboxRecord(element: element.publicId)],
        answersLater: answers,
      );
      editor.oldQueue.lands = () {
        order.add('old change landed');
        world.teammateMoves(1);
      };
      world.server.onCall = (call) {
        if (call.strategyId != strategyId) return;
        order.add('store sent');
        storeSends.add(call);
      };
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
      world.settle(const Duration(seconds: 15));
      expect(order, isEmpty);
      expect(world.queueLength(), 1);

      editor.oldQueue.accepts = true;
      answers.complete();
      world.settle(const Duration(seconds: 30));
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(order, ['old change landed', 'store sent']);
      final sent = storeSends.single.ops.single as store.ElementPatchOp;
      expect(sent.expectedElementRevision, element.revision);
      expect(storeSends.single.unchecked, isEmpty);
      final onServer = world.server.rows[strategyId]!.element(element.publicId)!
          as LiveElement;
      expect(onServer.payload.data.toJson()['position'],
          {'dx': 601.0, 'dy': 551.0});
      expect(world.views().map((view) => view.state), [isA<NeedsUser>()]);

      editor.oldQueue.lands = null;
      final oldSends = editor.oldQueue.sent.length;
      editor.container.read(strategyOpQueueProvider.notifier).enqueueOffCanvas(
          strategyPublicId: strategyId,
          _oldOutboxRecord(element: 'c1').pending.op);
      world.settle(const Duration(seconds: 30));
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.oldQueue.sent.length, oldSends);
      expect(storeSends, hasLength(1));
      editor.dispose();
    });
  });

  test(
      'an old change refused for a conflict keeps the strategy on the old path '
      'with the old answers and the store sending nothing; once the player has '
      'answered, the store\'s edit is sent', () {
    inWorld((world) {
      final element = world.firstElement();
      final storeSends = <ServerCall>[];
      world.commitMove(1);
      final editor = _Editor.over(
        world,
        outbox: [_oldOutboxRecord(element: element.publicId)],
      );
      editor.oldQueue
        ..accepts = true
        ..refuses = true;
      world.server.onCall = (call) {
        if (call.strategyId == strategyId) storeSends.add(call);
      };
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
      world.settle(const Duration(seconds: 30));
      final queue = editor.container.read(strategyOpQueueProvider);
      expect(queue.attentionByEntityKey, hasLength(1));
      expect(editor.oldQueueHoldsWork, isTrue);
      expect(storeSends, isEmpty);

      editor.container
          .read(strategyOpQueueProvider.notifier)
          .discardRejected(queue.attentionByEntityKey.keys.toSet());
      world.settle(const Duration(seconds: 30));
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(storeSends, hasLength(1));
      editor.dispose();
    });
  });

  test(
      'an old change that lands while the store holds nothing for the strategy '
      'is what the store draws at the next store-owned open, and the store '
      'asks nothing', () {
    inWorld((world) {
      final element = world.firstElement();
      final editor = _Editor.over(
        world,
        outbox: [_oldOutboxRecord(element: element.publicId)],
      );
      editor.oldQueue.lands = () => world.teammateMoves(1);
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
      editor.oldQueue.accepts = true;
      world.settle(const Duration(seconds: 30));
      expect(editor.oldQueue.sent, contains(strategyId));
      expect(editor.oldQueueHoldsWork, isFalse);
      editor.close();

      expect(editor.open(), isTrue);
      expect(editor.owned?.strategyId, strategyId);
      world.settle(const Duration(seconds: 15));
      expect(world.firstElement().payload.data.toJson()['position'],
          {'dx': 601.0, 'dy': 551.0});
      expect(world.queueLength(), 0);
      expect(world.views(), isEmpty);
      editor.dispose();
    });
  });

  test(
      'a strategy change queued for the store-owned strategy through '
      'enqueueAll is refused and reported, and nothing is kept or sent', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.open();
      editor.container
          .read(strategyOpQueueProvider.notifier)
          .enqueueAll(strategyPublicId: strategyId, [
        const StrategyPatchOp(
          opId: 'rename-through-old-queue',
          payload: {'name': 'Renamed'},
          expectedStrategyRevision: 1,
        ),
      ]);
      world.settle();
      expect(_tripwireReports(), hasLength(1));
      expect(
        [
          for (final entry in appProviderContainer.read(inAppDebugProvider))
            if (entry.source?.startsWith('strategy_op_queue') ?? false)
              entry.message,
        ],
        hasLength(1),
      );
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(editor.oldQueue.sent, isEmpty);
      editor.dispose();
    }, addStrategy: false);
  });

  group(
      'a write the old queue took without asking about the store is refused '
      'and reported for the store-owned strategy, and nothing is kept or sent:',
      () {
    final writes = <String, Future<Object?> Function(StrategyOpQueueNotifier)>{
      'a map change': (queue) => queue.syncDesiredGenericOp(
            strategyPublicId: strategyId,
            entityKey: const EntitySyncKey.strategy(),
            desiredOp: const StrategyPatchOp(
              opId: 'map-through-old-queue',
              payload: {'mapData': 'bind'},
              expectedStrategyRevision: 1,
            ),
          ),
      'a change queued directly': (queue) => queue
          .enqueue(_oldOutboxRecord().pending.op)
          .then((_) => OutboxWrite.failed),
      'a page change queued directly': (queue) => queue
          .enqueuePageChange(const PagePatchOp(
            opId: 'rename-through-old-queue',
            pagePublicId: pageId,
            payload: {'name': 'Renamed'},
            expectedPageRevision: 1,
          ))
          .then((_) => OutboxWrite.failed),
      'a page copy': (queue) => queue
          .enqueuePageCopy(
            const PageAddOp(
              opId: 'copy-through-old-queue',
              pagePublicId: 'p-copy',
              payload: {'name': 'Copy'},
              sortIndex: 1,
              expectedStrategyRevision: 1,
            ),
            const [],
            strategyPublicId: strategyId,
          )
          .then((kept) => kept ? OutboxWrite.written : OutboxWrite.failed),
      'a waiting page add made a copy here': (queue) => queue
          .copyWaitingPageAddHere(pageId, const [],
              strategyPublicId: strategyId)
          .then((kept) => kept ? OutboxWrite.written : OutboxWrite.failed),
    };
    for (final MapEntry(key: write, value: make) in writes.entries) {
      test(write, () {
        inWorld((world) {
          final editor = _Editor.over(world);
          editor.open();
          Object? answer;
          make(editor.container.read(strategyOpQueueProvider.notifier))
              .then((value) => answer = value);
          world.settle();
          expect(answer, OutboxWrite.failed);
          expect(_tripwireReports(), hasLength(1));
          expect(editor.oldQueueHoldsWork, isFalse);
          expect(editor.oldQueue.sent, isEmpty);
          editor.dispose();
        }, addStrategy: false);
      });
    }
  });

  test(
      'a change queued for the store-owned strategy off the canvas is refused, '
      'reported, and answered as not kept', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.open();
      bool? kept;
      editor.container
          .read(strategyOpQueueProvider.notifier)
          .enqueueOffCanvas(
              strategyPublicId: strategyId, _oldOutboxRecord().pending.op)
          .then((value) => kept = value);
      world.settle();
      expect(kept, isFalse);
      expect(_tripwireReports(), hasLength(1));
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(editor.oldQueue.sent, isEmpty);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a viewer\'s open stays on today\'s path: the store never owns what '
      'the page list says this account can only view, and the chip is '
      'today\'s', () {
    inWorld((world) {
      world.server.roles[strategyId] = StoreReadRole.viewer;
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      expect(editor.container.read(lastKnownCloudRoleProvider), 'viewer');
      expect(editor.owned, isNull);
      expect(editor.saveState.storeOwned, isNull);
      world.settle(const Duration(seconds: 15));
      expect(world.sender.adopting(strategyId), isFalse);
      expect(
        editor.container.read(cloudSyncStatusProvider),
        CloudSyncStatus.synced,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a refused edit waiting in another strategy\'s old outbox keeps the '
      'chip on attention while a store-owned strategy that matches the '
      'server is open', () {
    inWorld((world) {
      final editor = _Editor.over(
        world,
        outbox: [
          _oldOutboxRecord(
            strategy: 'hand-2',
            status: DurableOutboxStatus.attention,
          ),
        ],
      );
      editor.open();
      world.settle(const Duration(seconds: 15));
      expect(editor.owned?.strategyId, strategyId);
      expect(
        editor.saveState.storeOwned?.storeAheadOfServer,
        isA<StoreMatchesServer>(),
      );
      expect(
        editor.container
            .read(strategyOpQueueProvider)
            .accountOutbox
            .needsAttention,
        isTrue,
      );
      expect(
        editor.container.read(cloudSyncStatusProvider),
        CloudSyncStatus.attention,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a store that stops and is opened again is rebound, not decided again: '
      'through the stop the strategy stays store-owned, keeps its drawing and '
      'starts no calls of its own; with the new store it is owned by that '
      'store and drawn from it, with no call to the server', () {
    final storage = MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.commitMove(7);
      world.settle();
      final drawn = editor.agentAt('a1');
      expect(drawn, isNotNull);

      final gap = editor.callsDuring(() {
        unawaited(world.store.close());
        unawaited(
          editor.container
              .read(remoteEditorSnapshotProvider.notifier)
              .refresh(),
        );
      });
      expect(gap.editor, isEmpty);
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.owned?.store, same(world.store));
      expect(editor.agentAt('a1'), drawn);
      expect(
        editor.container.read(remoteEditorSnapshotProvider).hasError,
        isFalse,
      );

      final next = World.open(
        world.async,
        storage: storage,
        server: world.server,
        clientId: 'client-2',
      );
      final rebound = editor.callsDuring(
        () => (editor.container.read(cloudSenderProvider.notifier) as _Running)
            .replace(next.sender),
      );
      expect(rebound.editor, isEmpty);
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.owned?.store, same(next.store));

      next.commitMove(9);
      world.settle();
      expect(editor.agentAt('a1'), isNot(drawn));
      editor.dispose();
    }, storage: storage, addStrategy: false);
  });

  test(
      'a draw whose strategy read is queued behind a save that ends in doubt '
      'keeps the last drawing: what a stopped store answers is not drawn', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.commitMove(7);
      world.settle();
      final drawn = editor.agentAt('a1');
      expect(drawn, isNotNull);
      final release = Completer<void>();
      world.lease
        ..holdCommits = release.future
        ..doubtNext = true;
      Saving<List<Committed>, CommitRefusal>? saved;
      world.store
          .commitAllAs(
            servedAccount,
            strategyId,
            [World.moveOf(world.firstElement(), 8, 'move-8')],
            seen: world.seenNow(),
          )
          .then((value) => saved = value);
      world.settle();
      unawaited(
        editor.container.read(remoteEditorSnapshotProvider.notifier).refresh(),
      );
      world.settle();
      release.complete();
      world.settle(const Duration(seconds: 30));

      expect(saved, isA<SaveInDoubt<List<Committed>, CommitRefusal>>());
      expect(world.store.isClosing, isTrue);
      expect(
        editor.container.read(remoteEditorSnapshotProvider).hasError,
        isFalse,
      );
      expect(editor.agentAt('a1'), drawn);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a demoted player whose page list has not said viewer yet reads that '
      'access is gone, and both the chip and the library banner turn to '
      'view only once the page list stores the role', () {
    inWorld((world) {
      final editor = _Editor.over(world, libraryReady: true);
      expect(editor.open(), isTrue);
      final words = lookupAppLocalizations(const Locale('en'));
      String chip() => switch (editor.container.read(storeSyncFaceProvider)) {
            HeldForYou(:final leading) => heldReasonWords(words, leading),
            final face => '$face',
          };
      String banner() => [
            for (final work in editor.container.read(storeAccountWorkProvider))
              if (work.ahead case final StoreNeedsUser held
                  when work.strategyId == strategyId)
                heldReasonWords(words, held.leading),
          ].join();

      world.demoteWithWorkHeld(roleRead: false);
      expect(chip(), 'you no longer have access');
      expect(banner(), 'you no longer have access');

      world.server.overrideRead = null;
      world.server.roles[strategyId] = StoreReadRole.viewer;
      world.connection = (world.connection ?? 1) + 1;
      world.settle(const Duration(minutes: 1));
      expect(chip(), 'you can only view this strategy now');
      expect(banner(), 'you can only view this strategy now');
      editor.dispose();
    });
  });

  group('a page nobody edits, whatever an older build left out of its rows',
      () {
    StrategyRowSet withRow(
      Map<String, dynamic>? payload, {
      bool settingsAbsent = false,
      CloudPayload? lineup,
    }) {
      final header = switch (pageListRead(
        pageList(serverRows(), more: [secondPage()]),
      )) {
        RowsRead(:final value) => value,
        RowsUnreadable(:final problem) => throw StateError(problem.toString()),
      };
      final rows = serverRows().withRows([
        ...header.pages,
        for (final settings in header.settings)
          if (settings.pagePublicId != pageId) settings,
      ]);
      final first = jsonOf(rows.elementsOn(pageId).first);
      return rows.withRows([
        if (settingsAbsent)
          ReadablePageSettings(pagePublicId: pageId, revision: 1),
        if (lineup != null)
          switch (LineupGroupRow.decode({
            'publicId': (lineup['data']! as Map)['id'],
            'strategyPublicId': strategyId,
            'pagePublicId': pageId,
            'payload': lineup,
            'sortIndex': 0,
            'revision': 1,
            'deleted': false,
          }, canRead: appCanRead.lineupGroup)) {
            Read(:final value) => value,
            CouldNotRead(:final problem) =>
              throw StateError(problem.toString()),
          },
        if (payload != null)
          elementFrom({
            ...first,
            'publicId': 'row',
            'elementType': payload['kind'],
            'sortIndex': 60,
            'createdAt': firstLife + 60,
            'payload': payload,
          }),
      ]);
    }

    List<String> sentWhenVisiting(StrategyRowSet rows, {FakeServer? server}) {
      final sent = <String>[];
      inWorld((world) {
        final from = world.server.calls.length;
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.settle(const Duration(seconds: 5));
        final session =
            editor.container.read(strategyPageSessionProvider.notifier);
        unawaited(session.flushCurrentPage(flushImmediately: true));
        world.settle(const Duration(seconds: 5));
        editor.switchTo('p2');
        world.show('p2');
        world.settle(const Duration(seconds: 5));
        editor.switchTo(pageId);
        world.settle(const Duration(seconds: 5));
        unawaited(session.handOverForSyncStatus(flushImmediately: true));
        world.settle(const Duration(seconds: 30));
        sent.addAll([
          for (final call in world.server.calls.skip(from))
            for (final op in call.ops) jsonEncode(op.toJson()),
        ]);
        if (sent.isEmpty) {
          expect(editor.container.read(storeSyncFaceProvider),
              const AllOnServer());
        }
        editor.dispose();
      }, server: server ?? (FakeServer()..rows[strategyId] = rows));
      return sent;
    }

    final elements = currentElementRows();

    test(
        'an edit of each older shape writes the op main writes for it, merge '
        'and expected revision included, and nothing else', () {
      final edits = <String, void Function(ProviderContainer)>{
        'text': (c) => c
            .read(textProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'image': (c) => c
            .read(placedImageProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'paranoia': (c) => c
            .read(abilityProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'circle': (c) => c
            .read(utilityProvider.notifier)
            .updatePosition(const Offset(300, 400), 'row'),
        'settings': (c) =>
            c.read(strategySettingsProvider.notifier).updateAgentSize(40),
      };
      for (final MapEntry(key: name, value: edit) in edits.entries) {
        inWorld((world) {
          final from = world.server.calls.length;
          final editor = _Editor.over(world, libraryReady: true);
          expect(editor.open(), isTrue);
          world.settle(const Duration(seconds: 5));
          edit(editor.container);
          world.settle(const Duration(seconds: 30));
          expect(
            [
              for (final call in world.server.calls.skip(from))
                for (final op in call.ops) storeOpShape(op.toJson()),
            ],
            [storeWritesOnMainForTheEdit[name]],
            reason: name,
          );
          editor.dispose();
        },
            server: FakeServer()
              ..rows[strategyId] = withRow(
                olderShapesToEdit[name],
                settingsAbsent: true,
              ));
      }
    });

    test(
        'two editors who open the same older page at revision 1 both send '
        'nothing', () {
      final rows = withRow(olderShapesToEdit['image'], settingsAbsent: true);
      final server = FakeServer()..rows[strategyId] = rows;
      expect(sentWhenVisiting(rows, server: server), isEmpty,
          reason: 'the first editor');
      expect(sentWhenVisiting(rows, server: server), isEmpty,
          reason: 'the second editor');
      expect(server.rows[strategyId]!.element('row')?.toJson(),
          rows.element('row')?.toJson());
      expect(server.rows[strategyId]!.settingsOf(pageId)?.toJson(),
          rows.settingsOf(pageId)?.toJson());
    });

    test(
        'a page added from one whose settings are absent is sent with the '
        'settings the canvas shows', () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.settle(const Duration(seconds: 5));
        final from = world.server.calls.length;
        unawaited(editor.strategies.addPage());
        world.settle(const Duration(seconds: 30));
        expect(
          [
            for (final call in world.server.calls.skip(from))
              for (final op in call.ops)
                if (op.toJson()
                    case {
                      'type': 'page.add',
                      'payload': final Map<String, Object?> payload
                    })
                  payload['settings'],
          ],
          [
            {
              'agentSize': 35.0,
              'abilitySize': 25.0,
              'useNeutralTeamColors': false
            },
          ],
        );
        editor.dispose();
      },
          server: FakeServer()
            ..rows[strategyId] = withRow(null, settingsAbsent: true));
    });

    test(
        'an agent made alive is still stored, and held for the player, when a '
        'newer build has meanwhile written a state this build reads as alive',
        () {
      final rows = serverRows();
      final a1 = jsonOf(rows.element('a1')!);
      Map<String, dynamic> withState(String state) {
        final payload = Map<String, dynamic>.from(a1['payload']! as Map);
        return {
          ...payload,
          'data': {...payload['data']! as Map<String, dynamic>, 'state': state},
        };
      }

      inWorld((world) {
        final from = world.server.calls.length;
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.settle(const Duration(seconds: 5));
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        editor.container.read(agentProvider.notifier).toggleAgentState('a1');
        world.server.teammate(
          strategyId,
          store.ElementPatchOp(
            opId: 'teammate-freezes-a1',
            elementPublicId: 'a1',
            expectedElementRevision: a1['revision']! as int,
            payload: switch (ElementPayload.decode(withState('frozen'))) {
              Read(:final value) => value,
              final other => throw StateError('$other'),
            },
          ),
        );
        editor.server.push(pageId);
        world.settle(const Duration(seconds: 5));
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(world.server.calls.skip(from), isEmpty,
            reason: 'the store holds it for the player: changed unseen');
        expect(
          [
            for (final entry in world.cloud().queue.entries)
              if (entry case store.PendingOp(:final op))
                if (op.toJson()
                    case {
                      'elementPublicId': 'a1',
                      'payload': {'data': {'state': final state}}
                    })
                  state,
          ],
          ['none'],
        );
        expect(world.views(), hasLength(1));
        editor.dispose();
      },
          server: FakeServer()
            ..rows[strategyId] = rows.withRows([
              elementFrom({...a1, 'payload': withState('dead')}),
            ]));
    });

    test(
        'renaming one lineup names only that lineup when a newer build has '
        'meanwhile added a field to another in the same group, and the field '
        'is still on the server after the rename', () {
      Map<String, dynamic> origin() =>
          (lineupGroupData('o')['origins']! as List).single
              as Map<String, dynamic>;
      Map<String, dynamic> landing(String id) => {
            ...(lineupGroupData(id)['landings']! as List).single
                as Map<String, dynamic>,
            'id': id,
          };
      Map<String, dynamic> link(String id, String landingId) => {
            ...(lineupGroupData('o')['links']! as List).single
                as Map<String, dynamic>,
            'id': id,
            'landingId': landingId,
          };
      final written = cloudLineupRows(lineUpGraphFromCloudRows([
        CloudLineupRow(
          publicId: 'link-a',
          payload: cloudLineupsPayload({
            'id': 'link-a',
            'origins': [origin()],
            'landings': [landing('land-a'), landing('land-b')],
            'links': [link('link-a', 'land-a'), link('link-b', 'land-b')],
          }),
        ),
      ]).graph)
          .rows
          .single
          .payload['data']! as Map<String, dynamic>;
      Map<String, dynamic> group({bool newer = false}) => {
            ...written,
            'links': [
              for (final link in written['links']! as List)
                {
                  ...link as Map<String, dynamic>,
                  if (newer && link['id'] == 'link-b') 'fromANewerBuild': 1,
                },
            ],
          };
      inWorld((world) {
        final from = world.server.calls.length;
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.settle(const Duration(seconds: 5));
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        final lineups = editor.container.read(lineUpProvider.notifier);
        lineups.updateLink(
            lineups.linkById('link-a')!.copyWith(name: 'Window smoke'));
        world.server.teammate(
          strategyId,
          store.LineupGroupPatchOp(
            opId: 'teammate-adds-a-field',
            lineupPublicId: 'link-a',
            expectedLineupRevision: 1,
            payload: LineupGroupPayload(
              payloadVersion: 1,
              data: group(newer: true),
            ),
          ),
        );
        editor.server.push(pageId);
        world.settle(const Duration(seconds: 5));
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(
          [
            for (final call in world.server.calls.skip(from))
              for (final op in call.ops)
                if (op.toJson()
                    case {
                      'type': 'lineup.patch',
                      'merge': {'fields': final fields}
                    })
                  fields,
          ],
          [
            ['links/link-a'],
          ],
        );
        expect(
          [
            for (final link in (jsonOf(world.server.rows[strategyId]!
                .lineupGroupsOn(pageId)
                .single)['payload']! as Map)['data']['links'] as List)
              (link as Map)['fromANewerBuild'],
          ],
          [null, 1],
        );
        editor.dispose();
      },
          server: FakeServer()
            ..rows[strategyId] =
                withRow(null, lineup: cloudLineupsPayload(group())));
    });

    test('the shapes named on #1057 send nothing', () {
      final lineup = cloudLineupRows(lineUpGraphFromCloudRows([
        CloudLineupRow(
          publicId: 'link-o1',
          payload: cloudLineupsPayload(lineupGroupData('o1')),
        ),
      ]).graph)
          .rows
          .single;
      final olderLineup = dropping(
        lineup.payload,
        droppable(lineup.payload, (payload) {
          try {
            lineUpGraphFromCloudRows(
                [CloudLineupRow(publicId: 'link-o1', payload: payload)]);
            return true;
          } on FormatException {
            return false;
          }
        }),
        null,
      );
      for (final (name, rows) in [
        ('absent settings', withRow(null, settingsAbsent: true)),
        (
          'a field from a newer build',
          withRow({
            ...elements['text']!,
            'data': {
              ...elements['text']!['data']! as Map<String, dynamic>,
              'fromANewerBuild': 7,
            },
          }),
        ),
        (
          'a lineup row with every key it can do without left out',
          withRow(null, lineup: olderLineup),
        ),
        ('text without sizeVersion', withRow(legacyTextRow())),
        ('image without sizeVersion', withRow(legacyImageRow())),
        (
          'Paranoia at payload version 1',
          withRow({...elements['paranoia']!, 'payloadVersion': 1}),
        ),
        (
          'custom circle at payload version 1',
          withRow({...elements['custom circle']!, 'payloadVersion': 1}),
        ),
      ]) {
        expect(sentWhenVisiting(rows), isEmpty, reason: name);
      }
    });

    test(
        'four hundred rows with keys left out, and half with a field from a '
        'newer build at any depth, at every released payload version, send '
        'nothing', () {
      final random = Random(1057);
      final kinds = [
        for (final MapEntry(:key, :value) in elements.entries)
          (key, value, droppable(value, elementReadsAs(value))),
      ];
      final sent = <String>[];
      for (var run = 0; run < 400; run++) {
        final (name, payload, keys) = kinds[run % kinds.length];
        final dropped = [
          for (final path in keys)
            if (random.nextBool()) path,
        ];
        final written = payload['payloadVersion']! as int;
        final version = 1 + random.nextInt(written);
        final newer = random.nextBool()
            ? withAFieldFromANewerBuild(
                dropping(payload, dropped, version), random)
            : null;
        final row = newer?.row ?? dropping(payload, dropped, version);
        if (sentWhenVisiting(withRow(row)).isNotEmpty) {
          sent.add('$name at version $version without '
              '${[for (final path in dropped) path.skip(1).join('.')]}'
              '${newer == null ? '' : ', a newer field at ${newer.at}'}');
        }
      }
      expect(sent, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 10)));
  });

  group('the map and theme of a store-owned strategy a viewer has open', () {
    StoreReadAnswered viewerList(World world) {
      world.server.roles[strategyId] = StoreReadRole.viewer;
      final list =
          world.server.answerNow(ReadCall(strategyId, null, servedAccount))
              as StoreReadAnswered;
      world.sender.liveOpened(strategyId, const ReadOfList());
      return list;
    }

    Object shown(_Editor editor) => (
          editor.container.read(mapProvider).currentMap,
          editor.container.read(strategyThemeProvider).profileId,
          editor.container
              .read(strategyThemeProvider)
              .overridePalette
              ?.toJson(),
        );

    List<store.StrategyPatchOp> pendingPatches(World world) => [
          for (final entry in world.cloud().queue.entries)
            if (entry case store.PendingOp(op: final store.StrategyPatchOp op))
              op,
        ];

    final setters = <String, void Function(StrategyProvider)>{
      'pick a map': (strategies) => strategies
        ..pickMap(MapValue.bind)
        ..setUnsaved(),
      'choose a theme profile': (strategies) =>
          strategies.setThemeProfileForCurrentStrategy(
            MapThemeProfilesProvider.immutableValorantProfileId,
          ),
      'set custom theme colors': (strategies) =>
          strategies.setThemeOverrideForCurrentStrategy(
            MapThemePalette(
              baseColorValue: 0xFF101010,
              detailColorValue: 0xFF202020,
              highlightColorValue: 0xFF303030,
            ),
          ),
    };

    for (final MapEntry(key: change, value: run) in setters.entries) {
      test(
          'a player made a viewer cannot $change: the screen stays, nothing '
          'is marked, and nothing reaches the store or the server', () {
        inWorld((world) {
          final editor = _Editor.over(world, libraryReady: true);
          expect(editor.open(), isTrue);
          final list = viewerList(world);
          world.sender
              .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
          world.settle(const Duration(seconds: 5));
          final before = shown(editor);
          final sent = world.server.calls.length;

          run(editor.strategies);
          world.settle(const Duration(seconds: 30));

          expect(shown(editor), before);
          expect(
            editor.container
                .read(storeOwnedProvider.notifier)
                .partMarks
                .anyMarked,
            isFalse,
          );
          expect(pendingPatches(world), isEmpty);
          expect(world.server.calls.length, sent);
          editor.dispose();
        });
      });
    }

    test(
        'a map picked as an editor and still waiting, then another tapped in '
        'the picker after the page list said viewer, holds the editor\'s map',
        () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.server.answerWith(
          strategyId,
          const StoreBatchRefusedWhole(BatchRefusal.editAccessRemoved,
              point: stampedWhenAnswered),
        );
        final list = viewerList(world);
        world.settle();
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        editor.strategies
          ..pickMap(MapValue.bind)
          ..setUnsaved();
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.async.flushMicrotasks();
        editor.strategies
          ..pickMap(MapValue.haven)
          ..setUnsaved();
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(
          [for (final op in pendingPatches(world)) op.mapData],
          [Maps.mapNames[MapValue.bind]],
        );
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(editor.container.read(mapProvider).currentMap, MapValue.bind);
        editor.dispose();
      });
    });
  });

  group('a demotion while the canvas hands over', () {
    StoreReadAnswered viewerList(World world) {
      world.server.roles[strategyId] = StoreReadRole.viewer;
      final list =
          world.server.answerNow(ReadCall(strategyId, null, servedAccount))
              as StoreReadAnswered;
      world.sender.liveOpened(strategyId, const ReadOfList());
      return list;
    }

    List<String> pending(World world) => [
          for (final entry in world.cloud().queue.entries)
            if (entry is store.PendingOp) entry.id,
        ];

    StrategyRowSet withOlderRows() {
      final rows = serverRows();
      final first = jsonOf(rows.elementsOn(pageId).first);
      ElementRow older(String id, int at, CloudPayload payload) => elementFrom({
            ...first,
            'publicId': id,
            'elementType': payload['kind'],
            'sortIndex': at,
            'createdAt': firstLife + at,
            'payload': {
              ...payload,
              'data': {...payload['data']! as Map<String, dynamic>, 'id': id},
            },
          });
      return rows.withRows([
        ReadablePageSettings(pagePublicId: pageId, revision: 1),
        for (final (at, MapEntry(:key, :value))
            in olderShapesToEdit.entries.indexed)
          older('$key-older', 60 + at, value),
      ]);
    }

    ({_Editor editor, List<StoreSyncFace?> faces}) moveAsTheRoleTurns(
      World world,
    ) {
      final editor = _Editor.over(world, libraryReady: true);
      expect(editor.open(), isTrue);
      world.server.answerWith(
        strategyId,
        const StoreBatchRefusedWhole(BatchRefusal.editAccessRemoved,
            point: stampedWhenAnswered),
      );
      final list = viewerList(world);
      world.settle();
      final busy = Completer<void>();
      unawaited(editor.container
          .read(storeOwnedProvider.notifier)
          .inTurn(() => busy.future));
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      world.sender
          .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
      world.async.flushMicrotasks();
      expect(
        editor.container
            .read(remoteEditorSnapshotProvider)
            .valueOrNull
            ?.header
            .role,
        'viewer',
      );
      final faces = <StoreSyncFace?>[];
      editor.container.listen(
        storeSyncFaceProvider,
        (_, next) => faces.add(next),
        fireImmediately: true,
      );
      busy.complete();
      world.settle(const Duration(seconds: 30));
      return (editor: editor, faces: faces);
    }

    test(
        'a move still on the canvas when the page list says viewer is stored '
        'and held with its siblings, and the chip says view only', () {
      inWorld((world) {
        final (:editor, :faces) = moveAsTheRoleTurns(world);

        expect(faces, [
          const SendingWork(0),
          const SendingWork(1),
          HeldForYou(const {HeldFor.viewOnly: 1}),
        ]);
        expect(pending(world), hasLength(1));
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
        expect(editor.agentAt('a1'), const Offset(300, 400));
        editor.dispose();
      });
    });

    test(
        'a side switch released after the page list says viewer changes '
        'nothing, and the held work is the move alone', () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.server.answerWith(
          strategyId,
          const StoreBatchRefusedWhole(BatchRefusal.editAccessRemoved,
              point: stampedWhenAnswered),
        );
        final list = viewerList(world);
        world.settle();
        final wasAttack = editor.container.read(mapProvider).isAttack;
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(300, 400), 'a1');
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.async.flushMicrotasks();
        unawaited(editor.strategies.switchSide(allPages: true));
        world.async.flushMicrotasks();
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(
          [
            for (final entry in world.cloud().queue.entries)
              if (entry is store.PendingOp)
                switch (entry.work.op) {
                  final store.ElementPatchOp op => op.elementPublicId,
                  final op => op.runtimeType,
                },
          ],
          ['a1'],
        );
        expect(editor.container.read(mapProvider).isAttack, wasAttack);
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        editor.dispose();
      });
    });

    test(
        'a text draft typed before the page list says viewer, and a keystroke '
        'after it, stay out of the held work, which is the move alone', () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        world.server.answerWith(
          strategyId,
          const StoreBatchRefusedWhole(BatchRefusal.editAccessRemoved,
              point: stampedWhenAnswered),
        );
        final list = viewerList(world);
        world.settle();
        final drafts = editor.container.read(textDraftProvider.notifier);
        drafts.setDraft('text-older', 'typed while they could edit');
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(300, 400), 'a1');
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.async.flushMicrotasks();
        drafts.setDraft('text-older', 'typed after the list said viewer');
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(
          [
            for (final entry in world.cloud().queue.entries)
              if (entry is store.PendingOp)
                switch (entry.work.op) {
                  final store.ElementPatchOp op => op.elementPublicId,
                  final op => op.runtimeType,
                },
          ],
          ['a1'],
        );
        expect(standingOf(world.cloud().queue), Standing.editAccessLost);
        editor.dispose();
      }, server: FakeServer()..rows[strategyId] = withOlderRows());
    });

    test(
        'a change to a text the store refuses, handed over after the page list '
        'says viewer with a draft on that text, stays while the draft holds '
        'it and goes back to the stored row once the draft is let go', () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        final texts = editor.container.read(textProvider.notifier);
        texts.addText(PlacedText(
          id: 'a',
          position: const Offset(50, 60),
          sizeVersion: PlacedText.currentSizeVersion,
        ));
        world.settle(const Duration(seconds: 30));
        String shownText() => editor.container
            .read(textProvider)
            .singleWhere((text) => text.id == 'a')
            .text;
        final stored = shownText();
        final list = viewerList(world);
        world.settle();
        final busy = Completer<void>();
        unawaited(editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => busy.future));
        texts.commitText('a', 'x' * (950 * 1024));
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.async.flushMicrotasks();
        editor.container
            .read(textDraftProvider.notifier)
            .setDraft('a', 'typed after the list said viewer');
        busy.complete();
        world.settle(const Duration(seconds: 30));
        expect(shownText().length, 950 * 1024,
            reason: 'an open draft holds its text');
        editor.container.read(textDraftProvider.notifier).commitDraft('a');
        final session =
            editor.container.read(strategyPageSessionProvider.notifier);
        unawaited(session.handOverForSyncStatus(flushImmediately: true));
        world.settle(const Duration(seconds: 30));

        expect(shownText(), stored);
        expect(pending(world), isEmpty);
        editor.dispose();
      });
    });

    test('on a page with rows an older build wrote, only the move is held', () {
      inWorld((world) {
        final (:editor, :faces) = moveAsTheRoleTurns(world);

        expect(faces.last, HeldForYou(const {HeldFor.viewOnly: 1}));
        expect(pending(world), hasLength(1));
        editor.dispose();
      }, server: FakeServer()..rows[strategyId] = withOlderRows());
    });

    test(
        'a player made a viewer who edits nothing hands nothing to the store, '
        'with rows an older build wrote on the page', () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        final list = viewerList(world);
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.settle(const Duration(seconds: 5));
        final sent = world.server.calls.length;

        final session =
            editor.container.read(strategyPageSessionProvider.notifier);
        unawaited(session.flushCurrentPage(flushImmediately: true));
        unawaited(session.handOverForSyncStatus(flushImmediately: true));
        world.settle(const Duration(seconds: 30));

        expect(world.server.calls.length, sent);
        expect(pending(world), isEmpty);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
        expect(
            editor.container.read(storeSyncFaceProvider), const AllOnServer());
        expect(editor.container.read(lastKnownCloudRoleProvider), 'viewer');
        editor.dispose();
      }, server: FakeServer()..rows[strategyId] = withOlderRows());
    });

    test(
        'the state the role check exists for: a viewer\'s canvas that differs '
        'from the store with nothing the player changed hands nothing over',
        () {
      inWorld((world) {
        final editor = _Editor.over(world, libraryReady: true);
        expect(editor.open(), isTrue);
        final list = viewerList(world);
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        world.settle(const Duration(seconds: 5));
        final sent = world.server.calls.length;

        final agents = editor.container.read(agentProvider.notifier);
        agents.fromHive([
          for (final agent in editor.container.read(agentProvider))
            agent.id == 'a1'
                ? AgentProvider.fromJson(jsonEncode([
                    {
                      ...agent.toJson(),
                      'position': {'dx': 300.0, 'dy': 400.0},
                    },
                  ])).single
                : agent,
        ]);
        expect(editor.agentAt('a1'), const Offset(300, 400));
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);

        final session =
            editor.container.read(strategyPageSessionProvider.notifier);
        unawaited(session.flushCurrentPage(flushImmediately: true));
        unawaited(session.handOverForSyncStatus(flushImmediately: true));
        world.settle(const Duration(seconds: 30));

        expect(pending(world), isEmpty);
        expect(world.server.calls.length, sent);
        editor.dispose();
      });
    });
  });

  group('the canvas of a store-owned strategy is the store\'s', () {
    test(
        'it draws the store\'s page, work only the store holds included, '
        'and the transport sees an open as four calls, a later open as four '
        'and a switch to a page as one watch', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        late bool opened;
        final first = editor.callsDuring(() => opened = editor.open());
        expect(opened, isTrue);
        final before = editor.agentAt('a1');
        expect(before, isNotNull);
        world.connection = null;
        world.commitMove(7);
        world.settle();
        expect(editor.agentAt('a1'), isNot(before));
        world.connection = 1;
        world.settle(const Duration(seconds: 30));
        editor.close();
        final later = editor.callsDuring(editor.open);
        final switched = editor.callsDuring(() => editor.switchTo('p2'));
        printOnFailure('first open: $first\nlater open: $later\n'
            'page switch: $switched');
        const open = [
          'query strategy:getPageList',
          'query page:getSnapshot',
          'subscribeStamped strategy:getPageList',
          'subscribeStamped page:getSnapshot',
        ];
        expect(first.editor, open);
        expect(first.sender, ['read list']);
        expect(later.editor, open);
        expect(later.sender, isEmpty);
        expect(switched.editor, ['subscribeStamped page:getSnapshot']);
        expect(switched.sender, isEmpty);
        expect(editor.shownPage, 'p2');
        expect(editor.notRead, isNull);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'an open whose first read of the store finds nothing ends as soon as '
        'the store takes the strategy up, not at the bound', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        world.connection = null;
        world.openInEditor(strategyId);
        bool? opened;
        editor.strategies
            .openCloudStrategy(strategyId)
            .then((value) => opened = value);
        world.settle(const Duration(seconds: 2));
        expect(opened, isNull);
        expect(world.holds(), isFalse);
        world.connection = 1;
        world.settle(const Duration(seconds: 2));
        expect(world.holds(), isTrue);
        expect(opened, isTrue);
        expect(editor.agents, contains('a1'));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'when the reader loses access to the store-owned strategy open, the '
        'editor reaches the access-lost state the dialog shows', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        editor.open();
        expect(
          editor.container.read(strategyAccessLostProvider),
          isFalse,
        );
        editor.server.refuseEverything('FORBIDDEN');
        world.settle(const Duration(seconds: 5));
        expect(
          editor.container.read(remoteEditorSnapshotProvider).error,
          isA<StrategyAccessLost>(),
        );
        expect(editor.container.read(strategyAccessLostProvider), isTrue);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page the store has not read is shown empty under the loading face, '
        'never with the page left\'s items, until its content arrives', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        editor.open();
        expect(editor.agents, contains('a1'));
        editor.server.silent.add('p2');
        editor.switchTo('p2');
        expect(editor.shownPage, 'p2');
        expect(editor.agents, isEmpty);
        expect(
          editor.notRead,
          const StorePageNotRead('p2', needsConnection: false),
        );
        editor.server.silent.clear();
        editor.server.push('p2');
        world.settle(const Duration(seconds: 5));
        expect(editor.shownPage, 'p2');
        expect(editor.notRead, isNull);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'when a teammate deletes the page shown, the page the canvas moves to '
        'is shown under the loading face until it is read, never with the '
        'deleted page\'s items', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        editor.open();
        expect(editor.agents, contains('a1'));
        editor.server.silent.add('p2');
        world.teammateDeletesPage(pageId);
        editor.server.push(theList);
        world.settle(const Duration(seconds: 5));
        expect(editor.shownPage, 'p2');
        expect(editor.agents, isEmpty);
        expect(editor.notRead?.pagePublicId, 'p2');
        editor.server.silent.clear();
        editor.server.push('p2');
        world.settle(const Duration(seconds: 5));
        expect(editor.notRead, isNull);
        editor.dispose();
      }, addStrategy: false);
    });
  });

  group('which path a cloud strategy opens on', () {
    test(
        'an old outbox record for it keeps today\'s path, and the store\'s '
        'sender neither takes it up nor calls for it', () {
      inWorld((world) {
        final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        expect(editor.saveState.storeOwned, isNull);
        expect(editor.container.read(isViewOnlyStrategyProvider), isTrue);
        world.settle(const Duration(minutes: 2));
        expect(world.sender.adopting(strategyId), isFalse);
        expect(world.holds(), isFalse);
        expect(editor.senderCalls, isEmpty);
        expect(editor.oldQueue.sent, contains(strategyId));
        editor.dispose();
      }, addStrategy: false);
    });

    test('once that record drains, the next open is store-owned', () {
      inWorld((world) {
        final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
        editor.open();
        expect(editor.owned, isNull);
        editor.oldQueue.accepts = true;
        world.settle(const Duration(minutes: 2));
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.close();
        editor.open();
        expect(editor.owned?.strategyId, strategyId);
        expect(world.holds(), isTrue);
        editor.dispose();
      }, addStrategy: false);
    });

    test('a record stuck for the user keeps today\'s path', () {
      inWorld((world) {
        final editor = _Editor.over(
          world,
          outbox: [_oldOutboxRecord(status: DurableOutboxStatus.attention)],
        );
        editor.oldQueue.accepts = true;
        editor.open();
        world.settle(const Duration(minutes: 2));
        expect(editor.owned, isNull);
        editor.close();
        editor.open();
        expect(editor.owned, isNull);
        expect(world.sender.adopting(strategyId), isFalse);
        expect(editor.senderCalls, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a record paused at its last attempt keeps today\'s path and is not '
        'sent by itself; the old Retry sends it, and the next open is the '
        'store\'s', () {
      inWorld((world) {
        final editor = _Editor.over(
          world,
          outbox: [
            _oldOutboxRecord(status: DurableOutboxStatus.paused, attempts: 8),
          ],
        );
        editor.oldQueue.accepts = true;
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        world.settle(const Duration(minutes: 2));
        expect(editor.oldQueueHoldsWork, isTrue);
        expect(editor.oldQueue.sent, isEmpty);
        expect(
          editor.container.read(strategyOpQueueProvider).pausedByEntityKey,
          hasLength(1),
        );

        final queue = editor.container.read(strategyOpQueueProvider.notifier);
        unawaited(queue
            .retryPaused(flushImmediately: false)
            .then((_) => queue.flushNow()));
        world.settle(const Duration(seconds: 30));
        expect(editor.oldQueue.sent, contains(strategyId));
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.close();
        editor.open();
        expect(editor.owned?.strategyId, strategyId);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'an old write still being saved when the strategy opens again keeps '
        'it on the old path: the open waits for the write', () {
      inWorld((world) {
        final outbox = _GatedOutbox();
        final editor = _Editor.over(
          world,
          outbox: [_oldOutboxRecord(element: 'b1')],
          outboxStore: outbox,
          oldPathTakesEdits: true,
        );
        editor.oldQueue.accepts = true;
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        world.settle(const Duration(seconds: 30));
        expect(editor.oldQueueHoldsWork, isFalse);

        outbox.gate = Completer<void>();
        bool? kept;
        editor.container
            .read(strategyOpQueueProvider.notifier)
            .enqueueOffCanvas(
                strategyPublicId: strategyId,
                _oldOutboxRecord(element: 'c1').pending.op)
            .then((value) => kept = value);
        world.async.flushMicrotasks();
        expect(kept, isNull);
        editor.close();
        world.openInEditor(strategyId);
        bool? opened;
        editor.strategies
            .openCloudStrategy(strategyId)
            .then((value) => opened = value);
        world.settle(const Duration(seconds: 2));
        expect(kept, isNull);
        expect(editor.owned, isNull);

        outbox.gate!.complete();
        world.settle(const Duration(seconds: 2));
        expect(kept, isTrue);
        expect(opened, isTrue);
        expect(editor.owned, isNull);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'an old write held when the strategy opens: the open waits for it '
        'before it moves the old queue, '
        'where the store can own the editor', () {
      inWorld((world) {
        final outbox = _GatedOutbox();
        final editor = _Editor.over(
          world,
          outboxStore: outbox,
          oldPathTakesEdits: true,
        );
        final queue = editor.container.read(strategyOpQueueProvider.notifier);
        queue.setActiveStrategy(strategyId, accountId: servedAccount.subject);
        outbox.gate = Completer<void>();
        bool? kept;
        queue
            .enqueueOffCanvas(
                strategyPublicId: strategyId,
                _oldOutboxRecord(element: 'c1').pending.op)
            .then((value) => kept = value);
        world.async.flushMicrotasks();

        world.openInEditor(strategyId);
        unawaited(editor.strategies.openCloudStrategy(strategyId));
        world.settle(const Duration(seconds: 2));
        bool watching() => editor.server.calls
            .any((call) => call.startsWith('subscribeStamped'));
        expect(kept, isNull);
        expect(watching(), isFalse);

        outbox.gate!.complete();
        world.settle(const Duration(seconds: 2));
        expect(kept, isTrue);
        expect(editor.owned, isNull);
        expect(watching(), isTrue);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'an old write for the strategy, taken after the open moved the queue '
        'to it and before the open decides, is waited for and keeps the '
        'strategy on the old path', () {
      inWorld((world) {
        final outbox = _GatedOutbox();
        final editor = _Editor.over(
          world,
          outboxStore: outbox,
          oldPathTakesEdits: true,
        );
        final queue = editor.container.read(strategyOpQueueProvider.notifier);
        final read = Completer<void>();
        editor.server.readsHeld = read;
        world.openInEditor(strategyId);
        unawaited(editor.strategies.openCloudStrategy(strategyId));
        world.settle(const Duration(seconds: 2));
        expect(queue.state.strategyPublicId, strategyId);

        final held = Completer<void>();
        outbox.gate = held;
        bool? kept;
        queue
            .enqueueOffCanvas(
                strategyPublicId: strategyId,
                _oldOutboxRecord(element: 'c1').pending.op)
            .then((value) => kept = value);
        read.complete();
        world.settle(const Duration(seconds: 2));
        expect(kept, isNull);
        expect(editor.owned, isNull);

        held.complete();
        world.settle(const Duration(seconds: 2));
        expect(kept, isTrue);
        expect(editor.owned, isNull);
        expect(editor.oldQueueHoldsWork, isTrue);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'the sender\'s steps read no providers: one that runs while the '
        'editor\'s open state is stale at an open, and the ones after the '
        'editor\'s container is gone, all go on', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.close();
        world.commitMove(1);

        world.sender.wake();
        world.openInEditor(strategyId);
        unawaited(editor.strategies.openCloudStrategy(strategyId));
        world.settle(const Duration(seconds: 15));

        expect(editor.owned?.strategyId, strategyId);
        expect(world.queueLength(), 0);
        expect(world.sender.busy, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'once the old-outbox work is disposed, no change in the old queue '
        'reaches its listeners', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        var told = 0;
        editor.container.read(oldOutboxWorkProvider).changes(() => told++);
        final queue = editor.container.read(strategyOpQueueProvider.notifier);
        queue.setActiveStrategy(otherStrategy,
            accountId: servedAccount.subject);
        unawaited(queue.enqueueOffCanvas(
          strategyPublicId: otherStrategy,
          _oldOutboxRecord(strategy: otherStrategy, element: 'b1').pending.op,
        ));
        world.settle(const Duration(seconds: 2));
        expect(told, greaterThan(0));

        editor.container.invalidate(oldOutboxWorkProvider);
        final before = told;
        unawaited(queue.enqueueOffCanvas(
          strategyPublicId: otherStrategy,
          _oldOutboxRecord(strategy: otherStrategy, element: 'b2').pending.op,
        ));
        world.settle(const Duration(seconds: 2));
        expect(told, before);
        editor.dispose();
      }, addStrategy: false);
    });
  });

  test(
      'under own the app\'s sender takes up the strategy the store owns, and '
      'not one the editor opens on today\'s path', () {
    inWorld((world) {
      world.sender.dispose();
      final open = StateProvider<String?>((ref) => null);
      final owner = StateProvider<StoreOwned?>((ref) => null);
      final container = ProviderContainer(overrides: [
        storeBatchSendProvider.overrideWithValue(world.server.send),
        convexSignInsProvider.overrideWithValue(const Stream.empty()),
        storeReadsProvider.overrideWithValue(world.server.reads),
        storeGenerationProvider.overrideWithValue(world.server.generation),
        senderEditorProvider.overrideWithValue(open),
        senderSignInWatchProvider
            .overrideWithValue(Provider<Object?>((ref) => null)),
        senderConnectionProvider.overrideWithValue(() => 1),
        convexConnectionSnapshotProvider.overrideWith((ref) => true),
        authChangesProvider.overrideWithValue(
          () => (changes: 1, authenticated: true, subject: 'account-a'),
        ),
        cloudSenderClockProvider.overrideWithValue(
          () => start.add(world.async.elapsed),
        ),
        storeOwnedProvider.overrideWith(() => _Owned(owner)),
        oldOutboxWorkProvider.overrideWithValue(
          OldOutboxWork(holds: (_, __) => false, changes: (_) => () {}),
        ),
      ]);
      final sender = container
          .read(cloudSenderProvider.notifier)
          .begin(world.store, build: 'test-build');
      container.read(open.notifier).state = strategyId;
      world.settle();
      expect(sender.adopting(strategyId), isFalse);
      expect(world.server.readCalls, isEmpty);

      container.read(owner.notifier).state =
          StoreOwned(strategyId, world.store, servedAccount);
      container.read(open.notifier).state = null;
      container.read(open.notifier).state = strategyId;
      world.settle(const Duration(seconds: 15));
      expect(world.holds(), isTrue);
      container.dispose();
      world.settle();
    }, addStrategy: false);
  });

  test(
      'the app\'s sender asks the old queue through the app\'s own wiring: '
      'it sends nothing for a strategy the old queue holds work for, and sends '
      'once the old queue says it is empty', () {
    inWorld((world) {
      world.sender.dispose();
      final open = StateProvider<String?>((ref) => null);
      final owner = StateProvider<StoreOwned?>((ref) => null);
      final container = ProviderContainer(overrides: [
        storeBatchSendProvider.overrideWithValue(world.server.send),
        convexSignInsProvider.overrideWithValue(const Stream.empty()),
        storeReadsProvider.overrideWithValue(world.server.reads),
        storeGenerationProvider.overrideWithValue(world.server.generation),
        senderEditorProvider.overrideWithValue(open),
        senderSignInWatchProvider
            .overrideWithValue(Provider<Object?>((ref) => null)),
        senderConnectionProvider.overrideWithValue(() => 1),
        convexConnectionSnapshotProvider.overrideWith((ref) => true),
        authChangesProvider.overrideWithValue(
          () => (changes: 1, authenticated: true, subject: 'account-a'),
        ),
        cloudSenderClockProvider.overrideWithValue(
          () => start.add(world.async.elapsed),
        ),
        storeOwnedProvider.overrideWith(() => _Owned(owner)),
        strategyOpQueueProvider.overrideWith(_HoldingOldQueue.new),
      ]);
      container
          .read(cloudSenderProvider.notifier)
          .begin(world.store, build: 'test-build');
      container.read(owner.notifier).state =
          StoreOwned(strategyId, world.store, servedAccount);
      container.read(open.notifier).state = strategyId;
      world.settle(const Duration(seconds: 15));
      final sends = world.server.calls.length;
      world.commitMove(1);
      world.settle(const Duration(seconds: 15));
      expect(world.server.calls.skip(sends), isEmpty);

      (container.read(strategyOpQueueProvider.notifier) as _HoldingOldQueue)
          .drained();
      world.settle(const Duration(seconds: 15));
      expect(
        [for (final call in world.server.calls.skip(sends)) call.opIds],
        [
          ['move-1'],
        ],
      );
      container.dispose();
      world.settle();
    });
  });
  group('what decide answers for an open the store does not own', () {
    void expectViewOnly(_Editor editor, NotOwnedReason reason) {
      final capabilities =
          editor.container.read(currentStrategyCapabilitiesProvider);
      expect(capabilities.canEditPages, isFalse);
      expect(capabilities.canAddPage, isFalse);
      expect(capabilities.canRenameStrategy, isFalse);
      expect(editor.container.read(isViewOnlyStrategyProvider), isTrue);
      expect(editor.container.read(viewOnlyBecauseProvider), reason);
      expect(editor.owned, isNull);
      expect(
        editGateOf(
          editor.container,
          strategyId: strategyId,
          allows: (can) => can.canEditPages,
        ),
        isA<EditRefusedViewOnly>(),
      );
    }

    test(
        'work in the old outbox for it: view only while it drains, and the '
        'old queue takes no new edit for it', () {
      inWorld((world) {
        final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
        expect(editor.open(), isTrue);
        expectViewOnly(editor, NotOwnedReason.draining);
        world.settle(const Duration(seconds: 15));
        expect(world.sender.adopting(strategyId), isFalse);
        expect(editor.senderCalls, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test('no sender yet: view only until the store is ready', () {
      inWorld((world) {
        final editor = _Editor.over(world, senderReady: false);
        expect(editor.open(), isTrue);
        expectViewOnly(editor, NotOwnedReason.storeNotReady);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'offline, a strategy the store never kept: view only, not on this '
        'device', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        final ownership = editor.container.read(storeOwnedProvider.notifier);
        RoleHeard? heard;
        ownership.savedRoleOf(strategyId).then((value) => heard = value);
        world.settle();
        expect(heard, isA<NotKeptHere>());

        expect(editor.open(), isTrue);
        expect(
            ownership.decide(strategyId, heard: heard!), isA<NotStoreOwned>());
        expectViewOnly(editor, NotOwnedReason.notOnThisDevice);
        editor.dispose();
      }, addStrategy: false);
    });

    test('a signed-in editor reading through a share link: view only', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        editor.container.read(shareLinkViewProvider.notifier).state =
            (strategyPublicId: strategyId, token: 'link-token');
        expect(editor.open(), isTrue);
        expectViewOnly(editor, NotOwnedReason.linkView);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a viewer cannot edit: read only through the role, as before, with '
        'no reason of its own on screen', () {
      inWorld((world) {
        world.server.roles[strategyId] = StoreReadRole.viewer;
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        expect(
          editor.container.read(storeNotOwnedProvider)?.reason,
          NotOwnedReason.cannotEdit,
        );
        expect(editor.container.read(viewOnlyBecauseProvider), isNull);
        expect(editor.container.read(isViewOnlyStrategyProvider), isTrue);
        expect(
          editor.container
              .read(currentStrategyCapabilitiesProvider)
              .canEditPages,
          isFalse,
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test('an editor\'s role kept by the store is owned', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final ownership = editor.container.read(storeOwnedProvider.notifier);
        RoleHeard? heard;
        ownership.savedRoleOf(strategyId).then((value) => heard = value);
        world.settle();
        expect(heard, isA<RoleOf>());
        expect(ownership.decide(strategyId, heard: heard!), isA<StoreOwned>());
        expect(editor.container.read(viewOnlyBecauseProvider), isNull);
        expect(editor.container.read(storeNotOwnedProvider), isNull);
        editor.dispose();
      }, addStrategy: false);
    });
  });

  group('an open the store could not own is handed to it without a reopen', () {
    void expectHandedOver(_Editor editor, World world, int opens) {
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.container.read(storeOwnedOpenProvider), isTrue);
      expect(world.holds(), isTrue);
      expect(editor.saveState.storeOwned, isNotNull);
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canEditPages,
        isTrue,
      );
      expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
      expect(editor.container.read(viewOnlyBecauseProvider), isNull);
      expect(editor.container.read(openCountProvider), opens);
      expect(editor.agents, isNotEmpty);
    }

    test('once the old outbox has sent its last work for it', () {
      inWorld((world) {
        final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        final opens = editor.container.read(openCountProvider);

        editor.oldQueue.accepts = true;
        world.settle(const Duration(minutes: 2));
        expect(editor.oldQueue.sent, contains(strategyId));
        expect(editor.oldQueueHoldsWork, isFalse);
        expectHandedOver(editor, world, opens);
        editor.dispose();
      }, addStrategy: false);
    });

    test('once the store\'s sender starts', () {
      inWorld((world) {
        final editor = _Editor.over(world, senderReady: false);
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        final opens = editor.container.read(openCountProvider);

        (editor.container.read(cloudSenderProvider.notifier) as _Running)
            .replace(world.sender);
        world.settle(const Duration(seconds: 15));
        expectHandedOver(editor, world, opens);
        editor.dispose();
      }, addStrategy: false);
    });

    test('a drain that ends after the strategy was closed hands nothing over',
        () {
      inWorld((world) {
        final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
        expect(editor.open(), isTrue);
        editor.close();
        editor.oldQueue.accepts = true;
        editor.container
            .read(strategyOpQueueProvider.notifier)
            .retryCurrentAccount();
        world.settle(const Duration(minutes: 2));
        expect(editor.oldQueueHoldsWork, isFalse);
        expect(editor.owned, isNull);
        expect(world.sender.adopting(strategyId), isFalse);
        editor.dispose();
      }, addStrategy: false);
    });
  });
}
