#!/usr/bin/env bash
# answer.sh — `/loopd:answer <task> [Q<n>] <n | text | more>` against a real bundle clone
# with a bare remote: an option records its text, free text records itself, `more` reads
# depth 1, 2, 3 and then hands over (exit 5), `later` defers with no tracked change, and
# every answer is moved, committed as the human and pushed. A failed rebase or push stops at exit 4 and never forces.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/answer.sh"
FOLD="$REPO/plugin/scripts/fold-answers.sh"
SKILL="$REPO/plugin/skills/answer/SKILL.md"
command -v python3 >/dev/null 2>&1 || { echo "answer.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/answer-test.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 AWAITING_GH_READ=off
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

TASK_REL="projects/p/tasks/task-001-x.md"
fixture() { # <name> — a bundle clone of a bare remote, one task with Q1 (block) and Q2 (none)
  local b="$TMP/$1"
  git init -q --bare "$b.git"
  git init -q -b main "$b"
  git -C "$b" config user.name "Example Human"; git -C "$b" config user.email t@example.com
  mkdir -p "$b/$(dirname "$TASK_REL")"
  printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "u7@example.com" } }\n' > "$b/instance.config.json"
  cat > "$b/$TASK_REL" <<'MD'
---
type: Task
title: "T"
status: draft
open_questions: [ "Q1: which region?", "Q2: how many replicas?" ]
answered_questions: [ ]
---

# Context

body

## Question details

### Q1
Recommendation: eu-central-1
Options:
1. eu-central-1
2. us-east-1, close to the users
Context:
- Depth 1: Latency.
- Depth 2: Most users are in Europe;
  data residency points the same way.
- Depth 3: Everything else,
wrapped onto an unindented line.

## Notes
MD
  git -C "$b" add -A && git -C "$b" commit -qm init
  git -C "$b" remote add origin "$b.git"
  git -C "$b" push -q -u origin main
  echo "$b"
}
openq() { bash "$FOLD" --list "$1/$TASK_REL" open_questions; }
lastans() { bash "$FOLD" --list "$1/$TASK_REL" answered_questions | tail -n1; }
run() { local b="$1"; shift; (cd "$b" && bash "$SH" "$TASK_REL" "$@"); }

echo "== OPTION: a bare integer records the option's TEXT, moved, committed, pushed =="
B="$(fixture opt)"
OUT="$(run "$B" 2 2>&1)"; RC=$?
ok "it exits 0"                              "$RC" 0
ok "the answered line carries option 2's text" \
   "$(lastans "$B" | sed -E 's/^[0-9TZ:-]+ by //')" "example-user-007 · Q1: which region? --- us-east-1, close to the users"
ok "…stamped with an ISO date"               "$(lastans "$B" | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z by ')" 1
ok "Q1 is gone from open_questions"          "$(openq "$B")" "Q2: how many replicas?"
ok "the commit is the human's, via people"   "$(git -C "$B" log -1 --format='%an <%ae>')" "Example Human <u7@example.com>"
ok "…and it reached the remote"              "$(git -C "$B.git" log -1 --format=%s main)" "docs: answer Q1 on task-001-x"
ok "the work tree is clean"                  "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0

echo
echo "== TICK-TRIGGER: a recorded answer touches .tick-wanted and spawns nothing =="
B="$(fixture trig)"; mkdir -p "$TMP/bin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/claude.argv"\n' "$TMP" > "$TMP/bin/claude"; chmod +x "$TMP/bin/claude"
W="$B/.loopd/.tick-cost/.tick-wanted"
(cd "$B" && PATH="$TMP/bin:$PATH" bash "$SH" "$TASK_REL" Q1 9 >/dev/null 2>&1)
ok "a refused answer writes no marker"        "$([ -e "$W" ] && echo yes || echo no)" no
(cd "$B" && PATH="$TMP/bin:$PATH" bash "$SH" "$TASK_REL" 2 >/dev/null 2>&1); RC=$?
ok "the answer exits 0"                       "$RC" 0
ok "…the marker is present, written by answer" "$(awk '{ print $3 }' "$W" 2>/dev/null)" answer
ok "…in the self-ignoring tick-cost directory" "$(cat "$B/.loopd/.tick-cost/.gitignore" 2>/dev/null):$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "*:0"
ok "…and no claude was invoked"               "$([ -e "$TMP/claude.argv" ] && echo yes || echo no)" no

echo
echo "== CDPATH: an exported CDPATH=. still commits and pushes the answer =="
B="$(fixture cdpath)"
OUT="$(cd "$B" && CDPATH=. bash "$SH" "$TASK_REL" 2 2>&1)"; RC=$?
ok "it exits 0"                              "$RC" 0
ok "the answer is committed"                 "$(git -C "$B" log -1 --format=%s)" "docs: answer Q1 on task-001-x"
ok "…and it reached the remote"              "$(git -C "$B.git" log -1 --format=%s main)" "docs: answer Q1 on task-001-x"
ok "the work tree is clean"                  "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0

echo
echo "== TEXT: free text records itself; Q<n> picks the question =="
B="$(fixture txt)"
run "$B" Q2 three, one per zone >/dev/null 2>&1
ok "Q2 is answered with the words"           "$(lastans "$B" | sed 's/^.*· //')" "Q2: how many replicas? --- three, one per zone"
ok "…and Q1 stays open"                      "$(openq "$B")" "Q1: which region?"
B="$(fixture num)"
cp "$B/$TASK_REL" "$TMP/num.before"
OUT="$(run "$B" 7 2>&1)"; RC=$?
ok "an integer past the options refuses"     "$RC" 1
ok "…in one sentence naming --text"          "$(printf '%s\n' "$OUT" | grep -c . | tr -d ' '),$(printf '%s' "$OUT" | grep -c -- '--text 7')" "1,1"
ok "…and writes nothing"                     "$(cmp -s "$B/$TASK_REL" "$TMP/num.before" && echo yes || echo no)" yes
run "$B" --text 7 >/dev/null 2>&1
ok "--text 7 records the number itself"      "$(lastans "$B" | sed 's/^.*· //')" "Q1: which region? --- 7"
B="$(fixture noopt)"
ok "an integer on a question with no block refuses" "$(run "$B" Q2 3 >/dev/null 2>&1; echo $?)" 1
ok "a Q<n> that is not open refuses"         "$(run "$B" Q9 yes >/dev/null 2>&1; echo $?)" 1

echo
echo "== MORE: depth 1, 2, 3 from the document, then exit 5 — and nothing written =="
B="$(fixture more)"
cp "$B/$TASK_REL" "$TMP/more.before"
ok "first more is depth 1"                   "$(run "$B" more 2>&1 | tr '\n' '|')" "Depth 1 of 3 · Q1|Latency.|"
ok "second more is depth 2, continuation kept" "$(run "$B" more 2>&1 | tr '\n' '|')" \
   "Depth 2 of 3 · Q1|Most users are in Europe;|data residency points the same way.|"
ok "third more is depth 3, unindented wrap kept" "$(run "$B" more 2>&1 | tr '\n' '|')" \
   "Depth 3 of 3 · Q1|Everything else,|wrapped onto an unindented line.|"
OUT="$(run "$B" more 2>&1)"; RC=$?
ok "the fourth hands over to the session"    "$RC" 5
ok "…in one sentence"                        "$(printf '%s\n' "$OUT" | grep -c . | tr -d ' ')" 1
ok "more never edits the task"               "$(cmp -s "$B/$TASK_REL" "$TMP/more.before" && echo yes || echo no)" yes
ok "…and its counter is invisible to git"    "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0
ok "Q2 has no stored depth: exit 5 at once"  "$(run "$B" Q2 more >/dev/null 2>&1; echo $?)" 5
run "$B" 1 >/dev/null 2>&1
ok "answering clears the counter"            "$(find "$B/.loopd/.answer-depth" -type f ! -name .gitignore | grep -c . | tr -d ' ')" 0
ok "the script calls no model"               "$(grep -cE '\bclaude\b' "$SH" | tr -d ' ')" 0

B="$(fixture unsaved)"
mkdir -p "$B/.loopd" && : > "$B/.loopd/.answer-depth"
OUT="$(run "$B" more 2>/dev/null)"; RC=$?
ok "a depth it cannot save fails at exit 6"  "$RC" 6
ok "…and shows no depth"                     "$(printf '%s' "$OUT" | grep -c 'Depth' | tr -d ' ')" 0
rm -f "$B/.loopd/.answer-depth"; mkdir -p "$B/.loopd/.answer-depth"; : > "$B/.loopd/.answer-depth/.gitignore"
OUT="$(run "$B" more 2>&1)"
ok "once it can, the count starts at depth 1" "$(head -n1 <<<"$OUT")" "Depth 1 of 3 · Q1"
ok "…and an emptied ignore rule is restored" "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0

echo
echo "== LATER: one line in its own untracked file, no tracked change, and more keeps counting =="
B="$(fixture later)"
LATER="$B/.loopd/.answer-later"
cp "$B/$TASK_REL" "$TMP/later.before"
run "$B" Q1 more >/dev/null 2>&1
OUT="$(run "$B" Q1 later 2>&1)"; RC=$?
ok "later exits 0"                           "$RC" 0
ok "…in one sentence naming the question"    "$OUT" "Q1 on task-001-x moved to the end."
ok "…writing <task path>#Q<n> to the later file" "$(cat "$LATER")" "$TASK_REL#Q1"
ok "…and nothing to the depth store but integers" \
   "$(find "$B/.loopd/.answer-depth" -type f ! -name .gitignore -exec cat {} + | grep -cvxE '[0-9]+' | tr -d ' ')" 0
