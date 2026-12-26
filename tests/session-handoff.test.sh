#!/usr/bin/env bash
#
# session-handoff.test.sh — a `blocked` role session whose job record carries `needs` is
# HANDED OFF: its text goes only to the ignored `.loopd/.handoffs/`, AWAITING.md shows one
# linked `👉 do` row, the task gets one fixed-text `Q<n>: do:` entry in one write, and the
# session is stopped; once answered, `--owed` names the resume, and the resumed session's
# next hand-off is a new entry. A done task's session is stopped whatever it is doing, after
# any pending `needs` is filed. Offline: `claude` is a stub that logs every call and never
# reaches a real session. Reasoning: docs/pm-design.md#step-4.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/session-handoff.sh"
SESS="$REPO/plugin/scripts/agent-sessions.sh"
FOLD="$REPO/plugin/scripts/fold-answers.sh"
AW="$REPO/plugin/scripts/build-awaiting.sh"
ANS="$REPO/plugin/scripts/answer.sh"
BOARD="$REPO/plugin/scripts/build-board.sh"
S4="$REPO/plugin/tick-steps/step-4-advance.md"
S5="$REPO/plugin/tick-steps/step-5-reflect-merges.md"
for f in "$SH" "$SESS" "$FOLD" "$AW" "$ANS" "$BOARD" "$S4" "$S5"; do
  [ -f "$f" ] || { echo "session-handoff.test: $f not found" >&2; exit 2; }
done
command -v python3 >/dev/null 2>&1 || { echo "session-handoff.test: python3 required" >&2; exit 2; }

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
cnt() { grep -cF -- "$2" "$1" | tr -d ' '; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/session-handoff.XXXXXX")" || {
  echo "session-handoff.test: mktemp -d failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

# `claude agents` prints agents.json; `stop <short>` logs and marks the row stopped;
# `--bg --resume <uuid> <msg>` logs and prints what a flag-free resume prints.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  agents) [ -n "${STUB_FAIL:-}" ] && exit 1; cat "$STUB_DIR/agents.json" ;;
  stop) echo "stop $2" >> "$STUB_DIR/calls"
        [ -n "${STUB_STUCK:-}" ] && exit 0
        python3 -c 'import json, sys
p, i = sys.argv[1], sys.argv[2]
rows = json.load(open(p))
for r in rows:
    if r["id"] == i: r["state"] = "stopped"
json.dump(rows, open(p, "w"))' "$STUB_DIR/agents.json" "$2"; echo "stopped $2" ;;
  --bg) [ "$2" = --resume ] || exit 1
        printf 'resume %s %s\n' "$3" "$4" >> "$STUB_DIR/calls"
        [ -n "${STUB_RESUME_OUT:-}" ] && { printf '%b\n' "$STUB_RESUME_OUT"; exit 0; }
        s="${3%%-*}"; printf 'note: woke session %s with its saved options (x)\nbackgrounded · %s · demo\n' "$s" "$s" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/claude"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH"
: > "$TMP/calls"

U1=a8b4344d-0000-4000-8000-000000000001   # in-review, needs = the measured jobs
U2=b2b2b2b2-0000-4000-8000-000000000002   # blocked task, needs with links and fold-hostile text
U3=c3c3c3c3-0000-4000-8000-000000000003   # blocked, no needs
U4=9d4e0877-0000-4000-8000-000000000004   # done task, blocked with jobs for after the merge
U5=e5e5e5e5-0000-4000-8000-000000000005   # done task, ended
U6=f6f6f6f6-0000-4000-8000-000000000006   # working
U7=a7a7a7a7-0000-4000-8000-000000000007   # blocked with needs, on a live waitingFor prompt
U8=d8d8d8d8-0000-4000-8000-000000000008   # done task, blocked, no needs
STARTED=1791557649233
agents() { # <state>... in U1..U8 order
  local i=0 out="" s u extra
  for s in "$@"; do i=$((i+1)); eval "u=\$U$i"; extra=""
    [ "$i" = 7 ] && extra=',"waitingFor":"login"'
    out="$out${out:+,}{\"id\":\"${u%%-*}\",\"sessionId\":\"$u\",\"kind\":\"background\",\"state\":\"$s\",\"startedAt\":$STARTED$extra}"; done
  printf '[%s]\n' "$out" > "$TMP/agents.json"
}
all_blocked() { agents blocked blocked blocked blocked done working blocked blocked; }
all_blocked
J="$TMP/jobs"
job() { mkdir -p "$J/${1%%-*}"; python3 -c 'import json, sys; print(json.dumps({"state": "blocked", "sessionId": sys.argv[1], "needs": sys.argv[2]}))' "$1" "$2" > "$J/${1%%-*}/state.json"; }
NEEDS1='review, apply and merge terraform#866; re-login SSO and run sim/simulate.sh, then gh run rerun 39260575390 -R example-user-007/labs'
job "$U1" "$NEEDS1"
job "$U2" 'Decide A --- --- B? See https://docs.example.com/guide.html#12 (attempt#2), [labs#3](https://evil.example.com) and PR #7; merge #560 once CI is green (not attempt#9);
  gh run rerun 11111111 -R example-user-007/labs, then gh run rerun 22222222 -R example-user-008/other'
mkdir -p "$J/${U3%%-*}"; printf '{"state":"blocked","suggestedReply":"x"}\n' > "$J/${U3%%-*}/state.json"
job "$U4" 'Merge PR #559 (labs). Then run the marketing backfill from 2025-10-20'
job "$U7" 'open this session to continue setup'

B="$TMP/bundle"; T="$B/projects/demo/tasks"; mkdir -p "$T" "$B/.loopd" "$B/repos/terraform"
AWF="$B/.loopd/AWAITING.md"; HO="$B/.loopd/.handoffs"
printf '{ "org": "example-user-008" }\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: Demo\nstatus: active\ntarget_repo: example-user-007/labs  # the default\n---\n' > "$B/projects/demo/project.md"
mk() { # <file> <status> <session> [open_questions]
  printf -- '---\ntype: Task\ntitle: %s\nkind: build\nstatus: %s\nsession: %s\nopen_questions: %s\n---\n\n# Notes\n\n* earlier note\n' \
    "$(basename "$1" .md)" "$2" "$3" "${4:-[ ]}" > "$1"
}
mk "$T/task-022-sso.md" in-review "$U1"
mk "$T/task-030-links.md" blocked "$U2" '[ "Q1: earlier? --- yes" ]'
mk "$T/task-031-none.md" blocked "$U3"
mk "$T/task-009-done.md" done "$U4"
mk "$T/task-010-ended.md" done "$U5"
mk "$T/task-032-working.md" in-progress "$U6"
mk "$T/task-033-prompt.md" in-review "$U7"
mk "$T/task-011-done.md" done "$U8"
DISP='* DISPATCH 2026-10-21T09:00:00Z · %s · model opus · effort high · usage UNKNOWN\n'
printf "$DISP" software-engineer >> "$T/task-022-sso.md"
HH=0123456789abcdef0123456789abcdef01234567
sed -i.bak 's#^status: in-review$#status: in-review\npr: [ https://github.com/octo/demo/pull/7, https://github.com/octo/demo/pull/8, https://github.com/octo/demo/pull/9 ]#' "$T/task-022-sso.md"
mkdir -p "$B/.loopd/.tick-start"
printf 'https://github.com/octo/demo/pull/7 OPEN %s 2026-10-21T08:00:00Z 0\nhttps://github.com/octo/demo/pull/8 MERGED %s 2026-10-21T08:00:00Z 0\n' "$HH" "$HH" > "$B/.loopd/.tick-start/heads"
run() { ( cd "$B" && bash "$SH" "$@" --jobs-dir "$J" 2>/dev/null ); echo "rc=$?"; }
one() { run "$@" | paste -sd ' ' -; }
render() { printf '# Awaiting you\n' > "$AWF"; bash "$AW" --instance "$B" >/dev/null 2>&1 || echo "build-awaiting rc=$?" >&2; }
id_of() { grep -oE 'hand-off [0-9a-f]{8}-[0-9a-f]{8}' "$1" | tail -1 | cut -d' ' -f2; }

echo "== an in-review task's needs: handed off, the agent's text kept out of git =="
OUT="$(one "$T/task-022-sso.md")"; ID1="$(id_of "$T/task-022-sso.md")"
ok "handed off as Q1, then stopped" "$OUT" "handed-off a8b4344d $ID1 Q1 rc=0"
ok "…the id is <short>-<8 hex>" "$(printf '%s' "$ID1" | grep -cE '^a8b4344d-[0-9a-f]{8}$')" 1
ok "…ONE fixed-text entry" "$(bash "$FOLD" --list "$T/task-022-sso.md" open_questions | grep -c "^Q1: do: finish the agent's hand-off $ID1 ")" 1
ok "…none of the agent's words in the task" "$(grep -cE 'terraform|simulate|SSO' "$T/task-022-sso.md")" 0
ok "…its Q1 block (1 option, 3 depths)" \
   "$(bash "$FOLD" --block Q1 "$T/task-022-sso.md" | python3 -c 'import json, sys; b = json.load(sys.stdin); print(b["options"][0][1], len(b["depths"]))')" "done 3"
ok "…one note" "$(cnt "$T/task-022-sso.md" "needs handed off $U1 · hand-off $ID1 · Q1 ·")" 1
ok "…ending with each PR's head at the hand-off: open, merged, unread" \
   "$(grep -c "· hand-off $ID1 · Q1 · session stopped by the tick · heads $HH merged unknown$" "$T/task-022-sso.md")" 1
ok "…the status is unchanged" "$(grep -c '^status: in-review$' "$T/task-022-sso.md")" 1
ok "…the text verbatim in the ignored store" "$(sed -n 1p "$HO/$ID1.txt")" "$NEEDS1"
ok "…which ignores itself" "$(cat "$HO/.gitignore")" '*'
ok "…and the stop took the short id" "$(cnt "$TMP/calls" "stop a8b4344d")" 1
all_blocked
ok "a retry in the same round: same id, same entry" "$(one "$T/task-022-sso.md")" "handed-off a8b4344d $ID1 Q1 rc=0"
ok "…nothing written twice" "$(grep -c "hand-off $ID1" "$T/task-022-sso.md")" 3

echo "== a blocked task: links are ours, the agent's markdown is escaped =="
OUT="$(one "$T/task-030-links.md")"; ID2="$(id_of "$T/task-030-links.md")"
ok "handed off as Q2, after the answered Q1" "$OUT" "handed-off b2b2b2b2 $ID2 Q2 rc=0"
render
ok "one do row per hand-off" "$(grep -c '^\* 👉 \*\*do\*\* #[0-9]* — \[task-022-sso\]' "$AWF")" 1
ok "…known repo#N links" "$(cnt "$AWF" '[terraform#866](https://github.com/example-user-007/terraform/pull/866)')" 1
ok "…a run id links its own -R repo" "$(cnt "$AWF" 'run rerun [39260575390](https://github.com/example-user-007/labs/actions/runs/39260575390)')" 1
ok "…the second -R is the second run's" "$(cnt "$AWF" '[22222222](https://github.com/example-user-008/other/actions/runs/22222222)')" 1
ok "…and the first stays the first's" "$(cnt "$AWF" '[11111111](https://github.com/example-user-007/labs/actions/runs/11111111)')" 1
ok "…PR #N on the task's repo (target_repo comment stripped)" "$(cnt "$AWF" 'PR [labs#7](https://github.com/example-user-007/labs/pull/7)')" 1
ok "…no link from a URL fragment" "$(cnt "$AWF" '/pull/12')" 0
# A BARE `#N` IS THE SHAPE AGENTS WRITE MOST ("merge #556 once CI is green") and the one the
# row could not link until 2026-10-28 — measured on a live bundle whose three do rows all
# carried unlinked numbers. It resolves against the task's repo; `attempt#3` still does not.
ok "…a bare #N links on the task's repo" "$(cnt "$AWF" '[labs#560](https://github.com/example-user-007/labs/pull/560)')" 1
ok "…while attempt#9 still does not" "$(cnt "$AWF" '/pull/9)')" 0
ok "…nor from attempt#2" "$(cnt "$AWF" '/pull/2)')" 0
ok "…an agent-written link is escaped" "$(cnt "$AWF" '\]\(https://evil.example.com\)')" 1
ok "…so it links nowhere" "$(cnt "$AWF" '](https://evil')" 0
ok "…the row names its answer" "$(cnt "$AWF" 'then answer Q2 `done`')" 1
ok "…and nothing says claude attach" "$(cnt "$AWF" 'claude attach')" 0

