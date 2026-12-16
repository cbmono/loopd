#!/usr/bin/env bash
#
# review-harvest.test.sh — plugin/scripts/review-harvest.sh (learn-from-pr-reviews/task-001) against a gh stub
# serving fixtures: a row each for a review body, an inline and an issue comment; triggers, empty approvals,
# CodeRabbit boilerplate and repeats dropped; qa typed by its trailer, never a CodeRabbit quote of it; the lock,
# a re-run, the cursor after a failed shard write, the 50-PR, 4,000-character, text-cache and time bounds. No claude on
# PATH, as in CI: the labeller it runs after (review-label.test.sh) labels nothing here.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-harvest.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-harvest.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2%%$'\n'*}"; pass=$((pass+1))
       else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

mkdir -p "$TMP/bin" "$TMP/fix"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
[ "${1:-}" = api ] || exit 1
[ -z "${STUB_SLEEP:-}" ] || exec sleep "$STUB_SLEEP"
ep=""; for a in "$@"; do case "$a" in api|GET|-*) ;; *) ep="$a" ;; esac; done
f="$STUB_DIR/fix/$(printf '%s' "${ep%%\?*}" | tr / _).json"
case "$ep" in
  */pulls\?*) page="$(sed -n 's/.*[?&]page=\([0-9]*\).*/\1/p' <<<"$ep")"
    jq -c --argjson p "${page:-1}" '.[($p - 1) * 100:$p * 100]' "$f" 2>/dev/null || echo '[]' ;;
  *) cat "$f" 2>/dev/null || echo '[]' ;;
esac
STUB
chmod +x "$TMP/bin/gh"
ln -s "$(command -v jq)" "$TMP/bin/jq"
export STUB_DIR="$TMP" PATH="$TMP/bin:$(printf '%s' "$PATH" | tr ':' '\n' | while IFS= read -r d; do [ -x "$d/claude" ] || printf '%s:' "$d"; done | sed 's/:$//')"

fx() { printf '%s\n' "$2" > "$TMP/fix/$(printf '%s' "$1" | tr / _).json"; }
u() { printf '{"login":"%s","type":"%s","email":"%s@example.com"}' "$1" "${2:-User}" "$1"; }
pr() { printf '{"number":%s,"html_url":"https://github.com/%s/pull/%s","merged_at":%s,"updated_at":"%s","head":{"ref":"%s"},"user":%s}' \
  "$1" "$2" "$1" "$3" "$4" "$5" "$(u "$6")"; }
