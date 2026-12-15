#!/usr/bin/env bash
#
# Exercises plugin/scripts/migrate-bundle.sh. The properties that matter most are
# the negative ones: the default run must change nothing on disk, a missing timestamp
# git cannot date must NOT be invented, and a dangling reference must be reported
# rather than rewritten — that decision belongs to /close-project step 6, where the
# task it points at is still readable.
#
# assert() follows the convention of the other harnesses here: 0 is a PASS.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MIGRATE="$HERE/../plugin/scripts/migrate-bundle.sh"
VALIDATE="$HERE/../plugin/scripts/validate-bundle.sh"
[[ -f "$MIGRATE" ]] || { echo "migrate-bundle.test: not found at $MIGRATE" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/migrate-bundle-fixture.XXXXXX")" || {
  echo "migrate-bundle.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
B="$TMP/bundle"
mkdir -p "$B"/{objectives,knowledge/findings,knowledge/services}
mkdir -p "$B"/projects/live/tasks
cd "$B"

echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
echo '# Schema' > SCHEMA.md
TS="2026-01-01T00:00:00Z"

doc() { local p="$1"; shift; mkdir -p "$(dirname "$p")"; printf '%s\n' "$@" > "$p"; }

doc objectives/o.md '---' 'type: Objective' 'title: O' 'status: active' "timestamp: $TS" '---' 'body'
doc projects/live/project.md '---' 'type: Project' 'title: L' 'status: active' "timestamp: $TS" '---' 'body'
# valid, must not be touched
doc knowledge/findings/ok.md '---' 'type: Finding' 'title: OK' 'status: current' 'provenance: human' "timestamp: $TS" '---' 'body'
doc knowledge/services/ok.md '---' 'type: Service' 'title: OK' 'status: active' 'provenance: human' "timestamp: $TS" '---' 'body'
# mechanical fixes
doc knowledge/findings/open.md '---' 'type: Finding' 'title: F1' 'status: open' "timestamp: $TS" '---' 'body'
doc knowledge/findings/active.md '---' 'type: Finding' 'title: F2' 'status: active' "timestamp: $TS" '---' 'body'
doc knowledge/findings/nostatus.md '---' 'type: Finding' 'title: F3' "timestamp: $TS" '---' 'body'
doc knowledge/services/current.md '---' 'type: Service' 'title: S1' 'status: current' "timestamp: $TS" '---' 'body'
# NOT a mapping the script knows: it carries a meaning the script cannot read, so it
# must be reported and left alone rather than normalised into a fixed value.
doc knowledge/findings/unsupported.md '---' 'type: Finding' 'title: F5' 'status: wibble' "timestamp: $TS" '---' 'body'
doc knowledge/services/unsupported.md '---' 'type: Service' 'title: S2' 'status: retired' "timestamp: $TS" '---' 'body'
# Frontmatter that opens and never closes. add_field inserts before the SECOND
# delimiter, so with only one it silently no-ops — and the script once printed FIXED
# for that non-write, on a real bundle. A false success is worse than the error it
# claims to fix, so this is a regression test, not a hypothetical.
doc projects/live/tasks/task-003-unterminated.md '---' 'type: Task' 'title: T3' 'status: draft' 'body, no closing delimiter'
# timestamp from git
doc projects/live/tasks/task-001-nots.md '---' 'type: Task' 'title: T1' 'status: draft' '---' 'body'
# dangling ref — must be reported, never rewritten
doc projects/live/tasks/task-002-dangling.md '---' 'type: Task' 'title: T2' 'status: draft' \
  'depends_on: [ /projects/gone/tasks/task-009.md ]' "timestamp: $TS" '---' 'body'

git init -q -b main . && git add -A && git -c user.email=a@b -c user.name=a commit -qm init

# untracked after the commit: git cannot date it, so it must be SKIPPED not invented
doc knowledge/findings/untracked-nots.md '---' 'type: Finding' 'title: F4' 'status: current' '---' 'body'

pass=0; fail=0
assert() { if [[ "$2" == 0 ]]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1));
           else printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); fi; }

# A distinctive mode, to catch a repair that silently rewrites permissions.
chmod 664 knowledge/findings/open.md
# GNU `-c` first, BSD `-f` second, validated to an octal mode — the same shape as the
# script's temp_beside. BSD-first is wrong on GNU: there `stat -f` is --file-system and
# "%Lp" is read as a file, so the capture was a filesystem block plus the mode.
mode_of() { local m; m="$(stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null || true)"
            case "$m" in [0-7][0-7][0-7]|[0-7][0-7][0-7][0-7]) printf '%s' "$m" ;; *) printf '?' ;; esac; }
MODE_BEFORE="$(mode_of knowledge/findings/open.md)"
assert "the fixture's mode was read as an octal number (664)" "$([[ "$MODE_BEFORE" == 664 ]] && echo 0 || echo 1)"

BEFORE="$(find . -name '*.md' -exec shasum {} \; | sort)"
DRY="$(bash "$MIGRATE" 2>&1)"
AFTER_DRY="$(find . -name '*.md' -exec shasum {} \; | sort)"

echo "== the default run reports and changes nothing =="
assert "no file changed by a default run" "$([[ "$BEFORE" == "$AFTER_DRY" ]] && echo 0 || echo 1)"
assert "output says report only"          "$(grep -q 'report only' <<<"$DRY" && echo 0 || echo 1)"
assert "uses WOULD FIX, not FIXED"        "$(grep -q 'WOULD FIX' <<<"$DRY" && echo 0 || echo 1)"

echo "== each mechanical class is recognised =="
assert "Finding open -> current"      "$(grep -q "Finding status 'open' -> current" <<<"$DRY" && echo 0 || echo 1)"
assert "Finding active -> current"    "$(grep -q "Finding status 'active' -> current" <<<"$DRY" && echo 0 || echo 1)"
assert "Finding with no status"       "$(grep -q 'Finding has no status' <<<"$DRY" && echo 0 || echo 1)"
assert "Service current -> active"    "$(grep -q "Service status 'current' -> active" <<<"$DRY" && echo 0 || echo 1)"
assert "missing timestamp from git"   "$(grep -q 'author date of the commit' <<<"$DRY" && echo 0 || echo 1)"

echo "== an unestablished status is reported, never normalised =="
assert "an unknown Finding status is held for a human" \
  "$(grep -q "Finding status 'wibble' is not a mapping" <<<"$DRY" && echo 0 || echo 1)"
assert "an unknown Service status is held for a human" \
  "$(grep -q "Service status 'retired' is not a mapping" <<<"$DRY" && echo 0 || echo 1)"

echo "== an unterminated frontmatter block is skipped, never falsely fixed =="
assert "unterminated frontmatter is SKIPPED" \
  "$(grep -q 'opens but never closes' <<<"$DRY" && echo 0 || echo 1)"
assert "it is never reported as a fix" \
  "$(grep -qE 'WOULD FIX|FIXED' <<<"$(printf '%s' "$DRY" | grep -A1 'task-003-unterminated')" && echo 1 || echo 0)"

echo "== the refusals =="
assert "a date git cannot supply is SKIPPED, not invented" \
  "$(grep -q 'refusing to invent a date' <<<"$DRY" && echo 0 || echo 1)"
assert "a dangling ref is left to a human"  "$(grep -q 'HUMAN' <<<"$DRY" && echo 0 || echo 1)"
assert "the dangling ref names /close-project step 6" \
  "$(grep -q 'close-project step 6' <<<"$DRY" && echo 0 || echo 1)"

