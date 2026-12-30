#!/usr/bin/env node
// Copies origin/main's tool/pre-push.sh into this clone's hooks folder, which
// all its worktrees share. Never replaces a hook that is already there.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

const git = (...args) => execFileSync("git", args, { stdio: ["ignore", "pipe", "inherit"] });

function stop(message) {
  console.error(message);
  process.exit(1);
}

const hook = git("show", "refs/remotes/origin/main:tool/pre-push.sh");
const hooksPath = git("config", "--default", "", "--get", "core.hooksPath").toString().trim();
if (hooksPath) stop(`Not installed: core.hooksPath is ${hooksPath}, so git would not run this hook.`);

const folder = join(resolve(git("rev-parse", "--git-common-dir").toString().trim()), "hooks");
const target = join(folder, "pre-push");
if (!existsSync(target)) {
  mkdirSync(folder, { recursive: true });
  writeFileSync(target, hook, { mode: 0o755, flag: "wx" });
  console.log(`Installed ${target}`);
} else if (readFileSync(target).equals(hook)) {
  console.log(`Already installed: ${target}`);
} else {
  stop(`Not installed: ${target} is a different hook. Remove it first to use this one.`);
}
