#!/usr/bin/env bash
#
# seed-conflict-resolution.test.sh — the decidable conflict classes, and the one command
# that runs them. ai-bridge-2x/task-004.
#
# A conflict that recurs on every bundle with the same answer is a rule, not a question.
# So: each class in `plugin/scripts/refresh-seeds.sh`'s DECIDABLE table is pinned against
# a fixture, an undecidable hunk in the SAME file must still reach the human, and the
# bundle tree must gain no `.bak` at all. Plus the two pointers criterion 6/7 name:
# `/<plugin>:init` runs the check-and-fix pass itself, and `welcome fix` alone is refused.
#
# The fixture builds its own template in a temp git repo — its own controlled seed
# content — so these assertions describe this test's edits and not today's real seed.
# assert() follows the convention of the other harnesses here: 0 is a PASS.
set -euo pipefail

# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$(dirname "$0")/../plugin/scripts/bundle-paths.sh"

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$(dirname "$0")/tools/plugin-name.sh"
REPO="$HERE/.."
[ -f "$REPO/plugin/scripts/refresh-seeds.sh" ] || {
  echo "seed-conflict-resolution.test: no plugin/scripts/refresh-seeds.sh at $REPO" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/seed-conflict.XXXXXX")" || {
  echo "seed-conflict-resolution.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
assert() { if [ "$2" = 0 ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1));
           else printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo 0; else echo 1; fi; }
has()    { grep -q <<<"$2" -- "$1" && echo 0 || echo 1; }
hasnt()  { grep -q <<<"$2" -- "$1" && echo 1 || echo 0; }
gc() { git -c user.email=a@b -c user.name=a commit -qm "$1"; }

# ------------------------------------------------------------- the template, seed v1
TPL="$TMP/tpl"
mkdir -p "$TPL/plugin/scripts"
for f in init-bundle.sh refresh-seeds.sh validate-bundle.sh welcome.sh build-kb-index.sh \
         check-template-version.sh normalise-config.sh link-repos.sh tick-lock.sh \
         bundle-paths.sh; do
  cp "$REPO/plugin/scripts/$f" "$TPL/plugin/scripts/"
done
mkdir -p "$TPL/plugin/scripts/lib" && cp "$REPO/plugin/scripts/lib/statusline-cmd.sh" "$REPO/plugin/scripts/lib/board-switch.sh" "$TPL/plugin/scripts/lib/"
cp -R "$REPO/plugin/seed" "$TPL/plugin/seed"
cp "$REPO/plugin/RETIRED_ROLES" "$TPL/plugin/"
cp -R "$REPO/plugin/hooks" "$TPL/plugin/hooks"
cp "$REPO/VERSION" "$TPL/plugin/VERSION"
cp "$REPO/VERSION" "$TPL/VERSION"

# Controlled seed content for the two decidable classes plus one undecidable file.
printf 'node_modules/\n/board.html\n/%s\n' "$AB_LOCK"             > "$TPL/plugin/seed/.gitignore"
printf '# Panel\nintro line\ntail line\n'                           > "$TPL/plugin/seed/CLAUDE.md"
( cd "$TPL" && git init -q -b main . && git add -A && gc "template, seed v1" )

REFRESH="$TPL/plugin/scripts/refresh-seeds.sh"

echo "== the DECIDABLE table is the script's own, and it is enumerable =="
TABLE="$(bash "$REFRESH" --list-decidable)"
assert "knowledge/index.md is a decidable class"  "$(has 'knowledge/index.md' "$TABLE")"
assert "…with build-kb-index.sh named as its rule" "$(has 'build-kb-index.sh' "$TABLE")"
assert ".gitignore is a decidable class"          "$(has '.gitignore' "$TABLE")"
assert "…with the seed-side rule named"           "$(has 'take the seed side' "$TABLE")"
assert "…and every bundle-added line kept"        "$(has 'bundle-added line is kept' "$TABLE")"
assert "CLAUDE.md is a decidable class"           "$(has 'CLAUDE.md' "$TABLE")"
assert "…named instance-additions"                "$(has 'instance-additions' "$TABLE")"
assert "…with the markdown heading spelled out"   "$(has 'kept across seed refreshes' "$TABLE")"

# ------------------------------------------------------------- a bundle, stamped
INST="$TMP/group/_ai-bridge-fixture"
mkdir -p "$INST"
bash "$TPL/plugin/scripts/init-bundle.sh" "$INST" > "$TMP/stamp1.out" 2>&1
( cd "$INST" && git init -q -b main . && git add -A && gc "bundle init" )

# The bundle's own edits, three shapes:
#   .gitignore        — a seed-managed line CHANGED and a bundle line added  ⇒ decidable
#   knowledge/index.md — a hand-written stub, while the KB has documents     ⇒ decidable
#   CLAUDE.md         — the same line the seed is about to change            ⇒ undecidable
assert "the keep directory is gitignored by the stamp" \
  "$(yes_if git -C "$INST" check-ignore -q .loopd/refresh/CLAUDE.md.1)"
assert "…while the stamped-seed record stays tracked" \
  "$(git -C "$INST" check-ignore -q .loopd/seed-base/CLAUDE.md && echo 1 || echo 0)"
printf 'node_modules/\n!/board.html\n/%s\nMY-OWN-IGNORE\n' "$AB_LOCK" > "$INST/.gitignore"
mkdir -p "$INST/knowledge/findings"
printf -- '---\ntype: Finding\ntitle: F1\nstatus: current\nlesson: a lesson\ntimestamp: 2026-01-01T00:00:00Z\n---\nbody\n' \
  > "$INST/knowledge/findings/f1.md"
printf '# Knowledge\n\na hand-written stub nobody derived\n' > "$INST/knowledge/index.md"
sed 's/^intro line$/intro line — HOUSE EDIT/' "$INST/CLAUDE.md" > "$TMP/c" && mv "$TMP/c" "$INST/CLAUDE.md"
cp "$INST/CLAUDE.md" "$TMP/claude.pristine"

# ------------------------------------------------------------- the template, seed v2
printf 'node_modules/\n# derived, never tracked\n/board.html\n/%s/\n/%s\n' "$AB_BOARD_DIR" "$AB_LOCK" > "$TPL/plugin/seed/.gitignore"
sed 's/^intro line$/intro line — TEMPLATE V2/' "$TPL/plugin/seed/CLAUDE.md" > "$TMP/c" \
  && mv "$TMP/c" "$TPL/plugin/seed/CLAUDE.md"
( cd "$TPL" && git add -A && gc "template, seed v2" )

echo "== report mode names the decidable classes and writes nothing =="
REPORT="$(bash "$REFRESH" "$INST" 2>&1)"
assert ".gitignore is reported DECIDABLE"      "$(has 'DECIDABLE .gitignore' "$REPORT")"
assert "…with the rule named"                 "$(has 'take the seed side' "$REPORT")"
assert "knowledge/index.md is reported DECIDABLE" "$(has 'DECIDABLE knowledge/index.md' "$REPORT")"
assert "…with the rule named"                 "$(has 'build-kb-index.sh' "$REPORT")"
assert "the summary counts them apart from ported and conflicting" \
  "$(has '2 decidable, 1 conflicting' "$REPORT")"
assert "…and a report run wrote nothing"      "$(yes_if grep -q '^MY-OWN-IGNORE$' "$INST/.gitignore")"
assert "…and left the stub index alone"       "$(yes_if grep -q 'hand-written stub' "$INST/knowledge/index.md")"

echo "== an undecidable hunk is still the human's, in both modes =="
assert "CLAUDE.md is reported CONFLICT"       "$(has 'CONFLICT  CLAUDE.md' "$REPORT")"
assert "…and it is what is left for the human" "$(has 'port the seed change into CLAUDE.md' "$REPORT")"

echo "== --apply resolves the decidable classes and reports RESOLVED =="
APPLY_RC=0
APPLY="$(bash "$REFRESH" "$INST" --apply 2>&1)" || APPLY_RC=$?
assert "--apply exits 0"                      "$([ "$APPLY_RC" -eq 0 ] && echo 0 || echo 1)"
assert ".gitignore is reported RESOLVED"      "$(has 'RESOLVED  .gitignore' "$APPLY")"
assert "…naming the rule that decided it"     "$(has 'take the seed side' "$APPLY")"
assert "…the seed's side of the conflicting hunk landed" \
  "$(yes_if sh -c 'grep -qx "/board.html" "$1" && ! grep -qx "!/board.html" "$1"' _ "$INST/.gitignore")"
assert "…the seed's new managed line landed"  "$(yes_if grep -qx "/$AB_BOARD_DIR/" "$INST/.gitignore")"
assert "…and the bundle's own line was kept"  "$(yes_if grep -qx 'MY-OWN-IGNORE' "$INST/.gitignore")"
assert "…with no conflict marker left in it" \
  "$(grep -qE '^(<<<<<<< |=======$|>>>>>>> )' "$INST/.gitignore" && echo 1 || echo 0)"
assert "knowledge/index.md is reported RESOLVED" "$(has 'RESOLVED  knowledge/index.md' "$APPLY")"
assert "…and was REGENERATED, not merged"     "$(yes_if grep -q 'F1' "$INST/knowledge/index.md")"
assert "…so the hand-written stub is gone"    "$(grep -q 'hand-written stub' "$INST/knowledge/index.md" && echo 1 || echo 0)"
assert "the summary counts them as resolved"  "$(has '2 resolved' "$APPLY")"

echo "== the undecidable conflict survives --apply untouched =="
assert "CLAUDE.md is still CONFLICT"          "$(has 'CONFLICT  CLAUDE.md' "$APPLY")"
assert "…and is byte-identical to before"     "$(yes_if cmp -s "$TMP/claude.pristine" "$INST/CLAUDE.md")"
assert "…and never reported RESOLVED"         "$(hasnt 'RESOLVED  CLAUDE.md' "$APPLY")"

echo "== nothing with conflict markers is written into the bundle tree =="
assert "no .bak file anywhere in the bundle" \
  "$(grep -q . <<<"$(find "$INST" -name '*.bak*')" && echo 1 || echo 0)"
assert "the bundle ROOT gained no .bak" \
  "$(sh -c 'ls "$1"/*.bak* >/dev/null 2>&1' _ "$INST" && echo 1 || echo 0)"
assert "the conflicted merge is kept under .loopd/refresh/" \
  "$(yes_if sh -c 'ls "$1"/CLAUDE.md.* >/dev/null 2>&1' _ "$INST/.loopd/refresh")"
assert "…and it carries the markers"          \
  "$(yes_if sh -c 'grep -qE "^(<<<<<<< |>>>>>>> )" "$1"/CLAUDE.md.*' _ "$INST/.loopd/refresh")"
assert "…and the report names that path"      "$(has '.loopd/refresh/CLAUDE.md' "$APPLY")"

echo "== \"what's left for you\" is only what a human must decide =="
assert "the conflict is listed"               "$(has 'port the seed change into CLAUDE.md' "$APPLY")"
assert "committing is NOT listed as work"     "$(hasnt 'review and commit what changed' "$APPLY")"
# A second --apply has nothing left to say about the two decidable classes, and the only
# item left is the conflict. Resolve that by hand and the section must disappear entirely.
cp "$TPL/plugin/seed/CLAUDE.md" "$INST/CLAUDE.md"
CLEAN="$(bash "$REFRESH" "$INST" --apply 2>&1)"
assert "a bundle with nothing to decide omits the section" "$(hasnt "what.s left for you" "$CLEAN")"
assert "…and does not print the old 'Nothing.' line"       "$(hasnt 'This bundle is up to date' "$CLEAN")"
assert "…and is idempotent on the decidable classes"       "$(hasnt 'RESOLVED' "$CLEAN")"

echo "== index drift is the generated index against the file, never a document's lint =="
[ -f "$INST/knowledge/vocab.md" ] || printf '| Tag | Meaning | Aliases |\n|---|---|---|\n| ci | CI | — |\n' > "$INST/knowledge/vocab.md"
printf -- '---\ntype: Finding\ntitle: F2\nstatus: current\nlesson: another\ntags: [ zz-not-in-vocab ]\ntimestamp: 2026-01-02T00:00:00Z\n---\nbody\n' \
  > "$INST/knowledge/findings/f2.md"
( cd "$INST" && bash "$TPL/plugin/scripts/build-kb-index.sh" >/dev/null 2>&1 )
assert "the fixture really carries a lint error (--check fails)" \
  "$( (cd "$INST" && bash "$TPL/plugin/scripts/build-kb-index.sh" --check) >/dev/null 2>&1 && echo 1 || echo 0)"
LINT="$(bash "$REFRESH" "$INST" 2>&1)"
assert "a current index with an off-vocab tag is NOT seed drift" "$(hasnt 'knowledge/index.md' "$LINT")"
printf '| stale | row |\n' >> "$INST/knowledge/index.md"
LINT="$(bash "$REFRESH" "$INST" 2>&1)"
assert "…while a stale index still is DECIDABLE" "$(has 'DECIDABLE knowledge/index.md' "$LINT")"
LINT="$(bash "$REFRESH" "$INST" --apply 2>&1)"
assert "…and --apply regenerates it"         "$(has 'RESOLVED  knowledge/index.md' "$LINT")"
LINT="$(bash "$REFRESH" "$INST" 2>&1)"
assert "…after which it is no drift again"   "$(hasnt 'knowledge/index.md' "$LINT")"

echo "== /${PN}:init runs the check-and-fix pass itself =="
# Re-diverge one seed-managed .gitignore line so the pass has something to do.
printf 'node_modules/\n# derived, never tracked\n/board.html\n/%s/\n/%s\n/%s\n' "$AB_BOARD_DIR" "$AB_STATE_DIR" "$AB_LOCK" > "$TPL/plugin/seed/.gitignore"
( cd "$TPL" && git add -A && gc "template, seed v3" )
printf 'node_modules/\n!/board.html\n/%s\nMY-OWN-IGNORE\n' "$AB_LOCK" > "$INST/.gitignore"
# A lock and an UNCOMMITTED config the pass must refuse to touch, in the same run. The
# config is the ambiguous tier's only trigger, so this is also what proves a row outside
# the idempotent tier is printed and left alone.
mkdir -p "$INST/$AB_DIR"; printf 'held by a tick\n' > "$INST/$AB_LOCK"
( cd "$INST" && git add -A && gc "before the pass" )
printf '{\n  "org": "decided-minutes-ago"\n}\n' > "$INST/instance.config.json"
cp "$INST/instance.config.json" "$TMP/config.pristine"
STAMP="$(bash "$TPL/plugin/scripts/init-bundle.sh" --verbose "$INST" 2>&1)"
assert "the stamp prints the check headings"   "$(has '── seed-drift .idempotent.' "$STAMP")"
assert "…for the config row too"               "$(has '── config-uncommitted .ambiguous.' "$STAMP")"
assert "…and says it acts on the idempotent tier ONLY" \
  "$(has 'acting ONLY on the idempotent tier' "$STAMP")"
assert "…and states the two refusals"          "$(has 'Config files and tick locks are NEVER written' "$STAMP")"
assert "…a non-idempotent tier is reported, not acted on" "$(has 'NOT ACTED ON' "$STAMP")"
assert "…the tick lock it found is still there"        "$(yes_if test -f "$INST/$AB_LOCK")"
assert "…and instance.config.json was never written"   "$(yes_if cmp -s "$TMP/config.pristine" "$INST/instance.config.json")"
assert "…and the seed drift was actually resolved" \
  "$(yes_if sh -c "grep -qx '/$AB_STATE_DIR' \"\$1\" && grep -qx 'MY-OWN-IGNORE' \"\$1\"" _ "$INST/.gitignore")"
