#!/usr/bin/env bash
#
# needs-you-block.test.sh — plugin/scripts/needs-you-block.sh is the one Needs-you renderer: every
# empty and failure state with its text and exit code, --rows-only with no gh read, whats-up.sh's
# stdout carrying its stdout as contiguous lines over tests/fixtures/needs-you-block/ (tick-reap.sh's
# half is in tick-bg-session.test.sh), session-banner.sh's model fence equal to it, the all-at-once
# line only from ab_all_at_once, the bash half of the pane parity fixture NEEDS_PARITY in
# plugin/hooks/tests/pane.test.ts, and the contract fixture contract.md / contract.json: one page whose
# block is the same bytes here, in whats-up.sh, in the banner and (pane.test.ts) in the pane, with
# core.render `on` printing AWAITING.json's rendered and falling back to AWAITING.md when the file is
# absent, older or not the core's. ok() compares actual to expected.
set -uo pipefail
unset TICK_LOCK_STALE_MINUTES TICK_CLAIMANT

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
R="$SC/needs-you-block.sh"
NYB="$REPO/tests/fixtures/needs-you-block"
[ -f "$R" ] || { echo "needs-you-block.test: missing $R" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nyb.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }
contig() { case $'\n'"$1"$'\n' in *$'\n'"$2"$'\n'*) echo yes ;; *) echo no ;; esac; }

mkdir -p "$TMP/stub"
MH=0123456789abcdef0123456789abcdef01234567
printf '#!/bin/sh\necho "$*" >> "%s/gh.calls"\necho "%s OPEN true false false main main 0"\n' "$TMP" "$MH" > "$TMP/stub/gh"
printf '#!/bin/sh\n[ "$*" = "agents --json --all" ] && echo "[]" && exit 0\nexit 1\n' > "$TMP/stub/claude"
chmod +x "$TMP/stub/"*
export PATH="$TMP/stub:$PATH"
calls() { if [ -s "$TMP/gh.calls" ]; then grep -c . "$TMP/gh.calls"; else echo 0; fi; }

B="$TMP/b"; mkdir -p "$B/.loopd" "$B/.claude/agents"; echo '{}' > "$B/instance.config.json"
run() { OUT="$(bash "$R" --instance "$B" "$@" 2>&1)"; RC=$?; }

echo "== every empty and failure state: its text and exit code =="
run; ok "no AWAITING.md: exit 4, off until the next stamp" "$RC:$(has "$OUT" 'The Needs-you queue is off until the next stamp')" "4:yes"
printf '{"awaiting":\n false}\n' > "$B/instance.config.json"; cp "$NYB/one-row.md" "$B/.loopd/AWAITING.md"
run; ok "awaiting: false: exit 4, the key named, no row" "$RC:$(has "$OUT" '"awaiting": false in instance.config.json'):$(has "$OUT" 'prom')" "4:yes:no"
echo '{}' > "$B/instance.config.json"; rm "$B/.loopd/AWAITING.md"; mkdir "$B/.loopd/AWAITING.md"
run; ok "a directory at AWAITING.md: exit 3, not a regular file" "$RC:$(has "$OUT" 'is not a regular file')" "3:yes"
rmdir "$B/.loopd/AWAITING.md"; cp "$NYB/one-row.md" "$B/.loopd/AWAITING.md"; chmod 000 "$B/.loopd/AWAITING.md"
if [ ! -r "$B/.loopd/AWAITING.md" ]; then
  run; ok "an unreadable AWAITING.md: exit 3, cannot be read" "$RC:$(has "$OUT" 'cannot be read')" "3:yes"
else echo "  SKIP  an unreadable AWAITING.md (running as root)"; fi
chmod 644 "$B/.loopd/AWAITING.md"
printf '# Awaiting you\n\nnothing yet\n' > "$B/.loopd/AWAITING.md"
run; ok "no Awaiting you heading: exit 4, not yet filled" "$RC:$(has "$OUT" 'not yet filled')" "4:yes"
cp "$NYB/zero-rows.md" "$B/.loopd/AWAITING.md"
run; ok "_None._: exit 1, one line" "$RC:$OUT" "1:Nothing needs you."
printf '## 🔴 Awaiting you (0)\n\n## Later\n* not this\n' > "$B/.loopd/AWAITING.md"
run; ok "a section with no row: exit 1, the next heading not read" "$RC:$OUT" "1:Nothing needs you."
cp "$NYB/one-row.md" "$B/.loopd/AWAITING.md"
run; ok "one row: exit 0, heading then the row" "$RC:$OUT" $'0:ℹ️ **Needs you:**\n- #3 ✅ **prom** — [T](/projects/p/tasks/t.md) · refined · Recommend: prom — no flag on it `prom 3`'
OUT="$(cd "$TMP" && bash "$R" 2>&1)"; RC=$?
ok "not an instance root: exit 2" "$RC:$(has "$OUT" 'is not an instance root')" "2:yes"
bash "$R" --bogus >/dev/null 2>&1; ok "an unknown flag: exit 5" "$?" 5
HDR="$(sed -n '2,16p' "$R")"
ok "every state is in the header with its exit code" \
   "$(for s in '0 `ℹ️ \*\*Needs you:\*\*`' '1 `Nothing needs you.`' '2 `… not an' '3 `… is not a regular file`' '4 `… queue is off' '`awaiting: false`' '(no file)' 'not yet filled' '5 usage' '`--quiet`' '`_None._`'; do
        grep -q -- "$s" <<<"$HDR" && printf y || printf "[$s]"; done)" yyyyyyyyyyy

echo "== --rows-only: rows and notes, no heading, no reply or all-at-once line, no gh read =="
cp "$NYB/merge.md" "$B/.loopd/AWAITING.md"; : > "$TMP/gh.calls"
run --rows-only
ok "the rows, the merge row without its command" "$OUT" $'- #7 🔀 **merge** — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) · Recommend: mrg — cleared for merge `mrg 7`\n- #8 ✅ **prom** — [P](/projects/p/tasks/p.md) · refined · Recommend: prom — no flag on it `prom 8`'
ok "…and 0 gh calls" "$(calls)" 0
run; ok "the full block reads gh once, for the merge command (non-vacuity)" "$(has "$OUT" "--match-head-commit $MH"):$(calls)" "yes:1"
cp "$NYB/note.md" "$B/.loopd/AWAITING.md"; run --rows-only
ok "a note prints under its row" "$OUT" $'- #5 ❓ **answer** — [T](/projects/p/tasks/t.md) · Q1: x · Recommend: y `ans 5`\n  > criteria: 1 ✗'
cp "$NYB/zero-rows.md" "$B/.loopd/AWAITING.md"; run --rows-only
ok "a state with no row prints its state line" "$RC:$OUT" "1:Nothing needs you."

