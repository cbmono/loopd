#!/usr/bin/env bash
# config-docs.sh [--check] — write docs/reference.md's configuration table from
# plugin/core/config.schema.json: one row per key with a `doc`, between the two marker lines.
# --check writes nothing and exits 1 when the committed table differs from a fresh generation.
# Exit: 0 written or in sync · 1 out of sync (--check) · 2 usage, no jq, or a marker missing.
# Tests: tests/config-docs.test.sh.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCHEMA="${CONFIG_SCHEMA:-$REPO/plugin/core/config.schema.json}"
DOC="${CONFIG_DOC:-$REPO/docs/reference.md}"
BEGIN='<!-- config table: generated from plugin/core/config.schema.json by scripts/config-docs.sh -->'
END='<!-- end config table -->'

check=0
case "${1:-}" in --check) check=1 ;; "") ;; *) echo "config-docs: usage: config-docs.sh [--check]" >&2; exit 2 ;; esac
command -v jq >/dev/null 2>&1 || { echo "config-docs: jq is required" >&2; exit 2; }
[ "$(grep -cxF "$BEGIN" "$DOC")|$(grep -cxF "$END" "$DOC")" = "1|1" ] ||
  { echo "config-docs: $DOC needs each marker line exactly once" >&2; exit 2; }

table="$(jq -r '
  def file: if .file == "either" then "either; " + (.doc.note // "local wins")
    else (if .file == "local" then "**local only**" else "tracked" end)
      + (if .doc.note then " — " + .doc.note else "" end) end;
  "| Key | Absent means | Which file |", "|---|---|---|",
  (.keys | to_entries[] | select(.value.doc) | .key as $k | .value
    | "| \(.doc.label // "`\($k)`") | \(.doc.absent) | \(file) |")' "$SCHEMA")" ||
  { echo "config-docs: $SCHEMA did not parse" >&2; exit 2; }

fresh="$(T="$table" awk -v b="$BEGIN" -v e="$END" '
  $0 == b { print; print ENVIRON["T"]; skip = 1; next } $0 == e { skip = 0 } !skip' "$DOC")"
if [ "$check" -eq 1 ]; then
  [ "$fresh" = "$(cat "$DOC")" ] && exit 0
  echo "config-docs: $DOC's configuration table differs from plugin/core/config.schema.json — run scripts/config-docs.sh" >&2
  exit 1
fi
printf '%s\n' "$fresh" > "$DOC"
