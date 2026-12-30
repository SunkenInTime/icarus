# Driver runs

## Seeing your change while you work (Linux)

`tool/drive/app` keeps Icarus open and signed in, with a filled library, against
a throwaway server on this machine. It needs no account or password. Run
`npm ci` once in a new checkout. The first `up` can take a few minutes to build.

### A small change, from start to evidence

The task: taller rows in the "Move to folder" menu. The order is what saves
time: use it, take pictures, **then** edit, then replay.

    tool/drive/app up
    tool/drive/app inspect

`inspect` prints what is on screen by name, ready to paste. Now use what you are
about to change, as a player would, with a `look` where the change will show. End
on something that proves it worked:

    tool/drive/app do rtap 'row:A split' then hover 'menu::Move to folder' then look menu
    tool/drive/app do tap submenu::Executes then wait shows 'Moved to Executes'
    tool/drive/app do tap row:Executes then wait shows 'row:A split' then look moved

Every step prints what changed, so the names for the next one are already there.
`look` prints the picture's path. These are the before pictures.

Edit `_rowHeight` in `lib/widgets/move_to_folder.dart`. Then:

    tool/drive/app replay

    CLEAN, but no strategy was compared with the server: none was opened
      8 of 8 steps from a new account, no set-up steps, no jumps
    pictures for the pull request:
      changed    menu: .../before-after.png
      unchanged  moved
      paste      .../evidence.md

It does every step again on your new code, from a fresh start, and then checks
what a script checks. So its pictures are the after pictures, and CLEAN is the
proof. When the change touches a strategy, open it in one of the steps: the line
then ends `equal to the server's copy: 'Full board'`.

Each look that changed is put next to its before picture, cropped to the change,
all in one picture as long as that stays readable. Open it and look at it. A line
below names a message or tooltip that only one side has: decide whether that is
your edit. `evidence.md` has it all as Markdown, with paths on this machine.
Nothing is uploaded, because that publishes it. `replay --film` also makes a short
film of the steps, for a change that moves.

**The next task** needs no reset. After a replay the app opens again behind you,
with a new library and nothing recorded. As long as you do nothing there,
`replay` plays the last recording again, and says so. Once you take a step, even
one more `look`, it plays only what you took since.

When your files are back at main's code before you have done anything there, the
app starts again with them by itself, and the next command says so: so go to the
new branch first, then `look`. The replay prints how to see the library as it left
it. Finish with `tool/drive/app down`.

**To explore,** or when the old code can't do the steps yet, load your edits into
the open app. The screen stays as it is, and a look takes a second:

    tool/drive/app reload
    tool/drive/app do look try

Replay repeats those steps too. When you have wandered, go back to the library,
`record`, and do only the steps you want proven. Before pictures need a new
library as well: when you have already done something else in this one, start
over with `up --fresh`, before you edit.

### Commands

| | |
|---|---|
| `up` | Open it. `--fresh` starts over with a new copy of the library. |
| `inspect` | What is on screen. `inspect menu` for one part. |
| `do STEP then STEP` | `tap`, `rtap`, `dtap`, `hover`, `drag A to B`, `scroll`, `type`, `key`, `wait`, `look`. Stops at the first failure. |
| `look NAME` | A picture. Take one before you edit. |
| `reload` | Load your edits, to explore. `--restart` when it says some of them aren't running. |
| `replay` | Every step in the recording on your code, from a fresh start: the proof, and before and after pictures. `--film` films it. `status` says how many steps there are and since when. |
| `record` | Forget the steps so far, and record from here. |
| `status`, `down` | How it is, and close it. |

`--help` has the details. It exits 0 only when everything worked.

### Good to know

- **A replay starts signed in,** with the welcome tour done, as a returning
  player does. It goes through both when your edit touches a file that decides
  how the app starts or stores things, or that reads who is signed in. If
  something else you changed can matter there, add `--full-start`. The result
  and `evidence.md` say which start it was. They also name any message the app
  showed while it opened: no picture has it, because the first one waits for it
  to go.
- **Believe the warnings.** A picture named `OLD-CODE` or `DOUBTFUL` may not
  show all of your edit. After a reload, what had already run hasn't run again:
  a provider's `build`, `initState`, the first value of a global, or a helper
  those called. Neither does a function an open dialog is using: close it and
  open it again. The check reads the source by its names and indents, so it
  can't find everything, such as an import switched to another file or an edited
  translation already copied: **only a restart or a replay is proof.** After a
  plugin or native change, `reload` asks for a new build. For final proof of a
  plugin change, delete `build/linux/x64/debug` first or use a new checkout,
  because a build on top of an earlier one can keep the old plugin.
- **The mouse travels, so a menu can close on the way,** as it would for a
  player. When a control is gone on arrival, try `--straight` or `--via X,Y`.
  If no path works, a player can't reach it either: that is a bug. `--jump`
  skips the way, so use it to set up, never as proof.
- **A control without a name** is listed as `at:X,Y`. Give it a `ValueKey` in
  the app, written out in full, and use `key:...`. A key with an id in it isn't
  offered, because it changes with every clean run.
- **Synced and still don't mean done.** Moving a strategy to a folder never
  enters the queues that sync watches. Wait for what the player would see, in
  the same `do` as the step that causes it: a message is gone after 3 seconds.
- **`wait gone` means out of sight,** so something scrolled or moved away is
  gone too. To prove a delete, keep its place on screen. Text under a panel
  with a gradient or a picture behind it still counts as shown.
- **Use the screen for what you are proving.** `do` also takes any script step
  as JSON, such as `'{"addAgent":"mine","agent":"jett","at":[400,400]}'`. Steps
  like that skip the screen, so `replay` counts them as set-up.
- **Someone has to look at the pictures.** CLEAN means nothing the driver
  checks went wrong. A label cut off to three pixels is CLEAN too.
- **It proves nothing about a short animation.** This is a debug build, and it
  can jump over one: the editor's 150 ms fade is drawn in a single frame here,
  so neither a picture nor a film shows what happens in it. Look at such a change
  in a release build.
- **The library looks used:** twelve folders, some inside another, two dozen
  strategies on eight maps, names that don't fit, and "Every round of the final"
  with 14 pages. Menus and lists that have to scroll or open the other way do so
  here. For an empty library, sign in as someone new: `up --as NAME`.

It has no live presence and one app at a time. For two people at once, web,
or a final check on Windows, use the runs below.

### A script

    node tool/drive/local.mjs run [SCRIPT]

plays a script on the same server, in seconds once the app is up. Without
SCRIPT it signs in, opens a strategy and takes a shot of each. It doesn't run
while a live session is open. Commit a script only when `acceptance.json` will
run it nightly.

It is the better choice when you already have one and need no before pictures: a
single pass through the editor takes it about a second less than a replay, which
moves the mouse for real. For anything else the live session is quicker, most of
all for a second look or the next task.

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
