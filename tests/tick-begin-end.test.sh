#!/usr/bin/env bash
#
# tick-begin-end.test.sh — tick-begin.sh and tick-end.sh against a real git bundle and origin: the dirty-tree
# defer and its stash pull once the lock is held, the conflict stop with nothing written, tick-lock exits 1-4
# passed through, the open-entry hold, IDLE, the open line; the close, commit, pull through a stash, one retry
# on a rejected push, an answer committed under a live tick pushed by the close, the unpushed count, DRY RUN
# pushing and recording nothing, a partial failure reported, `record` apart from `close`, the detached harvest, and `render`'s
# one call: its five scripts in order, the board switch, each failure a line, the BOARD: lines. Real ledger-fold.sh,
# push-commit.sh and `tick-delta.sh record --close`; stubs for the lock, check, the idle path, outcome, commit-as and kb-sync.
# Reasoning: loopd-orchestration-cost-and-consistency/task-006, tick-cost-reduction/task-001.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickbeginend.XXXXXX")" || { echo "tick-begin-end.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

S="$TMP/scripts"; cp -R "$REPO/plugin/scripts" "$S"
mv "$S/tick-delta.sh" "$S/tick-delta.real.sh"
mv "$S/ledger-fold.sh" "$S/ledger-fold.real.sh"
cat > "$S/ledger-fold.sh" <<'EOF'
#!/usr/bin/env bash
[ -n "${LEAVE_REBASE:-}" ] && [ "$1" = pull ] && { git -C "$2" pull -q --rebase origin main >/dev/null 2>&1; exit 0; }
[ -n "${FOLD_RC:-}" ] && [ "$1" = pull ] && { echo "ledger-fold: stub — the uncommitted edits are kept in stash entry abc123"; exit "$FOLD_RC"; }
exec bash "$(dirname "$0")/ledger-fold.real.sh" "$@"
EOF
ID=tick-20261206T120000Z-ab12
stub() { { printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s $*" >> "$TMP/calls"\n' "$1"; cat; } > "$S/$1"; chmod +x "$S/$1"; }
stub tick-lock.sh <<'EOF'
[ "$1" != status ] || exit "${STATUS_RC:-0}"
[ "${ACQ_RC:-0}" -eq 0 ] || { echo "lock: stub rc $ACQ_RC"; exit "$ACQ_RC"; }
echo "adopted: stub"
EOF
stub tick-delta.sh <<'EOF'
inst=.; for a; do [ "${prev:-}" = --instance ] && inst="$a"; prev="$a"; done
case "$1 ${2:-}" in
  "check "*) echo "${CHECK_OUT:-DELTA: stub}"; exit "${CHECK_RC:-1}" ;;
  "record --instance") date +%s%N > "$inst/.loopd/fp"; exit "${RECORD_RC:-0}" ;;
esac
exec bash "$(dirname "$0")/tick-delta.real.sh" "$@"
EOF
stub tick-idle.sh <<'EOF'
echo "${IDLE_OUT:-idle: 2026-12-06T12:00:00Z — commit .loopd/log/x.md}"; exit "${IDLE_RC:-0}"
EOF
stub tick-outcome.sh <<'EOF'
[ "${OUTCOME_RC:-0}" -eq 0 ] || { echo "tick-outcome: stub failure"; exit "$OUTCOME_RC"; }
echo " · facts: dispatched=0 done=0 cancelled=0 merged=${MERGED:-0} refined=0"
EOF
stub review-harvest.sh <<'EOF'
sleep 30 & echo "$$ $! $*" > "$TMP/harvest"; wait; exit 1
EOF
stub decision-stamp.sh <<'EOF'
echo tester
EOF
stub kb-sync.sh <<'EOF'
echo "kb-sync: stub failure" >&2; exit "${KB_RC:-1}"
EOF
stub commit-as.sh <<'EOF'
[ -z "${COMMIT_RC:-}" ] || exit "$COMMIT_RC"
shift 2; [ "$1" = --stage ] && shift; [ "$1" = -- ] && shift
git add -- "$@" && git commit -qm "stub commit" -- "$@"
EOF
export TMP ID GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

