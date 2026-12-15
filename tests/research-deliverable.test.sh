#!/usr/bin/env bash
# research-deliverable.test.sh — a never-dispatched research task: plugin/scripts/research-deliverable.sh's predicate and
# grep -c check, the `👉 do` row build-awaiting.sh renders from it (and none where it fails), no
# dispatch, and answer.sh --done's owner close (loopd-core task-051). ok() compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
CHK="$SC/research-deliverable.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/research-deliverable.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 AWAITING_GH_READ=off
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/b"; P="$B/projects/r"; T="$P/tasks"
git init -q --bare "$B.git"; git init -q -b main "$B"
git -C "$B" config user.name "Example Human"; git -C "$B" config user.email t@example.com
mkdir -p "$T" "$P/deliverables" "$P/sources" "$B/.loopd"
printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "u7@example.com" } }\n' > "$B/instance.config.json"
: > "$B/.loopd/AWAITING.md"; printf ".loopd/\n" > "$B/.gitignore"
printf -- '---\ntype: Project\ntitle: "Research"\nkind: research\nstatus: active\ndecisions:\n  - "D1: keep it small"\n---\n' > "$P/project.md"
printf '## A\n## B\n-x marks\nbody\n' > "$P/deliverables/done.md"
printf 'TODO: write it\n' > "$P/deliverables/stub.md"
printf 'x\n' > "$P/sources/s.md"

task() { # <id> <status> <kind or -> [<extra frontmatter line>...] — criteria from stdin, one per line
  local id="$1" st="$2" k="$3" c; shift 3
  { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\n' "$id" "$st"
    [ "$k" = - ] || printf 'kind: %s\n' "$k"
    printf 'acceptance_criteria:\n'
    while IFS= read -r c; do printf '  - "%s"\n' "$c"; done
    printf 'open_questions: [ ]\npr: [ ]\n'
    for c in "$@"; do printf '%s\n' "$c"; done
    printf -- '---\n\n# Context\n\nbody\n\n# Notes\n\n* refined\n'; } > "$T/$id.md"
}
GOOD="\`grep -c '^## ' deliverables/done.md\` prints 2"
NOTODO="\`grep -c TODO: deliverables/done.md\` prints 0"
STUB="\`grep -c TODO: deliverables/stub.md\` prints 0"
printf '%s\n%s\n' "$GOOD" "$NOTODO" | task t1-good ready research
printf '%s\n' "$STUB"               | task t2-stub ready research
printf '%s\n' "$GOOD"               | task t3-dep ready research 'depends_on:' '  - "t2-stub"'
printf '%s\n' "$GOOD"               | task t4-q ready research
perl -pi -e 's/^open_questions: \[ \]$/open_questions:\n  - "Q1: which scope?"/' "$T/t4-q.md"
printf '%s\n' "$STUB"               | task t5-prog in-progress research
printf '%s\n%s\n' "$GOOD" "plain prose" | task t6-nokind ready -
printf '%s\n' "$GOOD"               | task t7-build ready build
printf '%s\n' "$GOOD"               | task t8-sent ready research
printf '* DISPATCH 2026-12-01T00:00:00Z · researcher · model x\n' >> "$T/t8-sent.md"
printf '%s\n' "$GOOD"               | task t4w-blank ready research
perl -pi -e 's/^open_questions: \[ \]$/open_questions:\n  - "Q1: which? ---  "/' "$T/t4w-blank.md"
printf '%s\n' "$GOOD"               | task t9-pr ready research
perl -pi -e 's|^pr: \[ \]$|pr: [ "https://github.com/o/r/pull/9" ]|' "$T/t9-pr.md"
printf '%s\n' "$GOOD"               | task t10-cav ready research 'open_caveats:' '  - "the rollout has not landed"'
printf '%s\n' "$GOOD"               | task t11-arts ready research 'artifacts:' '- /projects/r/deliverables/old.md'
printf '%s\n' "$GOOD"               | task t13-done-slug done research
printf '%s\n' "$GOOD"               | task t12-bare ready research 'depends_on: [ t13 ]'
printf '%s\n' "$GOOD"               | task t14-miss ready research 'depends_on: [ t99 ]'
printf '%s\n' "$GOOD"               | task t15-a done research
printf '%s\n' "$GOOD"               | task t15-b done research
printf '%s\n' "$GOOD"               | task t16-amb ready research 'depends_on: [ t15 ]'
git -C "$B" add -A && git -C "$B" commit -qm init && git -C "$B" remote add origin "$B.git" && git -C "$B" push -q -u origin main

