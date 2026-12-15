#!/usr/bin/env bash
#
# tick-delta-digest.test.sh — `plugin/scripts/tick-delta.sh`, part two of three: a poisoned PR
# read, the digest, `record --idle` and `--close`, closeAfterDays and replay. It continues
# tests/tick-delta.test.sh's fixture, rebuilt from tests/tick-delta.lib.sh: the base bundle, a
# `{}` config and one working session, which is all that file leaves these sections.
#
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"

claude_stub
S1=11111111-aaaa-bbbb-cccc-000000000001
REV1='{"totalCount":1,"nodes":[{"id":"PRR_one","state":"COMMENTED"}]}'
printf '%s working\n' "$S1" > "$CLDIR/states"
printf '{}\n' > "$INST/instance.config.json"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm config
WITH record

echo "== a poisoned fingerprint is no answer at all — and its record is never a match =="
touch "$GHDIR/7.fail"
ok "an unreadable PR makes check exit 2"         "$(run check)" "rc:2 CANNOT ANSWE"
WITH record 2>/dev/null
ok "…and the tick that could not read it records it unread" "$(grep -c '^pr .*/pull/7 unread$' "$INST/$AB_STATE_DIR")" 1
rm -f "$GHDIR/7.fail"
ok "…so the next check is a DELTA, never IDLE"  "$(run check)" "rc:1 DELTA: the f"
WITH record

echo "== a thread resolved with no new head, and what lands between a tick's read and its record =="
THR1='{"totalCount":1,"nodes":[{"isResolved":false}]}'; THR0='{"totalCount":1,"nodes":[{"isResolved":true}]}'
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"; WITH record
ok "a recorded open thread is IDLE"             "$(run check)" "rc:0 IDLE: finger"
ok "…recorded as a count"                       "$(grep -c '^pr .* OPEN abc1234 NONE merge=MERGEABLE/CLEAN threads=1 ' "$INST/$AB_STATE_DIR")" 1
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR0"
ok "the thread resolved, same head and decision, is a DELTA" "$(run check)" "rc:1 DELTA: the f"
ok "…naming the count that moved"               "$(WITH check | grep -c '^  now: *pr .* threads=0 ')" 1
WITH record; ok "…healed by the next tick's record" "$(run check)" "rc:0 IDLE: finger"

prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"; WITH record
RAW check >/dev/null
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR0"
: > "$GHDIR/calls"; RAW record
ok "record makes no gh call"                    "$(wc -l < "$GHDIR/calls" | tr -d ' ')" 0
ok "…and baselines what the tick read, not the host now" "$(grep -c '^pr .* threads=1 ' "$INST/$AB_STATE_DIR")" 1
ok "a thread resolved after check, before record, is the next DELTA" "$(run check)" "rc:1 DELTA: the f"
RAW record
ok "…and that tick's record heals it: IDLE, not DELTA forever" "$(run check)" "rc:0 IDLE: finger"
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"
RAW digest >/dev/null; RAW record
ok "a later read in one tick never replaces its first" "$(grep -c '^pr .* threads=0 ' "$INST/$AB_STATE_DIR")" 1
prj 7 OPEN abc1234 NONE; WITH record
ok "…and a record with no read of its own is unread, never a host read" \
   "$(: > "$GHDIR/calls"; RAW record; grep -c '^pr .*/pull/7 unread$' "$INST/$AB_STATE_DIR"):$(wc -l < "$GHDIR/calls" | tr -d ' ')" "1:0"
ok "the start-of-tick read ignores itself"      "$(cat "$INST/$AB_TICK_START/.gitignore")" '*'
WITH record

# HERMETIC: a bin dir holding every tool the script needs and NOTHING else — a bare
# system PATH could still carry a real gh (and would let this test touch the network).
NOGH="$TMP/nogh"; mkdir -p "$NOGH"
for t in bash sh git sed grep sort date mv rm diff head cut env; do
  tp="$(command -v "$t" 2>/dev/null)" && ln -s "$tp" "$NOGH/$t"
done
ok "no gh on PATH is exit 2, never IDLE"         "$(PATH="$NOGH" "$SH" check --instance "$INST" >/dev/null 2>&1; echo "rc:$? ")" "rc:2 "

# In `check`, an unreadable tracked file trips the dirty branch first (git reports it
# modified) — fail-closed either way. The load-bearing path is RECORD, which has no dirty
# pre-check: a record built over the unreadable file would be the hole a later check
# "matches".
chmod 000 "$INST/projects/proj-a/tasks/t1.md"
before2="$(cat "$INST/$AB_STATE_DIR")"
WITH record 2>/dev/null; rc2=$?
ok "record over an unreadable task file refuses (exit 2)"       "$rc2" 2
ok "…leaving the record untouched"              "$([ "$(cat "$INST/$AB_STATE_DIR")" = "$before2" ] && echo yes || echo no)" yes
chmod 644 "$INST/projects/proj-a/tasks/t1.md"
ok "…and readable again restores IDLE"          "$(run check)" "rc:0 IDLE: finger"

echo "== the digest: the same walk, enriched, for the tick that must orient =="
D="$(WITH digest)"; drc=$?
ok "digest exits 0 and prints the enumeration"   "$drc" 0
ok "…a project line with status and autonomy"   "$(printf '%s\n' "$D" | grep -c 'project proj-a status=active autonomy=gated')" 1
ok "…a task line with the orienting fields"     "$(printf '%s\n' "$D" | grep -c 'tasks/t2.md status=in-review kind=build assignee=- deps=0 q=0 crit=no wt=no')" 1
ok "…and the PR facts fetched once"             "$(printf '%s\n' "$D" | grep -c 'pr https://github.com/example-org/example-repo/pull/7 OPEN abc1234 NONE')" 1

