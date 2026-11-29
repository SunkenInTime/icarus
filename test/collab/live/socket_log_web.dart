import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:icarus/collab/transport/convex_transport.dart';

const _harness = r'''
(() => {
  const Real = globalThis.WebSocket;
  const control = {
    Real, sockets: [], opened: 0, hold: false, held: [], dropOwned: false,
    owned: new Set(), added: {}, removed: new Set(), sawChunk: false, log: [],
  };
  globalThis.icarusSocketControl = control;
  const time = (ts) => {
    if (typeof ts === 'number') return ts;
    if (typeof ts !== 'string') return null;
    const bytes = atob(ts);
    let value = 0n;
    for (let i = bytes.length - 1; i >= 0; i--) {
      value = (value << 8n) | BigInt(bytes.charCodeAt(i));
    }
    return Number(value);
  };
  control.release = () => {
    control.hold = false;
    const held = control.held;
    control.held = [];
    held.forEach((deliver) => deliver());
  };
  control.closeAll = () => control.sockets.forEach((socket) => socket.inner.close());
  control.logJson = () => JSON.stringify(control.log);
  class LoggedSocket {
    constructor(url, protocols) {
      this.inner = new Real(url, protocols);
      this.onopen = null;
      this.onclose = null;
      this.onerror = null;
      this.onmessage = null;
      this.inner.onopen = (event) => {
        control.opened += 1;
        control.log.push({ kind: 'open' });
        if (this.onopen) this.onopen(event);
      };
      this.inner.onclose = (event) => this.onclose && this.onclose(event);
      this.inner.onerror = (event) => this.onerror && this.onerror(event);
      this.inner.onmessage = (event) => {
        let data = event.data;
        const message = JSON.parse(data);
        if (message.type === 'TransitionChunk') control.sawChunk = true;
        if (control.dropOwned && message.type === 'Transition') {
          message.modifications = message.modifications.filter(
            (change) => !control.owned.has(change.queryId),
          );
          data = JSON.stringify(message);
        }
        const deliver = () => {
          const entry = { kind: message.type };
          if (message.type === 'Transition') {
            entry.ts = time(message.endVersion.ts);
            entry.queries = message.modifications.map((change) => change.queryId);
          }
          if (message.type === 'MutationResponse') {
            entry.requestId = message.requestId;
            entry.success = message.success;
            entry.ts = message.success ? time(message.ts) : null;
          }
          control.log.push(entry);
          if (this.onmessage) this.onmessage({ data });
        };
        if (control.hold) control.held.push(deliver);
        else deliver();
      };
      control.sockets.push(this);
    }
    get readyState() { return this.inner.readyState; }
    send(data) {
      const message = JSON.parse(data);
      if (message.type === 'ModifyQuerySet') {
        for (const change of message.modifications) {
          if (change.type === 'Add') {
            control.added[change.queryId] = change.udfPath;
            if (JSON.stringify(change.args).includes('"owned"')) {
              control.owned.add(change.queryId);
            }
          }
          if (change.type === 'Remove') control.removed.add(change.queryId);
        }
      }
      if (message.type === 'Mutation') {
        control.log.push({ kind: 'send Mutation', requestId: message.requestId, udfPath: message.udfPath });
      }
      if (message.type === 'Authenticate') control.log.push({ kind: 'send Authenticate' });
      this.inner.send(data);
    }
    close(code, reason) { this.inner.close(code, reason); }
  }
  LoggedSocket.CONNECTING = 0;
  LoggedSocket.OPEN = 1;
  LoggedSocket.CLOSING = 2;
  LoggedSocket.CLOSED = 3;
  globalThis.WebSocket = LoggedSocket;
})();
''';

final class SocketLog {
  SocketLog._();

  static SocketLog install() {
    final document = globalContext['document']! as JSObject;
    final script =
        document.callMethod<JSObject>('createElement'.toJS, 'script'.toJS);
    script['text'] = _harness.toJS;
    (document['head']! as JSObject)
        .callMethod<JSAny?>('appendChild'.toJS, script);
    return SocketLog._();
  }

  static const checks = true;

