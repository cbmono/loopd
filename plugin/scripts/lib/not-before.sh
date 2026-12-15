# not-before.sh — sourced, never run: a research task's `not_before:` date (SCHEMA.md → Task).
# not_before <task-doc> prints the value; exit 0 a YYYY-MM-DD date · 1 no key · 2 malformed.
# nb_today prints today in UTC; CHECKPOINT_TODAY=YYYY-MM-DD pins it, as close-delay.sh reads it.

NB_DATE='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'

not_before() { # <task-doc>
  local v
  v="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } !fm || $0 == "---" { exit }
    index($0, "not_before:") == 1 { sub(/^not_before:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047]/, ""); sub(/[[:space:]]+$/, ""); print; f = 1; exit }
    END { if (!f) exit 1 }' "$1" 2>/dev/null)" || return 1
  printf '%s' "$v"
  [[ "$v" =~ $NB_DATE ]] || return 2
}

nb_today() { printf '%s' "${CHECKPOINT_TODAY:-$(date -u +%Y-%m-%d)}"; }