assert "…without re-entering the stamp"        "$(hasnt 'NOT re-stamped' "$STAMP")"

echo "== a re-stamp is quiet by default: one line per conflict, no hunks =="
sed 's/^tail line$/tail line — TEMPLATE V4/' "$TPL/plugin/seed/CLAUDE.md" > "$TMP/c" && mv "$TMP/c" "$TPL/plugin/seed/CLAUDE.md"
( cd "$TPL" && git add -A && gc "template, seed v4" )
sed 's/^tail line$/tail line — HOUSE EDIT/' "$INST/CLAUDE.md" > "$TMP/c" && mv "$TMP/c" "$INST/CLAUDE.md"
QUIET="$(bash "$TPL/plugin/scripts/init-bundle.sh" "$INST" 2>&1)"
FULL="$(bash "$TPL/plugin/scripts/init-bundle.sh" --verbose "$INST" 2>&1)"
assert "one CONFLICT line carrying its diff -u command" \
  "$([ "$(grep -c "^  CONFLICT  CLAUDE.md — diff -u '.*/CLAUDE.md' '.*/seed/CLAUDE.md'\$" <<<"$QUIET")" = 1 ] && echo 0 || echo 1)"
assert "…and no diff hunk"                     "$(hasnt '^ *[-+@]' "$QUIET")"
assert "…no check heading, no keep line"       "$(hasnt '^── \|^  keep ' "$QUIET")"
assert "…one count line"                       "$([ "$(grep -c '^init: [0-9]* written, [0-9]* removed' <<<"$QUIET")" = 1 ] && echo 0 || echo 1)"
assert "…the uncommitted config is still warned about" "$(has '^⚠ .*instance.config.json' "$QUIET")"
assert "…the config findings are one line"     "$([ "$(grep -c 'MISSING\|finding(s)' <<<"$QUIET")" = 1 ] && echo 0 || echo 1)"
assert "--verbose still prints the hunks"      "$(has '^ *+tail line — TEMPLATE V4' "$FULL")"
assert "…and the check headings"               "$(has '── seed-drift .idempotent.' "$FULL")"
assert "every other quiet line is a line of the --verbose run" \
  "$(awk 'NR == FNR { full[$0] = 1; next } /^init: / || / — diff -u / { next } !($0 in full) { n++ } END { print n + 0 }' \
       <(printf '%s\n' "$FULL") <(printf '%s\n' "$QUIET"))"

