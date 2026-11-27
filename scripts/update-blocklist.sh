#!/bin/bash
# Regenerates App/Resources/Blocklist/blocklist.txt from the host rules of EasyList and
# EasyPrivacy (keeping their request-type and third-party limits and their host
# exceptions) plus our extra-hosts.txt. Run it now and then and commit the result. The
# app never downloads anything: the list is bundled. The combined list is distributed
# under CC BY-SA 3.0 (see App/Resources/Blocklist/LICENSE.txt).
#
# Line format (read by the engine, UBBlocker):
#   host          block every sub-resource type to host and its subdomains
#   host $opts    opts is a comma list from: third-party, script, image, stylesheet,
#                 xmlhttprequest, subdocument, ping, media, font, websocket, other, object.
#                 Block only the named types (all types if none is named); with
#                 third-party, only when the top page's site is not host or a subdomain.
#   @@host        never block host or its subdomains
#   # ...         comment
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/App/Resources/Blocklist"
OUT="$DIR/blocklist.txt"
SOURCES=(https://easylist.to/easylist/easylist.txt https://easylist.to/easylist/easyprivacy.txt)
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for url in "${SOURCES[@]}"; do
  curl -fsSL "$url" -o "$TMP/$(basename "$url")"
  head -1 "$TMP/$(basename "$url")" | grep -q '^\[Adblock Plus' || { echo "Not a filter list: $url" >&2; exit 1; }
done

# Blocking rules kept: ||host^ with no options, or options that only name request types
# and third-party (||google-analytics.com^$script,third-party,xmlhttprequest). Rules with
# a path, $domain=, negations (~script, ~third-party), popup, document, redirect or any
# other option are left out.
# Exceptions kept: @@||host (with or without a path) and no $domain=; the path and the
# other options are ignored, so the whole host is allowed (the safe side). Exceptions
# whose options only concern popups or hiding page elements are left out: they never
# unblock a request.
# Merging per host: the types are the union, but a rule with no type means all types;
# third-party applies only if every rule for the host has it. extra-hosts.txt (ours, MIT)
# adds hosts with no limits.
{ cat "$TMP"/easylist.txt "$TMP"/easyprivacy.txt | tr -d '\r'
  grep -vE '^(#|$)' "$DIR/extra-hosts.txt" | sed 's/^/EXTRA /'
} | awk '
  BEGIN {
    split("third-party script image stylesheet xmlhttprequest subdocument ping media font websocket other object", known, " ")
    for (i in known) allowed_opt[known[i]] = 1
    split("popup generichide elemhide specifichide genericblock", cosmetic, " ")
    for (i in cosmetic) cosmetic_opt[cosmetic[i]] = 1
  }
  function valid_host(h) { return h ~ /^[a-z0-9-]+(\.[a-z0-9-]+)+$/ }
  # Records one blocking rule: types is a comma list ("" = all), tp 1 if third-party.
  function add(h, types, tp,    n, parts, i) {
    if (!(h in seen)) { seen[h] = 1; all[h] = 0; tp_all[h] = 1 }
    if (!tp) tp_all[h] = 0
    if (types == "") { all[h] = 1; return }
    n = split(types, parts, ",")
    for (i = 1; i <= n; i++) typeset[h, parts[i]] = 1
  }
  $1 == "EXTRA" { h = tolower($2); if (valid_host(h)) add(h, "", 0); next }
  /^@@\|\|/ {
    rule = tolower(substr($0, 5))
    if (!match(rule, /^[a-z0-9.-]+/)) next
    h = substr(rule, 1, RLENGTH); rest = substr(rule, RLENGTH + 1)
    if (rest != "" && rest !~ /^[\^\/:$|]/) next   # host must end here (not a prefix)
    if (!valid_host(h)) next
    opts = ""; d = index(rest, "$"); if (d) opts = substr(rest, d + 1)
    if (opts ~ /(^|,)domain=/) next
    if (opts != "") {
      n = split(opts, parts, ","); only_cosmetic = 1
      for (i = 1; i <= n; i++) if (!(parts[i] in cosmetic_opt)) only_cosmetic = 0
      if (only_cosmetic) next
    }
    exception[h] = 1
    next
  }
  /^\|\|/ {
    rule = tolower(substr($0, 3))
    if (!match(rule, /^[a-z0-9.-]+\^/)) next
    h = substr(rule, 1, RLENGTH - 1); rest = substr(rule, RLENGTH + 1)
    if (!valid_host(h)) next
    if (rest == "") { add(h, "", 0); next }
    if (substr(rest, 1, 1) != "$") next             # a path: left out
    n = split(substr(rest, 2), parts, ","); types = ""; tp = 0
    for (i = 1; i <= n; i++) {
      if (!(parts[i] in allowed_opt)) next          # any other option: rule left out
      if (parts[i] == "third-party") tp = 1
      else types = types (types == "" ? "" : ",") parts[i]
    }
    add(h, types, tp)
  }
  END {
    for (h in seen) {
      opts = ""
      if (!all[h]) for (i = 2; i in known; i++) if ((h, known[i]) in typeset) opts = opts (opts == "" ? "" : ",") known[i]
      if (tp_all[h]) opts = "third-party" (opts == "" ? "" : "," opts)
      print h (opts == "" ? "" : " $" opts)
    }
    for (h in exception) print "@@" h
  }
' | LC_ALL=C sort > "$TMP/rules"
grep -v '^@@' "$TMP/rules" > "$TMP/block" || true
grep '^@@' "$TMP/rules" > "$TMP/allow" || true

COUNT="$(wc -l < "$TMP/block" | tr -d ' ')"
TYPED="$(grep -E ' \$' "$TMP/block" | grep -cvE ' \$third-party$' || true)"
THIRD="$(grep -c 'third-party' "$TMP/block" || true)"
EXCEPTIONS="$(wc -l < "$TMP/allow" | tr -d ' ')"
[ "$COUNT" -gt 5000 ] || { echo "Only $COUNT hosts: refusing" >&2; exit 1; }

# Sanity checks: first-party sites EasyList limits must not be blocked for scripts on
# their own site; giant first-party sites must not be listed; the big ad hosts must be.
fail() { echo "Sanity check failed: $*" >&2; exit 1; }
rule() { grep -E "^$(printf '%s' "$1" | sed 's/\./\\./g')( |\$)" "$TMP/block" || true; }
for host in soundcloud.com otto.de duckdns.org; do
  line="$(rule "$host")"
  [ -z "$line" ] || printf '%s\n' "$line" | grep -qE '^[^ ]+ \$((third-party|ping|websocket),?)+$' \
    || fail "$host must be absent or limited to ping/websocket: '$line'"
  [ -z "$line" ] || printf '%s\n' "$line" | grep -qE '(ping|websocket)' \
    || fail "$host must be limited to ping/websocket: '$line'"
done
for host in google.com youtube.com facebook.com amazon.com; do
  [ -z "$(rule "$host")" ] || fail "$host must not be listed: '$(rule "$host")'"
done
for host in doubleclick.net google-analytics.com googlesyndication.com; do
  [ -n "$(rule "$host")" ] || fail "$host must be listed"
  ! grep -qx "@@$host" "$TMP/allow" || fail "$host must not be an exception"
done

{
  echo "# Usun Browser blocklist: ad and tracker host rules from EasyList and EasyPrivacy"
  echo "# (https://easylist.to), with their request-type and third-party limits and their host"
  echo "# exceptions, plus a few hosts of our own (extra-hosts.txt, MIT). Generated"
  echo "# $(date -u +%Y-%m-%d) by scripts/update-blocklist.sh. The combined file is distributed"
  echo "# under CC BY-SA 3.0 (see LICENSE.txt). $COUNT hosts ($TYPED limited to some request"
  echo "# types, $THIRD to third-party requests), $EXCEPTIONS exceptions."
  echo "#"
  echo "# Lines:"
  echo "#   host          block every sub-resource type to host and its subdomains"
  echo "#   host \$opts    block only the types named in opts (comma list of third-party, script,"
  echo "#                 image, stylesheet, xmlhttprequest, subdocument, ping, media, font,"
  echo "#                 websocket, other, object; all types if none is named); with"
  echo "#                 third-party, only when the top page's site is not host or a subdomain"
  echo "#   @@host        never block host or its subdomains"
  cat "$TMP/block" "$TMP/allow"
} > "$OUT"
echo "Wrote $COUNT hosts ($TYPED type-limited, $THIRD third-party only) and $EXCEPTIONS exceptions to $OUT"
for host in soundcloud.com otto.de duckdns.org sentry.io doubleclick.net google-analytics.com googlesyndication.com; do
  line="$(rule "$host")"; echo "  ${line:-$host (absent)}"
done
