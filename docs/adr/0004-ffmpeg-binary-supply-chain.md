# ADR 0004: Video export runs a pinned LGPL ffmpeg fetched at build time

**Status:** Accepted (2026-07-31)

## Context

Video export turns a strategy's pages into an .mp4. In mid-2026 no Flutter
package encoded H.264 on Windows without either dropping Windows
(`flutter_quick_video_encoder`, `FFmpegKitNext`) or pulling in x264, which is
GPL and would make Icarus GPL (`ffmpeg_kit_flutter_new`'s flagship variant).
No pure-Dart H.264 encoder exists.

## Decision

1. Icarus runs ffmpeg as a child process, never as an in-process library.
   LGPL obligations then attach to the shipped ffmpeg files, not to Icarus.
2. On Windows the bundled ffmpeg is an LGPL build with no x264. H.264 comes
   from Media Foundation (`h264_mf`), which needs no GPL component. If it
   fails on a machine, a Max export falls back to `mpeg4`; Potato and Social
   have no fallback and fail. Other platforms use
   an ffmpeg the user installed, so `libx264` is allowed there.
3. `scripts/fetch_ffmpeg.ps1` downloads BtbN's `win64-lgpl-shared` build
   from a pinned URL and SHA-256, and the desktop and Store release scripts
   run it. Only the LGPL variants may be pinned; BtbN's GPL variants carry
   x264.
4. The build is the shared one: `ffmpeg.exe` plus its runtime DLLs, so every
   published file stays under GitHub Pages' 100 MiB blob limit. Upgrading
   means changing the URL, checksum and DLL list together.
5. The app finds ffmpeg next to its executable and writes output only to
   user-chosen or temp paths, never the read-only `WindowsApps` directory.
   The LGPL notice ships beside the binary.

## Consequences

- The repo stays small and the ffmpeg version is reproducible.
- No runtime download, so no Store-policy concern about fetching executables
  after install.
- The exact ffmpeg command line can be logged and rerun in a terminal.
