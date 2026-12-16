#!/usr/bin/env bash
#
# dispatch-pass.test.sh — dispatch-pass.sh and tick-idle.sh against stub scripts that record their calls:
# the stage order, a spawn on every check exit but 0, the idle path in shell with a `claude` that fails the
# test if called, the idle ticks.tsv row, the lock released on every exit before the spawn (SIGTERM
# included), the `stage:` line per stage and exit, --extra, the conflict and push-rejected refusals, --brief's
# stdout against the real tick-reap.sh --brief, and no write under .loopd/review-ledger/ (task-048); a quiet --brief pass
# prints nothing and commits nothing, the shared-ledger heartbeat and AB_TICK_COST/last-pass (task-061); AB_TICK_COST/dispatch-state
# on every pass and under --mark (loopd-core/task-080).
# Real dispatch-pass.sh, tick-idle.sh, bundle-paths.sh and lib/tick-cost.sh; a real git bundle and origin.
# Reasoning: dispatcher-in-code/task-001.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dispatchpass.XXXXXX")" || { echo "dispatch-pass.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

S="$TMP/scripts"; mkdir -p "$S/lib" "$TMP/bin"
cp "$SC/dispatch-pass.sh" "$SC/tick-idle.sh" "$SC/bundle-paths.sh" "$S/"
cp "$SC/lib/tick-cost.sh" "$SC/lib/tick-ledger.sh" "$SC/lib/bounded-git.sh" "$SC/lib/union-merge.sh" "$S/lib/"
mkdir -p "$TMP/.claude-plugin"; printf '{\n  "name": "loopd",\n  "version": "9.8.7"\n}\n' > "$TMP/.claude-plugin/plugin.json"
ID=tick-20261204T120000Z-ab12
stub() { { printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s $*" >> "$TMP/calls"\n' "$1"; cat; } > "$S/$1"; }
stub tick-reap.sh <<'EOF'
[ -z "${REAP_WAIT:-}" ] || { touch "$TMP/started"; while [ ! -e "$TMP/go" ]; do sleep 0.1; done; }
[ -z "${REAP_OUT:-}" ] || printf '%b\n' "$REAP_OUT"
[ -z "${REAP_ERR:-}" ] || printf '%b\n' "$REAP_ERR" >&2
exit "${REAP_RC:-0}"
EOF
stub tick-lock.sh <<'EOF'
inst=.; [ "${2:-}" = --instance ] && inst="$3"
case "$1" in
  mint) [ "${MINT_RC:-0}" -eq 0 ] || exit "$MINT_RC"; echo "$ID" ;;
  acquire) [ "${ACQ_RC:-0}" -eq 0 ] || { echo "HELD: stub"; exit "$ACQ_RC"; }
           printf 'claimant: %s\n%s' "$ID" "${LOCK_EXTRA:-}" > "$inst/.loopd/.tick-lock" ;;
  release) rm -f "$inst/.loopd/.tick-lock" ;;
  status) [ -z "${STATUS_RC:-}" ] || exit "$STATUS_RC"; [ ! -e "$inst/.loopd/.tick-lock" ] || exit 1 ;;
esac
EOF
stub tick-delta.sh <<'EOF'
inst="$3"
case "$1" in
  check) [ -z "${CHECK_WAIT:-}" ] || { touch "$TMP/started"; while [ ! -e "$TMP/go" ]; do sleep 0.1; done; }
         echo "IDLE: fingerprint unchanged — next check in 10m"; exit "${CHECK_RC:-0}" ;;
  record) case " $* " in
    *" --idle "*) echo "* TICK idle $ID" >> "$inst/.loopd/log/2026-12.md"; echo "idle: 2026-12-04T12:00:00Z — commit .loopd/log/2026-12.md" ;;
    *) exit "${RECORD_RC:-0}" ;;
  esac ;;
