#!/usr/bin/env bash
# forge-cache.sh drop [--instance DIR] <pr-url>
# Drops one PR's entry from every tick cache under <instance>/.loopd/.forge/, the cache
# `plugin/core forge` keeps for one tick's non-gate reads (D23). Run on the tick's own push,
# comment or merge, so the next read of that PR in the tick is live. Writes nothing else.
# Exit 0 dropped or nothing to drop · 2 usage. Tests: tests/forge.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2

usage() { sed -n '2p' "$0" | sed 's/^# //' >&2; exit 2; }
[ "${1:-}" = drop ] || usage
shift
inst="."
[ "${1:-}" = --instance ] && { [ $# -ge 2 ] || usage; inst="$2"; shift 2; }
[ $# -eq 1 ] || usage
[[ "$1" =~ ^https://([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/pull/([0-9]+)$ ]] || usage
key="$(printf '%s_%s_%s_%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}" | tr 'A-Z' 'a-z')"
for f in "$inst/$AB_DIR/.forge"/*/"$key.json"; do
  [ -f "$f" ] && [ ! -L "$f" ] && rm -f "$f"
done
exit 0
