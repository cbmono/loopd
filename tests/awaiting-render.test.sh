#!/usr/bin/env bash
# build-awaiting.sh — the queue's STRUCTURE is the script's, the trailing sentence is the
# model's (ai-bridge-v3/task-024).
#
# THE BYTE-IDENTITY CASE IS THE POINT. session-banner.sh greps `## 🔴 Awaiting you` and a
# `* ` marker literally, so a reshape empties the startup nudge instead of failing — the
# rendered page for a fixture bundle is therefore compared byte for byte against the layout
# the project-manager used to write by hand, `Last refreshed:` excepted (it moves by
# design). What is NOT byte-asserted is the trailer text: that is per-tick prose.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/build-awaiting.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$(dirname "$0")/../plugin/scripts/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/awaiting-render.XXXXXX")" || {
  echo "awaiting-render.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

ok "the renderer exists" "$([ -f "$SH" ] && echo yes || echo no)" yes

inst() { # <dir> — a minimal instance signature
  mkdir -p "$1/projects/demo/tasks" "$1/$AB_DIR"
  printf '{ "org": "demo" }\n' > "$1/instance.config.json"
  printf '# SCHEMA\n' > "$1/$AB_SCHEMA"
  printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$1/projects/demo/project.md"
}
task() { # <dir> <id> <title> <status> <criteria> <questions>
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria: [ %s ]\nopen_questions: [ %s ]\n---\n' \
    "$3" "$4" "$5" "$6" > "$1/projects/demo/tasks/$2.md"
}

echo "== the off switch is ABSENCE, and it is the script's rule, not the caller's =="
A="$TMP/off"; inst "$A"; task "$A" task-001-a "Clean draft" draft '"x"' ''
bash "$SH" --instance "$A" >/dev/null 2>&1
ok "no AWAITING.md ⇒ it is not created" "$([ -e "$A/$AB_AWAITING" ] && echo yes || echo no)" no
ok "…and that is exit 0, not an error"  "$(bash "$SH" --instance "$A" >/dev/null 2>&1; echo $?)" 0

echo
echo "== BYTE-IDENTICAL to the page the project-manager wrote by hand =="
B="$TMP/bytes"; inst "$B"; : > "$B/$AB_AWAITING"
task "$B" task-001-a "Clean draft"   draft    '"x"' ''
task "$B" task-002-b "Has questions" draft    '"x"' '"Q1: which colour?", "Q2: install the foo CLI"'
task "$B" task-003-c "Stuck"         blocked  '"x"' ''
task "$B" task-004-d "Green"         in-review '"x"' ''
bash "$SH" --instance "$B" \
  --merge "$B/projects/demo/tasks/task-004-d.md=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)" \
  --trailer "$B/projects/demo/tasks/task-003-c.md=waiting on a host account" >/dev/null 2>&1

# Rows are in severity order, not glob order (tests/awaiting-queue.test.sh pins the sort);
# each row's bytes are unchanged.
cat > "$TMP/want" <<'WANT'
# Awaiting you

Derived and gitignored — **do not hand-edit**. Rewritten from `projects/*/tasks/*.md`
by each dispatch tick that changed something. Set "awaiting": false in instance.config.json to turn the queue off.
Last refreshed: <ISO>.

## 🔴 Awaiting you (5)
* 🧰 **grant** #1 — [Has questions](/projects/demo/tasks/task-002-b.md) · Q2: install the foo CLI (no recommendation — not given)
* ⛔ **unblock** #2 — [Stuck](/projects/demo/tasks/task-003-c.md) · waiting on a host account
* ❓ **answer** #3 — [Has questions](/projects/demo/tasks/task-002-b.md) · Q1: which colour? (no recommendation — not given)
* ✅ **prom** #4 — [Clean draft](/projects/demo/tasks/task-001-a.md) · unverified · no design yet · refined & clean
* 🔀 **merge** #5 — [Green](/projects/demo/tasks/task-004-d.md) · [ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)
WANT
sed -E 's/^Last refreshed: .*$/Last refreshed: <ISO>./' "$B/$AB_AWAITING" > "$TMP/got"
ok "the rendered page is byte-identical" "$(cmp -s "$TMP/got" "$TMP/want" && echo yes || echo no)" yes
[ -s "$TMP/got" ] && head -20 <<<"$(diff -u "$TMP/want" "$TMP/got")"

echo
echo "== the consumer's two literals, asserted against the render itself =="
ok "the heading session-banner.sh greps"  "$(grep -c '^## 🔴 Awaiting you (' "$B/$AB_AWAITING" | tr -d ' ')" 1
ok "every row uses the '* ' marker"       "$(grep -c '^\* ' "$B/$AB_AWAITING" | tr -d ' ')" 5
ok "…and the heading's count matches"     "$(sed -n 's/^## 🔴 Awaiting you (\([0-9]*\)).*/\1/p' "$B/$AB_AWAITING")" 5
ok "the timestamp line is present"        "$(grep -cE '^Last refreshed: [0-9]{4}-[0-9]{2}-[0-9]{2}T' "$B/$AB_AWAITING" | tr -d ' ')" 1

echo
echo "== the GLYPH is the script's: grant vs answer is classified, never handed in =="
ok "an install request is a grant"  "$(grep -c '🧰 \*\*grant\*\*.*install the foo CLI' "$B/$AB_AWAITING" | tr -d ' ')" 1
ok "…and a plain question is not"   "$(grep -c '🧰 \*\*grant\*\*.*which colour' "$B/$AB_AWAITING" | tr -d ' ')" 0
ok "the plain question is an answer" "$(grep -c '❓ \*\*answer\*\*.*which colour' "$B/$AB_AWAITING" | tr -d ' ')" 1
# The classifier is the only place the choice is made — no flag lets a caller pick one.
ok "no caller-supplied glyph flag"  "$(grep -cE '^\s+--glyph\)' "$SH" | tr -d ' ')" 0

echo
echo "== an ANSWERED question is step 2's fold, never the human's queue =="
C="$TMP/answered"; inst "$C"; : > "$C/$AB_AWAITING"
task "$C" task-001-a "Answered" draft '"x"' '"Q1: which colour? --- blue"'
bash "$SH" --instance "$C" >/dev/null 2>&1
ok "an answered entry queues nothing"  "$(grep -c '❓ \*\*answer\*\*' "$C/$AB_AWAITING" | tr -d ' ')" 0
ok "…and the clean draft is a prom" "$(grep -c '✅ \*\*prom\*\*' "$C/$AB_AWAITING" | tr -d ' ')" 1

echo
echo "== an empty queue renders _None._ under the heading, never an empty page =="
D="$TMP/empty"; inst "$D"; : > "$D/$AB_AWAITING"
task "$D" task-001-a "Running" in-progress '"x"' ''
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "the heading still renders, at zero" "$(grep -c '^## 🔴 Awaiting you (0)$' "$D/$AB_AWAITING" | tr -d ' ')" 1
ok "…with _None._ under it"             "$(grep -c '^_None\._$' "$D/$AB_AWAITING" | tr -d ' ')" 1
ok "…and no row at all"                 "$(grep -c '^\* ' "$D/$AB_AWAITING" | tr -d ' ')" 0

echo
echo "== a done project is skipped, and a finished one is a close row =="
E="$TMP/close"; inst "$E"; : > "$E/$AB_AWAITING"
task "$E" task-001-a "Shipped" done '"x"' ''
bash "$SH" --instance "$E" >/dev/null 2>&1
ok "all-terminal proposes a close"  "$(grep -c '🏁 \*\*close\*\*' "$E/$AB_AWAITING" | tr -d ' ')" 1
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: done\n---\n' > "$E/projects/demo/project.md"
bash "$SH" --instance "$E" >/dev/null 2>&1
ok "…and a done project proposes none" "$(grep -c '🏁 \*\*close\*\*' "$E/$AB_AWAITING" | tr -d ' ')" 0

echo
echo "== the shared-instance narrowing is the SCRIPT's, not the model's =="
ok "it asks task-owner.sh itself"   "$(grep -c 'task-owner.sh' "$SH" | tr -d ' ' | awk '{print ($1>0)?"yes":"no"}')" yes
ok "…from the instance root"        "$(grep -c 'cd "$inst" && bash "$HERE/task-owner.sh"' "$SH" | tr -d ' ')" 1
F="$TMP/shared"; inst "$F"; : > "$F/$AB_AWAITING"
printf '{ "org": "demo", "defaultOwner": "someone-else" }\n' > "$F/instance.config.json"
printf '{ "ownerGithubUser": "me" }\n' > "$F/instance.config.local.json"
task "$F" task-001-a "Theirs" draft '"x"' ''
bash "$SH" --instance "$F" >/dev/null 2>&1
ok "the other human's task is not queued" "$(grep -c '✅ \*\*prom\*\*' "$F/$AB_AWAITING" | tr -d ' ')" 0

echo
echo "== a close row is narrowed by the project's owner, and fails closed =="
proj() { # <dir> <slug> <title> <owner-line>
  mkdir -p "$1/projects/$2/tasks"
  printf -- '---\ntype: Project\ntitle: "%s"\nstatus: active\n%s---\n' "$3" "$4" > "$1/projects/$2/project.md"
  printf -- '---\ntype: Task\ntitle: "t"\nstatus: done\n---\n' > "$1/projects/$2/tasks/task-001-a.md"
}
closes() { grep '🏁 \*\*close\*\*' "$1/$AB_AWAITING" | sed 's/.*— \[\([^]]*\)\].*/\1/' | sort | paste -sd, -; }
O="$TMP/close-owner"; inst "$O"; : > "$O/$AB_AWAITING"; rm -rf "$O/projects/demo"
proj "$O" mine-p "Mine" $'owner: me\n'
proj "$O" theirs-p "Theirs" $'owner: someone-else\n'
proj "$O" nobody-p "Nobody" ''
printf '{ "ownerGithubUser": "me" }\n' > "$O/instance.config.local.json"
bash "$SH" --instance "$O" >/dev/null 2>&1
ok "only this clone's and the unowned close rows" "$(closes "$O")" "Mine,Nobody"
rm "$O/instance.config.local.json"
bash "$SH" --instance "$O" >/dev/null 2>&1
ok "no ownerGithubUser ⇒ an owned project has none" "$(closes "$O")" "Nobody"
proj "$O" mine-p "Mine" $'owner: not a login!\n'
printf '{ "ownerGithubUser": "me" }\n' > "$O/instance.config.local.json"
bash "$SH" --instance "$O" >/dev/null 2>&1
ok "a malformed owner ⇒ no close row" "$(closes "$O")" "Nobody"

echo
echo "== a done task's do: deploy entry is one 👉 do row until it is answered =="
D="$TMP/deploy"; inst "$D"; : > "$D/$AB_AWAITING"
DQ='Q1: do: deploy demo/web — https://github.com/demo/web/pull/9 merged, not deployed; answer done once it is live'
task "$D" task-001-a "Shipped by hand" done '"x"' "\"$DQ\""
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "unanswered: one do row on the done task" "$(grep -c '^\* 👉 \*\*do\*\* #1 — \[Shipped by hand\](/projects/demo/tasks/task-001-a.md) · Q1: do: deploy demo/web' "$D/$AB_AWAITING" | tr -d ' ')" 1
ok "…and no second do row"                   "$(grep -c '^\* 👉' "$D/$AB_AWAITING" | tr -d ' ')" 1
ok "…and no close row while it is open"     "$(grep -c '^\* 🏁' "$D/$AB_AWAITING" | tr -d ' ')" 0
task "$D" task-001-a "Shipped by hand" done '"x"' "\"$DQ --- done\""
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "answered: the row is gone"               "$(grep -c '^\* 👉' "$D/$AB_AWAITING" | tr -d ' ')" 0
ok "…and the close row is back"              "$(grep -c '^\* 🏁' "$D/$AB_AWAITING" | tr -d ' ')" 1
printf -- '---\ntype: Task\ntitle: "Shipped by hand"\nstatus: done\nopen_questions: [ ]\nanswered_questions: [ "%s --- done" ]\n---\n' "$DQ" \
  > "$D/projects/demo/tasks/task-001-a.md"
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "…and stays gone once folded"             "$(grep -c '^\* 👉' "$D/$AB_AWAITING" | tr -d ' ')" 0

echo
echo "== an in-review task's do: qa rerun entry (qa-dispatch.sh owe) is one 👉 do row =="
Q="$TMP/qarerun"; inst "$Q"; : > "$Q/$AB_AWAITING"
QQ="Q1: do: qa rerun https://github.com/demo/web/pull/9 at $(printf 'a%.0s' $(seq 40)) — two loopd:qa-reviewer sessions ended with no verdict at this head, so review-next.sh holds the PR; find why, push a new head, then answer done"
task "$Q" task-001-a "Twice gone" in-review '"x"' "\"$QQ\""
bash "$SH" --instance "$Q" >/dev/null 2>&1
ok "one do row, and no answer row" \
   "$(grep -c '^\* 👉 \*\*do\*\* #1 — \[Twice gone\](/projects/demo/tasks/task-001-a.md) · Q1: do: qa rerun ' "$Q/$AB_AWAITING" | tr -d ' ')/$(grep -c '^\* ❓' "$Q/$AB_AWAITING" | tr -d ' ')" 1/0

echo
echo "== the flow-list parser is NOT re-implemented here =="
# One parser, one place it can cut an entry in half. A second regex over these lists is
# the defect measured on 2026-09-12, so its absence is the assertion.
ok "it delegates to fold-answers.sh" "$(grep -c 'fold-answers.sh" --list' "$SH" | tr -d ' ')" 1
G="$TMP/hard"; inst "$G"; : > "$G/$AB_AWAITING"
task "$G" task-001-a "Hard" draft '"a `[x](y)` link, a comma, and a ] bracket"' '"Q1: is a ] fine, really?"'
bash "$SH" --instance "$G" >/dev/null 2>&1
ok "an entry with brackets and commas survives whole" \
   "$(grep -c '❓ \*\*answer\*\*.*Q1: is a \] fine, really? (no recommendation — not given)$' "$G/$AB_AWAITING" | tr -d ' ')" 1

