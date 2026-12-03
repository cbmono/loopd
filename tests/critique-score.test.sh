#!/usr/bin/env bash
#
# critique-score.test.sh — plugin/scripts/critique-score.sh scores critiques per class from the
# bundle's own labels.
#
# THE PROPERTIES:
#   * THE RECEIPT DECIDES THE CLASS: a raised Q tag and a legacy tag (`other:edge`) keep the receipt's.
#   * EVERY ACKNOWLEDGED FORM: option 1, the Recommendation, a bare 1, ok, ack; overturned is another
#     option or a non-ok D<n> answer; other free text is changed; an open Q or unacked D<n> is unlabelled.
#   * ONE CONCERN COUNTS ONCE: a yolo default cleared on two tasks under one D<n>.
#   * TOKENS: equal split per child, no-concerns takes the whole child, unknown usage counted apart,
#     coverage per source, n/a below 25%; a child's final message is its SubagentHandback, else its text.
#   * not-run receipts are the harness line; tick failures are context only; closed projects from git.
# Fixtures live under mktemp; no real bundle or transcript is read.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CS="$REPO/plugin/scripts/critique-score.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/critique-score-test.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
line() { grep -m1 -E "^$1( |$)" <<<"$OUT"; }
kv() { tr ' ' '\n' <<<"$(line "$1")" | sed -n "s/^$2=//p"; }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not installed (the scorer requires it)"; exit 0; }
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the fixture writer requires it)"; exit 0; }

B="$TMP/bundle"; A="$B/projects/alpha"; H="$B/projects/beta"
mkdir -p "$A/tasks" "$H/tasks" "$B/.loopd"
U="by example-user-007"

cat > "$H/project.md" <<'EOF'
---
type: Project
title: "Closed"
---
EOF
cat > "$H/tasks/task-001-x.md" <<EOF
---
type: Task
advisor_notes:
  - "2026-01-01T09:00:00Z · Will the export overflow the quota? [class: spend]"
answered_questions:
  - "2026-01-01T10:00:00Z $U · Q1: advisor: Will the export overflow the quota? [class: spend] --- ok"
---
EOF
git -C "$B" init -q && git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm one
git -C "$B" rm -rq projects/beta && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm two

cat > "$A/project.md" <<EOF
---
type: Project
advisor_notes:
  - "2026-01-02T09:00:00Z · Will the gate hold the merge queue? [class: gate] · saw: task-001"
  - "2026-01-02T09:00:00Z · Does the lockfile survive a restart? [class: none] · saw: task-001 task-002"
decisions:
  - "2026-01-02T09:10:00Z · D2: yolo default (task-002): Is the timeout too short? → raise it — alternatives: ask"
acknowledged_decisions:
  - "2026-01-02T11:00:00Z $U · D1: yolo default (task-001): Does the parser drop quoted commas? → quote them — alternatives: ask --- ok"
  - "2026-01-02T11:00:00Z $U · D3: yolo default (task-001): Does the lockfile survive a restart? → persist it — alternatives: ask --- use a pidfile instead"
---
EOF
cat > "$A/tasks/task-001-a.md" <<EOF
---
type: Task
advisor_notes:
  - "2026-01-02T08:00:00Z · advisor: approach critique — not run (error)"
  - "2026-01-02T09:00:00Z · Does the parser drop quoted commas? [class: none]"
  - "2026-01-02T09:00:00Z · Should the retry ceiling be configurable? [class: ask-human]"
  - "2026-01-02T09:00:00Z · Is the cache keyed by branch name? [class: none]"
  - "2026-01-02T09:00:00Z · Does the fixture cover boundary inputs? [class: edge]"
  - "2026-01-02T09:00:00Z · Is the error message wording clear? [class: none]"
  - "2026-01-02T09:00:00Z · Who deletes the stale ledger rows? [class: deletion]"
  - "2026-01-02T09:00:00Z · Does the installer work offline?"
  - "2026-01-02T09:00:00Z · Does \`alpha --- omega\` round-trip intact? [class: none]"
  - "2026-01-02T09:00:00Z · Can the feature flag be removed later? [class: gate]"
open_questions:
  - "Q6: advisor: Who deletes the stale ledger rows? [class: deletion]"
