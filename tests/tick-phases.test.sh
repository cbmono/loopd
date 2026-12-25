#!/usr/bin/env bash
#
# tick-phases.test.sh — plugin/scripts/tick-phases.sh splits one tick's own tokens by phase.
#
# THE PROPERTIES:
#   * A MESSAGE TAKES THE PHASE ITS CALLS NAME: one phase classifies it; none is UNKNOWN.
#   * A FILE CALL (Read, Edit, Write, a Bash argument) TAKES ITS FILE'S ROW: a step file its step, a
#     project.md or design.md refine; SCHEMA.md or a task doc adds no phase and, alone, takes the nearest
#     earlier single-phase message's, skipping mixed and UNKNOWN ones.
#   * TWO OR MORE PHASES SPLIT EVENLY, remainder to the first in PHASE_NAMES order, so the sum holds;
#     step-file reads only are entry; --no-split keeps a mixed message UNKNOWN.
#   * A CHILD JOINS ITS OWN Agent CALL'S PHASE; moved.<rule> prints what each rule took out of UNKNOWN.
#   * A HEREDOC BODY RUNS NOTHING, so a quoted `record --idle` neither classifies nor marks idle.
#   * CHILDREN JOIN BY toolUseId: a grandchild sums into its child, a fork's copy of its parent's message counts once; unfinished or unmatched is
#     children_unfound and summed nowhere.
#   * RECONCILIATION NAMES ITS SOURCE: store = phases + children, transcript = phases; a
#     mismatch is printed.
#   * --window counts only this clone's ticks.tsv rows, one transcript per Tick id.
#   * --window prints ticks.tsv tokens per window-day of (to - from) on its `spend` line.
#   * A MESSAGE'S CACHE WRITE MOVES TO THE ONE BEFORE IT, the first's to first_write=, and sum holds;
#     <phase>.cost = tokens + cached / 10, and every line carries format=2.
#   * EVERY scripts/<x>.sh THE PM AND ITS STEP FILES NAME HAS A PHASES ROW, or an exclusion listed here.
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
HEREDOC="tee notes.md <<'EOF'${NL}$S/tick-delta.sh record --idle --tick-id $TICK${NL}EOF"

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
ok "entry: wrapped, quoted lock acquire + digest, counted once" "$(kv "$L" entry.tokens)" $((13 - 10 + 20))
ok "the first message's cache write is first_write, apart"    "$(kv "$L" first_write)" 10
ok "entry cached is the cache reads, apart"            "$(kv "$L" entry.cached)" 100
ok "refine: keyed row, launch, task-doc grep after it, half a split" "$(kv "$L" refine.tokens)" $((35 + 47 + 30))
ok "dispatch-monitor: agent-sessions, escaped space"   "$(kv "$L" dispatch-monitor.tokens)" 71
ok "reflect: bash -x session-sweep after a cd, half a split"   "$(kv "$L" reflect.tokens)" $((83 + 29))
ok "render: quoted record --close on a continued line"        "$(kv "$L" render.tokens)" 95
ok "UNKNOWN: heredoc, text only"                       "$(kv "$L" UNKNOWN.tokens)" $((107 + 10))
ok "moved.write: what the shift took out of UNKNOWN"   "$(kv "$L" moved.write)" $((197 - 117))
ok "cost: tokens + cached / 10"                        "$(kv "$L" entry.cost)/$(kv "$L" UNKNOWN.cost)" $((23 + 10))/$((117 + 170))
ok "the tick line carries format=2"                    "$(kv "$L" format)" 2
ok "turns: distinct message ids, m1 spanning two entries" "$(kv "$L" turns)" 11
ok "phase turns: a split message weighs 1/n in each phase" \
  "$(for n in entry refine dispatch-monitor reflect render UNKNOWN; do printf '%s ' "$(kv "$L" "$n.turns")"; done)" "2 2.5 1 1.5 1 3 "
ok "…and they sum to turns=" "$(for n in entry refine dispatch-monitor reflect render UNKNOWN; do kv "$L" "$n.turns"; done | awk '{ t += $1 } END { print t }')" 11
ok "UNKNOWN cached"                                    "$(kv "$L" UNKNOWN.cached)" 1700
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
ok "an idle tick's calls are entry"                    "$(kv "$L" entry.tokens)/$(kv "$L" first_write)" 16/10

