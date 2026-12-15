#!/usr/bin/env bash
#
# tick-wanted.test.sh — the `.tick-wanted` marker: tick-wanted.sh writes it (touch; merged only
# when a ready task's depends_on is met), session-handoff.sh never does, and tick-reap.sh
# reports it as its last line on exit 0 and exit 1 with a cron at the running tick's spawn plus
# the p75 of full rows' column 4 (doubling past each miss), clears it once this clone mints a
# later tick id (never on a typed ledger timestamp), counts `--extra` fires only while it stands
# into ticks.tsv's `wanted` column, and stops printing a cron at 24 a UTC day.
# A stub `claude` records every argv. Reasoning: ticket-to-pr-latency/task-004.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
FX="$REPO/tests/fixtures/tick-reap-children"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickwanted.XXXXXX")" || { echo "tick-wanted.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TMP/argv"
case "${1:-}" in
  --bg) echo "backgrounded · 1234abcd" ;;
  stop) ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export TMP PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cfg" AB_SESSIONS_LISTING="$TMP/listing.json"
JOB="$CLAUDE_CONFIG_DIR/jobs/1234abcd/state.json"; mkdir -p "${JOB%/*}"
TS=2026-11-16T17:00:00Z
CFG='{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" } }'

listing() { python3 - "$FX/$1.row.json" > "$AB_SESSIONS_LISTING" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1])); rows[0]["state"] = "blocked"
print(json.dumps(rows))
PY
}
job() { cp "$FX/$1.state.json" "$JOB"; }
n=0
spawned() { # -> B: a bundle whose lock holds a spawned tick, its entry open, its fork live
  n=$((n+1)); B="$TMP/b$n"; mkdir -p "$B/.loopd"
  printf '%s\n' "$CFG" > "$B/instance.config.json"
  printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$B/.gitignore"
  ID="$(bash "$SC/tick-lock.sh" mint)"
  printf '# Log\n\n* TICK %s by me open: %s · refining\n' "$TS" "$ID" > "$B/.loopd/log.md"
  { git -C "$B" init -q && git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm init; } >/dev/null 2>&1
  listing fork-live; job fork-live
  bash "$SC/tick-lock.sh" acquire --instance "$B" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
    && bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --gap 10m >/dev/null 2>&1 \
    || { echo "tick-wanted.test: could not spawn the fixture tick" >&2; exit 2; }
  TC="$B/.loopd/.tick-cost"; mkdir -p "$TC"; W="$TC/.tick-wanted"
}
closed() { printf '* TICK %s by me close: refined 3 drafts\n' "$TS" >> "$B/.loopd/log.md"
           { git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm close; } >/dev/null 2>&1
           job blocked; }
want() { bash "$SC/tick-wanted.sh" touch --instance "$B" --by "${1:-answer}" >/dev/null; }
reap() { OUT="$(bash "$SC/tick-reap.sh" --instance "$B" "$@" 2>&1)"; RC=$?; LAST="$(tail -n1 <<<"$OUT")"; }
field() { sed -n "s/.* · $1 \([^·]*\).*/\1/p" <<<"$LAST" | sed 's/ *$//'; }
spawn_epoch() { awk '/^spawned:/ { print $2 }' "$B/.loopd/.tick-lock"; }
iso_at() { date -u -r "$1" "+$2" 2>/dev/null || date -u -d "@$1" "+$2"; }
later_id() { echo "tick-$(iso_at "$(date +%s)" %Y%m%dT%H%M%SZ)-beef"; }
aged() { local e=$(( $(date +%s) - 120 )); printf '%s %s answer\n' "$(iso_at "$e" %Y-%m-%dT%H:%M:%SZ)" "$e" > "$W"; }
cron_at() { # <epoch> -> the cron the reaper should print for that minute (local time)
  local f; f="$(date -r "$1" '+%M %H %d %m' 2>/dev/null || date -d "@$1" '+%M %H %d %m')"; set -- $f
  echo "$((10#$1)) $((10#$2)) $((10#$3)) $((10#$4)) *"
}

