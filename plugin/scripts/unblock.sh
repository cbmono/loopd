#!/usr/bin/env bash
#
# unblock.sh — return one `blocked` task to `ready`, carrying the person's decision.
#
#   Usage: unblock.sh [--instance DIR] [--no-publish] <task-doc> [--decision | --grant | --note <words>... | --done [<artifact>...]]
#
# No --decision: print the current `parked:` note (lib/parked-note.sh), else last_blocker, and the
# escalation note, write nothing. With one: a
# `# Notes` line stamped `by <login>`, stall_count 0, status ready, committed as the human.
# --grant: only the `grant — (at <status>) …` line, on any status, committed and pushed the same way.
# --note: the same, as `note — (main session, at <status>) …`: context for the next round, never a grant.
# --done (answer.sh --done, after its checks): `status: done`, a `done — no dispatch` line, `artifacts:` and `# Result`.
# --no-publish: the write only, no commit, push or rebuild (answer.sh --no-publish passes it).
# Exit: 0 done · 1 refused, one sentence · 2 usage · 3 a write failed, or the doc was dirty
#       4 committed, but the commit or push failed — nothing forced. Reasoning: interactive-board/task-003.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '5p' "$0" >&2; exit 2; }
refuse() { echo "$*"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "unblock: python3 is required" >&2; exit 2; }
. "$HERE/lib/rerender-awaiting.sh" || exit 2
. "$HERE/lib/parked-note.sh" || exit 2

inst="."; doc=""; decided=0; kind=unblocked; words=(); arts=(); nopub=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --no-publish) nopub=1; shift ;;
    --decision) decided=1; shift; words+=("$@"); break ;;
    --grant)    decided=1; kind=grant; shift; words+=("$@"); break ;;
    --note)     decided=1; kind=note; shift; words+=("$@"); break ;;
    --done)     decided=1; kind=done; shift; arts=("$@"); words=(no dispatch); break ;;
    -h|--help)  usage ;;
    *) [ -z "$doc" ] || usage; doc="$1"; shift ;;
  esac
done
[ -n "$doc" ] || usage
[ -r "$doc" ] || refuse "No task document at $doc."
task="$(basename "$doc" .md)"

# fm <key> — the first frontmatter value of <key>, one level of quotes removed.
fm() {
  python3 - "$doc" "$1" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
if not lines or lines[0] != "---":
    sys.exit(0)
for l in lines[1:]:
    if l == "---":
        break
    m = re.match(r"%s:\s*(.*?)\s*$" % re.escape(sys.argv[2]), l)
    if m:
        v = m.group(1)
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
            v = v[1:-1].replace('\\"', '"').replace("\\\\", "\\")
        print(v)
        break
PY
}

status="$(fm status)"
case $kind in grant|note|done) ;; *) [ "$status" = blocked ] || refuse "$task is ${status:-without a status}, not blocked — there is nothing to unblock." ;; esac
[ "$kind" != done ] || bash "$HERE/research-deliverable.sh" "$doc" >/dev/null 2>&1 ||
  refuse "$task is not a never-dispatched research task research-deliverable.sh clears — nothing to close."

if [ "$decided" -eq 0 ]; then
  echo "$task is blocked."
  parked="$(parked_note "$doc" 2>/dev/null)" || parked=""
  echo "Last blocker: ${parked:-$(fm last_blocker)}"
  note="$(grep -E '^- \*\*Stalled [0-9]+/[0-9]+ rounds' "$doc" | tail -n1)"
  echo "Escalation: ${note:-none recorded}"
  exit 0
fi
decision="$(printf '%s ' ${words[@]+"${words[@]}"} | tr '\n\t\r' '   ' | sed 's/  */ /g; s/^ //; s/ $//')"
[ -n "$decision" ] || usage

dir="$(cd "$(dirname "$doc")" && pwd -P)"
if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
   [ -n "$(git -C "$dir" status --porcelain -- "$(basename "$doc")")" ]; then
  echo "unblock: $doc has uncommitted changes; commit or discard them first" >&2; exit 3
fi
login="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"
[ -n "$login" ] || login="<unknown>"
at=""; [[ "$status" =~ ^[a-z][a-z-]*$ ]] && at="at $status"
case $kind in grant) at="${at:+($at) }" ;; note) at="(main session${at:+, $at}) " ;; *) at="" ;; esac
line="- $(date -u +%Y-%m-%dT%H:%M:%SZ) by $login: $kind — $at$decision"

