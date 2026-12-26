#!/usr/bin/env bash
#
# review-next.test.sh — plugin/scripts/review-next.sh, the one decision the tick takes on an
# in-review PR: its table row by row (--decide), then three live ticks through a gh stub
# (a real refusal dispatches QA, the record holds a second tick, the verdict ends it).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-next.sh"
FIXTURES="$REPO/tests/fixtures/reviewer"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-next.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
d() { "$SCRIPT" --decide thr=0 "$@" 2>/dev/null; }
# Defaults: coderabbitRounds 1, qaRounds 1, no rounds yet, no QA record, 0 open threads.
base="crr=1 qar=1 crd=0 qad=0 qlast=none qhead=no qrec=no"

echo "== every review-clearance exit, at the defaults =="
# shellcheck disable=SC2086
{
ok "exit 0 -> merge path"                          "$(d rc=0 $base)" merge-path
ok "exit 1 placeholder -> hold"                    "$(d rc=1 class=placeholder $base)" hold
ok "exit 1 real refusal -> dispatch QA"            "$(d rc=1 class=declined $base)" dispatch-qa
ok "exit 2 -> hold"                                "$(d rc=2 $base)" hold
ok "exit 3 -> hold"                                "$(d rc=3 $base)" hold
ok "exit 4 -> request a review at the head"        "$(d rc=4 $base)" request-review
ok "exit 5 (terminal) -> dispatch QA"              "$(d rc=5 class=declined $base)" dispatch-qa
ok "exit 6 -> implementer round, never a merge"    "$(d rc=6 $base)" implementer-round
ok "…also at coderabbitRounds"                       "$(d rc=6 crr=1 qar=1 crd=1 qad=0)" implementer-round
ok "exit 7 -> rebase round"                        "$(d rc=7 $base)" rebase-round
ok "exit 8 -> request a review at the head"        "$(d rc=8 $base)" request-review
ok "exit 4 at coderabbitRounds -> merge path (no re-review)" "$(d rc=4 crr=1 qar=1 crd=1 qad=0)" merge-path

echo "== QA triggers =="
ok "coderabbitRounds 0, qaRounds 1, exit 8 -> dispatch QA (8 never consulted)" "$(d rc=8 crr=0 qar=1 crd=0 qad=0)" dispatch-qa
ok "coderabbitRounds 0, qaRounds 1, exit 3 -> dispatch QA (3 never consulted)" "$(d rc=3 crr=0 qar=1 crd=0 qad=0)" dispatch-qa
ok "coderabbitRounds 2, round 1 done, then a rate limit -> dispatch QA" "$(d rc=1 class=declined crr=2 qar=1 crd=1 qad=0)" dispatch-qa
ok "coderabbitRounds 2, round 1 done, then out of credits -> dispatch QA" "$(d rc=5 class=declined crr=2 qar=1 crd=1 qad=0)" dispatch-qa

echo "== not triggers: nothing here dispatches QA =="
ok "placeholder -> hold"                           "$(d rc=1 class=placeholder $base)" hold
ok "exit 3 -> hold"                                "$(d rc=3 $base)" hold
ok "exit 8 -> request a review"                    "$(d rc=8 $base)" request-review
ok "coderabbitRounds 2, round 1 done, placeholder -> hold" "$(d rc=1 class=placeholder crr=2 qar=1 crd=1 qad=0)" hold

echo "== no QA after CodeRabbit finished its rounds =="
ok "coderabbitRounds 1 done, then a rate limit -> merge path, no QA" "$(d rc=1 class=declined crr=1 qar=1 crd=1 qad=0)" merge-path
ok "coderabbitRounds 2 done, then out of credits -> merge path, no QA" "$(d rc=5 class=declined crr=2 qar=1 crd=2 qad=0)" merge-path
ok "coderabbitRounds 1 done, exit 8 -> merge path, no QA" "$(d rc=8 crr=1 qar=1 crd=1 qad=0)" merge-path
ok "coderabbitRounds 1 done, placeholder -> hold"     "$(d rc=1 class=placeholder crr=1 qar=1 crd=1 qad=0)" hold

echo "== idempotent: a QA in flight at the head holds =="
ok "record at the head, no verdict yet -> hold"    "$(d rc=1 class=declined crr=1 qar=1 crd=0 qad=0 qrec=yes)" hold
ok "…also when coderabbitRounds is 0"              "$(d rc=8 crr=0 qar=1 crd=0 qad=0 qrec=yes)" hold
ok "record at the head, round 1 failed earlier -> hold" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=no qrec=yes)" hold

echo "== a QA session ended with no verdict at the head: one more dispatch, then hold (D158, D185) =="
dw() { "$SCRIPT" --decide thr=0 "$@" 2>&1 >/dev/null; }
ok "single: the session gone -> dispatch QA once"   "$(d rc=1 class=declined crr=1 qar=1 crd=0 qad=0 qrec=gone)" dispatch-qa
ok "…exit 4 under coderabbitRounds -> dispatch QA, not request-review" "$(d rc=4 crr=1 qar=1 crd=0 qad=0 qrec=gone)" dispatch-qa
ok "…round 1 failed earlier, its fix gone too -> dispatch QA" "$(d rc=8 crr=0 qar=2 crd=0 qad=1 qlast=fail qrec=gone)" dispatch-qa
ok "…a verdict at the head still decides"           "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=pass qhead=yes qrec=gone)" merge-path
ok "single: a second gone session -> hold"          "$(d rc=1 class=declined crr=1 qar=1 crd=0 qad=0 qrec=spent)" hold
ok "…naming it"                                     "$(dw rc=4 crr=1 qar=1 crd=0 qad=0 qrec=spent)" \
   "review-next: a second qa-reviewer session at this head ended with no verdict: hold for the human"
L="rc=3 crr=1 qar=1 crd=0 qad=0 rk=list rv=a:3:spent rv=b:0:no"
ok "replaced(): a listed reviewer spent, the QA session gone -> dispatch QA" "$(d $L qrec=gone)" dispatch-qa
ok "…a second gone session -> hold"                 "$(d $L qrec=spent)" hold
ok "…a live session -> hold"                        "$(d $L qrec=yes)" hold
F="rc=3 crr=0 qar=1 crd=0 qad=0 rk=list mode=first rv=a:3:expired rv=b:3:unrunnable"
ok "first mode: every reviewer passed, the QA session gone -> dispatch QA" "$(d $F qrec=gone)" dispatch-qa
ok "…a second gone session -> hold"                 "$(d $F qrec=spent)" hold
ok "qrec outside yes|no|gone|spent -> hold, exit 2" "$("$SCRIPT" --decide rc=1 crr=1 qar=1 crd=0 qad=0 qrec=dead 2>/dev/null; echo "rc=$?")" "hold
rc=2"

echo "== QA rounds =="
ok "round 1 PASS at the head -> merge path (stop)" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=pass qhead=yes qrec=yes)" merge-path
ok "round 1 PASS, a commit after it -> merge path, no round 2" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=pass qhead=no)" merge-path
ok "round 1 FAIL at the head, no fix yet -> implementer round" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=yes qrec=yes)" implementer-round
ok "QA at qaRounds (1 of 1) FAILed at the head, no fix -> implementer round, never merge path" "$(d rc=8 crr=0 qar=1 crd=0 qad=1 qlast=fail qhead=yes)" implementer-round
ok "…the same at 2 of 2, CodeRabbit refused" "$(d rc=1 class=declined crr=1 qar=2 crd=1 qad=2 qlast=fail qhead=yes)" implementer-round
ok "round 1 FAIL, fix landed, qaRounds 2 -> dispatch QA round 2" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=no)" dispatch-qa
ok "…the same once CodeRabbit answers 8 at the fix commit" "$(d rc=8 crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=no)" dispatch-qa
ok "round 2 FAIL, fix landed, qaRounds 2 -> merge path (cap)" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=2 qlast=fail qhead=no)" merge-path
ok "round 1 FAIL, fix landed, qaRounds 1 -> merge path (cap)" "$(d rc=1 class=declined crr=1 qar=1 crd=0 qad=1 qlast=fail qhead=no)" merge-path
ok "QA verdict at the head inconclusive or unreadable (exit 6) -> hold, surface" "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=unknown qhead=yes qrec=yes)" hold
ok "…the same after a commit landed: no endless round" "$(d rc=8 crr=1 qar=2 crd=0 qad=1 qlast=unknown qhead=no)" hold
ok "qaRounds 0 with a real refusal -> merge path, no QA" "$(d rc=1 class=declined crr=1 qar=0 crd=0 qad=0)" merge-path
ok "coderabbitRounds 0, qaRounds 0 -> merge path, no round at all" "$(d rc=8 crr=0 qar=0 crd=0 qad=0)" merge-path
ok "…the same with no reviewer signal (exit 3)"     "$(d rc=3 crr=0 qar=0 crd=0 qad=0)" merge-path
ok "qaRounds 0, out of credits -> merge path, no QA" "$(d rc=5 class=declined crr=1 qar=0 crd=0 qad=0)" merge-path
}

echo "== the thread gate: merge-path needs a read showing 0 unresolved non-author threads =="
# One row per merge-path branch: zero-zero, review, qa-head, qa-zero, last-round-qa, last-round-coderabbit.
for row in "zero-zero:rc=8 crr=0 qar=0 crd=0 qad=0" "review:rc=0 $base" \
           "qa-head:rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=pass qhead=yes qrec=yes" \
           "qa-zero:rc=1 class=declined crr=1 qar=0 crd=0 qad=0" \
           "last-round-qa:rc=1 class=declined crr=1 qar=1 crd=0 qad=1 qlast=fail qhead=no" \
           "last-round-coderabbit 4:rc=4 crr=1 qar=1 crd=1 qad=0" "last-round-coderabbit 8:rc=8 crr=1 qar=1 crd=1 qad=0" \
           "last-round-coderabbit 1:rc=1 class=declined crr=1 qar=1 crd=1 qad=0" "last-round-coderabbit 5:rc=5 class=declined crr=2 qar=1 crd=2 qad=0"; do
  { ok "${row%%:*}: 0 threads -> merge path"                "$(d ${row#*:} thr=0)" merge-path
    ok "${row%%:*}: thread read unknown -> hold"           "$(d ${row#*:} thr=unknown)" hold
    ok "${row%%:*}: 3 open threads -> implementer round"   "$(d ${row#*:} thr=3)" implementer-round
    ok "${row%%:*}: no thread fact at all -> hold, never 0" "$("$SCRIPT" --decide ${row#*:} 2>/dev/null)" hold; }
