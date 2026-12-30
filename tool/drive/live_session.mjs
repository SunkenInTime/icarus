import fs from "node:fs";
import path from "node:path";

/// Whether [error] fails the step it came with. What the app only logged
/// doesn't.
export const breaks = ({ kind }) => kind !== "report";

const between = "between commands";
const anew = "tool/drive/app down, then up";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/// The daemon's side of tool/drive/app: one app that stays open and takes
/// steps, and what went wrong in it since it opened.
export function liveSession({ repo, load, builtFrom, newRun, settingsFor, app, words }) {
  let live = null;
  let keys = null;
  let known = new Set();

  /// Opens the session signed in, or answers how the open one is.
  async function up({ account, size }) {
    if (live !== null && live.crash === null && !app().exited) {
      if (account !== undefined && account !== live.account) {
        return { problem: `The session here is signed in as ${live.account}.`, next: "tool/drive/app down, then up again" };
      }
      await refresh();
      if (live.stuck !== null) return { problem: live.stuck, next: anew };
      const problem = size === undefined ? null : await resize(size);
      if (problem !== null) return { problem, next: live.crash === null ? "tool/drive/app status" : "tool/drive/app up" };
      return status();
    }
    const run = newRun("-live");
    live = null;
    const loaded = sources();
    keys = stableKeys();
    const { problem, native } = await load(
      { ...settingsFor({ ...run, account: account ?? "player" }), ICARUS_DRIVE_LIVE: "1" },
      { keep: false },
    );
    if (problem !== null) return { problem: `${problem}\n${words()}`, next: "fix it, then tool/drive/app up" };
    live = { ...run, account: account ?? "player", size: null, loaded, errors: [], told: 0, crash: null, stuck: null, shots: 0 };
    const ready = Date.now() + 60_000;
    let first;
    while ("error" in (first = await call({ steps: true }))) {
      if (app().exited || Date.now() > ready) {
        live = null;
        return { problem: `The app never answered:\n${words()}`, next: anew };
      }
      await sleep(100);
    }
    keep([...first.earlier, ...first.errors], "starting");
    known = new Set(["look", ...first.steps]);
    for (const opening of [
      { waitAppReady: 60 },
      // The welcome tour covers a new player's library.
      { tapIcon: "x", optional: true },
      { resize: size ?? [1600, 900] },
      { signIn: true },
      ...(live.account === "player" ? [{ waitText: "Executes", seconds: 30 }] : []),
      { waitStill: 10 },
    ]) {
      const failed = "resize" in opening ? await resize(opening.resize) : (await step(opening)).failed;
      if (failed !== null) {
        const log = live?.log;
        live = null;
        return { problem: `The app opened, but ${failed}`, next: `read ${log}` };
      }
    }
    return { native, ...status() };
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
    const send = (asked) => app().flutter.extension("ext.icarus.drive", { request: JSON.stringify({ keys, ...asked }) });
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
      if (!("error" in answer)) keep([...answer.earlier, ...answer.errors], during, mine);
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

  async function step(asked, said = wordsFor(asked)) {
    const answer = await call({ step: asked, inspect: "all" }, { longest: patience(asked), during: said });
    if ("error" in answer) {
      for (let waited = 0; live.stuck === null && waited < 3000 && !app().exited; waited += 50) await sleep(50);
      if (!app().exited) return { failed: live.stuck ?? `the app didn't answer: ${answer.error}`, errors: [] };
      live.crash = { during: said, words: words() };
      return { failed: "the app stopped", errors: [] };
    }
    keep(answer.earlier, between);
    live.size = answer.size;
    const before = live.screen;
    live.screen = answer.inspect;
    return { failed: answer.failed, skipped: answer.skipped, notes: answer.notes ?? [], errors: keep(answer.errors, said), busy: answer.busy, changed: changes(before, answer.inspect) };
  }

  /// What is on screen, by the frozen contract: version 1.
  async function inspect({ texts }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing; it stopped between commands", words: words() } };
    if (live.stuck !== null) return { problem: live.stuck, next: anew };
    const answer = await call({ inspect: texts ? "text" : "all" });
    if ("error" in answer) return { problem: live.stuck ?? `The app didn't answer: ${answer.error}`, next: live.stuck ? anew : "tool/drive/app status" };
    keep([...answer.earlier, ...answer.errors], between);
    if (answer.inspect === null) return { problem: `The screen couldn't be read: ${live.errors.at(-1).text}`, next: "tool/drive/app look" };
    live.screen = answer.inspect;
    const { v, ...screen } = answer.inspect;
    const untold = live.errors.length - live.told;
    return { v, code: { ...code(), loadedBy: "restart", doubts: [] }, ...screen, errors: live.errors, untold };
  }

  /// Takes [steps] in order. Stops at the first that fails or breaks
  /// something.
  async function take({ steps }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash === null && app().exited) live.crash = { during: "nothing; it stopped between commands", words: words() };
    if (live.crash !== null) return { crash: live.crash, next: "tool/drive/app up" };
    await refresh(20_000);
    if (live.stuck !== null) return { problem: `${live.stuck}. No step was taken.`, next: anew };
    const results = [];
    for (const { step: asked, said: words } of steps) {
      const said = wordsFor(asked, words);
      const begun = Date.now();
      const shot = "look" in asked ? shotPath(asked.look) : null;
      const result = await step(shot === null ? asked : { shot }, said);
      results.push({ said, ...result, shot: shot !== null && result.failed === null ? shot : null, ms: Date.now() - begun });
      if (result.failed !== null || result.errors.some(breaks)) break;
    }
    const now = status();
    const own = new Set(results.flatMap(({ errors }) => errors));
    return { results, earlier: now.errors.untold.filter((error) => !own.has(error)), untried: steps.length - results.length, ...now };
  }

  /// A shot of older code than the files on disk says so in its name.
  function shotPath(label) {
    const name = label || `shot-${++live.shots}`;
    return path.join(live.out, `${name}${code().state === "current" ? "" : ".OLD-CODE"}.png`);
  }

  function code() {
    const changed = (before, now) => [...now.keys(), ...before.keys()].filter((name) => now.get(name) !== before.get(name));
    const edited = [...new Set([...changed(app().builtFrom, builtFrom()), ...changed(live.loaded, sources())])];
    return { state: edited.length === 0 ? "current" : "edited", edited };
  }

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
    if (live === null || live.crash !== null || live.stuck !== null || app().exited) return;
    const answer = await call({}, { longest });
    if (!("error" in answer)) keep([...answer.earlier, ...answer.errors], between);
  }

  /// Remembers that someone was shown the first [count] errors.
  function shown(count) {
    if (live !== null) live.told = Math.max(live.told, count);
  }

  function status() {
    if (live === null) return null;
    const { account, size, errors, crash, stuck, out, log } = live;
    const stopped = crash !== null || app().exited;
    const untold = errors.slice(live.told);
    return { account, size, code: code(), display: app().display, errors: { count: errors.length, last: errors.slice(-3), untold }, stopped, stuck, crash, out, log };
  }

  /// The widget keys that are the same in every clean run: written out in
  /// full, or with nothing but an enum's name or index in them.
  function stableKeys() {
    const fixed = new Set();
    const patterns = new Set();
    for (const name of dartFiles()) {
      const text = fs.readFileSync(path.join(repo, name), "utf8");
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

  const dartFiles = () => [...sources().keys()].filter((name) => name.startsWith("lib/") && name.endsWith(".dart") && !name.startsWith("lib/dev/"));

  return { up, take, inspect, refresh, shown, status };
}

/// What a player would notice between two looks at the screen.
function changes(before, now) {
  if (!before || !now) return null;
  const names = ({ controls }) => controls.map(({ name }) => name);
  const only = (some, others) => some.filter((name) => !others.includes(name));
  const place = ({ screen }) => [screen.route, screen.strategy?.name, screen.strategy?.page].filter(Boolean).join(" › ");
  const changed = {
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
