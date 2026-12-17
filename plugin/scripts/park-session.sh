#!/usr/bin/env bash
#
# park-session.sh — park a task whose session is lost, or advance its draft, and check it again before its next round.
#
#   park-session.sh park <task-doc> <full-exit> <session>   step 4: status blocked + one `parked:` note
#   park-session.sh advance <task-doc>                       step 4: a gone session -> ready|round|park|leave|unknown
#   park-session.sh ready <task-doc>                         step 4 on `ready`: gh pr ready, then pr: + status in-review
#   park-session.sh head <task-doc> [<role>]                 steps 3-4: one `head:` note, the PR head (`none` before a push)
#   park-session.sh recheck <task-doc>                       step 3: before a round on a task unblocked from a park
#   park-session.sh note <task-doc>                          the `parked:` note a blocked task renders, if current
#   park-session.sh fresh <task-doc> [--refused <file>]      step 4, `agent-sessions.sh resumable` not `resume`: `ready` (advance's gate passes on
#                                                            a draft), or `round <assignee>`, `worktree:` and `brief:` after one `fresh round for <uuid>`
#                                                            note; `escalated` (stall-counter.sh, no spawn) on a second round; `--refused`, a file
#                                                            holding step 3's entry for a refused spawn: `refused Q<n>`, the note rewritten as refused
#   park-session.sh unknown <task-doc>                       `resumable` said unknown (fresh does this too): `unknown <n>/2`, the 2nd in a row `unknown Q<n>`, one `do` entry
#
# Exit 0 done (advance: the answer on stdout) · 1 refused, written nothing (park: out of scope; ready: the gate fails; recheck:
# re-parked or recorded in-review; note: none; fresh: `leave <why>` or `resume`) · 2 usage or unknown, written nothing but `unknown`'s · 3 a write failed. Reasoning: docs/pm-design.md#step-4.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib/parked-note.sh" || exit 2
. "$HERE/bundle-paths.sh" || exit 2
usage() { sed -n '5,15p' "$0" >&2; exit 2; }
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
def pr_items():
    p, end = pr_span()
    region = [] if p is None else [lines[p][3:]] + [re.sub(r"^\s*-(\s|$)", "", l) for l in lines[p + 1:end] if not l.startswith("#")]
    items = ",".join(uncomment(l) for l in region).strip().strip("[]").split(",")
    return [x.strip().strip("\"'") for x in items if x.strip().strip("\"'") not in ("", "null", "~")]
if op == "pr-empty":
    sys.exit(1 if pr_items() else 0)
if op == "pr-urls":
    print("\n".join(m.group(1) for m in (re.match(r"(https?://\S+/pull/[0-9]+)(\s*·\s*slice\s+[0-9]+)?$", x) for x in pr_items()) if m)); sys.exit(0)
if op == "returned":
    r = returned(); print(r or ""); sys.exit(0 if r else 1)
STAMP = r"^[-*] (?:DISPATCH )?(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) "
if op == "baseline":  # <role> -> the sha of the newest `head: <role>` note
    found = None
    for l in notes():
        m = re.match(STAMP + r"head: (\S+) ([0-9a-f]{40}|none)$", l)
        if m and m.group(2) == args[0]: found = m.group(3)
    print(found or ""); sys.exit(0 if found else 1)
if op == "round-epoch":  # the newest dispatch, woke, resumed, dispatched or head note, as an epoch
    import calendar, time
    newest = 0
    for l in notes():
        m = re.match(STAMP, l)
        if m and (l.startswith("* DISPATCH ") or re.search(r" (woke|resumed|dispatched) [0-9a-f]{8}-| head: ", l)):
            newest = max(newest, calendar.timegm(time.strptime(m.group(1), "%Y-%m-%dT%H:%M:%SZ")))
    print(newest); sys.exit(0)
