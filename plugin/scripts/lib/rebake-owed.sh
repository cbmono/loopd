# rebake-owed.sh — sourced: rebake_owed <task-doc> returns 0 when its newest answered_questions stamp is newer than its
# last triage or refine receipt in # Notes (step 2 owes a re-bake), 1 not, 2 unreadable. Shared by tick-delta.sh and
# build-awaiting.sh, so the queue and the delta agree on which draft is `refine owed`.
rebake_owed() {
  grep -q '^answered_questions:' "$1" 2>/dev/null || return 1
  local ans rec
  ans="$(bash "$(dirname "${BASH_SOURCE[0]}")/../fold-answers.sh" --list "$1" answered_questions 2>/dev/null)" || return 2
  ans="$(printf '%s\n' "$ans" | grep -oE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]*' | sort | tail -n1)"
  [ -n "$ans" ] || return 1
  rec="$(awk '/^# /{n = ($0 ~ /^# Notes[[:space:]]*$/); next}
              n && /^\* [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^ ]* (triage|refine):/ {print $2}' "$1" | sort | tail -n1)"
  [ -z "$rec" ] || [[ "$ans" > "$rec" ]]
}
