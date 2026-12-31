#!/usr/bin/env node
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, posix, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const DEFAULT_ROOT = resolve(fileURLToPath(new URL("..", import.meta.url)));
const SIZE_CAP_LINES = 1200;
const NEAR_LIMIT_LINES = 20;
const SIZE_BASELINE_PATH = "tool/file_size_baseline.json";
const ENTRYPOINT_BASELINE_PATH = "tool/test_entrypoints_baseline.json";

const NON_UI_PREFIXES = [
  "lib/const/",
  "lib/hive/",
  "lib/migrations/",
  "lib/collab/",
  "lib/library_store/",
  "lib/library_rows/",
  "lib/providers/",
  "lib/strategy/",
  "lib/view_cone/",
  "lib/replay/",
];

const UI_PREFIXES = [
  "lib/widgets/",
  "lib/onboarding/",
  "lib/dev/",
  "lib/screenshot/",
];

const UI_FILES = new Set([
  "lib/main.dart",
  "lib/interactive_map.dart",
  "lib/strategy_view.dart",
  "lib/library_view.dart",
  "lib/auth_screen.dart",
  "lib/replay_view.dart",
  "lib/sidebar.dart",
]);

const SERVICE_UI_ALLOWLIST = new Set([
  "lib/services/unsaved_strategy_guard.dart",
  "lib/services/video_export/video_export_source.dart",
  "lib/services/video_export/video_exporter.dart",
]);

const LOADING_SPINNER = "lib/widgets/loading_spinner.dart";

const PERSISTED_FOLDER_ICON_REGISTRY = [
  "lib/const/folder_icons.dart",
  "lib/domain/folder.dart",
  "lib/strategy/strategy_import_export.dart",
];
const CURSOR_GLYPHS = ["lib/const/app_cursors.dart"];
const MATERIAL_ICONS_ALLOWED = new Set([...PERSISTED_FOLDER_ICON_REGISTRY, ...CURSOR_GLYPHS]);

const SETTINGS_PATH = "lib/const/settings.dart";
const NON_THEME_COLOR_CONSTANTS = new Set([
  "lib/widgets/map_svg_color_mapper.dart",
  "lib/widgets/better_color_picker.dart",
  "lib/widgets/draggable_widgets/text/placed_text_builder.dart",
]);

const LINEAR_TRACKS_A_REMOTE_STREAM = new Set(["lib/widgets/strategy_presence.dart"]);
const EASE_IN_STAGES_DEAD_X_WITHIN_PAGE_TRANSITION = new Set([
  "lib/widgets/draggable_widgets/agents/agent_widget.dart",
]);

const HIVE_ADAPTERS_YAML = "lib/hive/hive_adapters.g.yaml";
const FFMPEG_ENCODER = "lib/services/video_export/ffmpeg_video_encoder.dart";

const LEGACY_COLLAB_SYMBOLS = [
  "_decodeJsonPayload",
  "_decodeObjectList",
  "watchFoldersForParent",
  "class CloudFolderSummary",
  "class CloudStrategySummary",
  "factory CloudFolderSummary.fromJson",
  "factory CloudStrategySummary.fromJson",
  "factory CloudImageUploadIntent.fromJson",
  "factory RemoteStrategyHeader.fromJson",
  "factory RemotePage.fromJson",
  "factory RemotePageContent.fromJson",
  "factory RemoteElement.fromJson",
  "factory RemoteLineup.fromJson",
  "factory RemoteImageAsset.fromJson",
];

function toPosix(path) {
  return path.split(sep).join("/");
}

function walkFiles(root, relDir, predicate) {
  const start = join(root, relDir);
  if (!existsSync(start)) return [];
  const out = [];
  const stack = [start];
  while (stack.length > 0) {
    const dir = stack.pop();
    for (const entry of readdirSync(dir)) {
      if (entry === ".dart_tool" || entry === "node_modules" || entry === "build") continue;
      const full = join(dir, entry);
      const stat = statSync(full);
      if (stat.isDirectory()) {
        stack.push(full);
      } else {
        const rel = toPosix(relative(root, full));
        if (predicate(rel)) out.push(rel);
      }
    }
  }
  return out.sort();
}

function lineCount(text) {
  if (text.length === 0) return 0;
  let count = 1;
  for (let i = 0; i < text.length; i++) {
    if (text.charCodeAt(i) === 10) count++;
  }
  return text.endsWith("\n") ? count - 1 : count;
}

export function checkHiveReadsBoundary(root = DEFAULT_ROOT) {
  const violations = [];
  const boxAccess = ["package:hive_ce", "Hive.box", "HiveBoxNames"];
  const rawReads = ["HiveReads.over", "LibraryBoxes"];
  for (const rel of walkFiles(root, "lib/library_store", (p) => p.endsWith(".dart"))) {
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    lines.forEach((line, idx) => {
      for (const needle of boxAccess) {
        if (line.includes(needle)) violations.push(`${rel}:${idx + 1} references ${needle}`);
      }
    });
  }
  for (const rel of walkFiles(root, "lib", (p) => p.endsWith(".dart"))) {
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    lines.forEach((line, idx) => {
      for (const needle of rawReads) {
        if (line.includes(needle)) violations.push(`${rel}:${idx + 1} references ${needle}`);
      }
    });
  }
  return violations;
}

