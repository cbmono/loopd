#!/usr/bin/env bash
#
# session-handoff.sh — stop a task's role session that only the HUMAN can move on, after
# filing what it waits for; and say when the round after that is owed. Run from the bundle
# root, one task per call.
#
#   session-handoff.sh <task-doc> [--jobs-dir <dir>]
#     task `done`/`cancelled` -> `stopped <short> <status>` (a pending `needs` is filed
#                                first), or `ended <short> <state>` when terminal with no live pid
#     any other task, its session `blocked` with a `needs` and no live prompt
#                             -> `handed-off <short> <id> Q<n>`, then `claude stop <short>`;
#                                `… Q<n> chore` when every `needs` line starts `chore:`; or
#                                `stopped <short> already-answered Q<n>` when it repeats, at the
#                                same heads, the answered hand-off its round was resumed with or
#                                the answered chore this session filed; `interrupted <short> <uuid>`
#                                when every `needs` line is the CLI's transport error
#                                (transport_error.py): no hand-off, one `round interrupted` note;
#                                `closed-jobs <short> <id> Q<n>` when every line asks only for a `Q<n>`
#                                the task has answered (answered_jobs.py): the entry is written answered, no `by`
#   session-handoff.sh --busy <task-doc>
#                             -> as a hand-off, for a round past maxBgRoundMinutes: its `needs`,
#                                or `busy past maxBgRoundMinutes — stopped` when it has none
#   session-handoff.sh --prompt <task-doc>
#                             -> its session past maxPromptMinutes (absent ⇒ 15) on a permission
#                                prompt, stopped first: `redispatch <short> <id>` with a `prompt
#                                stall stop` note, or `parked Q<n> <short> <hand-off id>`, a hand-off
#                                naming the tool, when one already follows the newest `* DISPATCH`;
#                                the call and its allow rule only in `$AB_PROMPTS/<id>.txt`
#   session-handoff.sh --owed <task-doc>
#                             -> `owed <uuid> <id>`, `round: resume` or `round: dispatch
#                                <assignee>`, `answer: <text>`, then `tag: for hand-off <id>`,
#                                which the delivery note carries after `<verb> <uuid> `: the
#                                human answered the latest hand-off of the task's current session, no note
#                                delivered it since, and the session has ended. A `qa-reviewer` filer
#                                (last `* DISPATCH` above the hand-off) gets a fresh round of
#                                the task's `assignee:`, or `not-owed accepted` on `done`/`accept` with no job closed;
#                                so does a session `agent-sessions.sh resumable` calls `fresh`, with a `fresh: <uuid>` line
#   session-handoff.sh --evidence <task-doc>...
#                             -> per open hand-off: `closed <id> Q<n>` (answered `closed on
#                                evidence: <urls>`, or `closed: transport error, no owner job`
#                                when every `filed job` line is one; no `by`), `open <id> <why>` (nothing
#                                written) or `deferred <id>` (past 20 per call; next tick)
#
#   session-handoff.sh --human-only <task-doc> <id> --step <command|URL> --report <what to report back> [--chrome <prompt>]
#                             -> `human-only <id> Q<n>`: the main session tried an open hand-off and a human must
#                                act; writes `$AB_HANDOFFS/<id>` (`human-only <id>: <step>`, the prompt, `report back:`)
#                                and re-renders AWAITING.md. A URL needs --chrome; a backtick or newline is refused.
#   session-handoff.sh --close <task-doc> <id> --evidence-text <what the main session verified>
#                             -> `closed <id> Q<n>`: answered `closed on evidence (main session): <text>`, no `by`
#                                (loopd-core D286), and AWAITING.md re-rendered. Exit 1 on either: no such open hand-off.
#
# `--evidence` marks `deferred`, `unknown`, `pr-not-merged` and a run why with step4-hold.sh; clears the rest,
# and a named task's mark whose hand-off printed no line (answered, so no longer open).
#
# A CHORE (every `needs` line `chore:`: a step before the merge its next round does not
# need) is filed as `Q<n>: do: chore hand-off <id> …`, holds the merge as a hand-off does and
# owes no round (`not-owed chore`). Never on `--busy` or a done task.
#
# A HAND-OFF writes the agent's `needs` VERBATIM (whitespace folded) to the per-clone,
# ignored `$AB_HANDOFFS/<id>.txt` (line 1, which AWAITING.md renders; then one `filed pr <url>
# <STATE> <head> <merge>` line per PR URL it names, read at filing, and one `filed job <line>`
# per `needs` line, so --evidence sees where each job ends; a --busy or --prompt filing also
# writes `<id>.by`, which shows the row to the owner untried; a close keeps the agent's lines in `<id>.closed`) — and the task gets only fixed
# text the tick wrote: ONE `Q<n>: do: …hand-off <id>…` entry in `open_questions`, its
# `### Q<n>` block, and a `needs handed off <uuid> · hand-off <id> · Q<n>` `# Notes` line, in
# one atomic write, ending `· heads <sha|merged|unknown>…` per `pr:` URL from tick-delta.sh's
# heads file (merge-hold.sh holds a merge on one opened at its head). `<id>` is
# `<short>-<8 hex>` over the session, its `startedAt` and the
# text, so a retry writes nothing twice and the next round's hand-off is a new entry.
#
# Exit 0 done · 1 not this script's case (`not-handed-off <why>`, `not-owed <why>`) · 2
# unknown (no `claude`, an unreadable record or task, no `* DISPATCH` role above the
# hand-off) · 3 the stop did not land (the record is written; the next tick stops again).
# Never removes a session.
#
# Why (measured 2026-10-21, CLI 2.1.301-2.1.304): a round that ends listing jobs for the
# human sits `blocked` with that list in `needs`, and `claude attach` showed nothing the
# string did not. Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
usage() { sed -n '7,50p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "session-handoff: python3 is required" >&2; exit 2; }

task=""; tasks=(); jobs=""; owed=0; busy=0; evidence=0; prompt=0; tried=""; step=""; report=""; chrome=""; proof=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs-dir) [ $# -ge 2 ] || usage; jobs="$2"; shift 2 ;;
    --owed)     owed=1; shift ;;
    --busy)     busy=1; shift ;;
    --prompt)   prompt=1; busy=prompt; shift ;;
    --evidence) evidence=1; shift ;;
    --human-only|--close) tried="${1#--}"; shift ;;
    --step|--report|--chrome|--evidence-text) [ $# -ge 2 ] || usage
                case "$1" in --step) step="$2" ;; --report) report="$2" ;; --chrome) chrome="$2" ;; *) proof="$2" ;; esac; shift 2 ;;
    -h|--help)  sed -n '3,78p' "$0"; exit 0 ;;
    -*) usage ;;
    *) tasks+=("$1"); shift ;;
  esac
