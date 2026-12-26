#!/usr/bin/env bash
# criteria-close.test.sh — plugin/scripts/criteria-close.sh and the core's criteria-owners on a fixture
# bundle, `gh` stubbed: no interpreter or the flag off prints done, a resolver exit other than 3 is
# recorded; a verb exception holds; the incident files four drafts once; an existing owner and two bodies
# that tick each other print done; an ownerless ✗ or no criteria table writes one do entry, once, and its
# answer releases it (an ownerless one per merged PR set); a failing add-task.sh or nine missing owners
# print in-review; a slice with no PR files one do entry. Section 0 runs anywhere; the rest needs a
# Python 3.15 (loopd-python): a named skip locally, a failure in CI.
# Exit: 0 all pass · 1 one failed · 2 no fixture. Reasoning: loopd-core/task-034, task-037.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "criteria-close.test: jq is required" >&2; exit 2; }
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/criteria-close.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CACHE_HOME="$TMP/xdg"

GH="$TMP/gh"; mkdir -p "$TMP/bin" "$GH"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
q="${@: -1}"; i=0; out='{}'
for n in $(printf '%s' "$q" | grep -oE 'number: ?[0-9]+' | tr -dc '0-9\n'); do
  if [ -f "$GH_FIX/$n.body" ]; then
    out="$(jq -c --arg k "p$i" --arg s "$(cat "$GH_FIX/$n.state")" --rawfile b "$GH_FIX/$n.body" \
      '.[$k] = {pullRequest: {state: $s, body: $b, headRefOid: "0123456789abcdef0123456789abcdef01234567"}}' <<<"$out")"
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

q1() { bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -c "^Q1: do: check the ✗ criteria"; }
answer() { bash "$S/fold-answers.sh" --answer-only "$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep "^${1:-Q1}: do:")" "${2:-done}" "$P/task-034-route-table.md" >/dev/null; }
openq() { bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -vF ' --- ' | grep -c "$1"; }
flag() { jq --arg m "$1" '.core = {"criteria-owners": $m}' "$B/instance.config.json" > "$TMP/cfg" && mv "$TMP/cfg" "$B/instance.config.json"; }
C="$TMP/scripts"; mkdir -p "$C"; ln -s "$REPO/plugin/core" "$TMP/core"
for f in "$S"/*; do case "${f##*/}" in loopd-python|criteria-close.sh) ;; *) ln -s "$f" "$C/" ;; esac; done
cp "$S/criteria-close.sh" "$C/"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$1" > "$C/loopd-python"; chmod +x "$C/loopd-python"; }
copy() { out="$(bash "$C/criteria-close.sh" "$P/task-034-route-table.md" 2>"$TMP/err")"; rc=$?; }

echo "== 0a. a task split across slice PRs holds until every slice has a merged PR (loopd-core/task-071) =="
sliced() { # <pr: block lines...>
  { printf -- '---\ntype: Task\ntitle: "Route table"\nkind: build\nstatus: in-review\nopen_questions: []\n'
    printf 'acceptance_criteria:\n  - "a"\n  - "b"\npr_criteria:\n  - "1 · 1"\n  - "2 · 2"\npr:\n'
    printf '  - "%s"\n' "$@"; printf 'timestamp: 2026-12-01T00:00:00Z\n---\n\n# Notes\n'; } > "$P/task-034-route-table.md"
}
bundle; pr 1 MERGED $'Just a description.\n'
sliced "$URL/1 · slice 1"
stub 'exit 3'; copy
ok "no Python 3.15, slice 2 with no PR: in-review" "$out|$rc|$(grep -c 'slice 2 has no PR' "$TMP/err")" "in-review|0|1"
ok "…and one do entry names slice 2, with its block and Notes line" \
   "$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -c '^Q1: do: slice 2 of task-034 has no PR')|$(grep -cE '^### Q1$|· slices without a PR · 2 · Q1$' "$P/task-034-route-table.md")" "1|2"
