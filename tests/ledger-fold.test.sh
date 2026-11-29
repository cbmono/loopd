#!/usr/bin/env bash
#
# ledger-fold.test.sh — plugin/scripts/ledger-fold.sh against real two-clone repos: the
# init migration (split, month per line, no line lost, no-op rerun, its three refusals,
# the second clone), the pull fold (DU and UD, several commits, an empty pick, any other
# conflict aborted, a foreign rebase left alone), the tick's heal of a straggler, and the
# init-bundle.sh / refresh-seeds.sh seed guards. Reasoning: bound-loopd-dir-growth/task-004.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FOLD="$REPO/plugin/scripts/ledger-fold.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/ledger-fold.XXXXXX")" || {
  echo "ledger-fold.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/gitconfig" HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/cfg"
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR"
git config --global user.name tester; git config --global user.email tester@example.com
git config --global init.defaultBranch main; git config --global pull.rebase true

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2//$'\n'/ }"; pass=$((pass+1))
  else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "${2//$'\n'/ }" "${3//$'\n'/ }"; fail=$((fail+1)); fi
}
has() { grep -qxF -- "$2" "$1" 2>/dev/null && echo yes || echo no; } # <file> <whole line>
shards() { cat "$1"/.loopd/log/[0-9]*.md; }
head_of() { git -C "$1" rev-parse HEAD; }

ledger() {
  cat <<'EOF'
# Activity Log

Chronological history of the control panel, newest first.

## 2026-11-03 — project added: p2

* **added** — second project. Added 2026-11-03T10:00:00Z by x.
undated line under the november heading

## 2026-10-20 — project added: p1

* **added** — first project. Added 2026-10-20T09:00:00Z by x.
* POST-TICK 2026-11-01T00:00:00Z a november note under the october heading

* TICK 2026-09-30T23:00:00Z by x open: a
* TICK 2026-09-30T23:00:00Z by x close: a
* TICK 2026-11-02T00:00:00Z by x open: b

* TICK 2026-11-02T00:00:00Z by x close: b

## Notes
* TICK 2026-12-01T00:00:00Z by x open: c
follows c
EOF
}
undated_tail() { printf '%s\n' 'undated line after a TICK, no heading above it'; }

# A bare remote holding one bundle; clones of it are the machines sharing it.
new_remote() { # <name> [<ledger generator>]
  local r="$TMP/$1.git" s="$TMP/$1-seed" gen="${2:-}"
  git init -q --bare "$r"; git init -q "$s"
  mkdir -p "$s/.loopd" "$s/projects"
  printf '{}\n' >"$s/instance.config.json"; printf 'status: draft\n' >"$s/projects/task.md"
  if [ -n "$gen" ]; then "$gen" >"$s/.loopd/log.md"; else { undated_tail; ledger; } >"$s/.loopd/log.md"; fi
  git -C "$s" add -A; git -C "$s" commit -qm seed; git -C "$s" push -q "$r" HEAD:main
  git --git-dir="$r" symbolic-ref HEAD refs/heads/main
}
clone() { git clone -q "$TMP/$1.git" "$TMP/$2"; }
commit_all() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }

echo "== migrate: split, month per line, one pushed commit =="
new_remote r1; clone r1 a
cp "$TMP/a/.loopd/log.md" "$TMP/flat"
out="$(bash "$FOLD" migrate "$TMP/a" 2>&1)"; rc=$?
ok "exit 0"                                       "$rc" 0
ok "the flat file is gone"                        "$([ -e "$TMP/a/.loopd/log.md" ] && echo yes || echo no)" no
ok "four monthly shards"                          "$(ls "$TMP/a/.loopd/log" | tr '\n' ' ')" "2026-09.md 2026-10.md 2026-11.md 2026-12.md "
ok "no line lost: sorted flat = sorted shards"    "$(cmp -s <(LC_ALL=C sort "$TMP/flat") <(shards "$TMP/a" | LC_ALL=C sort) && echo yes)" yes
ok "one commit, exactly the flat file and shards" "$(git -C "$TMP/a" show --no-renames --name-status --format= HEAD | tr '\t\n' ': ')" \
  "D:.loopd/log.md A:.loopd/log/2026-09.md A:.loopd/log/2026-10.md A:.loopd/log/2026-11.md A:.loopd/log/2026-12.md "