ok "no tracked file changes"                 "$(git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' ')" 0
ok "…the task is byte-identical"             "$(cmp -s "$B/$TASK_REL" "$TMP/later.before" && echo yes || echo no)" yes
ok "…and nothing was committed"              "$(git -C "$B" rev-list --count HEAD)" 1
ok "more after later returns its next depth" "$(OUT="$(run "$B" Q1 more 2>&1)"; head -n1 <<<"$OUT")" "Depth 2 of 3 · Q1"
run "$B" Q2 later >/dev/null 2>&1; run "$B" Q1 later >/dev/null 2>&1
ok "a second later moves it to the end, once" "$(tr '\n' '|' < "$LATER")" "$TASK_REL#Q2|$TASK_REL#Q1|"
run "$B" Q1 1 >/dev/null 2>&1
ok "answering drops its line"                "$(cat "$LATER")" "$TASK_REL#Q2"
ok "--text later records the word"           "$(run "$B" Q2 --text later >/dev/null 2>&1; lastans "$B" | sed 's/^.*· //')" "Q2: how many replicas? --- later"
ok "a Q<n> that is not open cannot wait"     "$(run "$B" Q9 later >/dev/null 2>&1; echo $?)" 1
# The stamp is what keeps the file out of git: a fresh bundle, and one whose .gitignore predates it.
TPLC="$TMP/tpl"; mkdir -p "$TPLC" && cp -R "$REPO/plugin" "$TPLC/plugin"
INST="$TMP/g/_loopd-g"; mkdir -p "$INST"
bash "$TPLC/plugin/scripts/init-bundle.sh" "$INST" >/dev/null 2>&1
( cd "$INST" && git init -q . 2>/dev/null; mkdir -p .loopd && : > .loopd/.answer-later )
ok "a stamped bundle's git ignores the later file" "$( (cd "$INST" && git check-ignore -q .loopd/.answer-later) && echo yes || echo no)" yes
grep -vxF "/.loopd/.answer-later" "$INST/.gitignore" > "$INST/.gi" && mv "$INST/.gi" "$INST/.gitignore"
bash "$TPLC/plugin/scripts/init-bundle.sh" "$INST" >/dev/null 2>&1
bash "$TPLC/plugin/scripts/init-bundle.sh" "$INST" >/dev/null 2>&1
ok "…and a re-stamp appends the line once"  "$(grep -cxF "/.loopd/.answer-later" "$INST/.gitignore" | tr -d ' ')" 1

echo
echo "== NO OPEN QUESTION: one sentence, exit 1 =="
B="$(fixture none)"
OUT="$(run "$B" 1 >/dev/null 2>&1; run "$B" x >/dev/null 2>&1; run "$B" 1 2>&1)"; RC=$?
ok "it refuses"                              "$RC" 1
ok "…with one sentence"                      "$OUT" "task-001-x has no open question."

echo
echo "== SYNC: a rejected rebase stops at exit 4, aborts its own rebase, never forces =="
B="$(fixture race)"
git clone -q -b main "$B.git" "$TMP/other" 2>/dev/null; git -C "$TMP/other" config user.name o; git -C "$TMP/other" config user.email o@example.com
sed -i.bak 's/"Q1: which region?", //' "$TMP/other/$TASK_REL" && rm -f "$TMP/other/$TASK_REL.bak"
git -C "$TMP/other" commit -qam "other clone edits the list" && git -C "$TMP/other" push -q origin main
REMOTE_BEFORE="$(git -C "$B.git" rev-parse main)"
OUT="$(run "$B" 1 2>&1)"; RC=$?
ok "it exits 4"                              "$RC" 4
ok "…the answer is committed locally"        "$(git -C "$B" log -1 --format=%s)" "docs: answer Q1 on task-001-x"
ok "…no rebase is left in progress"          "$([ -d "$B/.git/rebase-merge" ] || [ -d "$B/.git/rebase-apply" ] && echo yes || echo no)" no
ok "…and the remote is untouched"            "$(git -C "$B.git" rev-parse main)" "$REMOTE_BEFORE"
ok "the script never forces a push"          "$(grep -cE -- '--force|push -f' "$SH" | tr -d ' ')" 0
B="$(fixture foreign)"
git clone -q -b main "$B.git" "$TMP/other2" 2>/dev/null; git -C "$TMP/other2" config user.name o; git -C "$TMP/other2" config user.email o@example.com
sed -i.bak 's/"Q1: which region?", //' "$TMP/other2/$TASK_REL" && rm -f "$TMP/other2/$TASK_REL.bak"
git -C "$TMP/other2" commit -qam "other clone edits the list" && git -C "$TMP/other2" push -q origin main
# A shim whose `pull` lets ANOTHER process start a rebase first, then fails as git would.
mkdir -p "$TMP/shim"; REAL_GIT="$(command -v git)"
cat > "$TMP/shim/git" <<SHIM
#!/usr/bin/env bash
case " \$* " in *" pull --rebase "*)
  "$REAL_GIT" fetch -q; GIT_REFLOG_ACTION=tick "$REAL_GIT" rebase '@{u}' >/dev/null 2>&1; exit 1 ;; esac
exec "$REAL_GIT" "\$@"
SHIM
chmod +x "$TMP/shim/git"
OUT="$(cd "$B" && PATH="$TMP/shim:$PATH" bash "$SH" "$TASK_REL" 1 2>&1)"; RC=$?
ok "a rebase another process started: exit 4" "$RC" 4
ok "…and it is left in progress, not aborted" "$([ -d "$B/.git/rebase-merge" ] || [ -d "$B/.git/rebase-apply" ] && echo yes || echo no)" yes
ok "…saying so"                              "$(printf '%s' "$OUT" | grep -c 'did not start' | tr -d ' ')" 1
B="$(fixture solo)"; git -C "$B" branch -q --unset-upstream
OUT="$(run "$B" 1 2>&1)"; RC=$?
ok "no upstream: committed, not pushed, exit 0" "$RC,$(git -C "$B" log -1 --format=%s)" "0,docs: answer Q1 on task-001-x"

echo
echo "== NO answered_questions: KEY: the first answer creates it =="
B="$(fixture keyless)"
sed -i.bak '/^answered_questions: /d' "$B/$TASK_REL" && rm -f "$B/$TASK_REL.bak"
git -C "$B" commit -qam "drop the key" && git -C "$B" push -q origin main
OUT="$(run "$B" Q1 1 2>&1)"; RC=$?
ok "it exits 0"                              "$RC" 0
ok "answered_questions holds option 1"       "$(lastans "$B" | sed 's/^.*· //')" "Q1: which region? --- eu-central-1"
ok "…and the answer is committed"            "$(git -C "$B" log -1 --format=%s),$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "docs: answer Q1 on task-001-x,0"

echo
echo "== GRANT: one stamped # Notes line, committed and pushed; no status, no list =="
B="$(fixture grant)"
cp "$B/$TASK_REL" "$TMP/grant.before"
printf 'wait for "CI", then `promote`\n' > "$TMP/grant.txt"
OUT="$(cd "$B" && bash "$SH" --grant "$TASK_REL" --text-file "$TMP/grant.txt" 2>&1)"; RC=$?
ok "--grant --text-file exits 0"             "$RC" 0
ok "one grant line, stamped by the login"    "$(grep -cE '^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z by example-user-007: grant — \(at draft\) wait for "CI", then `promote`$' "$B/$TASK_REL")" 1
ok "…and no line changed or removed"         "$(diff "$TMP/grant.before" "$B/$TASK_REL" | grep -c '^<' | tr -d ' ')" 0
ok "the commit is the human's, pushed"       "$(git -C "$B" log -1 --format='%an <%ae>'),$(git -C "$B.git" log -1 --format=%s main)" \
   "Example Human <u7@example.com>,docs: grant on task-001-x"
(cd "$B" && bash "$SH" --grant "$TASK_REL" then promote >/dev/null 2>&1)
ok "words work too, status and questions untouched" \
   "$(grep -c ': grant — (at draft) then promote$' "$B/$TASK_REL"),$(sed -n 's/^status: //p' "$B/$TASK_REL"),$(openq "$B" | wc -l | tr -d ' ')" "1,draft,2"
ok "--grant with --first is a usage error"   "$(cd "$B" && bash "$SH" --grant --first "$TASK_REL" x >/dev/null 2>&1; echo $?)" 2
ok "the unblock route's grant touches .tick-wanted" "$(awk '{ print $3 }' "$B/.loopd/.tick-cost/.tick-wanted" 2>/dev/null)" answer

echo
echo "== NOTE: one stamped main-session note, never a grant; the --grant refusals hold =="
B="$(fixture note)"
cp "$B/$TASK_REL" "$TMP/note.before"
OUT="$(cd "$B" && bash "$SH" --note "$TASK_REL" --text round lost auth, re-dispatched 2>&1)"; RC=$?
ok "--note --text exits 0"                   "$RC" 0
ok "one note line, stamped, no grant line"   "$(grep -cE '^- [0-9T:-]{19}Z by example-user-007: note — \(main session, at draft\) round lost auth, re-dispatched$' "$B/$TASK_REL"),$(grep -c ': grant — ' "$B/$TASK_REL")" 1,0
ok "…no line changed, status and questions untouched" "$(diff "$TMP/note.before" "$B/$TASK_REL" | grep -c '^<' | tr -d ' '),$(sed -n 's/^status: //p' "$B/$TASK_REL"),$(openq "$B" | wc -l | tr -d ' ')" "0,draft,2"
ok "the commit is the human's, pushed"       "$(git -C "$B" log -1 --format='%an'),$(git -C "$B.git" log -1 --format=%s main)" "Example Human,docs: note on task-001-x"
HEADN="$(git -C "$B" rev-parse HEAD)"
ok "--note with --first is a usage error"    "$(cd "$B" && bash "$SH" --note --first "$TASK_REL" x >/dev/null 2>&1; echo $?)" 2
ok "--note with --grant is a usage error"    "$(cd "$B" && bash "$SH" --note --grant "$TASK_REL" x >/dev/null 2>&1; echo $?)" 2
ok "--note with --show is a usage error"     "$(cd "$B" && bash "$SH" --note --show "$TASK_REL" Q1 >/dev/null 2>&1; echo $?)" 2
ok "--note with --batch-file is a usage error" "$(cd "$B" && bash "$SH" --note --batch-file "$TMP/note.before" >/dev/null 2>&1; echo $?)" 2
ok "--note with a D<n> label is refused, nothing written" "$(cd "$B" && bash "$SH" --note "$TASK_REL" D1 x >/dev/null 2>&1; echo $?),$(git -C "$B" rev-parse HEAD),$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "1,$HEADN,0"

