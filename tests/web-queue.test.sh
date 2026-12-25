#!/usr/bin/env bash
# web-queue.test.sh — plugin/scripts/web-queue.sh, the decision queue a live tick consumes:
# the strict schema (`ok` and `overturn` only), a leftover entry of a type the retired board
# page wrote refused with a final verdict and never run, one consumer under the tick lock,
# the durable ledger (no replay, SNAPSHOT.json deleted or not), the window, and the D<n>
# answers queued from the command line.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/plugin/scripts/bundle-paths.sh"
WQ="$REPO/plugin/scripts/web-queue.sh"
command -v python3 >/dev/null 2>&1 || { echo "  (python3 absent — skipped)"; echo "pass=0 fail=0"; exit 0; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/web-queue.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s (want %s, got %s)\n' "$1" "$3" "$2"; fail=$((fail+1)); fi; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 AWAITING_GH_READ=off
ANS="$REPO/plugin/scripts/answer.sh"; FOLD="$REPO/plugin/scripts/fold-answers.sh"; LOCK="$REPO/plugin/scripts/tick-lock.sh"
PM="projects/plan/project.md"; T1="projects/plan/tasks/task-001.md"
N=0
dfix() { # [<autonomy>] -> a git bundle in $D with D1-D3 unanswered, under the live tick tick-T
  D="$TMP/d$((++N))"; mkdir -p "$D/projects/plan/tasks" "$D/$AB_DIR"
  printf '{ "org": "fixture-org", "ownerGithubUser": "example-user-007", "people": { "example-user-007": "u7@example.com" } }\n' > "$D/instance.config.json"
  printf '/.loopd/\n' > "$D/.gitignore"
  { printf -- '---\ntype: Project\ntitle: "Plan Seven"\nkind: build\nstatus: active\nautonomy: %s\ndecisions:\n' "${1:-gated}"
    for i in 1 2 3; do printf '  - "D%d: choice %d — alternatives: none; why: test; reversible: yes"\n' "$i" "$i"; done
    printf -- 'acknowledged_decisions:\n  - "2026-11-20T10:00:00Z by example-user-007 · D9: an earlier choice --- ok"\n---\n'; } > "$D/$PM"
  git -C "$D" init -q -b main; git -C "$D" config user.name "Example Human"; git -C "$D" config user.email t@example.com
  git -C "$D" add -A; git -C "$D" commit -qm init
  : > "$D/$AB_AWAITING"; ticklock
}
qtask() { # task-001 with Q1 open, committed
  printf -- '---\ntype: Task\ntitle: One\nkind: build\nstatus: draft\nacceptance_criteria: [ "c" ]\nopen_questions: [ "Q1: which region?" ]\nanswered_questions: [ ]\n---\n\n## Question details\n\n### Q1\nRecommendation: eu\nOptions:\n1. eu\n' > "$D/$T1"
  git -C "$D" add -A; git -C "$D" commit -qm task
}
ticklock() { bash "$LOCK" acquire --instance "$D" --claimant tick-T >/dev/null 2>&1; bash "$LOCK" acquire --instance "$D" --as tick --agent project-manager --claimant tick-T >/dev/null 2>&1; }
add() { printf '%s' "$1" | bash "$WQ" append --ok --from example-user-007 --instance "$D"; }
rc() { "$@" >/dev/null 2>&1; echo $?; }
consume() { bash "$WQ" consume --instance "$D" "$@" 2>&1; }
q() { ( cd "$D" && bash "$ANS" --queue "$PM" "$@" 2>&1 ); }
tick() { consume --claimant tick-T | cut -d' ' -f2 | paste -sd' ' -; }
dec() { bash "$FOLD" --list "$D/$PM" decisions | sed -n "s/^$1: .* --- //p"; }
edit() { perl -pi -e "$1" "$D/$PM" && git -C "$D" commit -qam edit; }
commits() { git -C "$D" rev-list --count HEAD; }
stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }
hash1() { H="$(bash "$FOLD" --hash D1 "$D/$PM" | sed -n 1p)"; K='{"type":"ok","id":"ID","task":"projects/plan/project.md","q":"D1","shown":"'$H'"'; }
raw() { mkdir -p "$D/$(dirname "$AB_QUEUE")"; printf '%s\n' "$1" >> "$D/$AB_QUEUE"; }