mkdir -p "$INST/projects/done-proj/tasks"
printf 'type: Project\nstatus: done\n' > "$INST/projects/done-proj/project.md"
task "$INST/projects/done-proj/tasks/old.md" done
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm done-proj
ok "a done project is skipped at its frontmatter in the digest" \
   "$(WITH digest | grep -c 'done-proj/tasks')" 0
ok "…and in the probe walk too"                 "$(WITH record; grep -c 'done-proj/tasks' "$INST/$AB_STATE_DIR")" 0
ok "…while its project line still shows in the digest" "$(WITH digest | grep -c 'project done-proj status=done')" 1

echo "== a paused project is still walked: in-flight work and its PRs stay monitored =="
# tick-delta.sh is deliberately untouched by the pause gate: it skips `done` alone, so an
# agent running inside a paused project and a PR finishing there both still reach the tick.
mkdir -p "$INST/projects/held/tasks"
printf -- '---\ntype: Project\nstatus: paused\n---\n' > "$INST/projects/held/project.md"
printf -- '---\ntype: Task\nkind: build\nstatus: in-progress\nsession: s-1\npr: []\n---\n' \
  > "$INST/projects/held/tasks/run.md"
task "$INST/projects/held/tasks/rev.md" in-review "https://github.com/example-org/example-repo/pull/8"
prj 8 OPEN fed4321 NONE
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm held
D="$(CLW digest)"
ok "the paused project is enumerated"            "$(printf '%s\n' "$D" | grep -c '^project held status=paused')" 1
ok "…its in-progress task, status unchanged"     "$(printf '%s\n' "$D" | grep -c 'held/tasks/run.md status=in-progress')" 1
ok "…its in-review task, status unchanged"       "$(printf '%s\n' "$D" | grep -c 'held/tasks/rev.md status=in-review')" 1
ok "…and the digest calls its gone session unmonitored" "$(printf '%s\n' "$D" | grep -cx 'unmonitored projects/held/tasks/run.md gone')" 1
ok "…and its PR is still read from the host"     "$(printf '%s\n' "$D" | grep -c 'pr https://github.com/example-org/example-repo/pull/8 OPEN fed4321 NONE')" 1
ok "check is DELTA, never IDLE, on a new gone line in a paused project (loopd#480)" "$(crun check)" "rc:1 DELTA: proje"
CLW record
ok "…its repeat defers (D2)" "$(crun check)" "rc:0 IDLE: finger"
ok "…and 3600 s on, it is a DELTA naming it again" "$(TICK_DELTA_NOW="$(( $(date +%s) + 3600 ))" CLW check 2>&1 | grep -c 'held/tasks/run.md is in-progress with no live session')" 1
rm -rf "$INST/projects/held" "$GHDIR/8"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm unheld
WITH record

mkdir -p "$INST/projects/broken/tasks"
task "$INST/projects/broken/tasks/orphan.md" ready
ok "a tasks/ dir with no project.md poisons the walk (exit 2, not a silent hole)" \
   "$(WITH digest >/dev/null 2>&1; echo $?)" 2
rm -rf "$INST/projects/broken"; GIT -C "$INST" checkout -q -- . 2>/dev/null

echo "== the digest counts list ELEMENTS, and a one-line list ends on its own line =="
# A sed range /A/,/B/ never tests B on A's line, so `key: [ ]` used to run on to the NEXT
# `]`. The fixture keeps a real task's key ORDER, because the order decided the wrong number.
QD="$INST/projects/proj-q/tasks"; mkdir -p "$QD"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$INST/projects/proj-q/project.md"
cat > "$QD/empty.md" <<'EOF'
---
type: Task
title: "an empty-list fixture"
kind: build
status: ready
assignee: software-engineer
depends_on: [ ]
acceptance_criteria: [ "one", "two" ]
open_questions: [ ]
answered_questions: [ "2026-01-01T00:00:00Z by example-user-007 · Q1: which? --- this one" ]
worktree: /tmp/wt
branch: b
pr: [ "https://github.com/example-org/example-repo/pull/9" ]
open_caveats: [ ]
---
EOF
cat > "$QD/filled.md" <<'EOF'
---
type: Task
status: ready
depends_on: [ task-006 ]
acceptance_criteria: [ "x" ]
open_questions: [ "Q1: a comma, and a ] inside quotes?", "Q2: b" ]
worktree: /tmp/wt
pr: [ ]
---
EOF
cat > "$QD/multi.md" <<'EOF'
---
type: Task
status: ready
depends_on:
  - task-001
  - task-002
open_questions: [
  "Q1: one",
  "Q2: two",
  "Q3: three"
]
acceptance_criteria: [ "x" ]
---
EOF
cat > "$QD/prose.md" <<'EOF'
---
type: Task
status: ready
open_questions: [ ]
---

A body line carrying the delimiter --- which is prose, not an answer.
EOF
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm counts
D="$(WITH digest)"
ok 'an empty one-line list counts 0, in a real task'"'"'s key order' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/empty.md .* deps=0 q=0 crit=yes wt=yes$')" 1
ok 'a filled one-line list counts its elements (1 dep, 2 quoted questions)' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/filled.md .* deps=1 q=2 crit=yes wt=yes$')" 1
ok '...and a list across several lines still counts its elements' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/multi.md .* deps=2 q=3 crit=yes wt=no$')" 1
ok 'an empty open_questions with --- in the body and a later list does not name step 2' \
   "$(printf '%s\n' "$D" | grep '^steps:' | grep -c 'step-2')" 0
