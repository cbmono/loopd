#!/usr/bin/env bash
#
# tick-bg-session.test.sh — the dispatch tick as a detached `claude --bg` session.
# tick-spawn.sh: the spawn line, the template-built brief (today's guardrails verbatim, the
# single-quoted form byte for byte) and the session recorded on the lock. tick-reap.sh: the
# lock released only on a committed close for the minted id, a dead or vanished tick closed
# by the reaper, BLOCKED reported as such, the --wait form, the COST: footer from the ended
# session's transcript, and Needs-you from AWAITING.md, never the transcript. Offline: a stub
# `claude` answers `--bg`, `agents` and `stop`. Reasoning: tick-as-bg-session/task-002.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$(dirname "$0")/tools/plugin-name.sh"
SC="$REPO/plugin/scripts"
SKILL="$REPO/plugin/skills/dispatch/SKILL.md"
PM="$REPO/plugin/agents/project-manager.md"
FIX="$REPO/tests/fixtures/tick-brief/guardrails-2026-10-29.txt"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickbg.XXXXXX")" || { echo "tick-bg-session.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

ST="$TMP/st"; mkdir -p "$TMP/bin" "$ST"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  agents) cat "$ST/agents.json" ;;
  stop)   echo "$2" >> "$ST/stopped" ;;
  --bg)   pwd -P > "$ST/cwd"; n=$#; args=("$@")
          printf '%s ' "${args[@]:0:n-1}" | sed 's/ $//' > "$ST/flags"
          printf '%s' "${args[n-1]}" > "$ST/brief"
          [ -f "$ST/fail-spawn" ] && exit 1
          echo "backgrounded · 1234abcd" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export ST PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cfg"
export CONTROL_PLANE_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
SID="1234abcd-0000-4000-8000-00000000000a"
state() { # <state|none|garbage>
  case "$1" in
    none) echo '[]' ;; garbage) echo 'not json' ;;
    *) printf '[{"id":"1234abcd","sessionId":"%s","state":"%s"%s}]\n' "$SID" "$1" \
         "${STATUS:+,\"status\":\"$STATUS\"}" ;;
  esac > "$ST/agents.json"
  # The job record a BLOCKED verdict needs: this state, nothing in flight (tick-reap-children).
  mkdir -p "$CLAUDE_CONFIG_DIR/jobs/1234abcd"
  printf '{"state":"%s","inFlight":{"tasks":0,"queued":0}}\n' "$1" > "$CLAUDE_CONFIG_DIR/jobs/1234abcd/state.json"
}

mkdir -p "$CLAUDE_CONFIG_DIR/projects/p"
cat > "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl" <<'JSONL'
{"type":"assistant","timestamp":"2026-10-29T10:00:00Z","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"output_tokens":30,"cache_read_input_tokens":5},"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}},{"type":"text","text":"TRANSCRIPT-SENTINEL"}]}}
{"type":"assistant","timestamp":"2026-10-29T10:01:00Z","message":{"id":"m2","usage":{"input_tokens":1,"cache_creation_input_tokens":2,"output_tokens":3,"cache_read_input_tokens":0},"content":[]}}
JSONL

n=0
bundle() { # [effort] -> B: a fresh git bundle with a ledger, an AWAITING.md and a config
  n=$((n+1)); local b="$TMP/b$n"
  mkdir -p "$b/.loopd"
  local eff=""; [ -n "${1:-}" ] && eff=', "roleEffort": { "project-manager": "'"$1"'" }'
  printf '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" }%s }\n' "$eff" > "$b/instance.config.json"
  printf '# Log\n\n* TICK 2026-10-29T09:00:00Z by someone close: an older tick\n' > "$b/.loopd/log.md"
  printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n/.loopd/AWAITING.md\n' > "$b/.gitignore"
  printf '# Awaiting you\n\n## 🔴 Awaiting you (2)\n* answer task-007\n* merge #12\n\n## Later\n* not this\n' > "$b/.loopd/AWAITING.md"
  { git -C "$b" init -q && git -C "$b" add -A && git -C "$b" -c user.name=t -c user.email=t@example.com commit -qm init; } >/dev/null 2>&1
  B="$b"
}
commit() { { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@example.com commit -qm tick; } >/dev/null 2>&1; }
spawned() { # [effort] -> a bundle whose lock holds a spawned tick; sets B ID
  bundle "${1:-}"; ID="$(bash "$SC/tick-lock.sh" mint)"; state working; rm -f "$ST/fail-spawn" "$ST/stopped"
  bash "$SC/tick-lock.sh" acquire --instance "$B" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
    && bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --gap 10m >/dev/null 2>&1
}
reap() { OUT="$(bash "$SC/tick-reap.sh" --instance "$B" "$@" 2>&1)"; RC=$?; }
locked() { [ -e "$B/.loopd/.tick-lock" ] && echo yes || echo no; }
TS=2026-10-29T10:00:00Z

echo "== criterion 1: the launcher spawns no Agent-tool tick =="
ok "SKILL.md has no subagent_type: loopd:project-manager" "$(grep -c 'subagent_type: loopd:project-manager' "$SKILL" | tr -d ' ')" 0
ok "…and grants no Agent tool" "$(sed -n '/^allowed-tools:/p' "$SKILL" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | grep -cx Agent | tr -d ' ')" 0
ok "…and names tick-spawn.sh as the spawn" "$(has "$(cat "$SKILL")" 'scripts/tick-spawn.sh --tick <id>')" yes

echo "== tick-spawn.sh: the spawn line and the record =="
spawned high
ok "spawn exits 0" "$?" 0
ok "flags: --bg --agent ${PN}:project-manager --permission-mode auto --model --effort" "$(cat "$ST/flags")" \
   "--bg --agent ${PN}:project-manager --permission-mode auto --model opus --effort high --settings {\"worktree\":{\"bgIsolation\":\"none\"}}"