M="$(date -u +%Y-%m)"; L=".loopd/log/$M.md"
n=0
fresh() {
  n=$((n+1)); B="$TMP/b$n"; O="$TMP/o$n.git"
  git init -q --bare -b main "$O"; git init -q -b main "$B"; mkdir -p "$B/.loopd/log" "$B/projects"
  printf '.tick-lock\nfp\n.tick-start/\n' > "$B/.loopd/.gitignore"; : > "$B/$L"; echo a > "$B/projects/a.md"
  git -C "$B" add -A; git -C "$B" commit -qm init; git -C "$B" remote add origin "$O"; git -C "$B" push -q -u origin main
  : > "$TMP/calls"
}
peer() { # a commit on origin from another clone
  local P="$TMP/p$n"; git clone -q "$O" "$P"; echo "$1" > "$P/$2"; git -C "$P" add -A; git -C "$P" commit -qm peer; git -C "$P" push -q origin main
}
begin() { OUT="$(bash "$S/tick-begin.sh" --instance "$B" --tick-id "$ID" --gap 10m "$@" 2>&1)"; RC=$?; }
open_ts() { sed -n 's/^opened: \([^ ]*\) — .*/\1/p' <<<"$OUT"; }
end_close() { OUT="$(bash "$S/tick-end.sh" close --instance "$B" --tick "$TS" --summary "reflected nothing" "$@" 2>&1)"; RC=$?; }
calls() { cut -d' ' -f1-2 "$TMP/calls" | tr '\n' ',' | sed 's/,$//'; }
ledger_lines() { wc -l < "$B/$L" | tr -d ' '; }
origin_head() { git -C "$O" rev-parse main; }
tree() { git -C "$B" status --porcelain --untracked-files=no; git -C "$B" diff | git hash-object --stdin; git -C "$B" rev-parse HEAD; }
stashes() { git -C "$B" stash list | wc -l | tr -d ' '; }

echo "== tick-begin: a clean tree pulls, takes the lock, opens the entry =="
fresh; peer x projects/x.md; begin
ok "exit 0, synced, open line written" "$RC|$(has "$OUT" 'pull: synced')|$(grep -c " open: $ID · full walk after check rc=1" "$B/$L")" "0|yes|1"
ok "…the peer commit was pulled" "$([ -f "$B/projects/x.md" ] && echo yes)" yes
ok "…order: acquire as tick with the claimant, then check" "$(calls | sed 's/,decision-stamp.*//')" "tick-lock.sh acquire,tick-delta.sh check"
ok "…the acquire carries --as tick and the claimant" "$(has "$(cat "$TMP/calls")" "--as tick --agent project-manager --claimant $ID")" yes
ok "…opened: names the ledger file" "$(has "$OUT" "— $L")" yes

echo "== tick-begin: a dirty tree defers the pull until the lock is held, then pulls through a stash =="
fresh; peer x projects/x.md; echo dirty >> "$B/projects/a.md"; T0="$(tree)"; ACQ_RC=1 begin
ok "the lock is held by another: exit 1, deferred, nothing pulled" "$RC|$(has "$OUT" 'pull: deferred — the tracked tree is dirty')|$([ -f "$B/projects/x.md" ] && echo pulled || echo no)" "1|yes|no"
ok "…the tree is byte-identical, no stash taken" "$([ "$(tree)" = "$T0" ] && echo same || echo changed)|$(stashes)" "same|0"
begin
ok "the lock is taken: exit 0, pulled, entry opened" "$RC|$(has "$OUT" 'pull: synced — deferred until the lock was held')|$([ -f "$B/projects/x.md" ] && echo pulled || echo no)|$(grep -c ' open: ' "$B/$L")" "0|yes|pulled|1"
ok "…the dirty edit is back, no stash entry left" "$(tail -n1 "$B/projects/a.md")|$(git -C "$B" status --porcelain --untracked-files=no -- projects/a.md | cut -c1-2)|$(stashes)" "dirty| M|0"
fresh; peer theirs projects/a.md; echo dirty >> "$B/projects/a.md"; H0="$(git -C "$B" rev-parse HEAD)"; begin
ok "a dirty path the peer also changed: still deferred, nothing stashed or pulled, the tick goes on" "$RC|$(has "$OUT" 'pull: still deferred (ledger-fold.sh exit 4)')|$(tail -n1 "$B/projects/a.md")|$(git -C "$B" rev-parse HEAD)|$(stashes)" "0|yes|dirty|$H0|0"
fresh; peer x projects/x.md; echo dirty >> "$B/projects/a.md"; FOLD_RC=5 begin
ok "a deferred pull that kept its stash entry: synced, not still deferred, the entry named" "$RC|$(has "$OUT" 'pull: synced — the uncommitted edits were not restored')|$(has "$OUT" 'still deferred')|$(has "$OUT" 'stash entry abc123')" "0|yes|no|yes"
. "$S/lib/sync-report.sh"
fresh; echo aside >> "$B/projects/a.md"; KEPT="$(git -C "$B" stash create "$SYNC_STASH_MARK 2026-12-06T11:00:00Z")"
git -C "$B" stash store -m "On main: $SYNC_STASH_MARK 2026-12-06T11:00:00Z" "$KEPT"; git -C "$B" checkout -q -- projects/a.md; begin
ok "an entry a sync pull left behind is named" "$RC|$(has "$OUT" "stash: $KEPT holds uncommitted edits a sync pull set aside; restore them with: git stash apply --index $KEPT")" "0|yes"
fresh; echo mine >> "$B/projects/a.md"; git -C "$B" stash push -q -m "the owner's own"; begin
ok "…the owner's own stash entry is not" "$RC|$(has "$OUT" 'stash:')" "0|no"

