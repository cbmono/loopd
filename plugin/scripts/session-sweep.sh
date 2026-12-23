#!/usr/bin/env bash
# session-sweep.sh — stop what `agent-sessions.sh stop-ids` selects in this bundle, oldest
# first, at most 20 a run, each id resolving back to itself through `full`; a `busy` one goes
# through `session-handoff.sh --busy`, a stopped `stalled` one through `stall-counter.sh`, a
# `prompt` one through `session-handoff.sh --prompt` (a QA session: stopped, its call recorded),
# a `blocked` one only on `recorded`'s `unrecorded … check-dispatch=1|4|5`, noted `blocked stop
# <uuid> · unrecorded` and counted by those notes.
#   session-sweep.sh <bundle-root>  -> `stopped <short> (<age>) <class>` | `handed-off …` |
#     `stop-failed <short>` | `deferred <short> (<age>) <class>` | `escalated <short> (<age>) stalled|blocked`
#     | `count-failed <short>` (stopped, but its stall count, note or hand-off was not written)
#     | `redispatch <short> <id>` | `parked Q<n> <short> <id>`
#
# Another owner's task (`owner-gate.sh --write` exit 1) still has its session stopped, with no
# hand-off and no stall count: those write its task document. A `prompt` or `blocked` one is left alone, as
# is a `prompt` one under another profile: its `claude attach` row stays. The current profile is swept
# first, then each other profile this clone recorded (`agent-sessions.sh remember`), under it.
# Exit 0 swept (a refused stop included — never retried this run) · 2 the selection is
# unknown: nothing stopped, or (no row carries a pid here) only `blocked` ones · 3 usage. Reasoning: docs/pm-design.md#step-5.
# Verified by tests/dead-session-sweep.test.sh, tests/session-sweep-bounds.test.sh,
# tests/prompt-stall.test.sh and tests/blocked-session-stop.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
SESS="$HERE/agent-sessions.sh"; MAX=20
[ $# -eq 1 ] && [ -d "$1" ] || { echo "Usage: $(basename "$0") <bundle-root>" >&2; exit 3; }

root="$(cd "$1" && pwd -P)"
plim="$(bash "$HERE/resolve-config.sh" --instance "$root" maxPromptMinutes 2>/dev/null)"
case "$plim" in ''|null) plim=15 ;; *[!0-9]*) plim=0 ;; esac
ptmp="$(mktemp -d)" || exit 2; trap 'rm -rf "$ptmp"' EXIT
cur="$(bash "$SESS" profile 2>/dev/null)"
writes() { # <task|-> -> 0 unless owner-gate.sh refuses this clone a write to its task document
  case "$1" in ''|-) return 0 ;; esac
  bash "$HERE/owner-gate.sh" --instance "$root" --offline --write "$1" >/dev/null 2>&1
}

