#!/usr/bin/env bash
# yolo-promote-path.sh — where is the yolo companion's yolo-promote.sh, in the spelling the tick types?
#   yolo-promote-path.sh [--bundle DIR]
# Prints two lines, both `pwd -P` (no symlink, so the operator's allow rule can match them): the
# script resolve-autonomy.sh's companion ships, then core's own plugin root for its `--core`.
# Exit 0 printed · 1 none: no companion, a bundle-root AUTONOMY.md, or no script beside it · 2 usage.
# Read by the tick (step 2), deny-destructive.sh and /loopd:init. Reasoning: AUTONOMY.md → "Promotion under `yolo`".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
bundle="."
case "${1:-}" in
  --bundle) [ $# -eq 2 ] || { echo "usage: yolo-promote-path.sh [--bundle DIR]" >&2; exit 2; }; bundle="$2" ;;
  "") ;;
  *) echo "usage: yolo-promote-path.sh [--bundle DIR]" >&2; exit 2 ;;
esac
a="$(bash "$HERE/resolve-autonomy.sh" --bundle "$bundle" 2>/dev/null)" || exit 1
case "$a" in */companion/AUTONOMY.md) ;; *) exit 1 ;; esac
[ ! -f "$bundle/AUTONOMY.md" ] || exit 1
dir="$(cd "${a%/companion/AUTONOMY.md}/scripts" 2>/dev/null && pwd -P)" || exit 1
[ -f "$dir/yolo-promote.sh" ] || exit 1
core="$(cd "$HERE/.." && pwd -P)" || exit 1
printf '%s\n%s\n' "$dir/yolo-promote.sh" "$core"
