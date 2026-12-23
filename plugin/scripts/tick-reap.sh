#!/usr/bin/env bash
# tick-reap.sh — the launcher's one read: has the bg tick tick-spawn.sh recorded on the lock
# finished? Run before every `tick-lock.sh acquire`. Releases the lock only on a COMMITTED
# ledger close for the lock's minted id, or after closing the entry itself when the session
# ended without one; then prints that close line, needs-you-block.sh's block unchanged
# and a COST: line (session-usage.sh --detail's breakdown after the usage form), appends the tick's usage (`unknown` when UNKNOWN), its extra fires and idle|full to AB_TICK_COST/ticks.tsv and the
# hash of needs-you-block.sh --rows-only to AB_TICK_COST/needs-you.cksum. --quiet (cron, interval /loop): one
# `reaped: <id> · idle|full[ · outcome][ · facts: …][ · COST: …]` line, the block only when that hash changed (no gh read when not);
# `facts: …` is the close line's tick-outcome.sh fragment, which a dead tick's close never carries.
# After `reaped:`, autonomy-downgrades.sh's lines; under --quiet only when their hash differs from
# AB_TICK_COST/downgrades.cksum, which every reap writes, the empty set included.
# A `.tick-wanted` marker newer than every tick id this clone minted (the lock's claimant, the
# ticks.tsv rows) adds a last line on every exit but 3; a later id deletes it, idle ticks included:
# `tick-wanted <age>m · cron <M H D Mo *> · in <s>s · extra <n>/24 today`, aimed at the running
# tick's spawn plus the p75 of ticks.tsv column 4 over non-idle rows, doubling past each miss and
# never under a minute out, or `tick-wanted <age>m · capped <n>/24 today`.
# Before it, on the same exits: `deadline <task-id> Q<n> <ISO 8601>` per unanswered question whose
# `Deadline:` (fold-answers.sh --block) is under an hour away or past, once per clone (AB_TICK_COST/deadlines.sent).
# --brief (implies --quiet): stdout holds a `changed: ` line, the block and the alarm lines; the rest goes to stderr.
# Under --brief, on the same exits: `try: <task path> Q<n> <hand-off id>` per AWAITING.md `## Hidden` untried hand-off
# this clone has not counted yet; each pass appends to `$AB_HANDOFFS/<id>.passes`, and the second re-renders so it shows.
#   tick-reap.sh [--instance DIR] [--wait] [--quiet] [--brief] [--extra]
#   (--wait: poll until the tick is not live · --extra: this fire is the one-shot, counted only
#    while the marker stands)
# A release renders AWAITING.md --carry when an out-of-tick render left paths in .merged-read/owed (rr_owed).
# A committed close is released at `closeLingerMinutes` (absent 10) after the close commit's committer
# date whatever the session is doing: it writes a `not run` receipt for each critique AB_TICK_START/critiques
# lists with no entry since the spawn, then stops the session and its children (verdict `bound`;
# dispatch-pass.sh records the fingerprint). Every read and stop of the session runs under the
# profile this clone recorded for it (agent-sessions.sh remember). Every release with HEAD ahead of its upstream pushes
# (push-commit.sh); only a failed push (exit 4) prints `unpushed: <n> commit(s) ahead of <upstream> · push failed, run: git -C <bundle> push`.
#
# Exit: 0 nothing held, or reaped and released · 1 live, drop this fire (--wait: past budget)
#       2 cannot tell, lock kept · 3 usage · 4 BLOCKED, lock kept · 5 --wait slice over, rerun
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3
. "$HERE/lib/tick-close.sh" || exit 3
. "$HERE/lib/tick-cost.sh" || exit 3
. "$HERE/lib/sync-report.sh" || exit 3

inst="."; wait=no; quiet=no; brief=no; extra=no
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || { echo "tick-reap: --instance needs a directory" >&2; exit 3; }
                inst="$2"; shift 2 ;;
    --wait) wait=yes; shift ;;
    --quiet) quiet=yes; shift ;;
    --brief) brief=yes; quiet=yes; shift ;;
    --extra) extra=yes; shift ;;
    *) echo "Usage: $(basename "$0") [--instance DIR] [--wait] [--quiet] [--brief] [--extra]" >&2; exit 3 ;;
  esac
