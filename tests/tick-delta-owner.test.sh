#!/usr/bin/env bash
#
# tick-delta-owner.test.sh — ownership in the tick's walk, on two clones of one origin (task-004, slice 004a):
# 1. tick-delta.sh drops an in-flight task owner-gate.sh calls not `mine`: a `theirs` line, no session, PR,
#    hold or `unmonitored` fact, no reclaim or close owed, no step 4-6, and `check` reads IDLE. Each fact
#    is first shown present while the same work is this clone's; an unresolvable owner is a DELTA.
#    task-008: every owed line of another owner's project is dropped, its tasks still named; a held-dep
#    line; `coverOwners` opens them and a covered in-flight task's PR, never its session.
#    004b: reclaim-worktree.sh, step4-hold.sh, rebase-pr.sh and the `owner-gate.sh --write` seam refuse their
#    task, and none of their task documents changes.
# 2. `check` reads IDLE with origin ahead by tick-ledger files only, DELTA once a task document moves.
# 3. tick-idle.sh fast-forwards to those commits before its own line, so its push lands; origin ahead by
#    more, or a history that cannot fast-forward, is exit 1 with nothing written.
# Stubs: `claude`, `gh`; `mk` from session-sweep-bounds.test.sh, `prj` from tick-delta-inflight.test.sh.
# Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"; TD="$S/tick-delta.sh"; TI="$S/tick-idle.sh"; MKSRC="$REPO/tests/session-sweep-bounds.test.sh"
PRJSRC="$REPO/tests/tick-delta-inflight.test.sh"
for f in "$TD" "$TI" "$S/owner-gate.sh" "$S/step4-hold.sh" "$MKSRC" "$PRJSRC"; do [ -f "$f" ] || { echo "tick-delta-owner.test: $f not found" >&2; exit 2; }; done
for t in python3 jq git; do command -v "$t" >/dev/null 2>&1 || { echo "tick-delta-owner.test: $t required" >&2; exit 2; }; done
. "$S/bundle-paths.sh" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/td-owner.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-70s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@example.com \
          -c user.name=Test -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=t@example.com

eval "$(sed -n '/^mk() {$/,/^}$/p' "$MKSRC")"
eval "$(sed -n '/^prj() {$/,/^}$/p' "$PRJSRC")"
declare -F mk >/dev/null && declare -F prj >/dev/null || { echo "tick-delta-owner.test: no mk() in $MKSRC or prj() in $PRJSRC" >&2; exit 2; }

ME=example-user-007; THEM=example-user-008
LIVE=$$
A="$TMP/a"; C="$TMP/b"; O="$TMP/origin.git"; WT="$TMP/wt"; B="$A"
URL=https://github.com/example-org/example-repo/pull
SHARD="$AB_LEDGER_DIR/2026-12.md"
u() { printf '%s-0000-4000-8000-000000000000' "$1"; }
mkdir -p "$A/projects/pa/tasks" "$A/projects/pb/tasks" "$A/projects/pc/tasks" "$A/$AB_LEDGER_DIR" \
         "$WT/task-002-done" "$TMP/cfg/projects/p" "$TMP/bin" "$TMP/gh"
printf '{ "worktreeRoot": "%s", "maxBgRoundMinutes": 240, "maxIdleMinutes": 120, "defaultOwner": "%s", "closeAfterDays": 0 }\n' \
  "$WT" "$ME" > "$A/instance.config.json"
