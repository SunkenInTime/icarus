#!/usr/bin/env node
// Icarus signed in, on this machine alone. See usage below.

import { execFileSync, spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { deploy, setEnvironment, startBackend } from "../convex_cost/lib/backend.mjs";
import { elementAdds, seeded } from "../convex_cost/lib/content.mjs";
import { makeIssuer, makeProject, mintToken } from "../convex_cost/lib/local_auth.mjs";
import { followFlutter, partly } from "./flutter_machine.mjs";
import { flutterCommand } from "./flutter_sdk.mjs";
import { liveSession } from "./live_session.mjs";
import { comparedWithMain } from "./pictures.mjs";
import { nativeBuild, nativeSources } from "./native_build.mjs";

const usage = `
Runs Icarus signed in to a throwaway server on this machine (Linux only). It
needs no secrets, test accounts or preview, and never touches dev or
production. The app stays open between runs, so a run after an edit takes
seconds. A first start borrows the app's native program from another checkout
when their native sources are the same.

  node tool/drive/local.mjs run [SCRIPT] [--account NAME] [--keep] [--timeout S]
  node tool/drive/local.mjs status
  node tool/drive/local.mjs down

run     Loads your edits and plays a driver script (default
        scripts/signed-in.json: sign in, open a strategy, a shot of each).
        Starts everything first when it isn't up. Changes in convex/ are
        deployed before the script plays.
        --account NAME signs in as someone else; any name works, and a new
        one has an empty library. The default, player, has the library
        seedLibrary makes. A {"signIn": "second"} step signs in as "second".
        Each run starts with nothing stored on the device. --keep starts
        with what the last run left there, until down.
        Exits 0 when the script ends CLEAN, 1 when it doesn't.
status  Says whether it is up and which build it runs. Look here first when a
        run surprises you.
down    Stops what it started. Logs and shots stay in build/drive-local/runs.

After changing a plugin, native code or pubspec.yaml: down, then run. It holds
about 3.5 GB of memory, so it goes down by itself after 20 minutes without a
run. Everything the server holds goes with it.
`;

export const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const homeOf = (checkout) => path.join(checkout, "build", "drive-local");
const home = homeOf(repo);
const stateFile = path.join(home, "state.json");
const daemonLog = path.join(home, "daemon.log");
const appLog = path.join(home, "app.log");
const next = path.join(home, "next.json");
// The server's data and what the app stores. All of it is throwaway, so it
// stays in memory, where another job's disk work can't hold it up.
const memory = "/dev/shm";
const scratch = `${memory}/icarus-drive-local-${createHash("sha256").update(repo).digest("hex").slice(0, 12)}`;
// Flutter writes the app here for every run, about 540 MB, and leaves it when
// it is killed. In memory a restart is twice as fast; on disk when memory is
// short.
const temporary = path.join(home, "tmp");
const temporaryInMemory = path.join(scratch, "tmp");
const store = path.join(scratch, "store");
const session = path.join(scratch, "session.json");
const bucket = "pictures";
const idleLimit = 20 * 60 * 1000;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// ---- The commands ----

function readState(checkout = repo) {
  try {
    return JSON.parse(fs.readFileSync(path.join(homeOf(checkout), "state.json"), "utf8"));
  } catch {
    return null;
  }
}

/// Asks the daemon running in [checkout]; null when there is none. A refusal
/// is thrown, with the answer's status. One that doesn't know the secret
/// belongs to another checkout, and got the port after this one's was killed.
export async function ask(what, body = {}, checkout = repo) {
  const state = readState(checkout);
  if (state === null) return null;
  return new Promise((resolve, reject) => {
    const request = http.request(
      { host: "127.0.0.1", port: state.port, path: `/control/${what}`, method: "POST", headers: { "x-control": state.secret } },
      (response) => {
        let text = "";
        response.on("data", (chunk) => (text += chunk));
        response.on("end", () => (response.statusCode === 200 ? resolve(JSON.parse(text)) : response.statusCode === 403 ? resolve(null) : reject(Object.assign(new Error(JSON.parse(text)), { status: response.statusCode }))));
      },
    );
    request.on("error", (error) => (error.code === "ECONNREFUSED" ? resolve(null) : reject(error)));
    request.end(JSON.stringify(body));
  });
}

async function run(args) {
  const signedIn = path.join(repo, "tool/drive/scripts/signed-in.json");
  const options = { script: signedIn, account: "player", keep: false, timeout: 300 };
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--keep") options.keep = true;
    else if (args[i] === "--account") options.account = args[++i];
    else if (args[i] === "--timeout") options.timeout = Number(args[++i]);
    else if (args[i].startsWith("--")) throw new Error(`No option ${args[i]}`);
    else options.script = path.resolve(args[i]);
  }
  if (options.script === signedIn && options.account !== "player") {
    throw new Error("signed-in.json opens a strategy only player has; give --account a script of its own.");
  }
  JSON.parse(fs.readFileSync(options.script, "utf8"));
  const started = Date.now();
  if ((await ask("status")) === null) await start();
  const result = await ask("run", options);
  if (result === null) throw new Error(`It went down; see ${daemonLog}`);
  if (result.native) console.log(result.native);
  for (const line of result.lines) console.log(line);
  for (const shot of result.shots) console.log(`shot ${shot}`);
  console.log(`log  ${result.log}`);
  console.log(`${result.clean ? "CLEAN" : "PROBLEMS"} in ${((Date.now() - started) / 1000).toFixed(1)} s (${result.timing})`);
  return result.clean ? 0 : 1;
}

