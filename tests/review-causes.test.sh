#!/usr/bin/env bash
#
# review-causes.test.sh — plugin/scripts/review-causes.sh (learn-from-pr-reviews/task-003): the four count tables and
# the clusters table over a hand-written ledger, unlabelled rows counted, the window by merge month; the
# changes-requested rate against a gh stub and a review-rounds.sh stub, a row per source and a PR carrying two counted
# once, --record appending; UNKNOWN, exit 2, for a missing ledger, an unreadable row or page and a truncated search.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-causes.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2%%$'\n'*}"; pass=$((pass+1))
       else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

S="$TMP/scripts"; cp -R "$REPO/plugin/scripts" "$S"; SCRIPT="$S/review-causes.sh"
cat > "$S/review-rounds.sh" <<'STUB'
#!/usr/bin/env bash
for=""; prev=""; for a; do [ "$prev" = --for ] && for="$a"; prev="$a"; done
printf '%s %s\n' "$1" "$for" >> "$STUB_DIR/rr-calls"
f="$STUB_DIR/rr/$1.$for"; [ -f "$f" ] || exit 2
cat "$f"; exit "$(cat "$f.rc" 2>/dev/null || echo 0)"
STUB
mkdir -p "$TMP/bin" "$TMP/fix" "$TMP/rr"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
ep=""; page=1
for a in "$@"; do case "$a" in page=*) page="${a#page=}" ;; repos/*|search/*) ep="$a" ;; esac; done
case "$ep" in search/issues) f="$STUB_DIR/fix/search.$page.json" ;; *) f="$STUB_DIR/fix/$(printf '%s' "${ep%%\?*}" | tr / _).json" ;; esac
[ -f "$f" ] && cat "$f"
STUB
chmod +x "$TMP/bin/gh"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH"

B="$TMP/b"; L="$B/.loopd/review-ledger"; mkdir -p "$B"; printf '{}\n' > "$B/instance.config.json"
run() { OUT="$(bash "$SCRIPT" --instance "$B" "$@" 2>&1)"; RC=$?; }
section() { awk -v h="== $1" 'index($0, h) == 1 { on = 1; next } /^==/ { on = 0 } on' <<<"$OUT"; }
A=https://github.com/acme/app/pull; LB=https://github.com/acme/lib/pull
r() { printf '{"pr":"%s","repo":"%s","login":"x","type":"%s","role":"%s","source":"review","hash":"h"%s}\n' "$@"; }
M="$(date -u +%Y-%m)"

echo "== counts and clusters from the ledger =="
run
ok "no ledger: UNKNOWN, exit 2" "$RC|$OUT" "2|UNKNOWN: no review ledger at $L"
mkdir -p "$L"
{ r "$A/1" acme/app human software-engineer ',"label":"correctness","generic":false,"cause":"c"'
  r "$A/1" acme/app coderabbit software-engineer ',"label":"correctness","generic":false,"cause":"c"'
  r "$A/2" acme/app qa software-engineer ',"label":"correctness","generic":false,"cause":"c"'
  r "$A/3" acme/app human human ',"label":"correctness","generic":false,"cause":"c"'
  r "$LB/1" acme/lib coderabbit human ',"label":"correctness","generic":false,"cause":"c"'
  r "$A/1" acme/app coderabbit software-engineer ',"label":"tests","generic":true,"cause":"c"'
  r "$LB/1" acme/lib bot human ',"label":"tests","generic":true,"cause":"c"'
  r "$LB/2" acme/lib human devops-engineer ',"label":"tests","generic":true,"cause":"c"'
  r "$A/2" acme/app human software-engineer ''
  r "$A/3" acme/app bot human ',"unlabelled":"dropped"'; } > "$L/$M.jsonl"
r "$A/9" acme/app human human ',"label":"correctness","generic":false,"cause":"c"' > "$L/2020-01.jsonl"
printf 'acme/app\t2026-01-01T00:00:00Z\t1\n' > "$L/cursor.tsv"
run
ok "exit 0" "$RC" 0
ok "the header counts rows and distinct PRs in the window" "$(head -n1 <<<"$OUT" | cut -d, -f1)" "review-causes: 10 comment(s) on 5 merged PR(s)"
ok "per category, an unlabelled row counted as unlabelled" "$(section 'by category')" $'5\tcorrectness\n3\ttests\n2\tunlabelled'
ok "per repo" "$(section 'by repo')" $'7\tacme/app\n3\tacme/lib'
ok "per reviewer type" "$(section 'by reviewer type')" $'4\thuman\n3\tcoderabbit\n2\tbot\n1\tqa'
ok "per authoring role" "$(section 'by role')" $'5\tsoftware-engineer\n4\thuman\n1\tdevops-engineer'
d=90; bucket="${d}d-$(jq -n --argjson d $d 'now / 86400 / $d | floor')"
fp() { printf '%s\t%s\t%s\t%s' "$1" "$2" "$3" "$bucket" | sha | cut -c1-12; }
ok "clusters: one org per repo, one loopd-generic across repos, 3 distinct PRs each" "$(section 'clusters')" \
  "$(printf 'scope\trepo\tcategory\tprs\tfingerprint\norg\tacme/app\tcorrectness\t3\t%s\nloopd-generic\t-\ttests\t3\t%s' \
    "$(fp org acme/app correctness)" "$(fp loopd-generic - tests)")"
run --since 2020-01-01
ok "--since reaches an older merge month" "$(section 'clusters' | awk -F'\t' '$3 == "correctness" { print $4 }')" 4
run --window-days 30
ok "--window-days moves the fingerprint bucket" "$(section 'clusters' | awk -F'\t' '$3 == "tests" { print $5 }')" \
  "$(printf 'loopd-generic\t-\ttests\t30d-%s' "$(jq -n 'now / 86400 / 30 | floor')" | sha | cut -c1-12)"
cp "$L/$M.jsonl" "$TMP/keep"; echo '{"pr":' >> "$L/$M.jsonl"
run
ok "an unreadable ledger row: UNKNOWN, exit 2" "$RC|$OUT" "2|UNKNOWN: $L/$M.jsonl has a row that is not a ledger row"
cp "$TMP/keep" "$L/$M.jsonl"

echo "== the changes-requested rate =="
item() { printf '{"number":%s}' "$1"; }
search() { printf '{"total_count":%s,"incomplete_results":%s,"items":[%s]}\n' "$1" "$2" "$3" > "$TMP/fix/search.1.json"; }
search 6 false "$(item 6),$(item 5),$(item 4),$(item 3),$(item 2),$(item 1)"
rv() { printf '%s\n' "$2" > "$TMP/fix/repos_acme_app_pulls_$1_reviews.json"; }
rv 1 '[{"state":"CHANGES_REQUESTED"}]'; rv 2 '[{"state":"COMMENTED"}]'; rv 3 '[]'
rv 4 '[{"state":"APPROVED"}]'; printf '[{"state":"CHANGES_REQUESTED"}]\n' >> "$TMP/fix/repos_acme_app_pulls_4_reviews.json"
rv 5 '[{"state":"APPROVED"}]'; rv 6 '[]'
q() { printf '%s' "$2" > "$TMP/rr/$1.qa"; printf '%s' "$3" > "$TMP/rr/$1.coderabbit"; }
q 1 '' 0; q 2 $'a1 changes-requested\n' 1; q 3 $'a1 pass\nb2 pass\n' 1
q 4 $'a1 pass\nb2 pass\n' 2; q 5 $'a1 pass\n' 1; q 6 $'a1 pass\n' 2
echo 1 > "$TMP/rr/3.qa.rc"
: > "$TMP/rr-calls"
run --rate --repo acme/app
ok "a row per source, PR 4 (formal on its 2nd page, 2 qa and 2 CodeRabbit rounds) once" "$RC|$OUT" \
  "0|review-causes: acme/app — changes requested on 5 of 6 merged PR(s), rate 0.83 (first source: formal 2, qa verdict 1, rounds 2)"
ok "…a PR already counted asks review-rounds.sh nothing" "$(grep -c '^[14] ' "$TMP/rr-calls")" 0
ok "…the rate needs no ledger" "$(mv "$L" "$TMP/L"; bash "$SCRIPT" --instance "$B" --rate --repo acme/app --limit 3 2>&1; echo "|$?"; mv "$TMP/L" "$L")" \
  "review-causes: acme/app — changes requested on 2 of 3 merged PR(s), rate 0.67 (first source: formal 1, qa verdict 0, rounds 1)
|0"
run --rate --repo acme/app --record; run --rate --repo acme/app --limit 3 --record
ok "--record appends, never overwrites" "$RC|$(cut -f2- "$L/rate.tsv")" $'0|acme/app\t0.83\t6\nacme/app\t0.67\t3'
ok "…each row opens with an ISO 8601 stamp" "$(grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z	' "$L/rate.tsv")" 2

echo "== UNKNOWN, never a short count =="
rm "$TMP/fix/repos_acme_app_pulls_5_reviews.json"
run --rate --repo acme/app
ok "an unreadable reviews page" "$RC|$OUT" "2|UNKNOWN: acme/app#5: reading its reviews failed"
rv 5 '[{"state":"APPROVED"}]'; rm "$TMP/rr/5.coderabbit"
run --rate --repo acme/app
ok "review-rounds.sh cannot count" "$RC|$OUT" "2|UNKNOWN: acme/app#5: review-rounds.sh could not count its CodeRabbit rounds"
q 5 $'a1 pass\n' 1
search 6 true "$(item 6),$(item 5),$(item 4),$(item 3),$(item 2),$(item 1)"
run --rate --repo acme/app
ok "a search the host marks incomplete" "$RC|$OUT" "2|UNKNOWN: acme/app: the host marked search page 1 incomplete"
search 8 false "$(item 6),$(item 5),$(item 4),$(item 3),$(item 2),$(item 1)"
run --rate --repo acme/app
ok "a search the host truncates" "$RC|$OUT" "2|UNKNOWN: acme/app: the search returned 6 of 8 merged PRs"
rm "$TMP/fix/search.1.json"
run --rate --repo acme/app
ok "an unreadable search page" "$RC|$OUT" "2|UNKNOWN: acme/app: search page 1 is unreadable"
search 0 false ""
run --rate --repo acme/app
ok "no merged PRs" "$RC|$OUT" "2|UNKNOWN: acme/app: no merged PRs"

echo "== usage =="
ok "--rate without --repo: exit 3" "$(bash "$SCRIPT" --instance "$B" --rate >/dev/null 2>&1; echo $?)" 3
ok "--record without --rate: exit 3" "$(bash "$SCRIPT" --instance "$B" --record >/dev/null 2>&1; echo $?)" 3
ok "--limit over 1,000: exit 3" "$(bash "$SCRIPT" --instance "$B" --rate --repo acme/app --limit 1001 >/dev/null 2>&1; echo $?)" 3
ok "no bundle: exit 3" "$(bash "$SCRIPT" --instance "$TMP/fix" >/dev/null 2>&1; echo $?)" 3
ok "classed writing" "$(grep -c '^review-causes.sh writing ' "$REPO/plugin/data/script-classes.txt")" 1
ok "docs/operations.md documents both modes" "$(grep -c 'review-causes.sh \[--instance\|review-causes.sh --rate' "$REPO/docs/operations.md")" 2

echo
echo "review-causes.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
