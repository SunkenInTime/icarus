// What a hot reload leaves running as it was. Flutter runs every build method
// again, and edited methods take effect, but nothing that has already run
// does: a provider's build, initState, main, or the first value of a global.

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

/// The changes from [before] to [now], two maps of file name to text, that
/// may not be running until a restart: { file, line, why }. [scratch] is a
/// folder to compare in.
export function reloadDoubts(before, now, scratch) {
  const doubts = [];
  for (const [file, text] of now) {
    const old = before.get(file);
    if (old === text || old === undefined) continue;
    if (file.startsWith("lib/dev/drive/")) {
      doubts.push({ file, line: 1, why: "the driver itself" });
      continue;
    }
    const [was, is] = [old.split("\n"), text.split("\n")];
    const found = new Map();
    for (const { side, line } of changedLines(old, text, scratch)) {
      const lines = side === "-" ? was : is;
      const doubt = doubtOf(file, lines, line - 1);
      if (doubt === null) continue;
      // A value that is new has no old one to keep.
      if (doubt.keeps && side === "+" && !was.includes(doubt.declared)) continue;
      const at = is.indexOf(doubt.declared) + 1;
      if (!found.has(doubt.declared)) found.set(doubt.declared, { file, line: at || line, why: doubt.why });
    }
    doubts.push(...found.values());
  }
  return doubts;
}

function changedLines(old, text, scratch) {
  const [a, b] = ["before.dart", "now.dart"].map((name) => path.join(scratch, name));
  fs.writeFileSync(a, old);
  fs.writeFileSync(b, text);
  const formats = ["--unchanged-line-format=", "--old-line-format=-%dn\n", "--new-line-format=+%dn\n"];
  const { stdout } = spawnSync("diff", [...formats, a, b], { encoding: "utf8", maxBuffer: 1 << 26 });
  return stdout.split("\n").filter(Boolean).map((line) => ({ side: line[0], line: Number(line.slice(1)) }));
}

/// The declaration around line [i], by the formatter's indents: none for one
/// at the top level, two spaces for a member.
function around(lines, i) {
  let member = "";
  for (let j = i; j >= 0; j--) {
    const line = lines[j];
    if (/^\s*($|\/\/|[)}\]@])/.test(line)) continue;
    const indent = line.search(/\S/);
    if (indent === 2 && member === "") member = line;
    if (indent === 0) return { top: line, member };
  }
  return { top: "", member };
}

function doubtOf(file, lines, i) {
  if (/^\s*($|\/\/|import |export )/.test(lines[i])) return null;
  const { top, member } = around(lines, i);
  if (file.startsWith("lib/startup/") || (file === "lib/main.dart" && /^(Future<void>|void) main\(/.test(top))) {
    return { why: "code that runs at startup", declared: member || top };
  }
  if (/^(late |final |var )/.test(top)) {
    return { why: /Provider/.test(top) ? "a provider, made once" : "a value made once", declared: top, keeps: true };
  }
  if (!/\b(class|mixin|extension|enum)\b/.test(top)) return null;
  const says = member.trim();
  const isValue = /=/.test(says) && !says.split("=")[0].includes("(");
  if (/^static (?!const\b)/.test(says) && isValue) return { why: "a value made once", declared: member, keeps: true };
  if (/\b(initState|didChangeDependencies)\(/.test(says)) return { why: "initState, already run", declared: member };
  if (/Notifier\b/.test(top) && /\bbuild\(/.test(says)) return { why: "a provider's build, already run", declared: member };
  if (/extends (Consumer)?State<|Notifier\b/.test(top) && isValue && /^(late |final |var |[A-Z_]\w*(<.*>)?\?? \w+ =)/.test(says)) {
    return { why: "a field of something already made", declared: member, keeps: true };
  }
  return null;
}