flag off; copy
ok "core.criteria-owners off, slice 2 with no PR: in-review, no second entry" \
   "$out|$rc|$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -c 'do: slice')" "in-review|0|1"
answer; copy
ok "Q1 answered done while slice 2 still has no PR: a new entry, Q2" \
   "$out|$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -vF ' --- ' | grep -c '^Q2: do: slice 2 of task-034 has no PR')" "in-review|1"
ok "…the entry names the answer command that sets ready" \
   "$(bash "$S/fold-answers.sh" --list "$P/task-034-route-table.md" open_questions | grep -cE '^Q1: do: slice 2 of task-034 has no PR.*; run (/[a-z-]+:answer|answer\.sh) projects/p/tasks/task-034-route-table.md Q1 build to set status: ready')" 1
answer Q2 build; copy
ok "a tick-folded build on Q2: still in-review, Q3 re-filed carrying the command" "$out|$(openq '^Q3: do: slice 2 .*answer[.a-z]* projects/p/tasks/task-034-route-table.md Q3 build')" "in-review|1"
T34="$P/task-034-route-table.md"; st() { sed -n 's/^status: //p' "$T34"; }
fresh() { sliced "$@"; git -C "$B" add -A && git -C "$B" commit -qm fx; copy; git -C "$B" add -A && git -C "$B" commit -qm fx; }
ans() { bash "$S/answer.sh" --instance "$B" "$T34" Q1 "$1" > "$TMP/aout" 2>&1; }
for a in done build; do
  fresh "$URL/1 · slice 1"; ans "$a"
  ok "answer.sh Q1 $a: status ready and a slices to build line" "$(st)|$(grep -cE "by .*: slices to build · 2 · Q1 — $a\$" "$T34")" "ready|1"
  ok "…committed as the human in the answer's own commit, the task doc clean" "$(git -C "$B" log -1 --format='%an: %s')|$(git -C "$B" status --porcelain -- "$T34" | grep -c .)" "Example Human: docs: answer Q1 on task-034-route-table|0"