export async function start() {
  if (process.platform !== "linux") throw new Error("local.mjs runs on Linux only.");
  if (!fs.existsSync(path.join(repo, "node_modules/convex"))) throw new Error("Run npm ci first.");
  stopLeftovers();
  fs.mkdirSync(home, { recursive: true });
  fs.mkdirSync(scratch, { mode: 0o700 });
  const log = fs.openSync(daemonLog, "w");
  const child = spawn(process.execPath, [fileURLToPath(import.meta.url), "serve"], {
    detached: true,
    stdio: ["ignore", log, log],
    env: { ...process.env, ICARUS_DRIVE_NEXT: next },
  });
  child.unref();
  console.log(`Starting the server and the app.${fs.existsSync(path.join(repo, "build/flutter_assets")) ? "" : " A checkout's first start builds the app, which can take minutes."}`);
  while ((await ask("status")) === null) {
    if (child.exitCode !== null) throw new Error(`It did not start:\n${fs.readFileSync(daemonLog, "utf8").slice(-3000)}`);
    await sleep(200);
  }
}

async function status() {
  const now = await ask("status");
  console.log(now === null ? "down" : JSON.stringify(now, null, 2));
  return now === null ? 1 : 0;
}

export async function down() {
  const pid = readState()?.daemon;
  if ((await ask("down")) !== null) while (alive(pid)) await sleep(100);
  stopLeftovers();
  console.log("down");
}

function alive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

/// Stops what a daemon that was killed left running. The daemon marks its
/// environment, and everything it starts inherits the mark, which names this
/// checkout.
function stopLeftovers() {
  for (const pid of fs.readdirSync("/proc").filter((name) => /^\d+$/.test(name))) {
    try {
      if (!fs.readFileSync(`/proc/${pid}/environ`, "utf8").split("\0").includes(`ICARUS_DRIVE_NEXT=${next}`)) continue;
      // Killed outright, Xvfb leaves its lock and socket in /tmp.
      const screen = path.basename(fs.readlinkSync(`/proc/${pid}/exe`)) === "Xvfb";
      process.kill(Number(pid), screen ? "SIGTERM" : "SIGKILL");
    } catch {
      // Someone else's process, or one that just ended.
    }
  }
  clear();
}

/// Removes what only a running daemon needs.
function clear() {
  for (const folder of [scratch, temporary]) fs.rmSync(folder, { recursive: true, force: true, maxRetries: 5 });
  fs.rmSync(stateFile, { force: true });
}

/// Frees the memory of daemons that were killed, in any checkout.
function clearOthers() {
  for (const name of fs.readdirSync(memory).filter((name) => name.startsWith("icarus-drive-local-"))) {
    const folder = path.join(memory, name);
    try {
      const owner = fs.readFileSync(path.join(folder, "owner"), "utf8");
      if (!alive(Number(owner))) fs.rmSync(folder, { recursive: true, force: true });
    } catch {
      // From before daemons left their name, or just being made or removed.
    }
  }
}

/// Whether Flutter's files fit in memory next to a session, which holds about
/// 3.5 GB, and leave something for whatever else runs here.
function memoryToSpare() {
  const free = Number(/MemAvailable:\s+(\d+)/.exec(fs.readFileSync("/proc/meminfo", "utf8"))[1]) * 1024;
  const { bavail, bsize } = fs.statfsSync(memory);
  return free > 8e9 && bavail * bsize > 2e9;
}

// ---- The daemon ----

