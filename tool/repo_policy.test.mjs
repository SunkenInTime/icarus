import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  checkCrossTestMainImports,
  checkDocLinks,
  checkDriveLinuxEnvParity,
  checkDuplicateConvexHelpers,
  checkHiveAdapterYaml,
  checkHiveReadsBoundary,
  checkImportLayers,
  checkNoBareCircularProgressIndicator,
  checkNoHardcodedSettingsColors,
  checkNoMaterialIcons,
  checkNoWeb404Html,
  checkUiCurves,
  checkWindowsFfmpegNoPathLookup,
  runAllChecks,
} from "./repo_policy.mjs";

function makeTempRepo(files) {
  const dir = mkdtempSync(join(tmpdir(), "icarus-policy-"));
  for (const [rel, content] of Object.entries(files)) {
    const full = join(dir, rel);
    mkdirSync(join(full, ".."), { recursive: true });
    writeFileSync(full, content);
  }
  return dir;
}

test("repo policy passes on this checkout", () => {
  assert.deepEqual(runAllChecks(), []);
});

test("checkHiveReadsBoundary flags box access in lib/library_store and raw reads anywhere in lib", () => {
  const dir = makeTempRepo({
    "lib/library_store/outside.dart":
      "final read = Hive.box<StrategyData>(HiveBoxNames.strategiesBox);\n" +
      "final raw = HiveReads.over(boxes);\n",
  });
  try {
    const found = checkHiveReadsBoundary(dir);
    assert.equal(found.length, 3);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("checkImportLayers rejects non-UI imports of lib/widgets or lib/main.dart", () => {
  const dir = makeTempRepo({
    "lib/const/bad.dart": "import 'package:icarus/widgets/foo.dart';\n",
    "lib/providers/also_bad.dart": "import 'package:icarus/main.dart';\n",
    "lib/services/app_error_reporter.dart": "import 'package:icarus/widgets/dialogs/x.dart';\n",
    "lib/services/unsaved_strategy_guard.dart": "import 'package:icarus/strategy_view.dart';\n",
  });
  try {
    const found = checkImportLayers(dir);
    assert.equal(found.length, 3);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("checkCrossTestMainImports flags untagged test-to-test main() replay", () => {
  const dir = makeTempRepo({
    "test/a_test.dart": "import 'b_test.dart' as b;\nvoid main() { b.main(); }\n",
    "test/a2_test.dart": "import 'b_test.dart' as b;\nvoid main() { b.main(); }\n",
    "test/tagged_test.dart": "@Tags(['stress'])\nlibrary;\nimport 'b_test.dart' as b;\nvoid main() { b.main(); }\n",
  });
  try {
    const found = checkCrossTestMainImports(dir);
    assert.equal(found.length, 2);
    assert.match(found[0], /test\/a2_test\.dart/);
    assert.match(found[1], /test\/a_test\.dart/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("checkDuplicateConvexHelpers flags helpers defined in multiple convex modules", () => {
  const dir = makeTempRepo({
    "convex/lib/a.ts":
      "function isRecord(v: unknown) { return false; }\n" +
      "export const identity = <T>(value: T) => value;\n" +
      "const format: (x: number) => string = (x) => String(x);\n" +
      "const LIMIT = 10;\n",
    "convex/b.ts":
      "function isRecord(v: unknown) { return false; }\n" +
      "const identity = <T>(value: T): T => value;\n" +
      "const format: (x: number) => string = (x) => `${x}`;\n" +
      "const LIMIT = 20;\n",
    "convex/c.test.ts": "function isRecord(v: unknown) { return false; }\n",
  });
  try {
    const found = checkDuplicateConvexHelpers(dir);
    assert.equal(found.length, 3);
    assert.match(found[0], /format/);
    assert.match(found[1], /identity/);
    assert.match(found[2], /isRecord/);
    assert.match(found[2], /convex\/b\.ts/);
    assert.match(found[2], /convex\/lib\/a\.ts/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

function withRepo(files, body) {
  const dir = makeTempRepo(files);
  try {
    body(dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test("checkHiveReadsBoundary has no exempt file in lib/library_store", () => {
  withRepo(
    { "lib/library_store/hive_reads.dart": "import 'package:hive_ce/hive.dart';\n" },
    (dir) => {
      assert.deepEqual(checkHiveReadsBoundary(dir), [
        "lib/library_store/hive_reads.dart:1 references package:hive_ce",
      ]);
    },
  );
});

test("checkNoBareCircularProgressIndicator allows only the shared spinner", () => {
  withRepo(
    {
      "lib/widgets/loading_spinner.dart": "final s = CircularProgressIndicator();\n",
      "lib/widgets/library.dart": "final a = 1;\nfinal s = CircularProgressIndicator(strokeWidth: 2);\n",
      "lib/widgets/adaptive.dart": "final s = CircularProgressIndicator.adaptive();\n",
      "lib/widgets/linear.dart": "final s = LinearProgressIndicator();\n",
    },
    (dir) => {
      const found = checkNoBareCircularProgressIndicator(dir);
      assert.equal(found.length, 2);
      assert.match(found[0], /^lib\/widgets\/adaptive\.dart:1 /);
      assert.match(found[1], /^lib\/widgets\/library\.dart:2 /);
    },
  );
});

test("checkNoMaterialIcons allows the persisted folder icons and cursor glyphs only", () => {
  withRepo(
    {
      "lib/const/folder_icons.dart": "final i = Icons.folder;\n",
      "lib/domain/folder.dart": "final i = Icons.star;\n",
      "lib/strategy/strategy_import_export.dart": "final i = Icons.home;\n",
      "lib/const/app_cursors.dart": "final i = Icons.edit;\n",
      "lib/widgets/menu.dart": "final a = Icon(Icons.delete);\nfinal b = Icon(LucideIcons.trash2);\n",
      "lib/widgets/cupertino.dart": "final c = Icon(CupertinoIcons.add);\n",
    },
    (dir) => {
      assert.deepEqual(checkNoMaterialIcons(dir), [
        "lib/widgets/menu.dart:1 uses Material Icons; use LucideIcons",
      ]);
    },
  );
});

test("checkNoHardcodedSettingsColors flags hex values settings.dart already names", () => {
  withRepo(
    {
      "lib/const/settings.dart":
        "static const card = Color(0xff18181b);\nstatic const primary = Color(0xFF7C3AED);\n",
      "lib/widgets/panel.dart":
        "final a = Color(0xFF18181B);\nfinal b = Color(0xff123456);\nfinal c = [Color(0xff7c3aed), Color(0xff18181b)];\n",
      "lib/widgets/map_svg_color_mapper.dart": "final a = Color(0xff18181b);\n",
      "lib/widgets/better_color_picker.dart": "final a = Color(0xff18181b);\n",
      "lib/widgets/draggable_widgets/text/placed_text_builder.dart": "final a = Color(0xff7c3aed);\n",
    },
    (dir) => {
      const found = checkNoHardcodedSettingsColors(dir);
      assert.equal(found.length, 3);
      assert.match(found[0], /^lib\/widgets\/panel\.dart:1 hardcodes Color\(0xFF18181B\)/);
      assert.match(found[1], /^lib\/widgets\/panel\.dart:3 hardcodes Color\(0xff7c3aed\)/);
      assert.match(found[2], /^lib\/widgets\/panel\.dart:3 hardcodes Color\(0xff18181b\)/);
    },
  );
});

test("checkUiCurves flags linear and bare easeIn in widgets outside their exemptions", () => {
  withRepo(
    {
      "lib/widgets/strategy_presence.dart": "curve: Curves.linear,\ncurve: Curves.easeIn,\n",
      "lib/widgets/draggable_widgets/agents/agent_widget.dart":
        "Curves.easeIn.transform(t);\ncurve: Curves.linear,\n",
      "lib/widgets/shimmer.dart":
        "curve: Curves.easeInOut,\ncurve: Curves.easeInCubic,\ncurve: Curves.linearToEaseOut,\n",
      "lib/widgets/fade.dart": "curve: Curves.easeIn,\n",
      "lib/strategy/timing.dart": "curve: Curves.linear,\n",
    },
    (dir) => {
      assert.deepEqual(checkUiCurves(dir), [
        "lib/widgets/draggable_widgets/agents/agent_widget.dart:2 uses Curves.linear on UI; use Settings.easeOut",
        "lib/widgets/fade.dart:1 uses Curves.easeIn on UI; use Settings.easeOut",
        "lib/widgets/strategy_presence.dart:2 uses Curves.easeIn on UI; use Settings.easeOut",
      ]);
    },
  );
});

test("checkNoWeb404Html flags web/404.html only when it exists", () => {
  withRepo({ "web/index.html": "<html></html>\n" }, (dir) => {
    assert.deepEqual(checkNoWeb404Html(dir), []);
  });
  withRepo({ "web/404.html": "<html></html>\n" }, (dir) => {
    assert.equal(checkNoWeb404Html(dir).length, 1);
  });
});

const hiveYaml = (types) =>
  "# Generated by Hive CE\nnextTypeId: 5\ntypes:\n" +
  Object.entries(types)
    .map(
      ([name, { typeId, nextIndex, fields }]) =>
        `  ${name}:\n    typeId: ${typeId}\n    nextIndex: ${nextIndex}\n    fields:\n` +
        Object.entries(fields)
          .map(([field, index]) => `      ${field}:\n        index: ${index}\n`)
          .join(""),
    )
    .join("");

test("checkHiveAdapterYaml accepts distinct typeIds and indices below nextIndex", () => {
  withRepo(
    {
      "lib/hive/hive_adapters.g.yaml": hiveYaml({
        A: { typeId: 0, nextIndex: 3, fields: { x: 0, y: 2 } },
        B: { typeId: 4, nextIndex: 1, fields: { x: 0 } },
      }),
    },
    (dir) => {
      assert.deepEqual(checkHiveAdapterYaml(dir), []);
    },
  );
});

test("checkHiveAdapterYaml flags duplicate typeIds, duplicate indices and indices at nextIndex", () => {
  withRepo(
    {
      "lib/hive/hive_adapters.g.yaml": hiveYaml({
        A: { typeId: 1, nextIndex: 2, fields: { x: 0, y: 0, z: 2 } },
        B: { typeId: 1, nextIndex: 1, fields: { x: 0 } },
        C: { typeId: 5, nextIndex: 1, fields: {} },
      }),
    },
    (dir) => {
      assert.deepEqual(checkHiveAdapterYaml(dir), [
        "lib/hive/hive_adapters.g.yaml: A index 0 is used by x and y",
        "lib/hive/hive_adapters.g.yaml: A.z index 2 is not below nextIndex 2",
        "lib/hive/hive_adapters.g.yaml: typeId 1 is used by A and B",
        "lib/hive/hive_adapters.g.yaml: C typeId 5 is not below nextTypeId 5",
      ]);
    },
  );
});

const ffmpegEncoder = (windowsBranch, rest = "") =>
  "class FfmpegVideoEncoder {\n" +
  "  static Future<String?> resolveBinary() async {\n" +
  "    if (Platform.isWindows) {\n" +
  windowsBranch +
  "    }\n" +
  rest +
  "    return null;\n" +
  "  }\n" +
  "}\n";

test("checkWindowsFfmpegNoPathLookup accepts ffmpeg resolved beside the executable", () => {
  withRepo(
    {
      "lib/services/video_export/ffmpeg_video_encoder.dart": ffmpegEncoder(
        "      final exeDir = File(Platform.resolvedExecutable).parent.path;\n" +
          "      if (File(p.join(exeDir, 'ffmpeg.exe')).existsSync()) return 'x';\n",
        "    final probe = await Process.run('which', ['ffmpeg']);\n",
      ),
    },
    (dir) => {
      assert.deepEqual(checkWindowsFfmpegNoPathLookup(dir), []);
    },
  );
});

test("checkWindowsFfmpegNoPathLookup flags where, PATH and working-directory lookups", () => {
  withRepo(
    {
      "lib/services/video_export/ffmpeg_video_encoder.dart": ffmpegEncoder(
        "      final probe = await Process.run('where', ['ffmpeg']);\n" +
          "      final cwd = Directory.current.path;\n",
      ),
    },
    (dir) => {
      const found = checkWindowsFfmpegNoPathLookup(dir);
      assert.equal(found.length, 4);
      assert.match(found[0], /runs `where`/);
      assert.match(found[1], /must resolve ffmpeg beside Platform\.resolvedExecutable/);
      assert.match(found[2], /uses Process\./);
      assert.match(found[3], /uses Directory\.current/);
    },
  );
});

test("checkDriveLinuxEnvParity flags a variable only one runner sets", () => {
  withRepo(
    {
      "tool/drive/run.ps1": "$env:ICARUS_DRIVE_SCRIPT = $s\n$env:ICARUS_DRIVE_OUT = $o\n$env:ICARUS_DRIVE_NEW = 1\n",
      "tool/drive/linux.dart": "'ICARUS_DRIVE_SCRIPT': s,\n'ICARUS_DRIVE_OUT': o,\n'ICARUS_DRIVE_LINUX': 1,\n",
    },
    (dir) => {
      assert.deepEqual(checkDriveLinuxEnvParity(dir), [
        "tool/drive/run.ps1 sets ICARUS_DRIVE_NEW but tool/drive/linux.dart does not",
        "tool/drive/linux.dart sets ICARUS_DRIVE_LINUX but tool/drive/run.ps1 does not",
      ]);
    },
  );
  withRepo(
    {
      "tool/drive/run.ps1": "$env:ICARUS_DRIVE_SCRIPT = $s\n",
      "tool/drive/linux.dart": "'ICARUS_DRIVE_SCRIPT': s,\n",
    },
    (dir) => {
      assert.deepEqual(checkDriveLinuxEnvParity(dir), []);
    },
  );
});

test("checkDocLinks accepts links that resolve and skips urls, fragments and code", () => {
  const dir = makeTempRepo({
    "README.md":
      "[context](CONTEXT.md) [adr](docs/adr/0001-a.md#why) [site](https://example.com) " +
      "[mail](mailto:a@b.c) [here](#top) [root](/docs/adr/0001-a.md?plain=1) [dir](docs/)\n" +
      "`[inline](missing-inline.md)`\n" +
      "```md\n[fenced](missing-fenced.md)\n```\n",
    "CONTEXT.md": "[readme][r]\n\n[r]: ./README.md\n",
    "docs/adr/0001-a.md": "[up](../../CONTEXT.md) [space](with%20space.md)\n",
    "docs/adr/with space.md": "",
    "CLAUDE.local.md": "[local](C:/Users/dara/notes.md)\n",
    "packages/shadcn_ui/README.md": "[upstream](missing.md)\n",
    "third_party/convex_rs/CHANGELOG.md": "[upstream](missing.md)\n",
  });
  try {
    assert.deepEqual(checkDocLinks(dir), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("checkDocLinks flags missing targets and paths on one machine", () => {
  const dir = makeTempRepo({
    "AGENTS.md": "Read [the adr](docs/adr/0002-gone.md#context) first.\n",
    "docs/guide.md": "[shot](file:///tmp/a.png)\n[drive](E:/Projects/icarus/x.md)\n",
    "packages/desktop_drop/ICARUS.md": "[notes](/Users/me/notes.md)\n",
    "third_party/convex_rs/ICARUS_PATCH.md": "[log](/home/me/log.md)\n",
    "tool/drive/README.md": "[ref]: ../../missing.md\n",
  });
  try {
    assert.deepEqual(checkDocLinks(dir), [
      "AGENTS.md:1: links to docs/adr/0002-gone.md#context, which does not exist",
      "docs/guide.md:1: links to a path on one machine: file:///tmp/a.png",
      "docs/guide.md:2: links to a path on one machine: E:/Projects/icarus/x.md",
      "packages/desktop_drop/ICARUS.md:1: links to a path on one machine: /Users/me/notes.md",
      "third_party/convex_rs/ICARUS_PATCH.md:1: links to a path on one machine: /home/me/log.md",
      "tool/drive/README.md:1: links to ../../missing.md, which does not exist",
    ]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
