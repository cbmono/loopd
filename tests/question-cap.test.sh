#!/usr/bin/env bash
#
# question-cap.test.sh — plugin/scripts/question-cap.sh against fixture task docs: at most 3
# open `advisor:` entries per task, the rest marked ` · deferred` and raised next round with
# the marker stripped (yolo-default.sh then takes a none one), and a duplicate concern merged
# ` · merged: Q<n>` into a question of equal or stricter class on the same task only.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
QC="$S/question-cap.sh"
FOLD="$S/fold-answers.sh"
YD="$S/yolo-default.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$S/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/question-cap.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/config"
mkdir -p "$CLAUDE_CONFIG_DIR"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-70s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/bundle"; P="$B/projects/demo"; T="$P/tasks/task-001-cache.md"; T2="$P/tasks/task-002-queue.md"
mkdir -p "$P/tasks" "$B/$AB_DIR"
printf '{}\n' > "$B/instance.config.json"
cp "$REPO/plugin-yolo/companion/AUTONOMY.md" "$B/AUTONOMY.md"
: > "$B/$AB_LOCK"
printf -- '---\ntype: Project\nkind: build\nstatus: active\nautonomy: yolo\n---\n' > "$P/project.md"

doc() { # <file> <open_questions block> <answered block> <advisor_notes lines>...
  local f="$1" oq="$2" aq="$3"; shift 3
  { printf -- '---\ntype: Task\nstatus: draft\nacceptance_criteria: [ "x" ]\nopen_questions:%b\n' "$oq"
    [ -z "$aq" ] || printf 'answered_questions:%b\n' "$aq"
    printf 'advisor_notes:\n'
    for n; do printf '  - "%s"\n' "$(printf '%s' "$n" | sed 's/\\/\\\\/g; s/"/\\"/g')"; done
    printf -- '---\n\n# Context\n\nx\n\n## Question details\n\n# Notes\n\n* 2026-12-01T11:00:00Z triage: x\n'; } > "$f"
}
notes() { bash "$FOLD" --list "$1" advisor_notes; }
concerns() { notes "$1" | grep -v 'approach critique —'; }
cap() { local a=(); while IFS= read -r l; do a+=("$l"); done < <(concerns "$1" | grep -v ' · merged: '); bash "$QC" "$1" ${a[@]+"${a[@]}"}; }
yd() { local o; o="$(bash "$YD" "$@" 2>&1)"; printf '%s\n' "${o%%$'\n'*}"; }
verbs() { cut -d' ' -f1-2 <<<"$1" | tr '\n' ' ' | sed 's/ $//'; }

R='2026-12-01T10:00:00Z · advisor: approach critique — no concerns'
C1='2026-12-01T10:00:01Z · does the cache survive a restart? [class: gate]'
C2='2026-12-01T10:00:02Z · is the TTL configurable? [class: none]'
C3='2026-12-01T10:00:03Z · who owns the "eviction" policy? [class: ask-human]'
C4='2026-12-01T10:00:04Z · does the key include the tenant? [class: none]'
C5='2026-12-01T10:00:05Z · is a cold start budgeted? [class: spend]'

echo "== AC1: five concerns (gate, none, ask-human, none, spend; autonomy yolo) — 3 raised, 2 deferred =="
doc "$T" ' [ ]' '' "$R" "$C1" "$C2" "$C3" "$C4" "$C5"
out="$(bash "$QC" "$T" "$C5" "$C4" "$C3" "$C2" "$C1")"; rc=$?
ok "exit 0" "$rc" 0
ok "taken in advisor_notes order, not argument order" "$(verbs "$out")" "raise Q1 raise Q2 raise Q3 defer ${C4%% *} defer ${C5%% *}"
ok "the 4th and 5th are marked deferred" "$(notes "$T" | grep -c ' · deferred$')" 2
ok "…on their own lines" "$(notes "$T" | grep -F ' · deferred' | cut -c1-20 | tr '\n' ' ')" "${C4:0:20} ${C5:0:20} "
ok "none dropped: 5 concerns and the receipt stay" "$(notes "$T" | grep -c .)" 6
ok "open_questions untouched" "$(bash "$FOLD" --list "$T" open_questions | grep -c .)" 0
ok "a raise prints the line to copy, unmarked" "$(sed -n 2p <<<"$out")" "raise Q2 $C2"
sum="$(cksum < "$T")"; bash "$QC" "$T" "$C1" >/dev/null
ok "a call that changes no marker writes nothing" "$(cksum < "$T")" "$sum"

