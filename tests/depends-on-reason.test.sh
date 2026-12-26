#!/usr/bin/env bash
#
# depends-on-reason.test.sh — a `depends_on` entry's trailing `# <reason>` (loopd-core task-072):
# 1. one fixture read through the eight readers gives the same dependency ids with and without
#    the reasons, one reason holding a comma, a quote, a task id and an `agents/*.md` path (D384);
# 2. validate-bundle.sh warns, never errors, on a live task's entry with no reason; `--strict` fails;
# 3. tick-delta.sh digest prints one `chain` line for a 5- and a 4-task chain of unfinished tasks,
#    none for 3, none in a paused or inputs-waiting project, an unnoted path beside a noted one (also
#    one meeting it in a task), and none while a `# Notes` bullet of project.md holds it (D385);
#    migrate-bundle.sh reads no reference out of a reason.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
for t in git python3; do command -v "$t" >/dev/null 2>&1 || { echo "depends-on-reason.test: $t required" >&2; exit 2; }; done
TMP="$(mktemp -d "${TMPDIR:-/tmp}/depreason.XXXXXX")" || { echo "depends-on-reason.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-72s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { git -c user.email=t@example.com -c user.name=Test -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

R1=' # extends the "rows, cols" field task-003 adds, per agents/software-engineer.md'
doc() { # <bundle> <path> <status> <depends_on block, verbatim>
  printf -- '---\ntype: Task\ntitle: "t"\ndescription: "d"\nkind: build\nstatus: %s\nassignee: software-engineer\nacceptance_criteria: [ "x" ]\n%s\nopen_questions: [ ]\ntimestamp: 2026-12-17T00:00:00Z\n---\n\n# Context\n' \
    "$3" "$4" > "$1/projects/$2.md"
}
bundle() { # <dir> <1 with reasons | 0 without>
  local B="$1" r1="" r2="" r3="" r4="" r5="" r6=""
  [ "$2" = 1 ] && { r1="$R1"; r2=' # imports the migration'; r3=' # its endpoint'; r4=' # imports the migration, agents/c.md'
                    r5=' # the "x, y" field of task-001, agents/a.md'; r6=' # see plugin/agents/b.md'; }
  mkdir -p "$B/projects/p/tasks" "$B/projects/q/tasks" "$B/.loopd"
  printf '{ "defaultOwner": "example-user-007" }\n' > "$B/instance.config.json"
  printf '{ "ownerGithubUser": "example-user-007" }\n' > "$B/instance.config.local.json"
  printf 'instance.config.local.json\n' > "$B/.gitignore"
  printf '# Awaiting\n' > "$B/.loopd/AWAITING.md"; : > "$B/.loopd/SNAPSHOT.json"
  printf -- '---\ntype: Project\ntitle: "P"\ndescription: "d"\nkind: build\nstatus: active\ntimestamp: 2026-12-17T00:00:00Z\n---\n' > "$B/projects/p/project.md"
  printf -- '---\ntype: Project\ntitle: "Q"\ndescription: "d"\nkind: build\nstatus: active\nowner: example-user-008\ntimestamp: 2026-12-17T00:00:00Z\n---\n' > "$B/projects/q/project.md"
  doc "$B" p/tasks/task-001-base done 'depends_on: [ ]'
  doc "$B" p/tasks/task-003-mig done 'depends_on: [ task-001 ]'
  doc "$B" q/tasks/task-009-other in-progress 'depends_on: [ ]'
  doc "$B" p/tasks/task-002-next ready "depends_on:
  - \"/projects/p/tasks/task-001-base.md\"$r1
  - task-003$r2
  - /projects/q/tasks/task-009-other.md$r3"
  doc "$B" p/tasks/task-004-flow ready "depends_on: [ task-003 ]$r4"
  doc "$B" p/tasks/task-007-dropped cancelled 'depends_on: [ task-001 ]'
  doc "$B" p/tasks/task-005-gone draft "depends_on:
  - task-404$r5
  - /projects/p/tasks/task-405.md$r6"
  ( cd "$B" && GIT init -q && GIT add -A && GIT commit -qm fixture ) || { echo "depends-on-reason.test: fixture commit failed" >&2; exit 2; }
}
W="$TMP/with"; N="$TMP/without"; bundle "$W" 1; bundle "$N" 0
T2=projects/p/tasks/task-002-next.md

echo "== 1. eight readers, the same ids with and without the reason =="
deps() { bash "$SC/dep-resolve.sh" "$1/$T2" "$2"; }
ok "dep-resolve.sh: an entry with its reason"          "$(deps "$W" "task-003${R1}")" "$(deps "$N" task-003)"
ok "…resolves"                                         "$(deps "$W" "task-003${R1}")" /projects/p/tasks/task-003-mig.md
list() { bash "$SC/fold-answers.sh" --list "$1/$T2" depends_on | tr '\n' ' '; }
ok "fold-answers.sh --list"                            "$(list "$W")" "$(list "$N")"
ok "…lists the three entries"                          "$(list "$W")" '/projects/p/tasks/task-001-base.md task-003 /projects/q/tasks/task-009-other.md '
ready() { bash "$SC/dispatchable-ready.sh" --instance "$1" | tr '\n' ' '; }
ok "dispatchable-ready.sh"                             "$(ready "$W")" "$(ready "$N")"
ok "…dispatches the task whose deps are done, not the one waiting" "$(ready "$W")" '/projects/p/tasks/task-004-flow.md '
snap() { ( cd "$1" && bash "$SC/write-snapshot.sh" --quiet ) >/dev/null 2>&1
         python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(" ".join(",".join(t["depends_on"]) for p in d["projects"] for t in p["tasks"] if t["id"].startswith("task-002")))' "$1/.loopd/SNAPSHOT.json"; }
ok "write-snapshot.sh"                                 "$(snap "$W")" "$(snap "$N")"
ok "…carries the three ids"                            "$(snap "$W")" task-001-base,task-003,task-009-other
dig() { bash "$SC/tick-delta.sh" digest --instance "$1" 2>/dev/null | grep -E "^(task|held-dep|held unresolvable) $T2|^held.* $T2 " | tr '\n' '|'; }
ok "tick-delta.sh digest"                              "$(dig "$W")" "$(dig "$N")"
ok "…counts 3 and holds on the other owner's task"     "$(dig "$W" | grep -oE 'deps=3|held-dep [^ ]+ projects/q/tasks/task-009-other.md' | tr '\n' ' ')" "deps=3 held-dep $T2 projects/q/tasks/task-009-other.md "
val() { ( cd "$1" && bash "$SC/validate-bundle.sh" projects/p/tasks/*.md 2>&1 ) \
        | awk '$1 == "WARN" || $1 == "ERROR" { lv = $1; next } /unresolvable|dangling/ { sub(/^[[:space:]]+/, ""); print lv " " $0 }' | sort | tr '\n' '|'; }
ok "validate-bundle.sh list_entries and refs_for, severity included" "$(val "$W")" "$(val "$N")"
ok "…name the missing task and path, never the comment's" "$(val "$W")" 'ERROR dangling reference: /projects/p/tasks/task-405.md|WARN depends_on task-404 unresolvable: no task|'
printf '  - task-403 # its new field\n' > "$TMP/add"; sed -i.bak "/^  - task-404/r $TMP/add" "$W/projects/p/tasks/task-005-gone.md"
ok "…an unresolvable reasoned entry the change adds is an ERROR" "$(val "$W" | grep -o '[A-Z]* depends_on task-403[^|]*')" 'ERROR depends_on task-403 unresolvable: no task'
( cd "$W" && GIT checkout -q -- projects/p/tasks/task-005-gone.md ); rm -f "$W/projects/p/tasks/task-005-gone.md.bak"
mig() { ( cd "$1" && bash "$SC/migrate-bundle.sh" 2>&1 ) | grep -oE 'dangling reference /[^ ]+' | sort | tr '\n' '|'; }
ok "migrate-bundle.sh: a reason's path is no reference"  "$(mig "$W")" "$(mig "$N")"
ok "…and the dangling task path is still reported"      "$(mig "$W")" 'dangling reference /projects/p/tasks/task-405.md|'
awaits() { bash "$SC/build-awaiting.sh" --instance "$1" >/dev/null 2>&1; grep -o 'waits on \[[^]]*\]' "$1/.loopd/AWAITING.md" | tr '\n' ' '; }
ok "build-awaiting.sh entries"                         "$(awaits "$W")" "$(awaits "$N")"
ok "…one waits row on the other owner's task"          "$(awaits "$W")" 'waits on [task-009-other] '
wanted() { bash "$SC/tick-wanted.sh" merged --instance "$1" "$1/projects/p/tasks/task-003-mig.md" 2>&1 | grep -v '^clone'; echo "rc=${PIPESTATUS[0]}"; }
ok "tick-wanted.sh"                                    "$(wanted "$W" | tr '\n' ' ')" "$(wanted "$N" | tr '\n' ' ')"
ok "…marks the merge a ready task waited on"           "$(wanted "$W" | tr '\n' ' ')" 'tick-wanted: merge rc=0 '

echo "== 2. validate-bundle.sh warns on an entry with no reason =="
warns() { ( cd "$1" && bash "$SC/validate-bundle.sh" projects/p/tasks/*.md 2>&1 ) | grep -c 'has no reason' | tr -d ' '; }
ok "every live entry with its reason: no warning"      "$(warns "$W")" 0
ok "without: one per live entry (3 + 1 + 2), none on the done or cancelled task" "$(warns "$N")" 6
ok "…a warning, never an error: exit 0"                "$( ( cd "$N" && bash "$SC/validate-bundle.sh" $T2 >/dev/null 2>&1 ); echo $?)" 0
ok "…--strict is the one way it fails"                 "$( ( cd "$N" && bash "$SC/validate-bundle.sh" --strict $T2 >/dev/null 2>&1 ); echo $?)" 1
ok "…and --strict passes the reasoned task"            "$( ( cd "$W" && bash "$SC/validate-bundle.sh" --strict $T2 >/dev/null 2>&1 ); echo $?)" 0
F="$N/projects/p/tasks/task-006-two.md"; doc "$N" p/tasks/task-006-two ready 'depends_on: [ task-001, task-003 ] # one reason for two'
ok "a flow line of two entries and one comment: both warned" "$( ( cd "$N" && bash "$SC/validate-bundle.sh" "${F#"$N"/}" 2>&1 ) | grep -c 'has no reason' | tr -d ' ')" 2

echo "== 3. tick-delta.sh digest: a chain of more than 3 unfinished tasks =="
chain_bundle() { # <dir> <statuses, head first>
  local B="$1" i=0 prev="" st; shift
  mkdir -p "$B/projects/c/tasks"; printf '{}\n' > "$B/instance.config.json"
  printf -- '---\ntype: Project\ntitle: "C"\nkind: build\nstatus: active\n---\n\n# Notes\n' > "$B/projects/c/project.md"
  for st in "$@"; do
    i=$((i + 1)); doc "$B" "c/tasks/task-00$i" "$st" "depends_on: [ ${prev} ]"; prev="task-00$i"
  done
  doc "$B" c/tasks/task-009 ready 'depends_on: [ task-001 ]'
  ( cd "$B" && GIT init -q && GIT add -A && GIT commit -qm fixture ) || exit 2
}
chains() { bash "$SC/tick-delta.sh" digest --instance "$1" 2>/dev/null | grep '^chain '; }
chain_bundle "$TMP/c5" in-review ready ready ready draft
ok "5 unfinished, in-review head included: one line"   "$(chains "$TMP/c5")" 'chain c 5 task-001 task-002 task-003 task-004 task-005'
ok "…and the digest names step 2"                      "$(bash "$SC/tick-delta.sh" digest --instance "$TMP/c5" 2>/dev/null | grep -c '^steps: .*step-2-refine-drafts.md' | tr -d ' ')" 1
chain_bundle "$TMP/c4" done in-review ready ready draft
ok "4 unfinished behind a done task: one line"         "$(chains "$TMP/c4")" 'chain c 4 task-002 task-003 task-004 task-005'
chain_bundle "$TMP/c3" done done in-review ready ready
ok "3 unfinished: none"                                "$(chains "$TMP/c3" | wc -l | tr -d ' ')" 0
doc "$TMP/c5" c/tasks/task-010 draft 'depends_on: [ "task-001'
ok "an unparseable list on the last unfinished task: still one line" "$(chains "$TMP/c5")" 'chain c 5 task-001 task-002 task-003 task-004 task-005'
printf '* 2026-12-17T00:00:00Z chain c 5 task-001 task-002 task-003 task-004 task-005 — kept\n' >> "$TMP/c5/projects/c/project.md"
ok "a # Notes bullet naming it: not raised again"      "$(chains "$TMP/c5" | wc -l | tr -d ' ')" 0
doc "$TMP/c5" c/tasks/task-001 done 'depends_on: [ ]'
ok "…nor once its head is done"                        "$(chains "$TMP/c5" | wc -l | tr -d ' ')" 0
doc "$TMP/c5" c/tasks/task-001 in-review 'depends_on: [ ]'
cp "$TMP/c5/projects/c/project.md" "$TMP/c5.notes"
sed -i.bak 's/task-005 — kept/task-005-a — kept/' "$TMP/c5/projects/c/project.md"
ok "a bullet whose last id only starts with ours: raised" "$(chains "$TMP/c5" | wc -l | tr -d ' ')" 1
printf -- '---\ntype: Project\ntitle: "C"\nkind: build\nstatus: active\n---\n\n* 2026-12-17T00:00:00Z chain c 5 task-001 task-002 task-003 task-004 task-005 — kept\n\n# Notes\n' > "$TMP/c5/projects/c/project.md"
ok "a bullet outside # Notes: raised"                  "$(chains "$TMP/c5" | wc -l | tr -d ' ')" 1
cp "$TMP/c5.notes" "$TMP/c5/projects/c/project.md"
doc "$TMP/c5" c/tasks/task-011 ready 'depends_on: [ ]'
for i in 2 3 4; do doc "$TMP/c5" "c/tasks/task-01$i" draft "depends_on: [ task-01$((i - 1)) ]"; done
ok "…while a separate 4-task chain is raised"          "$(chains "$TMP/c5")" 'chain c 4 task-011 task-012 task-013 task-014'
rm -f "$TMP/c5/projects/c/tasks/task-01"[1-4].md
doc "$TMP/c5" c/tasks/task-006 draft 'depends_on: [ task-005 ]'
ok "…a longer chain is a new one"                      "$(chains "$TMP/c5")" 'chain c 6 task-001 task-002 task-003 task-004 task-005 task-006'
chain_bundle "$TMP/cm" in-review ready ready ready draft
note() { printf '* 2026-12-17T00:00:00Z chain c %s — kept\n' "$2" >> "$1/projects/c/project.md"; }
for i in 1 2 3; do doc "$TMP/cm" "c/tasks/task-01$i" ready "depends_on: [ $([ $i = 1 ] || echo task-01$((i - 1))) ]"; done
doc "$TMP/cm" c/tasks/task-005 draft 'depends_on: [ task-004, task-013 ]'
ok "a second path into the same last task: the longer one first" "$(chains "$TMP/cm")" 'chain c 5 task-001 task-002 task-003 task-004 task-005'
note "$TMP/cm" '5 task-001 task-002 task-003 task-004 task-005'
ok "…and once it is noted, the other is raised"        "$(chains "$TMP/cm")" 'chain c 4 task-011 task-012 task-013 task-005'
chain_bundle "$TMP/cj" done done done done done
for x in 2 3; do for i in 1 2 3; do doc "$TMP/cj" "c/tasks/task-0$x$i" ready "depends_on: [ $([ $i = 1 ] || echo task-0$x$((i - 1))) ]"; done; done
doc "$TMP/cj" c/tasks/task-040 draft 'depends_on: [ task-023, task-033 ]'
ok "two chains meeting in one task: one line"          "$(chains "$TMP/cj")" 'chain c 4 task-021 task-022 task-023 task-040'
note "$TMP/cj" '4 task-021 task-022 task-023 task-040'
ok "…and once it is noted, the other is raised"        "$(chains "$TMP/cj")" 'chain c 4 task-031 task-032 task-033 task-040'
note "$TMP/cj" '4 task-031 task-032 task-033 task-040'
ok "…and once both are noted, none"                    "$(chains "$TMP/cj" | wc -l | tr -d ' ')" 0
chain_bundle "$TMP/cp" in-review ready ready ready draft
mkdir -p "$TMP/cp/.loopd"; : > "$TMP/cp/.loopd/SCHEMA.md"
ok "an active project with a schema: one line"         "$(chains "$TMP/cp" | wc -l | tr -d ' ')" 1
sed -i.bak 's/^status: active/status: paused/' "$TMP/cp/projects/c/project.md"
ok "a paused project: none"                            "$(chains "$TMP/cp" | wc -l | tr -d ' ')" 0
sed -i.bak 's/^status: paused/status: active\ninputs: later/' "$TMP/cp/projects/c/project.md"
mkdir -p "$TMP/cp/projects/c/sources"; printf 'inputs\n' > "$TMP/cp/projects/c/sources/README.md"
ok "a project waiting on inputs: none"                 "$(chains "$TMP/cp" | wc -l | tr -d ' ')" 0
printf 'x\n' > "$TMP/cp/projects/c/sources/export.csv"
sed -i.bak 's/^inputs: later/inputs: now/' "$TMP/cp/projects/c/project.md"
ok "…and once its inputs are in: one line"             "$(chains "$TMP/cp" | wc -l | tr -d ' ')" 1
ok "step 2 owes the digest's chain line"               "$(grep -c 'A digest `chain <project>' "$REPO/plugin/tick-steps/step-2-refine-drafts.md" | tr -d ' ')" 1

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
