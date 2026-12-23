#!/usr/bin/env bash
#
# tick-delta-steps.test.sh — `plugin/scripts/tick-delta.sh`, part three of three: the steps line
# (step 3 read by plugin/scripts/dispatchable-ready.sh), step-4 hold marks, hand-offs, the tick's own comment, a closed project's stray folder and the
# plumbing. Each section builds its own bundle; the gh and claude stubs are tests/tick-delta.lib.sh's.
#
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"

claude_stub
SR=33333333-aaaa-bbbb-cccc-000000000003

echo "== the steps line: step 3 for what it can act on, step 4 for what moved since the record =="
G="$TMP/gate"; GG="$TMP/gategh"; GC="$TMP/gatecl"; GT="$G/projects/g/tasks"; GU=https://github.com/example-org/example-repo/pull/3
mkdir -p "$GT" "$G/$AB_MERGE_HOLDS" "$GG" "$GC"; : > "$GC/states"
printf 'stub\n' > "$G/$AB_SCHEMA"; printf '/%s/\n/%s\n/%s\n' "$AB_DIR" "$AB_STATE_DIR" "$AB_SCHEMA" > "$G/.gitignore"
printf '{ "reviewers": { "example-org/example-repo": { "login": "dave-bot", "trigger": "@dave-bot review" } } }\n' > "$G/instance.config.json"
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$G/projects/g/project.md"
gtask() { printf -- '---\ntype: Task\n%bstatus: %s\npr: [%s]\n---\n%b' "$3" "$2" "${4:+\"$4\"}" "${5:-}" > "$GT/$1.md"; }
gtask t in-review "kind: build\n" "$GU"
GIT -C "$G" init -q && GIT -C "$G" add -A && GIT -C "$G" commit -qm init
E0="$(jq -n '"2026-12-05T10:00:00Z" | fromdateiso8601')"; GNOW="$E0"
gpr() { GHDIR="$GG" prj 3 OPEN "${1:-abc1234}" NONE "" "" '{"nodes":[{"id":"C1","author":{"login":"alice","__typename":"User"},"body":"x","createdAt":"2026-12-05T10:00:00Z"}]}'; }
gpr
GW() { PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" TICK_DELTA_NOW="$GNOW" "$SRC" "$@" --instance "$G"; }
gc() { GIT -C "$G" add -A && GIT -C "$G" commit -qm "$1" >/dev/null; }
gdig() { rm -rf "$G/$AB_TICK_START"; GW digest 2>/dev/null; }
gtick() { gdig >/dev/null; GW record >/dev/null 2>&1; }
gs() { gdig | grep '^steps:' | grep -c "step-$1"; }

gr() { gtask r ready "$1"; gc "$2"; gs 3; }
ok "step 3: a research ready task does not name it"         "$(gr 'kind: research\n' research)" 0
ok "…nor a dependency-blocked one"                          "$(gr 'kind: build\ndepends_on: [ t ]\n' dep)" 0
ok "…a dispatchable one does"                               "$(gr 'kind: build\n' dispatchable)" 1
REF='Q1: dispatch refused: the classifier. The host denied this tick permission to spawn an agent. Remedy: x. Cleared by the next spawn that succeeds.'
ok "…and one held only by a dispatch refused: entry"        "$(gr "kind: build\nopen_questions: [ \"$REF\" ]\n" refused)" 1
ok "…and one whose open questions are all answered"         "$(gr 'kind: build\nopen_questions: [ "Q1: which? --- this one" ]\n' answered)" 1
ok "…but not one with an unanswered question beside them"   "$(gr "kind: build\nopen_questions: [ \"$REF\", \"Q2: which?\" ]\n" mixed)" 0
ok "…nor a research task held by a dispatch refused: entry" "$(gr "kind: research\nopen_questions: [ \"$REF\" ]\n" research-refused)" 0
gtask r ready 'kind: build\n'; gc dispatchable-again
mkdir -p "$TMP/gbroken"; cp -R "$REPO/plugin/scripts/." "$TMP/gbroken/"; cp -R "$REPO/plugin/tick-steps" "$TMP/tick-steps" 2>/dev/null
printf '#!/usr/bin/env bash\nexit 2\n' > "$TMP/gbroken/dispatchable-ready.sh"
rm -rf "$G/$AB_TICK_START"
gbr="$(PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" bash "$TMP/gbroken/tick-delta.sh" digest --instance "$G" 2>/dev/null)"; rc=$?
ok "dispatchable-ready.sh exit 2 fails the digest, never an empty step 3" "$rc:$(grep -c '^steps:' <<<"$gbr")" 2:0
rm -f "$GT/r.md"; gc no-ready