echo "== 1. strict schema, refused at append =="
dfix; hash1
V='{"type":"overturn","id":"ID","task":"projects/plan/project.md","q":"D1","shown":"'$H'",'
while IFS= read -r bad; do
  ok "refused: $(printf '%s' "$bad" | cut -c1-60)" "$(rc add "$bad")" 1
done <<EOF
${K/ID/short}}
${K/ID/aaaaaaaa},"text":"no"}
{"type":"ok","id":"aaaaaaaa","task":"projects/plan/project.md","q":"D1"}
{"type":"ok","id":"aaaaaaaa","task":"../etc/passwd","q":"D1","shown":"$H"}
{"type":"ok","id":"aaaaaaaa","task":"projects/plan/project.md","q":"Q1","shown":"$H"}
{"type":"ok","id":"aaaaaaaa","task":"projects/plan/project.md","q":"D1","shown":"abc"}
${V/ID/aaaaaaaa}"text":"$(printf 'x%.0s' $(seq 1 2001))"}
${V/ID/aaaaaaaa}"text":"bell\\u0007"}
${K/ID/aaaaaaaa},"ts":"2026-01-01T00:00:00Z"}
${K/ID/aaaaaaaa},"from":"example-user-008"}
{"type":"more","id":"aaaaaaaa","task":"plan/task-001","q":"Q1"}
{"type":"unblock","id":"aaaaaaaa"}
{"type":"board","id":"aaaaaaaa","on":true}
{"type":"shell","id":"aaaaaaaa"}
[1]
not json
EOF
while IFS='|' read -r why bad; do
  ok "refused, $why: $(printf '%s' "$bad" | cut -c1-60)" "$(add "$bad")" "refused: $why"
done <<EOF
text carries a control character|${V/ID/aaaaaaa1}"text":"c1 \\u0080"}
text carries a control character|${V/ID/aaaaaaa2}"text":"c1 \\u0085 nel"}
text carries a control character|${V/ID/aaaaaaa3}"text":"c1 \\u0090"}
text carries a control character|${V/ID/aaaaaaa4}"text":"c1 \\u009f"}
answer is no longer queued: the board page that wrote it is retired|{"type":"answer","id":"aaaaaaa5","task":"plan/task-001","q":"Q1","option":1}
new-project is no longer queued: the board page that wrote it is retired|{"type":"new-project","id":"aaaaaaa6","title":"t","what":"w","who":"p","doneWhen":"d","repo":"lunch"}
EOF
ok "unblock says why it is not in v1" "$(add '{"type":"unblock","id":"aaaaaaaa"}' | grep -c 'not queued in v1')" 1
ok "nothing refused reached the queue" "$(cat "$D/$AB_QUEUE" 2>/dev/null | wc -l | tr -d ' ')" 0
ok "a duplicate id is refused" "$(rc add "${K/ID/dddddddd}}")$(rc add "${K/ID/dddddddd}}")" 01
ok "the queue directory ignores itself" "$(cat "$D/$(dirname "$AB_QUEUE")/.gitignore")" "*"
: > "$D/.gitignore"
ok "…so neither queue nor ledger can be staged" "$(git -C "$D" status --porcelain -- "$AB_DIR/.queue" | wc -l | tr -d ' ')" 0
git -C "$D" checkout -q -- .gitignore
ok "pending counts it" "$(bash "$WQ" pending --instance "$D")" 1

echo "== 2. one consumer, under the tick lock =="
mv "$D/$AB_LOCK" "$TMP/lock.held"
ok "no tick lock: exit 4, nothing run" "$(rc bash "$WQ" consume --instance "$D")|$(dec D1)" "4|"
mv "$TMP/lock.held" "$D/$AB_LOCK"
python3 -c 'import fcntl,sys,time;f=open(sys.argv[1],"w");fcntl.flock(f,fcntl.LOCK_EX);time.sleep(4)' "$D/$(dirname "$AB_QUEUE")/.consume.lock" &
HOLD=$!; ( sleep 10; kill "$HOLD" 2>/dev/null ) >/dev/null 2>&1 &
sleep 1
ok "a second consumer: exit 3, nothing run" "$(rc bash "$WQ" consume --instance "$D")|$(dec D1)" "3|"
wait "$HOLD" 2>/dev/null
ok "the lock free: the entry is saved" "$(consume --claimant tick-T)|$(dec D1)" "dddddddd saved|ok"

