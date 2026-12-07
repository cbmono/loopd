#!/usr/bin/env bash
# promote.sh — several drafts to `ready` in ONE commit authored as the human, pushed once, with
# AWAITING.md rendered once for the batch; any task that is not a clean, specified draft refuses
# the whole call and nothing is written. Reasoning: session-friction/task-002.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "promote.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/promote-test.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

mkdir -p "$TMP/plugin" "$TMP/bin"
cp -R "$REPO/plugin/scripts" "$REPO/plugin/data" "$TMP/plugin/"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/render.log"\n' "$TMP" > "$TMP/plugin/scripts/build-awaiting.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/gh.log"\nexit 1\n' "$TMP" > "$TMP/bin/gh"
chmod +x "$TMP/plugin/scripts/build-awaiting.sh" "$TMP/bin/gh"
SH="$TMP/plugin/scripts/promote.sh"
STAMP="$TMP/plugin/scripts/decision-stamp.sh"

task() { # <path> <status> <criteria> <open_questions>
  mkdir -p "$(dirname "$1")"
  printf -- '---\ntype: Task\ntitle: "T"\nkind: build\nstatus: %s\nacceptance_criteria: %s\nopen_questions: %s\nanswered_questions: [ ]\n---\n\n# Context\n\nbody\n' "$2" "$3" "$4" > "$1"
}
fixture() { # <name> — a bundle clone of a bare remote: p/task-001, p/task-002, q/task-001 drafts, plus the refusal shapes
  local b="$TMP/$1"
  git init -q --bare "$b.git"
  git init -q -b main "$b"
  git -C "$b" config user.name "Example Human"; git -C "$b" config user.email t@example.com
  printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "u7@example.com" } }\n' > "$b/instance.config.json"
  printf '/.loopd/\n' > "$b/.gitignore"
  task "$b/projects/p/tasks/task-001-a.md" draft '[ "c1", "c2" ]' '[ ]'
  task "$b/projects/p/tasks/task-002-b.md" draft '[ "c" ]' '[ ]'
  task "$b/projects/q/tasks/task-001-c.md" draft '[ "c" ]' '[ ]'
  task "$b/projects/p/tasks/task-003-ready.md" ready '[ "c" ]' '[ ]'
  task "$b/projects/p/tasks/task-004-blocked.md" blocked '[ "c" ]' '[ ]'
  task "$b/projects/p/tasks/task-005-nocrit.md" draft '[ ]' '[ ]'
  task "$b/projects/p/tasks/task-006-openq.md" draft '[ "c" ]' '[ "Q1: which region?" ]'
  task "$b/projects/p/tasks/task-007-unfolded.md" draft '[ "c" ]' '[ "Q1: which region? --- eu" ]'
  task "$b/projects/p/tasks/task-008-dirty.md" draft '[ "c" ]' '[ ]'
  task "$b/projects/p/tasks/task-009-quoted.md" '"draft"' '[ "c" ]' '[ ]'
  git -C "$b" add -A && git -C "$b" commit -qm init
  git -C "$b" remote add origin "$b.git"
  git -C "$b" push -q -u origin main
  echo "$b"
}
st() { awk '/^status:/{print $2; exit}' "$1"; }
run() { local b="$1"; shift; (cd "$b" && PATH="$TMP/bin:$PATH" bash "$SH" "$@"); }

echo "== THREE DRAFTS, TWO PROJECTS: one commit as the human, one push, one render =="
B="$(fixture ok)"; rm -f "$TMP/render.log" "$TMP/gh.log"
BEFORE="$(git -C "$B" rev-parse HEAD)"
A=projects/p/tasks/task-001-a.md; Bt=projects/p/tasks/task-002-b.md; C=projects/q/tasks/task-001-c.md
OUT="$(run "$B" "$A" "$Bt" "$C" 2>&1)"; RC=$?
ok "it exits 0"                                   "$RC" 0
ok "every named draft is ready"                   "$(st "$B/$A") $(st "$B/$Bt") $(st "$B/$C")" "ready ready ready"
ok "exactly one commit was made"                  "$(git -C "$B" rev-list --count "$BEFORE..HEAD")" 1
ok "…authored as the human, via people"           "$(git -C "$B" log -1 --format='%an <%ae>')" "Example Human <u7@example.com>"
ok "…naming the three tasks"                      "$(git -C "$B" log -1 --format=%s)" "docs: promote task-001-a, task-002-b, task-001-c to ready"
ok "…and it reached the remote"                   "$(git -C "$B.git" rev-parse main)" "$(git -C "$B" rev-parse HEAD)"
ok "the commit changes the status line only"      "$(git -C "$B" show --format= -U0 HEAD | grep -E '^[-+][^-+]' | LC_ALL=C sort | uniq -c | awk '{$1=$1; print}' | paste -sd'|' -)" "3 +status: ready|3 -status: draft"
ok "…and no other file"                           "$(git -C "$B" show --format= --name-only HEAD | LC_ALL=C sort | paste -sd' ' -)" "$A $Bt $C"
ok "AWAITING.md rendered once for the batch"      "$(grep -c . "$TMP/render.log" 2>/dev/null)" 1
ok "…touching all three"                          "$(grep -o -- '--touched [^ ]*' "$TMP/render.log" | wc -l | tr -d ' ')" 3
WHEN="$(TZ=UTC git -C "$B" log -1 --format=%ad --date=format-local:%Y-%m-%dT%H:%M:%SZ)"
for t in "$A" "$Bt" "$C"; do
  ok "decision-stamp --promotion $(basename "$t" .md)" "$(bash "$STAMP" --instance "$B" --promotion "$B/$t")" "promoted $WHEN by example-user-007"
