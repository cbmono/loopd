#!/usr/bin/env bash
#
# critical-class.sh — which critical classes a loop-merged gate-file PR touches (loopd-core D283, D285).
#   critical-class.sh --repo O/R --pr N --head SHA [--bundle DIR]   one line: classes comma-joined, `-` none, `unknown` a failed read
#   critical-class.sh paths <path>...                               the same line for these paths, offline
#   critical-class.sh map                                           the default map, `<class> TAB <path>`; `-` is non-critical
# Gate paths come from clearance-receipt.sh gate-files, offline; other paths from `gh pr diff --name-only`
# under a 10 s bound, read only when config `criticalClasses` adds a glob. A gate path no map line names is
# critical (availability). The map is plugin/data/critical-classes.tsv. Config only adds classes, never
# removes one. Exit: 0 printed · 2 usage or an unreadable map.
# Verified by tests/critical-class.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2

MAP="$(grep -v '^#' "$HERE/../data/critical-classes.tsv" 2>/dev/null)" && [ -n "$MAP" ] || { echo "critical-class: the default map is unreadable" >&2; exit 2; }

usage() { sed -n '3,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

class_of() { # <path> -> its default class
  local k p
  while IFS=$'\t' read -r k p; do
    case "$p" in */) [ "${1#"$p"}" != "$1" ] && { echo "$k"; return; } ;; *) [ "$1" = "$p" ] && { echo "$k"; return; } ;; esac
  done <<<"$MAP"
  echo availability
}

added() { # <bundle> -> `<class> TAB <glob>` per config criticalClasses entry
  local j
  j="$(bash "$HERE/resolve-config.sh" --instance "$1" --json criticalClasses 2>/dev/null)" || return 0
  jq -r 'to_entries[] | select(.key | test("^[a-z][a-z0-9-]*$")) | .key as $k
         | (.value | if type == "array" then .[] else empty end) | select(type == "string" and length > 0) | "\($k)\t\(.)"' <<<"$j" 2>/dev/null
}

diff_names() { # <pr> <repo> -> the PR's paths; 1 on a failed read or past 10 s (SIGKILL: gh ignores SIGALRM)
  local f child dog rc=0
  f="$(mktemp "${TMPDIR:-/tmp}/critical-class.XXXXXX")" || return 1
  gh pr diff "$1" --repo "$2" --name-only >"$f" 2>/dev/null </dev/null & child=$!
  perl -e 'sleep shift; kill 9, shift' 10 "$child" >/dev/null 2>&1 & dog=$!
  wait "$child" || rc=$?
  kill "$dog" 2>/dev/null; wait "$dog" 2>/dev/null
  [ "$rc" = 0 ] && cat "$f"
  rm -f "$f"
  return "$rc"
}

classify() { # <bundle or empty> <gate paths> <other paths or `!` unread> -> the line
  local p k g out="" globs=""
  [ -z "$1" ] || globs="$(added "$1")"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    k="$(class_of "$p")"; [ "$k" = - ] || out="$out$k"$'\n'
  done <<<"$2"
  [ "$3" != '!' ] || out="${out}unknown"$'\n'
  while IFS=$'\t' read -r k g; do
    [ -n "$g" ] || continue
    while IFS= read -r p; do
      [ -n "$p" ] && [ "$p" != '!' ] && [[ "$p" == $g ]] && out="$out$k"$'\n'
    done <<<"$(printf '%s\n%s' "$2" "$3")"
  done <<<"$globs"
  out="$(printf '%s' "$out" | sed '/^$/d' | LC_ALL=C sort -u | paste -sd, -)"
  printf '%s\n' "${out:--}"
}

case "${1:-}" in
  map) [ $# -eq 1 ] || usage; printf '%s\n' "$MAP"; exit 0 ;;
  paths) shift; classify "" "$(printf '%s\n' "$@")" ""; exit 0 ;;
esac
repo=""; pr=""; head=""; bundle="${CLAUDE_PROJECT_DIR:-$PWD}"
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
    --pr) [ $# -ge 2 ] || usage; pr="$2"; shift 2 ;;
    --head) [ $# -ge 2 ] || usage; head="$2"; shift 2 ;;
    --bundle) [ $# -ge 2 ] || usage; bundle="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ "$pr" =~ ^[0-9]+$ ]] && [ -n "$head" ] || usage
gates="$(bash "$HERE/clearance-receipt.sh" gate-files --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>/dev/null)" \
  || { echo unknown; exit 0; }
other=""
if [ -n "$(added "$bundle")" ]; then
  other="$(diff_names "$pr" "$repo")" || other='!'
  [ -n "$other" ] || other='!'
fi
classify "$bundle" "$gates" "$other"
