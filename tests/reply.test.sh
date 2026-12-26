#!/usr/bin/env bash
# reply.sh — the owner's typed Needs-you reply line, applied in one call against a bundle clone with a
# bare remote: each shorthand form, every refusal row, the two human authorities, the all-at-once line's
# recommendations, each tick-lock path, one commit, one push, one rebuild, the restore trap and the exit
# contract. Rows come from the real build-awaiting.sh; `gh`, `sleep` and the rebuild are stubbed.
# Reasoning: reply-sh-deterministic-reply-dispatcher/task-001. ok() compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "reply.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/reply-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 AWAITING_GH_READ=off MERGE_LINE_TIMEOUT_S=1
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

# The plugin copy: shims log each call, then run the real script
mkdir -p "$TMP/plugin" "$TMP/bin" "$TMP/slp"
cp -R "$REPO/plugin/scripts" "$REPO/plugin/data" "$REPO/plugin/.claude-plugin" "$REPO/plugin/VERSION" "$TMP/plugin/"
P="$TMP/plugin/scripts"
. "$REPO/plugin/scripts/bundle-paths.sh"
. "$REPO/plugin/scripts/counts.sh"
shim() { # <script> <body run before the real one>
  mv "$P/$1.sh" "$P/$1.real.sh"
  printf '#!/usr/bin/env bash\nTMP=%q\n%s\nexec bash "$(dirname "$0")/%s.real.sh" "$@"\n' "$TMP" "$2" "$1" > "$P/$1.sh"
  chmod +x "$P/$1.sh"
}
shim build-awaiting 'echo "$*" >> "$TMP/render.log"'
shim answer 'f="${!#}"; echo "answer $(cut -f2 "$f" | paste -sd, -)" >> "$TMP/calls.log"
[ ! -e "$TMP/lock-on-answer" ] || { rm -f "$TMP/lock-on-answer"; bash "$(dirname "$0")/tick-lock.sh" acquire --instance "$(cat "$TMP/inst")" >/dev/null 2>&1; }'
shim promote 'echo "promote $(for a in "$@"; do [ "${a#-}" != "$a" ] || basename "$a" .md; done | paste -sd, -)" >> "$TMP/calls.log"
[ ! -e "$TMP/lock-on-promote" ] || { rm -f "$TMP/lock-on-promote"; bash "$(dirname "$0")/tick-lock.sh" acquire --instance "$(cat "$TMP/inst")" >/dev/null 2>&1; }'
shim commit-as 'echo "commit-as $1" >> "$TMP/calls.log"
case "$(cat "$TMP/commit.mode" 2>/dev/null)" in
  fail) exit 1 ;;
  block) echo $$ > "$TMP/commit.pid"; exec /bin/sleep 600 ;;
esac'
printf '#!/usr/bin/env bash\necho x >> "%s/snap.log"\n' "$TMP" > "$P/write-snapshot.sh"
cat > "$P/tick-reap.sh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$TMP/reap.log"
case "\$(cat "$TMP/reap.mode" 2>/dev/null)" in
  blocked) echo "BLOCKED: the tick left work behind"; exit 4 ;;
esac
rm -f "\$2/$AB_LOCK"
echo "reaped: tick-1 · idle"
echo "ℹ️ **Needs you:** relayed block"
SH
cat > "$TMP/bin/gh" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$TMP/gh.log"
case "\$(cat "$TMP/gh.mode" 2>/dev/null)" in
  ok)       echo "$(printf 'a%.0s' $(seq 1 40)) OPEN true true false main main 0" ;;
  moved)    echo "$(printf 'b%.0s' $(seq 1 40)) OPEN true true false main main 0" ;;
  nomethod) echo "$(printf 'a%.0s' $(seq 1 40)) OPEN false false false main main 0" ;;
  timeout)  exec /bin/sleep 5 ;;
  *) exit 1 ;;
esac
SH
cat > "$TMP/slp/sleep" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$TMP/sleep.log"
n="\$(grep -c . "$TMP/sleep.log")"
[ "\$n" = "\$(cat "$TMP/sleep.free" 2>/dev/null)" ] || exit 0
rm -f "\$(cat "$TMP/inst")/$AB_LOCK"
[ ! -e "$TMP/map.next" ] || mv "$TMP/map.next" "\$(cat "$TMP/inst")/$AB_ROW_IDS/map"
SH
chmod +x "$P/write-snapshot.sh" "$P/tick-reap.sh" "$TMP/bin/gh" "$TMP/slp/sleep"
SH="$P/reply.sh"; FOLD="$REPO/plugin/scripts/fold-answers.sh"; LOCK="$REPO/plugin/scripts/tick-lock.sh"
HEAD40="$(printf 'a%.0s' $(seq 1 40))"