ok "no listing flag: --strict-mcp-config and --disable-slash-commands measured 0 saved (task-014)" \
   "$(has "$(cat "$ST/flags")" '--strict-mcp-config')/$(has "$(cat "$ST/flags")" '--disable-slash-commands')" no/no
ok "--print shows that spawn line" \
   "$(bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --print 2>/dev/null | sed -n "1s/^cd [^ ]* && claude \([^']*'[^']*'\) '.*/\1/p")" "$(sed "s/--settings \(.*\)/--settings '\1'/" "$ST/flags")"
ok "--print quotes the settings literal, directly before the brief" \
   "$(bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --print 2>/dev/null | grep -c -- "--effort high --settings '{\"worktree\":{\"bgIsolation\":\"none\"}}' '" | tr -d ' ')" 1
ok "it runs in the bundle root" "$(cat "$ST/cwd")" "$B"
ok "the lock records the full session id" "$(grep -c "^session: $SID\$" "$B/.loopd/.tick-lock" | tr -d ' ')" 1
spawned
ok "no roleEffort ⇒ no --effort flag" "$(has "$(cat "$ST/flags")" '--effort')" no

echo "== criterion 2: the brief is the template, guardrails verbatim =="
BRIEF="$(cat "$ST/brief")"
ok "the brief carries the minted id" "$(has "$BRIEF" "--claimant $ID")" yes
ok "…in the ledger line it asks for" "$(has "$BRIEF" "open: $ID · <what you are about to do>")" yes
ok "…and the gap" "$(has "$BRIEF" 'Gap: `10m`')" yes
ok "no placeholder left" "$(has "$BRIEF" '{{')" no
missing=0; lines=0
while IFS= read -r l; do
  [ -n "${l// /}" ] || continue; lines=$((lines+1))
  grep -qxF -- "$l" <<<"$BRIEF" || { missing=$((missing+1)); echo "    missing: $l"; }
done < "$FIX"
ok "the fixture holds today's guardrails" "$([ "$lines" -ge 60 ] && echo yes || echo no)" yes
ok "every guardrail line appears verbatim" "$missing" 0
cp "$ST/brief" "$TMP/real-brief"
bash -c "$(bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --print 2>/dev/null)" >/dev/null
ok "the single-quoted --print form reaches claude byte for byte" "$(cmp -s "$ST/brief" "$TMP/real-brief" && echo yes || echo no)" yes
rm -f "$ST/brief"
bash -c "$(bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --print 2>/dev/null | sed "s/'\\\\''/'/g; s/}}' '/}}' \"/; s/' < \/dev\/null/\" < \/dev\/null/")" >/dev/null 2>&1
ok "…the double-quoted form still reaches claude, so the check is not vacuous" "$([ -s "$ST/brief" ] && echo yes || echo no)" yes
ok "…while a double-quoted form does not (non-vacuity)" "$(cmp -s "$ST/brief" "$TMP/real-brief" && echo same || echo differs)" differs
bundle; bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --dry-run --print 2>/dev/null > "$TMP/dry"
ok "--dry-run: the brief says DRY RUN" "$(has "$(cat "$TMP/dry")" 'Mode: DRY RUN — do steps 1–2')" yes
ok "…spawn no role agent and modify no target repo" "$(has "$(cat "$TMP/dry")" 'spawn no role agent and modify no target repo')" yes
ok "…and never LIVE" "$(has "$(cat "$TMP/dry")" 'Mode: LIVE')" no

echo "== tick-spawn.sh refusals =="
bundle; rm -f "$ST/brief"
bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" >/dev/null 2>&1
ok "no lock minted for the id ⇒ exit 3" "$?" 3
ok "…and nothing spawned" "$([ -e "$ST/brief" ] && echo yes || echo no)" no
bash "$SC/tick-lock.sh" acquire --instance "$B" --claimant "$ID"; touch "$ST/fail-spawn"
bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" >/dev/null 2>&1
ok "a spawn that fails ⇒ exit 1" "$?" 1
ok "…and the lock is released" "$(locked)" no
rm -f "$ST/fail-spawn"
bundle; printf '{ "roleTiers": { "project-manager": "light" }, "models": { "light": "haiku" } }\n' > "$B/instance.config.json"
bash "$SC/tick-lock.sh" acquire --instance "$B" --claimant "$ID"
bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" >/dev/null 2>&1
ok "a tick resolved to haiku is refused" "$?" 3

echo "== tick-reap.sh: nothing to reap =="
bundle; reap
ok "no lock ⇒ exit 0, silent" "$RC:$OUT" "0:"
bash "$SC/tick-lock.sh" acquire --instance "$B" --claimant "$ID"; reap
ok "a lock with no session (an Agent-tool tick) ⇒ exit 0, untouched" "$RC:$(locked)" "0:yes"

echo "== criterion 5 (D4): a live tick keeps the lock; the fire is dropped =="
spawned; printf '* TICK %s by me open: %s · dispatching\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
reap
ok "open entry, session working ⇒ exit 1" "$RC" 1
ok "…one report line" "$(printf '%s\n' "$OUT" | grep -c . | tr -d ' ')" 1
ok "…naming the dropped fire" "$(has "$OUT" 'nothing to dispatch this pass')" yes
ok "…and the lock is kept" "$(locked)" yes
printf '* TICK %s by me close: dispatched task-001\n' "$TS" >> "$B/.loopd/log.md"; state done; reap
ok "a close on disk, not committed, session done ⇒ released (it ended)" "$RC:$(locked)" "0:no"
spawned; printf '* TICK %s by me open: %s · x\n* TICK %s by me close: y\n' "$TS" "$ID" "$TS" >> "$B/.loopd/log.md"; reap
ok "an uncommitted close while the session works ⇒ held" "$RC:$(locked)" "1:yes"
commit "$B"; reap
ok "a committed close while the session works ⇒ held, still finishing" "$RC:$(has "$OUT" 'still finishing')" "1:yes"
STATUS=busy state working; reap
ok "…and while its turn is still running ⇒ held" "$RC:$(locked)" "1:yes"
rm -f "$ST/stopped"; STATUS=idle state working; reap
ok "a committed close, turn over (status idle) ⇒ reaped" "$RC:$(locked)" "0:no"
ok "…and the idle session is stopped, not left an hour" "$(cat "$ST/stopped" 2>/dev/null)" 1234abcd
ok "…and the report says why" "$(has "$OUT" "session 1234abcd idle-after-close")" yes
spawned; printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
STATUS=idle state working; reap
ok "an OPEN entry, turn idle ⇒ held: only a committed close frees it" "$RC:$(locked):$(cat "$ST/stopped" 2>/dev/null)" "1:yes:"
# Back to a committed close with the session working, for the section below.
spawned; printf '* TICK %s by me open: %s · x\n* TICK %s by me close: y\n' "$TS" "$ID" "$TS" >> "$B/.loopd/log.md"; commit "$B"

