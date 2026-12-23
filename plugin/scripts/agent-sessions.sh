#!/usr/bin/env bash
#
# agent-sessions.sh — what a dispatched BACKGROUND role-agent session is doing.
#
#   agent-sessions.sh state <session-id>      -> the raw state `claude agents` reports
#                                                (working|blocked|done|gone, …) on stdout
#   agent-sessions.sh states [--timeout <s>] [--instance <root>] <session-id>...
#                                             -> `<id> <state> [<status>]` per id from ONE listing
#                                                (`--instance`: an id the bundle records under another
#                                                profile is read there, after the rest),
#                                                bounded (20s), `dead` for a working/blocked row with no
#                                                live pid (row or roster); exit 2 on a timeout or unreadable rows
#   agent-sessions.sh listing [--timeout <s>] -> that listing's JSON, validated as `states` does;
#                                                `AB_SESSIONS_LISTING=<file>` makes every mode read
#                                                one saved listing instead of calling the CLI
#   agent-sessions.sh save <bundle-root>      -> writes that listing to AB_SESSIONS_SAVED and each
#                                                task's round mark beside it (step 4, after its
#                                                sweep); exit 2 removes both instead
#   agent-sessions.sh row <session-id>        -> the one matching `claude agents` row as JSON;
#                                                exit 1 several match, 3 none
#   agent-sessions.sh full <session-id>       -> the full session UUID, for either spelling;
#                                                exit 1 several match, 2 none (`resolve`
#                                                is its older name)
#   agent-sessions.sh stalled <session-id> [--projects-dir <dir>]
#                                             -> exit 0 `stalled <uuid>`: blocked, no
#                                                `waitingFor`, and no assistant turn since
#                                                it started; 1 not
#   agent-sessions.sh prompt-stall <session-id> --limit <minutes> [--projects-dir <dir>] [--task <doc>] [--record <dir>]
#                                             -> exit 0 `prompt-stall <uuid> <minutes> <tool> [<id>]`: blocked
#                                                on `waitingFor: "permission prompt"` (the one value
#                                                measured, CLI 2.1.346; any other is exit 1) and its
#                                                one pending call (a tool_use with no tool_result, at or
#                                                after startedAt and `--task`'s newest woke/resumed note;
#                                                an Agent/Task one read through its subagent transcripts)
#                                                older than the limit; `--record` writes the call and its
#                                                allow rule to <dir>/<id>.txt. 1 not (`--limit 0`: off);
#                                                2 several pending, no transcript or an unusable profile
#   agent-sessions.sh recorded <session-id> <task-doc> [--jobs-dir <dir>]
#                                             -> exit 0 `recorded <uuid>`: blocked, the task's
#                                                round recorded (check-dispatch exit 0) and the
#                                                turn ended; 1 `unrecorded …`, `prompt …` or
#                                                `not-blocked <state>`
#   agent-sessions.sh children <session-id> [--jobs-dir <dir>]
#                                             -> `waiting=<yes|no> children=<n|unread> job=<state|->`:
#                                                the row's `waitingFor`, then the job record's
#                                                `inFlight` tasks and `state` from ONE read of it
#   agent-sessions.sh in-flight <bundle-root> -> how many recorded sessions still hold a
#                                                slot, on stdout; one line per recorded
#                                                session on stderr
#   agent-sessions.sh in-session <bundle-root> [--window <s>]
#                                             -> `<agentType> TAB <description>` per in-session
#                                                (Agent-tool) subagent whose newest transcript
#                                                entry's `timestamp` is inside the window (120),
#                                                never its file mtime; DISPLAY ONLY, never a slot
#   agent-sessions.sh view <bundle-root> [--summary|--counts]
#                                             -> this bundle's background sessions, one
#                                                row each: task, state, process, age, id;
#                                                `--summary` prints `<working> <idle> <dead>`,
#                                                `--counts` adds `tick TAB <n>` (the .tick-lock
#                                                session, if working) and `<word> TAB <json task path>` rows
#   agent-sessions.sh working <bundle-root>   -> `<short> <task-stem|unrecorded>` per session
#                                                `view` counts as working
#   agent-sessions.sh dead-ids <bundle-root>  -> `<uuid> <short> <age>` per session the tick
#                                                may stop: no live pid (row or roster), no
#                                                task records it, cwd under the bundle root
#                                                and no task's worktree (past 10m, blocked
#                                                24h) or under worktrees only done/cancelled
#                                                tasks record, inside worktreeRoot, gone or on
#                                                that task's branch (past 10m); exit 2 when a
#                                                task file is unreadable
#   agent-sessions.sh stop-ids <bundle-root>  -> `<uuid> <short> <age> <class> <task|->`, oldest
#                                                first: `dead` as above; `finished` terminal, live
#                                                pid, cwd under the bundle root, unrecorded;
#                                                `idle`/`busy` an open task's live session past
#                                                maxIdleMinutes (120) / maxBgRoundMinutes (240);
#                                                `stalled` idle past maxStalledMinutes (30) with
#                                                its newest open PR's head (tick-delta.sh's
#                                                AB_TICK_START/heads) as old, then `<head sha>`
#                                                ; `prompt` an open task's or QA session's `prompt-stall`
#                                                past maxPromptMinutes (15; 0 off), then `<tool>`;
#                                                `blocked` a recorded open, not-blocked task's blocked
#                                                session, pid or none, no `waitingFor`, job `needs` or
#                                                open question, its last assistant turn past
#                                                maxBlockedMinutes (60; 0 off); exit 3 no row carries a
#                                                pid: only `blocked` lines, every other class unknown
#   agent-sessions.sh worker <session-id> [--roster <file>]
#                                             -> `worker <short> <pid>`: the daemon's live
#                                                process for it (roster.json); exit 1 none
#   agent-sessions.sh alive <pid|->           -> exit 0 a live process (EPERM included), 1 not;
#                                                `-` reads the pid off a `row` JSON on stdin
#   agent-sessions.sh resume-id <full-id> <resume stdout|->
#                                             -> `same <uuid>` or `copy <new uuid>`; exit 1
#                                                `unresolved <short>`, a copy `full` misses
#   agent-sessions.sh profile                 -> the current profile (resolved CLAUDE_CONFIG_DIR)
#   agent-sessions.sh remember <bundle-root> <session-id>
#                                             -> records the current profile for that session in
#                                                this clone's ignored .loopd/.sessions/profiles/
#   agent-sessions.sh forget <bundle-root> <session-id>
#                                             -> `forgot <id>`: drops that record, so the session
#                                                reads under the current profile again; exit 1 none
#   agent-sessions.sh profile-of <bundle-root> <session-id>
#                                             -> its recorded profile, or nothing
#   agent-sessions.sh profiles <bundle-root>  -> each usable recorded profile but this one
#   agent-sessions.sh resumable <task-doc>   -> may step 4 resume its `session:` here: `resume` (`done` or
#                                                `stopped` under this profile); `fresh <uuid>` (under
#                                                another usable profile: `done` or `stopped`, by the tick or
#                                                by hand, no live worker,
#                                                no child in flight (a job record whose own `state` is `stopped`
#                                                or `done`: `inFlight.tasks` 0, or no `inFlight` key at all, the
#                                                `children=unread` shape), and no `fresh round for` it pending while
#                                                a session listed here still runs in its `worktree:`); `leave
#                                                <why>`; `unknown` (exit 2; 4 the recorded profile is unusable); any answer but exit 2 clears step4-hold.sh's `unknown` count
#   agent-sessions.sh logs <session-id> [--lines <n>]
#                                             -> `claude logs <its first field>` under the profile,
#                                                rendered as the text its control sequences draw: the
#                                                last n lines (200) within 16 KB, then one line saying
#                                                what was cut; exits as `claude logs` does
#   agent-sessions.sh stop <session-id> [--instance <root>]
#                                             -> `claude stop <its first field>` under the profile; a
#                                                `stop` that lands leaves its mark in the ignored
#                                                .loopd/.sessions/stops/ of the bundle `--instance` is in (none if
#                                                none), else of the one its cwd is in
#   [--profile <dir> | --profile-of <task-doc|lock>] <mode> …
#                                             -> every mode reads, and `stop` stops, under that
#                                                profile, or the one recorded for the file's
#                                                `session:`; none recorded keeps the current one.
#                                                With neither, a mode taking a session id, run
#                                                inside a bundle, uses the one recorded there
#
# A recorded profile other than the current one is used only when this user owns it and its
# entries, nobody else can write them or (unless sticky) a parent, and it is outside every git
# work tree: a config dir is code `claude` runs, and the record outlives the session.
# Exit 0 answered · 2 unknown (no `claude`, no `python3`, unreadable JSON) · 4 unknown: the
# recorded profile is not usable here (`state` prints `unknown`) — never gone, and unknown is
# never a zero, because "nothing is running" is what a broken read and an idle loop both
# look like. Reasoning: docs/pm-design.md#step-3-background.
# Verified by tests/background-dispatch.test.sh, tests/agent-view.test.sh,
# tests/resume-full-id.test.sh, tests/blocked-recorded.test.sh, tests/dead-session-sweep.test.sh,
# tests/session-profiles.test.sh and tests/agent-session-logs.test.sh.
set -uo pipefail
unset CDPATH