done
[ -d "$inst" ] || { echo "tick-reap: no such instance directory: $inst" >&2; exit 3; }
LOCK="$inst/$AB_LOCK"; LOG="$inst/$AB_LEDGER"
TERMINAL=" done gone stopped completed cancelled failed error exited "
# A turn that ended this long after spawn with no ledger line for its id will never write one.
NO_ENTRY_GRACE_S=120
# Extra fires per UTC day per clone (owner, ticket-to-pr-latency task-004 Q12).
WANTED_DAILY_CAP=24
DEADLINE_WARN_S=3600
LINGER_MIN=10

field() { awk -v k="$1" '!/^#/ && index($0, k ":") == 1 { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' "$LOCK" 2>/dev/null; }

state_dir() { tick_cost_dir "$inst"; }

aside() { if [ "$brief" = yes ]; then printf '%s\n' "$1" >&2; else printf '%s\n' "$1"; fi; }
alarm() { if [ "$brief" = yes ]; then printf '%s\n' "$1"; else printf '%s\n' "$1" >&2; fi; }

changed_line() { # <verdict> <close line>
  local fx="" c
  case "$2" in *" · facts: "*) fx="${2#* · facts: }"; fx="${fx%% · *}" ;; esac
  c="$(awk '{ gsub(/ \([^)]*\)/, ""); n = split($0, w, " ")
    for (i = 1; i <= n; i++) {
      if (w[i] !~ /^[a-z]+=/) continue
      split(w[i], kv, "="); t = kv[1] " " kv[2]
      if (i < n && substr(w[i + 1], 1, 1) == "[") t = t " " w[++i]
      if (kv[2] != "0") o = o (o == "" ? "" : " · ") t }
    print o }' <<<"$fx")"
  [ "$1" = closed ] || c="${c:+$c · }tick $1"
  [ -z "$c" ] || echo "changed: $c"
}

needs_you() {
  local h b f="$inst/$AB_TICK_COST/needs-you.cksum"
  h="$(bash "$HERE/needs-you-block.sh" --instance "$inst" --rows-only 2>&1 | cksum)"
  [ "$quiet" = yes ] && [ "$h" = "$(cat "$f" 2>/dev/null)" ] && return 0
  if [ "$brief" = yes ]; then
    b="$(bash "$HERE/needs-you-block.sh" --instance "$inst" 2>&1)"
    if [ "$b" = "Nothing needs you." ]; then aside "$b"; elif [ -n "$b" ]; then printf '%s\n' "$b"; fi
  else bash "$HERE/needs-you-block.sh" --instance "$inst" 2>&1; fi
  { state_dir && printf '%s\n' "$h" > "$f"; } 2>/dev/null
  return 0
}

downgrades() {
  local s h f="$inst/$AB_TICK_COST/downgrades.cksum"
  s="$(bash "$HERE/autonomy-downgrades.sh" --bundle "$inst" 2>/dev/null)" || return 0
  h="$(printf '%s' "$s" | cksum)"
  { [ "$quiet" = yes ] && [ "$h" = "$(cat "$f" 2>/dev/null)" ]; } || { [ -z "$s" ] || printf '%s\n' "$s"; }
  { state_dir && printf '%s\n' "$h" > "$f"; } 2>/dev/null
  return 0
}