ok "pushed at once"                               "$(git -C "$TMP/a" rev-parse origin/main)" "$(head_of "$TMP/a")"
ok "the tree is clean"                            "$(git -C "$TMP/a" status --porcelain)" ""
S="$TMP/a/.loopd/log"
ok "a TICK line by its own timestamp"             "$(has "$S/2026-09.md" '* TICK 2026-09-30T23:00:00Z by x open: a')" yes
ok "POST-TICK by its timestamp, not its heading"  "$(has "$S/2026-11.md" '* POST-TICK 2026-11-01T00:00:00Z a november note under the october heading')" yes
ok "an Added line by its own timestamp"           "$(has "$S/2026-10.md" '* **added** — first project. Added 2026-10-20T09:00:00Z by x.')" yes
ok "an undated line by its heading"               "$(has "$S/2026-11.md" 'undated line under the november heading')" yes
ok "a leading undated line joins the oldest month" "$(has "$S/2026-09.md" 'undated line after a TICK, no heading above it')" yes
ok "the seed header goes to the oldest month"     "$(has "$S/2026-09.md" '# Activity Log')" yes
ok "an undated line under no date heading follows the TICK before it" "$(has "$S/2026-12.md" 'follows c')" yes
ok "each shard keeps the original relative order" \
  "$(grep -xF -f <(grep . "$S/2026-11.md") "$TMP/flat" | cmp -s - <(grep . "$S/2026-11.md") && echo yes)" yes

echo "== migrate: a second run is a no-op =="
before="$(head_of "$TMP/a")"
out="$(bash "$FOLD" migrate "$TMP/a" 2>&1)"; rc=$?
ok "exit 0, silent"                               "$rc:$out" "0:"
ok "no commit"                                    "$(head_of "$TMP/a")" "$before"
ok "no file changed"                              "$(git -C "$TMP/a" status --porcelain)" ""

echo "== migrate: a clone that pulls the migration changes nothing =="
new_remote r2; clone r2 m; clone r2 n
bash "$FOLD" migrate "$TMP/m" >/dev/null 2>&1
out="$(bash "$FOLD" migrate "$TMP/n" 2>&1)"; rc=$?
ok "exit 0, says another clone migrated"          "$rc:$out" "0:keep .loopd/log/ (migrated by another clone)"
ok "no commit of its own"                         "$(head_of "$TMP/n")" "$(head_of "$TMP/m")"
ok "and no flat file"                             "$([ -e "$TMP/n/.loopd/log.md" ] && echo yes || echo no)" no

echo "== migrate: refusals change nothing =="
refused() { # <clone> <expected stderr fragment> — rc, unchanged HEAD and ledger, the reason
  local c="$TMP/$1" h; h="$(head_of "$c")"; cp "$c/.loopd/log.md" "$TMP/before"
  out="$(bash "$FOLD" migrate "$c" 2>&1)"; rc=$?
  printf '%s|%s|%s|%s' "$rc" "$([ "$(head_of "$c")" = "$h" ] && echo same)" \
    "$(cmp -s "$TMP/before" "$c/.loopd/log.md" && [ ! -d "$c/.loopd/log" ] && echo kept)" \
    "$(grep -qF -- "$2" <<<"$out" && echo named)"
}
new_remote r3; clone r3 d
printf 'edited\n' >>"$TMP/d/projects/task.md"
ok "a dirty tracked tree"                         "$(refused d 'tracked files are uncommitted')" "1|same|kept|named"
git -C "$TMP/d" checkout -q -- projects/task.md
: >"$TMP/d/.loopd/.tick-lock"
ok "a held tick lock"                             "$(refused d 'the tick lock is held')" "1|same|kept|named"
rm -f "$TMP/d/.loopd/.tick-lock"
clone r3 d2; printf 'theirs\n' >"$TMP/d2/projects/task.md"; commit_all "$TMP/d2" theirs; git -C "$TMP/d2" push -q
printf 'mine\n' >"$TMP/d/projects/task.md"; commit_all "$TMP/d" mine
ok "a pull that conflicts"                        "$(refused d 'the pull failed')" "1|same|kept|named"
git -C "$TMP/d" reset -q --hard origin/main
mkdir -p "$TMP/shim"; printf '#!/bin/sh\nfor a; do [ "$a" = pull ] && exit 0; done\nexec "%s" "$@"\n' "$(command -v git)" >"$TMP/shim/git"; chmod +x "$TMP/shim/git"
printf 'more\n' >>"$TMP/d2/projects/task.md"; commit_all "$TMP/d2" more; git -C "$TMP/d2" push -q; git -C "$TMP/d" fetch -q
ok "behind its upstream after the pull"           "$(PATH="$TMP/shim:$PATH" refused d 'the branch is behind')" "1|same|kept|named"
out="$(bash "$FOLD" migrate "$TMP/d" 2>&1)"; rc=$?
ok "…and the same clone, clean and current, migrates" "$rc:$([ -d "$TMP/d/.loopd/log" ] && echo split)" "0:split"

