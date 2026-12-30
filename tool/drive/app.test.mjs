import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { liveSession } from "./live_session.mjs";

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

test("a password isn't repeated when a step is written wrong", () => {
  for (const words of [
    ["type", "hunter2", "hunter2"],
    ['{"typeText":hunter2}'],
    ['{"typeText":"hunter2"'],
    ["typeText", "hunter2"],
    ["{typeText:", "hunter2}"],
  ]) {
    const { status, stdout, stderr } = spawnSync(process.execPath, [path.join(repo, "tool/drive/app"), "do", ...words], { encoding: "utf8" });
    assert.equal(status, 2, stderr);
    assert.match(stdout, /step 1 \(type/);
    assert.doesNotMatch(stdout + stderr, /hunter2/);
  }
});

async function dies(asked, during) {
  const app = { exited: false, builtFrom: new Map() };
  app.flutter = {
    async extension(_, { request }) {
      const { step } = JSON.parse(request);
      if (step && ("type" in step || "tpyeText" in step)) {
        app.exited = true;
        return { error: "the app is gone" };
      }
      return { result: { failed: null, skipped: null, size: step?.resize ?? [1600, 900], steps: ["waitAppReady", "tapIcon", "resize", "signIn", "waitText", "waitStill", "type"], earlier: [], errors: [], busy: null } };
    },
  };
  const live = liveSession({
    repo,
    app: () => app,
    builtFrom: () => new Map(),
    load: async () => ({ problem: null }),
    newRun: () => ({ id: "run", out: "out", log: "log" }),
    settingsFor: () => ({}),
    words: () => "",
  });
  assert.equal((await live.up({})).problem, undefined);
  const answer = await live.take({ steps: [asked] });
  assert.equal(answer.crash.during, during);
  assert.doesNotMatch(JSON.stringify([answer, live.status()]), /hunter2/);
}

test("a password isn't kept when the app dies before it can refuse", async () => {
  await dies({ step: { type: "hunter2" }, said: "type hunter2" }, "type …");
  await dies({ step: { tpyeText: "hunter2" }, said: "'{\"tpyeText\":\"hunter2\"}'" }, '{"tpyeText":"…"}');
});