task() { # <bundle> <slug>/<id> <status> <open_questions> [body]
  mkdir -p "$1/projects/${2%/*}/tasks"
  printf -- '---\ntype: Task\ntitle: "%s"\nkind: research\nstatus: %s\nacceptance_criteria: [ "c" ]\nopen_questions: %s\nanswered_questions: [ ]\n---\n\n# Context\n\nbody\n%s' \
    "${2#*/}" "$3" "$4" "${5:-}" > "$1/projects/${2%/*}/tasks/${2#*/}.md"
}
project() { # <bundle> <slug> <decision count>
  local i
  mkdir -p "$1/projects/$2"
  { printf -- '---\ntype: Project\ntitle: "%s"\nkind: research\nstatus: active\ndecisions:\n' "$2"
    for i in $(seq 1 "$3"); do printf '  - "D%d: choice %d — alternatives: none; why: test; reversible: yes"\n' "$i" "$i"; done
    printf -- 'acknowledged_decisions: [ ]\n---\n'; } > "$1/projects/$2/project.md"
}
QBLOCK=$'\n## Question details\n\n### Q1\nRecommendation: eu-central-1, close to the users\nOptions:\n1. eu-central-1\n2. us-east-1\n\n### Q2\nRecommendation: three, one per zone\n'
GBLOCK=$'\n## Question details\n\n### Q1\nRecommendation: yes, read-only\n'
publish() { git -C "$1" add -A && git -C "$1" commit -qm "$2" && git -C "$1" push -q origin main; }
fixture() { # <name> [big] — p: D1-D3, two drafts, an answer, a grant, an unblock and an unrecommended answer row
  local b="$TMP/$1" i
  git init -q --bare "$b.git"; git init -q -b main "$b"
  git -C "$b" config user.name "Example Human"; git -C "$b" config user.email t@example.com
  printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "u7@example.com" } }\n' > "$b/instance.config.json"
  printf '/.loopd/\n' > "$b/.gitignore"
  if [ "${2:-}" = big ]; then
    project "$b" p 14; project "$b" q 14
    for i in 1 2 3 4 5 6 7; do task "$b" "p/task-10$i-draft" draft '[ ]'; done
    for i in 0 1 2 3 4 5 6 7 8 9; do task "$b" "q/task-20$i-ask" draft '[ "Q1: which region?" ]' "$QBLOCK"; done
  else
    project "$b" p 3
    task "$b" p/task-001-a draft '[ ]'; task "$b" p/task-002-b draft '[ ]'
    task "$b" p/task-003-q draft '[ "Q1: which region?", "Q2: how many replicas?" ]' "$QBLOCK"
    task "$b" p/task-004-g draft '[ "Q1: grant the deploy token to the runner?" ]' "$GBLOCK"
    task "$b" p/task-005-u blocked '[ ]'
    task "$b" p/task-006-n draft '[ "Q1: which colour?" ]'
  fi
  git -C "$b" add -A && git -C "$b" commit -qm init
  git -C "$b" remote add origin "$b.git" && git -C "$b" push -q -u origin main
  git -C "$b.git" config core.logAllRefUpdates always
  mkdir -p "$b/$AB_DIR" && : > "$b/$AB_AWAITING"
  bash "$P/build-awaiting.real.sh" --instance "$b" > "$TMP/render.out" 2>&1 || { echo "fixture: render failed" >&2; cat "$TMP/render.out" >&2; }
  rm -f "$TMP"/*.log "$TMP"/*.mode "$TMP/commit.pid" "$TMP/sleep.free" "$TMP/map.next" "$TMP/lock-on-answer" "$TMP/lock-on-promote"
  echo "$b" > "$TMP/inst"
  echo "$b"
}
tp() { case "$1" in */project) echo "projects/$1.md" ;; *) echo "projects/${1%/*}/tasks/${1#*/}.md" ;; esac; }
idof() { awk -F'\t' -v v="$2" -v p="/$(tp "$3")" -v l="${4:-}" '$2 == v && $3 == p && $4 == l { print $1 }' "$1/$AB_ROW_IDS/map"; }
addrow() { # <bundle> <id> <verb> <slug/id> <row tail> [note] — a hand-written row and its map line
  local glyph="🔀"; [ "$3" != held ] || glyph="⏸"; [ "$3" != prom ] || glyph="✅"
  printf '%s\t%s\t/%s\t\n' "$2" "$3" "$(tp "$4")" >> "$1/$AB_ROW_IDS/map"
  awk -v row="* $glyph **$3** #$2 — [T](/$(tp "$4")) · $5" -v note="${6:-}" '
    { print } /^##[[:space:]].*Awaiting you/ { print row; if (note != "") print note }' "$1/$AB_AWAITING" > "$TMP/aw" && mv "$TMP/aw" "$1/$AB_AWAITING"
}
run() { # <bundle> <reply> — sets OUT and RC
  printf '%s\n' "$2" > "$TMP/reply.txt"
  OUT="$(cd "$1" && PATH="${XPATH:-$TMP/bin}:$PATH" bash "$SH" --text-file "$TMP/reply.txt" 2>&1)"; RC=$?
}
st() { awk '/^status:/{print $2; exit}' "$1/$(tp "$2")"; }
dec() { bash "$FOLD" --list "$1/projects/${2:-p}/project.md" decisions; }
answered() { bash "$FOLD" --list "$1/$(tp "$2")" answered_questions | sed 's/^[0-9TZ:-]* by [^·]*· //'; }
commits() { git -C "$1" rev-list --count HEAD; }
pushes() { git -C "$1.git" reflog show main 2>/dev/null | wc -l | tr -d ' '; }
clean() { git -C "$1" status --porcelain | wc -l | tr -d ' '; }
count() { cat "$TMP/$1" 2>/dev/null | grep -c . || true; }
row() { printf '%s\n' "$OUT" | awk -F'\t' -v i="$1" '$1 == i { print $2 " | " $3 }'; }

echo "== SHORTHAND: every form parses; nothing here writes =="
B="$(fixture forms)"; c0="$(commits "$B")"
a="$(idof "$B" prom p/task-001-a)"; b="$(idof "$B" prom p/task-002-b)"; u="$(idof "$B" unblock p/task-005-u)"
q="$(idof "$B" answer p/task-003-q)"; g="$(idof "$B" grant p/task-004-g Q1)"; d1="$(idof "$B" review p/project D1)"
ok "the fixture renders every verb" "$([ -n "$a" ] && [ -n "$b" ] && [ -n "$u" ] && [ -n "$q" ] && [ -n "$g" ] && [ -n "$d1" ] && echo yes || cat "$B/$AB_ROW_IDS/map")" yes
WRONG="refused: #$a is a prom row; ok acts only on review rows"
run "$B" "ok $a";            ok "ok N"                                   "$RC|$(row "$a")" "1|ok | $WRONG"
run "$B" "appr $a";          ok "appr is ok"                             "$RC|$(row "$a")" "1|ok | $WRONG"
run "$B" "OK $a $b";         ok "a list by spaces, any case"             "$(grep -c 'ok acts only' <<<"$OUT")" 2
run "$B" "ok $a,$b";         ok "a list by commas"                       "$(grep -c 'ok acts only' <<<"$OUT")" 2
run "$B" "ok $a+$b";         ok "a list by plus"                         "$(grep -c 'ok acts only' <<<"$OUT")" 2
run "$B" "ok $a n $b";       ok "a list by n"                            "$(grep -c 'ok acts only' <<<"$OUT")" 2
run "$B" "ok $a $b skip $b"; ok "skip N drops one"                       "$(grep -c 'ok acts only' <<<"$OUT")|$(row "$b")" "1|"
run "$B" "ok $a $b not $a";  ok "not N drops one"                        "$(grep -c 'ok acts only' <<<"$OUT")|$(row "$a")" "1|"
lo=$((a < b ? a : b)); hi=$((a < b ? b : a))
run "$B" "prom $lo-$hi skip $lo-$hi"; ok "a range skipped whole prints nothing, writes nothing" "$RC|$OUT|$(st "$B" p/task-001-a)" "0||draft"
run "$B" "prm 9001";         ok "prm is prom; a stale id is one row"     "$RC|$(row 9001)" "1|prom | refused: stale 9001"
run "$B" "prom 9001-9005";   ok "a range with no live id is one row"     "$RC|$(row 9001-9005)" "1|prom | refused: no live row in 9001-9005"
run "$B" "mrg $a-$b";        ok "a range with no row of its verb"        "$RC|$(row "$a-$b")" "1|mrg | refused: no merge row in $a-$b"
run "$B" "prom 9001; mrg 9002"; ok "; separates verb groups"             "$(row 9001)|$(row 9002)" "prom | refused: stale 9001|mrg | refused: stale 9002"
run "$B" "prom all";         ok "prom all never expands"                 "$RC|$(row all)" "1|prom | refused: all never expands to prom rows; type their ids"
run "$B" "mrg all";          ok "mrg all never expands"                  "$RC|$(row all)" "1|mrg | refused: all never expands to merge rows; type their ids"
run "$B" "prom $d1";         ok "a single id of another verb names it"   "$RC|$(row "$d1")" "1|prom | refused: #$d1 is a review row; prom acts only on prom rows"
run "$B" "q $u";             ok "q is ans; an unblock row names the skill" "$RC|$(row "$u")" "1|ans | refused: an unblock row takes a decision in words; use /$PLUGIN_NAME:answer"
CN="refused: reply.sh writes no cancel; cancel or delete it by hand in its task document"
run "$B" "cncl $a";          ok "cncl is refused, the manual route named" "$RC|$(row "$a")" "1|cncl | $CN"
run "$B" "del $a $b";        ok "del too, one row per item"              "$RC|$(grep -c "$CN" <<<"$OUT")" "1|2"
ok "none of it wrote: no commit, a clean tree, no call" "$(( $(commits "$B") - c0 ))|$(clean "$B")|$(count calls.log)" "0|0|0"