echo
echo "== every question's recommendation renders beside it, from its ### Q<n> block =="
R="$TMP/rec"; inst "$R"; : > "$R/$AB_AWAITING"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\ndecisions: [ "D1: no cache — alternatives: redis; why: low load; reversible: yes" ]\n---\n' \
  > "$R/projects/demo/project.md"
block() { printf '\n### %s\nRecommendation: %s\nOptions:\n1. %s\n' "$1" "$2" "$2"; }
qs='"Q1: which colour?", "Q2: install the foo CLI", "Q3: which font?", "Q4: advisor: is the cache bounded?", "advisor: is it sound?"'
task "$R" task-001-a "Recs" draft '"x"' "$qs"
{ printf '\n## Question details\n'; block Q1 'Blue, the `brand` colour'; block Q2 'yes, with brew'; } >> "$R/projects/demo/tasks/task-001-a.md"
DQ='Q1: do: deploy demo/web — merged, not deployed'
task "$R" task-002-b "Deploy" done '"x"' "\"$DQ\""
{ printf '\n## Question details\n'; block Q1 done; } >> "$R/projects/demo/tasks/task-002-b.md"
task "$R" task-003-c "Clean" draft '"x"' ''
{ printf '\n## Question details\n'; block Q1 'an answered one'; } >> "$R/projects/demo/tasks/task-003-c.md"
bash "$SH" --instance "$R" >/dev/null 2>&1
L1='* ❓ **answer** — [Recs](/projects/demo/tasks/task-001-a.md) · Q1: which colour? (recommended: Blue, the \`brand\` colour); Q3: which font? (no recommendation — not given); Q4: advisor: is the cache bounded?; advisor: is it sound?'
L2='* 🧰 **grant** — [Recs](/projects/demo/tasks/task-001-a.md) · Q2: install the foo CLI (recommended: yes, with brew)'
# The id token is pinned in its own section below; these compare the rest of the row.
row_is() { sed -E 's/^(\* [^ ]+ \*\*[a-z]+\*\*) #[0-9]+ — /\1 — /' "$R/$AB_AWAITING" | grep -cxF -- "$1" | tr -d ' '; }
ok "answer: the whole row, each question with its own, escaped" "$(row_is "$L1")" 1
ok "grant: the whole row"        "$(row_is "$L2")" 1
ok "do: the whole row"           "$(row_is "* 👉 **do** — [Deploy](/projects/demo/tasks/task-002-b.md) · $DQ (recommended: done)")" 1
ok "review: the decision is the recommendation" \
   "$(row_is '* 👀 **review** — [Demo](/projects/demo/project.md) · D1: no cache — alternatives: redis; why: low load; reversible: yes (recommended: ok)')" 1
ok "prom: one row, display-only, nothing added" \
   "$(row_is '* ✅ **prom** — [Clean](/projects/demo/tasks/task-003-c.md) · unverified · no design yet · refined & clean')" 1
bash "$SH" --instance "$R" --trailer "$R/projects/demo/tasks/task-001-a.md=pick a colour and a font" >/dev/null 2>&1
ok "a trailer replaces the questions, once, never their recommendations" \
   "$(row_is '* ❓ **answer** — [Recs](/projects/demo/tasks/task-001-a.md) · pick a colour and a font (Q1 recommended: Blue, the \`brand\` colour; Q3 no recommendation — not given)')" 1
ok "…and on a grant row"         "$(row_is '* 🧰 **grant** — [Recs](/projects/demo/tasks/task-001-a.md) · pick a colour and a font (Q2 recommended: yes, with brew)')" 1
ok "…and the trailer is never printed twice" "$(grep -c 'font.*pick a colour' "$R/$AB_AWAITING" | tr -d ' ')" 0
ok "one reader of the block: fold-answers.sh --block" "$(grep -c 'fold-answers.sh" --block' "$SH" | tr -d ' ')" 1

echo
echo "== under yolo, an unanswered D<n> is information: no review row unless yoloKeepGuards is non-empty =="
Y="$TMP/yolo"
yolo_bundle() { # <project autonomy> [yoloKeepGuards json]
  rm -rf "$Y"; inst "$Y"; : > "$Y/$AB_AWAITING"; : > "$Y/AUTONOMY.md"
  printf '{ "org": "demo"%s }\n' "${2:+, \"yoloKeepGuards\": $2}" > "$Y/instance.config.json"
  printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\nautonomy: %s\ndecisions:\n  - "D1: yolo default (task-001) [class: none]: x → y"\n  - "D2: no cache"\n---\n' \
    "$1" > "$Y/projects/demo/project.md"
  git -C "$Y" init -q; git -C "$Y" add instance.config.json
  git -C "$Y" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm c
  CLAUDE_CONFIG_DIR="$TMP/yolo-cfg" bash "$SH" --instance "$Y" >/dev/null 2>&1
}
reviews() { grep -c '👀 \*\*review\*\*' "$Y/$AB_AWAITING" | tr -d ' '; }
yolo_bundle yolo
ok "yolo, empty yoloKeepGuards: no review row, a yolo default or not" "$(reviews)" 0
sed -i.bak 's/x → y"$/x → y --- use z"/' "$Y/projects/demo/project.md"
ok "…an answer still owes the decision fold" \
   "$(CLAUDE_CONFIG_DIR="$TMP/yolo-cfg" bash "$REPO/plugin/scripts/tick-delta.sh" digest --instance "$Y" 2>/dev/null | grep -c '^decision answered projects/demo/' | tr -d ' ')" 1
yolo_bundle yolo '["gate"]'
ok "yoloKeepGuards non-empty: today's review rows" "$(reviews)" 2
yolo_bundle yolo '["gate"]'; sed -i.bak 's/^autonomy: yolo$/autonomy: yolo  # all-out/' "$Y/projects/demo/project.md"
bash "$SH" --instance "$Y" >/dev/null 2>&1
ok "…a trailing comment on autonomy: changes nothing" "$(reviews)" 2

echo
echo "== a project switched from yolo to gated: no review row for a yolo default the loop already acted on =="
yolo_bundle gated
YP="$Y/projects/demo/project.md"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\nautonomy: gated\ndecisions:\n  - "D1: yolo default (task-001) [class: none]: x → y"\n  - "D2: yolo default (task-001): p → q"\n  - "D3: yolo default (task-002) [class: gate]: r → s"\n  - "D4: no cache, not a yolo default (see D1)"\n---\n' > "$YP"
cp "$YP" "$TMP/switched.md"
sed -i.bak 's/^autonomy: gated$/autonomy: Yolo/' "$YP"; bash "$SH" --instance "$Y" >/dev/null 2>&1
ok "a mode that is not gated hides nothing" "$(reviews)" 4
sed -i.bak '/^autonomy:/d' "$YP"; bash "$SH" --instance "$Y" >/dev/null 2>&1
ok "no autonomy: is gated" "$(reviews)" 1
cp "$TMP/switched.md" "$YP"
bash "$SH" --instance "$Y" >/dev/null 2>&1
ok "three yolo defaults hidden, the later decision is the one row" \
   "$(reviews)/$(grep -c '👀 \*\*review\*\*.* · D4: no cache' "$Y/$AB_AWAITING" | tr -d ' ')" 1/1
ok "…the bar's need-you count agrees" "$(. "$REPO/plugin/scripts/bundle-paths.sh"; . "$REPO/plugin/scripts/counts.sh"; ab_need_you "$Y")" 1
ok "…the render left every entry in decisions:" "$(cmp -s "$YP" "$TMP/switched.md" && echo same)" same
sed -i.bak '/^  - "D4: /d' "$YP"; bash "$SH" --instance "$Y" >/dev/null 2>&1
ok "…with yolo defaults alone: no row at all" "$(reviews)" 0
git -C "$Y" config user.name t; git -C "$Y" config user.email t@example.com; git -C "$Y" config commit.gpgsign false
git -C "$Y" add projects; git -C "$Y" -c core.hooksPath=/dev/null commit -qm switched
bash "$REPO/plugin/scripts/answer.sh" --instance "$Y" "$YP" D2 ok >"$TMP/ans.out" 2>&1
ok "a hidden entry still takes an ok" "$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$YP" decisions | grep -c '^D2: .* --- ok$')" 1
bash "$REPO/plugin/scripts/fold-answers.sh" --keys decisions acknowledged_decisions "$YP" >/dev/null 2>&1
ok "…and the fold moves it alone to acknowledged_decisions:" \
   "$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$YP" acknowledged_decisions | grep -c 'D2: yolo default (task-001): p → q --- ok$')/$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$YP" decisions | cut -d: -f1 | tr '\n' ' ')" "1/D1 D3 "

long="$(printf 'word%.0s ' $(seq 1 60))"
task "$R" task-001-a "Recs" draft '"x"' '"Q1: which colour?"'
{ printf '\n## Question details\n'; block Q1 "$long"; } >> "$R/projects/demo/tasks/task-001-a.md"
bash "$SH" --instance "$R" >/dev/null 2>&1
ok "a long recommendation is capped at a word" "$(grep -cE 'which colour\? \(recommended: (word ){30,32}…\)$' "$R/$AB_AWAITING" | tr -d ' ')" 1

# A LIST IT CANNOT PARSE IS NOT AN EMPTY LIST. Swallowing the parser's exit renders the
# draft as a clean `prom` row with its unresolved questions still on the page, which is
# the one row a human acts on without reading further.
H="$TMP/unparsable"; inst "$H"; : > "$H/$AB_AWAITING"
task "$H" task-001-a "Broken" draft '"x"' '"Q1: unterminated'
cp "$H/$AB_AWAITING" "$TMP/unparsable.before"
ok "an unreadable open_questions list is exit 3" \
   "$(bash "$SH" --instance "$H" >/dev/null 2>&1; echo $?)" 3
ok "…and never a prom row"  "$(grep -c '\*\*prom\*\*' "$H/$AB_AWAITING" | tr -d ' ')" 0
ok "…leaving the page as it was" \
   "$(cmp -s "$H/$AB_AWAITING" "$TMP/unparsable.before" && echo yes || echo no)" yes

# =====================================================================================
# A MERGE ROW WITH A TRAILER KEEPS ITS PR LINK. The row used to be "trailer, else the
# link", so a tick that added "7/7 checks green" REPLACED the only thing the human needed
# to act — measured 2026-10-28 on a live bundle: a merge row naming a commit and no PR.
# The link is the row; the trailer is appended after it.
# =====================================================================================
echo "== a merge row carries its PR link AND its trailer =="
M="$TMP/mergetrail"; inst "$M"; : > "$M/$AB_AWAITING"
task "$M" task-004-d "Green" in-review '"x"' ''
bash "$SH" --instance "$M" \
  --merge "$M/projects/demo/tasks/task-004-d.md=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)" \
  --trailer "$M/projects/demo/tasks/task-004-d.md=7/7 checks green at a069721" >/dev/null 2>&1
mrow="$(grep '^\* 🔀' "$M/$AB_AWAITING")"
saw() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }
ok "the merge row still links the PR"   "$(saw "$mrow" '[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)')" yes
ok "…and carries the trailer after it"  "$(saw "$mrow" '/pull/7) · 7/7 checks green at a069721')" yes
ok "…as one row"                        "$(grep -c '^\* 🔀' "$M/$AB_AWAITING" | tr -d ' ')" 1
MH=0123456789abcdef0123456789abcdef01234567
bash "$SH" --instance "$M" \
  --merge "$M/projects/demo/tasks/task-004-d.md=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" \
  --trailer "$M/projects/demo/tasks/task-004-d.md=7/7 checks green" >/dev/null 2>&1
bash "$SH" --instance "$M" --carry --touched "$M/projects/demo/tasks/task-004-d.md" >/dev/null 2>&1
ok "--carry --touched keeps the link and its stored head, drops the trailer" \
   "$(grep '^\* 🔀' "$M/$AB_AWAITING" | sed 's/^.* — \[Green\]([^)]*) · //')" "[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH"

echo "== two slice PRs of one task: one merge row per PR, each note under its own PR (loopd-core/task-071) =="
M2="$TMP/slices"; inst "$M2"; : > "$M2/$AB_AWAITING"
task "$M2" task-004-d "Sliced" in-review '"x"' ''
ST="$M2/projects/demo/tasks/task-004-d.md"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" --note "$ST=1 ✗ criteria: criterion 2 needs a live run" \
  --merge "$ST=[ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8) · head $MH" --note "$ST=dependent PRs: none" >/dev/null 2>&1
ok "one 🔀 row per slice PR" "$(grep -c '^\* 🔀' "$M2/$AB_AWAITING" | tr -d ' ')" 2
under() { awk -v pr="$1" '/^\* /{ on = index($0, "/pull/" pr ")") > 0; next } on && /^  > /' "$M2/$AB_AWAITING"; }
ok "…slice 1's row carries its M ✗ criteria line" "$(under 7)" "  > 1 ✗ criteria: criterion 2 needs a live run"
ok "…and slice 2's row only its own note" "$(under 8)" "  > dependent PRs: none"
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" --note "$ST=0 ✗ criteria" \
  --held "$ST=review-missing [ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8)" --note "$ST=waits for example-user-007" >/dev/null 2>&1
ok "one slice ready and one held: the 🔀 row stays beside the ⏸ row" \
   "$(grep -c '^\* 🔀' "$M2/$AB_AWAITING" | tr -d ' ')/$(grep -c '^\* ⏸.*pull/8.*merge held' "$M2/$AB_AWAITING" | tr -d ' ')" 1/1
ok "…each with its own note" "$(under 7)|$(under 8)" "  > 0 ✗ criteria|  > waits for example-user-007"
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" \
  --held "$ST=threads-waiting [ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8)" --note "$ST=https://example.invalid/t waits on Q2, open in the task" >/dev/null 2>&1
