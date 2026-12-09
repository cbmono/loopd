#!/usr/bin/env bash
#
# yolo-default.test.sh — plugin/scripts/yolo-default.sh against a fixture bundle and the
# shipped companion AUTONOMY.md: which open questions the loop may take (`auto`) and which
# reach the owner (`escalate <reason>`), the D<n> record and the cleared entry --apply
# writes, fold-answers.sh --add refusing a duplicate D<n> label, and tick-delta.sh check
# naming a cleared entry whose D<n> is not recorded. Fixtures under mktemp; no gh, no network.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
YD="$S/yolo-default.sh"
FOLD="$S/fold-answers.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$S/bundle-paths.sh"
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

project() { # <autonomy line or empty> [decisions block]
  { printf -- '---\ntype: Project\nkind: build\nstatus: active\n'
    [ -z "$1" ] || printf '%s\n' "$1"
    printf '%b' "${2:-}"
    printf -- '---\n'; } > "$P/project.md"
}
task() { # <file> <open entry> <advisor_notes entry or empty> [recommendation]
  { printf -- '---\ntype: Task\nstatus: draft\nacceptance_criteria: [ "x" ]\nopen_questions:\n  - "%s"\n' "$2"
    [ -z "$3" ] || printf 'advisor_notes:\n  - "%s"\n' "$3"
    printf -- '---\n\n# Context\n\n## Question details\n\n'
    [ -z "${4-$REC}" ] || printf '### Q1\nRecommendation: %s\nOptions:\n1. %s\n2. no\n' "${4-$REC}" "${4-$REC}"
  } > "$1"
}
fresh() { # a delegating bundle with a held lock and one taggable concern
  rm -rf "$B"; mkdir -p "$P/tasks" "$B/$AB_DIR"
  printf '{}\n' > "$B/instance.config.json"
  cp "$REPO/plugin-yolo/companion/AUTONOMY.md" "$B/AUTONOMY.md"
  : > "$B/$AB_LOCK"
  project 'autonomy: yolo'
  task "$T" "$E" "2026-11-20T10:00:00Z · $C [class: none]"
}
run() { bash "$YD" "$@" 2>&1; }
first() { local o; o="$(run "$@")"; head -n1 <<<"$o"; }
decisions() { { bash "$FOLD" --list "$P/project.md" decisions; bash "$FOLD" --list "$P/project.md" acknowledged_decisions; } 2>/dev/null | grep -c 'yolo default (' | tr -d ' '; }
with() { # <open entry> [advisor_notes entry] [recommendation] -> the verdict line
  fresh; task "$T" "$1" "${2-2026-11-20T10:00:00Z · $C [class: none]}" "${3-$REC}"; first "$T" "$1"
}

echo "== auto: a tagged critique concern with a recommendation, the mode delegating =="
fresh
ok "the recommendation is taken"                          "$(first "$T" "$E")" "auto $REC"
run "$T" "$E" >/dev/null; ok "…exit 0"                    "$?" 0
ok "…and without --apply nothing is written"              "$(decisions)$(bash "$FOLD" --list "$T" open_questions | grep -c .)" 01
fresh; task "$T" "$E" ""; project 'autonomy: yolo' "advisor_notes:\n  - \"2026-11-20T10:00:00Z · $C [class: none] · saw: task-001\"\n"
ok "a project-critique receipt counts too"                "$(first "$T" "$E")" "auto $REC"

