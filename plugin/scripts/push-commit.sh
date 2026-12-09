#!/usr/bin/env bash
#
# push-commit.sh — push the commit just made in <dir>'s work tree: fetch, pull only when the upstream moved
# (ledger-fold.sh pull --stash, which sets uncommitted tracked edits aside and restores them; under a live tick
# nothing is stashed), push, and after a rejected push the same once more. Never forces, never aborts a rebase it did not start.
#
#   Usage: push-commit.sh <dir>
#
# Exit: 0 pushed · 2 usage, or not a work tree · 3 no upstream, nothing pushed, silent
#       4 committed locally, not pushed — stderr: `unpushed: <n> commit(s) ahead of <upstream>`, then one line saying why
# Reasoning: simple-board/task-007, shared-bundle-two-clone-defects/task-002.
set -uo pipefail
unset CDPATH

[ $# -eq 1 ] || { sed -n '7p' "$0" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/lib/tick-running.sh" || exit 2
. "$HERE/lib/sync-report.sh" || exit 2
root="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" && cd "$root" || { echo "push-commit: not a git work tree: $1" >&2; exit 2; }
local_only() { unpushed_line . >&2; echo "committed locally; $*" >&2; exit 4; }
in_rebase() { [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; }
# Before @{u}: a rebase detaches HEAD, and a detached HEAD has no upstream to report.
in_rebase && local_only "a rebase is already in progress, so nothing pulled or pushed"
git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 || exit 3
branch="$(git symbolic-ref --short HEAD)"

live_tick() {
  local c
  while IFS= read -r c; do
    tick_running "$root/$(dirname "$c")"; [ $? -ne 1 ] || return 0
  done <<<"$(git ls-files -- instance.config.json '*/instance.config.json')"
  return 1
}
sync() {
  local stash=--stash err
  git fetch --quiet >/dev/null 2>&1 || local_only "the fetch failed, so nothing was pushed — push by hand, never force"
  ! git merge-base --is-ancestor '@{u}' HEAD 2>/dev/null || return 0
  if live_tick; then
    stash=""
    [ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ] ||
      local_only "a tick is running and the tree holds uncommitted edits, so nothing was stashed, pulled or pushed — the tick's end sync pushes this commit"
  fi
  err="$(bash "$HERE/ledger-fold.sh" pull "$root" ${stash:+"$stash"} 2>&1 >/dev/null)"
  case $? in
    0) ;;
    3) local_only "a rebase this command did not start is in progress — left alone, nothing pushed" ;;
    4 | 5) err="$(sed -n 's/^ledger-fold: //p' <<<"$err" | tail -n1)"
           local_only "${err:-the pull refused before rebasing}, so nothing was pushed — never force" ;;
    *) local_only "pull --rebase failed, so nothing was pushed — rebase and push by hand, never force" ;;
  esac
}
push() {
  # An explicit refspec bypasses push.default and any configured `+` push refspec.
  git push --quiet "$(git config "branch.$branch.remote")" "HEAD:$(git config "branch.$branch.merge")" >/dev/null 2>&1
}

sync
if ! push; then
  sync
  push || local_only "the push was rejected twice — pull and push by hand, never force"
fi
