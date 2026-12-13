#!/usr/bin/env bash
#
# prompt-stall.test.sh — `agent-sessions.sh prompt-stall`, its `stop-ids` `prompt` class and
# the session sweep's `session-handoff.sh --prompt`: a session blocked on a permission prompt
# past maxPromptMinutes is stopped and resumed once, a second stall after the same DISPATCH is
# a hand-off, and the blocked command reaches only the ignored .loopd/.prompts/ record.
# Offline: `claude` is a stub. Reasoning: docs/pm-design.md#step-4.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"; SESS="$S/agent-sessions.sh"; SW="$S/session-sweep.sh"; QD="$S/qa-dispatch.sh"
for f in "$SESS" "$SW" "$QD" "$S/session-handoff.sh" "$S/prompt_pending.py"; do
  [ -f "$f" ] || { echo "prompt-stall.test: $f not found" >&2; exit 2; }
done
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
    if r.get("id") == i: r["state"] = "stopped"; r.pop("waitingFor", None); r["pid"] = 999999
json.dump(rows, open(p, "w"))' "$STUB_DIR/agents.json" "$2" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/profile"
export CLAUDE_CODE_SESSION_ID=5e1f0001-0000-4000-8000-000000000000
PD="$CLAUDE_CONFIG_DIR/projects"; mkdir -p "$PD/p"

B="$TMP/bundle"; T="$B/projects/demo/tasks/task-001.md"
U1=a1a1a1a1-0000-4000-8000-000000000001
U2=b2b2b2b2-0000-4000-8000-000000000002
SECRET='F=/etc/hosts; sed -n 1p "$F" # PROMPTSTALLMARK'
mkdir -p "$B/projects/demo/tasks"
git -C "$B" init -q
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$B/projects/demo/project.md"

config() { printf '{"org": "acme"%s}\n' "${1:-}" > "$B/instance.config.json"; }
task() { # <status>
  printf -- '---\ntype: Task\ntitle: "demo"\nstatus: %s\nassignee: software-engineer\nsession: %s\nopen_questions: []\n---\n\n# Context\n\nx\n\n# Notes\n\n* DISPATCH a1a1a1a1 · software-engineer · sonnet · 2026-12-13T09:00:00Z\n' "$1" "$U1" > "$T"
}
iso() { python3 -c 'import sys, datetime; print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=float(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%S.000Z"))' "$1"; }
ms() { python3 -c 'import sys, time; print(int((time.time() - float(sys.argv[1]) * 60) * 1000))' "$1"; }
row() { # <uuid> <state> <waitingFor|->
  local w=""; [ "$3" = - ] || w=",\"waitingFor\":\"$3\""
  printf '{"id":"%s","sessionId":"%s","kind":"background","cwd":"%s","state":"%s","status":"waiting","pid":%s,"startedAt":%s%s}' \
    "${1%%-*}" "$1" "$TMP/wt" "$2" "$$" "$(ms 30)" "$w"
}
agents() { printf '[%s]\n' "$(IFS=,; echo "$*")" > "$TMP/agents.json"; }
use() { # <minutes ago> <id> <name> <command>
  python3 -c 'import json, sys
ts, i, n, c = sys.argv[1:5]
print(json.dumps({"type": "assistant", "timestamp": ts, "message": {"content": [{"type": "tool_use", "id": i, "name": n, "input": {"command": c}}]}}))' "$(iso "$1")" "$2" "$3" "$4"
}
result() { printf '{"type":"user","timestamp":"%s","message":{"content":[{"type":"tool_result","tool_use_id":"%s"}]}}\n' "$(iso "${2:-1}")" "$1"; }
transcript() { cat > "$PD/p/$1.jsonl"; }
verb() { V="$(bash "$SESS" prompt-stall "$@" 2>/dev/null)"; RC=$?; }
sweep() { : > "$TMP/calls"; OUT="$(bash "$SW" "$B" 2>/dev/null)"; RC=$?; }
calls() { wc -l < "$TMP/calls" | tr -d ' '; }
rec() { cat "$B/.loopd/.prompts/"*.txt 2>/dev/null; }
fresh() { rm -rf "$B/.loopd/.prompts"; }

