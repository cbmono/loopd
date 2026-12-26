#!/usr/bin/env bash
#
# prune-wt.test.sh — plugin/scripts/prune-wt.sh, the remover behind /loopd:prune-wt.
#
# It acts only on what prune-worktrees.sh reports REMOVABLE, and only after re-checking
# each path itself, so most of this file proves refusals: a held tick lock, an ignored
# .env, a live process (reported, and one the report never showed), a git status that
# fails silently, a `ps` that cannot list processes, a task record not done or cancelled
# naming the worktree, task records that cannot be read, a built .app running from it
# (by argv, and by its executable alone), KEEP and RECLAIMABLE. KEEP (unmerged) goes only with
# no PR at all (gh-stub state NONE; ERROR is an unreadable state), behind the pruner's vetoes.
# Then the safe set goes, and `git worktree prune` runs once per repo it came from.
# Then the Docker half: a running container keeps its worktree, and --yes hands docker only
# the removed worktrees. Last, --all-bundles and --bundle: each bundle previewed and removed
# alone against its own task records and lock, and two bundles whose roots overlap refused.
# gh, git, ps and docker are shimmed first on PATH (docker answers "not running" until the
# Docker cases); HOME is a fixture, so nothing outside an mktemp tree is touched.
set -uo pipefail

TPL="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${PRUNE_WT:-$TPL/plugin/scripts/prune-wt.sh}"
PRUNER="$TPL/plugin/scripts/prune-worktrees.sh"
die() { printf 'prune-wt.test: %s\n' "$*" >&2; exit 2; }
[ -f "$SCRIPT" ] || die "script not found at $SCRIPT"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/prune-wt.XXXXXX")" || die "mktemp failed"
TMP="$(cd "$TMP" && pwd -P)"
case "$TMP" in *Dropbox*|*iCloud*|*"Google Drive"*|*OneDrive*)
  rm -rf "$TMP"; die "refusing to build fixtures inside a synced folder ($TMP)" ;; esac
PIDS=""
export HOME="$TMP/home"; mkdir -p "$HOME"
trap 'for p in $PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$TMP"' EXIT

REPOS="$TMP/repos"; WTROOT="$TMP/wt"; INSTANCE="$TMP/instance"; BIN="$TMP/bin"
FIXTURES="$TMP/gh-fixtures"; MERGED="$TMP/gh-merged"; GITLOG="$TMP/git-prune.log"
mkdir -p "$REPOS" "$WTROOT" "$INSTANCE" "$BIN"; : > "$MERGED"
cat > "$INSTANCE/instance.config.json" <<JSON
{ "org": "fixture-org", "reposRoot": "$REPOS", "worktreeRoot": "$WTROOT" }
JSON

REAL_GIT="$(command -v git)"
cat > "$BIN/git" <<SHIM
#!/usr/bin/env bash
case " \$* " in *" worktree prune "*) printf '%s\n' "\$*" >> "$GITLOG" ;; esac
[ -n "\${FAIL_STATUS_IN:-}" ] && [ "\$1 \$2 \$3" = "-C \$FAIL_STATUS_IN status" ] && exit 128
exec "$REAL_GIT" "\$@"
SHIM
cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
br=""; prev=""
for a in "$@"; do [ "$prev" = --head ] && br="$a"; prev="$a"; done
[ -n "$br" ] || { echo "gh-stub: unhandled: $*" >&2; exit 1; }
case " $* " in *" --state merged --json url,headRefOid "*)
  awk -v b="$br" '$1 == b { print $2, $3 }' "$GH_MERGED"; exit 0 ;; esac
s="$(awk -v b="$br" '$1 == b { print $2 }' "$GH_FIXTURES")"
case "$s" in ERROR) exit 1 ;; NONE|"") exit 0 ;; esac
printf '%s\n' "$s"
STUB
REAL_PS="$(command -v ps)"
cat > "$BIN/ps" <<SHIM
#!/usr/bin/env bash
[ -n "\${FAIL_PS:-}" ] && exit 1
exec "$REAL_PS" "\$@"
SHIM
cp "$TPL/tests/fixtures/docker-stub/docker" "$BIN/docker"
chmod +x "$BIN/git" "$BIN/gh" "$BIN/ps" "$BIN/docker"
export DOCKER_STATE="$TMP/docker-state" DOCKER_LOG="$TMP/docker.log"
mkdir -p "$DOCKER_STATE"
for f in containers volumes networks images df; do : > "$DOCKER_STATE/$f"; done

mkrepo() { # <name>
  local r="$REPOS/$1" o="$TMP/$1.git"
  git init -q -b main "$r"
  git -C "$r" config user.email fixture@example.com; git -C "$r" config user.name Fixture
  git -C "$r" config commit.gpgsign false
  printf 'one\n' > "$r/tracked.txt"; printf '.env\nnode_modules/\n' > "$r/.gitignore"
  git -C "$r" add .; git -C "$r" commit -qm c1
  git init -q --bare -b main "$o"; git -C "$r" remote add origin "$o"
  git -C "$r" push -q -u origin main; git -C "$r" remote set-head origin -a >/dev/null
}
wt() { # <repo> <name> <pr-state> [<branch>, default <name>] — a finished dispatch: own commit, pushed, clean
  local p="$WTROOT/$2" b="${4:-$2}"
  git -C "$REPOS/$1" worktree add -q "$p" -b "$b" origin/main >/dev/null 2>&1
  git -C "$p" config user.email fixture@example.com; git -C "$p" config user.name Fixture
  printf 'work\n' > "$p/feature.txt"; git -C "$p" add feature.txt; git -C "$p" commit -qm "$2"
  git -C "$p" push -q -u origin "$b" 2>/dev/null
  printf '%s %s\n' "$b" "$3" >> "$FIXTURES"
}
live() { # <name> — a process whose cwd is the worktree, bounded at the child
  ( cd "$WTROOT/$1" && exec sleep 120 ) >/dev/null 2>&1 & PIDS="$PIDS $!"
}

mkrepo alpha; mkrepo beta; mkrepo gamma
wt alpha a-rm1 MERGED
wt alpha a-cache MERGED; mkdir -p "$WTROOT/a-cache/node_modules/x"; : > "$WTROOT/a-cache/node_modules/x/i.js"
wt alpha a-env MERGED;   printf 'SECRET=1\n' > "$WTROOT/a-env/.env"
wt alpha a-open OPEN
wt alpha a-dirty MERGED; printf 'edit\n' >> "$WTROOT/a-dirty/tracked.txt"
wt alpha a-scaff MERGED; : > "$WTROOT/a-scaff/probe.txt"
wt alpha a-live MERGED;  live a-live
wt alpha a-unp MERGED;   printf 'a-unp %s https://example.com/pr/1\n' "$(git -C "$WTROOT/a-unp" rev-parse HEAD)" >> "$MERGED"
printf 'more\n' >> "$WTROOT/a-unp/feature.txt"; git -C "$WTROOT/a-unp" commit -qam unpushed
wt beta  b-rm MERGED
wt gamma c-open OPEN
sleep 1