done
if [ "$evidence" = 1 ]; then
  [ -n "${tasks[*]+x}" ] && [ "$owed$busy" = 00 ] || usage
  out="$(PYTHONPATH="$HERE" python3 "$HERE/handoff-evidence.py" "$HERE" "$AB_HANDOFFS" "${tasks[@]}")"; rc=$?
  [ -z "$out" ] || printf '%s\n' "$out"
  while read -r v hid why; do
    case "$v" in closed|open|deferred) ;; *) continue ;; esac
    for t in "${tasks[@]}"; do grep -qF "hand-off $hid" "$t" 2>/dev/null && break; t=""; done
    [ -n "$t" ] || continue
    k="projects/$(basename "$(dirname "$(dirname "$t")")")/tasks/$(basename "$t")@$hid"
    case "$v:$why" in
      deferred:|open:unknown|open:pr-not-merged|open:no-commit|open:no-run|open:run-not-success) op=set ;;
      *) op=clear ;;
    esac
    td="$(dirname "$t")"
    bash "$HERE/step4-hold.sh" "$op" evidence "$k" --instance "$(cd "$td/../../.." && pwd)" >&2
  done <<<"$out"
  seen=" $(awk '{ print $2 }' <<<"$out" | tr '\n' ' ') "
  for t in "${tasks[@]}"; do
    td="$(dirname "$t")"; r="$(cd "$td/../../.." && pwd)" || continue
    rel="projects/$(basename "$(dirname "$td")")/tasks/$(basename "$t")"
    for m in "$r/$AB_STEP4_HOLDS"/evidence_*; do
      [ -f "$m" ] && IFS=$'\t' read -r _ k _ < "$m" || continue
      [ "${k%@*}" = "$rel" ] && [ "${seen#* "${k##*@}" }" = "$seen" ] \
        && bash "$HERE/step4-hold.sh" clear evidence "$k" --instance "$r" >&2
    done
  done
  exit "$rc"
fi
if [ -n "$tried" ]; then
  [ "${#tasks[@]}" = 2 ] && [ "$owed$busy$evidence" = 000 ] && [[ "${tasks[1]}" =~ ^[0-9a-f]{8}-[0-9a-f]{8}$ ]] || usage
  task="${tasks[0]}"; hid="${tasks[1]}"
  [ -f "$task" ] || { echo "session-handoff: no readable task document: $task" >&2; exit 2; }
  tdir="$(dirname "$task")"; root="$(cd "$tdir/../../.." 2>/dev/null && pwd)"
  [ -n "$root" ] && [ -f "$root/instance.config.json" ] || root="$PWD"
  entry="$(bash "$HERE/fold-answers.sh" --list "$task" open_questions 2>/dev/null | grep -F "hand-off $hid " | grep -v ' --- ' | head -n1)"
  q="$(grep -oE '^Q[0-9]+' <<<"$entry")"
  [ -n "$q" ] || { echo "not-handed-off no open hand-off $hid in $task"; exit 1; }
  one() { [ -n "$1" ] && [ "$1" = "$(printf '%s' "$1" | tr -d '\n\r`')" ]; }
  if [ "$tried" = close ]; then
    one "$proof" || { echo "session-handoff: --close needs --evidence-text, one line with no backtick" >&2; exit 2; }
    ( cd "$root" && bash "$HERE/fold-answers.sh" --clear "$entry" "closed on evidence (main session): $proof" "$task" ) >/dev/null || exit 2
    echo "closed $hid $q"
  else
    one "$step" && one "$report" || { echo "session-handoff: --human-only needs --step (a command or URL) and --report, one line each with no backtick" >&2; exit 2; }
    case "$step" in http://*|https://*) one "$chrome" || { echo "session-handoff: a URL step needs --chrome <prompt>" >&2; exit 2; } ;; esac
    [ -z "$chrome" ] || one "$chrome" || exit 2
    mkdir -p "$root/$AB_HANDOFFS" && { [ -f "$root/$AB_HANDOFFS/.gitignore" ] || printf '*\n' > "$root/$AB_HANDOFFS/.gitignore"; } \
      && { printf 'human-only %s: %s\n' "$hid" "$step"; [ -z "$chrome" ] || printf 'Claude in Chrome prompt: %s\n' "$chrome"
           printf 'report back: %s\n' "$report"; } > "$root/$AB_HANDOFFS/$hid" || exit 2
    echo "human-only $hid $q"
  fi
  . "$HERE/lib/rerender-awaiting.sh" && rerender_awaiting "$task"
  exit 0
fi
[ -n "${tasks[*]+x}" ] && [ "${#tasks[@]}" = 1 ] || usage
task="${tasks[0]}"
[ -f "$task" ] && [ -r "$task" ] || { echo "session-handoff: no readable task document: $task" >&2; exit 2; }
SESS=(bash "$HERE/agent-sessions.sh" --profile-of "$task")
[ -n "$jobs" ] || jobs="$("${SESS[@]}" profile 2>/dev/null)/jobs"

fm="$(awk 'NR==1 && $0!="---" {exit} /^---$/ {n++; if (n==2) exit; next} n==1' "$task")"
. "$HERE/lib/core-state.sh" 2>/dev/null || { cs_begin() { :; }; cs_flush() { :; }; cs_read() { while [ "$1" != -- ]; do shift; done; shift; "$@"; }; }
cs_begin scripts/session-handoff.sh
fmval() { cs_read handoff_val text "$fm" "$1" -- bash_val "$1"; }
bash_val() { printf '%s\n' "$fm" | sed -n "s/^$1:[[:space:]]*//p" | head -1 | sed 's/[[:space:]]#.*$//' | tr -d '"'"'"' '; }
status="$(fmval status)"; sid="$(fmval session)"
# The store is the BUNDLE's (`<root>/projects/<slug>/tasks/<doc>`), wherever this runs from.
tdir="$(dirname "$task")"; root="$(cd "$tdir/../../.." 2>/dev/null && pwd)"
[ -n "$root" ] && [ -f "$root/instance.config.json" ] || root="$PWD"
store="$root/$AB_HANDOFFS"
[ -n "$sid" ] || { echo "not-handed-off no-session"; exit 1; }
short="${sid%%-*}"
TERMINAL=" done gone stopped completed cancelled failed error exited "

# --- the owed round ---------------------------------------------------------------
if [ "$owed" = 1 ]; then
  case "$status" in done|cancelled) echo "not-owed task-$status"; exit 1 ;; esac
  state="$("${SESS[@]}" state "$sid" 2>/dev/null)" || exit 2
  case "$state" in stopped|done) ;; *) echo "not-owed session-$state"; exit 1 ;; esac
  open="$(bash "$HERE/fold-answers.sh" --list "$task" open_questions 2>/dev/null)" || exit 2
  answered="$(bash "$HERE/fold-answers.sh" --list "$task" answered_questions 2>/dev/null)" || exit 2
  python3 - "$task" "$sid" "$open" "$answered" "$(fmval assignee)" "$HERE" "$status" <<'PY'