export function checkServerMapNames(root = DEFAULT_ROOT) {
  const violations = [];
  const mapsDart = readFileSync(join(root, "lib/const/maps.dart"), "utf8");
  const mapsTs = readFileSync(join(root, "convex/lib/maps.ts"), "utf8");
  const serverBlock = mapsTs.match(/const knownMapNames = new Set\(\[([^\]]*)\]\)/);
  if (!serverBlock) return ["convex/lib/maps.ts: missing knownMapNames Set"];
  const serverNames = new Set([...serverBlock[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]));
  const clientBlock = mapsDart.match(/static\s+(?:const\s+|final\s+)?Map<MapValue,\s*String>\s+mapNames\s*=\s*\{([\s\S]*?)\};/);
  if (!clientBlock) return ["lib/const/maps.dart: missing Maps.mapNames map"];
  for (const match of clientBlock[1].matchAll(/:\s*["']([^"']+)["']/g)) {
    const name = match[1];
    if (!serverNames.has(name)) {
      violations.push(`convex/lib/maps.ts is missing client map "${name}"`);
    }
  }
  return violations;
}

export function checkMacosReleaseEntitlements(root = DEFAULT_ROOT) {
  const violations = [];
  const text = readFileSync(join(root, "macos/Runner/Release.entitlements"), "utf8");
  for (const key of [
    "com.apple.security.network.client",
    "com.apple.security.files.user-selected.read-write",
  ]) {
    const escaped = key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    if (!new RegExp(`<key>${escaped}</key>\\s*<true\\s*/>`).test(text)) {
      violations.push(`macos/Runner/Release.entitlements missing enabled ${key}`);
    }
  }
  return violations;
}

