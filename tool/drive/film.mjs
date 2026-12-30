// A film of the app's own screen. The driver moves its mouse inside the app,
// so nothing shows on the screen: the pointer is drawn in afterwards.

import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const rate = 15;

/// Films [width] by [height] of [display] into [file]. Answers how to stop,
/// and then when the film began, in milliseconds.
export function film({ display, x, y, width, height, file }) {
  const even = (n) => n - (n % 2);
  const camera = spawn(
    "ffmpeg",
    ["-hide_banner", "-y", "-f", "x11grab", "-draw_mouse", "0", "-framerate", String(rate), "-video_size", `${even(width)}x${even(height)}`, "-i", `${display}+${x},${y}`, "-c:v", "libx264", "-preset", "ultrafast", "-qp", "0", file],
    { stdio: ["pipe", "ignore", "pipe"] },
  );
  // Without this, telling one that never started to stop would throw.
  camera.stdin.on("error", () => {});
  let said = "";
  camera.stderr.on("data", (chunk) => (said += chunk));
  const ended = new Promise((resolve) => {
    camera.once("error", (error) => resolve(error.code === "ENOENT" ? missing("ffmpeg") : error.message));
    camera.once("exit", (code) => resolve(code === 0 ? null : said.slice(-300)));
  });
  return {
    async stop() {
      if (camera.exitCode === null) camera.stdin.end("q");
      const problem = await Promise.race([ended, new Promise((resolve) => setTimeout(resolve, 10_000, "ffmpeg didn't stop"))]);
      if (problem !== null) camera.kill("SIGKILL");
      const began = /start: ([\d.]+)/.exec(said);
      return { problem: problem ?? (began ? null : "ffmpeg didn't say when it began"), began: Number(began?.[1]) * 1000 };
    },
  };
}

/// Draws the pointer's [track], a list of [time, x, y, pressed], into [file]
/// and makes a GIF of it at [gif]. One longer than 20 seconds is sped up.
export function develop({ file, began, track, gif }) {
  const folder = path.dirname(file);
  const [arrow, ring, moves] = ["arrow.png", "ring.png", "moves.txt"].map((name) => path.join(folder, name));
  run("convert", ["-size", "26x32", "xc:none", "-fill", "white", "-stroke", "black", "-strokewidth", "1.6", "-draw", "polygon 2,2 2,24 7.5,19 11.5,28 15.5,26.3 11.6,17.6 19,17.2", arrow]);
  run("convert", ["-size", "44x44", "xc:none", "-fill", "#a855f766", "-stroke", "#c084fc", "-strokewidth", "2.5", "-draw", "circle 22,22 22,4", ring]);
  const seconds = Number(run("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", file]));
  const away = -100;
  const lines = [];
  let next = 0;
  let at = [0, away, away, false];
  let pressedUntil = 0;
  for (let frame = 0; frame < seconds * rate; frame++) {
    const now = began + (frame / rate) * 1000;
    while (next < track.length && track[next][0] <= now) {
      at = track[next++];
      // A press is shorter than a frame or two.
      if (at[3]) pressedUntil = at[0] + 300;
    }
    const [, x, y, pressed] = at;
    const shown = pressed || now < pressedUntil;
    lines.push(`${(frame / rate).toFixed(3)} overlay@arrow x ${x - 2}, overlay@arrow y ${y - 2}, overlay@ring x ${shown ? x - 22 : away}, overlay@ring y ${shown ? y - 22 : away};`);
  }
  fs.writeFileSync(moves, lines.join("\n"));
  const speed = Math.max(1, seconds / 20);
  run("ffmpeg", [
    "-v", "error", "-y", "-i", file, "-loop", "1", "-i", ring, "-loop", "1", "-i", arrow,
    "-filter_complex",
    `[0:v]sendcmd=f=${moves}[screen];[screen][1:v]overlay@ring=x=${away}:y=${away}:shortest=1[pressed];[pressed][2:v]overlay@arrow=x=${away}:y=${away}:shortest=1,` +
      `setpts=PTS/${speed},fps=12,scale='min(960,iw)':-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[colors];[b][colors]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle`,
    gif,
  ]);
  for (const made of [file, arrow, ring, moves]) fs.rmSync(made, { force: true });
  return { seconds: seconds / speed, speed };
}

const missing = (program) => `This needs ${program}. Install it with: sudo apt-get install -y imagemagick ffmpeg`;

/// Runs a program and answers what it printed.
export function run(program, args, options = {}) {
  const { status, stdout, stderr, error } = spawnSync(program, args, { encoding: "utf8", maxBuffer: 1 << 26, ...options });
  if (error?.code === "ENOENT") throw new Error(missing(program));
  if (status !== 0) throw new Error(`${program} ${args[0]} failed: ${(stderr || String(error)).slice(-600)}`);
  return stdout;
}
