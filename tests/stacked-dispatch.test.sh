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
  "pr edit") git --git-dir="$O" rev-parse refs/heads/stk >> "$FIX/edit-at"; jq --arg b "${7:-}" '.baseRefName = $b' "$FIX/pr-$3.json" > "$FIX/e" && mv "$FIX/e" "$FIX/pr-$3.json" ;;
  "pr comment") printf '%s\n' "$*" >> "$FIX/comments" ;;
  api\ *) p="$2"
    case "$p" in
      */reviews) n="${p%/reviews}"; emit "$FIX/reviews-${n##*/}.json" ;;
      */compare/*) c="${p##*/compare/}"; emit "$FIX/compare-${c%%...*}.json" ;;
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

echo "== stacked.sh record: one fact per green dependency =="
rec() { bash "$SC/stacked.sh" record --instance "$B" >/dev/null 2>&1; echo "$?:$(cut -d' ' -f1-3 "$B/.loopd/.tick-cost/stackable" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"; }
base "" "stacked: true"; rm -rf "$B/.loopd"
pr1 OPEN abc MERGEABLE; echo 0 > "$FIX/rc"; echo '[]' > "$FIX/reviews-1.json"
ok "one open PR, checks green, no review: a fact at its head" "$(rec)" "0:stackable $DEP abc"
ok "…read with --checks-only at that head" "$(tail -n 1 "$FIX/rc.log")" "1 --repo acme/demo --head abc --checks-only"
ok "…and the task is then dispatchable" "$(dr --stacked)" "$T stacked-on $DEP"
echo 1 > "$FIX/rc"; ok "a red or pending check: no fact" "$(rec)" "0:"
echo 2 > "$FIX/rc"; ok "an unread check: no fact" "$(rec)" "0:"
echo 0 > "$FIX/rc"; pr1 OPEN abc CONFLICTING; ok "a conflicting PR: no fact" "$(rec)" "0:"
pr1 OPEN abc MERGEABLE
echo '[{"state":"APPROVED"},{"state":"CHANGES_REQUESTED"},{"state":"COMMENTED"}]' > "$FIX/reviews-1.json"
ok "newest verdict requests changes: no fact" "$(rec)" "0:"
echo '[{"state":"CHANGES_REQUESTED"},{"state":"APPROVED"}]' > "$FIX/reviews-1.json"
ok "newest verdict approves: a fact" "$(rec)" "0:stackable $DEP abc"
pr1 CLOSED abc MERGEABLE; ok "no open PR: no fact, the old one dropped" "$(rec)" "0:"
pr1 OPEN abc MERGEABLE; base "pr_criteria: [ \"1 · 1\", \"2 · 2\" ]" "stacked: true"
ok "a pr_criteria slice with no PR yet: no fact (D387)" "$(rec)" "0:"
task task-001 in-review "pr: [ ]"; ok "no PR at all: no fact" "$(rec)" "0:"

echo "== stacked.sh follow: rebase, retarget on merge, closed unmerged =="
git init -q --bare -b main "$O"; git init -q -b main "$W"
g() { git -C "$W" "$@"; }
g config user.email t@example.invalid; g config user.name Tester; g config commit.gpgsign false
printf 'base\n' > "$W/a.txt"; g add -A; g commit -qm base; g remote add origin "$O"; g push -q origin main
g checkout -qb dep; printf 'dep\n' > "$W/d.txt"; g add -A; g commit -qm dep; g push -q origin dep
g checkout -qb stk; printf 'mine\n' > "$W/s.txt"; g add -A; g commit -qm mine; g push -q origin stk
oref() { git -C "$O" rev-parse "refs/heads/$1"; }
DEPH="$(oref dep)"; STKH="$(oref stk)"
BODY='## Description\n\nStacked on [demo#1](https://github.com/acme/demo/pull/1): mine.\n\n### Criteria\n'
pr2() { # <base> <head oid>
  jq -n --arg b "$1" --arg h "$2" --arg body "$(printf "$BODY")" '{state:"OPEN", baseRefName:$b, headRefName:"stk", headRefOid:$h,
    isCrossRepository:false, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", url:"https://github.com/acme/demo/pull/2", body:$body}' > "$FIX/pr-2.json"
}
echo '{"default_branch":"main"}' > "$FIX/repo.json"
fol() { ( cd "$TMP" && bash "$SC/stacked.sh" follow 2 --repo acme/demo --dir "$W" --instance "$B" "$@" ); }

pr2 dep "$STKH"; pr1 OPEN "$DEPH" MERGEABLE; echo '{"status":"ahead"}' > "$FIX/compare-$DEPH.json"
ok "base open, its head inside ours: current, nothing pushed" "$(fol | tail -n 1)/$(oref stk)" "stacked: PR 2 is current on dep/$STKH"