echo "== 3. a leftover entry of a dropped type: a final refused verdict, never run =="
dfix; qtask; hash1
raw '{"type":"answer","id":"leftans1","task":"plan/task-001","q":"Q1","option":1,"ts":"'"$(stamp)"'","from":"x"}'
raw '{"type":"more","id":"leftmor1","task":"plan/task-001","q":"Q1","ts":"'"$(stamp)"'","from":"x"}'
raw '{"type":"new-project","id":"leftnew1","title":"Lunch","what":"w","who":"p","doneWhen":"d","repo":"lunch","ts":"'"$(stamp)"'","from":"x"}'
raw '{"type":"ok","id":"keptok01","task":"projects/plan/project.md","q":"D1","shown":"'$H'","ts":"'"$(stamp)"'","from":"x"}'
ok "fixture: four entries pending" "$(bash "$WQ" pending --instance "$D")" 4
ok "each dropped type is refused, the ok beside them is saved" \
  "$(consume --claimant tick-T | tr '\n' ' ')" "leftans1 refused leftmor1 refused leftnew1 refused keptok01 saved "
ok "…nothing ran for the three: Q1 still open, no project made, one commit for the ok" \
  "$(grep -c 'Q1: which region? ---' "$D/$T1")|$(ls "$D/projects" | tr '\n' ' ')|$(commits)" "0|plan |3"
ok "…pending is back to 0" "$(bash "$WQ" pending --instance "$D")|$(wc -l < "$D/$AB_QUEUE" | tr -d ' ')" "0|0"
ok "…each verdict is final in the ledger, with no claim before it" \
  "$(grep -c '"verdict": "refused"' "$D/$AB_QUEUE_LEDGER")|$(grep -c '"verdict": "claimed"' "$D/$AB_QUEUE_LEDGER")" "3|1"
ok "…and status serves it" \
  "$(bash "$WQ" status --instance "$D" | python3 -c 'import json,sys; c=json.load(sys.stdin)["consumed"]; print(c["leftans1"], c["leftmor1"], c["leftnew1"])')" "refused refused refused"
ok "a second consume runs nothing" "$(consume --claimant tick-T)|$(commits)" "|3"

echo "== 4. no replay: the ledger, not SNAPSHOT.json =="
dfix; hash1
add "${K/ID/llllllll}}" >/dev/null
cp "$D/$AB_QUEUE" "$TMP/queue.copy"
consume --claimant tick-T >/dev/null
ok "consumed entries leave the queue" "$(wc -l < "$D/$AB_QUEUE" | tr -d ' ')|$(bash "$WQ" pending --instance "$D")" "0|0"
L1="$(cat "$D/$AB_QUEUE_LEDGER")"
cp "$TMP/queue.copy" "$D/$AB_QUEUE"
ok "the same entry queued again runs nothing" "$(consume --claimant tick-T)|$(commits)" "|2"
rm -f "${D:?}/${AB_SNAPSHOT:?}"; cp "$TMP/queue.copy" "$D/$AB_QUEUE"
ok "…nor with SNAPSHOT.json deleted" "$(consume --claimant tick-T)|$(commits)" "|2"
ok "the ledger did not change" "$(cat "$D/$AB_QUEUE_LEDGER")" "$L1"
ok "the ledger is its own file, never SNAPSHOT.json" "$(grep -c 'llllllll' "$D/$AB_QUEUE_LEDGER")|$AB_QUEUE_LEDGER" "2|$AB_DIR/.queue/consumed.jsonl"
ok "status serves the verdict" "$(bash "$WQ" status --instance "$D")" '{"consumed": {"llllllll": "saved"}}'

echo "== 5. the window, stamped by the writer =="
dfix; hash1
old="$(python3 -c 'import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(hours=25)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
new="$(python3 -c 'import datetime as d;print((d.datetime.now(d.timezone.utc)+d.timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
raw '{"type":"ok","id":"oldoldol","task":"projects/plan/project.md","q":"D1","shown":"'$H'","ts":"'$old'","from":"x"}'
raw '{"type":"ok","id":"newnewne","task":"projects/plan/project.md","q":"D2","shown":"'$H'","ts":"'$new'","from":"x"}'
raw '{"type":"ok","id":"nostampx","task":"projects/plan/project.md","q":"D3","shown":"'$H'"}'
ok "older than 24 hours, from the future, or unstamped: refused" \
  "$(consume --claimant tick-T | tr '\n' ' ')" "oldoldol expired newnewne expired nostampx invalid "
ok "…and nothing ran" "$(commits)|$(dec D1)" "1|"

