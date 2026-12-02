#!/usr/bin/env bash
# Runs the engine's command line (jev_cli) on an arm64 phone over adb, outside the app, and pulls the PNG back.
# Build it first: native/build-jev-android.cmd jev_cli (or the cmake commands in docs/BUILDING.md).
# Usage: tools/jev_run_phone.sh <tag> "<prompt>" [seed] [extra jev_cli args]
#   env: MODELS=<folder with Qwen3.5-4B-Q4_K_M.gguf, jev-heads.gguf, jev-lora.gguf>  OUT=build/phone  THREADS=4
#        MASK=<taskset mask of the big cores, e.g. f0 when they are cpu4-7>  ANDROID_SERIAL=<device, if several>
# The models need ~5 GB of free memory: the script refuses to start with less, and marks the process as the first one
# the kernel kills (oom_score_adj 1000) so a phone under pressure loses the run, not the system.
set -u
export MSYS_NO_PATHCONV=1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS="${MODELS:-$ROOT/models}"
OUT="${OUT:-$ROOT/build/phone}"
THREADS="${THREADS:-4}"
MASK="${MASK:-}"
DEV=/data/local/tmp/jev
tag="${1:-run}"; prompt="${2:-A lone pine tree on a small island in a calm lake at dawn.}"; seed="${3:-0}"; shift 3 2>/dev/null || shift $#
mkdir -p "$OUT"
host_path() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

push_if_needed() { # <local> <remote>
  [ -f "$1" ] || { echo "missing $1"; exit 1; }
  local lsz rsz
  lsz=$(stat -c %s "$1"); rsz=$(adb shell "stat -c %s $2 2>/dev/null" | tr -d '\r')
  if [ "$lsz" != "$rsz" ]; then echo "push $(basename "$1") ($lsz bytes)"; adb push "$(host_path "$1")" "$2" >/dev/null || exit 1; fi
}
adb shell "mkdir -p $DEV"
push_if_needed "$ROOT/native/build-jev-android/jev_cli" "$DEV/jev_cli"; adb shell "chmod 755 $DEV/jev_cli"
push_if_needed "$MODELS/Qwen3.5-4B-Q4_K_M.gguf" "$DEV/Qwen3.5-4B-Q4_K_M.gguf"
push_if_needed "$MODELS/jev-heads.gguf" "$DEV/jev-heads.gguf"
push_if_needed "$MODELS/jev-lora.gguf"  "$DEV/jev-lora.gguf"

avail=$(adb shell "grep MemAvailable /proc/meminfo" | tr -dc '0-9')
echo "MemAvailable ${avail} kB"
[ "${avail:-0}" -ge 5000000 ] || { echo "refused: less than 5 GB of free memory"; exit 2; }

pin=""; [ -n "$MASK" ] && pin="taskset $MASK"
adb shell "rm -rf $DEV/frames; mkdir -p $DEV/frames"
adb shell "cd $DEV && echo 1000 > /proc/self/oom_score_adj && exec $pin ./jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf --lora jev-lora.gguf \
  -p \"$prompt\" --seed $seed -t $THREADS --frames $DEV/frames -o $DEV/out.png $*" 2>&1 | tr -d '\r' > "$OUT/$tag.log"
tail -n 12 "$OUT/$tag.log"
adb pull "$DEV/out.png" "$(host_path "$OUT")/$tag.png" >/dev/null 2>&1 && echo "image: $OUT/$tag.png"
rm -rf "$OUT/$tag-frames"; adb pull "$DEV/frames" "$(host_path "$OUT")/$tag-frames" >/dev/null 2>&1 && echo "decoder previews: $OUT/$tag-frames"
