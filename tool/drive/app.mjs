import fs from "node:fs";
import path from "node:path";
import { breaks } from "./live_session.mjs";
import { ask, down, repo, sessions, start } from "./local.mjs";

const usage = `
Keeps Icarus open and signed in, against a throwaway server on this machine
(Linux only), and takes one step at a time.

  tool/drive/app up [--as NAME] [--size WxH]
  tool/drive/app do STEP [then STEP ...]
  tool/drive/app look [LABEL]
  tool/drive/app status [--all]
  tool/drive/app down

up      Opens the session, or says how the open one is. One per checkout.
do      Takes steps in order and stops at the first that fails or breaks
        something. A STEP is a driver step in JSON, or look [LABEL]:
          do '{"tapText":"Full board"}' then '{"waitEditor":"Full board"}' then look board
        The steps are the keys of the tables in lib/dev/drive/steps/.
look    Takes a shot and prints its path. Its name says OLD-CODE when you
        have edited files the app hasn't loaded.
status  How the session is, even while a command runs. --all: every session
        on this machine.
down    Closes it. Shots and logs stay in build/drive-local/runs.

Exits 0 when it worked; 1 when a step failed, or worked and broke something; 2
for a command it doesn't know; 3 when there is no usable session; 4 when
another command is running here.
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
  const commands = { up, do: act, look: (words) => act(["look", ...words]), status, down: close };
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
  for (let i = 0; i < args.length; i += 2) {
    const size = /^(\d+)x(\d+)$/.exec(args[i + 1] ?? "");
    if (args[i] === "--as" && args[i + 1]) asked.account = args[i + 1];
    else if (args[i] === "--size" && size) asked.size = [Number(size[1]), Number(size[2])];
    else throw new Refused(unknown, `up doesn't take ${args.slice(i, i + 2).join(" ")}`, "tool/drive/app --help");
  }
  if ((await ask("status")) === null) {
    await room();
    await start();
  }
  const begun = Date.now();
  const told = setInterval(() => say(`still starting, ${Math.round((Date.now() - begun) / 1000)} s`), 15_000);
  const now = await ask("up", asked).finally(() => clearInterval(told));
  if (now === null) throw new Refused(unusable, "it went down while starting", "tool/drive/app up");
  if (now.problem) throw new Refused(unusable, now.problem, now.next);
  if (now.native) say(now.native);
  say(`up  signed in as ${now.account}  ${now.size.join("x")}  ${codeWords(now.code)}`);
  tellErrors(now);
  return worked;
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

function parse(args) {
  const steps = [[]];
  for (const word of args) word === "then" ? steps.push([]) : steps.at(-1).push(word);
  return steps.map(([first, ...rest]) => {
    if (first === "look" && rest.length < 2) {
      if (!/^[\w-]*$/.test(rest[0] ?? "")) throw new Refused(unknown, `a shot's label is letters, digits, - and _, not ${rest[0]}`);
      return { look: rest[0] ?? "" };
    }
    if (first?.startsWith("{") && rest.length === 0) {
      try {
        return JSON.parse(first);
      } catch (error) {
        throw new Refused(unknown, `${first} isn't JSON: ${error.message}`);
      }
    }
    throw new Refused(unknown, `not a step: ${[first, ...rest].join(" ") || "nothing"}`, `tool/drive/app do '{"tapText":"Full board"}'`);
  });
}

async function act(args) {
  const steps = parse(args);
  const done = await ask("do", { steps, said: `do ${steps.map((step) => Object.keys(step)[0]).join(", ")}` });
  if (done === null) throw new Refused(unusable, "no session is up in this checkout", "tool/drive/app up");
  if (done.problem) throw new Refused(unusable, done.problem, done.next);
  if (done.results === undefined) return crashed(done.crash);
  for (const { asked, failed: why, errors, shot, busy, ms } of done.results) {
    const name = typeof asked === "string" ? asked : "look" in asked ? `look ${asked.look}`.trim() : JSON.stringify(asked);
    say(`${why === null ? "ok  " : "FAILED"}  ${name}  ${(ms / 1000).toFixed(1)} s`);
    if (why !== null) say(`  ${why}`);
    if (shot) say(`  ${shot}`);
    if (busy) say(`  still moving: ${busy}`);
    for (const error of errors) say(`  new ${breaks(error) ? "error" : "message"} ${errorWords(error)}`);
  }
  if (done.untried > 0) say(`not tried: ${done.untried} more`);
  if (done.code.state !== "current") say(codeWords(done.code));
  if (done.stopped) return crashed(done.crash);
  return done.results.every(({ failed: why, errors }) => why === null && !errors.some(breaks)) ? worked : failed;
}

function crashed({ during, words }) {
  say(`CRASHED  during: ${during}`);
  say(words.split("\n").slice(-6).join("\n").trim());
  say("next: tool/drive/app up");
  return unusable;
}

async function status(args) {
  const checkouts = args[0] === "--all" ? sessions() : [repo];
  let up = 0;
  for (const checkout of checkouts) {
    const now = await ask("status", {}, checkout).catch(() => null);
    if (now === null) {
      say(`${path.basename(checkout)}  down`);
      continue;
    }
    const { live } = now;
    const idle = now.running ? `running: ${now.running}` : `idle ${Math.round(now.idleSeconds / 60)} min, stops after 20`;
    if (live === null && now.running === "up") {
      say(`${path.basename(checkout)}  starting`);
      continue;
    }
    if (live === null) {
      say(`${path.basename(checkout)}  no live session; its server is up for local.mjs  ${idle}`);
      continue;
    }
    if (!live.stopped) up++;
    say(`${path.basename(checkout)}  ${live.stopped ? "CRASHED" : `up, signed in as ${live.account}`}  ${idle}`);
    if (args[0] === "--all") continue;
    say(codeWords(live.code));
    say(`screen ${live.display}, for looking only: input goes through do`);
    tellErrors(live);
    say(`shots  ${live.out}`);
    say(`logs   ${live.log}  ${now.logs.app}`);
  }
  return up > 0 || (args[0] === "--all" && checkouts.length > 0) ? worked : unusable;
}

async function close() {
  await down();
  return worked;
}

function codeWords({ state, edited }) {
  if (state === "current") return "code current";
  const more = edited.length > 3 ? ` and ${edited.length - 3} more` : "";
  return `CODE OLDER THAN YOUR EDITS  ${edited.slice(0, 3).join(", ")}${more}`;
}

const errorWords = ({ n, kind, text, during }) => `${n} ${kind}: ${text.slice(0, 500)}\n    during ${during}`;

function tellErrors({ errors }) {
  say(errors.count === 0 ? "errors none" : `errors ${errors.count}, the last ${errors.last.length}:`);
  for (const error of errors.last) say(`  ${errorWords(error)}`);
}