export function checkConvexArchitecture(root = DEFAULT_ROOT) {
  const violations = [];
  const libFiles = walkFiles(root, "lib", (p) => p.endsWith(".dart"));
  const spec = JSON.parse(readFileSync(join(root, "convex/function_spec.json"), "utf8"));
  const routes = new Set(
    (spec.functions ?? [])
      .filter((entry) => entry?.visibility?.kind === "public")
      .map((entry) => String(entry.identifier).replace(".js:", ":")),
  );
  const directCall = /\b(?:ConvexClient\.instance|_client|client)\s*\.\s*(?:query|mutation|action|subscribe)\s*\(/;

  for (const rel of libFiles) {
    const source = readFileSync(join(root, rel), "utf8");
    if (!rel.startsWith("lib/collab/")) {
      if (
        source.includes("collab/generated/") ||
        source.includes("IcarusConvexApi") ||
        source.includes("ConvexOptional<")
      ) {
        violations.push(`${rel}: generated Convex API must stay inside lib/collab/`);
      }
    } else {
      if (
        source.includes("package:flutter/material.dart") ||
        source.includes("package:flutter/widgets.dart")
      ) {
        violations.push(`${rel}: lib/collab/ must not import Flutter UI`);
      }
      for (const sym of LEGACY_COLLAB_SYMBOLS) {
        if (source.includes(sym)) {
          violations.push(`${rel}: legacy symbol "${sym}" must stay deleted`);
        }
      }
    }

    if (
      !rel.startsWith("lib/collab/generated/") &&
      !rel.startsWith("lib/collab/transport/") &&
      !rel.startsWith("lib/collab/src/")
    ) {
      for (const route of routes) {
        if (source.includes(`'${route}'`) || source.includes(`"${route}"`)) {
          violations.push(`${rel}: raw Convex route "${route}"`);
        }
      }
    }

    if (!rel.startsWith("lib/collab/src/") && directCall.test(source)) {
      violations.push(`${rel}: raw Convex client call outside lib/collab/src/`);
    }
  }
  return violations;
}

function resolveDartImport(fromRel, target) {
  if (target.startsWith("package:icarus/")) {
    return "lib/" + target.slice("package:icarus/".length);
  }
  if (target.startsWith("package:") || target.startsWith("dart:")) return null;
  return posix.normalize(posix.join(posix.dirname(fromRel), target));
}

function isUiTarget(rel) {
  return UI_FILES.has(rel) || UI_PREFIXES.some((prefix) => rel.startsWith(prefix));
}

export function checkImportLayers(root = DEFAULT_ROOT) {
  const violations = [];
  const impRe = /^\s*(?:import|export|part)\s+['"]([^'"]+)['"]/gm;
  const libFiles = walkFiles(root, "lib", (p) => p.endsWith(".dart"));
  for (const rel of libFiles) {
    const isNonUi = NON_UI_PREFIXES.some((p) => rel.startsWith(p));
    const isRestrictedService = rel.startsWith("lib/services/") && !SERVICE_UI_ALLOWLIST.has(rel);
    if (!isNonUi && !isRestrictedService) continue;
    const source = readFileSync(join(root, rel), "utf8");
    for (const match of source.matchAll(impRe)) {
      const target = resolveDartImport(rel, match[1]);
      if (target && isUiTarget(target)) {
        violations.push(`${rel} -> ${target} (non-UI layer importing UI)`);
      }
    }
  }
  return violations;
}

export function checkCrossTestMainImports(root = DEFAULT_ROOT) {
  const violations = [];
  const testFiles = [
    ...walkFiles(root, "test", (p) => p.endsWith("_test.dart")),
    ...walkFiles(root, "packages/icarus_library/test", (p) => p.endsWith("_test.dart")),
  ];
  const impTestRe = /^\s*import\s+['"][^'"]*_test\.dart['"]/m;
  for (const rel of testFiles) {
    const source = readFileSync(join(root, rel), "utf8");
    if (source.includes("@Tags(['stress'])") || source.includes('@Tags(["stress"])')) continue;
    if (impTestRe.test(source) && /\.main\s*\(/.test(source)) {
      violations.push(`${rel}: imports another *_test.dart and invokes main() without @Tags(['stress'])`);
    }
  }
  return violations;
}

function isSizeTracked(rel) {
  if (rel.endsWith(".g.dart") || rel.endsWith(".freezed.dart")) return false;
  if (rel.includes("/generated/") || rel.startsWith("lib/l10n/") || rel.startsWith("convex/_generated/")) return false;
  if (rel.endsWith(".test.ts")) return false;
  return (
    (rel.startsWith("lib/") && rel.endsWith(".dart")) ||
    (rel.startsWith("packages/icarus_library/lib/") && rel.endsWith(".dart")) ||
    (rel.startsWith("convex/") && rel.endsWith(".ts"))
  );
}

export function computeFileSizeBaseline(root = DEFAULT_ROOT) {
  const files = [
    ...walkFiles(root, "lib", isSizeTracked),
    ...walkFiles(root, "packages/icarus_library/lib", isSizeTracked),
    ...walkFiles(root, "convex", isSizeTracked),
  ];
  const baseline = {};
  for (const rel of files) {
    const lines = lineCount(readFileSync(join(root, rel), "utf8"));
    if (lines > SIZE_CAP_LINES) baseline[rel] = lines;
  }
  return baseline;
}

export function checkFileSizes(root = DEFAULT_ROOT) {
  const baselineFile = join(root, SIZE_BASELINE_PATH);
  if (!existsSync(baselineFile)) return [];
  const baseline = JSON.parse(readFileSync(baselineFile, "utf8"));
  const current = computeFileSizeBaseline(root);
  const violations = [];
  for (const [rel, lines] of Object.entries(current)) {
    const limit = baseline[rel] ?? SIZE_CAP_LINES;
    if (lines > limit) {
      violations.push(`${rel}: ${lines} lines exceeds limit ${limit} (cap ${SIZE_CAP_LINES})`);
    }
  }
  return violations;
}

function warnNearSizeLimit(root) {
  let changed;
  try {
    const args = ["diff", "--name-only", "--diff-filter=d", "--merge-base", "origin/main"];
    changed = execFileSync("git", args, { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  } catch {
    return; // CI's checkout has no origin/main to compare with.
  }
  const baseline = JSON.parse(readFileSync(join(root, SIZE_BASELINE_PATH), "utf8"));
  for (const rel of changed.split("\n").filter(isSizeTracked)) {
    const limit = baseline[rel] ?? SIZE_CAP_LINES;
    const left = limit - lineCount(readFileSync(join(root, rel), "utf8"));
    if (left >= 0 && left <= NEAR_LIMIT_LINES) {
      console.warn(`Warning: ${rel} has ${left} lines left before its limit of ${limit}.`);
    }
  }
}

export function computeTestEntrypointCounts(root = DEFAULT_ROOT) {
  return {
    test: walkFiles(root, "test", (p) => p.endsWith("_test.dart")).length,
    icarus_library: walkFiles(root, "packages/icarus_library/test", (p) => p.endsWith("_test.dart")).length,
  };
}

export function checkTestEntrypointCounts(root = DEFAULT_ROOT) {
  const baselineFile = join(root, ENTRYPOINT_BASELINE_PATH);
  if (!existsSync(baselineFile)) return [];
  const baseline = JSON.parse(readFileSync(baselineFile, "utf8"));
  const current = computeTestEntrypointCounts(root);
  const violations = [];
  for (const [suite, count] of Object.entries(current)) {
    const limit = baseline[suite];
    if (limit !== undefined && count > limit) {
      violations.push(`${suite}: ${count} *_test.dart entrypoints exceeds limit ${limit}; add cases to an existing domain suite`);
    }
  }
  return violations;
}

export function checkDuplicateConvexHelpers(root = DEFAULT_ROOT) {
  const files = walkFiles(
    root,
    "convex",
    (p) =>
      p.endsWith(".ts") &&
      !p.startsWith("convex/_generated/") &&
      !p.endsWith(".test.ts") &&
      !p.endsWith(".helpers.ts") &&
      !p.endsWith(".typecheck.ts") &&
      !p.endsWith(".setup.ts"),
  );
  const defs = new Map();
  const fnRe = /^(?:export\s+)?(?:async\s+)?function\s+([A-Za-z_$][\w$]*)\s*(?:<|\()/gm;
  const arrowRe =
    /^(?:export\s+)?const\s+([A-Za-z_$][\w$]*)(?:\s*:\s*(?:[^=;\n]|=>)+)?\s*=\s*(?:async\s+)?(?:<[^>\n]+>\s*)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)(?:\s*:\s*(?:[^=;\n]|=>)+)?\s*=>/gm;
  for (const rel of files) {
    const source = readFileSync(join(root, rel), "utf8");
    for (const re of [fnRe, arrowRe]) {
      for (const match of source.matchAll(re)) {
        const name = match[1];
        const list = defs.get(name) ?? [];
        if (!list.includes(rel)) list.push(rel);
        defs.set(name, list);
      }
    }
  }
  const violations = [];
  for (const [name, locations] of [...defs.entries()].sort(([a], [b]) => (a < b ? -1 : 1))) {
    if (locations.length > 1) {
      violations.push(
        `convex helper "${name}" is defined in ${locations.join(", ")}; export one shared copy from convex/lib/ instead`,
      );
    }
  }
  return violations;
}

function blank(text) {
  return text.replace(/[^\n]/g, " ");
}

export function stripDartCode(source) {
  const out = [];
  let i = 0;
  const mask = (stop) => {
    out.push(blank(source.slice(i, stop)));
    i = stop;
  };
  const blockCommentEnd = () => {
    let depth = 0;
    let j = i;
    while (j < source.length) {
      if (source.startsWith("/*", j)) {
        depth++;
        j += 2;
      } else if (source.startsWith("*/", j)) {
        j += 2;
        if (--depth === 0) break;
      } else {
        j++;
      }
    }
    return j;
  };
  const string = (raw, quoteAt) => {
    const quote = source[quoteAt];
    const triple = source.startsWith(quote.repeat(3), quoteAt);
    const close = triple ? quote.repeat(3) : quote;
    mask(quoteAt + close.length);
    while (i < source.length) {
      if (source.startsWith(close, i)) {
        mask(i + close.length);
        return;
      }
      if (!triple && source[i] === "\n") return;
      if (!raw && source[i] === "\\") {
        mask(Math.min(i + 2, source.length));
      } else if (!raw && source.startsWith("${", i)) {
        mask(i + 2);
        code(true);
        if (source[i] === "}") mask(i + 1);
      } else {
        mask(i + 1);
      }
    }
  };
  const code = (insideInterpolation) => {
    let depth = 0;
    while (i < source.length) {
      const ch = source[i];
      if (insideInterpolation && ch === "}" && depth-- === 0) return;
      if (insideInterpolation && ch === "{") depth++;
      if (source.startsWith("//", i)) {
        const end = source.indexOf("\n", i);
        mask(end < 0 ? source.length : end);
        continue;
      }
      if (source.startsWith("/*", i)) {
        mask(blockCommentEnd());
        continue;
      }
      const raw = (ch === "r" || ch === "R") && (source[i + 1] === "'" || source[i + 1] === '"') &&
        !/[A-Za-z0-9_$]/.test(source[i - 1] ?? "");
      const quoteAt = raw ? i + 1 : i;
      if (source[quoteAt] === "'" || source[quoteAt] === '"') {
        string(raw, quoteAt);
        continue;
      }
      out.push(ch);
      i++;
    }
  };
  code(false);
  return out.join("");
}

function dartCodeLines(root, rel) {
  return stripDartCode(readFileSync(join(root, rel), "utf8")).split(/\r?\n/);
}

function scanLibLines(root, relDir, skip, pattern, describe) {
  const violations = [];
  for (const rel of walkFiles(root, relDir, (p) => p.endsWith(".dart"))) {
    if (skip(rel)) continue;
    dartCodeLines(root, rel).forEach((line, idx) => {
      if (pattern.test(line)) violations.push(`${rel}:${idx + 1} ${describe}`);
    });
  }
  return violations;
}

export function checkNoBareCircularProgressIndicator(root = DEFAULT_ROOT) {
  return scanLibLines(
    root,
    "lib",
    (rel) => rel === LOADING_SPINNER,
    /\bCircularProgressIndicator\b/,
    `uses CircularProgressIndicator; use the spinner in ${LOADING_SPINNER}`,
  );
}

export function checkNoMaterialIcons(root = DEFAULT_ROOT) {
  return scanLibLines(
    root,
    "lib",
    (rel) => MATERIAL_ICONS_ALLOWED.has(rel),
    /\bIcons\./,
    "uses Material Icons; use LucideIcons",
  );
}

const HEX_COLOR = /Color\(0x([0-9a-fA-F_]+)\)/g;

function hexColors(line) {
  const colors = [];
  for (const match of line.matchAll(HEX_COLOR)) {
    const digits = match[1].replaceAll("_", "").toLowerCase();
    if (digits.length === 8) colors.push({ digits, text: match[0] });
  }
  return colors;
}

export function checkNoHardcodedSettingsColors(root = DEFAULT_ROOT) {
  if (!existsSync(join(root, SETTINGS_PATH))) return [];
  const owned = new Set();
  for (const line of dartCodeLines(root, SETTINGS_PATH)) {
    for (const { digits } of hexColors(line)) owned.add(digits);
  }
  const violations = [];
  for (const rel of walkFiles(root, "lib", (p) => p.endsWith(".dart"))) {
    if (rel === SETTINGS_PATH || NON_THEME_COLOR_CONSTANTS.has(rel)) continue;
    dartCodeLines(root, rel).forEach((line, idx) => {
      for (const { digits, text } of hexColors(line)) {
        if (owned.has(digits)) {
          violations.push(`${rel}:${idx + 1} hardcodes ${text}, which ${SETTINGS_PATH} already names`);
        }
      }
    });
  }
  return violations;
}

export function checkUiCurves(root = DEFAULT_ROOT) {
  return [
    ...scanLibLines(
      root,
      "lib",
      (rel) => LINEAR_TRACKS_A_REMOTE_STREAM.has(rel),
      /\bCurves\.linear\b/,
      "uses Curves.linear on UI; use Settings.easeOut",
    ),
    ...scanLibLines(
      root,
      "lib",
      (rel) => EASE_IN_STAGES_DEAD_X_WITHIN_PAGE_TRANSITION.has(rel),
      /\bCurves\.easeIn\b/,
      "uses Curves.easeIn on UI; use Settings.easeOut",
    ),
  ];
}

export function checkNoWeb404Html(root = DEFAULT_ROOT) {
  return existsSync(join(root, "web/404.html"))
    ? ["web/404.html exists; Cloudflare Pages serves it instead of index.html and breaks SPA routes"]
    : [];
}

function yamlCount(value) {
  return /^\d+$/.test(value) ? Number(value) : value;
}

function isCount(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function parseHiveAdaptersYaml(text) {
  const types = [];
  const unsupported = [];
  let nextTypeId;
  let type = null;
  let field = null;
  text.split(/\r?\n/).forEach((raw, index) => {
    const line = raw.replace(/(?:^|\s)#.*$/, "").trimEnd();
    if (line.trim() === "") return;
    const match = line.match(/^( *)([A-Za-z0-9_$]+):(?: +(\S+))?$/);
    const [, indent, key, value = ""] = match ?? [];
    const depth = indent?.length;
    if (depth === 0 && key === "nextTypeId") nextTypeId = yamlCount(value);
    else if (depth === 0 && key === "types" && value === "") type = null;
    else if (depth === 2 && value === "") {
      type = { name: key, typeId: undefined, nextIndex: undefined, fields: [] };
      field = null;
      types.push(type);
    } else if (depth === 4 && type && key === "typeId") type.typeId = yamlCount(value);
    else if (depth === 4 && type && key === "nextIndex") type.nextIndex = yamlCount(value);
    else if (depth === 4 && type && key === "fields" && (value === "" || value === "{}")) field = null;
    else if (depth === 6 && type && value === "") {
      field = { name: key, index: undefined };
      type.fields.push(field);
    } else if (depth === 8 && field && key === "index") field.index = yamlCount(value);
    else unsupported.push(`${HIVE_ADAPTERS_YAML}:${index + 1}: unsupported line ${JSON.stringify(raw.trim())}`);
  });
  return { nextTypeId, types, unsupported };
}

export function checkHiveAdapterYaml(root = DEFAULT_ROOT) {
  const file = join(root, HIVE_ADAPTERS_YAML);
  if (!existsSync(file)) return [];
  const { nextTypeId, types, unsupported } = parseHiveAdaptersYaml(readFileSync(file, "utf8"));
  const violations = [...unsupported];
  if (!isCount(nextTypeId)) {
    violations.push(`${HIVE_ADAPTERS_YAML}: nextTypeId ${nextTypeId} is not a non-negative integer`);
  }
  const typeIds = new Map();
  for (const type of types) {
    if (!isCount(type.nextIndex)) {
      violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name} nextIndex ${type.nextIndex} is not a non-negative integer`);
    }
    if (!isCount(type.typeId)) {
      violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name} typeId ${type.typeId} is not a non-negative integer`);
    } else {
      if (typeIds.has(type.typeId)) {
        violations.push(`${HIVE_ADAPTERS_YAML}: typeId ${type.typeId} is used by ${typeIds.get(type.typeId)} and ${type.name}`);
      } else {
        typeIds.set(type.typeId, type.name);
      }
      if (isCount(nextTypeId) && type.typeId >= nextTypeId) {
        violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name} typeId ${type.typeId} is not below nextTypeId ${nextTypeId}`);
      }
    }
    const indices = new Map();
    for (const field of type.fields) {
      if (!isCount(field.index)) {
        violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name}.${field.name} index ${field.index} is not a non-negative integer`);
        continue;
      }
      if (indices.has(field.index)) {
        violations.push(
          `${HIVE_ADAPTERS_YAML}: ${type.name} index ${field.index} is used by ${indices.get(field.index)} and ${field.name}`,
        );
      } else {
        indices.set(field.index, field.name);
      }
      if (isCount(type.nextIndex) && field.index >= type.nextIndex) {
        violations.push(
          `${HIVE_ADAPTERS_YAML}: ${type.name}.${field.name} index ${field.index} is not below nextIndex ${type.nextIndex}`,
        );
      }
    }
  }
  return violations;
}

function bracedBlockAfter(source, marker) {
  const at = source.indexOf(marker);
  if (at < 0) return null;
  const open = source.indexOf("{", at + marker.length - 1);
  let depth = 0;
  for (let i = open; i < source.length; i++) {
    if (source[i] === "{") depth++;
    else if (source[i] === "}" && --depth === 0) return source.slice(open, i + 1);
  }
  return null;
}

function topLevelArgs(text) {
  const args = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i < text.length; i++) {
    if ("([{".includes(text[i])) depth++;
    else if (")]}".includes(text[i])) depth--;
    else if (text[i] === "," && depth === 0) {
      args.push(text.slice(start, i).trim());
      start = i + 1;
    }
  }
  args.push(text.slice(start).trim());
  return args.filter((arg) => arg !== "");
}

const EXECUTABLE_DIR = /^(?:File\(Platform\.resolvedExecutable\)\.parent\.path|p\.dirname\(Platform\.resolvedExecutable\))$/;
const DART_STRING_LITERAL = /^(?:'([^'\\$]*)'|"([^"\\$]*)")$/;

