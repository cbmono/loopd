#!/usr/bin/env bash
#
# reviewer-order.test.sh — a repo's `reviewers` list in `"mode": "first"`: review-next.sh asks one
# reviewer at a time in list order, passes one past its wait, takes any listed review at the head,
# runs one qa-reviewer round once every listed reviewer is unavailable and never loops; after a fix
# round a spent reviewer proceeds as a single reviewer does; a malformed mode exits 2; tick-delta.sh
# times only an asked reviewer. gh is a PATH stub. No Python 3.15: every row SKIPs locally, fails in CI.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "reviewer-order.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/reviewer-order.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-72s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
if ! "$S/loopd-python" --no-write >/dev/null 2>&1; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; exit 1; fi
  echo "  SKIP  every row: no Python 3.15 or newer, and only plugin/core reads a reviewers mode"; exit 0
fi
unset LOOPD_SLACK_TOKEN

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
A='{"login": "example-bot[bot]", "trigger": "@example-bot review", "waitMinutes": 10}'
U='{"login": "example-user-008", "trigger": "@example-user-008 review", "waitMinutes": 60}'
SL='{"login": "example-user-007", "trigger": "slack:#pr-reviews", "waitMinutes": 10}'
FIRST="{\"reviewers\": {\"acme/widgets\": {\"mode\": \"first\", \"reviewers\": [$A, $U]}}}"
T0="2020-06-01T00:00:00Z"; E0="$("$REAL_JQ" -n --arg t "$T0" '$t | fromdateiso8601')"
printf 'Looks fine at this head.\n' > "$TMP/review.md"
fresh() { # [config] — a PR at H pushed at T0, no artifacts
  printf '%s\n' "${1:-$FIRST}" > "$B/instance.config.json"; rm -rf "$B/.loopd"
  "$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h, headRefName:"fix/b",
    headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main",
    isCrossRepository:false, author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
  printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"; printf '[]\n' > "$FIX/reviews_json"; printf '[]\n' > "$FIX/comments_json"
  "$REAL_JQ" -n --arg h "$H" --arg t "$T0" '[{activity_type:"push", after:$h, timestamp:$t}]' > "$FIX/activity_json"
}
asked() { # <trigger> <created_at>
  "$REAL_JQ" --arg b "$1" --arg t "$2" '. + [{user:{login:"dev"}, body:$b, created_at:$t}]' \
    "$FIX/comments_json" > "$FIX/c" && mv "$FIX/c" "$FIX/comments_json"
}
reviewed() { # <login> <commit>
  "$REAL_JQ" --arg l "$1" --arg c "$2" --rawfile b "$TMP/review.md" '. + [{user:{login:$l}, state:"COMMENTED", commit_id:$c, body:$b}]' \
    "$FIX/reviews_json" > "$FIX/r" && mv "$FIX/r" "$FIX/reviews_json"
}
qa() { # <verdict> — a recorded qa-reviewer round at H
  local n v
  n="$("$S/qa-dispatch.sh" mint --repo acme/widgets --pr 42 --head "$H" --instance "$B")"
  v="$(printf 'Checked.\n\n— dev-qa\n\n<!-- okf-verdict v1\nverdict: %s\nhead_sha: %s\nreviewer: qa-reviewer\nlenses: correctness=done security=done repro=done\nunverified_criteria: none\ncaveats: none\ndispatch: %s\n-->\n' "$1" "$H" "$n")"
  "$REAL_JQ" --arg b "$v" '. + [{user:{login:"dev"}, body:$b, created_at:"2099-01-01T00:00:00Z"}]' \
    "$FIX/comments_json" > "$FIX/c" && mv "$FIX/c" "$FIX/comments_json"
}
newhead() { # a fix pushed at minute 30: X was the old head
  printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
  "$REAL_JQ" -n --arg h "$H" '[{activity_type:"push", after:$h, timestamp:"2020-06-01T00:30:00Z"}]' > "$FIX/activity_json"
}
at() { REVIEW_NEXT_NOW="$((E0 + $1 * 60))" "$S/review-next.sh" 42 --repo acme/widgets "${@:2}" 2>"$TMP/err"; }
triggers() { sed -n 's/^review-next: trigger: //p' "$TMP/err" | tr '\n' '|'; }
names() { grep -c "$1" "$TMP/err"; }

