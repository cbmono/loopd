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
mkdir -p "$A/daemon" "$Bp/daemon" "$D" "$T" "$B/.loopd" "$TMP/bin" "$TMP/wt/t9"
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
out="$(cd "$TMP/wt/t9" && bash "$SC/session-sweep.sh" "$B" 2>/dev/null)"
ok "session-sweep stops A's finished session under A" "$out|$(cat "$STOPS")" "stopped ${SF%%-*} (1h) finished|$A|${SF%%-*}"
ok "…and, run from a worktree outside the bundle, marks it there (task-057)" "$(ls "$B/.loopd/.sessions/stops/")" "${SF%%-*}"
SDH="$(u 0000c6c6)"; printf '[%s,%s]\n' "$(row "$SN" working "$TMP/wt/t3")" "$(row "$SDH" working "$TMP/wt/t9")" > "$Bp/rows.json"
mkdir -p "$Bp/jobs/${SDH%%-*}"; printf '{"state":"working","inFlight":{"tasks":0}}\n' > "$Bp/jobs/${SDH%%-*}/state.json"
printf -- '---\ntype: Task\ntitle: "dh"\nstatus: done\nsession: %s\n---\n\n# Notes\n' "$SDH" > "$T/task-008-dh.md"
out="$(cd "$TMP/wt/t9" && bash "$SC/session-handoff.sh" "$T/task-008-dh.md" 2>/dev/null)"
ok "session-handoff, run from a worktree outside the bundle, marks its stop there" "$out:$(ls "$B/.loopd/.sessions/stops/" | grep -c "^${SDH%%-*}$")" "stopped ${SDH%%-*} done:1"
rm -f "$T/task-008-dh.md"; printf '[%s]\n' "$(row "$SN" working "$TMP/wt/t3")" > "$Bp/rows.json"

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
ok "…and it counts: above any ## Optional heading (loopd-core task-060)" "$(awk -v p="forget . $SD" '/^## Optional/ { o = 1 } index($0, p) { print (o ? "optional" : "counted"); exit }' "$B/$AB_AWAITING")" counted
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

echo "== resumable: fresh only for an ended session under another usable profile (loopd-core/task-052) =="
SH="$(u 0000b0b0)"; SP="$(u 0000b1b1)"; SQ="$(u 0000b2b2)"; SV="$(u 0000b3b3)"; SC2="$(u 0000b4b4)"; SU="$(u 0000b5b5)"
SO="$(u 0000b6b6)"; SO2="$(u 0000b7b7)"; SM="$(u 0000b8b8)"; SP3="$(u 0000b9b9)"
UP="$TMP/11112222-0000-4000-8000-000000000000/home"; mkdir -p "$UP" "$TMP/wt"
job() { # <profile> <session> <state> [<inFlight tasks>]: CLI 2.1.345-2.1.346's job record, whose stopped shape has no inFlight
  mkdir -p "$1/jobs/${2%%-*}"
  local f=""; [ -z "${4:-}" ] || f="$(printf ',"inFlight":{"tasks":%s,"queued":1}' "$4")"
  printf '{"sessionId":"%s","state":"%s","cliVersion":"2.1.346","children":null%s}\n' "$2" "$3" "$f" > "$1/jobs/${2%%-*}/state.json"
}
SDN="$(u 0000c1c1)"; SJW="$(u 0000c2c2)"; SJB="$(u 0000c3c3)"; SJX="$(u 0000c4c4)"; SUN="$(u 0000c5c5)"; SUR="$(u 0000c6c6)"
SHW="$(u 0000d1d1)"; SHJ="$(u 0000d2d2)"; SHP="$(u 0000d3d3)"; SHI="$(u 0000d4d4)"; SHR="$(u 0000d5d5)"; SHC="$(u 0000d6d6)"
printf '[%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s]\n' "$(row "$SA" working "$TMP/wt")" "$(row "$SP" done "$TMP/wt")" "$(row "$SQ" stopped "$TMP/wt")" \
  "$(row "$SV" done "$TMP/wt")" "$(row "$SC2" done "$TMP/wt")" "$(row "$SU" done "$TMP/wt")" "$(row "$SO" done "$TMP/wt")" "$(row "$SM" blocked "$TMP/wt")" \
  "$(row "$SDN" done "$TMP/wt")" "$(row "$SJW" stopped "$TMP/wt")" "$(row "$SJB" stopped "$TMP/wt")" "$(row "$SJX" stopped "$TMP/wt")" "$(row "$SUN" stopped "$TMP/wt")" "$(row "$SUR" stopped "$TMP/wt")" \
  "$(row "$SHW" stopped "$TMP/wt")" "$(row "$SHJ" stopped "$TMP/wt")" "$(row "$SHP" stopped "$TMP/wt")" "$(row "$SHI" stopped "$TMP/wt")" "$(row "$SHR" stopped "$TMP/wt")" > "$A/rows.json"