printf '/%s\ninstance.config.local.json\n' "$AB_STATE_DIR" > "$A/.gitignore"
: > "$A/$SHARD"
project() { printf -- '---\ntype: Project\nstatus: active\n%s---\n' "${2:+owner: $2
}" > "$A/projects/$1/project.md"; }
task() { # <project/name> <status> <session-short|-> <pr-n|-> [extra frontmatter line]
  { printf -- '---\ntype: Task\nkind: build\nstatus: %s\nworktree: %s/%s\n' "$2" "$WT" "${1##*/}"
    [ "$3" = - ] || printf 'session: %s\n' "$(u "$3")"
    [ "$4" = - ] && printf 'pr: []\n' || printf 'pr: ["%s/%s"]\n' "$URL" "$4"
    [ -z "${5:-}" ] || printf '%s\n' "$5"
    printf -- '---\n'; } > "$A/projects/$1.md"
}
owners() { # <owner of pb and pc, or empty for this clone's>
  project pa; project pb "$1"; project pc "$1"
  GIT -C "$A" add -A && GIT -C "$A" commit -q --allow-empty -m "owners: ${1:-mine}"
}
task pa/tasks/task-001-own in-progress a1a10001 1
task pb/tasks/task-001-run in-progress b2b20002 2
task pb/tasks/task-002-done "done" - -
task pc/tasks/task-001-shut "done" - -
rmdir "$WT/task-002-done" && mkdir -p "$WT/task-002-done"
sed -i.bak 's|^worktree: .*|worktree: '"$TMP"'/none|' "$A/projects/pc/tasks/task-001-shut.md" && rm -f "$A/projects/pc/tasks/task-001-shut.md.bak"
GIT init -q --bare -b main "$O"; GIT init -q -b main "$A"; project pa; project pb; project pc
GIT -C "$A" config user.email t@example.com; GIT -C "$A" config user.name Test
GIT -C "$A" add -A && GIT -C "$A" commit -qm init && GIT -C "$A" remote add origin "$O" && GIT -C "$A" push -q origin main
printf '{ "ownerGithubUser": "%s" }\n' "$ME" > "$A/instance.config.local.json"

cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS"
case "${1:-}" in agents) cat "$FIXTURE" ;; *) exit 1 ;; esac
STUB
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$CALLS"
[ "${1:-} ${2:-}" = "pr view" ] && { printf '{"state":"OPEN","baseRefName":"main","headRefName":"b","headRefOid":"abc","isCrossRepository":false,"mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","url":"https://github.com/example-org/example-repo/pull/%s"}\n' "$3"; exit 0; }
n=""; filter="."
while [ $# -gt 0 ]; do
  case "$1" in -F) case "$2" in n=*) n="${2#n=}" ;; esac; shift 2 ;; --jq) filter="$2"; shift 2 ;; *) shift ;; esac
done
jq -r "$filter" "$GHDIR/$n"
STUB
chmod +x "$TMP/bin/claude" "$TMP/bin/gh"
export FIXTURE="$TMP/rows.json" CALLS="$TMP/calls" GHDIR="$TMP/gh" CLAUDE_CONFIG_DIR="$TMP/cfg"
export CLAUDE_CODE_SESSION_ID="$(u 5e1f0001)" PATH="$TMP/bin:$PATH"
prj 1; prj 2
printf 'a1a10001 %s/task-001-own working busy background 2 1 30\n' "$WT" > "$TMP/spec"; mk "$TMP/spec"

run() { : > "$CALLS"; local out rc; out="$(bash "$TD" check --instance "$A" 2>&1)"; rc=$?
        printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out" | cut -c1-12)"; }
rec() { rm -rf "$A/$AB_TICK_START"; bash "$TD" digest --instance "$A" >/dev/null 2>&1; bash "$TD" record --instance "$A" >/dev/null 2>&1; }
dig() { rm -rf "$A/$AB_TICK_START"; bash "$TD" digest --instance "$A" 2>/dev/null; }
n() { grep -c -- "$1" <<<"$D" | tr -d ' '; }
RUN=projects/pb/tasks/task-001-run.md

echo "== CONTROL: the same work, while it is this clone's, owes every fact =="
owners ""; rec; D="$(dig)"
ok "the task prints as a task line" "$(n "^task $RUN ")" 1
ok "its gone session is unmonitored" "$(n "^unmonitored $RUN ")" 1
ok "its PR is read" "$(n "^pr $URL/2 ")" 1
ok "a done task's worktree owes a reclaim" "$(n '^reclaim owed projects/pb/tasks/task-002-done.md')" 1
ok "an all-terminal project is close due" "$(n '^close due projects/pc/project.md')" 1
ok "steps 4, 5 and 6 are named" "$(grep '^steps:' <<<"$D" | grep -oE 'step-[456]' | tr '\n' ' ')" "step-4 step-5 step-6 "
ok "check is a DELTA, the reclaim owed first while the gone line defers (D2)" "$(run)" "rc:1 DELTA: a don"

