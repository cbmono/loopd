#!/usr/bin/env bash
# pr-body-from-criteria.sh — print the early draft-PR body for a task: `## Description`, a
# TL;DR, a `Verified:` line citing the branch, every `acceptance_criteria` entry as a `✗`
# row and a `none — nothing decided yet` placeholder, which clears `pr-body-clearance.sh`.
#   Usage: pr-body-from-criteria.sh <task-doc> [--slice <id>]
# `--slice`: only the rows that slice owns in `pr_criteria:`, each led by its number, and one
# line naming every other criterion and the slice or PR it lands in (SCHEMA.md → "Slice PRs").
# Exit: 0 printed · 2 usage or unreadable file · 3 no frontmatter, no criteria, no `branch:`
# or no `target_repo:` (the task's, else its project's), named on stderr.
# The agent rewrites both placeholders before `gh pr ready`: software-engineer.md step 5.
set -uo pipefail
unset CDPATH

[ $# -eq 1 ] || { [ $# -eq 3 ] && [ "$2" = --slice ]; } || { sed -n '5p' "$0" >&2; exit 2; }
[ -f "$1" ] && [ -r "$1" ] || { echo "pr-body-from-criteria: cannot read $1" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "pr-body-from-criteria: python3 is required" >&2; exit 2; }
owned=""; others=""
if [ $# -eq 3 ]; then
  owned="$(bash "$(dirname "$0")/slice-map.sh" owned "$1" "$3")" && [ -n "$owned" ] \
    || { echo "pr-body-from-criteria: no slice $3 in the pr_criteria: of $1" >&2; exit 3; }
  others="$(bash "$(dirname "$0")/slice-map.sh" others "$1" "$3")" || exit 3
fi

python3 - "$1" "$owned" "$others" <<'PY'
import os, re, sys

ESC = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "/": "/"}


def die(msg):
    sys.stderr.write("pr-body-from-criteria: %s\n" % msg)
    sys.exit(3)


def fm(path):
    try:
        text = open(path, encoding="utf-8").read()
    except OSError:
        return None
    if not text.startswith("---\n"):
        return None
    end = text.find("\n---", 3)
    return None if end < 0 else text[4:end + 1]


def field(text, key):
    m = re.search(r"^%s:[ \t]*(.*)$" % re.escape(key), text or "", re.M)
    if not m:
        return ""
    v = re.sub(r"[ \t]+#.*$", "", m.group(1)).strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
        v = v[1:-1]
    return v.strip()


def scalar(text, i):
    q = text[i]
    buf = []
    i += 1
    while i < len(text):
        c = text[i]
        if q == '"' and c == "\\" and i + 1 < len(text):
            if text[i + 1] not in ESC:
                die("unsupported escape \\%s in acceptance_criteria" % text[i + 1])
            buf.append(ESC[text[i + 1]])
            i += 2
            continue
        if c == q:
            if q == "'" and text[i + 1:i + 2] == "'":
                buf.append("'")
                i += 2
                continue
            return "".join(buf), i + 1
        buf.append(c)
        i += 1
    die("unterminated quoted entry in acceptance_criteria")


def criteria(text):
    m = re.search(r"^acceptance_criteria:[ \t]*", text, re.M)
    if not m:
        return []
    i, out = m.end(), []
    if text[i:i + 1] == "[":
        i += 1
        while i < len(text):
            while i < len(text) and text[i] in " \t\n,":
                i += 1
            if text[i:i + 1] == "]":
                return out
            if text[i:i + 1] in "\"'":
                v, i = scalar(text, i)
            else:
                j = i
                while j < len(text) and text[j] not in ",]\n":
                    j += 1
                v, i = text[i:j].strip(), j
            out.append(v)
        die("unterminated flow list in acceptance_criteria")
    i = text.find("\n", i) + 1
    while 0 < i < len(text):
        blank = re.match(r"[ \t]*\n", text[i:])
        if blank:
            i += blank.end()
            continue
        m = re.match(r"([ \t]*)- [ \t]*", text[i:])
        if not m:
            break
        i += m.end()
        if text[i:i + 1] in "\"'":
            v, i = scalar(text, i)
            i = text.find("\n", i) + 1
        else:
            j = text.find("\n", i)
            parts = [text[i:j].strip()]
            i = j + 1
            while i < len(text) and re.match(r"[ \t]+[^ \t\-\n]", text[i:]):
                j = text.find("\n", i)
                parts.append(text[i:j].strip())
                i = j + 1
            v = " ".join(parts)
        out.append(v)
    return out


def cell(s):
    s = re.sub(r"[ \t]*\r?\n[ \t]*", "<br>", s.strip())
    s = re.sub(r"[\x00-\x08\x0b-\x1f\x7f\t]", " ", s)
    return s.replace("|", "\\|")


path = sys.argv[1]
head = fm(path)
if head is None:
    die("no frontmatter in %s" % path)
crit = [c for c in criteria(head) if c.strip()]
if not crit:
    die("no acceptance_criteria in %s" % path)
branch = field(head, "branch")
if not branch:
    die("no branch: in %s" % path)
repo = field(head, "target_repo")
if not repo:
    repo = field(fm(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(path))), "project.md")), "target_repo")
if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repo or ""):
    die("no target_repo: in %s or its project.md" % path)
title = cell(field(head, "title") or "this task")

own = [int(x) for x in sys.argv[2].split()]
if any(k < 1 or k > len(crit) for k in own):
    die("slice owns a criterion the task does not have")
rows = [(k, crit[k - 1]) for k in own] if own else [(0, c) for c in crit]
n = len(rows)
print("## Description\n")
print("Draft opened at the first push for %s; every criterion below is unverified until it is marked ready.\n" % title)
print("Verified: nothing yet; the work is on [%s](https://github.com/%s/tree/%s).\n" % (branch, repo, branch))
print("### Criteria (0 ✓ / %d ✗ — not yet verified)\n" % n)
if own:
    print("| # | Criterion | ✓ | Verified by |\n|---|---|---|---|")
    for k, c in rows:
        print("| %d | %s | ✗ | not yet verified |" % (k, cell(c)))
    lands = {}
    for line in sys.argv[3].splitlines():
        k, s, u = line.split("\t")
        lands.setdefault((int(s), u), []).append(k)
    if lands:
        print("\nOther criteria: " + "; ".join("%s in slice %d%s" % (", ".join(ks), s, "" if u == "-" else " (%s)" % u)
                                          for (s, u), ks in sorted(lands.items())) + ".")
else:
    print("| Criterion | ✓ | Verified by |\n|---|---|---|")
    for _, c in rows:
        print("| %s | ✗ | not yet verified |" % cell(c))
print("\n### Decided without asking\n\nnone — nothing decided yet")
PY
