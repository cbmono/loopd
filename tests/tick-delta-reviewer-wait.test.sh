#!/usr/bin/env bash
#
# tick-delta-reviewer-wait.test.sh — `tick-delta.sh` prints one `wait-expired <url> <comment id>`
# line once a configured reviewer's wait (reviewerWaitMinutes) has passed with no review by its
# login, from the same one PR request, so an idle loop wakes once per crossing
# (dispatcher-in-code/task-004). `gh` is a PATH stub running the script's own --jq over canned
# JSON; TICK_DELTA_NOW drives the clock. Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"; TD="$S/tick-delta.sh"
for t in jq git; do command -v "$t" >/dev/null 2>&1 || { echo "tick-delta-reviewer-wait.test: $t required" >&2; exit 2; }; done
. "$S/bundle-paths.sh" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/td-wait.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@example.com -c user.name=Test \
          -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

# --- fixture ---------------------------------------------------------------------------------
B="$TMP/inst"; T="$B/projects/p/tasks/t1.md"; URL="https://github.com/example-org/example-repo/pull/1"
mkdir -p "$B/projects/p/tasks"
printf -- '---\ntype: Project\nstatus: active\nautonomy: gated\n---\n' > "$B/projects/p/project.md"
task() { printf -- '---\ntype: Task\nkind: build\nstatus: %s\npr: ["%s"]\n---\n' "$1" "$URL" > "$T"; }
task in-review
cfg() { printf '{ "reviewers": { "example-org/example-repo": %s } }\n' "$1" > "$B/instance.config.json"; }
cfg '{ "login": "dave-bot", "trigger": "@dave-bot review" }'
printf '/%s\n/%s/\n' "$AB_STATE_DIR" "$AB_TICK_START" > "$B/.gitignore"
GIT -C "$B" init -q && GIT -C "$B" add -A && GIT -C "$B" commit -qm init || exit 2