echo
echo "== TICK-TRIGGER: the bundle is the one holding instance.config.json, never the git toplevel =="
P="$TMP/parent"; git init -q -b main "$P"; mkdir -p "$P/b/$(dirname "$TASK_REL")"
cp "$(fixture nested)/instance.config.json" "$P/b/"; cp "$TMP/nested/$TASK_REL" "$P/b/$TASK_REL"
git -C "$P" add -A >/dev/null 2>&1; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm init >/dev/null 2>&1
(cd "$P/b" && bash "$SH" "$TASK_REL" 2 >/dev/null 2>&1)
ok "the marker lands in the nested bundle"   "$([ -e "$P/b/.loopd/.tick-cost/.tick-wanted" ] && echo yes || echo no)" yes
ok "…and not at the git toplevel"            "$([ -e "$P/.loopd" ] && echo yes || echo no)" no

echo
echo "== YOLO: the owner answers a delegated concern, a skipped one stays the loop's, D<n> ok and overturn =="
export CLAUDE_CONFIG_DIR="$TMP/config"; mkdir -p "$CLAUDE_CONFIG_DIR"
. "$REPO/plugin/scripts/bundle-paths.sh"
YD="$REPO/plugin/scripts/yolo-default.sh"
PROJ_REL="projects/p/project.md"
E1="Q1: advisor: does the cache survive a restart? [class: none]"
E2="Q2: advisor: is the queue bounded? [class: none]"
D1="D1: yolo default (task-001): is the queue bounded? → yes — alternatives: ask the owner; why: the mode; reversible: yes"
D2="D2: use a file store — alternatives: a database; why: one host; reversible: yes"
yolo_fixture() { # <name> — a delegating bundle: two class-none concerns, two unanswered D<n>, one acknowledged
  local b; b="$(fixture "$1")"
  cp "$REPO/plugin-yolo/companion/AUTONOMY.md" "$b/AUTONOMY.md"
  printf '/%s\n' "$AB_STATE_DIR" > "$b/.gitignore"
  cat > "$b/$PROJ_REL" <<MD
---
type: Project
status: active
autonomy: yolo
decisions:
  - "$D1"
  - "$D2"
acknowledged_decisions:
  - "2026-11-20T10:00:00Z by example-user-007 · D0: an earlier choice --- ok"
---
MD
  cat > "$b/$TASK_REL" <<MD
---
type: Task
status: draft
open_questions:
  - "$E1"
  - "$E2"
answered_questions: [ ]
advisor_notes:
  - "2026-11-20T10:00:00Z · does the cache survive a restart? [class: none]"
  - "2026-11-20T10:00:00Z · is the queue bounded? [class: none]"
---

## Question details

### Q1
Recommendation: persist it
Options:
1. persist it
2. keep it in memory

### Q2
Recommendation: bound it at 1000
Options:
1. bound it at 1000
MD
  git -C "$b" add -A && git -C "$b" commit -qm yolo && git -C "$b" push -q origin main
  echo "$b"
}
dec() { bash "$FOLD" --list "$1/$PROJ_REL" "${2:-decisions}"; }
prun() { local b="$1"; shift; (cd "$b" && bash "$SH" "$PROJ_REL" "$@"); }
B="$(yolo_fixture yolo)"
OUT="$(run "$B" Q1 2 2>&1)"; RC=$?
ok "the owner answers a delegated concern: exit 0" "$RC" 0
ok "…recorded by the login, the owner's option" \
   "$(lastans "$B" | sed -E 's/^[0-9TZ:-]+ //')" "by example-user-007 · $E1 --- keep it in memory"
ok "the skipped concern stays open, unchanged" "$(openq "$B")" "$E2"
mkdir -p "$B/$AB_DIR" && : > "$B/$AB_LOCK"
ok "the tick then escalates the answered one"  "$(cd "$B" && bash "$YD" "$TASK_REL" "$E1")" "escalate not-open"
ok "…and still takes the skipped one"          "$(cd "$B" && bash "$YD" "$TASK_REL" "$E2")" "auto bound it at 1000"
cp "$B/$PROJ_REL" "$TMP/lock.before"
OUT="$(prun "$B" D2 ok 2>&1)"; RC=$?
ok "a held tick lock refuses a D<n>: exit 1, one sentence" "$RC,$(printf '%s\n' "$OUT" | grep -c .)" "1,1"
ok "…writing nothing"                          "$(cmp -s "$B/$PROJ_REL" "$TMP/lock.before" && echo yes || echo no)" yes
OUT="$(cd "$TMP" && bash "$SH" "$B/$PROJ_REL" D2 ok 2>&1)"; RC=$?
ok "…from any cwd too"                         "$RC,$(cmp -s "$B/$PROJ_REL" "$TMP/lock.before" && echo yes || echo no)" "1,yes"
F="$(yolo_fixture fin)"; FID=tick-20261113T214257Z-69e4; mkdir -p "$F/$AB_DIR"
printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$FID" > "$F/$AB_LEDGER"
git -C "$F" add -- "$AB_LEDGER" && git -C "$F" commit -qm ledger && git -C "$F" push -q origin main
bash "$REPO/plugin/scripts/tick-lock.sh" acquire --instance "$F" --claimant "$FID" >/dev/null 2>&1
printf 'session: 00000000-0000-4000-8000-000000000000\n' >> "$F/$AB_LOCK"
cp "$F/$PROJ_REL" "$TMP/fin.before"
OUT="$(prun "$F" D2 ok 2>&1 >/dev/null)"; RC=$?
ok "a closed tick awaiting the reaper refuses a D<n>: exit 1" "$RC" 1
ok "…naming the reap command on stderr"        "$(grep -c "^Reap it with: tick-reap.sh --instance $(cd "$F" && pwd -P)\$" <<<"$OUT" | tr -d ' ')" 1
ok "…writing nothing"                          "$(cmp -s "$F/$PROJ_REL" "$TMP/fin.before" && echo yes || echo no)" yes
sed -i.bak '/^session:/d' "$F/$AB_LOCK"
OUT="$(prun "$F" D2 ok 2>&1)"; RC=$?
ok "a committed close with no session: refused, no reap command" "$RC,$(grep -c 'tick-reap.sh' <<<"$OUT" | tr -d ' ')" "1,0"
ok "…writing nothing"                          "$(cmp -s "$F/$PROJ_REL" "$TMP/fin.before" && echo yes || echo no)" yes
rm -f "$F/$AB_LOCK" "$F/$AB_LOCK.bak"
ok "no lock records the D<n>: exit 0"          "$(prun "$F" D2 ok >/dev/null 2>&1; echo $?),$(dec "$F" | tail -n1)" "0,$D2 --- ok"
rm -f "$B/$AB_LOCK"
ok "a D<n> on a task doc refuses: exit 1"      "$(run "$B" D2 ok >/dev/null 2>&1; echo $?),$(openq "$B")" "1,$E2"
(cd "$B" && bash "$REPO/plugin/scripts/tick-delta.sh" record --instance . >/dev/null 2>&1)
OUT="$(prun "$B" D2 ok 2>&1)"; RC=$?
ok "D<n> ok: exit 0"                           "$RC" 0
ok "…the answer appended, left in decisions:"  "$(dec "$B" | tail -n1)" "$D2 --- ok"
ok "…acknowledged_decisions untouched"         "$(dec "$B" acknowledged_decisions | wc -l | tr -d ' ')" 1
ok "…committed as the human and pushed"        "$(git -C "$B.git" log -1 --format='%an,%s' main)" "Example Human,docs: acknowledge D2 on p"
cp "$B/$PROJ_REL" "$TMP/dn.before"
ok "an already-answered D<n> refuses: exit 1"  "$(prun "$B" D2 --text use a database >/dev/null 2>&1; echo $?)" 1
ok "…so does one already acknowledged"         "$(prun "$B" D0 ok >/dev/null 2>&1; echo $?)" 1
for t in "" ok ACK "ok, but later" "okay"; do
  ok "an ok-like overturn '$t' refuses: exit 3" "$(prun "$B" D1 --text $t >/dev/null 2>&1; echo $?)" 3
done
ok "an overturn holding ' --- ' refuses: exit 3" "$(prun "$B" D1 --text a --- b >/dev/null 2>&1; echo $?)" 3
printf '\n' >> "$B/$PROJ_REL"; cp "$B/$PROJ_REL" "$TMP/dirty.before"
ok "a dirty project.md refuses: exit 3"        "$(prun "$B" D1 ok >/dev/null 2>&1; echo $?)" 3
ok "…writing nothing"                          "$(cmp -s "$B/$PROJ_REL" "$TMP/dirty.before" && echo yes || echo no)" yes
git -C "$B" checkout -q -- "$PROJ_REL"
ok "the refusals wrote nothing"                "$(cmp -s "$B/$PROJ_REL" "$TMP/dn.before" && echo yes || echo no)" yes
printf %s "bound it at 50, not 1000" > "$TMP/overturn.txt"
OUT="$(prun "$B" D1 --text-file "$TMP/overturn.txt" 2>&1)"; RC=$?
ok "an overturn: exit 0"                       "$RC" 0
ok "…still in decisions:, its answer appended" "$(head -n1 <<<"$(dec "$B")")" "$D1 --- bound it at 50, not 1000"
ok "…committed as an overturn"                 "$(git -C "$B" log -1 --format=%s)" "docs: overturn D1 on p"
printf -- '---\ndecisions: [ "D9: x --- " ]\n---\n' > "$TMP/pre.md"
bash "$FOLD" --keys decisions acknowledged_decisions --answer-only "D9: x --- " ok "$TMP/pre.md" >/dev/null 2>&1
ok "a pre-placed empty ' --- ' takes the answer once" "$(bash "$FOLD" --list "$TMP/pre.md" decisions)" "D9: x --- ok"
OUT="$(cd "$B" && bash "$REPO/plugin/scripts/tick-delta.sh" check --instance . 2>&1)"; RC=$?
ok "tick-delta.sh check reports DELTA for the fold" "$RC,$(printf '%s\n' "$OUT" | grep -c '^DELTA: .*decisions:')" "1,1"

