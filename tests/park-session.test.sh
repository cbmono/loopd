#!/usr/bin/env bash
# park-session.test.sh — plugin/scripts/park-session.sh against a `gh` stub and a
# `claude agents` listing: `park` drives `in-progress` → `blocked` with one fixed-grammar
# `parked:` note (PR link, draft/open, checks from required-checks.sh --checks-only, read
# time) and refuses out of scope; `note` returns only a current note (D50); `recheck`
# re-parks on a live session (D45), records a merged PR and re-parks a closed one (D46),
# and otherwise clears the round with the note. `head`, `advance` and `ready` cover a gone session
# on a draft (task-040: D159-D179). build-awaiting.sh's unblock row, unblock.sh's show path, and
# the step 3 / step 4 / software-engineer prose (D49, D51) are checked too.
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
  "pr view")
    case "$*" in
      *isDraft*) u="${3##*/}"; f="$S/view.$u"; [ -f "$f" ] || f="$S/view"; [ -f "$f" ] || exit 1
                 read -r st dr hd < "$f"; [ -f "$S/readied" ] && dr=false; echo "$st $dr $hd" ;;
      *"--json body -q .body"*) cat "$S/body.md" ;;
      *body*) read -r _ _ hd < "$S/view"
              python3 -c 'import json, sys; print(json.dumps({"url": sys.argv[1], "number": 7, "body": open(sys.argv[2]).read(), "headRefOid": sys.argv[3]}))' "$3" "$S/body.md" "$hd" ;;
      *) printf 'https://github.com/o/r/pull/7\tmain\tabc123\n' ;;
    esac ;;
  "pr ready") [ -f "$S/readyfail" ] && exit 1; touch "$S/readied" ;;
  "api graphql")
    case "$*" in
      *reviewThreads*) cat "$S/threads" ;;
      *) read -r st dr hd < "$S/view"; [ -f "$S/readied" ] && dr=false
         printf '{"data":{"p0":{"pullRequest":{"state":"%s","headRefOid":"%s","mergeCommit":null,"isDraft":%s}}}}\n' "$st" "$hd" "$dr" ;;
    esac ;;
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
   "$(grep -c '^\* ⛔ \*\*unblock\*\* — \[gb\](/projects/p/tasks/gb.md) · blocked, no blocker recorded (recommended: read the task — then unblock or cancel it)$' "$TMP/aw.md")" 1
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
ok "a blocked task with no parked note or blocker recommends reading it" \
   "$(grep -c '^\* ⛔ \*\*unblock\*\* — \[i\](/projects/p/tasks/i.md) · blocked, no blocker recorded (recommended: read the task — then unblock or cancel it)$' "$TMP/aw.md")" 1
ok "a stale parked note does not render the PR" "$(grep '\[g\]' "$TMP/aw.md" | grep -c 'pull/7')|$(grep -c '\[g\].* · blocked, no blocker recorded' "$TMP/aw.md")" "0|1"
ok "a parked task with no PR recommends reading it" "$(grep -c '\[d\].* · blocked, no blocker recorded (recommended: read the task — then unblock or cancel it)$' "$TMP/aw.md")" 1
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

echo "== 7. head: the round's head record (D161, D176) =="
export CLAUDE_PROJECT_DIR="$B" CLAUDE_CONFIG_DIR="$TMP/cfg" AB_SESSIONS_LISTING="$TMP/agents.json"; mkdir -p "$TMP/cfg/daemon"
WT="$TMP/wt"; git init -q "$WT" && git -C "$WT" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m one
H="$(git -C "$WT" rev-parse HEAD)"; X=1111111111111111111111111111111111111111; Y=2222222222222222222222222222222222222222
OLD=2026-12-01T00:00:00Z
cat > "$S/body.md" <<'MD'
## Description

Adds the retry, safe because it only backs off.