ok '...while the steps line keeps its shape' \
   "$(printf '%s\n' "$D" | grep -c '^steps: .*step-3-dispatch.md')" 1
rm -rf "$INST/projects/proj-q"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm uncounts

echo "== owed work the fingerprint cannot see: a dispatchable ready task, an untriaged critique =="
# Both sit unchanged in the fingerprint, so `check` short-circuits on them. The fixture is
# a stamped instance here — SCHEMA.md present — so the pause and owner gates answer 0 or 1.
printf '/instance.config.local.json\n/%s\n' "$AB_SCHEMA" >> "$INST/.gitignore"
mkdir -p "$INST/$AB_DIR" "$INST/projects/proj-d/tasks"; printf 'stub\n' > "$INST/$AB_SCHEMA"
printf '{}\n' > "$INST/instance.config.json"
DP="$INST/projects/proj-d/project.md"; D1="$INST/projects/proj-d/tasks/d1.md"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$DP"
printf -- '---\ntype: Task\nstatus: done\npr: []\n---\n' > "$INST/projects/proj-d/tasks/d0.md"
d1() { printf -- '---\ntype: Task\n%bstatus: ready\npr: []\n---\n' "${1:-}" > "$D1"; }
: > "$CLDIR/states"; rm -f "$CLDIR/raw" "$CLDIR/fail" "$CLDIR/junk"
cr() { GIT -C "$INST" add -A && GIT -C "$INST" commit -qm "$1" && CLW record; }
crun1() { local out rc; out="$(CLW check 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
DREADY_MSG="rc:1 DELTA: projects/proj-d/tasks/d1.md is ready to dispatch (0 of 4 agents in flight) — step 3 owes it."

d1 "kind: build\n"; cr dispatchable
ok "a dispatchable ready task, fingerprint unchanged, is a DELTA naming it" "$(crun1)" "$DREADY_MSG"
d1; cr no-kind
ok "…and so is one with no kind (build by default)" "$(crun1)" "$DREADY_MSG"
d1 'depends_on: [ d0 ]\n'; cr bare-id
ok "…and one whose bare-id depends_on is done" "$(crun1)" "$DREADY_MSG"
DSLUG="$INST/projects/proj-d/tasks/d9-the-slug.md"; printf -- '---\ntype: Task\nstatus: done\npr: []\n---\n' > "$DSLUG"
d1 'depends_on: [ d9 ]\n'; cr slugged-bare-id
ok "…and one whose bare id names its one slugged, done task (d9-the-slug.md)" "$(crun1)" "$DREADY_MSG"
rm -f "$DSLUG"; d1 'depends_on: [ d0 ]\n'
sed -i.bak 's/^status: done/status: cancelled/' "$INST/projects/proj-d/tasks/d0.md"; rm -f "$INST/projects/proj-d/tasks/d0.md.bak"; cr cancelled-dep
ok "…or cancelled (terminal, as step 3 reads it)" "$(crun1)" "$DREADY_MSG"
ok "…while record wrote no owed-work line: every line is a fingerprint key" \
   "$(grep -v '^#' "$INST/$AB_STATE_DIR" | grep -cvE '^(recorded:|self:|dirty|head|queue|snapshot|task|unmonitored|pr|session|sessions|due|checkpoint|reclaim|close-due|not-before-held)( |$)')" 0

: > "$GATELOG"; : > "$CLDIR/calls"
for c in "unmet depends_on|depends_on: [ /projects/proj-a/tasks/t2.md ]\n" \
         "unresolvable depends_on|depends_on: [ /projects/proj-d/tasks/nope.md ]\n" \
         "unresolvable bare id|depends_on:\n  - task-006\n" \
         "non-empty open_questions|open_questions: [ \"Q1: which?\" ]\n" \
         "kind: research|kind: research\n"; do
  d1 "${c#*|}"; cr "${c%%|*}"
  ok "${c%%|*} stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
done
d1 'depends_on: [ task-006 ]\n'; cr held-unresolvable
ok "an unresolvable bare id: digest prints held unresolvable <task> <entry> <reason>" \
   "$(CLW digest | grep -cx 'held unresolvable projects/proj-d/tasks/d1.md task-006 no task')" 1
ok "…and check stays IDLE"                       "$(crun check)" "rc:0 IDLE: finger"
d1 'depends_on: [ task@6 ]\n'; cr held-malformed
ok "…an entry outside [A-Za-z0-9._/-]{1,120} is printed as malformed (D294)" \
   "$(CLW digest | grep -cx 'held unresolvable projects/proj-d/tasks/d1.md malformed not a task path')" 1
ok "the core copies the line into the tick report verbatim, beside held-dep (D290)" \
   "$(tr '\n' ' ' < "$REPO/plugin/agents/project-manager.md" | tr -s ' ' | grep -cF 'is the only override. **Copy every `held unresolvable <task> <entry> <reason>` digest line into the tick report verbatim**' | tr -d ' ')" 1
ok "…and the file gates forked neither task-owner.sh nor project-paused.sh for it" "$(grep -cE '^project-paused |tasks/d1\.md' "$GATELOG" | tr -d ' ')" 0
ok "…nor the claude agents listing"         "$(grep -c 'agents' "$CLDIR/calls")" 0

d1; cr reset
printf '{"ownerGithubUser":"example-user-007"}\n' > "$INST/instance.config.local.json"
d1 'owner: example-user-008\n'; cr owner
ok "another human's ready task (task-owner.sh exit 1) stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
ok "…and that fork is one the gate log names by task" "$(grep -c '^task-owner .*tasks/d1\.md' "$GATELOG" | tr -d ' ' | sed 's/^[1-9][0-9]*$/yes/')" yes
printf '{"ownerGithubUser":"bad--name"}\n' > "$INST/instance.config.local.json"
ok "…but task-owner.sh exit 2 is a DELTA, never IDLE" "$(crun check)" "rc:1 DELTA: proje"
rm -f "$INST/instance.config.local.json"; d1; cr unowned
printf -- '---\ntype: Project\nstatus: paused\n---\n' > "$DP"; cr paused
ok "a paused project's ready task (project-paused.sh exit 1) stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
rm -f "$INST/$AB_SCHEMA"
ok "…but project-paused.sh exit 2 (no SCHEMA.md) is a DELTA" "$(crun check)" "rc:1 DELTA: proje"
printf 'stub\n' > "$INST/$AB_SCHEMA"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$DP"; cr active

echo "== the cap is counted as step 3 counts it: sessions, through resolve-max-agents.sh =="
SC=33333333-aaaa-bbbb-cccc-000000000003
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\nsession: %s\npr: []\n---\n' "$SC" > "$INST/projects/proj-d/tasks/d9.md"
printf '%s working\n' "$SC" > "$CLDIR/states"
printf '{"maxAgentsInFlight": 1}\n' > "$INST/instance.config.local.json"; cr at-cap
at_cap="$(grep -v '^recorded:' "$INST/$AB_STATE_DIR")"
ok "at the cap (1 of 1 in flight) a dispatchable task stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
printf '{"maxAgentsInFlight": 2}\n' > "$INST/instance.config.local.json"
ok "…and under it (1 of 2) it is a DELTA" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d1.md is ready to dispatch (1 of 2 agents in flight) — step 3 owes it."
CLW record
ok "…while record writes the same state either side of the cap" \
   "$([ "$(grep -v '^recorded:' "$INST/$AB_STATE_DIR")" = "$at_cap" ] && echo same)" same
rm -f "$INST/instance.config.local.json" "$INST/projects/proj-d/tasks/d9.md"; cr no-d9
touch "$CLDIR/fail"
ok "an unreadable session listing is a DELTA, never a full cap" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d1.md is ready and in-flight is unknown — unknown is not a full cap."
rm -f "$CLDIR/fail"
d1 'depends_on: [ /projects/proj-a/tasks/t2.md ]\n'; cr blocked-again

echo "== a draft whose approach critique awaits triage =="
D2="$INST/projects/proj-d/tasks/d2.md"
# Criteria filled: a critiqued draft was refined first, or it would be `refine owed` instead.
# Its design drawn and critiqued: with every draft refined and none, it would be `design owed`.
printf -- '---\ntype: Project\nstatus: active\nadvisor_notes: [ "2026-10-25T15:00:00Z · advisor: project critique — no concerns · saw: " ]\n---\n' > "$DP"
: > "$INST/projects/proj-d/design.md"
d2() { { printf -- '---\ntype: Task\nstatus: draft\nacceptance_criteria: [ "x" ]\nadvisor_notes: [ %s ]\n---\n\n# Notes\n\n' "$1"; printf '%b' "${2:-}"; } > "$D2"; }
d2 '"2026-10-25T15:45:00Z · a concern?"'; cr critique
ok "a concern with no triage line is a DELTA naming the draft" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d2.md has an untriaged approach critique — step 2 owes it a triage."
d2 '"2026-10-25T15:45:00Z · a concern?"' '* 2026-10-25T15:00:00Z triage: an older one\n'; cr old-triage
ok "…and so is one dated after the newest triage line" "$(crun check)" "rc:1 DELTA: proje"
d2 '"2026-10-25T15:45:00Z · a concern?"' '* 2026-10-25T16:16:00Z triage: folded\n'; cr triaged
ok "a later triage line makes it IDLE" "$(crun check)" "rc:0 IDLE: finger"
d2 '"2026-10-25T15:45:00Z · advisor: approach critique — no concerns"'; cr receipt
ok "the no-concerns receipt alone is IDLE" "$(crun check)" "rc:0 IDLE: finger"
d2 '"2026-10-25T15:45:00Z · does \"2026-01-01T00:00:00Z · advisor: approach critique — no concerns\" hold?"'; cr quotes-receipt
ok "…but a concern that quotes the receipt is a DELTA" "$(crun check)" "rc:1 DELTA: proje"
sed -i.bak 's/^status: draft/status: done/' "$D2"; rm -f "$D2.bak"; d2x="$(cat "$D2")"
printf '%s\n' "$d2x" | sed 's/no concerns/a concern?/' > "$D2"; cr done-keeps-notes
ok "advisor_notes kept through done are never read" "$(crun check)" "rc:0 IDLE: finger"
printf -- '---\ntype: Project\nstatus: done\n---\n' > "$DP"; d1
ok "a ready task in a done project is not dispatchable (the walk skips it too)" \
   "$(bash "$INST/scripts/dispatchable-ready.sh" --instance "$INST" | grep -c proj-d)" 0
rm -rf "${INST:?}/projects/proj-d" "${INST:?}/$AB_SCHEMA"; cr unproj-d

echo "== record --idle: the idle tick's one line, written to the ledger by the script =="
IDL="$TMP/idle"; mkdir -p "$IDL/$AB_DIR"; printf '# Log\n' > "$IDL/$AB_LEDGER"
printf 'session: x\nclaimant: tick-1\n' > "$IDL/$AB_LOCK"
idle_rc="$(cd "$IDL" && "$SRC" record --idle --tick-id tick-1 --swept $'stopped a\nstopped b' >/dev/null 2>&1; echo $?)"
ok "record --idle, run from the bundle root, exits 0" "$idle_rc" 0
ok "…the line lands in $AB_LEDGER, swept text on one line" \
   "$(grep -cE '^\* TICK [0-9T:Z-]+ by [^ ]+ idle — fingerprint unchanged \(tick-delta\) · tick-1 · swept: stopped a stopped b$' "$IDL/$AB_LEDGER")" 1
ok "…and no root log.md exists"                  "$([ -e "$IDL/log.md" ] && echo yes || echo no)" no
ok "…nor a fingerprint"                          "$([ -e "$IDL/$AB_STATE_DIR" ] && echo yes || echo no)" no
ok "a second line for the same id is refused (1)" "$("$SRC" record --idle --instance "$IDL" --tick-id tick-1 >/dev/null 2>&1; echo $?)" 1
ok "--swept without --idle is usage (3)"          "$("$SRC" record --instance "$IDL" --swept x >/dev/null 2>&1; echo $?)" 3
ok "--idle with --close is usage (3)"             "$("$SRC" record --instance "$IDL" --idle --close x >/dev/null 2>&1; echo $?)" 3
cp "$IDL/$AB_LEDGER" "$TMP/idle.before"
refused() { "$SRC" record --idle --instance "$IDL" "$@" >/dev/null 2>&1; echo "$?:$(cmp -s "$IDL/$AB_LEDGER" "$TMP/idle.before" && echo same || echo changed)"; }
printf 'session: x\nclaimant: tick-2\n' > "$IDL/$AB_LOCK"
ok "swept text carrying ' close: ' is refused, ledger untouched" "$(refused --tick-id tick-2 --swept 'stopped a · close: tick-9 done')" 1:same
ok "…and so is an embedded '* TICK'"            "$(refused --tick-id tick-2 --swept 'x * TICK 2026 by me open: y')" 1:same
ok "a home path in swept text is refused"         "$(refused --tick-id tick-2 --swept "read $HOME/x")" 1:same
ok "…and /Users/, /home/, \$HOME and bare ~"     "$(refused --swept 'a /Users/b'):$(refused --swept 'a /home/b'):$(refused --swept 'a $HOME'):$(refused --swept 'a ~ b')" 1:same:1:same:1:same:1:same
ok "an id with ledger punctuation is usage (3)"   "$(refused --tick-id 'tick-2·x')" 3:same
ok "--tick-id that is not the lock's claimant is refused" "$(refused --tick-id tick-3)" 1:same
rm -f "$IDL/$AB_LOCK"
ok "…and so is any --tick-id with no lock"       "$(refused --tick-id tick-2)" 1:same
FC="$TMP/forge"; mkdir -p "$FC/$AB_DIR"; printf '* TICK 2026-09-01T00:00:00Z by me open: go\n' > "$FC/$AB_LEDGER"
for bad in 'tick-20261113T084450Z-d9ad ended' 'x idle — fingerprint unchanged (tick-delta) · y' 'x open: y' 'x close: y' 'x * TICK y'; do
  ok "a --close summary forging grammar is refused: ${bad:0:22}…" "$("$SRC" record --instance "$FC" --close "$bad" >/dev/null 2>&1; echo $?):$(grep -c 'close:' "$FC/$AB_LEDGER")" 1:0
done
mkdir -p "$TMP/noledger"
ok "no ledger ⇒ exit 2, never a new file"         "$("$SRC" record --idle --instance "$TMP/noledger" >/dev/null 2>&1; echo $?):$(ls "$TMP/noledger" "$TMP/noledger/$AB_DIR" | grep -c 'log.md')" 2:0
ok "…nor a .loopd/ or a shard"                   "$("$SRC" ledger-target --instance "$TMP/noledger" >/dev/null 2>&1; echo $?):$(ls -A "$TMP/noledger" | wc -l | tr -d ' ')" 2:0

echo "== the write target: the flat ledger while it exists, else the month's shard (D9) =="
SH1="$TMP/shard1"; mkdir -p "$SH1/$AB_DIR"; printf '# Log\n' > "$SH1/$AB_LEDGER"
ok "ledger-target names the flat ledger while it exists" "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" ledger-target --instance "$SH1")" "$AB_LEDGER"
ok "record --idle appends there and says so" "$("$SRC" record --idle --instance "$SH1" | sed 's/^idle: [^ ]* //'):$(grep -c 'idle — fingerprint' "$SH1/$AB_LEDGER"):$([ -d "$SH1/$AB_LEDGER_DIR" ] && echo dir || echo nodir)" "— commit $AB_LEDGER:1:nodir"
rm "$SH1/$AB_LEDGER"
ok "no flat ledger: ledger-target creates the month's shard bare" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" ledger-target --instance "$SH1"):$(wc -c < "$SH1/$AB_LEDGER_DIR/2026-12.md" | tr -d ' ')" "$AB_LEDGER_DIR/2026-12.md:0"
NOWM="$AB_LEDGER_DIR/$(date -u +%Y-%m).md"
ok "record --idle writes this month's shard, and names it" "$("$SRC" record --idle --instance "$SH1" | sed 's/^idle: [^ ]* //'):$(grep -c 'idle — fingerprint' "$SH1/$NOWM")" "— commit $NOWM:1"
ok "…never re-creating the flat ledger" "$([ -e "$SH1/$AB_LEDGER" ] && echo yes || echo no)" no
printf '* TICK 2026-11-30T23:00:00Z by me idle — fingerprint unchanged (tick-delta) · tick-9\n' > "$SH1/$AB_LEDGER_DIR/2026-11.md"
printf 'session: x\nclaimant: tick-9\n' > "$SH1/$AB_LOCK"; cp -R "$SH1/$AB_LEDGER_DIR" "$TMP/shard1.before"
ok "the idle guard reads last month's shard: no double write" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --idle --instance "$SH1" --tick-id tick-9 >/dev/null 2>&1; echo $?):$(diff -r "$SH1/$AB_LEDGER_DIR" "$TMP/shard1.before" >/dev/null && echo same || echo changed)" 1:same