GHDIR="$TMP/gh"; BIN="$TMP/bin"; mkdir -p "$GHDIR" "$BIN"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" | cut -c1-30 >> "$GHDIR/calls"
printf '%s\n' "$*" | grep -o 'comments([^)]*)' >> "$GHDIR/window"
f="."; while [ $# -gt 0 ]; do case "$1" in --jq) f="$2"; shift 2 ;; *) shift ;; esac; done
jq -r "$f" "$GHDIR/pr"
EOS
chmod +x "$BIN/gh"
E0="$(jq -n '"2026-12-05T10:00:00Z" | fromdateiso8601')"
iso() { jq -nr --argjson m "$1" "$E0 + \$m * 60 | todate"; }
pr() { # <state> <comment id> <comment minutes after E0> [review login] [review minutes | null]
  local rev='{"totalCount":0,"nodes":[]}' at=null
  [ "${5:-null}" = null ] || at="\"$(iso "$5")\""
  [ -n "${4:-}" ] && rev="{\"totalCount\":1,\"nodes\":[{\"id\":\"R1\",\"state\":\"COMMENTED\",\"submittedAt\":$at,\"author\":{\"login\":\"$4\"}}]}"
  printf '{"data":{"repository":{"pullRequest":{"state":"%s","headRefOid":"abc1234","reviewDecision":null,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewThreads":{"totalCount":0,"nodes":[]},"reviews":%s,"comments":{"nodes":[{"id":"%s","author":{"login":"alice"},"createdAt":"%s"}]},"commits":{"nodes":[{"commit":{"committedDate":"%s","statusCheckRollup":null}}]}}}}}\n' \
    "$1" "$rev" "$2" "$(iso "$3")" "$(iso -5)" > "$GHDIR/pr"
}
cm() { # <id> <login> <minutes after E0> <body> [typename] -> one comment node
  jq -cn --arg i "$1" --arg l "$2" --arg at "$(iso "$3")" --arg b "$4" --arg t "${5:-User}" \
    '{id: $i, author: {login: $l, __typename: $t}, body: $b, createdAt: $at}'
}
prk() { # <comment node>... -> an OPEN PR with exactly these comments, oldest first
  local ks; ks="$(printf '%s\n' "$@" | jq -cs .)"; pr OPEN X 0
  jq -c --argjson k "$ks" '.data.repository.pullRequest.comments.nodes = $k' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"
}
at() { NOW=$((E0 + $1 * 60)); }
run() { PATH="$BIN:$PATH" GHDIR="$GHDIR" TICK_DELTA_NOW="$NOW" bash "$TD" "$@" --instance "$B" 2>&1; }
fresh() { rm -rf "${B:?}/$AB_TICK_START"; }
waits() { fresh; run digest | grep '^wait-expired ' | tr '\n' ';'; }
rc() { run "$@" >/dev/null; echo $?; }

echo "== criterion 2: past the wait with no review by the entry's login =="
pr OPEN C1 0; at 61
ok "a held PR past its wait prints one wait-expired line" "$(waits)" "wait-expired $URL C1;"
: > "$GHDIR/calls"; fresh; run check >/dev/null
ok "…from one gh call for the PR (D16)" "$(grep -c '^api graphql' "$GHDIR/calls")" 1
ok "…kept beside the pr lines under AB_TICK_START" "$(grep -c '^wait-expired ' "$B/$AB_TICK_START/pr")" 1
ok "…and never in heads" "$(grep -c 'wait' "$B/$AB_TICK_START/heads")" 0
ok "…the pr line carries no comment or review time" \
   "$(grep '^pr ' "$B/$AB_TICK_START/pr" | grep -oE 'comments=[^ ]+ status=.*')" "comments=C1:alice status=[]"
at 60; ok "exactly reviewerWaitMinutes old is expired" "$(waits)" "wait-expired $URL C1;"
pr OPEN C1 0 alice 30; at 61
ok "a review by another author after it still prints it" "$(waits)" "wait-expired $URL C1;"
pr OPEN C1 10 dave-bot 5; at 71
ok "a review by the login before the comment still prints it" "$(waits)" "wait-expired $URL C1;"
pr OPEN C1 0 dave-bot null; at 61
ok "a null submittedAt is no review" "$(waits)" "wait-expired $URL C1;"

echo "== criterion 3: no line =="
pr OPEN C1 0; at 59; ok "inside the wait" "$(waits)" ""
pr OPEN C1 0 dave-bot 30; at 61; ok "after a review by the entry's login" "$(waits)" ""
pr OPEN C1 0 Dave-Bot 30; ok "…matched case-insensitively" "$(waits)" ""
pr MERGED C1 0; ok "a PR that is not OPEN" "$(waits)" ""
pr OPEN C1 0; task in-progress; ok "a task that is not in-review" "$(waits)" ""
task in-review
cfg '"qa"'; ok "a qa entry" "$(waits)" ""
printf '{ "reviewers": { "example-org/other": "qa" } }\n' > "$B/instance.config.json"
ok "a repo with no entry" "$(waits)" ""
printf '{}\n' > "$B/instance.config.json"; ok "a config with no reviewers key" "$(waits)" ""
cfg '{ "login": "dave-bot" }'; fresh
ok "a malformed entry (resolver exit 2) makes check exit 2" "$(rc check)" 2
cfg '{ "login": "dave-bot", "trigger": "@dave-bot review" }'
pr OPEN C2 50; at 61; ok "a later comment inside its wait prints nothing" "$(waits)" ""
at 110; ok "…then a line with its id once its own wait passes" "$(waits)" "wait-expired $URL C2;"

echo "== criterion 4: once per crossing =="
pr OPEN C1 0; at 30; fresh; run digest >/dev/null; run record >/dev/null
ok "a record inside the wait, then check inside it, is IDLE" "$(rc check)" 0
at 61; fresh
ok "with only time moving, the first check past it is a DELTA" "$(rc check)" 1
fresh; ok "…naming the PR" "$(run check | grep -cE "now: +wait-expired $URL C1$")" 1
fresh; run digest >/dev/null; run record >/dev/null; fresh
ok "after record, the next check is IDLE" "$(rc check)" 0
at 200; fresh; ok "…and stays IDLE as time moves on" "$(rc check)" 0

echo "== criterion 5: record keeps the first read's lines =="
pr OPEN C3 0; at 30; fresh; run digest >/dev/null; run record >/dev/null
at 30; fresh; run digest >/dev/null; at 61; run record >/dev/null
ok "first read inside, clock past, record: none recorded" "$(grep -c '^wait-expired ' "$B/$AB_STATE_DIR")" 0
fresh; ok "…so the next check is a DELTA" "$(rc check)" 1
fresh; ok "digest prints the same wait-expired line" "$(run digest | grep -c "^wait-expired $URL C3\$")" 1
run record >/dev/null
ok "record from a first read past the wait keeps its line" "$(grep -c "^wait-expired $URL C3\$" "$B/$AB_STATE_DIR")" 1

TRIG='@dave-bot review'
H1="$(cm H1 alice 0 'please look')"; T1="$(cm T1 owner 10 "$TRIG")"
base() { prk "$@"; at 20; fresh; run digest >/dev/null; run record >/dev/null; }
cmts() { fresh; run digest >/dev/null; grep '^pr ' "$B/$AB_TICK_START/pr" | grep -oE 'comments=[^ ]+'; }

echo "== trigger-only: check stays IDLE inside the wait =="
prk "$H1"; at 20; fresh; run digest >/dev/null; prk "$H1" "$T1"; run record >/dev/null; fresh
ok "read, trigger, record, check is IDLE" "$(rc check)" 0
prk; fresh; run digest >/dev/null; prk "$T1"; run record >/dev/null; fresh
ok "…with no comment before the trigger" "$(rc check)" 0
base "$H1"; prk "$H1" "$T1"; fresh; ok "record, then trigger, check is IDLE" "$(rc check)" 0
prk "$H1" "$(cm T1 owner 10 "  $TRIG"$'\n')"; fresh; ok "…a trigger with surrounding whitespace" "$(rc check)" 0
QT='@dave-bot review "now" \(x)'
cfg "$(jq -cn --arg t "$QT" '{login: "dave-bot", trigger: $t}')"
base "$H1"; prk "$H1" "$(cm T1 owner 10 "$QT")"; fresh
ok "a trigger text containing a quote is IDLE" "$(rc check)" 0
prk "$H1" "$(cm T1 owner 10 'other')"; fresh; ok "…and another comment there is a DELTA" "$(rc check)" 1
cfg '{ "login": "dave-bot", "trigger": "@dave-bot review" }'

echo "== guards: check is a DELTA =="
for g in "a reviewer reply|$(cm C2 dave-bot 10 'LGTM')" \
         "a non-trigger comment by the owner's login|$(cm C2 owner 10 'thanks')" \
         "a comment quoting the trigger|$(cm C2 owner 10 "> $TRIG"$'\n''why?')" \
         "a comment extending the trigger|$(cm C2 owner 10 "$TRIG please")" \
         "the trigger text by a Bot author|$(cm C2 coderabbitai 10 "$TRIG" Bot)" \
         "the trigger text by the reviewer login|$(cm C2 Dave-Bot 10 "$TRIG")"; do
  base "$H1"; prk "$H1" "${g#*|}"; fresh; ok "${g%%|*}" "$(rc check)" 1
done
base "$H1"; prk "$H1" "$(cm H2 alice 5 'one more')" "$T1"; fresh
ok "a human comment followed by the trigger" "$(rc check)" 1
ok "…which the comments field names" "$(cmts)" "comments=H2:alice"

echo "== wait crossing on a trigger-only PR =="
prk "$(cm H0 alice -100 'old')" "$(cm T1 owner 0 "$TRIG")"; at 30; fresh; run digest >/dev/null; run record >/dev/null
at 61; fresh; ok "past the wait, check is a DELTA" "$(rc check)" 1
fresh; ok "…with exactly one wait-expired line, the trigger's id" "$(run check | grep -c "wait-expired $URL")/$(run check | grep -cE "wait-expired $URL T1\$")" "1/1"
fresh; run digest >/dev/null; run record >/dev/null; fresh; ok "…then record, and check is IDLE" "$(rc check)" 0

echo "== match rule, window, baseline =="
prk "$H1" "$T1"; ok "the fingerprint records id and login only" "$(cmts)" "comments=H1:alice"
ok "…never a body" "$(grep -c -e 'please look' -e 'dave-bot review' "$B/$AB_TICK_START/pr" "$B/$AB_STATE_DIR" | awk -F: '{s+=$2} END{print s}')" 0
cfg '"qa"'; ok "a repo with a qa entry fingerprints the newest comment" "$(cmts)" "comments=T1:owner"
printf '{}\n' > "$B/instance.config.json"; ok "…and so does one with no reviewers key" "$(cmts)" "comments=T1:owner"
cfg '{ "login": "dave-bot", "trigger": "@dave-bot review" }'
: > "$GHDIR/window"; cmts >/dev/null; ok "the query reads the last 20 comments" "$(sort -u "$GHDIR/window")" "comments(last:20)"
ts=(); for i in $(seq 1 19); do ts+=("$(cm "T$i" owner "$i" "$TRIG")"); done
prk "$H1" "${ts[@]}"; ok "the newest non-trigger behind 19 triggers" "$(cmts)" "comments=H1:alice"
prk "${ts[@]}" "$(cm T20 owner 20 "$TRIG")"; ok "all 20 triggers: the oldest trigger's id" "$(cmts)" "comments=T1:owner"
prk "$H1" '{"author":{"login":"x","__typename":"User"},"body":"b","createdAt":"2026-12-05T10:00:00Z"}' "$T1"; fresh
ok "a comment with no id anywhere in the window is exit 2" "$(rc check)" 2

echo "== the wait starts at the newest exact trigger, own ones included =="
cmo() { cm "$1" "$3" "$4" "$5" | jq -c --argjson d "$2" '. + {databaseId: $d}'; }
own() { run own projects/p/tasks/t1.md "$URL#issuecomment-$1" >/dev/null; }
B1="$(cm B1 coderabbitai 0 'summary' Bot)"; O1="$(cmo O1 7001 owner 42 "$TRIG")"
rm -rf "${B:?}/$AB_OWN_COMMENTS"; prk "$B1" "$O1"; own 7001; at 61
ok "(a) loopd#734: own trigger at +42m, no line at +61m" "$(waits)" ""
ok "…and the own trigger stays out of comments=" "$(cmts)" "comments=B1:coderabbitai"
fresh; run digest >/dev/null; run record >/dev/null
at 101; fresh; ok "…IDLE at +101m" "$(rc check)" 0
at 103; fresh; ok "…a DELTA at +103m" "$(rc check)" 1
fresh; ok "…naming the trigger's id" "$(run check | grep -cE "now: +wait-expired $URL O1$")" 1
rm -rf "${B:?}/$AB_OWN_COMMENTS"; prk "$B1"; at 61; fresh; run digest >/dev/null
prk "$B1" "$(cmo O2 7002 owner 61 "$TRIG")"; own 7002; run record >/dev/null
ok "(a) a first read with a line, then a trigger: recorded" "$(grep -c "^wait-expired $URL B1\$" "$B/$AB_STATE_DIR")" 1
at 62; fresh; ok "…the line vanishes: one DELTA" "$(rc check)" 1
fresh; run digest >/dev/null; run record >/dev/null; at 63; fresh; ok "…then IDLE" "$(rc check)" 0
rm -rf "${B:?}/$AB_OWN_COMMENTS"; prk "$B1" "$(cmo O3 7003 owner 42 'agreed')"; own 7003; at 61
ok "an own non-trigger comment: the wait falls back to B1" "$(waits)" "wait-expired $URL B1;"
rm -rf "${B:?}/$AB_OWN_COMMENTS"
prk "$H1" "$T1" "$(cm T2 owner 40 "$TRIG")"; at 61
ok "(b) two exact triggers at one head: none from the older" "$(waits)" ""
at 101; ok "…the wait starts at the newer" "$(waits)" "wait-expired $URL T2;"
prk "$(cm T0 owner 0 "$TRIG")" "$(cm P1 alice 30 '@dave-bot please review')"
jq -c --arg h "$(iso 20)" '.data.repository.pullRequest.commits.nodes[0].commit.committedDate = $h' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"
at 61; ok "(c) exact trigger at an old head, paraphrase at the new: from the exact" "$(waits)" "wait-expired $URL T0;"

echo "== a reviewers list: each reviewer waits its own waitMinutes =="
if "$S/loopd-python" --no-write >/dev/null 2>&1; then
  cfg '[{ "login": "example-bot[bot]", "trigger": "@example-bot review", "waitMinutes": 10 },
        { "login": "example-user-008", "trigger": "@example-user-008 review", "waitMinutes": 60 }]'
  prk "$(cm TB owner 0 '@example-bot review')" "$(cm TU owner 0 '@example-user-008 review')"
  at 30; ok "waits 10 and 60 at minute 30: only the first expires" "$(waits)" "wait-expired $URL TB;"
  at 61; ok "…both at minute 61" "$(waits)" "wait-expired $URL TB;wait-expired $URL TU;"
  cfg '{ "login": "example-bot[bot]", "trigger": "slack:#pr-reviews", "waitMinutes": 10 }'
  prk "$(cm TS owner 0 '<!-- loopd:slack-trigger #pr-reviews -->')" "$(cm TX owner 5 'slack:#pr-reviews')"
  at 9; ok "a slack: trigger waits from slack-trigger.sh's marker: not yet at minute 9" "$(waits)" ""
  at 11; ok "…expired at minute 11, from the marker and no other comment" "$(waits)" "wait-expired $URL TS;"

  echo "== requiredReviewers: one clock from the PR's last ready-for-review, else createdAt =="
  rq() { printf '{ "requiredReviewers": ["%s"], "core": {"forge": "%s"} }\n' "$1" "$2" > "$B/instance.config.json"; }
  opened() { # <created minutes> [review login] [review minutes] [body]
    pr OPEN C1 200
    jq -c --arg c "$(iso "$1")" --arg l "${2:-}" --arg t "$(iso "${3:-0}")" --arg b "${4-Looks fine.}" '.data.repository.pullRequest |= (.createdAt = $c | .ready.nodes = []
      | .reviewed.nodes = (if $l == "" then [] else [{state: "COMMENTED", submittedAt: $t, body: $b, author: {login: $l}}] end))' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"
  }
  rq Dave-Bot off; opened 0
  at 59; ok "inside reviewerWaitMinutes of createdAt: no line" "$(waits)" ""
  at 60; ok "at the crossing: one line naming the login" "$(waits)" "wait-expired $URL required:dave-bot;"
  at 30; fresh; run digest >/dev/null; run record >/dev/null; at 61; fresh; ok "…the crossing is a DELTA" "$(rc check)" 1
  fresh; run digest >/dev/null; run record >/dev/null; at 500; fresh; ok "…once: IDLE after the record" "$(rc check)" 0
  opened 0 coderabbitai 5; ok "another login's review does not stop it" "$(waits)" "wait-expired $URL required:dave-bot;"
  opened 0 'dave-bot[bot]' 5 ""; ok "…nor an empty COMMENTED object of its own" "$(waits)" "wait-expired $URL required:dave-bot;"
  opened 0 'dave-bot[bot]' 5; ok "its own review does" "$(waits)" ""
  ready() { jq -c --arg r "$(iso "$1")" '.data.repository.pullRequest.ready.nodes = [{createdAt: $r}]' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"; }
  opened 0; ready 120; at 121; ok "drafted two waits ago, readied now: no line" "$(waits)" ""
  at 180; ok "…one line once its own wait passes" "$(waits)" "wait-expired $URL required:dave-bot;"
  opened 0 dave-bot 5; ready 120; at 500; ok "…none when the login reviewed the draft" "$(waits)" ""
  opened 0; jq -c 'del(.data.repository.pullRequest.ready)' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"; fresh
  ok "no readable timeline is exit 2" "$(rc check)" 2
  opened 0
  jq -c 'del(.data.repository.pullRequest.createdAt)' "$GHDIR/pr" > "$GHDIR/pr.t" && mv "$GHDIR/pr.t" "$GHDIR/pr"; fresh
  ok "no createdAt is exit 2, never silence" "$(rc check)" 2
  printf '{ "requiredReviewers": "x" }\n' > "$B/instance.config.json"; fresh; ok "a malformed key is exit 2" "$(rc check)" 2
  cfg '{ "login": "dave-bot", "trigger": "@dave-bot review" }'
elif [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  a reviewers list: no Python 3.15 — required in CI\n'; fail=$((fail+1))
else printf '  SKIP  a reviewers list: no Python 3.15 or newer\n'; fi

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
