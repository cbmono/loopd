#!/usr/bin/env bash
# review-harvest.sh — append merged PRs' review comments to the bundle's review ledger, by rule, no model.
#   review-harvest.sh [--instance <bundle>] [--repo <o>/<r>]
# Repos: --repo, else every task and project `target_repo` and `defaultRepo`. Per repo, the merged PRs past its
# line in .loopd/review-ledger/cursor.tsv, oldest first, 50 a run; one row per kept review body, inline and issue
# comment in .loopd/review-ledger/<YYYY-MM merged>.jsonl, its text (4,000 chars) only in gitignored .loopd/.review-text/,
# at most 2,000 texts, the oldest dropped and its row marked `unlabelled: dropped`. Drops bare triggers, empty bodies,
# CodeRabbit boilerplate and the PR author's own comments but a qa verdict; one row per hash a PR.
# Exit 0 done, or .loopd/.review-harvest.lock held · 1 a read or write failed or the 30-minute bound hit, the cursor at
# the last written PR · 2 usage. learn-from-pr-reviews (D1-D3).
# Then review-label.sh and review-propose.sh under this lock, exits ignored. Started detached by tick-end.sh close. Reasoning: task-001/002/004.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
MAX_PRS=50; MAX_CHARS=4000; MAX_TEXTS="${REVIEW_HARVEST_MAX_TEXTS:-2000}"
MAX_SECONDS="${REVIEW_HARVEST_MAX_SECONDS:-1800}"
BOILER='auto-generated comment: (summarize|rate limited|skip review)|walkthrough_start|summary by coderabbit|rate limit exceeded|review skipped'

usage() { echo "usage: review-harvest.sh [--instance <bundle>] [--repo <o>/<r>]" >&2; exit 2; }
inst="."; only=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--repo) [ $# -ge 2 ] || usage
      if [ "$1" = --instance ]; then inst="$2"; else only="$2"; fi; shift 2 ;;
    *) usage ;;
  esac
