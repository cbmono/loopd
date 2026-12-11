#!/usr/bin/env bash
# adoption-report.sh — count an org's loopd PRs by ISO week, and each author's first one.
#   adoption-report.sh --org <org> [--since YYYY-MM-DD] [--instance <bundle>]
# A loopd PR's body has a `### Criteria (<N> ✓ / <M> ✗` heading or the resolved prFooter line
# (pr-footer-line.sh; none ⇒ the heading alone). One search/issues query per marker, split by
# created: windows until each is under the 1000-result cap, union by URL. --since: 90 days ago.
# Reads only; prints logins and PR URLs, never a body or an email.
# Exit 0 both tables (header-only on zero) · 2 usage, or `UNKNOWN: <why>` (a capped or
# incomplete search, an unreadable page, the rate limit, an unresolved prFooter).
# Docs: docs/operations.md → "Counting loopd's PRs". Tests: tests/adoption-report.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "$0")" && pwd)"
usage() { echo "usage: adoption-report.sh --org <org> [--since YYYY-MM-DD] [--instance <bundle>]" >&2; exit 2; }

org=; since=; inst=
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] && [ -n "$2" ] || usage
  case "$1" in
    --org) org="$2" ;;
    --since) since="$2" ;;
    --instance) inst="$2" ;;
    *) usage ;;
  esac
  shift 2
done
printf '%s' "$org" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9-]*$' || usage
[ -z "$since" ] || printf '%s' "$since" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || usage

footer="$(bash "$HERE/pr-footer-line.sh" ${inst:+--instance "$inst"})"
case "$?" in
  0) ;;
  3) footer= ;;
  2) echo "UNKNOWN: prFooter refused"; exit 2 ;;
  *) echo "UNKNOWN: prFooter unresolved (pass --instance <bundle>)"; exit 2 ;;
esac

exec python3 -I - "$org" "$since" "$footer" <<'PY'
import datetime as dt, json, re, subprocess, sys

org, since, footer = sys.argv[1:4]
today = dt.datetime.now(dt.timezone.utc).date()
DAY = dt.timedelta(days=1)
HEADING = re.compile(r"^### Criteria \(\d+ ✓ / \d+ ✗", re.M)
LOGIN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$")
URL = re.compile(r"^https://[^\s|()<>]+/pull/\d+$")

def unknown(why):
    print("UNKNOWN: " + why)
    sys.exit(2)

try:
    start = dt.date.fromisoformat(since) if since else today - 90 * DAY
except ValueError:
    sys.stderr.write("usage: --since takes a real date\n"); sys.exit(2)
if start > today:
    sys.stderr.write("usage: --since is after today\n"); sys.exit(2)

def page(q, n):
    r = subprocess.run(["gh", "api", "-X", "GET", "search/issues", "-f", "q=" + q,
                        "-f", "sort=created", "-f", "order=asc",
                        "-f", "per_page=100", "-f", "page=%d" % n],
                       capture_output=True, text=True)
    if r.returncode != 0:
        if re.search(r"rate limit", r.stdout + r.stderr, re.I):
            unknown("the search rate limit answered")
        unknown("a search page could not be read")
    try:
        d = json.loads(r.stdout)
    except ValueError:
        unknown("a search page could not be read")
    if not (isinstance(d, dict) and isinstance(d.get("items"), list)
            and isinstance(d.get("total_count"), int)):
        unknown("a search page could not be read")
    if d.get("incomplete_results") is not False:
        unknown("the host marked a search incomplete")
    return d

def search(term, a, b):
    q = "user:%s type:pr %s in:body created:%s..%s" % (org, term, a, b)
    d = page(q, 1)
    total = d["total_count"]
    if total > 1000:
        if a == b:
            unknown("%d PRs created on %s match %s, past the 1000-result search cap" % (total, a, term))
        mid = a + (b - a) // 2
        return search(term, a, mid) + search(term, mid + DAY, b)
    items, n = d["items"], 1
    while len(urls(items)) < total:
        n += 1
        more = page(q, n) if n <= 10 else {"items": [], "total_count": total}
        if not more["items"] or more["total_count"] != total:
            unknown("a search for %s returned %d of %d PRs" % (term, len(urls(items)), total))
        items += more["items"]
    return items

def urls(items):
    return {it.get("html_url") if isinstance(it, dict) else None for it in items}

def has_footer(body):
    want = footer.rstrip()
    return any(l.rstrip() == want for l in body.splitlines())

found = {}
terms = [('"Criteria"', lambda b: HEADING.search(b) is not None)]
if footer:
    words = re.findall(r"[^\W_]+", footer)
    if not words:
        unknown("prFooter has no word to search for")
    terms.append(('"%s"' % " ".join(words), has_footer))
for term, match in terms:
    for it in search(term, start, today):
        try:
            url, login, created = it["html_url"], it["user"]["login"], it["created_at"]
            merged = (it.get("pull_request") or {}).get("merged_at") is not None
            body = it.get("body") or ""
            when = dt.datetime.strptime(created, "%Y-%m-%dT%H:%M:%SZ")
        except (AttributeError, KeyError, TypeError, ValueError):
            unknown("a search result could not be read")
        if not (isinstance(body, str) and isinstance(url, str) and URL.match(url) and isinstance(login, str) and LOGIN.match(login)):
            unknown("a search result could not be read")
        if match(body):
            found[url] = (when, login, merged)

weeks, first = {}, {}
for url, (when, login, merged) in found.items():
    y, w, _ = when.isocalendar()
    row = weeks.setdefault("%04d-W%02d" % (y, w), [0, 0])
    row[0] += 1
    row[1] += merged
    if login not in first or (when, url) < first[login][:2]:
        first[login] = (when, url)

print("## loopd PRs per ISO week (UTC) — %s, created %s..%s\n" % (org, start, today))
print("| Week | PRs | Merged |\n|---|---|---|")
for wk in sorted(weeks):
    print("| %s | %d | %d |" % (wk, weeks[wk][0], weeks[wk][1]))
print("\n## First loopd PR per author since %s\n" % start)
print("| Login | Date | PR |\n|---|---|---|")
for login, (when, url) in sorted(first.items(), key=lambda kv: (kv[1], kv[0])):
    print("| %s | %s | %s |" % (login, when.date(), url))
PY
