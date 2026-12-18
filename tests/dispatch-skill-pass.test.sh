#!/usr/bin/env bash
#
# dispatch-skill-pass.test.sh — the cron fires /loopd:dispatch-pass, which runs dispatch-pass.sh as its
# one call per fire (an interval /loop of /loopd:dispatch runs the same call), keeps the tick-wanted,
# deadline and Needs-you handling, acts on the pass's stage lines, states the spawn bound and the long
# Bash timeout, and keeps `once` and `dry-run` on the launcher steps; the tick's step 0.9 calls the same
# tick-idle.sh; the launcher marks the loop started and stopped through the pass (loopd-core/task-080).
# Reasoning: dispatcher-in-code/task-001 (D1, D4, D5, D9); the mini-prompt: task-005 Q1.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SKILL="$REPO/plugin/skills/dispatch/SKILL.md"
PASS="$REPO/plugin/skills/dispatch-pass/SKILL.md"
PM="$REPO/plugin/agents/project-manager.md"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" "$1" && echo yes || echo no; }

ok "the cron fires the mini-prompt skill"          "$(has "$SKILL" '`prompt` = `/loopd:dispatch-pass <gap>`')" yes
ok "…which calls the pass"                        "$(has "$PASS" 'scripts/dispatch-pass.sh --gap <gap>')" yes
ok "…granted in its allowed-tools"                "$(has "$PASS" 'allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh:*)')" yes
ok "…and in the launcher's, for an interval /loop" "$(has "$SKILL" 'Bash(${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh:*)')" yes
ok "…the launcher runs it as ONE call there"      "$(has "$SKILL" 'steps 0 and 1 are ONE call')" yes
ok "…under the cron too: first bare pass, old job" "$(has "$SKILL" 'Under the cron (the bare pass that made it, or an older `/loopd:dispatch <gap>` job)')" yes
ok "…a wanted fire adds --extra"                  "$(has "$PASS" 'drop that and add `--extra`')" yes
ok "…relays by prefix, never verbatim"            "$(has "$PASS" 'Relay only its `changed:` line')|$(grep -ci verbatim "$PASS" | tr -d ' ')" "yes|0"
ok "…the stage line only on a failure row"        "$(has "$PASS" 'the `stage:` line and its diagnostics only on a failure')" yes
ok "…run --brief, by the launcher too"            "$(has "$PASS" 'dispatch-pass.sh --gap <gap> --brief')|$(has "$SKILL" 'dispatch-pass.sh --gap <gap> --brief')" "yes|yes"
ok "…steps 0 and 2 reap --brief"                  "$(has "$SKILL" 'scripts/tick-reap.sh --brief')|$(has "$SKILL" 'tick-reap.sh --wait --brief')" "yes|yes"
ok "…and the launcher prints nothing verbatim"    "$(grep -c 'output verbatim\|Print it verbatim' "$SKILL" | tr -d ' ')" 0
ok "…with the Bash tool's longest timeout"        "$(has "$PASS" "with the Bash tool's longest timeout")" yes
ok "…acts on the last stage line"                 "$(has "$PASS" 'act on its LAST')" yes
ok "…and so does the launcher"                    "$(has "$SKILL" 'act on its LAST `stage:` line')" yes
for row in 'stage: reap rc=0' 'stage: reap rc=1' 'stage: reap rc=2' 'stage: acquire rc=1' 'stage: acquire rc=2' \
           'stage: idle rc=0' 'stage: idle rc=2' 'stage: spawn rc=0' 'stage: spawn rc=1'; do
  ok "…an action row for \`$row\`" "$(grep -c "^| \`$row" "$PASS" | tr -d ' ')" 1
done
ok "…and empty output ends the pass with no reply" "$(has "$PASS" '**Empty output ⇒ end the pass and reply with nothing.**')" yes
ok "…and the launcher's once wait stays quiet" "$(has "$SKILL" 'A wait that printed nothing: print nothing.')" yes
ok "reap 1 arms the extra fire"                   "$(has "$PASS" 'a `tick-wanted` line arms the extra fire')" yes
ok "…as a dispatch-pass wanted one-shot"          "$(has "$PASS" '`prompt` = `/loopd:dispatch-pass <gap> wanted`, not recurring')" yes
ok "acquire 2 goes to the human"                  "$(has "$PASS" "to the human, and stop")" yes
ok "spawn 1 already released"                     "$(has "$PASS" '1 already released the lock')" yes
ok "the deadline push is kept"                    "$(has "$PASS" 'send one `PushNotification` per line')" yes
ok "…never with the question text"                "$(has "$PASS" 'never the question text')" yes
ok "…and step 0's deadline rule itself"           "$(has "$SKILL" 'send one `PushNotification` per `deadline` line')" yes
ok "Needs-you lines are kept"                     "$(has "$PASS" '`Needs you:` lines are printed as they came')" yes
ok "the spawn bound is stated"                    "$(has "$SKILL" 'A pass spawns at most one tick per fire')" yes
ok "…with the 24 extra fires a day"               "$(has "$REPO/docs/operations.md" 'most 24 a UTC day per clone')" yes
ok "…one loop per clone"                          "$(has "$REPO/docs/operations.md" '**One loop per clone** still holds')" yes
ok "…and stop stays the explicit stop"            "$(has "$PASS" '`/loopd:dispatch stop` ends it')" yes
ok "the mini-prompt reads nothing else"           "$(has "$PASS" 'Read nothing else')" yes
ok "…and grants no reader"                        "$(sed -n 's/^allowed-tools: //p' "$PASS" | tr ',' '\n' | sed 's/^ *//' | grep -vcxE 'Bash\(\$\{CLAUDE_PLUGIN_ROOT\}/scripts/dispatch-pass\.sh:\*\)|CronCreate|CronList|PushNotification' | tr -d ' ')" 0
ok "…and a human cannot model-invoke it"          "$(has "$PASS" 'disable-model-invocation: true')" yes
ok "once and dry-run keep the launcher steps"     "$(has "$SKILL" '`once` ⇒ a single tick (`--as launcher`)')" yes
ok "…whose mint, acquire and spawn stay"          "$(has "$SKILL" '`tick-spawn.sh --tick <id> --gap <gap> --dry-run`')" yes
ok "step 0 calls tick-begin.sh with the brief's id" "$(has "$PM" 'scripts/tick-begin.sh --tick-id <the tick id from your brief>')" yes
ok "…which calls the one idle script"            "$(has "$REPO/plugin/scripts/tick-begin.sh" 'tick-idle.sh" --instance "$inst" ${id:+--tick-id "$id"}')" yes
ok "…and no longer appends the idle line by hand" "$(has "$PM" 'tick-delta.sh record --idle --tick-id <the tick id')" no

ANS="$REPO/plugin/skills/answer/SKILL.md"
ok "a try: line is never relayed, the main session Reads the answer skill's triage" "$(has "$PASS" '**A `try: <task> Q<n> <id>` line**: never relayed; Read `${CLAUDE_PLUGIN_ROOT}/skills/answer/SKILL.md` →')|$(has "$PASS" '"Try a hand-off" and do it.')" "yes|yes"
ok "…the one read the pass allows besides its own" "$(has "$PASS" "Read nothing else but a \`try:\` line's section (below)")" yes
ok "…a path that resolves, to a section that exists" "$(grep -c '^## Try a hand-off' "$REPO/plugin/skills/answer/SKILL.md" | tr -d ' ')" 1
ok "…and no route through the human-only skill: answer is disable-model-invocation, nothing says invoke it" \
  "$(grep -c '^disable-model-invocation: true$' "$REPO/plugin/skills/answer/SKILL.md" | tr -d ' '):$(grep -hcF '/loopd:answer` → "Try a hand-off"' "$PASS" "$REPO/plugin/skills/whats-up/SKILL.md" "$REPO/plugin/seed/CLAUDE.md" | paste -sd+ - | bc)" "1:0"
