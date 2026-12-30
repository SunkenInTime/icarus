import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { film } from "./film.mjs";
import { partly } from "./flutter_machine.mjs";
import { comparedWithMain, sameApp, textAt } from "./pictures.mjs";
import { reloadDoubts } from "./reload_doubt.mjs";

/// Whether [error] fails the step it came with. What the app only logged
/// doesn't.
export const breaks = ({ kind }) => kind !== "report";

const between = "between commands";
const anew = "tool/drive/app down, then up";
/// For a step after which nobody asks what is on screen.
const blind = { inspect: undefined };

const sleep = (ms, value) => new Promise((resolve) => setTimeout(resolve, ms, value));

/// A line in a recording that only tells something. A step can have a note too.
const onlyNote = (entry) => Object.keys(entry).length === 1 && "note" in entry;

/// What the [steps] so far do, looks aside. A look keeps it, to tell later
/// whether someone edited them.
const madeOf = (steps) =>
  createHash("sha256")
    .update(JSON.stringify(steps.filter((entry) => !onlyNote(entry) && !("look" in entry)).map(withoutNote)))
    .digest("hex")
    .slice(0, 12);

/// Whether [entry] does something in the app, and doesn't only watch it.
const acts = (entry) => !onlyNote(entry) && !Object.keys(entry).some((key) => ["look", "resize", "unknown"].includes(key) || /^wait/.test(key));

/// [entry] as the app takes it, without someone's note.
const withoutNote = ({ note, ...step }) => (Object.keys(step).length === 0 ? { note } : step);

/// The daemon's side of tool/drive/app: one app that stays open and takes
/// steps, and what went wrong in it since it opened.
/// Files that decide how the app starts, signs in, shows the welcome tour or
/// stores things on the device, by their names. A changed stored field changes
/// the adapters in lib/hive/ too. The preferences keep the default sizes that
/// const/settings.dart has.
const startFiles =
  /^(lib\/(main\.dart|config\/|onboarding\/|startup\/|hive\/|migrations\/|const\/(hive_boxes|settings\.dart)|library_store\/(library_store|library_migration|store_startup|hive_naming)|providers\/(auth|sign_in|signing_out|welcome_tour|user_preferences)|services\/auth|widgets\/(startup_screen|dialogs\/(auth|welcome_tour)\/))|convex\/(auth|users)|pubspec|third_party\/|native\/|linux\/|\.fvmrc)/;

/// The words of every other file that takes part in a sign-in: it reads who is
/// signed in or how far that is, or opens the tour. What passes an account's id
/// on doesn't.
const startWords = {
  "lib/": ["authProvider", "isConvexUserReady", "onvexAuth", "currentSession", "upabase", "elcomeTour", "setCurrentAccount", "onAuthStateChange"],
  "convex/": ["ctx.auth", "getUserIdentity", "tokenIdentifier", "xternalId"],
};
const readsSignIn = (name, text) =>
  !/^lib\/dev\/|\/generated\/|\/_generated\/|\.test\.ts$/.test(name) && Object.entries(startWords).some(([folder, words]) => name.startsWith(folder) && words.some((word) => text.includes(word)));