RR_SID="0a1b2c3d-8888-2222-3333-444455556666"
{
  user "Tick id: \`tick-20260101T001500Z-rr01\`"
  msg r1 1 10 2 100 "$(bash_ v1 "$S/resolve-reviewer.sh acme/widgets")"
} > "$D/$RR_SID.jsonl"
L="$(bash "$TP" "$D/$RR_SID.jsonl" --store-dir "$EMPTY")"
ok "step 4's resolve-reviewer.sh is dispatch-monitor, never UNKNOWN" "$(kv "$L" dispatch-monitor.tokens)/$(kv "$L" UNKNOWN.tokens)" 3/0

tool() { jq -nc --arg id "$1" --arg n "$2" --arg f "$3" '{type: "tool_use", id: $id, name: $n, input: {file_path: $f}}'; }
calls() { jq -sc . ; }
F_SID="0a1b2c3d-4444-2222-3333-444455556666"
{
  user "Tick id: \`tick-20260101T004000Z-fi01\`"
  msg f1 0 0 1 0 "$(tool x1 Read /b/.loopd/SCHEMA.md | calls)"
  msg f2 0 0 2 0 "$(bash_ x2 "sed -n 1,20p projects/p/design.md")"
  msg f3 0 0 4 0 "$(tool x3 Edit /b/projects/p/tasks/task-001.md | calls)"
  msg f4 0 0 8 0 "$(tool x4 Read "$S/../skills/tick-steps/step-3-dispatch.md" | calls)"
  msg f5 0 0 16 0 "$(tool x5 Write /b/projects/p/tasks/task-002.md | calls)"
  msg f6 0 0 32 0 "$(tool x6 Edit "$S/../skills/tick-steps/step-8-render.md" | calls)"
  msg f7 0 0 64 0 "$(tool x7 Read /b/projects/p/tasks/task-003.md | calls)"
  msg f8 0 0 128 0 "$(tool x8 Write /b/projects/p/project.md | calls)"
  msg f9 0 0 256 0 "$( { tool x9 Read /b/.loopd/SCHEMA.md; bash_ x10 "$S/tick-lock.sh acquire" | jq -c '.[]'; } | calls)"
  msg f10 0 0 512 0 "$(bash_ x11 "ls -la /b")"
} > "$D/$F_SID.jsonl"
L="$(bash "$TP" "$D/$F_SID.jsonl" --store-dir "$EMPTY")"
ok "a lone SCHEMA read first stays UNKNOWN"             "$(kv "$L" UNKNOWN.tokens)" 1
ok "refine: a sed of design.md, a Write of project.md, a task-doc Edit after" "$(kv "$L" refine.tokens)" $((2 + 4 + 128))
ok "dispatch-monitor: a step-file Read, a task-doc Write after"  "$(kv "$L" dispatch-monitor.tokens)" $((8 + 16))
ok "render: a step-file Edit, a task-doc Read after"     "$(kv "$L" render.tokens)" $((32 + 64))
ok "a SCHEMA read beside a phased call changes nothing; ls after it is nearest" "$(kv "$L" entry.tokens)" $((256 + 512))
ok "moved: file paths, and task docs by the nearest earlier" "$(kv "$L" moved.path)/$(kv "$L" moved.nearest)" $((2 + 32 + 128))/$((4 + 16 + 64 + 512))