echo "== the cap counts open advisor: entries (project concerns fill the slots first) =="
doc "$T" '\n  - "Q1: advisor: task-001: a project concern? [class: gate]"\n  - "Q2: advisor: another? [class: spend]"\n  - "Q3: a refine question?"' '' "$R" "$C1" "$C2"
out="$(cap "$T")"
ok "two open advisor: entries leave one slot; the PM's own question is not counted" "$(verbs "$out")" "raise Q4 defer ${C2%% *}"
doc "$T" '\n  - "Q1: advisor: a? [class: gate] --- yes"\n  - "Q2: advisor: b? [class: gate]"' '' "$R" "$C1" "$C2" "$C3"
ok "an answered-but-unfolded entry is not open" "$(verbs "$(cap "$T")")" "raise Q3 raise Q4 defer ${C3%% *}"

echo "== AC2: the next round raises the deferred ones and strips the marker =="
doc "$T" '\n  - "Q1: advisor: x? [class: gate]"\n  - "Q2: advisor: y? [class: gate]"\n  - "Q3: advisor: z? [class: gate]"' '' "$R" "$C4" "$C5"
out="$(cap "$T")"
ok "with 3 open, both defer" "$(verbs "$out")" "defer ${C4%% *} defer ${C5%% *}"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z by alice · Q1: advisor: x? [class: gate] --- a"\n  - "2026-12-02T09:00:00Z by alice · Q2: advisor: y? [class: gate] --- b"\n  - "2026-12-02T09:00:00Z by alice · Q3: advisor: z? [class: gate] --- c"' \
  "$R" "$C4 · deferred" "$C5 · deferred"
out="$(cap "$T")"
ok "once answered, round 2 raises both, numbered after the answered" "$(verbs "$out")" "raise Q4 raise Q5"
ok "…and strips every marker" "$(notes "$T" | grep -c ' · deferred')" 0
ok "…leaving the critic's line verbatim" "$(notes "$T" | grep -cxF "$C4")" 1

echo "== D31: a once-deferred none concern, raised, is still taken by yolo-default.sh =="
E="Q4: advisor: ${C4#* · }"
python3 - "$T" "$E" <<'PY'
import sys
p, e = sys.argv[1:3]
s = open(p, encoding="utf-8").read()
s = s.replace("open_questions: [ ]", 'open_questions:\n  - "%s"' % e, 1)
s = s.replace("## Question details\n", "## Question details\n\n### Q4\nRecommendation: yes\nOptions:\n1. yes\n2. no\n", 1)
open(p, "w", encoding="utf-8").write(s)
PY
ok "yolo-default.sh prints auto" "$(yd "$T" "$E")" "auto yes"
doc "$T" "\n  - \"$E\"" '' "$R" "$C4 · deferred"
python3 - "$T" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(s.replace("## Question details\n", "## Question details\n\n### Q4\nRecommendation: yes\n", 1))
PY
ok "…but a leftover marker makes it escalate untagged" "$(yd "$T" "$E")" "escalate untagged"

