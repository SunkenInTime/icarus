@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/convex_client.dart';
import 'package:icarus/collab/generated/generated.dart';
import 'package:icarus/collab/transport/convex_transport.dart';
import 'package:icarus/collab/transport/convex_transport_adapter.dart';

import 'load_convex_bundle.dart';
import 'socket_log_web.dart';

const _deploymentUrl = String.fromEnvironment('CONVEX_URL');
const _tokenUrl = String.fromEnvironment('GAUNTLET_TOKEN_URL');
const _bundleUrl = String.fromEnvironment('CONVEX_BUNDLE_URL');
const _protocol = 6.0;
const _patience = Duration(seconds: 30);

Future<T> _within<T>(Future<T> future, String what) =>
    future.timeout(_patience, onTimeout: () => fail('$what within $_patience'));

Future<void> _until(bool Function() done, String what) async {
  final deadline = DateTime.now().add(_patience);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('$what within $_patience');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

@JS('fetch')
external JSPromise<_JsResponse> _fetch(String url);

extension type _JsResponse._(JSObject _) implements JSObject {
  external JSPromise<JSString> text();
}

Future<String> _mintedToken(int seconds) async {
  final response = await _fetch('$_tokenUrl?seconds=$seconds').toDart;
  return (await response.text().toDart).toDart;
}

List<String> _names(Object? tree) => [
      for (final folder in tree! as List<FoldersListTreeResultItem>)
        folder.name,
    ];

void main() {
  test(
    'across a reconnect, a held answer keeps its connection and a group '
    'waits for every member on the new one',
    () async {
      final subscriptions = <StreamSubscription<Object?>>[];
      final ordinary = <SubscriptionHandle>[];
      final socketLog = SocketLog.install();
      final control = socketLog.control;
      addTearDown(() async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
        for (final handle in ordinary) {
          handle.cancel();
        }
        socketLog.uninstall();
      });
      await loadConvexBundle(_bundleUrl);
      await ConvexClient.initialize(
        const ConvexConfig(
          deploymentUrl: _deploymentUrl,
          clientId: 'icarus-stamped-transport-reconnect',
          operationTimeout: _patience,
          stamped: true,
        ),
      );
      final client = ConvexClient.instance;
      addTearDown(client.dispose);
      var tokensFetched = 0;
      await client.setAuthWithRefresh(
        fetchToken: () => _mintedToken(++tokensFetched == 1 ? 20 : 7200),
      );
      final transport = StampedPlatformTransport(client);
      final api = IcarusConvexApi(transport);
      await api.users.ensureCurrentUser(clientProtocolVersion: _protocol);
      int opened() => socketLog.opened;

      final heldByOrdinary = Completer<void>();
      ordinary.add(
        await client.subscribeValue(
          name: 'folders:listTree',
          args: const {'scope': 'shared'},
          onUpdate: (_) {
            if (!heldByOrdinary.isCompleted) heldByOrdinary.complete();
          },
          onError: (_) {},
        ),
      );
      await _within(heldByOrdinary.future, 'no ordinary answer');
      final firstSocket = opened();
      control['hold'] = true.toJS;
      control.callMethod<JSAny?>('closeAll'.toJS);
      await _until(() => opened() > firstSocket, 'no new socket');
      final shared = api.folders.listTree(
        scope: const ConvexOptional.present(FoldersListTreeArgsScope.shared),
      );
      final firstStamped = await _within(
        shared.stampedOn(transport).fetch(),
        'no answer to the first stamped read',
      );
      expect(
        firstStamped.stamp.connection,
        firstSocket,
        reason: 'the first stamped read after a reopen, of a value an '
            'ordinary watch held, keeps the old connection',
      );
      control.callMethod<JSAny?>('release'.toJS);
      final all = api.folders.listTree(
        scope: const ConvexOptional.present(FoldersListTreeArgsScope.all),
      );
      final owned = api.folders.listTree(
        scope: const ConvexOptional.present(FoldersListTreeArgsScope.owned),
      );

      final held = <Stamped<List<FoldersListTreeResultItem>>>[];
      subscriptions.add(all.stampedOn(transport).watch().listen(held.add));
      final grouped = <Stamped<List<Object?>>>[];
      subscriptions.add(
        StampedConvexQuery.watchTogether(transport, [all, owned])
            .listen(grouped.add),
      );
      await _until(() => held.isNotEmpty && grouped.isNotEmpty, 'no answer');
      final before = (await transport.generation()).connection;
      expect(held.last.stamp.connection, before);
      expect(grouped.last.stamp.connection, before);

      control['hold'] = true.toJS;
      control['dropOwned'] = true.toJS;
      control.callMethod<JSAny?>('closeAll'.toJS);
      await _until(
        () {
          unawaited(
            transport.generation().then((now) => _now = now.connection),
          );
          return _now > before;
        },
        'the socket did not open again',
      );

      final cached =
          await _within(all.stampedOn(transport).fetch(), 'no cached answer');
      expect(cached.stamp.connection, before,
          reason: 'a value held from the old connection keeps its number');
      final secondListener = Completer<Stamped<Object?>>();
      subscriptions.add(owned.stampedOn(transport).watch().listen((answer) {
        if (!secondListener.isCompleted) secondListener.complete(answer);
      }));
      final cachedWatch =
          await _within(secondListener.future, 'no cached watch answer');
      expect(cachedWatch.stamp.connection, before);

      final groupedBeforeRelease = grouped.length;
      control.callMethod<JSAny?>('release'.toJS);
      await _until(
        () => held.any((answer) => answer.stamp.connection > before),
        'the held query was not answered on the new connection',
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(
        grouped.skip(groupedBeforeRelease),
        isEmpty,
        reason: 'only one member answered on the new connection, so the '
            'group waits',
      );

      control['dropOwned'] = false.toJS;
      final name = 'Reconnect ${DateTime.now().microsecondsSinceEpoch}';
      await api.folders.create(
        clientProtocolVersion: _protocol,
        name: name,
        publicId: 'reconnect-${DateTime.now().microsecondsSinceEpoch}',
      );
      await _until(
        () => grouped.skip(groupedBeforeRelease).isNotEmpty,
        'the group was not handed on once both members answered',
      );
      final after = grouped.skip(groupedBeforeRelease).first;
      expect(after.stamp.connection, greaterThan(before));
      final values = (after as StampedValue<List<Object?>>).value;
      expect(_names(values[0]), contains(name));
      expect(_names(values[1]), contains(name));

      final thrown = <Object>[];
      final watchedInAZone = Completer<void>();
      await runZonedGuarded(() async {
        ordinary.add(
          await client.subscribeValue(
            name: 'folders:listTree',
            args: const {'scope': 'all'},
            onUpdate: (_) {
              if (!watchedInAZone.isCompleted) watchedInAZone.complete();
              throw StateError('a listener that throws');
            },
            onError: (_) {},
          ),
        );
      }, (error, _) => thrown.add(error));
      await _within(watchedInAZone.future, 'the throwing listener heard');
      final afterThrow = await transport.mutationStamped(
        'folders:create',
        encodeFoldersCreateArgs(
          clientProtocolVersion: _protocol,
          name: 'After a throw ${DateTime.now().microsecondsSinceEpoch}',
          publicId: 'after-throw-${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      expect(afterThrow, isA<StampedValue<ConvexValue>>());
      await _until(() => thrown.length >= 2, 'the listener heard the write');
      final cachedAfterThrow = await _within(
        all.stampedOn(transport).fetch(),
        'no cached answer after a listener threw',
      );
      expect(thrown, everyElement(isA<StateError>()),
          reason: 'a throwing listener reports to its own zone');
      socketLog.expectMutationStampsMatch(
        'folders:create',
        [afterThrow.stamp],
        'the write after a listener threw',
        sentBefore: 1,
      );
      socketLog.expectStampsMatch([
        firstStamped.stamp,
        for (final answer in held) answer.stamp,
        for (final update in grouped) update.stamp,
        cached.stamp,
        cachedWatch.stamp,
        afterThrow.stamp,
        cachedAfterThrow.stamp,
      ], 'a stamp across reconnects');
      socketLog.expectWatchStampsMatch(
        'folders:listTree',
        [for (final answer in held) answer.stamp],
        'the held watch',
      );

      await _until(
        () =>
            socketLog.entries
                .where((entry) => entry['kind'] == 'send Authenticate')
                .length >=
            2,
        'the client refreshed its token before the first one ran out',
      );
      expect(tokensFetched, greaterThanOrEqualTo(2));
      final afterRefresh = await transport.mutationStamped(
        'folders:create',
        encodeFoldersCreateArgs(
          clientProtocolVersion: _protocol,
          name: 'After a refresh ${DateTime.now().microsecondsSinceEpoch}',
          publicId: 'after-refresh-${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      expect(afterRefresh, isA<StampedValue<ConvexValue>>());
      final readAfterRefresh = await _within(
        all.stampedOn(transport).fetch(),
        'no read after the token refresh',
      );
      socketLog.expectMutationStampsMatch(
        'folders:create',
        [afterRefresh.stamp],
        'the write after a token refresh',
        sentBefore: 2,
      );
      socketLog.expectStampsMatch(
        [afterRefresh.stamp, readAfterRefresh.stamp],
        'a stamp after a token refresh',
      );

      final added = control['added']! as JSObject;
      String? queryOf(int id) => (added[id.toString()] as JSString?)?.toDart;
      final failing = StampedConvexQuery.watchTogether(transport, [
        api.users.me(),
        ConvexQuery<Object?>(
          transport: transport,
          name: 'folders:listTree',
          args: ConvexObject({r'$reserved': const ConvexString('x')}),
          decode: (value) => value,
        ),
      ]);
      await expectLater(failing, emitsError(anything));
      final removed = [
        for (final id in (globalContext['Array']! as JSObject)
            .callMethod<JSArray<JSNumber>>('from'.toJS, control['removed'])
            .toDart)
          id.toDartInt,
      ];
      expect(
        [for (final id in removed) queryOf(id)],
        contains('users:me'),
        reason: 'a group whose setup failed unsubscribed the member it had '
            'already added',
      );
      expect(socketLog.sawChunk, isFalse,
          reason: 'no transition came in chunks, which the filter cannot read');
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: _deploymentUrl.isEmpty
        ? 'Run through tool/convex_client_gauntlet/runtime/tool/'
            'run_with_local_deployment.mjs'
        : false,
  );
}

int _now = -1;