# Retry-safe: the note, `stall_count: 0` and `status: ready` land in ONE atomic replace, so a
# failure leaves the task blocked and unchanged, and a retry writes it once.
python3 - "$doc" "$line" "$kind" ${arts[@]+"${arts[@]}"} <<'PY' || { echo "unblock: could not write the $kind line" >&2; exit 3; }
import os, re, shutil, sys, tempfile
path, note, kind, arts = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
lines = open(path, encoding="utf-8").read().rstrip("\n").split("\n")
close = next((i for i in range(1, len(lines)) if lines[i] == "---"), 0)
st = next((i for i in range(1, close) if re.match(r"status:", lines[i])), None)
if st is None:
    sys.exit(1)
if kind == "unblocked":
    lines[st] = "status: ready"
    sc = next((i for i in range(1, close) if re.match(r"stall_count:", lines[i])), None)
    if sc is None:
        lines.insert(close, "stall_count: 0")
    else:
        lines[sc] = "stall_count: 0"
if kind == "done":
    lines[st] = "status: done"
    if arts:
        ar = next((i for i in range(1, close) if re.match(r"artifacts:", lines[i])), None)
        have, end = [], close
        if ar is not None:
            v = lines[ar][len("artifacts:"):].strip()
            if v.startswith("["):
                have = [x.strip().strip("\"'") for x in v.strip("[] ").split(",") if x.strip()]
                end = ar + 1
            else:
                end = ar + 1
                while end < close and re.match(r"\s*-\s|\s*-$|\s*$", lines[end]):
                    m = re.match(r"\s*-\s*(.*?)\s*$", lines[end])
                    if m and m.group(1):
                        have.append(m.group(1).strip("\"'"))
                    end += 1
        keep = have + [a for a in arts if a not in have]
        flow = "artifacts: [ " + ", ".join(a if re.fullmatch(r"[A-Za-z0-9._/-]+", a) else '"%s"' % a.replace('"', '\\"') for a in keep) + " ]"
        if ar is None:
            lines.insert(close, flow)
            close += 1
        else:
            lines[ar:end] = [flow]
            close -= end - ar - 1
        result = "Closed by the owner without a dispatch; the deliverable: " + ", ".join(arts) + "."
    else:
        result = "Closed by the owner without a dispatch; no checked deliverable path."
    rs = next((i for i, l in enumerate(lines) if l.rstrip() == "# Result"), None)
    if rs is None:
        nt = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), len(lines))
        lines[nt:nt] = ["# Result", "", result, ""] if nt < len(lines) else ["", "# Result", "", result]
    else:
        end = next((i for i in range(rs + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
        while end > rs + 1 and not lines[end - 1].strip():
            end -= 1
        lines[end:end] = ["", result]
at = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
if at is None:
    lines += ["", "# Notes", "", note]
else:
    end = next((i for i in range(at + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
    while end > at + 1 and not lines[end - 1].strip():
        end -= 1
    lines[end:end] = (["", note] if end == at + 1 else [note]) + ([""] if end < len(lines) and lines[end].startswith("# ") else [])
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".unblock.")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    shutil.copymode(path, tmp)
    os.replace(tmp, path)
except BaseException:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
PY
if [ "$kind" = done ]; then subj="close $task as done"; echo "closed $task as done: no dispatch"
elif [ "$kind" != unblocked ]; then subj="$kind on $task"; echo "$kind recorded on $task: $decision"
else subj="unblock $task"; echo "unblocked $task: back to ready with your decision — the next tick dispatches it."; fi

[ "$nopub" -eq 0 ] || { echo "written, not committed (--no-publish)"; exit 0; }
root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git work tree: nothing committed"; exit 0; }
( cd "$root" && bash "$HERE/commit-as.sh" human "docs: $subj" --stage -- "$dir/$(basename "$doc")" >/dev/null ) ||
  { echo "unblock: recorded, but the commit failed — commit it by hand" >&2; exit 4; }
bash "$HERE/push-commit.sh" "$root"; rc=$?
rerender_awaiting "$dir/$(basename "$doc")"
case $rc in
  0) echo "committed and pushed" ;;
  3) echo "committed; no upstream, so not pushed" ;;
  *) exit 4 ;;
esac
