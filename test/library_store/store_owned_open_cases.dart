import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_library_copy.dart';
import 'package:icarus/collab/cloud_lineup_rows.dart';
import 'package:icarus/collab/cloud_strategy_copy_box.dart';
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
import 'package:icarus/library_store/old_work_move.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/caption_lookup.dart';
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
import 'package:icarus/providers/collab/cloud_media_cache_provider.dart';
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
import 'package:icarus/strategy/open_seen.dart' show Changed;
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_sync_face.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/widgets/store_sync_words.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        BaseArrived,
        CommitRefusal,
        ConfirmedTrashedPage,
        BatchRefusal,
        Committed,
        CouldNotRead,
        Read,
        ElementPayload,
        LineupGroupPayload,
        LineupGroupRow,
        ElementRow,
        HeaderRead,
        LibraryStore,
        LiveElement,
        MemoryStorage,
        ReadablePageSettings,
        Released,
        SaveInDoubt,
        Saving,
        Standing,
        StorageExisted,
        StrategyRowSet,
        TrashKnown,
        standingOf,
        strategyArea;
import 'package:icarus_library/icarus_library.dart' as store
    show
        PendingOp,
        ElementAddOp,
        ElementPatchOp,
        LineupGroupPatchOp,
        PageDeleteOp,
        PageRow,
        StrategyPatchOp,
        TrashedPage;
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../opens_now_support.dart';
import 'cloud_sender_live_cases.dart' show LivePageServer, stampOf, theList;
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

  static String _subjectOf(String name, ConvexObject args) => switch (name) {
        'strategy:getPageList' => theList,
        'strategy:getFullSnapshot' => _everything,
        _ => args.value['pagePublicId']!.toDart()! as String,
      };

  static const _everything = 'the whole strategy';

  Stamped<ConvexValue> _whole() {
    final list = wireOf(theList).toDart()! as Map<String, Object?>;
    final pages = list['pages']! as List<Object?>;
    final read = [
      for (final page in pages)
        wireOf((page! as Map)['publicId'] as String).toDart()! as Map,
    ];
    return StampedValue(
      ConvexValue.fromDart({
        'header': list['header'],
        'pages': pages,
        for (final rows in ['elements', 'lineups', 'assets'])
          rows: [for (final page in read) ...page[rows] as List],
        'contentVersion': 1.0,
      }),
      stampOf(world.server.stamp()),
    );
  }

  Stamped<ConvexValue> _answerFor(String subject, ConvexObject args) {
    final strategy = args.value['strategyPublicId']!.toDart()! as String;
    if (world.server.rows[strategyId]!.page(subject) is store.TrashedPage) {
      return StampedError(
        const ConvexTransportError(rawCode: 'NOT_FOUND', message: 'not found'),
        stampOf(world.server.stamp()),
      );
    }
    return switch (subject == _everything ? _whole() : answerOf(subject)) {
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
  Completer<void>? wholeHeld;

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
    final answer = _answerFor(_subjectOf(name, args), args);
    if (name == 'strategy:getFullSnapshot') await wholeHeld?.future;
    return answer;
  }

  @override
  Stream<Stamped<ConvexValue>> subscribeStamped(
    String name,
    ConvexObject args,
  ) {
    calls.add('subscribeStamped $name');
    final subject = _subjectOf(name, args);
    if (subject == theList && failingListWatches > 0) {
      failingListWatches--;
      throw StateError('the server did not start watching the page list');
    }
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
  var failingListWatches = 0;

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

class _SlowImages extends CloudMediaCacheNotifier {
  final downloaded = Completer<bool>();

  @override
  Future<bool> ensureAssetIdsCached({
    required String strategyId,
    required String strategyPublicId,
    required Map<String, RemoteImageAsset> assetsById,
    required Iterable<String> assetIds,
  }) =>
      downloaded.future;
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
    payload: ElementPayload(
      kind: ElementKind.agent,
      payloadVersion: 1,
      data: {'id': element},
    ),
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
  _Editor._(
    this.world,
    this.server,
    this.oldQueue,
    this.container,
    this.outboxStore,
  );

  final World world;
  final _TwoStrategiesServer server;
  final _OldQueueServer oldQueue;
  final ProviderContainer container;
  final MemoryDurableStrategyOutboxStore outboxStore;

  static _Editor over(
    World world, {
    List<DurableOutboxRecord> outbox = const [],
    bool libraryReady = false,
    bool senderReady = true,
    Completer<void>? answersLater,
    MemoryDurableStrategyOutboxStore? outboxStore,
    StrategyOpQueueNotifier Function()? oldOutbox,
    StateProvider<bool>? offline,
    CloudMediaCacheNotifier? images,
    List<String>? switchNotices,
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
      convexStrategyRepositoryProvider.overrideWithValue(oldQueue),
      storeRepositoryProvider.overrideWithValue(
        ConvexStrategyRepository.stamped(server),
      ),
      storeGenerationProvider.overrideWithValue(world.server.generation),
      durableStrategyOutboxStoreProvider.overrideWithValue(store),
      authProvider.overrideWith(_SignedIn.new),
      cloudSenderProvider
          .overrideWith(() => _Running(senderReady ? world.sender : null)),
      cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
      cloudMediaAccountIdProvider.overrideWithValue(null),
      if (images != null) cloudMediaCacheProvider.overrideWith(() => images),
      if (offline == null)
        cloudCopyScopeProvider.overrideWithValue(null)
      else ...[
        cloudStrategyCopyStoreProvider
            .overrideWithValue(MemoryCloudStrategyCopyStore()),
        cloudCopyScopeProvider.overrideWithValue(CloudCopyScope.begin(
          deploymentUrl: 'https://one.convex.cloud',
          accountId: servedAccount.subject,
        )),
      ],
      convexConnectionSnapshotProvider.overrideWithValue(true),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      if (offline == null)
        cloudOfflineProvider.overrideWithValue(false)
      else
        cloudOfflineProvider.overrideWith((ref) => ref.watch(offline)),
      strategyProvider.overrideWith(_Strategies.new),
      if (libraryReady)
        libraryStoreProvider.overrideWith(() => _WorldLibrary(world.store)),
      if (oldOutbox != null) strategyOpQueueProvider.overrideWith(oldOutbox),
      if (switchNotices != null)
        pageSwitchNoticeProvider.overrideWithValue(switchNotices.add),
    ]);
    container.read(storeLiveResultsProvider).attach(world.sender);
    final mover = container.read(oldWorkMoverProvider);
    world.moveOldWork =
        (strategy, account) => mover.move(world.store, account, strategy);
    container.read(strategyOpQueueProvider);
    container.read(remoteEditorSnapshotProvider);
    world.settle();
    return _Editor._(world, server, oldQueue, container, store);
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

final class _RemovalFails extends MemoryDurableStrategyOutboxStore {
  var failing = true;

  @override
  Future<void> remove(String storageKey) => failing
      ? Future.error(StateError('the old outbox file is locked'))
      : super.remove(storageKey);
}

final class _HoldingOldQueue extends StrategyOpQueueNotifier {
  final held = <DurableOutboxRecord>[];

  @override
  StrategyOpQueueState build() => const StrategyOpQueueState();

  @override
  List<DurableOutboxRecord> workFor(
    String strategyPublicId, {
    required String accountId,
  }) =>
      [
        for (final record in held)
          if (record.strategyPublicId == strategyPublicId &&
              record.accountId == accountId)
            record,
      ];

  @override
  Set<String> strategiesWithWork({required String accountId}) => {
        for (final record in held)
          if (record.accountId == accountId) record.strategyPublicId,
      };

  @override
  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> records) async {
    held.removeWhere(records.contains);
    return const OldRecordsGone();
  }
}

final class _RewrittenAsItMoves extends _HoldingOldQueue {
  var rewrites = 0;

  @override
  Future<OldRecordsRemoved> remove(List<DurableOutboxRecord> records) async {
    if (rewrites > 0) return const OldRecordsNotRemoved('the file is locked');
    for (final record in records) {
      final at = held.indexOf(record);
      if (at == -1) continue;
      final op = record.pending.op as ElementPatchOp;
      held[at] = record.copyWith(
        pending: PendingOp(
          op: ElementPatchOp(
            opId: 'rewritten-${++rewrites}',
            elementPublicId: op.elementPublicId,
            pagePublicId: op.pagePublicId,
            payload: op.payload,
            expectedElementRevision: op.expectedElementRevision,
          ),
          clientId: record.pending.clientId,
        ),
      );
    }
    return const OldRecordsGone();
  }
}

void _teammateAddsOnSecondPage(World world, String id) {
  final template = world.server.rows[strategyId]!.elements
      .whereType<LiveElement>()
      .firstWhere((element) => element.publicId == 'a1');
  world.server.teammate(
    strategyId,
    store.ElementAddOp(
      opId: 'teammate-adds-$id',
      elementPublicId: id,
      pagePublicId: secondPage().page.publicId,
      payload: template.payload.withData({
        ...template.payload.data.toJson(),
        'id': id,
      }),
      sortIndex: 0,
    ),
  );
}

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
      'closing a store-owned strategy and opening one the store does not own '
      'clears its save facts, and so does opening that one with no close '
      'between', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.container.read(shareLinkViewProvider.notifier).state =
          (strategyPublicId: 'hand-2', token: 'link-token');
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
      'a strategy with unsent work in the old outbox opens owned by the store '
      'at once, also when the store holds unsent work for it: the old work '
      'moves into the store\'s queue behind it and leaves the old outbox', () {
    inWorld((world) {
      final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
      expect(editor.open(), isTrue);
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(editor.outboxStore.values, isEmpty);
      editor.dispose();
    });
    inWorld((world) {
      world.sender.hold('the store\'s rename waits');
      world.commitRename(strategyId, 'store-rename');
      final editor = _Editor.over(world, outbox: [_oldOutboxRecord()]);
      expect(editor.open(), isTrue);
      expect(editor.owned?.strategyId, strategyId);
      expect(editor.oldQueueHoldsWork, isFalse);
      expect(
        [for (final entry in world.cloud().queue.entries) entry.id],
        ['store-rename', _oldOutboxRecord().pending.op.opId],
      );
      expect(editor.oldQueue.sent, isEmpty);
      editor.dispose();
    });
  });

  test(
      'a page never clicked opens after the connection drops, takes an edit '
      'that survives a restart, and the edit lands once back online', () {
    final storage = MemoryStorage();
    final server = FakeServer();
    final second = secondPage().page.publicId;
    const added = 'agent-on-second-page';
    inWorld((world) {
      world.secondPageOnServer();
      _teammateAddsOnSecondPage(world, added);
      final offline = StateProvider<bool>((ref) => false);
      final editor = _Editor.over(world, offline: offline);
      expect(editor.open(), isTrue);
      expect(editor.shownPage, pageId);
      world.settle(const Duration(seconds: 15));
      expect(
        editor.server.calls.where((call) => call.contains('getFullSnapshot')),
        hasLength(1),
      );
      expect(
        [for (final call in server.readCalls) call.page],
        isNot(contains(second)),
        reason: 'the page came from the read the open already makes',
      );

      world.connection = null;
      editor.server.silent.addAll([theList, pageId, second]);
      editor.container.read(offline.notifier).state = true;
      world.settle();
      editor.switchTo(second);
      expect(editor.shownPage, second);
      expect(editor.notRead, isNull);
      expect(editor.agents, [added]);

      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(310, 410), added);
      unawaited(editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage());
      world.settle();
      expect(world.queueLength(), 1);
      editor.dispose();
    }, storage: storage, server: server, addStrategy: false);

    inWorld((world) {
      world.connection = null;
      final offline = StateProvider<bool>((ref) => true);
      final editor = _Editor.over(world, offline: offline);
      editor.server.silent.addAll([theList, pageId, second]);
      expect(editor.open(), isTrue);
      editor.switchTo(second);
      expect(editor.agentAt(added), const Offset(310, 410));

      editor.server.silent.clear();
      editor.container.read(offline.notifier).state = false;
      world.connection = 2;
      world.settle(const Duration(seconds: 30));
      expect(world.queueLength(), 0);
      final landed =
          world.server.rows[strategyId]!.element(added)! as LiveElement;
      expect(
        landed.payload.data.toJson()['position'],
        {'dx': 310.0, 'dy': 410.0},
      );
      expect(editor.agentAt(added), const Offset(310, 410));
      editor.dispose();
    }, storage: storage, server: server, addStrategy: false);
  });

  for (final (why, leave, keepsCopy) in [
    ('its strategy was closed', (_Editor editor) => editor.close(), true),
    (
      'access to its strategy was lost',
      (_Editor editor) => editor.server.refuseEverything('FORBIDDEN'),
      false,
    ),
  ]) {
    test(
        'a whole read answered after $why fills nothing, and '
        '${keepsCopy ? 'is kept as' : 'does not bring back'} the offline copy',
        () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(
          world,
          offline: StateProvider<bool>((ref) => false),
        );
        final held = editor.server.wholeHeld = Completer<void>();
        expect(editor.open(), isTrue);
        leave(editor);
        world.settle();
        editor.close();
        held.complete();
        world.settle(const Duration(seconds: 15));
        expect(
          world.cloud().queue.shown.content.keys,
          isNot(contains(secondPage().page.publicId)),
        );
        expect(
          editor.container.read(cloudStrategyCopyStoreProvider).keepsStrategy(
                editor.container.read(cloudCopyScopeProvider)!,
                strategyId,
              ),
          keepsCopy,
        );
        editor.dispose();
      }, addStrategy: false);
    });
  }

  test(
      'a page added while the strategy was closed is filled when it is opened '
      'again', () {
    inWorld((world) {
      final editor = _Editor.over(
        world,
        offline: StateProvider<bool>((ref) => false),
      );
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 15));
      editor.close();
      world.secondPageOnServer();
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 15));
      expect(
        world.cloud().queue.shown.content.keys,
        contains(secondPage().page.publicId),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  for (final drawing in [false, true]) {
    test(
        'a connection that drops while pages are handed over'
        '${drawing ? ' and the player is drawing' : ''} reads the strategy '
        'whole once more when it is back, and at most one page by itself', () {
      inWorld((world) {
        final pages = [for (var n = 2; n < (drawing ? 7 : 32); n++) 'p$n'];
        world.pagesOnServer(pages);
        final offline = StateProvider<bool>((ref) => false);
        final editor = _Editor.over(world, offline: offline);
        final held = editor.server.wholeHeld = Completer<void>();
        expect(editor.open(), isTrue);
        if (drawing) world.commitMove(0);
        held.complete();
        for (var n = 1; n < 8; n++) {
          world.settle(const Duration(milliseconds: 25));
          if (drawing) world.commitMove(n);
        }
        expect(
          world.cloud().queue.shown.content.length,
          lessThan(pages.length),
        );

        world.connection = null;
        editor.container.read(offline.notifier).state = true;
        world.settle();
        world.connection = 2;
        editor.container.read(offline.notifier).state = false;
        world.settle(const Duration(seconds: 30));
        expect(
          world.cloud().queue.shown.content.keys,
          containsAll([pageId, ...pages]),
        );
        expect(
          editor.server.calls.where((call) => call.contains('getFullSnapshot')),
          hasLength(2),
        );
        expect(
          [
            for (final call in world.server.readCalls)
              if (pages.contains(call.page)) call.page,
          ],
          hasLength(lessThanOrEqualTo(1)),
          reason: 'one page can be on its way when the connection drops',
        );
        editor.dispose();
      }, addStrategy: false);
    });
  }

  test(
      'a whole read answered after the connection dropped and came back is '
      'made once more, and no page is read by itself', () {
    inWorld((world) {
      final pages = [for (var n = 2; n < 7; n++) 'p$n'];
      world.pagesOnServer(pages);
      final offline = StateProvider<bool>((ref) => false);
      final editor = _Editor.over(world, offline: offline);
      final held = editor.server.wholeHeld = Completer<void>();
      expect(editor.open(), isTrue);
      world.connection = null;
      editor.container.read(offline.notifier).state = true;
      world.settle();
      world.connection = 2;
      editor.container.read(offline.notifier).state = false;
      world.settle();
      held.complete();
      world.settle(const Duration(seconds: 30));
      expect(
        world.cloud().queue.shown.content.keys,
        containsAll([pageId, ...pages]),
      );
      expect(
        editor.server.calls.where((call) => call.contains('getFullSnapshot')),
        hasLength(2),
      );
      expect(
        [
          for (final call in world.server.readCalls)
            if (pages.contains(call.page)) call.page,
        ],
        isEmpty,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a page deleted while pages are handed over is skipped, and the ones '
      'after it do not wait', () {
    inWorld((world) {
      final pages = [for (var n = 2; n < 12; n++) 'p$n'];
      world.pagesOnServer(pages);
      final editor = _Editor.over(
        world,
        offline: StateProvider<bool>((ref) => false),
      );
      final held = editor.server.wholeHeld = Completer<void>();
      expect(editor.open(), isTrue);
      held.complete();
      world.settle(const Duration(milliseconds: 60));
      Iterable<String> filled() => world.cloud().queue.shown.content.keys;
      expect(filled(), isNot(contains('p8')));
      world.teammateDeletesPage('p8');
      editor.server.push(theList);
      world.settle(const Duration(seconds: 1));
      expect(filled(), containsAll([...pages]..remove('p8')));
      expect(filled(), isNot(contains('p8')));
      expect(
        [for (final call in world.server.readCalls) call.page],
        isNot(contains('p8')),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a fill cut short by a send that waits for its answer is made again at '
      'the next connection, and not before', () {
    inWorld((world) {
      final pages = [for (var n = 2; n < 7; n++) 'p$n'];
      world.pagesOnServer(pages);
      final offline = StateProvider<bool>((ref) => false);
      final editor = _Editor.over(world, offline: offline);
      final held = editor.server.wholeHeld = Completer<void>();
      expect(editor.open(), isTrue);
      final answer = Completer<void>();
      world.server.answerNext(
        strategyId,
        (call) => answer.future.then((_) => world.server.applyAll(call)),
      );
      world.commitMove(1);
      world.settle(const Duration(seconds: 1));
      expect(world.server.calls, hasLength(1));
      world.connection = null;
      editor.container.read(offline.notifier).state = true;
      world.settle();
      world.connection = 2;
      editor.container.read(offline.notifier).state = false;
      held.complete();
      world.settle(const Duration(seconds: 20));
      Iterable<String> filled() => world.cloud().queue.shown.content.keys;
      int downloads() => editor.server.calls
          .where((call) => call.contains('getFullSnapshot'))
          .length;
      final before = downloads();
      answer.complete();
      world.settle(const Duration(seconds: 5));
      expect(filled(), isNot(contains(pages.last)));
      expect(downloads(), before);

      world.connection = null;
      editor.container.read(offline.notifier).state = true;
      world.settle();
      world.connection = 3;
      editor.container.read(offline.notifier).state = false;
      world.settle(const Duration(seconds: 5));
      expect(filled(), containsAll(pages));
      expect(downloads(), before + 1);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a connection that drops while the images still download, after every '
      'page was filled, does not read the strategy whole again', () {
    inWorld((world) {
      final pages = [for (var n = 2; n < 7; n++) 'p$n'];
      world.pagesOnServer(pages);
      final offline = StateProvider<bool>((ref) => false);
      final images = _SlowImages();
      final editor = _Editor.over(world, offline: offline, images: images);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 5));
      expect(
        world.cloud().queue.shown.content.keys,
        containsAll([pageId, ...pages]),
      );

      world.connection = null;
      editor.container.read(offline.notifier).state = true;
      world.settle();
      world.connection = 2;
      editor.container.read(offline.notifier).state = false;
      world.settle();
      images.downloaded.complete(true);
      world.settle(const Duration(seconds: 15));
      expect(
        editor.server.calls.where((call) => call.contains('getFullSnapshot')),
        hasLength(1),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test('the page on screen of a store-owned strategy is handed to nothing', () {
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
        unawaited(session.flushCurrentPage());
        world.settle(const Duration(seconds: 5));
        editor.switchTo('p2');
        world.show('p2');
        world.settle(const Duration(seconds: 5));
        editor.switchTo(pageId);
        world.settle(const Duration(seconds: 5));
        unawaited(session.handOverForSyncStatus());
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

    for (final runs in const [40, 400]) {
      test(
          '$runs rows with keys left out, and half with a field from a '
          'newer build at any depth, at every released payload version, send '
          'nothing', () {
        final random = Random(1057);
        final kinds = [
          for (final MapEntry(:key, :value) in elements.entries)
            (key, value, droppable(value, elementReadsAs(value))),
        ];
        final sent = <String>[];
        for (var run = 0; run < runs; run++) {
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
      },
          tags: runs > 40 ? 'stress' : null,
          timeout: const Timeout(Duration(minutes: 10)));
    }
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
        unawaited(session.handOverForSyncStatus());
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
        unawaited(session.flushCurrentPage());
        unawaited(session.handOverForSyncStatus());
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
        unawaited(session.flushCurrentPage());
        unawaited(session.handOverForSyncStatus());
        world.settle(const Duration(seconds: 30));

        expect(pending(world), isEmpty);
        expect(world.server.calls.length, sent);
        editor.dispose();
      });
    });
  });

  group('a teammate deletes the page while a move on it waits for the store',
      () {
    void teammateDeletesShownPage(World world) {
      world.server.teammate(
        strategyId,
        store.PageDeleteOp(
          opId: 'teammate-deletes-shown',
          pagePublicId: pageId,
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      );
      final listed = world.server.headerOf(strategyId);
      unawaited(world.store.record(servedAccount, strategyId, [
        BaseArrived(
          HeaderRead(
            strategy: listed.strategy,
            pages: listed.pages,
            settings: listed.settings,
            role: listed.role,
            trash: TrashKnown([
              switch (store.PageRow.decode({
                ...world.server.rows[strategyId]!.page(pageId)!.toJson()!
                    as Map<String, Object?>,
                'deletedAt': DateTime.now().millisecondsSinceEpoch,
                'deletedBy': {'name': 'Jules'},
              })) {
                Read(value: final ConfirmedTrashedPage page) => page,
                final other => throw StateError('$other'),
              },
            ]),
          ),
          session: world.cloud().queue.session.number,
          point: world.server.stamp(),
        ),
      ]));
    }

    _Editor moveAsThePageGoes(World world, {bool demoted = false}) {
      world.secondPageOnServer();
      final editor = _Editor.over(world, libraryReady: true);
      expect(editor.open(), isTrue);
      expect(editor.shownPage, pageId);
      final busy = Completer<void>();
      unawaited(editor.container
          .read(storeOwnedProvider.notifier)
          .inTurn(() => busy.future));
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      world.async.flushMicrotasks();
      if (demoted) world.server.roles[strategyId] = StoreReadRole.viewer;
      teammateDeletesShownPage(world);
      world.async.flushMicrotasks();
      busy.complete();
      world.settle(const Duration(seconds: 30));
      return editor;
    }

    for (final demoted in [false, true]) {
      test(
          'the player${demoted ? ', made a viewer too,' : ''} is told, and '
          'discarding shows a page that is left with nothing unsaved', () {
        inWorld((world) {
          final editor = moveAsThePageGoes(world, demoted: demoted);
          final session =
              editor.container.read(strategyPageSessionProvider.notifier);
          expect(
            editor.container
                .read(strategyPageSessionProvider)
                .deletedPage
                ?.pageId,
            pageId,
          );
          expect(editor.agentAt('a1'), const Offset(300, 400));

          bool? left;
          session.leaveDeletedPage().then((value) => left = value);
          world.settle(const Duration(seconds: 30));

          expect(left, isTrue);
          expect(editor.shownPage, 'p2');
          expect(editor.container.read(strategyPageSessionProvider).deletedPage,
              isNull);
          expect(editor.container.read(storeSyncFaceProvider),
              const AllOnServer());
          expect(closingTabLosesEdits(editor.container), isFalse);
          editor.dispose();
        });
      });
    }

    test('restoring the page saves the move', () {
      inWorld((world) {
        final editor = moveAsThePageGoes(world);
        RestoreResult? restored;
        editor.container
            .read(strategyPageSessionProvider.notifier)
            .restoreDeletedPage()
            .then((value) => restored = value);
        world.settle();
        editor.server
          ..push(theList)
          ..push(pageId);
        world.settle(const Duration(seconds: 30));

        expect(restored, isA<RestoreQueued>());
        expect(editor.shownPage, pageId);
        expect(editor.container.read(strategyPageSessionProvider).deletedPage,
            isNull);
        expect(editor.agentAt('a1'), const Offset(300, 400));
        final onServer =
            world.server.rows[strategyId]!.element('a1')! as LiveElement;
        expect(onServer.pagePublicId, pageId);
        expect(onServer.payload.data.toJson()['position'],
            {'dx': 300.0, 'dy': 400.0});
        expect(
            editor.container.read(storeSyncFaceProvider), const AllOnServer());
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
        'when the watch of the page list cannot start, it is tried again, and '
        'a page a teammate added is listed', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        editor.server.failingListWatches = 2;
        expect(editor.open(), isTrue);
        List<String> pages() =>
            editor.container.read(strategyPageSessionProvider).availablePageIds;
        expect(pages(), [pageId]);
        world.settle(const Duration(seconds: 5));
        world.secondPageOnServer();
        editor.server.push(theList);
        world.settle(const Duration(seconds: 5));
        expect(pages(), [pageId, 'p2']);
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

  test(
      'a strategy the store has never read, with work in the old outbox, '
      'opens owned by the store but takes no edit until the store holds it '
      'and that work is in its queue: an edit made before is refused as while '
      'a page loads, and the old work goes out ahead of the player\'s next '
      'edit', () {
    inWorld((world) {
      final served = serverRows()
          .elements
          .whereType<LiveElement>()
          .firstWhere((element) => element.publicId == 'a1');
      final oldMove = ElementPatchOp(
        opId: 'old-move',
        elementPublicId: served.publicId,
        pagePublicId: served.pagePublicId,
        payload: served.payload.withData({
          ...served.payload.data.toJson(),
          'position': {'dx': 120.0, 'dy': 80.0},
        }),
        expectedElementRevision: served.revision,
      );
      final record = DurableOutboxRecord(
        accountId: servedAccount.subject,
        strategyPublicId: strategyId,
        entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
        pending: PendingOp(op: oldMove, clientId: 'old-client', attempts: 1),
        status: DurableOutboxStatus.queued,
        createdAt: DateTime.utc(2026, 11, 20),
        updatedAt: DateTime.utc(2026, 11, 20),
      );
      final outbox = _RemovalFails();
      final editor = _Editor.over(world, outbox: [record], outboxStore: outbox);
      expect(world.holds(), isFalse);
      expect(editor.open(), isTrue);
      expect(editor.owned?.strategyId, strategyId);
      expect(world.holds(), isTrue);
      expect(editor.outboxStore.values.keys, [record.storageKey]);
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canEditPages,
        isFalse,
      );
      expect(
        editGateOf(
          editor.container,
          allows: (can) => can.canEditPages,
        ),
        isA<EditRefusedWithoutReason>(),
      );
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      PageHandover? before;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage()
          .then((value) => before = value);
      world.settle();
      expect(editor.agentAt('a1'), isNot(const Offset(300, 400)));
      expect(before, isA<NothingToHandOver>());
      expect(
        [for (final entry in world.cloud().queue.entries) entry.id],
        ['old-move'],
      );
      expect(world.server.calls, isEmpty);

      final answered = Completer<void>();
      world.server.answerNext(strategyId, (call) async {
        await answered.future;
        return world.server.applyAll(call);
      });
      outbox.failing = false;
      world.sender.wake();
      world.settle(const Duration(seconds: 5));
      expect(editor.outboxStore.values, isEmpty);
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canEditPages,
        isTrue,
      );
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(310, 410), 'a1');
      PageHandover? after;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage()
          .then((value) => after = value);
      world.settle();
      expect(after, isNot(isA<HeldOnCanvas>()));
      final queued = [
        for (final entry in world.cloud().queue.entries) entry.id,
      ];
      expect(queued, hasLength(2));
      expect(queued.first, 'old-move');

      answered.complete();
      world.settle(const Duration(seconds: 30));
      expect(
        [
          for (final call in world.server.calls)
            if (call.strategyId == strategyId) ...call.opIds,
        ],
        queued,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'old work rewritten while it moved keeps the page closed to edits while '
      'the rewrite waits to move', () {
    inWorld((world) {
      final served = serverRows()
          .elements
          .whereType<LiveElement>()
          .firstWhere((element) => element.publicId == 'a1');
      final oldMove = ElementPatchOp(
        opId: 'old-move',
        elementPublicId: served.publicId,
        pagePublicId: served.pagePublicId,
        payload: served.payload,
        expectedElementRevision: served.revision,
      );
      late final _RewrittenAsItMoves oldOutbox;
      final editor = _Editor.over(
        world,
        oldOutbox: () => oldOutbox = _RewrittenAsItMoves()
          ..held.add(DurableOutboxRecord(
            accountId: servedAccount.subject,
            strategyPublicId: strategyId,
            entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
            pending: PendingOp(op: oldMove, clientId: 'old-client'),
            status: DurableOutboxStatus.queued,
            createdAt: DateTime.utc(2026, 11, 20),
            updatedAt: DateTime.utc(2026, 11, 20),
          )),
      );
      world.moveOldWork = (strategy, account) async =>
          const OldWorkWaits('the editor moves it in this test');
      expect(editor.open(), isTrue);
      expect(oldOutbox.rewrites, 1);
      expect(oldOutbox.held, isNotEmpty);
      expect(
        editor.container.read(storePageNotReadProvider)?.oldWorkToMove,
        isTrue,
      );
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canAddPage,
        isFalse,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'while old work waits to move, a canvas with nothing unsaved hands over '
      'nothing to keep, so the player can still leave the page', () {
    inWorld((world) {
      final served = serverRows()
          .elements
          .whereType<LiveElement>()
          .firstWhere((element) => element.publicId == 'a1');
      final oldMove = ElementPatchOp(
        opId: 'old-move',
        elementPublicId: served.publicId,
        pagePublicId: served.pagePublicId,
        payload: served.payload.withData({
          ...served.payload.data.toJson(),
          'position': {'dx': 120.0, 'dy': 80.0},
        }),
        expectedElementRevision: served.revision,
      );
      final editor = _Editor.over(
        world,
        outbox: [
          DurableOutboxRecord(
            accountId: servedAccount.subject,
            strategyPublicId: strategyId,
            entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
            pending: PendingOp(op: oldMove, clientId: 'old-client'),
            status: DurableOutboxStatus.queued,
            createdAt: DateTime.utc(2026, 11, 20),
            updatedAt: DateTime.utc(2026, 11, 20),
          ),
        ],
        outboxStore: _RemovalFails(),
      );
      expect(editor.open(), isTrue);
      expect(
        editor.container.read(storePageNotReadProvider)?.oldWorkToMove,
        isTrue,
      );
      PageHandover? handover;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage()
          .then((value) => handover = value);
      world.settle();
      expect(handover, isA<NothingToHandOver>());
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'when the open\'s own read is the first to find the strategy in the '
      'store, the open moves the old work before the canvas takes an edit, '
      'so the player\'s first edit is queued and sent after it', () {
    inWorld((world) {
      final served = serverRows()
          .elements
          .whereType<LiveElement>()
          .firstWhere((element) => element.publicId == 'a1');
      final oldMove = ElementPatchOp(
        opId: 'old-move',
        elementPublicId: served.publicId,
        pagePublicId: served.pagePublicId,
        payload: served.payload.withData({
          ...served.payload.data.toJson(),
          'position': {'dx': 120.0, 'dy': 80.0},
        }),
        expectedElementRevision: served.revision,
      );
      final editor = _Editor.over(world, outbox: [
        DurableOutboxRecord(
          accountId: servedAccount.subject,
          strategyPublicId: strategyId,
          entityKey: EntitySyncKey.forStrategyOp(oldMove)!,
          pending: PendingOp(op: oldMove, clientId: 'old-client'),
          status: DurableOutboxStatus.queued,
          createdAt: DateTime.utc(2026, 11, 20),
          updatedAt: DateTime.utc(2026, 11, 20),
        ),
      ]);
      final mover = editor.container.read(oldWorkMoverProvider);
      world.moveOldWork = (strategy, account) async =>
          const OldWorkWaits('the sender has not stepped it yet');
      expect(editor.open(), isTrue);
      expect(editor.outboxStore.values, isEmpty);
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canEditPages,
        isTrue,
      );
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(310, 410), 'a1');
      PageHandover? handover;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .flushCurrentPage()
          .then((value) => handover = value);
      world.settle();
      expect(handover, isNot(isA<HeldOnCanvas>()));
      final queued = [
        for (final entry in world.cloud().queue.entries) entry.id,
      ];
      expect(queued, hasLength(2));
      expect(queued.first, 'old-move');

      world.moveOldWork =
          (strategy, account) => mover.move(world.store, account, strategy);
      world.sender.wake();
      world.settle(const Duration(seconds: 30));
      expect(
        [
          for (final call in world.server.calls)
            if (call.strategyId == strategyId) ...call.opIds,
        ],
        queued,
      );
      editor.dispose();
    }, addStrategy: false);
  });

  group('which path a cloud strategy opens on', () {
    test(
        'an old outbox record for it does not decide the path: the open is '
        'the store\'s, and once its sender has read the strategy the record '
        'is in the store\'s queue, sent by the store\'s sender, and gone '
        'from the old outbox, which sends nothing', () {
      inWorld((world) {
        final record = _oldOutboxRecord();
        final editor = _Editor.over(world, outbox: [record]);
        expect(editor.open(), isTrue);
        expect(editor.owned?.strategyId, strategyId);
        expect(editor.saveState.storeOwned, isNotNull);
        expect(editor.container.read(isViewOnlyStrategyProvider), isFalse);
        world.settle(const Duration(minutes: 2));
        expect(world.holds(), isTrue);
        expect(editor.oldQueueHoldsWork, isFalse);
        expect(editor.outboxStore.values, isEmpty);
        expect(
          [
            for (final call in world.server.calls)
              if (call.strategyId == strategyId) ...call.opIds,
          ],
          [record.pending.op.opId],
        );
        expect(editor.oldQueue.sent, isEmpty);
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
        oldWorkMoverProvider.overrideWithValue(OldWorkMover(NoOldOutbox())),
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
      'the app\'s sender moves the old queue\'s work for a strategy into the '
      'store\'s queue through the app\'s own wiring before it sends, and '
      'sends it with the store\'s own', () {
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
      final oldQueue =
          container.read(strategyOpQueueProvider.notifier) as _HoldingOldQueue;
      final added = ElementAddOp(
        opId: 'old-add',
        elementPublicId: 'added-by-an-older-build',
        pagePublicId: pageId,
        payload: ElementPayload(
          kind: ElementKind.agent,
          payloadVersion: 1,
          data: const {'id': 'added-by-an-older-build'},
        ),
        sortIndex: 7,
      );
      oldQueue.held.add(DurableOutboxRecord(
        accountId: servedAccount.subject,
        strategyPublicId: strategyId,
        entityKey: EntitySyncKey.forStrategyOp(added)!,
        pending: PendingOp(op: added, clientId: 'old-client'),
        status: DurableOutboxStatus.queued,
        createdAt: DateTime.utc(2026, 11, 20),
        updatedAt: DateTime.utc(2026, 11, 20),
      ));
      final sends = world.server.calls.length;
      world.commitMove(1);
      container
          .read(cloudSenderProvider.notifier)
          .begin(world.store, build: 'test-build');
      container.read(owner.notifier).state =
          StoreOwned(strategyId, world.store, servedAccount);
      container.read(open.notifier).state = strategyId;
      world.settle(const Duration(seconds: 15));
      expect(
        [for (final call in world.server.calls.skip(sends)) call.opIds],
        [
          ['move-1', 'old-add'],
        ],
      );
      expect(oldQueue.held, isEmpty);
      container.dispose();
      world.settle();
    });
  });
  test(
      'at startup the app\'s sender reads a strategy the old outbox holds '
      'work for, though the player never opens it, and the work moves and '
      'lands', () {
    inWorld((world) {
      world.sender.dispose();
      final container = ProviderContainer(overrides: [
        storeBatchSendProvider.overrideWithValue(world.server.send),
        convexSignInsProvider.overrideWithValue(const Stream.empty()),
        storeReadsProvider.overrideWithValue(world.server.reads),
        storeGenerationProvider.overrideWithValue(world.server.generation),
        senderEditorProvider
            .overrideWithValue(StateProvider<String?>((ref) => null)),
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
        strategyOpQueueProvider.overrideWith(_HoldingOldQueue.new),
      ]);
      final oldQueue =
          container.read(strategyOpQueueProvider.notifier) as _HoldingOldQueue;
      final added = ElementAddOp(
        opId: 'old-add',
        elementPublicId: 'added-by-an-older-build',
        pagePublicId: pageId,
        payload: ElementPayload(
          kind: ElementKind.agent,
          payloadVersion: 1,
          data: const {'id': 'added-by-an-older-build'},
        ),
        sortIndex: 7,
      );
      oldQueue.held.add(DurableOutboxRecord(
        accountId: servedAccount.subject,
        strategyPublicId: strategyId,
        entityKey: EntitySyncKey.forStrategyOp(added)!,
        pending: PendingOp(op: added, clientId: 'old-client'),
        status: DurableOutboxStatus.queued,
        createdAt: DateTime.utc(2026, 11, 20),
        updatedAt: DateTime.utc(2026, 11, 20),
      ));
      expect(world.holds(), isFalse);
      container
          .read(cloudSenderProvider.notifier)
          .begin(world.store, build: 'test-build');
      world.settle(const Duration(seconds: 30));
      expect(
        world.server.rows[strategyId]!.element('added-by-an-older-build'),
        isA<LiveElement>(),
      );
      expect(oldQueue.held, isEmpty);
      container.dispose();
      world.settle();
    }, addStrategy: false);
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
          allows: (can) => can.canEditPages,
        ),
        isA<EditRefusedViewOnly>(),
      );
    }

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

    test(
        'opened offline before the store kept it, then back online as an '
        'editor: the same open is owned and takes edits', () {
      inWorld((world) {
        final offline = StateProvider<bool>((ref) => false);
        final editor =
            _Editor.over(world, senderReady: false, offline: offline);
        expect(editor.open(), isTrue);
        editor.close();
        (editor.container.read(cloudSenderProvider.notifier) as _Running)
            .replace(world.sender);
        editor.container.read(offline.notifier).state = true;
        world.settle();

        expect(editor.open(), isTrue);
        expectViewOnly(editor, NotOwnedReason.notOnThisDevice);

        editor.container.read(offline.notifier).state = false;
        world.settle(const Duration(seconds: 5));
        expect(editor.owned?.strategyId, strategyId);
        expect(editor.container.read(viewOnlyBecauseProvider), isNull);
        expect(
          editor.container
              .read(currentStrategyCapabilitiesProvider)
              .canEditPages,
          isTrue,
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'the connection back while a handover is still ending, not on this '
        'device, is checked again once that handover ends', () {
      inWorld((world) {
        final offline = StateProvider<bool>((ref) => false);
        final editor =
            _Editor.over(world, senderReady: false, offline: offline);
        expect(editor.open(), isTrue);
        editor.close();
        editor.container.read(offline.notifier).state = true;
        world.settle();
        expect(editor.open(), isTrue);
        expect(editor.container.read(viewOnlyBecauseProvider),
            NotOwnedReason.storeNotReady);

        editor.container.listen(storeNotOwnedProvider, (_, next) {
          if (next?.reason == NotOwnedReason.notOnThisDevice) {
            editor.container.read(offline.notifier).state = false;
            expect(editor.container.read(cloudOfflineProvider), isFalse);
          }
        });
        (editor.container.read(cloudSenderProvider.notifier) as _Running)
            .replace(world.sender);
        world.settle(const Duration(seconds: 5));

        expect(editor.owned?.strategyId, strategyId);
        expect(editor.container.read(viewOnlyBecauseProvider), isNull);
        expect(
          editor.container
              .read(currentStrategyCapabilitiesProvider)
              .canEditPages,
          isTrue,
        );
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

    test('once a viewer is made an editor', () {
      inWorld((world) {
        world.server.roles[strategyId] = StoreReadRole.viewer;
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        expect(
          editor.container
              .read(currentStrategyCapabilitiesProvider)
              .canEditPages,
          isFalse,
        );
        final opens = editor.container.read(openCountProvider);

        world.server.roles[strategyId] = StoreReadRole.editor;
        unawaited(
          editor.container
              .read(remoteEditorSnapshotProvider.notifier)
              .refresh(),
        );
        world.settle(const Duration(seconds: 15));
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
  });

  group('a strategy whose stored rows disagree with its queue', () {
    final switchNotices = <String>[];
    setUp(switchNotices.clear);

    void withADamagedFirstPage(
        void Function(World world, _Editor editor, MemoryStorage disk) body) {
      final storage = MemoryStorage();
      final server = FakeServer();
      inWorld((world) {
        world.secondPageOnServer();
        world.sender.adopt(strategyId);
        world.settle();
        world
          ..show(pageId)
          ..show(secondPage().page.publicId);
      }, storage: storage, server: server, addStrategy: false);
      final contents = {
        for (final MapEntry(:key, :value) in storage.contents.entries)
          key: {...value},
      };
      final rows = contents[strategyArea(strategyId)]!;
      rows[rows.keys.firstWhere((key) => key.contains('/e/'))] =
          '{"broken":true}';
      final disk = MemoryStorage(contents);
      inWorld((world) {
        final editor = _Editor.over(
          world,
          libraryReady: true,
          switchNotices: switchNotices,
        );
        world.openInEditor(strategyId);
        Object? opened;
        editor.strategies
            .openCloud(
              strategyId,
              pageId: secondPage().page.publicId,
              asked: editor.strategies.askedByTheUserNow(),
            )
            .then((change) => opened = change);
        world.settle(const Duration(seconds: 2));
        expect(opened, isA<Changed>());
        expect(
          editor.container
              .read(currentStrategyCapabilitiesProvider)
              .canEditPages,
          isTrue,
        );
        body(world, editor, disk);
        editor.dispose();
      }, storage: disk, server: server, addStrategy: false);
    }

    void expectStopped(_Editor editor, HeldForYou face) {
      expect(editor.container.read(storeSyncFaceProvider), face);
      expect(
        editor.container.read(currentStrategyCapabilitiesProvider).canEditPages,
        isFalse,
      );
      expect(editor.container.read(isViewOnlyStrategyProvider), isTrue);
      expect(
        [
          for (final work in editor.container.read(storeAccountWorkProvider))
            if (isStoppedHere(work.ahead)) work.strategyId,
        ],
        [strategyId],
      );
    }

    test(
        'says it stopped syncing here, on the chip and in the library, takes '
        'no more edits, and says so again when it won\'t reopen', () {
      withADamagedFirstPage((world, editor, disk) {
        editor.switchTo(pageId);
        expect(
          switchNotices.single,
          allOf(
            contains('stopped syncing on this computer'),
            contains('duplicate it in your library'),
          ),
        );
        final face = HeldForYou(const {HeldFor.stoppedHere: 0});
        expectStopped(editor, face);
        editor.close();
        expect(editor.open, throwsStateError);
        expect(
          stoppedHereWords(
            lookupAppLocalizations(const Locale('en')),
            editor.container.read(storeAccountWorkProvider),
            strategyId,
            canDuplicate:
                editor.container.read(openedMayDuplicateProvider(strategyId)),
          ),
          allOf(
            contains('stopped syncing on this computer'),
            contains('duplicate it in your library'),
          ),
        );
      });
    });

    test(
        'says so to a player who can only view it by now, and does not offer '
        'them Duplicate', () {
      withADamagedFirstPage((world, editor, disk) {
        editor.switchTo(pageId);
        editor.close();
        world.server.roles[strategyId] = StoreReadRole.viewer;
        expect(editor.open(), isTrue);
        expect(editor.owned, isNull);
        expect(
          editor.container.read(storeSyncFaceProvider),
          HeldForYou(const {HeldFor.stoppedHere: 0}),
        );
        expect(
          editor.container.read(openedMayDuplicateProvider(strategyId)),
          isFalse,
        );
      });
    });

    test('keeps text still being typed when a read in the background stops it',
        () {
      withADamagedFirstPage((world, editor, disk) {
        editor.container.read(textProvider.notifier).fromHive([
          PlacedText(
            id: 'typed',
            position: const Offset(50, 60),
            sizeVersion: PlacedText.currentSizeVersion,
          ),
        ]);
        final drafts = editor.container.read(textDraftProvider.notifier)
          ..setDraft('typed', 'rotate B');
        unawaited(world.store.readPage(strategyId, pageId));
        world.settle();
        expectStopped(editor, HeldForYou(const {HeldFor.stoppedHere: 0}));
        drafts.commitDraft('typed');
        expect(drafts.draftFor('typed'), 'rotate B');
        expect(
          finishCaption(
            editor.container,
            'typed',
            currentCaptionPlace(editor.container),
            'hold until smoke',
          ),
          isFalse,
        );
      });
    });

    test('keeps the change that was never sent, and says one may be waiting',
        () {
      withADamagedFirstPage((world, editor, disk) {
        world.sender.hold('the add waits');
        world.commit([
          store.ElementAddOp(
            opId: 'never-sent',
            elementPublicId: 'agent-never-sent',
            pagePublicId: 'p2',
            payload: ElementPayload(
              kind: ElementKind.agent,
              payloadVersion: 1,
              data: {'id': 'agent-never-sent'},
            ),
            sortIndex: 0,
          ),
        ]);
        world.settle();
        final kept = disk.contents[strategyArea(strategyId)]!.keys
            .where((key) => key.startsWith('pending/'))
            .toList();
        expect(kept, hasLength(1));
        editor.switchTo(pageId);
        world.sender.release();
        world.settle(const Duration(minutes: 5));
        expectStopped(editor, HeldForYou(const {HeldFor.stoppedHere: 1}));
        expect(
          disk.contents[strategyArea(strategyId)]!.keys,
          containsAll(kept),
        );
      });
    });
  });
}
