import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, max;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart'
    show Builder, Locale, MaterialApp, Scaffold, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/cloud_media_models.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_cloud_media_outbox.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/pending_media_bytes_store.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/settings.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/collab/store_batch.dart' show StoreBatchLost;
import 'package:icarus/collab/store_reads.dart'
    show LivePageAnswer, StoreReadAnswered, StoreReadRole;
import 'package:icarus/l10n/generated/app_localizations.dart';
import 'package:icarus/widgets/dialogs/deleted_page_dialog.dart';
import 'package:shadcn_ui/shadcn_ui.dart' show ShadApp, ShadButton;
import 'package:icarus/library_store/call_governor.dart' show ReadOfList;
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/library_store_open.dart' show appCanRead;
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/store_pictures.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/page_copy_id.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/action_provider.dart';
import 'package:icarus/providers/canvas_clipboard_provider.dart';
import 'package:icarus/providers/canvas_selection_provider.dart';
import 'package:icarus/const/line_provider.dart';
import 'package:icarus/const/transition_data.dart';
import 'package:icarus/dev/drive/drive_cloud_store.dart' show waitCanvasInStore;
import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus_library/icarus_library.dart'
    show
        BaseArrived,
        ConfirmedTrashedPage,
        ContentNotRead,
        HeaderRead,
        PageGone,
        TrashKnown,
        ChangedUnseen,
        PutFolder,
        ReadableFolder,
        CouldNotRead,
        digestOf,
        DeletedElement,
        OpAnswer,
        DeletedLineupGroup,
        LiveLineupGroup,
        ElementRow,
        Found,
        LiveElement,
        LivePage,
        NeedsUser,
        FromNewerBuild,
        StrategyContent,
        UnreadableElement,
        UnreadablePageSettings,
        ReadablePageSettings,
        SettingsStored,
        PageContent,
        Read,
        ReadableStrategy,
        Reading,
        StrategyRead;
import 'package:icarus/providers/marker_sizes_sync.dart';
import 'package:icarus_library/icarus_library.dart' as store
    show
        ElementAddOp,
        PendingOp,
        TransportFailure,
        createdAtOf,
        digestOf,
        ElementDeleteOp,
        ElementPatchOp,
        ElementReorderOp,
        placeField,
        ElementPayload,
        KeepValue,
        LineupGroupReorderOp,
        MemoryStorage,
        OpRefusal,
        PageAddOp,
        PageDeleteOp,
        PagePatchOp,
        PageReorderOp,
        PageRow,
        ReadablePageRow,
        Rejected,
        TrashedPage,
        RejectionReason,
        Row,
        SetValue,
        StrategyOp,
        PageSettings,
        PageSettingsPatchOp,
        StrategyPatchOp;
import 'package:icarus/const/maps.dart';
import 'package:icarus/providers/map_provider.dart';
import 'package:icarus/providers/user_preferences_provider.dart';
import 'package:icarus/providers/text_provider.dart';
import 'package:icarus/services/cloud_work_sent.dart';
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/drawn_cloud_pages_provider.dart';
import 'package:icarus/providers/collab/active_page_live_sync_models.dart';
import 'package:icarus/strategy/cloud_page_rows.dart' show NormalizedEntity;
import 'package:icarus/providers/collab/active_page_live_sync_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/cloud_sync_status_provider.dart';
import 'package:icarus/providers/collab/cloud_collab_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/media_bytes_source.dart';
import 'package:icarus/providers/image_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_capabilities_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/collab/trashed_pages_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/providers/strategy_settings_provider.dart';
import 'package:icarus/strategy/canvas_shows.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/store_page_commit.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:icarus/strategy/store_page_structure.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:toastification/toastification.dart';

