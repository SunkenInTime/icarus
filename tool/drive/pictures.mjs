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

/// What [name] held in [commit]: nothing when it wasn't there.
export const textAt = (repo, commit, name) => spawnSync("git", ["-C", repo, "show", `${commit}:${name}`], { encoding: "utf8", maxBuffer: 1 << 26 }).stdout ?? "";

/// Pairs each of [looks], { name, file, before, of, ages, wasAges, passing,
/// wasPassing, notBefore, exploring, stepsEdited }, with what it showed on the
/// old code, and writes the pictures and the Markdown, with the [film] when
/// there is one, to [out].
export function present({ out, looks, film, verdict, start, opened }) {
  const [pairs, same, without] = [[], [], []];
  for (const look of looks) {
    if (look.before === undefined || !fs.existsSync(look.before)) {
      without.push({ ...look, why: look.notBefore ?? "its before picture is gone" });
      continue;
    }
    const [was, is] = [sizeOf(look.before), sizeOf(look.file)].map((size) => size.join("x"));
    if (was !== is) {
      without.push({ ...look, why: `the window was ${was} then and ${is} now` });
      continue;
    }
    const { change, ages } = compare(look);
    if (change === null) {
      same.push({ name: look.name, ages });
      continue;
    }
    const file = path.join(out, `pair-${pairs.length + 1}-${look.name}.png`);
    join(look.before, look.file, change, file);
    pairs.push({ name: look.name, file, notes: doubtsAbout(look) });
  }
  // A look again after the edit has its before in the first of that name.
  const alone = without.filter(({ name, exploring }) => !exploring || ![...pairs, ...same].some((one) => one.name === name));
  const base = looks.find(({ of }) => of)?.of;
  return { pairs, same, alone, markdown: markdown({ out, base, pairs, same, alone, film, verdict, start, opened }) };
}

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
function doubtsAbout({ passing, wasPassing, stepsEdited }) {
  const only = (some, others) => some.filter((one) => !others.includes(one)).join(" and ");
  const [was, is] = passing && wasPassing ? [only(wasPassing, passing), only(passing, wasPassing)] : ["", ""];
  const notes = [];
  if (!passing || !wasPassing) notes.push("It isn't known whether a message or tooltip was showing in one of them.");
  if (was) notes.push(`Only Before has ${was}. That can be the edit, or only when it was taken.`);
  if (is) notes.push(`Only After has ${is}. That can be the edit, or only when it was taken.`);
  if (stepsEdited) notes.push("The steps before it were edited by hand after the before picture was taken.");
  return notes;
}

/// The rectangle in which a look differs from the old one, or null. How long
/// ago something was changed, as in "2 minutes ago", depends on when the
/// picture was taken, so only that being different is no change.
function compare({ before, file, ages, wasAges }) {
  const [width, height] = sizeOf(file);
  const measure = (hidden) => {
    const cover = hidden.flatMap(([left, top, right, bottom]) => ["-draw", `rectangle ${left},${top} ${right},${bottom}`]);
    const picture = (one) => ["(", one, "-fill", "black", ...cover, ")"];
    // Any difference counts, in any color. The border is for %@, which takes
    // the corners for what is around the change.
    const measured = run("convert", [...picture(before), ...picture(file), "-alpha", "off", "-compose", "difference", "-composite", "-separate", "-evaluate-sequence", "max", "-threshold", "0", "-compose", "over", "-bordercolor", "black", "-border", "1", "-format", "%[fx:maxima] %@", "info:"]);
    const [, most, w, h, x, y] = /^(\S+) (\d+)x(\d+)\+(\d+)\+(\d+)$/.exec(measured) ?? [];
    if (most === undefined) throw new Error(`the pictures couldn't be compared: ${measured}`);
    return Number(most) > 0 ? [x - 1, y - 1, Number(w), Number(h)] : null;
  };
  const found = measure(aged(wasAges ?? [], ages ?? []));
  if (found === null) return { change: null, ages: measure([]) !== null };
  const [x, y, w, h] = found;
  // Enough around it to see where in the app it is.
  const cut = (from, size, most, least) => {
    const around = Math.max(70, (least - size) / 2, size * 0.3);
    const start = Math.max(0, Math.floor(from - around));
    return [start, Math.min(most, Math.ceil(from + size + around)) - start];
  };
  const [left, wide] = cut(x, w, width, 420);
  const [top, high] = cut(y, h, height, 260);
  return { change: wide * high > width * height * 0.6 ? { x: 0, y: 0, width, height } : { x: left, y: top, width: wide, height: high }, ages: false };
}

/// The places in both pictures where only the age itself is another: the words
/// differ, and not where they are or how they look. Each is the left, top, right
/// and bottom of what shows of it in both.
const aged = (before, now) => {
  const near = (a, b) => Math.abs(a - b) < 0.1;
  return before.flatMap(([x, y, w, h, words, style, from, to]) => {
    const is = now.find((one) => near(one[1], y) && near(one[3], h) && one[5] === style && (near(one[0], x) || near(one[0] + one[2], x + w)));
    if (!is || is[4] === words) return [];
    // Around both, up to what covers either.
    const left = Math.max(Math.min(x, is[0]) - 2, from ?? 0, is[6] ?? 0);
    const right = Math.min(Math.max(x + w, is[0] + is[2]) + 2, to ?? Infinity, is[7] ?? Infinity);
    return left < right ? [[left, y, right, y + h].map(Math.round)] : [];
  });
};

const sizeOf = (file) => run("identify", ["-format", "%w %h", file]).split(" ").map(Number);

/// One picture of both, side by side when they fit in a pull request.
function join(before, after, { x, y, width, height }, to) {
  const side = (file, label) => [
    "(", "-background", "#18181b", "-fill", "#e4e4e7", "-pointsize", "18", `label: ${label} `,
    "(", file, "-gravity", "NorthWest", "-crop", `${width}x${height}+${x}+${y}`, "+repage", ")", "-gravity", "West", "-append", "-bordercolor", "#18181b", "-border", "8", ")",
  ];
  run("convert", ["-background", "#18181b", ...side(before, "Before"), ...side(after, "After"), "-gravity", "NorthWest", width <= 780 ? "+append" : "-append", to]);
}

function markdown({ out, base, pairs, same, alone, film, verdict, start, opened }) {
  const lines = [];
  for (const { name, file, notes } of pairs) lines.push(`![Before and after: ${name}](${file})`, "", ...notes.flatMap((note) => [note, ""]));
  if (film) lines.push(`![The steps in the app](${film})`, "");
  if (same.length > 0) lines.push(`Unchanged: ${same.map(({ name }) => `\`${name}\``).join(", ")}.`, "");
  for (const { name, file, why } of alone) lines.push(`![After: ${name}](${file})`, "", `No before picture of \`${name}\`: ${why}.`, "");
  if (opened.length > 0) lines.push(`While the app opened, before the first picture, it said: ${opened.map((words) => `"${words}"`).join(", ")}.`, "");
  lines.push(`Replayed from a new account: ${verdict}.${base ? ` Before is \`${base.slice(0, 9)}\`.` : ""} ${start.signedIn ? "The app started signed in, so the welcome tour and the sign-in aren't covered." : "The start went through the welcome tour and the sign-in."}`);
  const file = path.join(out, "evidence.md");
  fs.writeFileSync(file, `${lines.join("\n")}\n`);
  return file;
}