echo
echo "== OUT-OF-TICK RENDER: AWAITING.md and SNAPSHOT.json drop the answered row at once =="
. "$REPO/plugin/scripts/bundle-paths.sh"
BA="$REPO/plugin/scripts/build-awaiting.sh"
qfix() { # <name> — a bundle on the queue and the board: supplier task-002 two questions, task-003 a stale prom, a merge row with a note
  local b="$TMP/$1"
  bash "$REPO/tests/fixtures/simple-board/mk.sh" "$b" >/dev/null 2>&1 || { echo "fixture failed" >&2; exit 2; }
  b="$(cd "$b" && pwd -P)"
  printf -- '---\ntype: Task\ntitle: Two\nkind: build\nstatus: draft\nacceptance_criteria: [ "c" ]\nopen_questions: [ "Q1: which region?", "Q2: how many?" ]\nanswered_questions: [ ]\n---\n\n## Question details\n\n### Q1\nRecommendation: eu\nOptions:\n1. eu\n\n### Q2\nRecommendation: two\nOptions:\n1. two\n\n# Notes\n\n* 2026-01-01T00:00:00Z refine: baked\n' > "$b/projects/supplier/tasks/task-002.md"
  printf -- '---\ntype: Task\ntitle: Facts\nkind: build\nstatus: draft\ntarget_repo: o/r\nacceptance_criteria: [ "c" ]\n---\n\n## Verified facts (as of o/r@0000000000000000000000000000000000000000)\n\n- a.sh · exists\n' > "$b/projects/supplier/tasks/task-003.md"
  printf '/%s\n/%s\n' "$AB_SNAPSHOT" "$AB_AWAITING" > "$b/.gitignore"
  ( cd "$b" && git init -q -b main && git config user.name "Example Human" && git config user.email t@example.com && git add -A && git commit -qm fx ) >/dev/null
  : > "$b/$AB_AWAITING"
  ( cd "$b" && bash "$BA" --merge projects/calendar/tasks/task-003.md='[r#5](https://github.com/o/r/pull/5)' \
      --note projects/calendar/tasks/task-003.md='criteria: ok' --trailer projects/calendar/tasks/task-003.md='CI green' \
      --trailer projects/invoices/tasks/task-002.md='waits on mail' --trailer projects/supplier/tasks/task-002.md='pick a region' \
      --facts projects/supplier/tasks/task-003.md=stale ) >/dev/null
  echo "$b"
}
rows() { sed -n '/^## 🔴 Awaiting you/,$p' "$1/$AB_AWAITING"; }
row() { rows "$1" | grep -F "($2)" | sed -n 1p; }
items() { python3 -c 'import json,sys; print(" ".join(i["verb"]+":"+i["slug"]+"/"+i["task"] for i in json.load(open(sys.argv[1]))["awaiting_items"]))' "$1/$AB_SNAPSHOT" 2>/dev/null; }
oq() { python3 -c 'import json,sys; print([t["open_questions"] for p in json.load(open(sys.argv[1]))["projects"] if p["slug"] == "invoices" for t in p["tasks"] if t["id"] == "task-003"][0])' "$1/$AB_SNAPSHOT" 2>/dev/null; }
T3=projects/invoices/tasks/task-003.md; T2=projects/supplier/tasks/task-002.md
B="$(qfix rr)"
ok "before: the answer row is on the page and in the snapshot" "$(row "$B" /$T3 | grep -c 'answer')|$(items "$B" | grep -c 'answer:invoices/task-003')" "1|0"
(cd "$B" && bash "$REPO/plugin/scripts/write-snapshot.sh" --quiet)
ok "…once the snapshot is written"            "$(items "$B" | grep -c 'answer:invoices/task-003')" 1
OUT="$(cd "$TMP" && bash "$SH" "$B/$T3" Q14 --text Monday 2>&1)"; RC=$?
ok "an answer from another cwd: exit 0"        "$RC,$(grep -c '^awaiting:' <<<"$OUT")" "0,0"
ok "…its row is gone from AWAITING.md"         "$(row "$B" /$T3)" ""
ok "…and from SNAPSHOT.json"                   "$(items "$B" | grep -c 'invoices/task-003')" 0
ok "…the merge row, its trailer and note stay" "$(rows "$B" | grep -A1 -F '(/projects/calendar/tasks/task-003.md)' | sed -E 's/\*\* #[0-9]+ — /** — /')" \
   "$(printf '%s\n%s' '* 🔀 **merge** — [Calendar sync](/projects/calendar/tasks/task-003.md) · [r#5](https://github.com/o/r/pull/5) · CI green' '  > criteria: ok')"
ok "…the stale facts mark stays"               "$(row "$B" /projects/supplier/tasks/task-003.md | grep -c '· stale · ')" 1
ok "…another task's trailer row stays"         "$(row "$B" /projects/invoices/tasks/task-002.md | sed 's/.* · //')" "waits on mail"
OUT="$(cd "$TMP" && bash "$SH" "$B/$T2" Q1 1 2>/dev/null)"
ok "answering Q1 of two keeps Q2, drops the touched trailer" "$(row "$B" /$T2 | sed 's/.*) · //')" "Q2: how many? (recommended: two)"
OUT="$(cd "$TMP" && bash "$SH" "$B/$T2" Q2 1 2>/dev/null)"
ok "the last answer: no prom row while refine is owed" "$(row "$B" /$T2)" ""
ok "…and tick-delta.sh names it refine owed"   "$(cd "$B" && bash "$REPO/plugin/scripts/tick-delta.sh" digest --instance . 2>/dev/null | grep -c "^refine owed $T2")" 1
(cd "$B" && bash "$BA" >/dev/null)
ok "…a tick's own render shows it"             "$(row "$B" /$T2 | grep -c 'prom')" 1

for lk in none held stale closed; do
  B="$(qfix "lock-$lk")"
  case $lk in
    none)   ;;
    held)   bash "$REPO/plugin/scripts/tick-lock.sh" acquire --instance "$B" >/dev/null 2>&1 ;;
    stale)  mkdir -p "$B/$AB_DIR"; : > "$B/$AB_LOCK" ;;
    closed) FID=tick-20261113T214257Z-69e4
            printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$FID" > "$B/$AB_LEDGER"
            git -C "$B" add -- "$AB_LEDGER" && git -C "$B" commit -qm ledger
            bash "$REPO/plugin/scripts/tick-lock.sh" acquire --instance "$B" --claimant "$FID" >/dev/null 2>&1
            printf 'session: 00000000-0000-4000-8000-000000000000\n' >> "$B/$AB_LOCK" ;;
  esac
  st="$(bash "$REPO/plugin/scripts/tick-lock.sh" status --instance "$B" >/dev/null 2>&1; echo $?)"
  cp "$B/$AB_AWAITING" "$TMP/aw.before"
  OUT="$(cd "$TMP" && bash "$SH" "$B/$T3" Q14 --text Monday 2>&1)"; RC=$?
  ok "a $lk tick lock (status $st): the answer lands, exit 0" "$RC,$(bash "$FOLD" --list "$B/$T3" open_questions | grep -c Q14)" "0,0"
  case $st in
    0|5) ok "…status $st renders AWAITING.md: the row is gone, no lock line" \
            "$(row "$B" /$T3 | grep -c .),$(printf '%s\n' "$OUT" | grep -c '^awaiting: AWAITING.md not rebuilt')" "0,0" ;;
    *)   ok "…status $st leaves AWAITING.md to the tick" "$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" same
         ok "…and says so in one line, the lock's own message" \
            "$(printf '%s\n' "$OUT" | grep -c '^awaiting: AWAITING.md not rebuilt')|$(printf '%s\n' "$OUT" | grep -cE '^awaiting: AWAITING.md not rebuilt: (HELD|UNREADABLE): .*\.loopd/\.tick-lock')" "1|1" ;;
  esac
  ok "…and SNAPSHOT.json is still rewritten"     "$(oq "$B")" 0
done

B="$(qfix off)"; rm -f "$B/$AB_AWAITING"
ok "no AWAITING.md: the answer lands, exit 0"  "$(cd "$TMP" && bash "$SH" "$B/$T3" Q14 --text Monday >/dev/null 2>&1; echo $?)" 0
ok "…and none is created"                      "$([ -e "$B/$AB_AWAITING" ] && echo present || echo absent)" absent
B="$(qfix fail)"; chmod 000 "$B/projects/news/tasks/task-004.md"; cp "$B/$AB_AWAITING" "$TMP/aw.before"
ERR="$(cd "$TMP" && bash "$SH" "$B/$T3" Q14 --text Monday 2>&1 >/dev/null)"; RC=$?
chmod 644 "$B/projects/news/tasks/task-004.md"
ok "a failed render: the answer still exits 0" "$RC,$(git -C "$B" log -1 --format=%s)" "0,docs: answer Q14 on task-003"
ok "…one stderr line says so"                  "$(grep -c . <<<"$ERR")|$(grep -c '^awaiting: AWAITING.md not rebuilt (build-awaiting.sh exit 3)' <<<"$ERR")" "1|1"
ok "…and the page is left as it was"           "$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" same

