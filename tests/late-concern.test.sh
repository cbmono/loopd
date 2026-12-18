#!/usr/bin/env bash
# late-concern.test.sh — a critique concern that lands after promotion: merge-hold.sh holds
# the merge on an open late concern, on the first one's owed redo round and on an early
# promote with no ran receipt; tick-delta.sh owes triage, retry and redo past `draft`;
# plugin/scripts/dispatchable-ready.sh holds an undispatched task; and steps 2-4 say so.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/late-concern.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.name=t \
  -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null \
  -c init.defaultBranch=main "$@"; }

INST="$TMP/inst"; T="$INST/projects/p/tasks/task-001.md"
mkdir -p "$INST/projects/p/tasks" "$INST/scripts"
cp -R "$S/." "$INST/scripts/"; cp -R "$REPO/plugin/tick-steps" "$INST/tick-steps"
. "$S/bundle-paths.sh"
printf '/%s\n' "$AB_STATE_DIR" > "$INST/.gitignore"; printf '{}\n' > "$INST/instance.config.json"
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$INST/projects/p/project.md"
GIT -C "$INST" init -q
N=$'\n'

NC='2026-12-01T09:00:00Z · advisor: approach critique — no concerns'
NR1='2026-12-01T09:00:00Z · advisor: approach critique — not run (error)'
GATE='2026-12-01T11:00:00Z · Does the hold survive a rebase? [class: gate]'
D='* 2026-12-01T10:00:00Z DISPATCH placeholder'
fx() { # <status> <advisor_notes, one per line, or empty> <open_questions, one per line, or empty> [notes body]
  { printf -- '---\ntype: Task\nkind: build\nstatus: %s\nassignee: software-engineer\nacceptance_criteria: [ "x" ]\n' "$1"
    if [ -n "$2" ]; then printf 'advisor_notes:\n'; printf '%s\n' "$2" | sed 's/^/  - "/; s/$/"/'; fi
    if [ -n "$3" ]; then printf 'open_questions:\n'; printf '%s\n' "$3" | sed 's/^/  - "/; s/$/"/'; else printf 'open_questions: [ ]\n'; fi
    printf -- '---\n\n# Notes\n\n%b\n' "${4:-}"; } > "$T"
}
concern() { local out; out="$(bash "$S/merge-hold.sh" concern "$T" 2>&1)"; printf '%s:%s' "$?" "$out"; }
DISP='* DISPATCH 2026-12-01T10:00:00Z · software-engineer · model opus · usage UNKNOWN\n'
TRI='* 2026-12-01T11:30:00Z triage: escalated 1\n'
LC='* 2026-12-01T11:30:00Z late concern Q1\n'
Q1='Q1: advisor: Does the hold survive a rebase? [class: gate]'

echo "== merge-hold.sh concern =="
fx in-review "$NC" "" "$DISP"
ok "no late concern: clear" "$(concern)" "0:clear"
fx in-review "$NC${N}$GATE" "$Q1" "$DISP$TRI$LC"
ok "an open late concern holds" "$(concern)" "1:open Q1"
fx in-review "$NC${N}$GATE" "$Q1 --- keep it" "$DISP$TRI$LC"
ok "the first one answered still holds: its redo round is owed" "$(concern)" "1:owed Q1"
fx in-review "$NC${N}$GATE" "" "$DISP$TRI$LC"
ok "…folded away, the same" "$(concern)" "1:owed Q1"
fx in-review "$NC${N}$GATE" "" "$DISP$TRI$LC* 2026-12-01T12:00:00Z resumed 0f0f0f0f-0000-0000-0000-000000000000 for late concern Q1\n"
ok "a round that carried it releases the hold" "$(concern)" "0:clear"
fx in-review "$NC" "Q2: advisor: Is the cache keyed per tenant? [class: gate] --- " \
   "$DISP$LC* 2026-12-01T12:00:00Z resumed 0f0f0f0f-0000-0000-0000-000000000000 for late concern Q1\n* 2026-12-01T13:00:00Z late concern Q2\n"
ok "a later late concern with an empty answer still holds" "$(concern)" "1:open Q2"
fx in-review "$NC" "Q2: advisor: Is the cache keyed per tenant? [class: gate]" \
   "$DISP$LC* 2026-12-01T12:00:00Z resumed 0f0f0f0f-0000-0000-0000-000000000000 for late concern Q1\n* 2026-12-01T13:00:00Z late concern Q2\n"
ok "a later late concern holds while open" "$(concern)" "1:open Q2"
fx in-review "$NC" "" \
   "$DISP$LC* 2026-12-01T12:00:00Z resumed 0f0f0f0f-0000-0000-0000-000000000000 for late concern Q1\n* 2026-12-01T13:00:00Z late concern Q2\n"
ok "…and the owner's answer releases it: no second redo round" "$(concern)" "0:clear"
EP='* 2026-12-01T09:30:00Z early promote: critiques running\n'
fx in-progress "" "" "$EP$DISP"
ok "an early promote with no receipt holds: unrun" "$(concern)" "1:unrun"
fx in-progress "$NR1" "" "$EP$DISP"
ok "…with only a not-run receipt, the same" "$(concern)" "1:unrun"
fx in-progress "$NC" "" "$EP$DISP"
ok "…a ran receipt clears it" "$(concern)" "0:clear"
fx in-progress "" "" "$DISP"
ok "no early promote: no receipt is required" "$(concern)" "0:clear"

