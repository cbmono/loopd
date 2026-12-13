#!/usr/bin/env bash
#
# prompt-stall.test.sh — `agent-sessions.sh prompt-stall` and `prompt-stall.sh`: a session
# blocked on a permission prompt past maxPromptMinutes is stopped and resumed once, a second
# stall parks the task as one `do` entry, and the blocked command reaches only the ignored
# .loopd/.prompts/ file. Offline: `claude` is a stub. Reasoning: step-4-advance.md.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SESS="$REPO/plugin/scripts/agent-sessions.sh"
PS="$REPO/plugin/scripts/prompt-stall.sh"
QD="$REPO/plugin/scripts/qa-dispatch.sh"
for f in "$SESS" "$PS" "$QD"; do [ -f "$f" ] || { echo "prompt-stall.test: $f not found" >&2; exit 2; }; done
command -v python3 >/dev/null 2>&1 || { echo "prompt-stall.test: python3 required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
yn() { "$@" >/dev/null 2>&1 && echo yes || echo no; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/prompt-stall.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  agents) cat "$STUB_DIR/agents.json" ;;
  stop) echo "stop $2" >> "$STUB_DIR/calls"
        [ -n "${STUB_NOSTOP:-}" ] && exit 1
        python3 -c 'import json, sys
p, i = sys.argv[1], sys.argv[2]
rows = json.load(open(p))
for r in rows:
    if r.get("id") == i: r["state"] = "stopped"; r.pop("waitingFor", None)
json.dump(rows, open(p, "w"))' "$STUB_DIR/agents.json" "$2" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/profile"
mkdir -p "$CLAUDE_CONFIG_DIR"

B="$TMP/bundle"; T="$B/projects/demo/tasks/task-001.md"; PD="$TMP/projects"
U1=a1a1a1a1-0000-4000-8000-000000000001
U2=b2b2b2b2-0000-4000-8000-000000000002
SECRET='F=/etc/hosts; sed -n 1p "$F" # PROMPTSTALLMARK'
mkdir -p "$B/projects/demo/tasks" "$PD/p"
git -C "$B" init -q

config() { printf '{"org": "acme"%s}\n' "${1:-}" > "$B/instance.config.json"; }
task() { # <status>
  printf -- '---\ntype: Task\ntitle: "demo"\nstatus: %s\nassignee: software-engineer\nsession: %s\nopen_questions: []\n---\n\n# Context\n\nx\n\n# Notes\n\n* 2026-12-13T09:00:00Z * DISPATCH a1a1a1a1 · software-engineer · sonnet\n' "$1" "$U1" > "$T"
}
iso() { python3 -c 'import sys, datetime; print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=float(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%S.000Z"))' "$1"; }
ms() { python3 -c 'import sys, time; print(int((time.time() - float(sys.argv[1]) * 60) * 1000))' "$1"; }
agents() { # <state> <waitingFor|-> [<uuid>]
  local u="${3:-$U1}" w=""; [ "$2" = - ] || w=",\"waitingFor\":\"$2\""
  printf '[{"id":"%s","sessionId":"%s","kind":"background","cwd":"%s","state":"%s","startedAt":%s%s}]\n' \
    "${u%%-*}" "$u" "$TMP/wt" "$1" "$(ms 30)" "$w" > "$TMP/agents.json"
}
use() { # <minutes ago> <id> <name> <command>
  python3 -c 'import json, sys
ts, i, n, c = sys.argv[1:5]
print(json.dumps({"type": "assistant", "timestamp": ts, "message": {"content": [{"type": "tool_use", "id": i, "name": n, "input": {"command": c}}]}}))' "$(iso "$1")" "$2" "$3" "$4"
}
result() { printf '{"type":"user","timestamp":"%s","message":{"content":[{"type":"tool_result","tool_use_id":"%s"}]}}\n' "$(iso 1)" "$1"; }
transcript() { # <uuid> — stdin is the jsonl
  cat > "$PD/p/$1.jsonl"
}
run() { OUT="$(bash "$PS" "$@" --projects-dir "$PD" 2>"$TMP/err")"; RC=$?; }
calls() { [ -f "$TMP/calls" ] && wc -l < "$TMP/calls" | tr -d ' ' || echo 0; }
rec() { cat "$B/.loopd/.prompts/"*.txt 2>/dev/null; }