echo "== tick-begin: a conflict stops with nothing written =="
fresh; peer theirs projects/a.md; echo mine > "$B/projects/a.md"; git -C "$B" commit -qam mine; begin
ok "pull conflict: exit 5, stop line, no lock, no ledger line" "$RC|$(has "$OUT" 'stop: the pull stopped')|$(has "$(calls)" 'tick-lock.sh')|$(ledger_lines)" "5|yes|no|0"
ok "…the rebase is aborted, tree clean" "$(git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' ')" 0
fresh; peer theirs projects/a.md; echo mine > "$B/projects/a.md"; git -C "$B" commit -qam mine; LEAVE_REBASE=1 begin
ok "a pull that exits 0 mid-rebase: exit 5, the rebase aborted" "$RC|$(has "$OUT" "the pull's rebase is aborted")|$(ledger_lines)" "5|yes|0"
ok "…no rebase left in progress, local commit kept" "$([ -d "$B/.git/rebase-merge" ] || [ -d "$B/.git/rebase-apply" ] && echo yes || echo no)|$(cat "$B/projects/a.md")" "no|mine"
fresh; git -C "$B" checkout -q -b side; echo s > "$B/projects/a.md"; git -C "$B" commit -qam s; git -C "$B" checkout -q main
echo m > "$B/projects/a.md"; git -C "$B" commit -qam m; git -C "$B" merge -q side >/dev/null 2>&1; begin
ok "inherited U line: exit 5, names the path, nothing written" "$RC|$(has "$OUT" 'conflict: projects/a.md')|$(calls)|$(ledger_lines)" "5|yes||0"

echo "== tick-begin: tick-lock exits 1-4 pass through one-to-one =="
for r in 1 2 3 4; do
  fresh; ACQ_RC=$r begin
  ok "acquire $r: exit $r, its line, no check, no ledger line" "$RC|$(has "$OUT" "lock: stub rc $r")|$(has "$(calls)" 'check')|$(ledger_lines)" "$r|yes|no|0"
done

echo "== tick-begin: an earlier open entry holds before writing =="
fresh; echo "* TICK 2026-12-06T09:00:00Z by tester open: tick-old · x" >> "$B/$L"; git -C "$B" commit -qam led; begin
ok "exit 6, names the open entry, no check, nothing appended" "$RC|$(has "$OUT" 'open entry: * TICK 2026-12-06T09:00:00Z')|$(has "$(calls)" 'check')|$(ledger_lines)" "6|yes|no|1"
fresh; printf '%s\n' "* TICK 2026-12-06T09:00:00Z by tester open: tick-old · x" "* TICK 2026-12-06T09:00:00Z by tester close: done" >> "$B/$L"
git -C "$B" commit -qam led; begin
ok "a closed pair does not hold" "$RC" 0