async function serve() {
  const started = Date.now();
  const port = await freePorts();
  const backendPort = port + 1;
  const secret = randomBytes(16).toString("hex");
  const issuer = makeIssuer("https://local.icarus.invalid");
  process.env.TMPDIR = scratch;
  fs.writeFileSync(path.join(scratch, "owner"), String(process.pid));
  clearOthers();
  const project = path.join(scratch, "project");
  const children = [];
  const objects = new Map();
  let backend = null;
  let app = null;
  let busy = null;
  let lastUse = Date.now();
  let deployed = "";
  // Whether what the server runs is another code than main's.
  let serverDiffers = false;
  // The next new accounts, filled while nobody waits for them.
  const spares = [];
  let lastRun = null;

  function launch(program, args, options = {}) {
    const child = spawn(program, args, {
      cwd: repo,
      detached: true,
      stdio: ["pipe", "pipe", "pipe"],
      ...options,
      env: { ...process.env, ...options.env },
    });
    children.push(child);
    return child;
  }

  let stopping = false;
  async function stop() {
    stopping = true;
    for (const child of children) {
      try {
        process.kill(-child.pid, "SIGTERM");
      } catch {}
    }
    await Promise.race([Promise.all(children.map((c) => c.exitCode ?? c.signalCode ?? new Promise((r) => c.once("exit", r)))), sleep(5000)]);
    for (const child of children) {
      try {
        process.kill(-child.pid, "SIGKILL");
      } catch {}
    }
    // It waits for good when something else ended the server.
    await Promise.race([backend?.stop(), sleep(3000)]);
    clear();
    process.exit(0);
  }
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
  setInterval(() => busy === null && Date.now() - lastUse > idleLimit && stop(), 60_000);
  const index = path.resolve(repo, execFileSync("git", ["-C", repo, "rev-parse", "--git-path", "index"], { encoding: "utf8" }).trim());
  setInterval(() => busy === null && live.watch(index), 500);

  // ---- Server ----

  function deployIfChanged() {
    const now = fingerprint(path.join(repo, "convex"));
    if (now === deployed) return false;
    // Asked before and after the files are copied: one can be saved just then.
    const differs = () => comparedWithMain(repo).changed?.some((name) => name.startsWith("convex/")) ?? true;
    const before = differs();
    makeProject({ repoDir: repo, workDir: project, issuer });
    serverDiffers = before || differs();
    deploy({ url: backend.url, adminKey: backend.adminKey, projectDir: project });
    deployed = now;
    // Also those still being filled: the rest would come from this code.
    spares.length = 0;
    return true;
  }

  const serverReady = (async () => {
    fs.mkdirSync(project, { recursive: true });
    backend = await startBackend({ port: backendPort });
    await setEnvironment({
      backend,
      values: {
        R2_ACCOUNT_ID: "local",
        R2_BUCKET: bucket,
        R2_ACCESS_KEY_ID: "local",
        R2_SECRET_ACCESS_KEY: "local",
        R2_S3_ENDPOINT: `http://127.0.0.1:${port}`,
        R2_PUBLIC_BASE_URL: `http://127.0.0.1:${port}/${bucket}`,
      },
    });
    deployIfChanged();
    await seedLibrary(backend, issuer);
    console.log(`server ready after ${Date.now() - started} ms`);
  })();

  // ---- App ----

  function startApp() {
    for (const folder of [temporary, temporaryInMemory]) fs.rmSync(folder, { recursive: true, force: true });
    const files = memoryToSpare() ? temporaryInMemory : temporary;
    fs.mkdirSync(files, { recursive: true });
    const flutter = flutterCommand(repo);
    const log = fs.createWriteStream(appLog);
    const screen = launch("Xvfb", ["-displayfd", "1", "-screen", "0", "2560x1440x24", "-nolisten", "tcp", "-noreset"]);
    const instance = { output: "", exited: false };
    // Before the app has a screen, the screen ending is the app ending.
    const screenEnded = (why) => {
      if (instance.process !== undefined || instance.exited) return;
      instance.output += `Xvfb did not start (${why}). Install it with: sudo apt-get install -y xvfb`;
      instance.exited = true;
    };
    screen.once("error", (error) => screenEnded(error.message));
    screen.once("exit", (code) => screenEnded(`exit ${code}`));
    const text = (chunk) => {
      instance.output += chunk;
      log.write(chunk);
    };
    const ended = () => {
      instance.exited = true;
      fs.rmSync(files, { recursive: true, force: true });
      if (!stopping) live.ended();
      try {
        process.kill(-screen.pid, "SIGTERM");
      } catch {}
    };
    screen.stdout.once("data", (number) => {
      startOn(`:${String(number).trim()}`).catch((error) => {
        text(`${error.stack}\n`);
        ended();
      });
    });
    return instance;

    async function startOn(display) {
      const env = {
        TMPDIR: files,
        // flutter is a bash script, and bash runs this file before any
        // script. An agent's machine can use it to set DISPLAY again.
        BASH_ENV: undefined,
        DISPLAY: display,
        GDK_BACKEND: "x11",
        WAYLAND_DISPLAY: "",
        NO_AT_BRIDGE: "1",
        XDG_DATA_HOME: path.join(home, "home/data"),
        XDG_CONFIG_HOME: process.env.XDG_CONFIG_HOME,
        ICARUS_DRIVE_SESSION: session,
      };
      const defines = [
        "ICARUS_DRIVE=true",
        "ICARUS_CLOUD_ENVIRONMENT=development",
        `ICARUS_CONVEX_DEPLOYMENT_URL=http://127.0.0.1:${backendPort}`,
        "ICARUS_CONVEX_CLIENT_ID=dev:local-1",
        `ICARUS_DRIVE_AUTH_URL=http://127.0.0.1:${port}`,
      ];
      const run = (program, args, { quiet = false } = {}) =>
        new Promise((resolve) => {
          const child = launch(program, args, { env });
          let printed = "";
          for (const stream of [child.stdout, child.stderr]) {
            stream.setEncoding("utf8").on("data", (chunk) => (quiet ? (printed += chunk) : text(chunk)));
          }
          child.once("error", () => {
            children.splice(children.indexOf(child), 1);
            resolve({ code: 127, text: "" });
          });
          child.once("close", (code) => resolve({ code, text: printed }));
        });
      // An edit made while it builds may have missed the build.
      instance.builtFrom = builtFrom();
      const native = await nativeBuild({ repo, home, flutter, defines, run });
      if (native === null) return ended();
      // Getting the packages may have brought it up to date with pubspec.yaml.
      instance.builtFrom.set("pubspec.lock", builtFrom().get("pubspec.lock"));
      instance.native = native.said;
      instance.display = display;
      const child = launch(
        flutter[0],
        [
          ...flutter.slice(1),
          "run",
          "--machine",
          ...native.args,
          "--device-id=linux",
          "--debug",
          ...defines.map((define) => `--dart-define=${define}`),
          `--dart-entrypoint-args=--hive-store-dir=${store}`,
        ],
        { env },
      );
      instance.process = child;
      const began = Date.now();
      instance.flutter = followFlutter(child, {
        onText: text,
        onStarted: () => (instance.loading = [began, Date.now()]) && native.started?.().catch((error) => console.error("native build not stored:", error)),
        onStop: () => {
          try {
            process.kill(-child.pid, "SIGTERM");
          } catch {}
        },
      });
      const { restart } = instance.flutter;
      instance.flutter.restart = async (options) => {
        const began = Date.now();
        const done = await restart(options);
        instance.loading = [instance.loading?.[0] ?? began, Date.now()];
        return done;
      };
      child.once("exit", ended);
    }
  }

  /// Marks what was saved during the last loads as saved now. Flutter looks for
  /// changed files and notes the time only after that, so it would never load
  /// one saved in between.
  function markMissed() {
    const [from, to] = app?.loading ?? [];
    if (from === undefined) return;
    app.loading = undefined;
    // Not quite now, so that it is before the load that comes next.
    const now = new Date(Date.now() - 50);
    const inside = fs.realpathSync(repo) + path.sep;
    for (const folder of ["lib", "third_party/convex_flutter/lib", ...fs.readdirSync(path.join(repo, "packages")).map((name) => `packages/${name}/lib`)]) {
      if (!fs.existsSync(path.join(repo, folder))) continue;
      for (const entry of fs.readdirSync(path.join(repo, folder), { recursive: true, withFileTypes: true })) {
        const file = path.join(entry.parentPath, entry.name);
        // Flutter writes these during a load. Marked, it would make them again
        // at the next one, and so on.
        if (file.includes("/l10n/generated/")) continue;
        const saved = entry.isFile() && file.endsWith(".dart") ? fs.statSync(file, { throwIfNoEntry: false })?.mtimeMs : undefined;
        // A file system's clock can be a few milliseconds behind.
        if (saved >= from - 10 && saved <= to && fs.realpathSync(file).startsWith(inside)) fs.utimesSync(file, now, now);
      }
    }
  }

  /// What the files hold that only a new build picks up.
  function builtFrom() {
    return nativeSources(repo, ["pubspec.yaml"]);
  }

  /// What the app left on the device after the welcome tour and a sign-in, and
  /// the [code] that did. It holds tokens for the server here, so it is never
  /// written anywhere but to the device.
  let returning = null;
  function keepDevice(code) {
    const preferences = path.join(store, "app_preferences_box.hive");
    if (fs.existsSync(preferences) && fs.existsSync(session)) returning = { code, preferences: fs.readFileSync(preferences), session: JSON.parse(fs.readFileSync(session, "utf8")) };
  }

  /// Leaves the device as someone does who closed the tour, signed in to
  /// [login] and quit: the app's own files, with that account's tokens.
  function signInOnDevice(login) {
    const email = emailOf(login);
    const answer = signInAnswer(issuer, email);
    fs.mkdirSync(store, { recursive: true });
    fs.writeFileSync(path.join(store, "app_preferences_box.hive"), returning.preferences, { mode: 0o600 });
    fs.writeFileSync(session, JSON.stringify({ ...returning.session, ...answer, expires_at: Math.floor(Date.now() / 1000) + answer.expires_in, user: { ...returning.session.user, ...answer.user } }), { mode: 0o600 });
  }

  /// Starts the app, or restarts it with the edits, on [settings]: on an empty
  /// device unless it is to [keep] what is there or start [signedIn] as someone.
  /// Answers why it couldn't, or null.
  async function load(settings, { keep, signedIn, lap = () => {} }) {
    const begun = Date.now();
    fs.writeFileSync(next, JSON.stringify(settings));
    const cold = app === null || app.exited;
    if (!keep) {
      fs.rmSync(store, { recursive: true, force: true });
      fs.rmSync(session, { force: true });
      if (signedIn) signInOnDevice(signedIn);
    }
    if (cold) app = startApp();
    try {
      await serverReady;
    } catch (error) {
      // Nothing to keep: the next run starts over with the edit that fixes it.
      setTimeout(stop, 100);
      throw error;
    }
    if (deployIfChanged()) lap("convex deploy", begun);
    const loading = Date.now();
    let restarted = null;
    if (!cold) {
      app.output = "";
      app.flutter.restart().then((answer) => (restarted = answer));
    }
    let problem = null;
    while (problem === null && !(cold ? app.flutter?.started : restarted?.code === 0)) {
      if (restarted !== null) {
        problem =
          restarted.message === "DevFS synchronization failed"
            ? "Your edit doesn't compile:"
            : restarted.message === partly
              ? "Flutter couldn't load all of your edits:"
              : `Flutter couldn't restart the app: ${restarted.message.split("\n")[0]}`;
      } else if (app.exited) problem = "The app stopped:";
      else if (!cold && Date.now() - loading > 180_000) problem = "The app isn't answering; down, then start again:";
      await sleep(10);
    }
    if (problem === null) lap(cold ? "app start" : "reload", loading);
    return { problem, native: cold ? app.native : undefined };
  }

  const settingsFor = ({ id, out, log, account }) => ({
    ICARUS_DRIVE_RUN: id,
    ICARUS_DRIVE_OUT: out,
    ICARUS_DRIVE_LOG: log,
    ICARUS_DRIVE_SIGNALS: path.join(out, "signals"),
    ICARUS_DRIVE_EMAIL: emailOf(account),
    ICARUS_DRIVE_PASSWORD: "local",
    ICARUS_DRIVE_EMAIL_2: emailOf("second"),
    ICARUS_DRIVE_PASSWORD_2: "local",
  });

  /// A new folder for one run's log and shots.
  function newRun(suffix = "") {
    const id = randomBytes(4).toString("hex");
    const out = path.join(home, "runs", `${new Date().toISOString().slice(0, 19).replaceAll(":", "")}-${id}${suffix}`);
    fs.mkdirSync(path.join(out, "signals"), { recursive: true });
    return { id, out, log: path.join(out, "main.log") };
  }

  /// The accounts anyone has signed in to, whose libraries may have changed.
  const used = new Set();
  function firstUse(login) {
    const first = !used.has(login);
    used.add(login);
    return first;
  }

  /// A new account, by its login, which is [filled] with the library
  /// [account] starts with while the app starts.
  let copies = 1;
  function freshCopy(account) {
    const ready = account === "player" ? spares.shift() : undefined;
    // An account that other server code made would hide what this code does. What
    // is put in it can't have changed: that is this launcher's own code.
    return ready?.fits() ? ready : makeCopy(account);
  }

  /// Fills the next new accounts while nobody waits for them, one for a replay
  /// and one for the session after it, with the server as it is: edits get there
  /// only when somebody asks for something.
  async function prepareCopy() {
    try {
      await fillSpares();
    } catch {
      // A file in convex/ went away while git was changing them. Whoever needs an
      // account next fills one.
    }
  }

  async function fillSpares() {
    while (spares.length < 2 && fingerprint(path.join(repo, "convex")) === deployed) {
      const made = makeCopy("player", { deploys: false });
      spares.push(made);
      if (await made.filled.then(() => true, () => false)) continue;
      if (spares.includes(made)) spares.splice(spares.indexOf(made), 1);
      return;
    }
  }

  function makeCopy(account, { deploys = true } = {}) {
    const n = ++copies;
    const login = `${account}+${n}`;
    // The server code that fills it, and whether that is still the code here.
    let server = null;
    const fits = () => server === fingerprint(path.join(repo, "convex"));
    const fill = async () => {
      await serverReady;
      if (deploys) deployIfChanged();
      server = deployed;
      if (account === "player") await seedLibrary(backend, issuer, login, n);
    };
    const filled = fill();
    // Whoever waits for it hears of a failure.
    filled.catch(() => {});
    return { login, filled, fits };
  }

  function newestRecording() {
    const runs = path.join(home, "runs");
    const found = fs.existsSync(runs) ? fs.readdirSync(runs).flatMap((run) => fs.readdirSync(path.join(runs, run)).filter((name) => /^recording(-\d+)?\.json$/.test(name)).map((name) => path.join(runs, run, name))) : [];
    return found.map((file) => [fs.statSync(file).mtimeMs, file]).sort(([a], [b]) => b - a)[0]?.[1] ?? null;
  }

  const live = liveSession({ repo, scratch, load, markMissed, builtFrom, deploy: () => deployIfChanged(), serverDiffers: () => serverDiffers, newRun, settingsFor, firstUse, freshCopy, newestRecording, seed: fingerprint(path.join(repo, "tool/convex_cost/lib")) + createHash("sha256").update(fs.readFileSync(fileURLToPath(import.meta.url))).digest("hex").slice(0, 12), prepareCopy, isUsed: (login) => used.has(login), keepDevice, keptFrom: () => returning?.code ?? null, app: () => app, words: () => appWords(app.output) });

  async function play({ script, account, keep, timeout }) {
    const begun = Date.now();
    const timing = [];
    const lap = (what, since) => timing.push(`${what} ${((Date.now() - since) / 1000).toFixed(1)} s`);
    const { id, out, log } = newRun();
    firstUse(account);
    const settings = { ...settingsFor({ id, out, log, account }), ICARUS_DRIVE_SCRIPT: script };
    markMissed();
    let { problem, native } = await load(settings, { keep, lap });
    const deadline = Date.now() + timeout * 1000;
    const lines = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8").split("\n") : []);
    const summary = () => lines().find((line) => / SUMMARY /.test(line));
    let timedOut = false;
    while (summary() === undefined && problem === null) {
      if (app.exited) problem = "The app stopped:";
      else if (Date.now() > deadline) {
        timedOut = true;
        problem = `No SUMMARY after ${timeout} s; the last lines:`;
      }
      await sleep(50);
    }
    lap("total", begun);
    const end = summary();
    return {
      clean: end !== undefined && end.endsWith(" CLEAN"),
      lines: [
        // REPORT ERROR doesn't fail a run, but the app usually shows it.
        ...lines()
          .filter((line) => / (FAIL|FLUTTER-ERROR|MISPLACED|REPORT ERROR) /.test(line))
          .map((line) => line.slice(0, 600)),
        ...(problem === null ? [end] : [problem, ...(timedOut ? lines().slice(-6) : [appWords(app.output)])]),
      ],
      shots: fs.readdirSync(out).filter((name) => name.endsWith(".png")).map((name) => path.join(out, name)),
      log,
      native,
      timing: timing.join(", "),
    };
  }

  // ---- Sign-in, pictures and control, on one port ----

  const server = http.createServer(async (request, response) => {
    const url = new URL(request.url, "http://127.0.0.1");
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    const reply = (code, value) => {
      response.writeHead(code, { "content-type": "application/json" });
      response.end(value === undefined ? "" : JSON.stringify(value));
    };
    /// Replies to someone who shows the errors in [value]. They don't count
    /// as shown when that command was killed before it got the answer.
    const replyShown = (value) => {
      const { count, length } = value.errors ?? value.live?.errors ?? { count: 0 };
      response.once("finish", () => live.shown(count ?? length));
      reply(200, value);
    };
    try {
      if (url.pathname.startsWith("/control/")) {
        if (request.headers["x-control"] !== secret) return reply(403, "not yours");
        const what = url.pathname.slice("/control/".length);
        if (what !== "status") lastUse = Date.now();
        if (what === "status") {
          const { tell } = JSON.parse(body);
          if (busy === null) await live.refresh();
          return (tell === true && busy === null ? replyShown : (value) => reply(200, value))({
            up: true,
            checkout: repo,
            app: app === null ? "not started" : app.exited ? "stopped; the next run starts it" : "running",
            busy: busy !== null,
            running: busy,
            idleSeconds: Math.round((Date.now() - lastUse) / 1000),
            live: live.status(),
            convexDeployed: deployed === fingerprint(path.join(repo, "convex")) ? "current" : "older than convex/; the next run deploys it",
            lastRun,
            logs: { app: appLog, server: daemonLog },
          });
        }
        if (what === "down") {
          reply(200, {});
          return void stop();
        }
        if (busy !== null) return reply(409, `Another command is running in this checkout: ${busy}`);
        if (what === "run" && live.status() !== null) {
          return reply(423, "A live session is up in this checkout. Use tool/drive/app, or end it with tool/drive/app down.");
        }
        const asked = JSON.parse(body);
        busy = asked.said ?? what;
        try {
          if (what === "up") return replyShown(await live.up(asked));
          if (what === "do") return replyShown(await live.take(asked));
          if (what === "reload") return replyShown(await live.reload(asked));
          if (what === "replay") return replyShown(await live.replay(asked));
          if (what === "record") return reply(200, await live.forget());
          if (what === "inspect") return replyShown(await live.inspect(asked));
          const result = await play(asked);
          lastRun = { log: result.log, clean: result.clean };
          return reply(200, result);
        } finally {
          busy = null;
          lastUse = Date.now();
        }
      }
      if (url.pathname.startsWith(`/${bucket}/`)) return pictures(request, response, url.pathname, body, objects);
      return signInServer(request, url, body, issuer, reply);
    } catch (error) {
      console.error(error);
      reply(500, error.message ?? String(error));
    }
  });
  await new Promise((resolve) => server.listen(port, "127.0.0.1", resolve));
  fs.writeFileSync(stateFile, JSON.stringify({ daemon: process.pid, port, secret }), { mode: 0o600 });
  serverReady.catch((error) => console.error(error));
}

