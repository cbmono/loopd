#!/usr/bin/env bash
#
# review-propose.test.sh — plugin/scripts/review-propose.sh (learn-from-pr-reviews/task-004) against a claude stub:
# no real model call. One draft per fix kind through add-task.sh, the deep-tier model and the no-tools flags, an input
# of causes and counts with no comment text, proposed.txt skipping a cluster, one cluster a run, no reviewFixProject,
# a failed and an unparseable call proposing nothing and retried, no commit and no knowledge/ write, the lock, and the
# run after review-label.sh inside review-harvest.sh.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-propose.sh"
command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || { echo "SKIP: python3 or jq absent"; echo "pass=0 fail=0"; exit 0; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-propose.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "${2%%$'\n'*}"; pass=$((pass+1))
       else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
in="$(cat)"
{ printf 'call'; for a in "$@"; do printf ' [%s]' "$a"; done; printf ' plugin-dirs=%s\n' "${CLAUDE_CODE_PLUGIN_DIRS-unset}"; } >> "$STUB_DIR/calls"
printf '%s\n' "$in" >> "$STUB_DIR/inputs"
if jq -e 'type == "array"' <<<"$in" >/dev/null 2>&1; then
  r="$(jq -c '[.[] | {id, category: "tests", generic: false, cause: "The branch has no test."}]' <<<"$in")"
else
  case "${STUB_MODE:-check}" in
    exit) exit 1 ;;
    json) r='I would add a lint rule.' ;;
    kind) r='{"kind": "rewrite", "title": "Rewrite it.", "why": "x", "task": "y"}' ;;
    *) r="$(jq -nc --arg k "${STUB_MODE:-check}" '{kind: $k, title: "Fail the build on an untested branch.", why: "A check is cheapest.", task: "Add a coverage gate for changed branches."}')"
       r="$(printf '%s\n%s\n%s' '```json' "$r" '```')" ;;
  esac
fi
jq -n --arg r "$r" '{type: "result", is_error: false, result: $r, usage: {input_tokens: 900, output_tokens: 60}}'
STUB
chmod +x "$TMP/bin/claude"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH" CLAUDE_CODE_PLUGIN_DIRS="$TMP/should-be-unset"
MONTH="$(date -u +%Y-%m)"

bundle() {  # <n> [config json]
  B="$TMP/b$1"; rm -rf "$B"; mkdir -p "$B/.loopd/review-ledger" "$B/.loopd/.review-text" "$B/projects/fixes/tasks"
  printf '%s\n' "${2:-{\"reviewFixProject\": \"fixes\", \"models\": {\"deep\": \"opus\"}}}" > "$B/instance.config.json"
  printf -- '---\ntype: Project\ntitle: "Fixes"\nkind: build\ntarget_repo: acme/app\nstatus: active\ntimestamp: 2026-11-01T00:00:00Z\n---\n' \
    > "$B/projects/fixes/project.md"
  printf 'SECRET COMMENT TEXT\n' > "$B/.loopd/.review-text/deadbeef.txt"
  git -C "$B" init -q -b main && git -C "$B" config user.name t && git -C "$B" config user.email t@example.com \
    && git -C "$B" add -A && git -C "$B" commit -qm fixture
  : > "$TMP/calls"; : > "$TMP/inputs"
}
row() {  # <pr> <label> <cause> [repo] [generic]
  printf '{"pr":"https://github.com/%s/pull/%s","repo":"%s","login":"example-user-007","type":"human","role":"software-engineer","source":"inline","hash":"h%s%s","label":"%s","generic":%s,"cause":"%s"}\n' \
    "${4:-acme/app}" "$1" "${4:-acme/app}" "$1" "$2" "$2" "${5:-false}" "$3" >> "$B/.loopd/review-ledger/$MONTH.jsonl"
}
cluster() { row 1 "$1" "The branch has no test."; row 2 "$1" "The empty case is untested."; row 3 "$1" "The branch has no test."; }
run() { OUT="$(bash "$SCRIPT" --instance "$B" 2>&1)"; RC=$?; }
calls() { grep -c '^call' "$TMP/calls" | tr -d ' '; }
drafts() { find "$B/projects/fixes/tasks" -name 'task-*.md' | grep -c . | tr -d ' '; }
draft() { cat "$B"/projects/fixes/tasks/task-*.md 2>/dev/null; }
proposed() { cat "$B/.loopd/review-ledger/proposed.txt" 2>/dev/null; }
fm() { draft | awk -v k="$1" '/^---$/ { n++; next } n == 1 && index($0, k ":") == 1 { sub(/^[^:]*: */, ""); print }'; }