if op == "write":  # <status|-> <note> [<pr-url>]
    st = next((i for i in range(1, close) if re.match(r"status:", lines[i])), None)
    if st is None: sys.exit(1)
    if args[0] != "-": lines[st] = "status: " + args[0]
    if len(args) > 2 and args[2] not in [x.split()[0] for x in pr_items()]:
        keep, p = pr_items(), pr_span()[0]
        new = "pr: [%s]" % ", ".join(['"%s"' % x if " " in x else x for x in keep] + [args[2]])
        if p is None: lines.insert(close, new)
        else:
            end = pr_span()[1]
            lines[p:end] = [new] + [l for l in lines[p + 1:end] if not l.strip() or l.lstrip().startswith("#")]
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
  out="$(gh pr list --repo "$repo" --head "$br" --state "$1" --json url,isDraft,state,isCrossRepository \
         --jq '.[] | select(.isCrossRepository | not) | "\(.url) \(if .state == "OPEN" then (if .isDraft then "draft" else "open" end) else (.state | ascii_downcase) end)"' 2>/dev/null)" || return 2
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

write() { doc_py write "$@" || { echo "park-session: could not write $doc" >&2; exit 3; }; [ $# -lt 3 ] || bind "$3"; }
bind() { # <url> — a task split across slice PRs binds it to its slice (slice-bind.sh)
  bash "$HERE/slice-map.sh" hash "$doc" >/dev/null 2>&1; [ $? -ne 3 ] || return 0
  bash "$HERE/slice-bind.sh" "$doc" "$1" >&2 || echo "park-session: $1 is bound to no slice — the gate refuses it until it is" >&2
}
SESS=(bash "$HERE/agent-sessions.sh" --profile-of "$doc")
profile_known() {
  "${SESS[@]}" profile >/dev/null 2>&1 \
    || { echo "park-session: $(basename "$doc") has a session whose recorded profile this clone cannot use — session unknown, nothing written" >&2; exit 2; }
}

TERMINAL_STATES="done gone stopped completed cancelled failed error exited"
docabs="$(cd "$(dirname "$doc")" && pwd -P)/$(basename "$doc")"
bundle() { local d="${docabs%/*}"; while [ "$d" != / ] && [ -n "$d" ] && [ ! -f "$d/instance.config.json" ]; do d="$(dirname "$d")"; done; [ -f "$d/instance.config.json" ] && printf '%s' "$d"; }

view() { # <url> -> `<OPEN|MERGED|CLOSED> <true|false> <head sha>`; exit 2 unknown or a fork's PR
  local out
  command -v gh >/dev/null 2>&1 || return 2
  out="$(gh pr view "$1" --json state,isDraft,headRefOid,isCrossRepository \
         --jq 'if .isCrossRepository then "fork" else "\(.state) \(.isDraft) \(.headRefOid)" end' 2>/dev/null </dev/null)" || return 2
  [[ "$out" =~ ^(OPEN|MERGED|CLOSED)\ (true|false)\ [0-9a-f]{40}$ ]] || return 2
  printf '%s' "$out"
}

the_pr() { # -> `<url> <draft|open> <head>`: a slice task's newest open PR from branch:, one not in pr: first; else an open PR in pr:, or (pr: empty) the newest open from branch:; empty none; 2 unknown
  local u v st dr hd list s sl=""
  sliced_task && sl=1
  if [ -n "$sl" ] || doc_py pr-empty; then
    list="$(prs open)" || return 2
    list="$(R="$(doc_py pr-urls)" awk 'BEGIN { n = split(ENVIRON["R"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") k[a[i]] = 1 }
      { if ($1 in k) old = old $0 "\n"; else print } END { printf "%s", old }' <<<"$list")"
    [ -n "$list" ] || return 0
    read -r u s <<<"$(head -n1 <<<"$list")"
    v="$(view "$u")" || return 2
    read -r _ dr hd <<<"$v"
    [ -z "$sl" ] || { [ "$dr" = true ] && s=draft || s=open; }
    printf '%s %s %s' "$u" "$s" "$hd"; return 0
  fi
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    v="$(view "$u")" || return 2
    read -r st dr hd <<<"$v"
    if [ "$st" = OPEN ]; then [ "$dr" = true ] && s=draft || s=open; printf '%s %s %s' "$u" "$s" "$hd"; return 0; fi
  done <<<"$(doc_py pr-urls)"
}
sliced_task() { bash "$HERE/slice-map.sh" hash "$doc" >/dev/null 2>&1; [ $? -ne 3 ]; }

