#!/usr/bin/env bash
#
# interrupted-round.sh — step 4's recovery of a round session-handoff.sh stopped on the CLI's
# transport error (its `round interrupted <uuid>` note): count it, then resume it once. Run
# from the bundle root, one task per call.
#   interrupted-round.sh <task-doc>  -> `woke <uuid>` | `resumed <uuid>` (the tagged note written)
#     | `escalated` (stall-counter.sh at maxStallRounds, absent ⇒ 2) | `not-owed <why>` (exit 1)
#     | `fresh <uuid>` (exit 1: `agent-sessions.sh resumable`'s answer, another profile's session)
# Exit 0 · 1 not owed · 2 unknown, nothing launched (a non-zero `full`, `resumable` unknown, no
# worktree) · 3 a write failed, or the resume launched with its id unread (task `blocked`).
# Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SESS="$HERE/agent-sessions.sh"
MSG="The tick stopped this session: its round ended on a Claude API or network error. Carry on with this task where it stopped."
[ $# -eq 1 ] || { sed -n '6,8p' "$0" >&2; exit 2; }
task="$1"; root="$PWD"
[ -f "$task" ] && [ -r "$task" ] || { echo "interrupted-round: no readable task document: $task" >&2; exit 2; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

doc() { # read: <task> -> `<status> <session> <worktree> <uuid|-> <role|-> <resumed|->`; set <key> <value>; note <line>
  python3 - "$task" "$@" <<'PY'
import re, sys
path, op, args = sys.argv[1], sys.argv[2], sys.argv[3:]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, body = src[:end], src[end:]
def fm(k):
    m = re.search(r"^%s:[ \t]*(.*)$" % k, head, re.M)
    return re.sub(r"\s#.*$", "", m.group(1)).strip().strip("\"'") if m else ""
if op == "read":
    notes, i, uuid = body.split("\n"), -1, "-"
    for j, l in enumerate(notes):
        m = re.search(r" round interrupted ([0-9a-f-]+) · ", l)
        if m:
            i, uuid = j, m.group(1)
    roles = [m.group(1) for m in (re.match(r"\* DISPATCH \S+ · ([^ ·]+) ·", l) for l in notes[:max(i, 0)]) if m]
    after = notes[i + 1:] if i >= 0 else []
    resumed = any(re.search(r"\b(woke|resumed) [0-9a-f-]+ for interrupted round\b|\bresume launched\b", l) for l in after)
    print(fm("status") or "-", fm("session") or "-", fm("worktree") or "-", uuid, roles[-1] if roles else "-",
          "resumed" if resumed else "-")
    sys.exit(0)
if op == "set":
    head = re.sub(r"^%s:.*$" % args[0], "%s: %s" % (args[0], args[1]), head, count=1, flags=re.M)
else:
    lines = body.rstrip("\n").split("\n")
    at = next((j for j, l in enumerate(lines) if re.match(r"# Notes\s*$", l)), None)
    if at is None:
        lines += ["", "# Notes", ""]
        at = len(lines) - 1
    e = next((j for j in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[j])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines.insert(e, args[0])
    body = "\n".join(lines) + "\n"
open(path + ".interrupted.tmp", "w", encoding="utf-8").write(head + body)
PY
  local rc=$?
  [ "$1" = read ] || [ $rc -ne 0 ] && return $rc
  local want="$2"; [ "$1" = set ] && want="$2: $3"
  [ "$(grep -cxF -- "$want" "$task.interrupted.tmp" 2>/dev/null)" = 1 ] && mv -f "$task.interrupted.tmp" "$task" \
    || { rm -f "$task.interrupted.tmp"; return 3; }
}

info="$(doc read)" || exit 2
read -r status sid wt uuid role resumed <<<"$info"
[ "$uuid" != - ] || { echo "not-owed no-interrupted-round"; exit 1; }
[ "$resumed" = - ] || { echo "not-owed already-resumed"; exit 1; }
case "$status" in done|cancelled|blocked) echo "not-owed task-$status"; exit 1 ;; esac
[ "${uuid%%-*}" = "${sid%%-*}" ] || { echo "not-owed session-replaced"; exit 1; }
[ "$role" != qa-reviewer ] || { echo "not-owed qa-reviewer"; exit 1; }
state="$(bash "$SESS" state "$sid" 2>/dev/null)" || exit 2
case "$state" in stopped|done) ;; *) echo "not-owed session-$state"; exit 1 ;; esac
[ -d "$wt" ] || { echo "interrupted-round: no worktree: $wt" >&2; exit 2; }
res="$(bash "$SESS" resumable "$task" 2>/dev/null)"
case "$res" in
  resume) ;;
  fresh\ *) echo "$res"; exit 1 ;;
  leave\ *) echo "not-owed session-${res#leave }"; exit 1 ;;
  *) echo "interrupted-round: $sid is not resumable here: unknown" >&2; exit 2 ;;
esac
full="$(bash "$SESS" full "$sid" 2>/dev/null)" || exit 2
bash "$HERE/stall-counter.sh" record "$task" --blocker transport >/dev/null
case $? in
  0) ;;
  1) bash "$HERE/stall-counter.sh" escalate "$task" >/dev/null || exit 3; echo escalated; exit 0 ;;
  *) exit 3 ;;
esac
bash "$HERE/control.sh" round "$full" >/dev/null 2>&1 || exit 2
out="$(cd "$wt" && claude --bg --resume "$full" "$MSG" 2>&1 </dev/null)"
got="$(bash "$SESS" resume-id "$full" "$out" 2>/dev/null)"
case "$got" in
  same\ *) doc note "* $(now) woke ${got#same } for interrupted round" || exit 3; verb=woke ;;
  copy\ *) doc note "* $(now) resumed ${got#copy } for interrupted round" && doc set session "${got#copy }" \
             && bash "$SESS" remember "$root" "${got#copy }" || exit 3; verb=resumed ;;
  *) doc note "* $(now) resume launched; session id unresolved: $(printf '%s' "$out" | grep -oE '[0-9a-f]{8}' | tail -1)" \
       && doc set status blocked; exit 3 ;;
esac
bash "$HERE/park-session.sh" head "$task" >/dev/null 2>&1
echo "$verb ${got#* }"
