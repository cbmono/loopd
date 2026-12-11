#!/usr/bin/env bash
#
# needs-you-relay.test.sh — plugin/hooks/needs-you-relay.sh notes a main-session reply whose
# relayed Needs-you rows differ from AWAITING.md, and stays silent otherwise; and the four
# Needs-you prompt files plus the PM prompt carry the relay texts (loopd-core task-011).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$REPO/plugin/hooks/needs-you-relay.sh"
SC="$REPO/plugin/scripts"
FIX="$REPO/tests/fixtures/needs-you-block"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/needs-you-relay.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/b"; mkdir -p "$B/.loopd"; printf '{}\n' > "$B/instance.config.json"
cp "$FIX/deferred.md" "$B/.loopd/AWAITING.md"
B="$(cd -P "$B" && pwd -P)"
LOG="$B/.loopd/needs-you-relay.log"
block="$(bash "$SC/needs-you-block.sh" --instance "$B")"

payload() { # <reply> [agent_type]
  jq -cn --arg m "$1" --arg t "${2:-}" '{hook_event_name: "Stop", session_id: "s-1", last_assistant_message: $m}
    + (if $t == "" then {} else {agent_type: $t} end)'
}
fire() { # <project dir> <payload> → "<rc>:<stdout+stderr bytes>"
  local out rc; out="$(printf '%s' "$2" | CLAUDE_PROJECT_DIR="$1" bash "$HOOK" 2>&1)"; rc=$?
  printf '%s:%s' "$rc" "${#out}"
}
lines() { [ -f "$LOG" ] && wc -l < "$LOG" | tr -d ' ' || echo 0; }

echo "== the hook notes, never speaks =="
ok "a matching relayed block: silent, exit 0" "$(fire "$B" "$(payload "$(printf 'Queue:\n\n%s' "$block")")")" "0:0"
ok "…and no log line" "$(lines)" 0
dev="$(printf '%s\n' "$block" | sed '/^- #1 /s/· refined ·/· reworded ·/')"
ok "a deviating relayed block: silent, exit 0" "$(fire "$B" "$(payload "$dev")")" "0:0"
ok "…one log line" "$(lines)" 1
ok "…naming the kind and the first differing row" \
   "$(grep -c 'session=s-1 deviation: rows · page 3 rows · reply 3 rows · first difference at row 1$' "$LOG")" 1
comp=$'ℹ️ **Needs you:**\n1. ✅ Promote [A](/a) — refined.\n2. ✅ Promote [C](/c) — refined.'
fire "$B" "$(payload "$comp")" >/dev/null
ok "a composed list is noted as composed" "$(tail -n 1 "$LOG" | grep -c 'deviation: composed · page 3 rows · reply 2 rows')" 1
ok "--extra rows after the queue rows are not noted" \
   "$(fire "$B" "$(payload "$(printf '%s\n- #99 👉 **do** — restart the session · Recommend: yes — it hung `go 99`' "$block")")"):$(lines)" "0:0:2"
ok "…but a row that is neither is" "$(fire "$B" "$(payload "$(printf '%s\n- restart the session' "$block")")" >/dev/null; lines)" 3
ok "ad-hoc items under Also needs you are not compared" \
   "$(fire "$B" "$(payload "$(printf '%s\n\nℹ️ **Also needs you:**\n1. Restart the session.' "$block")")"):$(lines)" "0:0:3"
ok "a reply with no Needs-you block is not compared" "$(fire "$B" "$(payload 'Done.')"):$(lines)" "0:0:3"

echo "== only the owner's main session, only at a bundle root =="
ok "a tick session (agent_type set) writes nothing" \
   "$(fire "$B" "$(payload "$dev" loopd:project-manager)"):$(lines)" "0:0:3"
ok "a subagent (agent_id set) writes nothing" \
   "$(fire "$B" "$(jq -cn --arg m "$dev" '{hook_event_name: "Stop", agent_id: "a1", last_assistant_message: $m}')"):$(lines)" "0:0:3"
mkdir -p "$TMP/plain"
ok "outside a bundle: silent, nothing written" "$(fire "$TMP/plain" "$(payload "$dev")"):$(ls -A "$TMP/plain" | wc -l | tr -d ' ')" "0:0:0"

