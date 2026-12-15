#!/usr/bin/env bash
#
# settings-migration.test.sh — the tracked `.claude/settings.json` a stamp writes holds no
# Claude for Chrome allow and no absolute path, and a re-stamp migrates an older bundle's
# file in place: line-anchored, jq-free and python-free, one line said, nothing on a
# second run, and an odd-shaped file left alone with a hand instruction.
# Reasoning: loopd-core/task-056.
# Exit: 0 clean, 1 an assertion failed, 2 the fixture could not be built.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/setmig.XXXXXX")" || {
  echo "settings-migration.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd)" && [ -n "$TMP" ] && [ "$TMP" != / ] || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
yn() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

command -v python3 >/dev/null 2>&1 || {
  echo "settings-migration.test: python3 absent — the assertions read JSON with it." >&2
  echo "pass=0 fail=0"; exit 0; }

TPL="$TMP/tpl"; mkdir -p "$TPL"
( cd "$REPO" && git ls-files . ) | while IFS= read -r f; do
  [ -n "$f" ] || continue
  mkdir -p "$TPL/$(dirname "$f")"; cp "$REPO/$f" "$TPL/$f" 2>/dev/null || true
done
chmod +x "$TPL"/plugin/scripts/*.sh "$TPL"/plugin/seed/.claude/*.sh 2>/dev/null || true
INIT="$TPL/plugin/scripts/init-bundle.sh"
[ -f "$INIT" ] || { echo "settings-migration.test: missing $INIT" >&2; exit 2; }
. "$REPO/plugin/scripts/lib/statusline-cmd.sh"
SL_JSON="$(sl_json "$SL_COMMAND")"

STUB="$TMP/bin"; mkdir -p "$STUB"; printf '#!/bin/sh\nexit 1\n' > "$STUB/gh"; chmod +x "$STUB/gh"
HOMEDIR="$TMP/home"; mkdir -p "$HOMEDIR/.claude"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
stamp() { # <instance> [init script] [PATH prefix]
  PATH="${3:+$3:}$STUB:$PATH" HOME="$HOMEDIR" XDG_CONFIG_HOME="$HOMEDIR" CLAUDE_CONFIG_DIR="$HOMEDIR/.claude" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOMEDIR/none" \
    bash "${2:-$INIT}" "$1" >"$TMP/out" 2>&1
}
said() { grep -qF -- "$1" "$TMP/out" && echo yes || echo no; }
SET=.claude/settings.json
parses() { yn python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1"; }
allow() { python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["permissions"]["allow"]))' "$1"; }
changed() { diff "$1" "$2" | grep '^[<>]' | sed 's/^\([<>]\) */\1 /'; }
cmd_of() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["statusLine"]["command"])' "$1"; }
old_settings() { # <file> <statusLine command> <allow lines…> — the shape an older stamp left
  local f="$1" c="$2"; shift 2
  { printf '{\n  "statusLine": {\n    "type": "command",\n    "command": "%s",\n    "refreshInterval": 5000\n  },\n' "$c"
    printf '  "permissions": {\n    "allow": [\n'
    printf '%s\n' "$@"
    printf '    ],\n    "deny": [\n      "Bash(rm -rf /)"\n    ]\n  },\n  "outputStyle": "Brief"\n}\n'
  } > "$f"
}
fresh() { mkdir -p "$1"; stamp "$1"; }

echo
echo "-- 1. a fresh stamp: no Claude for Chrome allow, no absolute path"
ok "the seed's permissions.allow names no mcp__claude-in-chrome entry" \
   "$(allow "$REPO/plugin/seed/$SET" | grep -c '^mcp__claude-in-chrome' | tr -d ' ')" 0
B="$TMP/b1"; fresh "$B"
ok "a fresh stamp's tracked allow names none either" "$(allow "$B/$SET" | grep -c '^mcp__claude-in-chrome' | tr -d ' ')" 0
ok "…and the file holds no stamp-target path"  "$(grep -cF "$B" "$B/$SET" | tr -d ' ')" 0
ok "…and a fresh stamp migrates nothing"       "$(said 'migrated .claude/settings.json')" no

echo
echo "-- 2. a re-stamp migrates both, by a line edit, and says so in one line"
B="$TMP/b2"; fresh "$B"
old_settings "$B/$SET" "bash $B/.claude/loopd-statusline.sh" \
  '      "mcp__claude-in-chrome__*",' '      "Bash(pbcopy < tmp/copy/copy-1.txt)"'
