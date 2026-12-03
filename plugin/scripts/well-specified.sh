#!/usr/bin/env bash
# well-specified.sh — may a `yolo` build draft be promoted while its critiques still run?
#   well-specified.sh <task-doc>
# Four checks, each printed `<check>: ok` or `<check>: <why>`: design (design.md
# `inputs_hash:` equals design-inputs.sh's), decisions (the project's `decisions:` is empty,
# every D<n> acknowledged), trigger (the newest `* <ISO 8601> refine:` line declares
# `trigger: …` and it does not name `heavily-inferred`), deferred (no ` · deferred` concern).
# Exit 0 all four pass · 1 one fails · 2 usage or unreadable. Exit 0 is the only clearance.
# Why: plugin/tick-steps/step-2-refine-drafts.md → "Approach critique".
set -uo pipefail
unset CDPATH

[ $# -eq 1 ] && [ -f "$1" ] && [ -r "$1" ] || { echo "usage: well-specified.sh <task-doc>" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
task="$1"; dir="$(dirname "$(dirname "$task")")"; proj="$dir/project.md"
[ -r "$proj" ] || { echo "well-specified: no readable project.md beside $task" >&2; exit 2; }

fm() { # <file> <key>
  awk -v key="$2" 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
    index($0, key ":") == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); gsub(/["\047 \r]/, "", v); print v; exit }' "$1"
}
fail=0
say() { echo "$1: $2"; [ "$2" = ok ] || fail=1; }

want="$(fm "$dir/design.md" inputs_hash 2>/dev/null)"
if [ ! -f "$dir/design.md" ]; then say design "no design.md"
elif [ -z "$want" ]; then say design "design.md has no inputs_hash"
else
  have="$(bash "$HERE/design-inputs.sh" "$dir" 2>/dev/null)" || { echo "well-specified: design-inputs.sh could not hash $dir" >&2; exit 2; }
  [ "$have" = "$want" ] && say design ok || say design "inputs_hash $want is stale (now $have): redraw first"
fi

d="$(bash "$HERE/fold-answers.sh" --list "$proj" decisions 2>/dev/null)" || { echo "well-specified: cannot read decisions in $proj" >&2; exit 2; }
n="$(printf '%s\n' "$d" | grep -c .)"
[ "$n" = 0 ] && say decisions ok || say decisions "$n unacknowledged D<n> in project.md"

refines="$(awk '/^# /{n = ($0 ~ /^# Notes[[:space:]]*$/); next}
             n && /^\* [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^ ]* refine:/' "$task")"
line="$(printf '%s\n' "$refines" | grep . | sort | tail -n1)"
if [ -z "$line" ]; then say trigger "no refine line"
elif printf '%s\n' "$refines" | grep -qvE '^\* [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z refine:'; then
  say trigger "a refine line's stamp is not UTC (…Z), so the newest cannot be told"
else case "$line" in
  *'trigger: '*) t="${line##*trigger: }"; t="${t%%[;.]*}"
    case "$t" in *heavily-inferred*) say trigger "heavily-inferred" ;; *) say trigger ok ;; esac ;;
  *) say trigger "the newest refine line declares no trigger:" ;;
esac; fi
n="$(bash "$HERE/fold-answers.sh" --list "$task" advisor_notes 2>/dev/null)" || { echo "well-specified: cannot read advisor_notes in $task" >&2; exit 2; }
n="$(printf '%s\n' "$n" | grep -c ' · deferred$')"
[ "$n" = 0 ] && say deferred ok || say deferred "$n deferred concern(s) in advisor_notes: step 2 raises them first"
exit "$fail"
