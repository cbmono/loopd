#!/usr/bin/env bash
#
# tick-merge-mark.test.sh — a tick merge leaves one marker comment naming its tick id, a human
# merge none. hooks/tick-merge-mark.sh over a fixture bundle and a stub `gh`: the tick-lock
# session gate, no tick id, a second run, a retried and a twice-failed post, `--auto` and a
# read not MERGED; merge-marker.sh's read; tick-outcome.sh's attribution from the marker and
# report-clearance.sh checking only the quoted fragment. Reasoning: facts-from-code/task-007.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
HOOK="$REPO/plugin/hooks/tick-merge-mark.sh"
. "$SC/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickmergemark.XXXXXX")" || { echo "tick-merge-mark.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TMP/gh.calls"
case "${1:-} ${2:-}" in
  "api graphql")
    [ "${GHREAD:-ok}" = fail ] && exit 1
    n="$(grep -o 'p[0-9]*: repository' <<<"$*" | wc -l | tr -d ' ')"
    printf '{"data":{'
    for ((i = 0; i < n; i++)); do
      [ "$i" -gt 0 ] && printf ','
      printf '"p%d":{"pullRequest":{"state":"%s","headRefOid":"0123456789abcdef0123456789abcdef01234567","mergeCommit":null,"comments":{"nodes":[%s]}}}' "$i" "${GHSTATE:-MERGED}" "$(cat "$TMP/comments" 2>/dev/null)"
    done
    printf '}}\n' ;;
  "pr diff")
    [ "${GHDIFF:-ok}" = fail ] && exit 1
    printf 'plugin/data/x.tsv\n' ;;
  "pr comment")
    c="$(cat "$TMP/post.count" 2>/dev/null || echo 0)"; echo $((c + 1)) > "$TMP/post.count"
    [ "$c" -lt "${GHPOSTFAIL:-0}" ] && exit 1
    exit 0 ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
export TMP PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cfg"

TICK=tick-20261205T081500Z-ab12
SID=11111111-2222-3333-4444-555555555555
URL=https://github.com/o/r/pull/7
B="$TMP/bundle"; T="$B/projects/p/tasks/task-001-a.md"
mkdir -p "$B/.loopd" "$B/projects/p/tasks"
printf '{}\n' > "$B/instance.config.json"
lock() { printf 'acquired: 1\n%s' "${1:+claimant: $1
}" > "$B/$AB_LOCK"; [ -z "${2:-}" ] || printf 'session: %s\n' "$2" >> "$B/$AB_LOCK"; }
task() { printf -- '---\ntype: Task\ntitle: "t"\nstatus: in-review\npr: %s\n---\n# Context\n\nx\n\n# Notes\n\n* earlier note\n' "$URL" > "$T"; }
reset() { : > "$TMP/gh.calls"; rm -f "$TMP/post.count" "$TMP/comments"; task; lock "$TICK" "$SID"; }
MERGE="gh pr merge --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567 $URL"
run() { # <command> [session] [gh's stderr] — the hook's exit status; stderr in $TMP/err
  jq -nc --arg s "${2:-$SID}" --arg c "$1" --arg d "$B" --arg e "${3:-}" \
    '{hook_event_name:"PostToolUse",session_id:$s,tool_name:"Bash",tool_input:{command:$c},tool_response:{stdout:"",stderr:$e,interrupted:false},cwd:$d}' \
    | CLAUDE_PROJECT_DIR="$B" bash "$HOOK" >/dev/null 2>"$TMP/err"; echo $?
}
posts() { grep -c '^pr comment' "$TMP/gh.calls" | tr -d ' '; }
reads() { grep -c '^api graphql' "$TMP/gh.calls" | tr -d ' '; }
fails() { grep -c "merge marker failed $URL $TICK\$" "$T" | tr -d ' '; }
LINE="Merged by loopd tick: $TICK"

