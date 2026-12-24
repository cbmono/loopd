#!/usr/bin/env bash
#
# banner-update-row.test.sh — §5 of the SessionStart banner: the Update row, and no Board
# or Run row now that the board server is retired. The Update-row cases moved here from the
# deleted banner-board-line.test.sh unchanged; the marketplace is a local bare repo, so
# nothing touches the network.
#
# assert() follows the convention of the other banner harnesses: 0 is a PASS.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/tools/plugin-name.sh"
TPL="$(cd "$HERE/.." && pwd)"
HOOK="$TPL/plugin/hooks/session-banner.sh"
HOOKS_JSON="$TPL/plugin/hooks/hooks.json"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$TPL/plugin/scripts/bundle-paths.sh"
[ -f "$HOOK" ] || { echo "banner-update-row.test: hook not found at $HOOK" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/banner-update-row.XXXXXX")" || {
  echo "banner-update-row.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
assert() { if [[ "$2" == 0 ]]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1));
           else printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); fi; }
has()     { grep -qF <<<"$2" -- "$1" && echo 0 || echo 1; }
hasnt()   { grep -qF <<<"$2" -- "$1" && echo 1 || echo 0; }
line_is() { grep -qxF <<<"$2" -- "$1" && echo 0 || echo 1; }
eq()      { [ "$1" = "$2" ] && echo 0 || echo 1; }
no_row()  { grep -qE "^$1( |$)" <<<"$2" && echo 1 || echo 0; }

INST="$TMP/inst"
PLUGHOME="$TMP/home/plugins"
PLUG="$PLUGHOME/cache/mkt/${PN}/9.9.9"
MKT="$PLUGHOME/marketplaces/mkt"
CACHE="$PLUGHOME/data/${PN}-mkt/version-check"
mkdir -p "$PLUG" "$PLUGHOME/marketplaces" "$INST/$AB_DIR"
ln -s "$TPL/plugin/scripts" "$PLUG/scripts"
printf '9.9.9\n' > "$PLUG/VERSION"
run() { OUT="$(CLAUDE_PLUGIN_ROOT="$PLUG" CLAUDE_PROJECT_DIR="$INST" bash "$HOOK" 2>&1)"; RC=$?; }

echo "== the board server is not registered and prints no row =="
assert "hooks.json names no board-session.sh" "$(hasnt 'board-session.sh' "$(cat "$HOOKS_JSON")")"
assert "…and still parses as JSON" "$(python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$HOOKS_JSON" 2>/dev/null && echo 0 || echo 1)"
printf '{ "board": true, "boardServe": true }\n' > "$INST/instance.config.json"
mkdir -p "$INST/$AB_BOARD_DIR"; printf '<!doctype html>\n' > "$INST/$AB_BOARD_DIR/board.html"
printf '43210\n%s\n%s\nauto\n%s\n' "$$" "$INST" "$(ps -o lstart= -p $$ | tr -s ' ' | sed 's/^ //; s/ $//')" \
  > "$INST/$AB_BOARD_DIR/.serve"
rm -f "$CACHE"; run
assert "exit 0 with a page, a live .serve record and board on" "$(eq "$RC" 0)"
assert "no Board row"                    "$(no_row Board "$OUT")"
assert "no Run row"                      "$(no_row Run "$OUT")"
assert "…and no served URL"              "$(hasnt 'localhost:43210' "$OUT")"
assert "…and no file:// URL"            "$(hasnt 'file://' "$OUT")"
assert "the Update row still prints"     "$(line_is 'Update  unknown (offline)' "$OUT")"
assert "…and no session record was written" "$([ -e "$INST/$AB_BOARD_DIR/sessions" ] && echo 1 || echo 0)"
printf '{ "board": false }\n' > "$INST/instance.config.json"; run
assert "board: false prints the Update row too" "$(line_is 'Update  unknown (offline)' "$OUT")"
rm -rf "$INST/$AB_BOARD_DIR"