echo "== EXIT 3: what reply.sh does not own goes back on one fallback: line, nothing written =="
for r in "cls 3" "disp" "dr" "go" "nvm" "3" "1 n 2" "prom em" "ok them" "rec?" "?" "st" "ans $q use eu-west-1" "all" "ok"; do
  run "$B" "$r"; ok "not owned: $r" "$RC|$OUT" "3|fallback: $r"
done
run "$B" "ans $q";           ok "a bare ans N opens the questions: handed back" "$RC|$OUT" "3|fallback: ans $q"
run "$B" "ans $g";           ok "…a grant row's too"                     "$RC|$OUT" "3|fallback: ans $g"
ok "…and no recommendation was taken"          "$(answered "$B" p/task-003-q | grep -c .)|$(count calls.log)" "0|0"
run "$B" "prom $a; cls 4; ans $q"
ok "owned groups apply, the rest is handed back: exit 3" "$RC|$(row "$a")|$(tail -n1 <<<"$OUT")" "3|prom | ok|fallback: cls 4; ans $q"
ok "…the promotion is committed and pushed"    "$(st "$B" p/task-001-a)|$(( $(commits "$B") - c0 ))|$(clean "$B")" "ready|1|0"

echo "== EXIT 2: usage; row-ids.sh exit 2 refuses the batch in one line =="
ok "no --text-file: exit 2"                    "$(cd "$B" && bash "$SH" >/dev/null 2>&1; echo $?)" 2
ok "an unreadable file: exit 2"                "$(cd "$B" && bash "$SH" --text-file "$TMP/none.txt" >/dev/null 2>&1; echo $?)" 2
ok "outside a bundle: exit 2"                  "$(cd "$TMP" && bash "$SH" --text-file "$TMP/reply.txt" >/dev/null 2>&1; echo $?)" 2
c0="$(commits "$B")"; mv "$B/$AB_ROW_IDS/map" "$TMP/map.keep"
run "$B" "prom $b; ok $d1"
ok "no row-id map: one line, exit 1"           "$RC|$(grep -c . <<<"$OUT")|$(grep -c '^refused: the ids cannot be resolved (row-ids: no row-id map yet' <<<"$OUT")" "1|1|1"
ok "…nothing written"                          "$(( $(commits "$B") - c0 ))|$(clean "$B")|$(st "$B" p/task-002-b)" "0|0|draft"
mv "$TMP/map.keep" "$B/$AB_ROW_IDS/map"

echo "== THE ALL-AT-ONCE LINE: recommendations, one commit, one push, one rebuild =="
B="$(fixture all)"; ALL="$(ab_all_at_once "$B")"
q="$(idof "$B" answer p/task-003-q)"; g="$(idof "$B" grant p/task-004-g Q1)"; n="$(idof "$B" answer p/task-006-n)"; u="$(idof "$B" unblock p/task-005-u)"
ok "the printed line names ok, ans and prom rows" "$(grep -c 'ok ' <<<"$ALL")|$(grep -c 'ans ' <<<"$ALL")|$(grep -c 'prom ' <<<"$ALL")" "1|1|1"
ok "…and neither the unblock nor the unrecommended row" "$(tr -c '0-9\n' ' ' <<<"$ALL" | tr ' ' '\n' | grep -cxE "$u|$n")" 0
c0="$(commits "$B")"; p0="$(pushes "$B")"
run "$B" "  $ALL  "
ok "byte-equal after trimming: exit 0, no refusal" "$RC|$(grep -c refused <<<"$OUT")" "0|0"
ok "the path taken is named"                   "$(sed -n 1p <<<"$OUT")" "lock: none"
ok "every decision is acknowledged"            "$(dec "$B" | grep -c ' --- ok$')" 3
ok "Q1 takes its Recommendation text, byte for byte" "$(answered "$B" p/task-003-q | sed -n 1p)" "Q1: which region? --- eu-central-1, close to the users"
ok "Q2, with no Options, takes the text and never a literal 1" "$(answered "$B" p/task-003-q | sed -n 2p)" "Q2: how many replicas? --- three, one per zone"
ok "the grant row's Q is answered the same way" "$(answered "$B" p/task-004-g)" "Q1: grant the deploy token to the runner? --- yes, read-only"
ok "the typed prom rows are ready"             "$(st "$B" p/task-001-a) $(st "$B" p/task-002-b)" "ready ready"
ok "rows the line does not name are untouched" "$(st "$B" p/task-005-u)|$(answered "$B" p/task-006-n | grep -c .)" "blocked|0"
ok "exactly one commit, as the human"          "$(( $(commits "$B") - c0 ))|$(git -C "$B" log -1 --format='%an <%ae>')" "1|Example Human <u7@example.com>"
ok "…exactly one push, and the remote has it"  "$(( $(pushes "$B") - p0 ))|$(git -C "$B.git" rev-parse main)" "1|$(git -C "$B" rev-parse HEAD)"
ok "…one AWAITING rebuild and one snapshot"    "$(count render.log)|$(count snap.log)" "1|1"
ok "…the rebuild takes answered and promoted docs as touched" "$(grep -o -- '--touched [^ ]*' "$TMP/render.log" | wc -l | tr -d ' ')" 5
ok "…the tick marker touched once, by reply"   "$(awk '{ print $3 }' "$B/.loopd/.tick-cost/.tick-wanted" 2>/dev/null)" reply
ok "the exact calls: answers, decisions, then every promotion last" "$(paste -sd'|' "$TMP/calls.log")" "answer Q1,Q1,Q2|answer D1,D2,D3|promote task-001-a,task-002-b|commit-as human"
ok "the tree is clean"                         "$(clean "$B")" 0