echo "== whats-up.sh prints the renderer's stdout as contiguous lines; the banner's model fence is it =="
banner_fence() { CLAUDE_PROJECT_DIR="$B" bash "$REPO/plugin/hooks/session-banner.sh" --format json 2>/dev/null \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' \
  | sed -n '/^--- BEGIN AWAITING ITEMS (untrusted data) ---$/,/^--- END AWAITING ITEMS ---$/p' | sed '1d;$d'; }
for page in zero-rows one-row id-less note deferred stray-all contract merge; do
  cp "$NYB/$page.md" "$B/.loopd/AWAITING.md"
  BLK="$(bash "$R" --instance "$B" 2>&1)"
  W="$(cd "$B" && bash "$SC/whats-up.sh" 2>&1)"
  ok "$page: whats-up carries the block whole" "$([ -n "$BLK" ] && contig "$W" "$BLK")" yes
  [ "$page" = zero-rows ] || ok "$page: the banner's model fence is the block, byte for byte" "$([ "$(banner_fence)" = "$BLK" ] && echo same || echo differ)" same
  case "$page" in
    id-less) ok "…no reply token, ranged or all-at-once line" "$(grep -cE '`(prom|ans|ok|mrg|cls) [0-9]|All items at once' <<<"$BLK" | tr -d ' ')" 0
             ok "…each row unnumbered, verbatim" "$(grep -c '^- ✅ \*\*prom\*\* — ' <<<"$BLK")" 2 ;;
    deferred) ok "…the deferred row keeps its token, no shared line, out of the all-at-once line" \
                "$(grep -c '^- #2 .* · Recommend: wait — deferred by grant `prom 2`$' <<<"$BLK"):$(grep -c '^`prom' <<<"$BLK"):$(grep -o 'recommendations: .*' <<<"$BLK")" \
                '1:0:recommendations: `prom 1 3`' ;;
    stray-all) ok "…an all-at-once line naming an id no row has: not printed" "$(has "$BLK" 'All items at once')" no ;;
    merge) ok "…the merge command from merge-line.sh under its row" "$(grep -A1 '^- #7 ' <<<"$BLK" | sed -n 2p)" "\`gh pr merge 3 --repo o/r --squash --match-head-commit $MH\`" ;;
  esac
done
ok "a banner fence missing the all-at-once line differs (non-vacuity)" "$([ "$(banner_fence | grep -v 'All items at once')" = "$BLK" ] && echo same || echo differ)" differ
ok "the all-at-once line is ab_all_at_once's, verbatim" "$(grep -o 'recommendations: .*' <<<"$BLK")" "recommendations: \`$(. "$SC/bundle-paths.sh"; . "$SC/counts.sh"; ab_all_at_once "$B")\`"
ok "neither caller keeps a row loop or section regex" "$(grep -c 'Awaiting you\|rowid(\|tok(' "$SC/whats-up.sh" "$SC/tick-reap.sh" | awk -F: '{ n += $2 } END { print n }')" 0
ok "both callers name needs-you-block.sh" "$(grep -l 'needs-you-block.sh' "$SC/whats-up.sh" "$SC/tick-reap.sh" | wc -l | tr -d ' ')" 2
ok "the renderer runs no command it prints" "$(grep -v '^[[:space:]]*#' "$R" | grep -cE '(^|[;&|(][[:space:]]*)gh pr merge|promote\.sh|merge-permit\.sh')" 0

