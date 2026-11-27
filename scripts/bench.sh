#!/bin/bash
# Benchmarks the built app with throwaway data folders (never your own):
#   launch   median time to the first page loaded, over 5 runs (plus process wall time)
#   20 tabs  time to open and load 20 local pages
#   memory   resident memory of the app and its helpers with those 20 tabs loaded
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
ms() { sed -E 's/.*"elapsedMs":([0-9]+).*/\1/' "$1"; }

echo "Usun Browser benchmark ($CONFIG, $(sysctl -n machdep.cpu.brand_string))"

launches=(); walls=()
for i in 1 2 3 4 5; do
  start=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  launch "launch$i" page 0
  wait "$pid"
  end=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000')
  grep -q '"ok":true' "$WORK/launch$i.json" || { echo "launch run $i failed" >&2; exit 1; }
  launches+=("$(ms "$WORK/launch$i.json")"); walls+=($((end - start)))
done
median() { printf '%s\n' "$@" | sort -n | sed -n 3p; }
echo "launch:  first page in $(median "${launches[@]}") ms (median of 5; process start to quit $(median "${walls[@]}") ms)"

launch bench bench 8
wait_for "$WORK/bench.json"
grep -q '"ok":true' "$WORK/bench.json" || { echo "bench run failed" >&2; cat "$WORK/bench.log" >&2; exit 1; }
sleep 2  # let the 20 renderers settle
rss_kb=$(ps -axo pid=,rss=,command= | awk -v pid="$pid" -v dir="$WORK/bench" \
  '$1 == pid || index($0, dir) { sum += $2 } END { print sum + 0 }')
wait "$pid" || true
echo "20 tabs: loaded in $(ms "$WORK/bench.json") ms"
echo "memory:  $((rss_kb / 1024)) MB resident (app + helpers, 20 tabs)"