cost() {
  local u t="" n="" m="" d
  d="$(bash "$HERE/session-usage.sh" "$session" --detail 2>/dev/null)" || d=""
  if u="$(bash "$HERE/session-usage.sh" "$session" 2>/dev/null)"; then
    t="$(sed -n 's/.* tokens=\([0-9]*\).*/\1/p' <<<"$u")"
    n="$(sed -n 's/.* tools=\([0-9]*\).*/\1/p' <<<"$u")"
    m="$(sed -n 's/.* ms=\([0-9]*\).*/\1/p' <<<"$u")"
    u="$(bash "$HERE/agent-usage.sh" fmt --tokens "$t" --tools "$n" --duration-ms "$m")" || u="usage UNKNOWN"
  else u="usage UNKNOWN"; fi
  [ "$u" = "usage UNKNOWN" ] && t=unknown n=unknown m=unknown
  record_cost "$inst" "$tick" "$t" "$n" "$m" "${rkind:-full}" "${spawned_why:--}" "$d"
  usage=""; [ "$u" = "usage UNKNOWN" ] || usage="COST: $u${d:+ $d}"
}

pending() { tick_cost_pending "$inst"; }

epoch_fields() { # <epoch> <format> — local time, BSD then GNU
  date -r "$1" "$2" 2>/dev/null || date -d "@$1" "$2" 2>/dev/null
}

iso_epoch() { # <YYYY-MM-DDTHH:MM:SSZ> — BSD then GNU
  date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null || date -u -d "$1" +%s 2>/dev/null
}

deadline_lines() {
  local sent="$inst/$AB_TICK_COST/deadlines.sent" now doc id e q due ep key
  now="$(date +%s)"
  grep -l '^Deadline:' "$inst"/projects/*/tasks/*.md 2>/dev/null | while IFS= read -r doc; do
    id="$(basename "$doc" .md)"
    [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null | while IFS= read -r e; do
      [[ "$e" =~ ^(Q[0-9]+): ]] || continue
      q="${BASH_REMATCH[1]}"
      case "$e" in *' --- '*) continue ;; esac
      due="$(bash "$HERE/fold-answers.sh" --block "$q" "$doc" 2>/dev/null \
        | sed -n 's/.*"deadline": "\([^"]*\)".*/\1/p')"
      [[ "$due" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || continue
      ep="$(iso_epoch "$due")" && [ $(( ep - now )) -lt "$DEADLINE_WARN_S" ] || continue
      key="${doc#"$inst"/}"
      grep -qxF "$key $q $due" "$sent" 2>/dev/null && continue
      aside "deadline $id $q $due"
      { state_dir && printf '%s %s %s\n' "$key" "$q" "$due" >> "$sent"; } 2>/dev/null
    done
  done
  return 0
}

unpushed_report() {
  local l
  [ -n "$(unpushed_line "$inst")" ] || return 0
  bash "$HERE/push-commit.sh" "$inst" >/dev/null && return 0
  [ $? -eq 4 ] || return 0
  l="$(unpushed_line "$inst")"; [ -n "$l" ] || return 0
  printf '%s · push failed, run: git -C %s push\n' "$l" "$(cd "$inst" && pwd -P)"
}

try_lines() {
  local rel id q f n
  [ "$brief" = yes ] && [ -f "$inst/$AB_AWAITING" ] || return 0
  awk '/^## Hidden [(]/ { h = 1; next } /^##[[:space:]]/ { h = 0 } h' "$inst/$AB_AWAITING" 2>/dev/null \
    | sed -nE 's#^\* [^ ]+ \*\*do\*\*.* — \[.*\]\((/projects/[A-Za-z0-9._/-]+\.md)\) · untried hand-off ([0-9a-f]{8}-[0-9a-f]{8}) (Q[0-9]+) · .*#\1 \2 \3#p' \
    | while read -r rel id q; do
      f="$inst/$AB_HANDOFFS/$id.passes"; n="$(grep -c . "$f" 2>/dev/null)"; n="${n:-0}"
      [ "$n" -lt 2 ] || continue
      mkdir -p "$inst/$AB_HANDOFFS" 2>/dev/null && { [ -f "$inst/$AB_HANDOFFS/.gitignore" ] || printf '*\n' > "$inst/$AB_HANDOFFS/.gitignore"; } || continue
      date -u +%Y-%m-%dT%H:%M:%SZ >> "$f" 2>/dev/null || continue
      if [ "$n" = 0 ]; then alarm "try: ${rel#/} $q $id"
      else ( . "$HERE/lib/rerender-awaiting.sh" && rerender_awaiting "$inst$rel" ) >/dev/null 2>&1; fi
    done
  return 0
}

# The last line on every exit but usage: whether a tick is wanted, and when the extra fire lands.
wanted_line() {
  local d="$inst/$AB_TICK_COST" m iso ep last now used k sp tgt f
  m="$(cat "$d/.tick-wanted" 2>/dev/null)" || return 0
  read -r iso ep _ <<<"$m"
  case "$ep" in ''|*[!0-9]*) return 0 ;; esac
  iso="$(tr -d ':-' <<<"$iso")"
  [[ "$iso" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || return 0
  last="$( { field claimant; cut -f1 "$d/ticks.tsv" 2>/dev/null; } \
    | sed -n 's/^tick-\([0-9]\{8\}T[0-9]\{6\}Z\)-[0-9a-f]*$/\1/p' \
    | awk -v now="$(date -u +%Y%m%dT%H%M%SZ)" '$0 <= now' | sort | tail -n1)"
  if [ -n "$last" ] && [[ "$last" > "$iso" ]]; then rm -f "$d/.tick-wanted"; return 0; fi
  [ "$extra" = yes ] && { state_dir && echo $(( $(pending) + 1 )) > "$d/wanted.pending"; } 2>/dev/null
  now="$(date +%s)"
  used="$(awk -F'\t' -v day="$(date -u +%Y-%m-%d)" 'index($5, day) == 1 && $6 ~ /^[0-9]+$/ { n += $6 } END { print n + 0 }' "$d/ticks.tsv" 2>/dev/null)"
  used=$(( ${used:-0} + $(pending) ))
  if [ "$used" -ge "$WANTED_DAILY_CAP" ]; then
    aside "tick-wanted $(( (now - ep) / 60 ))m · capped $used/$WANTED_DAILY_CAP today"; return 0
  fi
  tgt=$(( now + 60 ))
  sp="$(field spawned)"
  k="$(awk -F'\t' '$4 ~ /^[0-9]+$/ && $7 != "idle" { print $4 }' "$d/ticks.tsv" 2>/dev/null | sort -n \
    | awk '{ v[NR] = $1 } END { if (NR) { i = int((NR * 3 + 3) / 4); print int(v[i] / 1000) } }')"
  case "$k" in ''|0|*[!0-9]*) k=60 ;; esac
  case "$sp" in
    ''|*[!0-9]*) ;;
    *) while [ $(( sp + k )) -lt "$tgt" ]; do k=$(( k * 2 )); done; tgt=$(( sp + k )) ;;
  esac
  tgt=$(( (tgt + 59) / 60 * 60 ))
  f="$(epoch_fields "$tgt" '+%M %H %d %m')" || return 0
  set -- $f
  aside "tick-wanted $(( (now - ep) / 60 ))m · cron $((10#$1)) $((10#$2)) $((10#$3)) $((10#$4)) * · in $(( tgt - now ))s · extra $used/$WANTED_DAILY_CAP today"
}

