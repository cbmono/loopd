#!/usr/bin/env bash
# question-dedupe.sh — merge or raise each advisor_notes concern a refine triage escalates.
#   question-dedupe.sh <task-doc> <entry>...
# Each <entry> is one advisor_notes concern verbatim, taken in advisor_notes order and printed as
# `merge Q<n> <line>` when its normalised text or non-empty cited file:line set equals a question
# on this task and its class allows it, else `raise Q<n> <line>` (the next free label). Writes
# only the ` · merged: Q<n>` marker, read back through fold-answers.sh --list.
# Exit: 0 printed · 2 usage, unreadable, or an entry not a concern in advisor_notes · 3 nothing written: the rewrite did not round-trip, or the task changed while read.
# Reasoning: plugin/tick-steps/step-2-refine-drafts.md → "Approach critique".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
FOLD="$HERE/fold-answers.sh"
. "$HERE/lib/critique-receipt.sh" || exit 2
usage() { sed -n '3p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "question-dedupe: python3 is required" >&2; exit 2; }
[ $# -ge 2 ] && [ -f "$1" ] && [ -r "$1" ] && [ -w "$1" ] || usage
task="$1"; shift

TMP="$(mktemp -d "${TMPDIR:-/tmp}/question-dedupe.XXXXXX")" || exit 2
read_sum="$(cksum < "$task")" || exit 2
trap 'rm -rf "$TMP"' EXIT
for k in advisor_notes open_questions answered_questions; do
  bash "$FOLD" --list "$task" "$k" > "$TMP/$k" 2>"$TMP/err" \
    || { echo "question-dedupe: cannot read $k: $(head -n1 "$TMP/err")" >&2; exit 2; }
done
printf '%s\0' "$@" > "$TMP/args"

python3 - "$task" "$TMP" "$CRITIQUE_RECEIPT" <<'PY'
import os, re, sys

task, tmp, receipt = sys.argv[1:4]
receipt = re.compile(receipt.replace("[[:space:]]", r"\s"))
CLASSES = ("gate", "spend", "credential", "deletion", "overturn", "ask-human", "none")
STAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by ([^ ]+))? · ")
HEAD = re.compile(r"^(?:task-\d+(?: task-\d+)*: )?(?:(?:BLOCKER|WARNING|SUGGESTION) )?(?:(?:pre-mortem|paraphrase): )?")
MARK = re.compile(r" · merged: Q\d+$")
TAG = re.compile(r" \[class: ([a-z-]+)\]$")
CITE = re.compile(r"(?<![^\s(\x60'\",;])([^\s(\x60'\",;]+\.[A-Za-z0-9]+) ?:(\d+(?:-\d+)?)")


def lines(name):
    return [l for l in open(os.path.join(tmp, name), encoding="utf-8").read().split("\n") if l]


def die(code, msg):
    print("question-dedupe: " + msg, file=sys.stderr)
    sys.exit(code)


def parse(line):
    s = line.split(" --- ", 1)[0].rstrip()
    while MARK.search(s):
        s = MARK.sub("", s)
    s = re.sub(r" · saw: .*$", "", s)
    t = TAG.search(s)
    cls = t.group(1) if t and t.group(1) in CLASSES else None
    s = TAG.sub("", s)
    s = STAMP.sub("", s, count=1)
    s = re.sub(r"^Q\d+: ", "", s)
    s = re.sub(r"^advisor: ", "", s)
    cites = frozenset(f + ":" + n for f, n in CITE.findall(s))
    s = HEAD.sub("", s, count=1)
    s = re.sub(r"\s+", " ", s).strip().rstrip("?.!").strip().lower()
    return s, cls, cites


def label(line):
    m = re.match(r"^(?:\S+(?: by \S+)? · )?Q(\d+): ", line)
    return int(m.group(1)) if m else None


def may_merge(c, t, no_by):
    if c is None or t is None:
        return False
    if no_by:
        return c == "none"
    return c == t or (c == "none" and t != "none")


notes = lines("advisor_notes")
opn = lines("open_questions")
ans = lines("answered_questions")
args = [a for a in open(os.path.join(tmp, "args"), encoding="utf-8").read().split("\0") if a]

taken, picked = set(), []
for a in args:
    i = next((i for i, n in enumerate(notes) if n == a and i not in taken), None)
    if i is None:
        die(2, "not an advisor_notes entry: %s" % a)
    if receipt.search(a):
        die(2, "a critique receipt, not a concern: %s" % a)
    taken.add(i)
    picked.append(i)
picked.sort()

targets = []
for e in opn:
    q = label(e)
    if q is not None:
        targets.append((q, parse(e), False))
for e in ans:
    q = label(STAMP.sub("", e, count=1))
    m = STAMP.match(e)
    if q is not None:
        targets.append((q, parse(e), not (m and m.group(1)) or m.group(1) == "<unknown>"))

nxt = max([q for q, _, _ in targets] + [0]) + 1
new = list(notes)
out = []
for i in picked:
    line = notes[i]
    m = re.search(r" · merged: (Q\d+)$", line)
    if m:
        out.append("merge %s %s" % (m.group(1), line))
        continue
    text, cls, cites = parse(line)
    hit = next((q for q, (tt, tc, tq), nb in targets
                if (tt == text or (cites and tq == cites)) and may_merge(cls, tc, nb)), None)
    if hit is not None:
        new[i] = "%s · merged: Q%d" % (line, hit)
        out.append("merge Q%d %s" % (hit, new[i]))
    else:
        targets.append((nxt, (text, cls, cites), False))
        out.append("raise Q%d %s" % (nxt, line))
        nxt += 1

with open(os.path.join(tmp, "new"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(new) + ("\n" if new else ""))
with open(os.path.join(tmp, "out"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(out) + "\n")
if new == notes:
    sys.exit(0)

src = open(task, encoding="utf-8").read()
ls = src.split("\n")
if not ls or ls[0] != "---":
    die(3, "no frontmatter")
end = next((j for j in range(1, len(ls)) if ls[j] == "---"), None)
start = next((j for j in range(1, end or 0) if re.match(r"^advisor_notes:", ls[j])), None)
if end is None or start is None:
    die(3, "no advisor_notes key to rewrite")
stop = start + 1
while stop < end and (ls[stop][:1] in (" ", "\t", "-") or not ls[stop].strip()):
    stop += 1
while stop - 1 > start and not ls[stop - 1].strip():
    stop -= 1
for e in new:
    if "\n" in e:
        die(3, "an entry contains a newline")
body = ["advisor_notes:"] + ['  - "%s"' % e.replace("\\", "\\\\").replace('"', '\\"') for e in new]
with open(os.path.join(tmp, "doc"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(ls[:start] + body + ls[stop:]))
PY
rc=$?
[ "$rc" = 0 ] || exit "$rc"

if [ -f "$TMP/doc" ]; then
  stage="$(mktemp "$(dirname "$task")/.question-dedupe.XXXXXX")" || exit 3
  { chmod "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o7777)[2:])' "$task")" "$stage" \
    && cat "$TMP/doc" > "$stage"; } || { rm -f "$stage"; exit 3; }
  got="$(bash "$FOLD" --list "$stage" advisor_notes 2>/dev/null)" || { rm -f "$stage"; echo "question-dedupe: the rewrite does not parse; nothing written" >&2; exit 3; }
  for k in open_questions answered_questions; do
    [ "$(bash "$FOLD" --list "$stage" "$k" 2>/dev/null)" = "$(cat "$TMP/$k")" ] \
      || { rm -f "$stage"; echo "question-dedupe: the rewrite moved $k; nothing written" >&2; exit 3; }
  done
  [ "$got" = "$(cat "$TMP/new")" ] || { rm -f "$stage"; echo "question-dedupe: advisor_notes did not round-trip; nothing written" >&2; exit 3; }
  [ "$(cksum < "$task")" = "$read_sum" ] || { rm -f "$stage"; echo "question-dedupe: $task changed while it was read; nothing written" >&2; exit 3; }
  mv "$stage" "$task" || { rm -f "$stage"; exit 3; }
fi
cat "$TMP/out"
