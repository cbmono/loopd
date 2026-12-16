#!/usr/bin/env bash
#
# pr-body-first.test.sh — the draft PR opened at the first push: software-engineer.md step 5
# says so, and plugin/scripts/pr-body-from-criteria.sh prints a body that clears
# plugin/scripts/pr-body-clearance.sh with every criterion an escaped `✗` row.
#
# ok() compares actual to expected, in that argument order — this directory's convention.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)" || exit 2
REPO="$(cd "$HERE/.." && pwd)" || exit 2
GEN="$REPO/plugin/scripts/pr-body-from-criteria.sh"
CLEAR="$REPO/plugin/scripts/pr-body-clearance.sh"
AGENT="$REPO/plugin/agents/software-engineer.md"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pr-body-first.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
has() { grep -qF -- "$2" "$1" && echo yes || echo no; }

task() { # <file> <criteria block, verbatim> [extra frontmatter line]
  mkdir -p "$(dirname "$1")"
  printf -- '---\ntype: Task\ntitle: "Retry on 429"\nstatus: in-progress\ntarget_repo: acme/widgets\nbranch: feat/retry\n%sacceptance_criteria:\n%s\n---\n\n# Context\n' \
    "${3:+$3$'\n'}" "$2" > "$1"
}
rows() { grep -c '^| .* | ✗ | not yet verified |$' "$1"; }
tally() { sed -n 's/^### Criteria (0 ✓ \/ \([0-9]*\) ✗ — not yet verified)$/\1/p' "$1"; }
clears() { bash "$CLEAR" --body-file "$1" >/dev/null 2>&1; echo $?; }

echo "== software-engineer.md step 5 opens the draft first =="
STEP5="$(awk '/^5\. /{on=1} /^6\. /{on=0} on' "$AGENT" | tr '\n' ' ' | tr -s ' ')"
for want in 'right after the first push' 'pr-body-from-criteria.sh <task-doc>' \
            '`✗ — not yet verified`' '`gh pr create --draft`' \
            "**Leave the task's \`pr:\` unset while it is a draft**" 'UNRECORDED (exit 5)' \
            '**Flip each row to `✓`** with its command and result' \
            '**rewrite both generator placeholders**' '`none — nothing decided yet`' \
            '**Run `gh pr ready` only once install/build/lint/test are green**' \
            '**and only then, once `pr-state-check.sh <task-doc> <url>` exits 0, write the URL to `pr:`**' 'never opens a second'; do
  ok "step 5 says: $want" "$(grep -qF -- "$want" <<<"$STEP5" && echo yes || echo no)" yes
done
ok "step 5 no longer opens only after everything is green" \
   "$(grep -qF "report the failure and **don't** open the PR" <<<"$STEP5" && echo yes || echo no)" no

echo
echo "== the generated body clears pr-body-clearance.sh =="
task "$TMP/one/tasks/t.md" '  - "the retry backs off on 429"'
bash "$GEN" "$TMP/one/tasks/t.md" > "$TMP/one.md"; ok "1 criterion: exit 0" "$?" 0
ok "1 criterion: clears"                "$(clears "$TMP/one.md")" 0
ok "…opens with ## Description"         "$(head -1 "$TMP/one.md")" "## Description"
ok "…cites the branch URL"              "$(has "$TMP/one.md" 'Verified: nothing yet; the work is on [feat/retry](https://github.com/acme/widgets/tree/feat/retry).')" yes
ok "…one ✗ row, tally 1"                "$(rows "$TMP/one.md")/$(tally "$TMP/one.md")" 1/1
ok "…the Decided placeholder"           "$(has "$TMP/one.md" 'none — nothing decided yet')" yes
TEN=""; for i in 1 2 3 4 5 6 7 8 9 10; do TEN="$TEN  - \"criterion number $i holds\""$'\n'; done
task "$TMP/ten/tasks/t.md" "${TEN%$'\n'}"
bash "$GEN" "$TMP/ten/tasks/t.md" > "$TMP/ten.md"
ok "10 criteria: clears"                "$(clears "$TMP/ten.md")" 0
ok "…ten ✗ rows, tally 10"              "$(rows "$TMP/ten.md")/$(tally "$TMP/ten.md")" 10/10

echo
echo "== a pipe, backticks and a line break stay one escaped row =="
task "$TMP/esc/tasks/t.md" "$(printf '%s\n' \
  '  - "`a | b` exits 0\nand logs once"' \
  "  - 'single ''quoted'' | entry'" \
  '  - "folded across' \
  '    two lines"' \
  '  - plain `code` entry')"
bash "$GEN" "$TMP/esc/tasks/t.md" > "$TMP/esc.md"
ok "escaped: clears"                    "$(clears "$TMP/esc.md")" 0
ok "…four rows, tally 4"                "$(rows "$TMP/esc.md")/$(tally "$TMP/esc.md")" 4/4
ok "…the pipe is escaped, the break a <br>" "$(has "$TMP/esc.md" '| `a \| b` exits 0<br>and logs once | ✗ |')" yes
ok "…single quotes unescaped"           "$(has "$TMP/esc.md" "| single 'quoted' \\| entry | ✗ |")" yes
ok "…a plain scalar keeps its backticks" "$(has "$TMP/esc.md" '| plain `code` entry | ✗ |')" yes
ok "…no row split across lines"         "$(grep -c "^| " "$TMP/esc.md")" 5

