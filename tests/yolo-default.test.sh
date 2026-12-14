#!/usr/bin/env bash
#
# yolo-default.test.sh — plugin/scripts/yolo-default.sh against a fixture bundle and the
# shipped companion AUTONOMY.md: which open questions the loop may take (`auto`) and which
# reach the owner (`escalate <reason>`) with and without the `takes-any-recommendation` line,
# the yoloKeepGuards opt-out, the D<n> record and the cleared entry --apply writes,
# plugin/scripts/qa-disagreement.sh filing no row for a fix round the mode takes,
# fold-answers.sh --add refusing a duplicate D<n> label, and tick-delta.sh check
# naming a cleared entry whose D<n> is not recorded. Fixtures under mktemp; no gh, no network.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
YD="$S/yolo-default.sh"
FOLD="$S/fold-answers.sh"
QD="$S/qa-disagreement.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$S/bundle-paths.sh"
# shellcheck source=../plugin/scripts/plugin-name.sh
. "$S/plugin-name.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/yolo-default.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/config"
mkdir -p "$CLAUDE_CONFIG_DIR"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-70s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.name=t \
  -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null \
  -c init.defaultBranch=main "$@"; }

B="$TMP/bundle"; P="$B/projects/demo"; T="$P/tasks/task-001-cache.md"; T2="$P/tasks/task-002-queue.md"
C='does the cache survive a restart?'
REC='yes — persist it to disk'
E="Q1: advisor: $C [class: none]"
N="2026-11-20T10:00:00Z · $C"
PMC="pre-mortem: $C"
SHA=0123456789abcdef0123456789abcdef01234567
SHIPPED="$REPO/plugin-yolo/companion/AUTONOMY.md"

commit() { GIT -C "$B" add -f instance.config.json projects >/dev/null 2>&1; GIT -C "$B" commit -q --allow-empty -m fixture; }
project() { # <autonomy line or empty> [decisions block] — committed: the mode is read at HEAD
  { printf -- '---\ntype: Project\nkind: build\nstatus: active\n'
    [ -z "$1" ] || printf '%s\n' "$1"
    printf '%b' "${2:-}"
    printf -- '---\n'; } > "$P/project.md"
  commit
}
task() { # <file> <open entry> <advisor_notes entry or empty> [recommendation]; STATUS: its status
  { printf -- '---\ntype: Task\nstatus: %s\nacceptance_criteria: [ "x" ]\nopen_questions:\n  - "%s"\n' "${STATUS:-draft}" "$2"
    [ -z "$3" ] || printf 'advisor_notes:\n  - "%s"\n' "$3"
    printf -- '---\n\n# Context\n\n## Question details\n\n'
    [ -z "${4-$REC}" ] || printf '### Q1\nRecommendation: %s\nOptions:\n1. %s\n2. no\n' "${4-$REC}" "${4-$REC}"
  } > "$1"
}
old_file() { grep -v '^takes-any-recommendation: ' "$SHIPPED"; }
fresh() { # a delegating bundle with a held lock and one taggable concern; OLD=1: a mode file without the D3 line
  rm -rf "${B:?}" "${CLAUDE_CONFIG_DIR:?}/plugins"; mkdir -p "$P/tasks" "$B/$AB_DIR"
  GIT -C "$B" init -q
  printf '{}\n' > "$B/instance.config.json"
  if [ -n "${OLD:-}" ]; then old_file > "$B/AUTONOMY.md"; else cp "$SHIPPED" "$B/AUTONOMY.md"; fi
  : > "$B/$AB_LOCK"
  project 'autonomy: yolo'
  task "$T" "$E" "$N [class: none]"
}
keep() { printf '{"yoloKeepGuards": %s}\n' "$1" > "$B/instance.config.json"; commit; }
companion() { # <AUTONOMY.md source> — no root file: the mode file comes from an installed companion
  rm -f "${B:?}/AUTONOMY.md"; mkdir -p "$TMP/companion/companion" "$CLAUDE_CONFIG_DIR/plugins"
  cat "$1" > "$TMP/companion/companion/AUTONOMY.md"
  printf '{\n  "version": 2,\n  "plugins": {\n    "loopd-yolo@%s": [\n      {\n        "installPath": "%s"\n      }\n    ]\n  }\n}\n' \
    "$PLUGIN_MARKETPLACE" "$TMP/companion" > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
}
run() { bash "$YD" "$@" 2>&1; }
first() { local o; o="$(run "$@")"; head -n1 <<<"$o"; }
decisions() { { bash "$FOLD" --list "$P/project.md" decisions; bash "$FOLD" --list "$P/project.md" acknowledged_decisions; } 2>/dev/null | grep -c 'yolo default (' | tr -d ' '; }
with() { # <open entry> [advisor_notes entry] [recommendation] -> the verdict line; KEEP=<json>: the committed opt-out
  local v="${OLD:-}|${KEEP:-}" # fresh removes the marker, so a bundle anything else touched is rebuilt
  if [ "$(cat "$B/.variant" 2>/dev/null)" != "$v" ]; then
    fresh; [ -z "${KEEP:-}" ] || keep "$KEEP"; printf '%s' "$v" > "$B/.variant"
  fi
  task "$T" "$1" "${2-$N [class: none]}" "${3-$REC}"; first "$T" "$1"
}
tagged() { with "Q1: advisor: $C [class: $1]" "$N [class: ${2:-$1}]"; } # <entry class> [receipt class]

