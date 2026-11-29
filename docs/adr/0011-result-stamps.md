# ADR 0011: Every cloud answer can say which state of the client it comes from

**Status:** Accepted (2026-11-25)
**Feature:** The app's Convex transport (`lib/collab/transport/`, `lib/collab/src/convex_client_*.dart`, the generated `StampedConvexQuery`), on the vendored clients' timed calls (`third_party/convex_rs`, `third_party/convex_flutter`, their `ICARUS_PATCH.md`)

## Context

The library store is to take the editor's live results and its own one-shot reads and batch answers, in whatever order they reach Dart. A live update can arrive after a newer read; two snapshots can share a server time; a reconnect can start the server's time earlier than before. Nothing the app received said which of two answers was newer.

## Decision

The stamped calls (`StampedConvexTransport`, `StampedConvexQuery.fetch`, `watch` and `watchTogether`, `mutationStamped`) answer with a `ResultStamp`. The ordinary calls are unchanged and never reach the stamped path. A stamp holds:

- **client**: which client in this run of the app gave the answer. Stamps of two clients are never compared.
- **snapshot**: how many server transitions that client had applied when the answer was taken, counted in the Rust client from the client's start. For one client, a higher snapshot is a newer state, and two answers of one query with the same snapshot are the same answer.
- **connection**: the connection generation the client was on when it applied the state the answer comes from. A higher number is a later connection, and numbers can be skipped: it goes up each time the client starts again on a new socket, a failed dial included. `generation()` gives the client and the connection generation it is on now; an answer of that client stamped with a lower connection comes from an earlier connection.
- **serverTime**: the snapshot's server time in nanoseconds, absent before the client has applied any server state. The time does not order answers on its own: two snapshots can share it, and a new connection can start at an earlier time.

A mutation's stamp, when it succeeds, is a snapshot whose time is at or after its commit: the first such transition when the response came first, else the snapshot held when the response arrived. That results from that snapshot on show the write rests on the sync protocol, not on the client, so a reader that needs a result to include a write checks both the snapshot and the time against the answer's. When the function fails, the answer carries the last snapshot the client applied: it says when this client handled the answer, not which server state the function ran against. After a reconnect and before the next transition, that snapshot can still carry the earlier connection generation.

A stamped group's update carries one stamp for every member, and fills members that did not change from the last full update.

## Web

A client built with `ConvexConfig.stamped` sits on the browser bundle's `BaseConvexClient` ([#798](https://github.com/SunkenInTime/icarus/issues/798)). Without it the web client is the bundle's simple `ConvexClient`, and every stamped call throws `UnsupportedError`. The released web build is built that way, because the store does not run on web yet.

- **One transition handler,** installed in the same turn the client is built, before its socket opens. It is the only handler the client adds, and nothing passes an optimistic update, so every call is a server Transition, except the one call a failed mutation makes, which carries that failure.
- **Each Transition adds one to the snapshot.** Its connection is the bundle's `connectionCount` read in the handler, which counts the opens that succeeded, not failed dials. Its server time is the Transition's end time.
- **The client delivers every watch itself.** A value carries the stamp of the Transition that changed it. A read or a new watch of a value already held carries the newest stamp when the value came on the current connection; a value held from an earlier connection keeps its own stamp until a Transition on the current one delivers it again. A group, on its first delivery and every later one, is handed on only when every member came on the connection the socket is on now. An error a query answers is a stamped answer like a value. After every Transition, a value the bundle no longer holds (the server removed its query, or a reopen dropped it) is held no longer, so it can't go out under a newer stamp. A watcher never gets the same stamp twice.
- **A successful mutation** resolves in the first Transition the client applies after the response whose time is at or after its commit, and carries that Transition's stamp. **A failed one** carries the stamp applied when its response came. Both are recorded in the handler call that reflects the request, by its id, so a later Transition handled before the caller resumes cannot relabel it. A call the bundle refuses before sending, such as an argument it cannot encode, throws. A handler call carrying both a failed mutation and changed queries breaks the rule this rests on, and throws.
- **A sign-in callback runs in the zone it was set from,** guarded like the listeners: the bundle installs a confirmed sign-in after calling it, so a callback that threw would otherwise stop the count.
- **A listener runs in the zone it subscribed from,** after the stamp is applied; one that throws reports there and stops nothing else.
- **The server time is a JavaScript number on the web:** exact to 2^53, so at today's times within about 256 ns, and rounded the same way for every stamp, so its order holds. Snapshot and connection are exact. The one place this can tell: the store's separate time gate can pass early if, after a reconnect, an admitted snapshot's true time is less than 256 ns below a mutation's commit time.

`tool/check_convex_web_binding.mjs` pins the bundle behaviour this rests on. `test/collab/live/stamped_transport_live_test.dart` and `test/collab/live/stamped_transport_reconnect_web_test.dart` run in Chrome against a local deployment, and check every stamp against a log of the raw protocol the socket carried.

## Consequences

- On the stamped calls, a server function's failure is a stamped answer. A failure of the call itself is not an answer: a timeout, or a value that does not decode, throws, or ends a watch with that error. A timed answer with both or neither of a value and an error is a fault and ends the watch.
- An empty group is refused.
- `test/collab/live/stamped_transport_live_test.dart` checks reads, watches, groups and answers against a local deployment, from `tool/convex_client_gauntlet/runtime/tool/run_with_local_deployment.mjs` in the gauntlet lane, natively and in Chrome. Native reconnects are covered by the Rust client's own tests, web ones by the Chrome reconnect test.
