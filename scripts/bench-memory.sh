#!/bin/bash
# Memory benchmark: opens real sites (BENCH_URLS, comma-separated, or the list below) in one
# profile, measures the whole browser's memory, simulates critical memory pressure (every
# background tab sleeps) and measures again, then 30 s later (Chromium ends idle renderers
# and service workers lazily). Needs the network. CONFIG=Debug|Release (default Release).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-Release}"
APP="$ROOT/build/DerivedData/Build/Products/$CONFIG/Usun Browser.app"
BIN="$APP/Contents/MacOS/Usun Browser"
[ -x "$BIN" ] || { echo "App not built: run 'make build CONFIG=$CONFIG'" >&2; exit 1; }
URLS="${BENCH_URLS:-https://en.wikipedia.org/wiki/Mongolia,https://github.com/chromium/chromium,https://www.youtube.com/,https://www.reddit.com/r/programming/,https://www.bbc.com/news,https://stackoverflow.com/questions,https://developer.mozilla.org/en-US/docs/Web/JavaScript,https://www.apple.com/}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

USUN_DATA_ROOT="$WORK/data" USUN_SMOKE_URL="file://$ROOT/tests/Fixtures/smoke.html" \
USUN_SMOKE_TITLE="Usun Smoke OK" USUN_SMOKE_SCENARIO=bench-memory USUN_SMOKE_OUT="$WORK/out.json" \
USUN_SMOKE_TIMEOUT=90 USUN_SMOKE_HOLD=35 USUN_BENCH_URLS="$URLS" \
  "$BIN" -ApplePersistenceIgnoreState YES >"$WORK/log" 2>&1 &
pid=$!
for _ in $(seq 1 240); do [ -f "$WORK/out.json" ] && break; sleep 0.5; done
grep -q '"ok":true' "$WORK/out.json" 2>/dev/null || { echo "bench-memory failed:" >&2; cat "$WORK/log" >&2; exit 1; }
sleep 30
# Every process of the app (main and helpers), by physical footprint.
total_kb=0; count=0
for p in $(pgrep -f "$APP/"); do
  kb=$(footprint -p "$p" 2>/dev/null | awk '/Footprint:/ {v=$(NF-5); if ($(NF-4)=="MB") v*=1024; print int(v); exit}')
  total_kb=$((total_kb + ${kb:-0})); count=$((count + 1))
done
grep "Usun bench memory" "$WORK/log" | sed -E 's/.*Usun bench memory: /  /'
echo "  30 s later $((total_kb / 1024)) MB, $count processes"
wait "$pid" || true