moved() { # <url> <head> -> 0 moved since the newest `head:` note for assignee:, past any tick rebase; 1 not; 2 no record
  local cur from to f b
  cur="$(doc_py baseline "$(doc_py field assignee | tr -d "\"' ")")" || return 2
  b="$(bundle)" && f="$b/$(ab_rebased "$1")" && [ -f "$f" ] \
    && while read -r from to; do [ "$from" = "$cur" ] && cur="$to"; done < "$f"
  [ "$cur" != "$2" ]
}

threads() { # <url> -> the count of unresolved review threads; 2 unknown
  local out total open
  [[ "$1" =~ ^https://[^/]+/([^/]+)/([^/]+)/pull/([0-9]+)$ ]] || return 2
  out="$(gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100){totalCount nodes{isResolved}}}}}' \
         -f o="${BASH_REMATCH[1]}" -f r="${BASH_REMATCH[2]}" -F n="${BASH_REMATCH[3]}" \
         --jq '.data.repository.pullRequest.reviewThreads | "\(.totalCount) \([.nodes[] | select(.isResolved | not)] | length)"' 2>/dev/null </dev/null)" || return 2
  read -r total open <<<"$out"
  [[ "$total" =~ ^[0-9]+$ && "$open" =~ ^[0-9]+$ ]] && [ "$total" -le 100 ] || return 2
  echo "$open"
}

# A slice task's PR is gated against this task; one not yet in pr: (a draft) against the slice its
# rows name, read once from the host, since the binding is written only once it is ready.
body_gate() { # <url> <head> -> pr-body-clearance.sh's exit
  local n f rc
  bash "$HERE/slice-map.sh" hash "$doc" >/dev/null 2>&1
  case $? in 3) bash "$HERE/pr-body-clearance.sh" "$1" --head "$2" >/dev/null 2>&1; return ;; 0) ;; *) return 2 ;; esac
  [ -z "$(bash "$HERE/slice-map.sh" slice "$doc" "$1" 2>/dev/null)" ] \
    || { bash "$HERE/pr-body-clearance.sh" "$1" --head "$2" --task "$doc" >/dev/null 2>&1; return; }
  f="$(mktemp "${TMPDIR:-/tmp}/park-body.XXXXXX")" || return 2
  gh pr view "$1" --json body -q .body </dev/null > "$f" 2>/dev/null || { rm -f "$f"; return 2; }
  n="$(bash "$HERE/slice-bind.sh" "$doc" "$1" --body-file "$f" --which 2>/dev/null)" || { rc=$?; rm -f "$f"; return $rc; }
  bash "$HERE/pr-body-clearance.sh" --body-file "$f" --task "$doc" --slice "$n" >/dev/null 2>&1; rc=$?
  rm -f "$f"; return $rc
}
gate() { # <url> <head> -> `ok`, or `leave|round|unknown <why>`: the worktree, the body and the threads at that head
  local wt dirty h rc t
  wt="$(doc_py field worktree | sed 's/[[:space:]]*#.*$//' | tr -d "\"'")"
  [ -n "$wt" ] && [ -d "$wt" ] || { echo "leave worktree absent: ${wt:-none recorded}"; return; }
  dirty="$(git -C "$wt" status --porcelain 2>/dev/null)" || { echo "leave worktree unreadable: $wt"; return; }
  [ -z "$dirty" ] || { echo "leave worktree dirty: $wt"; return; }
  h="$(git -C "$wt" rev-parse HEAD 2>/dev/null)"
  [ "$h" = "$2" ] || { echo "leave worktree HEAD ${h:-unknown} is not the PR head $2: unpushed"; return; }
  body_gate "$1" "$2"; rc=$?
  case $rc in 0) ;; 2) echo "leave pr-body-clearance.sh unknown at $2"; return ;; *) echo "round pr-body-clearance.sh exit $rc at $2"; return ;; esac
  t="$(threads "$1")" || { echo "unknown review threads unreadable"; return; }
  [ "$t" -eq 0 ] || { echo "round $t open review thread(s)"; return; }
  echo ok
}

