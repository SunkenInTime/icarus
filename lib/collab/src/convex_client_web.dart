import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:icarus/collab/src/convex_client_types.dart';
import 'package:icarus/collab/transport/convex_transport.dart'
    show ResultStamp, reusingUnchanged;

@JS('convex.ConvexClient')
extension type _JsConvexClient._(JSObject _) implements JSObject {
  external factory _JsConvexClient(String address);

  external JSPromise<JSAny?> query(String name, JSAny? args);
  external JSPromise<JSAny?> mutation(String name, JSAny? args);
  external JSPromise<JSAny?> action(String name, JSAny? args);
  external JSFunction onUpdate(
    String name,
    JSAny? args,
    JSFunction onUpdate, [
    JSFunction? onError,
  ]);
  external void setAuth(JSFunction fetchToken, [JSFunction? onChange]);

  /// The underlying sync client. The browser `ConvexClient` has `setAuth` but
  /// no `clearAuth`; clearing auth is only offered here.
  external _JsBaseClient get client;
  external _JsConnectionState connectionState();
  external JSFunction subscribeToConnectionState(JSFunction callback);
  external void close();
}

@JS()
extension type _JsConnectionState._(JSObject _) implements JSObject {
  external bool get isWebSocketConnected;
  external int get connectionCount;
}

@JS('BigInt')
external JSBigInt _createJsBigInt(String value);

@JS('String')
external String _jsString(JSAny? value);

@JS('Object.keys')
external JSArray<JSString> _jsObjectKeys(JSObject value);

extension type _JsUint8ArrayView._(JSObject _) implements JSObject {
  external JSArrayBuffer get buffer;
}

@JS('Uint8Array')
extension type _JsReadableUint8Array._(JSObject _) implements JSObject {
  external _JsReadableUint8Array(JSArrayBuffer buffer);

  external int get length;

  external int operator [](int index);
}

abstract class ConvexClient implements StampedValueSource {
  static ConvexClient? _instance;

  static ConvexClient? get instanceOrNull => _instance;

  static ConvexClient get instance =>
      _instance ?? (throw StateError('ConvexClient has not been initialized.'));

  static Future<void> initialize(ConvexConfig config) async {
    _instance = config.stamped
        ? _StampingWebClient(config)
        : _SimpleWebClient._(_JsConvexClient(config.deploymentUrl), config);
  }

  ConvexConfig get config;
  Stream<WebSocketConnectionState> get connectionState;
  WebSocketConnectionState get currentConnectionState;
  bool get isConnected;
  Stream<bool> get authState;
  bool get isAuthenticated;
  int get authChanges;

  Future<String> query(String name, Map<String, dynamic> args);

  Future<String> mutation({
    required String name,
    required Map<String, dynamic> args,
  });

  Future<String> action({
    required String name,
    required Map<String, dynamic> args,
  });

  Future<SubscriptionHandle> subscribe({
    required String name,
    required Map<String, dynamic> args,
    required void Function(String value) onUpdate,
    required void Function(String message, String? value) onError,
  });

  Future<AuthHandleWrapper> setAuthWithRefresh({
    required Future<String?> Function() fetchToken,
    void Function(bool isAuthenticated)? onAuthChange,
  });

  Future<void> clearAuth();

  Future<bool> reconnect();

  void dispose();
}

class _SimpleWebClient extends ConvexClient {
  _SimpleWebClient._(this._client, this.config) {
    _setConnectionState(
      _client.connectionState().isWebSocketConnected
          ? WebSocketConnectionState.connected
          : WebSocketConnectionState.connecting,
    );
    _connectionStateCallback = ((JSAny? value) {
      final connection = _JsConnectionState._(value as JSObject);
      _setConnectionState(
        connection.isWebSocketConnected
            ? WebSocketConnectionState.connected
            : WebSocketConnectionState.connecting,
      );
    }).toJS;
    _connectionStateUnsubscribe =
        _client.subscribeToConnectionState(_connectionStateCallback!);
  }

  final _JsConvexClient _client;
  @override
  final ConvexConfig config;
  final StreamController<WebSocketConnectionState> _connectionStateController =
      StreamController<WebSocketConnectionState>.broadcast();
  final StreamController<bool> _authStateController =
      StreamController<bool>.broadcast();

  WebSocketConnectionState _connectionState =
      WebSocketConnectionState.connecting;
  bool _isAuthenticated = false;
  int _authGeneration = 0;
  JSFunction? _connectionStateCallback;
  JSFunction? _connectionStateUnsubscribe;
  bool _disposed = false;

  @override
  Stream<WebSocketConnectionState> get connectionState =>
      _connectionStateController.stream;

  @override
  WebSocketConnectionState get currentConnectionState => _connectionState;

  @override
  bool get isConnected =>
      _connectionState == WebSocketConnectionState.connected;

  @override
  Stream<bool> get authState => _authStateController.stream;

  @override
  bool get isAuthenticated => _isAuthenticated;