ok "one slice ready, one waiting on threads: the 🔀 row stays beside the ⏸ row" \
   "$(grep -c '^\* 🔀' "$M2/$AB_AWAITING" | tr -d ' ')/$(grep -c '^\* ⏸.*pull/8.*merge held' "$M2/$AB_AWAITING" | tr -d ' ')" 1/1
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" >/dev/null 2>&1
ok "one PR alone keeps the single row" "$(grep -c '^\* ' "$M2/$AB_AWAITING" | tr -d ' ')" 1
pid() { sed -nE "s/^\* [^ ]+ \*\*[a-z]+\*\* #([0-9]+) — .*\/pull\/$1\).*/\1/p" "$M2/$AB_AWAITING"; }
sed -i.bak 's/^acceptance_criteria:.*/acceptance_criteria: [ a, b ]\npr_criteria: ["1 · 1", "2 · 2"]/' "$ST"
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" \
  --held "$ST=review-missing [ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8)" >/dev/null 2>&1
id7="$(pid 7)"; id8="$(pid 8)"
bash "$SH" --instance "$M2" --carry >/dev/null 2>&1
ok "--carry keeps every slice row, each with its id" "$(grep -c '^\* ' "$M2/$AB_AWAITING" | tr -d ' ')|$(pid 7)|$(pid 8)" "2|$id7|$id8"
bash "$SH" --instance "$M2" --carry --touched "$ST" >/dev/null 2>&1
ok "--carry --touched too" "$(grep -c '^\* ' "$M2/$AB_AWAITING" | tr -d ' ')|$(pid 7)|$(pid 8)" "2|$id7|$id8"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" \
  --merge "$ST=[ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8) · head $MH" >/dev/null 2>&1
id7="$(pid 7)"; id8="$(pid 8)"
bash "$SH" --instance "$M2" --merge "$ST=[ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8) · head $MH" >/dev/null 2>&1
ok "two merge rows, slice 1 merged: slice 2's row keeps its own id, never slice 1's" "$(pid 8)|$([ "$(pid 8)" != "$id7" ] && echo distinct)" "$id8|distinct"
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" \
  --held "$ST=base-open [ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)" --note "$ST=waits for the lower PR" \
  --held "$ST=review-missing [ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8)" --note "$ST=waits for example-user-007" >/dev/null 2>&1
ok "a base-held slice beside a review-held one: one held row each, each note under its own PR" \
   "$(grep -c '^\* ⏸' "$M2/$AB_AWAITING" | tr -d ' ')|$(under 7)|$(under 8)" "2|  > waits for the lower PR|  > waits for example-user-007"
: > "$M2/$AB_AWAITING"
bash "$SH" --instance "$M2" \
  --merge "$ST=[ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) · head $MH" --held "$ST=base-open [ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7)" \
  --merge "$ST=[ai-bridge#8](https://github.com/cbmono/ai-bridge/pull/8) · head $MH" >/dev/null 2>&1
ok "…and a base hold on a merge-ready slice rides under its own merge row" \
   "$(grep -c '^\* ' "$M2/$AB_AWAITING" | tr -d ' ')|$(under 7)|$(under 8)" "2|  > [ai-bridge#7](https://github.com/cbmono/ai-bridge/pull/7) merge held: stack in progress — waits for the lower PR|"

# =====================================================================================
# A QA DISAGREEMENT IS A Q<n> ENTRY ON DISK (qa-disagreement.sh), so the render needs no
# flag and no host: a `gh` that records every call must see none.
# =====================================================================================
echo
echo "== a QA disagreement renders from the task doc and clears when the head moves =="
QD="$REPO/plugin/scripts/qa-disagreement.sh"
D="$TMP/disagree"; inst "$D"; : > "$D/$AB_AWAITING"
task "$D" task-005-e "Disputed" in-review '"x"' ''
DT="$D/projects/demo/tasks/task-005-e.md"
H1=0123456789abcdef0123456789abcdef01234567; H2=89abcdef0123456789abcdef0123456789abcdef
U=https://github.com/octo/demo/pull/7
mkdir -p "$TMP/ghbin"; printf '#!/bin/sh\necho "$*" >> "%s/gh.calls"\nexit 1\n' "$TMP" > "$TMP/ghbin/gh"
chmod +x "$TMP/ghbin/gh"
opens() { bash "$REPO/plugin/scripts/fold-answers.sh" --list "$DT" open_questions | grep -c 'QA disagreement on' | tr -d ' '; }
ok "a checker table older than the head writes nothing (exit 1)" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H1" --checker "$H2" --criteria 2 >/dev/null; echo "$?/$(opens)")" 1/0
ok "exit 1 at the head writes ONE Q<n> entry" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H1" --checker "$H1" --criteria 2,3)" "written: Q1"
ok "…a second exit 1 at the same head writes nothing twice" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H1" --checker "$H1" --criteria 2,3)/$(opens)" "exists: Q1/1"
PATH="$TMP/ghbin:$PATH" bash "$SH" --instance "$D" >/dev/null 2>&1
drow="$(grep '^\* ❓' "$D/$AB_AWAITING")"
ok "build-awaiting.sh renders it as one answer row" "$(grep -c '^\* ' "$D/$AB_AWAITING" | tr -d ' ')" 1
ok "…naming the PR and the disputed criteria" "$(saw "$drow" "QA disagreement on $U at ${H1:0:12}: criteria 2, 3")" yes
ok "…with the recommendation" "$(saw "$drow" '(recommended: send it back for a fix round)')" yes
ok "…and it called no gh" "$([ -e "$TMP/gh.calls" ] && echo yes || echo no)" no
ok "clear at the same head keeps it" "$(bash "$QD" clear "$DT" --pr "$U" --head "$H1")/$(opens)" "cleared: 0/1"
ok "clear once the head moved moves it" "$(bash "$QD" clear "$DT" --pr "$U" --head "$H2")/$(opens)" "cleared: 1/0"
ans="$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$DT" answered_questions)"
ok "…to answered_questions, cleared: head moved past <sha>" \
   "$(saw "$ans" "Q1: QA disagreement on $U at ${H1:0:12}: criteria 2, 3 — the PR body marks ✓, QA's table FAILs. What next? --- cleared: head moved past ${H1:0:12}")" yes
ok "…with no by" "$(saw "$ans" ' by ')" no
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "…and the row is gone" "$(grep -c '^\* ' "$D/$AB_AWAITING" | tr -d ' ')" 0
ok "a cleared entry does not stop a new one at a new head" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H2" --checker "$H2" --criteria 1)" "written: Q2"
bash "$REPO/plugin/scripts/fold-answers.sh" --answer "$(bash "$REPO/plugin/scripts/fold-answers.sh" --list "$DT" open_questions | grep 'QA disagreement on')" 3 "$DT" >/dev/null
ok "an answered entry at the same head writes nothing again" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H2" --checker "$H2" --criteria 1)/$(opens)" "answered: Q2/0"
bash "$SH" --instance "$D" >/dev/null 2>&1
ok "…and renders no row" "$(grep -c '^\* ' "$D/$AB_AWAITING" | tr -d ' ')" 0
bash "$QD" open "$DT" --pr "$U" --head "$H1" --checker "$H1" --criteria 1 >/dev/null
sed -i.bak 's/^status: in-review$/status: done/' "$DT"
ok "a task that left in-review clears it too" "$(bash "$QD" clear "$DT")/$(opens)" "cleared: 1/0"
ok "…and open refuses there (exit 1)" \
   "$(bash "$QD" open "$DT" --pr "$U" --head "$H2" --checker "$H2" --criteria 1 >/dev/null; echo $?)" 1

echo
echo "== a recorded grant trails its task's row, display-only =="
G="$TMP/grant"; inst "$G"; : > "$G/$AB_AWAITING"
task "$G" task-001-a "Clean draft" draft '"x"' ''
GT="$G/projects/demo/tasks/task-001-a.md"
bash "$REPO/plugin/scripts/answer.sh" --instance "$G" --grant "$GT" wait for CI >/dev/null 2>&1
bash "$REPO/plugin/scripts/answer.sh" --instance "$G" --grant "$GT" 'then *promote*' >/dev/null 2>&1
bash "$SH" --instance "$G" >/dev/null 2>&1
grow="$(grep '^\* ' "$G/$AB_AWAITING")"
ok "the newest grant trails the row, escaped" "$([[ "$grow" == *' · grant: then \*promote\*' ]] && echo yes || echo "$grow")" yes
ok "…the older one is not shown" "$(grep -c 'wait for CI' "$G/$AB_AWAITING" | tr -d ' ')" 0
ok "…it is still the one prom row" "$(grep -c '^\* ✅ \*\*prom\*\*' "$G/$AB_AWAITING" | tr -d ' ')/$(grep -c '^\* ' "$G/$AB_AWAITING" | tr -d ' ')" 1/1
ok "…and the draft stays draft" "$(sed -n 's/^status: //p' "$GT")" draft
sed -i.bak 's/: grant — /: granted — /' "$GT"
bash "$SH" --instance "$G" >/dev/null 2>&1
ok "mutant: no grant line -> no grant text" "$(grep -c ' · grant: ' "$G/$AB_AWAITING" | tr -d ' ')" 0