echo "== pull: DU — an old clone's appends fold into the pushed shards =="
new_remote r4; clone r4 old; clone r4 new
bash "$FOLD" migrate "$TMP/new" >/dev/null 2>&1
L="$TMP/old/.loopd/log.md"
{ printf '## 2026-12-05 — project added: p3\n\n* **added** — prepended. Added 2026-12-05T08:00:00Z by y.\n\n'; cat "$L"; } >"$L.n" && mv "$L.n" "$L"
awk '{ print } /open: b$/ { print "* TICK 2026-11-02T00:00:00Z by x note: inserted mid-file" }' "$L" >"$L.n" && mv "$L.n" "$L"
commit_all "$TMP/old" "tick one"
printf '* TICK 2026-12-06T00:00:00Z by y open: d\n' >>"$L"; commit_all "$TMP/old" "tick two"
printf '* TICK 2026-12-06T00:00:00Z by y open: d\n' >>"$L"; commit_all "$TMP/old" "tick three, a duplicate"
printf 'plain change\n' >>"$TMP/old/projects/task.md"; commit_all "$TMP/old" "unrelated"
cp "$L" "$TMP/oldflat"
out="$(bash "$FOLD" pull "$TMP/old" 2>&1)"; rc=$?
S="$TMP/old/.loopd/log"
ok "exit 0"                                       "$rc" 0
ok "reports the fold"                             "$out" "folded 6 late line(s) from 3 commit(s) into .loopd/log/"
ok "no rebase left, no conflict"                  "$([ -d "$TMP/old/.git/rebase-merge" ] && echo y)$(git -C "$TMP/old" ls-files -u)" ""
ok "the flat file stays deleted"                  "$([ -e "$L" ] && echo yes || echo no)" no
ok "a prepended section by its timestamp"         "$(has "$S/2026-12.md" '* **added** — prepended. Added 2026-12-05T08:00:00Z by y.')" yes
ok "an undated prepended line by its heading"     "$(has "$S/2026-12.md" '## 2026-12-05 — project added: p3')" yes
ok "a close inserted mid-file joins its month"    "$(has "$S/2026-11.md" '* TICK 2026-11-02T00:00:00Z by x note: inserted mid-file')" yes
ok "a TICK already in the shard is not added twice" "$(grep -cxF '* TICK 2026-12-06T00:00:00Z by y open: d' "$S/2026-12.md")" 1
ok "the pick the dedupe emptied is skipped"       "$(git -C "$TMP/old" log --format=%s origin/main..HEAD | tr '\n' ',')" "unrelated,tick two,tick one,"
ok "the unrelated change survives"                "$(tail -1 "$TMP/old/projects/task.md")" "plain change"
ok "nothing lost: every late line is in a shard"  "$(grep -vxF -f <(shards "$TMP/old") "$TMP/oldflat" | wc -l | tr -d ' ')" 0

