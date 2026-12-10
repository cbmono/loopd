#!/usr/bin/env bash
#
# promote-permit.sh — may the loop promote THESE drafts to `ready` in THIS bundle, right now?
# The promotion's merge-permit.sh: commit-as.sh calls it for an added `status: ready` from any
# role but `human`, yolo-promote.sh before it writes, build-awaiting.sh for a refused row's reason.
#
#   promote-permit.sh --bundle DIR --role project-manager <task-doc>...
#
# Exit: 0 permits, silently · 1 refuses, printing one line saying why · 2 usage, which also
# refuses. Every unknown is a refusal. Reasoning: the companion's AUTONOMY.md → "Promotion under `yolo`".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
refuse() { printf '%s\n' "$1"; exit 1; }
fm() { awk -v key="$1" 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
  index($0, key ":") == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); sub(/[ \t]+#.*/, "", v); gsub(/["\047 \r]/, "", v); print v; exit }'; }

bundle=""; role=""; tasks=()
while [ $# -gt 0 ]; do
  case "$1" in --bundle|--role) [ $# -ge 2 ] || { echo "promote-permit: $1 needs a value" >&2; exit 2; } ;; esac
  case "$1" in
    --bundle) bundle="$2"; shift 2 ;;
    --role)   role="$2";   shift 2 ;;
    -*) echo "promote-permit: unexpected argument $1" >&2; exit 2 ;;
    *) tasks+=("$1"); shift ;;
  esac
done
[ -n "$bundle" ] && [ "${#tasks[@]}" -gt 0 ] || { echo "promote-permit: --bundle and a task document are required" >&2; exit 2; }
root="$(cd "$bundle" 2>/dev/null && pwd -P)" && [ -f "$root/instance.config.json" ] || {
  echo "promote-permit: $bundle is not a bundle root" >&2; exit 2; }

[ "$role" = project-manager ] || \
  refuse "the loop promotes only as \`project-manager\` through yolo-promote.sh, and this caller is \`${role:-unnamed}\`"

for s in resolve-autonomy.sh yolo-keep-guards.sh task-owner.sh yolo-clean.sh; do
  [ -f "$HERE/$s" ] || refuse "$s is missing, so the promotion cannot be decided"
done
autonomy="$(bash "$HERE/resolve-autonomy.sh" --bundle "$root" 2>/dev/null)" && [ -f "$autonomy" ] || \
  refuse "no AUTONOMY.md — the yolo companion is not installed, so the owner promotes"
grep -qx 'promotes: yolo' "$autonomy" || refuse "$autonomy does not declare \`promotes: yolo\`, so the owner promotes"
[ "$autonomy" != "$root/AUTONOMY.md" ] && [ ! -f "$root/AUTONOMY.md" ] || \
  refuse "$root/AUTONOMY.md is the bundle's own, so no yolo-promote.sh ships with it and the owner promotes"
case "$autonomy" in
  */companion/AUTONOMY.md) [ -f "${autonomy%/companion/AUTONOMY.md}/scripts/yolo-promote.sh" ] || \
    refuse "the companion beside $autonomy ships no scripts/yolo-promote.sh, so the owner promotes" ;;
  *) refuse "$autonomy is no companion's, so no yolo-promote.sh ships with it and the owner promotes" ;;
esac
bash "$HERE/yolo-keep-guards.sh" --instance "$root" gate >/dev/null 2>&1
case $? in
  0) ;;
  1) refuse "yoloKeepGuards keeps \`gate\`, so the owner promotes" ;;
  *) refuse "yoloKeepGuards could not be read, so every guard holds and the owner promotes" ;;
esac

for t in "${tasks[@]}"; do
  case "$t" in /*) abs="$t" ;; *) abs="$PWD/$t" ;; esac
  d="$(cd "$(dirname "$abs")" 2>/dev/null && pwd -P)" || refuse "$t: no task document there"
  abs="$d/$(basename "$abs")"; rel="${abs#"$root"/}"
  case "$rel" in projects/*/tasks/*.md) ;; *) refuse "$t is not a task document of this bundle" ;; esac
  [ -f "$abs" ] || refuse "$rel: no task document there"
  name="$(basename "$rel" .md)"; slug="${rel#projects/}"; slug="${slug%%/*}"
  mode="$(git -C "$root" show "HEAD:projects/$slug/project.md" 2>/dev/null | fm autonomy)"
  [ "$mode" = yolo ] || refuse "$name: its project is \`${mode:-gated}\` at HEAD, so the owner promotes"
  was="$(git -C "$root" show "HEAD:$rel" 2>/dev/null | fm status)"
  [ "$was" = draft ] || refuse "$name: status at HEAD is \`${was:-absent}\`, not \`draft\`"
  ( cd "$root" && bash "$HERE/task-owner.sh" "$rel" >/dev/null 2>&1 ) || \
    refuse "$name: task-owner.sh does not clear it for this clone, so its owner promotes"
  why="$(bash "$HERE/yolo-clean.sh" "$abs" 2>&1)" || refuse "$name: ${why:-yolo-clean.sh could not answer}"
done
exit 0
