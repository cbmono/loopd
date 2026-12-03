#!/usr/bin/env bash
# well-specified.test.sh — plugin/scripts/well-specified.sh against fixture bundles: each of
# its four checks passes and fails on its own, exit 1 names the failing check, it writes
# nothing; and step 2 / the companion AUTONOMY.md name it for a yolo early promote.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
WS="$REPO/plugin/scripts/well-specified.sh"
DI="$REPO/plugin/scripts/design-inputs.sh"
S2="$REPO/plugin/tick-steps/step-2-refine-drafts.md"
AUT="$REPO/plugin-yolo/companion/AUTONOMY.md"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/well-specified.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { printf '%s\n' "$1" | grep -cF -- "$2" | tr -d ' '; }

P="$TMP/b/projects/p"; T="$P/tasks/task-001-x.md"
fixture() { # <decisions block> <refine lines>
  rm -rf "$TMP/b"; mkdir -p "$P/tasks"
  printf -- '---\ntype: Project\nkind: build\nautonomy: yolo\n%s\n---\n' "$1" > "$P/project.md"
  printf -- '---\ntype: Task\nkind: build\nstatus: draft\nacceptance_criteria:\n  - "it works"\nopen_questions: [ ]\n---\n# Context\n\nx\n\n# Notes\n\n%s\n' "$2" > "$T"
  printf -- '---\ntype: Design\ntasks:\n  - "api → task-001"\ninputs_hash: %s\n---\n' "$(bash "$DI" "$P")" > "$P/design.md"
}
run() { out="$(bash "$WS" "$T" 2>&1)"; rc=$?; }
R1='* 2026-12-01T10:00:00Z refine: criteria from design.md · trigger: none'

echo "== all four checks pass =="
fixture 'decisions: [ ]' "$R1"; run
ok "exit 0" "$rc" 0
ok "…each check printed ok" "$(has "$out" ': ok')" 4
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
fixture 'decisions:
  - "2026-12-01T09:00:00Z · D1: yolo default (task-001): x → y"' "$R1"; run
ok "an unacknowledged D<n>: exit 1" "$rc" 1
ok "…named" "$(has "$out" 'decisions: 1 unacknowledged D<n>')" 1
ok "…and the other two still ran" "$(has "$out" 'design: ok') $(has "$out" 'trigger: ok')" "1 1"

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

echo "== deferred =="
fixture 'decisions: [ ]' "$R1"
sed -i.bak 's/^open_questions: \[ \]/advisor_notes:\n  - "2026-12-01T10:00:00Z · x? [class: gate] · deferred"/' "$T"; rm -f "$T.bak"; run
ok "a deferred concern: exit 1, named" "$rc $(has "$out" 'deferred: 1 deferred concern(s)')" "1 1"
sed -i.bak 's/ · deferred"/ · merged: Q1"/' "$T"; rm -f "$T.bak"; run
ok "…a merged one passes" "$rc" 0

echo "== usage =="
bash "$WS" >/dev/null 2>&1; ok "no argument: exit 2" "$?" 2
bash "$WS" "$TMP/nope.md" >/dev/null 2>&1; ok "a missing file: exit 2" "$?" 2

echo "== wiring =="
ok "step 2 runs it for a yolo early promote" "$(grep -c 'well-specified.sh <task-doc>' "$S2" | awk '$1>0{print "yes"}')" yes
ok "…under yolo only" "$(grep -c 'Under `yolo` only, a build draft may be promoted while its approach and project' "$S2")" 1
ok "…writing the early promote note" "$(grep -c 'early promote: critiques running' "$S2")" 1
ok "AUTONOMY.md Promotion under yolo names it" \
   "$(sed -n '/^## Promotion under `yolo`/,/^## Questions under/p' "$AUT" | grep -c 'well-specified.sh')" 1

echo; echo "well-specified: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
