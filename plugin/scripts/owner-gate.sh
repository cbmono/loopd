#!/usr/bin/env bash
# owner-gate.sh — whose a task or project is for the whole tick: `mine`, `theirs-live` or `theirs-absent`.
#   owner-gate.sh [--instance DIR] [--offline] <task or project path>...
# Prints `<verdict>\t<owner|->\t<path>` per path. task-owner.sh resolves: its exit 0 is `mine`, 2 is `theirs-live`.
# Another owner is live while the tick ledger at origin/<branch>, read after a bounded fetch, holds an open entry
# by that login with no close, or any `* TICK <ts> by <login>` line newer than the tracked `ownerLiveMinutes`
# (absent ⇒ 60). No origin, a failed fetch, an unreadable ledger or `--offline` (no fetch) reads `theirs-live`.
# It never clears dispatch: that stays task-owner.sh exit 0. Clock: OWNER_GATE_NOW (epoch), else the UTC clock.
# Exit: 0 every path answered · 2 usage, not an instance root, or a clock that is not an epoch.
# Reasoning: shared-bundle-two-clone-defects/task-004 (Q2, Q3, Q8, Q11).
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-ledger.sh" || exit 2
. "$HERE/lib/bounded-git.sh" || exit 2

usage() { echo "Usage: $(basename "$0") [--instance DIR] [--offline] <task or project path>..." >&2; exit 2; }
inst="."; offline=0; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --offline) offline=1; shift ;;
    -*) usage ;;
    *) paths+=("$1"); shift ;;
  esac
done
[ "${#paths[@]}" -gt 0 ] || usage
inst="$(cd "$inst" 2>/dev/null && pwd -P)" && ab_is_bundle "$inst" || { echo "owner-gate: not an instance root" >&2; exit 2; }
cd "$inst" || exit 2

now="${OWNER_GATE_NOW:-$(date -u +%s)}"
case "$now" in ''|*[!0-9]*) echo "owner-gate: OWNER_GATE_NOW is not an epoch: $now" >&2; exit 2 ;; esac
mins="$(sed -n 's/.*"ownerLiveMinutes"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' instance.config.json 2>/dev/null | head -n1)"
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; }
cut="$(iso $((now - ${mins:-60} * 60)))"

ledger=""; read_rc=""
origin_ledger() {
  [ -z "$read_rc" ] || return "$read_rc"
  local br
  read_rc=1
  [ "$offline" = 0 ] || return 1
  [ -n "$cut" ] && br="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 1
  bounded_git 20 fetch --quiet origin "$br" >/dev/null 2>&1 || return 1
  ledger="$(TICK_LEDGER_NOW="$(iso "$now")" tick_ledger_read "$inst" --at "refs/remotes/origin/$br")" || return 1
  read_rc=0
}

known=""
live() { # <login>
  local who
  who="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$known" in *"|$who=live|"*) return 0 ;; *"|$who=absent|"*) return 1 ;; esac
  if origin_ledger && ! printf '%s\n' "$ledger" | awk -v who="$who" -v cut="$cut" '
      /^\* TICK / && $4 == "by" && tolower($5) == who {
        if ($3 >= cut) recent = 1
        o = index($0, " open: "); c = index($0, " close: ")
        if (c > 0 && (o == 0 || c < o)) closed[$3] = 1; else if (o > 0) opened[$3] = 1
      }
      END { for (t in opened) if (!(t in closed)) recent = 1; exit !recent }'; then
    known="$known|$who=absent|"; return 1
  fi
  known="$known|$who=live|"
}

for p in "${paths[@]}"; do
  out="$(bash "$HERE/task-owner.sh" "$p" 2>/dev/null)"; rc=$?
  owner="$(printf '%s\n' "$out" | sed -n '1s/^owner: //p')"
  case "$rc" in
    0) verdict=mine ;;
    1) verdict=theirs-live
       if [ -n "$owner" ] && [ "$owner" != - ]; then live "$owner" || verdict=theirs-absent; fi ;;
    *) verdict=theirs-live; owner=- ;;
  esac
  printf '%s\t%s\t%s\n' "$verdict" "${owner:--}" "$p"
done
exit 0