export function liveSession({ repo, scratch, load, markMissed = () => {}, builtFrom, deploy, serverDiffers = () => false, newRun, settingsFor, firstUse, freshCopy, prepareCopy = () => {}, isUsed = () => false, keepDevice = () => {}, keptFrom = () => null, newestRecording, seed = null, app, words }) {
  let live = null;
  let keys = null;
  let known = new Set();
  let reopening = null;
  // What there is to say while no session is open: how the last one was, and
  // why the next one didn't open.
  let last = null;
  let lost = null;
  // The newest recording in which something was done.
  let worked = null;

  /// Opens the session signed in, or answers how the open one is. A [fresh]
  /// one always starts over.
  async function up({ account, size, fresh, full }) {
    await ready();
    if (fresh) return begin({ account: account ?? live?.account, size: size ?? live?.size, fresh, full });
    // With the app gone too, starting over is the only way on.
    if (live?.broken && !app().exited) return unusable();
    if (live !== null && live.crash === null && !app().exited) {
      const another = account !== undefined && account !== live.login;
      if (another && live.taken === null && ["seed", "used"].includes(live.from)) return begin({ account, size: size ?? live.size });
      if (another) {
        return { problem: `The session here is signed in as ${live.login}, and has steps you took.`, next: `tool/drive/app up --fresh, which ends it, then up --as ${account}` };
      }
      await refresh();
      if (live.stuck !== null) return { problem: live.stuck, next: anew };
      const problem = size === undefined ? null : await resize(size);
      if (problem !== null) return { problem, next: live.crash === null ? "tool/drive/app status" : "tool/drive/app up" };
      if (size !== undefined) record({ resize: size });
      return { ...status(), notice: takeNotice() };
    }
    if (account !== undefined || !isUsed("player")) return begin({ account, size });
    // What earlier sessions did stays in their accounts.
    const left = (live ?? last)?.login;
    return { ...(await begin({ size, fresh: true })), left };
  }

  /// Waits until the app is open, and opens it anew when nobody has done
  /// anything in it yet and the files went back to main's code meanwhile: then
  /// what it shows can be a before picture.
  async function ready() {
    await reopening;
    if (backToMain()) openAnew({ notice: "your files are main's code again and nothing was done here yet, so the app has started again with them" });
    await reopening;
  }

  function backToMain() {
    // Nothing recorded doesn't mean nothing done: record and a restart empty
    // the recording, and another account was asked for.
    if (live === null || live.taken !== null || live.from !== "seed" || live.crash || live.broken || live.stuck || app().exited) return false;
    if (!live.old.changed?.length || changed(app().builtFrom, builtFrom()).length > 0) return false;
    return comparedWithMain(repo).changed?.length === 0;
  }

  /// Does the same while nobody waits for it, once git has touched the files.
  let touched = null;
  function watch(index) {
    if (reopening !== null) return;
    const now = fs.statSync(index, { throwIfNoEntry: false })?.mtimeMs;
    if (now === touched) return;
    try {
      if (backToMain()) ready().catch(() => {});
      touched = now;
    } catch {
      // A file went away while git was changing them. It looks again.
    }
  }

  /// Opens a new session behind whoever asked last: at the library of a new
  /// account, with nothing recorded. After a replay it knows what was [played].
  function openAnew({ notice = null, played = null }) {
    last = status();
    lost = null;
    reopening = begin({ account: live.account, size: live.openedAt, fresh: true })
      .then(({ problem, crash }) => {
        if (!problem && !crash) return void Object.assign(live, { notice, played });
        lost = `The app didn't open again: ${problem ?? crash.words}`;
        // The one from before is still there, and nobody asked for it.
        if (live !== null) live.broken = lost;
      })
      .catch((error) => (lost = `The app didn't open again: ${error.message}`))
      .finally(() => (reopening = null));
  }

  const none = () => ({ problem: lost ?? "No live session is up in this checkout.", next: "tool/drive/app up" });

  /// What the next command has to tell, once.
  function takeNotice() {
    const notice = live?.notice ?? null;
    if (live !== null) live.notice = null;
    return notice;
  }

  /// Why a start has to go through the welcome tour and the sign-in, or null.
  function needsFullStart({ base, changed: files = [], problem }, code) {
    if (keptFrom() === null) return "it is the first of this session";
    if (problem) return "it can't be told what changed";
    const file = files.find((name) => startFiles.test(name));
    if (file) return `${file} is part of the start`;
    // What it read before the edit counts too.
    const texts = (name) => [fs.existsSync(path.join(repo, name)) ? fs.readFileSync(path.join(repo, name), "utf8") : "", textAt(repo, base, name)];
    const reader = files.find((name) => /\.(dart|ts)$/.test(name) && texts(name).some((text) => readsSignIn(name, text)));
    if (reader) return `${reader} takes part in the sign-in`;
    return keptFrom() === code ? null : "code that is part of it has changed since the last one";
  }

  /// The code a start goes through, as it is now. [dart] has the app's files.
  function startCode(dart) {
    const hash = createHash("sha256");
    const read = (name) => dart.get(name) ?? fs.readFileSync(path.join(repo, name), "utf8");
    for (const name of [...sources().keys()].filter((name) => /^(lib|convex)\/.*\.(dart|ts)$/.test(name) || startFiles.test(name)).sort()) {
      const text = read(name);
      if (startFiles.test(name) || readsSignIn(name, text)) hash.update(name).update(text);
    }
    // What only a new build picks up can change between two builds of a session.
    for (const [name, content] of [...builtFrom()].filter(([name]) => startFiles.test(name))) hash.update(name).update(String(content));
    return hash.digest("hex");
  }

  /// Starts the app on an empty device, signed in as [account]. A [fresh]
  /// start uses a new account with a copy of its first library, because the
  /// server keeps what earlier sessions changed. Unless it is to be [full], it
  /// is also the start of someone who has closed the tour and signed in before.
  async function begin({ account = "player", size, fresh = false, full = false, folder = "-live", lap = () => {} }) {
    if (live !== null && live.crash === null && !app().exited) {
      if (live.stuck !== null) return { problem: live.stuck, next: anew };
      const problem = await closeLibrary();
      if (problem !== null) return problem;
    }
    // A copy of a copy is a copy of the first.
    const library = account.replace(/\+\d+$/, "");
    if (fresh) account = library;
    lost = null;
    let copy = { login: account, filled: null, fits: () => true };
    let loaded;
    for (let tries = 0; ; tries++) {
      if (fresh) copy = freshCopy(account);
      // An app that is signed in from the start would show what there is so far.
      const incomplete = fresh ? await complete(copy.filled) : null;
      if (incomplete !== null) return ((live = null), incomplete);
      markMissed();
      loaded = sources();
      // A server edit saved meanwhile would get an account that older code made.
      // One saved after this is a file that changed since.
      if (copy.fits()) break;
      if (tries === 3) return ((live = null), { problem: "convex/ kept changing while a new account was made.", next: anew });
    }
    const { login } = copy;
    const from = firstUse(login) ? "seed" : "used";
    const run = newRun(folder);
    live = null;
    const atRestart = dartSources();
    const old = comparedWithMain(repo);
    const startsWith = startCode(atRestart);
    const why = full ? "you asked for it" : !fresh ? "it is the first of this session" : needsFullStart(old, startsWith);
    const signedIn = why === null;
    const loading = load(
      { ...settingsFor({ ...run, account: login }), ICARUS_DRIVE_LIVE: "1" },
      { keep: false, signedIn: signedIn ? login : null },
    );
    // The restart is on its way before this. A failure is told below.
    loading.catch(() => {});
    await sleep(0);
    keys = stableKeys(atRestart);
    const { problem, native } = await loading;
    if (problem !== null) return { problem: `${problem}\n${words()}`, next: "fix it, then tool/drive/app up" };
    live = { ...run, old: stillAs(loaded, old), account, library, login, from, recording: null, taken: null, size: null, loaded, loadedAtRestart: loaded, atRestart, lastLoaded: atRestart, loadedBy: "start", doubts: [], restarts: 0, errors: [], told: 0, crash: null, broken: null, stuck: null, shots: 0, shotsTaken: [], seen: new Set(), start: { signedIn, why } };
    lap("restart");
    const opened = await open(size ?? [1600, 900], { signedIn }).catch((error) => ({ problem: `The app opened, but signing in failed: ${error.message}`, next: anew }));
    lap("opening");
    // Not when the start was edited meanwhile: then it isn't known which wrote it.
    if (opened === null && !signedIn && startCode(dartSources()) === startsWith) keepDevice(startsWith);
    if (folder === "-live") prepareCopy();
    // The first step is compared with this.
    if (opened === null && folder === "-live") {
      const { inspect: screen, earlier = [], errors = [] } = await call({ inspect: "all" });
      keep([...earlier, ...errors], "starting");
      live.screen = screen ?? undefined;
    }
    if (opened === null) return { native, ...status() };
    live = null;
    return opened;
  }

  /// Waits for a new app, makes its window [size], and signs in, unless the app
  /// started [signedIn]. Answers what went wrong, or null.
  async function open(size, { signedIn = false } = {}) {
    const ready = Date.now() + 60_000;
    let first;
    while ("error" in (first = await call({ steps: true, keys }))) {
      if (app().exited || Date.now() > ready) return { problem: `The app never answered:\n${words()}`, next: anew };
      await sleep(20);
    }
    keep([...first.earlier, ...first.errors], "starting");
    known = new Set(["look", ...first.steps]);
    live.size = first.size;
    const wrong = (failed) => ({ problem: `The app opened, but ${failed}`, next: `read ${live.log}` });
    if (`${live.size}` !== `${size}`) {
      const failed = (await step({ waitAppReady: 60 }, undefined, { ...blind, settle: false })).failed ?? (await resize(size));
      if (failed !== null) return wrong(failed);
    }
    const opening = [
      { waitAppReady: 60 },
      // The welcome tour covers a new player's library.
      ...(signedIn ? [] : [{ tapIcon: "x", optional: true }, { mouseAway: true }]),
      { signIn: true },
      // In a library that somebody changed it can be gone.
      ...(live.library === "player" ? [{ waitText: "Executes", ...(live.from === "seed" ? { seconds: 30 } : { seconds: 5, optional: true }) }] : []),
      // An error at sign-in would be in the first picture.
      { untilNoToast: 15 },
      { waitStill: 10 },
    ];
    const { failed, said } = await step(null, "the way to the library", { ...blind, settle: false, opening });
    if (failed !== null) return wrong(failed);
    // No picture has it, because the first one waits for it to go.
    live.opened = said;
    if (said.length > 0) keep([{ kind: "report", text: `while the app opened, it said: ${said.join(" / ")}` }], "the way to the library");
    live.openedAt = size;
    return null;
  }

  /// Waits until a new account has its library. Answers what went wrong, or null.
  async function complete(filled) {
    const late = await Promise.race([filled, sleep(60_000, "late")]).catch((error) => error.message);
    if (late === undefined) return null;
    return { problem: `The local server ${late === "late" ? "hasn't made a new account after 60 s" : `couldn't make a new account: ${late}`}.`, next: anew };
  }

  const unusable = () => ({ problem: live.broken, next: `fix it, then tool/drive/app ${app().exited ? "up" : "reload --restart"}` });

  /// Loads the edits: into the app as it stands, or with a [restart].
  async function reload({ restart }) {
    await ready();
    if (live === null) return none();
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing; it stopped between commands", words: words() } };
    if (live.broken && !restart) return unusable();
    const rebuild = changed(app().builtFrom, builtFrom());
    if (rebuild.length > 0) return { refused: `needs a rebuild: ${rebuild.slice(0, 3).join(", ")} changed`, next: "tool/drive/app down, then up. For final proof of a plugin change, delete build/linux/x64/debug in between, or use a new checkout: a build on top of an earlier one can keep the old plugin" };
    await refresh(20_000);
    if (live.stuck !== null) return { problem: live.stuck, next: anew };
    markMissed();
    const edited = code().edited;
    let deployed;
    try {
      deployed = deploy();
      // It stays on the server, also when the app then can't load the rest.
      if (deployed) differs(["convex/"]);
    } catch (error) {
      return { refused: `convex/ doesn't deploy, and nothing was reloaded:\n${String(error.message).slice(-1500)}`, next: "fix it, then reload again" };
    }
    const before = live.errors.length;
    if (!live.broken) {
      const loaded = sources();
      const text = dartSources();
      app().output = "";
      const loading = app().flutter.restart({ full: false });
      const done = await Promise.race([loading, sleep(180_000)]);
      if (done === undefined) {
        const mine = live;
        mine.stuck = "Flutter hasn't loaded the edits after 3 minutes, so which code is running isn't known.";
        return { problem: mine.stuck, next: anew };
      }
      if (app().exited) return { crash: (live.crash = { during: "reload", words: words() }) };
      const { code: result, message } = done;
      if (result !== 0 && message === "DevFS synchronization failed") {
        return { refused: `it doesn't compile; the app still runs the previous code\n${words()}`, next: "fix it, then reload again" };
      }
      if (result !== 0 && message === partly) {
        // Which part isn't known, so it can all have left something behind.
        differs(changed(live.loaded, loaded));
        doubtsAfter(text, loaded);
        return { refused: `Flutter couldn't load all of your edits; the app runs a part of them\n${words()}`, next: "fix it, then reload again" };
      }
      if (result !== 0 && !restart) {
        return { refused: `Flutter can't put this into a running app; it still runs the previous code\n${message}`, next: "tool/drive/app reload --restart" };
      }
      let added = [];
      if (result === 0) {
        keys = stableKeys(text);
        differs(changed(live.loaded, loaded));
        live.loaded = loaded;
        live.loadedBy = "reload";
        live.old = stillAs(loaded, live.old);
        added = doubtsAfter(text, loaded);
      }
      if (!restart) {
        const { failed, busy } = await step(null, "reload", { keys });
        if (live.crash !== null) return { crash: live.crash };
        if (failed) return { problem: failed, next: anew };
        if (live.taken !== null) record({ note: "reload" });
        return { edited, deployed, busy, added, ...reloaded(before) };
      }
    }
    return { edited, deployed, ...(await startAgain(before)) };
  }

  /// Adds what a reload of [text] may not have changed. What an edit made stays,
  /// also when the edit is taken back. Answers what is new.
  function doubtsAfter(text, loaded) {
    const known = live.doubts;
    const same = (a) => (b) => a.file === b.file && a.why === b.why && a.name === b.name;
    const found = [...reloadDoubts(live.atRestart, text, scratch), ...reloadDoubts(live.lastLoaded, text, scratch), ...assetDoubts(loaded), ...known];
    live.doubts = found.filter((doubt, i) => found.findIndex(same(doubt)) === i);
    live.lastLoaded = text;
    return live.doubts.filter((doubt) => !known.some(same(doubt)));
  }

  /// The session after a reload, with what went wrong because of it apart from
  /// the errors up to number [before].
  function reloaded(before) {
    const now = status();
    const { untold } = now.errors;
    return { ...now, earlier: untold.filter(({ n }) => n <= before), fresh: untold.filter(({ n }) => n > before) };
  }

  /// Restarts the app on the same device and server.
  async function startAgain(before) {
    const size = live.size;
    const problem = await closeLibrary();
    if (problem !== null) return problem;
    return restarted(before, size);
  }

  /// The library's file is locked to whoever has it open, so it is closed
  /// before a restart. Answers what went wrong, or null.
  async function closeLibrary() {
    if (live.broken) return null;
    const closed = await call({ close: true });
    if (app().exited) return { crash: (live.crash = { during: "a restart", words: words() }) };
    const why = closed.error ?? closed.failed;
    return why ? { problem: live.stuck ?? `The library couldn't be closed, so the app wasn't restarted: ${why}`, next: anew } : null;
  }

  async function restarted(before, size) {
    markMissed();
    const loaded = sources();
    const atRestart = dartSources();
    const old = comparedWithMain(repo);
    live.restarts++;
    live.log = path.join(live.out, `main-${live.restarts + 1}.log`);
    const { problem } = await load({ ...settingsFor({ ...live, account: live.login }), ICARUS_DRIVE_LIVE: "1" }, { keep: true });
    if (problem !== null) {
      live.broken = `The last restart failed, so nothing is running:\n${problem}\n${words()}`;
      return unusable();
    }
    keys = stableKeys(atRestart);
    Object.assign(live, { old: stillAs(loaded, old), loaded, loadedAtRestart: loaded, atRestart, lastLoaded: atRestart, loadedBy: "restart", doubts: [], broken: null, screen: undefined, recording: null, taken: null, played: null, astray: null, from: "restart" });
    const opened = await open(size);
    if (opened !== null) {
      live.broken = `The last restart failed. ${opened.problem}`;
      return opened;
    }
    return { ...reloaded(before), busy: null };
  }

  /// Assets the app has read may still be in its memory.
  function assetDoubts(now) {
    return changed(live.loadedAtRestart, now)
      .filter((file) => /^(packages\/\w+\/)?(assets|fonts)\//.test(file))
      .map((file) => ({ file, line: 1, why: "an asset the app may have in memory" }));
  }

  /// Answers why the window isn't [size] now, or null.
  async function resize(size) {
    const { failed } = await step({ resize: size });
    if (failed !== null) return `the window wasn't resized: ${failed}`;
    return `${live.size}` === `${size}` ? null : `the window is ${live.size.join("x")}, and didn't become ${size.join("x")}`;
  }

  /// Asks the app, and waits for as long as it shows signs of life and
  /// [longest] isn't over. Then the session is stuck until the answer comes.
  async function call(request, { longest = 60_000, during = between } = {}) {
    const mine = live;
    const send = (asked) => app().flutter.extension("ext.icarus.drive", { request: JSON.stringify(asked) });
    const answering = send(request).then((answer) => ("error" in answer ? answer : answer.result));
    const end = Date.now() + longest;
    const silent = `The app isn't answering${request.step === undefined ? "" : `. It was taking ${during}`}`;
    let stuck = null;
    while (stuck === null) {
      const answer = await Promise.race([answering, sleep(Math.min(5000, end - Date.now()))]);
      if (answer !== undefined) return answer;
      if (Date.now() >= end) stuck = request.step === undefined ? silent : `The app answers, but after ${Math.round(longest / 1000)} s it hasn't finished ${during}`;
      else if ((await Promise.race([answering, send({ alive: true }), sleep(15_000)])) === undefined) stuck = silent;
    }
    mine.stuck = stuck;
    answering.then((answer) => {
      mine.stuck = null;
      if (!("error" in answer)) keep([...(answer.earlier ?? []), ...(answer.errors ?? [])], during, mine);
    });
    return { error: stuck };
  }

  /// Numbers [errors] for the whole session.
  function keep(errors, during, session = live) {
    return errors.map((error) => {
      const kept = { n: session.errors.length + 1, ...error, during };
      session.errors.push(kept);
      return kept;
    });
  }

  /// [step] as it is shown and kept, in the [words] it was asked in. What is
  /// typed could be a password, so it is left out, and a step the app doesn't
  /// know could be a misspelled one that types.
  function wordsFor(step, words = JSON.stringify(step)) {
    const [name] = Object.keys(step);
    if (!known.has(name)) return JSON.stringify({ [name]: "…" });
    const safe = JSON.stringify(step, (key, value) => (/^type/i.test(key) ? "…" : value));
    if (safe === JSON.stringify(step)) return words;
    return /^\w/.test(words) ? `${words.split(" ")[0]} …` : safe;
  }

  async function step(asked, said = wordsFor(asked), also = {}) {
    const request = { ...(asked === null ? { settle: true } : { step: asked }), ...also };
    const answer = await call({ inspect: "all", ...request }, { longest: patience(asked), during: said });
    if ("error" in answer) {
      for (let waited = 0; live.stuck === null && waited < 3000 && !app().exited; waited += 50) await sleep(50);
      if (!app().exited) return { failed: live.stuck ?? `the app didn't answer: ${answer.error}`, unsure: true, errors: [] };
      live.crash = { during: said, words: words() };
      return { failed: "the app stopped", unsure: true, errors: [] };
    }
    // What came before the answer to a reload came from the reload.
    const own = keep(answer.earlier, asked === null ? said : between);
    live.size = answer.size;
    const before = live.screen;
    live.screen = answer.inspect;
    for (const words of [...(answer.inspect?.messages ?? []).map((message) => `the message "${message}"`), ...(answer.look?.passing ?? [])]) live.seen.add(words);
    return { failed: answer.failed, skipped: answer.skipped, look: answer.look, notes: answer.notes ?? [], said: answer.said ?? [], shortcut: answer.shortcut, errors: [...(asked === null ? own : []), ...keep(answer.errors, said)], busy: answer.busy, changed: changes(before, answer.inspect) };
  }

  /// What is on screen, by the frozen contract: version 1.
  async function inspect({ texts }) {
    await ready();
    if (live === null) return none();
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing; it stopped between commands", words: words() } };
    if (live.broken) return unusable();
    if (live.stuck !== null) return { problem: live.stuck, next: anew };
    const answer = await call({ inspect: texts ? "text" : "all" });
    if ("error" in answer) return { problem: live.stuck ?? `The app didn't answer: ${answer.error}`, next: live.stuck ? anew : "tool/drive/app status" };
    keep([...answer.earlier, ...answer.errors], between);
    if (answer.inspect === null) return { problem: `The screen couldn't be read: ${live.errors.at(-1).text}`, next: "tool/drive/app look" };
    live.screen = answer.inspect;
    const { v, ...screen } = answer.inspect;
    const untold = live.errors.length - live.told;
    return { v, code: code(), ...screen, errors: live.errors, untold, notice: takeNotice() };
  }

  /// Takes [steps] in order. Stops at the first that fails or breaks
  /// something.
  async function take({ steps }) {
    await ready();
    if (live === null) return none();
    if (live.crash === null && app().exited) live.crash = { during: "nothing; it stopped between commands", words: words() };
    if (live.crash !== null) return { crash: live.crash, next: "tool/drive/app up" };
    if (live.broken) return unusable();
    await refresh(20_000);
    if (live.stuck !== null) return { problem: `${live.stuck}. No step was taken.`, next: anew };
    const results = [];
    for (const { step: noted, said: words } of steps) {
      const asked = withoutNote(noted);
      const said = wordsFor(asked, words);
      const begun = Date.now();
      const shot = "look" in asked ? shotPath(asked.look) : null;
      live.stepping = true;
      const result = await step(shot === null ? asked : { shot }, said, shot === null ? {} : { look: {} });
      live.stepping = false;
      if (result.unsure) record({ unknown: said, why: result.failed });
      else if (result.failed !== null) record({ note: `failed, and isn't repeated: ${said}` });
      else if (result.skipped) record({ note: `skipped, and isn't repeated: ${said}` });
      else if (shot === null) record(noted);
      else {
        const as = asBefore(shot, result.look);
        record({ ...noted, ...as });
        if (as.notBefore && !as.exploring) result.notes = [...result.notes, `no before picture: ${as.notBefore}. For one, tool/drive/app up --fresh and take the steps again`];
      }
      // A wait changes nothing itself.
      if ((result.failed !== null || result.skipped) && !/^wait/.test(Object.keys(asked)[0]) && !result.changed?.nothing) live.astray = said;
      if (!result.unsure && app().exited) ended();
      results.push({ said, ...result, shot: shot !== null && result.failed === null ? shot : null, ms: Date.now() - begun });
      if (result.failed !== null || result.errors.some(breaks)) break;
    }
    const now = status();
    const own = new Set(results.flatMap(({ errors }) => errors));
    return { results, earlier: now.errors.untold.filter((error) => !own.has(error)), untried: steps.length - results.length, ...now, notice: takeNotice() };
  }

  /// [old], how the files compared with main when a load began, unless one
  /// changed since: then it isn't known which of the two was loaded.
  function stillAs(loaded, old) {
    // The app itself can be of an earlier build than the files.
    const during = [...changed(loaded, sources()), ...changed(app().builtFrom, builtFrom())];
    return during.length === 0 ? old : { ...old, changed: [...(old.changed ?? []), ...during] };
  }

  /// Notes that what runs isn't main's code because of [files].
  function differs(files) {
    if (files.length > 0) live.old = { ...live.old, changed: [...new Set([...(live.old.changed ?? []), ...files])] };
  }

  /// What makes a look a before picture: the app ran main's own code, and a
  /// replay gets to the same place. Edits it hasn't loaded don't matter.
  function asBefore(shot, look) {
    const { base, changed: edits, problem } = live.old;
    if (problem) return { notBefore: problem };
    if (serverDiffers()) return { notBefore: "the local server already ran code that differs from main when it was taken, in convex/", exploring: true };
    if (edits.length > 0) return { notBefore: `the app already ran code that differs from main when it was taken, in ${edits[0]}${edits.length > 1 ? ` and ${edits.length - 1} more` : ""}`, exploring: true };
    if (live.from !== "seed") return { notBefore: "the recording didn't begin with a new library, so what was done before it may show" };
    if (live.astray) return { notBefore: `a step before it failed or was skipped after something had changed, and isn't repeated: ${live.astray}` };
    return { before: shot, of: base, seed, after: madeOf(live.taken ?? []), ...look, seen: [...live.seen] };
  }

  /// The app stopped and nobody asked it to. During a step, the step says so.
  function ended() {
    if (live !== null && live.taken !== null && !live.stepping) record({ unknown: "the app stopped by itself" });
  }

  /// Adds [entry] to the recording of what was done since the last start. A
  /// step is as it was taken; one the app refused, such as typing a password,
  /// never gets here.
  function record(entry) {
    live.taken ??= [];
    live.taken.push(entry);
    live.recording = path.join(live.out, `recording${live.restarts + (live.recordings ?? 0) > 0 ? `-${live.restarts + (live.recordings ?? 0) + 1}` : ""}.json`);
    const { account, from } = live;
    const lines = live.taken.map((taken) => `    ${JSON.stringify(taken)}`).join(",\n");
    fs.writeFileSync(live.recording, `{\n  "account": ${JSON.stringify(account)},\n  "size": ${JSON.stringify(live.openedAt)},\n  "from": ${JSON.stringify(from)},\n  "steps": [\n${lines}\n  ]\n}\n`);
    if (acts(entry)) worked = live.recording;
  }

  /// Plays a recording from a clean start, with the closing checks. Stops at
  /// the first step that can't be repeated and leaves the app there.
  async function replay({ file, filmed = false, full = false }) {
    await reopening;
    // What was played last is played again only where a replay left off and
    // nobody did anything since. Anywhere else it could be another task's, and
    // CLEAN would say nothing about this one.
    const again = live !== null && live.crash === null && !app().exited && live.recording === null && live.taken === null ? live.played : null;
    const recording = file ?? live?.recording ?? again;
    const why = !file && again ? "nothing was done since the last replay, so this played its recording again" : null;
    if (!recording) {
      const old = newestRecording();
      return { refused: "nothing has been recorded since this session or recording began", next: `take some steps with tool/drive/app do${old ? `. An earlier recording plays with tool/drive/app replay ${old}` : ""}` };
    }
    let asked;
    try {
      const text = fs.readFileSync(recording, "utf8");
      try {
        asked = JSON.parse(text);
      } catch {
        throw new Error("it isn't valid JSON");
      }
      if (!Array.isArray(asked.steps)) throw new Error("it has no list of steps");
    } catch (error) {
      return { refused: `${recording} can't be played: ${error.message}`, next: "tool/drive/app replay, for what this session recorded" };
    }
    // Someone who looks once more after a replay, and replays again, would take
    // CLEAN for the whole task.
    const idle = !asked.steps.some(acts) && worked !== null && worked !== recording ? { before: worked, looks: asked.steps.some((entry) => "look" in entry) } : null;
    if (asked.steps.some(acts)) worked = recording;
    if (app() !== null && !app().exited) {
      const rebuild = changed(app().builtFrom, builtFrom());
      if (rebuild.length > 0) return { refused: `needs a rebuild: ${rebuild.slice(0, 3).join(", ")} changed`, next: `tool/drive/app down, then replay ${recording}` };
    }
    const timing = [];
    let since = Date.now();
    const lap = (what) => {
      timing.push(`${what} ${((Date.now() - since) / 1000).toFixed(1)} s`);
      since = Date.now();
    };
    const begun = await begin({ account: asked.account, size: asked.size, fresh: true, full, folder: "-replay", lap });
    if (begun.problem || begun.crash) return begun;
    Object.assign(live, { played: recording, from: "replay" });
    const steps = asked.steps.filter((entry) => !onlyNote(entry)).map(withoutNote);
    const wrong = [];
    const seen = { setup: 0, jump: 0 };
    let played = 0;
    const camera = filmed && steps.length > 0 ? await startFilm().catch((error) => ({ stop: async () => ({ problem: `the camera didn't start: ${error.message}` }) })) : null;
    for (const entry of steps) {
      if ("unknown" in entry) {
        if (entry.why) wrong.push(`step ${played + 1} can't be repeated, because it isn't known how it went: ${entry.unknown} (${entry.why})`);
        else wrong.push(`${entry.unknown} after step ${played} while this was recorded: fix that first, then take the steps again for a new recording`);
        break;
      }
      const result = await repeat(entry, steps.slice(0, steps.indexOf(entry)));
      const said = "look" in entry ? `look ${entry.look}`.trim() : wordsFor(entry);
      if (result.failed !== null) wrong.push(`step ${played + 1} failed: ${said}\n  ${result.failed}`);
      else if (result.skipped) wrong.push(`step ${played + 1} was skipped: ${said}\n  ${result.skipped}`);
      else played++;
      if (result.shortcut) seen[result.shortcut]++;
      if (wrong.length > 0 || live.errors.some(breaks)) break;
    }
    const reel = filmed ? await (camera?.stop() ?? { problem: "the recording has no steps" }) : undefined;
    lap("steps");
    const told = () => ({ filmed: reel, withMain: { problem: live.old.problem, edited: (live.old.changed ?? []).length > 0 }, timing, recording, why, idle, from: asked.from, steps: steps.length, played, seen, leftOut: asked.steps.filter((entry) => onlyNote(entry) && /^(failed|skipped),/.test(entry.note)).length, wrong, shots: live.shotsTaken });
    if (steps.length === 0) wrong.push("the recording has no steps");
    if (played < steps.length || wrong.length > 0) return { ...status(), ...told(), clean: false };
    // What the last step set going can still go wrong.
    const { failed } = await step(null, "the last step", blind);
    if (failed) return { ...status(), ...told(), clean: false, wrong: [failed] };

    const answer = await call({ compare: true, end: true }, { longest: 330_000, during: "the closing checks" });
    if (app().exited) live.crash = { during: "the closing checks", words: words() };
    if ("error" in answer) return { ...status(), ...told(), clean: false, wrong: [live.stuck ?? `the closing checks gave no answer: ${answer.error}`] };
    keep([...answer.earlier, ...answer.errors], "the closing checks");
    lap("checks");
    const { compared, unjudged } = answer.ended;
    if (app().flutter.loadedPartly()) wrong.push(`Flutter couldn't load all of your edits:\n${words()}`);
    if (code().state !== "current") wrong.push(`files changed while it played: ${code().edited.slice(0, 3).join(", ")}`);
    if (!answer.ended.clean && !live.errors.some(breaks)) wrong.push("the closing checks found a problem; the log has it");
    const errors = live.errors.filter(breaks);
    const result = { clean: answer.ended.clean && wrong.length === 0 && errors.length === 0, compared, unjudged, ...told(), log: live.log };
    const answered = { ...status(), ...result, reopening: true };
    // The checks closed the library, so the app starts over, ready for the next
    // task. Whoever asked has the verdict and needn't wait for that; the next
    // command does. What is in the replay's folder is its evidence, so the
    // session gets another.
    openAnew({ played: recording });
    return answered;
  }

  /// Takes one recorded step. What moves is waited for before each picture and
  /// press, and not after each step: a wait has its own condition and limit.
  async function repeat(entry, earlier) {
    const waits = Object.keys(entry).some((key) => /^wait[A-Z]/.test(key));
    const shot = "look" in entry ? shotPath(entry.look) : null;
    const { of, ages = [], passing: wasPassing, seen = [], exploring } = entry;
    const moved = of !== undefined && !sameApp(repo, of, live.old.base);
    const gone = entry.before !== undefined && !fs.existsSync(entry.before);
    const refilled = entry.before !== undefined && entry.seed !== seed;
    const before = moved || gone || refilled ? undefined : entry.before;
    const look = shot === null ? {} : { look: before ? { before: { path: before, ages, passing: wasPassing ?? [], seen } } : {} };
    const result = await step(shot === null ? entry : { shot }, wordsFor(entry), { ...blind, patience: 10, still: !waits, settle: false, compare: !waits, ...look });
    if (shot !== null && result.failed === null) {
      const notBefore = moved ? `it is of ${of.slice(0, 9)}, and this branch has a newer main in it now` : gone ? "its before picture is gone" : refilled ? "it was taken with another version of the sample library" : (entry.notBefore ?? "the recording doesn't say what code it was taken of");
      live.shotsTaken.push({ exploring, name: entry.look || path.basename(shot).replace(/(\.OLD-CODE|\.DOUBTFUL)?\.png$/, ""), file: shot, before, of, ...result.look, wasPassing, notBefore, stepsEdited: entry.after !== madeOf(earlier) });
    }
    return result;
  }

  /// Films the app's window until it is stopped.
  async function startFilm() {
    const { error, window: [x, y] = [] } = await call({ track: true });
    if (error) throw new Error(error);
    const [width, height] = live.size;
    const file = path.join(live.out, "film.mkv");
    const camera = film({ display: app().display, x, y, width, height, file });
    return {
      async stop() {
        const { track = [] } = app().exited ? {} : await call({ track: false });
        return { file, track, ...(await camera.stop()) };
      },
    };
  }

  /// A shot that may not show all of the code on disk says so in its name.
  function shotPath(label) {
    const name = label || `shot-${++live.shots}`;
    const mark = { current: "", edited: ".OLD-CODE", doubtful: ".DOUBTFUL" }[code().state];
    // A picture is never replaced: someone may have its path.
    for (let n = 1; ; n++) {
      const file = path.join(live.out, `${name}${n === 1 ? "" : `-${n}`}${mark}.png`);
      if (!fs.existsSync(file)) return file;
    }
  }

  function code() {
    const edited = [...new Set([...changed(app().builtFrom, builtFrom()), ...changed(live.loaded, sources())])];
    return { state: edited.length > 0 ? "edited" : live.doubts.length > 0 ? "doubtful" : "current", edited, doubts: live.doubts, loadedBy: live.loadedBy };
  }

  const changed = (before, now) => [...new Set([...now.keys(), ...before.keys()])].filter((name) => now.get(name) !== before.get(name));

  /// When each file the app is made from last changed.
  function sources() {
    const times = new Map([["l10n.yaml", fs.statSync(path.join(repo, "l10n.yaml"), { throwIfNoEntry: false })?.mtimeMs]]);
    const packages = path.join(repo, "packages");
    const folders = ["lib", "assets", "shaders", "convex", "third_party/convex_flutter/lib", ...fs.readdirSync(packages).flatMap((name) => ["lib", "assets", "fonts"].map((part) => `packages/${name}/${part}`))];
    for (const folder of folders.map((name) => path.join(repo, name)).filter((name) => fs.existsSync(name))) {
      for (const entry of fs.readdirSync(folder, { recursive: true, withFileTypes: true })) {
        if (!entry.isFile()) continue;
        const file = path.join(entry.parentPath, entry.name);
        // The build writes these from the .arb files beside them.
        if (file.includes("/l10n/generated/") || file.includes("/convex/_generated/") || file.endsWith(".test.ts")) continue;
        times.set(path.relative(repo, file), fs.statSync(file, { throwIfNoEntry: false })?.mtimeMs);
      }
    }
    return times;
  }

  /// Collects what went wrong since the last command, from an app that
  /// answers within [longest].
  async function refresh(longest = 3000) {
    if (live === null || reopening !== null || live.crash !== null || live.stuck !== null || live.broken !== null || app().exited) return;
    const answer = await call({}, { longest });
    if (!("error" in answer)) keep([...answer.earlier, ...answer.errors], between);
  }

  /// Remembers that someone was shown the first [count] errors.
  function shown(count) {
    if (live !== null) live.told = Math.max(live.told, count);
  }

  function status() {
    if (live === null) return reopening === null ? null : { ...last, reopening: true };
    const { account, login, size, errors, crash, broken, stuck, out, log, recording, from } = live;
    const stopped = crash !== null || app().exited;
    const untold = errors.slice(live.told);
    return { account, login, size, code: code(), display: app().display, errors: { count: errors.length, last: errors.slice(-3), untold }, stopped, stuck, crash, broken, out, log, recording, taken: live.taken?.length ?? 0, from, start: live.start, opened: live.opened ?? [], reopening: reopening !== null };
  }

  /// The widget keys that are the same in every clean run: written out in
  /// full, or with nothing but an enum's name or index in them.
  function stableKeys(files) {
    const fixed = new Set();
    const patterns = new Set();
    for (const [name, text] of files) {
      if (!name.startsWith("lib/") || name.startsWith("lib/dev/")) continue;
      for (const [, before, key] of text.matchAll(/(\w*)\b(?:ValueKey(?:<String>)?|(?<!\w)Key)\(\s*(?:'((?:[^'\\$]|\$\{[^}]*\}|\$\w+)*)'|"[^"]*")\s*,?\s*\)/g)) {
        if (key === undefined || before) continue;
        const parts = [...key.matchAll(/\$\{([^}]*)\}|\$(\w+)/g)].map((part) => part[1] ?? part[2]);
        if (parts.length === 0) fixed.add(key);
        else if (parts.every((part) => /\.(name|index)$/.test(part))) {
          patterns.add(key.split(/\$\{[^}]*\}|\$\w+/).map((text) => text.replace(/[^\w]/g, "\\$&")).join("\\w+"));
        }
      }
    }
    return { fixed: [...fixed], patterns: [...patterns] };
  }

  /// The text of every Dart file the app is made from.
  function dartSources() {
    const names = [...sources().keys()].filter((name) => name.endsWith(".dart"));
    return new Map(names.map((name) => [name, fs.readFileSync(path.join(repo, name), "utf8")]));
  }

  /// Starts a new recording from the library as it is now.
  async function forget() {
    await ready();
    const now = await inspect({});
    if (now.problem || now.crash) return now;
    if (now.screen.route !== "library") return { refused: `a replay starts at the library, and this is the ${now.screen.route}`, next: "go back to the library first, then tool/drive/app record" };
    Object.assign(live, { recording: null, taken: null, played: null, openedAt: live.size, from: live.taken === null ? live.from : "here" });
    live.recordings = (live.recordings ?? 0) + 1;
    return { ...status(), notice: now.notice };
  }

  return { up, take, inspect, reload, replay, forget, refresh, shown, status, ended, watch };
}