echo "== welcome fix outside init is a usage error =="
FIX_RC=0
FIX="$(env -u LOOPD_INIT_PASS -u AI_BRIDGE_INIT_PASS bash "$TPL/plugin/scripts/welcome.sh" fix --instance "$INST" 2>&1)" || FIX_RC=$?
assert "welcome fix exits 2"                   "$([ "$FIX_RC" -eq 2 ] && echo 0 || echo 1)"
assert "…and names /<plugin>:init in its usage" "$(has '/<plugin>:init' "$FIX")"
assert "…and repairs nothing itself"           "$(hasnt 'idempotent tier' "$FIX")"
CHECK="$(bash "$TPL/plugin/scripts/welcome.sh" check --instance "$INST" 2>&1 || true)"
assert "welcome check still surveys the bundle" "$(has 'seed documents' "$CHECK")"

echo "== the docs name init as the command after a plugin update =="
OPS="$(cat "$REPO/docs/operations.md")"
assert "operations.md names init as that command" \
  "$(has 'one command to run after every plugin update' "$OPS")"
assert "…and says what welcome is for"          "$(has 'the banner, and' "$OPS")"
assert "…and carries the decidable table"       "$(has 'decidable conflict classes' "$OPS")"
SEEDCM="$(cat "$REPO/plugin/seed/CLAUDE.md")"
assert "the seed CLAUDE.md names update, then the reload" \
  "$(has 'To update, run ..'"${PN}:"'update. here, then ./reload-plugins' "$SEEDCM")"