echo "== criterion 1: A reviews at the head =="
fresh; reviewed example-bot[bot] "$H"
ok "first mode, A reviewed the head -> merge-path" "$(at 1)" merge-path
ok "…0 trigger lines, none naming B" "$(triggers)$(sed -n '/trigger:/p' "$TMP/err" | grep -c example-user-008)" 0
fresh; asked "@example-bot review" 2020-06-01T00:01:00Z; reviewed example-user-008 "$H"
ok "B reviewed unasked while A waits -> merge-path (any listed review clears)" "$(at 2)" merge-path

echo "== criterion 2: a tick sequence =="
fresh; seq=""
seq="$seq $(at 1)"; ok "tick 1: one trigger line, for A only" "$(triggers)" "@example-bot review|"
asked "@example-bot review" 2020-06-01T00:01:00Z
seq="$seq $(at 5)"; ok "tick 2, A inside its wait: hold, no trigger line" "$(at 5)$(triggers)" hold
seq="$seq $(at 12)"; ok "tick 3, A past its wait: one trigger line, for B" "$(at 12)$(triggers)" "request-review@example-user-008 review|"
asked "@example-user-008 review" 2020-06-01T00:12:00Z
seq="$seq $(at 20)"; ok "tick 4, B asked: hold, no trigger line" "$(at 20)$(triggers)" hold
reviewed example-user-008 "$H"
seq="$seq $(at 25)"; ok "tick 5, B reviewed the head -> merge-path" "$(at 25)" merge-path
ok "…0 qa-reviewer rounds over the sequence" "$(printf '%s\n' $seq | grep -c dispatch-qa)" 0
ok "…the answers in order" "$seq" " request-review hold request-review hold merge-path"
fresh "$(printf '%s\n' "$FIRST" | "$REAL_JQ" '.reviewers["acme/widgets"].mode = "all"')"
ok "the same PR in all mode asks both at once" "$(at 1)$(triggers)" "request-review@example-bot review|@example-user-008 review|"

echo "== criterion 3: every listed reviewer unavailable =="
fresh; asked "@example-bot review" 2020-06-01T00:01:00Z; asked "@example-user-008 review" 2020-06-01T00:12:00Z
ok "both past their waits -> dispatch-qa once" "$(at 73)$(triggers)" dispatch-qa
ok "…naming both as replaced" "$(names 'example-bot example-user-008 not reviewed')" 1
qa pass
ok "QA passed at the head -> merge-path, no external asked again" "$(at 80)$(triggers)" merge-path
ok "…--clear clears it as qa-head" "$(at 80 --clear; echo "rc=$?")" "qa-head
rc=0"
fresh; asked "@example-bot review" 2020-06-01T00:01:00Z; asked "@example-user-008 review" 2020-06-01T00:12:00Z; qa changes-requested
ok "QA failed at the head -> implementer-round, no external asked again" "$(at 80)$(triggers)" implementer-round
fresh "$(printf '%s\n' "$FIRST" | "$REAL_JQ" '. + {qaRounds: 0}')"
asked "@example-bot review" 2020-06-01T00:01:00Z; asked "@example-user-008 review" 2020-06-01T00:12:00Z
ok "qaRounds 0 -> hold for the human" "$(at 73)$(names 'qaRounds is 0')" hold1
SLF="{\"reviewers\": {\"acme/widgets\": {\"mode\": \"first\", \"reviewers\": [$SL, $A]}}}"
fresh "$SLF"
ok "D8: a slack: reviewer with no credential passes at once -> B asked" "$(at 1)$(triggers)" "request-review@example-bot review|"
asked "@example-bot review" 2020-06-01T00:01:00Z
ok "…then B past its wait -> dispatch-qa, no slack trigger line" "$(at 12)$(triggers)" dispatch-qa
printf '{"slackToken": "xoxb-not-a-real-token"}\n' > "$B/instance.config.local.json"
ok "--runnable: the slack: row is yes with a credential" "$(bash "$S/resolve-reviewer.sh" --instance "$B" --runnable acme/widgets | cut -f2 | tr '\n' ' ')" "yes yes "
rm -f "$B/instance.config.local.json"
ok "…and no without one" "$(bash "$S/resolve-reviewer.sh" --instance "$B" --runnable acme/widgets | cut -f2 | tr '\n' ' ')" "no yes "
ok "…exit 3 where plugin/core cannot run" "$(LOOPD_PYTHON="$TMP/none" bash "$S/resolve-reviewer.sh" --instance "$B" --runnable acme/widgets >/dev/null 2>&1; echo $?)" 3

