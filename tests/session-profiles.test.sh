#!/usr/bin/env bash
#
# session-profiles.test.sh — a session is read and stopped under the profile (CLAUDE_CONFIG_DIR)
# its task or the tick lock records as `session_profile:`, an unreadable profile is `unknown`
# and never parks, and no recorded profile keeps the current one (loopd-core/task-032).
# Two temporary config dirs; the `claude` PATH stub lists `$CLAUDE_CONFIG_DIR/rows.json` and logs
# every stop with the CLAUDE_CONFIG_DIR it ran under. Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"; SESS="$SC/agent-sessions.sh"
command -v python3 >/dev/null 2>&1 || { echo "session-profiles.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sess-prof.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

A="$TMP/profile A"; Bp="$TMP/profile-b"; GONE="$TMP/not-on-this-machine"
B="$TMP/bundle"; T="$B/projects/p/tasks"
mkdir -p "$A/daemon" "$Bp/daemon" "$T" "$B/.loopd" "$TMP/bin"
printf '{ "worktreeRoot": "%s/wt" }\n' "$TMP" > "$B/instance.config.json"
u() { printf '%s-0000-4000-8000-%012d' "$1" 0; }
SA="$(u 0000aaaa)"; SN="$(u 0000bbbb)"; SX="$(u 0000cccc)"; SF="$(u 0000dddd)"
LIVE=$$

cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:?}/rows.json"
case "${1:-}" in
  agents) cat "$f" 2>/dev/null || echo '[]' ;;
  stop) printf '%s|%s\n' "$CLAUDE_CONFIG_DIR" "$2" >> "$STOPS"
        python3 -c 'import json,sys; p,w=sys.argv[1:]; rows=json.load(open(p))
for r in rows:
    if r["sessionId"].split("-")[0]==w: r["state"]="stopped"; r.pop("pid",None)
json.dump(rows,open(p,"w"))' "$f" "$2" ;;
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
task() { # <file> <session> [profile]
  { printf -- '---\ntype: Task\nstatus: in-progress\nsession: %s\n' "$2"
    [ -z "${3:-}" ] || printf 'session_profile: %s\n' "$3"
    printf -- '---\n\n# Notes\n'; } > "$T/$1"
}
task task-001-a.md "$SA" "$A"
task task-002-x.md "$SX" "$GONE"
task task-003-n.md "$SN"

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

G="$TMP/repo/cfg"; mkdir -p "$G"; command git -C "$TMP/repo" init -q; cp "$A/rows.json" "$G/rows.json"
task task-005-g.md "$SA" "$G"
ok "a profile inside a git work tree is not trusted: unknown" "$(bash "$SESS" --profile-of "$T/task-005-g.md" state "$SA" 2>/dev/null):$?" "unknown:4"
ok "two tasks naming one id under two profiles read unknown" "$(bash "$SESS" states --instance "$B" "$SA")" "$SA unknown"
rm -f "$T/task-005-g.md"
W="$TMP/shared"; mkdir -p "$W/cfg"; chmod 777 "$W"; cp "$A/rows.json" "$W/cfg/rows.json"
task task-006-w.md "$SA" "$W/cfg"
ok "a profile under a parent others can write is not trusted" "$(bash "$SESS" --profile-of "$T/task-006-w.md" state "$SA" 2>/dev/null)" unknown
rm -f "$T/task-006-w.md"

echo "== a task with no recorded profile keeps today's behaviour =="
ok "state reads the current profile" "$(bash "$SESS" --profile-of "$T/task-003-n.md" state "$SN")" working
ok "a session not listed there is gone" "$(bash "$SESS" --profile-of "$T/task-003-n.md" state "$SX")" gone
: > "$STOPS"; bash "$SESS" --profile-of "$T/task-003-n.md" stop "$SN" >/dev/null 2>&1
ok "its stop runs under the current profile" "$(cat "$STOPS")" "$Bp|${SN%%-*}"

echo "== the tick lock: spawn records the profile, the bound stops under it =="
grep -q 'session_profile: %s' "$SC/tick-spawn.sh" && grep -q 'agent-sessions.sh" profile)' "$SC/tick-spawn.sh"
ok "tick-spawn.sh writes session_profile: from agent-sessions.sh profile" "$?" 0
ok "profile prints the resolved current profile" "$(bash "$SESS" profile)" "$Bp"
R="$TMP/reap"; mkdir -p "$R/.loopd"; printf '{}\n' > "$R/instance.config.json"
printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n' > "$R/.gitignore"
ID="$(bash "$SC/tick-lock.sh" mint)"; TS=2026-12-11T17:00:00Z
printf '# Log\n\n* TICK %s by me open: %s · refining\n' "$TS" "$ID" > "$R/.loopd/log.md"
git() { command git -C "$R" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
git init -q && git add -A && git commit -qm init
bash "$SC/tick-lock.sh" acquire --instance "$R" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
  || { echo "session-profiles.test: could not take the fixture lock" >&2; exit 2; }
printf 'session: %s\nsession_profile: %s\nspawned: %s\n' "$SA" "$A" "$(( $(date +%s) - 900 ))" >> "$R/.loopd/.tick-lock"
ok "the lock's profile is read like a task's" "$(bash "$SESS" --profile-of "$R/.loopd/.tick-lock" state "$SA")" working
printf '* TICK %s by me close: refined 3 drafts\n' "$TS" >> "$R/.loopd/log.md"
c="$(( $(date +%s) - 660 ))"; GIT_COMMITTER_DATE="@$c +0000" GIT_AUTHOR_DATE="@$c +0000" git add -A
GIT_COMMITTER_DATE="@$c +0000" GIT_AUTHOR_DATE="@$c +0000" git commit -qm close
printf '[%s]\n' "$(row "$SA" working "$R")" > "$A/rows.json"; : > "$STOPS"
out="$(bash "$SC/tick-reap.sh" --instance "$R" 2>&1)"; rc=$?
ok "tick-reap at the bound releases the lock read from B" "$rc:$([ -e "$R/.loopd/.tick-lock" ] && echo held || echo released)" "0:released"
ok "…and stops the tick under A in the same run" "$(cat "$STOPS")" "$A|${SA%%-*}"

V="$TMP/vb"; mkdir -p "$V/projects/p/tasks"; printf '{}\n' > "$V/instance.config.json"
printf -- '---\ntype: Project\ntitle: p\nstatus: active\n---\n' > "$V/projects/p/project.md"
printf -- '---\ntype: Task\ntitle: t\ndescription: d\nstatus: in-progress\nkind: build\ntimestamp: 2026-12-11T00:00:00Z\nsession: %s\nsession_profile: %s\n---\n# Context\n' \
  "$SA" "$A" > "$V/projects/p/tasks/task-001-t.md"
( cd "$V" && bash "$SC/validate-bundle.sh" projects/p/tasks/task-001-t.md >/dev/null 2>&1 )
ok "validate-bundle.sh accepts session_profile:" "$?" 0

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
