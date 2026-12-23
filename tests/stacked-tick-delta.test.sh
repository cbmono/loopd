#!/usr/bin/env bash
#
# stacked-tick-delta.test.sh — plugin/scripts/tick-delta.sh check reads dispatchable-ready.sh
# --stacked: a ready `stacked: true` task with one in-review dependency and a fresh stacked.sh fact
# owes step 3, and without the fact it does not; the digest owes step 4 while a dependency
# `--wanted` names has no stacked.sh line under an hour. Fixture: tests/tick-delta.lib.sh.
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"

claude_stub
printf '{}\n' > "$INST/instance.config.json"
printf '/instance.config.local.json\n/%s\n' "$AB_SCHEMA" >> "$INST/.gitignore"
mkdir -p "$INST/$AB_DIR" "$INST/projects/proj-d/tasks"; printf 'stub\n' > "$INST/$AB_SCHEMA"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$INST/projects/proj-d/project.md"
printf -- '---\ntype: Task\nstatus: in-review\npr: []\n---\n' > "$INST/projects/proj-d/tasks/d0.md"
printf -- '---\ntype: Task\nstatus: ready\nstacked: true\ndepends_on: [ d0 ]\npr: []\n---\n' > "$INST/projects/proj-d/tasks/d1.md"
: > "$CLDIR/states"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm stacked && CLW record
chk() { local out rc; out="$(CLW check 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }

FACTS="$INST/$AB_TICK_COST/stackable"; mkdir -p "${FACTS%/*}"
ok "no fact: the stacked task owes nothing" "$(chk | grep -c 'd1.md is ready to dispatch')" 0
printf 'stackable /projects/proj-d/tasks/d0.md abc %s\n' "$(date +%s)" > "$FACTS"
ok "a fresh fact: a DELTA naming the task alone, its stacked-on field trimmed" "$(chk)" \
   "rc:1 DELTA: projects/proj-d/tasks/d1.md is ready to dispatch (0 of 4 agents in flight) — step 3 owes it."

st4() { CLW digest 2>/dev/null | grep '^steps:' | grep -c 'step-4-advance'; }
printf 'checked /projects/proj-d/tasks/d0.md %s\n' "$(date +%s)" > "$FACTS"
ok "digest: a fresh not-stackable check: step 4 not owed for it" "$(st4)" 0
printf 'checked /projects/proj-d/tasks/d0.md %s\n' "$(( $(date +%s) - 7200 ))" > "$FACTS"
ok "digest: no fact under an hour for a wanted dependency: step 4 owed (stacked.sh record)" "$(st4)" 1
sed -i.bak 's/^status: ready$/status: draft/' "$INST/projects/proj-d/tasks/d1.md"
ok "…for a draft stacked task too, so a promotion finds its fact" "$(st4)" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