CRF="{\"coderabbitRounds\": 0, \"reviewers\": {\"acme/widgets\": {\"mode\": \"first\", \"reviewers\": [{\"login\": \"coderabbitai\", \"trigger\": \"@coderabbitai review\"}, $U]}}}"
fresh "$CRF"
ok "a listed coderabbitai with coderabbitRounds 0 and no round passes -> B asked" "$(at 1)$(triggers)" "request-review@example-user-008 review|"
ok "…--clear does not clear the unreviewed head" "$(at 1 --clear >/dev/null; echo "rc=$?")" "rc=1"
asked "@example-user-008 review" 2020-06-01T00:01:00Z
ok "…then B past its wait -> dispatch-qa, coderabbitai never asked" "$(at 62)$(triggers)" dispatch-qa
qa pass
ok "…QA passed at the head -> merge-path" "$(at 70)$(triggers)" merge-path
fresh "$CRF"; newhead; reviewed coderabbitai "$X"
ok "coderabbitai reviewed the old head (a round ran) -> merge-path, its last round" "$(at 31)$(triggers)" merge-path

echo "== a fix round: the spent reviewer proceeds as a single one does (Q6) =="
fresh; newhead; reviewed example-bot[bot] "$X"
ok "A reviewed the old head, a fix landed -> merge-path, B not asked" "$(at 31)$(triggers)" merge-path
ok "…as A's last round" "$(names "past example-bot's last round")" 1
fresh; newhead; asked "@example-bot review" 2020-06-01T00:01:00Z
ok "A expired at the old head is not re-asked -> B asked" "$(at 31)$(triggers)" "request-review@example-user-008 review|"

echo "== criterion 5: a malformed mode exits 2 =="
for bad in "{\"mode\": \"any\", \"reviewers\": [$A, $U]}" "{\"mode\": \"first\", \"reviewers\": [$A]}" \
           "{\"mode\": \"all\", \"reviewers\": [$A]}" "$(printf '%s' "$A" | "$REAL_JQ" -c '. + {mode: "first"}')"; do
  printf '{"reviewers": {"acme/widgets": %s}}\n' "$bad" > "$B/instance.config.json"
  ok "$(printf '%s' "$bad" | "$REAL_JQ" -c '{mode, n: (.reviewers // [1] | length)}') -> exit 2" \
    "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets >/dev/null 2>&1; echo $?)" 2
done
for good in "first" "all"; do
  printf '{"reviewers": {"acme/widgets": {"mode": "%s", "reviewers": [%s, %s]}}}\n' "$good" "$A" "$U" > "$B/instance.config.json"
  ok "mode $good on two reviewers -> exit 0, --mode $good" \
    "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets >/dev/null 2>&1; echo $?) $(bash "$S/resolve-reviewer.sh" --instance "$B" --mode acme/widgets)" "0 $good"
done
for two in "--mode --runnable" "--runnable --mode" "--mode --coderabbit"; do
  ok "$two together -> exit 4" "$(bash "$S/resolve-reviewer.sh" --instance "$B" $two acme/widgets >/dev/null 2>&1; echo $?)" 4
done
ok "--mode --next together -> exit 4" "$(bash "$S/resolve-reviewer.sh" --mode --next a:0:no b:3:no >/dev/null 2>&1; echo $?)" 4
ok "--mode alone still answers" "$(bash "$S/resolve-reviewer.sh" --instance "$B" --mode acme/widgets)" all
ok "a bare list is all" "$(printf '{"reviewers": {"acme/widgets": [%s, %s]}}\n' "$A" "$U" > "$B/instance.config.json"; bash "$S/resolve-reviewer.sh" --instance "$B" --mode acme/widgets)" all
ok "--decide: mode=first needs rk=list" "$("$S/review-next.sh" --decide rc=3 crr=1 qar=1 crd=0 qad=0 rk=configured rl=x mode=first 2>/dev/null; echo "rc=$?")" "hold
rc=2"
ok "--decide: an unrunnable state passes to the next" \
  "$("$S/review-next.sh" --decide rc=3 crr=0 qar=1 crd=0 qad=0 thr=0 rk=list mode=first rv=a:3:unrunnable rv=b:3:no 2>&1 | tr '\n' ' ')" \
  "review-next: no review at this head; b is the first available in list order: post its trigger once request-review "
ok "--decide: the first unreadable (2), the second reviewed -> merge-path, as the gate clears" \
  "$("$S/review-next.sh" --decide rc=3 crr=1 qar=1 crd=0 qad=0 thr=0 rk=list mode=first rv=a:2:no rv=b:0:no 2>/dev/null)" merge-path