done
ok "a thread count that is not a number -> hold"     "$(d rc=0 $base thr=-1)" hold
"$SCRIPT" --decide rc=0 $base thr=x >/dev/null 2>&1
ok "…and exits 2"                                    "$?" 2
ok "threads gate only merge-path: exit 4 stays request-review" "$(d rc=4 $base thr=unknown)" request-review
ok "every open thread waits on an open Q<n> -> hold, no implementer round" "$(d rc=0 $base thr=2 thq=2)" hold
ok "…one of two is question-backed -> implementer round" "$(d rc=0 $base thr=2 thq=1)" implementer-round
ok "…exit 6 with every thread question-backed -> hold" "$(d rc=6 $base thr=1 thq=1)" hold
ok "…a QA FAIL at the head is not a thread round -> implementer round" \
   "$(d rc=1 class=declined crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=yes thr=1 thq=1)" implementer-round
ok "a thq that is not a number -> hold" "$(d rc=0 $base thr=1 thq=x)" hold
ok "…exit 6 with a QA FAIL at the head -> implementer round, the fix is not hidden" "$(d rc=6 crr=1 qar=2 crd=0 qad=1 qlast=fail qhead=yes thr=1 thq=1)" implementer-round
ok "…a required login's changes at the head -> implementer round" "$(d rc=0 rk=required rq=example-user-008:changes $base thr=1 thq=1)" implementer-round
ok "…a required login's open threads, all waiting -> hold" "$(d rc=0 rk=required rq=example-user-008:threads $base thr=1 thq=1)" hold

echo "== unknown input holds =="
ok "no rc -> hold"            "$(d crr=1 qar=1 crd=0 qad=0)" hold
"$SCRIPT" --decide crr=1 qar=1 crd=0 qad=0 >/dev/null 2>&1
ok "…and exits 2"             "$?" 2
ok "a non-integer cap -> hold" "$(d rc=1 crr=x qar=1 crd=0 qad=0)" hold
ok "the decision reads no autonomy mode: gated and yolo answer alike" \
   "$(grep -cE 'resolve-autonomy|AUTONOMY|autonomy:' "$SCRIPT")" 0

echo
echo "== three live ticks through a gh stub =="
command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 2; }
REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
filter=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
case " $* " in
  *" repos/acme/widgets/actions/workflows "*) exit 0 ;;
  *" --json headRefOid --jq "*) [ -f "$FIX/head_now" ] && { cat "$FIX/head_now"; exit 0; } ;;
  " api repos/acme/widgets --jq "*) [ ! -f "$FIX/no_repo" ] || exit 1
    printf '{"delete_branch_on_merge":false,"default_branch":"%s"}' "$(cat "$FIX/default" 2>/dev/null || echo main)" | "$REAL_JQ" -r "$filter"; exit 0 ;;
  # required-checks.sh's two reads: neither a rule nor classic protection requires another
  # check. Apart from the line below, which is merge-queue.sh's read of the same branch.
  " api --paginate repos/acme/widgets/rules/branches/"*|" api --paginate repos/acme/widgets/branches/"*) exit 0 ;;
  *" repos/acme/widgets/branches/"*) [ -f "$FIX/no_branch" ] && { echo "HTTP 404" >&2; exit 1; }; echo '{}'; exit 0 ;;