/// Three ports in a row: this one, the backend and its site proxy. They come
/// from the checkout's path, so they stay the same between starts and the
/// built app, which holds them, is still good.
async function freePorts() {
  const from = createHash("sha256").update(repo).digest().readUInt32BE() % 3000;
  for (let i = 0; i < 3000; i++) {
    const port = 20000 + ((from + i) % 3000) * 4;
    const free = await Promise.all([port, port + 1, port + 2].map(isFree));
    if (free.every(Boolean)) return port;
  }
  throw new Error("No free ports");
}

const isFree = (port) =>
  new Promise((resolve) => {
    const probe = net.createServer().once("error", () => resolve(false));
    probe.listen(port, "127.0.0.1", () => probe.close(() => resolve(true)));
  });

/// The end of what flutter and the app printed, without the Convex client's
/// own chatter.
const appWords = (output) =>
  output
    .split("\n")
    .filter((line) => !/^(RUST:|===|Restarted application in)|available\)$/.test(line))
    .join("\n")
    .slice(-3000);

function fingerprint(folder) {
  const hash = createHash("sha256");
  for (const entry of fs.readdirSync(folder, { recursive: true, withFileTypes: true })) {
    if (!entry.isFile() || entry.name.endsWith(".test.ts")) continue;
    const file = path.join(entry.parentPath, entry.name);
    hash.update(file).update(fs.readFileSync(file));
  }
  return hash.digest("hex");
}

