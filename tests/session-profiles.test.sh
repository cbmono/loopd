#!/usr/bin/env bash
#
# session-profiles.test.sh — a session is read and stopped under the profile (CLAUDE_CONFIG_DIR)
# this clone recorded for it in the ignored .loopd/.sessions/profiles/ (`agent-sessions.sh
# remember`); a gone or untrusted profile is `unknown`, never parks, and carries the owner's
# `forget` row; no record keeps the current profile (loopd-core/task-032, D106, D107).
# Two temporary config dirs; the `claude` PATH stub lists `$CLAUDE_CONFIG_DIR/rows.json` and logs
# every stop with the CLAUDE_CONFIG_DIR it ran under. Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"; SESS="$SC/agent-sessions.sh"
command -v python3 >/dev/null 2>&1 || { echo "session-profiles.test: python3 required" >&2; exit 2; }
. "$SC/bundle-paths.sh" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sess-prof.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

A="$TMP/profile A"; Bp="$TMP/profile-b"; GONE="$TMP/not-on-this-machine"; D="$TMP/profile-d"
B="$TMP/bundle"; T="$B/projects/p/tasks"
mkdir -p "$A/daemon" "$Bp/daemon" "$D" "$T" "$B/.loopd" "$TMP/bin"
printf '{ "worktreeRoot": "%s/wt" }\n' "$TMP" > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\n---\n' > "$B/projects/p/project.md"
command git -C "$B" init -q
u() { printf '%s-0000-4000-8000-%012d' "$1" 0; }
SA="$(u 0000aaaa)"; SN="$(u 0000bbbb)"; SX="$(u 0000cccc)"; SF="$(u 0000dddd)"; SD="$(u 0000eeee)"
SG="$(u 0000a1a1)"; SW="$(u 0000a2a2)"; SK="$(u 0000a3a3)"; SK2="0000a3a3-0000-4000-8000-000000000001"
LIVE=$$

cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:?}/rows.json"
case "${1:-}" in
  agents) cat "$f" 2>/dev/null || echo '[]' ;;
  --bg) echo "backgrounded · ${SPAWN_SHORT:?}" ;;
  stop) printf '%s|%s\n' "$CLAUDE_CONFIG_DIR" "$2" >> "$STOPS"
        python3 -c 'import json,sys; p,w=sys.argv[1:]; rows=json.load(open(p))
for r in rows:
    if r["sessionId"].split("-")[0]==w: r["state"]="stopped"; r.pop("pid",None)
json.dump(rows,open(p,"w"))' "$f" "$2" ;;
  logs) printf 'logs %s|%s\n' "$CLAUDE_CONFIG_DIR" "$2" >> "$STOPS" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export PATH="$TMP/bin:$PATH" STOPS="$TMP/stops" CLAUDE_CONFIG_DIR="$Bp"
unset AB_SESSIONS_LISTING
: > "$STOPS"

row() { printf '{"id":"%s","sessionId":"%s","kind":"background","state":"%s","status":"busy","pid":%d,"cwd":"%s","startedAt":%d}' \
  "${1%%-*}" "$1" "$2" "$LIVE" "$3" "$(( ($(date +%s) - 3600) * 1000 ))"; }
printf '[%s,%s]\n' "$(row "$SA" working "$TMP/wt/t1")" "$(row "$SF" done "$B")" > "$A/rows.json"
printf '[%s]\n' "$(row "$SN" working "$TMP/wt/t3")" > "$Bp/rows.json"
printf '[%s]\n' "$(row "$SD" working "$TMP/wt/t4")" > "$D/rows.json"
task() { # <file> <session>
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: in-progress\nsession: %s\n---\n\n# Notes\n' "${1%.md}" "$2" > "$T/$1"
}
rem() { CLAUDE_CONFIG_DIR="$1" bash "$SESS" remember "$B" "$2"; }   # <profile> <session>: spawned there
task task-001-a.md "$SA"; rem "$A" "$SA"
task task-002-x.md "$SX"; rem "$GONE" "$SX"
task task-003-n.md "$SN"

echo "== the profile is this clone's ignored state, keyed by session id, never the tracked docs =="
ok "remember writes it under .loopd/.sessions/profiles/<id>" "$(cat "$B/.loopd/.sessions/profiles/$SA")" "$A"
command git -C "$B" check-ignore -q ".loopd/.sessions/profiles/$SA"
ok "…which git ignores" "$?" 0
ok "the task document names no profile" "$(grep -cF "$TMP/profile" "$T/task-001-a.md")" 0
ok "profile-of reads it back by short id too" "$(bash "$SESS" profile-of "$B" "${SA%%-*}")" "$A"

echo "== a session spawned under A, read from B, is live through its recorded profile =="
ok "control: the current profile alone reads it gone" "$(bash "$SESS" state "$SA")" gone
ok "state --profile-of the task reads it working" "$(bash "$SESS" --profile-of "$T/task-001-a.md" state "$SA")" working
ok "full --profile-of resolves the short id" "$(bash "$SESS" --profile-of "$T/task-001-a.md" full "${SA%%-*}")" "$SA"
ok "states --instance reads each id under its own profile" \
   "$(bash "$SESS" states --instance "$B" "$SA" "$SX" "$SN" | sort | tr '\n' ';')" "$SA working busy;$SN working busy;$SX unknown;"
