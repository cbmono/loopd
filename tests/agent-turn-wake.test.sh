#!/usr/bin/env bash
#
# agent-turn-wake.test.sh — plugin/hooks/agent-turn-wake.sh, the Stop hook that writes `.tick-wanted`
# `--by agent-turn`, and what the loop does with that marker: registered on Stop; writes only on a Stop
# turn of the session an in-progress task records; at 24 counted extra fires the reaper prints `capped`
# and dispatch-pass.sh --extra ends after the reap; with no tick live the signal pass (--extra) spawns at
# once and an undelivered signal's next cron pass spawns. Real hook, tick-wanted.sh, tick-reap.sh,
# tick-lock.sh and dispatch-pass.sh; tick-delta.sh and tick-spawn.sh are stubs. Reasoning:
# dispatcher-in-code/task-002 (D11-D13).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/agentturnwake.XXXXXX")" || { echo "agent-turn-wake.test: mktemp failed" >&2; exit 2; }
TMP="$(cd -P "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

PL="$TMP/plugin"; mkdir -p "$PL" "$TMP/bin"
cp -R "$REPO/plugin/hooks" "$REPO/plugin/scripts" "$PL/"
HOOK="$PL/hooks/agent-turn-wake.sh"
printf '#!/usr/bin/env bash\necho "tick-delta $*" >> "$TMP/calls"; exit "${CHECK_RC:-1}"\n' > "$PL/scripts/tick-delta.sh"
printf '#!/usr/bin/env bash\necho "tick-spawn $*" >> "$TMP/calls"; echo "spawned: stub"\n' > "$PL/scripts/tick-spawn.sh"
printf '#!/usr/bin/env bash\necho called >> "$TMP/claude"; exit 1\n' > "$TMP/bin/claude"
chmod +x "$PL/scripts/tick-delta.sh" "$PL/scripts/tick-spawn.sh" "$TMP/bin/claude"
export TMP PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cfg"
unset CLAUDE_PLUGIN_ROOT

SID=aaaaaaaa-1111-2222-3333-444444444444
n=0
fresh() { # <status of the task recording SID> -> B, a bundle; W, a marked worktree of a linked repo
  n=$((n+1)); B="$TMP/b$n"; R="$TMP/r$n"; W="$TMP/w$n"
  mkdir -p "$B/projects/p/tasks" "$B/.loopd" "$R/.git/worktrees/w" "$W"
  printf '{ "org": "acme" }\n' > "$B/instance.config.json"
  printf -- '---\ntitle: "one"\nstatus: %s\nsession: %s\n---\n' "$1" "$SID" > "$B/projects/p/tasks/task-001.md"
  printf -- '---\ntitle: "two"\nstatus: in-progress\nsession: bbbbbbbb-0000\n---\n' > "$B/projects/p/tasks/task-002.md"
  printf '%s\n' "$B" > "$R/.git/loopd-bundle"
  printf 'gitdir: %s\n' "$R/.git/worktrees/w" > "$W/.git"; printf '../..\n' > "$R/.git/worktrees/w/commondir"
  M="$B/.loopd/.tick-cost/.tick-wanted"; : > "$TMP/calls"
}
stop() { # <project dir> [<event>] [<session>]
  out="$(jq -nc --arg e "${2:-Stop}" --arg s "${3:-$SID}" '{session_id: $s, hook_event_name: $e, stop_hook_active: false}' \
    | CLAUDE_PROJECT_DIR="$1" bash "$HOOK" 2>&1)"; rc=$?
}
marker() { [ -e "$M" ] && cut -d' ' -f3 "$M" || echo none; }
pass_() { OUT="$(bash "$PL/scripts/dispatch-pass.sh" --instance "$B" --gap 10m "$@" 2>&1)"; RC=$?; }
last_stage() { grep '^stage: ' <<<"$OUT" | tail -n1; }
spawns() { grep -c '^tick-spawn ' "$TMP/calls" | tr -d ' '; }

echo "== wiring"
reg="$(jq '[.hooks.Stop[].hooks[] | select(.command | endswith("/hooks/agent-turn-wake.sh\""))] | length' "$REPO/plugin/hooks/hooks.json")"
ok "hooks.json registers it on Stop" "$reg" 1
ok "it is executable" "$([ -x "$REPO/plugin/hooks/agent-turn-wake.sh" ] && echo yes || echo no)" yes

echo "== writes only for the recorded session's Stop"
fresh in-progress; stop "$W"
ok "a Stop of the in-progress task's session: marker by agent-turn, silent" "$rc|$out|$(marker)" "0||agent-turn"
fresh in-progress; stop "$W" StopFailure
ok "an aborted turn (StopFailure): nothing written, silent" "$rc|$out|$(marker)" "0||none"
fresh in-progress; stop "$W" Stop cccccccc-1111-2222-3333-444444444444
ok "an unrecorded session: nothing written" "$rc|$out|$(marker)" "0||none"
fresh in-review; stop "$W"
ok "a session recorded on an in-review task: nothing written" "$(marker)" none
fresh in-progress; rm "$R/.git/loopd-bundle"; stop "$W"
ok "a worktree with no .git/loopd-bundle: nothing written, silent" "$rc|$out|$(marker)" "0||none"
fresh in-progress; stop "$B"
ok "at the bundle root: nothing written" "$(marker)" none

echo "== the cap"
fresh in-progress; mkdir -p "$B/.loopd/.tick-cost"; D="$(date -u +%Y%m%d)"; DD="$(date -u +%Y-%m-%d)"
printf 'tick-%sT000000Z-a001\t0\t0\t0\t%sT00:00:00Z\t24\tidle\n' "$D" "$DD" > "$B/.loopd/.tick-cost/ticks.tsv"
stop "$W"; pass_ --extra
ok "24 counted fires today + an agent-turn marker: the reaper prints capped" \
  "$(grep -c '^tick-wanted [0-9]*m · capped 2[45]/24 today$' <<<"$OUT" | tr -d ' ')" 1
ok "…and the --extra pass arms nothing: ends after the reap, no lock, no spawn" \
  "$RC|$(last_stage)|$([ -e "$B/.loopd/.tick-lock" ] && echo locked || echo free)|$(spawns)" "0|stage: reap rc=0|free|0"

echo "== no tick live: the wake spawns"
fresh in-progress; stop "$W"; t0="$(date +%s)"; pass_ --extra; dt=$(( $(date +%s) - t0 ))
ok "signal delivered: the --extra pass spawns one tick" "$(spawns)|$(last_stage)" "1|stage: spawn rc=0"
ok "…within 2 min of the marker" "$([ "$dt" -le 120 ] && echo yes || echo "no (${dt}s)")" yes
fresh in-progress; pass_ --extra
ok "…control: no marker, the --extra pass spawns nothing" "$(spawns)|$(last_stage)" "0|stage: reap rc=0"
fresh in-progress; stop "$W"; pass_
ok "signal not delivered: the next cron pass spawns one tick" "$(spawns)|$(last_stage)" "1|stage: spawn rc=0"
ok "…its reap reported the marker" "$(grep -c '^tick-wanted .* · cron ' <<<"$OUT" | tr -d ' ')" 1
ok "no claude process started by any of it" "$([ -e "$TMP/claude" ] && echo called || echo none)" none

echo
echo "agent-turn-wake.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
