#!/usr/bin/env bash
# forge-pr.sh <url> <reviewer> <trigger> <own ids> [<url> <reviewer> <trigger> <own ids>]...
# The bash twin of `plugin/core forge lines`: reads each PR with its own `gh api graphql` call,
# paging status contexts and review threads 100 at a time (PR_PAGES at most), and prints one
# `<url>\t<pr line>` per PR, or `<url>\tCAUSE\t<why>` and stops at the first it cannot read.
# <trigger> `required` (a `requiredReviewers` login) times the wait from the PR's last ready-for-review, else its createdAt.
# <reviewer>, <trigger> and <own ids> are tick-delta.sh's TICK_DELTA_REVIEWER, _TRIGGER and _OWN.
# Exit 0 · 2 usage. Called by tick-delta.sh, through the core.forge shim. Tests: tests/forge.test.sh.
set -uo pipefail
unset CDPATH
[ $# -gt 0 ] && [ $(($# % 4)) -eq 0 ] || { sed -n '2p' "$0" >&2; exit 2; }
PERR="$(mktemp "${TMPDIR:-/tmp}/forge-pr.XXXXXX")" || exit 2
trap 'rm -f "$PERR"' EXIT

CTX_NODES='totalCount pageInfo{hasNextPage endCursor} nodes{__typename
    ... on CheckRun{name status conclusion isRequired(pullRequestNumber:$n)}
    ... on StatusContext{context state description isRequired(pullRequestNumber:$n)}}'
PR_QUERY='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){
  state headRefOid reviewDecision mergeable mergeStateStatus reviews(last:1){totalCount nodes{id state submittedAt author{login}}}
  reviewThreads(first:100){totalCount pageInfo{hasNextPage endCursor} nodes{isResolved}}
  comments(last:20){nodes{id databaseId author{login __typename} body createdAt}}
  commits(last:1){nodes{commit{committedDate statusCheckRollup{contexts(first:100){'"$CTX_NODES"'}}}}}}}}'
REVIEWED='state createdAt reviewed:reviews(last:100){nodes{state submittedAt body author{login}}}
  ready:timelineItems(last:1,itemTypes:[READY_FOR_REVIEW_EVENT]){nodes{... on ReadyForReviewEvent{createdAt}}}'
CTX_PAGE='query($o:String!,$r:String!,$n:Int!,$c:String!){repository(owner:$o,name:$r){pullRequest(number:$n){
  headRefOid commits(last:1){nodes{commit{statusCheckRollup{contexts(first:100,after:$c){'"$CTX_NODES"'}}}}}}}}'
THR_PAGE='query($o:String!,$r:String!,$n:Int!,$c:String!){repository(owner:$o,name:$r){pullRequest(number:$n){
  headRefOid reviewThreads(first:100,after:$c){totalCount pageInfo{hasNextPage endCursor} nodes{isResolved}}}}}'