cp "$B/$SET" "$TMP/b2.before"
stamp "$B"
ok "the result parses as JSON"                 "$(parses "$B/$SET")" yes
ok "diff shows exactly the two lines and the new command" "$(changed "$TMP/b2.before" "$B/$SET")" \
"< \"command\": \"bash $B/.claude/loopd-statusline.sh\",
> \"command\": \"$SL_JSON\",
< \"mcp__claude-in-chrome__*\","
ok "statusLine.command is the pinned one"      "$(cmd_of "$B/$SET")" "$SL_COMMAND"
ok "one line names both changes"               "$(grep -c '^  migrated .claude/settings.json: removed the Claude for Chrome allow.*statusLine.command' "$TMP/out" | tr -d ' ')" 1
ok "…and settings.local.json for a deliberate grant" "$(grep '^  migrated' "$TMP/out" | grep -c 'deliberate grant goes in .claude/settings.local.json' | tr -d ' ')" 1
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "a second re-stamp changes nothing"         "$(cksum < "$B/$SET")" "$SUM"
ok "…and prints nothing for them"              "$(grep -c 'migrated .claude/settings.json' "$TMP/out" | tr -d ' ')" 0

echo
echo "-- 3. every form and position: bare server form last, ai-bridge pin, the middle, alone"
B="$TMP/b3"; fresh "$B"
old_settings "$B/$SET" "bash /old/home/_ai-bridge-x/.claude/ai-bridge-statusline.sh" \
  '      "Bash(one)",' '      "mcp__claude-in-chrome"'
cp "$B/$SET" "$TMP/b3.before"; stamp "$B"
ok "bare server form, last element: parses"    "$(parses "$B/$SET")" yes
ok "…the element before it loses only its comma" "$(changed "$TMP/b3.before" "$B/$SET" | grep -c 'Bash(one)' | tr -d ' ')" 2
ok "…and the allow is exactly what the human had" "$(allow "$B/$SET")" "Bash(one)"
ok "an absolute ai-bridge pin is rewritten"    "$(cmd_of "$B/$SET")" "$SL_COMMAND"
B="$TMP/b4"; fresh "$B"
old_settings "$B/$SET" "bash $B/.claude/loopd-statusline.sh" \
  '      "Bash(a)",' '      "mcp__claude-in-chrome__*",' '      "Bash(b)"'
cp "$B/$SET" "$TMP/b4.before"; stamp "$B"
ok "middle position: only that line goes"      "$(changed "$TMP/b4.before" "$B/$SET" | grep -c 'mcp__' | tr -d ' ')" 1
ok "…and the rest stays in order"              "$(allow "$B/$SET" | tr '\n' ' ')" "Bash(a) Bash(b) "
B="$TMP/b5"; fresh "$B"
old_settings "$B/$SET" "/usr/local/bin/mine.sh" '      "mcp__claude-in-chrome__*"'
stamp "$B"
ok "the only element: an empty allow that parses" "$(parses "$B/$SET")/$(allow "$B/$SET" | grep -c . | tr -d ' ')" yes/0
ok "…said without naming a statusLine it did not touch" "$(grep -c '^  migrated.*statusLine' "$TMP/out" | tr -d ' ')" 0

echo
echo "-- 4. never touched: another statusLine, another MCP prefix, a deny, an exact tool"
B="$TMP/b6"; fresh "$B"
old_settings "$B/$SET" "bash /opt/me/.claude/my-statusline.sh" \
  '      "mcp__other__*",' '      "mcp__claude-in-chrome__read_page"'
python3 - "$B/$SET" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace('"Bash(rm -rf /)"', '"Bash(rm -rf /)",\n      "mcp__claude-in-chrome__*"'))
PY
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "the file is byte-unchanged"                "$(cksum < "$B/$SET")" "$SUM"
ok "…and nothing was said about it"            "$(said 'migrated .claude/settings.json')/$(said 'not migrated')" no/no