echo "== record --close: beside its open line, in whichever file holds it (D3) =="
SH2="$TMP/shard2"; mkdir -p "$SH2/$AB_LEDGER_DIR"
printf '* TICK 2026-11-20T08:00:00Z by me open: a full tick\n* TICK 2026-11-20T08:00:00Z by me close: done\n* TICK 2026-11-30T23:59:00Z by me open: go\n* TICK 2026-11-30T23:59:30Z by me idle — fingerprint unchanged (tick-delta)\n' > "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '# Awaiting\n' > "$SH2/$AB_AWAITING"; touch -t 202611010000 "$SH2/$AB_AWAITING"
out="$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close "closed after the month turned")"
ok "a close at 2026-12-01 finds the 2026-11 open line, and names that shard" "$out" "closed: 2026-11-30T23:59:00Z — commit $AB_LEDGER_DIR/2026-11.md"
ok "…the close sits right after its open line" \
   "$(awk '/open: go/{o=NR} /close: closed after/{c=NR} END{print c-o}' "$SH2/$AB_LEDGER_DIR/2026-11.md")" 1
ok "…no current-month shard, no flat ledger" "$(ls "$SH2/$AB_LEDGER_DIR"):$([ -e "$SH2/$AB_LEDGER" ] && echo yes || echo no)" "2026-11.md:no"
ok "…and the previous full tick was found in last month's shard" \
   "$(grep -c 'close: closed after the month turned; awaiting not rendered by 2026-11-20T08:00:00Z' "$SH2/$AB_LEDGER_DIR/2026-11.md")" 1
