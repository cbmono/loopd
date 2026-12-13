#!/usr/bin/env bash
#
# slack-trigger.test.sh — a `reviewers` entry whose trigger is `slack:#<channel>`: slack-trigger.sh
# posts the PR's title and URL once per PR behind a marker comment (two ticks, a second clone), a
# missing credential, a failed post or no Python 3.15 files ONE `do` entry and retries nothing,
# review-next.sh times the reviewer from the marker across heads and counts it only at the head,
# the token is read from the local file or LOOPD_SLACK_TOKEN and printed nowhere, and the request
# hook reports the trigger commented on a PR; first mode posts one --channel at a time. gh is a PATH stub; Slack is a Python double put in
# front of plugin/core through LOOPD_PYTHON, so nothing leaves the machine.
# No Python 3.15: every row SKIPs by name locally and fails in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$S/bundle-paths.sh"
command -v jq >/dev/null 2>&1 || { echo "slack-trigger.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/slack-trigger.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-72s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
unset LOOPD_SLACK_TOKEN
PY="$("$S/loopd-python" --no-write 2>/dev/null)" || {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; echo "slack-trigger.test: pass=0 fail=1"; exit 1; fi
  echo "  SKIP  every row: no Python 3.15 or newer, and only plugin/core posts to Slack"; echo "slack-trigger.test: pass=0 fail=0"; exit 0
}
unset LOOPD_PYTHON

REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix" XDG_CACHE_HOME="$TMP/xdg"; mkdir -p "$FIX" "$TMP/bin"
export SLACK_LOG="$TMP/slack.jsonl" ARGV_LOG="$TMP/argv.log"
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
H2="2222222222222222222222222222222222222222"
X="1111111111111111111111111111111111111111"
TOKEN="xoxb-not-a-real-token-4242"; TOKEN2="xoxb-not-a-real-token-from-env"
PR="https://github.com/acme/widgets/pull/42"

# The Slack double: the real interpreter, with urlopen replaced wherever it runs plugin/core. The dead
# proxy is the net under it: a call that missed the double fails on this machine.
export https_proxy="http://127.0.0.1:9" HTTPS_PROXY="http://127.0.0.1:9"
cat > "$TMP/offline.py" <<'PYEOF'
import json, os, runpy, sys, urllib.request

core = sys.argv[1]
sys.argv = [core, *sys.argv[2:]]

class Answer:
    def __enter__(self): return self
    def __exit__(self, *exc): return None
    def read(self): return os.environ.get("SLACK_ANSWER", '{"ok":true}').encode()

def urlopen(request, timeout=0):
    body = json.loads(request.data)
    held = request.get_header("Authorization") == "Bearer " + os.environ.get("EXPECT_TOKEN", "")
    with open(os.environ["SLACK_LOG"], "a", encoding="utf-8") as log:
        log.write(json.dumps({"url": request.full_url, "channel": body["channel"], "text": body["text"], "token": held}) + "\n")
    return Answer()

urllib.request.urlopen = urlopen
runpy.run_path(core, run_name="__main__")
PYEOF
cat > "$TMP/bin/py" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$ARGV_LOG"
n=0; for a in "\$@"; do n=\$((n+1)); case "\$a" in */core) shift "\$n"; exec "$PY" -I "$TMP/offline.py" "\$a" "\$@" ;; esac; done
exec "$PY" "\$@"
STUB
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
printf 'gh %s\n' "$*" >> "$ARGV_LOG"
filter=""; prev=""; q=""; b=""; c=0
for a in "$@"; do
  [ "$prev" = "--jq" ] && [ -z "$filter" ] && filter="$a"
  case "$a" in query=*) q="${a#query=}" ;; b=*) b="${a#b=}" ;; c=*) c="${a#c=}" ;; esac
  prev="$a"
