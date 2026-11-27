#!/bin/bash
# Regenerates App/Resources/Blocklist/blocklist.txt: the plain host rules (||host^, with
# no options or only $third-party) of EasyList and EasyPrivacy, one host per line. Run it
# now and then and commit the result. The app never downloads anything: the list is
# bundled. The list is used under CC BY-SA 3.0 (see App/Resources/Blocklist/LICENSE.txt).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/App/Resources/Blocklist/blocklist.txt"
SOURCES=(https://easylist.to/easylist/easylist.txt https://easylist.to/easylist/easyprivacy.txt)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for url in "${SOURCES[@]}"; do
  curl -fsSL "$url" -o "$TMP/$(basename "$url")"
  head -1 "$TMP/$(basename "$url")" | grep -q '^\[Adblock Plus' || { echo "Not a filter list: $url" >&2; exit 1; }
done

# Host rules with no options, or options that only name request types (and
# third-party): ||host^ / ||host^$third-party / ||google-analytics.com^$script,xmlhttprequest.
# Rules limited to some sites ($domain=), negated types (~script), popups, whole-document
# rules and redirects are left out: the engine blocks a listed host for every page and
# every sub-resource type.
TYPES='(third-party|script|image|stylesheet|xmlhttprequest|subdocument|ping|media|font|websocket|other|object)'
HOSTS="$( { cat "$TMP"/*.txt | tr -d '\r' \
  | grep -E "^\\|\\|[A-Za-z0-9.-]+\\^(\\\$$TYPES(,$TYPES)*)?\$" \
  | sed -E 's/^\|\|([^^]+)\^.*$/\1/'
  # Ours (MIT): giant ad hosts that EasyList blocks only by path (see the file).
  grep -vE '^(#|$)' "$ROOT/App/Resources/Blocklist/extra-hosts.txt"
} | tr 'A-Z' 'a-z' | grep -E '^[a-z0-9-]+(\.[a-z0-9-]+)+$' | sort -u)"
COUNT="$(printf '%s\n' "$HOSTS" | wc -l | tr -d ' ')"
[ "$COUNT" -gt 5000 ] || { echo "Only $COUNT hosts: refusing" >&2; exit 1; }

{
  echo "# Usun Browser blocklist: ad and tracker hosts from EasyList and EasyPrivacy"
  echo "# (https://easylist.to), plain host rules only. Generated $(date -u +%Y-%m-%d) by"
  echo "# scripts/update-blocklist.sh. Licensed CC BY-SA 3.0 (see LICENSE.txt). $COUNT hosts."
  printf '%s\n' "$HOSTS"
} > "$OUT"
echo "Wrote $COUNT hosts to $OUT"