echo "== valid documents are not mentioned =="
assert "knowledge/findings/ok.md untouched"  "$(grep -q 'findings/ok.md' <<<"$DRY" && echo 1 || echo 0)"
assert "knowledge/services/ok.md untouched" "$(grep -q 'services/ok.md' <<<"$DRY" && echo 1 || echo 0)"
assert "the bundle's OWN knowledge/ is never called a mount" "$(grep -q 'knowledge mount' <<<"$DRY" && echo 1 || echo 0)"

echo "== --apply writes, and only the right things =="
cp projects/live/tasks/task-003-unterminated.md "$TMP/unterminated.pristine"
APPLY_RC=0
APPLY_OUT="$(bash "$MIGRATE" --apply 2>&1)" || APPLY_RC=$?
assert "Finding open became current"   "$(grep -q '^status: current' knowledge/findings/open.md && echo 0 || echo 1)"
assert "Finding active became current" "$(grep -q '^status: current' knowledge/findings/active.md && echo 0 || echo 1)"
assert "Finding gained a status"       "$(grep -q '^status: current' knowledge/findings/nostatus.md && echo 0 || echo 1)"
assert "Service current became active" "$(grep -q '^status: active' knowledge/services/current.md && echo 0 || echo 1)"
assert "task gained a timestamp"       "$(grep -q '^timestamp: 20' projects/live/tasks/task-001-nots.md && echo 0 || echo 1)"
assert "the dangling ref was NOT rewritten" \
  "$(grep -q '/projects/gone/tasks/task-009.md' projects/live/tasks/task-002-dangling.md && echo 0 || echo 1)"
assert "the untracked file was NOT given a date" \
  "$(grep -q '^timestamp:' knowledge/findings/untracked-nots.md && echo 1 || echo 0)"
assert "a valid Finding kept its status" "$(grep -q '^status: current' knowledge/findings/ok.md && echo 0 || echo 1)"
assert "frontmatter still closes properly" \
  "$([[ "$(grep -c '^---$' knowledge/findings/nostatus.md)" == 2 ]] && echo 0 || echo 1)"
assert "an unknown Finding status survived --apply" \
  "$(grep -q '^status: wibble' knowledge/findings/unsupported.md && echo 0 || echo 1)"
assert "an unknown Service status survived --apply" \
  "$(grep -q '^status: retired' knowledge/services/unsupported.md && echo 0 || echo 1)"
assert "a repaired file keeps its original mode" \
  "$([[ "$(mode_of knowledge/findings/open.md)" == "$MODE_BEFORE" ]] && echo 0 || echo 1)"
assert "no temp file was left behind" \
  "$(grep -q . <<<"$(find . -name '.migrate-bundle.*')" && echo 1 || echo 0)"
assert "the unterminated file is byte-identical to before" \
  "$(cmp -s "$TMP/unterminated.pristine" projects/live/tasks/task-003-unterminated.md && echo 0 || echo 1)"
assert "apply mode reports it SKIPPED" \
  "$(grep -q 'never closes' <<<"$(printf '%s\n' "$APPLY_OUT" | grep -A1 'task-003-unterminated')" && echo 0 || echo 1)"
assert "apply mode never prints FIXED for it" \
  "$(grep -q 'FIXED' <<<"$(printf '%s\n' "$APPLY_OUT" | grep -B1 'task-003-unterminated')" && echo 1 || echo 0)"
assert "--apply reports 0 FAILED writes"  "$(grep -q '0 FAILED' <<<"$APPLY_OUT" && echo 0 || echo 1)"
assert "--apply exits 0 when every write landed" "$([[ $APPLY_RC -eq 0 ]] && echo 0 || echo 1)"

echo "== a write that cannot land reports FAILED and exits 1 =="
# An unwritable directory makes the beside-the-target temp file impossible, so the
# write genuinely cannot happen. The run must say FAILED on stderr, must NOT print
# FIXED for that path, and must exit 1 — a caller reading stdout alone must never
# see a success it did not get.
mkdir -p knowledge/runbooks
doc knowledge/runbooks/locked.md '---' 'type: Finding' 'title: L' 'status: open' "timestamp: $TS" '---' 'body'
chmod 555 knowledge/runbooks
set +e
FAIL_OUT="$(bash "$MIGRATE" --apply 2>&1)"; FAIL_RC=$?
FAIL_STDOUT="$(bash "$MIGRATE" --apply 2>/dev/null)"
set -e
chmod 755 knowledge/runbooks
assert "a write that cannot land exits 1"     "$([[ $FAIL_RC -eq 1 ]] && echo 0 || echo 1)"
assert "it is reported as FAILED"             "$(grep -q 'FAILED' <<<"$FAIL_OUT" && echo 0 || echo 1)"
# The per-file FAILED line goes to stderr; the summary legitimately reports the
# count on stdout, so match the per-file shape, not the word.
assert "the per-file FAILED line goes to stderr" \
  "$(grep -qE '^  FAILED ' <<<"$FAIL_STDOUT" && echo 1 || echo 0)"
assert "the stderr stream carries the per-file FAILED line" \
  "$(grep -qE '^  FAILED ' <<<"$FAIL_OUT" && echo 0 || echo 1)"
assert "stdout never claims FIXED for it"     "$(grep -q 'FIXED' <<<"$(printf '%s\n' "$FAIL_STDOUT" | grep -B1 'locked.md')" && echo 1 || echo 0)"
assert "the unwritable file kept its status"  "$(grep -q '^status: open' knowledge/runbooks/locked.md && echo 0 || echo 1)"
assert "the summary counts the failure"       "$(grep -qE '[1-9][0-9]* FAILED' <<<"$FAIL_OUT" && echo 0 || echo 1)"
rm -f knowledge/runbooks/locked.md

echo "== idempotence =="
SECOND="$(bash "$MIGRATE" 2>&1)"
assert "a second run fixes nothing more" \
  "$(grep -q '0 would be fixed' <<<"$SECOND" && echo 0 || echo 1)"

echo "== the validator agrees, apart from what needs a human =="
set +e; VOUT="$(bash "$VALIDATE" 2>&1)"; set -e
assert "only the unestablished statuses still fail the enum check" \
  "$([[ "$(printf '%s' "$VOUT" | grep -c 'is not valid for type')" == 2 ]] && echo 0 || echo 1)"
assert "the dangling ref still errors" "$(grep -q 'dangling reference' <<<"$VOUT" && echo 0 || echo 1)"

echo "== refusing to run outside an instance root =="
mkdir -p "$TMP/x" && cd "$TMP/x"
set +e; bash "$MIGRATE" >/dev/null 2>&1; RC=$?; set -e
assert "exits 2 outside an instance root" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"

# =========================================================================================
# THE 3.0 LAYOUT STEP — its own bundle, because it moves the fixture out from under itself.
# =========================================================================================
. "$HERE/../plugin/scripts/bundle-paths.sh"

L="$TMP/layout"; mkdir -p "$L/projects/p/tasks" "$L/knowledge/findings"; cd "$L"
echo '{ "org": "x" }' > instance.config.json
echo '# Schema' > SCHEMA.md
echo '# Conventions' > CONVENTIONS.md
printf 'AWAITING.md\n/.board-live/\n/.tick-lock\nnode_modules/\n' > .gitignore
doc projects/p/tasks/task-001-x.md '---' 'type: Task' 'title: T' 'status: draft' "timestamp: $TS" '---' \
  'See [SCHEMA](/SCHEMA.md) and [CONVENTIONS](/CONVENTIONS.md).'