echo "== the marker text: one line, the tick id and nothing else internal =="
ok "merge-marker.sh line prints the fixed text" "$(bash "$SC/merge-marker.sh" line "$TICK")" "$LINE"
ok "…one line" "$(bash "$SC/merge-marker.sh" line "$TICK" | grep -c .)" 1
ok "…and refuses anything that is not a tick id (exit 1)" "$(bash "$SC/merge-marker.sh" line 'x y' >/dev/null 2>&1; echo $?)" 1

echo "== a tick merge leaves one marker; a human merge none =="
reset
ok "the tick's merge: exit 0" "$(run "$MERGE")" 0
ok "…one read, one post" "$(reads):$(posts)" "1:1"
ok "…the post is the marker naming this tick's id" "$(grep -c -- "^pr comment $URL --body $LINE\$" "$TMP/gh.calls")" 1
ok "…and no failure line" "$(fails)" 0
reset; ok "a merge in another session (the human's): exit 0" "$(run "$MERGE" 99999999-2222-3333-4444-555555555555)" 0
ok "…no read, no post" "$(reads):$(posts)" "0:0"
reset; ok "the tick's command after a human's merge (gh: already merged): exit 0" "$(run "$MERGE" "" "! Pull request o/r#7 was already merged")" 0
ok "…no marker, no failure line" "$(posts):$(fails)" "0:0"
reset; ok "…while gh's ordinary merge output still marks" "$(run "$MERGE" "" "✓ Squashed and merged pull request o/r#7"):$(posts)" "0:1"
reset; rm -f "$B/$AB_LOCK"; ok "no tick lock: no read, no post" "$(run "$MERGE"):$(reads):$(posts)" "0:0:0"
reset; lock "" "$SID"; ok "no tick id on the lock: no marker" "$(run "$MERGE"):$(reads):$(posts)" "0:0:0"
reset; lock "$TICK" "${SID:0:8}"; ok "a lock recording only a short session id: no marker" "$(run "$MERGE"):$(reads)" "0:0"
reset; ok "not the delegated shape (no --match-head-commit): nothing" "$(run "gh pr merge --squash $URL"):$(reads)" "0:0"
reset; ok "a PR view naming merge: nothing" "$(run "gh pr view $URL --json mergeable"):$(reads)" "0:0"
reset; printf '{"body":"%s"}' "$LINE" > "$TMP/comments.keep"
cp "$TMP/comments.keep" "$TMP/comments"; ok "a second run on the same PR adds nothing" "$(run "$MERGE"):$(reads):$(posts)" "0:1:0"
reset; out="$(jq -nc --arg c "$MERGE" '{session_id:"x",tool_input:{command:$c}}' | CLAUDE_PROJECT_DIR="$TMP" bash "$HOOK" 2>&1; echo "rc=$?")"
ok "outside a bundle: silent, exit 0" "$out" "rc=0"

echo "== the operand forms =="
reset; git -C "$B" init -q 2>/dev/null; git -C "$B" remote add origin git@github.com:o/r.git 2>/dev/null
ok "a bare number takes the repo from origin" "$(run "cd /tmp && gh pr merge 7 --squash --match-head-commit 0123456"):$(grep -c "^pr comment $URL " "$TMP/gh.calls")" "0:1"
reset; ok "--repo names the repo" "$(run "gh pr merge 7 --repo o/r --squash --body 'a b; c' --match-head-commit 0123456"):$(grep -c "^pr comment $URL " "$TMP/gh.calls")" "0:1"

