// The app's program and native libraries take most of a first build and rarely
// change, so checkouts lend them to each other. A checkout always builds its
// own Dart code, assets and hook libraries, so its own code runs from the
// first frame, with its own server's address.

import { execFileSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const store = path.join(process.env.XDG_CACHE_HOME || path.join(os.homedir(), ".cache"), "icarus-drive", "native");
const kept = 3;

/// Everything the native build reads. Pub plugins are pinned by pubspec.lock,
/// and the Rust toolchains by files in these folders.
const sources = [
  "pubspec.lock", "pubspec_overrides.yaml", ".fvmrc", "linux", "native", "third_party",
  // Without :(glob), git's * would cross into packages/*/lib too.
  ":(glob)packages/*/linux/**", ":(glob)packages/*/hook/**", ":(glob)packages/*/pubspec.yaml",
];
const tools = [
  "clang --version", "cmake --version", "rustc +stable -vV", "pkg-config --modversion gtk+-3.0 epoxy glib-2.0",
];
const settings = ["CC", "CXX", "CFLAGS", "CXXFLAGS", "LDFLAGS", "RUSTFLAGS", "CARGO_BUILD_TARGET"];

/// What each file the native build reads holds now, by its name in [repo].
export function nativeSources(repo, also = []) {
  const listed = execFileSync("git", ["ls-files", "-z", "-co", "--exclude-standard", "--", ...sources, ...also], { cwd: repo, encoding: "utf8" });
  const holds = new Map();
  for (const name of [...new Set(listed.split("\0").filter(Boolean))].sort()) {
    const file = path.join(repo, name);
    const stat = fs.lstatSync(file, { throwIfNoEntry: false });
    if (stat !== undefined) holds.set(name, hash(stat.isSymbolicLink() ? fs.readlinkSync(file) : fs.readFileSync(file)));
  }
  return holds;
}

/// Gets a borrowed app ready to start in [repo], or says to build it. [run]
/// runs a program there and answers { code, text }; [defines] are the
/// launcher's own --dart-define values. Answers what to tell the user, the
/// arguments `flutter run` needs, and what to do once the app is up. Null
/// means the Dart code doesn't build.
export async function nativeBuild({ repo, home, flutter, defines, run }) {
  const at = (...parts) => path.join(repo, ...parts);
  const built = at("build/linux/x64/debug");
  const compilers = path.join(built, "CMakeCache.txt");
  // Only a Flutter found by flutterCommand is known by its folder.
  if (process.env.FLUTTER || flutter.length > 1) {
    return { said: "native build: built here, because it isn't known which Flutter this is", args: [] };
  }
  const sdk = path.dirname(path.dirname(flutter[0]));
  const version = JSON.parse(fs.readFileSync(path.join(sdk, "bin/cache/flutter.version.json"), "utf8"));

  async function must(program, args) {
    const { code, text } = await run(program, args, { quiet: true });
    if (code !== 0) throw new Error(`${program} ${args[0]} failed: ${text.slice(-500)}`);
    return text;
  }

  /// What the native build would read now, the name that gives it in the
  /// store, and when its files last changed.
  async function look() {
    const inputs = Object.fromEntries(nativeSources(repo));
    const times = Object.keys(inputs).map((name) => `${name} ${fs.lstatSync(at(name), { throwIfNoEntry: false })?.mtimeMs}`);
    for (const tool of tools) inputs[tool] = (await run(...split(tool), { quiet: true })).text;
    for (const name of settings) inputs[name] = process.env[name] ?? "";
    inputs["Flutter's engine"] = version.engineRevision;
    inputs["Flutter itself"] = version.frameworkRevision;
    inputs.machine = process.arch;
    inputs["how it was built"] = "from an empty folder";
    return { inputs, name: hash(JSON.stringify(inputs)).slice(0, 24), times: times.join("\n") };
  }

  if ((await run(flutter[0], ["pub", "get"])).code !== 0) return null;
  const before = await look();
  const entry = path.join(store, before.name);
  const app = path.join(home, "app");
  const stored = fs.existsSync(entry);
  if (!stored || !(await borrow(entry, app, must))) {
    const lendable = startsEmpty(built);
    return {
      said:
        `native build: built here, because ${stored ? "the stored one isn't whole" : difference(before.inputs)}` +
        (lendable ? "" : "; not stored, because this checkout had built before"),
      args: [],
      async started() {
        if (!lendable) return;
        const after = await look();
        if (after.name !== before.name || after.times !== before.times) {
          return console.log("native build not stored: its sources changed while it was building");
        }
        // One that couldn't be borrowed isn't whole.
        if (stored) fs.rmSync(entry, { recursive: true, force: true });
        await keep(entry, before.inputs);
      },
    };
  }

  // Build hooks ask CMake's cache which compiler to use.
  if (!fs.existsSync(compilers)) {
    fs.mkdirSync(built, { recursive: true });
    fs.copyFileSync(path.join(app, "compilers.txt"), compilers);
  }
  const begun = new Date();
  // As linux/flutter/CMakeLists.txt asks for it, so both share what is built.
  const all = [
    ...defines,
    `FLUTTER_VERSION=${version.frameworkVersion}`,
    `FLUTTER_CHANNEL=${version.channel}`,
    `FLUTTER_GIT_URL=${version.repositoryUrl}`,
    `FLUTTER_FRAMEWORK_REVISION=${version.frameworkRevision.slice(0, 10)}`,
    `FLUTTER_ENGINE_REVISION=${version.engineRevision.slice(0, 10)}`,
    `FLUTTER_DART_VERSION=${version.dartSdkVersion.split(" ")[0]}`,
  ];
  const assembled = await run(flutter[0], [
    "assemble", "--no-version-check", "--output=build",
    "-dTargetPlatform=linux-x64", "-dTrackWidgetCreation=true", "-dBuildMode=debug",
    `-dTargetFile=${at("lib/main.dart")}`, "-dTreeShakeIcons=false", "-dDartObfuscation=false",
    `--DartDefines=${all.map((define) => Buffer.from(define).toString("base64")).join(",")}`,
    "debug_bundle_linux-x64_assets",
  ]);
  if (assembled.code !== 0) return null;
  fs.mkdirSync(path.join(app, "data"), { recursive: true });
  await must("cp", ["-a", "--reflink=auto", at("build/flutter_assets"), at("linux/flutter/ephemeral/icudtl.dat"), path.join(app, "data")]);
  await must("cp", ["-aL", "--reflink=auto", ...ownLibraries(), path.join(app, "lib")]);
  // Flutter compiles from here on starting with this file, and reads again
  // every source newer than it. An edit made since [begun] is one.
  const start = path.join(home, "start.dill");
  await must("cp", ["--reflink=auto", path.join(app, "data/flutter_assets/kernel_blob.bin"), start]);
  fs.utimesSync(start, begun, begun);
  return {
    said: "native build: reused, because a stored one was made from the same native sources",
    args: ["--no-pub", `--use-application-binary=${path.join(app, "icarus")}`, `--initialize-from-dill=${start}`],
  };

  /// The libraries that come with Flutter and from build hooks. They are
  /// never lent.
  function ownLibraries() {
    const hooks = at("build/native_assets/linux");
    return [at("linux/flutter/ephemeral/libflutter_linux_gtk.so"), ...fs.readdirSync(hooks).map((name) => path.join(hooks, name))];
  }

  async function keep(entry, inputs) {
    fs.mkdirSync(store, { recursive: true });
    const draft = path.join(store, `.draft-${randomBytes(6).toString("hex")}`);
    fs.mkdirSync(draft);
    await must("cp", ["-a", "--reflink=auto", path.join(built, "bundle/icarus"), path.join(built, "bundle/lib"), draft]);
    for (const library of ownLibraries()) fs.rmSync(path.join(draft, "lib", path.basename(library)), { force: true });
    fs.writeFileSync(
      path.join(draft, "compilers.txt"),
      fs.readFileSync(compilers, "utf8").split("\n").filter((line) => /^CMAKE_(AR|CXX_COMPILER|LINKER):/.test(line)).join("\n") + "\n",
    );
    const files = Object.fromEntries(filesIn(draft).map((name) => [name, fs.statSync(path.join(draft, name)).size]));
    fs.writeFileSync(path.join(draft, "entry.json"), JSON.stringify({ files, inputs }));
    // The box can lose power. The name must not reach the disk before the files.
    await must("sync", [...filesIn(draft).map((name) => path.join(draft, name)), draft]);
    try {
      fs.renameSync(draft, entry);
      console.log(`native build stored as ${path.basename(entry)}`);
    } catch (error) {
      fs.rmSync(draft, { recursive: true, force: true });
      if (error.code !== "ENOTEMPTY" && error.code !== "EEXIST") throw error;
    }
    prune();
  }
}

/// Whether the build about to run makes everything itself. A build on top of an
/// earlier one goes by file dates, and can keep a plugin's old version after
/// pubspec.lock changes, so it is never lent.
function startsEmpty(built) {
  const holds = fs.existsSync(built) ? fs.readdirSync(built) : [];
  // Borrowing leaves only the compilers behind.
  if (holds.length === 1 && holds[0] === "CMakeCache.txt") fs.rmSync(built, { recursive: true });
  return !fs.existsSync(built) || fs.readdirSync(built).length === 0;
}

/// Copies [entry] to [app]. False when there is none, or it isn't whole.
async function borrow(entry, app, must) {
  try {
    const { files } = JSON.parse(fs.readFileSync(path.join(entry, "entry.json"), "utf8"));
    fs.rmSync(app, { recursive: true, force: true });
    await must("cp", ["-a", "--reflink=auto", entry, app]);
    for (const [name, size] of Object.entries(files)) {
      if (fs.statSync(path.join(app, name)).size !== size) return false;
    }
    fs.utimesSync(entry, new Date(), new Date());
    return true;
  } catch {
    return false;
  }
}

function entries() {
  if (!fs.existsSync(store)) return [];
  return fs
    .readdirSync(store)
    .map((name) => ({ name, folder: path.join(store, name) }))
    // Another checkout may be tidying up at the same time.
    .map((entry) => ({ ...entry, used: fs.statSync(entry.folder, { throwIfNoEntry: false })?.mtimeMs ?? 0 }))
    .sort((a, b) => b.used - a.used);
}

/// How [inputs] differ from the stored build used last.
function difference(inputs) {
  const last = entries().find(({ name }) => !name.startsWith("."));
  if (last === undefined) return "none is stored yet";
  let other;
  try {
    other = JSON.parse(fs.readFileSync(path.join(last.folder, "entry.json"), "utf8")).inputs;
  } catch {
    return "the stored one can't be read";
  }
  const changed = [...new Set([...Object.keys(inputs), ...Object.keys(other)])].filter((name) => inputs[name] !== other[name]);
  const more = changed.length > 3 ? ` and ${changed.length - 3} more` : "";
  return `the stored one differs in ${changed.slice(0, 3).join(", ")}${more}`;
}

function prune() {
  const all = entries();
  const whole = all.filter(({ name }) => !name.startsWith("."));
  const abandoned = all.filter(({ name, used }) => name.startsWith(".") && Date.now() - used > 60 * 60 * 1000);
  for (const { folder } of [...whole.slice(kept), ...abandoned]) fs.rmSync(folder, { recursive: true, force: true });
}

const hash = (data) => createHash("sha256").update(data).digest("hex");

function split(command) {
  const [program, ...args] = command.split(" ");
  return [program, args];
}

const filesIn = (folder) =>
  fs
    .readdirSync(folder, { recursive: true, withFileTypes: true })
    .filter((entry) => !entry.isDirectory())
    .map((entry) => path.relative(folder, path.join(entry.parentPath, entry.name)));