Verified: `a.test.sh` 40/0 on [run 1](https://example.invalid/runs/1).

### Criteria (1 ✓ / 1 ✗ — the ✗ needs two accounts)

| Criterion | ✓ | Verified by |
|---|---|---|
| the retry backs off on 429 | ✓ | `a.test.sh` 40/0 locally |
| works with two host accounts | ✗ | needs two accounts, see the task doc |

### Decided without asking

- none — every choice was named by a criterion
MD
atask() { # <name> <pr value> [<notes>] [<status>] [<open_questions>]
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nassignee: software-engineer\ntarget_repo: o/r\nworktree: %s\nbranch: fix/%s\npr: %s\nsession: %s\nopen_questions: [%s]\n---\n\n# Notes\n\n%s' \
    "$1" "${4:-in-progress}" "$WT" "$1" "$2" "$SID" "${5:-}" "${3:-}" > "$T/$1.md"; }
rm -f "$S/list.merged" "$S/list.closed"; : > "$S/list.open"; echo "OPEN true $H" > "$S/view"
atask ha '[]'; bash "$PS" head "$T/ha.md" >/dev/null; rc=$?
ok "no PR from branch: records none" "$rc|$(grep -cE '^- \S+ head: software-engineer none$' "$T/ha.md")" "0|1"
echo "$URL draft" > "$S/list.open"
bash "$PS" head "$T/ha.md" >/dev/null
ok "a draft from branch: records its head for assignee:" "$(grep -cE "^- \S+ head: software-engineer $H$" "$T/ha.md")" 1
atask hb "[$URL]"; bash "$PS" head "$T/hb.md" qa-reviewer >/dev/null
ok "a fork's PR is never the task's: both reads filter isCrossRepository" \
   "$(grep -c 'pr list --repo o/r --head fix/ha --state open --json url,isDraft,state,isCrossRepository' "$S/calls")|$(grep -c "pr view $URL --json state,isDraft,headRefOid,isCrossRepository" "$S/calls")" "2|2"
echo fork > "$S/view.9"; atask hd "[https://github.com/o/r/pull/9]"
ok "…and a recorded fork PR reads unknown: exit 2, nothing written" "$(bash "$PS" head "$T/hd.md" 2>/dev/null; echo "$?|$(grep -c ' head: ' "$T/hd.md")")" "2|0"
ok "a recorded pr: and an explicit role" "$(grep -cE "^- \S+ head: qa-reviewer $H$" "$T/hb.md")|$(fm hb status)" "1|in-progress"
rm -f "$S/view"; atask hc "[$URL]"; before="$(cksum < "$T/hc.md")"
ok "an unreadable head writes nothing: exit 2" "$(bash "$PS" head "$T/hc.md" 2>/dev/null; echo "$?|$([ "$(cksum < "$T/hc.md")" = "$before" ] && echo same)")" "2|same"
echo "OPEN true $H" > "$S/view"

echo "== 8. advance: scope and liveness (D159, D165, D166, D177) =="
mkdir -p "$B/.loopd"; printf 'timestamp: x\nepoch: %s\n' "$(date +%s)" > "$B/.loopd/.tick-lock"
listing bbbbbbbb-0000-0000-0000-000000000000 done; echo pass > "$S/bucket"; echo "0 0" > "$S/threads"
BASE="- $OLD head: software-engineer none"
adv() { local out; out="$(bash "$PS" advance "$T/$1.md" 2>/dev/null)"; head -n1 <<<"$out"; }
same() { [ "$(cksum < "$T/$1.md")" = "$2" ] && echo same || echo changed; }
row() { # <label> <task> <want> [<why, a substring of its stderr>]
  local before out why; before="$(cksum < "$T/$2.md")"
  out="$(bash "$PS" advance "$T/$2.md" 2>"$TMP/why")"; why="$(cat "$TMP/why")"
  [ -z "${4:-}" ] || case "$why" in *"$4"*) ;; *) out="$out (why: $why)" ;; esac
  ok "$1" "$(head -n1 <<<"$out")|$(same "$2" "$before")" "$3|same"; }
