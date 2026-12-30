import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { reloadDoubts } from "./reload_doubt.mjs";

/// Whether [error] fails the step it came with. What the app only logged
/// doesn't.
export const breaks = ({ kind }) => kind !== "report";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/// The daemon's side of tool/drive/app: one app that stays open and takes
/// steps, and what went wrong in it since it opened.
export function liveSession({ repo, scratch, load, deploy, newRun, settingsFor, app, words }) {
  let live = null;
  let keys = null;

  /// Opens the session signed in, or answers how the open one is.
  async function up({ account, size }) {
    if (live?.broken) return unusable();
    if (live !== null && live.crash === null && !app().exited) {
      if (account !== undefined && account !== live.account) {
        return { problem: `The session here is signed in as ${live.account}.`, next: "tool/drive/app down, then up again" };
      }
      if (size !== undefined) {
        await step({ resize: size });
        live.size = size;
      }
      return { attached: true, ...status() };
    }
    const run = newRun("-live");
    live = null;
    const loaded = sources();
    const atRestart = dartSources();
    keys = stableKeys(atRestart);
    const { problem, native } = await load(
      { ...settingsFor({ ...run, account: account ?? "player" }), ICARUS_DRIVE_LIVE: "1" },
      { keep: false },
    );
    if (problem !== null) return { problem: `${problem}\n${words()}`, next: "fix it, then tool/drive/app up" };
    live = { ...run, account: account ?? "player", size: size ?? [1600, 900], loaded, loadedAtRestart: loaded, atRestart, native: nativeSources(), loadedBy: "start", doubts: [], restarts: 0, errors: [], crash: null, broken: null, shots: 0 };
    const opened = await open();
    if (opened === null) return { native, ...status() };
    live = null;
    return opened;
  }

  /// Waits for a new app, and signs in. Answers what went wrong, or null.
  async function open() {
    const ready = Date.now() + 60_000;
    let first;
    while ("error" in (first = await call({}))) {
      if (app().exited || Date.now() > ready) return { problem: `The app never answered:\n${words()}`, next: "tool/drive/app down, then up again" };
      await sleep(100);
    }
    keep([...first.earlier, ...first.errors], "starting");
    for (const opening of [
      { waitAppReady: 60 },
      // The welcome tour covers a new player's library.
      { tapIcon: "x", optional: true },
      { resize: live.size },
      { signIn: true },
      ...(live.account === "player" ? [{ waitText: "Executes", seconds: 30 }] : []),
      { waitStill: 10 },
    ]) {
      const { failed } = await step(opening);
      if (failed !== null) return { problem: `The app opened, but ${failed}`, next: `read ${live.log}` };
    }
    return null;
  }

  const unusable = () => ({ problem: `The last restart failed, so nothing is running:\n${live.broken}`, next: "fix it, then tool/drive/app reload --restart" });

  /// Loads the edits: into the app as it stands, or with a [restart].
  async function reload({ restart }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing", words: words() } };
    if (live.broken && !restart) return unusable();
    const rebuild = changed(live.native, nativeSources());
    if (rebuild.length > 0) return { refused: `needs a rebuild: ${rebuild.slice(0, 3).join(", ")} changed`, next: "tool/drive/app down, then up. For final proof of a plugin change, delete build/linux/x64/debug in between, or use a new checkout: a build on top of an earlier one can keep the old plugin" };
    const edited = code().edited;
    let deployed;
    try {
      deployed = deploy();
    } catch (error) {
      return { refused: `convex/ doesn't deploy, and nothing was reloaded:\n${String(error.message).slice(-1500)}`, next: "fix it, then reload again" };
    }
    if (!live.broken) {
      const loaded = sources();
      app().output = "";
      const { code: result, message } = await app().flutter.restart({ full: false });
      if (result !== 0 && message === "DevFS synchronization failed") {
        return { refused: `it doesn't compile; the app still runs the previous code\n${words()}`, next: "fix it, then reload again" };
      }
      if (result !== 0 && !restart) {
        return { refused: `Flutter can't put this into a running app; it still runs the previous code\n${message}`, next: "tool/drive/app reload --restart" };
      }
      if (!restart) {
        live.loaded = loaded;
        live.loadedBy = "reload";
        live.doubts = [...reloadDoubts(live.atRestart, dartSources(), scratch), ...assetDoubts(loaded)];
        const { errors, busy } = await step(null, "reload");
        return { edited, deployed, ...status(), fresh: errors, busy };
      }
    }
    return { edited, deployed, ...(await startAgain()) };
  }

  /// Restarts the app on the same device and server.
  async function startAgain() {
    // The library's file is locked to whoever has it open.
    if (!live.broken) await call({ close: true });
    const loaded = sources();
    const atRestart = dartSources();
    live.restarts++;
    live.log = path.join(live.out, `main-${live.restarts + 1}.log`);
    const { problem } = await load({ ...settingsFor(live), ICARUS_DRIVE_LIVE: "1" }, { keep: true });
    if (problem !== null) {
      live.broken = `${problem}\n${words()}`;
      return unusable();
    }
    keys = stableKeys(atRestart);
    Object.assign(live, { loaded, loadedAtRestart: loaded, atRestart, loadedBy: "restart", doubts: [], broken: null, screen: undefined });
    const before = live.errors.length;
    const opened = await open();
    if (opened !== null) {
      live.broken = opened.problem;
      return opened;
    }
    return { ...status(), fresh: live.errors.slice(before), busy: null };
  }

  /// Assets the app has read may still be in its memory.
  function assetDoubts(now) {
    return changed(live.loadedAtRestart, now)
      .filter((file) => file.startsWith("assets/"))
      .map((file) => ({ file, line: 1, why: "an asset the app may have in memory" }));
  }

  async function call(request) {
    const answer = await app().flutter.extension("ext.icarus.drive", { request: JSON.stringify({ keys, ...request }) });
    return "error" in answer ? answer : answer.result;
  }

  /// Numbers [errors] for the whole session.
  function keep(errors, during) {
    return errors.map((error) => {
      const kept = { n: live.errors.length + 1, ...error, during };
      live.errors.push(kept);
      return kept;
    });
  }

  async function step(asked, said = JSON.stringify(asked)) {
    const answer = await call({ ...(asked === null ? { settle: true } : { step: asked }), inspect: "all" });
    if ("error" in answer) {
      for (let waited = 0; waited < 3000 && !app().exited; waited += 50) await sleep(50);
      if (!app().exited) return { failed: `the app didn't answer: ${answer.error}`, errors: [], busy: null };
      live.crash = { during: said, words: words() };
      return { failed: "the app stopped", errors: [], busy: null };
    }
    // What came before the answer to a reload came from the reload.
    const own = asked === null ? keep(answer.earlier, said) : [];
    if (asked !== null) keep(answer.earlier, "between commands");
    const before = live.screen;
    live.screen = answer.inspect;
    return { failed: answer.failed, refused: answer.refused, errors: [...own, ...keep(answer.errors, said)], busy: answer.busy, changed: changes(before, answer.inspect) };
  }

  /// What is on screen, by the frozen contract: version 1.
  async function inspect({ texts }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing", words: words() } };
    if (live.broken) return unusable();
    const answer = await call({ inspect: texts ? "text" : "all" });
    if ("error" in answer) return { problem: `The app didn't answer: ${answer.error}`, next: "tool/drive/app status" };
    keep(answer.earlier, "between commands");
    const { v, ...screen } = answer.inspect;
    return { v, code: { loadedBy: live.loadedBy, ...code() }, ...screen, errors: live.errors };
  }

  /// Takes [steps] in order. Stops at the first that fails or breaks
  /// something.
  async function take({ steps }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash === null && app().exited) live.crash = { during: "nothing; it stopped between commands", words: words() };
    if (live.crash !== null) return { crash: live.crash, next: "tool/drive/app up" };
    if (live.broken) return unusable();
    const results = [];
    for (const { step: asked, said } of steps) {
      const begun = Date.now();
      const shot = "look" in asked ? shotPath(asked.look) : null;
      const result = await step(shot === null ? asked : { shot }, said);
      // A refused step may hold a password.
      results.push({ said: result.refused ? Object.keys(asked)[0] : said, ...result, shot: shot !== null && result.failed === null ? shot : null, ms: Date.now() - begun });
      if (result.failed !== null || result.errors.some(breaks)) break;
    }
    return { results, untried: steps.length - results.length, ...status() };
  }

  /// A shot that may not show all of the code on disk says so in its name.
  function shotPath(label) {
    const name = label || `shot-${++live.shots}`;
    const mark = { current: "", edited: ".OLD-CODE", doubtful: ".DOUBTFUL" }[code().state];
    return path.join(live.out, `${name}${mark}.png`);
  }

  function code() {
    const edited = changed(live.loaded, sources());
    return { state: edited.length > 0 ? "edited" : live.doubts.length > 0 ? "doubtful" : "current", edited, doubts: live.doubts };
  }

  const changed = (before, now) => [...new Set([...now.keys(), ...before.keys()])].filter((name) => now.get(name) !== before.get(name));

  /// When each file the app is made from last changed.
  function sources() {
    const times = new Map();
    const packages = path.join(repo, "packages");
    const folders = ["lib", "assets", "shaders", "convex", "third_party/convex_flutter/lib", ...fs.readdirSync(packages).map((name) => `packages/${name}/lib`)];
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

  /// Collects what went wrong since the last command. An app too stuck to say
  /// doesn't hold up whoever asked.
  async function refresh() {
    if (live === null || live.crash !== null || app().exited) return;
    const told = call({}).then((answer) => {
      if (live !== null && !("error" in answer)) keep([...answer.earlier, ...answer.errors], "between commands");
    });
    await Promise.race([told, sleep(1000)]);
  }

  function status() {
    if (live === null) return null;
    const { account, size, errors, crash, broken, out, log } = live;
    const stopped = crash !== null || app().exited;
    return { account, size, code: code(), display: app().display, errors: { count: errors.length, last: errors.slice(-3) }, stopped, crash, broken, out, log };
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

  /// What the files hold that only a new build picks up.
  function nativeSources() {
    const holds = new Map();
    const packages = fs.readdirSync(path.join(repo, "packages"));
    const roots = ["pubspec.yaml", "pubspec.lock", "linux", "native", "third_party", ...packages.flatMap((name) => ["linux", "hook", "pubspec.yaml"].map((part) => `packages/${name}/${part}`))];
    const visit = (name) => {
      const stat = fs.lstatSync(path.join(repo, name), { throwIfNoEntry: false });
      if (stat?.isFile() && !name.endsWith(".dart")) holds.set(name, createHash("sha256").update(fs.readFileSync(path.join(repo, name))).digest("hex"));
      if (!stat?.isDirectory() || ["ephemeral", "target", "build", ".dart_tool"].includes(path.basename(name))) return;
      for (const entry of fs.readdirSync(path.join(repo, name))) visit(`${name}/${entry}`);
    };
    roots.forEach(visit);
    return holds;
  }

  return { up, take, inspect, reload, refresh, status };
}

/// What a player would notice between two looks at the screen.
function changes(before, now) {
  if (before === undefined) return null;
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
