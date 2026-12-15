#!/usr/bin/env bash
#
# tick-reap-children.test.sh — a `blocked` tick with a live fork or `Agent` child is working,
# not BLOCKED. The listing (AB_SESSIONS_LISTING) and the job record are rows captured on CLI
# 2.1.325 and redacted (tests/fixtures/tick-reap-children): `claude agents --json` has no
# child field; the job record's `inFlight.tasks` is the signal. Pins the four quadrants, the
# one-read guard, the budget-bounded fallback with no record, and that a post-close reap
# stops no session with a live child, until `closeLingerMinutes` after the close commit's committer
# date. A stub `claude` records every argv.
# Reasoning: awaiting-rows-clear-on-idle-ticks/task-004, shared-bundle-two-clone-defects/task-005.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
FX="$REPO/tests/fixtures/tick-reap-children"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/reapkids.XXXXXX")" || { echo "tick-reap-children.test: mktemp failed" >&2; exit 2; }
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

listing() { # <row fixture> [waitingFor] [state] [status]
  python3 - "$FX/$1.row.json" "${2:-}" "${3:-}" "${4:-}" > "$AB_SESSIONS_LISTING" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
if sys.argv[2]: rows[0]["waitingFor"] = sys.argv[2]
if sys.argv[3]: rows[0]["state"] = sys.argv[3]
if sys.argv[4]: rows[0]["status"] = sys.argv[4]
print(json.dumps(rows))
PY
}
job() { # <state fixture|none> [job state]
  rm -f "$JOB"; [ "$1" = none ] && return
  python3 - "$FX/$1.state.json" "${2:-}" > "$JOB" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
if sys.argv[2]: d["state"] = sys.argv[2]
print(json.dumps(d))
PY
}
n=0
spawned() { # [config json] -> B: a bundle whose lock holds a spawned tick, its entry open
  n=$((n+1)); B="$TMP/b$n"; mkdir -p "$B/.loopd"
  printf '%s\n' "${1:-$CFG}" > "$B/instance.config.json"
  printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$B/.gitignore"
  ID="$(bash "$SC/tick-lock.sh" mint)"
  printf '# Log\n\n* TICK %s by me open: %s · refining\n' "$TS" "$ID" > "$B/.loopd/log.md"
  { git -C "$B" init -q && git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm init; } >/dev/null 2>&1
  listing fork-live
  bash "$SC/tick-lock.sh" acquire --instance "$B" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
    && bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --gap 10m >/dev/null 2>&1 \
    || { echo "tick-reap-children.test: could not spawn the fixture tick" >&2; exit 2; }
  rm -f "$TMP/argv"
}
closed() { printf '* TICK %s by me close: refined 3 drafts\n' "$TS" >> "$B/.loopd/log.md"
           { git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm close; } >/dev/null 2>&1; }
backdate() { sed -i.bak "s/^spawned: .*/spawned: $(( $(date +%s) - $1 ))/" "$B/.loopd/.tick-lock"; }
reap() { rm -f "$TMP/argv"; OUT="$(bash "$SC/tick-reap.sh" --instance "$B" "$@" 2>&1)"; RC=$?; }
locked() { [ -e "$B/.loopd/.tick-lock" ] && echo yes || echo no; }
stops() { grep -c '^stop' "$TMP/argv" 2>/dev/null | tr -d ' ' || true; }
stops0() { s="$(stops)"; echo "${s:-0}"; }

echo "== the captured rows: no child field in the listing, inFlight in the job record =="
ok "listing row keys (CLI 2.1.325)" "$(python3 -c 'import json,sys; print(",".join(sorted(json.load(open(sys.argv[1]))[0])))' "$FX/fork-live.row.json")" \
   "cwd,id,kind,name,pid,sessionId,startedAt,state,status"
ok "the live-fork job record counts the fork" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["inFlight"]["tasks"], d["inFlight"]["kinds"][0], d["cliVersion"])' "$FX/fork-live.state.json")" \
   "1 local_agent 2.1.325"
