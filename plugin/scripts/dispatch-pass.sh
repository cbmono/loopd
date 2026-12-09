#!/usr/bin/env bash
# dispatch-pass.sh — one /loopd:dispatch fire under the cron or an interval /loop: tick-reap.sh --quiet, then
# tick-lock.sh mint and acquire --as loop, then tick-delta.sh check. Check exit 0 runs tick-idle.sh and releases
# the lock, so no claude session starts; any other exit, a missing script or tick-idle.sh exit 1 spawns the tick.
# A trap releases the lock on every exit between the acquire and the spawn. --extra goes to the reaper, and a
# fire whose reap then prints no `tick-wanted … · cron` line (a `capped` one included) ends after the reap.
#   dispatch-pass.sh [--gap <gap>] [--extra] [--instance DIR]
# Prints the reaper's lines and `stage: <reap|acquire|check|idle|spawn> rc=<n>` lines; the LAST one is the
# outcome, and the exit is its rc. A spawn first appends `check: rc=<n> · <check's first line>` to the lock.
# A `reaped: … · bound` reap (closeLingerMinutes) runs `tick-end.sh record` after the acquire, so check can read IDLE.
# Reasoning: dispatcher-in-code/task-001 (D1, D4-D6), loopd-orchestration-cost-and-consistency/task-004.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3

inst="."; gap="10m"; extra=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--gap) [ $# -ge 2 ] || { echo "dispatch-pass: $1 needs a value" >&2; exit 3; } ;;
  esac
  case "$1" in
    --instance) inst="$2"; shift 2 ;;
    --gap) gap="$2"; shift 2 ;;
    --extra) extra=--extra; shift ;;
    *) echo "Usage: $(basename "$0") [--gap <gap>] [--extra] [--instance DIR]" >&2; exit 3 ;;
  esac
done
case "$gap" in ''|*[!A-Za-z0-9\ ]*) echo "dispatch-pass: --gap must be plain text like 10m" >&2; exit 3 ;; esac
[ -d "$inst" ] || { echo "dispatch-pass: no such instance directory: $inst" >&2; exit 3; }

say() { [ -z "$1" ] || printf '%s\n' "$1"; }
end() { echo "stage: $1 rc=$2"; exit "$2"; }
held=0
release() { [ "$held" = 1 ] || return 0; held=0; bash "$HERE/tick-lock.sh" release --instance "$inst" >/dev/null 2>&1; }
trap release EXIT
trap 'release; exit 143' TERM
trap 'release; exit 130' INT

out="$(bash "$HERE/tick-reap.sh" --instance "$inst" --quiet ${extra:+"$extra"} 2>&1)"; rc=$?; reaped="$out"
say "$out"
[ "$rc" -eq 0 ] || end reap "$rc"
[ -z "$extra" ] || grep -q '^tick-wanted .* · cron ' <<<"$out" || end reap 0

id="$(bash "$HERE/tick-lock.sh" mint 2>&1)" || { say "$id"; end acquire 3; }
out="$(bash "$HERE/tick-lock.sh" acquire --instance "$inst" --as loop --agent project-manager --claimant "$id" 2>&1)"; rc=$?
say "$out"
[ "$rc" -eq 0 ] || end acquire "$rc"
held=1
grep -q '^reaped: .* · bound' <<<"$reaped" && [ -f "$HERE/tick-end.sh" ] && say "$(bash "$HERE/tick-end.sh" record --instance "$inst" 2>&1)"

if [ -f "$HERE/tick-delta.sh" ]; then
  out="$(bash "$HERE/tick-delta.sh" check --instance "$inst" --gap "$gap" 2>&1)"; rc=$?
else out=""; rc=127; fi
echo "stage: check rc=$rc"
first="$(head -n1 <<<"$out")"; why="rc=$rc${first:+ · $first}"
if [ "$rc" -eq 0 ]; then
  say "$out"
  out="$(bash "$HERE/tick-idle.sh" --instance "$inst" --tick-id "$id" 2>&1)"; rc=$?
  say "$out"
  [ "$rc" -eq 1 ] || { release; end idle "$rc"; }
  echo "stage: idle rc=1"
  owed="$(grep -m1 '^full tick owed:' <<<"$out")"; why="$why${owed:+ · $owed}"
fi
printf 'check: %s\n' "$why" >> "$inst/$AB_LOCK" 2>/dev/null

held=0
out="$(bash "$HERE/tick-spawn.sh" --instance "$inst" --tick "$id" --gap "$gap" 2>&1)"; rc=$?
say "$out"
[ "$rc" -ne 3 ] || { held=1; release; }
end spawn "$rc"