answered_questions:
  - "2026-01-02T09:05:00Z · Q1: advisor: Does the parser drop quoted commas? [class: none] --- yolo default: D1"
  - "2026-01-02T09:05:00Z · Q12: advisor: Does the lockfile survive a restart? [class: none] --- yolo default: D3"
  - "2026-01-02T09:30:00Z $U · Q2: advisor: Should the retry ceiling be configurable? [class: ask-human] --- 1"
  - "2026-01-02T09:30:00Z $U · Q3: advisor: Is the cache keyed by branch name? [class: gate] --- Key the cache by branch and sha"
  - "2026-01-02T09:30:00Z $U · Q4: advisor: Does the fixture cover boundary inputs? [class: edge] --- Skip the boundary fixture."
  - "2026-01-02T09:30:00Z $U · Q7: advisor: Does the installer work offline? --- only behind a flag"
  - "2026-01-02T09:30:00Z $U · Q8: advisor: Is a question nobody raised still counted? [class: spend] --- ok"
  - "2026-01-02T09:30:00Z $U · Q9: advisor: Does \`alpha -- omega\` round-trip intact? [class: none] --- ack"
  - "2026-01-02T09:30:00Z $U · Q11: advisor: Can the feature flag be removed later? [class: gate] --- Remove it after one release, behind a check."
---

### Q2
Recommendation: Read it from config.
Options:
1. Read it from config
2. Hard-code it

### Q3
Recommendation: Key it by branch and commit.
Options:
1. Key the cache by branch and sha.
2. Key it by branch only

### Q4
Recommendation: Add a boundary fixture.
Options:
1. Add a boundary fixture
2. Skip the boundary fixture

### Q7
Recommendation: Make it work offline.
Options:
1. Make it work offline
2. Require a network

### Q11
Recommendation: Remove it after one release, behind a check.
Options:
1. Keep the flag forever
2. Drop it now
EOF
cat > "$A/tasks/task-002-b.md" <<EOF
---
type: Task
advisor_notes:
  - "2026-01-02T09:00:00Z · Is the timeout too short? [class: none]"
answered_questions:
  - "2026-01-02T09:05:00Z · Q1: advisor: Does the lockfile survive a restart? [class: none] --- yolo default: D3"
  - "2026-01-02T09:05:00Z · Q2: advisor: Is the timeout too short? [class: none] --- yolo default: D2"
---
EOF
cat > "$A/tasks/task-003-c.md" <<'EOF'
---
type: Task
advisor_notes:
  - "2026-01-03T08:00:00Z · advisor: approach critique — not run (no result by step 8)"
  - "2026-01-03T09:00:00Z · advisor: approach critique — no concerns"
open_questions:
  - "Q1: dispatch refused: spawn. The host denied this tick permission to spawn an agent."
---

# Notes

* 2026-01-02T12:00:00Z stalled stop abc · pr head still deadbeef
EOF
printf '* TICK 2026-01-02T12:00:00Z by x close: tick-1 ended with no ledger entry — session ab dead (tick-reap)\n' > "$B/.loopd/log.md"

P="$TMP/projects/-work-bundle"; mkdir -p "$P/s1/subagents" "$P/s2/subagents"
parent() { jq -nc --arg c "$2" '{type: "user", message: {role: "user", content: $c}}' > "$P/$1.jsonl"
  jq -nc --arg c "$3/scripts/tick-lock.sh acquire" '{type: "assistant", message: {id: "p1", content: [{type: "tool_use", id: "t1", name: "Bash", input: {command: $c}}]}}' >> "$P/$1.jsonl"; }
