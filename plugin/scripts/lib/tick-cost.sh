# tick-cost.sh — sourced, never run: the ONE writer of AB_TICK_COST/ticks.tsv rows, for tick-reap.sh
# (a reaped tick session) and tick-idle.sh (an idle pass with no session, tokens 0). Needs bundle-paths.sh.
# Row: id, tokens, tools, ms, reaped at, wanted (extra fires this row consumes), idle|full[, why spawned —
# the lock's `check:` line, which dispatch-pass.sh writes before a spawn, `-` when absent before a breakdown]
# [, breakdown — `session-usage.sh --detail`'s line].

# <instance> — the state dir, created with its self-ignoring .gitignore
tick_cost_dir() {
  local d="$1/$AB_TICK_COST"
  mkdir -p "$d" && { [ -e "$d/.gitignore" ] || printf '*\n' > "$d/.gitignore"; }
}

# <instance> -> the extra fires counted since the last row
tick_cost_pending() {
  local n; n="$(cat "$1/$AB_TICK_COST/wanted.pending" 2>/dev/null)"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  echo "$n"
}

# <instance> <tick id> <tokens> <tools> <ms> <idle|full> [<why>] [<breakdown>] — appends one row, consumes wanted.pending,
# keeps the newest TICK_COST_ROWS (4320); never fails its caller
record_cost() {
  local d="$1/$AB_TICK_COST" f tmp="" w why="${7:-}" bd="${8:-}" fmt='%s\t%s\t%s\t%s\t%s\t%s\t%s'
  f="$d/ticks.tsv"; w="$(tick_cost_pending "$1")"; why="${why//$'\t'/ }"; bd="${bd//$'\t'/ }"
  [ -z "$bd" ] || why="${why:--}"; [ -z "$why" ] || fmt="$fmt\t%s"; [ -z "$bd" ] || fmt="$fmt\t%s"
  { tick_cost_dir "$1" \
    && printf "$fmt\n" "$2" "$3" "$4" "$5" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$w" "$6" ${why:+"$why"} ${bd:+"$bd"} >> "$f" \
    && rm -f "$d/wanted.pending" \
    && [ "$(wc -l < "$f")" -gt "${TICK_COST_ROWS:-4320}" ] && tmp="$(mktemp "$f.XXXXXX")" \
    && tail -n "${TICK_COST_ROWS:-4320}" "$f" > "$tmp" && mv "$tmp" "$f"; } 2>/dev/null
  [ -z "$tmp" ] || rm -f "$tmp" 2>/dev/null
  return 0
}
