#!/usr/bin/env bash
# Films the app on this Linux box: runs a driver build through a script on a
# display nobody sees, the way tool/drive/run.ps1 does on Windows. The filming
# steps are listed at the top of lib/dev/drive/film.dart, the rest at the top
# of lib/dev/drive/drive.dart.
#
#   tool/film/shoot.sh <out> <script.json> [--account <email>]
#       [--companion <script.json>] [--companion-account <email>]
#       [--timeout <seconds>]
#
# <out> must be new or empty. It gets the logs, the app's library and sign-in
# (so a run never touches another's), and whatever the script writes to
# {out}. --companion runs a second instance at the same time, signed in to
# the same account like a second device, or to --companion-account like a
# teammate; the two wait for each other with signal / waitSignal steps.
# Passwords come from ~/.agents/secrets/icarus/test-accounts.md and only reach
# the app's environment.
#
# Build first:
#   fvm flutter build linux --release --no-tree-shake-icons \
#     --dart-define=ICARUS_CLOUD_ENVIRONMENT=development --dart-define=ICARUS_DRIVE=true
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
exe=$root/build/linux/x64/release/bundle/icarus
accounts=$HOME/.agents/secrets/icarus/test-accounts.md
out=$1
script=$2
shift 2
account= companion= companion_account= timeout=900
while (($#)); do
  case $1 in
    --account) account=$2 ;;
    --companion) companion=$2 ;;
    --companion-account) companion_account=$2 ;;
    --timeout) timeout=$2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift 2
done

mkdir -p "$out"
out=$(cd "$out" && pwd)
if [ -n "$(ls -A "$out")" ]; then echo "$out is not empty; give each run a new one" >&2; exit 2; fi
mkdir "$out/signals"

# One hidden display for every run, drawn by the graphics chip. The app's
# window can be any size on it: the film reads the app's own picture, not
# the display's.
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
socket=icarus-film
if [ ! -S "$XDG_RUNTIME_DIR/$socket" ]; then
  setsid -f weston --backend=headless --renderer=gl --width=1920 --height=1080 \
    --socket=$socket >"$XDG_RUNTIME_DIR/$socket.log" 2>&1
  for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/$socket" ] && break; sleep 0.1; done
fi

password() {
  awk -F'|' -v email="$1" '{ e=$2; gsub(/^ +| +$/, "", e) } e == email { p=$3; gsub(/^ +| +$/, "", p); print p; exit }' "$accounts"
}

run=$(head -c4 /dev/urandom | od -An -tx1 | tr -d ' \n')
pids=()
names=()
start() {
  local name=$1 path=$2 email=$3 pass=
  if [ -n "$email" ]; then
    pass=$(password "$email")
    [ -n "$pass" ] || { echo "no row for $email in $accounts" >&2; exit 2; }
  fi
  env -u DISPLAY GDK_BACKEND=wayland WAYLAND_DISPLAY=$socket \
    ICARUS_DRIVE_SCRIPT="$(realpath "$path")" ICARUS_DRIVE_LOG="$out/$name.log" \
    ICARUS_DRIVE_RUN="$run" ICARUS_DRIVE_OUT="$out" \
    ICARUS_DRIVE_SIGNALS="$out/signals" ICARUS_DRIVE_SESSION="$out/session-$name.json" \
    ICARUS_DRIVE_EMAIL="$email" ICARUS_DRIVE_PASSWORD="$pass" \
    XDG_DATA_HOME="$out/data-$name" XDG_CONFIG_HOME="$out/config-$name" \
    timeout "$timeout" "$exe" "--hive-store-dir=$out/store-$name" \
    >"$out/$name-app.out" 2>&1 &
  pids+=($!)
  names+=("$name")
}

start main "$script" "$account"
if [ -n "$companion" ]; then start companion "$companion" "${companion_account:-$account}"; fi

clean=0
for i in "${!pids[@]}"; do
  wait "${pids[$i]}" || true
  name=${names[$i]}
  log=$out/$name.log
  grep -E ' (FAIL|FLUTTER-ERROR|MISPLACED|FILM FAILED) ' "$log" 2>/dev/null | cut -c1-400 | sed "s/^/$name: /" || true
  summary=$(grep ' SUMMARY ' "$log" 2>/dev/null | tail -1 || true)
  echo "$name: ${summary:-no SUMMARY (the script never finished)}"
  grep ' FILM stop ' "$log" 2>/dev/null | sed "s/^.*FILM stop /$name: filmed /" || true
  [[ $summary == *CLEAN ]] || clean=1
done
echo "logs and footage: $out"
exit $clean