  @override
  Future<String> query(String name, Map<String, dynamic> args) {
    return _awaitResult('Query $name', _client.query(name, args.jsify()));
  }

  @override
  Future<Object?> queryValue(String name, Map<String, Object?> args) {
    return _awaitValue('Query $name', _client.query(name, _toJsConvex(args)));
  }

  @override
  Future<String> mutation({
    required String name,
    required Map<String, dynamic> args,
  }) {
    return _awaitResult(
      'Mutation $name',
      _client.mutation(name, args.jsify()),
    );
  }

  @override
  Future<Object?> mutationValue({
    required String name,
    required Map<String, Object?> args,
  }) {
    return _awaitValue(
      'Mutation $name',
      _client.mutation(name, _toJsConvex(args)),
    );
  }

  @override
  Future<String> action({
    required String name,
    required Map<String, dynamic> args,
  }) {
    return _awaitResult('Action $name', _client.action(name, args.jsify()));
  }

  @override
  Future<Object?> actionValue({
    required String name,
    required Map<String, Object?> args,
  }) {
    return _awaitValue(
      'Action $name',
      _client.action(name, _toJsConvex(args)),
    );
  }

  @override
  Future<SubscriptionHandle> subscribe({
    required String name,
    required Map<String, dynamic> args,
    required void Function(String value) onUpdate,
    required void Function(String message, String? value) onError,
  }) async {
    final updateCallback = ((JSAny? value, JSAny? _) {
      onUpdate(jsonEncode(value?.dartify()));
    }).toJS;
    final errorCallback = ((JSAny? error, JSAny? _) {
      onError(_jsErrorMessage(error), null);
    }).toJS;
    final unsubscribe = _client.onUpdate(
      name,
      args.jsify(),
      updateCallback,
      errorCallback,
    );
    return _WebSubscriptionHandle(
      unsubscribe: unsubscribe,
      updateCallback: updateCallback,
      errorCallback: errorCallback,
    );
  }

  @override
  Future<SubscriptionHandle> subscribeValue({
    required String name,
    required Map<String, Object?> args,
    required void Function(Object? value) onUpdate,
    required void Function(ConvexClientFunctionError error) onError,
  }) async {
    final updateCallback = ((JSAny? value, JSAny? _) {
      onUpdate(_fromJsConvex(value));
    }).toJS;
    final errorCallback = ((JSAny? error, JSAny? _) {
      onError(_jsFunctionError(error));
    }).toJS;
    final unsubscribe = _client.onUpdate(
      name,
      _toJsConvex(args),
      updateCallback,
      errorCallback,
    );
    return _WebSubscriptionHandle(
      unsubscribe: unsubscribe,
      updateCallback: updateCallback,
      errorCallback: errorCallback,
    );
  }

  @override
  Future<SubscriptionHandle> subscribeValues({
    required List<({String name, Map<String, Object?> args})> queries,
    required void Function(List<Object?> values) onUpdate,
    required void Function(ConvexClientFunctionError error) onError,
  }) async {
    // Convex's client calls every listener whose query a server answer
    // changed in one synchronous pass, so values handed on a microtask later
    // all come from that one answer.
    final values = List<Object?>.filled(queries.length, null);
    final answered = List<bool>.filled(queries.length, false);
    var handOnScheduled = false;
    var cancelled = false;

    void handOnSoon() {
      if (handOnScheduled) return;
      handOnScheduled = true;
      scheduleMicrotask(() {
        handOnScheduled = false;
        if (cancelled || answered.contains(false)) return;
        onUpdate(List.unmodifiable(values));
      });
    }

    final handles = [
      for (final (index, query) in queries.indexed)
        _subscribeMember(
          query,
          onUpdate: (value) {
            values[index] = value;
            answered[index] = true;
            handOnSoon();
          },
          onError: (error) {
            // A failed query has no value until it answers again, so its
            // last one never goes out with the others' newer ones.
            answered[index] = false;
            onError(error);
          },
        ),
    ];
    return _WebGroupSubscriptionHandle(handles, onCancel: () {
      cancelled = true;
    });
  }

  _WebSubscriptionHandle _subscribeMember(
    ({String name, Map<String, Object?> args}) query, {
    required void Function(Object? value) onUpdate,
    required void Function(ConvexClientFunctionError error) onError,
  }) {
    final updateCallback = ((JSAny? value, JSAny? _) {
      onUpdate(_fromJsConvex(value));
    }).toJS;
    final errorCallback = ((JSAny? error, JSAny? _) {
      onError(_jsFunctionError(error));
    }).toJS;
    final unsubscribe = _client.onUpdate(
      query.name,
      _toJsConvex(query.args),
      updateCallback,
      errorCallback,
    );
    return _WebSubscriptionHandle(
      unsubscribe: unsubscribe,
      updateCallback: updateCallback,
      errorCallback: errorCallback,
    );
  }

