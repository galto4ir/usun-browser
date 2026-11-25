#!/bin/bash
# Builds libcef_dll_wrapper.a (CEF's C++ wrapper) for arm64 Release.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CEF="$ROOT/vendor/cef"
[ -d "$CEF" ] || { echo "vendor/cef missing: run scripts/fetch-cef.sh first" >&2; exit 1; }

# CEF compiles with -Werror; newer Xcode clang versions add warnings CEF has not
# been tested with. Drop only that flag (vendor/cef is re-extracted on update).
sed -i '' '/^[[:space:]]*-Werror[[:space:]]/d' "$CEF/cmake/cef_variables.cmake"
if grep -q -- '-Werror' "$CEF/cmake/cef_variables.cmake"; then
  echo "error: could not remove -Werror" >&2
  exit 1
fi

CMAKE="$ROOT/vendor/tools/cmake/bin/cmake"
[ -x "$CMAKE" ] || { echo "cmake missing: run scripts/fetch-tools.sh first" >&2; exit 1; }

"$CMAKE" -S "$CEF" -B "$CEF/build" -DPROJECT_ARCH=arm64 -DCMAKE_BUILD_TYPE=Release -DUSE_SANDBOX=ON \
  -DCMAKE_OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)"
"$CMAKE" --build "$CEF/build" --target libcef_dll_wrapper -j "$(sysctl -n hw.ncpu)"
ls -la "$CEF/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