echo "== the Update row: three states, off a fixture marketplace clone (no network) =="
if command -v git >/dev/null 2>&1; then
  G() { git -c init.defaultBranch=main -c user.name=t -c user.email=t@example.invalid "$@"; }
  BARE="$TMP/mkt.git"; SEED="$TMP/mkt.seed"
  G init -q --bare "$BARE" >/dev/null 2>&1
  G -C "$BARE" symbolic-ref HEAD refs/heads/main
  G init -q "$SEED" >/dev/null 2>&1
  G -C "$SEED" symbolic-ref HEAD refs/heads/main
  mkt_version() {
    printf '%s\n' "$1" > "$SEED/VERSION"
    G -C "$SEED" add -A >/dev/null 2>&1
    G -C "$SEED" commit -qm "$1" >/dev/null 2>&1
    G -C "$SEED" push -q "$BARE" main >/dev/null 2>&1
  }
  mkt_version 9.9.9
  G clone -q "$BARE" "$MKT" >/dev/null 2>&1
  printf '{ "org": "x" }\n' > "$INST/instance.config.json"
  rm -f "$CACHE"; run
  assert "the marketplace carries the installed version: the row says up to date" \
    "$(line_is 'Update  up to date (9.9.9)' "$OUT")"
  assert "…and it offers no command, because there is nothing to run" "$(hasnt ':update ' "$OUT")"

  mkdir -p "$INST/$AB_DIR/seed-base"
  printf '9.9.8\n' > "$INST/$AB_DIR/seed-base/VERSION"; run
  assert "a stamp record behind the installed plugin: the row names /${PN}:init" \
    "$(line_is 'Update  up to date (9.9.9) · bundle stamped at 9.9.8 — run /'"${PN}:"'init' "$OUT")"
  printf '9.9.9\n' > "$INST/$AB_DIR/seed-base/VERSION"; run
  assert "a record matching the plugin: the plain row" "$(line_is 'Update  up to date (9.9.9)' "$OUT")"
  printf 'not a version <b>\n' > "$INST/$AB_DIR/seed-base/VERSION"; run
  assert "an unparseable record is ignored, never printed" "$(line_is 'Update  up to date (9.9.9)' "$OUT")"
  assert "…and none of it leaks"                   "$(hasnt 'not a version' "$OUT")"
  rm -f "$INST/$AB_DIR/seed-base/VERSION"; run
  assert "no record — stamped before it existed: the plain row" "$(line_is 'Update  up to date (9.9.9)' "$OUT")"

  mkt_version 9.9.10
  rm -f "$CACHE"; run
  assert "a newer VERSION on the default branch: the row is /update, both versions and the reload" \
    "$(line_is 'Update  /'"$PN"':update  (9.9.9 → 9.9.10), then /reload-plugins' "$OUT")"
  assert "…and the reload is not a second line" "$(eq "$(printf '%s\n' "$OUT" | grep -cF 'reload-plugins')" 1)"
  assert "…and it says no restart"              "$(hasnt 'restart' "$OUT")"
  assert "…and it is the only update surface — no TEMPLATE UPDATE block above it" \
    "$(hasnt 'TEMPLATE UPDATE' "$OUT")"

  mkt_version 9.9.20
  run
  assert "a fresh cache is not re-fetched: the row still names 9.9.10" \
    "$(has 'Update  /'"$PN"':update  (9.9.9 → 9.9.10)' "$OUT")"
  rm -f "$CACHE"; run
  assert "…and a cleared one picks the new version up" "$(has '(9.9.9 → 9.9.20)' "$OUT")"

  G -C "$MKT" remote set-url origin "$TMP/does-not-exist.git"
  rm -f "$CACHE"; run
  assert "unreachable marketplace, cold cache: unknown, never behind" \
    "$(line_is 'Update  unknown (offline)' "$OUT")"
  assert "…and it claims no update" "$(hasnt ':update ' "$OUT")"
else
  echo "  SKIP  git absent — the Update row's three states need a fixture marketplace clone"
fi

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