echo
echo "== a grant defers its row's verb: the row says so and the all-at-once line leaves it out =="
GD="$TMP/grantdefer"; inst "$GD"; : > "$GD/$AB_AWAITING"; : > "$GD/projects/demo/design.md"
gtask() { # <dir> <id> <title> <status> [<notes line>...] — a clean task with verified facts
  local d="$1" id="$2" ti="$3" st="$4"; shift 4
  { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria: [ "x" ]\nopen_questions: [ ]\ntarget_repo: octo/demo\n---\n\n## Verified facts (as of octo/demo@%s)\n\n- a.sh · x\n' "$ti" "$st" "$(printf '0%.0s' {1..40})"
    [ $# -eq 0 ] || { printf '\n# Notes\n\n'; printf '%s\n' "$@"; }; } > "$d/projects/demo/tasks/$id.md"
}
gl() { printf -- '- %s by example-user-007: grant — %s' "$1" "$2"; }
gtask "$GD" task-001-a "Plain A" draft
gtask "$GD" task-002-b "Held B" draft "$(gl 2026-12-04T10:00:00Z '(at draft) do not promote yet')"
gtask "$GD" task-003-c "Neutral C" draft "$(gl 2026-12-04T10:00:00Z 'ok to promote once #12 merges')"
gtask "$GD" task-004-d "Plain D" draft
P1="$TMP/grantdefer.before"; bash "$SH" --instance "$GD" >/dev/null 2>&1; cp "$GD/$AB_AWAITING" "$P1"
rid() { sed -n "s/^\* .* #\([0-9]*\) — \[$2\].*/\1/p" "$1"; }
toks() { # <page> -> one "<verb> <id>" per token of its all-at-once line, ranges expanded
  sed -n 's/^All items at once, with the recommendations: `\(.*\)`$/\1/p' "$1" | tr ';' '\n' | awk '
    { v = $1; for (i = 2; i <= NF; i++) { n = split($i, r, "-"); for (j = r[1]; j <= r[n]; j++) print v, j } }'
}
has_tok() { grep -qx "$2 $(rid "$1" "$3")" <<<"$(toks "$1")" && echo in || echo out; }
ok "the ungranted drafts' prom tokens are in the line" "$(has_tok "$P1" prom 'Plain A')/$(has_tok "$P1" prom 'Plain D')" in/in
ok "…a 'do not promote yet' grant's is not"           "$(has_tok "$P1" prom 'Held B')" out
ok "…nor a grant with no deferring words (D1)"         "$(has_tok "$P1" prom 'Neutral C')" out
brow="$(grep '^\* .*\[Held B\]' "$P1")"
ok "the granted row is still its task's one prom row"  "$(grep -c '\[Held B\]' "$P1" | tr -d ' ')/$([[ "$brow" == '* ✅ **prom** #'* ]] && echo prom)" 1/prom
ok "…marked deferred by grant, then the grant trailer" "$([[ "$brow" == *' · refined & clean · deferred by grant · grant: do not promote yet' ]] && echo yes || echo "$brow")" yes
ok "…and no 'held' word in it (D3)"                    "$(grep -c 'held' <<<"$brow" | tr -d ' ')" 0
ok "an ungranted row's text is byte-identical to before" \
   "$(grep '^\* .*\[Plain D\]' "$P1")" "* ✅ **prom** #$(rid "$P1" 'Plain D') — [Plain D](/projects/demo/tasks/task-004-d.md) · refined & clean"
bash "$SH" --instance "$GD" --carry >/dev/null 2>&1
ok "--carry keeps the mark exactly once (D2)"          "$(grep '\[Held B\]' "$GD/$AB_AWAITING" | grep -o 'deferred by grant' | grep -c . | tr -d ' ')" 1
ok "…and the page byte-identical below its stamps"     "$(diff <(grep -v '^Last refreshed:\|^Updated:' "$P1") <(grep -v '^Last refreshed:\|^Updated:' "$GD/$AB_AWAITING") >/dev/null && echo same || echo differ)" same
sed -i.bak 's/do not promote yet$/hold for the audit/' "$GD/projects/demo/tasks/task-002-b.md"
bash "$SH" --instance "$GD" --carry >/dev/null 2>&1
ok "--carry over a changed grant: the mark once, the new grant only" \
   "$(grep '\[Held B\]' "$GD/$AB_AWAITING" | grep -o 'deferred by grant' | grep -c . | tr -d ' ')/$(grep -c '\[Held B\].* · refined & clean · deferred by grant · grant: hold for the audit$' "$GD/$AB_AWAITING" | tr -d ' ')/$(grep -c 'do not promote yet' "$GD/$AB_AWAITING" | tr -d ' ')" 1/1/0
sed -i.bak 's/: grant — /: granted — /' "$GD/projects/demo/tasks/task-003-c.md"
bash "$SH" --instance "$GD" >/dev/null 2>&1
ok "mutant: no grant line -> the token is back"        "$(has_tok "$GD/$AB_AWAITING" prom 'Neutral C')" in
ok "…and the row has no mark"                          "$(grep '\[Neutral C\]' "$GD/$AB_AWAITING" | grep -c 'deferred by grant' | tr -d ' ')" 0

echo
echo "== a merge row is deferred only by a grant whose line records a status past draft (Q2, Q7) =="
GM="$TMP/grantmerge"; inst "$GM"; : > "$GM/$AB_AWAITING"
PR1='* promoted 2026-12-01T10:00:00Z by example-user-007'
gtask "$GM" task-001-a "After A"  in-review "$(gl 2026-12-01T09:00:00Z '(at ready) merge after the release')" "$PR1"
gtask "$GM" task-002-b "Before B" in-review "$(gl 2026-11-30T10:00:00Z '(at draft) do not promote yet')" "$PR1"
gtask "$GM" task-003-c "Plain C"  in-review "$PR1"
gtask "$GM" task-004-d "Legacy D" in-review "$PR1" "$(gl 2026-12-02T10:00:00Z 'merge after the release')"
gtask "$GM" task-005-e "Plain E"  in-review
gmerge() { bash "$SH" --instance "$GM" "$@" \
  --merge "$GM/projects/demo/tasks/task-001-a.md=[r#1](https://example.com/1)" \
  --merge "$GM/projects/demo/tasks/task-002-b.md=[r#2](https://example.com/2)" \
  --merge "$GM/projects/demo/tasks/task-003-c.md=[r#3](https://example.com/3)" \
  --merge "$GM/projects/demo/tasks/task-004-d.md=[r#4](https://example.com/4)" \
  --merge "$GM/projects/demo/tasks/task-005-e.md=[r#5](https://example.com/5)" >/dev/null 2>&1; }
gmerge; P2="$TMP/grantmerge.before"; cp "$GM/$AB_AWAITING" "$P2"
ok "two ungranted merge rows keep their tokens, so the line prints (D8)" "$(has_tok "$P2" mrg 'Plain C')/$(has_tok "$P2" mrg 'Plain E')" in/in
ok "a grant recorded at ready drops the mrg token, though it predates the promoted stamp" "$(has_tok "$P2" mrg 'After A')" out
ok "…one recorded at draft keeps the token"            "$(has_tok "$P2" mrg 'Before B')" in
ok "…and so does a grant that records no status"       "$(has_tok "$P2" mrg 'Legacy D')/$(grep '\[Legacy D\]' "$P2" | grep -c 'deferred' | tr -d ' ')" in/0
arow="$(grep '^\* .*\[After A\]' "$P2")"
ok "…the deferred merge row keeps its link, marked, the status not shown" "$([[ "$arow" == '* 🔀 **merge** #'*' · [r#1](https://example.com/1) · deferred by grant · grant: merge after the release' ]] && echo yes || echo "$arow")" yes
ok "…the draft-time grant still trails, unmarked"      "$(grep '\[Before B\]' "$P2" | grep -c ' · grant: do not promote yet$' | tr -d ' ')/$(grep '\[Before B\]' "$P2" | grep -c 'deferred' | tr -d ' ')" 1/0
bash "$SH" --instance "$GM" --carry >/dev/null 2>&1
ok "--carry: an untouched merge row keeps the mark once" "$(grep '\[After A\]' "$GM/$AB_AWAITING" | grep -o 'deferred by grant' | grep -c . | tr -d ' ')" 1
bash "$SH" --instance "$GM" --carry --touched "$GM/projects/demo/tasks/task-001-a.md" >/dev/null 2>&1
ok "--carry --touched: the merge row keeps the mark once" "$(grep '\[After A\]' "$GM/$AB_AWAITING" | grep -o 'deferred by grant' | grep -c . | tr -d ' ')/$(grep -c '\[After A\].* · grant: merge after the release$' "$GM/$AB_AWAITING" | tr -d ' ')" 1/1

echo
echo "== a main-session note is not a grant: no trailer, no mark, the mrg token and merge line stay =="
NB="$TMP/notegrant"; inst "$NB"; : > "$NB/$AB_AWAITING"; : > "$NB/projects/demo/design.md"
nl() { printf -- '- %s by example-user-007: note — %s' "$1" "$2"; }
gtask "$NB" task-001-a "Note A" draft "$(nl 2026-12-10T10:00:00Z '(main session, at draft) lost auth, re-dispatched')"
gtask "$NB" task-002-b "Newer B" in-review "$(gl 2026-12-10T09:00:00Z '(at in-review) merge after the release')" \
  "$(nl 2026-12-10T10:00:00Z '(main session, at in-review) usage limit, resumed')"
gtask "$NB" task-003-c "Note C" in-review "$(nl 2026-12-10T10:00:00Z '(at in-review) 90-minute cap, resumed')"
NH=0123456789abcdef0123456789abcdef01234567; mkdir -p "$TMP/notegh"
printf '#!/bin/sh\necho "%s OPEN true false false main main 0"\n' "$NH" > "$TMP/notegh/gh"; chmod +x "$TMP/notegh/gh"
npins() { # <scripts dir> -> the three pins: note-only draft, note newer than a grant, in-review note with --merge
  local b
  bash "$1/build-awaiting.sh" --instance "$NB" \
    --merge "$NB/projects/demo/tasks/task-002-b.md=[r#2](https://github.com/o/r/pull/2) · head $NH" \
    --merge "$NB/projects/demo/tasks/task-003-c.md=[r#3](https://github.com/o/r/pull/3) · head $NH" \
    --note "$NB/projects/demo/tasks/task-003-c.md=criteria: ok" >/dev/null 2>&1
  b="$(PATH="$TMP/notegh:$PATH" bash "$1/needs-you-block.sh" --instance "$NB" 2>/dev/null)"
  printf '%s|%s|%s\n' "$(grep '\[Note A\]' "$NB/$AB_AWAITING" | grep -cE ' · grant|deferred by grant' | tr -d ' ')/$(has_tok "$NB/$AB_AWAITING" prom 'Note A')" \
    "$(grep '\[Newer B\]' "$NB/$AB_AWAITING" | grep -c ' · deferred by grant · grant: merge after the release$' | tr -d ' ')/$(has_tok "$NB/$AB_AWAITING" mrg 'Newer B')" \
    "$(has_tok "$NB/$AB_AWAITING" mrg 'Note C')/$(grep -A1 '\[Note C\]' <<<"$b" | sed -n 2p)"
}
NPIN="$(npins "$REPO/plugin/scripts")"
ok "a note-only draft: no grant trailer, no mark, its prom token stays" "${NPIN%%|*}" 0/in
NREST="${NPIN#*|}"
ok "a note newer than a real grant: the grant still defers the merge row" "${NREST%%|*}" 1/out
ok "an (at in-review) note with --merge: the mrg token and the merge line stay" "${NREST#*|}" "in/\`gh pr merge 3 --repo o/r --squash --match-head-commit $NH\`"
mkdir -p "$TMP/notemut"; cp -R "$REPO/plugin/scripts/." "$TMP/notemut/"
sed -i.bak '/^grant_line()/,/^}/s/: grant — \//: (grant|note) — \//' "$TMP/notemut/build-awaiting.sh"
MPIN="$(npins "$TMP/notemut")"; MREST="${MPIN#*|}"
ok "mutant: grant_line widened to (grant|note) turns every pin red" \
   "$([ "${MPIN%%|*}" != 0/in ] && echo red)/$([ "${MREST%%|*}" != 1/out ] && echo red)/$([ "${MREST#*|}" != "in/\`gh pr merge 3 --repo o/r --squash --match-head-commit $NH\`" ] && echo red)" red/red/red

# =====================================================================================
# THE --merge VALUE IS A SCRIPT'S, NOT THE TICK'S: review-next.sh --merge-row prints it only
# on merge-path, and merge-path needs a live read showing 0 unresolved non-author threads.
# =====================================================================================
echo
echo "== the merge row comes from review-next.sh --merge-row, and open threads leave none =="
MR="$TMP/mergerow"; inst "$MR"; : > "$MR/$AB_AWAITING"
printf '{ "org": "demo", "coderabbitRounds": 0, "qaRounds": 0 }\n' > "$MR/instance.config.json"
task "$MR" task-004-d "Green" in-review '"x"' ''
MRT="$MR/projects/demo/tasks/task-004-d.md"; RF="$TMP/rnfix"; mkdir -p "$RF" "$TMP/rnbin"
RH=8f40f2ed565a31e141f5ae54a6935ad0810314c4
jq -n --arg h "$RH" '{url:"https://github.com/octo/demo/pull/7", number:7, headRefOid:$h, headRefName:"b",
  baseRefName:"main", headRepository:{name:"demo"}, headRepositoryOwner:{login:"octo"}, isCrossRepository:false,
  author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$RF/pr"
printf '[]\n' > "$RF/empty"; printf '[{"sha":"%s"}]\n' "$RH" > "$RF/commits"
printf '[{"name":"CI","bucket":"pass"}]\n' > "$RF/checks"
printf '{"delete_branch_on_merge":true}\n' > "$RF/repo"; printf '[]\n' > "$RF/deps"
{ printf '#!/usr/bin/env bash\nRF=%q\n' "$RF"; cat <<'STUB'
f=""; p=""; for a in "$@"; do [ "$p" = --jq ] && f="$a"; p="$a"; done
out() { if [ -n "$f" ]; then jq -r "$f" "$1"; else cat "$1"; fi; }
printf '%s\n' "$*" >> "$RF/calls"
case " $* " in
  " pr view "*) out "$RF/pr" ;;
  " api repos/"*"/demo --jq .default_branch "*) cat "$RF/default" 2>/dev/null || echo main ;;
  " api repos/"*"/demo --jq "*) [ -f "$RF/repofail" ] && exit 1; out "$RF/repo" ;;
  *"/pulls?state=open&"*) [ -f "$RF/depsfail" ] && exit 1; out "$RF/deps" ;;
  " pr checks "*) out "$RF/checks" ;;
  *"coderabbit.yaml"*) echo '{"data":{"repository":{"yaml":{"__typename":"Blob"},"yml":null,"pullRequests":{"nodes":[]}}}}' ;;
  *" graphql "*) [ -f "$RF/fail" ] && exit 1; cat "$RF/threads" ;;
  *"/actions/workflows "*) ;;
  " api --paginate repos/"*"/branches/"*) ;; # required-checks.sh: nothing else is required
  *"/branches/"*) echo '{}' ;;
  *"/pulls/7/commits"*) out "$RF/commits" ;;
  *"/pulls/7/reviews"*|*"/issues/7/comments"*) out "$RF/empty" ;;
  *) echo "stub: unhandled gh $*" >&2; exit 99 ;;
esac
STUB
} > "$TMP/rnbin/gh"; chmod +x "$TMP/rnbin/gh"
rthreads() { # <login>... — one unresolved thread per login, read at the head
  jq -n --arg h "$RH" '{data:{repository:{pullRequest:{headRefOid:$h, reviewThreads:{pageInfo:{hasNextPage:false},
    nodes:[$ARGS.positional[] | {isResolved:false, path:"a.sh", line:1,
           comments:{nodes:[{author:{login:.}, url:"https://example.invalid/t", body:"look"}]}}]}}}}}' \
    --args "$@" > "$RF/threads"
}
render_from_rn() { # [<task path> <cwd>] -> "<review-next exit> <merge rows>"; each printed line is one build-awaiting.sh argument
  local v rc a=() l
  v="$(cd "${2:-.}" && PATH="$TMP/rnbin:$PATH" CLAUDE_PROJECT_DIR="$MR" bash "$REPO/plugin/scripts/review-next.sh" 7 \
       --repo octo/demo --instance "$MR" --merge-row "${1:-$MRT}" 2>/dev/null)"; rc=$?
  while IFS= read -r l; do [ -n "$l" ] && a+=("$l"); done <<<"$v"
  bash "$SH" --instance "$MR" ${a[@]+"${a[@]}"} >/dev/null 2>&1
  echo "$rc $(grep -c '^\* 🔀' "$MR/$AB_AWAITING" | tr -d ' ')"
}
rthreads
ok "guard: green, 0 unresolved threads -> exit 0 and one merge row" "$(render_from_rn)" "0 1"
ok "…linking the PR" "$(grep -c '^\* 🔀 .*\[demo#7\](https://github.com/octo/demo/pull/7)' "$MR/$AB_AWAITING" | tr -d ' ')" 1
"$(dirname "$0")/../plugin/scripts/review-clearance.sh" --match-reviewer example-user-007 >/dev/null 2>&1
ok "the other account is in no REVIEWERS row (a second reviewer)" "$?" 1
rthreads example-user-007 example-user-007
ok "green, 0 CodeRabbit threads, 2 open from another account -> no merge row" "$(render_from_rn)" "1 0"
rthreads dev
ok "the PR author's own open thread -> merge row" "$(render_from_rn)" "0 1"
rthreads; printf '[{"name":"CI","bucket":"fail"}]\n' > "$RF/checks"
ok "0 threads but a required check red -> no merge row" "$(render_from_rn)" "1 0"
printf '[{"name":"CI","bucket":"pass"}]\n' > "$RF/checks"
: > "$RF/fail"
ok "the thread read fails -> unknown (exit 2), no merge row" "$(render_from_rn)" "2 0"
rm -f "$RF/fail"

