#!/usr/bin/env bash
#
# several-reviewers.test.sh — a repo's `reviewers` entry as a list of {login, trigger, waitMinutes}:
# resolve-reviewer.sh prints a row per reviewer, review-next.sh asks each once per head, times each
# by its own wait and its own `rounds`, replaces the expired or spent with one qa-reviewer round and
# answers merge-path only when every listed login cleared the head; coderabbitRounds 0 skips no
# configured non-CodeRabbit reviewer; a config-only login clears like a vendor; review-rounds.sh,
# required-checks.sh and review-request.sh read every listed login. gh is a PATH stub.
# No Python 3.15: every row SKIPs by name locally and fails in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "several-reviewers.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/several-reviewers.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-72s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
if ! "$S/loopd-python" --no-write >/dev/null 2>&1; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; exit 1; fi
  echo "  SKIP  every row: no Python 3.15 or newer, and only plugin/core reads a reviewers list"; exit 0
fi

REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
X="1111111111111111111111111111111111111111"
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
filter=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "api graphql") printf '%s' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}' \
                   | "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '.data.repository.pullRequest.headRefOid //= $p[0].headRefOid'; exit 0 ;;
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
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

B="$TMP/bundle"; mkdir -p "$B"; export CLAUDE_PROJECT_DIR="$B"
BOT='{"login": "example-bot[bot]", "trigger": "@example-bot review", "waitMinutes": 10}'
USR='{"login": "example-user-008", "trigger": "@example-user-008 review", "waitMinutes": 60}'
LIST="{\"reviewers\": {\"acme/widgets\": [$BOT, $USR]}}"
T0="2020-06-01T00:00:00Z"; E0="$("$REAL_JQ" -n --arg t "$T0" '$t | fromdateiso8601')"
printf 'Looks fine at this head.\n' > "$TMP/review.md"
fresh() { # [config] — a PR at H pushed at T0, no artifacts
  printf '%s\n' "${1:-$LIST}" > "$B/instance.config.json"; rm -rf "$B/.loopd"
  "$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h, headRefName:"fix/b",
    headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main",
    isCrossRepository:false, author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
  printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"; printf '[]\n' > "$FIX/reviews_json"; printf '[]\n' > "$FIX/comments_json"
  "$REAL_JQ" -n --arg h "$H" --arg t "$T0" '[{activity_type:"push", after:$h, timestamp:$t}]' > "$FIX/activity_json"
}
asked() { # <trigger> <created_at> — the tick's trigger comment
  "$REAL_JQ" --arg b "$1" --arg t "$2" '. + [{user:{login:"dev"}, body:$b, created_at:$t}]' \
    "$FIX/comments_json" > "$FIX/c" && mv "$FIX/c" "$FIX/comments_json"
}
reviewed() { # <login> <commit> — a review object
  "$REAL_JQ" --arg l "$1" --arg c "$2" --rawfile b "$TMP/review.md" '. + [{user:{login:$l}, state:"COMMENTED", commit_id:$c, body:$b}]' \
    "$FIX/reviews_json" > "$FIX/r" && mv "$FIX/r" "$FIX/reviews_json"
}
qa_pass() { # a recorded qa-reviewer pass at H
  local n v
  n="$("$S/qa-dispatch.sh" mint --repo acme/widgets --pr 42 --head "$H" --instance "$B")"
  v="$(printf 'Verified.\n\n— dev-qa\n\n<!-- okf-verdict v1\nverdict: pass\nhead_sha: %s\nreviewer: qa-reviewer\nlenses: correctness=done security=done repro=done\nunverified_criteria: none\ncaveats: none\ndispatch: %s\n-->\n' "$H" "$n")"
  "$REAL_JQ" --arg b "$v" '. + [{user:{login:"dev"}, body:$b, created_at:"2099-01-01T00:00:00Z"}]' \
    "$FIX/comments_json" > "$FIX/c" && mv "$FIX/c" "$FIX/comments_json"
}
at() { REVIEW_NEXT_NOW="$((E0 + $1 * 60))" "$S/review-next.sh" 42 --repo acme/widgets "${@:2}" 2>"$TMP/err"; }
said() { grep -c -- "$1" "$TMP/err"; }
triggers() { sed -n 's/^review-next: trigger: //p' "$TMP/err" | tr '\n' '|'; }

echo "== resolve-reviewer.sh: a row per listed reviewer; one object and \"qa\" as today =="
fresh
ok "a list prints one row per reviewer, its waitMinutes fourth" \
  "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets | tr '\t\n' ' |')" \
  "configured example-bot @example-bot review 10|configured example-user-008 @example-user-008 review 60|"