echo "== auto: a tagged critique concern with a recommendation, the mode delegating =="
fresh
ok "the recommendation is taken"                          "$(first "$T" "$E")" "auto $REC"
run "$T" "$E" >/dev/null; ok "…exit 0"                    "$?" 0
ok "…and without --apply nothing is written"              "$(decisions)$(bash "$FOLD" --list "$T" open_questions | grep -c .)" 01
fresh; task "$T" "$E" ""; project 'autonomy: yolo' "advisor_notes:\n  - \"$N [class: none] · saw: task-001\"\n"
ok "a project-critique receipt counts too"                "$(first "$T" "$E")" "auto $REC"

echo "== the installed mode decides, never a mode name in core =="
fresh; project 'autonomy: gated'
ok "gated"                                                "$(first "$T" "$E")" "escalate gated"
for e in "Q1: advisor: $C [class: gate]" "Q1: which cache backend?" "Q1: reserved decision: a test skip to pass lint"; do
  fresh; project 'autonomy: gated'; task "$T" "$e" ""
  ok "gated: $e"                                          "$(first "$T" "$e")" "escalate gated"
done
fresh; project ''
ok "an unset autonomy"                                    "$(first "$T" "$E")" "escalate gated"
fresh; project ''; printf '\nautonomy: yolo\n' >> "$P/project.md"; commit
ok "an autonomy line in the body, none in the frontmatter" "$(first "$T" "$E")" "escalate gated"
fresh; project ''; printf -- '---\ntype: Project\nkind: build\nstatus: active\n--- \n\nautonomy: yolo\n' > "$P/project.md"; commit
ok "…behind a closing fence with trailing space: still body" "$(first "$T" "$E")" "escalate gated"
fresh; project 'autonomy: turbo'
ok "a mode the file does not define"                      "$(first "$T" "$E")" "escalate gated"
fresh; rm "${B:?}/AUTONOMY.md"
ok "loopd-yolo uninstalled and no root AUTONOMY.md"       "$(first "$T" "$E")" "escalate gated"
run "$T" "$E" >/dev/null; ok "…exit 1"                    "$?" 1
task "$T" "Q1: which cache backend?" ""
ok "…a refine question there too"                         "$(first "$T" "Q1: which cache backend?")" "escalate gated"
fresh; grep -v '^takes-recommendations: ' "$SHIPPED" > "$B/AUTONOMY.md"
ok "a mode file lacking the declaration"                  "$(first "$T" "$E")" "escalate not-delegated"
fresh; sed 's/^takes-recommendations: .*/takes-recommendations: turbo/' "$SHIPPED" > "$B/AUTONOMY.md"
ok "a declaration naming another mode"                    "$(first "$T" "$E")" "escalate not-delegated"
fresh; printf '# Mode: `turbo`\n\ntakes-recommendations: turbo\n' > "$B/AUTONOMY.md"; project 'autonomy: turbo'
ok "any mode that declares it is taken, whatever its name" "$(first "$T" "$E")" "auto $REC"
fresh; mkdir -p "$TMP/old"; for f in "$S"/*.sh; do [ "$f" = "$YD" ] || cp "$f" "$TMP/old/"; done
out="$(bash "$TMP/old/yolo-default.sh" --apply "$T" "$E" 2>/dev/null)"; rc=$?
ok "the declaration beside a core with no script: no auto" "$(grep -c '^auto' <<<"$out")$([ "$rc" -ne 0 ] && echo refused)$(decisions)" "0refused0"

echo "== the mode is read at the committed HEAD, never the working tree =="
fresh; project 'autonomy: gated'; printf -- '---\ntype: Project\nkind: build\nstatus: active\nautonomy: yolo\n---\n' > "$P/project.md"
ok "yolo in the working tree, gated at HEAD"              "$(first "$T" "$E")" "escalate gated"
fresh; printf -- '---\ntype: Project\nkind: build\nstatus: active\nautonomy: gated\n---\n' > "$P/project.md"
ok "gated in the working tree, yolo at HEAD"              "$(first "$T" "$E")" "auto $REC"
fresh; mv "$B/.git" "$TMP/no-git"
ok "a bundle with no commit to read"                      "$(first "$T" "$E")" "escalate gated"

echo "== takes-any-recommendation: every class =="
for c in gate spend credential deletion overturn ask-human none; do
  ok "class $c"                                           "$(tagged "$c")" "auto $REC"
done
ok "an untagged entry"                                    "$(with "Q1: advisor: $C")" "auto $REC"
ok "a tag outside the vocabulary"                         "$(with "Q1: advisor: $C [class: major]" "$N [class: major]")" "auto $REC"
ok "a concern no receipt carries"                         "$(with "$E" "2026-11-20T10:00:00Z · is the cache warm? [class: none]")" "auto $REC"
ok "a tag triage raised"                                  "$(tagged spend none)" "auto $REC"

echo "== …and every source =="
ok "a refine question"                                    "$(with "Q1: which cache backend?" "")" "auto $REC"
ok "a role agent's reserved-decision question"            "$(with "Q1: reserved decision: a test skip to pass lint" "")" "auto $REC"
ok "a role agent's authority-gap question"                "$(with "Q1: may I publish the release?" "")" "auto $REC"
ok "a pre-mortem concern"                                 "$(with "Q1: advisor: $PMC [class: none]" "2026-11-20T10:00:00Z · $PMC [class: none]")" "auto $REC"
ok "…named for a task, ranked BLOCKER"                    "$(with "Q1: advisor: task-001: BLOCKER $PMC [class: gate]" "2026-11-20T10:00:00Z · task-001: BLOCKER $PMC [class: gate]")" "auto $REC"
ok "a paraphrase BLOCKER"                                 "$(with "Q1: advisor: BLOCKER paraphrase: $C [class: none]" "2026-11-20T10:00:00Z · BLOCKER paraphrase: $C [class: none]")" "auto $REC"

echo "== no recommendation is always the owner's =="
ok "no ### Q<n> block"                                    "$(with "$E" "$N [class: none]" "")" "escalate no-recommendation"
ok "an unlabelled entry has no block"                     "$(with "advisor: $C [class: none]")" "escalate no-recommendation"
ok "a refine question with no block"                      "$(with "Q1: which cache backend?" "" "")" "escalate no-recommendation"
ok "a stated none, with its reason"                       "$(with "$E" "$N [class: none]" "none — it needs the owner's budget")" "escalate no-recommendation"
ok "a recommendation that is only to ask the owner"       "$(with "$E" "$N [class: none]" "ask the owner")" "escalate no-recommendation"
ok "…worded for the human, class ask-human"               "$(with "Q1: advisor: $C [class: ask-human]" "$N [class: ask-human]" "Ask the human which store they run.")" "escalate no-recommendation"
ok "class ask-human with an answer to take"               "$(tagged ask-human)" "auto $REC"
ok "an answer that only mentions asking"                  "$(with "$E" "$N [class: none]" "persist it, then ask the owner to confirm")" "auto persist it, then ask the owner to confirm"
fresh; task "$T" "$E" "$N [class: none]" ""
out="$(run --apply "$T" "$E")"; rc=$?
ok "--apply with no recommendation escalates"             "$out" "escalate no-recommendation"
ok "…exit 1"                                              "$rc" 1
ok "…adds no D<n> and leaves the entry open"              "$(decisions)$(bash "$FOLD" --list "$T" open_questions | grep -cxF -- "$E" | tr -d ' ')" 01

echo "== the escalations that survive, whatever the class =="
ok "a tag triage lowered to none"                         "$(tagged none gate)" "escalate lowered"
fresh
ok "an entry that is not open on the task"                "$(first "$T" "Q9: advisor: something else [class: none]")" "escalate not-open"
ok "a recommendation that cannot be recorded"             "$(with "$E" "$N [class: none]" "yes --- or no")" "escalate unrecordable"
ok "a do: hand-off is not a question"                     "$(with "Q1: do: finish the round — hand-off abc123" "")" "escalate not-a-question"
ok "a dispatch refused: entry is not one either"          "$(with "Q1: dispatch refused: spawn. Remedy: grant it." "")" "escalate not-a-question"
ok "a filed QA disagreement stays a row"                  "$(with "Q1: QA disagreement on https://example.com/pr/1 at 0123456789ab: criteria 2 — What next?" "")" "escalate qa-disagreement"

echo "== without the D3 line: today's rule, on a bundle-root file =="
for c in gate spend credential deletion overturn ask-human; do
  ok "class $c"                                           "$(OLD=1 tagged "$c")" "escalate $c"
done
ok "class none is still taken"                            "$(OLD=1 tagged none)" "auto $REC"
ok "an untagged entry"                                    "$(OLD=1 with "Q1: advisor: $C")" "escalate untagged"
ok "a tag outside the vocabulary"                         "$(OLD=1 with "Q1: advisor: $C [class: fine]")" "escalate untagged"
ok "a tag triage lowered to none"                         "$(OLD=1 tagged none gate)" "escalate lowered"
ok "a tag triage raised"                                  "$(OLD=1 tagged spend none)" "escalate spend"
ok "a receipt the critic left untagged"                   "$(OLD=1 with "$E" "$N")" "escalate untagged"
ok "a concern no receipt carries"                         "$(OLD=1 with "$E" "2026-11-20T10:00:00Z · is the cache warm? [class: none]")" "escalate untagged"
ok "no advisor_notes at all"                              "$(OLD=1 with "$E" "")" "escalate untagged"
ok "a refine question"                                    "$(OLD=1 with "Q1: which cache backend?" "")" "escalate not-a-critique-concern"
ok "a role agent's question, recommendation or not"       "$(OLD=1 with "Q1: reserved decision: a test skip to pass lint [class: none]")" "escalate not-a-critique-concern"
ok "a do: hand-off"                                       "$(OLD=1 with "Q1: do: finish the round — hand-off abc123")" "escalate not-a-critique-concern"
ok "a pre-mortem concern"                                 "$(OLD=1 with "Q1: advisor: $PMC [class: none]" "2026-11-20T10:00:00Z · $PMC [class: none]")" "escalate pre-mortem"
ok "a paraphrase BLOCKER"                                 "$(OLD=1 with "Q1: advisor: BLOCKER paraphrase: $C [class: none]" "2026-11-20T10:00:00Z · BLOCKER paraphrase: $C [class: none]")" "escalate paraphrase"
ok "a recommendation to ask the owner is taken as before" "$(OLD=1 with "$E" "$N [class: none]" "ask the owner")" "auto ask the owner"

echo "== …and on an installed companion =="
old_file > "$TMP/old-AUTONOMY.md"
for e in "Q1: advisor: $C [class: gate]" "Q1: which cache backend?" "Q1: advisor: $PMC [class: none]"; do
  fresh; companion "$TMP/old-AUTONOMY.md"; task "$T" "$e" "2026-11-20T10:00:00Z · ${e#Q1: advisor: }"; r="$(first "$T" "$e")"
  ok "an old companion escalates: $e"                     "${r%% *}" "escalate"
  fresh; companion "$SHIPPED"; task "$T" "$e" "2026-11-20T10:00:00Z · ${e#Q1: advisor: }"
  ok "…the shipped one takes it"                          "$(first "$T" "$e")" "auto $REC"
done

echo "== the record: one D<n> naming the class, the entry cleared citing it, no human login =="
fresh; project 'autonomy: yolo' 'acknowledged_decisions:\n  - "2026-11-01T00:00:00Z by example-user-007 · D7: use a queue — alternatives: none; why: load; reversible: yes --- ok"\n'
out="$(run --apply "$T" "$E")"; rc=$?
ok "--apply prints the verdict, then the close-line token" "$out" "auto $REC"$'\n'"yolo default: task-001 D8"
ok "…exit 0"                                              "$rc" 0
D="$(bash "$FOLD" --list "$P/project.md" decisions)"
ok "the D<n> is numbered after the highest, with its class" "$(grep -c '^D8: yolo default (task-001) \[class: none\]: ' <<<"$D")" 1
ok "…naming the question and the recommendation"          "$(grep -cF -- "$C → $REC — alternatives: " <<<"$D")" 1
A="$(bash "$FOLD" --list "$T" answered_questions)"
ok "open_questions is empty"                              "$(bash "$FOLD" --list "$T" open_questions | grep -c . | tr -d ' ')" 0
ok "the entry moved, citing the D<n>"                     "$(grep -cE "^[0-9T:Z-]+ · Q1: advisor: .* --- yolo default: D8\$" <<<"$A")" 1
ok "…stamped with no human login"                         "$(grep -c ' by ' <<<"$A")$(grep -c ' by ' <<<"$D")" 00
record() { # <entry> <receipt> -> the head of the D<n> --apply wrote
  fresh; task "$T" "$1" "$2"; run --apply "$T" "$1" >/dev/null
  bash "$FOLD" --list "$P/project.md" decisions | sed 's/\]: .*/]/'
}
ok "a receipted class is the audit trail"                 "$(record "Q1: advisor: $C [class: gate]" "$N [class: gate]")" "D1: yolo default (task-001) [class: gate]"
ok "a refine question is recorded unclassed"              "$(record "Q1: which cache backend?" "")" "D1: yolo default (task-001) [class: unclassed]"
ok "a tag with no receipt is unclassed too"               "$(record "Q1: advisor: $C [class: gate]" "")" "D1: yolo default (task-001) [class: unclassed]"
ok "…and so is a severity written as the class"           "$(record "Q1: advisor: $C [class: major]" "$N [class: major]")" "D1: yolo default (task-001) [class: unclassed]"
ok "…and the untagged the tick records after its re-ask"  "$(record "Q1: advisor: $C [class: untagged]" "$N [class: untagged]")" "D1: yolo default (task-001) [class: unclassed]"
ok "…which the old companion still escalates"             "$(OLD=1 with "Q1: advisor: $C [class: untagged]" "$N [class: untagged]")" "escalate untagged"
ok "the old companion's record carries the class as well" "$(OLD=1 record "$E" "$N [class: none]")" "D1: yolo default (task-001) [class: none]"

