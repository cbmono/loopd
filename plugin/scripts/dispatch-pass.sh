#!/usr/bin/env bash
# dispatch-pass.sh — one /loopd:dispatch fire under the cron or an interval /loop: tick-reap.sh --quiet, then
# tick-lock.sh mint and acquire --as loop, then tick-delta.sh check. Check exit 0 runs tick-idle.sh and releases
# the lock, so no claude session starts; any other exit, a missing script or tick-idle.sh exit 1 spawns the tick.
# A trap releases the lock on every exit between the acquire and the spawn. --extra goes to the reaper, and a
# fire whose reap then prints no `tick-wanted … · cron` line (a `capped` one included) ends after the reap.
#   dispatch-pass.sh [--gap <gap>] [--extra] [--brief] [--mark started|stopped] [--instance DIR]
# Prints the reaper's lines and `stage: <reap|acquire|check|idle|spawn> rc=<n>` lines; the LAST one is the outcome, the exit
# its rc. --brief: tick-reap.sh --brief's stdout, its stderr `deadline` lines and a `tick-wanted … · cron` line only at reap rc=1,
# `spawned:`/`resolve-model:`/`… by name.` lines, then the stage line, exit 0; nothing when that is only reap rc=0|1,
# acquire rc=1 or idle rc=0; a failing stage prints it all and exits its rc. Every end writes `<ts> stage: …` and the lines
# to AB_TICK_COST/last-pass, and `gap= last= stage= rc= lock=free|held[@<ISO>]|blocked` to AB_TICK_COST/dispatch-state, the pane's
# footer (D407, D419); --mark writes only that line, as stage=started or stage=stopped with the lock re-read by tick-lock.sh status
# (stopped keeps the record's gap and last), and exits 0. Idle: tick-idle.sh --pass.
# A spawn first appends `check: rc=<n> · <check's first line>` to the lock.
# A `reaped: … · bound` reap (closeLingerMinutes) runs `tick-end.sh record` after the acquire, so check can read IDLE.
# Reasoning: dispatcher-in-code/task-001 (D1, D4-D6), loopd-orchestration-cost-and-consistency/task-004, loopd-core/task-061.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3
. "$HERE/lib/tick-cost.sh" || exit 3

inst="."; gap="10m"; extra=""; brief=""; ef=""; mark=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--gap|--mark) [ $# -ge 2 ] || { echo "dispatch-pass: $1 needs a value" >&2; exit 3; } ;;
  esac
  case "$1" in
    --instance) inst="$2"; shift 2 ;;
    --gap) gap="$2"; shift 2 ;;
    --extra) extra=--extra; shift ;;
    --brief) brief=--brief; shift ;;
    --mark) mark="$2"; shift 2 ;;
    *) echo "Usage: $(basename "$0") [--gap <gap>] [--extra] [--brief] [--mark started|stopped] [--instance DIR]" >&2; exit 3 ;;
  esac
done
case "$gap" in ''|*[!A-Za-z0-9\ ]*) echo "dispatch-pass: --gap must be plain text like 10m" >&2; exit 3 ;; esac
[ -d "$inst" ] || { echo "dispatch-pass: no such instance directory: $inst" >&2; exit 3; }
case "$mark" in ''|started|stopped) ;; *) echo "dispatch-pass: --mark takes started or stopped" >&2; exit 3 ;; esac

lock_held() {
  local ts; ts="$(sed -n 's/^timestamp:[[:space:]]*//p' "$inst/$AB_LOCK" 2>/dev/null | head -n1)"
  case "$ts" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) echo "held@$ts" ;; *) echo held ;; esac
}
record() {
  local f="$inst/$AB_TICK_COST/dispatch-state" now last lock=free g="$gap" prev
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; last="$now"
  case "$1 $2" in
    "reap 1"|"acquire 1"|"spawn 0") lock="$(lock_held)" ;;
    "reap 4"|"acquire 2") lock=blocked ;;
    "started 0"|"stopped 0") bash "$HERE/tick-lock.sh" status --instance "$inst" >/dev/null 2>&1
      case $? in 0|5) ;; 1) lock="$(lock_held)" ;; *) lock=blocked ;; esac ;;
  esac
  if [ "$1" = stopped ] && prev="$(head -n1 "$f" 2>/dev/null)" && [ -n "$prev" ]; then
    g="$(sed -n 's/^gap=\([^ ]*\) .*/\1/p' <<<"$prev")"; g="${g:-$gap}"
    last="$(sed -n 's/.* last=\([^ ]*\) .*/\1/p' <<<"$prev")"; last="${last:-$now}"
  fi
  tick_cost_dir "$inst" || return 1
  printf 'gap=%s last=%s stage=%s rc=%s lock=%s\n' "$g" "$last" "$1" "$2" "$lock" > "$f"
}
[ -z "$mark" ] || { record "$mark" 0 2>/dev/null || { echo "dispatch-pass: cannot write $AB_TICK_COST/dispatch-state" >&2; exit 3; }; exit 0; }