printf '[%s,%s,%s,%s,%s]\n' "$(row "$SN" working "$TMP/wt/t3")" "$(row "$SH" done "$TMP/wt")" "$(row "$SO2" done "$TMP/wt")" "$(row "$SUR" stopped "$TMP/wt")" "$(row "$SHC" stopped "$TMP/wt")" > "$Bp/rows.json"
printf '[%s]\n' "$(row "$SP3" done "$TMP/wt")" > "$UP/rows.json"
for s in "$SP" "$SV" "$SO"; do job "$A" "$s" done 0; done; job "$A" "$SQ" stopped; job "$A" "$SM" blocked 0; job "$A" "$SC2" done 2; job "$UP" "$SP3" done 0
for s in "$SHW" "$SHP" "$SHI" "$SHR"; do job "$A" "$s" stopped; done; job "$A" "$SHJ" working 0
job "$A" "$SDN" done; job "$A" "$SJW" working 0; job "$A" "$SJB" blocked 0; mkdir -p "$A/jobs/${SJX%%-*}"; echo '{' > "$A/jobs/${SJX%%-*}/state.json"
printf '{"workers":{"w":{"sessionId":"%s","pid":%d},"w2":{"sessionId":"%s","pid":%d}}}\n' "$SV" "$LIVE" "$SHW" "$LIVE" > "$A/daemon/roster.json"
ftask() { # <file> <session> [<answered open question>]
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: in-progress\nassignee: software-engineer\ntarget_repo: o/r\nbranch: fix/%s\nworktree: %s\nsession: %s\npr: []\nopen_questions: [%s]\n---\n\n# Notes\n\n* DISPATCH 2026-12-13T10:00:00Z · software-engineer · sonnet · usage UNKNOWN\n' \
    "${1%.md}" "${1%.md}" "$TMP/wt" "$2" "${3:-}" > "$T/$1"
}
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "pr list") echo "https://github.com/o/r/pull/7 draft" ;;
  "pr view") echo "OPEN true 0123456789abcdef0123456789abcdef01234567" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
res() { local o rc; o="$(bash "$SESS" resumable "$T/$1" 2>/dev/null)"; rc=$?; echo "$o:$rc"; }
ftask task-010-h.md "$SH"
ftask task-011-p.md "$SP"; rem "$A" "$SP"
ftask task-012-q.md "$SQ"; rem "$A" "$SQ"
ftask task-013-v.md "$SV"; rem "$A" "$SV"
ftask task-014-c.md "$SC2"; rem "$A" "$SC2"
ftask task-015-u.md "$SU"; rem "$A" "$SU"
ftask task-016-g.md "$SG"; rem "$A" "$SG"
printf -- '---\ntype: Task\ntitle: "none"\nstatus: in-progress\n---\n' > "$T/task-018-none.md"
ok "a done session under this profile: resume" "$(res task-010-h.md)" "resume:0"
ok "a working one under this profile: leave" "$(res task-003-n.md)" "leave working:0"
ok "a working one under A: leave, so it renders nothing" "$(res task-001-a.md)" "leave working:0"
ok "no session: leave" "$(res task-018-none.md)" "leave no-session:0"
ok "an unusable profile: unknown, exit 4" "$(res task-002-x.md)" "unknown:4"
ok "done under A, no worker, no child: fresh and the old uuid" "$(res task-011-p.md)" "fresh $SP:0"
ok "stopped by hand under A, no tick mark (task-088): fresh" "$(res task-012-q.md)" "fresh $SQ:0"
printf '* 2026-12-13T11:00:00Z stalled stop %s · pr head still abc\n' "$SQ" >> "$T/task-012-q.md"
ok "…and after the tick's own stop: fresh" "$(res task-012-q.md)" "fresh $SQ:0"
ftask task-010-m.md "$SM"; rem "$A" "$SM"
ok "blocked under A: leave, the hand-off path's" "$(res task-010-m.md)" "leave blocked:0"
(cd "$B" && bash "$SESS" stop "$SM" >/dev/null 2>&1); job "$A" "$SM" stopped
ok "stopped through agent-sessions.sh stop, by its ignored mark: fresh" \
   "$(res task-010-m.md):$(command git -C "$B" check-ignore -q ".loopd/.sessions/stops/${SM%%-*}"; echo $?)" "fresh $SM:0:0"