state() { bash "$CHK" "$T/$1.md" 2>/dev/null | sed -n 1p; }
rc() { bash "$CHK" "$T/$1.md" >/dev/null 2>&1; echo $?; }

echo "== the predicate =="
ok "complete: every grep -c criterion holds (a ^ pattern)"     "$(state t1-good)" complete
ok "incomplete: the stub still has its TODO: line"             "$(state t2-stub)" incomplete
ok "an unmet depends_on: ineligible (exit 1)"                  "$(rc t3-dep)" 1
ok "a bare id naming its one slugged, done task: complete"       "$(state t12-bare)" complete
ok "a bare id with no task: ineligible, not a task here"       "$(state t14-miss)" "ineligible: depends_on t99 is not a task here"
ok "a bare id two files share: ineligible, naming both"        "$(state t16-amb)" "ineligible: depends_on t15 is ambiguous: t15-a.md t15-b.md"
ok "an open question: ineligible"                              "$(rc t4-q)" 1
ok "in-progress: eligible"                                     "$(state t5-prog)" incomplete
ok "no kind: inherits research; prose ⇒ unchecked"             "$(state t6-nokind)" unchecked
ok "a build task: ineligible"                                  "$(rc t7-build)" 1
ok "a dispatched task: ineligible"                             "$(rc t8-sent)" 1
ok "a whitespace-only answer is still open: ineligible"        "$(rc t4w-blank)" 1
ok "a pr: entry: ineligible"                                   "$(rc t9-pr)" 1
ok "an open caveat: ineligible"                                "$(rc t10-cav)" 1
ok "the artifact line names the checked file"                  "$(bash "$CHK" "$T/t1-good.md" | sed -n 2p)" "artifact /projects/r/deliverables/done.md"