echo "== one org cluster: one deep-tier call, one draft, the fingerprint recorded =="
bundle 1; cluster tests
FP="$(bash "$REPO/plugin/scripts/review-causes.sh" --instance "$B" | awk -F'\t' '$1 == "org" { print $5 }')"
run
ok "exit 0, one call, one draft" "$RC|$(calls)|$(drafts)" "0|1|1"
ok "the call is the deep tier's model with no tools, MCP, settings, skills or plugin dirs" \
  "$(grep -o '\[--model\] \[opus\]\|\[--tools\] \[\]\|\[--strict-mcp-config\]\|\[--setting-sources\] \[\]\|\[--disable-slash-commands\]\|plugin-dirs=unset' "$TMP/calls" | sort | tr '\n' ' ')" \
  "[--disable-slash-commands] [--model] [opus] [--setting-sources] [] [--strict-mcp-config] [--tools] [] plugin-dirs=unset "
ok "the input: category, counts and the unique causes (D7)" "$(jq -c . "$TMP/inputs")" \
  '{"category":"tests","prs":3,"comments":3,"causes":["The branch has no test.","The empty case is untested."]}'
ok "…never comment text, a login or a PR URL" "$(grep -c 'SECRET\|example-user\|github.com' "$TMP/inputs" | tr -d ' ')" 0
ok "a draft, marked imported for D14, of kind check" "$(fm status)|$(fm imported)|$(fm original_request | grep -c 'Fix kind: check, a deterministic check')" "draft|review-causes|1"
ok "…naming the cluster it came from" "$(fm original_request | grep -c "the review cause tests on 3 merged PRs in acme/app, cluster $FP")" 1
ok "proposed.txt: <fingerprint> <ISO> <kind> <draft path>" "$(proposed | cut -f1,3,4)" "$FP	check	projects/fixes/tasks/task-001-fail-the-build-on-an-untested-branch.md"
ok "nothing committed: the draft and the ledger are left for tick-end.sh close (D16)" \
  "$(git -C "$B" rev-list --count HEAD)|$(git -C "$B" status --porcelain --untracked-files=all -- projects | cut -c1-2)" "1|??"
ok "no knowledge/, prompt or agent file written" "$(git -C "$B" status --porcelain --untracked-files=all | grep -v 'projects/fixes/tasks/\|\.loopd/' | grep -c . | tr -d ' ')" 0
run
ok "a proposed fingerprint is skipped: exit 0, no call, no second draft" "$RC|$(calls)|$(drafts)|$(grep -c 'no org cluster left' <<<"$OUT")" "0|1|1|1"

echo "== at most one cluster a run =="
bundle 2; cluster tests; cluster style
run
ok "two clusters: one call, one draft" "$RC|$(calls)|$(drafts)|$(proposed | grep -c .)" "0|1|1|1"
run
ok "…the next run proposes the other" "$RC|$(calls)|$(drafts)|$(proposed | cut -f1 | sort -u | grep -c .)" "0|2|2|2"

echo "== one draft per fix kind =="
for k in finding checklist prompt; do
  bundle "k$k"; cluster tests
  OUT="$(STUB_MODE=$k bash "$SCRIPT" --instance "$B" 2>&1)"; RC=$?
  case $k in finding) w="a KB Finding the cataloguer writes at its next run" ;; checklist) w="a plan-architect checklist item" ;; *) w="prompt text, the last resort" ;; esac
  ok "$k: one draft naming it, recorded as $k" "$RC|$(drafts)|$(fm original_request | grep -c "Fix kind: $k, $w")|$(proposed | cut -f3)" "0|1|1|$k"
  ok "…no knowledge/ written" "$([ -e "$B/knowledge" ] && echo written || echo none)" none
done

echo "== nothing to propose =="
bundle 3 '{"models": {"deep": "opus"}}'; cluster tests; run
ok "no reviewFixProject: prints it, no call, no draft, nothing recorded" "$RC|$(grep -c 'no reviewFixProject' <<<"$OUT")|$(calls)|$(drafts)|$(proposed | grep -c .)" "0|1|0|0|0"
bundle 4; row 1 tests "A cause."; row 2 tests "A cause."; run
ok "a category on 2 PRs: no cluster, no call" "$RC|$(calls)|$(drafts)" "0|0|0"
bundle 5; row 1 tests "A cause." acme/app true; row 2 tests "A cause." acme/app true; row 3 tests "A cause." acme/app true; run
ok "a loopd-generic cluster is not this script's: no call" "$RC|$(calls)|$(drafts)" "0|0|0"