printf '* 2026-12-13T11:05:00Z round interrupted %s · transport error\n' "$SQ" >> "$T/task-012-q.md"
ok "interrupted-round.sh hands the fresh answer back, counting and launching nothing" \
   "$( (cd "$B" && bash "$SC/interrupted-round.sh" "$T/task-012-q.md" 2>/dev/null; echo "rc=$?") | paste -sd' ' -):$(grep -c '^stall_count:' "$T/task-012-q.md")" "fresh $SQ rc=1:0"
ok "a live worker under A: leave" "$(res task-013-v.md)" "leave worker-live:0"
ok "a child in flight under A: leave" "$(res task-014-c.md)" "leave children-in-flight:0"
ok "no job record to count children from: unknown, exit 2" "$(res task-015-u.md)" "unknown:2"
echo "== a session stopped by hand under another profile is fresh only once its worker and round are gone (task-088, D465) =="
ftask task-030-hw.md "$SHW"; rem "$A" "$SHW"
ok "hand-stopped under A, a roster worker live: leave" "$(res task-030-hw.md)" "leave worker-live:0"
ftask task-031-hj.md "$SHJ"; rem "$A" "$SHJ"
ok "hand-stopped under A, its job record still working: unknown" "$(res task-031-hj.md)" "unknown:2"
ftask task-032-hp.md "$SHP"; rem "$A" "$SHP"
ok "control: hand-stopped under A, nothing pending: fresh" "$(res task-032-hp.md)" "fresh $SHP:0"
printf -- '- 2026-12-13T11:00:00Z fresh round for %s · recorded under profile 0000aaaa, this tick runs under 0000bbbb\n' "$SHP" >> "$T/task-032-hp.md"
cp "$Bp/rows.json" "$TMP/rows.hp"
printf '[%s,%s]\n' "$(row "$SN" working "$TMP/wt/t3")" "$(row "$(u 0000d7d7)" working "$TMP/wt")" > "$Bp/rows.json"
ok "hand-stopped under A, a fresh round pending and a session live in its worktree: leave" "$(res task-032-hp.md)" "leave fresh-round-pending:0"
cp "$TMP/rows.hp" "$Bp/rows.json"
ftask task-033-hc.md "$SHC"; rem "$Bp" "$SHC"
ok "stopped by hand under this profile: resume, unchanged" "$(res task-033-hc.md)" "resume:0"
ftask task-034-hn.md "$SHC"
ok "…and with no record: resume, unchanged" "$(res task-034-hn.md)" "resume:0"
rm -f "$T/task-033-hc.md" "$T/task-034-hn.md"
echo "== a stopped job record carries no inFlight key: resumable reads it as no child (task-057, D260) =="
stopped_task() { ftask "$1" "$2"; rem "$A" "$2"; printf '* 2026-12-13T11:00:00Z stalled stop %s · pr head still abc\n' "$2" >> "$T/$1"; }
ok "children still prints unread for that record" "$(bash "$SESS" --profile "$A" children "$SQ")" "waiting=no children=unread job=-"
ok "…and the tick-stopped session it belongs to is fresh" "$(res task-012-q.md)" "fresh $SQ:0"
ftask task-020-dn.md "$SDN"; rem "$A" "$SDN"
ok "done under A, its record without inFlight: fresh" "$(res task-020-dn.md)" "fresh $SDN:0"
stopped_task task-021-jw.md "$SJW"
ok "listed stopped, its record still working: unknown" "$(res task-021-jw.md)" "unknown:2"
stopped_task task-022-jb.md "$SJB"
ok "listed stopped, its record still blocked: unknown" "$(res task-022-jb.md)" "unknown:2"
stopped_task task-023-jx.md "$SJX"
ok "listed stopped, its record unparsable: unknown" "$(res task-023-jx.md)" "unknown:2"
job "$Bp" "$SN" working 2
ok "children under this profile still counts inFlight.tasks" "$(bash "$SESS" children "$SN")" "waiting=no children=2 job=working"