echo
echo "-- 5. an odd-shaped file fails closed, with the hand edit"
B="$TMP/b7"; fresh "$B"
printf '{\n  "permissions": { "allow": ["mcp__claude-in-chrome__*", "Bash(x)"] },\n  "statusLine": {\n    "type": "command",\n    "command": "bash %s/.claude/loopd-statusline.sh"\n  }\n}\n' "$B" > "$B/$SET"
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "a one-line allow: the file is byte-unchanged" "$(cksum < "$B/$SET")" "$SUM"
ok "…with a warn"                              "$(said 'warn  .claude/settings.json not migrated')" yes
ok "…naming the hand edit and settings.local.json" "$(said 'deliberate grant goes in .claude/settings.local.json')" yes
B="$TMP/b8"; fresh "$B"
printf '{\n  "statusLine": {"type": "command", "command": "bash %s/.claude/loopd-statusline.sh"},\n  "outputStyle": "Brief"\n}\n' "$B" > "$B/$SET"
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "a one-line statusLine: byte-unchanged, and warned" "$(cksum < "$B/$SET")/$(said 'not migrated')" "$SUM/yes"
ok "…the warn quotes the command to set"       "$(said "$SL_JSON")" yes

echo
echo "-- 5b. QA round 1 shapes: an allow closed on its last element, a blank line, invalid JSON"
B="$TMP/b11"; fresh "$B"
printf '{\n  "statusLine": {"type": "command", "command": "mine"},\n  "permissions": {\n    "allow": [\n      "Bash(x)"],\n    "deny": [\n      "mcp__claude-in-chrome__*"\n    ]\n  }\n}\n' > "$B/$SET"
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "allow closed on its last element: byte-unchanged" "$(cksum < "$B/$SET")" "$SUM"
ok "…the Claude for Chrome deny rule is still there" "$(grep -c '"mcp__claude-in-chrome__\*"' "$B/$SET" | tr -d ' ')" 1
ok "…no removal reported, and a warn instead" "$(said 'migrated .claude/settings.json')/$(said 'not migrated')" no/yes
B="$TMP/b12"; fresh "$B"
old_settings "$B/$SET" "/usr/local/bin/mine.sh" '      "Bash(x)",' '' '      "mcp__claude-in-chrome__*"'
stamp "$B"
ok "a blank line before a trailing grant: the result parses" "$(parses "$B/$SET")" yes
ok "…and the allow is exactly what the human had" "$(allow "$B/$SET")" "Bash(x)"
B="$TMP/b13"; fresh "$B"
printf '{\n  "statusLine": {"type": "command", "command": "mine"},\n  "permissions": {\n    "allow": [\n      "mcp__claude-in-chrome__*",\n      "Bash(x)"\n    ]\n  },\n  "outputStyle": "Brief",\n}\n' > "$B/$SET"
SUM="$(cksum < "$B/$SET")"; stamp "$B"
ok "an edit that would not be JSON is never written" "$(cksum < "$B/$SET")" "$SUM"
ok "…and the warn says why, with the hand edit" "$(said 'did not check out as JSON')/$(said 'deliberate grant goes in .claude/settings.local.json')" yes/yes

echo
echo "-- 6. jq-free and python-free: it runs with both broken on PATH"
NOPY="$TMP/nopy"; mkdir -p "$NOPY"
for t in jq python3 python; do printf '#!/bin/sh\necho "%s ran" >> "%s/ran"\nexit 1\n' "$t" "$TMP" > "$NOPY/$t"; chmod +x "$NOPY/$t"; done
B="$TMP/b9"; fresh "$B"
old_settings "$B/$SET" "bash $B/.claude/loopd-statusline.sh" '      "mcp__claude-in-chrome__*",' '      "Bash(z)"'
stamp "$B" "$INIT" "$NOPY"
ok "migrated with jq and python3 failing"      "$(grep -c 'mcp__claude-in-chrome' "$B/$SET" | tr -d ' ')/$(grep -cF "$B" "$B/$SET" | tr -d ' ')" 0/0
ok "the migration block names neither tool" \
   "$(sed -n '/^# 1d-i\./,/^if \[ ! -f "\$SL_SETTINGS" \]/p' "$INIT" | grep -cE '\b(jq|python3?)\b' | tr -d ' ')" 0