echo "== AC3: duplicates merge into one question, class-preserving, same task only =="
D='2026-12-01T10:00:0%sZ · Does the cache survive a restart?  [class: gate]'
doc "$T" ' [ ]' '' "$R" "$(printf "$D" 1)" "$(printf "$D" 2)" "$(printf "$D" 3)"
out="$(cap "$T")"
ok "three equal concerns yield one question" "$(verbs "$out")" "raise Q1 merge Q1 merge Q1"
ok "…the two duplicates keep their lines, marked" "$(notes "$T" | grep -c ' · merged: Q1$')" 2
ok "a merged line is not raised again" "$(verbs "$(bash "$QC" "$T" "$(printf "$D" 2) · merged: Q1")")" "merge Q1"
doc "$T" '\n  - "Q7: advisor: BLOCKER does the cache survive a restart? [class: gate]"' '' "$R" "$C1"
ok "an equal concern merges into an open entry (BLOCKER head stripped)" "$(verbs "$(cap "$T")")" "merge Q7"
ok "…marked on its advisor_notes line" "$(notes "$T" | grep -cxF "$C1 · merged: Q7")" 1
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart? [class: none]"' '' "$R" "$C1"
ok "a gate concern never merges into a none entry" "$(verbs "$(cap "$T")")" "raise Q8"
doc "$T" '\n  - "Q7: advisor: is the TTL configurable? [class: gate]"' '' "$R" "$C2"
ok "a none concern merges into a gate entry" "$(verbs "$(cap "$T")")" "merge Q7"
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart? [class: spend]"' '' "$R" "$C1"
ok "gate into spend: no class order beyond none, no merge" "$(verbs "$(cap "$T")")" "raise Q8"
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart?"' '' "$R" "$C1"
ok "an untagged entry is never a merge target" "$(verbs "$(cap "$T")")" "raise Q8"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z · Q2: advisor: is the TTL configurable? [class: none] --- yolo default: D1"' "$R" "$C2"
ok "a none concern merges into a no-by (loop) answer" "$(verbs "$(cap "$T")")" "merge Q2"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z · Q2: advisor: does the cache survive a restart? [class: gate] --- cleared"' "$R" "$C1"
ok "…a gate one does not" "$(verbs "$(cap "$T")")" "raise Q3"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z by alice · Q2: advisor: does the cache survive a restart? [class: gate] --- yes"' "$R" "$C1"
ok "a gate concern merges into a human-answered gate entry" "$(verbs "$(cap "$T")")" "merge Q2"

doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z by <unknown> · Q2: advisor: does the cache survive a restart? [class: gate] --- yes"' "$R" "$C1"
ok "…but not into an unattributed one" "$(verbs "$(cap "$T")")" "raise Q3"
doc "$T" '\n  - "Q1: advisor: a? [class: gate]"\n  - "Q2: advisor: b? [class: gate]"\n  - "Q3: advisor: c? [class: gate]"' '' "$R" "$C1"
chmod 640 "$T"; bash "$QC" "$T" "$C1" >/dev/null
ok "a rewrite keeps the file mode" "$(ls -l "$T" | cut -c1-10) $(notes "$T" | grep -c ' · deferred$')" "-rw-r----- 1"

echo "== AC3: the cited file:line set =="
K1='2026-12-01T10:00:01Z · does untriaged() see it (tick-delta.sh :919-929, step-2.md:288)? [class: gate]'
doc "$T" '\n  - "Q4: advisor: is the high-water mark wrong at step-2.md :288 and tick-delta.sh:919-929? [class: gate]"' '' "$R" "$K1"
ok "different text, equal non-empty cite set: merged" "$(verbs "$(cap "$T")")" "merge Q4"
doc "$T" '\n  - "Q4: advisor: is the high-water mark wrong at tick-delta.sh :919? [class: gate]"' '' "$R" "$K1"
ok "a different cite set: raised" "$(verbs "$(cap "$T")")" "raise Q5"
doc "$T" '\n  - "Q4: advisor: is anything else wrong? [class: gate]"' '' "$R" "$C1"
ok "two empty cite sets are not equal" "$(verbs "$(cap "$T")")" "raise Q5"

