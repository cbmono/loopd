#!/usr/bin/env bash
#
# tick-deadline.test.sh — a `Deadline:` line in a `### Q<n>` block: fold-answers.sh --block
# returns it, tick-reap.sh prints `deadline <task-id> Q<n> <ISO>` for an unanswered question
# under an hour away or past, once per clone (AB_TICK_COST/deadlines.sent), reads it from the
# task docs and never from AWAITING.md, and defaults nothing; the dispatch skill pushes it.
# Reasoning: ticket-to-pr-latency/task-005.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
SKILL="$REPO/plugin/skills/dispatch/SKILL.md"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickdeadline.XXXXXX")" || { echo "tick-deadline.test: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }
iso_in() { local e=$(( $(date +%s) + $1 )); date -u -r "$e" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$e" +%Y-%m-%dT%H:%M:%SZ; }

SOON="$(iso_in 1800)"; PAST="$(iso_in -600)"; LATER="$(iso_in 10800)"
B="$TMP/b"; T="$B/projects/demo/tasks"; mkdir -p "$T" "$B/.loopd"
printf '{}\n' > "$B/instance.config.json"
DOC="$T/task-001-demo.md"
cat > "$DOC" <<EOF
---
type: Task
title: "Demo"
status: draft
open_questions:
  - "Q1: Which region? [class: ask-human]"
  - "Q2: Which size? [class: ask-human]"
  - "Q3: Which name? --- blue"
  - "Q4: Which colour? [class: ask-human]"
  - "Q5: Which port? Deadline: $SOON [class: ask-human]"
  - "Q6: Which day? [class: ask-human]"
timestamp: 2026-12-02T00:00:00Z
---

# Context

## Question details

### Q1
Recommendation: eu-central-1
Deadline: $SOON
Options:
1. eu-central-1

### Q2
Recommendation: small
Deadline: $LATER

### Q3
Recommendation: blue
Deadline: $PAST

### Q4
Recommendation: red
Deadline: $PAST

### Q5
Recommendation: 8080

### Q6
Recommendation: monday
Deadline: tomorrow
EOF
printf '# Awaiting\n\n## 🔴 Awaiting you\n\n- task-009-other Q1 · Deadline: %s\n' "$PAST" > "$B/.loopd/AWAITING.md"
BEFORE="$(cksum < "$DOC")"
reap() { OUT="$(bash "$SC/tick-reap.sh" --instance "$B" "$@" 2>&1)"; RC=$?; DL="$(grep '^deadline ' <<<"$OUT")"; }

echo "== fold-answers.sh --block =="
ok "a block with a Deadline: line carries it"   "$(bash "$SC/fold-answers.sh" --block Q1 "$DOC" | python3 -c 'import json, sys; print(json.load(sys.stdin)["deadline"])')" "$SOON"
ok "…and one without has no deadline key"      "$(bash "$SC/fold-answers.sh" --block Q5 "$DOC" | python3 -c 'import json, sys; print("deadline" in json.load(sys.stdin))')" False
ok "…and Options still parse after it"          "$(bash "$SC/fold-answers.sh" --block Q1 "$DOC" | python3 -c 'import json, sys; print(json.load(sys.stdin)["options"][0][1])')" eu-central-1

echo "== tick-reap.sh deadline lines =="
reap
ok "nothing held: exit 0"                       "$RC" 0
ok "an hour-away or past unanswered question prints, in doc order" "$(tr '\n' '|' <<<"$DL")" "deadline task-001-demo Q1 $SOON|deadline task-001-demo Q4 $PAST|"
ok "…not one three hours out (Q2)"              "$(has "$DL" ' Q2 ')" no
ok "…not an answered one (Q3)"                  "$(has "$DL" ' Q3 ')" no
ok "…not a deadline on the entry line (Q5)"     "$(has "$DL" ' Q5 ')" no
ok "…not an unparseable one (Q6)"               "$(has "$DL" ' Q6 ')" no
ok "…never from AWAITING.md"                    "$(has "$OUT" 'task-009-other')" no
ok "…and no question text"                      "$(has "$OUT" 'Which')" no
ok "the send-once marker lives under AB_TICK_COST" "$(wc -l < "$B/.loopd/.tick-cost/deadlines.sent" | tr -d ' ')" 2
ok "…in a directory that ignores itself"        "$(cat "$B/.loopd/.tick-cost/.gitignore")" "*"
reap
ok "a second run prints nothing"                "$RC:${DL:-none}" "0:none"
reap --quiet
ok "…nor a quiet one"                           "${DL:-none}" none

echo "== at the deadline nothing is defaulted =="
ok "the task doc is byte-identical"             "$(cksum < "$DOC")" "$BEFORE"
ok "…and Q4 is still open, unanswered"          "$(bash "$SC/fold-answers.sh" --list "$DOC" open_questions | grep -c '^Q4: Which colour? \[class: ask-human\]$' | tr -d ' ')" 1

echo "== a changed deadline is a new push =="
NEW="$(iso_in 600)"
sed -i.bak "/^### Q2$/,/^### Q3$/s/^Deadline: .*/Deadline: $NEW/" "$DOC" && rm -f "$DOC.bak"
reap
ok "Q2 moved under the hour prints once"        "$DL" "deadline task-001-demo Q2 $NEW"

echo "== the same basename in another project is its own question =="
mkdir -p "$B/projects/other/tasks"
sed "/^### Q1$/,/^### Q2$/s/^Deadline: .*/Deadline: $NEW/" "$DOC" > "$B/projects/other/tasks/task-001-demo.md"
sed -i.bak "/^### Q1$/,/^### Q2$/s/^Deadline: .*/Deadline: $NEW/" "$DOC" && rm -f "$DOC.bak"
reap
ok "both projects' Q1 print"                    "$(grep -c "^deadline task-001-demo Q1 $NEW\$" <<<"$DL" | tr -d ' ')" 2
ok "…keyed by project-relative path"            "$(grep -c "^projects/other/tasks/task-001-demo.md Q1 $NEW\$" "$B/.loopd/.tick-cost/deadlines.sent" | tr -d ' ')" 1

echo "== shipped text =="
SCHEMA_QD="$(awk '/^### Question details/ { p = 1; next } p && /^## type:/ { exit } p' "$REPO/plugin/seed/SCHEMA.md")"
ok "SCHEMA.md Question details names Deadline:" "$(has "$SCHEMA_QD" 'Deadline: <ISO 8601>')" yes
ok "…in the block, never on the entry line"     "$(has "$SCHEMA_QD" 'never on the entry line')" yes
ok "…and nothing is defaulted at it"            "$(has "$SCHEMA_QD" 'question stays open')" yes
S2="$(cat "$REPO/plugin/tick-steps/step-2-refine-drafts.md")"
ok "step 2 writes Deadline: only from the owner" "$(has "$S2" 'only from a deadline the owner gave')" yes
FM="$(awk '/^---$/ { d++; next } d == 1 && /^allowed-tools:/' "$SKILL")"
ok "dispatch grants PushNotification"           "$(has "$FM" ', PushNotification')" yes
ok "…sends one push per deadline line"          "$(has "$(cat "$SKILL")" 'one `PushNotification` per `deadline` line')" yes
ok "…with fixed text, never the question"       "$(has "$(cat "$SKILL")" 'never the question text')" yes
ok "…else the line is a --extra do item"        "$(has "$(cat "$SKILL")" 'make the line a `do` item of `needs-you-block.sh --extra <file>` instead')" yes

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