echo "== tick-begin: IDLE runs the idle path and opens nothing =="
fresh; CHECK_RC=0 CHECK_OUT="IDLE: fingerprint unchanged" begin
ok "exit 7, the idle line, tick-idle called with the id, no open line" "$RC|$(has "$OUT" 'idle: 2026-12-06T12:00:00Z')|$(has "$(cat "$TMP/calls")" "tick-idle.sh --instance $B --tick-id $ID")|$(ledger_lines)" "7|yes|yes|0"
ok "…nothing unpushed, no unpushed line" "$(has "$OUT" 'unpushed:')" no
fresh; echo l > "$B/projects/l.md"; git -C "$B" add projects/l.md; git -C "$B" commit -qm local; CHECK_RC=0 CHECK_OUT="IDLE: fingerprint unchanged" begin
ok "exit 7 with HEAD ahead of its upstream: the count is relayed" "$RC|$(grep -c '^unpushed: 1 commit(s) ahead of origin/main$' <<<"$OUT")" "7|1"
fresh; CHECK_RC=0 IDLE_RC=1 IDLE_OUT="full tick owed: the sweep edited a task" begin
ok "idle path exit 1: the full tick, entry opened" "$RC|$(grep -c ' open: ' "$B/$L")" "0|1"
ok "…the open line names check's rc, not the idle path's" "$(grep -c 'full walk after check rc=0' "$B/$L")" 1
fresh; CHECK_RC=0 IDLE_RC=2 IDLE_OUT="tick-idle: the push was rejected" begin
ok "idle path exit 2: exit 8, the failed step named, partial not swallowed" "$RC|$(has "$OUT" 'tick-begin: the idle path failed — tick-idle: the push was rejected')" "8|yes"
fresh; echo l > "$B/projects/l.md"; git -C "$B" add projects/l.md; git -C "$B" commit -qm local; CHECK_RC=0 IDLE_RC=2 IDLE_OUT="tick-idle: the push was rejected" begin
ok "…and exit 8 carries the count too" "$RC|$(grep -c '^unpushed: 1 commit(s) ahead of origin/main$' <<<"$OUT")" "8|1"
fresh; CHECK_RC=0 begin --dry-run
ok "--dry-run on IDLE walks: no idle path, entry opened" "$RC|$(has "$(calls)" 'tick-idle')|$(grep -c ' open: ' "$B/$L")" "0|no|1"

echo "== tick-end close: close, commit, push =="
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; end_close -- projects/b.md
ok "exit 0, OUTCOME line, close line beside the open" "$RC|$(has "$OUT" 'OUTCOME: dispatched=0')|$(grep -c "^\* TICK $TS by tester close: reflected nothing" "$B/$L")" "0|yes|1"
ok "…ledger and named path committed, pushed" "$(git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' ')|$(origin_head)" "0|$(git -C "$B" rev-parse HEAD)"
ok "…close touches no fingerprint" "$([ -e "$B/.loopd/fp" ] && echo yes || echo no)" no
OUT="$(bash "$S/tick-end.sh" record --instance "$B" 2>&1)"; RC=$?
ok "record (after the render) writes the fingerprint" "$RC|$([ -e "$B/.loopd/fp" ] && echo yes)" "0|yes"
end_close
ok "a second close is refused, exit 1, nothing committed" "$RC|$(origin_head)" "1|$(git -C "$B" rev-parse HEAD)"

echo "== tick-end close: the deferred pull, then the push =="
fresh; echo dirty >> "$B/projects/a.md"; begin; TS="$(open_ts)"; peer x projects/x.md; end_close -- projects/a.md
ok "exit 0, the deferred pull ran after the commit, pushed" "$RC|$(has "$OUT" 'pull: synced')|$([ -f "$B/projects/x.md" ] && echo yes)|$(has "$OUT" 'push: pushed main')" "0|yes|yes|yes"
fresh; begin; TS="$(open_ts)"; echo still >> "$B/projects/a.md"; peer x projects/x.md; end_close
ok "a tree still dirty pulls through a stash, pushes" "$RC|$(has "$OUT" 'pull: synced')|$([ -f "$B/projects/x.md" ] && echo yes)|$(origin_head)" "0|yes|yes|$(git -C "$B" rev-parse HEAD)"
ok "…the dirty edit is back, no stash entry left" "$(tail -n1 "$B/projects/a.md")|$(git -C "$B" status --porcelain --untracked-files=no | cut -c1-2)|$(stashes)" "still| M|0"
fresh; begin; TS="$(open_ts)"; FOLD_RC=5 end_close
ok "a stash entry the pull kept: exit 6, a partial line names it, still pushed" "$RC|$(has "$OUT" 'partial: ledger-fold: stub — the uncommitted edits are kept in stash entry abc123')|$(origin_head)" "6|yes|$(git -C "$B" rev-parse HEAD)"

