#!/usr/bin/env bash
#
# review-label.test.sh — plugin/scripts/review-label.sh and scrub-check.sh (learn-from-pr-reviews/task-002) against a
# claude stub that counts its calls: no real model call. Labels, the 25/10 bounds, the flags, a cached hash at 0 calls,
# a bad category, malformed JSON, a non-zero exit and an unscrubbed cause each failing the batch, the third failure,
# text deletion, the usage row, --usage, the lock (plugin/scripts/lib/review-lock.sh), the 5,000-token ceiling, and the
# run after review-harvest.sh.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-label.sh"
SCRUB="$REPO/plugin/scripts/scrub-check.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-label.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2%%$'\n'*}"; pass=$((pass+1))
       else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
in="$(cat)"
{ printf 'call'; for a in "$@"; do printf ' [%s]' "$a"; done; printf ' plugin-dirs=%s\n' "${CLAUDE_CODE_PLUGIN_DIRS-unset}"; } >> "$STUB_DIR/calls"
printf '%s\n' "$in" >> "$STUB_DIR/inputs"
case "${STUB_MODE:-ok}" in
  exit) exit 1 ;;
  json) r='not json at all' ;;
  cat) r="$(jq -c '[.[] | {id, category: "vibes", generic: false, cause: "A plain cause."}]' <<<"$in")" ;;
  scrub) r="$(jq -c '[.[] | {id, category: "tests", generic: false, cause: "See https://example.com for it."}]' <<<"$in")" ;;
  mixed) r="$(jq -c '[.[] | {id, category: "tests", generic: false, cause: (if .id == 1 then "See evil.xyz for it." else "A plain cause." end)}]' <<<"$in")" ;;
  mention) r="$(jq -c '[.[] | {id, category: "style", generic: false, cause: "Ask carol before renaming."}]' <<<"$in")" ;;
  *) r="$(jq -c '[.[] | {id, category: (if (.text | test("test")) then "tests" elif (.text | test("Guard")) then "edge-case" else "style" end),
       generic: (.id == 1), cause: "The branch has no test."}]' <<<"$in")"
     r="\`\`\`json
