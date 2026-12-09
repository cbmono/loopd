# sync-report.sh — sourced: unpushed_line <dir> prints `unpushed: <n> commit(s) ahead of <upstream>` when HEAD is ahead
# of its upstream; stash_left <dir> prints a `stash:` line for each entry `ledger-fold.sh pull --stash` left behind.
SYNC_STASH_MARK="loopd sync"
unpushed_line() {
  local n
  n="$(git -C "$1" rev-list --count '@{u}..HEAD' 2>/dev/null)" || return 0
  [ "${n:-0}" -eq 0 ] || echo "unpushed: $n commit(s) ahead of $(git -C "$1" rev-parse --abbrev-ref '@{u}' 2>/dev/null)"
}
stash_left() {
  git -C "$1" stash list --format='%H %gs' 2>/dev/null |
    sed -n "s/^\([0-9a-f]*\) .*$SYNC_STASH_MARK .*/stash: \1 holds uncommitted edits a sync pull set aside; restore them with: git stash apply --index \1/p"
}