spawned; listing blocked; job fork-live
ok "children mode: blocked row, live fork" "$(bash "$SC/agent-sessions.sh" children 1234abcd)" "waiting=no children=1 job=working"
job blocked
ok "children mode: blocked row, finished fork (queued is not counted)" "$(bash "$SC/agent-sessions.sh" children 1234abcd)" "waiting=no children=0 job=blocked"
job none
ok "children mode: no job record ⇒ unread" "$(bash "$SC/agent-sessions.sh" children 1234abcd)" "waiting=no children=unread job=-"

echo "== criterion 1: blocked, no waitingFor, a live child ⇒ in progress =="
spawned; listing blocked; job fork-live; reap
ok "exit 1" "$RC" 1
ok "…says in progress" "$(has "$OUT" "tick $ID in progress (session 1234abcd, blocked, 1 in flight)")" yes
ok "…prints no BLOCKED:" "$(has "$OUT" 'BLOCKED:')" no
ok "…runs no claude stop" "$(stops0)" 0
ok "…and keeps the lock" "$(locked)" yes
listing blocked; job fork-live working
reap; ok "one read: the child ended and the job resumed ⇒ held, no BLOCKED" "$RC:$(has "$OUT" 'BLOCKED:'):$(stops0)" "1:no:0"
job blocked working
reap; ok "…a record that disagrees with the listing holds (inside the budget)" "$RC:$(has "$OUT" 'blocked, job working')" "1:yes"
backdate 3600; reap
ok "…and past the budget is BLOCKED" "$RC:$(has "$OUT" 'BLOCKED:')" "4:yes"

echo "== criterion 2: the four quadrants =="
spawned; listing blocked "permission prompt"; job blocked; reap
ok "waitingFor, no child ⇒ exit 4 BLOCKED:" "$RC:$(has "$OUT" "BLOCKED: tick $ID"):$(locked)" "4:yes:yes"
listing blocked "permission prompt"; job fork-live; reap
ok "waitingFor and a live child ⇒ exit 4 BLOCKED: (a prompt is a prompt)" "$RC:$(has "$OUT" "BLOCKED: tick $ID")" "4:yes"
listing blocked; job fork-live; reap
ok "a live child, no waitingFor ⇒ exit 1" "$RC:$(locked)" "1:yes"
listing blocked; job blocked; reap
ok "neither, signal readable ⇒ exit 4 BLOCKED:" "$RC:$(has "$OUT" "BLOCKED: tick $ID"):$(stops0)" "4:yes:0"

echo "== criterion 5: no readable record ⇒ held until the tick's budget =="
spawned; listing blocked; job none; reap
ok "neither, no record, inside 45m ⇒ exit 1, no BLOCKED:" "$RC:$(has "$OUT" 'BLOCKED:'):$(has "$OUT" 'children unread')" "1:no:yes"
backdate 2600; reap
ok "…at 43m ⇒ still exit 1" "$RC" 1
backdate 2760; reap
ok "…past 45m ⇒ exit 4 BLOCKED: as today" "$RC:$(has "$OUT" "BLOCKED: tick $ID"):$(locked)" "4:yes:yes"
spawned '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" }, "maxAgentMinutes": 2 }'
listing blocked; job none; backdate 60; reap
ok "maxAgentMinutes 2, at 1m ⇒ exit 1" "$RC" 1
backdate 180; reap
ok "…at 3m ⇒ exit 4" "$RC" 4
spawned '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" }, "maxAgentMinutes": 2, "roleMinutes": { "project-manager": 10 } }'
listing blocked; job none; backdate 180; reap
ok "roleMinutes project-manager 10 outranks it: at 3m ⇒ exit 1" "$RC" 1
backdate 660; reap
ok "…at 11m ⇒ exit 4" "$RC" 4
spawned; listing blocked; job none; TICK_REAP_POLL=1 TICK_REAP_SLICE=1 reap --wait
ok "--wait inside the budget ⇒ waits (5), no BLOCKED:" "$RC:$(has "$OUT" 'BLOCKED:')" "5:no"
backdate 3600; TICK_REAP_POLL=1 reap --wait
ok "--wait past the budget ⇒ exit 4 BLOCKED:" "$RC:$(has "$OUT" 'BLOCKED:')" "4:yes"