ok "in-flight counts A's live session, the unknown one and B's" "$(bash "$SESS" in-flight "$B" 2>/dev/null)" 3
ok "profiles lists A, not the current or the unreadable one" "$(bash "$SESS" profiles "$B")" "$A"

echo "== its stop runs with A's CLAUDE_CONFIG_DIR =="
bash "$SESS" --profile-of "$T/task-001-a.md" stop "$SA" >/dev/null 2>&1
ok "stop --profile-of runs claude stop under A" "$(cat "$STOPS")" "$A|${SA%%-*}"
printf '[%s,%s]\n' "$(row "$SA" working "$TMP/wt/t1")" "$(row "$SF" done "$B")" > "$A/rows.json"; : > "$STOPS"
out="$(bash "$SC/session-sweep.sh" "$B" 2>/dev/null)"
ok "session-sweep stops A's finished session under A" "$out|$(cat "$STOPS")" "stopped ${SF%%-*} (1h) finished|$A|${SF%%-*}"

echo "== a session recorded under an unreadable profile is unknown, never gone =="
out="$(bash "$SESS" --profile-of "$T/task-002-x.md" state "$SX" 2>/dev/null)"; rc=$?
ok "state prints unknown, exit 4" "$out:$rc" "unknown:4"
bash "$SESS" --profile-of "$T/task-002-x.md" full "${SX%%-*}" >/dev/null 2>&1
ok "full exits 4, not the 2 step 4 parks on" "$?" 4
out="$(bash "$SC/park-session.sh" park "$T/task-002-x.md" 2 "$SX" 2>&1)"; rc=$?
ok "park-session parks nothing" "$rc:$(grep -c '^status: blocked' "$T/task-002-x.md")" "2:0"
out="$(bash "$SC/check-dispatch.sh" "$T/task-002-x.md" 2>&1)"
ok "check-dispatch says do not unblock or re-dispatch" "$(grep -c 'do not unblock or re-dispatch' <<<"$out")" 1
G="$TMP/repo/cfg"; mkdir -p "$G"; command git -C "$TMP/repo" init -q; task task-005-g.md "$SG"; rem "$G" "$SG"
ok "a profile inside a git work tree is not trusted: unknown" "$(bash "$SESS" --profile-of "$T/task-005-g.md" state "$SG" 2>/dev/null)" unknown
W="$TMP/shared"; mkdir -p "$W/cfg"; chmod 777 "$W"; task task-006-w.md "$SW"; rem "$W/cfg" "$SW"
ok "a profile under a parent others can write is not trusted" "$(bash "$SESS" --profile-of "$T/task-006-w.md" state "$SW" 2>/dev/null)" unknown
rm -f "$T/task-005-g.md" "$T/task-006-w.md"

echo "== a deleted profile directory: unknown, its AWAITING row, and the owner's forget =="
task task-004-d.md "$SD"; rem "$D" "$SD"
ok "before the delete it reads working under D" "$(bash "$SESS" --profile-of "$T/task-004-d.md" state "$SD")" working
rm -rf "$D"
ok "after it: unknown, exit 4" "$(bash "$SESS" --profile-of "$T/task-004-d.md" state "$SD" 2>/dev/null):$?" "unknown:4"
ok "…and in-flight still counts it" "$(bash "$SESS" in-flight "$B" 2>/dev/null)" 4
printf '# Awaiting you\n' > "$B/$AB_AWAITING"; printf '# SCHEMA\n' > "$B/$AB_SCHEMA"
awaiting() { bash "$SC/build-awaiting.sh" --instance "$B" >/dev/null 2>&1; grep -cF "agent-sessions.sh forget . $SD" "$B/$AB_AWAITING"; }
ok "AWAITING.md carries a do row with the forget command" "$(awaiting)" 1
ok "…and that row recommends no unblock" "$(grep -F "forget . $SD" "$B/$AB_AWAITING" | grep -c unblock)" 0
ok "forget, from the bundle root, drops the record" "$(cd "$B" && bash "$SESS" forget . "$SD")" "forgot $SD"
ok "…so it reads under the current profile again: gone" "$(bash "$SESS" --profile-of "$T/task-004-d.md" state "$SD")" gone
ok "…and the row is gone" "$(awaiting)" 0
ok "forget with nothing recorded exits 1" "$(bash "$SESS" forget "$B" "$SD" 2>/dev/null; echo $?)" 1

echo "== a task with no recorded profile keeps today's behaviour =="
ok "state reads the current profile" "$(bash "$SESS" --profile-of "$T/task-003-n.md" state "$SN")" working
ok "a session not listed there is gone" "$(bash "$SESS" state "$SX")" gone
: > "$STOPS"; bash "$SESS" --profile-of "$T/task-003-n.md" stop "$SN" >/dev/null 2>&1
ok "its stop runs under the current profile" "$(cat "$STOPS")" "$Bp|${SN%%-*}"
ok "profile prints the resolved current profile" "$(bash "$SESS" profile)" "$Bp"

