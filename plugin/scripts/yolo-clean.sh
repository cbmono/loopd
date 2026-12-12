#!/usr/bin/env bash
# yolo-clean.sh — may the loop promote this build draft under yolo, by its own content?
#   yolo-clean.sh <task-doc>
# Clean: `kind: build`, no `imported:`, `acceptance_criteria` filled, `open_questions` empty, a `## Verified
# facts` section, a ran critique receipt in `advisor_notes`, and well-specified.sh exit 0.
# Prints `not yolo-clean: <why>` for the first that fails. The one definition build-awaiting.sh
# (the yolo-clean mark) and promote-permit.sh read. Exit 0 clean · 1 not · 2 usage.
# Reasoning: the companion's AUTONOMY.md → "Promotion under `yolo`".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
[ $# -eq 1 ] && [ -f "$1" ] && [ -r "$1" ] || { echo "usage: yolo-clean.sh <task-doc>" >&2; exit 2; }
. "$HERE/lib/critique-receipt.sh" || exit 2
not() { echo "not yolo-clean: $1"; exit 1; }
fm() { awk -v key="$2" 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
  index($0, key ":") == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); sub(/[ \t]+#.*/, "", v); gsub(/["\047 \r]/, "", v); print v; exit }' "$1"; }
list() { bash "$HERE/fold-answers.sh" --list "$1" "$2" 2>/dev/null; }

[ "$(fm "$1" kind)" = build ] || not "not a kind: build task"
src="$(fm "$1" imported)"; [ -z "$src" ] || not "imported: $src, so the owner promotes it"
crit="$(list "$1" acceptance_criteria)" || not "acceptance_criteria unreadable"; [ -n "${crit//[[:space:]]/}" ] || not "acceptance_criteria is empty"
oq="$(list "$1" open_questions)" || not "open_questions unreadable"; [ -z "${oq//[[:space:]]/}" ] || not "open_questions is not empty"
bash "$HERE/verified-facts.sh" --presence "$1" >/dev/null 2>&1 || not "no Verified facts section"
notes="$(list "$1" advisor_notes)" || not "advisor_notes unreadable"
printf '%s\n' "$notes" | grep . | grep -qvE "$CRITIQUE_NOT_RUN" || not "no ran critique receipt"
ws="$(bash "$HERE/well-specified.sh" "$1" 2>&1)" || not "well-specified.sh: $(grep -v ': ok$' <<<"$ws" | head -n1)"
exit 0
