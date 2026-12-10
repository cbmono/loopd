#!/usr/bin/env bash
#
# tick-idle-union.test.sh — two clones of one bundle: clone A holds an unpushed reaper close, clone B pushes
# an idle tick, and A's idle tick must rebase its ledger-only commit onto B's as a union of lines and push,
# where it used to stop at the ff-only merge and owe a full tick. The refusals stay: a local commit or a
# dirty edit beyond the ledger still owes a full tick, with nothing rebased and nothing lost.
# Real tick-idle.sh, bundle-paths.sh and libs; stub sweep, prune, record and commit; a real git origin.
# Reasoning: shared-bundle-two-clone-defects/task-010.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickidleunion.XXXXXX")" || { echo "tick-idle-union.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

S="$TMP/scripts"; mkdir -p "$S/lib"
cp "$SC/tick-idle.sh" "$SC/bundle-paths.sh" "$S/"
cp "$SC/lib/tick-cost.sh" "$SC/lib/tick-ledger.sh" "$SC/lib/bounded-git.sh" "$SC/lib/union-merge.sh" "$S/lib/"
printf '#!/usr/bin/env bash\ninst="$3"\ncase " $* " in\n  *" --idle "*) echo "* TICK $(date -u +%%Y-%%m-%%dT%%H:%%M:%%SZ) idle $(basename "$inst") $RANDOM" >> "$inst/.loopd/log/2026-12.md"\n    echo "idle: recorded — commit .loopd/log/2026-12.md" ;;\nesac\n' > "$S/tick-delta.sh"
printf '#!/usr/bin/env bash\n' > "$S/session-sweep.sh"
printf '#!/usr/bin/env bash\n' > "$S/prune-state.sh"
printf '#!/usr/bin/env bash\np="${!#}"; git add -- "$p" && git commit -qm "$2" -- "$p"\n' > "$S/commit-as.sh"
chmod +x "$S"/*.sh
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

n=0
fresh() {
  n=$((n+1)); O="$TMP/o$n.git"; A="$TMP/a$n"; B="$TMP/b$n"; local s="$TMP/s$n"
  git init -q --bare -b main "$O"; git init -q -b main "$s"; mkdir -p "$s/.loopd/log"
  printf '.tick-lock\n.tick-cost/\n' > "$s/.loopd/.gitignore"; echo "* TICK 2026-12-01T00:00:00Z seed" > "$s/.loopd/log/2026-12.md"
  echo notes > "$s/notes.md"
  git -C "$s" add -A; git -C "$s" commit -qm init; git -C "$s" remote add origin "$O"; git -C "$s" push -q origin main
  git clone -q "$O" "$A"; git clone -q "$O" "$B"
}
reaper_close() { # <clone> — the commit tick-reap.sh's commit_close makes, left unpushed
  echo "* TICK 2026-12-09T22:00:00Z by t close: tick-x ended with no ledger entry — session s idle (tick-reap)" >> "$1/.loopd/log/2026-12.md"
  git -C "$1" commit -qam "chore: close tick tick-x (tick-reap)"
}
idle() { OUT="$(bash "$S/tick-idle.sh" --instance "$1" --tick-id "t-$2" 2>&1)"; RC=$?; }
inrebase() { [ -d "$1/.git/rebase-merge" ] || [ -d "$1/.git/rebase-apply" ] && echo yes || echo no; }
head_of() { git -C "$1" rev-parse HEAD; }
originlog() { git -C "$O" show main:.loopd/log/2026-12.md; }

echo "== an unpushed reaper close and the other clone's idle line: both clones idle and push =="
fresh; reaper_close "$A"
idle "$B" 1; ok "B idles and pushes first" "$RC|$(git -C "$O" rev-parse main)" "0|$(head_of "$B")"
idle "$A" 1
ok "A idles: exit 0, no full tick owed" "$RC|$(has "$OUT" 'full tick owed')" "0|no"
ok "…A's HEAD is origin's main" "$(git -C "$O" rev-parse main)" "$(head_of "$A")"
ok "…origin holds the reaper close" "$(has "$(originlog)" 'close: tick-x ended')" yes
ok "…and B's idle line" "$(grep -c ' idle b1 ' <<<"$(originlog)" | tr -d ' ')" 1
ok "…and A's idle line" "$(grep -c ' idle a1 ' <<<"$(originlog)" | tr -d ' ')" 1
ok "…with no conflict marker" "$(grep -cE '^(<<<<<<<|=======|>>>>>>>)' <<<"$(originlog)" | tr -d ' ')" 0
ok "…no rebase left in progress, tree clean" "$(inrebase "$A")|$(git -C "$A" status --porcelain --untracked-files=no)" "no|"
idle "$B" 2
ok "B idles again: fast-forwards onto A's push and pushes" "$RC|$(git -C "$O" rev-parse main)" "0|$(head_of "$B")"

echo "== a local commit beyond the ledger still owes a full tick =="
fresh; reaper_close "$A"; echo more >> "$A/notes.md"; git -C "$A" commit -qam "docs: notes"
idle "$B" 1; before="$(head_of "$A")"; idle "$A" 1
ok "A: exit 1, full tick owed" "$RC|$(has "$OUT" 'full tick owed: ')" "1|yes"
ok "…HEAD untouched, no rebase in progress" "$(head_of "$A")|$(inrebase "$A")" "$before|no"

echo "== a dirty tracked edit refuses the rebase and is kept =="
fresh; reaper_close "$A"; echo dirty >> "$A/notes.md"
idle "$B" 1; before="$(head_of "$A")"; idle "$A" 1
ok "A: exit 1, full tick owed" "$RC|$(has "$OUT" 'full tick owed: ')" "1|yes"
ok "…HEAD untouched, no rebase in progress" "$(head_of "$A")|$(inrebase "$A")" "$before|no"
ok "…the dirty edit is still there" "$(tail -n1 "$A/notes.md")" dirty

echo "== with rebase.autoStash=true a dirty tracked edit still refuses the rebase =="
fresh; reaper_close "$A"; echo dirty >> "$A/notes.md"; printf '[rebase]\n\tautoStash = true\n' > "$TMP/autostash.gitconfig"
idle "$B" 1; before="$(head_of "$A")"; GIT_CONFIG_GLOBAL="$TMP/autostash.gitconfig" idle "$A" 1
ok "A: exit 1, full tick owed" "$RC|$(has "$OUT" 'full tick owed: ')" "1|yes"
ok "…HEAD untouched, edit kept, nothing stashed" "$(head_of "$A")|$(tail -n1 "$A/notes.md")|$(git -C "$A" stash list | wc -l | tr -d ' ')" "$before|dirty|0"

echo "== origin ahead by more than ledger lines is still refused =="
fresh; reaper_close "$A"; echo theirs >> "$B/notes.md"; git -C "$B" commit -qam "docs: theirs"; git -C "$B" push -q origin main
before="$(head_of "$A")"; idle "$A" 1
ok "A: exit 1, origin ahead by more than ledger lines" "$RC|$(has "$OUT" 'more than tick-ledger lines')|$(head_of "$A")" "1|yes|$before"

echo "== no divergence: the reaper close is pushed by the idle tick as before =="
fresh; reaper_close "$A"; idle "$A" 1
ok "A: exit 0 and origin is A's HEAD" "$RC|$(git -C "$O" rev-parse main)" "0|$(head_of "$A")"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