echo "== an answer committed under a live tick is pushed by that tick's close =="
fresh; echo tick >> "$B/projects/a.md"; begin; TS="$(open_ts)"; peer x projects/x.md
echo ans > "$B/projects/ans.md"; git -C "$B" add projects/ans.md; git -C "$B" commit -qm answer -- projects/ans.md
T0="$(tree)"; OUT="$(STATUS_RC=1 bash "$S/push-commit.sh" "$B" 2>&1)"; RC=$?
ok "push-commit.sh under the live tick: exit 4, the end sync named, the count" "$RC|$(has "$OUT" "the tick's end sync pushes this commit")|$(grep -c '^unpushed: 1 commit(s) ahead of origin/main$' <<<"$OUT")" "4|yes|1"
ok "…tree unchanged, no stash, the answer not on origin" "$([ "$(tree)" = "$T0" ] && echo same || echo changed)|$(stashes)|$(git -C "$O" log --format=%s main | grep -c '^answer$')" "same|0|0"
printf '#!/bin/sh\n[ -e "%s/rejected" ] && exit 0\ntouch "%s/rejected"; exit 1\n' "$O" "$O" > "$O/hooks/pre-receive"; chmod +x "$O/hooks/pre-receive"
end_close
ok "the close: exit 0 after one rejected push" "$RC|$(grep -c 'push: rejected — re-pulling once' <<<"$OUT")|$(has "$OUT" 'push: pushed main')" "0|1|yes"
ok "…the answer and the peer commit are on origin" "$(git -C "$O" log --format=%s main | grep -c '^answer$')|$(origin_head)|$([ -f "$B/projects/x.md" ] && echo yes)" "1|$(git -C "$B" rev-parse HEAD)|yes"
ok "…the tick's uncommitted edit is back, no stash entry left" "$(tail -n1 "$B/projects/a.md")|$(git -C "$B" status --porcelain --untracked-files=no | cut -c1-2)|$(stashes)" "tick| M|0"

echo "== tick-end close: a rejected push re-pulls and retries once =="
fresh; begin; TS="$(open_ts)"
printf '#!/bin/sh\n[ -e "%s/rejected" ] && exit 0\ntouch "%s/rejected"; exit 1\n' "$O" "$O" > "$O/hooks/pre-receive"; chmod +x "$O/hooks/pre-receive"
end_close
ok "exit 0, one rejection, re-pulled, pushed" "$RC|$(grep -c 'push: rejected — re-pulling once' <<<"$OUT")|$(origin_head)" "0|1|$(git -C "$B" rev-parse HEAD)"
fresh; begin; TS="$(open_ts)"; printf '#!/bin/sh\nexit 1\n' > "$O/hooks/pre-receive"; chmod +x "$O/hooks/pre-receive"
end_close
ok "rejected twice: exit 5, said, committed locally" "$RC|$(has "$OUT" 'push: rejected twice')|$(git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' ')" "5|yes|0"
ok "…the unpushed count is the last line" "$(tail -n1 <<<"$OUT")" "unpushed: 1 commit(s) ahead of origin/main"
fresh; begin; TS="$(open_ts)"; peer theirs projects/a.md; echo mine > "$B/projects/a.md"; git -C "$B" commit -qam mine
end_close
ok "a pull conflict at close: exit 4, not pushed, rebase aborted" "$RC|$(has "$OUT" 'stop: the pull stopped')|$(git -C "$B" status --porcelain --untracked-files=no | grep -c '^U')" "4|yes|0"

echo "== tick-end --dry-run: closes and commits, pushes and records nothing =="
fresh; begin --dry-run; TS="$(open_ts)"; before="$(origin_head)"; echo f > "$B/.loopd/fp"
end_close --dry-run
ok "exit 0, close line committed, origin unchanged" "$RC|$(grep -c " close: " "$B/$L")|$(git -C "$B" status --porcelain --untracked-files=no | wc -l | tr -d ' ')|$(origin_head)" "0|1|0|$before"
ok "…says nothing was pushed, no push call" "$(has "$OUT" 'sync: skipped (dry run)')|$(has "$OUT" 'push: pushed')" "yes|no"
OUT="$(bash "$S/tick-end.sh" record --dry-run --instance "$B" 2>&1)"; RC=$?
ok "record --dry-run: exit 0, fingerprint file unchanged" "$RC|$(cat "$B/.loopd/fp")" "0|f"