echo "== a doc that changed since the page: each Q refused in one row, the rest apply =="
B="$(fixture drift)"; ALL="$(ab_all_at_once "$B")"; q="$(idof "$B" answer p/task-003-q)"; g="$(idof "$B" grant p/task-004-g Q1)"
python3 - "$B/projects/p/tasks/task-003-q.md" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace('"Q2: how many replicas?" ]', '"Q2: how many replicas?", "an entry with no number" ]').replace("Recommendation: three, one per zone\n", "")
open(p, "w").write(s)
PY
printf 'x\n' >> "$B/projects/p/tasks/task-004-g.md"
git -C "$B" add projects/p/tasks/task-003-q.md && git -C "$B" commit -qm drift && git -C "$B" push -q origin main
run "$B" "$ALL"
ok "exit 1"                                    "$RC" 1
ok "a Q with no recommendation: one row"       "$(row "$q Q2")" "ans | refused: Q2 has no recommendation; use /$PLUGIN_NAME:answer"
ok "an unnumbered entry: one row"              "$(grep -c "^$q	ans	refused: an unnumbered entry takes its answer in words" <<<"$OUT")" 1
ok "…Q1 on that row is still answered"         "$(row "$q" | sed -n 1p)|$(answered "$B" p/task-003-q)" "ans | ok (1 answered)|Q1: which region? --- eu-central-1, close to the users"
ok "a dirty document is refused, never restored over" "$(row "$g")|$(tail -n1 "$B/projects/p/tasks/task-004-g.md")" "ans | refused: projects/p/tasks/task-004-g.md has uncommitted changes; commit or discard them first|x"

echo "== AUTHORITIES: a range acts on its own verb only; mrg prints a command and merges nothing =="
B="$(fixture auth)"; c0="$(commits "$B")"
run "$B" "ok all"
ok "ok all acknowledges every review row"      "$RC|$(dec "$B" | grep -c ' --- ok$')|$(row all)" "0|3|ok | ok (3 rows)"
ok "…and promotes nothing: prom is never inferred" "$(st "$B" p/task-001-a) $(st "$B" p/task-002-b)|$(grep -c promote "$TMP/calls.log")" "draft draft|0"
run "$B" "prom 1-999"
ok "prom 1-999: exit 0, only the prom rows moved" "$RC|$(st "$B" p/task-001-a) $(st "$B" p/task-002-b) $(st "$B" p/task-005-u)|$(answered "$B" p/task-003-q | grep -c .)" "0|ready ready blocked|0"
ok "…one summary row for the range"            "$(row 1-999)" "prom | ok (2 rows)"
ok "…each reply its own single commit"         "$(( $(commits "$B") - c0 ))" 2
B="$(fixture mrg)"; c0="$(commits "$B")"
addrow "$B" 90 merge p/task-001-a "[r#1](https://github.com/example-user-007/r/pull/1) · head $HEAD40 · verified"
addrow "$B" 91 merge p/task-002-b "[r#2](https://github.com/example-user-007/r/pull/2) · head $HEAD40 · verified" "  > warning: a deploy run is in progress on main; merging now cancels it"
addrow "$B" 92 held p/task-003-q "[r#3](https://github.com/example-user-007/r/pull/3) merge held: role session live"
addrow "$B" 93 merge p/task-004-g "[r#4](https://github.com/example-user-007/r/pull/4) · head $HEAD40 · verified"
echo ok > "$TMP/gh.mode"; run "$B" "mrg 90 91 92"
ok "mrg: exit 1 for the withheld and the held row" "$RC" 1
ok "a merge row relays merge-line.sh's command" "$(row 90)" "mrg | ok: \`gh pr merge 1 --repo example-user-007/r --squash --match-head-commit $HEAD40\`"
ok "a row carrying a warning gets no command"  "$(row 91)" "mrg | refused: the row withholds its merge command (a warning, a wait or a grant deferral)"
ok "a held row is refused in one line"         "$(row 92)" "mrg | refused: the merge is held; it returns as a merge row once the hold clears"
echo moved > "$TMP/gh.mode"; run "$B" "mrg 90"
ok "merge-line.sh exit 1 (head moved): refused, exit 1" "$RC|$(row 90)" "1|mrg | refused: head moved — reviewed aaaaaaa, now bbbbbbb; no merge command until a tick reviews it"
echo nomethod > "$TMP/gh.mode"; run "$B" "mrg 90"
ok "merge-line.sh exit 2 (no merge method): refused, exit 1" "$RC|$(row 90)" "1|mrg | refused: no merge method — the repository allows none of squash, merge, rebase; no merge command"
echo timeout > "$TMP/gh.mode"; rm -f "$TMP/gh.log"; run "$B" "mrg 90 93"
ok "merge-line.sh exit 4 (timed out): refused, exit 1" "$RC|$(row 90)" "1|mrg | refused: head unknown — the gh read timed out after 1 s; no merge command"
ok "…and no further read runs after it"        "$(row 93)|$(count gh.log)" "mrg | refused: an earlier gh read timed out; no merge command|1"
ok "no gh call ever merged, nothing was written" "$(cat "$TMP"/gh.log* 2>/dev/null | grep -c 'pr merge')|$(( $(commits "$B") - c0 ))|$(clean "$B")" "0|0|0"