atask s1 "[$URL]" "$BASE"$'\n'; listing "$SID" blocked
row "a blocked session stays the blocked row: leave" s1 leave "reads blocked"
listing "$SID" done
row "an ended session whose full resolves keeps the resume: leave" s1 leave "full resolves"
listing bbbbbbbb-0000-0000-0000-000000000000 done
atask s2 "[$URL]" "$BASE"$'\n' in-progress '"Q1: do: hand-off aaaaaaaa-bbbbbbbb — run the migration"'
row "an open hand-off goes first: leave" s2 leave "open hand-off"
printf '{"workers":{"w":{"sessionId":"%s","pid":4242}}}\n' "$SID" > "$TMP/cfg/daemon/roster.json"
row "a gone id with a live worker: leave" s1 leave "live worker"
rm -f "$TMP/cfg/daemon/roster.json"
atask s3 "[$URL]" "$BASE"$'\n'"* $(date -u +%Y-%m-%dT%H:%M:%SZ) woke $SID"$'\n'
row "a resume this tick: leave" s3 leave "this tick"
atask s4 "[$URL]" "$BASE"$'\n' in-review; row "an in-review task is out of scope: leave" s4 leave "not in-progress"
mv "$B/.loopd/.tick-lock" "$TMP/lock"
row "no tick lock: unknown" s1 unknown "tick lock"
mv "$TMP/lock" "$B/.loopd/.tick-lock"
printf 'not json' > "$TMP/bad.json"
out="$(AB_SESSIONS_LISTING="$TMP/bad.json" bash "$PS" advance "$T/s1.md" 2>/dev/null)"; rc=$?
ok "state exit 2: unknown, exit 2" "$out|$rc" "unknown|2"
mkdir -p "$TMP/gonecfg"; CLAUDE_CONFIG_DIR="$TMP/gonecfg" bash "$SC/agent-sessions.sh" remember "$B" "$SID" >/dev/null 2>&1; rm -rf "$TMP/gonecfg"
ok "state exit 4, the recorded profile unreadable: unknown" "$(adv s1)|$(bash "$SC/agent-sessions.sh" --profile-of "$T/s1.md" state "$SID" >/dev/null 2>&1; echo $?)" "unknown|4"
bash "$SC/agent-sessions.sh" forget "$B" "$SID" >/dev/null 2>&1

echo "== 9. advance: head moved, by sha (D161, D174, D176) =="
atask m1 "[$URL]"; out="$(bash "$PS" advance "$T/m1.md" 2>/dev/null)"
ok "no head record: park, recorded pr: kept, the note names the draft" \
   "$(head -n1 <<<"$out")|$(fm m1 status)|$(fm m1 pr)|$(grep -c " parked: agent-sessions.sh full exit 2 on $SID · $URL draft · checks pass$" "$T/m1.md")" "park|blocked|[$URL]|1"
atask m2 "[$URL]" "- $OLD head: software-engineer $X"$'\n'"* 2026-12-02T00:00:00Z woke $SID"$'\n'"- 2026-12-02T00:00:00Z head: software-engineer $H"$'\n'
ok "a resumed round recorded the same head: unmoved, park" "$(adv m2)|$(fm m2 status)" "park|blocked"
atask m3 "[$URL]" "$BASE"$'\n'"- 2026-12-02T00:00:00Z head: qa-reviewer $H"$'\n'
row "a first round (none) pushed; a qa-reviewer record is not the baseline: ready" m3 ready
atask m4 "[$URL]" "- $OLD head: software-engineer $X"$'\n'
mkdir -p "$B/.loopd/.rebased"; RB="$B/.loopd/.rebased/$(printf '%s' "$URL" | tr -c 'A-Za-z0-9._-' '_')"
echo "$X $H" > "$RB"
ok "a tick rebase-pr.sh push from the baseline is no move: park" "$(adv m4)" park
atask m4 "[$URL]" "- $OLD head: software-engineer $X"$'\n'; echo "$Y $H" > "$RB"
row "a rebase from another head does not hide the round's push: ready" m4 ready
rm -f "$RB"
U2=https://github.com/o/r/pull/8
atask m5 "[$U2, $URL]"; echo "MERGED false $X" > "$S/view.8"
bash "$PS" advance "$T/m5.md" >/dev/null 2>&1
ok "a two-PR pr: parks on its open draft and keeps the list" "$(fm m5 pr)|$(grep -c " · $URL draft · checks " "$T/m5.md")" "[$U2, $URL]|1"
atask m6 '[]' "$BASE"$'\n'
row "an empty pr: with a draft from branch: (check-dispatch.sh exit 5): ready" m6 ready
echo "OPEN false $H" > "$S/view"; row "a recorded PR that is not a draft: leave" m3 leave "no open draft"
echo "OPEN true $H" > "$S/view"