PR_PAGES=10
PR_JQ='def ep: if type == "string" then (try fromdateiso8601 catch "-") else "-" end;
def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
def mine($ids): ((.databaseId // "") | tostring) as $d | $d != "" and any($ids[]; . == $d);
def own($tg; $rl): $tg != "" and type == "object" and (.body | type) == "string" and (.body | trim) == $tg
  and .author.__typename != "Bot" and ((.author.login // "") | ascii_downcase | sub("\\[bot\\]$"; "")) != $rl;
.data.repository.pullRequest as $p
| ($p.reviews.nodes // [] | last) as $r
| ($p.commits.nodes // [] | last) as $c
| ($p.comments.nodes | if type == "array" then . else [] end) as $ks
| ($ENV.TICK_DELTA_OWN // "" | split(" ") | map(select(. != ""))) as $ids
| ($ENV.TICK_DELTA_TRIGGER == "required") as $rq
| (if $rq then "" else $ENV.TICK_DELTA_TRIGGER // "" | trim end) as $tg
| ([$ks[] | select(own($tg; $ENV.TICK_DELTA_REVIEWER // "-"))] | last) as $lt
| ([$ks[] | select(mine($ids) | not)] | last) as $ln
| (if $lt != null then $lt elif $ln != null then $ln elif ($ks | length) >= 20 then $ks[0] else null end) as $l
| ([$ks[] | select(own($tg; $ENV.TICK_DELTA_REVIEWER // "-") or mine($ids) | not)] | last) as $kn
| (if $kn != null then $kn elif ($ks | length) >= 20 then $ks[0] else null end) as $k
| ($c.commit.statusCheckRollup.contexts // {totalCount: 0, nodes: []}) as $x
| ($x.nodes // []) as $s
| $p.reviewThreads as $t
| (if ($p | type) != "object" then "no pullRequest object"
   elif ($p.reviews.totalCount | type) != "number" then "no review count"
   elif ($c.commit | type) != "object" then "no head commit object"
   elif $p.reviews.totalCount > 0 and (($r.id // "") == "" or ($r.state // "") == "") then "a counted review with no id or state"
   elif ($p.mergeable | type) != "string" then "no mergeable state"
   elif ($p.mergeStateStatus | type) != "string" then "no merge state status"
   elif ($s | type) != "array" then "status contexts not a list"
   elif ($x.totalCount | type) != "number" then "no status context count"
   elif $x.totalCount > ($s | length) then
     (if $x.pageInfo.hasNextPage == true then "PAGED"
      else "\($x.totalCount) status contexts at the head, \($s | length) read (no next page)" end)
   elif any($s[]; if .__typename == "CheckRun" then (.name | type) != "string" or (.status | type) != "string"
                  elif .__typename == "StatusContext" then (.state | type) != "string" else true end)
     then "a status context with no name or state"
   elif ($p.comments.nodes | type) != "array" then "comments not a list"
   elif any($ks[]; type != "object" or (.id // "") == "") then "a comment with no id"
   elif ($t.totalCount | type) != "number" then "no review thread count"
   elif ($t.nodes | type) != "array" then "review threads not a list"
   elif $t.totalCount > ($t.nodes | length) then
     (if $t.pageInfo.hasNextPage == true then "PAGED"
      else "\($t.totalCount) review threads, \($t.nodes | length) read (no next page)" end)
   elif any($t.nodes[]; (.isResolved | type) != "boolean") then "a review thread with no isResolved"
   else "" end) as $why
| if $why == "PAGED" then "PAGED\t\(tojson)"
  elif $why != "" then "UNREADABLE\t\($why)"
  else [$p.state, $p.headRefOid, ($p.reviewDecision // "NONE"), "merge=\($p.mergeable)/\($p.mergeStateStatus)",
        "threads=\([$t.nodes[] | select(.isResolved | not)] | length)",
        "reviews=\($p.reviews.totalCount):\($r.id // "-"):\($r.state // "-")",
        "comments=\($k.id // "-"):\($k.author.login // "-")",
        "status=\([$s[] | if .__typename == "CheckRun" then [.name, .status, (.conclusion // "-")]
                          else [.context, .state, .description] end] | sort | tojson)"] | join(" ")
       + "\t\($c.commit.committedDate // "-") \([$s[] | select(.isRequired == true and
           (if .__typename == "CheckRun" then .status != "COMPLETED" else .state == "PENDING" or .state == "EXPECTED" end))] | length)"
       + "\t" + (if $rq then $ENV.TICK_DELTA_REVIEWER as $rl
           | ([$p.reviewed.nodes // [] | .[] | select((.author.login // "" | ascii_downcase | sub("\\[bot\\]$"; "")) == $rl
                and (.state != "COMMENTED" or (.body // "" | trim) != "") and (.submittedAt | ep) != "-")] | last) as $v
           | "required:\($rl) \($p.ready.nodes | if type != "array" then "-" elif length > 0 then last.createdAt | ep else $p.createdAt | ep end) \(if $v then "\($rl) \($v.submittedAt | ep)" else "- -" end)"
         else "\($l.id // "-") \($l.createdAt | ep) \($r.author.login // "-" | ascii_downcase | sub("\\[bot\\]$"; "")) \($r.submittedAt | ep)" end)
  end'

pr_pages() { # <PAGED JSON> -> the PR_JQ line over every page, or why the read stopped (exit 1)
  local json="$1" conn q what n c count page
  command -v jq >/dev/null 2>&1 || { printf 'more than 100 status contexts or review threads, and no jq to merge their pages'; return 1; }
  for conn in '.data.repository.pullRequest.commits.nodes[0].commit.statusCheckRollup.contexts' \
              '.data.repository.pullRequest.reviewThreads'; do
    case "$conn" in *contexts) q="$CTX_PAGE"; what="status contexts at the head" ;; *) q="$THR_PAGE"; what="review threads" ;; esac
    n=1
    while [ "$(jq -r "$conn.pageInfo.hasNextPage" <<<"$json" 2>/dev/null)" = true ]; do
      count="$(jq -r "$conn | \"\\(.totalCount) $what, \\(.nodes | length) read\"" <<<"$json" 2>/dev/null)"
      [ "$n" -lt "$PR_PAGES" ] || { printf '%s (page bound %s reached)' "$count" "$PR_PAGES"; return 1; }
      n=$((n + 1))
      c="$(jq -r "$conn.pageInfo.endCursor // \"\"" <<<"$json" 2>/dev/null)"
      [ -n "$c" ] || { printf '%s (page %s has no cursor)' "$count" "$n"; return 1; }
      page="$(gh api graphql --hostname "$host" -f o="$owner" -f r="$repo" -F n="$num" -f c="$c" -f query="$q" 2>/dev/null)" \
        && json="$(printf '%s\n%s\n' "$json" "$page" | jq -cs ".[0].data.repository.pullRequest.headRefOid as \$h
             | (.[1] | $conn) as \$q | .[1].data.repository.pullRequest.headRefOid as \$qh
             | if \$qh != \$h or (\$q.nodes | type) != \"array\" or (\$q.pageInfo.hasNextPage | type) != \"boolean\" then error
               else .[0] | $conn |= (.nodes += \$q.nodes | .pageInfo = \$q.pageInfo) end" 2>/dev/null)" \
        || { printf '%s (page %s unreadable)' "$count" "$n"; return 1; }
    done
  done
  jq -r "$PR_JQ" <<<"$json" 2>/dev/null | grep -v '^PAGED' || { printf 'its pages did not merge'; return 1; }
}

while [ $# -gt 0 ]; do
  u="$1"; TICK_DELTA_REVIEWER="$2"; TICK_DELTA_TRIGGER="$3"; TICK_DELTA_OWN="$4"; shift 4
  export TICK_DELTA_REVIEWER TICK_DELTA_TRIGGER TICK_DELTA_OWN
  stop() { printf '%s\tCAUSE\t%s\n' "$u" "$1"; exit 0; }
  command -v gh >/dev/null 2>&1 || stop "gh not found, and $u is open"
  IFS=/ read -r host owner repo _ num <<<"${u#https://}"
  case "$num" in ''|*[!0-9]*) stop "bad PR URL $u" ;; esac
  # GraphQL, not `gh pr view`: its statusCheckRollup drops a commit status's description,
  # the only field that tells a rate-limited reviewer's SUCCESS from a completed review.
  q="$PR_QUERY"; [ "$TICK_DELTA_TRIGGER" != required ] || q="${PR_QUERY/state/$REVIEWED}"
  line="$(gh api graphql --hostname "$host" -f o="$owner" -f r="$repo" -F n="$num" \
          -f query="$q" --jq "$PR_JQ" 2>"$PERR")" \
    || stop "gh PR query failed for $u: $(head -n1 "$PERR")"
  case "$line" in *$'\n'*) stop "gh PR query for $u answered more than one line" ;; esac
  case "$line" in PAGED$'\t'*) line="$(pr_pages "${line#PAGED$'\t'}")" || stop "gh PR query for $u: $line" ;; esac
  case "$line" in UNREADABLE$'\t'*) stop "gh PR query for $u: ${line#UNREADABLE$'\t'}" ;; esac
  printf '%s\t%s\n' "$u" "$line"
done