echo "== criterion 4 + 9: a committed close is reaped, Needs-you and COST printed =="
state done; reap
ok "committed close, session done ⇒ exit 0" "$RC" 0
ok "…the lock is released" "$(locked)" no
ok "…the report names the minted tick" "$(has "$OUT" "reaped: $ID · closed")" yes
ok "…prints that entry's close line verbatim" "$(has "$OUT" "* TICK $TS by me close: y")" yes
ok "…Needs-you from AWAITING.md" "$(has "$OUT" $'ℹ️ **Needs you:**\n- answer task-007\n- merge #12')" yes
ok "…stopping at the next heading" "$(has "$OUT" 'not this')" no
ok "…the COST: footer from the ended session's transcript" "$(printf '%s\n' "$OUT" | tail -1)" "COST: usage tokens=66 tools=1 ms=60000 input=11 cache_read=5 cache_write=22 output=33 turns=2 ctx_start=35 ctx_end=3"
ok "…and nothing of the transcript itself" "$(has "$OUT" 'TRANSCRIPT-SENTINEL')" no
bash "$SC/tick-lock.sh" acquire --instance "$B" --as loop --claimant "$(bash "$SC/tick-lock.sh" mint)"
ok "…so the same fire's acquire succeeds" "$?" 0
spawned; printf '* TICK %s by me idle — fingerprint unchanged (tick-delta) · %s\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
state blocked; reap
ok "a committed idle line with the id ⇒ reaped" "$RC:$(locked)" "0:no"
ok "…and a blocked finished turn is stopped" "$(cat "$ST/stopped" 2>/dev/null)" 1234abcd
mv "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl" "$TMP/t.jsonl"
spawned; printf '* TICK %s by me idle — fingerprint unchanged (tick-delta) · %s\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"; state done; reap
ok "no transcript ⇒ no COST: line at all" "$(has "$OUT" 'COST:')" no
mv "$TMP/t.jsonl" "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl"

echo "== --quiet (cron, interval /loop): one summary line, Needs-you only when changed =="
again() { ID="$(bash "$SC/tick-lock.sh" mint)"; state working
  bash "$SC/tick-lock.sh" acquire --instance "$B" --as loop --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
    && bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --gap 10m >/dev/null 2>&1; }
closes() { printf '* TICK %s by me open: %s · x\n* TICK %s by me close: %s\n' "$TS" "$ID" "$TS" "$1" >> "$B/.loopd/log.md"; commit "$B"; state done; }
lines() { printf '%s\n' "$OUT" | grep -c . | tr -d ' '; }
D=" input=11 cache_read=5 cache_write=22 output=33 turns=2 ctx_start=35 ctx_end=3"
COST="COST: usage tokens=66 tools=1 ms=60000 input=11 cache_read=5 cache_write=22 output=33 turns=2 ctx_start=35 ctx_end=3"
spawned; closes "dispatched task-009"; reap
ok "no --quiet ⇒ the full output: reaped line with the session" "$(has "$OUT" "reaped: $ID · closed · session 1234abcd done")" yes
ok "…the close line, Needs-you and COST each printed" "$(has "$OUT" "close: dispatched task-009"):$(has "$OUT" 'Needs you:'):$(has "$OUT" "$COST")" "yes:yes:yes"
again; closes "dispatched task-010"; reap --quiet
ok "a full tick, Needs-you unchanged since that print ⇒ exactly one line" "$RC:$(lines)" "0:1"
ok "…tick id, full, COST folded in as one token" "$OUT" "reaped: $ID · full · $COST"
ok "…the close line not printed" "$(has "$OUT" 'dispatched task-010')" no
ok "…but in the ledger exactly as written" "$(grep -c "^\* TICK $TS by me close: dispatched task-010\$" "$B/.loopd/log.md" | tr -d ' ')" 1
ok "…the lock released as without --quiet" "$(locked)" no
ok "…and its ticks.tsv row appended" "$(grep -c "^$ID	66	1	60000	" "$B/.loopd/.tick-cost/ticks.tsv" | tr -d ' ')" 1
ok "…why written as - before the breakdown column when the lock carried no check: line" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f8,9)" "-	${D# }"
again; printf 'check: rc=1 · DELTA:\tx\n' >> "$B/.loopd/.tick-lock"; closes "y"; reap --quiet
ok "a lock check: line ⇒ the row's eighth column, tabs flattened" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f8)" "rc=1 · DELTA: x"
ok "…and the breakdown its ninth" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f9)" "${D# }"
again; printf 'check: rc=1 · DELTA: the fingerprint moved — head,task\n' >> "$B/.loopd/.tick-lock"; closes "z"; reap --quiet
ok "a moved fingerprint's key reads back from the eighth column" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f8)" "rc=1 · DELTA: the fingerprint moved — head,task"
echo "== a long tick like tick-20261211T131125Z-6957: cache reads reported apart, not inside tokens =="
mv "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl" "$TMP/t.jsonl"
awk 'BEGIN { for (i = 1; i <= 104; i++) {
    ts = i == 104 ? "2026-12-11T13:41:25Z" : "2026-12-11T13:11:25Z"; cw = i == 104 ? 5900 : 1000
    tu = i <= 77 ? "{\"type\":\"tool_use\",\"id\":\"lt" i "\",\"name\":\"Bash\",\"input\":{}}" : ""
    printf "{\"type\":\"assistant\",\"timestamp\":\"%s\",\"message\":{\"id\":\"lm%d\",\"usage\":{\"input_tokens\":2,\"cache_creation_input_tokens\":%d,\"cache_read_input_tokens\":%d,\"output_tokens\":500},\"content\":[%s]}}\n", ts, i, cw, 100000 + 75 * (i - 1), tu } }' \
  > "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl"