assert "…and init for another bundle" \
  "$(has 'another bundle: ..'"${PN}:"'init. there' "$SEEDCM")"
assert "…and says what welcome is for"          "$(has 'is the banner and' "$SEEDCM")"

# Driven by the table's CLASS, not by a path: the next derived file added as a row is
# covered here without touching this harness. dispatch-reporting-defects/task-018.
echo "== every derived-gitignored row keeps the bundle's copy instead of reporting CONFLICT =="
hasf() { grep -qF <<<"$2" -- "$1" && echo 0 || echo 1; }
DG="$(printf '%s\n' "$TABLE" | awk -F'\t' '$2=="derived-gitignored" {print $1}')"
assert "the table has at least one derived-gitignored row" "$([ -n "$DG" ] && echo 0 || echo 1)"
TPL2="$TMP/tpl2"; cp -R "$TPL" "$TPL2"
INST2="$TMP/group2/_ai-bridge-derived"; mkdir -p "$INST2"
bash "$TPL2/plugin/scripts/init-bundle.sh" "$INST2" > "$TMP/stamp2.out" 2>&1
( cd "$INST2" && git init -q -b main . && git add -A && gc "bundle init" )
for p in $DG; do
  dest="$(ab_seed_dest "$p")"
  assert "$dest is gitignored in a stamped bundle" "$(yes_if git -C "$INST2" check-ignore -q "$dest")"
  sed '1s/.*/written by the generator/' "$INST2/$dest" > "$TMP/x" && mv "$TMP/x" "$INST2/$dest"
  cp "$INST2/$dest" "$TMP/dg.$(printf '%s' "$p" | tr / _)"
  sed '1s/.*/seed prose, v2/' "$TPL2/plugin/seed/$p" > "$TMP/x" && mv "$TMP/x" "$TPL2/plugin/seed/$p"