done
ok "nothing was merged: no gh call"               "$([ -e "$TMP/gh.log" ] && echo called || echo none)" none
ok "the work tree is clean"                       "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0

echo
echo "== A QUOTED status: \"draft\" is promoted and rendered like a bare one =="
B="$(fixture quoted)"; rm -f "$TMP/render.log"; Q=projects/p/tasks/task-009-quoted.md
ok "it exits 0, status ready"                     "$(run "$B" "$Q" >/dev/null 2>&1; echo $?)|$(st "$B/$Q")" "0|ready"
ok "…and AWAITING.md is rendered for it"          "$(grep -c -- "--touched .*/$Q" "$TMP/render.log" 2>/dev/null)" 1

echo
echo "== ALL OR NOTHING: one bad task refuses the call, names it, writes nothing =="
B="$(fixture refuse)"
printf '\nhand edit\n' >> "$B/projects/p/tasks/task-008-dirty.md"
HEAD0="$(git -C "$B" rev-parse HEAD)"
for bad in task-003-ready:"status is ready, not draft" task-004-blocked:"status is blocked, not draft" \
           task-005-nocrit:"acceptance_criteria is empty" task-006-openq:"open_questions is not empty" \
           task-007-unfolded:"open_questions is not empty" task-008-dirty:"has uncommitted changes"; do
  t="${bad%%:*}"; why="${bad#*:}"; rm -f "$TMP/render.log"
  OUT="$(run "$B" "$A" "projects/p/tasks/$t.md" 2>&1)"; RC=$?
  ok "$t: exit 1"                                 "$RC" 1
  ok "…names the task and why"                    "$(grep -cxF "$t: $why" <<<"$OUT")" 1
  ok "…the good draft beside it stays draft"      "$(st "$B/$A")" draft
  ok "…no commit, no render"                      "$(git -C "$B" rev-parse HEAD)|$([ -e "$TMP/render.log" ] && echo rendered || echo none)" "$HEAD0|none"
done
ok "a missing document refuses too"               "$(run "$B" "$A" projects/p/tasks/nope.md >/dev/null 2>&1; echo $?)" 1
ok "only the hand-edited doc is dirty"            "$(git -C "$B" status --porcelain | awk '{print $2}')" projects/p/tasks/task-008-dirty.md
ok "no argument is usage, exit 2"                 "$(run "$B" >/dev/null 2>&1; echo $?)" 2

echo
echo "== --no-publish: the status lines are written and nothing is committed, pushed or rendered =="
B="$(fixture nopub)"; rm -f "$TMP/render.log"; HEAD0="$(git -C "$B" rev-parse HEAD)"
OUT="$(run "$B" --no-publish "$A" "$Bt" 2>&1)"; RC=$?
ok "it exits 0 and says so"                       "$RC|$OUT" "0|promoted task-001-a, task-002-b, not committed (--no-publish)"
ok "both drafts read ready in the work tree"      "$(st "$B/$A") $(st "$B/$Bt")" "ready ready"
ok "…uncommitted, and nothing else is"            "$(git -C "$B" status --porcelain | paste -sd'|' -)" " M $A| M $Bt"
ok "no commit, no push, no render"                "$(git -C "$B" rev-parse HEAD)|$(git -C "$B.git" rev-parse main)|$([ -e "$TMP/render.log" ] && echo rendered || echo none)" "$HEAD0|$HEAD0|none"
git -C "$B" checkout -q -- "$A" "$Bt"
ok "a refusal under --no-publish writes nothing"  "$(run "$B" --no-publish "$A" projects/p/tasks/task-003-ready.md >/dev/null 2>&1; echo $?)|$(st "$B/$A")|$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "1|draft|0"
ok "--no-publish with no task is usage, exit 2"   "$(run "$B" --no-publish >/dev/null 2>&1; echo $?)" 2

echo
echo "== NO UPSTREAM: committed, not pushed, exit 0 =="
B="$(fixture local)"; git -C "$B" branch -q --unset-upstream
OUT="$(run "$B" "$A" 2>&1)"; RC=$?
ok "it exits 0 and says so"                       "$RC|$(tail -n1 <<<"$OUT")" "0|committed; no upstream, so not pushed"
ok "…the remote is untouched"                     "$(git -C "$B.git" log -1 --format=%s main)" init

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