import re, subprocess, sys
path, sid, open_q, answered, assignee, here, status = sys.argv[1:8]
sys.path.insert(0, here)
from answered_jobs import resume_text
notes, last = open(path, encoding="utf-8").read().split("\n"), None
def fresh_held():  # the open refusal entry or the cap of a fresh round: nothing to deliver until the owner moves
    if any(" --- " not in e and re.search(r"(^| · )Q\d+: do: session unknown " + sid[:8], e) for e in open_q.splitlines()):
        return "session-unknown-open"
    marks = [m for l in notes for m in re.finditer(r"fresh round (for|refused|not spawned for) ([0-9a-f]{8})[0-9a-f-]{28}(?: · (Q\d+))?", l)]
    if not marks or marks[-1].group(2) != sid.split("-")[0]:
        return ""
    kind, _, qn = marks[-1].groups()
    if kind == "not spawned for" and status == "blocked":
        return "fresh-round-capped"
    if kind == "refused" and qn and any(re.search(r"(^| · )" + qn + ": dispatch refused: ", e) and " --- " not in e for e in open_q.splitlines()):
        return "dispatch-refused-open"
    return ""
for i, l in enumerate(notes):
    m = re.search(r"needs handed off ([0-9a-f-]+) · hand-off ([0-9a-f]{8}-[0-9a-f]{8}) · (Q\d+)", l)
    if m:
        last = (i, m.group(1), m.group(2), m.group(3))
