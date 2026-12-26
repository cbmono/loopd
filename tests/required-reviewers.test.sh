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
  "api --paginate") exit 0 ;; # neither a rule nor classic protection requires another check
  "api graphql") case "$*" in *READY_FOR_REVIEW_EVENT*) "$REAL_JQ" -r "$filter" "$FIX/ready_json"; exit $? ;; esac
                 "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '{data: {repository: {pullRequest: {headRefOid: $p[0].headRefOid,
                   reviewThreads: {pageInfo: {hasNextPage: false}, nodes: .}}}}}' "$FIX/threads_json"; exit 0 ;;
  *) case "${2:-}" in
       repos/acme/widgets) echo '{"default_branch":"main"}' | "$REAL_JQ" -r "$filter"; exit 0 ;;
       */collaborators/*/permission) f="$FIX/perm.$(printf '%s' "$2" | cut -d/ -f3,5 | tr / .)"
         [ -f "$f" ] || { echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
         grep -q '^HTTP' "$f" && { echo "gh: Forbidden (HTTP 403)" >&2; exit 1; }
         src="$f" ;;
       */compare/*) src="$FIX/compare_json" ;;
       */activity*) src="$FIX/activity_json" ;;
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
  printf '[{"after":"%s","timestamp":"%s"}]\n' "$H" "$T0" > "$FIX/activity_json"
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
    '. + [{id:(length + 900), user:{login:$l}, state:$s, commit_id:$c, submitted_at:$t, body:$b}]'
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
fresh '{"requiredReviewers": "x"}'; ok "a malformed value is exit 2" "$(res acme/widgets)$(res --required acme/widgets)" 22
fresh; ok "no Python is exit 2, unknown"            "$(LOOPD_PYTHON="$TMP/none" res --required acme/widgets)" 2
for c in '{"coderabbitUntil": "2020-01-01"}' '{"requiredReviewers": [], "reviewers": {"acme/widgets": [{"login": "a", "trigger": "@a r"}, {"login": "b", "trigger": "slack:#x"}]}}'; do
  fresh "$c"; ok "…but exit 1 where the key is absent: ${c:2:17}" "$(LOOPD_PYTHON="$TMP/none" res --required acme/widgets)" 1
done

echo "== a missing required review holds, whatever else is there =="
fresh '{"coderabbitRounds": 0, "qaRounds": 0, "requiredReviewers": ["'$U'", "example-user-008"]}'
reviewed "$U" "$H"; reviewed example-user-008 "$H" COMMENTED ""; reviewed "coderabbitai[bot]" "$H"
W2="waiting on review from example-user-008"
ok "a week on, caps 0, CodeRabbit in, an empty COMMENTED: hold" "$(at 10000)$(said "$W2")" hold1
mkdir -p "$B/projects"
ok "…the gate exits 1, from a subdirectory too"     "$(cd "$B/projects" && unset CLAUDE_PROJECT_DIR && gate)$(said "$W2")" 11
fresh "$KEY" "$U"
ok "the PR's author is its own named hold"          "$(at 1)$(said "required reviewer $U is the PR's author")" hold1
fresh '{"requiredReviewers": ["example-bot[bot]"]}' app/Example-Bot; reviewed "example-bot[bot]" "$H"
ok "…an App author, app/<name> to gh: the gate, and review-clearance.sh" \
  "$(gate)$(said "required reviewer example-bot is the PR's author")$("$S/review-clearance.sh" 42 --repo acme/widgets --head "$H" >/dev/null 2>&1; echo $?)" 113
fresh; W="$TMP/wt"; mkdir -p "$W/src" "$TMP/clone/.git/worktrees/wt"; printf 'gitdir: %s\n' "$TMP/clone/.git/worktrees/wt" > "$W/.git"
echo ../.. > "$TMP/clone/.git/worktrees/wt/commondir"; echo "$B" > "$TMP/clone/.git/loopd-bundle"; reviewed "coderabbitai[bot]" "$H"
for d in "$W" "$W/src"; do
  ok "a linked worktree finds its bundle from ${d#"$TMP/"}" "$(cd "$d" && unset CLAUDE_PROJECT_DIR && gate)$(said "$WAIT")" 11
done
ok "a task's own QA step can still mint a dispatch"  "$("$S/qa-dispatch.sh" mint --repo acme/widgets --pr 42 --head "$H" --instance "$B" | grep -cE '^[0-9a-f]{32}$')" 1