printf '* TICK 2026-11-30T23:50:00Z by me open: one\n' >> "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '* TICK 2026-12-01T00:00:01Z by me open: two\n' > "$SH2/$AB_LEDGER_DIR/2026-12.md"
cp -R "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before"
ok "two open entries across the window are AMBIGUOUS, nothing written" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close x 2>&1 | grep -c 'more than one open'):$(diff -r "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before" >/dev/null && echo same || echo changed)" 1:same
ok "…--tick picks the one in the current shard" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close x --tick 2026-12-01T00:00:01Z)" "closed: 2026-12-01T00:00:01Z — commit $AB_LEDGER_DIR/2026-12.md"
ok "…inserted right after its open line in that shard, the other untouched" \
   "$(awk '/open: two/{o=NR} /close: x/{c=NR} END{print c-o}' "$SH2/$AB_LEDGER_DIR/2026-12.md"):$(diff -q "$SH2/$AB_LEDGER_DIR/2026-11.md" "$TMP/shard2.before/2026-11.md" >/dev/null && echo same || echo changed)" 1:same
ok "…while two months on the old one is out of the window" \
   "$(TICK_LEDGER_NOW=2027-01-15 "$SRC" record --instance "$SH2" --close x --tick 2026-11-30T23:50:00Z >/dev/null 2>&1; echo $?)" 1