echo
echo "== BATCH: a decision range or a --batch-file, checked whole, one commit and one push =="
T2_REL="projects/p/tasks/task-002-y.md"
bfix() { # <name> — fixture plus a project.md with D1-D5 (D2 answered, D3 acknowledged) and a second task
  local b; b="$(fixture "$1")"
  cat > "$b/$PROJ_REL" <<'MD'
---
type: Project
status: active
decisions:
  - "D1: use a file store — alternatives: a database; why: one host; reversible: yes"
  - "D2: one region — alternatives: two; why: cost; reversible: yes --- ok"
  - "D4: a queue of 1000 — alternatives: unbounded; why: memory; reversible: yes"
  - "D5: retry twice — alternatives: never; why: flaky host; reversible: yes"
acknowledged_decisions:
  - "2026-11-20T10:00:00Z by example-user-007 · D3: an earlier choice --- ok"
---
MD
  printf -- '---\ntype: Task\ntitle: "Y"\nstatus: draft\nopen_questions: [ "Q1: which port?" ]\nanswered_questions: [ ]\n---\n' > "$b/$T2_REL"
  git -C "$b" add -A && git -C "$b" commit -qm batch && git -C "$b" push -q origin main
  git -C "$b.git" config core.logAllRefUpdates always
  echo "$b"
}
pushes() { git -C "$1.git" reflog show main 2>/dev/null | wc -l | tr -d ' '; }
commits() { git -C "$1" rev-list --count HEAD; }
same() { local f; for f in "$PROJ_REL" "$TASK_REL" "$T2_REL"; do cmp -s "$1/$f" "$2/$f" || { echo no; return; }; done; echo yes; }
snap() { mkdir -p "$2/projects/p/tasks"; cp "$1/$PROJ_REL" "$2/$PROJ_REL"; cp "$1/$TASK_REL" "$2/$TASK_REL"; cp "$1/$T2_REL" "$2/$T2_REL"; }

B="$(bfix range)"; c0="$(commits "$B")"
OUT="$(prun "$B" D1-D5 ok 2>&1)"; RC=$?
ok "D1-D5 ok: exit 0"                          "$RC" 0
ok "…every unanswered decision acknowledged"   "$(dec "$B" | grep -c ' --- ok$')" 4
ok "…the answered ones skipped and listed"     "$(grep -c '^skipped D2, D3 on p: already answered$' <<<"$OUT")" 1
ok "…D3 stays acknowledged once"               "$(dec "$B" acknowledged_decisions | wc -l | tr -d ' ')" 1
ok "…in one commit, pushed"                    "$(( $(commits "$B") - c0 )),$(git -C "$B.git" log -1 --format=%s main)" "1,docs: acknowledge D1-D5 on p"
ok "a range takes ok only: an overturn refuses" "$(prun "$B" D1-D2 --text no >/dev/null 2>&1; echo $?)" 1
ok "a range with nothing open refuses"         "$(prun "$B" D1-D5 ok >/dev/null 2>&1; echo $?)" 1
ok "a range on a task doc refuses"             "$(run "$B" D1-D2 ok >/dev/null 2>&1; echo $?)" 1

B="$(bfix file)"; c0="$(commits "$B")"; p0="$(pushes "$B")"
printf '%s\tQ1\t2\n%s\tQ2\tthree, one per zone\n%s\tQ1\t8080\n\n%s\tD1\tok\n%s\tD4\tbound it at 50\n' \
  "$TASK_REL" "$TASK_REL" "$T2_REL" "$PROJ_REL" "$PROJ_REL" > "$TMP/batch.tsv"
OUT="$(cd "$B" && bash -x "$SH" --batch-file "$TMP/batch.tsv" 2>"$TMP/batch.trace")"; RC=$?
ok "--batch-file, 5 answers in 3 documents: exit 0" "$RC" 0
ok "…Q1 records option 2's text"               "$(bash "$FOLD" --list "$B/$TASK_REL" answered_questions | sed -n 1p | sed 's/^.*· //')" "Q1: which region? --- us-east-1, close to the users"
ok "…Q2 records the words"                     "$(lastans "$B" | sed 's/^.*· //')" "Q2: how many replicas? --- three, one per zone"
ok "…a bare number past no block is an answer too" "$(bash "$FOLD" --list "$B/$T2_REL" answered_questions | sed 's/^.*· //')" "Q1: which port? --- 8080"
ok "…D1 acknowledged, D4 overturned"           "$(dec "$B" | grep -c -e '^D1: .* --- ok$' -e '^D4: .* --- bound it at 50$')" 2
ok "…one commit, as the human"                 "$(( $(commits "$B") - c0 )),$(git -C "$B" log -1 --format='%an <%ae>')" "1,Example Human <u7@example.com>"
ok "…one push"                                 "$(( $(pushes "$B") - p0 )),$(git -C "$B.git" log -1 --format=%s main)" "1,docs: answer 5 entries in 3 documents"
ok "…AWAITING re-rendered once, with every doc" "$(grep -E '^\++ rerender_awaiting ' "$TMP/batch.trace" | grep -F "$T2_REL" | grep -F "$TASK_REL" | grep -cF "$PROJ_REL")|$(grep -cE '^\++ rerender_awaiting ' "$TMP/batch.trace")" "1|1"
ok "…no status: line changed"                  "$(git -C "$B" show HEAD | grep -cE '^[-+]status:')" 0
ok "…the bundle's .tick-wanted touched, though the batch file is outside it" "$(awk '{ print $3 }' "$B/.loopd/.tick-cost/.tick-wanted" 2>/dev/null)" answer
ok "…the work tree is clean"                   "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0

B="$(bfix whole)"; snap "$B" "$TMP/whole.before"; c0="$(commits "$B")"
refused() { # <name> <tsv> — exit code, then whether nothing was written and nothing committed
  local rc; (cd "$B" && bash "$SH" --batch-file "$2" >"$TMP/refused.out" 2>&1); rc=$?
  echo "$rc,$(same "$B" "$TMP/whole.before"),$(( $(commits "$B") - c0 ))"
}
printf '%s\tQ1\t1\n%s\tD1\tok\n%s\tQ9\tyes\n' "$TASK_REL" "$PROJ_REL" "$T2_REL" > "$TMP/bad.tsv"
ok "a batch naming no such Q<n>: exit 1, nothing written" "$(refused noq "$TMP/bad.tsv")" "1,yes,0"
ok "…naming its line"                          "$(grep -cF "line 3: $T2_REL	Q9	yes" "$TMP/refused.out")" 1
printf '%s\tQ1\t1\n%s\tD1\tOK, fine\n' "$TASK_REL" "$PROJ_REL" > "$TMP/okish.tsv"
ok "an overturn written as ok: exit 3, nothing written" "$(refused okish "$TMP/okish.tsv")" "3,yes,0"
printf '%s\tD1\tok\n%s\tQ1\ta --- b\n' "$PROJ_REL" "$TASK_REL" > "$TMP/sep.tsv"
ok "a Q<n> answer holding ' --- ': exit 3, nothing written" "$(refused sep "$TMP/sep.tsv")" "3,yes,0"
printf '%s\tD2\tok\n' "$PROJ_REL" > "$TMP/done.tsv"
ok "an answered D<n>: exit 1, nothing written" "$(refused done "$TMP/done.tsv")" "1,yes,0"
printf '%s\tQ1\t1\n%s\tQ1\t2\n' "$TASK_REL" "$TASK_REL" > "$TMP/twice.tsv"
ok "the same entry twice: exit 1, nothing written" "$(refused twice "$TMP/twice.tsv")" "1,yes,0"
printf '%s\tQ1\n' "$TASK_REL" > "$TMP/short.tsv"
ok "a line with no answer: exit 1, nothing written" "$(refused short "$TMP/short.tsv")" "1,yes,0"
printf '\n' >> "$B/$T2_REL"; snap "$B" "$TMP/whole.before"
printf '%s\tQ1\t1\n%s\tQ1\t8080\n' "$TASK_REL" "$T2_REL" > "$TMP/dirty.tsv"
ok "a dirty doc: exit 3, nothing written"      "$(refused dirty "$TMP/dirty.tsv")" "3,yes,0"
git -C "$B" checkout -q -- "$T2_REL"; snap "$B" "$TMP/whole.before"

mkdir -p "$B/$AB_DIR" && : > "$B/$AB_LOCK"
printf '%s\tQ1\t1\n%s\tD1\tok\n' "$TASK_REL" "$PROJ_REL" > "$TMP/lock.tsv"
ok "a batch holding a D<n> under a tick lock: exit 1, nothing written" "$(refused lock "$TMP/lock.tsv")" "1,yes,0"
ok "…so is a range"                            "$(prun "$B" D1-D5 ok >/dev/null 2>&1; echo $?),$(same "$B" "$TMP/whole.before")" "1,yes"
rm -f "$B/$AB_LOCK"

sed -i.bak 's/^status: draft$/status: ready/' "$B/$T2_REL" && rm -f "$B/$T2_REL.bak"
printf '%s\tQ1\t8080\n' "$T2_REL" > "$TMP/promote.tsv"
ok "an agent's uncommitted status: ready rides no batch: exit 3" "$(cd "$B" && bash "$SH" --batch-file "$TMP/promote.tsv" >/dev/null 2>&1; echo $?),$(git -C "$B" show HEAD:"$T2_REL" | sed -n 's/^status: //p')" "3,draft"
git -C "$B" checkout -q -- "$T2_REL"
printf '%s\tQ1\tstatus: ready\n' "$T2_REL" > "$TMP/payload.tsv"
ok "an answer reading status: ready leaves status: draft" "$(cd "$B" && bash "$SH" --batch-file "$TMP/payload.tsv" >/dev/null 2>&1; echo $?),$(git -C "$B" show HEAD:"$T2_REL" | sed -n 's/^status: //p')" "0,draft"

