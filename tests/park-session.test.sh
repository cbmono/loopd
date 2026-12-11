#!/usr/bin/env bash
# park-session.test.sh — plugin/scripts/park-session.sh against a `gh` stub and a
# `claude agents` listing: `park` drives `in-progress` → `blocked` with one fixed-grammar
# `parked:` note (PR link, draft/open, checks from required-checks.sh --checks-only, read
# time) and refuses out of scope; `note` returns only a current note (D50); `recheck`
# re-parks on a live session (D45), records a merged PR and re-parks a closed one (D46),
# and otherwise clears the round with the note. build-awaiting.sh's unblock row, unblock.sh's
# show path, and the step 3 / step 4 / software-engineer prose (D49, D51) are checked too.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
PS="$SC/park-session.sh"
command -v python3 >/dev/null 2>&1 || { echo "park-session.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/park-session.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$TMP"' EXIT
export AWAITING_GH_READ=off GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

S="$TMP/stub"; mkdir -p "$S"
URL=https://github.com/o/r/pull/7
cat > "$S/gh" <<'SH'
#!/usr/bin/env bash
S="$(dirname "$0")"; echo "$*" >> "$S/calls"
case "$1 $2" in
  "pr list") st=""; while [ $# -gt 0 ]; do [ "$1" = --state ] && st="$2"; shift; done
             [ -f "$S/fail" ] && exit 1; cat "$S/list.$st" 2>/dev/null; exit 0 ;;
  "pr view") printf 'https://github.com/o/r/pull/7\tmain\tabc123\n' ;;
  "pr checks")
    b="$(cat "$S/bucket")"
    case "$*" in
      *"--required --json name,bucket"*) printf '[{"name":"suite","bucket":"%s"}]\n' "$b" ;;
      *"--required --json name "*) echo suite ;;
      *) printf '%s\tsuite\n' "$b" ;;
    esac ;;
  *) exit 1 ;;
esac
SH
chmod +x "$S/gh"
export PATH="$S:$PATH"
listing() { printf '[{"sessionId":"%s","state":"%s"}]\n' "$1" "$2" > "$TMP/agents.json"; }
export AB_SESSIONS_LISTING="$TMP/agents.json"
SID=aaaaaaaa-1111-2222-3333-444444444444

B="$TMP/b"; T="$B/projects/p/tasks"; mkdir -p "$T"
printf '{ "org": "demo" }\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "P"\nkind: build\nstatus: active\n---\n' > "$B/projects/p/project.md"
task() { # <name> <status> [<pr value>] [<notes>]
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\ntarget_repo: o/r\nworktree: /wt/%s\nbranch: fix/%s\npr: %s\nsession: %s\n---\n\n# Notes\n\n%s' \
    "$1" "$2" "$1" "$1" "${3:-[]}" "$SID" "${4:-}" > "$T/$1.md"; }
fm() { sed -n "s/^$2: //p" "$T/$1.md" | sed -n 1p; }
GRAMMAR='^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z parked: agent-sessions\.sh full exit [12] on [^ ]+ · https://github\.com/[^ ]+/pull/[0-9]+ (draft|open) · checks (pass|fail|pending|unknown)$'