rm -f "$G/$AB_STATE_DIR"
ok "step 4: no record owes it"                              "$(gs 4)" 1
gtick
ok "…an unchanged PR does not"                              "$(gs 4)" 0
gpr def5678
ok "…a moved PR does"                                       "$(gs 4)" 1
gpr; sed -i.bak "s|^pr $GU .*|pr $GU unread|" "$G/$AB_STATE_DIR"
ok "…a pr unread line in the record does"                   "$(gs 4)" 1
sed -i.bak "/^pr /d" "$G/$AB_STATE_DIR"
ok "…a PR URL the record lacks does"                        "$(gs 4)" 1
: > "$G/$AB_STATE_DIR"
ok "…an empty record does"                                  "$(gs 4)" 1
gtick; GNOW=$((E0 + 61 * 60))
ok "…a wait-expired crossing since the record does"         "$(gs 4)" 1
gtick
ok "…and once recorded, the same wait-expired line does not" "$(gdig | grep -c '^wait-expired '):$(gs 4)" 1:0
printf 'abc1234\t2\thold\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "…a non-human merge hold on its PR does"                 "$(gs 4)" 1
printf 'abc1234\t2\thuman\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "…a human one does not"                                  "$(gs 4)" 0
rm -f "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"

echo "== step4-hold.sh marks: check wakes on a live, due one, and owes4 owes step 4 for it =="
S4D="$G/$AB_STEP4_HOLDS"; mkdir -p "$S4D"; GE="projects/g/tasks/t.md@0a1b2c3d-4e5f6a7b"
s4() { printf '%s\t%s\t%s\t1\t%s\n' "$1" "$2" "$3" "${4:-live}" > "$S4D/$1_$(printf '%s' "$2" | tr -c 'A-Za-z0-9._-' '_')"; }
s4n() { GW check 2>&1 | grep -c "^DELTA: step4-hold.sh marks a $1 hold on $2 — step 4 retries it.$"; }
gtick
for k in unread quota evidence; do
  key='example-org/example-repo#3'; [ "$k" = evidence ] && key="$GE"
  rm -f "$S4D"/*; s4 "$k" "$key" $((GNOW - 1))
  ok "$k: a live, due mark -> its DELTA"                    "$(s4n "$k" "$key")" 1
  ok "…and owes4 owes step 4"                              "$(gs 4)" 1
  s4 "$k" "$key" $((GNOW + 60))
  ok "$k: before its not-before time -> no DELTA"           "$(s4n "$k" "$key")" 0
  ok "…and no step 4"                                      "$(gs 4)" 0
  s4 "$k" "$key" $((GNOW - 1)) human
  ok "$k: at the bound (human) -> no DELTA"                 "$(s4n "$k" "$key")" 0
  s4 "$k" "$key" $((GNOW - 1)); bash "$REPO/plugin/scripts/step4-hold.sh" clear "$k" "$key" --instance "$G"
  ok "$k: a cleared hold -> no DELTA"                       "$(s4n "$k" "$key")" 0
done
s4 quota 'example-org/example-repo#3' $((GNOW - 1))
GHDIR="$GG" prj 3 MERGED abc1234 NONE "" "" '{"nodes":[]}'
ok "a mark for a merged PR -> no DELTA"                    "$(s4n quota 'example-org/example-repo#3')" 0
gpr; rm -f "$S4D"/*
s4 quota 'example-org/other-repo#9' $((GNOW - 1)); s4 evidence "projects/g/tasks/gone.md@0a1b2c3d-4e5f6a7b" $((GNOW - 1))
ok "marks on no in-flight task: no DELTA"                  "$(GW check 2>&1 | grep -c '^DELTA: step4-hold.sh')" 0
ok "…and check deletes them"                               "$(ls "$S4D" | wc -l | tr -d ' ')" 0
s4 unread 'example-org/example-repo#3' $((GNOW - 1))
ok "a bad TICK_DELTA_NOW with a mark -> exit 2"            "$(TICK_DELTA_NOW=x PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" "$SRC" check --instance "$G" >/dev/null 2>&1; echo $?)" 2
rm -f "$S4D"/*

SG=44444444-aaaa-bbbb-cccc-000000000004
gs4() { printf '%s %s\n' "$SG" "$1" > "$GC/states"; gtask t "$2" "kind: build\nsession: $SG\n" "$GU" "${3:-}"; gc "$1-$2"; gtick; gs 4; }
ok "…an in-review task's working session, unchanged, does not" "$(gs4 working in-review)" 0
ok "…its blocked session does, even once recorded"          "$(gs4 blocked in-review)" 1
ok "…and so on a blocked task"                              "$(gs4 blocked blocked)" 1
ok "…a blocked task's stopped session, unchanged, does not"  "$(gs4 stopped blocked)" 0
ok "…unless its newest note is a stalled stop"              "$(gs4 stopped blocked "\n# Notes\n\n* 2026-12-05T10:00:00Z stalled stop $SG · pr head still abc1234\n")" 1
ok "…or a woke naming its session"                          "$(gs4 stopped in-review "\n# Notes\n\n* 2026-12-05T10:00:00Z stalled stop $SG · x\n* 2026-12-05T11:00:00Z woke $SG\n")" 1
ok "…or a prompt stall stop, never woken (QA round 1, 3)"   "$(gs4 stopped in-review "\n# Notes\n\n* 2026-12-05T10:00:00Z prompt stall stop $SG · Bash waited 20m on a permission prompt · record x\n")" 1
BN="\n# Notes\n\n* 2026-12-05T10:00:00Z blocked stop $SG · unrecorded\n"
ok "…or a blocked stop, on a ready task (task-001, D5)"    "$(gs4 stopped ready "$BN")" 1
ok "…which check reports as due"                            "$(GW check 2>&1 | grep -c '^DELTA: blocked stop owed projects/g/tasks/t.md ')" 1
ok "…a ready task's stopped session, no such note, does not" "$(gs4 stopped ready)" 0
ok "…nor once a fresh round for it is noted"                "$(gs4 stopped ready "$BN* 2026-12-05T11:00:00Z fresh round for $SG · x\n")" 0
ok "…nor once it is woken"                                  "$(gs4 stopped ready "$BN* 2026-12-05T11:00:00Z woke $SG\n")" 0
ok "…nor once step 3 re-dispatched it under a new session"  "$(gs4 stopped ready "\n# Notes\n\n* 2026-12-05T10:00:00Z blocked stop 55555555-aaaa-bbbb-cccc-000000000005 · unrecorded\n")" 0
printf -- '---\ntype: Project\nkind: build\nstatus: paused\n---\n' > "$G/projects/g/project.md"
ok "…nor in a paused project"                               "$(gs4 stopped ready "$BN")" 0
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$G/projects/g/project.md"; gc unpause
ok "an in-progress task's working session does not"         "$(gs4 working in-progress)" 0
ok "…its blocked session does"                              "$(gs4 blocked in-progress)" 1
ok "…and so does its done one"                              "$(gs4 done in-progress)" 1
UQ="Q1: do: session unknown $SG: agent-sessions.sh resumable answered unknown on two ticks in a row for t.md."
uq() { gtask t in-progress "kind: build\nsession: $SG\nopen_questions: [\"$UQ$1\"]\n" "$GU"; gc "uq$1"; gtick; }
uq ""
ok "…not while its session-unknown entry is open (task-057)" "$(gs 4):$(GW check 2>&1 | grep -c 'no live session')" 0:0
uq " --- done"
ok "…and owed again once it is answered"                    "$(gs 4):$(GW check 2>&1 | grep -c 'no live session')" 1:1

echo "== an answered hand-off owes step 4 its round, folded or not, until a tagged note delivers it =="
SH4=55555555-aaaa-bbbb-cccc-000000000005; SR=66666666-aaaa-bbbb-cccc-000000000006; HID=0a1b2c3d-4e5f6a7b
HQ="Q2: do: rotate the staging key, hand-off $HID"; HA="2026-12-05T10:30:00Z by example-user-007 · $HQ --- rotated"
RO="DELTA: resume owed projects/g/tasks/t.md — an answered hand-off; step 4 owes its round."
hof() { # <status> <answered entry> <open entry> [notes after the hand-off] [role, `-` none] [session]
  local role="${5:-software-engineer}" dl=""
  [ "$role" = - ] || dl="* DISPATCH 2026-12-05T09:00:00Z · $role · round 1\n"
  gtask t "$1" "kind: build\nsession: ${6:-$SH4}\nassignee: software-engineer\nopen_questions: [${3:+\"$3\"}]\nanswered_questions: [${2:+\"$2\"}]\n" "$GU" \
    "\n# Notes\n\n$dl* 2026-12-05T10:00:00Z needs handed off $SH4 · hand-off $HID · Q2\n${4:-}"
  gc "hof-$1-$RANDOM"; gtick
}
hck() { local o; o="$(GW check 2>&1)"; printf '%s\n' "${o%%$'\n'*}"; }
hidl() { hck | cut -c1-5; }
printf '%s stopped\n' "$SH4" > "$GC/states"; gpr; GNOW="$E0"
hof in-review "$HA" ""
ok "a folded answer: the digest names step 4 and why"       "$(gdig | grep -c '^resume owed projects/g/tasks/t.md$'):$(gs 4)" 1:1
ok "…and check reads no IDLE"                               "$(hck)" "$RO"
hof in-review "$HA" "" "* 2026-12-05T11:00:00Z resumed $SR for hand-off $HID\n"
ok "a tagged resumed note: no step 4"                       "$(gdig | grep -c '^resume owed'):$(gs 4)" 0:0
ok "…and check reads IDLE again"                            "$(hidl)" "IDLE:"
FQ="Q3: dispatch refused: workspace trust (Workspace not trusted). The host denied this tick permission to spawn an agent."
hof in-review "$HA" "$FQ" "- 2026-12-05T11:00:00Z fresh round refused $SH4 · Q3\n"
ok "a fresh round's refusal entry still open: no step 4"     "$(gdig | grep -c '^resume owed'):$(hidl)" "0:IDLE:"
hof in-review "$HA" "$FQ --- done" "- 2026-12-05T11:00:00Z fresh round refused $SH4 · Q3\n"
ok "…and answered, the round is owed again"                 "$(hck)" "$RO"
hof in-review "" "$HQ"
ok "the entry unanswered: no step 4"                        "$(gdig | grep -c '^resume owed'):$(gs 4)" 0:0
ok "…and check reads IDLE"                                  "$(hidl)" "IDLE:"
hof in-review "" "$HQ --- rotated"
ok "the answer still unfolded owes it too"                  "$(hck)" "$RO"
hof in-review "2026-12-05T10:30:00Z · $HQ --- rotated" "" "" qa-reviewer
ok "a QA hand-off answered otherwise owes its round"        "$(hck)" "$RO"
GNOCL="$TMP/gnocl"; mkdir -p "$GNOCL"; ln -sf "$BIN/gh" "$GNOCL/gh"; NP=""
IFS=: read -ra pd <<<"$PATH"; for d in "${pd[@]}"; do [ -x "$d/claude" ] || NP="$NP${NP:+:}$d"; done
rm -rf "$G/$AB_TICK_START"
gnd="$(PATH="$GNOCL:$NP" GHDIR="$GG" TICK_DELTA_NOW="$GNOW" "$SRC" digest --instance "$G" 2>/dev/null)"
ok "with no claude on PATH the digest still owes it on disk" \
   "$(PATH="$GNOCL:$NP" command -v claude >/dev/null || echo absent):$(grep -c '^resume owed projects/g/tasks/t.md$' <<<"$gnd"):$(grep '^steps:' <<<"$gnd" | grep -c step-4)" absent:1:1
for a in done 'closed: transport error, no owner job'; do
  gtask t in-review "kind: build\nsession: $SH4\nassignee: software-engineer\nopen_questions: []\nanswered_questions: [\"2026-12-05T10:30:00Z · $HQ --- $a\", \"Q5: which region? --- eu\"]\n" "$GU" \
    "\n# Notes\n\n* DISPATCH 2026-12-05T09:00:00Z · qa-reviewer · round 1\n* 2026-12-05T10:00:00Z needs handed off $SH4 · hand-off $HID · Q2 · closed Q5 · session stopped by the tick · heads none\n"
  gc "hof-mixed-$RANDOM"; gtick
  ok "a QA hand-off answered $a, its filing closed Q5: owes its round" "$(hck)" "$RO"
done
for c in "a chore hand-off|in-review|2026-12-05T10:30:00Z · Q2: do: chore hand-off $HID --- done|||" \
         "a QA hand-off answered done|in-review|2026-12-05T10:30:00Z · $HQ --- done|||qa-reviewer" \
         "a QA hand-off answered accept|in-review|2026-12-05T10:30:00Z · $HQ --- accept|||qa-reviewer" \
         "a resume launched note|in-review|$HA||* 2026-12-05T11:00:00Z resume launched; id unread\n|" \
         "a session id unresolved note|in-review|$HA||* 2026-12-05T11:00:00Z spawned; session id unresolved\n|" \
         "a done task|done|$HA|||" "a cancelled task|cancelled|$HA|||" "no DISPATCH role|in-review|$HA|||-"; do
  IFS='|' read -r what st aq oq ex role <<<"$c"
  hof "$st" "$aq" "$oq" "$ex" "$role"
  ok "not owed, check reads IDLE: $what"                    "$(hidl)" "IDLE:"
done
hof in-review "$HA" "" "" "" "$SR"
ok "not owed, check reads IDLE: a replaced session"         "$(hidl)" "IDLE:"

echo "== a stuck transport-only hand-off on a done task: check names step 4, --evidence closes it, the do row goes =="
TX=0a1b2c3d-7e7e7e7e; TQ="Q1: do: finish the agent's hand-off $TX — its jobs are in AWAITING.md; answer done, or with what its next round should know"
ENF="API unavailable — retry · API Error: Can't reach the API server — check your internet or DNS (ENOTFOUND)"
AWG="$G/$AB_DIR/AWAITING.md"; mkdir -p "$G/$AB_HANDOFFS"
txo() { # <stored job> — a done task, its PR merged, one open hand-off filed on it
  gtask t done "kind: build\nsession: $SH4\nassignee: software-engineer\nopen_questions: [ \"$TQ\" ]\n" "$GU" \
    "\n# Notes\n\n* DISPATCH 2026-12-05T09:00:00Z · software-engineer · round 1\n* 2026-12-05T10:00:00Z needs handed off $SH4 · hand-off $TX · Q1 · session stopped by the tick · heads merged\n"
  printf '%s\nfiled job %s\n' "$1" "$1" > "$G/$AB_HANDOFFS/$TX.txt"
  gc "txo-$RANDOM"; gtick
}
gaw() { printf '# Awaiting you\n' > "$AWG"; PATH="$BIN:$PATH" GHDIR="$GG" bash "$REPO/plugin/scripts/build-awaiting.sh" --instance "$G" >/dev/null 2>&1; grep -c "👉 \*\*do\*\*.*$TX\|👉 \*\*do\*\*.*\[t\]" "$AWG"; }
tev() { ( cd "$G" && PATH="$BIN:$PATH" GHDIR="$GG" bash "$REPO/plugin/scripts/session-handoff.sh" --evidence "$GT/t.md" 2>/dev/null ); }
GHDIR="$GG" prj 3 MERGED abc1234 NONE "" "" '{"nodes":[]}'; GNOW="$E0"
txo "$ENF"
ok "the do row is in AWAITING.md before the close"           "$(gaw)" 1
ok "check names the close and step 4 on an idle bundle" \
   "$(hck):$(gs 4)" "DELTA: transport close owed projects/g/tasks/t.md — a hand-off that holds only a transport error; step 4's --evidence closes it.:1"
ok "…--evidence closes it"                                   "$(tev)" "closed $TX Q1"
ok "…the entry is in answered_questions, dated"              "$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$GT/t.md" answered_questions | grep -cE "^[0-9T:-]+Z · Q1: do: .*$TX .* --- closed: transport error, no owner job\$")" 1
ok "…and the next build-awaiting.sh drops the do row"         "$(gaw)" 0
gc txo-closed; gtick
ok "…and check reads IDLE again"                             "$(hidl)" "IDLE:"
txo "Run the marketing backfill from 2025-10-20"
ok "a genuine post-merge job on a done task: check owes no close" "$(gdig | grep -c '^transport close owed')" 0
ok "…--evidence leaves it open"                              "$(tev)" "open $TX no-url"
ok "…and its do row stays until the owner answers"           "$(gaw)" 1
txo "$ENF"; rm -f "$G/$AB_HANDOFFS/$TX.txt"
ok "no stored text on this clone: check owes no close"       "$(gdig | grep -c '^transport close owed')" 0
aqo() { # <answered_questions entry, or nothing> — an open hand-off whose only job is "answer Q5"
  gtask t in-review "kind: build\nsession: $SH4\nassignee: software-engineer\nopen_questions: [ \"$TQ\" ]\nanswered_questions: [ ${1:+\"$1\"} ]\n" "$GU" \
    "\n# Notes\n\n* DISPATCH 2026-12-05T09:00:00Z · software-engineer · round 1\n* 2026-12-05T10:00:00Z needs handed off $SH4 · hand-off $TX · Q1 · session stopped by the tick · heads merged\n"
  printf 'answer Q5\nfiled job answer Q5\n' > "$G/$AB_HANDOFFS/$TX.txt"; gc "aqo-$RANDOM"; gtick
}
aqo ""
ok "a hand-off asking for an unanswered Q5: check owes no close" "$(gdig | grep -c '^answered close owed')" 0
aqo "2026-12-05T11:00:00Z by jane · Q5: which region? --- eu"
ok "Q5 answered: check names the close and step 4" \
   "$(hck):$(gs 4)" "DELTA: answered close owed projects/g/tasks/t.md — a hand-off that only asks for an answered question; step 4's --evidence closes it.:1"
ok "…--evidence closes it, and then its round is owed"      "$(tev):$(gdig | grep -c '^answered close owed'):$(gdig | grep -c '^resume owed')" "closed $TX Q1:0:1"
gtask t in-review "kind: build\n" "$GU"; rm -f "$G/$AB_HANDOFFS/$TX.txt" "$AWG"; gpr; gc txo-reset

echo "== the tick's own comment: keyed by the id its POST returned, never by login =="
gtask t in-review "kind: build\n" "$GU"; gc own-reset; : > "$GC/states"; GNOW="$E0"
OWND="$G/$AB_OWN_COMMENTS"; GURL="$GU#issuecomment-"
gcm() { # <id:databaseId:login:HH:MM>... -> PR 3's comments
  local n out="" i d l t
  for n in "$@"; do IFS=: read -r i d l t <<<"$n"
    out="$out${out:+,}{\"id\":\"$i\",\"databaseId\":$d,\"author\":{\"login\":\"$l\",\"__typename\":\"User\"},\"body\":\"x\",\"createdAt\":\"2026-12-05T$t:00Z\"}"
  done
  GHDIR="$GG" prj 3 OPEN abc1234 NONE "${REVS:-}" "" "{\"nodes\":[$out]}"
}
gck() { local o; o="$(GW check 2>&1)"; printf 'rc:%s %s' "$?" "$(head -1 <<<"$o" | cut -c1-12)"; }
H0=C1:801:alice:09:50; OW=C2:901:example-user-007:09:55
gcm "$H0"; gtick
ok "baseline: an unchanged PR is IDLE"                       "$(gck)" "rc:0 IDLE: finger"
gdig >/dev/null; gcm "$H0" "$OW"
ok "own records the id from the URL the POST printed"        "$(GW own projects/g/tasks/t.md "${GURL}901")" "$AB_OWN_COMMENTS/901"
GW record >/dev/null 2>&1
ok "the agreement comment the tick posted stays IDLE"        "$(gck)" "rc:0 IDLE: finger"
ok "…and moves no step-4 line in the digest"                 "$(gs 4)" 0
printf 'abc1234\t2\thold\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "an own write that owes step 4 a follow-up still names it" "$(gs 4)" 1
rm -f "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
mv "$OWND" "$TMP/own-away"
ok "a missing own set filters nothing: DELTA"                "$(gck)" "rc:1 DELTA: the f"
mv "$TMP/own-away" "$OWND"; chmod 000 "$OWND/901"
ok "an unreadable own set filters nothing: DELTA"            "$(gck)" "rc:1 DELTA: the f"
chmod 644 "$OWND/901"
ok "…and readable again it is IDLE"                          "$(gck)" "rc:0 IDLE: finger"
sed -i.bak '2s|pull/3|pull/4|' "$OWND/901"
ok "an id recorded on another PR filters nothing: DELTA"     "$(gck)" "rc:1 DELTA: the f"
sed -i.bak '2s|pull/4|pull/3|' "$OWND/901"; rm -f "$OWND"/*.bak
gcm "$H0" "$OW" C3:902:example-user-007:10:00
ok "the owner's login on a comment the loop did not post: DELTA" "$(gck)" "rc:1 DELTA: the f"
gcm "$H0" "$OW" C3:803:bob-human:10:00
ok "a human comment after record: DELTA"                     "$(gck)" "rc:1 DELTA: the f"
REVS='{"totalCount":1,"nodes":[{"id":"R1","state":"COMMENTED","submittedAt":"2026-12-05T10:00:00Z","author":{"login":"dave-bot"}}]}' gcm "$H0" "$OW"
ok "a reviewer review: DELTA"                                "$(gck)" "rc:1 DELTA: the f"
gcm "$H0"; gtick; rm -f "$OWND"/9*
gdig >/dev/null; gcm "$H0" C4:804:bob-human:09:52 C5:905:example-user-007:09:55
GW own projects/g/tasks/t.md "${GURL}905" >/dev/null; GW record >/dev/null 2>&1
ok "a human comment before the own one in the same tick: DELTA" "$(gck)" "rc:1 DELTA: the f"
gcm "$H0"; gtick; rm -f "$OWND"/9*
gdig >/dev/null; gcm "$H0" C6:906:example-user-007:09:55
GW own projects/g/tasks/t.md "${GURL}906" >/dev/null; gcm "$H0" C6:906:example-user-007:09:55 C7:807:bob-human:09:58
GW record >/dev/null 2>&1
ok "a human comment after the own one and before record: DELTA" "$(gck)" "rc:1 DELTA: the f"
rm -f "$OWND"/9*; all=(); for i in $(seq 1 20); do GW own projects/g/tasks/t.md "${GURL}$((950 + i))" >/dev/null; all+=("A$i:$((950 + i)):example-user-007:09:$((10 + i))"); done
gcm "${all[@]}"; gtick
ok "all 20 own in the window keys the oldest id"             "$(grep -c " comments=A1:example-user-007 " "$G/$AB_STATE_DIR")" 1
ok "own refuses a bare id with no PR URL"                    "$(GW own projects/g/tasks/t.md 1 >/dev/null 2>&1; echo $?)" 3
ok "own refuses an id that is not a number"                  "$(GW own projects/g/tasks/t.md "${GURL}x1" >/dev/null 2>&1; echo $?)" 3
ok "own refuses a task the bundle does not hold"             "$(GW own projects/g/tasks/nope.md "${GURL}1" >/dev/null 2>&1; echo $?)" 2
ok "the own set is not tracked"                              "$(GIT -C "$G" status --porcelain -- "$AB_OWN_COMMENTS" | wc -l | tr -d ' ')" 0
ok "record keeps an entry while its task is in-review"       "$(ls "$OWND" | grep -c '^9')" 20
gtask t in-progress "kind: build\n" "$GU"; gc own-left; gtick
ok "…and drops it once the task leaves in-review"            "$(ls "$OWND" | grep -c '^9')" 0
gtask t in-review "kind: build\n" "$GU"; gc own-back

echo "== a closed project's leftover folder: skipped and named when stray, exit 2 otherwise =="
Y="$TMP/stray"; mkdir -p "$Y/projects/live/tasks" "$TMP/gitbin"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$Y/projects/live/project.md"
task "$Y/projects/live/tasks/t1.md" blocked
printf '/%s\nindex.md\n.DS_Store\nlocal/\nignored.md\n/projects/dang/\n' "$AB_STATE_DIR" > "$Y/.gitignore"
GIT -C "$Y" init -q
GIT -C "$Y" add -A && GIT -C "$Y" commit -qm init
printf '#!/usr/bin/env bash\n[ -n "${GITFAIL:-}" ] && case "$*" in *"$GITFAIL"*) exit 128 ;; esac\nexec %q "$@"\n' "$(command -v git)" > "$TMP/gitbin/git"
chmod +x "$TMP/gitbin/git"
# shellcheck source=../plugin/scripts/lib/stray-folder.sh
. "$REPO/plugin/scripts/lib/stray-folder.sh"
sf() { stray_folder "$Y" "$1"; echo $?; }
yrun() { INST="$Y" run check; }
yrec() { INST="$Y" WITH record >/dev/null 2>&1; }
ydig() { rm -rf "$Y/$AB_TICK_START"; INST="$Y" WITH digest 2>"$TMP/yerr"; }
refused() { # <slug> -> <digest exit>:<names the folder>:<check>:<stray_folder exit>
  ydig >/dev/null; printf '%s:%s:' "$?" "$(grep -c "^CANNOT ANSWER: could not complete the fingerprint: unreadable projects/$1/project.md" "$TMP/yerr" | tr -d ' ')"
  printf '%s:%s' "$(yrun | cut -c1-4)" "$(sf "$1")"
}
STEPS0="$(ydig | grep '^steps:')"
yrec; ok "the fixture: one live project is IDLE" "$(yrun)" "rc:0 IDLE: finger"
mkdir -p "$Y/projects/gone"; echo derived > "$Y/projects/gone/index.md"
D="$(ydig)"; rc=$?
ok "a folder holding only an ignored index.md: the digest exits 0" "$rc" 0
ok "…with one stray folder line" "$(grep -c '^stray folder projects/gone/$' <<<"$D" | tr -d ' ')/$(grep -c '^stray folder ' <<<"$D" | tr -d ' ')" 1/1
ok "…the live project is still walked" "$(grep -c '^task projects/live/tasks/t1.md status=blocked ' <<<"$D" | tr -d ' ')" 1
ok "…never through skip(): no unparseable line, the steps line unmoved" "$(grep -c '^unparseable ' <<<"$D" | tr -d ' '):$(grep '^steps:' <<<"$D")" "0:$STEPS0"
ok "check is one DELTA when it appears"         "$(yrun)" "rc:1 DELTA: the f"
ok "…naming the line"                           "$(INST="$Y" WITH check 2>&1 | grep -c '^  now:  stray folder projects/gone/$' | tr -d ' ')" 1
yrec
ok "the probe fingerprint records the line"     "$(grep -c '^stray folder projects/gone/$' "$Y/$AB_STATE_DIR" | tr -d ' ')" 1
ok "…and the next check is IDLE"                "$(yrun)" "rc:0 IDLE: finger"
ok "…and stays IDLE"                            "$(yrun)" "rc:0 IDLE: finger"
ok "stray_folder: 0 stray, 1 a live project, 1 no such folder" "$(sf gone)$(sf live)$(sf nope)" 011
mkdir -p "$Y/projects/shots/deliverables/local" "$Y/projects/empty"
: > "$Y/projects/shots/deliverables/local/a.png"; : > "$Y/projects/shots/.DS_Store"
ok "ignored screenshots with a .DS_Store, and an empty folder, are stray too" \
   "$(ydig | grep -cE '^stray folder projects/(shots|empty)/$' | tr -d ' ')$(sf shots)$(sf empty)" 200
rm -rf "$Y/projects/shots" "$Y/projects/empty"

mkdir -p "$Y/projects/held/tasks"; : > "$Y/projects/held/tasks/ignored.md"
ok "no project.md but a tasks/*.md, even an ignored one, keeps exit 2" "$(refused held)" "2:1:rc:2:1"
rm -f "$Y/projects/held/tasks/ignored.md"; ln -s nowhere "$Y/projects/held/tasks/ignored.md"
ok "…a dangling tasks/*.md symlink too"         "$(refused held)" "2:1:rc:2:1"
rm -rf "$Y/projects/held/tasks"; : > "$Y/projects/held/design.md"
ok "no project.md but an untracked non-ignored file keeps exit 2" "$(refused held)" "2:1:rc:2:1"
GIT -C "$Y" add -A && GIT -C "$Y" commit -qm "held: tracked, no project.md"
ok "no project.md but a tracked file keeps exit 2" "$(refused held)" "2:1:rc:2:1"
GIT -C "$Y" rm -rq projects/held && GIT -C "$Y" commit -qm "held: gone"
mkdir -p "$Y/projects/dang"; ln -s nowhere "$Y/projects/dang/project.md"
ok "a dangling project.md symlink in an ignored folder keeps exit 2" "$(refused dang)" "2:1:rc:2:1"
rm -f "$Y/projects/dang/project.md"; printf -- '---\ntype: Project\nstatus: active\n---\n' > "$Y/projects/dang/project.md"
chmod 000 "$Y/projects/dang/project.md"
ok "an unreadable project.md in an ignored folder keeps exit 2" "$(refused dang)" "2:1:rc:2:1"
chmod 644 "$Y/projects/dang/project.md"; rm -f "$Y/projects/dang/project.md"; : > "$Y/projects/dang/note.txt"
ok "control: the same ignored folder with no project.md is stray" "$(ydig | grep -c '^stray folder projects/dang/$' | tr -d ' ')$(sf dang)" 10
rm -rf "$Y/projects/dang"; yrec
ok "healed: the recorded stray folder alone is IDLE again" "$(yrun)" "rc:0 IDLE: finger"

for q in 'ls-files -- :(literal)projects/gone' 'ls-files --others --exclude-standard -- :(literal)projects/gone'; do
  out="$(PATH="$TMP/gitbin:$PATH" GITFAIL="$q" INST="$Y" WITH check 2>&1)"; rc=$?
  ok "git ${q%% -- *} failing is exit 2, never IDLE on the recorded line" \
     "$rc:$(grep -c '^CANNOT ANSWER: could not complete the fingerprint: projects/gone/ cannot be read (the folder, or git ls-files)' <<<"$out" | tr -d ' ')" 2:1
  ok "…and stray_folder answers 2, not 1"       "$(PATH="$TMP/gitbin:$PATH" GITFAIL="$q" sf gone)" 2
done
mkdir -p "$Y/projects/shut/sub"; : > "$Y/projects/shut/sub/draft.md"; chmod 000 "$Y/projects/shut/sub"
ok "an unreadable subfolder is 2 and exit 2: git only warns, and that is no empty answer" "$(sf shut):$(yrun | cut -c1-4)" "2:rc:2"
chmod 755 "$Y/projects/shut/sub"; chmod 000 "$Y/projects/shut"
ok "…and so is an unreadable folder"            "$(sf shut):$(yrun | cut -c1-4)" "2:rc:2"
chmod 755 "$Y/projects/shut"
ok "control: readable again, its untracked file makes it not stray" "$(sf shut)" 1
rm -rf "$Y/projects/shut"; mkdir -p "$Y/projects/"$'two\nhead forged'
ok "a newline in a stray folder's name prints one line, never a second fact" \
   "$(ydig | grep -c '^stray folder projects/two head forged/$' | tr -d ' '):$(ydig | grep -c '^head ' | tr -d ' ')" 1:1
rm -rf "$Y/projects/"$'two\nhead forged'
ok "healed again: IDLE"                          "$(yrun)" "rc:0 IDLE: finger"
mkdir -p "$TMP/plain-stray/projects/x"
ok "stray_folder outside a git repo is 2"       "$(stray_folder "$TMP/plain-stray" x; echo $?)" 2

echo "== plumbing =="
ok "not a git repo is exit 2"    "$(mkdir -p "$TMP/plain"; "$SH" check --instance "$TMP/plain" >/dev/null 2>&1; echo $?)" 2
ok "a bad mode is usage (3)"     "$("$SH" frobnicate >/dev/null 2>&1; echo $?)" 3
ok "the shipped file is executable in the index" \
   "$(cd "$REPO" && git ls-files -s plugin/scripts/tick-delta.sh | awk '{print $1}')" 100755

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
