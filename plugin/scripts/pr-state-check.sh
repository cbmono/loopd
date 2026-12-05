#!/usr/bin/env bash
#
# pr-state-check.sh — read the PRs about to go into a task's `pr:` in ONE pr-states.sh call,
# before the task is set `in-review` (seed/CONVENTIONS.md → "Write back the result").
#
#   pr-state-check.sh <task-doc> <pr-url>... [--preview]
#
# Exit 0 every PR OPEN or MERGED; a draft only with --preview and a `preview: <url>` # Notes line
# · 1 a CLOSED-unmerged PR or a draft · 2 unknown: no URL, not github.com, a failed read. On 1 or 2
# stdout is each `in-review not written: <pr> <state>` line # Notes lacks. Verified by tests/pr-state-check.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "$0")" && pwd)" || exit 2

[ $# -gt 0 ] || { sed -n '6p' "$0" >&2; exit 2; }
doc="$1"; shift
[ -f "$doc" ] && [ -r "$doc" ] || { echo "pr-state-check: cannot read $doc" >&2; exit 2; }
preview=""
for a in "$@"; do shift; case "$a" in --preview) preview=1 ;; *) set -- "$@" "$a" ;; esac; done

notes="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm { if ($0 == "---") fm = 0; next }
              /^# / { on = ($0 == "# Notes"); next } on' "$doc")"
has_note() { # <text> — a # Notes line ending in it, or holding it before a space
  awk -v t="$1" '{ i = index($0, t); c = substr($0, i + length(t), 1) }
                 i && (c == "" || c == " ") { f = 1 } END { exit !f }' <<<"$notes"
}
note() { has_note "in-review not written: $1" || printf 'in-review not written: %s\n' "$1"; }

[ $# -gt 0 ] || { note "none UNKNOWN"; exit 2; }
re='^https://([^/]+)/[^/]+/[^/]+/pull/[0-9]+$'; bad=0
for u; do
  if [[ $u =~ $re ]]; then
    [ "${BASH_REMATCH[1]}" = github.com ] || { note "$u UNKNOWN (host ${BASH_REMATCH[1]})"; bad=1; }
  else
    note "$u UNKNOWN"; bad=1
  fi
done
[ "$bad" = 0 ] || exit 2

rows="$(bash "$HERE/pr-states.sh" --draft "$@" 2>/dev/null)" && [ -n "$rows" ] || { note "$* UNKNOWN"; exit 2; }
rc=0
while read -r u st _ _ dr; do
  case "$st $dr" in
    "MERGED "*|"OPEN ready") ;;
    "OPEN draft") [ -n "$preview" ] && has_note "preview: $u" || { note "$u DRAFT"; rc=1; } ;;
    "CLOSED "*) note "$u CLOSED"; rc=1 ;;
    *) note "$u UNKNOWN"; exit 2 ;;
  esac
done <<<"$rows"
exit "$rc"