echo "== 10. advance: checks, the ready gate and the bounded round (D160, D163, D164, D173, D175) =="
for b in pending:pending; do echo "${b%%:*}" > "$S/bucket"; row "checks ${b#*:} at the moved head: leave" m3 leave "checks ${b#*:}"; done
ok "…with a step4-hold.sh draft mark" "$(cut -f1,2,5 "$B/.loopd/.step4-holds/draft_projects_p_tasks_m3.md" 2>/dev/null)" $'draft\tprojects/p/tasks/m3.md\tlive'
mv "$S/gh" "$S/gh.real"; printf '#!/usr/bin/env bash\ncase "$1 $2" in "pr checks") exit 1 ;; esac\nexec "$(dirname "$0")/gh.real" "$@"\n' > "$S/gh"; chmod +x "$S/gh"
row "checks unknown: leave" m3 leave "checks unknown"
mv "$S/gh.real" "$S/gh"
echo pass > "$S/bucket"
row "checks pass, body clears with a ✗, no thread, worktree clean: ready" m3 ready
ok "…and the ready answer clears the mark" "$([ -e "$B/.loopd/.step4-holds/draft_projects_p_tasks_m3.md" ] && echo kept || echo cleared)" cleared
OP="$TMP/other-profile"; mkdir -p "$OP/jobs/${SID%%-*}"; printf '{"state":"done","inFlight":{"tasks":0}}\n' > "$OP/jobs/${SID%%-*}/state.json"
printf '[{"sessionId":"%s","state":"done"}]\n' "$SID" > "$OP/rows.json"
printf '#!/usr/bin/env bash\n[ "$1" = agents ] && cat "$CLAUDE_CONFIG_DIR/rows.json"\n' > "$S/claude"; chmod +x "$S/claude"
CLAUDE_CONFIG_DIR="$OP" bash "$REPO/plugin/scripts/agent-sessions.sh" remember "$B" "$SID"
ok "fresh, the session ended under another profile, on the same green draft: ready, no round, no note" \
   "$(cd "$B" && bash "$PS" fresh "$T/m3.md" 2>/dev/null)|$(grep -c 'fresh round' "$T/m3.md")|$(fm m3 stall_count)" "ready|0|"
bash "$REPO/plugin/scripts/agent-sessions.sh" forget "$B" "$SID" >/dev/null; rm -f "$S/claude"
echo x > "$WT/dirt"; row "a dirty worktree: leave" m3 leave "dirty"; rm -f "$WT/dirt"
git -C "$WT" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m two
row "an unpushed commit: leave" m3 leave "unpushed"
git -C "$WT" reset -q --soft "$H"
sed -i.bak "s#^worktree: .*#worktree: $TMP/nowhere#" "$T/m3.md"; row "an absent worktree: leave" m3 leave "absent"
sed -i.bak "s#^worktree: .*#worktree: $WT#" "$T/m3.md"
echo "1 1" > "$S/threads"; atask r1 "[$URL]" "$BASE"$'\n'
ok "an open reviewer thread: round" "$(adv r1)|$(fm r1 stall_count)" "round|1"
echo "0 0" > "$S/threads"; cp "$S/body.md" "$S/body.ok"; echo "no table" > "$S/body.md"
atask r2 "[$URL]" "$BASE"$'\n'; ok "a body that does not clear: round" "$(adv r2)" round
cp "$S/body.ok" "$S/body.md"
echo fail > "$S/bucket"; atask r3 "[$URL]" "$BASE"$'\n'
ok "checks fail: round, counted by stall-counter.sh" "$(adv r3)|$(fm r3 stall_count)|$(fm r3 status)" "round|1|in-progress"
out="$(bash "$PS" advance "$T/r3.md" 2>/dev/null)"
ok "the second death at maxStallRounds: park" "$(head -n1 <<<"$out")|$(fm r3 stall_count)|$(fm r3 status)" "park|2|blocked"
echo pass > "$S/bucket"

