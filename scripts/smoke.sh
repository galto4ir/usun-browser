#!/bin/bash
# End-to-end smoke tests: launch the built app on local pages with throwaway data folders
# and check what it did. Runs every scenario; SMOKE_ONLY=page|popup|download|session|profiles|devtools|passwords|permissions|extensions|sidebar-drag|command-bar|blocking|import|welcome|split-view|fedcm|sleep|codecs|task-manager|history|settings|pip|screenshot|default-browser|update-notice|window-frame|download-cancel|new-window|tab-to-window|find|incognito|search-field|page-menu|external-link|download-list
# runs one (devtools also runs devtools-dock and devtools-close).
#   page     smoke.html renders (its JavaScript sets the title); the tab knows its renderer
#            process and the memory meter counts it with the app's other processes
#   popup    popup.html's popups are cancelled and don't take over the tab
#   session  tabs are saved on quit and restored on the next launch (lazily): a favorite, a
#             folder (closed) holding a tab, an empty folder, and a Today tab; a tab archived
#             right after the folders were made goes to the archive; the selected tab stays in
#             the sidebar inside a closed folder; a folder deletion asked for during a sheet asks
#             once the sheet ends; ⌘W on the favorite unloads it (it stays, and loads again when
#             selected); ⌘1–9 go favorites, Pinned depth-first (closed folders too), then Today
#   profiles  a cookie set in profile 1 stays there (not in a new profile 2), survives a
#             relaunch, and the main window comes back on profile 2 with its tab; there the
#             theme editor's model makes it dark (the window follows at once, the store only
#             when the editor closes; a rename meanwhile saves the name, not the previewed
#             theme), and the Profile menu's icon and rename actions save; profile 1, beside
#             it, is prepared in the background and switching to it shows its loaded page
#   devtools  DevTools opens docked right of the page inside the window (as in Chrome: it
#             fills the tab's area and the page lies above it, exactly in the room DevTools
#             left for it; connected, same profile, not a tab), and the app quits with it
#             docked: every browser closes in time, no helper is left
#   devtools-dock  DevTools' own Dock side buttons, ⌥⇧⌘D and Open in Separate Window move the
#             same DevTools (bottom, window, left, window); the app quits with the window open
#   devtools-close  docked DevTools close with their own ✕ and with ⌥⌘I, and their separate
#             window with its red button; the page fills the tab again each time
#   passwords  on a local web server: a login is offered and saved, then offered and filled on
#             the same site; the same page on another host gets nothing; a changed password
#             updates it; the database never holds a password in the clear
#   permissions  on a local web server: a page asks for notifications, shows one and hears of
#             the click, which brings its tab back; it stays awake; the camera (a fake one)
#             blocked, then allowed; blocked notifications; its site data deleted. Nothing
#             reaches macOS's Notification Center or its camera question
#   extensions  tests/Fixtures/extension runs on a page and is listed; its popup and service
#             worker find the shown tab, it opens its options as a tab; chrome://extensions
#             opens in Chrome's window, and quitting closes it
#   sidebar-drag  120 random drags of tabs and folders over the real sidebar (no mouse is
#             moved): each drop does what its marker showed, a closed folder springs open,
#             and no marker stays, however the drag ends
#   command-bar  visits are saved in the history with their titles; ⌘T's command bar finds a page that is no longer open and opens it in a new tab;
#             other profiles' tabs show their profile's emoji, symbol or letter
#   welcome  first launch: the welcome card shows; with nothing to import Start browsing
#            leads to Make it yours, whose colour and icon are saved; with a fake Arc install it imports through the card; a relaunch
#            shows no card and welcome.pending is gone
#   blocking  requests to listed hosts (and their subdomains) are cancelled and counted, within
#             their rule's request types and except @@ hosts; others are not
#   import   a fake Arc install (scripts/make-import-fixture.py; never the real browsers or the
#             Keychain) becomes a new profile: its Space's name, emoji, colour and theme, its
#             tabs (the Arc profile's favorite in Favorites, shown at the end; Pinned with a
#             folder, and the folder that was inside it beside it; Today), Arc's cached icon of one tab by its host,
#             bookmark, history entry and decrypted cookie (in that profile only); the fake
#             install's files are left exactly as they were; a relaunch finds the imported
#             profile again with its favorite, its folders (one closed by the first run) and
#             the saved icon of a tab that hasn't loaded
#   pip      automatic picture-in-picture: leaving pip.html's tab sends its video to a
#            resizable picture-in-picture window, listed in the sidebar; back on the tab it
#            returns; the sidebar row's close button closes the window and pauses the video
#   sleep    sleeping tabs: 16 minutes on, an idle tab's page closes and its row stays (a
#            pinned one too), a tab playing sound (media.html) or kept awake stays awake,
#            the shown one too; shown, it loads
#   split-view  the pick bar's lifecycle (Esc leaves no pane or split, a picked tab makes a split
#             of two, a ⌘T bar takes the empty pane away); ⌘D splits the page and the pick
#             (tab-two.html) loads in the new pane; quit and relaunch: the split comes back
#             (layout, focus, both panes loaded); closing the focused pane ends it
#   download  download.html downloads a file twice: both are saved in the downloads folder
#             without a dialog (the second as "name (1).txt") and the Library lists them
#   default-browser  the app declares http and https; a link sent as other apps send it opens in a
#             new tab (chrome:// doesn't); the question shows and Not Now closes it
#   update-notice  a newer release makes a notice in the sidebar, this version and no answer
#             don't; a closed notice stays closed until the next version
#   download-cancel  a slow download (scripts/slow-download.py) cancelled while running or
#             paused, or failed and removed, leaves the list and no file; one whose tab was
#             closed fails, and Retry gets it
#   window-frame  a double-click on the strip above the page resizes the window, a second one
#             puts it back; one on the page doesn't
#   new-window  ⌘N's window shows the same favorites, pinned links and folders; changes go both
#             ways and are saved also while the main window is closed
#   tab-to-window  a tab dropped outside the windows gets its own, with its live page; Esc
#             cancels; quitting puts it back; dropped on a page's edge, a tab makes a split
#   find  ⌘F searches the page: matches counted, next and previous, no results, Esc
#   incognito  what an incognito window stores is shared by incognito windows, unseen by the
#             Profile and gone with the last one; no address, cookie or log of it is anywhere in
#             the data folder afterwards (the Profile's own page is, so the search does work)
#   search-field  the start page's field fills in the best match as you type (Delete, Tab, Return)
#   page-menu  the right-click menu on a link, an image, a word and the page
#   download-list  the buttons in the list above the Library button
#   external-link  a macappstore:// address asks "Open App Store?" and leaves the page as it is; Always allow
#   screenshot  screenshot.html is captured as it shows, by area and whole (longer than one
#             capture, zoomed in, with DevTools open): the saved PNGs have the page's bands
#             in place; Esc, a tab switch and a new address cancel
#   settings  ⌘, is Settings… and ⇧⌘, Edit Profile…; the Settings window opens, its Advanced
#             page opens chrome://version in the browser window, and Esc closes it
#   fedcm    a page on http://localhost asks a local identity provider (scripts/fedcm-idp.py)
#             for a FedCM sign-in: the request is refused and the app does not crash (Chrome's
#             FedCM account dialog needs a Chrome window, which a CEF tab doesn't have)
# Every run must quit by itself, with exit status 0, without the quit watchdog firing.
# SMOKE_EXPECT / SMOKE_TIMEOUT change the "page" run, to prove the check can fail.
# SMOKE_IMPORT_PASSWORD gives the "import" run another Safe Storage password than the one
# its fixture was made with, to prove the cookie check can fail.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/DerivedData/Build/Products/${CONFIG:-Debug}/Usun Browser.app"
HELPERS="$APP/Contents/Frameworks/Usun Browser Helper"
[ -d "$APP" ] || { echo "App not built: run 'make build CONFIG=${CONFIG:-Debug}'" >&2; exit 1; }

