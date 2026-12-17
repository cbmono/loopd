#!/usr/bin/env bash
#
# slice-bind.sh — bind a PR already in a task's `pr:` to the slice of its `pr_criteria:` whose
# owned criteria are exactly the numbers on the body's rows, as the entry `"<url> · slice <n>"`;
# the first binding also records `pr_criteria_hash:`, the baseline merge-permit.sh holds a later
# mapping change against.
#
#   slice-bind.sh <task> <url> [--body-file <file>] [--which]
#
# The body is the PR's (`gh pr view`), or the file. `--which` writes nothing: it prints the slice
# the PR is bound to, else the one its rows name, for a PR not yet in pr: too. A slice that
# already has a PR takes a second one, the replacement for a closed slice PR. The task document
# is replaced by rename, never rewritten in place. Exit: 0 bound, or already bound · 1 refused (not in
# pr:, a mapping slice-map.sh check refuses, rows that match no slice, or a pr: entry holding a
# quote or a backslash, which it writes verbatim and so never re-escapes) · 2 usage, an unreadable
# mapping or body, or a write that did not land. Reads through slice-map.sh.
set -uo pipefail
unset CDPATH

MAP="$(dirname "${BASH_SOURCE[0]:-$0}")/slice-map.sh"
task="${1:-}"; url="${2:-}"; bf=""; which=""
usage() { sed -n '8p' "$0" | sed 's/^# *//' >&2; exit 2; }
[ $# -ge 2 ] || usage; shift 2
while [ $# -gt 0 ]; do
  case "$1" in --body-file) [ $# -ge 2 ] || usage; bf="$2"; shift 2 ;; --which) which=1; shift ;; *) usage ;; esac
done
[ -f "$task" ] && [ -r "$task" ] || usage
want="$(printf '%s' "$url" | grep -oE 'https?://[^[:space:]]+/pull/[0-9]+')" || exit 2
"$MAP" check "$task"; rc=$?
case "$rc" in
  0) ;;
  1) echo "slice-bind: the pr_criteria: of $task is refused (above), so $want binds to no slice" >&2; exit 1 ;;
  *) echo "slice-bind: the pr_criteria: of $task cannot be read" >&2; exit 2 ;;
esac
B="$("$MAP" entries "$task")" || exit 2
bound="$(printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u && $2 != "-" { print $2; exit }')"
[ -z "$bound" ] || { [ -z "$which" ] || echo "$bound"; exit 0; }
[ -n "$which" ] || printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u { f = 1 } END { exit !f }' \
  || { echo "slice-bind: $want is not in the pr: of $task" >&2; exit 1; }
if [ -n "$bf" ]; then body="$(cat "$bf" 2>/dev/null)" || { echo "slice-bind: cannot read $bf" >&2; exit 2; }
else body="$(gh pr view "$want" --json body -q .body </dev/null 2>/dev/null)" || { echo "slice-bind: gh cannot read the body of $want" >&2; exit 2; }
fi
rows="$(printf '%s\n' "$body" | LC_ALL=C awk '
  !on && /^[[:space:]]*\|[[:space:]]*#[[:space:]]*\|/ { on = 1; next }
  on && /^[[:space:]]*\|[-:[:space:]|]*$/ { next }
  on && !/^[[:space:]]*\|/ { exit }
  on { c = $0; sub(/^[[:space:]]*\|/, "", c); sub(/\|.*$/, "", c); gsub(/[*_`[:space:]]/, "", c); if (c ~ /^[0-9]+$/) print c + 0 }' \
  | sort -n | tr '\n' ' ' | sed 's/ $//')"
[ -n "$rows" ] || { echo "slice-bind: the body of $want has no numbered criteria rows, so it names no slice" >&2; exit 1; }
free=""
while IFS=$'\t' read -r id _; do
  [ "$("$MAP" owned "$task" "$id")" = "$rows" ] && { free="$id"; break; }
done < <("$MAP" slices "$task")
[ -n "$free" ] || { echo "slice-bind: the rows of $want ($rows) are the owned set of no slice in $task" >&2; exit 1; }
[ -z "$which" ] || { echo "$free"; exit 0; }
h="$("$MAP" hash "$task")" && [ -n "$h" ] || exit 2
hashed=0; "$MAP" baseline "$task" >/dev/null && hashed=1
case "$B" in *'"'*|*'\'*) echo "slice-bind: a pr: entry of $task holds a quote or a backslash, so it is not rewritten" >&2; exit 1 ;; esac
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
chmod "$(stat -c %a "$task" 2>/dev/null || stat -f %Lp "$task")" "$tmp" || { rm -f "$tmp"; exit 2; }
mv -f "$tmp" "$task" || { rm -f "$tmp"; exit 2; }
[ "$("$MAP" slice "$task" "$want" 2>/dev/null)" = "$free" ] || { echo "slice-bind: the binding did not land in $task" >&2; exit 2; }
echo "bound $want to slice $free"