echo "== another owner's in-flight task is dropped from the walk =="
owners "$THEM"; rec; D="$(dig)"
ok "it prints as a theirs line naming its owner" "$(n "^theirs $RUN in-progress $THEM\$")" 1
ok "no task line for it" "$(n "^task $RUN ")" 0
ok "no unmonitored line" "$(n '^unmonitored ')" 0
ok "no PR line for its PR" "$(n "^pr $URL/2 ")" 0
ok "this clone's own PR is still read" "$(n "^pr $URL/1 ")" 1
ok "no reclaim owed on the other owner's done task" "$(n '^reclaim owed ')" 0
ok "no close due on the other owner's project" "$(n '^close due ')" 0
ok "none of steps 4, 5 and 6 is named" "$(grep '^steps:' <<<"$D" | grep -coE 'step-[456]' | tr -d ' ')" 0
ok "check reads IDLE" "$(run)" "rc:0 IDLE: finger"
ok "…with one PR read, this clone's" "$(grep -c '^gh api graphql' "$CALLS" | tr -d ' ')" 1
ok "…and no session line for the other owner's session" "$(grep -c "$(u b2b20002)" "$A/$AB_STATE_DIR" | tr -d ' ')" 0
bash "$S/step4-hold.sh" set unread example-org/example-repo#1 --instance "$A" >/dev/null 2>&1
ok "control: a due hold on this clone's PR is a DELTA" "$(bash "$TD" check --instance "$A" 2>&1 | grep -c 'step4-hold.sh marks' | tr -d ' ')" 1
bash "$S/step4-hold.sh" clear unread example-org/example-repo#1 --instance "$A" >/dev/null 2>&1
bash "$S/step4-hold.sh" set unread example-org/example-repo#2 --instance "$A" >/dev/null 2>&1
ok "a due hold on the other owner's PR is still IDLE" "$(run)" "rc:0 IDLE: finger"

printf 'type: Project\nstatus: active\n' > "$A/projects/pb/project.md"; GIT -C "$A" commit -qam "pb: no frontmatter fences"
ok "an owner task-owner.sh cannot resolve is a DELTA, never IDLE" "$(run)" "rc:1 DELTA: proje"
ok "…naming the project, which decides its tasks first" "$(bash "$TD" check --instance "$A" 2>&1 | grep -c "^DELTA: projects/pb/project.md has an owner task-owner.sh cannot resolve" | tr -d ' ')" 1
ok "…and the digest still answers, with no fact for it" "$(dig | grep -cE "^(theirs $RUN in-progress -|unresolved-owner $RUN)\$" | tr -d ' ')" 2
project pb "$THEM"; GIT -C "$A" commit -qam "pb: restored"