task "$TMP/gap/tasks/t.md" "$(printf '%s\n' '  - "first"' '' '  - "second"')"
bash "$GEN" "$TMP/gap/tasks/t.md" > "$TMP/gap.md"
ok "a blank line between entries: two rows, tally 2" "$(rows "$TMP/gap.md")/$(tally "$TMP/gap.md")" 2/2

echo
echo "== it refuses rather than prints a body that names nothing =="
task "$TMP/flow/tasks/t.md" '  - "x"'; sed -i.bak 's/^acceptance_criteria:$/acceptance_criteria: [ "a, b", c ]/; /^  - "x"$/d' "$TMP/flow/tasks/t.md"
bash "$GEN" "$TMP/flow/tasks/t.md" > "$TMP/flow.md"
ok "a flow list: two rows"              "$(rows "$TMP/flow.md")" 2
task "$TMP/none/tasks/t.md" '' ; sed -i.bak 's/^acceptance_criteria:$/acceptance_criteria: [ ]/' "$TMP/none/tasks/t.md"
ok "no criteria -> exit 3"              "$(bash "$GEN" "$TMP/none/tasks/t.md" >/dev/null 2>&1; echo $?)" 3
task "$TMP/nobr/tasks/t.md" '  - "x"'; sed -i.bak '/^branch:/d' "$TMP/nobr/tasks/t.md"
ok "no branch: -> exit 3"               "$(bash "$GEN" "$TMP/nobr/tasks/t.md" >/dev/null 2>&1; echo $?)" 3
task "$TMP/proj/tasks/t.md" '  - "x"'; sed -i.bak '/^target_repo:/d' "$TMP/proj/tasks/t.md"
ok "no target_repo: anywhere -> exit 3" "$(bash "$GEN" "$TMP/proj/tasks/t.md" >/dev/null 2>&1; echo $?)" 3
printf -- '---\ntype: Project\ntarget_repo: acme/gears\n---\n' > "$TMP/proj/project.md"
ok "…the project's target_repo: is read" "$(bash "$GEN" "$TMP/proj/tasks/t.md" | grep -c 'github.com/acme/gears/tree/feat/retry')" 1
task "$TMP/uesc/tasks/t.md" '  - "returns \u2713"'
ok "an unsupported escape -> exit 3"    "$(bash "$GEN" "$TMP/uesc/tasks/t.md" >/dev/null 2>&1; echo $?)" 3
printf 'no frontmatter\n' > "$TMP/bare.md"
ok "no frontmatter -> exit 3"           "$(bash "$GEN" "$TMP/bare.md" >/dev/null 2>&1; echo $?)" 3
ok "a missing file -> exit 2"           "$(bash "$GEN" "$TMP/absent.md" >/dev/null 2>&1; echo $?)" 2
ok "no argument -> exit 2"              "$(bash "$GEN" >/dev/null 2>&1; echo $?)" 2


echo
echo "== --slice: the owned rows, numbered, and one line for the rest (loopd-core/task-071) =="
task "$TMP/sl/tasks/t.md" $'  - "first holds"\n  - "second holds"\n  - "third holds"' $'pr_criteria: ["1 · 2", "2 · 1, 3"]\npr: ["https://github.com/acme/widgets/pull/9 · slice 2"]'
bash "$GEN" "$TMP/sl/tasks/t.md" --slice 1 > "$TMP/sl.md"; ok "slice 1: exit 0" "$?" 0
ok "…only its row, led by its number"  "$(grep -c '^| [0-9]' "$TMP/sl.md")/$(has "$TMP/sl.md" '| 2 | second holds | ✗ | not yet verified |')" 1/yes
ok "…the # header and tally 1"         "$(has "$TMP/sl.md" '| # | Criterion | ✓ | Verified by |')/$(tally "$TMP/sl.md")" yes/1
ok "…the others by number and slice, with slice 2's PR" "$(has "$TMP/sl.md" 'Other criteria: 1, 3 in slice 2 (https://github.com/acme/widgets/pull/9).')" yes
ok "…clears as slice 1"                "$(bash "$CLEAR" --body-file "$TMP/sl.md" --task "$TMP/sl/tasks/t.md" --slice 1 >/dev/null 2>&1; echo $?)" 0
ok "…and not as slice 2"               "$(bash "$CLEAR" --body-file "$TMP/sl.md" --task "$TMP/sl/tasks/t.md" --slice 2 >/dev/null 2>&1; echo $?)" 1
ok "a slice it does not have -> exit 3" "$(bash "$GEN" "$TMP/sl/tasks/t.md" --slice 3 >/dev/null 2>&1; echo $?)" 3
ok "--slice with no id -> exit 2"      "$(bash "$GEN" "$TMP/sl/tasks/t.md" --slice >/dev/null 2>&1; echo $?)" 2

echo
ok "exactly 45 assertions ran" "$((pass+fail))" 45
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