again; closes "y"; reap --quiet
LONG="COST: usage tokens=161108 tools=77 ms=1800000 input=208 cache_read=10801700 cache_write=108900 output=52000 turns=104 ctx_start=101002 ctx_end=113627"
ok "tokens=161108 over 77 calls, as that tick reported" "$(has "$OUT" 'tokens=161108 tools=77 ')" yes
ok "…and the COST token names each kind apart, turns and context" "$OUT" "reaped: $ID · full · $LONG"
ok "…tokens never swallows the cache reads (161108 + 10801700)" "$(has "$OUT" 'tokens=10962808')" no
ok "…ticks.tsv column 2 is still tokens, the breakdown trails" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f2,9 | tr '\t' '|')" "161108|${LONG#* ms=1800000 }"
mv "$TMP/t.jsonl" "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl"
echo "== usage store on: tokens from the store, the breakdown from the tick's own transcript =="
mkdir -p "$CLAUDE_CONFIG_DIR/plugins/store"
printf '{"loopd.usage.%s":{"input":100,"cacheWrite":200,"output":700,"cacheRead":9,"ms":5,"toolErrors":0,"tools":{"Bash":2}}}\n' "$SID" > "$CLAUDE_CONFIG_DIR/plugins/store/loopd_t.json"
mkdir -p "$CLAUDE_CONFIG_DIR/projects/p/$SID/subagents"
printf '%s\n' '{"type":"assistant","message":{"id":"kid1","usage":{"input_tokens":89,"cache_creation_input_tokens":178,"cache_read_input_tokens":4,"output_tokens":667},"content":[]}}' \
  > "$CLAUDE_CONFIG_DIR/projects/p/$SID/subagents/agent-k1.jsonl"
again; closes "y"; reap --quiet
ok "store-on reap: store tokens, transcript breakdown, each labelled" "$OUT" "reaped: $ID · full · COST: usage tokens=1000 tools=2 ms=5$D children=934"
ok "…column 2 the store's tokens, column 9 the breakdown plus children" "$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv" | cut -f2,9 | tr '\t' '|')" "1000|${D# } children=934"
rm -rf "$CLAUDE_CONFIG_DIR/plugins/store" "$CLAUDE_CONFIG_DIR/projects/p/$SID"
again; bash "$SC/tick-delta.sh" record --idle --instance "$B" --tick-id "$ID" >/dev/null; commit "$B"; state done; reap --quiet
ok "an idle close ⇒ the verdict reads idle" "$OUT" "reaped: $ID · idle · $COST"
printf '# Awaiting you\n\n## 🔴 Awaiting you (1)\n* merge #13\n' > "$B/.loopd/AWAITING.md"
again; closes "y"; reap --quiet
ok "changed rows ⇒ the block prints in full" "$OUT" "reaped: $ID · full · $COST"$'\nℹ️ **Needs you:**\n- merge #13'
again; closes "y"; reap --quiet
ok "…and the next fire, rows unchanged, prints one line" "$(lines)" 1
printf '# Awaiting you\n\n## 🔴 Awaiting you (0)\n\n## Later\n* not this\n' > "$B/.loopd/AWAITING.md"
again; closes "y"; reap --quiet
ok "rows going to none ⇒ one line saying nothing needs you" "$(printf '%s\n' "$OUT" | sed 1d)" "Nothing needs you."
again; closes "y"; reap --quiet
ok "…said once, not every fire" "$(lines)" 1
printf '# Awaiting you\n\n## 🔴 Awaiting you (1)\n* answer task-011\n' > "$B/.loopd/AWAITING.md"
again; closes "y"; reap
ok "a full print (once) shows the new rows" "$(has "$OUT" $'ℹ️ **Needs you:**\n- answer task-011')" yes
again; closes "y"; reap --quiet
ok "…and updates the hash: the next quiet fire prints one line" "$(lines)" 1
printf '# Awaiting you\n\n## 🔴 Awaiting you (2)\n* ✅ **prom** #12 — [T](/projects/p/tasks/t.md) · refined\n* 👀 **review** #4 — [P](/projects/p/project.md) · D1: x\n' > "$B/.loopd/AWAITING.md"
again; closes "y"; reap
ok "rows with stored ids print under them (- #<id>), each with its reply" \
   "$(has "$OUT" $'ℹ️ **Needs you:**\n- #12 ✅ **prom** — [T](/projects/p/tasks/t.md) · refined `prom 12`\n- #4 👀 **review** — [P](/projects/p/project.md) · D1: x `ok 4`')" yes
MH=0123456789abcdef0123456789abcdef01234567
printf '#!/bin/sh\necho "%s OPEN true false false main main 0"\n' "$MH" > "$TMP/bin/gh"; chmod +x "$TMP/bin/gh"
printf '# Awaiting you\n\n## 🔴 Awaiting you (1)\n* 🔀 **merge** #7 — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) · head %s\n  > criteria: 1 ✗\n' "$MH" > "$B/.loopd/AWAITING.md"
again; closes "y"; reap
ok "a merge row: the stored head off the row, merge-line.sh's command under it, then its note" \
   "$(has "$OUT" $'ℹ️ **Needs you:**\n- #7 🔀 **merge** — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) `mrg 7`\n`gh pr merge 3 --repo o/r --squash --match-head-commit '"$MH"$'`\n  > criteria: 1 ✗')" yes

echo "== autonomy downgrades after reaped: (facts-from-code task-006) =="
DGL="autonomy downgraded: p asks yolo, gated in force (AUTONOMY.md absent) · next: run \`/plugin install loopd-yolo@loopd\`, or set \`autonomy: gated\` in projects/p/project.md"
proj() { mkdir -p "$B/projects/p"; printf -- '---\ntype: Project\nstatus: active\nautonomy: %s\n---\n' "$1" > "$B/projects/p/project.md"; }
proj yolo; again; closes "downgraded"; reap
ok "full: reaped:, then the downgrade, then the close line" \
   "$(sed -n 1p <<<"$OUT" | cut -c1-8)|$(sed -n 2p <<<"$OUT")|$(sed -n 3p <<<"$OUT" | grep -c 'close: downgraded')" "reaped: |$DGL|1"
again; closes "y"; reap
ok "…printed on every full reap" "$(has "$OUT" "$DGL")" yes
again; closes "y"; reap --quiet
ok "--quiet, the same set ⇒ one line" "$RC:$(lines)" "0:1"
proj gated; again; closes "y"; reap --quiet
ok "--quiet, set now empty ⇒ one line" "$(lines)" 1
proj yolo; again; closes "y"; reap --quiet
ok "--quiet, the same set again after empty ⇒ printed after reaped:" "$(sed -n 2p <<<"$OUT")" "$DGL"
again; closes "y"; reap --quiet
ok "…and silent on the next fire" "$(lines)" 1
SC2="$TMP/sc2"; cp -R "$SC" "$SC2"; printf '#!/bin/sh\necho partial\nexit 1\n' > "$SC2/autonomy-downgrades.sh"
again; closes "y"; OUT="$(bash "$SC2/tick-reap.sh" --instance "$B" 2>&1)"; RC=$?
ok "a failing autonomy-downgrades.sh: exit 0, lock released, nothing printed" "$RC:$(locked):$(has "$OUT" partial)" "0:no:no"
rm -rf "$B/projects" "$SC2"; commit "$B"

echo "== the block is needs-you-block.sh's stdout, as contiguous lines (facts-from-code task-001) =="
NYB="$REPO/tests/fixtures/needs-you-block"
contig() { case $'\n'"$1"$'\n' in *$'\n'"$2"$'\n'*) echo yes ;; *) echo no ;; esac; }
printf '#!/bin/sh\necho "$*" >> "%s/gh.calls"\necho "%s OPEN true false false main main 0"\n' "$TMP" "$MH" > "$TMP/bin/gh"; chmod +x "$TMP/bin/gh"
for page in zero-rows one-row id-less note deferred stray-all contract merge; do
  cp "$NYB/$page.md" "$B/.loopd/AWAITING.md"
  BLK="$(bash "$SC/needs-you-block.sh" --instance "$B" 2>&1)"; : > "$TMP/gh.calls"
  again; closes "y"; reap
  ok "$page: tick-reap prints the renderer's block whole" "$([ -n "$BLK" ] && contig "$OUT" "$BLK")" yes
  case "$page" in
    id-less) ok "…and no positional reply token" "$(grep -cE '`(prom|ans|ok|mrg) [0-9]' <<<"$OUT" | tr -d ' ')" 0 ;;
    stray-all) ok "…and no all-at-once line naming an id no row has" "$(has "$OUT" 'All items at once')" no ;;
    contract) ok "…the bytes of contract.json's rendered, the pane's fixture" "$([ "$BLK" = "$(python3 -c 'import json, sys; sys.stdout.write(json.load(open(sys.argv[1], encoding="utf-8"))["rendered"])' "$NYB/contract.json")" ] && echo same || echo differ)" same ;;
  esac