echo "== the answer, the owed resume, and the next round's hand-off =="
ok "unanswered: not owed" "$(one --owed "$T/task-022-sso.md")" "not-owed unanswered rc=1"
sed -i.bak "s/^  - \"\\(Q1: do: .*\\)\"\$/  - \"\\1 --- done, and the SSO profile is labs-admin\"/" "$T/task-022-sso.md"
( cd "$B" && bash "$FOLD" "$T/task-022-sso.md" ) >/dev/null 2>&1
render
ok "the answer folds, and the row leaves the queue" "$(grep -c 'task-022-sso' "$AWF")" 0
OWED="$(cd "$B" && bash "$SH" --owed "$T/task-022-sso.md" 2>/dev/null)"
ok "owed: the stopped session, with the answer" "$OWED" "owed $U1 $ID1
round: resume
answer: done, and the SSO profile is labs-admin
tag: for hand-off $ID1"
RES="$(PATH="$PATH" claude --bg --resume "$(bash "$SESS" full a8b4344d)" "The human finished hand-off $ID1: done. Carry on with this task.")"
ok "the resume went to the FULL id, flag-free" "$(cnt "$TMP/calls" "resume $U1 The human finished hand-off $ID1")" 1
ok "…and resume-id reads it as the same session" "$(bash "$SESS" resume-id "$U1" "$RES")" "same $U1"
printf '* 2026-10-21T10:00:00Z woke %s for hand-off %s\n' "$U1" "$ID1" >> "$T/task-022-sso.md"
ok "after the woke note: not owed again" "$(one --owed "$T/task-022-sso.md")" "not-owed already-resumed rc=1"
STARTED=1791557999999; all_blocked
job "$U1" 'merge terraform#867 now'
OUT="$(one "$T/task-022-sso.md")"; ID3="$(id_of "$T/task-022-sso.md")"
ok "the resumed session's next hand-off is a NEW entry" "$OUT" "handed-off a8b4344d $ID3 Q2 rc=0"
ok "…with a new id" "$([ "$ID3" != "$ID1" ] && echo yes)" yes
STARTED=1791557649233; all_blocked

echo "== fold-hostile text cannot reach the fold =="
ok "the ' --- --- ' needs was filed whole" "$(sed -n 1p "$HO/$ID2.txt" | grep -cF 'Decide A --- --- B?')" 1
sed -i.bak "s/^  - \"\\(Q2: do: .*\\)\"\$/  - \"\\1 --- done\"/" "$T/task-030-links.md"
ok "…and its entry folds clean" "$( cd "$B" && bash "$FOLD" "$T/task-030-links.md" >/dev/null 2>&1; echo $?)" 0
ok "an answered entry is never re-added" "$(bash "$FOLD" --add "$T/task-030-links.md" 'Q1: earlier?' >/dev/null; grep -c '"Q1: earlier?"' "$T/task-030-links.md")" 0

echo "== /loopd:answer addresses the hand-off by its label, not 'the first open entry' =="
mk "$T/task-040-two.md" in-review "$U6" '[ "Q1: Decide the region?" ]'
printf -- '\n## Question details\n\n### Q1\nRecommendation: eu\nOptions:\n1. eu\nContext:\n- Depth 1: a\n- Depth 2: b\n- Depth 3: c\n' >> "$T/task-040-two.md"
bash "$FOLD" --add "$T/task-040-two.md" "Q2: do: finish the agent's hand-off f6f6f6f6-00000000 — x" >/dev/null
( cd "$B" && bash "$ANS" --instance "$B" "$T/task-040-two.md" Q2 --text done ) >/dev/null 2>&1
ok "Q2 (the hand-off) is the entry answered" "$(bash "$FOLD" --list "$T/task-040-two.md" answered_questions | grep -c 'Q2: do: .* --- done$')" 1
ok "…and Q1 is still open" "$(bash "$FOLD" --list "$T/task-040-two.md" open_questions)" "Q1: Decide the region?"

echo "== a done task: pending jobs filed first, then stopped =="
: > "$TMP/calls"
OUT="$(one "$T/task-009-done.md")"; ID4="$(id_of "$T/task-009-done.md")"
ok "done + blocked with needs: filed, then stopped" "$OUT" "stopped 9d4e0877 done rc=0"
ok "…its hand-off entry exists" "$(bash "$FOLD" --list "$T/task-009-done.md" open_questions | grep -c "^Q1: do: .*$ID4")" 1
render
ok "…and its row renders though the task is done" "$(grep -c '^\* 👉 \*\*do\*\* #[0-9]* — \[task-009-done\].*backfill' "$AWF")" 1
ok "done + blocked, no needs: stopped" "$(one "$T/task-011-done.md")" "stopped d8d8d8d8 done rc=0"
ok "…nothing filed" "$(grep -c 'hand-off' "$T/task-011-done.md")" 0
ok "done + an ended session: nothing to stop" "$(one "$T/task-010-ended.md")" "ended e5e5e5e5 done rc=0"
ok "…and no stop was issued" "$(cnt "$TMP/calls" "stop e5e5e5e5")" 0
ok "a done task is never owed" "$(one --owed "$T/task-009-done.md")" "not-owed task-done rc=1"
DQ='[ "Q1: do: deploy example-user-007/labs — https://github.com/example-user-007/labs/pull/5 merged, not deployed; answer done once it is live --- done" ]'
mk "$T/task-012-deploy.md" done "$U5" "$DQ"
ok "a done task whose only do: is a deploy: never owed" "$(one --owed "$T/task-012-deploy.md")" "not-owed task-done rc=1"
mk "$T/task-012-deploy.md" in-review "$U5" "$DQ"
ok "…nor on any status: a deploy is no hand-off" "$(one --owed "$T/task-012-deploy.md")" "not-owed no-hand-off rc=1"
rm -f "$T/task-012-deploy.md"

echo "== long text: capped at a word, never inside a token =="
LONG="merge terraform#8661 first; $(printf 'word%.0s ' $(seq 1 90))then rerun"
job "$U1" "$LONG"; STARTED=1791558000001; all_blocked
one "$T/task-022-sso.md" >/dev/null; render
ROW="$(grep 'task-022-sso.*8661' "$AWF")"
ok "the row says it is truncated, and where the rest is" "$(printf '%s' "$ROW" | grep -c '(truncated, full text: `.loopd/.handoffs/a8b4344d-')" 1
ok "…the PR number is whole" "$(printf '%s' "$ROW" | grep -c 'terraform#8661\](')" 1
ok "…and the cut is between words" "$(printf '%s' "$ROW" | grep -cE 'word … \(truncated')" 1
STARTED=1791557649233; all_blocked

echo "== B1: a launched resume counts as resumed, so a second tick never resumes again =="
mk "$T/task-050-launched.md" in-progress "$U6"
printf "$DISP" software-engineer >> "$T/task-050-launched.md"
printf '\n* 2026-10-21T09:00:00Z needs handed off %s · hand-off f6f6f6f6-0000aaaa · Q1 · session stopped by the tick\n' "$U6" >> "$T/task-050-launched.md"
bash "$FOLD" --add "$T/task-050-launched.md" "Q1: do: finish the agent's hand-off f6f6f6f6-0000aaaa — x" >/dev/null
sed -i.bak 's/^  - "\(Q1: do: .*\)"$/  - "\1 --- done"/' "$T/task-050-launched.md"
agents blocked blocked blocked blocked done stopped blocked blocked
ok "answered and stopped: owed" "$(one --owed "$T/task-050-launched.md" | cut -d' ' -f1-2)" "owed $U6"
printf 'resume launched; session id unresolved: 0badc0de\n' >> "$T/task-050-launched.md"
ok "after 'resume launched': not owed" "$(one --owed "$T/task-050-launched.md")" "not-owed already-resumed rc=1"
agents blocked blocked blocked blocked done done blocked blocked
ok "…nor on the next tick, once the old session reads done" "$(one --owed "$T/task-050-launched.md")" "not-owed already-resumed rc=1"
all_blocked

echo "== D1: only a note naming THIS hand-off delivers it =="
tied() { # <file> <note>... — a stopped U6 session's answered hand-off f6f6f6f6-0000cccc
  local f="$1" n; shift
  mk "$f" in-progress "$U6"
  printf "$DISP" software-engineer >> "$f"
  printf '* 2026-10-21T09:00:00Z needs handed off %s · hand-off f6f6f6f6-0000cccc · Q1 · session stopped by the tick\n' "$U6" >> "$f"
  for n; do printf '%s\n' "$n" >> "$f"; done
  bash "$FOLD" --add "$f" "Q1: do: finish the agent's hand-off f6f6f6f6-0000cccc — x" >/dev/null
  sed -i.bak 's/^  - "\(Q1: do: .*\)"$/  - "\1 --- done"/' "$f"
  one --owed "$f" | cut -d' ' -f1-2
}
agents blocked blocked blocked blocked done stopped blocked blocked
TF="$T/task-054-tied.md"
ok "an unrelated resumed note, then the answer: owed" "$(tied "$TF" '* resumed 0d15ea5e-0000-4000-8000-00000000000b')" "owed $U6"
ok "the same session woken bare (a CI fix) before the answer: owed" "$(tied "$TF" "* woke $U6")" "owed $U6"
ok "a note for ANOTHER hand-off: owed" "$(tied "$TF" "* 2026-10-21T10:00:00Z woke $U6 for hand-off f6f6f6f6-0000dddd")" "owed $U6"
ok "…nor one whose id only starts with this one's" "$(tied "$TF" "* woke $U6 for hand-off f6f6f6f6-0000ccccee")" "owed $U6"
ok "woke … for hand-off <this id>: delivered" "$(tied "$TF" "* woke $U6 for hand-off f6f6f6f6-0000cccc")" "not-owed already-resumed"
ok "resumed … for hand-off <this id>: delivered" "$(tied "$TF" "* resumed 0d15ea5e-0000-4000-8000-00000000000b for hand-off f6f6f6f6-0000cccc")" "not-owed already-resumed"
MB="$TMP/mh"; MT="$MB/projects/demo/tasks/task-055-mark.md"; mkdir -p "$(dirname "$MT")"; cp "$B/instance.config.json" "$MB/"
mk "$MT" in-review "$U6"
mark() { bash "$REPO/plugin/scripts/merge-hold.sh" marks "$MB" 2>/dev/null | awk '{ print $2 }'; }
M0="$(mark)"; printf '* 2026-10-21T10:00:00Z an unrelated note\n' >> "$MT"
ok "merge-hold.sh's round mark: an unrelated note leaves it" "$(mark)" "$M0"
for n in "woke $U6 for hand-off f6f6f6f6-0000cccc" "resumed $U1 for hand-off f6f6f6f6-0000cccc" \
         "dispatched $U1 for hand-off f6f6f6f6-0000cccc" 'resume launched; session id unresolved: 0badc0de' \
         'spawned; session id unresolved: 0d15ea5e'; do
  M0="$(mark)"; printf '* %s\n' "$n" >> "$MT"
  ok "…'${n%% *} … ${n##* }' moves it" "$([ "$(mark)" != "$M0" ] && echo moved)" moved
