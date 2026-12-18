#!/bin/bash
# Builds the CEF version pinned in cef.lock from source with H.264/AAC/HEVC video (the
# official CEF downloads leave these patented codecs out, so Instagram, X and many sites
# can't play their mp4 video) and installs it into vendor/cef. Delete the source
# (vendor/cef-src) yourself once the app works with it.
#
# One-off and long: ~30-40 GB download, 3-6 hours of building, ~70-100 GB of disk while it
# runs; ~1-2 GB stays. Everything goes into the gitignored vendor/ folder. Run it again
# for a new CEF version (after changing cef.lock). Log: vendor/cef-codecs-build.log.
# After a failed run: CEF_AUTOMATE_EXTRA=--force-update redoes the setup and the build;
# CEF_AUTOMATE_EXTRA="--no-update --force-build" only resumes the compile.
#
# The codecs are patented: fine for your own use; check licensing before distributing.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/cef.lock"
COMMIT="$(echo "$CEF_VERSION" | sed -E 's/.*\+g([0-9a-f]+)\+.*/\1/')"                # 8c29be2
BRANCH="$(echo "$CEF_VERSION" | sed -E 's/.*chromium-[0-9]+\.[0-9]+\.([0-9]+)\..*/\1/')"  # 8127
SRC="$ROOT/vendor/cef-src"           # source and build output
TOOLS="$ROOT/vendor/tools/depot_tools"
KEEP="$ROOT/vendor/cef-codecs"       # the finished archive, kept for reinstalls
PYTHON=/usr/bin/python3              # Apple's, native arm64 (not the Intel one in /usr/local)

# Chromium's graphics layer (ANGLE) compiles Metal shaders: Xcode 26+ ships that compiler
# as a separate component (from Apple, ~840 MB).
xcrun metal --version >/dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain

echo "Building CEF $CEF_VERSION (branch $BRANCH, commit $COMMIT) with proprietary codecs"
mkdir -p "$SRC" "$KEEP"

# Full history: CEF checks out the exact depot_tools commit its branch was made with.
[ -d "$TOOLS/.git" ] || git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git "$TOOLS"
if [ -f "$TOOLS/.git/shallow" ]; then git -C "$TOOLS" fetch --unshallow; fi
# Their own Python and tools: CEF's script turns depot_tools' self-update (which does
# this) off, so it is done here once.
(cd "$TOOLS" && ./ensure_bootstrap)
curl -fsSL "https://raw.githubusercontent.com/chromiumembedded/cef/$BRANCH/tools/automate/automate-git.py" \
  -o "$SRC/automate-git.py"

export PATH="$TOOLS:$PATH"
export DEPOT_TOOLS_UPDATE=0
# Helium's two codec settings, plus: release only, no debug symbols (much smaller), no
# profile download, and newer-Xcode warnings not fatal.
export GN_DEFINES="is_official_build=true proprietary_codecs=true ffmpeg_branding=Chrome \
symbol_level=0 blink_symbol_level=0 v8_symbol_level=0 chrome_pgo_phase=0 treat_warnings_as_errors=false"
export CEF_ARCHIVE_FORMAT=tar.bz2

# Resume a stopped download. With --no-chromium-history, automate-git downloads Chromium's
# parts only when chromium/src doesn't exist yet: if a run was stopped during that download,
# later runs skip it and CEF's patches fail on the missing folders (v8, …). So until a
# download is known to be complete, finish it here the way automate-git would: undo local
# changes (CEF's patches, reapplied later), fetch what is missing, run the setup hooks.
SYNCED="$SRC/.chromium-synced"
if [ -d "$SRC/chromium/src" ] && [ ! -f "$SYNCED" ]; then
  echo "Finishing the Chromium download in $SRC/chromium"
  (cd "$SRC/chromium" && gclient sync --nohooks --no-history --reset --force)
  if [ -f "$SRC/cef/patch/patches/runhooks.patch" ]; then
    (cd "$SRC/chromium/src" && "$PYTHON" "$SRC/cef/tools/patcher.py" \
      --patch-file "$SRC/cef/patch/patches/runhooks" --patch-dir "$SRC/chromium/src")
  fi
  (cd "$SRC/chromium" && gclient runhooks)
  touch "$SYNCED"
fi

# cefclient, not cefsimple: make_distrib copies the framework out of cefclient.app, and with
# --allow-partial (which automate-git passes) it silently leaves it out if that isn't built.
"$PYTHON" "$SRC/automate-git.py" \
  --download-dir="$SRC" --depot-tools-dir="$TOOLS" \
  --branch="$BRANCH" --checkout="$COMMIT" \
  --arm64-build --no-debug-build --no-chromium-history \
  --minimal-distrib-only --no-distrib-docs --build-target=cefclient ${CEF_AUTOMATE_EXTRA:-}

touch "$SYNCED"  # automate-git got past its download
ARCHIVE="$(ls -t "$SRC"/chromium/src/cef/binary_distrib/cef_binary_*_macosarm64_minimal.tar.bz2 | head -1)"
# make_distrib runs with --allow-partial: if the framework was not built, the archive has
# only headers and sources. Check before anything is replaced or deleted.
if ! tar -tjf "$ARCHIVE" | grep -q "/Release/Chromium Embedded Framework.framework/"; then
  echo "error: $ARCHIVE has no Release/Chromium Embedded Framework.framework (the build did not" >&2
  echo "finish). vendor/cef and the source in $SRC are left as they are; resume with" >&2
  echo "CEF_AUTOMATE_EXTRA=\"--no-update --force-build\" $0" >&2
  exit 1
fi
cp "$ARCHIVE" "$KEEP/"
echo "Archive kept: $KEEP/$(basename "$ARCHIVE")"

# Install: replaces vendor/cef. The stamp keeps fetch-cef.sh from downloading over it.
rm -rf "$ROOT/vendor/cef"
mkdir -p "$ROOT/vendor/cef"
tar -xjf "$ARCHIVE" -C "$ROOT/vendor/cef" --strip-components 1
echo "$CEF_VERSION codecs" > "$ROOT/vendor/cef/.cef-version"
"$ROOT/scripts/build-cef-wrapper.sh"

echo "CEF with codecs installed in vendor/cef. Next: make build, then delete the source"
echo "(about 100 GB) once it works: rm -rf \"$SRC\""
