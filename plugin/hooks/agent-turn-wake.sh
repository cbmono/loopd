#!/usr/bin/env bash
#
# agent-turn-wake.sh — Stop hook (loopd PLUGIN). In a linked worktree whose `<common dir>/loopd-bundle`
# names a bundle, a `Stop` turn end of the session an `in-progress` task records as `session:` runs
# `tick-wanted.sh touch --by agent-turn`, so the loop session's next pass starts a tick sooner.
# Writes nothing on any other event (`StopFailure` is a turn that ended on an error), for any other
# session, at a bundle root or outside a marked worktree. Silent; always exit 0.
# Reasoning: dispatcher-in-code D11, D13.
set -uo pipefail
unset CDPATH

payload="$(cat 2>/dev/null)" || exit 0
command -v jq >/dev/null 2>&1 || exit 0
dir="$(cd -P -- "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)" || exit 0
[ ! -f "$dir/instance.config.json" ] && [ -f "$dir/.git" ] || exit 0
read -r ev sid < <(printf '%s' "$payload" | jq -r '"\(.hook_event_name // "") \(.session_id // "")"' 2>/dev/null) || exit 0
[ "$ev" = Stop ] && [ -n "${sid:-}" ] || exit 0

gd=""; IFS= read -r gd < "$dir/.git" 2>/dev/null || gd=""
gd="${gd#gitdir:}"; gd="${gd# }"
case "$gd" in ""|/*) ;; *) gd="$dir/$gd" ;; esac
cd_="$gd"
if [ -n "$gd" ] && [ -f "$gd/commondir" ]; then
  c=""; IFS= read -r c < "$gd/commondir" 2>/dev/null || c=""
  case "$c" in "") ;; /*) cd_="$c" ;; *) cd_="$gd/$c" ;; esac
fi
b=""; [ -n "$cd_" ] && [ -f "$cd_/loopd-bundle" ] && { IFS= read -r b < "$cd_/loopd-bundle" 2>/dev/null || b=""; }
[ -n "$b" ] || exit 0
b="$(cd -P -- "$b" 2>/dev/null && pwd -P)" && [ -f "$b/instance.config.json" ] || exit 0

set -- "$b"/projects/*/tasks/*.md
[ -e "$1" ] || exit 0
awk -v sid="$sid" '
  FNR == 1 { fm = 0; st = ""; se = ""; if ($0 == "---") { fm = 1; next } }
  fm && $0 == "---" { fm = 0; if (st == "in-progress" && se == sid) { hit = 1; exit } next }
  function val(s) { sub(/^[a-z_]+:[[:space:]]*/, "", s); sub(/[[:space:]]+#.*$/, "", s); gsub(/["\047\r ]/, "", s); return s }
  fm && /^status:/ { st = val($0) }
  fm && /^session:/ { se = val($0) }
  END { exit !hit }' "$@" 2>/dev/null || exit 0

bash "$(dirname "$0")/../scripts/tick-wanted.sh" touch --instance "$b" --by agent-turn >/dev/null 2>&1
exit 0
