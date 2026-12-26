#!/usr/bin/env bash
# well-specified.test.sh — plugin/scripts/well-specified.sh against fixture bundles: each of
# its three checks passes and fails on its own, exit 1 names the failing check, it writes
# nothing; under yolo with an empty yoloKeepGuards an unanswered D<n> is information; and
# step 2 / the companion AUTONOMY.md name it for a yolo early promote.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
WS="$REPO/plugin/scripts/well-specified.sh"
DI="$REPO/plugin/scripts/design-inputs.sh"
S2="$REPO/plugin/tick-steps/step-2-refine-drafts.md"
AUT="$REPO/plugin-yolo/companion/AUTONOMY.md"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/well-specified.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/config"
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.name=t \
  -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null \
  -c init.defaultBranch=main "$@"; }

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { printf '%s\n' "$1" | grep -cF -- "$2" | tr -d ' '; }

B="$TMP/b"; P="$B/projects/p"; T="$P/tasks/task-001-x.md"
fixture() { # <decisions block> <refine lines>; MODE: the project's autonomy (yolo), KEEP: committed yoloKeepGuards, ROOT=0: no AUTONOMY.md
  rm -rf "$B"; mkdir -p "$P/tasks"
  printf -- '---\ntype: Project\nkind: build\nautonomy: %s\n%s\n---\n' "${MODE:-yolo}" "$1" > "$P/project.md"
  printf '{%s}\n' "${KEEP:+\"yoloKeepGuards\": $KEEP}" > "$B/instance.config.json"
  [ "${ROOT:-1}" = 0 ] || : > "$B/AUTONOMY.md"
  GIT -C "$B" init -q && GIT -C "$B" add instance.config.json && GIT -C "$B" commit -qm fixture
  printf -- '---\ntype: Task\nkind: build\nstatus: draft\nacceptance_criteria:\n  - "it works"\nopen_questions: [ ]\n---\n# Context\n\nx\n\n# Notes\n\n%s\n' "$2" > "$T"
  printf -- '---\ntype: Design\ntasks:\n  - "api → task-001"\ninputs_hash: %s\n---\n' "$(bash "$DI" "$P")" > "$P/design.md"
}
run() { out="$(bash "$WS" "$T" 2>&1)"; rc=$?; }
R1='* 2026-12-01T10:00:00Z refine: criteria from design.md · trigger: none'

echo "== all three checks pass =="
fixture 'decisions: [ ]' "$R1"; run
ok "exit 0" "$rc" 0
ok "…each check printed ok" "$(has "$out" ': ok')" 3
sum="$(cat "$T" "$P/project.md" "$P/design.md" | cksum)"; run
ok "…and it writes nothing" "$(cat "$T" "$P/project.md" "$P/design.md" | cksum)" "$sum"
fixture 'decisions: [ ]' '* 2026-12-01T10:00:00Z refine: x · trigger: multi-file'; run
ok "a multi-file trigger alone still passes" "$rc" 0

echo "== design =="
fixture 'decisions: [ ]' "$R1"; printf -- '---\ntype: Design\ninputs_hash: 0000000000000000\n---\n' > "$P/design.md"; run
ok "a stale inputs_hash: exit 1" "$rc" 1
ok "…named" "$(has "$out" 'design: inputs_hash 0000000000000000 is stale')" 1
rm "$P/design.md"; run
ok "no design.md: exit 1, named" "$rc $(has "$out" 'design: no design.md')" "1 1"
printf -- '---\ntype: Design\n---\n' > "$P/design.md"; run
ok "no inputs_hash: exit 1, named" "$rc $(has "$out" 'design: design.md has no inputs_hash')" "1 1"

echo "== decisions =="
YD='decisions:
  - "2026-12-01T09:00:00Z · D1: yolo default (task-001): x → y"'
fixture "$YD" "$R1"; run
ok "yolo: an unanswered yolo default is information, exit 0" "$rc $(has "$out" 'decisions: ok')" "0 1"
fixture 'decisions:
  - "D1: no cache — alternatives: redis; why: low load; reversible: yes"' "$R1"; run
ok "…and so is a refine-recorded D<n>" "$rc" 0
fixture 'decisions:
  - "2026-12-01T09:00:00Z · D1: yolo default (task-001): x → y --- use z"
  - "D2: no queue"' "$R1"; run
