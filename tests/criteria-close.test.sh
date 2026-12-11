#!/usr/bin/env bash
# criteria-close.test.sh — plugin/scripts/criteria-close.sh and the core's criteria-owners on a fixture
# bundle, `gh` stubbed: the incident files four drafts once; an existing owner, an ownerless ✗ and two
# bodies that tick each other print done; no criteria table writes one do entry, once; a failing
# add-task.sh or nine missing owners print in-review. Needs a Python 3.15 (loopd-python): a named
# skip locally, a failure in CI.
# Exit: 0 all pass · 1 one failed · 2 no fixture. Reasoning: loopd-core/task-034.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "criteria-close.test: jq is required" >&2; exit 2; }
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
if ! "$S/loopd-python" --no-write >/dev/null 2>&1; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 — required in CI"; echo "pass=0 fail=1"; exit 1; fi
  echo "  SKIP  no Python 3.15 (loopd-python)"; echo "pass=0 fail=0"; exit 0
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/criteria-close.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CACHE_HOME="$TMP/xdg"

GH="$TMP/gh"; mkdir -p "$TMP/bin" "$GH"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
q="${@: -1}"; i=0; out='{}'
for n in $(printf '%s' "$q" | grep -oE 'number:[0-9]+' | cut -d: -f2); do
  if [ -f "$GH_FIX/$n.body" ]; then
    out="$(jq -c --arg k "p$i" --arg s "$(cat "$GH_FIX/$n.state")" --rawfile b "$GH_FIX/$n.body" \
      '.[$k] = {pullRequest: {state: $s, body: $b}}' <<<"$out")"
  else out="$(jq -c --arg k "p$i" '.[$k] = {pullRequest: null}' <<<"$out")"; fi
  i=$((i+1))
done
jq -c '{data: .}' <<<"$out"
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_FIX="$GH"