echo "== 1. park: in-progress → blocked, one fixed-grammar note =="
task a in-progress; echo "$URL draft" > "$S/list.open"; echo fail > "$S/bucket"
out="$(bash "$PS" park "$T/a.md" 2 "$SID")"; rc=$?
ok "park exits 0 and sets status: blocked" "$rc|$(fm a status)" "0|blocked"
ok "the note matches the grammar, PR draft and checks fail" "$(grep -cE "$GRAMMAR" "$T/a.md")|$(grep -c " $URL draft · checks fail$" "$T/a.md")" "1|1"
ok "it printed the note it wrote" "$out" "$(grep ' parked: ' "$T/a.md")"
ok "it listed PRs from branch: in target_repo" "$(grep -c 'pr list --repo o/r --head fix/a --state open' "$S/calls")" 1
ok "worktree: and branch: are untouched" "$(fm a worktree)|$(fm a branch)" "/wt/a|fix/a"
for b in pass:pass pending:pending; do
  task c ready; echo "${b%%:*}" > "$S/bucket"; echo "$URL open" > "$S/list.open"
  bash "$PS" park "$T/c.md" 1 "$SID" >/dev/null
  ok "checks bucket ${b%%:*} reads ${b#*:}, open PR reads open" "$(grep -c " $URL open · checks ${b#*:}$" "$T/c.md")" 1
done
task d in-progress; : > "$S/list.open"
bash "$PS" park "$T/d.md" 2 "$SID" >/dev/null
ok "no PR from branch: still parks, note carries no PR" "$(fm d status)|$(grep -c " parked: agent-sessions.sh full exit 2 on $SID$" "$T/d.md")" "blocked|1"
task e in-progress; touch "$S/fail"
bash "$PS" park "$T/e.md" 2 "$SID" >/dev/null
ok "an unreadable PR list parks with pr unknown, never a false none" "$(grep -c ' · pr unknown$' "$T/e.md")" 1
rm -f "$S/fail"

echo "== 2. park refuses out of scope (Q12), writing nothing =="
for c in "in-review|[]" "in-progress|[$URL]" "blocked|[]"; do
  task f "${c%%|*}" "${c#*|}"; before="$(cksum < "$T/f.md")"
  bash "$PS" park "$T/f.md" 2 "$SID" >/dev/null; rc=$?
  ok "status ${c%%|*}, pr ${c#*|}: exit 1, unchanged" "$rc|$([ "$(cksum < "$T/f.md")" = "$before" ] && echo same)" "1|same"
done
ok "park takes only a full exit of 1 or 2" "$(bash "$PS" park "$T/a.md" 0 "$SID" 2>/dev/null; echo $?)" 2

echo "== 2b. park reads only pr:'s own region =="
taskl() { # <name> <pr line> [<pr block>] — later keys carry block lists
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: in-progress\ntarget_repo: o/r\nworktree: /wt/%s\nbranch: fix/%s\n%s\n%sanswered_questions:\n  - "Q1: x --- y"\ndepends_on:\n  - task-001\nsession: %s\n---\n\n# Notes\n\n' \
    "$1" "$1" "$1" "$2" "${3:+$3$'\n'}" "$SID" > "$T/$1.md"; }
: > "$S/list.open"
taskl ra 'pr: []'
out="$(bash "$PS" park "$T/ra.md" 2 "$SID")"; rc=$?
ok "pr: [] then answered_questions: and depends_on: lists parks" "$rc|$(fm ra status)|$(grep -c ' parked: ' "$T/ra.md")" "0|blocked|1"
ok "…and leaves the later lists as they were" "$(grep -c '^  - "Q1: x --- y"$' "$T/ra.md")|$(grep -c '^  - task-001$' "$T/ra.md")" "1|1"
for c in 'pr:|' 'pr: [""]|' "pr: ['']|" 'pr: [] # note|' 'pr:|  - ""' 'pr: null|' 'pr: [ "" ]  # https://github.com/o/r/pull/9|' 'pr:|- ""' 'pr: [|""'$'\n'']'; do
  taskl rb "${c%%|*}" "${c#*|}"
  bash "$PS" park "$T/rb.md" 2 "$SID" >/dev/null; rc=$?
  ok "empty ${c%%|*} ${c#*|} parks" "$rc|$(fm rb status)" "0|blocked"
done
refuses() { # <label> <pr line> [<pr block>]
  taskl rc "$2" "${3:-}"; local before; before="$(cksum < "$T/rc.md")"
  local out; out="$(bash "$PS" park "$T/rc.md" 2 "$SID" 2>&1)"; local rc=$?
  ok "$1 refuses, unchanged" "$rc|$([ "$(cksum < "$T/rc.md")" = "$before" ] && echo same)|$out" "1|same|park-session: rc.md records a PR in pr: — left as it is"; }
refuses "a block - <url>" 'pr:' "  - $URL"
refuses "a flow [<url>]" "pr: [$URL]"
refuses "a flow [\"\", <url>]" "pr: [\"\", \"$URL\"]"
refuses "a block - \"\" then - <url>" 'pr:' "  - \"\""$'\n'"  - $URL"
refuses "a column-0 block - <url>" 'pr:' "- $URL"
refuses "a blank line, then - <url>" 'pr:' $'\n'"  - $URL"
refuses "a column-0 comment, then - <url>" 'pr:' "# c"$'\n'"  - $URL"
refuses "a column-0 flow continuation" 'pr: [' "$URL"$'\n'']'
refuses "a '' escape inside a quoted <url>" "pr: ''' # $URL'"
refuses "a \\\" escape inside a quoted <url>" "pr: \"\\\" # $URL\""

echo "== 2c. a gone session is parked, with or without a draft from branch: =="
listing bbbbbbbb-0000-0000-0000-000000000000 done
cat > "$S/list.all" <<EOF
$URL OPEN
EOF
echo "$URL draft" > "$S/list.open"; echo pass > "$S/bucket"
taskl ga 'pr: []'
ok "the scenario: agent-sessions.sh full exit 2, check-dispatch.sh exit 5" \
   "$(bash "$SC/agent-sessions.sh" full "$SID" >/dev/null 2>&1; echo $?)|$(bash "$SC/check-dispatch.sh" "$T/ga.md" >/dev/null 2>&1; echo $?)" "2|5"
bash "$PS" park "$T/ga.md" 2 "$SID" >/dev/null; rc=$?
ok "an unrecorded draft from branch: parks, the note names it draft with checks" \
   "$rc|$(fm ga status)|$(grep -cE "$GRAMMAR" "$T/ga.md")|$(grep -c " $URL draft · checks pass$" "$T/ga.md")" "0|blocked|1|1"
out="$(bash "$PS" note "$T/ga.md")"; rc=$?
ok "…and note prints it" "$out|$rc" "$(grep -E "$GRAMMAR" "$T/ga.md")|0"
: > "$S/list.all"; : > "$S/list.open"
taskl gb 'pr: []'
ok "the scenario: full exit 2, check-dispatch.sh exit 1" \
   "$(bash "$SC/agent-sessions.sh" full "$SID" >/dev/null 2>&1; echo $?)|$(bash "$SC/check-dispatch.sh" "$T/gb.md" >/dev/null 2>&1; echo $?)" "2|1"
bash "$PS" park "$T/gb.md" 2 "$SID" >/dev/null; rc=$?
ok "an empty pr: and no PR from branch: parks with a PR-less note" \
   "$rc|$(fm gb status)|$(grep -c " parked: agent-sessions.sh full exit 2 on $SID$" "$T/gb.md")" "0|blocked|1"
mkdir -p "$B/.loopd"; : > "$B/.loopd/AWAITING.md"; : > "$TMP/aw.md"
bash "$SC/build-awaiting.sh" --instance "$B" --out "$TMP/aw.md" >/dev/null 2>&1
ok "…and renders the existing unblock row" \
   "$(grep -c '^\* ⛔ \*\*unblock\*\* — \[gb\](/projects/p/tasks/gb.md) · blocked — run `/loopd:answer <task path>` with your decision$' "$TMP/aw.md")" 1
listing "$SID" done

echo "== 3. note: only a current parked note (D50) =="
P="- 2026-12-09T12:00:00Z parked: agent-sessions.sh full exit 2 on $SID · $URL draft · checks fail"
U="- 2026-12-09T13:00:00Z by example-user-007: unblocked — fresh round"
X="- **Stalled 2/2 rounds on the same blocker** — CI red"
task g blocked "[]" "$P"$'\n'
ok "a parked note that is the newest blocker is current" "$(bash "$PS" note "$T/g.md")" "$P"
task g blocked "[]" "$P"$'\n'"$U"$'\n'"$X"$'\n'
ok "a parked note before an unblock and a stall escalation is stale" "$(bash "$PS" note "$T/g.md"; echo $?)" "1"

echo "== 4. build-awaiting.sh: the unblock row (D49, D50) =="
task h blocked "[]" "$P"$'\n'; task i blocked; task g blocked "[]" "$P"$'\n'"$U"$'\n'"$X"$'\n'
mkdir -p "$B/.loopd"; : > "$B/.loopd/AWAITING.md"
: > "$TMP/aw.md"; bash "$SC/build-awaiting.sh" --instance "$B" --out "$TMP/aw.md" >/dev/null 2>&1
ROW='parked: session gone · [r#7](https://github.com/o/r/pull/7) draft · checks fail · read 2026-12-09T12:00:00Z — run `/loopd:answer <task path>` with your decision (recommended: unblock — fresh round on the kept branch)'
ok "a parked task with a PR renders exactly that row" "$(grep -cxF "* ⛔ **unblock** — [h](/projects/p/tasks/h.md) · $ROW" "$TMP/aw.md")" 1
ok "a blocked task with no parked note keeps DEF_UNBLOCK" \
   "$(grep -c '^\* ⛔ \*\*unblock\*\* — \[i\](/projects/p/tasks/i.md) · blocked — run `/loopd:answer <task path>` with your decision$' "$TMP/aw.md")" 1
ok "a stale parked note does not render the PR" "$(grep '\[g\]' "$TMP/aw.md" | grep -c 'pull/7')|$(grep -c '\[g\].* · blocked — run' "$TMP/aw.md")" "0|1"
ok "a parked task with no PR keeps DEF_UNBLOCK" "$(grep -c '\[d\].* · blocked — run `/loopd:answer <task path>` with your decision$' "$TMP/aw.md")" 1
ok "the show path prints the parked line as its blocker" "$(bash "$SC/unblock.sh" "$T/h.md" | sed -n 's/^Last blocker: //p')" "$P"

echo "== 5. recheck before the round (D45, D46) =="
R="- 2026-12-09T14:00:00Z by example-user-007: unblocked — fresh round"
task j ready "[]" "$P"$'\n'"$R"$'\n'; : > "$S/list.merged"; : > "$S/list.closed"; echo "$URL draft" > "$S/list.open"
listing "$SID" done
out="$(bash "$PS" recheck "$T/j.md")"; rc=$?
ok "a gone session and an open draft: exit 0, the parked note for the brief" "$rc|$out" "0|$P"
ok "…written nothing" "$(fm j status)" ready
listing "$SID" working
out="$(bash "$PS" recheck "$T/j.md")"; rc=$?
ok "a live session refuses: exit 1, blocked, session back: working" "$rc|$(fm j status)|$(grep -c " parked: session back: working on $SID · $URL draft · checks " "$T/j.md")" "1|blocked|1"
mkdir -p "$B/.loopd"; : > "$TMP/aw.md"; bash "$SC/build-awaiting.sh" --instance "$B" --out "$TMP/aw.md" >/dev/null 2>&1
ok "…and the row says session back, with no fresh-round recommendation" \
   "$(grep '\[j\]' "$TMP/aw.md" | grep -c 'parked: session back: working · \[r#7\]')|$(grep '\[j\]' "$TMP/aw.md" | grep -c recommended)" "1|0"
for st in idle waiting; do
  task "j$st" ready "[]" "$P"$'\n'"$R"$'\n'; listing "$SID" "$st"
  bash "$PS" recheck "$T/j$st.md" >/dev/null; rc=$?
  ok "a session reading $st is live (D45): exit 1, blocked, session back: $st" "$rc|$(fm "j$st" status)|$(grep -c " parked: session back: $st on $SID" "$T/j$st.md")" "1|blocked|1"
done
task jx ready "[]" "$P"$'\n'"$R"$'\n'; listing "$SID" "On Hold · x"
bash "$PS" recheck "$T/jx.md" >/dev/null; rc=$?
ok "a state outside [a-z]+ is live and written as session back: live" "$rc|$(fm jx status)|$(grep -c " parked: session back: live on $SID" "$T/jx.md")|$(grep -c 'On Hold' "$T/jx.md")" "1|blocked|1|0"
for st in $(sed -n 's/^TERMINAL="\(.*\)"$/\1/p' "$SC/agent-sessions.sh"); do
  task jt ready "[]" "$P"$'\n'"$R"$'\n'; listing "$SID" "$st"
  bash "$PS" recheck "$T/jt.md" >/dev/null; rc=$?
  ok "a session agent-sessions.sh calls terminal ($st) is not live: exit 0, ready" "$rc|$(fm jt status)" "0|ready"
done
listing "$SID" done
task k ready "[]" "$P"$'\n'"$R"$'\n'; echo "$URL merged" > "$S/list.merged"
bash "$PS" recheck "$T/k.md" >/dev/null; rc=$?
ok "a merged PR: exit 1, recorded in pr:, in-review" "$rc|$(fm k status)|$(fm k pr)" "1|in-review|[$URL]"
task l ready "[]" "$P"$'\n'"$R"$'\n'; : > "$S/list.merged"; : > "$S/list.open"; echo "$URL closed" > "$S/list.closed"
bash "$PS" recheck "$T/l.md" >/dev/null; rc=$?
ok "a closed PR and none open: exit 1, stays blocked with a note" "$rc|$(fm l status)|$(grep -c " parked: pr closed on $SID · $URL closed$" "$T/l.md")" "1|blocked|1"
printf -- '- 2026-12-09T15:00:00Z by example-user-007: unblocked — new PR\n' >> "$T/l.md"; sed -i.bak 's/^status: blocked/status: ready/' "$T/l.md"
ok "…an unblock after that note clears the round" "$(bash "$PS" recheck "$T/l.md" >/dev/null; echo $?)" 0
task m ready "[]" "$P"$'\n'"$R"$'\n''* DISPATCH 2026-12-09T15:00:00Z · software-engineer · model opus'$'\n'
: > "$S/calls"
ok "a task whose park was followed by a dispatch is not rechecked" "$(bash "$PS" recheck "$T/m.md"; echo "$?|$(wc -l < "$S/calls" | tr -d ' ')")" "0|0"
rm -f "$AB_SESSIONS_LISTING"; export AB_SESSIONS_LISTING="$TMP/none.json"; printf 'not json' > "$TMP/none.json"
task n ready "[]" "$P"$'\n'"$R"$'\n'; : > "$S/list.closed"
ok "an unreadable session state is unknown: exit 2, nothing written" "$(bash "$PS" recheck "$T/n.md" 2>/dev/null; echo "$?|$(fm n status)")" "2|ready"

echo "== 6. the prose that calls it =="
S4="$REPO/plugin/tick-steps/step-4-advance.md"; S3="$REPO/plugin/tick-steps/step-3-dispatch.md"
ok "step 4 calls park-session.sh park on a non-zero full" "$(grep -c 'park-session.sh park' "$S4")" 1
ok "step 4 no longer leaves a task with a PR as it is" "$(grep -c 'with a PR, either exit leaves the task as it is' "$S4")" 0
ok "step 3 runs recheck and copies the parked note verbatim" "$(grep -c 'park-session.sh recheck' "$S3")|$(grep -c '## Parked session' "$S3")" "1|1"
ok "the software-engineer continues any draft from its branch" \
   "$(grep -c 'Any round that finds a draft from its branch' "$REPO/plugin/agents/software-engineer.md")" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
