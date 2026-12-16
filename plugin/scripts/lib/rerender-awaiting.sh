# rerender-awaiting.sh — sourced. rerender_awaiting <doc>... rebuilds AWAITING.md out of tick (build-awaiting.sh --carry,
# each doc --touched, the instance from the first doc's path), then rewrites SNAPSHOT.json; rerender_awaiting_instance <inst>
# touches none and renders only when a merged PR drops a row or a merge or held row's task is done or cancelled, or
# always with --force (0 rendered · 1 tick refused · 2 lock
# busy · 3 build failed, RR_REASON). All render on tick_running 0 or 5 (else one stderr line, and a doc render's paths
# appended to $AB_MERGED_READ/owed, which rr_owed renders --touched at tick-end.sh close and tick-reap.sh), checked again after the PR
# read, and hold $AB_MERGED_READ/lock (RR_LOCK_WAIT s, 10 unset; taken over from a dead pid or past 2 min; a busy lock
# rewinds the stamp of a read whose drops it could not render). rr_dir/rr_pending: the folder and its served/failed marks.
# The PR read: every in-review
# task's `pr:` URLs in one pr-states.sh call (10 s cap), at most once per 300 s per clone ($AB_MERGED_READ/stamp), never
# with AWAITING_GH_READ=off; a task whose every URL reads MERGED is passed --drop-merged, anything unread drops nothing.
# The unforced instance render backdates SNAPSHOT.json to that stamp, so an edit made during it stays newer. Never fails
# its caller. Reasoning: needs-you-prom-verb/task-002, session-friction/task-008, loopd-core/task-067.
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
  rr_free "$inst" "$@" && rr_read_merged "$inst" "$s" && rr_free "$inst" "$@" && rr_build "$inst" "$s" "${a[@]}"
  ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null ) || true
}
rr_owed() { # <inst> <scripts dir> [doc]... — a carry render touching the docs and every path in owed; 0 or rr_build's code
  local inst="$1" s="$2" f="$1/$AB_MERGED_READ/owed" t a=() p rc
  shift 2
  [ -f "$inst/$AB_AWAITING" ] || return 0
  t="$f.$$"; mv "$f" "$t" 2>/dev/null || t=""
  while IFS= read -r p; do
    p="${p#./}"
    case "$p" in projects/*.md) [ -f "$inst/$p" ] && a+=(--touched "$p") ;; esac
  done < <(printf '%s\n' "$@"; [ -z "$t" ] || cat "$t")
  RR_DROP=()
  rr_build "$inst" "$s" ${a[@]+"${a[@]}"}; rc=$?
  if [ "$rc" = 0 ]; then rm -f "$t"; ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null 2>&1 ) || true
  elif [ -n "$t" ]; then cat "$t" >> "$f" 2>/dev/null && rm -f "$t"; fi
  return "$rc"
}
rr_terminal_rows() {
  local p
  while IFS= read -r p; do
    case "$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
                 /^status:/ { sub(/^status:[[:space:]]*/, ""); gsub(/["'\'' \r]/, ""); print; exit }' "$1$p" 2>/dev/null)" in
      done|cancelled) return 0 ;;
    esac
  done < <(sed -nE 's#^\* [^ ]+ \*\*(merge|held)\*\*.* — \[.*\]\((/projects/[A-Za-z0-9._/-]+\.md)\) · .*#\2#p' "$1/$AB_AWAITING" 2>/dev/null)
  return 1
}
rerender_awaiting_instance() {
  local s inst
  s="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  inst="$(cd "${1:-}" 2>/dev/null && pwd -P)" || return 0
  [ -f "$inst/instance.config.json" ] && [ -f "$inst/$AB_AWAITING" ] || return 0
  if [ "${2:-}" = --force ]; then
    rr_free "$inst" && rr_read_merged "$inst" "$s" && rr_free "$inst" || return 1
    rr_build "$inst" "$s" || return $?
    ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null ) || true
    return 0
  fi
  rr_free "$inst" && rr_read_merged "$inst" "$s" && { [ "${#RR_DROP[@]}" -gt 0 ] || rr_terminal_rows "$inst"; } && rr_free "$inst" || return 0
  rr_build "$inst" "$s"
  ( cd "$inst" && bash "$s/write-snapshot.sh" --quiet >/dev/null && touch -r "$AB_MERGED_READ/stamp" "$AB_SNAPSHOT" ) 2>/dev/null || true
}
rr_free() {
  local inst="$1" d
  tick_running "$1"
  case $? in 0|5) return 0 ;; esac
  printf 'awaiting: AWAITING.md not rebuilt: %s\n' "$(printf '%s' "$TICK_RUNNING_MSG" | tr -s '\n\t ' '   ')" >&2
  shift
  [ $# -gt 0 ] && rr_dir "$inst" || return 1
  for d in "$@"; do
    d="$(cd "$(dirname "$d")" 2>/dev/null && pwd -P)/$(basename "$d")"
    case "${d#"$inst"/}" in projects/*.md) grep -qxF -- "${d#"$inst"/}" "$inst/$AB_MERGED_READ/owed" 2>/dev/null \
      || printf '%s\n' "${d#"$inst"/}" >> "$inst/$AB_MERGED_READ/owed" ;; esac
  done 2>/dev/null
  return 1
}
rr_dir() {
  local d="$1/$AB_MERGED_READ"
  mkdir -p "$d" 2>/dev/null && [ ! -L "$d" ] || return 1
  [ -e "$d/.gitignore" ] || printf '*\n' > "$d/.gitignore" 2>/dev/null
}
rr_pending() {
  local d="$1/$AB_MERGED_READ"
  [ "$(cat "$d/served" 2>/dev/null)" != "$2" ] && [ "$(cut -d' ' -f1 "$d/failed" 2>/dev/null)" != "$2" ]
}
rr_lock() {
  local d="$1/$AB_MERGED_READ" n="${RR_LOCK_WAIT:-10}" pid
  case "$n" in ''|*[!0-9]*) n=10 ;; esac
  n=$((n * 5 + 1))
  rr_dir "$1" || return 1
  until mkdir "$d/lock" 2>/dev/null; do
    [ "$n" -gt 0 ] || return 1
    n=$((n - 1))
    pid="$(cat "$d/lock/pid" 2>/dev/null)"
    if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } || [ -n "$(find "$d/lock" -maxdepth 0 -mmin +2 2>/dev/null)" ]; then
      rm -rf "$d/lock" 2>/dev/null
    else sleep 0.2; fi
  done
  echo $$ > "$d/lock/pid" 2>/dev/null
}
rr_build() {
  local inst="$1" s="$2" rc=0
  shift 2
  RR_REASON=""
  if ! rr_lock "$inst"; then
    [ -z "${RR_DROP[*]+x}" ] || rm -f "$inst/$AB_MERGED_READ/stamp"
    echo "awaiting: AWAITING.md not rebuilt: another render holds $AB_MERGED_READ/lock" >&2
    return 2
  fi
  bash "$s/build-awaiting.sh" --instance "$inst" --carry "$@" ${RR_DROP[@]+"${RR_DROP[@]}"} >/dev/null 2>&1 || rc=$?
  rm -f "$inst/$AB_MERGED_READ/lock/pid"; rmdir "$inst/$AB_MERGED_READ/lock" 2>/dev/null
  [ "$rc" = 0 ] && return 0
  RR_REASON="build-awaiting.sh exit $rc"
  echo "awaiting: AWAITING.md not rebuilt ($RR_REASON); the next tick renders it" >&2
  return 3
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
      if [[ "$u" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$ ]]; then
        urls+=("$u"); keys+=("$k")
        case "$all" in *" $k "*) ;; *) all="$all$k " ;; esac
      else
        bad="$bad$k "
      fi
    done <<EOF
$(bash "$s/fold-answers.sh" --list "$f" pr 2>/dev/null)
EOF
  done
  [ "${#urls[@]}" -gt 0 ] || return 0
  rr_dir "$inst" || return 0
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