# -> W (yes|no), KIDS (live in-flight tasks, or "unread"), JOB (the job record's own state)
kids() {
  local o; o="$("${SESS[@]}" children "$session" 2>/dev/null)" || o=""
  W="$(sed -n 's/^waiting=\([a-z]*\) .*/\1/p' <<<"$o")"
  KIDS="$(sed -n 's/.* children=\([0-9a-z]*\) .*/\1/p' <<<"$o")"; JOB="${o##*job=}"
  case "$KIDS" in ''|*[!0-9]*) KIDS=unread ;; esac
}
live_kids() { kids; [ "$KIDS" != unread ] && [ "$KIDS" -gt 0 ]; }

budget_min() {
  local b
  b="$(bash "$HERE/resolve-config.sh" --instance "$inst" roleMinutes project-manager 2>/dev/null)" \
    || b="$(bash "$HERE/resolve-config.sh" --instance "$inst" maxAgentMinutes 2>/dev/null)" || b=45
  case "$b" in ''|0|*[!0-9]*) b=45 ;; esac
  echo "$b"
}
age_s() {
  local t; t="$(field spawned)"; case "$t" in ''|*[!0-9]*) t="$(field epoch)" ;; esac
  echo $(( $(date +%s) - ${t:-0} ))
}

release() { # <verdict> <close line>
  local v=$1 stop=no
  case "$state" in
    bound) stop=yes ;;
    blocked|idle-after-close) stop=yes
      # A live fork or `Agent` child would be killed with it: it is still finishing, up to the bound.
      if live_kids; then linger || return 2; v=bound; fi ;;
  esac
  [ "$v" = bound ] && at_bound
  bash "$HERE/tick-lock.sh" release --instance "$inst" || { echo "tick-reap: could not release $LOCK" >&2; exit 2; }
  [ ! -s "$inst/$AB_MERGED_READ/owed" ] || ( . "$HERE/lib/rerender-awaiting.sh" && rr_owed "$inst" "$HERE" ) >/dev/null 2>&1
  [ "$stop" = no ] || "${SESS[@]}" stop "$short" --instance "$inst" >/dev/null 2>&1 </dev/null
  rm -f "$inst/$AB_TICK_START/critiques"
  rkind=full; tick_close_idle "$2" && rkind=idle
  cost
  if [ "$quiet" = yes ]; then
    [ "$brief" = no ] || changed_line "$v" "$2"
    [ "$v" = closed ] && v=$rkind || v="$rkind · $v"
    fx="${2#* · facts: }"; [ "$fx" = "$2" ] || v="$v · facts: ${fx%% · *}"
    aside "reaped: $tick · $v${usage:+ · $usage}"
    unpushed_report
    downgrades
    needs_you
    exit 0
  fi
  echo "reaped: $tick · $v · session $short $state"
  unpushed_report
  downgrades
  printf '%s\n' "$2"
  needs_you
  [ -z "$usage" ] || echo "$usage"
  exit 0
}