echo "== the log is pruned and ignored =="
for i in $(seq 1 205); do printf 'old %s\n' "$i" >> "$LOG"; done
fire "$B" "$(payload "$dev")" >/dev/null
ok "the log keeps its last 200 lines" "$(lines):$(tail -n 1 "$LOG" | grep -c 'deviation: rows')" "200:1"
git -C "$TMP" init -q seedcheck && cp "$REPO/plugin/seed/.gitignore" "$TMP/seedcheck/.gitignore"
ok "the seed .gitignore ignores the log" \
   "$(git -C "$TMP/seedcheck" check-ignore -q --no-index .loopd/needs-you-relay.log && echo ignored || echo tracked)" ignored
ok "hooks.json registers it on Stop" \
   "$(jq -r '[.hooks.Stop[].hooks[].command | select(test("needs-you-relay.sh"))] | length' "$REPO/plugin/hooks/hooks.json")" 1
ok "it runs neither gh nor Python" "$(grep -vE '^[[:space:]]*#' "$HOOK" | grep -cE '\bgh\b|python')" 0

echo "== the prompt texts =="
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }
saw() { grep -qF -- "$2" <<<"$(flat "$1")" && echo yes || echo no; }
P="$REPO/plugin"
RELAY='**The `AWAITING.md` queue is relayed, never composed.** Print `needs-you-block.sh`'"'"'s output'
ADHOC='join that one block, never a second heading'
ANSCMD='print `/loopd:answer <task path> Q<n>`'
NOQ='a row that names no `Q<n>` gets `/loopd:answer <task path>`'
ok "brief.md relays the block unchanged"            "$(saw "$P/seed/.claude/output-styles/brief.md" "$RELAY")" yes
ok "brief.md puts ad-hoc items in the same block" "$(saw "$P/seed/.claude/output-styles/brief.md" "$ADHOC")" yes
ok "brief.md prints the answer command on a refused ans" "$(saw "$P/seed/.claude/output-styles/brief.md" "$ANSCMD")" yes
ok "…with no Q<n> when the row names none"          "$(saw "$P/seed/.claude/output-styles/brief.md" "$NOQ")" yes
ok "brief.md no longer rewrites a relayed row's link" "$(saw "$P/seed/.claude/output-styles/brief.md" 'rewrite only its link target')" no
ok "seed CLAUDE.md relays the queue as needs-you-block.sh prints it" \
   "$(saw "$P/seed/CLAUDE.md" '**Relay the `AWAITING.md` queue as `needs-you-block.sh` prints it, unchanged; your own items join it through `needs-you-block.sh --extra <file>`**')" yes
ok "dispatch SKILL.md relays the reaper's block unchanged" \
   "$(saw "$P/skills/dispatch/SKILL.md" 'Its `ℹ️ **Needs you:**` block is `needs-you-block.sh`'"'"'s: relay it unchanged')" yes
ok "tick-brief.md: the report carries no AWAITING.md row" "$(saw "$P/skills/dispatch/tick-brief.md" 'so your report carries no `AWAITING.md` row')" yes
ok "whats-up SKILL.md adds ad-hoc items through --extra" "$(saw "$P/skills/whats-up/SKILL.md" 'Add no items of your own under a second heading: they join the block through `needs-you-block.sh --extra <file>`')" yes
ok "whats-up SKILL.md prints the refused-ans command" \
   "$(saw "$P/skills/whats-up/SKILL.md" 'refuses `ans N` on a `do` or `unblock` row, print `/loopd:answer <task path> Q<n>`')" yes
ok "…with no Q<n> when the row names none" "$(saw "$P/skills/whats-up/SKILL.md" '(no `Q<n>` when the row names none)')" yes
ok "the PM prompt carries no AWAITING.md row"        "$(saw "$P/agents/project-manager.md" '**Never an `AWAITING.md` row** (`- #7 …`, refused as `relayed`)')" yes
ok "…and no stored-id list form"                     "$(saw "$P/agents/project-manager.md" 'may carry their stored ids instead')" no

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
