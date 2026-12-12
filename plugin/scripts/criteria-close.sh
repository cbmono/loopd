#!/usr/bin/env bash
# criteria-close.sh <task-doc> [--instance <bundle>] — step 5's call before it writes `done`: the core's
# read-only `criteria-owners` resolves the ✗ criteria of the task's merged PRs; prints the status to write.
#   verb 0 → `done` · 1 → one draft per distinct missing owner (add-task.sh --as project-manager --no-push
#   --text-file, opening `Slice N of task-NNN:`), then `done`, or `in-review` if add-task.sh fails
#   · 2, no interpreter or over MAX_DRAFTS missing owners → one `Q<n>: do:` entry, written once as reflect-deploy.sh writes it, then `in-review`.
# Filed drafts and the Q<n> go to stderr. Exit: 0 printed a status · 2 usage, or the Q<n> write failed.
# Reasoning: loopd-core/task-034.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
MAX_DRAFTS=8
usage() { sed -n '2p' "$0" >&2; exit 2; }
TASK=""; inst=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$TASK" ] || usage; TASK="$1"; shift ;;
  esac
done
[ -n "$TASK" ] && [ -f "$TASK" ] && [ -r "$TASK" ] || usage
command -v python3 >/dev/null 2>&1 || { echo "criteria-close: python3 is required" >&2; exit 2; }
TASK="$(cd "$(dirname "$TASK")" && pwd -P)/$(basename "$TASK")"
slug="$(basename "$(dirname "$(dirname "$TASK")")")"
[ -n "$inst" ] || inst="$(dirname "$(dirname "$(dirname "$(dirname "$TASK")")")")"
pid="$(basename "$TASK" | grep -oE '^task-[0-9]+')" || usage
WORK="$(mktemp -d "${TMPDIR:-/tmp}/criteria-close.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

rc=2
if py="$("$HERE/loopd-python" 2>/dev/null)" && [ -f "$HERE/../core/__main__.py" ]; then
  "$py" -I -X "pycache_prefix=${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$HERE/../core" \
    --instance "$inst" criteria-owners "$TASK" </dev/null >"$WORK/owners" 2>/dev/null
  rc=$?
else
  printf 'unknown\t-\tno Python 3.15 to run criteria-owners (loopd-python)\n' >"$WORK/owners"
fi

who="$(awk -F'\t' '$1 == "missing" { print $2 }' "$WORK/owners" | awk '!seen[$0]++')"
n="$(printf '%s' "$who" | grep -c .)"
if [ "$rc" = 1 ] && [ "$n" -gt "$MAX_DRAFTS" ]; then
  rc=2; printf 'unknown\t-\t%s missing owners, over the %s one close files as drafts\n' "$n" "$MAX_DRAFTS" >"$WORK/owners"
fi

case "$rc" in
  0) echo done; exit 0 ;;
  1)
    while IFS= read -r owner; do
      [ -n "$owner" ] || continue
      lead="$owner"; [ "${owner#slice }" = "$owner" ] || lead="Slice ${owner#slice }"
      awk -F'\t' -v o="$owner" -v lead="$lead" -v pid="$pid" '
        BEGIN { printf "%s of %s: the ✗ criteria its merged PR left to %s.", lead, pid, o }
        $1 == "missing" && $2 == o { printf " (%d) %s.", ++n, $3 }
        END { print "" }' "$WORK/owners" > "$WORK/desc"
      if ! out="$(bash "$HERE/add-task.sh" --instance "$inst" --as project-manager --no-push "$slug" \
                  --text-file "$WORK/desc" 2>&1)"; then
        printf 'criteria-close: add-task.sh failed for %s: %s\n' "$owner" "$out" >&2
        echo in-review; exit 0
      fi
      printf 'criteria-close: filed %s for %s\n' "${out#added }" "$owner" >&2
    done <<EOF
$who
EOF
    echo done; exit 0 ;;
esac

why="$(awk -F'\t' '$1 == "unknown" { print $3; exit }' "$WORK/owners" | tr -d '\000-\037' | sed 's/---*/-/g' | cut -c1-200)"
[ -n "$why" ] || why="criteria-owners exited $rc"
q="$(grep -oE '· criteria owners unknown · .* · Q[0-9]+$' "$TASK" | head -n 1 | grep -oE 'Q[0-9]+$')"
[ -n "$q" ] && { echo "criteria-close: already $q" >&2; echo in-review; exit 0; }

fm="$(awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit } { print }' "$TASK")"
prs="$(printf '%s\n' "$fm" | awk '/^pr:/ { on = 1 } on && /^[A-Za-z_]+:/ && !/^pr:/ { exit } on' |
       grep -oE 'https://[^]"[:space:],]+/pull/[0-9]+' | tr '\n' ' ' | sed 's/ $//')"
[ -n "$prs" ] || prs="(no PR in pr:)"
qn="$( { bash "$HERE/fold-answers.sh" --list "$TASK" open_questions; bash "$HERE/fold-answers.sh" --list "$TASK" answered_questions
         sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$TASK"; } 2>/dev/null \
      | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
q="Q$(( ${qn:-0} + 1 ))"
entry="$q: do: check the ✗ criteria of $prs, which criteria-owners could not read ($why); file each owner as a task or accept it, then answer done"
tmp="$(dirname "$TASK")/.criteria-close.$$.md"
cp -p "$TASK" "$tmp" || exit 2
bash "$HERE/fold-answers.sh" --add "$tmp" "$entry" >/dev/null || { rm -f "$tmp"; echo in-review; exit 2; }
python3 - "$tmp" "$q" "$prs" "$why" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" <<'PY' || { rm -f "$tmp"; echo in-review; exit 2; }
import re, sys
path, q, prs, why, now = sys.argv[1:6]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].split("\n")
def append_to(heading, add):
    at = next((i for i, l in enumerate(lines) if re.match(re.escape(heading) + r"\s*$", l)), None)
    if at is None:
        while lines and not lines[-1].strip():
            lines.pop()
        lines.extend(["", heading, ""] + add + [""])
        return
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = add
append_to("## Question details", ["", "### " + q, "Recommendation: done", "Options:", "1. done", "Context:",
    "- Depth 1: %s merged, and whether its ✗ criteria have owners could not be read: %s." % (prs, why),
    "- Depth 2: The task stays in-review so no deferred criterion is lost; file each owner as a task or accept the row, then answer done.",
    "- Depth 3: `criteria-close.sh` runs the core's `criteria-owners` before step 5 writes done."])
append_to("# Notes", ["* %s · criteria owners unknown · %s · %s" % (now, prs, q)])
out = head + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
[ "$(bash "$HERE/fold-answers.sh" --list "$tmp" open_questions 2>/dev/null | grep -cF "$q: do: check the ✗ criteria")" = 1 ] \
  && [ "$(grep -cF "· criteria owners unknown ·" "$tmp")" = 1 ] && mv -f "$tmp" "$TASK" || { rm -f "$tmp"; echo in-review; exit 2; }
echo "criteria-close: $q" >&2
echo in-review
