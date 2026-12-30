import fs from "node:fs";
import path from "node:path";
import { makeFilm, notProven, onlyLooked, present } from "./pictures.mjs";
import { breaks } from "./live_session.mjs";
import { ask, down, repo, sessions, start } from "./local.mjs";

const usage = `
Keeps Icarus open and signed in, against a throwaway server on this machine
(Linux only), and takes one step at a time.

  tool/drive/app up [--fresh] [--full-start] [--as NAME] [--size WxH]
  tool/drive/app inspect [SCOPE] [--text] [--json]
  tool/drive/app do STEP [then STEP ...]
  tool/drive/app look [LABEL]
  tool/drive/app reload [--restart]
  tool/drive/app record
  tool/drive/app replay [FILE] [--film] [--full-start]
  tool/drive/app status [--all]
  tool/drive/app down

up      Opens the session, or says how the open one is. One per checkout.
        --fresh starts it over with a new account that has a copy of the
        starting library. The first start of a session goes through the welcome
        tour and the sign-in. Later ones begin as a player who has done both,
        with nothing else on the device, unless --full-start asks for it or
        your edit touches startup, sign-in, the tour or stored formats.
inspect What is on screen, by the names do takes, already quoted. SCOPE shows
        only what is in menu, submenu, dialog or a row.
do      Takes steps in order and stops at the first that fails or breaks
        something, and prints what changed. An error the app had since the last
        command is shown first, and exits 1 too: the steps ran in an app that
        was already wrong. A STEP is one of:
          tap NAME | rtap NAME | dtap NAME | hover NAME
          drag NAME to NAME | drag NAME by X,Y | scroll NAME DY
          type TEXT | key COMBO (ctrl+z, escape, enter)
          wait shows NAME | wait gone NAME | wait still | wait synced
          wait editor | look [LABEL]
          a driver step in JSON, from the tables in lib/dev/drive/steps/
        The mouse travels to NAME, sideways first, and what it crosses can
        react. --straight and --via X,Y take another way, --touch taps with
        a finger, and --jump skips the way: for setting up only.
        wait takes --for SECONDS, 10 without it. A toast is gone after 3
        seconds: wait for it in the same call as what caused it.
look    Takes a shot and prints its path. Take one before you edit: replay
        takes it again on your code. Its name says OLD-CODE when you
        have edited files the app hasn't loaded, and DOUBTFUL when a reload
        left some of your edit not running.
reload  Loads your edits and keeps the screen as it is. What already ran, such
        as a provider's build or initState, doesn't run again: the output and
        every later result say so until a restart. --restart starts the app
        over, signed in, with the same device and server. Changes in convex/
        are deployed to the local server first.
record  Forgets the steps so far and starts a new recording here. Recording
        is always on; up --fresh and reload --restart start a new one too.
        Every other step you take is in it, also those before a plain reload.
replay  Plays the recording from a fresh start, with the checks a script ends
        with. This is the final proof. FILE is a recording, plain JSON to read
        and edit; without it, what this session recorded, or the last replay's
        again when nothing was done since.
        A step that fails or is skipped is never CLEAN.
        A look taken on main's code before you edited is put next to the same
        look now, all in one picture if it stays readable, and evidence.md
        holds it for the pull request. It says
        NO BEFORE, and why, when the earlier picture isn't of main's code, or
        of another state: the recording must begin with up or up --fresh.
        Before a look, it waits up to 4 seconds for messages and tooltips to be
        as they were, and names those that still aren't.
        Afterwards the app opens again with a new library and nothing recorded.
        --film adds a film of the steps, about a second slower. Nothing is
        uploaded.
status  How the session is, even while a command runs. --all: every session
        on this machine.
down    Closes it. Shots, logs and recordings stay in build/drive-local/runs.

Exits 0 when it worked; 1 when a step failed, or worked and broke something; 2
for a command it doesn't know; 3 when there is no usable session, or its app
stopped answering; 4 when another command is running here.
`;

const [worked, failed, unknown, unusable, taken] = [0, 1, 2, 3, 4];
const say = (line) => console.log(line);

class Refused extends Error {
  constructor(code, message, next) {
    super(message);
    Object.assign(this, { code, next });
  }
}