pass=0; fail=0; OUT=""; RC=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
there() { [ -d "$WTROOT/$1" ] && echo yes || echo no; }
run() { # <pruner> <args...> → OUT, RC
  local p=$1; shift; : > "$GITLOG"
  OUT="$(cd "$INSTANCE" && PATH="$BIN:$PATH" GH_FIXTURES="$FIXTURES" GH_MERGED="$MERGED" PRUNE_ACTIVE_MINUTES=0 \
         PRUNE_WT_PRUNER="$p" bash "$SCRIPT" "$@" 2>&1)"; RC=$?
}
prunes() { grep -c -- "-C $REPOS/$1 worktree prune" "$GITLOG" | tr -d ' '; }
ALL="a-rm1 a-cache a-env a-open a-dirty a-scaff a-live a-unp b-rm c-open"
all_there_of() { local n; for n in "$@"; do [ -d "$WTROOT/$n" ] || { echo no; return; }; done; echo yes; }
all_there() { local n; for n in $ALL; do [ -d "$WTROOT/$n" ] || { echo no; return; }; done; echo yes; }

echo "== the report this runs on =="
REPORT="$(cd "$INSTANCE" && PATH="$BIN:$PATH" GH_FIXTURES="$FIXTURES" PRUNE_ACTIVE_MINUTES=0 bash "$PRUNER")"
ok "the pruner calls a-env REMOVABLE (it cannot see ignored files)" "$(grep -c "^REMOVABLE .*/a-env  " <<<"$REPORT")" 1
ok "the pruner prints a-live BOTH REMOVABLE and LIVE PROCESS" \
   "$(grep -c "^REMOVABLE .*/a-live  " <<<"$REPORT")$(grep -c "^LIVE PROCESS .*/a-live  " <<<"$REPORT")" 11
ok "the pruner calls a-unp REMOVABLE (it holds an unpushed commit)" "$(grep -c "^REMOVABLE .*/a-unp  " <<<"$REPORT")" 1
ok "a-open is KEEP and a-scaff RECLAIMABLE" \
   "$(grep -c "^KEEP (pr open)  .*/a-open  " <<<"$REPORT")$(grep -c "^RECLAIMABLE .*/a-scaff  " <<<"$REPORT")" 11

echo "== a held tick lock refuses everything =="
( cd "$INSTANCE" && bash "$TPL/plugin/scripts/tick-lock.sh" acquire --as launcher --instance "$INSTANCE" >/dev/null 2>&1 )
ok "fixture: the lock is held" "$(cd "$INSTANCE" && bash "$TPL/plugin/scripts/tick-lock.sh" status --instance "$INSTANCE" >/dev/null 2>&1; echo $?)" 1
run "$PRUNER" --yes
ok "--yes under the lock exits non-zero" "$([ "$RC" -ne 0 ] && echo yes || echo no)" yes
ok "…and says the lock is why" "$(grep -c 'tick' <<<"$OUT" | awk '{print ($1>0)?"yes":"no"}')" yes
ok "…and removed nothing" "$(all_there)" yes
ok "…and pruned nothing" "$(wc -l < "$GITLOG" | tr -d ' ')" 0
( cd "$INSTANCE" && bash "$TPL/plugin/scripts/tick-lock.sh" release --instance "$INSTANCE" >/dev/null 2>&1 )

echo "== a FINISHED lock refuses too, printing the exact reap command =="
# Its claimant's close is committed (tick-lock.sh status exit 5). Refused, not proceeded: only
# tick-reap.sh can tell the session's turn is over, and only it may release the lock.
FIN="$TMP/finished"; mkdir -p "$FIN/.loopd"; cp "$INSTANCE/instance.config.json" "$FIN/"
FID=tick-20261113T214257Z-69e4
printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$FIN/.gitignore"
printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$FID" > "$FIN/.loopd/log.md"
{ git -C "$FIN" init -q && git -C "$FIN" add -A && git -C "$FIN" -c user.name=t -c user.email=t@example.com commit -qm l; } >/dev/null 2>&1
bash "$TPL/plugin/scripts/tick-lock.sh" acquire --instance "$FIN" --claimant "$FID" >/dev/null 2>&1
printf 'session: 1234abcd-0000-4000-8000-00000000000a\n' >> "$FIN/.loopd/.tick-lock"
FBEFORE="$(cat "$FIN/.loopd/.tick-lock")"
runfin() { : > "$GITLOG"; OUT="$(cd "$FIN" && PATH="$BIN:$PATH" GH_FIXTURES="$FIXTURES" PRUNE_ACTIVE_MINUTES=0 bash "$SCRIPT" --yes 2>&1)"; RC=$?; }
runfin
ok "--yes under a FINISHED lock exits 1" "$RC" 1
ok "…naming it closed, not running" "$(grep -c 'the last tick closed its ledger entry' <<<"$OUT" | tr -d ' ')" 1
ok "…with the exact reap command" "$(grep -c "Reap it with: tick-reap.sh --instance $FIN\$" <<<"$OUT" | tr -d ' ')" 1
ok "…removed nothing, pruned nothing" "$(all_there):$(wc -l < "$GITLOG" | tr -d ' ')" "yes:0"
ok "…and left the lock byte-identical" "$([ "$(cat "$FIN/.loopd/.tick-lock")" = "$FBEFORE" ] && echo yes || echo no)" yes
sed -i.bak "s/^claimant: .*/claimant: tick-20261113T220000Z-0000/" "$FIN/.loopd/.tick-lock"; runfin
ok "no close for the claimant ⇒ the in-flight refusal, no reap command" \
   "$RC:$(grep -c 'may be dispatching' <<<"$OUT" | tr -d ' '):$(grep -c 'tick-reap.sh' <<<"$OUT" | tr -d ' ')" "1:1:0"

echo "== the preview touches nothing =="
run "$PRUNER"
ok "preview exits 0" "$RC" 0
ok "preview lists the three it would remove" "$(grep -c '^would remove: ' <<<"$OUT")" 3
ok "preview removed nothing" "$(all_there)" yes
WOULD_GO="$(sed -n 's/^prune-wt: preview — \([0-9]*\) would go, .*/\1/p' <<<"$OUT")"
ok "preview's 'would go' counts its 'would remove:' lines, not the REMOVABLE set" \
   "$WOULD_GO" "$(grep -c '^would remove: ' <<<"$OUT")"
ok "…while the REMOVABLE set it skipped from is larger" \
   "$(grep -c '^REMOVABLE ' <<<"$OUT")" 6

echo "== one confirmation: exactly the safe set goes =="
run "$PRUNER" --yes
ok "--yes exits 0" "$RC" 0
ok "--yes removed exactly the preview's 'would go' number" \
   "$(sed -n 's/^prune-wt: \([0-9]*\) removed, .*/\1/p' <<<"$OUT")" "$WOULD_GO"
ok "a-unp (REMOVABLE, an unpushed commit) is spared" "$(there a-unp)" yes
ok "…a plain skip: its merged PR's head is not its HEAD, so no PR is named" \
   "$(grep -c "^skip: $WTROOT/a-unp — it has commits no remote holds$" <<<"$OUT" | tr -d ' ')" 1