  @override
  Future<AuthHandleWrapper> setAuthWithRefresh({
    required Future<String?> Function() fetchToken,
    void Function(bool isAuthenticated)? onAuthChange,
  }) async {
    final generation = ++_authGeneration;
    final tokenCallback = ((JSAny? _) {
      return fetchToken().then<JSAny?>((token) => token?.toJS).toJS;
    }).toJS;
    final authCallback = ((JSBoolean authenticated) {
      if (generation != _authGeneration) {
        return;
      }
      final value = authenticated.toDart;
      _setAuthenticated(value);
      onAuthChange?.call(value);
    }).toJS;
    _client.setAuth(tokenCallback, authCallback);
    return _WebAuthHandleWrapper(
      onDispose: () {
        if (generation != _authGeneration) {
          return;
        }
        _authGeneration += 1;
        _client.client.clearAuth();
        _setAuthenticated(false);
      },
      tokenCallback: tokenCallback,
      authCallback: authCallback,
    );
  }

  @override
  int get authChanges => _authGeneration;

  @override
  Future<void> clearAuth() async {
    _authGeneration += 1;
    _client.client.clearAuth();
    _setAuthenticated(false);
  }

  @override
  Future<bool> reconnect() async {
    if (isConnected) {
      return true;
    }
    try {
      await connectionState
          .firstWhere((state) => state == WebSocketConnectionState.connected)
          .timeout(const Duration(seconds: 5));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _connectionStateUnsubscribe?.callAsFunction();
    _connectionStateUnsubscribe = null;
    _connectionStateCallback = null;
    _client.close();
    _connectionStateController.close();
    _authStateController.close();
  }

  Future<String> _awaitResult(
    String operation,
    JSPromise<JSAny?> promise,
  ) async {
    try {
      final result = await promise.toDart.timeout(config.operationTimeout);
      return jsonEncode(result?.dartify());
    } on TimeoutException {
      throw TimeoutException('$operation timed out', config.operationTimeout);
    }
  }

  Future<Object?> _awaitValue(
    String operation,
    JSPromise<JSAny?> promise,
  ) async {
    try {
      final result = await promise.toDart.timeout(config.operationTimeout);
      return _fromJsConvex(result);
    } on TimeoutException {
      throw TimeoutException('$operation timed out', config.operationTimeout);
    } catch (error) {
      throw _jsFunctionError(error);
    }
  }

  void _setConnectionState(WebSocketConnectionState next) {
    if (_connectionState == next) {
      return;
    }
    _connectionState = next;
    _connectionStateController.add(next);
  }

  void _setAuthenticated(bool next) {
    if (_isAuthenticated == next) {
      return;
    }
    _isAuthenticated = next;
    _authStateController.add(next);
  }

  static Never _notOnWeb(String call) =>
      throw UnsupportedError('$call is not available on web yet.');

  @override
  Future<StampedOutcome<Object?>> queryStamped(
    String name,
    Map<String, Object?> args,
  ) =>
      _notOnWeb('queryStamped');

  @override
  Future<StampedOutcome<Object?>> mutationStamped({
    required String name,
    required Map<String, Object?> args,
  }) =>
      _notOnWeb('mutationStamped');

  @override
  Future<SubscriptionHandle> subscribeStamped({
    required String name,
    required Map<String, Object?> args,
    required void Function(StampedOutcome<Object?> outcome) onResult,
    required void Function(Object error, StackTrace stackTrace) onBroken,
  }) =>
      _notOnWeb('subscribeStamped');

  @override
  Future<SubscriptionHandle> subscribeValuesStamped({
    required List<({String name, Map<String, Object?> args})> queries,
    required void Function(StampedOutcome<List<Object?>> outcome) onResult,
    required void Function(Object error, StackTrace stackTrace) onBroken,
  }) =>
      _notOnWeb('subscribeValuesStamped');

  @override
  Future<({int client, int connection})> generation() =>
      _notOnWeb('generation');
}

String _jsErrorMessage(JSAny? error) {
  if (error == null) {
    return 'Unknown Convex error';
  }
  try {
    final object = error as JSObject;
    final message = object.getProperty<JSAny?>('message'.toJS)?.dartify();
    if (message is String && message.isNotEmpty) {
      return message;
    }
    final dartValue = error.dartify();
    return dartValue?.toString() ?? 'Unknown Convex error';
  } catch (_) {
    return 'Unknown Convex error';
  }
}

ConvexClientFunctionError _jsFunctionError(Object? error) {
  JSAny? jsError;
  try {
    jsError = error as JSAny?;
  } catch (_) {
    return ConvexClientFunctionError(
      rawCode: 'CONVEX_ERROR',
      message: error?.toString() ?? 'Unknown Convex error',
      data: null,
    );
  }

  Object? data;
  String? objectCode;
  String message = _jsErrorMessage(jsError);
  try {
    final object = jsError as JSObject;
    final rawData = object.getProperty<JSAny?>('data'.toJS);
    data = _fromJsConvex(rawData);
    final rawObjectCode = object.getProperty<JSAny?>('code'.toJS);
    objectCode = rawObjectCode == null ? null : _jsString(rawObjectCode);
  } catch (_) {}
  final dataMap = data is Map ? data : const <Object?, Object?>{};
  final rawCode = dataMap['code']?.toString() ?? objectCode ?? 'CONVEX_ERROR';
  final structuredMessage = dataMap['message'];
  if (structuredMessage is String && structuredMessage.isNotEmpty) {
    message = structuredMessage;
  }
  return ConvexClientFunctionError(
    rawCode: rawCode,
    message: message,
    data: data,
  );
}

JSAny? _toJsConvex(Object? value) {
  if (value is BigInt) return _createJsBigInt(value.toString());
  if (value is Uint8List) {
    final array = Uint8List.fromList(value).toJS;
    return _JsUint8ArrayView._(array).buffer;
  }
  if (value is List) {
    return value.map(_toJsConvex).toList(growable: false).toJS;
  }
  if (value is Map) {
    final object = JSObject();
    for (final entry in value.entries) {
      object.setProperty(entry.key.toString().toJS, _toJsConvex(entry.value));
    }
    return object;
  }
  return value.jsify();
}

Object? _fromJsConvex(JSAny? value) {
  if (value == null) return null;
  if (value.isA<JSBigInt>()) return BigInt.parse(_jsString(value));
  if (value.isA<JSArrayBuffer>()) {
    final bytes = _JsReadableUint8Array(value as JSArrayBuffer);
    return Uint8List.fromList([
      for (var index = 0; index < bytes.length; index += 1) bytes[index],
    ]);
  }
  if (value.isA<JSArray<JSAny?>>()) {
    return (value as JSArray<JSAny?>)
        .toDart
        .map(_fromJsConvex)
        .toList(growable: false);
  }
  if (value.isA<JSObject>()) {
    final object = value as JSObject;
    return <String, Object?>{
      for (final key in _jsObjectKeys(object).toDart)
        key.toDart: _fromJsConvex(
          object.getProperty<JSAny?>(key),
        ),
    };
  }
  return value.dartify();
}

class _WebGroupSubscriptionHandle implements SubscriptionHandle {
  _WebGroupSubscriptionHandle(this._members, {required this.onCancel});