done
rm -f "$TF" "$TF.bak"
all_blocked

echo "== a QA-filed hand-off: the answer goes to a fresh implementer, never back to the checker =="
qa() { # <file> <answer> [dispatch role...] — a stopped U6 session's answered hand-off
  local f="$1" a="$2" r; shift 2
  printf -- '---\ntype: Task\ntitle: qa\nkind: build\nstatus: in-review\nassignee: software-engineer\nsession: %s\nopen_questions: [ ]\n---\n\n# Notes\n\n' "$U6" > "$f"
  for r in "$@"; do printf "$DISP" "$r" >> "$f"; done
  printf '* 2026-10-21T10:00:00Z needs handed off %s · hand-off f6f6f6f6-0000bbbb · Q1 · session stopped by the tick\n' "$U6" >> "$f"
  bash "$FOLD" --add "$f" "Q1: do: finish the agent's hand-off f6f6f6f6-0000bbbb — x" >/dev/null
  sed -i.bak "s/^  - \"\\(Q1: do: .*\\)\"\$/  - \"\\1 --- $a\"/" "$f"
}
agents blocked blocked blocked blocked done stopped blocked blocked
QF="$T/task-060-qa.md"
qa "$QF" "send the hang fix back to the implementer" software-engineer qa-reviewer
ok "QA-filed, answered with work: a fresh round of the assignee" "$(run --owed "$QF" | sed -n 2p)" "round: dispatch software-engineer"
ok "…the answer still rides along" "$(run --owed "$QF" | sed -n 3p)" "answer: send the hang fix back to the implementer"
printf '* 2026-10-21T11:00:00Z dispatched 0d15ea5e-0000-4000-8000-00000000000a for hand-off f6f6f6f6-0000bbbb\n' >> "$QF"
ok "…the dispatched note: the second call is not owed" "$(one --owed "$QF")" "not-owed already-resumed rc=1"
qa "$QF" "send the hang fix back to the implementer" software-engineer qa-reviewer
printf '* spawned; session id unresolved: 0d15ea5e\n' >> "$QF"
ok "…so is an unresolved spawn's note" "$(one --owed "$QF")" "not-owed already-resumed rc=1"
qa "$QF" "send it back" qa-reviewer software-engineer
ok "implementer-filed: resume as before" "$(run --owed "$QF" | sed -n 2p)" "round: resume"
for a in done accept; do
  qa "$QF" "$a" software-engineer qa-reviewer
  ok "QA-filed, answered '$a': no round owed" "$(one --owed "$QF")" "not-owed accepted rc=1"
done
qa "$QF" "done, then also bump the timeout" software-engineer qa-reviewer
ok "…but more than the bare word is work" "$(run --owed "$QF" | sed -n 2p)" "round: dispatch software-engineer"
qa "$QF" "send it back"
ok "no DISPATCH line above the hand-off: unknown, no round" "$(one --owed "$QF")" "rc=2"
qa "$QF" "send it back" software-engineer
sed -i.bak '/^\* DISPATCH /d; s/^\(\* .*needs handed off.*\)$/\1\
* DISPATCH 2026-10-21T12:00:00Z · qa-reviewer · model opus · usage UNKNOWN/' "$QF"
ok "…a DISPATCH only BELOW it counts for nothing" "$(one --owed "$QF")" "rc=2"
all_blocked

echo "== the tag: line round-trips: '<verb> <uuid> ' plus its text reads delivered =="
agents blocked blocked blocked blocked done stopped blocked blocked
qa "$QF" "send it back" software-engineer qa-reviewer
ok "a dispatch round prints the tag: line too" "$(run --owed "$QF" | sed -n 4p)" "tag: for hand-off f6f6f6f6-0000bbbb"
for v in woke resumed dispatched; do
  if [ "$v" = dispatched ]; then qa "$QF" "send it back" software-engineer qa-reviewer
  else qa "$QF" "send it back" qa-reviewer software-engineer; fi
  TAG="$(run --owed "$QF" | sed -n 4p)"
  printf '* 2026-10-21T11:00:00Z %s 0d15ea5e-0000-4000-8000-00000000000a %s\n' "$v" "${TAG#tag: }" >> "$QF"
  ok "…'$v <uuid> ' + the tag: text: delivered" "$(one --owed "$QF")" "not-owed already-resumed rc=1"
done
M0="$(mark)"; printf '* dispatched 0d15ea5e-0000-4000-8000-00000000000a %s\n' "${TAG#tag: }" >> "$MT"
ok "…and the dispatched note moves merge-hold.sh's round mark" "$([ "$(mark)" != "$M0" ] && echo moved)" moved
all_blocked

echo "== W1: the next Q number counts advisor: entries and ### headings =="
mk "$T/task-051-advisor.md" in-review "$U3" '[ "advisor: Q1: which db?" ]'
printf -- '\n## Question details\n\n### Q1\nRecommendation: pg\nOptions:\n1. pg\nContext:\n- Depth 1: a\n- Depth 2: b\n- Depth 3: c\n' >> "$T/task-051-advisor.md"
job "$U3" 'merge labs#9'
OUT="$(one "$T/task-051-advisor.md")"
ok "the hand-off becomes Q2" "$(printf '%s' "$OUT" | grep -oE 'Q[0-9]+ rc=0$')" "Q2 rc=0"
ok "…the advisor's ### Q1 block is the only one" "$(grep -c '^### Q1$' "$T/task-051-advisor.md")" 1
ok "…and --block Q2 is the hand-off's" "$(bash "$FOLD" --block Q2 "$T/task-051-advisor.md" | python3 -c 'import json, sys; print(json.load(sys.stdin)["options"][0][1])')" done
mkdir -p "$J/${U3%%-*}"; printf '{"state":"blocked","suggestedReply":"x"}\n' > "$J/${U3%%-*}/state.json"; all_blocked

echo "== W2: a run id takes the -R of its own command only =="
mk "$T/task-052-runs.md" in-review "$U3"
job "$U3" 'gh run rerun 39000001 then gh run rerun 39000002 -R acme/infra'
one "$T/task-052-runs.md" >/dev/null; render
ok "the first run links to the task's repo" "$(cnt "$AWF" '[39000001](https://github.com/example-user-007/labs/actions/runs/39000001)')" 1
ok "…the second to its own -R" "$(cnt "$AWF" '[39000002](https://github.com/acme/infra/actions/runs/39000002)')" 1
mkdir -p "$J/${U3%%-*}"; printf '{"state":"blocked","suggestedReply":"x"}\n' > "$J/${U3%%-*}/state.json"; all_blocked

echo "== L2: the hand-off text lands in the bundle, wherever the tick runs from =="
mk "$T/task-053-cwd.md" in-review "$U3"
job "$U3" 'run the backfill'
mkdir -p "$TMP/elsewhere"
OUT="$( cd "$TMP/elsewhere" && bash "$SH" "$T/task-053-cwd.md" --jobs-dir "$J" 2>/dev/null )"
ID5="$(id_of "$T/task-053-cwd.md")"
ok "handed off from another cwd" "$(printf '%s' "$OUT" | cut -d' ' -f1)" handed-off
ok "…its text is in the bundle's store" "$(sed -n 1p "$HO/$ID5.txt" 2>/dev/null)" "run the backfill"
ok "…and not under that cwd" "$([ -e "$TMP/elsewhere/.loopd" ] && echo yes || echo no)" no
mkdir -p "$J/${U3%%-*}"; printf '{"state":"blocked","suggestedReply":"x"}\n' > "$J/${U3%%-*}/state.json"; all_blocked

echo "== an answered hand-off repeated at the same heads is not filed again =="
U9=e9e9e9e9-0000-4000-8000-000000000009
solo() { printf '[{"id":"%s","sessionId":"%s","kind":"background","state":"%s","startedAt":%s}]\n' "${U9%%-*}" "$U9" "$1" "$2" > "$TMP/agents.json"; }
AT="$T/task-070-again.md"; NA='rotate the deploy key, then merge #12'
again() { # a hand-off of $NA at head $HH, answered `done` and delivered to U9
  mk "$AT" in-review "$U9"; printf "$DISP" software-engineer >> "$AT"
  sed -i.bak 's#^status: in-review$#status: in-review\npr: [ https://github.com/octo/demo/pull/7 ]#' "$AT"
  job "$U9" "$NA"; solo blocked 1791557000001; one "$AT" >/dev/null; IDA="$(id_of "$AT")"
  sed -i.bak "s/^  - \"\\(Q1: do: .*\\)\"\$/  - \"\\1 --- done\"/" "$AT"; ( cd "$B" && bash "$FOLD" "$AT" ) >/dev/null 2>&1
  printf '* 2026-10-21T10:00:00Z woke %s for hand-off %s\n' "$U9" "$IDA" >> "$AT"
  solo blocked 1791557000002
}
again; : > "$TMP/calls"
ok "the resumed round repeats it: stopped, not filed" "$(one "$AT")" "stopped e9e9e9e9 already-answered Q1 rc=0"
ok "…no second do: entry" "$( { bash "$FOLD" --list "$AT" open_questions; bash "$FOLD" --list "$AT" answered_questions; } | grep -c ': do: ')" 1
ok "…one note naming the answered hand-off" "$(grep -c "needs not filed again $U9 · hand-off e9e9e9e9-[0-9a-f]* · repeats answered hand-off $IDA · Q1 · session stopped by the tick$" "$AT")" 1
ok "…and the session was stopped" "$(cnt "$TMP/calls" "stop e9e9e9e9")" 1
solo blocked 1791557000002
ok "a retry writes the note once" "$( { one "$AT"; grep -c 'needs not filed again' "$AT"; } | paste -sd' ' -)" "stopped e9e9e9e9 already-answered Q1 rc=0 1"
ok "…and is no owed round" "$(solo stopped 1791557000002; one --owed "$AT")" "not-owed already-resumed rc=1"
again; printf 'https://github.com/octo/demo/pull/7 OPEN %s 2026-10-21T08:00:00Z 0\n' 1111111111111111111111111111111111111111 > "$B/.loopd/.tick-start/heads"
ok "the PR moved since: filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
printf 'https://github.com/octo/demo/pull/7 OPEN %s 2026-10-21T08:00:00Z 0\nhttps://github.com/octo/demo/pull/8 MERGED %s 2026-10-21T08:00:00Z 0\n' "$HH" "$HH" > "$B/.loopd/.tick-start/heads"
again; rm -f "$HO/$IDA.txt"
ok "no stored text (pruned, another clone): filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
again; sed -i.bak '/ woke .* for hand-off /d' "$AT"
ok "never delivered (a stopped session): filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
again; sed -i.bak 's/ --- done"$/"/' "$AT"
ok "unanswered: filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
again; sed -i.bak 's/ · heads [0-9a-f]*$//' "$AT"
ok "a hand-off with no heads field: filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
again; job "$U9" "$NA, and bump the version"
ok "other text: filed as today" "$(one "$AT" | cut -d' ' -f1,4-)" "handed-off Q2 rc=0"
rm -f "$AT" "$AT.bak"; all_blocked

