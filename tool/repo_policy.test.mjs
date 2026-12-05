import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  checkCrossTestMainImports,
  checkDuplicateConvexHelpers,
  checkHiveReadsBoundary,
  checkImportLayers,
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