  final List<_WebSubscriptionHandle> _members;
  final void Function() onCancel;

  @override
  void cancel() {
    onCancel();
    for (final member in _members) {
      member.cancel();
    }
    _members.clear();
  }
}

class _WebSubscriptionHandle implements SubscriptionHandle {
  _WebSubscriptionHandle({
    required JSFunction unsubscribe,
    required JSFunction updateCallback,
    required JSFunction errorCallback,
  })  : _unsubscribe = unsubscribe,
        _callbacks = [updateCallback, errorCallback];

  JSFunction? _unsubscribe;
  final List<JSFunction> _callbacks;

  @override
  void cancel() {
    _unsubscribe?.callAsFunction();
    _unsubscribe = null;
    _callbacks.clear();
  }
}

class _WebAuthHandleWrapper implements AuthHandleWrapper {
  _WebAuthHandleWrapper({
    required void Function() onDispose,
    required JSFunction tokenCallback,
    required JSFunction authCallback,
  })  : _onDispose = onDispose,
        _callbacks = [tokenCallback, authCallback];

  void Function()? _onDispose;
  final List<JSFunction> _callbacks;

  @override
  void dispose() {
    _onDispose?.call();
    _onDispose = null;
    _callbacks.clear();
  }
}

@JS('convex.BaseConvexClient')
extension type _JsBaseClient._(JSObject _) implements JSObject {
  external factory _JsBaseClient(String address, JSFunction onTransition);

  external JSFunction addOnTransitionHandler(JSFunction handler);
  external _JsQuerySubscription subscribe(String name, JSAny? args);
  external JSPromise<JSAny?> mutation(String name, JSAny? args);
  external _JsEnqueuedMutation enqueueMutation(String name, JSAny? args);
  external JSPromise<JSAny?> action(String name, JSAny? args);
  external bool hasLocalQueryResultByToken(String token);
  external void setAuth(JSFunction fetchToken, [JSFunction? onChange]);
  external void clearAuth();
  external _JsWebSocketManager get webSocketManager;
  external _JsConnectionState connectionState();
  external JSFunction subscribeToConnectionState(JSFunction callback);
  external JSPromise<JSAny?> close();
}

@JS()
extension type _JsWebSocketManager._(JSObject _) implements JSObject {
  external void tryRestart();
}

@JS()
extension type _JsEnqueuedMutation._(JSObject _) implements JSObject {
  external int get requestId;
  external JSPromise<_JsFunctionResult> get mutationPromise;
}

@JS()
extension type _JsQuerySubscription._(JSObject _) implements JSObject {
  external String get queryToken;
  external JSFunction get unsubscribe;
}

@JS()
extension type _JsClientTransition._(JSObject _) implements JSObject {
  external JSArray<_JsQueryChange> get queries;
  external JSArray<_JsReflectedMutation> get reflectedMutations;
  external _JsTimestamp? get timestamp;
}

@JS()
extension type _JsQueryChange._(JSObject _) implements JSObject {
  external String get token;
  external _JsQueryModification get modification;
}

@JS()
extension type _JsQueryModification._(JSObject _) implements JSObject {
  external _JsFunctionResult? get result;
}

@JS()
extension type _JsReflectedMutation._(JSObject _) implements JSObject {
  external int get requestId;
  external _JsFunctionResult get result;
}

@JS()
extension type _JsFunctionResult._(JSObject _) implements JSObject {
  external bool get success;
  external JSAny? get value;
  external String? get errorMessage;
  external JSAny? get errorData;
}

@JS()
extension type _JsTimestamp._(JSObject _) implements JSObject {
  external int get high;
  external int get low;
}

final class _Held {
  _Held(this.token);

