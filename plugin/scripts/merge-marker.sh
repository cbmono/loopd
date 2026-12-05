#!/usr/bin/env bash
# merge-marker.sh — the tick's merge marker: its one fixed line, and the read that finds it.
#   merge-marker.sh line <tick-id>    -> `Merged by loopd tick: <tick-id>`
#   merge-marker.sh read <pr-url>...  -> one line per URL, in order: `<url> <STATE> <head> <tick-id|->`,
#     from ONE `gh api graphql` call capped at PR_STATES_CAP seconds (10). A marker is a PR
#     comment whose whole body is the line; the last one wins, `-` is none.
# Exit 0 · 2 unknown (a URL off github.com, no `gh`, a failed, partial or capped read; prints
# nothing) · 1 usage. Writer: hooks/tick-merge-mark.sh. Reader: tick-outcome.sh.
# Reasoning: facts-from-code/task-007. Verified by tests/tick-merge-mark.test.sh.
set -uo pipefail
unset CDPATH

ID_RE='tick-[0-9]{8}T[0-9]{6}Z-[0-9a-z]+'
case "${1:-}" in
  line)
    [ $# -eq 2 ] && grep -qxE "$ID_RE" <<<"$2" || { echo "usage: merge-marker.sh line <tick-id>" >&2; exit 1; }
    printf 'Merged by loopd tick: %s\n' "$2"; exit 0 ;;
  read) shift; [ $# -gt 0 ] || { echo "usage: merge-marker.sh read <pr-url>..." >&2; exit 1; } ;;
  *) echo "usage: merge-marker.sh line <tick-id> | read <pr-url>..." >&2; exit 1 ;;
esac
command -v gh >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || exit 2
cap="${PR_STATES_CAP:-10}"
case "$cap" in ''|*[!0-9]*) exit 2 ;; esac

q="$(python3 - "$@" <<'PY'
import re, sys
parts = []
for i, u in enumerate(sys.argv[1:]):
    m = re.fullmatch(r"https://github\.com/([\w.-]+)/([\w.-]+)/pull/(\d+)", u)
    if not m:
        sys.exit(2)
    parts.append('p%d: repository(owner: "%s", name: "%s") { pullRequest(number: %s) '
                 '{ state headRefOid comments(last: 100) { nodes { body } } } }' % (i, m.group(1), m.group(2), m.group(3)))
print("query { %s }" % " ".join(parts))
PY
)" || exit 2

out="$(mktemp "${TMPDIR:-/tmp}/merge-marker.XXXXXX")" || exit 2
trap 'rm -f "$out"' EXIT
gh api graphql -f query="$q" > "$out" 2>/dev/null </dev/null &
pid=$!
( sleep "$cap"; kill "$pid" 2>/dev/null; sleep 2; kill -9 "$pid" 2>/dev/null ) >/dev/null 2>&1 &
dog=$!
wait "$pid"; rc=$?
kill "$dog" 2>/dev/null
[ "$rc" = 0 ] || exit 2

ID_RE="$ID_RE" python3 - "$out" "$@" <<'PY'
import json, os, re, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    assert not d.get("errors")
    rows = []
    for i, u in enumerate(sys.argv[2:]):
        pr = d["data"]["p%d" % i]["pullRequest"]
        st, head = pr["state"], pr["headRefOid"]
        assert st in ("OPEN", "CLOSED", "MERGED") and re.fullmatch(r"[0-9a-f]{40}", head)
        mark = "-"
        for c in pr["comments"]["nodes"]:
            m = re.fullmatch(r"Merged by loopd tick: (%s)" % os.environ["ID_RE"], (c.get("body") or "").strip())
            if m:
                mark = m.group(1)
        rows.append("%s %s %s %s" % (u, st, head, mark))
except Exception:
    sys.exit(2)
print("\n".join(rows))
PY
