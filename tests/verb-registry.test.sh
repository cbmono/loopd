#!/usr/bin/env bash
# verb-registry.test.sh — plugin/data/verbs.tsv is the file both plugin/hooks/deny-destructive.sh
# and plugin/core read: in a copied plugin tree a mutated registry flips the hook's verdict and the
# core's refusal, and a missing or unparseable one keeps the hook's four literal scripts.
# The core half needs a Python 3.15 (plugin/scripts/loopd-python): without it, a SKIP line
# locally and a failure under GITHUB_ACTIONS.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
command -v jq >/dev/null 2>&1 || { echo "verb-registry.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/verb-registry.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
cp -R "$REPO/plugin" "$TMP/plugin"
P="$TMP/plugin"; REG="$P/data/verbs.tsv"
INST="$TMP/inst"; mkdir -p "$INST"; echo '{}' > "$INST/instance.config.json"
S=/opt/loopd/plugin/scripts
T="$(printf '\t')"

answer() { # <command> -> the hook's full answer to a role agent
  jq -n --arg d "$INST" --arg c "$1" '{cwd: $d, agent_type: "loopd:software-engineer",
    hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}' \
  | env -u CLAUDE_PLUGIN_ROOT CLAUDE_PROJECT_DIR="$INST" bash "$P/hooks/deny-destructive.sh" 2>/dev/null
}
verdict() { # <command> -> allow | deny:<rule>
  local out; out="$(answer "$1")"
  [ -n "$out" ] || { printf allow; return; }
  printf 'deny:%s' "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out" | sed -n 's/.*rule `\([a-z_]*\)` refused.*/\1/p')"
}
four() { # promote, add-task, reply, commit-as.sh human
  printf '%s %s %s %s' "$(verdict "bash $S/promote.sh p t")" "$(verdict "bash $S/add-task.sh p d")" \
    "$(verdict "bash $S/reply.sh 1 ok")" "$(verdict "bash $S/commit-as.sh human m -- a.md")"
}
H=deny:agent_commits_as_human
LITERAL="$H allow $H $H"
FLIPPED="allow $H $H $H"
registry() { printf 'verb%sclass%shook\n' "$T" "$T"; [ $# -eq 0 ] || printf '%s\n' "$@" | tr '|' '\t'; }
ROWS="version|agent|- shadow|agent|- answer|human|answer.sh unblock|human|unblock.sh reply|human|reply.sh"
# shellcheck disable=SC2086
mutated() { registry $ROWS 'promote|human|-' 'add-task|human|add-task.sh' "$@"; }

echo "== 1. the shipped registry: today's verdicts =="
ok "promote.sh, reply.sh and commit-as.sh human refused, add-task.sh allowed" "$(four)" "$LITERAL"
ok "the refusal names the four scripts and commit-as.sh human" \
  "$(answer "bash $S/answer.sh 1 ok" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -c '^`promote.sh`, `answer.sh`, `unblock.sh`, `reply.sh`, `report-upstream.sh` and `commit-as.sh human` commit')" 1

echo "== 2. the hook reads the file: a mutated registry flips the verdict both ways =="
mutated > "$REG"
ok "promote unhooked is allowed, add-task hooked is refused" "$(four)" "$FLIPPED"
ok "…and the refusal names add-task.sh" \
  "$(answer "bash $S/add-task.sh p d" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -c '`add-task.sh` and `commit-as.sh human`')" 1
printf '%s' "$(mutated)" > "$REG"
ok "a registry with no final newline still reads" "$(four)" "$FLIPPED"
registry > "$REG"
ok "a header alone: commit-as.sh human stays refused, the scripts pass" "$(four)" "allow allow allow $H"

echo "== 3. missing or unparseable: today's literals =="
rm -f "$REG"
ok "no registry" "$(four)" "$LITERAL"
: > "$REG"; ok "an empty registry" "$(four)" "$LITERAL"
for bad in 'x|agent' 'x|agent|-|extra' 'answer|human|-' 'x|machine|-' 'x|agent|x.sh' 'x|human|x.py' 'X|agent|-' '|agent|-'; do
  mutated "$bad" > "$REG"
  ok "the flipping rows plus the bad row [$bad] read as the literals" "$(four)" "$LITERAL"
done
{ mutated; echo; } > "$REG";                      ok "…plus a blank line" "$(four)" "$LITERAL"
mutated | sed 's/$/\r/' > "$REG";                 ok "…with CRLF lines" "$(four)" "$LITERAL"
mutated | sed '1s/hook/hooks/' > "$REG";          ok "…under another header" "$(four)" "$LITERAL"
mutated "x${T}${T}agent${T}-" > "$REG"; ok "…plus a row with an empty field" "$(four)" "$LITERAL"

echo "== 4. the core reads the same file =="
if ! py="$("$REPO/plugin/scripts/loopd-python" --no-write 2>/dev/null)"; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  section 4: no Python 3.15 — required in CI\n'; fail=$((fail+1))
  else printf '  SKIP  section 4: no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)\n'; fi
else
  core() { "$py" -I -X "pycache_prefix=$TMP/pyc" "$P/core" "$@" 2>"$TMP/err"; echo "rc=$?"; }
  cp "$REPO/plugin/data/verbs.tsv" "$REG"
  ok "the shipped registry: --version runs" "$(core --version)" "$(cat "$P/VERSION")
rc=0"
  ok "…and promote is refused as a human verb" "$(core promote)|$(cat "$TMP/err")" "rc=2|core: promote is a human verb, never run by the core"
  mutated | sed "s/^version${T}agent/version${T}human/" > "$REG"
  ok "one mutation flips the core: version is now human" "$(core --version)|$(grep -c 'version is a human verb' "$TMP/err")" "rc=2|1"
  ok "…and the hook on the same file" "$(four)" "$FLIPPED"
  mutated | grep -v '^version' > "$REG"
  ok "an unregistered version is refused" "$(core --version)|$(grep -c 'not in the verb registry' "$TMP/err")" "rc=2|1"
  rm -f "$REG"
  ok "no registry: the core refuses, the hook keeps its literals" "$(core --version)|$(four)" "rc=2|$LITERAL"
fi

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