echo "== task-008: another owner's project is read-only, its owed lines dropped =="
pd() { # <owner or empty>
  printf -- '---\ntype: Project\nstatus: active\n%sdecisions:\n  - "D1: pick one --- ok"\n---\n' "${1:+owner: $1
}" > "$A/projects/pd/project.md"
  project pe "$1"; project pf "$1"
  GIT -C "$A" add -A && GIT -C "$A" commit -qm "pd: ${1:-mine}"
}
mkdir -p "$A/projects/pd/tasks"
printf -- '---\ntype: Task\nstatus: draft\n---\n' > "$A/projects/pd/tasks/task-001-raw.md"
printf -- '---\ntype: Task\nstatus: draft\nopen_questions:\n  - "Q1: which? --- this one"\n---\n' > "$A/projects/pd/tasks/task-002-ans.md"
printf -- '---\ntype: Task\nstatus: ready\nkind: research\n---\n' > "$A/projects/pd/tasks/task-003-up.md"
printf -- '---\ntype: Task\nstatus: ready\nkind: research\ndepends_on: [ projects/pd/tasks/task-003-up.md ]\n---\n' > "$A/projects/pa/tasks/task-003-wait.md"
printf -- '---\ntype: Task\nstatus: ready\nkind: research\nowner: %s\n---\n' "$THEM" > "$A/projects/pa/tasks/task-004-their-slug.md"
printf -- '---\ntype: Task\nstatus: ready\nkind: research\ndepends_on: [ task-004 ]\n---\n' > "$A/projects/pa/tasks/task-005-wait.md"
mkdir -p "$A/projects/pe/tasks" "$A/projects/pf/tasks"
printf -- '---\ntype: Design\ninputs_hash: 0000000000000000\ntasks:\n  - "api → task-001"\n---\n' > "$A/projects/pe/design.md"
printf -- '---\ntype: Task\nstatus: done\nacceptance_criteria:\n  - "c"\n---\n' > "$A/projects/pe/tasks/task-002-unmapped.md"
printf -- '---\ntype: Task\nstatus: draft\nacceptance_criteria:\n  - "c"\nopen_questions:\n  - "Q1: which?"\n---\n' > "$A/projects/pf/tasks/task-001-refined.md"
pd ""; rec; D="$(dig)"
ok "control: mine, a stale, unmapped, uncritiqued design.md owes all three" "$(grep -cE '^(redraw (owed|stale) projects/pe/design\.md|critique owed projects/pe/project\.md )' <<<"$D" | tr -d ' ')" 3
ok "control: mine, refined drafts with no design.md owe one" "$(n '^design owed projects/pf/design.md')" 1
ok "control: mine, a raw draft owes a refine" "$(n '^refine owed projects/pd/')" 1
ok "control: mine, an answered draft owes a fold" "$(n '^fold owed projects/pd/')" 1
ok "control: mine, an answered decision is owed" "$(n '^decision answered projects/pd/')" 1
ok "control: mine, check is a DELTA" "$(run | cut -c1-4)" "rc:1"
pd "$THEM"; rec; D="$(dig)"
ok "no refine, fold or decision line for their project" "$(grep -cE '^(refine owed|fold owed|decision answered) projects/pd/' <<<"$D" | tr -d ' ')" 0
ok "no redraw, design or critique line for their projects" "$(grep -cE '^(redraw (owed|stale)|design owed|critique owed) projects/p[ef]/' <<<"$D" | tr -d ' ')" 0
ok "the report still names each of their tasks, read-only" "$(grep -cE "^theirs projects/pd/tasks/task-00[123]-[a-z]+\.md (draft|ready) $THEM\$" <<<"$D" | tr -d ' ')" 3
ok "step 2 is not named for it" "$(grep '^steps:' <<<"$D" | grep -c 'step-2' | tr -d ' ')" 0
ok "a dependency on their unfinished task is a held-dep line" "$(n "^held-dep projects/pa/tasks/task-003-wait.md projects/pd/tasks/task-003-up.md $THEM\$")" 1
ok "…and a bare id naming their slugged task is one too" "$(n "^held-dep projects/pa/tasks/task-005-wait.md projects/pa/tasks/task-004-their-slug.md $THEM\$")" 1
ok "check reads IDLE when their project holds the only owed work" "$(run)" "rc:0 IDLE: finger"
: > "$TMP/aw.md"; bash "$S/build-awaiting.sh" --instance "$A" --out "$TMP/aw.md" >/dev/null 2>&1
ok "the board (AWAITING.md) holds a waits row for the held dependency" "$(grep -c "⏸ \*\*waits\*\*.*waits on \[task-003-up\](/projects/pd/tasks/task-003-up.md), $THEM's unfinished task" "$TMP/aw.md" | tr -d ' ')" 1
ok "…and one for the bare id naming their slugged task" "$(grep -c "⏸ \*\*waits\*\*.*waits on \[task-004-their-slug\](/projects/pa/tasks/task-004-their-slug.md), $THEM's unfinished task" "$TMP/aw.md" | tr -d ' ')" 1
ok "…and it counts: above any ## Optional heading (loopd-core task-060)" "$(awk '/^## Optional/ { o = 1 } /\*\*waits\*\*/ { print (o ? "optional" : "counted"); exit }' "$TMP/aw.md")" counted
: > "$A/$AB_SNAPSHOT"; ( cd "$A" && bash "$S/write-snapshot.sh" --quiet >/dev/null 2>&1 )
ok "the board's snapshot still names their project and tasks, not mine" \
   "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); p=[x for x in d["projects"] if x["slug"]=="pd"][0]; print(p["mine"], len(p["tasks"]))' "$A/$AB_SNAPSHOT" 2>&1)" "False 3"