  final String token;
  _JsFunctionResult? result;
  ResultStamp? stamp;
  final watchers = <_Watcher>[];
}

abstract class _Watcher {
  final Zone zone = Zone.current;

  void changed();
}

final class _OneWatcher extends _Watcher {
  _OneWatcher(this.held, this.deliver);

  final _Held held;
  final void Function(_JsFunctionResult result, ResultStamp stamp) deliver;
  var active = true;
  ResultStamp? _delivered;

  void deliverOnce(_JsFunctionResult result, ResultStamp stamp) {
    if (!active || stamp == _delivered) return;
    _delivered = stamp;
    deliver(result, stamp);
  }

  @override
  void changed() {
    final result = held.result;
    final stamp = held.stamp;
    if (result == null || stamp == null) return;
    deliverOnce(result, stamp);
  }
}

final class _GroupWatcher extends _Watcher {
  _GroupWatcher(this.members, this.current, this.liveConnection, this.deliver);

  final List<_Held> members;
  final ResultStamp Function() current;
  final int Function() liveConnection;
  final void Function(List<_JsFunctionResult> results, ResultStamp stamp)
      deliver;
  var active = true;

  @override
  void changed() {
    if (!active) return;
    final stamp = current();
    final live = liveConnection();
    final results = <_JsFunctionResult>[];
    for (final member in members) {
      final result = member.result;
      final answered = member.stamp;
      if (result == null || answered == null || answered.connection != live) {
        return;
      }
      results.add(result);
    }
    deliver(results, stamp);
  }
}

final class _StampingWebClient extends ConvexClient {
  _StampingWebClient(this.config)
      : _number = ++_clientsBuilt,
        _base = _JsBaseClient(
          config.deploymentUrl,
          ((JSAny? _) {}).toJS,
        ) {
    _applied = ResultStamp(
      client: _number,
      connection: _connectionCount,
      snapshot: 0,
    );
    _transitionHandler = ((JSAny? transition) {
      _applyTransition(_JsClientTransition._(transition! as JSObject));
    }).toJS;
    _base.addOnTransitionHandler(_transitionHandler);
    _connectionCallback = ((JSAny? value) {
      _setConnectionState(
        _JsConnectionState._(value! as JSObject).isWebSocketConnected,
      );
    }).toJS;
    _connectionUnsubscribe =
        _base.subscribeToConnectionState(_connectionCallback);
    _setConnectionState(_base.connectionState().isWebSocketConnected);
  }

  static var _clientsBuilt = 0;

  @override
  final ConvexConfig config;
  final int _number;
  final _JsBaseClient _base;
  late final JSFunction _transitionHandler;
  late final JSFunction _connectionCallback;
  JSFunction? _connectionUnsubscribe;
  late ResultStamp _applied;
  final _held = <String, _Held>{};
  final _awaitedMutations = <int>{};
  final _mutationStamps = <int, ResultStamp>{};
  final _connectionStates =
      StreamController<WebSocketConnectionState>.broadcast();
  final _authStates = StreamController<bool>.broadcast();
  var _connectionState = WebSocketConnectionState.connecting;
  var _isAuthenticated = false;
  var _authGeneration = 0;
  var _disposed = false;

  int get _connectionCount => _base.connectionState().connectionCount;