done
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "api graphql")
    [ ! -e "$FIX/down" ] || { echo "HTTP 502" >&2; exit 1; }
    case "$q" in
      mutation*)
        n="$(( $("$REAL_JQ" length "$FIX/marks_json") + 1 ))"
        "$REAL_JQ" --arg b "$b" --arg u "$("$REAL_JQ" -r .url "$FIX/pr_json")#issuecomment-90$n" --arg t "$(cat "$FIX/now")" \
          --arg l "${GH_VIEWER:-example-user-007}" '. + [{url: $u, body: $b, createdAt: $t, author: {login: $l}}]' \
          "$FIX/marks_json" > "$FIX/m" && mv "$FIX/m" "$FIX/marks_json"
        "$REAL_JQ" -c '{data: {addComment: {commentEdge: {node: {url: .[-1].url}}}}}' "$FIX/marks_json" ;;
      *viewer*)
        "$REAL_JQ" -c --slurpfile m "$FIX/marks_json" --arg l "${GH_VIEWER:-example-user-007}" '{data: {viewer: {login: $l},
          repository: {pullRequest: {id: "PR_42", url, title, state, isDraft,
            comments: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: $m[0]}}}}}' "$FIX/pr_json" ;;
      *) printf '%s' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}' \
           | "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '.data.repository.pullRequest.headRefOid //= $p[0].headRefOid' ;;
    esac
    exit 0 ;;
  *) case "${2:-}" in
       repos/acme/widgets) echo '{"default_branch":"main"}' | "$REAL_JQ" -r "$filter"; exit 0 ;;
       */activity*) src="$FIX/activity_json" ;;
       */pulls/*/commits*) src="$FIX/commits_json" ;;
       */pulls/*/reviews*) src="$FIX/reviews_json" ;;
       */issues/*/comments*)
         "$REAL_JQ" -s '.[0] + [.[1][] | {user: .author, body, created_at: .createdAt}]' "$FIX/comments_json" "$FIX/marks_json" > "$FIX/rest"
         src="$FIX/rest" ;;
       *) echo "stub: unhandled gh $*" >&2; exit 99 ;;
     esac ;;
esac
if [ -n "$filter" ]; then "$REAL_JQ" -r "$filter" "$src"; else cat "$src"; fi
STUB
chmod +x "$TMP/bin/gh" "$TMP/bin/py"
export PATH="$TMP/bin:$PATH" LOOPD_PYTHON="$TMP/bin/py" EXPECT_TOKEN="$TOKEN"

B="$TMP/bundle"; export CLAUDE_PROJECT_DIR="$B"
T="$B/projects/demo/tasks/task-001-a.md"
ONE='{"login": "eval-reviewer[bot]", "trigger": "slack:#pr-reviews", "waitMinutes": 30}'
PEOPLE='"people": {"example-user-007": "a@example.com", "example-user-008": "b@example.com"}'
CFG="{$PEOPLE, \"reviewers\": {\"acme/widgets\": $ONE}}"
LOCAL="{\"slackToken\": \"$TOKEN\"}"
T0="2020-06-01T00:00:00Z"; E0="$("$REAL_JQ" -n --arg t "$T0" '$t | fromdateiso8601')"
printf 'Looks fine at this head.\n' > "$TMP/review.md"
fresh() { # [tracked config] [local config] — an open, ready PR at H pushed at T0, nothing on it, a task with no question
  rm -rf "$B"; mkdir -p "$B/projects/demo/tasks" "$B/$AB_DIR"; : > "$SLACK_LOG"; rm -f "$FIX/down"
  printf '%s\n' "${1:-$CFG}" > "$B/instance.config.json"
  printf '%s\n' "${2:-$LOCAL}" > "$B/instance.config.local.json"
  printf '# SCHEMA\n' > "$B/$AB_SCHEMA"; : > "$B/$AB_AWAITING"
  printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$B/projects/demo/project.md"
  printf -- '---\ntype: Task\ntitle: "Widget"\nstatus: in-review\nacceptance_criteria: [ "x" ]\nopen_questions: [ ]\n---\n\n# Context\n' > "$T"
  "$REAL_JQ" -n --arg h "$H" --arg u "$PR" '{url: $u, number: 42, title: "Fix <b> & the widget", state: "OPEN", isDraft: false,
    headRefOid: $h, headRefName: "fix/b", headRepository: {name: "widgets"}, headRepositoryOwner: {login: "acme"}, baseRefName: "main",
    isCrossRepository: false, author: {login: "dev"}, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", commits: []}' > "$FIX/pr_json"
  printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"
  for f in reviews comments marks; do printf '[]\n' > "$FIX/${f}_json"; done
  "$REAL_JQ" -n --arg h "$H" --arg t "$T0" '[{activity_type: "push", after: $h, timestamp: $t}]' > "$FIX/activity_json"
  printf '2020-06-01T00:01:00Z\n' > "$FIX/now"
}
pr_set() { "$REAL_JQ" "$1" "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"; }
reviewed() { # <login> <commit> — a review object
  "$REAL_JQ" --arg l "$1" --arg c "$2" --rawfile b "$TMP/review.md" '. + [{user: {login: $l}, state: "COMMENTED", commit_id: $c, body: $b}]' \
    "$FIX/reviews_json" > "$FIX/r" && mv "$FIX/r" "$FIX/reviews_json"
}
post() { "$S/slack-trigger.sh" 42 --repo acme/widgets --task "$T" --instance "${1:-$B}" 2>>"$TMP/out.log" | tee -a "$TMP/out.log"; echo "rc=${PIPESTATUS[0]}"; }
at() { REVIEW_NEXT_NOW="$((E0 + $1 * 60))" "$S/review-next.sh" 42 --repo acme/widgets --record "$T" "${@:2}" 2>"$TMP/err" | tee -a "$TMP/out.log"; cat "$TMP/err" >> "$TMP/out.log"; }
gate() { REVIEW_NEXT_NOW="$((E0 + $1 * 60))" "$S/review-next.sh" 42 --repo acme/widgets --clear >>"$TMP/out.log" 2>&1; echo $?; }
triggers() { sed -n 's/^review-next: trigger: //p' "$TMP/err" | tr '\n' '|'; }
posts() { grep -c . "$SLACK_LOG" | tr -d ' '; }
marks() { "$REAL_JQ" -r '[.[].body] | join("|")' "$FIX/marks_json"; }
entries() { bash "$S/fold-answers.sh" --list "$T" open_questions | grep -c "^Q[0-9]*: do: slack post $PR in #pr-reviews by hand — $1" | tr -d ' '; }
ASKED='<!-- loopd:slack-trigger #pr-reviews -->'; OWED='<!-- loopd:slack-trigger-unposted #pr-reviews -->'

echo "== the form resolves, and only through plugin/core =="
fresh
ok "a slack: trigger is the row's third field" "$(bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets | tr '\t' ' ')" \
  "configured eval-reviewer slack:#pr-reviews 30"
ok "no Python 3.15 -> the resolver is unknown, never a guess" \
  "$(LOOPD_PYTHON="$TMP/none" bash "$S/resolve-reviewer.sh" --instance "$B" acme/widgets >/dev/null 2>&1; echo $?)" 2

echo "== two ticks and a second clone: 1 post, 0 repeats =="
ok "no marker -> request-review, naming the trigger" "$(at 1)$(triggers)" "request-reviewslack:#pr-reviews|"
ok "tick 1 posts" "$(post)" "posted #pr-reviews
rc=0"
ok "…the title escaped, then the URL, to the channel, with the local file's token" "$("$REAL_JQ" -c . "$SLACK_LOG")" \
  "{\"url\":\"https://slack.com/api/chat.postMessage\",\"channel\":\"#pr-reviews\",\"text\":\"Fix &lt;b&gt; &amp; the widget\\n$PR\",\"token\":true}"
ok "…behind one marker comment" "$(marks)" "$ASKED"
ok "…recorded as the tick's own comment" "$(cat "$B/$AB_OWN_COMMENTS/901" 2>/dev/null | tr '\n' ' ')" "projects/demo/tasks/task-001-a.md $PR "
ok "…which passes pr-comment-clearance.sh" "$(printf '%s\n' "$ASKED" > "$TMP/m.md"; "$S/pr-comment-clearance.sh" --comment-file "$TMP/m.md" >/dev/null 2>&1; echo $?)" 0
ok "tick 2 posts nothing" "$(post)/$(posts)" "already #pr-reviews
rc=0/1"
B2="$TMP/clone2"; mkdir -p "$B2"; cp "$B/instance.config.json" "$B2/"; printf '{"slackToken": "%s"}\n' "$TOKEN" > "$B2/instance.config.local.json"
ok "a second clone, another login, posts nothing" "$(GH_VIEWER=example-user-008 post "$B2")/$(posts)" "already #pr-reviews
rc=0/1"
pr_set '.isDraft = true'
ok "a return to draft posts nothing" "$(post)/$(posts)/$(marks)" "already #pr-reviews
rc=0/1/$ASKED"

echo "== the wait runs from the marker, across heads; only a review at the head counts =="
pr_set '.isDraft = false'
ok "inside its wait -> hold, no trigger again" "$(at 5)$(triggers)" hold
pr_set ".headRefOid = \"$H2\""; printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$H" "$H2" > "$FIX/commits_json"
"$REAL_JQ" -n --arg h "$H2" '[{activity_type: "push", after: $h, timestamp: "2020-06-01T00:10:00Z"}]' > "$FIX/activity_json"
ok "a new head inside the wait -> still hold, never a second post" "$(at 15)$(triggers)/$(post)/$(posts)" "hold/already #pr-reviews
rc=0/1"
reviewed example-user-009 "$H2"
ok "another login's review at the head does not count" "$(at 15)" hold
ok "past its wait, timed from the marker -> one qa-reviewer round" "$(at 32)" dispatch-qa
"$REAL_JQ" '.reviewers["acme/widgets"] += {rounds: 2}' "$B/instance.config.json" > "$TMP/c" && mv "$TMP/c" "$B/instance.config.json"
reviewed 'eval-reviewer[bot]' "$H"
ok "its own review below the head does not count" "$(at 15)" hold
reviewed 'eval-reviewer[bot]' "$H2"
ok "its review at the head -> merge-path" "$(at 32)$(grep -c 'eval-reviewer reviewed the head' "$TMP/err")" merge-path1
fresh; reviewed 'eval-reviewer[bot]' "$H"
ok "reviewed at the head before any post -> merge-path, and nothing to post" "$(at 1)$(triggers)" merge-path

echo "== a draft or closed PR is not posted; opened ready is =="
fresh; pr_set '.isDraft = true'
ok "a draft: no post, no marker" "$(post)/$(posts)/$(marks)" "draft #pr-reviews
rc=0/0/"
pr_set '.isDraft = false | .state = "CLOSED"'
ok "a closed PR: no post, no marker" "$(post)/$(posts)/$(marks)" "closed #pr-reviews
rc=0/0/"
touch "$FIX/down"
ok "an unreadable PR: unknown, nothing posted" "$(post)/$(posts)" "rc=2/0"

echo "== no credential: 0 retries, one do row naming the PR and the channel =="
fresh "$CFG" '{}'
ok "tick 1 files the entry" "$(post)" "owed Q1 #pr-reviews
rc=1"
ok "…no call to Slack" "$(posts)" 0
ok "…one do entry" "$(entries 'no Slack credential on this machine; answer done once it is posted')" 1
ok "…with its ### Q1 block" "$(grep -c '^### Q1$' "$T")$(grep -c '^Recommendation: done$' "$T")" 11
ok "…the marker first, then the unposted one" "$(marks)" "$ASKED|$OWED"
bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "…rendered as one do row for the owner" \
  "$(grep -c "^\* 👉 \*\*do\*\* #1 — \[Widget\](/projects/demo/tasks/task-001-a.md) · Q1: do: slack post .*pull/42.* in #pr-reviews by hand" "$B/$AB_AWAITING" | tr -d ' ')/$(grep -c '^\* 👉' "$B/$AB_AWAITING" | tr -d ' ')" 1/1
printf '{"slackToken": "%s"}\n' "$TOKEN" > "$B/instance.config.local.json"
ok "tick 2, a credential now present: still no post, the same entry" "$(post)/$(posts)/$(entries '')/$(marks)" "owed Q1 #pr-reviews
rc=1/0/1/$ASKED|$OWED"
ok "the entry open -> hold, never a qa round by timeout" "$(at 600)$(triggers)" hold
ok "…in the merge gate's reading too" "$(gate 600)" 1
bash "$S/fold-answers.sh" --instance "$B" --answer "$(bash "$S/fold-answers.sh" --list "$T" open_questions | grep '^Q1: do: slack post ')" done "$T" >/dev/null 2>&1
ok "the owner answers -> request-review once more" "$(at 600)$(triggers)" "request-reviewslack:#pr-reviews|"
printf '2020-06-01T10:01:00Z\n' > "$FIX/now"
ok "…which marks the answer and posts nothing" "$(post)/$(posts)/$(marks)" "answered #pr-reviews
rc=0/0/$ASKED|$OWED|$ASKED"
ok "the wait starts at the answer's marker -> hold" "$(at 610)" hold
ok "…and runs out from there -> one qa-reviewer round" "$(at 632)" dispatch-qa

echo "== a failed post: one attempt, one do row =="
fresh
ok "Slack refuses -> the entry names its reason" "$(SLACK_ANSWER='{"ok":false,"error":"channel_not_found"}' post)/$(entries 'Slack answered channel_not_found;')" "owed Q1 #pr-reviews
rc=1/1"
ok "…after exactly one attempt, and none on the next tick" "$(posts)/$(post)/$(posts)" "1/owed Q1 #pr-reviews
rc=1/1"

echo "== the credential: the local file or the environment, never the tracked config =="
fresh "$CFG" '{}'
ok "LOOPD_SLACK_TOKEN alone posts" "$(EXPECT_TOKEN="$TOKEN2" LOOPD_SLACK_TOKEN="$TOKEN2" post)/$("$REAL_JQ" -r .token "$SLACK_LOG")" "posted #pr-reviews
rc=0/true"
fresh "{$PEOPLE, \"slackToken\": \"$TOKEN\", \"reviewers\": {\"acme/widgets\": $ONE}}" '{}'
ok "a tracked token is not read: no post, a do row" "$(post)/$(posts)" "owed Q1 #pr-reviews
rc=1/0"
ok "…and validate-bundle.sh errors on it" "$(cd "$B" && bash "$S/validate-bundle.sh" 2>&1 | tee -a "$TMP/out.log" | grep -c 'slackToken is a credential and is never tracked')" 1
fresh
ok "a local token is no error" "$(cd "$B" && bash "$S/validate-bundle.sh" 2>&1 | tee -a "$TMP/out.log" | grep -c 'slackToken')" 0
dump="$(bash "$S/resolve-config.sh" --instance "$B" --dump | tee -a "$TMP/out.log" | grep slackToken | tr '\t' ' ')"
ok "resolve-config.sh --dump masks it" "$dump" "local slackToken  ***"
ok "…and so does a read of the key, in bash and in plugin/core" \
  "$(bash "$S/resolve-config.sh" --instance "$B" slackToken | tee -a "$TMP/out.log")/$("$PY" -I "$REPO/plugin/core" --instance "$B" config slackToken | tee -a "$TMP/out.log")" "***/***"