M_SID="0a1b2c3d-3333-2222-3333-444455556666"
{
  user "Tick id: \`tick-20260101T005000Z-mx01\`"
  msg g1 0 0 1000 0 "$(bash_ y1 "$S/tick-delta.sh digest")"
  msg g2 0 0 101 7 "$(bash_ y2 "$S/kb-usage.sh && $S/write-snapshot.sh")"
  msg g3 0 0 2000 0 "$(tool y3 Read /b/.loopd/SCHEMA.md | calls)"
  msg g4 0 0 4000 0 "$( { tool y4 Read /p/tick-steps/step-2-refine-drafts.md; tool y5 Read /p/tick-steps/step-5-reflect-merges.md; } | calls)"
  msg g5 0 0 10000 0 "$( { bash_ y6 "$S/check-dispatch.sh /b" | jq -c '.[]'; jq -nc '{type: "tool_use", id: "tu_cat", name: "Agent", input: {subagent_type: "loopd:cataloguer"}}'; } | calls)"
} > "$D/$M_SID.jsonl"
mkdir -p "$D/$M_SID/subagents"
{ user "child"; msg c_m1 0 0 300 0 '[]'; } > "$D/$M_SID/subagents/agent-m1.jsonl"
echo '{"toolUseId": "tu_cat", "finished": true, "spawnDepth": 1}' > "$D/$M_SID/subagents/agent-m1.meta.json"
L="$(bash "$TP" "$D/$M_SID.jsonl" --store-dir "$EMPTY")"
ok "split: odd 101 tokens and 7 cached, remainder to reflect" "$(kv "$L" reflect.tokens)/$(kv "$L" render.tokens)/$(kv "$L" reflect.cached)/$(kv "$L" render.cached)" "$((51 + 5000))/50/4/3"
ok "cost is an integer: cached / 10 rounds down"          "$(kv "$L" reflect.cost)/$(kv "$L" render.cost)" "$((51 + 5000))/50"
ok "a lone SCHEMA read skips the mixed message; step files only is entry" "$(kv "$L" entry.tokens)" $((1000 + 2000 + 4000))
ok "the other half of an Agent message split"            "$(kv "$L" dispatch-monitor.tokens)/$(kv "$L" UNKNOWN.tokens)" 5000/0
ok "a child of a mixed message joins its own Agent call" "$(kv "$L" reflect.children)/$(kv "$L" UNKNOWN.children)" 300/0
ok "the split keeps the sum"                             "$(kv "$L" sum)/$(kv "$L" reconcile)" 17101/ok
ok "moved: split, step files to entry, nearest, child"   "$(kv "$L" moved.split)/$(kv "$L" moved.entry)/$(kv "$L" moved.nearest)/$(kv "$L" moved.agent)" 10101/4000/2000/300
L="$(bash "$TP" "$D/$M_SID.jsonl" --store-dir "$EMPTY" --no-split)"
ok "--no-split keeps both mixed messages UNKNOWN"        "$(kv "$L" UNKNOWN.tokens)/$(kv "$L" UNKNOWN.cached)/$(kv "$L" moved.split)" 10101/7/0
ok "--no-split: the child still joins its Agent call"    "$(kv "$L" reflect.children)/$(kv "$L" entry.tokens)" 300/7000

F_SID="0a1b2c3d-4444-2222-3333-444455556666"
FORK_LAUNCH="$(jq -nc '[{type: "tool_use", id: "tu_fork", name: "Agent", input: {subagent_type: "loopd:cataloguer"}}]')"
{ user "Tick id: \`tick-20260101T006000Z-fk01\`"; msg f1 0 0 500 0 "$FORK_LAUNCH"; } > "$D/$F_SID.jsonl"
mkdir -p "$D/$F_SID/subagents"
{ user "fork"; msg f1 0 0 500 0 "$FORK_LAUNCH"; msg c_f1 0 0 70 0 '[]'; } > "$D/$F_SID/subagents/agent-f1.jsonl"
echo '{"toolUseId": "tu_fork", "finished": true, "isFork": true, "spawnDepth": 1}' > "$D/$F_SID/subagents/agent-f1.meta.json"
jq -nc --arg k "loopd.usage.$F_SID" '{($k): {input: 0, cacheWrite: 0, output: 570, cacheRead: 0, ms: 1, toolErrors: 0, tools: {Agent: 1}}}' > "$ST/loopd_f.json"
L="$(bash "$TP" "$D/$F_SID.jsonl" --store-dir "$ST")"
ok "a fork's copy of the parent's message is not a child's" "$(kv "$L" reflect.children)/$(kv "$L" sum)/$(kv "$L" reconcile)" 70/570/ok
rm -f "$ST/loopd_f.json"

user "no brief here" > "$D/0a1b2c3d-7777-2222-3333-444455556666.jsonl"
ok "no Tick id is UNKNOWN, exit 1"                     "$(bash "$TP" "$D/0a1b2c3d-7777-2222-3333-444455556666.jsonl" >/dev/null; echo $?)" 1