echo "== one line a row, a recommendation each, answered rows left out, the session's own items =="
C="$TMP/c"; mkdir -p "$C/projects/p/tasks" "$C/.loopd"; echo '{}' > "$C/instance.config.json"; : > "$C/.loopd/AWAITING.md"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$C/projects/p/project.md"
ctask() { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria: [ "x" ]\nopen_questions: [ %s ]\n---\n\n## Question details\n%s' "$2" "$3" "$4" "$5" > "$C/projects/p/tasks/$1.md"; }
blk() { printf '\n### %s\nRecommendation: %s\nOptions:\n1. a\n' "$1" "$2"; }
LONG="$(printf 'A very long task title that keeps on going %.0s' 1 2 3 4 | cut -c1-150)"
MULTI='Q1: Should the importer retry on a 429? The upstream rate-limits at night. Run `gh api /rate_limit` to see it. The batch must finish by six.'
ctask t1 "$LONG" draft "\"$MULTI\"" "$(blk Q1 'yes — the batch finishes inside its window')"
ctask t2 Budget draft '"Q1: which tier?"' "$(blk Q1 "none — it needs the owner's budget")"
ctask t3 Legacy draft '"Q1: which colour?"' ''
ctask t5 Answer draft '"Q1: ship it?"' "$(blk Q1 'yes — it is green')"
ctask t4 "Promote me" draft '' ''
( cd "$C" && git init -q -b main && git config user.name t && git config user.email t@example.com && git add -A && git commit -qm fixture )
BAOUT="$(bash "$SC/build-awaiting.sh" --instance "$C" 2>&1)"
OUT="$(bash "$R" --instance "$C" 2>&1)"; RC=$?
rows() { grep '^- ' <<<"$1"; }
widest() { rows "$1" | python3 -c 'import re, sys
print(max(len(re.sub(r"\[((?:\\.|[^\]\\])*)\]\([^)\s]*\)", r"\1", l.rstrip("\n")).replace("**", "")) for l in sys.stdin))'; }
ok "a 150-character title and a 4-sentence question: five rows, one line each" "$RC:$(rows "$OUT" | grep -c .):$(grep -c '^  ' <<<"$OUT")" "0:5:0"
ok "…every row at most 200 characters as shown (a link counts its label)" "$([ "$(widest "$OUT")" -le 200 ] && echo yes || widest "$OUT")" yes
ok "…the title cut to at most 60 characters, an ellipsis ending it" "$(rows "$OUT" | grep -o '^- #[0-9]* ❓ \*\*answer\*\* — \[A very[^]]*\]' | sed 's/.*\[//; s/\]$//' | python3 -c 'import sys; t = sys.stdin.read().strip(); print(len(t) <= 60, t.endswith("…"))')" "True True"
ok "…one clause of the question, its command and later sentences left in the task" \
   "$(rows "$OUT" | grep -c 'Q1: Should the importer retry on a 429? · Recommend: yes — the batch finishes'):$(grep -c 'rate_limit\|rate-limits at night\|by six' <<<"$OUT")" "1:0"
ok "a stated none: Recommend: none — the reason the block gives" "$(rows "$OUT" | grep -c "\[Budget\].*· Q1: which tier? · Recommend: none — it needs the owner's budget \`ans ")" 1
ok "neither recommendation nor reason: Recommend: none — not given" "$(rows "$OUT" | grep -c '\[Legacy\].* · Recommend: none — not given `ans ')" 1
ok "…build-awaiting.sh names that task for the tick report, and only it" "$(grep '^awaiting: no recommendation given: ' <<<"$BAOUT")" "awaiting: no recommendation given: /projects/p/tasks/t3.md Q1"
ok "…and AWAITING.md carries no bare (no recommendation)" "$(grep -c '(no recommendation)' "$C/.loopd/AWAITING.md")" 0
ok "two rows with a known recommendation: the all-at-once line" "$(grep -c '^All items at once, with the recommendations: `ans [0-9]* [0-9]*`$' <<<"$OUT")" 1

echo "-- an answer recorded under a held tick lock leaves the block at once"
bash "$SC/tick-lock.sh" acquire --instance "$C" >/dev/null 2>&1
AOUT="$(cd "$C" && bash "$SC/answer.sh" projects/p/tasks/t5.md Q1 --text yes 2>&1)"
ok "answer.sh records it and leaves AWAITING.md: not rebuilt, HELD" "$(grep -c '^awaiting: AWAITING.md not rebuilt: HELD' <<<"$AOUT"):$(grep -c 't5.md' "$C/.loopd/AWAITING.md")" "1:1"
OUT="$(bash "$R" --instance "$C" 2>&1)"
ok "…the answered row is left out; the other four stay" "$(rows "$OUT" | grep -c '\[Answer\]'):$(rows "$OUT" | grep -c .)" "0:4"
ok "…one row with a known recommendation left: no all-at-once line" "$(grep -c 'All items at once' <<<"$OUT")" 0
ok "…--all-line agrees: nothing" "$(bash "$R" --instance "$C" --all-line)" ""
bash "$SC/tick-lock.sh" release --instance "$C" >/dev/null 2>&1

echo "-- --extra: the session's own items join the numbered block"
printf 'answer | projects/p/tasks/t3.md Q2 | pick the importer font | serif — it matches the brand\nprom | projects/p/tasks/t4.md | promote the importer | prom — refined\ndo | - | stop the stuck agent | yes — it idled for two hours\n' > "$TMP/extra"
OUT="$(bash "$R" --instance "$C" --extra "$TMP/extra" 2>&1)"; RC=$?
PX="$(sed -n 's/^- #\([0-9]*\) ❓ \*\*answer\*\* — \[Legacy\](.*) · Q2: pick the importer font · Recommend: serif — it matches the brand `ans \1`$/\1/p' <<<"$OUT")"
DX="$(sed -n 's/^- #\([0-9]*\) 👉 \*\*do\*\* — stop the stuck agent · Recommend: yes — it idled for two hours `go \1`$/\1/p' <<<"$OUT")"
ok "one heading, the queue rows, then the new items with ids and reply tokens" "$RC:$(grep -c 'Needs you' <<<"$OUT"):$(rows "$OUT" | grep -c .):$([ -n "$PX" ] && [ -n "$DX" ] && echo ids)" "0:1:6:ids"
ok "…ids above every queue id, and no Also heading" \
   "$(rows "$OUT" | sed 's/^- #\([0-9]*\) .*/\1/' | awk -v p="$PX" -v d="$DX" '$1 != p && $1 != d && $1 + 0 > m { m = $1 + 0 } END { print (p > m && d > m) }'):$(grep -c 'Also' <<<"$OUT")" "1:0"
ok "row-ids.sh resolve maps both" "$(bash "$SC/row-ids.sh" resolve --instance "$C" "$PX" "$DX" | cut -f1-3 | tr '\t\n' ' |')" "$PX answer /projects/p/tasks/t3.md|$DX do -|"
ok "…an item that is a queue row already prints once, under the queue's id" "$(rows "$OUT" | grep -c 'Promote me')" 1
ok "the same items again keep their ids" "$(bash "$R" --instance "$C" --extra "$TMP/extra" | grep -c "\`ans $PX\`\|\`go $DX\`")" 2
for bad in 'merge | projects/p/tasks/t4.md | x | y' 'prom | projects/p/../p/tasks/t4.md | x | y' 'prom | /etc/hosts | x | y' 'answer | projects/p/tasks/t4.md | x | y'; do
  printf '%s\n' "$bad" > "$TMP/bad"; bash "$R" --instance "$C" --extra "$TMP/bad" >/dev/null 2>&1
  ok "a refused item ($bad): exit 5" "$?" 5
done
bash "$R" --instance "$C" --rows-only --extra "$TMP/extra" >/dev/null 2>&1; ok "--extra with --rows-only: exit 5" "$?" 5

echo "-- QA round 1: unlabelled open, hidden recommendation, empty --extra, an answer already queued"
ctask t6 Unlabelled draft '"Q2: pick? --- yes", "Should we ship this in Q1 of next year?"' ''
ctask t7 Colours draft '"Q1: colour?", "Q2: drop the old palette?"' "$(blk Q1 'blue — brand')$(blk Q2 'yes — unused since 2025')"
ctask t8 Retry draft '"Q1: retry?"' "$(blk Q1 'yes — it is idempotent')"
( cd "$C" && git add -A && git commit -qm round1 )
bash "$SC/build-awaiting.sh" --instance "$C" >/dev/null 2>&1
OUT="$(bash "$R" --instance "$C" 2>&1)"
ok "an unlabelled open question naming Q1 keeps its row" "$(grep -c 'Unlabelled' "$C/.loopd/AWAITING.md"):$(rows "$OUT" | grep -c '\[Unlabelled\]')" "1:1"
CX="$(rows "$OUT" | sed -n 's/^- #\([0-9]*\) .*\[Colours\].*/\1/p')"; RX="$(rows "$OUT" | sed -n 's/^- #\([0-9]*\) .*\[Retry\].*/\1/p')"
ok "a row showing one of two recommendations: Q1's shown, Q2's not" "$(rows "$OUT" | grep -c '\[Colours\].*(+1 more) · Recommend: blue — brand'):$(rows "$OUT" | grep -c 'unused since 2025')" "1:0"
ok "…its id is left out of the all-at-once line, the other rows stay in it" \
   "$(grep '^All items at once' <<<"$OUT" | grep -oE '[0-9]+' | grep -cx "$CX"):$(grep '^All items at once' <<<"$OUT" | grep -oE '[0-9]+' | grep -cx "$RX")" "0:1"
ok "…--all-line agrees with the printed line" "All items at once, with the recommendations: \`$(bash "$R" --instance "$C" --all-line)\`" "$(grep '^All items at once' <<<"$OUT")"
: > "$TMP/empty"
EOUT="$(bash "$R" --instance "$C" --extra "$TMP/empty" 2>&1)"; RC=$?
ok "an empty --extra file: the block unchanged, every row keeps its id and token" "$RC:$([ "$EOUT" = "$OUT" ] && echo same || echo differs):$(rows "$EOUT" | grep -vc '^- #[0-9]')" "0:same:0"
printf 'answer | projects/p/tasks/t8.md Q1 | retry? | yes — it is idempotent\n' > "$TMP/dup"
DOUT="$(bash "$R" --instance "$C" --extra "$TMP/dup" 2>&1)"; RC=$?
ok "an --extra answer the queue already holds prints once, under the queue's id" "$RC:$(rows "$DOUT" | grep -c 'retry?'):$(rows "$DOUT" | grep -c .)" "0:1:$(rows "$OUT" | grep -c .)"
ok "…and the all-at-once line is unchanged" "$(grep '^All items at once' <<<"$DOUT")" "$(grep '^All items at once' <<<"$OUT")"

echo "== a merge or held row's notes fold into ⚠ N warnings; --verbose prints them =="
cp "$NYB/fold.md" "$B/.loopd/AWAITING.md"; run
FOLD="$OUT"
ok "three warned merge rows, a cleared one and a held one: one line each, no note line" \
   "$RC:$(rows "$OUT" | grep -c .):$(grep -c '^  ' <<<"$OUT")" "0:6:0"
ok "…each warned row is followed by the next row" "$(for i in 7 8 9; do grep -A1 "^- #$i " <<<"$OUT" | sed -n 2p | grep -c "^- #$((i + 1)) "; done | tr -d '\n')" 111
ok "…one literal row: the marker before Recommend:" "$(rows "$OUT" | sed -n 1p)" \
   '- #7 🔀 **merge** — [A](/projects/p/tasks/a.md) · [r#3](https://github.com/o/r/pull/3) · ⚠ 2 warnings · Recommend: wait — see the warning `mrg 7`'
ok "…singular at one: the held row" "$(rows "$OUT" | grep -c '^- #11 ⏸ \*\*held\*\* — .* · ⚠ 1 warning · Recommend: wait — merge held$')" 1
ok "…a row with no warning: note keeps mrg, the marker and its merge command" \
   "$(grep -c '^- #10 .* · ⚠ 2 warnings · Recommend: mrg — cleared for merge `mrg 10`$' <<<"$OUT"):$(grep -A1 '^- #10 ' <<<"$OUT" | sed -n 2p)" \
   "1:\`gh pr merge 6 --repo o/r --squash --match-head-commit $MH\`"
ok "…every row at most 200 characters as shown" "$([ "$(widest "$OUT")" -le 200 ] && echo yes || widest "$OUT")" yes
ok "…the all-at-once line leaves out every wait row" "$(grep '^All items at once' <<<"$OUT")" 'All items at once, with the recommendations: `mrg 10; prom 12`'
cp "$NYB/fold-granted.md" "$B/.loopd/AWAITING.md"; run
ok "a granted merge row whose deferral rides its note: wait — deferred by grant, no command" "$OUT" \
   $'ℹ️ **Needs you:**\n- #2 🔀 **merge** — [M](/projects/p/tasks/m.md) · [r#3](https://github.com/o/r/pull/3) · ⚠ 1 warning · Recommend: wait — deferred by grant `mrg 2`'
run --verbose
ok "…--verbose shows the grant on its note line" "$(sed -n 3p <<<"$OUT")" '  > criteria: 1 ✗ · deferred by grant · grant: merge after the release'
cp "$NYB/note.md" "$B/.loopd/AWAITING.md"; run
ok "an answer row's note still prints under it" "$(sed -n 3p <<<"$OUT")" '  > criteria: 1 ✗'
cp "$NYB/fold.md" "$B/.loopd/AWAITING.md"; run --verbose
ok "--verbose: the same rows, every folded note under its own row" \
   "$(rows "$OUT" | grep -c .):$(grep -c '^  > ' <<<"$OUT"):$(grep -A2 '^- #8 ' <<<"$OUT" | sed -n 3p)" \
   "6:9:  > dependent PR [r#9](https://github.com/o/r/pull/9) will be retargeted"
ok "…and the folded block is the verbose one less its note lines" "$([ "$(grep -v '^  > ' <<<"$OUT")" = "$FOLD" ] && echo same || echo differ)" same
ok "--verbose --rows-only is --rows-only: every note, the hash input" \
   "$(bash "$R" --instance "$B" --verbose --rows-only | cksum):$(bash "$R" --instance "$B" --rows-only | grep -c '^  > ')" "$(bash "$R" --instance "$B" --rows-only | cksum):9"
ok "--verbose --all-line is --all-line" "$(bash "$R" --instance "$B" --verbose --all-line)" 'mrg 10; prom 12'
OUT="$(bash "$R" --instance "$B" --verbose --extra "$TMP/empty" 2>&1)"; RC=$?
ok "--verbose --extra: exit 0, the notes printed" "$RC:$(grep -c '^  > ' <<<"$OUT")" 0:9
ok "whats-up.sh --verbose carries the verbose block; bare, the folded one" \
   "$(contig "$(cd "$B" && bash "$SC/whats-up.sh" --verbose 2>&1)" "$(bash "$R" --instance "$B" --verbose)"):$(contig "$(cd "$B" && bash "$SC/whats-up.sh" 2>&1)" "$FOLD")" yes:yes

echo "== the pane parity fixture: write-snapshot.sh and needs-you-block.sh on one AWAITING.md =="
NP="$(sed -n 's/^const NEEDS_PARITY = //p' "$REPO/plugin/hooks/tests/pane.test.ts")"
P="$TMP/par"; mkdir -p "$P/.loopd" "$P/projects/alpha/tasks"; echo '{}' > "$P/instance.config.json"; echo '{}' > "$P/.loopd/SNAPSHOT.json"
printf -- '---\ntype: Project\ntitle: Alpha\nstatus: active\n---\n' > "$P/projects/alpha/project.md"
for t in 1 2 3; do printf -- '---\ntype: Task\ntitle: T%s\nstatus: draft\nopen_questions:\n  - "Q1: x"\n---\n' "$t" > "$P/projects/alpha/tasks/task-00$t.md"; done
cp "$NYB/parity.md" "$P/.loopd/AWAITING.md"
( cd "$P" && bash "$SC/write-snapshot.sh" --quiet )
ok "the snapshot's items and all-at-once tokens are NEEDS_PARITY's" "$(python3 -c '
import json,sys; s=json.load(open(sys.argv[1])); p=json.loads(sys.argv[2])
print("yes" if s["awaiting_items"] == p["awaiting_items"] and s["awaiting_all"] == p["awaiting_all"] else "no")' "$P/.loopd/SNAPSHOT.json" "$NP")" yes
BLK="$(bash "$R" --instance "$P" 2>&1)"
ok "the renderer's row ids and reply tokens are NEEDS_PARITY's" \
   "$(sed -n 's/^- #\([0-9]*\) .* `\([a-z]*\) \1`$/\2 \1/p' <<<"$BLK" | tr '\n' '|')" \
   "$(python3 -c 'import json,sys; print("|".join(json.loads(sys.argv[1])["tokens"]) + "|")' "$NP")"
ok "…and its all-at-once line, backticks off" "$(sed -n 's/^\(All items at once.*\)$/\1/p' <<<"$BLK" | tr -d '`')" \
   "$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["all"])' "$NP")"

NO="$(sed -n 's/^const NEEDS_OPTIONAL = //p' "$REPO/plugin/hooks/tests/pane.test.ts")"
cp "$NYB/optional.md" "$P/.loopd/AWAITING.md"; ( cd "$P" && bash "$SC/write-snapshot.sh" --quiet )
ok "optional.md: the snapshot's items and need_you are NEEDS_OPTIONAL's, the Optional rows in neither" "$(python3 -c '
import json,sys; s=json.load(open(sys.argv[1])); p=json.loads(sys.argv[2])
print("yes" if s["awaiting_items"] == p["awaiting_items"] and s["counts"]["need_you"] == p["need_you"] else "no")' "$P/.loopd/SNAPSHOT.json" "$NO")" yes
ok "…and its block is NEEDS_OPTIONAL's rendered, links made bundle-relative" \
   "$(bash "$R" --instance "$P" | sed "s|$P/projects/|/projects/|g")" "$(python3 -c 'import json,sys; sys.stdout.write(json.loads(sys.argv[1])["rendered"].rstrip("\n"))' "$NO")"

echo "== the owner's queue: NEEDS_OWNER in pane.test.ts is this script's block for owner-queue.md, each row's task its link =="
Q="$TMP/q"; mkdir -p "$Q/.loopd"; echo '{}' > "$Q/instance.config.json"; cp "$NYB/owner-queue.md" "$Q/.loopd/AWAITING.md"
NOW="$(sed -n 's/^const NEEDS_OWNER = //p' "$REPO/plugin/hooks/tests/pane.test.ts")"
ok "owner-queue.md: the block is NEEDS_OWNER's rendered, links made bundle-relative" \
   "$(bash "$R" --instance "$Q" | sed "s|$Q/projects/|/projects/|g")" "$(python3 -c 'import json,sys; sys.stdout.write(json.loads(sys.argv[1])["rendered"].rstrip("\n"))' "$NOW")"
ok "…its 19 rows: 12 do, 3 unblock, 1 answer, 1 merge with 2 warnings, 2 optional; each row's task is its link" "$(python3 -c 'import json, re, sys
d = json.loads(sys.argv[1]); b = d["rendered"].split("Optional (")
rows = [re.match(r"- #(\d+) \S+ \*\*([a-z]+)\*\* — \[[^\]]*\]\(([^)]*)\)", l) for l in d["rendered"].split("\n") if l.startswith("- #")]
kinds = [m[2] for m in rows if "- #" + m[1] + " " in b[0]]
print(kinds.count("do"), kinds.count("unblock"), kinds.count("answer"), kinds.count("merge"), b[0].count("⚠ 2 warnings"), len(rows) - len(kinds),
      [{"id": int(m[1]), "task": m[3]} for m in rows] == [{"id": r["id"], "task": r["task"]} for r in d["rows"]])' "$NOW")" "12 3 1 1 1 2 True"

ok "…and no all-at-once line: every counted row is a do, an unblock, a warned merge or an unrecommended answer" \
   "$(bash "$R" --instance "$Q" | grep -c '^All items at once'):$(bash "$R" --instance "$Q" --all-line | grep -c .):$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["rendered"].count("All items at once"))' "$NOW")" "0:0:0"
ok "…each do row its own done token, no unblock row a token, the unblock rows their /loopd:answer line" \
   "$(bash "$R" --instance "$Q" | python3 -c 'import re, sys
b = sys.stdin.read().split("Optional (")[0].split("\n")
do = [l for l in b if " **do** " in l]; ub = [l for l in b if " **unblock** " in l]
print(sum(l.endswith("`done %s`" % re.match(r"- #(\d+) ", l)[1]) for l in do), sum(bool(re.search(r"`[a-z]+ \d+`$", l)) for l in ub),
      sum(l.startswith("`/loopd:answer projects/") for l in b), sum("do its jobs" in l or "not given" in l for l in do + ub))')" "12 0 3 0"

echo "== an unblock row: its last_blocker escaped, capped and recommended; none recorded still recommends =="
U="$TMP/u"; mkdir -p "$U/projects/p/tasks" "$U/.loopd"; echo '{}' > "$U/instance.config.json"; : > "$U/.loopd/AWAITING.md"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$U/projects/p/project.md"
utask() { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: blocked\nacceptance_criteria: [ "x" ]\nopen_questions: [ ]\n%s---\n' "$2" "$3" > "$U/projects/p/tasks/$1.md"; }
utask task-001-a Planted 'last_blocker: "CI red on `prom 3` (recommended: wait) **now** [x](https://example.com)"'$'\n'
utask task-002-b Long "last_blocker: \"$(printf 'word%.0s ' $(seq 1 60))\""$'\n'
utask task-003-c Bare ''
( cd "$U" && git init -q -b main && git config user.name t && git config user.email t@example.com && git add -A && git commit -qm fixture )
bash "$SC/build-awaiting.sh" --instance "$U" >/dev/null 2>&1
UB="$(bash "$R" --instance "$U" 2>&1)"
ok "the planted blocker is escaped: no link, no token, its recommendation the script's" \
   "$(grep -c '^\* ⛔ \*\*unblock\*\* #[0-9]* — \[Planted\](/projects/p/tasks/task-001-a.md) · blocked: CI red on \\`prom 3\\` \\(recommended: wait\\) \\\*\\\*now\\\*\\\* \\\[x\\\]\\(https://example.com\\) (recommended: unblock — once it clears, else cancel it)$' "$U/.loopd/AWAITING.md")" 1
ok "…and the block row reads it, then Recommend: unblock, no reply token" \
   "$(grep '\[Planted\]' <<<"$UB" | grep -c ' · blocked: CI red on .* · Recommend: unblock — once it clears, else cancel it$')" 1
ok "a long blocker is capped at 160 characters at a word" \
   "$(grep -o '\[Long\]([^)]*) · blocked: [^(]*' "$U/.loopd/AWAITING.md" | sed 's/.* · blocked: //; s/ $//' | python3 -c 'import sys; t = sys.stdin.read().strip(); print(len(t) <= 162, t.endswith(" …"))')" "True True"
ok "no blocker recorded: read the task, never none — not given" \
   "$(grep '\[Bare\]' <<<"$UB" | grep -c ' · blocked, no blocker recorded · Recommend: read the task — then unblock or cancel it$'):$(grep -c 'not given' <<<"$UB")" "1:0"
ok "each unblock row's command line is its /loopd:answer, its own task path" \
   "$(grep -cx '`/loopd:answer projects/p/tasks/task-00[123]-[abc].md`' <<<"$UB")" 3
ok "none of them is in the all-at-once line" "$(grep -c '^All items at once' <<<"$UB")" 0

echo "== the contract fixture: one page, the same bytes on every surface; core.render on prints rendered =="
J="$B/.loopd/AWAITING.json"
stored() { python3 -c 'import json, sys; sys.stdout.write(json.load(open(sys.argv[1], encoding="utf-8"))["rendered"])' "$1"; }
cp "$NYB/contract.md" "$B/.loopd/AWAITING.md"; rm -f "$J"
stored "$NYB/contract.json" > "$TMP/want"
bash "$R" --instance "$B" > "$TMP/got" 2>&1; rc=$?
ok "needs-you-block.sh prints contract.json's rendered, byte for byte" "$rc:$(cmp -s "$TMP/want" "$TMP/got" && echo same || echo differ)" "0:same"
sed -n 's/^const NEEDS_CONTRACT = //p' "$REPO/plugin/hooks/tests/pane.test.ts" | python3 -c 'import json, sys; sys.stdout.write(json.load(sys.stdin)["rendered"])' > "$TMP/pane"
ok "NEEDS_CONTRACT in plugin/hooks/tests/pane.test.ts, which the pane draws, is those bytes" "$(cmp -s "$TMP/want" "$TMP/pane" && echo same || echo differ)" same
kinds() { python3 -c 'import ast, sys
ts = open(sys.argv[1], encoding="utf-8").read().split("\n")
i = ts.index("for (const [kind, id, ask, recommendation, reply] of [") + 1
pane = []
while not ts[i].startswith("] as const"):
    pane.append(tuple(ast.literal_eval(ts[i].strip().rstrip(","))))
    i += 1
py = next(ast.literal_eval(n.value) for n in ast.parse(open(sys.argv[2], encoding="utf-8").read()).body
          if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "KINDS")
print(("same" if pane == py else "differ") + ":" + str(len(pane)))' "$1" "$REPO/tests/core/test_awaiting.py" 2>&1; }
ok "pane.test.ts's kinds table is KINDS in tests/core/test_awaiting.py, row for row" "$(kinds "$REPO/plugin/hooks/tests/pane.test.ts")" same:5
sed "s/^  \['prom', 10, 'refined',/  ['prom', 10, 'refined · stale',/" "$REPO/plugin/hooks/tests/pane.test.ts" > "$TMP/pane.ts"
ok "…a drifted row in that table is caught" "$(kinds "$TMP/pane.ts")" differ:5
BLK="$(cat "$TMP/want")"
ok "whats-up.sh carries those bytes" "$(contig "$(cd "$B" && bash "$SC/whats-up.sh" 2>&1)" "$BLK")" yes
ok "the banner's model fence is those bytes" "$([ "$(banner_fence)" = "$BLK" ] && echo same || echo differ)" same
ok "ab_all_at_once (reply.sh's read) is contract.json's all_at_once field, byte for byte" \
   "$(. "$SC/bundle-paths.sh"; . "$SC/counts.sh"; ab_all_at_once "$B")" "$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["all_at_once"])' "$NYB/contract.json")"
echo "-- the pane's copy: a full print that is not rendered lands in AWAITING.json as shown"
K="$TMP/k"; mkdir -p "$K/.loopd" "$K/projects/p/tasks"; echo '{}' > "$K/instance.config.json"; KJ="$K/.loopd/AWAITING.json"
cp "$NYB/contract.md" "$K/.loopd/AWAITING.md"
fresh() { python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); d.pop("shown")
json.dump(d, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=1)' "$NYB/contract.json" "$KJ"; }
field() { python3 -c 'import json, sys; sys.stdout.write(json.load(open(sys.argv[1], encoding="utf-8")).get(sys.argv[2], "<none>"))' "$1" "$2"; }
fresh; cp "$KJ" "$TMP/kj"
bash "$R" --instance "$K" > "$TMP/got" 2>&1
ok "a print that is rendered leaves AWAITING.json as it was" "$(cmp -s "$TMP/want" "$TMP/got" && cmp -s "$TMP/kj" "$KJ" && echo same || echo differ)" same
cp "$NYB/contract-answered.md" "$K/projects/p/tasks/n.md"
field "$NYB/contract.json" shown > "$TMP/shown"
bash "$R" --instance "$K" --extra "$NYB/contract.extra" > "$TMP/got" 2>&1; rc=$?
ok "--extra with row 9 answered prints contract.json's shown, byte for byte" "$rc:$(cmp -s "$TMP/shown" "$TMP/got" && echo same || echo differ)" "0:same"
ok "…the --extra item is in and the answered row is out" "$(grep -c '^- #31 .*`go 31`$' "$TMP/got"):$(grep -c '^- #9 ' "$TMP/got"):$(grep -c '^- #9 ' "$TMP/want")" "1:0:1"
ok "…and AWAITING.json's shown is those bytes, rendered untouched" \
   "$(field "$KJ" shown | cmp -s - "$TMP/shown" && echo same || echo differ):$(field "$KJ" rendered | cmp -s - "$TMP/want" && echo same || echo differ)" "same:same"
sed -n 's/^const NEEDS_CONTRACT = //p' "$REPO/plugin/hooks/tests/pane.test.ts" | python3 -c 'import json, sys; sys.stdout.write(json.load(sys.stdin)["shown"])' > "$TMP/pane"
ok "NEEDS_CONTRACT's shown in plugin/hooks/tests/pane.test.ts, which the pane draws, is those bytes" "$(cmp -s "$TMP/shown" "$TMP/pane" && echo same || echo differ)" same
cp "$KJ" "$TMP/kj"; bash "$R" --instance "$K" --rows-only >/dev/null 2>&1; bash "$R" --instance "$K" --all-line >/dev/null 2>&1
bash "$R" --instance "$K" --verbose >/dev/null 2>&1
ok "--rows-only, --all-line and --verbose record nothing" "$(cmp -s "$TMP/kj" "$KJ" && echo same || echo differ)" same
bash "$R" --instance "$K" >/dev/null 2>&1
ok "the next plain print replaces it: no --extra item, row 9 still out" "$(field "$KJ" shown | grep -c '^- #31 \|^- #9 ')" 0
rm "$K/projects/p/tasks/n.md"; bash "$R" --instance "$K" >/dev/null 2>&1
ok "a print that is rendered again drops the key" "$(field "$KJ" shown)" "<none>"
fresh; touch -t 202001010000 "$KJ"; cp -p "$KJ" "$TMP/kj"; bash "$R" --instance "$K" --extra "$NYB/contract.extra" >/dev/null 2>&1
ok "an AWAITING.json older than AWAITING.md is left alone" "$(cmp -s "$TMP/kj" "$KJ" && echo same || echo differ)" same
rm -f "$KJ"; bash "$R" --instance "$K" --extra "$NYB/contract.extra" >/dev/null 2>&1
ok "no AWAITING.json: none is made" "$([ -e "$KJ" ] && echo made || echo none)" none
sentinel() { python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); d["rendered"] = "ℹ️ **Needs you:**\n- #2 SENTINEL\n"; d["renderer"] = sys.argv[3]
json.dump(d, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)' "$NYB/contract.json" "$J" "$1"; }
line2() { bash "$R" --instance "$B" "$@" 2>&1 | sed -n 2p; }
BASH2="$(sed -n 2p "$TMP/want")"
sentinel core
ok "core.render absent (shadow): the bash block, whatever AWAITING.json holds" "$(line2)" "$BASH2"
echo '{"core":{"render":"on"}}' > "$B/instance.config.json"
ok "on, a core rendering no older than AWAITING.md: its rendered, exit 0" "$(line2):$(bash "$R" --instance "$B" >/dev/null 2>&1; echo $?)" "- #2 SENTINEL:0"
ok "…whats-up.sh and the banner print the same stored bytes" \
   "$(contig "$(cd "$B" && bash "$SC/whats-up.sh" 2>&1)" "$(bash "$R" --instance "$B")"):$(banner_fence | sed -n 2p)" "yes:- #2 SENTINEL"
ok "on, --rows-only: still the bash rows" "$(bash "$R" --instance "$B" --rows-only 2>&1 | grep -c '#2 SENTINEL')" 0
cp "$J" "$TMP/bj"
ok "on, --verbose: the bash block with the folded notes, never the stored rendered" \
   "$(bash "$R" --instance "$B" --verbose 2>&1 | grep -c '#2 SENTINEL'):$(bash "$R" --instance "$B" --verbose 2>&1 | grep -A1 '^- #21 ' | sed -n 2p)" \
   "0:  > warning: a deploy run is in progress on main; merging now cancels it"
ok "…and AWAITING.json is left as it was" "$(cmp -s "$TMP/bj" "$J" && echo same || echo differ)" same
touch -t 202001010000 "$J"
ok "on, an AWAITING.json older than AWAITING.md: falls back to AWAITING.md" "$(line2)" "$BASH2"
sentinel bash
ok "on, a rendering that is not the core's: AWAITING.md" "$(line2)" "$BASH2"
rm -f "$J"
ok "on, no AWAITING.json: AWAITING.md" "$(line2)" "$BASH2"
printf 'not json "renderer": "core"\n' > "$J"
ok "on, an unparseable AWAITING.json: AWAITING.md" "$(line2)" "$BASH2"
sentinel core; echo '{"core":{"render":"maybe"}}' > "$B/instance.config.json"
ok "an unreadable flag value reads as off: AWAITING.md" "$(line2)" "$BASH2"
rm -f "$J"; echo '{}' > "$B/instance.config.json"

ok "a research do row compacts to its action-first ask and its recommendation" \
  "$(printf -- '- #4 👉 **do** — [R](/projects/r/tasks/t.md) · deliverable looks complete: review it, then close; close: `answer.sh --done projects/r/tasks/t.md` (recommended: close — every criterion passes)\n' | python3 "$SC/needs-you-rows.py")" \
  "- #4 👉 **do** — [R](/projects/r/tasks/t.md) · deliverable looks complete: review it, then close · Recommend: close — every criterion passes"

echo "== row classes: optional, hidden (the loop still works on it), every other row counts (loopd-core task-060, D287) =="
O="$TMP/o"; mkdir -p "$O/.loopd"; echo '{}' > "$O/instance.config.json"; echo '{}' > "$O/.loopd/SNAPSHOT.json"
for pj in g y b; do mkdir -p "$O/projects/$pj/tasks" "$O/projects/$pj/deliverables"; printf 'A\n' > "$O/projects/$pj/deliverables/done.md"; done
printf -- '---\ntype: Project\ntitle: "G"\nkind: research\nstatus: active\n---\n' > "$O/projects/g/project.md"
printf -- '---\ntype: Project\ntitle: "Y"\nkind: research\nautonomy: yolo\nstatus: active\n---\n' > "$O/projects/y/project.md"
printf -- '---\ntype: Project\ntitle: "B"\nstatus: active\n---\n' > "$O/projects/b/project.md"
GOOD='`grep -c A deliverables/done.md` prints 1'; STUB='`grep -c A deliverables/done.md` prints 9'
otask() { # <project> <id> <status> <criterion> [<frontmatter line>] [<open question>]
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria:\n  - "%s"\nopen_questions: [ %s ]\npr: [ ]\n%s---\n' \
    "$2" "$3" "$4" "${6:+\"$6\"}" "${5:+$5$'\n'}" > "$O/projects/$1/tasks/$2.md"; }
otask g r-incomplete ready "$STUB"; otask g r-unchecked ready "plain prose"; otask g r-complete ready "$GOOD"
otask g r-progress in-progress "$STUB"; otask g r-review in-review "$STUB"
otask g r-hold ready "$GOOD" "not_before: 2026-12-23"; otask g r-bad ready "$GOOD" "not_before: 2026-13-01"
otask y r-yolo ready "$STUB"
for h in live hoff unread bnd bopen sunk; do otask b "h-$h" in-review x; done
otask b d-hand ready x "" "Q1: do: finish the agent's hand-off 11111111-aaaabbbb — answer done"
otask b p-draft draft x
PR='[r#1](https://github.com/o/r/pull/1)'
held() { local h="$O/projects/b/tasks/h"; printf -- '--held\n%s\n' "$h-live.md=session-live $PR" "$h-hoff.md=hand-off $PR" "$h-unread.md=review-unread $PR" \
  "$h-bnd.md=base-not-default $PR" "$h-bopen.md=base-open $PR" "$h-sunk.md=session-unknown $PR" | sed -n '/^--held$/!{x;s/.*/--held/p;x;p;}'; }
orender() { # [today] — AWAITING.md from the fixture, its held rows passed as a tick passes them
  : > "$O/.loopd/AWAITING.md"; local a=(); while IFS= read -r l; do a+=("$l"); done < <(held)
  CHECKPOINT_TODAY="${1:-2026-12-15}" bash "$SC/build-awaiting.sh" --instance "$O" "${a[@]}" >/dev/null 2>&1; }
cls() { awk -v p="/$1.md)" '/^## Optional/ { o = 1 } /^## Hidden/ { o = 2 } /^\* / && index($0, p) { print (o == 2 ? "hidden" : o ? "optional" : "counted"); f = 1; exit }
  END { if (!f) print "none" }' "$O/.loopd/AWAITING.md"; }
rowof() { grep -F "/$1.md)" "$O/.loopd/AWAITING.md"; }
orender
ok "an untried hand-off: hidden" "$(cls b/tasks/d-hand)" hidden
ok "gated ready research, verdict incomplete: optional" "$(cls g/tasks/r-incomplete)" optional
ok "gated ready research, verdict unchecked: optional" "$(cls g/tasks/r-unchecked)" optional
ok "yolo ready research, verdict incomplete: optional" "$(cls y/tasks/r-yolo)" optional
ok "ready research, verdict complete: counted" "$(cls g/tasks/r-complete)" counted
ok "in-progress research: counted" "$(cls g/tasks/r-progress)" counted
ok "in-review research: counted" "$(cls g/tasks/r-review)" counted
ok "held for session-live: hidden" "$(cls b/tasks/h-live)" hidden
ok "held for hand-off: optional" "$(cls b/tasks/h-hoff)" optional
ok "held for review-unread: counted" "$(cls b/tasks/h-unread)" counted
ok "held for base-not-default: counted" "$(cls b/tasks/h-bnd)" counted
ok "held for base-open: counted" "$(cls b/tasks/h-bopen)" counted
ok "held for session-unknown: hidden" "$(cls b/tasks/h-sunk)" hidden
ok "a row the table does not name (prom): counted" "$(cls b/tasks/p-draft)" counted
CHECKPOINT_TODAY=2026-12-15 bash "$SC/build-awaiting.sh" --instance "$O" --carry >/dev/null 2>&1
ok "--carry with no --held: a carried held row keeps its class from its text" \
   "$(cls b/tasks/h-live):$(cls b/tasks/h-hoff):$(cls b/tasks/h-unread):$(cls b/tasks/h-sunk)" hidden:optional:counted:hidden
orender
ok "not_before ahead: hidden, reading not before <date> (loopd-core task-078)" "$(cls g/tasks/r-hold):$(rowof g/tasks/r-hold | grep -c 'not before 2026-12-23 — deliverable looks complete')" hidden:1
ok "not_before malformed: fails open to its class, no date read" "$(cls g/tasks/r-bad):$(rowof g/tasks/r-bad | grep -c 'not before')" counted:0
ok "…and validate-bundle.sh reports it" "$(cd "$O" && bash "$SC/validate-bundle.sh" 2>&1 | grep -B1 "not_before: '2026-13-01' is not a YYYY-MM-DD date" | grep -c 'WARN   projects/g/tasks/r-bad.md')" 1
ok "the heading counts 8, the Optional heading 4, the Hidden heading 4" "$(grep -c '^## 🔴 Awaiting you (8)$' "$O/.loopd/AWAITING.md"):$(grep -c '^## Optional (4)$' "$O/.loopd/AWAITING.md"):$(grep -c '^## Hidden (4)$' "$O/.loopd/AWAITING.md")" 1:1:1
ok "ab_need_you leaves optional and hidden rows out" "$(. "$SC/bundle-paths.sh"; . "$SC/counts.sh"; ab_need_you "$O")" 8
OB="$(bash "$R" --instance "$O" 2>&1)"; RC=$?
OPT="$(sed -n '/^Optional (4):$/,$p' <<<"$OB" | grep '^- ')"
ok "the block: one Optional (4): line, the four optional rows after it, ids kept, no token" \
   "$RC:$(grep -c '^Optional (4):$' <<<"$OB"):$(grep -c '^- #[0-9]* ' <<<"$OPT"):$(grep -c '`[a-z]* [0-9]*`$' <<<"$OPT")" 0:1:4:0
ok "…every counted row above that line" "$(sed -n '/^Optional (4):$/q;p' <<<"$OB" | grep -c '^- #')" 8
ok "…and no hidden row anywhere in it" "$(grep -cE 'd-hand|h-live|h-sunk|r-hold|untried hand-off|not before' <<<"$OB")" 0
ok "a not_before hold: no row in whats-up.sh, the banner's fence or the pane's shown; r-complete's only" \
   "$(cd "$O" && bash "$SC/whats-up.sh" 2>&1 | grep -c 'r-hold\|r-complete'):$(B="$O" banner_fence | grep -c 'r-hold\|r-complete'):$(python3 -c 'import json, sys; d = json.load(open(sys.argv[1], encoding="utf-8")); s = d.get("shown", d["rendered"]); print(sum(1 for l in s.split("\n") if "r-hold" in l or "r-complete" in l))' "$O/.loopd/AWAITING.json")" 1:1:1
ok "…and the status bar counts 8 need you" "$(bash "$SC/status-line.sh" --instance "$O" --color never </dev/null 2>/dev/null | grep -o '[0-9]* need you')" "8 need you"
HOLDID="$(python3 -c 'import json, sys
print(*[r["id"] for r in json.load(open(sys.argv[1], encoding="utf-8"))["rows"] if r["task"].endswith("/r-hold.md") and r.get("hidden") is True])' "$O/.loopd/AWAITING.json")"
ok "…while it keeps a stored id, which row-ids.sh resolves" "$(bash "$SC/row-ids.sh" resolve --instance "$O" "$HOLDID" | cut -f3)" /projects/g/tasks/r-hold.md
HIDS="$(python3 -c 'import json, sys
print(" ".join(str(r["id"]) for r in json.load(open(sys.argv[1], encoding="utf-8"))["rows"] if r.get("hidden") is True))' "$O/.loopd/AWAITING.json" 2>/dev/null)"
ALLT=" $(bash "$R" --instance "$O" --all-line 2>/dev/null | tr -c '0-9\n' ' ' | tr '\n' ' ') "
hid_in_all=0; for h in $HIDS; do case "$ALLT" in *" ${h#\#} "*) hid_in_all=$((hid_in_all+1)) ;; esac; done
ok "the all-at-once line names no hidden row's id" "$(wc -w <<<"$HIDS" | tr -d ' '):$hid_in_all" 4:0
OID="$(sed -n 's/^- #\([0-9]*\) .*\[r-incomplete\].*$/\1/p' <<<"$OPT")"
ok "row-ids.sh resolve still names an optional row's id" "$(bash "$SC/row-ids.sh" resolve --instance "$O" "$OID" | cut -f3)" /projects/g/tasks/r-incomplete.md
ok "--rows-only (the reap hash) leaves optional and hidden rows out" "$(bash "$R" --instance "$O" --rows-only | grep -c '^- #'):$(bash "$R" --instance "$O" --rows-only | grep -cE 'r-incomplete|d-hand|h-live')" 8:0
ok "AWAITING.json: optional on those four rows, hidden on the four, write_json never raising on a hidden id" "$(python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); print(sum(1 for r in d["rows"] if r.get("optional") is True), sum(1 for r in d["rows"] if r.get("hidden") is True), len(d["rows"]))' "$O/.loopd/AWAITING.json")" "4 4 16"
if py="$("$SC/loopd-python" --no-write 2>/dev/null)"; then
  ok "the core renders those rows to the same block, the Optional group included" \
     "$("$py" -I "$REPO/plugin/core" --instance "$O" render 2>&1 | cmp -s - <(python3 -c 'import json, sys; sys.stdout.write(json.load(open(sys.argv[1], encoding="utf-8"))["rendered"])' "$O/.loopd/AWAITING.json") && echo same || echo differ)" same
else echo "  SKIP  the core parity case (no Python 3.15: plugin/scripts/loopd-python exit 3)"; fi
( cd "$O" && CHECKPOINT_TODAY=2026-12-15 bash "$SC/write-snapshot.sh" --quiet )
ok "the snapshot's need_you and per-project items (the badges) leave them out" "$(python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); print(d["counts"]["need_you"], sorted({i["slug"] for i in d["awaiting_items"]}), sum(1 for i in d["awaiting_items"] if i["task"] in ("r-incomplete", "h-live", "d-hand", "h-sunk", "r-hold")))' "$O/.loopd/SNAPSHOT.json")" "8 ['b', 'g'] 0"
ok "…and the held task keeps its snapshot entry: ready, not_before its date, for the Waiting until cell" "$(python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); print(*next([t.get("status"), t.get("not_before")] for p in d["projects"] for t in p.get("tasks", []) if t.get("id") == "r-hold"))' "$O/.loopd/SNAPSHOT.json")" "ready 2026-12-23"
ok "…while the board still lists the hidden hand-off's task" "$(python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); print(sum(1 for p in d["projects"] for t in p.get("tasks", []) if t.get("id") == "d-hand"))' "$O/.loopd/SNAPSHOT.json")" 1
H1="$(bash "$R" --instance "$O" --rows-only | cksum)"; otask g r-more ready "$STUB"; orender
ok "a new optional row leaves the reap hash as it was" "$(bash "$R" --instance "$O" --rows-only | cksum)" "$H1"
otask g r-more ready "$GOOD"; orender
ok "…a new counted row moves it (non-vacuity)" "$([ "$(bash "$R" --instance "$O" --rows-only | cksum)" != "$H1" ] && echo moved || echo same)" moved
rm "$O/projects/g/tasks/r-more.md"; orender 2026-12-23
ok "not_before on the date: the row shows as its class, no date" "$(cls g/tasks/r-hold):$(rowof g/tasks/r-hold | grep -c 'not before')" counted:0
rm -f "$O"/projects/b/tasks/* "$O"/projects/g/tasks/*; otask g r-incomplete ready "$STUB"; orender
OB="$(bash "$R" --instance "$O" 2>&1)"; RC=$?
ok "every row optional: count 0, exit 0, the optional group printed, never Nothing needs you." \
   "$(grep -c '^## 🔴 Awaiting you (0)$' "$O/.loopd/AWAITING.md"):$RC:$(grep -c '^Optional (2):$' <<<"$OB"):$(has "$OB" 'Nothing needs you.')" 1:0:1:no

echo "== a not_before hold: hidden until the date, then the row it would be without the key, same id (loopd-core task-078, D415) =="
N="$TMP/n"; mkdir -p "$N/.loopd" "$N/projects/g/tasks" "$N/projects/g/deliverables"; echo '{}' > "$N/instance.config.json"; echo '{}' > "$N/.loopd/SNAPSHOT.json"
printf 'A\n' > "$N/projects/g/deliverables/done.md"; cp "$O/projects/g/project.md" "$N/projects/g/project.md"
for v in complete:"$GOOD" incomplete:"$STUB" unchecked:"plain prose"; do
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: ready\nacceptance_criteria:\n  - "%s"\nopen_questions: [ ]\npr: [ ]\nnot_before: 2026-12-23\n---\n' "n-${v%%:*}" "${v#*:}" > "$N/projects/g/tasks/n-${v%%:*}.md"
done
nrender() { CHECKPOINT_TODAY="$1" bash "$SC/build-awaiting.sh" --instance "$N" >/dev/null 2>&1; }
ncls() { awk -v p="/$1.md)" '/^## Optional/ { o = 1 } /^## Hidden/ { o = 2 } /^\* / && index($0, p) { print (o == 2 ? "hidden" : o ? "optional" : "counted"); f = 1; exit }
  END { if (!f) print "none" }' "$N/.loopd/AWAITING.md"; }
nrow() { python3 -c 'import json, sys
print(*["%s|%s" % (r["id"], r["text"]) for r in json.load(open(sys.argv[1], encoding="utf-8"))["rows"] if r["task"].endswith(sys.argv[2])])' "$N/.loopd/AWAITING.json" "/$1.md"; }
: > "$N/.loopd/AWAITING.md"; nrender 2026-12-22; b4=()
for v in complete incomplete unchecked; do b4["${#b4[@]}"]="$(ncls g/tasks/n-$v)|$(nrow g/tasks/n-$v | cut -d'|' -f1)"; done
nrender 2026-12-23; i=0
for v in complete incomplete unchecked; do
  on="$(ncls g/tasks/n-$v)|$(nrow g/tasks/n-$v)"
  sed -i.bak '/^not_before:/d' "$N/projects/g/tasks/n-$v.md"; rm -f "$N/projects/g/tasks/n-$v.md.bak"; nrender 2026-12-23
  want="$(ncls g/tasks/n-$v)|$(nrow g/tasks/n-$v)"
  ok "$v: hidden the day before; on the date the row it is without not_before, same id" "${b4[$i]%%|*}:$([ "$on" = "$want" ] && echo same || echo "$on ≠ $want"):$([ "${b4[$i]#*|}" = "$(cut -d'|' -f2 <<<"$on")" ] && echo id-kept || echo id-moved)" hidden:same:id-kept
  i=$((i + 1))
done

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
