#!/usr/bin/env bash
# config-docs.test.sh — docs/reference.md's configuration table is generated from
# plugin/core/config.schema.json by scripts/config-docs.sh, and --check fails when the
# committed text differs from a fresh generation, in both directions.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
GEN="$REPO/scripts/config-docs.sh"
SCHEMA="$REPO/plugin/core/config.schema.json"
DOC="$REPO/docs/reference.md"
command -v jq >/dev/null 2>&1 || { echo "config-docs.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/config-docs-test.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
check() { CONFIG_SCHEMA="${1:-$SCHEMA}" CONFIG_DOC="${2:-$DOC}" bash "$GEN" --check 2>/dev/null; echo $?; }

echo "== the committed table is a fresh generation =="
ok "--check passes on the committed docs/reference.md" "$(check)" 0
rows="$(awk '/^<!-- config table: generated/ { f = 1; next } /^<!-- end config table -->/ { f = 0 } f' "$DOC" | grep -c '^| `')"
ok "one row per schema key with a doc" "$rows" "$(jq '[.keys[] | select(.doc)] | length' "$SCHEMA")"
ok "maxPrLoc's row states the callers' fallback, 500" \
  "$(grep -c '^| `maxPrLoc` | \*\*500\*\* (the seed ships 2000) | tracked |$' "$DOC")" 1
ok "a per-machine key reads local only" "$(grep -c '^| `reposRoot` | .* | \*\*local only\*\* — ' "$DOC")" 1

echo "== --check fails on a difference either way =="
jq '.keys.maxPrLoc.doc.absent = "**600**"' "$SCHEMA" > "$TMP/schema.json"
ok "a schema edit the doc lacks fails --check" "$(check "$TMP/schema.json")" 1
sed 's/^| `maxPrFiles` | \*\*100\*\* |/| `maxPrFiles` | **99** |/' "$DOC" > "$TMP/doc.md"
ok "a hand edit inside the table fails --check" "$(cmp -s "$DOC" "$TMP/doc.md" && echo same || check "" "$TMP/doc.md")" 1
sed 's/^Two files at the bundle root\./Two files, at the bundle root./' "$DOC" > "$TMP/prose.md"
ok "an edit outside the markers does not" "$(cmp -s "$DOC" "$TMP/prose.md" && echo same || check "" "$TMP/prose.md")" 0

echo "== writing regenerates in place =="
CONFIG_SCHEMA="$TMP/schema.json" CONFIG_DOC="$TMP/doc.md" bash "$GEN"; ok "a write exits 0" "$?" 0
ok "…the row follows the schema" "$(grep -c '^| `maxPrLoc` | \*\*600\*\* | tracked |$' "$TMP/doc.md")" 1
ok "…the hand edit is gone" "$(grep -c '\*\*99\*\*' "$TMP/doc.md")" 0
ok "…and --check now passes" "$(check "$TMP/schema.json" "$TMP/doc.md")" 0
ok "…with only the table changed" "$(diff "$DOC" "$TMP/doc.md" | grep -c '^[<>]')" 2

echo "== a missing marker is a usage error, never a silent no-op =="
grep -vF '<!-- end config table -->' "$DOC" > "$TMP/nomark.md"
ok "no end marker exits 2" "$(check "" "$TMP/nomark.md")" 2

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