URL=https://github.com/example-user-007/app/pull
ROWS=$'| # | Criterion | | Verified by |\n|---|---|---|---|\n'
pr() { printf '%s\n' "$2" > "$GH/$1.state"; printf '%s' "$3" > "$GH/$1.body"; }
B="$TMP/b"; P="$B/projects/p/tasks"
bundle() { # [<project status>]
  rm -rf "$B" "$GH"; mkdir -p "$GH"
  bash "$REPO/tests/fixtures/simple-board/mk.sh" "$B" >/dev/null 2>&1 || { echo "fixture failed"; exit 2; }
  mkdir -p "$P"
  printf -- '---\ntype: Project\ntitle: "p"\nkind: build\ntarget_repo: example-user-007/app\nstatus: %s\ntimestamp: 2026-12-01T00:00:00Z\n---\n' \
    "${1:-active}" > "$B/projects/p/project.md"
  closing "$URL/1"
  ( cd "$B" && git init -q -b main && git config user.name "Example Human" && git config user.email t@example.com &&
    git add -A && git commit -qm fixture ) || { echo "fixture failed"; exit 2; }
}
closing() { # <pr url>...
  { printf -- '---\ntype: Task\ntitle: "Route table"\nkind: build\nstatus: in-review\nopen_questions: []\npr:\n'
    printf '  - %s\n' "$@"; printf 'timestamp: 2026-12-01T00:00:00Z\n---\n\n# Notes\n'; } > "$P/task-034-route-table.md"
}
other() { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\ntimestamp: 2026-12-01T00:00:00Z\n---\n' "$2" "${3:-draft}" > "$P/$1.md"; }
close() { out="$(bash "$S/criteria-close.sh" "$P/task-034-route-table.md" 2>"$TMP/err")"; rc=$?; }
drafts() { ls "$P" | grep -cv '^task-034-'; }

echo "== 1. the incident: 9 ✗ rows, slices 2-5 on the heading, no slice task =="
bundle; pr 1 MERGED "$(cat "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
close
ok "prints done" "$out|$rc" "done|0"
ok "files one draft per slice" "$(drafts)" 4
ok "each opens Slice N of task-034" "$(grep -h '^title:' "$P"/task-03[5-8]-*.md | sed 's/^title: "//; s/:.*//' | sort | tr '\n' ' ')" \
  "Slice 2 of task-034 Slice 3 of task-034 Slice 4 of task-034 Slice 5 of task-034 "
ok "each lists the 9 ✗ rows" "$(grep -l '(9) The end-to-end acceptance test passes' "$P"/task-03[5-8]-*.md | wc -l | tr -d ' ')" 4
ok "each is a draft" "$(grep -h '^status:' "$P"/task-03[5-8]-*.md | sort -u)" "status: draft"
ok "committed as project-manager" "$(git -C "$B" log -4 --format=%an | sort -u)" "project-manager"
close
ok "a second run prints done" "$out|$rc" "done|0"
ok "a second run files none" "$(drafts)" 4

echo "== 2. an existing task-NNN owner, an ownerless ✗, two bodies that tick each other =="
bundle; other task-040-later "Later"
pr 1 MERGED "## C (1 ✓ / 1 ✗ — task-040 owns it)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"| 2 | the b row | ✗ | later |"$'\n'
close; ok "an existing task owner prints done, files nothing" "$out|$(drafts)" "done|1"
pr 1 MERGED "## C (1 ✓ / 1 ✗ — flaky upstream)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"| 2 | the b row | ✗ | flaky |"$'\n'
py="$("$S/loopd-python")"
ok "an ownerless ✗ prints accepted, exit 0" "$("$py" -I "$REPO/plugin/core" --instance "$B" criteria-owners "$P/task-034-route-table.md"; echo "rc=$?")" \
  "$(printf 'accepted\t-\tthe b row\nrc=0')"
close; ok "an ownerless ✗ prints done, files nothing" "$out|$(drafts)" "done|1"
closing "$URL/1" "$URL/2"
pr 1 MERGED "## C (1 ✓ / 1 ✗ — #2 owns b)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x 1/0 |"$'\n'"| 2 | the b row | ✗ | #2 |"$'\n'
pr 2 MERGED "## C (1 ✓ / 1 ✗ — #1 owns a)"$'\n\n'"$ROWS| 1 | the a row | ✗ | #1 |"$'\n'"| 2 | the b row | ✓ | y 1/0 |"$'\n'
close; ok "two bodies that tick each other print done" "$out|$(drafts)" "done|1"

echo "== 3. no criteria table: one do entry, written once =="
bundle; pr 1 MERGED $'Just a description.\n'
close
ok "prints in-review" "$out|$rc" "in-review|0"
ok "one Q1 do entry" "$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -c '^Q1: do: check the ✗ criteria')" 1
ok "its Q1 block and Notes line" "$(grep -cE '^### Q1$|· criteria owners unknown · .* · Q1$' "$P/task-034-route-table.md")" 2
close
ok "a second run prints in-review" "$out|$rc" "in-review|0"
ok "a second run writes no second entry" "$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -c 'do: check')" 1
ok "and files no draft" "$(drafts)" 0

echo "== 4. add-task.sh fails: in-review, nothing claimed =="
bundle done; pr 1 MERGED "$(cat "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
close
ok "prints in-review" "$out|$rc" "in-review|0"
ok "names the failure" "$(grep -c 'add-task.sh failed for slice 2' "$TMP/err")" 1

echo "== 5. more missing owners than one close files: held, nothing filed =="
bundle; pr 1 MERGED "$(sed 's/slices 2-5 own/slices 2-10 own/' "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
close
ok "nine missing owners print in-review" "$out|$rc" "in-review|0"
ok "and file no draft" "$(drafts)" 0
ok "the do entry names the cap" "$(grep -c 'do: check the ✗ criteria.*9 missing owners, over the 8' "$P/task-034-route-table.md")" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
