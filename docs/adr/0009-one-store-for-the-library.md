---
status: accepted
---

# One store on the device for every strategy

Icarus kept the library in two shapes: a local strategy was one Hive object
written whole on each save, and a cloud strategy was server rows plus an
outbox, an offline copy and a live read stitched together in memory. The
editor branched between them at 141 places in 34 files, about 13,000 lines
existed only to bridge them, and the bugs that lost work came from that
bridge: a page switch that waited on the network, a failed save treated as
saved, an unreadable row inferred as a delete.

We keep every strategy, local or cloud, in one store on the device, in the
server's row shape. The editor reads and writes only that store. In a cloud
strategy an edit is an op, saved the moment the store accepts it; the store
holds the base (rows as the server last confirmed them) and the pending ops,
and the user sees the base with pending ops applied. Sending ops and reading
the server's changes is a separate job that never touches the editor. A local
strategy is the same store with nothing to send.

The store lives in `packages/icarus_library`, a pure Dart package with no
Flutter, Riverpod or widgets; a package boundary held where an import rule
had not (all 19 directories under `lib/` were in one import cycle). Payloads
stay the canonical JSON the server and .ica files already hold.

## As built

- A local strategy is not edited through ops. A save hands over the whole
  strategy, and `StoreLibrary.putStrategy` writes what differs from the one
  it holds: the strategy's own row, every page's row and settings (small,
  written only when they differ), and the items of the pages whose content
  is not the held page's. So saving the page on screen reads and writes that
  page alone; a reorder, a rename, a side or a settings change writes page
  and settings rows and reads no items; a new page writes its own items; a
  deleted page takes only its own rows. A page's items take the ids other
  pages hold as taken, so pages that share item ids do not rewrite each
  other. A strategy the library does not hold, one read at an older version,
  and any save still waiting behind one that failed are written whole.
- At startup the library lists each local strategy from its stored summary
  and reads only the version it was written at (`StoreLibrary.load`). A
  strategy's rows are read when something asks for it whole
  (`StoreLibrary.readStrategy`: open, duplicate, export, Move to Cloud,
  replay capture), brought up to this build's version in memory, and held
  for the rest of the session; its next save writes it whole at that
  version. A strategy whose rows cannot be read stays listed and is found
  when it is read, not at startup. A strategy written by a newer build, or
  on a map this build does not know, still stops the library opening.
