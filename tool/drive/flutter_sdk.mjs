import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

/// The Flutter to run in [repo]: FLUTTER when set, else the version .fvmrc
/// pins. A machine can hold that version twice, and which one fvm picks
/// depends on the shell. Changing between them rebuilds everything, so the
/// first one used on this machine is remembered for every checkout.
export function flutterCommand(repo) {
  if (process.env.FLUTTER) return process.env.FLUTTER.split(" ");
  const version = JSON.parse(fs.readFileSync(path.join(repo, ".fvmrc"), "utf8")).flutter;
  const cache = process.env.XDG_CACHE_HOME || path.join(os.homedir(), ".cache");
  const remembered = path.join(cache, "icarus-drive", `flutter-${version}`);
  let sdk = fs.existsSync(remembered) ? fs.readFileSync(remembered, "utf8").trim() : "";
  if (!holdsFlutter(sdk)) {
    const asked = spawnSync("fvm", ["flutter", "--version", "--machine"], { cwd: repo, encoding: "utf8" });
    sdk = asked.stdout?.match(/"flutterRoot": "([^"]+)"/)?.[1] ?? "";
    if (!holdsFlutter(sdk)) return ["fvm", "flutter"];
    fs.mkdirSync(path.dirname(remembered), { recursive: true });
    fs.writeFileSync(remembered, `${sdk}\n`);
  }
  const flutter = path.join(sdk, "bin", "flutter");
  // Another shell's Flutter may have resolved the packages last. The build
  // reads Flutter's own sources from wherever they point.
  const packages = path.join(repo, ".dart_tool", "package_config.json");
  if (fs.existsSync(packages) && !fs.readFileSync(packages, "utf8").includes(`"file://${sdk}/packages/flutter"`)) {
    spawnSync(flutter, ["pub", "get"], { cwd: repo });
  }
  return [flutter];
}

const holdsFlutter = (sdk) => sdk !== "" && fs.existsSync(path.join(sdk, "bin", "flutter"));