# <session> <agent> <tokens or -> <end stamp> <handback|text> <final message>
child() { local f="$P/$1/subagents/agent-$2"
  printf '{"agentType":"loopd:plan-architect","toolUseId":"t-%s","finished":true}\n' "$2" > "$f.meta.json"
  jq -nc --arg ts "$4" --arg t "$3" --arg k "$5" --arg m "$6" '
    {type: "assistant", timestamp: $ts, message: ({id: "m-x", content: (
      if $k == "handback" then [{type: "text", text: "Handing back."}, {type: "tool_use", id: "h", name: "SubagentHandback", input: {message: $m}}]
      else [{type: "text", text: $m}] end)} + (if $t == "-" then {} else {usage: {input_tokens: ($t | tonumber), output_tokens: 0}} end))}' > "$f.jsonl"; }
parent s1 'Tick id: `tick-20260102T000000Z-ab12`' /c/plugins/cache/m/loopd/9.9.9
parent s2 '/loopd:new-project' /c/plugins/cache/m/loopd/9.9.8
child s1 a1 1200 2026-01-02T08:59:00Z handback "1. Should the retry ceiling be configurable? 2. Is the cache keyed by branch name? 3. Does the fixture cover boundary inputs?"
child s1 a2 800 2026-01-02T08:59:00Z text "Does the parser drop quoted commas? Is the error message wording clear? Who deletes the stale ledger rows? Does the installer work offline?"
child s1 a3 - 2026-01-02T08:59:00Z text "Does alpha --- omega round-trip intact? Can the feature flag be removed later?"
child s1 a4 500 2026-01-03T08:59:00Z text "No concerns."
child s2 b1 900 2026-01-02T08:59:00Z handback "Will the gate hold the merge queue? Does the lockfile survive a restart? Is the timeout too short?"

echo "== full history =="
OUT="$(bash "$CS" --bundle "$B" --projects-dir "$TMP/projects")"; rc=$?
ok "exit 0" "$rc" 0
first="$(head -1 <<<"$OUT")"
ok "first line names the sample, sources, cut-off, ruler" \
  "$(grep -cE '^critique-score window=-\.\.- filter=receipt-stamp answers_until=none plugin=[^ ]+ script_sha256=[0-9a-f]{16} critic_sha256=[0-9a-f]{16} runs=1 labels=escalated-concerns-only rates=question:answered-Q,decision:yolo-default-D-ack unreadable=0$' <<<"$first")" 1
ok "one ruler line per plugin version" "$(grep -c '^ruler version=9\.9\.[89] children=' <<<"$OUT")" 2
ok "closed project read from git history" "$(line projects)" "projects live=1 history=1"

ok "gate: raised Q tag stays none, Recommendation acks" \
  "$(line class=gate)" "class=gate concerns=2 resolved=1 unlabelled=0 acknowledged=question:1,decision:0 changed=question:0,decision:0 overturned=question:0,decision:0 tokens=300 tokens_unknown=1 coverage=live:2/2,history:0/0,non_tick:1"
ok "ask-human: a bare 1 acks, equal split" \
  "$(line class=ask-human)" "class=ask-human concerns=1 resolved=0 unlabelled=0 acknowledged=question:1,decision:0 changed=question:0,decision:0 overturned=question:0,decision:0 tokens=400 tokens_unknown=0 coverage=live:1/1,history:0/0,non_tick:0"
ok "none: option 1, ack, D ok, D overturn once, unacked D, resolved" \
  "$(line class=none)" "class=none concerns=6 resolved=1 unlabelled=1 acknowledged=question:2,decision:1 changed=question:0,decision:0 overturned=question:0,decision:1 tokens=1400 tokens_unknown=1 coverage=live:6/6,history:0/0,non_tick:2"
ok "none: question rates beside their band" \
  "$(line 'class=none source=question')" "class=none source=question cases=2 band=±0.71 acknowledged_rate=1.00 changed_rate=0.00 overturned_rate=0.00"
ok "none: decision rates on their own line" \
  "$(line 'class=none source=decision')" "class=none source=decision cases=2 band=±0.71 acknowledged_rate=0.50 changed_rate=0.00 overturned_rate=0.50"
ok "deletion: an open Q is unlabelled" "$(kv class=deletion unlabelled)" 1
ok "a class with 0 cases prints n/a" \
  "$(line 'class=deletion source=question')" "class=deletion source=question cases=0 band=n/a acknowledged_rate=n/a changed_rate=n/a overturned_rate=n/a"
ok "spend: history-only, coverage under 25% is tokens=n/a" \
  "$(line class=spend)" "class=spend concerns=1 resolved=0 unlabelled=0 acknowledged=question:1,decision:0 changed=question:0,decision:0 overturned=question:0,decision:0 tokens=n/a tokens_unknown=0 coverage=live:0/0,history:0/1,non_tick:0"
ok "untagged: free text is changed" "$(kv class=untagged changed)" "question:1,decision:0"
ok "legacy tag: another option overturns" \
  "$(line class=other:edge)" "class=other:edge concerns=1 resolved=0 unlabelled=0 acknowledged=question:0,decision:0 changed=question:0,decision:0 overturned=question:1,decision:0 tokens=400 tokens_unknown=0 coverage=live:1/1,history:0/0,non_tick:0"
ok "an unmatched Q is an orphan under its own tag" \
  "$(line orphan=spend)" "orphan=spend concerns=1 unlabelled=0 acknowledged=question:1,decision:0 changed=question:0,decision:0 overturned=question:0,decision:0"
ok "no concerns takes the whole child" "$(line no_concerns)" "no_concerns receipts=1 tokens=500 tokens_unknown=0 coverage=live:1/1,history:0/0,non_tick:0"
ok "token coverage split live/history/non-tick" \
  "$(line tokens)" "tokens critique_children=5 matched_children=5 receipts=14 matched=13 tokens_unknown=2 coverage=live:13/13,history:0/1,non_tick:3"
ok "not-run receipts by reason are the harness line" "$(line harness)" "harness not_run=2 error=1 no_result_by_step_8=1"
ok "tick failures are context only" "$(line tick_context)" "tick_context dispatch_refused=1 stalled_stop=1 dead_tick=1"
ok "no qa-reviewer line" "$(grep -c qa-reviewer <<<"$OUT")" 0
ok "every list read" "$(line unreadable)" "unreadable count=0"

echo "== window =="
OUT="$(bash "$CS" --bundle "$B" --projects-dir "$TMP/projects" --from 2026-01-02 --to 2026-01-02T09:20Z)"
ok "window and answer cut-off on the first line" \
  "$(head -1 <<<"$OUT" | grep -o 'window=[^ ]* filter=receipt-stamp answers_until=[^ ]*')" "window=2026-01-02..2026-01-02T09:20:00Z filter=receipt-stamp answers_until=2026-01-02T09:20:00Z"
ok "an answer after --to is unlabelled" "$(kv class=ask-human unlabelled)" 1
ok "answers and D<n> acks after --to are unlabelled" "$(kv class=none unlabelled)" 5
ok "the closed project's receipt is outside the window" "$(kv class=spend concerns)" 0

echo "== one text in two projects, a month boundary, an unparseable list =="
B2="$TMP/bundle2"; mkdir -p "$B2/projects/p1/tasks" "$B2/projects/p2/tasks"
for s in p1 p2; do printf -- '---\ntype: Project\n---\n' > "$B2/projects/$s/project.md"; done
cat > "$B2/projects/p1/tasks/task-001-a.md" <<EOF
---
type: Task
advisor_notes:
  - "2026-03-01T00:01:00Z · Is the retention window long enough? [class: none]"
answered_questions:
  - "2026-03-01T00:30:00Z $U · Q1: advisor: Is the retention window long enough? [class: none] --- ok"
---
EOF
cat > "$B2/projects/p2/tasks/task-001-a.md" <<'EOF'
---
type: Task
advisor_notes:
  - "2026-03-01T00:01:00Z · Is the retention window long enough? [class: none]"
---
EOF
P="$TMP/projects2/-work-bundle"; mkdir -p "$P/s1/subagents"
parent s1 'Tick id: `tick-20260301T000000Z-ab12`' /c/plugins/cache/m/loopd/9.9.9
child s1 near 100 2026-02-28T23:59:00Z text "Is the retention window long enough?"
child s1 far 700 2026-03-01T01:00:00Z text "Is the retention window long enough?"
OUT="$(bash "$CS" --bundle "$B2" --projects-dir "$TMP/projects2")"
ok "the same text in two projects is two concerns, labelled apart" \
  "$(tr ' ' '\n' <<<"$(line class=none)" | grep -E '^(concerns|resolved|acknowledged)=' | paste -sd' ' -)" "concerns=2 resolved=1 acknowledged=question:1,decision:0"
ok "the child two minutes away across a month boundary wins" "$(kv class=none tokens)" 100
printf -- '---\ntype: Task\nadvisor_notes: [ "2026-03-01T00:01:00Z · unterminated\n---\n' > "$B2/projects/p2/tasks/task-002-b.md"
OUT="$(bash "$CS" --bundle "$B2" --projects-dir "$TMP/projects2")"; rc=$?
ok "an unparseable list exits 4, never 0" "$rc" 4
ok "…named on the unreadable line" "$(line unreadable)" "unreadable count=1 projects/p2/tasks/task-002-b.md:advisor_notes"
ok "…counted on the first line" "$(head -1 <<<"$OUT" | grep -o 'unreadable=[0-9]*')" "unreadable=1"
ok "…and the readable lists still score" "$(kv class=none concerns)" 2
mv "$B2/projects/p2/tasks/task-002-b.md" "$B2/projects/p2/tasks/a b"$'\n'"harness not_run=9.md"
OUT="$(bash "$CS" --bundle "$B2" --projects-dir "$TMP/projects2")"
ok "a file name cannot forge a report line" "$(grep -c '^harness not_run=9' <<<"$OUT")" 0
ok "…it is encoded on the unreadable line" "$(line unreadable)" "unreadable count=1 projects/p2/tasks/a%20b%0Aharness%20not_run%3D9.md:advisor_notes"

echo "== read-only and usage =="
ok "the bundle is unchanged" "$(git -C "$B" status --porcelain -- projects/beta | wc -l | tr -d ' ')" 0
bash "$CS" --bundle "$B" --from yesterday >/dev/null 2>&1; ok "a bad date is usage" "$?" 3
bash "$CS" >/dev/null 2>&1; ok "no --bundle is usage" "$?" 3
bash "$CS" --bundle "$TMP/nowhere" >/dev/null 2>&1; ok "no projects/ is UNKNOWN" "$?" 1

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
