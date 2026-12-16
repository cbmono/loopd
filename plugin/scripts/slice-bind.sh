#!/usr/bin/env bash
#
# slice-bind.sh — bind a PR already in a task's `pr:` to the lowest slice of its `pr_criteria:`
# that has no PR yet, as the entry `"<url> · slice <n>"`; the first binding also records
# `pr_criteria_hash:`, the baseline merge-permit.sh holds a later mapping change against.
#
#   slice-bind.sh <task> <url>
#
# Exit: 0 bound, or already bound · 1 refused (not in pr:, or every slice has a PR) · 2 usage,
# an unreadable mapping, or a write that did not land. Reads through slice-map.sh.
set -uo pipefail
unset CDPATH

MAP="$(dirname "${BASH_SOURCE[0]:-$0}")/slice-map.sh"
task="${1:-}"; url="${2:-}"
[ $# -eq 2 ] && [ -f "$task" ] && [ -r "$task" ] || { sed -n '7p' "$0" | sed 's/^# *//' >&2; exit 2; }
want="$(printf '%s' "$url" | grep -oE 'https?://[^[:space:]]+/pull/[0-9]+')" || exit 2
"$MAP" check "$task" >/dev/null 2>&1; rc=$?
case "$rc" in 0|1) ;; *) echo "slice-bind: the pr_criteria: of $task cannot be read" >&2; exit 2 ;; esac
B="$("$MAP" entries "$task")" || exit 2
S="$("$MAP" slices "$task")" || exit 2
printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u && $2 != "-" { f = 1 } END { exit !f }' && exit 0
printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u { f = 1 } END { exit !f }' \
  || { echo "slice-bind: $want is not in the pr: of $task" >&2; exit 1; }
free="$(printf '%s\n' "$S" | awk -F'\t' '$2 == "" { print $1; exit }')"
[ -n "$free" ] || { echo "slice-bind: every slice already has a PR, so $want binds to none" >&2; exit 1; }
h="$("$MAP" hash "$task")" && [ -n "$h" ] || exit 2
hashed=0; "$MAP" baseline "$task" >/dev/null && hashed=1
entries="$(printf '%s\n' "$B" | awk -F'\t' -v u="$want" -v f="$free" '
  NF { if ($1 == u) { if (!d) print u " \302\267 slice " f; d = 1 } else print ($2 == "-") ? $1 : $1 " \302\267 slice " $2 }')"
tmp="$(dirname "$task")/.slice-bind.$$.md"
E="$entries" LC_ALL=C awk -v h="$h" -v hashed="$hashed" '
  function out_pr(   n, i, L) {
    print "pr:"; n = split(ENVIRON["E"], L, "\n")
    for (i = 1; i <= n; i++) if (L[i] != "") print "  - \"" L[i] "\""
    if (!hashed) print "pr_criteria_hash: " h
    done = 1
  }
  NR == 1 { print; fm = ($0 ~ /^---[[:space:]]*$/); next }
  fm && /^---[[:space:]]*$/ { inpr = 0; if (!done) out_pr(); fm = 0; print; next }
  fm && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = 0; if (index($0, "pr:") == 1) { inpr = 1; out_pr(); next } }
  fm && inpr { next }
  { print }' "$task" > "$tmp" || { rm -f "$tmp"; exit 2; }
cat "$tmp" > "$task" || { rm -f "$tmp"; exit 2; }
rm -f "$tmp"
[ "$("$MAP" slice "$task" "$want" 2>/dev/null)" = "$free" ] || { echo "slice-bind: the binding did not land in $task" >&2; exit 2; }
echo "bound $want to slice $free"
