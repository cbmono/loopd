#!/usr/bin/env bash
#
# dispatch-skill-pass.test.sh — /loopd:dispatch runs dispatch-pass.sh as its one call per cron or interval
# /loop fire, keeps the tick-wanted, deadline and Needs-you handling, acts on the pass's stage lines, states
# the spawn bound and the long Bash timeout, and keeps `once` and `dry-run` on the launcher steps; the
# tick's step 0.9 calls the same tick-idle.sh. Reasoning: dispatcher-in-code/task-001 (D1, D4, D5, D9).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SKILL="$REPO/plugin/skills/dispatch/SKILL.md"
PM="$REPO/plugin/agents/project-manager.md"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" "$1" && echo yes || echo no; }

ok "the cron form calls the pass"                 "$(has "$SKILL" 'scripts/dispatch-pass.sh --gap <gap>')" yes
ok "…as ONE call in place of steps 0 and 1"       "$(has "$SKILL" 'steps 0 and 1 are ONE call')" yes
ok "…granted in allowed-tools"                    "$(has "$SKILL" 'Bash(${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh:*)')" yes
ok "…a wanted fire adds --extra"                  "$(has "$SKILL" 'a `wanted` fire adds `--extra`')" yes
ok "…prints its output"                           "$(has "$SKILL" 'Print its output verbatim')" yes
ok "…with the Bash tool's longest timeout"        "$(has "$SKILL" "Run it with the Bash tool's longest timeout")" yes
ok "…acts on the last stage line"                 "$(has "$SKILL" 'act on its LAST')" yes
for row in 'stage: reap rc=0' 'stage: reap rc=1' 'stage: reap rc=2' 'stage: acquire rc=1' 'stage: acquire rc=2' \
           'stage: idle rc=0' 'stage: idle rc=2' 'stage: spawn rc=0' 'stage: spawn rc=1'; do
  ok "…an action row for \`$row\`" "$(grep -c "^| \`$row" "$SKILL" | tr -d ' ')" 1
done
ok "reap 1 arms the extra fire"                   "$(has "$SKILL" 'a `tick-wanted` line arms the extra fire')" yes
ok "acquire 2 goes to the human"                  "$(has "$SKILL" "step 1's 2 and 3: to the human")" yes
ok "spawn 1 already released"                     "$(has "$SKILL" '1 already released the lock')" yes
ok "the deadline push is kept"                    "$(has "$SKILL" 'one `PushNotification` per `deadline` line included')" yes
ok "…and step 0's deadline rule itself"           "$(has "$SKILL" 'send one `PushNotification` per `deadline` line')" yes
ok "tick-wanted and Needs-you are kept"           "$(has "$SKILL" '`tick-wanted` and `Needs you:` lines arrive in that output unchanged')" yes
ok "the spawn bound is stated"                    "$(has "$SKILL" 'at most one tick per cron fire, plus at most the')" yes
ok "…with the 24 extra fires a day"               "$(has "$SKILL" "reaper's 24 extra fires a UTC day")" yes
ok "…one pass at a time per clone"                "$(has "$SKILL" 'one pass at a time per clone')" yes
ok "…and stop stays the explicit stop"            "$(has "$SKILL" '`/loopd:dispatch stop` remains the explicit stop')" yes
ok "once and dry-run keep the launcher steps"     "$(has "$SKILL" 'and a dynamic `/loop` keep steps 0 and 1 as written below')" yes
ok "…whose mint, acquire and spawn stay"          "$(has "$SKILL" '`tick-spawn.sh --tick <id> --gap <gap> --dry-run`')" yes
ok "step 0 calls tick-begin.sh with the brief's id" "$(has "$PM" 'scripts/tick-begin.sh --tick-id <the tick id from your brief>')" yes
ok "…which calls the one idle script"            "$(has "$REPO/plugin/scripts/tick-begin.sh" 'tick-idle.sh" --instance "$inst" ${id:+--tick-id "$id"}')" yes
ok "…and no longer appends the idle line by hand" "$(has "$PM" 'tick-delta.sh record --idle --tick-id <the tick id')" no

echo
echo "dispatch-skill-pass.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