echo "== no next-tick retry: the hook retries once itself =="
reset; ok "a first post fails, the retry lands: exit 0" "$(GHPOSTFAIL=1 run "$MERGE")" 0
ok "…two posts, no failure line" "$(posts):$(fails)" "2:0"
reset; ok "both posts fail: exit 1" "$(GHPOSTFAIL=2 run "$MERGE")" 1
ok "…two posts, one '# Notes' line naming the PR and the tick" "$(posts):$(fails)" "2:1"
ok "…written under # Notes, after its last line" "$(awk '/^# Notes/{n=1;next} n' "$T" | grep -c .)" 2
GHPOSTFAIL=9 run "$MERGE" >/dev/null; ok "…a rerun adds no second line" "$(fails)" 1
reset; ok "an --auto merge: exit 1, no post" "$(run "${MERGE/--squash/--squash --auto}"):$(posts)" "1:0"
ok "…the failure line instead of a marker" "$(fails)" 1
reset; ok "a post-merge read not yet MERGED: exit 1, no post" "$(GHSTATE=OPEN run "$MERGE"):$(posts)" "1:0"
ok "…the failure line" "$(fails)" 1
reset; ok "a failed post-merge read: exit 1, the failure line" "$(GHREAD=fail run "$MERGE"):$(posts):$(fails)" "1:0:1"
reset; ok "MERGED at another head than the pinned one: exit 1, no post" "$(run "${MERGE/0123456789abcdef/fedcba9876543210}"):$(posts):$(fails)" "1:0:1"
reset; rm -f "$T"; ok "a PR no task names: exit 1, no read, no post" "$(run "$MERGE"):$(reads):$(posts)" "1:0:0"