P1='2026-12-01T10:00:01Z · is the admin guard checked (src/routes/admin/+page.svelte:20)? [class: gate]'
doc "$T" '\n  - "Q4: advisor: is the users guard checked (src/routes/users/+page.svelte:20)? [class: gate]"' '' "$R" "$P1"
ok "two paths sharing a basename are different cites" "$(verbs "$(cap "$T")")" "raise Q5"
doc "$T" '\n  - "Q4: advisor: does the guard run at src/routes/admin/+page.svelte :20? [class: gate]"' '' "$R" "$P1"
ok "…and the full path still merges" "$(verbs "$(cap "$T")")" "merge Q4"

echo "== never across tasks =="
doc "$T2" '\n  - "Q1: advisor: does the cache survive a restart? [class: gate]"' '' "$R"
doc "$T" ' [ ]' '' "$R" "$C1"
ok "a sibling's equal question is not a target" "$(verbs "$(cap "$T")")" "raise Q1"

echo "== refusals =="
bash "$QC" "$T" "$C2" >/dev/null 2>&1; ok "an entry not in advisor_notes: exit 2" "$?" 2
bash "$QC" "$T" "$R" >/dev/null 2>&1; ok "a critique receipt: exit 2" "$?" 2
bash "$QC" "$T" >/dev/null 2>&1; ok "no entry: exit 2" "$?" 2
{ printf -- '---\ntype: Task\nopen_questions: [ ]\nadvisor_notes: [ "%s", "%s" ]\nanswered_questions: [ ]\n---\n' "$R" "$C1"; } > "$T"
for i in 1 2 3; do printf '  - "Q%s: advisor: q%s? [class: gate]"\n' "$i" "$i"; done > "$TMP/oq"
sed -i.bak "s/^open_questions: \[ \]/open_questions:/" "$T" && sed -i.bak "/^open_questions:/r $TMP/oq" "$T" && rm -f "$T.bak"
out="$(bash "$QC" "$T" "$C1")"
ok "a flow list is rewritten as a block and round-trips" "$(notes "$T" | sed -n 2p)" "$C1 · deferred"
ok "…every other key unchanged" "$(bash "$FOLD" --list "$T" open_questions | grep -c .)/$(grep -c '^answered_questions: \[ \]$' "$T")" "3/1"

echo "== a write that lands while it reads is never overwritten =="
mkdir -p "$TMP/race/lib"; cp "$S/question-cap.sh" "$TMP/race/"; cp "$S/lib/critique-receipt.sh" "$TMP/race/lib/"
cat > "$TMP/race/fold-answers.sh" <<SH
case "\$2" in */.question-cap.*) [ -e "$TMP/race/done" ] || { : > "$TMP/race/done"; printf '\\n* an answer written meanwhile\\n' >> "$T"; } ;; esac
exec bash "$FOLD" "\$@"
SH
doc "$T" '\n  - "Q1: advisor: a? [class: gate]"\n  - "Q2: advisor: b? [class: gate]"\n  - "Q3: advisor: c? [class: gate]"' '' "$R" "$C1"
bash "$TMP/race/question-cap.sh" "$T" "$C1" >/dev/null 2>&1; rc=$?
ok "exit 3, nothing written" "$rc $(notes "$T" | grep -c ' · deferred') $(grep -c 'written meanwhile' "$T")" "3 0 1"
ok "…and no stage file is left" "$(find "$P/tasks" -name '.question-cap.*' | grep -c .)" 0

echo "== wiring =="
ok "step 2 names question-cap.sh in the triage rule" "$(grep -c 'scripts/question-cap.sh <task-doc>' "$REPO/plugin/tick-steps/step-2-refine-drafts.md" | awk '$1>0{print "yes"}')" yes
ok "script-classes.txt classes it writing" "$(grep -c '^question-cap.sh writing ' "$REPO/plugin/data/script-classes.txt")" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
