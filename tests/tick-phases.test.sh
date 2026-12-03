#!/usr/bin/env bash
#
# tick-phases.test.sh — plugin/scripts/tick-phases.sh splits one tick's own tokens by phase.
#
# THE PROPERTIES:
#   * A MESSAGE TAKES THE PHASE ITS CALLS NAME: one phase classifies it; none, or two, is UNKNOWN.
#   * A HEREDOC BODY RUNS NOTHING, so a quoted `record --idle` neither classifies nor marks idle.
#   * CHILDREN JOIN BY toolUseId: a grandchild sums into its child; unfinished or unmatched is
#     children_unfound and summed nowhere.
#   * RECONCILIATION NAMES ITS SOURCE: store = phases + children, transcript = phases; a
#     mismatch is printed.
#   * --window counts only this clone's ticks.tsv rows, one transcript per Tick id.
# Fixtures live under mktemp; no real transcript or store is read.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TP="$REPO/plugin/scripts/tick-phases.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickphases-test.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
kv() { tr ' ' '\n' <<<"$1" | sed -n "s/^$2=//p"; }

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the reader requires it)"; exit 0; }

P="$TMP/projects"; D="$P/-work-bundle"; ST="$TMP/store"; EMPTY="$TMP/empty"
mkdir -p "$D" "$ST" "$EMPTY"
SID="0a1b2c3d-1111-2222-3333-444455556666"; TICK="tick-20260101T000000Z-ab12"
IDLE_SID="0a1b2c3d-9999-2222-3333-444455556666"; IDLE_TICK="tick-20260101T001000Z-cd34"
S="/cfg/plugins/cache/m/p/9.9.9/scripts"; SPACED="/cfg dir/plugins/cache/m/p/9.9.9/scripts"; ESCAPED="/cfg\\ dir/plugins/cache/m/p/9.9.9/scripts"
NL=$'\n'
ts=0
user() { ts=$((ts+1)); jq -nc --arg c "$1" --arg t "2026-01-01T00:00:$(printf %02d $ts)Z" '{type: "user", timestamp: $t, message: {role: "user", content: $c}}'; }
# <message id> <input> <cache write> <output> <cache read> <content JSON array>
msg() { ts=$((ts+1)); jq -nc --arg id "$1" --argjson i "$2" --argjson w "$3" --argjson o "$4" --argjson r "$5" --argjson c "$6" --arg t "2026-01-01T00:00:$(printf %02d $ts)Z" '{type: "assistant", timestamp: $t, message: {id: $id, usage: {input_tokens: $i, cache_creation_input_tokens: $w, output_tokens: $o, cache_read_input_tokens: $r}, content: $c}}'; }
bash_() { jq -nc --arg id "$1" --arg c "$2" '[{type: "tool_use", id: $id, name: "Bash", input: {command: $c}}]'; }
LAUNCH="$(jq -nc --arg c "$S/resolve-model.sh plan-architect" '[{type: "tool_use", id: "t3", name: "Bash", input: {command: $c}}, {type: "tool_use", id: "tu_agent", name: "Agent", input: {subagent_type: "plug:plan-architect"}}]')"
CONTINUED="$S/tick-delta.sh \"record\" \\${NL}  '--close' \"done\" --tokens 1"
HEREDOC="cat <<'EOF' > notes.md${NL}$S/tick-delta.sh record --idle --tick-id $TICK${NL}EOF"

{
  user "You are ONE LIVE tick.${NL}- Tick id: \`$TICK\` — the one tick-lock.sh mint printed for you."
  msg m1 1 10 2 100 "$(bash_ t1 "bash -x \"$SPACED/tick-lock.sh\" acquire --as tick --claimant $TICK")"
  msg m1 1 10 2 100 "$(bash_ t2 "\"$S/tick-delta.sh\" \"digest\"")"
  msg m2 2 20 3 200 "$LAUNCH"
  msg m3 3 30 4 300 "$(bash_ t4 "grep -n foo projects/a/tasks/task-001.md")"
  msg m4 4 40 5 400 "$(bash_ t5 "$S/question-sweep.sh --apply && $S/session-sweep.sh /b")"
  msg m5 5 50 6 500 "$(bash_ t6 "$ESCAPED/agent-sessions.sh full 0a1b2c3d")"
  msg m6 6 60 7 600 "$(bash_ t7 "cd /b && bash -x $S/session-sweep.sh /b")"
  msg m7 7 70 8 700 "$(bash_ t8 "$CONTINUED")"
  msg m8 8 80 9 800 "$(bash_ t9 "$HEREDOC")"
  msg m9 9 90 1 900 '[{"type": "text", "text": "report"}]'
  msg m10 0 0 0 0 "$(bash_ t10 "$S/tick-delta.sh record --idle --tick-id tick-20250101T000000Z-zz99")"
  msg m11 0 0 0 0 "$(bash_ t11 "echo $S/tick-delta.sh record --idle --tick-id $TICK")"
} > "$D/$SID.jsonl"
OWN=540