post >/dev/null
ok "the schema keeps the key local and unseeded" \
  "$("$REAL_JQ" -c '.keys.slackToken | [.file, .seeded]' "$REPO/plugin/core/config.schema.json")/$(grep -c slackToken "$REPO/plugin/seed/instance.config.json" | tr -d ' ')" '["local",false]/1'

echo "== no Python 3.15: the same do row, never a silent skip =="
fresh
ok "review-next.sh still names the trigger" "$(LOOPD_PYTHON="$TMP/none" at 1)$(triggers)" "request-reviewslack:#pr-reviews|"
ok "…and holds as unknown in the merge gate's reading" "$(LOOPD_PYTHON="$TMP/none" gate 1)" 2
ok "slack-trigger.sh files the entry, with no marker and no post" "$(LOOPD_PYTHON="$TMP/none" post)/$(entries 'plugin/core cannot run here')/$(marks)/$(posts)" "owed Q1 #pr-reviews
rc=1/1//0"
ok "…once" "$(LOOPD_PYTHON="$TMP/none" post)/$(entries '')" "owed Q1 #pr-reviews
rc=1/1"

echo "== first mode: one Slack reviewer asked at a time, in list order =="
SECOND='{"login": "example-user-009", "trigger": "slack:#pr-second", "waitMinutes": 30}'
FM="{$PEOPLE, \"reviewers\": {\"acme/widgets\": {\"mode\": \"first\", \"reviewers\": [$ONE, $SECOND]}}}"
post_ch() { "$S/slack-trigger.sh" 42 --repo acme/widgets --task "$T" --channel "$1" --instance "$B" 2>>"$TMP/out.log" | tee -a "$TMP/out.log"; echo "rc=${PIPESTATUS[0]}"; }
fresh "$FM"
ok "tick 1 names the first channel only" "$(at 1)$(triggers)" "request-reviewslack:#pr-reviews|"
ok "--channel posts that channel alone" "$(post_ch '#pr-reviews')/$(posts)/$("$REAL_JQ" -r .channel "$SLACK_LOG")" "posted #pr-reviews
rc=0/1/#pr-reviews"
ok "…a channel the repo does not list is usage" "$(post_ch '#elsewhere')" "rc=4"
ok "inside its wait -> hold" "$(at 20)$(triggers)" hold
ok "past its wait from its marker -> the second channel" "$(at 32)$(triggers)" "request-reviewslack:#pr-second|"
fresh "$FM"
ok "a failed post files its do row" "$(SLACK_ANSWER='{"ok":false,"error":"channel_not_found"}' post_ch '#pr-reviews')" "owed Q1 #pr-reviews
rc=1"
ok "…holds inside its wait (Q5)" "$(at 20)$(triggers)" hold
ok "…and passes to the next once its wait has run out" "$(at 32)$(triggers)" "request-reviewslack:#pr-second|"
fresh "$FM" '{}'
ok "no credential: both pass at once (D8) -> dispatch-qa" "$(at 1)$(triggers)" dispatch-qa
ok "…with no do entry and no post" "$(entries '')/$(posts)" "0/0"