echo
echo "== A DIRTY DOC: a hand-edited status: ready is never committed as the human =="
UB="$REPO/plugin/scripts/unblock.sh"
dirty() { sed -i.bak 's/^status: .*/status: ready/' "$1/$TASK_REL" && rm -f "$1/$TASK_REL.bak"; }
B="$(fixture dirty)"; HEAD0="$(git -C "$B" rev-parse HEAD)"; dirty "$B"
hook() { # <command> [main] — the hook's decision for a top-level --bg --agent payload in this bundle, or the main thread's
  jq --arg d "$B" --arg c "$1" --arg m "${2:-}" \
     '.cwd = $d | .agent_type = "loopd:software-engineer" | .tool_name = "Bash" | .hook_event_name = "PreToolUse" | .tool_input.command = $c
      | if $m == "main" then del(.agent_type) else . end' \
     "$REPO/tests/fixtures/hook-payloads/bg-agent.PreToolUse.Bash.json" \
  | CLAUDE_PROJECT_DIR="$B" bash "$REPO/plugin/hooks/deny-destructive.sh" 2>/dev/null \
  | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null
}
if command -v jq >/dev/null 2>&1; then
  ok "the hook is armed: that agent's commit-as.sh human is denied" "$(hook "bash commit-as.sh human m -- $TASK_REL")" deny
  ok "…and so are its answer.sh and unblock.sh (Q7)"                "$(hook "bash $SH $TASK_REL Q1 1")|$(hook "bash $UB $TASK_REL --decision go")" "deny|deny"
  ok "…while the main thread's answer.sh passes the hook"          "$(hook "bash $SH $TASK_REL Q1 1" main)" ""
fi
ERR="$(run "$B" Q1 1 2>&1 >/dev/null)"; RC=$?
ok "answer.sh Q1 on the dirty doc: exit 3"     "$RC" 3
ok "…says why"                                 "$(grep -c 'has uncommitted changes' <<<"$ERR")" 1
ok "…no commit, Q1 still open"                 "$(git -C "$B" rev-parse HEAD)|$(openq "$B" | grep -c '^Q1:')" "$HEAD0|1"
ok "…the hand edit is left, uncommitted"       "$(git -C "$B" status --porcelain | awk '{print $2}')" "$TASK_REL"
ok "answer.sh --grant on it: exit 3"           "$( (cd "$B" && bash "$SH" --grant "$TASK_REL" wait for it) >/dev/null 2>&1; echo $?)|$(git -C "$B" rev-parse HEAD)" "3|$HEAD0"
ok "answer.sh --note on it: exit 3"            "$( (cd "$B" && bash "$SH" --note "$TASK_REL" lost auth) >/dev/null 2>&1; echo $?)|$(git -C "$B" rev-parse HEAD)" "3|$HEAD0"
ok "unblock.sh --decision on it: exit 3"       "$( (cd "$B" && sed -i.bak 's/^status: .*/status: blocked/' "$TASK_REL" && rm -f "$TASK_REL.bak" && bash "$UB" "$TASK_REL" --decision go) >/dev/null 2>&1; echo $?)|$(git -C "$B" rev-parse HEAD)" "3|$HEAD0"
git -C "$B" checkout -q -- "$TASK_REL"
ok "once clean, the same answer lands: exit 0" "$(run "$B" Q1 1 >/dev/null 2>&1; echo $?)|$(git -C "$B" log -1 --format=%s)" "0|docs: answer Q1 on task-001-x"

echo
echo "== SHOWN: --show prints the block and its hash; --shown refuses a block edited since (2026-12-08) =="
hashof() { sed -n 's/^shown: //p' <<<"$1"; }
edit() { perl -pi -e "$2" "$1/$TASK_REL" && git -C "$1" commit -qam edit; }
B="$(fixture shown)"; c0="$(git -C "$B" rev-list --count HEAD)"
SHOW="$(run "$B" --show Q1)"; RC=$?
ok "--show: exit 0, the entry first, shown: last" "$RC|$(head -n1 <<<"$SHOW")|$(tail -n1 <<<"$SHOW" | grep -cE '^shown: [0-9a-f]{64}$')" "0|Q1: which region?|1"
ok "…it carries the options"                 "$(grep -c '^2\. us-east-1, close to the users$' <<<"$SHOW")" 1
ok "…and edits no tracked file"              "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0
ok "…its hash is fold-answers.sh's"          "$(hashof "$SHOW")" "$(bash "$FOLD" --hash Q1 "$B/$TASK_REL" | sed -n 1p)"
H="$(hashof "$SHOW")"
edit "$B" 's/^1\. eu-central-1$/1. eu-central-1 and eu-west-1/'
OUT="$(run "$B" --shown "$H" Q1 1 2>"$TMP/shown.err")"; RC=$?
ok "option 1 widened after --show: exit 7"   "$RC" 7
ok "…nothing written or committed"           "$(openq "$B" | sed -n 1p),$(( $(git -C "$B" rev-list --count HEAD) - c0 - 1 ))" "Q1: which region?,0"
ok "…one reason line on stdout"              "$(wc -l <<<"$OUT" | tr -d ' '),$(grep -c 'changed since it was shown' <<<"$OUT")" "1,1"
ok "…the current block and its hash on stderr" "$(grep -c '^1\. eu-central-1 and eu-west-1$' "$TMP/shown.err"),$(tail -n1 "$TMP/shown.err" | grep -cE '^shown: [0-9a-f]{64}$')" "1,1"
ok "…a text answer is checked too"           "$(run "$B" --shown "$H" Q1 --text eu >/dev/null 2>&1; echo $?)" 7
H2="$(hashof "$(run "$B" --show Q1)")"
edit "$B" 's/^(open_questions: \[ "Q1: which region)\?/$1 for the data?/'
ok "the entry line edited after --show: exit 7" "$(run "$B" --shown "$H2" Q1 1 >/dev/null 2>&1; echo $?),$(openq "$B" | sed -n 1p)" "7,Q1: which region for the data?"
H3="$(hashof "$(run "$B" --show Q1)")"
echo x >> "$B/$TASK_REL"
ok "a mismatch is checked before the dirty doc" "$(run "$B" --shown "$H2" Q1 1 >/dev/null 2>&1; echo $?)" 7
git -C "$B" checkout -q -- "$TASK_REL"
OUT="$(run "$B" --shown "$H3" Q1 1 2>&1)"; RC=$?
ok "an unedited block records as before"     "$RC|$(lastans "$B" | sed 's/^.*· //')" "0|Q1: which region for the data? --- eu-central-1 and eu-west-1"
ok "a block that changed nothing keeps its hash" "$(bash "$FOLD" --hash Q2 "$B/$TASK_REL" | sed -n 1p | grep -cE '^[0-9a-f]{64}$')" 1
B="$(fixture wrap)"; W0="$(bash "$FOLD" --hash Q1 "$B/$TASK_REL" | sed -n 1p)"; J0="$(bash "$FOLD" --block Q1 "$B/$TASK_REL" | sed 's/, "hash": .*//')"
edit "$B" 's/^(2\. us-east-1, close to the users)$/$1\n   and to the backups/'
ok "a wrapped-option edit changes the hash"  "$( [ "$(bash "$FOLD" --hash Q1 "$B/$TASK_REL" | sed -n 1p)" != "$W0" ] && echo yes)" yes
ok "…though the --block options did not change" "$(bash "$FOLD" --block Q1 "$B/$TASK_REL" | sed 's/, "hash": .*//')" "$J0"
for a in "Q1 more" "Q1 later" "2"; do
  ok "--shown with '$a' is usage"             "$(run "$B" --shown "$W0" $a >/dev/null 2>&1; echo $?)" 2
done
ok "--shown with --grant is usage"           "$(run "$B" --grant --shown "$W0" Q1 go >/dev/null 2>&1; echo $?)" 2
ok "--shown with --note is usage"            "$(run "$B" --note --shown "$W0" Q1 go >/dev/null 2>&1; echo $?)" 2
ok "--shown that is not 64 hex is usage"     "$(run "$B" --shown abc Q1 1 >/dev/null 2>&1; echo $?)" 2
ok "--show with an answer is usage"          "$(run "$B" --show Q1 1 >/dev/null 2>&1; echo $?)" 2
ok "--show on no open Q<n> refuses"          "$(run "$B" --show Q7 >/dev/null 2>&1; echo $?)" 1

