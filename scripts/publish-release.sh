#!/bin/bash
# Builds the release disk image on this Mac and creates a DRAFT GitHub Release for it:
#   make publish
# Releases are built locally, not on GitHub Actions: the bundled CEF is built from source
# with H.264/AAC/HEVC (scripts/build-cef-codecs.sh, 3-6 hours), which CI can't do.
#
# Before running it:
#   1. Set MARKETING_VERSION in project.yml (e.g. 0.2.0).
#   2. In CHANGELOG.md, rename "## Unreleased" to "## [0.2.0] - <date>" and start a new
#      empty "## Unreleased" above it. That section becomes the release notes.
#   3. Commit on main and push.
# The script tags v<version>, pushes the tag, and uploads the .dmg and SHA256SUMS.txt.
# Check the draft on GitHub, then press "Publish release".
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "error: $*" >&2; exit 1; }

VERSION=$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)
TAG="v$VERSION"
[ -n "$VERSION" ] || die "no MARKETING_VERSION in project.yml"

# Only a clean, pushed main is released, so the tag points at what is on GitHub.
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "switch to main first"
[ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes"
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "main differs from origin/main: push or pull first"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists: raise MARKETING_VERSION"
git ls-remote --exit-code --tags origin "$TAG" >/dev/null 2>&1 && die "tag $TAG already exists on GitHub"

# Release notes: this version's section of CHANGELOG.md.
NOTES=$(mktemp)
trap 'rm -f "$NOTES"' EXIT
awk -v v="$VERSION" '
	index($0, "## [" v "]") == 1 { on=1; next }
	on && /^## / { exit }
	on { print }
' CHANGELOG.md > "$NOTES"
grep -q '[^[:space:]]' "$NOTES" || die "CHANGELOG.md has no \"## [$VERSION]\" section (see the top of this script)"

# Releases ship the codec CEF; a stock one can't play mp4 video on many sites.
if ! grep -q "codecs$" vendor/cef/.cef-version 2>/dev/null && [ -z "${FORCE_STOCK_CEF:-}" ]; then
	die "vendor/cef isn't the codec build: run scripts/build-cef-codecs.sh (or FORCE_STOCK_CEF=1 to release without codecs)"
fi

echo "Building Usun Browser $VERSION"
make dmg

OUT=build/release
rm -rf "$OUT" && mkdir -p "$OUT"
DMG="Usun-Browser-$VERSION-arm64.dmg"
cp "build/Usun-Browser-$VERSION.dmg" "$OUT/$DMG"
(cd "$OUT" && shasum -a 256 "$DMG" > SHA256SUMS.txt && cat SHA256SUMS.txt)

cat >> "$NOTES" <<'EOF'

## Install

1. Download **Usun-Browser-…-arm64.dmg** below. It runs on Macs with Apple silicon (M1 or later).
2. Open it and drag **Usun Browser** into **Applications**.
3. The app isn't notarized by Apple yet, so the first time macOS will refuse to open it. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

Check the download with `shasum -a 256 -c SHA256SUMS.txt`.
EOF

git tag -a "$TAG" -m "Usun Browser $VERSION"
git push -q origin "$TAG"
gh release create "$TAG" "$OUT/$DMG" "$OUT/SHA256SUMS.txt" \
	--draft --verify-tag \
	--title "Usun Browser $VERSION" \
	--notes-file "$NOTES"
echo "Draft release created. Check it on GitHub, then press \"Publish release\"."