echo "== only under the tick lock =="
fresh; rm "${B:?}/${AB_LOCK:?}"
ok "a session without the lock escalates"                 "$(run --apply "$T" "$E")" "escalate no-tick-lock"
ok "…and writes nothing"                                  "$(decisions)$(bash "$FOLD" --list "$T" open_questions | grep -c . | tr -d ' ')" 01

echo "== idempotent: a retry and a second task reuse the D<n> =="
fresh; run --apply "$T" "$E" >/dev/null
task "$T" "$E" "$N [class: none]"
ok "a retry after --add landed and --clear did not"       "$(run --apply "$T" "$E" | tail -n1)" "yolo default: task-001 D1"
ok "…records one D<n>"                                    "$(decisions)" 1
task "$T2" "$E" "$N [class: none]"
ok "the same concern escalated on a second task"          "$(run --apply "$T2" "$E" | tail -n1)" "yolo default: task-002 D1"
ok "…still one D<n>"                                      "$(decisions)" 1
bash "$FOLD" --keys decisions acknowledged_decisions --add "$P/project.md" "D1: use a different cache" >/dev/null 2>&1
ok "fold-answers.sh --add refuses a duplicate D<n> label" "$?" 4
ok "…and writes nothing"                                  "$(bash "$FOLD" --list "$P/project.md" decisions | grep -c .)" 1
bash "$FOLD" --keys decisions acknowledged_decisions --add "$P/project.md" "D2: use a different cache" >/dev/null 2>&1
ok "…while a fresh label is added"                        "$?$(bash "$FOLD" --list "$P/project.md" decisions | grep -c . | tr -d ' ')" 02