g checkout -q dep; printf 'dep2\n' >> "$W/d.txt"; g commit -qam dep2; g push -q origin dep; DEP2="$(oref dep)"
pr1 OPEN "$DEP2" MERGEABLE; echo '{"status":"diverged"}' > "$FIX/compare-$DEP2.json"
echo '[{"user":{"type":"User"},"id":7}]' > "$FIX/reviews-2.json"; : > "$FIX/gh.log"
out="$(fol)"; rc=$?
ok "base head moved: rebased onto it, exit 0" "$rc/$(git -C "$O" merge-base --is-ancestor "$DEP2" refs/heads/stk && echo on)" "0/on"
ok "…with an explicit lease from the old head (rebase-pr.sh)" "$(grep -c "rebased onto dep" <<<"$out")" 1
ok "…and a PR comment, since a person reviewed it" "$(grep -c 'pr comment 2 --repo acme/demo --body Rebased onto `dep`' "$FIX/comments")" 1
ok "…no retarget: the base stays dep" "$(jq -r .baseRefName "$FIX/pr-2.json")/$(grep -c 'pr edit' "$FIX/gh.log")" "dep/0"
STK2="$(oref stk)"; pr2 dep "$STK2"; rm -f "$FIX/comments" "$FIX/reviews-2.json"; echo '[]' > "$FIX/reviews-2.json"

g checkout -q main; g pull -q origin main 2>/dev/null; printf 'dep\n' > "$W/d.txt"; printf 'dep2\n' >> "$W/d.txt"
g add -A; g commit -qm 'dep (#1)'; g push -q origin main
pr1 MERGED "$DEP2" MERGEABLE; echo '{"status":"ahead"}' > "$FIX/compare-$DEP2.json"; : > "$FIX/gh.log"
out="$(fol)"; rc=$?
ok "base merged: exit 0, retargeted to the default branch" "$rc/$(jq -r .baseRefName "$FIX/pr-2.json")" "0/main"
ok "…retargeted BEFORE the push, so CI runs on main" "$(cat "$FIX/edit-at")" "$STK2"
ok "…a new head on top of main" "$([ "$(oref stk)" != "$STK2" ] && git -C "$O" merge-base --is-ancestor refs/heads/main refs/heads/stk && echo yes)" yes
ok "…replaying only our commit past the base's head" "$(git -C "$O" merge-base --is-ancestor "$DEP2" refs/heads/stk && echo carried || echo dropped)/$(git -C "$O" rev-list --count main..stk)" "dropped/1"
ok "…no comment: nobody reviewed it" "$([ -e "$FIX/comments" ] && echo posted || echo none)" none
pr2 main "$(oref stk)"; echo '{"status":"diverged"}' > "$FIX/compare-$DEP2.json"
ok "a second round on the merged base does nothing" "$(fol | tail -n 1)/$(grep -c 'pr edit' "$FIX/gh.log")" "stacked: base $URL1 merged; PR 2 is on main/1"

pr2 dep "$(oref stk)"; pr1 CLOSED "$DEP2" MERGEABLE; : > "$FIX/gh.log"; BEFORE="$(git -C "$O" for-each-ref)"
task task-003 in-review "depends_on: [ task-001 ]\nbranch: stk\npr: [ https://github.com/acme/demo/pull/2 ]"
out="$(fol --task "$P/tasks/task-003.md")"; rc=$?
ok "base closed unmerged: the stacked task back to ready" "$rc/$(grep -c '^status: ready$' "$P/tasks/task-003.md")" "0/1"
ok "…its branch and PR named for the tick report" "$(grep -c "branch stk and https://github.com/acme/demo/pull/2 kept" <<<"$out")" 1
ok "…nothing deleted, closed, retargeted or pushed" "$([ "$(git -C "$O" for-each-ref)" = "$BEFORE" ] && echo same)/$(grep -cE 'pr (close|edit)|delete' "$FIX/gh.log")" "same/0"
ok "…its pr: and branch: kept for the resume" "$(grep -c '^branch: stk$' "$P/tasks/task-003.md")$(grep -c 'pull/2' "$P/tasks/task-003.md")" 11

printf -- '---\ntype: Project\nstatus: active\nowner: example-user-008\n---\n' > "$P/project.md"
task task-003 in-review "branch: stk\npr: [ https://github.com/acme/demo/pull/2 ]"; : > "$FIX/gh.log"
out="$(fol --task "$P/tasks/task-003.md")"; rc=$?
ok "another owner's stacked PR: held, the task untouched (owner-gate.sh --write)" "$rc/$(grep -c '^status: in-review$' "$P/tasks/task-003.md")/$(grep -c 'compare' "$FIX/gh.log")" "1/1/0"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$P/project.md"

jq '.body = "## Description\n\nA plain PR."' "$FIX/pr-2.json" > "$FIX/e" && mv "$FIX/e" "$FIX/pr-2.json"
ok "a PR whose Description names no base is not stacked" "$(fol)" "stacked: PR 2 is not stacked"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