  void _applyTransition(_JsClientTransition transition) {
    final reflected = transition.reflectedMutations.toDart;
    if (reflected.any((mutation) => !mutation.result.success)) {
      if (transition.queries.toDart.isNotEmpty) {
        throw StateError(
          'The Convex bundle handed over a failed mutation together with '
          'changed queries, which breaks the rule web stamps rest on: a '
          'failure comes alone, outside any server transition.',
        );
      }
      _stampMutations(reflected);
      return;
    }
    final time = transition.timestamp;
    final nanos =
        time == null ? 0 : time.high * 0x100000000 + time.low.toUnsigned(32);
    _applied = ResultStamp(
      client: _number,
      connection: _connectionCount,
      snapshot: _applied.snapshot + 1,
      serverTime: nanos == 0 ? null : nanos,
    );
    _stampMutations(reflected);
    final watchers = <_Watcher>{};
    for (final change in transition.queries.toDart) {
      final held = _held[change.token];
      if (held == null) continue;
      held.result = change.modification.result;
      held.stamp = _applied;
      watchers.addAll(held.watchers);
    }
    for (final held in _held.values) {
      if (held.result != null &&
          !_base.hasLocalQueryResultByToken(held.token)) {
        held.result = null;
        held.stamp = _applied;
      }
    }
    for (final watcher in watchers) {
      watcher.zone.runGuarded(watcher.changed);
    }
  }

  void _stampMutations(List<_JsReflectedMutation> reflected) {
    for (final mutation in reflected) {
      if (_awaitedMutations.remove(mutation.requestId)) {
        _mutationStamps[mutation.requestId] = _applied;
      }
    }
  }

  ResultStamp _heldStamp(_Held held) {
    final stamp = held.stamp!;
    return stamp.connection == _applied.connection ? _applied : stamp;
  }

  ({_Held held, void Function() leave}) _join(
    ({String name, Map<String, Object?> args}) query,
    _Watcher Function(_Held held) watcherOf,
  ) {
    final subscription = _base.subscribe(query.name, _toJsConvex(query.args));
    final held = _held.putIfAbsent(
      subscription.queryToken,
      () => _Held(subscription.queryToken),
    );
    final watcher = watcherOf(held);
    held.watchers.add(watcher);
    var left = false;
    return (
      held: held,
      leave: () {
        if (left) return;
        left = true;
        held.watchers.remove(watcher);
        if (held.watchers.isEmpty) _held.remove(held.token);
        subscription.unsubscribe.callAsFunction();
      },
    );
  }

  ({void Function() cancel}) _watchOne(
    ({String name, Map<String, Object?> args}) query,
    void Function(_JsFunctionResult result, ResultStamp stamp) deliver,
  ) {
    late final _OneWatcher watcher;
    final joined = _join(query, (held) => watcher = _OneWatcher(held, deliver));
    final held = joined.held;
    if (held.result != null) {
      scheduleMicrotask(() {
        final result = held.result;
        if (result == null || held.stamp == null) return;
        watcher.deliverOnce(result, _heldStamp(held));
      });
    }
    return (
      cancel: () {
        watcher.active = false;
        joined.leave();
      },
    );
  }

  ({void Function() cancel}) _watchGroup(
    List<({String name, Map<String, Object?> args})> queries,
    void Function(List<_JsFunctionResult> results, ResultStamp stamp) deliver,
  ) {
    final members = <_Held>[];
    final leaves = <void Function()>[];
    final group =
        _GroupWatcher(members, () => _applied, () => _connectionCount, deliver);
    try {
      for (final query in queries) {
        final joined = _join(query, (_) => group);
        members.add(joined.held);
        leaves.add(joined.leave);
      }
    } catch (_) {
      group.active = false;
      for (final leave in leaves) {
        leave();
      }
      rethrow;
    }
    if (members.every((member) => member.result != null)) {
      scheduleMicrotask(group.changed);
    }
    return (
      cancel: () {
        if (!group.active) return;
        group.active = false;
        for (final leave in leaves) {
          leave();
        }
      },
    );
  }

  Future<({_JsFunctionResult result, ResultStamp stamp})> _readOnce(
    String name,
    Map<String, Object?> args,
  ) {
    final answered =
        Completer<({_JsFunctionResult result, ResultStamp stamp})>();
    late final ({void Function() cancel}) watch;
    var done = false;
    final deadline = Timer(config.operationTimeout, () {
      if (done) return;
      done = true;
      watch.cancel();
      answered.completeError(
        TimeoutException('Query $name timed out', config.operationTimeout),
      );
    });
    try {
      watch = _watchOne((name: name, args: args), (result, stamp) {
        if (done) return;
        done = true;
        deadline.cancel();
        scheduleMicrotask(watch.cancel);
        answered.complete((result: result, stamp: stamp));
      });
    } catch (_) {
      done = true;
      deadline.cancel();
      rethrow;
    }
    return answered.future;
  }

  @override
  Future<StampedOutcome<Object?>> queryStamped(
    String name,
    Map<String, Object?> args,
  ) async {
    final read = await _readOnce(name, args);
    return _outcome(read.result, read.stamp);
  }