if not last:
    print("not-owed no-hand-off"); sys.exit(1)
i, uuid, hid, q = last
if not (uuid == sid or uuid.split("-")[0] == sid.split("-")[0]):
    print("not-owed session-replaced"); sys.exit(1)
# Step 4 writes `woke`/`resumed`/`dispatched <uuid> for hand-off <id>` when it delivers
# this hand-off, or `resume launched; …` / step 3's `spawned; session id unresolved` when it
# could not read the id back. A bare `woke <uuid>` is a resume for another reason.
delivered = r"\b(woke|resumed|dispatched) [0-9a-f-]{8,} for hand-off " + re.escape(hid) + r"(?![0-9a-f-])"
if any(re.search(delivered + r"|\bresume launched\b|\bspawned; session id unresolved\b", l) for l in notes[i + 1:]):
    print("not-owed already-resumed"); sys.exit(1)
for e in answered.splitlines() + open_q.splitlines():
    body = re.sub(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ", "", e, count=1)
    if body.startswith(q + ": do: ") and hid in body:
        head, sep, ans = body.rpartition(" --- ")
        if sep and ans.strip() and body.startswith(q + ": do: chore "):
            print("not-owed chore"); sys.exit(1)
        if sep and ans.strip():
            roles = [m.group(1) for m in (re.match(r"\* DISPATCH \S+ · ([^ ·]+) ·", l) for l in notes[:i]) if m]
            if not roles or (roles[-1] == "qa-reviewer" and not assignee):
                print("session-handoff: no role for hand-off %s" % hid, file=sys.stderr); sys.exit(2)
            if roles[-1] != "qa-reviewer":
                rnd, fresh = "resume", ""
                rs = subprocess.run(["bash", here + "/agent-sessions.sh", "resumable", path], stdout=subprocess.PIPE,
                                    stderr=subprocess.DEVNULL, text=True)
                res = rs.stdout.strip()
                if res.startswith("leave "):
                    print("not-owed session-" + res[6:]); sys.exit(1)
                if (res.startswith("fresh ") or res == "unknown") and fresh_held():
                    print("not-owed " + fresh_held()); sys.exit(1)
                if res == "unknown" and rs.returncode == 2:
                    subprocess.run(["bash", here + "/park-session.sh", "unknown", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if res.startswith("fresh ") and assignee:
                    rnd, fresh = "dispatch " + assignee, res[6:]
                elif res != "resume":
                    print("session-handoff: agent-sessions.sh resumable: %s" % (res or "unknown"), file=sys.stderr); sys.exit(2)
            elif ans.strip() in ("done", "accept") and resume_text(path, hid, ans.strip()) == ans.strip():
                print("not-owed accepted"); sys.exit(1)
            elif ans.strip() == "closed: transport error, no owner job" and resume_text(path, hid, ans.strip()) == ans.strip():
                print("not-owed transport"); sys.exit(1)
            else:
                rnd, fresh = "dispatch " + assignee, ""
            print("owed %s %s" % (uuid, hid)); print("round: " + rnd); print("answer: " + resume_text(path, hid, ans.strip())); print("tag: for hand-off " + hid)
            if fresh:
                print("fresh: " + fresh)
            sys.exit(0)
print("not-owed unanswered"); sys.exit(1)
PY
  exit $?
fi

# --- the hand-off and the stop ------------------------------------------------------
row="$("${SESS[@]}" row "$sid" 2>/dev/null)"; rc=$?
case $rc in 0) ;; 3) row='{"state":"gone"}' ;; *) echo "session-handoff: cannot read session $sid" >&2; exit 2 ;; esac
rec="$jobs/$short/state.json"; [ -f "$rec" ] || rec="$jobs/$sid/state.json"
# -> `<state> <id|-> <uuid>`, the folded needs text, then each needs line folded; exit 2 unreadable.
read_needs() { # <row> <record> <session> <busy>
  PYTHONPATH="$HERE" python3 - "$@" <<'PY'
import hashlib, json, os, re, sys
from pid_alive import alive
from transport_error import transport_only
row, rec, sid = json.loads(sys.argv[1]), sys.argv[2], sys.argv[3]
live = alive(row.get("pid"))
state = str(row.get("state") or row.get("status") or "working")
d = {}
if os.path.exists(rec):
    try:
        d = json.load(open(rec, encoding="utf-8"))
        assert isinstance(d, dict)
    except Exception:
        sys.exit(2)
uuid = row.get("sessionId") or d.get("sessionId") or sid
needs = d.get("needs") if isinstance(d.get("needs"), str) else ""
if sys.argv[4] == "prompt":
    needs = os.environ.get("PROMPT_NEEDS", "")
lines = [l for l in needs.splitlines() if l.strip()]
kind = "chore" if sys.argv[4] != "1" and lines and all(l.lstrip().startswith("chore:") for l in lines) else "-"
if sys.argv[4] != "prompt" and transport_only(lines):
    kind = "transport"
fold = lambda t: re.sub(r"\s+", " ", "".join(c if c.isprintable() else " " for c in t)).strip()
needs = fold(needs)
if not needs and sys.argv[4] == "1":
    needs = "busy past maxBgRoundMinutes — stopped"
# A live prompt is answered in the session, never filed: a fresh round would park on it.
if not needs or (sys.argv[4] != "prompt" and (row.get("waitingFor") or d.get("waitingFor"))):
    hid = "-"
else:
    h = hashlib.sha256("\n".join([uuid, str(row.get("startedAt")), needs]).encode()).hexdigest()[:8]
    hid = "%s-%s" % (uuid.split("-")[0], h)
print(state, hid, uuid, "waiting" if (row.get("waitingFor") or d.get("waitingFor")) else "-", "live" if live else "-", kind)
print(needs)
for l in lines:
    print(fold(l))
PY
}
if [ "$prompt" = 1 ]; then
  case "$status" in blocked|done|cancelled) echo "not-handed-off task-$status"; exit 1 ;; esac
  bash "$HERE/fold-answers.sh" --list "$task" open_questions 2>/dev/null \
    | grep -E ": do: (chore |finish the agent's )?hand-off " | grep -qv ' --- [^[:space:]]' && { echo "not-handed-off hand-off-open"; exit 1; }
  plim="$(bash "$HERE/resolve-config.sh" --instance "$root" maxPromptMinutes 2>/dev/null)"
  case "$plim" in ''|null) plim=15 ;; *[!0-9]*) plim=0 ;; esac
  ptmp="$(mktemp -d)" || exit 2; trap 'rm -rf "$ptmp"' EXIT
  ps="$("${SESS[@]}" prompt-stall "$sid" --limit "$plim" --task "$task" --record "$ptmp")"; rc=$?
  [ $rc -ne 1 ] || { echo "not-handed-off not-prompt ${ps#not-prompt }"; exit 1; }
  [ $rc -eq 0 ] || exit 2
  read -r _ _ pmin ptool rid <<<"$ps"
  export PROMPT_NEEDS="a $ptool call waited on a permission prompt in two rounds (prompt stall $rid): the call and the allow rule that would match it are in $AB_PROMPTS/$rid.txt on the clone that stopped it — add the rule, or answer how its next round should make the call"