esac
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "pr checks") src="$FIX/checks_json"; [ -f "$src" ] || printf '[{"name":"CI","bucket":"pass"}]\n' > "$src" ;;
  "api graphql") case "$*" in *coderabbit.yaml*)
                  [ -f "$FIX/detect_json" ] && { cat "$FIX/detect_json"; exit 0; }
                  printf '%s\n' '{"data":{"repository":{"yaml":{"__typename":"Blob"},"yml":null,"pullRequests":{"nodes":[]}}}}'; exit 0 ;; esac
                [ -f "$FIX/threads_fail" ] && exit 1
                t='{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
                [ -f "$FIX/threads_json" ] && t="$(cat "$FIX/threads_json")"
                printf '%s' "$t" | "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" \
                  '.data.repository.pullRequest.headRefOid //= $p[0].headRefOid'; exit 0 ;;
  *) case "${2:-}" in
       */compare/main...*) src="$FIX/was_json" ;;
       */compare/*) src="$FIX/compare_json" ;;
       /repos/acme/widgets/activity*) src="$FIX/activity_json" ;;
       /repos/forker/widgets/activity*) src="$FIX/fork_activity_json" ;;
       */pulls\?state=all\&head=*) echo "$2" >> "$FIX/stack_log"; src="$FIX/stack_json" ;;
       */pulls/*/commits*) src="$FIX/commits_json" ;;
       */pulls/*/files*) src="$FIX/files_json" ;;
       */pulls/*/reviews*) src="$FIX/reviews_json" ;;
       */issues/*/comments*) src="$FIX/comments_json" ;;
       *) echo "stub: unhandled gh $*" >&2; exit 99 ;;
     esac ;;
esac
if [ -n "$filter" ]; then "$REAL_JQ" -r "$filter" "$src"; else cat "$src"; fi
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
B="$TMP/bundle"; mkdir -p "$B"; printf '{}\n' > "$B/instance.config.json"
export CLAUDE_PROJECT_DIR="$B"
"$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
  headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"},
  isCrossRepository:false, author:{login:"dev"}, baseRefName:"main", mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"
printf '[]\n' > "$FIX/reviews_json"
"$REAL_JQ" -n --rawfile b "$FIXTURES/rate-limit-refusal.pr30.md" '[{user:{login:"coderabbitai[bot]"}, body:$b}]' \
  > "$FIX/comments_json"
live() { "$SCRIPT" 42 --repo acme/widgets 2>/dev/null; }
STAGE="$TMP/stage"; mkdir -p "$STAGE"; export HEADLOG="$TMP/heads"
for s in "$REPO"/plugin/scripts/*; do ln -s "$s" "$STAGE/"; done
for s in review-clearance.sh qa-dispatch.sh merge-hold.sh; do
  rm "$STAGE/$s"
  printf '#!/usr/bin/env bash\nh=""; p=""; for a in "$@"; do [ "$p" = --head ] && h="$a"; p="$a"; done\n' > "$STAGE/$s"
  printf 'echo "%s $h" >> "$HEADLOG"\n[ -z "${QA_EXIT:-}" ] || [ %s != qa-dispatch.sh ] || exit "$QA_EXIT"\nexec "%s" "$@"\n' \
    "$s" "$s" "$REPO/plugin/scripts/$s" >> "$STAGE/$s"
  chmod +x "$STAGE/$s"
done
staged() { : > "$HEADLOG"; "$STAGE/review-next.sh" 42 --repo acme/widgets "$@" 2>"$TMP/staged.err"; echo "rc=$?"; }
gates() { awk 'NF == 2' "$HEADLOG" | sort -u | tr '\n' '|'; }
S7="${H:0:7}"
ok "tick 1: the recorded rate limit -> dispatch QA" "$(live)" dispatch-qa
n="$("$REPO/plugin/scripts/qa-dispatch.sh" mint --repo acme/widgets --pr 42 --head "$H")"
ok "tick 2: the dispatch record at the head -> hold, no second QA" "$(live)" hold
QDS="$REPO/plugin/scripts/qa-dispatch.sh"; SAVED="$B/.loopd/.sessions/listing.json"; mkdir -p "$B/.loopd/.sessions"
listing() { # <session short id> <state> [pid] — the listing step 4 saves
  printf '[{"id":"%s","sessionId":"%s-0000-4000-8000-000000000000","state":"%s","pid":%s}]\n' "$1" "$1" "$2" "${3:-$$}" > "$SAVED"
  touch "$SAVED"
}
QSL="$B/.loopd/.qa-dispatch/sessions"
stamp() { # <head> <epoch offset from the saved listing's mtime> — rewrite that head's session line time
  python3 -c 'import os, sys; p, h, d = sys.argv[1:4]; t = int(os.stat(sys.argv[4]).st_mtime) + int(d)
l = [(x.split()[:2] + [str(t)]) if x.split()[0] == h else x.split() for x in open(p).read().splitlines()]
open(p, "w").write("".join(" ".join(f) + "\n" for f in l))' "$QSL" "$1" "$2" "$SAVED"
}
qsession() { "$QDS" session --repo acme/widgets --pr 42 --head "$1" --session "$2" && stamp "$1" -60; }
listing a1a10001 stopped
ok "…a record with no session line (legacy, loopd#790) holds as today" "$(live)" hold
qsession "$H" a1a10001-0000-4000-8000-000000000000; listing a1a10001 working
ok "a recorded QA session working at the head -> hold" "$(live)" hold
listing a1a10001 stopped; touch -t 202001010000 "$SAVED"
ok "…stopped, but the saved listing is stale -> hold" "$(live)" hold
for st in gone done stopped; do
  listing a1a10001 "$st"
  ok "the QA session $st with no verdict -> dispatch QA once" "$(live)" dispatch-qa
done
sh -c "exit 0" & DEADPID=$!; wait "$DEADPID"
listing a1a10001 working "$DEADPID"
ok "…working with no live pid (dead, D187) -> dispatch QA once" "$(live)" dispatch-qa
Y="2222222222222222222222222222222222222222"
"$QDS" mint --repo acme/widgets --pr 42 --head "$Y" >/dev/null; "$QDS" session --repo acme/widgets --pr 42 --head "$Y" --session e5e50005-0000-4000-8000-000000000000
stamp "$Y" 5
ok "…another head's session line newer than the listing does not hide it (D188)" "$(live)" dispatch-qa
PF="$B/.loopd/.sessions/profiles/a1a10001-0000-4000-8000-000000000000"; cp "$PF" "$PF.keep"; printf '%s\n' "$TMP/no-such-profile" > "$PF"
ok "…recorded under a profile not usable here -> hold (D189)" "$(live)" hold
OPF="$TMP/other-profile"; mkdir -p "$OPF"; printf '%s\n' "$OPF" > "$PF"
printf '#!/usr/bin/env bash\n[ "$1" = agents ] && cat "$CLAUDE_CONFIG_DIR/rows.json"\n' > "$TMP/bin/claude"; chmod +x "$TMP/bin/claude"
printf '[{"id":"a1a10001","sessionId":"a1a10001-0000-4000-8000-000000000000","state":"working","pid":%s}]\n' "$$" > "$OPF/rows.json"
ok "…working under another usable profile, read there -> hold" "$(live)" hold
printf '[{"id":"a1a10001","sessionId":"a1a10001-0000-4000-8000-000000000000","state":"stopped"}]\n' > "$OPF/rows.json"
ok "…ended there with no verdict -> dispatch QA once (loopd-core/task-052)" "$(live)" dispatch-qa
rm -f "$TMP/bin/claude"; mv "$PF.keep" "$PF"; stamp "$H" 0
ok "…its line in the listing's own second -> hold (D188)" "$(live)" hold
stamp "$H" -60
ok "…--clear answers no merge kind" "$("$SCRIPT" 42 --repo acme/widgets --clear 2>/dev/null; echo "rc=$?")" rc=1
mkdir -p "$B/projects/p/tasks"; TK="$B/projects/p/tasks/task-001-x.md"
printf -- '---\ntype: Task\nstatus: in-review\nopen_questions: []\n---\n\n# Notes\n' > "$TK"
ok "…--merge-row prints no row"   "$("$SCRIPT" 42 --repo acme/widgets --merge-row projects/p/tasks/task-001-x.md 2>/dev/null; echo "rc=$?")" rc=1
"$QDS" mint --repo acme/widgets --pr 42 --head "$H" >/dev/null
"$QDS" session --repo acme/widgets --pr 42 --head "$H" --session b2b20002-0000-4000-8000-000000000000; listing a1a10001 stopped
stamp "$H" -60
ok "a second QA session gone at the head -> hold" "$("$SCRIPT" 42 --repo acme/widgets --record "$TK" 2>"$TMP/spent.err")" hold
ok "…naming it, and the do entry it filed" \
   "$(grep -c 'second qa-reviewer session at this head ended with no verdict' "$TMP/spent.err")/$(grep -c "^review-next: owed Q1: commit $TK" "$TMP/spent.err")" 1/1
ok "…one do entry, with its Question details" \
   "$(grep -c "Q1: do: qa rerun https://github.com/acme/widgets/pull/42 at $H " "$TK")/$(grep -cx '### Q1' "$TK")" 1/1
"$SCRIPT" 42 --repo acme/widgets --record "$TK" >/dev/null 2>&1
ok "…filed once per head" "$(grep -c 'do: qa rerun ' "$TK")" 1
ok "…--clear answers no merge kind" "$("$SCRIPT" 42 --repo acme/widgets --clear 2>/dev/null; echo "rc=$?")" rc=1
rm -f "$TK"
v="$(printf 'Verified.\n\n— dev-qa\n\n<!-- okf-verdict v1\nverdict: pass\nhead_sha: %s\nreviewer: qa-reviewer\nlenses: correctness=done security=done repro=done\nunverified_criteria: none\ncaveats: none\ndispatch: %s\n-->\n' "$H" "$n")"
"$REAL_JQ" --arg b "$v" '. + [{user:{login:"dev"}, body:$b, created_at:"2099-01-01T00:00:00Z"}]' \
  "$FIX/comments_json" > "$FIX/c2" && mv "$FIX/c2" "$FIX/comments_json"
ok "tick 3: the recorded QA's PASS at the head -> merge path" "$(live)" merge-path

echo
echo "== --clear: may the head merge with no review at it? =="
X="1111111111111111111111111111111111111111"
B="$TMP/bundle2"; mkdir -p "$B"; export CLAUDE_PROJECT_DIR="$B"; printf '{}\n' > "$B/instance.config.json"
RCPT="$("$REPO/plugin/scripts/clearance-receipt.sh" path --bundle "$B" --repo acme/widgets --pr 42 --head "$H")"
printf '**Actionable comments posted: 1**\n\nQuote `$dir` in run.sh.\n' > "$TMP/review.md"
reviewed_at_x() { # a CodeRabbit review object at X, then a fix commit H; no comments, no threads
  rm -f "$FIX/threads_json" "$RCPT" "$TMP/clear.err"
  printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
  "$REAL_JQ" -n --arg x "$X" --rawfile b "$TMP/review.md" \
    '[{user:{login:"coderabbitai[bot]"}, state:"COMMENTED", commit_id:$x, body:$b}]' > "$FIX/reviews_json"
  printf '[]\n' > "$FIX/comments_json"
  printf '{}\n' > "$B/instance.config.json"
}
cmpf() { # <status> <file-json>... — the host's compare of X...H; the PR's own files are the same
  "$REAL_JQ" -n --arg st "$1" '{status:$st, commits:[{sha:"c", parents:[{sha:"p"}]}], files:[$ARGS.positional[] | fromjson]}' \
    --args "${@:2}" > "$FIX/compare_json"
  "$REAL_JQ" '[.files[] | {filename, status, additions, deletions}]' "$FIX/compare_json" > "$FIX/files_json"
  "$REAL_JQ" '{status:"ahead", files:.}' "$FIX/files_json" > "$FIX/was_json"
}
ownf() { # <name>... — the PR's own file list (GET /pulls/42/files), the same at the reviewed commit
  "$REAL_JQ" -n '[$ARGS.positional[] | {filename:., status:"modified", additions:1, deletions:0}]' --args "$@" > "$FIX/files_json"
  "$REAL_JQ" '{status:"ahead", files:.}' "$FIX/files_json" > "$FIX/was_json"
}
wasf() { # <name>... — the PR's files at the reviewed commit (compare main...X)
  "$REAL_JQ" -n '{status:"ahead", files:[$ARGS.positional[] | {filename:., status:"modified", additions:1, deletions:0}]}' --args "$@" > "$FIX/was_json"
}
cmpadd() { # <jq> — amend the compare
  "$REAL_JQ" "$1" "$FIX/compare_json" > "$FIX/c" && mv "$FIX/c" "$FIX/compare_json"
}
f() { # <status> <name> <additions> <deletions> [patch]
  "$REAL_JQ" -cn --arg s "$1" --arg n "$2" --argjson a "$3" --argjson d "$4" --arg p "${5-@@ -1 +1 @@}" \
    '{filename:$n, status:$s, additions:$a, deletions:$d} + (if $p == "" then {} else {patch:$p} end)'
}
clear() { "$SCRIPT" 42 --repo acme/widgets --clear 2>"$TMP/clear.err"; echo "rc=$?"; }
said() { grep -Fq -- "$1" "$TMP/clear.err" && echo yes || echo no; }

reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "$(f added b.md 2 0)"
ok "past CodeRabbit's last round, decision -> merge path" "$(live)" merge-path
ok "ahead, 10 of 300 lines -> clears as last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "
ok "…and writes the named receipt line at the head" "$(grep -c '^last-round review-next.sh ' "$RCPT")" 1
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "$(f added b.md 2 0)"
ok "--clear --head <7 hex> clears as the full sha" "$(staged --clear --head "$S7" | tr '\n' ' ')" "last-round rc=0 "
ok "…the full sha reaching every gate" "$(gates)" "qa-dispatch.sh $H|review-clearance.sh $H|"
ok "…and the receipt line at the full head" "$(grep -c '^last-round review-next.sh ' "$RCPT")" 1
"$SCRIPT" 42 --repo acme/widgets --head "$X" --clear >/dev/null 2>&1
ok "--clear at a head that is not the PR's -> hold" "rc=$?" rc=1
"$REAL_JQ" 'del(.files)' "$FIX/compare_json" > "$FIX/c" && mv "$FIX/c" "$FIX/compare_json"
ok "a compare with no files array is unknown, never 0 lines" "$(clear | tail -n 1)" rc=2
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)"
printf '%s\n' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"path":"a.sh","line":3,"comments":{"nodes":[{"author":{"login":"coderabbitai"},"url":"https://example.invalid/t/1","body":"quote it"}]}}]}}}}}' > "$FIX/threads_json"
ok "threads still open from the last round, a fix after it -> implementer round" "$(live)" implementer-round
ok "…and --clear holds: the fixer resolves what it addressed" "$(clear)" rc=1
reviewed_at_x; cmpf diverged "$(f modified a.sh 6 2)"
ok "a rebase orphaned the reviewed commit (diverged) -> hold" "$(clear)" rc=1
ok "…naming the rebase" "$(said 'orphaned the reviewed commit')" yes
ok "…and writes no line" "$([ -f "$RCPT" ] && echo yes || echo no)" no
reviewed_at_x; cmpf ahead "$(f modified a.sh 250 51)"
ok "301 lines over the 300 cap -> hold" "$(clear)" rc=1
ok "…naming both numbers" "$(said 'changes 301 lines')/$(said 'reviewFixMaxLines (300)')" yes/yes
reviewed_at_x; cmpf ahead "$(f modified a.sh 400 100)"
cmpadd '.commits += [{sha:"m", parents:[{sha:"p1"},{sha:"p2"}]}]'
ok "a merge beside 500 lines in a PR file -> hold" "$(clear)" rc=1
ok "…counting the PR file's lines, not the merge" "$(said 'the fix after the last round changes 500 lines in the PR'"'"'s own files')" yes

echo "== a base merge: only the PR's own files count (loopd#773) =="
base773='.commits = [{sha:"c1", parents:[{sha:"p"}]}, {sha:"b1", parents:[{sha:"p"}]}, {sha:"b2", parents:[{sha:"p"}]},
  {sha:"b3", parents:[{sha:"p"}]}, {sha:"b4", parents:[{sha:"p"}]}, {sha:"m", parents:[{sha:"c1"},{sha:"b4"}]}]'
pr773() { # [<extra file-json>] — the fix (a.sh, 134 lines) beside four base commits and their files, merged in
  reviewed_at_x; cmpf ahead "$(f modified a.sh 100 34)" "$(f modified base1.sh 1700 90)" "$(f added base2.md 398 0)" \
    "$(f modified base3.sh 10 8)" "$(f modified base4.sh 7 7)" ${1:+"$1"}
  cmpadd "$base773"; ownf a.sh b.md ${1:+"$(printf '%s' "$1" | "$REAL_JQ" -r .filename)"}
}
pr773
ok "2354 compare lines, 134 in the PR's own files -> clears as last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "
ok "…measuring 134 of 300" "$(said 'review-next: 134 of 300 lines')" yes
pr773 "$(f modified b.md 400 0)"
ok "…plus a 400-line edit to a PR file -> hold" "$(clear)/$(said 'changes 534 lines')" rc=1/yes
pr773; ownf a.sh base1.sh
ok "a conflict resolution in a file both sides change counts in full -> hold" "$(clear)/$(said 'changes 1924 lines')" rc=1/yes
pr773; cmpadd '.files += [{filename:"moved.sh", status:"renamed", additions:0, deletions:0}]'
ok "a base-side rename clears" "$(clear | tr '\n' ' ')" "last-round rc=0 "
pr773; cmpadd '.files += [{filename:"moved.sh", status:"renamed", additions:0, deletions:0}]'; ownf a.sh moved.sh
ok "a PR-side rename still holds" "$(clear)/$(said 'renamed moved.sh')" rc=1/yes
pr773; cmpadd '.files += [range(300) | {filename:"base/\(.).txt", status:"modified", additions:1, deletions:1, patch:"@@"}]'; ownf a.sh
ok "300 base-only files beside every PR file -> clears" "$(clear | tr '\n' ' ')" "last-round rc=0 "
pr773; cmpadd '.files += [range(300) | {filename:"base/\(.).txt", status:"modified", additions:1, deletions:1, patch:"@@"}]'; ownf a.sh b.md c.md
ok "300+ compare files with a PR file absent -> hold" "$(clear)/$(said 'may be missing from it')" rc=1/yes
pr773; cmpadd '.files += [range(300) | {filename:"own/\(.).txt", status:"modified", additions:0, deletions:1, patch:"@@"}]'
"$REAL_JQ" '[.files[].filename | {filename:.}]' "$FIX/compare_json" > "$FIX/files_json"
ok "300 of the PR's own files in the compare -> hold" "$(clear)/$(said 'of the PR'"'"'s files, past what the host counts')" rc=1/yes
pr773; rm -f "$FIX/files_json"
ok "the PR's own file list unreadable -> unknown" "$(clear | tail -n 1)/$([ -f "$RCPT" ] && echo yes || echo no)" rc=2/no
pr773; printf '{"message":"Not Found"}\n' > "$FIX/files_json"
ok "…an error object for it -> unknown" "$(clear | tail -n 1)" rc=2
pr773; cmpadd '.status = "diverged"'
ok "a rebase that orphaned the reviewed commit still holds" "$(clear)/$(said 'orphaned the reviewed commit')" rc=1/yes
reviewed_at_x; cmpf ahead "$(f modified base1.sh 1700 90)"; cmpadd "$base773"; ownf a.sh b.md
ok "a CodeRabbit last round, 0 own lines beside a base merge -> hold" "$(clear)/$(said 'no fix has landed')" rc=1/yes
pr773; printf '%s\n' "$X" > "$FIX/head_now"
ok "the head moved while the PR's files were read -> hold" "$(clear)/$(said 'head moved from')" rc=1/yes
rm -f "$FIX/head_now"

echo "== a revert to the base: the PR's files at the reviewed commit count too =="
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "$(f removed big.sh 0 1000)"; ownf a.sh; wasf a.sh big.sh
ok "a PR-added file deleted (1000 lines) -> hold" "$(clear)/$(said 'changes 1008 lines')" rc=1/yes
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "$(f modified auth.sh 0 800)"; ownf a.sh; wasf a.sh auth.sh
ok "a PR file reverted to the base (800 lines) -> hold" "$(clear)/$(said 'changes 808 lines')" rc=1/yes
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "$(f modified auth.sh 0 20)"; ownf a.sh; wasf a.sh auth.sh
ok "a 20-line revert counts toward the cap and clears" "$(clear | tr '\n' ' ')/$(said 'review-next: 28 of 300 lines')" "last-round rc=0 /yes"
pr773 "$(f modified auth.sh 0 800)"; ownf a.sh b.md; wasf a.sh b.md auth.sh
ok "a revert beside a base merge -> hold, counting the revert" "$(clear)/$(said 'changes 934 lines')" rc=1/yes
pr773; wasf a.sh b.md
ok "…the same base merge with no revert still clears" "$(clear | tr '\n' ' ')/$(said 'review-next: 134 of 300 lines')" "last-round rc=0 /yes"
pr773; cmpadd '.files += [{filename:"old.sh", previous_filename:"new.sh", status:"renamed", additions:0, deletions:0}]'
wasf a.sh b.md new.sh
ok "a PR-side rename undone since the reviewed commit -> hold" "$(clear)/$(said 'renamed old.sh')" rc=1/yes
pr773; rm -f "$FIX/was_json"
ok "the PR's files at the reviewed commit unreadable -> unknown" "$(clear | tail -n 1)/$([ -f "$RCPT" ] && echo yes || echo no)" rc=2/no
pr773; "$REAL_JQ" -n '{status:"ahead", files:[range(300) | {filename:"own/\(.).txt", status:"modified", additions:1, deletions:0}]}' > "$FIX/was_json"
ok "300 PR files at the reviewed commit -> hold" "$(clear)/$(said 'past what the host counts')" rc=1/yes
reviewed_at_x; printf '{"reviewFixMaxLines": 5}\n' > "$B/instance.config.json"; cmpf ahead "$(f modified a.sh 6 2)"
ok "reviewFixMaxLines 5, 8 lines -> hold" "$(clear)/$(said 'reviewFixMaxLines (5)')" rc=1/yes
for kind in "binary:$(f modified logo.png 0 0 '')" "rename:$(f renamed new.sh 0 0 '')" \
            "mode-only:$(f changed run.sh 0 0 '')" \
            "submodule:$(f modified vendor/lib 1 1 "$(printf '@@ -1 +1 @@\n-Subproject commit a\n+Subproject commit b')")"; do
  reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)" "${kind#*:}"
  ok "a ${kind%%:*} file holds rather than counting 0" "$(clear)/$(said 'no countable lines')" rc=1/yes
done

reviewed_at_x; printf '[]\n' > "$FIX/reviews_json"
sed "s/$H/$X/g" "$FIXTURES/clean-review.pr29.md" > "$TMP/route-c.md"
"$REAL_JQ" -n --rawfile b "$TMP/route-c.md" '[{user:{login:"coderabbitai[bot]"}, body:$b}]' > "$FIX/comments_json"
cmpf ahead "$(f modified a.sh 6 2)"
ok "route C only: the round counts, decision -> merge path" "$(live)" merge-path
ok "…but --clear holds: no review object pins it" "$(clear)/$(said 'only its edited summary comment')" rc=1/yes

reviewed_at_x; printf '{"coderabbitRounds": 2}\n' > "$B/instance.config.json"; cmpf ahead "$(f modified a.sh 6 2)"
ok "before the last round, no review at the head -> request a review" "$(live)" request-review
ok "…and --clear refuses (exit 4 stands)" "$(clear)/$(said 'not finished (request-review)')" rc=1/yes
X40="$(printf '%s' "$H" | tr 0-9a-f 1-9a-f0)"
ok "a full sha that is not the head keeps today's path: request-review" "$(staged --head "$X40" | tr '\n' ' ')" "request-review rc=0 "

reviewed_at_x; printf '[{"sha":"%s"}]\n' "$X" > "$FIX/commits_json"
"$REAL_JQ" --arg x "$X" '.headRefOid = $x' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
printf '%s\n' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"path":"a.sh","line":3,"comments":{"nodes":[{"author":{"login":"coderabbitai"},"url":"https://example.invalid/t/1","body":"quote it"}]}}]}}}}}' > "$FIX/threads_json"
cmpf identical
ok "zero commits after the round, threads open (exit 6) -> implementer round" "$(live)" implementer-round
ok "…and --clear never merges it" "$(clear)" rc=1
"$REAL_JQ" --arg h "$H" '.headRefOid = $h' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"

reviewed_at_x; printf '[]\n' > "$FIX/reviews_json"; printf '{"qaRounds": 0}\n' > "$B/instance.config.json"
"$REAL_JQ" -n --rawfile b "$FIXTURES/rate-limit-refusal.pr30.md" '[{user:{login:"coderabbitai[bot]"}, body:$b}]' > "$FIX/comments_json"
ok "qaRounds 0 with a real refusal -> merge path, no QA" "$(live)" merge-path
ok "…--clear clears as qa-zero" "$(clear | tr '\n' ' ')" "qa-zero rc=0 "
ok "…and writes the qa-zero line" "$(grep -c '^qa-zero review-next.sh ' "$RCPT")" 1

reviewed_at_x; printf '[]\n' > "$FIX/reviews_json"; printf '{"coderabbitRounds": 0, "qaRounds": 0}\n' > "$B/instance.config.json"
ok "0/0 with no reviewer at all -> merge path" "$(live)" merge-path
ok "…--clear clears as zero-zero" "$(clear | tr '\n' ' ')" "zero-zero rc=0 "

qa_at_x() { # <verdict> [<sha>] — a qa-bot trailer at X (or <sha>), the head H
  reviewed_at_x; printf '[]\n' > "$FIX/reviews_json"
  "$REAL_JQ" -n --arg b "$(printf 'Checked.\n\n<!-- okf-verdict v1\nverdict: %s\nhead_sha: %s\nreviewer: qa-reviewer\nlenses: correctness=done security=done repro=done\nunverified_criteria: none\ncaveats: none\n-->\n' "$1" "${2:-$X}")" \
    '[{user:{login:"qa-bot"}, body:$b}]' > "$FIX/comments_json"
}
qa_at_x changes-requested; cmpf ahead "$(f modified a.sh 6 2)"
ok "QA FAIL at the last round, a fix after it -> merge path" "$(live)" merge-path
ok "…--clear measures from the QA round and clears" "$(clear | tr '\n' ' ')" "last-round rc=0 "
qa_at_x changes-requested; cmpf ahead "$(f modified a.sh 250 51)"
ok "…over the cap from the QA round -> hold" "$(clear)" rc=1
qa_base_merge() { # <verdict> — the last QA round at X, then only a base merge: no line of the PR's own files moved
  qa_at_x "$1"; cmpf ahead "$(f modified base1.sh 1700 90)"; cmpadd "$base773"; ownf a.sh b.md
}
qa_base_merge pass
ok "after a QA pass, 0 own lines beside a base merge -> clears as last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "
qa_base_merge changes-requested
ok "after a QA fail, 0 own lines beside a base merge -> hold" "$(clear)/$(said 'no fix has landed')" rc=1/yes
qa_at_x pass; cmpf ahead "$(f modified base1.sh 1700 90)"; ownf a.sh
ok "after a QA pass, 0 own lines and no merge -> hold" "$(clear)/$(said 'no fix has landed')" rc=1/yes
qa_base_merge pass; cmpadd '.files += [{filename:"auth.sh", status:"modified", additions:0, deletions:800, patch:"@@"}]'
wasf a.sh b.md auth.sh
ok "after a QA pass, a revert-only fix beside a base merge -> hold" "$(clear)/$(said 'changes 800 lines')" rc=1/yes

echo "== QA round 1 fixes: no waiver without a fix =="
reviewed_at_x; cmpf ahead
"$REAL_JQ" '.files = []' "$FIX/compare_json" > "$FIX/c" && mv "$FIX/c" "$FIX/compare_json"
ok "1: an empty commit after the last round -> hold" "$(clear)/$(said 'no fix has landed')" rc=1/yes
ok "…and writes no line" "$([ -f "$RCPT" ] && echo yes || echo no)" no
reviewed_at_x; cmpf identical
ok "1: compare identical after a CodeRabbit round -> hold" "$(clear)/$(said 'no fix has landed')" rc=1/yes
qa_at_x pass "$H"
ok "2: a QA PASS at the head -> merge path" "$(live)" merge-path
ok "…--clear files it as qa-head, never last-round" "$(clear | tr '\n' ' ')" "qa-head rc=0 "
ok "…and writes no last-round line" "$(grep -c '^last-round ' "$RCPT")" 0
ok "3: qaRounds 0, no refusal, QA FAIL at the head -> implementer round" \
   "$(d rc=4 crr=1 qar=0 crd=0 qad=1 qlast=fail qhead=yes)" implementer-round
ok "3: qaRounds 0, a refusal, QA FAIL at the head -> implementer round" \
   "$(d rc=1 class=declined crr=1 qar=0 crd=0 qad=1 qlast=fail qhead=yes)" implementer-round
qa_at_x changes-requested "$H"; printf '{"qaRounds": 0}\n' > "$B/instance.config.json"
ok "3: …the same live: --clear refuses" "$(clear)" rc=1
ok "…and writes no waiver line" "$(grep -cE '^(last-round|qa-head|qa-zero|zero-zero) ' "$RCPT" 2>/dev/null || true)" 0

echo "== a QA FAIL posted at or after the fix's push is not waived (D3: host times only) =="
T1="2020-01-01T01:00:00Z"
RC="$REPO/plugin/scripts/clearance-receipt.sh"
"$REAL_JQ" '.headRefName = "fix/b"' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
fail_after_push() { # <verdict> <push time of H> — the last QA round at X, its FAIL line stamped T1
  qa_at_x "$1"; cmpf ahead "$(f modified a.sh 6 2)"
  "$RC" record pr-verdict-clearance.sh --fail --at "$T1" --bundle "$B" --repo acme/widgets --pr 42 --head "$H"
  "$REAL_JQ" -n --arg h "$H" --arg t "$2" '[{activity_type:"push", after:"0000000000000000000000000000000000000000", timestamp:"2019-01-01T00:00:00Z"},
    {activity_type:"push", after:$h, timestamp:$t}]' > "$FIX/activity_json"
}
fail_after_push changes-requested 2020-01-01T00:59:59Z
ok "fix pushed before the FAIL -> hold" "$(clear)" rc=1
ok "…naming the verdict time" "$(said "QA FAIL at $T1")" yes
ok "…and records no last-round line" "$(grep -c last-round "$RCPT")" 0
fail_after_push changes-requested "$T1"
ok "fix pushed at the FAIL's own second -> hold" "$(clear)" rc=1
fail_after_push changes-requested 2020-01-01T00:59:59Z
"$REAL_JQ" '.commits = [{sha:"c", parents:[{sha:"p"}], commit:{author:{date:"2020-01-01T02:00:00Z"}, committer:{date:"2020-01-01T02:00:00Z"}}}]' \
  "$FIX/compare_json" > "$FIX/c" && mv "$FIX/c" "$FIX/compare_json"
ok "amended or rebased: commit dates after the FAIL, push before -> hold" "$(clear)" rc=1
fail_after_push changes-requested 2020-01-01T01:00:01Z
for s in required-checks.sh pr-body-clearance.sh; do
  "$RC" record "$s" --bundle "$B" --repo acme/widgets --pr 42 --head "$H"
done
ok "fix pushed after the FAIL -> clears as last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "
ok "…and verify --unreviewed clears" \
   "$("$RC" verify --unreviewed --bundle "$B" --repo acme/widgets --pr 42 --head "$H" >/dev/null 2>&1; echo $?)" 0
fail_after_push pass 2020-01-01T00:59:59Z
ok "last QA verdict PASS: no push-time check, still last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "

echo "== fail closed: an unreadable time is unknown, never last-round =="
fail_after_push changes-requested 2020-01-01T01:00:01Z
sed 's/^fail pr-verdict-clearance.sh [^ ]*/fail pr-verdict-clearance.sh 2020-01-01/' "$RCPT" > "$RCPT.t" && mv "$RCPT.t" "$RCPT"
ok "a malformed FAIL stamp in the receipt -> unknown" "$(clear | tail -n 1)/$(grep -c last-round "$RCPT")" rc=2/0
fail_after_push changes-requested 2020-01-01T01:00:01Z; rm -f "$FIX/activity_json"
ok "the push history unreadable -> unknown" "$(clear | tail -n 1)/$(grep -c last-round "$RCPT")" rc=2/0
fail_after_push changes-requested 2020-01-01T01:00:01Z; printf '[]\n' > "$FIX/activity_json"
ok "no push of the head on record -> unknown" "$(clear | tail -n 1)" rc=2
fail_after_push changes-requested "2020-01-01 01:00:01"
ok "a malformed push time -> unknown" "$(clear | tail -n 1)" rc=2