# BOTH FORMS, in one bundle: a document written before the move and one written after it.
doc knowledge/findings/both.md '---' 'type: Finding' 'title: F' 'status: current' \
  'lesson: one line' "timestamp: $TS" '---' \
  "Root form [S](/SCHEMA.md); new form [C](/$AB_CONVENTIONS)."
git init -q -b main . && git add -A && git -c user.email=a@b -c user.name=a commit -qm init
: > AWAITING.md   # gitignored, so git mv would refuse it
# A SYMLINKED document. The relink reads through it and renames a temp file over the
# target — which turns a human's link into a regular file, whether or not the content
# had anything to rewrite.
doc "$TMP/link-target.md" '---' 'type: Task' 'title: L' 'status: draft' "timestamp: $TS" '---' 'Linked.'
ln -s "$TMP/link-target.md" projects/p/tasks/task-002-linked.md

echo "== the layout step: report-only by default =="
DRY="$(bash "$MIGRATE" 2>&1)"
assert "it reports the move"           "$(grep -q "WOULD MOVE SCHEMA.md -> $AB_SCHEMA" <<<"$DRY" && echo 0 || echo 1)"
assert "the untracked file too"        "$(grep -q "WOULD MOVE AWAITING.md -> $AB_AWAITING" <<<"$DRY" && echo 0 || echo 1)"
assert "nothing actually moved"        "$([[ -f SCHEMA.md && ! -e $AB_SCHEMA ]] && echo 0 || echo 1)"

echo "== it refuses on a live lock, and prints the commands instead =="
: > .tick-lock
LOCKED="$(bash "$MIGRATE" --apply 2>&1)"
assert "REFUSED while a tick holds the lock" "$(grep -q 'REFUSED.*lock' <<<"$LOCKED" && echo 0 || echo 1)"
assert "the manual command list is printed"  "$(grep -q "git mv SCHEMA.md $AB_SCHEMA" <<<"$LOCKED" && echo 0 || echo 1)"
# `git mv` on a derived file fails with "not under version control", so the printed
# command has to make the same tracked/untracked decision the apply path makes.
assert "…with plain mv for the untracked one" "$(grep -q "  mv AWAITING.md $AB_AWAITING" <<<"$LOCKED" && echo 0 || echo 1)"
assert "and it moved nothing"                "$([[ -f SCHEMA.md ]] && echo 0 || echo 1)"
rm -f .tick-lock

echo "== it refuses a dirty TRACKED tree, but not untracked dirt =="
echo 'edited' >> CONVENTIONS.md
DIRTY="$(bash "$MIGRATE" --apply 2>&1)"
assert "REFUSED on a dirty tracked tree" "$(grep -q 'REFUSED.*tracked tree is dirty' <<<"$DIRTY" && echo 0 || echo 1)"
git add -A && git -c user.email=a@b -c user.name=a commit -qm edit
: > untracked-scratch.md
CLEANISH="$(bash "$MIGRATE" 2>&1)"
assert "untracked dirt is NOT a refusal"  "$(grep -q 'REFUSED' <<<"$CLEANISH" && echo 1 || echo 0)"
rm -f untracked-scratch.md

echo "== --apply moves, rewrites the ignores and relinks =="
OUT="$(bash "$MIGRATE" --apply 2>&1)"
assert "SCHEMA.md is at its new path"     "$([[ -f $AB_SCHEMA && ! -e SCHEMA.md ]] && echo 0 || echo 1)"
assert "git still tracks it there"        "$(git ls-files --error-unmatch -- "$AB_SCHEMA" >/dev/null 2>&1 && echo 0 || echo 1)"
assert "the gitignored file moved too"    "$([[ -f $AB_AWAITING && ! -e AWAITING.md ]] && echo 0 || echo 1)"
assert "…and git does not track THAT"     "$(git ls-files --error-unmatch -- "$AB_AWAITING" >/dev/null 2>&1 && echo 1 || echo 0)"
assert "no symlink was left behind"       "$([[ -z "$(find . -maxdepth 1 -type l)" ]] && echo 0 || echo 1)"
assert "the root ignore lines are gone"   "$(grep -qxE '/?(AWAITING\.md|\.board-live/|\.tick-lock)' .gitignore && echo 1 || echo 0)"
assert "a human's own ignore line stayed" "$(grep -qx 'node_modules/' .gitignore && echo 0 || echo 1)"
assert "the task doc's links were rewritten" \
  "$(grep -q "(/$AB_SCHEMA)" projects/p/tasks/task-001-x.md && grep -q "(/$AB_CONVENTIONS)" projects/p/tasks/task-001-x.md && echo 0 || echo 1)"
assert "a symlinked document is still a symlink" \
  "$([[ -L projects/p/tasks/task-002-linked.md ]] && echo 0 || echo 1)"

echo "== and the link checker is clean on a bundle that carried both forms =="
set +e; LV="$(bash "$VALIDATE" 2>&1)"; LV_RC=$?; set -e
assert "validate-bundle reports 0 errors"  "$(grep -q ', 0 errors,' <<<"$LV" && echo 0 || echo 1)"
assert "…and exits 0"                      "$([[ $LV_RC -eq 0 ]] && echo 0 || echo 1)"
assert "no link still names the old root"  "$(grep -rq '(/SCHEMA\.md\|(/CONVENTIONS\.md' projects knowledge && echo 1 || echo 0)"
assert "…and the already-new form is untouched" \
  "$(grep -q "(/$AB_CONVENTIONS)" knowledge/findings/both.md && echo 0 || echo 1)"

echo "== the layout step is idempotent =="
AGAIN="$(bash "$MIGRATE" 2>&1)"
assert "a migrated bundle says nothing about the layout" \
  "$(grep -q 'pre-3.0 layout' <<<"$AGAIN" && echo 1 || echo 0)"

echo "== a half-migrated bundle stops before the FIRST move =="
# Its own bundle: an occupied destination has to be caught while every source is still
# at the root, and a per-path guard would only see it after earlier paths had moved.
H="$TMP/half"; mkdir -p "$H"; cd "$H"
echo '{ "org": "x" }' > instance.config.json
echo '# Schema' > SCHEMA.md
echo '# Conventions' > CONVENTIONS.md
mkdir -p .board-live "$AB_BOARD_DIR"
HALF="$(bash "$MIGRATE" --apply 2>&1)"
assert "it names the occupied destination" \
  "$(grep -q 'STOPPED' <<<"$HALF" && grep -q ".board-live -> $AB_BOARD_DIR" <<<"$HALF" && echo 0 || echo 1)"
assert "and moved nothing at all"          "$([[ -f SCHEMA.md && -d .board-live && ! -e $AB_SCHEMA ]] && echo 0 || echo 1)"
assert "no source was nested inside it"    "$([[ ! -e $AB_BOARD_DIR/.board-live ]] && echo 0 || echo 1)"

