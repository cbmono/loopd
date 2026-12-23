#!/usr/bin/env bash
# tick-idle.sh — the IDLE path after `tick-delta.sh check` exit 0, for dispatch-pass.sh and the tick's step 0.9:
# a fast-forward to origin when it is ahead by tick-ledger lines only (a union rebase when both sides are), session-sweep.sh, prune-state.sh --apply --offline, `tick-delta.sh record --idle`, a commit of the ledger file
# it names, a push when `origin` exists, then `tick-delta.sh record --keep-recorded`. A lock with no `session:` (a pass, no
# tick) also gets an `idle` ticks.tsv row with tokens 0. Releases nothing: the lock is the caller's. --pass (dispatch-pass.sh):
# no ledger line, no commit, and the fetch, sync and push only when HEAD is ahead of its upstream, unless the ledger window
# (this HEAD's and origin/<branch>'s) names another login and this one's newest `* TICK` line is older than
# ownerLiveMinutes/2 (absent 60) — then the tracked line as above.
#   tick-idle.sh [--instance DIR] [--tick-id ID] [--pass]
# Exit: 0 idle recorded · 1 a full tick is owed, nothing recorded (a `U` line, a rebase in progress, origin ahead
#       by more than ledger lines or neither fast-forwardable nor rebasable, or a sweep line `handed-off`, `stopped … stalled`, `escalated`, `redispatch`, `parked`) · 2 a step failed, nothing recorded
#       when it is the sweep (the sweep, `record --idle`, the commit, the push, `record`) · 3 usage. Clock: TICK_IDLE_NOW. Reasoning: dispatcher-in-code/task-001 (D7-D9), task-061 (D278-D282).
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3
. "$HERE/lib/tick-cost.sh" || exit 3
. "$HERE/lib/tick-ledger.sh" || exit 3
. "$HERE/lib/bounded-git.sh" || exit 3
. "$HERE/lib/union-merge.sh" || exit 3

inst="."; id=""; pass=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--tick-id) [ $# -ge 2 ] || { echo "tick-idle: $1 needs a value" >&2; exit 3; } ;;
  esac
  case "$1" in
    --instance) inst="$2"; shift 2 ;;
    --tick-id) id="$2"; shift 2 ;;
    --pass) pass=1; shift ;;
    *) echo "Usage: $(basename "$0") [--instance DIR] [--tick-id ID] [--pass]" >&2; exit 3 ;;
  esac
done
[ -d "$inst" ] || { echo "tick-idle: no such instance directory: $inst" >&2; exit 3; }
inst="$(cd "$inst" && pwd -P)"
fail() { echo "tick-idle: $1" >&2; exit 2; }
full() { echo "full tick owed: $1"; exit 1; }
union_rebase() { # <upstream> — this clone's ledger-only commits onto the other clone's, the logs a union of lines
  local attrs rc=0
  tick_ledger_only "$inst" HEAD "$1" || return 1
  attrs="$(mktemp "${TMPDIR:-/tmp}/tick-idle-attrs.XXXXXX")" || return 1
  union_attrs "$attrs" && bounded_git 20 -c core.attributesFile="$attrs" -c merge.renames=false rebase --no-autostash --quiet "$1" >/dev/null 2>&1 || rc=1
  rm -f "$attrs"
  [ "$rc" = 0 ] || git -C "$inst" rebase --abort >/dev/null 2>&1
  return "$rc"
}

heartbeat_due() {
  local now mins me cut window
  now="${TICK_IDLE_NOW:-$(date -u +%s)}"
  mins="$(sed -n 's/.*"ownerLiveMinutes"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$inst/instance.config.json" 2>/dev/null | head -n1)"
  cut="$(date -u -r $((now - ${mins:-60} * 30)) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$((now - ${mins:-60} * 30))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  window="$(tick_ledger_read "$inst")" || return 0
  [ -z "$br" ] || window+=$'\n'"$(tick_ledger_read "$inst" --at "refs/remotes/origin/$br" 2>/dev/null)"
  grep -qE '^\* TICK [^ ]+ by [^<]' <<<"$window" || return 1
  me="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"
  awk -v me="$(printf '%s' "$me" | tr '[:upper:]' '[:lower:]')" -v cut="$cut" '
    /^\* TICK / && $4 == "by" && $5 != "<unknown>" { w = tolower($5); if (w != me) other = 1; else if ($3 >= cut) recent = 1 }
    END { exit !(other && !recent) }' <<<"$window"
}
br="$(git -C "$inst" symbolic-ref --quiet --short HEAD 2>/dev/null)"
beat=0; ahead=0
[ "$pass" = 0 ] || ! heartbeat_due || beat=1
[ "$(git -C "$inst" rev-list --count '@{upstream}..HEAD' 2>/dev/null || echo 0)" -eq 0 ] || ahead=1

