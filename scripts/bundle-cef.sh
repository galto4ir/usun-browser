#!/bin/bash
# Xcode post-build phase for the UsunBrowser target.
# Copies Chromium Embedded Framework into the app (standard versioned layout, as
# CEF's COPY_MAC_FRAMEWORK cmake macro does) and creates the 5 helper apps CEF
# expects ("<App> Helper", "(GPU)", "(Renderer)", "(Plugin)", "(Alerts)").
set -euo pipefail

APP="${BUILT_PRODUCTS_DIR}/${WRAPPER_NAME}"
FW_DIR="$APP/Contents/Frameworks"
CEF_FW="${SRCROOT}/vendor/cef/Release/Chromium Embedded Framework.framework"
HELPER_SRC="${BUILT_PRODUCTS_DIR}/Usun Browser Helper.app"

[ -d "$CEF_FW" ] || { echo "error: CEF framework missing, run 'make cef'" >&2; exit 1; }
[ -d "$HELPER_SRC" ] || { echo "error: helper app missing at $HELPER_SRC" >&2; exit 1; }
# In archive/install builds (SKIP_INSTALL) the helper in BUILT_PRODUCTS_DIR can be
# a symlink; BSD cp -R would copy the link itself, so resolve the real bundle.
HELPER_SRC="$(cd "$HELPER_SRC" && pwd -P)"

mkdir -p "$FW_DIR"
# Chromium Embedded Framework.framework
# ├── Chromium Embedded Framework -> Versions/Current/Chromium Embedded Framework
# ├── Libraries -> Versions/Current/Libraries
# ├── Resources -> Versions/Current/Resources
# └── Versions/{A, Current -> A}
# The app's own signing identity (ad hoc "-" unless signing.local sets one).
SIGN="${EXPANDED_CODE_SIGN_IDENTITY:--}"
FW="$FW_DIR/Chromium Embedded Framework.framework"
if [ -d "$FW" ] && [ ! -d "$FW/Versions/A" ]; then
  rm -rf "$FW"  # replace an old flat copy
fi
mkdir -p "$FW/Versions/A"
rsync -a --delete "$CEF_FW/" "$FW/Versions/A/"
ln -sfn A "$FW/Versions/Current"
for item in "Chromium Embedded Framework" Libraries Resources; do
  ln -sfn "Versions/Current/$item" "$FW/$item"
done
codesign --force --sign "$SIGN" --timestamp=none "$FW"

rm -rf "$FW_DIR"/*Helper*.app
for suffix in "" " (GPU)" " (Renderer)" " (Plugin)" " (Alerts)"; do
  name="Usun Browser Helper${suffix}"
  dst="$FW_DIR/$name.app"
  cp -R "$HELPER_SRC" "$dst"
  [ ! -L "$dst" ] || { echo "error: $dst is a symlink, expected a copied bundle" >&2; exit 1; }
  if [ -n "$suffix" ]; then
    mv "$dst/Contents/MacOS/Usun Browser Helper" "$dst/Contents/MacOS/$name"
  fi
  id_suffix="$(echo "$suffix" | tr -d ' ()' | tr '[:upper:]' '[:lower:]')"
  bundle_id="dev.usun.browser.helper${id_suffix:+.$id_suffix}"
  plutil -replace CFBundleExecutable -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$name" "$dst/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$bundle_id" "$dst/Contents/Info.plist"
  codesign --force --sign "$SIGN" --timestamp=none "$dst"
done
# Chromium's third-party license notices, linked from the About window.
cp "${SRCROOT}/vendor/cef/CREDITS.html" "$APP/Contents/Resources/Chromium Credits.html"
# The app's own license and CEF's (BSD) travel with the binary, as both licenses require.
cp "${SRCROOT}/LICENSE" "$APP/Contents/Resources/LICENSE.txt"
cp "${SRCROOT}/vendor/cef/LICENSE.txt" "$APP/Contents/Resources/CEF LICENSE.txt"

# Seal what this script added. Xcode's own CodeSign step runs after this phase, but an
# incremental build skips it when only this script's output changed, which leaves the
# app's seal missing the copied files.
codesign --force --sign "$SIGN" --timestamp=none \
  --preserve-metadata=identifier,entitlements,requirements,flags,runtime "$APP"

echo "Bundled CEF framework and 5 helpers into $APP"