echo "== step 4, run from the bundle root, needs no flag: the record decides =="
printf '[%s,%s,%s]\n' "$(row "$SA" working "$TMP/wt/t1")" "$(row "$SF" done "$B")" "$(row "$SK" working "$TMP/wt/t1")" > "$A/rows.json"; : > "$STOPS"
ok "control: outside a bundle it reads gone" "$(cd "$TMP" && bash "$SESS" state "$SA")" gone
ok "state <id> from the bundle root reads working under A" "$(cd "$B" && bash "$SESS" state "$SA")" working
ok "…and from a task directory" "$(cd "$T" && bash "$SESS" state "$SA")" working
(cd "$B" && bash "$SESS" stop "$SA" >/dev/null 2>&1 && bash "$SESS" logs "$SA" >/dev/null 2>&1)
ok "stop and logs <id> run under A" "$(tr '\n' ';' < "$STOPS")" "$A|${SA%%-*};logs $A|${SA%%-*};"
out="$(cd "$B" && bash "$SESS" state "$SX" 2>/dev/null)"; rc=$?
ok "an unreadable record: unknown, exit 4" "$out:$rc" "unknown:4"
S4="$REPO/plugin/tick-steps/step-4-advance.md"
ok "step 4 runs no claude stop or logs of its own" "$(grep -cE '`claude (stop|logs) <the' "$S4")" 0
ok "step 4 never resumes under another profile" "$(grep -cF 'Never resume a session recorded under another profile' "$S4")" 1

echo "== a forked resume's copy is remembered, so it reads under the profile it ran under =="
task task-007-k.md "$SK"
ok "control: a copy nobody remembered reads gone from B" "$(cd "$B" && bash "$SESS" state "$SK")" gone
(cd "$B" && CLAUDE_CONFIG_DIR="$A" bash "$SESS" remember . "$SK")
ok "remembered after a resume under A, it reads working from B" "$(cd "$B" && bash "$SESS" state "$SK")" working
ok "step 4 remembers the copy" "$(grep -cF 'agent-sessions.sh remember <bundle root> <that UUID>' "$S4")" 1
rem "$A" "$SK2"
ok "forget by a shared short id refuses" "$(bash "$SESS" forget "$B" "${SK%%-*}" 2>/dev/null; echo $?)" 1
ok "forget by full id drops that record alone" "$(bash "$SESS" forget "$B" "$SK"):$(bash "$SESS" profile-of "$B" "$SK2")" "forgot $SK:$A"
rm -f "$T/task-007-k.md"

echo "== the tick: spawned under A, read from B, stopped under A at the bound =="
R="$TMP/reap"; mkdir -p "$R/.loopd"
printf '{ "roleTiers": { "project-manager": "deep" }, "models": { "deep": "opus" } }\n' > "$R/instance.config.json"
printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$R/.gitignore"
ID="$(bash "$SC/tick-lock.sh" mint)"; TS=2026-12-11T17:00:00Z
printf '# Log\n\n* TICK %s by me open: %s · refining\n' "$TS" "$ID" > "$R/.loopd/log.md"
git() { command git -C "$R" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
git init -q && git add -A && git commit -qm init
printf '[%s]\n' "$(row "$SA" working "$R")" > "$A/rows.json"
bash "$SC/tick-lock.sh" acquire --instance "$R" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
  && SPAWN_SHORT="${SA%%-*}" CLAUDE_CONFIG_DIR="$A" bash "$SC/tick-spawn.sh" --instance "$R" --tick "$ID" --gap 10m >/dev/null 2>&1 \
  || { echo "session-profiles.test: could not spawn the fixture tick" >&2; exit 2; }
ok "tick-spawn records the tick's profile in the store" "$(bash "$SESS" profile-of "$R" "$SA")" "$A"
ok "…and the lock names no profile" "$(grep -cF "$TMP/profile" "$R/.loopd/.tick-lock")" 0
ok "the lock's session reads working from B" "$(bash "$SESS" --profile-of "$R/.loopd/.tick-lock" state "$SA")" working
printf '* TICK %s by me close: refined 3 drafts\n' "$TS" >> "$R/.loopd/log.md"
c="$(( $(date +%s) - 660 ))"; GIT_COMMITTER_DATE="@$c +0000" GIT_AUTHOR_DATE="@$c +0000" git add -A
GIT_COMMITTER_DATE="@$c +0000" GIT_AUTHOR_DATE="@$c +0000" git commit -qm close
: > "$STOPS"
out="$(bash "$SC/tick-reap.sh" --instance "$R" 2>&1)"; rc=$?
ok "tick-reap at the bound releases the lock read from B" "$rc:$([ -e "$R/.loopd/.tick-lock" ] && echo held || echo released)" "0:released"
ok "…and stops the tick under A in the same run" "$(cat "$STOPS")" "$A|${SA%%-*}"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