esac
EOF
stub tick-spawn.sh <<'EOF'
echo "spawned: stub"; exit "${SPAWN_RC:-0}"
EOF
stub session-sweep.sh <<'EOF'
[ -z "${SWEEP_OUT:-}" ] || printf '%b\n' "$SWEEP_OUT"
[ "${SWEEP_RC:-0}" -eq 0 ] || { echo "session-sweep: cannot read this bundle's sessions — nothing stopped" >&2; exit "$SWEEP_RC"; }
EOF
stub tick-end.sh <<'EOF'
echo "record: fingerprint recorded"
EOF
stub prune-state.sh <<'EOF'
echo "prune: 0 files, 0 bytes"
EOF
stub decision-stamp.sh <<'EOF'
echo "${SELF:-me}"
EOF
stub commit-as.sh <<'EOF'
[ "${COMMIT_RC:-0}" -eq 0 ] || exit "$COMMIT_RC"
p="${!#}"; git add -- "$p" && git commit -qm "$2" -- "$p"
EOF
printf '#!/usr/bin/env bash\necho called >> "$TMP/claude"\nexit 1\n' > "$TMP/bin/claude"
chmod +x "$S"/*.sh "$TMP/bin/claude"
export TMP ID PATH="$TMP/bin:$PATH" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com \
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

n=0
fresh() {
  n=$((n+1)); B="$TMP/b$n"; O="$TMP/o$n.git"
  git init -q --bare -b main "$O"; git init -q -b main "$B"; mkdir -p "$B/.loopd/log"
  printf '.tick-lock\n.tick-cost/\n' > "$B/.loopd/.gitignore"; : > "$B/.loopd/log/2026-12.md"
  git -C "$B" add -A; git -C "$B" commit -qm init; git -C "$B" remote add origin "$O"; git -C "$B" push -q -u origin main
  : > "$TMP/calls"; rm -f "$TMP/claude" "$TMP/started" "$TMP/go"
}
run() { OUT="$(bash "$S/dispatch-pass.sh" --instance "$B" --gap 10m "$@" 2>&1)"; RC=$?; }
calls() { cut -d' ' -f1-2 "$TMP/calls" | tr '\n' ',' | sed 's/,$//'; }
last_stage() { grep '^stage: ' <<<"$OUT" | tail -n1; }
locked() { [ -e "$B/.loopd/.tick-lock" ] && echo yes || echo no; }
spawns() { grep -c '^tick-spawn.sh ' "$TMP/calls" | tr -d ' '; }

echo "== order: reap, mint, acquire, check =="
fresh; CHECK_RC=1 run
ok "reap, mint, acquire, check, spawn in that order" "$(calls)" \
  "tick-reap.sh --instance,tick-lock.sh mint,tick-lock.sh acquire,tick-delta.sh check,tick-spawn.sh --instance"
ok "…reap runs --quiet" "$(has "$(cat "$TMP/calls")" "tick-reap.sh --instance $B --quiet")" yes
ok "…acquire is --as loop with the minted claimant" \
  "$(has "$(cat "$TMP/calls")" "tick-lock.sh acquire --instance $B --as loop --agent project-manager --claimant $ID")" yes
ok "…check carries the gap" "$(has "$(cat "$TMP/calls")" "tick-delta.sh check --instance $B --gap 10m")" yes
ok "…spawn carries the id and the gap" "$(has "$(cat "$TMP/calls")" "tick-spawn.sh --instance $B --tick $ID --gap 10m")" yes

echo "== a reap at the closeLingerMinutes bound records the fingerprint under the lock =="
fresh; CHECK_RC=1 REAP_OUT="reaped: $ID · full · bound" run
ok "reap, mint, acquire, record, check, spawn" "$(calls)" \
  "tick-reap.sh --instance,tick-lock.sh mint,tick-lock.sh acquire,tick-end.sh record,tick-delta.sh check,tick-spawn.sh --instance"
ok "…and prints its line" "$(has "$OUT" 'record: fingerprint recorded')" yes
fresh; CHECK_RC=1 REAP_OUT="reaped: $ID · full" run
ok "a reap inside the bound records nothing" "$(grep -c '^tick-end.sh' "$TMP/calls" | tr -d ' ')" 0

echo "== a non-0 reap or acquire ends the pass =="
for r in 1 2 4; do
  fresh; REAP_OUT="tick x in progress" REAP_RC=$r run
  ok "reap $r: exit $r, its output, stage line, nothing after" "$RC|$(has "$OUT" 'tick x in progress')|$(last_stage)|$(calls)" \
    "$r|yes|stage: reap rc=$r|tick-reap.sh --instance"
done
for r in 1 2 3; do
  fresh; ACQ_RC=$r run
  ok "acquire $r: exit $r, stage line, no check, no spawn" "$RC|$(last_stage)|$(spawns)|$(has "$(calls)" 'tick-delta.sh')" \
    "$r|stage: acquire rc=$r|0|no"
done
fresh; MINT_RC=3 run
ok "a failed mint is acquire rc 3, nothing acquired" "$RC|$(last_stage)|$(has "$(calls)" 'acquire')" "3|stage: acquire rc=3|no"

echo "== every check exit but 0 spawns exactly once =="
for r in 1 2 5; do
  fresh; CHECK_RC=$r run
  ok "check $r: one spawn, stage spawn rc=0, no idle path" "$(spawns)|$(last_stage)|$(has "$(calls)" 'session-sweep.sh')" "1|stage: spawn rc=0|no"
done
fresh; mv "$S/tick-delta.sh" "$S/tick-delta.sh.off"; run; mv "$S/tick-delta.sh.off" "$S/tick-delta.sh"
ok "a missing tick-delta.sh spawns once (check rc 127)" "$(spawns)|$(has "$OUT" 'stage: check rc=127')" "1|yes"
for r in 1 3; do
  fresh; CHECK_RC=1 SPAWN_RC=$r run
  ok "spawn $r: exit $r, stage spawn rc=$r" "$RC|$(last_stage)" "$r|stage: spawn rc=$r"
done
ok "…spawn 3 (refused) releases the lock" "$(locked)" no
fresh; CHECK_RC=1 SPAWN_RC=1 run
ok "…spawn 1 (already released) gets no second release" "$(has "$(calls)" 'tick-lock.sh release')" no
fresh; CHECK_RC=1 run
ok "…spawn 0 keeps the lock for the tick" "$(locked)" yes
ok "…and records why on it: check's rc and first line" "$(grep '^check: ' "$B/.loopd/.tick-lock")" \
  "check: rc=1 · IDLE: fingerprint unchanged — next check in 10m"
fresh; mv "$S/tick-delta.sh" "$S/tick-delta.sh.off"; run; mv "$S/tick-delta.sh.off" "$S/tick-delta.sh"
ok "…a missing tick-delta.sh records rc 127" "$(grep '^check: ' "$B/.loopd/.tick-lock")" "check: rc=127"

echo "== check 0: the idle path, no claude =="
fresh; H0="$(git -C "$B" rev-parse HEAD)"; CHECK_RC=0 run
ok "idle: exit 0, stage check rc=0 then idle rc=0" "$RC|$(has "$OUT" 'stage: check rc=0')|$(last_stage)" "0|yes|stage: idle rc=0"
ok "…sweep, prune, record --keep-recorded, release in order: no record --idle, no commit" \
  "$(calls | sed 's/^.*tick-delta.sh check,//')|$(has "$(cat "$TMP/calls")" "record --instance $B --keep-recorded")" \
  "session-sweep.sh $B,prune-state.sh $B,tick-delta.sh record,tick-lock.sh release|yes"
ok "…prune is --apply --offline" "$(has "$(cat "$TMP/calls")" "prune-state.sh $B --apply --offline")" yes
ok "…no new commit, nothing pushed, the tree clean" \
  "$(git -C "$B" rev-parse HEAD)|$(git -C "$O" rev-parse main)|$(git -C "$B" status --porcelain)" "$H0|$H0|"
ok "…no claude process started" "$([ -e "$TMP/claude" ] && echo called || echo none)" none
ok "…no spawn, lock released" "$(spawns)|$(locked)" "0|no"
ok "…the IDLE line is printed" "$(has "$OUT" 'IDLE: fingerprint unchanged')" yes
row="$(grep "^$ID	" "$B/.loopd/.tick-cost/ticks.tsv")"
ok "…a ticks.tsv row for its id: tokens 0, kind idle, no why, the plugin version last" \
  "$(cut -f2,7,8 <<<"$row" | tr '\t' ' ')|$(awk -F'\t' '{ print NF }' <<<"$row")" "0 idle version=9.8.7|8"
fresh; git -C "$B" remote remove origin; CHECK_RC=0 run
ok "no origin: no push, idle rc 0" "$RC|$(last_stage)" "0|stage: idle rc=0"
fresh; echo x > "$B/x"; git -C "$B" add x; git -C "$B" commit -qm ahead; CHECK_RC=0 run
ok "HEAD ahead of its upstream (the reaper's commit): pushed" "$RC|$(git -C "$O" rev-parse main)" "0|$(git -C "$B" rev-parse HEAD)"

echo "== a shared ledger: one tracked idle line per ownerLiveMinutes/2 (D282) =="
shared() { echo "* TICK 2026-12-04T11:00:00Z by other idle — fingerprint unchanged (tick-delta) · tick-o" >> "$B/.loopd/log/2026-12.md"
  [ -z "${1:-}" ] || echo "* TICK $1 by me idle — fingerprint unchanged (tick-delta) · tick-m" >> "$B/.loopd/log/2026-12.md"
  git -C "$B" commit -qam shared; git -C "$B" push -q origin main; }
NOW=$(date -u -j -f %Y-%m-%dT%H:%M:%SZ 2026-12-04T12:00:00Z +%s 2>/dev/null || date -u -d 2026-12-04T12:00:00Z +%s)
fresh; shared 2026-12-04T11:00:00Z; TICK_IDLE_NOW=$NOW CHECK_RC=0 run
ok "another login, my last line 60m old: record --idle, commit, push" \
  "$RC|$(has "$(cat "$TMP/calls")" "--idle --tick-id $ID")|$(has "$(calls)" 'commit-as.sh')|$(git -C "$O" rev-parse main)" \
  "0|yes|yes|$(git -C "$B" rev-parse HEAD)"
fresh; shared 2026-12-04T11:45:00Z; H0="$(git -C "$B" rev-parse HEAD)"; TICK_IDLE_NOW=$NOW CHECK_RC=0 run
ok "…my last line 15m old: no ledger line, no commit" "$RC|$(has "$(calls)" 'commit-as.sh')|$(git -C "$B" rev-parse HEAD)" "0|no|$H0"
fresh; echo "* TICK 2026-12-04T09:00:00Z by me idle — x" >> "$B/.loopd/log/2026-12.md"
git -C "$B" commit -qam mine; H0="$(git -C "$B" rev-parse HEAD)"; git -C "$B" push -q origin main; TICK_IDLE_NOW=$NOW CHECK_RC=0 run
ok "…a ledger naming only me: no ledger line" "$RC|$(has "$(calls)" 'commit-as.sh')|$(git -C "$B" rev-parse HEAD)" "0|no|$H0"
peer() { git clone -q "$O" "$TMP/p$n"; echo "* TICK $1 by other idle — x · tick-o" >> "$TMP/p$n/.loopd/log/2026-12.md"
  git -C "$TMP/p$n" commit -qam peer; git -C "$TMP/p$n" push -q origin main; git -C "$B" fetch -q origin; }
fresh; peer 2026-12-04T11:30:00Z; TICK_IDLE_NOW=$NOW CHECK_RC=0 run
ok "…another login only on origin (check fetched it): merged, then the tracked line pushed" \
  "$RC|$(has "$(calls)" 'commit-as.sh')|$(grep -c 'by other' "$B/.loopd/log/2026-12.md")|$(git -C "$O" rev-parse main)" \
  "0|yes|1|$(git -C "$B" rev-parse HEAD)"
fresh; echo "* TICK 2026-12-04T11:50:00Z by me close — x · tick-m" >> "$B/.loopd/log/2026-12.md"; git -C "$B" commit -qam close
peer 2026-12-04T11:55:00Z; TICK_IDLE_NOW=$NOW CHECK_RC=0 run
ok "an unpushed ledger commit, origin ahead by a peer's: union rebase, pushed, idle rc 0" \
  "$RC|$(last_stage)|$(has "$(calls)" 'commit-as.sh')|$(grep -c 'TICK' "$B/.loopd/log/2026-12.md")|$(git -C "$O" rev-parse main)" \
  "0|stage: idle rc=0|no|2|$(git -C "$B" rev-parse HEAD)"

echo "== wanted.pending is consumed once =="
fresh; mkdir -p "$B/.loopd/.tick-cost"; echo 3 > "$B/.loopd/.tick-cost/wanted.pending"; CHECK_RC=0 run
ok "first idle row carries the 3 pending fires, file gone" \
  "$(tail -n1 "$B/.loopd/.tick-cost/ticks.tsv" | cut -f6)|$([ -e "$B/.loopd/.tick-cost/wanted.pending" ] && echo kept || echo gone)" "3|gone"
: > "$TMP/calls"; CHECK_RC=0 run
ok "…the next idle row carries 0" "$(tail -n1 "$B/.loopd/.tick-cost/ticks.tsv" | cut -f6)" 0
fresh; mkdir -p "$B/.loopd/.tick-cost"; CHECK_RC=0 LOCK_EXTRA=$'session: s-1\n' bash "$S/tick-lock.sh" acquire --instance "$B" >/dev/null
bash "$S/tick-idle.sh" --instance "$B" --tick-id "$ID" >/dev/null 2>&1
ok "a lock with session: (a tick's step 0.9) writes no row: the reaper does" \
  "$(grep -c . "$B/.loopd/.tick-cost/ticks.tsv" 2>/dev/null || echo 0)" 0

echo "== a sweep that edited a task spawns =="
for l in 'handed-off 1234abcd (3h) busy' 'stopped 1234abcd (3h) stalled' 'escalated 1234abcd (3h) stalled' \
         'redispatch 1234abcd 1234abcd-0a1b2c3d' 'parked Q2 1234abcd 1234abcd-0a1b2c3d'; do
  fresh; CHECK_RC=0 SWEEP_OUT="$l" run
  ok "sweep '${l%% *}': spawn, no record --idle" "$(spawns)|$(has "$(calls)" 'tick-delta.sh record')|$(last_stage)" "1|no|stage: spawn rc=0"
  ok "…the lock says check 0 and why the idle path refused" "$(grep '^check: ' "$B/.loopd/.tick-lock")" \
    "check: rc=0 · IDLE: fingerprint unchanged — next check in 10m · full tick owed: the sweep edited a task"
done
fresh; CHECK_RC=0 SWEEP_OUT='stopped 1234abcd (3h) finished' run
ok "a plain stop stays idle, its line in last-pass" "$(last_stage)|$(has "$(cat "$B/.loopd/.tick-cost/last-pass")" 'stopped 1234abcd (3h) finished')" "stage: idle rc=0|yes"
fresh; shared; CHECK_RC=0 SWEEP_OUT='stopped 1234abcd (3h) finished' run
ok "…and on --swept when the line is tracked" "$(has "$(cat "$TMP/calls")" '--swept stopped 1234abcd (3h) finished')" yes

echo "== the trap releases the lock on every exit before the spawn =="
fresh; shared; CHECK_RC=0 COMMIT_RC=1 run
ok "failing heartbeat commit: idle rc 2, lock released, no spawn" "$RC|$(last_stage)|$(locked)|$(spawns)" "2|stage: idle rc=2|no|0"
fresh; CHECK_RC=0 SWEEP_RC=2 run
ok "failing sweep: idle rc 2, nothing recorded, lock released, no spawn" \
  "$RC|$(last_stage)|$(has "$(calls)" 'tick-delta.sh record')|$(locked)|$(spawns)" "2|stage: idle rc=2|no|no|0"
ok "…its exit and stderr are reported" "$(has "$OUT" "session-sweep.sh exited 2 — session-sweep: cannot read this bundle's sessions")" yes
fresh; CHECK_RC=0 RECORD_RC=1 run
ok "failing record: idle rc 2, lock released, no spawn" "$RC|$(last_stage)|$(locked)|$(spawns)" "2|stage: idle rc=2|no|0"
fresh; printf '#!/bin/sh\nexit 1\n' > "$O/hooks/pre-receive"; chmod +x "$O/hooks/pre-receive"
ok "…the fixture: origin refuses a push" "$(git -C "$B" push -q origin HEAD:refs/heads/probe >/dev/null 2>&1; echo $?)" 1
echo x > "$B/x"; git -C "$B" add x; git -C "$B" commit -qm ahead; : > "$TMP/calls"; CHECK_RC=0 run
ok "rejected push: idle rc 2, lock released, no spawn" "$RC|$(last_stage)|$(locked)|$(spawns)" "2|stage: idle rc=2|no|0"
ok "…and the fingerprint record is skipped" "$(grep -c '^tick-delta.sh record --instance [^ ]*$' "$TMP/calls" | tr -d ' ')" 0
fresh; CHECK_WAIT=1 bash "$S/dispatch-pass.sh" --instance "$B" --gap 10m >/dev/null 2>&1 & pid=$!
i=0; while [ ! -e "$TMP/started" ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done
ok "…the pass holds the lock while check runs" "$(locked)" yes
kill -TERM "$pid"; touch "$TMP/go"; wait "$pid"; RC=$?
ok "SIGTERM: exit 143, lock released, no spawn" "$RC|$(locked)|$(spawns)" "143|no|0"

echo "== conflicts spawn instead of committing =="
fresh; git -C "$B" checkout -qb side; echo a > "$B/f"; git -C "$B" add f; git -C "$B" commit -qm a
git -C "$B" checkout -q main; echo b > "$B/f"; git -C "$B" add f; git -C "$B" commit -qm b
git -C "$B" merge -q side >/dev/null 2>&1; : > "$TMP/calls"; CHECK_RC=0 run
ok "a U line: spawn, no commit" "$(spawns)|$(has "$(calls)" 'commit-as.sh')" "1|no"
fresh; mkdir -p "$B/.git/rebase-merge"; CHECK_RC=0 run
ok "a rebase in progress: spawn, no commit" "$(spawns)|$(has "$(calls)" 'commit-as.sh')" "1|no"

echo "== --extra =="
fresh; CHECK_RC=1 REAP_OUT='reaped: x · idle' run --extra
ok "--extra goes to the reaper" "$(has "$(cat "$TMP/calls")" "tick-reap.sh --instance $B --quiet --extra")" yes
ok "…no tick-wanted line: stop after the reap" "$RC|$(last_stage)|$(calls)" "0|stage: reap rc=0|tick-reap.sh --instance"
fresh; CHECK_RC=1 REAP_OUT='tick-wanted 2m · cron 5 12 4 12 * · in 60s · extra 1/24 today' run --extra
ok "…a tick-wanted line: the pass goes on to spawn" "$(spawns)|$(last_stage)" "1|stage: spawn rc=0"

echo "== --brief: a quiet pass prints nothing; any other prints only the allowed lines (task-048, task-061) =="
brun() { bash "$S/dispatch-pass.sh" --instance "$B" --gap 10m --brief "$@" > "$TMP/so" 2> "$TMP/se"; RC=$?
  SO="$(cat "$TMP/so")"; SE="$(cat "$TMP/se")"; LP="$(cat "$B/.loopd/.tick-cost/last-pass" 2>/dev/null)"; }
stamp() { sed -n '1s/^[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z //p' <<<"$LP"; }
WANT='tick-wanted 2m · cron 5 12 4 12 * · in 60s · extra 1/24 today'
fresh; H0="$(git -C "$B" rev-parse HEAD)"; CHECK_RC=0 brun
ok "idle: nothing on either stream, exit 0" "$RC|$SO|$SE" "0||"
ok "…no new commit, tree clean" "$(git -C "$B" rev-parse HEAD)|$(git -C "$B" status --porcelain)" "$H0|"
ok "…last-pass: the stamped stage line, then the dropped lines" "$(stamp)|$(has "$LP" 'IDLE: fingerprint')" "stage: idle rc=0|yes"
fresh; ACQ_RC=1 REAP_ERR='tick-wanted 2m · capped 24/24 today' brun
ok "held, a capped line: nothing, exit 0" "$RC|$SO|$SE|$(stamp)" "0|||stage: acquire rc=1"
fresh; REAP_RC=1 REAP_ERR='tick x in progress (session 1234abcd, working) — nothing to dispatch this pass.' brun
ok "still running: nothing, exit 0" "$RC|$SO|$SE" "0||"
ok "…the in-progress line in last-pass" "$(has "$LP" 'tick x in progress')" yes
fresh; REAP_RC=1 REAP_ERR="tick x in progress — nothing to dispatch this pass."$'\n'"$WANT" brun
ok "still running, a cron tick-wanted line on stderr: it, then the stage line, exit 0" "$RC|$SO|$SE" "0|$WANT"$'\n'"stage: reap rc=1|"
fresh; CHECK_RC=0 REAP_ERR="reaped: x · idle"$'\n'"deadline p/task-1 Q1 2026-12-04T13:00:00Z"$'\n'"$WANT" brun
ok "an idle pass with a deadline on stderr: the deadline, no tick-wanted, the stage line" "$RC|$SO|$SE" \
  "0|deadline p/task-1 Q1 2026-12-04T13:00:00Z"$'\n'"stage: idle rc=0|"
fresh; REAP_ERR='reaped: x · idle' brun --extra
ok "a wanted fire whose marker cleared: nothing, exit 0" "$RC|$SO|$SE" "0||"
BLK=$'changed: done 1 [p/task-002] · merged 1\nℹ️ **Needs you:**\n- #3 ✅ **prom** — [T](/projects/p/tasks/t.md) · refined `prom 3`'
fresh; H0="$(git -C "$B" rev-parse HEAD)"; CHECK_RC=0 REAP_OUT="$BLK" REAP_ERR="reaped: $ID · full" brun
ok "reaped then idle: changed:, the block, the stage line" "$RC|$SO|$SE" "0|$BLK"$'\n'"stage: idle rc=0|"
ok "…no new commit" "$(git -C "$B" rev-parse HEAD)" "$H0"
fresh; CHECK_RC=1 REAP_OUT="$BLK"$'\nunpushed: 1 commit(s) ahead of origin/main' \
  REAP_ERR="reaped: $ID · full · facts: done=1 · COST: usage tokens=9"$'\ndeadline p/task-1 Q1 2026-12-04T13:00:00Z\n'"$WANT" brun
ok "a full pass: only the allowed lines, the stage line last, exit 0" "$RC|$SE|$SO" \
  "0||$BLK"$'\nunpushed: 1 commit(s) ahead of origin/main\ndeadline p/task-1 Q1 2026-12-04T13:00:00Z\nspawned: stub\nstage: spawn rc=0'
ok "…reaped:, COST, IDLE and the check stage only in last-pass" \
  "$(has "$LP" "reaped: $ID")|$(has "$LP" 'COST:')|$(has "$LP" 'stage: check rc=1')|$(stamp)" "yes|yes|yes|stage: spawn rc=0"
ok "…the reaper ran --quiet --brief" "$(has "$(cat "$TMP/calls")" "tick-reap.sh --instance $B --quiet --brief")" yes
fresh; CHECK_RC=0 REAP_OUT='try: projects/p/tasks/t.md Q2 11111111-aaaabbbb' REAP_ERR="reaped: $ID · idle" brun
ok "an idle pass with a try: line: it, then the stage line (an allowed prefix, task-062)" "$RC|$SO|$SE" "0|try: projects/p/tasks/t.md Q2 11111111-aaaabbbb"$'\n'"stage: idle rc=0|"
fresh; CHECK_RC=1 REAP_ERR="reaped: $ID · full · bound" brun
ok "…a bound reap read from stderr still records the fingerprint" "$(has "$(calls)" 'tick-end.sh record')" yes
fresh; ACQ_RC=2 REAP_ERR='tick-wanted 2m · capped 24/24 today' brun
ok "acquire rc=2 fails: every line on stdout, exit 2" "$RC|$(has "$SO" 'HELD: stub')|$(has "$SO" 'tick-wanted 2m')|$(tail -n1 <<<"$SO")" \
  "2|yes|yes|stage: acquire rc=2"
fresh; REAP_RC=2 REAP_ERR='UNKNOWN: cannot read session x' brun
ok "reap rc=2 fails: its diagnostic on stdout" "$RC|$SO" $'2|UNKNOWN: cannot read session x\nstage: reap rc=2'
fresh; CHECK_RC=1 REAP_ERR='reaper-stderr-line' run
ok "without --brief the reaper's stderr is merged as before" "$(has "$OUT" 'reaper-stderr-line')|$(has "$(cat "$TMP/calls")" '--brief')" "yes|no"
fresh; CHECK_RC=1 REAP_ERR="$WANT" brun --extra
ok "--brief --extra: a tick-wanted line on stderr goes on to spawn" "$(spawns)" 1

fresh; mkdir -p "$TMP/tmpdir"
REAP_WAIT=1 REAP_ERR=x TMPDIR="$TMP/tmpdir" bash "$S/dispatch-pass.sh" --instance "$B" --gap 10m --brief >/dev/null 2>&1 & pid=$!
i=0; while [ ! -e "$TMP/started" ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done
held="$(ls "$TMP/tmpdir" | grep -c '^dispatch-pass\.' | tr -d ' ')"
kill -TERM "$pid"; touch "$TMP/go"; wait "$pid"; RC=$?
ok "--brief, SIGTERM during the reap: exit 143, its temp file removed (held while it ran)" \
  "$RC|$held|$(ls "$TMP/tmpdir" | grep -c '^dispatch-pass\.' | tr -d ' ')" "143|1|0"

echo "== AB_TICK_COST/dispatch-state: one line every pass, and --mark started|stopped (task-080) =="
ds() { cat "$B/.loopd/.tick-cost/dispatch-state" 2>/dev/null; }
shape() { ds | sed -E 's/last=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z/last=ISO/'; }
fresh; CHECK_RC=0 run
ok "an idle pass writes gap, last, stage and a free lock" "$(shape)" "gap=10m last=ISO stage=idle rc=0 lock=free"
ok "…as one line, gitignored" "$(ds | grep -c .)|$(git -C "$B" check-ignore -q .loopd/.tick-cost/dispatch-state && echo ignored)" "1|ignored"
fresh; CHECK_RC=1 LOCK_EXTRA=$'timestamp: 2026-12-04T12:00:00Z\n' run
ok "a spawn records the held lock and when it was taken" "$(shape)" "gap=10m last=ISO stage=spawn rc=0 lock=held@2026-12-04T12:00:00Z"
fresh; REAP_RC=1 run
ok "a tick still running at the reap is held" "$(shape)" "gap=10m last=ISO stage=reap rc=1 lock=held"
for st in "acquire 2" "reap 4"; do
  fresh; if [ "${st% *}" = acquire ]; then ACQ_RC=2 run; else REAP_RC=4 run; fi
  ok "$st: the lock is blocked" "$(shape)" "gap=10m last=ISO stage=${st% *} rc=${st#* } lock=blocked"
done
fresh; run --mark started
ok "--mark started: exit 0, silent, stage=started, only the lock read" "$RC|$OUT|$(shape)|$(calls)" "0||gap=10m last=ISO stage=started rc=0 lock=free|tick-lock.sh status"
prev="$(ds)"; run --mark stopped
ok "--mark stopped keeps the gap and the last pass" "$RC|$OUT|$(ds)" "0||${prev/stage=started/stage=stopped}"
fresh; mkdir -p "$B/.loopd/.tick-cost"
printf 'gap=30m last=2026-12-04T11:00:00Z stage=spawn rc=0 lock=held@2026-12-04T11:00:00Z\n' > "$B/.loopd/.tick-cost/dispatch-state"
run --mark stopped
ok "--mark stopped re-reads the lock: no .tick-lock is free" "$(ds)" "gap=30m last=2026-12-04T11:00:00Z stage=stopped rc=0 lock=free"
printf 'gap=30m last=2026-12-04T11:00:00Z stage=spawn rc=0 lock=held@2026-12-04T11:00:00Z\n' > "$B/.loopd/.tick-cost/dispatch-state"
run --mark started
ok "--mark started re-reads it too: an old held is not carried" "$(shape)" "gap=10m last=ISO stage=started rc=0 lock=free"
printf 'claimant: %s\ntimestamp: 2026-12-04T12:00:00Z\n' "$ID" > "$B/.loopd/.tick-lock"; run --mark started
ok "…a held lock is held, with when it was taken" "$(shape)" "gap=10m last=ISO stage=started rc=0 lock=held@2026-12-04T12:00:00Z"
STATUS_RC=2 run --mark stopped
ok "…a lock tick-lock.sh calls stale or unreadable is blocked" "$(shape)" "gap=10m last=ISO stage=stopped rc=0 lock=blocked"
fresh; run --mark stopped
ok "--mark stopped with no record still records stopped" "$(shape)" "gap=10m last=ISO stage=stopped rc=0 lock=free"
fresh; run --mark later
ok "--mark takes only started or stopped" "$RC|$(ds)" "3|"

echo "== a pass writes nothing under .loopd/review-ledger/ (D235) =="
for c in 0 1; do
  fresh; CHECK_RC=$c REAP_OUT="reaped: $ID · full · facts: merged=1" run
  ok "check $c: no .loopd/review-ledger/" "$RC|$([ -e "$B/.loopd/review-ledger" ] && echo written || echo none)" "0|none"
  fresh; CHECK_RC=$c REAP_OUT="changed: merged 1" brun
  ok "…nor under --brief" "$RC|$([ -e "$B/.loopd/review-ledger" ] && echo written || echo none)" "0|none"
done

echo "== the real tick-reap.sh --brief: the changed: line and the alarm lines =="
mkdir -p "$TMP/rbin" "$TMP/rst"
cat > "$TMP/rbin/claude" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in agents) cat "$TMP/rst/agents.json" ;; stop) ;; *) exit 1 ;; esac
STUB
chmod +x "$TMP/rbin/claude"
RSID=1234abcd-0000-4000-8000-00000000000a; TS=2026-10-29T10:00:00Z
rstate() { printf '[{"id":"1234abcd","sessionId":"%s","state":"%s"}]\n' "$RSID" "$1" > "$TMP/rst/agents.json"; }
rbundle() {
  n=$((n+1)); R="$TMP/r$n"; mkdir -p "$R/.loopd"; echo '{}' > "$R/instance.config.json"
  printf '# Log\n' > "$R/.loopd/log.md"; printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n/.loopd/AWAITING.md\n' > "$R/.gitignore"
  cp "$REPO/tests/fixtures/needs-you-block/one-row.md" "$R/.loopd/AWAITING.md"
  git -C "$R" init -q; git -C "$R" add -A; git -C "$R" commit -qm init
}
rlock() { RID="$(bash "$SC/tick-lock.sh" mint)"
  bash "$SC/tick-lock.sh" acquire --instance "$R" --as loop --agent project-manager --claimant "$RID" >/dev/null 2>&1
  printf 'session: %s\nspawned: %s\n' "$RSID" "$(date -u +%s)" >> "$R/.loopd/.tick-lock"; }
rclose() { rlock; printf '* TICK %s by me open: %s · x\n* TICK %s by me close: %s\n' "$TS" "$RID" "$TS" "$1" >> "$R/.loopd/log.md"
  git -C "$R" add -A; git -C "$R" commit -qm tick; rstate done; }
rreap() { PATH="$TMP/rbin:$PATH" CLAUDE_CONFIG_DIR="$TMP/rcfg" CONTROL_PLANE_AUTHOR_EMAIL=t@example.com \
    bash "${RSC:-$SC}/tick-reap.sh" --instance "$R" --brief > "$TMP/so" 2> "$TMP/se"
  RC=$?; SO="$(cat "$TMP/so")"; SE="$(cat "$TMP/se")"; }
F0='dispatched=0 done=0 cancelled=0 merged=0 refined=0'
rbundle; rclose "y · facts: $F0"; rreap
ok "all zero, block changed: no changed: line, the block alone" "$RC|$(head -n1 <<<"$SO")|$(has "$SO" '#3')" "0|ℹ️ **Needs you:**|yes"
ok "…reaped: on stderr, not stdout" "$(has "$SE" "reaped: $RID · full · facts: $F0")|$(has "$SO" 'reaped:')" "yes|no"
rclose "y · facts: $F0"; rreap
ok "…the same block again: stdout empty" "$RC|$SO" "0|"
rclose "y · facts: dispatched=unknown done=unknown cancelled=unknown merged=unknown refined=unknown"; rreap
ok "unknown counts kept as is" "$SO" "changed: dispatched unknown · done unknown · cancelled unknown · merged unknown · refined unknown"
rclose "y · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=1 [p/task-003]"; rreap
ok "refined only" "$SO" "changed: refined 1 [p/task-003]"
rclose "y · facts: dispatched=1 [p/task-001] done=1 [p/task-002] cancelled=0 merged=1 (tick 1, attribution unknown 0) refined=0 · z"; rreap
ok "non-zero counts with their ids, no attribution" "$SO" "changed: dispatched 1 [p/task-001] · done 1 [p/task-002] · merged 1"
rclose "y"; rreap
ok "no fragment: no line" "$RC|$SO" "0|"
rlock; printf '* TICK %s by me open: %s · x\n' 2026-10-29T11:00:00Z "$RID" >> "$R/.loopd/log.md"; git -C "$R" add -A; git -C "$R" commit -qm o; rstate done; rreap
ok "a dead tick is named" "$RC|$SO" "0|changed: tick dead"
RSC="$TMP/rsc"; cp -R "$SC" "$RSC"; printf '#!/bin/sh\nexit 1\n' > "$RSC/commit-as.sh"
rlock; printf '* TICK %s by me open: %s · x\n' 2026-10-29T12:00:00Z "$RID" >> "$R/.loopd/log.md"; git -C "$R" add -A; git -C "$R" commit -qm o; rstate done; rreap
ok "…an uncommitted close: its commit-by-name line on stdout" "$(sed -n 1p <<<"$SO" | grep -c 'could not commit it — commit that file by name.')|$(sed -n 2p <<<"$SO")" "1|changed: tick dead"
git -C "$R" add -A; git -C "$R" commit -qm c; rm -rf "$RSC"; RSC=""
cp "$REPO/tests/fixtures/needs-you-block/zero-rows.md" "$R/.loopd/AWAITING.md"; rclose "y"; rreap
ok "Nothing needs you. goes to stderr" "$SO|$(has "$SE" 'Nothing needs you.')" "|yes"
DGL="autonomy downgraded: p asks yolo, gated in force (AUTONOMY.md absent) · next: run \`/plugin install loopd-yolo@loopd\`, or set \`autonomy: gated\` in projects/p/project.md"
mkdir -p "$R/projects/p"; printf -- '---\ntype: Project\nstatus: active\nautonomy: yolo\n---\n' > "$R/projects/p/project.md"
rclose "y"; rreap
ok "a changed autonomy downgraded: line is kept on stdout" "$SO" "$DGL"
rclose "y"; rreap
ok "…and dropped while unchanged" "$SO" ""

echo
echo "dispatch-pass.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
