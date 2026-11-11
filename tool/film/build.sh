#!/usr/bin/env bash
# Builds the Linux driver build tool/film/shoot.sh runs. The Linux runner
# doesn't build the replay decoder the way the Windows one does, so this
# builds it with cargo and puts it where the app looks for it.
set -euo pipefail
cd "$(dirname "$0")/../.."
fvm flutter build linux --release --no-tree-shake-icons \
  --dart-define=ICARUS_CLOUD_ENVIRONMENT=development --dart-define=ICARUS_DRIVE=true
cargo build --release --locked --lib --manifest-path native/replay/Cargo.toml \
  --target-dir build/linux/replay-cargo
cp build/linux/replay-cargo/release/libicarus_replay.so build/linux/x64/release/bundle/lib/
echo "built build/linux/x64/release/bundle/icarus"