echo "== the installed mode decides, never a mode name in core =="
fresh; project 'autonomy: gated'
ok "gated"                                                "$(first "$T" "$E")" "escalate gated"
fresh; project ''
ok "an unset autonomy"                                    "$(first "$T" "$E")" "escalate gated"
fresh; project ''; printf '\nautonomy: yolo\n' >> "$P/project.md"
ok "an autonomy line in the body, none in the frontmatter" "$(first "$T" "$E")" "escalate gated"
fresh; project ''; printf -- '---\ntype: Project\nkind: build\nstatus: active\n--- \n\nautonomy: yolo\n' > "$P/project.md"
ok "…behind a closing fence with trailing space: still body" "$(first "$T" "$E")" "escalate gated"
fresh; project 'autonomy: turbo'
ok "a mode the file does not define"                      "$(first "$T" "$E")" "escalate gated"
fresh; rm "$B/AUTONOMY.md"
ok "no AUTONOMY.md (resolve-autonomy.sh exit 1)"          "$(first "$T" "$E")" "escalate gated"
run "$T" "$E" >/dev/null; ok "…exit 1"                    "$?" 1
fresh; grep -v '^takes-recommendations: ' "$REPO/plugin-yolo/companion/AUTONOMY.md" > "$B/AUTONOMY.md"
ok "a mode file lacking the declaration"                  "$(first "$T" "$E")" "escalate not-delegated"
fresh; sed 's/^takes-recommendations: .*/takes-recommendations: turbo/' "$REPO/plugin-yolo/companion/AUTONOMY.md" > "$B/AUTONOMY.md"
ok "a declaration naming another mode"                    "$(first "$T" "$E")" "escalate not-delegated"
fresh; printf '# Mode: `turbo`\n\ntakes-recommendations: turbo\n' > "$B/AUTONOMY.md"; project 'autonomy: turbo'
ok "any mode that declares it is taken, whatever its name" "$(first "$T" "$E")" "auto $REC"
fresh; mkdir -p "$TMP/old"; for f in "$S"/*.sh; do [ "$f" = "$YD" ] || cp "$f" "$TMP/old/"; done
out="$(bash "$TMP/old/yolo-default.sh" --apply "$T" "$E" 2>/dev/null)"; rc=$?
ok "the declaration beside a core with no script: no auto" "$(grep -c '^auto' <<<"$out")$([ "$rc" -ne 0 ] && echo refused)$(decisions)" "0refused0"

echo "== fail closed on the class tag =="
for c in gate spend credential deletion overturn ask-human; do
  ok "class $c"                                           "$(with "Q1: advisor: $C [class: $c]" "2026-11-20T10:00:00Z · $C [class: $c]")" "escalate $c"
done
ok "an untagged entry"                                    "$(with "Q1: advisor: $C")" "escalate untagged"
ok "a tag outside the vocabulary"                         "$(with "Q1: advisor: $C [class: fine]")" "escalate untagged"
ok "a tag triage lowered to none"                         "$(with "$E" "2026-11-20T10:00:00Z · $C [class: gate]")" "escalate lowered"
ok "a tag triage raised"                                  "$(with "Q1: advisor: $C [class: spend]")" "escalate spend"
ok "a receipt the critic left untagged"                   "$(with "$E" "2026-11-20T10:00:00Z · $C")" "escalate untagged"
ok "a concern no receipt carries"                         "$(with "$E" "2026-11-20T10:00:00Z · is the cache warm? [class: none]")" "escalate untagged"
ok "no advisor_notes at all"                              "$(with "$E" "")" "escalate untagged"

echo "== always the owner's =="
ok "no ### Q<n> block"                                    "$(with "$E" "2026-11-20T10:00:00Z · $C [class: none]" "")" "escalate no-recommendation"
ok "an unlabelled entry has no block"                     "$(with "advisor: $C [class: none]")" "escalate no-recommendation"
ok "a do: hand-off"                                       "$(with "Q1: do: finish the round — hand-off abc123")" "escalate not-a-critique-concern"
ok "a dispatch refused: entry"                            "$(with "Q1: dispatch refused: spawn. Remedy: grant it.")" "escalate not-a-critique-concern"
ok "a role agent's question, recommendation or not"       "$(with "Q1: reserved decision: a test skip to pass lint [class: none]")" "escalate not-a-critique-concern"
ok "an authority-gap question"                            "$(with "Q1: may I publish the release?")" "escalate not-a-critique-concern"
PMC="pre-mortem: $C"
ok "a pre-mortem concern"                                 "$(with "Q1: advisor: $PMC [class: none]" "2026-11-20T10:00:00Z · $PMC [class: none]")" "escalate pre-mortem"
ok "…named for a task, ranked BLOCKER"                    "$(with "Q1: advisor: task-001: BLOCKER $PMC [class: none]" "2026-11-20T10:00:00Z · task-001: BLOCKER $PMC [class: none]")" "escalate pre-mortem"
ok "a paraphrase BLOCKER"                                 "$(with "Q1: advisor: BLOCKER paraphrase: $C [class: none]" "2026-11-20T10:00:00Z · BLOCKER paraphrase: $C [class: none]")" "escalate paraphrase"
fresh
ok "an entry that is not open on the task"                "$(first "$T" "Q9: advisor: something else [class: none]")" "escalate not-open"

echo "== the record: one D<n>, the entry cleared citing it, no human login =="
fresh; project 'autonomy: yolo' 'acknowledged_decisions:\n  - "2026-11-01T00:00:00Z by example-user-007 · D7: use a queue — alternatives: none; why: load; reversible: yes --- ok"\n'
out="$(run --apply "$T" "$E")"; rc=$?
ok "--apply prints the verdict, then the close-line token" "$out" "auto $REC"$'\n'"yolo default: task-001 D8"
ok "…exit 0"                                              "$rc" 0
D="$(bash "$FOLD" --list "$P/project.md" decisions)"
ok "the D<n> is numbered after the highest, in decisions:" "$(grep -c '^D8: yolo default (task-001): ' <<<"$D")" 1
ok "…naming the question and the recommendation"          "$(grep -cF -- "$C → $REC — alternatives: " <<<"$D")" 1
A="$(bash "$FOLD" --list "$T" answered_questions)"
ok "open_questions is empty"                              "$(bash "$FOLD" --list "$T" open_questions | grep -c . | tr -d ' ')" 0
ok "the entry moved, citing the D<n>"                     "$(grep -cE "^[0-9T:Z-]+ · Q1: advisor: .* --- yolo default: D8\$" <<<"$A")" 1
ok "…stamped with no human login"                         "$(grep -c ' by ' <<<"$A")$(grep -c ' by ' <<<"$D")" 00

echo "== only under the tick lock =="
fresh; rm "$B/$AB_LOCK"
ok "a session without the lock escalates"                 "$(run --apply "$T" "$E")" "escalate no-tick-lock"
ok "…and writes nothing"                                  "$(decisions)$(bash "$FOLD" --list "$T" open_questions | grep -c . | tr -d ' ')" 01

echo "== idempotent: a retry and a second task reuse the D<n> =="
fresh; run --apply "$T" "$E" >/dev/null
task "$T" "$E" "2026-11-20T10:00:00Z · $C [class: none]"
ok "a retry after --add landed and --clear did not"       "$(run --apply "$T" "$E" | tail -n1)" "yolo default: task-001 D1"
ok "…records one D<n>"                                    "$(decisions)" 1
task "$T2" "$E" "2026-11-20T10:00:00Z · $C [class: none]"
ok "the same concern escalated on a second task"          "$(run --apply "$T2" "$E" | tail -n1)" "yolo default: task-002 D1"
ok "…still one D<n>"                                      "$(decisions)" 1
bash "$FOLD" --keys decisions acknowledged_decisions --add "$P/project.md" "D1: use a different cache" >/dev/null 2>&1
ok "fold-answers.sh --add refuses a duplicate D<n> label" "$?" 4
ok "…and writes nothing"                                  "$(bash "$FOLD" --list "$P/project.md" decisions | grep -c .)" 1
bash "$FOLD" --keys decisions acknowledged_decisions --add "$P/project.md" "D2: use a different cache" >/dev/null 2>&1
ok "…while a fresh label is added"                        "$?$(bash "$FOLD" --list "$P/project.md" decisions | grep -c . | tr -d ' ')" 02

echo "== a D<n> the loop took is not an answer the human gave =="
TAKEN="D1: yolo default (task-001): $C → $REC — alternatives: ask the owner; why: w; reversible: yes"
fresh; project 'autonomy: yolo' "decisions:\n  - \"$TAKEN\"\n"
ok "re-asked against an unacknowledged default: no overturn" "$(first "$T" "$E")" "auto $REC"
fresh; project 'autonomy: yolo' "acknowledged_decisions:\n  - \"2026-11-21T00:00:00Z by example-user-007 · $TAKEN --- ok\"\n"
ok "…acknowledged by the owner: taken again, same D<n>"   "$(run --apply "$T" "$E" | tail -n1)" "yolo default: task-001 D1"
fresh; project 'autonomy: yolo' "acknowledged_decisions:\n  - \"2026-11-21T00:00:00Z by example-user-007 · $TAKEN --- no, keep it in memory\"\n"
ok "…overturned by the owner: the question is theirs"     "$(first "$T" "$E")" "escalate overturn"
fresh; project 'autonomy: yolo' "decisions:\n  - \"$TAKEN --- no, keep it in memory\"\n"
ok "…overturned and not yet folded: theirs too"           "$(first "$T" "$E")" "escalate overturn"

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
dx 'decisions:\n  - "D3: yolo default (task-001): q → r — alternatives: a; why: w; reversible: yes"\n' "$CLEARED"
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