# -> LEFT (whole minutes before a committed close is released whatever the session does; empty
#    unread) and BOUND; 0 once LEFT is 0
linger() {
  local c
  BOUND="$(bash "$HERE/resolve-config.sh" --instance "$inst" closeLingerMinutes 2>/dev/null)"
  case "$BOUND" in ''|0|*[!0-9]*) BOUND=$LINGER_MIN ;; esac
  LEFT=""
  c="$(git -C "$inst" log -1 --format=%ct -S "$closed" HEAD -- "$AB_LEDGER" "$AB_LEDGER_DIR" 2>/dev/null)"
  case "$c" in ''|*[!0-9]*) return 1 ;; esac
  c=$(( c + BOUND * 60 - $(date +%s) ))
  [ "$c" -gt 0 ] && LEFT=$(( (c + 59) / 60 )) || LEFT=0
  [ "$LEFT" = 0 ]
}

# The bound: close each listed critique's receipt before the stop.
at_bound() {
  local f="$inst/$AB_TICK_START/critiques" sp ts line doc saw kind newest changed=()
  sp="$(field spawned)"; case "$sp" in ''|*[!0-9]*) sp=0 ;; esac
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  while IFS= read -r line; do
    doc="${line%% · saw: *}"; saw=""; [ "$doc" = "$line" ] || saw=" · saw: ${line#* · saw: }"
    case "$doc" in ''|/*|*..*) continue ;; esac
    [ -f "$inst/$doc" ] || continue
    newest="$(bash "$HERE/fold-answers.sh" --list "$inst/$doc" advisor_notes 2>/dev/null \
      | sed -n 's/^\([0-9T:Z-]*\) · .*/\1/p' | sort | tail -n1)"
    [ -n "$newest" ] && [ "$(iso_epoch "$newest")" -ge "$sp" ] 2>/dev/null && continue
    kind=approach; case "$doc" in */project.md) kind=project ;; esac
    bash "$HERE/fold-answers.sh" --keys advisor_notes answered_questions --add "$inst/$doc" \
      "$ts · advisor: $kind critique — not run (stopped at the closeLingerMinutes bound)$saw" >/dev/null 2>&1 \
      && changed+=("$doc")
  done < <(cat "$f" 2>/dev/null)
  [ "${#changed[@]}" -eq 0 ] || ( cd "$inst" && bash "$HERE/commit-as.sh" project-manager \
      "chore: not-run critique receipts for tick $tick (tick-reap)" --stage -- "${changed[@]}" ) >/dev/null 2>&1 \
    || alarm "tick-reap: wrote not-run receipts in ${changed[*]} but could not commit them — commit them by name."
}