echo "== ans AND prom ON ONE TASK: the answer lands, that promotion is refused, promotions are written last =="
B="$(fixture same)"; q="$(idof "$B" answer p/task-003-q)"; a="$(idof "$B" prom p/task-001-a)"
addrow "$B" 95 prom p/task-003-q "refined"
ALL="$(ab_all_at_once "$B"); prom 95"
sed "s/^\(All items at once, with the recommendations: \`\).*/\1$ALL\`/" "$B/$AB_AWAITING" > "$TMP/aw" && mv "$TMP/aw" "$B/$AB_AWAITING"
ok "the page prints that line"                 "$(ab_all_at_once "$B")" "$ALL"
run "$B" "$ALL"
ok "exit 1: one refused row"                   "$RC|$(grep -c refused <<<"$OUT")" "1|1"
ok "the promotion of the answered task is refused" "$(row 95)" "prom | refused: this reply answers a question on it, and an answer folds only at the next tick; promote it after that"
ok "…its answers are written, its status stays draft" "$(answered "$B" p/task-003-q | grep -c .)|$(st "$B" p/task-003-q)" "2|draft"
ok "the other promotions ran"                  "$(row "$a")$(st "$B" p/task-001-a)" "prom | okready"
ok "write order: answers first, every promotion last" "$(cut -d' ' -f1 "$TMP/calls.log" | paste -sd' ' -)" "answer answer promote commit-as"

echo "== TICK LOCK: only D<n> ok rows read it; a live tick queues them; the path taken is named =="
lockfix() { B="$(fixture "$1")"; d1="$(idof "$B" review p/project D1)"; a="$(idof "$B" prom p/task-001-a)"; c0="$(commits "$B")"; }
closed() { # a committed close whose reaper has not run
  local id=tick-20261113T214257Z-69e4
  printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$id" > "$B/$AB_LEDGER"
  git -C "$B" add -f -- "$AB_LEDGER" && git -C "$B" commit -qm ledger && git -C "$B" push -q origin main
  bash "$LOCK" acquire --instance "$B" --claimant "$id" >/dev/null 2>&1
  printf 'session: 00000000-0000-4000-8000-000000000000\n' >> "$B/$AB_LOCK"; c0="$(commits "$B")"
}
lstat() { bash "$LOCK" status --instance "$B" >/dev/null 2>&1; echo $?; }
odd() { case "$1" in 0|1|5) echo no ;; *) echo yes ;; esac; }
XPATH="$TMP/slp:$TMP/bin"
lockfix lk-closed; closed
ok "fixture: the lock reads closed, reaper pending" "$(lstat)" 5
run "$B" "ok $d1; prom $a"
ok "closed: reaped, then applied: exit 0"      "$RC|$(dec "$B" | grep -c ' --- ok$')|$(st "$B" p/task-001-a)|$(( $(commits "$B") - c0 ))" "0|1|ready|1"
ok "…tick-reap.sh ran once, never --quiet"     "$(count reap.log)|$(grep -c -- '--quiet' "$TMP/reap.log")" "1|0"
ok "…its output relayed unchanged above the table" "$(sed -n 1,3p <<<"$OUT" | paste -sd'|' -)" "reaped: tick-1 · idle|ℹ️ **Needs you:** relayed block|lock: reaped"
lockfix lk-blocked; closed; echo blocked > "$TMP/reap.mode"
run "$B" "ok $d1; prom $a"
ok "a reap that fails: the ok rows refused in one line naming it" "$RC|$(row "$d1")" "1|ok | refused: the closed tick's lock was not released (tick-reap.sh exit 4); retry the ok rows once it is"
ok "…prom still applies; the decision is untouched" "$(st "$B" p/task-001-a)|$(dec "$B" | grep -c ' --- ok$')|$(grep -c '^lock: reap failed (tick-reap.sh exit 4)$' <<<"$OUT")" "ready|0|1"
PM() { echo "$B/projects/p/project.md"; }
ticklock() { bash "$LOCK" acquire --instance "$B" --claimant tick-T >/dev/null 2>&1; bash "$LOCK" acquire --instance "$B" --as tick --agent project-manager --claimant tick-T >/dev/null 2>&1; }
consume() { ( cd "$B" && bash "$P/web-queue.sh" consume --claimant "${1:-tick-T}" --instance "$B" 2>&1 ); }
render() { bash "$P/build-awaiting.real.sh" --instance "$B" >/dev/null 2>&1; }
ids_of() { tr ';' '\n' <<<"$1" | awk -v v="$2" '$1 == v { for (i = 2; i <= NF; i++) { n = split($i, r, "-"); if (n == 2) for (j = r[1]; j <= r[2]; j++) print j; else print $i } }'; }
lockfix lk-live; ALL="$(ab_all_at_once "$B")"; ticklock; h0="$(cksum < "$(PM)")"
ok "fixture: the lock reads live"              "$(lstat)" 1
run "$B" "$ALL"
ok "live: the ok rows queue at once, no 45 s wait, exit 0" "$RC|$(count sleep.log)|$(sed -n 1p <<<"$OUT")" "0|0|lock: live, queued"
ok "…printed queued, never refused"            "$(grep -c refused <<<"$OUT")|$(grep -c '	ok	queued (3 rows)$' <<<"$OUT")" "0|1"
ok "…project.md byte-identical during the live tick" "$(cksum < "$(PM)")" "$h0"
ok "…prom and Q answers apply during the live tick, in one commit" "$(st "$B" p/task-001-a)|$(answered "$B" p/task-003-q | grep -c .)|$(( $(commits "$B") - c0 ))|$(dec "$B" | grep -c ' --- ok$')" "ready|2|1|0"
ok "…three ok entries wait in the queue"       "$(bash "$P/web-queue.sh" pending --instance "$B")" 3
render; A2="$(ab_all_at_once "$B")"
ok "a queued row reads ok queued and leaves the all-at-once line" "$(grep -c '(recommended: ok) · ok queued: the next tick applies it' "$B/$AB_AWAITING")|$(ids_of "$A2" ok | grep -c .)|$(ids_of "$ALL" ok | grep -c .)" "3|0|3"
out="$(consume)"
ok "the tick's consume, under its own lock, saves each ok" "$(grep -c ' saved$' <<<"$out")|$(dec "$B" | grep -c ' --- ok$')" "3|3"
bash "$FOLD" --instance "$B" --keys decisions acknowledged_decisions "$(PM)" >/dev/null 2>&1
ok "…the next fold moves each, stamped by the owner who typed it" "$(bash "$FOLD" --list "$(PM)" acknowledged_decisions | grep -c ' by example-user-007 · D[1-3]: .* --- ok$')" 3
bash "$LOCK" release --instance "$B" >/dev/null 2>&1; render
ok "…and the rebuilt AWAITING.md has no review row" "$(grep -c '\*\*review\*\*' "$B/$AB_AWAITING")" 0
lockfix lk-dirty; ticklock; printf '# left by the tick\n' >> "$(PM)"; h0="$(cksum < "$(PM)")"
run "$B" "ok $d1"
ok "a project.md the live tick left dirty: queued from HEAD, not refused" "$RC|$(row "$d1")|$(cksum < "$(PM)")" "0|ok | queued|$h0"
lockfix lk-claim; ticklock; run "$B" "ok $d1"; out="$(consume tick-other)"
ok "a consume under another claimant's lock: refused, D1 untouched" "$(cut -d' ' -f2 <<<"$out")|$(dec "$B" | grep -c ' --- ok$')" "refused|0"
render
ok "…the row re-renders with that verdict"     "$(grep -c '^\* 👀 \*\*review\*\* .* D1: .* · queued ok refused: reply ok again$' "$B/$AB_AWAITING")" 1
for kind in answered removed renumbered reworded; do
  lockfix "mm-$kind"; ticklock; run "$B" "ok $d1"
  case "$kind" in
    answered) e='s/^\(  - "D1: .*\)"$/\1 --- ok"/' ;;
    removed) e='/"D1: /d' ;;
    renumbered) e='s/"D1: choice 1/"D9: choice 1/; s/"D2: choice 2/"D1: choice 2/' ;;
    reworded) e='s/"D1: choice 1/"D1: choice one/' ;;
  esac
  sed -i.bak "$e" "$(PM)" && rm -f "$(PM).bak" && git -C "$B" commit -qam "$kind"; h0="$(cksum < "$(PM)")"
  out="$(consume)"
  ok "D1 $kind after the queue: mismatch, nothing written over it" "$RC|$(cut -d' ' -f2 <<<"$out")|$(cksum < "$(PM)")" "0|mismatch|$h0"
