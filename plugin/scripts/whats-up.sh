#!/usr/bin/env bash
#
# whats-up.sh — print needs-you-block.sh's Needs-you block unchanged, then AWAITING.md's
# refresh age, the tick line, and end every output with one `working:` line. Reads that file's
# `Last refreshed:`, `tick-lock.sh status` and `agent-sessions.sh working` (the owner's ask,
# 2026-11-02: which agents are working, on which task), nothing else: no task document, no
# `git`, so it never becomes a second status view (docs/conventions.md #3). --verbose passes to
# needs-you-block.sh: each 🔀 merge or ⏸ held row's folded `  > ` notes print under it.
#
# Exit: 0 printed (`awaiting: false` or an absent file is off; never created here) · 2 not an
# instance root · 3 AWAITING.md unreadable or not a file. Backs /<plugin>:whats-up; verified by
# tests/whats-up.test.sh.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$here/bundle-paths.sh" || exit 2

# On EXIT, so no path that prints can end without it. Unknown is never `none`.
working_line() {
  local w
  if [ -z "${bundle:-}" ]; then echo "working: unknown — not an instance root"; return; fi
  w="$(bash "$here/agent-sessions.sh" working . </dev/null 2>/dev/null)" \
    || { echo "working: unknown — the session list could not be read"; return; }
  if [ -z "$w" ]; then echo "working: none"
  else echo "working: $(printf '%s\n' "$w" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"; fi
}
trap working_line EXIT

bundle=1
verbose=""; [ "${1:-}" != --verbose ] || verbose=--verbose
block="$(bash "$here/needs-you-block.sh" ${verbose:+"$verbose"})"; rc=$?
case "$rc" in
  0|1) ;;
  2) bundle=""; printf '%s\n' "$block"; exit 2 ;;
  4) printf '%s\n' "$block"; exit 0 ;;
  *) printf '%s\n' "$block"; exit "$rc" ;;
esac
f="$AB_AWAITING"

# The seed writes `Last refreshed: never (…)` mid-line; build-awaiting.sh writes an ISO line.
stamp="$(sed -n 's/.*Last refreshed:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$f" | head -1)"
stamp="${stamp%.}"
case "$stamp" in
  never)
    fresh="Never refreshed: no dispatch tick has changed anything since this file was created." ;;
  *)
    age="age unknown"
    e="$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$stamp" +%s 2>/dev/null || date -u -d "$stamp" +%s 2>/dev/null)"
    case "$e" in
      ''|*[!0-9]*) ;;
      *) d=$(( $(date -u +%s) - e ))
         if [ "$d" -lt 0 ]; then age="dated in the future — check the clock"; else age="$(( d / 60 )) min ago"; fi ;;
    esac
    fresh="Last refreshed ${stamp:-at an unknown time} ($age) — the last tick that changed something; an idle tick does not restamp it, so this age is not staleness." ;;
esac

if [ "$rc" -eq 1 ]; then
  printf '%s\n%s\n' "$block" "$fresh"
  exit 0
fi


# The seed writes `Last refreshed: never (…)` mid-line; build-awaiting.sh writes an ISO line.
stamp="$(sed -n 's/.*Last refreshed:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$f" | head -1)"
stamp="${stamp%.}"
case "$stamp" in
  never)
    fresh="Never refreshed: no dispatch tick has changed anything since this file was created." ;;
  *)
    age="age unknown"
    e="$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$stamp" +%s 2>/dev/null || date -u -d "$stamp" +%s 2>/dev/null)"
    case "$e" in
      ''|*[!0-9]*) ;;
      *) d=$(( $(date -u +%s) - e ))
         if [ "$d" -lt 0 ]; then age="dated in the future — check the clock"; else age="$(( d / 60 )) min ago"; fi ;;
    esac
    fresh="Last refreshed ${stamp:-at an unknown time} ($age) — the last tick that changed something; an idle tick does not restamp it, so this age is not staleness." ;;
esac

if [ "$rc" -eq 1 ]; then
  printf '%s\n%s\n' "$block" "$fresh"
  exit 0
fi

lock="$(bash "$here/tick-lock.sh" status --instance . 2>&1)"; rc=$?
case "$rc" in
  0) tick="No tick is in flight." ;;
  1) tick="A tick is in flight — this list may be about to change." ;;
  2) tick="No tick is known to be in flight; the lock needs a look: $(printf '%s\n' "$lock" | head -1)" ;;
  5) tick="No tick is in flight: the last one closed, and its lock waits for the reaper —$(printf '%s\n' "$lock" | sed -n 's/^ *Reap it with:/ run/p' | head -1)" ;;
  *) tick="Whether a tick is in flight is unknown: tick-lock.sh status could not answer (exit $rc): $(printf '%s\n' "$lock" | head -1)" ;;
esac

printf '%s\n' "$block"
echo
echo "$fresh"
echo "$tick"
echo "In-flight work and progress: /${PLUGIN_NAME}:board"
