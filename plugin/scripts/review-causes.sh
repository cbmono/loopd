#!/usr/bin/env bash
# review-causes.sh — count the review ledger's labelled comments and name recurring causes; or the changes-requested rate.
#   review-causes.sh [--instance <bundle>] [--since <YYYY-MM-DD>] [--window-days 90]
#   review-causes.sh --rate --repo <o>/<r> [--limit 100] [--record] [--instance <bundle>]
# Counts: per category (`unlabelled` when none), repo, reviewer type and role over the merge months the window touches;
# a cluster is a category (per repo for an org cause) on 3+ distinct PRs, fingerprinted by scope, category and window bucket;
# unless upstreamLearnings is off, a loopd-generic one no pending or reported line names joins upstream-pending.txt (D13).
# Rate: of the last N merged PRs (newest created first), those with a CHANGES_REQUESTED review, a qa `changes-requested`
# verdict at any head or more than one qa or CodeRabbit round (review-rounds.sh), each once; --record appends
# `<ISO 8601> <repo> <rate> <n>` to .loopd/review-ledger/rate.tsv. Exit 0 printed · 1 rate.tsv or the queue not written · 2 `UNKNOWN: <why>` · 3 usage.
# Reasoning: learn-from-pr-reviews/task-003 (D6, D17), task-005 (D13).
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
MIN_PRS=3
PENDING=upstream-pending.txt; REPORTED=upstream-reported.txt

usage() { sed -n '3,4p' "$0" | sed 's/^# *//' >&2; exit 3; }
unknown() { echo "UNKNOWN: $*"; exit 2; }
inst="."; since=""; days=90; rate=0; repo=""; limit=100; record=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--since|--window-days|--repo|--limit) [ $# -ge 2 ] || usage
      case "$1" in --instance) inst="$2" ;; --since) since="$2" ;; --window-days) days="$2" ;; --repo) repo="$2" ;; *) limit="$2" ;; esac
      shift 2 ;;
    --rate) rate=1; shift ;;
    --record) record=1; shift ;;
    *) usage ;;
  esac
