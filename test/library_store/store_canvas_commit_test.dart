import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/collab_models.dart';
import 'package:icarus/collab/convex_strategy_repository.dart';
import 'package:icarus/collab/durable_strategy_outbox.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/const/app_provider_container.dart';
import 'package:icarus/library_store/cloud_sender.dart';
import 'package:icarus/library_store/cloud_sender_provider.dart';
import 'package:icarus/library_store/library_store_switch.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/const/placed_classes.dart';
import 'package:icarus/providers/agent_provider.dart';
import 'package:icarus/providers/editor_operation_provider.dart';
import 'package:icarus_library/icarus_library.dart'
    show DeletedElement, ElementRow, Found, LiveElement, PageContent, Reading;
import 'package:icarus/providers/auth_provider.dart';
import 'package:icarus/providers/collab/cloud_copy_scope_provider.dart';
import 'package:icarus/providers/collab/cloud_media_upload_queue_provider.dart';
import 'package:icarus/providers/collab/convex_connection_provider.dart';
import 'package:icarus/providers/collab/remote_strategy_snapshot_provider.dart';
import 'package:icarus/providers/collab/strategy_op_queue_provider.dart';
import 'package:icarus/providers/in_app_debug_provider.dart';
import 'package:icarus/providers/strategy_page_session_provider.dart';
import 'package:icarus/providers/strategy_provider.dart';
import 'package:icarus/providers/strategy_save_state_provider.dart';
import 'package:icarus/strategy/store_save_facts.dart';
import 'package:icarus/strategy/strategy_page_source.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

import '../opens_now_support.dart';
import 'cloud_sender_live_test.dart' show LivePageServer, stampOf, theList;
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
  final sent = <String>[];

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

final class _Editor {
  _Editor._(this.world, this.server, this.oldQueue, this.container);

  final World world;
  final _TwoStrategiesServer server;
  final _OldQueueServer oldQueue;
  final ProviderContainer container;

  static _Editor over(World world) {
    const cloud = CloudStoreSend(ownsEditor: true);
    TestWidgetsFlutterBinding.ensureInitialized();
    final server = _TwoStrategiesServer(world);
    final oldQueue = _OldQueueServer(IcarusConvexApi(server));
    final store = MemoryDurableStrategyOutboxStore();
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
    ]);
    container.read(storeLiveResultsProvider).attach(world.sender);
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

  bool get oldQueueHoldsWork =>
      container.read(strategyOpQueueProvider.notifier).holdsWorkFor(strategyId);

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

PlacedAgent _agent(String id, Offset at) =>
    PlacedAgent(id: id, type: AgentType.jett, position: at, isAlly: true);

List<String> _storeReports() => [
      for (final entry in appProviderContainer.read(inAppDebugProvider))
        if (entry.source == 'strategy_page_source:store' ||
            entry.source == 'strategy_op_queue:store_owned')
          entry.message,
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => appProviderContainer = ProviderContainer());
  setUp(
      () => appProviderContainer.read(inAppDebugProvider.notifier).clearLogs());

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
}
