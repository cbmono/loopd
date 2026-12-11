#!/usr/bin/env bash
#
# adoption-report.test.sh — plugin/scripts/adoption-report.sh (loopd-core/task-025) against a
# gh stub serving search/issues from a fixture: both markers counted once, ISO weeks in UTC,
# each author's first PR, created: windows split under the 1000 cap, UNKNOWN on every read
# it cannot trust, and no write call — the stub records any.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/adoption-report.sh"
CLASSES="$REPO/plugin/data/script-classes.txt"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/adoption-report.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "${2%%$'\n'*}"; pass=$((pass+1))
       else printf '  FAIL  %-62s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 not installed"; exit 1; }

mkdir -p "$TMP/bin" "$TMP/bundle" "$TMP/none"
printf '{"org": "acme"}\n' > "$TMP/bundle/instance.config.json"
printf '{"org": "acme", "prFooter": "none"}\n' > "$TMP/none/instance.config.json"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, os, re, sys
a = sys.argv[1:]
log = os.environ["STUB_DIR"]
open(log + "/calls", "a").write(" ".join(a) + "\n")
if a[:4] != ["api", "-X", "GET", "search/issues"] or any(x in ("POST", "PATCH", "PUT", "DELETE") for x in a):
    open(log + "/writes", "a").write(" ".join(a) + "\n"); sys.exit(1)
f = dict(x.split("=", 1) for x in a[5::2])
mode, n = os.environ.get("STUB_MODE", ""), int(f["page"])
if mode == "ratelimit":
    sys.stderr.write("gh: API rate limit exceeded for user ID 1. (HTTP 403)\n"); sys.exit(1)
if mode == "garbage":
    print("<html>unicorn</html>"); sys.exit(0)
if (mode == "page2" and n == 2) or n > 10:
    sys.stderr.write("gh: Cannot access beyond the first 1000 results (HTTP 422)\n"); sys.exit(1)
lo, hi = re.search(r"created:(\S+)\.\.(\S+)", f["q"]).groups()
key = "Criteria" if '"Criteria"' in f["q"] else "loopd"
prs = [p for p in json.load(open(log + "/prs.json")) if key.lower() in p["body"].lower() and lo <= p["created"][:10] <= hi]
total = len(prs) + (50 if mode == "short" else 0)
page = [] if mode == "short" and n > 1 else prs[(n - 1) * 100:n * 100]
if mode == "dup" and n == 2:
    page = prs[:1]
if mode == "badtype":
    page = [dict(p, merged="x") for p in page]
if mode == "drift" and n == 2:
    total += 1
if f.get("sort") != "created" or f.get("order") != "asc":
    sys.stderr.write("stub: unsorted search\n"); sys.exit(1)
print(json.dumps({"total_count": total, "incomplete_results": mode == "incomplete", "items": [
    {"html_url": p["url"], "user": {"login": p["login"], "email": p["login"] + "@example.com"},
     "created_at": p["created"], "state": "closed" if p["merged"] else "open", "body": p["body"],
     "pull_request": "x" if p["merged"] == "x" else {"merged_at": "2026-11-30T00:00:00Z" if p["merged"] else None}} for p in page]}))
STUB
chmod +x "$TMP/bin/gh"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH"

H=$'## Description\n\nAdds a retry.\n\n### Criteria (2 ✓ / 0 ✗)\n\n| a | ✓ | b |'
F=$'## Description\n\nAdds a retry.\n\nsupported by **loopd** :space_invader:'
N=$'## Description\n\nAdds a retry. Criteria live in loopd.\n\n## Criteria (1 ✓ / 0 ✗)\nsupported by loopd'
pr() { printf '{"url": "https://github.com/acme/app/pull/%s", "login": "%s", "created": "%s", "merged": %s, "body": %s}' \
  "$1" "$2" "$3" "$4" "$(printf '%s' "$5" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"; }
