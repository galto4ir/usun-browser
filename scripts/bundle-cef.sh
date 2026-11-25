#!/bin/bash
# Xcode post-build phase for the UsunBrowser target.
# Copies Chromium Embedded Framework into the app and creates the 5 helper apps
# CEF expects ("<App> Helper", "(GPU)", "(Renderer)", "(Plugin)", "(Alerts)").
set -euo pipefail

APP="${BUILT_PRODUCTS_DIR}/${WRAPPER_NAME}"
FW_DIR="$APP/Contents/Frameworks"
CEF_FW="${SRCROOT}/vendor/cef/Release/Chromium Embedded Framework.framework"
HELPER_SRC="${BUILT_PRODUCTS_DIR}/Usun Browser Helper.app"

[ -d "$CEF_FW" ] || { echo "error: CEF framework missing, run 'make cef'" >&2; exit 1; }
[ -d "$HELPER_SRC" ] || { echo "error: helper app missing at $HELPER_SRC" >&2; exit 1; }

mkdir -p "$FW_DIR"
rsync -a --delete "$CEF_FW" "$FW_DIR/"
codesign --force --sign - --timestamp=none "$FW_DIR/Chromium Embedded Framework.framework"

for suffix in "" " (GPU)" " (Renderer)" " (Plugin)" " (Alerts)"; do
  name="Usun Browser Helper${suffix}"
  dst="$FW_DIR/$name.app"
  rm -rf "$dst"
  cp -R "$HELPER_SRC" "$dst"
  if [ -n "$suffix" ]; then
    mv "$dst/Contents/MacOS/Usun Browser Helper" "$dst/Contents/MacOS/$name"
  fi
  id_suffix="$(echo "$suffix" | tr -d ' ()' | tr '[:upper:]' '[:lower:]')"
  bundle_id="dev.usun.browser.helper${id_suffix:+.$id_suffix}"
  plutil -replace CFBundleExecutable -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$bundle_id" "$dst/Contents/Info.plist"
  codesign --force --sign - --timestamp=none "$dst"
done
echo "Bundled CEF framework and 5 helpers into $APP"