fi
info="$(read_needs "$row" "$rec" "$sid" "$busy")" || { echo "session-handoff: unreadable job record $rec" >&2; exit 2; }
read -r state hid uuid waiting live kind <<EOF
$info
EOF
closed=""; closed_text=""; asked=""
needs="$(printf '%s\n' "$info" | sed -n 2p)"; jobs_of="$(printf '%s\n' "$info" | sed -n '3,$p')"

stop_it() { # -> 0 the stop landed, 3 it did not
  "${SESS[@]}" stop "$short" --instance "$root" >/dev/null 2>&1 </dev/null
  local after; after="$("${SESS[@]}" state "$sid" 2>/dev/null)" || after=unknown
  # A `done` row that still holds its pid has not stopped, whatever it says.
  if [ "$live" = live ] && [ "$after" = done ]; then
    after="$("${SESS[@]}" row "$sid" 2>/dev/null \
      | { bash "$HERE/agent-sessions.sh" alive - && echo done-live || echo done; })" || after=unknown
  fi
  case "$after" in stopped|done|gone) return 0 ;; esac
  echo "session-handoff: claude stop $short did not land (state: $after)" >&2
  return 3
}

heads_at() { # -> one token per `pr:` URL: its head, `merged`, or `unknown`; `none` with no PR
  local u l out=""
  for u in $(awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next }
      fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) } fm == 1 && inpr' "$task" \
      | grep -oE 'https://[^] ,"'"'"']+/pull/[0-9]+' | sort -u); do
    l="$(U="$u" awk '$1 == ENVIRON["U"] { print $2, $3; exit }' "$root/$AB_TICK_START/heads" 2>/dev/null)"
    case "$l" in MERGED\ *) out="$out merged" ;; [A-Z]*\ [0-9a-f]*) out="$out ${l#* }" ;; *) out="$out unknown" ;; esac
  done
  printf '%s' "${out# }"; [ -n "$out" ] || printf none
}