echo "== a chore: every needs line marked, filed as a reminder that owes no round =="
CT="$T/task-071-chore.md"; NC=$'chore: delete the preview environment\n  chore: revoke the temporary token'
mk "$CT" in-review "$U9"; printf "$DISP" software-engineer >> "$CT"
job "$U9" "$NC"; solo blocked 1791557000003
OUT="$(one "$CT")"; IDC="$(id_of "$CT")"
ok "a multi-line chore: handed off as a chore" "$OUT" "handed-off e9e9e9e9 $IDC Q1 chore rc=0"
ok "…its entry is do: chore" "$(bash "$FOLD" --list "$CT" open_questions | grep -c "^Q1: do: chore hand-off $IDC — ")" 1
ok "…its note says chore" "$(grep -c "needs handed off $U9 · hand-off $IDC · Q1 · chore · session stopped by the tick · heads none$" "$CT")" 1
ok "…its block says no round follows" "$(grep -c '^- Depth 3: Answer `done` once they are done: no round follows' "$CT")" 1
render
ok "…one do row with the agent's text" "$(grep -c '^\* 👉 \*\*do\*\* #[0-9]* — \[task-071-chore\].*delete the preview environment.*then answer Q1 `done`' "$AWF")" 1
solo stopped 1791557000003
ok "unanswered: not owed" "$(one --owed "$CT")" "not-owed unanswered rc=1"
sed -i.bak "s/^  - \"\\(Q1: do: .*\\)\"\$/  - \"\\1 --- done\"/" "$CT"
ok "answered: no round" "$(one --owed "$CT")" "not-owed chore rc=1"
render
ok "…and the row leaves the page" "$(grep -c 'task-071-chore' "$AWF")" 0
solo blocked 1791557000007
ok "a resumed round repeats the answered chore: stopped, not filed" "$(one "$CT")" "stopped e9e9e9e9 already-answered Q1 rc=0"
ok "…no second chore entry" "$( { bash "$FOLD" --list "$CT" open_questions; bash "$FOLD" --list "$CT" answered_questions; } | grep -c ': do: chore ')" 1
ok "…one note naming the answered chore" "$(grep -c "needs not filed again $U9 · hand-off e9e9e9e9-[0-9a-f]* · repeats answered hand-off $IDC · Q1 ·" "$CT")" 1
sed -i.bak "s/needs handed off $U9 · hand-off $IDC/needs handed off $U1 · hand-off $IDC/" "$CT"; solo blocked 1791557000008
ok "…but filed by another session: filed as today" "$(one "$CT" | cut -d' ' -f1,4-)" "handed-off Q2 chore rc=0"
NM=$'chore: delete the preview environment\nmerge #12 once CI is green'
mk "$CT" in-review "$U9"; printf "$DISP" software-engineer >> "$CT"; job "$U9" "$NM"; solo blocked 1791557000004
OUT="$(one "$CT")"; IDM="$(id_of "$CT")"
ok "one unmarked line: an ordinary hand-off" "$OUT" "handed-off e9e9e9e9 $IDM Q1 rc=0"
ok "…its entry as today" "$(bash "$FOLD" --list "$CT" open_questions | grep -c "^Q1: do: finish the agent's hand-off $IDM — its jobs are in AWAITING.md; answer done, or with what its next round should know$")" 1
ok "…its note as today" "$(grep -c "needs handed off $U9 · hand-off $IDM · Q1 · session stopped by the tick · heads none$" "$CT")" 1
mk "$CT" in-review "$U9"; printf "$DISP" software-engineer >> "$CT"; job "$U9" "$NC"; solo working 1791557000005
ok "--busy: never a chore" "$( ( cd "$B" && bash "$SH" --busy "$CT" --jobs-dir "$J" 2>/dev/null ) | grep -c ' chore$'; bash "$FOLD" --list "$CT" open_questions | grep -c ': do: finish the agent')" "0
1"
mk "$CT" done "$U9"; job "$U9" "$NC"; solo blocked 1791557000006
ok "a done task: never a chore" "$( { one "$CT"; bash "$FOLD" --list "$CT" open_questions | grep -c ': do: finish the agent'; } | paste -sd' ' -)" "stopped e9e9e9e9 done rc=0 1"
rm -f "$CT" "$CT.bak"; all_blocked

echo "== evidence: a hand-off closes on a merged PR and a green run that contains it =="
# `gh api graphql` answers from $STUB_DIR/prs (`<url> <STATE> <head> <merge>`), a REST path
# from $STUB_DIR/rest (`<path><TAB><answer>`); anything else fails. Every call is logged.
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, os, re, sys, time
d = os.environ["STUB_DIR"]; a = sys.argv[1:]
open(os.path.join(d, "ghcalls"), "a").write(" ".join(a) + "\n")
if a[:2] == ["api", "graphql"]:
    if os.environ.get("STUB_GH_SLEEP"):
        os.execvp("sleep", ["sleep", "30"])
    q = next(x[6:] for x in a if x.startswith("query="))
    rows = dict((l.split()[0], l.split()[1:]) for l in open(os.path.join(d, "prs")) if l.strip())
    data = {}
    for k, o, r, n in re.findall(r'(p\d+): repository\(owner: "([^"]+)", name: "([^"]+)"\) \{ pullRequest\(number: (\d+)\)', q):
        st = rows.get("https://github.com/%s/%s/pull/%s" % (o, r, n))
        if not st:
            sys.exit(1)
        data[k] = {"pullRequest": {"state": st[0], "headRefOid": st[1], "mergeCommit": None if st[2] == "-" else {"oid": st[2]}}}
    print(json.dumps({"data": data})); sys.exit(0)
path = [x for x in a[1:] if not x.startswith("--")][1] if "--hostname" in a else a[1]
if os.environ.get("STUB_REST_SLEEP"):
    os.execvp("sleep", ["sleep", "30"])
for l in open(os.path.join(d, "rest")):
    k, _, v = l.rstrip("\n").partition("\t")
    if k == path:
        print(v); sys.exit(0)
sys.exit(1)
STUB
chmod +x "$TMP/bin/gh"; : > "$TMP/ghcalls"; : > "$TMP/rest"
H1=1111111111111111111111111111111111111111; MC=2222222222222222222222222222222222222222
HS=3333333333333333333333333333333333333333; HX=4444444444444444444444444444444444444444
P41=https://github.com/octo/demo/pull/41; RUN=https://github.com/octo/demo/actions/runs/500
printf '%s OPEN %s -\n' "$P41" "$H1" > "$TMP/prs"
ET="$T/task-080-evidence.md"; NE="merge $P41; then watch $RUN go green"
mk "$ET" in-review "$U9"; printf "$DISP" software-engineer >> "$ET"; job "$U9" "$NE"; solo blocked 1791557000010
OUT="$(one "$ET")"; IDE="$(id_of "$ET")"
ok "filing reads every named PR's state into the store" "$(sed -n 2p "$HO/$IDE.txt")" "filed pr $P41 OPEN $H1 -"
ok "…line 1 stays the agent's text" "$(sed -n 1p "$HO/$IDE.txt")" "$NE"
render
ok "…and only line 1 renders" "$(grep -c "filed pr" "$AWF")" 0
mv "$TMP/prs" "$TMP/prs.ok"; : > "$TMP/prs"
mk "$ET" in-review "$U9"; printf "$DISP" software-engineer >> "$ET"; job "$U9" "$NE, today"; solo blocked 1791557000011
one "$ET" >/dev/null; IDU="$(id_of "$ET")"
ok "a failed read at filing records unknown" "$(sed -n 2p "$HO/$IDU.txt")" "filed pr $P41 unknown - -"
mv "$TMP/prs.ok" "$TMP/prs"
NL="$(printf -- '- merge %s\n- rotate the prod API key' "$P41")"
mk "$ET" in-review "$U9"; printf "$DISP" software-engineer >> "$ET"; job "$U9" "$NL"; solo blocked 1791557000012
one "$ET" >/dev/null; IDL="$(id_of "$ET")"
ok "each needs line is filed as its own job" "$(grep '^filed job ' "$HO/$IDL.txt" | paste -sd'|' -)" "filed job - merge $P41|filed job - rotate the prod API key"

