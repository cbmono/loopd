#!/usr/bin/env bash
#
# prompt-budget.test.sh — one byte ceiling per model-visible prompt file, so growth is a decision.
#
# Scope: plugin/agents/*.md, plugin/skills/*/SKILL.md, plugin/tick-steps/*, plugin/seed/SCHEMA.md,
# plugin/seed/CLAUDE.md, plugin/seed/CONVENTIONS.md and plugin/seed/conventions/*. A file in scope
# with no ceiling fails by name; so does one past its ceiling. Each ceiling is the file's size at
# e3d22ef2 plus 10 percent, rounded up (prompt-budgets-and-role-agent-meter/task-001, Q5 and Q6).
#
# RAISING A CEILING IS AN OWNER DECISION. This file is in GATE_FILES, so a PR that edits it stays
# with the owner unless its project's mode holds the gate-file grant (AUTONOMY.md, "A gate-file
# PR"). Record each raise as one dated line below; this test never raises a ceiling.
# Raises (YYYY-MM-DD <path> <old> -> <new>, who decided and why):
#   none yet
#
# Usage: prompt-budget.test.sh [<tree>] — checks <tree> alone, exit 1 on a gap.
set -uo pipefail
unset CDPATH

REPO="$(cd "$(dirname "$0")/.." && pwd)"

ceilings() { # <path> <size at e3d22ef2> <ceiling>
  cat <<'EOF'
plugin/agents/cataloguer.md                    9285  10214
plugin/agents/code-architect.md                2735   3009
plugin/agents/deep-bug-scan.md                 4714   5186
plugin/agents/devops-engineer.md               7019   7721
plugin/agents/failure-analyst.md               8808   9689
plugin/agents/plan-architect.md                4739   5213
plugin/agents/project-manager.md              31495  34645
plugin/agents/qa-reviewer.md                  36969  40666
plugin/agents/software-engineer.md            10981  12080
plugin/skills/add-task/SKILL.md                1969   2166
plugin/skills/answer/SKILL.md                 12619  13881
plugin/skills/board/SKILL.md                  11423  12566
plugin/skills/close-project/SKILL.md          34954  38450
plugin/skills/dispatch-pass/SKILL.md           2460   2706
plugin/skills/dispatch/SKILL.md               11955  13151
plugin/skills/fanout/SKILL.md                  4648   5113
plugin/skills/handoff/SKILL.md                 3622   3985
plugin/skills/init/SKILL.md                    9047   9952
plugin/skills/metrics/SKILL.md                 1695   1865
plugin/skills/new-project/SKILL.md            43217  47539
plugin/skills/prune-wt/SKILL.md                2255   2481
plugin/skills/report-upstream/SKILL.md        1783   1962
plugin/skills/update/SKILL.md                  2791   3071
plugin/skills/welcome/SKILL.md                 4399   4839
plugin/skills/whats-up/SKILL.md                2593   2853
plugin/tick-steps/step-2-refine-drafts.md     29688  32657
plugin/tick-steps/step-3-dispatch.md          26122  28735
plugin/tick-steps/step-4-advance.md           44116  48528
plugin/tick-steps/step-5-reflect-merges.md    10782  11861
plugin/tick-steps/step-6-close-projects.md     3432   3776
plugin/tick-steps/step-7-knowledge-base.md     5722   6295
plugin/tick-steps/step-8-render.md            11219  12341
plugin/seed/SCHEMA.md                        147203 161924
plugin/seed/CLAUDE.md                         17506  19257
plugin/seed/CONVENTIONS.md                    31662  34829
plugin/seed/conventions/authority.md           5300   5830
plugin/seed/conventions/knowledge.md           4438   4882
plugin/seed/conventions/pr-body.md            26714  29386
plugin/seed/conventions/repos.md               7649   8414
plugin/seed/conventions/review.md             16156  17772
plugin/seed/conventions/rounds.md             17246  18971
plugin/seed/conventions/testing.md             9012   9914
plugin/seed/conventions/write-less.md          3811   4193
EOF
}

in_scope() { # <tree> — every file in scope, repo-relative
  ( cd "$1" || exit 2
    for f in plugin/agents/*.md plugin/skills/*/SKILL.md plugin/tick-steps/* plugin/seed/SCHEMA.md \
             plugin/seed/CLAUDE.md plugin/seed/CONVENTIONS.md plugin/seed/conventions/*; do
      [ -f "$f" ] && printf '%s\n' "$f"
    done )
}

check_tree() { # <tree> — prints each gap, returns 1 on any
  local tree="$1" f size ceil bad=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    ceil="$(ceilings | awk -v f="$f" '$1 == f { print $3 }')"
    if [ -z "$ceil" ]; then
      echo "UNBUDGETED $f — no ceiling; adding one is an owner decision"; bad=1; continue
    fi
    size="$(wc -c < "$tree/$f" | tr -d ' ')"
    [ "$size" -le "$ceil" ] || { echo "OVER $f — $size bytes, ceiling $ceil"; bad=1; }
  done <<<"$(in_scope "$tree")"
  return "$bad"
}

if [ $# -gt 0 ]; then check_tree "$1"; exit; fi

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1 — got [$2] want [$3]"; fail=$((fail+1)); fi; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/promptbudget.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

copy_tree() { # <dir> — a copy of every in-scope file
  local f
  while IFS= read -r f; do mkdir -p "$1/${f%/*}"; cp "$REPO/$f" "$1/$f"; done <<<"$(in_scope "$REPO")"
}
pad() { head -c "$2" /dev/zero | tr '\0' x > "$1"; } # <file> <bytes>

echo "== this repo =="
ok "the scope holds files" "$([ -n "$(in_scope "$REPO")" ] && echo yes || echo no)" yes
out="$(check_tree "$REPO")"; rc=$?
[ -z "$out" ] || printf '        %s\n' "$out"
ok "every file in scope has a ceiling and is within it" "$rc" 0

PICK=plugin/agents/project-manager.md
CEIL="$(ceilings | awk -v f="$PICK" '$1 == f { print $3 }')"

echo "== fixture: $PICK one byte over its ceiling =="
copy_tree "$TMP/over"; pad "$TMP/over/$PICK" "$((CEIL + 1))"
out="$(bash "$0" "$TMP/over")"; rc=$?
ok "the check exits non-zero" "$rc" 1
ok "it names that file, and only it" "$(grep -c "^OVER $PICK " <<<"$out")/$(grep -c . <<<"$out")" 1/1

echo "== fixture: $PICK exactly at its ceiling =="
copy_tree "$TMP/at"; pad "$TMP/at/$PICK" "$CEIL"
out="$(bash "$0" "$TMP/at")"; rc=$?
ok "the check passes" "$rc" 0

echo "== fixture: a new agent, skill and tick step with no ceiling =="
copy_tree "$TMP/new"
mkdir -p "$TMP/new/plugin/skills/new-skill"
for f in plugin/agents/new-role.md plugin/skills/new-skill/SKILL.md plugin/tick-steps/step-9-new.md; do pad "$TMP/new/$f" 1; done
out="$(bash "$0" "$TMP/new")"; rc=$?
ok "the check exits non-zero" "$rc" 1
for f in plugin/agents/new-role.md plugin/skills/new-skill/SKILL.md plugin/tick-steps/step-9-new.md; do
  ok "it names $f" "$(grep -c "^UNBUDGETED $f " <<<"$out")" 1
done

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
