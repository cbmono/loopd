#!/usr/bin/env bash
# iced — the board is on hold (owner's decision, 2026-10-05). `run.sh --iced`, the nightly
# workflow and any PR whose diff names this file's subject still run it. Thaw: delete these lines.
#
# board-in-repo.test.sh — the board's ignore lines a stamp still writes, kept one release
# after the page was deleted (D8, remove-web-board/task-004), asserted behaviourally.
#
# `/board.html` is NOT tracked, and the migration that took it out of the bundles is
# asserted with `git check-ignore`, not by grepping for prose. Instances exist carrying the
# `!/board.html` un-ignore an older era appended, and init-bundle.sh never removes a line
# from a live instance's .gitignore — so it appends `/board.html` and leans on git's own
# last-match-wins rule; the ORDERING is the mechanism. The tracked FILE is a different
# question: it is derived output, so the stamp drops it from the index and from disk, once,
# and says so.
#
# Section 3 holds what moved here from the deleted board harnesses (D16): the bundle-paths
# literals for the page directory and the other-owners cache, spelled once in what a stamped
# .gitignore inherits (from board-output-path.test.sh and per-owner-board.test.sh).
#
# ok() follows this directory's convention: it compares actual to expected.
set -uo pipefail

# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$(dirname "$0")/../plugin/scripts/bundle-paths.sh"

TPLSRC="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/board-in-repo.XXXXXX")" || {
  echo "board-in-repo.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

# A copy of the template, so install.sh's own worktree-refusal guard never fires (it
# inspects its own dirname's .git, and this copy has none). Same shape as
# index-ignore-restamp.test.sh.
TPL="$TMP/tpl"; mkdir -p "$TPL"
( cd "$TPLSRC" && git ls-files . ) | while IFS= read -r f; do
  [ -n "$f" ] || continue
  mkdir -p "$TPL/$(dirname "$f")"; cp "$TPLSRC/$f" "$TPL/$f" 2>/dev/null || true