function isPathSegmentLiteral(arg) {
  const literal = arg.match(DART_STRING_LITERAL);
  if (!literal) return false;
  const segment = literal[1] ?? literal[2];
  return segment !== "" && segment !== "." && segment !== ".." && !/[/\\:]/.test(segment);
}

function besideExecutable(expr, bound) {
  const trimmed = expr.trim();
  if (EXECUTABLE_DIR.test(trimmed) || bound.has(trimmed)) return true;
  const joined = trimmed.match(/^p\.join\(([\s\S]*)\)$/);
  if (joined) {
    const [first, ...rest] = topLevelArgs(joined[1]);
    return first !== undefined && besideExecutable(first, bound) && rest.every(isPathSegmentLiteral);
  }
  const list = trimmed.match(/^\[([\s\S]*)\]$/);
  if (list) {
    const items = topLevelArgs(list[1]);
    return items.length > 0 && items.every((item) => besideExecutable(item, bound));
  }
  return false;
}

const FINAL_BINDING = /\bfinal\s+(?:[\w<>?]+\s+)?(\w+)\s*=(?![=>])\s*([^;]*);/g;
const FINAL_LOOP_BINDING = /\bfor\s*\(\s*final\s+(?:[\w<>?]+\s+)?(\w+)\s+in\s+(\w+)\s*\)/g;
const ASSIGNMENT = /(?<![\w.$])(\w+)\s*(\?\?|~\/|<<|>>>?|[-+*/%&|^])?=(?![=>])/g;
const FINAL_DECLARED = /\bfinal\s+(?:[\w<>?]+\s+)?$/;