echo "== tick-end close: the stamp files init-bundle.sh owed under a live tick are committed =="
fresh; begin; TS="$(open_ts)"; echo v > "$B/projects/owed.md"; OWED="$(git -C "$B" rev-parse --path-format=absolute --git-path loopd-stamp-owed)"
printf '%s\n' projects/owed.md projects/gone.md > "$OWED"; end_close
ok "exit 0, the owed path committed and pushed, the list removed" "$RC|$(git -C "$B" status --porcelain | wc -l | tr -d ' ')|$(origin_head)|$([ -e "$OWED" ] && echo kept || echo gone)" "0|0|$(git -C "$B" rev-parse HEAD)|gone"

echo "== tick-end: a partial failure is reported, not swallowed =="
fresh; begin; TS="$(open_ts)"; printf '{"knowledge":"x"}\n' > "$B/instance.config.json"; mkdir -p "$B/knowledge"; echo k > "$B/knowledge/f.md"
end_close -- knowledge/f.md
ok "kb-sync fails: exit 6, partial line, the ledger still committed and pushed" "$RC|$(has "$OUT" 'partial: kb-sync.sh commit exited 1')|$(origin_head)" "6|yes|$(git -C "$B" rev-parse HEAD)"
fresh; begin; TS="$(open_ts)"; KB_RC=3 end_close -- knowledge/missing.md
ok "a failed commit: exit 3, the close line named uncommitted" "$RC|$(has "$OUT" 'holds the close line, uncommitted')" "3|yes"
echo "== tick-end: a partial line survives a later hard exit =="
fresh; begin; TS="$(open_ts)"; printf '{"knowledge":"x"}\n' > "$B/instance.config.json"; mkdir -p "$B/knowledge"; echo k > "$B/knowledge/f.md"
printf '#!/bin/sh\nexit 1\n' > "$O/hooks/pre-receive"; chmod +x "$O/hooks/pre-receive"
end_close -- knowledge/f.md
ok "kb-sync fails, push rejected twice: exit 5 with the partial line" "$RC|$(has "$OUT" 'partial: kb-sync.sh commit exited 1')" "5|yes"
fresh; begin; TS="$(open_ts)"; printf '{"knowledge":"x"}\n' > "$B/instance.config.json"; mkdir -p "$B/knowledge"; echo k > "$B/knowledge/f.md"
peer theirs projects/a.md; echo mine > "$B/projects/a.md"; git -C "$B" commit -qam mine
end_close -- knowledge/f.md
ok "kb-sync fails, pull conflict: exit 4 with the partial line" "$RC|$(has "$OUT" 'partial: kb-sync.sh commit exited 1')" "4|yes"
fresh; begin; TS="$(open_ts)"; OUTCOME_RC=2 KB_RC=3 end_close -- knowledge/missing.md
ok "outcome fails, commit fails: exit 3 with the partial line" "$RC|$(has "$OUT" 'partial: tick-outcome.sh — tick-outcome: stub failure')" "3|yes"
echo "== a close naming a merge starts the harvest detached and never waits for it =="
started() { [ -s "$TMP/harvest" ] && echo started || echo none; }
reap() { [ -s "$TMP/harvest" ] && kill $(cut -d' ' -f1,2 "$TMP/harvest") 2>/dev/null; : > "$TMP/harvest"; }
: > "$TMP/harvest"
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"
t0=$(date +%s); MERGED=2 end_close -- projects/b.md; dt=$(( $(date +%s) - t0 ))
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$TMP/harvest" ] && break; sleep 0.2; done
ok "merged=2: exit 0 within 5 s beside a harvest that sleeps 30 s and exits 1" "$RC|$([ "$dt" -lt 5 ] && echo fast || echo "${dt}s")" "0|fast"
ok "…the harvest was started for this bundle" "$(cut -d' ' -f3- "$TMP/harvest")" "--instance $B"
ok "…one close line, the summary unchanged" "$(grep -c "^\* TICK $TS by tester close: reflected nothing" "$B/$L")" 1
reap
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; end_close -- projects/b.md; sleep 0.5
ok "merged=0: no harvest" "$RC|$(started)" "0|none"
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; MERGED=1 end_close --dry-run -- projects/b.md; sleep 0.5
ok "a dry run: no harvest" "$RC|$(started)" "0|none"
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; MERGED=1 COMMIT_RC=1 end_close -- projects/b.md; sleep 0.5
ok "a failed commit naming a merge: exit 3, no harvest" "$RC|$(started)" "3|none"
mv "$S/review-harvest.sh" "$S/review-harvest.off"
fresh; begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; MERGED=1 end_close -- projects/b.md
ok "a missing harvest: exit 0, one close line" "$RC|$(grep -c " close: reflected nothing" "$B/$L")" "0|1"
mv "$S/review-harvest.off" "$S/review-harvest.sh"