echo "== a fork head: the push is read from the head repository, not the base =="
fail_after_push changes-requested 2020-01-01T01:00:01Z
mv "$FIX/activity_json" "$FIX/fork_activity_json"; printf '[]\n' > "$FIX/activity_json"
"$REAL_JQ" '.headRepositoryOwner.login = "forker"' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
for s in required-checks.sh pr-body-clearance.sh; do
  "$RC" record "$s" --bundle "$B" --repo acme/widgets --pr 42 --head "$H"
done
ok "fork pushed after the FAIL -> clears from the fork's record" "$(clear | tr '\n' ' ')" "last-round rc=0 "
fail_after_push changes-requested 2020-01-01T01:00:01Z
"$REAL_JQ" 'del(.headRepository)' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
ok "the head repository unreadable -> unknown" "$(clear | tail -n 1)/$(grep -c last-round "$RCPT")" rc=2/0

echo "== live: open threads from another non-author account hold the merge row =="
reviewed_at_x; printf '{}\n' > "$B/instance.config.json"; printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"
"$REAL_JQ" -n --arg h "$H" --rawfile b "$TMP/review.md" \
  '[{user:{login:"coderabbitai[bot]"}, state:"COMMENTED", commit_id:$h, body:$b}]' > "$FIX/reviews_json"