// ---- What stands in for Supabase and R2 ----

const emailOf = (account) => `${account}@icarus.invalid`;
const subjectOf = (email) => `local-${email.split("@")[0]}`;

const userOf = (email) => ({
  id: subjectOf(email),
  aud: "authenticated",
  role: "authenticated",
  email,
  app_metadata: { provider: "email" },
  // A fresh copy of an account shows the same name.
  user_metadata: { full_name: email.split(/[+@]/)[0] },
  created_at: "2026-01-01T00:00:00Z",
});

const signInAnswer = (issuer, email) => ({
  access_token: mintToken(issuer, { subject: subjectOf(email), email }),
  token_type: "bearer",
  expires_in: 7200,
  refresh_token: `${email} ${randomUUID()}`,
  user: userOf(email),
});

/// The part of Supabase Auth the app uses. Any email and password sign in.
function signInServer(request, url, body, issuer, reply) {
  if (url.pathname === "/auth/v1/token") {
    const sent = JSON.parse(body);
    // A refresh token names its account.
    const email = sent.email ?? sent.refresh_token.split(" ")[0];
    return reply(200, signInAnswer(issuer, email));
  }
  if (url.pathname === "/auth/v1/logout") return reply(204);
  if (url.pathname === "/auth/v1/user") {
    const claims = JSON.parse(Buffer.from(request.headers.authorization.split(".")[1], "base64url"));
    return reply(200, userOf(claims.email));
  }
  console.error(`No stand-in for ${request.method} ${url.pathname}`);
  return reply(404, { message: `tool/drive/local.mjs has no stand-in for ${url.pathname}` });
}