echo "== the close commits the review ledger by path, unless the harvest holds its lock =="
RL=.loopd/review-ledger
fresh; begin; TS="$(open_ts)"; mkdir -p "$B/$RL"; printf 'r\n' > "$B/$RL/2026-12.jsonl"; printf 'x\t0.5\n' > "$B/$RL/rate.tsv"
echo b > "$B/projects/b.md"; end_close -- projects/b.md
ok "a written ledger is committed with the close and pushed" "$RC|$(git -C "$B" status --porcelain -- "$RL")|$(git -C "$O" show --name-only --format= main -- "$RL" | tr '\n' ' ')" \
  "0||$RL/2026-12.jsonl $RL/rate.tsv "
fresh; begin; TS="$(open_ts)"; mkdir -p "$B/$RL" "$B/.loopd/.review-harvest.lock"; printf 'r\n' > "$B/$RL/2026-12.jsonl"
echo b > "$B/projects/b.md"; end_close -- projects/b.md
ok "a held harvest lock leaves the ledger for the next close" "$RC|$(git -C "$B" status --porcelain -- "$RL")" "0|?? $RL/"
PD=projects/fix/tasks/task-001-a.md
fresh; begin; TS="$(open_ts)"; mkdir -p "$B/$RL" "$B/projects/fix/tasks"; echo d > "$B/$PD"; echo x > "$B/projects/fix/tasks/task-002-b.md"
printf 'ab12\t2026-12-12T00:00:00Z\tcheck\t%s\nff00\t2026-12-12T00:00:00Z\tcheck\t../etc/x.md\n' "$PD" > "$B/$RL/proposed.txt"
echo b > "$B/projects/b.md"; end_close -- projects/b.md
ok "a draft proposed.txt names is committed with the close (D16); another file is not" \
  "$RC|$(git -C "$O" show --name-only --format= main -- projects/fix | tr '\n' ' ')|$(git -C "$B" status --porcelain -- projects/fix)" \
  "0|$PD |?? projects/fix/tasks/task-002-b.md"
fresh; mkdir -p "$B/$RL" "$B/projects/fix/tasks"; echo d > "$B/$PD"; git -C "$B" add "$PD"; git -C "$B" commit -qm draft
printf 'ab12\t2026-12-12T00:00:00Z\tcheck\t%s\n' "$PD" > "$B/$RL/proposed.txt"; printf 'status: ready\n' >> "$B/$PD"
begin; TS="$(open_ts)"; echo b > "$B/projects/b.md"; end_close -- projects/b.md
ok "a later edit to a committed proposed draft is never committed by the close" \
  "$RC|$(git -C "$B" show --name-only --format= HEAD -- projects/fix | grep -c . | tr -d ' ')|$(git -C "$B" status --porcelain -- "$PD")" "0|0| M $PD"