mixed() { { echo '['
  pr 1 example-user-007 2026-11-02T09:00:00Z true "$H"; echo ,
  pr 2 example-user-008 2026-11-03T09:00:00Z false "$F"; echo ,
  pr 3 example-user-007 2026-11-10T09:00:00Z true "$H"$'\n\n'"$F"; echo ,
  pr 4 example-user-009 2026-11-11T09:00:00Z true "$N"; echo ,
  pr 5 example-user-008 2026-11-12T09:00:00Z true "$H"; echo ,
  pr 6 example-user-009 2026-11-15T23:30:00Z false "$F"; echo ,
  pr 7 example-user-007 2026-10-01T09:00:00Z true "$H"
  echo ']'; } > "$TMP/prs.json"; }
run() { : > "$TMP/calls"; (cd "$TMP" && bash "$SCRIPT" --org acme --since 2026-11-01 "$@") > "$TMP/out" 2>"$TMP/err"; echo $?; }

echo "== a mixed set: heading, footer, both, neither =="
mixed
ok "exit 0"                                                  "$(run --instance "$TMP/bundle")" 0
ok "weeks oldest first: PRs and merged, both counted once"   "$(grep '^| 20' "$TMP/out")" \
  "$(printf '| 2026-W45 | 2 | 1 |\n| 2026-W46 | 3 | 2 |')"
ok "Sunday 23:30 UTC stays in its ISO week"                  "$(grep -c '^| 2026-W47' "$TMP/out")" 0
ok "each author's first PR, oldest first; neither not counted" "$(grep '^| example' "$TMP/out")" \
  "$(printf '%s\n' '| example-user-007 | 2026-11-02 | https://github.com/acme/app/pull/1 |' \
    '| example-user-008 | 2026-11-03 | https://github.com/acme/app/pull/2 |' \
    '| example-user-009 | 2026-11-15 | https://github.com/acme/app/pull/6 |')"
ok "a PR before --since is not seen"                         "$(grep -c 'pull/7 ' "$TMP/out")" 0
ok "one search per marker"                                   "$(wc -l < "$TMP/calls" | tr -d ' ')" 2
ok "no email and no body text printed"                       "$(grep -ciE '@|retry|space_invader' "$TMP/out")" 0

echo "== prFooter none: the heading alone =="
ok "exit 0"                                                  "$(run --instance "$TMP/none")" 0
ok "footer-only PRs are not counted"                         "$(grep '^| 20' "$TMP/out")" \
  "$(printf '| 2026-W45 | 1 | 1 |\n| 2026-W46 | 2 | 2 |')"
ok "…and only the heading is searched"                       "$(grep -c '"Criteria"' "$TMP/calls")/$(wc -l < "$TMP/calls" | tr -d ' ')" 1/1
ok "no bundle -> UNKNOWN, exit 2"                            "$(run; cat "$TMP/out")" "$(printf '2\nUNKNOWN: prFooter unresolved (pass --instance <bundle>)')"

echo "== past the 1000-result cap =="
python3 - "$TMP/prs.json" <<'PY'
import json, sys
h = "### Criteria (1 ✓ / 0 ✗)"
p = [{"url": "https://github.com/acme/app/pull/%d" % i, "login": "example-user-007", "merged": True, "body": h,
      "created": "2026-11-%02dT10:00:00Z" % (20 if i < 600 else 21)} for i in range(1100)]
json.dump(p, open(sys.argv[1], "w"))
PY
ok "1100 PRs over two days -> split windows, exit 0"         "$(run --instance "$TMP/none")" 0
ok "…all 1100 counted"                                       "$(grep '^| 20' "$TMP/out")" "| 2026-W47 | 1100 | 1100 |"
ok "…no window asked past page 10"                           "$(grep -c 'page=11' "$TMP/calls")" 0
python3 - "$TMP/prs.json" <<'PY'
import json, sys
p = [{"url": "https://github.com/acme/app/pull/%d" % i, "login": "example-user-007", "merged": True,
      "body": "### Criteria (1 ✓ / 0 ✗)", "created": "2026-11-20T10:00:00Z"} for i in range(1001)]
