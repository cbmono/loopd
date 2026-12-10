#!/usr/bin/env bash
# slack-state.sh — the read half of a `reviewers` entry's `slack:#<channel>` trigger, for review-next.sh and
# slack-trigger.sh. Writes nothing, so the merge gate may run it.
#   slack-state.sh <pr-number> --repo <o>/<n> --channel '#<channel>' [--task <task-doc>] [--instance DIR]
#   slack-state.sh channels --repo <o>/<n> [--instance DIR]   # the repo's channels, jq alone
# Prints `none`, `owed`, `answered` or `asked <epoch>` (the marker's time); `channels` one per line.
# Exit: 0 · 2 unknown (the PR or plugin/core is unreadable) · 3 plugin/core cannot run here · 4 usage.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
usage() { sed -n '4,5p' "$0" >&2; exit 4; }
mode=state; [ "${1:-}" != channels ] || { mode=channels; shift; }
pr=""; repo=""; task=""; inst=""; chan=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--task|--instance|--channel)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --repo) repo="$2" ;; --task) task="$2" ;; --instance) inst="$2" ;; --channel) chan="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$pr" ] && [ "$mode" = state ] || usage; pr="$1"; shift ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[ -n "$inst" ] || inst="${CLAUDE_PROJECT_DIR:-$PWD}"
[ -f "$inst/instance.config.json" ] || usage

if [ "$mode" = channels ]; then
  command -v jq >/dev/null 2>&1 || { echo "slack-state: jq is required" >&2; exit 2; }
  jq -r --arg r "$repo" '[.reviewers // {} | objects | to_entries[]
    | select((.key | ascii_downcase) == ($r | ascii_downcase)) | .value
    | (arrays | .[]), (objects | .reviewers // . | if type == "array" then .[] else . end)
    | objects | .trigger | strings | select(test("\\Aslack:#[a-z0-9][a-z0-9._-]{0,79}\\z")) | ltrimstr("slack:")]
    | unique | .[]' "$inst/instance.config.json" 2>/dev/null || exit 2
  exit 0
fi

[[ "$pr" =~ ^[0-9]+$ ]] && [ -n "$chan" ] || usage
py="$("$HERE/loopd-python" 2>/dev/null)" && [ -f "$HERE/../core/__main__.py" ] || exit 3
out="$("$py" -I -X "pycache_prefix=${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$HERE/../core" \
  --instance "$inst" slack state "$repo" "$pr" "$chan" ${task:+--task "$task"} </dev/null 2>/dev/null)" && [ -n "$out" ] || exit 2
printf '%s\n' "$out" | tr '\t' ' '