echo "== in a list, beside a comment trigger =="
fresh "{$PEOPLE, \"reviewers\": {\"acme/widgets\": [{\"login\": \"example-bot[bot]\", \"trigger\": \"@example-bot review\"}, $ONE]}}"
ok "both are asked, each by its own trigger line" "$(at 1)$(triggers)" "request-review@example-bot review|slack:#pr-reviews|"
ok "the Slack one is posted by the script" "$(post)/$(posts)" "posted #pr-reviews
rc=0/1"
ok "…and no longer asked" "$(at 2)$(triggers)" "request-review@example-bot review|"

echo "== the token is printed nowhere =="
ok "the fixture did reach Slack with a token" "$("$REAL_JQ" -s 'map(select(.token)) | length > 0' "$SLACK_LOG")" true
leak() { grep -rF -e "$TOKEN" -e "$TOKEN2" "$@" 2>/dev/null | grep -vc '/instance\.config\.local\.json:' | tr -d ' '; }
ok "0 times in captured stdout and stderr" "$(leak "$TMP/out.log")" 0
ok "0 times in any argument of gh or the interpreter" "$(leak "$ARGV_LOG")" 0
ok "0 times in what Slack was sent as text" "$(leak "$SLACK_LOG")" 0
ok "0 times in the bundle: its ledger, records, task and tracked config" "$(leak "$B" "$B2")" 0
ok "…while the local file holds it" "$(grep -c "$TOKEN" "$B/instance.config.local.json" | tr -d ' ')" 1

echo "== the trigger is never commented on the PR =="
hook() { printf '%s' "$1" | CLAUDE_PROJECT_DIR="$B" bash "$REPO/plugin/hooks/review-request.sh" 2>/dev/null | "$REAL_JQ" -r '.systemMessage // ""' 2>/dev/null; }
call() { "$REAL_JQ" -n --arg c "$1" --arg d "$B" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}'; }
ok "a comment carrying it is reported" "$(hook "$(call "gh pr comment 42 --repo acme/widgets --body 'slack:#pr-reviews'")" | grep -c 'never a PR comment')" 1
ok "an ordinary comment is not" "$(hook "$(call "gh pr comment 42 --repo acme/widgets --body 'see #pr-reviews in slack'")")" ""
S4="$REPO/plugin/tick-steps/step-4-advance.md"
ok "step 4 runs slack-trigger.sh for it instead" "$(grep -c 'A trigger that starts `slack:` is never a comment.*scripts/slack-trigger.sh <n> --repo <org>/<repo> --task <task-doc>' "$S4" | tr -d ' ')" 1

echo
echo "slack-trigger.test: pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