LONG="$(printf 'x%.0s' $(seq 1 5000))"
fixtures() {
  rm -f "$TMP/fix/"*
  fx repos/acme/app/pulls "[$(pr 2 acme/app '"2026-12-01T10:00:00Z"' 2026-12-01T10:00:00Z other example-user-007),
    $(pr 3 acme/app null 2026-11-20T00:00:00Z gone example-user-007),
    $(pr 1 acme/app '"2026-11-02T10:00:00Z"' 2026-11-02T10:00:00Z feat/x example-user-008)]"
  fx repos/acme/app/pulls/1/reviews "[
    {\"user\":$(u example-user-007),\"state\":\"CHANGES_REQUESTED\",\"body\":\"Rename this variable.\"},
    {\"user\":$(u 'coderabbitai[bot]' Bot),\"state\":\"APPROVED\",\"body\":\"\"},
    {\"user\":$(u 'coderabbitai[bot]' Bot),\"state\":\"COMMENTED\",\"body\":\"<!-- This is an auto-generated comment: summarize by coderabbit.ai -->\\n## Walkthrough\\nStuff.\"},
    {\"user\":$(u 'coderabbitai[bot]' Bot),\"state\":\"COMMENTED\",\"body\":\"Actionable comments posted: 1\\n> <!-- okf-verdict v1\\n> verdict: pass\"},
    {\"user\":$(u 'coderabbitai[bot]' Bot),\"state\":\"COMMENTED\",\"body\":\"<!-- okf-verdict v1\\nverdict: pass\\n-->\"},
    {\"user\":$(u example-user-008),\"state\":\"COMMENTED\",\"body\":\"| c | PASS | x |\\n<!-- okf-verdict v1\\nverdict: pass\\n-->\"}]"
  fx repos/acme/app/pulls/1/comments "[{\"user\":$(u example-user-007),\"body\":\"Off-by-one here.\"},
    {\"user\":$(u example-user-007),\"body\":\"Off-by-one   here. \"},{\"user\":$(u example-user-008),\"body\":\"Fixed in abc.\"}]"
  fx repos/acme/app/issues/1/comments "[{\"user\":$(u example-user-007),\"body\":\"@coderabbitai review\"},
    {\"user\":$(u 'github-actions[bot]' Bot),\"body\":\"Deploy preview ready.\"},
    {\"user\":$(u 'coderabbitai[bot]' Bot),\"body\":\"> [!NOTE]\\n> ## Reviews paused\\n<!-- This is an auto-generated comment: rate limited by coderabbit.ai -->\"}]"
  fx repos/acme/app/issues/2/comments "[{\"user\":$(u example-user-008),\"body\":\"$LONG\"}]"
  fx repos/acme/lib/pulls "[$(pr 7 acme/lib '"2026-12-02T10:00:00Z"' 2026-12-02T10:00:00Z feat/y example-user-008)]"
  fx repos/acme/lib/pulls/7/reviews "[{\"user\":$(u example-user-007),\"state\":\"COMMENTED\",\"body\":\"Guard the empty case.\"}]"
  fx repos/acme/lib/issues/7/comments "[{\"user\":$(u 'github-actions[bot]' Bot),\"body\":\"@Example-User-007 please review\"}]"
}
bundle() {
  B="$TMP/b$1"; mkdir -p "$B/projects/p/tasks"
  printf '{"org":"acme","reviewers":{"acme/app":"qa","acme/lib":{"login":"example-user-007","trigger":"@example-user-007 please review"}}}\n' \
    > "$B/instance.config.json"
  printf -- '---\ntype: Project\ntarget_repo: acme/app\n---\n' > "$B/projects/p/project.md"
  printf -- '---\ntype: Task\nstatus: done\nassignee: software-engineer\nbranch: feat/x\ntarget_repo: acme/lib\n---\nbranch: not-this\n' \
    > "$B/projects/p/tasks/task-001.md"
  : > "$TMP/calls"
}
run() { OUT="$(bash "$SCRIPT" --instance "$B" "$@" 2>&1)"; RC=$?; }
rows() { cat "$B/.loopd/review-ledger/"*.jsonl 2>/dev/null; }
row() { rows | jq -c --arg l "$1" --arg s "$2" 'select(.repo == "acme/app" and .login == $l and .source == $s) | del(.hash)'; }
count() { rows | grep -c . | tr -d ' '; }
H() { printf '%s' "$1" | sha; }
APP=https://github.com/acme/app/pull

echo "== a row each for a review body, an inline and an issue comment =="
fixtures; bundle 1; run
ok "exit 0" "$RC" 0
ok "review body: PR, repo, login, type, role" "$(row example-user-007 review)" \
  "{\"pr\":\"$APP/1\",\"repo\":\"acme/app\",\"login\":\"example-user-007\",\"type\":\"human\",\"role\":\"software-engineer\",\"source\":\"review\"}"
ok "…its hash is the sha256 of the normalised text" "$(rows | jq -r 'select(.login == "example-user-007" and .source == "review" and .repo == "acme/app") | .hash')" "$(H 'Rename this variable.')"
ok "inline comment row" "$(row example-user-007 inline | jq -r '[.pr, .type, .role] | @tsv')" "$APP/1	human	software-engineer"
ok "issue comment row, a bot" "$(row 'github-actions[bot]' issue | jq -r '[.pr, .type] | @tsv')" "$APP/1	bot"
ok "the text lives only in .review-text/" "$(cat "$B/.loopd/.review-text/$(H 'Rename this variable.').txt")" "Rename this variable."
ok "…which ignores itself" "$(cat "$B/.loopd/.review-text/.gitignore")" "*"
ok "no tracked row holds an email or comment text" "$(rows | grep -c '@\|Rename\|Off-by\|Deploy' | tr -d ' ')" 0
ok "shards by the merge month" "$(cd "$B/.loopd/review-ledger" && ls *.jsonl | tr '\n' ' ')" "2026-11.jsonl 2026-12.jsonl "
ok "a PR whose branch no task names is authored by human" "$(rows | jq -r "select(.pr == \"$APP/2\") | .role")" human
ok "a declared reviewer is typed declared" "$(rows | jq -r 'select(.repo == "acme/lib") | [.login, .type] | @tsv')" "example-user-007	declared"
ok "an unmerged PR is never read" "$(grep -c 'pulls/3/\|issues/3/' "$TMP/calls" | tr -d ' ')" 0

echo "== filtering by rule =="
ok "a non-author's bare triggers dropped: CodeRabbit's and the declared one" "$(rows | jq -r .source | grep -c issue | tr -d ' ')|$(rows | jq -r 'select(.repo == "acme/lib") | .source')" "2|review"
ok "an approval with an empty body is dropped" "$(rows | jq -r 'select(.pr == "'"$APP"'/1" and .type == "coderabbit") | .source' | tr '\n' ' ')" "review review "
ok "walkthrough and rate-limit boilerplate dropped" "$(row 'coderabbitai[bot]' issue)" ""
ok "a repeated hash on one PR is stored once" "$(row example-user-007 inline | grep -c . | tr -d ' ')" 1
ok "a qa verdict by the PR author is kept and typed qa" "$(row example-user-008 review | jq -r .type)" qa
ok "CodeRabbit with or quoting a trailer is coderabbit, never qa" "$(rows | jq -r 'select(.login == "coderabbitai[bot]") | .type' | sort -u)" coderabbit
ok "the PR author's own reply is dropped" "$(row example-user-008 inline)" ""
ok "six rows in all for acme/app #1" "$(rows | jq -r "select(.pr == \"$APP/1\") | .hash" | grep -c . | tr -d ' ')" 6

echo "== lock, catch-up and bounds =="
before="$(count)"
mkdir "$B/.loopd/.review-harvest.lock"; echo $$ > "$B/.loopd/.review-harvest.lock/pid"; : > "$TMP/calls"; run
ok "a held lock: exit 0, nothing read, nothing appended" "$RC|$(wc -l < "$TMP/calls" | tr -d ' ')|$(count)" "0|0|$before"
rm -rf "$B/.loopd/.review-harvest.lock"
run
ok "a second run appends no row" "$RC|$(count)" "0|$before"
ok "…the lock is released" "$([ -e "$B/.loopd/.review-harvest.lock" ] && echo held || echo free)" free
rm -f "$B/.loopd/review-ledger/cursor.tsv"; run
ok "with the cursor gone, a re-read still appends no row" "$RC|$(count)" "0|$before"
ok "the cursor holds each repo's last merged PR" "$(cat "$B/.loopd/review-ledger/cursor.tsv")" \
  "acme/app	2026-12-01T10:00:00Z	2
acme/lib	2026-12-02T10:00:00Z	7"
ok "text cut at 4,000 characters" "$(LC_ALL=C wc -c < "$B/.loopd/.review-text/$(H "$LONG").txt" | tr -d ' ')" 4000

bundle 2; mkdir -p "$B/.loopd/review-ledger/2026-11.jsonl"; run --repo acme/app
ok "a failed shard write: exit 1, no cursor written" "$RC|$([ -e "$B/.loopd/review-ledger/cursor.tsv" ] && echo cursor || echo none)" "1|none"
rmdir "$B/.loopd/review-ledger/2026-11.jsonl"; run --repo acme/app
ok "…the next run catches up" "$RC|$(cut -f1,3 "$B/.loopd/review-ledger/cursor.tsv")" "0|acme/app	2"

bundle 3
jq -n '[range(51; 0; -1) | {number: ., html_url: "https://github.com/acme/big/pull/\(.)", merged_at: (1790000000 + . * 60 | todate),
  updated_at: (1790000000 + . * 60 | todate), head: {ref: "b\(.)"}, user: {login: "example-user-008"}}]' > "$TMP/fix/repos_acme_big_pulls.json"
run --repo acme/big
ok "at most 50 PRs a run, oldest first" "$RC|$(grep -c 'pulls/[0-9]*/reviews' "$TMP/calls" | tr -d ' ')|$(cut -f3 "$B/.loopd/review-ledger/cursor.tsv")" "0|50|50"
: > "$TMP/calls"; run --repo acme/big
ok "…the rest next run" "$(grep -o 'pulls/[0-9]*/reviews' "$TMP/calls")|$(cut -f3 "$B/.loopd/review-ledger/cursor.tsv")" "pulls/51/reviews|51"

if "$(dirname "$SCRIPT")/loopd-python" --no-write >/dev/null 2>&1; then
  bundle req; printf '{"org":"acme","requiredReviewers":["Example-User-007[bot]"]}\n' > "$B/instance.config.json"; run --repo acme/lib
  ok "a required reviewer is typed declared" "$RC|$(rows | jq -r 'select(.source == "review") | [.login, .type] | @tsv')" "0|example-user-007	declared"
else echo "  SKIP  a required reviewer is typed declared: no Python 3.15 or newer"; fi

bundle 4; REVIEW_HARVEST_MAX_TEXTS=2 run --repo acme/app
ok "texts over the cap: the oldest dropped" "$(ls "$B/.loopd/.review-text" | grep -c '\.txt$' | tr -d ' ')|$([ -e "$B/.loopd/.review-text/$(H "$LONG").txt" ] && echo newest-kept)" "2|newest-kept"
ok "…and their rows marked unlabelled: dropped" "$(rows | jq -r 'select(.unlabelled == "dropped") | .pr' | sort | uniq -c | tr -s ' ')" " 5 $APP/1"

procs() { pgrep -f "sleep $1" | grep -c . | tr -d ' '; }
bundle 5; t0=$(date +%s); STUB_SLEEP=37 REVIEW_HARVEST_MAX_SECONDS=1 run --repo acme/app; dt=$(( $(date +%s) - t0 ))
ok "a gh hung 37 s: stopped at the 1 s bound, exit 1, nothing appended" "$RC|$([ "$dt" -lt 5 ] && echo bounded || echo "${dt}s")|$(count)" "1|bounded|0"
ok "…the hung gh is killed, not left running" "$(procs 37)" 0
ok "…its lock released" "$([ -e "$B/.loopd/.review-harvest.lock" ] && echo held || echo free)" free
mkdir "$B/.loopd/.review-harvest.lock"; echo 999999 > "$B/.loopd/.review-harvest.lock/pid"
run --repo acme/app
ok "a lock whose pid is dead is taken over" "$RC|$(count)" "0|7"
REVIEW_HARVEST_MAX_SECONDS=983 run --repo acme/app; sleep 0.3
ok "a finished run leaves no watchdog sleep behind" "$RC|$(procs 983)" "0|0"

echo "== usage =="
ok "no bundle: exit 2" "$(bash "$SCRIPT" --instance "$TMP/fix" >/dev/null 2>&1; echo $?)" 2
ok "a bad --repo: exit 2" "$(bash "$SCRIPT" --instance "$B" --repo 'a b' >/dev/null 2>&1; echo $?)" 2
ok "classed writing" "$(grep -c '^review-harvest.sh writing ' "$REPO/plugin/data/script-classes.txt")" 1
ok "the seed ignores the text cache and the lock" "$(grep -cxF -e '/.loopd/.review-text/' -e '/.loopd/.review-harvest.lock' "$REPO/plugin/seed/.gitignore")" 2

echo
echo "review-harvest.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