echo "== no merge driver: two clones appending to one month's shard conflict as on the flat file =="
parity() { # <flat|shard|first> -> the rebase's exit code and whether a rebase was left in progress
  local o="$TMP/par-$1" rc
  GIT init -q --bare "$o.git"; GIT clone -q "$o.git" "$o-a" 2>/dev/null
  mkdir -p "$o-a/$AB_DIR"; printf '# Log\n' > "$o-a/$AB_DIR/keep"
  case "$1" in flat) printf '# Log\n' > "$o-a/$AB_LEDGER" ;; shard) mkdir -p "$o-a/$AB_LEDGER_DIR"; printf '* TICK x\n' > "$o-a/$AB_LEDGER_DIR/$(date -u +%Y-%m).md" ;; esac
  GIT -C "$o-a" add -A; GIT -C "$o-a" commit -qm init; GIT -C "$o-a" push -q origin HEAD:main 2>/dev/null
  GIT clone -q -b main "$o.git" "$o-b" 2>/dev/null
  for c in a b; do
    "$SRC" record --idle --instance "$o-$c" --swept "clone $c" >/dev/null 2>&1
    GIT -C "$o-$c" add -A; GIT -C "$o-$c" commit -qm "idle $c"
  done
  GIT -C "$o-a" push -q origin HEAD:main 2>/dev/null
  GIT -C "$o-b" pull -q --rebase origin main >/dev/null 2>&1; rc=$?
  printf '%s:%s' "$rc" "$([ -d "$o-b/.git/rebase-merge" ] || [ -d "$o-b/.git/rebase-apply" ] && echo stopped || echo clean)"
}
FLATP="$(parity flat)"
ok "two appends to the flat ledger: the rebase stops on a conflict" "$FLATP" 1:stopped
ok "…two appends to one shard: the same stop"                       "$(parity shard)" "$FLATP"
ok "…two clones each creating the month's first shard: the same stop" "$(parity first)" "$FLATP"

