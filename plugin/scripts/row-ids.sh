#!/usr/bin/env bash
#
# row-ids.sh — what a stored Needs-you id names now (build-awaiting.sh's `.row-ids/map`).
#
#   row-ids.sh resolve [--instance DIR] <id|a-b>...
#
# Prints `<id> TAB <verb> TAB <path> TAB <label>` per live id; `stale <id>` for an id typed
# singly that no live row holds. A range `a-b` expands to the live ids inside it, never stale.
# Exit: 0 every id live · 1 any stale · 2 unknown: queue off, no AWAITING.md, no map, or a bad
# argument — the seed's reply rule then falls back to reprint and confirm. Never acts on a row.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$here/bundle-paths.sh" || exit 2

[ "${1:-}" = resolve ] || { echo "Usage: $(basename "$0") resolve [--instance DIR] <id|a-b>..." >&2; exit 2; }
shift; inst="."
[ "${1:-}" = --instance ] && { [ $# -ge 2 ] || exit 2; inst="$2"; shift 2; }
[ $# -gt 0 ] || { echo "row-ids: no id given" >&2; exit 2; }
for a in "$@"; do
  [[ "$a" =~ ^[0-9]+(-[0-9]+)?$ ]] || { echo "row-ids: not an id or a range: $a" >&2; exit 2; }
done
ab_awaiting_on "$inst" || { echo "row-ids: the queue is off (\"awaiting\": false)" >&2; exit 2; }
[ -f "$inst/$AB_AWAITING" ] || { echo "row-ids: no $AB_AWAITING" >&2; exit 2; }
map="$inst/$AB_ROW_IDS/map"
[ -r "$map" ] || { echo "row-ids: no row-id map yet ($AB_ROW_IDS/map)" >&2; exit 2; }

awk -F'\t' -v args="$*" '
  $1 ~ /^[0-9]+$/ { row[$1 + 0] = $1 "\t" $2 "\t" $3 "\t" $4; ids[++n] = $1 + 0 }
  END {
    k = split(args, a, " ")
    for (i = 1; i <= k; i++) {
      if (index(a[i], "-")) {
        split(a[i], r, "-"); lo = r[1] + 0; hi = r[2] + 0
        for (j = lo; j <= hi; j++) if (j in row) print row[j]
      } else if ((a[i] + 0) in row) print row[a[i] + 0]
      else { print "stale " a[i]; st = 1 }
    }
    exit st
  }' "$map"
