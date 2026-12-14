#!/usr/bin/env bash
#
# agent-control-meter.test.sh — `plugin/hooks/agent-control.sh` shows a top-level role session
# its round's tokens, cost, elapsed minutes and ceiling every `agentBudget.everyCalls` calls,
# from a running total over its own transcript that matches a full `session-usage.sh` re-read;
# off, unarmed and every non-role shape stay silent and write no meter state; at its ceiling the
# session is denied all but the wrap-up, logged once per round, and an unread figure never denies.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FIX="$REPO/tests/fixtures/hook-payloads"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/meter.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the hook requires it)"; exit 0; }

INST="$TMP/inst"; mkdir -p "$INST/scripts/lib" "$INST/.claude/control"
cp "$REPO/plugin/scripts/control.sh" "$REPO/plugin/scripts/bundle-paths.sh" "$INST/scripts/"
cp "$REPO/plugin/scripts/lib/tick-ledger.sh" "$INST/scripts/lib/"
PLUG="$TMP/plugin"; mkdir -p "$PLUG/hooks" "$PLUG/scripts" "$PLUG/agents" "$PLUG/.claude-plugin"
cp "$REPO/plugin/.claude-plugin/plugin.json" "$PLUG/.claude-plugin/"
cp "$REPO/plugin/hooks/agent-control.sh" "$REPO/plugin/hooks/model-prices.json" "$PLUG/hooks/"
cp "$REPO/plugin/scripts/resolve-config.sh" "$PLUG/scripts/"
cp "$REPO"/plugin/agents/*.md "$PLUG/agents/"
HOOK="$PLUG/hooks/agent-control.sh"
CTL="$INST/.claude/control"
PROJ="$TMP/projects/p"; mkdir -p "$PROJ" "$TMP/store"

PROD="$TMP/prod"; git init -q "$PROD"; git -C "$PROD" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m i
WT="$TMP/wt"; git -C "$PROD" worktree add -q "$WT" -b task-001 >/dev/null 2>&1
printf '%s\n' "$INST" > "$PROD/.git/loopd-bundle"
RT="$(jq -r .name "$REPO/plugin/.claude-plugin/plugin.json"):software-engineer"

cfg() { printf '%s\n' "$1" > "$INST/instance.config.json"; rm -f "$CTL"/repeat-limit "$CTL"/agent-cap*; }
sid() { printf '11111111-aaaa-4bbb-8ccc-%012d' "$1"; }
# msg <session> <id> <model> <in> <cacheWrite> <out> <cacheRead> [lines] — one message, one line per block
msg() {
  local i n="${8:-1}"
  for i in $(seq 1 "$n"); do
    jq -cn --arg id "$2" --arg m "$3" --argjson a "$4" --argjson b "$5" --argjson c "$6" --argjson d "$7" --arg u "tu-$2-$i" \
      '{type: "assistant", timestamp: "2026-12-07T10:00:0\($a % 10)Z", message: {id: $id, model: $m,
        usage: {input_tokens: $a, cache_creation_input_tokens: $b, output_tokens: $c, cache_read_input_tokens: $d},
        content: [{type: "tool_use", id: $u, name: "Bash", input: {}}]}}' >> "$PROJ/$1.jsonl"
  done
}
# run <shape> <session> <agent_type> [command] [project_dir]
run() {
  jq --arg s "$2" --arg t "$3" --arg c "${4:-make test}" --arg tp "$PROJ/$2.jsonl" '
      .session_id = $s | .prompt_id = "p1" | .hook_event_name = "PreToolUse" | .tool_name = "Bash"
      | .transcript_path = $tp | .tool_input = {command: $c}
      | (if has("agent_type") then .agent_type = $t else . end)
      | (if has("agent_id") then .agent_id = "sub-1" else . end)' "$FIX/$1.PreToolUse.Bash.json" > "$TMP/payload"
  OUT="$(CLAUDE_PROJECT_DIR="${5:-$WT}" bash "$HOOK" < "$TMP/payload" 2>/dev/null)"
}
ctx()   { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
lines() { local s="$1" t="$2" n="$3" c=0 i; for i in $(seq 1 "$n"); do run "$t" "$s" "${4:-$RT}" "echo $i"; [ -z "$(ctx | grep 'loopd meter')" ] || c=$((c+1)); done; echo "$c"; }
usage_tokens() { bash "$REPO/plugin/scripts/session-usage.sh" "$1" --projects-dir "$TMP/projects" --store-dir "$TMP/store" | sed -n 's/^usage tokens=\([0-9]*\) .*/\1/p'; }
meter_tokens() { ctx | sed -n 's/^loopd meter: \([0-9]*\) tokens this round.*/\1/p'; }