echo
echo "== a criteria ✗ prints its count on the merge row, and an unreadable tally prints unknown =="
rbody() { # <heading tally> <second mark> — the PR body pr-body-clearance.sh --tally reads
  jq --arg b "$(printf '### Criteria (%s)\n\n| C | ✓ | By |\n|---|---|---|\n| a | ✓ | `a.test.sh` 3/0 |\n| b | %s | `b.test.sh` 3/0 |\n' "$1" "$2")" \
    '.body = $b' "$RF/pr" > "$RF/pr.v" && mv "$RF/pr.v" "$RF/pr"
}
notes() { grep '^  > ' "$MR/$AB_AWAITING"; }
rbody '2 ✓ / 0 ✗' ✓
ok "guard: an all-✓ tally -> the merge row exactly as before, no note" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
rbody '1 ✓ / 1 ✗ — b is a later slice' ✗
ok "1 ✗ with a reason (gated) -> still the merge row, one count line under it" "$(render_from_rn)/$(notes)" "0 1/  > 1 ✗ criteria: b is a later slice"
rbody '1 ✓ / 1 ✗' ✗
ok "an unexplained ✗ -> the count, and no reason" "$(render_from_rn)/$(notes)" "0 1/  > 1 ✗ criteria: no reason on the heading"
rbody '2 ✓ / 0 ✗' ✗
ok "a tally the table contradicts -> criteria: unknown" "$(render_from_rn)/$(notes)" "0 1/  > criteria: unknown (the heading claims 0 ✗, the table carries 1 ✗)"
rbody 'pending' ✗
ok "a heading with no tally -> criteria: unknown" "$(render_from_rn)/$(notes)" "0 1/  > criteria: unknown (no N ✓ / M ✗ tally on the criteria heading)"
rbody "1 ✓ / 1 ✗ — ##mq1 main x $(printf 'y%.0s' $(seq 1 80))" ✗
ok "author text cannot read as a token, and is capped" "$(render_from_rn)/$(notes | grep -c '^  > 1 ✗ criteria: mq1 main x y*\.\.\.$')/$(notes | grep -c warning)/$(notes | awk '{ print (length($0) <= 90) }')" "0 1/1/0/1"
jq 'del(.body)' "$RF/pr" > "$RF/pr.v" && mv "$RF/pr.v" "$RF/pr"
ok "the body unreadable -> criteria: unknown, never nothing" "$(render_from_rn)/$(notes)" "0 1/  > criteria: unknown (the PR body is unreadable)"
rbody '2 ✓ / 0 ✗' ✓
awk '{ print } /^status:/ { print "owner_merges: true" }' "$MRT" > "$MRT.v" && mv "$MRT.v" "$MRT"
ok "owner_merges: true -> the merge row, merge-hold.sh's reason under it" "$(render_from_rn)/$(notes)" "0 1/  > the task sets owner_merges: true, so the owner merges"
grep -v '^owner_merges:' "$MRT" > "$MRT.v" && mv "$MRT.v" "$MRT"

echo
echo "== an open PR based on the head branch, where merging auto-deletes it, prints on the merge row =="
deps() { # <base ref> <base repo> <number>... — the open PRs the REST list answers
  local r="$1" b="$2"; shift 2
  jq -n --arg r "$r" --arg b "$b" '[$ARGS.positional[] | {number: (. | tonumber),
    html_url: ("https://github.com/" + $b + "/pull/" + .), base: {ref: $r, repo: {full_name: $b}}}]' --args "$@" > "$RF/deps"
}
setref() { jq --arg r "$1" --argjson c "${2:-false}" '.headRefName = $r | .isCrossRepository = $c' "$RF/pr" > "$RF/pr.v" && mv "$RF/pr.v" "$RF/pr"; }
dbm() { printf '{"delete_branch_on_merge":%s}\n' "$1" > "$RF/repo"; }
DN='  > dependent PR [demo#12](https://github.com/octo/demo/pull/12) will be retargeted on merge'
rm -f "$RF/calls"
ok "guard: auto-delete on, no PR based on the head -> the merge row exactly as before" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
ok "…reading the setting and the list once each" \
   "$(grep -c 'delete_branch_on_merge' "$RF/calls")/$(grep -c 'pulls?state=open&base=b&' "$RF/calls")" 1/1
deps b octo/demo 12; dbm false
ok "guard: auto-delete off, a PR based on the head -> the merge row exactly as before" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
dbm true
ok "auto-delete on, one PR based on the head -> the merge row, naming it" "$(render_from_rn)/$(notes)" "0 1/$DN"
deps b octo/demo 12 13
ok "several -> one line each, in order" "$(render_from_rn)/$(notes | sed -n 2p)" "0 1/  > dependent PR [demo#13](https://github.com/octo/demo/pull/13) will be retargeted on merge"
deps b octo/fork 12
ok "a same-named base in another repository is not this head" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
deps b Octo/Demo 12
ok "the repository's name in another case is the same repository" "$(PATH="$TMP/rnbin:$PATH" bash "$REPO/plugin/scripts/dependent-prs.sh" check 7 --repo OCTO/demo --head "$RH"; echo "rc=$?")" \
   "dependent PR [demo#12](https://github.com/Octo/Demo/pull/12) will be retargeted on merge
rc=1"
deps B octo/demo 12
ok "…but a branch in another case is another branch" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
deps b octo/demo 7
ok "the PR itself is never its own dependent" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
deps b octo/demo 12; setref b true
ok "a fork's head branch: no PR here is based on it -> nothing" "$(render_from_rn)/$(notes | grep -c .)" "0 1/0"
deps -x octo/demo 12; setref -x; rm -f "$RF/calls"
ok "a head branch named like an option is a query value, never a flag" \
   "$(render_from_rn)/$(notes)/$(grep -c 'pulls?state=open&base=-x&per_page=100' "$RF/calls")" "0 1/$DN/1"
deps feat/a octo/demo 12; setref feat/a; rm -f "$RF/calls"
ok "…and a slash in it is encoded" "$(render_from_rn)/$(grep -c 'base=feat%2Fa&' "$RF/calls")" "0 1/1"
setref b; deps b octo/demo 12
: > "$RF/repofail"
ok "the setting unreadable -> dependent PRs: unknown on the row, never silence" \
   "$(render_from_rn)/$(notes)" "0 1/  > dependent PRs: unknown (delete_branch_on_merge is unreadable)"
ok "…and nothing counts toward merge-queue.sh's bound" "$(ls -A "$MR/$AB_MERGE_HOLDS" 2>/dev/null | grep -c .)" 0
rm -f "$RF/repofail"; printf '{}\n' > "$RF/repo"
ok "the setting absent from the answer -> unknown, never false" \
   "$(render_from_rn)/$(notes)" "0 1/  > dependent PRs: unknown (delete_branch_on_merge is unreadable)"
dbm true; : > "$RF/depsfail"
ok "the list unreadable -> dependent PRs: unknown on the row" \
   "$(render_from_rn)/$(notes)" "0 1/  > dependent PRs: unknown (the open PRs based on its head branch are unreadable)"
ok "…and nothing counts toward merge-queue.sh's bound" "$(ls -A "$MR/$AB_MERGE_HOLDS" 2>/dev/null | grep -c .)" 0
rm -f "$RF/depsfail"
mkdir -p "$TMP/nogh"; printf '#!/usr/bin/env bash\n: > %q\nexit 1\n' "$TMP/nogh/called" > "$TMP/nogh/gh"; chmod +x "$TMP/nogh/gh"
PATH="$TMP/nogh:$PATH" bash "$SH" --instance "$MR" --merge "$MRT=[demo#7](https://github.com/octo/demo/pull/7)" \
  --note "$MRT=${DN#  > }" --note "$MRT=dependent PRs: unknown (x)" >/dev/null 2>&1
ok "build-awaiting.sh renders the dependent lines and calls no gh" \
   "$(notes | grep -c dependent)/$([ -e "$TMP/nogh/called" ] && echo called || echo none)" "2/none"
printf '[]\n' > "$RF/deps"
# =====================================================================================
# A LIVE ROLE SESSION OR A HAND-OFF OPEN AT THE HEAD HOLDS THE ROW, AND SAYS SO. The session
# is read from the listing step 4 saves (agent-sessions.sh save), never from the CLI here.
# =====================================================================================
echo
echo "== a live session or an open hand-off at the head holds the merge row, never silently =="
SID=11111111-2222-3333-4444-555555555555; LST="$MR/$AB_SESSIONS_SAVED"; mkdir -p "$(dirname "$LST")"
sleep 0 & DEADPID=$!; wait "$DEADPID"
listing() { # <state> [<pid>] — the listing and the round marks, as agent-sessions.sh save writes them
  printf '[{"sessionId":"%s","state":"%s","pid":%s}]\n' "$SID" "$1" "${2:-$$}" > "$LST"
  bash "$REPO/plugin/scripts/merge-hold.sh" marks "$MR" > "$(dirname "$LST")/marks"; }
