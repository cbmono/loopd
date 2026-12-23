#!/usr/bin/env bash
#
# blocked-session-stop.test.sh — `agent-sessions.sh stop-ids` class `blocked` and its
# `session-sweep.sh` branch: an open task's session blocked with no round recorded is stopped
# past maxBlockedMinutes, pid or none, under any recorded profile, noted `blocked stop <uuid> ·
# unrecorded`, counted by those notes and escalated at maxStallRounds; the next tick's rules
# (tick-stops-stuck-role-sessions/task-001, D4-D12). `claude` and `gh` are PATH stubs: `stop`
# logs `<profile>|<short>`, marks the row stopped, drops its pid and stops its job record; `rm`
# is logged. Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"; SESS="$S/agent-sessions.sh"; SWEEP="$S/session-sweep.sh"
STEP4="$REPO/plugin/tick-steps/step-4-advance.md"; STEP5="$REPO/plugin/tick-steps/step-5-reflect-merges.md"
for f in "$SESS" "$SWEEP" "$STEP4" "$STEP5" "$S/park-session.sh" "$S/project-paused.sh"; do
  [ -f "$f" ] || { echo "blocked-session-stop.test: $f not found" >&2; exit 2; }; done
command -v python3 >/dev/null 2>&1 || { echo "blocked-session-stop.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blocked-stop.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-68s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-68s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

CUR="$TMP/cur"; OTH="$TMP/oth"; B="$TMP/bundle"; WT="$TMP/wt"; T="$B/projects/p/tasks"
mkdir -p "$CUR" "$OTH" "$T" "$B/.loopd" "$WT" "$TMP/bin"
printf '# SCHEMA\n' > "$B/.loopd/SCHEMA.md"
config() { printf '{ "worktreeRoot": "%s"%s }\n' "$WT" "${1:-}" > "$B/instance.config.json"; }
config
printf -- '---\ntype: Project\ntitle: "P"\nkind: build\nstatus: active\n---\n' > "$B/projects/p/project.md"
command git -C "$B" init -q
u() { printf '%s-0000-4000-8000-000000000000' "$1"; }

cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:?}/rows.json"
case "${1:-}" in
  agents) cat "$f" 2>/dev/null || echo '[]' ;;
  stop) printf '%s|%s\n' "${CLAUDE_CONFIG_DIR##*/}" "$2" >> "$STOPS"
        python3 -c 'import json,os,sys; p,w,j=sys.argv[1:]; rows=json.load(open(p))
for r in rows:
    if r["sessionId"].split("-")[0]==w:
        r["state"]="stopped"; r.pop("pid",None)
        q=os.path.join(j,w,"state.json")
        if os.path.exists(q):
            d=json.load(open(q)); d["state"]="stopped"; d.get("inFlight",{}).update(tasks=0); json.dump(d,open(q,"w"))
json.dump(rows,open(p,"w"))' "$f" "$2" "$CLAUDE_CONFIG_DIR/jobs" ;;
  rm) printf '%s\n' "$*" >> "$RMS" ;;
  *) exit 1 ;;
esac
STUB
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in "pr view"|"auth status") exit 0 ;; "pr list") echo '[]' ;; *) exit 1 ;; esac
STUB
chmod +x "$TMP/bin/claude" "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" STOPS="$TMP/stops" RMS="$TMP/rms" CLAUDE_CONFIG_DIR="$CUR" CLAUDE_CODE_SESSION_ID="$(u 5e1f0001)"
unset AB_SESSIONS_LISTING