echo "== an unknown on two ticks in a row files ONE do entry, never a second (task-057) =="
stopped_task task-024-un.md "$SUN"; PU="$T/task-024-un.md"
tk() { (cd "$B" && bash "$SC/park-session.sh" fresh "$PU" 2>/dev/null); }
uqs() { grep -c "do: session unknown $SUN" "$PU"; }
ok "tick 1: counted, nothing filed" "$(tk):$(uqs)" "unknown 1/2:0"
ok "tick 2: the bound files the do entry" "$(tk):$(bash "$SC/fold-answers.sh" --list "$PU" open_questions | grep -c "^Q1: do: session unknown $SUN: .*task-024-un.md.*agent-sessions.sh forget . $SUN from the bundle root")" "unknown Q1:1"
ok "tick 3: left while it is open, still one entry" "$(tk):$(uqs)" "leave session-unknown-open:1"
ok "…with its question block" "$(grep -c '^### Q1$' "$PU"):$(grep -c '^Recommendation: done$' "$PU")" "1:1"
AWAITING_GH_READ=off bash "$SC/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "AWAITING.md renders it as one do row" "$(grep -F "session unknown $SUN" "$B/$AB_AWAITING" | grep -c 'do')" 1
sed -i.bak "s/\(Q1: do: session unknown $SUN: [^\"]*\)\"/\1 --- done\"/" "$PU" && rm -f "$PU.bak"
ok "answered and still unknown: no second entry for that session" "$(tk):$(tk):$(uqs)" "unknown Q1:unknown Q1:1"
ok "an answer other than unknown clears the count" "$(rem "$A" "$SUN"; job "$A" "$SUN" stopped; tk >/dev/null; ls "$B/.loopd/.step4-holds" | grep -c unknown_)" 0
stopped_task task-025-ur.md "$SUR"; PR2="$T/task-025-ur.md"
tick() { printf 'timestamp: x\nepoch: %s\n' "$1" > "$B/$AB_LOCK"; }
tk2() { (cd "$B" && STEP4_HOLD_NOW="$1" bash "$SC/park-session.sh" fresh "$PR2" 2>/dev/null); }
held() { ls "$B/$AB_STEP4_HOLDS" 2>/dev/null | grep -c "unknown_.*${SUR%%-*}"; }
tick 1000
ok "one tick counts an unknown once, however often it asks" "$(tk2 1001):$(tk2 1002):$(tk2 1003)" "unknown 1/2:unknown 1/2:unknown 1/2"
tick 2000
ok "…the next tick counts the second and files the entry" "$(tk2 2001):$(grep -c "do: session unknown $SUR" "$PR2")" "unknown Q1:1"
rm -f "$B/$AB_LOCK"; sed -i.bak "s/\(Q1: do: session unknown $SUR: [^\"]*\)\"/\1 --- done\"/" "$PR2" && rm -f "$PR2.bak"
ok "a resume answer clears the count, on step 4's path without park-session" "$(held):$(rem "$Bp" "$SUR"; res task-025-ur.md):$(held)" "1:resume:0:0"
ok "not listed under A: leave gone" "$(res task-016-g.md)" "leave gone:0"
ok "no new frontmatter reader: session: is read through the one keyed reader" \
   "$(grep -c 'index($0, ENVIRON\["K"\]) == 1' "$SESS"):$(grep -c 'index($0, "session:") == 1' "$SESS")" "1:1"

