#!/usr/bin/env bash
#
# park-session.sh — park a task whose session is lost, and check it again before its next round.
#
#   park-session.sh park <task-doc> <full-exit> <session>   step 4: status blocked + one `parked:` note
#   park-session.sh recheck <task-doc>                       step 3: before a round on a task unblocked from a park
#   park-session.sh note <task-doc>                          the `parked:` note a blocked task renders, if current
#
# Exit 0 done (recheck: dispatch, the note on stdout) · 1 refused, written nothing (park: not ready/in-progress
# with an empty `pr:`; recheck: re-parked or recorded in-review; note: none) · 2 usage or unknown (park and
# recheck: a recorded profile this clone cannot use, so never an unblock) · 3 a write failed.
# Note grammar and reasoning: docs/pm-design.md#step-4.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib/parked-note.sh" || exit 2
usage() { sed -n '5,7p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "park-session: python3 is required" >&2; exit 2; }
[ $# -ge 2 ] || usage
mode="$1"; doc="$2"; shift 2
[ -f "$doc" ] && [ -r "$doc" ] || { echo "park-session: cannot read $doc" >&2; exit 2; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

doc_py() { # <op> [args...] — read or write the task document
  python3 - "$doc" "$@" <<'PY'
import os, re, shutil, sys, tempfile
path, op, args = sys.argv[1], sys.argv[2], sys.argv[3:]
lines = open(path, encoding="utf-8").read().rstrip("\n").split("\n")
close = next((i for i in range(1, len(lines)) if lines[i] == "---"), 0) if lines and lines[0] == "---" else 0
def fm(key):
    for l in lines[1:close]:
        m = re.match(r"%s:\s*(.*?)\s*$" % re.escape(key), l)
        if m:
            v = m.group(1)
            return v[1:-1] if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'" else v
    return ""
def notes():
    at = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
    if at is None: return []
    end = next((i for i in range(at + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
    return [l for l in lines[at + 1:end] if l.strip()]
PARK = re.compile(r"^[-*] (\S+) parked: ")
def returned():
    found = None
    for l in notes():
        if PARK.match(l): found = l
        elif re.match(r"^\* DISPATCH ", l): found = None
    return found
if op == "field":
    print(fm(args[0])); sys.exit(0)
def pr_span():
    p = next((i for i in range(1, close) if lines[i].startswith("pr:")), None)
    if p is None: return None, None
    return p, next((i for i in range(p + 1, close) if re.match(r"[A-Za-z_][\w.-]*\s*:(\s|$)", lines[i])), close)
def uncomment(l):
    q, fresh, i = "", True, 0
    while i < len(l):
        c = l[i]
        if q:
            if q == '"' and c == "\\": i += 1
            elif c == q:
                if q == "'" and l[i + 1:i + 2] == "'": i += 1
                else: q = ""
        elif fresh and c in "\"'": q, fresh = c, False
        elif c == "#" and i and l[i - 1].isspace(): return l[:i]
        else: fresh = c.isspace() or c in ",[-"
        i += 1
    return l
if op == "pr-empty":
    p, end = pr_span()
    region = [] if p is None else [lines[p][3:]] + [re.sub(r"^\s*-(\s|$)", "", l) for l in lines[p + 1:end] if not l.startswith("#")]
    items = ",".join(uncomment(l) for l in region).strip().strip("[]").split(",")
    sys.exit(1 if any(x.strip().strip("\"'") not in ("", "null", "~") for x in items) else 0)
if op == "returned":
    r = returned(); print(r or ""); sys.exit(0 if r else 1)
if op == "write":  # <status> <note> [<pr-url>]
    st = next((i for i in range(1, close) if re.match(r"status:", lines[i])), None)
    if st is None: sys.exit(1)
    lines[st] = "status: " + args[0]
    if len(args) > 2:
        p, end = pr_span()
        if p is None: lines.insert(close, "pr: [%s]" % args[2])
        else:
            lines[p:end] = ["pr: [%s]" % args[2]] + [l for l in lines[p + 1:end] if not l.strip() or l.lstrip().startswith("#")]
    at = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
    if at is None:
        lines += ["", "# Notes", "", args[1]]
    else:
        end = next((i for i in range(at + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
        while end > at + 1 and not lines[end - 1].strip(): end -= 1
        lines[end:end] = (["", args[1]] if end == at + 1 else [args[1]]) + ([""] if end < len(lines) and lines[end].startswith("# ") else [])
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".park.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f: f.write("\n".join(lines) + "\n")
        shutil.copymode(path, tmp); os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp): os.unlink(tmp)
        raise
    sys.exit(0)
sys.exit(2)
PY
}

repo_of() { doc_py field target_repo | sed 's/[[:space:]]*#.*$//' | tr -d "\"'"; }

prs() { # <state> -> `<url> <draft|open|merged|closed>` per PR from `branch:`, newest first; exit 2 unknown
  local br repo out
  br="$(doc_py field branch | tr -d "\"'")"; repo="$(repo_of)"
  [ -n "$br" ] || return 0
  [[ "$br" =~ ^[A-Za-z0-9._/][A-Za-z0-9._/-]*$ ]] && [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || return 2
  command -v gh >/dev/null 2>&1 || return 2
  out="$(gh pr list --repo "$repo" --head "$br" --state "$1" --json url,isDraft,state \
         --jq '.[] | "\(.url) \(if .state == "OPEN" then (if .isDraft then "draft" else "open" end) else (.state | ascii_downcase) end)"' 2>/dev/null)" || return 2
  printf '%s' "$out"
}

checks_of() { # <pr-url> -> pass|fail|pending|unknown
  local err rc
  err="$(bash "$HERE/required-checks.sh" "$1" --checks-only 2>&1 >/dev/null)"; rc=$?
  case $rc in
    0) echo pass ;;
    1) if grep -qE ': (.*,)?(fail|cancel)' <<<"$err"; then echo fail; else echo pending; fi ;;
    *) echo unknown ;;
  esac
}

pr_part() { # <url> <state> -> ` · <url> <state> · checks <c>`
  printf ' · %s %s · checks %s' "$1" "$2" "$(checks_of "$1")"
}

write() { doc_py write "$@" || { echo "park-session: could not write $doc" >&2; exit 3; }; }
SESS=(bash "$HERE/agent-sessions.sh" --profile-of "$doc")
profile_known() {
  "${SESS[@]}" profile >/dev/null 2>&1 \
    || { echo "park-session: $(basename "$doc") has a session whose recorded profile this clone cannot use — session unknown, nothing written" >&2; exit 2; }
}

case "$mode" in
  park)
    [ $# -eq 2 ] || usage
    case "$1" in 1|2) ;; *) usage ;; esac
    st="$(doc_py field status)"; st="${st%% *}"
    case "$st" in ready|in-progress) ;; *) echo "park-session: $(basename "$doc") is ${st:-without a status}, not ready/in-progress — left as it is"; exit 1 ;; esac
    doc_py pr-empty || { echo "park-session: $(basename "$doc") records a PR in pr: — left as it is"; exit 1; }
    profile_known
    list="$(prs open)"; rc=$?
    tail=""
    if [ $rc -ne 0 ]; then tail=" · pr unknown"
    elif [ -n "$list" ]; then read -r u s <<<"$(head -n1 <<<"$list")"; tail="$(pr_part "$u" "$s")"; fi
    line="- $(now) parked: agent-sessions.sh full exit $1 on $2$tail"
    write blocked "$line"; echo "$line" ;;
  note)
    [ $# -eq 0 ] || usage
    parked_note "$doc" ;;
  recheck)
    [ $# -eq 0 ] || usage
    st="$(doc_py field status)"; [ "${st%% *}" = ready ] || exit 0
    last="$(doc_py returned)" || exit 0
    sess="$(sed -nE 's/^.* parked: .* on ([^ ]+)( · .*)?$/\1/p' <<<"$last")"
    unknown() { echo "park-session: could not list PRs from branch: — unknown, nothing written" >&2; exit 2; }
    pr_merged="$(prs merged)" || unknown
    pr_closed="$(prs closed)" || unknown
    pr_open="$(prs open)" || unknown
    if [ -n "$pr_merged" ]; then
      read -r u _ <<<"$(head -n1 <<<"$pr_merged")"
      line="- $(now) parked PR merged: $u recorded in pr:, in-review"
      write in-review "$line" "$u"; echo "$line"; exit 1
    fi
    if [ -z "$pr_open" ] && [ -n "$pr_closed" ] && [[ "$last" != *" parked: pr closed on "* ]]; then
      read -r u _ <<<"$(head -n1 <<<"$pr_closed")"
      line="- $(now) parked: pr closed on $sess · $u closed"
      write blocked "$line"; echo "$line"; exit 1
    fi
    if [ -n "$sess" ]; then
      profile_known
      state="$("${SESS[@]}" state "$sess" 2>/dev/null)" || { echo "park-session: agent-sessions.sh state $sess unknown, nothing written" >&2; exit 2; }
      live=""
      case "$state" in done|gone|stopped|completed|cancelled|failed|error|exited) ;; *[!a-z]*) live=live ;; *) live="$state" ;; esac
      if [ -z "$live" ]; then
        "${SESS[@]}" worker "$sess" >/dev/null 2>&1; wrc=$?
        case $wrc in 0) live=worker ;; 1) ;; *) echo "park-session: agent-sessions.sh worker $sess unknown, nothing written" >&2; exit 2 ;; esac
      fi
      if [ -n "$live" ]; then
        tail=""; [ -z "$pr_open" ] || { read -r u s <<<"$(head -n1 <<<"$pr_open")"; tail="$(pr_part "$u" "$s")"; }
        line="- $(now) parked: session back: $live on $sess$tail"
        write blocked "$line"; echo "$line"; exit 1
      fi
    fi
    echo "$last" ;;
  *) usage ;;
esac