echo "== both ledgers: TICK lines merge by timestamp instead of stopping =="
# Measured 2026-11-13: a tick kept writing the pre-3.0 root log.md, and the occupied
# destination then STOPPED this script. An append-only ledger has one right merge.
L="$TMP/ledgers"; mkdir -p "$L/$AB_DIR"; cd "$L"
echo '{ "org": "x" }' > instance.config.json; echo '# Schema' > "$AB_SCHEMA"
T1='* TICK 2026-11-12T21:23:30Z by me idle — fingerprint unchanged (tick-delta) · tick-a'
T2='* TICK 2026-11-12T21:33:29Z by me idle — fingerprint unchanged (tick-delta) · tick-b'
T3='* TICK 2026-11-12T22:42:49Z by me close: tick-b ended with no ledger entry'
T4='* TICK 2026-11-13T11:33:29Z by me idle — fingerprint unchanged (tick-delta) · tick-z'
printf '%s\n' '# Activity Log' '' '* **2026-11-12 — Project added** by x.' "$T1" "$T3" > "$AB_LEDGER"
printf '%s\n' "$T4" "$T2" "$T1" > log.md
git init -q -b main . && git add -A && git -c user.email=a@b -c user.name=a commit -qm init
WANT="$(printf '%s\n' '# Activity Log' '' '* **2026-11-12 — Project added** by x.' "$T1" "$T2" "$T3" "$T4")"
BEFORE_L="$(cat "$AB_LEDGER")"
LR="$(bash "$MIGRATE" --layout-only 2>&1)"
assert "report: WOULD MERGE, naming the two lines it lacks" "$(grep -q "WOULD MERGE log.md into $AB_LEDGER — 2 line(s)" <<<"$LR" && echo 0 || echo 1)"
assert "…and not STOPPED"                  "$(grep -q STOPPED <<<"$LR" && echo 1 || echo 0)"
assert "…and changed nothing"              "$([[ -f log.md && "$(cat "$AB_LEDGER")" == "$BEFORE_L" ]] && echo 0 || echo 1)"
mkdir -p "$(dirname "$AB_LOCK")"; : > "$AB_LOCK"
LK="$(bash "$MIGRATE" --layout-only --apply 2>&1)"
assert "a held lock still REFUSES, merging nothing" \
  "$(grep -q REFUSED <<<"$LK" && [[ -f log.md && "$(cat "$AB_LEDGER")" == "$BEFORE_L" ]] && echo 0 || echo 1)"
assert "…and prints no git mv onto the occupied ledger" "$(grep -q 'mv log.md' <<<"$LK" && echo 1 || echo 0)"
rm -f "$AB_LOCK"
LA="$(bash "$MIGRATE" --layout-only --apply 2>&1)"
assert "apply: MERGED"                     "$(grep -q "MERGED   log.md into $AB_LEDGER — 2 line(s)" <<<"$LA" && echo 0 || echo 1)"
assert "…in timestamp order, each line once, prose untouched" "$([[ "$(cat "$AB_LEDGER")" == "$WANT" ]] && echo 0 || echo 1)"
assert "…and the root file is gone, its delete staged" "$([[ ! -e log.md && "$(git diff --cached --name-status -- log.md)" == "D"*log.md ]] && echo 0 || echo 1)"
L2="$(bash "$MIGRATE" --layout-only 2>&1)"
assert "a second run has no layout left"   "$(grep -q 'pre-3.0 layout' <<<"$L2" && echo 1 || echo 0)"
git checkout -q HEAD -- log.md "$AB_LEDGER"; printf 'hand-written note\n' >> log.md
LP="$(bash "$MIGRATE" --layout-only --apply 2>&1)"
assert "a root line that is not a TICK line still STOPS" \
  "$(grep -q STOPPED <<<"$LP" && grep -q "log.md -> $AB_LEDGER" <<<"$LP" && echo 0 || echo 1)"
assert "…touching neither file"            "$([[ -f log.md && "$(cat "$AB_LEDGER")" == "$BEFORE_L" ]] && echo 0 || echo 1)"

# =========================================================================================
# THE .loopd RENAME — `.ai-bridge/` moves whole, with its ignore lines, its statusline pin
# and a mounted KB. The fixture is mounted through a copy of the scripts with AB_DIR set back
# to the old name, and read back through the plugin as it ships.
# =========================================================================================
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null LOOPD_KB_TIMEOUT=3
SCRIPTS="$HERE/../plugin/scripts"
. "$SCRIPTS/lib/statusline-cmd.sh"
OLD="$TMP/old-scripts"; cp -R "$SCRIPTS" "$OLD"
sed -i.bak 's|^AB_DIR=".loopd"$|AB_DIR=".ai-bridge"|' "$OLD/bundle-paths.sh"
assert "the old copy really resolves .ai-bridge" "$([[ "$(bash "$OLD/bundle-paths.sh" AB_DIR)" == .ai-bridge ]] && echo 0 || echo 1)"
assert "the plugin as shipped resolves .loopd"   "$([[ "$(bash "$SCRIPTS/bundle-paths.sh" AB_DIR)" == .loopd ]] && echo 0 || echo 1)"

KBW="$TMP/kb-work"; KBBARE="$TMP/kb.bare"
mkdir -p "$KBW/knowledge/findings" && doc "$KBW/knowledge/findings/kept.md" '---' 'type: Finding' 'title: K' 'status: current' 'provenance: human' "timestamp: $TS" '---' 'body'
git -C "$KBW" init -q -b main && git -C "$KBW" add -A && git -C "$KBW" commit -qm kb
git clone -q --bare "$KBW" "$KBBARE"
STALE="$TMP/_ai-bridge-old"   # the bundle's directory before someone renamed it

mk_rename() { # <dir> — a 3.x bundle: tracked state, derived state, a stale pin and a KB mount
  mkdir -p "$1/.ai-bridge/agents" "$1/.claude" && cd "$1"
  printf '{ "org": "x", "knowledge": { "repo": "%s", "path": "knowledge", "ref": "main" } }\n' "$KBBARE" > instance.config.json
  echo '# Schema' > .ai-bridge/SCHEMA.md; echo '# Log' > .ai-bridge/log.md
  printf '#!/usr/bin/env bash\nexit 0\n' > .claude/ai-bridge-statusline.sh
  printf '#!/usr/bin/env bash\nexit 0\n' > .claude/loopd-statusline.sh
  cat > .claude/settings.json <<JSON
{
  "statusLine": { "type": "command", "command": "bash $STALE/.claude/ai-bridge-statusline.sh", "refreshInterval": 5000 },
  "permissions": { "deny": [ "Bash(rm -rf /)", "Bash(terraform destroy:*)" ] },
  "\$schema": "the unconditional second layer behind the deny-destructive hook"
}
JSON
  cat > .gitignore <<'GI'
# Derived queue — rewritten by each /ai-bridge:dispatch tick (the ai-bridge-llm companion too).
/.ai-bridge/AWAITING.md
/.ai-bridge/.tick-lock
# >>> ai-bridge index ignore >>>
/.ai-bridge/index.md
# <<< ai-bridge index ignore <<<
/.ai-bridge/kb.git/
/knowledge/
node_modules/
GI
  git init -q -b main . && git add -A && git commit -qm init
  echo 'derived' > .ai-bridge/AWAITING.md
  bash "$OLD/kb-sync.sh" --instance . mount >/dev/null 2>&1
  git --git-dir=.ai-bridge/kb.git config core.worktree "$STALE/"
}
treesum() { find . \( -path ./.git/objects -o -path ./.loopd/.core-diff \) -prune -o -type f -print | LC_ALL=C sort | xargs shasum 2>/dev/null; git rev-parse HEAD; }

