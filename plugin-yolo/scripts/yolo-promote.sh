#!/usr/bin/env bash
#
# yolo-promote.sh — the loop's promotion of one yolo-clean build draft to `ready` (loopd-yolo).
#
#   yolo-promote.sh --core <loopd plugin root> <task-doc>     run from the bundle root, by the tick
#
# Refuses unless core's resolve-autonomy.sh resolves to THIS companion and core's
# promote-permit.sh permits; then writes `status: ready` and a `* promoted <ISO 8601> ·
# yolo-promote.sh` note, and commits both as project-manager. Only the top-level tick may run it
# (deny-destructive.sh). Exit: 0 promoted · 1 refused, one line · 2 usage · 3 nothing promoted,
# the write or commit failed. Reasoning: companion/AUTONOMY.md → "Promotion under `yolo`".
set -uo pipefail
unset CDPATH

refuse() { printf 'yolo-promote refused: %s\n' "$1"; exit 1; }
fail() { git -C "$root" checkout -q -- "$abs" 2>/dev/null; printf 'yolo-promote failed, nothing promoted: %s\n' "$1"; exit 3; }
usage() { sed -n '5p' "$0" | sed 's/^# *//' >&2; exit 2; }

core=""; task=""
while [ $# -gt 0 ]; do
  case "$1" in
    --core) [ $# -ge 2 ] || usage; core="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$task" ] || usage; task="$1"; shift ;;
  esac
done
[ -n "$core" ] && [ -n "$task" ] || usage
root="$(pwd -P)"; [ -f "$root/instance.config.json" ] || { echo "yolo-promote: run from a bundle root" >&2; exit 2; }
self="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." 2>/dev/null && pwd -P)" || exit 2

for s in promote-permit.sh resolve-autonomy.sh verified-facts.sh commit-as.sh; do
  [ -f "$core/scripts/$s" ] || refuse "core's $s is missing under $core, so no promotion can be permitted"
done
resolved="$(bash "$core/scripts/resolve-autonomy.sh" --bundle "$root" 2>/dev/null)" || resolved=""
resolved="$(cd "$(dirname "$resolved")" 2>/dev/null && pwd -P)/$(basename "$resolved")"
[ "$resolved" = "$self/companion/AUTONOMY.md" ] || \
  refuse "resolve-autonomy.sh resolves ${resolved:-no AUTONOMY.md}, not this companion's, so this copy may not promote"

[ -f "$task" ] || refuse "$task: no task document there"
abs="$(cd "$(dirname "$task")" && pwd -P)/$(basename "$task")"; name="$(basename "$abs" .md)"
[ -z "$(git -C "$root" status --porcelain -- "$abs" 2>/dev/null)" ] || refuse "$name has uncommitted changes"
facts="$(bash "$core/scripts/verified-facts.sh" --instance "$root" "$abs" 2>/dev/null)"
[ "$facts" = verified ] || refuse "$name: its Verified facts read \`${facts:-unknown}\`, not \`verified\`"
why="$(bash "$core/scripts/promote-permit.sh" --bundle "$root" --role project-manager "$abs" 2>&1)" || refuse "${why:-promote-permit.sh refused}"

stamp="* promoted $(date -u +%Y-%m-%dT%H:%M:%SZ) · yolo-promote.sh"
tmp="$(mktemp "$(dirname "$abs")/.yolo-promote.XXXXXX")" || fail "no temporary file"
awk -v stamp="$stamp" '
  { line[++n] = $0 }
  END {
    for (i = 2; i <= n; i++) if (line[i] == "---") { close_fm = i; break }
    for (i = 2; i < close_fm; i++) if (line[i] ~ /^status:/) { line[i] = "status: ready"; st = 1; break }
    if (!st) exit 1
    for (i = close_fm + 1; i <= n; i++) {
      if (line[i] == "# Notes") notes = i
      else if (notes && !end && line[i] ~ /^# /) end = i
    }
    if (!notes) { for (i = 1; i <= n; i++) print line[i]; print ""; print "# Notes"; print ""; print stamp; exit }
    if (!end) end = n + 1
    last = end - 1; while (last > notes && line[last] == "") last--
    for (i = 1; i <= n; i++) { print line[i]; if (i == last) { if (last == notes) print ""; print stamp } }
  }' "$abs" > "$tmp" || { rm -f "$tmp"; fail "no status: line in $name's frontmatter"; }
cat "$tmp" > "$abs" && rm -f "$tmp" || { rm -f "$tmp"; fail "could not write $name"; }

out="$(cd "$root" && bash "$core/scripts/commit-as.sh" project-manager "docs: yolo-promote $name to ready" --stage -- "$abs" 2>&1)" || {
  git -C "$root" reset -q -- "$abs" 2>/dev/null; fail "$(printf '%s\n' "$out" | grep . | head -n3 | tr '\n' ' ')"; }
echo "promoted $name"
