#!/usr/bin/env bash
# concern-class.sh — does each critique concern end with a ` [class: <tag>]` from the class list?
#   concern-class.sh --list
#   concern-class.sh [--untag] <concern>...
# --list prints the classes, one per line: the list yolo-default.sh and yolo-keep-guards.sh read.
# Default: prints `bad-class <tag|missing>: <concern>` for each concern whose tag is absent or
# outside the list. --untag prints every concern, such a tag replaced by ` [class: untagged]`.
# Exit: 0 every tag is in the list, or --list, or --untag · 1 a bad tag · 2 usage.
# Reasoning: tick step 2, "Approach critique"; plugin/agents/plan-architect.md, "How to report".
set -uo pipefail

CLASSES="gate spend credential deletion overturn ask-human none"
usage() { sed -n '3,4p' "$0" | sed 's/^# *//' >&2; exit 2; }

untag=0
case "${1:-}" in
  --list) [ $# -eq 1 ] || usage; printf '%s\n' $CLASSES; exit 0 ;;
  --untag) untag=1; shift ;;
  -*) usage ;;
esac
[ $# -gt 0 ] || usage

re='^(.*[^[:space:]]) \[class: ([^]]*)\]$'
rc=0
for concern in "$@"; do
  body="$concern"; tag=""; good=0
  if [[ "$concern" =~ $re ]]; then body="${BASH_REMATCH[1]}"; tag="${BASH_REMATCH[2]}"; fi
  for c in $CLASSES; do [ "$tag" = "$c" ] && good=1; done
  if [ "$untag" -eq 1 ]; then
    if [ "$good" -eq 1 ]; then printf '%s\n' "$concern"; else printf '%s [class: untagged]\n' "$body"; fi
  elif [ "$good" -eq 0 ]; then
    printf 'bad-class %s: %s\n' "${tag:-missing}" "$concern"; rc=1
  fi
done
exit "$rc"
