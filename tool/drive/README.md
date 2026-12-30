# Driver runs

## Seeing your change while you work (Linux)

    node tool/drive/local.mjs run [SCRIPT]

This opens Icarus signed in, with a filled cloud library, against a throwaway
server on this machine. No account, password or preview is involved. The first
run in a checkout builds the app. After that the app stays open, and a run
loads your edits, `convex/` included, in seconds. `--help` has the rest.

- **To explore, keep the app where you are.** `tool/drive/app up` opens it
  signed in. `inspect` prints what is on screen by name, and `do` uses those
  names and prints what changed, in about a second a step:

      tool/drive/app do rtap 'row:A split' then hover 'menu::Move to folder' then look menu

  `--help` has every step. It never runs the closing checks, so a script is
  still the final proof.
- **`tool/drive/app reload` loads your edits and keeps the screen.** What has
  already run doesn't run again: a provider's `build`, `initState`, the first
  value of a global, or a helper those called. Neither does a function an open
  dialog is using: close it and open it again. The output and the shot's name
  say so until `reload --restart`. The check reads the source by its names and
  indents, so it can't find everything: **only a restart or a script is proof.**
  It doesn't notice, for example, an import switched to another file, an edited
  translation that something already copied, or old values kept by a package. After a plugin or native change it
  asks for a new build. For final proof of a plugin change, delete
  `build/linux/x64/debug` first or use a new checkout, because a build on top of
  an earlier one can keep the old plugin.
- **The mouse travels, so a menu can close on the way,** as it would for a
  player. When a control is gone on arrival, try `--straight` or `--via X,Y`.
  If no path works, a player can't reach it either: that is a bug. `--jump`
  skips the way, so use it to set up, never as proof.
- **When a control has no name,** `inspect` shows it as `at:X,Y`. Give it a
  `ValueKey` in the app, written out in full, `reload`, and use `key:...`. A
  key with an id in it isn't offered, because it changes with every clean run.
- **Synced and still don't mean done.** Moving a strategy to a folder never
  enters the queues that sync watches. Wait for what the player would see:
  `tap submenu::Executes then wait shows 'Moved to Executes'`, in one `do`,
  because the message is gone after 3 seconds.
- **`wait gone` means out of sight,** so something scrolled or moved away is
  gone too. To prove a delete, keep its place on screen. Text under a panel
  with a gradient or a picture behind it still counts as shown.
- **Look with a throwaway script.** Copy `scripts/signed-in.json` to `/tmp`,
  add the few steps that reach your change, and take a `shot` before and after
  the action. Commit a script only when `acceptance.json` will run it nightly.
- **Go the way a user goes:** `tapText`, `tapKey`, `dragAgent`, `key`. Steps
  that write to a provider or the store, such as `addAgent` and `storeAdd`, are
  for setting the scene, not for the change you are proving.
- **Look at the shot.** CLEAN means nothing the driver checks went wrong, not
  that the screen looks right.
- When a run surprises you, ask `status` first, then read the log it names.

It has no live presence and one app at a time. For two people at once, web,
or a final check on Windows, use the runs below.

## Every other run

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

- A script that closes the window (`closeWindow`) crashes in the Linux
  engine's teardown about half the time, after the save has finished. On
  Linux such a script proves what was saved, not a clean exit; judge the exit
  on Windows, and read the reopening run's log for what was saved.
- Shots don't include the cursor.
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
