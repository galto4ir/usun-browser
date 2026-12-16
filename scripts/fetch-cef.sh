#!/bin/bash
# Downloads the CEF build pinned in cef.lock into vendor/cef and verifies its SHA-1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/cef.lock"
DEST="$ROOT/vendor/cef"
STAMP="$DEST/.cef-version"

# "<version> codecs": built from source by scripts/build-cef-codecs.sh; never replaced here.
if [ -f "$STAMP" ] && { [ "$(cat "$STAMP")" = "$CEF_VERSION" ] || [ "$(cat "$STAMP")" = "$CEF_VERSION codecs" ]; }; then
  echo "CEF $(cat "$STAMP") already in vendor/cef"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ENCODED="${CEF_FILE//+/%2B}"

echo "Downloading $CEF_FILE"
curl -fL --progress-bar "https://cef-builds.spotifycdn.com/$ENCODED" -o "$WORK/cef.tar.bz2"

ACTUAL="$(shasum -a 1 "$WORK/cef.tar.bz2" | awk '{print $1}')"
if [ "$ACTUAL" != "$CEF_SHA1" ]; then
  echo "SHA-1 mismatch: expected $CEF_SHA1, got $ACTUAL" >&2
  exit 1
fi

mkdir -p "$WORK/x" "$ROOT/vendor"
tar -xjf "$WORK/cef.tar.bz2" -C "$WORK/x"
rm -rf "$DEST"
mv "$WORK/x/${CEF_FILE%.tar.bz2}" "$DEST"
echo "$CEF_VERSION" > "$STAMP"
echo "CEF $CEF_VERSION ready in vendor/cef"