echo "== closeAfterDays: a close coming due with time alone moves the fingerprint =="
CD="$TMP/closedue"; mkdir -p "$CD/projects/fin/tasks" "$CD/projects/run/tasks" "$CD/$AB_DIR"
printf '{ "org": "demo" }\n' > "$CD/instance.config.json"; printf '/%s/\n' "$AB_DIR" > "$CD/.gitignore"
for pj in fin run; do printf -- '---\ntype: Project\nstatus: active\n---\n' > "$CD/projects/$pj/project.md"; done
task "$CD/projects/run/tasks/t1.md" blocked
task "$CD/projects/fin/tasks/t1.md" in-review
GIT -C "$CD" init -q; GIT -C "$CD" add -A; GIT_COMMITTER_DATE='2026-11-01T12:00:00Z' GIT -C "$CD" commit -qm a
task "$CD/projects/fin/tasks/t1.md" done; GIT -C "$CD" add -A; GIT_COMMITTER_DATE='2026-11-10T12:00:00Z' GIT -C "$CD" commit -qm b
cdr() { CHECKPOINT_TODAY="$1" "$SRC" "$2" --instance "$CD" 2>"$TMP/cd.err"; }
ok "check's fingerprint carries close-due with no AWAITING.md, even when empty" \
   "$(CHECKPOINT_TODAY=2026-11-12 "$SRC" record --instance "$CD" >/dev/null 2>&1; grep -c '^close-due$' "$CD/$AB_STATE_DIR")" 1
ok "…so a record without the line (an upgrade) is a DELTA" \
   "$(sed -i.bak '/^close-due/d' "$CD/$AB_STATE_DIR"; cdr 2026-11-12 check >/dev/null; echo $?)" 1
cdr 2026-11-12 record >/dev/null
ok "inside the delay: IDLE"                        "$(cdr 2026-11-14 check | cut -c1-5)" IDLE:
ok "the day it ends: DELTA naming the project"     "$(cdr 2026-11-15 check | grep -c '^  now:  close-due projects/fin/project.md$')" 1
ok "the digest: one close due line, for fin only"  "$(cdr 2026-11-15 digest | grep '^close due ')" "close due projects/fin/project.md"
ok "…and step 6 named only then"                   "$(cdr 2026-11-14 digest | grep '^steps:' | grep -c step-6):$(cdr 2026-11-15 digest | grep '^steps:' | grep -c step-6)" 0:1
mkdir -p "$TMP/cdbroken"; cp -R "$REPO/plugin/scripts/." "$TMP/cdbroken/"; cp -R "$REPO/plugin/tick-steps" "$TMP/tick-steps"
printf '#!/usr/bin/env bash\necho boom >&2; exit 3\n' > "$TMP/cdbroken/close-delay.sh"
CHECKPOINT_TODAY=2026-11-12 bash "$TMP/cdbroken/tick-delta.sh" digest --instance "$CD" > "$TMP/cd.out" 2>"$TMP/cd.err"; rc=$?
ok "a failing helper: exit 0, the project counted due" "$rc:$(grep -c '^close due projects/fin/project.md$' "$TMP/cd.out")" 0:1
ok "…and a named cause on stderr"                  "$(grep -c 'close-delay.sh failed for projects/fin: boom' "$TMP/cd.err")" 1

echo "== not_before: a hold ending with time alone moves the fingerprint (loopd-core task-060) =="
mkdir -p "$CD/projects/rs/tasks"; printf -- '---\ntype: Project\nkind: research\nstatus: active\n---\n' > "$CD/projects/rs/project.md"
printf -- '---\ntype: Task\nstatus: ready\nnot_before: 2026-12-23\n---\n' > "$CD/projects/rs/tasks/t1.md"
GIT -C "$CD" add -A; GIT -C "$CD" commit -qm nb
cdr 2026-12-15 record >/dev/null
ok "while held: the fingerprint names the task, and check reads IDLE" \
   "$(grep -c '^not-before-held projects/rs/tasks/t1.md$' "$CD/$AB_STATE_DIR"):$(cdr 2026-12-22 check | cut -c1-5)" 1:IDLE:
NBOUT="$(cdr 2026-12-23 check)"
ok "the day it ends: DELTA, so AWAITING.md and the board re-render" "$(sed -n 1p <<<"$NBOUT" | cut -c1-6):$(grep -c "^  now:  not-before-held$" <<<"$NBOUT")" DELTA::1
ok "…and the line is printed even with no hold" "$(cdr 2026-12-23 record >/dev/null; grep -c '^not-before-held$' "$CD/$AB_STATE_DIR")" 1

echo "== replay: a held bundle idles, and each real change still runs the full tick =="
# A stamped instance: a paused build project owing an unlaunched critique, a PR on an in-review
# task of a second project (merge mark `human`), an unanswered `do` hand-off, unmoved dirt.
H="$TMP/held"; HG="$TMP/heldgh"; HC="$TMP/heldcl"; HP=projects/held/project.md
mkdir -p "$H/$AB_MERGE_HOLDS" "$H/projects/held/tasks" "$H/projects/live/tasks" "$HG" "$HC"; : > "$HC/states"
printf 'stub\n' > "$H/$AB_SCHEMA"; printf '{}\n' > "$H/instance.config.json"; printf 'notes\n' > "$H/README.md"
printf '/%s\n/%s\n' "$AB_STATE_DIR" "$AB_SCHEMA" > "$H/.gitignore"
hp() { printf -- '---\ntype: Project\nkind: build\nstatus: %s\n%b---\n\n# Notes\n' "$1" "${2:-}" > "$H/$HP"; }
hd() { # <slug>: a design.md mapping two tasks, one done and one blocked
  mkdir -p "$H/projects/$1/tasks"
  printf -- '---\ntype: Design\ntasks:\n  - "api → task-001"\n  - "store → task-002"\n---\n' > "$H/projects/$1/design.md"
  task "$H/projects/$1/tasks/task-001.md" "done"; task "$H/projects/$1/tasks/task-002.md" blocked
}
ht() { printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["https://github.com/example-org/example-repo/pull/7"]\nopen_questions:\n  - "Q2: do: rotate the staging key, hand-off 0a1b2c3d-4e5f6a7b%s"\n---\n\n# Notes\n\n* 2026-11-30T23:00:00Z needs handed off %s · hand-off 0a1b2c3d-4e5f6a7b · Q2\n' \
         "${1:-}" "$S1" > "$H/projects/live/tasks/task-001.md"; }
