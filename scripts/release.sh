#!/bin/bash
# One command for a release:
#   scripts/release.sh            # next patch version (0.1.0 -> 0.1.1)
#   scripts/release.sh 0.2.0      # a version you choose
# Sets the version, turns "## Unreleased" in CHANGELOG.md into that version's section,
# commits, pushes main, builds and uploads a draft GitHub Release (make publish), then
# asks whether to publish it.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "error: $*" >&2; exit 1; }

[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "switch to main first"
[ -z "$(git status --porcelain)" ] || die "commit or stash your changes first"

CURRENT=$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)
git fetch -q --tags origin
if [ $# -ge 1 ]; then
	VERSION=${1#v}
elif ! git rev-parse -q --verify "refs/tags/v$CURRENT" >/dev/null; then
	VERSION=$CURRENT   # the current version was never released (e.g. the first release)
else
	IFS=. read -r MAJ MIN PAT <<<"$CURRENT"
	VERSION="$MAJ.$MIN.$((PAT + 1))"
fi
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like 1.2.3, got '$VERSION'"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "v$VERSION is already released"

# The Unreleased section must say something: it becomes the release notes.
NOTES=$(awk '/^## Unreleased/ {on=1; next} on && /^## / {exit} on' CHANGELOG.md)
grep -q '[^[:space:]]' <<<"$NOTES" || die "CHANGELOG.md's '## Unreleased' section is empty"

read -r -p "Release Usun Browser $VERSION (was $CURRENT)? [y/N] " ok
[[ "$ok" =~ ^[Yy]$ ]] || exit 0

# Version and changelog.
sed -i '' "s/MARKETING_VERSION: \"$CURRENT\"/MARKETING_VERSION: \"$VERSION\"/" project.yml
sed -i '' "1,/^## Unreleased/s/^## Unreleased.*/## Unreleased\\
\\
## [$VERSION] - $(date +%F)/" CHANGELOG.md

git add project.yml CHANGELOG.md
git commit -q -m "release: v$VERSION"
git push -q origin main
echo "Committed and pushed v$VERSION"

make publish

read -r -p "Publish the release on GitHub now? [y/N] " ok
if [[ "$ok" =~ ^[Yy]$ ]]; then
	gh release edit "v$VERSION" --draft=false
	gh release view "v$VERSION" --json url -q .url
else
	echo "Left as a draft: publish it on GitHub when ready."
fi
