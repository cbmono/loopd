#!/usr/bin/env bash
#
# research-deliverable.sh — whether a never-dispatched research task's deliverable already meets its criteria.
#   Usage: research-deliverable.sh <task-doc>
# Eligible (exit 0): research (task kind, else the project's), ready, in-progress or in-review, no `* DISPATCH`
# line, empty `pr:`, every depends_on done or cancelled, no open question or caveat. Prints `complete`,
# `incomplete` or `unchecked`, then `artifact <bundle path>` per checked file. A criterion is checked only as
# `grep -c <pattern> <path>` prints <N>, run as argv inside deliverables/ (D241). Failing beats unchecked.
# Exit 1 ineligible, one `ineligible: <why>` line · 2 usage or an unreadable list. Reasoning: loopd-core task-051.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ $# -eq 1 ] || { sed -n '4p' "$0" >&2; exit 2; }
[ -r "$1" ] || { echo "research-deliverable: cannot read $1" >&2; exit 2; }
tasks="$(cd "$(dirname "$1")" && pwd -P)" || exit 2
doc="$tasks/$(basename "$1")"; proj="$(dirname "$tasks")"; slug="$(basename "$proj")"; root="$(dirname "$(dirname "$proj")")"
no() { echo "ineligible: $*"; exit 1; }

deps="$(bash "$HERE/fold-answers.sh" --list "$doc" depends_on 2>/dev/null)" || exit 2
docs=("$doc" "$proj/project.md"); bad=""
while IFS= read -r d; do
  case "$d" in
    '') continue ;;
    *..*) bad="${bad:-depends_on $d is not a task path}"; continue ;;
    /projects/*/tasks/*|projects/*/tasks/*) d="$root/${d#/}" ;;
    *[!A-Za-z0-9._-]*) bad="${bad:-depends_on $d is not a task path}"; continue ;;
    *) d="$tasks/$d" ;;
  esac
  d="${d%.md}.md"; [ -f "$d" ] || { bad="${bad:-depends_on $(basename "$d" .md) is not a task here}"; continue; }
  docs+=("$d")
done <<<"$deps"
heads="$(awk 'FNR == 1 { on = ($0 == "---"); next } on && $0 == "---" { on = 0 }
  on && /^(status|kind):/ { k = $0; sub(/:.*/, "", k); v = $0; sub(/^[a-z]+:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
    gsub(/["\047[:space:]]/, "", v); if (!((FILENAME, k) in seen)) { seen[FILENAME, k] = 1; print FILENAME "\t" k "\t" v } }' "${docs[@]}" 2>/dev/null)"
val() { awk -F'\t' -v f="$1" -v k="$2" '$1 == f && $2 == k { print $3; exit }' <<<"$heads"; }

kind="$(val "$doc" kind)"; [ -n "$kind" ] || kind="$(val "$proj/project.md" kind)"
[ "$kind" = research ] || no "not a research task"
st="$(val "$doc" status)"
case "$st" in ready|in-progress|in-review) ;; *) no "status ${st:-unset}" ;; esac
! grep -q '^\* DISPATCH ' "$doc" || no "dispatched"
pr="$(bash "$HERE/fold-answers.sh" --list "$doc" pr 2>/dev/null)" || no "pr: is not an empty list"
[ -z "$pr" ] || no "has a PR"
[ -z "$bad" ] || no "$bad"
for d in "${docs[@]:2}"; do
  case "$(val "$d" status)" in done|cancelled) ;; *) no "depends_on $(basename "$d" .md) is not done" ;; esac
done
qs="$(bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null)" || exit 2
while IFS= read -r e; do
  [ -n "$e" ] || continue
  case "$e" in *' --- '*) a="${e##* --- }"; [ -n "${a//[[:space:]]/}" ] && continue ;; esac
  no "an open question"
done <<<"$qs"
cav="$(bash "$HERE/fold-answers.sh" --list "$doc" open_caveats 2>/dev/null)" || exit 2
[ -z "$cav" ] || no "an open caveat"

crit="$(bash "$HERE/fold-answers.sh" --list "$doc" acceptance_criteria 2>/dev/null)" || exit 2
SPAN2='^``[[:space:]](.*)[[:space:]]``[[:space:]]+prints[[:space:]]+([0-9]+)$'
SPAN1='^`([^`]*)`[[:space:]]+prints[[:space:]]+([0-9]+)$'
CMD="^grep[[:space:]]+-c[[:space:]]+('([^']*)'|([^[:space:]'\"]+))[[:space:]]+([^[:space:]]+)$"
n=0; fail=0; unchecked=0; arts=""
dr="$(cd "$proj/deliverables" 2>/dev/null && pwd -P)"
while IFS= read -r c; do
  [ -n "$c" ] || continue
  n=$((n + 1))
  if [[ "$c" =~ $SPAN2 ]] || [[ "$c" =~ $SPAN1 ]]; then cmd="${BASH_REMATCH[1]}"; want="${BASH_REMATCH[2]}"
  else unchecked=1; continue; fi
  [[ "$cmd" =~ $CMD ]] || { unchecked=1; continue; }
  pat="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"; p="${BASH_REMATCH[4]}"
  if ! [[ "$p" =~ ^deliverables/[A-Za-z0-9._/-]+$ ]] || [[ "/$p/" == */../* ]]; then unchecked=1; continue; fi
  [ -n "$dr" ] && [ -f "$proj/$p" ] || { fail=1; continue; }
  rp="$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$proj/$p")" || { unchecked=1; continue; }
  case "$rp" in "$dr"/*) ;; *) unchecked=1; continue ;; esac
  case "$arts" in *"|$p|"*) ;; *) arts="$arts|$p|" ;; esac
  got="$(grep -c -e "$pat" -- "$rp" 2>/dev/null </dev/null)"; [ $? -lt 2 ] && [ "$got" = "$want" ] || fail=1
done <<<"$crit"

if [ "$fail" = 1 ]; then echo incomplete
elif [ "$unchecked" = 1 ] || [ "$n" = 0 ]; then echo unchecked
else echo complete; fi
printf '%s' "$arts" | tr '|' '\n' | sed -n "s#^deliverables/#artifact /projects/$slug/deliverables/#p"
exit 0
