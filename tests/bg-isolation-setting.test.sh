#!/usr/bin/env bash
# bg-isolation-setting.test.sh — every `claude --bg --agent` spawn line under plugin/ carries
# `--settings '{"worktree":{"bgIsolation":"none"}}'` after `--effort <level>`, directly before
# the brief; no resume line carries it; the line still matches the grant /loopd:init writes;
# and welcome.sh check's `bg-settings-flag` row warns in one line only when `claude --help`
# lists no --settings. Reasoning: loopd-core/task-077.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
WELCOME="$REPO/plugin/scripts/welcome.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$REPO/plugin/scripts/bundle-paths.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/bg-isolation.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

LIT="--settings '{\"worktree\":{\"bgIsolation\":\"none\"}}'"
carries() { case "$1" in *"--effort <level> $LIT '<the whole brief>'"*) echo yes ;; *) echo no ;; esac; }

echo "== 1. every spawn line under plugin/ carries the literal, resumes excepted =="
SPAWNS="$(grep -rhoE "claude --bg --agent [^\`]*'<the whole brief>'" "$REPO/plugin" --include='*.md' --include='*.sh')"
n="$(grep -c . <<<"$SPAWNS" | tr -d ' ')"
ok "step 3 and step 4 give at least two spawn lines" "$([ "$n" -ge 2 ] && echo yes || echo no)" yes
missing=0
while IFS= read -r l; do
  [ -n "$l" ] || continue
  [ "$(carries "$l")" = yes ] || { missing=$((missing+1)); echo "    missing: $l"; }
done <<<"$SPAWNS"
ok "every one carries it after --effort, directly before the brief" "$missing" 0
ok "…and a line without it is caught (non-vacuity)" \
   "$(carries "claude --bg --agent loopd:x --model <alias> --effort <level> '<the whole brief>'")" no
ok "tick-spawn.sh passes it" "$(grep -cF "settings='{\"worktree\":{\"bgIsolation\":\"none\"}}'" "$REPO/plugin/scripts/tick-spawn.sh" | tr -d ' ')" 1
ok "no resume line carries --settings" \
   "$(grep -rhE 'claude --bg --resume' "$REPO/plugin" --include='*.md' --include='*.sh' | grep -c -- '--settings' | tr -d ' ')" 0

echo "== 2. the line sits inside the trailing * of the grant /loopd:init writes =="
RULE_BODY="$(head -n1 <<<"$(grep -o "printf 'Bash(claude --bg --agent %s:%s [^)]*)" "$REPO/plugin/scripts/init-bundle.sh")")"
RULE_BODY="${RULE_BODY#printf \'Bash(}"; RULE_BODY="${RULE_BODY%)}"
# shellcheck disable=SC2059
pat="$(printf "$RULE_BODY" loopd software-engineer /b)"
S3L="$(head -n1 <<<"$(grep -oE "claude --bg --agent loopd:<assignee> [^\`]*'<the whole brief>'" "$REPO/plugin/tick-steps/step-3-dispatch.md")")"
root=/b; line="${S3L//<assignee>/software-engineer}"; line="${line//<bundle root>/$root}"
line="${line//<alias>/opus}"; line="${line//<level>/high}"; line="${line//<the whole brief>/brief}"
ok "the grant still ends at --model *" "$pat" "claude --bg --agent loopd:software-engineer --permission-mode auto --add-dir /b --model *"
# shellcheck disable=SC2053
ok "…and matches step 3's line with the literal" "$([[ $line == $pat ]] && echo yes || echo no)" yes

echo "== 3. welcome.sh check: one warning line when claude --help lists no --settings =="
B="$TMP/bundle"; mkdir -p "$B/.claude" "$B/$AB_DIR"
printf '{\n  "org": "example-org"\n}\n' > "$B/instance.config.json"
printf 'stub\n' > "$B/$AB_SCHEMA"
CFG="$TMP/home/.claude"; mkdir -p "$CFG"
CLEAN_PATH=""
IFS=: read -r -a _dirs <<<"$PATH"
for d in "${_dirs[@]}"; do
  [ -n "$d" ] && [ ! -x "$d/claude" ] && CLEAN_PATH="${CLEAN_PATH:+$CLEAN_PATH:}$d"
done
stub() { # <help text>
  mkdir -p "$TMP/stub"
  printf '#!/bin/sh\n[ "$1" = --help ] && printf "%%s\\n" "%s"\nexit 0\n' "$1" > "$TMP/stub/claude"
  chmod +x "$TMP/stub/claude"
}
run() { # <PATH> — the row's lines only
  HOME="$TMP/home" CLAUDE_CONFIG_DIR="$CFG" PATH="$1" \
    bash "$WELCOME" check --instance "$B" --style plain 2>/dev/null | grep -E '^(✓|⚠|    ).*claude --settings:'
}
ok "bg-settings-flag|human|no" \
   "$(bash "$WELCOME" check --list | awk -F'\t' '$1=="bg-settings-flag"{print $2"|"$3}')" "human|no"
ok "…with no fix function" "$(grep -c '^fix_bg_settings_flag()' "$WELCOME" | tr -d ' ')" 0
stub "  --model <model>    Model"
out="$(run "$TMP/stub:$CLEAN_PATH")"
ok "no --settings ⇒ one ⚠ line" "$(grep -c '^⚠ claude --settings: the installed CLI has no --settings flag$' <<<"$out" | tr -d ' ')/$(grep -c . <<<"$out" | tr -d ' ')" 1/1
stub "  --settings <file-or-json>    Settings file or JSON string to load"
out="$(run "$TMP/stub:$CLEAN_PATH")"
ok "--settings listed ⇒ a ✓ line and no ⚠" "$(grep -c '^✓ claude --settings: the installed CLI lists the flag$' <<<"$out" | tr -d ' ')/$(grep -c '^⚠' <<<"$out" | tr -d ' ')" 1/0
out="$(run "$CLEAN_PATH")"
ok "no claude on PATH ⇒ not judged, no ⚠" "$(grep -c '^✓ claude --settings: not judged' <<<"$out" | tr -d ' ')/$(grep -c '^⚠' <<<"$out" | tr -d ' ')" 1/0

echo
total=$((pass + fail))
ok "exactly 12 assertions ran" "$total" 12

echo
echo "bg-isolation-setting.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
