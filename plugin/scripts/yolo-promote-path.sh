#!/usr/bin/env bash
# yolo-promote-path.sh — where is the yolo companion's yolo-promote.sh, in the spelling the tick types?
#   yolo-promote-path.sh [--bundle DIR] [--rule]
# Prints two lines, both `pwd -P` (no symlink, so the operator's allow rule can match them): the
# script resolve-autonomy.sh's companion ships, then core's own plugin root for its `--core`.
# --rule prints instead the one allow rule for it, `Bash(<script> --core <root> *)`, which init writes on --yolo-grant.
# Exit 0 printed · 1 none: no companion, a bundle-root AUTONOMY.md, or no script beside it · 2 usage
# · 3 --rule only: the path holds whitespace or a rule metacharacter, so no rule can name it.
# Read by the tick (step 2), deny-destructive.sh and /loopd:init. Reasoning: AUTONOMY.md → "Promotion under `yolo`".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
bundle="."; rule=0
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) [ $# -ge 2 ] || { echo "usage: yolo-promote-path.sh [--bundle DIR] [--rule]" >&2; exit 2; }; bundle="$2"; shift 2 ;;
    --rule) rule=1; shift ;;
    *) echo "usage: yolo-promote-path.sh [--bundle DIR] [--rule]" >&2; exit 2 ;;
  esac
done
a="$(bash "$HERE/resolve-autonomy.sh" --bundle "$bundle" 2>/dev/null)" || exit 1
case "$a" in */companion/AUTONOMY.md) ;; *) exit 1 ;; esac
[ ! -f "$bundle/AUTONOMY.md" ] || exit 1
dir="$(cd "${a%/companion/AUTONOMY.md}/scripts" 2>/dev/null && pwd -P)" || exit 1
[ -f "$dir/yolo-promote.sh" ] || exit 1
core="$(cd "$HERE/.." && pwd -P)" || exit 1
if [ "$rule" = 1 ]; then
  case "$dir$core" in *[[:space:]]*|*[]\'\"\`\$\\*?[\(\)\<\>\|\&\;\!\#{}]*) exit 3 ;; esac
  printf 'Bash(%s --core %s *)\n' "$dir/yolo-promote.sh" "$core"; exit 0
fi
printf '%s\n%s\n' "$dir/yolo-promote.sh" "$core"
