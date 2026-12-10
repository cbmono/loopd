#!/usr/bin/env bash
# slack-trigger.sh — a `reviewers` entry's `slack:#<channel>` trigger: plugin/core posts the PR's title and
# URL to that channel at most once per PR, else ONE `Q<n>: do: slack post …` entry is filed on the task.
#   slack-trigger.sh <pr-number> --repo <o>/<n> --task <task-doc> [--instance DIR]
#   slack-trigger.sh state <pr-number> --repo <o>/<n> --channel '#<channel>' [--task <task-doc>] [--instance DIR]
#   slack-trigger.sh channels <pr-number> --repo <o>/<n> [--instance DIR]   # the repo's channels, jq alone
# Prints `posted|already|answered|draft|closed <#channel>` or `owed Q<n> <#channel>` per channel; `state` prints
# `none`, `owed`, `answered` or `asked <epoch>`. A post is never retried; a marker comment it wrote is recorded
# with `tick-delta.sh own`. No Python 3.15, no credential and a failed post all file the `do` entry.
# Exit: 0 · 1 a `do` entry is open · 2 unknown (the PR, plugin/core or the task is unreadable) · 4 usage.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
usage() { sed -n '4,6p' "$0" >&2; exit 4; }
mode=post; case "${1:-}" in state|channels) mode="$1"; shift ;; esac
pr=""; repo=""; task=""; inst=""; chan=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--task|--instance|--channel)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --repo) repo="$2" ;; --task) task="$2" ;; --instance) inst="$2" ;; --channel) chan="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$pr" ] || usage; pr="$1"; shift ;;
  esac
done
[[ "$pr" =~ ^[0-9]+$ ]] && [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[ -n "$inst" ] || inst="${CLAUDE_PROJECT_DIR:-$PWD}"
[ -f "$inst/instance.config.json" ] || usage

core() { # <state|post> <channel> -> plugin/core's answer; 3 where it cannot run
  local py
  py="$("$HERE/loopd-python" 2>/dev/null)" && [ -f "$HERE/../core/__main__.py" ] || return 3
  "$py" -I -X "pycache_prefix=${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$HERE/../core" \
    --instance "$inst" slack "$1" "$repo" "$pr" "$2" ${task:+--task "$task"} </dev/null 2>/dev/null
}

if [ "$mode" = state ]; then
  [ -n "$chan" ] || usage
  out="$(core state "$chan")" && [ -n "$out" ] || exit 2
  printf '%s\n' "$out" | tr '\t' ' '
  exit 0
fi

[ "$mode" = channels ] || { [ -n "$task" ] && [ -f "$task" ] && [ -r "$task" ]; } || usage
command -v jq >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || { echo "slack-trigger: jq and python3 are required" >&2; exit 2; }
chans="$(jq -r --arg r "$repo" '[.reviewers // {} | objects | to_entries[]
  | select((.key | ascii_downcase) == ($r | ascii_downcase)) | .value
  | (arrays | .[]), (objects | .reviewers // . | if type == "array" then .[] else . end)
  | objects | .trigger | strings | select(test("\\Aslack:#[a-z0-9][a-z0-9._-]{0,79}\\z")) | ltrimstr("slack:")]
  | unique | .[]' "$inst/instance.config.json" 2>/dev/null)" || exit 2
[ "$mode" != channels ] || { [ -z "$chans" ] || printf '%s\n' "$chans"; exit 0; }
[ -n "$chans" ] || { echo "slack-trigger: no slack: trigger is configured for $repo" >&2; exit 4; }

file_entry() { # <channel> <why> <pr url> -> Q<n>, the entry and its block written in one move
  local qn q tmp
  qn="$( { bash "$HERE/fold-answers.sh" --list "$task" open_questions; bash "$HERE/fold-answers.sh" --list "$task" answered_questions
           sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$task"; } 2>/dev/null \
        | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
  q="Q$(( ${qn:-0} + 1 ))"
  tmp="$(dirname "$task")/.slack-trigger.$$.md"
  cp -p "$task" "$tmp" || return 1
  bash "$HERE/fold-answers.sh" --add "$tmp" "$q: do: slack post $3 in $1 by hand — $2; answer done once it is posted" >/dev/null \
    || { rm -f "$tmp"; return 1; }
  python3 - "$tmp" "$q" "$3" "$1" "$2" <<'PY' || { rm -f "$tmp"; return 1; }
import re, sys
path, q, url, chan, why = sys.argv[1:6]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].split("\n")
block = ["", "### " + q, "Recommendation: done", "Options:", "1. done", "Context:",
    "- Depth 1: The reviewer for this repo picks pull requests up from Slack channel %s, and the tick could not post %s there: %s." % (chan, url, why),
    "- Depth 2: Post the pull request's title and URL in %s yourself, then answer done; the reviewer's wait starts at your answer." % chan,
    "- Depth 3: A Slack post is never retried (one per pull request). The credential is `slackToken` in instance.config.local.json or LOOPD_SLACK_TOKEN, and the post needs Python 3.15 or newer."]
at = next((i for i, l in enumerate(lines) if re.match(r"## Question details\s*$", l)), None)
if at is None:
    while lines and not lines[-1].strip():
        lines.pop()
    lines.extend(["", "## Question details"] + block + [""])
else:
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = block
out = head + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
  [ "$(bash "$HERE/fold-answers.sh" --list "$tmp" open_questions 2>/dev/null | grep -cF "$q: do: slack post ")" = 1 ] \
    && mv -f "$tmp" "$task" || { rm -f "$tmp"; return 1; }
  printf '%s\n' "$q"
}

ret=0
owe() { # <channel> <why> <marker urls> — one `do` entry per PR and channel for the life of the task
  local line q url="${3%%#*}"
  line="$(grep -iF "/$repo/pull/$pr in $1 by hand" "$task" | grep -E 'Q[0-9]+: do: slack post ' | head -n 1)"
  q="$(printf '%s' "$line" | grep -oE 'Q[0-9]+: do: slack post ' | head -n 1)"; q="${q%%:*}"
  if [ -n "$q" ]; then
    case "$line" in *' --- '[!\ ]*) echo "answered $q $1"; return ;; esac
  else
    [ -n "$url" ] || url="$(gh pr view "$pr" --repo "$repo" --json url --jq .url 2>/dev/null)"
    q="$([ -n "$url" ] && file_entry "$1" "$2" "$url")" \
      || { echo "slack-trigger: unknown: the do entry for $1 could not be written to $task" >&2; ret=2; return; }
  fi
  echo "owed $q $1"; [ "$ret" = 2 ] || ret=1
}
for c in $chans; do
  out="$(core post "$c")"; rc=$?
  word="$(printf '%s' "$out" | cut -f1)"; urls="$(printf '%s' "$out" | cut -s -f2)"
  for u in $urls; do bash "$HERE/tick-delta.sh" own "$task" "$u" --instance "$inst" >/dev/null 2>&1 || true; done
  case "$rc:$word" in
    0:posted|0:already|0:answered|0:draft|0:closed) echo "$word $c" ;;
    1:failed) owe "$c" "$(printf '%s' "$out" | cut -s -f3)" "$urls" ;;
    1:owed) owe "$c" "an earlier post failed" "" ;;
    3:*) owe "$c" "plugin/core cannot run here (no Python 3.15 or newer)" "" ;;
    *) echo "slack-trigger: unknown: the PR or plugin/core is unreadable for $c" >&2; ret=2 ;;
  esac
done
exit "$ret"