echo "== a D<n> the loop took is not an answer the human gave =="
for TAKEN in "D1: yolo default (task-001): $C → $REC — alternatives: ask the owner; why: w; reversible: yes" \
             "D1: yolo default (task-001) [class: none]: $C → $REC — alternatives: ask the owner; why: w; reversible: yes"; do
  fresh; project 'autonomy: yolo' "decisions:\n  - \"$TAKEN\"\n"
  ok "re-asked against an unacknowledged default: no overturn" "$(first "$T" "$E")" "auto $REC"
  fresh; project 'autonomy: yolo' "acknowledged_decisions:\n  - \"2026-11-21T00:00:00Z by example-user-007 · $TAKEN --- ok\"\n"
  ok "…acknowledged by the owner: taken again, same D<n>" "$(run --apply "$T" "$E" | tail -n1)" "yolo default: task-001 D1"
  fresh; project 'autonomy: yolo' "acknowledged_decisions:\n  - \"2026-11-21T00:00:00Z by example-user-007 · $TAKEN --- no, keep it in memory\"\n"
  ok "…overturned by the owner: the question is theirs"   "$(first "$T" "$E")" "escalate overturn"
  fresh; project 'autonomy: yolo' "decisions:\n  - \"$TAKEN --- no, keep it in memory\"\n"
  ok "…overturned and not yet folded: theirs too"         "$(first "$T" "$E")" "escalate overturn"