done
fresh "$URL/1 · slice 1"; printf '%s\tQ1\tbuild\n' "$T34" > "$TMP/batch.tsv"
bash "$S/answer.sh" --instance "$B" --no-publish --batch-file "$TMP/batch.tsv" > "$TMP/aout" 2>&1
ok "reply.sh's call (--batch-file --no-publish) build: status ready" "$(st)|$(grep -c 'slices to build · 2 · Q1' "$T34")" "ready|1"
git -C "$B" checkout -q -- "$T34"
fresh "$URL/1 · slice 1"; bash "$REPO/plugin/scripts/tick-lock.sh" acquire --instance "$B" >/dev/null 2>&1
bash "$S/answer.sh" "$T34" Q1 build > "$TMP/aout" 2>&1
ok "under a tick lock (the queued route), no --instance: recorded, still in-review, said so" "$(st)|$(grep -c 'a tick holds its lock' "$TMP/aout")" "in-review|1"
bash "$REPO/plugin/scripts/tick-lock.sh" release --instance "$B" >/dev/null 2>&1; rm -f "$B/.loopd/.tick-lock"
fresh "$URL/1 · slice 1"; sed -i.bak 's/^  - "2 · 2"$//; s/^  - "1 · 1"$/  - "1 · 1, 2"/' "$T34"; rm -f "$T34.bak"
git -C "$B" add -A && git -C "$B" commit -qm fx; ans done
ok "slice 2 dropped from pr_criteria:, then answered done: no ready" "$(st)" in-review
copy; ok "…and the close runs as today" "$out|$rc" "done|0"
pr 2 OPEN $'Slice 2.\n'; fresh "$URL/1 · slice 1"; sliced "$URL/1 · slice 1" "$URL/2 · slice 2"
sed -i.bak "s|^open_questions: \[\]|open_questions:\n  - \"Q1: do: slice 2 of task-034 has no PR, and no tick dispatches an in-review task\"|" "$T34"; rm -f "$T34.bak"
git -C "$B" add -A && git -C "$B" commit -qm fx; ans build
ok "every slice PR recorded, then answered build: never ready" "$(st)|$(grep -c 'answered Q1' "$TMP/aout")" "in-review|1"
pr 2 OPEN $'Slice 2.\n'; sliced "$URL/1 · slice 1" "$URL/2 · slice 2"; copy
ok "slice 2's PR open: in-review" "$out|$(grep -c 'slice 2 has no merged PR' "$TMP/err")" "in-review|1"
sliced "$URL/1 · slice 1" "$URL/3 · slice 2"; copy
ok "gh cannot read slice 2's PR: in-review" "$out|$(grep -c 'gh cannot read' "$TMP/err")" "in-review|1"
pr 2 MERGED $'Slice 2.\n'; sliced "$URL/1 · slice 1" "$URL/2 · slice 2"; copy
ok "both slices merged: past the hold, flag off prints done" "$out|$rc" "done|0"
plain() { # <pr_criteria line in the frontmatter> <body line>
  { printf -- '---\ntype: Task\ntitle: "Route table"\nkind: build\nstatus: in-review\nopen_questions: []\n'
    printf 'acceptance_criteria:\n  - "a"\n%s\npr: ["%s/1"]\ntimestamp: 2026-12-01T00:00:00Z\n---\n\n# Notes\n%s\n' "$1" "$URL" "$2"; } > "$P/task-034-route-table.md"
}
plain 'pr_criteria: [ ]' ''; copy
ok "the SCHEMA template's empty pr_criteria: [ ] is no split: done, as today" "$out|$rc" "done|0"
plain '' 'pr_criteria: a line in the body'; copy
ok "a body line starting pr_criteria: is no split: done, as today" "$out|$rc" "done|0"

echo "== 0. no interpreter, core.criteria-owners off, a verb exception =="
bundle; pr 1 MERGED $'Just a description.\n'
stub 'exit 3'; copy
ok "loopd-python failing prints done" "$out|$rc" "done|0"
ok "…with one stderr line" "$(grep -c . "$TMP/err")|$(grep -c 'no Python 3.15' "$TMP/err")" "1|1"
ok "…and files nothing" "$(drafts)|$(q1)|$(git -C "$B" status --porcelain | grep -c .)" "0|0|0"
ok "…and records no resolver failure" "$(cat "$B"/.loopd/.core-diff/*.jsonl 2>/dev/null | grep -c '"k":"resolver"')" "0"
stub 'exit 2'; copy
ok "loopd-python exiting 2 prints done, one stderr line" "$out|$rc|$(grep -c . "$TMP/err")" "done|0|1"
ok "…and records resolver exit 2 for criteria-close.sh" \
  "$(cat "$B"/.loopd/.core-diff/*.jsonl 2>/dev/null | grep '"k":"resolver","exit":2,' | grep -c '"script":"scripts/criteria-close.sh"')" "1"
ok "…filing nothing" "$(drafts)|$(q1)|$(git -C "$B" status --porcelain | grep -c .)" "0|0|0"
flag off; close
ok "core.criteria-owners off prints done" "$out|$rc" "done|0"
ok "…with one stderr line, filing nothing" "$(grep -c . "$TMP/err")|$(drafts)|$(q1)" "1|0|0"
bundle; pr 1 MERGED "$(cat "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
printf '#!/usr/bin/env bash\necho Traceback >&2; exit 1\n' > "$TMP/boom"; chmod +x "$TMP/boom"
stub "echo $TMP/boom"; copy
ok "a verb exception (exit 1, no missing line) prints in-review" "$out|$rc" "in-review|0"
ok "…and files its do entry, no draft" "$(q1)|$(drafts)" "1|0"
ok "…naming the exit" "$(grep -c 'do: check the ✗ criteria.*exited 1 with no missing owner' "$P/task-034-route-table.md")" 1