filed_prs() { # -> `filed pr <url> <STATE> <head> <merge>` per PR URL in the needs (10 at most)
  local prs st u l
  prs="$(printf '%s\n' "$needs" | grep -oE 'https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+' | awk '!s[$0]++' | head -10)"
  [ -n "$prs" ] || return 0
  st="$(bash "$HERE/pr-states.sh" $prs 2>/dev/null)" || st=""
  for u in $prs; do
    l="$(U="$u" awk '$1 == ENVIRON["U"] { print; exit }' <<<"$st")"
    printf 'filed pr %s\n' "${l:-$u unknown - -}"
  done
}

# ONE atomic write: the entry, its block and the note land together or not at all, on a
# copy beside the task that replaces it only after it reads back.
file_it() { # -> prints Q<n>
  mkdir -p "$store" && { [ -f "$store/.gitignore" ] || printf '*\n' > "$store/.gitignore"; } \
    && printf '%s\n' "$needs" > "$store/$hid.txt" && filed_prs >> "$store/$hid.txt" \
    && { [ -z "$jobs_of" ] || printf '%s\n' "$jobs_of" | sed 's/^/filed job /' >> "$store/$hid.txt"; } \
    && { [ -z "$closed" ] || { printf 'closed job %s\n' $closed >> "$store/$hid.txt" && printf '%s\n' "$asked" > "$store/$hid.closed"; }; } \
    && { [ "$busy" = 0 ] || printf 'filed by --%s\n' "$([ "$busy" = prompt ] && echo prompt || echo busy)" > "$store/$hid.by"; } || return 2
  local qn n entry tmp="$(dirname "$task")/.session-handoff.$$.md"
  # The highest number in use ANYWHERE: an `advisor: Q1:` entry and a `### Q1` heading
  # both hold their number, and a second `### Q1` would answer the wrong block.
  qn="$( { bash "$HERE/fold-answers.sh" --list "$task" open_questions; bash "$HERE/fold-answers.sh" --list "$task" answered_questions
           sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$task"; } 2>/dev/null \
        | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -1)"
  n="Q$(( ${qn:-0} + 1 ))"
  entry="$n: do: finish the agent's hand-off $hid — its jobs are in AWAITING.md; answer done, or with what its next round should know"
  [ "$kind" = chore ] && entry="$n: do: chore hand-off $hid — the agent's steps before the merge are in AWAITING.md; answer done once they are done, no round follows"
  cp -p "$task" "$tmp" || return 2
  bash "$HERE/fold-answers.sh" --add "$tmp" "$entry" >/dev/null || { rm -f "$tmp"; return 2; }
  local in=open_questions field=""
  [ -z "$closed" ] || field=" · closed $closed"
  if [ -n "$closed" ] && [ -z "$jobs_of" ]; then
    in=answered_questions; field=" · all closed $closed"
    bash "$HERE/fold-answers.sh" --clear "$entry" "$closed_text" "$tmp" >/dev/null || { rm -f "$tmp"; return 2; }
  fi
  local why="A role session ended its round with jobs it could not do itself; the main session tries each first"
  [ "$busy" = 1 ] && why="A role session's round ran past maxBgRoundMinutes"
  [ "$busy" = prompt ] && why="A role session waited on a permission prompt past maxPromptMinutes in two rounds"
  [ "$kind" = chore ] && why="A role session ended its round with steps before the merge it could not do itself, which its next round does not need"
  python3 - "$tmp" "$n" "$hid" "$uuid" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$AB_HANDOFFS" "$why" "$(heads_at)" "$kind" "$field" <<'PY' || { rm -f "$tmp"; return 2; }
import re, sys
path, q, hid, uuid, now, store, why, heads, kind, field = sys.argv[1:11]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].split("\n")
def section_end(start):
    for i in range(start + 1, len(lines)):
        if re.match(r"#{1,2}\s", lines[i]):
            return i
    return len(lines)
