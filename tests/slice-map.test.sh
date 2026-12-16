#!/usr/bin/env bash
# slice-map.test.sh — plugin/scripts/slice-map.sh reads `pr_criteria:` and the `<url> · slice <n>`
# bindings in `pr:`; plugin/scripts/slice-bind.sh writes a binding and the baseline hash once;
# owning-project.sh still resolves a PR whose `pr:` entry is bound. Offline, fixtures only.
# Exit: 0 all pass · 1 one failed. Reasoning: loopd-core/task-071.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
MAP="$REPO/plugin/scripts/slice-map.sh"; BIND="$REPO/plugin/scripts/slice-bind.sh"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/slice-map.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
doc() { printf -- '---\ntype: Task\n%s\n---\n# Notes\n' "$1" > "$TMP/t.md"; }
rc() { "$@" >/dev/null 2>&1; echo $?; }
U=https://github.com/example-user-007/app/pull

echo "== the mapping =="
doc $'acceptance_criteria:\n  - "one, with a comma"\n  - a plain [bracket] scalar, with a comma\n    continued\n  - \'three\'\npr_criteria:\n  - "1 · 1, 3"\n  - 2 · 2\npr: []'
ok "block lists: commas inside an item split nothing" "$(rc "$MAP" check "$TMP/t.md")" 0
ok "owned rows, ascending" "$("$MAP" owned "$TMP/t.md" 1)" "1 3"
ok "a slice it does not have" "$(rc "$MAP" owned "$TMP/t.md" 3)" 1
ok "the other slice's criteria, by number" "$("$MAP" others "$TMP/t.md" 1 | tr '\t\n' ' |')" "2 2 -|"
doc $'acceptance_criteria: [a, b, c]\npr_criteria: ["1 · 1", "2 · 1 2", "3 · 13"]'
out="$("$MAP" check "$TMP/t.md" 2>&1)"; r=$?
ok "two owners, no owner, and a criterion past the last: exit 1" "$r" 1
ok "…naming the owners" "$(grep -c 'criterion 1: two owners, slice 1, slice 2' <<<"$out")" 1
ok "…the unowned one" "$(grep -c 'criterion 3: no owner' <<<"$out")" 1
ok "…and 13 compared as a number, not a string" "$(grep -c 'criterion 13: no such criterion' <<<"$out")" 1
doc $'acceptance_criteria: [a]\npr_criteria: ["x · 1"]'
ok "a slice id that is not an integer: exit 2" "$(rc "$MAP" check "$TMP/t.md")" 2
doc $'acceptance_criteria: [a, b\npr_criteria: ["1 · 1"]'
ok "an unbalanced flow list: exit 2" "$(rc "$MAP" check "$TMP/t.md")" 2
doc $'acceptance_criteria: [a]\npr: []'
ok "no pr_criteria: exit 3, the whole-task answer" "$(rc "$MAP" check "$TMP/t.md")" 3

echo "== the binding =="
doc "$(printf 'acceptance_criteria: [a, b]\npr_criteria: ["1 · 1", "2 · 2"]\npr: [%s/5, "%s/6"]\nstatus: in-review' "$U" "$U")"
H="$("$MAP" hash "$TMP/t.md")"
ok "unbound: no slice" "$(rc "$MAP" slice "$TMP/t.md" "$U/6")" 1
ok "bind takes the lowest free slice" "$("$BIND" "$TMP/t.md" "$U/6")" "bound $U/6 to slice 1"
ok "…and records the baseline hash" "$("$MAP" baseline "$TMP/t.md")" "$H"
ok "the next PR takes slice 2" "$("$BIND" "$TMP/t.md" "$U/5")" "bound $U/5 to slice 2"
ok "…with the hash written once" "$(grep -c '^pr_criteria_hash:' "$TMP/t.md")" 1
before="$(cksum < "$TMP/t.md")"
ok "re-binding is a no-op" "$(rc "$BIND" "$TMP/t.md" "$U/5")|$(cksum < "$TMP/t.md")" "0|$before"
ok "each entry is one quoted string" "$(grep -c "^  - \"$U/[56] · slice [12]\"$" "$TMP/t.md")" 2
ok "slice looks up by URL and by <o>/<r>#<n>" "$("$MAP" slice "$TMP/t.md" "$U/6")/$("$MAP" slice "$TMP/t.md" example-user-007/app#5)" "1/2"
ok "a PR not in pr: binds to nothing" "$(rc "$BIND" "$TMP/t.md" "$U/9")" 1

echo "== pr: readers accept a bound entry =="
B="$TMP/b"; mkdir -p "$B/projects/p/tasks"; echo '{}' > "$B/instance.config.json"
printf -- '---\ntype: Project\nautonomy: yolo\n---\n' > "$B/projects/p/project.md"
cp "$TMP/t.md" "$B/projects/p/tasks/task-001.md"
O="$REPO/plugin/scripts/owning-project.sh"
ok "owning-project.sh resolves the bound PR" "$("$O" --bundle "$B" --repo example-user-007/app --pr 6)" "yolo	p"
ok "…--tasks names its task" "$("$O" --bundle "$B" --repo example-user-007/app --pr 6 --tasks)" "projects/p/tasks/task-001.md"
ok "…and #60 is not #6" "$(rc "$O" --bundle "$B" --repo example-user-007/app --pr 60 --tasks)" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