with_session() { sed -i.bak "s/^status: in-review$/status: in-review\nsession: $SID/" "$MRT"; }
held_row() { grep '^\* ⏸ \*\*held\*\*' "$MR/$AB_AWAITING"; }
says_held() { # <why> -> "<held rows>/<why shown>"
  echo "$(held_row | grep -c . | tr -d ' ')/$(held_row | grep -cF "[demo#7](https://github.com/octo/demo/pull/7) merge held: $1" | tr -d ' ')"; }
task "$MR" task-004-d "Green" in-review '"x"' ''; with_session
for st in working blocked; do
  listing "$st"
  ok "session $st -> no merge row (exit 1)" "$(render_from_rn)" "1 0"
  ok "…the held row says role session live" "$(says_held 'role session live')" 1/1
done
for st in done gone stopped; do
  listing "$st"
  ok "guard: session $st -> merge row" "$(render_from_rn)" "0 1"
  ok "…and no held row" "$(held_row | grep -c . | tr -d ' ')" 0
done
HN='re-enable it with `gh workflow enable deploy.yml` after the merge'
bash "$SH" --instance "$MR" --held "$MRT=session-live [demo#7](https://github.com/octo/demo/pull/7)" --note "$MRT=$HN" >/dev/null 2>&1
ok "a held row's --note with inline code renders as text under it" "$(says_held 'role session live')/$(notes)" "1/1/  > $HN"
ok "…and the page carries no own-line command" "$(grep -c '^`[^`]*`$' "$MR/$AB_AWAITING" | tr -d ' ')" 0
WU="$(cd "$MR" && bash "$REPO/plugin/scripts/whats-up.sh" 2>/dev/null)"
ok "a loop-internal held row (session live) is hidden: whats-up.sh prints none, the count is 0" \
   "$(grep -c 'held' <<<"$WU" | tr -d ' '):$(grep -c '^## Hidden (1)$' "$MR/$AB_AWAITING"):$(. "$REPO/plugin/scripts/bundle-paths.sh"; . "$REPO/plugin/scripts/counts.sh"; ab_need_you "$MR")" "0:1:0"
bash "$SH" --instance "$MR" --held "$MRT=review-unread [demo#7](https://github.com/octo/demo/pull/7)" >/dev/null 2>&1
WU="$(cd "$MR" && bash "$REPO/plugin/scripts/whats-up.sh" 2>/dev/null | grep -F '⏸ **held**')"
ok "a held row the owner acts on: whats-up.sh relays it with no reply token" "$(grep -c . <<<"$WU" | tr -d ' ')/$(grep -cE '`[a-z]+ [0-9]+`$' <<<"$WU" | tr -d ' ')" 1/0
listing working "$DEADPID"
ok "session working with no live pid (dead) -> no merge row (exit 2)" "$(render_from_rn)" "2 0"
ok "…held as session unknown" "$(says_held 'session unknown')" 1/1
listing paused
ok "an unrecognised state -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
printf 'not json\n' > "$LST"
ok "the listing unreadable (states exit 2) -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
rm -f "$LST"
ok "no saved listing -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
listing done; touch -t 202001010000 "$LST"
ok "a stale listing (past one tick gap) -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
listing done; printf '\n* woke %s\n' "$SID" >> "$MRT"
ok "a resume after the listing was saved -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
listing done
ok "…until the next save reads it" "$(render_from_rn)" "0 1"
MRR=projects/demo/tasks/task-004-d.md; ln -s "$MR" "$TMP/mrlink"
hold_at() { # <cwd> <task path> -> merge-hold.sh check's answer and exit, no --instance
  (cd "$1" && bash "$REPO/plugin/scripts/merge-hold.sh" check "$2" --head "$RH" 2>&1; echo "rc=$?") | tr '\n' ' '; }
for st in working done; do
  listing "$st"; want="role session live rc=1 "; [ "$st" = done ] && want="clear rc=0 "
  ok "session $st, marks from the absolute bundle: a relative task path reads it" "$(hold_at "$MR" "$MRR")" "$want"
  ok "…./projects/… and a symlinked bundle read it too" "$(hold_at "$MR" "./$MRR")/$(hold_at "$TMP" "mrlink/$MRR")" "$want/$want"
  (cd "$MR" && bash "$REPO/plugin/scripts/merge-hold.sh" marks . > "$(dirname "$LST")/marks")
  ok "session $st, marks from .: an absolute task path reads it" "$(hold_at "$MR" "$MRT")" "$want"
done
listing working
ok "review-next.sh --merge-row: one verdict for both path forms" "$(render_from_rn)/$(render_from_rn "$MRR" "$MR")" "1 0/1 0"
ok "…and build-awaiting.sh keeps the relative path's held row from another cwd" "$(says_held 'role session live')" 1/1
listing done
bash "$SH" --instance "$MR" --merge "$MRR=[demo#7](https://github.com/octo/demo/pull/7)" >/dev/null 2>&1
ok "…and its merge row" "$(grep -c '^\* 🔀' "$MR/$AB_AWAITING" | tr -d ' ')" 1
bash "$SH" --instance "$MR" --merge "$MR/projects/demo/./tasks/task-004-d.md=[demo#7](https://github.com/octo/demo/pull/7)" >/dev/null 2>&1
ok "…and a path with an inner ./ keeps it too" "$(grep -c '^\* 🔀' "$MR/$AB_AWAITING" | tr -d ' ')" 1
ok "…and merge-hold.sh reads that spelling's session" "$(hold_at "$TMP" "$MR/projects/demo/./tasks/task-004-d.md")" "clear rc=0 "
rm -f "$LST"
ok "a relative task path with no saved listing still reads session unknown" "$(hold_at "$MR" "$MRR")" "session unknown rc=2 "
ok "a path with no projects/ segment -> usage, exit 2" \
   "$(hold_at "$MR/projects/demo" tasks/task-004-d.md | grep -c 'not a task document path.*rc=2')" 1
listing done
listing done
task "$MR" task-004-d "Green" in-review '"x"' ''
ok "guard: no recorded session, no hand-off -> merge row" "$(render_from_rn)" "0 1"
rm -f "$LST"
ok "…even with no saved listing" "$(render_from_rn)" "0 1"
printf '\n# Notes\n\n* spawned; session id unresolved: abc12345\n' >> "$MRT"
ok "an empty session after an unresolved spawn -> session unknown" "$(render_from_rn)/$(says_held 'session unknown')" "2 0/1/1"
OH=0123456789abcdef0123456789abcdef01234567
handoff() { # <entry> <heads field> — one hand-off entry and its note
  task "$MR" task-004-d "Green" in-review '"x"' "\"$1\""
  printf '\n# Notes\n\n* 2026-11-20T10:00:00Z needs handed off %s · hand-off 11111111-aaaabbbb · Q1 · session stopped by the tick%s\n' \
    "$SID" "${2:+ · heads $2}" >> "$MRT"
}
HQ="Q1: do: finish the agent's hand-off 11111111-aaaabbbb — its jobs are in AWAITING.md; answer done, or with what its next round should know"
handoff "$HQ" "$RH"
ok "a hand-off opened at the current head -> no merge row (exit 1)" "$(render_from_rn)" "1 0"
ok "…the held row says hand-off open" "$(says_held 'hand-off open')" 1/1
ok "…beside the hand-off's own do row" "$(grep -c '^\* 👉 \*\*do\*\*' "$MR/$AB_AWAITING" | tr -d ' ')" 1
handoff "$HQ" unknown
ok "a hand-off whose head was unread -> held" "$(render_from_rn)/$(says_held 'hand-off open')" "1 0/1/1"
handoff "$HQ" "$OH"
ok "a hand-off from an earlier head -> merge row" "$(render_from_rn)" "0 1"
handoff "$HQ" merged
ok "a post-merge hand-off -> merge row" "$(render_from_rn)" "0 1"
handoff "$HQ" "merged $OH"
ok "…merged beside an earlier head -> merge row" "$(render_from_rn)" "0 1"
handoff "$HQ" "merged $RH"
ok "a sibling PR merged, this PR open at its head -> held" "$(render_from_rn)/$(says_held 'hand-off open')" "1 0/1/1"
handoff "$HQ"
ok "a hand-off with no heads field (before this change) -> merge row" "$(render_from_rn)" "0 1"
handoff "$HQ --- done" "$RH"
ok "an answered hand-off at the head -> merge row" "$(render_from_rn)" "0 1"
CQ="Q1: do: chore hand-off 11111111-aaaabbbb — the agent's steps before the merge are in AWAITING.md; answer done once they are done, no round follows"
handoff "$CQ" "$RH"
ok "a chore opened at the current head -> held as a hand-off is" "$(render_from_rn)/$(says_held 'hand-off open')" "1 0/1/1"
ok "…beside its own reminder do row" "$(grep -c '^\* 👉 \*\*do\*\*' "$MR/$AB_AWAITING" | tr -d ' ')" 1
handoff "$CQ" "$OH"
ok "a chore from an earlier head -> merge row" "$(render_from_rn)" "0 1"
handoff "$CQ --- done" "$RH"
ok "an answered chore at the head -> merge row" "$(render_from_rn)" "0 1"
handoff "Q1: do: deploy the release once merged" "$RH"
ok "a do: deploy entry -> merge row" "$(render_from_rn)" "0 1"
task "$MR" task-004-d "Green" in-review '"x"' ''
S4="$REPO/plugin/tick-steps/step-4-advance.md"; S8="$REPO/plugin/tick-steps/step-8-render.md"
first() { grep -nF -- "$2" "$1" | cut -d: -f1 | sed -n 1p; }
ok "step 4 saves the listing after its stop and resume sweep" \
   "$([ "$(first "$S4" 'agent-sessions.sh save')" -gt "$(first "$S4" 'session-handoff.sh --owed <task-path>')" ] \
      && [ "$(first "$S4" 'agent-sessions.sh save')" -gt "$(first "$S4" 'agent-sessions.sh recorded <the task')" ] && echo after || echo before)" after
ok "step 8 passes every printed --merge-row line, in order, as one argument" \
   "$(tr -s '[:space:]' ' ' < "$S8" | grep -cF -- '--merge-row <task-path>` printed this tick, unchanged and in order, one argument per line')" 1

echo
echo "== --note is repeatable per row, and carries merge-queue.sh's tokens =="
N="$TMP/notes"; inst "$N"; : > "$N/$AB_AWAITING"
task "$N" task-004-d "Green" in-review '"x"' ''; NT="$N/projects/demo/tasks/task-004-d.md"
NL='[demo#7](https://github.com/octo/demo/pull/7)'
bash "$SH" --instance "$N" --merge "$NT=$NL" --note "$NT=##mq1 main tests-Tests-refs/heads/main" \
  --note "$NT=##mq2 gh could not list the workflows" --note "$NT=a third line" >/dev/null 2>&1
ok "##mq1 still renders its warning under the merge row" \
   "$(grep -cxF '  > warning: a tests-Tests-refs/heads/main run is in progress on main; merging now cancels it' "$N/$AB_AWAITING" | tr -d ' ')" 1
ok "…##mq2 too" "$(grep -cxF '  > warning: concurrency unknown: gh could not list the workflows' "$N/$AB_AWAITING" | tr -d ' ')" 1
ok "…and any other note as itself, in the order given" "$(grep '^  > ' "$N/$AB_AWAITING" | tail -n 1)" "  > a third line"
ok "…under the one merge row, which keeps its link" "$(grep -c '^\* ' "$N/$AB_AWAITING" | tr -d ' ')/$(grep -cF "· $NL" "$N/$AB_AWAITING" | tr -d ' ')" 1/1
bash "$SH" --instance "$N" --merge "$NT=$NL ##mq2 x" >/dev/null 2>&1
ok "a token on the --merge value is no longer parsed" "$(grep -c '^  > ' "$N/$AB_AWAITING" | tr -d ' ')" 0
ok "--held with an unknown reason is a usage error" \
   "$(bash "$SH" --instance "$N" --held "$NT=busy $NL" >/dev/null 2>&1; echo $?)" 2
bash "$SH" --instance "$N" --held "$NT=review-unread $NL" >/dev/null 2>&1
ok "--held review-unread: one held row naming the step4-hold.sh bound, no merge row" \
   "$(grep -cF "⏸ **held**" "$N/$AB_AWAITING" | tr -d ' ')/$(grep -cF "$NL merge held: review state unread twice in a row (step4-hold.sh bound)" "$N/$AB_AWAITING" | tr -d ' ')/$(grep -cF '🔀' "$N/$AB_AWAITING" | tr -d ' ')" 1/1/0
NU='[demo#8](https://github.com/octo/demo/pull/8)'; BO="base is stack/a, not main: stack in progress, waits for $NL"
BN="base is stack/a, not main: retarget to main and rebase first"
nrow() { grep -cF -- "$1" "$N/$AB_AWAITING" | tr -d ' '; }
bash "$SH" --instance "$N" --held "$NT=base-open $NU" --note "$NT=$BO" >/dev/null 2>&1
ok "--held base-open: one held row that waits for the lower PR, the branch names under it, no merge row" \
   "$(nrow "⏸ **held**")/$(nrow "$NU merge held: stack in progress — waits for the lower PR")/$(grep -cxF "  > $BO" "$N/$AB_AWAITING" | tr -d ' ')/$(nrow '🔀')" 1/1/1/0
bash "$SH" --instance "$N" --held "$NT=base-not-default $NU" --note "$NT=$BN" >/dev/null 2>&1
ok "--held base-not-default: one held row saying retarget and rebase first, the branch names under it" \
   "$(nrow "⏸ **held**")/$(nrow "$NU merge held: base is not the default branch — retarget and rebase first")/$(grep -cxF "  > $BN" "$N/$AB_AWAITING" | tr -d ' ')/$(nrow '🔀')" 1/1/1/0
TW="https://example.invalid/t declined; waits on its reviewer to resolve it or reply"
bash "$SH" --instance "$N" --held "$NT=threads-waiting $NU" --note "$NT=$TW" >/dev/null 2>&1
ok "--held threads-waiting: one held row saying every open thread waits on a person, each thread under it" \
   "$(nrow "⏸ **held**")/$(nrow "$NU merge held: every open review thread waits on a person")/$(grep -cxF "  > $TW" "$N/$AB_AWAITING" | tr -d ' ')/$(nrow '🔀')" 1/1/1/0
bash "$SH" --instance "$N" --merge "$NT=$NL · head $NH" --held "$NT=base-open $NU" --note "$NT=$BO" >/dev/null 2>&1
ok "one task, a mergeable lower PR and a stacked upper PR: the merge row wins" "$(nrow '🔀 **merge**')/$(nrow "· $NL · head $NH")/$(nrow "⏸ **held**")" 1/1/0
ok "…the base hold rides under it as a note, above the branch names" \
   "$(grep '^  > ' "$N/$AB_AWAITING" | tr '\n' '|')" "  > $NU merge held: stack in progress — waits for the lower PR|  > $BO|"
ok "…and the lower PR keeps its merge command, for its own number" \
   "$(PATH="$TMP/notegh:$PATH" bash "$REPO/plugin/scripts/needs-you-block.sh" --instance "$N" 2>/dev/null | grep -c -- "merge 7 --repo octo/demo --squash --match-head-commit $NH")" 1
bash "$SH" --instance "$N" --merge "$NT=$NL · head $NH" --held "$NT=session-live $NU" >/dev/null 2>&1
ok "any other hold still replaces the merge row" "$(nrow "⏸ **held**")/$(nrow '🔀')" 1/0
ok "the renderer reads no host: its two base texts are fixed" \
   "$(grep -v '^[[:space:]]*#' "$SH" | grep -cE '(^|[;&|(`][[:space:]]*)gh (api|pr) ')" 0

ok "step 8 passes the value through: the tick judges no eligibility" \
   "$(grep -c 'merge-eligibility is this tick.s judgement' "$REPO/plugin/tick-steps/step-8-render.md" | tr -d ' ')/$(grep -c 'review-next.sh <pr> --repo <org>/<repo> --head <sha> --merge-row <task-path>' "$REPO/plugin/tick-steps/step-8-render.md" | tr -d ' ')" 0/1

echo
echo "== closeAfterDays holds the close row; the day comes from git, in UTC =="
g() { git -C "$1" -c user.name=t -c user.email=t@example.com -c core.excludesFile=/dev/null "${@:2}"; }
at() { # <dir> <committer date> <status> [<extra body line>] — commit task-001-a at that status
  printf -- '---\ntype: Task\ntitle: "Shipped"\nstatus: %s\n---\n%s\n' "$3" "${4:-}" > "$1/projects/demo/tasks/task-001-a.md"
  g "$1" add -A >/dev/null && GIT_COMMITTER_DATE="$2" g "$1" commit -qm "$3" >/dev/null
}
closed_on() { # <dir> <pinned today> -> 1 with a close row, 0 without
  CHECKPOINT_TODAY="$2" bash "$SH" --instance "$1" >/dev/null 2>&1
  grep -c '^\* 🏁' "$1/$AB_AWAITING" | tr -d ' '
}
H="$TMP/held"; inst "$H"; g "$H" init -q
at "$H" '2026-11-01T12:00:00Z' in-review
# 01:00 at +05:00 is 20:00 UTC the day before: the day is 2026-11-09, never the local 11-10.
at "$H" '2026-11-10T01:00:00+05:00' done
: > "$H/$AB_AWAITING"
ok "inside the delay (3 of 5 days): no close row"  "$(closed_on "$H" 2026-11-12)" 0
ok "on the day it ends (5 of 5, UTC): the row"      "$(closed_on "$H" 2026-11-14)" 1
printf '{ "org": "demo", "closeAfterDays": 0 }\n' > "$H/instance.config.json"
ok "closeAfterDays: 0 ⇒ the row at once"            "$(closed_on "$H" 2026-11-09)" 1
printf '{ "org": "demo", "closeAfterDays": null }\n' > "$H/instance.config.json"
ok "…null counts as absent, so 5"                   "$(closed_on "$H" 2026-11-12)" 0
printf '{ "org": "demo" }\n' > "$H/instance.config.json"
at "$H" '2026-11-20T12:00:00Z' done 'a later note'
ok "a later non-status edit keeps the day"          "$(closed_on "$H" 2026-11-14)" 1
at "$H" '2026-11-21T12:00:00Z' in-progress
at "$H" '2026-11-22T12:00:00Z' done
ok "reverted then re-set: day of the re-set"        "$(closed_on "$H" 2026-11-26)" 0
ok "…and the row 5 days after it"                   "$(closed_on "$H" 2026-11-27)" 1
mkdir -p "$TMP/broken"; cp -R "$REPO/plugin/scripts/." "$TMP/broken/"
printf '#!/usr/bin/env bash\nexit 3\n' > "$TMP/broken/close-delay.sh"
CHECKPOINT_TODAY=2026-11-23 bash "$TMP/broken/build-awaiting.sh" --instance "$H" >/dev/null 2>&1
ok "a failing helper shows the row"                 "$(grep -c '^\* 🏁' "$H/$AB_AWAITING" | tr -d ' ')" 1
printf -- '---\ntype: Task\ntitle: "Later"\nstatus: done\n---\n' > "$H/projects/demo/tasks/task-002-b.md"
ok "an untracked terminal task: day is today"       "$(closed_on "$H" 2026-12-31)" 0
g "$H" add -A >/dev/null; GIT_COMMITTER_DATE='2026-11-23T12:00:00Z' g "$H" commit -qm b >/dev/null
printf -- '---\ntype: Task\ntitle: "Later"\nstatus: draft\n---\n' > "$H/projects/demo/tasks/task-002-b.md"
GIT_COMMITTER_DATE='2026-11-23T12:00:00Z' g "$H" commit -qam c >/dev/null
printf -- '---\ntype: Task\ntitle: "Later"\nstatus: done\n---\n' > "$H/projects/demo/tasks/task-002-b.md"
ok "an uncommitted terminal status: today"          "$(closed_on "$H" 2026-12-31)" 0
Z="$TMP/zero"; inst "$Z"; g "$Z" init -q; task "$Z" task-001-a "Shipped" done '"x"' ''; : > "$Z/$AB_AWAITING"
ok "zero commits ⇒ the row at once"                 "$(closed_on "$Z" 2026-11-01)" 1
at "$Z" '2026-11-01T12:00:00Z' in-review; at "$Z" '2026-11-02T12:00:00Z' done
git clone -q --depth 1 "file://$Z" "$TMP/shallow" 2>/dev/null; : > "$TMP/shallow/$AB_AWAITING"
ok "a shallow clone ⇒ the row at once"              "$(closed_on "$TMP/shallow" 2026-11-01)" 1
ok "…while Z itself, inside the delay, holds it"    "$(closed_on "$Z" 2026-11-03)" 0
blob="$(g "$Z" rev-parse HEAD:projects/demo/tasks/task-001-a.md)"; rm -f "$Z/.git/objects/${blob:0:2}/${blob:2}"
ok "an unreadable blob at HEAD fails open: the row" "$(closed_on "$Z" 2026-11-03)" 1

echo
echo "== stable row ids: assigned once, kept for life, never reused (session-friction/task-003) =="
R="$TMP/rowids"; inst "$R"; : > "$R/$AB_AWAITING"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\ndecisions: [ "D1: no cache", "D2: no queue" ]\n---\n' > "$R/projects/demo/project.md"
task "$R" task-001-a "Top" draft '"x"' ''
task "$R" task-002-b "Mid" draft '"x"' ''
rr() { bash "$SH" --instance "$R" "$@" >/dev/null 2>&1; }
idof() { awk -v v="$1" -v p="$2" '$0 ~ "^\\* [^ ]+ \\*\\*" v "\\*\\* #[0-9]+ — \\[[^]]*\\]\\(" p "\\)" { sub(/^\* [^ ]+ \*\*[a-z]+\*\* #/, ""); sub(/ .*/, ""); print }' "$R/$AB_AWAITING" | tr '\n' ' ' | sed 's/ $//'; }
rr
M="$R/$AB_ROW_IDS/map"
ok "the map is a directory that ignores itself"        "$([ -d "$R/$AB_ROW_IDS" ] && cat "$R/$AB_ROW_IDS/.gitignore")" '*'
ok "every row carries '#<id>' right after its verb"     "$(grep -c '^\* [^ ]* \*\*[a-z]*\*\* #[0-9][0-9]* — \[' "$R/$AB_AWAITING" | tr -d ' ')" 4
ok "two review rows on one project.md get two ids"      "$(idof review /projects/demo/project.md | wc -w | tr -d ' ')/$(idof review /projects/demo/project.md | tr ' ' '\n' | sort -u | wc -l | tr -d ' ')" 2/2
ok "the map keys on path, verb and entry label"         "$(awk -F'\t' '$2 == "review" { print $4 }' "$M" | tr '\n' ' ')" 'D1 D2 '
ok "answer, prom and the like carry an empty label"     "$(awk -F'\t' '$2 == "prom" { print "[" $4 "]" }' "$M" | tr -d '\n')" '[][]'
mid="$(idof prom /projects/demo/tasks/task-002-b.md)"; top="$(idof prom /projects/demo/tasks/task-001-a.md)"
rm "$R/projects/demo/tasks/task-001-a.md"; rr; rr
ok "a row above leaves: the survivor keeps its id over two renders" "$(idof prom /projects/demo/tasks/task-002-b.md)" "$mid"
task "$R" task-003-c "New" draft '"x"' ''; rr
new="$(idof prom /projects/demo/tasks/task-003-c.md)"
ok "the top row left and a new row came: a fresh id"   "$([ "$new" -gt "$top" ] && [ "$new" -gt "$mid" ] && echo fresh || echo "reused $new")" fresh
ok "the map is pruned to live rows"                     "$(grep -c "	/projects/demo/tasks/task-001-a.md	" "$M" | tr -d ' ')" 0
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$R/projects/demo/project.md"
rm "$R"/projects/demo/tasks/*.md; rr
ok "the queue empties: the counter does not reset"      "$(sed -n 's/^next	//p' "$M")" "$((new + 1))"
task "$R" task-004-d "Refill" draft '"x"' ''; rr
ok "…and the refill takes the next id, never 1"         "$(idof prom /projects/demo/tasks/task-004-d.md)" "$((new + 1))"

echo "== the map: --out, a lost map, a failed write =="
before="$(cat "$M")"
cp "$R/$AB_AWAITING" "$TMP/preview.md"; task "$R" task-005-e "Preview" draft '"x"' ''
bash "$SH" --instance "$R" --out "$TMP/preview.md" >/dev/null 2>&1
ok "a render to another --out leaves the map untouched" "$([ "$(cat "$M")" = "$before" ] && echo same || echo moved)" same
ok "…and shows no id it did not store"                  "$(grep -c ' #[0-9]* — ' "$TMP/preview.md" | tr -d ' ')" 0
rm "$R/projects/demo/tasks/task-005-e.md"; rr
top="$(idof prom /projects/demo/tasks/task-004-d.md)"
rm -rf "$R/$AB_ROW_IDS"; task "$R" task-006-f "Lost" draft '"x"' ''; rr
ok "a lost map is seeded from the largest id on the page" "$(awk -F'\t' '$1 ~ /^[0-9]+$/ && $1 + 0 <= '"$top"'' "$M" | wc -l | tr -d ' ')" 0
page="$(cat "$R/$AB_AWAITING")"; task "$R" task-007-g "Blocked write" draft '"x"' ''
chmod 555 "$R/$AB_ROW_IDS"; rr; rc=$?; chmod 755 "$R/$AB_ROW_IDS"
ok "a failed map write is exit 3"                       "$rc" 3
ok "…and AWAITING.md is left unwritten"                 "$([ "$(cat "$R/$AB_AWAITING")" = "$page" ] && echo same || echo written)" same
mkdir "$R/$AB_ROW_IDS/lock"; touch -t 202001010000 "$R/$AB_ROW_IDS/lock"; rr
ok "a stale lock (over a minute old) is broken"         "$(grep -c 'Blocked write' "$R/$AB_AWAITING" | tr -d ' ')/$([ -d "$R/$AB_ROW_IDS/lock" ] && echo held || echo free)" 1/free

echo "== every parser reads a row that carries an id (D30) =="
. "$REPO/plugin/scripts/counts.sh"
I="$TMP/idparse"; inst "$I"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$I/projects/demo/project.md"
printf '## 🔴 Awaiting you (3)\n* 👀 **review** #4 — [Demo](/projects/demo/project.md) · D1: a (recommended: ok)\n* 👀 **review** #5 — [Demo](/projects/demo/project.md) · D2: b (recommended: ok)\n* ✅ **prom** #9 — [T](/projects/demo/tasks/t.md) · refined & clean\n\nAll items at once, with the recommendations: `ok 4 5; prom 9`\n' > "$I/$AB_AWAITING"
ok "ab_need_you: a run of id-carrying reviews counts once" "$(ab_need_you "$I")" 2
ok "ab_all_at_once: a line naming stored ids is kept"   "$(ab_all_at_once "$I")" 'ok 4 5; prom 9'
sed -i.bak 's/prom 9`/prom 3`/' "$I/$AB_AWAITING"
ok "…and a line naming an id no row has is dropped"     "$(ab_all_at_once "$I")" ''
ok "banner contract: every id row keeps the '* ' marker" "$(grep -c '^\* ' "$I/$AB_AWAITING" | tr -d ' ')" 3
C="$TMP/idcarry"; inst "$C"; : > "$C/$AB_AWAITING"
task "$C" task-001-a "Merge me" in-review '"x"' ''
bash "$SH" --instance "$C" --merge "$C/projects/demo/tasks/task-001-a.md=[r#7](https://example.com/7)" --trailer "$C/projects/demo/tasks/task-001-a.md=CI green" >/dev/null 2>&1
first="$(grep '^\* ' "$C/$AB_AWAITING")"
bash "$SH" --instance "$C" --carry >/dev/null 2>&1
ok "--carry round-trip: an id row comes back byte-identical" "$(grep '^\* ' "$C/$AB_AWAITING")" "$first"
ok "…and it did carry an id"                           "$(grep -c ' \*\*merge\*\* #1 — ' "$C/$AB_AWAITING" | tr -d ' ')" 1

echo
echo "== --carry keeps the tick's Last refreshed: and adds Updated: (session-friction/task-008) =="
K="$TMP/stamp"; inst "$K"; : > "$K/$AB_AWAITING"
task "$K" task-001-a "Stuck" blocked '"x"' ''
bash "$SH" --instance "$K" >/dev/null 2>&1
ok "a tick render writes Last refreshed: and no Updated:" "$(grep -cE '^Last refreshed: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\.$' "$K/$AB_AWAITING")|$(grep -c '^Updated:' "$K/$AB_AWAITING")" "1|0"
sed -i.bak 's/^Last refreshed: .*/Last refreshed: 2026-01-02T03:04:05Z./' "$K/$AB_AWAITING"
bash "$SH" --instance "$K" --carry >/dev/null 2>&1
ok "--carry keeps the tick's stamp"                    "$(grep '^Last refreshed:' "$K/$AB_AWAITING")" "Last refreshed: 2026-01-02T03:04:05Z."
ok "…and adds one Updated: line for its own write"     "$(grep -cE '^Updated: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\.$' "$K/$AB_AWAITING")" 1
bash "$SH" --instance "$K" --carry >/dev/null 2>&1
ok "a second --carry still keeps it, one Updated: line" "$(grep -c '^Last refreshed: 2026-01-02T03:04:05Z\.$' "$K/$AB_AWAITING")|$(grep -c '^Updated:' "$K/$AB_AWAITING")" "1|1"
bash "$SH" --instance "$K" >/dev/null 2>&1
ok "the next tick render restamps and drops Updated:"  "$(grep -c '^Last refreshed: 2026-01-02' "$K/$AB_AWAITING")|$(grep -c '^Updated:' "$K/$AB_AWAITING")" "0|0"
printf '# Awaiting you\n\nDerived. Set "awaiting": false in instance.config.json\nto turn the queue off. Last refreshed: never (no tick has run yet).\n\n## 🔴 Awaiting you (0)\n_None._\n' > "$K/$AB_AWAITING"
bash "$SH" --instance "$K" --carry >/dev/null 2>&1
ok "--carry over the seed page keeps never"            "$(grep '^Last refreshed:' "$K/$AB_AWAITING")|$(grep -c '^Updated:' "$K/$AB_AWAITING")" "Last refreshed: never.|1"

echo
echo "== a clean yolo build draft's promote row is marked yolo-clean, never promoted =="
. "$REPO/tests/tools/plugin-name.sh"
CO="$TMP/yolo-companion"; mkdir -p "$CO/companion" "$TMP/yolo-cfg/plugins" "$TMP/yolo-none"
printf '# fixture capability file\n' > "$CO/companion/AUTONOMY.md"
printf '{\n  "version": 2,\n  "plugins": {\n    "loopd-yolo@%s": [\n      { "scope": "user",\n        "installPath": "%s" }\n    ]\n  }\n}\n' \
  "$PMK" "$CO" > "$TMP/yolo-cfg/plugins/installed_plugins.json"
RAN='"2026-12-01T10:00:00Z · advisor: approach critique — no concerns"'
NOTRUN='"2026-12-01T10:00:00Z · advisor: approach critique — not run (error)"'
yfx() { # <dir> <autonomy> <facts: yes|no> <advisor_notes item>
  inst "$1"; : > "$1/$AB_AWAITING"
  printf -- '---\ntype: Project\ntitle: "Demo"\nkind: build\nautonomy: %s\ntarget_repo: o/r\nstatus: active\n---\n' "$2" \
    > "$1/projects/demo/project.md"
  { printf -- '---\ntype: Task\ntitle: "Yolo draft"\nkind: build\ntarget_repo: o/r\nstatus: draft\n'
    printf 'acceptance_criteria: [ "x" ]\nopen_questions: [ ]\nadvisor_notes: [ %s ]\n---\n\n# Context\n' "$4"
    [ "$3" = no ] || printf '\n## Verified facts (as of o/r@%s)\n\n- a.sh · exists\n' "$(printf 'a%.0s' $(seq 40))"
    printf '\n# Notes\n\n* 2026-12-01T09:00:00Z refine: drafted · trigger: none\n'; } > "$1/projects/demo/tasks/task-001-a.md"
  yhash "$1"
}
yhash() { printf -- '---\ntype: Design\ninputs_hash: %s\n---\n' "$(bash "$REPO/plugin/scripts/design-inputs.sh" "$1/projects/demo")" \
    > "$1/projects/demo/design.md"; }
yrow() { # <dir> <config dir>
  CLAUDE_CONFIG_DIR="$2" bash "$SH" --instance "$1" >/dev/null 2>&1
  grep '\*\*prom\*\*.*\[Yolo draft\]' "$1/$AB_AWAITING" | sed 's/.*) · //'; }
Y="$TMP/y1"; yfx "$Y" yolo yes "$RAN"; sed 's/"Yolo draft"/"Other draft"/' "$Y/projects/demo/tasks/task-001-a.md" > "$Y/projects/demo/tasks/task-002-b.md"; yhash "$Y"
ok "yolo + companion: the prom row is marked yolo-clean" "$(yrow "$Y" "$TMP/yolo-cfg")" "yolo-clean · refined & clean · [design](/projects/demo/design.md)"
ok "…its prom token stays in the all-at-once line"        "$(has_tok "$TMP/y1/$AB_AWAITING" prom 'Yolo draft')" in
ok "…and the task stays draft"                            "$(grep -c '^status: draft$' "$Y/projects/demo/tasks/task-001-a.md")" 1
Y="$TMP/y2"; yfx "$Y" yolo yes "$RAN"
ok "yolo without the companion: a plain row"              "$(yrow "$Y" "$TMP/yolo-none")" "refined & clean · [design](/projects/demo/design.md)"
Y="$TMP/y3"; yfx "$Y" gated yes "$RAN"
ok "gated, companion installed: a plain row"              "$(yrow "$Y" "$TMP/yolo-cfg")" "refined & clean · [design](/projects/demo/design.md)"
Y="$TMP/y4"; yfx "$Y" yolo no "$RAN"
ok "yolo with unverified facts: unverified, not yolo-clean" "$(yrow "$Y" "$TMP/yolo-cfg")" "unverified · refined & clean · [design](/projects/demo/design.md)"
Y="$TMP/y5"; yfx "$Y" yolo yes "$NOTRUN"
ok "yolo with only a not-run receipt: a plain row"         "$(yrow "$Y" "$TMP/yolo-cfg")" "refined & clean · [design](/projects/demo/design.md)"
Y="$TMP/y6"; yfx "$Y" yolo yes "$RAN"; printf '* 2026-12-01T11:00:00Z refine: more · trigger: heavily-inferred\n' >> "$Y/projects/demo/tasks/task-001-a.md"
ok "yolo with well-specified.sh exit 1: a plain row"       "$(yrow "$Y" "$TMP/yolo-cfg")" "refined & clean · [design](/projects/demo/design.md)"

echo
echo "== one review row per gate-file PR the tick merged, until an update installs it =="
GF="$TMP/gate-merges"; inst "$GF"; : > "$GF/$AB_AWAITING"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\ndecisions:\n  - "D1: no cache"\n---\n' > "$GF/projects/demo/project.md"
GVER="$(head -n1 "$REPO/plugin/VERSION")"; GH40=0123456789abcdef0123456789abcdef01234567
gmark() { # <pr> <version> [<class>]
  mkdir -p "$GF/$AB_GATE_MERGES"
  printf 'https://github.com/demo/app/pull/%s\t%s\t%s\t%s\n' "$1" "$GH40" "$2" "${3:-spend}" > "$GF/$AB_GATE_MERGES/demo_app_$1"
}
grows() { bash "$SH" --instance "$GF" >/dev/null 2>&1; grep -c 'the loop merged this gate-file PR' "$GF/$AB_AWAITING"; }
ok "no mark ⇒ no row" "$(grows)" 0
gmark 7 "$GVER"; gmark 8 "$GVER"
ok "two PRs merged under the running version ⇒ two rows" "$(grows)" 2
ok "the row links the PR, names the head and its class, and says what to do" \
   "$(grep -cF '— [app#7](https://github.com/demo/app/pull/7) · the loop merged this gate-file PR at 0123456, touches spend (recommended: read it before `/loopd:update` installs it)' "$GF/$AB_AWAITING")" 1
ok "…as a review row" "$(grep -c '^\* 👀 \*\*review\*\* #[0-9]* — \[app#[78]\]' "$GF/$AB_AWAITING")" 2
GBLOCK="$(bash "$REPO/plugin/scripts/needs-you-block.sh" --instance "$GF" --rows-only 2>/dev/null)"
ok "…that takes no reply token, while the D<n> row keeps its ok" \
   "$(grep -c 'gate-file PR.*`ok [0-9]*`$' <<<"$GBLOCK")/$(grep -c 'D1: no cache.*`ok [0-9]*`$' <<<"$GBLOCK")" "0/1"
gmark 9 "$GVER" -
ok "a non-critical merge (class -) ⇒ no row, while the critical ones keep theirs" "$(grows):$(grep -c 'pull/9)' "$GF/$AB_AWAITING")" "2:0"
gmark 9 "$GVER" secrets-auth-gates,spend
ok "a critical merge names every class it touches" "$(grows):$(grep -c 'pull/9) · .*, touches secrets-auth-gates, spend (' "$GF/$AB_AWAITING")" "3:1"
rm -f "$GF/$AB_GATE_MERGES/demo_app_9"
gmark 8 0.0.1
ok "a mark an earlier version wrote ⇒ its row is gone" "$(grows)" 1
printf 'not-a-url\t%s\t%s\n' "$GH40" "$GVER" > "$GF/$AB_GATE_MERGES/junk"
ok "a mark that names no pull request renders nothing" "$(grows)" 1

echo
echo "== a folded merge row's notes and command still reach AWAITING.json, from the row text =="
FJ="$TMP/foldjson"; inst "$FJ"; : > "$FJ/$AB_AWAITING"
task "$FJ" task-001-a "Warned" in-review '"x"' ''; task "$FJ" task-002-b "Cleared" in-review '"x"' ''
AWAITING_GH_READ=on PATH="$TMP/notegh:$PATH" bash "$SH" --instance "$FJ" \
  --merge "$FJ/projects/demo/tasks/task-001-a.md=[r#1](https://github.com/o/r/pull/1) · head $NH" \
  --merge "$FJ/projects/demo/tasks/task-002-b.md=[r#2](https://github.com/o/r/pull/2) · head $NH" \
  --note "$FJ/projects/demo/tasks/task-001-a.md=##mq2 deploy.yml" --note "$FJ/projects/demo/tasks/task-001-a.md=criteria: 1 ✗" \
  --note "$FJ/projects/demo/tasks/task-002-b.md=criteria: 2 ✗" --note "$FJ/projects/demo/tasks/task-002-b.md=dependent PR r#3 will be retargeted" >/dev/null 2>&1
fjrow() { python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); r = [r for r in d["rows"] if sys.argv[2] in r["text"]][0]
print("%s|%s" % (r.get("command", "<none>")[:14], r.get("note", "<none>").replace("\n", "/")))' "$FJ/${AB_AWAITING%.md}.json" "$1" 2>&1; }
ok "the JSON is written, its rendered folded: no note line, two markers" \
   "$(python3 -c 'import json, sys; r = json.load(open(sys.argv[1], encoding="utf-8"))["rendered"]; print(r.count("\n  > "), r.count("⚠ 2 warnings"))' "$FJ/${AB_AWAITING%.md}.json" 2>&1)" "0 2"
ok "…the warned row: both notes, no command" "$(fjrow Warned)" "<none>|  > warning: concurrency unknown: deploy.yml/  > criteria: 1 ✗"
ok "…the cleared row: its command and both notes" "$(fjrow Cleared)" "\`gh pr merge 2|  > criteria: 2 ✗/  > dependent PR r#3 will be retargeted"

echo
echo "== a hand-off goes to the main session first: hidden until tried, owner-facing with its step (loopd-core task-062) =="
HO="$TMP/handoff-first"; inst "$HO"; : > "$HO/$AB_AWAITING"; HID=22222222-ccccdddd
HT="$HO/projects/demo/tasks/task-001-h.md"
task "$HO" task-001-h "Handed" in-progress '"x"' "\"Q1: do: finish the agent's hand-off $HID — its jobs are in AWAITING.md; answer done, or with what its next round should know\""
mkdir -p "$HO/$AB_HANDOFFS"; printf 'run one idle pass and confirm the ledger line\n' > "$HO/$AB_HANDOFFS/$HID.txt"
hblock() { bash "$REPO/plugin/scripts/needs-you-block.sh" --instance "$HO" 2>/dev/null; }
hcount() { (. "$REPO/plugin/scripts/bundle-paths.sh"; . "$REPO/plugin/scripts/counts.sh"; ab_need_you "$HO"); }
bash "$SH" --instance "$HO" >/dev/null 2>&1
ok "untried: under ## Hidden, its prefix naming the id and Q1" "$(sed -n '/^## Hidden (1)$/,$p' "$HO/$AB_AWAITING" | grep -c "untried hand-off $HID Q1 · ")" 1
ok "…absent from needs-you-block.sh and the count" "$(hblock | grep -c 'idle pass'):$(hcount)" "0:0"
RP="$(bash "$REPO/plugin/scripts/tick-reap.sh" --instance "$HO" --brief 2>/dev/null)"
ok "the first --brief pass prints one try: line for it" "$RP" "try: projects/demo/tasks/task-001-h.md Q1 $HID"
ok "…a pass without --brief counts nothing" "$(bash "$REPO/plugin/scripts/tick-reap.sh" --instance "$HO" --quiet >/dev/null 2>&1; grep -c . "$HO/$AB_HANDOFFS/$HID.passes")" 1
bash "$REPO/plugin/scripts/session-handoff.sh" --human-only "$HT" "$HID" --step 'https://example.com/runs/1' --report 'the run conclusion' >/dev/null 2>&1
ok "--human-only refuses a URL with no Claude in Chrome prompt" "$(bash "$REPO/plugin/scripts/session-handoff.sh" --human-only "$HT" "$HID" --step 'https://example.com/runs/1' --report 'x' >/dev/null 2>&1; echo $?):$([ -e "$HO/$AB_HANDOFFS/$HID" ] && echo marked || echo none)" "2:none"
ok "…and a step with no report back" "$(bash "$REPO/plugin/scripts/session-handoff.sh" --human-only "$HT" "$HID" --step 'git -C . push' >/dev/null 2>&1; echo $?)" 2
bash "$REPO/plugin/scripts/session-handoff.sh" --human-only "$HT" "$HID" --step 'https://example.com/runs/1' \
  --chrome 'Open the run and read its conclusion' --report 'the run conclusion' >/dev/null 2>&1
HB="$(hblock)"
ok "human-only: the row shows, counted, with the URL on its command line" "$(grep -c '^- #[0-9]* 👉 \*\*do\*\* .*idle pass.*Recommend: run the step below — then report back' <<<"$HB"):$(grep -A1 'idle pass' <<<"$HB" | sed -n 2p):$(hcount)" "1:https://example.com/runs/1:1"
ok "…the Chrome prompt and report back: as notes" "$(grep -c '^  > Claude in Chrome prompt: Open the run' <<<"$HB"):$(grep -c '^  > report back: the run conclusion' <<<"$HB")" "1:1"
ok "…and AWAITING.json carries the URL as the row's command" "$(python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8")); print([r.get("command") for r in d["rows"] if r["verb"] == "do"])' "$HO/.loopd/AWAITING.json" 2>/dev/null)" "['https://example.com/runs/1']"
rm -f "$HO/$AB_HANDOFFS/$HID"; bash "$SH" --instance "$HO" >/dev/null 2>&1
bash "$REPO/plugin/scripts/tick-reap.sh" --instance "$HO" --brief >/dev/null 2>&1
ok "untried past two passes: it shows to the owner, no second try: line" "$(hblock | grep -c 'idle pass'):$(grep -c . "$HO/$AB_HANDOFFS/$HID.passes"):$(bash "$REPO/plugin/scripts/tick-reap.sh" --instance "$HO" --brief 2>/dev/null | grep -c '^try:')" "1:2:0"
rm -f "$HO/$AB_HANDOFFS/$HID.passes"; printf 'filed by --busy\n' >> "$HO/$AB_HANDOFFS/$HID.txt"; bash "$SH" --instance "$HO" >/dev/null 2>&1
ok "a filed by line inside the hand-off's own text is data: still hidden" "$(hblock | grep -c 'idle pass')" 0
printf 'filed by --busy\n' > "$HO/$AB_HANDOFFS/$HID.by"; bash "$SH" --instance "$HO" >/dev/null 2>&1
ok "a --busy hand-off (its .by mark) goes straight to the owner" "$(hblock | grep -c 'idle pass')" 1
OUTC="$(bash "$REPO/plugin/scripts/session-handoff.sh" --close "$HT" "$HID" --evidence-text 'ledger line at 2026-12-15T10:00:00Z' 2>&1)"
ok "--close: answered as a record with no by, and the row gone" "$OUTC:$(grep -c "^  - \"[^\"]*Q1: do: finish the agent's hand-off $HID .* --- closed on evidence (main session): ledger line at" "$HT"):$(grep -c ' by [a-z]' "$HT"):$(hblock | grep -c 'idle pass')" "closed $HID Q1:1:0:0"