# <- the row's `status` ("idle" once the session's turn is over); empty when unreadable
turn_status() {
  "${SESS[@]}" row "$session" 2>/dev/null \
    | sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1
}

commit_close() { # <bundle-relative ledger file> — the reaper's own close, committed by name
  ( cd "$inst" && bash "$HERE/commit-as.sh" project-manager "chore: close tick $tick (tick-reap)" --stage -- "$1" ) >/dev/null 2>&1 \
    || alarm "tick-reap: closed $tick in $1 but could not commit it — commit that file by name."
}

ended() { # the tick left no ledger line for its id: close it in the write target, then release
  local login line ts target
  login="$(cd "$inst" && bash "$HERE/decision-stamp.sh" --self 2>/dev/null)" || login="<unknown>"
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  line="* TICK $ts by ${login:-<unknown>} close: $tick ended with no ledger entry — session $short $state (tick-reap)"
  { target="$(tick_ledger_target "$inst" "$ts")" && tick_ledger_ensure "$inst" "$target" \
      && printf '%s\n' "$line" >> "$inst/$target"; } 2>/dev/null \
    || { echo "tick-reap: cannot append to the tick ledger under $inst — the lock stays." >&2; exit 2; }
  commit_close "$target"
  release ended "$line"
}

past_grace() {
  local t; t="$(field spawned)"; case "$t" in ''|*[!0-9]*) t="$(field epoch)" ;; esac
  case "$t" in ''|*[!0-9]*) return 1 ;; esac
  [ $(( $(date +%s) - t )) -ge "$NO_ENTRY_GRACE_S" ]
}

