# rerender-awaiting.sh — sourced: rerender_awaiting <doc>... rebuilds AWAITING.md out of tick (build-awaiting.sh
# --carry, each doc --touched) unless any tick lock exists, then rewrites SNAPSHOT.json. The instance is derived from
# the first doc's path. Never fails its caller: a failed render is one stderr line. Reasoning: needs-you-prom-verb/task-002.
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]}")/tick-running.sh"
rerender_awaiting() {
  local s d inst rc a=()
  s="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 0
  case "$(basename "$1")|$(basename "$d")" in
    project.md\|*) inst="$(dirname "$(dirname "$d")")" ;;
    *\|tasks) inst="$(dirname "$(dirname "$(dirname "$d")")")" ;;
    *) return 0 ;;
  esac
  [ -f "$inst/instance.config.json" ] || return 0
  for d in "$@"; do a+=(--touched "$d"); done
  if tick_running "$inst"; then
    rc=0; bash "$s/build-awaiting.sh" --instance "$inst" --carry "${a[@]}" >/dev/null 2>&1 || rc=$?
    [ "$rc" = 0 ] || echo "awaiting: AWAITING.md not rebuilt (build-awaiting.sh exit $rc); the next tick renders it" >&2
  fi
  ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null ) || true
}