B="$TMP/bundle"; mkdir -p "$B/.loopd/.tick-cost" "$P/-other"
DUP="tick-20260101T002000Z-ef56"
user "Tick id: \`$DUP\`" > "$P/-other/0a1b2c3d-5555-2222-3333-444455556666.jsonl"
user "Tick id: \`$DUP\`" > "$D/0a1b2c3d-6666-2222-3333-444455556666.jsonl"
printf '%s\t1\t1\t1\t%s\t0\tfull\t-\tinput=3 cache_read=900000 cache_write=40 output=27 turns=12 ctx_start=40000 ctx_end=90000\n' "$IDLE_TICK" 2026-01-01T00:15:00Z > "$B/.loopd/.tick-cost/ticks.tsv"
printf '%s\t1\t1\t1\t%s\n' "$TICK" 2026-01-01T00:05:00Z \
  "$DUP" 2026-01-01T00:25:00Z tick-20260101T003000Z-none 2026-01-01T00:35:00Z \
  tick-20251231T000000Z-old0 2025-12-31T00:05:00Z "$TICK" 2026-01-01T00:06:00Z >> "$B/.loopd/.tick-cost/ticks.tsv"
printf 'tick-20260101T004000Z-pass\t0\t0\t0\t2026-01-01T00:45:00Z\t0\tidle\n' >> "$B/.loopd/.tick-cost/ticks.tsv"
W="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY")"
H="$(sed -n 1p <<<"$W")"; F="$(grep '^full ' <<<"$W")"; I="$(grep '^idle ' <<<"$W")"
ok "window: rows in [from, to), each tick once"        "$(kv "$H" ticks)" 5
ok "window: 0 or 2+ transcripts are not covered"       "$(kv "$H" covered)/$(kv "$H" not_covered)" 3/2
ok "window: versions per transcript"                   "$(kv "$H" versions)" 9.9.9:2
ok "window: full and idle apart"                       "$(kv "$F" ticks)/$(kv "$I" ticks)" 1/2
ok "window: an idle pass (tokens 0) is idle, not missed" "$(kv "$I" passes)/$(kv "$F" passes)" 1/0
ok "window: full sum and mean"                         "$(kv "$F" render.tokens)/$(kv "$F" render.tokens_mean)" 95/95
IT="$(kv "$(bash "$TP" "$D/$IDLE_SID.jsonl" --store-dir "$EMPTY")" turns)"
ok "window: turns summed, mean over the ticks that carry it" "$(kv "$F" turns)/$(kv "$F" turns_mean)/$(kv "$I" turns_mean)" "11/11.0/$IT.0"
ok "window: phase turns per full tick, turns per window-day" \
  "$(kv "$F" refine.turns_mean)/$(kv "$F" reflect.turns_mean)/$(kv "$F" turns_per_day)" "2.5/1.5/11.0"
ok "window: cost, first_write and moved.write summed"  "$(kv "$F" UNKNOWN.cost)/$(kv "$F" first_write)/$(kv "$F" moved.write)" 287/10/80
ok "window: idle sum, the pass adding 0"                "$(kv "$I" entry.tokens)" 16
ok "window: sources and mismatches counted"            "$(kv "$F" transcript)/$(kv "$F" mismatch)" 1/0
ok "window: moved tokens summed"                       "$(kv "$F" moved.nearest)/$(kv "$F" moved.split)" 37/49
W="$(bash "$TP" --window 2026-01-01T00:15Z 2026-01-01T00:25Z --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY")"
ok "window: minute bounds are whole minutes, [00:15, 00:25)" "$(kv "$(sed -n 1p <<<"$W")" ticks)/$(kv "$(sed -n 1p <<<"$W")" covered)" 1/1
ok "window: a bad date is a usage error, exit 3"       "$(bash "$TP" --window yesterday 2026-01-02 --bundle "$B" >/dev/null 2>&1; echo $?)" 3