echo "== pull: UD — the migrating clone replays over pushed appends (push-commit.sh) =="
new_remote r5; clone r5 mig; clone r5 app
git -C "$TMP/mig" branch -q --unset-upstream
bash "$FOLD" migrate "$TMP/mig" >/dev/null 2>&1
git -C "$TMP/mig" branch -q --set-upstream-to=origin/main
L="$TMP/app/.loopd/log.md"
awk '{ print } /open: a$/ { print "* TICK 2026-09-30T23:00:00Z by x note: inserted beside a" }' "$L" >"$L.n" && mv "$L.n" "$L"
{ printf '## 2026-12-07 — project added: p4\n'; cat "$L"; } >"$L.n" && mv "$L.n" "$L"
commit_all "$TMP/app" appended; git -C "$TMP/app" push -q
bash "$REPO/plugin/scripts/push-commit.sh" "$TMP/mig" 2>"$TMP/err"; rc=$?
S="$TMP/mig/.loopd/log"
ok "push-commit.sh exits 0"                       "$rc:$(cat "$TMP/err")" "0:"
ok "the migration is pushed over the appends"     "$(git -C "$TMP/mig" rev-parse origin/main)" "$(head_of "$TMP/mig")"
ok "the flat file stays deleted"                  "$(git -C "$TMP/mig" ls-files .loopd/log.md)" ""
ok "a line inserted beside its open joins its month" "$(has "$S/2026-09.md" '* TICK 2026-09-30T23:00:00Z by x note: inserted beside a')" yes
ok "a prepended heading by its date"              "$(has "$S/2026-12.md" '## 2026-12-07 — project added: p4')" yes

echo "== pull: one month dominates, so git would read the migration as a rename =="
nov_only() { printf '# Activity Log\n\n'; for i in 01 02 03 04 05 06 07 08 09 10; do printf '* TICK 2026-11-%sT00:00:00Z by x open: n%s\n' "$i" "$i"; done; }
nov_dec() { nov_only; for i in 11 12 13 14 15 16 17 18 19 20; do printf '* TICK 2026-11-%sT00:00:00Z by x open: n%s\n' "$i" "$i"; done
  for i in 01 02 03; do printf '* TICK 2026-12-%sT00:00:00Z by x open: d%s\n' "$i" "$i"; done; }
late='* TICK 2026-12-20T00:00:00Z by y open: late'
for gen in nov_only nov_dec; do
  new_remote "r$gen" "$gen"; clone "r$gen" "o$gen"; clone "r$gen" "n$gen"
  bash "$FOLD" migrate "$TMP/n$gen" >/dev/null 2>&1
  printf '%s\n' "$late" >>"$TMP/o$gen/.loopd/log.md"; commit_all "$TMP/o$gen" late
  out="$(bash "$FOLD" pull "$TMP/o$gen" 2>&1)"; rc=$?
  S="$TMP/o$gen/.loopd/log"
  ok "DU $gen: exit 0, the late line folded"       "$rc:$out" "0:folded 1 late line(s) from 1 commit(s) into .loopd/log/"
  ok "DU $gen: the late line is in its own month"  "$(has "$S/2026-12.md" "$late"):$(has "$S/2026-11.md" "$late")" "yes:no"
  ok "DU $gen: the flat file stays deleted"        "$(git -C "$TMP/o$gen" ls-files .loopd/log.md)" ""
done
new_remote rud nov_dec; clone rud umig; clone rud uapp
git -C "$TMP/umig" branch -q --unset-upstream
bash "$FOLD" migrate "$TMP/umig" >/dev/null 2>&1
git -C "$TMP/umig" branch -q --set-upstream-to=origin/main
printf '%s\n' "$late" >>"$TMP/uapp/.loopd/log.md"; commit_all "$TMP/uapp" late; git -C "$TMP/uapp" push -q
out="$(bash "$FOLD" pull "$TMP/umig" 2>&1)"; rc=$?
S="$TMP/umig/.loopd/log"
ok "UD nov_dec: exit 0, the late line folded"    "$rc:$out" "0:folded 1 late line(s) from 1 commit(s) into .loopd/log/"
ok "UD nov_dec: the late line is in its own month" "$(has "$S/2026-12.md" "$late"):$(has "$S/2026-11.md" "$late")" "yes:no"
ok "UD nov_dec: the flat file stays deleted"     "$(git -C "$TMP/umig" ls-files .loopd/log.md)$([ -e "$TMP/umig/.loopd/log.md" ] && echo present)" ""

