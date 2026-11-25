#!/bin/bash
# Launches the built app against a local page with a throwaway data folder and
# checks that the page's JavaScript ran (title becomes "Usun Smoke OK").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/DerivedData/Build/Products/Debug/Usun Browser.app"
[ -d "$APP" ] || { echo "App not built: run 'make build'" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/smoke.json"
# SMOKE_PAGE picks the page in tests/Fixtures (default smoke.html).
PAGE="${SMOKE_PAGE:-smoke.html}"
[ -f "$ROOT/tests/Fixtures/$PAGE" ] || { echo "No such fixture: tests/Fixtures/$PAGE" >&2; exit 1; }
echo "Smoke page: $PAGE"
# --disable-popup-blocking: Chromium's popup blocker would drop popup.html's popups
# (no user gesture) before CEF sees them, and the test would prove nothing. With it
# they reach UBTabClient::OnBeforePopup, which must cancel them.

# SMOKE_EXPECT / SMOKE_TIMEOUT let you prove the check can fail (see Task 9, Step 4).
USUN_DATA_ROOT="$WORK/data" \
USUN_SMOKE_URL="file://$ROOT/tests/Fixtures/$PAGE" \
USUN_SMOKE_TITLE="${SMOKE_EXPECT:-Usun Smoke OK}" \
USUN_SMOKE_OUT="$OUT" \
USUN_SMOKE_TIMEOUT="${SMOKE_TIMEOUT:-30}" \
  "$APP/Contents/MacOS/Usun Browser" --disable-popup-blocking >"$WORK/app.log" 2>&1 &
PID=$!

for _ in $(seq 1 90); do
  [ -f "$OUT" ] && break
  sleep 0.5
done
for _ in $(seq 1 20); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.5
done
if kill -0 "$PID" 2>/dev/null; then
  echo "App did not quit after the smoke test" >&2
  kill "$PID"
  exit 1
fi

if [ ! -f "$OUT" ]; then
  echo "No result written. App log:" >&2
  cat "$WORK/app.log" >&2
  exit 1
fi

cat "$OUT"; echo
# Chromium's code-sign-clone-cleanup helper outlives the browser by design for a
# moment (it deletes the bundle clone once the browser exits), so allow 5 s.
for _ in $(seq 1 20); do
  pgrep -f "$APP/Contents/Frameworks/Usun Browser Helper" >/dev/null || break
  sleep 0.25
done
if pgrep -fl "$APP/Contents/Frameworks/Usun Browser Helper" >&2; then
  echo "Leftover helper processes" >&2
  exit 1
fi
if ! grep -q '"ok":true' "$OUT"; then
  echo "Smoke result is not ok. App log:" >&2
  cat "$WORK/app.log" >&2
  exit 1
fi
# The tab must still show the page it loaded (a popup must not have taken it over).
# JSONEncoder writes "/" as "\/", so match the file name only.
if ! grep -q "\"url\":\"[^\"]*$PAGE\"" "$OUT"; then
  echo "Tab URL is not $PAGE (did something take over the tab?)" >&2
  exit 1
fi

# Pages also load in an in-memory profile, so check that Chromium really stored the
# profile on disk ("Preferences" is written only for an on-disk profile).
PROFILE="$WORK/data/Profiles/personal"
if [ ! -f "$PROFILE/Preferences" ]; then
  echo "Profile was not persisted (in-memory profile?)" >&2
  ls -la "$PROFILE" >&2 2>/dev/null || echo "($PROFILE does not exist)" >&2
  exit 1
fi
echo "SMOKE PASS"