LB="$(cd -P "$B" && pwd -P)"; mkdir -p "$P/-launcher"
lmsg() { jq -nc --arg id "$1" --arg t "$2" --argjson o "$3" '{type: "assistant", timestamp: $t, message: {id: $id, usage: {input_tokens: 1, cache_creation_input_tokens: 0, output_tokens: $o, cache_read_input_tokens: 5}, content: []}}'; }
{ jq -nc --arg b "$LB" '{type: "user", cwd: $b, timestamp: "2026-01-01T00:01:00Z", message: {role: "user", content: "<command-message>loopd:dispatch</command-message>\n<command-name>/loopd:dispatch</command-name>"}}'
  lmsg l1 2026-01-01T00:01:01.500Z 9; lmsg l1 2026-01-01T00:01:02.000Z 9; lmsg l2 2026-01-01T00:11:00Z 20; lmsg l3 2026-01-02T00:01:00Z 400
} > "$P/-launcher/0a1b2c3d-8888-2222-3333-444455556666.jsonl"
{ jq -nc '{type: "user", cwd: "/elsewhere", message: {role: "user", content: "/loopd:dispatch 10m"}}'; lmsg o1 2026-01-01T00:02:00Z 7000; } \
  > "$P/-launcher/0a1b2c3d-9999-2222-3333-444455556666.jsonl"
W="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY")"
ok "window: launcher row, this bundle's /loopd:dispatch session, in-window messages once each" \
  "$(grep '^launcher ' <<<"$W")" "launcher sessions=1 tokens=31 cached=10 cost=32 format=2"
ok "window: every printed line carries format=2"       "$(grep -c ' format=2$' <<<"$W")/$(wc -l <<<"$W" | tr -d ' ')" 8/8

B7="$TMP/b7"; mkdir -p "$B7/.loopd/.tick-cost"
printf '%s\t%s\t1\t1\t%s\t0\tfull\n' tick-20261208T150000Z-in01 44661717 2026-12-08T15:02:25Z \
  tick-20261208T150000Z-in01 5 2026-12-08T16:00:00Z tick-20261210T000000Z-unk1 - 2026-12-10T00:00:00Z \
  tick-20261212T070000Z-to01 999 2026-12-12T07:10:00Z tick-20261204T220000Z-bf01 30628869 2026-12-04T22:54:50Z \
  tick-20261204T220000Z-bf00 777 2026-12-04T22:54:49Z > "$B7/.loopd/.tick-cost/ticks.tsv"
spend() { bash "$TP" --window "$1" "$2" --bundle "$B7" --projects-dir "$EMPTY" --store-dir "$EMPTY" | grep '^spend '; }
ok "spend: tokens per window-day, column 5 in [from, to), each tick once" "$(spend 2026-12-08T15:02:25Z 2026-12-12T07:10:00Z)" \
  "spend rows=2 tokens=44661717 unknown=1 days=3.6719 tokens_per_day=12162999 format=2"
ok "spend: the before window" "$(spend 2026-12-04T22:54:50Z 2026-12-08T15:02:25Z)" \
  "spend rows=1 tokens=30628869 unknown=0 days=3.6719 tokens_per_day=8341348 format=2"
ok "spend: date bounds are midnight UTC" "$(spend 2026-12-10 2026-12-11)" "spend rows=1 tokens=0 unknown=1 days=1.0000 tokens_per_day=0 format=2"
ok "spend: an empty window has no rate" "$(spend 2026-12-10 2026-12-10)" "spend rows=0 tokens=0 unknown=0 days=0.0000 tokens_per_day=- format=2"

B8="$TMP/b8"; mkdir -p "$B8/.loopd/.tick-cost"
{ printf 'tick-20261210T000000Z-old0\t100\t1\t1\t2026-12-10T00:00:00Z\t0\tfull\trc=1 · DELTA: the fingerprint moved —\n'
  printf 'tick-20261210T010000Z-old1\t200\t1\t1\t2026-12-10T01:00:00Z\t0\tfull\trc=1 · DELTA: the fingerprint moved —\tversion=4.33.0\n'
  printf 'tick-20261210T020000Z-new0\t30\t1\t1\t2026-12-10T02:00:00Z\t0\tfull\trc=1 · DELTA: the fingerprint moved — head,task · full tick owed: x\tinput=1\tversion=4.34.0\n'
  printf 'tick-20261210T030000Z-new1\t4\t1\t1\t2026-12-10T03:00:00Z\t0\tfull\trc=1 · DELTA: the fingerprint moved — head\tversion=4.34.0\n'
  printf 'tick-20261210T040000Z-othr\t5\t1\t1\t2026-12-10T04:00:00Z\t0\tfull\trc=1 · DELTA: refine owed x\tversion=4.34.0\n'
  printf 'tick-20261210T050000Z-none\t6\t1\t1\t2026-12-10T05:00:00Z\t0\tfull\tversion=4.34.0\n'; } > "$B8/.loopd/.tick-cost/ticks.tsv"
