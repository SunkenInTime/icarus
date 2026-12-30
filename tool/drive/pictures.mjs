// Before and after pictures for a pull request, from the looks taken before an
// edit and the same looks in a replay of it.

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { develop, run } from "./film.mjs";

/// What players get to see, or what it is built from.
const shipped = ["lib", "assets", "shaders", "convex", "packages", "third_party", "linux", "native", "pubspec.yaml", "pubspec.lock", "pubspec_overrides.yaml", ".fvmrc", "l10n.yaml", ":(exclude)lib/dev"];

/// How the files of [repo] compare with where its branch left main: { base,
/// changed }, or { problem } when that can't be told.
export function comparedWithMain(repo) {
  const git = (...args) => spawnSync("git", ["-C", repo, ...args], { encoding: "utf8", maxBuffer: 1 << 26 });
  const base = git("merge-base", "HEAD", "origin/main");
  if (base.status !== 0) return { problem: "it can't be told where this branch left main; git fetch origin main" };
  const [edited, added] = [git("diff", "--name-only", base.stdout.trim(), "--", ...shipped), git("ls-files", "--others", "--exclude-standard", "--", ...shipped)];
  if (edited.status !== 0 || added.status !== 0) return { problem: "git couldn't compare the files with main" };
  return { base: base.stdout.trim(), changed: `${edited.stdout}${added.stdout}`.split("\n").filter(Boolean) };
}

/// Whether the app is the same in two commits. Main can move on without it.
export const sameApp = (repo, one, other) => one === other || spawnSync("git", ["-C", repo, "diff", "--quiet", one, other, "--", ...shipped]).status === 0;

/// What [name] held in [commit]: nothing when it wasn't there.
export const textAt = (repo, commit, name) => spawnSync("git", ["-C", repo, "show", `${commit}:${name}`], { encoding: "utf8", maxBuffer: 1 << 26 }).stdout ?? "";

/// Sorts [looks], { name, file, before, of, change, passing, wasPassing,
/// notBefore, exploring, stepsEdited }, by what the app found when it compared
/// each with its before picture. Writes the pictures and the Markdown, with the
/// [film] when there is one, to [out].
export function present({ out, looks, film, verdict, start, opened, recording, why, idle }) {
  const [pairs, same, without] = [[], [], []];
  for (const look of looks) {
    const { name, change } = look;
    if (look.before === undefined) without.push({ ...look, why: look.notBefore });
    else if (!change) without.push({ ...look, why: "the app couldn't read its own screen" });
    else if (change.problem) without.push({ ...look, why: `the two couldn't be compared: ${change.problem}` });
    else if (change.was) without.push({ ...look, why: `the window was ${change.was} then and another size now` });
    else if (change.box === null) same.push({ name, ages: change.onlyAges, notes: look.missed?.length > 0 ? doubtsAbout({ ...look, stepsEdited: false }) : [] });
    else pairs.push({ ...look, notes: doubtsAbout(look) });
  }
  const sheets = join(pairs, out);
  // A look again after the edit has its before in the first of that name.
  const alone = without.filter(({ name, exploring }) => !exploring || ![...pairs, ...same].some((one) => one.name === name));
  const base = looks.find(({ of }) => of)?.of;
  return { sheets, same, alone, markdown: markdown({ out, base, sheets, same, alone, film, verdict, start, opened, recording, why, idle }) };
}

/// What a reader of CLEAN could take it for.
export const notProven = "CLEAN covers only what the steps did. Someone has to look at the pictures, and an animation under about 200 ms isn't covered at all.";

/// What a recording in which nobody did anything proves, and where the one before
/// it is.
export const onlyLooked = (before) => `This recording does nothing in the app, so it proves nothing about what you did before. To play the one before it: tool/drive/app replay ${before}`;

/// Makes the GIF of what was [filmed] in [out]. Answers { file } or { problem }.
export function makeFilm(filmed, out) {
  if (filmed.problem) return { problem: filmed.problem };
  const file = path.join(out, "replay.gif");
  try {
    develop({ ...filmed, gif: file });
    return { file };
  } catch (error) {
    return { problem: error.message };
  }
}

/// What besides the edit can make a pair differ.
function doubtsAbout({ passing, wasPassing, missed = [], stepsEdited }) {
  const only = (some, others) => some.filter((one) => !others.includes(one)).join(" and ");
  const [was, is] = passing && wasPassing ? [only(wasPassing, passing), only(passing, wasPassing)] : ["", ""];
  const notes = [];
  if (!passing || !wasPassing) notes.push("It isn't known whether a message or tooltip was showing in one of them.");
  if (was) notes.push(`Only Before has ${was}. That can be the edit, or only when it was taken.`);
  if (is) notes.push(`Only After has ${is}. That can be the edit, or only when it was taken.`);
  if (missed.length > 0) notes.push(`${missed.join(" and ")} showed just before, and was gone when After was taken.`.replace(/^t/, "T"));
  if (stepsEdited) notes.push("The steps before it were edited by hand after the before picture was taken.");
  return notes;
}