WORK="$(mktemp -d)"
SERVER_PID=""
trap '[ -z "$SERVER_PID" ] || kill "$SERVER_PID" 2>/dev/null; rm -rf "$WORK"' EXIT

# run_app NAME PAGE SCENARIO EXPECTED_TITLE DATA_DIR EXPECTED_URL_PAGE [TIMEOUT]
# PAGE is a fixture's file name, or a whole http:// URL.
run_app() {
  local name="$1" page="$2" scenario="$3" expect="$4" data="$5" url_page="$6" timeout="${7:-30}"
  local out="$WORK/$name.json" log="$WORK/$name.log" url
  if [[ "$page" == http://* ]]; then
    url="$page"
  else
    [ -f "$ROOT/tests/Fixtures/$page" ] || { echo "No such fixture: tests/Fixtures/$page" >&2; exit 1; }
    url="file://$ROOT/tests/Fixtures/$page"
  fi
  echo "Smoke: $name"

  # --disable-popup-blocking: otherwise Chromium drops popup.html's gesture-less popups
  # before CEF sees them, and the popup test would prove nothing.
  # -ApplePersistenceIgnoreState: macOS's window restoration is shared with the real app (it
  # goes by bundle id), and after a crash it asks in an alert whether to reopen windows,
  # which would hang every run here.
  USUN_DATA_ROOT="$data" \
  USUN_SMOKE_URL="$url" \
  USUN_SMOKE_TITLE="$expect" \
  USUN_SMOKE_SCENARIO="$scenario" \
  USUN_SMOKE_OUT="$out" \
  USUN_SMOKE_TIMEOUT="$timeout" \
    "$APP/Contents/MacOS/Usun Browser" --disable-popup-blocking ${EXTRA_ARGS:-} -ApplePersistenceIgnoreState YES >"$log" 2>&1 &
  local pid=$!

  # The app writes its result within the timeout; allow 15 s more to start up.
  local tries=$(( (timeout + 15) * 2 ))
  for _ in $(seq 1 "$tries"); do
    [ -f "$out" ] && break
    sleep 0.5
  done
  for _ in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo "App did not quit ($name). Log:" >&2
    cat "$log" >&2
    kill "$pid" 2>/dev/null || true
    pkill -f "$HELPERS.*$WORK" 2>/dev/null || true
    exit 1
  fi
  local status=0
  wait "$pid" || status=$?
  if [ ! -f "$out" ]; then
    echo "No result written ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi
  cat "$out"; echo
  if [ "$status" -ne 0 ]; then
    echo "App exited with status $status ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi
  # Quit must not have needed the watchdog: every tab and DevTools browser closed.
  if grep -q "did not close in time" "$log"; then
    echo "Some browser did not close on quit ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi

  # Chromium's code-sign-clone-cleanup helper outlives the browser by design for a
  # moment (it deletes the bundle clone once the browser exits), so allow 5 s.
  for _ in $(seq 1 20); do
    pgrep -f "$HELPERS.*$WORK" >/dev/null || break
    sleep 0.25
  done
  if pgrep -fl "$HELPERS.*$WORK" >&2; then
    echo "Leftover helper processes ($name)" >&2
    exit 1
  fi
  if ! grep -q '"ok":true' "$out"; then
    echo "Smoke result is not ok ($name). Log:" >&2
    cat "$log" >&2
    exit 1
  fi
  # The selected tab must show the expected page (nothing took it over).
  # JSONEncoder writes "/" as "\/", so match the file name only.
  # A "#section" the page added itself is fine.
  if ! grep -q "\"url\":\"[^\"]*$url_page[\"#]" "$out"; then
    echo "Selected tab is not $url_page ($name)" >&2
    exit 1
  fi
  # Pages also load in an in-memory profile, so check that Chromium really stored the
  # profile on disk ("Preferences" is written only for an on-disk profile).
  if [ ! -f "$data/Profiles/personal/Preferences" ]; then
    echo "Profile was not persisted (in-memory profile?) ($name)" >&2
    ls -la "$data/Profiles/personal" >&2 2>/dev/null || echo "($data/Profiles/personal does not exist)" >&2
    exit 1
  fi
  echo "PASS: $name"
}

ONLY="${SMOKE_ONLY:-}"
want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

if want page; then
  run_app page smoke.html page "${SMOKE_EXPECT:-Usun Smoke OK}" "$WORK/page" smoke.html "${SMOKE_TIMEOUT:-30}"
fi
if want popup; then
  run_app popup popup.html page "Usun Smoke OK" "$WORK/popup" popup.html
fi
if want session; then
  run_app session-write smoke.html session-write "Usun Tab Two" "$WORK/session" tab-two.html
  [ -f "$WORK/session/app.sqlite" ] || { echo "No app.sqlite after session-write" >&2; exit 1; }
  run_app session-check smoke.html session-check "Usun Tab Two" "$WORK/session" tab-two.html
fi
if want profiles; then
  run_app profiles-write smoke.html profiles-write "Usun Tab Two" "$WORK/profiles" tab-two.html
  if ! ls -d "$WORK/profiles/Profiles"/p-* >/dev/null 2>&1; then
    echo "No p-* profile folder after profiles-write" >&2
    exit 1
  fi
  work_folders=$(cd "$WORK/profiles/Profiles" && ls -d p-*)
  run_app profiles-check smoke.html profiles-check "Usun Tab Two" "$WORK/profiles" tab-two.html
  # The launch cleanup removes only deleted profiles' folders: a live profile's must stay.
  for folder in $work_folders; do
    if [ ! -d "$WORK/profiles/Profiles/$folder" ]; then
      echo "Profile folder $folder was removed by the relaunch" >&2
      exit 1
    fi
  done
fi
if want devtools; then
  run_app devtools smoke.html devtools "Usun Smoke OK" "$WORK/devtools" smoke.html
  run_app devtools-dock smoke.html devtools-dock "Usun Smoke OK" "$WORK/devtools-dock" smoke.html
  run_app devtools-close smoke.html devtools-close "Usun Smoke OK" "$WORK/devtools-close" smoke.html
  # The last choice (Open in Separate Window) is the app's setting now.
  if ! sqlite3 "$WORK/devtools-dock/app.sqlite" "SELECT value FROM settings WHERE key = 'devTools.dock'" | grep -qx undocked; then
    echo "The DevTools dock choice was not saved (devtools-dock)" >&2
    exit 1
  fi
fi
if want passwords; then
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$ROOT/tests/Fixtures" >/dev/null 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://localhost:$port/login.html" >/dev/null && break
    sleep 0.25
  done
  run_app passwords "http://localhost:$port/login.html?send=smoke-one" passwords "LOGIN DONE" "$WORK/passwords" login-done.html
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
  [ "$(sqlite3 "$WORK/passwords/app.sqlite" "SELECT count(*) FROM passwords WHERE sealed <> ''")" = 1 ] || {
    echo "Expected 1 saved login (passwords)" >&2; exit 1; }
  # Not in the clear, in the database or a log (history has the test page's ?send= address,
  # so look at the password table alone).
  if sqlite3 "$WORK/passwords/app.sqlite" ".dump passwords" | grep -q "smoke-two" || grep -q "smoke-two" "$WORK/passwords.log"; then
    echo "A saved password is stored or logged in the clear (passwords)" >&2
    exit 1
  fi
fi
if want permissions; then
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$ROOT/tests/Fixtures" >/dev/null 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://localhost:$port/permissions.html" >/dev/null && break
    sleep 0.25
  done
  EXTRA_ARGS="--use-fake-device-for-media-stream" \
    run_app permissions "http://localhost:$port/permissions.html" permissions "Usun Tab Two" "$WORK/permissions" permissions.html
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
fi
if want extensions; then
  # Loaded from its folder: the Web Store needs the network and a click on Chrome's question.
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$ROOT/tests/Fixtures" >/dev/null 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://localhost:$port/smoke.html" >/dev/null && break
    sleep 0.25
  done
  EXTRA_ARGS="--load-extension=$ROOT/tests/Fixtures/extension" \
    run_app extensions "http://localhost:$port/smoke.html" extensions "Usun Smoke OK" "$WORK/extensions" "tab-two.html?welcome"
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
fi
if want sidebar-drag; then
  run_app sidebar-drag smoke.html sidebar-drag "Usun Smoke OK" "$WORK/sidebar-drag" smoke.html 60
fi
if want command-bar; then
  run_app command-bar smoke.html command-bar "Usun Smoke OK" "$WORK/command-bar" smoke.html
  # Both pages are in the first profile's history, with their titles, once each.
  visits=$(sqlite3 "$WORK/command-bar/app.sqlite" "SELECT count(*) FROM history WHERE profile_id = 'personal' AND ((url LIKE '%/smoke.html' AND title = 'Usun Smoke OK') OR (url LIKE '%/tab-two.html' AND title = 'Usun Tab Two'))")
  if [ "$visits" != 2 ]; then
    echo "Expected 2 history entries with titles, found $visits (command-bar)" >&2
    sqlite3 "$WORK/command-bar/app.sqlite" "SELECT * FROM history" >&2
    exit 1
  fi
fi
if want blocking; then
  USUN_SMOKE_BLOCK_HOSTS='ads.usun-smoke.test;ping.usun-smoke.test $ping;img.usun-smoke.test $image;@@ok.ads.usun-smoke.test' \
    run_app blocking blocking.html blocking "Usun Blocking Done" "$WORK/blocking" blocking.html
fi
if want import; then
  import_src="$WORK/import-src"
  import_password="usun-smoke-safe-storage"
  python3 -I "$ROOT/scripts/make-import-fixture.py" "$import_src" "$import_password" \
    "file://$ROOT/tests/Fixtures/smoke.html" "file://$ROOT/tests/Fixtures/tab-two.html"
  import_cookies="$import_src/Arc/User Data/Default/Cookies"
  cp "$import_cookies" "$WORK/import-cookies-before"
  # Every file of the fake install, with its checksum.
  import_listing() { (cd "$import_src" && find . -type f -exec shasum -a 256 {} + | sort -k 2); }
  import_listing >"$WORK/import-files-before"
  USUN_SMOKE_IMPORT_ROOT="$import_src" \
  USUN_SMOKE_IMPORT_PASSWORD="${SMOKE_IMPORT_PASSWORD:-$import_password}" \
    run_app import smoke.html import "Usun Smoke OK" "$WORK/import" "smoke.html?favorite"
  # Relaunch: the imported profile comes back with its favorite, folders (as the import
  # run left them) and saved site icons, so the window saved them.
  run_app import-check smoke.html import-check "Usun Smoke OK" "$WORK/import" "smoke.html?favorite"
  # The importer reads copies: the source must be untouched (no change, no new file).
  if ! cmp -s "$import_cookies" "$WORK/import-cookies-before"; then
    echo "The import changed the source's Cookies file (import)" >&2
    exit 1
  fi
  if ! import_listing | diff - "$WORK/import-files-before" >&2; then
    echo "The import changed the source's files (import)" >&2
    exit 1
  fi
fi
if want welcome; then
  # First launch with nothing to import: Start browsing closes the card.
  run_app welcome-fresh smoke.html welcome-fresh "Usun Smoke OK" "$WORK/welcome-fresh" smoke.html
  # First launch with a fake Arc install: the card imports it; a relaunch shows no card.
  welcome_src="$WORK/welcome-src"
  python3 -I "$ROOT/scripts/make-import-fixture.py" "$welcome_src" "usun-smoke-safe-storage" \
    "file://$ROOT/tests/Fixtures/smoke.html" "file://$ROOT/tests/Fixtures/tab-two.html"
  USUN_SMOKE_IMPORT_ROOT="$welcome_src" USUN_SMOKE_IMPORT_PASSWORD="usun-smoke-safe-storage" \
    run_app welcome smoke.html welcome "Usun Smoke OK" "$WORK/welcome" "smoke.html?favorite"
  run_app welcome-check smoke.html welcome-check "Usun Smoke OK" "$WORK/welcome" smoke.html
  if [ -n "$(sqlite3 "$WORK/welcome/app.sqlite" "SELECT value FROM settings WHERE key = 'welcome.pending'")" ]; then
    echo "welcome.pending is still set after the welcome (welcome)" >&2
    exit 1
  fi
fi
if want fedcm; then
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I "$ROOT/scripts/fedcm-idp.py" "$port" 2>"$WORK/fedcm-server.log" &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://localhost:$port/rp.html" >/dev/null && break
    sleep 0.25
  done
  run_app fedcm "http://localhost:$port/rp.html" page "FEDCM-REJECTED" "$WORK/fedcm" rp.html
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
fi
if want download-cancel; then
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I "$ROOT/scripts/slow-download.py" "$port" 2>"$WORK/slow-server.log" &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://127.0.0.1:$port/page.html" >/dev/null && break
    sleep 0.25
  done
  mkdir -p "$WORK/cancelled"
  USUN_DOWNLOADS_DIR="$WORK/cancelled" \
    run_app download-cancel "http://127.0.0.1:$port/page.html" download-cancel "Usun Slow Download" "$WORK/download-cancel" page.html 60
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
fi
if want sleep; then
  # The test page plays sound without a click (Chromium's default needs one).
  EXTRA_ARGS="--autoplay-policy=no-user-gesture-required" \
    run_app sleep smoke.html sleep "Usun Tab Two" "$WORK/sleep" tab-two.html
fi
if want pip; then
  # The test page plays sound without a click (Chromium's default needs one).
  EXTRA_ARGS="--autoplay-policy=no-user-gesture-required" \
    run_app pip pip.html pip "PIP-OFF" "$WORK/pip" pip.html
fi
if want download; then
  mkdir -p "$WORK/downloads"
  USUN_DOWNLOADS_DIR="$WORK/downloads" \
    run_app download download.html download "Usun Download Started" "$WORK/download" download.html
  ls "$WORK/downloads"
  [ "$(ls "$WORK/downloads" | wc -l | tr -d ' ')" = 2 ] || { echo "Expected exactly 2 downloaded files" >&2; exit 1; }
fi
if want default-browser; then
  run_app default-browser smoke.html default-browser "Usun Tab Two" "$WORK/default-browser" tab-two.html
fi
if want update-notice; then
  run_app update-notice smoke.html update-notice "Usun Smoke OK" "$WORK/update-notice" smoke.html
fi
if want window-frame; then
  run_app window-frame smoke.html window-frame "Usun Smoke OK" "$WORK/window-frame" smoke.html
fi
if want new-window; then
  run_app new-window smoke.html new-window "Usun Smoke OK" "$WORK/new-window" smoke.html
fi
if want tab-to-window; then
  run_app tab-to-window smoke.html tab-to-window "Usun Smoke OK" "$WORK/tab-to-window" smoke.html
fi
if want find; then
  run_app find smoke.html find "Usun Smoke OK" "$WORK/find" smoke.html
fi
if want incognito; then
  port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 -I -m http.server "$port" --bind 127.0.0.1 --directory "$ROOT/tests/Fixtures" >/dev/null 2>&1 &
  SERVER_PID=$!
  for _ in $(seq 1 20); do
    curl -sf "http://localhost:$port/incognito.html" >/dev/null && break
    sleep 0.25
  done
  mkdir -p "$WORK/incognito-downloads"
  USUN_DOWNLOADS_DIR="$WORK/incognito-downloads" \
    run_app incognito "http://localhost:$port/smoke.html?usun-normal-marker" incognito "Usun Smoke OK" "$WORK/incognito" "smoke.html?usun-normal-marker" 60
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  SERVER_PID=""
  # Files holding a text as UTF-8 or UTF-16 (Chromium uses both), or in their name.
  holding() {
    python3 -I - "$WORK/incognito" "$1" <<'PY'
import os, sys
root, text = sys.argv[1:]
needles = [text.encode(), text.encode("utf-16-le")]
for folder, _, names in os.walk(root):
    for name in names:
        path = os.path.join(folder, name)
        if os.path.isfile(path):
            data = open(path, "rb").read()
            if text in path or any(needle in data for needle in needles):
                print(path)
PY
  }
  [ -n "$(holding usun-normal-marker)" ] || { echo "The search finds nothing at all (incognito)" >&2; exit 1; }
  left=$(holding usun-secret-marker)
  if [ -n "$left" ]; then
    echo "Incognito browsing was written to disk (incognito):" >&2
    echo "$left" >&2
    exit 1
  fi
  [ -f "$WORK/incognito/crashes.log" ] || { echo "The crash was not logged (incognito)" >&2; exit 1; }
fi
if want search-field; then
  run_app search-field smoke.html search-field "Usun Smoke OK" "$WORK/search-field" tab-two.html
fi
if want page-menu; then
  run_app page-menu menu.html page-menu "Usun Menu" "$WORK/page-menu" tab-two.html
fi
if want download-list; then
  USUN_DOWNLOADS_DIR="$WORK/listed" \
  run_app download-list smoke.html download-list "Usun Smoke OK" "$WORK/download-list" smoke.html
fi
if want external-link; then
  run_app external-link external.html external-link "Usun External" "$WORK/external-link" external.html
fi
if want screenshot; then
  mkdir -p "$WORK/screenshots"
  USUN_DOWNLOADS_DIR="${SMOKE_SCREENSHOTS:-$WORK/screenshots}" \
    run_app screenshot screenshot.html screenshot "Usun Screenshot Ready" "$WORK/screenshot" screenshot.html 60
fi
# H.264/AAC: only with the codec build of CEF (scripts/build-cef-codecs.sh).
if want codecs; then
  if grep -q codecs "$ROOT/vendor/cef/.cef-version" 2>/dev/null; then
    run_app codecs codecs.html page "CODECS OK" "$WORK/codecs" codecs.html
  else
    echo "Smoke: codecs skipped (CEF without H.264/AAC; see scripts/build-cef-codecs.sh)"
  fi
fi
if want task-manager; then
  run_app task-manager smoke.html task-manager "Usun Tab Two" "$WORK/task-manager" tab-two.html
fi
if want settings; then
  run_app settings smoke.html settings "Usun Smoke OK" "$WORK/settings" smoke.html
fi
if want history; then
  run_app history smoke.html history "Usun Tab Two" "$WORK/history" tab-two.html
fi
if want split-view; then
  run_app split-view-write smoke.html split-view-write "Usun Tab Two" "$WORK/split" tab-two.html
  run_app split-view-check smoke.html split-view-check "Usun Tab Two" "$WORK/split" smoke.html
fi
echo "SMOKE PASS"