mk_rename "$TMP/rename"; R="$(pwd)"
assert "the fixture mounted a KB at .ai-bridge/kb.git" "$([[ -d .ai-bridge/kb.git && -f knowledge/findings/kept.md ]] && echo 0 || echo 1)"
assert "…which git status cannot see"  "$([[ -z "$(git status --porcelain)" ]] && echo 0 || echo 1)"
GI_REFS="$(grep -c ai-bridge .gitignore)"; SET_BEFORE="$(jq -S 'del(.statusLine.command)' .claude/settings.json)"

echo "== the rename: the dry run is the default, writes nothing and names everything =="
BEFORE="$(treesum)"; RD="$(bash "$MIGRATE" 2>&1)"
assert "a dry run wrote nothing"                "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"
assert "it names the directory move"            "$(grep -q 'WOULD MOVE .ai-bridge -> .loopd' <<<"$RD" && echo 0 || echo 1)"
assert "it names every ignore-line rewrite"     "$([[ "$(printf '%s\n' "$RD" | grep -c 'WOULD REWRITE .gitignore:')" == "$GI_REFS" ]] && echo 0 || echo 1)"
assert "it names the pin rewrite, to the pinned form" "$(grep -qF "WOULD REPIN  .claude/settings.json: bash $STALE/.claude/ai-bridge-statusline.sh -> $SL_COMMAND" <<<"$RD" && echo 0 || echo 1)"
assert "it says how the KB mount is handled"    "$(grep -q 'WOULD KEEP  .ai-bridge/kb.git' <<<"$RD" && grep -qF "WOULD SET   .loopd/kb.git core.worktree $STALE/ -> $R" <<<"$RD" && echo 0 || echo 1)"

echo "== --apply: ignores first, then the move, then the mount and one commit =="
RA_RC=0; RA="$(bash "$MIGRATE" --apply 2>&1)" || RA_RC=$?
assert "--apply exits 0"                        "$([[ $RA_RC -eq 0 ]] && echo 0 || echo 1)"
assert ".gitignore holds 0 ai-bridge references" "$([[ "$(grep -c ai-bridge .gitignore || true)" == 0 ]] && echo 0 || echo 1)"
assert "…and was rewritten BEFORE the move"     "$(grep -q REWROTE <<<"$(head -1 <<<"$(printf '%s\n' "$RA" | grep -nE 'REWROTE|MOVED')")" && echo 0 || echo 1)"
assert "the derived files are still ignored"    "$(git check-ignore -q .loopd/AWAITING.md && git check-ignore -q .loopd/kb.git && echo 0 || echo 1)"
assert "a human's own ignore line stayed"       "$(grep -qx 'node_modules/' .gitignore && echo 0 || echo 1)"
assert ".ai-bridge/ is gone, .loopd/ holds it"  "$([[ ! -e .ai-bridge && -f .loopd/SCHEMA.md && -f .loopd/AWAITING.md ]] && echo 0 || echo 1)"
assert "git followed the move"                  "$(grep -qx init <<<"$(git log --follow --format=%s -- .loopd/SCHEMA.md)" && echo 0 || echo 1)"
assert "the pin is the one lib/statusline-cmd.sh pins" "$([[ "$(jq -r .statusLine.command .claude/settings.json)" == "$SL_COMMAND" ]] && echo 0 || echo 1)"
assert "…naming no absolute path, and its shim exists" "$([[ "$(jq -r .statusLine.command .claude/settings.json)" != *"$R"* && -f .claude/loopd-statusline.sh ]] && echo 0 || echo 1)"
assert "nothing else in settings.json moved"    "$([[ "$(jq -S 'del(.statusLine.command)' .claude/settings.json)" == "$SET_BEFORE" ]] && echo 0 || echo 1)"
assert ".loopd/kb.git exists"                   "$([[ -d .loopd/kb.git ]] && echo 0 || echo 1)"
assert "its core.worktree names the new root"   "$([[ "$(git --git-dir=.loopd/kb.git config core.worktree)" == "$R" ]] && echo 0 || echo 1)"
set +e; KS="$(bash "$SCRIPTS/kb-sync.sh" --instance . status 2>&1)"; KS_RC=$?
KP="$(bash "$SCRIPTS/kb-sync.sh" --instance . pull 2>&1)"; KP_RC=$?; set -e
assert "kb-sync.sh status exits 0"              "$([[ $KS_RC -eq 0 ]] && echo 0 || echo 1)"
assert "kb-sync.sh pull merges, not warns"      "$([[ $KP_RC -eq 0 ]] && ! grep -q 'not checked out' <<<"$KP" && echo 0 || echo 1)"
assert "git status --porcelain is empty"        "$([[ -z "$(git status --porcelain)" ]] && echo 0 || echo 1)"

echo "== then the plugin as shipped reads it: every AB_* path is under .loopd/ =="
NOT_UNDER="$(bash "$SCRIPTS/bundle-paths.sh" | awk -F= '$2 != ".loopd" && index($2, ".loopd/") != 1 { print $1 }')"
assert "bundle-paths.sh resolves every key under .loopd/" "$([[ -z "$NOT_UNDER" ]] && echo 0 || echo 1)"
assert "…and the files the fixture held are there"     "$([[ -f $AB_SCHEMA && -f $AB_LEDGER && -f $AB_AWAITING ]] && echo 0 || echo 1)"
assert "…and the bundle does not read as unmigrated"   "$(ab_unmigrated . && echo 1 || echo 0)"

echo "== a second run changes nothing and says so =="
BEFORE="$(treesum)"; R2D="$(bash "$MIGRATE" 2>&1)"; R2A="$(bash "$MIGRATE" --apply 2>&1)"
assert "the dry run reports no pending moves"   "$(grep -q 'WOULD' <<<"$R2D" && echo 1 || echo 0)"
assert "--apply wrote nothing"                  "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"
assert "the output says already migrated"       "$(grep -q 'already migrated' <<<"$R2A" && echo 0 || echo 1)"

echo "== the refusals: an occupied .loopd/, a broken settings.json, an unpushed KB =="
O="$TMP/occupied"; mk_rename "$O"; mkdir -p .loopd && echo mine > .loopd/keep.md
BEFORE="$(treesum)"; OC="$(bash "$MIGRATE" --apply 2>&1)"
assert "layout_conflicts STOPS an occupied .loopd/" "$(grep -q 'STOPPED' <<<"$OC" && grep -q '.ai-bridge -> .loopd' <<<"$OC" && echo 0 || echo 1)"
assert "…and nothing was written or overwritten"    "$([[ "$BEFORE" == "$(treesum)" && -d .ai-bridge/kb.git ]] && echo 0 || echo 1)"
J="$TMP/badjson"; mk_rename "$J"; echo '{ "permissions": ' > .claude/settings.json; git commit -qam broken
BEFORE="$(treesum)"; JS="$(bash "$MIGRATE" --apply 2>&1)"
assert "a settings.json that does not parse is REFUSED" "$(grep -q 'REFUSED.*settings.json' <<<"$JS" && echo 0 || echo 1)"
assert "…and nothing was written"                   "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"
U="$TMP/unpushed"; mk_rename "$U"; echo more >> knowledge/findings/kept.md
git --git-dir=.ai-bridge/kb.git --work-tree=. commit -qam local
BEFORE="$(treesum)"; UP="$(bash "$MIGRATE" --apply 2>&1)"
assert "an unpushed KB commit is REFUSED"           "$(grep -q 'REFUSED.*unpushed' <<<"$UP" && echo 0 || echo 1)"
assert "…and nothing was written"                   "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"

