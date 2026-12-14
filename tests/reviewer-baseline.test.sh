#!/usr/bin/env bash
#
# reviewer-baseline.test.sh — today's reviewer behaviour, pinned as a baseline for the
# coderabbit-optional-reviewers work to re-run: plugin/scripts/review-next.sh with
# coderabbitRounds 0 and on a repo resolving to qa (its answer word, the `@coderabbitai review`
# comments it posts and the CodeRabbit CLI runs it makes), and plugin/scripts/resolve-reviewer.sh
# and plugin/core on a 2-reviewer list (a row each since task-003) a trigger with no @ mention (exit 2), and a `slack:#<channel>` trigger (a row since task-004).
# No Python 3.15: the core rows SKIP by name locally and fail in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-next.sh"
RESOLVE="$REPO/plugin/scripts/resolve-reviewer.sh"
command -v jq >/dev/null 2>&1 || { echo "reviewer-baseline.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/reviewer-baseline.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-70s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
need() { # <what is missing> — a named skip locally, a failure in CI
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
  else printf '  SKIP  %s\n' "$1"; fi
}

REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
case "${1:-} ${2:-}" in
  "pr comment"|"pr review"|"issue comment") printf '%s\n' "$*" >> "$FIX/posts"; exit 0 ;;
esac
if [ "${1:-}" = api ] && [ "${2:-}" != graphql ]; then
  for a in "$@"; do case "$a" in -X|--method|-f|-F|--field|--raw-field|--input) printf '%s\n' "$*" >> "$FIX/posts"; exit 0 ;; esac; done