# -> exits on every outcome but "live" (returns 1) and "finishing" (returns 2)
assess() {
  [ -e "$LOCK" ] || exit 0
  session="$(field session)"; tick="$(field claimant)"; spawned_why="$(field check)"
  [ -n "$session" ] || exit 0
  [ -n "$tick" ] || { echo "tick-reap: $LOCK records a session and no claimant — leaving it for a human" >&2; exit 2; }
  short="${session%%-*}"
  SESS=(bash "$HERE/agent-sessions.sh"); p="$(bash "$HERE/agent-sessions.sh" profile-of "$inst" "$session" 2>/dev/null)"; [ -z "$p" ] || SESS+=(--profile "$p")
  state="$("${SESS[@]}" state "$session" 2>/dev/null)" || state=unknown
  files="$(tick_ledger_files "$inst")"; frc=$?
  disk=unread; [ -n "$files" ] && { disk="$(tick_ledger_read "$inst" | tick_close_scan "$tick")" || disk=unread; }
  # The same call tick-lock.sh status reports FINISHED on, so no reader says RUNNING here.
  if closed="$(tick_committed_close "$inst" "$tick")"; then
    # A bg session does not exit after its turn, and `state` reads `working` while it
    # stays resident (measured 2026-10-31: 40m past a committed close, three fires dropped). `status: idle` is the turn over, so stop it
    # as for `blocked` rather than hold the lock an hour. Anything else is still finishing, up to the bound.
    if [ "$state" = working ]; then
      if [ "$(turn_status)" = idle ]; then state=idle-after-close
      else linger || return 2; state=bound; release bound "$closed"; fi
    fi
    release closed "$closed"; return
  fi
  # Turn over, no line for the id anywhere in the ledger: it wrote its close elsewhere (a
  # hand-typed root `log.md`) or not at all. Still `working` only because a bg session stays
  # resident, so stop it before closing — never on age alone, a full walk can run past 45m.
  # The id anywhere at all (a malformed hand-typed open line) holds: only total absence stops.
  if [ "$state" = working ] && [ "$(turn_status)" = idle ] && past_grace; then
    case "$disk" in
      none) tick_ledger_read "$inst" | grep -F -- "$tick" >/dev/null && return 1
            live_kids && return 1
            "${SESS[@]}" stop "$short" --instance "$inst" >/dev/null 2>&1 </dev/null; state=turn-over; ended ;;
      unread)
        [ "$frc" -eq 0 ] && [ -z "$files" ] && why="the tick ledger is missing ($LOG, $inst/$AB_LEDGER_DIR/), so no entry can be ruled out" \
          || why="cannot read the tick ledger ($LOG, $inst/$AB_LEDGER_DIR/)"
        echo "UNKNOWN: $why for tick $tick — the lock stays; nothing stopped." >&2; exit 2 ;;
    esac
  fi
  case "$state" in
    working|idle) return 1 ;;
    blocked)
      # `blocked` is also a turn that ended (an API error, measured 2026-11-16) while its
      # forks still run. BLOCKED needs a prompt, or ONE job read saying blocked with nothing
      # in flight; an unreadable or disagreeing record holds it until the tick's budget.
      kids
      if [ "$W" != yes ]; then
        [ "$KIDS" != unread ] && [ "$KIDS" -gt 0 ] && { state="blocked, $KIDS in flight"; return 1; }
        if [ "$KIDS" = unread ] || [ "$JOB" != blocked ]; then
          [ "$KIDS" = unread ] && state="blocked, children unread" || state="blocked, job $JOB"
          [ "$(age_s)" -lt $(( $(budget_min) * 60 )) ] && return 1
          state=blocked
        fi
      fi
      echo "BLOCKED: tick $tick (session $short) is blocked before a committed close — claude attach $short to answer it, or claude stop $short; the next fire then closes it." >&2
      exit 4 ;;
    unknown)
      echo "UNKNOWN: cannot read session $short for tick $tick (agent-sessions.sh) — the lock stays; nothing dispatched." >&2
      exit 2 ;;
  esac
  case "$TERMINAL" in *" $state "*) ;; *) return 1 ;; esac
  case "$disk" in
    closed\ *) release "closed, uncommitted" "${disk#closed }" ;;
    open\ *)
      ts="${disk#open }"
      rm -f "$inst/$AB_TICK_START/facts"
      wrote="$(bash "$HERE/ledger-close.sh" "dead — $tick session $short $state with its entry open (tick-reap)" \
        --instance "$inst" --tick "$ts")" \
        && [ "${wrote#closed: * — commit }" != "$wrote" ] \
        || { echo "tick-reap: could not close the dead tick's entry at $ts — the lock stays." >&2; exit 2; }
      commit_close "${wrote#closed: * — commit }"
      release dead "$(tick_ledger_read "$inst" | tick_close_scan "$tick" | sed 's/^closed //')" ;;
  esac
  ended
}

trap 'deadline_lines; try_lines; wanted_line' EXIT

if [ "$wait" = no ]; then
  assess; rc=$?
  if [ "$rc" -eq 2 ]; then
    linger; msg="closed its entry and is still finishing${LEFT:+ — released in ${LEFT}m at the ${BOUND}m bound}"
  else msg="in progress (session $short, $state)"; fi
  aside "tick $tick $msg — nothing to dispatch this pass."
  exit 1
fi

budget="$(budget_min)"
poll="${TICK_REAP_POLL:-15}"; slice_end=$(( $(date +%s) + ${TICK_REAP_SLICE:-540} ))
while :; do
  assess
  if [ "$(age_s)" -ge $(( budget * 60 )) ]; then
    aside "tick $tick still running past its ${budget}m budget — not waiting longer; the next /${PLUGIN_NAME:-loopd}:dispatch reaps it."
    exit 1
  fi
  [ "$(date +%s)" -lt "$slice_end" ] || { aside "waiting: tick $tick is still running — run this again."; exit 5; }
  sleep "$poll"
done