echo "== 6. a half-run entry is closed, never re-run =="
dfix; hash1
add "${K/ID/hhhhhhhh}}" >/dev/null
printf '{"at":"x","id":"hhhhhhhh","verdict":"claimed"}\n' > "$D/$AB_QUEUE_LEDGER"
ok "a claim with no verdict reads interrupted" "$(consume --claimant tick-T)|$(commits)" "hhhhhhhh interrupted|1"

echo "== 7. a line with no valid id is reported, never run =="
dfix; hash1
raw '{"type":"ok","task":"projects/plan/project.md","q":"D1","shown":"'$H'","ts":"'"$(stamp)"'","from":"x"}'
raw '{"type":"ok","id":"short","task":"projects/plan/project.md","q":"D1","shown":"'$H'"}'
raw 'not json'
ok "each id-less line prints one verdict, and nothing ran" \
  "$(consume --claimant tick-T | tr '\n' ' ')|$(commits)" "no-id invalid no-id invalid no-id invalid |1"
ok "…and leaves the queue, so it is reported once" "$(wc -l < "$D/$AB_QUEUE" | tr -d ' ')|$(consume --claimant tick-T)" "0|"

echo "== 8. D<n> answers queued from the command line: queue order, last wins, already answered, changed =="
dfix
q D2 --text "SECRET-CANARY two stores" >/dev/null; q D1 ok >/dev/null; q D3 --text "three" >/dev/null
ok "three queued D<n> wait, no document changed" "$(bash "$WQ" pending --instance "$D")|$(git -C "$D" status --porcelain | wc -l | tr -d ' ')|$(git -C "$D" rev-list --count HEAD)" "3|0|1"
ok "consume applies each, in queue order" "$(tick)|$(git -C "$D" log --reverse --format=%s | tail -n +2 | paste -sd, -)" \
   "saved saved saved|docs: overturn D2 on plan,docs: acknowledge D1 on plan,docs: overturn D3 on plan"
ok "…with the words queued" "$(dec D1)|$(dec D2)|$(dec D3)" "ok|SECRET-CANARY two stores|three"
dfix
q D1 ok >/dev/null; q D1 --text "use two" >/dev/null
ok "two entries for one D<n>: the first replaced, the last applied" "$(tick)|$(dec D1)" "replaced saved|use two"
dfix
q D1 --text "use two" >/dev/null; q D1 ok >/dev/null
ok "…an ok after an overturn wins too" "$(tick)|$(dec D1)" "replaced saved|ok"
dfix; q D1 --text "use two" >/dev/null; edit 's/(D1: .*)"$/$1 --- ok"/'; h="$(cksum < "$D/$PM")"
ok "an overturn of a D<n> answered since: already-answered, unrun" "$(tick)|$([ "$h" = "$(cksum < "$D/$PM")" ] && echo same)" "already-answered|same"
dfix; q D1 --text "use two" >/dev/null
perl -0pi -e 's/  - "D1: [^\n]*\n//; s/(acknowledged_decisions:\n)/$1  - "2026-12-01T00:00:00Z by example-user-007 · D1: choice 1 --- ok"\n/' "$D/$PM"; git -C "$D" commit -qam folded
ok "…and so is one already folded away" "$(tick)" already-answered
dfix; q D1 --text "use two" >/dev/null; edit 's/D1: choice 1/D1: choice one/'
ok "an overturn of a D<n> reworded since: mismatch, nothing written" "$(tick)|$(dec D1)" "mismatch|"
dfix; q D1 --text "SECRET-CANARY" >/dev/null
ok "consume never prints an overturn's text, nor does oks" "$(bash "$WQ" oks --instance "$D" | tr '\t' '|')|$(consume --claimant tick-T | grep -c CANARY)" "$PM|D1|pending|overturn|0"
dfix; mkdir -p "$(dirname "$D/$AB_QUEUE_LEDGER")"
printf '{"id":"old-entry-1","verdict":"mismatch","at":"2026-12-14T10:00:00Z","task":"%s","q":"D1"}\n' "$PM" > "$D/$AB_QUEUE_LEDGER"
ok "a ledger line written before type existed reads as an ok" "$(bash "$WQ" oks --instance "$D" | tr '\t' '|')" "$PM|D1|mismatch|ok"
bash "$REPO/plugin/scripts/build-awaiting.sh" --instance "$D" >/dev/null 2>&1
ok "…and still marks its review row" "$(grep -c ' · D1: .* · queued ok mismatch: reply ok again$' "$D/$AB_AWAITING")" 1