echo "== a pre-3.0 bundle that already holds .ai-bridge/ reaches .loopd/ whole, in two runs =="
P="$TMP/pre3"; mkdir -p "$P/.ai-bridge/seed-base" && cd "$P"
echo '{ "org": "x" }' > instance.config.json
echo '# Schema' > SCHEMA.md; echo '# Log' > log.md; echo v > .ai-bridge/seed-base/VERSION
git init -q -b main . && git add -A && git commit -qm init
P1="$(bash "$MIGRATE" --apply 2>&1)"
assert "the root files go INTO .ai-bridge/, not beside it" "$([[ -f .ai-bridge/SCHEMA.md && -f .ai-bridge/log.md && ! -e .loopd ]] && echo 0 || echo 1)"
assert "…and the rename waits for the commit"            "$(grep -q 'waits until the layout move' <<<"$P1" && echo 0 || echo 1)"
git commit -qam layout
P2_RC=0; bash "$MIGRATE" --apply >/dev/null 2>&1 || P2_RC=$?
assert "the second run renames, exit 0"                  "$([[ $P2_RC -eq 0 && ! -e .ai-bridge && -f $AB_SCHEMA && -f $AB_LEDGER && -f .loopd/seed-base/VERSION ]] && echo 0 || echo 1)"

# =========================================================================================
# --layout-only — the two directory steps and NOTHING about content. Three bundles needed
# the rename on 2026-10-05 and got 865 and 341 content edits in a mounted knowledge/ with it.
# =========================================================================================
mk_lo() { # <dir> — a 3.x bundle with its OWN knowledge/ and one Finding the content pass would repair
  mkdir -p "$1/.ai-bridge" "$1/knowledge/findings" && cd "$1"
  echo '{ "org": "x" }' > instance.config.json
  echo '# Schema' > .ai-bridge/SCHEMA.md
  printf '/.ai-bridge/AWAITING.md\n' > .gitignore
  doc knowledge/findings/open.md '---' 'type: Finding' 'title: F' 'status: open' "timestamp: $TS" '---' 'body'
  git init -q -b main . && git add -A && git commit -qm init
}
# The ordinary summary shapes, either mode. A layout-only run must print NEITHER: a reader
# who sees "0 need a human" would take it for a clean content pass.
content_summary() { grep -cE '^migrate-bundle: [0-9]+ (fixed|would be fixed),' <<<"$1" || true; }

echo "== --layout-only without --apply reports the directory steps and nothing else =="
mk_lo "$TMP/lo"
BEFORE="$(treesum)"; LD_RC=0; LD="$(bash "$MIGRATE" --layout-only 2>&1)" || LD_RC=$?
assert "it exits 0"                              "$([[ $LD_RC -eq 0 ]] && echo 0 || echo 1)"
assert "it wrote nothing"                        "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"
assert "it names the directory move"             "$(grep -q 'WOULD MOVE .ai-bridge -> .loopd' <<<"$LD" && echo 0 || echo 1)"
assert "it says nothing about the Finding"       "$(grep -q 'findings/open.md' <<<"$LD" && echo 1 || echo 0)"
assert "it prints no WOULD FIX at all"           "$(grep -q 'WOULD FIX' <<<"$LD" && echo 1 || echo 0)"
assert "it says content was NOT checked"         "$(grep -q 'content NOT checked' <<<"$LD" && echo 0 || echo 1)"
assert "the summary is not the content one"      "$([[ "$(content_summary "$LD")" == 0 ]] && echo 0 || echo 1)"
assert "it points at --layout-only --apply"      "$(grep -q 'migrate-bundle.sh --layout-only --apply$' <<<"$LD" && echo 0 || echo 1)"

echo "== --layout-only --apply moves and commits the directory, and the Finding is untouched =="
LA_RC=0; LA="$(bash "$MIGRATE" --layout-only --apply 2>&1)" || LA_RC=$?
assert "it exits 0"                              "$([[ $LA_RC -eq 0 ]] && echo 0 || echo 1)"
assert ".ai-bridge/ is gone, .loopd/ holds it"   "$([[ ! -e .ai-bridge && -f .loopd/SCHEMA.md ]] && echo 0 || echo 1)"
assert "the move is committed"                   "$([[ -z "$(git status --porcelain)" ]] && grep -q 'move .ai-bridge/ to .loopd/' <<<"$(git log -1 --format=%s)" && echo 0 || echo 1)"
assert "the Finding still says open"             "$(grep -qx 'status: open' knowledge/findings/open.md && echo 0 || echo 1)"
assert "nothing was reported FIXED"              "$(grep -q 'FIXED' <<<"$LA" && echo 1 || echo 0)"
assert "it says content was NOT checked"         "$(grep -q 'content NOT checked' <<<"$LA" && echo 0 || echo 1)"
assert "the summary is not the content one"      "$([[ "$(content_summary "$LA")" == 0 ]] && echo 0 || echo 1)"
assert "…and names the content report as the next step" "$(grep -q 'migrate-bundle.sh$' <<<"$LA" && echo 0 || echo 1)"
LN="$(bash "$MIGRATE" 2>&1)"
assert "the content pass still finds the Finding afterwards" "$(grep -q "Finding status 'open' -> current" <<<"$LN" && echo 0 || echo 1)"

echo "== --layout-only on a migrated bundle says so and exits 0 =="
BEFORE="$(treesum)"; LM_RC=0; LM="$(bash "$MIGRATE" --layout-only --apply 2>&1)" || LM_RC=$?
assert "it exits 0"                              "$([[ $LM_RC -eq 0 ]] && echo 0 || echo 1)"
assert "it says already migrated"                "$(grep -q 'already migrated' <<<"$LM" && echo 0 || echo 1)"
assert "and wrote nothing"                       "$([[ "$BEFORE" == "$(treesum)" ]] && echo 0 || echo 1)"

echo "== --layout-only keeps the refusals: a dirty tracked tree =="
mk_lo "$TMP/lo-dirty"; echo edited >> .ai-bridge/SCHEMA.md
BEFORE="$(treesum)"; LR="$(bash "$MIGRATE" --layout-only --apply 2>&1 || true)"
assert "REFUSED on a dirty tracked tree"         "$(grep -q 'REFUSED.*tracked tree is dirty' <<<"$LR" && echo 0 || echo 1)"
assert "and moved nothing"                       "$([[ "$BEFORE" == "$(treesum)" && -d .ai-bridge ]] && echo 0 || echo 1)"
assert "the summary counts the refusal, not content" "$(grep -q 'directory steps reported, 1 need a human; content NOT checked' <<<"$(bash "$MIGRATE" --layout-only 2>&1)" && echo 0 || echo 1)"
assert "--help lists the flag"                   "$(grep -q -- '--layout-only' <<<"$(bash "$MIGRATE" --help 2>&1)" && echo 0 || echo 1)"
assert "an unknown flag is still usage, exit 2"  "$(bash "$MIGRATE" --layout >/dev/null 2>&1; [[ $? -eq 2 ]] && echo 0 || echo 1)"