$r
\`\`\`" ;;
esac
jq -n --arg r "$r" --argjson i "${STUB_IN:-1500}" '{type: "result", is_error: false, result: $r,
  usage: {input_tokens: 2, cache_creation_input_tokens: 0, cache_read_input_tokens: ($i - 2), output_tokens: 40}}'
STUB
chmod +x "$TMP/bin/claude"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH"
export CLAUDE_CODE_PLUGIN_DIRS="$TMP/should-be-unset"

bundle() {
  B="$TMP/b$1"; rm -rf "$B"; mkdir -p "$B/.loopd/review-ledger" "$B/.loopd/.review-text"
  printf '{}\n' > "$B/instance.config.json"; : > "$TMP/calls"; : > "$TMP/inputs"
}
add() {  # <text> <pr number> [repo]
  local h; h="$(printf '%s' "$1" | sha)"; printf '%s' "$1" > "$B/.loopd/.review-text/$h.txt"
  printf '{"pr":"https://github.com/%s/pull/%s","repo":"%s","login":"example-user-007","type":"human","role":"software-engineer","source":"inline","hash":"%s"}\n' \
    "${3:-acme/app}" "$2" "${3:-acme/app}" "$h" >> "$B/.loopd/review-ledger/2026-12.jsonl"
}
run() { OUT="$(bash "$SCRIPT" --instance "$B" "$@" 2>&1)"; RC=$?; }
calls() { grep -c '^call' "$TMP/calls" | tr -d ' '; }
rows() { cat "$B/.loopd/review-ledger/"*.jsonl; }
texts() { find "$B/.loopd/.review-text" -name '*.txt' | grep -c . | tr -d ' '; }

echo "== labels from the taxonomy, through one stubbed call =="
bundle 1; add "Add a test for the timeout." 1; add "And for the retry." 1; add "Guard the empty case." 2
run
ok "exit 0, one call" "$RC|$(calls)" "0|1"
lab() { rows | jq -r --arg h "$(printf '%s' "$1" | sha)" 'select(.hash == $h) | [.label, .generic, .cause] | @tsv'; }
ok "each row gets its own comment's label, generic flag and cause" "$(lab "Add a test for the timeout.")|$(lab "And for the retry.")|$(lab "Guard the empty case.")" \
  "tests	true	The branch has no test.|style	false	The branch has no test.|edge-case	false	The branch has no test."
ok "the call is Haiku with no tools, MCP, settings, skills or plugin dirs" \
  "$(grep -o '\[--model\] \[claude-haiku-5-5\]\|\[--tools\] \[\]\|\[--strict-mcp-config\]\|\[--setting-sources\] \[\]\|\[--disable-slash-commands\]\|plugin-dirs=unset' "$TMP/calls" | sort | tr '\n' ' ')" \
  "[--disable-slash-commands] [--model] [claude-haiku-5-5] [--setting-sources] [] [--strict-mcp-config] [--tools] [] plugin-dirs=unset "
ok "the MCP config names no server" "$(grep -c '\[--mcp-config\] \[{"mcpServers":{}}\]' "$TMP/calls" | tr -d ' ')" 1
ok "a labelled comment's text is deleted" "$(texts)" 0
ok "the usage row: <ISO> <prs> <calls> <input> <output>" "$(cut -f2- "$B/.loopd/review-ledger/label-usage.tsv")" "2	1	1500	40"
ok "…its stamp is ISO 8601 UTC" "$(cut -f1 "$B/.loopd/review-ledger/label-usage.tsv" | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' | tr -d ' ')" 1
ok "--usage: tokens per merged PR" "$(bash "$SCRIPT" --instance "$B" --usage)" \
  "review-label: 1 call(s), 1500 input + 40 output tokens, 2 merged PR(s) — 770 tokens per merged PR"
ok "--usage --since a later day: unknown, never 0" "$(bash "$SCRIPT" --instance "$B" --usage --since 2999-01-01)" \
  "review-label: 0 call(s), 0 input + 0 output tokens, 0 merged PR(s) since 2999-01-01 — tokens per merged PR unknown"

echo "== a cached hash costs zero calls =="
: > "$TMP/calls"; run
ok "a second run over the same ledger makes 0 calls" "$RC|$(calls)" "0|0"
ok "…and still appends its usage row" "$(tail -n1 "$B/.loopd/review-ledger/label-usage.tsv" | cut -f2-)" "0	0	0	0"
add "Add a test for the timeout." 9; : > "$TMP/calls"; run
ok "the same text on a new PR is labelled from the cache at 0 calls" "$RC|$(calls)|$(rows | jq -r 'select(.pr | endswith("/9")) | .label')" "0|0|tests"
ok "…and its text deleted" "$(texts)" 0

echo "== a failed answer is never a guessed label =="
for m in cat json exit scrub; do
  bundle "f$m"; add "Rename this." 1; add "Split this." 1
  STUB_MODE=$m run
  ok "$m: exit 1, the batch unlabelled with tries 1, texts kept" "$RC|$(rows | jq -r '[.label, .tries] | @tsv' | sort -u)|$(texts)" "1|	1|2"
done
STUB_MODE=json run; STUB_MODE=json run
ok "the third failure marks the batch unlabelled: failed" "$(rows | jq -r '[.label, .tries, .unlabelled] | @tsv' | sort -u)" "	3	failed"
ok "…and deletes its texts" "$(texts)" 0
: > "$TMP/calls"; run
ok "…a failed row is never sent again" "$RC|$(calls)" "0|0"
bundle mixed; add "Rename this." 1; add "Split this." 1; add "Guard that." 1
STUB_MODE=mixed run
ok "a refused cause fails only its comment: exit 1, two labelled, one tries 1" "$RC|$(rows | jq -r '[.label, .tries] | @tsv' | sort | tr '\n' ' ')|$(texts)" \
  "1|	1 tests	 tests	 |1"
bundle mention; add "Per @carol, rename this." 1; add "Rename that." 1
STUB_MODE=mention run
ok "a login named inside a comment is refused in its cause" "$(lab "Per @carol, rename this." | cut -f1)|$(rows | jq -r 'select(.tries == 1) | .tries' | grep -c . | tr -d ' ')" "|2"
bundle mention2; add "Rename that." 1
STUB_MODE=mention run
ok "…the same cause passes when no comment names that login" "$RC|$(lab "Rename that." | cut -f1)" "0|style"
bundle empty; rm -rf "$B/.loopd/review-ledger"; run
ok "a bundle with no ledger shard: exit 0, nothing to label" "$RC|$(grep -c 'nothing to label' <<<"$OUT" | tr -d ' ')" "0|1"

echo "== bounds: 25 texts a call, 10 calls a run, 5,000 input tokens a call =="
bundle 3; for i in $(seq 1 260); do add "Comment number $i." "$i"; done
run
ok "260 texts: 10 calls, 250 labelled, 10 left" "$RC|$(calls)|$(rows | jq -r 'select(.label != null) | .hash' | grep -c . | tr -d ' ')|$(texts)" "0|10|250|10"
ok "no call carries more than 25 texts" "$(jq -c 'length' "$TMP/inputs" | sort -n | tail -n1)" 25
: > "$TMP/calls"; run
ok "…the rest next run" "$RC|$(calls)|$(texts)" "0|1|0"
bundle 4; for i in 1 2 3; do add "$(printf 'y%.0s' $(seq 1 4000))$i" "$i"; done
run
ok "texts over 9,000 characters split across calls" "$RC|$(calls)" "0|2"
bundle 5; for i in 1 2 3; do add "Comment $i." 1; done; for i in $(seq 4 30); do add "Comment $i." 2; done
STUB_IN=5001 run
ok "a call over 5,000 input tokens: exit 4 after it, no second call" "$RC|$(calls)|$(texts)" "4|1|5"
ok "…its tokens are still recorded" "$(tail -n1 "$B/.loopd/review-ledger/label-usage.tsv" | cut -f3,4)" "1	5001"

echo "== the lock =="
bundle 6; add "Rename this." 1
mkdir "$B/.loopd/.review-harvest.lock"; echo $$ > "$B/.loopd/.review-harvest.lock/pid"; run
ok "a lock held by another live process: exit 0, no call" "$RC|$(calls)" "0|0"
rm -rf "$B/.loopd/.review-harvest.lock"; run
ok "run alone it takes the lock and releases it" "$RC|$(calls)|$([ -e "$B/.loopd/.review-harvest.lock" ] && echo held || echo free)" "0|1|free"

echo "== after review-harvest.sh, in its process, under its lock =="
mkdir -p "$TMP/fix"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
ep=""; for a in "$@"; do case "$a" in api|GET|-*) ;; *) ep="$a" ;; esac; done
case "$ep" in
  */pulls\?*) [ "${ep##*page=}" = 1 ] && printf '[{"number":1,"html_url":"https://github.com/acme/app/pull/1","merged_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z","head":{"ref":"x"},"user":{"login":"example-user-008"}}]' || echo '[]' ;;
  */pulls/1/reviews*) printf '[{"user":{"login":"example-user-007","type":"User"},"body":"Add a test for this."}]' ;;
  *) echo '[]' ;;
esac
STUB
chmod +x "$TMP/bin/gh"
bundle 7; HV="$REPO/plugin/scripts/review-harvest.sh"
OUT="$(bash "$HV" --instance "$B" --repo acme/app 2>&1)"; RC=$?
ok "the harvest labels its new row in the same run, one call" "$RC|$(calls)|$(rows | jq -r .label)" "0|1|tests"
ok "…the labeller ran under the harvest's lock, not refused by it" "$(grep -c 'is held' <<<"$OUT" | tr -d ' ')" 0
bundle 8; OUT="$(STUB_MODE=exit bash "$HV" --instance "$B" --repo acme/app 2>&1)"; RC=$?
ok "a labeller failure: harvest exit 0, the row kept unlabelled, its text kept" "$RC|$(rows | jq -r '[.label, .tries] | @tsv')|$(texts)" "0|	1|1"
ok "…and named on stderr" "$(grep -c 'review-label.sh exit 1' <<<"$OUT" | tr -d ' ')" 1

echo "== scrub-check.sh =="
sc() { printf '%s' "$1" | bash "$SCRUB" "${@:2}"; echo "$?"; }
ok "a plain cause is clean" "$(sc 'The branch has no test for the empty case.')" 0
ok "a URL or IP" "$(sc 'See https://x for it.')|$(sc 'Calls 10.0.0.1 directly.')" "url
1|url
1"
ok "a host, file name or member: a dot between word characters" \
  "$(sc 'See evil.xyz for details.')|$(sc 'index.html lacks a doctype.')|$(sc 'config.timeout is never read.')" "path
1|path
1|path
1"
ok "e.g., i.e. and a decimal stay clean" "$(sc 'A 1.5 s delay, e.g. on retry, i.e. always.')" 0
ok "PascalCase" "$(sc 'UserService skips the retry.')" "code
1"
ok "--lines: one verdict per line" "$(printf 'Fine.\nSee x.io\n' | bash "$SCRUB" --lines; echo "$?")" "ok
hostname
1"
ok "a path" "$(sc 'The helper in lib/util is duplicated.')" "path
1"
ok "a file name" "$(sc 'The deploy.sh script skips it.')" "path
1"
ok "a login" "$(sc 'As @someone said, rename it.')" "login
1"
ok "code" "$(sc 'Calls foo() twice.')|$(sc 'The retry_count is wrong.')|$(sc 'The maxRetries value is wrong.')" "code
1|code
1|code
1"
ok "a denied repo, org or login, as a whole word" "$(sc 'Acme style differs.' --deny acme)|$(sc 'Acmes differ.' --deny acme)" "name
1|0"
ok "a non-ASCII look-alike" "$(sc 'See ｈｔｔｐｓ for it.')" "nonascii
1"
ok "two lines" "$(sc $'One.\nTwo.')" "multiline
1"
ok "usage: exit 2" "$(bash "$SCRUB" --bogus </dev/null >/dev/null 2>&1; echo $?)" 2

echo "== usage and classes =="
ok "no bundle: exit 2" "$(bash "$SCRIPT" --instance "$TMP/fix" >/dev/null 2>&1; echo $?)" 2
ok "--since without --usage: exit 2" "$(bash "$SCRIPT" --instance "$B" --since 2026-01-01 >/dev/null 2>&1; echo $?)" 2
ok "the taxonomy: 12 categories plus other" "$(grep -v '^#' "$REPO/plugin/data/review-taxonomy.txt" | grep -c ':' | tr -d ' ')|$(grep -c '^other:' "$REPO/plugin/data/review-taxonomy.txt")" "13|1"
ok "classed: review-label.sh writing, scrub-check.sh read-only" \
  "$(grep -c '^review-label.sh writing \|^scrub-check.sh read-only$' "$REPO/plugin/data/script-classes.txt")" 2

echo
echo "review-label.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