for n in a-rm1 a-cache b-rm; do ok "$n (REMOVABLE, passes every guard) is gone" "$(there "$n")" no; done
ok "a-cache's ignored node_modules was a known cache, not a refusal" "$(grep -c "^removed: .*/a-cache" <<<"$OUT")" 1
ok "a-env (REMOVABLE, only an ignored .env) is spared" "$(there a-env)" yes
ok "…and its .env is intact" "$([ -f "$WTROOT/a-env/.env" ] && echo yes || echo no)" yes
ok "…with the ignored file named as the reason" "$(grep -c "^skip: .*/a-env .*\.env" <<<"$OUT")" 1
ok "a-live (REMOVABLE + LIVE PROCESS) is spared" "$(there a-live)" yes
for n in a-open a-dirty c-open; do ok "$n (KEEP) is intact" "$(there "$n")" yes; done
ok "a-scaff (RECLAIMABLE) is intact" "$(there a-scaff)" yes
ok "worktree prune ran once for alpha" "$(prunes alpha)" 1
ok "worktree prune ran once for beta"  "$(prunes beta)" 1
ok "worktree prune never ran for gamma (nothing removed there)" "$(prunes gamma)" 0
ok "the removed paths are deregistered too" \
   "$(git -C "$REPOS/alpha" worktree list --porcelain | grep -c "/a-rm1$")" 0

echo "== the live-process check is re-run at removal time =="
cat > "$BIN/blind-pruner.sh" <<STRIP
#!/usr/bin/env bash
bash "$PRUNER" "\$@" | grep -v '^LIVE PROCESS'
STRIP
run "$BIN/blind-pruner.sh" --yes
ok "with no LIVE PROCESS line in the report, a-live is still spared" "$(there a-live)" yes
ok "…by the check made at removal time" "$(grep -c "^skip: .*/a-live .*running in it now" <<<"$OUT")" 1
for p in $PIDS; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done; PIDS=""
run "$BIN/blind-pruner.sh" --yes
ok "the process was the reason: once it is gone, a-live is removed" "$(there a-live)" no
ok "a-env is still spared on every run" "$(there a-env)" yes

echo "== a git status that fails silently is a refusal, not a clean tree =="
wt alpha a-gs MERGED; sleep 1
cat > "$BIN/status-pruner.sh" <<STRIP
#!/usr/bin/env bash
env -u FAIL_STATUS_IN bash "$PRUNER" "\$@"
STRIP
export FAIL_STATUS_IN="$WTROOT/a-gs"
run "$BIN/status-pruner.sh" --yes
unset FAIL_STATUS_IN
ok "with git status exiting 128 and printing nothing, a-gs is spared" "$(there a-gs)" yes
ok "…with the failing status named as the reason" "$(grep -c "^skip: .*/a-gs .*git status fails" <<<"$OUT")" 1
run "$BIN/status-pruner.sh" --yes
ok "the failure was the reason: once status works, a-gs is removed" "$(there a-gs)" no

echo "== a ps that cannot list processes is a refusal, not 'nothing running' =="
wt alpha a-ps MERGED; sleep 1
cat > "$BIN/ps-pruner.sh" <<STRIP
#!/usr/bin/env bash
env -u FAIL_PS bash "$PRUNER" "\$@"
STRIP
export FAIL_PS=1
run "$BIN/ps-pruner.sh" --yes
unset FAIL_PS
ok "with ps failing, a-ps is spared" "$(there a-ps)" yes
ok "…and the run exits non-zero" "$([ "$RC" -ne 0 ] && echo yes || echo no)" yes
ok "…with the unlistable processes named as the reason" "$(grep -c "^skip: .*/a-ps .*processes cannot be listed" <<<"$OUT")" 1
run "$BIN/ps-pruner.sh" --yes
ok "ps was the reason: once it works, a-ps is removed and the run exits 0" "$(there a-ps) $RC" "no 0"

echo "== a worktree a task record still names is in flight, however clean and pushed =="
TASKS="$INSTANCE/projects/p1/tasks"; mkdir -p "$TASKS"
record() { # <file> <status> <worktree> <branch>
  printf -- '---\ntype: Task\ntitle: "fixture"\nstatus: %s  # c\nworktree: %s  # c\nbranch: "%s"  # c\n---\n\n# Context\n' \
    "$2" "$3" "$4" > "$TASKS/$1.md"
}
wt alpha a-tw MERGED; wt alpha a-tb MERGED; wt alpha a-td MERGED; wt alpha a-tx MERGED; sleep 1
record task-001-tw in-progress "$WTROOT/a-tw" ""
record task-002-tb in-review "" a-tb
record task-003-td done "$WTROOT/a-td" a-td
record task-004-tx cancelled "$WTROOT/a-tx" a-tx
run "$PRUNER" --yes
ok "a-tw (an in-progress task records its worktree:) is spared" "$(there a-tw)" yes
ok "…with the task and its status named as the reason" \
   "$(grep -c "^skip: $WTROOT/a-tw — task projects/p1/tasks/task-001-tw.md is in-progress and names it$" <<<"$OUT" | tr -d ' ')" 1
ok "a-tb (an in-review task records its branch: only) is spared" \
   "$(there a-tb):$(grep -c "^skip: $WTROOT/a-tb — task projects/p1/tasks/task-002-tb.md is in-review" <<<"$OUT" | tr -d ' ')" "yes:1"
ok "a-td and a-tx (their tasks done and cancelled) are removed" "$(there a-td)$(there a-tx)" nono
ok "…and a record is a skip, not a failure: exit 0" "$RC" 0
record task-001-tw done "$WTROOT/a-tw" ""; record task-002-tb done "" a-tb
run "$PRUNER" --yes
ok "the record was the reason: once both tasks are done, a-tw and a-tb are removed" "$(there a-tw)$(there a-tb)" nono

echo "== a record names its worktree by the hook's fallback, by ~, or through a symlink =="
wt alpha task-007 MERGED fb-path; wt alpha a-fbb MERGED task-008; wt alpha a-th MERGED; wt alpha a-tl MERGED; sleep 1
ln -s "$WTROOT" "$TMP/wt-link"
fallback_records() { # <status>
  record task-007-fb "$1" "" ""; record task-008-fbb "$1" "" ""
  record task-009-th "$1" "~/wt/a-th" unrelated-9; record task-010-tl "$1" "$TMP/wt-link/a-tl/" unrelated-10
}
fallback_records in-progress
HOME="$TMP" run "$PRUNER" --yes
ok "no worktree:/branch: — <worktreeRoot>/<task-id> (task-007, on another branch) is spared" \
   "$(there task-007):$(grep -c "^skip: $WTROOT/task-007 — task projects/p1/tasks/task-007-fb.md is in-progress" <<<"$OUT" | tr -d ' ')" "yes:1"
ok "no worktree:/branch: — a worktree on branch <task-id> (task-008, another path) is spared" \
   "$(there a-fbb):$(grep -c "^skip: $WTROOT/a-fbb — task projects/p1/tasks/task-008-fbb.md" <<<"$OUT" | tr -d ' ')" "yes:1"
ok "worktree: ~/wt/a-th (HOME holds wt/) is spared" \
   "$(there a-th):$(grep -c "^skip: $WTROOT/a-th — task projects/p1/tasks/task-009-th.md" <<<"$OUT" | tr -d ' ')" "yes:1"
ok "worktree: through a symlinked root, trailing slash (a-tl) is spared" \
   "$(there a-tl):$(grep -c "^skip: $WTROOT/a-tl — task projects/p1/tasks/task-010-tl.md" <<<"$OUT" | tr -d ' ')" "yes:1"
fallback_records done
HOME="$TMP" run "$PRUNER" --yes
ok "the records were the reason: once done, all four are removed" "$(there task-007)$(there a-fbb)$(there a-th)$(there a-tl)" nononono