thread() { # <login> <resolved> — one review thread opened by <login>
  "$REAL_JQ" -cn --arg l "$1" --argjson r "$2" '{isResolved:$r, path:"a.sh", line:3,
    comments:{nodes:[{author:{login:$l}, url:"https://example.invalid/t", body:"look"}]}}'
}
threads() { # [hasNextPage] <thread-json>...
  local more=false; case "${1:-}" in true|false) more="$1"; shift ;; esac
  "$REAL_JQ" -n --argjson m "$more" '{data:{repository:{pullRequest:{reviewThreads:{pageInfo:{hasNextPage:$m},
    nodes:[$ARGS.positional[] | fromjson]}}}}}' --args "$@" > "$FIX/threads_json"
}
mrow() { "$SCRIPT" 42 --repo acme/widgets --merge-row projects/p/tasks/task-001-x.md 2>/dev/null; echo "rc=$?"; }
RCS="$REPO/plugin/scripts/review-clearance.sh"
"$REAL_JQ" --arg b $'### Criteria (1 ✓ / 0 ✗)\n\n| C | ✓ | By |\n|---|---|---|\n| a | ✓ | `a.test.sh` 3/0 |\n' \
  '.baseRefName = "main" | .body = $b' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
threads; ok "guard: CodeRabbit reviewed the head, 0 threads -> merge path" "$(live)" merge-path
mkdir -p "$B/projects/p/tasks"; printf -- '---\ntype: Task\nstatus: in-review\n---\n' > "$B/projects/p/tasks/task-001-x.md"
ok "…--merge-row prints build-awaiting.sh's arguments, one per line" "$(mrow | tr '\n' ' ')" \
   "--merge projects/p/tasks/task-001-x.md=[widgets#42](https://github.com/acme/widgets/pull/42) · head $H rc=0 "
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Out of scope.\n<!-- loopd-thread: declined -->", author:{login:"dev"}}]}' <<<"$(thread coderabbitai true)")"
ok "…a thread resolved as declined rides it as a --note" "$(mrow | tr '\n' ' ')" \
   "--merge projects/p/tasks/task-001-x.md=[widgets#42](https://github.com/acme/widgets/pull/42) · head $H --note projects/p/tasks/task-001-x.md=declined, resolved without a fix: https://example.invalid/t rc=0 "
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Out of scope.\n<!-- loopd-thread: declined -->", author:{login:"dev"}}]}' <<<"$(thread example-user-007 false)")"
ok "…an open thread waiting after a decline -> a threads-waiting held row, the thread as its note" "$(mrow | tr '\n' ' ')" \
   "--held projects/p/tasks/task-001-x.md=threads-waiting [widgets#42](https://github.com/acme/widgets/pull/42) --note projects/p/tasks/task-001-x.md=https://example.invalid/t declined; waits on its reviewer to resolve it or reply rc=1 "
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Out of scope.\n<!-- loopd-thread: declined -->", author:{login:"dev"}}, {body:"Fixed in abc.\n<!-- loopd-thread: fixed -->", author:{login:"dev"}}]}' <<<"$(thread coderabbitai true)")"
ok "…declined, then fixed -> no declined note" "$(mrow | tr '\n' ' ')" \
   "--merge projects/p/tasks/task-001-x.md=[widgets#42](https://github.com/acme/widgets/pull/42) · head $H rc=0 "
