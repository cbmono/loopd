#!/usr/bin/env bash
#
# refresh-merged.sh — drop a merged PR's merge row from AWAITING.md between ticks, through
# lib/rerender-awaiting.sh's instance-only render, whose GitHub read runs at most once per 5
# minutes per clone and never with AWAITING_GH_READ=off or `awaiting: false`.
# Usage: refresh-merged.sh <root> [--force <at>]. Started detached by refresh-state.sh; a busy render lock skips.
# --force serves the pane Refresh pressed at <at>: a forced render, `<at>` in $AB_MERGED_READ/served once a newer
# AWAITING.json exists, else `<at> <reason>` in failed (`tick`: the tick lock refused it); busy leaves the request.
# Prints nothing, exits 0. Reasoning: session-friction/task-008, loopd-core/task-067.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 0
. "$here/bundle-paths.sh" 2>/dev/null && . "$here/lib/rerender-awaiting.sh" 2>/dev/null || exit 0

root="$(ab_board_root "${1:-}")" || exit 0
if [ "${2:-}" = --force ]; then
  at="${3:-}"; dir="$root/$AB_MERGED_READ"
  [[ "$at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || exit 0
  mkdir -p "$dir" 2>/dev/null && [ ! -L "$dir" ] || exit 0
  [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore" 2>/dev/null
  [ "$(cat "$dir/served" 2>/dev/null)" != "$at" ] && [ "$(cut -d' ' -f1 "$dir/failed" 2>/dev/null)" != "$at" ] || exit 0
  failed() { printf '%s %s\n' "$at" "$1" > "$dir/failed" 2>/dev/null; exit 0; }
  ab_awaiting_on "$root" && [ -f "$root/$AB_AWAITING" ] || failed "the queue is off"
  : > "$dir/press" 2>/dev/null || exit 0
  RR_LOCK_WAIT=0 rerender_awaiting_instance "$root" --force 2>/dev/null; rc=$?
  case $rc in
    0) [ -n "$(find "$root/${AB_AWAITING%.md}.json" -newer "$dir/press" 2>/dev/null)" ] || failed "no AWAITING.json written"
       printf '%s\n' "$at" > "$dir/served" 2>/dev/null ;;
    1) failed tick ;;
    2) ;;
    *) failed "${RR_REASON:-exit $rc}" ;;
  esac
  exit 0
fi
[ "${AWAITING_GH_READ:-on}" != off ] || exit 0
ab_awaiting_on "$root" || exit 0
rr_gh_due "$root" || exit 0
RR_LOCK_WAIT=0 rerender_awaiting_instance "$root" 2>/dev/null
exit 0