import '../collab/strategy_copy_fixtures.dart' show imageRow;
import '../opens_now_support.dart';
import 'cloud_sender_live_cases.dart' show LivePageServer, stampOf, theList;
import 'live_pages.dart' show elementFrom, openPage, remotePageOf;
import 'sender_world.dart';
import 'server_fixtures.dart' show pageId, servedAccount, strategyId;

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
  Completer<void>? holdingReadsOf;
  String? heldPage;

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
    if ((holdingReadsOf, heldPage) case (final hold?, final page?)
        when name == 'page:getSnapshot' &&
            args.value['pagePublicId']?.toDart() == page) {
      await hold.future;
    }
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
  final sent = <String>[];
  final uploadsAsked = <String>[];

  @override
  Future<CloudImageUploadIntent> generateImageUploadUrl({
    required String strategyPublicId,
    required String assetPublicId,
    required String mimeType,
    required String fileExtension,
    int? byteSize,
    int? width,
    int? height,
  }) async {
    uploadsAsked.add(assetPublicId);
    throw const SocketException('uploads are not served here');
  }

  @override
  Future<List<OpAck>> applyBatch({
    required String strategyPublicId,
    required String clientId,
    required List<StrategyOp> ops,
    String? accountSubject,
  }) async {
    sent.add(strategyPublicId);
    if (!accepts) throw const SocketException('the old queue is offline');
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

class _IdleMediaQueue extends CloudMediaUploadQueueNotifier {
  @override
  CloudMediaUploadQueueState build() =>
      const CloudMediaUploadQueueState(jobs: [], isProcessing: false);
}

class _CloudMode extends CloudCollabModeNotifier {
  @override
  CloudCollabModeState build() => const CloudCollabModeState(
        featureFlagEnabled: true,
        forceLocalFallback: false,
      );
}

final _online = StateProvider<bool>((ref) => true);

void _mountToastOverlay() {
  final binding = TestWidgetsFlutterBinding.instance;
  binding.attachRootWidget(binding.wrapWithDefaultView(
    const ToastificationWrapper(
      child: MaterialApp(home: SizedBox.shrink()),
    ),
  ));
}

class _PendingBytesImages extends PlacedImageProvider {
  @override
  Future<void> saveSecureImage(
    Uint8List imageBytes,
    String imageID,
    String fileExtenstion, {
    required String? strategyId,
  }) =>
      ref.read(pendingMediaBytesProvider.notifier).put(
        (
          accountId: ref.read(cloudMediaAccountIdProvider)!,
          strategyPublicId: strategyId!,
          assetPublicId: imageID,
        ),
        imageBytes,
      );
}

class _Strategies extends StrategyProvider {
  static Future<void>? storageHeld;

  @override
  Future<Directory> setStorageDirectory(String strategyID) async {
    await storageHeld;
    return Directory.systemTemp;
  }
}

final class _Editor {
  _Editor._(
    this.world,
    this.server,
    this.oldQueue,
    this.container,
    this.told,
    this.faces,
    this.switchNotices,
  );

  final World world;
  final _TwoStrategiesServer server;
  final _OldQueueServer oldQueue;
  final ProviderContainer container;
  final List<Type> told;
  final List<StoreCommitFace> faces;
  final List<String> switchNotices;

  static _Editor over(World world, {bool pictures = false}) {
    TestWidgetsFlutterBinding.ensureInitialized();
    final server = _TwoStrategiesServer(world);
    final oldQueue = _OldQueueServer(IcarusConvexApi(server));
    final store = MemoryDurableStrategyOutboxStore();
    final told = <Type>[];
    final faces = <StoreCommitFace>[];
    final switchNotices = <String>[];
    final container = ProviderContainer(overrides: [
      storeEditNoticeProvider.overrideWithValue(
          (face) => told.add((faces..add(face)).last.runtimeType)),
      pageSwitchNoticeProvider.overrideWithValue(switchNotices.add),
      convexStrategyRepositoryProvider.overrideWithValue(oldQueue),
      storeRepositoryProvider.overrideWithValue(
        ConvexStrategyRepository.stamped(server),
      ),
      durableStrategyOutboxStoreProvider.overrideWithValue(store),
      authProvider.overrideWith(_SignedIn.new),
      cloudSenderProvider.overrideWith(() => _Running(world.sender)),
      if (pictures) ...[
        cloudMediaAccountIdProvider.overrideWithValue(servedAccount.subject),
        durableCloudMediaOutboxStoreProvider
            .overrideWithValue(MemoryDurableCloudMediaOutboxStore()),
        imageFilesOnDeviceProvider.overrideWithValue(false),
        pendingMediaBytesStoreProvider
            .overrideWithValue(MemoryPendingMediaBytesStore()),
        cloudCollabModeProvider.overrideWith(_CloudMode.new),
        placedImageProvider.overrideWith(_PendingBytesImages.new),
        cloudMediaReferenceLoaderProvider.overrideWithValue(
          (strategy, assets) async {
            if (world.connection == null) {
              throw const SocketException('offline');
            }
            return {
              for (final asset in assets)
                if (world.server.rows[strategy]?.element(asset) is LiveElement)
                  asset,
            };
          },
        ),
        convexConnectionSnapshotProvider
            .overrideWith((ref) => ref.watch(_online)),
      ] else ...[
        cloudMediaUploadQueueProvider.overrideWith(_IdleMediaQueue.new),
        cloudMediaAccountIdProvider.overrideWithValue(null),
        convexConnectionSnapshotProvider.overrideWithValue(true),
      ],
      cloudCopyScopeProvider.overrideWithValue(null),
      convexConnectionProvider.overrideWith((ref) => Stream.value(true)),
      cloudOfflineProvider.overrideWithValue(false),
      strategyProvider.overrideWith(_Strategies.new),
    ]);
    container.read(storeLiveResultsProvider).attach(world.sender);
    container.read(strategyOpQueueProvider);
    container.read(remoteEditorSnapshotProvider);
    container.listen(storeUndoBlockedProvider, (_, __) {});
    world.settle();
    return _Editor._(
        world, server, oldQueue, container, told, faces, switchNotices);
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

final _refOf = Provider<Ref>((ref) => ref);

StrategyContent _storeRead(World world) {
  Reading<StrategyContent>? read;
  world.store.readStrategy(strategyId).then((value) => read = value);
  world.async.flushMicrotasks();
  return (read! as Found<StrategyContent>).value;
}

int _commitsWhileOffline(World world, void Function() tap) {
  world.connection = null;
  world.settle(const Duration(seconds: 30));
  final before = world.lease.commits;
  tap();
  world.settle(const Duration(seconds: 30));
  final made = world.lease.commits - before;
  world.connection = 1;
  world.settle(const Duration(seconds: 30));
  return made;
}

void _neutralColours(_Editor editor, bool value) {
  editor.container
      .read(strategySettingsProvider.notifier)
      .updateNeutralTeamColors(value);
  editor.strategies.applyNeutralTeamColorsToAllPages(value);
}

PlacedAgent _agent(String id, Offset at) =>
    PlacedAgent(id: id, type: AgentType.jett, position: at, isAlly: true);

List<String> _storeReports() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source == 'strategy_page_source:store') entry.message,
    ];

extension on _Editor {
  void edit(void Function(AgentProvider agents) change) {
    change(container.read(agentProvider.notifier));
    world.settle();
  }

  void placeHeld(PlacedAgentNode agent) {
    container.read(agentProvider.notifier).addAgent(agent);
    container.read(editorPointersProvider.notifier)
      ..down(1)
      ..holdEntity(1, agent.id);
    world.settle();
  }

  void letGo() {
    container.read(editorPointersProvider.notifier).release(1);
    world.settle();
  }

  void expectStoreHoldsCanvas() {
    expect(_storeReports(), isEmpty);
    expect(saveState.storeOwned?.canvasAheadOfStore, isFalse);
    expect(saveState.isDirty, isFalse);
  }

  ElementRow? storeElement(String id) {
    Reading<PageContent>? read;
    world.store.readPage(strategyId, pageId).then((value) => read = value);
    world.async.flushMicrotasks();
    return (read! as Found<PageContent>)
        .value
        .elements
        .where((row) => row.publicId == id)
        .firstOrNull;
  }

  ElementRow? serverElement(String id) =>
      world.server.rows[strategyId]!.element(id);

  Object? serverText(String id) => switch (serverElement(id)) {
        LiveElement(:final payload) => payload.data.toJson()['text'],
        _ => null,
      };

  void teammateSeen(void Function(World world) change) {
    change(world);
    server.push(pageId);
    world.settle();
  }

  void pressOffCanvas() {
    container.read(editorPointersProvider.notifier).down(2);
    world.settle();
  }

  void releaseOffCanvas() {
    container.read(editorPointersProvider.notifier).release(2);
    world.settle(const Duration(seconds: 30));
  }

  Offset? storePosition(String id) => switch (storeElement(id)) {
        LiveElement(:final payload) => switch (
              payload.data.toJson()['position']) {
            {'dx': final num dx, 'dy': final num dy} =>
              Offset(dx.toDouble(), dy.toDouble()),
            _ => null,
          },
        _ => null,
      };

  bool toldOf(StoreCommitFace face) => told.contains(face.runtimeType);

  String captionOf(String id) =>
      [
        for (final agent in container.read(agentProvider))
          if (agent.id == id) agent.caption,
      ].single ??
      '';

  Object? storeCaption(String id) => switch (storeElement(id)) {
        LiveElement(:final payload) => payload.data.toJson()['caption'],
        _ => null,
      };

  List<EntitySyncKey> nextSaveSends() {
    final canvas = readCanvas(container.read(_refOf), strategyId, pageId);
    final batch =
        container.read(activePageLiveSyncProvider.notifier).storeBatch(
              strategyPublicId: strategyId,
              pageId: pageId,
              canvas: canvas as CanvasOf,
              storeRead:
                  container.read(remoteEditorSnapshotProvider).requireValue!,
            );
    return [for (final edit in batch!.edits) edit.key];
  }

  List<Object> heldForPlayer(World world) => [
        for (final view in world.views())
          if (view.state is NeedsUser) view,
      ];

  void drawnDuringTheAwait() {
    final save = container.read(strategySaveStateProvider.notifier);
    save.noteStoreHoldsCanvas(marksBefore: save.dirtyMarks);
    releaseOffCanvas();
  }

  store.ReadablePageRow get storePage => world.rowOf((content) => content.pages
      .whereType<store.ReadablePageRow>()
      .firstWhere((row) => row.publicId == pageId));

  bool get shownAttack => container.read(mapProvider).isAttack;

  void storeTakesBeforeTheCanvas(
    StrategyRead seen,
    List<store.StrategyOp> ops,
  ) =>
      unawaited(
        world.store.commitAllAs(servedAccount, strategyId, ops, seen: seen),
      );

  void expectSaved() {
    expect(saveState.storeOwned?.canvasAheadOfStore, isFalse);
    expect(saveState.isDirty, isFalse);
  }
}

OpAnswer _teammateMovesTo(
  World world,
  String id,
  double dx,
  double dy, {
  double? rotation,
  String? opId,
}) {
  final onServer = world.server.rows[strategyId]!.element(id)! as LiveElement;
  return world.server.teammate(
    strategyId,
    store.ElementPatchOp(
      opId: opId ?? 'teammate-moves-$id',
      elementPublicId: id,
      expectedElementRevision: onServer.revision,
      payload: store.ElementPayload(
        kind: onServer.payload.kind,
        payloadVersion: onServer.payload.payloadVersion,
        data: {
          ...onServer.payload.data.toJson(),
          'position': {'dx': dx, 'dy': dy},
          if (rotation != null) 'rotation': rotation,
        },
      ),
    ),
  );
}

List<String> _placesNamed(Iterable<ServerCall> calls) => [
      for (final call in calls)
        for (final op in call.ops)
          if (op case store.ElementPatchOp(:final elementPublicId, :final merge)
              when merge == null || merge.fields.contains(store.placeField))
            elementPublicId
          else if (op case store.ElementReorderOp(:final elementPublicId))
            elementPublicId,
    ];

List<String> _undoneReports() => [
      for (final report in _storeReports())
        if (report.contains('undid')) report,
    ];

int _refusalsBeforeTheUndo() {
  var refusals = 0;
  for (final entry in appProviderContainer.read(inAppDebugProvider)) {
    if (entry.source != 'strategy_page_source:store') continue;
    if (entry.message.contains('undid')) return refusals;
    if (entry.message.contains('refused the canvas')) {
      refusals += entry.repeatCount;
    }
  }
  return refusals;
}

OpAnswer _teammateDeletes(World world, String id) {
  final onServer = world.server.rows[strategyId]!.element(id)! as LiveElement;
  return world.server.teammate(
    strategyId,
    store.ElementDeleteOp(
      opId: 'teammate-deletes-$id',
      elementPublicId: id,
      pagePublicId: onServer.pagePublicId,
      expectedElementRevision: onServer.revision,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());

  test(
      'after the open settles and before the store\'s first read of the page '
      'is applied, an edit is refused, not taken, while the page shows as '
      'loading; an edit once it is read stays on the canvas and is saved', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      editor.server.silent.add(pageId);
      expect(editor.open(), isTrue);
      void place(String id) =>
          editor.container.read(actionProvider.notifier).performTransaction(
                groups: const [],
                mutation: () => editor.container
                    .read(agentProvider.notifier)
                    .addAgent(_agent(id, const Offset(40, 50))),
              );

      expect(editor.notRead?.pagePublicId, pageId);
      place('early');
      expect(editor.agentAt('early'), isNull);
      expect(editor.saveState.isDirty, isFalse);

      editor.server.silent.remove(pageId);
      editor.server.push(pageId);
      world.settle(const Duration(seconds: 2));
      expect(editor.notRead, isNull);
      place('fresh');
      world.settle(const Duration(seconds: 30));

      expect(editor.agentAt('fresh'), const Offset(40, 50));
      expect(editor.serverElement('fresh'), isA<LiveElement>());
      expect(editor.serverElement('early'), isNull);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item placed and dragged before the add is answered, and one placed '
      'and deleted before it is, are saved as the player left them, and the '
      'store and the server end equal, though the store redrew each while the '
      'player held it', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.connection = null;
      world.settle();

      editor.placeHeld(_agent('x', const Offset(10, 20)));
      editor.expectStoreHoldsCanvas();
      editor
          .edit((agents) => agents.updatePosition(const Offset(300, 400), 'x'));
      editor.expectStoreHoldsCanvas();
      editor.letGo();
      editor.placeHeld(_agent('y', const Offset(50, 60)));
      editor.expectStoreHoldsCanvas();
      editor.letGo();
      editor.edit((agents) => agents.removeAgent('y'));
      editor.expectStoreHoldsCanvas();
      expect(editor.agentAt('x'), const Offset(300, 400));
      expect(editor.serverElement('x'), isNull);

      world.connection = 1;
      world.settle(const Duration(seconds: 30));
      final onServer = editor.serverElement('x');
      expect(onServer, isA<LiveElement>());
      expect(
        (onServer! as LiveElement).payload.data.toJson()['position'],
        {'dx': 300.0, 'dy': 400.0},
      );
      expect(editor.serverElement('y'), anyOf(isNull, isA<DeletedElement>()));
      final inStore = editor.storeElement('x')! as LiveElement;
      final served = onServer as LiveElement;
      expect(inStore.payload, served.payload);
      expect(inStore.revision, served.revision);
      expect(editor.storeElement('y'), anyOf(isNull, isA<DeletedElement>()));
      expect(
        editor.saveState.storeOwned?.storeAheadOfServer,
        isA<StoreMatchesServer>(),
      );
      expect(editor.agentAt('x'), const Offset(300, 400));
      expect(editor.agents, isNot(contains('y')));
      expect(_storeReports(), isEmpty);
      editor.dispose();
    }, addStrategy: false);
  });

  group(
      'a drag is saved only when the store saves it; every other way the '
      'handover ends leaves the canvas unsaved and tells the player', () {
    final outcomes = <(
      String,
      void Function(World world),
      StoreCommitFace?,
    )>[
      ('saved', (_) {}, null),
      (
        'not saved',
        (world) => world.lease.refuseNext = 1,
        const NotSavedHereFace(),
      ),
      (
        'in doubt',
        (world) => world.lease.inDoubtNext = 1,
        const SaveInDoubtFace(),
      ),
      (
        'thrown',
        (world) => world.lease.throwNext = 1,
        const SaveInDoubtFace(),
      ),
      (
        'store stopped',
        (world) {
          world.lease.inDoubtNext = 1;
          world.store.commitAllAs(
            servedAccount,
            strategyId,
            [
              store.StrategyPatchOp(
                opId: 'rename-in-doubt',
                expectedStrategyRevision: world
                    .rowOf(
                      (content) => content.strategy as ReadableStrategy,
                    )
                    .revision,
                name: 'Renamed',
              ),
            ],
            seen: world.seenNow(),
          );
        },
        const SaveInDoubtFace(),
      ),
      (
        'strategy replaced mid-commit',
        (world) {
          world.replaceStrategyOnServer();
          world.store.record(servedAccount, strategyId, [
            BaseArrived(
              world.server.headerOf(strategyId),
              session: world.cloud().queue.session.number,
              point: world.server.stamp(),
            ),
          ]);
        },
        const StrategyReplacedFace(),
      ),
    ];
    for (final (name, arrange, face) in outcomes) {
      test(name, () {
        inWorld((world) {
          final editor = _Editor.over(world);
          expect(editor.open(), isTrue);
          world.connection = null;
          world.settle();
          editor.container.read(editorPointersProvider.notifier)
            ..down(1)
            ..holdEntity(1, 'a1');
          world.settle();

          editor.edit((agents) {
            arrange(world);
            agents.updatePosition(const Offset(300, 400), 'a1');
          });
          world.settle(const Duration(seconds: 5));

          expect(editor.agentAt('a1'), const Offset(300, 400));
          if (face == null) {
            editor.expectStoreHoldsCanvas();
            expect(
              (editor.storeElement('a1')! as LiveElement)
                  .payload
                  .data
                  .toJson()['position'],
              {'dx': 300.0, 'dy': 400.0},
            );
          } else {
            expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
            expect(editor.saveState.isDirty, isTrue);
            expect(_storeReports(), isNotEmpty);
            expect(editor.owned, isNotNull);
            expect(
              editor.told,
              contains(face.runtimeType),
              reason: 'the player was not told ${face.runtimeType}',
            );
          }
          editor.dispose();
        }, addStrategy: false);
      });
    }
  });

  group(
      'after the store answers, the editor holds for each change what the '
      'store did with it', () {
    test(
        'held: a drag of an item a teammate moved first takes the store\'s '
        'row once the canvas holds what was sent; an edit made while it was '
        'being saved stays, is saved next, and then the row is taken; the '
        'player is told and the sync button needs them', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateMoves(1));
        final theirs = editor.storePosition('a1');
        expect(editor.agentAt('a1'), const Offset(10, 20));
        final hold = Completer<void>();
        world.lease.holdNext = hold;
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        expect(world.lease.holdNext, isNull);
        editor.edit((agents) => agents.setCaption('a1', 'smoke first'));
        hold.complete();
        world.settle(const Duration(seconds: 5));

        expect(editor.captionOf('a1'), 'smoke first');
        expect(editor.toldOf(const HeldChangedMeanwhileFace()), isTrue);
        expect(
          editor.saveState.storeOwned?.storeAheadOfServer,
          isA<StoreNeedsUser>(),
        );
        expect(
          editor.container.read(cloudSyncStatusProvider),
          CloudSyncStatus.attention,
        );
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        editor.releaseOffCanvas();

        expect(editor.agentAt('a1'), theirs);
        expect(editor.captionOf('a1'), 'smoke first');
        expect(editor.storeCaption('a1'), 'smoke first');
        editor.expectStoreHoldsCanvas();
        expect(editor.heldForPlayer(world), hasLength(1));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'already stored, but the store\'s row differs elsewhere: the canvas '
        'and its base take the store\'s row, so a later move back is an '
        'ordinary change and reaches the store', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.teammateSeen(
            (world) => _teammateMovesTo(world, 'a1', 300, 400, rotation: 7));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        editor.expectStoreHoldsCanvas();
        expect(editor.heldForPlayer(world), isEmpty);

        editor.edit(
            (agents) => agents.updatePosition(const Offset(10, 20), 'a1'));
        world.settle(const Duration(seconds: 5));
        editor.releaseOffCanvas();

        expect(editor.storePosition('a1'), const Offset(10, 20));
        expect(editor.agentAt('a1'), const Offset(10, 20));
        expect(
          (editor.storeElement('a1')! as LiveElement)
              .payload
              .data
              .toJson()['rotation'],
          7.0,
        );
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a save after a held answer whose redraw could not run yet sends '
        'nothing for the held item', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateMoves(1));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.heldForPlayer(world), hasLength(1));
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();

        editor.container
            .read(agentProvider.notifier)
            .addAgent(_agent('c', const Offset(70, 80)));
        expect(
            editor.nextSaveSends(), [const EntitySyncKey.element(pageId, 'c')]);
        world.settle(const Duration(seconds: 5));
        unawaited(editor.container
            .read(strategyPageSessionProvider.notifier)
            .flushCurrentPage());
        world.settle(const Duration(seconds: 5));

        expect(editor.heldForPlayer(world), hasLength(1));
        expect(editor.storeElement('c'), isA<LiveElement>());
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a caption added to an item after its drag was held is saved, and is '
        'still there after the player leaves the page and comes back', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final otherPage = [
          for (final page in world.server.rows[strategyId]!.pages)
            if (page case LivePage(publicId: final id) when id != pageId) id,
        ].single;
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateMoves(1));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.heldForPlayer(world), hasLength(1));
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        editor.releaseOffCanvas();
        editor.edit((agents) => agents.setCaption('a1', 'smoke first'));
        world.settle(const Duration(seconds: 5));

        editor.switchTo(otherPage);
        editor.switchTo(pageId);

        expect(editor.captionOf('a1'), 'smoke first');
        expect(editor.storeCaption('a1'), 'smoke first');
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'an item deleted after its drag was held stays deleted when a '
        'teammate\'s change to another item is drawn', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.placeHeld(_agent('b', const Offset(50, 60)));
        editor.letGo();
        world.settle(const Duration(seconds: 30));
        expect(editor.serverElement('b'), isA<LiveElement>());
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateMoves(1));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.heldForPlayer(world), hasLength(1));
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        editor.releaseOffCanvas();
        editor.edit((agents) => agents.removeAgent('a1'));
        world.settle(const Duration(seconds: 5));

        editor.teammateSeen((world) => _teammateMovesTo(world, 'b', 222, 333));
        world.settle(const Duration(seconds: 30));

        expect(editor.agentAt('b'), const Offset(222, 333));
        expect(editor.agents, isNot(contains('a1')));
        expect(editor.storeElement('a1'), isA<DeletedElement>());
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a redraw that resumes after a save reads the store first: a drag '
        'answered while a teammate\'s change to another item waited to be '
        'drawn stays where the player dropped it, and no later save carries '
        'it back', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.placeHeld(_agent('b', const Offset(50, 60)));
        editor.letGo();
        world.settle(const Duration(seconds: 30));
        editor.pressOffCanvas();
        editor.teammateSeen((world) => _teammateMovesTo(world, 'b', 222, 333));
        final hold = Completer<void>();
        world.lease.holdNext = hold;
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        editor.container.read(editorPointersProvider.notifier).release(2);
        world.settle(const Duration(seconds: 5));
        final drawnAfterTheDrop = <Offset?>[];
        editor.container.listen(agentProvider, (_, agents) {
          final at = [
            for (final agent in agents)
              if (agent.id == 'a1') agent.position,
          ].firstOrNull;
          drawnAfterTheDrop.add(at);
          if (at == const Offset(10, 20) && !agents.any((a) => a.id == 'c')) {
            scheduleMicrotask(() => editor.container
                .read(agentProvider.notifier)
                .addAgent(_agent('c', const Offset(70, 80))));
          }
        });
        hold.complete();
        world.settle(const Duration(seconds: 30));

        expect(drawnAfterTheDrop, isNot(contains(const Offset(10, 20))));
        expect(editor.agentAt('a1'), const Offset(300, 400));
        expect(editor.agentAt('b'), const Offset(222, 333));
        expect(editor.storePosition('a1'), const Offset(300, 400));
        expect(
          (editor.serverElement('a1')! as LiveElement)
              .payload
              .data
              .toJson()['position'],
          {'dx': 300.0, 'dy': 400.0},
        );
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a drag of an item a teammate deleted while the player held it is '
        'held for the player, not refused, and the page then shows it gone',
        () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.container.read(editorPointersProvider.notifier)
          ..down(1)
          ..holdEntity(1, 'a1');
        world.settle();
        editor.teammateSeen((world) => _teammateDeletes(world, 'a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.agents, contains('a1'));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        editor.letGo();
        world.settle(const Duration(seconds: 30));

        expect(editor.toldOf(const HeldItemGoneFace()), isTrue);
        expect(editor.toldOf(const ItemGoneFace()), isFalse);
        expect(editor.heldForPlayer(world), hasLength(1));
        expect(editor.agents, isNot(contains('a1')));
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
        expect(editor.saveState.isDirty, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a draw during the await: a redraw asked for while the commit is '
        'awaited lands after the answer, so the teammate\'s change is never '
        'sent back as the player\'s and the player\'s edit is kept', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateMoves(1));
        final theirs = editor.storePosition('a1');
        final hold = Completer<void>();
        world.lease.holdNext = hold;
        editor.edit((agents) => agents.setCaption('a1', 'smoke first'));
        expect(world.lease.holdNext, isNull);
        editor.drawnDuringTheAwait();
        editor.pressOffCanvas();
        hold.complete();
        world.settle(const Duration(seconds: 5));

        editor.edit(
            (agents) => agents.addAgent(_agent('b', const Offset(50, 60))));
        world.settle(const Duration(seconds: 5));
        editor.releaseOffCanvas();

        final onServer =
            (editor.serverElement('a1')! as LiveElement).payload.data.toJson();
        expect(jsonEncode(onServer), contains('smoke first'));
        expect(editor.storePosition('a1'), theirs);
        expect(world.cloud().queue.entries, isEmpty);
        expect(editor.agentAt('a1'), theirs);
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'nothing to do: an item deleted that a teammate already deleted, then '
        'brought back with undo, stays on the canvas and is put back in the '
        'store, where it waits for the player because a teammate deleted it',
        () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.lease.refuseNext = 1;
        editor.edit((agents) => agents.removeAgentAsAction('a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
        expect(editor.storeElement('a1'), isA<LiveElement>());
        appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
        editor.teammateSeen((world) => _teammateDeletes(world, 'a1'));
        world.settle(const Duration(seconds: 5));
        expect(editor.storeElement('a1'), isA<DeletedElement>());
        editor.expectStoreHoldsCanvas();
        expect(editor.agents, isEmpty);
        editor.container.read(actionProvider.notifier).undoAction();
        world.settle(const Duration(seconds: 30));

        expect(editor.agents, ['a1']);
        editor.expectStoreHoldsCanvas();
        expect(editor.storeElement('a1'), isA<LiveElement>());
        expect(
          [
            for (final view in world.views())
              if (view.state == const NeedsUser(ChangedUnseen())) view,
          ],
          hasLength(1),
        );
        expect(
          editor.container.read(cloudSyncStatusProvider),
          CloudSyncStatus.attention,
        );
        expect(editor.serverElement('a1'), isA<DeletedElement>());
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'applied as sent: an item moved, then deleted before the store '
        'redraws it, is deleted in the store and on the server', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        editor.expectStoreHoldsCanvas();
        expect(editor.storePosition('a1'), const Offset(300, 400));

        editor.edit((agents) => agents.removeAgent('a1'));
        world.settle(const Duration(seconds: 5));
        editor.releaseOffCanvas();

        expect(editor.agents, isEmpty);
        editor.expectStoreHoldsCanvas();
        expect(editor.storeElement('a1'), isA<DeletedElement>());
        expect(editor.serverElement('a1'), isA<DeletedElement>());
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'applied as a merge with a teammate\'s change the canvas never drew: '
        'the item deleted before the store redraws it is refused, and the '
        'teammate\'s change stays', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        editor.teammateSeen((world) => world.teammateRotates(7));
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        editor.expectStoreHoldsCanvas();
        final merged = editor.storeElement('a1')! as LiveElement;
        expect(merged.payload.data.toJson()['rotation'], 7.0);
        expect(editor.storePosition('a1'), const Offset(300, 400));

        editor.edit((agents) => agents.removeAgent('a1'));
        world.settle(const Duration(seconds: 5));

        expect(editor.toldOf(const ChangedMeanwhileFace()), isTrue);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
        expect(editor.storeElement('a1'), isA<LiveElement>());
        world.settle(const Duration(seconds: 30));
        expect(editor.serverElement('a1'), isA<LiveElement>());
        expect(
          (editor.serverElement('a1')! as LiveElement)
              .payload
              .data
              .toJson()['rotation'],
          7.0,
        );
        editor.dispose();
      }, addStrategy: false);
    });
  });

  test(
      'a copy read from the server right after a move waits until the server '
      'holds the move', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      Object? onServerWhenDone;
      sendCloudWork(editor.container.read, strategyId: strategyId).then<void>(
        (_) => onServerWhenDone = editor.serverElement('a1'),
        onError: (Object error) => onServerWhenDone = error,
      );
      world.settle(const Duration(seconds: 30));

      expect(
        onServerWhenDone,
        isA<LiveElement>().having(
          (row) => row.payload.data.toJson()['position'],
          'position',
          {'dx': 300.0, 'dy': 400.0},
        ),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an export from the library of a strategy closed before the store sent '
      'its move refuses at once and says why, online or not', () {
    for (final online in [true, false]) {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();
        editor.edit(
            (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
        world.settle(const Duration(seconds: 5));
        editor.expectStoreHoldsCanvas();
        editor.close();
        if (online) world.connection = 1;
        Object? outcome;
        sendCloudWork(editor.container.read, strategyId: strategyId).then<void>(
          (_) => outcome = editor.serverElement('a1'),
          onError: (Object error) => outcome = error,
        );
        world.settle(const Duration(seconds: 30));

        expect(
          outcome,
          isA<CloudWorkNotSent>().having(
            (error) => error.reason,
            'reason',
            CloudWorkNotSentReason.stillSending,
          ),
          reason: online ? 'online' : 'offline',
        );
        editor.dispose();
      }, addStrategy: false);
    }
  });

  test(
      'a library backup refuses while the store is ahead on any strategy it '
      'covers, not only the open one', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      world.addOtherStrategy();
      expect(editor.open(), isTrue);
      world.connection = null;
      world.settle();
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      editor.close();
      Object? outcome;
      sendCloudWork(editor.container.read).then<void>(
        (_) => outcome = 'sent',
        onError: (Object error) => outcome = error,
      );
      world.settle(const Duration(seconds: 30));

      expect(
        outcome,
        isA<CloudWorkNotSent>().having(
          (error) => error.reason,
          'reason',
          CloudWorkNotSentReason.stillSending,
        ),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a library backup waiting on the open strategy still refuses when that '
      'strategy is closed before its move is sent', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.connection = null;
      world.settle();
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      Object? outcome;
      sendCloudWork(editor.container.read).then<void>(
        (_) => outcome = 'sent',
        onError: (Object error) => outcome = error,
      );
      world.settle(const Duration(seconds: 2));
      expect(outcome, isNull);
      editor.close();
      world.settle(const Duration(seconds: 30));

      expect(
        outcome,
        isA<CloudWorkNotSent>().having(
          (error) => error.reason,
          'reason',
          CloudWorkNotSentReason.stillSending,
        ),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test('a copy waits on the player for a change the store holds for them', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.container.read(editorPointersProvider.notifier)
        ..down(1)
        ..holdEntity(1, 'a1');
      world.settle();
      editor.teammateSeen((world) => world.teammateMoves(1));
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      editor.letGo();
      world.settle(const Duration(seconds: 5));
      Object? outcome;
      sendCloudWork(editor.container.read, strategyId: strategyId).then<void>(
        (_) => outcome = 'sent',
        onError: (Object error) => outcome = error,
      );
      world.settle(const Duration(seconds: 30));

      expect(
        outcome,
        isA<CloudWorkNotSent>().having(
          (error) => error.reason,
          'reason',
          CloudWorkNotSentReason.needsReview,
        ),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a handover answered after the strategy was closed and opened again '
      'changes nothing in the new session and tells it nothing', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final hold = Completer<void>();
      world.lease
        ..holdNext = hold
        ..refuseNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle();
      expect(world.lease.holdNext, isNull);

      editor.close();
      world.openInEditor(strategyId);
      bool? opened;
      editor.strategies.openCloudStrategy(strategyId).then((value) {
        opened = value;
      });
      world.settle();
      hold.complete();
      world.settle(const Duration(seconds: 5));
      expect(opened, isTrue);

      expect(editor.agentAt('a1'), const Offset(10, 20));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
      expect(editor.saveState.isDirty, isFalse);
      expect(
        editor.container.read(strategySaveStateProvider.notifier).canvasHeld,
        isFalse,
      );
      expect(editor.toldOf(const NotSavedHereFace()), isFalse);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item deleted, redrawn from the store and brought back with undo is '
      'saved and on the server', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.edit((agents) => agents.removeAgentAsAction('a1'));
      world.settle(const Duration(seconds: 30));
      expect(editor.agents, isEmpty);
      expect(editor.serverElement('a1'), isA<DeletedElement>());

      editor.container.read(actionProvider.notifier).undoAction();
      world.settle(const Duration(seconds: 30));

      expect(editor.agents, ['a1']);
      editor.expectStoreHoldsCanvas();
      expect(editor.storeElement('a1'), isA<LiveElement>());
      expect(editor.serverElement('a1'), isA<LiveElement>());
      editor.dispose();
    }, addStrategy: false);
  });

  for (final kind in ['text', 'image']) {
    test(
        'undoing and redoing a resize and a tag colour on a cloud $kind '
        "reaches the server and keeps a teammate's later move", () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final c = editor.container;
        final texts = c.read(textProvider.notifier);
        final images = c.read(placedImageProvider.notifier);
        const at = Offset(100, 100);
        final isText = kind == 'text';
        if (isText) {
          texts.addText(PlacedText(
            id: 'box',
            position: at,
            size: 200,
            sizeVersion: PlacedText.currentSizeVersion,
          ));
        } else {
          images.addImageCopy(PlacedImage(
            id: 'box',
            position: at,
            aspectRatio: 1,
            scale: 200,
            fileExtension: '.png',
            sizeVersion: PlacedImage.currentSizeVersion,
          ));
        }
        world.settle(const Duration(seconds: 30));
        (Object?, Object?, Object?) onServer() {
          final data =
              (editor.serverElement('box')! as LiveElement).payload.data.toJson()
                  as Map;
          return (
            (data[isText ? 'size' : 'scale'] as num).toDouble(),
            data['tagColorValue'],
            ((data['position'] as Map)['dx'] as num).toDouble(),
          );
        }

        if (isText) {
          texts
            ..resize('box', size: 300, position: at)
            ..updateTagColor('box', 0xFF22C55E);
        } else {
          images
            ..resize('box', scale: 300, position: at)
            ..updateTagColor('box', 0xFF22C55E);
        }
        world.settle(const Duration(seconds: 30));
        expect(onServer(), (300.0, 0xFF22C55E, 100.0));

        editor.teammateSeen((world) => _teammateMovesTo(world, 'box', 500, 100));
        world.settle(const Duration(seconds: 30));

        final actions = c.read(actionProvider.notifier);
        for (final (step, expected) in [
          (actions.undoAction, (300.0, null, 500.0)),
          (actions.undoAction, (200.0, null, 500.0)),
          (actions.redoAction, (300.0, null, 500.0)),
          (actions.redoAction, (300.0, 0xFF22C55E, 500.0)),
        ]) {
          step();
          world.settle(const Duration(seconds: 30));
          expect(onServer(), expected);
          editor.expectStoreHoldsCanvas();
        }
        editor.dispose();
      }, addStrategy: false);
    });
  }

  test(
      'a lineup deleted, redrawn from the store and brought back with undo is '
      'saved and on the server', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final smoke = AgentData.agents[AgentType.brimstone]!.abilities[2];
      editor.container.read(lineUpProvider.notifier).addCopies(LineUpGraph(
            origins: [
              LineUpOrigin(
                id: 'lo',
                agent: PlacedAgent(
                  id: 'lo',
                  type: AgentType.brimstone,
                  position: const Offset(650, 700),
                  lineUpID: 'lo',
                ),
              ),
            ],
            landings: [
              LineUpLanding(
                id: 'll',
                ability: PlacedAbility(
                  id: 'll',
                  data: smoke,
                  position: const Offset(760, 560),
                  lineUpID: 'll',
                ),
              ),
            ],
            links: [
              LineUpLink(id: 'lk', originId: 'lo', landingId: 'll'),
            ],
          ));
      world.settle(const Duration(seconds: 30));
      final groups = [
        ...world.server.rows[strategyId]!.lineupGroupsOn(pageId),
      ];
      expect(groups.whereType<LiveLineupGroup>(), hasLength(1));
      final group = groups.single.publicId;

      editor.container.read(lineUpProvider.notifier).deleteLink('lk');
      world.settle(const Duration(seconds: 30));
      expect(
        world.server.rows[strategyId]!.lineupGroup(group),
        isA<DeletedLineupGroup>(),
      );

      editor.container.read(actionProvider.notifier).undoAction();
      world.settle(const Duration(seconds: 30));

      editor.expectStoreHoldsCanvas();
      expect(editor.container.read(lineUpProvider).links, hasLength(1));
      expect(
        world.server.rows[strategyId]!.lineupGroup(group),
        isA<LiveLineupGroup>(),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'the driver judges a refused handover by its own reports, even when a '
      'clock gives the refusal and the next handover the same instant', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.lease.refuseNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle();
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
      editor.edit(
          (agents) => agents.updatePosition(const Offset(310, 410), 'a1'));
      world.settle();

      final log = editor.container.read(inAppDebugProvider.notifier)
        ..clearLogs();
      final oneTick = DateTime.now().add(const Duration(days: 1));
      for (final entry in appProviderContainer.read(inAppDebugProvider)) {
        log.addEntry(DebugLogEntry(
          timestamp: oneTick,
          level: entry.level,
          message: entry.message,
          source: entry.source,
        ));
      }
      Object? outcome;
      waitCanvasInStore(editor.container, const Duration(seconds: 5))
          .then<void>(
        (value) => outcome = value,
        onError: (Object error) => outcome = error,
      );
      world.settle(const Duration(seconds: 10));

      expect(outcome, startsWith('CLOUDSTORE the store holds'));
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'the driver waits for the store by the handover that started last: a '
      'refused handover followed by one that saves passes, and a refused '
      'last one fails', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      Object? waited() {
        final log = editor.container.read(inAppDebugProvider.notifier)
          ..clearLogs();
        appProviderContainer.read(inAppDebugProvider).forEach(log.addEntry);
        Object? outcome;
        waitCanvasInStore(editor.container, const Duration(seconds: 5))
            .then<void>(
          (value) => outcome = value,
          onError: (Object error) => outcome = error,
        );
        world.settle(const Duration(seconds: 10));
        return outcome;
      }

      world.lease.refuseNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle();
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
      editor.edit(
          (agents) => agents.updatePosition(const Offset(310, 410), 'a1'));
      world.settle();
      expect(waited(), startsWith('CLOUDSTORE the store holds'));

      world.lease.refuseNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(320, 420), 'a1'));
      world.settle();
      expect(
        waited(),
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('the canvas was not saved by the store'),
        ),
      );
      editor.dispose();
    }, addStrategy: false);
  });
  test(
      'a side toggle refused because a teammate renamed the page is saved at '
      'the page\'s new revision, and the next edit on the page saves', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final drawn = editor.storePage;
      final seen = world.seenNow();
      unawaited(editor.strategies.switchSide(allPages: false));
      editor.storeTakesBeforeTheCanvas(seen, [
        store.PagePatchOp(
          opId: 'teammate-rename',
          pagePublicId: pageId,
          expectedPageRevision: drawn.revision,
          name: 'Renamed',
        ),
      ]);
      world.settle(const Duration(seconds: 5));

      expect(_storeReports(), contains(contains('revision_mismatch')));
      expect(editor.storePage.toJson(), containsPair('name', 'Renamed'));
      expect(editor.storePage.toJson(), containsPair('isAttack', false));
      expect(editor.shownAttack, isFalse);
      expect(_undoneReports(), isEmpty);
      editor.expectSaved();

      appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      editor.expectStoreHoldsCanvas();
      expect(
        (editor.storeElement('a1')! as LiveElement)
            .payload
            .data
            .toJson()['position'],
        {'dx': 300.0, 'dy': 400.0},
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item deleted while a teammate moved it is refused twice, undone '
      'once and told when the player lets go, and the page saves', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.placeHeld(_agent('b', const Offset(50, 60)));
      editor.letGo();
      world.settle(const Duration(seconds: 5));
      expect(editor.storeElement('b'), isA<LiveElement>());
      final drawn = editor.storeElement('a1')! as LiveElement;
      editor.pressOffCanvas();
      final seen = world.seenNow();
      editor.container.read(agentProvider.notifier)
        ..removeAgent('a1')
        ..removeAgent('b');
      editor.storeTakesBeforeTheCanvas(
        seen,
        [World.moveOf(drawn, 1, 'teammate-move')],
      );
      world.settle(const Duration(seconds: 5));
      expect(_storeReports(), contains(contains('revision_mismatch')));
      expect(editor.agents, isNot(contains('a1')));
      expect(editor.storeElement('b'), isA<LiveElement>());
      expect(_undoneReports(), isEmpty);

      editor.releaseOffCanvas();

      expect(editor.agents, contains('a1'));
      expect(editor.storePosition('a1'), editor.agentAt('a1'));
      expect(editor.agents, isNot(contains('b')));
      expect(editor.storeElement('b'), isA<DeletedElement>());
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), greaterThanOrEqualTo(2));
      editor.expectSaved();

      editor.placeHeld(_agent('x', const Offset(70, 80)));
      editor.letGo();
      world.settle(const Duration(seconds: 30));
      expect(editor.storeElement('x'), isA<LiveElement>());
      expect(_undoneReports(), hasLength(1));
      editor.expectSaved();
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item whose refused delete is undone goes back to its place in the '
      'stack, and the next save sends nothing for it', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.placeHeld(_agent('b', const Offset(10, 20)));
      editor.letGo();
      world.settle(const Duration(seconds: 30));
      expect(editor.agents, ['a1', 'b']);
      final under = editor.storeElement('a1')! as LiveElement;
      final over = editor.storeElement('b')! as LiveElement;
      expect(under.sortIndex, lessThan(over.sortIndex));
      final seen = world.seenNow();
      editor.container.read(agentProvider.notifier).removeAgent('a1');
      editor.storeTakesBeforeTheCanvas(
        seen,
        [World.moveOf(under, 1, 'teammate-move')],
      );
      world.settle(const Duration(seconds: 30));

      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), 2);
      editor.expectSaved();
      expect(editor.agents, ['a1', 'b']);
      final moved = editor.storeElement('a1')! as LiveElement;
      expect(moved.sortIndex, under.sortIndex);
      expect(
        (editor.storeElement('b')! as LiveElement).sortIndex,
        over.sortIndex,
      );
      expect(world.queueLength(), 0);
      final onServer = world.server.rows[strategyId]!.element('a1')!;
      expect((onServer as LiveElement).revision, moved.revision);
      expect(onServer.sortIndex, under.sortIndex);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a change refused twice that the player changes again while its undo '
      'waits is left on the canvas, and the next save saves it', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final texts = editor.container.read(textProvider.notifier);
      final ownership = editor.container.read(storeOwnedProvider.notifier);
      int refusals() => [
            for (final report in ownership.handoverReports)
              if (report.contains('INVALID_PAYLOAD')) report,
          ].length;
      var editedAgain = false;
      final listening = editor.container.listen(
        remoteEditorSnapshotProvider,
        (_, __) {
          if (editedAgain || refusals() < 2) return;
          editedAgain = true;
          texts.commitText('t', 'short');
        },
      );
      texts.addText(
        PlacedText(id: 't', position: const Offset(50, 60))
          ..text = 'x' * (950 * 1024),
      );
      world.settle(const Duration(seconds: 30));
      listening.close();

      expect(editedAgain, isTrue);
      expect(_undoneReports(), isEmpty);
      final shown = editor.container
          .read(textProvider)
          .where((text) => text.id == 't')
          .single;
      expect(shown.text, 'short');
      editor.expectSaved();
      final stored = editor.storeElement('t');
      expect(stored, isA<LiveElement>());
      expect(
        (stored! as LiveElement).payload.data.toJson()['text'],
        'short',
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item deleted after its drag was held for the player, before the '
      'held answer was redrawn, is refused twice, undone and told, and the '
      'page\'s later edits save', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.pressOffCanvas();
      editor.teammateSeen((world) => world.teammateMoves(1));
      final theirs = editor.storePosition('a1');
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      expect(editor.heldForPlayer(world), hasLength(1));

      editor.edit((agents) => agents.removeAgent('a1'));
      world.settle(const Duration(seconds: 5));
      expect(_storeReports(), contains(contains('revision_mismatch')));
      editor.releaseOffCanvas();
      editor.placeHeld(_agent('c', const Offset(70, 80)));
      editor.letGo();
      world.settle(const Duration(seconds: 30));

      expect(editor.storeElement('c'), isA<LiveElement>());
      editor.expectSaved();
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), greaterThanOrEqualTo(2));
      expect(editor.agentAt('a1'), theirs);
      expect(editor.storeElement('a1'), isA<LiveElement>());
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an oversized add refused twice is undone and told, and nothing the '
      'store does not hold is left on the canvas looking saved', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.container.read(textProvider.notifier).addText(
            PlacedText(id: 't', position: const Offset(50, 60))
              ..text = 'x' * (950 * 1024),
          );
      world.settle(const Duration(seconds: 30));
      editor.placeHeld(_agent('c', const Offset(70, 80)));
      editor.letGo();
      world.settle(const Duration(seconds: 30));

      expect(editor.storeElement('c'), isA<LiveElement>());
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), 2);
      expect(
        [for (final text in editor.container.read(textProvider)) text.id],
        isNot(contains('t')),
      );
      expect(editor.storeElement('t'), isNull);
      editor.expectSaved();
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an add undone after two refusals has left the canvas by the time its '
      'toast shows, so no later edit is built on a row the store does not '
      'hold', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final shownAtTheToast = <List<String>>[];
      final listening = appProviderContainer.listen(
        inAppDebugProvider,
        (_, __) {
          if (_undoneReports().length != shownAtTheToast.length + 1) return;
          shownAtTheToast.add([
            for (final text in editor.container.read(textProvider)) text.id,
          ]);
        },
      );
      editor.container.read(textProvider.notifier).addText(
            PlacedText(id: 't', position: const Offset(50, 60))
              ..text = 'x' * (950 * 1024),
          );
      world.settle(const Duration(seconds: 30));
      listening.close();

      expect(shownAtTheToast, [<String>[]]);
      expect(_refusalsBeforeTheUndo(), 2);
      editor.expectSaved();
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a change refused twice while a page switch is under way keeps the '
      'player on the page and says so, the next handover undoes it, and the '
      'page then saves', () {
    inWorld((world) {
      world.secondPageOnServer();
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final otherPage = [
        for (final page in world.server.rows[strategyId]!.pages)
          if (page case LivePage(publicId: final id) when id != pageId) id,
      ].single;
      final drawn = editor.storeElement('a1')! as LiveElement;
      final seen = world.seenNow();
      editor.container.read(agentProvider.notifier).removeAgent('a1');
      editor.storeTakesBeforeTheCanvas(
        seen,
        [World.moveOf(drawn, 1, 'teammate-move')],
      );
      unawaited(editor.container
          .read(strategyPageSessionProvider.notifier)
          .setActivePageAnimated(
            otherPage,
            direction: PageTransitionDirection.forward,
          ));
      world.settle(const Duration(seconds: 5));

      expect(editor.shownPage, pageId);
      expect(
        [
          for (final entry in appProviderContainer.read(inAppDebugProvider))
            if (entry.source == 'strategy_page_session') entry.message,
        ],
        contains(contains('staying on it')),
      );
      expect(editor.switchNotices, hasLength(1));
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), greaterThanOrEqualTo(2));
      expect(editor.agents, contains('a1'));
      editor.expectSaved();

      editor.placeHeld(_agent('x', const Offset(70, 80)));
      editor.letGo();
      world.settle(const Duration(seconds: 30));
      expect(editor.storeElement('x'), isA<LiveElement>());
      editor.expectSaved();
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a change refused twice while a page switch is under way, with no store '
      'update after it, is undone once the switch stays, and the next press '
      'leaves the page', () {
    inWorld((world) {
      world.secondPageOnServer();
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final otherPage = [
        for (final page in world.server.rows[strategyId]!.pages)
          if (page case LivePage(publicId: final id) when id != pageId) id,
      ].single;
      world.connection = null;
      world.settle();
      final drawn = editor.storeElement('a1')! as LiveElement;
      final seen = world.seenNow();
      editor.container.read(agentProvider.notifier).removeAgent('a1');
      editor.storeTakesBeforeTheCanvas(
        seen,
        [World.moveOf(drawn, 1, 'teammate-move')],
      );
      final session =
          editor.container.read(strategyPageSessionProvider.notifier);
      unawaited(session.setActivePageAnimated(
        otherPage,
        direction: PageTransitionDirection.forward,
      ));
      world.settle(const Duration(seconds: 5));

      expect(editor.shownPage, pageId);
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), greaterThanOrEqualTo(2));
      expect(editor.agents, contains('a1'));
      editor.expectSaved();

      unawaited(session.setActivePageAnimated(
        otherPage,
        direction: PageTransitionDirection.forward,
      ));
      world.settle(const Duration(seconds: 5));
      expect(editor.shownPage, otherPage);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a side toggle refused twice because a teammate deleted its page never '
      'draws another page\'s side under its page and counts it as saved', () {
    inWorld((world) {
      world.secondPageOnServer();
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final strategy = world.rowOf((content) => content.strategy);
      bool saved(StrategySaveState state) =>
          state.storeOwned?.canvasAheadOfStore == false && !state.isDirty;
      final savedOn = <String?>[];
      final listening = editor.container.listen(
        strategySaveStateProvider,
        (before, now) {
          if (saved(now) && (before == null || !saved(before))) {
            savedOn.add(editor.shownPage);
          }
        },
      );
      final seen = world.seenNow();
      unawaited(editor.strategies.switchSide(allPages: false));
      editor.storeTakesBeforeTheCanvas(seen, [
        store.PageDeleteOp(
          opId: 'teammate-deletes-page',
          pagePublicId: pageId,
          expectedStrategyRevision:
              (strategy.toJson()! as Map)['revision']! as int,
        ),
      ]);
      world.settle(const Duration(seconds: 5));
      listening.close();

      expect(
        editor.container.read(storeOwnedProvider.notifier).handoverReports,
        contains(contains('PAGE_DELETED')),
      );
      expect(savedOn, isNot(contains(pageId)));
      expect(_undoneReports(), isEmpty);
      editor.dispose();
    }, addStrategy: false);
  });

  group('the place of a text the player did not move', () {
    void placeTexts(_Editor editor, List<String> ids) {
      final texts = editor.container.read(textProvider.notifier);
      for (final (n, id) in ids.indexed) {
        texts.addText(PlacedText(
          id: id,
          position: Offset(50.0 + 100 * n, 60),
          sizeVersion: PlacedText.currentSizeVersion,
        ));
      }
      editor.world.settle(const Duration(seconds: 30));
    }

    void teammateBringsToTheFront(_Editor editor, List<String> ids) {
      for (final id in ids) {
        editor.teammateSeen((world) {
          final rows = world.server.rows[strategyId]!;
          final top = [
            for (final row in rows.elements)
              if (row is LiveElement) row.sortIndex,
          ].reduce(max);
          final onServer = rows.element(id)! as LiveElement;
          world.server.teammate(
            strategyId,
            store.ElementPatchOp(
              opId: 'teammate-fronts-$id-${onServer.revision}',
              elementPublicId: id,
              expectedElementRevision: onServer.revision,
              payload: onServer.payload,
              sortIndex: top + 1,
            ),
          );
        });
      }
    }

    Completer<void> holdTheTurn(_Editor editor) {
      final busy = Completer<void>();
      unawaited(editor.container
          .read(storeOwnedProvider.notifier)
          .inTurn(() => busy.future));
      return busy;
    }

    void retype(_Editor editor, String id, String text) =>
        editor.container.read(textProvider.notifier).commitText(id, text);

    List<String> canvasOrderOf(_Editor editor, List<String> ids) => [
          for (final text in editor.container.read(textProvider))
            if (ids.contains(text.id)) text.id,
        ];

    Map<String, int> placesIn(World world, List<String> ids) => {
          for (final row in world.server.rows[strategyId]!.elements)
            if (row is LiveElement && ids.contains(row.publicId))
              row.publicId: row.sortIndex,
        };

    List<String> storeOrderOf(World world, List<String> ids) =>
        (placesIn(world, ids).entries.toList()
              ..sort((a, b) => a.value.compareTo(b.value)))
            .map((entry) => entry.key)
            .toList();

    Map<String, int>? placesTheDrawReads(_Editor editor, List<String> ids) =>
        switch (editor.container
            .read(remoteEditorSnapshotProvider)
            .valueOrNull
            ?.elementsByPage[pageId]) {
          final rows? => {
              for (final row in rows)
                if (ids.contains(row.publicId)) row.publicId: row.sortIndex,
            },
          null => null,
        };

    Set<String> undoneRowsOf(List<String> reports) => {
          for (final report in reports)
            if (RegExp(r'undid element (\S+), refused').firstMatch(report)
                case final undid?)
              undid.group(1)!,
        };

    Set<String> rowsThatRose(List<String> before, List<String> after) => {
          for (final (at, row) in before.indexed)
            if (before
                .skip(at + 1)
                .any((over) => after.indexOf(over) < after.indexOf(row)))
              row,
        };

    Set<String> heldAsConflict(World world) => {
          for (final entry in world.cloud().queue.entries)
            if (entry case store.PendingOp(:final op)
                when world.cloud().views[entry.id]?.state is NeedsUser)
              if (op
                  case store.ElementPatchOp(:final elementPublicId) ||
                      store.ElementReorderOp(:final elementPublicId))
                elementPublicId,
        };

    ({
      List<
          ({
            List<String> canvas,
            Map<String, int>? places,
            Set<String> recorded,
            Set<String> rose,
            Set<String> undone,
            bool ahead,
          })> draws,
      void Function() stop,
    }) ordersAtEachDraw(_Editor editor, List<String> ids, Set<String> rose) {
      final undoneReports = <String>[];
      final reports = appProviderContainer.listen(
        inAppDebugProvider,
        (before, after) {
          if (after.isEmpty || identical(after.last, before?.lastOrNull)) {
            return;
          }
          if (after.last.source == 'strategy_page_source:store' &&
              after.last.message.contains('undid')) {
            undoneReports.add(after.last.message);
          }
        },
      );
      final seen = <({
        List<String> canvas,
        Map<String, int>? places,
        Set<String> recorded,
        Set<String> rose,
        Set<String> undone,
        bool ahead,
      })>[];
      editor.container.listen(
        strategyPageSessionProvider.select((session) => session.isApplyingPage),
        (before, applying) {
          if (applying && before == false) {
            seen.add((
              canvas: canvasOrderOf(editor, ids),
              places: placesTheDrawReads(editor, ids),
              recorded: {
                ...editor.container
                    .read(activePageLiveSyncProvider.notifier)
                    .restackedOn(pageId),
              },
              rose: {...rose},
              undone: undoneRowsOf(undoneReports),
              ahead: editor.saveState.storeOwned?.canvasAheadOfStore ?? false,
            ));
          }
          if (!applying && before == true && !seen.last.ahead) rose.clear();
        },
      );
      return (draws: seen, stop: reports.close);
    }

    Set<String> theRowsTheTestRestacked(
      Set<String> rose, {
      required String? refusedRow,
      required Set<String> undone,
    }) =>
        {
          for (final row in rose)
            if (row != refusedRow || !undone.contains(row)) row,
        };

    String? theRestackedRowsKeepTheirOrderAboveTheRowsBeneathThatBothHold(
      List<String> canvas,
      Map<String, int> places,
      Iterable<String> restacked, {
      required Set<String> teammateMovedNotDrawn,
    }) {
      for (final row in restacked) {
        final at = canvas.indexOf(row);
        final place = places[row];
        if (at < 0 || place == null) continue;
        for (final beneath in canvas.take(at)) {
          if (teammateMovedNotDrawn.contains(beneath)) continue;
          if (places[beneath] case final under? when under >= place) {
            return '$beneath:$under is beneath $row:$place on the canvas '
                'but not in the store (canvas $canvas)';
          }
        }
      }
      return null;
    }

    List<Map<String, int>> storeAtEachApply(
      _Editor editor,
      World world,
      List<String> ids,
    ) {
      final seen = <Map<String, int>>[];
      editor.container.listen(
        strategyPageSessionProvider.select((session) => session.isApplyingPage),
        (before, applying) {
          if (applying && before == false) seen.add(placesIn(world, ids));
        },
      );
      return seen;
    }

    void expectNoSharedPlace(World world) {
      final places = [
        for (final row in world.server.rows[strategyId]!.elements)
          if (row is LiveElement) row.sortIndex,
      ];
      expect(places.toSet(), hasLength(places.length),
          reason: 'two rows on the page share a place: $places');
    }

    for (final runs in const [20, 200]) {
      test(
          '$runs saves with a teammate\'s reorder landing while the '
          'canvas is ahead, and a refused or landed edit taking one text\'s '
          'base from the store, name the place of no text the player did not '
          'move, and leave the canvas stacked as the server holds it', () {
        final random = Random(1077);
        final named = <String>[];
        for (var run = 0; run < runs; run++) {
          inWorld((world) {
            final editor = _Editor.over(world);
            expect(editor.open(), isTrue);
            final ids = [
              for (var n = 0; n < 3 + random.nextInt(4); n++) 't$n',
            ];
            placeTexts(editor, ids);
            List<String> some(int most) => ([...ids]..shuffle(random))
                .take(random.nextInt(most + 1))
                .toList();
            final moved = some(2);
            final fronted = some(ids.length);
            if (fronted.isEmpty) fronted.add(ids[random.nextInt(ids.length)]);
            final refused = random.nextBool();
            final touched = ids[random.nextInt(ids.length)];
            final later = ids[random.nextInt(ids.length)];

            final actions = editor.container.read(actionProvider.notifier);
            final rose = <String>{};
            final (:draws, :stop) = ordersAtEachDraw(editor, ids, rose);
            void watchingWhatRises(void Function() step) {
              final before = canvasOrderOf(editor, ids);
              step();
              rose.addAll(rowsThatRose(before, canvasOrderOf(editor, ids)));
            }

            void moveThem() {
              for (final id in moved) {
                watchingWhatRises(() => editor.container
                    .read(textProvider.notifier)
                    .updatePosition(Offset(400, 300.0 + id.hashCode % 50), id));
              }
            }

            void undoAndMaybeRedo() {
              if (moved.isEmpty || random.nextBool()) return;
              watchingWhatRises(actions.undoAction);
              if (random.nextBool()) watchingWhatRises(actions.redoAction);
            }

            final int from;
            late final int drawsBefore;
            var teammateMovedNotDrawn = <String>{};
            if (random.nextInt(3) == 0) {
              moveThem();
              world.settle(const Duration(seconds: 30));
              teammateBringsToTheFront(editor, fronted);
              world.settle(const Duration(seconds: 30));
              from = world.server.calls.length;
              drawsBefore = draws.length;
              undoAndMaybeRedo();
              world.settle(const Duration(seconds: 30));
            } else {
              final busy = holdTheTurn(editor);
              moveThem();
              undoAndMaybeRedo();
              retype(editor, touched,
                  refused ? 'x' * (950 * 1024) : 'the player retypes $touched');
              world.async.flushMicrotasks();
              teammateBringsToTheFront(editor, fronted);
              from = world.server.calls.length;
              drawsBefore = draws.length;
              teammateMovedNotDrawn = {...fronted};
              busy.complete();
              world.settle(const Duration(seconds: 30));
            }
            retype(editor, later, 'the player retypes $later again');
            world.settle(const Duration(seconds: 30));
            final places = [
              for (final row in world.server.rows[strategyId]!.elements)
                if (row is LiveElement) row.sortIndex,
            ];
            if (places.toSet().length != places.length) {
              named.add('run $run: two rows share a place: $places');
            }
            final firstDraw =
                draws.skip(drawsBefore).where((draw) => !draw.ahead).firstOrNull;
            if (firstDraw == null) {
              named.add('run $run: no draw came after the saves landed');
            } else {
              final restacked = theRowsTheTestRestacked(
                firstDraw.rose,
                refusedRow: refused ? touched : null,
                undone: firstDraw.undone,
              );
              final heldBack = heldAsConflict(world);
              if (heldBack.isNotEmpty &&
                  !editor.toldOf(const HeldChangedMeanwhileFace())) {
                named.add('run $run: $heldBack held as a conflict with no '
                    'word to the player');
              }
              if (!setEquals(firstDraw.recorded, restacked)) {
                named.add('run $run: before the first draw after the saves '
                    'landed, the app records ${firstDraw.recorded} as restacked '
                    'where the test restacked $restacked; moved $moved, '
                    'teammate fronted $fronted');
              }
              if (firstDraw.places case final places?) {
                if (theRestackedRowsKeepTheirOrderAboveTheRowsBeneathThatBothHold(
                  firstDraw.canvas,
                  places,
                  restacked.difference(heldBack),
                  teammateMovedNotDrawn: teammateMovedNotDrawn,
                )
                    case final broken?) {
                  named.add('run $run: before the first draw after the saves '
                      'landed, $broken; moved $moved, teammate fronted '
                      '$fronted');
                }
              } else {
                named.add('run $run: the first draw after the saves landed '
                    'had no store read of the page');
              }
            }

            final strays = [
              for (final id in _placesNamed(world.server.calls.skip(from)))
                if (!moved.contains(id)) id,
            ];
            final shown = [
              for (final text in editor.container.read(textProvider)) text.id,
            ];
            final stored = [
              for (final row
                  in world.server.rows[strategyId]!.elements
                      .whereType<LiveElement>()
                      .where((row) => ids.contains(row.publicId))
                      .toList()
                    ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
                row.publicId,
            ];
            if (strays.isNotEmpty || !listEquals(shown, stored)) {
              named.add('run $run: ${refused ? 'refused' : 'landed'} $touched, '
                  'moved $moved, teammate fronted $fronted, named $strays, '
                  'canvas $shown, server $stored');
            }
            stop();
            editor.dispose();
          }, addStrategy: false);
        }
        expect(named, isEmpty);
      },
          tags: runs > 20 ? 'stress' : null,
          timeout: const Timeout(Duration(minutes: 10)));
    }

    Set<String> restacked(_Editor editor) => editor.container
        .read(activePageLiveSyncProvider.notifier)
        .restackedOn(pageId);

    void drawnAgain(_Editor editor) {
      editor.world.settle(const Duration(seconds: 30));
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .redrawFromStore();
      editor.world.settle(const Duration(seconds: 30));
      expect(restacked(editor), isEmpty, reason: 'a draw clears the record');
    }

    _Editor drawnWithTexts(World world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      placeTexts(editor, ['a', 'b', 'c']);
      drawnAgain(editor);
      return editor;
    }

    test(
        'limit, #1084: a text brought to the front and saved while the '
        'player presses, then a teammate\'s front read but not drawn, is '
        'placed again by an edit that restacks nothing', () {
      inWorld((world) {
        final editor = drawnWithTexts(world);
        editor.container
            .read(textProvider.notifier)
            .updatePosition(const Offset(400, 300), 'a');
        editor.pressOffCanvas();
        world.settle(const Duration(seconds: 30));
        expect(placesIn(world, ['a']), {'a': 4});
        teammateBringsToTheFront(editor, ['b']);
        world.settle(const Duration(seconds: 30));
        final from = world.server.calls.length;
        retype(editor, 'c', 'the player retypes c');
        editor.releaseOffCanvas();

        expect(editor.serverText('c'), 'the player retypes c');
        expect(_placesNamed(world.server.calls.skip(from)), ['a']);
        expect(placesIn(world, ['a', 'b', 'c']), {'a': 6, 'b': 5, 'c': 3});
        editor.dispose();
      }, addStrategy: false);
    });

    Set<String> just(Set<String> ids, Set<String> added) => ids;
    Set<String> theNewOnes(Set<String> ids, Set<String> added) => added;
    final localActions = <String,
        (
      void Function(_Editor),
      Set<String> Function(Set<String> named, Set<String> added),
      Set<String>,
    )>{
      'a move': (
        (editor) => editor.container
            .read(textProvider.notifier)
            .updatePosition(const Offset(400, 300), 'a'),
        just,
        {'a'},
      ),
      'a group drag': (
        (editor) => editor.container
            .read(canvasSelectionProvider.notifier)
            .moveItems({'a', 'b'}, const Offset(10, 0)),
        just,
        {'a', 'b'},
      ),
      'a new item': (
        (editor) =>
            editor.container.read(textProvider.notifier).addText(PlacedText(
                  id: 'd',
                  position: const Offset(500, 60),
                  sizeVersion: PlacedText.currentSizeVersion,
                )),
        just,
        {'d'},
      ),
      'a duplicate': (
        (editor) =>
            editor.container.read(agentProvider.notifier).duplicateAgentAt(
                  sourceId: 'a1',
                  position: const Offset(300, 300),
                ),
        theNewOnes,
        const {},
      ),
      'a paste': (
        (editor) {
          editor.container.read(canvasSelectionProvider.notifier).selectAll();
          editor.container.read(canvasClipboardProvider.notifier).copySelection(
                (ids) => Future.value({for (final id in ids.keys) id: null}),
              );
          unawaited(
              editor.container.read(canvasClipboardProvider.notifier).paste());
        },
        theNewOnes,
        const {},
      ),
    };

    for (final MapEntry(key: action, value: (run, expected, named))
        in localActions.entries) {
      test('$action records exactly what it brought to the front', () {
        inWorld((world) {
          final editor = drawnWithTexts(world);
          Set<String> shown() => {
                for (final text in editor.container.read(textProvider)) text.id,
                for (final agent in editor.container.read(agentProvider))
                  agent.id,
              };
          final before = shown();
          final busy = holdTheTurn(editor);

          run(editor);
          world.async.flushMicrotasks();

          final added = shown().difference(before);
          expect(restacked(editor), expected(named, added));
          expect(restacked(editor), isNotEmpty);
          busy.complete();
          world.settle(const Duration(seconds: 30));
          editor.dispose();
        }, addStrategy: false);
      });
    }

    final undoneOrRedone =
        <String, (void Function(_Editor), void Function(_Editor), Set<String>)>{
      'an undo of a delete': (
        (editor) => editor.container
            .read(textProvider.notifier)
            .removeTextAsAction('b'),
        (editor) => editor.container.read(actionProvider.notifier).undoAction(),
        {'b'},
      ),
      'a redo of an add': (
        (editor) {
          editor.container.read(textProvider.notifier).addText(PlacedText(
                id: 'd',
                position: const Offset(500, 60),
                sizeVersion: PlacedText.currentSizeVersion,
              ));
          editor.world.settle(const Duration(seconds: 30));
          editor.container.read(actionProvider.notifier).undoAction();
        },
        (editor) => editor.container.read(actionProvider.notifier).redoAction(),
        {'d'},
      ),
      'an undo of a bulk clear': (
        (editor) =>
            editor.container.read(actionProvider.notifier).clearAllAsAction(),
        (editor) => editor.container.read(actionProvider.notifier).undoAction(),
        {'a', 'b', 'c', 'a1'},
      ),
    };

    for (final MapEntry(key: action, value: (first, then, expected))
        in undoneOrRedone.entries) {
      test('$action records exactly what it brought back to the front', () {
        inWorld((world) {
          final editor = drawnWithTexts(world);
          first(editor);
          drawnAgain(editor);

          final busy = holdTheTurn(editor);
          then(editor);
          world.async.flushMicrotasks();

          expect(restacked(editor), expected);
          busy.complete();
          world.settle(const Duration(seconds: 30));
          editor.dispose();
        }, addStrategy: false);
      });
    }

    for (final (step, undo) in [('an undo', true), ('a redo', false)]) {
      test('$step of a move leaves the order and no restacked row', () {
        inWorld((world) {
          final editor = drawnWithTexts(world);
          editor.container
              .read(textProvider.notifier)
              .updatePosition(const Offset(400, 300), 'a');
          if (!undo) {
            world.settle(const Duration(seconds: 30));
            editor.container.read(actionProvider.notifier).undoAction();
          }
          drawnAgain(editor);
          List<String> shown() =>
              [for (final text in editor.container.read(textProvider)) text.id];
          final order = shown();
          final busy = holdTheTurn(editor);

          final actions = editor.container.read(actionProvider.notifier);
          undo ? actions.undoAction() : actions.redoAction();
          world.async.flushMicrotasks();

          expect(shown(), order);
          expect(restacked(editor), isEmpty);
          busy.complete();
          world.settle(const Duration(seconds: 30));
          editor.dispose();
        }, addStrategy: false);
      });
    }

    test(
        'a move undone after a teammate\'s add was drawn above it leaves the '
        'canvas stacked as the store holds it', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        placeTexts(editor, ['p', 'q']);
        List<String> shown() => [
              for (final text in editor.container.read(textProvider))
                if (['p', 'q', 's'].contains(text.id)) text.id,
            ];
        List<String> stored() => [
              for (final row in world.server.rows[strategyId]!.elements
                  .whereType<LiveElement>()
                  .where((row) => ['p', 'q', 's'].contains(row.publicId))
                  .toList()
                ..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
                row.publicId,
            ];
        editor.container
            .read(textProvider.notifier)
            .updatePosition(const Offset(400, 300), 'p');
        world.settle(const Duration(seconds: 30));
        expect(stored(), ['q', 'p']);
        editor.teammateSeen((world) {
          final rows = world.server.rows[strategyId]!;
          final q = rows.element('q')! as LiveElement;
          final top = [
            for (final row in rows.elements)
              if (row is LiveElement) row.sortIndex,
          ].reduce(max);
          world.server.teammate(
            strategyId,
            store.ElementAddOp(
              opId: 'teammate-adds-s',
              elementPublicId: 's',
              pagePublicId: pageId,
              payload: store.ElementPayload(
                kind: q.payload.kind,
                payloadVersion: q.payload.payloadVersion,
                data: {...q.payload.data.toJson(), 'id': 's'},
              ),
              sortIndex: top + 1,
            ),
          );
        });
        world.settle(const Duration(seconds: 30));
        expect(shown(), ['q', 'p', 's']);
        expect(restacked(editor), isEmpty);
        final from = world.server.calls.length;

        editor.container.read(actionProvider.notifier).undoAction();
        world.settle(const Duration(seconds: 30));

        printOnFailure('named ${_placesNamed(world.server.calls.skip(from))}');
        expect(shown(), stored());
        expect(_placesNamed(world.server.calls.skip(from)), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test('a teammate\'s change the canvas takes leaves no restacked row', () {
      inWorld((world) {
        final editor = drawnWithTexts(world);
        teammateBringsToTheFront(editor, ['a', 'b']);
        world.settle(const Duration(seconds: 30));
        expect(
          [for (final text in editor.container.read(textProvider)) text.id],
          ['c', 'a', 'b'],
        );
        expect(restacked(editor), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test('opening a page and switching back to one leave no restacked row',
        () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(restacked(editor), isEmpty);
        editor.switchTo('p2');
        editor.switchTo(pageId);
        expect(restacked(editor), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a refused edit undone after the player brought two texts to the '
        'front, while a teammate brought it to the front, comes back below '
        'them, and the store stacks them as the canvas does (run 189)', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        placeTexts(editor, ['t0', 't1', 't2', 't3', 't4']);
        final applied =
            storeAtEachApply(editor, world, ['t0', 't1', 't2', 't3', 't4']);
        int place(String id) =>
            (editor.storeElement(id)! as LiveElement).sortIndex;
        expect([
          for (final id in ['t0', 't1', 't2', 't3', 't4']) place(id)
        ], [
          1,
          2,
          3,
          4,
          5
        ]);
        final busy = holdTheTurn(editor);
        for (final id in ['t0', 't1']) {
          editor.container
              .read(textProvider.notifier)
              .updatePosition(const Offset(400, 300), id);
        }
        retype(editor, 't3', 'x' * (950 * 1024));
        world.async.flushMicrotasks();
        teammateBringsToTheFront(editor, ['t3']);
        final from = world.server.calls.length;
        busy.complete();
        world.settle(const Duration(seconds: 30));

        expect(_undoneReports(), hasLength(1));
        expect(restacked(editor), isNot(contains('t3')),
            reason: 'the restore is not the player\'s');
        expect(
          [for (final text in editor.container.read(textProvider)) text.id],
          ['t2', 't4', 't3', 't0', 't1'],
        );
        expect(
          {
            for (final id in ['t3', 't0', 't1']) id: place(id)
          },
          {'t3': 6, 't0': 7, 't1': 8},
        );
        expect(
            _placesNamed(world.server.calls.skip(from)).toSet(), {'t0', 't1'});
        expect(applied,
            isNot(contains(equals(placesIn(world, ['t0', 't1', 't2', 't3', 't4'])))),
            reason: 'nothing was drawn after the saves landed');
        expectNoSharedPlace(world);
        editor.dispose();
      }, addStrategy: false);
    });


    for (final (name, ids, refused, fronted) in [
      (
        'a text brought to the front while a refused edit waits, and saved '
        'after it comes back under a teammate\'s front, goes above it',
        ['a', 'b', 'c'],
        'c',
        ['a'],
      ),
      (
        'a text brought to the front while a refused edit waits, with a '
        'teammate fronting two others, takes a place no other row holds',
        ['a', 'b', 'c', 'd'],
        'a',
        ['a', 'c'],
      ),
    ]) {
      test(name, () {
        inWorld((world) {
          final editor = _Editor.over(world);
          expect(editor.open(), isTrue);
          placeTexts(editor, ids);
          final applied = storeAtEachApply(editor, world, ids);
          final busy = holdTheTurn(editor);
          editor.container
              .read(textProvider.notifier)
              .updatePosition(const Offset(400, 300), 'b');
          retype(editor, refused, 'x' * (950 * 1024));
          world.async.flushMicrotasks();
          teammateBringsToTheFront(editor, fronted);
          final from = world.server.calls.length;
          busy.complete();
          world.settle(const Duration(seconds: 30));

          expect(_undoneReports(), hasLength(1));
          expect(_placesNamed(world.server.calls.skip(from)), ['b']);
          expect(storeOrderOf(world, ids).last, 'b');
          expect(applied, isNot(contains(equals(placesIn(world, ids)))),
              reason: 'nothing was drawn after the saves landed');
          expect(canvasOrderOf(editor, ids), storeOrderOf(world, ids));
          expectNoSharedPlace(world);
          editor.dispose();
        }, addStrategy: false);
      });
    }

    test(
        'two texts brought to the front, once saved, are not placed again by '
        'a later save on the page', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        const ids = ['a', 'b', 'c', 'd', 'e'];
        placeTexts(editor, ids);
        final texts = editor.container.read(textProvider.notifier);
        texts
          ..updatePosition(const Offset(400, 300), 'b')
          ..updatePosition(const Offset(400, 310), 'e');
        world.settle(const Duration(seconds: 30));
        expect(
          {for (final id in ['b', 'e']) id: placesIn(world, ids)[id]},
          {'b': 6, 'e': 7},
        );
        final from = world.server.calls.length;

        retype(editor, 'c', 'the player retypes c');
        world.settle(const Duration(seconds: 30));

        expect(_placesNamed(world.server.calls.skip(from)), isEmpty);
        expect(world.server.calls.skip(from), isNotEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a restack built over a read of the page that trails the store lands '
        'as if made at the same moment as the teammate\'s restack', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        const ids = ['a', 'b', 'c'];
        placeTexts(editor, ids);
        final trailing =
            editor.container.read(remoteEditorSnapshotProvider).requireValue!;
        final busy = holdTheTurn(editor);
        editor.container
            .read(textProvider.notifier)
            .updatePosition(const Offset(400, 300), 'a');
        teammateBringsToTheFront(editor, ['b', 'c']);
        expect(placesIn(world, ids), {'a': 1, 'b': 4, 'c': 5});

        final batch =
            editor.container.read(activePageLiveSyncProvider.notifier).storeBatch(
                  strategyPublicId: strategyId,
                  pageId: pageId,
                  canvas: readCanvas(editor.container.read(_refOf), strategyId,
                      pageId) as CanvasOf,
                  storeRead: trailing,
                );

        expect(
          [
            for (final edit in batch!.edits)
              if (edit.op case ElementPatchOp(:final elementPublicId, :final sortIndex))
                (elementPublicId, sortIndex),
          ],
          [('a', 4)],
        );
        busy.complete();
        world.settle(const Duration(seconds: 30));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'after a refused edit is undone, the next save names the place of no '
        'text the player did not move', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        placeTexts(editor, ['a', 'b', 'c']);
        final busy = holdTheTurn(editor);
        retype(editor, 'a', 'x' * (950 * 1024));
        world.async.flushMicrotasks();
        teammateBringsToTheFront(editor, ['a', 'b']);
        final from = world.server.calls.length;
        busy.complete();
        world.settle(const Duration(seconds: 30));
        retype(editor, 'c', 'the player retypes c');
        world.settle(const Duration(seconds: 30));

        expect(_undoneReports(), hasLength(1));
        expect(editor.serverText('c'), 'the player retypes c');
        expect(_placesNamed(world.server.calls.skip(from)), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'after an edit lands with a teammate\'s reorder around it, the next '
        'save names the place of no text the player did not move', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        placeTexts(editor, ['a', 'b', 'c']);
        final busy = holdTheTurn(editor);
        retype(editor, 'a', 'the player retypes a');
        world.async.flushMicrotasks();
        teammateBringsToTheFront(editor, ['a', 'b']);
        final from = world.server.calls.length;
        busy.complete();
        world.settle(const Duration(seconds: 30));
        retype(editor, 'c', 'the player retypes c');
        world.settle(const Duration(seconds: 30));
        editor.releaseOffCanvas();

        expect(editor.serverText('c'), 'the player retypes c');
        expect(_placesNamed(world.server.calls.skip(from)), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'after an edit that landed in doubt is settled by a reopen with a '
        'teammate\'s reorder around it, the next save names the place of no '
        'text the player did not move', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        placeTexts(editor, ['a', 'b', 'c']);
        editor.pressOffCanvas();
        world.lease.landsInDoubtNext = 1;
        retype(editor, 'a', 'the player retypes a');
        world.settle(const Duration(seconds: 5));
        teammateBringsToTheFront(editor, ['a', 'b']);
        final from = world.server.calls.length;
        final reopened = editor.reopen(storage);
        retype(editor, 'c', 'the player retypes c');
        reopened.settle(const Duration(seconds: 30));
        editor.releaseOffCanvas();

        expect(editor.serverText('c'), 'the player retypes c');
        expect(_placesNamed(world.server.calls.skip(from)), isEmpty);
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });
  });

  test(
      'a text made too big and refused, while a teammate brings two texts to '
      'the front, sends nothing for the text neither of them touched', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final texts = editor.container.read(textProvider.notifier);
      for (final (id, dx) in [('a', 50.0), ('b', 150.0), ('c', 250.0)]) {
        texts.addText(PlacedText(
          id: id,
          position: Offset(dx, 60),
          sizeVersion: PlacedText.currentSizeVersion,
        ));
      }
      world.settle(const Duration(seconds: 30));
      int place(String id) =>
          (editor.storeElement(id)! as LiveElement).sortIndex;
      final before = {
        for (final id in ['a', 'b', 'c']) id: place(id)
      };
      final top = [
        for (final row in world.server.rows[strategyId]!.elements)
          if (row is LiveElement) row.sortIndex,
      ].reduce((a, b) => a > b ? a : b);

      final busy = Completer<void>();
      unawaited(editor.container
          .read(storeOwnedProvider.notifier)
          .inTurn(() => busy.future));
      texts.commitText('a', 'x' * (950 * 1024));
      world.async.flushMicrotasks();
      for (final (n, id) in [(1, 'a'), (2, 'b')]) {
        editor.teammateSeen((world) {
          final onServer =
              world.server.rows[strategyId]!.element(id)! as LiveElement;
          world.server.teammate(
            strategyId,
            store.ElementPatchOp(
              opId: 'teammate-fronts-$id',
              elementPublicId: id,
              expectedElementRevision: onServer.revision,
              payload: onServer.payload,
              sortIndex: top + n,
            ),
          );
        });
      }
      final from = world.server.calls.length;
      busy.complete();
      world.settle(const Duration(seconds: 30));

      final sentForC = [
        for (final call in world.server.calls.skip(from))
          for (final op in call.ops)
            if (op case store.ElementPatchOp(elementPublicId: 'c')) op,
      ];
      printOnFailure('before $before, store after '
          '${{
        for (final id in ['a', 'b', 'c']) id: place(id)
      }}, '
          'sent for c ${[for (final op in sentForC) op.toJson()]}');
      expect(_undoneReports(), hasLength(1));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
      expect(sentForC, isEmpty);
      expect(place('c'), before['c']);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a text made too big and undone while the player adds a text above it '
      'goes back below the new text, and the save after the undo sends only '
      'the new text', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final texts = editor.container.read(textProvider.notifier);
      texts.addText(PlacedText(
        id: 'a',
        position: const Offset(50, 60),
        sizeVersion: PlacedText.currentSizeVersion,
      ));
      world.settle(const Duration(seconds: 30));
      final saved = editor.storeElement('a')! as LiveElement;
      final ownership = editor.container.read(storeOwnedProvider.notifier);
      int refusals() => [
            for (final report in ownership.handoverReports)
              if (report.contains('INVALID_PAYLOAD')) report,
          ].length;
      var added = false;
      final listening = editor.container.listen(
        remoteEditorSnapshotProvider,
        (_, __) {
          if (added || refusals() < 2) return;
          added = true;
          texts.addText(PlacedText(
            id: 'b',
            position: const Offset(55, 65),
            sizeVersion: PlacedText.currentSizeVersion,
          ));
        },
      );
      texts.commitText('a', 'x' * (950 * 1024));
      world.settle(const Duration(seconds: 30));
      listening.close();

      expect(added, isTrue);
      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), 2);
      editor.expectSaved();
      expect(
        [for (final text in editor.container.read(textProvider)) text.id],
        ['a', 'b'],
      );
      final stored = editor.storeElement('a')! as LiveElement;
      expect(stored.revision, saved.revision);
      expect(stored.sortIndex, saved.sortIndex);
      expect(
        (editor.storeElement('b')! as LiveElement).sortIndex,
        greaterThan(saved.sortIndex),
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a text dragged and made too big in one change, refused twice, goes '
      'back to its place in the stack, and the next save sends nothing for '
      'it', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final texts = editor.container.read(textProvider.notifier);
      texts
        ..addText(PlacedText(id: 'under', position: const Offset(50, 60)))
        ..addText(PlacedText(id: 'over', position: const Offset(55, 65)));
      world.settle(const Duration(seconds: 30));
      final under = editor.storeElement('under')! as LiveElement;
      final over = editor.storeElement('over')! as LiveElement;
      expect(under.sortIndex, lessThan(over.sortIndex));

      texts
        ..commitText('under', 'x' * (950 * 1024))
        ..updatePosition(const Offset(300, 400), 'under');
      world.settle(const Duration(seconds: 30));

      expect(_undoneReports(), hasLength(1));
      expect(_refusalsBeforeTheUndo(), 2);
      editor.expectSaved();
      expect(
        (editor.storeElement('under')! as LiveElement).sortIndex,
        under.sortIndex,
      );
      expect(world.queueLength(), 0);
      expect(
        [for (final text in editor.container.read(textProvider)) text.id],
        ['under', 'over'],
      );
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'an item brought to the top over one with a later id is drawn on top '
      'after the store redraws the canvas', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      final agents = editor.container.read(agentProvider.notifier);
      agents.addAgent(_agent('x', const Offset(50, 60)));
      agents.updatePosition(const Offset(300, 400), 'a1');
      world.settle(const Duration(seconds: 30));
      int sortIndexOf(String id) =>
          (editor.storeElement(id)! as LiveElement).sortIndex;
      expect(sortIndexOf('x'), lessThan(sortIndexOf('a1')));
      expect(editor.agents, ['x', 'a1']);

      editor.container
          .read(strategyPageSessionProvider.notifier)
          .redrawFromStore();
      world.settle(const Duration(seconds: 30));

      expect(editor.agents, ['x', 'a1']);
      expect(sortIndexOf('x'), lessThan(sortIndexOf('a1')));
      editor.expectSaved();
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a lineup a teammate brought to the top while the store was closed is '
      'drawn on top once it reopens', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final smoke = AgentData.agents[AgentType.brimstone]!.abilities[2];
      void place(String id) {
        editor.container.read(lineUpProvider.notifier).addCopies(LineUpGraph(
              origins: [
                LineUpOrigin(
                  id: '${id}o',
                  agent: PlacedAgent(
                    id: '${id}o',
                    type: AgentType.brimstone,
                    position: const Offset(650, 700),
                    lineUpID: '${id}o',
                  ),
                ),
              ],
              landings: [
                LineUpLanding(
                  id: '${id}l',
                  ability: PlacedAbility(
                    id: '${id}l',
                    data: smoke,
                    position: const Offset(760, 560),
                    lineUpID: '${id}l',
                  ),
                ),
              ],
              links: [
                LineUpLink(
                  id: '${id}k',
                  originId: '${id}o',
                  landingId: '${id}l',
                ),
              ],
            ));
        world.settle(const Duration(seconds: 30));
      }

      place('z');
      place('b');
      List<String> links() => [
            for (final link in editor.container.read(lineUpProvider).links)
              link.id,
          ];
      expect(links(), ['zk', 'bk']);
      LiveLineupGroup onServer(String id) =>
          world.server.rows[strategyId]!.lineupGroup(id)! as LiveLineupGroup;

      world.store.close();
      world.settle();
      world.server.teammate(
        strategyId,
        store.LineupGroupReorderOp(
          opId: 'teammate-raises-zk',
          lineupPublicId: 'zk',
          pagePublicId: pageId,
          sortIndex: onServer('bk').sortIndex + 1,
          expectedLineupRevision: onServer('zk').revision,
        ),
      );
      final reopened = editor.reopen(storage);

      Reading<PageContent>? read;
      reopened.store.readPage(strategyId, pageId).then((value) => read = value);
      reopened.async.flushMicrotasks();
      final stored = [
        ...(read! as Found<PageContent>)
            .value
            .lineupGroups
            .whereType<LiveLineupGroup>(),
      ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex));
      expect([for (final group in stored) group.publicId], ['bk', 'zk']);
      expect(links(), ['bk', 'zk']);
      editor.expectSaved();
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'after a commit lands but is reported in doubt, a reopen re-takes the '
      'base, and the held canvas saves with each item once and nothing '
      'undone', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      int revisionOf(store.Row? row) =>
          (row!.toJson()! as Map)['revision']! as int;
      final a1Before = revisionOf(world.server.rows[strategyId]!.element('a1'));
      final pageBefore =
          revisionOf(world.server.rows[strategyId]!.page(pageId));
      world.lease.landsInDoubtNext = 1;
      editor.container
          .read(agentProvider.notifier)
          .addAgent(_agent('x', const Offset(50, 60)));
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      unawaited(editor.strategies.switchSide(allPages: false));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);

      world.sender.dispose();
      world.settle();
      final reopened = World.open(
        world.async,
        storage: storage,
        server: world.server,
      );
      editor.container.read(storeLiveResultsProvider).attach(reopened.sender);
      reopened.openInEditor(strategyId);
      appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
      (editor.container.read(cloudSenderProvider.notifier) as _Running)
          .replace(reopened.sender);
      reopened.settle(const Duration(seconds: 30));
      expect(editor.owned?.store, same(reopened.store));

      expect(editor.agents, containsAll(['a1', 'x']));
      expect(editor.agentAt('a1'), const Offset(300, 400));
      expect(editor.shownAttack, isFalse);
      expect(_undoneReports(), isEmpty);
      expect(
        _storeReports().where((report) => report.contains('refused')),
        isEmpty,
      );
      editor.expectSaved();
      final onServer = reopened.server.rows[strategyId]!;
      Reading<PageContent>? read;
      reopened.store.readPage(strategyId, pageId).then((value) => read = value);
      reopened.async.flushMicrotasks();
      final inStore = (read! as Found<PageContent>).value;
      final storedPage = reopened.rowOf((content) => content.pages
          .whereType<store.ReadablePageRow>()
          .firstWhere((row) => row.publicId == pageId));
      final appliedOnce = {'x': 1, 'a1': a1Before + 1, pageId: pageBefore + 1};
      expect(
        {
          for (final id in ['x', 'a1'])
            id: revisionOf(
              inStore.elements.where((row) => row.publicId == id).single,
            ),
          pageId: revisionOf(storedPage),
        },
        appliedOnce,
      );
      expect(
        {
          for (final id in ['x', 'a1']) id: revisionOf(onServer.element(id)),
          pageId: revisionOf(onServer.page(pageId)),
        },
        appliedOnce,
      );
      expect(onServer.element('x'), isA<LiveElement>());
      expect(
        (onServer.element('a1')! as LiveElement)
            .payload
            .data
            .toJson()['position'],
        {'dx': 300.0, 'dy': 400.0},
      );
      expect(
        onServer.page(pageId)!.toJson(),
        containsPair('isAttack', false),
      );
      final storedOrder = [
        for (final row in inStore.elements.whereType<LiveElement>())
          (row.sortIndex, row.publicId),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      expect(editor.agents, ['x', 'a1']);
      expect([for (final (_, id) in storedOrder) id], editor.agents);
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'after a commit lands but is reported in doubt, a map picked while '
      'the store is stopped is saved after the reopen, and the held canvas '
      'saves with each item once and nothing undone', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      int revisionOf(store.Row? row) =>
          (row!.toJson()! as Map)['revision']! as int;
      final a1Before = revisionOf(world.server.rows[strategyId]!.element('a1'));
      final pageBefore =
          revisionOf(world.server.rows[strategyId]!.page(pageId));
      world.lease.landsInDoubtNext = 1;
      editor.container
          .read(agentProvider.notifier)
          .addAgent(_agent('x', const Offset(50, 60)));
      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(300, 400), 'a1');
      unawaited(editor.strategies.switchSide(allPages: false));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
      editor.container.read(mapProvider.notifier).updateMap(MapValue.haven);
      world.settle();

      world.sender.dispose();
      world.settle();
      final reopened = World.open(
        world.async,
        storage: storage,
        server: world.server,
      );
      editor.container.read(storeLiveResultsProvider).attach(reopened.sender);
      reopened.openInEditor(strategyId);
      appProviderContainer.read(inAppDebugProvider.notifier).clearLogs();
      (editor.container.read(cloudSenderProvider.notifier) as _Running)
          .replace(reopened.sender);
      reopened.settle(const Duration(seconds: 30));
      expect(editor.owned?.store, same(reopened.store));

      expect(editor.agents, containsAll(['a1', 'x']));
      expect(editor.agentAt('a1'), const Offset(300, 400));
      expect(editor.shownAttack, isFalse);
      expect(_undoneReports(), isEmpty);
      expect(
        _storeReports().where((report) => report.contains('refused')),
        isEmpty,
      );
      editor.expectSaved();
      final onServer = reopened.server.rows[strategyId]!;
      Reading<PageContent>? read;
      reopened.store.readPage(strategyId, pageId).then((value) => read = value);
      reopened.async.flushMicrotasks();
      final inStore = (read! as Found<PageContent>).value;
      final storedPage = reopened.rowOf((content) => content.pages
          .whereType<store.ReadablePageRow>()
          .firstWhere((row) => row.publicId == pageId));
      final appliedOnce = {'x': 1, 'a1': a1Before + 1, pageId: pageBefore + 1};
      expect(
        {
          for (final id in ['x', 'a1'])
            id: revisionOf(
              inStore.elements.where((row) => row.publicId == id).single,
            ),
          pageId: revisionOf(storedPage),
        },
        appliedOnce,
      );
      expect(
        {
          for (final id in ['x', 'a1']) id: revisionOf(onServer.element(id)),
          pageId: revisionOf(onServer.page(pageId)),
        },
        appliedOnce,
      );
      expect(onServer.element('x'), isA<LiveElement>());
      expect(
        (onServer.element('a1')! as LiveElement)
            .payload
            .data
            .toJson()['position'],
        {'dx': 300.0, 'dy': 400.0},
      );
      expect(
        onServer.page(pageId)!.toJson(),
        containsPair('isAttack', false),
      );
      expect(
        reopened
            .rowOf((content) => content.strategy as ReadableStrategy)
            .mapData,
        'haven',
      );
      expect(onServer.strategy.mapData, 'haven');
      expect(editor.container.read(mapProvider).currentMap, MapValue.haven);
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  group('a picture placed on a store-owned strategy', () {
    for (final online in [true, false]) {
      test(
          '${online ? 'online' : 'offline'}: its reference is durable once '
          'the store holds its row, and its upload is asked for', () {
        _mountToastOverlay();
        inWorld((world) {
          final editor = _Editor.over(world, pictures: true);
          expect(editor.open(), isTrue);
          final c = editor.container;
          if (!online) {
            world.connection = null;
            c.read(_online.notifier).state = false;
            world.settle();
          }
          List<(String, bool)> jobs() => [
                for (final job in c.read(cloudMediaUploadQueueProvider).jobs)
                  (job.assetPublicId, job.referenceDurable),
              ];

          Object? threw;
          c
              .read(placedImageProvider.notifier)
              .addImage(
                imageBytes: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]),
                asked: c.read(strategyProvider.notifier).pageAskedOnNow(),
                fileExtension: '.png',
                aspectRatio: 1,
              )
              .then<void>((_) {}, onError: (Object error) => threw = error);
          world.settle(const Duration(seconds: 5));
          final image = c.read(placedImageProvider).images.single.id;
          expect(editor.storeElement(image), isA<LiveElement>());

          if (!online) {
            world.settle(const Duration(minutes: 5));
            expect(jobs(), [(image, true)]);
            expect(editor.oldQueue.uploadsAsked, isEmpty);
            world.connection = 1;
            c.read(_online.notifier).state = true;
          }
          world.settle(const Duration(seconds: 90));
          expect(editor.serverElement(image), isA<LiveElement>());
          expect(jobs(), [(image, true)]);
          expect(editor.oldQueue.uploadsAsked, contains(image));
          expect(threw, isNull);
          expect(editor.oldQueueHoldsWork, isFalse);
          editor.dispose();
        }, addStrategy: false);
      });
    }
  });

  test(
      'with a change the store holds for the player, whether it names a '
      'picture is "can\'t tell", though no row the store shows names it', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      editor.pressOffCanvas();
      editor.teammateSeen((world) {
        final onServer =
            world.server.rows[strategyId]!.element('a1')! as LiveElement;
        world.server.teammate(
          strategyId,
          store.ElementPatchOp(
            opId: 'teammate-captions-a1',
            elementPublicId: 'a1',
            expectedElementRevision: onServer.revision,
            payload: store.ElementPayload(
              kind: onServer.payload.kind,
              payloadVersion: onServer.payload.payloadVersion,
              data: {...onServer.payload.data.toJson(), 'caption': 'theirs'},
            ),
          ),
        );
      });
      editor.edit((agents) => agents.setCaption('a1', 'pic-held'));
      editor.releaseOffCanvas();
      expect(editor.heldForPlayer(world), hasLength(1));
      expect(editor.storeCaption('a1'), 'theirs');

      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {'pic-held'})
          .then((value) => answer = value);
      world.async.flushMicrotasks();
      expect(answer?.holds('pic-held'), isNull);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a change held at commit while the store is being asked about a '
      'picture it names leaves the answer "can\'t tell"', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final before =
          world.server.rows[strategyId]!.element('a1')! as LiveElement;
      editor.pressOffCanvas();
      editor.teammateSeen((world) {
        world.server.teammate(
          strategyId,
          store.ElementPatchOp(
            opId: 'teammate-captions-a1',
            elementPublicId: 'a1',
            expectedElementRevision: before.revision,
            payload: store.ElementPayload(
              kind: before.payload.kind,
              payloadVersion: before.payload.payloadVersion,
              data: {...before.payload.data.toJson(), 'caption': 'theirs'},
            ),
          ),
        );
      });

      editor.container
          .read(agentProvider.notifier)
          .setCaption('a1', 'pic-between');
      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {'pic-between'})
          .then((value) => answer = value);
      world.async.flushMicrotasks();
      editor.releaseOffCanvas();
      expect(editor.heldForPlayer(world), hasLength(1));
      expect(answer?.holds('pic-between'), isNull);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a paste, an undo of a delete and a redo of an add each put a picture '
      'back on the canvas ahead of the store at once', () {
    _mountToastOverlay();
    inWorld((world) {
      final editor = _Editor.over(world, pictures: true);
      expect(editor.open(), isTrue);
      final c = editor.container;
      bool ahead() => editor.saveState.storeOwned?.canvasAheadOfStore ?? false;
      expect(ahead(), isFalse);
      c.read(placedImageProvider.notifier).addImageCopy(PlacedImage(
            fileExtension: '.png',
            position: const Offset(400, 400),
            id: 'copy-1',
            assetId: 'pic-back',
            aspectRatio: 1,
            scale: 200,
          ));
      expect(ahead(), isTrue, reason: 'paste');
      world.settle(const Duration(seconds: 5));
      expect(ahead(), isFalse);
      c.read(placedImageProvider.notifier).removeImageAsAction('copy-1');
      world.settle(const Duration(seconds: 5));
      expect(ahead(), isFalse);
      c.read(actionProvider.notifier).undoAction();
      expect(ahead(), isTrue, reason: 'undo of the delete');
      world.settle(const Duration(seconds: 5));
      c.read(actionProvider.notifier).undoAction();
      world.settle(const Duration(seconds: 5));
      expect(c.read(placedImageProvider).images, isEmpty);
      c.read(actionProvider.notifier).redoAction();
      expect(ahead(), isTrue, reason: 'redo of the add');
      world.settle(const Duration(seconds: 5));
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a landed add of a picture whose work is still kept as landed is '
      'held by its row', () {
    _mountToastOverlay();
    inWorld((world) {
      final editor = _Editor.over(world, pictures: true);
      expect(editor.open(), isTrue);
      final c = editor.container;
      c.read(placedImageProvider.notifier).addImage(
            imageBytes: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]),
            asked: c.read(strategyProvider.notifier).pageAskedOnNow(),
            fileExtension: '.png',
            aspectRatio: 1,
          );
      world.settle(const Duration(seconds: 30));
      final image = c.read(placedImageProvider).images.single.id;
      expect(editor.serverElement(image), isA<LiveElement>());
      final queue = world.cloud().queue;
      expect(queue.entries, isEmpty);
      expect(
        [for (final work in queue.landed) work.op],
        contains(isA<store.ElementAddOp>()
            .having((op) => op.elementPublicId, 'id', image)),
      );

      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {image})
          .then((value) => answer = value);
      world.async.flushMicrotasks();
      expect(answer?.holds(image), isTrue);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a server result that names a picture, taken between the scan\'s page '
      'read and its last read, leaves the answer "can\'t tell"', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      final rows = world.server.rows[strategyId]!;
      final first =
          rows.elementsOn(pageId).first.toJson()! as Map<String, Object?>;
      world.server.rows[strategyId] = rows.withRows([
        switch (ElementRow.decode({
          ...first,
          'publicId': 'image-r',
          'sortIndex': 60,
          'revision': 1,
          'createdAt': firstLife + 60,
          'payload': imageRow('image-r', pageId, 'pic-r')['payload'],
        }, canRead: appCanRead.element)) {
          Read(:final value) => value,
          CouldNotRead(:final problem) => throw StateError(problem),
        },
      ]);

      final session = world.cloud().queue.session.number;
      final read = (world.server.answerNow(
        ReadCall(strategyId, pageId, servedAccount),
      ) as StoreReadAnswered)
          .base;
      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {'pic-r'})
          .then((value) => answer = value);
      world.store.readStrategy(strategyId).then((_) {
        world.store.record(servedAccount, strategyId, [
          BaseArrived(read, session: session, point: world.server.stamp()),
        ]);
      });
      world.async.flushMicrotasks();
      expect(editor.storeElement('image-r'), isA<LiveElement>());
      expect(answer?.holds('pic-r'), isNull);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a staged upload discarded while the canvas is ahead is kept, then goes '
      'with its bytes once the strategy is settled, without a restart', () {
    _mountToastOverlay();
    inWorld((world) {
      final editor = _Editor.over(world, pictures: true);
      expect(editor.open(), isTrue);
      final c = editor.container;
      const picture = 'pic-cancelled';
      final key = (
        accountId: servedAccount.subject,
        strategyPublicId: strategyId,
        assetPublicId: picture,
      );
      c
          .read(pendingMediaBytesProvider.notifier)
          .put(key, Uint8List.fromList([137, 80, 78, 71, 9]));
      c.read(cloudMediaUploadQueueProvider.notifier).enqueuePlacedImageUpload(
            imagePublicId: picture,
            strategyPublicId: strategyId,
            fileExtension: '.png',
          );
      world.async.flushMicrotasks();
      expect(c.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));

      c.read(agentProvider.notifier).addAgent(_agent('z', const Offset(5, 5)));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
      c.read(cloudMediaUploadQueueProvider.notifier).discardStagedUpload(
            picture,
          );
      world.async.flushMicrotasks();
      expect(c.read(cloudMediaUploadQueueProvider).jobs, hasLength(1));

      world.settle(const Duration(seconds: 90));
      expect(c.read(cloudMediaUploadQueueProvider).jobs, isEmpty);
      expect(c.read(pendingMediaBytesProvider.notifier).bytesFor(key), isNull);
      expect(c.read(cloudSyncStatusProvider), CloudSyncStatus.synced);
      editor.dispose();
    }, addStrategy: false);
  });

  test(
      'a change elsewhere in the library while the store is asked about a '
      'picture leaves the answer as it reads', () {
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle();
      PicturesHeld? answer;
      picturesHeld(world.store, strategyId, {'pic-elsewhere'})
          .then((value) => answer = value);
      world.store.readStrategy(strategyId).then((_) {
        world.store.editLibrary([
          PutFolder(ReadableFolder(publicId: 'f-other', name: 'Other')),
        ]);
      });
      world.async.flushMicrotasks();
      expect(answer?.holds('pic-elsewhere'), isFalse);
      editor.dispose();
    }, addStrategy: false);
  });
  for (final (order, senderFirst) in [
    ('before the sender sends it', false),
    ('after the sender\'s answer lands', true),
  ]) {
    test(
        'an item added in a commit that lands but is reported in doubt, then '
        'moved while the store is stopped, is saved where the player moved it '
        'when the editor saves $order after the reopen, with nothing undone '
        'and nobody blamed', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.settle(const Duration(seconds: 30));
        editor.addThenMoveWhileStopped(world.lease..landsInDoubtNext = 1);

        final reopened = editor.reopen(
          storage,
          before: senderFirst
              ? (reopened) => expect(
                    _positionIn(reopened.server.rows[strategyId]!.element('x')),
                    const Offset(500, 500),
                  )
              : null,
        );

        expect(editor.agentAt('x'), const Offset(961, 456));
        expect(_undoneReports(), isEmpty);
        expect(editor.told, [SaveInDoubtFace]);
        editor.expectSaved();
        expect(_positionIn(reopened.storeRowOf('x')), const Offset(961, 456));
        expect(
          _positionIn(reopened.server.rows[strategyId]!.element('x')),
          const Offset(961, 456),
        );
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });
  }

  test(
      'an item moved in a commit that lands but is reported in doubt, then '
      'moved again while the store is stopped, is saved at its last place '
      'after the reopen, with nothing undone or held', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
      editor.edit(
          (agents) => agents.updatePosition(const Offset(600, 700), 'a1'));
      world.settle(const Duration(seconds: 5));

      final reopened = editor.reopen(storage);

      expect(editor.agentAt('a1'), const Offset(600, 700));
      expect(_undoneReports(), isEmpty);
      expect(editor.heldForPlayer(reopened), isEmpty);
      expect(editor.told, [SaveInDoubtFace]);
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('a1')), const Offset(600, 700));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('a1')),
        const Offset(600, 700),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'an item added in a commit whose answer is lost and which never '
      'landed, then moved while the store is stopped, is added once where '
      'the player moved it after the reopen, with nothing undone', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.addThenMoveWhileStopped(world.lease..inDoubtNext = 1);

      final reopened = editor.reopen(storage);

      expect(editor.agentAt('x'), const Offset(961, 456));
      expect(_undoneReports(), isEmpty);
      expect(editor.heldForPlayer(reopened), isEmpty);
      editor.expectSaved();
      final onServer = reopened.server.rows[strategyId]!.element('x');
      expect(_positionIn(onServer), const Offset(961, 456));
      expect((onServer!.toJson()! as Map)['revision'], 1);
      expect(_positionIn(reopened.storeRowOf('x')), const Offset(961, 456));
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'an item added in a commit that lands but is reported in doubt, moved '
      'by a teammate before the editor saves again, and moved by the player '
      'while the store was stopped, is not taken as the player\'s: it is '
      'refused twice, undone to where the teammate put it, and the player '
      'is told someone else changed it first', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.addThenMoveWhileStopped(world.lease..landsInDoubtNext = 1);

      final reopened = editor.reopen(storage, before: (reopened) {
        _teammateMovesTo(reopened, 'x', 700, 700);
        editor.server.push(pageId);
        reopened.settle(const Duration(seconds: 30));
        expect(_positionIn(reopened.storeRowOf('x')), const Offset(700, 700));
      });

      expect(editor.agentAt('x'), const Offset(700, 700));
      expect(_undoneReports(), [
        contains('refused twice: OpRefusal(Rejected(revision_mismatch))'),
      ]);
      expect(_refusalsBeforeTheUndo(), 2);
      expect(
        undoneWhyOf(const store.OpRefusal(
          store.Rejected(store.RejectionReason.revisionMismatch),
        )),
        UndoneWhy.changed,
      );
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('x')), const Offset(700, 700));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('x')),
        const Offset(700, 700),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'an item added in a commit that lands but is reported in doubt, then '
      'deleted while the store is stopped, is deleted in the store and on the '
      'server after the reopen, and is never drawn back', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      world.lease.landsInDoubtNext = 1;
      editor.edit((agents) => agents.addAgent(
            _agent('x', const Offset(500, 500)),
          ));
      world.settle(const Duration(seconds: 5));
      editor.edit((agents) => agents.removeAgent('x'));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);

      final reopened = editor.reopen(
        storage,
        rightAfterRebind: (_) => expect(editor.agents, isNot(contains('x'))),
      );

      expect(editor.agents, isNot(contains('x')));
      expect(_undoneReports(), isEmpty);
      expect(editor.told, [SaveInDoubtFace]);
      editor.expectSaved();
      expect(reopened.storeRowOf('x'), anyOf(isNull, isA<DeletedElement>()));
      expect(
        reopened.server.rows[strategyId]!.element('x'),
        anyOf(isNull, isA<DeletedElement>()),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'an item moved in a commit that lands but is reported in doubt, then '
      'moved back to where it started while the store is stopped, is back '
      'there in the store and on the server after the reopen', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      final start = editor.agentAt('a1')!;
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      editor.edit((agents) => agents.updatePosition(start, 'a1'));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);

      final reopened = editor.reopen(storage);

      expect(editor.agentAt('a1'), start);
      expect(_undoneReports(), isEmpty);
      expect(editor.told, [SaveInDoubtFace]);
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('a1')), start);
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('a1')),
        start,
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'after an item added in a doubted commit is moved by the player, moved '
      'by a teammate and undone to the teammate\'s place, the teammate moving '
      'it back to where it was added stays saved through the player\'s next '
      'save of something else', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.addThenMoveWhileStopped(world.lease..landsInDoubtNext = 1);
      final reopened = editor.reopen(storage, before: (reopened) {
        _teammateMovesTo(reopened, 'x', 700, 700);
        editor.server.push(pageId);
        reopened.settle(const Duration(seconds: 30));
      });
      expect(editor.agentAt('x'), const Offset(700, 700));
      expect(_undoneReports(), hasLength(1));

      editor.container
          .read(agentProvider.notifier)
          .updatePosition(const Offset(50, 50), 'first');
      _teammateMovesTo(reopened, 'x', 500, 500, opId: 'teammate-moves-x-back');
      editor.server.push(pageId);
      reopened.settle(const Duration(seconds: 30));

      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('x')), const Offset(500, 500));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('x')),
        const Offset(500, 500),
      );
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('first')),
        const Offset(50, 50),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'a move the player saves between the reopen and the first read of the '
      'reopened store is saved where they put it, after an item moved in a '
      'doubted commit, with nothing held or undone', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);

      final reopened = editor.reopen(storage, rightAfterRebind: (_) {
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(600, 700), 'a1');
        unawaited(editor.container
            .read(strategyPageSessionProvider.notifier)
            .handOverForSyncStatus());
      });

      expect(editor.agentAt('a1'), const Offset(600, 700));
      expect(_undoneReports(), isEmpty);
      expect(editor.heldForPlayer(reopened), isEmpty);
      expect(editor.told, [SaveInDoubtFace]);
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('a1')), const Offset(600, 700));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('a1')),
        const Offset(600, 700),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  group(
      'after a reopen, a save whose answer was lost is decided from what was '
      'sent, the base it was sent over, and the reopened store\'s row', () {
    NormalizedEntity at(double dx, {int revision = 1, bool deleted = false}) =>
        NormalizedEntity(
          key: const EntitySyncKey.element(pageId, 'x'),
          overlayEntityType: ActivePageOverlayEntityType.element,
          payload: {
            'position': {'dx': dx, 'dy': 0.0},
          },
          sortIndex: 1,
          revision: revision,
          deleted: deleted,
        );
    for (final (name, sent, base, row, outcome) in [
      ('an add that landed', at(1), null, at(1), DoubtResolved.landed),
      (
        'a delete that landed',
        at(1, deleted: true),
        at(1),
        at(1, revision: 2, deleted: true),
        DoubtResolved.landed,
      ),
      ('an add that never landed', at(1), null, null, DoubtResolved.notLanded),
      (
        'a move that never landed',
        at(2),
        at(1),
        at(1, revision: 2),
        DoubtResolved.notLanded,
      ),
      (
        'a move after which someone else moved it',
        at(2),
        at(1),
        at(3, revision: 3),
        DoubtResolved.changedSince,
      ),
      (
        'an add under which someone else put a row',
        at(1),
        null,
        at(3),
        DoubtResolved.changedSince,
      ),
    ]) {
      test(name, () {
        expect(resolvedDoubt(sent: sent, base: base, row: row), outcome);
      });
    }
  });

  test(
      'an item added in a commit that lands but is reported in doubt, deleted '
      'while the store is stopped, and moved by a teammate before the '
      'reopened store is first read, is refused twice and undone to where '
      'the teammate put it, and the player is told someone else changed it '
      'first', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.addAgent(_agent('x', const Offset(500, 500))));
      world.settle(const Duration(seconds: 5));
      editor.edit((agents) => agents.removeAgent('x'));
      world.settle(const Duration(seconds: 5));

      final reopened = editor.reopen(storage, before: (reopened) {
        _teammateMovesTo(reopened, 'x', 700, 700);
        editor.server.push(pageId);
        reopened.settle(const Duration(seconds: 30));
      });

      expect(_undoneReports(), [contains('refused twice')]);
      expect(_refusalsBeforeTheUndo(), 2);
      expect(_undoneReports().single, contains('Rejected('));
      expect(editor.agentAt('x'), const Offset(700, 700));
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('x')), const Offset(700, 700));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('x')),
        const Offset(700, 700),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'an item moved in a commit that lands but is reported in doubt, moved '
      'back to where it started while the store is stopped, and turned by a '
      'teammate before the reopened store is first read, is refused twice '
      'and undone to the teammate\'s, and the player is told someone else '
      'changed it first', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      final start = editor.agentAt('a1')!;
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      editor.edit((agents) => agents.updatePosition(start, 'a1'));
      world.settle(const Duration(seconds: 5));

      final reopened = editor.reopen(storage, before: (reopened) {
        _teammateMovesTo(reopened, 'a1', 300, 400, rotation: 90);
        editor.server.push(pageId);
        reopened.settle(const Duration(seconds: 30));
      });

      expect(_undoneReports(), [contains('refused twice')]);
      expect(_refusalsBeforeTheUndo(), 2);
      expect(editor.agentAt('a1'), const Offset(300, 400));
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('a1')), const Offset(300, 400));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('a1')),
        const Offset(300, 400),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  test(
      'after a doubted move, a move saved while the reopened store\'s page '
      'cannot be read is held with nothing committed, and is saved once the '
      'page is read', () {
    final storage = store.MemoryStorage();
    inWorld((world) {
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.settle(const Duration(seconds: 30));
      editor.saveAnItemFirst();
      world.lease.landsInDoubtNext = 1;
      editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'));
      world.settle(const Duration(seconds: 5));
      editor.edit(
          (agents) => agents.updatePosition(const Offset(600, 700), 'a1'));
      world.settle(const Duration(seconds: 5));

      late int commitsBefore;
      final reopened =
          editor.reopen(storage, before: (_) {}, rightAfterRebind: (reopened) {
        reopened.lease.failEntriesUnder = digestOf(pageId);
        reopened.store.unload(strategyId);
        reopened.settle(const Duration(seconds: 5));
        final shown =
            editor.container.read(remoteEditorSnapshotProvider).valueOrNull;
        expect(shown?.activePage, isNull);
        expect(
          editor.container
              .read(remoteEditorSnapshotProvider.notifier)
              .storeReadOf(shown!),
          isNotNull,
        );
        reopened.lease.failEntriesUnder = null;
        commitsBefore = reopened.lease.commits;
        unawaited(editor.container
            .read(strategyPageSessionProvider.notifier)
            .handOverForSyncStatus());
        reopened.settle(const Duration(seconds: 5));
        expect(reopened.lease.commits, commitsBefore);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
        unawaited(editor.container
            .read(strategyPageSessionProvider.notifier)
            .retakeStoreBase());
      });

      expect(editor.agentAt('a1'), const Offset(600, 700));
      expect(_undoneReports(), isEmpty);
      expect(editor.heldForPlayer(reopened), isEmpty);
      editor.expectSaved();
      expect(_positionIn(reopened.storeRowOf('a1')), const Offset(600, 700));
      expect(
        _positionIn(reopened.server.rows[strategyId]!.element('a1')),
        const Offset(600, 700),
      );
      reopened.sender.dispose();
      reopened.store.close();
      editor.dispose();
    }, addStrategy: false, storage: storage);
  });

  group('the map and theme of a store-owned strategy', () {
    const profile = MapThemeProfilesProvider.immutableDefaultProfileId;

    ReadableStrategy storeStrategy(World world) =>
        world.rowOf((content) => content.strategy as ReadableStrategy);

    ReadableStrategy serverStrategy(World world) =>
        world.server.rows[strategyId]!.strategy;

    void teammatePicks(
      World world, {
      String? map,
      String? theme,
      int? session,
    }) {
      world.server.teammate(
        strategyId,
        store.StrategyPatchOp(
          opId: 'teammate-picks-${map ?? theme}',
          expectedStrategyRevision: serverStrategy(world).revision,
          mapData: map,
          themeProfile:
              theme == null ? const store.KeepValue() : store.SetValue(theme),
        ),
      );
      world.store.record(servedAccount, strategyId, [
        BaseArrived(
          world.server.headerOf(strategyId),
          session: session ?? world.cloud().queue.session.number,
          point: world.server.stamp(),
        ),
      ]);
    }

    void teammateHoldsTheStore(
      World world,
      Completer<void> done, {
      required String map,
      required int session,
    }) {
      world.lease.holdNext = done;
      teammatePicks(world, map: map, session: session);
      world.async.flushMicrotasks();
    }

    void tapMap(_Editor editor, MapValue map) => editor.strategies
      ..pickMap(map)
      ..setUnsaved();

    MapValue shownMap(_Editor editor) =>
        editor.container.read(mapProvider).currentMap;

    void settle(World world) => world.settle(const Duration(seconds: 30));

    test('a map picked lands in the store and on the server', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        editor.container.read(mapProvider.notifier).updateMap(MapValue.bind);
        settle(world);

        expect(storeStrategy(world).mapData, 'bind');
        expect(serverStrategy(world).mapData, 'bind');
        expect(shownMap(editor), MapValue.bind);
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test('a theme picked lands in the store and on the server', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        editor.container.read(strategyThemeProvider.notifier).setProfile(
              profile,
            );
        settle(world);

        expect(storeStrategy(world).themeProfileId, profile);
        expect(serverStrategy(world).themeProfileId, profile);
        expect(storeStrategy(world).themeOverridePalette, isNull);
        expect(serverStrategy(world).themeOverridePalette, isNull);
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a map picked and picked back before it was saved is not written over '
        'a teammate\'s map that reaches the store after', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final maps = editor.container.read(mapProvider.notifier);
        maps.updateMap(MapValue.bind);
        maps.updateMap(MapValue.ascent);
        settle(world);
        expect(storeStrategy(world).mapData, 'ascent');

        editor.pressOffCanvas();
        teammatePicks(world, map: 'haven');
        world.settle();
        expect(storeStrategy(world).mapData, 'haven');
        expect(shownMap(editor), MapValue.ascent);
        editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'),
        );
        editor.releaseOffCanvas();

        expect(storeStrategy(world).mapData, 'haven');
        expect(serverStrategy(world).mapData, 'haven');
        expect(shownMap(editor), MapValue.haven);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a theme picked while a map pick is saved sends only the theme, so a '
        'teammate\'s map that reaches the store before the theme is sent '
        'stays', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.pressOffCanvas();
        world.server.answerNext(strategyId, (call) async {
          final applied = world.server.applyAll(call);
          teammatePicks(world, map: 'haven');
          return applied;
        });
        final disk = Completer<void>();
        world.lease.holdNext = disk;
        editor.container.read(mapProvider.notifier).updateMap(MapValue.bind);
        world.async.flushMicrotasks();
        final waiting = Completer<void>();
        editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => waiting.future);
        editor.container
            .read(strategyThemeProvider.notifier)
            .setProfile(profile);
        disk.complete();
        settle(world);
        expect(storeStrategy(world).mapData, 'haven');
        expect(storeStrategy(world).themeProfileId, isNull);
        expect(shownMap(editor), MapValue.bind);

        waiting.complete();
        settle(world);
        editor.releaseOffCanvas();

        expect(serverStrategy(world).mapData, 'haven');
        expect(serverStrategy(world).themeProfileId, profile);
        expect(storeStrategy(world).mapData, 'haven');
        expect(storeStrategy(world).themeProfileId, profile);
        expect(shownMap(editor), MapValue.haven);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a map pick the store answers as already stored, because a teammate\'s '
        'same pick reached it between the editor\'s read and its commit, then '
        'picked back, is written over the store\'s', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        final maps = editor.container.read(mapProvider.notifier);
        final session = world.cloud().queue.session.number;
        final busy = Completer<void>();
        teammateHoldsTheStore(world, busy, map: 'abyss', session: session);
        maps.updateMap(MapValue.bind);
        world.async.flushMicrotasks();
        teammatePicks(world, map: 'bind', session: session);
        busy.complete();
        settle(world);
        expect(storeStrategy(world).mapData, 'bind');
        expect(shownMap(editor), MapValue.bind);

        editor.pressOffCanvas();
        teammatePicks(world, map: 'haven');
        world.settle();
        editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'),
        );
        editor.releaseOffCanvas();
        expect(serverStrategy(world).mapData, 'haven');
        expect(storeStrategy(world).mapData, 'haven');
        expect(shownMap(editor), MapValue.haven);

        maps.updateMap(MapValue.ascent);
        settle(world);

        expect(storeStrategy(world).mapData, 'ascent');
        expect(serverStrategy(world).mapData, 'ascent');
        expect(shownMap(editor), MapValue.ascent);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a map pick whose save lands but whose answer is lost is not sent '
        'again over a teammate\'s later pick: the server ends on the '
        'teammate\'s map and the screen shows it', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        world.lease.landsInDoubtNext = 1;
        editor.container.read(mapProvider.notifier).updateMap(MapValue.bind);
        world.settle(const Duration(seconds: 5));

        final reopened = editor.reopen(storage, before: (reopened) {
          expect(serverStrategy(reopened).mapData, 'bind');
          teammatePicks(reopened, map: 'ascent');
        });
        editor.edit(
          (agents) => agents.updatePosition(const Offset(300, 400), 'a1'),
        );
        reopened.settle(const Duration(seconds: 30));

        expect(serverStrategy(reopened).mapData, 'ascent');
        expect(storeStrategy(reopened).mapData, 'ascent');
        expect(shownMap(editor), MapValue.ascent);
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });

    test(
        'a map picked while the store is stopped after an earlier pick\'s '
        'answer was lost is saved over a teammate\'s map that reaches the '
        'reopened store first, and stays on screen', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        final maps = editor.container.read(mapProvider.notifier);
        world.lease.landsInDoubtNext = 1;
        maps.updateMap(MapValue.bind);
        world.settle(const Duration(seconds: 5));
        maps.updateMap(MapValue.lotus);
        world.settle(const Duration(seconds: 5));

        final reopened = editor.reopen(
          storage,
          before: (reopened) => teammatePicks(reopened, map: 'haven'),
        );
        reopened.settle(const Duration(seconds: 30));

        expect(shownMap(editor), MapValue.lotus);
        expect(storeStrategy(reopened).mapData, 'lotus');
        expect(serverStrategy(reopened).mapData, 'lotus');
        expect(editor.told, [MapThemeInDoubtFace]);
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });

    test(
        'a theme pick refused twice because a teammate changed the strategy '
        'between each read and commit shows the store\'s theme again and '
        'leaves nothing unsaved', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        world.connection = null;
        world.settle();
        final first = Completer<void>();
        final second = Completer<void>();
        final third = Completer<void>();
        final session = world.cloud().queue.session.number;
        teammateHoldsTheStore(world, first, map: 'abyss', session: session);
        editor.container
            .read(strategyThemeProvider.notifier)
            .setProfile(profile);
        PageHandover? firstHandover;
        bool? aheadAfterFirst;
        editor.container
            .read(strategyPageSessionProvider.notifier)
            .flushCurrentPage()
            .then((handover) {
          firstHandover = handover;
          aheadAfterFirst = editor.saveState.storeOwned?.canvasAheadOfStore;
        });
        world.async.flushMicrotasks();
        teammatePicks(world, map: 'haven', session: session);
        world.lease.holdNext = second;
        first.complete();
        world.async.flushMicrotasks();
        teammateHoldsTheStore(world, third, map: 'breeze', session: session);
        second.complete();
        world.async.flushMicrotasks();
        teammatePicks(world, map: 'split', session: session);
        third.complete();
        settle(world);

        expect(firstHandover, isA<NothingToHandOver>());
        expect(aheadAfterFirst, isFalse);
        expect(
          editor.faces,
          contains(isA<UndoneFace>()
              .having((face) => face.why, 'why', UndoneWhy.changed)),
        );
        expect(storeStrategy(world).mapData, 'split');
        expect(storeStrategy(world).themeProfileId, isNull);
        expect(
          editor.container.read(strategyThemeProvider).profileId,
          isNull,
        );
        expect(shownMap(editor), MapValue.split);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isFalse);
        expect(editor.saveState.isDirty, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a map tapped again after its save lost its answer, while a canvas '
        'edit is unsaved, is saved after the reopen', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        world.lease.inDoubtNext = 1;
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(300, 400), 'a1');
        editor.container.read(mapProvider.notifier).updateMap(MapValue.bind);
        world.settle(const Duration(seconds: 5));
        expect(shownMap(editor), MapValue.bind);

        tapMap(editor, MapValue.bind);
        world.settle(const Duration(seconds: 5));
        final reopened = editor.reopen(storage);
        reopened.settle(const Duration(seconds: 30));

        expect(storeStrategy(reopened).mapData, 'bind');
        expect(serverStrategy(reopened).mapData, 'bind');
        expect(shownMap(editor), MapValue.bind);
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });

    test(
        'two map picks whose answers are lost, one before and one after a '
        'reopen, each tell the player', () {
      final storage = store.MemoryStorage();
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        final maps = editor.container.read(mapProvider.notifier);
        world.lease.inDoubtNext = 1;
        maps.updateMap(MapValue.bind);
        world.settle(const Duration(seconds: 5));
        final reopened = editor.reopen(storage);
        reopened.lease.inDoubtNext = 1;
        maps.updateMap(MapValue.lotus);
        reopened.settle(const Duration(seconds: 5));

        expect(
          editor.told.where((face) => face == MapThemeInDoubtFace),
          hasLength(2),
        );
        reopened.sender.dispose();
        reopened.store.close();
        editor.dispose();
      }, addStrategy: false, storage: storage);
    });

    test(
        'a theme pick refused twice while a canvas edit also fails to save '
        'shows the store\'s theme as it says, and keeps the edit unsaved on '
        'screen', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        settle(world);
        world.connection = null;
        world.settle();
        final first = Completer<void>();
        final second = Completer<void>();
        final third = Completer<void>();
        final fourth = Completer<void>();
        final canvas = Completer<void>();
        final session = world.cloud().queue.session.number;
        teammateHoldsTheStore(world, first, map: 'abyss', session: session);
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(300, 400), 'a1');
        editor.container
            .read(strategyThemeProvider.notifier)
            .setProfile(profile);
        world.async.flushMicrotasks();
        teammatePicks(world, map: 'haven', session: session);
        world.lease.holdNext = second;
        first.complete();
        world.async.flushMicrotasks();
        teammateHoldsTheStore(world, third, map: 'breeze', session: session);
        second.complete();
        world.async.flushMicrotasks();
        teammatePicks(world, map: 'split', session: session);
        world.lease.holdNext = fourth;
        third.complete();
        world.async.flushMicrotasks();
        world.lease.holdNext = canvas;
        fourth.complete();
        world.async.flushMicrotasks();
        world.lease.refuseNext = 100;
        canvas.complete();
        settle(world);

        expect(
          editor.faces,
          contains(isA<UndoneFace>()
              .having((face) => face.why, 'why', UndoneWhy.changed)),
        );
        expect(storeStrategy(world).themeProfileId, isNull);
        expect(
          editor.container.read(strategyThemeProvider).profileId,
          isNull,
        );
        expect(editor.agentAt('a1'), const Offset(300, 400));
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
        world.lease.refuseNext = 0;
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a map, then a theme, then the map picked back, all before the store '
        'redraws, leave the map and the theme in the store and on the server',
        () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(storeStrategy(world).themeProfileId, isNull);
        final maps = editor.container.read(mapProvider.notifier);
        final themes = editor.container.read(strategyThemeProvider.notifier);
        final picks = <void Function()>[
          () => themes.setProfile(
                MapThemeProfilesProvider.immutableValorantProfileId,
              ),
          () => maps.updateMap(MapValue.haven),
        ];
        final listening = world.store.changes.listen((_) {
          if (picks.isNotEmpty) picks.removeAt(0)();
        });
        maps.updateMap(MapValue.bind);
        settle(world);
        unawaited(listening.cancel());
        expect(picks, isEmpty);

        for (final strategy in [storeStrategy(world), serverStrategy(world)]) {
          expect(strategy.mapData, 'haven');
          expect(
            strategy.themeProfileId,
            MapThemeProfilesProvider.immutableValorantProfileId,
          );
          expect(strategy.themeOverridePalette, isNull);
        }
        expect(shownMap(editor), MapValue.haven);
        editor.expectStoreHoldsCanvas();
        editor.dispose();
      }, addStrategy: false);
    });
  });

  group('the name and every page of a store-owned strategy', () {
    ReadableStrategy storeStrategy(World world) =>
        world.rowOf((content) => content.strategy as ReadableStrategy);

    List<LivePage> storePages(World world) =>
        _storeRead(world).pages.whereType<LivePage>().toList();

    bool? storeSide(World world, String page) => [
          for (final row in storePages(world))
            if (row.publicId == page) row.isAttack,
        ].singleOrNull;

    bool? serverSide(World world, String page) =>
        switch (world.server.rows[strategyId]!.page(page)) {
          LivePage(:final isAttack) => isAttack,
          _ => null,
        };

    bool? storeNeutral(World world, String page) {
      Reading<PageContent>? read;
      world.store.readPage(strategyId, page).then((value) => read = value);
      world.async.flushMicrotasks();
      return switch (read) {
        Found(
          value: PageContent(
            settings: SettingsStored(
              row: ReadablePageSettings(:final settings?),
            ),
          ),
        ) =>
          settings.useNeutralTeamColors,
        _ => null,
      };
    }

    bool? serverNeutral(World world, String page) =>
        switch (world.server.rows[strategyId]!.settingsOf(page)) {
          ReadablePageSettings(:final settings?) =>
            settings.useNeutralTeamColors,
          _ => null,
        };

    void settle(World world) => world.settle(const Duration(seconds: 30));

    test(
        'a strategy renamed in the editor lands in the store and on the '
        'server, and the title shows it', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        final commits = _commitsWhileOffline(world, () {
          editor.strategies.renameStrategy(strategyId, 'Retake A');
        });

        expect(commits, 1);
        expect(storeStrategy(world).name, 'Retake A');
        expect(world.server.rows[strategyId]!.strategy.name, 'Retake A');
        expect(
            editor.container.read(strategyProvider).strategyName, 'Retake A');
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a teammate\'s rename that reaches the store shows in the editor\'s '
        'title', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        world.server.teammate(
          strategyId,
          store.StrategyPatchOp(
            opId: 'teammate-renames',
            expectedStrategyRevision:
                world.server.rows[strategyId]!.strategy.revision,
            name: 'Their name',
          ),
        );
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);
        settle(world);

        expect(storeStrategy(world).name, 'Their name');
        expect(
            editor.container.read(strategyProvider).strategyName, 'Their name');
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'every page\'s side switched at once lands on every page in the store '
        'and on the server', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        if (storeSide(world, pageId) != storeSide(world, 'p2')) {
          editor.strategies.switchSide(allPages: false);
          settle(world);
        }
        final side = !storeSide(world, 'p2')!;
        expect(storeSide(world, pageId), !side);

        final commits = _commitsWhileOffline(world, () {
          editor.strategies.switchSide(allPages: true);
        });

        expect(commits, 2);
        for (final page in [pageId, 'p2']) {
          expect(storeSide(world, page), side, reason: page);
          expect(serverSide(world, page), side, reason: page);
        }
        expect(editor.container.read(mapProvider).isAttack, side);
        expect(editor.told, isEmpty);
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral team colours turned on for every page land on every page in '
        'the store and on the server', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(storeNeutral(world, 'p2'), isFalse);

        final commits = _commitsWhileOffline(world, () {
          _neutralColours(editor, true);
        });

        expect(commits, 2);
        for (final page in [pageId, 'p2']) {
          expect(storeNeutral(world, page), isTrue, reason: page);
          expect(serverNeutral(world, page), isTrue, reason: page);
        }
        expect(editor.told, isEmpty);
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    void restoredButNotRead(World world, _Editor editor) {
      world.server.teammate(
        strategyId,
        store.PageDeleteOp(
          opId: 'teammate-deletes-p2',
          pagePublicId: 'p2',
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      );
      final listed = world.server.headerOf(strategyId);
      world.store.record(servedAccount, strategyId, [
        BaseArrived(
          HeaderRead(
            strategy: listed.strategy,
            pages: listed.pages,
            settings: listed.settings,
            role: listed.role,
            trash: TrashKnown([
              switch (store.PageRow.decode({
                ...world.server.rows[strategyId]!.page('p2')!.toJson()!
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
      ]);
      settle(world);
      world.connection = null;
      world.settle();
      DeletedPageRestore? restored;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .restorePageFromTrash('p2')
          .then((value) => restored = value);
      settle(world);
      expect(restored, DeletedPageRestore.restored);
      expect(storeSide(world, 'p2'), isNotNull);
    }

    _Editor withP2InTheTrash(World world) {
      world.secondPageOnServer();
      final editor = _Editor.over(world);
      expect(editor.open(), isTrue);
      world.server.teammate(
        strategyId,
        store.PageDeleteOp(
          opId: 'teammate-deletes-p2',
          pagePublicId: 'p2',
          expectedStrategyRevision:
              world.server.rows[strategyId]!.strategy.revision,
        ),
      );
      final listed = world.server.headerOf(strategyId);
      world.store.record(servedAccount, strategyId, [
        BaseArrived(
          HeaderRead(
            strategy: listed.strategy,
            pages: listed.pages,
            settings: listed.settings,
            role: listed.role,
            trash: TrashKnown([
              switch (store.PageRow.decode({
                ...world.server.rows[strategyId]!.page('p2')!.toJson()!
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
      ]);
      settle(world);
      return editor;
    }

    void expectNothingRestored(
      World world,
      _Editor editor,
      int calls,
      DeletedPageRestore? restored,
      String words,
    ) {
      expect(restored, DeletedPageRestore.toldWhy);
      expect(editor.faces, hasLength(1));
      expect(
        editor.faces.single.words(lookupAppLocalizations(const Locale('en'))),
        words,
      );
      expect(storeSide(world, 'p2'), isNull);
      expect(world.cloud().queue.entries, isEmpty);
      expect(world.server.calls.length, calls);
    }

    DeletedPageRestore? restoreP2(World world, _Editor editor) {
      DeletedPageRestore? restored;
      editor.container
          .read(strategyPageSessionProvider.notifier)
          .restorePageFromTrash('p2')
          .then((value) => restored = value);
      settle(world);
      return restored;
    }

    test(
        'a player made a viewer cannot restore a page from Recently deleted: '
        'the store and the server are unchanged, and they are told they can '
        'only view', () {
      inWorld((world) {
        final editor = withP2InTheTrash(world);
        world.server.roles[strategyId] = StoreReadRole.viewer;
        final list =
            world.server.answerNow(ReadCall(strategyId, null, servedAccount))
                as StoreReadAnswered;
        world.sender.liveOpened(strategyId, const ReadOfList());
        world.sender
            .liveArrived(strategyId, const ReadOfList(), servedAccount, list);
        settle(world);
        expect(
          editor.container.read(currentStrategyCapabilitiesProvider).canAddPage,
          isFalse,
        );
        final calls = world.server.calls.length;

        final restored = restoreP2(world, editor);

        expect(editor.faces.single, isA<PageRestoreViewOnlyFace>());
        expectNothingRestored(world, editor, calls, restored,
            "You can only view this strategy now, so the page wasn't restored.");
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a player whose access was removed cannot restore a page from Recently '
        'deleted: the store and the server are unchanged, and they are told '
        'they no longer have access', () {
      inWorld((world) {
        final editor = withP2InTheTrash(world);
        editor.server.refuseEverything('FORBIDDEN');
        settle(world);
        expect(editor.container.read(strategyAccessLostProvider), isTrue);
        final calls = world.server.calls.length;

        final restored = restoreP2(world, editor);

        expect(editor.faces.single, isA<PageRestoreAccessLostFace>());
        expectNothingRestored(
            world,
            editor,
            calls,
            restored,
            "You no longer have access to this strategy, so the page wasn't "
            'restored.');
        editor.dispose();
      }, addStrategy: false);
    });

    double? storeAgentSize(World world, String page) {
      Reading<PageContent>? read;
      world.store.readPage(strategyId, page).then((value) => read = value);
      world.async.flushMicrotasks();
      return switch (read) {
        Found(
          value: PageContent(
            settings: SettingsStored(
              row: ReadablePageSettings(:final settings?),
            ),
          ),
        ) =>
          settings.agentSize,
        _ => null,
      };
    }

    double? serverAgentSize(World world, String page) =>
        switch (world.server.rows[strategyId]!.settingsOf(page)) {
          ReadablePageSettings(:final settings?) => settings.agentSize,
          _ => null,
        };

    test(
        'apply marker sizes to all pages lands the page on screen\'s sizes on '
        'every other page in the store and on the server, queues nothing in '
        'the old queue, and leaves each page\'s neutral colours as they were',
        () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final neutralBefore = storeNeutral(world, 'p2');

        editor.container
            .read(strategySettingsProvider.notifier)
            .updateAgentSize(41);
        settle(world);
        unawaited(editor.strategies.applyMarkerSizesToAllPages());
        settle(world);

        for (final page in [pageId, 'p2']) {
          expect(storeAgentSize(world, page), 41, reason: page);
          expect(serverAgentSize(world, page), 41, reason: page);
        }
        expect(storeNeutral(world, 'p2'), neutralBefore);
        expect(editor.told, isEmpty);
        expect(editor.faces, isEmpty);
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'apply marker sizes to all pages while a page restored here has not '
        'been read changes no other page and names the page to open', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        restoredButNotRead(world, editor);

        editor.container
            .read(strategySettingsProvider.notifier)
            .updateAgentSize(41);
        settle(world);
        unawaited(editor.strategies.applyMarkerSizesToAllPages());
        settle(world);

        expect(
          editor.faces.single,
          isA<EveryPageBlockedFace>()
              .having((face) => face.pageName, 'page', 'Page 2')
              .having((face) => face.why, 'why', PageBlock.notLoaded),
        );
        expect(storeAgentSize(world, pageId), 41);
        expect(storeAgentSize(world, 'p2'), isNull);
        editor.dispose();
      }, addStrategy: false);
    });

    void listRead(World world, {int? session}) =>
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: session ?? world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);

    void teammateSides(World world, String page, bool isAttack) =>
        world.server.teammate(
          strategyId,
          store.PagePatchOp(
            opId: 'teammate-side-$page-$isAttack-${world.server.stamp()}',
            pagePublicId: page,
            expectedPageRevision: switch (
                world.server.rows[strategyId]!.page(page)) {
              LivePage(:final revision) => revision,
              _ => throw StateError('$page is not live'),
            },
            isAttack: isAttack,
          ),
        );

    test(
        'pages on different sides are mixed while the change waits offline, '
        'when a teammate makes them so, and not once every page is switched',
        () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        bool mixed() => editor.container.read(pagesMixSidesProvider);
        if (storeSide(world, pageId) != storeSide(world, 'p2')) {
          editor.strategies.switchSide(allPages: false);
          settle(world);
        }
        final side = storeSide(world, 'p2')!;
        expect(mixed(), isFalse);
        editor.switchTo('p2');
        settle(world);
        editor.switchTo(pageId);
        settle(world);

        world.connection = null;
        settle(world);
        editor.strategies.switchSide(allPages: false);
        expect(mixed(), isTrue);
        settle(world);
        expect(serverSide(world, pageId), side);
        expect(mixed(), isTrue);
        editor.switchTo('p2');
        expect(editor.container.read(mapProvider).isAttack, side);
        expect(mixed(), isTrue);

        editor.strategies.switchSide(allPages: true);
        settle(world);
        expect(editor.container.read(mapProvider).isAttack, !side);
        expect(serverSide(world, 'p2'), side);
        expect(mixed(), isFalse);
        world.connection = 1;
        settle(world);
        expect(mixed(), isFalse);

        teammateSides(world, pageId, side);
        listRead(world);
        settle(world);
        expect(mixed(), isTrue);
        editor.dispose();
      }, addStrategy: false);
    });

    void teammateNeutral(World world, String page, bool value) {
      final row = world.server.rows[strategyId]!.settingsOf(page)!
          as ReadablePageSettings;
      final settings = row.settings!;
      world.server.teammate(
        strategyId,
        store.PageSettingsPatchOp(
          opId: 'teammate-neutral-$page-$value-${world.server.stamp()}',
          pagePublicId: page,
          settings: store.PageSettings(
            agentSize: settings.agentSize,
            abilitySize: settings.abilitySize,
            useNeutralTeamColors: value,
          ),
          expectedPageSettingsRevision: row.revision,
        ),
      );
    }

    Map<String, MarkerSizes> sizesInStore(World world) {
      Map<String, MarkerSizes>? sizes;
      storedPageSizes(world.store, strategyId).then((value) => sizes = value);
      world.async.flushMicrotasks();
      return sizes!;
    }

    test(
        'the marker sizes the store holds per live page are each page\'s own, '
        'the defaults for a page added with no settings, and nothing for a '
        'page whose settings this build cannot read', () {
      inWorld((world) {
        world.pagesOnServer(['p2', 'p3']);
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final rows = world.server.rows[strategyId]!;
        final p3 = rows.settingsOf('p3')!.toJson()! as Map<String, Object?>;
        world.server.rows[strategyId] = rows.withRows([
          UnreadablePageSettings(
            pagePublicId: 'p3',
            stored: {...p3, 'settings': 'not an object'},
            problem: 'its settings are not an object',
          ),
        ]);
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);
        settle(world);
        Reading<StrategyContent>? read;
        world.store.readStrategy(strategyId).then((value) => read = value);
        world.async.flushMicrotasks();
        final seen = (read! as Found<StrategyContent>).value;
        world.store.commitAllAs(
          servedAccount,
          strategyId,
          [
            store.PageAddOp(
              opId: 'add-p4',
              pagePublicId: 'p4',
              sortIndex: seen.pages.length,
              expectedStrategyRevision:
                  (seen.strategy.toJson()! as Map)['revision']! as int,
            ),
          ],
          seen: seen,
        );
        world.async.flushMicrotasks();

        final sizes = sizesInStore(world);
        expect(sizes.keys, unorderedEquals([pageId, 'p2', 'p4']));
        expect(sizes[pageId]!.agentSize, storeAgentSize(world, pageId));
        expect(
          sizes['p4'],
          (agentSize: Settings.agentSize, abilitySize: Settings.abilitySize),
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page restored here whose settings have not been read is left out '
        'of the sizes the store holds', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        restoredButNotRead(world, editor);
        expect(sizesInStore(world).keys, [pageId]);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'the sizes the settings panel reads follow the store: a teammate\'s '
        'size change on another page arrives and the pages differ, and once '
        'Apply to all pages lands they agree again', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final seen = <Map<String, MarkerSizes>>[];
        editor.container.listen<AsyncValue<Map<String, MarkerSizes>>>(
          storePageSizesProvider,
          (_, next) {
            if (next case AsyncData(:final value)) seen.add(value);
          },
          fireImmediately: true,
        );
        settle(world);
        expect(seen, isNotEmpty);

        final row = world.server.rows[strategyId]!.settingsOf('p2')!
            as ReadablePageSettings;
        world.server.teammate(
          strategyId,
          store.PageSettingsPatchOp(
            opId: 'teammate-sizes-p2',
            pagePublicId: 'p2',
            settings: store.PageSettings(
              agentSize: 44,
              abilitySize: row.settings!.abilitySize,
              useNeutralTeamColors: row.settings!.useNeutralTeamColors,
            ),
            expectedPageSettingsRevision: row.revision,
          ),
        );
        listRead(world);
        settle(world);
        expect(seen.last['p2']!.agentSize, 44);
        expect(markerSizesDifferAcrossPages(seen.last.values), isTrue);

        editor.container
            .read(strategySettingsProvider.notifier)
            .updateAgentSize(44);
        settle(world);
        unawaited(editor.strategies.applyMarkerSizesToAllPages());
        settle(world);
        expect(markerSizesDifferAcrossPages(seen.last.values), isFalse);
        expect(seen.last.values.map((sizes) => sizes.agentSize), everyElement(44));
        editor.dispose();
      }, addStrategy: false);
    });


    List<String> faceTypes(_Editor editor) =>
        [for (final face in editor.faces) '${face.runtimeType}'];

    test(
        'a strategy renamed and left before its turn ran is not lost without '
        'a word: the player is told it was not saved', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final waiting = Completer<void>();
        editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => waiting.future);

        editor.strategies.renameStrategy(strategyId, 'Retake A');
        world.settle();
        editor.close();
        waiting.complete();
        settle(world);

        expect(storeStrategy(world).name, isNot('Retake A'));
        expect(faceTypes(editor), ['LeftBeforeSavedFace']);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page renamed from the pages bar and left before its turn ran is not '
        'lost without a word: the player is told it was not saved', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final waiting = Completer<void>();
        editor.container
            .read(storeOwnedProvider.notifier)
            .inTurn(() => waiting.future);

        editor.strategies.renamePage('p2', 'Retake B');
        world.settle();
        editor.close();
        waiting.complete();
        settle(world);

        expect(
          storePages(world).firstWhere((page) => page.publicId == 'p2').name,
          isNot('Retake B'),
        );
        expect(faceTypes(editor), ['LeftBeforeSavedFace']);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a teammate\'s rename that reaches the store while the strategy is '
        'still opening is the title once it opens', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        final storage = Completer<void>();
        _Strategies.storageHeld = storage.future;
        world.openInEditor(strategyId);
        bool? opened;
        editor.strategies
            .openCloudStrategy(strategyId)
            .then((value) => opened = value);
        world.settle(const Duration(seconds: 2));
        expect(opened, isNull);

        world.server.teammate(
          strategyId,
          store.StrategyPatchOp(
            opId: 'teammate-renames-while-opening',
            expectedStrategyRevision:
                world.server.rows[strategyId]!.strategy.revision,
            name: 'Their name',
          ),
        );
        listRead(world);
        world.settle(const Duration(seconds: 2));
        expect(storeStrategy(world).name, 'Their name');
        storage.complete();
        _Strategies.storageHeld = null;
        settle(world);

        expect(opened, isTrue);
        expect(
            editor.container.read(strategyProvider).strategyName, 'Their name');
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'every page\'s side switched while a teammate\'s change to a page it '
        'skipped reaches the store between its read and its commit ends with '
        'every other page on that side', () {
      inWorld((world) {
        world.pagesOnServer(['p2', 'p3']);
        teammateSides(world, 'p3', true);
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(storeSide(world, pageId), isTrue);
        expect(storeSide(world, 'p2'), isFalse);
        expect(storeSide(world, 'p3'), isTrue);

        final session = world.cloud().queue.session.number;
        final held = Completer<void>();
        world.lease.holdNext = held;
        listRead(world, session: session);
        world.async.flushMicrotasks();
        Object? result;
        editor.container
            .read(storePageStructureProvider)
            .sideOfEveryPage(false, except: pageId)
            .then((value) => result = value);
        world.async.flushMicrotasks();
        teammateSides(world, 'p2', true);
        listRead(world, session: session);
        held.complete();
        settle(world);

        for (final page in ['p2', 'p3']) {
          expect(storeSide(world, page), isFalse, reason: page);
          expect(serverSide(world, page), isFalse, reason: page);
        }
        expect(result, isA<EveryPageSaved>());
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral colours turned on while a teammate\'s change to a page it '
        'skipped reaches the store between its read and its commit end with '
        'every other page neutral', () {
      inWorld((world) {
        world.pagesOnServer(['p2', 'p3']);
        teammateNeutral(world, 'p2', true);
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(storeNeutral(world, 'p2'), isTrue);
        expect(storeNeutral(world, 'p3'), isFalse);

        final session = world.cloud().queue.session.number;
        final held = Completer<void>();
        world.lease.holdNext = held;
        listRead(world, session: session);
        world.async.flushMicrotasks();
        Object? result;
        editor.container
            .read(storePageStructureProvider)
            .neutralColoursOfEveryPage(true, except: pageId)
            .then((value) => result = value);
        world.async.flushMicrotasks();
        teammateNeutral(world, 'p2', false);
        listRead(world, session: session);
        held.complete();
        settle(world);

        for (final page in ['p2', 'p3']) {
          expect(storeNeutral(world, page), isTrue, reason: page);
          expect(serverNeutral(world, page), isTrue, reason: page);
        }
        expect(result, isA<EveryPageSaved>());
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral colours this computer cannot save on the other pages say so '
        'about the other pages, not about every page', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        world.lease.refuseNext = 1;
        editor.strategies.applyNeutralTeamColorsToAllPages(true);
        settle(world);

        expect(storeNeutral(world, 'p2'), isFalse);
        expect(faceTypes(editor), ['OtherPagesNotSavedFace']);
        editor.dispose();
      }, addStrategy: false);
    });

    void sameSides(_Editor editor, World world) {
      if (storeSide(world, pageId) != storeSide(world, 'p2')) {
        editor.strategies.switchSide(allPages: false);
        settle(world);
      }
    }

    void teammateRenames(World world, String page, String name) {
      world.server.teammate(
        strategyId,
        store.PagePatchOp(
          opId: 'teammate-renames-$page',
          pagePublicId: page,
          expectedPageRevision: switch (
              world.server.rows[strategyId]!.page(page)) {
            LivePage(:final revision) => revision,
            _ => throw StateError('$page is not live'),
          },
          name: name,
        ),
      );
    }

    test(
        'every page\'s side switched while a teammate renamed another page '
        'the store had not read: the page on screen lands, the other page is '
        'held for the player and shows the server\'s side, and the player is '
        'told once that a change is held, never that the switch was not '
        'saved', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        sameSides(editor, world);
        final before = storeSide(world, 'p2')!;
        teammateRenames(world, 'p2', 'Theirs');

        editor.strategies.switchSide(allPages: true);
        settle(world);

        expect(storeSide(world, pageId), !before);
        expect(serverSide(world, pageId), !before);
        expect(editor.container.read(mapProvider).isAttack, !before);
        expect(storeSide(world, 'p2'), before);
        expect(serverSide(world, 'p2'), before);
        expect(
          editor.saveState.storeOwned?.storeAheadOfServer,
          isA<StoreNeedsUser>()
              .having((needs) => needs.held, 'held', {HeldFor.conflict: 1}),
        );
        expect(
          editor.container.read(cloudSyncStatusProvider),
          CloudSyncStatus.attention,
        );
        expect(editor.faces, [isA<HeldChangedMeanwhileFace>()]);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'every page\'s side switched while a teammate renamed the page on '
        'screen the store had not read: the other page lands, the page on '
        'screen is held for the player, each page shows what the store '
        'holds, and the player is told once that a change is held', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        sameSides(editor, world);
        final before = storeSide(world, pageId)!;
        teammateRenames(world, pageId, 'Theirs');

        editor.strategies.switchSide(allPages: true);
        settle(world);

        expect(storeSide(world, 'p2'), !before);
        expect(serverSide(world, 'p2'), !before);
        expect(storeSide(world, pageId), before);
        expect(serverSide(world, pageId), before);
        expect(editor.container.read(mapProvider).isAttack, before);
        expect(
          editor.saveState.storeOwned?.storeAheadOfServer,
          isA<StoreNeedsUser>()
              .having((needs) => needs.held, 'held', {HeldFor.conflict: 1}),
        );
        expect(
          editor.container.read(cloudSyncStatusProvider),
          CloudSyncStatus.attention,
        );
        expect(editor.faces, [isA<HeldChangedMeanwhileFace>()]);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral colours turned on for every page while a page a teammate '
        'deleted has been restored here but not read change only the page on '
        'screen, and the player is told which page to open', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        restoredButNotRead(world, editor);

        _neutralColours(editor, true);
        settle(world);
        expect(
          editor.faces.single,
          isA<EveryPageBlockedFace>()
              .having((face) => face.pageName, 'page', 'Page 2')
              .having((face) => face.why, 'why', PageBlock.notLoaded),
        );
        expect(storeNeutral(world, pageId), isTrue);
        expect(storeNeutral(world, 'p2'), isNull);
        expect(world.cloud().queue.entries, hasLength(2));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral colours turned on for every page while offline keep the '
        'marker size this computer changed on the other page and has not sent '
        'yet, and land with it once the connection is back', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.switchTo('p2');
        world.show('p2');
        world.connection = null;
        world.settle();
        editor.container
            .read(strategySettingsProvider.notifier)
            .updateAgentSize(33);
        editor.strategies.setUnsaved();
        settle(world);
        editor.switchTo(pageId);

        _neutralColours(editor, true);
        settle(world);
        expect(storeNeutral(world, pageId), isTrue);
        expect(storeNeutral(world, 'p2'), isTrue);

        world.connection = 1;
        settle(world);
        for (final page in [pageId, 'p2']) {
          expect(serverNeutral(world, page), isTrue, reason: page);
        }
        expect(
          switch (world.server.rows[strategyId]!.settingsOf('p2')) {
            ReadablePageSettings(:final settings?) => settings.agentSize,
            _ => null,
          },
          33,
        );
        expect(editor.faces, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'neutral colours turned on for every page while one page\'s settings '
        'are ones this build cannot read change only the page on screen, '
        'write no other readable page, and tell the player which page and to '
        'update', () {
      inWorld((world) {
        world.pagesOnServer(['p2', 'p3']);
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final rows = world.server.rows[strategyId]!;
        final settings =
            rows.settingsOf('p3')!.toJson()! as Map<String, Object?>;
        world.server.rows[strategyId] = rows.withRows([
          UnreadablePageSettings(
            pagePublicId: 'p3',
            stored: {...settings, 'settings': 'not an object'},
            problem: 'its settings are not an object',
          ),
        ]);
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);
        settle(world);

        _neutralColours(editor, true);
        settle(world);
        expect(
          editor.faces.single,
          isA<EveryPageBlockedFace>()
              .having((face) => face.pageName, 'page', 'Page p3')
              .having((face) => face.why, 'why', PageBlock.unreadable),
        );
        expect(serverNeutral(world, pageId), isTrue);
        expect(storeNeutral(world, 'p2'), isFalse);
        expect(serverNeutral(world, 'p2'), isFalse);
        expect(serverNeutral(world, 'p3'), isNull);
        editor.dispose();
      }, addStrategy: false);
    });
  });

  group('the pages of a store-owned strategy', () {
    List<store.PageRow> storePages(World world) {
      Reading<StrategyContent>? read;
      world.store.readStrategy(strategyId).then((value) => read = value);
      world.async.flushMicrotasks();
      return (read! as Found<StrategyContent>).value.pages;
    }

    List<String> live(Iterable<store.PageRow> pages) => [
          for (final page in [
            ...pages.whereType<LivePage>()
          ]..sort((a, b) => a.sortIndex.compareTo(b.sortIndex)))
            page.publicId,
        ];

    List<String> serverPages(World world) =>
        live(world.server.rows[strategyId]!.pages);

    void settle(World world) => world.settle(const Duration(seconds: 30));

    test(
        'a page deleted from the pages bar is in the trash in the store and on '
        'the server, and the editor moves off it', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        editor.switchTo('p2');

        bool? deleted;
        editor.strategies
            .deletePage('p2')
            .then((value) => deleted = value is PageDeleted);
        settle(world);

        expect(deleted, isTrue);
        expect(live(storePages(world)), [pageId]);
        expect(serverPages(world), [pageId]);
        expect(world.server.rows[strategyId]!.page('p2'),
            isA<store.TrashedPage>());
        expect(editor.shownPage, pageId);
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page renamed from the pages bar has its name in the store and on '
        'the server', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        editor.strategies.renamePage('p2', '  Retake B  ');
        settle(world);

        LivePage named(Iterable<store.PageRow> pages) =>
            pages.whereType<LivePage>().firstWhere((p) => p.publicId == 'p2');
        expect(named(storePages(world)).name, 'Retake B');
        expect(named(storePages(world)).isAutoNamed, isFalse);
        final onServer = named(world.server.rows[strategyId]!.pages);
        expect(onServer.name, 'Retake B');
        expect(onServer.isAutoNamed, isFalse);
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page dragged to the front of the pages bar is first in the store '
        'and on the server', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);

        editor.strategies.reorderPage(1, 0);
        settle(world);

        expect(live(storePages(world)), ['p2', pageId]);
        expect(serverPages(world), ['p2', pageId]);
        expect(
          editor.container.read(strategyPageSessionProvider).availablePageIds,
          ['p2', pageId],
        );
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page deleted and restored while offline is live in the store at '
        'once, and on the server once the connection is back', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();

        bool? deleted;
        editor.strategies
            .deletePage('p2')
            .then((value) => deleted = value is PageDeleted);
        settle(world);
        expect(deleted, isTrue);
        expect(live(storePages(world)), [pageId]);

        DeletedPageRestore? restored;
        editor.container
            .read(strategyPageSessionProvider.notifier)
            .restorePageFromTrash('p2')
            .then((value) => restored = value);
        settle(world);
        expect(restored, DeletedPageRestore.restored);
        expect(live(storePages(world)), [pageId, 'p2']);

        world.connection = 1;
        settle(world);
        expect(serverPages(world), [pageId, 'p2']);
        expect(
          editor.container.read(strategyPageSessionProvider).availablePageIds,
          [pageId, 'p2'],
        );
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test('duplicating a served picture offline leaves the upload queue empty',
        () {
      inWorld((world) {
        const picture = 'already-served';
        final editor = _Editor.over(world, pictures: true);
        expect(editor.open(), isTrue);
        final c = editor.container;
        final rows = world.server.rows[strategyId]!;
        world.server.rows[strategyId] = rows.withRows([
          elementFrom(imageRow('placement', pageId, picture)),
        ]);
        final source = remotePageOf(world);
        world.sender.livePageArrived(
          strategyId,
          openPage,
          servedAccount,
          LivePageAnswer(
              RemotePageSnapshot(
                page: source.page,
                content: source.content,
                elements: source.elements,
                lineups: source.lineups,
                assetsById: const {
                  picture: RemoteImageAsset(
                      publicId: picture,
                      provider: 'r2',
                      fileExtension: '.png',
                      width: 1,
                      height: 1,
                      url: 'https://images.example/served.png',
                      legacyStoragePath: null),
                },
              ),
              pagePublicId: pageId,
              point: world.server.stamp()),
        );
        world.settle();
        expect(
            c
                .read(remoteEditorSnapshotProvider)
                .requireValue!
                .assetsById[picture]
                ?.uploadStatus,
            'active');
        world.connection = null;
        c.read(_online.notifier).state = false;
        c.read(pendingMediaBytesProvider.notifier).put((
          accountId: servedAccount.subject,
          strategyPublicId: strategyId,
          assetPublicId: picture,
        ), Uint8List.fromList([137, 80, 78, 71]));
        world.settle();
        expect(c.read(cloudMediaUploadQueueProvider).jobs, isEmpty);

        editor.strategies.addPage();
        settle(world);

        expect(editor.shownPage, isNot(pageId));
        expect(c.read(placedImageProvider).images.single.pictureId, picture);
        final jobs = c.read(cloudMediaUploadQueueProvider).jobs;
        editor.dispose();
        expect(jobs.map((job) => job.assetPublicId), isEmpty);
      }, addStrategy: false);
    });

    test(
        'a page duplicated from the pages bar while offline is opened at '
        'once with a copy of every item on it, and is after its source on the '
        'server once the connection is back', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        List<Object?> positions(String page) => [
              for (final row in world.server.rows[strategyId]!.elementsOn(page))
                if (row case LiveElement(:final payload))
                  payload.data.toJson()['position'],
            ];
        final source = positions(pageId);
        final shownBefore = [
          for (final agent in editor.container.read(agentProvider))
            agent.position,
        ];
        world.connection = null;
        world.settle();

        NewPageGaps? gaps;
        editor.strategies.addPage().then((value) => gaps = value);
        settle(world);

        expect(gaps, (
          unsavedEdits: false,
          waitingForCloud: false,
          notSaved: false,
        ));
        final added = live(storePages(world)).last;
        expect(live(storePages(world)), [pageId, added]);
        expect(editor.shownPage, added);
        expect(editor.notRead, isNull);
        expect(
          [
            for (final agent in editor.container.read(agentProvider))
              agent.position,
          ],
          shownBefore,
        );

        world.connection = 1;
        settle(world);
        expect(serverPages(world), [pageId, added]);
        expect(editor.shownPage, added);
        expect(positions(added), source);
        expect(source, isNotEmpty);
        expect(editor.told, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page holding an item this build cannot send is not duplicated: '
        'nothing is added and the player is told which page', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final rows = world.server.rows[strategyId]!;
        final first =
            rows.elementsOn(pageId).first.toJson()! as Map<String, Object?>;
        world.server.rows[strategyId] = rows.withRows([
          UnreadableElement(
            publicId: 'from-a-newer-build',
            pagePublicId: pageId,
            stored: {
              ...first,
              'publicId': 'from-a-newer-build',
              'sortIndex': 70,
              'createdAt': firstLife + 70,
              'payload': {
                'kind': 'agent',
                'payloadVersion': 1,
                'data': 'not an object',
              },
            },
            problem: 'its data is not an object',
            reason: const FromNewerBuild(),
          ),
        ]);
        final read = (world.server.answerNow(
          ReadCall(strategyId, pageId, servedAccount),
        ) as StoreReadAnswered)
            .base;
        final session = world.cloud().queue.session.number;
        world.store.readStrategy(strategyId).then((_) {
          world.store.record(servedAccount, strategyId, [
            BaseArrived(read, session: session, point: world.server.stamp()),
          ]);
        });
        settle(world);
        expect(
          editor.storeElement('from-a-newer-build'),
          isA<UnreadableElement>(),
        );

        NewPageGaps? gaps;
        editor.strategies.addPage().then((value) => gaps = value);
        settle(world);

        expect(gaps, isNotNull);
        expect(live(storePages(world)), [pageId]);
        expect(serverPages(world), [pageId]);
        expect(editor.shownPage, pageId);
        expect(
          editor.faces.single,
          isA<CopyCannotCopyFace>()
              .having((face) => face.pageName, 'page', 'Page 1'),
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page whose settings this build cannot read is not duplicated: '
        'nothing is added and the player is told which page', () {
      inWorld((world) {
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.secondPageOnServer();
        final rows = world.server.rows[strategyId]!;
        final settings =
            rows.settingsOf('p2')!.toJson()! as Map<String, Object?>;
        world.server.rows[strategyId] = rows.withRows([
          UnreadablePageSettings(
            pagePublicId: 'p2',
            stored: {...settings, 'settings': 'not an object'},
            problem: 'its settings are not an object',
          ),
        ]);
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);
        settle(world);
        editor.switchTo('p2');
        world.show('p2');
        expect(editor.notRead, isNull);
        expect(
          world.rowOf((content) => content.settings['p2']),
          isA<UnreadablePageSettings>(),
        );

        editor.strategies.addPage();
        settle(world);

        expect(live(storePages(world)), [pageId, 'p2']);
        expect(serverPages(world), [pageId, 'p2']);
        expect(editor.shownPage, 'p2');
        expect(
          editor.faces,
          contains(isA<CopyCannotCopyFace>()
              .having((face) => face.pageName, 'page', 'Page 2')),
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'deleting the page on screen after its last edit was not saved '
        'deletes nothing and tells the player the edit was not saved', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();
        editor.edit((agents) {
          world.lease.refuseNext = 1;
          agents.updatePosition(const Offset(300, 400), 'a1');
        });
        settle(world);
        expect(editor.saveState.storeOwned?.canvasAheadOfStore, isTrue);
        editor.told.clear();

        world.lease.refuseNext = 1;
        bool? deleted;
        editor.strategies
            .deletePage(pageId)
            .then((value) => deleted = value is PageDeleted);
        settle(world);

        expect(deleted, isFalse);
        expect(live(storePages(world)), [pageId, 'p2']);
        expect(editor.shownPage, pageId);
        expect(editor.agentAt('a1'), const Offset(300, 400));
        expect(editor.told, contains(NotSavedHereFace));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'deleting the page on screen after a teammate moved an item on it that '
        'the canvas has not drawn yet asks the player before it goes', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        final before = editor.agentAt('a1');
        editor.pressOffCanvas();
        editor.teammateSeen((world) => _teammateMovesTo(world, 'a1', 900, 900));
        expect(
          editor.storePosition('a1'),
          const Offset(900, 900),
          reason: 'the store holds the teammate\'s move',
        );
        expect(editor.agentAt('a1'), before,
            reason: 'the canvas has not drawn it');

        editor.strategies.deletePage(pageId);
        settle(world);
        editor.releaseOffCanvas();
        settle(world);

        expect(world.server.rows[strategyId]!.page(pageId), isA<LivePage>());
        expect(editor.heldForPlayer(world), isNotEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page dragged after another lands after it even when a teammate '
        'reordered the pages before the drag was saved', () {
      inWorld((world) {
        world.pagesOnServer(['p2', 'p3']);
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        expect(live(storePages(world)), [pageId, 'p2', 'p3']);
        final listed = world.server.rows[strategyId]!;
        world.server.teammate(
          strategyId,
          store.PageReorderOp(
            opId: 'teammate-puts-p3-first',
            pagePublicId: 'p3',
            sortIndex: 0,
            expectedStrategyRevision: listed.strategy.revision,
          ),
        );
        world.store.record(servedAccount, strategyId, [
          BaseArrived(
            world.server.headerOf(strategyId),
            session: world.cloud().queue.session.number,
            point: world.server.stamp(),
          ),
        ]);

        editor.strategies.reorderPage(0, 2);
        settle(world);

        expect(serverPages(world), ['p3', pageId, 'p2']);
        expect(live(storePages(world)), ['p3', pageId, 'p2']);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page whose delete is still waiting to be sent is offered in '
        'Recently deleted', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();
        editor.strategies.deletePage('p2');
        settle(world);
        expect(live(storePages(world)), [pageId]);

        final offered = editor.container.listen(
          hasTrashedPagesProvider,
          (_, __) {},
        );
        settle(world);
        expect(offered.read().valueOrNull, isTrue);
        offered.close();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'with the page on screen not read yet, renaming another page saves, '
        'and + says the page has not loaded', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();
        editor.switchTo('p2');
        expect(editor.notRead?.pagePublicId, 'p2');

        editor.strategies.renamePage(pageId, 'Default');
        settle(world);
        expect(
          storePages(world)
              .whereType<LivePage>()
              .firstWhere((page) => page.publicId == pageId)
              .name,
          'Default',
        );

        editor.strategies.addPage();
        settle(world);
        expect(live(storePages(world)), [pageId, 'p2']);
        expect(editor.told, contains(CopyNeedsContentFace));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a restore this computer could not save tells the player why, in the '
        'store\'s words', () {
      inWorld((world) {
        world.secondPageOnServer();
        final editor = _Editor.over(world);
        expect(editor.open(), isTrue);
        world.connection = null;
        world.settle();
        editor.strategies.deletePage('p2');
        settle(world);
        editor.told.clear();

        world.lease.refuseNext = 1;
        DeletedPageRestore? restored;
        editor.container
            .read(strategyPageSessionProvider.notifier)
            .restorePageFromTrash('p2')
            .then((value) => restored = value);
        settle(world);

        expect(restored, isNot(DeletedPageRestore.restored));
        expect(live(storePages(world)), [pageId]);
        expect(editor.told, contains(PageChangeNotSavedFace));
        editor.dispose();
      }, addStrategy: false);
    });
  });

  group('the deleted-page notice opened before the trash list has the page',
      () {
    void listArrives(
      World world,
      int session, {
      bool withThePageInTheTrash = false,
    }) {
      final listed = world.server.headerOf(strategyId);
      unawaited(world.store.record(servedAccount, strategyId, [
        BaseArrived(
          HeaderRead(
            strategy: listed.strategy,
            pages: listed.pages,
            settings: listed.settings,
            role: listed.role,
            trash: TrashKnown([
              if (withThePageInTheTrash)
                switch (store.PageRow.decode({
                  ...world.server.rows[strategyId]!.page(pageId)!.toJson()!
                      as Map<String, Object?>,
                  'deletedAt': DateTime.now().millisecondsSinceEpoch,
                  'restorableUntil': DateTime.now()
                      .add(const Duration(days: 30))
                      .millisecondsSinceEpoch,
                  'deletedBy': {'name': 'Jules'},
                })) {
                  Read(value: final ConfirmedTrashedPage page) => page,
                  final other => throw StateError('$other'),
                },
            ]),
          ),
          session: session,
          point: world.server.stamp(),
        ),
      ]));
    }

    ({World world, _Editor editor, int session}) editedPageAnsweredGone({
      bool listArrivesFirst = false,
    }) {
      late World world;
      late _Editor editor;
      late int session;
      inWorld((opened) {
        world = opened..secondPageOnServer();
        editor = _Editor.over(world);
        editor.container.listen(storeWorkPagesProvider, (_, __) {});
        expect(editor.open(), isTrue);
        editor.server.silent.add(pageId);
        world.connection = null;
        world.settle();
        session = world.cloud().queue.session.number;
        listArrives(world, session);
        editor.container
            .read(agentProvider.notifier)
            .updatePosition(const Offset(300, 400), 'a1');
        world.settle(const Duration(seconds: 5));
        world.server.teammate(
          strategyId,
          store.PageDeleteOp(
            opId: 'teammate-deletes-shown',
            pagePublicId: pageId,
            expectedStrategyRevision:
                world.server.rows[strategyId]!.strategy.revision,
          ),
        );
        if (listArrivesFirst) listArrives(world, session);
        unawaited(world.store.record(servedAccount, strategyId, [
          BaseArrived(
            const PageGone(pageId),
            session: session,
            point: world.server.stamp(),
          ),
        ]));
        world.settle(const Duration(seconds: 5));
      }, addStrategy: false, keepOpen: true);
      return (world: world, editor: editor, session: session);
    }

    Future<void> settleBoth(WidgetTester tester, World world) async {
      for (var turn = 0; turn < 4; turn++) {
        world.settle();
        await tester.pumpAndSettle();
      }
    }

    Future<void> showNotice(WidgetTester tester, _Editor editor) async {
      final page = editor.container.read(strategyPageSessionProvider).deletedPage;
      expect(page?.pageId, pageId);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: editor.container,
        child: ToastificationWrapper(
          child: ShadApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => ShadButton(
                  onPressed: () => DeletedPageDialog.show(context, page!),
                  child: const SizedBox(width: 40, height: 20),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byType(ShadButton));
    }

    testWidgets(
        'offers Restore, still does after a press the store cannot take yet, '
        'and restores the page once the list has it', (tester) async {
      final (:world, :editor, :session) = editedPageAnsweredGone();
      await showNotice(tester, editor);
      await settleBoth(tester, world);
      expect(find.text('Restore page'), findsOneWidget);

      await tester.tap(find.text('Restore page'));
      await settleBoth(tester, world);
      expect(find.text('Restore page'), findsOneWidget);
      expect(
        find.textContaining('Could not confirm the page was restored'),
        findsOneWidget,
      );

      listArrives(world, session, withThePageInTheTrash: true);
      await settleBoth(tester, world);
      await tester.tap(find.text('Restore page'));
      await settleBoth(tester, world);
      expect(find.byType(DeletedPageDialog), findsNothing);

      world.connection = 1;
      await settleBoth(tester, world);
      expect(world.server.rows[strategyId]!.page(pageId), isA<LivePage>());
      await tester.pumpWidget(const SizedBox());
      editor.dispose();
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets(
        'offers only Discard when the list without the page came before the '
        'answer that the page is gone', (tester) async {
      final (:world, :editor, session: _) =
          editedPageAnsweredGone(listArrivesFirst: true);
      await showNotice(tester, editor);
      await settleBoth(tester, world);
      expect(find.text('Restore page'), findsNothing);
      expect(find.text('Discard changes'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      editor.dispose();
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets(
        'offers only Discard once a newer list does not have the page, which '
        'the empty trash a viewer is sent does not tell', (tester) async {
      final (:world, :editor, :session) = editedPageAnsweredGone();
      await showNotice(tester, editor);
      await settleBoth(tester, world);
      await tester.tap(find.text('Restore page'));
      await settleBoth(tester, world);

      world.server.roles[strategyId] = StoreReadRole.viewer;
      listArrives(world, session);
      await settleBoth(tester, world);
      expect(find.text('Restore page'), findsOneWidget);

      world.server.roles[strategyId] = StoreReadRole.editor;
      listArrives(world, session);
      await settleBoth(tester, world);
      expect(find.textContaining('Could not confirm'), findsNothing);
      expect(find.text('Restore page'), findsNothing);
      expect(find.text('Discard changes'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      editor.dispose();
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('a copy to the next page of a store-owned strategy', () {
    PageContent storePage(World world, String page) {
      Reading<PageContent>? read;
      world.store.readPage(strategyId, page).then((value) => read = value);
      world.async.flushMicrotasks();
      return (read! as Found<PageContent>).value;
    }

    List<String> copiesOf(World world, String page, String id) => [
          for (final row in storePage(world, page).elements)
            if (row is LiveElement && pageCopyRoot(row.publicId) == id)
              row.publicId,
        ];

    PageCopyResult? copyItem(_Editor editor, String id) {
      PageCopyResult? result;
      editor.strategies
          .copyPlacedWidgetToAdjacentPage(
            widgetId: id,
            direction: PageTransitionDirection.forward,
          )
          .then((value) => result = value);
      editor.world.settle(const Duration(seconds: 30));
      return result;
    }

    _Editor onFirstPage(
      World world, {
      required bool nextPageRead,
      bool pictures = false,
    }) {
      world.secondPageOnServer();
      final editor = _Editor.over(world, pictures: pictures);
      expect(editor.open(), isTrue);
      if (nextPageRead) world.show('p2');
      world.settle(const Duration(seconds: 30));
      expect(editor.shownPage, pageId);
      return editor;
    }

    test(
        'an item is copied through the store, reaches the server, and the '
        'old queue holds nothing', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        expect(copyItem(editor, 'a1'), PageCopyResult.copied);
        final copies = copiesOf(world, 'p2', 'a1');
        expect(copies, hasLength(1));
        world.settle(const Duration(seconds: 30));
        expect(world.server.rows[strategyId]!.element(copies.single),
            isA<LiveElement>());
        expect(editor.oldQueueHoldsWork, isFalse);
        expect(editor.shownPage, pageId);
        expect(editor.agents, contains('a1'));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a second copy of the same item finds it already there and adds '
        'nothing', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        expect(copyItem(editor, 'a1'), PageCopyResult.copied);
        expect(copyItem(editor, 'a1'), PageCopyResult.alreadyThere);
        expect(copiesOf(world, 'p2', 'a1'), hasLength(1));
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'onto a page this computer has not read, nothing is copied and the '
        'player is told the page has not loaded', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: false);
        expect(storePage(world, 'p2').content, isA<ContentNotRead>());
        final sends = world.server.calls.length;
        expect(copyItem(editor, 'a1'), PageCopyResult.toldOnScreen);
        expect(
          editor.faces.single,
          isA<CopyNotLoadedFace>()
              .having((face) => face.pageName, 'page', 'Page 2'),
        );
        expect(copiesOf(world, 'p2', 'a1'), isEmpty);
        expect(world.server.calls, hasLength(sends));
        expect(editor.oldQueueHoldsWork, isFalse);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'onto a page deleted since the menu was built, nothing is copied and '
        'the player is told the page was deleted', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        world.teammateDeletesPage('p2');
        world.recordRead([world.server.headerOf(strategyId)]);
        final sends = world.server.calls.length;
        expect(copyItem(editor, 'a1'), PageCopyResult.toldOnScreen);
        expect(editor.faces.single, isA<PageChangePageGoneFace>());
        expect(world.server.calls, hasLength(sends));
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page the store cannot read back saves nothing, and the player is '
        'told it was not saved', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        world.store.unload(strategyId);
        world.async.flushMicrotasks();
        world.lease.failEntriesUnder = store.digestOf('p2');
        final sends = world.server.calls.length;
        expect(copyItem(editor, 'a1'), PageCopyResult.toldOnScreen);
        expect(editor.faces.single, isA<PageChangeNotSavedFace>());
        world.lease.failEntriesUnder = null;
        expect(copiesOf(world, 'p2', 'a1'), isEmpty);
        expect(world.server.calls, hasLength(sends));
        editor.dispose();
      }, addStrategy: false);
    });

    test('the store answers a copy onto a page it does not list as not made',
        () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        PageChange? change;
        editor.container
            .read(storePageStructureProvider)
            .copyOnto(
              'no-such-page',
              check: const NotChecked(),
              holdsIt: (_) => false,
              lastSortIndex: StorePageStructure.lastElementSortIndex,
              op: (_) => throw StateError('no op is asked for'),
            )
            .then((value) => change = value);
        world.settle();
        expect(change, isA<PageChangeNotMade>());
        editor.dispose();
      }, addStrategy: false);
    });

    int pageReads(_Editor editor) => [
          for (final call in editor.server.calls)
            if (call == 'query page:getSnapshot') call,
        ].length;

    test(
        'a page a teammate copied the item onto since this computer last read '
        'it: one read of the page finds the teammate\'s copy, and the item is '
        'already there', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        final a1 = world.server.rows[strategyId]!.element('a1')! as LiveElement;
        final teammateCopy = newPageCopyId('a1');
        world.server.teammate(
          strategyId,
          store.ElementAddOp(
            opId: 'teammate-copy',
            elementPublicId: teammateCopy,
            pagePublicId: 'p2',
            payload: a1.payload,
            sortIndex: 0,
          ),
        );
        final reads = pageReads(editor);
        expect(copyItem(editor, 'a1'), PageCopyResult.alreadyThere);
        expect(pageReads(editor) - reads, 1);
        world.settle(const Duration(seconds: 30));
        expect(
          [
            for (final row in world.server.rows[strategyId]!.elementsOn('p2'))
              row.publicId,
          ],
          [teammateCopy],
        );
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page a teammate added to since this computer last read it: the copy '
        'goes after the teammate\'s item', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        final a1 = world.server.rows[strategyId]!.element('a1')! as LiveElement;
        world.server.teammate(
          strategyId,
          store.ElementAddOp(
            opId: 'teammate-add',
            elementPublicId: 'teammate-item',
            pagePublicId: 'p2',
            payload: a1.payload,
            sortIndex: 7,
          ),
        );
        expect(copyItem(editor, 'a1'), PageCopyResult.copied);
        world.settle(const Duration(seconds: 30));
        final copy = world.server.rows[strategyId]!
            .elementsOn('p2')
            .whereType<LiveElement>()
            .singleWhere((row) => pageCopyRoot(row.publicId) == 'a1');
        expect(copy.sortIndex, 8);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'offline, nothing is read and nothing is copied, and the player is '
        'told the page could not be checked', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true, pictures: true);
        world.connection = null;
        editor.container.read(_online.notifier).state = false;
        world.settle();
        final reads = pageReads(editor);
        expect(copyItem(editor, 'a1'), PageCopyResult.toldOnScreen);
        expect(pageReads(editor) - reads, 0);
        expect(
          editor.faces.single,
          isA<CopyNotCheckedFace>()
              .having((face) => face.pageName, 'page', 'Page 2'),
        );
        expect(copiesOf(world, 'p2', 'a1'), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a read the server refuses copies nothing, and the player is told the '
        'page could not be checked', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        editor.server.refusing = 'INTERNAL_ERROR';
        expect(copyItem(editor, 'a1'), PageCopyResult.toldOnScreen);
        editor.server.refusing = null;
        expect(editor.faces.single, isA<CopyNotCheckedFace>());
        expect(copiesOf(world, 'p2', 'a1'), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a page made here whose add landed with its answer lost, where a '
        'teammate copied the item since: the check finds the copy, and the '
        'item is already there', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        editor.switchTo('p2');
        world.settle(const Duration(seconds: 5));
        world.server.answerNext(strategyId, (call) async {
          world.server.applyAll(call);
          return const StoreBatchLost(store.TransportFailure.network, 'lost');
        });
        editor.strategies.addPage();
        world.settle(const Duration(milliseconds: 400));
        world.sender.hold('the add stays unanswered');
        final made = editor.shownPage!;
        expect(made, isNot('p2'));
        expect(world.server.rows[strategyId]!.page(made), isNotNull);
        editor.switchTo('p2');
        world.settle(const Duration(seconds: 5));
        editor.edit(
          (agents) => agents.addAgent(_agent('x', const Offset(70, 80))),
        );
        world.settle(const Duration(seconds: 5));
        expect(
          world
              .cloud()
              .queue
              .entries
              .whereType<store.PendingOp>()
              .map((e) => e.op),
          contains(isA<store.PageAddOp>()),
        );
        final storeLife = store.createdAtOf(storePage(world, made).page);
        final serverLife =
            store.createdAtOf(world.server.rows[strategyId]!.page(made)!);
        expect(storeLife, isNot(serverLife));
        final x = storePage(world, 'p2')
            .elements
            .whereType<LiveElement>()
            .singleWhere((row) => row.publicId == 'x');
        world.server.teammate(
          strategyId,
          store.ElementAddOp(
            opId: 'teammate-copy-x',
            elementPublicId: newPageCopyId('x'),
            pagePublicId: made,
            payload: x.payload,
            sortIndex: 0,
          ),
        );
        expect(copyItem(editor, 'x'), PageCopyResult.alreadyThere);
        expect(copiesOf(world, made, 'x'), isEmpty);
        world.sender.release();
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'offline, onto a page made on this computer and not sent yet, the copy '
        'is made without a read', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true, pictures: true);
        editor.switchTo('p2');
        world.settle(const Duration(seconds: 5));
        world.connection = null;
        editor.container.read(_online.notifier).state = false;
        world.settle();
        editor.strategies.addPage();
        world.settle(const Duration(seconds: 5));
        final made = editor.shownPage!;
        expect(made, isNot('p2'));
        editor.switchTo('p2');
        world.settle(const Duration(seconds: 5));
        editor.edit(
            (agents) => agents.addAgent(_agent('x', const Offset(70, 80))));
        world.settle(const Duration(seconds: 5));
        final reads = pageReads(editor);
        expect(copyItem(editor, 'x'), PageCopyResult.copied);
        expect(pageReads(editor) - reads, 0);
        expect(copiesOf(world, made, 'x'), hasLength(1));
        expect(editor.faces, isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'another strategy opened while the page is being checked: nothing is '
        'copied, and the player is told it was not saved', () {
      inWorld((world) {
        world.addOtherStrategy();
        final editor = onFirstPage(world, nextPageRead: true);
        editor.server
          ..holdingReadsOf = Completer<void>()
          ..heldPage = 'p2';
        PageCopyResult? result;
        editor.strategies
            .copyPlacedWidgetToAdjacentPage(
              widgetId: 'a1',
              direction: PageTransitionDirection.forward,
            )
            .then((value) => result = value);
        world.settle(const Duration(milliseconds: 100));
        expect(result, isNull);
        expect(editor.open(otherStrategy), isTrue);
        editor.server.holdingReadsOf!.complete();
        world.settle(const Duration(seconds: 5));
        expect(result, PageCopyResult.toldOnScreen);
        expect(editor.faces.last, isA<PageChangeNotSavedFace>());
        expect(copiesOf(world, 'p2', 'a1'), isEmpty);
        editor.dispose();
      }, addStrategy: false);
    });

    test(
        'a lineup is copied through the store as one group, reaches the '
        'server, and the old queue holds nothing', () {
      inWorld((world) {
        final editor = onFirstPage(world, nextPageRead: true);
        final smoke = AgentData.agents[AgentType.brimstone]!.abilities[2];
        editor.container.read(lineUpProvider.notifier).addCopies(LineUpGraph(
              origins: [
                LineUpOrigin(
                  id: 'lo',
                  agent: PlacedAgent(
                    id: 'lo',
                    type: AgentType.brimstone,
                    position: const Offset(650, 700),
                    lineUpID: 'lo',
                  ),
                ),
              ],
              landings: [
                LineUpLanding(
                  id: 'll',
                  ability: PlacedAbility(
                    id: 'll',
                    data: smoke,
                    position: const Offset(760, 560),
                    lineUpID: 'll',
                  ),
                ),
              ],
              links: [
                LineUpLink(id: 'lk', originId: 'lo', landingId: 'll'),
              ],
            ));
        world.settle(const Duration(seconds: 30));
        PageCopyResult? result;
        editor.strategies.copyLineUpsToAdjacentPage(
          linkIds: {'lk'},
          direction: PageTransitionDirection.forward,
        ).then((value) => result = value);
        world.settle(const Duration(seconds: 30));
        expect(result, PageCopyResult.copied);
        final groups =
            storePage(world, 'p2').lineupGroups.whereType<LiveLineupGroup>();
        expect(groups, hasLength(1));
        world.settle(const Duration(seconds: 30));
        expect(
          world.server.rows[strategyId]!.lineupGroup(groups.single.publicId),
          isA<LiveLineupGroup>(),
        );
        expect(editor.oldQueueHoldsWork, isFalse);
        expect(editor.shownPage, pageId);

        result = null;
        editor.strategies.copyLineUpsToAdjacentPage(
          linkIds: {'lk'},
          direction: PageTransitionDirection.forward,
        ).then((value) => result = value);
        world.settle(const Duration(seconds: 30));
        expect(result, PageCopyResult.alreadyThere);
        expect(
          storePage(world, 'p2').lineupGroups.whereType<LiveLineupGroup>(),
          hasLength(1),
        );
        editor.dispose();
      }, addStrategy: false);
    });
  });
}

Offset? _positionIn(Object? row) => switch (row) {
      LiveElement(:final payload) => switch (
            payload.data.toJson()['position']) {
          {'dx': final num dx, 'dy': final num dy} =>
            Offset(dx.toDouble(), dy.toDouble()),
          _ => null,
        },
      _ => null,
    };

extension on World {
  ElementRow? storeRowOf(String id) {
    Reading<PageContent>? read;
    this.store.readPage(strategyId, pageId).then((value) => read = value);
    async.flushMicrotasks();
    return (read! as Found<PageContent>)
        .value
        .elements
        .where((row) => row.publicId == id)
        .firstOrNull;
  }
}

extension on _Editor {
  void saveAnItemFirst() {
    container
        .read(agentProvider.notifier)
        .addAgent(_agent('first', const Offset(200, 200)));
    world.settle(const Duration(seconds: 30));
    expectSaved();
  }

  void addThenMoveWhileStopped(RefusingLease lease) {
    final doubt = (lease.landsInDoubtNext, lease.inDoubtNext);
    lease
      ..landsInDoubtNext = 0
      ..inDoubtNext = 0;
    saveAnItemFirst();
    lease
      ..landsInDoubtNext = doubt.$1
      ..inDoubtNext = doubt.$2;
    container
        .read(agentProvider.notifier)
        .addAgent(_agent('x', const Offset(500, 500)));
    world.settle(const Duration(seconds: 5));
    expect(saveState.storeOwned?.canvasAheadOfStore, isTrue);
    container
        .read(agentProvider.notifier)
        .updatePosition(const Offset(961, 456), 'x');
    world.settle(const Duration(seconds: 5));
    expect(agentAt('x'), const Offset(961, 456));
    expect(saveState.storeOwned?.canvasAheadOfStore, isTrue);
  }

  World reopen(
    store.MemoryStorage storage, {
    void Function(World reopened)? before,
    void Function(World reopened)? rightAfterRebind,
  }) {
    world.sender.dispose();
    world.settle();
    final reopened = World.open(
      world.async,
      storage: storage,
      server: world.server,
    );
    container.read(storeLiveResultsProvider).attach(reopened.sender);
    reopened.openInEditor(strategyId);
    if (before != null) {
      reopened.settle(const Duration(seconds: 30));
      before(reopened);
      reopened.settle(const Duration(seconds: 30));
    }
    (container.read(cloudSenderProvider.notifier) as _Running)
        .replace(reopened.sender);
    rightAfterRebind?.call(reopened);
    reopened.settle(const Duration(seconds: 30));
    expect(owned?.store, same(reopened.store));
    return reopened;
  }
}