echo "== reviewed: cleared with every other reviewer absent or refusing =="
receipt() { "$S/clearance-receipt.sh" verify --repo acme/widgets --pr 42 --head "$H" 2>"$TMP/err"; echo $?; }
fresh; reviewed "Example-User-007[bot]" "$H" APPROVED ""
add comments_json --rawfile b "$REPO/tests/fixtures/reviewer/rate-limit-refusal.pr30.md" '. + [{user:{login:"coderabbitai[bot]"}, body:$b, created_at:"2020-06-01T00:11:00Z"}]'
ok "an App login, CodeRabbit rate limited: the gate exits 0" "$(gate)" 0
ok "…and its review needs no checker table"         "$(receipt)" 0
ok "…its pass line names the login merge-permit.sh re-reads" "$("$S/clearance-receipt.sh" required-reviewers --repo acme/widgets --pr 42 --head "$H")" "$U"
ok "…and no review was requested"                   "$(grep -c 'pr comment' "$FIX/calls")" 0

echo "== a blocking required review is an implementer round =="
fresh; reviewed "$U" "$H" CHANGES_REQUESTED; reviewed "$U" "$H" COMMENTED "More notes." 2020-06-01T00:20:00Z
ok "changes requested at the head, a comment after" "$(at 1)$(said 'requested changes at the head')" implementer-round1
fresh; reviewed "$U" "$H"; thread "$U" false
ok "its own thread open"                            "$(at 1)" implementer-round
fresh; reviewed "$U" "$H" COMMENTED "$(verdict changes-requested)"
ok "its okf-verdict at the head is a fail"          "$(at 1)$(said 'is not a pass')" implementer-round1
reviewed "$U" "$H" COMMENTED "$(verdict pass)" 2020-06-01T00:20:00Z
ok "…its last one a pass in a COMMENTED review: no verdict, the gate refuses" "$(gate)$(said "waiting on $U at ${H:0:7}")" 11
fresh; reviewed "$U" "$H" APPROVED "$(verdict pass | sed 1,2d)"
mkdir -p "$B/projects"; ( cd "$B/projects" && unset CLAUDE_PROJECT_DIR && "$S/review-clearance.sh" 42 --repo acme/widgets --head "$H" ) >/dev/null 2>&1; c=$?
ok "…so is an approval that is only one, read from a subdirectory"  "$c$(receipt)$(said pr-verdict-clearance.sh)" 011
fresh; reviewed "$U" "$H" CHANGES_REQUESTED; reviewed "$U" "$H" APPROVED "Good." 2020-06-01T00:30:00Z; thread example-user-008 false
ok "approved since, another's thread open"          "$(at 1)$(said 'requested changes')" implementer-round0

echo "== past the review: no pass at the head holds, and the merge row waits from the head's push =="
fresh; reviewed "$U" "$X" CHANGES_REQUESTED; thread "$U" true
HOLD7="waiting on $U at ${H:0:7}"
ok "changes requested below the head, threads resolved: hold" "$(at 1)$(said "$HOLD7")" hold1
ok "…the gate refuses, never last-round"            "$(gate)$(said '(last-round)')" 10
ok "…--clear holds: the loop is not finished"       "$(at 1 --clear; echo $?)$(said 'not finished (hold)')" 11
ok "…no compare is read"                            "$(grep -c "compare/" "$FIX/calls")" 0
fresh; reviewed "$U" "$X" APPROVED ""
ok "a pass on an older commit (a base-only catch-up moved the head): hold" "$(at 1)$(said "$HOLD7")" hold1
reviewed "$U" "$H" APPROVED "" 2020-06-01T00:30:00Z
ok "…until it passes the head: required-head"       "$(at 1 --clear)" required-head
ok "…recording its review id on the receipt"        "$("$S/clearance-receipt.sh" verdicts --repo acme/widgets --pr 42 --head "$H")" "verdict=review:901 by=$U"
reviewed "$U" "$H" COMMENTED "One more thing." 2020-06-01T00:40:00Z
ok "…a later COMMENTED is ignored"                  "$(at 1 --clear)" required-head
reviewed "$U" "$H" CHANGES_REQUESTED "" 2020-06-01T00:30:00Z
ok "…a CHANGES_REQUESTED in the approval's second refuses" "$(at 1)$(said 'share one submitted_at')" hold1
fresh; reviewed example-user-008 "$H" APPROVED ""
ok "another login's APPROVED at the head: hold"     "$(at 1)$(said "waiting on review from $U")" hold1
fresh; reviewed "$U" "$X" APPROVED ""
ok "past: minute 59 after the head's push prints nothing" "$(at 59 --merge-row "$TP"; echo $?)" 1
ok "…minute 60: the review-missing held row, its note naming the verdict" "$(at 60 --merge-row "$TP" | tr '\n' '|')" \
  "--held|$TP=review-missing [widgets#42](https://github.com/acme/widgets/pull/42)|--note|$TP=no passing verdict from $U at ${H:0:7}|"