done
[ -z "$DG" ] || ( cd "$TPL2" && git add -A && gc "template, derived seed edit" )
DG_REPORT="$(bash "$TPL2/plugin/scripts/refresh-seeds.sh" "$INST2" 2>&1)"
DG_RC=0
DG_APPLY="$(bash "$TPL2/plugin/scripts/refresh-seeds.sh" "$INST2" --apply 2>&1)" || DG_RC=$?
assert "--apply exits 0" "$([ "$DG_RC" -eq 0 ] && echo 0 || echo 1)"
for p in $DG; do
  rule="$(printf '%s\n' "$TABLE" | awk -F'\t' -v p="$p" '$1==p {print $3}')"
  assert "$p: report mode says DECIDABLE"         "$(has "DECIDABLE  *$p\$" "$DG_REPORT")"
  assert "…and never CONFLICT"                    "$(hasnt "CONFLICT  *$p\$" "$DG_REPORT")"
  assert "--apply says RESOLVED"                  "$(has "RESOLVED  *$p\$" "$DG_APPLY")"
  assert "…naming its rule"                       "$(hasf "rule: $rule" "$DG_APPLY")"
  assert "…and never CONFLICT"                    "$(hasnt "CONFLICT  *$p\$" "$DG_APPLY")"
  assert "…nor lists it as left for the human"    "$(hasnt "port the seed change into $p" "$DG_APPLY")"
  assert "…and the bundle's copy is byte-identical" \
    "$(yes_if cmp -s "$TMP/dg.$(printf '%s' "$p" | tr / _)" "$INST2/$(ab_seed_dest "$p")")"
done

# A data log is seeded when absent and never merged once written: its header is the
# log's own (papercuts.sh writes one), so a seed example edit is nothing to port.
echo "== a written data log is never a CONFLICT; an unwritten one still ports =="
TPL3="$TMP/tpl3"; cp -R "$TPL" "$TPL3"
INST3="$TMP/group3/_ai-bridge-logs"; mkdir -p "$INST3"
bash "$TPL3/plugin/scripts/init-bundle.sh" "$INST3" > "$TMP/stamp3.out" 2>&1
assert "an absent papercuts.md is stamped as the seed copy" \
  "$(yes_if cmp -s "$TPL3/plugin/seed/knowledge/papercuts.md" "$INST3/knowledge/papercuts.md")"
printf '# Papercuts\n\nOne line per papercut.\n\n## Entries\n\n2026-09-06 | p/task-001 | script:x.sh | a thing that hurt once\n<!-- pass 2026-09-07 — 1 entries, 1 surfaces -->\n' \
  > "$INST3/knowledge/papercuts.md"
cp "$INST3/knowledge/papercuts.md" "$TMP/papercuts.pristine"
sed 's#checkout-v2/task-016#example/task-099#' "$TPL3/plugin/seed/knowledge/papercuts.md" > "$TMP/x" \
  && mv "$TMP/x" "$TPL3/plugin/seed/knowledge/papercuts.md"
sed '1s/.*/# Knowledge Base Log, v2/' "$TPL3/plugin/seed/knowledge/log.md" > "$TMP/x" \
  && mv "$TMP/x" "$TPL3/plugin/seed/knowledge/log.md"