echo "== tick-wanted.sh touch =="
spawned
ok "no bundle: exit 1, nothing written" "$(bash "$SC/tick-wanted.sh" touch --instance "$TMP/bin" >/dev/null; echo $?):$([ -e "$TMP/bin/.loopd" ] && echo yes || echo no)" "1:no"
want; ok "touch writes <ISO> <epoch> <writer> under AB_TICK_COST" "$(awk '{ print NF, $3 }' "$W")" "3 answer"
ok "…in a directory that ignores itself" "$(cat "$TC/.gitignore")" "*"
ok "…and spawns nothing" "$(grep -c '^--bg' "$TMP/argv" | tr -d ' ')" 1

echo "== the reaper: exit 1 (running) =="
reap
ok "exit 1, the in-progress line first" "$RC:$(head -n1 <<<"$OUT" | grep -c "^tick $ID in progress" | tr -d ' ')" "1:1"
ok "…tick-wanted is the last line" "$(has "$LAST" 'tick-wanted 0m · cron ')" yes
ok "…with no rows yet, a 60s base: one to three minutes out" "$(field in | tr -d s | awk '{ print ($1 >= 60 && $1 <= 180) }')" 1
printf 'a\t1\t1\t60000\tx\t0\tfull\nb\t1\t1\t120000\tx\t0\tfull\nc\t1\t1\t600000\tx\t0\tfull\t-\tinput=3 cache_read=900000 cache_write=40 output=27 turns=12 ctx_start=40000 ctx_end=90000\nd\t1\t1\t1200000\tx\t0\tfull\n' > "$TC/ticks.tsv"
for i in 1 2 3 4 5 6 7 8; do printf 'i%s\t1\t1\t1000\tx\t0\tidle\n' "$i"; done >> "$TC/ticks.tsv"
reap; t=$(( ( $(spawn_epoch) + 600 + 59 ) / 60 * 60 ))
ok "aimed at spawn + p75 of full rows (600s; eight 1s idle rows ignored)" "$(field cron)" "$(cron_at "$t")"
d=$(( $(field in | tr -d s) + $(date +%s) - t )); ok "…and the delay agrees (within 2s of the clock)" "$(( d >= 0 && d <= 2 ))" 1
C1="$(field cron)"; awk -F'\t' -v OFS='\t' 'NR % 2 { $(NF + 1) = "version=4.33.0" } 1' "$TC/ticks.tsv" > "$TC/mixed" && mv "$TC/mixed" "$TC/ticks.tsv"
reap; ok "…the same with version-tagged rows mixed among 7- and 9-column ones" "$(field cron)" "$C1"
sp=$(( $(date +%s) - 3600 )); sed -i.bak "s/^spawned: .*/spawned: $sp/" "$B/.loopd/.tick-lock"
reap; ok "a tick 60m in, p75 10m: backs off to spawn + 80m, not a minute out" "$(field cron)" "$(cron_at $(( (sp + 4800 + 59) / 60 * 60 )))"
reap --quiet; ok "--quiet keeps the line last" "$RC:$(has "$LAST" 'tick-wanted ')" "1:yes"

echo "== the reaper: exit 0 (reaped) =="
closed; reap --quiet
ok "exit 0, reaped: then tick-wanted" "$RC:$(grep -n '^reaped: \|^tick-wanted ' <<<"$OUT" | cut -d: -f1 | tr '\n' ' ')" "0:1 $(grep -c . <<<"$OUT") "
ok "nothing held: still reported" "$(reap; echo "$RC:$(has "$LAST" 'tick-wanted ')")" "0:yes"

echo "== a tick this clone mints later clears it; a typed timestamp does not =="
printf '* TICK %s by other open: tick-20991231T000000Z-0000 · walking\n' "$(iso_at $(( $(date +%s) + 3600 )) %Y-%m-%dT%H:%M:%SZ)" >> "$B/.loopd/log.md"
reap; ok "a later open line typed by any clone: still wanted" "$(has "$LAST" 'tick-wanted ')" yes
printf 'tick-%s-beef\t1\t1\t1000\tx\t0\tidle\n' "$(iso_at $(( $(date +%s) + 3600 )) %Y%m%dT%H%M%SZ)" >> "$TC/ticks.tsv"
reap; ok "an id from the future (a clock jump) never clears it" "$(has "$LAST" 'tick-wanted ')" yes
aged; printf '%s\t1\t1\t1000\t%s\t0\tidle\n' "$(later_id)" "$(iso_at "$(date +%s)" %Y-%m-%dT%H:%M:%SZ)" >> "$TC/ticks.tsv"
reap; ok "an idle tick minted later (its ticks.tsv row): no line, marker gone" "$(has "$OUT" 'tick-wanted')$([ -e "$W" ] && echo yes || echo no)" "nono"
spawned; aged; sed -i.bak "s/^claimant: .*/claimant: $(later_id)/" "$B/.loopd/.tick-lock"
reap; ok "a running tick minted later (the lock's claimant): cleared" "$(has "$OUT" 'tick-wanted')$([ -e "$W" ] && echo yes || echo no)" "nono"
reap --extra; ok "an --extra fire on a cleared marker counts nothing" "$([ -e "$TC/wanted.pending" ] && echo yes || echo no)" no