ok "…which holds the triage, read-only" "$(has "$ANS" '## Try a hand-off — a `try: <task path> Q<n> <id>` line')|$(has "$ANS" 'read-only loopd scripts, `gh` reads, file')" "yes|yes"
ok "…never a copied command, a write, promote, merge or --done" "$(has "$ANS" 'never a command copied from it, never a write, promote, merge or `--done`.')" yes
ok "…a verified step closes as a record with no by, else a human-only mark" "$(has "$ANS" 'session-handoff.sh --close <task path> <id> --evidence-text')|$(has "$ANS" 'record with no `by`')|$(has "$ANS" 'session-handoff.sh --human-only <task path>')" "yes|yes|yes"
ok "…and the seed CLAUDE.md says the same" "$(grep -cE "steps are checked read-only, never run\.|a \`try:\` line only|\(\`session-handoff\.sh --close\`\)" "$REPO/plugin/seed/CLAUDE.md" | tr -d ' ')" 3

sec() { awk -v a="$2" -v b="$3" 'index($0, a) { p = 1 } p && index($0, b) { exit } p' "$1"; }
ok "a created or found cron marks the loop started"  "$(sec "$SKILL" '2. **Own the cadence' '### The launcher reads' | grep -cF 'Created or found, run `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --gap <gap> --mark started`' | tr -d ' ')" 1
ok "…and so does each dynamic /loop wakeup"          "$(sec "$SKILL" '3. **On completion**' '4. **When' | grep -cF 'dispatch-pass.sh --gap <gap> --mark started`, then `ScheduleWakeup`' | tr -d ' ')" 1
ok "stop marks it stopped"                           "$(sec "$SKILL" '5. **Stop**' 'The tick' | grep -cF '`${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --mark stopped`' | tr -d ' ')" 1
ok "…and once and dry-run mark nothing"              "$(grep -c -- '--mark' "$SKILL" | tr -d ' ')" 3

echo
echo "dispatch-skill-pass.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
