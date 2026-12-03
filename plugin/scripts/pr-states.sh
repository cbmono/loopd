#!/usr/bin/env bash
#
# pr-states.sh — read the state of many pull requests in ONE `gh api graphql` call, capped
# at PR_STATES_CAP seconds (10) wall-clock: the call runs as a background job and is killed
# at the cap.
#
#   pr-states.sh <pr-url>...  -> one line per URL, in order: `<url> <STATE> <head> <merge|->`
#
# Exit 0 every URL read · 2 unknown (a URL it cannot parse or not on github.com, no `gh`, a failed,
# partial or capped read; prints nothing) · 1 usage. Verified by tests/session-handoff.test.sh.
set -uo pipefail
unset CDPATH

[ $# -gt 0 ] || { sed -n '7p' "$0" >&2; exit 1; }
command -v gh >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || exit 2
cap="${PR_STATES_CAP:-10}"
case "$cap" in ''|*[!0-9]*) exit 2 ;; esac

q="$(python3 - "$@" <<'PY'
import re, sys
hosts, parts = set(), []
for i, u in enumerate(sys.argv[1:]):
    m = re.fullmatch(r"https://(github\.com)/([\w.-]+)/([\w.-]+)/pull/(\d+)", u)
    if not m:
        sys.exit(2)
    hosts.add(m.group(1))
    parts.append('p%d: repository(owner: "%s", name: "%s") { pullRequest(number: %s) '
                 '{ state headRefOid mergeCommit { oid } } }' % (i, m.group(2), m.group(3), m.group(4)))
if len(hosts) != 1:
    sys.exit(2)
print(hosts.pop())
print("query { %s }" % " ".join(parts))
PY
)" || exit 2
host="${q%%$'\n'*}"; q="${q#*$'\n'}"

out="$(mktemp "${TMPDIR:-/tmp}/pr-states.XXXXXX")" || exit 2
trap 'rm -f "$out"' EXIT
gh api graphql --hostname "$host" -f query="$q" > "$out" 2>/dev/null </dev/null &
pid=$!
i=0
while kill -0 "$pid" 2>/dev/null; do
  [ "$i" -ge $((cap * 10)) ] && { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; exit 2; }
  sleep 0.1; i=$((i + 1))
done
wait "$pid" || exit 2

python3 - "$out" "$@" <<'PY'
import json, re, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    assert not d.get("errors")
    rows = []
    for i, u in enumerate(sys.argv[2:]):
        pr = d["data"]["p%d" % i]["pullRequest"]
        st, head = pr["state"], pr["headRefOid"]
        merge = (pr.get("mergeCommit") or {}).get("oid") or "-"
        assert st in ("OPEN", "CLOSED", "MERGED") and re.fullmatch(r"[0-9a-f]{40}", head)
        assert merge == "-" or re.fullmatch(r"[0-9a-f]{40}", merge)
        rows.append("%s %s %s %s" % (u, st, head, merge))
except Exception:
    sys.exit(2)
print("\n".join(rows))
PY
