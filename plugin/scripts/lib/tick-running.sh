# tick-running.sh — sourced: tick_running <instance> returns `tick-lock.sh status`'s verdict, its report in
# TICK_RUNNING_MSG: 0 no lock · 1 a live tick · 5 closed, reaper pending (names tick-reap.sh) · 2 stale or unreadable.
tick_running() {
  local rc
  TICK_RUNNING_MSG="$(bash "$(dirname "${BASH_SOURCE[0]}")/../tick-lock.sh" status --instance "$1" 2>&1)"; rc=$?
  case $rc in 0|1|5) return $rc ;; *) return 2 ;; esac
}