echo "== task records that cannot be read are a skip, never a removal (D4) =="
wt alpha a-tu MERGED; sleep 1
if [ "$(id -u)" -eq 0 ]; then
  echo "  SKIP  unreadable task records — root reads a mode-000 file"
else
  record task-005-other in-progress "$WTROOT/elsewhere" elsewhere; chmod 000 "$TASKS/task-005-other.md"
  run "$PRUNER" --yes
  chmod 644 "$TASKS/task-005-other.md"
  ok "with one task file unreadable, a-tu is spared and the run exits 1" "$(there a-tu):$RC" "yes:1"
  ok "…with the unreadable records named as the reason" \
     "$(grep -c "^skip: $WTROOT/a-tu — the task records cannot be read" <<<"$OUT" | tr -d ' ')" 1
  mkdir -p "$INSTANCE/projects/p2/tasks"; chmod 000 "$INSTANCE/projects/p2/tasks"
  run "$PRUNER" --yes
  chmod 755 "$INSTANCE/projects/p2/tasks"
  ok "with a tasks/ directory unlistable, a-tu is spared and the run exits 1" \
     "$(there a-tu):$RC:$(grep -c "^skip: $WTROOT/a-tu — the task records cannot be read" <<<"$OUT" | tr -d ' ')" "yes:1:1"
fi
printf -- '---\nstatus: in-progress\nworktree: %s\n' "$WTROOT/elsewhere" > "$TASKS/task-006-open.md"
run "$PRUNER" --yes
ok "with a task's frontmatter never closed, a-tu is spared and the run exits 1" \
   "$(there a-tu):$RC:$(grep -c "^skip: $WTROOT/a-tu — the task records cannot be read" <<<"$OUT" | tr -d ' ')" "yes:1:1"
: > "$TASKS/task-006-open.md"
run "$PRUNER" --yes
ok "with a task file empty, a-tu is spared and the run exits 1" "$(there a-tu):$RC" "yes:1"
rm -f "$TASKS/task-006-open.md"
ln -s "$TMP/nowhere.md" "$TASKS/task-000-dangling.md"
run "$PRUNER" --yes
ok "with a dangling task-file link sorted first, a-tu is spared and the run exits 1" \
   "$(there a-tu):$RC:$(grep -c "^skip: $WTROOT/a-tu — the task records cannot be read" <<<"$OUT" | tr -d ' ')" "yes:1:1"
rm -f "$TASKS/task-000-dangling.md"; mkdir -p "$INSTANCE/projects/p3"; ln -s "$TMP/nowhere" "$INSTANCE/projects/p3/tasks"
run "$PRUNER" --yes
ok "with a dangling tasks/ link, a-tu is spared and the run exits 1" "$(there a-tu):$RC" "yes:1"
rm -f "$INSTANCE/projects/p3/tasks"; ln -s "$TMP/nowhere" "$INSTANCE/projects/p4"
run "$PRUNER" --yes
ok "with a dangling project link, a-tu is spared and the run exits 1" "$(there a-tu):$RC" "yes:1"
rm -f "$INSTANCE/projects/p4"
run "$PRUNER" --yes
ok "once every record reads, a-tu is removed and the run exits 0" "$(there a-tu):$RC" "no:0"

echo "== an app running from a worktree keeps it, by argv or by executable alone =="
app() { # <name> — a built .app under the ignored build/, its executable a copy of bash (a multi-call sleep reads argv0)
  local m="$WTROOT/$1/build/Fixture.app/Contents/MacOS"
  mkdir -p "$m"; cp "$BASH" "$m/Fixture"
  ! command -v codesign >/dev/null 2>&1 || codesign -s - -f "$m/Fixture" >/dev/null 2>&1
  printf '%s\n' "$m/Fixture"
}
printf 'build/\n' >> "$(git -C "$REPOS/alpha" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
wt alpha a-app MERGED; wt alpha a-app0 MERGED
X="$(app a-app)"; X0="$(app a-app0)"
( cd / && exec "$X" -c 'while :; do sleep 1; done' ) >/dev/null 2>&1 & PIDS="$PIDS $!"
( cd / && exec -a fixture-app "$X0" -c 'while :; do sleep 1; done' ) >/dev/null 2>&1 & PIDS="$PIDS $!"
sleep 1
ok "fixture: the renamed one's command line does not name its worktree" \
   "$(ps -axo command= | grep -c "^fixture-app -c" | tr -d ' '):$(ps -axo command= | grep -c "a-app[0]/" | tr -d ' ')" "1:0"
run "$BIN/blind-pruner.sh" --yes
ok "a-app (its .app started by full path, cwd elsewhere) is spared" \
   "$(there a-app):$(grep -c "^skip: $WTROOT/a-app — a live process is running in it now" <<<"$OUT" | tr -d ' ')" "yes:1"
ok "a-app0 (its .app's argv renamed: only the executable is inside) is spared" \
   "$(there a-app0):$(grep -c "^skip: $WTROOT/a-app0 — a live process is running in it now" <<<"$OUT" | tr -d ' ')" "yes:1"
for p in $PIDS; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done; PIDS=""
run "$BIN/blind-pruner.sh" --yes
ok "the apps were the reason: once they exit, both are removed (build/ is a known cache)" "$(there a-app)$(there a-app0)" nono

echo "== a monorepo's nested caches are caches; a nested .env is not =="
for n in a-mono a-mono-env; do  # apps/x is tracked, as in a real monorepo
  wt alpha "$n" MERGED; p="$WTROOT/$n"
  mkdir -p "$p/apps/x/node_modules/p"; : > "$p/apps/x/node_modules/p/i.js"; printf '{}\n' > "$p/apps/x/package.json"
  git -C "$p" add apps/x/package.json; git -C "$p" commit -qm pkg; git -C "$p" push -q 2>/dev/null
done
printf 'SECRET=1\n' > "$WTROOT/a-mono-env/apps/x/.env"; sleep 1
run "$PRUNER" --yes
ok "a-mono (only apps/x/node_modules/ ignored) is removed" "$(there a-mono)" no
ok "a-mono-env (the same plus apps/x/.env) is spared" "$(there a-mono-env)" yes
ok "…with the nested .env named as the reason" "$(grep -c "^skip: .*/a-mono-env .*apps/x/\.env" <<<"$OUT")" 1

echo "== .build/ and .ruff_cache/ are caches; KEEP (unmerged) goes only with no PR at all =="
printf '.build/\n.ruff_cache/\n' >> "$(git -C "$REPOS/alpha" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
caches() { mkdir -p "$WTROOT/$1/.build/debug" "$WTROOT/$1/.ruff_cache/0.1"; : > "$WTROOT/$1/.build/debug/x.o"; : > "$WTROOT/$1/.ruff_cache/0.1/c"; }
wt alpha a-ruff MERGED; wt alpha a-np NONE; wt alpha a-npopen OPEN; wt alpha a-nperr ERROR; wt alpha a-npenv NONE
for n in a-ruff a-np a-npopen a-nperr a-npenv; do caches "$n"; done
printf 'SECRET=1\n' > "$WTROOT/a-npenv/.env"
git -C "$REPOS/alpha" worktree add -q "$WTROOT/a-npnew" -b a-npnew origin/main >/dev/null 2>&1
git -C "$WTROOT/a-npnew" push -q -u origin a-npnew 2>/dev/null; printf 'a-npnew NONE\n' >> "$FIXTURES"; caches a-npnew
sleep 1
NP="a-ruff a-np a-npopen a-nperr a-npenv a-npnew"
np_there() { local n o=""; for n in $NP; do o="$o$(there "$n")"; done; echo "$o"; }
OUT="$(cd "$INSTANCE" && PATH="$BIN:$PATH" GH_FIXTURES="$FIXTURES" PRUNE_ACTIVE_MINUTES=120 PRUNE_WT_PRUNER="$PRUNER" bash "$SCRIPT" 2>&1)"
ok "recently active: a-np is KEEP (recently active) and not a candidate" \
   "$(grep -c "^KEEP (recently active)  $WTROOT/a-np  " <<<"$OUT" | tr -d ' '):$(grep -c "^would remove: $WTROOT/a-np " <<<"$OUT" | tr -d ' ')" "1:0"
