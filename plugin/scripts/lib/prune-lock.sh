# prune-lock.sh — sourced, never run: the tick-lock refusal prune-wt.sh and prune-scratch.sh share.
# Needs HERE and ROOT. lock_free → 0 when no tick holds the lock, else non-zero with LOCK_MSG set;
# refuse_if_locked exits 1 on a held lock, naming the reap command when the tick already closed.

lock_free() {
  LOCK_MSG="$(bash "$HERE/tick-lock.sh" status --instance "$ROOT" 2>&1)"; LOCK_RC=$?
  return "$LOCK_RC"
}

# FINISHED (5) still refuses, with the reap command: a committed close does not prove the
# session's turn is over, and only tick-reap.sh can tell — it releases, or keeps the lock
# while the tick is still ending. Removing anything here instead could race that tick.
refuse_if_locked() {
  lock_free
  case "$LOCK_RC" in
    0) ;;
    5) printf 'refuse: %s\n' "the last tick closed its ledger entry, but its lock is not reaped yet.
        Nothing was removed. Reap it with the command below, then run this again.
        $LOCK_MSG" >&2; exit 1 ;;
    *) printf 'refuse: %s\n' "a tick holds the dispatch lock and may be dispatching into a worktree
        right now. Nothing was removed. Run this again once the tick ends.
        $LOCK_MSG" >&2; exit 1 ;;
  esac
}