printf -- '---\ntype: Task\nstatus: in-review\nopen_questions:\n  - "Q2: which way?"\n---\n' > "$B/projects/p/tasks/task-001-x.md"
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"<!-- loopd-thread: Q2 -->", author:{login:"dev"}}]}' <<<"$(thread example-user-007 false)")"
ok "…a thread waiting on Q2 of the --merge-row task, no --record -> threads-waiting held row" "$(mrow | tr '\n' ' ')" \
   "--held projects/p/tasks/task-001-x.md=threads-waiting [widgets#42](https://github.com/acme/widgets/pull/42) --note projects/p/tasks/task-001-x.md=https://example.invalid/t waits on Q2, open in the task rc=1 "
printf -- '---\ntype: Task\nstatus: in-review\n---\n' > "$B/projects/p/tasks/task-001-x.md"
threads "$("$REAL_JQ" -c '.comments.nodes[0].author.__typename = "Bot" | .marks = {nodes:[{body:"<!-- loopd-thread: declined -->", author:{login:"dev"}}]}' <<<"$(thread coderabbitai false)")"
ok "…a bot's decline left open (its resolve failed) -> implementer round, never a wait" "$(live)" implementer-round
threads
threads

echo "== --head: a 7-39 hex prefix of the PR's head is that head; anything else not 40 hex is unknown =="
full="$(staged --head "$H")"
ok "plain: --head <7 hex> answers as the full sha" "$(staged --head "$S7")" "$full"
ok "…the full sha reaching every gate" "$(gates)" "qa-dispatch.sh $H|review-clearance.sh $H|"
ok "plain: --head <39 hex> too" "$(staged --head "${H:0:39}")" "$full"
MR=(--merge-row projects/p/tasks/task-001-x.md)
full="$(staged "${MR[@]}" --head "$H")"
ok "--merge-row: --head <7 hex> answers as the full sha" "$(staged "${MR[@]}" --head "$S7")" "$full"
ok "…the full sha reaching every gate" "$(gates)" "merge-hold.sh $H|qa-dispatch.sh $H|review-clearance.sh $H|"
U7="$(printf '%s' "$S7" | tr a-f A-F)"
for bad in "nothex1:is not 7-40 lowercase hex" "${H:0:6}:is not 7-40 lowercase hex" "$U7:is not 7-40 lowercase hex" \
           "${H}0:is not 7-40 lowercase hex" "deadbee:is not a prefix of the PR's head $H"; do
  h="${bad%%:*}"
  ok "--head $h -> hold, exit 2" "$(staged --head "$h" | tr '\n' ' ')" "hold rc=2 "
  ok "…one line naming it and why" "$(cat "$TMP/staged.err")" "review-next: --head $h ${bad#*:} — holding"
  ok "…reaching no gate" "$(gates)" ""
done
ok "--merge-row --head deadbee -> nothing, exit 2" "$(staged "${MR[@]}" --head deadbee)" rc=2

echo "== a qa-dispatch.sh failure carries its reason into the hold =="
QD="$B/.loopd/.qa-dispatch"; mkdir -p "$QD"; touch "$QD/records"; chmod 000 "$QD/records"
if [ -r "$QD/records" ]; then echo "  (running as root: the unreadable-file case cannot be built; skipped)"
else
  ok "unreadable dispatch records -> hold, exit 2" "$(staged --head "$H" | tr '\n' ' ')" "hold rc=2 "
  ok "…naming qa-dispatch.sh's own line" "$(cat "$TMP/staged.err")" "review-next: qa-dispatch: $QD/records is unreadable — holding"
fi
chmod 644 "$QD/records"
rm -rf "$B/.loopd/.step4-holds"
ok "a silent qa-dispatch.sh exit 3 -> hold" "$(QA_EXIT=3 staged --head "$H" | tr '\n' ' ')" "hold rc=2 "
ok "…naming its exit" "$(cat "$TMP/staged.err")" "review-next: qa-dispatch.sh exit 3 — holding"

echo "== step4-hold.sh marks the unread holds, and only in the default mode =="
HD="$B/.loopd/.step4-holds"; M="$HD/unread_acme_widgets_42"; S4="$REPO/plugin/scripts/step4-hold.sh"
rm -rf "$HD"
QA_EXIT=3 STEP4_HOLD_NOW=1000 staged --head "$H" >/dev/null
ok "unread input -> an unread mark, due now, live" "$(tr '\t' ' ' < "$M" 2>/dev/null)" "unread acme/widgets#42 1000 1 live"
ok "…in a directory that ignores itself" "$(cat "$HD/.gitignore" 2>/dev/null)" "*"
QA_EXIT=3 staged --head "$H" >/dev/null
ok "the 2nd in a row -> the human's, the bound named on stderr" \
  "$(cut -f4,5 "$M" | tr '\t' ' ')/$(grep -c '^review-next: bound: unread 2 time(s) in a row on acme/widgets#42' "$TMP/staged.err")" "2 human/1"
"$S4" set quota 'acme/widgets#42' --instance "$B"
ok "any other answer clears the unread and the quota mark" "$(staged --head "$H" >/dev/null; ls "$HD" | wc -l | tr -d ' ')" 0
QA_EXIT=3 staged --head "$H" --merge-row projects/p/tasks/task-001-x.md >/dev/null
ok "--merge-row on unread input marks nothing" "$(ls "$HD" | wc -l | tr -d ' ')" 0
cp "$FIX/pr_json" "$TMP/pr_saved"
"$REAL_JQ" '.mergeable = "UNKNOWN" | .mergeStateStatus = "UNKNOWN"' "$TMP/pr_saved" > "$FIX/pr_json"
ok "unreadable reviewer state -> hold, cause reviewer-unread, marked" \
  "$(staged --head "$H" | sed -n 1p)/$(grep -c '^review-next: cause: reviewer-unread$' "$TMP/staged.err")/$(cut -f1 "$M" 2>/dev/null)" "hold/1/unread"
cp "$TMP/pr_saved" "$FIX/pr_json"; rm -rf "$HD"
ok "--decide: unread threads on a merge path -> cause threads-unread, no mark" \
  "$("$SCRIPT" --decide rc=0 thr=unknown crr=1 qar=1 crd=0 qad=0 2>&1 >/dev/null | grep -c '^review-next: cause: threads-unread$')/$(ls "$HD" 2>/dev/null | wc -l | tr -d ' ')" "1/0"
ok "an unmarked hold cause names no cause" \
  "$("$SCRIPT" --decide rc=1 class=placeholder thr=0 crr=1 qar=1 crd=0 qad=0 2>&1 >/dev/null | grep -c 'cause:')" 0
: > "$FIX/no_branch"
ok "…merge-queue.sh's merge-row token as a --note when it has one" "$(mrow | tr '\n' ' ')" \
   "--merge projects/p/tasks/task-001-x.md=[widgets#42](https://github.com/acme/widgets/pull/42) · head $H --note projects/p/tasks/task-001-x.md=##mq2 branch main not found in acme/widgets rc=0 "
rm -f "$FIX/no_branch"
printf '[{"name":"CI","bucket":"fail"}]\n' > "$FIX/checks_json"
ok "…a required check not green -> no merge row (exit 1)" "$(mrow)" rc=1
printf '[{"name":"CI","bucket":"pending"}]\n' > "$FIX/checks_json"
ok "…pending is not green either" "$(mrow)" rc=1
rm -f "$FIX/checks_json"
"$REAL_JQ" '.mergeable = "UNKNOWN"' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
ok "…review-clearance exit 2 (mergeability unknown) -> exit 2, never 1" "$(mrow)" rc=2
"$REAL_JQ" '.mergeable = "MERGEABLE"' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
threads "$(thread coderabbitai true)" "$(thread example-user-007 false)" "$(thread example-user-007 false)"
ok "green, 0 CodeRabbit threads, 2 open from another account -> no merge path" "$(live)" implementer-round
ok "…and no merge row" "$(mrow)" rc=1
ok "…--threads counts them (exit 6)" "$("$RCS" 42 --repo acme/widgets --threads 2>/dev/null; echo "rc=$?")" "threads: 2"$'\n'"thread: https://example.invalid/t -"$'\n'"thread: https://example.invalid/t -"$'\n'"rc=6"
threads "$(thread dev false)" "$(thread "" false)"
ok "the PR author's own thread is not counted, a deleted account's is" \
   "$("$RCS" 42 --repo acme/widgets --threads 2>/dev/null)" "threads: 1"$'\n'"thread: https://example.invalid/t -"
