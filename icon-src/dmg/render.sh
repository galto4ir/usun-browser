#!/bin/zsh
# Renders background.html into background.tiff (1x + 2x for Retina) with headless
# Google Chrome. scripts/make-dmg.sh uses the committed TIFF, so only run this after
# editing the design. Run from anywhere: icon-src/dmg/render.sh
set -euo pipefail
here=${0:A:h}
tmp=$(mktemp -d)
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
for scale in 1 2; do
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --force-device-scale-factor=$scale --window-size=640,400 \
    --screenshot="$tmp/bg@${scale}x.png" "file://$here/background.html" >/dev/null 2>&1
done
tiffutil -cathidpicheck "$tmp/bg@1x.png" "$tmp/bg@2x.png" -out "$here/background.tiff" >/dev/null 2>&1
cp "$tmp/bg@2x.png" "$here/preview.png"
rm -rf "$tmp"
echo "Wrote $here/background.tiff"
