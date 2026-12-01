import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/store_reads.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_store_open.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/providers/agent_provider.dart';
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
        Committed,
        LibraryStore,
        LiveElement,
        MemoryStorage,
        NeedsUser,
        Released,
        SaveInDoubt,
        Saving,
        StorageExisted;
import 'package:icarus_library/icarus_library.dart' as store
    show ElementAddOp, ElementPatchOp;
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../opens_now_support.dart';
import 'cloud_sender_live_test.dart' show LivePageServer, stampOf, theList;
import 'sender_world.dart';
import 'server_fixtures.dart'
    show pageId, secondPage, servedAccount, strategyId;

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

  @override
  Future<ConvexValue> query(String name, ConvexObject args) async {
    calls.add('query $name');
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

  final CloudSender sender;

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
    CloudStoreSwitch cloud = const CloudStoreSend(ownsEditor: true),
    bool libraryReady = false,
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
      libraryStoreSwitchProvider.overrideWithValue(const StoreSwitchStore()),
      cloudStoreSwitchProvider.overrideWithValue(cloud),
      convexStrategyRepositoryProvider.overrideWithValue(oldQueue),
      storeRepositoryProvider.overrideWithValue(
        ConvexStrategyRepository.stamped(server),
      ),
      durableStrategyOutboxStoreProvider.overrideWithValue(store),
      authProvider.overrideWith(_SignedIn.new),
      cloudSenderProvider.overrideWith(() => _Running(world.sender)),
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
      expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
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
          .syncDesiredOpsForPage(pageId: pageId, desiredOpsByEntityKey: {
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
      'held; the player\'s next edit there goes out through the old sender',
      () {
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
      editor.container
          .read(strategyOpQueueProvider.notifier)
          .enqueueOffCanvas(_oldOutboxRecord(element: 'c1').pending.op);
      world.settle(const Duration(seconds: 30));
      expect(editor.oldQueue.sent.length, greaterThan(oldSends));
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
      editor.oldQueue.accepts = true;
      expect(editor.open(), isTrue);
      expect(editor.owned, isNull);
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
      editor.container.read(strategyOpQueueProvider.notifier).enqueueAll([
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

  test(
      'a change queued for the store-owned strategy off the canvas is refused, '
      'reported, and answered as not kept', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.open();
      bool? kept;
      editor.container
          .read(strategyOpQueueProvider.notifier)
          .enqueueOffCanvas(_oldOutboxRecord().pending.op)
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
        expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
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
            .enqueueOffCanvas(_oldOutboxRecord(element: 'c1').pending.op)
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

    for (final cloud in [
      const CloudStoreSend(),
      const CloudStoreSend(ownsEditor: true),
    ]) {
      test(
          'an old write held when the strategy opens: the open '
          '${cloud.ownsEditor ? 'waits for it before deciding' : 'does not wait, where the store cannot own an editor'}',
          () {
        inWorld((world) {
          final outbox = _GatedOutbox();
          final editor = _Editor.over(world, cloud: cloud, outboxStore: outbox);
          final queue = editor.container.read(strategyOpQueueProvider.notifier);
          queue.setActiveStrategy(strategyId, accountId: servedAccount.subject);
          outbox.gate = Completer<void>();
          bool? kept;
          queue
              .enqueueOffCanvas(_oldOutboxRecord(element: 'c1').pending.op)
              .then((value) => kept = value);
          world.async.flushMicrotasks();

          world.openInEditor(strategyId);
          unawaited(editor.strategies.openCloudStrategy(strategyId));
          world.settle(const Duration(seconds: 2));
          bool watching() => editor.server.calls
              .any((call) => call.startsWith('subscribeStamped'));
          expect(kept, isNull);
          expect(watching(), !cloud.ownsEditor);

          outbox.gate!.complete();
          world.settle(const Duration(seconds: 2));
          expect(kept, isTrue);
          expect(editor.owned, isNull);
          expect(watching(), isTrue);
          editor.dispose();
        }, addStrategy: false);
      });
    }

    test(
        'an old write that starts while the open is already waiting is waited '
        'for too, and keeps the strategy on the old path', () {
      inWorld((world) {
        final outbox = _GatedOutbox();
        final editor = _Editor.over(world, outboxStore: outbox);
        final queue = editor.container.read(strategyOpQueueProvider.notifier);
        final first = Completer<void>();
        outbox.gate = first;
        queue.setActiveStrategy('hand-2', accountId: servedAccount.subject);
        unawaited(queue.enqueueOffCanvas(
          _oldOutboxRecord(strategy: 'hand-2', element: 'b1').pending.op,
        ));
        world.async.flushMicrotasks();

        world.openInEditor(strategyId);
        unawaited(editor.strategies.openCloudStrategy(strategyId));
        world.settle(const Duration(seconds: 2));
        expect(editor.owned, isNull);

        bool? kept;
        queue
            .enqueueOffCanvas(_oldOutboxRecord(element: 'c1').pending.op)
            .then((value) => kept = value);
        final second = Completer<void>();
        outbox.gate = second;
        first.complete();
        world.settle(const Duration(seconds: 2));
        expect(kept, isNull);
        expect(editor.owned, isNull);

        second.complete();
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
          _oldOutboxRecord(strategy: otherStrategy, element: 'b1').pending.op,
        ));
        world.settle(const Duration(seconds: 2));
        expect(told, greaterThan(0));

        editor.container.invalidate(oldOutboxWorkProvider);
        final before = told;
        unawaited(queue.enqueueOffCanvas(
          _oldOutboxRecord(strategy: otherStrategy, element: 'b2').pending.op,
        ));
        world.settle(const Duration(seconds: 2));
        expect(told, before);
        editor.dispose();
      }, addStrategy: false);
    });

    test('under send the store never owns it', () {
      inWorld((world) {
        final editor = _Editor.over(world, cloud: const CloudStoreSend());
        editor.open();
        expect(editor.owned, isNull);
        expect(editor.saveState.storeOwned, isNull);
        expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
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
        cloudStoreSwitchProvider
            .overrideWithValue(const CloudStoreSend(ownsEditor: true)),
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
        cloudStoreSwitchProvider
            .overrideWithValue(const CloudStoreSend(ownsEditor: true)),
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
}
