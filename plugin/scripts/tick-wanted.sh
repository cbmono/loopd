#!/usr/bin/env bash
# tick-wanted.sh — write the per-clone `.tick-wanted` marker tick-reap.sh reports, so the loop
# session can fire its next tick sooner. Never spawns anything: the launcher's fire is the one spawn.
#   tick-wanted.sh touch  [--instance DIR] [--by <writer>]   (answer.sh; hooks/agent-turn-wake.sh --by agent-turn)
#   tick-wanted.sh merged [--instance DIR] <task-doc>...      (step 5, per task it moved to `done`)
# `merged` touches only when a `ready` task dispatchable-ready.sh --stacked lists names one of the
# tasks in its depends_on (a bundle path, with or without its leading slash, or a bare id: the same
# project's `<id>.md`, else its one file named `<id>-…`), resolved by dep-resolve.sh.
# `merged` first runs sync-clone.sh over the same tasks, which fast-forwards each merged repo's
# clone and prints one `clone …` line per repo; it never changes the exit code below.
# The marker is one line, `<ISO UTC> <epoch> <writer>`, in AB_TICK_COST; last writer wins (D8).
# Exit 0 touched · 1 nothing to touch (no bundle, or no ready task unblocked) · 2 cannot · 3 usage.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3

usage() { echo "Usage: $(basename "$0") touch [--instance DIR] [--by WRITER] | merged [--instance DIR] <task-doc>..." >&2; exit 3; }
[ $# -ge 1 ] || usage
cmd="$1"; shift
inst="."; by=""; docs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --by) [ $# -ge 2 ] || usage; by="$2"; shift 2 ;;
    -*) usage ;;
    *) docs+=("$1"); shift ;;
  esac
done
root="$(cd "$inst" 2>/dev/null && pwd -P)" || exit 1
[ -f "$root/instance.config.json" ] || exit 1

mark() {
  local d="$root/$AB_TICK_COST"
  { mkdir -p "$d" && { [ -e "$d/.gitignore" ] || printf '*\n' > "$d/.gitignore"; } \
    && printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ %s')" "${1:-${by:-unknown}}" > "$d/.tick-wanted.$$" \
    && mv -f "$d/.tick-wanted.$$" "$d/.tick-wanted"; } 2>/dev/null || { rm -f "$d/.tick-wanted.$$" 2>/dev/null; exit 2; }
  echo "tick-wanted: ${1:-${by:-unknown}}"
  exit 0
}

case "$cmd" in
  touch) [ ${#docs[@]} -eq 0 ] || usage; mark ;;
  merged) [ ${#docs[@]} -gt 0 ] || usage ;;
  *) usage ;;
esac

merged=(); tasks=()
for d in "${docs[@]}"; do
  a="$(cd "$(dirname "$d")" 2>/dev/null && pwd -P)/$(basename "$d")" || continue
  [ "${a#"$root"/projects/}" != "$a" ] && { merged+=("/${a#"$root"/}"); tasks+=("$a"); }
done
[ ${#merged[@]} -gt 0 ] || exit 1
bash "$HERE/sync-clone.sh" --instance "$root" "${tasks[@]}" || true
ready="$(bash "$HERE/dispatchable-ready.sh" --instance "$root" --stacked)" || exit 2
while IFS= read -r t; do
  t="${t%% *}"; [ -n "$t" ] || continue
  deps="$(bash "$HERE/fold-answers.sh" --list "$root$t" depends_on 2>/dev/null)" || continue
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    dep="$(bash "$HERE/dep-resolve.sh" "$root$t" "$dep")" || continue
    for m in "${merged[@]}"; do [ "$dep" = "$m" ] && mark "merge"; done
  done <<<"$deps"
done <<<"$ready"
exit 1