HN="$TMP/handoff-other-clone"; inst "$HN"; : > "$HN/$AB_AWAITING"; NID=33333333-eeeeffff
task "$HN" task-001-h "Handed" in-progress '"x"' "\"Q1: do: finish the agent's hand-off $NID — its jobs are in AWAITING.md; answer done, or with what its next round should know\""
rm -rf "$HN/$AB_HANDOFFS"; bash "$SH" --instance "$HN" >/dev/null 2>&1
nreap() { bash "$REPO/plugin/scripts/tick-reap.sh" --instance "$HN" --brief 2>/dev/null | grep -c '^try:'; }
ok "a clone with no hand-off store: the row starts hidden" "$(sed -n '/^## Hidden (1)$/,$p' "$HN/$AB_AWAITING" | grep -c "untried hand-off $NID Q1 · ")" 1
ok "…the first pass prints try: and creates the store to count it" "$(nreap):$(grep -c . "$HN/$AB_HANDOFFS/$NID.passes" 2>/dev/null):$(cat "$HN/$AB_HANDOFFS/.gitignore" 2>/dev/null)" "1:1:*"
nreap >/dev/null
ok "…and the second pass makes it owner-facing there too" "$(grep -c "untried hand-off $NID" "$HN/$AB_AWAITING"):$(. "$REPO/plugin/scripts/bundle-paths.sh"; . "$REPO/plugin/scripts/counts.sh"; ab_need_you "$HN")" "0:1"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
