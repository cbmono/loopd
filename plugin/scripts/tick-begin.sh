#!/usr/bin/env bash
# tick-begin.sh — the spawned tick's steps 0-0.9 in order: conflict check, pull or defer, tick-lock.sh acquire, the
# deferred pull through a stash, ledger-fold.sh heal, unclosed-entry hold, tick-delta.sh check (IDLE runs tick-idle.sh), the open line.
#   tick-begin.sh [--tick-id ID] [--gap GAP] [--summary TEXT] [--dry-run] [--instance DIR]
# Prints `pull: …`, the acquire's and heal's lines, a `stash:` line per entry left behind, check's first line, on 7 and
# 8 `unpushed: …` when HEAD is ahead of its upstream, and on 0 `opened: <ts> — <ledger file>`.
# Exit: 0 full tick, entry opened · 1-4 tick-lock.sh acquire's 1-4 (held · unattributable · unwritable · no
#       lock, a resume), nothing written · 5 a conflict or a rebase in progress, nothing written, no lock taken
#       6 an earlier entry is still open, nothing written · 7 IDLE, recorded by tick-idle.sh: its line is the
#       report · 8 a step failed, the `tick-begin:` line names it · 9 usage. --dry-run walks on an IDLE check.
# Reasoning: loopd-orchestration-cost-and-consistency/task-006.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 9
. "$HERE/lib/tick-ledger.sh" || exit 9
. "$HERE/lib/sync-report.sh" || exit 9

inst="."; id=""; gap=""; summary=""; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--tick-id|--gap|--summary) [ $# -ge 2 ] || { echo "tick-begin: $1 needs a value" >&2; exit 9; } ;;
  esac
  case "$1" in
    --instance) inst="$2"; shift 2 ;;
    --tick-id) id="$2"; shift 2 ;;
    --gap) gap="$2"; shift 2 ;;
    --summary) summary="$2"; shift 2 ;;
    --dry-run) dry=1; shift ;;
    *) sed -n '4p' "$0" | sed 's/^# *//' >&2; exit 9 ;;
  esac
done
[ -d "$inst" ] || { echo "tick-begin: no such instance directory: $inst" >&2; exit 9; }
inst="$(cd "$inst" && pwd -P)"
case "$id" in *[!A-Za-z0-9._-]*) echo "tick-begin: --tick-id takes a minted id" >&2; exit 9 ;; esac
[ "$gap" != once ] || gap=""
summary="$(printf '%s' "$summary" | tr '\n\t' '  ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//')"
case "$summary" in
  *"* TICK"*|*"open:"*|*"close:"*|*"~/"*|tick-[0-9]*) echo "tick-begin: the summary carries ledger grammar, a home path or a tick id" >&2; exit 9 ;;
esac
fail() { echo "tick-begin: $1"; unpushed_line "$inst"; exit 8; }

conflicted() {
  local st d
  st="$(git -C "$inst" status --porcelain --untracked-files=no 2>/dev/null)" || { echo "git status unreadable"; return 0; }
  grep -E '^(U.|.U|AA|DD) ' <<<"$st" | cut -c4- | sed 's/^/conflict: /'
  grep -qE '^(U.|.U|AA|DD) ' <<<"$st" && return 0
  for d in rebase-merge rebase-apply; do
    [ -d "$(git -C "$inst" rev-parse --path-format=absolute --git-path "$d" 2>/dev/null)" ] && { echo "a rebase is in progress"; return 0; }
  done
  return 1
}
stop() { echo "stop: $1 — nothing changed, no lock taken"; exit 5; }

why="$(conflicted)" && { printf '%s\n' "$why"; stop "the tree is conflicted on entry"; }
deferred=0; held=0
if git -C "$inst" remote get-url origin >/dev/null 2>&1; then
  if [ -n "$(git -C "$inst" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo "pull: deferred — the tracked tree is dirty"; deferred=1
  else
    branch="$(git -C "$inst" symbolic-ref --short HEAD 2>/dev/null)" || stop "HEAD is detached"
    out="$(bash "$HERE/ledger-fold.sh" pull "$inst" origin "$branch" 2>&1)"; rc=$?
    case "$rc" in
      0) echo "pull: synced"; [ -z "$out" ] || printf '%s\n' "$out" ;;
      4) echo "pull: deferred — the pull refused before rebasing"; printf '%s\n' "$out" | sed 's/^/  /' ;;
      *) printf '%s\n' "$out"; stop "the pull stopped (ledger-fold.sh exit $rc)" ;;
    esac
    if why="$(conflicted)"; then
      printf '%s\n' "$why"
      for d in rebase-merge rebase-apply; do
        [ -d "$(git -C "$inst" rev-parse --path-format=absolute --git-path "$d" 2>/dev/null)" ] || continue
        git -C "$inst" rebase --abort >/dev/null 2>&1 && echo "the pull's rebase is aborted" || echo "tick-begin: git rebase --abort failed"
        break
      done
      stop "the tree is conflicted after the pull"
    fi
  fi
