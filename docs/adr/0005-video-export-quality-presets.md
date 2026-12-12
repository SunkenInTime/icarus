# ADR 0005: Video export offers Potato, Social, and Max quality presets

**Status:** Accepted (2026-08-15)

## Context

Video export used to be one setting: 1080p, 60 fps, one encoder quality, so
file size grew with strategy length. Users share these on Discord, whose
attachment limits vary by account and server and keep changing. A raw bitrate
field would make users do file-size arithmetic. H.265 compresses better, but
its Media Foundation encoder and playback support vary across Windows
installs, so H.264 stays the default.

Resolution is a poor proxy for a smaller, clearer tactical video. On a
22-second tactical-motion clip, 1080p beat 720p at 300 and 450 kbps. Only at
the 250 kbps readable floor did 720p score higher (VMAF 84.2 against 80.2).
The benchmark is directional; visual metrics depend on content and machine.

## Decision

1. One **Quality** setting with outcome presets, not codec or bitrate
   controls: **Potato** (best effort near 10 MiB), **Social** (near 20 MiB,
   selected each time the dialog opens), and **Max** (1080p60, quality first).
   The choice is not saved to preferences.
2. Potato and Social derive their bitrate from the planned duration, capped
   at Max's request and floored at a readable 250 kbps. They render at 30 fps
   instead of rendering 60 and dropping half the frames.
3. Potato drops to 720p only when its bitrate hits the floor, and the dialog
   shows which resolution the chosen length gets. Pages still render at 1080p
   and ffmpeg downscales once, so the renderer keeps one coordinate system.
4. An oversized result gets one proportionally lower-bitrate retry when a
   lower readable bitrate remains, at or above the 250 kbps floor. After
   that the video is saved even if it is over target: a changing external
   limit never stops a user finishing their work.
5. Size-targeted presets do not fall back to MPEG-4 Part 2 when H.264 fails,
   because that encoder targets quality and cannot follow a size target. Max
   keeps the fallback.

## Consequences

- Users pick limited upload, ordinary sharing, or best quality without
  knowing what a codec is.
- At 30 fps a 30-page strategy renders 407 frames instead of 755, nearly
  halving the slowest phase.
- Very long or busy exports can exceed the target.
- H.265 remains a possible opt-in preset, never a hidden dependency of the
  sharing presets.