echo "== criterion 3: a committed close never stops a session with a live child =="
spawned; closed; listing blocked; job fork-live; reap
ok "blocked, live child ⇒ exit 1, still finishing" "$RC:$(has "$OUT" "tick $ID closed its entry and is still finishing")" "1:yes"
ok "…no claude stop" "$(stops0)" 0
ok "…lock kept" "$(locked)" yes
listing blocked "" working idle; job fork-live; reap
ok "idle-after-close, live child ⇒ exit 1, no stop, lock kept" "$RC:$(stops0):$(locked)" "1:0:yes"
listing blocked; job blocked; reap
ok "the child finished ⇒ reaped and stopped" "$RC:$(locked):$(grep -c '^stop 1234abcd$' "$TMP/argv" | tr -d ' ')" "0:no:1"
spawned; closed; listing blocked; job none; reap
ok "no readable record ⇒ stopped as today" "$RC:$(stops0)" "0:1"

echo "== the tick's own usage goes to AB_TICK_COST, unknown never 0 =="
TC="$B/.loopd/.tick-cost/ticks.tsv"
ok "a reap with usage UNKNOWN writes unknown" "$(cut -f1-4 "$TC" | tail -1)" "$ID	unknown	unknown	unknown"
ok "…in a directory that ignores itself" "$(cat "$B/.loopd/.tick-cost/.gitignore")" "*"
ok "a spawn with no check line and no breakdown writes - in column 8, never 7 columns" \
  "$(tail -1 "$TC" | awk -F'\t' '{ print NF ":" $8 }')" "9:-"
mkdir -p "$CLAUDE_CONFIG_DIR/plugins/store"
spawned; closed; SID="$(awk '/^session:/ { print $2 }' "$B/.loopd/.tick-lock")"
printf '{"loopd.usage.%s":{"input":100,"cacheWrite":20,"output":3,"cacheRead":9,"ms":4000,"toolErrors":0,"tools":{"Bash":2}}}\n' "$SID" \
  > "$CLAUDE_CONFIG_DIR/plugins/store/loopd_t.json"
listing blocked; job blocked; reap
ok "a measured reap writes its own tokens, tools and ms" "$RC:$(cut -f1-4 "$B/.loopd/.tick-cost/ticks.tsv")" "0:$ID	123	2	4000"
costs() { grep -o 'COST: ' <<<"$OUT" | wc -l | tr -d ' '; }
ok "…and prints exactly one COST:" "$(costs)" 1
ok "…and ends with the running plugin.json version" "$(tail -1 "$B/.loopd/.tick-cost/ticks.tsv" | awk -F'\t' '{ print $NF }')" \
  "version=$(jq -r .version "$REPO/plugin/.claude-plugin/plugin.json")"
spawned; closed; SID="$(awk '/^session:/ { print $2 }' "$B/.loopd/.tick-lock")"
printf '{"loopd.usage.%s":{"input":100,"cacheWrite":20,"output":3,"cacheRead":9,"ms":4000,"toolErrors":0,"tools":{"Bash":2}}}\n' "$SID" \
  > "$CLAUDE_CONFIG_DIR/plugins/store/loopd_t.json"
listing blocked; job blocked; reap --quiet
ok "…and --quiet prints exactly one COST:, inline" "$RC:$(costs):$(grep -c "^reaped: $ID · .* · COST: " <<<"$OUT")" "0:1:1"
rm -f "$CLAUDE_CONFIG_DIR/plugins/store/loopd_t.json"
spawned; closed; listing blocked; job blocked
mkdir -p "$B/.loopd/.tick-cost"; printf 'old\tunknown\tunknown\tunknown\tx\n%.0s' 1 2 3 > "$B/.loopd/.tick-cost/ticks.tsv"
TICK_COST_ROWS=2 reap
ok "the file is bounded to the newest rows" "$(wc -l < "$B/.loopd/.tick-cost/ticks.tsv" | tr -d ' '):$(tail -1 "$B/.loopd/.tick-cost/ticks.tsv" | cut -f1)" "2:$ID"
spawned; closed; listing blocked; job blocked; mkdir -p "$B/.loopd/.tick-cost/ticks.tsv"; reap
ok "a write that fails changes neither exit nor lock" "$RC:$(locked)" "0:no"