fresh '{"reviewers": {"acme/widgets": {"login": "example-user-008", "trigger": "@example-user-008 review"}}}'
ok "a single object keeps today's row" "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets | tr '\t' ' ')" \
  "configured example-user-008 @example-user-008 review"
fresh '{"reviewers": {"acme/widgets": "qa"}}'
ok "\"qa\" keeps today's row" "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets | tr '\t' ' ')" "qa qa-reviewer -"

echo "== review-next.sh: every listed reviewer at the head =="
fresh
ok "no trigger at the head -> request-review" "$(at 1)" request-review
ok "…naming both triggers" "$(triggers)" "@example-bot review|@example-user-008 review|"
asked "@example-bot review" 2020-06-01T00:01:00Z
ok "one trigger posted -> request-review for the other only" "$(at 2)$(triggers)" "request-review@example-user-008 review|"
asked "@example-user-008 review" 2020-06-01T00:02:00Z
ok "both posted, inside both waits -> hold, no trigger again" "$(at 5)$(triggers)" hold
reviewed example-bot[bot] "$H"
ok "one cleared at the head, the other asked -> hold" "$(at 5)" hold
reviewed example-user-008 "$H"
ok "both cleared at the head -> merge-path" "$(at 5)" merge-path
fresh; reviewed example-bot[bot] "$X"; reviewed example-user-008 "$H"
ok "one review below the head, its one round spent -> dispatch-qa" "$(at 1)$(said 'example-bot not reviewed')" dispatch-qa1
fresh "$(printf '%s\n' "$LIST" | "$REAL_JQ" '.reviewers["acme/widgets"][0] += {rounds: 2}')"
reviewed example-bot[bot] "$X"; reviewed example-user-008 "$H"
ok "…with rounds 2 on it -> request-review for it" "$(at 1)$(triggers)" "request-review@example-bot review|"
fresh "$(printf '%s\n' "$LIST" | "$REAL_JQ" '.reviewers["acme/widgets"][0] += {rounds: 2}')"
reviewed example-bot[bot] "$X"; reviewed example-user-008 "$X"
ok "each counts its own rounds: bot 1 of 2 asked, user 1 of 1 spent" "$(at 1)$(triggers)$(said 'example-user-008 not reviewed')" \
  "request-review@example-bot review|0"
asked "@example-bot review" 2020-06-01T00:01:00Z
ok "…bot asked -> dispatch-qa for the spent user alone" "$(at 2)$(said 'example-user-008 not reviewed')$(said 'example-bot example-user-008')" dispatch-qa10
fresh "$(printf '%s\n' "$LIST" | "$REAL_JQ" '. + {coderabbitRounds: 0}')"
ok "coderabbitRounds 0 still asks every listed reviewer" "$(at 1)$(triggers)" \
  "request-review@example-bot review|@example-user-008 review|"

echo "== coderabbitRounds 0 skips no configured non-CodeRabbit reviewer, a single one included =="
ONE='{"coderabbitRounds": 0, "qaRounds": 0, "reviewers": {"acme/widgets": {"login": "example-user-008", "trigger": "@example-user-008 review"}}}'
fresh "$ONE"
ok "a single reviewer, no review at the head -> request-review, never zero-zero" "$(at 1)" request-review
ok "…--clear holds, no zero-zero waiver" "$(at 1 --clear; echo "rc=$?")" "rc=1"
ok "…its round cap is 1, not coderabbitRounds 0" \
  "$("$S/review-rounds.sh" 42 --for coderabbit --repo acme/widgets --instance "$B" >/dev/null 2>"$TMP/err"; echo $?)$(said 'the rounds of example-user-008 is 1')" 01
fresh "$(printf '%s\n' "$ONE" | "$REAL_JQ" -c '.reviewers["acme/widgets"] += {rounds: 2}')"
reviewed example-user-008 "$X"
ok "rounds 2, one round below the head -> request-review" "$(at 1)" request-review
fresh "$(printf '%s\n' "$ONE" | "$REAL_JQ" -c '.reviewers["acme/widgets"] = {login: "coderabbitai[bot]", trigger: "@coderabbitai review"} | .qaRounds = 1')"
ok "a configured CodeRabbit login at coderabbitRounds 0 -> dispatch-qa, as before" "$(at 1)" dispatch-qa

