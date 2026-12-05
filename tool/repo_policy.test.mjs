import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  checkCrossTestMainImports,
  checkHiveReadsBoundary,
  checkImportLayers,
  checkLintSuppressions,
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

test("checkHiveReadsBoundary flags box access outside hive_reads.dart", () => {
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

test("checkLintSuppressions rejects unallowlisted Dart and TS suppressions", () => {
  const dir = makeTempRepo({
    "lib/widgets/foo.dart":
      "// ignore_for_file: prefer_const_constructors\n" +
      "// ignore: avoid_print\n" +
      "void f() {}\n",
    "lib/collab/generated/ok.dart":
      "// ignore_for_file: prefer_const_constructors\n",
    "convex/bad.ts":
      "// @ts-ignore\n" +
      "/* eslint-disable */\n" +
      "export const x = 1;\n",
    "convex/lib/ok.typecheck.ts":
      "// @ts-expect-error negative type test\n" +
      "export const y = 1;\n",
  });
  try {
    const found = checkLintSuppressions(dir);
    assert.equal(found.length, 4);
    assert.match(found[0], /lib\/widgets\/foo\.dart:1.*prefer_const_constructors/);
    assert.match(found[1], /lib\/widgets\/foo\.dart:2.*avoid_print/);
    assert.match(found[2], /convex\/bad\.ts:1.*@ts-ignore/);
    assert.match(found[3], /convex\/bad\.ts:2.*eslint-disable/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