( cd "$TPL3" && git add -A && gc "template, log seeds edited" )
LOG_REPORT="$(bash "$TPL3/plugin/scripts/refresh-seeds.sh" "$INST3" 2>&1)"
assert "the written log is not reported at all"   "$(hasnt 'papercuts.md' "$LOG_REPORT")"
assert "an unwritten log is still PORTABLE"       "$(has 'PORTABLE  knowledge/log.md' "$LOG_REPORT")"
LOG_RC=0
LOG_APPLY="$(bash "$TPL3/plugin/scripts/refresh-seeds.sh" "$INST3" --apply 2>&1)" || LOG_RC=$?
assert "--apply exits 0"                          "$([ "$LOG_RC" -eq 0 ] && echo 0 || echo 1)"
assert "…never names the written log"             "$(hasnt 'papercuts.md' "$LOG_APPLY")"
assert "…leaves it byte-identical"                "$(yes_if cmp -s "$TMP/papercuts.pristine" "$INST3/knowledge/papercuts.md")"
assert "…and ports the unwritten one"             "$(yes_if grep -qx '# Knowledge Base Log, v2' "$INST3/knowledge/log.md")"
LOG_AGAIN="$(bash "$TPL3/plugin/scripts/refresh-seeds.sh" "$INST3" 2>&1)"
assert "a second run is silent about the written log" "$(hasnt 'papercuts.md' "$LOG_AGAIN")"
assert "…and about the one it just ported"       "$(hasnt 'knowledge/log.md' "$LOG_AGAIN")"
assert "…and the log is still untouched"          "$(yes_if cmp -s "$TMP/papercuts.pristine" "$INST3/knowledge/papercuts.md")"

echo "== a seed change ported by hand is in sync, with a local line beside it =="
TPL4="$TMP/tpl4"; cp -R "$TPL" "$TPL4"
printf '{\n  "permissions": {\n    "allow": [\n      "Bash(one)",\n      "Bash(two)"\n    ],\n    "deny": [\n      "Bash(no)"\n    ]\n  }\n}\n' \
  > "$TPL4/plugin/seed/.claude/settings.json"
( cd "$TPL4" && git add -A && gc "template, controlled settings" )
INST4="$TMP/group4/_ai-bridge-ported"; mkdir -p "$INST4"
bash "$TPL4/plugin/scripts/init-bundle.sh" "$INST4" > "$TMP/stamp4.out" 2>&1
printf '{\n  "permissions": {\n    "allow": [\n      "Bash(one)",\n      "Bash(two)",\n      "Bash(seed-a)",\n      "Bash(seed-b)"\n    ],\n    "deny": [\n      "Bash(no)"\n    ]\n  }\n}\n' \
  > "$TPL4/plugin/seed/.claude/settings.json"
printf 'seed rule A\nseed rule B\n' >> "$TPL4/plugin/seed/CLAUDE.md"
( cd "$TPL4" && git add -A && gc "template, two seed lines added" )
hand() { # <CLAUDE.md lines after the stamped copy> <allow rules after "Bash(two)"> [deny rules after "Bash(no)"]
  { cat "$TMP/claude4.stamped"; printf '%b' "$1"; } > "$INST4/CLAUDE.md"
  { printf '{\n  "statusLine": { "type": "command", "command": "mine" },\n  "permissions": {\n    "allow": [\n      "Bash(one)",\n      "Bash(two)"'
    printf '%b' "$2"; printf '\n    ],\n    "deny": [\n      "Bash(no)"'
    printf '%b' "${3:-}"; printf '\n    ]\n  }\n}\n'; } > "$INST4/.claude/settings.json"
}
cp "$INST4/CLAUDE.md" "$TMP/claude4.stamped"
R4="$TPL4/plugin/scripts/refresh-seeds.sh"
hand 'LOCAL HOUSE RULE\n' ',\n      "Bash(local)"'
NEVER="$(bash "$R4" "$INST4" 2>&1)"
assert "never ported: CLAUDE.md is a CONFLICT"      "$(has 'CONFLICT  CLAUDE.md$' "$NEVER")"
assert "…and so is settings.json"                   "$(has 'CONFLICT  .claude/settings.json$' "$NEVER")"
hand 'seed rule A\nLOCAL HOUSE RULE\n' ',\n      "Bash(seed-a)",\n      "Bash(local)"'
PARTLY="$(bash "$R4" "$INST4" 2>&1)"
assert "partly ported: CLAUDE.md is a CONFLICT"     "$(has 'CONFLICT  CLAUDE.md$' "$PARTLY")"
assert "…and so is settings.json"                   "$(has 'CONFLICT  .claude/settings.json$' "$PARTLY")"
hand 'seed rule A\nseed rule B\nLOCAL HOUSE RULE\n' ',\n      "Bash(seed-a)",\n      "Bash(seed-b)",\n      "Bash(local)"'
cp "$INST4/CLAUDE.md" "$TMP/claude4.ported"; cp "$INST4/.claude/settings.json" "$TMP/settings4.ported"
PORTED_RC=0
PORTED="$(bash "$R4" "$INST4" --apply 2>&1)" || PORTED_RC=$?
assert "ported by hand: --apply exits 0"            "$([ "$PORTED_RC" -eq 0 ] && echo 0 || echo 1)"
assert "…CLAUDE.md is not named"                    "$(hasnt '  CLAUDE.md$' "$PORTED")"
assert "…nor settings.json"                         "$(hasnt 'settings.json$' "$PORTED")"
assert "…0 conflicting"                             "$(has ' 0 conflicting' "$PORTED")"
assert "…CLAUDE.md is byte-identical"               "$(yes_if cmp -s "$TMP/claude4.ported" "$INST4/CLAUDE.md")"
assert "…and settings.json"                         "$(yes_if cmp -s "$TMP/settings4.ported" "$INST4/.claude/settings.json")"
sed '/^seed rule B$/d' "$TPL4/plugin/seed/CLAUDE.md" > "$TMP/x" && mv "$TMP/x" "$TPL4/plugin/seed/CLAUDE.md"
( cd "$TPL4" && git add -A && gc "template, a seed line dropped" )
DROPPED="$(bash "$R4" "$INST4" 2>&1)"
assert "a line the seed dropped, still in the bundle: CONFLICT" "$(has 'CONFLICT  CLAUDE.md$' "$DROPPED")"