done
fresh; project 'autonomy: yolo' "decisions:\n  - \"D1: yolo default (task-001) [class: gate]: $C → $REC — alternatives: ask the owner; why: w; reversible: yes --- no\"\n"
task "$T" "Q1: advisor: $C [class: gate]" "$N [class: gate]"
ok "an owner-overturned D<n> of any class stays theirs"   "$(first "$T" "Q1: advisor: $C [class: gate]")" "escalate overturn"

echo "== yoloKeepGuards: the guards a bundle keeps =="
ok "a kept class escalates"                               "$(KEEP='["gate"]' tagged gate)" "escalate gate"
ok "…another class is still taken"                        "$(KEEP='["gate"]' tagged spend)" "auto $REC"
ok "…a class only the receipt carries is kept"            "$(KEEP='["gate"]' tagged spend gate)" "escalate gate"
ok "a non-empty list escalates an unclassed entry"        "$(KEEP='["gate"]' with "Q1: which cache backend?" "")" "escalate unclassed"
ok "…and a tag with no receipt"                           "$(KEEP='["spend"]' with "Q1: advisor: $C [class: gate]" "")" "escalate unclassed"
ok "unclassed alone keeps the unclassed"                  "$(KEEP='["unclassed"]' with "Q1: which cache backend?" "")" "escalate unclassed"
ok "…and takes a receipted class"                         "$(KEEP='["unclassed"]' tagged gate)" "auto $REC"
ok "a kept pre-mortem"                                    "$(KEEP='["pre-mortem"]' with "Q1: advisor: $PMC [class: none]" "2026-11-20T10:00:00Z · $PMC [class: none]")" "escalate pre-mortem"
ok "a kept paraphrase"                                    "$(KEEP='["paraphrase"]' with "Q1: advisor: BLOCKER paraphrase: $C [class: none]" "2026-11-20T10:00:00Z · BLOCKER paraphrase: $C [class: none]")" "escalate paraphrase"
ok "class none can be kept"                               "$(KEEP='["none"]' tagged none)" "escalate none"
ok "an empty list keeps nothing"                          "$(KEEP='[]' tagged gate)" "auto $REC"
ok "an unknown value escalates a receipted class"         "$(KEEP='["gate", "everything"]' tagged spend)" "escalate keep-guards-unknown"
ok "…and class none on the old companion"                 "$(OLD=1 KEEP='["everything"]' tagged none)" "escalate keep-guards-unknown"
ok "a value that is not a list escalates everything"      "$(KEEP='"gate"' tagged none)" "escalate keep-guards-unknown"
fresh; printf '{"yoloKeepGuards": ["none"]}\n' > "$B/instance.config.local.json"
ok "instance.config.local.json is never read"             "$(first "$T" "$E")" "auto $REC"
fresh; printf '{"yoloKeepGuards": ["none"]}\n' > "$B/instance.config.json"
ok "an uncommitted edit to the tracked file is not read"  "$(first "$T" "$E")" "auto $REC"
fresh; keep '["none"]'; printf '{}\n' > "$B/instance.config.json"
ok "…nor an uncommitted removal"                          "$(first "$T" "$E")" "escalate none"