echo "== 11. ready: gh pr ready, pr-state-check.sh, pr: and in-review at once (D179) =="
: > "$S/calls"; rm -f "$S/readied"; atask y1 "[]" "$BASE"$'\n'
out="$(bash "$PS" ready "$T/y1.md")"; rc=$?
ok "ready runs gh pr ready, then writes pr: and status: in-review" \
   "$rc|$(grep -c "^pr ready $URL" "$S/calls")|$(fm y1 status)|$(fm y1 pr)" "0|1|in-review|[$URL]"
ok "…with one ready: note naming the head" "$(grep -c "^- \S* ready: $URL at $H · checks pass$" "$T/y1.md")" 1
before="$(cksum < "$T/y1.md")"; : > "$S/calls"
ok "idempotent on an already-ready, recorded PR" "$(bash "$PS" ready "$T/y1.md" >/dev/null; echo "$?|$(same y1 "$before")|$(grep -c '^pr ready' "$S/calls")")" "0|same|0"
atask y2 "[$U2, $URL]" "$BASE"$'\n'; rm -f "$S/view.8"; echo "MERGED false $X" > "$S/view.8"; : > "$S/calls"
bash "$PS" ready "$T/y2.md" >/dev/null
ok "a PR already ready skips gh pr ready and keeps a two-PR list" "$(grep -c '^pr ready' "$S/calls")|$(fm y2 status)|$(fm y2 pr)" "0|in-review|[$U2, $URL]"
rm -f "$S/readied"; echo fail > "$S/bucket"; atask y3 "[$URL]" "$BASE"$'\n'; before="$(cksum < "$T/y3.md")"
ok "a gate that fails refuses: exit 1, nothing written" "$(bash "$PS" ready "$T/y3.md" >/dev/null 2>&1; echo "$?|$(same y3 "$before")")" "1|same"
echo pass > "$S/bucket"; touch "$S/readyfail"
ok "a failed gh pr ready: exit 2, nothing written" "$(bash "$PS" ready "$T/y3.md" >/dev/null 2>&1; echo "$?|$(same y3 "$before")")" "2|same"
rm -f "$S/readyfail" "$S/readied"

echo "== 11b. a sliced task: ready binds its PR to its slice (loopd-core/task-071) =="
B2="$TMP/b2"; T2="$B2/projects/p/tasks"; mkdir -p "$T2"; cp "$B/instance.config.json" "$B2/"; cp "$B/projects/p/project.md" "$B2/projects/p/"
cp "$S/body.md" "$S/body.ok"
printf '## Description\n\nSlice 1, safe because it only backs off.\n\nVerified: `a.test.sh` 40/0 on [run 1](https://example.invalid/runs/1).\n\n### Criteria (1 ✓ / 0 ✗)\n\n| # | Criterion | ✓ | Verified by |\n|---|---|---|---|\n| 1 | the retry backs off on 429 | ✓ | `a.test.sh` 40/0 locally |\n\nOther criteria: 2 in slice 2.\n\n### Decided without asking\n\n- none — every choice was named by a criterion\n' > "$S/body.md"
printf -- '---\ntype: Task\ntitle: "s1"\nstatus: in-progress\nassignee: software-engineer\ntarget_repo: o/r\nworktree: %s\nbranch: fix/s1\nacceptance_criteria: [a, b]\npr_criteria: ["1 · 1", "2 · 2"]\npr: ["%s · slice 2", %s]\nsession: %s\nopen_questions: []\n---\n\n# Notes\n\n%s\n' \
  "$WT" "$U2" "$URL" "$SID" "$BASE" > "$T2/s1.md"