def append_to(heading, add):
    global lines
    at = next((i for i, l in enumerate(lines) if re.match(re.escape(heading) + r"\s*$", l)), None)
    if at is None:
        while lines and not lines[-1].strip():
            lines.pop()
        lines += ["", heading, ""] + add + [""]
        return
    e = section_end(at)
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = add
if not field.startswith(" · all "):
    append_to("## Question details", ["", "### " + q,
    "Recommendation: done",
    "Options:",
    "1. done",
    "Context:",
    "- Depth 1: %s (hand-off %s), and the tick stopped it." % (why, hid),
    "- Depth 2: The jobs are in AWAITING.md; the full text is `%s/%s.txt` on the clone that filed it, and `claude logs %s` shows the session." % (store, hid, uuid.split("-")[0]),
    "- Depth 3: Answer `done` once they are done: no round follows, and the merge waits until then." if kind == "chore" else
    "- Depth 3: Your answer is the resumed session's next message — `done`, or anything it should know first."])
append_to("# Notes", ["* %s needs handed off %s · hand-off %s · %s%s · session stopped by the tick · heads %s" % (now, uuid, hid, q, " · chore" if kind == "chore" else field, heads)])
out = head + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
  # Read it back before it replaces the task: the entry once, the note once.
  [ "$(bash "$HERE/fold-answers.sh" --list "$tmp" "$in" 2>/dev/null | grep -cF "hand-off $hid ")" = 1 ] \
    && [ "$(grep -cF "· hand-off $hid ·" "$tmp")" = 1 ] && mv -f "$tmp" "$task" || { rm -f "$tmp"; return 2; }
  printf '%s' "$n"
}

answered_again() { # -> `Q<n> <id>` of the answered hand-off (delivered) or chore (this session's) repeated at today's heads
  local ans; ans="$(bash "$HERE/fold-answers.sh" --list "$task" answered_questions 2>/dev/null
    bash "$HERE/fold-answers.sh" --list "$task" open_questions 2>/dev/null)"
  python3 - "$task" "$uuid" "$hid" "$needs" "$store" "$(heads_at)" "$ans" <<'PY'
import os, re, sys
path, uuid, new, needs, store, heads, ans = sys.argv[1:8]
notes, last = open(path, encoding="utf-8").read().split("\n"), None
for i, l in enumerate(notes):
    m = re.search(r"needs handed off ([0-9a-f-]+) · hand-off ([0-9a-f]{8}-[0-9a-f]{8}) · (Q\d+)\b(.*)$", l)
    if m:
        hs = re.search(r" · heads (.*)$", m.group(4))
        last = (i, m.group(2), m.group(3), hs.group(1).strip() if hs else "unknown", m.group(1), m.group(4).startswith(" · chore ·"))
if not last or last[1] == new or "unknown" in last[3].split():
    sys.exit(1)
i, hid, q, was, filer, chore = last
if was != heads:
    sys.exit(1)
short = uuid.split("-")[0]
got = r"\b(?:woke|resumed|dispatched) %s[0-9a-f-]* for hand-off %s(?![0-9a-f-])" % (re.escape(short), re.escape(hid))
if not (filer.split("-")[0] == short if chore else any(re.search(got, l) for l in notes[i + 1:])):
    sys.exit(1)
done = r"(?:^|· )%s: do: (?:chore|finish the agent's) hand-off %s .* --- \S" % (q, re.escape(hid))
if not any(re.search(done, e) for e in ans.splitlines()):
    sys.exit(1)
try:
    old = re.sub(r"\s+", " ", open(os.path.join(store, hid + ".txt"), encoding="utf-8").read().split("\n")[0]).strip()
except OSError:
    sys.exit(1)
if old != needs:
    sys.exit(1)
print(q, hid)
PY
}

note_it() { # <line> -> appended under `# Notes`, read back before it replaces the task
  local tmp="$(dirname "$task")/.session-handoff.$$.md"
  local had; had="$(grep -cxF -- "$1" "$task")"
  cp -p "$task" "$tmp" && python3 - "$tmp" "$1" <<'PY' && [ "$(grep -cxF -- "$1" "$tmp")" = $((had + 1)) ] && mv -f "$tmp" "$task" || { rm -f "$tmp"; return 2; }
import re, sys
path, add = sys.argv[1:3]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].rstrip("\n").split("\n")
at = next((i for i, l in enumerate(lines) if re.match(r"# Notes\s*$", l)), None)
if at is None:
    lines += ["", "# Notes", ""]
    at = len(lines) - 1
e = next((j for j in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[j])), len(lines))
while e > at + 1 and not lines[e - 1].strip():
    e -= 1