echo "== each reviewer's own wait; the expired replaced by one qa-reviewer round =="
fresh; asked "@example-bot review" 2020-06-01T00:00:30Z; asked "@example-user-008 review" 2020-06-01T00:00:30Z
ok "waits 10 and 60, minute 30 -> dispatch-qa" "$(at 30)" dispatch-qa
ok "…for the 10-minute reviewer only" "$(said 'example-bot not reviewed')/$(said 'example-user-008 not reviewed')" "1/0"
ok "minute 5 -> hold, neither expired" "$(at 5)" hold
fresh "$(printf '%s\n' "$LIST" | "$REAL_JQ" '.reviewers["acme/widgets"][0] |= del(.waitMinutes) | . + {reviewerWaitMinutes: 20}')"
asked "@example-bot review" 2020-06-01T00:00:30Z; asked "@example-user-008 review" 2020-06-01T00:00:30Z
ok "no waitMinutes falls back to reviewerWaitMinutes (20): hold at 15, QA at 30" "$(at 15) $(at 30)" "hold dispatch-qa"
fresh; asked "@example-bot review" 2020-06-01T00:00:30Z; asked "@example-user-008 review" 2020-06-01T00:00:30Z; qa_pass
ok "QA passed at the head, the other still inside its wait -> hold" "$(at 30)" hold
reviewed example-user-008 "$H"
ok "…and once it clears -> merge-path" "$(at 30)" merge-path
clr() { at 30 --clear; echo "rc=$?"; }
ok "…--clear clears the head as qa-head" "$(clr | tr '\n' ' ')" "qa-head rc=0 "
fresh; asked "@example-bot review" 2020-06-01T00:00:30Z; asked "@example-user-008 review" 2020-06-01T00:00:30Z
ok "both expired at minute 61 -> one dispatch-qa" "$(at 61)" dispatch-qa
ok "…naming both in its one round" "$(said 'example-bot example-user-008 not reviewed')" 1
fresh "$(printf '%s\n' "$LIST" | "$REAL_JQ" '. + {qaRounds: 0}')"
asked "@example-bot review" 2020-06-01T00:00:30Z; reviewed example-user-008 "$H"
ok "qaRounds 0, one expired, the other cleared -> hold for the owner" "$(at 30)" hold

echo "== a login declared only in config clears like a vendor =="
fresh
ok "example-bot is not a REVIEWERS row" "$(grep -c '^example-bot' "$S/review-clearance.sh")" 0
ok "--match-reviewer knows it from the list" "$("$S/review-clearance.sh" --match-reviewer 'example-bot[bot]' --repo acme/widgets >/dev/null 2>&1; echo $?)" 0
printf '{}\n' > "$B/instance.config.json"
ok "…and not without it" "$("$S/review-clearance.sh" --match-reviewer 'example-bot[bot]' --repo acme/widgets >/dev/null 2>&1; echo $?)" 1
fresh; reviewed example-bot[bot] "$H"
ok "its review object at the head -> exit 0" "$("$S/review-clearance.sh" 42 --repo acme/widgets --head "$H" --reviewer 'example-bot[bot]' >/dev/null 2>&1; echo $?)" 0
fresh; reviewed example-bot[bot] "$X"
ok "…below the head -> no clearance" "$("$S/review-clearance.sh" 42 --repo acme/widgets --head "$H" --reviewer 'example-bot[bot]' >/dev/null 2>&1; echo $?)" 4

echo "== the other readers take every listed login =="
fresh; printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
reviewed example-bot[bot] "$X"; reviewed example-user-008 "$H"
ok "review-rounds.sh counts a round at each commit either cleared" \
  "$("$S/review-rounds.sh" 42 --for coderabbit --repo acme/widgets --instance "$B" 2>/dev/null)" 2
ok "…--reviewer counts that login's rounds alone" \
  "$("$S/review-rounds.sh" 42 --for coderabbit --reviewer 'example-bot[bot]' --repo acme/widgets --instance "$B" 2>/dev/null)" 1
ok "…and refuses a login the entry does not list" \
  "$("$S/review-rounds.sh" 42 --for coderabbit --reviewer example-user-007 --repo acme/widgets --instance "$B" >/dev/null 2>&1; echo $?)" 2
HOOK="$REPO/plugin/hooks/review-request.sh"
fresh; asked "@example-user-008 review" 2020-06-01T00:01:00Z
"$REAL_JQ" '{comments: [.[] | {author: {login: .user.login}, body}]}' "$FIX/comments_json" > "$FIX/pr_json"
hook() { "$REAL_JQ" -n --arg c "gh pr comment 42 --repo acme/widgets --body '$1'" --arg d "$B" '{tool_input: {command: $c}, cwd: $d}' \
  | bash "$HOOK" | "$REAL_JQ" -r '.systemMessage // empty' | grep -c 'already carries'; }
ok "review-request.sh reports a second trigger of a listed reviewer" "$(hook '@example-user-008 review')" 1
ok "…and not the first of another" "$(hook '@example-bot review')" 0

echo
echo "several-reviewers.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