echo "== the fresh round: one note, one round, its brief's PR from branch: =="
PS="$SC/park-session.sh"; P11="$T/task-011-p.md"
fr() { local o rc; o="$(cd "$B" && bash "$PS" fresh "$@" 2>/dev/null)"; rc=$?; echo "$(head -n 1 <<<"$o"):$rc"; }
marks() { grep -cE "fresh round $1 [0-9a-f]{8}-" "$2"; }
ok "under this profile nothing is written: resume, exit 1" "$(fr "$T/task-010-h.md"):$(grep -c 'fresh round' "$T/task-010-h.md")" "resume:1:0"
ok "a working session under A: leave, no note, no entry" "$(fr "$T/task-001-a.md"):$(grep -c 'fresh round\|dispatch refused' "$T/task-001-a.md")" "leave working:1:0"
ok "an unusable profile: unknown, exit 2, nothing written" "$(fr "$T/task-002-x.md"):$(grep -c 'fresh round\|dispatch refused' "$T/task-002-x.md")" ":2:0"
out="$(cd "$B" && bash "$PS" fresh "$P11" 2>&1)"; rc=$?
ok "fresh: one round of assignee:, in the recorded worktree" "$(sed -n 1,2p <<<"$out" | tr '\n' '|'):$rc" "round software-engineer|worktree: $TMP/wt|:0"
ok "the brief names the prior session" "$(grep -c "^brief: .* ran as session $SP under another Claude profile" <<<"$out")" 1
ok "…and, pr: empty, the open PR from branch:, with no new branch or gh pr create" \
   "$(grep -cF 'Pull request: https://github.com/o/r/pull/7 (draft). Push to branch fix/task-011-p: never a new branch, never gh pr create.' <<<"$out")" 1
ok "the note is written before the spawn, profiles by short id" \
   "$(grep -cE "^- [0-9TZ:-]+ fresh round for $SP · recorded under profile [0-9a-f]{8}, this tick runs under [0-9a-f]{8}\$" "$P11")" 1
ok "…and names no profile path" "$(grep -cF "$TMP/profile" "$P11")" 0
ok "counted as the one fallback" "$(bash "$SC/stall-counter.sh" status "$P11" | cut -d' ' -f1,3-)" "stall_count=1 last_blocker=profile mismatch round"
SL="$(u 0000c0c0)"; cp "$Bp/rows.json" "$TMP/rows.keep"
live_in_wt() { printf '[%s,%s]\n' "$(row "$SN" working "$TMP/wt/t3")" "$(row "$SL" working "$TMP/wt")" > "$Bp/rows.json"; }
live_in_wt
ok "no newer session: and a session listed in its worktree: a second spawn is refused" "$(fr "$P11"):$(marks for "$P11")" "leave fresh-round-pending:1:1"
echo '{' > "$Bp/rows.json"
ok "the listing unreadable: unknown, never fresh" "$(res task-011-p.md)" "unknown:2"
cp "$TMP/rows.keep" "$Bp/rows.json"
ok "no session listed in its worktree: the spawn never ran, so the note is released" "$(res task-011-p.md)" "fresh $SP:0"

echo "== a session stopped by hand under another profile gets one fresh round, never a resume (task-088) =="
PHI="$T/task-035-hi.md"; ftask task-035-hi.md "$SHI"; rem "$A" "$SHI"
PHR="$T/task-036-hr.md"; ftask task-036-hr.md "$SHR"; rem "$A" "$SHR"
sed -i.bak 's/^status: .*/status: in-review/; s|^pr: .*|pr: ["https://github.com/o/r/pull/8"]|' "$PHR" && rm -f "$PHR.bak"
hnote() { grep -E "^- [0-9TZ:-]+ fresh round for ${1%%-*}" "$2"; }
for d in "$PHI|$SHI|in-progress, pr: empty|Pull request: https://github.com/o/r/pull/7 (draft). Push to branch fix/task-035-hi:" "$PHR|$SHR|in-review|Pull request: https://github.com/o/r/pull/8 "; do
  IFS='|' read -r f s what want <<<"$d"
  o="$(cd "$B" && bash "$PS" fresh "$f" 2>/dev/null)"
  ok "$what: one round of assignee:" "$(head -n 1 <<<"$o"):$(grep -c 'fresh round for' "$f")" "round software-engineer:1"
  ok "…its brief names the PR state" "$(grep -c "^brief: .*$want" <<<"$o")" 1
  ok "…its note names the old session by short id and why it was not resumed" \
     "$(hnote "$s" "$f" | grep -cE "recorded under profile [0-9a-f]{8}, this tick runs under [0-9a-f]{8}\$")" 1
  ok "…and no profile path" "$(grep -cF "$TMP/profile" "$f")" 0
  ok "…and files no owner hand-off" "$(bash "$SC/fold-answers.sh" --list "$f" open_questions | grep -c .)" 0
done
ok "a second fresh round is not spawned: the one-round cap (D465)" \
   "$(fr "$PHI"):$(grep -c 'fresh round for' "$PHI"):$(grep -c "fresh round not spawned for $SHI" "$PHI")" "escalated:0:1:1"
