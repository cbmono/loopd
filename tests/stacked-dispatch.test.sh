#!/usr/bin/env bash
#
# stacked-dispatch.test.sh — opt-in stacked dispatch: `dispatchable-ready.sh --stacked`'s table
# over the facts `stacked.sh record` writes, and `stacked.sh follow`'s rebase, retarget-on-merge
# and closed-unmerged paths over a bare-repo origin and a fixture `gh`. Setting off is guarded by
# the unedited tick-delta.test.sh pins, not here (D387). Reasoning: docs/pm-design.md#stacked-dispatch.
# Subjects: plugin/scripts/stacked.sh, plugin/scripts/dispatchable-ready.sh, plugin/scripts/rebase-pr.sh,
# plugin/scripts/tick-wanted.sh (its --stacked read).
set -uo pipefail
unset CDPATH CLAUDE_PROJECT_DIR

REPO="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/stacked.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
SC="$TMP/scripts"; cp -R "$REPO/plugin/scripts" "$SC"
FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin" "$TMP/home"
O="$TMP/origin.git"; W="$TMP/work"
export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1 FIX O PATH="$TMP/bin:$PATH"
cat > "$SC/required-checks.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FIX/rc.log"; exit "$(cat "$FIX/rc" 2>/dev/null || echo 2)"
STUB
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FIX/gh.log"
jq=""; a=("$@"); for i in "${!a[@]}"; do [ "${a[$i]}" = --jq ] && jq="${a[$((i+1))]}"; done
emit() { [ -f "$1" ] || exit 1; if [ -n "$jq" ]; then jq -r "$jq" "$1"; else cat "$1"; fi; }
case "$1 $2" in
  "pr view") n="${3##*/}"; emit "$FIX/pr-$n.json" ;;
  "pr edit") git --git-dir="$O" rev-parse "refs/heads/s$3" >> "$FIX/edit-at"; jq --arg b "${7:-}" '.baseRefName = $b' "$FIX/pr-$3.json" > "$FIX/e" && mv "$FIX/e" "$FIX/pr-$3.json" ;;
  "pr comment") printf '%s\n' "$*" >> "$FIX/comments" ;;
  api\ *) p="$2"
    case "$p" in
      */reviews) n="${p%/reviews}"; emit "$FIX/reviews-${n##*/}.json" ;;
      */comments) n="${p%/comments}"; emit "$FIX/comments-${n##*/}.json" ;;
      */compare/*) c="${p##*/compare/}"; a="${c%%...*}"; b="${c#*...}"
        if [ "$a" = "$b" ]; then s=identical; elif git --git-dir="$O" merge-base --is-ancestor "$a" "$b" 2>/dev/null; then s=ahead
        elif git --git-dir="$O" merge-base --is-ancestor "$b" "$a" 2>/dev/null; then s=behind; else s=diverged; fi
        printf '{"status":"%s"}\n' "$s" > "$FIX/cmp"; emit "$FIX/cmp" ;;
      repos/*/*) emit "$FIX/repo.json" ;;
    esac ;;
  *) echo "stub gh: unexpected $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh" "$SC/required-checks.sh"

B="$TMP/bundle"; P="$B/projects/demo"; mkdir -p "$P/tasks"
printf '{}\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$P/project.md"
task() { # <id> <status> <extra frontmatter>
  printf -- '---\ntype: Task\nstatus: %s\nkind: build\n%b\n---\n' "$2" "$3" > "$P/tasks/$1.md"
}
DEP=/projects/demo/tasks/task-001.md; T=/projects/demo/tasks/task-003.md
URL1=https://github.com/acme/demo/pull/1
pr1() { # <state> <oid> <mergeable>
  printf '{"state":"%s","headRefName":"dep","headRefOid":"%s","mergeable":"%s","baseRefName":"main"}\n' "$1" "$2" "$3" > "$FIX/pr-1.json"
}
base() { task task-001 in-review "pr: [ $URL1 ]\n$1"; task task-002 done ""; task task-003 ready "depends_on: [ task-001, task-002 ]\n$2"; }
fact() { mkdir -p "$B/.loopd/.tick-cost"; printf 'stackable %s %s %s\n' "$DEP" abc "$1" > "$B/.loopd/.tick-cost/stackable"; }
dr() { bash "$SC/dispatchable-ready.sh" --instance "$B" "$@" | tr '\n' ' ' | sed 's/ $//'; }
NOW="$(date +%s)"

echo "== dispatchable-ready.sh: the dispatch table =="
base "" "stacked: true"; rm -rf "$B/.loopd"
ok "on, no facts file: not dispatchable" "$(dr --stacked)" ""
ok "--wanted names the dependency step 4 must read" "$(dr --wanted)" "$T stacked-on $DEP"
fact "$NOW"
ok "on, a fresh fact: dispatchable, stacked on its dependency" "$(dr --stacked)" "$T stacked-on $DEP"
ok "…the banner's call excludes it (D386)" "$(dr)" ""
fact $((NOW - 7200))
ok "on, a fact two hours old: stale, not dispatchable" "$(dr --stacked)" ""
fact "$NOW"; base "" "stacked: false"
ok "stacked: false: off, whatever the fact says" "$(dr --stacked)" ""
base "" ""
ok "absent on task and project: off" "$(dr --stacked)" ""
printf -- '---\ntype: Project\nstatus: active\nstacked: true\n---\n' > "$P/project.md"
ok "absent on the task, true on its project: on" "$(dr --stacked)" "$T stacked-on $DEP"
base "" "stacked: \"yes\""
ok "anything but true on the task overrides the project: off" "$(dr --stacked)" ""
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$P/project.md"
task task-001 in-review ""; task task-002 in-review ""; task task-003 ready "depends_on: [ task-001, task-002 ]\nstacked: true"
ok "two unmet dependencies: not dispatchable" "$(dr --stacked)" ""
task task-001 draft ""; task task-002 done ""
ok "the unmet dependency is a draft, not in-review: not dispatchable" "$(dr --stacked)" ""
task task-001 done ""
ok "every dependency met: listed plain, as today" "$(dr --stacked)/$(dr)" "$T/$T"
base "target_repo: acme/other" "stacked: true\ntarget_repo: acme/demo"; fact "$NOW"
ok "a dependency in another target_repo: not stackable" "$(dr --stacked)/$(dr --wanted)" "/"
printf -- '---\ntype: Project\nstatus: active\ntarget_repo: acme/demo\n---\n' > "$P/project.md"
base "target_repo: \"Acme/Demo\"" "stacked: true\ntarget_repo:"
ok "a blank target_repo falls back to the project's; quoting and case aside, the same repo" "$(dr --stacked)" "$T stacked-on $DEP"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$P/project.md"

echo "== stacked.sh record and confirm: one fact per green dependency, at its head =="
rec() { bash "$SC/stacked.sh" record --instance "$B" >/dev/null 2>&1; echo "$?:$(grep '^stackable ' "$B/.loopd/.tick-cost/stackable" 2>/dev/null | cut -d' ' -f1-3 | tr '\n' ' ' | sed 's/ $//')"; }
base "" "stacked: true"; rm -rf "$B/.loopd"
pr1 OPEN abc MERGEABLE; echo 0 > "$FIX/rc"; echo '[]' > "$FIX/reviews-1.json"; echo '[]' > "$FIX/comments-1.json"
ok "one open PR, checks green, no review: a fact at its head" "$(rec)" "0:stackable $DEP abc"
ok "…read with --checks-only at that head" "$(tail -n 1 "$FIX/rc.log")" "1 --repo acme/demo --head abc --checks-only"
ok "…and the task is then dispatchable" "$(dr --stacked)" "$T stacked-on $DEP"
echo 1 > "$FIX/rc"; ok "a red or pending check: no fact" "$(rec)" "0:"
ok "…but a checked line, so the digest does not owe step 4 again within the hour" "$(grep -c "^checked $DEP [0-9]*$" "$B/.loopd/.tick-cost/stackable")" 1
echo 2 > "$FIX/rc"; ok "an unread check: no fact" "$(rec)" "0:"
echo 0 > "$FIX/rc"; pr1 OPEN abc CONFLICTING; ok "a conflicting PR: no fact" "$(rec)" "0:"
pr1 OPEN abc MERGEABLE
rv() { printf '{"user":{"login":"%s","type":"User"},"state":"%s"}' "$1" "$2"; }
echo "[$(rv a APPROVED),$(rv a CHANGES_REQUESTED),$(rv a COMMENTED)]" > "$FIX/reviews-1.json"
ok "a login's latest verdict requests changes: no fact" "$(rec)" "0:"
echo "[$(rv a CHANGES_REQUESTED),$(rv b APPROVED)]" > "$FIX/reviews-1.json"
ok "…still, when another login approves after it" "$(rec)" "0:"
echo "[$(rv a CHANGES_REQUESTED),$(rv a APPROVED)]" > "$FIX/reviews-1.json"
ok "that login's own approval after it: a fact" "$(rec)" "0:stackable $DEP abc"
okf() { jq -n --arg v "$1" '{body: ("QA\n<!-- okf-verdict v1\nverdict: " + $v + "\nhead_sha: abc\n-->")}'; }
echo "[$(okf pass),$(okf changes-requested)]" > "$FIX/comments-1.json"
ok "the newest okf-verdict comment requests changes: no fact" "$(rec)" "0:"
echo "[$(okf changes-requested),$(okf pass)]" > "$FIX/comments-1.json"
ok "…and a newer pass clears it" "$(rec)" "0:stackable $DEP abc"
pr1 CLOSED abc MERGEABLE; ok "no open PR: no fact, the old one dropped" "$(rec)" "0:"
pr1 OPEN abc MERGEABLE; base "pr_criteria: [ \"1 · 1\", \"2 · 2\" ]" "stacked: true"
ok "a pr_criteria slice with no PR yet: no fact (D387)" "$(rec)" "0:"
printf '{"state":"CLOSED","headRefOid":"x","mergeable":"MERGEABLE"}\n' > "$FIX/pr-9.json"
task task-001 in-review "pr: [ $URL1, https://github.com/acme/demo/pull/9 ]\npr_criteria: [ \"1 · 1\", \"2 · 2\" ]"
ok "…and a closed PR does not open a slice" "$(rec)" "0:"
task task-001 in-review "pr: [ ]"; ok "no PR at all: no fact" "$(rec)" "0:"
base "" "stacked: true"; rec >/dev/null
cf() { bash "$SC/stacked.sh" confirm "$DEP" --instance "$B" >/dev/null 2>&1; echo "$?:$(grep -c "^stackable $DEP " "$B/.loopd/.tick-cost/stackable")"; }
ok "confirm: green at the fact's head, exit 0, fact kept" "$(cf)" "0:1"
pr1 OPEN def MERGEABLE
ok "confirm: the head moved since the fact: exit 1, fact dropped" "$(cf)" "1:0"
pr1 OPEN abc MERGEABLE; rec >/dev/null; echo 1 > "$FIX/rc"; printf 'checked /projects/demo/tasks/x.md 1\n' >> "$B/.loopd/.tick-cost/stackable"
ok "confirm: a check went red at the same head: exit 1, fact dropped" "$(cf)" "1:0"
ok "…the rest of the file kept, ending in a newline for the digest's reader" "$(tail -n 1 "$B/.loopd/.tick-cost/stackable")/$(tail -c 1 "$B/.loopd/.tick-cost/stackable" | od -An -c | tr -d ' ')" 'checked /projects/demo/tasks/x.md 1/\n'
echo 0 > "$FIX/rc"

echo "== tick-wanted.sh merged: a merge that leaves one stackable dependency wakes the tick =="
task task-002 in-review ""; task task-001 in-review "pr: [ $URL1 ]"; rm -f "$B/.loopd/.tick-cost/stackable"
ok "--wanted names each in-review dependency, the other still unmet" "$(dr --wanted)" "$T stacked-on /projects/demo/tasks/task-001.md $T stacked-on /projects/demo/tasks/task-002.md"
task task-003 draft "depends_on: [ task-001, task-002 ]\nstacked: true"
ok "…and a draft's, so its fact exists before it is promoted" "$(dr --wanted | tr ' ' '\n' | grep -c task-001)" 1
ok "…which --stacked never lists" "$(dr --stacked)" ""
task task-003 ready "depends_on: [ task-001, task-002 ]\nstacked: true"
tw() { bash "$SC/tick-wanted.sh" merged --instance "$B" "$P/tasks/task-002.md" >/dev/null 2>&1; echo $?; }
rec >/dev/null; task task-002 done ""
ok "a fact step 4 recorded before step 5 marked the other dependency done: the merge wakes the tick" "$(tw)" 0
rm -f "$B/.loopd/.tick-cost/stackable"; ok "no fact for the in-review dependency: nothing to wake" "$(tw)" 1

echo "== stacked.sh follow: rebase, retarget on merge, closed unmerged, resume =="
git init -q --bare -b main "$O"; git init -q -b main "$W"
g() { git -C "$W" "$@"; }
g config user.email t@example.invalid; g config user.name Tester; g config commit.gpgsign false
printf 'base\n' > "$W/a.txt"; g add -A; g commit -qm base; g remote add origin "$O"; g push -q origin main
oref() { git -C "$O" rev-parse "refs/heads/$1"; }
put() { # <branch> <file> <text> — commit on <branch> and push it
  g checkout -q "$1"; printf '%s\n' "$3" > "$W/$2"; g add -A; g commit -qm "$1: $2"; g push -q -f origin "$1"
}
prb() { # <n> <state> <head> [<merge commit>]
  jq -n --arg s "$2" --arg h "$3" --arg r "b$1" --arg m "${4:--}" '{state:$s, headRefName:$r, headRefOid:$h,
    mergeCommit:(if $m == "-" then null else {oid:$m} end)}' > "$FIX/pr-$1.json"
}
prs() { # <n> <base ref> <head oid> <base pr n>
  jq -n --arg b "$2" --arg h "$3" --arg n "$1" --arg l "$4" '{state:"OPEN", baseRefName:$b, headRefName:("s" + $n), headRefOid:$h,
    isCrossRepository:false, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", url:("https://github.com/acme/demo/pull/" + $n),
    body:("## Description\n\nStacked on [demo#" + $l + "](https://github.com/acme/demo/pull/" + $l + "): mine.\n\n### Criteria\n")}' > "$FIX/pr-$1.json"
}
pair() { # <base n> <stacked n> — b<n> off main, s<n> off it, both pushed, both PRs open, the task opted in
  g checkout -q main; g checkout -qb "b$1"; put "b$1" "b$1.txt" "b$1"; g checkout -qb "s$2"; put "s$2" "s$2.txt" "s$2"
  prb "$1" OPEN "$(oref "b$1")"; prs "$2" "b$1" "$(oref "s$2")" "$1"; echo '[]' > "$FIX/reviews-$2.json"
  task "stk-$2" in-review "stacked: true\nbranch: s$2\npr: [ https://github.com/acme/demo/pull/$2 ]"
}
fol() { local n="$1"; shift; ( cd "$TMP" && bash "$SC/stacked.sh" follow "$n" --repo acme/demo --dir "$W" --instance "$B" --task "$P/tasks/stk-$n.md" "$@" ); }
since() { git -C "$O" rev-list --count "$1..$2"; }
echo '{"default_branch":"main"}' > "$FIX/repo.json"; rm -f "$B/.loopd/.tick-cost/stacked-base"

pair 1 2
task stk-2 in-review "branch: s2\npr: [ https://github.com/acme/demo/pull/2 ]"; : > "$FIX/gh.log"
ok "a task that does not opt in is never followed" "$(fol 2)/$(grep -c . "$FIX/gh.log")" "stacked: $P/tasks/stk-2.md does not opt in/0"
task stk-2 in-review "stacked: true\nbranch: s2\npr: [ https://github.com/acme/demo/pull/2 ]"; S2="$(oref s2)"
ok "base open, its head inside ours: current, nothing pushed" "$(fol 2 | tail -n 1)/$(oref s2)" "stacked: PR 2 is current on b1/$S2"

put b1 b1.txt "b1 again"; B1="$(oref b1)"; prb 1 OPEN "$B1"
echo '[{"user":{"login":"h","type":"User"},"state":"COMMENTED","id":7}]' > "$FIX/reviews-2.json"
out="$(fol 2)"; rc=$?
ok "base head moved: rebased onto it with a lease, exit 0" "$rc/$(git -C "$O" merge-base --is-ancestor "$B1" refs/heads/s2 && echo on)/$(grep -c 'pushed as' <<<"$out")" "0/on/1"
ok "…and one PR comment, since a person reviewed it" "$(grep -c 'pr comment 2 --repo acme/demo --body Rebased onto `b1`' "$FIX/comments")" 1
ok "…no retarget: the base stays b1" "$(jq -r .baseRefName "$FIX/pr-2.json")/$(grep -c 'pr edit' "$FIX/gh.log")" "b1/0"
S2="$(oref s2)"; prs 2 b1 "$S2" 1; echo '[]' > "$FIX/reviews-2.json"; rm -f "$FIX/comments"

g checkout -q b1; g commit -q --amend -m "b1 rewritten" --allow-empty; g push -q -f origin b1; B1="$(oref b1)"; prb 1 OPEN "$B1"
out="$(fol 2)"; rc=$?
ok "base rewritten: rebased past the last base seen, its old commit not replayed" "$rc/$(since b1 s2)" "0/1"
S2="$(oref s2)"; prs 2 b1 "$S2" 1

put b1 b1.txt "b1 last"; B1="$(oref b1)"
g checkout -q main; printf 'b1 last\n' > "$W/b1.txt"; g add -A; g commit -qm "b1 (#1)"; g push -q origin main
prb 1 MERGED "$B1" "$(oref main)"; : > "$FIX/gh.log"; rm -f "$FIX/edit-at"
out="$(fol 2)"; rc=$?
ok "base squash-merged after a last commit: exit 0, retargeted to main" "$rc/$(jq -r .baseRefName "$FIX/pr-2.json")" "0/main"
ok "…retargeted BEFORE the push, so CI runs on main at a new head" "$(cat "$FIX/edit-at")/$([ "$(oref s2)" != "$S2" ] && echo new)" "$S2/new"
ok "…replaying only our commit past the base's head" "$(since main s2)/$(git -C "$O" merge-base --is-ancestor refs/heads/main refs/heads/s2 && echo on)" "1/on"
S2="$(oref s2)"; prs 2 main "$S2" 1; put main a.txt "main moved"; : > "$FIX/gh.log"
ok "a later round on the merged base does nothing, though main moved" "$(fol 2 | tail -n 1)/$(oref s2)/$(grep -c 'pr edit' "$FIX/gh.log")" \
   "stacked: base https://github.com/acme/demo/pull/1 merged; PR 2 already replayed/$S2/0"

pair 3 4; B3="$(oref b3)"; g checkout -q main; g merge -q --no-ff b3 -m "Merge b3 (#3)"; g push -q origin main
prb 3 MERGED "$B3" "$(oref main)"
echo '[{"user":{"login":"h","type":"User"},"state":"COMMENTED","id":8}]' > "$FIX/reviews-4.json"
out="$(fol 4)"; rc=$?
ok "base merged with a merge commit: exit 0, on main" "$rc/$(jq -r .baseRefName "$FIX/pr-4.json")/$(git -C "$O" merge-base --is-ancestor refs/heads/main refs/heads/s4 && echo on)" "0/main/on"
S4="$(oref s4)"; prs 4 main "$S4" 3; put main a.txt "main moved again"; rm -f "$FIX/comments"
ok "…and every later round neither pushes nor comments" "$(fol 4 >/dev/null; fol 4 >/dev/null; oref s4)/$([ -e "$FIX/comments" ] && echo posted || echo none)" "$S4/none"

pair 5 6; put b5 s6.txt "theirs"; B5="$(oref b5)"; prb 5 OPEN "$B5"; S6="$(oref s6)"
out="$(fol 6)"; rc=$?
ok "a conflict with the moved base: exit 4, an agent round, nothing pushed" "$rc/$(oref s6)" "4/$S6"

pair 7 8; put b7 b7.txt "b7 more"; B7="$(oref b7)"; prb 7 CLOSED "$B7"; : > "$FIX/gh.log"; BEFORE="$(git -C "$O" for-each-ref)"
T8="$P/tasks/stk-8.md"
out="$(fol 8)"; rc=$?
ok "base closed unmerged: the task blocked for the owner (a loop never writes ready)" "$rc/$(grep -c '^status: blocked$' "$T8")" "0/1"
ok "…its branch and PR named in the report and in last_blocker" "$(grep -c "branch s8 and https://github.com/acme/demo/pull/8 kept" <<<"$out")/$(grep -c '^last_blocker: "stacked base .*branch s8 and https://github.com/acme/demo/pull/8 kept"$' "$T8")" "1/1"
ok "…nothing deleted, closed, retargeted or pushed; branch: and pr: kept" "$([ "$(git -C "$O" for-each-ref)" = "$BEFORE" ] && echo same)/$(grep -cE 'pr (close|edit)|delete' "$FIX/gh.log")/$(grep -c '^branch: s8$' "$T8")$(grep -c 'pull/8 \]' "$T8")" "same/0/11"
ok "…a second round writes nothing more" "$(fol 8 >/dev/null; grep -c 'stacked: stacked base' "$T8")" 1
out="$( cd "$TMP" && bash "$SC/rebase-pr.sh" 8 --repo acme/demo --dir "$W" --onto main --upstream "$B7" 2>&1 )"; rc=$?
ok "resume: rebase-pr.sh --onto main --upstream <closed base head> keeps only our commit" "$rc/$(jq -r .baseRefName "$FIX/pr-8.json")/$(since main s8)" "0/main/1"
prs 8 main "$(oref s8)" 7; sed -i.bak 's/^status: blocked$/status: in-review/' "$T8"
ok "…and the next round leaves the resumed PR alone, though its body still links the closed base" "$(fol 8)/$(grep -c '^status: in-review$' "$T8")" "stacked: PR 8 is no longer on b7, nothing to follow/1"

pair 9 10; put b9 b9.txt "b9 two"; B9b="$(oref b9)"; g checkout -q s10; g rebase -q b9; g push -q -f origin s10
put s10 s10.txt "s10 two"; prs 10 b9 "$(oref s10)" 9; prb 9 OPEN "$B9b"; fol 10 >/dev/null
g checkout -q b9; g reset -q --hard HEAD~1; g push -q -f origin b9; B9a="$(oref b9)"; prb 9 OPEN "$B9a"
 S10="$(oref s10)"
out="$(fol 10)"; rc=$?
ok "base force-pushed back to drop a commit: not current, rebased past the dropped head" "$rc/$(git -C "$O" show refs/heads/s10:b9.txt)/$(since b9 s10)" "0/b9/2"

g checkout -q main; g checkout -qb b11; put b11 b11.txt "b11"; B11="$(oref b11)"
jq -n --arg h "$B11" '{state:"OPEN", headRefOid:$h, mergeable:"MERGEABLE", headRefName:"b11"}' > "$FIX/pr-11.json"
echo '[]' > "$FIX/reviews-11.json"; echo '[]' > "$FIX/comments-11.json"; echo 0 > "$FIX/rc"
task dep-11 in-review "pr: [ https://github.com/acme/demo/pull/11 ]"; D11=/projects/demo/tasks/dep-11.md
printf 'stackable %s %s %s\n' "$D11" "$B11" "$(date +%s)" > "$B/.loopd/.tick-cost/stackable"
git -C "$W" update-ref -d refs/remotes/origin/b11
cutb() { bash "$SC/stacked.sh" confirm "$D11" --cut s12 --dir "$W" --instance "$B" 2>&1; }
out="$(cutb)"; rc=$?
ok "confirm --cut: fetches the dependency's branch this clone lacked and cuts there" "$rc/$(git -C "$W" rev-parse s12)" "0/$B11"
ok "…recording that head as the stack's first base" "$(grep -c "^acme/demo:s12 base $B11$" "$B/.loopd/.tick-cost/stacked-base")" 1
ok "…and a resume, the branch already there, is kept and not re-recorded" "$(cutb >/dev/null; echo $?)/$(grep -c "^acme/demo:s12 base" "$B/.loopd/.tick-cost/stacked-base")" "0/1"
g checkout -q s12; put s12 s12.txt "s12"; g checkout -q b11; g commit -q --amend -m "b11 rewritten"; g push -q -f origin b11
B11="$(oref b11)"; prb 11 OPEN "$B11"; prs 12 b11 "$(oref s12)" 11; echo '[]' > "$FIX/reviews-12.json"
task stk-12 in-review "stacked: true\nbranch: s12\npr: [ https://github.com/acme/demo/pull/12 ]"
out="$(fol 12)"; rc=$?
ok "base rewritten before any follow: the cut head is the upstream, the old base commit not replayed" "$rc/$(since b11 s12)" "0/1"

pair 13 14; put b13 s14.txt "theirs"; B13="$(oref b13)"
g checkout -q main; printf 'theirs\n' > "$W/s14.txt"; printf 'b13\n' > "$W/b13.txt"; g add -A; g commit -qm "b13 (#13)"; g push -q origin main
prb 13 MERGED "$B13" "$(oref main)"; S14="$(oref s14)"
out="$(fol 14)"; rc=$?
ok "merged base, a conflict: exit 4, nothing pushed, the round's command named" "$rc/$(oref s14)/$(grep -c "rebase-pr.sh 14 --onto main --upstream $B13" <<<"$out")" "4/$S14/1"
ok "…nothing recorded, so a round before the agent's retries the same replay" "$(fol 14 >/dev/null; echo $?)/$(grep -c 'acme/demo:s14 replayed' "$B/.loopd/.tick-cost/stacked-base")" "4/0"
g checkout -q s14; g rebase -q --onto main "$B13" -X theirs; g push -q -f origin s14; prs 14 main "$(oref s14)" 13; S14="$(oref s14)"
put main a.txt "main after the round"
ok "after the agent round put it on main: already replayed, main's later commits untouched" "$(fol 14 | tail -n 1)/$(oref s14)" "stacked: base https://github.com/acme/demo/pull/13 merged; PR 14 already replayed/$S14"

pair 17 18; fol 18 >/dev/null; B17="$(oref b17)"
g checkout -q b17; g commit -q --amend -m "b17 rewritten"; g push -q -f origin b17; prb 17 OPEN "$(oref b17)"
g checkout -q s18; g rebase -q --onto b17 "$B17"; g push -q -f origin s18; prs 18 b17 "$(oref s18)" 17; S18="$(oref s18)"
ok "a stack moved onto the rewritten base outside follow: current, the old base not replayed" "$(fol 18 | tail -n 1)/$(oref s18)" "stacked: PR 18 is current on b17/$S18"

pair 19 20; fol 20 >/dev/null; git -C "$W" checkout -q --detach b19; printf 'b19 v2\n' > "$W/b19.txt"; g add -A
g commit -q --amend -m "b19 rewritten"; B19r="$(git -C "$W" rev-parse HEAD)"; g push -q -f origin HEAD:b19
g checkout -q main; git -C "$W" checkout -q "$B19r" -- b19.txt; g commit -qm "b19 (#19)"; g push -q origin main
prb 19 MERGED "$B19r" "$(oref main)"
out="$(fol 20)"; rc=$?
ok "base rewritten, then merged before a follow saw it: replayed past the last base seen" "$rc/$(since main s20)/$(jq -r .baseRefName "$FIX/pr-20.json")" "0/1/main"

pair 15 16; prb 15 CLOSED "$(oref b15)"; T16="$P/tasks/stk-16.md"
printf -- '---\ntype: Task\nstatus: in-review\nstacked: true\nbranch: s16\npr: [ https://github.com/acme/demo/pull/16 ]\n---\n\n# Notes\n\n* first\n\n# Result\n\n- r\n' > "$T16"
fol 16 >/dev/null
ok "the closed-base note lands inside # Notes, before a later section" "$(awk '/^# /{h=$0} /stacked: stacked base/{print h}' "$T16")/$(awk 'p == "* first" && /^\* .* stacked: stacked base/ { print "next" } { p = $0 }' "$T16")" "# Notes/next"

printf -- '---\ntype: Project\nstatus: active\nowner: example-user-008\n---\n' > "$P/project.md"
task stk-2 in-review "stacked: true\nbranch: s2\npr: [ https://github.com/acme/demo/pull/2 ]"; : > "$FIX/gh.log"
out="$(fol 2)"; rc=$?
ok "another owner's stacked PR: held, the task untouched (owner-gate.sh --write)" "$rc/$(grep -c '^status: in-review$' "$P/tasks/stk-2.md")/$(grep -c 'compare' "$FIX/gh.log")" "1/1/0"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$P/project.md"

jq '.body = "## Description\n\nA plain PR."' "$FIX/pr-2.json" > "$FIX/e" && mv "$FIX/e" "$FIX/pr-2.json"
ok "a PR whose Description names no base is not stacked" "$(fol 2)" "stacked: PR 2 is not stacked"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
