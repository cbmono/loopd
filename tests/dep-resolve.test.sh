#!/usr/bin/env bash
#
# dep-resolve.test.sh — the one `depends_on` rule, plugin/scripts/lib/dep-resolve.awk, through
# plugin/scripts/dep-resolve.sh, and dispatchable-ready.sh dispatching a task whose bare id names
# a slugged, done task. Reasoning: loopd-core task-063.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/depresolve.XXXXXX")" || { echo "dep-resolve.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/b"; T="$B/projects/p/tasks"; mkdir -p "$T" "$B/projects/q/tasks"
printf '{}\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$B/projects/p/project.md"
task() { printf -- '---\ntype: Task\ntitle: "t"\nkind: build\nstatus: %s\ndepends_on: [ %s ]\nopen_questions: [ ]\n---\n' "$2" "${3:-}" > "$T/$1.md"; }
for f in task-060-on-a-slug task-006-a task-006-b task-007 task-007-x task-0601-x; do task "$f" done; done
: > "$B/projects/q/tasks/task-003-z.md"
res() { bash "$SC/dep-resolve.sh" "$T/task-060-on-a-slug.md" "$1"; }

echo "== dep-resolve.sh =="
ok "a bare id resolves to its one <id>- file"          "$(res task-060)" /projects/p/tasks/task-060-on-a-slug.md
ok "…and so does <id>.md"                               "$(res task-060.md)" /projects/p/tasks/task-060-on-a-slug.md
ok "a full path resolves as written"                     "$(res /projects/q/tasks/task-003-z.md)" /projects/q/tasks/task-003-z.md
ok "…with no leading slash too"                          "$(res projects/q/tasks/task-003-z.md)" /projects/q/tasks/task-003-z.md
ok "a missing full path: no task"                        "$(res /projects/q/tasks/nope.md)" "unresolvable no task"
ok "a missing id: no task"                               "$(res task-099)" "unresolvable no task"
ok "two files sharing one id: ambiguous, both named"     "$(res task-006)" "unresolvable ambiguous: task-006-a.md task-006-b.md"
ok "an exact <id>.md beats <id>-x.md"                    "$(res task-007)" /projects/p/tasks/task-007.md
ok "task-06 never matches task-060-…"                    "$(res task-06)" "unresolvable no task"
rm "$T/task-060-on-a-slug.md"; task task-061 ready
ok "task-060 never matches task-0601-x.md"               "$(bash "$SC/dep-resolve.sh" "$T/task-061.md" task-060)" "unresolvable no task"
ok "another project's bare id: not a task path"          "$(res q/task-003)" "unresolvable not a task path"
ok "a .. entry: not a task path"                         "$(res ../task-007)" "unresolvable not a task path"
ok "a path outside tasks/: not a task path"              "$(res /projects/p/project.md)" "unresolvable not a task path"
ok "a regex character is literal, never a pattern"       "$(res 'task-00.')" "unresolvable no task"
ok "one line per entry, in order"                        "$(bash "$SC/dep-resolve.sh" "$T/task-061.md" task-007 task-099 | tr '\n' '|')" "/projects/p/tasks/task-007.md|unresolvable no task|"
ok "a doc outside projects/<slug>/tasks/: exit 2"        "$(bash "$SC/dep-resolve.sh" "$B/instance.config.json" x >/dev/null 2>&1; echo $?)" 2
ok "no entry: exit 3"                                    "$(bash "$SC/dep-resolve.sh" "$T/task-061.md" >/dev/null 2>&1; echo $?)" 3

echo "== dispatchable-ready.sh reads the same rule =="
task task-060-on-a-slug done; task task-059 ready task-060
ok "a bare id whose slugged task is done: dispatchable" "$(bash "$SC/dispatchable-ready.sh" --instance "$B" | grep -c 'task-059' | tr -d ' ')" 1
task task-059 ready task-006
ok "…an ambiguous one: not"                              "$(bash "$SC/dispatchable-ready.sh" --instance "$B" | grep -c 'task-059' | tr -d ' ')" 0
ok "no reader maps a bare id to <id>.md by hand"         "$(grep -lF '%.md}.md' "$SC"/*.sh | wc -l | tr -d ' ')" 0

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