done
ok "merge: a full print reads gh once, for the command" "$(has "$OUT" "gh pr merge 3 --repo o/r --squash --match-head-commit $MH"):$(grep -c . "$TMP/gh.calls")" "yes:1"
: > "$TMP/gh.calls"; again; closes y; reap --quiet
ok "--quiet, rows unchanged: one line and 0 gh calls" "$(lines):$(grep -c . "$TMP/gh.calls")" "1:0"
sed -i.bak 's/· refined$/· refined again/' "$B/.loopd/AWAITING.md"; again; closes y; reap --quiet
ok "…rows changed: the block prints, gh read once (non-vacuity)" "$(has "$OUT" 'ℹ️ **Needs you:**'):$(grep -c . "$TMP/gh.calls")" "yes:1"
cp "$NYB/fold.md" "$B/.loopd/AWAITING.md"; again; closes y; reap --quiet; again; closes y; reap --quiet
FB="$(bash "$SC/needs-you-block.sh" --instance "$B" 2>&1)"
ok "fold.md: --quiet with unchanged rows prints one line" "$(lines)" 1
sed -i.bak 's/concurrency unknown: deploy.yml$/concurrency unknown: build.yml/' "$B/.loopd/AWAITING.md"; again; closes y; reap --quiet
ok "…one folded note's text changed at an equal count: the block prints, though it reads the same" \
   "$(has "$OUT" 'ℹ️ **Needs you:**'):$([ "$(bash "$SC/needs-you-block.sh" --instance "$B" 2>&1)" = "$FB" ] && echo same || echo differ)" "yes:same"