export async function main([command = "--help", ...args]) {
  const commands = { up, inspect, do: act, look: (words) => act(["look", ...words]), reload, record, replay, status, down: close };
  try {
    if (command === "--help" || command === "-h") say(usage);
    else if (commands[command] === undefined) throw new Refused(unknown, `no command called ${command}`, "tool/drive/app --help");
    else process.exitCode = await commands[command](args);
  } catch (error) {
    say(`FAILED  ${error.message}`);
    if (error.next) say(`next: ${error.next}`);
    process.exitCode = error.code >= 0 ? error.code : error.status === 409 ? taken : error.status === 423 ? unusable : failed;
  }
}

async function up(args) {
  const asked = {};
  if (args.includes("--fresh")) asked.fresh = true;
  if (args.includes("--full-start")) asked.fresh = asked.full = true;
  args = args.filter((word) => !["--fresh", "--full-start"].includes(word));
  for (let i = 0; i < args.length; i += 2) {
    const size = /^(\d+)x(\d+)$/.exec(args[i + 1] ?? "");
    if (args[i] === "--as" && args[i + 1]) asked.account = args[i + 1];
    else if (args[i] === "--size" && size) asked.size = [Number(size[1]), Number(size[2])];
    else throw new Refused(unknown, `up doesn't take ${args.slice(i, i + 2).join(" ")}`, "tool/drive/app --help");
  }
  const now = await starting("up", asked, "still starting");
  if (now.crash) return crashed(now.crash);
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  if (now.native) say(now.native);
  say(`up  signed in as ${now.account}  ${now.size.join("x")}${now.code.state === "current" ? `  ${codeFound(now.code)}` : ""}`);
  if (asked.fresh) say(`    ${startOf(now)}`);
  if (now.notice) say(`note: ${now.notice}`);
  if (now.left) say(`note: this is a new library, because the last session had ended. What was done there is in the old one: tool/drive/app up --as ${now.left}`);
  if (now.code.state !== "current") tellCode(now.code);
  tellErrors(now);
  return worked;
}

/// How the app started, since only one way covers the tour and the sign-in.
const startOf = ({ start: { signedIn, why } }) =>
  signedIn ? "started signed in, without the welcome tour; --full-start goes through both" : `started with the welcome tour and the sign-in: ${why}`;

/// Asks for something that starts the app, and the daemon first when there is
/// none.
async function starting(what, asked, still) {
  if ((await ask("status")) === null) {
    await room();
    await start();
  }
  const begun = Date.now();
  const told = setInterval(() => say(`${still}, ${Math.round((Date.now() - begun) / 1000)} s`), 15_000);
  const now = await asking(what, asked).finally(() => clearInterval(told));
  if (now === null) throw new Refused(unusable, "it went down while starting", "tool/drive/app up");
  return now;
}

/// Asks for something, and says why when it has to wait for the app.
async function asking(what, body) {
  const late = setTimeout(async () => {
    const now = await ask("status").catch(() => null);
    if (now?.live?.reopening) say("waiting: the app is opening again after the replay");
  }, 700);
  return ask(what, body).finally(() => clearTimeout(late));
}

async function record() {
  const now = await asking("record", { said: "record" });
  if (now === null) throw new Refused(unusable, "no session is up in this checkout", "tool/drive/app up");
  if (now.refused) throw new Refused(failed, now.refused, now.next);
  if (now.crash) return crashed(now.crash);
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  if (now.notice) say(`note: ${now.notice}`);
  say("a new recording starts here");
  return worked;
}