json.dump(p, open(sys.argv[1], "w"))
PY
ok "1001 PRs on one day -> exit 2"                           "$(run --instance "$TMP/none")" 2
ok "…UNKNOWN, never a short count"                           "$(cat "$TMP/out")" \
  'UNKNOWN: 1001 PRs created on 2026-11-20 match "Criteria", past the 1000-result search cap'

echo "== a read it cannot trust is UNKNOWN, exit 2 =="
python3 - "$TMP/prs.json" <<'PY'
import json, sys
p = [{"url": "https://github.com/acme/app/pull/%d" % i, "login": "example-user-007", "merged": True,
      "body": "### Criteria (1 ✓ / 0 ✗)", "created": "2026-11-20T10:00:00Z"} for i in range(101)]
json.dump(p, open(sys.argv[1], "w"))
PY
ok "101 PRs, two pages, read whole -> exit 0"                "$(run --instance "$TMP/none")" 0
ok "…all 101 counted"                                        "$(grep '^| 20' "$TMP/out")" "| 2026-W47 | 101 | 101 |"
ok "…page 2 was asked for"                                   "$(grep -c 'page=2' "$TMP/calls")" 1
ok "page 2 repeats a page-1 PR -> exit 2"                    "$(STUB_MODE=dup run --instance "$TMP/none")" 2
ok "…UNKNOWN naming the shortfall, never 100"                "$(cat "$TMP/out")" 'UNKNOWN: a search for "Criteria" returned 100 of 101 PRs'
for m in incomplete garbage page2 short drift badtype ratelimit; do
  ok "$m -> exit 2"                                          "$(STUB_MODE=$m run --instance "$TMP/none")" 2
  ok "…prints UNKNOWN and no table"                          "$(grep -c '^UNKNOWN: ' "$TMP/out")/$(grep -c '^|' "$TMP/out")" 1/0
done
ok "the rate limit is named"                                 "$(cat "$TMP/out")" "UNKNOWN: the search rate limit answered"

echo "== a non-ASCII footer is searched whole =="
mkdir -p "$TMP/de"; printf '{"org": "acme", "prFooter": "unterstützt von loopd"}\n' > "$TMP/de/instance.config.json"
ok "exit 0"                                                  "$(run --instance "$TMP/de")" 0
ok "…the phrase keeps the umlaut word"                       "$(grep -c '"unterstützt von loopd" in:body' "$TMP/calls")" 1

echo "== zero matches: header-only tables =="
echo '[]' > "$TMP/prs.json"
ok "exit 0"                                                  "$(run --instance "$TMP/bundle")" 0
ok "two headers, no rows"                                    "$(grep -c '^| Week\|^| Login' "$TMP/out")/$(grep -c '^| 20\|^| example' "$TMP/out")" 2/0

echo "== usage =="
for a in "" "--org" "--org acme --since 2026-13-45" "--org 'a b'" "--org acme --bogus x"; do
  ok "[$a] -> exit 2"                                        "$(eval "bash \"$SCRIPT\" $a" >/dev/null 2>&1; echo $?)" 2
done

echo "== read-only =="
ok "the stub records a write"                                "$(gh pr edit 1 --add-label x 2>/dev/null; gh api -X POST x 2>/dev/null; wc -l < "$TMP/writes" | tr -d ' ')" 2
rm -f "$TMP/writes"; mixed; run --instance "$TMP/bundle" >/dev/null
ok "the script made no write call"                           "$([ -e "$TMP/writes" ] && cat "$TMP/writes")" ""
ok "it is classed read-only"                                 "$(grep -c '^adoption-report.sh read-only$' "$CLASSES")" 1

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