fi
filter=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "api graphql") case "$*" in *coderabbit.yaml*) src="$FIX/detect_json" ;;
                   *) printf '%s' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}' \
                        | "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '.data.repository.pullRequest.headRefOid //= $p[0].headRefOid'; exit 0 ;; esac ;;
  *) case "${2:-}" in
       repos/acme/widgets) echo '{"default_branch":"main"}' | "$REAL_JQ" -r "$filter"; exit 0 ;;
       */activity*) src="$FIX/activity_json" ;;
       */pulls/*/commits*) src="$FIX/commits_json" ;;
       */pulls/*/reviews*) src="$FIX/reviews_json" ;;
       */issues/*/comments*) src="$FIX/comments_json" ;;
       *) echo "stub: unhandled gh $*" >&2; exit 99 ;;
     esac ;;
esac
if [ -n "$filter" ]; then "$REAL_JQ" -r "$filter" "$src"; else cat "$src"; fi
STUB
for cli in coderabbit cr; do printf '#!/bin/sh\necho "%s $*" >> "$FIX/cli"\n' "$cli" > "$TMP/bin/$cli"; done
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"

"$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h, headRefName:"feat/x",
  headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main",
  isCrossRepository:false, author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"
printf '[]\n' > "$FIX/reviews_json"; printf '[]\n' > "$FIX/comments_json"
printf '[{"after":"%s","timestamp":"2020-06-01T00:00:00Z"}]\n' "$H" > "$FIX/activity_json"
detect() { # <yes|no> — does the repo carry CodeRabbit evidence (a .coderabbit.yaml)?
  "$REAL_JQ" -n --arg y "$1" '{data:{repository:{yaml:(if $y == "yes" then {__typename:"Blob"} else null end),
    yml:null, pullRequests:{nodes:[]}}}}' > "$FIX/detect_json"
}
count() { [ -f "$1" ] && grep -c -- "${2:-.}" "$1" || echo 0; }
B="$TMP/bundle"
tick() { # <evidence yes|no> <config json> — one review-next.sh run; sets ans, rc, posts, asks, cli
  rm -rf "$B" "$FIX/posts" "$FIX/cli"; mkdir -p "$B"; printf '%s\n' "$2" > "$B/instance.config.json"; detect "$1"
  ans="$(CLAUDE_PROJECT_DIR="$B" "$SCRIPT" 42 --repo acme/widgets 2>"$TMP/err")"; rc=$?
  posts="$(count "$FIX/posts")"; asks="$(count "$FIX/posts" '@coderabbitai review')"; cli="$(count "$FIX/cli")"
}

echo "== the counters see a post and a CLI run (so a 0 below is measured) =="
rm -f "$FIX/posts" "$FIX/cli"
gh pr comment 42 --repo acme/widgets --body '@coderabbitai review'; coderabbit review --plain; cr review
ok "one gh pr comment is counted as one @coderabbitai review post" "$(count "$FIX/posts" '@coderabbitai review')" 1
ok "one coderabbit and one cr run are counted as two CLI runs" "$(count "$FIX/cli")" 2

echo "== coderabbitRounds 0 on a CodeRabbit repo =="
tick yes '{"coderabbitRounds": 0}'
ok "qaRounds absent (1) -> dispatch-qa" "$ans rc=$rc" "dispatch-qa rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0
tick yes '{"coderabbitRounds": 0, "qaRounds": 0}'
ok "qaRounds 0 -> merge-path" "$ans rc=$rc" "merge-path rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0

echo "== a repo resolving to qa =="
rm -rf "$B"; mkdir -p "$B"; printf '{}\n' > "$B/instance.config.json"; detect no
ok "no CodeRabbit evidence resolves to qa" "$(bash "$RESOLVE" --instance "$B" acme/widgets | tr '\t' ' ')" "qa qa-reviewer -"
tick no '{}'
ok "no evidence, defaults -> dispatch-qa" "$ans rc=$rc" "dispatch-qa rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0
tick yes '{"reviewers": {"acme/widgets": "qa"}}'
ok "reviewers entry \"qa\" on a CodeRabbit repo -> dispatch-qa" "$ans rc=$rc" "dispatch-qa rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0
tick no '{"qaRounds": 0}'
ok "resolving to qa with qaRounds 0 -> hold" "$ans rc=$rc" "hold rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0

echo "== CodeRabbit under its rounds: no artifact holds; a stale review asks the tick to post =="
tick yes '{}'
ok "CodeRabbit repo, defaults, no artifact at all (exit 3) -> hold" "$ans rc=$rc" "hold rc=0"
ok "…posts 0 comments, 0 of them @coderabbitai review" "$posts/$asks" 0/0
ok "…runs the CodeRabbit CLI 0 times" "$cli" 0
X="1111111111111111111111111111111111111111"
printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
"$REAL_JQ" -n --arg x "$X" '[{user:{login:"coderabbitai[bot]"}, state:"COMMENTED", commit_id:$x,
  body:"**Actionable comments posted: 1**\n\nQuote it."}]' > "$FIX/reviews_json"
tick yes '{"coderabbitRounds": 2}'
ok "a CodeRabbit review below the head, round 1 of 2 -> request-review" "$ans rc=$rc" "request-review rc=0"
ok "…the script itself still posts 0 comments" "$posts/$asks" 0/0
ok "…and runs the CodeRabbit CLI 0 times" "$cli" 0
printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"; printf '[]\n' > "$FIX/reviews_json"

echo "== a reviewers entry naming two reviewers, and a trigger with no @ mention =="
TWO='{"reviewers": {"acme/widgets": [{"login": "example-user-007", "trigger": "@example-user-007 review"},
  {"login": "example-user-008[bot]", "trigger": "@example-user-008 review"}]}}'
ONE='{"reviewers": {"acme/widgets": {"login": "example-user-008[bot]", "trigger": "@example-user-008 review"}}}'
py="$("$REPO/plugin/scripts/loopd-python" --no-write 2>/dev/null)" || py=""
resolved() { # <config json> — resolve-reviewer.sh, its --configured form and the core, as "<out> rc=N" each
  rm -rf "$B"; mkdir -p "$B"; printf '%s\n' "$1" > "$B/instance.config.json"
  sh_out="$(bash "$RESOLVE" --instance "$B" acme/widgets 2>/dev/null | tr '\t' ' ') rc=$?"
  cf_out="$(bash "$RESOLVE" --instance "$B" --configured acme/widgets 2>/dev/null | tr '\t' ' ') rc=$?"
  core_out=""
  [ -z "$py" ] || core_out="$("$py" -I -X "pycache_prefix=$TMP/pyc" "$REPO/plugin/core" reviewer --instance "$B" \
    --configured acme/widgets 2>/dev/null </dev/null | tr '\t' ' ') rc=$?"
}
core() { # <name> <want>
  if [ -n "$py" ]; then ok "$1" "$core_out" "$2"; else need "$1 (no Python 3.15 or newer)"; fi
}
resolved "$ONE"
ok "one {login, trigger} object resolves (the 0 path is live)" "$sh_out" "configured example-user-008 @example-user-008 review rc=0"
core "…and the core agrees" "configured example-user-008 @example-user-008 review rc=0"
resolved "$TWO"
LISTED="configured example-user-007 @example-user-007 review
configured example-user-008 @example-user-008 review rc=0"
ok "a 2-reviewer list -> resolve-reviewer.sh prints a row per reviewer" "$sh_out" "$LISTED"
ok "…--configured the same" "$cf_out" "$LISTED"
core "…and the core agrees" "$LISTED"
tick yes "$TWO"
ok "…and review-next.sh, with neither asked at the head, answers request-review" "$ans rc=$rc" "request-review rc=0"
ok "…posting 0 comments" "$posts" 0
resolved '{"reviewers": {"acme/widgets": {"login": "example-user-007", "trigger": "slack:#reviews"}}}'
ok "trigger 'slack:#reviews' resolves since task-004 (posted by slack-trigger.sh)" "$sh_out" "configured example-user-007 slack:#reviews rc=0"
core "…and the core agrees" "configured example-user-007 slack:#reviews rc=0"
resolved '{"reviewers": {"acme/widgets": {"login": "example-user-007", "trigger": "please review"}}}'
ok "trigger 'please review' (no @ mention) -> resolve-reviewer.sh exit 2" "$sh_out" " rc=2"
core "…plugin/core reviewer --configured exit 2" " rc=2"

echo
echo "reviewer-baseline.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