echo "== a loop merge of a gate-file PR: one # Notes line and one mark; any other merge neither =="
HEAD40=0123456789abcdef0123456789abcdef01234567
GM="$B/$AB_GATE_MERGES/o_r_7"
gnotes() { grep -c "loop merged gate-file PR $URL at $HEAD40\$" "$T" | tr -d ' '; }
gmark() { [ -e "$GM" ] && echo mark || echo none; }
greset() { reset; rm -rf "${B:?}/$AB_GATE_MERGES" "${B:?}/$AB_RECEIPTS"; }
gmarked() { bash "$SC/clearance-receipt.sh" record required-checks.sh --gate-files plugin/scripts/step4-hold.sh --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"; }
greset; bash "$SC/clearance-receipt.sh" record required-checks.sh --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"
ok "the tick's merge, a receipt with no gate mark: marker only" "$(run "$MERGE"):$(posts):$(gnotes):$(gmark)" "0:1:0:none"
greset; gmarked
ok "the tick's merge, a gate-marked receipt: exit 0, the marker posted" "$(run "$MERGE"):$(posts)" "0:1"
ok "…one # Notes line naming the PR and the head" "$(gnotes)" 1
ok "…one mark: the PR, the head, this plugin's version, its critical class" "$(cat "$GM" 2>/dev/null)" "$URL	$HEAD40	$(head -n1 "$REPO/plugin/VERSION")	availability"
ok "…in a directory that ignores itself" "$(cat "$B/$AB_GATE_MERGES/.gitignore" 2>/dev/null)" '*'
cp "$TMP/comments.keep" "$TMP/comments"; run "$MERGE" >/dev/null
ok "…a rerun adds no second line" "$(gnotes)" 1
greset; gmarked
ok "the human's merge of the same PR (another session): neither" \
   "$(run "$MERGE" 99999999-2222-3333-4444-555555555555):$(gnotes):$(gmark)" "0:0:none"
greset; gmarked
ok "a marked PR the read does not say MERGED: neither" "$(GHSTATE=OPEN run "$MERGE"):$(gnotes):$(gmark)" "1:0:none"
greset; gmarked; mkdir -p "$B/$AB_GATE_MERGES"; printf '%s\tabc\t0.0.1\n' "${URL%7}3" > "$B/$AB_GATE_MERGES/o_r_3"
run "$MERGE" >/dev/null
ok "a mark an earlier version wrote is dropped when the next is written" "$(ls "$B/$AB_GATE_MERGES" | tr '\n' ' ')" "o_r_7 "

echo "== the mark's class field: never empty, and signed stays a field of its own (lib/gate-mark.sh) =="
. "$SC/lib/gate-mark.sh"
gmread() { gm_read "$GM" && printf '%s|%s' "$GM_CLASS" "$GM_SIGNED"; }
greset; gmarked; run "$MERGE" >/dev/null
ok "unsigned critical: the class reads as the class, signed empty" "$(gmread)" "availability|"
gm_read "$GM"; gm_write "$GM" "$GM_URL" "$GM_HEAD" "$GM_VER" "$GM_CLASS" "signed-by example-user-007 2026-12-15T00:00:00Z"
ok "signed critical: class in field 4, the sign-off in field 5" "$(gmread):$(cut -f4 "$GM")" "availability|signed-by example-user-007 2026-12-15T00:00:00Z:availability"
greset; bash "$SC/clearance-receipt.sh" record required-checks.sh --gate-files plugin/data/verbs.tsv --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"
run "$MERGE" >/dev/null
ok "non-critical: a mark whose class is -, and the # Notes line still written" "$(cut -f4 "$GM" 2>/dev/null):$(gmread):$(gnotes)" "-:-|:1"
greset; mkdir -p "$B/$AB_GATE_MERGES"; printf '%s\t%s\t1.0.0\n' "$URL" "$HEAD40" > "$GM"
ok "a mark an older writer left (no class): reads unknown" "$(gmread)" "unknown|"
greset; gmarked; printf '{"criticalClasses":{"spend":["*.tsv"]}}\n' > "$B/instance.config.json"
GHDIFF=fail run "$MERGE" >/dev/null
ok "a config class with the PR's paths unread: unknown joins the class" "$(cut -f4 "$GM" 2>/dev/null)" "availability,unknown"
greset; gmarked; printf '{"criticalClasses":{"spend":["*.tsv"]}}\n' > "$B/instance.config.json"; run "$MERGE" >/dev/null
ok "…read, a non-gate path the config class matches adds it" "$(cut -f4 "$GM" 2>/dev/null)" "availability,spend"
printf '{}\n' > "$B/instance.config.json"

echo "== the merge note carries the required verdict the gate recorded at the head =="
verdict() { bash "$SC/clearance-receipt.sh" record review-next.sh --verdict "review:$1" --by "$2" --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"; }
vnotes() { grep -c "loop merged PR $URL at $HEAD40 $1\$" "$T" | tr -d ' '; }
greset; bash "$SC/clearance-receipt.sh" record required-checks.sh --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"; verdict 6399849006 example-user-008
ok "a verdict line, no gate mark: one note naming it" "$(run "$MERGE"):$(vnotes 'verdict=review:6399849006 by=example-user-008')" "0:1"
greset; gmarked; verdict 11 example-user-008; verdict 12 example-user-007; run "$MERGE" >/dev/null
ok "a gate-file merge: its one note ends with both verdicts" \
   "$(grep -c "loop merged gate-file PR $URL at $HEAD40 verdict=review:11 by=example-user-008 verdict=review:12 by=example-user-007\$" "$T")" 1
greset; bash "$SC/clearance-receipt.sh" record required-checks.sh --bundle "$B" --repo o/r --pr 7 --head "$HEAD40"; verdict 13 example-user-008
GHSTATE=OPEN run "$MERGE" >/dev/null
ok "…not MERGED: no verdict note" "$(grep -c 'loop merged PR' "$T")" 0

echo "== merge-marker.sh read =="
printf '{"body":"%s"}' "$LINE" > "$TMP/comments"
ok "a marker comment reads as its tick id" "$(bash "$SC/merge-marker.sh" read "$URL" 2>/dev/null)" "$URL MERGED 0123456789abcdef0123456789abcdef01234567 $TICK"
printf '{"body":"quoting: %s"}' "$LINE" > "$TMP/comments"
ok "a comment that only quotes the marker is none" "$(bash "$SC/merge-marker.sh" read "$URL" 2>/dev/null)" "$URL MERGED 0123456789abcdef0123456789abcdef01234567 -"
ok "a URL off github.com is unknown (exit 2)" "$(bash "$SC/merge-marker.sh" read https://example.com/o/r/pull/7 >/dev/null 2>&1; echo $?)" 2

echo "== tick-outcome.sh: the merge is the tick's only with its marker =="
TS=2026-12-05T08:15:00Z
O="$TMP/ob"; mkdir -p "$O/.loopd" "$O/projects/p/tasks"
printf '{}\n' > "$O/instance.config.json"
printf '/.loopd/.tick-start/\n/.loopd/.tick-lock\n' > "$O/.gitignore"
printf '# Log\n\n* TICK %s by me open: x\n' "$TS" > "$O/.loopd/log.md"
OT="$O/projects/p/tasks/task-001-a.md"
printf -- '---\ntype: Task\ntitle: "t"\nstatus: in-review\npr: %s\n---\n# Notes\n' "$URL" > "$OT"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
{ git -C "$O" init -q && git -C "$O" add -A && git -C "$O" commit -qm init; } >/dev/null 2>&1
bash "$SC/tick-delta.sh" digest --instance "$O" >/dev/null 2>&1
sed -i.bak 's/^status: .*/status: done/' "$OT" && rm -f "$OT.bak"
printf 'claimant: %s\n' "$TICK" > "$O/$AB_LOCK"
outcome() { bash "$SC/tick-outcome.sh" --instance "$O" --tick "$TS" 2>/dev/null | grep -o 'merged=.* refined'; }
printf '{"body":"%s"}' "$LINE" > "$TMP/comments"
ok "this tick's marker ⇒ the tick's merge" "$(outcome)" "merged=1 (tick 1, attribution unknown 0) refined"
printf '{"body":"Merged by loopd tick: tick-20261204T000000Z-zz99"}' > "$TMP/comments"
ok "another tick's marker ⇒ attribution unknown" "$(outcome)" "merged=1 (tick 0, attribution unknown 1) refined"
rm -f "$TMP/comments"; ok "no marker ⇒ attribution unknown, never human" "$(outcome)" "merged=1 (tick 0, attribution unknown 1) refined"
printf '{"body":"%s"}' "$LINE" > "$TMP/comments"; : > "$TMP/gh.calls"; outcome >/dev/null
ok "…one extra read beside pr-states.sh's" "$(reads)" 2
rm -f "$O/$AB_LOCK"; : > "$TMP/gh.calls"
ok "no tick id ⇒ attribution unknown, no marker read" "$(outcome):$(reads)" "merged=1 (tick 0, attribution unknown 1) refined:1"
printf 'claimant: %s\n' "$TICK" > "$O/$AB_LOCK"; outcome >/dev/null
bash "$SC/tick-delta.sh" record --instance "$O" --close "merged one" --tick "$TS" >/dev/null 2>&1
ok "record --close appends the attributed fragment" "$(grep -c 'merged=1 (tick 1, attribution unknown 0) refined=0' "$O/.loopd/log.md")" 1

echo "== report-clearance.sh checks the quoted fragment, never prose =="
FRAG="dispatched=0 done=1 [p/task-001] cancelled=0 merged=1 (tick 1, attribution unknown 0) refined=0"
printf '%s\n' "$FRAG" > "$TMP/ref"
gate() { { sed "1s/^.*\$/${1:-&}/" "$REPO/tests/fixtures/report-clearance/clean.md"; printf 'OUTCOME: %s\n' "$2"; } > "$TMP/body.md"
         bash "$SC/report-clearance.sh" --body-file "$TMP/body.md" --outcome-file "$TMP/ref" | sed -n 's/^REFUSED \([a-z]*\):.*/\1/p' | tr '\n' ' '; }
ok "the attributed fragment quoted unchanged clears" "$(gate "" "$FRAG")" ""
ok "an edited attribution is refused" "$(gate "" "${FRAG/tick 1, attribution unknown 0/tick 0, attribution unknown 1}")" "outcome "
ok "prose calling it a human merge is not gated" "$(gate 'Tick 41 dispatched two tasks; the owner merged one by hand.' "$FRAG")" ""

echo
echo "tick-merge-mark.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