- Only cloud strategies are read a page at a time and written per op.
- The store takes an op on a local strategy, though nothing in the app sends
  one yet ([#1177](https://github.com/SunkenInTime/icarus/issues/1177)). It
  writes rows a whole read and a whole save accept:
  - Deleting an item removes its row. A row marked deleted exists to tell the
    server, and a local strategy has no one to tell.
  - Deleting a page keeps the page and everything on it as trash, with the
    time it was deleted and the time until which it can be restored: 30 days,
    the server's `TRASH_RETENTION_MS` in `convex/lib/entities.ts`.
    `page.restore` brings it back as it was, and is refused once that time
    is up, whether or not the page has been removed yet.
  - A whole read leaves trashed pages out of the strategy it returns. A whole
    save and a page save never change a trashed page: they keep it and what
    is on it. They refuse a save that names it, as a page or as one to
    remove, and an item that takes the id of one on it. Only `page.restore`
    and the purge change the trash. Any other row marked deleted is still
    refused.
  - `LibraryStore.purgeExpiredTrash` removes trashed pages whose time is up.
    The app runs it after the first frame, once per start. It reads the page
    rows of one local strategy per turn, so a save does not wait for it.
  - An op is refused unless the strategy's `written` row says the version the
    store was opened with (`writesAt`, the app's `Settings.versionNumber`).
    Opening a strategy written by an older version does not write that row;
    its next save does.
- A local strategy can have a draft: a second copy of its rows in an area of
  its own (`d/<digest>`, beside the strategy's `s/<digest>`), with the same
  ids. Nothing in the app makes one yet
  ([#1177](https://github.com/SunkenInTime/icarus/issues/1177), for "Don't
  save" with Autosave off).
  - `makeDraft` copies the rows as stored, without reading them into items.
    `commit(..., draft: true)` and the reads with `draft: true` work on the
    copy. The strategy's own rows and its listed summary do not change, and
    a draft edit is announced as `DraftEdited`, not `StrategyEdited`.
  - `saveDraft` makes the strategy's rows equal the draft's in one commit,
    writing only the rows that differ, and keeps the draft. `discardDraft`
    removes the draft and never writes the strategy.
  - A draft is found when the store opens (`hasDraft`), so one left by a
    stop is still there. `draftStanding` says whether it differs from the
    strategy.
  - Removing the strategy removes its draft. A rename or a move from the
    library is written to the draft too, so a later save does not undo it.
  - A draft takes an op only at the version it was made at, like the
    strategy. A draft from another version still saves and discards.
  - A draft holding more rows that cannot be read than the strategy holds
    is not saved over it (`DraftDamaged`). It still discards.
  - Opening a local strategy deletes the picture files nothing uses. A
    picture on a trashed page or in the draft counts as used, and if those
    cannot be read no file is deleted.
  - A build from before the draft never lists `d/` areas, so it neither reads
    nor writes one.
- A local strategy opens through the store editor the cloud ones use, owned
  by this device with no account
  ([#1177](https://github.com/SunkenInTime/icarus/issues/1177)). Canvas
  edits, page adds, deletes, renames and reorders, the map and the theme are
  written as ops, a deleted page is listed for restore, and a copy onto
  another page gets a copy id. This was behind a switch (`LocalOps`) through
  steps 3 to 7 and is on for everyone since step 8. The old local editor is
  still in the code until step 9 deletes it: a driver build started with
  `ICARUS_LOCAL_OPS=0` runs it, and the app's tests run it unless a test
  turns the switch on (`test/flutter_test_config.dart`), because most of them
  read the saved strategy from the copy the library no longer holds for a
  strategy that is open. "With that switch on" below means always, in a
  shipped build.
- With that switch on, a strategy that has an item id on more than one place
  (the old Add page and "copy to next page" kept the id) has its ids made one
  of a kind when it opens (`lib/migrations/item_ids_once_migration.dart`), and
  is saved that way before the store editor takes it. Pages are taken in
  order; the first holder keeps its id, each later one gets the copy id a
  store copy gets, `<id>~cp1~<uuid>`, so the page transition still pairs them
  by the id they came from. A renamed picture keeps showing the file it
  showed; a renamed lineup spot renames the ends of its links on that page.
  It runs on what the strategy holds and not on its version number, so a
  strategy already one of a kind is left alone and running it twice changes
  nothing. With the switch off nothing is renamed.
- A root is on a page once. The page transition pairs two items with
  different ids only when their root is on each page exactly once, so an item
  and a copy of it pasted beside it, sharing a root, stopped moving between a
  page and its copy and faded instead
  ([#1189](https://github.com/SunkenInTime/icarus/issues/1189)). A paste now
  keeps the root only on a page that does not hold it, and otherwise takes a
  plain new id; this is for cloud strategies too. The migration above gives
  such a pasted copy a plain new id wherever an old local strategy has one
  beside its original, and the copies of it on later pages copy ids of that.
  A cloud strategy that already has such a pair keeps its ids: renaming an
  item other people may be editing is not worth a glide. For those, the
  transition pairs items of one root and kind, when a root is on a page more
  than once, so that together they move the least (closest first, then any
  two swapped while that shortens the squared distances). That is a guess,
  and it replaced "pair nothing". It is right for a page just copied, where
  each copy is where its original was, and for two moved together. Two moved
  different ways can pair the other way round, and so can three or more
  moved together: swapping two at a time can stop short of the best pairing.
- With that switch on, a replay capture after the first is written to a local
  strategy as ops (`lib/replay/local_capture_ops.dart`): one page after the
  last, its players and utility under copy ids of their replay ids, in one
  batch that lands whole or not at all. An editor that has the strategy open
  hears the change and lists the page. When the strategy has a draft the
  same page goes into the draft as well, so neither keeping nor dropping the
  draft loses it; the two writes then differ only in the header's
  `updatedAt`, which is enough for the store to call the draft different.
  The first capture still makes the strategy with a whole save: nothing has
  it open yet.
- With that switch on and Autosave off, the editor works on a draft
  (`lib/strategy/local_draft.dart`). The first edit makes it, and the editor
  reads and writes it from then on; Save writes it over the strategy and keeps
  it; Don't save deletes it and writes nothing else. A draft equal to the
  strategy is deleted when the editor closes, because left behind it would
  differ as soon as the strategy changed outside the editor and be offered
  for recovery. A draft that differs, found when a strategy opens, is what a
  crash or a kill left: the saved strategy is shown, nothing is written, and
  the editor asks "Keep unsaved changes?". Keep goes on from the draft, still
  unsaved; Don't keep deletes it. A draft an older build wrote cannot be
  edited by this one, so Keep saves it and brings the strategy to this build
  instead. Turning Autosave on saves the
  draft and deletes it, since with Autosave on there is no unsaved copy.
  Whether a draft "differs" is a comparison of stored rows, so an edit undone
  again still counts as a change.
- The Hive boxes shipped builds wrote are copied into the store once and then
  never written or read again. An older build installed over this one sees
  the library as it was at the copy, and its edits do not come back.
- A cloud strategy the store does not hold as sendable work for the signed-in
  account (a viewer's, a share link's, one opened before the store is ready)
  opens view-only. There is no second write path.

## What stays as it is

- The wire protocol and the server: the same 15 op types, op IDs, revisions
  and field merge.
- Work a shipped build queued. Its outbox records are moved into the store's
  queue, which is the only sender. A record that cannot be moved stays, is
  counted on the library banner, and leaves only when the user discards it.
  This bridge stays for good, so a build of any age can update without losing
  queued work.
- .ica files and library backups.

## Considered options

- **A CRDT.** The server already keeps the latest value of each field of each
  item, which is what a CRDT gives for a canvas of separate objects. An
  offline edit that collides with a teammate's waits for the user by design;
  a CRDT would resolve it in silence. The server reads rows field by field
  for access, validation and image references, which an opaque document
  hides. It would also mean converting every production library while every
  shipped build still speaks the current protocol.
- **One in-memory page model over both storage systems.** Gives the open page
  one owner but leaves the 141 branch points and both copies in place.
- **Hive for the rows.** The first choice, since Hive shipped everywhere. A
  study of `hive_ce` 2.19.3 ([#643](https://github.com/SunkenInTime/icarus/pull/643))
  found none of the needed guarantees: desktop writes never synced, compaction
  renaming an unsynced file over the box, web writes reported done before
  IndexedDB committed, recovery truncating every frame after a damaged one,
  and multi-key writes not atomic. The store saves an edit as one commit
  across areas, so the last one decides it.
- **SQLite on desktop, IndexedDB on web (chosen).** Each keeps the whole
  library in one table or object store keyed by area and key, so one database
  transaction holds every change an edit makes. SQLite runs in WAL mode with
  `synchronous = FULL`; IndexedDB uses `durability: 'strict'`. Single
  ownership comes from SQLite's exclusive lock and a Web Lock per origin.
- **SQLite on the web through WebAssembly.** One engine everywhere, but a
  750 KB `sqlite3.wasm` download and a file system emulated over IndexedDB or
  OPFS, which brings the durability question back one layer down. IndexedDB
  used directly already has one transaction per commit, a `complete` event
  and strict durability.
- **A storage format of our own.** Nothing measured needs one.

## Fault findings

- On a test SQLite file system that loses unsynced writes, tears them in
  512-byte pieces and drops directory changes, a crash at every step of every
  op type left the rows from before the edit or after it, and no saved edit
  was lost. Turning `synchronous` down to `NORMAL` lost 48 saved edits in the
  same tests, which shows the tests can see the difference. A writer killed
  at 24 random points lost nothing. Power loss on a real drive is not tested.
- Firefox can keep part of a transaction that aborted on quota
  ([bug 2080749](https://bugzilla.mozilla.org/show_bug.cgi?id=2080749),
  5 runs of 5). The web engine therefore checks reported room before each
  commit, treats a quota abort as a save in doubt rather than a refusal, and
  records each commit's full change list in one put before applying it, so
  the next lease can finish or confirm it.
- The tests found and we fixed: a commit that failed after its WAL frames
  were written coming back on the next open; SQLite's `quick_check` letting a
  damaged file open with strategies missing; two processes creating a
  library at once renaming an empty file into place (creation now happens in
  place inside one transaction).
- Costs on release builds (700 strategies, 60 MiB; Ryzen 7 5700U, NVMe): a
  saved move is 2 to 6 ms p50 on SQLite and about 4 ms on IndexedDB in
  Chrome; a cold read of a 300-item page is 170 to 245 ms on every engine,
  dominated by decoding rather than storage. SQLite adds about 1.8 MB to the
  desktop bundle; the web engine adds 6 KB of JavaScript. macOS
  (`fullfsync`) was not measured.

## Consequences

A library records two format numbers: the engine's layout (SQLite
`user_version`, IndexedDB database version) and the store's row layout (the
`format` row in the `library` area, written with the first save). A build
that finds a higher number than it knows refuses to open the library and
writes nothing. The package README gives the rule for when each number
changes and what the app may say in each library state.