echo "MERGED false $X" > "$S/view.8"; echo "$URL draft" > "$S/list.open"; rm -f "$S/readied"
out="$(CLAUDE_PROJECT_DIR="$B2" bash "$PS" ready "$T2/s1.md" 2>&1)"; rc=$?
ok "ready reads past the bound slice-2 entry and binds the PR to the slice its rows own" \
   "$rc|$(bash "$SC/slice-map.sh" slice "$T2/s1.md" "$URL")|$(bash "$SC/slice-map.sh" slice "$T2/s1.md" "$U2")|$(sed -n 's/^status: //p' "$T2/s1.md")" "0|1|2|in-review"
before="$(cksum < "$T2/s1.md")"
ok "…and a second ready finds it recorded through the bound entry" \
   "$(CLAUDE_PROJECT_DIR="$B2" bash "$PS" ready "$T2/s1.md" >/dev/null 2>&1; echo "$?|$([ "$(cksum < "$T2/s1.md")" = "$before" ] && echo same)")" "0|same"
printf -- '---\ntype: Task\ntitle: "s1"\nstatus: in-progress\nassignee: software-engineer\ntarget_repo: o/r\nworktree: %s\nbranch: fix/s1\nacceptance_criteria: [a, b]\npr_criteria: ["1 · 1", "2 · 2"]\npr: ["%s · slice 2"]\nsession: %s\nopen_questions: []\n---\n\n# Notes\n\n%s\n' \
  "$WT" "$U2" "$SID" "$BASE" > "$T2/s3.md"
B3="$TMP/b3"; T3="$B3/projects/p/tasks"; mkdir -p "$T3"; cp "$B2/instance.config.json" "$B3/"; cp "$B2/projects/p/project.md" "$B3/projects/p/"
sed 's/^pr: .*/pr: []/' "$T2/s3.md" > "$T3/s4.md"; rm -f "$S/readied"
out="$(CLAUDE_PROJECT_DIR="$B2" bash "$PS" ready "$T2/s3.md" 2>&1)"; rc=$?
ok "a draft not yet in pr: is gated as the slice its rows own, then recorded bound to it" \
   "$rc|$(bash "$SC/slice-map.sh" slice "$T2/s3.md" "$URL")|$(sed -n 's/^status: //p' "$T2/s3.md")" "0|1|in-review"
cp "$S/body.ok" "$S/body.md"; before="$(cksum < "$T3/s4.md")"; rm -f "$S/readied"
ok "…and with pr: empty, a whole-task body (no numbered rows) refuses: exit 1, nothing written" \
   "$(CLAUDE_PROJECT_DIR="$B3" bash "$PS" ready "$T3/s4.md" >/dev/null 2>&1; echo "$?|$([ "$(cksum < "$T3/s4.md")" = "$before" ] && echo same)")" "1|same"
printf '## Description\n\nSlice 2, safe because it only stops retries.\n\nVerified: `a.test.sh` 40/0 on [run 1](https://example.invalid/runs/1).\n\n### Criteria (1 ✓ / 0 ✗)\n\n| # | Criterion | ✓ | Verified by |\n|---|---|---|---|\n| 2 | the retry stops after five | ✓ | `a.test.sh` 40/0 locally |\n\nOther criteria: 1 in slice 1.\n\n### Decided without asking\n\n- none — every choice was named by a criterion\n' > "$S/body.md"
printf -- '---\ntype: Task\ntitle: "s5"\nstatus: in-progress\nassignee: software-engineer\ntarget_repo: o/r\nworktree: %s\nbranch: fix/s5\nacceptance_criteria: [a, b]\npr_criteria: ["1 · 1", "2 · 2"]\npr: ["%s · slice 1"]\nsession: %s\nopen_questions: []\n---\n\n# Notes\n\n%s\n' \
  "$WT" "$U2" "$SID" "$BASE" > "$T/s5.md"
