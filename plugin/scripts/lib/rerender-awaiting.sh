# rerender-awaiting.sh — sourced. rerender_awaiting <doc>... rebuilds AWAITING.md out of tick (build-awaiting.sh
# --carry, each doc --touched, the instance taken from the first doc's path), then rewrites SNAPSHOT.json;
# rerender_awaiting_instance <inst> touches none and renders only when a merged PR drops a row. Both render on
# tick_running 0 or 5 and print TICK_RUNNING_MSG as one stderr line on 1 or 2, checked again after the PR read.
# The PR read: every in-review task's `pr:` URLs in one pr-states.sh call (10 s cap), at most once per 300 s per
# clone ($AB_MERGED_READ/stamp), never with AWAITING_GH_READ=off; a task whose every URL is a github.com PR that
# reads MERGED is passed --drop-merged once, an entry pr-states.sh cannot read keeps its task's rows, and any
# failure of the read drops nothing. The instance render backdates SNAPSHOT.json to that stamp, as refresh-state.sh
# does, so an edit made during it stays newer. Never fails its caller.
# Reasoning: needs-you-prom-verb/task-002, session-friction/task-008.
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]}")/tick-running.sh"
. "$(dirname "${BASH_SOURCE[0]}")/../bundle-paths.sh"
rerender_awaiting() {
  local s d inst a=()
  s="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 0
  case "$(basename "$1")|$(basename "$d")" in
    project.md\|*) inst="$(dirname "$(dirname "$d")")" ;;
    *\|tasks) inst="$(dirname "$(dirname "$(dirname "$d")")")" ;;
    *) return 0 ;;
  esac
  [ -f "$inst/instance.config.json" ] || return 0
  for d in "$@"; do a+=(--touched "$d"); done
  rr_free "$inst" && rr_read_merged "$inst" "$s" && rr_free "$inst" && rr_build "$inst" "$s" "${a[@]}"
  ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null ) || true
}
rerender_awaiting_instance() {
  local s inst
  s="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  inst="$(cd "${1:-}" 2>/dev/null && pwd -P)" || return 0
  [ -f "$inst/instance.config.json" ] && [ -f "$inst/$AB_AWAITING" ] || return 0
  rr_free "$inst" && rr_read_merged "$inst" "$s" && [ "${#RR_DROP[@]}" -gt 0 ] && rr_free "$inst" || return 0
  rr_build "$inst" "$s"
  ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null && touch -r "$AB_MERGED_READ/stamp" "$AB_SNAPSHOT" ) 2>/dev/null || true
}
rr_free() {
  tick_running "$1"
  case $? in 0|5) return 0 ;; esac
  printf 'awaiting: AWAITING.md not rebuilt: %s\n' "$(printf '%s' "$TICK_RUNNING_MSG" | tr -s '\n\t ' '   ')" >&2
  return 1
}
rr_build() {
  local inst="$1" s="$2" rc=0
  shift 2
  bash "$s/build-awaiting.sh" --instance "$inst" --carry "$@" ${RR_DROP[@]+"${RR_DROP[@]}"} >/dev/null 2>&1 || rc=$?
  [ "$rc" = 0 ] || echo "awaiting: AWAITING.md not rebuilt (build-awaiting.sh exit $rc); the next tick renders it" >&2
}
rr_gh_due() {
  local last
  [ "${AWAITING_GH_READ:-on}" != off ] || return 1
  last="$(cat "$1/$AB_MERGED_READ/stamp" 2>/dev/null)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  [ $(( $(date +%s) - last )) -ge 300 ]
}
rr_read_merged() {
  local inst="$1" s="$2" f st u k urls=() keys=() bad=" " all=" " i=0 line
  RR_DROP=()
  rr_gh_due "$inst" || return 0
  for f in "$inst"/projects/*/tasks/*.md; do
    [ -f "$f" ] || continue
    st="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
               /^status:/ { sub(/^status:[[:space:]]*/, ""); gsub(/["'\'' \r]/, ""); print; exit }' "$f")"
    [ "$st" = in-review ] || continue
    k="${f#"$inst"/}"
    while IFS= read -r u; do
      [ -n "$u" ] || continue
      if [[ "$u" =~ ^(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+)([[:space:]]*·[[:space:]]*slice[[:space:]]+[0-9]+)?$ ]]; then
        urls+=("${BASH_REMATCH[1]}"); keys+=("$k")
        case "$all" in *" $k "*) ;; *) all="$all$k " ;; esac
      else
        bad="$bad$k "
      fi
    done <<EOF
$(bash "$s/fold-answers.sh" --list "$f" pr 2>/dev/null)
EOF
  done
  [ "${#urls[@]}" -gt 0 ] || return 0
  mkdir -p "$inst/$AB_MERGED_READ" 2>/dev/null && [ ! -L "$inst/$AB_MERGED_READ" ] || return 0
  [ -e "$inst/$AB_MERGED_READ/.gitignore" ] || printf '*\n' > "$inst/$AB_MERGED_READ/.gitignore"
  date +%s > "$inst/$AB_MERGED_READ/stamp" 2>/dev/null || return 0
  st="$(bash "$s/pr-states.sh" "${urls[@]}" 2>/dev/null)" || return 0
  while IFS= read -r line; do
    [ "$line" = "${urls[$i]} MERGED ${line#* MERGED }" ] || bad="$bad${keys[$i]} "
    i=$((i + 1))
  done <<EOF
$st
EOF
  [ "$i" = "${#urls[@]}" ] || return 0
  for k in "${keys[@]}"; do
    [ "${bad#* "$k" }" = "$bad" ] && [ "${all#* "$k" }" != "$all" ] || continue
    RR_DROP+=(--drop-merged "$k"); all="${all/ "$k" / }"
  done
  return 0
}