rm -f "$TMP/bin/gh" "$TMP/gh.calls"
ok "the hash file sits in the self-ignoring .tick-cost" "$([ -s "$B/.loopd/.tick-cost/needs-you.cksum" ] && echo yes || echo no):$(git -C "$B" status --porcelain --untracked-files=all | grep -c tick-cost | tr -d ' ')" "yes:0"
again; printf '* TICK 2026-10-29T11:00:00Z by me open: %s · x\n' "$ID" >> "$B/.loopd/log.md"; commit "$B"; state done; reap --quiet
ok "a dead tick ⇒ the reaper outcome follows the verdict" "$RC:$OUT" "0:reaped: $ID · full · dead · $COST"
mv "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl" "$TMP/t.jsonl"
again; state stopped; reap --quiet
ok "an ended tick, usage UNKNOWN ⇒ no COST token" "$OUT" "reaped: $ID · full · ended"
ok "…and its ticks.tsv row still appended as unknown" "$(grep -c "^$ID	unknown	unknown	unknown	" "$B/.loopd/.tick-cost/ticks.tsv" | tr -d ' ')" 1
mv "$TMP/t.jsonl" "$CLAUDE_CONFIG_DIR/projects/p/$SID.jsonl"
ok "dispatch step 0 passes --quiet under the cron and an interval /loop" "$(has "$(cat "$SKILL")" 'tick-reap.sh --quiet')" yes

echo "== criterion 7: BLOCKED is reported as BLOCKED =="
spawned; printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"; state blocked; reap
ok "open entry, session blocked ⇒ exit 4" "$RC" 4
ok "…reported BLOCKED" "$(has "$OUT" "BLOCKED: tick $ID")" yes
ok "…never idle, done or reaped" "$(grep -ciE 'idle|done|reaped' <<<"$OUT" | tr -d ' ')" 0
ok "…and the lock is kept" "$(locked)" yes
state garbage; reap
ok "an unreadable session list ⇒ exit 2, lock kept" "$RC:$(locked)" "2:yes"

echo "== criterion 6 (D2): a dead tick's entry is closed by the reaper =="
for s in done gone stopped; do
  spawned; printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
  [ "$s" = gone ] && state none || state "$s"; reap
  ok "open entry, session $s ⇒ exit 0, lock released" "$RC:$(locked)" "0:no"
  ok "…a close: line beside it names it dead" \
     "$(grep -c "^\* TICK $TS by me close: dead — $ID session 1234abcd $s with its entry open (tick-reap)\$" "$B/.loopd/log.md" | tr -d ' ')" 1
done
ok "…and the report says dead" "$(has "$OUT" "reaped: $ID · dead")" yes
spawned; state stopped; reap
ok "no entry at all, session ended ⇒ released" "$RC:$(locked)" "0:no"
ok "…after a close: line naming the id" "$(grep -c "close: $ID ended with no ledger entry" "$B/.loopd/log.md" | tr -d ' ')" 1
spawned; reap
ok "no entry yet, session working ⇒ held" "$RC:$(locked)" "1:yes"

echo "== a dead tick's release renders the docs a live lock refused (task-079 b) =="
. "$SC/bundle-paths.sh"
T=projects/p/tasks/task-001-a.md
spawned; mkdir -p "$B/projects/p/tasks"
printf -- '---\ntype: Project\ntitle: "p"\nkind: research\nstatus: active\n---\n' > "$B/projects/p/project.md"
printf -- '---\ntype: Task\ntitle: "a"\nkind: research\nstatus: draft\nacceptance_criteria: [ "c" ]\nopen_questions: [ ]\n---\n\n# Context\n\nbody\n' > "$B/$T"
AWAITING_GH_READ=off bash "$SC/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
sed -i.bak 's/^status: draft/status: cancelled/' "$B/$T"; rm -f "$B/$T.bak"
onpage() { grep -c "(/$T)" "$B/$AB_AWAITING" | tr -d ' '; }
owed() { cat "$B/$AB_MERGED_READ/owed" 2>/dev/null || echo none; }
AWAITING_GH_READ=off bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$SC" "$B/$T" >/dev/null 2>&1
printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
ok "live tick: the render is refused, the row stays, the doc is owed" "$(locked):$(onpage):$(owed)" "yes:1:$T"
state stopped; AWAITING_GH_READ=off reap
ok "session ended with no close ⇒ reaped dead" "$RC:$(locked):$(has "$OUT" "reaped: $ID · dead")" "0:no:yes"
ok "…the owed row leaves AWAITING.md, owed cleared" "$(onpage):$(owed)" "0:none"

echo "== a turn that ended with no ledger line for its id (the hand-typed root log.md) =="
backdate() { sed -i.bak "s/^spawned: .*/spawned: $(( $(date +%s) - $1 ))/" "$B/.loopd/.tick-lock"; }
spawned; printf '* TICK %s by me idle — fingerprint unchanged (tick-delta) · %s\n' "$TS" "$ID" > "$B/log.md"; commit "$B"
cp "$B/log.md" "$TMP/root-log"
STATUS=idle state working; reap
ok "turn over, no entry, inside the grace ⇒ held" "$RC:$(locked)" "1:yes"
backdate 300; rm -f "$ST/stopped"; STATUS=idle state working; reap
ok "…past the grace ⇒ reaped, exit 0" "$RC:$(locked)" "0:no"
ok "…its session stopped" "$(cat "$ST/stopped" 2>/dev/null)" 1234abcd
ok "…with the ended-with-no-ledger-entry close" \
   "$(grep -c "close: $ID ended with no ledger entry — session 1234abcd turn-over (tick-reap)\$" "$B/.loopd/log.md" | tr -d ' ')" 1
ok "…and the root log.md is neither read nor written" "$(cmp -s "$B/log.md" "$TMP/root-log" && echo same || echo changed):$(has "$OUT" 'fingerprint unchanged')" "same:no"
spawned; backdate 300; rm -f "$ST/stopped"; STATUS=working state working; reap
ok "turn still working, no entry, past the grace ⇒ held" "$RC:$(locked):$(cat "$ST/stopped" 2>/dev/null)" "1:yes:"
spawned; backdate 300; state working; reap
ok "…and an unreadable turn status ⇒ held" "$RC:$(locked)" "1:yes"
spawned; backdate 300; rm -f "$ST/stopped"; chmod 000 "$B/.loopd/log.md"; STATUS=idle state working; reap; chmod 644 "$B/.loopd/log.md"
ok "an unreadable ledger, turn over ⇒ exit 2, lock kept, nothing stopped" "$RC:$(locked):$(cat "$ST/stopped" 2>/dev/null)" "2:yes:"
spawned; printf '* TICK %s by me close: dispatched x; quoting %s in free text\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"; state done; reap
ok "an id in free text is not a close for it" "$(has "$OUT" "reaped: $ID · ended")" yes
for forged in "close: dispatched x · @ID" "close: x idle — fingerprint unchanged (tick-delta) · @ID" "close: x open: @ID"; do
  spawned; printf '* TICK %s by me %s\n' "$TS" "${forged//@ID/$ID}" >> "$B/.loopd/log.md"; commit "$B"; state done; reap
  ok "forged summary is not its close: ${forged:0:28}…" "$(has "$OUT" "reaped: $ID · ended")" yes