# <profile> <spec>: `<short> <state> <pid y|n> <waitingFor|-> <assistant m ago|-> <job none|plain|needs|reply>`
rows() {
  python3 - "$1" "$2" "$$" <<'PY'
import json, os, sys, time
from datetime import datetime, timezone
cfg, spec, live = sys.argv[1], sys.argv[2], int(sys.argv[3])
iso = lambda m: datetime.fromtimestamp(time.time() - m * 60, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
rows = []
os.makedirs(os.path.join(cfg, "projects", "x"), exist_ok=True)
for line in spec.strip().split("\n"):
    short, state, pid, wait, ago, job = line.split()
    sid = short + "-0000-4000-8000-000000000000"
    r = {"id": short, "sessionId": sid, "kind": "background", "state": state, "startedAt": int((time.time() - 7200) * 1000)}
    if state == "idle": r.update(state="working", status="idle")
    if pid == "y": r["pid"] = live
    if wait != "-": r["waitingFor"] = wait.replace("_", " ")
    rows.append(r)
    t = os.path.join(cfg, "projects", "x", sid + ".jsonl")
    if ago != "-":
        with open(t, "w") as fh:
            fh.write(json.dumps({"type": "user", "timestamp": iso(float(ago) + 1), "message": {"content": "go"}}) + "\n")
            fh.write(json.dumps({"type": "assistant", "timestamp": iso(float(ago)),
                                 "message": {"content": [{"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": "x"}}]}}) + "\n")
    elif os.path.exists(t):
        os.remove(t)
    d = os.path.join(cfg, "jobs", short)
    os.makedirs(d, exist_ok=True)
    body = {"plain": {"state": "blocked", "inFlight": {"tasks": 0}},
            "needs": {"state": "blocked", "inFlight": {"tasks": 0}, "needs": ["the owner's login"]},
            "reply": {"state": "blocked", "inFlight": {"tasks": 0}, "suggestedReply": "done"}}.get(job)
    if body is None:
        if os.path.exists(os.path.join(d, "state.json")): os.remove(os.path.join(d, "state.json"))
    else:
        json.dump(body, open(os.path.join(d, "state.json"), "w"))
json.dump(rows, open(os.path.join(cfg, "rows.json"), "w"))
PY
}
# <file> <status> <short> [<kind>] [<pr url>] [<open question>]
task() {
  mkdir -p "$WT/${1%.md}"
  printf -- '---\ntype: Task\ntitle: "%s"\nkind: %s\nstatus: %s\nassignee: software-engineer\nworktree: %s\nsession: %s\npr: [%s]\nopen_questions: [%s]\n---\n\n# Notes\n' \
    "${1%.md}" "${4:-build}" "$2" "$WT/${1%.md}" "$(u "$3")" "${5:+\"$5\"}" "${6:+\"$6\"}" > "$T/$1"
}
rem() { CLAUDE_CONFIG_DIR="$1" bash "$SESS" remember "$B" "$(u "$2")"; }
sweep() { : > "$STOPS"; (cd "$B" && bash "$SWEEP" "$B" 2>/dev/null); }
stops() { sort "$STOPS" | tr '\n' ' ' | sed 's/ $//'; }
inflight() { (cd "$B" && bash "$SESS" in-flight "$B" 2>/dev/null); }
notes() { grep -c "^\* [0-9TZ:-]* blocked stop $(u "$2") · unrecorded$" "$T/$1"; }
: > "$RMS"

URL=https://github.com/example-org/example-repo/pull/5
task task-001-r.md ready b10c0001
task task-002-u.md in-progress b10c0002
task task-003-l.md in-progress b10c0003
task task-004-p.md in-progress b10c0004
task task-005-c.md in-review b10c0005 build "$URL"
task task-006-q.md in-progress b10c0006 build "" "Q1: do: finish the agent's hand-off b10c0006-0a0b0c0d · x"
task task-007-w.md in-progress b10c0007
task task-008-n.md in-progress b10c0008
task task-009-r.md ready b10c0009 research
task task-00a-t.md in-progress b10c000a
task task-00b-i.md in-progress b10c000b
for s in 0001 0002 0003 0004 0005 0006 0007 0008 0009 000a 000b; do rem "$OTH" "b10c$s"; done
rows "$OTH" "b10c0001 blocked n - 90 plain
b10c0002 blocked n - 30 plain
b10c0003 blocked n login 90 plain
b10c0004 blocked n permission_prompt 90 plain
b10c0005 blocked n - 90 reply
b10c0006 blocked n - 90 plain
b10c0007 working n - 90 plain
b10c0008 blocked n - 90 needs
b10c0009 blocked n - 90 plain
b10c000a blocked n - - plain
b10c000b idle n - 200 plain"
rows "$CUR" "5e1f0001 working y - 1 none"