echo "== the turn-over stop (no ledger entry) spares a live child too =="
spawned; printf '# Log\n' > "$B/.loopd/log.md"; { git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm rm; } >/dev/null 2>&1
backdate 300; listing blocked "" working idle; job fork-live; reap
ok "working, turn idle, no entry, live child ⇒ held, no stop" "$RC:$(stops0):$(locked)" "1:0:yes"
job blocked; reap
ok "…nothing in flight ⇒ stopped and closed as today" "$RC:$(stops0):$(locked)" "0:1:no"

echo "== the closeLingerMinutes bound (absent 10), clocked from the close commit's committer date =="
closed_ago() { # <seconds> [author seconds] — the close committed that long ago
  local c a; c="$(( $(date +%s) - $1 ))"; a="$(( $(date +%s) - ${2:-$1} ))"
  printf '* TICK %s by me close: refined 3 drafts\n' "$TS" >> "$B/.loopd/log.md"
  { git -C "$B" add -A && GIT_COMMITTER_DATE="@$c +0000" GIT_AUTHOR_DATE="@$a +0000" \
      git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm close; } >/dev/null 2>&1
}
spawned; closed_ago 300; listing fork-live "" working running; job fork-live; reap
ok "5m after the close, turn running ⇒ held" "$RC:$(locked):$(stops0)" "1:yes:0"
ok "…naming the minutes left to the bound" "$(has "$OUT" "tick $ID closed its entry and is still finishing — released in 5m at the 10m bound")" yes
OUT="$(bash "$SC/dispatch-pass.sh" --instance "$B" 2>&1)"; RC=$?
ok "dispatch-pass.sh prints that line and stops at the reap" "$RC:$(has "$OUT" "still finishing — released in 5m at the 10m bound"):$(has "$OUT" 'stage: reap rc=1')" "1:yes:yes"
spawned; closed_ago 300 7200; listing fork-live "" working running; job fork-live; backdate 7200; reap
ok "the clock is the committer date: old author and spawn, fresh commit ⇒ held" "$RC:$(locked)" "1:yes"
spawned; closed_ago 600; listing fork-live "" working running; job fork-live; reap
ok "at 10m, turn running, a live child ⇒ released" "$RC:$(locked)" "0:no"
ok "…the session and its children stopped" "$(grep -c '^stop 1234abcd$' "$TMP/argv" | tr -d ' ')" 1
ok "…the verdict says bound" "$(has "$OUT" "reaped: $ID · bound")" yes
spawned; closed_ago 660; listing blocked; job fork-live; reap --quiet
ok "blocked, a live child, past the bound ⇒ released and stopped" "$RC:$(locked):$(stops0)" "0:no:1"
ok "…--quiet says bound" "$(grep -c "^reaped: $ID · full · bound" <<<"$OUT")" 1
spawned '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" }, "closeLingerMinutes": 2 }'
closed_ago 60; listing fork-live "" working running; job fork-live; reap
ok "closeLingerMinutes 2, 1m after ⇒ held, 1m left" "$RC:$(has "$OUT" 'released in 1m at the 2m bound')" "1:yes"
spawned '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" }, "closeLingerMinutes": 2 }'
closed_ago 130; listing fork-live "" working running; job fork-live; reap
ok "…2m 10s after ⇒ released" "$RC:$(locked)" "0:no"

