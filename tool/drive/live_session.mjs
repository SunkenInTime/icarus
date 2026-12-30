import fs from "node:fs";
import path from "node:path";

/// Whether [error] fails the step it came with. What the app only logged
/// doesn't.
export const breaks = ({ kind }) => kind !== "report";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/// The daemon's side of tool/drive/app: one app that stays open and takes
/// steps, and what went wrong in it since it opened.
export function liveSession({ repo, load, newRun, settingsFor, app, words }) {
  let live = null;
  let keys = null;

  /// Opens the session signed in, or answers how the open one is.
  async function up({ account, size }) {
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
    keys = stableKeys();
    const { problem, native } = await load(
      { ...settingsFor({ ...run, account: account ?? "player" }), ICARUS_DRIVE_LIVE: "1" },
      { keep: false },
    );
    if (problem !== null) return { problem: `${problem}\n${words()}`, next: "fix it, then tool/drive/app up" };
    live = { ...run, account: account ?? "player", size: size ?? [1600, 900], loaded, errors: [], crash: null, shots: 0 };
    const ready = Date.now() + 60_000;
    while ("error" in (await call({}))) {
      if (app().exited || Date.now() > ready) {
        live = null;
        return { problem: `The app never answered:\n${words()}`, next: "tool/drive/app down, then up again" };
      }
      await sleep(100);
    }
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
      if (failed !== null) {
        const log = live?.log;
        live = null;
        return { problem: `The app opened, but ${failed}`, next: `read ${log}` };
      }
    }
    return { native, ...status() };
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
    const answer = await call({ step: asked, inspect: "all" });
    if ("error" in answer) {
      for (let waited = 0; waited < 3000 && !app().exited; waited += 50) await sleep(50);
      if (!app().exited) return { failed: `the app didn't answer: ${answer.error}`, errors: [], busy: null };
      live.crash = { during: said, words: words() };
      return { failed: "the app stopped", errors: [], busy: null };
    }
    keep(answer.earlier, "between commands");
    const before = live.screen;
    live.screen = answer.inspect;
    return { failed: answer.failed, refused: answer.refused, errors: keep(answer.errors, said), busy: answer.busy, changed: changes(before, answer.inspect) };
  }

  /// What is on screen, by the frozen contract: version 1.
  async function inspect({ texts }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash !== null || app().exited) return { crash: live.crash ?? { during: "nothing", words: words() } };
    const answer = await call({ inspect: texts ? "text" : "all" });
    if ("error" in answer) return { problem: `The app didn't answer: ${answer.error}`, next: "tool/drive/app status" };
    keep(answer.earlier, "between commands");
    const { v, ...screen } = answer.inspect;
    return { v, code: { state: code().state, loadedBy: "restart", doubts: [] }, ...screen, errors: live.errors };
  }

  /// Takes [steps] in order. Stops at the first that fails or breaks
  /// something.
  async function take({ steps }) {
    if (live === null) return { problem: "No live session is up in this checkout.", next: "tool/drive/app up" };
    if (live.crash === null && app().exited) live.crash = { during: "nothing; it stopped between commands", words: words() };
    if (live.crash !== null) return { crash: live.crash, next: "tool/drive/app up" };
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

  /// A shot of older code than the files on disk says so in its name.
  function shotPath(label) {
    const name = label || `shot-${++live.shots}`;
    return path.join(live.out, `${name}${code().state === "current" ? "" : ".OLD-CODE"}.png`);
  }

  function code() {
    const now = sources();
    const edited = [...new Set([...now.keys(), ...live.loaded.keys()])].filter((name) => now.get(name) !== live.loaded.get(name));
    return { state: edited.length === 0 ? "current" : "edited", edited };
  }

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
    const { account, size, errors, crash, out, log } = live;
    const stopped = crash !== null || app().exited;
    return { account, size, code: code(), display: app().display, errors: { count: errors.length, last: errors.slice(-3) }, stopped, crash, out, log };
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

  return { up, take, inspect, refresh, status };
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