fi

if [ -f "$HERE/tick-lock.sh" ]; then
  out="$(bash "$HERE/tick-lock.sh" acquire --instance "$inst" --as tick --agent project-manager ${id:+--claimant "$id"} 2>&1)"; rc=$?
  [ -z "$out" ] || printf '%s\n' "$out"
  case "$rc" in 0) held=1 ;; 1|2|3|4) exit "$rc" ;; *) fail "tick-lock.sh acquire exited $rc" ;; esac
else
  echo "TICK LOCK: absent — re-stamp this instance"
fi

if [ "$deferred" -eq 1 ] && [ "$held" -eq 1 ] && branch="$(git -C "$inst" symbolic-ref --short HEAD 2>/dev/null)"; then
  out="$(bash "$HERE/ledger-fold.sh" pull "$inst" origin "$branch" --stash 2>&1)"; rc=$?
  case "$rc" in
    0) echo "pull: synced — deferred until the lock was held" ;;
    5) echo "pull: synced — the uncommitted edits were not restored" ;;
    *) echo "pull: still deferred (ledger-fold.sh exit $rc)" ;;
  esac
  [ -z "$out" ] || printf '%s\n' "$out" | sed 's/^/  /'
  why="$(conflicted)" && { printf '%s\n' "$why"; fail "the tree is conflicted after the deferred pull"; }
fi
stash_left "$inst"

out="$(bash "$HERE/ledger-fold.sh" heal "$inst" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then echo "heal: exit $rc — $(printf '%s' "$out" | tail -n1)"; elif [ -n "$out" ]; then printf '%s\n' "$out"; fi

files="$(tick_ledger_files "$inst")" || fail "could not read the tick ledger"
if [ -n "$files" ]; then
  LEDGER=(); while IFS= read -r f; do LEDGER+=("$f"); done <<<"$files"
  open="$(awk '/^\* TICK / { o = index($0, " open: "); c = index($0, " close: ")
      if (c > 0 && (o == 0 || c < o)) closed[$3] = 1; else if (o > 0) line[$3] = $0 }
    END { for (t in line) if (!(t in closed)) print line[t] }' "${LEDGER[@]}")" || fail "could not read the tick ledger"
  if [ -n "$open" ]; then
    printf '%s\n' "$open" | sed 's/^/open entry: /'
    echo "hold: an earlier tick entry is still open — orient, report, dispatch nothing"
    exit 6
  fi
fi

if [ -f "$HERE/tick-delta.sh" ]; then
  out="$(bash "$HERE/tick-delta.sh" check --instance "$inst" ${gap:+--gap "$gap"} 2>&1)"; crc=$?
  first="$(head -n1 <<<"$out")"
  [ -z "$first" ] || printf '%s\n' "$first"
  if [ "$crc" -eq 0 ] && [ "$dry" -eq 0 ]; then
    out="$(bash "$HERE/tick-idle.sh" --instance "$inst" ${id:+--tick-id "$id"} 2>&1)"; rc=$?
    case "$rc" in
      0) printf '%s\n' "$out"; unpushed_line "$inst"; exit 7 ;;
      1) printf '%s\n' "$out" ;;
      *) fail "the idle path failed — $(printf '%s' "$out" | tail -n1)" ;;
    esac
  fi
  check="check rc=$crc"
else
  echo "TICK DELTA: absent — re-stamp this instance"; check="no check"
fi

ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
target="$(tick_ledger_target "$inst" "$ts")" && tick_ledger_ensure "$inst" "$target" || fail "no tick ledger to write under $inst"
by="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"
line="* TICK $ts by ${by:-<unknown>} open:${id:+ $id ·} ${summary:-full walk after $check}"
printf '%s\n' "$line" >> "$inst/$target" || fail "cannot append to $target"
echo "opened: $ts — $target"
exit 0