K="$D/$SID/subagents"; mkdir -p "$K"
child() { # <agent> <output tokens> <meta JSON> [<tool_use id it launches>]
  { user "child"; msg "c_$1" 0 0 "$2" 50 "$(if [ -n "${4:-}" ]; then jq -nc --arg i "$4" '[{type: "tool_use", id: $i, name: "Agent", input: {}}]'; else echo '[]'; fi)"; } > "$K/agent-$1.jsonl"
  printf '%s\n' "$3" > "$K/agent-$1.meta.json"
}
child a1 100  '{"toolUseId": "tu_agent", "finished": true, "spawnDepth": 1}' tu_grand
child a2 1000 '{"toolUseId": "tu_grand", "finished": true, "spawnDepth": 2}'
child a3 7    '{"toolUseId": "tu_nowhere", "finished": true, "spawnDepth": 1}'
child a4 9    '{"toolUseId": "tu_agent", "finished": false, "spawnDepth": 1}'
{ user "child"; msg c_a5 0 0 11 0 '[]'; } > "$K/agent-a5.jsonl"
KIDS=1100

store() { jq -nc --arg k "loopd.usage.$SID" --argjson o "$1" \
  '{($k): {input: 0, cacheWrite: 0, output: $o, cacheRead: 0, ms: 1, toolErrors: 0, tools: {Bash: 1}}}' > "$ST/loopd_x.json"; }

store $((OWN + KIDS))
L="$(bash "$TP" "$D/$SID.jsonl" --store-dir "$ST")"
ok "exit 0 on a tick transcript"                        "$(bash "$TP" "$D/$SID.jsonl" --store-dir "$ST" >/dev/null; echo $?)" 0
ok "the tick id comes from the first user message"     "$(kv "$L" tick)" "$TICK"
ok "the plugin version comes from the script paths"    "$(kv "$L" version)" 9.9.9
ok "entry: wrapped, quoted lock acquire + digest, counted once" "$(kv "$L" entry.tokens)" 13
ok "entry cached is the cache reads, apart"            "$(kv "$L" entry.cached)" 100
ok "refine: a keyed row beats its bare one, plus a launch" "$(kv "$L" refine.tokens)" 25
ok "dispatch-monitor: agent-sessions, escaped space"   "$(kv "$L" dispatch-monitor.tokens)" 61
ok "reflect: bash -x session-sweep after a cd"                 "$(kv "$L" reflect.tokens)" 73
ok "render: quoted record --close on a continued line"        "$(kv "$L" render.tokens)" 85
ok "UNKNOWN: unclassified, mixed, heredoc, text only"  "$(kv "$L" UNKNOWN.tokens)" $((37 + 49 + 97 + 100))
ok "UNKNOWN cached"                                    "$(kv "$L" UNKNOWN.cached)" 2400
ok "record --idle echoed, in a heredoc or for another id: not idle" "$(kv "$L" idle)" 0
ok "child + grandchild join the launching phase"       "$(kv "$L" refine.children)" "$KIDS"
ok "no child lands anywhere else"                      "$(kv "$L" UNKNOWN.children)" 0
ok "children found: the child and its grandchild"      "$(kv "$L" children)" 2
ok "unmatched, unfinished and meta-less children unfound" "$(kv "$L" children_unfound)" 3
ok "store row: source named"                           "$(kv "$L" source)" store
ok "store row = phases + children reconciles"          "$(kv "$L" sum)/$(kv "$L" reconcile)" "$((OWN + KIDS))/ok"

store $((OWN + KIDS + 16))
L="$(bash "$TP" "$D/$SID.jsonl" --store-dir "$ST")"
ok "a store row that differs is printed as a mismatch" "$(kv "$L" row)/$(kv "$L" sum)/$(kv "$L" reconcile)" "$((OWN + KIDS + 16))/$((OWN + KIDS))/mismatch"