handoff_open() { # 0 an unanswered `do: … hand-off` question or an owed hand-off round; 1 none; 2 unknown
  local open rc
  open="$(bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null)" || return 2
  grep -vF ' --- ' <<<"$open" | grep -qE '^Q[0-9]+: do: .*hand-off [0-9a-f]{8}-[0-9a-f]{8}' && return 0
  bash "$HERE/session-handoff.sh" --owed "$doc" >/dev/null 2>&1; rc=$?
  case $rc in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}

tick_epoch() { local b e; b="$(bundle)" || return 1; e="$(sed -n 's/^epoch:[[:space:]]*//p' "$b/$AB_LOCK" 2>/dev/null | head -n1)"; [[ "$e" =~ ^[0-9]+$ ]] && echo "$e"; }
hold() { local b; b="$(bundle)" || return 0; bash "$HERE/step4-hold.sh" "$1" draft "${docabs#"$b"/}" --instance "$b" >/dev/null 2>&1; }
say() { # <answer> [<why>] — advance's answer on stdout, the why on stderr
  echo "$1"; [ -z "${2:-}" ] || echo "park-session: $(basename "$doc"): $2" >&2
  case "$1" in unknown) exit 2 ;; ready|round) hold clear ;; esac
  exit 0
}
park_now() { # <full-exit> <session> [<url> <state>] — status blocked + the note; prints `park` and the note
  local tail="" line
  [ -z "${3:-}" ] || tail="$(pr_part "$3" "$4")"
  line="- $(now) parked: agent-sessions.sh full exit $1 on $2$tail"
  write blocked "$line"; hold clear; echo park; echo "$line"; exit 0
}
round_now() { # <why> — bounded by stall-counter.sh: at maxStallRounds it parks
  local out rc
  out="$(bash "$HERE/stall-counter.sh" record "$doc" --blocker 'session gone on a draft' 2>&1)"; rc=$?
  case $rc in 0) say round "$1 · $out" ;; 1) park_now "$fx" "$sess" "$u" "$s" ;; *) say unknown "stall-counter.sh exit $rc" ;; esac
}

profile_id() { # <profile dir> -> the first field of the UUID in its path, else 8 hex of its checksum: never the path
  local id; id="$(grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' <<<"$1" | tail -n 1)"
  if [ -n "$id" ]; then printf '%s' "${id%%-*}"; else printf '%08x' "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; fi
}
unknown_open() { # <session> -> 0 an unanswered `do: session unknown` entry names it
  [ -n "$1" ] && grep -qF "do: session unknown ${1:0:8}" "$doc" \
    && bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null | grep -vF ' --- ' | grep -qF "do: session unknown ${1:0:8}"
}
refused_open() { # <bundle> -> `Q<n> <task file>`: an unanswered `dispatch refused:` entry, this task's first; 2 unknown
  local f q
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    q="$(bash "$HERE/fold-answers.sh" --list "$f" open_questions 2>/dev/null)" || return 2
    q="$(grep -vF ' --- ' <<<"$q" | grep -E '^Q[0-9]+: dispatch refused: ')"
    [ -z "$q" ] || { printf '%s %s\n' "$(head -n 1 <<<"$q" | cut -d: -f1)" "$(basename "$f")"; return 0; }
  done <<<"$(grep -lF 'dispatch refused:' "$doc" "$1"/projects/*/tasks/*.md 2>/dev/null)"
  return 0
}
file_q() { # <entry after `Q<n>: `> <the note it replaces|-> <note, @Q@ for Q<n>> <recommendation> <depth 1> <depth 2> <depth 3> -> Q<n>: the entry, its block and the note
  local qn q note tmp="$(dirname "$doc")/.park-session.$$"
  qn="$( { bash "$HERE/fold-answers.sh" --list "$doc" open_questions; bash "$HERE/fold-answers.sh" --list "$doc" answered_questions
           sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$doc"; } 2>/dev/null \
        | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
  q="Q$(( ${qn:-0} + 1 ))"; note="${3//@Q@/$q}"
  cp -p "$doc" "$tmp" || return 3
  bash "$HERE/fold-answers.sh" --add "$tmp" "$q: $1" >/dev/null || { rm -f "$tmp"; return 3; }
  python3 - "$tmp" "$q" "$2" "$note" "${@:4}" <<'PY' || { rm -f "$tmp"; return 3; }
import re, sys
path, q, old, note, rec, d1, d2, d3 = sys.argv[1:9]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].split("\n")
block = ["### " + q, "Recommendation: " + rec, "Options:", "1. " + rec, "Context:",
         "- Depth 1: " + d1, "- Depth 2: " + d2, "- Depth 3: " + d3]
