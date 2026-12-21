#!/bin/bash
# Packs the Release app into a drag-to-Applications disk image:
#   build/Usun-Browser-<version>.dmg
# Window layout (640x400 below the title bar, 128 pt icons) must match the background,
# icon-src/dmg/background.html (rendered into background.tiff by icon-src/dmg/render.sh).
# Laying out the window drives Finder with AppleScript: the first run asks for
# permission to control Finder.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=${CONFIG:-Release}
APP="build/DerivedData/Build/Products/$CONFIG/Usun Browser.app"
VOLNAME="Usun Browser"
[ -d "$APP" ] || { echo "No $APP: run 'make release' first" >&2; exit 1; }

codesign --verify --deep --strict "$APP" || { echo "$APP has a broken signature: rebuild it" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
OUT="build/Usun-Browser-$VERSION.dmg"
WORK="build/dmg"
RW="$WORK/rw.dmg"

rm -rf "$WORK" "$OUT"
mkdir -p "$WORK/stage/.background"

cp icon-src/dmg/background.tiff "$WORK/stage/.background/background.tiff"

ditto "$APP" "$WORK/stage/Usun Browser.app"
ln -s /Applications "$WORK/stage/Applications"

# Detach a volume left mounted by an earlier, interrupted run.
[ -d "/Volumes/$VOLNAME" ] && hdiutil detach "/Volumes/$VOLNAME" -force >/dev/null || true

SIZE_MB=$(( $(du -sm "$WORK/stage" | cut -f1) + 40 ))
hdiutil create -srcfolder "$WORK/stage" -volname "$VOLNAME" -fs HFS+ \
	-format UDRW -size "${SIZE_MB}m" "$RW" >/dev/null
DEV=$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk '/Apple_HFS/ {print $1}')
MOUNT="/Volumes/$VOLNAME"

# The volume icon is the app icon.
cp icons/AppIcon.icns "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT" 2>/dev/null || xcrun SetFile -a C "$MOUNT"

osascript <<EOF
tell application "Finder"
	tell disk "$VOLNAME"
		open
		set current view of container window to icon view
		set toolbar visible of container window to false
		set statusbar visible of container window to false
		set the bounds of container window to {200, 120, 840, 552} -- 400 + title bar
		set opts to the icon view options of container window
		set arrangement of opts to not arranged
		set icon size of opts to 128
		set text size of opts to 13
		set background picture of opts to file ".background:background.tiff"
		set position of item "Usun Browser.app" of container window to {170, 190}
		set position of item "Applications" of container window to {470, 190}
		close
		open
		delay 1
		close
	end tell
end tell
EOF

chflags hidden "$MOUNT/.background" 2>/dev/null || true
sync
hdiutil detach "$DEV" >/dev/null
hdiutil convert "$RW" -format ULFO -o "$OUT" >/dev/null
rm -rf "$WORK"

# A Developer ID signature on the image itself (notarization comes later).
if [ -n "${USUN_SIGN_IDENTITY:-}" ]; then
	# A secure timestamp needs Apple's server (and a Developer ID); fall back to signing without one.
	codesign --sign "$USUN_SIGN_IDENTITY" --timestamp "$OUT" 2>/dev/null \
		|| codesign --force --sign "$USUN_SIGN_IDENTITY" "$OUT" \
		|| echo "warning: could not sign $OUT" >&2
fi
echo "$OUT ($(du -h "$OUT" | cut -f1))"
