#!/usr/bin/env bash
#
# refresh-merged.sh — drop a merged PR's merge row from AWAITING.md between ticks, through
# lib/rerender-awaiting.sh's instance-only render, whose GitHub read runs at most once per 5
# minutes per clone and never with AWAITING_GH_READ=off or `awaiting: false`.
# Usage: refresh-merged.sh <root>. Started detached by refresh-state.sh. One run per root
# ($AB_MERGED_READ/lock, a dead run's taken over after 2 min). Prints nothing, exits 0.
# Reasoning: session-friction/task-008.
set -uo pipefail
unset CDPATH
[ "${AWAITING_GH_READ:-on}" != off ] || exit 0
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 0
. "$here/bundle-paths.sh" 2>/dev/null && . "$here/lib/rerender-awaiting.sh" 2>/dev/null || exit 0

root="$(ab_board_root "${1:-}")" || exit 0
ab_awaiting_on "$root" || exit 0
rr_gh_due "$root" || exit 0
dir="$root/$AB_MERGED_READ"; lock="$dir/lock"
mkdir -p "$dir" 2>/dev/null && [ ! -L "$dir" ] || exit 0
[ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore" 2>/dev/null
if ! mkdir "$lock" 2>/dev/null; then
  [ -n "$(find "$lock" -maxdepth 0 -mmin +2 2>/dev/null)" ] || exit 0
  rm -rf "$lock" 2>/dev/null; mkdir "$lock" 2>/dev/null || exit 0
fi
trap 'rmdir "$lock" 2>/dev/null' EXIT
rerender_awaiting_instance "$root" 2>/dev/null
exit 0