done
spawned; backdate 300; rm -f "$ST/stopped"; printf '* TICK %s by me open:  `%s`, x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
STATUS=idle state working; reap
ok "a malformed open line naming the id, turn over ⇒ held, not stopped" "$RC:$(locked):$(cat "$ST/stopped" 2>/dev/null)" "1:yes:"
spawned; backdate 300; rm -f "$B/.loopd/log.md"; commit "$B"; STATUS=idle state working; reap
ok "a missing ledger, turn over ⇒ exit 2 naming it missing" "$RC:$(locked):$(has "$OUT" 'is missing')" "2:yes:yes"
spawned; bash "$SC/tick-delta.sh" record --idle --instance "$B" --tick-id "$ID" --swept "stopped 1234abcd (3m) finished" >/dev/null; commit "$B"
STATUS=idle state working; reap
ok "a real record --idle line with --swept closes the tick" "$RC:$(has "$OUT" "reaped: $ID · closed")" "0:yes"

echo "== the reaper reads the monthly shards beside the flat ledger =="
shard() { mkdir -p "$B/.loopd/log"; printf '%s\n' "$2" >> "$B/.loopd/log/$1.md"; }
clean() { git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' '; }
spawned; git -C "$B" rm -q .loopd/log.md; shard 2026-10 "* TICK 2026-10-31T23:59:00Z by me open: $ID · x"; commit "$B"; state done
TICK_LEDGER_NOW=2026-11-01T00:00:05Z reap
ok "an open line in last month's shard, session done ⇒ reaped dead" "$RC:$(has "$OUT" "reaped: $ID · dead")" "0:yes"
ok "…its close beside the open line, in that shard" \
   "$(awk '/open: '"$ID"'/{o=NR} /close: dead — '"$ID"'/{c=NR} END{print c-o}' "$B/.loopd/log/2026-10.md")" 1
ok "…no flat ledger created, no other shard" "$([ -e "$B/.loopd/log.md" ] && echo yes || echo no):$(ls "$B/.loopd/log")" "no:2026-10.md"
ok "…and the reaper committed it: no dirty tracked file" "$(clean):$(git -C "$B" log -1 --format=%s -- .loopd/log/2026-10.md)" "0:chore: close tick $ID (tick-reap)"
spawned; shard 2026-10 "* TICK 2026-10-31T23:58:00Z by me open: $ID · x"; commit "$B"; state done
TICK_LEDGER_NOW=2027-01-01T00:00:05Z reap
ok "…while two months on it is outside the window: no entry" "$(has "$OUT" "reaped: $ID · ended")" yes
NOW_SHARD=".loopd/log/$(date -u +%Y-%m).md"
spawned; git -C "$B" rm -q .loopd/log.md; commit "$B"; state stopped; reap
ok "ended(), no flat ledger ⇒ the close lands in ledger-target, committed" \
   "$RC:$(grep -c "close: $ID ended with no ledger entry" "$B/$NOW_SHARD" | tr -d ' '):$(clean):$(git -C "$B" ls-files "$NOW_SHARD")" "0:1:0:$NOW_SHARD"
ok "…and never re-creates the flat ledger" "$([ -e "$B/.loopd/log.md" ] && echo yes || echo no)" no
spawned; shard 2026-10 "* TICK 2026-10-31T23:59:00Z by me open: $ID · x"
shard 2026-10 "* TICK 2026-10-31T23:59:00Z by me close: dispatched x"; commit "$B"; state done
TICK_LEDGER_NOW=2026-11-01T00:00:05Z reap
ok "a committed close in a shard, flat ledger beside it ⇒ reaped closed" "$RC:$(has "$OUT" "reaped: $ID · closed"):$(has "$OUT" uncommitted)" "0:yes:no"

echo "== the readers agree with the reaper: a committed close is FINISHED, never RUNNING =="
# The 2026-11-13 shape: an idle tick claimed its lock, `record --idle --tick-id` (no --swept)
# wrote its close, the tick committed it, and the launcher's session never fired again.
lstat() { LOUT="$(bash "$SC/tick-lock.sh" status --instance "$B" 2>&1)"; LRC=$?; }
claim() { bash "$SC/tick-lock.sh" acquire --as tick --instance "$B" --claimant "$ID" >/dev/null 2>&1; }
idle_close() { bash "$SC/tick-delta.sh" record --idle --instance "$B" --tick-id "$ID" >/dev/null; }
spawned; claim; idle_close; commit "$B"
BEFORE="$(cat "$B/.loopd/.tick-lock")"; lstat
ok "status: the claimant's committed idle close ⇒ exit 5" "$LRC" 5
ok "…says FINISHED, naming the tick and its close" \
   "$(has "$LOUT" "FINISHED: tick $ID"):$(has "$LOUT" "idle — fingerprint unchanged (tick-delta) · $ID")" "yes:yes"
ok "…never RUNNING or in flight" "$(has "$LOUT" 'it is RUNNING'):$(has "$LOUT" 'in flight')" "no:no"
ok "…prints the exact reap command" "$(has "$LOUT" "Reap it with: tick-reap.sh --instance $B")" yes
ok "…and leaves the lock byte-identical" "$([ "$(cat "$B/.loopd/.tick-lock")" = "$BEFORE" ] && echo yes || echo no)" yes
STATUS=busy state working; reap
ok "the reaper agrees: closed, turn still running ⇒ held (1)" "$RC:$(locked):$(has "$OUT" 'closed its entry')" "1:yes:yes"
lstat; ok "…and status still says FINISHED, not RUNNING" "$LRC" 5
STATUS=idle state working; reap
ok "the printed command reaps it once the turn is over" "$RC:$(locked)" "0:no"
lstat; ok "…and status then reads free" "$LRC" 0