echo "== off, and unarmed: nothing computed, written or emitted"
for v in '' '"agentBudget":null,' '"agentBudget":false,' '"agentBudget":{"tokens":0,"everyCalls":1},'; do
  cfg "{${v}\"maxAgentMinutes\":45}"
  S="$(sid 1)"; msg "$S" m1 claude-opus-4-5 10 0 5 0
  ok "off (${v:-absent}): no line in 21 calls" "$(lines "$S" bg-agent 21)" 0
  ok "off (${v:-absent}): no meter state" "$(find "$CTL" -name '*.meter' | wc -l | tr -d ' ')" 0
done
mkdir -p "$TMP/shim"; printf '#!/bin/sh\nprintf "%%s\\n" "$*" | tr "\\n" " " >> "%s/jqlog"; echo >> "%s/jqlog"\nexec "%s" "$@"\n' "$TMP" "$TMP" "$(command -v jq)" > "$TMP/shim/jq"; chmod +x "$TMP/shim/jq"
meterjq() { cfg "$1"; run bg-agent "$(sid 1)" "$RT"; : > "$TMP/jqlog"
  PATH="$TMP/shim:$PATH" CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payload" >/dev/null 2>&1; grep -c -e agentBudget -e cache_creation_input_tokens "$TMP/jqlog" | tr -d ' '; }
ok "the probe sees the meter's jq when it is on" "$([ "$(meterjq '{"agentBudget":{"tokens":5,"everyCalls":1}}')" -gt 0 ] && echo yes)" yes
for v in '"agentBudget":null' '"agentBudget":false' '"agentBudget": {"everyCalls":1, "tokens": 0}'; do
  ok "off ($v): no meter jq" "$(meterjq "{$v,\"maxAgentMinutes\":45}")" 0
done
ok "the seed config as shipped: no meter jq" "$(meterjq "$(cat "$REPO/plugin/seed/instance.config.json")")" 0
ok "a local null overrides a tracked budget: no meter jq" "$(printf '{"agentBudget":null}\n' > "$INST/instance.config.local.json"; meterjq '{"agentBudget":{"tokens":5,"everyCalls":1}}')" 0
rm -f "$INST/instance.config.local.json"
mv "$CTL" "$TMP/ctl.off"; cfg '{"agentBudget":{"tokens":100,"everyCalls":1}}'
run bg-agent "$(sid 1)" "$RT"; ok "unarmed with agentBudget set: no output" "$OUT" ""
ok "unarmed: no control directory created" "$([ -e "$CTL" ] && echo yes || echo no)" no
mv "$TMP/ctl.off" "$CTL"

echo "== only a top-level role session is metered"
cfg '{"agentBudget":{"tokens":1000000,"everyCalls":3},"maxAgentMinutes":45}'
S="$(sid 2)"; msg "$S" m1 claude-opus-4-5 100 20 30 400 2
ok "role session: exactly one line per 3 calls over 9" "$(lines "$S" bg-agent 9)" 3
run bg-agent "$S" "$RT"; run bg-agent "$S" "$RT"; run bg-agent "$S" "$RT"
ok "…the line: tokens, ceiling, cost, elapsed" "$(ctx)" "loopd meter: 150 tokens this round, ceiling 1000000 tokens; cost \$0.00; 0 min elapsed."
ok "…and no permission decision" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"')" none
cfg '{"agentBudget":{"tokens":1000000,"everyCalls":1}}'
S="$(sid 3)"; msg "$S" m1 claude-opus-4-5 1 0 1 0
ok "in-session subagent (agent_id): never" "$(lines "$S" subagent 4 general-purpose)" 0
ok "Explore: never" "$(lines "$S" subagent 4 Explore)" 0
ok "a role's own child (agent_id, role agent_type): never" "$(lines "$S" subagent 4 "$RT")" 0
ok "PM tick: never" "$(lines "$S" bg-pm-tick 4 loopd:project-manager)" 0
ok "owner's interactive session: never" "$(lines "$S" interactive 4 "")" 0
ok "none of them wrote meter state" "$(find "$CTL" -name "$S.meter" -o -name 'sub-1.meter' | wc -l | tr -d ' ')" 0

echo "== the running total matches a full session-usage.sh re-read"
S="$(sid 4)"; msg "$S" a1 claude-opus-4-5 100 1000 50 9000 3
run bg-agent "$S" "$RT"; ok "after one 3-line message" "$(meter_tokens)" "$(usage_tokens "$S")"
msg "$S" b1 claude-opus-4-5 7 70 1 500 1
run bg-agent "$S" "$RT"; ok "offset lands mid-message (first line of b1)" "$(meter_tokens)" "$(usage_tokens "$S")"
msg "$S" b1 claude-opus-4-5 7 70 40 500 2
run bg-agent "$S" "$RT"; ok "…its later lines replace it, never add twice" "$(meter_tokens)" "$(usage_tokens "$S")"
msg "$S" c1 claude-opus-4-5 3 0 3 0 1; full="$(tail -n 1 "$PROJ/$S.jsonl")"
sed '$d' "$PROJ/$S.jsonl" > "$TMP/t" && cp "$TMP/t" "$PROJ/$S.jsonl"
printf '%s' "${full:0:40}" >> "$PROJ/$S.jsonl"
before="$(usage_tokens "$S")"
run bg-agent "$S" "$RT"; ok "a partial trailing line is left unread" "$(meter_tokens)" "$before"
printf '%s\n' "${full:40}" >> "$PROJ/$S.jsonl"
run bg-agent "$S" "$RT"; ok "…and counted once it completes" "$(meter_tokens)" "$(usage_tokens "$S")"

echo "== cost: one price table, the model from the transcript"
cfg '{"agentBudget":{"tokens":100000000,"everyCalls":1}}'
S="$(sid 5)"; msg "$S" p1 claude-opus-4-5-20251101 1000000 0 100000 1000000
msg "$S" p2 '<synthetic>' 0 0 0 0
run bg-agent "$S" "$RT"; ok "a dated id prices at its key; zero-usage synthetic is free" "$(ctx | grep -o 'cost \$[0-9.]*')" 'cost $8.00'
S="$(sid 29)"; msg "$S" p1 claude-opus-5-5 1000000 1000000 100000 1000000
run bg-agent "$S" "$RT"; ok "a 5.x model prices every rate" "$(ctx | grep -o 'cost \$[0-9.]*')" 'cost $11.20'
S="$(sid 6)"; msg "$S" q1 claude-unpriced-9 10 0 10 0
run bg-agent "$S" "$RT"; ok "an unpriced model prints cost unknown" "$(ctx | grep -o 'cost unknown')" "cost unknown"
ok "…tokens still counted" "$(meter_tokens)" 20

echo "== unknowns never deny"
S="$(sid 7)"; run bg-agent "$S" "$RT"
ok "no transcript: tokens unknown" "$(ctx | grep -o 'tokens unknown')" "tokens unknown"
ok "…and the call is not denied" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"')" none
cfg '{"agentBudget":{"everyCalls":1},"maxAgentMinutes":0}'
S="$(sid 8)"; msg "$S" e1 claude-opus-4-5 1 0 1 0; run bg-agent "$S" "$RT"
ok "no tokens key: a meter with no ceiling" "$(ctx | grep -o 'no ceiling')" "no ceiling"
ok "no .started record: elapsed unknown" "$(ctx | grep -o 'elapsed unknown')" "elapsed unknown"

echo "== control.sh round zeroes the total and starts the offset at the transcript's end"
cfg '{"agentBudget":{"tokens":500,"everyCalls":1},"maxAgentMinutes":45}'
S="$(sid 9)"; msg "$S" r1 claude-opus-4-5 300 0 100 0 2; run bg-agent "$S" "$RT"
ok "round 1 counts its message" "$(meter_tokens)" 400
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
run bg-agent "$S" "$RT"; ok "round 2 starts at zero" "$(meter_tokens)" 0
msg "$S" r2 claude-opus-4-5 20 0 5 0; run bg-agent "$S" "$RT"
ok "…and counts only what follows the offset" "$(meter_tokens)" 25

S="$(sid 11)"; msg "$S" r1 claude-opus-4-5 300 0 100 0 1; run bg-agent "$S" "$RT"
msg "$S" f1 claude-opus-4-5 50 2000 700 0 1
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
msg "$S" r2 claude-opus-4-5 20 0 5 0; run bg-agent "$S" "$RT"
ok "round 1's closing message, after its last call, is not round 2's" "$(meter_tokens)" 25

echo "== parallel tool calls never see a torn state file"
S="$(sid 12)"; msg "$S" a1 claude-opus-4-5 100000 0 0 0 1; run bg-agent "$S" "$RT"
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
msg "$S" a2 claude-opus-4-5 10 0 0 0; run bg-agent "$S" "$RT"
inode() { ls -i "$CTL/agents.d/$S.meter" | awk '{print $1}'; }
i1="$(inode)"; run bg-agent "$S" "$RT"
ok "the state file is replaced by a rename, never rewritten in place" "$([ "$(inode)" != "$i1" ] && echo renamed || echo in-place)" renamed
bad=0
for b in $(seq 1 10); do
  for j in 1 2 3 4 5 6 7 8; do ( CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payload" > "$TMP/o.$j" 2>/dev/null ) & done; wait
  for j in 1 2 3 4 5 6 7 8; do OUT="$(cat "$TMP/o.$j")"; [ "$(meter_tokens)" = 10 ] || bad=$((bad+1)); done
done
ok "80 parallel calls in round 2 all read its 10 tokens" "$bad" 0

echo "== a same-call steer carries the meter in one JSON object"
( cd "$INST" && bash scripts/control.sh steer "$S" "look at the tests first" ) >/dev/null 2>&1
run bg-agent "$S" "$RT"
ok "one JSON object" "$(printf '%s' "$OUT" | jq -s length)" 1
ok "…holding the steer and the meter" "$(ctx | grep -c -e 'STEER from' -e 'loopd meter:')" 2

echo "== at its ceiling a role session is denied all but the wrap-up, once logged per round"
# runt <session> <tool> <arg> [shape] — Bash takes a command, any other tool a file_path
runt() {
  jq --arg s "$1" --arg n "$2" --arg a "$3" --arg t "$RT" --arg tp "$PROJ/$1.jsonl" '
      .session_id = $s | .hook_event_name = "PreToolUse" | .tool_name = $n | .transcript_path = $tp
      | .agent_type = $t | (if has("agent_id") then .agent_id = "sub-1" else . end)
      | .tool_input = (if $n == "Bash" then {command: $a} else {file_path: $a, old_string: "a", new_string: "b"} end)' \
    "$FIX/${4:-bg-agent}.PreToolUse.Bash.json" > "$TMP/payload"
  OUT="$(CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payload" 2>/dev/null)"
}
dec() { [ -n "$OUT" ] || { echo none; return; }; printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null; }
blog() { grep -c "$(printf 'agent-budget\t%s\t' "$1")" "$CTL/control.log" 2>/dev/null | tr -d ' '; }
cfg '{"agentBudget":{"tokens":1000,"everyCalls":1},"maxAgentMinutes":45}'
S="$(sid 20)"; msg "$S" a1 claude-opus-4-5 600 0 399 0
runt "$S" Bash "make test"; ok "999 of 1000: the last call under the ceiling is allowed" "$(dec)" none
msg "$S" b1 claude-opus-4-5 1 0 0 0
runt "$S" Bash "make test"; ok "1000 of 1000 (>=, not >): the next call is denied" "$(dec)" deny
ok "…with the wrap-up message" "$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -c '^TOKEN BUDGET: this round has used 1000 tokens and its ceiling (agentBudget.tokens) is 1000, so Bash is refused. Wrap up now: commit and push')" 1
ok "…and one mark line: tokens, the last under-ceiling total, the ceiling" "$(grep -c "$(printf '\tagent-budget\t%s\t%s\tBash\ttokens=1000 last=999 ceiling=1000$' "$S" "$RT")" "$CTL/control.log")" 1
runt "$S" Write "$INST/CLAUDE.md"; ok "a second refusal: still denied" "$(dec)" deny
ok "…and still one line this round" "$(blog "$S")" 1
runt "$S" Read "$INST/CLAUDE.md"; ok "wrap-up: Read allowed" "$(dec)" none
runt "$S" Bash "git add -A && git commit -m wip && git push origin task-001"; ok "wrap-up: git add, commit, push allowed" "$(dec)" none
runt "$S" Bash "gh pr edit 7 --body-file b.md"; ok "wrap-up: gh pr edit allowed" "$(dec)" none
mkdir -p "$INST/projects/p/tasks"; printf -- '---\ntype: Task\nsession: %s\n---\n' "$S" > "$INST/projects/p/tasks/task-001.md"
runt "$S" Edit "$INST/projects/p/tasks/task-001.md"; ok "wrap-up: its own task document allowed" "$(dec)" none
printf -- '---\ntype: Task\nsession: other\n---\n' > "$INST/projects/p/tasks/task-002.md"
runt "$S" Edit "$INST/projects/p/tasks/task-002.md"; ok "another task's document denied" "$(dec)" deny
runt "$S" Bash "make test" subagent; ok "its agent_id child after the mark: allowed (own transcript only)" "$(dec)" none
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
ok "control.sh round logs the round's final total" "$(grep -c "$(printf '\tagent-budget\t%s\t%s\tround\ttokens=1000 ceiling=1000$' "$S" "$RT")" "$CTL/control.log")" 1
runt "$S" Bash "make test"; ok "round 2 is fresh: allowed" "$(dec)" none
ok "…at zero" "$(meter_tokens)" 0
msg "$S" c1 claude-opus-4-5 1000 0 0 0
runt "$S" Bash "make test"; ok "…and denied again at its own ceiling" "$(dec)" deny

S="$(sid 21)"; msg "$S" a1 claude-opus-4-5 5000 0 0 0
runt "$S" Bash "make test"
bad=0; for j in 1 2 3 4 5 6 7 8; do ( CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payload" > "$TMP/o.$j" 2>/dev/null ) & done; wait
for j in 1 2 3 4 5 6 7 8; do OUT="$(cat "$TMP/o.$j")"; [ "$(dec)" = deny ] || bad=$((bad+1)); done
ok "9 calls past the ceiling, 8 in parallel: all denied" "$bad" 0
ok "…and the mark is logged once" "$(blog "$S")" 1
S="$(sid 28)"; msg "$S" a1 claude-opus-4-5 5000 0 0 0; runt "$S" Read "$INST/CLAUDE.md"
printf '%s\n' "$(( $(date +%s) - 3600 ))" > "$CTL/agents.d/$S.started"
runt "$S" Bash "make test"
ok "past the time cap and the ceiling: the time cap's deny wins (Q13 order)" "$(printf '%s' "$OUT" | jq -r .hookSpecificOutput.permissionDecisionReason | cut -c1-9)" "TIME CAP:"

echo "== a missing state file for a session in the roster starts at the transcript's end"
S="$(sid 22)"; msg "$S" a1 claude-opus-4-5 5000 0 0 0
cfg '{"maxAgentMinutes":45}'; runt "$S" Bash "make test"
cfg '{"agentBudget":{"tokens":1000,"everyCalls":1},"maxAgentMinutes":45}'
runt "$S" Bash "make test"; ok "agentBudget set mid-session: allowed" "$(dec)" none
ok "…counting from zero" "$(meter_tokens)" 0
S="$(sid 23)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"
msg "$S" b1 claude-opus-4-5 5000 0 0 0; rm -f "$CTL/agents.d/$S.meter"
runt "$S" Bash "make test"; ok "state swept after 1,440 idle minutes: allowed" "$(dec)" none
S="$(sid 24)"; cfg '{"maxAgentMinutes":45}'; msg "$S" a1 claude-opus-4-5 5000 0 0 0; runt "$S" Bash "make test"
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
cfg '{"agentBudget":{"tokens":1000,"everyCalls":1},"maxAgentMinutes":45}'
runt "$S" Bash "make test"; ok "control.sh round with no state file: allowed" "$(dec)" none
S="$(sid 25)"; msg "$S" a1 claude-opus-4-5 5000 0 0 0
runt "$S" Bash "make test"; ok "a session new to the roster counts from byte 0" "$(dec)" deny

echo "== an unread figure recovers on the next call"
mtot() { head -n 1 "$CTL/agents.d/$1.meter" | awk '$3 == 1 { print $4 + $5 + $6 }'; }
unk() { grep -c "$(printf '\tagent-budget\t%s\t%s\t[A-Za-z]*\ttokens=unknown ceiling=[0-9]*$' "$1" "$RT")" "$CTL/control.log" | tr -d ' '; }
S="$(sid 26)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"
: > "$PROJ/$S.jsonl"; runt "$S" Bash "make test"
ok "a shrunk transcript: tokens unknown, allowed" "$(dec) $(ctx | grep -o 'tokens unknown')" "none tokens unknown"
ok "…and that call writes offset = size" "$(head -n 1 "$CTL/agents.d/$S.meter" | cut -d' ' -f2)" 0
msg "$S" b1 claude-opus-4-5 5000 0 0 0
runt "$S" Bash "make test"; ok "…call N+1 reads a numeric total over the ceiling: denied" "$(dec) $(mtot "$S")" "deny 5010"
ok "…one tokens=unknown line this round" "$(grep -c "$(printf '\tagent-budget\t%s\t%s\tBash\ttokens=unknown ceiling=1000$' "$S" "$RT")" "$CTL/control.log")" 1
( cd "$INST" && bash scripts/control.sh round "$S" ) >/dev/null 2>&1
ok "control.sh round logs the recovered numeric total" "$(grep -c "$(printf '\t%s\t%s\tround\ttokens=5010 ceiling=1000$' "$S" "$RT")" "$CTL/control.log")" 1
msg "$S" c1 claude-opus-4-5 2000 0 0 0
runt "$S" Bash "make test"; ok "after the round it is metered and denied again" "$(dec)" deny

S="$(sid 30)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"
o1="$(head -n 1 "$CTL/agents.d/$S.meter" | cut -d' ' -f2)"
mkdir -p "$TMP/shimd"; printf '#!/bin/sh\ncase "$*" in *cache_creation_input_tokens*) [ -e "%s/jqfail" ] && exit 1 ;; esac\nexec "%s" "$@"\n' "$TMP" "$(command -v jq)" > "$TMP/shimd/jq"; chmod +x "$TMP/shimd/jq"
msg "$S" b1 claude-opus-4-5 600 0 0 0; : > "$TMP/jqfail"
P0="$PATH"; PATH="$TMP/shimd:$PATH"; runt "$S" Bash "make test"; PATH="$P0"; rm -f "$TMP/jqfail"
ok "an unparsed tail: tokens unknown on call N, offset kept" "$(ctx | grep -o 'tokens unknown') $(head -n 1 "$CTL/agents.d/$S.meter" | cut -d' ' -f2)" "tokens unknown $o1"
runt "$S" Bash "make test"; ok "…re-read on call N+1: a numeric total" "$(meter_tokens)" 610

S="$(sid 33)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"; cp "$TMP/payload" "$TMP/payloadA"
mkdir -p "$TMP/wcshim"; printf '#!/bin/sh\n"%s" "$@"\n[ "$1" = -c ] || exit 0\n: > "%s/measured"; i=0\nwhile [ ! -e "%s/goA" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done\n' "$(command -v wc)" "$TMP" "$TMP" > "$TMP/wcshim/wc"; chmod +x "$TMP/wcshim/wc"
msg "$S" b1 claude-opus-4-5 300 0 0 0; rm -f "$TMP/measured" "$TMP/goA"
( PATH="$TMP/wcshim:$PATH" CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payloadA" > /dev/null 2>&1 ) & a=$!
i=0; while [ ! -e "$TMP/measured" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
msg "$S" c1 claude-opus-4-5 200 0 0 0; msg "$S" d1 claude-opus-4-5 200 0 0 0; runt "$S" Bash "make test"; : > "$TMP/goA"; wait "$a"
runt "$S" Bash "make test"; ok "a parallel call between this call's wc -c and its state read: no double count" "$(dec) $(mtot "$S")" "none 710"

echo "== cause of ok=0: offset overshoot, jq utf8bytelength miscounting 3-byte characters at 4,096-byte reads"
cfg '{"agentBudget":{"tokens":1000,"everyCalls":1},"maxAgentMinutes":45}'
S="$(sid 31)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"
wide="$(printf '€%.0s' $(seq 1 2000))"
for p in "" x xx; do jq -cn --arg t "$p$wide" '{type: "user", message: {content: $t}}' >> "$PROJ/$S.jsonl"; done
msg "$S" b1 claude-opus-4-5 20 0 0 0
runt "$S" Bash "make test"
ok "offset overshoot: lines of 6,000+ bytes of 3-byte chars, field 2 = wc -c" "$(head -n 1 "$CTL/agents.d/$S.meter" | cut -d' ' -f2)" "$(wc -c < "$PROJ/$S.jsonl" | tr -d ' ')"
runt "$S" Bash "make test"; ok "…so the next call with no new bytes reads a figure" "$(meter_tokens)" 30
S="$(sid 32)"; msg "$S" a1 claude-opus-4-5 10 0 0 0; runt "$S" Bash "make test"
{ read -r c o r; printf '%s %s %s\n' "$c" "$((o + 3))" "$r"; tail -n +2 "$CTL/agents.d/$S.meter"; } < "$CTL/agents.d/$S.meter" > "$TMP/m" && mv "$TMP/m" "$CTL/agents.d/$S.meter"
runt "$S" Bash "make test"
ok "jq-independent: off = size + 3 reads unknown on call N, allowed" "$(dec) $(ctx | grep -o 'tokens unknown')" "none tokens unknown"
msg "$S" b1 claude-opus-4-5 995 0 0 0
runt "$S" Bash "make test"; ok "…crossing the ceiling on call N+1: denied, numeric" "$(dec) $(mtot "$S")" "deny 1005"
ok "…its tokens=<n> ceiling line written once" "$(grep -c "$(printf '\tagent-budget\t%s\t%s\tBash\ttokens=1005 last=10 ceiling=1000$' "$S" "$RT")" "$CTL/control.log")" 1
runt "$S" Bash "make test"; ok "…a second call past it: still denied, the line still once" "$(dec) $(grep -c "$(printf '\t%s\t%s\tBash\ttokens=[0-9]' "$S" "$RT")" "$CTL/control.log")" "deny 1"
ok "…and one tokens=unknown line this round" "$(unk "$S")" 1
S="$(sid 7)"; d=0; for i in 1 2 3; do runt "$S" Bash "make test"; [ "$(dec)" = none ] || d=$((d+1)); done
ok "no transcript: never recovers, never denied over 3 more calls" "$d $(ctx | grep -o 'tokens unknown')" "0 tokens unknown"
ok "…and its tokens=unknown line is written once" "$(unk "$S")" 1

echo "== a price-table fault costs the cost figure only"
cfg '{"agentBudget":{"tokens":1000,"everyCalls":1}}'
cp "$PLUG/hooks/model-prices.json" "$TMP/prices"
printf 'not json\n' > "$PLUG/hooks/model-prices.json"
S="$(sid 27)"; msg "$S" a1 claude-opus-4-5 10 0 10 0; run bg-agent "$S" "$RT"
ok "unparseable prices: tokens counted, cost unknown" "$(meter_tokens) $(ctx | grep -o 'cost unknown')" "20 cost unknown"
rm -f "$PLUG/hooks/model-prices.json"
msg "$S" b1 claude-opus-4-5 990 0 0 0; run bg-agent "$S" "$RT"
ok "missing prices: the ceiling still denies" "$(dec)" deny
cp "$TMP/prices" "$PLUG/hooks/model-prices.json"

echo "== per-call cost on a 2,000-message transcript"
S="$(sid 10)"; msg "$S" z0 claude-opus-4-5 10 10 10 10 2
line="$(head -n 1 "$PROJ/$S.jsonl")"
for i in $(seq 1 1999); do printf '%s\n' "${line//z0/z$i}"; done >> "$PROJ/$S.jsonl"
cfg '{"agentBudget":{"tokens":100000000,"everyCalls":21}}'
run bg-agent "$S" "$RT"
hook20() { local i; for i in $(seq 1 20); do printf '%s\n' "${line//z0/y$i}" >> "$PROJ/$S.jsonl"; CLAUDE_PROJECT_DIR="$WT" bash "$HOOK" < "$TMP/payload" > "$TMP/out"; done; }
TIMEFORMAT=%R
on="$( { time hook20; } 2>&1 )"
OUT="$(cat "$TMP/out")"
ok "the 21st call's figure still matches a full re-read" "$(meter_tokens)" "$(usage_tokens "$S")"
cfg '{}'
off="$( { time hook20; } 2>&1 )"
printf '  INFO  20 hook calls, each with a new transcript line: %ss metered, %ss with agentBudget off\n' "$on" "$off"

echo "== /loopd:welcome check notes agentBudget set on an unarmed bundle, once"
. "$REPO/plugin/scripts/bundle-paths.sh"
B="$TMP/bundle"; mkdir -p "$B/.claude" "$B/$AB_DIR"; printf 'stub\n' > "$B/$AB_SCHEMA"
wl() { bash "$REPO/plugin/scripts/welcome.sh" check --instance "$B" --style plain 2>/dev/null | grep -c '^⚠ agent budget:' | tr -d ' '; }
ok "the row is human tier, off the banner path" "$(bash "$REPO/plugin/scripts/welcome.sh" check --list | awk -F'\t' '$1=="agent-budget"{print $2"|"$3}')" "human|no"
printf '{"agentBudget":{"tokens":5}}\n' > "$B/instance.config.json"
ok "set and unarmed: one note" "$(wl)" 1
mkdir -p "$B/.claude/control"; ok "set and armed: none" "$(wl)" 0
rm -rf "$B/.claude/control"; printf '{"agentBudget":null}\n' > "$B/instance.config.json"
ok "off and unarmed: none" "$(wl)" 0

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