run "$PRUNER"
ok "preview: a-ruff (REMOVABLE, only .build/ and .ruff_cache/ ignored) would go" "$(grep -c "^would remove: $WTROOT/a-ruff  " <<<"$OUT" | tr -d ' ')" 1
ok "preview: a-np (KEEP (unmerged), no PR, the same caches) would go, tagged" \
   "$(grep -c "^KEEP (unmerged)  $WTROOT/a-np  " <<<"$OUT" | tr -d ' '):$(grep -c "^would remove: $WTROOT/a-np  \[a-np\] — no PR, every commit on a remote$" <<<"$OUT" | tr -d ' ')" "1:1"
ok "preview: a-npopen (an open PR) is a skip" "$(grep -c "^skip: $WTROOT/a-npopen — its branch has an open PR$" <<<"$OUT" | tr -d ' ')" 1
ok "preview: a-nperr (PR state unreadable) is a skip" "$(grep -c "^skip: $WTROOT/a-nperr — its PR state cannot be read" <<<"$OUT" | tr -d ' ')" 1
ok "preview: a-npenv (no PR, plus a .env) is a skip" "$(grep -c "^skip: $WTROOT/a-npenv — .*\.env" <<<"$OUT" | tr -d ' ')" 1
ok "preview: a-npnew (no commits yet) stays KEEP and is never a candidate" \
   "$(grep -c "^KEEP (no commits yet)  $WTROOT/a-npnew  " <<<"$OUT" | tr -d ' '):$(grep -c "$WTROOT/a-npnew  *\[\|$WTROOT/a-npnew —" <<<"$OUT" | tr -d ' ')" "1:1"
ok "preview removed nothing" "$(np_there)" yesyesyesyesyesyes
run "$PRUNER" --yes
ok "--yes: a-ruff and a-np are removed" \
   "$(grep -c "^removed: $WTROOT/a-ruff  \|^removed: $WTROOT/a-np  " <<<"$OUT" | tr -d ' '):$(there a-ruff)$(there a-np)" "2:nono"
ok "--yes: a-np's branch is kept" "$(git -C "$REPOS/alpha" show-ref --verify --quiet refs/heads/a-np && echo yes || echo no)" yes
ok "--yes: the open-PR, unreadable-PR, .env and no-commits ones stay" "$(np_there)" nonoyesyesyesyes
ok "…the .env intact, and the run exits 0" "$([ -f "$WTROOT/a-npenv/.env" ] && echo yes || echo no):$RC" "yes:0"
sed -i.bak 's/^a-nperr ERROR$/a-nperr NONE/' "$FIXTURES"
run "$PRUNER" --yes
ok "the unreadable state was the reason: once gh answers no PR, a-nperr is removed" "$(there a-nperr)" no

echo "== the scratch clear runs after the worktrees, with the same --yes =="
export PRUNE_SCRATCH_MINUTES=0
mkdir -p "$INSTANCE/tmp"; printf 'old\n' > "$INSTANCE/tmp/old.txt"; touch -t 202001010000 "$INSTANCE/tmp/old.txt"; sleep 1
wt alpha a-lk MERGED; sleep 1
cat > "$BIN/locking-pruner.sh" <<STRIP
#!/usr/bin/env bash
bash "$PRUNER" "\$@"
bash "$TPL/plugin/scripts/tick-lock.sh" acquire --as launcher --instance "$INSTANCE" >/dev/null 2>&1
STRIP
run "$BIN/locking-pruner.sh" --yes
( cd "$INSTANCE" && bash "$TPL/plugin/scripts/tick-lock.sh" release --instance "$INSTANCE" >/dev/null 2>&1 )
ok "a lock taken mid-run stops the loop: a-lk is spared and the run exits 1" "$(there a-lk):$RC" "yes:1"
ok "…and the scratch clear does not run, so the lock counts once" \
   "$(grep -c '^prune-scratch:' <<<"$OUT" | tr -d ' '):$(grep -c '^prune-wt: .* 1 failed\.$' <<<"$OUT" | tr -d ' ')" "0:1"
run "$PRUNER" --yes
ok "a failing scratch clear (no git repo to read citations from) counts as a failure: exit 1" \
   "$RC:$(grep -c '^prune-wt: .* 1 failed\.$' <<<"$OUT" | tr -d ' ')" "1:1"
ok "…and the old scratch file is still there" "$([ -f "$INSTANCE/tmp/old.txt" ] && echo yes || echo no)" yes
git -C "$INSTANCE" init -q
run "$PRUNER"
ok "the preview lists the scratch clear on its own line" "$(grep -c '^would clear: tmp/ — 1 files, 1 kB$' <<<"$OUT" | tr -d ' ')" 1
ok "…leaves the old scratch file in place" "$([ -f "$INSTANCE/tmp/old.txt" ] && echo yes || echo no)" yes
ok "…and keeps 'would go' worktrees-only" "$(grep -c '^prune-wt: preview — 0 would go' <<<"$OUT" | tr -d ' ')" 1
run "$PRUNER" --yes
ok "--yes clears it and exits 0" "$RC:$([ -f "$INSTANCE/tmp/old.txt" ] && echo yes || echo no)" "0:no"
ok "…keeping tmp/ itself" "$([ -d "$INSTANCE/tmp" ] && echo yes || echo no)" yes
unset PRUNE_SCRATCH_MINUTES

echo "== Docker: a running container keeps its worktree; --yes hands docker only removed ones =="
wt alpha a-dk MERGED; wt alpha a-dkrun MERGED; wt alpha a-dkenv MERGED; wt alpha a-dkfail MERGED
printf 'SECRET=1\n' > "$WTROOT/a-dkenv/.env"; sleep 1
printf '29.0|colima|Ubuntu 24.04 LTS\n' > "$DOCKER_STATE/info"
printf '%s\t%s\t%s\t%s\t%s\t\t1000\n' k1 exited a-dk-web-1 a-dk "$WTROOT/a-dk" k2 running a-dkrun-web-1 a-dkrun "$WTROOT/a-dkrun" \
  k3 exited a-dkenv-web-1 a-dkenv "$WTROOT/a-dkenv" k4 exited a-dkfail-web-1 a-dkfail "$WTROOT/a-dkfail" > "$DOCKER_STATE/containers"
printf 'm1\ta-dk_default\ta-dk\n' > "$DOCKER_STATE/networks"
: > "$DOCKER_LOG"; run "$PRUNER"
ok "the preview lists a-dk's container and network beside it" \
   "$(grep -c "^docker: would remove: .*  \[$WTROOT/a-dk\]$" <<<"$OUT" | tr -d ' '):$(grep -c "^would remove: $WTROOT/a-dk  " <<<"$OUT" | tr -d ' ')" "2:1"
ok "a running container keeps a-dkrun: skip, not would remove" \
   "$(grep -c "^skip: $WTROOT/a-dkrun — a container from it is running$" <<<"$OUT" | tr -d ' '):$(grep -c "^would remove: $WTROOT/a-dkrun " <<<"$OUT" | tr -d ' ')" "1:0"
ok "a-dkenv (a guard skips it) is never asked about" "$(grep -c 'a-dkenv' "$DOCKER_LOG" | tr -d ' ')" 0
ok "'would go' stays worktrees-only" \
   "$(sed -n 's/^prune-wt: preview — \([0-9]*\) would go, .*/\1/p' <<<"$OUT")" "$(grep -c '^would remove: ' <<<"$OUT" | tr -d ' ')"
ok "the Docker lines carry their own summary" "$(grep -c '^prune-docker: preview — 3 resources' <<<"$OUT" | tr -d ' ')" 1
ok "one docker info probe per preview, and no docker rm" \
   "$(grep -c '^info ' "$DOCKER_LOG" | tr -d ' '):$(grep -cE '^(rm|rmi|network rm|volume rm) ' "$DOCKER_LOG" | tr -d ' ')" "1:0"
: > "$DOCKER_LOG"; DOCKER_FAIL=k4 run "$PRUNER" --yes
ok "--yes removes a-dk and its container and network" \
   "$(there a-dk):$(grep -c '^k1' "$DOCKER_STATE/containers" | tr -d ' '):$(wc -l < "$DOCKER_STATE/networks" | tr -d ' ')" "no:0:0"
ok "docker rm was handed only removed worktrees' containers" "$(grep '^rm ' "$DOCKER_LOG" | tr '\n' ' ')" "rm k1 rm k4 "
ok "one docker info probe per --yes run, its listing and its removal together" "$(grep -c '^info ' "$DOCKER_LOG" | tr -d ' ')" 1
ok "a-dkrun and a-dkenv stay, with their containers" \
   "$(there a-dkrun)$(there a-dkenv):$(grep -c '^k[23]' "$DOCKER_STATE/containers" | tr -d ' ')" "yesyes:2"
ok "the reclaim hint is relayed" "$(grep -c '^docker: reclaim: .*colima ssh -- sudo fstrim -av$' <<<"$OUT" | tr -d ' ')" 1
ok "a Docker failure is FAILED, names the command, and exits 1" \
   "$RC:$(grep -c "^FAILED: the Docker cleanup did not finish; .*prune-docker.sh --yes .*$WTROOT/a-dkfail" <<<"$OUT" | tr -d ' ')" "1:1"
CMD="$(sed -n 's/^FAILED: the Docker cleanup did not finish; once the cause is fixed, run any `FAILED: left:` command above, then: //p' <<<"$OUT")"
ok "…for a worktree already gone" "$(there a-dkfail)" no
OUT="$(PATH="$BIN:$PATH" eval "$CMD" 2>&1)"; RC=$?
ok "…and that command removes its container" "$RC:$(grep -c '^k4' "$DOCKER_STATE/containers" | tr -d ' ')" "0:0"

echo "== Docker that cannot answer fails closed =="
wt alpha a-dkps MERGED; wt alpha a-dkdown MERGED; sleep 1
printf '%s\t%s\t%s\t%s\t%s\t\t1000\n' k5 exited a-dkps-web-1 a-dkps "$WTROOT/a-dkps" \
  k6 exited a-dkdown-web-1 a-dkdown "$WTROOT/a-dkdown" >> "$DOCKER_STATE/containers"
DOCKER_FAIL_PS=1 run "$PRUNER" --yes
ok "a Docker listing that fails keeps every worktree, says why, and exits 1" \
   "$(there a-dkps)$(there a-dkdown):$RC:$(grep -c "^skip: $WTROOT/a-dkps — Docker cannot list its resources" <<<"$OUT" | tr -d ' ')" "yesyes:1:1"
DOCKER_DOWN_AFTER_PS=1 run "$PRUNER" --yes
ok "a daemon gone after the listing: the worktree goes, FAILED names the command, exit 1" \
   "$(there a-dkdown):$RC:$(grep -c "^FAILED: the Docker cleanup did not finish; .*prune-docker.sh --yes .*$WTROOT/a-dkdown" <<<"$OUT" | tr -d ' ')" "no:1:1"
ok "…and its container is still there to re-run against" "$(grep -c '^k6' "$DOCKER_STATE/containers" | tr -d ' ')" 1
rm -f "$DOCKER_STATE/info"

echo "== a squash-merged worktree is reported against its merged PR, never removed =="
squash() { # <name> — its PR merged at its HEAD, then the branch deleted on the remote
  wt alpha "$1" MERGED
  printf '%s %s https://example.com/pr/%s\n' "$1" "$(git -C "$WTROOT/$1" rev-parse HEAD)" "$1" >> "$MERGED"
  git -C "$REPOS/alpha" push -q origin --delete "$1" 2>/dev/null
}
squash a-sq; squash a-sqenv; printf 'SECRET=1\n' > "$WTROOT/a-sqenv/.env"
wt alpha a-unpc CLOSED; printf 'more\n' >> "$WTROOT/a-unpc/feature.txt"; git -C "$WTROOT/a-unpc" commit -qam unpushed
sleep 1
SQ="$(printf 'git -C %q worktree remove %q' "$REPOS/alpha" "$WTROOT/a-sq")"
run "$PRUNER"
ok "preview: a-sq is REMOVABLE in the report" "$(grep -c "^REMOVABLE .*/a-sq  " <<<"$OUT" | tr -d ' ')" 1
ok "preview: one line names a-sq, its merged PR and the paste-ready remove" \
   "$(grep -cxF "skip: $WTROOT/a-sq — PR https://example.com/pr/a-sq merged it and no remote holds its commits; to remove it: $SQ" <<<"$OUT" | tr -d ' ')" 1
run "$PRUNER" --yes
ok "--yes: the same line, and a-sq is left in place" \
   "$(grep -cxF "skip: $WTROOT/a-sq — PR https://example.com/pr/a-sq merged it and no remote holds its commits; to remove it: $SQ" <<<"$OUT" | tr -d ' '):$(there a-sq)" "1:yes"
ok "--yes: a-sqenv names its PR and its .env, with no remove command" \
   "$(grep -c "^skip: $WTROOT/a-sqenv — PR https://example.com/pr/a-sqenv merged it and no remote holds its commits, but .*\.env$" <<<"$OUT" | tr -d ' '):$(there a-sqenv)" "1:yes"
ok "--yes: a-unpc (unpushed, no merged PR) is the plain skip and stays" \
   "$(grep -c "^skip: $WTROOT/a-unpc — it has commits no remote holds$" <<<"$OUT" | tr -d ' '):$(there a-unpc)" "1:yes"
ok "--yes: a-unp is still the plain skip and stays" \
   "$(grep -c "^skip: $WTROOT/a-unp — it has commits no remote holds$" <<<"$OUT" | tr -d ' '):$(there a-unp)" "1:yes"
ok "…no branch deleted" "$(for b in a-sq a-sqenv a-unpc a-unp; do git -C "$REPOS/alpha" show-ref --verify --quiet "refs/heads/$b" && printf y; done)" yyyy
ok "…and the run exits 0" "$RC" 0
squash a-sqdk; squash a-sqdkx; wt alpha a-dkmix MERGED; sleep 1
printf '29.0|colima|Ubuntu 24.04 LTS\n' > "$DOCKER_STATE/info"
printf '%s\t%s\t%s\t%s\t%s\t\t1000\n' k7 running a-sqdk-web-1 a-sqdk "$WTROOT/a-sqdk" \
  k8 exited a-sqdkx-web-1 a-sqdkx "$WTROOT/a-sqdkx" k9 exited a-dkmix-web-1 a-dkmix "$WTROOT/a-dkmix" >> "$DOCKER_STATE/containers"
SQX="$(printf 'git -C %q worktree remove %q && %q --yes %q' "$REPOS/alpha" "$WTROOT/a-sqdkx" "$TPL/plugin/scripts/prune-docker.sh" "$WTROOT/a-sqdkx")"
: > "$DOCKER_LOG"; run "$PRUNER" --yes
ok "a-sqdk (a running container) names its PR and the container, with no remove command" \
   "$(grep -cx "skip: $WTROOT/a-sqdk — PR https://example.com/pr/a-sqdk merged it and no remote holds its commits, but a container from it is running" <<<"$OUT" | tr -d ' '):$(there a-sqdk)" "1:yes"
ok "a-sqdkx (an exited container) gets the remove command and then prune-docker.sh" \
   "$(grep -cxF "skip: $WTROOT/a-sqdkx — PR https://example.com/pr/a-sqdkx merged it and no remote holds its commits; to remove it: $SQX" <<<"$OUT" | tr -d ' '):$(there a-sqdkx)" "1:yes"
ok "…a-sq, with no Docker resources, keeps the command alone" \
   "$(grep -cxF "skip: $WTROOT/a-sq — PR https://example.com/pr/a-sq merged it and no remote holds its commits; to remove it: $SQ" <<<"$OUT" | tr -d ' ')" 1
ok "…neither container was removed, and the run exits 0" "$(grep -cE '^rm k[78]$' "$DOCKER_LOG" | tr -d ' '):$(grep -c '^k[78]' "$DOCKER_STATE/containers" | tr -d ' '):$RC" "0:2:0"
ok "two listings and a removal in one run share one docker info probe" \
   "$(grep -c '^ps ' "$DOCKER_LOG" | tr -d ' '):$(grep -c '^rm k9$' "$DOCKER_LOG" | tr -d ' '):$(grep -c '^info ' "$DOCKER_LOG" | tr -d ' ')" "3:1:1"
DOCKER_FAIL_PS=1 run "$PRUNER"
ok "a Docker listing that fails drops the command, says why, and exits 1" \
   "$(grep -c "^skip: $WTROOT/a-sqdkx — PR https://example.com/pr/a-sqdkx merged it and no remote holds its commits, but Docker cannot list its resources" <<<"$OUT" | tr -d ' '):$(grep -c '^skip: .*worktree remove' <<<"$OUT" | tr -d ' '):$RC" "1:0:1"
rm -f "$DOCKER_STATE/info"
wt alpha a-dknone MERGED; sleep 1; : > "$DOCKER_LOG"; run "$PRUNER" --yes
ok "a daemon that is down is asked once too, and the worktree still goes" \
   "$(grep -c '^info ' "$DOCKER_LOG" | tr -d ' '):$(there a-dknone):$RC" "1:no:0"
eval "$SQ"
ok "the printed command removes a-sq" "$(there a-sq)" no

echo "== --all-bundles: every bundle under HOME/workspace, each alone, against its own records and lock =="
MB="$TMP/home-mb"; RA="$MB/workspace/ga"; RB="$MB/workspace/gb"; BA="$RA/_loopd-ga"
OLDP="$(sed -n 's/^AB_BUNDLE_PREFIXES="\([^ ]*\) .*/\1/p' "$TPL/plugin/scripts/bundle-paths.sh")"; BB="$RB/${OLDP}gb"
at() { [ -d "$1" ] && echo yes || echo no; }
bundle() { # <dir> <reposRoot> [<worktreeRoot>] — a bundle with a committed git repo, so its scratch clear can run
  mkdir -p "$1/.loopd" "$2"
  printf '{ "org": "fixture-org", "reposRoot": "%s"%s }\n' "$2" "${3:+, \"worktreeRoot\": \"$3\"}" > "$1/instance.config.json"
  printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$1/.gitignore"
  { git -C "$1" init -q && git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@example.com commit -qm b; } >/dev/null 2>&1
}
bundle "$BA" "$RA"; bundle "$BB" "$RB"; ln -s "$BA" "$RA/${OLDP}ga"
REPOS="$RA" WTROOT="$RA/_wt" mkrepo ra; REPOS="$RB" WTROOT="$RB/_wt" mkrepo rb
REPOS="$RA" WTROOT="$RA/_wt" wt ra ga-rm MERGED
REPOS="$RB" WTROOT="$RB/_wt" wt rb gb-rm MERGED; REPOS="$RB" WTROOT="$RB/_wt" wt rb gb-tw MERGED
mkdir -p "$BB/projects/p/tasks"
printf -- '---\ntype: Task\nstatus: in-progress\nworktree: %s\n---\n' "$RB/_wt/gb-tw" > "$BB/projects/p/tasks/task-001-tw.md"
sleep 1
runmb() { # <cwd> <args...> → OUT, RC
  local d=$1; shift
  OUT="$(cd "$d" && HOME="$MB" PATH="$BIN:$PATH" GH_FIXTURES="$FIXTURES" GH_MERGED="$MERGED" PRUNE_ACTIVE_MINUTES=0 \
         PRUNE_WT_PRUNER="$PRUNER" bash "$SCRIPT" "$@" 2>&1)"; RC=$?
}
runmb "$BA" --all-bundles
ok "preview: one block per bundle, both prefixes, the symlinked one once" \
   "$(grep -c '^== bundle: ' <<<"$OUT" | tr -d ' '):$(grep -cxF "== bundle: $BA ==" <<<"$OUT" | tr -d ' '):$(grep -cxF "== bundle: $BB ==" <<<"$OUT" | tr -d ' ')" "2:1:1"
ok "…each with its own preview summary, and the run's" \
   "$(grep -c '^prune-wt: preview — ' <<<"$OUT" | tr -d ' '):$(grep -cxF 'prune-wt: 2 bundles, 0 refused or failed.' <<<"$OUT" | tr -d ' '):$RC" "2:1:0"
ok "…ga-rm and gb-rm would go; gb-tw is B's in-flight task's, though the run started in A" \
   "$(grep -c "^would remove: $RA/_wt/ga-rm  \|^would remove: $RB/_wt/gb-rm  " <<<"$OUT" | tr -d ' '):$(grep -c "^skip: $RB/_wt/gb-tw — task projects/p/tasks/task-001-tw.md is in-progress" <<<"$OUT" | tr -d ' ')" "2:1"
ok "…and touched nothing" "$(at "$RA/_wt/ga-rm")$(at "$RB/_wt/gb-rm")$(at "$RB/_wt/gb-tw")" yesyesyes
OUTB="$TMP/outside-b"; bundle "$OUTB" "$TMP/outside-repos"
runmb "$OUTB" --all-bundles
ok "--all-bundles from a bundle outside HOME/workspace adds that bundle, and only it" \
   "$(grep -c '^== bundle: ' <<<"$OUT" | tr -d ' '):$(grep -cxF "== bundle: $OUTB ==" <<<"$OUT" | tr -d ' '):$RC" "3:1:0"
bash "$TPL/plugin/scripts/tick-lock.sh" acquire --as launcher --instance "$BB" >/dev/null 2>&1
runmb "$BA" --all-bundles --yes
ok "--yes with B's tick lock held: A's ga-rm goes, B is refused and untouched, exit 1" \
   "$(at "$RA/_wt/ga-rm"):$(at "$RB/_wt/gb-rm")$(at "$RB/_wt/gb-tw"):$(grep -c 'may be dispatching' <<<"$OUT" | tr -d ' '):$RC" "no:yesyes:1:1"
ok "…a bundle outside HOME/workspace is never reached" \
   "$(grep -c "== bundle: $INSTANCE" <<<"$OUT" | tr -d ' '):$(all_there_of a-env a-unp)" "0:yes"
bash "$TPL/plugin/scripts/tick-lock.sh" release --instance "$BB" >/dev/null 2>&1

echo "== a bundle whose last tick closed but whose lock is unreaped is reported and left alone =="
REPOS="$RA" WTROOT="$RA/_wt" wt ra ga-rm2 MERGED; sleep 1
printf '* TICK 2026-11-13T21:43:39Z by someone idle — fingerprint unchanged (tick-delta) · %s\n' "$FID" > "$BB/.loopd/log.md"
git -C "$BB" add -A >/dev/null 2>&1; git -C "$BB" -c user.name=t -c user.email=t@example.com commit -qm l >/dev/null 2>&1
bash "$TPL/plugin/scripts/tick-lock.sh" acquire --instance "$BB" --claimant "$FID" >/dev/null 2>&1
printf 'session: 1234abcd-0000-4000-8000-00000000000a\n' >> "$BB/.loopd/.tick-lock"
runmb "$BA" --all-bundles --yes
ok "B is refused with its reap command; A's ga-rm2 goes; exit 1" \
   "$(grep -c "Reap it with: tick-reap.sh --instance $BB\$" <<<"$OUT" | tr -d ' '):$(at "$RB/_wt/gb-rm"):$(at "$RA/_wt/ga-rm2"):$RC" "1:yes:no:1"
rm -f "$BB/.loopd/.tick-lock" "$BB/.loopd/.tick-lock.claim"
bundle "$MB/workspace/gd/_loopd-gd" "$MB/workspace/gd"
runmb "$BA" --bundle "$BB" --yes
ok "--bundle B alone, its lock gone, a peer with no _wt yet: one block, gb-rm goes, gb-tw stays, exit 0" \
   "$(grep -c '^== bundle: ' <<<"$OUT" | tr -d ' '):$(at "$RB/_wt/gb-rm")$(at "$RB/_wt/gb-tw"):$RC" "1:noyes:0"

echo "== bundles whose roots overlap are named in every mode and refused under --yes =="
BX="$MB/workspace/gx/_loopd-gx"; mkdir -p "$BX"
printf '{ "org": "fixture-org", "reposRoot": "%s" }\n' "$TMP/nowhere-x" > "$BX/instance.config.json"
REPOS="$RA" WTROOT="$RA/_wt" wt ra ga-ov MERGED; sleep 1
runmb "$BA" --yes
ok "single-bundle --yes with a discovered bundle's reposRoot unreadable: refused, ga-ov stays, exit 1" \
   "$(grep -c "^refuse: $BX's reposRoot cannot be read" <<<"$OUT" | tr -d ' '):$(at "$RA/_wt/ga-ov"):$RC" "1:yes:1"
rm -rf "$MB/workspace/gx"
OVB="$TMP/ov-out"; bundle "$OVB" "$RA"
runmb "$BB" --bundle "$BA" --bundle "$OVB" --yes
ok "--bundle A with an overlapping --bundle outside the glob: A names it and keeps ga-ov, exit 1" \
   "$(grep -c "^refuse: $BA and $OVB overlap" <<<"$OUT" | tr -d ' '):$(at "$RA/_wt/ga-ov"):$RC" "1:yes:1"
rm -rf "$OVB"
BC="$MB/workspace/gc/_loopd-gc"; bundle "$BC" "$MB/workspace/gc" "$RA/_wt"
REPOS="$MB/workspace/gc" WTROOT="$MB/workspace/gc/_wt" mkrepo rc
REPOS="$MB/workspace/gc" WTROOT="$MB/workspace/gc/_wt" wt rc gc-ov MERGED; sleep 1
runmb "$BA" --all-bundles --yes
ok "--all-bundles --yes, C's worktreeRoot is A's <reposRoot>/_wt: nothing goes in A or C, exit 1" \
   "$(at "$RA/_wt/ga-ov")$(at "$MB/workspace/gc/_wt/gc-ov"):$RC" "yesyes:1"
ok "…the overlap named from both sides, B still pruned" \
   "$(grep -c "^refuse: $BA and $BC overlap ($RA and $RA/_wt)" <<<"$OUT" | tr -d ' '):$(grep -c "^refuse: $BC and $BA overlap" <<<"$OUT" | tr -d ' '):$(grep -cxF 'prune-wt: 4 bundles, 2 refused or failed.' <<<"$OUT" | tr -d ' ')" "1:1:1"
runmb "$BC"
ok "single-bundle preview from C names the overlap and still previews, exit 0" \
   "$(grep -c "^overlap: $BC and $BA overlap .*; --yes removes nothing here\.$" <<<"$OUT" | tr -d ' '):$(grep -c '^prune-wt: preview — ' <<<"$OUT" | tr -d ' '):$RC" "1:1:0"
runmb "$BC" --yes
ok "single-bundle --yes from C: refused, gc-ov stays, exit 1" "$(at "$MB/workspace/gc/_wt/gc-ov"):$RC" "yes:1"
runmb "$BA" --all-bundles --bundle "$BB"
ok "--all-bundles with --bundle is bad usage: exit 2" "$RC" 2

echo "== the pruner stays report-only; the remover never forces =="
ok "prune-worktrees.sh still refuses --reclaim with exit 2" \
   "$(cd "$INSTANCE" && bash "$PRUNER" --reclaim >/dev/null 2>&1; echo $?)" 2
ok "prune-wt.sh never passes a forced-removal flag" "$(grep -cE -- '--force|remove -f' "$SCRIPT" | tr -d ' ')" 0
allow() { sed -n '/^IGNORE_OK="/,/"$/p' "$1" | tr -s ' \\\n' ' '; }
ok "its ignored-content allowlist is reclaim-worktree.sh's, exactly" \
   "$(allow "$SCRIPT")" "$(allow "$TPL/plugin/scripts/reclaim-worktree.sh")"
matcher() { sed -n '/^ignored_entry_ok() {/,/^}/p' "$1"; }
ok "its ignored-entry matcher is reclaim-worktree.sh's, exactly" \
   "$(matcher "$SCRIPT" | cksum)" "$(matcher "$TPL/plugin/scripts/reclaim-worktree.sh" | cksum)"
ok "…and that matcher is not empty" "$([ "$(matcher "$SCRIPT" | wc -l)" -gt 5 ] && echo yes || echo no)" yes

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
