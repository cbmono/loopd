#!/usr/bin/env bash
# session-usage.sh — what ONE detached session cost: the usage mod's plugin-store record
# (hooks/register.ts, the `usage` switch in /config) when it was on in the session, else
# the session's own transcript — the numbers `agent-usage.sh dispatch` records as `usage UNKNOWN` at spawn.
#
#   session-usage.sh <session-id> [--store-dir <dir>] [--projects-dir <dir>] [--settle <task-doc> | --detail]
#
# Prints `usage tokens=N tools=N ms=N cached=N errors=N by=Bash:152,Agent:30,…`, or
# `usage UNKNOWN` on ANY doubt — no transcript, two candidates, no usage record, a parse
# failure, no jq. Never a zero. A store that is missing, unreadable, holds two records or a
# non-number is "not there". `--settle` hands the numbers to `agent-usage.sh settle`,
# which fills that task's last UNKNOWN dispatch line; UNKNOWN settles nothing.
# Exit: 0 printed numbers (and settled, if asked) · 1 UNKNOWN · 2 cannot settle · 3 usage.
# --detail prints `input=N cache_read=N cache_write=N output=N turns=N ctx_start=N ctx_end=N`
# from the transcript alone (the store keeps no per-message context): turns = assistant messages
# (`<synthetic>` ones skipped), ctx = input + cache_read + cache_write of the first and the last
# one; a zero ctx is UNKNOWN. When the store answers it appends `children=N`, input + cache_write +
# output of the `<id>/subagents/agent-*.jsonl` messages the parent lacks: the line sums to its tokens.
#
# tokens = fresh input + cache writes + output. cached = cache READS, kept apart: a
# re-read prefix is real load but not new work, and summing it in would let one long
# session look like a hundred short ones. tools = distinct tool_use blocks; by = the top
# five tool names by count (desc, ties by name; `-` when there were none), so it sums to
# tools whenever five names cover them; errors = distinct tool_result blocks flagged
# is_error (7 of 236 on a healthy tick, 2026-10-07). The first four keys keep their place
# — `agent-usage.sh total` matches `tokens= tools= ms=` as one run — and the new two append.
# ONE MESSAGE, ONE COUNT. A transcript writes an assistant message as several lines, one
# per content block, each repeating the message's usage — measured at 2.2 lines per
# message. Summing lines doubles the figure, so usage is keyed on the message id and a
# tool call on its own id.
# It and `agent-sessions.sh stalled` know where a transcript lives — a Claude Code internal,
# so everything here fails to UNKNOWN rather than guessing at a changed format.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
UNKNOWN='usage UNKNOWN'

usage() { sed -n '2,18p' "$0" >&2; exit 3; }
unknown() { printf '%s\n' "$UNKNOWN"; exit 1; }

id="${1:-}"; [ -n "$id" ] || usage; shift
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
dir="$cfg/projects"; store="$cfg/plugins/store"; settle=""; detail=no
while [ $# -gt 0 ]; do
  [ "$1" = --detail ] && { detail=yes; shift; continue; }
  [ $# -ge 2 ] || usage
  case "$1" in
    --projects-dir) dir="$2" ;;
    --store-dir)    store="$2" ;;
    --settle)       settle="$2" ;;
    *) usage ;;
  esac
  shift 2
done
# The id is globbed below, so it may hold only what a session id holds.
case "$id" in *[!0-9a-f-]*) usage ;; esac
[ "${#id}" -ge 8 ] || usage
[ "$detail" = no ] || [ -z "$settle" ] || usage

command -v jq >/dev/null 2>&1 || unknown
shopt -s nullglob

# A name outside the grammar would split the one line, so it is doubt, not a sixth field.
by_re='^(-|[A-Za-z0-9_.-]+:[0-9]+(,[A-Za-z0-9_.-]+:[0-9]+){0,4})$'
valid_line() { # <"tokens tools ms cached errors by"> — five non-negative integers and a by= in the grammar
  set -- $1
  [ "$#" -eq 6 ] || return 1
  for v in "$1" "$2" "$3" "$4" "$5"; do case "$v" in ''|*[!0-9]*) return 1 ;; esac; done
  [[ $6 =~ $by_re ]]
}
emit() { # <tokens> <tools> <ms> <cached> <errors> <by> — print, settle if asked, exit
  printf 'usage tokens=%s tools=%s ms=%s cached=%s errors=%s by=%s\n' "$@"
  [ -z "$settle" ] && exit 0
  bash "$HERE/agent-usage.sh" settle "$settle" --tokens "$1" --tools "$2" --duration-ms "$3" --cached "$4" --errors "$5" --by "$6" || exit 2
  exit 0
}