threads "$(thread dev false)"
ok "only the author's own thread open -> merge path" "$(live)" merge-path
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Left open.\n<!-- loopd-thread: Q1 -->", author:{login:"dev"}}]}' <<<"$(thread example-user-007 false)")"
TQ="$TMP/tq.md"; printf -- '---\nopen_questions:\n  - "Q1: which way?"\n---\n' > "$TQ"
ok "the one open thread waits on Q1, open in --record -> hold" "$("$SCRIPT" 42 --repo acme/widgets --record "$TQ" 2>/dev/null)" hold
ok "…the thread record keeps its mark for --audit" "$(tail -n 1 "$B/.loopd/.pr-cache/threads_acme_widgets_42.txt")" "thread: https://example.invalid/t Q1"
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"<!-- loopd-thread: Q1 -->", author:{login:"example-user-008"}}]}' <<<"$(thread example-user-007 false)")"
ok "…a marker by anyone but the PR author counts for nothing" "$("$SCRIPT" 42 --repo acme/widgets --record "$TQ" 2>/dev/null)" implementer-round
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Left open.\n<!-- loopd-thread: Q1 -->", author:{login:"dev"}}]}' <<<"$(thread example-user-007 false)")"
printf -- '---\nopen_questions: ["Q1: which way?"]\n---\n' > "$TQ"
ok "…a flow-list open_questions holds the same way" "$("$SCRIPT" 42 --repo acme/widgets --record "$TQ" 2>/dev/null)" hold
printf -- '---\nopen_questions:\n  - "Q1: which way? --- left"\n---\n' > "$TQ"
ok "…Q1 answered -> implementer round" "$("$SCRIPT" 42 --repo acme/widgets --record "$TQ" 2>/dev/null)" implementer-round
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Out of scope.\n<!-- loopd-thread: declined -->", author:{login:"dev"}}]}' <<<"$(thread example-user-007 false)")"
ok "a human thread left open as declined -> hold, no implementer round" "$(live)" hold
ok "…the thread record marks it declined" "$(tail -n 1 "$B/.loopd/.pr-cache/threads_acme_widgets_42.txt")" "thread: https://example.invalid/t declined"
threads "$("$REAL_JQ" -c '.marks = {nodes:[{body:"Out of scope.\n<!-- loopd-thread: declined -->", author:{login:"dev"}}, {body:"Please reconsider", author:{login:"example-user-007"}}]}' <<<"$(thread example-user-007 false)")"
ok "…the reviewer replied after the decline -> implementer round" "$(live)" implementer-round
threads true "$(thread example-user-007 true)"
ok "over 100 threads, none open on page 1 -> unknown, hold" "$(live)" hold
ok "…--threads exits 2" "$("$RCS" 42 --repo acme/widgets --threads >/dev/null 2>&1; echo $?)" 2
threads; "$REAL_JQ" -c '.data.repository.pullRequest.headRefOid = "0000000000000000000000000000000000000000"' "$FIX/threads_json" > "$FIX/t" && mv "$FIX/t" "$FIX/threads_json"
ok "the head moved under the thread read -> unknown, hold" "$(live)" hold
ok "--threads at a head that is not the PR's -> unknown" "$("$RCS" 42 --repo acme/widgets --head "$X" --threads >/dev/null 2>&1; echo $?)" 2
ok "--threads refuses --reviewer (usage)" "$("$RCS" 42 --repo acme/widgets --threads --reviewer qa-bot >/dev/null 2>&1; echo $?)" 2

echo "== live: a failed thread read holds =="
reviewed_at_x; printf '[]\n' > "$FIX/reviews_json"; printf '{"coderabbitRounds": 0, "qaRounds": 0}\n' > "$B/instance.config.json"
ok "guard: 0/0, the read answers 0 -> merge path" "$(live)" merge-path
: > "$FIX/threads_fail"
ok "0/0, the thread read fails -> hold, never merge path" "$(live)" hold
ok "…--merge-row prints nothing and exits 2" "$(mrow)" rc=2
ok "…--clear answers unknown (exit 2)" "$(clear | tail -n 1)" rc=2
rm -f "$FIX/threads_fail"
reviewed_at_x; cmpf ahead "$(f modified a.sh 6 2)"
ok "guard: the real last-round waiver path clears" "$(clear | tr '\n' ' ')" "last-round rc=0 "
: > "$FIX/threads_fail"
ok "…the same waiver path, the thread read fails -> exit 2, no line" "$(clear | tail -n 1)/$(grep -c '^last-round ' "$RCPT" 2>/dev/null || true)" rc=2/1
rm -f "$FIX/threads_fail"

echo
echo "== a configured reviewer: asked once per head, waited on, then QA (D5-D7, D11, D15-D17) =="
cfgd="rk=configured rl=example-user-007 crr=1 qar=1 crd=0 qad=0"
for e in 3 4 8; do
  ok "exit $e, no trigger at this head -> request-review" "$(d rc=$e $cfgd req=no)" request-review
  ok "…the trigger younger than reviewerWaitMinutes -> hold" "$(d rc=$e $cfgd req=yes)" hold
  ok "…older -> dispatch QA" "$(d rc=$e $cfgd req=expired)" dispatch-qa
done
ok "past its last round, exit 3 -> merge path" "$(d rc=3 rk=configured rl=example-user-007 crr=1 qar=1 crd=1 qad=0)" merge-path
ok "the wait passed and qaRounds 0 -> hold for the human" "$(d rc=3 rk=configured rl=example-user-007 crr=1 qar=0 crd=0 qad=0 req=expired)" hold
ok "req on a CodeRabbit repo is unknown input (exit 2)" "$("$SCRIPT" --decide thr=0 rc=4 $base req=expired >/dev/null 2>&1; echo $?)" 2
ok "D7: the reason names the login" "$("$SCRIPT" --decide thr=0 rc=3 $cfgd 2>&1 >/dev/null | grep -c 'no example-user-007 review at this head')" 1
echo "== a repo resolved to qa-reviewer never merges unreviewed (D6) =="
ok "rk=qa, exit 8 -> dispatch QA" "$(d rc=8 rk=qa crr=1 qar=1 crd=0 qad=0)" dispatch-qa
ok "…a review at the head too -> dispatch QA" "$(d rc=0 rk=qa crr=1 qar=1 crd=0 qad=0)" dispatch-qa
ok "rk=qa, qaRounds 0 -> hold, never zero-zero" "$(d rc=8 rk=qa crr=0 qar=0 crd=0 qad=0)" hold
ok "rk=qa, qaRounds 0, a refusal -> hold, never qa-zero" "$(d rc=1 class=declined rk=qa crr=1 qar=0 crd=0 qad=0)" hold