fpk() { bash "$TP" --window "$1" "$2" --bundle "$B8" --projects-dir "$EMPTY" --store-dir "$EMPTY" | grep '^fingerprint '; }
ok "fingerprint: spawns by key; pre-key rows, with or without version=, are unknown" "$(fpk 2026-12-10 2026-12-11 | tr '\n' '|')" \
  "fingerprint key=head spawns=1 tokens=4 format=2|fingerprint key=head,task spawns=1 tokens=30 format=2|fingerprint key=unknown spawns=2 tokens=300 format=2|"
ok "fingerprint: an empty window still prints unknown=0" "$(fpk 2026-12-11 2026-12-12)" "fingerprint key=unknown spawns=0 tokens=0 format=2"

B6="$TMP/b6"; P6="$TMP/p6"; mkdir -p "$B6/.loopd/.tick-cost" "$B6/.loopd/log" "$P6/-work"
{ printf '* TICK 2026-01-01T00:10:00Z by x close: idle work · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0\n'
  printf '* TICK 2026-01-01T00:20:00Z by x close: did · facts: dispatched=1 [p/task-1] done=0 cancelled=0 merged=0 (tick 0, attribution unknown 0) refined=0 · usage tokens=5 tools=2 ms=1\n'
  printf '* TICK 2026-01-01T00:30:00Z by x close: lost · facts: dispatched=unknown done=unknown cancelled=unknown merged=unknown refined=unknown\n'
  printf '* TICK 2026-01-01T00:40:00Z by x close: no facts here\n'
  printf '* TICK 2025-12-31T00:10:00Z by x close: earlier · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0\n'
} > "$B6/.loopd/log/2026-01.md"
mt() { { user "Tick id: \`$1\`"; jq -nc --arg m "$2" '{type: "assistant", message: {id: "m1", model: $m, usage: {input_tokens: 1}, content: []}}'; } > "$P6/-work/0a1b2c3d-$3-2222-3333-444455556666.jsonl"; }
mt tick-20260101T000100Z-ma01 claude-test-1 d001; mt tick-20260101T000200Z-ma02 claude-test-1 d002
mt tick-20260101T000300Z-ma03 claude-test-1 d003; mt tick-20260101T000400Z-mb01 claude-test-2 d004
mt tick-20260101T000500Z-mb02 claude-test-2 d005
printf '%s\t%s\t%s\t1\t2026-01-01T00:%s:00Z\t0\t%s\n' tick-20260101T000100Z-ma01 100 10 01 full \
  tick-20260101T000200Z-ma02 300 30 02 full tick-20260101T000300Z-ma03 200 20 03 full \
  tick-20260101T000400Z-mb01 40 4 04 full tick-20260101T000500Z-mb02 5000 500 05 idle \
  tick-20260101T000600Z-none 7 1 06 full > "$B6/.loopd/.tick-cost/ticks.tsv"
W="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B6" --projects-dir "$P6" --store-dir "$EMPTY")"
ok "skip: closes with numeric facts in the window, and the all-zero ones" "$(grep '^skip ' <<<"$W")" "skip full_facts=2 all_zero=1 format=2"
ok "model: median tokens and tool calls of full rows, by the transcript's model" "$(grep '^model claude-test-1 ' <<<"$W")" \
  "model claude-test-1 full=3 tokens_median=200 tools_median=20 format=2"
ok "model: an idle row is left out" "$(grep '^model claude-test-2 ' <<<"$W")" "model claude-test-2 full=1 tokens_median=40 tools_median=4 format=2"
ok "model: a full row with no transcript is unknown" "$(grep '^model unknown ' <<<"$W")" "model unknown full=1 tokens_median=7 tools_median=1 format=2"
M1="$(grep '^model ' <<<"$W")"
awk -F'\t' -v OFS='\t' 'NR == 1 { $8 = "-" } NR == 2 { $8 = "rc=1"; $9 = "input=3 turns=2" } NR == 3 || NR == 4 { $(NF + 1) = "version=4.33.0" } 1' \
  "$B6/.loopd/.tick-cost/ticks.tsv" > "$TMP/mixed.tsv" && mv "$TMP/mixed.tsv" "$B6/.loopd/.tick-cost/ticks.tsv"