echo "== merge-hold.sh check reads it =="
H="$(printf 'a%.0s' $(seq 40))"
fx in-review "$NC${N}$GATE" "$Q1" "$DISP$TRI$LC"
out="$(bash "$S/merge-hold.sh" check "$T" --head "$H" --instance "$INST" 2>&1)"
ok "check: exit 1, the concern named" "$?:$out" "1:late concern open Q1"
bash "$S/merge-hold.sh" check "$T" --head "$H" --instance "$INST" --record --repo o/r --pr 1 >/dev/null 2>&1
rf="$(bash "$S/clearance-receipt.sh" path --bundle "$INST" --repo o/r --pr 1 --head "$H" 2>/dev/null)"
ok "--record writes the concern verdict to the receipt" "$(awk '$2 == "merge-hold.sh" { print $1 }' "$rf" 2>/dev/null)" concern
fx in-review "$NC" "" "$DISP"
out="$(bash "$S/merge-hold.sh" check "$T" --head "$H" --instance "$INST" 2>&1)"
ok "…and clear without one" "$?:$out" "0:clear"

echo "== tick-delta.sh owes critique work past draft =="
check() { GIT -C "$INST" add -A && GIT -C "$INST" commit -qm fx -q
          "$INST/scripts/tick-delta.sh" record --instance "$INST" >/dev/null 2>&1
          local out; out="$("$INST/scripts/tick-delta.sh" check --instance "$INST" 2>&1)"
          printf 'rc:%s %s' "$?" "$(head -1 <<<"$out")"; }
TP=projects/p/tasks/task-001.md
for st in ready in-review; do
  fx "$st" "$NC${N}$GATE" "" "$DISP"
  ok "$st: an untriaged concern is a DELTA" "$(check)" "rc:1 DELTA: $TP has an untriaged approach critique — step 2 owes it a triage."
done
fx in-review "$NR1" "" "$DISP"
ok "a lone not-run receipt still owes its retry after promotion" "$(check)" "rc:1 DELTA: $TP critique not run — re-dispatch owed"
fx in-review "" "" "$EP$DISP"
ok "an early promote with no receipt owes the launch" "$(check)" "rc:1 DELTA: $TP was promoted early with no critique receipt — step 2 owes its launch."
fx in-review "$NC${N}$GATE" "" "$DISP$TRI$LC"
ok "an answered first late concern owes its redo round" "$(check)" "rc:1 DELTA: $TP late concern Q1 owes its redo round — step 4 resumes it."
fx in-review "$NC${N}$GATE" "" "$DISP$TRI$LC* 2026-12-01T12:00:00Z resumed 0f0f0f0f-0000-0000-0000-000000000000 for late concern Q1\n"
ok "…and nothing once a round carried it" "$(check | cut -c1-10)" "rc:0 IDLE:"
fx in-review "$NC${N}$GATE" "" "$DISP$TRI"
ok "a triaged concern on a promoted task owes nothing" "$(check | cut -c1-10)" "rc:0 IDLE:"
fx in-review "$NC${N}$GATE" "" "$DISP$TRI$LC"
steps() { "$INST/scripts/tick-delta.sh" digest --instance "$INST" 2>/dev/null | tail -n1 | grep -oE 'step-[0-9]' | tr '\n' ' '; }
ok "the digest names step 2 and step 4 for it" "$(steps)" "step-2 step-4 step-5 "
fx in-progress "$NC${N}$GATE" "" "$DISP"
ok "in-progress: the digest names step 2 for an untriaged concern" "$(steps)" "step-2 step-4 "
fx in-progress "$NC${N}$GATE" "" "$DISP$TRI"
ok "…and not once it is triaged" "$(steps)" "step-4 "

echo "== a concern on a ready task not yet dispatched holds dispatch =="
fx ready "$NC${N}$GATE" "$Q1" "$TRI"
ok "open: dispatchable-ready.sh lists nothing" "$(bash "$S/dispatchable-ready.sh" --instance "$INST")" ""
fx ready "$NC${N}$GATE" "" "$TRI* 2026-12-01T11:30:00Z next round: D1 key the cache per tenant\n"
ok "taken as a default: it is dispatchable" "$(bash "$S/dispatchable-ready.sh" --instance "$INST")" "/$TP"
ok "…and step 3 carries the next-round note into the first brief" \
   "$(grep -c 'next round: …` line under the task' "$REPO/plugin/tick-steps/step-3-dispatch.md")" 1

echo "== the steps say so =="
S2="$REPO/plugin/tick-steps/step-2-refine-drafts.md"
flat="$(tr '\n' ' ' < "$S2" | tr -s ' ')"
saw() { case "$flat" in *"$1"*) echo yes ;; *) echo no ;; esac; }
ok "triaged with yolo-default.sh --apply, stopping no round" "$(saw 'is triaged the same way, `yolo-default.sh --apply` included, and stops no working round')" yes
ok "auto writes a next-round note" "$(saw '`* <ISO 8601> next round: D<n> <recommendation>`')" yes
ok "escalate writes the late concern note" "$(saw '`* <ISO 8601> late concern Q<n>`')" yes
ok "one redo round, then the owner" "$(saw 'The task'"'"'s first late concern owes one redo round') $(saw 'A later one holds the task for the owner')" "yes yes"
ok "a ran receipt before merge, by merge-hold.sh" "$(saw 'An early-promoted task merges only with a ran receipt')" yes
ok "step 4 resumes the redo round" "$(grep -c 'merge-hold.sh concern <task-path>' "$REPO/plugin/tick-steps/step-4-advance.md")" 1

echo; echo "late-concern: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