  JSObject get control => globalContext['icarusSocketControl']! as JSObject;

  void uninstall() {
    control.callMethod<JSAny?>('release'.toJS);
    globalContext['WebSocket'] = control['Real'];
  }

  int get opened => (control['opened']! as JSNumber).toDartInt;

  List<Map<String, Object?>> get entries => [
        for (final entry in jsonDecode(
          (control.callMethod<JSString>('logJson'.toJS)).toDart,
        ) as List)
          Map<String, Object?>.from(entry as Map),
      ];

  ({List<Map<String, Object?>> transitions, List<int> opensBefore}) _replay() {
    final transitions = <Map<String, Object?>>[];
    final opensBefore = <int>[];
    var opens = 0;
    for (final entry in entries) {
      switch (entry['kind']) {
        case 'open':
          opens++;
        case 'Transition':
          transitions.add(entry);
          opensBefore.add(opens);
      }
    }
    return (transitions: transitions, opensBefore: opensBefore);
  }

  String? udfPathOf(int queryId) =>
      ((control['added']! as JSObject)[queryId.toString()] as JSString?)
          ?.toDart;

  void expectStampsMatch(Iterable<ResultStamp> stamps, String what) {
    final (:transitions, :opensBefore) = _replay();
    for (final stamp in stamps) {
      if (stamp.snapshot == 0) {
        expect(stamp.serverTime, isNull, reason: '$what at snapshot 0');
        continue;
      }
      expect(stamp.snapshot, lessThanOrEqualTo(transitions.length),
          reason: '$what: snapshot ${stamp.snapshot} of '
              '${transitions.length} transitions');
      final transition = transitions[stamp.snapshot - 1];
      expect(stamp.serverTime, transition['ts'],
          reason: '$what: the server time of transition ${stamp.snapshot}');
      expect(stamp.connection, opensBefore[stamp.snapshot - 1],
          reason: '$what: the socket transition ${stamp.snapshot} came on');
    }
  }

  void expectWatchStampsMatch(
    String udfPath,
    Iterable<ResultStamp> stamps,
    String what,
  ) {
    final (:transitions, opensBefore: _) = _replay();
    for (final stamp in stamps) {
      if (stamp.snapshot == 0) continue;
      final queries = (transitions[stamp.snapshot - 1]['queries']! as List)
          .map((id) => udfPathOf(id as int));
      expect(queries, contains(udfPath),
          reason: '$what: transition ${stamp.snapshot} carries $udfPath');
    }
  }

  void expectMutationStampsMatch(
    String udfPath,
    List<ResultStamp> answered,
    String what, {
    int sentBefore = 0,
  }) {
    final log = entries;
    final sent = [
      for (final entry in log)
        if (entry['kind'] == 'send Mutation' && entry['udfPath'] == udfPath)
          entry['requestId'],
    ].skip(sentBefore).toList();
    expect(sent.length, greaterThanOrEqualTo(answered.length), reason: what);
    for (final (index, stamp) in answered.indexed) {
      final responseAt = log.indexWhere((entry) =>
          entry['kind'] == 'MutationResponse' &&
          entry['requestId'] == sent[index]);
      expect(responseAt, isNonNegative, reason: '$what $index: no response');
      final committed = log[responseAt]['ts'] as num?;
      var transitionsBefore = 0;
      for (final entry in log.take(responseAt)) {
        if (entry['kind'] == 'Transition') transitionsBefore++;
      }
      if (committed == null) {
        expect(stamp.snapshot, transitionsBefore,
            reason: '$what $index: a failure carries the last transition '
                'before its response');
        continue;
      }
      var snapshot = transitionsBefore;
      int? resolvedAt;
      for (final entry in log.skip(responseAt + 1)) {
        if (entry['kind'] != 'Transition') continue;
        snapshot++;
        if ((entry['ts']! as num) >= committed) {
          resolvedAt = snapshot;
          break;
        }
      }
      expect(stamp.snapshot, resolvedAt,
          reason: '$what $index: the first transition after its response '
              'at or after its commit');
    }
  }

  bool get sawChunk => (control['sawChunk']! as JSBoolean).toDart;
}
