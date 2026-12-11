#!/usr/bin/env bash
# tick-context.sh — the context a tick session starts with: its first assistant turn's input + cache_read +
# cache_write, per tick, then the median over the last N ticks. Read-only; prints counts, never message text.
#
#   tick-context.sh [--projects-dir DIR] [--limit N] [<transcript>...]
#
# A tick is a transcript whose first user message carries `Tick id: \`tick-…\``; named transcripts are measured
# whatever their brief. A resumed copy (same first message id) counts once. --limit defaults to 20.
# Exit: 0 printed · 1 nothing measurable (or no jq) · 3 usage. Reasoning: loopd-orchestration-cost-and-consistency/task-014.
set -uo pipefail
shopt -s nullglob

usage() { sed -n '4,5p' "$0" >&2; exit 3; }
dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"; limit=20; files=()
while [ $# -gt 0 ]; do
  case "$1" in
    --projects-dir|--limit) [ $# -ge 2 ] || usage ;;
  esac
  case "$1" in
    --projects-dir) dir="$2"; shift 2 ;;
    --limit) limit="$2"; shift 2 ;;
    -*) usage ;;
    *) files+=("$1"); shift ;;
  esac
done
case "$limit" in ''|*[!0-9]*|0) usage ;; esac
command -v jq >/dev/null 2>&1 || { echo "tick-context: jq is required" >&2; exit 1; }

if [ "${#files[@]}" -eq 0 ]; then
  [ -d "$dir" ] || usage
  while IFS= read -r f; do files+=("$f"); done < <(
    find -H "$dir" -mindepth 2 -maxdepth 2 -name '*.jsonl' -type f -print0 2>/dev/null \
      | xargs -0 awk 'FNR == 1 { done = 0 }
          !done && /"type"[[:space:]]*:[[:space:]]*"user"/ { done = 1; if ($0 ~ /Tick id: `tick-/) print FILENAME; nextfile }' 2>/dev/null)
fi
[ "${#files[@]}" -gt 0 ] || { echo "tick-context: no tick transcript under $dir" >&2; exit 1; }

for f in "${files[@]}"; do
  jq -Rrn --arg f "$f" 'first(inputs | fromjson? | select(type == "object" and .type == "assistant"
      and (.message.id | type) == "string" and (.message.usage | type) == "object")) as $a
    | ($a.message.usage) as $u
    | [($a.timestamp // "-"), $a.message.id, ($f | sub(".*/"; "") | sub("\\.jsonl$"; "")), ($a.message.model // "-"),
       ($u.input_tokens // 0), ($u.cache_read_input_tokens // 0), ($u.cache_creation_input_tokens // 0)] | @tsv' "$f" 2>/dev/null
done | sort -t "$(printf '\t')" -k1,1 | awk -F'\t' -v limit="$limit" '
  !seen[$2]++ { n++; L[n] = $0 }
  END {
    if (n == 0) { print "tick-context: no first turn with usage" > "/dev/stderr"; exit 1 }
    from = n > limit ? n - limit + 1 : 1
    for (i = from; i <= n; i++) { split(L[i], a, "\t"); c = a[5] + a[6] + a[7]; v[++m] = c
      printf "session=%s started=%s model=%s input=%d cache_read=%d cache_write=%d context=%d\n", a[3], a[1], a[4], a[5], a[6], a[7], c }
    for (i = 2; i <= m; i++) { x = v[i]; for (j = i - 1; j >= 1 && v[j] > x; j--) v[j + 1] = v[j]; v[j + 1] = x }
    printf "median context=%d ticks=%d\n", (m % 2 ? v[(m + 1) / 2] : int((v[m / 2] + v[m / 2 + 1]) / 2 + 0.5)), m
  }'