  @override
  Future<StampedOutcome<Object?>> mutationStamped({
    required String name,
    required Map<String, Object?> args,
  }) async {
    final enqueued = _base.enqueueMutation(name, _toJsConvex(args));
    final request = enqueued.requestId;
    _awaitedMutations.add(request);
    final _JsFunctionResult result;
    final ResultStamp? recorded;
    try {
      result = await enqueued.mutationPromise.toDart
          .timeout(config.operationTimeout);
    } on TimeoutException {
      throw TimeoutException(
          'Mutation $name timed out', config.operationTimeout);
    } finally {
      _awaitedMutations.remove(request);
      recorded = _mutationStamps.remove(request);
    }
    final stamp = recorded ??
        (throw StateError(
          'Mutation $name was answered with no transition naming it, so its '
          'state is unknown.',
        ));
    return _outcome(result, stamp);
  }

  @override
  Future<SubscriptionHandle> subscribeStamped({
    required String name,
    required Map<String, Object?> args,
    required void Function(StampedOutcome<Object?> outcome) onResult,
    required void Function(Object error, StackTrace stackTrace) onBroken,
  }) async {
    late final ({void Function() cancel}) watch;
    watch = _watchOne((name: name, args: args), (result, stamp) {
      final StampedOutcome<Object?> outcome;
      try {
        outcome = _outcome(result, stamp);
      } catch (error, stackTrace) {
        watch.cancel();
        onBroken(error, stackTrace);
        return;
      }
      onResult(outcome);
    });
    return _StampingHandle(watch.cancel);
  }

  @override
  Future<SubscriptionHandle> subscribeValuesStamped({
    required List<({String name, Map<String, Object?> args})> queries,
    required void Function(StampedOutcome<List<Object?>> outcome) onResult,
    required void Function(Object error, StackTrace stackTrace) onBroken,
  }) async {
    if (queries.isEmpty) {
      throw ArgumentError.value(queries, 'queries', 'needs at least one query');
    }
    final valuesOf = _valuesOfEach();
    late final ({void Function() cancel}) watch;
    watch = _watchGroup(queries, (results, stamp) {
      final StampedOutcome<List<Object?>> outcome;
      try {
        outcome = _groupOutcome(results, stamp, valuesOf);
      } catch (error, stackTrace) {
        watch.cancel();
        onBroken(error, stackTrace);
        return;
      }
      onResult(outcome);
    });
    return _StampingHandle(watch.cancel);
  }

  @override
  Future<({int client, int connection})> generation() async =>
      (client: _number, connection: _connectionCount);

  StampedOutcome<Object?> _outcome(
    _JsFunctionResult result,
    ResultStamp stamp,
  ) =>
      result.success
          ? StampedAnswer(_fromJsConvex(result.value), stamp)
          : StampedFunctionError(_resultError(result), stamp);

  StampedOutcome<List<Object?>> _groupOutcome(
    List<_JsFunctionResult> results,
    ResultStamp stamp,
    List<Object?> Function(List<_JsFunctionResult> results) valuesOf,
  ) {
    for (final result in results) {
      if (!result.success) {
        return StampedFunctionError(_resultError(result), stamp);
      }
    }
    return StampedAnswer(List.unmodifiable(valuesOf(results)), stamp);
  }

  List<Object?> Function(List<_JsFunctionResult> results) _valuesOfEach() =>
      reusingUnchanged((result, _) => _fromJsConvex(result.value));

  @override
  Future<Object?> queryValue(String name, Map<String, Object?> args) async {
    final read = await _readOnce(name, args);
    if (!read.result.success) throw _resultError(read.result);
    return _fromJsConvex(read.result.value);
  }

  @override
  Future<String> query(String name, Map<String, dynamic> args) async {
    final read = await _readOnce(name, args);
    if (!read.result.success) throw _resultError(read.result);
    return jsonEncode(read.result.value?.dartify());
  }

  @override
  Future<Object?> mutationValue({
    required String name,
    required Map<String, Object?> args,
  }) =>
      _awaitValue('Mutation $name', _base.mutation(name, _toJsConvex(args)));

  @override
  Future<String> mutation({
    required String name,
    required Map<String, dynamic> args,
  }) =>
      _awaitJson('Mutation $name', _base.mutation(name, args.jsify()));

  @override
  Future<Object?> actionValue({
    required String name,
    required Map<String, Object?> args,
  }) =>
      _awaitValue('Action $name', _base.action(name, _toJsConvex(args)));

  @override
  Future<String> action({
    required String name,
    required Map<String, dynamic> args,
  }) =>
      _awaitJson('Action $name', _base.action(name, args.jsify()));

  @override
  Future<SubscriptionHandle> subscribe({
    required String name,
    required Map<String, dynamic> args,
    required void Function(String value) onUpdate,
    required void Function(String message, String? value) onError,
  }) async {
    final watch = _watchOne(
      (name: name, args: Map<String, Object?>.from(args)),
      (result, _) => result.success
          ? onUpdate(jsonEncode(result.value?.dartify()))
          : onError(_resultError(result).message, null),
    );
    return _StampingHandle(watch.cancel);
  }