echo
echo "-- 7. one recogniser, shared by the stamp and migrate-bundle.sh's pin_target"
ok "the pinned form reads new"                 "$(sl_form "$SL_COMMAND")" new
ok "an absolute loopd pin reads old"           "$(sl_form 'bash /a/b/.claude/loopd-statusline.sh')" old
ok "an absolute ai-bridge pin reads old"       "$(sl_form 'bash /a/b/.claude/ai-bridge-statusline.sh')" old
ok "an unquoted path holding a space reads old" "$(sl_form 'bash /a b/c/.claude/loopd-statusline.sh')" old
ok "a human's own command is not loopd's"      "$(sl_form '/usr/local/bin/mine.sh')" ""
ok "…nor another shim, nor one with arguments" "$(sl_form 'bash /a/.claude/my-statusline.sh')$(sl_form 'bash /a/.claude/loopd-statusline.sh --x')" ""
for s in init-bundle.sh migrate-bundle.sh; do
  ok "$s sources lib/statusline-cmd.sh"        "$(grep -c 'lib/statusline-cmd\.sh"' "$REPO/plugin/scripts/$s" | tr -d ' ')" 1
done
ok "no script but the lib spells the shim pattern" \
   "$(grep -lF 'statusline\.sh$' "$REPO"/plugin/scripts/*.sh "$REPO"/plugin/scripts/lib/*.sh | sed 's#.*/##' | tr '\n' ' ')" "statusline-cmd.sh "
ok "pin_target decides by sl_form"             "$(sed -n '/^pin_target()/,/^}/p' "$REPO/plugin/scripts/migrate-bundle.sh" | grep -c 'sl_form' | tr -d ' ')" 1

echo
echo "-- 8. the order: the migration before refresh-seeds.sh --apply, so no CONFLICT"
mig="$(grep -n '^# 1d-i\.' "$INIT" | cut -d: -f1)"; app="$(grep -n 'refresh-seeds.sh" "$TARGET" --apply' "$INIT" | cut -d: -f1)"
ok "the migration comes first in the stamp"    "$([ -n "$mig" ] && [ -n "$app" ] && [ "$mig" -lt "$app" ] && echo yes || echo no)" yes
ok "…and a comment says so"                    "$(sed -n "${mig:-1}p" "$INIT" | grep -c 'BEFORE `refresh-seeds.sh --apply`' | tr -d ' ')" 1
OLDT="$TMP/tpl-old"; cp -R "$TPL" "$OLDT"
python3 - "$OLDT/plugin/seed/$SET" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace('"allow": [\n', '"allow": [\n      "mcp__claude-in-chrome__*",\n', 1))
PY
B="$TMP/b10"; mkdir -p "$B"; stamp "$B" "$OLDT/plugin/scripts/init-bundle.sh"
cp "$OLDT/plugin/seed/$SET" "$B/$SET"; cp "$OLDT/plugin/seed/$SET" "$B/.loopd/seed-base/$SET"
python3 - "$B/$SET" <<'PY'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace('"mcp__claude-in-chrome__*",\n', '"mcp__claude-in-chrome__*",\n      "Bash(mine)",\n', 1))
PY
( cd "$B" && git init -q -b main . && git add -A && git commit -qm init ) >/dev/null 2>&1
CONTROL="$(bash "$TPL/plugin/scripts/refresh-seeds.sh" "$B" 2>&1)"
ok "control: without the migration the merge would CONFLICT" "$(grep -c 'CONFLICT  .claude/settings.json' <<<"$CONTROL" | tr -d ' ')" 1
stamp "$B"
ok "the re-stamp reports no CONFLICT for settings.json" "$(grep -c 'CONFLICT  .claude/settings.json' "$TMP/out" | tr -d ' ')" 0
ok "…the edit next to the wildcard is kept, the wildcard gone" "$(allow "$B/$SET" | tr '\n' ' ')" "Bash(mine) Bash(pbcopy < tmp/copy/copy-1.txt) "

echo
echo "-- 9. no early-exit pipeline in the stamp's step 1d (loopd#830)"
ok "no printf/echo piped into a reader that quits" \
   "$(sed -n '/^# 1d\. THE STATUS LINE/,/^# THE settings.local.json EDITORS/p' "$INIT" | grep -cE '(printf|echo)[^|]*\|[^|]' | tr -d ' ')" 0
ok "…and the block reads strings through here-strings" \
   "$(sed -n '/^# 1d\. THE STATUS LINE/,/^# THE settings.local.json EDITORS/p' "$INIT" | grep -c '<<<' | tr -d ' ')" 2

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
