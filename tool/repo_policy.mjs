#!/usr/bin/env node
import { existsSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, posix, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const DEFAULT_ROOT = resolve(fileURLToPath(new URL("..", import.meta.url)));
const SIZE_CAP_LINES = 1200;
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
const DRIVE_RUNNERS = ["tool/drive/run.ps1", "tool/drive/linux.dart"];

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

function scanLibLines(root, relDir, skip, pattern, describe) {
  const violations = [];
  for (const rel of walkFiles(root, relDir, (p) => p.endsWith(".dart"))) {
    if (skip(rel)) continue;
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    lines.forEach((line, idx) => {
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

export function checkNoHardcodedSettingsColors(root = DEFAULT_ROOT) {
  const settingsFile = join(root, SETTINGS_PATH);
  if (!existsSync(settingsFile)) return [];
  const hexRe = /Color\(0x([0-9a-fA-F]{8})\)/g;
  const owned = new Map();
  for (const match of readFileSync(settingsFile, "utf8").matchAll(hexRe)) {
    owned.set(match[1].toLowerCase(), match[0]);
  }
  const violations = [];
  for (const rel of walkFiles(root, "lib", (p) => p.endsWith(".dart"))) {
    if (rel === SETTINGS_PATH || NON_THEME_COLOR_CONSTANTS.has(rel)) continue;
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    lines.forEach((line, idx) => {
      for (const match of line.matchAll(hexRe)) {
        if (owned.has(match[1].toLowerCase())) {
          violations.push(`${rel}:${idx + 1} hardcodes ${match[0]}, which ${SETTINGS_PATH} already names`);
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
      "lib/widgets",
      (rel) => LINEAR_TRACKS_A_REMOTE_STREAM.has(rel),
      /\bCurves\.linear\b/,
      "uses Curves.linear on UI; use Settings.easeOut",
    ),
    ...scanLibLines(
      root,
      "lib/widgets",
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

function parseHiveAdaptersYaml(text) {
  const types = [];
  let nextTypeId = null;
  let type = null;
  let field = null;
  for (const raw of text.split(/\r?\n/)) {
    if (raw.trim() === "" || raw.trimStart().startsWith("#")) continue;
    const match = raw.match(/^( *)([A-Za-z0-9_$]+):\s*(\S*)\s*$/);
    if (!match) continue;
    const [, indent, key, value] = match;
    const depth = indent.length;
    if (depth === 0 && key === "nextTypeId") nextTypeId = Number(value);
    else if (depth === 2) {
      type = { name: key, typeId: null, nextIndex: null, fields: [] };
      types.push(type);
    } else if (depth === 4 && type && key === "typeId") type.typeId = Number(value);
    else if (depth === 4 && type && key === "nextIndex") type.nextIndex = Number(value);
    else if (depth === 6 && type) {
      field = { name: key, index: null };
      type.fields.push(field);
    } else if (depth === 8 && field && key === "index") field.index = Number(value);
  }
  return { nextTypeId, types };
}

export function checkHiveAdapterYaml(root = DEFAULT_ROOT) {
  const file = join(root, HIVE_ADAPTERS_YAML);
  if (!existsSync(file)) return [];
  const { nextTypeId, types } = parseHiveAdaptersYaml(readFileSync(file, "utf8"));
  const violations = [];
  const typeIds = new Map();
  for (const type of types) {
    if (!Number.isInteger(type.typeId)) {
      violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name} has no typeId`);
      continue;
    }
    if (typeIds.has(type.typeId)) {
      violations.push(`${HIVE_ADAPTERS_YAML}: typeId ${type.typeId} is used by ${typeIds.get(type.typeId)} and ${type.name}`);
    } else {
      typeIds.set(type.typeId, type.name);
    }
    if (Number.isInteger(nextTypeId) && type.typeId >= nextTypeId) {
      violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name} typeId ${type.typeId} is not below nextTypeId ${nextTypeId}`);
    }
    const indices = new Map();
    for (const field of type.fields) {
      if (!Number.isInteger(field.index)) {
        violations.push(`${HIVE_ADAPTERS_YAML}: ${type.name}.${field.name} has no index`);
        continue;
      }
      if (indices.has(field.index)) {
        violations.push(
          `${HIVE_ADAPTERS_YAML}: ${type.name} index ${field.index} is used by ${indices.get(field.index)} and ${field.name}`,
        );
      } else {
        indices.set(field.index, field.name);
      }
      if (!Number.isInteger(type.nextIndex) || field.index >= type.nextIndex) {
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
  if (!windows.includes("Platform.resolvedExecutable")) {
    violations.push(`${FFMPEG_ENCODER}: the Windows branch of resolveBinary() must resolve ffmpeg beside Platform.resolvedExecutable`);
  }
  for (const lookup of ["Process.", "Directory.current", "Platform.environment"]) {
    if (windows.includes(lookup)) {
      violations.push(`${FFMPEG_ENCODER}: the Windows branch of resolveBinary() uses ${lookup}; resolve ffmpeg beside the executable only`);
    }
  }
  return violations;
}

export function checkDriveLinuxEnvParity(root = DEFAULT_ROOT) {
  const names = new Map();
  for (const rel of DRIVE_RUNNERS) {
    const file = join(root, rel);
    if (!existsSync(file)) return [];
    names.set(rel, new Set(readFileSync(file, "utf8").match(/\bICARUS_DRIVE_[A-Z0-9_]+/g) ?? []));
  }
  const violations = [];
  for (const [rel, own] of names) {
    for (const [other, theirs] of names) {
      if (other === rel) continue;
      for (const name of [...own].sort()) {
        if (!theirs.has(name)) {
          violations.push(`${rel} sets ${name} but ${other} does not`);
        }
      }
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

function markdownLinkTargets(text) {
  const targets = [];
  let fence = null;
  text.split(/\r?\n/).forEach((line, index) => {
    const marker = line.match(/^\s{0,3}(`{3,}|~{3,})/);
    if (marker) {
      if (fence === null) fence = marker[1];
      else if (marker[1][0] === fence[0] && marker[1].length >= fence.length) fence = null;
      return;
    }
    if (fence !== null) return;
    const prose = line.replace(/(`+)[^`]*?\1/g, "");
    for (const match of prose.matchAll(/\]\(\s*(<[^>]*>|[^)\s]+)/g)) {
      targets.push({ line: index + 1, target: match[1].replace(/^<|>$/g, "") });
    }
    const definition = prose.match(/^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)/);
    if (definition) targets.push({ line: index + 1, target: definition[1].replace(/^<|>$/g, "") });
  });
  return targets;
}

export function checkDocLinks(root = DEFAULT_ROOT) {
  const violations = [];
  for (const rel of icarusDocs(root)) {
    const text = readFileSync(join(root, rel), "utf8");
    for (const { line, target } of markdownLinkTargets(text)) {
      if (MACHINE_PATH.test(target)) {
        violations.push(`${rel}:${line}: links to a path on one machine: ${target}`);
        continue;
      }
      if (URL_SCHEME.test(target) || target.startsWith("#")) continue;
      const path = target.replace(/[?#].*$/, "");
      if (path === "") continue;
      let decoded;
      try {
        decoded = decodeURIComponent(path);
      } catch {
        decoded = path;
      }
      const resolved = decoded.startsWith("/")
        ? join(root, decoded)
        : join(root, posix.dirname(rel), decoded);
      if (!existsSync(resolved)) {
        violations.push(`${rel}:${line}: links to ${target}, which does not exist`);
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
    ...checkDriveLinuxEnvParity(root),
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