L="$(bash "$TP" "$D/$SID.jsonl" --store-dir "$EMPTY")"
ok "no store: transcript fallback, phases only"        "$(kv "$L" source)/$(kv "$L" row)/$(kv "$L" sum)/$(kv "$L" reconcile)" "transcript/$OWN/$OWN/ok"

{
  user "Tick id: \`$IDLE_TICK\`"
  msg i1 1 10 2 100 "$(bash_ u1 "$S/tick-delta.sh check --gap 10m")"
  msg i2 1 10 2 100 "$(bash_ u2 "$S/tick-delta.sh record --idle --tick-id $IDLE_TICK")"
} | sed 's/"type":"user"/"type": "user"/' > "$D/$IDLE_SID.jsonl"
L="$(bash "$TP" "$D/$IDLE_SID.jsonl" --store-dir "$EMPTY")"
ok "record --idle with the tick's own id is idle=1"    "$(kv "$L" idle)" 1
ok "an idle tick's calls are entry"                    "$(kv "$L" entry.tokens)" 26

RR_SID="0a1b2c3d-8888-2222-3333-444455556666"
{
  user "Tick id: \`tick-20260101T001500Z-rr01\`"
  msg r1 1 10 2 100 "$(bash_ v1 "$S/resolve-reviewer.sh acme/widgets")"
} > "$D/$RR_SID.jsonl"
L="$(bash "$TP" "$D/$RR_SID.jsonl" --store-dir "$EMPTY")"
ok "step 4's resolve-reviewer.sh is dispatch-monitor, never UNKNOWN" "$(kv "$L" dispatch-monitor.tokens)/$(kv "$L" UNKNOWN.tokens)" 13/0

user "no brief here" > "$D/0a1b2c3d-7777-2222-3333-444455556666.jsonl"
ok "no Tick id is UNKNOWN, exit 1"                     "$(bash "$TP" "$D/0a1b2c3d-7777-2222-3333-444455556666.jsonl" >/dev/null; echo $?)" 1

B="$TMP/bundle"; mkdir -p "$B/.loopd/.tick-cost" "$P/-other"
DUP="tick-20260101T002000Z-ef56"
user "Tick id: \`$DUP\`" > "$P/-other/0a1b2c3d-5555-2222-3333-444455556666.jsonl"
user "Tick id: \`$DUP\`" > "$D/0a1b2c3d-6666-2222-3333-444455556666.jsonl"
printf '%s\t1\t1\t1\t%s\n' "$TICK" 2026-01-01T00:05:00Z "$IDLE_TICK" 2026-01-01T00:15:00Z \
  "$DUP" 2026-01-01T00:25:00Z tick-20260101T003000Z-none 2026-01-01T00:35:00Z \
  tick-20251231T000000Z-old0 2025-12-31T00:05:00Z "$TICK" 2026-01-01T00:06:00Z > "$B/.loopd/.tick-cost/ticks.tsv"
W="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY")"
H="$(sed -n 1p <<<"$W")"; F="$(grep '^full ' <<<"$W")"; I="$(grep '^idle ' <<<"$W")"
ok "window: rows in [from, to), each tick once"        "$(kv "$H" ticks)" 4
ok "window: 0 or 2+ transcripts are not covered"       "$(kv "$H" covered)/$(kv "$H" not_covered)" 2/2
ok "window: versions per transcript"                   "$(kv "$H" versions)" 9.9.9:2
ok "window: full and idle apart"                       "$(kv "$F" ticks)/$(kv "$I" ticks)" 1/1
ok "window: full sum and mean"                         "$(kv "$F" render.tokens)/$(kv "$F" render.tokens_mean)" 85/85
ok "window: idle sum"                                  "$(kv "$I" entry.tokens)" 26
ok "window: sources and mismatches counted"            "$(kv "$F" transcript)/$(kv "$F" mismatch)" 1/0
W="$(bash "$TP" --window 2026-01-01T00:15Z 2026-01-01T00:25Z --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY")"
ok "window: minute bounds are whole minutes, [00:15, 00:25)" "$(kv "$(sed -n 1p <<<"$W")" ticks)/$(kv "$(sed -n 1p <<<"$W")" covered)" 1/1
ok "window: a bad date is a usage error, exit 3"       "$(bash "$TP" --window yesterday 2026-01-02 --bundle "$B" >/dev/null 2>&1; echo $?)" 3

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