echo "== a committed close not pushed is released by the same bound, and says unpushed: =="
spawned; O="$TMP/o$n.git"; git init -q --bare -b main "$O"
git -C "$B" branch -qM main; git -C "$B" remote add origin "$O"; git -C "$B" push -q -u origin main >/dev/null 2>&1
closed_ago 300; listing fork-live "" working running; job fork-live; reap
ok "unpushed close, 5m ⇒ held" "$RC:$(locked)" "1:yes"
spawned; O="$TMP/o$n.git"; git init -q --bare -b main "$O"
git -C "$B" branch -qM main; git -C "$B" remote add origin "$O"; git -C "$B" push -q -u origin main >/dev/null 2>&1
closed_ago 600; listing fork-live "" working running; job fork-live; reap --quiet
ok "unpushed close, 10m ⇒ released" "$RC:$(locked)" "0:no"
ok "…pushed by the release, so no unpushed: line" "$(has "$OUT" 'unpushed:'):$(git -C "$B" rev-list --count '@{u}..HEAD')" "no:0"
spawned; O="$TMP/o$n.git"; git init -q --bare -b main "$O"
git -C "$B" branch -qM main; git -C "$B" remote add origin "$O"; git -C "$B" push -q -u origin main >/dev/null 2>&1
git -C "$B" remote set-url --push origin "$TMP/no-such-remote.git"
closed_ago 600; listing fork-live "" working running; job fork-live; reap --quiet
ok "a push that fails: the unpushed: line, with the command to run" "$(has "$OUT" "unpushed: 1 commit(s) ahead of origin/main · push failed, run: git -C $(cd "$B" && pwd -P) push")" yes

echo "== a critique still running at the bound gets its not-run receipt =="
spawned; mkdir -p "$B/projects/p/tasks" "$B/.loopd/.tick-start"; git -C "$B" config user.name t; git -C "$B" config user.email t@example.com
for d in tasks/task-001 tasks/task-002 project; do
  printf -- '---\ntype: Task\ntitle: x\nstatus: draft\n---\n\n# Context\n' > "$B/projects/p/$d.md"
done
printf -- '---\ntype: Task\ntitle: x\nstatus: draft\nadvisor_notes:\n  - "%s · advisor: approach critique — no concerns"\n---\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$B/projects/p/tasks/task-002.md"
printf 'projects/p/tasks/task-001.md\nprojects/p/project.md · saw: task-001 task-002\nprojects/p/tasks/task-002.md\n' > "$B/.loopd/.tick-start/critiques"
{ git -C "$B" add projects && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm docs; } >/dev/null 2>&1
closed_ago 600; listing fork-live "" working running; job fork-live; reap
notes() { bash "$SC/fold-answers.sh" --list "$B/projects/p/$1.md" advisor_notes; }
. "$SC/lib/critique-receipt.sh"; NR="$CRITIQUE_NOT_RUN"
ok "released at the bound" "$RC:$(locked)" "0:no"
ok "task-001 gets an approach receipt the one-retry rule reads as not run" "$(notes tasks/task-001 | grep -cE "$NR")" 1
ok "project.md gets a project not-run receipt with its saw: list" "$(notes project | grep -cE "${NR}stopped at the closeLingerMinutes bound\) · saw: task-001 task-002$")" 1
ok "a critique that already returned this tick gets none" "$(notes tasks/task-002 | grep -cE "$NR")" 0
ok "…the receipts are committed" "$(git -C "$B" status --porcelain -- projects | wc -l | tr -d ' ')" 0
ok "…and the launch record is gone" "$( [ -e "$B/.loopd/.tick-start/critiques" ] && echo yes || echo no)" no

echo "== the exit-4 contract text =="
ok "dispatch SKILL.md: a live child is exit 1, never 4" "$(has "$(cat "$REPO/plugin/skills/dispatch/SKILL.md")" 'or `Agent` child is exit **1**, never 4')" yes
ok "pm-design.md: the live-child row" "$(has "$(cat "$REPO/docs/pm-design.md")" '| open, or none | `blocked`, a live child | hold, exit 1')" yes
ok "tick-reap.sh: the blocked) comment names the job record" "$(has "$(cat "$SC/tick-reap.sh")" 'ONE job read saying blocked with nothing')" yes

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