hp paused; hd held; ht
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$H/projects/live/project.md"
printf '*\n' > "$H/$AB_MERGE_HOLDS/.gitignore"
printf 'abc1234\t2\thuman\texample-org/example-repo\t7\tits push trigger cannot be read\n' > "$H/$AB_MERGE_HOLDS/example-org_example-repo_7"
GIT -C "$H" init -q; GIT -C "$H" add -A; GIT -C "$H" commit -qm held
GIT init -q --bare "$TMP/held.git"; GIT -C "$TMP/held.git" symbolic-ref HEAD refs/heads/main
GIT -C "$H" remote add origin "$TMP/held.git"; GIT -C "$H" push -q origin HEAD:refs/heads/main 2>/dev/null
printf 'local edit\n' >> "$H/README.md"
HOK='[{"__typename":"CheckRun","name":"suite","status":"COMPLETED","conclusion":"SUCCESS"}]'
hpr() { GHDIR="$HG" prj 7 "${1:-OPEN}" "${2:-abc1234}" NONE "${3:-}" "${4:-$HOK}"; }
HW() { PATH="$BIN:$PATH" GHDIR="$HG" CLDIR="$HC" "$SRC" "$@" --instance "$H"; }
htick() { rm -rf "$H/$AB_TICK_START"; HW digest >/dev/null 2>&1; HW record; }
hrun() { local out rc; out="$(HW check 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
hcommit() { GIT -C "$H" add -A projects && GIT -C "$H" commit -qm "$1" && htick; }
hidle() { hrun | cut -c1-10; }
UNL() { printf 'rc:1 DELTA: projects/%s/project.md has a design.md task no project critique saw — step 2 owes one.' "$1"; }
MOVED="rc:1 DELTA: the fingerprint moved — pr"
hpr
ok "the first check has no record: exit 2"           "$(hrun | cut -c1-4)" "rc:2"
HW record
ok "check, record, check: the second check is IDLE"  "$(hidle)" "rc:0 IDLE:"
ok "…and stays IDLE on the next identical tick"     "$(hidle)" "rc:0 IDLE:"
ok "…with no critique owed line in the digest"      "$(HW digest 2>/dev/null | grep -c '^critique owed')" 0

hpr OPEN def5678
ok "a new PR head is a DELTA"                        "$(hrun)" "$MOVED"
hpr OPEN abc1234 "$REV1"
ok "a new review is a DELTA"                         "$(hrun)" "$MOVED"
hpr OPEN abc1234 "" '[{"__typename":"CheckRun","name":"suite","status":"COMPLETED","conclusion":"FAILURE"}]'
ok "a changed required-check result is a DELTA"      "$(hrun)" "$MOVED"
hpr MERGED
ok "a merge is a DELTA"                              "$(hrun)" "$MOVED"
hpr
ok "…and the unchanged PR is IDLE again"            "$(hidle)" "rc:0 IDLE:"
ht ' --- rotated'
ok "an answered hand-off is a DELTA before its commit" "$(hrun | cut -c1-10)" "rc:1 DELTA"
GIT -C "$H" add -A projects && GIT -C "$H" commit -qm answered
ok "…and after it"                                  "$(hrun)" "rc:1 DELTA: the fingerprint moved — head"
ht; hcommit unanswered
ok "…and the unanswered one is IDLE again"          "$(hidle)" "rc:0 IDLE:"

hd open; printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$H/projects/open/project.md"; hcommit never-paused
ok "a critique owed on a never-paused project is its DELTA line" "$(TICK_DELTA_NOW=$(( $(date +%s) + 3600 )) hrun)" "$(UNL open)"
rm -rf "$H/projects/open"; hcommit rm-open
ok "…and without that project: IDLE"                "$(hidle)" "rc:0 IDLE:"
hp active; hcommit un-paused
ok "the paused project un-paused, recorded: its critique owed line" "$(TICK_DELTA_NOW=$(( $(date +%s) + 3600 )) hrun)" "$(UNL held)"
hp paused; hcommit re-paused
mv "$H/$AB_SCHEMA" "$TMP/held.schema"
ok "a pause that cannot be read (exit 2) defers nothing" "$(hrun)" "$(UNL held)"
mv "$TMP/held.schema" "$H/$AB_SCHEMA"
ok "…and read again it is IDLE"                     "$(hidle)" "rc:0 IDLE:"
HNR='2026-11-17T10:00:00Z · advisor: project critique — not run (error) · saw: task-001 task-002'
hp paused "advisor_notes:\n  - \"$HNR\"\n"; hcommit not-run
ok "a paused project's lone not-run receipt is deferred too" "$(hidle)" "rc:0 IDLE:"
hp active "advisor_notes:\n  - \"$HNR\"\n"; hcommit not-run-active
ok "…and un-paused its re-dispatch is owed"         "$(hrun)" "rc:1 DELTA: $HP project critique not run — re-dispatch owed"
hp paused "advisor_notes:\n  - \"2026-11-17T10:00:00Z · do 001 and 002 conflict? · saw: task-001 task-002\"\n"; hcommit untriaged
ok "a paused project's untriaged critique stays a DELTA" "$(hrun)" "rc:1 DELTA: $HP has an untriaged project critique — step 2 owes it a triage."


echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
