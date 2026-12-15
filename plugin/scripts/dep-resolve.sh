#!/usr/bin/env bash
# dep-resolve.sh — resolve a task's `depends_on` entries by lib/dep-resolve.awk, the one rule.
#   Usage: dep-resolve.sh <task-doc> <entry>...
# <task-doc> is a file under <bundle>/projects/<slug>/tasks/. Prints one line per entry, in order:
# `/projects/<slug>/tasks/<file>.md`, or `unresolvable <reason>` (`no task`, `ambiguous: <files>`,
# `not a task path`). Exit 0 answered · 2 cannot read · 3 usage. Verified by tests/dep-resolve.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

[ $# -ge 2 ] || { sed -n 3p "$0" >&2; exit 3; }
RULE="$(cat "$HERE/lib/dep-resolve.awk")" || exit 2
tasks="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || exit 2
proj="$(dirname "$tasks")"; root="$(dirname "$(dirname "$proj")")"
[ "$(basename "$tasks")" = tasks ] && [ "$(basename "$(dirname "$proj")")" = projects ] || exit 2
slug="$(basename "$proj")"; shift

{ for f in "$root"/projects/*/tasks/*.md; do [ -f "$f" ] && printf 'K\t%s\n' "${f#"$root"}"; done
  for e in "$@"; do printf 'E\t%s\n' "$e"; done
} | awk -v slug="$slug" "$RULE"'
  { v = substr($0, 3) }
  /^K\t/ { known[v] = 1; next }
  /^E\t/ { print dep_resolve(v, slug, known) }
'