echo "== a QA disagreement under the mode: the fix round, no owner row =="
qd() { # <review-next answer or empty> -> qa-disagreement.sh open's word, its exit, and the rows it left
  local o rc; STATUS=in-review task "$T" "Q1: an older question" ""
  o="$(bash "$QD" open "$T" --pr https://example.com/pr/1 --head "$SHA" --checker "$SHA" --criteria 2 ${1:+--next "$1"} 2>&1)"; rc=$?
  printf '%s rc=%s rows=%s' "${o%%:*}" "$rc" "$(bash "$FOLD" --list "$T" open_questions | grep -c 'QA disagreement on' | tr -d ' ')"
}
fresh
ok "implementer-round: no row is filed"                   "$(qd implementer-round)" "fix-round rc=0 rows=0"
ok "…--guard is the question it asked"                    "$(run --guard qa-disagreement "$T")" "auto"
for n in hold dispatch-qa merge-path ""; do
  fresh; ok "review-next answered '${n:-nothing}': the row opens" "$(qd "$n")" "written rc=0 rows=1"
done
fresh; project 'autonomy: gated'
ok "gated: the row opens as today"                        "$(qd implementer-round)" "written rc=0 rows=1"
OLD=1 fresh
ok "an AUTONOMY.md without the D3 line: the row opens"    "$(qd implementer-round)" "written rc=0 rows=1"
ok "…--guard says not-delegated"                          "$(run --guard qa-disagreement "$T")" "escalate not-delegated"
fresh; rm "${B:?}/AUTONOMY.md"
ok "no AUTONOMY.md: the row opens"                        "$(qd implementer-round)" "written rc=0 rows=1"
fresh; keep '["qa-disagreement"]'
ok "qa-disagreement kept: the row opens"                  "$(qd implementer-round)" "written rc=0 rows=1"
ok "…--guard names the kept guard"                        "$(run --guard qa-disagreement "$T")" "escalate qa-disagreement"
fresh; keep '["nope"]'
ok "an unknown opt-out value: the row opens"              "$(qd implementer-round)" "written rc=0 rows=1"
STEP4="$REPO/plugin/tick-steps/step-4-advance.md"
ok "step 4's exit-1 row passes review-next's answer"      "$(grep -c '^     | \*\*1\*\* | .*--next <review-next.sh.s answer for this PR>.*`fix-round:`.*no owner row is filed' "$STEP4")" 1