ok "--decide: every reviewer gone and the QA round spent at an earlier head -> hold" \
  "$("$S/review-next.sh" --decide rc=3 crr=0 qar=1 crd=0 qad=1 qhead=no thr=0 rk=list mode=first rv=a:3:expired rv=b:3:unrunnable 2>/dev/null)" hold

echo "== tick-delta.sh times only an asked reviewer in first mode =="
TB="$TMP/inst"; URL="https://github.com/example-org/example-repo/pull/1"
mkdir -p "$TB/projects/p/tasks"
printf -- '---\ntype: Project\nstatus: active\nautonomy: gated\n---\n' > "$TB/projects/p/project.md"
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s"]\n---\n' "$URL" > "$TB/projects/p/tasks/t1.md"
. "$S/bundle-paths.sh"
printf '/%s\n/%s/\n' "$AB_STATE_DIR" "$AB_TICK_START" > "$TB/.gitignore"
tdcfg() { printf '{"reviewers": {"example-org/example-repo": {"mode": "%s", "reviewers": [%s, %s]}}}\n' "$1" "$A" "$U" > "$TB/instance.config.json"; }
tdcfg first
env -u GIT_DIR -u GIT_WORK_TREE git -C "$TB" -c user.email=t@example.com -c user.name=T -c commit.gpgsign=false init -q
env -u GIT_DIR -u GIT_WORK_TREE git -C "$TB" -c user.email=t@example.com -c user.name=T -c commit.gpgsign=false add -A
env -u GIT_DIR -u GIT_WORK_TREE git -C "$TB" -c user.email=t@example.com -c user.name=T -c commit.gpgsign=false commit -qm init
GD="$TMP/gd"; mkdir -p "$GD/bin"
cat > "$GD/bin/gh" <<'EOS'
#!/usr/bin/env bash
f="."; while [ $# -gt 0 ]; do case "$1" in --jq) f="$2"; shift 2 ;; *) shift ;; esac; done
jq -r "$f" "$GD/pr"
EOS
chmod +x "$GD/bin/gh"
TE="$("$REAL_JQ" -n '"2026-12-05T10:00:00Z" | fromdateiso8601')"
iso() { "$REAL_JQ" -nr --argjson m "$1" "$TE + \$m * 60 | todate"; }
prk() { # <comment id> <minutes> <body> ... -> an OPEN PR with these comments
  local ks="[]"
  while [ $# -ge 3 ]; do
    ks="$(printf '%s' "$ks" | "$REAL_JQ" -c --arg i "$1" --arg at "$(iso "$2")" --arg b "$3" '. + [{id: $i, author: {login: "owner", __typename: "User"}, body: $b, createdAt: $at}]')"
    shift 3
  done
  "$REAL_JQ" -n --argjson k "$ks" --arg c "$(iso -5)" '{data: {repository: {pullRequest: {state: "OPEN", headRefOid: "abc1234", reviewDecision: null,
    mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", reviewThreads: {totalCount: 0, nodes: []}, reviews: {totalCount: 0, nodes: []},
    comments: {nodes: $k}, commits: {nodes: [{commit: {committedDate: $c, statusCheckRollup: null}}]}}}}}' > "$GD/pr"
}
waits() { rm -rf "${TB:?}/$AB_TICK_START"; PATH="$GD/bin:$PATH" GD="$GD" TICK_DELTA_NOW="$((TE + $1 * 60))" bash "$S/tick-delta.sh" digest --instance "$TB" 2>&1 | grep '^wait-expired ' | tr '\n' ';'; }
prk H1 0 "please look" TA 1 "@example-bot review"
ok "A asked at +1, wait 10: no line at +5" "$(waits 5)" ""
ok "…one line for A at +12, none for unasked B" "$(waits 12)" "wait-expired $URL TA;"
ok "…and still none for B at +70" "$(waits 70)" "wait-expired $URL TA;"
prk H1 0 "please look" TA 1 "@example-bot review" TB 12 "@example-user-008 review"
ok "B asked at +12, wait 60: its line at +72" "$(waits 72)" "wait-expired $URL TA;wait-expired $URL TB;"
tdcfg all; prk H1 0 "please look" TA 1 "@example-bot review"
ok "all mode still times B from the newest other comment" "$(waits 70)" "wait-expired $URL TA;wait-expired $URL TA;"

echo
echo "reviewer-order.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