# Claude Code keeps one flat {key: value} JSON file per plugin under <config>/plugins/store/.
# Across this plugin's files, exactly one `loopd.usage.<id…>` record (the `.ended` flag is
# not one) whose figures are all numbers — or the store said nothing.
from_store() {
  local f hits=""
  for f in "$store"/loopd_*.json; do
    hits="$hits$(jq -r --arg id "$id" '
      [to_entries[] | select(.key | startswith("loopd.usage." + $id) and (endswith(".ended") | not)) | .value]
      | select(length == 1) | .[0] | select(type == "object")
      | select([.input, .cacheWrite, .output, .cacheRead, .ms, .toolErrors] | all(.[]; type == "number"))
      | .tools = (.tools // {}) | select(.tools | type == "object" and all(.[]; type == "number"))
      | (.tools | to_entries | sort_by([-.value, .key])) as $t
      | "\(.input + .cacheWrite + .output) \([$t[].value] | add // 0) \(.ms) \(.cacheRead) \(.toolErrors) \($t[:5] | if length == 0 then "-" else map("\(.key):\(.value)") | join(",") end)"
    ' "$f" 2>/dev/null)"$'\n'
  done
  hits="$(printf '%s' "$hits" | grep -v '^$')"
  [ "$(printf '%s\n' "$hits" | grep -c .)" -eq 1 ] || return 1
  printf '%s\n' "$hits"
}

[ "$detail" = yes ] || { if nums="$(from_store)" && valid_line "$nums"; then set -- $nums; emit "$@"; fi; }

set -- "$dir"/*/"$id"*.jsonl
[ "$#" -eq 1 ] || unknown

if [ "$detail" = yes ]; then
  kids=(); on=false
  if nums="$(from_store)" && valid_line "$nums"; then on=true; kids=("${1%.jsonl}"/subagents/agent-*.jsonl); fi
  line="$(jq -Rrn --arg p "$1" --argjson on "$on" '
    def n(k): [.u[] | .[k] // 0] | add // 0;
    def ctx(i): .u[i] | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0);
    reduce (inputs | fromjson? | select(type == "object")) as $l
      ({u: {}, k: {}, f: null, z: null};
       if $l.type == "assistant" and $l.message.model != "<synthetic>" and ($l.message.usage | type) == "object" and ($l.message.id | type) == "string"
         then if input_filename != $p then .k[$l.message.id] = $l.message.usage
              else (if .u[$l.message.id] == null then .z = $l.message.id else . end)
                   | .u[$l.message.id] = $l.message.usage | (.f //= $l.message.id) end
         else . end)
    | if .f == null or ctx(.f) == 0 or ctx(.z) == 0 then "UNKNOWN"
      else "input=\(n("input_tokens")) cache_read=\(n("cache_read_input_tokens")) cache_write=\(n("cache_creation_input_tokens")) output=\(n("output_tokens")) turns=\(.u | length) ctx_start=\(ctx(.f)) ctx_end=\(ctx(.z))"
           + if $on then " children=\(.u as $u | [.k | to_entries[] | select($u[.key] == null) | .value | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.output_tokens // 0)] | add // 0)" else "" end
      end
  ' "$1" ${kids[@]+"${kids[@]}"} 2>/dev/null)" || unknown
  [[ $line =~ ^input=[0-9]+\ cache_read=[0-9]+\ cache_write=[0-9]+\ output=[0-9]+\ turns=[0-9]+\ ctx_start=[0-9]+\ ctx_end=[0-9]+(\ children=[0-9]+)?$ ]] || unknown
  printf '%s\n' "$line"; exit 0
fi

nums="$(jq -Rrn '
  def n(k): [.u[] | .[k] // 0] | add // 0;
  def secs: sub("\\.[0-9]+"; "") | fromdateiso8601;
  def by: [.t[]] | group_by(.) | map({k: .[0], n: length}) | sort_by([-.n, .k]) | .[:5]
          | if length == 0 then "-" else map("\(.k):\(.n)") | join(",") end;
  reduce (inputs | fromjson? | select(type == "object")) as $l
    ({u: {}, t: {}, e: {}, a: null, z: null};
     (if ($l.timestamp | type) == "string"
        then (.a //= $l.timestamp) | .z = $l.timestamp else . end)
     | if $l.type == "assistant" and ($l.message.usage | type) == "object" and ($l.message.id | type) == "string"
         then .u[$l.message.id] = $l.message.usage
              | reduce ($l.message.content[]? | select(.type == "tool_use")) as $b (.; .t[$b.id] = $b.name)
         else . end
     | reduce ($l.message.content[]? | select(.type == "tool_result" and .is_error == true) | .tool_use_id) as $i (.; .e[$i] = 1))
  | if (.u | length) == 0 or .a == null or ([.t[] | type == "string"] | all | not) then "UNKNOWN"
    else "\(n("input_tokens") + n("cache_creation_input_tokens") + n("output_tokens")) \(.t | length) \(((.z | secs) - (.a | secs)) * 1000) \(n("cache_read_input_tokens")) \(.e | length) \(by)"
    end
' "$1" 2>/dev/null)" || unknown
valid_line "$nums" || unknown
set -- $nums
emit "$@"