async function replay(args) {
  const filmed = args.includes("--film");
  const full = args.includes("--full-start");
  args = args.filter((word) => !["--film", "--full-start"].includes(word));
  if (args.length > 1 || args[0]?.startsWith("--")) throw new Refused(unknown, `replay takes one FILE, not ${args.join(" ")}`, "tool/drive/app --help");
  const now = await starting("replay", { file: args[0] && path.resolve(args[0]), filmed, full, said: "replay" }, "still playing");
  if (now.refused) throw new Refused(failed, now.refused, now.next);
  if (now.crash && now.wrong === undefined) return crashed(now.crash);
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  const { clean, compared = [], unjudged, played, steps, seen, wrong, leftOut } = now;
  const verdicts = compared.filter(({ pages }) => pages !== null);
  const none = compared.length === 0 ? ": none was opened" : "";
  if (!clean) say("PROBLEMS");
  else if (verdicts.length === 0) say(`CLEAN, but no strategy was compared with the server${none}`);
  else say(`CLEAN, and equal to the server's copy: ${verdicts.map(({ name, left }) => `${quoted(name)}${left ? ` (${left})` : ""}`).join(", ")}`);
  if (clean) say(`  ${notProven}`);
  if (now.why) say(`  ${now.why}: ${now.recording}`);
  for (const words of wrong) say(`  ${words}`);
  if (now.idle) say(`  ${onlyLooked(now.idle)}`);
  tellEach(now.errors.untold, (error) => `  ${breaks(error) ? "error" : "message"} `);
  const count = (n, one, many) => (n === 0 ? `no ${many}` : n === 1 ? `1 ${one}` : `${n} ${many}`);
  say(`  ${played} of ${steps} steps from a new account, ${count(seen.setup, "set-up step", "set-up steps")}, ${count(seen.jump, "jump", "jumps")}`);
  say(`  ${startOf(now)}`);
  if (unjudged > 0) say(`  ${count(unjudged, "page was", "pages were")} never compared with the server`);
  const uncompared = compared.filter(({ pages }) => pages === null);
  if (uncompared.length > 0) say(`  not compared with the server: ${uncompared.map(({ name }) => quoted(name)).join(", ")}`);
  if (leftOut > 0) say(`  ${count(leftOut, "step", "steps")} failed or ${leftOut === 1 ? "was" : "were"} skipped while recording, and ${leftOut === 1 ? "isn't" : "aren't"} repeated`);
  if (now.from !== "seed") say(`  ${{ here: "the recording began in the middle of a session", used: "the recording began in a library that had been used before", restart: "the recording began after a restart", replay: "the recording began after a replay" }[now.from] ?? "it isn't known what the recording began from"}; earlier changes are not in it`);
  for (const { file } of now.shots) say(`  shot       ${file}`);
  say(`  recording  ${now.recording}`);
  say(`  log        ${now.log}`);
  say(`  took       ${now.timing.join(", ")}`);
  tellPictures(now, clean);
  if (now.stopped && now.crash) return crashed(now.crash);
  if (now.stuck) return stuck();
  if (now.reopening) {
    say("the app is opening again with a new library and nothing recorded, ready for the next task");
    say(`to see the library as this replay left it: tool/drive/app up --as ${now.login}`);
  } else say("the session is where the replay stopped");
  return clean ? worked : failed;
}

/// Makes the pictures for a pull request, and says where they are. Whatever
/// goes wrong here, the verdict stands.
function tellPictures({ shots, withMain, filmed, out, start, opened, recording, why, idle }, clean) {
  const film = filmed ? makeFilm(filmed, out) : null;
  if (shots.length === 0) say("  no pictures: no step is a look");
  else if (withMain.problem) say(`  no before and after: ${withMain.problem}`);
  else if (!withMain.edited) say("  no before and after: the code is still main's");
  else {
    try {
      const { sheets, same, alone, markdown } = present({ out, looks: shots, film: film?.file, verdict: clean ? "CLEAN" : "PROBLEMS", start, opened, recording, why, idle });
      say("pictures for the pull request:");
      for (const { file, pairs } of sheets) {
        say(`  changed    ${pairs.map(({ name }) => name).join(", ")}: ${file}`);
        for (const { name, notes } of pairs) for (const note of notes) say(`    ${name}: ${note}`);
      }
      for (const { name, ages, notes } of same) for (const words of [`  unchanged  ${name}${ages ? ", apart from how long ago it says something was" : ""}`, ...notes.map((note) => `    ${name}: ${note}`)]) say(words);
      for (const { name, why } of alone) say(`  NO BEFORE  ${name}: ${why}`);
      say(`  paste      ${markdown}`);
    } catch (error) {
      say(`  no pictures: ${error.message}`);
    }
  }
  if (film) say(film.file ? `  film       ${film.file}` : `  no film: ${film.problem}`);
}

/// Each session holds about 3.5 GB.
async function room() {
  const others = sessions().filter((checkout) => checkout !== repo);
  const free = Number(/MemAvailable:\s+(\d+)/.exec(fs.readFileSync("/proc/meminfo", "utf8"))[1]) / 1024 / 1024;
  if (others.length < 3 && free > 5) return;
  throw new Refused(
    unusable,
    `${others.length} sessions are up on this machine and ${free.toFixed(0)} GB of memory is free:\n${others.map((name) => `  ${name}`).join("\n")}`,
    "tool/drive/app status --all, and down in one nobody uses",
  );
}