function pictures(request, response, key, body, objects) {
  if (request.method === "PUT") {
    objects.set(key, { body, type: request.headers["content-type"] ?? "application/octet-stream" });
    return response.writeHead(200, { etag: `"${createHash("md5").update(body).digest("hex")}"` }).end();
  }
  if (request.method === "DELETE") {
    objects.delete(key);
    return response.writeHead(204).end();
  }
  const object = objects.get(key);
  if (object === undefined) return response.writeHead(404).end();
  response.writeHead(200, { "content-type": object.type, "content-length": object.body.length });
  response.end(request.method === "HEAD" ? undefined : object.body);
}

/// The library "player" starts with: 14 folders, two of them inside others, and
/// 29 strategies, one of them with 14 pages. Copy [n], for the account [login], differs only
/// in its ids, because the server refuses an id another strategy has.
async function seedLibrary(backend, issuer, login = "player", n = 1) {
  const { Device, createStrategy, loadSpec, protocolVersion } = await import("../convex_cost/lib/scenarios.mjs");
  const env = { url: backend.url, adminKey: backend.adminKey, spec: loadSpec(repo), protocol: protocolVersion(repo) };
  const device = new Device(env, { subject: subjectOf(emailOf(login)), issuer: issuer.url, name: "player" });
  const content = seeded(1);
  const ids = seeded(n);
  const rng = { ...content, uuid: () => (content.uuid(), ids.uuid()) };
  await device.mutation("users:ensureCurrentUser", {});
  const folderNamed = async (name, parentFolderPublicId) => {
    const publicId = rng.uuid();
    await device.mutation("folders:create", { publicId, name, parentFolderPublicId });
    return publicId;
  };
  const addStrategy = async (name, { items, ...options }) => {
    const { publicId, pages } = await createStrategy(device, rng, { name, ...options });
    for (const page of items === 0 ? [] : pages) await device.applyBatch(publicId, rng.uuid(), elementAdds(page, items, rng));
  };

  // Scripts and the guide use these by name.
  const [executes, retakes] = [await folderNamed("Executes"), await folderNamed("Retakes")];
  await addStrategy("Full board", { pageCount: 3, items: 30 });
  await addStrategy("A split", { items: 8 });
  await addStrategy("Mid control", { items: 8 });
  await addStrategy("Blank", { items: 0 });
  await addStrategy("B rush", { folderPublicId: executes, items: 8 });
  await addStrategy("A slow", { folderPublicId: executes, pageCount: 2, items: 8 });
  await addStrategy("A retake", { folderPublicId: retakes, items: 8 });
  await addStrategy("B retake", { folderPublicId: retakes, items: 8 });

  // The rest makes it a library somebody has used for a year: lists that have
  // to scroll or open the other way, names that don't fit, more than a screen.
  for (const name of ["Anti-eco", "Defaults", "Pistol rounds", "Post-plants", "Scrims", "Lineups", "VOD review", "Ideas"]) await folderNamed(name);
  const long = await folderNamed("Qualifier prep: opponents' favorite setups on every map in the pool");
  await folderNamed("Round one", await folderNamed("Swiss stage", long));
  await folderNamed("Archive 2025");
  const maps = ["ascent", "bind", "haven", "split", "icebox", "lotus", "sunset", "breeze"];
  for (const [i, name] of [
    "Haven C long take with the double-door smoke and a late lurk through garage",
    "B site hold", "Fast A", "Market push", "Eco stack", "Retake drills", "Lurk timings", "Op angles", "Double controller", "Anti-rush B",
    "Mid to B", "A main fight", "Post-plant C", "Sage wall ideas", "Slow default", "Heaven control", "Fake A, go B", "Pistol: ghost and light armor", "Last round before the half", "Warm-up",
  ].entries()) await addStrategy(name, { map: maps[(i + 2) % maps.length], items: i % 3 === 0 ? 4 : 0 });
  await addStrategy("Every round of the final", {
    map: "lotus",
    pageCount: 14,
    pageNames: ["Pistol round, attack side with the slow A walk", "Bonus", "First gun round"],
    items: 2,
  });
  await device.close();
}

/// The checkouts with a daemon on this machine.
export function sessions() {
  const found = new Set();
  for (const pid of fs.readdirSync("/proc").filter((name) => /^\d+$/.test(name))) {
    try {
      const [, script, command] = fs.readFileSync(`/proc/${pid}/cmdline`, "utf8").split("\0");
      if (script?.endsWith("/tool/drive/local.mjs") && command === "serve") found.add(path.resolve(path.dirname(script), "../.."));
    } catch {
      // It just ended.
    }
  }
  return [...found];
}

const [command = "--help", ...rest] = process.argv.slice(2);
if (process.argv[1] !== fileURLToPath(import.meta.url)) {
  // tool/drive/app uses what is exported here.
} else if (command === "run") {
  process.exitCode = await run(rest).catch((error) => {
    console.error(error.message);
    return 1;
  });
} else if (command === "status") process.exitCode = await status();
else if (command === "down") await down();
else if (command === "serve") await serve();
else {
  console.log(usage);
  process.exitCode = command === "--help" ? 0 : 2;
}