function untrustedNames(block) {
  const untrusted = new Set();
  for (const match of block.matchAll(ASSIGNMENT)) {
    const declaration = match[2] === undefined && FINAL_DECLARED.test(block.slice(0, match.index));
    if (!declaration) untrusted.add(match[1]);
  }
  return untrusted;
}

function pathsBesideExecutable(block) {
  const bound = new Set();
  const untrusted = untrustedNames(block);
  const bindings = [
    ...[...block.matchAll(FINAL_BINDING)].map(([, name, expr]) => ({ name, expr })),
    ...[...block.matchAll(FINAL_LOOP_BINDING)].map(([, name, expr]) => ({ name, expr })),
  ];
  const declarations = new Map();
  for (const { name } of bindings) declarations.set(name, (declarations.get(name) ?? 0) + 1);
  let grew = true;
  while (grew) {
    grew = false;
    for (const { name, expr } of bindings) {
      if (!bound.has(name) && !untrusted.has(name) && declarations.get(name) === 1 && besideExecutable(expr, bound)) {
        bound.add(name);
        grew = true;
      }
    }
  }
  return bound;
}

function endsWithTopLevelReturn(block) {
  const inner = block.slice(1, -1);
  const code = stripDartCode(inner).trimEnd();
  if (!code.endsWith(";")) return false;
  let depth = 0;
  let statementStart = 0;
  for (let i = 0; i < code.length - 1; i++) {
    const ch = code[i];
    if ("([{".includes(ch)) depth++;
    else if (")]}".includes(ch)) {
      depth--;
      if (ch === "}" && depth === 0) statementStart = i + 1;
    } else if (ch === ";" && depth === 0) statementStart = i + 1;
  }
  return depth === 0 && /^return\b/.test(code.slice(statementStart).trimStart());
}

