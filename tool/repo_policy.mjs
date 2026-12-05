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
  const reader = "lib/library_store/hive_reads.dart";
  const boxAccess = ["package:hive_ce", "Hive.box", "HiveBoxNames"];
  const rawReads = ["HiveReads.over", "LibraryBoxes"];
  for (const rel of walkFiles(root, "lib/library_store", (p) => p.endsWith(".dart"))) {
    if (rel === reader) continue;
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    lines.forEach((line, idx) => {
      for (const needle of boxAccess) {
        if (line.includes(needle)) violations.push(`${rel}:${idx + 1} references ${needle}`);
      }
    });
  }
  for (const rel of walkFiles(root, "lib", (p) => p.endsWith(".dart"))) {
    if (rel === reader) continue;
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

const DART_SUPPRESSION_ALLOWLIST = new Map([
  ["lib/hive/hive_adapters.dart", new Set(["unused_import", "unnecessary_import", "deprecated_member_use_from_same_package"])],
  ["lib/library_rows/strategy_as_rows.dart", new Set(["deprecated_member_use_from_same_package"])],
  ["lib/library_store/library_migration.dart", new Set(["deprecated_member_use_from_same_package"])],
  ["lib/strategy/strategy_import_export.dart", new Set(["deprecated_member_use", "deprecated_member_use_from_same_package"])],
  ["lib/strategy/strategy_migrator.dart", new Set(["deprecated_member_use", "deprecated_member_use_from_same_package"])],
  ["lib/strategy/strategy_models.dart", new Set(["deprecated_member_use", "deprecated_member_use_from_same_package"])],
  ["lib/providers/strategy_provider.dart", new Set(["deprecated_member_use_from_same_package"])],
  ["lib/services/text_input_trace.dart", new Set(["deprecated_member_use"])],
  ["lib/dev/drive/drive.dart", new Set(["depend_on_referenced_packages", "invalid_use_of_protected_member"])],
]);

export function checkLintSuppressions(root = DEFAULT_ROOT) {
  const violations = [];
  const dartFiles = [
    ...walkFiles(root, "lib", (p) =>
      p.endsWith(".dart") &&
      !p.endsWith(".g.dart") &&
      !p.startsWith("lib/l10n/") &&
      !p.startsWith("lib/collab/generated/"),
    ),
    ...walkFiles(root, "packages/icarus_library/lib", (p) =>
      p.endsWith(".dart") && !p.endsWith(".g.dart"),
    ),
  ];

  for (const rel of dartFiles) {
    const allowed = DART_SUPPRESSION_ALLOWLIST.get(rel);
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    for (let i = 0; i < lines.length; i += 1) {
      const m = lines[i].match(/\/\/\s*(ignore(?:_for_file)?):\s*([^\r\n]+)/);
      if (!m) continue;
      const kind = m[1];
      const codes = m[2]
        .split(",")
        .map((c) => c.trim())
        .filter((c) => c.length > 0 && !c.startsWith("type="));
      for (const code of codes) {
        if (!allowed?.has(code)) {
          violations.push(
            `${rel}:${i + 1}: disallowed lint suppression '// ${kind}: ${code}'; fix the underlying lint instead of suppressing it`,
          );
        }
      }
    }
  }

  const tsFiles = [
    ...walkFiles(root, "convex", (p) =>
      /\.(?:ts|tsx|js|mjs|cjs)$/.test(p) &&
      !p.startsWith("convex/_generated/") &&
      !p.endsWith(".typecheck.ts"),
    ),
    ...walkFiles(root, "presence/src", (p) => /\.(?:ts|tsx|js|mjs|cjs)$/.test(p)),
  ];

  for (const rel of tsFiles) {
    const lines = readFileSync(join(root, rel), "utf8").split(/\r?\n/);
    for (let i = 0; i < lines.length; i += 1) {
      const m = lines[i].match(/(?:\/\/|\/\*)\s*(@ts-ignore|@ts-nocheck|@ts-expect-error|eslint-disable(?:-[a-z-]+)?)\b/);
      if (m) {
        violations.push(
          `${rel}:${i + 1}: disallowed suppression '${m[1]}'; fix the type or lint error instead of suppressing it`,
        );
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
    ...checkImportLayers(root),
    ...checkCrossTestMainImports(root),
    ...checkLintSuppressions(root),
    ...checkFileSizes(root),
    ...checkTestEntrypointCounts(root),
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