echo "== SELECT: a pid-less blocked row in an all-pid-less listing under another profile (D4) =="
sel="$(bash "$SESS" --profile "$OTH" stop-ids "$B" 2>/dev/null)"; rc=$?
ok "stop-ids exits 3 where no row carries a pid: every other class unknown" "$rc" 3
ok "…printing only the open tasks' unrecorded rows past 60m, as blocked; the idle row is not" \
   "$(awk '{print $2 ":" $4}' <<<"$sel" | sort | tr '\n' ' ' | sed 's/ $//')" "b10c0001:blocked b10c0005:blocked b10c0009:blocked"
ok "dead-ids still refuses that listing (exit 2)" "$(bash "$SESS" --profile "$OTH" dead-ids "$B" >/dev/null 2>&1; echo $?)" 2

echo "== STOP: claude stop, never rm, then the note; in-flight drops by 1 (AC2, AC3) =="
before="$(inflight)"
rep="$(: > "$STOPS"; cd "$B" && bash "$SWEEP" "$B" 2>"$TMP/err")"; rc=$?
ok "the sweep exits 0: the current profile's listing carries pids" "$rc" 0
ok "…and says the other profile's other classes are unknown" "$(grep -c "only \`blocked\` swept, every other class unknown under $OTH" "$TMP/err")" 1
ok "one 'stopped <short> (<age>) blocked' line, for the cited shape" "$(grep -cE '^stopped b10c0001 \([0-9]+[dhms]\) blocked$' <<<"$rep")" 1
ok "claude stop ran once, under the recorded profile" "$(stops)" "oth|b10c0001"
ok "claude rm never ran" "$(wc -l < "$RMS" | tr -d ' ')" 0
ok "one '# Notes' line 'blocked stop <uuid> · unrecorded'" "$(notes task-001-r.md b10c0001)" 1
ok "…and the task keeps its status" "$(sed -n 's/^status: //p' "$T/task-001-r.md")" ready
ok "in-flight drops by 1" "${before}→$(inflight)" "${before}→$((before - 1))"
ok "a second sweep stops nothing" "$(sweep >/dev/null; stops)" ""
pat="$(sed -nE "s/.*grep -qE '([^']+)' <<<\"\\\$swept\".*the sweep edited a task.*/\\1/p" "$S/tick-idle.sh")"
ok "tick-idle.sh's 'the sweep edited a task' pattern takes that line (a full tick commits the note)" \
   "$([ -n "$pat" ] && grep -cE "$pat" <<<"$rep")" 1

echo "== GUARD: each left exactly as today (AC6) =="
for g in "0002|blocked under maxBlockedMinutes" "0003|a login waitingFor prompt" \
         "0004|another profile's permission prompt past maxPromptMinutes" \
         "0005|recorded answers recorded (check-dispatch 0)" "0006|an unanswered Q<n>: do: hand-off" \
         "0007|a working session" "0008|a job record with needs" "0009|check-dispatch exit 2 (research)" \
         "000a|an unreadable transcript"; do
  id="${g%%|*}"; ok "no stop, no note: ${g#*|}" "$(grep -c "b10c$id" "$STOPS"):$(cat "$T"/task-"${id#0}"-*.md | grep -c 'blocked stop')" "0:0"
done
ok "recorded names 0005 recorded, so the sweep's gate is what holds it" \
   "$(bash "$SESS" --profile "$OTH" recorded "$(u b10c0005)" "$T/task-005-c.md" 2>/dev/null)" "recorded $(u b10c0005)"

echo "== the current profile: a live pid is no bar either =="
task task-010-i.md in-progress b10c00a1
rows "$CUR" "5e1f0001 working y - 1 none
b10c00a1 blocked y - 90 plain"
rep="$(sweep)"
ok "stopped under the current profile" "$(grep -cE '^stopped b10c00a1 .* blocked$' <<<"$rep"):$(stops)" "1:cur|b10c00a1"

echo "== the current profile, no pid on any row: blocked still stopped, the sweep exits 2 =="
task task-012-n.md in-progress b10c00d1
rows "$CUR" "5e1f0001 working n - 1 none
b10c00a1 stopped n - 90 plain
b10c00d1 blocked n - 90 plain"
rep="$(sweep)"; rc=$?
ok "stopped … blocked, claude stop only, exit 2 (the rest unknown)" "$(grep -cE '^stopped b10c00d1 .* blocked$' <<<"$rep"):$(stops):$(wc -l < "$RMS" | tr -d ' '):$rc" "1:cur|b10c00d1:0:2"

echo "== NEXT TICK: one rule per status (AC4, D5) =="
ok "in-progress: resumable answers resume" "$( (cd "$B" && bash "$SESS" resumable "$T/task-010-i.md" 2>/dev/null) )" resume
fr="$( (cd "$B" && bash "$S/park-session.sh" fresh "$T/task-001-r.md" 2>/dev/null) )"
ok "ready, another profile: park-session.sh fresh dispatches a round" "$(head -n1 <<<"$fr")" "round software-engineer"
para="$(awk '/A STALLED STOP is resumed/,/^$/' "$STEP4" | tr '\n' ' ' | tr -s ' ')"
ok "step 4 resumes a blocked stop on in-progress with its fixed message" \
   "$(grep -c 'The tick stopped this session: it sat blocked with no round recorded. Finish the round and update the task.`;' <<<"$para")" 1