echo "== a MOUNTED knowledge/ is skipped by name in both modes, never repaired here =="
# $R is the renamed bundle above, its knowledge/ a mount of $KBBARE. A Finding written into
# the mount is another repository's file: the report names it SKIPPED with the reason, and
# --apply leaves every byte of it alone.
cd "$R"; doc knowledge/findings/theirs.md '---' 'type: Finding' 'title: T' 'status: open' '---' 'body'
MD="$(bash "$MIGRATE" 2>&1)"
assert "the report says knowledge/ lives in a mount" "$(grep -q 'SKIPPED  knowledge/ (2 document(s))' <<<"$MD" && grep -q 'lives in a knowledge mount; repair it from that repository' <<<"$MD" && echo 0 || echo 1)"
assert "and never offers to fix the mounted Finding" "$(grep -q 'findings/theirs.md' <<<"$MD" && echo 1 || echo 0)"
assert "the summary counts them as skipped"       "$(grep -q '0 would be fixed, 0 need a human, 2 skipped' <<<"$MD" && echo 0 || echo 1)"
MA_RC=0; MA="$(bash "$MIGRATE" --apply 2>&1)" || MA_RC=$?
assert "--apply exits 0"                          "$([[ $MA_RC -eq 0 ]] && echo 0 || echo 1)"
assert "the mounted Finding is untouched"         "$(grep -qx 'status: open' knowledge/findings/theirs.md && ! grep -q '^provenance:' knowledge/findings/theirs.md && echo 0 || echo 1)"
assert "nothing was reported FIXED"               "$(grep -q 'FIXED' <<<"$MA" && echo 1 || echo 0)"
rm -f knowledge/findings/theirs.md
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL   # provenance below names its own authors