usage() { sed -n '3,136p' "$0" >&2; exit 2; }
[ $# -ge 1 ] || usage

here="$(dirname "${BASH_SOURCE[0]:-$0}")"

cur_profile() { local d="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; (cd "$d" 2>/dev/null && pwd -P) || printf '%s\n' "$d"; }
readable() { # <dir> -> 0 the current profile, or one this user alone controls outside any git work tree
  local d me; [ -d "$1" ] && [ -r "$1" ] && [ -x "$1" ] && d="$(cd "$1" && pwd -P)" || return 1
  [ "$d" = "$(cur_profile)" ] && return 0
  local bad; me="$(id -u)"
  bad="$(find "$d" -maxdepth 1 \( ! -user "$me" -o ! -type l \( -perm -g+w -o -perm -o+w \) \) -print 2>/dev/null)" && [ -z "$bad" ] \
    && ! git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  while [ "$d" != / ]; do
    d="$(dirname "$d")"
    bad="$(find "$d" -maxdepth 0 \( \( ! -user 0 ! -user "$me" \) -o \( \( -perm -g+w -o -perm -o+w \) ! -perm -1000 \) \) -print 2>/dev/null)" \
      && [ -z "$bad" ] || return 1
  done
}
bundle_of() { # <path> -> the bundle root above it (its instance.config.json)
  local d; d="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || return 1
  while [ "$d" != / ]; do [ -f "$d/instance.config.json" ] && { printf '%s\n' "$d"; return 0; }; d="$(dirname "$d")"; done
  return 1
}
store_of() { . "$here/bundle-paths.sh" 2>/dev/null && printf '%s/%s/profiles\n' "$1" "$(dirname "$AB_SESSIONS_SAVED")"; }
sid_ok() { [[ "$1" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$ ]]; }
rec_files() { # <store> <session-id> -> the record of a full id, or each record a short id prefixes
  local f
  case "$2" in *-*) [ -f "$1/$2" ] && printf '%s\n' "$1/$2"; return 0 ;; esac
  for f in "$1/$2"-*; do case "${f##*/}" in *.*) ;; *) [ -f "$f" ] && printf '%s\n' "$f" ;; esac; done
}
profile_for() { # <bundle-root> <session-id> -> the profile this clone recorded for it, or nothing
  local s f; sid_ok "$2" && s="$(store_of "$1")" || return 0
  f="$(rec_files "$s" "$2")"
  case "$f" in ''|*$'\n'*) return 0 ;; esac
  head -n1 "$f" 2>/dev/null
}
doc_field() { # <task-doc|lock> <key> -> that frontmatter value, or nothing
  K="$2:" awk 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { exit }
       index($0, ENVIRON["K"]) == 1 { $0 = substr($0, length(ENVIRON["K"]) + 1); sub(/^[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047]/, ""); sub(/[[:space:]]+$/, ""); print; exit }' "$1" 2>/dev/null
}
doc_session() { doc_field "$1" session | tr -d ' '; }
recorded_profile() { # <task-doc|lock> -> the profile recorded for its `session:`, or nothing
  local r s; r="$(bundle_of "$1")" || return 0
  s="$(doc_session "$1")"
  [ -z "$s" ] || profile_for "$r" "$s"
}
recorded_sessions() { # <bundle-root> -> `<session> TAB <file>` per task, and the tick lock, recording one
  local f
  { for f in "$1"/projects/*/tasks/*.md; do [ -f "$f" ] && printf '%s\n' "$f"; done
    . "$here/bundle-paths.sh" 2>/dev/null && [ -f "$1/$AB_LOCK" ] && printf '%s\n' "$1/$AB_LOCK"; } \
  | while IFS= read -r f; do
      awk -v f="$f" 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { exit }
        index($0, "session:") == 1 { sub(/^session:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047 ]/, "")
          if ($0 != "") print $0 "\t" f; exit }' "$f" 2>/dev/null
    done
}
states_elsewhere() { # <id TAB file> -> its `states` line under the file's recorded profile, `unknown` unread
  local o; o="$(bash "$0" --profile-of "${1#*$'\t'}" states "${1%%$'\t'*}" 2>/dev/null)"
  [ -n "$o" ] && printf '%s\n' "$o" || echo "${1%%$'\t'*} unknown"
}
prof=""; named=0
while :; do
  case "${1:-}" in
    --profile) [ $# -ge 3 ] && [ -n "$2" ] || usage; prof="$2"; named=1; shift 2 ;;
    --profile-of) [ $# -ge 3 ] && [ -f "$2" ] || usage; prof="$(recorded_profile "$2")"; named=1; shift 2 ;;
    *) break ;;
  esac
done
stop_inst=-
if [ "${1:-}" = stop ] && [ $# -eq 4 ] && [ "$3" = --instance ]; then
  stop_inst="$(bundle_of "$4/.")"; set -- "$1" "$2"
fi
cmd_bundle() { if [ "$stop_inst" = - ]; then bundle_of "$PWD/."; else [ -n "$stop_inst" ] && printf '%s\n' "$stop_inst"; fi; }
if [ "$named" = 0 ] && [ $# -ge 2 ]; then
  case "$1" in
    state|row|full|resolve|stalled|prompt-stall|recorded|children|worker|stop|logs)
      r="$(cmd_bundle)" && prof="$(profile_for "$r" "$2")" ;;
  esac
fi
[ "$prof" != "$(cur_profile)" ] || prof=""
if [ -n "$prof" ]; then
  if ! readable "$prof"; then
    case "$1" in state) echo unknown ;; states) shift; [ "${1:-}" = --timeout ] && shift 2
      for i; do echo "$i unknown"; done ;; esac
    echo "agent-sessions: recorded under profile $prof, which is not readable or not trusted here — unknown" >&2
    [ "$1" = prompt-stall ] && exit 2
    exit 4
  fi
  prof="$(cd "$prof" && pwd -P)"
  [ "$prof" = "$(cur_profile)" ] || { export CLAUDE_CONFIG_DIR="$prof"; unset AB_SESSIONS_LISTING; }
fi
command -v python3 >/dev/null 2>&1 || {
  echo "agent-sessions: python3 is required to read \`claude agents --json\`" >&2; exit 2; }

# `--all` keeps a COMPLETED session in the listing, which is what makes `done` and `gone`
# two different answers: without it a finished agent is indistinguishable from one that
# never started, and the tick would read a clean exit as a dispatch that vanished.
sessions_json() {
  [ -n "${AB_SESSIONS_LISTING:-}" ] && { cat "$AB_SESSIONS_LISTING"; return; }
  command -v claude >/dev/null 2>&1 || return 1
  # Capped at 20 s, as `listing` is: a hung `claude agents` must not pin a status-line or
  # refresh-state.sh run forever (perl's alarm: macOS ships no `timeout`).
  if command -v perl >/dev/null 2>&1; then
    perl -e 'alarm shift; exec @ARGV or exit 127' 20 claude agents --json --all 2>/dev/null </dev/null
  else
    claude agents --json --all 2>/dev/null </dev/null
  fi
}

# The short id `--bg` prints is the first field of `sessionId`, so one recorded value
# matches either spelling.
state_of() { # <session-id> <json>
  python3 -c '
import json, sys
want = sys.argv[1]
try:
    rows = json.loads(sys.argv[2])
except Exception:
    sys.exit(2)
for r in rows:
    sid = r.get("sessionId") or ""
    if want == r.get("id") or want == sid or sid.split("-")[0] == want:
        print(r.get("state") or r.get("status") or "working")
        sys.exit(0)
print("gone")
' "$1" "$2"
}

# `--resume` reads a short id as a picker SEARCH TERM, and a `--bg` session parks on the
# picker — so this counts matches rather than taking the first, as `state_of` does.
match_of() { # <session-id> <json> -> the one matching row as JSON; 1 several, 2 unreadable, 3 none
  python3 -c '
import json, re, sys
want = sys.argv[1]
try:
    rows = json.loads(sys.argv[2])
    assert isinstance(rows, list)
except Exception:
    sys.exit(2)
hits = {}
for r in rows:
    if not isinstance(r, dict):
        continue
    sid = r.get("sessionId") or ""
    if want == r.get("id") or want == sid or sid.split("-")[0] == want:
        hits[sid] = r
if len(hits) != 1:
    print("agent-sessions: %d sessions match %s, not resolving" % (len(hits), want), file=sys.stderr)
    sys.exit(1 if hits else 3)
sid, r = hits.popitem()
if not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", sid):
    print("agent-sessions: %s has no full session id" % want, file=sys.stderr)
    sys.exit(2)
print(json.dumps(r))
' "$1" "$2"
}

# Only an explicitly terminal value frees a slot. Anything else holds one — `idle`
# included, since a waiting session still holds work and counting it free dispatches past
# the cap — and a value outside the known vocabulary is named, so a change in what
# `claude agents --json` emits is a visible line rather than a silent wedge.
TERMINAL="done gone stopped completed cancelled failed error exited"
holds_slot() { # <state> <session-id> -> 0 holds a slot, 1 frees it
  local t
  for t in $TERMINAL; do [ "$1" = "$t" ] && return 1; done
  case "$1" in
    working|blocked|unknown) ;;
    *) echo "agent-sessions: unrecognised state '$1' for session $2 — counted live" >&2 ;;
  esac
  return 0
}

case "$1" in
  state)
    [ $# -eq 2 ] || usage
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    state_of "$2" "$json" || { echo "agent-sessions: could not read the session list" >&2; exit 2; }
    ;;

  states|listing)
    mode="$1"; shift; secs=20
    if [ "${1:-}" = --timeout ]; then secs="${2:-}"; shift 2 || usage; fi
    case "$secs" in ''|*[!0-9]*) usage ;; esac
    elsewhere=()
    if [ "$mode" = states ] && [ "${1:-}" = --instance ]; then
      [ $# -ge 2 ] && [ -d "$2" ] || usage
      map="$(recorded_sessions "$2")"; shift 2; here_ids=()
      for i; do
        f="$(I="$i" awk -F '\t' '$1 == ENVIRON["I"] || index($1, ENVIRON["I"] "-") == 1 { print $2; exit }' <<<"$map")"
        p=""; [ -z "$f" ] || p="$(recorded_profile "$f")"
        if [ -z "$p" ] || { readable "$p" && [ "$(cd "$p" && pwd -P)" = "$(cur_profile)" ]; }; then here_ids+=("$i")
        else elsewhere+=("$i"$'\t'"$f"); fi
      done
      set -- ${here_ids[@]+"${here_ids[@]}"}
      if [ $# -eq 0 ] && [ ${#elsewhere[@]} -gt 0 ]; then
        for e in "${elsewhere[@]}"; do states_elsewhere "$e"; done
        exit 0
      fi
    fi
    if [ "$mode" = states ]; then [ $# -ge 1 ] || usage; else [ $# -eq 0 ] || usage; fi
    [ -n "${AB_SESSIONS_LISTING:-}" ] || command -v claude >/dev/null 2>&1 \
      || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    PYTHONPATH="$here" python3 - "$mode" "$secs" "$@" <<'PY' || { echo "agent-sessions: could not read the session list" >&2; exit 2; }
import json, os, re, subprocess, sys
from pid_alive import alive
try:
    saved = os.environ.get("AB_SESSIONS_LISTING")
    raw = open(saved, "rb").read() if saved else subprocess.run(["claude", "agents", "--json", "--all"],
        check=True, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        timeout=int(sys.argv[2])).stdout
    rows = json.loads(raw)
    assert isinstance(rows, list)
    # `[]` is a real answer under `--all`; a row we cannot read is not — one bad row
    # among good ones could be the tracked session, and would read `working`.
    assert all(isinstance(r, dict) and isinstance(r.get("sessionId"), str) and r["sessionId"]
               and (r.get("state") or r.get("status")) for r in rows)
except Exception:
    sys.exit(2)
if sys.argv[1] == "listing":
    sys.stdout.buffer.write(raw)
    sys.exit(0)
word = lambda v: re.sub(r"[^A-Za-z0-9_-]", "", str(v)) or "unknown"
try:
    roster = json.load(open(os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"),
                                         "daemon", "roster.json"))).get("workers") or {}
    roster = {str(w.get("sessionId")): w.get("pid") for w in roster.values() if isinstance(w, dict)}
except Exception:
    roster = {}
for want in sys.argv[3:]:
    out = ["gone"]
    for r in rows:
        sid = r["sessionId"]
        if want == r.get("id") or want == sid or sid.split("-")[0] == want:
            out = [word(r.get("state") or r.get("status"))] + ([word(r["status"])] if r.get("state") and r.get("status") else [])
            # The registry keeps saying `working` after its process dies; only a pid says otherwise.
            if out[0] in ("working", "blocked") and not (alive(r.get("pid")) or alive(roster.get(sid))):
                out[0] = "dead"
            break
    print(want, *out)
PY
    for e in ${elsewhere[@]+"${elsewhere[@]}"}; do states_elsewhere "$e"; done
    ;;

  save)
    [ $# -eq 2 ] && [ -d "$2" ] || usage
    . "$here/bundle-paths.sh" || exit 2
    f="$2/$AB_SESSIONS_SAVED"; d="$(dirname "$f")"
    mkdir -p "$d" 2>/dev/null && { [ -f "$d/.gitignore" ] || printf '*\n' > "$d/.gitignore"; } || exit 2
    if AB_SESSIONS_LISTING="" bash "$0" listing > "$f.$$" 2>/dev/null \
       && bash "$here/merge-hold.sh" marks "$2" > "$d/marks.$$" 2>/dev/null \
       && mv -f "$d/marks.$$" "$d/marks" && mv -f "$f.$$" "$f"; then exit 0; fi
    rm -f "$f.$$" "$f" "$d/marks.$$" "$d/marks"
    echo "agent-sessions: no listing saved — merge rows hold as session unknown until one is" >&2
    exit 2
    ;;

  row)
    [ $# -eq 2 ] || usage
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    match_of "$2" "$json"
    ;;

  full|resolve)
    [ $# -eq 2 ] || usage
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    row="$(match_of "$2" "$json")"; rc=$?
    [ $rc -eq 3 ] && exit 2
    [ $rc -eq 0 ] || exit $rc
    python3 -c 'import json, sys; print(json.loads(sys.argv[1])["sessionId"])' "$row"
    ;;

  stalled)
    [ $# -eq 2 ] || [ $# -eq 4 ] || usage
    projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
    if [ $# -eq 4 ]; then [ "$3" = "--projects-dir" ] || usage; projects="$4"; fi
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    row="$(match_of "$2" "$json" 2>/dev/null)"; rc=$?
    case $rc in 1|3) echo "not-stalled unresolved"; exit 1 ;; esac
    [ $rc -eq 0 ] || exit 2
    # Every resume mints a new id (measured on CLI 2.1.295), so `startedAt` IS the resume.
    python3 - "$row" "$projects" <<'PY'
import glob, json, os, sys
from datetime import datetime
r, projects = json.loads(sys.argv[1]), sys.argv[2]
sid, started = r["sessionId"], r.get("startedAt")
state = str(r.get("state") or r.get("status") or "")
if state != "blocked":
    print("not-stalled " + (state or "unknown"))
    sys.exit(1)
# A login or other live prompt parks a fresh round too, so it stays the human's.
if r.get("waitingFor"):
    print("not-stalled waiting-for")
    sys.exit(1)
if not isinstance(started, (int, float)) or isinstance(started, bool):
    sys.exit(2)
found = glob.glob(os.path.join(glob.escape(projects), "*", sid + ".jsonl"))
if len(found) > 1:
    sys.exit(2)
try:
    lines = open(found[0], encoding="utf-8").read().splitlines() if found else []
except (OSError, UnicodeDecodeError):
    sys.exit(2)
for i, line in enumerate(lines):
    try:
        e = json.loads(line)
    except ValueError:
        # Only a half-written LAST line is expected; any other could be hiding a turn.
        if i == len(lines) - 1:
            continue
        sys.exit(2)
    if not isinstance(e, dict) or e.get("type") != "assistant":
        continue
    try:
        t = datetime.fromisoformat(str(e.get("timestamp")).replace("Z", "+00:00")).timestamp()
    except ValueError:
        sys.exit(2)
    if t * 1000 >= started:
        print("not-stalled took-a-turn")
        sys.exit(1)
print("stalled " + sid)
PY
    ;;

  prompt-stall)
    [ $# -ge 4 ] && [ "$3" = --limit ] && [[ "$4" =~ ^[0-9]+$ ]] || usage
    sid_in="$2"; limit="$4"; shift 4
    projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"; ptask=""; store=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --projects-dir) [ $# -ge 2 ] || usage; projects="$2"; shift 2 ;;
        --task) [ $# -ge 2 ] || usage; ptask="$2"; shift 2 ;;
        --record) [ $# -ge 2 ] || usage; store="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ "$limit" -gt 0 ] || { echo "not-prompt off"; exit 1; }
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    row="$(match_of "$sid_in" "$json" 2>/dev/null)"; rc=$?
    case $rc in 1|3) echo "not-prompt unresolved"; exit 1 ;; esac
    [ $rc -eq 0 ] || exit 2
    PYTHONPATH="$here" python3 - "$row" "$projects" "$limit" "$ptask" "$store" <<'PY'
import json, sys
import prompt_pending as pp
r, projects, limit, task, store = json.loads(sys.argv[1]), sys.argv[2], int(sys.argv[3]), *sys.argv[4:6]
try:
    why, c = pp.call(r, projects, pp.woke_at(task, r["sessionId"]) if task else 0)
    if why:
        print("not-prompt " + why); sys.exit(1)
    if not pp.past(c, limit):
        print("not-prompt under-limit %d" % pp.minutes(c)); sys.exit(1)
    rid = pp.record(store, r, c) if store else ""
except Exception:
    sys.exit(2)
print(("prompt-stall %s %d %s %s" % (r["sessionId"], pp.minutes(c), c[1], rid)).rstrip())
PY
    ;;

  recorded)
    [ $# -eq 3 ] || [ $# -eq 5 ] || usage
    task="$3"; jobs="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs"
    if [ $# -eq 5 ]; then [ "$4" = "--jobs-dir" ] || usage; jobs="$5"; fi
    [ -f "$task" ] || { echo "agent-sessions: no such task document: $task" >&2; exit 2; }
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    row="$(match_of "$2" "$json" 2>/dev/null)"; rc=$?
    [ $rc -eq 3 ] && { echo "not-blocked gone"; exit 1; }
    [ $rc -eq 0 ] || exit 2
    st="$(python3 -c 'import json, sys; r = json.loads(sys.argv[1]); print(r.get("state") or r.get("status") or "unknown")' "$row")" || exit 2
    sid="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["sessionId"])' "$row")" || exit 2
    [ "$st" = blocked ] || { echo "not-blocked $st"; exit 1; }
    # Only a blocked session reaches the host read check-dispatch may make; it never calls back here.
    bash "$(dirname "${BASH_SOURCE[0]:-$0}")/check-dispatch.sh" "$task" >/dev/null 2>&1 </dev/null; cd_rc=$?
    [ $cd_rc -eq 0 ] || { echo "unrecorded $sid check-dispatch=$cd_rc"; exit 1; }
    # A Claude Code internal (2.1.296-2.1.304): `needs` is what the session waits on — since
    # 2.1.301 the jobs its round left the human, which step 4 hands to session-handoff.sh (it
    # re-reads `waitingFor` itself) —
    # and `suggestedReply` a turn that ENDED addressing the human. Anything less stays the human's.
    python3 - "$row" "$jobs" <<'PY'
import json, os, sys
r, jobs = json.loads(sys.argv[1]), sys.argv[2]
sid = r["sessionId"]
if r.get("waitingFor"):
    print("prompt %s waiting-for" % sid); sys.exit(1)
p = os.path.join(jobs, str(r.get("id") or sid.split("-")[0]), "state.json")
try:
    d = json.load(open(p, encoding="utf-8"))
except FileNotFoundError:
    print("prompt %s no-job-record" % sid); sys.exit(1)
except (OSError, ValueError):
    sys.exit(2)
if not isinstance(d, dict):
    sys.exit(2)
if d.get("needs"):
    print("prompt %s needs" % sid); sys.exit(1)
if not d.get("suggestedReply"):
    print("prompt %s no-finished-turn" % sid); sys.exit(1)
print("recorded " + sid)
PY
    ;;

  children)
    [ $# -eq 2 ] || [ $# -eq 4 ] || usage
    jobs="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs"
    if [ $# -eq 4 ]; then [ "$3" = "--jobs-dir" ] || usage; jobs="$4"; fi
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    row="$(match_of "$2" "$json" 2>/dev/null)" || exit 2
    # `claude agents --json` carries no child field (CLI 2.1.325); the job record's
    # `inFlight.tasks` counts forks, `Agent` children and background shells (`queued` stays 1
    # on a finished job). `state` comes from the same read, so a child ending between two
    # reads cannot pair "blocked" with "nothing running".
    python3 - "$row" "$jobs" <<'PY'
import json, os, sys
r, jobs = json.loads(sys.argv[1]), sys.argv[2]
w = "yes" if r.get("waitingFor") else "no"
n, st = "unread", "-"
try:
    d = json.load(open(os.path.join(jobs, str(r.get("id") or r["sessionId"].split("-")[0]), "state.json"), encoding="utf-8"))
    t = d["inFlight"]["tasks"]
    if isinstance(t, int) and not isinstance(t, bool) and t >= 0:
        n, st = str(t), "".join(ch for ch in str(d.get("state") or "") if ch.isalnum() or ch in "-_") or "-"
except Exception:
    pass
print("waiting=%s children=%s job=%s" % (w, n, st))
PY
    ;;

  in-flight)
    [ $# -eq 2 ] || usage
    root="$2"
    [ -d "$root" ] || { echo "agent-sessions: no such bundle root: $root" >&2; exit 2; }
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }

    live=0
    for task in "$root"/projects/*/tasks/*.md; do
      [ -f "$task" ] || continue
      fm="$(awk 'NR==1 && $0!="---" {exit} /^---$/ {n++; if (n==2) exit; next} n==1' "$task")"
      # Terminal tasks only are skipped, never "not in-progress": a `qa-reviewer` on an
      # `in-review` task and a rolled-back `ready` task whose spawn actually survived both
      # hold a real slot, and the SESSION's own state is what decides — not the document's.
      case "$(printf '%s\n' "$fm" | sed -n 's/^status:[[:space:]]*//p' | head -1)" in
        done|cancelled) continue ;;
      esac
      sid="$(printf '%s\n' "$fm" | sed -n 's/^session:[[:space:]]*//p' | head -1 \
             | tr -d '"'"'"' ' | sed 's/#.*$//')"
      [ -n "$sid" ] || continue
      p="$(recorded_profile "$task")"
      if [ -n "$p" ] && ! { readable "$p" && [ "$(cd "$p" && pwd -P)" = "$(cur_profile)" ]; }; then
        st="$(bash "$0" --profile "$p" state "$sid" 2>/dev/null)"
        case $? in 0|4) ;; *) echo "agent-sessions: could not read the session list under $p" >&2; exit 2 ;; esac
      else
        st="$(state_of "$sid" "$json")" || { echo "agent-sessions: could not read the session list" >&2; exit 2; }
      fi
      holds_slot "$st" "$sid" && live=$((live+1))
      printf '%-8s %s  %s\n' "$st" "$sid" "$task" >&2
    done
    printf '%s\n' "$live"
    ;;

  view|working|dead-ids|stop-ids)
    mode="$1"; root="${2:-}"; summary=0
    case "$mode" in
      view) [ $# -ge 2 ] && [ $# -le 3 ] || usage ;;
      working) [ $# -eq 2 ] || usage; summary=working ;;
      *) [ $# -eq 2 ] || usage; summary=dead ;;
    esac
    [ "$mode" = stop-ids ] && summary=stop
    if [ $# -eq 3 ]; then
      case "$3" in --summary) summary=1 ;; --counts) summary=counts ;; *) usage ;; esac
    fi
    [ -d "$root" ] || { echo "agent-sessions: no such bundle root: $root" >&2; exit 2; }
    json="$(sessions_json)" || { echo "agent-sessions: no \`claude\` on PATH" >&2; exit 2; }
    wtroot="$(bash "$here/resolve-config.sh" --instance "$root" worktreeRoot 2>/dev/null)" || wtroot=""
    if [ -z "$wtroot" ]; then
      rr="$(bash "$here/resolve-config.sh" --instance "$root" reposRoot 2>/dev/null)" || rr=""
      [ -n "$rr" ] && wtroot="$rr/_wt"
    fi
    skip=""; bounds=""; self=""
    if [ "$mode" = dead-ids ] || [ "$mode" = stop-ids ]; then
      . "$here/bundle-paths.sh" || exit 2
      self="${CLAUDE_CODE_SESSION_ID:-} $(sed -n 's/^session:[[:space:]]*//p' "$root/$AB_LOCK" 2>/dev/null)"
      skip="$self"
      for k in maxIdleMinutes:120 maxBgRoundMinutes:240 maxStalledMinutes:30 maxPromptMinutes:15 maxBlockedMinutes:60; do
        v="$(bash "$here/resolve-config.sh" --instance "$root" "${k%%:*}" 2>/dev/null)" || v=""
        bounds="$bounds ${v:-${k#*:}}"
      done
    fi
    if [ "$summary" = counts ]; then
      . "$here/bundle-paths.sh" || exit 2
      self="$(sed -n 's/^session:[[:space:]]*//p' "$root/$AB_LOCK" 2>/dev/null)"
    fi
    # `<worktree> TAB <status> TAB <branch> TAB <task file>` per task that recorded one,
    # terminal tasks included: a merged task's lingering session is still THAT task's session.
    set -- "$root"/projects/*/tasks/*.md
    [ -e "$1" ] || [ -L "$1" ] || set --
    unread=0
    for f; do [ -f "$f" ] && [ -r "$f" ] || unread=1; done
    tasks=""
    [ $# -gt 0 ] && { tasks="$(awk '
      function one(k) { x = $0; sub("^" k ":[[:space:]]*", "", x); sub(/[[:space:]]+#.*$/, "", x); gsub(/["\047\t]/, "", x); return x }
      function flush() { if (v != "") print v "\t" st "\t" br "\t" f; v = "" }
      { sub(/[[:space:]]+$/, "") }
      FNR == 1 { flush(); f = FILENAME; fm = ($0 == "---"); hit = 0; ns = 0; nb = 0; st = ""; br = ""; next }
      fm && $0 == "---" { fm = 0; flush(); next }
      fm && /^status:/ { st = ns++ ? "" : one("status") }
      fm && /^branch:/ { br = nb++ ? "" : one("branch") }
      fm && !hit && /^worktree:/ { hit = 1; v = one("worktree") }
      END { flush() }' "$@" 2>/dev/null)" || unread=1; }
    # A session a task records is that task's to stop (session-handoff.sh), wherever its cwd.
    # `<session> TAB <status> TAB <task file>` per task that records a session.
    recs=""
    [ "$mode" != view ] && [ $# -gt 0 ] && { recs="$(awk '
      function flush() { if (v != "") print v "\t" st "\t" f; v = "" }
      { sub(/[[:space:]]+$/, "") }
      FNR == 1 { flush(); f = FILENAME; fm = ($0 == "---"); st = ""; next }
      fm && $0 == "---" { fm = 0; flush(); next }
      fm && /^status:/ { st = $0; sub(/^status:[[:space:]]*/, "", st); sub(/[[:space:]]+#.*$/, "", st); gsub(/["\047]/, "", st) }
      fm && /^session:/ { v = $0; sub(/^session:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v); gsub(/["\047]/, "", v) }
      END { flush() }' "$@" 2>/dev/null)" || unread=1; }
    case "$mode" in dead-ids|stop-ids) [ "$unread" = 0 ] \
      || { echo "agent-sessions: a task file is unreadable — nothing selected" >&2; exit 2; } ;; esac
    skip="$skip $(printf '%s\n' "$recs" | cut -f1)"
    qa=""; [ "$mode" = stop-ids ] && qa="$(awk '{ print $2 }' "$root/$AB_DIR/.qa-dispatch/sessions" 2>/dev/null)"
    out="$(python3 "$here/agent-sessions-classify.py" "$json" "$root" "$wtroot" "$TERMINAL" "$summary" "$tasks" \
      "$skip" "$recs" "$self" "$bounds" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" \
      "$root/${AB_TICK_START:-}/heads" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jobs" "$qa")"; crc=$?
    [ $crc -eq 0 ] || { [ $crc -eq 3 ] && [ "$mode" = stop-ids ]; } \
      || { echo "agent-sessions: could not read the session list" >&2; exit 2; }
    case "$mode" in view|working) printf '%s\n' "$out"; exit 0 ;; esac
    # The daemon's roster is the second liveness witness; an unreadable entry keeps the row.
    printf '%s\n' "$out" | while read -r sid short a cls task; do
      [ -n "$sid" ] || continue
      if [ "${cls:-dead}" = dead ]; then
        w="$(bash "$0" worker "$sid" 2>/dev/null)"; rc=$?
        if [ $rc -eq 0 ]; then ps -p "${w##* }" >/dev/null 2>&1 && continue
        elif [ $rc -ne 1 ]; then continue; fi
      fi
      echo "$sid $short $a${cls:+ $cls $task}"
    done
    exit $crc
    ;;

  worker)
    [ $# -eq 2 ] || [ $# -eq 4 ] || usage
    roster="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/daemon/roster.json"
    if [ $# -eq 4 ]; then [ "$3" = "--roster" ] || usage; roster="$4"; fi
    [ -f "$roster" ] || exit 1
    python3 - "$2" "$roster" <<'PY'
import json, sys
want = sys.argv[1]
try:
    workers = json.load(open(sys.argv[2])).get("workers")
    assert isinstance(workers, dict)
except Exception:
    sys.exit(2)
hits = []
for w in workers.values():
    sid = str(w.get("sessionId") or "") if isinstance(w, dict) else ""
    if sid and want in (sid, sid.split("-")[0]):
        hits.append(w)
if not hits:
    sys.exit(1)
pid = hits[0].get("pid")
if len(hits) > 1 or not isinstance(pid, int) or isinstance(pid, bool) or pid <= 1:
    sys.exit(2)
print("worker", str(hits[0]["sessionId"]).split("-")[0], pid)
PY
    ;;

  alive) [ $# -eq 2 ] || usage; exec python3 "$here/pid_alive.py" "$2" ;;

  resume-id)
    [ $# -eq 3 ] || usage
    out="$3"; [ "$out" = - ] && out="$(cat)"
    new="$(python3 - "$2" "$out" <<'PY'
import re, sys
rec, out = sys.argv[1].split("-")[0], sys.argv[2]
bg = set(re.findall(r"backgrounded\s*·\s*([0-9a-f]{8})\b", out))
cp = set(re.findall(r"started a copy as ([0-9a-f]{8})\b", out))
if len(bg) != 1 or len(cp) > 1 or (cp and cp != bg):
    sys.exit(2)
new = bg.pop()
if new == rec and cp:
    sys.exit(2)
print("" if new == rec else new)
PY
)" || { echo "agent-sessions: no single \`backgrounded · <id>\` line in the resume's output" >&2; exit 2; }
    [ -n "$new" ] || { echo "same $2"; exit 0; }
    uuid="$(bash "$0" full "$new" 2>/dev/null)" || { echo "unresolved $new"; exit 1; }
    echo "copy $uuid"
    ;;

  profile) [ $# -eq 1 ] || usage; cur_profile ;;

  remember|forget|profile-of)
    [ $# -eq 3 ] && [ -d "$2" ] && sid_ok "$3" || usage
    s="$(store_of "$2")" || exit 2
    case "$1" in
      remember)
        mkdir -p "$s" && { [ -f "${s%/*}/.gitignore" ] || printf '*\n' > "${s%/*}/.gitignore"; } \
          && cur_profile > "$s/$3.$$" && mv -f "$s/$3.$$" "$s/$3" || exit 2 ;;
      forget)
        f="$(rec_files "$s" "$3")"
        case "$f" in
          '') echo "agent-sessions: no profile recorded for $3" >&2; exit 1 ;;
          *$'\n'*) echo "agent-sessions: more than one record matches $3 — give the full id" >&2; exit 1 ;;
        esac
        rm -f "$f" || exit 2
        echo "forgot $3" ;;
      profile-of) profile_for "$2" "$3" ;;
    esac
    ;;

  resumable)
    [ $# -eq 2 ] && [ -f "$2" ] || usage
    sid="$(doc_session "$2")"; [ -n "$sid" ] || { echo "leave no-session"; exit 0; }
    rd="$2"; trap '[ $? -eq 2 ] || unknown_clear' EXIT
    unknown_clear() { local r d; r="$(bundle_of "$rd")" && d="$(cd "$(dirname "$rd")" && pwd)/${rd##*/}" \
      && bash "$here/step4-hold.sh" clear unknown "${d#"$r"/}@${sid:0:8}" --instance "$r" >/dev/null 2>&1; }
    p="$(recorded_profile "$2")"; cur="$(cur_profile)"
    if [ -n "$p" ]; then readable "$p" && p="$(cd "$p" && pwd -P)" || { echo unknown; exit 4; }; fi
    P=(bash "$0" --profile "${p:-$cur}")
    row="$("${P[@]}" row "$sid" 2>/dev/null)"; rc=$?
    case $rc in 0) ;; 3) echo "leave gone"; exit 0 ;; *) echo unknown; exit 2 ;; esac
    read -r st uuid <<<"$(python3 -c 'import json, sys; r = json.loads(sys.argv[1]); print(r.get("state") or r.get("status") or "working", r["sessionId"])' "$row" 2>/dev/null)"
    [ -n "${uuid:-}" ] || { echo unknown; exit 2; }
    case "$st" in done|stopped) ;; *) echo "leave ${st//[^A-Za-z0-9_-]/}"; exit 0 ;; esac
    [ -n "$p" ] && [ "$p" != "$cur" ] || { echo resume; exit 0; }
    short="${uuid%%-*}"
    "${P[@]}" worker "$uuid" >/dev/null 2>&1; rc=$?
    case $rc in 1) ;; 0) echo "leave worker-live"; exit 0 ;; *) echo unknown; exit 2 ;; esac
    c="$("${P[@]}" children "$uuid" 2>/dev/null)" || { echo unknown; exit 2; }
    j="${c##* job=}"; c="${c#* children=}"; c="${c%% *}"
    if [ "$c" = unread ]; then
      python3 - "$row" "$p/jobs" 2>/dev/null <<'PY' && c=0 && j=done
import json, os, sys
r = json.loads(sys.argv[1])
d = json.load(open(os.path.join(sys.argv[2], str(r.get("id") or r["sessionId"].split("-")[0]), "state.json"), encoding="utf-8"))
sys.exit(0 if isinstance(d, dict) and d.get("state") in ("stopped", "done") and "inFlight" not in d else 1)
PY
    fi
    case "$c:$j" in 0:stopped|0:done) ;; :*|*[!0-9]*:*|0:*) echo unknown; exit 2 ;; *) echo "leave children-in-flight"; exit 0 ;; esac
    case "$(grep -oE "fresh round (for|refused|not spawned for) $short" "$2" | tail -n 1)" in
      "fresh round for "*)
        wt="$(doc_field "$2" worktree)"
        lst="$(bash "$0" listing 2>/dev/null)" || { echo unknown; exit 2; }
        python3 -c '
import json, os, sys
try:
    rows, wt, old, terminal = json.loads(sys.argv[1]), os.path.realpath(sys.argv[2]), sys.argv[3], sys.argv[4].split()
    live = any(r["sessionId"] != old and isinstance(r.get("cwd"), str) and r["cwd"] and os.path.realpath(r["cwd"]) == wt
               and str(r.get("state") or r.get("status")) not in terminal for r in rows)
except Exception:
    sys.exit(2)
sys.exit(0 if live else 1)' "$lst" "${wt:-/nonexistent}" "$uuid" "$TERMINAL"
        case $? in 0) echo "leave fresh-round-pending"; exit 0 ;; 1) ;; *) echo unknown; exit 2 ;; esac ;;
    esac
    echo "fresh $uuid"
    ;;

  profiles)
    [ $# -eq 2 ] && [ -d "$2" ] || usage
    s="$(store_of "$2")" || exit 2
    for f in "$s"/*; do
      [ -f "$f" ] || continue
      p="$(head -n1 "$f")"; [ -n "$p" ] && readable "$p" && (cd "$p" && pwd -P)
    done | sort -u | grep -vxF "$(cur_profile)"
    exit 0
    ;;

  logs)
    n=200
    if [ $# -eq 4 ] && [ "$3" = --lines ]; then n="$4"; elif [ $# -ne 2 ]; then usage; fi
    [[ "$n" =~ ^[1-9][0-9]{0,5}$ ]] || usage
    command -v claude >/dev/null 2>&1 || exit 2
    claude logs "${2%%-*}" </dev/null | python3 -c '
import re, sys
keep, cap = int(sys.argv[1]), 16384 - 160
raw = sys.stdin.buffer.read().decode("utf-8", "replace")
TOK = re.compile(r"\x1b\[([0-?]*)[ -/]*([@-~])|\x1b[\]PX^_][^\x07\x1b]*(?:\x07|\x1b\\)?|\x1b[ -/]*[0-~]"
                 r"|([\x00-\x1f\x7f-\x9f])|([^\x00-\x1f\x7f-\x9f]{1,4096})")
high = max([24] + [int(h) for h in re.findall(r"\x1b\[(\d{1,3})(?:;\d*)?[Hf]", raw)])
lines, top, row, col = [""], 0, 0, 0
for m in TOK.finditer(raw):
    arg, csi, ctl, text = m.groups()
    n = [min(int(x), 999) if re.fullmatch("[0-9]{1,9}", x) else 0 for x in (arg or "").split(";")] + [0]
    k = max(n[0], 1)
    if text:
        if col + len(text) > 4096:
            row, col = row + 1, 0
            lines.extend([""] * (row + 1 - len(lines)))
        old = lines[row].ljust(col)
        lines[row] = old[:col] + text + old[col + len(text):]
        col += len(text)
    elif ctl == "\n": row, col = row + 1, 0
    elif ctl == "\r": col = 0
    elif ctl == "\b": col = max(0, col - 1)
    elif ctl == "\t": col += 8 - col % 8
    elif csi in ("H", "f"): row, col = top + k - 1, max(n[1], 1) - 1
    elif csi == "d": row = top + k - 1
    elif csi == "G": col = k - 1
    elif csi == "C": col += k
    elif csi == "D": col = max(0, col - k)
    elif csi in ("B", "E"): row = min(row + k, top + high - 1)
    elif csi in ("A", "F"): row = max(top, row - k)
    elif csi == "K": lines[row] = [lines[row][:col], " " * col + lines[row][col:], ""][min(n[0], 2)]
    elif csi == "J" and n[0] in (2, 3): lines[top:] = []
    elif csi == "J" and n[0] == 0: lines[row:] = [lines[row][:col]]
    if csi in ("E", "F"): col = 0
    lines.extend([""] * (row + 1 - len(lines)))
    top = max(top, row - high + 1)
lines = [x.rstrip() for x in lines]
while lines and not lines[-1]: lines.pop()
full = "".join(x + "\n" for x in lines).encode()
tail = "".join(x + "\n" for x in lines[-keep:]).encode()[-cap:].decode("utf-8", "ignore")
size, shown = len(tail.encode()), tail.count("\n")
sys.stdout.buffer.write((tail + "-- agent-sessions logs: cut %d of %d lines, %d of %d bytes\n"
                         % (len(lines) - shown, len(lines), len(full) - size, len(full))).encode())
' "$n"
    rc=("${PIPESTATUS[@]}"); [ "${rc[0]}" -ne 0 ] || [ "${rc[1]}" -eq 0 ] || exit 2
    exit "${rc[0]}" ;;

  stop)
    [ $# -eq 2 ] || usage; command -v claude >/dev/null 2>&1 || exit 2
    claude stop "${2%%-*}" </dev/null; rc=$?
    if [ $rc -eq 0 ] && sid_ok "$2" && r="$(cmd_bundle)" && s="$(store_of "$r")"; then
      mkdir -p "${s%/*}/stops" 2>/dev/null && { [ -f "${s%/*}/.gitignore" ] || printf '*\n' > "${s%/*}/.gitignore"; } \
        && : > "${s%/*}/stops/${2%%-*}"
    fi
    exit $rc ;;

  # An Agent-tool subagent runs inside a session, so `claude agents` never lists it; its
  # transcript (<project dir>/<session>/subagents/agent-<id>.jsonl, a Claude Code internal)
  # gaining entries is the only sign it works: the newest `timestamp` in its tail, since the
  # client re-touches an old session's files without writing to them. DISPLAY ONLY — the
  # pane and the status band: nothing here holds a slot, so in-flight, stop-ids, dead-ids
  # and the sweep never read it.
  # No folder, no meta, a parse failure: nothing, exit 0.
  in-session)
    [ $# -eq 2 ] || [ $# -eq 4 ] || usage
    win=120
    if [ $# -eq 4 ]; then [ "$3" = "--window" ] || usage; win="$4"; fi
    case "$win" in ''|*[!0-9]*) usage ;; esac
    . "$here/bundle-paths.sh" || exit 0
    dir="$(ab_project_dir "$2")" || exit 0
    [ -d "$dir" ] || exit 0
    python3 - "$dir" "$win" <<'PY' || true
import glob, json, os, re, sys, time
from datetime import datetime
d, win, now = sys.argv[1], int(sys.argv[2]), time.time()

def stamp(line):
    try:
        e = json.loads(line)
        t = e.get("timestamp") if isinstance(e, dict) else None
        return datetime.fromisoformat(str(t).replace("Z", "+00:00")).timestamp() if isinstance(t, str) else None
    except Exception:
        return None

def newest(f):
    with open(f, "rb") as fh:
        size = fh.seek(0, os.SEEK_END)
        chunk = 256 << 10
        while True:
            start = max(0, size - chunk)
            fh.seek(start)
            lines = fh.read(size - start).split(b"\n")
            if start:
                lines = lines[1:]
            ts = [t for t in map(stamp, lines) if t is not None]
            if ts or not start or chunk >= 4 << 20:
                return max(ts) if ts else None
            chunk *= 2

for f in sorted(glob.glob(os.path.join(glob.escape(d), "*", "subagents", "agent-*.jsonl"))):
    try:
        if now - os.stat(f).st_mtime > win:
            continue
        with open(f[:-len(".jsonl")] + ".meta.json", encoding="utf-8") as fh:
            m = json.load(fh)
        if not isinstance(m, dict):
            continue
        t = newest(f)
    except Exception:
        continue
    if t is None or now - t > win:
        continue
    kind = re.sub(r"[^A-Za-z0-9:_.-]", "", str(m.get("agentType") or "")) or "agent"
    desc = m.get("description")
    desc = " ".join(re.sub(r"[\x00-\x1f\x7f]", " ", desc).split())[:120] if isinstance(desc, str) else ""
    print(kind + "\t" + desc)
PY
    exit 0
    ;;

  -h|--help) sed -n '3,113p' "$0"; exit 0 ;;
  *) usage ;;
esac