B="$(bfix shown-batch)"; c0="$(commits "$B")"
HQ2="$(bash "$FOLD" --hash Q2 "$B/$TASK_REL" | sed -n 1p)"; HQ1="$(bash "$FOLD" --hash Q1 "$B/$TASK_REL" | sed -n 1p)"
edit "$B" 's/^1\. eu-central-1$/1. eu-north-1/'
printf '%s\tQ1\t1\t%s\n%s\tQ2\tthree\t%s\n%s\tQ1\t8080\n' "$TASK_REL" "$HQ1" "$TASK_REL" "$HQ2" "$T2_REL" > "$TMP/shown.tsv"
OUT="$(cd "$B" && bash "$SH" --batch-file "$TMP/shown.tsv" 2>/dev/null)"; RC=$?
ok "a batch with a mismatched row: exit 7"   "$RC" 7
ok "…one stdout line per row"                "$(printf '%s\n' "$OUT" | tr '\t' '|')" "$(printf '%s|Q1|mismatch\n%s|Q2|ok\n%s|Q1|ok' "$TASK_REL" "$TASK_REL" "$T2_REL")"
ok "…the mismatched row alone is not written" "$(openq "$B"),$(lastans "$B" | sed 's/^.*· //')" "Q1: which region?,Q2: how many replicas? --- three"
ok "…the rest in one commit"                 "$(( $(commits "$B") - c0 - 1 )),$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "1,0"
B="$(bfix shown-refused)"; c0="$(commits "$B")"
HT2="$(bash "$FOLD" --hash Q1 "$B/$T2_REL" | sed -n 1p)"
perl -pi -e 's/which port\?/which port for the API?/' "$B/$T2_REL" && git -C "$B" commit -qam edit
printf '%s\tQ1\t9\n%s\tQ1\t8080\t%s\n%s\tQ2\tthree\n%s\tD1\tok\n' "$TASK_REL" "$T2_REL" "$HT2" "$TASK_REL" "$PROJ_REL" > "$TMP/mixed.tsv"
OUT="$(cd "$B" && bash "$SH" --batch-file "$TMP/mixed.tsv" 2>"$TMP/mixed.err")"; RC=$?
ok "a mismatch beside an out-of-range option: exit 7" "$RC" 7
ok "…one ok|mismatch|refused line per row"   "$(printf '%s\n' "$OUT" | tr '\t' '|')" "$(printf '%s|Q1|refused\n%s|Q1|mismatch\n%s|Q2|ok\n%s|D1|ok' "$TASK_REL" "$T2_REL" "$TASK_REL" "$PROJ_REL")"
ok "…the refused row's reason on stderr"     "$(grep -c 'refused, not written: line 1: .*has no option 9' "$TMP/mixed.err")" 1
ok "…the ok rows written in one commit, the others open" \
   "$(openq "$B" | tr '\n' '|')$(bash "$FOLD" --list "$B/$T2_REL" open_questions),$(dec "$B" | grep -c '^D1: .* --- ok$'),$(( $(commits "$B") - c0 - 1 ))" "Q1: which region?|Q1: which port for the API?,1,1"
printf '%s\tQ1\t9\n%s\tQ2\tthree\n' "$TASK_REL" "$TASK_REL" > "$TMP/nomis.tsv"
ok "with no mismatch, a refusal still refuses the whole batch" \
   "$(cd "$B" && bash "$SH" --batch-file "$TMP/nomis.tsv" >/dev/null 2>&1; echo $?),$(openq "$B" | tr '\n' '|')" "1,Q1: which region?|"
printf '%s\tD1\tok\t%s\n' "$PROJ_REL" "$HQ2" > "$TMP/dhash.tsv"
ok "a hash on a D<n> line is usage"          "$(cd "$B" && bash "$SH" --batch-file "$TMP/dhash.tsv" >/dev/null 2>&1; echo $?)" 2

echo
echo "== --no-publish: every mode writes and stops — no commit, no push, no marker, no rebuild =="
np() { # <name> <args...> — exit, commits, pushes, the tick marker, AWAITING rebuilds traced through every child, dirty paths
  local b="$TMP/np-$1" c0 p0 rc; shift
  c0="$(commits "$b")"; p0="$(pushes "$b")"
  (cd "$b" && env SHELLOPTS=xtrace bash "$SH" --no-publish "$@" >/dev/null 2>"$TMP/np.trace"); rc=$?
  echo "$rc,$(( $(commits "$b") - c0 )),$(( $(pushes "$b") - p0 )),$([ -e "$b/.loopd/.tick-cost/.tick-wanted" ] && echo marked || echo none),$(grep -cE '^\++ (rerender_awaiting|rr_build) ' "$TMP/np.trace"),$(git -C "$b" status --porcelain -uno | awk '{print $2}' | paste -sd' ' -)"
}
bfix np-opt >/dev/null
ok "an option: written, not published"         "$(np opt "$TASK_REL" Q1 2)|$(openq "$TMP/np-opt" | grep -c '^Q1:')" "0,0,0,none,0,$TASK_REL|0"
bfix np-text >/dev/null
ok "--text"                                    "$(np text "$TASK_REL" Q2 --text three)" "0,0,0,none,0,$TASK_REL"
bfix np-dec >/dev/null
ok "a decision"                                "$(np dec "$PROJ_REL" D1 ok)|$(dec "$TMP/np-dec" | grep -c '^D1: .* --- ok$')" "0,0,0,none,0,$PROJ_REL|1"
bfix np-range >/dev/null
ok "a decision range"                          "$(np range "$PROJ_REL" D1-D5 ok)|$(dec "$TMP/np-range" | grep -c ' --- ok$')" "0,0,0,none,0,$PROJ_REL|4"
bfix np-batch >/dev/null
printf '%s\tQ1\t2\n%s\tQ1\t8080\n%s\tD1\tok\n' "$TASK_REL" "$T2_REL" "$PROJ_REL" > "$TMP/np.tsv"
ok "--batch-file"                              "$(np batch --batch-file "$TMP/np.tsv")" "0,0,0,none,0,$PROJ_REL $TASK_REL $T2_REL"
bfix np-grant >/dev/null
ok "--grant, through unblock.sh"               "$(np grant --grant "$TASK_REL" wait for CI)|$(grep -c ': grant — (at draft) wait for CI$' "$TMP/np-grant/$TASK_REL")" "0,0,0,none,0,$TASK_REL|1"
bfix np-note >/dev/null
ok "--note, through unblock.sh"                "$(np note --note "$TASK_REL" lost auth)|$(grep -c ': note — (main session, at draft) lost auth$' "$TMP/np-note/$TASK_REL")" "0,0,0,none,0,$TASK_REL|1"
bfix np-unb >/dev/null
printf -- '---\ntype: Task\ntitle: "Y"\nstatus: blocked\nopen_questions: [ ]\nanswered_questions: [ ]\n---\n' > "$TMP/np-unb/$T2_REL"
git -C "$TMP/np-unb" commit -qam blocked && git -C "$TMP/np-unb" push -q origin main
ok "an unblock decision, through unblock.sh"   "$(np unb "$T2_REL" ship it)|$(sed -n 's/^status: //p' "$TMP/np-unb/$T2_REL")" "0,0,0,none,0,$T2_REL|ready"
bfix np-later >/dev/null
ok "later: no tracked change either way"       "$(np later "$TASK_REL" Q1 later)" "0,0,0,none,0,"
ok "the trace can see a rebuild: a published answer shows one" \
   "$( (cd "$TMP/np-later" && env SHELLOPTS=xtrace bash "$SH" "$TASK_REL" Q1 2 >/dev/null 2>"$TMP/np.trace"); grep -cE '^\++ rerender_awaiting ' "$TMP/np.trace")" 1

echo
echo "== --queue: a D<n> under a live tick waits for the next one; every other lock and the bare call refuse as before =="
WQ="$REPO/plugin/scripts/web-queue.sh"; LOCK="$REPO/plugin/scripts/tick-lock.sh"
live() { bash "$LOCK" acquire --instance "$1" --claimant tick-T >/dev/null 2>&1; }
entry() { python3 -c 'import json,sys; e=[json.loads(l) for l in open(sys.argv[1])][-1]; print("|".join(str(e.get(k)) for k in sys.argv[2:]))' "$1/$AB_QUEUE" "${@:2}"; }
waiting() { bash "$WQ" pending --instance "$1"; }
still() { echo "$(same "$1" "$TMP/q.before"),$(( $(commits "$1") - c0 ))"; }
B="$(bfix queue)"; c0="$(commits "$B")"; snap "$B" "$TMP/q.before"; live "$B"
H1="$(bash "$FOLD" --hash D1 "$B/$PROJ_REL" | sed -n 1p)"
OUT="$(prun "$B" D1 ok 2>&1)"; RC=$?
ok "without --queue a live tick refuses it"    "$RC,$(waiting "$B"),$(still "$B")" "1,0,yes,0"
OUT="$(cd "$TMP" && bash "$SH" --queue "$B/$PROJ_REL" D1 ok 2>&1)"; RC=$?
ok "--queue D1 ok, from any cwd: exit 0, one line" "$RC|$OUT" "0|queued: the next tick applies it"
ok "…one ok entry with the block's hash and this clone's login" "$(waiting "$B")|$(entry "$B" type task q shown from)" "1|ok|$PROJ_REL|D1|$H1|example-user-007"
ok "…no document changed, nothing committed"   "$(still "$B")" "yes,0"
printf 'line one\nline "two" \\ é' > "$TMP/over.txt"
OUT="$(cd "$B" && bash "$SH" --queue "$PROJ_REL" D4 --text-file "$TMP/over.txt" 2>&1)"; RC=$?
ok "an overturn queues as its own type, its words whole" "$RC|$OUT|$(entry "$B" type q text)" '0|queued: the next tick applies it|overturn|D4|line one line "two" \ é'
ok "…no document changed"                      "$(still "$B")" "yes,0"
n="$(waiting "$B")"
python3 -c 'print("é" * 2000, end="")' > "$TMP/max.txt"
ok "2000 characters queue"                     "$(cd "$B" && bash "$SH" --queue "$PROJ_REL" D5 --text-file "$TMP/max.txt" 2>&1)|$(entry "$B" text | tr -d '\n' | python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode()))')" "queued: the next tick applies it|2000"
n=$((n + 1))
for len in 2001 200000; do
  python3 -c 'import sys; print("x" * int(sys.argv[1]), end="")' "$len" > "$TMP/long.txt"
  OUT="$(cd "$B" && bash "$SH" --queue "$PROJ_REL" D5 --text-file "$TMP/long.txt" 2>&1)"; RC=$?
  ok "$len characters: exit 1, the limit named, nothing queued" "$RC|$OUT|$(( $(waiting "$B") - n ))" "1|D5 on p was not queued: text is longer than 2000 characters.|0"