echo "== tick-end render: one call runs the render half in order =="
R="$TMP/rscripts"; cp -R "$S" "$R"
for f in build-awaiting write-snapshot metrics build-board resolve-config; do
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s.sh $*" >> "$TMP/rcalls"\n' "$f" > "$R/$f.sh"
done
cat >> "$R/build-awaiting.sh" <<'EOF'
[ "${AW_RC:-0}" -eq 0 ] || { echo "build-awaiting: cannot read projects/x.md"; exit "$AW_RC"; }
EOF
cat >> "$R/metrics.sh" <<'EOF'
[ "${MET_RC:-0}" -eq 0 ] || { echo "metrics: lock held"; exit "$MET_RC"; }
EOF
cat >> "$R/build-board.sh" <<'EOF'
[ -n "${NO_SNAP:-}" ] && { echo "build-board: no readable snapshot; nothing written." >&2; exit 0; }
echo "build-board: wrote .loopd/.board-live/board.html — 1 instance(s)"
EOF
cat >> "$R/resolve-config.sh" <<'EOF'
[ -n "${SRC:-}" ] || exit 1; echo "$SRC https://example.com/a"
EOF
render() { : > "$TMP/rcalls"; OUT="$(bash "$R/tick-end.sh" render --instance "$B" "$@" 2>&1)"; RC=$?; }
rcalls() { cut -d' ' -f1-2 "$TMP/rcalls" | tr '\n' ',' | sed 's/,$//'; }
fresh; echo '{}' > "$B/.loopd/SNAPSHOT.json"; BOARD="BOARD: rendered $B/.loopd/.board-live/board.html"; SRC=local render -- --trailer projects/a.md='one sentence' --merge projects/a.md='[o/r#1](https://example.com/1)'
ok "exit 0, the five calls in order" "$RC|$(rcalls)" \
  "0|build-awaiting.sh --trailer,write-snapshot.sh --quiet,metrics.sh .,build-board.sh --standalone,resolve-config.sh --source"
ok "…the build-awaiting arguments pass through unchanged" "$(sed -n 1p "$TMP/rcalls")" \
  "build-awaiting.sh --trailer projects/a.md=one sentence --merge projects/a.md=[o/r#1](https://example.com/1)"
ok "…the output is the two BOARD: lines, the absolute path first" "$OUT" \
  "$BOARD
BOARD: run /loopd:board publish to refresh the published page"
SRC=tracked render
ok "a tracked boardArtifactUrl: rendered, no publish line" "$RC|$OUT" "0|$BOARD"
render
ok "no boardArtifactUrl: rendered, no publish line" "$RC|$OUT" "0|$BOARD"
printf '{ "board": false }\n' > "$B/instance.config.json"; SRC=local render
ok "board false: no board call, no BOARD: line, exit 0" "$RC|$(rcalls)|$OUT" "0|build-awaiting.sh ,write-snapshot.sh --quiet,metrics.sh .|"
printf '{ "board": true }\n' > "$B/instance.config.json"; rm "$B/.loopd/SNAPSHOT.json"; SRC=local render
ok "no SNAPSHOT.json (the board switch off): no board call, no BOARD: line, exit 0" "$RC|$(rcalls)|$OUT" "0|build-awaiting.sh ,write-snapshot.sh --quiet,metrics.sh .|"
echo '{}' > "$B/.loopd/SNAPSHOT.json"; NO_SNAP=1 SRC=local render
ok "no readable snapshot: no BOARD: line, no config read" "$RC|$(has "$OUT" BOARD)|$(has "$(rcalls)" resolve-config)" "0|no|no"
AW_RC=3 MET_RC=2 render
ok "build-awaiting exit 3: its line verbatim, then the exit" "$RC|$(has "$OUT" 'build-awaiting: cannot read projects/x.md')|$(has "$OUT" 'build-awaiting: exit 3 — build-awaiting: cannot read projects/x.md')" "0|yes|yes"
ok "…metrics exit 2 is one metrics: line, the render goes on" "$(has "$OUT" 'metrics: exit 2 — metrics: lock held')|$(has "$(rcalls)" build-board)" "yes|yes"
OUT="$(bash "$R/tick-end.sh" render --dry-run --instance "$B" 2>&1)"; RC=$?
ok "render --dry-run is usage, exit 9" "$RC" 9

OUT="$(RECORD_RC=2 bash "$S/tick-end.sh" record --instance "$B" 2>&1)"; RC=$?
ok "record failure: exit 2, one line" "$RC|$(has "$OUT" 'record: not recorded')" "2|yes"
OUT="$(bash "$S/tick-end.sh" close --instance "$B" 2>&1)"; RC=$?
ok "close without --tick and --summary is usage, exit 9" "$RC" 9

echo
echo "tick-begin-end.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
