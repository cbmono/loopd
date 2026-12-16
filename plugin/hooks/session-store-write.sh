#!/usr/bin/env bash
#
# session-store-write.sh — PreToolUse hook (Bash|Write|Edit). Under a Claude config directory's
# projects/, symlinks resolved, refuses a write outside projects/<slug>/memory/, and any Bash
# command naming a path in a tool-results/ directory, reads included: each raises a permission
# prompt that leaves a headless session blocked. Bash paths come from
# scripts/lib/bash-targets.awk; one built at run time or inside another language's code is not
# seen. Silent, exit 0, outside a bundle session or a worktree link-repos.sh marked, and on any
# plumbing failure. Test: tests/session-store-write.test.sh.
set -u
unset CDPATH

root="$(cd "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)" || exit 0
if [ ! -f "$root/instance.config.json" ]; then
  [ -f "$root/.git" ] || exit 0
  gd=""; IFS= read -r gd < "$root/.git" 2>/dev/null || exit 0
  gd="${gd#gitdir:}"; gd="${gd# }"
  case "$gd" in "") exit 0 ;; /*) ;; *) gd="$root/$gd" ;; esac
  common="$gd"; c=""
  [ -f "$gd/commondir" ] && IFS= read -r c < "$gd/commondir" 2>/dev/null
  case "$c" in "") ;; /*) common="$c" ;; *) common="$gd/$c" ;; esac
  b=""; IFS= read -r b 2>/dev/null < "$common/loopd-bundle" || exit 0
  [ -n "$b" ] && [ -f "$b/instance.config.json" ] || exit 0
  root="$(cd "$b" 2>/dev/null && pwd -P)" || exit 0
fi

command -v jq >/dev/null 2>&1 || exit 0
fields="$(jq -r '(.tool_name // ""), (.cwd // ""), (.tool_input.file_path // ""), (.tool_input.command // "")' 2>/dev/null)" || exit 0
{ IFS= read -r tool; IFS= read -r cwd; IFS= read -r file; } <<<"$fields"
[ -n "$cwd" ] || cwd="$PWD"
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

_self="${BASH_SOURCE[0]:-$0}"; case "$_self" in /*) ;; *) _self="$PWD/$_self" ;; esac
BASH_TARGETS="${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/scripts/lib/bash-targets.awk"

# The kernel resolves `..` after a symlink, so each component is resolved in turn.
real() { # <absolute path, existing or not>
  local rest="$1" out="" seg link hops=0
  while [ -n "$rest" ]; do
    seg="${rest%%/*}"
    case "$rest" in */*) rest="${rest#*/}" ;; *) rest="" ;; esac
    case "$seg" in ""|.) continue ;; ..) out="${out%/*}"; continue ;; esac
    if [ -L "$out/$seg" ] && [ "$hops" -lt 40 ] && link="$(readlink "$out/$seg")"; then
      hops=$((hops + 1)); case "$link" in /*) out="" ;; esac
      rest="$link/$rest"
    else out="$out/$seg"; fi
  done
  printf '%s' "${out:-/}"
}

case "$tool" in
  Write|Edit)
    case "$file" in "") exit 0 ;; /*) ;; "~/"*) file="$HOME/${file#\~/}" ;; *) file="$cwd/$file" ;; esac
    targets="$(printf 'w\t%s\t%s' "$tool" "$file")" ;;
  Bash)
    [ -r "$BASH_TARGETS" ] || { echo "session-store-write: $BASH_TARGETS not found — Bash commands are NOT checked in this session" >&2; exit 0; }
    targets="$(printf '%s\n' "$fields" | sed 1,3d \
      | LC_ALL=C D="$cwd" H="$HOME" C="$config" NAMES=1 awk -f "$BASH_TARGETS" 2>/dev/null | awk '!seen[$0]++')" ;;
  *) exit 0 ;;
esac
[ -n "$targets" ] || exit 0

own="$(real "$config/projects")"; default="$(real "$HOME/.claude/projects")"
hit=""; spill=0; write=0
while IFS="$(printf '\t')" read -r kind _ t; do
  [ "$kind" != i ] || continue
  p="$(real "$t")"
  for s in "$own" "$default"; do
    case "$p/" in "$s"/*) ;; *) continue ;; esac
    rel="${p#"$s"}"; rel="${rel#/}"
    case "${rel#*/}/" in memory/*) case "$rel" in */*) continue ;; esac ;; esac
    case "/$rel/" in */tool-results/*) spill=1 ;; *) [ "$kind" != n ] || continue ;; esac
    [ "$kind" = n ] || write=1
    hit="${hit:-$p}"
  done
done <<<"$targets"
[ -n "$hit" ] || exit 0

shown="$(printf '%s' "$hit" | tr -d '\000-\037')"
say="loopd session-store-write: \`$shown\` is under a Claude config directory's \`projects/\`, which the harness owns (transcripts, spilled tool results). This call raises a permission prompt nobody answers in a headless session."
[ "$spill" = 0 ] || say="$say Never run a second command over a spilled tool-result file: narrow the first command, or use the Read tool."
[ "$write" = 0 ] || say="$say Copy what you need to \`$root/tmp/\` and work on that copy$([ "$spill" = 0 ] || printf ': Read the file, then Write there'). \`projects/<slug>/memory/\` stays writable."
jq -cn --arg r "$say" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
exit 0