echo "== the check =="
C="$TMP/c"; mkdir -p "$C/projects/r/tasks" "$C/projects/r/deliverables" "$C/projects/r/sources"
cp "$P/project.md" "$C/projects/r/"; cp "$P/deliverables/"* "$C/projects/r/deliverables/"; printf 'x\n' > "$C/projects/r/sources/s.md"
ln -s ../sources/s.md "$C/projects/r/deliverables/link.md"
one() { T="$C/projects/r/tasks" task t "$@"; bash "$CHK" "$C/projects/r/tasks/t.md" 2>/dev/null | sed -n 1p; }
ok "failing beats not checkable"           "$(printf '%s\nprose\n' "$STUB" | one ready research)" incomplete
ok "zero criteria ⇒ unchecked"             "$(printf '' | one ready research)" unchecked
ok "a path outside deliverables/ ⇒ unchecked" "$(printf '%s\n' "\`grep -c x sources/s.md\` prints 1" | one ready research)" unchecked
ok "a .. segment ⇒ unchecked"              "$(printf '%s\n' "\`grep -c x deliverables/../sources/s.md\` prints 1" | one ready research)" unchecked
ok "a disallowed character ⇒ unchecked"    "$(printf '%s\n' "\`grep -c x deliverables/done.md;id\` prints 1" | one ready research)" unchecked
ok "a symlink out of deliverables/ ⇒ unchecked" "$(printf '%s\n' "\`grep -c x deliverables/link.md\` prints 1" | one ready research)" unchecked
ok "a pattern starting with - is a pattern" "$(printf '%s\n' "\`grep -c -x deliverables/done.md\` prints 1" | one ready research)" complete
ok "a double-quoted pattern ⇒ unchecked"    "$(printf '%s\n' '`grep -c \"TODO:\" deliverables/stub.md` prints 0' | one ready research)" unchecked
ok "a double-backtick span"                "$(printf '%s\n' "\`\` grep -c 'a\`b' deliverables/done.md \`\` prints 0" | one ready research)" complete
ok "a missing file fails"                  "$(printf '%s\n' "\`grep -c x deliverables/none.md\` prints 0" | one ready research)" incomplete
MARK="$TMP/ran"
ok "nothing runs for a disallowed path"    "$(printf '%s\n' "\`grep -c x deliverables/\$(touch $MARK)\` prints 0" | one ready research; [ -e "$MARK" ] && echo ran || echo none)" "unchecked
none"

echo "== the rows, and no dispatch =="
bash "$SC/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
rows() { grep -F "/projects/r/tasks/$1.md)" "$B/.loopd/AWAITING.md" | sed 's/^\* 👉 \*\*do\*\* #[0-9]* — //'; }
ok "complete: review it, then close"   "$(rows t1-good)" "[t1-good](/projects/r/tasks/t1-good.md) · deliverable looks complete: review it, then close; close: \`answer.sh --done projects/r/tasks/t1-good.md\` (recommended: close — every criterion passes)"
ok "incomplete at ready: start or close" "$(rows t2-stub)" "[t2-stub](/projects/r/tasks/t2-stub.md) · start it, or review the deliverable and close it; close: \`answer.sh --done projects/r/tasks/t2-stub.md\` (recommended: start — a criterion still fails)"
ok "in-progress: close only"           "$(rows t5-prog)" "[t5-prog](/projects/r/tasks/t5-prog.md) · review the deliverable and close it; close: \`answer.sh --done projects/r/tasks/t5-prog.md\` (recommended: finish it — a criterion still fails)"
ok "unchecked: no recommendation"      "$(rows t6-nokind)" "[t6-nokind](/projects/r/tasks/t6-nokind.md) · start it, or review the deliverable and close it; close: \`answer.sh --done projects/r/tasks/t6-nokind.md\`"
ok "no row: unmet dep, open question's only row is its answer, build, dispatched" \
  "$(grep -c 'tasks/t3-dep.md)\|\*\*do\*\*.*tasks/t4-q.md)\|tasks/t7-build.md)\|tasks/t8-sent.md)\|\*\*do\*\*.*tasks/t4w-blank.md)\|tasks/t9-pr.md)\|tasks/t10-cav.md)' "$B/.loopd/AWAITING.md")" 0
ok "dispatchable-ready.sh lists no research task" "$(cd "$B" && bash "$SC/dispatchable-ready.sh" 2>/dev/null | grep -c '/t[1-6]-')" 0
ok "step 3: owner row; write no log line for it" "$(grep -c 'owner row; write no log line for it' "$REPO/plugin/tick-steps/step-3-dispatch.md")" 1

echo "== answer.sh --done =="
A="$SC/answer.sh"
done_rc() { (cd "$B" && bash "$A" --done "projects/r/tasks/$1.md" >/dev/null 2>&1); echo $?; }
ok "refused on a build task (exit 3)"       "$(done_rc t7-build)" 3
ok "refused on a dispatched task"           "$(done_rc t8-sent)" 3
ok "refused with an open question"          "$(done_rc t4-q)" 3
ok "refused with a whitespace-only answer"  "$(done_rc t4w-blank)" 3
ok "--done with a D<n> is usage (exit 2)"   "$( (cd "$B" && bash "$A" --done projects/r/project.md D1 ok >/dev/null 2>&1); echo $?)" 2
ok "unblock.sh --done on a build task: refused" "$( (cd "$B" && bash "$SC/unblock.sh" projects/r/tasks/t7-build.md --done >/dev/null 2>&1); echo $?)" 1
ok "…and nothing written"                   "$(git -C "$B" status --porcelain | grep -c .)" 0
ok "the complete task closes (exit 0)"      "$(done_rc t1-good)" 0
head_of() { awk 'NR > 1 && /^---$/ { exit } NR > 1' "$T/t1-good.md" | grep "^$1:"; }
ok "…status: done"                          "$(head_of status)" "status: done"
ok "…artifacts: the checked file"           "$(head_of artifacts)" "artifacts: [ /projects/r/deliverables/done.md ]"
ok "…a one-line # Result pointing at it"    "$(sed -n '/^# Result$/,/^# /p' "$T/t1-good.md" | grep -c 'deliverables/done.md')" 1
ok "…the done — no dispatch line"           "$(grep -cE '^- [0-9T:Z-]+ by [^ ]+: done — no dispatch$' "$T/t1-good.md")" 1
ok "…committed and pushed"                  "$(git -C "$B" rev-parse HEAD)" "$(git -C "$B.git" rev-parse main)"
ok "a column-0 artifacts: list is merged into" "$(done_rc t11-arts)|$(awk 'NR > 1 && /^---$/ { exit } NR > 1' "$T/t11-arts.md" | grep -c '^- ')|$(grep '^artifacts:' "$T/t11-arts.md")" \
  "0|0|artifacts: [ /projects/r/deliverables/old.md, /projects/r/deliverables/done.md ]"
ok "…the seed rule names it"                "$(grep -c 'answer.sh --done` too: only' "$REPO/plugin/seed/CLAUDE.md")" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