echo "== live, a configured reviewer =="
B="$TMP/bundle3"; mkdir -p "$B"; export CLAUDE_PROJECT_DIR="$B"
DAVE='{"reviewers": {"acme/widgets": {"login": "example-user-007", "trigger": "@example-user-007 review"}}}'
T0="2020-06-01T00:00:00Z"; E0="$("$REAL_JQ" -n --arg t "$T0" '$t | fromdateiso8601')"
export ARGLOG="$TMP/argv"; STAGE2="$TMP/stage2"; mkdir -p "$STAGE2"
for s in "$REPO"/plugin/scripts/*; do ln -s "$s" "$STAGE2/"; done
rm "$STAGE2/review-clearance.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$ARGLOG"\nexec "%s" "$@"\n' "$REPO/plugin/scripts/review-clearance.sh" > "$STAGE2/review-clearance.sh"
chmod +x "$STAGE2/review-clearance.sh"
fresh() { # a configured-reviewer PR at H, pushed at T0, no artifacts
  printf '%s\n' "$DAVE" > "$B/instance.config.json"; rm -rf "$B/.loopd/.reviewer-cache"
  rm -f "$FIX/threads_json" "$FIX/threads_fail" "$FIX/checks_json" "$FIX/detect_json" "$ARGLOG"
  "$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h, headRefName:"fix/b",
    headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main",
    isCrossRepository:false, author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
  printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"; printf '[]\n' > "$FIX/reviews_json"; printf '[]\n' > "$FIX/comments_json"
  "$REAL_JQ" -n --arg h "$H" --arg t "$T0" '[{activity_type:"push", after:$h, timestamp:$t}]' > "$FIX/activity_json"
}
asked() { # <login> <created_at> — a comment carrying the trigger
  "$REAL_JQ" --arg l "$1" --arg t "$2" '. + [{user:{login:$l}, body:"@example-user-007 review", created_at:$t}]' \
    "$FIX/comments_json" > "$FIX/c" && mv "$FIX/c" "$FIX/comments_json"
}
at() { REVIEW_NEXT_NOW="$((E0 + $1))" "$STAGE2/review-next.sh" 42 --repo acme/widgets 2>"$TMP/live.err"; }
fresh
ok "no trigger at this head -> request-review, one token" "$(at 60 | tr '\n' ' ')" "request-review "
ok "…clearance asked with --reviewer <login>" "$(grep -cFx -- "42 --repo acme/widgets --head $H --reviewer example-user-007" "$ARGLOG")" 1
ok "…the reason names the login" "$(grep -c 'no example-user-007 review at this head' "$TMP/live.err")" 1
asked dev 2020-06-01T00:01:00Z
ok "the tick's trigger 9 minutes old -> hold" "$(at 600)" hold
ok "…61 minutes old, no reply (reviewerWaitMinutes 60) -> dispatch QA" "$(at 3720)" dispatch-qa
printf '%s\n' "$DAVE" | "$REAL_JQ" '. + {reviewerWaitMinutes: 120}' > "$B/instance.config.json"
ok "…reviewerWaitMinutes 120 -> still hold" "$(at 3720)" hold
fresh; asked dev 2019-12-31T00:00:00Z
ok "a trigger before this head's push -> request-review again" "$(at 600)" request-review
fresh; asked example-user-007 2020-06-01T00:01:00Z
ok "the reviewer's own reply quoting it is no request (D20)" "$(at 600)" request-review
fresh; "$REAL_JQ" -n --rawfile b "$FIXTURES/rate-limit-refusal.pr30.md" '[{user:{login:"coderabbitai[bot]"}, body:$b}]' > "$FIX/comments_json"
ok "D11: CodeRabbit's rate-limit refusal does not hold it" "$(at 600)" request-review
fresh; "$REAL_JQ" -n --arg h "$H" --rawfile b "$TMP/review.md" \
  '[{user:{login:"coderabbitai[bot]"}, state:"COMMENTED", commit_id:$h, body:$b}]' > "$FIX/reviews_json"
ok "Q14: a CodeRabbit review at the head -> merge path, no trigger" "$(at 600)" merge-path
fresh; printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"
"$REAL_JQ" -n --arg x "$X" --rawfile b "$TMP/review.md" \
  '[{user:{login:"example-user-007"}, state:"COMMENTED", commit_id:$x, body:$b}]' > "$FIX/reviews_json"
cmpf ahead "$(f modified a.sh 6 2)"
ok "its round at X, a fix after it -> merge path" "$(at 600)" merge-path
ok "…--clear pins its review object and clears as last-round" "$(clear | tr '\n' ' ')" "last-round rc=0 "

echo "== live, the reviewer kind always reaches the decision (D22) =="
fresh; printf '{}\n' > "$B/instance.config.json"
printf '%s\n' '{"data":{"repository":{"yaml":null,"yml":null,"pullRequests":{"nodes":[]}}}}' > "$FIX/detect_json"
ok "no entry, no CodeRabbit evidence, no artifact -> dispatch QA, not hold" "$(at 600)" dispatch-qa
printf '{"qaRounds": 0}\n' > "$B/instance.config.json"
ok "…with qaRounds 0 -> hold for the human" "$(at 600)" hold
rm -rf "$B/.loopd/.reviewer-cache"; rm -f "$FIX/detect_json"; printf '{}\n' > "$B/instance.config.json"
ok "guard: CodeRabbit evidence, no entry, no artifact -> hold as today" "$(at 600)" hold

echo
echo "== a merge-path whose base is not the default branch (D239, D240) =="
B="$TMP/bundle4"; mkdir -p "$B/projects/p/tasks"; export CLAUDE_PROJECT_DIR="$B"
TP=projects/p/tasks/task-001-x.md; TK="$B/$TP"; L42="[widgets#42](https://github.com/acme/widgets/pull/42)"
HD="$B/.loopd/.step4-holds"; RCPT="$("$REPO/plugin/scripts/clearance-receipt.sh" path --bundle "$B" --repo acme/widgets --pr 42 --head "$H")"
stacked() { # <base> [<json array of the PRs whose head is that base>] — a 0/0 PR at H on <base>
  fresh; printf '{"coderabbitRounds": 0, "qaRounds": 0}\n' > "$B/instance.config.json"
  rm -f "$FIX/no_repo" "$FIX/default" "$FIX/stack_json" "$FIX/stack_log" "$RCPT"; rm -rf "$HD"
  printf -- '---\ntype: Task\nstatus: in-review\n---\n\n# Notes\n' > "$TK"
  "$REAL_JQ" --arg b "$1" '.baseRefName = $b' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
  [ -z "${2:-}" ] || printf '%s\n' "$2" > "$FIX/stack_json"
}
lower() { # <number> <open|closed> <merged_at json> [<head repo>] — one PR whose head is stack/a
  "$REAL_JQ" -cn --argjson n "$1" --arg s "$2" --argjson m "$3" --arg r "${4:-acme/widgets}" \
    '{number:$n, state:$s, merged_at:$m, head:{ref:"stack/a", repo:{full_name:$r}}}'
}
MERGED='"2026-01-01T00:00:00Z"'
nx() { "$SCRIPT" 42 --repo acme/widgets "$@" 2>"$TMP/nx.err" | tr '\n' ' '; echo "rc=${PIPESTATUS[0]}"; }
why() { grep -cFx -- "review-next: $1" "$TMP/nx.err"; }
stacked main
ok "guard: the default base -> merge path, as today" "$(nx)" "merge-path rc=0"
ok "…with no read of the PRs by head" "$([ -e "$FIX/stack_log" ] && echo read || echo none)" none
stacked stack/a "[$(lower 41 closed "$MERGED")]"
ok "the lower PR merged, the base orphaned -> implementer round" "$(nx)" "implementer-round rc=0"
ok "…the reason names both branches and the route" "$(why 'base is stack/a, not main: retarget to main and rebase first')" 1
ok "…one read, of the PRs whose head is the base in this repository" "$(cat "$FIX/stack_log")" \
   'repos/acme/widgets/pulls?state=all&head=acme%3Astack%2Fa&per_page=100'
ok "…counted on the task with --record" "$(nx --record "$TK")/$(grep -c '^stall_count: 1$' "$TK")/$(grep -c '^last_blocker: "base-not-default"$' "$TK")" "implementer-round rc=0/1/1"
ok "…a second at the same head escalates: hold, no second round" "$(nx --record "$TK")/$(grep -c '^status: blocked$' "$TK")" "hold rc=0/1"
ok "…naming the task doc to commit" "$(why "stalled: a retarget round already ran at this base: commit $TK")" 1
stacked stack/a "[$(lower 41 closed "$MERGED")]"; nx >/dev/null
ok "…without --record nothing is counted, and the answer repeats" "$(nx)/$(grep -c stall_count "$TK")" "implementer-round rc=0/0"
stacked stack/a "[$(lower 41 open null)]"
ok "the lower PR still open, a stack in progress -> hold" "$(STEP4_HOLD_NOW=1000 nx)" "hold rc=0"
ok "…naming the lower PR" "$(why 'base is stack/a, not main: stack in progress, waits for [widgets#41](https://github.com/acme/widgets/pull/41)')" 1
ok "…marked for the 60-minute retry quota uses" "$(tr '\t' ' ' < "$HD/quota_acme_widgets_42" 2>/dev/null)" "quota acme/widgets#42 4600 1 live"
ok "…and nothing counted" "$(grep -c stall_count "$TK")" 0
stacked stack/a "[$(lower 40 closed "$MERGED"),$(lower 41 open null)]"
ok "an open PR on a head an older PR merged from -> hold, not a round" "$(nx)" "hold rc=0"
stacked main; "$S4" set quota 'acme/widgets#42' --instance "$B"
ok "back on the default base the quota mark clears" "$(nx)/$(ls "$HD" | wc -l | tr -d ' ')" "merge-path rc=0/0"
stacked release/1 '[]'
ok "a release branch, no PR with that head -> hold for the owner" "$(nx)/$(why 'base is release/1, not main, and no merged PR has release/1 as its head: hold for the owner')" "hold rc=0/1"
ok "…unmarked" "$(ls "$HD" 2>/dev/null | wc -l | tr -d ' ')" 0
stacked stack/a "[$(lower 41 closed null)]"
ok "the lower PR closed unmerged -> hold for the owner" "$(nx)/$(grep -c 'hold for the owner' "$TMP/nx.err")" "hold rc=0/1"
stacked stack/a "[$(lower 41 closed "$MERGED" forker/widgets)]"
ok "a merged PR from a fork's same-named branch is not the lower PR -> hold for the owner" "$(nx)/$(grep -c 'hold for the owner' "$TMP/nx.err")" "hold rc=0/1"
stacked stack/a "[$(lower 42 closed "$MERGED")]"
ok "the PR itself is never its own lower PR" "$(nx)" "hold rc=0"
stacked stack/a "[$(lower 41 closed "$MERGED")]"
"$REAL_JQ" '.isCrossRepository = true' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
ok "a cross-repository head on an orphaned base -> hold for the owner, never a round" \
   "$(nx --record "$TK")/$(why 'base is stack/a, not main, and the head is in another repository: hold for the owner')/$(grep -c stall_count "$TK")" "hold rc=0/1/0"
"$REAL_JQ" 'del(.isCrossRepository)' "$FIX/pr_json" > "$FIX/p" && mv "$FIX/p" "$FIX/pr_json"
ok "…unread whether it is one -> unknown" "$(nx)" "hold rc=2"
stacked stack/a "[$(lower 41 closed "$MERGED")]"; : > "$FIX/no_repo"
ok "the default branch unread -> hold, exit 2, never merge path" "$(nx)/$(why 'the default branch of acme/widgets is unreadable — holding')" "hold rc=2/1"
ok "…--merge-row prints nothing, exit 2" "$(nx --merge-row "$TP")" "rc=2"
ok "…--clear is unknown too" "$(nx --clear)/$([ -f "$RCPT" ] && echo yes || echo no)" "hold rc=2/no"
stacked main; : > "$FIX/no_repo"
ok "…the same on a PR based on main: unread is never the default" "$(nx)" "hold rc=2"
stacked main; echo null > "$FIX/default"
ok "a repo read that names no default branch -> unknown" "$(nx)" "hold rc=2"
stacked stack/a
ok "the PRs by head unread -> hold, exit 2" "$(nx)/$(why 'the PRs whose head is stack/a are unreadable — holding')" "hold rc=2/1"
stacked 'stack/a;b' '[]'
ok "a base name outside [A-Za-z0-9._/-] prints as (unprintable)" "$(nx)/$(grep -c 'base is (unprintable), not main' "$TMP/nx.err")/$(grep -c ';b' "$TMP/nx.err")" "hold rc=0/1/0"
stacked stack/a "[$(lower 41 closed "$MERGED")]"; printf '{}\n' > "$B/instance.config.json"; : > "$FIX/no_repo"
printf '%s\n' '{"data":{"repository":{"yaml":null,"yml":null,"pullRequests":{"nodes":[]}}}}' > "$FIX/detect_json"
ok "any other answer is unchanged and reads no base: dispatch-qa on a non-default base" "$(nx)/$([ -e "$FIX/stack_log" ] && echo read || echo none)" "dispatch-qa rc=0/none"
rm -rf "$B/.loopd/.reviewer-cache"

echo "== --merge-row and --clear on a non-default base =="
stacked stack/a "[$(lower 41 open null)]"; printf '[{"name":"CI","bucket":"fail"}]\n' > "$FIX/checks_json"
ok "--merge-row, stack in progress: a base-open held line and the branch names, before any check is read" "$(nx --merge-row "$TP")" \
   "--held $TP=base-open $L42 --note $TP=base is stack/a, not main: stack in progress, waits for [widgets#41](https://github.com/acme/widgets/pull/41) rc=1"
ok "…marking nothing" "$(ls "$HD" 2>/dev/null | wc -l | tr -d ' ')" 0
stacked stack/a "[$(lower 41 closed "$MERGED")]"
ok "--merge-row, base orphaned: a base-not-default held line" "$(nx --merge-row "$TP")" \
   "--held $TP=base-not-default $L42 --note $TP=base is stack/a, not main: retarget to main and rebase first rc=1"
ok "…counting no round" "$(grep -c stall_count "$TK")" 0
stacked release/1 '[]'
ok "--merge-row, a release branch: base-not-default too" "$(nx --merge-row "$TP" | cut -d' ' -f1,2)" "--held $TP=base-not-default"
stacked main
ok "--merge-row on the default base prints its --merge line as today" "$(nx --merge-row "$TP" | cut -d' ' -f1-5)" "--merge $TP=$L42 · head $H"
ok "--clear on the default base clears as zero-zero" "$(nx --clear)" "zero-zero rc=0"
stacked stack/a "[$(lower 41 closed "$MERGED")]"
ok "--clear on a non-default base holds, with no receipt line" "$(nx --clear)/$(why 'hold for the human: base is stack/a, not main: retarget to main and rebase first')/$([ -f "$RCPT" ] && echo yes || echo no)" "rc=1/1/no"
ok "--decide reads no base" "$(sed -n '/^decide() {/,/^}/p' "$SCRIPT" | grep -c 'default_branch\|baseRefName\|judge')" 0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