echo "== --extra counts into the wanted column; the daily cap =="
spawned; want
reap --quiet --extra; reap --quiet --extra
ok "two extra fires pending, both counted" "$(cat "$TC/wanted.pending"):$(field extra)" "2:2/24 today"
closed; reap --quiet
ok "the reaped row's 6th column is 2, pending cleared" "$(tail -n1 "$TC/ticks.tsv" | cut -f1,6):$([ -e "$TC/wanted.pending" ] && echo yes || echo no)" "$ID	2:no"
spawned; want; d="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf 'x\t1\t1\t60000\t%s\t20\ny\t1\t1\t60000\t2000-01-01T00:00:00Z\t9\nz\t1\t1\t60000\t%s\t3\tfull\tversion=4.33.0\n' "$d" "$d" > "$TC/ticks.tsv"
reap; ok "23 today (another day's 9 not counted): still arms" "$(field extra):$(has "$LAST" ' · cron ')" "23/24 today:yes"
reap --extra; ok "the 24th fire: capped, no cron" "$RC:$LAST" "1:tick-wanted 0m · capped 24/24 today"

echo "== tick-wanted.sh merged: only a met depends_on of a ready task =="
M="$TMP/m"; mkdir -p "$M/projects/p/tasks"; printf '{}\n' > "$M/instance.config.json"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$M/projects/p/project.md"
task() { printf -- '---\ntype: Task\ntitle: "%s"\nkind: build\nstatus: %s\ndepends_on: [ %s ]\nopen_questions: [ ]\n---\n' "$1" "$2" "$3" > "$M/projects/p/tasks/$1.md"; }
task task-001 done ""; task task-002 ready '"/projects/p/tasks/task-001.md"'
task task-003 done ""; task task-004 ready "task-003, task-005"; task task-005 in-progress ""
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-003.md" >/dev/null; r=$?
ok "a merge that leaves its dependent unmet: exit 1, no marker" "$r:$([ -e "$M/.loopd/.tick-cost/.tick-wanted" ] && echo yes || echo no)" "1:no"
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-001.md" >/dev/null; r=$?
ok "a merge that meets a ready task's depends_on: exit 0, marked merge" "$r:$(awk '{ print $3 }' "$M/.loopd/.tick-cost/.tick-wanted")" "0:merge"
rm -rf "$M/.loopd"; task task-005 done ""
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-005.md" >/dev/null; r=$?
ok "a bare id in the same project matches too" "$r" 0
rm -rf "$M/.loopd"; task task-006 done ""; task task-007 ready '"projects/p/tasks/task-006.md"'
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-006.md" >/dev/null; r=$?
ok "a path with no leading slash matches too" "$r" 0
rm -rf "$M/.loopd"; task task-010-the-slug done ""; task task-011 ready "task-010"
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-010-the-slug.md" >/dev/null; r=$?
ok "a bare id matches its one slugged file (<id>-…)" "$r" 0
rm -rf "$M/.loopd"; task task-012-a done ""; task task-012-b done ""; task task-013 ready "task-012"
bash "$SC/tick-wanted.sh" merged --instance "$M" "$M/projects/p/tasks/task-012-a.md" >/dev/null; r=$?
ok "an ambiguous bare id (two task-012-* files) touches nothing" "$r:$([ -e "$M/.loopd/.tick-cost/.tick-wanted" ] && echo yes || echo no)" "1:no"
ok "step 5 runs it" "$(grep -c 'tick-wanted.sh merged' "$REPO/plugin/tick-steps/step-5-reflect-merges.md" | tr -d ' ')" 1
ok "session-handoff.sh is not a writer (D15)" "$(grep -c 'tick-wanted' "$SC/session-handoff.sh" | tr -d ' ')" 0

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