printf '{ "ownerGithubUser": "%s", "coverOwners": [ "%s" ] }\n' "$ME" "$THEM" > "$A/instance.config.local.json"
rec; D="$(dig)"
ok "coverOwners: their project owes its refine again" "$(n '^refine owed projects/pd/')" 1
ok "coverOwners: their in-flight task is a task line with its PR read" "$(n "^task $RUN ")$(n "^pr $URL/2 ")" 11
ok "coverOwners: no session fact for a session this machine cannot list" "$(n "^unmonitored $RUN")$(grep -c "$(u b2b20002)" <<<"$D" | tr -d ' ')" 00
ok "coverOwners: the held dependency is open" "$(n '^held-dep ')" 0
printf '{ "ownerGithubUser": "%s" }\n' "$ME" > "$A/instance.config.local.json"
GIT -C "$A" rm -rq projects/pd projects/pe projects/pf projects/pa/tasks/task-003-wait.md projects/pa/tasks/task-004-their-slug.md projects/pa/tasks/task-005-wait.md && GIT -C "$A" commit -qm "pd: gone"

echo "== 004b: every writer refuses another owner's task (Q1, Q4, D15) =="
: > "$CALLS"; GIT init -q "$TMP/clone"
rw() { ( cd "$A" && bash "$S/reclaim-worktree.sh" "$1" 2>&1 ); }
out="$(rw projects/pb/tasks/task-002-done.md)"; rc=$?
ok "reclaim-worktree.sh refuses their done task" "$rc:$(grep -c "another owner's task" <<<"$out" | tr -d ' ')" "1:1"
ok "…and their worktree is still there" "$([ -d "$WT/task-002-done" ] && echo kept)" kept
h() { bash "$S/step4-hold.sh" set "$@" --instance "$A" >/dev/null 2>&1; echo $?; }
ok "step4-hold.sh refuses a mark on their PR" "$(h unread example-org/example-repo#2)" 5
ok "…and on their task's evidence wait" "$(h evidence "$RUN@abcdef01-23456789")" 5
ok "control: it sets one on this clone's PR" "$(h unread example-org/example-repo#1)" 0
bash "$S/step4-hold.sh" clear unread example-org/example-repo#1 --instance "$A" >/dev/null 2>&1
ok "no hold mark names their PR" "$(ls "$A/$AB_STEP4_HOLDS" 2>/dev/null | grep -c 'repo_2' | tr -d ' ')" 0
rb() { CLAUDE_PROJECT_DIR="$A" bash "$S/rebase-pr.sh" "$1" --repo example-org/example-repo --dir "$TMP/clone" 2>&1; }
out="$(rb 2)"; rc=$?
ok "rebase-pr.sh refuses their PR, exit 5" "$rc:$(grep -c "another owner's task" <<<"$out" | tr -d ' ')" "5:1"
out="$(rb 1)"
ok "control: rebase-pr.sh passes the gate on this clone's PR" "$(grep -c "another owner's task" <<<"$out" | tr -d ' ')" 0
seam() { bash "$S/owner-gate.sh" --instance "$A" --offline --write "$1" >/dev/null; echo $?; }
ok "the seam before a PR comment, rebase or yolo merge refuses their PR" "$(seam "$URL/2")" 1
ok "control: the seam clears this clone's PR" "$(seam "$URL/1")" 0
pm() { [ "$(seam "$1")" = 0 ] && gh pr comment "$1" -b x; }
: > "$CALLS"; pm "$URL/2" >/dev/null 2>&1; pm "$URL/1" >/dev/null 2>&1
ok "a PR comment behind the seam: 0 on theirs, 1 on this clone's" "$(grep -c "^gh pr comment $URL/2" "$CALLS")$(grep -c "^gh pr comment $URL/1" "$CALLS")" 01
ok "0 task documents of the other owner changed" "$(GIT -C "$A" status --porcelain -- projects/pb projects/pc | wc -l | tr -d ' ')" 0