done
[ -f "$inst/instance.config.json" ] || { echo "review-harvest: not a bundle: $inst" >&2; exit 2; }
[ -z "$only" ] || [[ "$only" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
inst="$(cd "$inst" && pwd -P)"
for t in jq gh; do command -v "$t" >/dev/null 2>&1 || { echo "review-harvest: $t is required" >&2; exit 1; }; done
LEDGER="$inst/.loopd/review-ledger"; CUR="$LEDGER/cursor.tsv"; TEXT="$inst/.loopd/.review-text"
LOCK="$inst/.loopd/.review-harvest.lock"

# shellcheck source=lib/review-lock.sh
. "$HERE/lib/review-lock.sh"
mkdir -p "$inst/.loopd" || exit 1
rl_take "$LOCK" || { echo "review-harvest: $LOCK is held — nothing done"; exit 0; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/review-harvest.XXXXXX")" || { rl_release "$LOCK"; exit 1; }
( trap 'kill "${s:-}" 2>/dev/null; exit 0' TERM; sleep "$MAX_SECONDS" & s=$!; wait "$s" && kill -TERM $$ ) >/dev/null 2>&1 &
WD=$!; RUN=""
trap 'kill "$WD" 2>/dev/null; rm -rf "$WORK"; rl_release "$LOCK"' EXIT
trap '[ -z "$RUN" ] || kill "$RUN" 2>/dev/null; echo "review-harvest: stopped at its ${MAX_SECONDS} s bound" >&2; exit 1' TERM
mkdir -p "$LEDGER" "$TEXT" || exit 1
[ -e "$TEXT/.gitignore" ] || printf '*\n' > "$TEXT/.gitignore"

bg() {
  local out="$1" rc; shift
  "$@" > "$out" 2>/dev/null </dev/null & RUN=$!
  wait "$RUN"; rc=$?; RUN=""; return "$rc"
}
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
front() {
  local f="$1"; shift
  awk -v f="$f" 'FNR == 1 { n = 0 } /^---[ \t]*$/ { n++; next }
    n == 1 && index($0, f ":") == 1 { v = substr($0, length(f) + 2); gsub(/["\047]/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v); print FILENAME "\t" v }' "$@" 2>/dev/null
}
tasks=( "$inst"/projects/*/tasks/*.md )
[ -e "${tasks[0]}" ] || tasks=()
if [ -n "$only" ]; then repos="$only"
else
  repos="$( { jq -r '.defaultRepo // empty | strings' "$inst/instance.config.json" 2>/dev/null
    front target_repo "$inst"/projects/*/project.md ${tasks[@]+"${tasks[@]}"} | cut -f2; } \
    | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' | sort -u)"
fi
[ "${#tasks[@]}" -eq 0 ] || LC_ALL=C join -t $'\t' <(front branch "${tasks[@]}" | LC_ALL=C sort) <(front assignee "${tasks[@]}" | LC_ALL=C sort) \
  | awk -F'\t' '$2 != "" && $3 != "" { print $2 "\t" $3 }' > "$WORK/roles"
touch "$WORK/roles"
cat "$LEDGER"/*.jsonl 2>/dev/null | jq -Rr 'fromjson? | objects | "\(.pr)\t\(.hash)"' > "$WORK/seen"

harvest_pr() {
  local repo="$1" at="$2" num="$3" url="$4" head="$5" author="$6" e role shard c h n=0
  for e in "pulls/$num/reviews" "pulls/$num/comments" "issues/$num/comments"; do
    bg "$WORK/page" gh api --paginate "repos/$repo/$e?per_page=100" \
      && jq -s 'add // [] | if type == "array" then . else error end' "$WORK/page" > "$WORK/${e//\//_}" 2>/dev/null || { echo "review-harvest: $repo#$num: reading $e failed" >&2; return 1; }
  done
  role="$(awk -F'\t' -v b="$head" '$1 == b { print $2; exit }' "$WORK/roles")"
  jq -c -n --arg author "$author" --argjson trig "$7" --argjson decl "$8" --arg boiler "$BOILER" --argjson max "$MAX_CHARS" \
    --slurpfile r "$WORK/pulls_${num}_reviews" --slurpfile i "$WORK/pulls_${num}_comments" --slurpfile c "$WORK/issues_${num}_comments" '
    def low: ascii_downcase | sub("\\[bot\\]$"; "");
    ($r[0] | map(. + {source: "review"})) + ($i[0] | map(. + {source: "inline"})) + ($c[0] | map(. + {source: "issue"}))
    | .[] | (.user.login // "") as $login | ($login | low) as $l | ((.body // "") | gsub("\r"; "")) as $body
    | ($body | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $norm
    | select($norm != "" and (($norm | ascii_downcase) as $n | any($trig[]; . == $n) | not))
    | (if $l == "coderabbitai" then "coderabbit"
       elif ($body | test("(^|\\n)[ \\t]*<!--[ \\t]*okf-verdict[ \\t]+v[0-9]+[ \\t]*(\\n|$)")) then "qa"
       elif any($decl[]; . == $l) then "declared"
       elif .user.type == "Bot" then "bot" else "human" end) as $type
    | select($type != "coderabbit" or ($body | test($boiler; "i") | not))
    | select($l != ($author | low) or $type == "qa")
    | {source, login: $login, type: $type, norm: $norm, text: $body[0:$max]}' > "$WORK/kept" 2>/dev/null \
    || { echo "review-harvest: $repo#$num: unreadable comments" >&2; return 1; }
  : > "$WORK/rows"; : > "$WORK/texts"
  while IFS= read -r c; do
    h="$(jq -j .norm <<<"$c" | sha)"
    grep -qxF "$url	$h" "$WORK/seen" && continue
    printf '%s\t%s\n' "$url" "$h" >> "$WORK/seen"; printf '%s\n' "$h" >> "$WORK/texts"
    jq -j .text <<<"$c" > "$WORK/t.$h"
    jq -c --arg pr "$url" --arg repo "$repo" --arg role "${role:-human}" --arg h "$h" \
      '{pr: $pr, repo: $repo, login, type, role: $role, source, hash: $h}' <<<"$c" >> "$WORK/rows"
    n=$((n + 1))
  done < "$WORK/kept"
  shard="$LEDGER/${at:0:7}.jsonl"
  [ "$n" -eq 0 ] || cat "$WORK/rows" >> "$shard" 2>/dev/null || { echo "review-harvest: $repo#$num: cannot append to $shard" >&2; return 1; }
  while IFS= read -r h; do [ -e "$TEXT/$h.txt" ] || mv -f "$WORK/t.$h" "$TEXT/$h.txt"; done < "$WORK/texts"
  ROWS=$((ROWS + n))
}

set_cursor() {
  local tmp; tmp="$(mktemp "$LEDGER/.cursor.XXXXXX")" || return 1
  { awk -F'\t' -v r="$1" '$1 != r' "$CUR" 2>/dev/null; printf '%s\t%s\t%s\n' "$1" "$2" "$3"; } | LC_ALL=C sort > "$tmp" \
    && mv -f "$tmp" "$CUR" || { rm -f "$tmp"; return 1; }
}

harvest_repo() {
  local repo="$1" ca cn page=1 out last trig decl rv at num url head author done_=0
  IFS=$'\t' read -r ca cn < <(awk -F'\t' -v r="$repo" '$1 == r { print $2 "\t" $3 }' "$CUR" 2>/dev/null)
  : > "$WORK/prs"
  while :; do
    bg "$WORK/page" gh api -X GET "repos/$repo/pulls?state=closed&sort=updated&direction=desc&per_page=100&page=$page" \
      && out="$(cat "$WORK/page")" \
      && jq -e 'type == "array"' <<<"$out" >/dev/null 2>&1 || { echo "review-harvest: $repo: listing merged PRs failed" >&2; return 1; }
    jq -r '.[] | select(.merged_at != null) | [.merged_at, .number, .html_url, .head.ref, .user.login] | @tsv' <<<"$out" >> "$WORK/prs"
    [ "$(jq length <<<"$out")" -ge 100 ] || break
    last="$(jq -r '.[-1].updated_at // empty' <<<"$out")"
    [ -z "${ca:-}" ] || [ -z "$last" ] || [[ ! "$last" < "$ca" ]] || break
    page=$((page + 1))
  done
  bg "$WORK/rv" bash "$HERE/resolve-reviewer.sh" --instance "$inst" "$repo" && rv="$(cat "$WORK/rv")" || rv=""
  trig="$(printf '@coderabbitai review\n%s\n' "$(cut -f3 <<<"$rv")" | jq -R 'select(. != "" and . != "-") | ascii_downcase' | jq -cs 'unique')"
  decl="$(awk -F'\t' '$1 == "configured" || $1 == "required" { print $2 }' <<<"$rv" | jq -R 'select(. != "") | ascii_downcase' | jq -cs .)"
  while IFS=$'\t' read -r at num url head author; do
    harvest_pr "$repo" "$at" "$num" "$url" "$head" "$author" "$trig" "$decl" || return 1
    set_cursor "$repo" "$at" "$num" || { echo "review-harvest: $repo: cannot write $CUR" >&2; return 1; }
    done_=$((done_ + 1))
  done < <(awk -F'\t' -v a="${ca:-}" -v n="${cn:-0}" '$1 > a || ($1 == a && $2 + 0 > n + 0)' "$WORK/prs" \
           | LC_ALL=C sort -t $'\t' -k1,1 -k2,2n -u | head -n "$MAX_PRS")
  echo "review-harvest: $repo — $done_ PR(s)"
}

cap_texts() {
  local n drop
  cat "$LEDGER"/*.jsonl 2>/dev/null | jq -Rr 'fromjson? | objects | select(.label == null and .unlabelled == null) | .hash' \
    | awk '!s[$0]++' | while IFS= read -r h; do [ -e "$TEXT/$h.txt" ] && echo "$h"; done > "$WORK/order"
  n="$(wc -l < "$WORK/order" | tr -d ' ')"; [ "$n" -gt "$MAX_TEXTS" ] || return 0
  drop="$(head -n $((n - MAX_TEXTS)) "$WORK/order" | jq -Rs 'split("\n") | map(select(. != "") | {(.): true}) | add // {}')"
  for f in "$LEDGER"/*.jsonl; do
    jq -Rr --argjson d "$drop" '. as $raw | (fromjson? // null) as $o
      | if ($o | type) == "object" and $o.label == null and $o.unlabelled == null and $d[$o.hash // ""]
        then $o + {unlabelled: "dropped"} | tojson else $raw end' "$f" > "$WORK/shard" && mv -f "$WORK/shard" "$f" || return 1
  done
  head -n $((n - MAX_TEXTS)) "$WORK/order" | while IFS= read -r h; do rm -f "$TEXT/$h.txt"; done
}

ROWS=0; rc=0
while IFS= read -r repo; do [ -z "$repo" ] || harvest_repo "$repo" || rc=1; done <<<"$repos"
cap_texts || { echo "review-harvest: marking dropped texts failed" >&2; rc=1; }
echo "review-harvest: $ROWS row(s) appended"
bg "$WORK/label" bash "$HERE/review-label.sh" --instance "$inst"; lrc=$?
cat "$WORK/label" 2>/dev/null; [ "$lrc" -eq 0 ] || echo "review-harvest: review-label.sh exit $lrc — the rows stay unlabelled" >&2
bg "$WORK/propose" bash "$HERE/review-propose.sh" --instance "$inst"; prc=$?
cat "$WORK/propose" 2>/dev/null; [ "$prc" -eq 0 ] || echo "review-harvest: review-propose.sh exit $prc — nothing proposed" >&2
exit "$rc"
