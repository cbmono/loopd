#!/usr/bin/env bash
# well-specified.sh — may a `yolo` build draft be promoted while its critiques still run?
#   well-specified.sh <task-doc> | --info-only <project.md>
# Three checks, each printed `<check>: ok` or `<check>: <why>`: design (design.md
# `inputs_hash:` equals design-inputs.sh's), decisions (the project's `decisions:` is empty,
# every D<n> acknowledged; under yolo with no guard kept (yolo-keep-guards.sh) an unanswered
# D<n> is information and only an answered-but-unfolded one counts), trigger (the newest refine line
# declares `trigger: …` and it does not name `heavily-inferred`). --info-only <project.md>
# answers only whether that project's unanswered D<n> are information: exit 0 yes, 1 no.
# Exit 0 all three pass · 1 one fails · 2 usage or unreadable. Exit 0 is the only clearance.
# Why: plugin/tick-steps/step-2-refine-drafts.md → "Approach critique".
set -uo pipefail
unset CDPATH

usage() { echo "usage: well-specified.sh <task-doc> | --info-only <project.md>" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
fm() { # <file> <key>
  awk -v key="$2" 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
    index($0, key ":") == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); gsub(/["\047 \r]/, "", v); print v; exit }' "$1"
}
info_only() { # <project.md>
  local inst guards
  [ "$(fm "$1" autonomy)" = yolo ] || return 1
  inst="$(dirname "$(dirname "$(dirname "$1")")")"
  bash "$HERE/resolve-autonomy.sh" --bundle "$inst" >/dev/null 2>&1 || return 1
  guards="$(bash "$HERE/yolo-keep-guards.sh" --instance "$inst" 2>/dev/null)" || return 1
  [ -z "$guards" ]
}

if [ "${1:-}" = --info-only ]; then
  [ $# -eq 2 ] && [ -r "$2" ] || usage
  info_only "$2"; exit $?
fi
[ $# -eq 1 ] && [ -f "$1" ] && [ -r "$1" ] || usage
task="$1"; dir="$(dirname "$(dirname "$task")")"; proj="$dir/project.md"
[ -r "$proj" ] || { echo "well-specified: no readable project.md beside $task" >&2; exit 2; }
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
info_only "$proj" && d="$(printf '%s\n' "$d" | awk -F ' --- ' 'NF > 1 && $NF ~ /[^[:space:]]/')"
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
exit "$fail"