n=0
sweep() { # [--profile <dir>]
  local ids tried=() t sid short age cls task head out after rc part=0
  ids="$(bash "$SESS" "$@" stop-ids "$root" 2>/dev/null)"
  case $? in 0) ;; 3) part=3 ;; *) return 2 ;; esac
  while read -r sid short age cls task; do
    [ -n "$sid" ] || continue
    [ "$n" -lt "$MAX" ] || { echo "deferred $short ($age) $cls"; continue; }
    [ "$(bash "$SESS" "$@" full "$short" 2>/dev/null)" = "$sid" ] || continue
    if [ "$cls" = prompt ]; then
      task="${task% *}"; [ $# -eq 0 ] && writes "$task" || continue
      pp="$(bash "$SESS" profile-of "$root" "$sid" 2>/dev/null)" || continue
      [ -z "$pp" ] || [ "$(cd "$pp" 2>/dev/null && pwd -P)" = "$cur" ] || continue
    fi
    if [ "$cls" = blocked ]; then
      writes "$task" || continue
      case "$(bash "$SESS" "$@" recorded "$sid" "$task" 2>/dev/null </dev/null)" in
        "unrecorded $sid check-dispatch="[145]) ;; *) continue ;;
      esac
    fi
    n=$((n + 1)); head=-
    [ "$cls" = stalled ] && { head="${task##* }"; task="${task% *}"; }
    if [ "$cls" = prompt ] && [ "$task" = - ]; then
      head="$(bash "$SESS" prompt-stall "$sid" --limit "$plim" --record "$ptmp" 2>/dev/null)" || continue
      head="${head##* }"
      if bash "$SESS" stop "$short" --instance "$root" >/dev/null 2>&1 </dev/null; then tried+=("$sid $short $age $cls $head $task")
      else echo "stop-failed $short"; fi
    elif [ "$cls" = prompt ]; then
      out="$(bash "$HERE/session-handoff.sh" --prompt "$task" 2>/dev/null </dev/null)"
      case $? in 0) echo "$out" ;; 1) ;; 3) echo "stop-failed $short" ;; *) echo "count-failed $short" ;; esac
    elif [ "$cls" = busy ] && writes "$task"; then
      out="$(bash "$HERE/session-handoff.sh" --busy "$task" 2>/dev/null </dev/null)" && echo "$out" \
        || echo "stop-failed $short"
    elif bash "$SESS" "$@" stop "$short" --instance "$root" >/dev/null 2>&1 </dev/null; then tried+=("$sid $short $age $cls $head $task")
    else echo "stop-failed $short"; fi
  done <<<"$ids"
  [ ${#tried[@]} -gt 0 ] || return $part

  # A stop landed when the row no longer qualifies and holds no live pid.
  after="$(bash "$SESS" "$@" stop-ids "$root" 2>/dev/null)"; rc=$?
  for t in "${tried[@]}"; do
    read -r sid short age cls head task <<<"$t"
    if [ $rc -ne 0 ] && [ $rc -ne 3 ]; then echo "stopped $short ($age) $cls unverified"
    elif grep -q "^$sid " <<<"$after" || bash "$SESS" "$@" row "$sid" 2>/dev/null | bash "$SESS" alive -; then
      echo "stop-failed $short"; continue
    else echo "stopped $short ($age) $cls"; fi
    [ "$cls" = prompt ] && { mkdir -p "$root/$AB_PROMPTS" && { [ -f "$root/$AB_PROMPTS/.gitignore" ] || printf '*\n' > "$root/$AB_PROMPTS/.gitignore"; }
      mv -f "$ptmp/$head.txt" "$root/$AB_PROMPTS/$head.txt"; continue; }
    case "$cls" in stalled|blocked) writes "$task" || continue ;; *) continue ;; esac
    if [ "$cls" = blocked ]; then
      by=(--count-notes "blocked stop")
      bash "$HERE/stall-counter.sh" record "$task" --blocker "blocked unrecorded" "${by[@]}" \
        --note "* $(date -u +%Y-%m-%dT%H:%M:%SZ) blocked stop $sid · unrecorded" >/dev/null 2>&1 </dev/null
    else
      by=()
      bash "$HERE/stall-counter.sh" record "$task" --blocker "pr head still $head" \
        --note "* $(date -u +%Y-%m-%dT%H:%M:%SZ) stalled stop $sid · pr head still $head" >/dev/null 2>&1 </dev/null
    fi
    case $? in
      0) ;;
      1) bash "$HERE/stall-counter.sh" escalate "$task" ${by[@]+"${by[@]}"} >/dev/null 2>&1 </dev/null \
           && echo "escalated $short ($age) $cls" || echo "count-failed $short" ;;
      *) echo "count-failed $short" ;;
    esac
  done
  return $part
}

nopid="session-sweep: no row carries a pid — only \`blocked\` swept, every other class unknown"
sweep; case $? in
  0) unk=0 ;;
  3) unk=1; echo "$nopid" >&2 ;;
  *) echo "session-sweep: cannot read this bundle's sessions — nothing stopped" >&2; exit 2 ;;
esac
while IFS= read -r p; do
  [ -n "$p" ] || continue
  sweep --profile "$p"; case $? in
    0) ;; 3) echo "$nopid under $p" >&2 ;;
    *) echo "session-sweep: cannot read the sessions under $p — none stopped there" >&2 ;;
  esac
done <<<"$(bash "$SESS" profiles "$root" 2>/dev/null)"
exit $((unk * 2))