echo "== 9. an overturn needs the command line's flag, so no page can post one =="
dfix; H="$(bash "$FOLD" --hash D1 "$D/$PM" | sed -n 1p)"
O='{"type":"overturn","id":"ID","task":"projects/plan/project.md","q":"D1","shown":"'$H'","text":"no"}'
ok "append without --ok refuses an overturn" "$(printf '%s' "${O/ID/vvvvvvv1}" | bash "$WQ" append --from example-user-007 --instance "$D")|$(bash "$WQ" pending --instance "$D")" "refused: an overturn entry is the command line's to queue|0"
ok "…with it, queues one" "$(printf '%s' "${O/ID/vvvvvvv2}" | bash "$WQ" append --ok --from example-user-007 --instance "$D" >/dev/null; echo $?)|$(bash "$WQ" pending --instance "$D")" "0|1"

echo "== 10. a queued D<n> that recorded nothing is one Needs-you row until it is answered or queued again =="
render() { bash "$REPO/plugin/scripts/build-awaiting.sh" --instance "$D" >/dev/null 2>&1; }
rows() { grep -c "^\* 👉 \*\*do\*\* .*\[Plan Seven\](/$PM) · D1: your queued $1 ended $2, so nothing was recorded" "$D/$AB_AWAITING"; }
d1() { grep '^\* ' "$D/$AB_AWAITING" | grep -c ' · D1: '; }
end_as() { # <verdict> — drives the one queued entry to it
  case "$1" in
    mismatch) edit 's/D1: choice 1/D1: choice one/' ;;
    refused) printf '\n' >> "$D/$PM" ;;
    failed) chmod 000 "$D/$PM" ;;
    expired) perl -pi -e 's/"ts": "[^"]*"/"ts": "2020-01-01T00:00:00Z"/' "$D/$AB_QUEUE" ;;
    interrupted) printf '{"at":"x","id":"%s","verdict":"claimed"}\n' "$(sed -n 's/.*"id": "\([^"]*\)".*/\1/p' "$D/$AB_QUEUE")" > "$D/$AB_QUEUE_LEDGER" ;;
  esac
  tick; chmod 644 "$D/$PM"; git -C "$D" checkout -q -- "$PM"; render
}
for v in mismatch refused failed expired interrupted; do
  dfix; q D1 --text "SECRET-CANARY" >/dev/null
  ok "a queued overturn ended $v: its one row, never the text" "$(end_as $v)|$(rows overturn $v)|$(d1)|$(grep -c CANARY "$D/$AB_AWAITING")" "$v|1|1|0"
done
q D1 --text "again" >/dev/null; render
ok "queued again: that row is gone, the review row waits" "$(rows overturn interrupted)|$(grep -c ' D1: .*(recommended: wait — your overturn is queued' "$D/$AB_AWAITING")|$(d1)" "0|1|1"
ok "…and leaves the all-at-once line" "$(grep -c "^All items at once, with the recommendations: \`ok [0-9]* [0-9]*\`$" "$D/$AB_AWAITING")" 1
tick >/dev/null; render
ok "answered: no row names it" "$(d1)|$(dec D1)" "0|again"
dfix; q D1 ok >/dev/null; end_as mismatch >/dev/null
ok "a queued ok keeps its one marked review row" "$(rows ok mismatch)|$(grep -c ' · queued ok mismatch: reply ok again$' "$D/$AB_AWAITING")|$(d1)" "0|1|1"
dfix yolo; cp "$REPO/plugin-yolo/companion/AUTONOMY.md" "$D/AUTONOMY.md"
perl -pi -e 's/^\{ /{ "yoloKeepGuards": [], /' "$D/instance.config.json"; git -C "$D" add -A; git -C "$D" commit -qm yolo; render
ok "fixture: a project whose D<n> are information shows no review row" "$(d1)" 0
q D1 ok >/dev/null; end_as expired >/dev/null
ok "…and a queued ok that failed there still gets its row" "$(rows ok expired)|$(d1)" "1|1"
dfix; q D1 --text "no" >/dev/null; edit 's/D1: choice 1/D7: choice 1/'; tick >/dev/null; render
ok "a D<n> gone from the project: the row says so" "$(rows overturn mismatch)|$(grep -c 'D1 is no longer listed there' "$D/$AB_AWAITING")" "1|1"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