ftask task-037-hw.md "$SHW"; rem "$A" "$SHW"
ok "a hand-stopped session with a live worker: leave, no note, no entry" \
   "$(fr "$T/task-037-hw.md"):$(grep -c 'fresh round' "$T/task-037-hw.md"):$(bash "$SC/fold-answers.sh" --list "$T/task-037-hw.md" open_questions | grep -c .)" "leave worker-live:1:0:0"
rm -f "$T"/task-03[0-7]-*.md

echo "== a spawn the host refuses: step 3's entry, the status kept, no retry until answered =="
S3="$REPO/plugin/tick-steps/step-3-dispatch.md"
cell() { printf '%s' "$1" | awk -F' [|] ' -v n="$2" '{ gsub(/^[[:space:]]*[|] | [|][[:space:]]*$/, ""); print $n }' | sed 's/^`//; s/`$//'; }
tpl="$(sed -n 's/^[[:space:]]*\(Q<n>: dispatch refused: .*\)$/\1/p' "$S3")"; trust="$(grep -F '| `Workspace not trusted` |' "$S3")"
want="${tpl//<n>/1}"; want="${want//<which>/$(cell "$trust" 2)}"; want="${want//<remedy>/$(cell "$trust" 3)}"
printf '%s\n' "${want#Q1: }" > "$TMP/refusal.txt"; printf 'Error: Workspace not trusted.\n' > "$TMP/raw.txt"
entries() { bash "$SC/fold-answers.sh" --list "$1" open_questions | grep -F 'dispatch refused:'; }
answer() { sed -i.bak "s/\($1: dispatch refused: [^\"]*Cleared by the next spawn that succeeds\.\)/\1 --- done/" "$2" && rm -f "$2.bak"; }   # <Q<n>> <file>
ok "--refused takes step 3's entry, never the raw refusal" "$(fr "$P11" --refused "$TMP/raw.txt"):$(grep -c 'dispatch refused' "$P11")" ":2:0"
ok "--refused files one entry" "$(fr "$P11" --refused "$TMP/refusal.txt")" "refused Q1:0"
ok "…which is step 3's workspace-trust entry, word for word" "$(entries "$P11")" "$want"
ok "…with its question block, above # Notes" \
   "$(grep -c '^### Q1$' "$P11"):$(grep -c '^Recommendation: done$' "$P11"):$(awk '/^## Question details$/ { q = NR } /^# Notes$/ { n = NR } END { print (q && q < n) ? "above" : "below" }' "$P11")" "1:1:above"
ok "the pending note is rewritten as refused, in place" "$(marks for "$P11"):$(grep -cE "^- [0-9TZ:-]+ fresh round refused $SP · Q1\$" "$P11")" "0:1"
ok "the status is unchanged and the round is given back" \
   "$(grep -c '^status: in-progress$' "$P11"):$(bash "$SC/stall-counter.sh" status "$P11" | cut -d' ' -f1)" "1:stall_count=0"
ok "a second tick: no retry, no repeat note" "$(fr "$P11"):$(marks for "$P11"):$(marks refused "$P11")" \
   "leave dispatch-refused-open Q1 on task-011-p.md:1:0:1"
ok "--refused again writes nothing twice" "$(fr "$P11" --refused "$TMP/refusal.txt"):$(entries "$P11" | grep -c .)" "refused Q1:0:1"
ok "no other task's fresh round is tried while it is open" "$(fr "$T/task-012-q.md")" "leave dispatch-refused-open Q1 on task-011-p.md:1"
AWAITING_GH_READ=off bash "$SC/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "the entry is the one row, through the unmodified renderer" "$(grep -c 'dispatch refused: workspace trust' "$B/$AB_AWAITING")" 1
answer Q1 "$P11"
ok "answered: the fresh round is dispatched again, as the one fallback" \
   "$(fr "$P11"):$(marks for "$P11"):$(bash "$SC/stall-counter.sh" status "$P11" | cut -d' ' -f1)" "round software-engineer:0:1:stall_count=1"