lines.insert(e, add)
open(path, "w", encoding="utf-8").write(head + "\n".join(lines) + "\n")
PY
}

handoff() { # -> 0 filed (or already filed), 2 a write failed; sets q
  q="$(grep -oE "· hand-off $hid · Q[0-9]+" "$task" | head -1 | grep -oE 'Q[0-9]+$')"
  [ -n "$q" ] && return 0
  q="$(file_it)" || { echo "session-handoff: could not file the hand-off in $task" >&2; return 2; }
}

if [ "$prompt" = 1 ]; then
  # A stop that did not land writes nothing; the record is kept only beside a stop that did.
  keep() { mkdir -p "$root/$AB_PROMPTS" && { [ -f "$root/$AB_PROMPTS/.gitignore" ] || printf '*\n' > "$root/$AB_PROMPTS/.gitignore"; } \
    && mv -f "$ptmp/$rid.txt" "$root/$AB_PROMPTS/$rid.txt"; }
  bound() { # -> `park` once a prompt stall stop follows the newest `* DISPATCH`, else `first`
    python3 - "$task" <<'PY'
import re, sys
notes = open(sys.argv[1], encoding="utf-8").read().split("\n")
d = max((i for i, l in enumerate(notes) if l.startswith("* DISPATCH ")), default=-1)
print("park" if any(re.search(r" prompt stall stop [0-9a-f-]+ ", l) for l in notes[d + 1:]) else "first")
PY
  }
  again="$(bound)" || exit 2
  stop_it || exit 3
  keep || exit 2
  if [ "$again" = first ]; then
    note_it "* $(date -u +%Y-%m-%dT%H:%M:%SZ) prompt stall stop $uuid · $ptool waited ${pmin}m on a permission prompt · record $rid" || exit 2
    echo "redispatch $short $rid"; exit 0
  fi
  jobs_of=""
  handoff || exit 2
  echo "parked $q $short $hid"; exit 0
fi

case "$status" in
  done|cancelled)
    # Jobs left for after the merge are filed first: the done path never discards them.
    [ "$kind" = transport ] && hid=-
    kind=-
    if [ "$state" = blocked ] && [ "$hid" != - ]; then handoff || exit 2; fi
    case "$TERMINAL" in *" $state "*) [ "$live" = live ] || { echo "ended $short $state"; exit 0; } ;; esac
    stop_it || exit 3
    echo "stopped $short $status"; exit 0 ;;
esac

case "$TERMINAL" in *" $state "*) echo "not-handed-off ended $state"; exit 1 ;; esac
[ "$state" = blocked ] || [ "$busy" = 1 ] || { echo "not-handed-off not-blocked $state"; exit 1; }
[ "$waiting" = - ] || { echo "not-handed-off waiting-for"; exit 1; }
[ "$hid" != - ] || { echo "not-handed-off no-needs"; exit 1; }
if [ "$kind" = transport ]; then
  case "$(grep -E 'round interrupted [0-9a-f-]+ ·| for interrupted round' "$task" | tail -1)" in
    *"round interrupted $uuid ·"*) ;;
    *) note_it "* $(date -u +%Y-%m-%dT%H:%M:%SZ) round interrupted $uuid · transport error · session stopped by the tick" || exit 2 ;;
  esac
  stop_it || exit 3
  echo "interrupted $short $uuid"; exit 0
fi
if [ "$busy" != 1 ] && again="$(answered_again)"; then
  read -r aq aid <<<"$again"
  grep -qF "· hand-off $hid · repeats answered" "$task" \
    || note_it "* $(date -u +%Y-%m-%dT%H:%M:%SZ) needs not filed again $uuid · hand-off $hid · repeats answered hand-off $aid · $aq · session stopped by the tick" || exit 2
  stop_it || exit 3
  echo "stopped $short already-answered $aq"; exit 0
fi
if [ "$busy" = 0 ] && [ "$kind" = - ] && ! grep -qF "· hand-off $hid ·" "$task" \
   && plan="$(python3 "$HERE/answered_jobs.py" "$task" "$uuid" "$hid" <<<"$jobs_of" 2>/dev/null)"; then
  asked="$jobs_of"; closed="$(sed -n 1p <<<"$plan")"; closed_text="$(sed -n 2p <<<"$plan")"
  jobs_of="$(sed -n '3,$p' <<<"$plan")"; needs="$(tr '\n' ' ' <<<"$jobs_of" | sed 's/ *$//')"
fi
handoff || exit 2
stop_it || exit 3
grep -qF "· hand-off $hid · $q · all closed " "$task" && { echo "closed-jobs $short $hid $q"; exit 0; }
[ "$kind" = chore ] && q="$q chore"
echo "handed-off $short $hid $q"
