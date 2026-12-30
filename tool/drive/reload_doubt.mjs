// What a hot reload leaves running as it was. Flutter runs every build method
// again, and edited methods take effect, but nothing that has already run
// does: a provider's build, initState, main, or the first value of a global.
// Neither does what those called.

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
      if (/^\s*($|\/\/|import |export |part )/.test(lines[line - 1])) continue;
      const place = placeOf(file, lines, line - 1);
      if (found.has(place.declared)) continue;
      // What is new has no old value to keep, and nothing ran it.
      if (side === "+" && !was.includes(place.declared)) {
        if (!place.once || place.keeps) continue;
      }
      const why = place.once ?? reach(place, is);
      if (why === null) continue;
      const at = is.indexOf(place.declared) + 1;
      found.set(place.declared, { file, line: at || line, why });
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
    if (indent === 0) {
      // What a class extends may be on the lines after its name.
      let [top, k] = [line, j];
      while (/^\S*\s*(class|mixin)\b|^(class|mixin)\b/.test(line) && !top.includes("{") && k + 1 < lines.length && k - j < 6) top += ` ${lines[++k].trim()}`;
      return { top, line, member: j === i ? "" : member };
    }
  }
  return { top: "", line: "", member };
}

const drawn = /\bextends\s+(?:\w+\.)?(\w*(Widget|Painter|Clipper|Delegate)\b|\w*State<|Render\w+)/;
const everyFrame = /\b(build|paint|performLayout|shouldRepaint|updateRenderObject|didUpdateWidget|dispose|hitTest\w*)\(/;

/// What line [i] belongs to: its declaration, the name others use for it, and
/// why it has already run, when it has.
function placeOf(file, lines, i) {
  const { top, line, member } = around(lines, i);
  const inside = /^(abstract |base |final |sealed |interface |mixin )*(class|mixin|extension|enum)\b/.test(top);
  const says = member.trim();
  // A name with a value, whatever its type. A getter has none of its own.
  const holds = (line) => /^(?!.*\bget\b)[^=(]*\w\s*=(?![=>])/.test(line.replace(/Function\([^)]*\)/, ""));
  const isValue = holds(says);
  const alive = /extends \w*State<|extends Render\w+|Notifier\b/.test(top);
  const isMember = inside && member !== "";
  const name = nameOf(isMember ? member : top);
  const place = {
    file, name, declared: isMember ? member : line, shown: isMember ? `${nameOf(top)}.${name}` : name, once: null, keeps: false,
    // Others can call a static method of a widget at any time.
    widget: drawn.test(top) && !/^static (?!const\b)/.test(says),
    redrawn: drawn.test(top) && (!isMember || everyFrame.test(says)),
  };
  const once = (why, keeps = false) => ({ ...place, once: why, keeps });
  if (file.startsWith("lib/startup/") || (file === "lib/main.dart" && /^(Future<void>|void) main\(/.test(top))) return once("code that runs at startup");
  if (!inside && !/^(const|typedef)\b/.test(top) && (holds(top) || /^(late |final |var )/.test(top))) return once(/Provider/.test(top) ? "a provider, made once" : "a value made once", true);
  if (!inside) return place;
  if (/^static (?!const\b)/.test(says) && isValue) return once("a value made once", true);
  if (/\b(initState|didChangeDependencies)\(/.test(says)) return once("initState, already run");
  if (/\b(createState|createRenderObject|createElement)\(/.test(says)) return once("it made what is still there");
  if (/Notifier\b/.test(top) && /\bbuild\(/.test(says)) return once("a provider's build, already run");
  if (alive && isValue && !/^static\b/.test(says)) return once("a field of something already made", true);
  return place;
}

/// The name a declaration is used by.
function nameOf(line) {
  const type = /\b(?:class|mixin|enum|extension|typedef)\s+(?:type\s+)?(\w+)/.exec(line);
  if (type) return type[1];
  const head = line.split(/=(?![=>])|=>/)[0];
  return (/\bget\s+(\w+)/.exec(head) ?? /(\w+)\s*(?:<[^()]*>)?\s*\(/.exec(head) ?? /(\w+)\s*[;{]?\s*$/.exec(head))?.[1] ?? "";
}

/// Why what is at [start] may have run and not run again, or null when it is
/// known to. A private name, or a member of a widget, is only used in its own
/// file, so its uses are followed there. Who uses anything else isn't known.
function reach(start, lines) {
  if (start.redrawn) return null;
  const asked = new Set();
  const queue = [start];
  for (const place of queue) {
    if (!place.widget && !place.name.startsWith("_")) return "outside a widget, so it can't be told whether it has run again";
    if (asked.has(place.name)) continue;
    asked.add(place.name);
    const word = new RegExp(`(?<![\\w$])${place.name}(?![\\w$])`);
    for (let i = 0; i < lines.length; i++) {
      if (!word.test(lines[i]) || /^\s*\/\//.test(lines[i])) continue;
      const user = placeOf(start.file, lines, i);
      if (user.declared === place.declared) continue;
      if (user.once) return `used by ${user.shown}: ${user.once}`;
      if (!user.redrawn) queue.push(user);
    }
  }
  return null;
}