ok "…runs park-session.sh fresh on ready" "$(grep -c 'on `ready`, `park-session.sh fresh` first (`round`: dispatch it' <<<"$para")" 1
ok "…and skips a paused project" "$(grep -c '`blocked stop <uuid> · unrecorded`, if `project-paused.sh` exits 0' <<<"$para")" 1
printf -- '---\ntype: Project\ntitle: "P"\nkind: build\nstatus: paused\n---\n' > "$B/projects/p/project.md"
ok "project-paused.sh refuses the paused project's task" "$( (cd "$B" && bash "$S/project-paused.sh" "projects/p/tasks/task-010-i.md" >/dev/null 2>&1); echo $?)" 1
printf -- '---\ntype: Project\ntitle: "P"\nkind: build\nstatus: active\n---\n' > "$B/projects/p/project.md"

echo "== CHURN: counted by blocked stop notes, alternation included (AC5, D10) =="
bash "$S/stall-counter.sh" record "$T/task-001-r.md" --blocker 'resume stalled' >/dev/null 2>&1
rows "$OTH" "b10c0001 blocked n - 90 plain"
rep="$(sweep)"
ok "the second blocked stop escalates" "$(grep -cE '^escalated b10c0001 .* blocked$' <<<"$rep"):$(stops)" "1:oth|b10c0001"
ok "…two notes, status blocked, one escalation line" \
   "$(notes task-001-r.md b10c0001):$(sed -n 's/^status: //p' "$T/task-001-r.md"):$(grep -c '^- \*\*Stalled 2/2 rounds' "$T/task-001-r.md")" "2:blocked:1"
rows "$OTH" "b10c0001 blocked n - 90 plain"
ok "the sweep stops nothing more on it" "$(sweep >/dev/null; stops):$(notes task-001-r.md b10c0001)" ":2"

echo "== OFF and OWNER =="
task task-011-o.md in-progress b10c00b1
rows "$CUR" "5e1f0001 working y - 1 none
b10c00b1 blocked n - 90 plain"
config ', "maxBlockedMinutes": 0'
ok "maxBlockedMinutes 0: off" "$(sweep >/dev/null; stops)" ""
config ', "defaultOwner": "example-user-008"'; printf '{ "ownerGithubUser": "example-user-007" }\n' > "$B/instance.config.local.json"
ok "another owner's task: no stop, no note (D12)" "$(sweep >/dev/null; stops):$(notes task-011-o.md b10c00b1)" ":0"
rm -f "$B/instance.config.local.json"; config
ok "control: the same row, this owner's, key absent: stopped" "$(sweep >/dev/null; stops):$(notes task-011-o.md b10c00b1)" "cur|b10c00b1:1"

echo "== DOCS =="
ok "step 5 names the blocked class beside the others" \
   "$(for c in dead finished stalled idle busy prompt blocked; do grep -q "\*\*$c\*\*" "$STEP5" && printf '%s ' "$c"; done | sed 's/ $//')" \
   "dead finished stalled idle busy prompt blocked"
ok "maxBlockedMinutes is per-machine" "$(grep -c '"maxBlockedMinutes"' "$S/normalise-config.sh"):$(grep -c '^| `maxBlockedMinutes` | \*\*60\*\*' "$REPO/docs/reference.md")" "1:1"

printf '\n  %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