echo "== a seed rule ported under another key is not ported =="
sed 's/^      "Bash(no)"$/      "Bash(no)",\
      "Bash(seed-deny)"/' "$TPL4/plugin/seed/.claude/settings.json" > "$TMP/x" && mv "$TMP/x" "$TPL4/plugin/seed/.claude/settings.json"
( cd "$TPL4" && git add -A && gc "template, a deny rule added" )
ALLOW4=',\n      "Bash(seed-a)",\n      "Bash(seed-b)",\n      "Bash(local)"'
hand 'seed rule A\n' "$ALLOW4"',\n      "Bash(seed-deny)"' ',\n      "Bash(local-deny)"'
WRONGKEY="$(bash "$R4" "$INST4" 2>&1)"
assert "the deny rule sits under allow: CONFLICT"   "$(has 'CONFLICT  .claude/settings.json$' "$WRONGKEY")"
hand 'seed rule A\n' "$ALLOW4" ',\n      "Bash(seed-deny)",\n      "Bash(local-deny)"'
RIGHTKEY="$(bash "$R4" "$INST4" 2>&1)"
assert "the same rule under deny: in sync"          "$(hasnt 'settings.json$' "$RIGHTKEY")"

echo "== with only the stamped-seed record: UNKNOWN is one quiet line, and a hand-port moves the base =="
NR="$TMP/norepo"; mkdir -p "$NR"; cp -R "$TPL/plugin" "$NR/plugin"
INST5="$TMP/group5/_ai-bridge-record"; mkdir -p "$INST5"
bash "$NR/plugin/scripts/init-bundle.sh" "$INST5" > "$TMP/stamp5.out" 2>&1
R5="$NR/plugin/scripts/refresh-seeds.sh"; REC="$INST5/$AB_DIR/seed-base/CLAUDE.md"
assert "the stamp recorded the seed it copied"      "$(yes_if cmp -s "$REC" "$NR/plugin/seed/CLAUDE.md")"
rm "$INST5/$AB_DIR/seed-base/README.md"; echo 'a local line' >> "$INST5/README.md"
Q5="$(bash "$NR/plugin/scripts/init-bundle.sh" "$INST5" 2>&1)"
V5="$(bash "$NR/plugin/scripts/init-bundle.sh" --verbose "$INST5" 2>&1)"
assert "quiet: one UNKNOWN line carrying its diff -u command" \
  "$([ "$(grep -c "^  UNKNOWN  *README.md — diff -u '.*/README.md' '.*/seed/README.md'\$" <<<"$Q5")" = 1 ] && echo 0 || echo 1)"
assert "…and the notice that the comparison was incomplete" "$(has '1 seed document(s) differ with no merge base' "$Q5")"
assert "--verbose prints the notice, and no one-line form"  \
  "$(grep -q '1 seed document(s) differ with no merge base' <<<"$V5" && ! grep -q ' — diff -u ' <<<"$V5" && echo 0 || echo 1)"
printf 'seed rule A\nseed rule B\n' >> "$NR/plugin/seed/CLAUDE.md"
printf 'seed rule A\nseed rule B\nLOCAL HOUSE RULE\n' >> "$INST5/CLAUDE.md"
cp "$REC" "$TMP/rec5.before"
REPORT5="$(bash "$R5" "$INST5" 2>&1)"
assert "the history source is the record"           "$(has 'stamped-seed record' "$REPORT5")"
assert "report mode: the hand-port is in sync"      "$(hasnt '  CLAUDE.md$' "$REPORT5")"
assert "…and the record is not written"             "$(yes_if cmp -s "$TMP/rec5.before" "$REC")"
bash "$R5" "$INST5" --apply > "$TMP/apply5.out" 2>&1
assert "--apply: the record is now the seed"        "$(yes_if cmp -s "$REC" "$NR/plugin/seed/CLAUDE.md")"
sed '/^seed rule B$/d' "$NR/plugin/seed/CLAUDE.md" > "$TMP/x" && mv "$TMP/x" "$NR/plugin/seed/CLAUDE.md"
DROP5="$(bash "$R5" "$INST5" 2>&1)"
assert "the seed then drops the ported line: CONFLICT" "$(has 'CONFLICT  CLAUDE.md$' "$DROP5")"

