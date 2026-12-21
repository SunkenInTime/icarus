# Driver runs

A driver build is the desktop or web app with `lib/dev/drive/drive.dart`
compiled in. It plays a JSON script from `scripts/` the way a user would and
writes a log ending in `SUMMARY ... CLEAN` or `SUMMARY ... PROBLEMS`. Each
launcher's `--help` or script header lists its options; the steps live under
`lib/dev/drive/steps/`.

A run passes only when every instance wrote `SUMMARY ... CLEAN` and quit
before the timeout. A non-zero `unjudged=n` does not fail a run, but those n
pages were never compared with the server; a script that needs them compared
opens them before the end. `REPORT` lines are the app's own logged errors.
They don't fail a run, but an uncaught error, such as one that ends the
store's sender, shows there and nowhere else.

Final checks happen on Windows (`build.ps1`, `run.ps1`). Linux (`linux.dart`)
and headless Chrome (`web.dart`, Linux only) are for fast iteration. Driver
and web runs sign in to a Convex preview made with `preview.ps1` on the PC,
never the dev deployment. Pass its URL as `-Convex` to `build.ps1` and
`--convex` to `linux.dart build`; without it both build against dev.
`web.dart` refuses dev and production outright.

## Where taps lie

`tapText`, `tapKey` and `tapIcon` tap a match only if a person pressing its
middle would reach that match's own handler. The rule is wrong in these cases:

- **Refused, though a person could click it:** a label drawn on top of a
  sibling `InkWell` that is not its ancestor. Tap the `InkWell` with `tapKey`.
- **Tapped, though a person can't see it:** a control at `Opacity(0)` still
  takes the press. Check the screen with a `shot` before relying on it.
- **Not seen as a handler:** a widget that takes presses in its own render
  object, such as a Material `Slider`, so a label it covers can be accepted.
- `tapWords` and `dragWords` only check that the point is inside the window
  ([#770](https://github.com/SunkenInTime/icarus/issues/770)).

Stillness (`waitStill`) knows nothing of work that draws no frames: a store
write, an import, the clipboard, a timer. Wait for the result on screen
instead (`waitText`), and use a fixed `wait` only where time is what the
script exercises.

## Linux caveats

- Growing the window to 2400x1350 (`spawn-barriers-all-maps`) crashes the
  Linux app with SIGSEGV. Up to 1600x900 works.
- A script that closes the window (`closeWindow`) crashes in the Linux
  engine's teardown about half the time, after the save has finished. On
  Linux such a script proves what was saved, not a clean exit; judge the exit
  on Windows, and read the reopening run's log for what was saved.
- The app draws system cursors instead of its custom ones, because the
  vendored `custom_mouse_cursor` has no Linux code. Shots don't include the
  cursor.
- The `clipboard` step and scripts that use it are Windows only. MP4 export
  needs `ffmpeg` on PATH.

## Recovery after a kill

With Autosave off a local strategy's unsaved changes live in a draft, and a
draft a kill leaves behind is offered for recovery when the strategy next
opens. The acceptance set cannot kill a run, so this is three runs by hand:

- `linux.dart run --script scripts/recover-unsaved-1-killed-local.json
  --kill-after-seconds 60 --out A` makes a strategy, saves one agent, turns
  Autosave off, adds a second agent and is killed.
- `linux.dart run --script scripts/recover-unsaved-2-recover-local.json
  --hive-store A/store-main --out B` opens it, expects the question with only
  the saved agent on the canvas, keeps the changes, and saves.
- The same with `recover-unsaved-2-discard-local.json` and `--out C` does not
  keep them, and with `recover-unsaved-2-cancel-local.json` and `--out D`
  cancels, opens the strategy again, and expects to be asked again.

## Ids made one of a kind

A strategy the old editor made keeps an item's id on a copied page, and the
store editor renames the later holders when it opens one. Three runs by hand,
while the old editor is still in the code (`ICARUS_LOCAL_OPS=0` runs it in a
driver build):

- `scripts/ids-once-1-old-editor-local.json` with `ICARUS_LOCAL_OPS=0`,
  `--out A`: an agent and a smoke, Add page, the agent moved on page 2, saved.
- `scripts/ids-once-2-store-editor-local.json` with `ICARUS_LOCAL_OPS` unset
  and `--hive-store A/store-main --out B`: both pages show both items, the
  agent on page 2 is moved again, and each page keeps its own place for it.
- `scripts/ids-once-3-reopened-local.json`, also unset, with `--hive-store
  B/store-main`: the same after a restart.

The `ITEM` lines give the places; page 1's must not change from run to run.

## Network cuts

`web.dart --cut-network` and `linux-cut-network.sh` drop one run's traffic
with an nftables table matched on that run's cgroup
(`icarus_web_cut_<runner pid>` for web, `icarus_cut_network_<script pid>` for
the script). A table left behind keeps dropping traffic on this machine. After
any run that stopped badly, check `sudo nft list tables` shows no
`icarus_web_cut_` or `icarus_cut_network_` table, and remove one with
`sudo nft delete table inet <name>`.

## Previews

A new preview from `preview.ps1` also runs the asset-reference backfill
(`maintenance:backfillAssetReferences`), which finishes at once on its empty
tables, so it reclaims pictures the way production does. Running the script
again on an existing preview redeploys it but does not backfill it.

## Speed checks on Windows

Timings count only from the PC, on release builds, before and after in one
session; on Linux the build draws in software, so only counts are evidence
there.

- Build both sides with `build.ps1` and run every run through `run.ps1`.
- Alternate in ABBA order: before then after in odd rounds, after then before
  in even rounds. Five rounds for local scripts, four for signed-in pairs,
  with the cloud side signed in to a preview made from the same commit.
- Run `library-timings.ps1 -Rounds 5` separately.
- Read `OPENFRAME summary`, `SAVETIME`, `CLOUDOPEN summary`,
  `CLOUDSWITCH summary`, `FIRSTFRAME` and `MEMORY`. Judge each row by the
  median of the runs' medians and the worst of their worsts.
- A key-pressing run resets Windows' idle time; check the PC stays quiet
  before and during a timing job.

## A release build's exit

`release-close.ps1` starts a plain release build as a separate instance and
closes it the way its X does, then fails on a non-zero exit or a crash event.
CI's Windows build job runs it. It is the regression check for
[#865](https://github.com/SunkenInTime/icarus/issues/865)
(`packages/flutter_inappwebview_windows/ICARUS.md`).
