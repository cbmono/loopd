#!/usr/bin/env bash
#
# union-merge.test.sh — the append-only logs two clones both append to merge as a union of lines:
# init-bundle.sh writes the `merge=union` lines (root, and a mounted KB's own), push-commit.sh through
# ledger-fold.sh pull keeps both clones' lines in a ledger shard (an existing one, a new month's add/add,
# a dirty one under a stash) with no .gitattributes committed, an identical untracked .gitattributes does
# not stop the pull, and kb-sync.sh commit keeps both lines of a KB log. Reasoning: shared-bundle-two-clone-defects/task-003.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/union-merge.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/gitconfig" HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/cfg" LOOPD_KB_TIMEOUT=5
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR"
git config --global user.name tester; git config --global user.email tester@example.com
git config --global init.defaultBranch main

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2//$'\n'/ }"; pass=$((pass+1))
  else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "${2//$'\n'/ }" "${3//$'\n'/ }"; fail=$((fail+1)); fi
}
has() { grep -qxF -- "$2" "$1" 2>/dev/null && echo yes || echo no; }
attr() { git -C "$1" check-attr merge -- "$2" | sed 's/.*: //'; }
commit_all() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }
WANT='.loopd/log/*.md merge=union
.loopd/log.md merge=union
knowledge/log/*.md merge=union
knowledge/log.md merge=union'
NOTE="# merge=union keeps every clone's lines; safe only for append-only files."

echo "== init-bundle.sh writes the root .gitattributes, keeps what is there, and is idempotent =="
export TICK_LEDGER_NOW=2026-12-09T00:00:00Z
I="$TMP/fresh"; mkdir -p "$I"; git init -q "$I"; printf '*.png binary\n' >"$I/.gitattributes"
bash "$SCRIPTS/init-bundle.sh" --verbose "$I" </dev/null >"$TMP/init.out" 2>&1
ok "the four lines follow the line already there, no note" "$(cat "$I/.gitattributes")" "*.png binary
$WANT"
ok "…reported once"                               "$(grep -c '^  wrote .gitattributes (merge=union' "$TMP/init.out")" 1
ok "…git reads a shard and a KB log as union, not a project log" "$(attr "$I" .loopd/log/2026-12.md) $(attr "$I" knowledge/log.md) $(attr "$I" projects/p/log.md)" "union union unspecified"
ok "…the file is not ignored, so it can be tracked" "$(git -C "$I" check-ignore -q .gitattributes && echo ignored || echo tracked)" tracked
cp "$I/.gitattributes" "$TMP/ga1"
bash "$SCRIPTS/init-bundle.sh" --verbose "$I" </dev/null >"$TMP/init.out" 2>&1
ok "a second stamp changes nothing and says nothing" "$(cmp -s "$TMP/ga1" "$I/.gitattributes" && echo same)$(grep -c 'wrote .gitattributes' "$TMP/init.out")" same0
N="$TMP/nofile"; mkdir -p "$N"; git init -q "$N"
bash "$SCRIPTS/init-bundle.sh" --verbose "$N" </dev/null >/dev/null 2>&1
ok "a created .gitattributes opens with the append-only note" "$(cat "$N/.gitattributes")" "$NOTE
$WANT"
cp "$N/.gitattributes" "$TMP/ga2"; bash "$SCRIPTS/init-bundle.sh" --verbose "$N" </dev/null >/dev/null 2>&1
ok "…a second stamp leaves it byte-identical"   "$(cmp -s "$TMP/ga2" "$N/.gitattributes" && echo same)" same

echo
echo "== a mounted knowledge/ repo gets the lines relative to the mount =="
KB="$TMP/kb.git"; git init -q --bare "$KB"; git init -q "$TMP/kbseed"
mkdir -p "$TMP/kbseed/log"; printf '# KB log\n' >"$TMP/kbseed/log/2026-12.md"; printf 'kb\n' >"$TMP/kbseed/README.md"
commit_all "$TMP/kbseed" seed; git -C "$TMP/kbseed" push -q "$KB" HEAD:main
kb_bundle() { # <dir>
  mkdir -p "$1"; git init -q "$1"
  printf '{ "org": "acme", "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" },\n  "knowledge": { "repo": "%s", "path": "/", "ref": "main" } }\n' "$KB" >"$1/instance.config.json"
  commit_all "$1" bundle
  bash "$SCRIPTS/init-bundle.sh" --verbose "$1" </dev/null >"$TMP/init-kb.out" 2>&1
}
KA="$TMP/ka"; kb_bundle "$KA"
ok "knowledge/.gitattributes carries the mount-relative lines" "$(cat "$KA/knowledge/.gitattributes" 2>&1)" "$NOTE
/log/*.md merge=union
/log.md merge=union"
KW() { git --git-dir="$1/.loopd/kb.git" --work-tree="$1/knowledge" "${@:2}"; }
ok "…the KB repo reads its shard and its flat log as union" "$(KW "$KA" check-attr merge -- log/2026-12.md log.md | sed 's/.*: //' | tr '\n' ' ')" "union union "
ok "…a nested log.md is not caught by it"          "$(KW "$KA" check-attr merge -- findings/log.md | sed 's/.*: //')" unspecified

echo
echo "== two clones append to one KB log shard: kb-sync.sh commit keeps both lines =="
KB2="$TMP/kb2"; kb_bundle "$KB2"
rm -f "$KA/knowledge/.gitattributes" "$KB2/knowledge/.gitattributes"
printf -- '- 2026-12-09 a line from A\n' >>"$KA/knowledge/log/2026-12.md"
printf -- '- 2026-12-09 a line from B\n' >>"$KB2/knowledge/log/2026-12.md"
bash "$SCRIPTS/kb-sync.sh" --instance "$KA" commit --message "docs: A" -- knowledge/log/2026-12.md >/dev/null 2>&1
out="$(bash "$SCRIPTS/kb-sync.sh" --instance "$KB2" commit --message "docs: B" -- knowledge/log/2026-12.md 2>&1)"; rc=$?
ok "the second clone's commit exits 0"            "$rc" 0
ok "…the pushed shard holds both lines, no marker" "$(git --git-dir="$KB" show main:log/2026-12.md | grep -cE '^- 2026-12-09 a line from (A|B)$')$(git --git-dir="$KB" show main:log/2026-12.md | grep -c '<<<<<<<')" 20
ok "…no rebase left behind"                       "$(ls -d "$KB2/.loopd/kb.git/rebase-"* 2>/dev/null | wc -l | tr -d ' ')" 0
mkdir -p "$TMP/kbnounion"; cp -R "$SCRIPTS/." "$TMP/kbnounion/"
sed 's|KB_ATTRS="\$KB_UNION/attributes"|KB_ATTRS=""|' "$SCRIPTS/kb-sync.sh" >"$TMP/kbnounion/kb-sync.sh"
bash "$SCRIPTS/kb-sync.sh" --instance "$KA" pull >/dev/null 2>&1
printf -- '- 2026-12-09 a second line from A\n' >>"$KA/knowledge/log/2026-12.md"
printf -- '- 2026-12-09 a second line from B\n' >>"$KB2/knowledge/log/2026-12.md"
bash "$SCRIPTS/kb-sync.sh" --instance "$KA" commit --message "docs: A2" -- knowledge/log/2026-12.md >/dev/null 2>&1
ok "control: with no union lines the same race stops (exit 1)" "$(bash "$TMP/kbnounion/kb-sync.sh" --instance "$KB2" commit --message "docs: B2" -- knowledge/log/2026-12.md >/dev/null 2>&1; echo $?)" 1

echo
echo "== two clones append to one ledger shard: push-commit.sh keeps both, no .gitattributes committed =="
new_remote() { # <name>
  local s="$TMP/$1-seed"
  git init -q --bare "$TMP/$1.git"; git init -q "$s"; mkdir -p "$s/.loopd/log" "$s/projects" "$s/knowledge"
  printf '{ "group": "acme" }\n' >"$s/instance.config.json"; printf 'p\n' >"$s/projects/p.md"
  printf '* TICK 2026-12-01T00:00:00Z by x open: a\n' >"$s/.loopd/log/2026-12.md"; printf '# log\n' >"$s/knowledge/log.md"
  commit_all "$s" seed; git -C "$s" push -q "$TMP/$1.git" HEAD:main
  git --git-dir="$TMP/$1.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$TMP/$1.git" "$TMP/$1-a"; git clone -q "$TMP/$1.git" "$TMP/$1-b"
}
append() { printf '%s\n' "$3" >>"$TMP/$1/$2"; }
new_remote r1
append r1-a .loopd/log/2026-12.md '* TICK 2026-12-09T01:00:00Z by a open: a1'; append r1-a knowledge/log.md '- from a'
commit_all "$TMP/r1-a" a; git -C "$TMP/r1-a" push -q
append r1-b .loopd/log/2026-12.md '* TICK 2026-12-09T02:00:00Z by b open: b1'; append r1-b knowledge/log.md '- from b'
commit_all "$TMP/r1-b" b
bash "$SCRIPTS/push-commit.sh" "$TMP/r1-b" 2>"$TMP/err"; rc=$?
ok "the second clone's push-commit.sh exits 0"    "$rc:$(cat "$TMP/err")" "0:"
S="$(git --git-dir="$TMP/r1.git" show main:.loopd/log/2026-12.md)"
ok "…the pushed shard holds both lines"           "$(grep -cE 'open: (a1|b1)$' <<<"$S")" 2
ok "…and knowledge/log.md both lines"             "$(git --git-dir="$TMP/r1.git" show main:knowledge/log.md | grep -cE '^- from (a|b)$')" 2
ok "…with no .gitattributes anywhere"             "$(git --git-dir="$TMP/r1.git" ls-tree --name-only main .gitattributes)$(ls "$TMP/r1-b/.gitattributes" 2>/dev/null)" ""


echo
echo "== two clones append two tick lines each to one shard: B's ledger-fold.sh pull keeps all four =="
new_remote r8
for n in 1 2; do append r8-a .loopd/log/2026-12.md "* TICK 2026-12-09T0$n:00:00Z by a open: a$n"; append r8-b .loopd/log/2026-12.md "* TICK 2026-12-09T0$n:30:00Z by b open: b$n"; done
commit_all "$TMP/r8-a" a; git -C "$TMP/r8-a" push -q; commit_all "$TMP/r8-b" b
bash "$SCRIPTS/ledger-fold.sh" pull "$TMP/r8-b" 2>"$TMP/err"; rc=$?
ok "ledger-fold.sh pull exits 0"                  "$rc:$(cat "$TMP/err")" "0:"
ok "…the shard holds every line from both clones, no marker" "$(grep -cE 'open: (a1|a2|b1|b2)$' "$TMP/r8-b/.loopd/log/2026-12.md")$(grep -c '<<<<<<<' "$TMP/r8-b/.loopd/log/2026-12.md")" 40
ok "…no rebase left behind"                       "$(ls -d "$TMP/r8-b/.git/rebase-"* 2>/dev/null | wc -l | tr -d ' ')" 0

mkdir -p "$TMP/nounion"; cp -R "$SCRIPTS/." "$TMP/nounion/"
sed 's|^union_attrs "\$WORK/attributes"|: >"$WORK/attributes"|' "$SCRIPTS/ledger-fold.sh" >"$TMP/nounion/ledger-fold.sh"
new_remote r0
append r0-a .loopd/log/2026-12.md '* TICK 2026-12-09T01:00:00Z by a open: a1'; commit_all "$TMP/r0-a" a; git -C "$TMP/r0-a" push -q
append r0-b .loopd/log/2026-12.md '* TICK 2026-12-09T02:00:00Z by b open: b1'; commit_all "$TMP/r0-b" b
ok "control: with no union lines the same race stops (exit 4)" "$(bash "$TMP/nounion/push-commit.sh" "$TMP/r0-b" >/dev/null 2>&1; echo $?)" 4

echo
echo "== add/add: both clones open a new month's shard =="
new_remote r2
append r2-a .loopd/log/2027-01.md '* TICK 2027-01-01T00:10:00Z by a open: a'; commit_all "$TMP/r2-a" a; git -C "$TMP/r2-a" push -q
append r2-b .loopd/log/2027-01.md '* TICK 2027-01-01T00:20:00Z by b open: b'; commit_all "$TMP/r2-b" b
bash "$SCRIPTS/push-commit.sh" "$TMP/r2-b" 2>"$TMP/err"; rc=$?
ok "push-commit.sh exits 0"                       "$rc:$(cat "$TMP/err")" "0:"
ok "…the new shard holds both opens"              "$(git --git-dir="$TMP/r2.git" show main:.loopd/log/2027-01.md | grep -cE 'by (a|b) open')" 2

echo
echo "== a dirty shard under the pull: stashed, unioned, restored (task-002's refusal lifted for union paths) =="
new_remote r3
append r3-a .loopd/log/2026-12.md '* TICK 2026-12-09T01:00:00Z by a open: a1'; commit_all "$TMP/r3-a" a; git -C "$TMP/r3-a" push -q
append r3-b projects/p.md 'b edit'; git -C "$TMP/r3-b" commit -qam "feat: b"
append r3-b .loopd/log/2026-12.md '* TICK 2026-12-09T02:00:00Z by b open: live'
bash "$SCRIPTS/push-commit.sh" "$TMP/r3-b" 2>"$TMP/err"; rc=$?
ok "push-commit.sh exits 0"                       "$rc:$(cat "$TMP/err")" "0:"
ok "…the commit is pushed"                        "$(git --git-dir="$TMP/r3.git" log -1 --format=%s main)" "feat: b"
ok "…the shard on disk has the pulled line and the live one" "$(has "$TMP/r3-b/.loopd/log/2026-12.md" '* TICK 2026-12-09T01:00:00Z by a open: a1')$(has "$TMP/r3-b/.loopd/log/2026-12.md" '* TICK 2026-12-09T02:00:00Z by b open: live')" yesyes
ok "…the live line is still uncommitted, no stash left" "$(git -C "$TMP/r3-b" status --porcelain --untracked-files=no)|$(git -C "$TMP/r3-b" stash list | wc -l | tr -d ' ')" " M .loopd/log/2026-12.md|0"
new_remote r4
append r4-a projects/p.md 'a edit'; commit_all "$TMP/r4-a" a; git -C "$TMP/r4-a" push -q
printf '%s\n' "$WANT" >"$TMP/r4-b/.gitattributes"
append r4-b .loopd/log/2026-12.md '* TICK 2026-12-09T02:00:00Z by b open: x'; commit_all "$TMP/r4-b" b
append r4-b projects/p.md 'b dirty'
out="$(bash "$SCRIPTS/push-commit.sh" "$TMP/r4-b" 2>&1)"; rc=$?
ok "a dirty path that is NOT a log still refuses: exit 4" "$rc:$(grep -c 'which the upstream also changed' <<<"$out")" "4:1"

echo
echo "== an untracked .gitattributes identical to the one the pull brings does not stop it =="
new_remote r5
printf '%s\n' "$WANT" >"$TMP/r5-a/.gitattributes"; commit_all "$TMP/r5-a" "chore: seed"; git -C "$TMP/r5-a" push -q
printf '%s\n' "$WANT" >"$TMP/r5-b/.gitattributes"
append r5-b projects/p.md 'b edit'; git -C "$TMP/r5-b" commit -qam "feat: b"
bash "$SCRIPTS/push-commit.sh" "$TMP/r5-b" 2>"$TMP/err"; rc=$?
ok "push-commit.sh exits 0"                       "$rc:$(cat "$TMP/err")" "0:"
ok "…the file is now the tracked one"             "$(git -C "$TMP/r5-b" ls-files .gitattributes)|$(git -C "$TMP/r5-b" status --porcelain)" ".gitattributes|"
new_remote r6
printf '%s\n' "$WANT" >"$TMP/r6-a/.gitattributes"; append r6-a projects/p.md 'a'; commit_all "$TMP/r6-a" a; git -C "$TMP/r6-a" push -q
printf '%s\n' "$WANT" >"$TMP/r6-b/.gitattributes"
append r6-b projects/p.md 'b'; git -C "$TMP/r6-b" commit -qam b
ok "a real conflict beside it: exit 4"            "$(bash "$SCRIPTS/push-commit.sh" "$TMP/r6-b" >/dev/null 2>&1; echo $?)" 4
ok "…and the untracked file is put back"          "$(cat "$TMP/r6-b/.gitattributes" 2>&1)|$(git -C "$TMP/r6-b" ls-files .gitattributes)" "$WANT|"
new_remote r7
printf '%s\n' "$WANT" >"$TMP/r7-a/.gitattributes"; commit_all "$TMP/r7-a" a; git -C "$TMP/r7-a" push -q
printf 'mine\n' >"$TMP/r7-b/.gitattributes"; append r7-b projects/p.md 'b'; git -C "$TMP/r7-b" commit -qam b
ok "a DIFFERENT untracked .gitattributes still stops it: exit 4" "$(bash "$SCRIPTS/push-commit.sh" "$TMP/r7-b" >/dev/null 2>&1; echo $?)" 4
ok "…and is left as it was"                       "$(cat "$TMP/r7-b/.gitattributes")" mine

echo
echo "== init adopts the upstream's .gitattributes before it writes =="
new_remote r9
printf '%s\n' "$NOTE" "$WANT" >"$TMP/r9-a/.gitattributes"; commit_all "$TMP/r9-a" a; git -C "$TMP/r9-a" push -q
printf '%s\n' '.loopd/log/*.md merge=union' >"$TMP/r9-b/.gitattributes"
bash "$SCRIPTS/init-bundle.sh" --verbose "$TMP/r9-b" </dev/null >"$TMP/init.out" 2>&1
ok "a file holding only union lines becomes the upstream's" "$(cmp -s "$TMP/r9-a/.gitattributes" "$TMP/r9-b/.gitattributes" && echo same)|$(grep -c '^  adopt .gitattributes' "$TMP/init.out")" "same|1"
new_remote r10
printf '%s\n' "$NOTE" "$WANT" >"$TMP/r10-a/.gitattributes"; commit_all "$TMP/r10-a" a; git -C "$TMP/r10-a" push -q
printf '*.png binary\n' >"$TMP/r10-b/.gitattributes"
bash "$SCRIPTS/init-bundle.sh" --verbose "$TMP/r10-b" </dev/null >"$TMP/init.out" 2>&1
ok "a file with a line of its own is kept, the lines appended" "$(cat "$TMP/r10-b/.gitattributes")|$(grep -c '^  adopt' "$TMP/init.out")" "*.png binary
$WANT|0"

git -C "$TMP/r10-b" remote set-url origin "$TMP/gone.git"
bash "$SCRIPTS/init-bundle.sh" --verbose "$TMP/r10-b" </dev/null >"$TMP/init.out" 2>&1
ok "offline: the adopt is skipped in one line"    "$(grep -c '^  skip  adopt .gitattributes (the fetch failed)$' "$TMP/init.out")" 1
ok "no upstream: skipped in one line"              "$(bash "$SCRIPTS/init-bundle.sh" --verbose "$N" </dev/null 2>&1 | grep -c '^  skip  adopt .gitattributes (no upstream)$')" 1

new_remote r12
printf '%s\n' "$WANT" >"$TMP/r12-b/.gitattributes"
bash "$SCRIPTS/init-bundle.sh" --verbose "$TMP/r12-b" </dev/null >"$TMP/init.out" 2>&1
ok "an earlier stamp's untracked lines: nothing added, still committed" "$(grep -c 'wrote .gitattributes' "$TMP/init.out")|$(git -C "$TMP/r12-b" ls-files .gitattributes)|$(git -C "$TMP/r12-b" status --porcelain -- .gitattributes)" "0|.gitattributes|"

echo
echo "== both clones stamp before either pushes: one file, both push =="
new_remote r11
for c in a b; do bash "$SCRIPTS/init-bundle.sh" "$TMP/r11-$c" </dev/null >"$TMP/init-$c.out" 2>&1; done
ok "each clone committed its stamp"               "$(grep -c '^  commit  [0-9]* stamp file(s), not pushed$' "$TMP/init-a.out" "$TMP/init-b.out" | sed 's/.*://' | tr '\n' ' ')" "1 1 "
bash "$SCRIPTS/push-commit.sh" "$TMP/r11-a" 2>"$TMP/err"; rc=$?
ok "A pushes"                                      "$rc:$(cat "$TMP/err")" "0:"
bash "$SCRIPTS/push-commit.sh" "$TMP/r11-b" 2>"$TMP/err"; rc=$?
ok "B pushes after it, exit 0"                     "$rc:$(cat "$TMP/err")" "0:"
ok "…one .gitattributes: B's equals the remote's"  "$(git --git-dir="$TMP/r11.git" show main:.gitattributes | cmp -s - "$TMP/r11-b/.gitattributes" && echo same)" same
ok "…only the two files naming the clone's own path stay uncommitted" "$(git -C "$TMP/r11-b" status --porcelain | tr '\n' ' ')|$(grep -c "^  not committed: .claude/settings.json acme.code-workspace (names this clone's own path)$" "$TMP/init-b.out")" "?? .claude/settings.json ?? acme.code-workspace |1"

echo
echo "== both unpushed, DIFFERENT files: A fresh; B holds an earlier stamp's untracked lines (r13) or a committed hand-written one (r14) =="
for r in r13 r14; do
  new_remote "$r"
  printf '%s\n' "$WANT" >"$TMP/$r-b/.gitattributes"
done
printf '%s\n' '*.png binary' >>"$TMP/r14-b/.gitattributes"; commit_all "$TMP/r14-b" "hand-written attributes"
for r in r13 r14; do
  for c in a b; do bash "$SCRIPTS/init-bundle.sh" "$TMP/$r-$c" </dev/null >"$TMP/init-$c.out" 2>&1; done
  ok "$r: the two committed files differ"           "$(git -C "$TMP/$r-a" show HEAD:.gitattributes | cmp -s - "$TMP/$r-b/.gitattributes" || echo differ)" differ
  bash "$SCRIPTS/push-commit.sh" "$TMP/$r-a" 2>"$TMP/err"; rc=$?
  ok "$r: A pushes"                                  "$rc:$(cat "$TMP/err")" "0:"
  bash "$SCRIPTS/push-commit.sh" "$TMP/$r-b" 2>"$TMP/err"; rc=$?
  ok "$r: B pushes after it, exit 0, no rebase left" "$rc:$(cat "$TMP/err")|$(ls -d "$TMP/$r-b/.git/rebase-"* 2>/dev/null)" "0:|"
  ok "$r: …B's .gitattributes equals the remote's"   "$(git --git-dir="$TMP/$r.git" show main:.gitattributes | cmp -s - "$TMP/$r-b/.gitattributes" && echo same)" same
  git -C "$TMP/$r-a" pull -q --ff-only 2>/dev/null
  ok "$r: …A fast-forwards to the same file"         "$(cmp -s "$TMP/$r-a/.gitattributes" "$TMP/$r-b/.gitattributes" && echo same)" same
done
ok "r13: the result is A's file, the note first"   "$(head -1 "$TMP/r13-b/.gitattributes")|$(tail -n +2 "$TMP/r13-b/.gitattributes")" "# merge=union keeps every clone's lines; safe only for append-only files.|$WANT"
append r13-a .gitattributes '*.pdf binary'; commit_all "$TMP/r13-a" a; git -C "$TMP/r13-a" push -q
append r13-b .gitattributes '*.zip binary'; commit_all "$TMP/r13-b" b
bash "$SCRIPTS/push-commit.sh" "$TMP/r13-b" 2>"$TMP/err"; rc=$?
ok "…but both editing a tracked one still stops: exit 4, rebase aborted" "$rc|$(ls -d "$TMP/r13-b/.git/rebase-"* 2>/dev/null)|$(tail -n 1 "$TMP/r13-b/.gitattributes")" "4||*.zip binary"
ok "r14: B's hand-written line is kept, after A's" "$(tail -n 1 "$TMP/r14-b/.gitattributes")|$(grep -c 'merge=union$' "$TMP/r14-b/.gitattributes")" "*.png binary|4"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
