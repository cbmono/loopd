#!/usr/bin/env bash
#
# question-dedupe.test.sh — plugin/scripts/question-dedupe.sh against fixture task docs: a
# concern equal to a question on the same task (normalised text or cited file:line set) is
# marked ` · merged: Q<n>` when the class allows it; every other concern is raised, with no cap.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
QC="$S/question-dedupe.sh"
FOLD="$S/fold-answers.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$S/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/question-dedupe.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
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
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$P/project.md"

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
dedupe() { local a=(); while IFS= read -r l; do a+=("$l"); done < <(concerns "$1" | grep -v ' · merged: '); bash "$QC" "$1" ${a[@]+"${a[@]}"}; }
verbs() { cut -d' ' -f1-2 <<<"$1" | tr '\n' ' ' | sed 's/ $//'; }

R='2026-12-01T10:00:00Z · advisor: approach critique — no concerns'
C1='2026-12-01T10:00:01Z · does the cache survive a restart? [class: gate]'
C2='2026-12-01T10:00:02Z · is the TTL configurable? [class: none]'
C3='2026-12-01T10:00:03Z · who owns the "eviction" policy? [class: ask-human]'
C4='2026-12-01T10:00:04Z · does the key include the tenant? [class: none]'
C5='2026-12-01T10:00:05Z · is a cold start budgeted? [class: spend]'

echo "== no cap: five distinct concerns are all raised, in advisor_notes order =="
doc "$T" '\n  - "Q1: advisor: a? [class: gate]"\n  - "Q2: advisor: b? [class: gate]"\n  - "Q3: advisor: c? [class: gate]"' '' "$R" "$C1" "$C2" "$C3" "$C4" "$C5"
sum="$(cksum < "$T")"
out="$(bash "$QC" "$T" "$C5" "$C4" "$C3" "$C2" "$C1")"; rc=$?
ok "exit 0" "$rc" 0
ok "raised Q4-Q8 despite 3 open, in advisor_notes order" "$(verbs "$out")" "raise Q4 raise Q5 raise Q6 raise Q7 raise Q8"
ok "a raise prints the critic's line to copy" "$(sed -n 2p <<<"$out")" "raise Q5 $C2"
ok "nothing merged, nothing written" "$(cksum < "$T")" "$sum"

echo "== AC3: duplicates merge into one question, class-preserving, same task only =="
D='2026-12-01T10:00:0%sZ · Does the cache survive a restart?  [class: gate]'
doc "$T" ' [ ]' '' "$R" "$(printf "$D" 1)" "$(printf "$D" 2)" "$(printf "$D" 3)"
out="$(dedupe "$T")"
ok "three equal concerns yield one question" "$(verbs "$out")" "raise Q1 merge Q1 merge Q1"
ok "…the two duplicates keep their lines, marked" "$(notes "$T" | grep -c ' · merged: Q1$')" 2
ok "a merged line is not raised again" "$(verbs "$(bash "$QC" "$T" "$(printf "$D" 2) · merged: Q1")")" "merge Q1"
doc "$T" '\n  - "Q7: advisor: BLOCKER does the cache survive a restart? [class: gate]"' '' "$R" "$C1"
ok "an equal concern merges into an open entry (BLOCKER head stripped)" "$(verbs "$(dedupe "$T")")" "merge Q7"
ok "…marked on its advisor_notes line" "$(notes "$T" | grep -cxF "$C1 · merged: Q7")" 1
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart? [class: none]"' '' "$R" "$C1"
ok "a gate concern never merges into a none entry" "$(verbs "$(dedupe "$T")")" "raise Q8"
doc "$T" '\n  - "Q7: advisor: is the TTL configurable? [class: gate]"' '' "$R" "$C2"
ok "a none concern merges into a gate entry" "$(verbs "$(dedupe "$T")")" "merge Q7"
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart? [class: spend]"' '' "$R" "$C1"
ok "gate into spend: no class order beyond none, no merge" "$(verbs "$(dedupe "$T")")" "raise Q8"
doc "$T" '\n  - "Q7: advisor: does the cache survive a restart?"' '' "$R" "$C1"
ok "an untagged entry is never a merge target" "$(verbs "$(dedupe "$T")")" "raise Q8"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z · Q2: advisor: is the TTL configurable? [class: none] --- yolo default: D1"' "$R" "$C2"
ok "a none concern merges into a no-by (loop) answer" "$(verbs "$(dedupe "$T")")" "merge Q2"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z · Q2: advisor: does the cache survive a restart? [class: gate] --- cleared"' "$R" "$C1"
ok "…a gate one does not" "$(verbs "$(dedupe "$T")")" "raise Q3"
doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z by alice · Q2: advisor: does the cache survive a restart? [class: gate] --- yes"' "$R" "$C1"
ok "a gate concern merges into a human-answered gate entry" "$(verbs "$(dedupe "$T")")" "merge Q2"

doc "$T" ' [ ]' '\n  - "2026-12-02T09:00:00Z by <unknown> · Q2: advisor: does the cache survive a restart? [class: gate] --- yes"' "$R" "$C1"
ok "…but not into an unattributed one" "$(verbs "$(dedupe "$T")")" "raise Q3"
doc "$T" '\n  - "Q1: advisor: does the cache survive a restart? [class: gate]"' '' "$R" "$C1"
chmod 640 "$T"; bash "$QC" "$T" "$C1" >/dev/null
ok "a rewrite keeps the file mode" "$(ls -l "$T" | cut -c1-10) $(notes "$T" | grep -c ' · merged: Q1$')" "-rw-r----- 1"