echo "== pull: any other conflict aborts its own rebase; a foreign one is left alone =="
new_remote r6; clone r6 x; clone r6 y
bash "$FOLD" migrate "$TMP/x" >/dev/null 2>&1
printf 'x\n' >"$TMP/x/projects/task.md"; commit_all "$TMP/x" x; git -C "$TMP/x" push -q
printf '* TICK 2026-12-08T00:00:00Z by y open: e\n' >>"$TMP/y/.loopd/log.md"; printf 'y\n' >"$TMP/y/projects/task.md"
commit_all "$TMP/y" y
h="$(head_of "$TMP/y")"
out="$(bash "$FOLD" pull "$TMP/y" 2>&1)"; rc=$?
ok "exit 1"                                       "$rc" 1
ok "names the other conflicted path"              "$(grep -c 'conflict: projects/task.md' <<<"$out")" 1
ok "its rebase is aborted, HEAD unchanged"        "$([ -d "$TMP/y/.git/rebase-merge" ] && echo y)$(head_of "$TMP/y")" "$h"
ok "the flat file is untouched"                   "$(tail -1 "$TMP/y/.loopd/log.md")" "* TICK 2026-12-08T00:00:00Z by y open: e"
git -C "$TMP/y" fetch -q; git -C "$TMP/y" rebase -q origin/main >/dev/null 2>&1
out="$(bash "$FOLD" pull "$TMP/y" 2>&1)"; rc=$?
ok "a rebase it did not start: exit 3, left alone" "$rc:$([ -d "$TMP/y/.git/rebase-merge" ] && echo kept)" "3:kept"
git -C "$TMP/y" rebase --abort
out="$(bash "$FOLD" pull "$TMP/x" 2>&1)"; rc=$?
ok "an up-to-date pull: exit 0, silent"           "$rc:$out" "0:"

echo "== heal: a straggler's flat file beside the shards =="
new_remote r7; clone r7 h
bash "$FOLD" migrate "$TMP/h" >/dev/null 2>&1
S="$TMP/h/.loopd/log"
shards "$TMP/h" >"$TMP/shards-before"
printf '# Activity Log\n\n* TICK 2026-11-02T00:00:00Z by x open: b\n\n* TICK 2026-12-09T00:00:00Z by z open: f\n' >"$TMP/h/.loopd/log.md"
commit_all "$TMP/h" straggler; cp "$TMP/h/.loopd/log.md" "$TMP/straggler"
out="$(bash "$FOLD" heal "$TMP/h" 2>&1)"; rc=$?
ok "exit 0"                                       "$rc" 0
ok "the flat file is gone and the fold committed" "$(git -C "$TMP/h" ls-files .loopd/log.md)$(git -C "$TMP/h" status --porcelain)$(git -C "$TMP/h" log -1 --format=%an)" "project-manager"
ok "a TICK already in its shard is not added twice" "$(grep -cxF '* TICK 2026-11-02T00:00:00Z by x open: b' "$S/2026-11.md")" 1
ok "a new month's line gets its shard"            "$(has "$S/2026-12.md" '* TICK 2026-12-09T00:00:00Z by z open: f')" yes
ok "headings and blank lines are never deduplicated" \
  "$(cmp -s <({ cat "$TMP/shards-before"; grep -vxF '* TICK 2026-11-02T00:00:00Z by x open: b' "$TMP/straggler"; } | LC_ALL=C sort) <(shards "$TMP/h" | LC_ALL=C sort) && echo yes)" yes
out="$(bash "$FOLD" heal "$TMP/h" 2>&1)"; rc=$?
ok "a second heal is silent and commits nothing"  "$rc:$out:$(git -C "$TMP/h" status --porcelain)" "0::"