echo "== the real seed's bashEditDiffEnabled merges in; a repeated top-level key is a CONFLICT =="
TPL6="$TMP/tpl6"; cp -R "$TPL" "$TPL6"
SEED6="$TPL6/plugin/seed/.claude/settings.json"
grep -v '"bashEditDiffEnabled"' "$REPO/plugin/seed/.claude/settings.json" > "$SEED6"
( cd "$TPL6" && git add -A && { gc "template, seed settings before the key" || true; } )
INST6="$TMP/group6/_ai-bridge-diff"; mkdir -p "$INST6"
bash "$TPL6/plugin/scripts/init-bundle.sh" "$INST6" > "$TMP/stamp6.out" 2>&1
SET6="$INST6/.claude/settings.json"; cp "$SET6" "$TMP/settings6.stamped"
cp "$REPO/plugin/seed/.claude/settings.json" "$SEED6"
( cd "$TPL6" && git add -A && { gc "template, bashEditDiffEnabled false" || true; } )
R6="$TPL6/plugin/scripts/refresh-seeds.sh"
key6() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get(sys.argv[2])))' "$SET6" "$1"; }
awk '{ if (/^  "\$schema"/) { print $0 ","; print "  \"mine\": true" } else print }' "$TMP/settings6.stamped" > "$SET6"
AFTER6="$(bash "$R6" "$INST6" --apply 2>&1)"
assert "a key appended after \$schema: the seed key is PORTED" "$(has 'PORTED  *\.claude/settings\.json$' "$AFTER6")"
assert "…the result reads false, and keeps the bundle's key" "$([ "$(key6 bashEditDiffEnabled)/$(key6 mine)" = false/true ] && echo 0 || echo 1)"
awk 'NR == 1 { print; print "  \"bashEditDiffEnabled\": true,"; next } { print }' "$TMP/settings6.stamped" > "$SET6"
cp "$SET6" "$TMP/settings6.above"
ABOVE6="$(bash "$R6" "$INST6" --apply 2>&1)"
assert "a human true above the seed's line: CONFLICT" "$(has 'CONFLICT  \.claude/settings\.json$' "$ABOVE6")"
assert "…naming the repeated key"                   "$(has 'repeats top-level key(s): bashEditDiffEnabled' "$ABOVE6")"
assert "…and the file is untouched, still true"     "$(yes_if cmp -s "$TMP/settings6.above" "$SET6")"
assert "…the kept merge is said to carry no markers" "$(has 'the merge (no markers; it repeats bashEditDiffEnabled) is kept at' "$ABOVE6")"
awk 'NR == 1 { print; print "  \"dup\": 1,"; print "  \"dup\": 2,"; print "  \"bashEditDiffEnabled\": true,"; next } { print }' "$TMP/settings6.stamped" > "$SET6"
OWNDUP6="$(bash "$R6" "$INST6" 2>&1)"
assert "a bundle already repeating a key, plus a human true: CONFLICT" "$(has 'CONFLICT  \.claude/settings\.json$' "$OWNDUP6")"
assert "…naming only the key the merge newly repeats" "$(has 'repeats top-level key(s): bashEditDiffEnabled — NOT touched' "$OWNDUP6")"
awk 'NR == 1 { print; print "  \"bashEditDiffEnabled\": false,"; next } { print }' "$TMP/settings6.stamped" > "$SET6"
cp "$SET6" "$TMP/settings6.hand"
HAND6="$(bash "$R6" "$INST6" --apply 2>&1)"
assert "the key hand-added per the welcome hint, elsewhere: in sync" "$(hasnt 'settings\.json$' "$HAND6")"
assert "…the file is untouched"                     "$(yes_if cmp -s "$TMP/settings6.hand" "$SET6")"
assert "…and a second run stays quiet"              "$(hasnt 'settings\.json$' "$(bash "$R6" "$INST6" 2>&1)")"
awk '/^  "worktree": \{/ { print "  \"bashEditDiffEnabled\": true," } { print }' "$TMP/settings6.stamped" > "$SET6"
cp "$SET6" "$TMP/settings6.at"
AT6="$(bash "$R6" "$INST6" --apply 2>&1)"
assert "a human true at the seed's own line: CONFLICT" "$(has 'CONFLICT  \.claude/settings\.json$' "$AT6")"
assert "…and the file is untouched"                 "$(yes_if cmp -s "$TMP/settings6.at" "$SET6")"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
