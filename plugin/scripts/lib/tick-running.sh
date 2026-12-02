# tick-running.sh — sourced, never run: the ONE lock read for a writer that must not run beside
# a tick. tick_running <instance> returns `tick-lock.sh status`'s verdict and leaves its report in
# TICK_RUNNING_MSG: 0 no lock · 1 a live or open tick · 5 the claimant's close is committed and
# only the reaper is pending (the report names the tick-reap.sh command) · 2 stale or unreadable.
# A close with no `session:` reads 1, then 2 once stale: the reaper frees nothing without one.
tick_running() {
  local rc
  TICK_RUNNING_MSG="$(bash "$(dirname "${BASH_SOURCE[0]}")/../tick-lock.sh" status --instance "$1" 2>&1)"; rc=$?
  case $rc in 0|1|5) return $rc ;; *) return 2 ;; esac
}