done
[[ "$days" =~ ^[1-9][0-9]{0,3}$ ]] && [[ "$limit" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$limit" -le 1000 ] || usage
[ -z "$since" ] || [[ "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || usage
if [ "$rate" -eq 1 ]; then [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [ -z "$since" ] || usage
else [ -z "$repo" ] && [ "$record" -eq 0 ] || usage; fi
[ -f "$inst/instance.config.json" ] || { echo "review-causes: not a bundle: $inst" >&2; exit 3; }
inst="$(cd "$inst" && pwd -P)"
command -v jq >/dev/null 2>&1 || unknown "jq is not on PATH"
LEDGER="$inst/.loopd/review-ledger"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/review-causes.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

if [ "$rate" -eq 0 ]; then
  today="$(jq -rn 'now | strftime("%Y-%m-%d")')"
  [ -n "$since" ] || since="$(jq -rn --argjson d "$days" 'now - $d * 86400 | strftime("%Y-%m-%d")')"
  bucket="${days}d-$(jq -n --argjson d "$days" 'now / 86400 / $d | floor')"
  shards=( "$LEDGER"/[0-9][0-9][0-9][0-9]-[0-9][0-9].jsonl )
  [ -e "${shards[0]}" ] || unknown "no review ledger at $LEDGER"
  : > "$WORK/rows"
  for f in "${shards[@]}"; do
    m="${f##*/}"; [[ ! "${m%.jsonl}" < "${since:0:7}" ]] || continue
    [ -r "$f" ] || unknown "$f is unreadable"
    jq -Rc 'try (fromjson | objects | select((.pr | type) == "string")) catch empty' "$f" > "$WORK/shard" 2>/dev/null \
      || unknown "$f is unreadable"
    [ "$(grep -c . "$WORK/shard")" = "$(grep -c . "$f")" ] || unknown "$f has a row that is not a ledger row"
    cat "$WORK/shard" >> "$WORK/rows"
  done
  echo "review-causes: $(grep -c . "$WORK/rows") comment(s) on $(jq -r .pr "$WORK/rows" | sort -u | grep -c .) merged PR(s), merge months ${since:0:7} to ${today:0:7} (window $since to $today)"
  jq -rs '
    def tbl(f): map(f // "unknown") | group_by(.) | map([length, .[0]]) | sort_by(-.[0], .[1]) | .[] | "\(.[0])\t\(.[1])";
    "== by category ==", tbl(.label // "unlabelled"), "== by repo ==", tbl(.repo), "== by reviewer type ==", tbl(.type),
    "== by role ==", tbl(.role)' "$WORK/rows"
  echo "== clusters: a category on $MIN_PRS+ distinct PRs =="
  printf 'scope\trepo\tcategory\tprs\tfingerprint\n'
  jq -rs --argjson min "$MIN_PRS" '
    map(select(.label | type == "string")) | map(if .generic == true then .scope = "loopd-generic" | .repo = "-" else .scope = "org" end)
    | group_by([.scope, .repo, .label]) | map({scope: .[0].scope, repo: .[0].repo, label: .[0].label, n: (map(.pr) | unique | length)})
    | map(select(.n >= $min)) | sort_by(.scope != "org", -.n, .repo, .label) | .[] | [.scope, .repo, .label, .n] | @tsv' "$WORK/rows" \
    | while IFS=$'\t' read -r scope r cat n; do
        printf '%s\t%s\t%s\t%s\t%s\n' "$scope" "$r" "$cat" "$n" "$(printf '%s\t%s\t%s\t%s' "$scope" "$r" "$cat" "$bucket" | sha | cut -c1-12)"
      done | tee "$WORK/clusters"
  [ "$(bash "$HERE/resolve-config.sh" --instance "$inst" upstreamLearnings 2>/dev/null)" != off ] || exit 0
  { echo; cat "$LEDGER/$PENDING" "$LEDGER/$REPORTED" 2>/dev/null; } > "$WORK/seen"
  awk -F'\t' -v s="$since" 'NR == FNR { seen[$1] = 1; seen[$2] = 1; next }
    $1 == "loopd-generic" && !seen[$5]++ { print $5 "\t" $3 "\t" s }' "$WORK/seen" "$WORK/clusters" > "$WORK/queue"
  [ -s "$WORK/queue" ] || exit 0
  cat "$WORK/queue" >> "$LEDGER/$PENDING" || { echo "review-causes: cannot append to $LEDGER/$PENDING" >&2; exit 1; }
  echo "== upstream: queued for /loopd:report-upstream =="; cut -f1,2 "$WORK/queue"
  exit 0
fi

command -v gh >/dev/null 2>&1 || unknown "gh is not on PATH"
pp=$(( limit < 100 ? limit : 100 )); : > "$WORK/items"; total=""
for (( p = 1; (p - 1) * pp < limit; p++ )); do
  gh api -X GET search/issues -f q="repo:$repo is:pr is:merged" -f sort=created -f order=desc -f per_page="$pp" -f page="$p" \
    > "$WORK/page" 2>/dev/null && jq -e '(.items | type) == "array" and (.total_count | type) == "number"' "$WORK/page" >/dev/null 2>&1 \
    || unknown "$repo: search page $p is unreadable"
  [ "$(jq -r .incomplete_results "$WORK/page")" != true ] || unknown "$repo: the host marked search page $p incomplete"
  [ -n "$total" ] || total="$(jq .total_count "$WORK/page")"
  jq -r '.items[].number' "$WORK/page" >> "$WORK/items"
  [ "$(jq '.items | length' "$WORK/page")" -ge "$pp" ] || break
done
want=$(( total < limit ? total : limit ))
[ "$want" -gt 0 ] || unknown "$repo: no merged PRs"
awk '!s[$0]++' "$WORK/items" | head -n "$want" > "$WORK/prs"
got="$(grep -c . "$WORK/prs")"
[ "$got" -eq "$want" ] || unknown "$repo: the search returned $got of $want merged PRs"

cache="$inst/.loopd/.pr-cache"; mkdir -p "$cache" 2>/dev/null || unknown "cannot create $cache"
hit=0; formal=0; qafail=0; rounds=0
while IFS= read -r n; do
  gh api --paginate "repos/$repo/pulls/$n/reviews?per_page=100" > "$WORK/page" 2>/dev/null </dev/null \
    && jq -se 'add // [] | type == "array"' "$WORK/page" >/dev/null 2>&1 || unknown "$repo#$n: reading its reviews failed"
  if jq -se 'add // [] | any(.[]; .state == "CHANGES_REQUESTED")' "$WORK/page" >/dev/null; then formal=$((formal + 1)); hit=$((hit + 1)); continue; fi
  v="$(bash "$HERE/review-rounds.sh" "$n" --for qa --verdicts --repo "$repo" --instance "$inst" 2>/dev/null </dev/null)"
  [ "$?" -le 1 ] || unknown "$repo#$n: review-rounds.sh could not count its qa rounds"
  if grep -q ' changes-requested$' <<<"$v"; then qafail=$((qafail + 1)); hit=$((hit + 1)); continue; fi
  c="$(bash "$HERE/review-rounds.sh" "$n" --for coderabbit --repo "$repo" --instance "$inst" --cache "$cache" 2>/dev/null </dev/null)"
  [ "$?" -le 1 ] && [[ "$c" =~ ^[0-9]+$ ]] || unknown "$repo#$n: review-rounds.sh could not count its CodeRabbit rounds"
  if [ "$(grep -c . <<<"$v")" -gt 1 ] || [ "$c" -gt 1 ]; then rounds=$((rounds + 1)); hit=$((hit + 1)); fi
done < "$WORK/prs"
r="$(jq -rn --argjson h "$hit" --argjson n "$want" '$h / $n * 100 | round / 100 | tostring')"
echo "review-causes: $repo — changes requested on $hit of $want merged PR(s), rate $r (first source: formal $formal, qa verdict $qafail, rounds $rounds)"
[ "$record" -eq 1 ] || exit 0
mkdir -p "$LEDGER" && printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$repo" "$r" "$want" >> "$LEDGER/rate.tsv" \
  || { echo "review-causes: cannot append to $LEDGER/rate.tsv" >&2; exit 1; }
echo "recorded: $LEDGER/rate.tsv"