ok "refused a second time: a second entry, the note rewritten again" "$(fr "$P11" --refused "$TMP/refusal.txt"):$(marks for "$P11"):$(marks refused "$P11")" "refused Q2:0:0:2"
answer Q2 "$P11"
ok "…and answered, the round is dispatched once more: no note is left reading pending" \
   "$(fr "$P11"):$(grep -oE 'fresh round (for|refused)' "$P11" | tail -n 1):$(awk '/^# Notes$/ { n = NR } /fresh round (for|refused) [0-9a-f]/ && !n { bad++ } END { print bad + 0 }' "$P11")" \
   "round software-engineer:0:fresh round for:0"

echo "== a second fresh round is the owner's: stall-counter.sh escalates, no spawn =="
sed -i.bak "s/^session: .*/session: $SP3/" "$P11" && rm -f "$P11.bak"; rem "$UP" "$SP3"
ok "control: the new session under a third profile is fresh" "$(res task-011-p.md)" "fresh $SP3:0"
ok "the second round is not spawned" "$(fr "$P11"):$(grep -c "fresh round for $SP3" "$P11")" "escalated:0:0"
ok "…it is stall-counter.sh's escalation: blocked, with its stalled note" \
   "$(grep -c '^status: blocked$' "$P11"):$(grep -cF 'Stalled 2/2 rounds on the same blocker** — profile mismatch round' "$P11")" "1:1"
e="$(grep -F 'fresh round not spawned' "$P11")"
ok "one note names both profiles by short id, and the fix" \
   "$(grep -cE "^- [0-9TZ:-]+ fresh round not spawned for $SP3 · recorded under profile 11112222, this tick runs under [0-9a-f]{8}: .*agent-sessions\.sh forget \. $SP3 " <<<"$e")" 1
ok "…and no profile path" "$(grep -cF "$TMP" <<<"$e")" 0
ok "no dispatch refused: entry carries the cap" "$(entries "$P11" | grep -c 'profile mismatch')" 0
ok "the next tick writes nothing more" "$(fr "$P11"):$(grep -c 'fresh round not spawned' "$P11")" "leave fresh-round-capped:1:1"
ok "another task's fresh round is not held by it" "$(fr "$T/task-012-q.md")" "round software-engineer:0"
printf '{ "worktreeRoot": "%s/wt", "maxStallRounds": 1 }\n' "$TMP" > "$B/instance.config.json"
ok "maxStallRounds 1: the cap is reached at once, so nothing is spawned" \
   "$(fr "$T/task-010-m.md"):$(marks for "$T/task-010-m.md"):$(grep -c '^status: blocked$' "$T/task-010-m.md")" "escalated:0:0:1"
printf '{ "worktreeRoot": "%s/wt" }\n' "$TMP" > "$B/instance.config.json"

echo "== an answered hand-off whose session is under another profile owes a fresh round, not a resume =="
HQ="Q1: do: finish the agent's hand-off %s — its jobs are in AWAITING.md; answer done, or with what its next round should know --- done"
owed() { # <file> <session> -> the round: line of a new hand-off fixture
  ftask "$1" "$2" "\"$(printf "$HQ" "${2%%-*}-deadbeef")\""
  printf '* 2026-12-13T11:00:00Z needs handed off %s · hand-off %s-deadbeef · Q1 · session stopped by the tick · heads none\n' "$2" "${2%%-*}" >> "$T/$1"
  owes "$1" 2
}
owes() { (cd "$B" && bash "$SC/session-handoff.sh" --owed "$T/$1" 2>/dev/null | sed -n "${2:-1}p"); }   # <file> [<line>]
ok "control: under this profile the round is a resume" "$(owed task-019-o2.md "$SO2"):$(owes task-019-o2.md 5)" "round: resume:"
rem "$A" "$SO"; P17="$T/task-017-o.md"
ok "under A: --owed prints a dispatch of assignee:, and names the fresh round" "$(owed task-017-o.md "$SO"):$(owes task-017-o.md 5)" "round: dispatch software-engineer:fresh: $SO"
out="$(cd "$B" && bash "$PS" fresh "$P17" 2>&1)"
ok "that round is park-session.sh fresh's: the note first, the prior session and the branch in its brief" \
   "$(sed -n 1p <<<"$out"):$(marks for "$P17"):$(grep -c "^brief: .* ran as session $SO .*Push to branch fix/task-017-o: never a new branch, never gh pr create\.\$" <<<"$out")" "round software-engineer:1:1"