W="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B6" --projects-dir "$P6" --store-dir "$EMPTY")"
ok "model: 8- and 9-column rows mixed with version-tagged ones and 7-column ones give the same medians" "$(grep '^model ' <<<"$W")" "$M1"

ROWS_SID="0a1b2c3d-aaaa-2222-3333-444455556666"
row_case() { # <command> <phase it lands in, after a render message>
  { user "Tick id: \`tick-20260101T006000Z-rw01\`"
    msg n1 0 0 1 0 "$(bash_ n1 "$S/write-snapshot.sh")"
    msg n2 0 0 1000 0 "$(bash_ n2 "$1")"; } > "$D/$ROWS_SID.jsonl"
  L="$(bash "$TP" "$D/$ROWS_SID.jsonl" --store-dir "$EMPTY")"
  if [ "$2" = render ]; then w=1001; else w=1000; fi
  ok "row: $(cut -c1-48 <<<"${1#"$S/"}") is $2" "$(kv "$L" "$2.tokens")" "$w"
}
row_case "$S/ledger-fold.sh pull /b origin main" render
row_case "$S/resolve-autonomy.sh --bundle /b"    render
row_case "$S/validate-bundle.sh /b"              render
row_case "$S/role-signature.sh project-manager --instance /b" render
row_case "sed -n 1,9p notes.txt"                  render
row_case "cat notes.txt"                          render
row_case "ls -la /b"                              render
row_case "grep -n x notes.txt"                    render
row_case "git show HEAD:notes.txt"                render
row_case "git log -1 --oneline"                   render
row_case "git status --short"                     UNKNOWN
row_case "$S/refactor-backlog.sh add --repo a/b --path p --what w --why y --by plan-architect" refine
row_case "$S/refactor-backlog.sh add --repo a/b --path p --what w --why y --by code-architect" dispatch-monitor
row_case "$S/refactor-backlog.sh list"            UNKNOWN
row_case "$S/question-dedupe.sh /b/t.md e"        refine
row_case "$S/well-specified.sh /b/t.md"           refine
row_case "/c/loopd-yolo/9/scripts/yolo-promote.sh --core /c/loopd/9 /b/t.md" refine
row_case "$S/pr-state-check.sh /b/t.md u"         dispatch-monitor
row_case "$S/tick-idle.sh --tick-id t"            entry
row_case "$S/merge-line.sh u h"                   render
row_case "$S/tick-outcome.sh --tick t"            render

EXCLUDED="tick-reap.sh"
TABLE="$(sed -n "/^PHASES='/,/^'/p" "$TP")"
named="$(cat "$REPO/plugin/agents/project-manager.md" "$REPO"/plugin/tick-steps/*.md | grep -oE 'scripts/[A-Za-z0-9_.-]+\.sh' | sed 's#scripts/##' | sort -u)"
missing="$(while read -r x; do awk -v x="$x" '$2 == x { f = 1 } END { exit !f }' <<<"$TABLE" || grep -qxF "$x" <<<"$EXCLUDED" || echo "$x"; done <<<"$named")"
ok "every script the PM and step files name has a row or exclusion" "${missing:-none}" none
ok "an exclusion is still named, so it is not stale"    "$(grep -cxF "$EXCLUDED" <<<"$named")" 1
ok "no new path: row (no wildcard for read-only commands)" "$(awk '$2 ~ /^path:/' <<<"$TABLE" | wc -l | tr -d ' ')" 3

WS_SID="0a1b2c3d-bbbb-2222-3333-444455556666"
{
  user "Tick id: \`tick-20260101T007000Z-ws01\`"
  msg s1 0 100 1 0 "$(bash_ s1 "$S/tick-delta.sh digest")"
  msg s2 0 30 2 0 "$(bash_ s2 "$S/kb-usage.sh && $S/write-snapshot.sh")"
  msg s3 0 11 2 0 '[{"type": "text", "text": "think"}]'
  msg s4 0 7 3 0 "$(bash_ s4 "$S/check-dispatch.sh /b")"
} > "$D/$WS_SID.jsonl"
L="$(bash "$TP" "$D/$WS_SID.jsonl" --store-dir "$EMPTY")"
ok "write shift: the next write lands on the previous phase" "$(kv "$L" entry.tokens)/$(kv "$L" dispatch-monitor.tokens)" $((101 - 100 + 30))/$((10 - 7))
ok "write shift: a split previous divides it with share()" "$(kv "$L" reflect.tokens)/$(kv "$L" render.tokens)" 7/6
ok "write shift: an UNKNOWN previous keeps it UNKNOWN"   "$(kv "$L" UNKNOWN.tokens)/$(kv "$L" moved.write)" $((13 - 11 + 7))/4
ok "write shift: first_write apart, sum holds"           "$(kv "$L" first_write)/$(kv "$L" sum)" 100/156

BEFORE="$TMP/before"; mkdir -p "$BEFORE"
if git -C "$REPO" archive f5c1f865 plugin/scripts 2>/dev/null | tar -x -C "$BEFORE" 2>/dev/null; then
  OLD="$BEFORE/plugin/scripts/tick-phases.sh"
  for st in "$ST" "$EMPTY"; do
    ok "sum is identical with and without the shift ($(basename "$st"))" \
      "$(kv "$(bash "$TP" "$D/$SID.jsonl" --store-dir "$st")" sum)" "$(kv "$(bash "$OLD" "$D/$SID.jsonl" --store-dir "$st")" sum)"
  done
  NEWF="$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY" | grep '^full ')"
  OLDF="$(bash "$OLD" --window 2026-01-01 2026-01-02 --bundle "$B" --projects-dir "$P" --store-dir "$EMPTY" | grep '^full ')"
  ok "mismatch= and none= do not rise on the same fixture" "$(kv "$NEWF" mismatch)/$(kv "$NEWF" none)" "$(kv "$OLDF" mismatch)/$(kv "$OLDF" none)"

  B5="$TMP/b5"; P5="$TMP/p5"; mkdir -p "$B5/.loopd/.tick-cost" "$P5/-work"
  {
    user "Tick id: \`tick-20260101T008000Z-sh01\`"
    msg h1 1 0 99 1000 "$(bash_ h1 "$S/tick-delta.sh digest")"
    msg h2 0 50 50 2000 "$(bash_ h2 "$S/resolve-autonomy.sh --bundle /b")"
    msg h3 0 0 100 3000 "$(bash_ h3 "sed -n 1,9p notes.txt")"
    msg h4 0 0 100 0 "$(bash_ h4 "$S/check-dispatch.sh /b")"
    msg h5 0 100 100 1000 '[{"type": "text", "text": "report"}]'
  } > "$P5/-work/0a1b2c3d-cccc-2222-3333-444455556666.jsonl"
  printf 'tick-20260101T008000Z-sh01\t1\t1\t1\t2026-01-01T00:50:00Z\n' > "$B5/.loopd/.tick-cost/ticks.tsv"
  share_before="$(bash "$OLD" --window 2026-01-01 2026-01-02 --bundle "$B5" --projects-dir "$P5" --store-dir "$EMPTY" | grep '^full ' \
    | tr ' ' '\n' | awk -F= '$1 ~ /\.(tokens|cached)$/ { split($1, k, "."); c[k[1]] += ($1 ~ /tokens$/ ? $2 : int($2 / 10)) }
        END { for (p in c) t += c[p]; printf "%.1f", 100 * c["UNKNOWN"] / t }')"
  share_after="$(kv "$(bash "$TP" --window 2026-01-01 2026-01-02 --bundle "$B5" --projects-dir "$P5" --store-dir "$EMPTY" | grep '^full ')" unknown_share)"
  ok "UNKNOWN cost share: f5c1f865 script, then this one" "$share_before/$share_after" "$(awk 'BEGIN { printf "%.1f/%.1f", 100 * 1000 / 1300, 100 * 200 / 1300 }')"
else
  ok "f5c1f865 is in the clone (CI checks out fetch-depth 0)" missing present
fi

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
