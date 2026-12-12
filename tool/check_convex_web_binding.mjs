// Checks that every JS member the web Convex binding declares exists in the
// Convex browser bundle the web build ships.
//
// lib/collab/src/convex_client_web.dart binds the bundle through
// `dart:js_interop` extension types. A member the bundle lacks compiles fine
// and only throws at runtime in the browser (a web build once called
// `clearAuth` on the browser ConvexClient, which has none). This script reads
// the `external` members from the Dart source, builds a real ConvexClient from
// web/convex.browser.bundle.js over a stub WebSocket (no network), and fails
// if any member is missing.
//
// Run: node tool/check_convex_web_binding.mjs [--require-installed]
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const bindingPath = path.join(root, 'lib/collab/src/convex_client_web.dart');
const bundlePath = path.join(root, 'web/convex.browser.bundle.js');

/** The `external` members of each extension type, and its `@JS` name. */
function readBinding(source) {
  const types = new Map();
  const typePattern =
    /(?:@JS\(\s*(?:'([^']*)')?\s*\)\s*)?extension type (\w+)\._\([^)]*\)[^{]*\{([\s\S]*?)\n\}/g;
  for (const [, jsName, typeName, body] of source.matchAll(typePattern)) {
    const members = [];
    for (const line of body.split('\n')) {
      const trimmed = line.trim();
      if (!trimmed.startsWith('external ')) continue;
      if (/^external factory\b/.test(trimmed)) continue; // checked via jsName
      const getter = trimmed.match(/\bget\s+(\w+)\s*;/);
      const operator = trimmed.match(/\boperator\s*(\S+?)\s*\(/);
      const method = trimmed.match(/(\w+)\s*\(/);
      if (getter) members.push(getter[1]);
      else if (operator) members.push(`operator ${operator[1]}`);
      else if (method) members.push(method[1]);
    }
    types.set(typeName, { jsName, members });
  }
  return types;
}

const sockets = [];
let timers = [];

/** A WebSocket the check drives by hand: it opens and answers only when told. */
class StubWebSocket {
  static CONNECTING = 0;
  static OPEN = 1;
  static CLOSING = 2;
  static CLOSED = 3;
  constructor(url) {
    this.url = url;
    this.readyState = StubWebSocket.CONNECTING;
    this.sent = [];
    sockets.push(this);
  }
  send(text) {
    this.sent.push(JSON.parse(text));
  }
  close() {
    this.readyState = StubWebSocket.CLOSED;
  }
  addEventListener() {}
  removeEventListener() {}
}

function loadBundle() {
  const context = vm.createContext({
    console,
    setTimeout: (fn, ms) => {
      const timer = { fn, ms };
      timers.push(timer);
      return timer;
    },
    clearTimeout: (timer) => {
      timers = timers.filter((other) => other !== timer);
    },
    setInterval,
    clearInterval,
    queueMicrotask,
    URL,
    TextEncoder,
    TextDecoder,
    crypto: globalThis.crypto,
    fetch: async () => {
      throw new Error('network disabled in binding check');
    },
    WebSocket: StubWebSocket,
  });
  context.globalThis = context;
  vm.runInContext(
    `${fs.readFileSync(bundlePath, 'utf8')}\nglobalThis.convex = convex;`,
    context,
    { filename: bundlePath },
  );
  return context;
}

const failures = [];
const requireInstalled = process.argv.slice(2).includes('--require-installed');
const installedPkgDir = path.join(root, 'node_modules/convex');
const installedBundlePath = path.join(installedPkgDir, 'dist/browser.bundle.js');
if (!requireInstalled && !fs.existsSync(installedPkgDir)) {
  console.log('skip  node_modules/convex is not installed, so the shipped bundle is not compared with it');
} else if (!fs.existsSync(installedBundlePath)) {
  failures.push(
    'node_modules/convex/dist/browser.bundle.js is missing; check whether convex moved its browser bundle',
  );
} else if (!fs.readFileSync(installedBundlePath).equals(fs.readFileSync(bundlePath))) {
  failures.push(
    'web/convex.browser.bundle.js differs from node_modules/convex/dist/browser.bundle.js. ' +
      'Copy the installed bundle over it after changing the convex version.',
  );
} else {
  console.log('ok  web/convex.browser.bundle.js matches the installed convex package');
}
const types = readBinding(fs.readFileSync(bindingPath, 'utf8'));
const context = loadBundle();

// How to get a live instance of each bound JS type. A new extension type in
// the binding must be added here, so it cannot go unchecked.
const client = new context.convex.ConvexClient('https://binding-check.convex.cloud');
const browserBuiltins = new Set(['_JsUint8ArrayView', '_JsReadableUint8Array']);
const bundleFacts = checkBundleFacts();
const instances = {
  _JsConvexClient: client,
  _JsBaseConvexClient: client.client,
  _JsConnectionState: client.connectionState(),
  ...bundleFacts.instances,
};

for (const [typeName, path] of [
  ['_JsConvexClient', 'convex.ConvexClient'],
  ['_JsBaseClient', 'convex.BaseConvexClient'],
]) {
  if (types.get(typeName)?.jsName !== path) {
    failures.push(`${typeName} is bound to '${types.get(typeName)?.jsName}', expected '${path}'`);
  }
}
const baseClientBinding =
  fs.readFileSync(bindingPath, 'utf8').match(/extension type _JsBaseClient[\s\S]*?\n\}/)?.[0] ?? '';
for (const call of ['mutation', 'enqueueMutation']) {
  const declared = baseClientBinding.match(new RegExp(`external [^\\n]* ${call}\\(([^)]*)\\);`));
  if (!declared || declared[1].split(',').filter((p) => p.trim()).length !== 2) {
    failures.push(
      `_JsBaseClient.${call} must take only a name and args: an optimistic update ` +
        'would call the transition handler with no server transition',
    );
  }
}

const constructorPath = types.get('_JsConvexClient')?.jsName;
if (constructorPath !== 'convex.ConvexClient') {
  failures.push(
    `_JsConvexClient is bound to '${constructorPath}', expected 'convex.ConvexClient'`,
  );
}

for (const [typeName, { members }] of types) {
  if (browserBuiltins.has(typeName)) continue;
  const instance = instances[typeName];
  const all = Array.isArray(instance) ? instance : [instance];
  if (instance === undefined) {
    failures.push(
      `${typeName}: no instance to check. Add it to the table in ` +
        'tool/check_convex_web_binding.mjs.',
    );
    continue;
  }
  for (const member of members) {
    if (member.startsWith('operator ')) continue;
    if (!all.some((one) => one !== undefined && member in one)) {
      failures.push(`${typeName}.${member} does not exist in the Convex browser bundle`);
    } else {
      console.log(`ok  ${typeName}.${member}`);
    }
  }
}

// The stub socket never reports closing, so close() is not awaited.
void client.close();
void bundleFacts.base.close();

if (failures.length > 0) {
  console.error('\nConvex web binding does not match web/convex.browser.bundle.js:');
  for (const failure of failures) console.error(`  - ${failure}`);
  process.exit(1);
}
console.log('\nConvex web binding matches the browser bundle.');

function encodeTs(value) {
  const bytes = new Uint8Array(8);
  let rest = BigInt(value);
  for (let i = 0; i < 8; i++) {
    bytes[i] = Number(rest & 0xffn);
    rest >>= 8n;
  }
  return Buffer.from(bytes).toString('base64');
}

function checkBundleFacts() {
  const fact = (holds, what) => {
    if (holds) console.log(`ok  ${what}`);
    else failures.push(`the bundle no longer holds: ${what}`);
  };
  const calls = [];
  const base = new context.convex.BaseConvexClient('https://facts.convex.cloud', () => {});
  base.addOnTransitionHandler((transition) => calls.push(transition));
  const socket = sockets[sockets.length - 1];
  socket.onopen();
  fact(base.connectionState().connectionCount === 1, 'an open counts connection 1');
  const subscription = base.subscribe('facts:query', {});
  const failingSubscription = base.subscribe('facts:failing', {});
  const added = socket.sent
    .filter((message) => message.type === 'ModifyQuerySet')
    .flatMap((message) => message.modifications.map((change) => ({ ...change, newVersion: message.newVersion })));
  const queryId = added.find((change) => change.udfPath === 'facts:query').queryId;
  const failingId = added.find((change) => change.udfPath === 'facts:failing').queryId;
  const querySet = Math.max(...added.map((change) => change.newVersion));
  let version = { querySet: 0, identity: 0, ts: encodeTs(0) };
  const deliver = (message) => socket.onmessage({ data: JSON.stringify(message) });
  const transition = (ts, modifications) => {
    const end = { querySet, identity: 0, ts: encodeTs(ts) };
    deliver({ type: 'Transition', startVersion: version, endVersion: end, modifications });
    version = end;
  };

  transition(1000, [
    { type: 'QueryUpdated', queryId, value: 1, logLines: [] },
    { type: 'QueryFailed', queryId: failingId, errorMessage: 'refused', errorData: { code: 'NOT_FOUND' }, logLines: [] },
  ]);
  const first = calls[0];
  fact(calls.length === 1, 'a Transition calls the handler once');
  fact(first?.reflectedMutations.length === 0, 'a Transition with no mutation reflects none');
  fact(first?.timestamp?.high === 0 && first?.timestamp?.low === 1000, "the handler's timestamp is the Transition's end time");
  const changed = new Map((first?.queries ?? []).map((query) => [query.token, query]));
  const updated = changed.get(subscription.queryToken)?.modification.result;
  const failed = changed.get(failingSubscription.queryToken)?.modification.result;
  fact(updated?.success === true && updated?.value === 1, 'a value comes with its token and result');
  fact(failed?.success === false && failed?.errorMessage === 'refused' && failed?.errorData?.code === 'NOT_FOUND',
    'an error a query answers comes with its token, message and data');

  const refusing = base.enqueueMutation('facts:refuse', {});
  const refusedId = refusing.requestId;
  fact(socket.sent.filter((message) => message.type === 'Mutation').at(-1).requestId === refusedId,
    'an enqueued mutation names the request it sends');
  deliver({ type: 'MutationResponse', requestId: refusedId, success: false, result: 'no', logLines: [] });
  const refusal = calls[1];
  fact(calls.length === 2 && refusal.queries.length === 0 &&
    refusal.reflectedMutations.length === 1 && refusal.reflectedMutations[0].result.success === false &&
    refusal.reflectedMutations[0].requestId === refusedId,
    'a failed mutation calls the handler once, with only its failure, by its request');

  const order = [];
  const enqueued = base.enqueueMutation('facts:write', {});
  const succeeding = enqueued.mutationPromise.then((result) => order.push(result.success ? 'resolved' : 'refused'));
  const writeId = enqueued.requestId;
  deliver({ type: 'MutationResponse', requestId: writeId, success: true, result: null, ts: encodeTs(2000), logLines: [] });
  fact(calls.length === 2, 'a successful mutation response calls no handler');
  const stopOrdering = base.addOnTransitionHandler(() => {
    order.push('handler');
    stopOrdering();
  });
  transition(2000, [{ type: 'QueryUpdated', queryId, value: 2, logLines: [] }]);
  const covering = calls[2];
  fact(calls.length === 3 && covering.reflectedMutations.length === 1 && covering.reflectedMutations[0].result.success === true &&
    covering.reflectedMutations[0].requestId === writeId,
    'the Transition that covers a successful mutation reflects it by its request, in one handler call');

  const refusedOnOneStack = base.enqueueMutation('facts:refuse-again', {}).requestId;
  deliver({ type: 'MutationResponse', requestId: refusedOnOneStack, success: false, result: 'no', logLines: [] });
  transition(2200, [{ type: 'QueryUpdated', queryId, value: 3, logLines: [] }]);
  const [alone, changes] = calls.slice(3, 5);
  fact(calls.length === 5 &&
    alone.queries.length === 0 && alone.reflectedMutations.length === 1 && alone.reflectedMutations[0].result.success === false &&
    changes.queries.length === 1 && changes.reflectedMutations.length === 0,
    'a failed mutation and a Transition delivered on one stack are two handler calls: the failure alone, then the changes');

  transition(2500, [{ type: 'QueryRemoved', queryId: failingId }]);
  const removal = calls[5];
  fact(calls.length === 6 && !removal.queries.some((query) => query.token === failingSubscription.queryToken),
    'a query the server removes is not among the changed queries');
  fact(!base.hasLocalQueryResultByToken(failingSubscription.queryToken),
    'a query the server removes no longer has a held result');

  socket.onclose({ code: 1006, reason: 'facts' });
  const reconnect = timers.find((timer) => timer.ms < 10_000);
  reconnect?.fn();
  const reopened = sockets[sockets.length - 1];
  reopened.onopen();
  fact(base.connectionState().connectionCount === 2, 'a reopen counts one more connection');
  fact(calls.length === 6, 'a reopen calls no handler');
  fact(base.localQueryResultByToken(subscription.queryToken) === 3, 'a reopen keeps the held result');

  const transitionInstance = first;
  return {
    base,
    succeeding,
    order,
    instances: {
      _JsBaseClient: base,
      _JsQuerySubscription: subscription,
      _JsClientTransition: transitionInstance,
      _JsQueryChange: first?.queries[0],
      _JsQueryModification: first?.queries[0]?.modification,
      _JsReflectedMutation: refusal?.reflectedMutations[0],
      _JsEnqueuedMutation: enqueued,
      _JsFunctionResult: [updated, failed],
      _JsTimestamp: first?.timestamp,
      _JsBaseConnectionState: base.connectionState(),
    },
  };
}

await bundleFacts.succeeding;
if (bundleFacts.order.join(' ') !== 'handler resolved') {
  console.error(`a successful mutation resolved in the order ${bundleFacts.order.join(' ')}`);
  process.exit(1);
}
console.log('ok  a successful mutation resolves after the handler of the Transition that covers it');
