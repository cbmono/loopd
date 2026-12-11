#!/usr/bin/env bash
# tick-context.test.sh — plugin/scripts/tick-context.sh reads a tick's first assistant turn (input +
# cache_read + cache_write) from transcript fixtures, prints the median over the last N ticks, counts a
# resumed copy once, measures a named transcript whatever its brief, and never prints message text.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TC="$REPO/plugin/scripts/tick-context.sh"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the reader requires it)"; exit 0; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickcontext.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-60s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-60s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
kv() { tr ' ' '\n' <<<"$1" | sed -n "s/^$2=//p"; }

P="$TMP/projects"; D="$P/-work-bundle"; mkdir -p "$D/sub/subagents"
# tx <file> <brief> <ts> <msg id> <input> <cache_read> <cache_write>
tx() {
  { jq -nc '{type: "agent-setting", agentSetting: "loopd:project-manager"}'
    jq -nc --arg b "$2" '{type: "user", message: {role: "user", content: $b}}'
    for blk in 1 2; do
      jq -nc --arg t "$3" --arg id "$4" --argjson i "$5" --argjson r "$6" --argjson w "$7" \
        '{type: "assistant", timestamp: $t, message: {id: $id, model: "claude-test", content: [{type: "text", text: "SECRET-WORD"}],
          usage: {input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: $w, output_tokens: 9}}}'
    done
    jq -nc --arg t "$3" '{type: "assistant", timestamp: $t, message: {id: "later", usage: {input_tokens: 99999}}}'
  } > "$1"
}
tx "$D/a.jsonl" 'Tick id: `tick-20260101T000100Z-aaaa`' 2026-01-01T00:01:00Z m-a 2 20000 25000
tx "$D/b.jsonl" 'Tick id: `tick-20260101T000200Z-bbbb`' 2026-01-01T00:02:00Z m-b 2 21000 36000
tx "$D/c.jsonl" 'Tick id: `tick-20260101T000300Z-cccc`' 2026-01-01T00:03:00Z m-c 3 21000 30000
tx "$D/c-resumed.jsonl" 'Tick id: `tick-20260101T000300Z-cccc`' 2026-01-01T00:03:00Z m-c 3 21000 30000
tx "$D/role.jsonl" 'Work task-001' 2026-01-01T00:04:00Z m-r 1 1 1
tx "$D/sub/subagents/agent-x.jsonl" 'Tick id: `tick-20260101T000500Z-xxxx`' 2026-01-01T00:05:00Z m-x 1 1 1

OUT="$(bash "$TC" --projects-dir "$P")"; RC=$?
ok "exit 0 on tick transcripts" "$RC" 0
ok "one line per tick, a resumed copy once, the role and subagent files left out" "$(grep -c '^session=' <<<"$OUT")" 3
L="$(grep '^session=b ' <<<"$OUT")"
ok "context is input + cache_read + cache_write of the first turn" "$(kv "$L" context)" 57002
ok "…each part printed, a later turn ignored" "$(kv "$L" input)/$(kv "$L" cache_read)/$(kv "$L" cache_write)" 2/21000/36000
ok "…with its model" "$(kv "$L" model)" claude-test
ok "median over the ticks" "$(grep '^median ' <<<"$OUT")" "median context=51003 ticks=3"
ok "--limit keeps the newest N" "$(bash "$TC" --projects-dir "$P" --limit 2 | grep '^median ')" "median context=54003 ticks=2"
ok "never prints message text" "$(grep -c 'SECRET-WORD' <<<"$OUT")" 0
ok "a named transcript is measured whatever its brief" "$(kv "$(sed -n 1p <<<"$(bash "$TC" "$D/role.jsonl")")" context)" 3
mkdir -p "$TMP/none/-x"; tx "$TMP/none/-x/r.jsonl" 'Work' 2026-01-01T00:00:00Z m 1 1 1
ok "no tick transcript: exit 1" "$(bash "$TC" --projects-dir "$TMP/none" >/dev/null 2>&1; echo $?)" 1
ok "a bad --limit: exit 3" "$(bash "$TC" --projects-dir "$P" --limit x >/dev/null 2>&1; echo $?)" 3

printf '\npass=%s fail=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
