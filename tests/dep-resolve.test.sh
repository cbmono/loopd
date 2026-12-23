#!/usr/bin/env bash
#
# dep-resolve.test.sh — the one `depends_on` rule, plugin/scripts/lib/dep-resolve.awk, through
# plugin/scripts/dep-resolve.sh, over the rows of tests/fixtures/dep-resolve.tsv, and
# plugin/scripts/dispatchable-ready.sh dispatching a task whose bare id names a slugged, done task.
# Reasoning: loopd-core task-063.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/depresolve.XXXXXX")" || { echo "dep-resolve.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/b"; T="$B/projects/p/tasks"; FX="$REPO/tests/fixtures/dep-resolve.tsv"
mkdir -p "$B"; printf '{}\n' > "$B/instance.config.json"
while IFS=$'\t' read -r kind a _; do
  [ "$kind" = file ] || continue
  mkdir -p "$B${a%/*}"; : > "$B$a"
done < "$FX"

echo "== dep-resolve.sh: tests/fixtures/dep-resolve.tsv =="
rows=0
while IFS=$'\t' read -r kind slug entry want rc label; do
  [ "$kind" = case ] || continue
  rows=$((rows + 1)); mkdir -p "$B/projects/$slug/tasks"
  got="$(bash "$SC/dep-resolve.sh" "$B/projects/$slug/tasks/dependent.md" "$entry")"; grc=$?
  ok "$label" "$got|$grc" "$want|$rc"
done < "$FX"
ok "the table holds its rows"                            "$([ "$rows" -ge 17 ] && echo yes || echo no)" yes
ok "one line per entry, in order; any unresolvable is exit 1" \
   "$(bash "$SC/dep-resolve.sh" "$T/dependent.md" task-007 task-099 | tr '\n' '|'; echo "${PIPESTATUS[0]}")" "/projects/p/tasks/task-007.md|unresolvable no task|1"
ok "a doc outside projects/<slug>/tasks/: exit 2"        "$(bash "$SC/dep-resolve.sh" "$B/instance.config.json" x >/dev/null 2>&1; echo $?)" 2
ok "no entry: exit 3"                                    "$(bash "$SC/dep-resolve.sh" "$T/dependent.md" >/dev/null 2>&1; echo $?)" 3

printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$B/projects/p/project.md"
task() { printf -- '---\ntype: Task\ntitle: "t"\nkind: build\nstatus: %s\ndepends_on: [ %s ]\nopen_questions: [ ]\n---\n' "$2" "${3:-}" > "$T/$1.md"; }
for f in task-006-a task-006-b; do task "$f" done; done

echo "== dispatchable-ready.sh reads the same rule =="
task task-060-on-a-slug done; task task-059 ready task-060
ok "a bare id whose slugged task is done: dispatchable" "$(bash "$SC/dispatchable-ready.sh" --instance "$B" | grep -c 'task-059' | tr -d ' ')" 1
task task-059 ready task-006
ok "…an ambiguous one: not"                              "$(bash "$SC/dispatchable-ready.sh" --instance "$B" | grep -c 'task-059' | tr -d ' ')" 0
: > "$T/task-008-a.md"; task task-008-b done; task task-059 ready task-008
ok "…nor one whose second <id>- file is 0 bytes (as dep-resolve.sh counts it)" "$(bash "$SC/dispatchable-ready.sh" --instance "$B" | grep -c 'task-059' | tr -d ' ')" 0
ok "step 2 validates a task doc after writing its depends_on (D291)" \
   "$(tr '\n' ' ' < "$REPO/plugin/tick-steps/step-2-refine-drafts.md" | tr -s ' ' | grep -cF '**After writing a task'"'"'s `depends_on`, run `${CLAUDE_PLUGIN_ROOT}/scripts/validate-bundle.sh <task-doc>`**' | tr -d ' ')" 1
ok "no reader maps a bare id to <id>.md by hand"         "$(grep -lF '%.md}.md' "$SC"/*.sh | wc -l | tr -d ' ')" 0

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
