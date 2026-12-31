# Collaborative editing

Two people editing one strategy while online never have to choose between
their work and a teammate's. Cloud edits merge by field, the way Figma does:
changes to different fields of one item both land, and of two changes to the
same field the one that reaches the server last wins. The server rule lives
in `convex/lib/fieldMerge.ts`.

## The product decision

- **Online edits merge silently.** Last writer per field wins. Live presence
  shows who is touching what, so collisions are rare and visible.
- **Offline edits refuse and ask.** An op that waited offline carries `base`,
  the field values it last saw. If a named field now holds neither that base
  nor the op's own value, the server refuses with `field_conflict`, writes
  nothing, and the item waits in "Sync needs attention" for Use cloud, Keep
  mine or Keep both. This was Dara's call: an offline collision is never
  resolved in silence.
- An edit to an item a teammate deleted is refused as `deleted`; Keep mine
  brings the item back.

## Fields that move together

A merge must never combine half of one edit with half of another, so the
client names every field of a group when any one changes (drawing geometry
with its bounding box, text position with size, rotation with length, and so
on). The groups, identity keys and later fields are one table,
`packages/icarus_library/lib/src/field_rules.dart`; the server keeps its own
copy and CI fails when they differ.

## What the client promises

- **`liveBasis` is a server time held when the change was written**, never a
  newer one picked up while it waited to send. Unchecked changes (a merge
  without `base`, a delete with `lastWriterWins`) are bounded by it: the
  server refuses the batch with `UNCHECKED_OUTSIDE_WINDOW` when it arrives
  more than 30 s after that time, and the client resends the same ops
  checked under the same op ids. This exists because the Convex client
  resends a call pending across a lost connection with its original
  arguments, however late ([#714](https://github.com/SunkenInTime/icarus/issues/714)).
  The store's sender (`lib/collab/store_batch.dart`, through
  `applyWireBatchStamped`) sets `sendsLiveBasis` and `sendsLives` on every
  batch.
- **An op sends `base` unless it is live**: made while connected, with no
  disconnect before the queue took it. Work queued offline, recovered after a
  restart, or retried automatically is not live. The server remembers op ids
  for 30 days, so an unguarded replay after that could overwrite newer work.
- **The acked base is the payload the client sent, never the merged row.**
  The merged row arrives as an ordinary remote change. Taking it as the base
  would make the next diff send a teammate's fields back as the user's own.
- **A whole write claims only a revision whose content the client drew.** A
  base never goes back to an older revision when a page is read late.
- **Keep mine after `field_conflict` sends the user's fields with a base of
  what the server held when it refused**, so a later teammate change still
  asks.
- **A pending edit's own fields stay on screen until the server's copy
  includes them**, so nothing flickers.

## Which row an edit means

A revision names a version only within one life of a row. Ids can be reused
after a tombstone is purged (30 days) or a strategy is deleted, and revisions
restart. A row's life is its server-set `createdAt`. Ops carry `expectedLife`
and batches carry `strategyLife`; a mismatch is `row_replaced` or
`STRATEGY_REPLACED`, and the client asks its user about every op made in the
old life.

Known limits: an op that names a page only as a place (add onto, move to)
carries no life for that page, so an item can still land on a page re-created
under the same id within one strategy life. Two rows created under one id in
the same millisecond share a life. If the connection drops while a live op is
in flight, the transport can resend it without a base, and within 30 seconds
of its live basis it lands as the last write. Past that window the server
refuses the batch.

## Fields added after clients shipped

An older build decodes an item into the fields it knows, so sent a newer
field it would drop it and its next save would delete it for everyone. Each
such field is listed in `LATER_ELEMENT_FIELDS` (`convex/lib/elementFields.ts`)
with a level. Reads leave out fields past the client's level, and a write that
omits a stored later field keeps it. `caption` and `wallPath` are cleared by
writing them empty, and `rangeOpacityPercent` by writing 100; `mapDoor` and
`isZone` are never cleared once set.
