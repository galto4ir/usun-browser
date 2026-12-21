#!/bin/bash
# Benchmarks the built app with throwaway data folders (never your own):
#   launch   median time to the first page loaded, over 5 runs (plus process wall time)
#   20 tabs  time to open and load 20 local pages
#   memory   resident memory of the app and its helpers with those 20 tabs loaded
#   switch   tab and profile switches with 20 loaded tabs in each of two profiles: how long
#            the call takes and the longest frame after it (the stutter you see)
# CONFIG=Release scripts/bench.sh benchmarks the optimized build (make release first).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-Debug}"
APP="$ROOT/build/DerivedData/Build/Products/$CONFIG/Usun Browser.app"
BIN="$APP/Contents/MacOS/Usun Browser"
[ -x "$BIN" ] || { echo "App not built: run 'make build CONFIG=$CONFIG'" >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PAGE="file://$ROOT/tests/Fixtures/smoke.html"

# launch NAME SCENARIO HOLD -> writes $WORK/NAME.json, leaves the app running for HOLD s.
# Sets $pid (not echoed: an app started inside $(...) is not this shell's child to wait for).
launch() {
  local name="$1" scenario="$2" hold="$3"
  mkdir -p "$WORK/$name"
  USUN_DATA_ROOT="$WORK/$name" USUN_SMOKE_URL="$PAGE" USUN_SMOKE_TITLE="Usun Smoke OK" \
  USUN_SMOKE_SCENARIO="$scenario" USUN_SMOKE_OUT="$WORK/$name.json" USUN_SMOKE_TIMEOUT=60 \
  USUN_SMOKE_HOLD="$hold" "$BIN" >"$WORK/$name.log" 2>&1 &
  pid=$!
}
wait_for() { for _ in $(seq 1 240); do [ -f "$1" ] && return 0; sleep 0.25; done; echo "timed out: $1" >&2; exit 1; }
# ms FILE -> the result's elapsedMs; fails (with a message) if it has none.
ms() {
  local value
  value="$(grep -oE '"elapsedMs":[0-9]+' "$1" | cut -d: -f2 || true)"
  [ -n "$value" ] || { echo "no elapsedMs in $1: $(cat "$1")" >&2; return 1; }
  echo "$value"
}

echo "Usun Browser benchmark ($CONFIG, $(sysctl -n machdep.cpu.brand_string))"

# library: opening, closing and scrolling the Library over ~150 made-up downloads, and
# toggling a sidebar folder (BENCH_ONLY=library runs only this).
bench_library() {
  local dl="$WORK/downloads"
  mkdir -p "$dl"
  for i in $(seq 1 40); do cp "$ROOT/tests/Fixtures/smoke.html" "$dl/page-$i.html"; done
  for i in $(seq 1 30); do printf 'Note %s\n' "$i" >"$dl/note-$i.txt"; done
  for i in $(seq 1 30); do cupsfilter "$dl/note-$i.txt" >"$dl/doc-$i.pdf" 2>/dev/null || cp "$dl/note-$i.txt" "$dl/doc-$i.pdf"; done
  python3 -I "$ROOT/scripts/make-pngs.py" "$dl" 25
  for i in $(seq 1 15); do (cd "$dl" && zip -q "archive-$i.zip" "note-$i.txt"); mkdir -p "$dl/folder-$i"; done
  USUN_DOWNLOADS_DIR="$dl" launch library bench-library 0
  wait "$pid" || true
  grep -q '"ok":true' "$WORK/library.json" 2>/dev/null || { echo "library run failed" >&2; tail -20 "$WORK/library.log" >&2; exit 1; }
  echo "files: $(ls "$dl" | wc -l | tr -d ' ')"
  grep -o 'Usun bench: .*' "$WORK/library.log" | sed 's/^Usun bench: /library: /'
}
if [ "${BENCH_ONLY:-}" = library ]; then bench_library; exit 0; fi

# resize: dragging the window's width and the sidebar's edge (BENCH_ONLY=resize runs only this).
bench_resize() {
  launch resize bench-resize 0
  wait "$pid" || true
  grep -q '"ok":true' "$WORK/resize.json" 2>/dev/null || { echo "resize run failed" >&2; tail -20 "$WORK/resize.log" >&2; exit 1; }
  grep -o 'Usun bench: .*' "$WORK/resize.log" | sed 's/^Usun bench: /resize: /'
  USUN_BENCH_START=1 launch resize-start bench-resize 0
  wait "$pid" || true
  grep -q '"ok":true' "$WORK/resize-start.json" 2>/dev/null || { echo "resize (start page) run failed" >&2; tail -20 "$WORK/resize-start.log" >&2; exit 1; }
  grep -o 'Usun bench: .*' "$WORK/resize-start.log" | sed 's/^Usun bench: /resize, start page: /'
}
if [ "${BENCH_ONLY:-}" = resize ]; then bench_resize; exit 0; fi

launches=(); walls=()
for i in 1 2 3 4 5; do
  start=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  launch "launch$i" page 0
  status=0
  wait "$pid" || status=$?
  end=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  if [ "$status" -ne 0 ] || ! grep -q '"ok":true' "$WORK/launch$i.json" 2>/dev/null; then
    echo "launch run $i failed (exit status $status). Log:" >&2
    cat "$WORK/launch$i.log" >&2
    exit 1
  fi
  elapsed="$(ms "$WORK/launch$i.json")"
  launches+=("$elapsed"); walls+=($((end - start)))
done
median() { printf '%s\n' "$@" | sort -n | sed -n 3p; }
echo "launch:  first page in $(median "${launches[@]}") ms (median of 5; process start to quit $(median "${walls[@]}") ms)"

launch bench bench 8
wait_for "$WORK/bench.json"
grep -q '"ok":true' "$WORK/bench.json" || { echo "bench run failed" >&2; cat "$WORK/bench.log" >&2; exit 1; }
sleep 2  # let the 20 renderers settle
# The app and every helper started with its data folder; not this awk or ps, whose own
# command lines name the folder too.
rss_kb=$(ps -axo pid=,rss=,command= | awk -v pid="$pid" -v dir="$WORK/bench" '
  { cmd = $3; sub(/.*\//, "", cmd) }
  cmd == "awk" || cmd == "ps" { next }
  $1 == pid || index($0, dir) { sum += $2 }
  END { print sum + 0 }')
wait "$pid" || true
tabs_ms="$(ms "$WORK/bench.json")"
echo "20 tabs: loaded in $tabs_ms ms"
echo "memory:  $((rss_kb / 1024)) MB resident (app + helpers, 20 tabs)"

launch switch bench-switch 0
wait "$pid" || true
grep -q '"ok":true' "$WORK/switch.json" 2>/dev/null || { echo "switch run failed" >&2; cat "$WORK/switch.log" >&2; exit 1; }
grep -o 'Usun bench: .*' "$WORK/switch.log" | sed 's/^Usun bench: /switch:  /'