echo "OPEN false $X" > "$S/view.8"; echo "$URL draft" > "$S/list.open"; echo "OPEN true $H" > "$S/view"; rm -f "$S/readied"
row "slice 1 open in pr:, a dead session's slice-2 draft from branch: is found: ready" s5 ready
sed 's/^title: "s5"/title: "s6"/' "$T/s5.md" > "$T/s6.md"; : > "$S/list.open"
out="$(bash "$PS" advance "$T/s6.md" 2>/dev/null)"
ok "slice 1 open in pr:, no slice-2 PR from branch: the dead session parks, never falls back to slice 1" \
   "$(head -n1 <<<"$out")|$(fm s6 status)|$(grep -c " parked: .* on $SID$" "$T/s6.md")" "park|blocked|1"
cp "$S/body.ok" "$S/body.md"; rm -f "$S/readied"

echo "== 12. recheck keeps a recorded pr: (D174) =="
for l in "[$URL]" "[$U2, $URL]"; do
  task z ready "$l" "$P"$'\n'"$R"$'\n'; echo "$URL merged" > "$S/list.merged"; : > "$S/list.closed"; : > "$S/list.open"
  bash "$PS" recheck "$T/z.md" >/dev/null
  ok "a merged PR with pr: $l: in-review, the list kept" "$(fm z status)|$(fm z pr)" "in-review|$l"
done
: > "$S/list.merged"; echo "$URL draft" > "$S/list.open"; listing bbbbbbbb-0000-0000-0000-000000000000 done
task z ready "[$URL]" "$P"$'\n'"$R"$'\n'
ok "ready with a recorded draft after the unblock: the round goes ahead, pr: kept" "$(bash "$PS" recheck "$T/z.md" >/dev/null; echo "$?|$(fm z status)|$(fm z pr)")" "0|ready|[$URL]"
task z ready "[\"$U2 · slice 2\"]" "$P"$'\n'"$R"$'\n'; echo "$URL merged" > "$S/list.merged"; : > "$S/list.open"
bash "$PS" recheck "$T/z.md" >/dev/null
ok "a merged PR added beside a bound entry keeps that entry one quoted string" "$(fm z pr)" "[\"$U2 · slice 2\", $URL]"
unset CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR

echo "== 6. the prose that calls it =="
S4="$REPO/plugin/tick-steps/step-4-advance.md"; S3="$REPO/plugin/tick-steps/step-3-dispatch.md"
ok "step 4 calls park-session.sh park on a non-zero full" "$(grep -c 'park-session.sh park' "$S4")" 1
ok "step 4 no longer leaves a task with a PR as it is" "$(grep -c 'with a PR, either exit leaves the task as it is' "$S4")" 0
ok "step 4 runs advance, ready on its answer, a round as step 3 spawns, and head after each resume" \
   "$(grep -c 'park-session.sh advance <task-doc>' "$S4")|$(grep -c 'park-session.sh ready <task-doc>' "$S4")|$(grep -c 'spawned as step 3 does' "$S4")|$(grep -c 'followed by `park-session.sh head <task-doc>`' "$S4")" "1|1|1|1"
ok "step 3 records the head after the dispatch line" "$(grep -c 'park-session.sh head <task-path>' "$S3")" 1
CD="$REPO/plugin/scripts/check-dispatch.sh"
ok "check-dispatch.sh exit 4 and 5 name advance, not Leave it to a working session" \
   "$(grep -c 'park-session.sh advance answers ready, round, park or leave' "$CD")|$(grep -c 'Leave it to a working session' "$CD")" "2|0"
ok "step 3 runs recheck and copies the parked note verbatim" "$(grep -c 'park-session.sh recheck' "$S3")|$(grep -c '## Parked session' "$S3")" "1|1"
ok "the software-engineer continues any draft from its branch" \
   "$(grep -c 'Any round that finds a draft from its branch' "$REPO/plugin/agents/software-engineer.md")" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