echo "== a failed or unparseable call proposes nothing and is retried =="
for m in exit json kind; do
  bundle "f$m"; cluster tests
  OUT="$(STUB_MODE=$m bash "$SCRIPT" --instance "$B" 2>&1)"; RC=$?
  ok "$m: exit 1, no draft, no fingerprint" "$RC|$(calls)|$(drafts)|$(proposed | grep -c .)" "1|1|0|0"
done
ok "…named on stderr as retried" "$(grep -c 'nothing proposed, retried next run' <<<"$OUT")" 1
run
ok "the next run calls again and proposes" "$RC|$(calls)|$(drafts)|$(proposed | grep -c .)" "0|2|1|1"
bundle 6 '{"reviewFixProject": "fixes"}'; cluster tests; run
ok "no model for the deep tier: exit 1, no call" "$RC|$(calls)|$(drafts)" "1|0|0"
bundle 7 '{"reviewFixProject": "nope", "models": {"deep": "opus"}}'; cluster tests; run
ok "no such project: exit 1 before any call, nothing recorded" "$RC|$(calls)|$(proposed | grep -c .)" "1|0|0"
bundle 11; sed -i.bak 's/^status: active$/status: done/' "$B/projects/fixes/project.md"; rm -f "$B/projects/fixes/project.md.bak"; cluster tests; run
ok "a done project: exit 1 before any call" "$RC|$(calls)|$(drafts)" "1|0|0"

echo "== the lock =="
bundle 8; cluster tests
mkdir "$B/.loopd/.review-harvest.lock"; echo $$ > "$B/.loopd/.review-harvest.lock/pid"; run
ok "a lock held by another live process: exit 0, no call" "$RC|$(calls)" "0|0"
rm -rf "$B/.loopd/.review-harvest.lock"; run
ok "run alone it takes the lock and releases it" "$RC|$(calls)|$([ -e "$B/.loopd/.review-harvest.lock" ] && echo held || echo free)" "0|1|free"

echo "== after review-label.sh, inside review-harvest.sh, under its lock =="
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
ep=""; for a in "$@"; do case "$a" in api|GET|-*) ;; *) ep="$a" ;; esac; done
case "$ep" in
  */pulls\?*) [ "${ep##*page=}" = 1 ] && printf '[{"number":3,"html_url":"https://github.com/acme/app/pull/3","merged_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z","head":{"ref":"x"},"user":{"login":"example-user-008"}}]' || echo '[]' ;;
  */pulls/3/reviews*) printf '[{"user":{"login":"example-user-007","type":"User"},"body":"Add a test for this."}]' ;;
  *) echo '[]' ;;
esac
STUB
chmod +x "$TMP/bin/gh"
bundle 9; row 1 tests "The branch has no test."; row 2 tests "The branch has no test."
OUT="$(bash "$REPO/plugin/scripts/review-harvest.sh" --instance "$B" --repo acme/app 2>&1)"; RC=$?
ok "the harvest labels the third PR, then proposes its cluster: two calls, one draft" "$RC|$(calls)|$(drafts)" "0|2|1"
ok "…labeller first, proposer second" "$(sed -n 's/.*\[--model\] \[\([^]]*\)\].*/\1/p' "$TMP/calls" | tr '\n' ' ')" "claude-haiku-5-5 opus "
ok "…neither refused by the harvest's lock, which is released" \
  "$(grep -c 'is held' <<<"$OUT" | tr -d ' ')|$([ -e "$B/.loopd/.review-harvest.lock" ] && echo held || echo free)" "0|free"
bundle 10; row 1 tests "The branch has no test."; row 2 tests "The branch has no test."
OUT="$(STUB_MODE=exit bash "$REPO/plugin/scripts/review-harvest.sh" --instance "$B" --repo acme/app 2>&1)"; RC=$?
ok "a failed proposal leaves the harvest's exit 0 and names it on stderr" "$RC|$(drafts)|$(grep -c 'review-propose.sh exit 1' <<<"$OUT" | tr -d ' ')" "0|0|1"

echo "== usage and class =="
ok "no bundle: exit 2" "$(bash "$SCRIPT" --instance "$TMP/none" >/dev/null 2>&1; echo $?)" 2
ok "an unknown flag: exit 2" "$(bash "$SCRIPT" --bogus >/dev/null 2>&1; echo $?)" 2
ok "classed writing" "$(grep -c '^review-propose.sh writing ' "$REPO/plugin/data/script-classes.txt")" 1
ok "resolve-model.sh --tier: the tier's alias, or exit 1 and nothing" \
  "$(bash "$REPO/plugin/scripts/resolve-model.sh" --tier deep --instance "$TMP/b1")|$(bash "$REPO/plugin/scripts/resolve-model.sh" --tier apex --instance "$TMP/b1" 2>/dev/null; echo $?)" "opus|1"

echo
echo "review-propose.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
