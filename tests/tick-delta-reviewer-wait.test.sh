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
printf 'type: Project\nstatus: active\nautonomy: gated\n' > "$B/projects/p/project.md"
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

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