echo "== edges: a failed commit restores everything; a shard with no final newline; an empty flat file =="
new_remote r9; clone r9 f
printf '#!/bin/sh\nexit 1\n' >"$TMP/f/.git/hooks/pre-commit"; chmod +x "$TMP/f/.git/hooks/pre-commit"
h="$(head_of "$TMP/f")"
out="$(bash "$FOLD" migrate "$TMP/f" 2>&1)"; rc=$?
ok "a refused commit: exit 1, the ledger restored" "$rc:$(cmp -s "$TMP/flat" "$TMP/f/.loopd/log.md" && echo same)" "1:same"
ok "…no empty shard directory left behind"       "$([ -e "$TMP/f/.loopd/log" ] && echo yes || echo no)" no
ok "…HEAD and the tree unchanged"                "$(head_of "$TMP/f"):$(git -C "$TMP/f" status --porcelain)" "$h:"
rm -f "$TMP/f/.git/hooks/pre-commit"
bash "$FOLD" migrate "$TMP/f" >/dev/null 2>&1
printf '* TICK 2026-11-30T00:00:00Z by x open: no newline' >>"$TMP/f/.loopd/log/2026-11.md"
printf '* TICK 2026-11-30T01:00:00Z by z open: straggler\n' >"$TMP/f/.loopd/log.md"
commit_all "$TMP/f" "no final newline"
out="$(bash "$FOLD" heal "$TMP/f" 2>&1)"; rc=$?
ok "a shard with no final newline still heals"   "$rc:$(has "$TMP/f/.loopd/log/2026-11.md" '* TICK 2026-11-30T00:00:00Z by x open: no newline'):$(has "$TMP/f/.loopd/log/2026-11.md" '* TICK 2026-11-30T01:00:00Z by z open: straggler')" "0:yes:yes"
: >"$TMP/f/.loopd/log.md"; commit_all "$TMP/f" "empty straggler"
out="$(bash "$FOLD" heal "$TMP/f" 2>&1)"; rc=$?
ok "an empty flat file is folded away"           "$rc:$(git -C "$TMP/f" ls-files .loopd/log.md)$(git -C "$TMP/f" status --porcelain)" "0:"

echo "== init-bundle.sh and refresh-seeds.sh =="
export TICK_LEDGER_NOW=2026-11-28T00:00:00Z
I="$TMP/fresh"; mkdir -p "$I"
bash "$REPO/plugin/scripts/init-bundle.sh" --verbose "$I" </dev/null >"$TMP/init.out" 2>&1
ok "a fresh bundle starts with the month's bare shard" "$([ -f "$I/.loopd/log/2026-11.md" ] && wc -c <"$I/.loopd/log/2026-11.md" | tr -d ' ')" 0
ok "and no flat ledger"                           "$([ -e "$I/.loopd/log.md" ] && echo yes || echo no)" no
ok "record_seed_base records nothing for it"      "$([ -e "$I/.loopd/seed-base/log.md" ] && echo yes || echo no)" no
bash "$REPO/plugin/scripts/init-bundle.sh" --verbose "$I" </dev/null >"$TMP/init.out" 2>&1
ok "a re-stamp never seeds the flat file"         "$([ -e "$I/.loopd/log.md" ] && echo yes || echo no)" no
ok "refresh-seeds.sh reports no absent log.md"    "$(bash "$REPO/plugin/scripts/refresh-seeds.sh" "$I" 2>&1 | grep -c 'absent.*log\.md')" 0
bash "$REPO/plugin/scripts/refresh-seeds.sh" "$I" --apply >/dev/null 2>&1; (cd "$I" && bash "$REPO/plugin/scripts/migrate-bundle.sh" --apply) >/dev/null 2>&1
ok "refresh-seeds and migrate-bundle --apply bring no flat file back" "$([ -e "$I/.loopd/log.md" ] || [ -e "$I/log.md" ] && echo yes || echo no)" no
new_remote r8; clone r8 s
cp "$TMP/s/.loopd/log.md" "$TMP/flat8"
bash "$REPO/plugin/scripts/init-bundle.sh" --verbose "$TMP/s" </dev/null >"$TMP/init.out" 2>&1
ok "init migrates an existing flat ledger"        "$(grep -c '^  ledger  split .loopd/log.md into 4 monthly shard(s)' "$TMP/init.out")" 1
ok "in one pushed commit"                         "$(git -C "$TMP/s" log -1 --format=%s origin/main)" "chore: split the tick ledger into monthly shards"
ok "losing no line"                               "$(cmp -s <(LC_ALL=C sort "$TMP/flat8") <(git -C "$TMP/s" show HEAD:.loopd/log/2026-09.md HEAD:.loopd/log/2026-10.md HEAD:.loopd/log/2026-11.md HEAD:.loopd/log/2026-12.md | LC_ALL=C sort) && echo yes)" yes
ok "and the seed loop does not bring it back"     "$([ -e "$TMP/s/.loopd/log.md" ] && echo yes || echo no)" no

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