echo "== AC3: the cited file:line set =="
K1='2026-12-01T10:00:01Z · does untriaged() see it (tick-delta.sh :919-929, step-2.md:288)? [class: gate]'
doc "$T" '\n  - "Q4: advisor: is the high-water mark wrong at step-2.md :288 and tick-delta.sh:919-929? [class: gate]"' '' "$R" "$K1"
ok "different text, equal non-empty cite set: merged" "$(verbs "$(dedupe "$T")")" "merge Q4"
doc "$T" '\n  - "Q4: advisor: is the high-water mark wrong at tick-delta.sh :919? [class: gate]"' '' "$R" "$K1"
ok "a different cite set: raised" "$(verbs "$(dedupe "$T")")" "raise Q5"
doc "$T" '\n  - "Q4: advisor: is anything else wrong? [class: gate]"' '' "$R" "$C1"
ok "two empty cite sets are not equal" "$(verbs "$(dedupe "$T")")" "raise Q5"

P1='2026-12-01T10:00:01Z · is the admin guard checked (src/routes/admin/+page.svelte:20)? [class: gate]'
doc "$T" '\n  - "Q4: advisor: is the users guard checked (src/routes/users/+page.svelte:20)? [class: gate]"' '' "$R" "$P1"
ok "two paths sharing a basename are different cites" "$(verbs "$(dedupe "$T")")" "raise Q5"
doc "$T" '\n  - "Q4: advisor: does the guard run at src/routes/admin/+page.svelte :20? [class: gate]"' '' "$R" "$P1"
ok "…and the full path still merges" "$(verbs "$(dedupe "$T")")" "merge Q4"

echo "== never across tasks =="
doc "$T2" '\n  - "Q1: advisor: does the cache survive a restart? [class: gate]"' '' "$R"
doc "$T" ' [ ]' '' "$R" "$C1"
ok "a sibling's equal question is not a target" "$(verbs "$(dedupe "$T")")" "raise Q1"

echo "== refusals =="
bash "$QC" "$T" "$C2" >/dev/null 2>&1; ok "an entry not in advisor_notes: exit 2" "$?" 2
bash "$QC" "$T" "$R" >/dev/null 2>&1; ok "a critique receipt: exit 2" "$?" 2
bash "$QC" "$T" >/dev/null 2>&1; ok "no entry: exit 2" "$?" 2
{ printf -- '---\ntype: Task\nopen_questions: [ ]\nadvisor_notes: [ "%s", "%s" ]\nanswered_questions: [ ]\n---\n' "$R" "$C1"; } > "$T"
{ printf '  - "Q1: advisor: does the cache survive a restart? [class: gate]"\n'
  for i in 2 3; do printf '  - "Q%s: advisor: q%s? [class: gate]"\n' "$i" "$i"; done; } > "$TMP/oq"
sed -i.bak "s/^open_questions: \[ \]/open_questions:/" "$T" && sed -i.bak "/^open_questions:/r $TMP/oq" "$T" && rm -f "$T.bak"
out="$(bash "$QC" "$T" "$C1")"
ok "a flow list is rewritten as a block and round-trips" "$(notes "$T" | sed -n 2p)" "$C1 · merged: Q1"
ok "…every other key unchanged" "$(bash "$FOLD" --list "$T" open_questions | grep -c .)/$(grep -c '^answered_questions: \[ \]$' "$T")" "3/1"

echo "== a write that lands while it reads is never overwritten =="
mkdir -p "$TMP/race/lib"; cp "$S/question-dedupe.sh" "$TMP/race/"; cp "$S/lib/critique-receipt.sh" "$TMP/race/lib/"
cat > "$TMP/race/fold-answers.sh" <<SH
case "\$2" in */.question-dedupe.*) [ -e "$TMP/race/done" ] || { : > "$TMP/race/done"; printf '\\n* an answer written meanwhile\\n' >> "$T"; } ;; esac
exec bash "$FOLD" "\$@"
SH
doc "$T" '\n  - "Q1: advisor: does the cache survive a restart? [class: gate]"' '' "$R" "$C1"
bash "$TMP/race/question-dedupe.sh" "$T" "$C1" >/dev/null 2>&1; rc=$?
ok "exit 3, nothing written" "$rc $(notes "$T" | grep -c ' · merged') $(grep -c 'written meanwhile' "$T")" "3 0 1"
ok "…and no stage file is left" "$(find "$P/tasks" -name '.question-dedupe.*' | grep -c .)" 0

echo "== wiring =="
ok "step 2 names question-dedupe.sh in the triage rule" "$(grep -c 'scripts/question-dedupe.sh <task-doc>' "$REPO/plugin/tick-steps/step-2-refine-drafts.md" | awk '$1>0{print "yes"}')" yes
ok "script-classes.txt classes it writing" "$(grep -c '^question-dedupe.sh writing ' "$REPO/plugin/data/script-classes.txt")" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