live_in_wt
ok "its round listed in the worktree, no note yet: not owed a second time" "$(owes task-017-o.md)" "not-owed session-fresh-round-pending"
cp "$TMP/rows.keep" "$Bp/rows.json"
ok "a refused spawn at the hand-off site files the entry" "$(fr "$P17" --refused "$TMP/refusal.txt")" "refused Q2:0"
ok "…and the hand-off is not owed while it is open" "$(owes task-017-o.md)" "not-owed dispatch-refused-open"
answer Q2 "$P17"
ok "…and owed again once it is answered" "$(owes task-017-o.md 2)" "round: dispatch software-engineer"
sed -i.bak 's/^status: .*/status: blocked/' "$P17" && rm -f "$P17.bak"
printf -- '- 2026-12-13T12:00:00Z fresh round not spawned for %s · recorded under profile 0000aaaa, this tick runs under 0000bbbb\n' "$SO" >> "$P17"
ok "capped: not owed until the owner unblocks it" "$(owes task-017-o.md)" "not-owed fresh-round-capped"
CJ="Q2: do: finish the agent's hand-off ${SDN%%-*}-deadbeef — its jobs are in AWAITING.md; answer done, or with what its next round should know --- Q1: eu-central-1"
ftask task-025-cj.md "$SDN" "\"$CJ\""
printf '* 2026-12-13T11:00:00Z needs handed off %s · hand-off %s-deadbeef · Q2 · all closed Q1 · session stopped by the tick · heads none\n' "$SDN" "${SDN%%-*}" >> "$T/task-025-cj.md"
ok "a job the tick closed from an answered Q1 (task-068): a fresh round, with that answer" \
   "$(owes task-025-cj.md 2):$(owes task-025-cj.md 3):$(owes task-025-cj.md 5)" "round: dispatch software-engineer:answer: Q1: eu-central-1:fresh: $SDN"

echo "== a QA session that ended under another profile is read there, never held as unknown =="
QH=0123456789abcdef0123456789abcdef01234567; QD="$B/.loopd/.qa-dispatch"
qstate() { printf '%s %s %s\n' "$QH" "$1" "$(( $(date +%s) - 60 ))" > "$QD/sessions"; bash "$SC/qa-dispatch.sh" state --repo o/r --pr 7 --head "$QH" --instance "$B" 2>/dev/null; }
bash "$SC/qa-dispatch.sh" mint --repo o/r --pr 7 --head "$QH" --instance "$B" >/dev/null
mkdir -p "$(dirname "$B/$AB_SESSIONS_SAVED")"; cp "$Bp/rows.json" "$B/$AB_SESSIONS_SAVED"
ok "ended under A: gone" "$(qstate "$SP")" gone
ok "working under A: live" "$(qstate "$SA")" live
ok "under an unusable profile: unknown" "$(qstate "$SX")" unknown
ok "control: ended under this profile: gone" "$(qstate "$SH")" gone

ok "step 4's foreign-profile rule names resumable" "$(grep -cF 'agent-sessions.sh resumable <task-doc>' "$S4")" 1
ok "…the fresh round" "$(grep -cF 'park-session.sh fresh <task-doc>' "$S4")" 1
ok "…the refused-spawn entry" "$(grep -cF -- '--refused' "$S4")" 1
ok "…and sends the hand-off's fresh round the same way" "$(grep -cF 'A `fresh:` line: the fresh round below' "$S4")" 1
ok "…sends every other answer to park-session.sh fresh" "$(grep -cF 'only `resume` goes on; else `park-session.sh fresh <task-doc>`' "$S4")" 1
ok "…and reports what it prints" "$(grep -cF 'Else a 🔴 item naming it.' "$S4")" 1
rm -f "$T"/task-01[0-9]-*.md "$TMP/bin/gh"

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
out="$(cd "$TMP/wt/t9" && bash "$SC/tick-reap.sh" --instance "$R" 2>&1)"; rc=$?
ok "tick-reap at the bound releases the lock read from B" "$rc:$([ -e "$R/.loopd/.tick-lock" ] && echo held || echo released)" "0:released"
ok "…and stops the tick under A in the same run" "$(cat "$STOPS")" "$A|${SA%%-*}"
ok "…and, run from a worktree outside the bundle, marks it there (task-057)" "$(ls "$R/.loopd/.sessions/stops/")" "${SA%%-*}"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