if ! "$S/loopd-python" --no-write >/dev/null 2>&1; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 — required in CI"; echo "pass=$pass fail=$((fail+1))"; exit 1; fi
  echo "  SKIP  sections 1-6: no Python 3.15 (loopd-python)"; echo "pass=$pass fail=$fail"; [ "$fail" -eq 0 ]; exit
fi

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
ok "an ownerless ✗ prints ownerless with the merged PR set, exit 0" "$("$py" -I "$REPO/plugin/core" --instance "$B" criteria-owners "$P/task-034-route-table.md"; echo "rc=$?")" \
  "$(printf 'ownerless\t%s/1\tthe b row\nrc=0' "$URL")"
close; ok "an ownerless ✗ prints in-review, files no draft" "$out|$rc|$(drafts)" "in-review|0|1"
closing "$URL/1" "$URL/2"
pr 1 MERGED "## C (1 ✓ / 1 ✗ — #2 owns b)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x 1/0 |"$'\n'"| 2 | the b row | ✗ | #2 |"$'\n'
pr 2 MERGED "## C (1 ✓ / 1 ✗ — #1 owns a)"$'\n\n'"$ROWS| 1 | the a row | ✗ | #1 |"$'\n'"| 2 | the b row | ✓ | y 1/0 |"$'\n'
close; ok "two bodies that tick each other print done" "$out|$(drafts)" "done|1"

echo "== 2b. an ownerless ✗ holds in-review until its do entry is answered (D1, D2, D6-D9) =="
C1="| 2 | the b row | ✗ | flaky |"
bundle; pr 1 MERGED "## C (1 ✓ / 1 ✗ — flaky upstream)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"$C1"$'\n'
close
ok "one merged PR, one ownerless ✗: in-review" "$out|$rc|$(drafts)" "in-review|0|0"
ok "…one do entry with the check-the-✗-criteria prefix, naming the row" \
  "$(openq "^Q1: do: check the ✗ criteria of $URL/1: 1 name no owner (the b row); answer done to accept them, or set status: ready by hand")" 1
ok "…its block and the merged-set Notes line" "$(grep -cE "^### Q1$|· criteria ownerless · $URL/1 · Q1$" "$P/task-034-route-table.md")" 2
close
ok "a second run, unanswered: in-review, no second entry" "$out|$(openq 'do: check')|$(grep -c '^### Q' "$P/task-034-route-table.md")" "in-review|1|1"
answer; close
ok "answered done: done, no second entry, one stderr line" \
  "$out|$rc|$(grep -c '^### Q' "$P/task-034-route-table.md")|$(grep -c 'ownerless ✗ rows of .* were accepted' "$TMP/err")" "done|0|1|1"
awk -v u="  - $URL/2" '{ print } $0 == "  - '"$URL"'/1" { print u }' "$P/task-034-route-table.md" > "$TMP/t" && mv "$TMP/t" "$P/task-034-route-table.md"
pr 2 MERGED "## C (1 ✓ / 1 ✗ — later)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"| 2 | the c row | ✗ | later |"$'\n'
close
ok "a second merged PR with a new ownerless ✗: in-review, a new entry for the new set" \
  "$out|$(openq "^Q2: do: check the ✗ criteria of $URL/1 $URL/2: 2 name no owner (the b row; the c row)")" "in-review|1"
answer Q2; close
ok "…answered done: done" "$out|$rc" "done|0"
bundle; pr 1 MERGED "## C (1 ✓ / 2 ✗ — see rows)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"| 2 | the b row | ✗ | slice 2 owns it |"$'\n'"| 3 | the c row | ✗ | flaky |"$'\n'
close
ok "mixed body, one ownerless and one missing owner: in-review, no draft yet" \
  "$out|$(drafts)|$(openq '^Q1: do: check the ✗ criteria .*: 1 name no owner (the c row)')" "in-review|0|1"