keep=""; log=""
say() { [ -n "$1" ] || return 0; log+="$1"$'\n'; [ -n "$brief" ] || printf '%s\n' "$1"; }
end() {
  local s="$1 rc=$2" out
  { tick_cost_dir "$inst" && printf '%s stage: %s\n%s' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$s" "$keep$log" \
      > "$inst/$AB_TICK_COST/last-pass"; record "$1" "$2"; } 2>/dev/null
  [ -n "$brief" ] || { echo "stage: $s"; exit "$2"; }
  case "$s" in
    "reap rc=0"|"reap rc=1"|"acquire rc=1"|"idle rc=0"|"spawn rc=0") ;;
    *) printf '%s' "$keep$log"; echo "stage: $s"; exit "$2" ;;
  esac
  out="$(printf '%s' "$keep" | awk -v s="$s" '/^tick-wanted / { if (s == "reap rc=1" && / · cron /) print; next } { print }'
    printf '%s' "$log" | grep -E '^(spawned:|resolve-model:)|by name\.$')"
  [ -n "$out" ] || [ "$s" = "spawn rc=0" ] || exit 0
  [ -z "$out" ] || printf '%s\n' "$out"
  echo "stage: $s"; exit 0
}
held=0
release() { [ "$held" = 1 ] || return 0; held=0; bash "$HERE/tick-lock.sh" release --instance "$inst" >/dev/null 2>&1; }
trap 'release; [ -z "$ef" ] || rm -f "$ef"' EXIT
trap 'release; printf "%s" "$keep$log"; exit 143' TERM
trap 'release; printf "%s" "$keep$log"; exit 130' INT

if [ -n "$brief" ]; then
  ef="$(mktemp "${TMPDIR:-/tmp}/dispatch-pass.XXXXXX")" || { say "dispatch-pass: mktemp failed"; end reap 2; }
  keep="$(bash "$HERE/tick-reap.sh" --instance "$inst" --quiet --brief ${extra:+"$extra"} 2>"$ef")"; rc=$?
  out="$(cat "$ef")"; rm -f "$ef"; ef=""; [ -z "$keep" ] || keep+=$'\n'
  al="$(grep -E '^(deadline|tick-wanted) ' <<<"$out")"; [ -z "$al" ] || keep+="$al"$'\n'
  say "$(grep -vE '^(deadline|tick-wanted) ' <<<"$out")"; out="$keep$out"
else
  out="$(bash "$HERE/tick-reap.sh" --instance "$inst" --quiet ${extra:+"$extra"} 2>&1)"; rc=$?
  say "$out"
fi
reaped="$out"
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
say "stage: check rc=$rc"
first="$(head -n1 <<<"$out")"; why="rc=$rc${first:+ · $first}"
if [ "$rc" -eq 0 ]; then
  say "$out"
  out="$(bash "$HERE/tick-idle.sh" --instance "$inst" --tick-id "$id" --pass 2>&1)"; rc=$?
  say "$out"
  [ "$rc" -eq 1 ] || { release; end idle "$rc"; }
  say "stage: idle rc=1"
  owed="$(grep -m1 '^full tick owed:' <<<"$out")"; why="$why${owed:+ · $owed}"
fi
printf 'check: %s\n' "$why" >> "$inst/$AB_LOCK" 2>/dev/null

held=0
out="$(bash "$HERE/tick-spawn.sh" --instance "$inst" --tick "$id" --gap "$gap" 2>&1)"; rc=$?
say "$out"
[ "$rc" -ne 3 ] || { held=1; release; }
end spawn "$rc"
