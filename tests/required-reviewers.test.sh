#!/usr/bin/env bash
#
# required-reviewers.test.sh — the tracked `requiredReviewers` key end to end: who it applies to
# (resolve-reviewer.sh), what the tick does on a PR (review-next.sh), the merge gate
# (required-checks.sh), the counted ⏸ row past the wait (build-awaiting.sh), round counting, and
# what /loopd:welcome check reports. gh is a PATH stub over files under $FIX.
# No Python 3.15: every row SKIPs by name locally and fails in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "required-reviewers.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/required-reviewers.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-72s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
if ! "$S/loopd-python" --no-write >/dev/null 2>&1; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; exit 1; fi
  echo "  SKIP  every row: no Python 3.15 or newer, and only plugin/core reads requiredReviewers"; exit 0
fi

REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
X="1111111111111111111111111111111111111111"
U=example-user-007
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
printf '%s\n' "$*" >> "$FIX/calls"
filter=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "pr checks") echo '[{"name":"CI","bucket":"pass","state":"SUCCESS"}]' | "$REAL_JQ" -r "${filter:-.}"; exit 0 ;;
  "pr diff") echo a.sh; exit 0 ;;
  "api graphql") case "$*" in *READY_FOR_REVIEW_EVENT*) "$REAL_JQ" -r "$filter" "$FIX/ready_json"; exit $? ;; esac
                 "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '{data: {repository: {pullRequest: {headRefOid: $p[0].headRefOid,
                   reviewThreads: {pageInfo: {hasNextPage: false}, nodes: .}}}}}' "$FIX/threads_json"; exit 0 ;;
  *) case "${2:-}" in
       repos/acme/widgets) echo '{"default_branch":"main"}' | "$REAL_JQ" -r "$filter"; exit 0 ;;
       */collaborators/*/permission) f="$FIX/perm.$(printf '%s' "$2" | cut -d/ -f5)"
         [ -f "$f" ] || { echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
         grep -q '^HTTP' "$f" && { echo "gh: Forbidden (HTTP 403)" >&2; exit 1; }
         src="$f" ;;
       */compare/*) src="$FIX/compare_json" ;;
       */pulls/*/files*) src="$FIX/files_json" ;;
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
KEY="{\"requiredReviewers\": [\"$U\"]}"
T0="2020-06-01T00:00:00Z"; E0="$("$REAL_JQ" -n --arg t "$T0" '$t | fromdateiso8601')"
TP="projects/p/tasks/task-001.md"
body() { printf '## Description\n\nOne small fix.\n\nVerified: https://github.com/acme/widgets/actions/runs/1\n\n### Criteria (1 ✓ / 0 ✗)\n\n| Criterion | ✓ | Verified by |\n|---|---|---|\n| it works | ✓ | `foo.test.sh` 40/0 |\n\n### Decided without asking\n\nnone — nothing open\n'; }
fresh() { # [config] [author] — a PR at H opened at T0, X its first commit, nothing on it
  printf '%s\n' "${1:-$KEY}" > "$B/instance.config.json"; rm -rf "$B/.loopd"; : > "$FIX/calls"
  "$REAL_JQ" -n --arg h "$H" --arg a "${2:-dev}" --arg t "$T0" --arg b "$(body)" '{url:"https://github.com/acme/widgets/pull/42", number:42,
    headRefOid:$h, headRefName:"fix/b", headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main", state:"OPEN",
    isCrossRepository:false, author:{login:$a}, createdAt:$t, body:$b, files:[{path:"a.sh"}], mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
  printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
  for f in reviews comments threads; do printf '[]\n' > "$FIX/${f}_json"; done
  printf '[{"filename":"a.sh"}]\n' > "$FIX/files_json"; compare ahead 10
  opened
}
opened() { # [ready minutes after T0] — the PR's timeline, created at T0
  "$REAL_JQ" -n --arg c "$T0" --argjson m "${1:-null}" --argjson e "$E0" '{data:{repository:{pullRequest:{createdAt:$c,
    ready:{nodes:(if $m == null then [] else [{createdAt:($e + $m * 60 | todate)}] end)}}}}}' > "$FIX/ready_json"
}
compare() { # <status> <changed lines>
  "$REAL_JQ" -n --arg s "$1" --argjson n "$2" '{status:$s, commits:[], files:[{filename:"a.sh", status:"modified", additions:$n, deletions:0, patch:(if $n > 0 then "@@ +x" else "@@" end)}]}' > "$FIX/compare_json"
}
add() { "$REAL_JQ" "${@:2}" "$FIX/$1" > "$FIX/t" && mv "$FIX/t" "$FIX/$1"; }
reviewed() { # <login> <commit> [state] [body] [submitted_at]
  add reviews_json --arg l "$1" --arg c "$2" --arg s "${3:-COMMENTED}" --arg b "${4-Looks fine here.}" --arg t "${5:-2020-06-01T00:10:00Z}" \
    '. + [{user:{login:$l}, state:$s, commit_id:$c, submitted_at:$t, body:$b}]'
}
thread() { # <login> <resolved>
  add threads_json --arg l "$1" --argjson r "$2" '. + [{isResolved:$r, path:"a.sh", line:1, comments:{nodes:[{author:{login:$l}, url:"https://x", body:"fix this"}]}}]'
}
verdict() { printf 'Read.\n\n<!-- okf-verdict v1\nverdict: %s\nhead_sha: %s\nreviewer: app\nlenses: correctness=done\nunverified_criteria: none\ncaveats: none\n-->\n' "$1" "$H"; }
at() { REVIEW_NEXT_NOW="$((E0 + $1 * 60))" "$S/review-next.sh" 42 --repo acme/widgets --head "$H" "${@:2}" 2>"$TMP/err"; }
said() { grep -cF -- "$1" "$TMP/err"; }
WAIT="waiting on review from $U"
gate() { "$S/required-checks.sh" 42 --repo acme/widgets --head "$H" >/dev/null 2>"$TMP/err"; echo $?; }
res() { bash "$S/resolve-reviewer.sh" --instance "$B" "$@" 2>/dev/null | tr '\t\n' ' |'; echo "${PIPESTATUS[0]}"; }

echo "== who the key applies to =="
fresh "{\"requiredReviewers\": [\"$U\", \"Example-Bot[BOT]\"]}"
ok "one required row per login, [bot] stripped, lower case" "$(res acme/widgets)" "required $U -|required example-bot -|0"
ok "--required prints one login per line"           "$(res --required acme/widgets)" "$U|example-bot|0"
ok "--configured still answers none"                "$(res --configured acme/widgets)" 1
fresh "{\"requiredReviewers\": [\"$U\"], \"reviewers\": {\"acme/other\": {\"login\": \"example-user-008\", \"trigger\": \"@example-user-008 review\"}}}"
ok "a repo's reviewers entry wins there"            "$(res acme/other)$(res --required acme/other)" "configured example-user-008 @example-user-008 review|01"
ok "…and the bundle key answers the repo beside it" "$(res acme/widgets)" "required $U -|0"
for f in true false; do
  fresh "{\"requiredReviewers\": [\"$U\"], \"reviewers\": {\"acme/widgets\": {\"coderabbit\": $f}}}"
  ok "a flag-only entry (coderabbit $f) does not shadow the key" "$(res acme/widgets)" "required $U -|0"
done
fresh "{\"requiredReviewers\": [\"$U\"], \"coderabbitUntil\": \"2020-01-01\"}"
ok "the key outranks coderabbitUntil"               "$(res acme/widgets)" "required $U -|0"
fresh '{"requiredReviewers": [], "coderabbitUntil": "2020-01-01"}'
ok "[] is absent"                                   "$(res acme/widgets)$(res --required acme/widgets)" "qa qa-reviewer -|01"
fresh '{"coderabbitUntil": "2020-01-01"}'; printf '%s\n' "$KEY" > "$B/instance.config.local.json"
ok "instance.config.local.json cannot set it"       "$(res acme/widgets)" "qa qa-reviewer -|0"; rm "$B/instance.config.local.json"
for v in '"x"' '["a", "A[bot]"]' '["a b"]' '[1]'; do
  fresh "{\"requiredReviewers\": $v}"; ok "malformed $v is exit 2" "$(res acme/widgets)$(res --required acme/widgets)" 22
done
fresh; ok "no Python is exit 2, unknown"            "$(LOOPD_PYTHON="$TMP/none" res --required acme/widgets)" 2

echo "== a missing required review holds, whatever else is there =="
fresh
ok "minute 1: hold, naming the login"               "$(at 1)$(said "$WAIT")" hold1
ok "a week later: still hold, never dispatch-qa"    "$(at 10000)$(said "$WAIT")" hold1
ok "the gate exits 1, naming it"                    "$(gate)$(said "$WAIT")" 11
mkdir -p "$B/projects"
ok "…from a subdirectory of the bundle too"         "$(cd "$B/projects" && unset CLAUDE_PROJECT_DIR && gate)$(said "$WAIT")" 11
reviewed "coderabbitai[bot]" "$H"
ok "CodeRabbit reviewed the head: still hold"       "$(at 10000)$(said "$WAIT")" hold1
ok "…and the gate still exits 1"                    "$(gate)$(said "$WAIT")" 11
fresh '{"coderabbitRounds": 0, "qaRounds": 0, "requiredReviewers": ["'$U'"]}'
ok "both round caps 0 open no unreviewed merge"     "$(at 1)$(said "$WAIT")" hold1
fresh; reviewed "$U" "$H" COMMENTED ""
ok "an empty COMMENTED object is no review"         "$(at 1)$(said "$WAIT")" hold1
fresh "$KEY" "$U"
ok "the PR's author is its own named hold"          "$(at 1)$(said "required reviewer $U is the PR's author")" hold1
ok "…and gate exit 1, never an unknown"             "$(gate)" 1
fresh "{\"requiredReviewers\": [\"$U\", \"example-user-008\"]}"; reviewed "$U" "$H"
ok "two logins, one reviewed: waits on the other"   "$(at 1)$(said "waiting on review from example-user-008")" hold1

fresh
ok "a task's own QA step can still mint a dispatch"  "$("$S/qa-dispatch.sh" mint --repo acme/widgets --pr 42 --head "$H" --instance "$B" | grep -cE '^[0-9a-f]{32}$')" 1

echo "== reviewed: cleared with every other reviewer absent or refusing =="
fresh; reviewed "Example-User-007[bot]" "$H" APPROVED ""
ok "an App login matches, case and [bot] ignored: merge-path" "$(at 1)" merge-path
ok "…--clear says nothing is waived"                "$(at 1 --clear)" required-head
ok "…the gate exits 0"                              "$(gate)" 0
ok "…and the merge permit's receipt needs no checker" "$("$S/clearance-receipt.sh" verify --repo acme/widgets --pr 42 --head "$H" >/dev/null 2>&1; echo $?)" 0
add comments_json --rawfile b "$REPO/tests/fixtures/reviewer/rate-limit-refusal.pr30.md" '. + [{user:{login:"coderabbitai[bot]"}, body:$b, created_at:"2020-06-01T00:11:00Z"}]'
ok "a CodeRabbit rate limit changes nothing"        "$(at 1)$(gate)" merge-path0
ok "no review was requested"                        "$(grep -c 'pr comment' "$FIX/calls")$(said 'trigger:')" 00

echo "== a blocking required review is an implementer round =="
fresh; reviewed "$U" "$H" CHANGES_REQUESTED
ok "changes requested at the head"                  "$(at 1)$(said 'requested changes at the head')$(gate)" implementer-round11
reviewed "$U" "$H" COMMENTED "More notes." 2020-06-01T00:20:00Z
ok "…a later comment review does not lift it"       "$(at 1)" implementer-round
reviewed "$U" "$H" APPROVED "Good." 2020-06-01T00:30:00Z
ok "…a later approval does"                         "$(at 1)" merge-path
fresh; reviewed "$U" "$H"; thread "$U" false
ok "its own thread open"                            "$(at 1)$(gate)" implementer-round1
fresh; reviewed "$U" "$H" COMMENTED "$(verdict changes-requested)"
ok "its okf-verdict at the head is a fail"          "$(at 1)$(said 'is not a pass')$(gate)" implementer-round11
reviewed "$U" "$H" COMMENTED "$(verdict pass)" 2020-06-01T00:20:00Z
ok "…its last one a pass"                           "$(at 1)" merge-path
fresh; reviewed "$U" "$H"; thread example-user-008 false
ok "an optional reviewer's open thread joins the round" "$(at 1)$(gate)" implementer-round1

echo "== past the review: no fresh one, through the last-round --clear holds =="
past() { fresh "${1:-$KEY}"; reviewed "$U" "$X" CHANGES_REQUESTED; thread "$U" true; }
past
ok "changes requested below the head, threads resolved: merge-path" "$(at 1)" merge-path
ok "…--clear clears it as last-round"               "$(at 1 --clear)$(gate)" last-round0
compare diverged 10
ok "a rebase holds"                                 "$(at 1 --clear; echo $?)$(said 'a rebase or force-push')$(gate)" 111
past; compare ahead 0
ok "no changed line holds"                          "$(at 1 --clear; echo $?)$(said 'no countable lines')$(gate)" 111
past; compare ahead 301
ok "more than reviewFixMaxLines holds"              "$(at 1 --clear; echo $?)$(said 'over reviewFixMaxLines (300)')$(gate)" 111
past; thread "$U" false
ok "an open thread of its own is still a round"     "$(at 1)$(gate)" implementer-round1

echo "== --merge-row: nothing before the wait, one counted held row after =="
fresh; reviewed "coderabbitai[bot]" "$H"
ok "minute 59: prints nothing, exit 1"              "$(at 59 --merge-row "$TP"; echo $?)$(said "$WAIT")" 11
args="$(at 60 --merge-row "$TP"; echo $?)"
ok "minute 60: --held review-missing and the note"  "$(tr '\n' '|' <<<"$args")" \
  "--held|$TP=review-missing [widgets#42](https://github.com/acme/widgets/pull/42)|--note|$TP=$WAIT|1|"
opened 120
ok "drafted two waits ago, readied now: hold, no row" "$(at 120)/$(at 120 --merge-row "$TP"; echo $?)$(said "$WAIT")" hold/11
ok "…its own wait past the ready time: the held row" "$(at 180 --merge-row "$TP" | grep -c '=review-missing ')" 1
echo '{"data":{"repository":{"pullRequest":{"createdAt":"2020-06-01T00:00:00Z"}}}}' > "$FIX/ready_json"
ok "an unreadable timeline is exit 2, never a row"   "$(at 180 --merge-row "$TP"; echo $?)" 2
mkdir -p "$B/projects/p/tasks" "$B/.loopd"; : > "$B/.loopd/AWAITING.md"
printf -- '---\ntype: Project\ntitle: "P"\nstatus: active\nautonomy: gated\n---\n' > "$B/projects/p/project.md"
printf -- '---\ntype: Task\ntitle: "T"\nkind: build\nstatus: in-review\npr: ["https://github.com/acme/widgets/pull/42"]\n---\n' > "$B/$TP"
A=(); while IFS= read -r l; do A+=("$l"); done <<<"$(sed '$d' <<<"$args")"
( cd "$B" && bash "$S/build-awaiting.sh" --instance "$B" "${A[@]}" ) > "$TMP/built" 2>&1
ok "rendered as exactly one counted row"            "$(grep -c 'awaiting: 1 item' "$TMP/built")$(grep -c '^\* ' "$B/.loopd/AWAITING.md")" 11
ok "…held, no merge row, its note naming the login" "$(grep -c '\*\*held\*\*' "$B/.loopd/AWAITING.md")$(grep -c '\*\*merge\*\*' "$B/.loopd/AWAITING.md")$(grep -c "$WAIT" "$B/.loopd/AWAITING.md")" 101
block="$(bash "$S/needs-you-block.sh" --instance "$B" 2>/dev/null | grep '^- ')"
ok "…shown with class out-of-band and the PR's URL"  "$(grep -c 'class out-of-band' "$B/.loopd/AWAITING.md")$(grep -c 'https://github.com/acme/widgets/pull/42' <<<"$block")" 11
ok "…Recommend: wait, and no reply token"           "$(grep -c 'Recommend: wait' <<<"$block")$(grep -c '`' <<<"$block")" 10

echo "== round counting =="
fresh; reviewed "$U" "$X"; reviewed "$U" "$H"; reviewed "coderabbitai[bot]" "$H"
ok "review-rounds.sh counts the required login alone" "$("$S/review-rounds.sh" 42 --for coderabbit --repo acme/widgets --instance "$B" 2>/dev/null)" 2

echo "== /loopd:welcome check =="
welcome() { bash "$S/welcome.sh" check --instance "$B" --style plain "$@" 2>/dev/null > "$TMP/w"; }
w() { grep -cE -- "$1" "$TMP/w"; }
fresh '{"requiredReviewers": "x"}'; cp "$B/instance.config.json" "$TMP/before"; welcome
ok "a malformed value: one warning, the file unchanged" "$(w '^⚠ requiredReviewers is unresolved')$(cmp -s "$TMP/before" "$B/instance.config.json"; echo $?)" 10
fresh "{\"defaultRepo\": \"acme/widgets\", \"requiredReviewers\": [\"$U\", \"example-bot[bot]\", \"example-user-008\"], \"reviewers\": {\"acme/other\": \"qa\"}}"
welcome
ok "no --fetch: one note and no network call"       "$(w 'check --fetch reads whether')$(grep -c collaborators "$FIX/calls")" 10
ok "…a repo entry that shadows the key is noted"    "$(w 'acme/other: its reviewers entry overrides requiredReviewers')" 1
printf '{"permission":"read"}\n' > "$FIX/perm.example-user-008"; welcome --fetch
ok "404 warns, read access does not"                "$(w "^⚠ required reviewer $U has no read access to acme/widgets")$(w '^⚠ required reviewer example-user-008')" 10
ok "a [bot] login is UNKNOWN"                       "$(w 'example-bot\[bot\] on acme/widgets: access UNKNOWN')" 1
printf '{"permission":"none"}\n' > "$FIX/perm.$U"; printf 'HTTP 403\n' > "$FIX/perm.example-user-008"; welcome --fetch
ok "permission none warns; a failed read is UNKNOWN" "$(w "^⚠ required reviewer $U has no read access")$(w 'example-user-008 on acme/widgets: access UNKNOWN')" 11

echo
echo "required-reviewers.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
