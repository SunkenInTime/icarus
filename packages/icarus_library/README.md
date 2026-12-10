# icarus_library

The library's rows, the ops that change them, what an op does to them, and the
store that keeps them on the device. Pure Dart: no Flutter, no Riverpod,
nothing from the app's `lib/`. The decision behind it is
[ADR 0009](../../docs/adr/0009-one-store-for-the-library.md); the words (Row,
Element, Store, Base, Op, Pending op) are those in [CONTEXT.md](../../CONTEXT.md).
The types are the specification; this file holds what the types can't say.

## Where it differs from the server on purpose

- An op aimed at a row this build cannot read is refused here. The server
  accepts it, since it reads every kind.
- `copyContentFromPagePublicId` is read because shipped builds queued ops with
  it, but the store never writes it. Rows copied for such an op get ids
  derived from the op where the server picks random ones: same content,
  different ids.
- This package sees one strategy, so ids colliding with another strategy's
  rows can't be seen, and `strategy.patch` doesn't check map names.
- A page copy over the server's copy budget is applied here.
- Pages sharing a place are ordered by `publicId` in Dart string order; the
  server's `localeCompare` can order punctuation differently.
- Undoing the first settings edit on a page with none writes explicit defaults,
  because `pageContent.patch` requires settings. Undoing an edit that set
  `isAutoNamed` on an old page writes `false`. The page looks as it did.
- Undoing a lineup merge puts removed items back last, since the server's
  merge appends; the undo value keeps each item's place so a later fix needs
  no change here.
- Undoing an edit that first set `mapDoor`, `isZone` or a picture id is
  `UndoBlocked(CannotClear)`: those fields are never cleared.
- A whole double of 2^53 or more measures as Dart writes it, not as
  JavaScript does. Both read back as the same double.

## Do not rebuild the snapshot diff

An earlier save path turned two snapshots of the editor's strategy into ops
([#680](https://github.com/SunkenInTime/icarus/pull/680)). Three rounds of
review found failures with one cause: a snapshot does not say what the user
did. The editor's model and the rows disagree on identity (ids per page
against per strategy), on order (one lineup list against lineup groups) and on
what exists (the editor has no trash, tombstones, or fields a newer build
wrote). Each round recovered a little more intent and the next found what
couldn't be. Ops come from the edit itself, where the intent is known.

## Engines

SQLite on desktop, IndexedDB on the web, both held to `engineContract`.

- **`sqlite3` stays below 3.6.0**: later versions need a `hooks` package newer
  than the pinned Flutter allows.
- **`PRAGMA integrity_check` runs on every open**, not `quick_check`. The
  quicker check let a library with flipped bits open with 8 of 41 strategies
  missing and no error; `integrity_check` also compares each index with its
  table.
- **Power loss is tested only on a model.** `test/sqlite/fault_disk.dart` loses
  unsynced writes, tears them in 512-byte pieces and drops directory changes.
  It cannot show a drive that reports a sync it didn't do, a tear inside one
  piece, or real file-system metadata ordering. A killed process is not a power
  cut. No real power was ever cut.
- **IndexedDB durability is what the browser says, not what it does.** Every
  transaction asks for `durability: 'strict'`, and the engine refuses a
  browser that doesn't report it back. Firefox 126-128 report `strict` without
  acting on it; Safari ignores a failed checkpoint after a strict commit. None
  of this was checked by cutting power, so the engine promises only that the
  browser said `complete` for a strict transaction.
- **Firefox can keep part of a transaction that aborted for room**
  ([bug 2080749](https://bugzilla.mozilla.org/show_bug.cgi?id=2080749), 5 runs
  of 5). The engine therefore checks `navigator.storage.estimate()` before each
  commit, treats a quota abort as a save in doubt, and records each commit's
  full change list in one put first so the next lease can complete or confirm
  it.
- **The browser can take the library away**: a private window ending, eviction
  under storage pressure, or a user clearing site data. The next open finds no
  database and can't tell that from a first visit. The engine does not ask for
  persistent storage.

## What the app may say

Every failure has a type the app switches over; none needs a message parsed.
Each sentence claims only what is certain in every way the state can arise.
The app always knows which step failed: open (`StoreNotOpened`), refused save
(`NotSaved`, nothing stored), save in doubt (`SaveInDoubt`, the store stops
and the next lease settles it whole or not at all), or read (`NotRead`).

| State | Certain | Only possible | Must not say |
| --- | --- | --- | --- |
| `StorageCreated` where a library was expected | there were no rows when Icarus opened it | that a library was deleted, evicted, cleared, or never saved to | that the user's library was lost |
| `NoRoomForCommit` | the save was not stored | that the browser had room after all | that storage is full |
| `OutOfRoom` | the device or browser said it had no room | whether the step completed (its result says) | more than the step's result |
| `AbortedForQuota` | the browser aborted the save; next open has it whole or not at all | which of the two | that it was or wasn't saved |
| `NewerFormat` | the library's format number is higher than this build knows | | that it is damaged |
| `DamagedLibrary` | the engine met something it couldn't read | how much is affected | that the whole library is unreadable |
| `LibraryFileGone` | a file named like SQLite's log or journal sits beside a missing or empty library | that it holds changes | that the library is gone; never start a new one there |
| `NoAnswer` | one call missed its time limit | that it completed later | that it failed |
| `HeldByAnotherWriter` | another window or tab held it during the attempt | that it still does | |
| `KeyTooLong`, `NameNotAllowed`, `WouldNotReadBack` | a bug in Icarus, not a library state | | anything about the user's library |

Example wording: "This browser has no copy of your library, so Icarus is
loading it from the server. Changes that had not reached the server are not in
it." / "Storage ran out while saving, so this change may not have been saved."

## Protocol margins

- **29 days against 30.** The server remembers each op id's answer for 30
  days. The queue resends only until 29 days after an op's first send
  (`resendWindow`), and an entry with a revision check written more than 29
  days ago needs the user, because a purged tombstone can come back at
  revision 1.
- **20 s against 30.** An op goes live (unchecked) only if its basis is at
  most 20 s old at claim (`liveFor`); the server refuses unchecked batches
  more than 30 s past their basis. The 10 s covers the server reading its clock
  at mutation start and the call's own trip.
- **Page deletes until [#670](https://github.com/SunkenInTime/icarus/issues/670).**
  The server guards a page delete only by the strategy's revision. So a delete
  of a page the user has seen waits for a fresh page list and page result
  received after this device's last answered op touching that page, and asks
  the user if the page differs from what they saw. That wait goes away with
  #670.