st="$(git -C "$inst" status --porcelain --untracked-files=no 2>/dev/null)" || full "git status unreadable"
grep -qE '^(U.|.U|AA|DD) ' <<<"$st" && full "a conflicted path in the bundle"
for d in rebase-merge rebase-apply; do
  [ -d "$(git -C "$inst" rev-parse --path-format=absolute --git-path "$d" 2>/dev/null)" ] && full "a rebase in progress"
done
if { [ "$pass" = 0 ] || [ "$beat" = 1 ] || [ "$ahead" = 1 ]; } && [ -n "$br" ] \
   && bounded_git 20 fetch --quiet origin "$br" >/dev/null 2>&1 \
   && ! git -C "$inst" merge-base --is-ancestor "origin/$br" HEAD 2>/dev/null; then
  tick_ledger_only "$inst" "origin/$br" || full "origin is ahead by more than tick-ledger lines"
  git -C "$inst" merge --ff-only --quiet "origin/$br" >/dev/null 2>&1 || union_rebase "origin/$br" \
    || full "origin's ledger lines do not fast-forward or rebase onto this HEAD"
fi

err="$(mktemp "${TMPDIR:-/tmp}/tick-idle.XXXXXX")" || fail "mktemp failed"
trap 'rm -f "$err"' EXIT
swept="$(bash "$HERE/session-sweep.sh" "$inst" 2>"$err")" || fail "session-sweep.sh exited $? — $(head -n1 "$err")"
[ -z "$swept" ] || printf '%s\n' "$swept"
grep -qE '^(handed-off |escalated |redispatch |parked |stopped .* (stalled|blocked))' <<<"$swept" && full "the sweep edited a task"
bash "$HERE/prune-state.sh" "$inst" --apply --offline >/dev/null 2>&1
cost() { grep -q '^session:' "$inst/$AB_LOCK" 2>/dev/null || [ -z "$id" ] || record_cost "$inst" "$id" 0 0 0 idle; }

if [ "$pass" = 1 ] && [ "$beat" = 0 ]; then
  cost
  if [ "$ahead" = 1 ] && git -C "$inst" remote get-url origin >/dev/null 2>&1; then
    git -C "$inst" push --quiet origin HEAD >/dev/null 2>&1 || fail "the push of HEAD was rejected — the fingerprint is not recorded"
  fi
  bash "$HERE/tick-delta.sh" record --instance "$inst" --keep-recorded >/dev/null 2>&1 || fail "tick-delta.sh record failed"
  echo "idle: $(date -u +%Y-%m-%dT%H:%M:%SZ) — pass, recorded in $AB_TICK_COST/ticks.tsv"
  exit 0
fi

args=(record --instance "$inst" --idle)
[ -n "$id" ] && args+=(--tick-id "$id")
idle() {
  local a=("${args[@]}"); [ -z "$1" ] || a+=(--swept "$1")
  out="$(bash "$HERE/tick-delta.sh" "${a[@]}" 2>&1)"
}
joined() { paste -sd ';' - | sed 's/;/; /g'; }
idle "$(printf '%s' "$swept" | joined)"; rc=$?
if [ "$rc" -eq 1 ] && [ -n "$swept" ]; then
  idle "$(sed -nE 's/^(stopped [^ ]+ \([^)]*\) [a-z]+).*/\1/p' <<<"$swept" | joined)"; rc=$?
fi
[ "$rc" -eq 0 ] || fail "record --idle exited $rc: $out"
file="${out##* — commit }"
[ "$file" != "$out" ] && [ -n "$file" ] || fail "record --idle named no ledger file: $out"
cost

( cd "$inst" && bash "$HERE/commit-as.sh" project-manager "chore: idle tick${id:+ $id} (tick-idle)" --stage -- "$file" ) >/dev/null 2>&1 \
  || fail "could not commit $file — commit it by name"
if git -C "$inst" remote get-url origin >/dev/null 2>&1; then
  git -C "$inst" push --quiet origin HEAD >/dev/null 2>&1 || fail "the push of $file was rejected — the fingerprint is not recorded"
fi
bash "$HERE/tick-delta.sh" record --instance "$inst" --keep-recorded >/dev/null 2>&1 || fail "tick-delta.sh record failed"
echo "$out"
exit 0