echo "== D8: an answered hand-off on a task that is not mine owes no step 4 =="
handoff() { # <owner line or empty> <open_questions line>
  task pa/tasks/task-002-ho blocked - - "$2${1:+
$1}"
  printf '# Notes\n* 2026-12-09T10:00:00Z needs handed off: a step for the human\n' >> "$A/projects/pa/tasks/task-002-ho.md"
  GIT -C "$A" add -A && GIT -C "$A" commit -qm "hand-off ${1:-mine}"; rec; D="$(dig)"
}
ANS='open_questions: ["2026-12-09T10:00:00Z · Q1: do the step? --- done"]'
handoff "" 'open_questions: [ ]'
ok "control: no answer, no step 4" "$(grep '^steps:' <<<"$D" | grep -c 'step-4' | tr -d ' ')" 0
handoff "" "$ANS"
ok "control: answered and mine, step 4 is owed" "$(grep '^steps:' <<<"$D" | grep -c 'step-4' | tr -d ' ')" 1
handoff "owner: $THEM" "$ANS"
ok "answered and another owner's (task owner:), no step 4" "$(grep '^steps:' <<<"$D" | grep -c 'step-4' | tr -d ' ')" 0
ok "…it prints as theirs" "$(n "^theirs projects/pa/tasks/task-002-ho.md blocked $THEM\$")" 1
HID=0a1b2c3d-4e5f6a7b
folded() { # <owner line or empty>
  task pa/tasks/task-002-ho blocked c3c30003 - "assignee: software-engineer
answered_questions: [\"2026-12-09T10:30:00Z by $ME · Q1: do: rotate the key, hand-off $HID --- done\"]${1:+
$1}"
  printf '# Notes\n* DISPATCH 2026-12-09T09:00:00Z · software-engineer · round 1\n* 2026-12-09T10:00:00Z needs handed off %s · hand-off %s · Q1\n' \
    "$(u c3c30003)" "$HID" >> "$A/projects/pa/tasks/task-002-ho.md"
  GIT -C "$A" add -A && GIT -C "$A" commit -qm "folded hand-off ${1:-mine}"; rec; D="$(dig)"
}
folded ""
ok "control: folded answer and mine, resume owed and step 4" "$(n '^resume owed projects/pa/tasks/task-002-ho.md$'):$(grep '^steps:' <<<"$D" | grep -c 'step-4' | tr -d ' ')" 1:1
folded "owner: $THEM"
ok "folded answer and another owner's, no resume owed, no step 4" "$(n '^resume owed'):$(grep '^steps:' <<<"$D" | grep -c 'step-4' | tr -d ' ')" 0:0
rm -f "$A/projects/pa/tasks/task-002-ho.md"; GIT -C "$A" add -A && GIT -C "$A" commit -qm "drop hand-off"

echo "== task-011: a close pulled from the other clone leaves a stray folder, on a two-owner bundle =="
mkdir -p "$A/projects/px/tasks"; project px "$THEM"; task px/tasks/task-001-fin "done" - -
printf 'projects/*/index.md\n' >> "$A/.gitignore"
GIT -C "$A" add -A && GIT -C "$A" commit -qm "px: theirs" && GIT -C "$A" push -q origin main
echo derived > "$A/projects/px/index.md"
rec; D="$(dig)"; ok "the fixture: two owners, level with origin, is IDLE" "$(n "^theirs $RUN in-progress $THEM\$"):$(run)" "1:rc:0 IDLE: finger"
K="$TMP/closer"; GIT clone -q -b main "$O" "$K"
GIT -C "$K" rm -rq projects/px && GIT -C "$K" commit -qm "close px" && GIT -C "$K" push -q origin main
GIT -C "$A" pull -q --ff-only origin main
ok "the pulled close leaves only this clone's ignored index.md" "$(ls -A "$A/projects/px" | tr '\n' ' ')" "index.md "
ok "…and its owner can no longer be resolved from a project.md" "$(bash "$S/owner-gate.sh" --instance "$A" --offline projects/px/project.md 2>&1 | cut -f1,2 | tr '\t' ' ')" "theirs-live -"
rm -rf "$A/$AB_TICK_START"; D="$(bash "$TD" digest --instance "$A" 2>"$TMP/stray.err")"; rc=$?
ok "this clone's digest exits 0" "$rc:$(grep -c 'CANNOT ANSWER' "$TMP/stray.err" | tr -d ' ')" 0:0
ok "…with one stray folder line" "$(n '^stray folder projects/px/$')/$(n '^stray folder ')" 1/1
ok "…and no unresolved-owner line: the folder is skipped before the owner is asked" "$(n '^unresolved-owner ')" 0
ok "…the other projects are still walked" "$(n "^theirs $RUN in-progress $THEM\$")$(n '^task projects/pa/tasks/task-001-own.md ')" 11
ok "check is a DELTA once" "$(run)" "rc:1 DELTA: the f"
rec
ok "…and the next check reads IDLE" "$(run)" "rc:0 IDLE: finger"
ok "…and stays IDLE" "$(run)" "rc:0 IDLE: finger"
rm -rf "$A/projects/px"