echo "== the verb: only a measured prompt, only its one pending call, only past the limit =="
config; task in-progress
agents blocked "permission prompt"
{ use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "20m pending ⇒ exit 0, uuid, minutes, tool" "$?:$V" "0:prompt-stall $U1 20 Bash"
V="$(bash "$SESS" prompt-stall "$U1" --limit 25 --projects-dir "$PD")"; ok "under the limit ⇒ exit 1" "$?:${V% *}" "1:not-prompt under-limit"
V="$(bash "$SESS" prompt-stall "$U1" --limit 0 --projects-dir "$PD")"; ok "--limit 0 ⇒ off" "$?:$V" "1:not-prompt off"
agents blocked login
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "a login prompt ⇒ exit 1, today's rule" "$?:$V" "1:not-prompt waiting-for-other"
agents blocked "Permission Prompt"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "an unmeasured spelling fails closed" "$?:$V" "1:not-prompt waiting-for-other"
agents working "permission prompt"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "not blocked ⇒ exit 1" "$?:$V" "1:not-prompt working"
agents blocked "permission prompt"
{ use 20 t1 Bash a; use 20 t2 Bash b; } | transcript "$U1"
bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD" >/dev/null 2>&1; ok "two pending calls ⇒ exit 2" "$?" 2
{ use 20 t1 Bash a; result t1; } | transcript "$U1"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "none pending ⇒ exit 1" "$?:$V" "1:not-prompt no-pending"
use 50 t1 Bash a | transcript "$U1"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "a call older than startedAt is copied history" "$?:$V" "1:not-prompt no-pending"
rm "$PD/p/$U1.jsonl"
bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD" >/dev/null 2>&1; ok "no transcript ⇒ exit 2" "$?" 2
use 20 t1 Agent a | transcript "$U1"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "an Agent call, no subagent pending ⇒ exit 1" "$?:$V" "1:not-prompt subagent"
mkdir -p "$PD/p/$U1/subagents"; use 18 s1 Bash "ls /tmp" > "$PD/p/$U1/subagents/agent-x.jsonl"
V="$(bash "$SESS" prompt-stall "$U1" --limit 15 --projects-dir "$PD")"; ok "…its subagent's pending call is the one read" "$?:$V" "0:prompt-stall $U1 18 Bash"
rm -rf "$PD/p/$U1"

echo "== prompt-stall.sh: stop, record, resume once =="
{ use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
agents blocked "permission prompt"; : > "$TMP/calls"; cp "$T" "$TMP/before.md"
run --role "$T" --dry-run; ok "DRY RUN ⇒ would-stop, exit 1" "$RC:${OUT%% *}" "1:would-stop"
ok "…no stop, no write" "$(calls):$(yn cmp -s "$T" "$TMP/before.md")" "0:yes"
STUB_NOSTOP=1 run --role "$T"; ok "a stop that did not land ⇒ exit 3" "$RC:$OUT" "3:stop-failed a1a1a1a1"
ok "…writes nothing" "$(yn cmp -s "$T" "$TMP/before.md"):$(yn test -e "$B/.loopd/.prompts")" "yes:no"
agents blocked "permission prompt" 5
agents blocked "permission prompt"
use 5 t1 Bash "$SECRET" | transcript "$U1"; : > "$TMP/calls"
run --role "$T"; ok "5 minutes ⇒ left alone" "$RC:${OUT% *}:$(calls)" "1:not-prompt under-limit:0"
{ use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
run --role "$T"; L1="$(head -n 1 <<<"$OUT")"; ok "20 minutes ⇒ stopped, redispatch" "$RC:${L1% *}" "0:redispatch $U1 Bash"
ok "…with the resume's message naming the tool, and its tag" \
  "$(grep -c '^message: The tick stopped this session: a Bash call waited past maxPromptMinutes on a permission prompt (prompt stall ' <<<"$OUT"):$(grep -c "^tag: for prompt stall ${L1##* }$" <<<"$OUT")" "1:1"
ok "…one claude stop" "$(calls)" 1
ok "…a note naming the tool, count 1" "$(grep -c "prompt stall stop $U1 · Bash waited 20m on a permission prompt · record .* · count 1 · redispatch" "$T")" 1
ok "…stall_count 1, status kept" "$(grep -c '^stall_count: 1' "$T"):$(grep -c '^status: in-progress' "$T")" "1:1"
ok "…the command is only in the ignored record" "$(grep -c PROMPTSTALLMARK "$T"):$(rec | grep -c PROMPTSTALLMARK)" "0:1"
ok "…which git ignores" "$(yn git -C "$B" check-ignore -q "$B/.loopd/.prompts/x.txt")" yes
ok "…a compound call gets no rule" "$(rec | grep -c '^rule: no rule matches: rewrite as one command per call$')" 1
run --role "$T"; ok "run again ⇒ the stopped session is not acted on" "$RC:$OUT:$(calls)" "1:not-prompt stopped:1"

echo "== a second stall in the round parks one do entry =="
agents blocked "permission prompt"; rm -f "$B/.loopd/.prompts/"*.txt
{ use 25 t0 Read x; result t0; use 20 t3 Bash "ls /tmp"; } | transcript "$U1"
run --role "$T"; ok "second stall ⇒ parked Q1" "$RC:${OUT% *}" "0:parked Q1 $U1 Bash"
ID="${OUT##* }"
ok "…one do entry naming the record" "$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$T" open_questions | grep -c "^Q1: do: prompt stall $ID — a Bash call .* .loopd/.prompts/$ID.txt")" 1
ok "…its ### Q1 block" "$(grep -c '^### Q1$' "$T")" 1
ok "…status kept, never escalated" "$(grep -c '^status: in-progress' "$T"):$(grep -c '^stall_count: 2' "$T")" "1:1"
ok "…a simple command gets its exact rule and settings file" \
  "$(rec | grep -c "^rule: Bash(ls /tmp) — exact match; add it to permissions.allow in $TMP/wt/.claude/settings.local.json$")" 1
printf '# SCHEMA\n' > "$B/.loopd/SCHEMA.md"; : > "$B/.loopd/AWAITING.md"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$B/projects/demo/project.md"
bash "$REPO/plugin/scripts/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "…AWAITING.md shows it as one do row, no command text" \
  "$(grep -c "👉.*do.*prompt stall $ID" "$B/.loopd/AWAITING.md"):$(grep -c PROMPTSTALLMARK "$B/.loopd/AWAITING.md")" "1:0"
agents blocked "permission prompt"
run --role "$T"; ok "an open do entry ⇒ skip" "$RC:$OUT" "1:skip hand-off-open"

echo "== the answered do row owes one round =="
agents stopped -
run --owed "$T"; ok "unanswered ⇒ not owed" "$RC:$OUT" "1:not-owed unanswered"
sed -i.bak "s|^  - \"Q1: do: prompt stall $ID \(.*\)\"$|  - \"Q1: do: prompt stall $ID \1 --- done\"|" "$T"
sed -i.bak "s|^open_questions: \[\"Q1: do: prompt stall $ID \(.*\)\"\]$|open_questions: [\"Q1: do: prompt stall $ID \1 --- done\"]|" "$T"
run --owed "$T"; ok "answered ⇒ owed, the answer in its message" "$RC:$(head -n 1 <<<"$OUT"):$(sed -n 2p <<<"$OUT")" \
  "0:owed $U1 $ID:message: The human answered prompt stall $ID: done. Carry on with this task."
ok "…stall count reset" "$(grep -c '^stall_count: 0' "$T")" 1
printf '* 2026-12-13T12:00:00Z woke %s for prompt stall %s\n' "$U1" "$ID" >> "$T"
run --owed "$T"; ok "once resumed ⇒ not owed again" "$RC:$OUT" "1:not-owed already-resumed"

echo "== skips: blocked, maxPromptMinutes 0 =="
task blocked; agents blocked "permission prompt"; use 20 t1 Bash x | transcript "$U1"
run --role "$T"; ok "a blocked task ⇒ skip" "$RC:$OUT" "1:skip task-blocked"
task in-progress; config ', "maxPromptMinutes": 0'; : > "$TMP/calls"
run --role "$T"; ok "maxPromptMinutes: 0 ⇒ acts on none" "$RC:$OUT:$(calls)" "1:not-prompt off:0"
config ', "defaultOwner": "example-user-008"'; printf '{ "ownerGithubUser": "example-user-007" }\n' > "$B/instance.config.local.json"
cp "$T" "$TMP/before.md"
run --role "$T"; ok "another owner's task ⇒ skip, no stop, no write" "$RC:$OUT:$(calls):$(yn cmp -s "$T" "$TMP/before.md")" "1:skip other-owner:0:yes"
rm -f "$B/instance.config.local.json"; config
mkdir -p "$TMP/loose" "$B/.loopd/.sessions/profiles"; chmod 777 "$TMP/loose"; printf '%s\n' "$TMP/loose" > "$B/.loopd/.sessions/profiles/$U1"
run --role "$T"; ok "a profile this clone cannot trust ⇒ skip, no stop" "$RC:$OUT:$(calls)" "2:skip unknown:0"
rm -f "$B/.loopd/.sessions/profiles/$U1"

echo "== QA: stop and note only, and the latest-session read =="
task in-progress
agents blocked "permission prompt" "$U2"; use 20 q1 Bash "$SECRET" | transcript "$U2"
run --qa "$U2" "$T"; ok "a QA session ⇒ stopped-qa" "$RC:${OUT% *}" "0:stopped-qa $U2 Bash"
ok "…noted as qa-reviewer, no count, no entry" \
  "$(grep -c "prompt stall stop $U2 .* · qa-reviewer$" "$T"):$(grep -c '^stall_count' "$T"):$(grep -c 'do: prompt stall' "$T")" "1:0:0"
ok "…no command text in the task" "$(grep -c PROMPTSTALLMARK "$T")" 0
H=0123456789abcdef0123456789abcdef01234567
mkdir -p "$B/.loopd/.qa-dispatch"; printf '%s %s 1\n%s %s 2\n' "$H" "$U1" "$H" "$U2" > "$B/.loopd/.qa-dispatch/sessions"
V="$(bash "$QD" latest --repo acme/w --pr 7 --head "$H" --instance "$B")"; ok "qa-dispatch.sh latest ⇒ the newest at the head" "$?:$V" "0:$U2"
bash "$QD" latest --repo acme/w --pr 7 --head "${H%?}8" --instance "$B" >/dev/null 2>&1; ok "…none at another head ⇒ exit 1" "$?" 1

echo "== one call per task: its role session, each PR head's QA session, and nothing else =="
task in-progress; sed -i.bak "s|^open_questions: \[\]|pr: [\"https://github.com/acme/w/pull/7\"]\nopen_questions: []|" "$T"
mkdir -p "$B/.loopd/.tick-start"; printf 'https://github.com/acme/w/pull/7 OPEN %s\n' "$H" > "$B/.loopd/.tick-start/heads"
printf '[%s,%s]\n' "$(agents blocked "permission prompt" "$U1"; cat "$TMP/agents.json" | tr -d '[]\n')" \
  "$(agents blocked "permission prompt" "$U2"; cat "$TMP/agents.json" | tr -d '[]\n')" > "$TMP/both.json"
mv "$TMP/both.json" "$TMP/agents.json"
use 20 t9 Bash "ls /tmp" | transcript "$U1"; use 20 q9 Bash "ls /var" | transcript "$U2"; : > "$TMP/calls"
OUT="$(bash "$PS" "$T" --projects-dir "$PD" 2>/dev/null)"; RC=$?
ok "both sessions stopped in one call" "$RC:$(calls):$(grep -c '^redispatch ' <<<"$OUT"):$(grep -c "^stopped-qa $U2 " <<<"$OUT")" "0:2:1:1"
ok "…and no line for what it left alone" "$(grep -c '^not-\|^skip' <<<"$OUT")" 0
OUT="$(bash "$PS" "$T" --projects-dir "$PD" 2>/dev/null)"; RC=$?
ok "nothing left ⇒ exit 1, silent" "$RC:$OUT" "1:"

echo "== no command text in any tracked file =="
ok "git sees no file holding it" "$(git -C "$B" add -A >/dev/null 2>&1; git -C "$B" grep --cached -c PROMPTSTALLMARK | wc -l | tr -d ' ')" 0

printf '\n  %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