/// The part of a picture to show for a change in [x, y, w, h]: with enough
/// around it to see where in the app it is.
function cropAround([x, y, w, h], width, height) {
  const cut = (from, size, most, least) => {
    const around = Math.max(70, (least - size) / 2, size * 0.3);
    const start = Math.max(0, Math.floor(from - around));
    return [start, Math.min(most, Math.ceil(from + size + around)) - start];
  };
  const [left, wide] = cut(x, w, width, 420);
  const [top, high] = cut(y, h, height, 260);
  return wide * high > width * height * 0.6 ? [0, 0, width, height] : [left, top, wide, high];
}

/// Puts [pairs] below each other in as few pictures as stay readable: whoever
/// opens one longer than this gets it made smaller.
function join(pairs, out) {
  const longest = 1500;
  const sheets = [];
  for (const pair of pairs) {
    const [width, height] = sizeOf(pair.file);
    const crop = cropAround(pair.change.box, width, height);
    // Side by side when they fit in a pull request.
    const beside = crop[2] <= 780;
    const high = (crop[3] + 40) * (beside ? 1 : 2);
    if (sheets.length === 0 || sheets.at(-1).high + high > longest) sheets.push({ pairs: [], high: 0 });
    sheets.at(-1).pairs.push({ ...pair, crop, beside });
    sheets.at(-1).high += high;
  }
  return sheets.map(({ pairs }, i) => {
    const file = path.join(out, `before-after${i === 0 ? "" : `-${i + 1}`}.png`);
    const side = (picture, label, [x, y, w, h]) => [
      "(", "-gravity", "West", "-background", "#18181b", "-fill", "#e4e4e7", "-pointsize", "18", `label: ${label} `,
      "(", picture, "-gravity", "NorthWest", "-crop", `${w}x${h}+${x}+${y}`, "+repage", ")", "-gravity", "West", "-append", "-bordercolor", "#18181b", "-border", "8", ")",
    ];
    const rows = pairs.flatMap(({ name, before, file: after, crop, beside }) => ["(", ...side(before, `Before: ${name}`, crop), ...side(after, `After: ${name}`, crop), "-gravity", "NorthWest", beside ? "+append" : "-append", ")"]);
    run("convert", ["-background", "#18181b", ...rows, "-gravity", "NorthWest", "-append", file]);
    return { file, pairs };
  });
}

/// The width and height a PNG says it has.
function sizeOf(file) {
  const start = Buffer.alloc(24);
  const open = fs.openSync(file);
  fs.readSync(open, start, 0, 24, 0);
  fs.closeSync(open);
  return [start.readUInt32BE(16), start.readUInt32BE(20)];
}

function markdown({ out, base, sheets, same, alone, film, verdict, start, opened, recording, why, idle }) {
  const lines = [];
  for (const { file, pairs } of sheets) {
    lines.push(`![Before and after: ${pairs.map(({ name }) => name).join(", ")}](${file})`, "");
    for (const { name, notes } of pairs) for (const note of notes) lines.push(`\`${name}\`: ${note}`, "");
  }
  if (film) lines.push(`![The steps in the app](${film})`, "");
  if (same.length > 0) lines.push(`Unchanged: ${same.map(({ name }) => `\`${name}\``).join(", ")}.`, "");
  for (const { name, notes } of same) for (const note of notes) lines.push(`\`${name}\`: ${note}`, "");
  for (const { name, file, why } of alone) lines.push(`![After: ${name}](${file})`, "", `No before picture of \`${name}\`: ${why}.`, "");
  if (opened.length > 0) lines.push(`While the app opened, before the first picture, it said: ${opened.map((words) => `"${words}"`).join(", ")}.`, "");
  lines.push(`Replayed from a new account: ${verdict}.${base ? ` Before is \`${base.slice(0, 9)}\`.` : ""} ${start.signedIn ? "The app started signed in, so the welcome tour and the sign-in aren't covered." : "The start went through the welcome tour and the sign-in."}`, "", `Played: \`${recording}\`.${why ? ` ${why[0].toUpperCase()}${why.slice(1)}.` : ""}`);
  if (verdict === "CLEAN") lines.push("", notProven);
  if (idle) lines.push("", `**${onlyLooked(idle)}**`);
  const file = path.join(out, "evidence.md");
  fs.writeFileSync(file, `${lines.join("\n")}\n`);
  return file;
}
