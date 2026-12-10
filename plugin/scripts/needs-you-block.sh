#!/usr/bin/env bash
#
# needs-you-block.sh — THE Needs-you block, printed by whats-up.sh and tick-reap.sh unchanged:
# AWAITING.md's rows under their stored ids (`- #7 … `prom 7``), each 🔀 merge row's merge-line.sh
# line and its `  > ` notes, one line per shared reply, then ab_all_at_once's line. A page where a
# row has no id prints `- <row>` with no reply token, ranged line or all-at-once line. --rows-only:
# rows and notes alone (a state line otherwise), no gh read, for tick-reap.sh's hash.
# Exit and text: 0 `ℹ️ **Needs you:**` · 1 `Nothing needs you.` (no row, `_None._`) · 2 `… not an
# instance root` · 3 `… is not a regular file` / `… cannot be read` · 4 `… queue is off: …`
# (`awaiting: false`), `… off until the next stamp …` (no file), `… not yet filled …` · 5 usage
# · `--quiet` with unchanged rows: tick-reap.sh prints nothing (exit 0), with 0 gh reads.
# With core.render `on` and an AWAITING.json no older than AWAITING.md that says `renderer: core`, the
# block is that file's `rendered` (awaiting-core.sh wrote it); in every other case it is rendered here.
#   needs-you-block.sh [--instance DIR] [--rows-only]   Verified by tests/needs-you-block.test.sh.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$here/bundle-paths.sh" || exit 2
. "$here/counts.sh" || exit 2

inst=.; rows_only=no
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || { sed -n '14p' "$0" >&2; exit 5; }; inst="$2"; shift 2 ;;
    --rows-only) rows_only=yes; shift ;;
    *) sed -n '14p' "$0" >&2; exit 5 ;;
  esac
done
cd "$inst" 2>/dev/null && ab_is_bundle . || { echo "needs-you-block: $inst is not an instance root (instance.config.json)."; exit 2; }
f="$AB_AWAITING"

if ! ab_awaiting_on .; then
  echo "The Needs-you queue is off: \"awaiting\": false in instance.config.json. Remove the key (or set it true) and run /${PLUGIN_NAME}:init to turn it back on."
  exit 4
fi
if [ ! -e "$f" ]; then
  echo "The Needs-you queue is off until the next stamp: no $f. /${PLUGIN_NAME}:init recreates it; the next dispatch tick that changes something fills it."
  exit 4
fi
[ -f "$f" ] || { echo "needs-you-block: $f exists but is not a regular file — remove it, then run /${PLUGIN_NAME}:init."; exit 3; }
[ -r "$f" ] || { echo "needs-you-block: $f exists but cannot be read — chmod +r $f."; exit 3; }
if ! grep -qE '^##[[:space:]].*Awaiting you' "$f"; then
  echo "The Needs-you queue is on, and not yet filled: the next dispatch tick that changes something writes it."
  exit 4
fi

json="${f%.md}.json"
if [ "$rows_only" = no ] && [ -f "$json" ] && [ ! "$f" -nt "$json" ] && grep -q '"renderer": "core"' "$json"; then
  core="$(python3 -c '
import json, sys
try: d = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError): sys.exit(9)
if d.get("renderer") != "core" or not isinstance(d.get("rendered"), str) or not d["rendered"]: sys.exit(9)
sys.stdout.write(d["rendered"]); sys.exit(0 if d.get("rows") else 1)' "$json" 2>/dev/null)"; rc=$?
  case "$rc" in
    0|1) [ "$(bash "$here/resolve-config.sh" --instance . --json core render 2>/dev/null)" != '"on"' ] || { printf '%s\n' "$core"; exit "$rc"; } ;;
  esac
fi

items="$(awk '/^##[[:space:]].*Awaiting you/ { inblk=1; next }
              inblk && /^##[[:space:]]/       { exit }
              inblk && /^[[:space:]]*\* /     { if (r != "") print r; r = $0; sub(/^[[:space:]]*\* /, "", r); next }
              inblk && r != "" && /^[[:space:]]+[^[:space:]]/ { r = r "\036" $0 }
              END { if (r != "") print r }' "$f")"
[ -n "$items" ] || { echo "Nothing needs you."; exit 1; }
deferred="$(awk '/^##[[:space:]].*Awaiting you/ { inblk=1; next }
                 inblk && /^##[[:space:]]/       { exit }
                 inblk && /^[[:space:]]*\* /     { r++ }
                 inblk && r && index($0, " · deferred by grant · grant: ") { d[r] = 1 }
                 END { printf " "; for (i = 1; i <= r; i++) if (i in d) printf "%d ", i }' "$f")"

items="$(printf '%s\n' "$items" | awk -v inst="$(pwd -P)" '
  { line = $0; out = ""
    while (match(line, /\]\(\/[^)]*\)/)) {
      pre = substr(line, 1, RSTART + 1); tgt = substr(line, RSTART + 2, RLENGTH - 3); line = substr(line, RSTART + RLENGTH)
      path = inst tgt
      if ((getline _ < path) >= 0) { close(path); tgt = path }
      out = out pre tgt ")"
    }
    print out line }')"

noid="$(printf '%s\n' "$items" | awk "$(cat "$here/lib/row-id.awk")"'
  { c = index($0, "\036"); if (rowid("* " (c ? substr($0, 1, c - 1) : $0)) == "") { print "yes"; exit } }')"

render() {
  printf '%s\n' "$items" | awk -v deferred="$deferred" -v ro="$rows_only" -v noid="$noid" "$(cat "$here/lib/reply-ranges.awk" "$here/lib/row-id.awk" "$here/lib/merge-row.awk")"'
  function tok(v) {
    if (v == "prom" || v == "approve") return "prom"
    if (v == "merge") return "mrg"
    if (v == "close") return "cls"
    if (v == "answer" || v == "unblock" || v == "grant") return "ans"
    if (v == "review") return "ok"
    return ""
  }
  { c = index($0, "\036"); note[NR] = c ? substr($0, c + 1) : ""; gsub(/\036/, "\n", note[NR])
    if (c) $0 = substr($0, 1, c - 1)
    line[NR] = $0; id[NR] = rowid("* " $0) }
  END {
    if (ro != "yes") print "ℹ️ **Needs you:**"
    for (r = 1; r <= NR; r++) {
      $0 = line[r]; t = ""
      if ($2 ~ /^\*\*[a-z]+\*\*$/) t = tok(substr($2, 3, length($2) - 4))
      if (t == "ok" && $0 !~ / · D[0-9]+:/) t = ""
      if (noid == "yes") printf "- %s\n", unhead($0)
      else if (t == "") printf "- #%s %s\n", id[r], unhead(substr(unid("* " $0), 3))
      else printf "- #%s %s `%s %d`\n", id[r], unhead(substr(unid("* " $0), 3)), t, id[r]
      if (t != "" && ro != "yes" && (mk = mergemark("* " line[r], note[r])) != "") print mk
      if (note[r] != "") print note[r]
      if (t == "" || noid == "yes" || index(deferred, " " r " ")) continue
      if (!(t in n)) order[++k] = t
      nums[t, ++n[t]] = id[r]
    }
    if (ro == "yes") exit
    for (i = 1; i <= k; i++) if (n[order[i]] >= 2) printf "`%s`\n", ranged(order[i])
  }'
}

if [ "$rows_only" = yes ]; then render; exit 0; fi
render | bash "$here/merge-line.sh" --filter
[ -n "$noid" ] && exit 0
all="$(ab_all_at_once .)"
[ -z "$all" ] || echo "$AB_ALL_AT_ONCE\`$all\`"
exit 0