# =========================================================================================
# PROVENANCE — from git history. A doubt lands on human; an author git cannot name lands on
# NOTHING. Measured 2026-10-05: the one human commit that moved knowledge/ out of a bundle —
# deleting every file from its tree — made 291 of 334 role documents `mixed`, and 865 wrong
# values reached a shared repository. A delete, a pure rename and a person's bulk commit
# (more than 50 Markdown documents) are therefore not touches.
# =========================================================================================
V="$TMP/prov"; mkdir -p "$V/knowledge"/{findings,services,teams,runbooks,references}; cd "$V"
echo '{ "org": "x" }' > instance.config.json
git init -q -b main .
as() { local who="$1"; shift; git add -A && git -c user.email=a@b -c user.name="$who" -c commit.gpgsign=false commit -qm "$*"; }
kdoc() { doc "knowledge/$1.md" '---' "type: $2" 'title: X' ${3:+"$3"} "timestamp: $TS" '---' "${4:-body}"; }
kdoc findings/machine Finding 'status: current'
kdoc findings/body Finding 'status: current' 'provenance: human'
kdoc references/old Reference 'status: current'
kdoc findings/dirty Finding 'status: current'
kdoc findings/already Finding 'status: current'; sed -i.bak 's/^status: current$/status: current\nprovenance: human/' knowledge/findings/already.md
kdoc runbooks/bot Runbook 'provenance: bot'; rm -f knowledge/findings/*.bak
kdoc services/edited Service 'status: active'
kdoc findings/swept Finding 'status: current'
kdoc findings/moved Finding 'status: current'
# A body no sibling shares, and longer than the frontmatter: with less than half in common,
# --follow cannot read the restore below as a COPY of a look-alike, and the delete stays in view.
kdoc findings/restored Finding 'status: current' "$(printf 'restored line %d of its own\n' 1 2 3 4 5 6 7 8 9 10)"
as cataloguer add
git mv knowledge/references/old.md knowledge/references/renamed.md && as cataloguer rename
echo 'a person was here' >> knowledge/services/edited.md && as "A Person" edit
kdoc teams/person Team && as "A Person" add
kdoc runbooks/claude Runbook && as Claude add
# Sixty labelled documents: a commit over them is BULK, and none of them is ever reported.
for ((i=1; i<=60; i++)); do kdoc "references/bulk-$i" Reference 'provenance: machine'; done
as cataloguer "catalogue sixty references"
# A person's sweep over all sixty and one role document — a bulk edit is not a touch.
for f in knowledge/references/bulk-*.md knowledge/findings/swept.md; do echo 'relinked' >> "$f"; done
as "A Person" "relink 61 documents"
# A person deletes ONE role document and a role restores it: a delete is never a touch, bulk or not.
git rm -q knowledge/findings/restored.md && as "A Person" "drop one"
git checkout -q HEAD~1 -- knowledge/findings/restored.md && as cataloguer restore
# THE PRE-MOUNT SHAPE: knowledge/ leaves the bundle in one human commit that deletes every
# file, and a mount puts the same files back on disk — untracked here, with a D in their past.
git rm -q knowledge/references/bulk-*.md knowledge/findings/moved.md && as "A Person" "knowledge/ moves to a mounted repository"
kdoc findings/moved Finding 'status: current'
echo 'pending' >> knowledge/findings/dirty.md
kdoc findings/untracked Finding 'status: current'
line() { printf '%s\n' "$1" | grep -A1 "knowledge/$2.md" | tail -1; }
UNKNOWABLE='provenance unknowable from git'

echo "== provenance: the report classifies from git, and writes nothing =="
PD="$(bash "$MIGRATE" 2>&1)"
assert "a role-created, untouched document is machine" "$(grep -q -- '-> machine (created by cataloguer' <<<"$(line "$PD" findings/machine)" && echo 0 || echo 1)"
assert "a rename is followed, not read as unknowable" "$(grep -q -- '-> machine' <<<"$(line "$PD" references/renamed)" && echo 0 || echo 1)"
assert "a person's later edit makes it mixed" "$(grep -q -- '-> mixed (created by cataloguer, later edited by A Person)' <<<"$(line "$PD" services/edited)" && echo 0 || echo 1)"
assert "an uncommitted edit makes it mixed" "$(grep -q -- '-> mixed' <<<"$(line "$PD" findings/dirty)" && echo 0 || echo 1)"
# person.md and claude.md are near-copies of role-created files: --follow alone calls them COPIES.
assert "a person's document is human, not its look-alike's" "$(grep -q -- '-> human (created by A Person)' <<<"$(line "$PD" teams/person)" && echo 0 || echo 1)"
assert "a non-role name (Claude) is human" "$(grep -q -- '-> human' <<<"$(line "$PD" runbooks/claude)" && echo 0 || echo 1)"
assert "a value outside the set is held for a human" "$(grep -q "provenance 'bot' is not machine|mixed|human" <<<"$PD" && echo 0 || echo 1)"
assert "an existing value is never re-derived" "$(grep -q 'findings/already.md' <<<"$PD" && echo 1 || echo 0)"

echo "== provenance: a delete, a rename and a person's bulk commit are not touches =="
assert "the role document deleted with knowledge/ and put back by a mount is machine, not mixed" \
  "$(grep -q -- '-> machine (created by cataloguer, no other author)' <<<"$(line "$PD" findings/moved)" && echo 0 || echo 1)"
assert "a single human delete, then a role restore, is machine" \
  "$(grep -q -- '-> machine (created by cataloguer' <<<"$(line "$PD" findings/restored)" && echo 0 || echo 1)"
assert "a person's 61-document sweep is not an edit of any one of them" \
  "$(grep -q -- '-> machine (created by cataloguer' <<<"$(line "$PD" findings/swept)" && echo 0 || echo 1)"
assert "…while a person's one-file edit still is (both directions)" "$(grep -q -- '-> mixed' <<<"$(line "$PD" services/edited)" && echo 0 || echo 1)"
assert "the sixty labelled documents are never mentioned" "$(grep -q 'references/bulk-' <<<"$PD" && echo 1 || echo 0)"

echo "== provenance: an author git cannot name is SKIPPED, never written as human =="
assert "a file git does not know is SKIPPED" "$(grep -q 'SKIPPED  knowledge/findings/untracked.md' <<<"$PD" && echo 0 || echo 1)"
assert "…with the unknowable wording"       "$(grep -q -- "$UNKNOWABLE — git has no commit that wrote it" <<<"$(line "$PD" findings/untracked)" && echo 0 || echo 1)"
assert "…and never a WOULD FIX"              "$(grep -q 'WOULD FIX knowledge/findings/untracked.md' <<<"$PD" && echo 1 || echo 0)"
assert "the tally counts each class and the unknowable apart" \
  "$(grep -qx 'provenance: 6 machine, 2 mixed, 2 human; 1 unknowable, skipped with no value written.' <<<"$PD" && echo 0 || echo 1)"

echo "== provenance: a squashed import by a person is unknowable, a small one is theirs =="
W="$TMP/import"; mkdir -p "$W/knowledge/findings" && cd "$W"
echo '{ "org": "x" }' > instance.config.json
git init -q -b main .
for ((i=1; i<=60; i++)); do kdoc "findings/import-$i" Finding 'provenance: human'; done
kdoc findings/imported Finding 'status: current'
as "An Importer" "import the bundle's knowledge base (61 files)"
ID="$(bash "$MIGRATE" 2>&1)"
assert "the imported document is SKIPPED, not labelled" "$(grep -q 'SKIPPED  knowledge/findings/imported.md' <<<"$ID" && echo 0 || echo 1)"
assert "…naming the bulk commit and its size" \
  "$(grep -q -- "$UNKNOWABLE — its only history is a bulk commit by An Importer (61 documents)" <<<"$(line "$ID" findings/imported)" && echo 0 || echo 1)"
assert "the tally has nothing to write"  "$(grep -qx 'provenance: 0 machine, 0 mixed, 0 human; 1 unknowable, skipped with no value written.' <<<"$ID" && echo 0 || echo 1)"
IA_RC=0; IA="$(bash "$MIGRATE" --apply 2>&1)" || IA_RC=$?
assert "--apply exits 0 and reports it skipped" "$([[ $IA_RC -eq 0 ]] && grep -q '0 fixed, 0 left for a human, 1 skipped' <<<"$IA" && echo 0 || echo 1)"
assert "and wrote NO provenance into it"      "$(grep -q '^provenance:' knowledge/findings/imported.md && echo 1 || echo 0)"
set +e; IV="$(bash "$VALIDATE" 2>&1)"; set -e
assert "the validator's error is left standing, as for a date" "$(grep -q 'requires provenance' <<<"$(printf '%s\n' "$IV" | grep -A1 'ERROR  knowledge/findings/imported.md')" && echo 0 || echo 1)"
cd "$V"

echo "== provenance: NON-VACUITY — the old derivation, built from the shipped script, fails these =="
# One mutant, two edits: the D/R100 filter removed and the bulk threshold out of reach — which is
# the derivation as it shipped. Each assertion above that it fails is one the fix is answering for.
MUT="$TMP/mutant"; cp -R "$SCRIPTS" "$MUT"
sed -i.bak -e 's/^BULK_DOCS=50$/BULK_DOCS=1000000/' -e 's/ \&\& \$1 != "D" \&\& \$1 != "R100"//' "$MUT/migrate-bundle.sh"
assert "the mutant differs from the shipped script"  "$(cmp -s "$MUT/migrate-bundle.sh" "$MIGRATE" && echo 1 || echo 0)"
MD="$(bash "$MUT/migrate-bundle.sh" 2>&1)"
assert "mutant: the moved document reads mixed (the 2026-10-05 defect)" "$(grep -q -- '-> mixed (created by cataloguer, later edited by A Person)' <<<"$(line "$MD" findings/moved)" && echo 0 || echo 1)"
assert "mutant: the restored document reads mixed" "$(grep -q -- '-> mixed' <<<"$(line "$MD" findings/restored)" && echo 0 || echo 1)"
assert "mutant: the swept document reads mixed"    "$(grep -q -- '-> mixed' <<<"$(line "$MD" findings/swept)" && echo 0 || echo 1)"
MI="$(cd "$W" && bash "$MUT/migrate-bundle.sh" 2>&1)"
assert "mutant: the import reads human (created by An Importer), a value on disk" "$(grep -q -- '-> human (created by An Importer)' <<<"$(line "$MI" findings/imported)" && echo 0 || echo 1)"

echo "== provenance: without commit-as.sh there is no role list, so nothing is machine =="
mkdir -p "$TMP/lonely/lib" && cp "$MIGRATE" "$HERE/../plugin/scripts/bundle-paths.sh" "$TMP/lonely/" \
  && cp "$HERE/../plugin/scripts/lib/statusline-cmd.sh" "$TMP/lonely/lib/"
LD="$(bash "$TMP/lonely/migrate-bundle.sh" 2>&1)"
assert "every document git can name falls to human, the rest to nothing" "$(grep -qx 'provenance: 0 machine, 0 mixed, 10 human; 1 unknowable, skipped with no value written.' <<<"$LD" && echo 0 || echo 1)"

echo "== provenance: --apply writes inside the frontmatter, and the validator agrees =="
bash "$MIGRATE" --apply >/dev/null 2>&1 || true
fmp() { awk '/^---$/{n++; next} n==1 && /^provenance:/{sub(/^provenance: */,""); print}' "knowledge/$1.md"; }
assert "machine written" "$([[ "$(fmp findings/machine)" == machine ]] && echo 0 || echo 1)"
assert "mixed written" "$([[ "$(fmp services/edited)" == mixed ]] && echo 0 || echo 1)"
assert "human written" "$([[ "$(fmp teams/person)" == human ]] && echo 0 || echo 1)"
assert "machine written for the moved, restored and swept documents" "$([[ "$(fmp findings/moved)$(fmp findings/restored)$(fmp findings/swept)" == machinemachinemachine ]] && echo 0 || echo 1)"
assert "NOTHING written for the untracked document" "$([[ -z "$(fmp findings/untracked)" ]] && echo 0 || echo 1)"
assert "the field landed inside the --- block, not after a body line" "$([[ "$(fmp findings/body)" == machine ]] && grep -qx 'provenance: human' knowledge/findings/body.md && echo 0 || echo 1)"
assert "the out-of-set value survived" "$(grep -qx 'provenance: bot' knowledge/runbooks/bot.md && echo 0 || echo 1)"
assert "the existing human label survived" "$([[ "$(fmp findings/already)" == human ]] && echo 0 || echo 1)"
set +e; PV="$(bash "$VALIDATE" 2>&1)"; set -e
assert "only the out-of-set value and the unknowable one still error" "$([[ "$(printf '%s\n' "$PV" | grep -c 'provenance')" == 2 ]] && echo 0 || echo 1)"
SECOND_PD="$(bash "$MIGRATE" 2>&1)"
assert "a second run derives nothing new" "$(grep -q 'provenance missing ->' <<<"$SECOND_PD" && echo 1 || echo 0)"
assert "…and still names the unknowable one, skipped" "$(grep -q -- "$UNKNOWABLE" <<<"$(line "$SECOND_PD" findings/untracked)" && echo 0 || echo 1)"

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
