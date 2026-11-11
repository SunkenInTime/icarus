# Filming Icarus

This films the real desktop app for the launch video. A script moves the mouse and presses keys the way a person would; the app draws every frame on a clock the film steps itself; every frame is saved. The footage is 4K at 60 frames a second with no dropped frames, and it has no cursor in it: where the mouse was and what it pressed is written beside the video for each frame, so the cursor is drawn afterwards.

It runs on the t3os box, on a hidden display. Nothing appears on anyone's screen.

## Run a script

```sh
cd /home/dara/Code/icarus-film
tool/film/shoot.sh <out> <script.json> [--account <email>] [--companion <script.json>] [--companion-account <email>] [--timeout <seconds>]
```

- `<out>` must be a new or empty folder. It gets `main.log`, the app's own library and sign-in for this run, and whatever the script writes to `{out}`.
- `--account` signs in when the script has a `{"signIn": true}` step. Use an email from `~/.agents/secrets/icarus/test-accounts.md`. Never print, copy or write down a password from that file; `shoot.sh` reads it for you. The build talks to the development server, which holds only test data.
- `--companion` runs a second copy of the app at the same time, as a second device or (with `--companion-account`) a teammate. The two wait for each other with `{"signal": name}` and `{"waitSignal": name}`.
- The last lines printed say whether the script finished (`SUMMARY ... CLEAN` or `PROBLEMS`) and how long each filmed frame took.

The build is at `build/linux/x64/release/bundle/icarus`. `tool/film/build.sh` rebuilds it (about two minutes).

## Write a script

A script is a JSON list of steps, one object each. Two files list every step:

- `lib/dev/drive/film.dart` (top): filming and the travelling mouse. `film`, `filmStop`, `hold`, `cue`, `move`, `moveText`, `moveKey`, `click`, `clickText`, `clickKey`, `clickIcon`, `pull`.
- `lib/dev/drive/drive.dart` (top): everything else. Waiting, keys, creating strategies, placing things without the mouse (`addAgent`, `addAbility`, `addSmoke`, `addLineup`...), sign-in, share links, replays, screenshots (`shot`), and `texts` (logs every text on screen, useful for finding what to click).

`tool/drive/scripts/` has sixty working scripts to copy from.

The shape of a filming script:

```json
[
  {"wait": 6},
  {"resize": [1920, 1080]},
  {"newLocal": "ascent", "name": "A Execute"},
  {"wait": 4},
  {"tapText": "A Execute"},
  {"wait": 3},
  {"tapText": "A Execute", "optional": true},
  {"wait": 6},
  {"move": [1400, 640]},
  {"film": "{out}/place-agents", "fps": 60, "scale": 2},
  {"hold": 0.4},
  {"pull": [[1620, 365], [1130, 500]]},
  {"hold": 0.5},
  {"filmStop": 1},
  {"exit": 1}
]
```

Things that will save you time:

- **Positions are window points**, with the window at 1920 by 1080. Find them by taking a `shot` first and reading the PNG. `scale: 2` makes the video 3840 by 2160.
- **Set up off camera, film on camera.** Before `film`, use the fast steps (`wait`, `tapText`, `addAgent`...). Between `film` and `filmStop`, use only the filming steps and `key`/`keyCombo`, so the mouse travels smoothly and pauses are counted in film time. `wait` inside a film is wall-clock time and makes the clip an unpredictable length; use `hold`.
- **Opening a strategy from the library takes two taps** (the first selects the card). The example above does that.
- **Put the mouse somewhere with `move` before `film`**, or the first frames have no mouse.
- **Dragging from the sidebar onto the map is `pull`.** A click is `click`.
- **Timers.** Animations follow the film's clock exactly. Something the app delays with an ordinary timer (a tooltip, a debounce) runs on the wall clock, which is about six times faster than the film, so it looks quicker on film than in life.
- **Speed.** About a tenth of a second per filmed frame: a ten-second clip takes about a minute.
- **A step that fails** is logged as `FAIL` with the reason; the script carries on. Read `main.log`.
- **The canvas turning grey** means a Flutter error; `main.log` has it as `FLUTTER-ERROR`.
- Stop a stuck app with `kill <pid>`. Never `pkill -f <pattern>`: it matches your own shell and kills it.
- Don't change files under `lib/` or rebuild while other people are filming: everyone shares one build. If the rig itself is wrong, write down what happened and work around it.

## Look at what you filmed

```sh
python3 tool/film/cursor.py <clip>.mp4 <clip>.json <clip>-preview.mp4 --height 1080
ffmpeg -y -loglevel error -i <clip>-preview.mp4 -vf "select='not(mod(n,60))',scale=960:-1,tile=4x3" -frames:v 1 <clip>-sheet.png
```

The first draws a placeholder cursor and click rings over the clip from its mouse log. The second makes a contact sheet (one frame a second) you can read as an image. Always look at the sheet: a script that ran clean can still have filmed the wrong thing.

## Replays

Seven real match replays are in `/home/dara/Code/icarus-launch-research/replays/`: Bind, Lotus (two), Abyss, Corrode, Summit and Split. Open one with `{"tapText": "Replays"}` then `{"openReplay": "<path>"}`.