export function checkWindowsFfmpegNoPathLookup(root = DEFAULT_ROOT) {
  const file = join(root, FFMPEG_ENCODER);
  if (!existsSync(file)) return [];
  const source = readFileSync(file, "utf8");
  const violations = [];
  if (/Process\.(?:run|runSync|start)\(\s*['"]where(?:\.exe)?['"]/.test(source)) {
    violations.push(`${FFMPEG_ENCODER}: runs \`where\`, which searches PATH and the working directory on Windows`);
  }
  const resolver = bracedBlockAfter(source, "resolveBinary()");
  const windows = resolver && bracedBlockAfter(resolver, "if (Platform.isWindows) {");
  if (!windows) {
    violations.push(`${FFMPEG_ENCODER}: resolveBinary() has no Windows branch to check`);
    return violations;
  }
  if (!endsWithTopLevelReturn(windows)) {
    violations.push(`${FFMPEG_ENCODER}: the Windows branch of resolveBinary() must end with a return so it never reaches the PATH lookup`);
  }
  const bound = pathsBesideExecutable(windows);
  const returned = [...windows.matchAll(/\breturn\b([^;]*);/g)].map(([, expr]) => expr.trim());
  if (!returned.some((expr) => expr !== "null" && besideExecutable(expr, bound))) {
    violations.push(`${FFMPEG_ENCODER}: the Windows branch of resolveBinary() must resolve ffmpeg beside Platform.resolvedExecutable`);
  }
  for (const expr of returned) {
    if (expr !== "null" && !besideExecutable(expr, bound)) {
      violations.push(
        `${FFMPEG_ENCODER}: the Windows branch of resolveBinary() returns ${expr}, which is not a path beside Platform.resolvedExecutable`,
      );
    }
  }
  for (const lookup of ["Process.", "Directory.current", "Platform.environment"]) {
    if (windows.includes(lookup)) {
      violations.push(`${FFMPEG_ENCODER}: the Windows branch of resolveBinary() uses ${lookup}; resolve ffmpeg beside the executable only`);
    }
  }
  return violations;
}

const DOC_SCOPES = [
  ["docs", () => true],
  ["packages/icarus_library", () => true],
  ["tool", () => true],
  ["assets", () => true],
  ["packages", (rel) => /^packages\/[^/]+\/ICARUS\.md$/.test(rel)],
  ["third_party", (rel) => /^third_party\/[^/]+\/ICARUS_PATCH\.md$/.test(rel)],
  ["presence", (rel) => rel.split("/").length === 2],
  ["web", (rel) => rel.split("/").length === 2],
  ["integration_test", (rel) => rel.split("/").length === 2],
];
const NOT_OUR_DOCS = new Set(["CLAUDE.local.md"]);
const MACHINE_PATH = /^(?:file:|[A-Za-z]:[\\/]|\/Users\/|\/home\/)/i;
const URL_SCHEME = /^[A-Za-z][A-Za-z0-9+.-]*:/;

function icarusDocs(root) {
  const docs = existsSync(root)
    ? readdirSync(root).filter((entry) => entry.endsWith(".md") && statSync(join(root, entry)).isFile())
    : [];
  for (const [dir, keep] of DOC_SCOPES) {
    docs.push(...walkFiles(root, dir, (rel) => rel.endsWith(".md") && keep(rel)));
  }
  return [...new Set(docs)].filter((rel) => !NOT_OUR_DOCS.has(rel)).sort();
}

function markdownOutsideFences(text) {
  let fence = null;
  const lines = text.split(/\r?\n/).map((line) => {
    const marker = line.match(/^\s{0,3}(`{3,}|~{3,})/);
    if (marker) {
      if (fence === null) fence = marker[1];
      else if (marker[1][0] === fence[0] && marker[1].length >= fence.length) fence = null;
      return "";
    }
    return fence === null ? line : "";
  });
  return lines.join("\n");
}

function paragraphEnd(text, from) {
  const gap = text.slice(from).search(/\n[ \t]*\n/);
  return gap < 0 ? text.length : from + gap;
}

function blankCodeSpans(text) {
  const runs = [...text.matchAll(/`+/g)];
  let out = "";
  let at = 0;
  for (let k = 0; k < runs.length; k++) {
    const open = runs[k];
    if (open.index < at) continue;
    const limit = paragraphEnd(text, open.index);
    let close = null;
    for (let j = k + 1; j < runs.length && runs[j].index < limit; j++) {
      if (runs[j][0].length === open[0].length) {
        close = runs[j];
        break;
      }
    }
    if (!close) continue;
    const end = close.index + close[0].length;
    out += text.slice(at, open.index) + blank(text.slice(open.index, end));
    at = end;
  }
  return out + text.slice(at);
}

function markdownProse(text) {
  return blankCodeSpans(markdownOutsideFences(text));
}

function unescapeMarkdown(target) {
  return target.replace(/\\([!-/:-@[-`{-~])/g, "$1");
}

function lineAt(text, offset) {
  let line = 1;
  for (let i = 0; i < offset; i++) if (text[i] === "\n") line++;
  return line;
}

function inlineDestination(text, open) {
  let i = open + 1;
  while (i < text.length && /[ \t\n]/.test(text[i])) i++;
  const start = i;
  if (text[i] === "<") {
    const close = text.indexOf(">", i);
    if (close < 0 || text.slice(i, close).includes("\n")) return null;
    return { start, target: text.slice(i + 1, close) };
  }
  let depth = 0;
  for (; i < text.length; i++) {
    const ch = text[i];
    if (ch === "\\") {
      i++;
      continue;
    }
    if (/\s/.test(ch)) break;
    if (ch === "(") depth++;
    else if (ch === ")") {
      if (depth === 0) break;
      depth--;
    }
  }
  return i > start ? { start, target: text.slice(start, i) } : null;
}

function markdownLinkTargets(text) {
  const prose = markdownProse(text);
  const targets = [];
  for (const match of prose.matchAll(/\]([ \t]*\n?[ \t]*)\(/g)) {
    const destination = inlineDestination(prose, match.index + match[0].length - 1);
    if (destination) targets.push({ line: lineAt(prose, destination.start), target: unescapeMarkdown(destination.target) });
  }
  for (const match of prose.matchAll(/^ {0,3}\[[^\]]+\]:[ \t]*\n?[ \t]*(<[^>\n]*>|\S+)/gm)) {
    targets.push({ line: lineAt(prose, match.index), target: unescapeMarkdown(match[1].replace(/^<|>$/g, "")) });
  }
  return targets.sort((x, y) => x.line - y.line);
}

function headingText(raw) {
  return raw
    .replace(/\s+#+\s*$/, "")
    .replace(/!?\[([^\]]*)\]\([^)]*\)/g, "$1")
    .replace(/<[^>]+>/g, "")
    .replace(/[`*]/g, "")
    .trim();
}

function githubSlug(text) {
  return text.toLowerCase().replace(/[^\p{L}\p{M}\p{N}\p{Pc} -]/gu, "").replace(/ /g, "-");
}

function markdownAnchors(text) {
  const anchors = new Set();
  const seen = new Map();
  const add = (heading) => {
    const base = githubSlug(headingText(heading));
    let slug = base;
    let n = seen.get(base) ?? 0;
    while (anchors.has(slug)) slug = `${base}-${++n}`;
    seen.set(base, n);
    anchors.add(slug);
  };
  const lines = markdownOutsideFences(text).split("\n");
  lines.forEach((line, index) => {
    const atx = line.match(/^ {0,3}#{1,6}[ \t]+(.*)$/);
    if (atx) add(atx[1]);
    else if (index > 0 && /^ {0,3}(?:=+|-+)[ \t]*$/.test(line) && lines[index - 1].trim() !== "" &&
      !/^ {0,3}(?:[-*+]|#|>)/.test(lines[index - 1])) {
      add(lines[index - 1]);
    }
    for (const match of line.matchAll(/<a\s+(?:name|id)="([^"]+)"/g)) anchors.add(match[1]);
  });
  return anchors;
}

function decodeLinkPart(part) {
  try {
    return decodeURIComponent(part);
  } catch {
    return part;
  }
}

export function checkDocLinks(root = DEFAULT_ROOT) {
  const violations = [];
  const anchorCache = new Map();
  const anchorsOf = (path) => {
    if (!anchorCache.has(path)) anchorCache.set(path, markdownAnchors(readFileSync(path, "utf8")));
    return anchorCache.get(path);
  };
  for (const rel of icarusDocs(root)) {
    const text = readFileSync(join(root, rel), "utf8");
    for (const { line, target } of markdownLinkTargets(text)) {
      if (MACHINE_PATH.test(target)) {
        violations.push(`${rel}:${line}: links to a path on one machine: ${target}`);
        continue;
      }
      if (URL_SCHEME.test(target)) continue;
      const hashAt = target.indexOf("#");
      const fragment = hashAt < 0 ? null : decodeLinkPart(target.slice(hashAt + 1));
      const path = (hashAt < 0 ? target : target.slice(0, hashAt)).replace(/\?.*$/, "");
      let resolved = join(root, rel);
      if (path !== "") {
        const decoded = decodeLinkPart(path);
        resolved = decoded.startsWith("/") ? join(root, decoded) : join(root, posix.dirname(rel), decoded);
        if (!existsSync(resolved)) {
          violations.push(`${rel}:${line}: links to ${target}, which does not exist`);
          continue;
        }
      }
      if (fragment === null || fragment === "" || !resolved.endsWith(".md") || !statSync(resolved).isFile()) continue;
      if (!anchorsOf(resolved).has(fragment)) {
        violations.push(`${rel}:${line}: links to ${target}, which has no heading #${fragment}`);
      }
    }
  }
  return violations;
}

export function runAllChecks(root = DEFAULT_ROOT) {
  return [
    ...checkHiveReadsBoundary(root),
    ...checkServerMapNames(root),
    ...checkMacosReleaseEntitlements(root),
    ...checkConvexArchitecture(root),
    ...checkDuplicateConvexHelpers(root),
    ...checkImportLayers(root),
    ...checkCrossTestMainImports(root),
    ...checkFileSizes(root),
    ...checkTestEntrypointCounts(root),
    ...checkNoBareCircularProgressIndicator(root),
    ...checkNoMaterialIcons(root),
    ...checkNoHardcodedSettingsColors(root),
    ...checkUiCurves(root),
    ...checkNoWeb404Html(root),
    ...checkHiveAdapterYaml(root),
    ...checkWindowsFfmpegNoPathLookup(root),
    ...checkDocLinks(root),
  ];
}

function main() {
  const cmd = process.argv[2] ?? "check";
  if (cmd === "baseline") {
    const sizes = computeFileSizeBaseline(DEFAULT_ROOT);
    writeFileSync(join(DEFAULT_ROOT, SIZE_BASELINE_PATH), JSON.stringify(sizes, null, 2) + "\n");
    const entrypoints = computeTestEntrypointCounts(DEFAULT_ROOT);
    writeFileSync(join(DEFAULT_ROOT, ENTRYPOINT_BASELINE_PATH), JSON.stringify(entrypoints, null, 2) + "\n");
    console.log(
      `Wrote baselines: ${Object.keys(sizes).length} oversized files tracked, ` +
        `test entrypoints=${JSON.stringify(entrypoints)}`,
    );
    return;
  }
  if (cmd !== "check") {
    console.error(`Unknown command: ${cmd}`);
    process.exit(2);
  }
  warnNearSizeLimit(DEFAULT_ROOT);
  const violations = runAllChecks(DEFAULT_ROOT);
  if (violations.length > 0) {
    for (const v of violations) console.error(v);
    process.exit(1);
  }
  const counts = computeTestEntrypointCounts(DEFAULT_ROOT);
  console.log(
    `Repo policy clean (entry points: test=${counts.test}, icarus_library=${counts.icarus_library}).`,
  );
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main();
