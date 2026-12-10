# ADR 0011: Every cloud answer can say which state of the client it comes from

**Status:** Accepted (2026-11-25)

## Context

The library store takes live results, one-shot reads and batch answers in
whatever order they reach Dart. A live update can arrive after a newer read,
two snapshots can share a server time, and a reconnect can start the server's
time earlier than before. Nothing the app received said which of two answers
was newer.

## Decision

Stamped calls answer with a `ResultStamp`: **client**, **snapshot** (server
transitions that client has applied), **connection** (the connection
generation it was on) and **serverTime**. Snapshot orders answers of one
client; stamps from two clients are never compared. `serverTime` does not
order answers on its own, because two snapshots can tie on it and a new
connection can start at an earlier time.

A successful mutation's stamp carries a snapshot whose time is at or after its
commit. On the native client: if the response arrives first, the first
transition that reaches that time; if a qualifying transition already arrived,
the snapshot held when the response is handled, which qualifies even if it is
later than the first. The web client differs; see below. That
results from that snapshot on include the write rests on the sync protocol,
not on the client, so a reader that needs a result to include a write checks
both snapshot and time. A failed mutation carries the last
snapshot the client applied: when this client handled the answer, not which
server state the function ran against.

On the stamped calls a server function's failure is a stamped answer. A
failure of the call itself (timeout, undecodable value) throws or ends the
watch.

## Web

Every build constructs its client with `stamped: true`. On web that client
sits on the bundle's `BaseConvexClient` with one transition handler, and the
client delivers every watch itself so each value carries the stamp of the
transition that changed it. A group is handed on only when every member came
on the current connection, so a group never mixes connections.

A successful mutation resolves in the first Transition the client applies
after the response whose time is at or after its commit, and carries that
Transition's stamp.

The server time is a JavaScript number on the web: exact to 2^53, about
256 ns at today's times, rounded the same way for every stamp so order holds.
The one place it can tell: after a reconnect, the store's time gate can pass
early if an admitted snapshot's true time is less than 256 ns below a
mutation's commit time.

`tool/check_convex_web_binding.mjs` pins the bundle behaviour this rests on.
`test/collab/live/stamped_transport_live_test.dart` and
`test/collab/live/stamped_transport_reconnect_web_test.dart` check stamps
against the raw protocol log in the gauntlet lane.
