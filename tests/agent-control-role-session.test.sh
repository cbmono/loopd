#!/usr/bin/env bash
#
# agent-control-role-session.test.sh — `plugin/hooks/agent-control.sh` bounds a top-level
# `claude --bg --agent <plugin>:<role>` session (no `agent_id`), not only a subagent, and
# never matches the PM tick or the owner's interactive session (bg-role-agent-guards).
# Payloads are the measured keys-only fixtures in tests/fixtures/hook-payloads/, with
# values filled in here.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FIX="$REPO/tests/fixtures/hook-payloads"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/rolesess.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the hook requires it)"; exit 0; }

INST="$TMP/inst"; mkdir -p "$INST/scripts" "$INST/projects/p/tasks" "$INST/.claude/control"
printf '{"maxRepeatedToolCalls":3,"maxAgentMinutes":45}\n' > "$INST/instance.config.json"
TASKDOC="$INST/projects/p/tasks/task-001.md"
printf -- '---\nsession: 11111111-aaaa-4bbb-8ccc-000000000002\n---\n' > "$TASKDOC"
OTHERDOC="$INST/projects/p/tasks/task-002.md"
printf -- '---\nsession: 11111111-aaaa-4bbb-8ccc-000000000009\n---\n' > "$OTHERDOC"
cp "$REPO/plugin/scripts/control.sh" "$REPO/plugin/scripts/bundle-paths.sh" "$INST/scripts/"
mkdir -p "$INST/scripts/lib"; cp "$REPO/plugin/scripts/lib/tick-ledger.sh" "$INST/scripts/lib/"
PLUG="$TMP/plugin"; mkdir -p "$PLUG/hooks" "$PLUG/scripts" "$PLUG/agents" "$PLUG/.claude-plugin"
cp "$REPO/plugin/.claude-plugin/plugin.json" "$PLUG/.claude-plugin/"
cp "$REPO/plugin/hooks/agent-control.sh" "$PLUG/hooks/"
cp "$REPO/plugin/scripts/resolve-config.sh" "$PLUG/scripts/"
cp "$REPO"/plugin/agents/*.md "$PLUG/agents/"
HOOK="$PLUG/hooks/agent-control.sh"
CTL="$INST/.claude/control"

PROD="$TMP/prod"; git init -q "$PROD"; git -C "$PROD" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m i
WT="$TMP/wt"; git -C "$PROD" worktree add -q "$WT" -b task-001 >/dev/null 2>&1
printf '%s\n' "$INST" > "$PROD/.git/loopd-bundle"

ctl() { ( cd "$INST" && bash scripts/control.sh "$@" ) >/dev/null 2>&1; }
old() { printf '%s\n' "$(( $(date +%s) - 46 * 60 ))" > "$1"; }

# run <shape> <session_id> <prompt_id> <agent_type> <tool> <command|file_path> [project_dir]
run() {
  jq --arg s "$2" --arg p "$3" --arg t "$4" --arg n "$5" --arg c "$6" '
      .session_id = $s | .prompt_id = $p | .hook_event_name = "PreToolUse" | .tool_name = $n
      | (if has("agent_type") then .agent_type = $t else . end)
      | (if has("agent_id") then .agent_id = "sub-1" else . end)
      | (if $n == "Bash" then .tool_input = { command: $c } else .tool_input = { file_path: $c, old_string: "a", new_string: "b" } end)
      | (if $p == "" then del(.prompt_id) else . end)' "$FIX/$1.PreToolUse.Bash.json" > "$TMP/payload"
  OUT="$(CLAUDE_PROJECT_DIR="${7:-$WT}" bash "$HOOK" < "$TMP/payload" 2>/dev/null)"; RC=$?
}
verdict() { if [ -z "$OUT" ]; then echo allowed; else printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"'; fi; }
reason()  { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null; }
state()   { find "$CTL" -type f | sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done | cksum | tr -d ' '; }
RT="$(jq -r .name "$REPO/plugin/.claude-plugin/plugin.json"):software-engineer"

echo "== doom loop: the Nth identical call of a role session is denied"
S1=11111111-aaaa-4bbb-8ccc-000000000001
run bg-agent "$S1" p1 "$RT" Bash "make test"; ok "call 1 allowed" "$(verdict)" allowed
run bg-agent "$S1" p1 "$RT" Bash "make test"; ok "call 2 allowed" "$(verdict)" allowed
run bg-agent "$S1" p1 "$RT" Bash "make test"; ok "call 3 denied at maxRepeatedToolCalls=3" "$(verdict)" deny
ok "…by the doom-loop guard" "$(reason | grep -c 'DOOM-LOOP')" 1
ok "…exit 0" "$RC" 0
run bg-agent "$S1" p1 "$RT" Bash "make lint"; ok "a different call is allowed" "$(verdict)" allowed
ok "roster names the session and its role" "$(awk -F'\t' -v s="$S1" '$1==s {print $2}' "$CTL/agents")" "$RT"

echo "== wall clock: past maxAgentMinutes a role session is capped"
S2=11111111-aaaa-4bbb-8ccc-000000000002
run bg-agent "$S2" p1 "$RT" Bash "echo start"; ok "first call allowed and starts the clock" "$(verdict)" allowed
CLK="$CTL/agents.d/$S2.started"
old "$CLK"
run bg-agent "$S2" p1 "$RT" Bash "pnpm build"; ok "a call past 45 minutes is capped" "$(verdict)" deny
ok "…by the time cap" "$(reason | grep -c 'TIME CAP')" 1
run bg-agent "$S2" p1 "$RT" Bash "git push origin HEAD"; ok "past the cap: git push still allowed" "$(verdict)" allowed
run bg-agent "$S2" p1 "$RT" Edit "$TASKDOC"; ok "past the cap: Edit of its own task doc allowed" "$(verdict)" allowed
run bg-agent "$S2" p1 "$RT" Edit "$OTHERDOC"; ok "past the cap: another session's task doc capped" "$(verdict)" deny
run bg-agent "$S2" p1 "$RT" Write "$INST/projects/p/tasks/task-003.md"; ok "past the cap: a new task doc capped" "$(verdict)" deny
run bg-agent "$S2" p1 "$RT" Edit "$INST/CLAUDE.md"; ok "past the cap: Edit of any other file capped" "$(verdict)" deny
run bg-agent "$S2" p1 "$RT" Edit "$INST/projects/p/tasks/../../../CLAUDE.md"; ok "past the cap: a ../ path out of tasks/ capped" "$(verdict)" deny
mkdir -p "$INST/projects/p/tasks/x/tasks"; : > "$INST/projects/p/tasks/x/tasks/t.md"
run bg-agent "$S2" p1 "$RT" Edit "$INST/projects/p/tasks/x/tasks/t.md"; ok "past the cap: a nested tasks/ directory capped" "$(verdict)" deny
ln -s "$INST/CLAUDE.md" "$INST/projects/p/tasks/link.md"
run bg-agent "$S2" p1 "$RT" Edit "$INST/projects/p/tasks/link.md"; ok "past the cap: a symlinked task doc capped" "$(verdict)" deny

echo "== a wake from idle is not a new round: a new prompt_id keeps the clock (QA, loopd#568)"
run bg-agent "$S2" p2 "$RT" Bash "pnpm build"; ok "a background notification's new prompt is still capped" "$(verdict)" deny

echo "== resume: control.sh round, then claude --bg --resume, restarts the round"
ctl round "$S2"; ok "round clears the clock" "$([ -e "$CLK" ] && echo yes || echo no)" no
run bg-resume "$S2" p3 "$RT" Bash "pnpm build"; ok "resumed round's first call allowed" "$(verdict)" allowed
ok "…its clock restarted (elapsed < 1 minute)" "$(( $(date +%s) - $(cat "$CLK") < 60 ))" 1
run bg-resume "$S2" p4 "$RT" Bash "pnpm test"; ok "a later wake in the round keeps that start" "$(( $(date +%s) - $(cat "$CLK") < 60 ))" 1
old "$CLK"
run bg-resume "$S2" p4 "$RT" Bash "pnpm lint"; ok "the resumed round is capped at its own 45 minutes" "$(verdict)" deny
ctl round "$S1"
run bg-resume "$S1" p2 "$RT" Bash "make test"; ok "round resets the repeat counter: call 1 of round 2 allowed" "$(verdict)" allowed
ok "round on an unarmed bundle is a no-op, exit 0" "$( ( cd "$TMP" && mkdir -p un && cd un && printf '{}\n' > instance.config.json && bash "$INST/scripts/control.sh" round "$S2" >/dev/null 2>&1 ); echo $?)" 0
ok "round refuses an id the hook would hash" "$( ( cd "$INST" && bash scripts/control.sh round 'a/b' >/dev/null 2>&1 ); echo $?)" 1

echo "== halt reaches a role session by its session id, and only it"
S4=11111111-aaaa-4bbb-8ccc-000000000004
ctl halt "$S4" "wrong repo"
run bg-agent "$S4" p1 "$RT" Bash "echo y"; ok "halted session denied" "$(verdict)" deny
ok "…with continue:false" "$(printf '%s' "$OUT" | jq -r '.continue')" false
run bg-agent "$S1" p9 "$RT" Bash "echo y"; ok "another role session is not touched" "$(verdict)" allowed
ctl round "$S4"
run bg-resume "$S4" p2 "$RT" Bash "echo y"; ok "round leaves a halt standing until clear" "$(verdict)" deny
ctl clear "$S4"

echo "== never matched: PM tick, owner's interactive session, and near misses"
S5=11111111-aaaa-4bbb-8ccc-000000000005
BEFORE="$(state)"
for rep in 1 2 3 4; do run bg-pm-tick "$S5" p1 loopd:project-manager Bash "make test"; done
ok "PM tick in a marked worktree: no deny at the 4th identical call" "$(verdict)" allowed
run interactive "$S5" p1 "" Bash "make test"; run interactive "$S5" p1 "" Bash "make test"
run interactive "$S5" p1 "" Bash "make test"; run interactive "$S5" p1 "" Bash "make test"
ok "owner's session in a marked worktree: no deny" "$(verdict)" allowed
run bg-agent "$S5" p1 "$RT" Bash "make test" "$INST"; ok "role agent_type rooted in the bundle itself: silent" "$OUT" ""
run bg-agent "$S5" p1 loopd:probe Bash "make test"; ok "an agent this plugin does not ship: silent" "$OUT" ""
run bg-agent "$S5" p1 software-engineer Bash "make test"; ok "a bare, un-namespaced agent_type: silent" "$OUT" ""
run bg-agent "$S5" p1 otherplugin:software-engineer Bash "make test"; ok "another plugin's agent of the same name: silent" "$OUT" ""
rm -f "$PROD/.git/loopd-bundle"
run bg-agent "$S5" p1 "$RT" Bash "make test"; ok "no .git/loopd-bundle marker: silent" "$OUT" ""
printf '%s\n' "$INST" > "$PROD/.git/loopd-bundle"
ok "none of those wrote a state file, roster line or log line" "$(state)" "$BEFORE"
ctl halt "$S5" "should not reach the tick"
run bg-pm-tick "$S5" p1 loopd:project-manager Bash "echo z"; ok "a halt naming the tick's session never reaches it" "$(verdict)" allowed
ctl clear "$S5"

echo "== a subagent stays keyed on agent_id"
run subagent "$S1" p1 general-purpose Bash "echo s"
ok "roster gains the subagent's agent_id, not its session" "$(awk -F'\t' '$1=="sub-1"' "$CTL/agents" | wc -l | tr -d ' ')" 1
old "$CTL/agents.d/sub-1.started"
run subagent "$S2" p1 general-purpose Edit "$TASKDOC"; ok "a subagent past the cap may not edit a task doc" "$(verdict)" deny

echo "== maxTickToolCalls: the tick is denied past its cap, and may still close (D18)"
S6=11111111-aaaa-4bbb-8ccc-000000000006; PM="${RT%%:*}:project-manager"
printf '{"maxRepeatedToolCalls":3,"maxAgentMinutes":45,"maxTickToolCalls":3}\n' > "$INST/instance.config.json"
for c in "git status" "ls" "make lint"; do run bg-pm-tick "$S6" p1 "$PM" Bash "$c" "$INST"; done
ok "calls 1-3 allowed at maxTickToolCalls=3" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "make test" "$INST"; ok "call 4 denied" "$(verdict)" deny
ok "…by the tick cap" "$(reason | grep -c 'TICK CAP')" 1
run bg-pm-tick "$S6" p1 "$PM" Read "$INST/CLAUDE.md" "$INST"; ok "past the cap: Read allowed" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "cd $INST && bash /p/scripts/tick-end.sh close --tick 2026-12-11T00:00:00Z --summary \"did (a); left b\"" "$INST"
ok "past the cap: tick-end.sh close allowed" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "bash '/a b/scripts/tick-end.sh' record" "$INST"; ok "past the cap: tick-end.sh record allowed" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "bash /p/scripts/tick-end.sh close --summary x && make test" "$INST"; ok "past the cap: close chained to more work denied" "$(verdict)" deny
run bg-pm-tick "$S6" p1 "$PM" Bash "bash /p/scripts/tick-end.sh close --summary \"\$(make test)\"" "$INST"; ok "past the cap: a substitution in the summary denied" "$(verdict)" deny
run bg-pm-tick "$S6" p1 "$PM" Bash "bash /p/scripts/tick-lock.sh release" "$INST"; ok "past the cap: any other script denied" "$(verdict)" deny
run bg-pm-tick "$S6" p1 "$PM" Edit "$TASKDOC" "$INST"; ok "past the cap: Edit denied" "$(verdict)" deny
ML="$(awk '/^ *```bash$/ { b = 1; next } b && /^ *```$/ { if (m) exit; b = 0 } b && /tick-end\.sh close/ { m = 1 } b && m' "$REPO/plugin/agents/project-manager.md" \
  | sed -e 's/^   //' -e 's/<the <ts> step 0 printed>/2026-12-11T00:00:00Z/' -e 's/<[^<>]*>\.\.\./AWAITING.md/' -e 's/<[^<>]*>/v1/g')"
ok "project-manager.md's close: multi-line, placeholders filled" "$(printf '%s\n' "$ML" | awk 'END { print (NR > 1) }')$(printf '%s' "$ML" | grep -c '[<>]')" 10
run bg-pm-tick "$S6" p1 "$PM" Bash "$ML" "$INST"; ok "past the cap: project-manager.md's multi-line close allowed" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "$(printf '/p/scripts/tick-end.sh clo\\\nse --summary x')" "$INST"
ok "past the cap: a continuation inside a word joins it, as bash does" "$(verdict)" allowed
run bg-pm-tick "$S6" p1 "$PM" Bash "$(printf 'cd\\\nk deploy')" "$INST"; ok "past the cap: cd⏎k deploy (bash runs cdk deploy) denied" "$(verdict)" deny
run bg-pm-tick "$S6" p1 "$PM" Bash "$(printf '/p/scripts/tick-end.sh close --summary x \\\n  && make test')" "$INST"
ok "past the cap: a continuation chaining more work denied" "$(verdict)" deny
run bg-pm-tick "$S6" p1 "$PM" Bash "$(printf '/p/scripts/tick-end.sh close --summary x\\\\\nmake test')" "$INST"
ok "past the cap: an escaped backslash before a real newline denied" "$(verdict)" deny
HD="$(printf '%s\n' "/p/scripts/tick-end.sh close --summary \"\$(cat <<'EOF'" 'x\' EOF ')"; make test; echo "$(cat <<'"'EOF'" y EOF ')"')"
run bg-pm-tick "$S6" p1 "$PM" Bash "$HD" "$INST"; ok "past the cap: a heredoc line ending in a backslash hides no command" "$(verdict)" deny
ok "one tick-cap line in control.log, however many refusals" "$(grep -c "	tick-cap	$S6	" "$CTL/control.log")" 1
S7=11111111-aaaa-4bbb-8ccc-000000000007
run bg-pm-tick "$S7" p1 "$PM" Bash "make test" "$INST"; ok "another tick session counts from 1" "$(verdict)" allowed
run bg-pm-tick "$S7" p1 otherplugin:project-manager Bash "make test" "$INST"
for rep in 1 2 3 4; do run bg-pm-tick "$S7" p1 otherplugin:project-manager Bash "make test" "$INST"; done
ok "another plugin's project-manager: never capped" "$OUT" ""
S8=11111111-aaaa-4bbb-8ccc-000000000008
printf '{"maxTickToolCalls":1000}\n' > "$INST/instance.config.json"
jq --arg s "$S8" --arg t "$PM" '.session_id = $s | .hook_event_name = "PreToolUse" | .tool_name = "Bash" | .agent_type = $t
  | .tool_input = {command: "ls"}' "$FIX/bg-pm-tick.PreToolUse.Bash.json" > "$TMP/par"
for i in $(seq 1 100); do CLAUDE_PROJECT_DIR="$INST" bash "$HOOK" < "$TMP/par" >/dev/null 2>&1 & done; wait
ok "100 parallel calls count 100: no count is lost" "$(wc -c < "$CTL/agents.d/$S8.tickcalls" | tr -d ' ')" 100
printf '{"maxTickToolCalls":null}\n' > "$INST/instance.config.json"
run bg-pm-tick "$S6" p1 "$PM" Bash "make test" "$INST"; ok "null reads as absent: the cap is off" "$OUT" ""

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