at = next((i for i, l in enumerate(lines) if re.match(r"## Question details\s*$", l)), None)
if at is not None:
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = [""] + block
else:
    n = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
    if n is None:
        while lines and not lines[-1].strip():
            lines.pop()
        lines.extend(["", "## Question details", ""] + block + [""])
    else:
        lines[n:n] = ([""] if n and lines[n - 1].strip() else []) + ["## Question details", ""] + block + [""]
if old == "-":
    n = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
    if n is None:
        lines.extend(["", "# Notes", ""])
        n = len(lines) - 1
    e = next((i for i in range(n + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
    while e > n + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = [note]
else:
    hit = [i for i, l in enumerate(lines) if old in l]
    if not hit:
        sys.exit(1)
    lines[hit[-1]] = note
out = head + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
  [ "$(bash "$HERE/fold-answers.sh" --list "$tmp" open_questions 2>/dev/null | P="$q: ${1%%:*}:" awk 'index($0, ENVIRON["P"]) == 1' | grep -c .)" = 1 ] \
    && [ "$(grep -cF -- "$note" "$tmp")" = 1 ] && mv -f "$tmp" "$doc" || { rm -f "$tmp"; return 3; }
  printf '%s' "$q"
}
file_refusal() { file_q "$1" "fresh round for $2" "- $(now) fresh round refused $2 · @Q@" "${@:3}"; }
unknown_seen() { # <uuid> -> `unknown <n>/2` counted (step4-hold.sh) once per tick, or `unknown Q<n>`: the second tick in a row files the task's one `do` entry
  local b k m e t n st rc q
  b="$(bundle)" || { echo unknown; return 0; }
  k="${docabs#"$b"/}@${1:0:8}"; m="$b/$AB_STEP4_HOLDS/unknown_$(printf '%s' "$k" | tr -c 'A-Za-z0-9._-' '_')"
  e="$(tick_epoch)"; t=""; st=""
  [ -f "$m" ] && IFS=$'\t' read -r _ _ t _ st < "$m"
  if [ -n "$e" ] && [[ "$t" =~ ^[0-9]+$ ]] && [ "$t" -ge "$e" ]; then rc=0; [ "$st" != human ] || rc=3
  else bash "$HERE/step4-hold.sh" set unknown "$k" --instance "$b" >/dev/null 2>&1; rc=$?; fi
  [ $rc -eq 3 ] || { n="$(cut -f4 "$m" 2>/dev/null)"; echo "unknown${n:+ $n/2}"; return 0; }
  q="$(grep -oE "session unknown $1 · Q[0-9]+" "$doc" | tail -n 1)"
  if [ -z "$q" ]; then
    q="$(file_q "do: session unknown $1: agent-sessions.sh resumable answered unknown on two ticks in a row for $(basename "$doc"), so the tick neither resumes nor re-dispatches it. Once the session is over, run agent-sessions.sh forget . $1 from the bundle root, then answer done." - \
          "- $(now) session unknown $1 · @Q@" done \
          "agent-sessions.sh resumable cannot tell whether session $1 still holds a child, so it answers unknown and the tick leaves the task alone." \
          "agent-sessions.sh forget . $1 drops its recorded profile, so the session reads under this one again (D107)." \
          "The tick holds no fresh round or resume for this session while this entry is open.")" || return 3
  fi
  echo "unknown ${q##* }"
}

case "$mode" in
  park)
    [ $# -eq 2 ] || usage
    case "$1" in 1|2) ;; *) usage ;; esac
    st="$(doc_py field status)"; st="${st%% *}"
    case "$st" in ready|in-progress) ;; *) echo "park-session: $(basename "$doc") is ${st:-without a status}, not ready/in-progress — left as it is"; exit 1 ;; esac
    tail=""
    if doc_py pr-empty; then
      profile_known
      list="$(prs open)"; rc=$?
      if [ $rc -ne 0 ]; then tail=" · pr unknown"
      elif [ -n "$list" ]; then read -r u s <<<"$(head -n1 <<<"$list")"; tail="$(pr_part "$u" "$s")"; fi
    else
      p="$(the_pr)" && read -r u s _ <<<"$p" && [ "$st" = in-progress ] && [ "${s:-}" = draft ] \
        || { echo "park-session: $(basename "$doc") records a PR in pr: — left as it is"; exit 1; }
      profile_known
      tail="$(pr_part "$u" "$s")"
    fi
    line="- $(now) parked: agent-sessions.sh full exit $1 on $2$tail"
    write blocked "$line"; echo "$line" ;;
  advance)
    [ $# -eq 0 ] || usage
    st="$(doc_py field status)"; st="${st%% *}"
    [ "$st" = in-progress ] || say leave "status ${st:-none}, not in-progress"
    sess="$(doc_py field session | tr -d "\"' ")"
    [ -n "$sess" ] || say leave "no session: recorded"
    "${SESS[@]}" profile >/dev/null 2>&1 || say unknown "its session's recorded profile is not usable here"
    state="$("${SESS[@]}" state "$sess" 2>/dev/null)" || say unknown "agent-sessions.sh state $sess unknown"
    case " $TERMINAL_STATES " in *" $state "*) ;; *) say leave "session $sess reads $state" ;; esac
    "${SESS[@]}" full "$sess" >/dev/null 2>&1; fx=$?
    case $fx in 0) say leave "agent-sessions.sh full resolves $sess: resume it" ;; 1|2) ;; *) say unknown "agent-sessions.sh full exit $fx" ;; esac
    handoff_open; rc=$?
    case $rc in 0) say leave "an open hand-off goes first" ;; 1) ;; *) say unknown "open_questions or the hand-off unreadable" ;; esac
    "${SESS[@]}" worker "$sess" >/dev/null 2>&1; rc=$?
    case $rc in 0) say leave "a live worker runs $sess" ;; 1) ;; *) say unknown "agent-sessions.sh worker exit $rc" ;; esac
    te="$(tick_epoch)" || say unknown "no tick lock epoch, so this tick's start is unknown"
    [ "$(doc_py round-epoch)" -lt "$te" ] || say leave "a round was dispatched or resumed this tick"
    rec=1; doc_py pr-empty && rec=""
    p="$(the_pr)" || say unknown "the PR could not be read"
    u=""; s=""; hd=""; [ -z "$p" ] || read -r u s hd <<<"$p"
    if [ -n "$rec" ] && sliced_task; then doc_py pr-urls | grep -qxF "${u:-none}" || rec=""; fi
    if [ "$s" != draft ]; then
      [ -z "$rec" ] || say leave "pr: names no open draft"
      [ -n "$u" ] && park_now "$fx" "$sess" "$u" "$s"
      park_now "$fx" "$sess"
    fi
    moved "$u" "$hd" || park_now "$fx" "$sess" "$u" "$s"
    c="$(checks_of "$u")"
    case "$c" in
      pass) ;;
      fail) round_now "checks fail at $hd" ;;
      *) hold set; say leave "checks $c at $hd: retry mark set" ;;
    esac
    g="$(gate "$u" "$hd")"
    case "$g" in
      ok) say ready "$u at $hd: checks pass, body clears, no open thread, worktree clean" ;;
      round\ *) round_now "${g#round }" ;;
      leave\ *) say leave "${g#leave }" ;;
      *) say unknown "${g#unknown }" ;;
    esac ;;
  ready)
    [ $# -eq 0 ] || usage
    refuse() { echo "park-session: $(basename "$doc"): $1 — nothing written"; exit 1; }
    st="$(doc_py field status)"; st="${st%% *}"
    p="$(the_pr)" || { echo "park-session: the PR could not be read — nothing written" >&2; exit 2; }
    [ -n "$p" ] || refuse "no open pull request"
    read -r u s hd <<<"$p"
    if [ "$st" = in-review ] && [ "$s" = open ] && doc_py pr-urls | grep -qxF "$u"; then echo "park-session: $u is ready and recorded"; exit 0; fi
    [ "$st" = in-progress ] || refuse "status ${st:-none}, not in-progress"
    moved "$u" "$hd" || refuse "head $hd has not moved since the round's head: note"
    [ "$(checks_of "$u")" = pass ] || refuse "checks at $hd do not pass"
    bind "$u" 2>/dev/null; g="$(gate "$u" "$hd")"; [ "$g" = ok ] || refuse "$g"
    if [ "$s" = draft ]; then gh pr ready "$u" >/dev/null 2>&1 </dev/null || { echo "park-session: gh pr ready $u failed — nothing written" >&2; exit 2; }; fi
    out="$(bash "$HERE/pr-state-check.sh" "$doc" "$u")"; rc=$?
    [ $rc -eq 0 ] || { printf '%s\n' "$out"; exit "$rc"; }
    line="- $(now) ready: $u at $hd · checks pass"
    write in-review "$line" "$u"; hold clear; echo "$line" ;;
  head)
    [ $# -le 1 ] || usage
    role="${1:-$(doc_py field assignee | tr -d "\"' ")}"
    [[ "$role" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "park-session: no role to record (assignee:)" >&2; exit 2; }
    p="$(the_pr)" || { echo "park-session: the PR head could not be read — nothing written" >&2; exit 2; }
    sha=none; [ -z "$p" ] || read -r _ _ sha <<<"$p"
    line="- $(now) head: $role $sha"
    write - "$line"; echo "$line" ;;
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
  fresh)
    refusal=""
    case $# in 0) ;; 2) [ "$1" = --refused ] && [ -f "$2" ] && [ -r "$2" ] || usage; refusal="$2" ;; *) usage ;; esac
    st="$(doc_py field status)"; st="${st%% *}"
    case "$st" in done|cancelled) echo "leave task-$st"; exit 1 ;; esac
    b="$(bundle)" || { echo "park-session: no bundle root above $(basename "$doc")" >&2; exit 2; }
    held="$(refused_open "$b")" || { echo "park-session: an open_questions list could not be read — nothing written" >&2; exit 2; }
    mark="$(grep -oE 'fresh round (for|refused|not spawned for) [0-9a-f-]{36}' "$doc" | tail -n 1)"
    if [ -n "$refusal" ]; then
      case "$mark" in
        "fresh round for "*) ;;
        "fresh round refused "*) bash "$HERE/stall-counter.sh" reset "$doc" >/dev/null || exit 3; echo "refused ${held%% *}"; exit 0 ;;
        *) echo "leave no-fresh-round"; exit 1 ;;
      esac
      text="$(tr '\n\t\r' '   ' < "$refusal" | sed "s/\"/'/g; s/\\\\//g; s/ --- / - /g; s/  */ /g; s/^ //; s/ \$//; s/^Q[0-9]*: //")"
      case "$text" in
        "dispatch refused: "?*) ;;
        *) echo "park-session: $refusal does not hold step 3's dispatch refused: entry — nothing written" >&2; exit 2 ;;
      esac
      q="$(file_refusal "$text" "${mark##* }" done \
            "The host refused the fresh round of this task that replaces session ${mark##* }, which was recorded under another Claude profile." \
            "Apply the remedy in the entry, then answer done: the next tick dispatches the fresh round again." \
            "The task keeps its status, and no fresh round is tried on any task while this entry is open.")" || exit 3
      bash "$HERE/stall-counter.sh" reset "$doc" >/dev/null || exit 3
      echo "refused $q"; exit 0
    fi
    [ -z "$held" ] || { echo "leave dispatch-refused-open ${held% *} on ${held#* }"; exit 1; }
    sid="$(doc_py field session | tr -d "\"' ")"
    unknown_open "$sid" && { echo "leave session-unknown-open"; exit 1; }
    ans="$(bash "$HERE/agent-sessions.sh" resumable "$doc" 2>/dev/null)"; rc=$?
    case "$ans" in
      fresh\ *) old="${ans#fresh }" ;;
      resume|leave\ *) echo "$ans"; exit 1 ;;
      *) [ "$ans:$rc" = unknown:2 ] && [ -n "$sid" ] && { unknown_seen "$sid" || exit 3; }
         echo "park-session: agent-sessions.sh resumable exit $rc — unknown" >&2; exit 2 ;;
    esac
    if [ "$st" = blocked ] && [ "$mark" = "fresh round not spawned for $old" ]; then echo "leave fresh-round-capped"; exit 1; fi
    role="$(doc_py field assignee | tr -d "\"' ")"
    [[ "$role" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "park-session: no role to dispatch (assignee:)" >&2; exit 2; }
    wt="$(doc_py field worktree | sed 's/[[:space:]]*#.*$//' | tr -d "\"'")"
    [ -n "$wt" ] && [ -d "$wt" ] || { echo "park-session: worktree absent: ${wt:-none recorded}" >&2; exit 2; }
    br="$(doc_py field branch | tr -d "\"' ")"
    p="$(the_pr)" || { echo "park-session: the PR could not be read — nothing written" >&2; exit 2; }
    u=""; s=""; hd=""; [ -z "$p" ] || read -r u s hd <<<"$p"
    if [ "$st" = in-progress ] && [ "$s" = draft ]; then
      handoff_open; rc=$?
      case $rc in 0|1) ;; *) echo "park-session: open_questions or the hand-off unreadable — nothing written" >&2; exit 2 ;; esac
      if [ $rc -eq 1 ] && moved "$u" "$hd" && [ "$(checks_of "$u")" = pass ] && [ "$(gate "$u" "$hd")" = ok ]; then echo ready; exit 0; fi
    fi
    if [ -n "$u" ]; then
      pr="Pull request: $u ($s). Push to branch $br: never a new branch, never gh pr create."
    else
      doc_py pr-empty || { echo "leave pr-not-open"; exit 1; }
      pr="No pull request is open from branch $br: push to that branch and open the one pull request from it, never from a new branch."
    fi
    pa="$(profile_id "$(bash "$HERE/agent-sessions.sh" profile-of "$b" "$old" 2>/dev/null)")"
    pb="$(profile_id "$(bash "$HERE/agent-sessions.sh" profile 2>/dev/null)")"
    count() { out="$(bash "$HERE/stall-counter.sh" record "$doc" --blocker 'profile mismatch round' 2>/dev/null)"; rc=$?
              case $rc in 0|1) ;; 3) exit 3 ;; *) echo "park-session: stall-counter.sh exit $rc — unknown" >&2; exit 2 ;; esac; }
    count
    if [ $rc -eq 0 ] && [ "$(sed -nE 's/^[A-Z]+ +stall ([0-9]+)\/.*$/\1/p' <<<"$out")" = 1 ]; then
      write - "- $(now) fresh round for $old · recorded under profile $pa, this tick runs under $pb"
      echo "round $role"
      echo "worktree: $wt"
      echo "brief: This is a fresh round of the same task and the same pull request. The prior round ran as session $old under another Claude profile and cannot be resumed here: start from the task document, its # Notes and this worktree as that round left them. $pr"
      exit 0
    fi
    n=0; while [ $rc -eq 0 ] && [ $n -lt 20 ]; do count; n=$((n + 1)); done
    [ $rc -eq 1 ] || { echo "park-session: stall-counter.sh never reached its cap — unknown, nothing written" >&2; exit 2; }
    write - "- $(now) fresh round not spawned for $old · recorded under profile $pa, this tick runs under $pb: its one fresh round is spent. Run the tick under profile $pa, or agent-sessions.sh forget . $old from the bundle root"
    bash "$HERE/stall-counter.sh" escalate "$doc" >/dev/null || exit 3
    echo escalated ;;
  unknown)
    [ $# -eq 0 ] || usage
    sid="$(doc_py field session | tr -d "\"' ")"; [ -n "$sid" ] || usage
    unknown_open "$sid" && { echo "leave session-unknown-open"; exit 1; }
    unknown_seen "$sid" || exit 3 ;;
  *) usage ;;
esac