answer; close
ok "…answered done: the missing owner's draft is filed, then done" \
  "$out|$(drafts)|$(grep -h '^title:' "$P"/task-035-*.md | sed 's/^title: "//; s/:.*//')" "done|1|Slice 2 of task-034"
bundle; pr 1 MERGED "## C (0 ✓ / 4 ✗ — later)"$'\n\n'"$ROWS| 1 | the x --- y row | ✗ | later |"$'\n'"| 2 | the d row | ✗ | later |"$'\n'"| 3 | the e row | ✗ | later |"$'\n'"| 4 | the f row | ✗ | later |"$'\n'
close
ok "a row carrying the answer separator: the entry stays open, the count and three rows named" \
  "$out|$(openq "^Q1: do: check the ✗ criteria of $URL/1: 4 name no owner (the x - y row; the d row; the e row; …); answer done")" "in-review|1"
LONG="x$(printf 'ä%.0s' $(seq 250))"
bundle; pr 1 MERGED "## C (0 ✓ / 1 ✗ — later)"$'\n\n'"$ROWS| 1 | $LONG | ✗ | later |"$'\n'
out="$(LC_ALL=C bash "$S/criteria-close.sh" "$P/task-034-route-table.md" 2>"$TMP/err")"; rc=$?
ok "a long non-ASCII row under a byte-wise locale: its do entry is filed whole" \
  "$out|$rc|$(openq "^Q1: do: check the ✗ criteria of $URL/1: 1 name no owner (x$(printf 'ä%.0s' $(seq 196))\.\.\.)")" "in-review|0|1"
bundle; pr 1 MERGED "## C (1 ✓ / 1 ✗ — see rows)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'"| 2 | the b row | ✗ | PR 2 |"$'\n'
close
ok "a ✗ row saying 'PR 2' is read as repo PR #2, a missing owner: its draft, then done (D5)" \
  "$out|$(drafts)|$(openq 'do: check')|$(grep -h '^title:' "$P"/task-035-*.md | sed 's/^title: "//; s/:.*//')" "done|1|0|#2 of task-034"
bundle; for n in 2 3 4 5; do other "task-04$n-s$n" "Slice $n of task-034"; done
pr 1 MERGED "$(cat "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
close; ok "every ✗ row names an existing slice: done, nothing filed" "$out|$(drafts)|$(openq 'do: check')" "done|4|0"
bundle; pr 1 MERGED "## C (1 ✓ / 0 ✗)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'
close; ok "every row ✓: done, nothing filed" "$out|$(drafts)|$(openq 'do: check')" "done|0|0"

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
answer
close
ok "answered, still unknown: prints done" "$out|$rc" "done|0"
ok "…with one stderr line and no second entry" \
  "$(grep -c 'still unknown after Q1 was answered' "$TMP/err")|$(grep -c '· criteria owners unknown ·' "$P/task-034-route-table.md")|$(drafts)" "1|1|0"
pr 1 MERGED "$(cat "$REPO/tests/fixtures/pr-body/loopd-slices-incident.md")"
close
ok "answered, one missing: files the drafts, then done" "$out|$(drafts)" "done|4"
bundle; pr 1 MERGED $'Just a description.\n'; close
answer
bash "$S/fold-answers.sh" "$P/task-034-route-table.md" >/dev/null
pr 1 MERGED "## C (1 ✓ / 0 ✗)"$'\n\n'"$ROWS| 1 | the a row | ✓ | x.sh 1/0 |"$'\n'
close
ok "answered and folded, none missing: done" "$out|$rc|$(drafts)" "done|0|0"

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

echo "== 6. core.criteria-owners absent, shadow and on all run the verb =="
for m in absent shadow on; do
  bundle; [ "$m" = absent ] || flag "$m"; pr 1 MERGED $'Just a description.\n'
  close; ok "$m: no criteria table holds it" "$out|$(q1)" "in-review|1"
done

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