echo "== …and a tick with no committed close is still RUNNING (negatives) =="
spawned; claim; printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"; lstat
ok "an open entry only ⇒ 1, RUNNING" "$LRC:$(has "$LOUT" 'it is RUNNING'):$(has "$LOUT" FINISHED)" "1:yes:no"
spawned; claim; idle_close; lstat
ok "the idle close on disk, uncommitted ⇒ 1, RUNNING" "$LRC:$(has "$LOUT" 'it is RUNNING')" "1:yes"
spawned; claim; printf '* TICK %s by me idle — fingerprint unchanged (tick-delta) · tick-20261029T100000Z-zzzz\n' "$TS" >> "$B/.loopd/log.md"
commit "$B"; lstat
ok "another tick's committed close ⇒ 1" "$LRC:$(has "$LOUT" FINISHED)" "1:no"
spawned; claim; printf '* TICK %s by me close: dispatched x; quoting %s\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"; lstat
ok "the id in a close's free text ⇒ 1, the reaper's own rule" "$LRC" 1
bundle; ID="$(bash "$SC/tick-lock.sh" mint)"; bash "$SC/tick-lock.sh" acquire --instance "$B" --claimant "$ID" >/dev/null 2>&1
claim; idle_close; commit "$B"; lstat
ok "no session on the lock (the reaper frees nothing) ⇒ not FINISHED" "$LRC:$(has "$LOUT" FINISHED)" "1:no"

echo "== mutant: the reader IS the reaper's grammar, not a second one =="
MUT="$TMP/mut"; cp -R "$SC" "$MUT"
sed -i.bak 's/idle — fingerprint unchanged/idle — fingerprint UNCHANGED/' "$MUT/lib/tick-close.sh"
ok "the mutant lib differs" "$(cmp -s "$MUT/lib/tick-close.sh" "$SC/lib/tick-close.sh" && echo same || echo differs)" differs
spawned; claim; idle_close; commit "$B"
mrc() { bash "$MUT/$1" "${@:2}" --instance "$B" >/dev/null 2>&1; echo $?; }
STATUS=busy state working
ok "real status sees the close (5); the mutant's does not (1)" "$(lstat; echo "$LRC"):$(mrc tick-lock.sh status)" "5:1"
STATUS=idle state working
ok "…and the mutant reaper holds it too: one grammar moves both" "$(mrc tick-reap.sh):$(locked)" "1:yes"
reap; ok "the real reaper frees it" "$RC:$(locked)" "0:no"

echo "== no plugin prompt tells a tick to write the ledger at the root =="
stray="$(grep -rnE --include='*.md' 'root `log\.md`|>> ?log\.md|-- log\.md| log\.md objectives' "$REPO/plugin" | sed "s|^$REPO/||")"
ok "no prompt names a root log.md ledger" "${stray:-none}" none
ok "the idle path calls the script" "$(has "$(cat "$SC/tick-begin.sh")" 'tick-idle.sh" --instance "$inst" ${id:+--tick-id "$id"}')" yes
ok "…which writes the line through record --idle" "$(has "$(cat "$SC/tick-idle.sh")" 'args=(record --instance "$inst" --idle)')" yes
ok "…and never spells the line for a hand append" "$(has "$(cat "$PM")" '`* TICK <ISO-8601> by <login> idle')" no

echo "== criterion 8: once / DRY RUN wait through the reaper; stop releases nothing =="
spawned; printf '* TICK %s by me open: %s · x\n' "$TS" "$ID" >> "$B/.loopd/log.md"; commit "$B"
( sleep 2; printf '* TICK %s by me close: z\n' "$TS" >> "$B/.loopd/log.md"; commit "$B"; state done ) &
TICK_REAP_POLL=1 TICK_REAP_SLICE=30 reap --wait; wait
ok "--wait returns when the close is committed" "$RC:$(locked)" "0:no"
ok "…printing Needs-you, never the transcript" "$(has "$OUT" 'Needs you:'):$(has "$OUT" 'TRANSCRIPT-SENTINEL')" "yes:no"
spawned; TICK_REAP_POLL=1 TICK_REAP_SLICE=1 reap --wait
ok "--wait past its slice ⇒ exit 5, run again" "$RC:$(has "$OUT" 'waiting:')" "5:yes"
sed -i.bak "s/^spawned: .*/spawned: $(( $(date +%s) - 3600 ))/" "$B/.loopd/.tick-lock"
TICK_REAP_POLL=1 reap --wait
ok "--wait past maxAgentMinutes (absent ⇒ 45) ⇒ exit 1, lock kept" "$RC:$(has "$OUT" 'past its 45m budget'):$(locked)" "1:yes:yes"
STOP="$(awk '/^5\. \*\*Stop\*\*/{p=1} p&&/^This guarantees/{p=0} p' "$SKILL")"
ok "stop: the step exists" "$([ -n "$STOP" ] && echo yes || echo no)" yes
ok "…releases no lock" "$(has "$STOP" 'tick-lock.sh release')" no
ok "…and leaves the tick to the next fire's reaper" "$(has "$STOP" 'next fire')" yes
ok "once waits on tick-reap.sh --wait" "$(has "$(cat "$SKILL")" 'tick-reap.sh --wait')" yes
ok "dry-run spawns with --dry-run" "$(has "$(cat "$SKILL")" 'tick-spawn.sh --tick <id> --gap <gap> --dry-run')" yes
ok "the tick's open line carries the id" "$(has "$(cat "$SC/tick-begin.sh")" 'open:${id:+ $id ·}')" yes

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
