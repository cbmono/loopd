#!/usr/bin/env bash
#
# sync-clone.test.sh — after a tick records a merge, the product clone's default branch is
# fast-forwarded: sync-clone.sh, run through `tick-wanted.sh merged`, the call step 5 makes.
# Real git against a local bare origin; each refusal is asserted on the clone's HEAD, branch and
# files, beside the printed line, and the same clone updates once the cause is gone.
set -uo pipefail
unset CDPATH

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/syncclone.XXXXXX")" || { echo "sync-clone.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name Fixture; git config --global user.email fixture@example.com
git config --global init.defaultBranch main
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got [%s] want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/bundle"; T="$B/projects/p/tasks"; mkdir -p "$T" "$TMP/repos"
printf '{ "reposRoot": "%s" }\n' "$TMP/repos" > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$B/projects/p/project.md"
task() { # <id> <pr: value>
  printf -- '---\ntype: Task\ntitle: "%s"\nkind: build\nstatus: done\npr: %s\nopen_questions: [ ]\n---\n' "$1" "$2" > "$T/$1.md"
}
URL=https://github.com/fixture-org/proj/pull
task task-001 "[ $URL/1 ]"

O="$TMP/origin.git"; W="$TMP/work"; C="$TMP/repos/proj"
git init -q --bare "$O"; git init -q "$W"; git -C "$W" remote add origin "$O"
merge() { printf '%s\n' "$1" > "$W/file"; git -C "$W" add file; git -C "$W" commit -qm "$1"; git -C "$W" push -q origin main; }
merge one
git clone -q "$O" "$C"
git -C "$C" remote set-url origin https://github.com/fixture-org/proj.git
git -C "$C" config "url.$O.insteadOf" https://github.com/fixture-org/proj.git

head_of() { git -C "$1" rev-parse HEAD; }
s8() { head_of "$1" | cut -c1-8; }
tick() { OUT="$(bash "$SC/tick-wanted.sh" merged --instance "$B" "$@" 2>&1)"; RC=$?; }
tick1() { tick "$T/task-001.md"; }
P="clone fixture-org/proj:"

echo "== a recorded merge updates the clone =="
from="$(s8 "$C")"; merge two; merge three
printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$TMP" > "$C/.git/hooks/post-merge"; chmod +x "$C/.git/hooks/post-merge"
tick1
ok "the clone's main is origin's" "$(head_of "$C")" "$(head_of "$W")"
ok "…and its checked-out file is the merged one" "$(cat "$C/file")" three
ok "…and one line says so" "$OUT" "$P fast-forwarded main by 2 commit(s), $from to $(s8 "$W")"
ok "…and tick-wanted.sh keeps its own exit code" "$RC" 1
ok "…and the clone's post-merge hook did not run" "$([ -e "$TMP/hook-ran" ] && echo ran || echo no)" no
tick1
ok "a second run: nothing to do, still one line" "$OUT" "$P already current — main is at $(s8 "$W")"

echo "== uncommitted changes =="
merge four; was="$(head_of "$C")"; echo mine > "$C/file"
tick1
ok "a modified file: HEAD and the file are untouched" "$(head_of "$C") $(cat "$C/file")" "$was mine"
ok "…and the line says why" "$OUT" "$P not updated — uncommitted changes on main"
git -C "$C" checkout -q -- file; echo new > "$C/untracked"
tick1
ok "an untracked file counts: untouched, same line" "$(head_of "$C") $OUT" "$was $P not updated — uncommitted changes on main"
rm "$C/untracked"; tick1
ok "clean again: it updates" "$(head_of "$C")" "$(head_of "$W")"

echo "== another branch checked out =="
merge five; was="$(head_of "$C")"; git -C "$C" checkout -qb topic
tick1
ok "the branch, its commit and main are untouched" \
  "$(git -C "$C" symbolic-ref --short HEAD) $(head_of "$C") $(git -C "$C" rev-parse main)" "topic $was $was"
ok "…and the line says why" "$OUT" "$P not updated — branch topic is checked out, not main"
git -C "$C" checkout -q --detach; tick1
ok "a detached HEAD: untouched, named" "$(git -C "$C" rev-parse main) $OUT" "$was $P not updated — a detached HEAD is checked out, not main"
git -C "$C" checkout -q main; tick1
ok "back on main: it updates" "$(head_of "$C")" "$(head_of "$W")"

echo "== a branch that cannot be fast-forwarded =="
merge six; echo x > "$C/local"; git -C "$C" add local; git -C "$C" commit -qm local; was="$(head_of "$C")"
tick1
ok "the local commit is untouched, no merge commit" "$(head_of "$C") $(git -C "$C" status --porcelain)" "$was "
ok "…and the line says why" "$OUT" "$P not updated — main cannot be fast-forwarded: it holds commits origin/main does not"
git -C "$C" reset -q --hard HEAD~1; tick1
ok "without that commit: it updates" "$(head_of "$C")" "$(head_of "$W")"

echo "== an ignored file the merge would start tracking =="
echo secret.txt > "$W/.gitignore"; git -C "$W" add .gitignore; merge ignoring; tick1
echo mine > "$C/secret.txt"; was="$(head_of "$C")"
echo theirs > "$W/secret.txt"; git -C "$W" add -f secret.txt; merge tracking
tick1
ok "the ignored file and HEAD are untouched" "$(cat "$C/secret.txt") $(head_of "$C")" "mine $was"
ok "…and one line says the merge was refused" "$(wc -l <<<"$OUT" | tr -d ' ') $(grep -c 'not updated — git merge --ff-only failed: .*secret.txt' <<<"$OUT")" "1 1"
rm "$C/secret.txt"; tick1
ok "without that file: it updates" "$(head_of "$C")" "$(head_of "$W")"

echo "== a failure prints one line and never changes the exit =="
sync() { OUT="$(bash "$SC/sync-clone.sh" --instance "$B" "$@" 2>&1)"; RC=$?; }
merge seven; was="$(head_of "$C")"; mv "$O" "$O.away"; sync "$T/task-001.md"
ok "origin unreachable: exit 0, untouched, one line" "$RC $(head_of "$C") $OUT" "0 $was $P not updated — origin could not be read"
mv "$O.away" "$O"; : > "$C/.git/index.lock"; sync "$T/task-001.md"
ok "git merge fails: exit 0, untouched, one line" \
  "$RC $(head_of "$C") $(wc -l <<<"$OUT" | tr -d ' ') $(grep -c 'not updated — git merge --ff-only failed: ' <<<"$OUT")" "0 $was 1 1"
rm "$C/.git/index.lock"
task task-002 "[ https://github.com/fixture-org/absent/pull/1 ]"; sync "$T/task-002.md"
ok "a repo with no clone" "$RC $OUT" "0 clone fixture-org/absent: not updated — no clone under reposRoot ('$TMP/repos')"
task task-003 "[ https://github.com/other-org/proj/pull/1 ]"; sync "$T/task-003.md"
ok "a clone of another org's repo with that name" "$RC $OUT $(head_of "$C")" "0 clone other-org/proj: not updated — the origin of $C is another repo $was"
task task-004 "[ ]"; sync "$T/task-004.md"
ok "a task with no pull request URL" "$RC $OUT" "0 clone: not updated — task-004.md records no pull request URL"

echo "== several tasks, one repo; a block-form pr: list =="
task task-005 "
  - \"$URL/5\"
  - $URL/6"
tick "$T/task-001.md" "$T/task-005.md"
ok "one line for the one repo, updated once" "$OUT" "$P fast-forwarded main by 1 commit(s), ${was:0:8} to $(s8 "$W")"
merge eight; tick "$T/task-005.md"
ok "the block form alone updates it" "$(head_of "$C") $(wc -l <<<"$OUT" | tr -d ' ')" "$(head_of "$W") 1"

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
