#!/bin/bash
# Downloads cmake and xcodegen (pinned in tools.lock) into vendor/tools.
# Result: vendor/tools/cmake/bin/cmake and vendor/tools/xcodegen/bin/xcodegen
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/tools.lock"
TOOLS="$ROOT/vendor/tools"
mkdir -p "$TOOLS"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

verify() {  # file expected-sha256
  local actual
  actual="$(shasum -a 256 "$1" | awk '{print $1}')"
  if [ "$actual" != "$2" ]; then
    echo "SHA-256 mismatch for $1: expected $2, got $actual" >&2
    exit 1
  fi
}

if [ "$(cat "$TOOLS/cmake/.version" 2>/dev/null)" != "$CMAKE_VERSION" ]; then
  echo "Downloading cmake $CMAKE_VERSION"
  curl -fL --progress-bar "$CMAKE_URL" -o "$WORK/cmake.tar.gz"
  verify "$WORK/cmake.tar.gz" "$CMAKE_SHA256"
  mkdir -p "$WORK/cmake"
  tar -xzf "$WORK/cmake.tar.gz" -C "$WORK/cmake"
  rm -rf "$TOOLS/cmake"
  # The archive holds cmake-<v>-macos-universal/CMake.app/Contents/{bin,share}.
  mv "$WORK"/cmake/*/CMake.app/Contents "$TOOLS/cmake"
  echo "$CMAKE_VERSION" > "$TOOLS/cmake/.version"
fi

if [ "$(cat "$TOOLS/xcodegen/.version" 2>/dev/null)" != "$XCODEGEN_VERSION" ]; then
  echo "Downloading xcodegen $XCODEGEN_VERSION"
  curl -fL --progress-bar "$XCODEGEN_URL" -o "$WORK/xcodegen.zip"
  verify "$WORK/xcodegen.zip" "$XCODEGEN_SHA256"
  unzip -q "$WORK/xcodegen.zip" -d "$WORK/xg"
  rm -rf "$TOOLS/xcodegen"
  # bin/xcodegen needs share/xcodegen next to it, so keep the whole folder.
  mv "$WORK/xg/xcodegen" "$TOOLS/xcodegen"
  echo "$XCODEGEN_VERSION" > "$TOOLS/xcodegen/.version"
fi

"$TOOLS/cmake/bin/cmake" --version | head -1
echo "xcodegen $("$TOOLS/xcodegen/bin/xcodegen" --version)"