/// What a player would notice between two looks at the screen.
function changes(before, now) {
  if (!before || !now) return null;
  const names = ({ controls }) => controls.map(({ name }) => name);
  const only = (some, others) => some.filter((name) => !others.includes(name));
  const place = ({ screen }) => [screen.route, screen.strategy?.name, screen.strategy?.page].filter(Boolean).join(" › ");
  // Where the mouse is and what still moves don't count.
  const all = ({ window, ...seen }) => JSON.stringify(seen);
  const changed = {
    nothing: all(before) === all(now),
    closes: now.screen.closes,
    screen: place(before) === place(now) ? null : place(now),
    came: only(names(now), names(before)),
    went: only(names(before), names(now)),
    messages: only(now.messages, before.messages),
    selection: `${before.selection}` === `${now.selection}` ? null : now.selection,
    tool: before.tool === now.tool ? null : now.tool,
    sync: before.sync.status === now.sync.status ? null : now.sync.status,
  };
  return changed;
}

/// How long [step] may take: longer than any step waits by itself, and what
/// it asks to wait on top.
function patience(step) {
  let longest = 330_000;
  JSON.stringify(step, (key, value) => {
    if (/^(wait|soak|seconds)/.test(key) && typeof value === "number") longest += value * 1000;
    return value;
  });
  return longest;
}