echo "== tick-delta.sh check: a cleared entry whose D<n> is not recorded =="
INST="$TMP/inst"; mkdir -p "$INST/projects/p/tasks" "$INST/scripts"
for f in tick-delta.sh bundle-paths.sh fold-answers.sh web-queue.sh agent-sessions.sh design-inputs.sh close-delay.sh \
         dispatchable-ready.sh resolve-max-agents.sh resolve-config.sh task-owner.sh owner-gate.sh project-paused.sh papercuts.sh kb-sweep-due.sh; do
  cp "$S/$f" "$INST/scripts/$f"
done
cp "$S"/*.py "$INST/scripts/"; cp -R "$S/lib" "$INST/scripts/lib"; cp -R "$REPO/plugin/tick-steps" "$INST/tick-steps"
printf '/%s\n' "$AB_STATE_DIR" > "$INST/.gitignore"; printf '{}\n' > "$INST/instance.config.json"
GIT -C "$INST" init -q
dx() { # <project decisions block> <answered_questions entry>
  printf -- '---\ntype: Project\nkind: research\nstatus: active\n%b---\n' "$1" > "$INST/projects/p/project.md"
  printf -- '---\ntype: Task\nstatus: done\nacceptance_criteria: [ "x" ]\nopen_questions: [ ]\nanswered_questions:\n  - "%s"\n---\n' "$2" > "$INST/projects/p/tasks/task-001.md"
  GIT -C "$INST" add -A && GIT -C "$INST" commit -qm dx && "$INST/scripts/tick-delta.sh" record --instance "$INST"
}
check() { local o rc; o="$("$INST/scripts/tick-delta.sh" check --instance "$INST" 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$o")"; }
CLEARED="2026-11-22T00:00:00Z · $E --- yolo default: D3"
dx '' "$CLEARED"
ok "the cited D<n> is nowhere in the project: a DELTA"    "$(check)" "rc:1 DELTA: projects/p/tasks/task-001.md cleared a question citing D3 and its project records no such decision — step 2 owes the record."
dx 'decisions:\n  - "D3: yolo default (task-001) [class: none]: q → r — alternatives: a; why: w; reversible: yes"\n' "$CLEARED"
ok "…recorded in decisions: none"                         "$(check | cut -c1-10)" "rc:0 IDLE:"
dx 'acknowledged_decisions:\n  - "2026-11-23T00:00:00Z by example-user-007 · D3: yolo default (task-001): q → r --- ok"\n' "$CLEARED"
ok "…acknowledged: none"                                  "$(check | cut -c1-10)" "rc:0 IDLE:"
dx 'decisions:\n  - "D4: keep the audit text · D3: keep the cache in memory"\n' "$CLEARED"
ok "…named only inside another decision's text: a DELTA"  "$(check | cut -c1-11)" "rc:1 DELTA:"
BIG="$(head -c 300000 /dev/zero | tr '\0' 'x')"
dx "decisions:\n  - \"D3: yolo default (task-001): q → r\"\nacknowledged_decisions:\n  - \"2026-11-23T00:00:00Z by example-user-007 · D9: $BIG --- ok\"\n" "$CLEARED"
ok "…recorded ahead of a list longer than a pipe buffer: none" "$(check | cut -c1-10)" "rc:0 IDLE:"
dx '' "2026-11-22T00:00:00Z by example-user-007 · $E --- yolo default: D3"
ok "a human's answer of the same words cites nothing"     "$(check | cut -c1-10)" "rc:0 IDLE:"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