printf '[]\n' > "$FIX/activity_json"
ok "…no push of the head on record: exit 2, never a row" "$(at 600 --merge-row "$TP"; echo $?)" 2

echo "== the round cap: $U's CHANGES_REQUESTED at 3 heads is the owner's =="
Y="2222222222222222222222222222222222222222"; Z="3333333333333333333333333333333333333333"
fresh; reviewed "$U" "$X" CHANGES_REQUESTED; reviewed "$U" "$Y" CHANGES_REQUESTED "" 2020-06-01T00:20:00Z
reviewed "$U" "$H" CHANGES_REQUESTED "" 2020-06-01T00:30:00Z
ok "3 heads: hold for the owner, never an implementer round" "$(at 1)$(said 'requested changes at 3 heads, the cap')" hold1
ok "…a held row at once, its note naming the cap"   "$(at 1 --merge-row "$TP" | tr '\n' '|')" \
  "--held|$TP=review-missing [widgets#42](https://github.com/acme/widgets/pull/42)|--note|$TP=required reviewer $U requested changes at 3 heads, the cap|"
fresh; reviewed "$U" "$Y" CHANGES_REQUESTED; reviewed "$U" "$H" CHANGES_REQUESTED "" 2020-06-01T00:20:00Z
ok "2 heads: still an implementer round"            "$(at 1)" implementer-round
fresh; reviewed "$U" "$X" CHANGES_REQUESTED; reviewed "$U" "$Y" CHANGES_REQUESTED "" 2020-06-01T00:20:00Z
reviewed "$U" "$Z" CHANGES_REQUESTED "" 2020-06-01T00:30:00Z; reviewed "$U" "$Z" APPROVED "" 2020-06-01T00:40:00Z
ok "3 heads, then APPROVED on an earlier head: waits for a fresh pass, never the cap" \
  "$(at 1)$(said "waiting on $U at ${H:0:7}")$(said 'the cap')" hold10

echo "== --merge-row: nothing before the wait, one counted held row after =="
fresh; reviewed "coderabbitai[bot]" "$H"
ok "minute 59: prints nothing, exit 1"              "$(at 59 --merge-row "$TP"; echo $?)$(said "$WAIT")" 11
args="$(at 60 --merge-row "$TP"; echo $?)"
ok "minute 60: --held review-missing and the note"  "$(tr '\n' '|' <<<"$args")" \
  "--held|$TP=review-missing [widgets#42](https://github.com/acme/widgets/pull/42)|--note|$TP=$WAIT|1|"
opened 120
ok "drafted two waits ago, readied now: hold, no row" "$(at 120 --merge-row "$TP"; echo $?)$(said "$WAIT")" 11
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
sed 's|^kind: build|kind: build\ntarget_repo: acme/gadgets|' "$B/$TP" > "$TMP/t" && mv "$TMP/t" "$B/$TP"; welcome
ok "no --fetch: one note and no network call"       "$(w 'check --fetch reads whether')$(grep -c collaborators "$FIX/calls")" 10
ok "…a repo entry that shadows the key is noted"    "$(w 'acme/other: its reviewers entry overrides requiredReviewers')" 1
printf '{"permission":"read"}\n' > "$FIX/perm.widgets.example-user-008"; printf 'HTTP 403\n' > "$FIX/perm.gadgets.example-user-008"
printf '{"permission":"none"}\n' > "$FIX/perm.gadgets.$U"; welcome --fetch
NO="^⚠ required reviewer $U has no read access to"
ok "404 and permission none warn, read access does not" "$(w "$NO acme/widgets")$(w "$NO acme/gadgets")$(w '^⚠ required reviewer example-user-008')" 110
ok "a [bot] login and a failed read are UNKNOWN"    "$(w 'example-bot\[bot\] on acme/widgets: access UNKNOWN')$(w 'example-user-008 on acme/gadgets: access UNKNOWN')" 11

echo
echo "required-reviewers.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