echo "== Q10: origin ahead by tick-ledger files only is no DELTA =="
GIT -C "$A" push -q origin main; rec
GIT clone -q -b main "$O" "$C"
other() { # <file> <line> — the other clone appends and pushes
  GIT -C "$C" pull -q --ff-only origin main
  mkdir -p "$(dirname "$C/$1")"; printf '%s\n' "$2" >> "$C/$1"
  GIT -C "$C" add -A && GIT -C "$C" commit -qm "other: $1" && GIT -C "$C" push -q origin main
}
ok "the fixture: level with origin is IDLE" "$(run)" "rc:0 IDLE: finger"
other "$SHARD" "* TICK 2026-12-09T11:00:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
ok "the fixture: origin is ahead of this clone" "$(GIT -C "$A" rev-parse HEAD)|$(GIT -C "$O" rev-parse main | grep -c "$(GIT -C "$A" rev-parse HEAD)")" "$(GIT -C "$A" rev-parse HEAD)|0"
ok "origin ahead by a ledger-only commit is IDLE" "$(run)" "rc:0 IDLE: finger"

echo "== the idle path fast-forwards to the ledger commits before its own line =="
before="$(GIT -C "$O" rev-parse main)"
out="$(bash "$TI" --instance "$A" 2>&1)"; rc=$?
ok "tick-idle.sh exits 0" "$rc" 0
[ "$rc" -eq 0 ] || printf '%s\n' "$out"
ok "…its push landed" "$(GIT -C "$O" rev-parse main)" "$(GIT -C "$A" rev-parse HEAD)"
ok "…on top of the other clone's commit" "$(GIT -C "$A" merge-base --is-ancestor "$before" HEAD; echo $?)" 0
ok "…the shard holds both clones' lines" "$(grep -c '^\* TICK ' "$A/$SHARD" | tr -d ' ')" 2
ok "…and the next check is IDLE" "$(run)" "rc:0 IDLE: finger"

echo "== GUARD: origin ahead by more than ledger files is a full tick =="
other "$SHARD" "* TICK 2026-12-09T11:10:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
other projects/pb/tasks/task-001-run.md "* a note from the other clone"
ok "check is a DELTA naming origin's HEAD" "$(bash "$TD" check --instance "$A" 2>&1 | grep -c "^DELTA: origin's HEAD" | tr -d ' ')" 1
head0="$(GIT -C "$A" rev-parse HEAD)"; sum0="$(cksum < "$A/$SHARD")"
out="$(bash "$TI" --instance "$A" 2>&1)"; rc=$?
ok "tick-idle.sh exits 1, a full tick owed" "$rc|$(grep -c 'more than tick-ledger lines' <<<"$out" | tr -d ' ')" "1|1"
ok "…HEAD and the shard are untouched" "$(GIT -C "$A" rev-parse HEAD)|$(cksum < "$A/$SHARD")" "$head0|$sum0"

echo "== GUARD: ledger commits that cannot fast-forward are a full tick =="
GIT -C "$A" pull -q --ff-only origin main; rec
GIT -C "$A" commit -q --allow-empty -m "a local commit, not pushed"
other "$SHARD" "* TICK 2026-12-09T11:20:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
head0="$(GIT -C "$A" rev-parse HEAD)"; sum0="$(cksum < "$A/$SHARD")"
out="$(bash "$TI" --instance "$A" 2>&1)"; rc=$?
ok "tick-idle.sh exits 1 on a diverged history" "$rc|$(grep -c 'do not fast-forward' <<<"$out" | tr -d ' ')" "1|1"
ok "…HEAD and the shard are untouched" "$(GIT -C "$A" rev-parse HEAD)|$(cksum < "$A/$SHARD")" "$head0|$sum0"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