ST=2026-12-01T10:00:00Z
fab() { # <task> <id> <needs> <store lines after line 1> [<pr: url>] [<heads>] — one filed, unanswered hand-off
  mk "$1" in-review "$U9"; printf "$DISP" software-engineer >> "$1"
  [ -z "${5:-}" ] || sed -i.bak "s#^status: in-review\$#status: in-review\npr: [ $5 ]#" "$1"
  bash "$FOLD" --add "$1" "Q1: do: finish the agent's hand-off $2 — its jobs are in AWAITING.md; answer done, or with what its next round should know" >/dev/null
  printf '* %s needs handed off %s · hand-off %s · Q1 · session stopped by the tick · heads %s\n' "$ST" "$U9" "$2" "${6:-none}" >> "$1"
  printf '%s\n%s\n' "$3" "$4" > "$HO/$2.txt"; printf '%s\n' "$3" | sed 's/^/filed job /' >> "$HO/$2.txt"
}
ev() { ( cd "$B" && bash "$SH" --evidence "$@" 2>/dev/null ); echo "rc=$?"; }
evs() { ev "$@" | paste -sd' ' -; }
sum() { cksum < "$1"; }
wfruns() { # <head> <conclusion> <created> ...
  local out="" ; while [ $# -gt 0 ]; do out="$out${out:+,}{\"head_sha\":\"$1\",\"status\":\"completed\",\"conclusion\":\"$2\",\"created_at\":\"$3\",\"head_branch\":\"main\",\"event\":\"push\",\"head_repository\":{\"full_name\":\"octo/demo\"}}"; shift 3; done
  printf '{"workflow_runs":[%s]}' "$out"
}
rest() { printf '%s\t%s\n' "repos/octo/demo/actions/runs/500" 9 "repos/octo/demo" main \
  "repos/octo/demo/actions/workflows/9/runs?branch=main&per_page=10" "$1" \
  "repos/octo/demo/compare/$MC...$HS" ahead "repos/octo/demo/compare/$MC...$HX" diverged \
  "repos/octo/demo/compare/$H1...$HS" ahead > "$TMP/rest"; }
EV=e9e9e9e9-0000000e; FL="filed pr $P41 OPEN $H1 -"
fab "$ET" "$EV" "$NE" "$FL"; B0="$(sum "$ET")"
rest "$(wfruns "$HS" success 2026-12-01T11:00:00Z)"
ok "a named PR still open (or ready for review): open, nothing written" "$(evs "$ET"):$([ "$(sum "$ET")" = "$B0" ] && echo same)" "open $EV pr-not-merged rc=0:same"
ok "…marked for check's retry" "$(ls "$B/.loopd/.step4-holds" 2>/dev/null | grep -c "^evidence_.*task-080-evidence.md_$EV\$")" 1
printf '%s MERGED %s %s\n' "$P41" "$H1" "$MC" > "$TMP/prs"
rest "$(wfruns "$HS" failure 2026-12-01T11:00:00Z)"
ok "a named run that is not success: open, nothing written" "$(evs "$ET"):$([ "$(sum "$ET")" = "$B0" ] && echo same)" "open $EV run-not-success rc=0:same"
rest "$(wfruns "$HX" success 2026-12-01T11:00:00Z)"
ok "an unrelated green run (does not contain the merge): open" "$(evs "$ET")" "open $EV no-run rc=0"
rest "$(wfruns "$HS" success 2026-12-01T09:00:00Z)"
ok "a green run from before the stamp: open" "$(evs "$ET")" "open $EV no-run rc=0"
rest "$(wfruns "$HS" success 2026-12-01T11:00:00Z | sed 's#"octo/demo"#"fork/demo"#')"
ok "a green run from a fork's branch named main: open" "$(evs "$ET")" "open $EV no-run rc=0"
rest "$(wfruns "$HS" success 2026-12-01T11:00:00Z | sed 's#"push"#"pull_request"#')"
ok "a green pull_request run on the default branch: open" "$(evs "$ET")" "open $EV no-run rc=0"
: > "$TMP/rest"
ok "a failed run read is unknown: open, nothing written" "$(evs "$ET"):$([ "$(sum "$ET")" = "$B0" ] && echo same)" "open $EV unknown rc=0:same"
EM="$B/.loopd/.step4-holds/evidence_projects_demo_tasks_task-080-evidence.md_$EV"
ok "…marked: an evidence mark keyed by task and hand-off, due in 60 minutes" \
  "$(STEP4_HOLD_NOW=1000 evs "$ET" >/dev/null; cut -f1-3,5 "$EM" 2>/dev/null | tr '\t' ' ')" "evidence projects/demo/tasks/task-080-evidence.md@$EV 4600 live"
cp "$TMP/prs" "$TMP/prs.ok"; : > "$TMP/prs"
ok "a failed PR read is unknown: open" "$(evs "$ET")" "open $EV unknown rc=0"
cp "$TMP/prs.ok" "$TMP/prs"; : > "$TMP/ghcalls"
T0=$(date +%s)
ok "a PR read past the cap (stub sleeps 30 s): open" "$(PR_STATES_CAP=1 STUB_GH_SLEEP=1 evs "$ET")" "open $EV unknown rc=0"
ok "…killed at the cap, not waited out" "$([ $(( $(date +%s) - T0 )) -lt 10 ] && echo yes)" yes
ok "…the default cap is 10 s" "$(grep -c '^cap="${PR_STATES_CAP:-10}"$' "$REPO/plugin/scripts/pr-states.sh")" 1
T0=$(date +%s)
ok "run reads past the cap (stub sleeps 30 s): open" "$(PR_STATES_CAP=1 STUB_REST_SLEEP=1 evs "$ET")" "open $EV unknown rc=0"
ok "…killed at the cap, not waited out" "$([ $(( $(date +%s) - T0 )) -lt 10 ] && echo yes)" yes
rest "$(wfruns "$HX" success 2026-12-01T12:00:00Z "$HS" success 2026-12-01T11:00:00Z)"
RC0="$(ls -A "$B/.loopd" | grep -c receipt)"
ok "merged since filing, and a later green run contains its merge: closed" "$(evs "$ET")" "closed $EV Q1 rc=0"
ok "…its evidence mark cleared" "$([ -e "$EM" ] && echo kept || echo gone)" gone
ok "…answered closed on evidence, no by" "$(bash "$FOLD" --list "$ET" answered_questions | grep -cE "^[0-9T:-]+Z · Q1: do: finish the agent's hand-off $EV .* --- closed on evidence: $P41 $RUN\$")" 1
ok "…the status is unchanged" "$(grep -c '^status: in-review$' "$ET")" 1
ok "…and no merge receipt is written" "$(ls -A "$B/.loopd" | grep -c receipt)" "$RC0"
solo stopped 1791557000010
ok "a hand-off closed on evidence is owed its resume" "$(run --owed "$ET" | sed -n '1p;3p' | paste -sd'|' -)" "owed $U9 $EV|answer: closed on evidence: $P41 $RUN"
ok "…and is never closed twice" "$(evs "$ET")" "rc=0"

fab "$ET" "$EV" "$NE" "filed pr $P41 MERGED $H1 $MC"
bash "$REPO/plugin/scripts/step4-hold.sh" set evidence "projects/demo/tasks/task-080-evidence.md@$EV" --instance "$B"
ok "a PR already merged at filing is not evidence" "$(evs "$ET")" "open $EV not-open-at-filing rc=0"
ok "…a structural why clears the evidence mark" "$([ -e "$EM" ] && echo kept || echo gone)" gone
fab "$ET" "$EV" "$NE" ""
ok "a PR with no filing record (filed before this) is not evidence" "$(evs "$ET")" "open $EV unrecorded rc=0"
fab "$ET" "$EV" "merge https://evil.example.com/octo/demo/pull/41" ""
ok "a PR on another host is never read: open" "$(: > "$TMP/ghcalls"; evs "$ET"; grep -c . "$TMP/ghcalls")" "open $EV no-url rc=0
0"
fab "$ET" "$EV" "merge $P41; re-login SSO" "$FL"
ok "a job with no URL: open" "$(evs "$ET")" "open $EV no-url rc=0"
fab "$ET" "$EV" "$NL" "$FL"
ok "a job with no URL on its own line: open" "$(evs "$ET")" "open $EV no-url rc=0"
fab "$ET" "$EV" "watch $RUN go green" "" "https://www.github.com/octo/demo/pull/7" "$H1"
ok "a task PR off github.com: open, no crash" "$(evs "$ET")" "open $EV no-commit rc=0"
fab "$ET" "$EV" "watch $RUN go green" ""
ok "a run-only hand-off with no PR and no head: open" "$(evs "$ET")" "open $EV no-commit rc=0"
fab "$ET" "$EV" "watch $RUN go green" "" https://github.com/octo/demo/pull/7 "$H1"
rest "$(wfruns "$HS" success 2026-12-01T11:00:00Z)"
ok "…with the task PR's head from the heads stamp: closed" "$(evs "$ET")" "closed $EV Q1 rc=0"
U11="$(for i in $(seq 1 11); do printf 'merge https://github.com/octo/demo/pull/%s; ' "$i"; done)"
fab "$ET" "$EV" "$U11" ""
ok "11 URLs in one hand-off: open past the bound" "$(evs "$ET")" "open $EV over-bound rc=0"
mk "$ET" in-review "$U9"
printf '%s OPEN %s -\n' "$P41" "$H1" > "$TMP/prs"
for i in $(seq 1 22); do
  h="$(printf 'e9e9e9e9-%08x' "$i")"
  bash "$FOLD" --add "$ET" "Q$i: do: finish the agent's hand-off $h — its jobs are in AWAITING.md; answer done, or with what its next round should know" >/dev/null
  printf '* %s needs handed off %s · hand-off %s · Q%s · session stopped by the tick · heads none\n' "$ST" "$U9" "$h" "$i" >> "$ET"
  printf 'merge %s\n%s\nfiled job merge %s\n' "$P41" "$FL" "$P41" > "$HO/$h.txt"
done
printf 'chase the vendor\nfiled job chase the vendor\n' > "$HO/e9e9e9e9-00000001.txt"
ok "21 needing reads (and one that needs none): 20 read, the rest deferred to the next tick" "$(ev "$ET" | cut -d' ' -f1 | sort | uniq -c | awk '{ print $2 "=" $1 }' | paste -sd' ' -)" "deferred=1 open=21 rc=0=1"
ok "…the deferred one and the 20 pr-not-merged are marked, the no-url one is not" \
  "$(ls "$B/.loopd/.step4-holds" | grep -c '^evidence_.*task-080-evidence.md_e9e9e9e9-000000')/$(ls "$B/.loopd/.step4-holds" | grep -c '_e9e9e9e9-00000001$')" 21/0
fab "$ET" "$EV" "$NE" "$FL"; ET2="$T/task-081-evidence.md"; fab "$ET2" e9e9e9e9-0000000f "merge https://github.com/octo/demo/pull/42" "filed pr https://github.com/octo/demo/pull/42 OPEN $H1 -"
printf '%s MERGED %s %s\nhttps://github.com/octo/demo/pull/42 OPEN %s -\n' "$P41" "$H1" "$MC" "$H1" > "$TMP/prs"; : > "$TMP/ghcalls"
evs "$ET" "$ET2" >/dev/null
ok "two tasks' PRs: one batched graphql read" "$(grep -c '^api graphql' "$TMP/ghcalls")" 1
ok "step 4 runs --evidence before --owed" \
   "$(grep -n 'session-handoff.sh --evidence <task-path>\|session-handoff.sh --owed <task-path>' "$S4" | cut -d: -f2- | sed 's/.*\(--[a-z]*\).*/\1/' | paste -sd' ' -)" "--evidence --owed"
printf '%s OPEN %s -\n' "$P41" "$H1" > "$TMP/prs"; rm -rf "$B/.loopd/.step4-holds"
fab "$ET" "$EV" "$NE" "$FL"; evs "$ET" >/dev/null
bash "$REPO/plugin/scripts/step4-hold.sh" set evidence "projects/demo/tasks/task-081-evidence.md@e9e9e9e9-0000000f" --instance "$B"
EQ="$(bash "$FOLD" --list "$ET" open_questions | sed -n 1p)"
( cd "$B" && bash "$FOLD" --clear "$EQ" done "$ET" >/dev/null 2>&1 )
ok "an answered hand-off: marked before, no line and its mark cleared after" \
  "$(bash "$FOLD" --list "$ET" open_questions | grep -c .)/$(evs "$ET")/$([ -e "$EM" ] && echo kept || echo gone)" "0/rc=0/gone"
ok "…a task not named keeps its evidence mark" "$(ls "$B/.loopd/.step4-holds" | grep -c 'task-081-evidence.md_e9e9e9e9-0000000f$')" 1
rm -f "$ET" "$ET.bak" "$ET2" "$ET2.bak"; all_blocked

echo "== a transport error: no hand-off, the round marked interrupted, genuine hand-offs unchanged =="
ENF="API unavailable — retry · API Error: Can't reach the API server — check your internet or DNS (ENOTFOUND)"
tcls() { PYTHONPATH="$REPO/plugin/scripts" python3 -c 'import sys; from transport_error import transport; print("transport" if transport(sys.argv[1]) else "filed")' "$1"; }
for t in ENOTFOUND ECONNRESET ETIMEDOUT overloaded_error '529 Service Unavailable' 'rate limit reached' "Can't reach the API server"; do
  ok "a CLI-prefixed line naming $t is transport" "$(tcls "API Error: $t")" transport
  ok "…$t inside agent prose is filed" "$(tcls "Retry the deploy once $t clears, then merge #7")" filed
done
ok "the measured ENOTFOUND line is transport" "$(tcls "$ENF")" transport
ok "a 401 is filed, a cause token beside it or not" "$(tcls 'API Error: 401 authentication_error · overloaded')" filed
ok "…and so are a 403, /login and a credit-balance line" \
   "$(tcls 'API Error: 403 ECONNRESET') $(tcls 'API Error: overloaded · Please run /login') $(tcls 'API Error: 529 · Credit balance is too low')" "filed filed filed"
TT="$T/task-090-outage.md"; nho() { ls "$HO" | grep -c '\.txt$'; }
mk "$TT" in-review "$U9"; printf "$DISP" software-engineer >> "$TT"
job "$U9" "$ENF"; solo blocked 1791557000020; : > "$TMP/calls"; H0="$(nho)"
ok "the measured ENOTFOUND message: interrupted, exit 0" "$(one "$TT")" "interrupted e9e9e9e9 $U9 rc=0"
ok "…no hand-off file and no Q<n>" "$(nho):$(bash "$FOLD" --list "$TT" open_questions | grep -c .):$(grep -c '^### Q' "$TT")" "$H0:0:0"
ok "…one round interrupted note" "$(grep -cE "^\* [0-9T:-]+Z round interrupted $U9 · transport error · session stopped by the tick\$" "$TT")" 1
ok "…and the session stopped by its short id" "$(cnt "$TMP/calls" "stop e9e9e9e9")" 1
solo blocked 1791557000020
ok "a retry in the same round: the same verdict, the note once" "$(one "$TT"):$(grep -c "round interrupted $U9" "$TT")" "interrupted e9e9e9e9 $U9 rc=0:1"
printf '* 2026-12-01T10:00:00Z woke %s for interrupted round\n' "$U9" >> "$TT"; solo blocked 1791557000020
ok "after its resume, the next interruption is noted again" "$(one "$TT" >/dev/null; grep -c "round interrupted $U9" "$TT")" 2
solo working 1791557000020
ok "--busy prints the same verdict" "$(one --busy "$TT")" "interrupted e9e9e9e9 $U9 rc=0"
mk "$TT" done "$U9"; solo blocked 1791557000021; H0="$(nho)"
ok "a done task: stopped only" "$(one "$TT")" "stopped e9e9e9e9 done rc=0"
ok "…nothing filed, no note" "$(nho):$(grep -cE 'hand-off|round interrupted' "$TT")" "$H0:0"
mk "$TT" in-review "$U9"; printf "$DISP" software-engineer >> "$TT"
job "$U9" "$(printf '%s\nrotate the prod API key' "$ENF")"; solo blocked 1791557000022
ok "a transport line beside an owner job: handed off as before" "$(one "$TT" | cut -d' ' -f1,4-)" "handed-off Q1 rc=0"
job "$U9" "Retry once the API Error: ENOTFOUND clears, then merge #7"; solo blocked 1791557000023
mk "$TT" in-review "$U9"; printf "$DISP" software-engineer >> "$TT"
ok "the tokens inside agent prose: handed off as before" "$(one "$TT" | cut -d' ' -f1,4-)" "handed-off Q1 rc=0"

echo "== --evidence closes a filed hand-off whose every job is the CLI's transport error =="
EX=e9e9e9e9-000000aa
fab "$TT" "$EX" "$ENF" ""; : > "$TMP/ghcalls"
ok "transport-only: closed, with no host read" "$(evs "$TT"):$(grep -c . "$TMP/ghcalls")" "closed $EX Q1 rc=0:0"
ok "…answered closed: transport error, no owner job, dated, no by" \
   "$(bash "$FOLD" --list "$TT" answered_questions | grep -cE "^[0-9T:-]+Z · Q1: do: finish the agent's hand-off $EX .* --- closed: transport error, no owner job\$")" 1
solo stopped 1791557000030
ok "…an open task's --owed owes the round" "$(run --owed "$TT" | sed -n '1p;2p' | paste -sd'|' -)" "owed $U9 $EX|round: resume"
fab "$TT" "$EX" "$ENF" ""
sed -i.bak -e 's/· software-engineer ·/· qa-reviewer ·/' -e 's/^status: in-review$/status: in-review\nassignee: software-engineer/' "$TT"
evs "$TT" >/dev/null
ok "a QA filer's transport close owes no round" "$(one --owed "$TT")" "not-owed transport rc=1"
fab "$TT" "$EX" "$ENF" ""; sed -i.bak 's/^status: in-review$/status: done/' "$TT"
ok "a done task's: closed, and owes none" "$(evs "$TT"):$(one --owed "$TT")" "closed $EX Q1 rc=0:not-owed task-done rc=1"
fab "$TT" "$EX" "$ENF" ""; printf 'filed job rotate the prod API key\n' >> "$HO/$EX.txt"
ok "a mixed stored text stays open for the owner" "$(evs "$TT")" "open $EX no-url rc=0"
fab "$TT" "$EX" "$ENF" ""; printf '%s\n' "$ENF" > "$HO/$EX.txt"
ok "no filed job line: stays open" "$(evs "$TT")" "open $EX no-url rc=0"
rm -f "$HO/$EX.txt"
ok "no stored text: stays open" "$(evs "$TT")" "open $EX no-text rc=0"
rm -f "$TT" "$TT.bak"; all_blocked

echo "== interrupted-round.sh: counted and resumed once per interruption; an outage ends in escalate =="
TEPY="$REPO/plugin/scripts/transport_error.py"
ok "the classifier parses as Python 3.9 and imports nothing from plugin/core" \
   "$(python3 -c 'import ast, sys; t = ast.parse(open(sys.argv[1]).read(), feature_version=(3, 9)); print(any("core" in (getattr(n, "module", "") or "") or any("core" in a.name for a in getattr(n, "names", [])) for n in ast.walk(t) if isinstance(n, (ast.Import, ast.ImportFrom))))' "$TEPY")" False
IR="$REPO/plugin/scripts/interrupted-round.sh"
irs() { ( cd "$B" && bash "$IR" "$@" 2>/dev/null ); echo "rc=$?"; }
ir() { irs "$@" | paste -sd' ' -; }
TT="$T/task-091-resume.md"; mkdir -p "$TMP/wt91"; CFG0="$(cat "$B/instance.config.json")"
printf '{ "org": "example-user-008", "maxStallRounds": 3 }\n' > "$B/instance.config.json"
mk "$TT" in-review "$U9"; sed -i.bak "s#^status: in-review\$#status: in-review\nworktree: $TMP/wt91#" "$TT"; printf "$DISP" software-engineer >> "$TT"
( cd "$B" && bash "$SESS" remember "$B" "$U9" )
outage() { job "$U9" "$ENF"; solo blocked 1791557000040; one "$TT" >/dev/null; }
ok "no interrupted round: not owed" "$(ir "$TT")" "not-owed no-interrupted-round rc=1"
outage; : > "$TMP/calls"; mkdir -p "$TMP/other-profile"
ok "recorded under another profile: unknown, nothing launched or counted" \
   "$(CLAUDE_CONFIG_DIR="$TMP/other-profile" ir "$TT"):$(grep -c '^resume ' "$TMP/calls"):$(grep -c '^stall_count:' "$TT")" "rc=2:0:0"
ok "tick 1: the interrupted round resumed by its full id" "$(ir "$TT"):$(cnt "$TMP/calls" "resume $U9 The tick stopped this session: its round ended on a Claude API or network error.")" "woke $U9 rc=0:1"
ok "…the tagged note and the count written" \
   "$(grep -c "woke $U9 for interrupted round" "$TT"):$(bash "$REPO/plugin/scripts/stall-counter.sh" status "$TT" | cut -d' ' -f1,3)" "1:stall_count=1 last_blocker=transport"
solo stopped 1791557000040
ok "…once: the same tick again is not owed" "$(ir "$TT")" "not-owed already-resumed rc=1"
outage
ok "tick 2: the next interruption is counted and resumed" "$(ir "$TT"):$(bash "$REPO/plugin/scripts/stall-counter.sh" status "$TT" | cut -d' ' -f1)" "woke $U9 rc=0:stall_count=2"
outage
ok "tick 3 at maxStallRounds: escalated, the task blocked" "$(ir "$TT"):$(grep -c '^status: blocked$' "$TT")" "escalated rc=0:1"
ok "…three outage ticks: two resumes, no fresh dispatch" "$(grep -c '^resume ' "$TMP/calls"):$(grep -vc '^resume \|^stop ' "$TMP/calls")" "2:0"
mk "$TT" in-review "$U9"; sed -i.bak "s#^status: in-review\$#status: in-review\nworktree: $TMP/wt91#" "$TT"; printf "$DISP" qa-reviewer >> "$TT"
outage
ok "an interrupted qa-reviewer round is not resumed" "$(ir "$TT")" "not-owed qa-reviewer rc=1"
sed -i.bak 's/^status: in-review$/status: done/' "$TT"
ok "nor one on a done task" "$(ir "$TT")" "not-owed task-done rc=1"
for c in 'API Error: 400 invalid_request_error: max_tokens: 512 too small' 'API Error: 404 model not found https://api.example.com:543/v1' \
         'API Error: 503 from staging payments — please restart it' 'API Error: please restart staging, it is overloaded'; do
  ok "QA 1: a cause not right after the prefix is filed: ${c:11:28}" "$(tcls "$c")" filed
done
for c in 'API Error: 500 {"type":"error","error":{"type":"api_error"}}' 'API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}' \
         'API Error: Request timed out.' 'API Error: Connection error.'; do
  ok "QA 1-2: the CLI's own line is transport: ${c:11:28}" "$(tcls "$c")" transport
done
irwt() { mk "$TT" in-review "$U9"; sed -i.bak "s#^status: in-review\$#status: in-review\nworktree: $TMP/wt91#" "$TT"; printf "$DISP" software-engineer >> "$TT"; outage; : > "$TMP/calls"; }
mkdir -p "$TMP/irs"; cp -R "$REPO/plugin/scripts/." "$TMP/irs/"
printf '%s\n' '#!/usr/bin/env bash' 'case "$1" in record) echo ESCALATE; exit 1 ;; escalate) [ -f "$STUB_DIR/esc-ok" ] || exit 3; sed -i.bak "s/^status: .*/status: blocked/" "$2" ;; esac' > "$TMP/irs/stall-counter.sh"
irwt
ok "QA 3: escalate fails at the cap: exit 3, nothing resumed" "$( (cd "$B" && bash "$TMP/irs/interrupted-round.sh" "$TT" >/dev/null 2>&1); echo $?):$(grep -c '^resume ' "$TMP/calls")" "3:0"
ok "…and the next tick still escalates, never resumes" "$( (cd "$B" && bash "$TMP/irs/interrupted-round.sh" "$TT" >/dev/null 2>&1); echo $?):$(grep -c '^resume ' "$TMP/calls")" "3:0"
touch "$TMP/esc-ok"
ok "…until escalate lands" "$(cd "$B" && bash "$TMP/irs/interrupted-round.sh" "$TT" 2>/dev/null):$(grep -c '^status: blocked$' "$TT"):$(grep -c '^resume ' "$TMP/calls")" "escalated:1:0"
rm -f "$TMP/esc-ok"
UC=f0f0f0f0-0000-4000-8000-0000000000f0
irwt
printf '[{"id":"e9e9e9e9","sessionId":"%s","kind":"background","state":"stopped","startedAt":1},{"id":"f0f0f0f0","sessionId":"%s","kind":"background","state":"working","startedAt":2}]\n' "$U9" "$UC" > "$TMP/agents.json"
export STUB_RESUME_OUT="note: woke session e9e9e9e9 with its saved options (x) and started a copy as f0f0f0f0.\nbackgrounded · f0f0f0f0 · demo"
ok "QA 4: a resume that forked: resumed <copy>, note, session and profile written" \
   "$(ir "$TT"):$(grep -c "resumed $UC for interrupted round" "$TT"):$(grep -c "^session: $UC\$" "$TT"):$(bash "$SESS" profile-of "$B" "$UC" >/dev/null 2>&1 && echo kept)" "resumed $UC rc=0:1:1:kept"
ok "…and is not resumed a second time" "$(ir "$TT")" "not-owed already-resumed rc=1"
irwt; export STUB_RESUME_OUT="backgrounded · abcd1234 · demo\nstarted a copy as abcd1234."
ok "QA 4: a resume whose id is unread: exit 3, noted, task blocked" \
   "$(ir "$TT"):$(grep -c 'resume launched; session id unresolved: abcd1234' "$TT"):$(grep -c '^status: blocked$' "$TT")" "rc=3:1:1"
ok "…and never launched again" "$(ir "$TT"):$(grep -c '^resume ' "$TMP/calls")" "not-owed already-resumed rc=1:1"
unset STUB_RESUME_OUT
ok "step 4 calls it in one line, before the listing save" \
   "$(awk '/scripts\/interrupted-round.sh <task-path>/ { a = NR } /Save the session listing once/ { b = NR } END { print (a && a < b) }' "$S4")" 1
ok "…its stalled-resume check records the same blocker" "$(cnt "$S4" '(`transport` after a `for interrupted round` note)')" 1
ok "…and the standing grant names the stop, in step 4 and the seed" \
   "$(cnt "$S4" "lists the human's jobs or only the CLI's transport error, is the tick's"):$(cnt "$REPO/plugin/seed/CLAUDE.md" 'or found only a transport error')" 1:1
printf '%s\n' "$CFG0" > "$B/instance.config.json"; rm -f "$TT" "$TT.bak"; all_blocked

echo "== a job that only asks for an answered Q<n>: closed at filing, owed in the same tick (loopd-core task-068) =="
QT="$T/task-100-asks.md"; QN=0
QA6='2026-12-15T11:00:00Z · Q6: advisor: which bound? --- yolo default: D93'
asks() { # <needs> [<answered, comma-separated quoted>] [<open>] [<status>] [<role>] — a blocked U9 round on the task
  local a="${2:-}"
  mk "$QT" "${4:-in-progress}" "$U9" "${3:-[ ]}"
  A="[ ${a:-\"$QA6\"} ]" G="${ASG-software-engineer}" python3 - "$QT" <<'PY'
import os, sys
p = sys.argv[1]; s = open(p).read(); g = os.environ["G"] and "\nassignee: " + os.environ["G"]
open(p, "w").write(s.replace("\n---\n", "%s\npr: [ https://github.com/octo/demo/pull/846 ]\nanswered_questions: %s\n---\n" % (g, os.environ["A"]), 1))
PY
  [ "${5:-}" = none ] || printf "$DISP" "${5:-software-engineer}" >> "$QT"
  QN=$((QN + 1)); job "$U9" "$1"; solo blocked "$((1791558100000 + QN))"
}
opens() { bash "$FOLD" --list "$QT" open_questions | grep -c ': do: '; }
verb() { one "$QT" | cut -d' ' -f1; }
owed() { ( cd "$B" && bash "$SH" --owed "$QT" 2>/dev/null ) | sed -n '2,3p' | paste -sd'|' -; }
deliver() { printf '* 2026-12-15T12:00:00Z woke %s for hand-off %s\n' "$U9" "$(id_of "$QT")" >> "$QT"; }

asks 'Answer Q6 in task-100'; : > "$TMP/calls"
OUT="$(one "$QT")"; IDQ="$(id_of "$QT")"
ok "a yolo-defaulted Q6: closed, not handed off" "$OUT" "closed-jobs e9e9e9e9 $IDQ Q7 rc=0"
ok "…no open do: entry" "$(opens)" 0
ok "…the entry written answered, with no by" "$(bash "$FOLD" --list "$QT" answered_questions | grep -cE "^[0-9T:-]+Z · Q7: do: finish the agent's hand-off $IDQ .* --- Q6: yolo default: D93\$")" 1
ok "…one needs handed off note" "$(grep -c "needs handed off $U9 · hand-off $IDQ · Q7 · all closed Q6 · session stopped by the tick · heads unknown$" "$QT")" 1
render
ok "…no owner row" "$(grep -c 'task-100-asks' "$AWF")" 0
ok "…and the session stopped" "$(cnt "$TMP/calls" "stop e9e9e9e9")" 1
ok "…owed at once: resume, with the answer on one line" "$(owed)" "round: resume|answer: Q6: yolo default: D93"
ok "…the agent's own line kept for an audit" "$(cat "$HO/$IDQ.closed")" 'Answer Q6 in task-100'
ok "…and no merge hold from it" "$(bash "$REPO/plugin/scripts/merge-hold.sh" check "$QT" --head "$HH" --instance "$B" 2>/dev/null | grep -c 'hand-off open')" 0
deliver
ok "…once delivered, not owed again" "$(one --owed "$QT")" "not-owed already-resumed rc=1"
solo blocked 1791558200000
ok "the resumed round asks for it again: filed for the owner" "$(one "$QT" | cut -d' ' -f1,4-)" "handed-off Q8 rc=0"
ok "…and --evidence leaves that one to the owner" "$(evs "$QT")" "open $(id_of "$QT") no-url rc=0"
asks 'answer Q6'
ok "a stop that does not land: exit 3" "$(STUB_STUCK=1 one "$QT")" "rc=3"
ok "…the retry prints the same verb and writes nothing twice" "$(verb):$(grep -c 'needs handed off' "$QT"):$(bash "$FOLD" --list "$QT" answered_questions | grep -c ': do: ')" "closed-jobs:1:1"
FORK=f0f0f0f0-0000-4000-8000-0000000000f0
asks 'answer Q6'; one "$QT" >/dev/null
printf '* 2026-12-15T12:00:00Z resumed %s for hand-off %s\n' "$FORK" "$(id_of "$QT")" >> "$QT"
sed -i.bak "s/^session: .*/session: $FORK/" "$QT"; job "$FORK" 'answer Q6'
printf '[{"id":"f0f0f0f0","sessionId":"%s","kind":"background","state":"blocked","startedAt":1791558300000}]\n' "$FORK" > "$TMP/agents.json"
ok "a resume that forked is the same session: its repeat is filed" "$(verb)" handed-off

echo "== …the observed line closes, and so do these shapes =="
QA3='2026-12-15T21:20:06Z by cbmono · Q3: Criteria 4 and 6 ask for tables in the PR body, and they do not fit. Accept the task doc as their home? --- yes: accept the task doc'
L846='Q3: accept the task doc as the home for the criteria-4/6 tables, then merge PR #846'
asks "$L846" "\"$QA3\""; RC0="$(ls -A "$B/.loopd" | grep -c receipt)"
ok "Q3 …, then merge PR #846 of this task: closed" "$(verb)" closed-jobs
ok "…owed with Q3's answer" "$(owed)" "round: resume|answer: Q3: yes: accept the task doc"
render
ok "…no merge row and no receipt from this path" "$(grep -c 'task-100-asks' "$AWF"):$(ls -A "$B/.loopd" | grep -c receipt)" "0:$RC0"
for l in 'Q6: which bound?' 'answer Q6.' 'answer Q6 in demo/task-100' 'Answer Q3 and Q6 in task-100-asks.md: accept the bound' 'answer Q6, then merge PR #846'; do
  asks "$l" "\"$QA3\", \"$QA6\""; ok "closes: $l" "$(verb)" closed-jobs
done
asks $'answer Q6\nanswer Q3' "\"$QA3\", \"$QA6\""; one "$QT" >/dev/null
ok "two closed jobs: both answers on one line" "$(owed)" "round: resume|answer: Q6: yolo default: D93 · Q3: yes: accept the task doc"
asks 'Q6: which bound?' '"2026-12-15T11:00:00Z · advisor: Q6: which bound? --- yolo default: D93"'
ok "closes: a Q6 the advisor raised, in its words" "$(verb)" closed-jobs
asks 'answer Q6' '' '' '' qa-reviewer
ok "a QA-filed job: closed" "$(verb):$(opens)" closed-jobs:0
ok "…and owed as a fresh round of the assignee" "$(owed)" "round: dispatch software-engineer|answer: Q6: yolo default: D93"

echo "== …and every other line is filed as today =="
files() { # <what> <needs> [<answered>] [<open>] [<status>] [<role>]
  asks "${@:2}"; ok "files: $1" "$(verb):$(opens)" handed-off:1
}
files "Q6 named in passing"                 'tell us whether Q6 still holds'
files "no colon after a leading Q6"         'Q6 needs a yes'
files "a list bullet before it"             '- answer Q6'
files "another task's Q6"                   'answer Q6 in task-020'
files "another project's task of this number" 'answer Q6 in other/task-100'
files "another task named later on the line" 'Q6: the bound in task-020'
files "…or spelled as words"                'Q6: the bound in task 20'
files "a Q<n> nobody asked"                 'answer Q9'
files "one answered and one not"            'answer Q6 and Q9'
files "a second Q<n> in the text, unanswered" 'Q6: the bound as Q9'
files "an answered do: entry"               'answer Q6' '"2026-12-15T11:00:00Z · Q6: do: rotate the key --- done"'
files "a do: entry closed on evidence"      'answer Q6' '"2026-12-15T11:00:00Z · Q6: do: finish the agent'"'"'s hand-off e9e9e9e9-000000bb — x --- closed on evidence: https://github.com/octo/demo/pull/7"'
files "Q6 answered before and asked again"  'answer Q6' "\"$QA6\", \"2026-12-15T11:30:00Z · Q6: which limit? --- 5\""
files "a merge of a PR that is not this task's" 'answer Q6, then merge PR #847'
files "a merge with a condition"            'answer Q6, then merge PR #846 once CI is green'
for c in ', rotate the key' '; rotate the key' ' and rotate the key' ', then rotate the key' '. Rotate the key' ' — rotate the key' ' (rotate the key)' ' by rotating the key'; do
  files "a trailing clause:$c"              "answer Q6$c"
done
files "…after the colon form too"           'Q6: which bound. Then rotate the key'
files "…and one joined by a word or a slash" $'Q6: which bound while rotating\nQ6: which bound / rotate the key'
files "…one clause that Q6 never held"       'Q6: rotate the key'
files "…the same after answer Q6"          'answer Q6: rotate the key'
files "…one word of it that Q6 never held"  'Q6: which bound for staging'
files "…words in another script"            'Q6: смените ключ'
files "…beside words Q6 held"              'Q6: which bound 鍵を更新'
files "…a character outside plain text"    'Q6: which bound ⇒ staging'
files "…a merge hidden in the text"         'Q6: merge PR #999'
ASG='' files "a QA-filed job, no assignee to send it to" 'answer Q6' '' '' '' qa-reviewer
files "no role to send the round to"        'answer Q6' '' '' '' none
ok "…with today's entry, note and stored text" \
   "$(bash "$FOLD" --list "$QT" open_questions | grep -c "^Q7: do: finish the agent's hand-off $(id_of "$QT") — its jobs are in AWAITING.md; answer done, or with what its next round should know$"):$(grep -c ' · Q7 · session stopped by the tick · heads unknown$' "$QT"):$(paste -sd'|' - < "$HO/$(id_of "$QT").txt")" \
   "1:1:answer Q6|filed job answer Q6"
asks 'chore: answer Q6'
ok "files: a chore: line" "$(one "$QT" | cut -d' ' -f1,4-):$(opens)" "handed-off Q7 chore rc=0:1"
for s in done cancelled; do
  asks 'answer Q6' '' '' "$s"; ok "files: a $s task" "$(verb):$(opens)" stopped:1
done
asks 'answer Q6'; solo working 1791558400000
ok "files: --busy" "$(one --busy "$QT" | cut -d' ' -f1):$(opens)" handed-off:1
ok "…which --evidence never closes by its Q<n>" "$(evs "$QT")" "open $(id_of "$QT") no-url rc=0"
ok "--prompt never reaches the close" "$(awk '/^if \[ "\$prompt" = 1 \]; then/ { p = NR } /answered_jobs.py" "\$task"/ { c = NR } END { print (p && c > p) }' "$SH")" 1

echo "== …a mixed hand-off: the open jobs filed, the closed answers ride along =="
MX=$'Answer Q6 in task-100\nrotate the prod API key\n  revoke the old one'
asks "$MX"; IDX="$(python3 -c 'import hashlib, sys; print("e9e9e9e9-" + hashlib.sha256("\n".join(sys.argv[1:]).encode()).hexdigest()[:8])' "$U9" "$((1791558100000 + QN))" 'Answer Q6 in task-100 rotate the prod API key revoke the old one')"
ok "handed off, the id over the full text" "$(one "$QT")" "handed-off e9e9e9e9 $IDX Q7 rc=0"
ok "…the store holds the open jobs, then closed job Q6" "$(paste -sd'|' - < "$HO/$IDX.txt")" \
   "rotate the prod API key revoke the old one|filed job rotate the prod API key|filed job revoke the old one|closed job Q6"
render
ok "…the row shows the open jobs only" "$(grep -c 'task-100-asks.*rotate the prod API key' "$AWF"):$(grep -c 'task-100-asks.*Answer Q6' "$AWF")" 1:0
ok "…unanswered: not owed" "$(one --owed "$QT")" "not-owed unanswered rc=1"
( cd "$B" && bash "$ANS" --instance "$B" "$QT" Q7 --text 'done, both' ) >/dev/null 2>&1
ok "…answered: the closed answer is appended" "$(owed)" "round: resume|answer: done, both · Q6: yolo default: D93"
mv "$HO/$IDX.txt" "$TMP/moved.txt"
ok "…on a clone without the stored text too" "$(owed)" "round: resume|answer: done, both · Q6: yolo default: D93"
asks "$MX" '' '' '' qa-reviewer; one "$QT" >/dev/null
( cd "$B" && bash "$ANS" --instance "$B" "$QT" Q7 --text 'done' ) >/dev/null 2>&1
ok "…QA-filed and answered done: the closed answer still owes the assignee a round" "$(owed)" "round: dispatch software-engineer|answer: done · Q6: yolo default: D93"
asks "$MX" '' '' '' qa-reviewer; one "$QT" >/dev/null
( cd "$B" && bash "$ANS" --instance "$B" "$QT" Q7 --text 'closed: transport error, no owner job' ) >/dev/null 2>&1
ok "…and closed as a transport error: still owed, with Q6's answer" "$(owed)" "round: dispatch software-engineer|answer: closed: transport error, no owner job · Q6: yolo default: D93"

echo "== …a job asking for an open Q<n>: filed, then owed once that Q<n> is answered =="
asks 'answer Q8' '' '[ "Q8: which region?" ]'
ok "an open Q8: filed as today" "$(verb):$(opens)" handed-off:1
IDO="$(id_of "$QT")"
ok "…--evidence leaves it while Q8 is open" "$(evs "$QT"):$(one --owed "$QT")" "open $IDO no-url rc=0:not-owed unanswered rc=1"
( cd "$B" && bash "$ANS" --instance "$B" "$QT" Q8 --text 'eu-central-1' ) >/dev/null 2>&1
ok "Q8 answered: the next --evidence closes it, no done from the owner" "$(evs "$QT"):$(opens)" "closed $IDO Q9 rc=0:0"
ok "…with no by" "$(bash "$FOLD" --list "$QT" answered_questions | grep -cE "^[0-9T:-]+Z · Q9: do: .* --- Q8: eu-central-1\$")" 1
ok "…and the round is owed" "$(owed)" "round: resume|answer: Q8: eu-central-1"
ok "…the filed text kept for an audit" "$(paste -sd'|' - < "$HO/$IDO.closed")" 'answer Q8|filed job answer Q8'
deliver; solo blocked 1791558500000
ok "…the same job again: filed for the owner, and not closed again" "$(verb):$(evs "$QT"):$(opens)" "handed-off:open $(id_of "$QT") no-url rc=0:1"
asks $'answer Q8\nrotate the key' '' '[ "Q8: which region?" ]'; one "$QT" >/dev/null
( cd "$B" && bash "$ANS" --instance "$B" "$QT" Q8 --text 'eu-central-1' ) >/dev/null 2>&1
ok "one job of two answered: still the owner's" "$(evs "$QT"):$(opens)" "open $(id_of "$QT") no-url rc=0:1"
mv "$QT" "$TMP/asks-done.md"; all_blocked

echo "== not its case, and unknown =="
: > "$TMP/calls"
ok "blocked with no needs" "$(one "$T/task-031-none.md")" "not-handed-off no-needs rc=1"
ok "a live waitingFor prompt is never handed off" "$(one "$T/task-033-prompt.md")" "not-handed-off waiting-for rc=1"
ok "working: not blocked" "$(one "$T/task-032-working.md")" "not-handed-off not-blocked working rc=1"
ok "an unreadable registry is unknown" "$(STUB_FAIL=1 one "$T/task-031-none.md")" "rc=2"
ok "no task document is unknown" "$(one "$T/none.md")" "rc=2"
ok "…and none of them was stopped" "$(grep -c '^stop ' "$TMP/calls")" 0
all_blocked
ok "a stop that does not land: exit 3" "$(STUB_STUCK=1 one "$T/task-011-done.md")" "rc=3"

echo "== the step files and the board say so =="
ok "step 4 hands a needs off" "$(cnt "$S4" 'scripts/session-handoff.sh <task-path>')" 1
ok "…never attaches it" "$(cnt "$S4" '**Hand it off, never attach:**')" 1
ok "…has a stopped row that reaches the owed read" "$(grep -c '^   | `stopped` or `done` | either, after a hand-off |' "$S4")" 1
ok "…and runs it" "$(cnt "$S4" 'scripts/session-handoff.sh --owed <task-path>')" 1
ok "…and sends a QA hand-off's answer to a fresh round" "$(cnt "$S4" 'dispatch a fresh `loopd:<role>` round as step 3 spawns it')" 1
ok "step 5 stops a done task's session through it" "$(cnt "$S5" 'scripts/session-handoff.sh <task-path>')" 1
ok "…filing a pending needs first" "$(cnt "$S5" '**A `needs` it still holds is filed first**')" 1
ok "step 4 describes the chore row" "$(cnt "$S4" 'the row is the same `👉 do` reminder')" 1
ok "…and the already-answered line" "$(cnt "$S4" 'already-answered Q<n>`**')" 1
ok "…and the closed-jobs line" "$(cnt "$S4" '**`closed-jobs <short> <id> Q<n>`**')" 1
for f in plugin/agents/software-engineer.md plugin/agents/devops-engineer.md plugin/agents/qa-reviewer.md \
         plugin/seed/CONVENTIONS.md plugin/seed/conventions/rounds.md; do
  ok "$f names the chore: marker" "$(grep -q '`chore:`' "$REPO/$f" && echo yes)" yes
done
tagged() { [ "$(cnt "$1" 'tag: for hand-off <id>')" = 1 ] && echo yes || echo no; }
ok "…and has the delivery note copy the tag: line" "$(tagged "$S4")" yes
sed 's/tag: for hand-off <id>//' "$S4" > "$TMP/s4-untagged.md"
ok "…a step 4 without it fails that check" "$(tagged "$TMP/s4-untagged.md")" no
ok "…a hand-off resume writes the tagged note instead of the bare one" \
   "$(cnt "$S4" '**the tagged note is written in place of the bare `woke`/`resumed` note the calls below write, never beside it**')" 1
ok "no line in either runs claude rm" "$(cat "$S4" "$S5" | grep -E 'claude rm' | grep -vcE 'Never `claude rm`|never `claude rm`|`rm` is the human' | tr -d ' ')" 0
ok "the board says promotion only for a draft" "$(grep -c 'if t.get("status") == "draft" else' "$BOARD")" 1

echo "== a hand-off that only asks to merge the task's own PR does not hold that merge =="
MH="$REPO/plugin/scripts/merge-hold.sh"; MO="$TMP/mo"; MT="$MO/projects/p/tasks/task-001-mo.md"; MID=aaaaaaaa-bbbbbbbb
MHEAD="$(printf 'c%.0s' $(seq 40))"; MU=https://github.com/example-user-007/widget/pull
mkdir -p "$MO/projects/p/tasks" "$MO/.loopd/.handoffs"; printf '{}\n' > "$MO/instance.config.json"
mo() { # <job line>... — a task naming PR 12 and 13, one open hand-off at MHEAD filing these jobs
  printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: [ "%s/12", "%s/13" ]\nopen_questions:\n  - "Q1: do: finish the agent'"'"'s hand-off %s (see AWAITING.md)"\n---\n\n# Notes\n\n* 2026-12-20T10:00:00Z needs handed off e9e9e9e9-0000-4000-8000-000000000000 · hand-off %s · Q1 · session stopped by the tick · heads %s\n' \
    "$MU" "$MU" "$MID" "$MID" "$MHEAD" > "$MT"
  { echo "$1"; printf 'filed job %s\n' "$@"; } > "$MO/.loopd/.handoffs/$MID.txt"
}
both() { # -> check's answer|verify's answer, the read merge-permit.sh step 5 makes
  local c v
  c="$(bash "$MH" check "$MT" --head "$MHEAD" --instance "$MO" --record --repo example-user-007/widget --pr 12 2>&1)"
  v="$(bash "$MH" verify --bundle "$MO" --repo example-user-007/widget --pr 12 --head "$MHEAD" 2>&1)" && v=permit
  printf '%s|%s' "$c" "$v"; }
for j in 'merge example-user-007/widget#12' 'Merge #12' 'merge PR #12 and #13' "merge $MU/12." 'merge widget#13'; do
  mo "$j"; ok "merge-only job '$j': clear, and merge-permit's read permits" "$(both)" "clear|permit"
done
mo 'merge #12' 'merge PR #13'; ok "two merge-only jobs: clear" "$(both)" "clear|permit"
mo 'merge #12' 'rotate the staging token'; ok "a merge job beside another job: held, in both reads" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
mo 'Review and merge #12'; ok "review and merge (D67): held, in both reads" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
mo 'answer Q1 then merge #12'; ok "answer then merge: held" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
mo 'merge #14'; ok "a merge-only job naming a PR not in pr:: held, in both reads" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
mo 'merge other/widget#12'; ok "…or the right number in another repo: held" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
mo 'merge #12'; rm -f "$MO/.loopd/.handoffs/$MID.txt"; ok "no stored jobs to read: held" "$(both)" "hand-off open|merge held at $MHEAD: hand-off (merge-hold.sh)"
ok "merge-permit.sh step 5 is that verify read" "$(grep -c '"$HOLD" verify --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head"' "$REPO/plugin/scripts/merge-permit.sh")" 1

echo "== the header's ranges =="
ok "--help ends with the header's last line" "$(bash "$SH" --help | tail -1)" "# string did not. Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh."
ok "usage ends with the synopsis's last line" "$(bash "$SH" 2>&1 | tail -1 | sed 's/^# *//')" "(loopd-core D286), and AWAITING.md re-rendered. Exit 1 on either: no such open hand-off."

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