/// [name] as a shell takes it.
const quoted = (name) => (/^[\w@%+=:,./-]+$/.test(name) ? name : `'${name.replaceAll("'", `'\\''`)}'`);

const held = { ctrl: "controlLeft", shift: "shiftLeft", alt: "altLeft" };
const keyNames = { left: "arrowLeft", right: "arrowRight", up: "arrowUp", down: "arrowDown", esc: "escape", return: "enter" };

function keyStep(combo) {
  const names = combo.split("+").map((key) => {
    const low = key.toLowerCase();
    if (/^[a-z]$/.test(low)) return `key${low.toUpperCase()}`;
    if (/^\d$/.test(low)) return `digit${low}`;
    return held[low] ?? keyNames[low] ?? key;
  });
  return names.length === 1 ? { key: names[0] } : { keyCombo: names };
}

const takesRoute = ["tap", "rtap", "dtap", "hover", "drag", "scroll"];

/// Takes what [words] say about the mouse's way out of them. Null when it
/// makes no sense.
function routeOf(words) {
  const route = {};
  const via = words.indexOf("--via");
  if (via >= 0) {
    const [, point] = words.splice(via, 2);
    if (!/^-?[\d.]+,-?[\d.]+$/.test(point ?? "")) return null;
    route.via = point.split(",").map(Number);
  }
  for (const [flag, says] of [["--straight", { path: "straight" }], ["--jump", { path: "jump" }], ["--touch", { touch: true }]]) {
    const at = words.indexOf(flag);
    if (at < 0) continue;
    words.splice(at, 1);
    Object.assign(route, says);
  }
  return route;
}

/// Turns the words of one step into a driver step, or null.
function stepOf([verb, ...words]) {
  let seconds = 10;
  const limit = words.indexOf("--for");
  if (verb === "wait" && limit >= 0) [, seconds] = words.splice(limit, 2).map(Number);
  const route = takesRoute.includes(verb) ? routeOf(words) : {};
  if (route === null || (route.touch && !["tap", "dtap"].includes(verb))) return null;
  const [first, second, third] = words;
  const one = words.length === 1;
  const point = /^(-?[\d.]+),(-?[\d.]+)$/.exec(third ?? "");
  if (verb?.startsWith("{") && words.length === 0) return JSON.parse(verb);
  if (verb === "look" && words.length < 2 && /^[\w-]*$/.test(first ?? "")) return { look: first ?? "" };
  if (["tap", "rtap", "hover"].includes(verb) && one) return { [verb]: first, ...route };
  if (verb === "dtap" && one) return { tap: first, times: 2, ...route };
  if (verb === "type" && one) return { type: first };
  if (verb === "key" && one) return keyStep(first);
  if (verb === "scroll" && words.length === 2 && Number(second)) return { scroll: first, by: Number(second), ...route };
  if (verb === "drag" && words.length === 3 && second === "to") return { drag: first, to: third, ...route };
  if (verb === "drag" && words.length === 3 && second === "by" && point) return { drag: first, by: [Number(point[1]), Number(point[2])], ...route };
  if (verb !== "wait" || !(seconds > 0 && Number.isFinite(seconds))) return null;
  if (first === "shows" && words.length === 2) return { waitShows: second, seconds };
  if (first === "gone" && words.length === 2) return { waitGone: second, seconds };
  if (first === "still" && one) return { waitStill: seconds };
  if (first === "synced" && one) return { waitSettled: seconds };
  if (first === "editor" && one) return { waitEditor: true, seconds };
  return null;
}

function parse(args) {
  const steps = [[]];
  for (const word of args) word === "then" ? steps.push([]) : steps.at(-1).push(word);
  return steps.map((words, at) => {
    // The rest of what was asked could be a password, so it isn't repeated.
    const which = `step ${at + 1} (${/^\{?\s*"?(\w+)/.exec(words[0] ?? "")?.[1] ?? "nothing"})`;
    let step = null;
    try {
      step = stepOf(words);
    } catch (error) {
      const place = / position (\d+)/.exec(error.message);
      throw new Refused(unknown, `${which} isn't valid JSON${place ? `, from character ${Number(place[1]) + 1} on` : ""}`, "tool/drive/app --help");
    }
    if (step === null) throw new Refused(unknown, `${which} isn't written the way --help says; a NAME or TEXT with spaces goes in quotes`, "tool/drive/app --help");
    return { step, said: words.map(quoted).join(" ") };
  });
}

/// Prints what a step changed. [acts] is a step that should change something.
function tellChanges({ nothing, closes, screen, came, went, messages, selection, tool, sync }, acts) {
  const list = (names) => names.slice(0, 14).map(quoted).join("  ") + (names.length > 14 ? `  and ${names.length - 14} more` : "");
  if (screen) say(`    now on   ${screen}`);
  for (const message of messages) say(`    says     ${message}`);
  if (came.length > 0) say(`    new      ${list(came)}`);
  if (went.length > 0) say(`    gone     ${went.length > 14 ? `${went.length} controls` : list(went)}`);
  if (selection) say(`    selected ${selection.map(quoted).join("  ") || "nothing"}`);
  if (tool) say(`    tool     ${tool}`);
  if (sync) say(`    sync     ${sync}`);
  if (nothing && acts) say(`    nothing changed that inspect can see${closes ? `; tap ${closes} closes what is open` : ""}`);
}

async function inspect(args) {
  const flags = args.filter((word) => word.startsWith("--"));
  const [scope, ...more] = args.filter((word) => !word.startsWith("--"));
  const odd = flags.find((flag) => !["--text", "--json"].includes(flag)) ?? more[0];
  if (odd) throw new Refused(unknown, `inspect doesn't take ${odd}`, "tool/drive/app --help");
  const now = await asking("inspect", { texts: flags.includes("--text"), said: "inspect" });
  if (now === null) throw new Refused(unusable, "no session is up in this checkout", "tool/drive/app up");
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  if (now.crash) return crashed(now.crash);
  if (scope) now.controls = now.controls.filter((control) => control.scope === scope);
  const { untold, notice, ...contract } = now;
  if (flags.includes("--json")) {
    say(JSON.stringify(contract));
    return worked;
  }
  const { window, screen, sync, tool, selection, items, messages, errors, controls } = now;
  if (notice) say(`note     ${notice}`);
  if (now.code.state === "current") say(`code     ${codeFound(now.code)}`);
  else tellCode(now.code);
  say(`window   ${window.w}x${window.h}  ${window.still ? "still" : `moving: ${window.busy}`}`);
  const { strategy } = screen;
  say(`screen   ${screen.route}${strategy ? `  ${quoted(strategy.name)}  ${strategy.page}  ${strategy.map}${strategy.canEdit ? "" : "  view only"}` : ""}`);
  if (screen.scopes.length > 0) say(`open     ${screen.scopes.join("  ")}`);
  if (screen.closes) say(`         tap ${screen.closes} closes it`);
  if (screen.focus) say(`focus    ${quoted(screen.focus)}`);
  say(`sync     ${sync.status}  queued ${sync.queued}  attention ${sync.attention}  media ${sync.media}  session ${sync.session}  store ${sync.store}${sync.unsaved ? "  unsaved" : ""}`);
  if (sync.why) say(`         ${sync.why}`);
  else if (`${sync.unknown}` === "status" && screen.route !== "editor") say("         nothing on this screen has used the sync status yet, which is normal");
  else if (sync.unknown.length > 0) say(`         could not read: ${sync.unknown.join(", ")}`);
  if (tool) say(`tool     ${tool}`);
  if (selection.length > 0) say(`selected ${selection.map(quoted).join("  ")}`);
  for (const message of messages) say(`says     ${message}`);
  const shown = errors.slice(-Math.max(3, untold));
  say(errors.length === 0 ? "errors   none" : `errors   ${errors.length}, the last ${shown.length}:`);
  tellEach(shown, () => "  ");
  if (items.length > 0) say(`items    ${items.map(({ name }) => quoted(name)).join("  ")}`);
  const unnamed = controls.filter(({ label, key }) => label === null && key === null).length;
  say(`controls ${controls.length}${unnamed > 0 ? `, ${unnamed} without a name` : ""}`);
  for (const { name, role, label, state, detail, value, can } of controls) {
    const about = [name.includes("key:") && label ? quoted(label) : "", ...state, value === null ? "" : `holds ${JSON.stringify(value)}`, detail ? `(${detail.slice(0, 60)})` : "", can.includes("rtap") ? "right-click menu" : ""];
    say(`  ${role.padEnd(8)} ${quoted(name)}  ${about.filter(Boolean).join("  ")}`.trimEnd());
  }
  if (now.texts) say(`text     ${now.texts.map((text) => JSON.stringify(text)).join("  ")}`);
  return worked;
}

async function act(args) {
  const steps = parse(args);
  const done = await asking("do", { steps, said: `do ${steps.map(({ step }) => Object.keys(step)[0]).join(", ")}` });
  if (done === null) throw new Refused(unusable, "no session is up in this checkout", "tool/drive/app up");
  if (done.problem) throw new Refused(unusable, done.problem, done.next);
  if (done.results === undefined) return crashed(done.crash);
  if (done.notice) say(`note: ${done.notice}`);
  tellEach(done.earlier, (error) => `earlier ${breaks(error) ? "error" : "message"} `);
  for (const { said, failed: why, skipped, notes = [], errors, shot, busy, changed, ms } of done.results) {
    say(`${why !== null ? "FAILED" : skipped ? "skipped" : "ok  "}  ${said}  ${(ms / 1000).toFixed(1)} s`);
    if (why ?? skipped) say(`  ${why ?? skipped}`);
    for (const note of notes) say(`  note: ${note}`);
    if (shot) say(`  ${shot}`);
    if (changed) tellChanges(changed, /^(tap|rtap|dtap|key|scroll|type|drag) /.test(said));
    if (busy) say(`  still moving: ${busy}`);
    tellEach(errors, (error) => `  new ${breaks(error) ? "error" : "message"} `);
  }
  if (done.untried > 0) say(`not tried: ${done.untried} more`);
  if (done.code.state !== "current") tellCode(done.code);
  if (done.stopped) return crashed(done.crash);
  if (done.stuck) return stuck();
  if (done.earlier.some(breaks)) say("The app had an error before this command, so check what it acted on.");
  return done.results.every(({ failed: why, errors }) => why === null && !errors.some(breaks)) && !done.earlier.some(breaks) ? worked : failed;
}

async function reload(args) {
  if (args.length > 1 || (args[0] ?? "--restart") !== "--restart") throw new Refused(unknown, `reload doesn't take ${args.join(" ")}`, "tool/drive/app --help");
  const restart = args.length === 1;
  const now = await asking("reload", { restart, said: "reload" });
  if (now === null) throw new Refused(unusable, "no session is up in this checkout", "tool/drive/app up");
  if (now.crash) return crashed(now.crash);
  if (now.refused) throw new Refused(failed, now.refused, now.next);
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  if (restart) say("restarted  back at the library, running everything on disk");
  else say(`reloaded  ${now.edited.length === 0 ? "nothing had changed" : `${now.edited.length} file${now.edited.length === 1 ? "" : "s"}`}${now.code.state === "current" ? ", no doubt found" : ""}`);
  if (now.deployed) say("also deployed convex/ to the local server");
  if (now.code.state !== "current") tellCode(now.code, now.added);
  if (now.busy) say(`still moving: ${now.busy}`);
  tellEach(now.earlier, (error) => `earlier ${breaks(error) ? "error" : "message"} `);
  tellEach(now.fresh, (error) => `new ${breaks(error) ? "error" : "message"} `);
  return now.fresh.some(breaks) ? failed : worked;
}

/// A reload can keep old behavior in ways nobody finds by reading the source,
/// so only a start or restart is called current.
const codeFound = ({ loadedBy }) => (loadedBy === "reload" ? "edits loaded, no doubt found" : "code current");

/// Says that what is on screen may not be the code on disk. [doubts] are the
/// ones to explain; without any, it takes one line.
function tellCode(code, doubts = []) {
  if (code.state === "edited") {
    const more = code.edited.length > 3 ? ` and ${code.edited.length - 3} more` : "";
    say(`CODE OLDER THAN YOUR EDITS  ${code.edited.slice(0, 3).join(", ")}${more}`);
    return say("next: tool/drive/app replay, for the after pictures and the proof; or reload, to look around");
  }
  if (doubts.length === 0) return say(`code doubtful (${code.doubts.length}), reload --restart clears it`);
  const unknown = doubts.every(({ why }) => why.startsWith("outside"));
  say(unknown ? "LOADED, BUT NOT ALL OF IT MAY HAVE RUN AGAIN. If the old behavior still shows, this is why:" : "SOME OF YOUR EDIT MAY NOT BE RUNNING. What you see there may be the old behavior:");
  for (const { file, line, why } of doubts.slice(0, 5)) say(`  ${file}:${line}  ${why}`);
  if (doubts.length > 5) say(`  and ${doubts.length - 5} more`);
  if (doubts.some(({ why }) => why.startsWith("in a function that something open"))) say("If it is a dialog, menu or page that is open: close it and open it again to see the edit.");
  say("Fine for looking around. Before a picture is proof: tool/drive/app reload --restart, about 10 seconds.");
}

function crashed({ during, words }) {
  say(`CRASHED  during: ${during}`);
  say(words.split("\n").slice(-6).join("\n").trim());
  say("next: tool/drive/app up");
  return unusable;
}

function stuck() {
  say("next: tool/drive/app down, then up");
  return unusable;
}

async function status(args) {
  const checkouts = args[0] === "--all" ? sessions() : [repo];
  let up = 0;
  for (const checkout of checkouts) {
    const now = await ask("status", { tell: args[0] !== "--all" }, checkout).catch(() => null);
    if (now === null) {
      say(`${path.basename(checkout)}  down`);
      continue;
    }
    const { live } = now;
    const idle = now.running ? `running: ${now.running}` : `idle ${Math.round(now.idleSeconds / 60)} min, stops after 20`;
    if (live == null && now.running === "up") {
      say(`${path.basename(checkout)}  starting`);
      continue;
    }
    if (live == null) {
      say(`${path.basename(checkout)}  no live session; its server is up for local.mjs  ${idle}`);
      continue;
    }
    if (!live.stopped && !live.stuck && !live.broken) up++;
    say(`${path.basename(checkout)}  ${live.stopped ? "CRASHED" : live.broken ? "NOT RUNNING" : live.stuck ? "NOT ANSWERING" : `up, signed in as ${live.account}`}  ${idle}`);
    if (args[0] === "--all") continue;
    if (live.stuck) say(live.stuck);
    if (live.broken) say(live.broken);
    else if (live.code.state === "current") say(codeFound(live.code));
    else tellCode(live.code, live.code.doubts);
    say(`screen ${live.display}, for looking only: input goes through do`);
    tellErrors(live);
    say(`shots  ${live.out}`);
    say(live.taken > 0 ? `steps  ${live.taken} recorded since ${{ seed: "the session began", used: "up", restart: "the last restart", replay: "the last replay", here: "record" }[live.from]}  ${live.recording}` : "steps  none recorded yet");
    if (live.reopening) say("the app is opening again after the replay; the next command waits for it");
    say(`logs   ${live.log}  ${now.logs.app}`);
    if (live.broken) say("next: fix it, then tool/drive/app reload --restart");
    else if (live.stuck) stuck();
  }
  return up > 0 || (args[0] === "--all" && checkouts.length > 0) ? worked : unusable;
}

async function close() {
  await down();
  return worked;
}

/// Flutter often throws the same error every frame, so repeats are counted.
function tellEach(errors, before) {
  const same = (a, b) => a?.text === b?.text && a?.during === b?.during;
  errors.forEach((error, at) => {
    if (same(error, errors[at - 1])) return;
    const next = errors.findIndex((other, later) => later > at && !same(other, error));
    const times = (next < 0 ? errors.length : next) - at;
    say(`${before(error)}${error.n} ${error.kind}: ${error.text.replace(/\s*\n\s*/g, " / ").slice(0, 500)}${/did not apply an event: SameResult$/.test(error.text) ? " (harmless: the app already had this result from the server)" : ""}`);
    say(`    during ${error.during}${times > 1 ? `; ${times} times in a row` : ""}`);
  });
}

function tellErrors({ errors: { count, last, untold } }) {
  const shown = untold.length > last.length ? untold : last;
  say(count === 0 ? "errors none" : `errors ${count}, the last ${shown.length}:`);
  tellEach(shown, () => "  ");
}