done
qrc() { (cd "$B" && bash "$SH" --queue "$@" >/dev/null 2>&1; echo "$?,$(( $(waiting "$B") - n ))"); }
ok "an ok-like overturn: exit 3, not queued"   "$(qrc "$PROJ_REL" D1 --text "OK, fine")" "3,0"
ok "an overturn holding ' --- ': exit 3, not queued" "$(qrc "$PROJ_REL" D1 --text "a --- b")" "3,0"
ok "an answered, an acknowledged and an absent D<n>: exit 1, not queued" "$(qrc "$PROJ_REL" D2 ok)|$(qrc "$PROJ_REL" D3 ok)|$(qrc "$PROJ_REL" D8 ok)" "1,0|1,0|1,0"
ok "a stale --shown: exit 7, not queued"       "$(qrc --shown "$(printf 'a%.0s' $(seq 1 64))" "$PROJ_REL" D1 ok)" "7,0"
ok "--queue on a Q<n>, a range, --claimant or no label is usage" "$(qrc "$TASK_REL" Q1 1)|$(qrc "$PROJ_REL" D1-D5 ok)|$(qrc --claimant tick-T "$PROJ_REL" D1 ok)|$(qrc --grant "$TASK_REL" go)" "2,0|2,0|2,0|2,0"
ok "under that live tick a Q<n>, --note and --grant record at once" \
   "$(run "$B" Q1 1 >/dev/null 2>&1; echo $?)$(cd "$B" && bash "$SH" --note "$TASK_REL" lost auth >/dev/null 2>&1; echo $?)$(cd "$B" && bash "$SH" --grant "$TASK_REL" wait for CI >/dev/null 2>&1; echo $?)|$(lastans "$B" | sed 's/^.*· //')|$(grep -cE ': (note|grant) — ' "$B/$TASK_REL")|$(( $(commits "$B") - c0 ))" "000|Q1: which region? --- eu-central-1|2|3"
B="$(bfix queue-free)"; c0="$(commits "$B")"
OUT="$(cd "$B" && bash "$SH" --queue "$PROJ_REL" D1 ok 2>&1)"; RC=$?
ok "no lock: --queue records at once"          "$RC,$(dec "$B" | grep -c '^D1: .* --- ok$'),$(( $(commits "$B") - c0 )),$(waiting "$B")" "0,1,1,0"
for lk in unreadable closed; do
  B="$(bfix "queue-$lk")"; mkdir -p "$B/$AB_DIR"
  if [ "$lk" = closed ]; then
    printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$FID" > "$B/$AB_LEDGER"
    git -C "$B" add -f -- "$AB_LEDGER" && git -C "$B" commit -qm ledger
    bash "$LOCK" acquire --instance "$B" --claimant "$FID" >/dev/null 2>&1
    printf 'session: 00000000-0000-4000-8000-000000000000\n' >> "$B/$AB_LOCK"
  else : > "$B/$AB_LOCK"; fi
  c0="$(commits "$B")"; snap "$B" "$TMP/q.before"
  OUT="$(cd "$B" && bash "$SH" --queue "$PROJ_REL" D1 --text no 2>&1)"; RC=$?
  ok "a lock that is $lk: --queue refuses, nothing queued" "$RC,$(waiting "$B"),$(still "$B"),$(grep -c '^Reap it with: ' <<<"$OUT")" "1,0,yes,0,$([ "$lk" = closed ] && echo 1 || echo 0)"
done
if command -v jq >/dev/null 2>&1; then
  ok "the hook refuses an agent's --queue, not the main thread's" "$(hook "bash $SH --queue $PROJ_REL D1 ok")|$(hook "bash $SH --queue $PROJ_REL D1 ok" main)" "deny|"
fi

echo
echo "== THE SKILL routes arguments to the script =="
ok "the skill may run answer.sh"             "$(grep -c 'scripts/answer.sh' "$SKILL" | awk '{print ($1>0)?"yes":"no"}')" yes
ok "…and stays human-invoked only"           "$(grep -c '^disable-model-invocation: true' "$SKILL" | tr -d ' ')" 1
STEP0="$(awk '/^0\. /{ p = 1 } /^1\. /{ p = 0 } p' "$SKILL" | tr -s '\n ' '  ')"
ok "step 0 stops no answer on a tick and reads no lock" "$(grep -c 'A running tick stops no answer' <<<"$STEP0")|$(grep -cE 'tick-lock|and stop\.' <<<"$STEP0")|$(grep -c 'tick-lock\.sh' "$SKILL")" "1|0|0"
ok "…Q<n>, --note and --grant go straight to answer.sh, only D<n> queues" "$(grep -cF 'a `Q<n>` answer, `--note` and `--grant` go straight to `answer.sh`, which records them under a held lock; only a `D<n>` takes `--queue`.' <<<"$STEP0")" 1
ok "…and all four D<n> commands pass --queue" "$(grep -o 'answer\.sh [^`]*<project.md> D<n> [^`]*`' "$SKILL" | grep -c -- '--queue')|$(grep -o 'answer\.sh [^`]*<project.md> D<n> [^`]*`' "$SKILL" | grep -vc -- '--queue')" "4|0"

echo
echo "== --not-before: sets, replaces or clears a research task's not_before: (loopd-core task-078, D417) =="
B="$(fixture nb)"
python3 -c 'import sys; p = sys.argv[1]; s = open(p).read().replace("status: draft\n", "status: ready\nkind: research\n", 1); open(p, "w").write(s)' "$B/$TASK_REL"
git -C "$B" commit -qam research && git -C "$B" push -q origin main
nbof() { sed -n 's/^not_before: //p' "$B/$TASK_REL"; }
ok "a date: exit 0, written, committed as the human and pushed" \
   "$(run "$B" --not-before 2026-12-23 >/dev/null 2>&1; echo $?)|$(nbof)|$(git -C "$B.git" log -1 --format='%an|%s' main)" \
   "0|2026-12-23|Example Human|docs: set not_before 2026-12-23 on task-001-x"
ok "…a second date replaces it, one key" "$(run "$B" --not-before 2027-01-04 >/dev/null 2>&1; echo $?)|$(nbof)|$(grep -c '^not_before:' "$B/$TASK_REL")" "0|2027-01-04|1"
ok "…the same date again: exit 0, no commit" "$(git -C "$B" rev-parse HEAD)|$(run "$B" --not-before 2027-01-04 >/dev/null 2>&1; echo $?)" "$(git -C "$B" rev-parse HEAD)|0"
ok "…a past date is a date: written, so the row shows at once" "$(run "$B" --not-before 2020-01-01 >/dev/null 2>&1; echo $?)|$(nbof)" "0|2020-01-01"
ok "…none clears it" "$(run "$B" --not-before none >/dev/null 2>&1; echo $?)|$(grep -c '^not_before:' "$B/$TASK_REL")|$(git -C "$B.git" log -1 --format=%s main)" "0|0|docs: clear not_before on task-001-x"
run "$B" --not-before 2027-02-01 >/dev/null 2>&1; H="$(git -C "$B" rev-parse HEAD)"; cp "$B/$TASK_REL" "$TMP/nb.before"
for bad in 2026-13-01 2026-12-32 2026-00-10 26-12-23 tomorrow; do
  ok "a malformed date ($bad): exit 1, nothing written or committed" \
     "$(run "$B" --not-before "$bad" >/dev/null 2>&1; echo $?)|$(cmp -s "$TMP/nb.before" "$B/$TASK_REL" && echo same)|$(git -C "$B" rev-parse HEAD)" "1|same|$H"
done
python3 -c 'import sys; p = sys.argv[1]; s = open(p).read().replace("kind: research\n", "kind: build\n", 1); open(p, "w").write(s)' "$B/$TASK_REL"
git -C "$B" commit -qam build; H="$(git -C "$B" rev-parse HEAD)"; cp "$B/$TASK_REL" "$TMP/nb.before"
ok "a build task: exit 1, nothing written or committed" \
   "$(run "$B" --not-before 2027-03-01 >/dev/null 2>&1; echo $?)|$(cmp -s "$TMP/nb.before" "$B/$TASK_REL" && echo same)|$(git -C "$B" rev-parse HEAD)" "1|same|$H"
python3 -c 'import sys; p = sys.argv[1]; s = open(p).read().replace("kind: build\n", "", 1); open(p, "w").write(s)' "$B/$TASK_REL"
printf -- '---\ntype: Project\ntitle: "P"\nkind: research\nstatus: active\n---\n' > "$B/projects/p/project.md"
python3 -c 'import sys; p = sys.argv[1]; s = open(p).read().replace("status: ready\n", "status: in-progress\n", 1); open(p, "w").write(s)' "$B/$TASK_REL"
git -C "$B" add -A && git -C "$B" commit -qm in-progress
ok "research by its project's kind, in-progress: written" "$(run "$B" --not-before 2027-03-01 >/dev/null 2>&1; echo $?)|$(nbof)" "0|2027-03-01"
mkdir -p "$B/$AB_DIR" && : > "$B/$AB_LOCK"
ok "under a tick lock: recorded at once" "$(run "$B" --not-before 2027-03-02 >/dev/null 2>&1; echo $?)|$(nbof)" "0|2027-03-02"
rm -f "$B/$AB_LOCK"
printf 'x\n' >> "$B/$TASK_REL"; cp "$B/$TASK_REL" "$TMP/nb.before"
ok "a dirty document: exit 3, nothing written" "$(run "$B" --not-before 2027-03-03 >/dev/null 2>&1; echo $?)|$(cmp -s "$TMP/nb.before" "$B/$TASK_REL" && echo same)" "3|same"
ok "--help names --not-before" "$(bash "$SH" --help 2>&1 | grep -c -- '--not-before <task-doc> <YYYY-MM-DD | none>')" 1
ok "two values, or a Q<n>, is usage" "$(run "$B" --not-before 2027-03-01 2027-03-02 >/dev/null 2>&1; echo $?)|$(run "$B" --not-before Q1 2027-03-01 >/dev/null 2>&1; echo $?)" "2|2"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