echo "== the verb: only a measured prompt, only its one pending call, only past the limit =="
config; task in-progress; : > "$TMP/calls"
agents "$(row "$U1" blocked "permission prompt")"
{ use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
verb "$U1" --limit 15; ok "20m pending ⇒ exit 0, uuid, minutes, tool" "$RC:$V" "0:prompt-stall $U1 20 Bash"
verb "$U1" --limit 25; ok "under the limit ⇒ exit 1" "$RC:${V% *}" "1:not-prompt under-limit"
verb "$U1" --limit 0; ok "--limit 0 ⇒ off" "$RC:$V" "1:not-prompt off"
agents "$(row "$U1" blocked login)"
verb "$U1" --limit 15; ok "a login prompt ⇒ exit 1, today's rule" "$RC:$V" "1:not-prompt waiting-for-other"
agents "$(row "$U1" blocked "Permission Prompt")"
verb "$U1" --limit 15; ok "an unmeasured spelling fails closed" "$RC:$V" "1:not-prompt waiting-for-other"
agents "$(row "$U1" working "permission prompt")"
verb "$U1" --limit 15; ok "not blocked ⇒ exit 1" "$RC:$V" "1:not-prompt working"
agents "$(row "$U1" blocked "permission prompt")"
{ use 20 t1 Bash a; use 20 t2 Bash b; } | transcript "$U1"
verb "$U1" --limit 15; ok "two pending calls ⇒ exit 2" "$RC" 2
{ use 20 t1 Bash a; result t1; } | transcript "$U1"
verb "$U1" --limit 15; ok "none pending ⇒ exit 1" "$RC:$V" "1:not-prompt no-pending"
use 50 t1 Bash a | transcript "$U1"
verb "$U1" --limit 15; ok "a call older than startedAt is copied history" "$RC:$V" "1:not-prompt no-pending"
rm "$PD/p/$U1.jsonl"
verb "$U1" --limit 15; ok "no transcript ⇒ exit 2" "$RC" 2
use 20 t1 Agent a | transcript "$U1"
verb "$U1" --limit 15; ok "an Agent call, no subagent pending ⇒ exit 1" "$RC:$V" "1:not-prompt subagent"
mkdir -p "$PD/p/$U1/subagents"; use 18 s1 Bash "ls /tmp" > "$PD/p/$U1/subagents/agent-x.jsonl"
verb "$U1" --limit 15; ok "…its subagent's pending call is the one read" "$RC:$V" "0:prompt-stall $U1 18 Bash"
rm -rf "$PD/p/$U1"
use 15.5 t1 Bash a | transcript "$U1"
verb "$U1" --limit 15; ok "15.5m at --limit 15 ⇒ exit 0 (one predicate, QA round 1, 1)" "$RC:${V% *}" "0:prompt-stall $U1 15"
ok "…and stop-ids selects the same call" "$(bash "$SESS" stop-ids "$B" 2>/dev/null | awk '{ print $4 }')" prompt
{ echo '{"type":"user","timestamp":"2026-12-13T00:00:00.000Z","message":"plain text"}'; use 20 t1 Bash a; } | transcript "$U1"
verb "$U1" --limit 15; ok "a string message line is skipped, not fatal (QA round 1, 2)" "$RC:${V% *}" "0:prompt-stall $U1 20"
ok "…stop-ids still answers" "$(bash "$SESS" stop-ids "$B" >/dev/null 2>&1; echo $?)" 0
use 20 t1 Bash a | transcript "$U1"
cp "$T" "$TMP/t.md"; printf '* %s woke %s for prompt stall x\n' "$(iso 10 | sed 's/\.000Z/Z/')" "$U1" >> "$TMP/t.md"
verb "$U1" --limit 15 --task "$TMP/t.md"; ok "a call before the newest woke note is not counted" "$RC:$V" "1:not-prompt no-pending"
{ use 20 t1 Bash a; result t1 2; echo '{"type":"api-request-blob"}'; } | transcript "$U1"
verb "$U1" --limit 15; ok "…nor one the wake closed as interrupted (measured)" "$RC:$V" "1:not-prompt no-pending"
for c in "ls /tmp|Bash(ls /tmp) — exact match; add it to permissions.allow in $TMP/wt/.claude/settings.local.json" \
         "$S/adoption-report.sh x|a loopd read-only script: run /loopd:init, which writes its allow rule" \
         "$S/add-task.sh x|no rule: a loopd script that writes is never pre-allowed" \
         "/opt/x/scripts/add-task.sh x|Bash(/opt/x/scripts/add-task.sh x) — exact match; add it to permissions.allow in $TMP/wt/.claude/settings.local.json" \
         "$SECRET|no rule matches: rewrite as one command per call"; do
  use 20 t1 Bash "${c%%|*}" | transcript "$U1"; fresh
  verb "$U1" --limit 15 --record "$B/.loopd/.prompts"
  ok "record rule: ${c##*|}" "$(rec | grep -cxF "rule ${c##*|}")" 1
done
ok "…the record's id is its last field" "$(yn test -f "$B/.loopd/.prompts/${V##* }.txt")" yes
ok "…in a directory git ignores" "$(yn git -C "$B" check-ignore -q "$B/.loopd/.prompts/x.txt")" yes

echo "== stop-ids selects it; the sweep stops it and owes one resume =="
fresh; { use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
ok "stop-ids: class prompt, then the task and the tool" \
   "$(bash "$SESS" stop-ids "$B" 2>/dev/null | awk '{ print $4, $6 }')" "prompt Bash"
STUB_NOSTOP=1 sweep; cp "$T" "$TMP/before.md"
ok "a stop that did not land ⇒ stop-failed" "$OUT" "stop-failed a1a1a1a1"
ok "…writes nothing" "$(yn cmp -s "$T" "$TMP/before.md"):$(yn test -e "$B/.loopd/.prompts")" "yes:no"
use 5 t1 Bash "$SECRET" | transcript "$U1"
sweep; ok "5 minutes ⇒ left alone" "$OUT:$(calls)" ":0"
agents "$(row "$U1" blocked login)"; use 20 t1 Bash "$SECRET" | transcript "$U1"
sweep; ok "a login row ⇒ left alone" "$OUT:$(calls)" ":0"
agents "$(row "$U1" blocked "permission prompt")"
{ use 25 t0 Read x; result t0; use 20 t1 Bash "$SECRET"; } | transcript "$U1"
sweep; ID="${OUT##* }"; ok "20 minutes ⇒ stopped once, redispatch" "${OUT% *}:$(calls)" "redispatch a1a1a1a1:1"
ok "…a note naming the tool and the record" "$(grep -c "prompt stall stop $U1 · Bash waited 20m on a permission prompt · record $ID$" "$T")" 1
ok "…no stall count, status kept" "$(grep -c '^stall_count' "$T"):$(grep -c '^status: in-progress' "$T")" "0:1"
ok "…the command is only in the ignored record" "$(grep -c PROMPTSTALLMARK "$T"):$(rec | grep -c PROMPTSTALLMARK)" "0:1"
sweep; ok "run again ⇒ the stopped session is left alone" "$OUT:$(calls)" ":0"

echo "== a second stall after the same DISPATCH is a hand-off =="
printf '* %s woke %s\n' "$(iso 25 | sed 's/\.000Z/Z/')" "$U1" >> "$T"
agents "$(row "$U1" blocked "permission prompt")"
{ use 26 t1 Bash "$SECRET"; result t1 25; use 3 t3 Bash "ls /tmp"; } | transcript "$U1"
sweep; ok "woken, a new call at 3 minutes ⇒ left alone" "$OUT" ""
{ use 26 t1 Bash "$SECRET"; result t1 25; use 20 t3 Bash "ls /tmp"; } | transcript "$U1"
sweep; read -r w q s hid <<<"$OUT"; ok "second stall ⇒ parked Q1" "$w $q $s:$(calls)" "parked Q1 a1a1a1a1:1"
ok "…one hand-off do entry" "$(bash "$S/fold-answers.sh" --list "$T" open_questions | grep -c "^Q1: do: finish the agent's hand-off $hid ")" 1
ok "…its line 1 names the tool and the record, no command" \
   "$(head -n 1 "$B/.loopd/.handoffs/$hid.txt" | grep -c "^a Bash call waited on a permission prompt in two rounds (prompt stall .*): .*\.loopd/\.prompts/"):$(grep -c PROMPTSTALLMARK "$B/.loopd/.handoffs/$hid.txt")" "1:0"
ok "…status kept, never escalated" "$(grep -c '^status: in-progress' "$T"):$(grep -c '^stall_count' "$T")" "1:0"
printf '# SCHEMA\n' > "$B/.loopd/SCHEMA.md"; : > "$B/.loopd/AWAITING.md"
bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "…AWAITING.md: a hand-off row, no command text" \
   "$(grep -c "permission prompt in two rounds" "$B/.loopd/AWAITING.md"):$(grep -c PROMPTSTALLMARK "$B/.loopd/AWAITING.md")" "1:0"
agents "$(row "$U1" blocked "permission prompt")"
sweep; ok "an open hand-off ⇒ left alone" "$OUT:$(calls)" ":0"
agents "$(row "$U1" stopped -)"
sed -i.bak "s|^\(  - \".*Q1: do: finish the agent's hand-off $hid .*\)\"$|\1 --- use the Read tool\"|" "$T"
sed -i.bak "s|^open_questions: \[\"\(.*Q1: do: finish the agent's hand-off $hid .*\)\"\]$|open_questions: [\"\1 --- use the Read tool\"]|" "$T"
O="$(bash "$S/session-handoff.sh" --owed "$T" 2>/dev/null)"
ok "the answered hand-off owes one resume, unchanged" "$(sed -n '1p;2p' <<<"$O" | tr '\n' '|')" "owed $U1 $hid|round: resume|"

echo "== a write that fails after the stop is reported =="
fresh; task in-progress; agents "$(row "$U1" blocked "permission prompt")"; use 20 t1 Bash x | transcript "$U1"
chmod a-w "$B/projects/demo/tasks"; sweep; chmod u+w "$B/projects/demo/tasks"
ok "the note cannot be written ⇒ count-failed, not silence (QA round 1, 4)" "$OUT:$(calls)" "count-failed a1a1a1a1:1"

echo "== skips =="
fresh; task blocked; agents "$(row "$U1" blocked "permission prompt")"; use 20 t1 Bash x | transcript "$U1"
sweep; ok "a blocked task ⇒ left alone" "$OUT:$(calls)" ":0"
task in-progress; config ', "maxPromptMinutes": 0'
sweep; ok "maxPromptMinutes: 0 ⇒ acts on none" "$OUT:$(calls)" ":0"
config ', "defaultOwner": "example-user-008"'; printf '{ "ownerGithubUser": "example-user-007" }\n' > "$B/instance.config.local.json"
sweep; ok "another owner's task ⇒ no stop, no write" "$OUT:$(calls):$(grep -c 'prompt stall' "$T")" ":0:0"
rm -f "$B/instance.config.local.json"; config
mkdir -p "$TMP/other" "$B/.loopd/.sessions/profiles"; printf '%s\n' "$TMP/other" > "$B/.loopd/.sessions/profiles/$U1"
sweep; ok "a session under another profile ⇒ left alone" "$OUT:$(calls)" ":0"
rm -f "$B/.loopd/.sessions/profiles/$U1"

echo "== QA: stopped and recorded only =="
H=0123456789abcdef0123456789abcdef01234567
mkdir -p "$B/.loopd/.qa-dispatch"; printf '%s %s 1\n' "$H" "$U2" > "$B/.loopd/.qa-dispatch/sessions"
agents "$(row "$U2" blocked "permission prompt")"; use 20 q1 Bash "$SECRET" | transcript "$U2"; cp "$T" "$TMP/before.md"
sweep; ok "a QA session ⇒ stopped, class prompt" "$OUT:$(calls)" "stopped b2b2b2b2 (30m) prompt:1"
ok "…its call recorded, the task untouched" "$(rec | grep -c "^session $U2$"):$(yn cmp -s "$T" "$TMP/before.md")" "1:yes"
printf '%s %s 2\n' "$H" "$U1" >> "$B/.loopd/.qa-dispatch/sessions"
V="$(bash "$QD" latest --repo acme/w --pr 7 --head "$H" --instance "$B")"; ok "qa-dispatch.sh latest ⇒ the newest at the head" "$?:$V" "0:$U1"
bash "$QD" latest --repo acme/w --pr 7 --head "${H%?}8" --instance "$B" >/dev/null 2>&1; ok "…none at another head ⇒ exit 1" "$?" 1

echo "== no command text in any tracked file =="
ok "git sees no file holding it" "$(git -C "$B" add -A >/dev/null 2>&1; git -C "$B" grep --cached -l PROMPTSTALLMARK | wc -l | tr -d ' ')" 0

printf '\n  %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