done
chmod +x "$TPL/plugin/scripts/init-bundle.sh" "$TPL"/plugin/scripts/*.sh 2>/dev/null || true

ignored() { # <dir> <path> -> yes if git says the path is ignored there
  ( cd "$1" && git init -q . >/dev/null 2>&1 || true; git check-ignore -q "$2" ) \
    && echo yes || echo no
}

# =======================================================================================
echo "== 1. seed/.gitignore ignores board.html =="
# =======================================================================================
# The seed file is the contract for every instance stamped from now on. Checked through
# git rather than by grepping the file: a `!/board.html` un-ignore could return in a form
# the grep missed, and only git decides what git tracks.
SEEDED="$TMP/seeded"; mkdir -p "$SEEDED" "$SEEDED/$AB_DIR"
cp "$TPL/plugin/seed/.gitignore" "$SEEDED/.gitignore"
: > "$SEEDED/board.html"
ok "a repo seeded from seed/ ignores board.html"        "$(ignored "$SEEDED" board.html)" yes
# The neighbours must keep their ignores — flipping one line must not have flipped three.
: > "$SEEDED/$AB_SNAPSHOT"; mkdir -p "$SEEDED/$AB_BOARD_DIR"; : > "$SEEDED/$AB_BOARD_DIR/board.html"
ok "…SNAPSHOT.json is still ignored"                     "$(ignored "$SEEDED" "$AB_SNAPSHOT")" yes
ok "…and the live board page still is too"               "$(ignored "$SEEDED" "$AB_BOARD_DIR/board.html")" yes

# =======================================================================================
echo "== 2. a re-stamp re-ignores board.html and drops the tracked file =="
# =======================================================================================
# A stamp, then the PREVIOUS era's shape put back by hand — an `!/board.html` un-ignore and
# a committed page. This is the shape every existing instance is in right now, and it must
# not be simulated away.
LEGACY="$TMP/legacy"; mkdir -p "$LEGACY"
git -C "$LEGACY" init -q . >/dev/null 2>&1
git -C "$LEGACY" config user.email fixture@example.invalid
git -C "$LEGACY" config user.name fixture
bash "$TPL/plugin/scripts/init-bundle.sh" "$LEGACY" >"$TMP/outL1" 2>&1
printf '\nboard.html\n!/board.html\n' >> "$LEGACY/.gitignore"
printf '<!doctype html>\n' > "$LEGACY/board.html"
git -C "$LEGACY" add -f .gitignore board.html >/dev/null 2>&1
git -C "$LEGACY" commit -qm fixture >/dev/null 2>&1
ok "the legacy shape really does track board.html" \
  "$(yes_if git -C "$LEGACY" ls-files --error-unmatch board.html)" yes
ok "…and git does NOT ignore it there yet"               "$(ignored "$LEGACY" board.html)" no

bash "$TPL/plugin/scripts/init-bundle.sh" --verbose "$LEGACY" >"$TMP/outL2" 2>&1
ok "a re-stamp appends the ignore"           "$(yes_if grep -qxF '/board.html' "$LEGACY/.gitignore")" yes
ok "…and git now reports board.html as ignored"          "$(ignored "$LEGACY" board.html)" yes
# The migration must never remove a line from a live instance's .gitignore.
ok "…the old un-ignore is left in place"     "$(yes_if grep -qxF '!/board.html' "$LEGACY/.gitignore")" yes
# The FILE is a separate question from the PATTERN, and both directions are asserted:
# untracked in the index, and gone from disk, with a line saying so.
ok "…the tracked file is dropped from the index" \
  "$(yes_if sh -c '! git -C "$1" ls-files --error-unmatch board.html >/dev/null 2>&1' _ "$LEGACY")" yes
ok "…and removed from disk"                  "$(yes_if sh -c '! test -e "$1/board.html"' _ "$LEGACY")" yes
ok "…and the stamp said so"                  "$(yes_if grep -qF 'drop  board.html' "$TMP/outL2")" yes

# Counted as a DELTA, not against a literal: this fixture's .gitignore already carries the
# seed's own `/board.html`, so the absolute count is 2 and only "did it grow" is the
# idempotency question.
BEFORE3="$(grep -cxF '/board.html' "$LEGACY/.gitignore")"
bash "$TPL/plugin/scripts/init-bundle.sh" "$LEGACY" >"$TMP/outL3" 2>&1
ok "a THIRD stamp appends nothing (idempotent)" \
  "$(grep -cxF '/board.html' "$LEGACY/.gitignore")" "$BEFORE3"
ok "…and board.html is still ignored"                    "$(ignored "$LEGACY" board.html)" yes
ok "…and says nothing about dropping a file it no longer has" \
  "$(grep -cF 'drop  board.html' "$TMP/outL3")" 0

# A freshly seeded instance already carries the seed's own ignore, so the migration must
# stay quiet — an unconditional append would put a duplicate into every new instance.
FRESH="$TMP/fresh"; mkdir -p "$FRESH"
bash "$TPL/plugin/scripts/init-bundle.sh" "$FRESH" >"$TMP/outF1" 2>&1
ok "a fresh stamp appends NO second ignore"  "$(grep -cxF '/board.html' "$FRESH/.gitignore")" 1
ok "…no un-ignore anywhere in it"            "$(grep -cxF '!/board.html' "$FRESH/.gitignore")" 0
ok "…and board.html is ignored there too"                "$(ignored "$FRESH" board.html)" yes

# =======================================================================================
echo "== 3. the page directory and the other-owners cache: one literal each, in bundle-paths.sh =="
# =======================================================================================
# init-bundle.sh appends an ignore pattern when it cannot find one, and "find" is a grep
# for the literal — so a COMMENT repeating that literal reads as the pattern and the
# append is skipped, or the merge restores it and the line lands twice (#251). The literal
# belongs to bundle-paths.sh; everything else names the variable.
ok "the resolver still answers AB_BOARD_DIR"  "$(bash "$TPLSRC/plugin/scripts/bundle-paths.sh" AB_BOARD_DIR)" ".loopd/.board-live"
ok "seed/.gitignore names it once" \
   "$(grep -cF "$AB_BOARD_DIR" "$TPLSRC/plugin/seed/.gitignore" | tr -d ' ')" 1
ok "…and that one line IS the pattern" \
   "$(grep -F "$AB_BOARD_DIR" "$TPLSRC/plugin/seed/.gitignore")" "/$AB_BOARD_DIR/"
ok "init-bundle.sh spells it nowhere" \
   "$(grep -cF "$AB_BOARD_DIR" "$TPLSRC/plugin/scripts/init-bundle.sh" | tr -d ' ')" 0
ok "the other-owners cache is gitignored by the seed" \
  "$(yes_if grep -qF '.board-others.json' "$TPLSRC/plugin/seed/.gitignore")" yes
# Read through the resolver, not for a literal: init-bundle.sh spells the layout as
# `__AB_BOARD_OTHERS__` and ab_expand is what turns it back into a path.
ok "…and init-bundle.sh backfills that line" \
  "$(yes_if bash -c '. "$1/plugin/scripts/bundle-paths.sh"; grep -qF "/$AB_BOARD_OTHERS" <<<"$(ab_expand < "$1/plugin/scripts/init-bundle.sh")"' _ "$TPLSRC")" yes

# The page directory is ignored by git's own answer, on a fresh stamp and on an old
# .gitignore that predates the line (moved from board-renderers.test.sh). The probe file,
# not board.html: the seed's bare `board.html` line matches at any depth, so only a probe
# shows whether the DIRECTORY line is present.
LIVE="$TMP/live"; mkdir -p "$LIVE"; git -C "$LIVE" init -q . >/dev/null 2>&1
bash "$TPL/plugin/scripts/init-bundle.sh" "$LIVE" >/dev/null 2>&1 </dev/null
mkdir -p "$LIVE/$AB_BOARD_DIR" && : > "$LIVE/$AB_BOARD_DIR/probe.txt"
ok "a FRESH stamp ignores the whole page directory" "$(yes_if git -C "$LIVE" check-ignore -q "$AB_BOARD_DIR/probe.txt")" yes
grep -vF '.board-live' "$LIVE/.gitignore" > "$TMP/gi.old"; cp "$TMP/gi.old" "$LIVE/.gitignore"
ok "…with the line removed, git no longer ignores it" "$(yes_if git -C "$LIVE" check-ignore -q "$AB_BOARD_DIR/probe.txt")" no
bash "$TPL/plugin/scripts/init-bundle.sh" "$LIVE" >/dev/null 2>&1 </dev/null
ok "…a re-stamp puts it back"       "$(yes_if git -C "$LIVE" check-ignore -q "$AB_BOARD_DIR/probe.txt")" yes
ok "…exactly once, not once per run" "$(grep -cF '.board-live' "$LIVE/.gitignore" | tr -d ' ')" 1

printf '\nboard-in-repo.test: pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