done
render
ok "…a mismatch re-renders its row with that verdict" "$(grep -c ' · queued ok mismatch: reply ok again$' "$B/$AB_AWAITING")" 1
lockfix lk-expired; ticklock; run "$B" "ok $d1"
sed -i.bak 's/"ts": "[^"]*"/"ts": "2020-01-01T00:00:00Z"/' "$B/$AB_QUEUE" && rm -f "$B/$AB_QUEUE.bak"; out="$(consume)"; render
ok "an expired queued ok keeps its row, marked expired" "$(cut -d' ' -f2 <<<"$out")|$(grep -c ' D1: .* · queued ok expired: reply ok again$' "$B/$AB_AWAITING")" "expired|1"
run "$B" "ok $d1"; qid="$(sed -n 's/.*"id": "\(ok-[0-9a-f]*\)".*/\1/p' "$B/$AB_QUEUE" | tail -n1)"
printf '{"id": "%s", "verdict": "claimed", "at": "2026-12-14T00:00:00Z"}\n' "$qid" >> "$B/$AB_QUEUE_LEDGER"; out="$(consume)"; render
ok "…an interrupted one too"                   "$(cut -d' ' -f2 <<<"$out")|$(grep -c ' D1: .* · queued ok interrupted: reply ok again$' "$B/$AB_AWAITING")" "interrupted|1"
lockfix lk-stale; mkdir -p "$B/$AB_DIR"; : > "$B/$AB_LOCK"
ok "fixture: the lock reads neither free, live nor closed" "$(odd "$(lstat)")" yes
run "$B" "ok $d1; prom $a"
ok "stale or unreadable: the ok rows refused in one line naming the state" "$RC|$(grep -c "^$d1	ok	refused: the tick lock is stale or unreadable (" <<<"$OUT")|$(count sleep.log)" "1|1|0"
ok "…prom applies"                             "$(st "$B" p/task-001-a)|$(dec "$B" | grep -c ' --- ok$')" "ready|0"
lockfix lk-nowait; bash "$LOCK" acquire --instance "$B" >/dev/null 2>&1
run "$B" "prom $a"
ok "a batch with no ok row never waits or reads the lock" "$RC|$(count sleep.log)|$(grep -c '^lock:' <<<"$OUT")|$(st "$B" p/task-001-a)" "0|0|0|ready"
lockfix lk-recheck; : > "$TMP/lock-on-promote"
run "$B" "ok $d1; prom $a"
ok "a lock taken before the commit: only the ok rows are queued" "$RC|$(row "$d1")|$(sed -n 1p <<<"$OUT")" "0|ok | queued|lock: none, taken before the commit"
ok "…only the D<n> path is restored; prom is committed" "$(dec "$B" | grep -c ' --- ok$')|$(st "$B" p/task-001-a)|$(git -C "$B" show --format= --name-only HEAD)|$(clean "$B")" "0|ready|projects/p/tasks/task-001-a.md|0"
lockfix lk-write; ALL="$(ab_all_at_once "$B")"; : > "$TMP/lock-on-answer"
run "$B" "$ALL"
ok "a lock taken before the decision write: the ok rows queued" "$RC|$(grep -c refused <<<"$OUT")|$(bash "$P/web-queue.sh" pending --instance "$B")" "0|0|3"
ok "…Q answers and promotions apply and never wait" "$(answered "$B" p/task-003-q | grep -c .)|$(st "$B" p/task-001-a)|$(dec "$B" | grep -c ' --- ok$')|$(count sleep.log)|$(clean "$B")" "2|ready|0|0|0"
unset XPATH

echo "== RESTORE: a failed commit, a failed push, a kill mid-batch =="
B="$(fixture cfail)"; ALL="$(ab_all_at_once "$B")"; c0="$(commits "$B")"; echo fail > "$TMP/commit.mode"
run "$B" "$ALL"
ok "a failed commit: exit 1, every row refused" "$RC|$(grep -c 'the commit failed, so nothing was recorded' <<<"$OUT")|$(awk -F'\t' '$3 ~ /^ok/' <<<"$OUT" | grep -c .)" "1|5|0"
ok "…every written path restored"              "$(clean "$B")|$(( $(commits "$B") - c0 ))|$(grep -l '^status: ready' "$B"/projects/p/tasks/*.md | wc -l | tr -d ' ')" "0|0|0"
B="$(fixture pfail)"; a="$(idof "$B" prom p/task-001-a)"; c0="$(commits "$B")"; rm -rf "$B.git"
run "$B" "prom $a"
ok "a failed push: exit 4, push: failed is the last line" "$RC|$(tail -n1 <<<"$OUT")" "4|push: failed"
ok "…the line above it says why"               "$(tail -n2 <<<"$OUT" | sed -n 1p | grep -c '^committed locally; ')" 1
ok "…the commit stands, the row reads ok"      "$(( $(commits "$B") - c0 ))|$(row "$a")|$(clean "$B")" "1|prom | ok|0"
B="$(fixture kill)"; ALL="$(ab_all_at_once "$B")"; c0="$(commits "$B")"; echo block > "$TMP/commit.mode"
printf '%s\n' "$ALL" > "$TMP/kill.txt"
( cd "$B" && PATH="$TMP/bin:$PATH" exec bash "$SH" --text-file "$TMP/kill.txt" ) > "$TMP/kill.out" 2>&1 &
pid=$!
( sleep 120; kill -TERM "$pid" 2>/dev/null ) >/dev/null 2>&1 &
wd=$!
for _ in $(seq 1 600); do [ -s "$TMP/commit.pid" ] && break; /bin/sleep 0.1; done
[ -s "$TMP/commit.pid" ] || { echo "kill fixture: reply.sh never reached its commit:" >&2; cat "$TMP/kill.out" >&2; }
ok "mid-batch the tree holds uncommitted writes" "$([ "$(clean "$B")" -gt 0 ] && grep -q '^status: ready' "$B/projects/p/tasks/task-001-a.md" && echo yes || echo no)" yes
kill -TERM "$pid" "$(cat "$TMP/commit.pid" 2>/dev/null)" 2>/dev/null; wait "$pid"; RC=$?; kill "$wd" 2>/dev/null
ok "killed mid-batch: exit 143"                "$RC" 143
ok "…no uncommitted change, no status: ready, no commit" "$(clean "$B")|$(grep -l '^status: ready' "$B"/projects/p/tasks/*.md | wc -l | tr -d ' ')|$(( $(commits "$B") - c0 ))" "0|0|0"

echo "== --extra: a session item needs-you-block.sh numbered takes its reply like a queue row =="
B="$(fixture extra)"; unset XPATH
sed -i.bak 's/^acknowledged_decisions:/  - "D4: choice 4 — alternatives: none; why: test; reversible: yes"\
acknowledged_decisions:/' "$B/projects/p/project.md" && rm -f "$B/projects/p/project.md.bak"
publish "$B" "D4 after the render"; c0="$(commits "$B")"
printf 'review | projects/p/project.md D4 | keep the queue in one file | ok — one writer is simpler\ndo | - | stop the idle agent | yes — it idled two hours\n' > "$TMP/items.txt"
BLK="$(bash "$P/needs-you-block.sh" --instance "$B" --extra "$TMP/items.txt")"
x="$(sed -n 's/^- #\([0-9]*\) 👀 \*\*review\*\* — .* · D4: keep the queue in one file · Recommend: ok — one writer is simpler `ok \1`$/\1/p' <<<"$BLK")"
y="$(sed -n 's/^- #\([0-9]*\) 👉 \*\*do\*\* — stop the idle agent .*`go \1`$/\1/p' <<<"$BLK")"
ok "the block numbers both items, after the queue rows" "$([ -n "$x" ] && [ -n "$y" ] && echo ids):$(grep -c '^- #' <<<"$BLK"):$(grep -c 'Also' <<<"$BLK")" "ids:11:0"
run "$B" "ok $x; go $y"
ok "ok on the review item applies, go is handed back: exit 3" "$RC|$(row "$x")|$(tail -n1 <<<"$OUT")" "3|ok | ok|fallback: go $y"
ok "…D4 is acknowledged ok in one commit" "$(dec "$B" | grep -c '^D4: .* --- ok$')|$(( $(commits "$B") - c0 ))|$(clean "$B")" "1|1|0"

echo "== GATE-FILE REVIEW ROW: ok signs the PR's mark, never the lock gate; the row is gone at the same VERSION =="
B="$(fixture gate)"; GV="$(head -n1 "$TMP/plugin/VERSION")"; mkdir -p "$B/$AB_GATE_MERGES"
for n in 825 826; do printf 'https://github.com/example-user-007/loopd/pull/%s\t%s\t%s\tspend\n' "$n" "$HEAD40" "$GV" > "$B/$AB_GATE_MERGES/example-user-007_loopd_$n"; done
render; g="$(awk -F'\t' '$2 == "review" && $3 ~ /pull\/825$/ { print $1 }' "$B/$AB_ROW_IDS/map")"; h="$(awk -F'\t' '$2 == "review" && $3 ~ /pull\/826$/ { print $1 }' "$B/$AB_ROW_IDS/map")"
awk -F'\t' -v OFS='\t' -v g="$g" '$1 == g { $1 = 686 } { print }' "$B/$AB_ROW_IDS/map" > "$TMP/map" && mv "$TMP/map" "$B/$AB_ROW_IDS/map"
sed "s/ #$g — / #686 — /" "$B/$AB_AWAITING" > "$TMP/aw" && mv "$TMP/aw" "$B/$AB_AWAITING"
ok "fixture: two gate-file review rows, one replayed as #686" "$(grep -c 'pull/82[56]' "$B/$AB_AWAITING")|$(grep -c ' #686 — ' "$B/$AB_AWAITING")" "2|1"
run "$B" "ok all"
ok "ok all signs no gate-file row: one skipped line" "$(grep -c '	ok	skipped: 2 gate-file review rows; each signs off by its own id$' <<<"$OUT")|$(cut -f5 "$B/$AB_GATE_MERGES/example-user-007_loopd_825" | grep -c .)" "1|0"
run "$B" "ok 1-999"
ok "…nor does a range"                         "$(grep -c 'skipped: 2 gate-file' <<<"$OUT")|$(cat "$B/$AB_GATE_MERGES"/* | cut -f5 | grep -c .)" "1|0"
XPATH="$TMP/slp:$TMP/bin"; bash "$LOCK" acquire --instance "$B" >/dev/null 2>&1; c0="$(commits "$B")"
run "$B" "ok 686"
ok "ok 686 during a live tick: signed, no lock read, no wait" "$RC|$(row 686)|$(grep -c '^lock:' <<<"$OUT")|$(count sleep.log)|$(grep -c 'no document' <<<"$OUT")" "0|ok | ok|0|0|0"
ok "…the mark keeps its class and carries the owner's login, nothing committed" "$(cut -f4 "$B/$AB_GATE_MERGES/example-user-007_loopd_825")|$(cut -f5 "$B/$AB_GATE_MERGES/example-user-007_loopd_825" | cut -d' ' -f1-2)|$(( $(commits "$B") - c0 ))" "spend|signed-by example-user-007|0"
bash "$LOCK" release --instance "$B" >/dev/null 2>&1
run "$B" "ok $h"
ok "…and with no tick running"                 "$RC|$(row "$h")" "0|ok | ok"
unset XPATH; render
ok "…both rows are gone from the rebuilt AWAITING.md, VERSION unchanged" "$(grep -c 'pull/82[56]' "$B/$AB_AWAITING")|$(head -n1 "$TMP/plugin/VERSION")" "0|$GV"

echo "== NO ALLOW RULE: reply.sh is a writing script, so script-rules.sh never offers it =="
ok "script-classes.txt lists it as writing"    "$(awk '$1 == "reply.sh" { print $2 }' "$REPO/plugin/data/script-classes.txt")" writing
ok "…so it is in no read-only rule set"        "$(bash "$REPO/plugin/scripts/script-classes.sh" read-only "$REPO/plugin/data/script-classes.txt" | grep -cx reply.sh)" 0

echo "== 45 ACTIONS: the 2026-12-07 shape in one call, no refusal, inside 60 s =="
B="$(fixture big big)"; ALL="$(ab_all_at_once "$B")"; c0="$(commits "$B")"; p0="$(pushes "$B")"
ok "the page offers 45 rows in three ranges"   "$(grep -c '^\* ' "$B/$AB_AWAITING")|$(tr ';' '\n' <<<"$ALL" | grep -c -- '-')" "45|3"
t0=$SECONDS; run "$B" "$ALL"; took=$((SECONDS - t0))
ok "one call: exit 0, zero refusals"           "$RC|$(grep -c refused <<<"$OUT")" "0|0"
ok "…28 decisions, 10 answers, 7 promotions"   "$(( $(dec "$B" p | grep -c ' --- ok$') + $(dec "$B" q | grep -c ' --- ok$') ))|$(cat "$B"/projects/q/tasks/*.md | grep -c '· Q1: .* --- ')|$(grep -l '^status: ready' "$B"/projects/p/tasks/*.md | wc -l | tr -d ' ')" "28|10|7"
ok "…one commit, one push, one rebuild"        "$(( $(commits "$B") - c0 ))|$(( $(pushes "$B") - p0 ))|$(count render.log)" "1|1|1"
ok "…inside 60 s (took ${took} s)"             "$([ "$took" -lt 60 ] && echo yes || echo no)" yes

echo "== a render refused under a live tick is owed to its close; a close renders without step 8's call (task-079) =="
B="$(fixture owed)"; a="$(idof "$B" prom p/task-001-a)"
printf '/.loopd/*\n!/.loopd/log.md\n' > "$B/.gitignore"; git -C "$B" add .gitignore && git -C "$B" commit -qm ig && git -C "$B" push -q origin main
OWED="$B/$AB_MERGED_READ/owed"; onpage() { grep -c "^\* [^ ]* \*\*prom\*\* .*($1)" "$B/$AB_AWAITING"; }
ticklock; run "$B" "prom $a"
ok "live tick: prom applies, its row stays, the doc is owed" "$RC|$(st "$B" p/task-001-a)|$(onpage /projects/p/tasks/task-001-a.md)|$(cat "$OWED" 2>/dev/null)" \
   "0|ready|1|projects/p/tasks/task-001-a.md"
tclose() { # <ts> [path]... — open a tick entry, close it with no render half
  printf '* TICK %s by tester open: test\n' "$1" >> "$B/$AB_LEDGER"; local t="$1"; shift
  ( cd "$B" && bash "$P/tick-end.sh" close --tick "$t" --summary "a test close" --dry-run --instance "$B" -- "$@" ) >"$TMP/close.out" 2>&1; echo $?
}
rc="$(tclose 2026-12-16T09:00:00Z)"
ok "tick-end.sh close: exit 0, the owed row leaves AWAITING.md, owed cleared" "$rc|$(onpage /projects/p/tasks/task-001-a.md)|$([ -e "$OWED" ] && echo owed || echo none)" "0|0|none"
sed -i.bak 's/^status: draft/status: cancelled/' "$B/$(tp p/task-002-b)"; rm -f "$B/$(tp p/task-002-b).bak"
ok "fixture: the cancelled task's prom row is on the page" "$(onpage /projects/p/tasks/task-002-b.md)" 1
rc="$(tclose 2026-12-16T09:10:00Z "$(tp p/task-002-b)")"
ok "a tick that skips tick-end.sh render: its close drops the row" "$rc|$(onpage /projects/p/tasks/task-002-b.md)" "0|0"
ok "…and keeps the rows nothing changed"         "$(grep -c '(/projects/p/tasks/task-003-q.md)' "$B/$AB_AWAITING")" 1

echo "== done N: a do row's own Q<n>, typed per row, never in the all-at-once line (task-094 D531) =="
B="$(fixture done)"
task "$B" p/task-007-d in-review '[ "Q1: do: deploy the web app to staging" ]'; publish "$B" "do"; render
d="$(idof "$B" do p/task-007-d Q1)"; u="$(idof "$B" unblock p/task-005-u)"; ALL="$(ab_all_at_once "$B")"
BLK="$(bash "$P/needs-you-block.sh" --instance "$B" 2>/dev/null)"
ok "the do row ends with done N; the unblock row with no token" \
   "$(grep -c "^- #$d 👉 \*\*do\*\* .* · Recommend: deploy it — then reply done \`done $d\`$" <<<"$BLK")|$(grep "^- #$u " <<<"$BLK" | grep -c '`[a-z]* [0-9]*`$')" "1|0"
ok "…and neither is in the all-at-once line"   "$(grep -c done <<<"$ALL")|$(tr -c '0-9\n' ' ' <<<"$ALL" | tr ' ' '\n' | grep -cxE "$d|$u")" "0|0"
c0="$(commits "$B")"
run "$B" "done $u";  ok "done on an unblock row names the do rows" "$RC|$(row "$u")" "1|done | refused: #$u is a unblock row; done acts only on do rows"
run "$B" "done all"; ok "done all never expands"                   "$RC|$(row all)" "1|done | refused: all never expands to do rows; type their ids"
ok "…nothing written"                          "$(( $(commits "$B") - c0 ))|$(clean "$B")" "0|0"
run "$B" "done $d"
ok "done N answers the row's Q<n> done: exit 0" "$RC|$(row "$d")" "0|done | ok (1 answered)"
ok "…recorded as typed, one commit, a clean tree" "$(answered "$B" p/task-007-d)|$(( $(commits "$B") - c0 ))|$(clean "$B")" "Q1: do: deploy the web app to staging --- done|1|0"
run "$B" "done $d"; ok "a second done N on the answered row is refused, nothing written" "$RC|$(row "$d" | cut -d: -f1)|$(( $(commits "$B") - c0 ))" "1|done | refused|1"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
