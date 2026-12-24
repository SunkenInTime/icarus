#!/usr/bin/env node
import { execFile, spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { availableParallelism, tmpdir } from "node:os";
import { join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);
const root = resolve(fileURLToPath(new URL("../..", import.meta.url)));

export const sizes = {
  fast: { first: 0, seeds: 4, steps: 100 },
  ci: { first: 0, seeds: 24, steps: 150 },
  large: { first: 0, seeds: 150, steps: 200 },
};

export const mustReach = {
  "lineup.patch rejected merge_invalid": 5,
  "lineup.patch rejected field_conflict": 3,
  "element.patch rejected field_conflict": 8,
  "element.patch failed PAGE_DELETED": 60,
  "element.delete failed PAGE_DELETED": 15,
  "lineup.patch failed PAGE_DELETED": 60,
  "page.delete applied": 20,
  "page.delete noop": 8,
  "page.restore applied": 20,
  "page.restore noop": 20,
  "page.restore rejected not_found": 5,
  "page.add failed PAGE_DELETED": 15,
  "element.add applied": 50,
  "element.add failed INVALID_PAYLOAD": 5,
  "element.add rejected already_exists": 20,
  "element.patch rejected deleted": 60,
  "element.patch applied": 120,
  "lineup.patch applied": 200,
  "strategy.patch applied": 70,
};

export function parseArgs(argv) {
  const value = (flag) => {
    const at = argv.indexOf(flag);
    return at < 0 ? undefined : argv[at + 1];
  };
  const replay = value("--replay");
  if (replay !== undefined) return { replay: resolve(replay) };
  const size = argv.includes("--large")
    ? sizes.large
    : argv.includes("--fast")
      ? sizes.fast
      : sizes.ci;
  const seed = value("--seed");
  const steps = value("--steps");
  const run = { ...size };
  if (steps !== undefined) run.steps = wholeNumber(steps, "--steps");
  if (seed !== undefined) {
    run.first = wholeNumber(seed, "--seed");
    run.seeds = 1;
  }
  const seeds = value("--seeds");
  if (seeds !== undefined) run.seeds = wholeNumber(seeds, "--seeds");
  run.full =
    !argv.includes("--fast") && seed === undefined && steps === undefined && seeds === undefined;
  run.coverage = run.full || argv.includes("--coverage");
  return run;
}

function wholeNumber(text, flag) {
  const number = Number(text);
  if (!Number.isInteger(number) || number < 0) {
    throw new Error(`${flag} takes a whole number`);
  }
  return number;
}

export function requestedSeeds(run) {
  return Array.from({ length: run.seeds }, (_, index) => run.first + index);
}

export function corpusProblems(seeds, steps, scenarios) {
  const problems = [];
  const found = scenarios.map((scenario) => scenario.seed);
  if (JSON.stringify(found) !== JSON.stringify(seeds)) {
    problems.push(`the generator made seeds ${found.join(",")}, not ${seeds.join(",")}`);
  }
  const sequences = new Map();
  for (const scenario of scenarios) {
    const sequence = JSON.stringify(scenario.ops).replaceAll(`s${scenario.seed}-`, "s-");
    if (sequences.has(sequence)) {
      problems.push(`seeds ${sequences.get(sequence)} and ${scenario.seed} hold the same ops`);
    }
    sequences.set(sequence, scenario.seed);
  }
  for (const scenario of scenarios) {
    if (scenario.ops.length !== steps || scenario.predicted.length !== steps) {
      problems.push(
        `seed ${scenario.seed} has ${scenario.ops.length} ops and ` +
          `${scenario.predicted.length} predictions, not ${steps}`,
      );
    }
  }
  return problems;
}

export function reportProblems(seeds, steps, report) {
  const problems = [];
  const found = report.map((entry) => entry.seed);
  if (JSON.stringify(found) !== JSON.stringify(seeds)) {
    problems.push(`the server compared seeds ${found.join(",")}, not ${seeds.join(",")}`);
  }
  for (const entry of report) {
    if (entry.difference === undefined && entry.compared !== steps) {
      problems.push(`seed ${entry.seed} compared ${entry.compared} ops, not ${steps}`);
    }
  }
  return problems;
}

export function storyProblems(scenarios, report) {
  const problems = [];
  const names = scenarios.map((scenario) => scenario.name);
  const compared = report.map((entry) => entry.name);
  if (JSON.stringify(compared) !== JSON.stringify(names)) {
    problems.push(`the server compared ${compared.length} merge stories and seeds, not ${names.length}`);
  }
  for (const entry of report) {
    if (entry.difference !== undefined) {
      problems.push(
        `${entry.name}, step ${entry.difference.step}: ` +
          `${entry.difference.problem ?? `${entry.difference.op.type} differs`}\n` +
          JSON.stringify(entry.difference, null, 1),
      );
    }
  }
  return problems;
}

export function missingCoverage(outcomes) {
  return Object.entries(mustReach)
    .filter(([outcome, least]) => (outcomes[outcome] ?? 0) < least)
    .map(([outcome, least]) => `${outcome}: ${outcomes[outcome] ?? 0} of at least ${least}`);
}

function dartCommand() {
  return (process.env.DART ?? "dart").split(" ");
}

async function dart(args, tool = "tool/parity_scenarios.dart") {
  const [command, ...prefix] = dartCommand();
  const { stdout, stderr } = await execFileAsync(command, [...prefix, "run", tool, ...args], {
    cwd: join(root, "packages/icarus_library"),
    maxBuffer: 64 * 1024 * 1024,
  });
  if (stdout) process.stdout.write(stdout);
  if (stderr) process.stderr.write(stderr);
}

function runVitest(args, env) {
  return new Promise((resolve, reject) => {
    const child = spawn(
      "npx",
      ["vitest", "run", "--config", "tool/library_parity/vitest.config.ts", ...args],
      { cwd: root, stdio: "inherit", env: { ...process.env, ...env } },
    );
    child.once("error", reject);
    child.once("exit", (code) => resolve(code === 0));
  });
}

// Each seed is compared against a server of its own, so the seeds are spread
// over up to four processes. The first also runs the lane's other tests.
async function compareOnAllCores(scenarios, work, firstLaneEnv) {
  const lanes = Math.max(1, Math.min(4, availableParallelism(), scenarios.length));
  const reportOf = (lane) => join(work, `report-${lane}.json`);
  const passed = await Promise.all(
    Array.from({ length: lanes }, (_, lane) => {
      const input = join(work, `scenarios-${lane}.json`);
      writeFileSync(input, JSON.stringify(scenarios.filter((_, index) => index % lanes === lane)));
      return runVitest(lane === 0 ? [] : ["tool/library_parity/parity.test.ts"], {
        PARITY_IN: input,
        PARITY_OUT: reportOf(lane),
        ...(lane === 0 ? firstLaneEnv : {}),
      });
    }),
  );
  const results = passed.map((_, lane) => JSON.parse(readFileSync(reportOf(lane), "utf8")));
  const outcomes = {};
  for (const result of results) {
    for (const [name, count] of Object.entries(result.outcomes)) {
      outcomes[name] = (outcomes[name] ?? 0) + count;
    }
  }
  return {
    passed: passed.every(Boolean),
    report: results.flatMap((result) => result.scenarios).sort((a, b) => a.seed - b.seed),
    outcomes,
  };
}

function failureFile(scenario, difference) {
  const directory = join(root, "build/library_parity");
  mkdirSync(directory, { recursive: true });
  const file = join(directory, `seed-${scenario.seed}-step-${difference.step}.json`);
  writeFileSync(
    file,
    JSON.stringify(
      {
        seed: scenario.seed,
        steps: difference.step + 1,
        generatedSteps: scenario.steps,
        dartVersion: scenario.dartVersion,
        initial: scenario.initial,
        ops: scenario.ops.slice(0, difference.step + 1),
      },
      null,
      1,
    ),
  );
  return relative(root, file);
}

async function main() {
  const run = parseArgs(process.argv.slice(2));
  const work = mkdtempSync(join(tmpdir(), "library-parity-"));
  const scenariosPath = join(work, "scenarios.json");
  const storiesPath = join(work, "stories.json");
  const storiesReportPath = join(work, "stories-report.json");
  const rulesPath = join(work, "field_rules.json");
  try {
    let seeds;
    let steps;
    const withStories = run.replay === undefined;
    if (run.replay !== undefined) {
      await Promise.all([
        dart(["replay", run.replay, scenariosPath]),
        dart([rulesPath], "tool/field_rules.dart"),
      ]);
      const recorded = JSON.parse(readFileSync(run.replay, "utf8"));
      seeds = [recorded.seed];
      steps = recorded.ops.length;
      console.log(
        `Replaying seed ${recorded.seed}: ${steps} ops, recorded with Dart ${recorded.dartVersion}`,
      );
    } else {
      await Promise.all([
        dart([
          "generate",
          join(root, "tool/library_parity/samples.json"),
          String(run.first),
          String(run.seeds),
          String(run.steps),
          scenariosPath,
        ]),
        dart([rulesPath], "tool/field_rules.dart"),
        dart(["stories", join(root, "tool/library_parity/samples.json"), storiesPath]),
      ]);
      seeds = requestedSeeds(run);
      steps = run.steps;
    }
    const scenarios = JSON.parse(readFileSync(scenariosPath, "utf8"));
    const problems = corpusProblems(seeds, steps, scenarios);
    const { report, outcomes, passed } = await compareOnAllCores(scenarios, work, {
      FIELD_RULES: rulesPath,
      ...(withStories
        ? { PARITY_STORIES: storiesPath, PARITY_STORIES_OUT: storiesReportPath }
        : {}),
    });
    problems.push(...reportProblems(seeds, steps, report));
    for (const entry of report.filter((entry) => entry.difference !== undefined)) {
      const scenario = scenarios.find((candidate) => candidate.seed === entry.seed);
      const file = failureFile(scenario, entry.difference);
      problems.push(
        `seed ${entry.seed}, step ${entry.difference.step}: ` +
          `${entry.difference.problem ?? `${entry.difference.op.type} differs`}\n` +
          `${JSON.stringify(entry.difference, null, 1)}\n` +
          `Replay these ops: node tool/library_parity/run.mjs --replay ${file}\n` +
          `Regenerate them: node tool/library_parity/run.mjs --seed ${entry.seed} --steps ${entry.difference.step + 1}`,
      );
    }
    if (run.coverage) problems.push(...missingCoverage(outcomes));
    if (process.argv.includes("--counts")) {
      for (const [outcome, count] of Object.entries(outcomes).sort((a, b) => b[1] - a[1])) {
        console.log(`${String(count).padStart(6)} ${outcome}`);
      }
    }
    let stories = [];
    if (withStories) {
      const named = JSON.parse(readFileSync(storiesPath, "utf8"));
      stories = JSON.parse(readFileSync(storiesReportPath, "utf8")).scenarios;
      problems.push(...storyProblems(named, stories));
    }
    const compared = [...report, ...stories].reduce((total, entry) => total + entry.compared, 0);
    console.log(
      `${compared} ops in ${report.length} seeded sequences and ${stories.length} ` +
        `merge stories and merge seeds matched convex/ops.ts`,
    );
    for (const problem of problems) console.error(problem);
    if (!passed || problems.length > 0) process.exitCode = 1;
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) main();