ok "an answered-but-unfolded D<n> still counts, alone" "$rc $(has "$out" 'decisions: 1 unacknowledged D<n>')" "1 1"
ok "…and the other two still ran" "$(has "$out" 'design: ok') $(has "$out" 'trigger: ok')" "1 1"
KEEP='["gate"]' fixture "$YD" "$R1"; run
ok "opt-out (yoloKeepGuards non-empty): the yolo default counts" "$rc $(has "$out" 'decisions: 1 unacknowledged D<n>')" "1 1"
MODE=gated fixture "$YD" "$R1"; run
ok "a gated project: it counts" "$rc" 1
ROOT=0 fixture "$YD" "$R1"; run
ok "no AUTONOMY.md (every project gated): it counts" "$rc" 1
fixture "$YD" "$R1"; rm -rf "$B/.git"; run
ok "an unreadable HEAD keeps the guards: it counts" "$rc" 1

echo "== trigger =="
fixture 'decisions: [ ]' '* 2026-12-01T10:00:00Z refine: x · trigger: multi-file, heavily-inferred'; run
ok "heavily-inferred: exit 1, named" "$rc $(has "$out" 'trigger: heavily-inferred')" "1 1"
fixture 'decisions: [ ]' "* 2026-12-01T09:00:00Z refine: x · trigger: heavily-inferred
$R1"; run
ok "the newest refine line decides (now none)" "$rc" 0
fixture 'decisions: [ ]' "$R1
* 2026-12-02T09:00:00Z refine: answer baked in · trigger: heavily-inferred"; run
ok "…and a newer heavily-inferred line fails" "$rc" 1
fixture 'decisions: [ ]' '* 2026-12-01T10:00:00Z refine: no declaration'; run
ok "a refine line with no trigger: fails closed" "$rc $(has "$out" 'declares no trigger:')" "1 1"
fixture 'decisions: [ ]' "* 2026-12-01T10:00:00+02:00 refine: x · trigger: none
* 2026-12-01T09:00:00Z refine: y · trigger: heavily-inferred"; run
ok "a non-UTC refine stamp fails closed, named" "$rc $(has "$out" 'trigger: a refine line'"'"'s stamp is not UTC')" "1 1"
fixture 'decisions: [ ]' ''; run
ok "no refine line fails closed" "$rc $(has "$out" 'trigger: no refine line')" "1 1"

echo "== usage =="
bash "$WS" >/dev/null 2>&1; ok "no argument: exit 2" "$?" 2
bash "$WS" "$TMP/nope.md" >/dev/null 2>&1; ok "a missing file: exit 2" "$?" 2
bash "$WS" --info-only >/dev/null 2>&1; ok "--info-only with no project.md: exit 2" "$?" 2

echo "== --info-only =="
fixture "$YD" "$R1"; bash "$WS" --info-only "$P/project.md"; ok "yolo, empty yoloKeepGuards: exit 0" "$?" 0
KEEP='["gate"]' fixture "$YD" "$R1"; bash "$WS" --info-only "$P/project.md"; ok "opt-out: exit 1" "$?" 1
MODE=gated fixture "$YD" "$R1"; bash "$WS" --info-only "$P/project.md"; ok "gated: exit 1" "$?" 1

echo "== wiring =="
ok "step 2 names it for a yolo-clean promote row" "$(grep -c 'well-specified.sh <task-doc>' "$S2" | awk '$1>0{print "yes"}')" yes
ok "…and promotes only through yolo-promote.sh under yolo" "$(grep -c 'Promote a `yolo-clean` draft under `yolo`, never otherwise' "$S2")/$(grep -c 'Never write `ready` by hand' "$S2")" 1/1
ok "…the early promote note is only read, for older tasks" "$(grep -c 'early promote: critiques running` (written by an older loop)' "$S2")" 1
ok "yolo-clean.sh runs it for the yolo-clean mark" "$(grep -c 'well-specified.sh" "$1"' "$REPO/plugin/scripts/yolo-clean.sh")" 1
ok "…and for its review rows" "$(grep -c 'well-specified.sh" --info-only' "$REPO/plugin/scripts/build-awaiting.sh")" 1
ok "/loopd:answer asks no info-only D<n> unnamed" "$(grep -c 'well-specified.sh --info-only <project.md>' "$REPO/plugin/skills/answer/SKILL.md")" 1
ok "…and a yolo default on the page's own condition: hidden only where gated or absent" "$(grep -c 'except where `autonomy:` is `gated` or absent' "$REPO/plugin/skills/answer/SKILL.md")" 1
ok "AUTONOMY.md Promotion under yolo names it" \
   "$(sed -n '/^## Promotion under `yolo`/,/^## Questions under/p' "$AUT" | grep -c 'well-specified.sh')" 1

echo; echo "well-specified: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
