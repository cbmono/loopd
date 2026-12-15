#!/usr/bin/env bash
# autonomy-downgrades.sh — one line per active or paused project whose `autonomy:` asks a mode the
# installation does not give it:
#   autonomy downgraded: <slug> asks <mode>, gated in force (AUTONOMY.md absent|mode undefined|unknown) · next: <step>
# The mode is read as merge-permit.sh reads it, and defined by its `# Mode:` and `## Merge under` test;
# the file in force comes from resolve-autonomy.sh (exit 2 there is `unknown`). Stateless.
#   autonomy-downgrades.sh --bundle <dir>
# Exit 0 printed (maybe nothing) · 3 usage. Reasoning: facts-from-code/task-006.
set -uo pipefail
unset CDPATH
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

bundle=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) [ $# -ge 2 ] || { echo "Usage: $(basename "$0") --bundle <dir>" >&2; exit 3; }
              bundle="$2"; shift 2 ;;
    *) echo "Usage: $(basename "$0") --bundle <dir>" >&2; exit 3 ;;
  esac
done
[ -n "$bundle" ] && [ -d "$bundle" ] || { echo "Usage: $(basename "$0") --bundle <dir>" >&2; exit 3; }

file="$(bash "$HERE/resolve-autonomy.sh" --bundle "$bundle" 2>/dev/null)"
case $? in
  0) [ -n "$file" ] || { file=""; why=unknown; } ;;
  1) why="AUTONOMY.md absent" ;;
  *) file=""; why=unknown ;;
esac

for proj in "$bundle"/projects/*/project.md; do
  [ -f "$proj" ] || continue
  status="$(awk 'NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
                 /^---[[:space:]]*$/ { exit }
                 index($0, "status:") == 1 { sub(/^status:[[:space:]]*/, ""); sub(/[[:space:]]+#.*/, ""); gsub(/["\047[:space:]]/, ""); print; exit }' "$proj")"
  case "$status" in active|paused) ;; *) continue ;; esac
  mode="$(sed -n 's/^autonomy:[[:space:]]*["'"'"']*\([A-Za-z0-9_-]*\).*/\1/p' "$proj" 2>/dev/null | head -1)"
  [ -n "$mode" ] || mode="gated"
  mode="$(printf '%s' "$mode" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
  [ "$mode" = gated ] && continue
  reason="${why:-}"
  if [ -n "$file" ]; then
    grep -qiE "^#+[[:space:]]*Mode:[[:space:]]*\`?$mode\`?[[:space:]]*$" "$file" \
      && grep -qiE "^#+[[:space:]]*Merge under[[:space:]]*\`?$mode\`?[[:space:]]*$" "$file" && continue
    reason="mode undefined"
  fi
  slug="${proj%/project.md}"; slug="${slug##*/}"
  case "$slug" in ''|*[!A-Za-z0-9._-]*) continue ;; esac
  case "$reason" in
    "AUTONOMY.md absent") step="run \`/plugin install loopd-yolo@loopd\`, or set \`autonomy: gated\` in projects/$slug/project.md" ;;
    "mode undefined") step="set \`autonomy:\` in projects/$slug/project.md to gated or a mode AUTONOMY.md defines" ;;
    *) step="run \`claude plugin update loopd@loopd\`, then \`/loopd:init .\` from the bundle root" ;;
  esac
  printf 'autonomy downgraded: %s asks %s, gated in force (%s) · next: %s\n' "$slug" "$mode" "$reason" "$step"
done
exit 0