  @override
  Future<SubscriptionHandle> subscribeValue({
    required String name,
    required Map<String, Object?> args,
    required void Function(Object? value) onUpdate,
    required void Function(ConvexClientFunctionError error) onError,
  }) async {
    final watch = _watchOne(
      (name: name, args: args),
      (result, _) => result.success
          ? onUpdate(_fromJsConvex(result.value))
          : onError(_resultError(result)),
    );
    return _StampingHandle(watch.cancel);
  }

  @override
  Future<SubscriptionHandle> subscribeValues({
    required List<({String name, Map<String, Object?> args})> queries,
    required void Function(List<Object?> values) onUpdate,
    required void Function(ConvexClientFunctionError error) onError,
  }) async {
    final valuesOf = _valuesOfEach();
    final watch = _watchGroup(queries, (results, _) {
      for (final result in results) {
        if (!result.success) {
          onError(_resultError(result));
          return;
        }
      }
      onUpdate(List.unmodifiable(valuesOf(results)));
    });
    return _StampingHandle(watch.cancel);
  }

  Future<Object?> _awaitValue(
      String operation, JSPromise<JSAny?> promise) async {
    try {
      return _fromJsConvex(
        await promise.toDart.timeout(config.operationTimeout),
      );
    } on TimeoutException {
      throw TimeoutException('$operation timed out', config.operationTimeout);
    } catch (error) {
      throw _jsFunctionError(error);
    }
  }

  Future<String> _awaitJson(String operation, JSPromise<JSAny?> promise) async {
    try {
      final result = await promise.toDart.timeout(config.operationTimeout);
      return jsonEncode(result?.dartify());
    } on TimeoutException {
      throw TimeoutException('$operation timed out', config.operationTimeout);
    }
  }

  @override
  Stream<WebSocketConnectionState> get connectionState =>
      _connectionStates.stream;

  @override
  WebSocketConnectionState get currentConnectionState => _connectionState;

  @override
  bool get isConnected =>
      _connectionState == WebSocketConnectionState.connected;

  @override
  Stream<bool> get authState => _authStates.stream;

  @override
  bool get isAuthenticated => _isAuthenticated;

  @override
  int get authChanges => _authGeneration;

  @override
  Future<AuthHandleWrapper> setAuthWithRefresh({
    required Future<String?> Function() fetchToken,
    void Function(bool isAuthenticated)? onAuthChange,
  }) async {
    final generation = ++_authGeneration;
    final tokenCallback = ((JSAny? _) {
      return fetchToken().then<JSAny?>((token) {
        if (generation == _authGeneration) _base.webSocketManager.tryRestart();
        return token?.toJS;
      }).toJS;
    }).toJS;
    final zone = Zone.current;
    final authCallback = ((JSBoolean authenticated) {
      if (generation != _authGeneration) return;
      final value = authenticated.toDart;
      zone.runGuarded(() {
        _setAuthenticated(value);
        onAuthChange?.call(value);
      });
    }).toJS;
    _base.setAuth(tokenCallback, authCallback);
    return _WebAuthHandleWrapper(
      onDispose: () {
        if (generation != _authGeneration) return;
        _authGeneration += 1;
        _base.clearAuth();
        _setAuthenticated(false);
      },
      tokenCallback: tokenCallback,
      authCallback: authCallback,
    );
  }

  @override
  Future<void> clearAuth() async {
    _authGeneration += 1;
    _base.clearAuth();
    _setAuthenticated(false);
  }

  @override
  Future<bool> reconnect() async {
    if (isConnected) return true;
    try {
      await connectionState
          .firstWhere((state) => state == WebSocketConnectionState.connected)
          .timeout(const Duration(seconds: 5));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _connectionUnsubscribe?.callAsFunction();
    _connectionUnsubscribe = null;
    unawaited(_base.close().toDart);
    _connectionStates.close();
    _authStates.close();
  }

  void _setConnectionState(bool connected) {
    final next = connected
        ? WebSocketConnectionState.connected
        : WebSocketConnectionState.connecting;
    if (_connectionState == next) return;
    _connectionState = next;
    _connectionStates.add(next);
  }

  void _setAuthenticated(bool next) {
    if (_isAuthenticated == next) return;
    _isAuthenticated = next;
    _authStates.add(next);
  }
}

ConvexClientFunctionError _resultError(_JsFunctionResult result) {
  final errorData = result.errorData;
  final data = errorData == null ? null : _fromJsConvex(errorData);
  final fields = data is Map ? data : const <Object?, Object?>{};
  final structured = fields['message'];
  return ConvexClientFunctionError(
    rawCode: fields['code']?.toString() ?? 'CONVEX_ERROR',
    message: structured is String && structured.isNotEmpty
        ? structured
        : result.errorMessage ?? 'Unknown Convex error',
    data: data,
  );
}

final class _StampingHandle implements SubscriptionHandle {
  _StampingHandle(this._cancel);

  void Function()? _cancel;

  @override
  void cancel() {
    _cancel?.call();
    _cancel = null;
  }
}

bool isConvexServerFailure(Object error) => false;
