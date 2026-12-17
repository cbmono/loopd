#!/usr/bin/env bash
#
# resolve-threads.sh — resolve the review threads a round fixed or answered, after the push; leave the rest open with a reason.
#
#   Usage: resolve-threads.sh <pr> --repo <o>/<r> --head <sha> --role <role> [--instance <bundle>] < lines
#          resolve-threads.sh --audit <pr> --repo <o>/<r> --head <sha> [--instance <bundle>]
#   A line: `<thread-url> fixed <sha>` · `<thread-url> answered <reason>` · `<thread-url> human Q<n>`. Prints one
#   `resolved <url> [declined]` or `left-open <url> fix-not-on-head|declined|Q<n>|not-found` per line. --audit only reads
#   review-next.sh's thread record at the head: one `note:` line naming threads open with no marker reply, or nothing.
# Exit 0 · 1 a line left open by a fault (fix-not-on-head, not-found) · 2 unknown or usage: over 100 threads, a moved head, a failed read or write (earlier lines stand).
# Reasoning: conventions/review.md → "Resolve or answer every reviewer-authored thread before you re-request".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '5,9p' "$0" | sed 's/^# *//' >&2; exit 2; }
unknown() { echo "unknown: $1" >&2; exit 2; }
MARK='<!-- loopd-thread: %s -->'

pr=""; nwo=""; head=""; role=""; inst=""; audit=""
while [ $# -gt 0 ]; do
  case "$1" in
    --audit) audit=yes; shift ;;
    --repo|--head|--role|--instance)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --repo) nwo="$2" ;; --head) head="$2" ;; --role) role="$2" ;; --instance) inst="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$pr" ] || usage; pr="$1"; shift ;;
  esac
done
[[ "$pr" =~ ^[0-9]+$ ]] && [[ "$nwo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ "$head" =~ ^[0-9a-f]{40}$ ]] || usage
if [ -z "$inst" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "$CLAUDE_PROJECT_DIR/instance.config.json" ]; then inst="$CLAUDE_PROJECT_DIR"
  else . "$HERE/bundle-paths.sh" && inst="$(ab_find_bundle "$PWD")" || inst="$PWD"; fi
fi

if [ -n "$audit" ]; then
  rec="$inst/.loopd/.pr-cache/threads_${nwo%%/*}_${nwo##*/}_$pr.txt"
  [ -f "$rec" ] || unknown "no thread record for $nwo#$pr (review-next.sh writes it)"
  [ "$(head -n 1 "$rec")" = "head $head" ] || unknown "the thread record for $nwo#$pr is not at $head"
  open="$(awk '$1 == "thread:" && $3 == "-" { printf " %s", $2 }' "$rec")"
  n="$(printf '%s' "$open" | wc -w | tr -d ' ')"
  [ "$n" -eq 0 ] || echo "note: $n review thread(s) left open at ${head:0:7} with no marker reply and no Q<n>:$open"
  exit 0
fi

LINES=()
while IFS= read -r l || [ -n "$l" ]; do
  [ -n "${l//[[:space:]]/}" ] || continue
  read -r u v a <<<"$l"
  case "$v" in
    fixed) [[ "$a" =~ ^[0-9a-f]{7,40}$ ]] || usage ;;
    answered) [ -n "$a" ] || usage ;;
    human) [[ "$a" =~ ^Q[0-9]+$ ]] || usage ;;
    *) usage ;;
  esac
  [[ "$u" =~ ^https://[^[:space:]]+$ ]] || usage
  LINES+=("$l")
done
[ "${#LINES[@]}" -gt 0 ] && [ -n "$role" ] || usage
sig="$("$HERE/role-signature.sh" "$role" --instance "$inst" 2>/dev/null)" && [ -n "$sig" ] || unknown "role-signature.sh could not sign as $role"
mjq="$(cat "$HERE/lib/thread-mark.jq" 2>/dev/null)" && [ -n "$mjq" ] || unknown "lib/thread-mark.jq is unreadable"

json="$(gh api graphql -F owner="${nwo%%/*}" -F name="${nwo##*/}" -F number="$pr" -f query='query($owner:String!,$name:String!,$number:Int!){
  repository(owner:$owner,name:$name){pullRequest(number:$number){headRefOid author{login}
    reviewThreads(first:100){totalCount nodes{id isResolved
      comments(first:100){totalCount nodes{url body author{__typename login}}}}}}}}' 2>/dev/null)" \
  || unknown "the review threads of $nwo#$pr are unreadable"
T="$(printf '%s' "$json" | jq -r --arg h "$head" "$mjq"'
  .data.repository.pullRequest
  | if .headRefOid != $h then error("moved") elif .reviewThreads.totalCount > 100 then error("over") else . end
  | thread_login as $a | .reviewThreads.nodes[]
  | [ .id, (.isResolved | tostring),
      (if .comments.totalCount > 100 then "unread"
       elif (.comments.nodes[0].author.__typename // "") == "Bot" or ((.comments.nodes[0].author.login // "") | test("\\[bot\\]$")) then "bot"
       else "user" end),
      (.comments.nodes[0] | thread_login | if . == "" then "-" else . end),
      (.comments.nodes | thread_mark($a)), (.comments.nodes | newest_mark($a)),
      ([.comments.nodes[].url] | join(" ")) ] | @tsv' 2>/dev/null)" \
  || unknown "the review threads of $nwo#$pr are over 100, unreadable, or its head moved from $head"

REQ=""
required() { # 0 when <login> is a requiredReviewers login of the repo
  if [ -z "$REQ" ]; then
    REQ="$(bash "$HERE/resolve-reviewer.sh" --instance "$inst" --required "$nwo" 2>/dev/null)"
    case $? in 0) REQ="$(printf '%s\n' $REQ | tr '[:upper:]' '[:lower:]')" ;; 1) REQ="-" ;; *) unknown "the requiredReviewers of $nwo are unreadable" ;; esac
  fi
  printf '%s\n' "$REQ" | grep -qx "$1"
}
reply() { # <thread id> <marker value> <text>
  local b; b="$(printf '%s\n%s\n%s' "$3" "$sig" "$(printf "$MARK" "$2")")"
  [ -n "$(gh api graphql -F t="$1" -f b="$b" -f query='mutation($t:ID!,$b:String!){
      addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$t,body:$b}){comment{id}}}' \
      --jq '.data.addPullRequestReviewThreadReply.comment.id // empty' 2>/dev/null)" ] || unknown "the reply on $u could not be posted"
}
resolve() { # <thread id>
  [ "$(gh api graphql -F t="$1" -f query='mutation($t:ID!){resolveReviewThread(input:{threadId:$t}){thread{isResolved}}}' \
      --jq '.data.resolveReviewThread.thread.isResolved' 2>/dev/null)" = true ] || unknown "resolveReviewThread failed on $u"
}
on_head() { # <sha> — 0 on the head, 1 not (an unpushed sha is a 404), else unknown
  local out st; out="$(gh api "/repos/$nwo/compare/$1...$head" 2>/dev/null)"
  st="$(printf '%s' "$out" | jq -r 'if (.status | type) == "string" and (.message | not) then .status
    elif .message == "Not Found" then "missing" else "" end' 2>/dev/null)"
  case "$st" in ahead|identical) return 0 ;; behind|diverged|missing) return 1 ;; esac
  unknown "compare $1...$head is unreadable"
}

rc=0
for l in "${LINES[@]}"; do
  read -r u v a <<<"$l"
  row="$(printf '%s\n' "$T" | awk -F '\t' -v u="$u" '{ n = split($7, w, " "); for (i = 1; i <= n; i++) if (w[i] == u) { print; exit } }')"
  [ -n "$row" ] || { echo "left-open $u not-found"; rc=1; continue; }
  IFS=$'\t' read -r id done who login mark newest _ <<<"$row"
  [ "$who" != unread ] || unknown "thread $u has over 100 comments"
  case "$v:$done" in
    *:true) case "$v" in answered) echo "resolved $u declined" ;; *) echo "resolved $u" ;; esac ;;
    fixed:*)
      on_head "$a" || { echo "left-open $u fix-not-on-head"; rc=1; continue; }
      [ "$mark" = - ] || [ "$mark" = fixed ] || reply "$id" fixed "Fixed in $a."
      resolve "$id"; echo "resolved $u" ;;
    answered:*)
      close=""; [ "$who" != bot ] || required "$login" || close=yes
      [ "$newest" = declined ] || reply "$id" declined "$a"
      if [ -n "$close" ]; then resolve "$id"; echo "resolved $u declined"; else echo "left-open $u declined"; fi ;;
    human:*)
      [ "$mark" = "$a" ] || reply "$id" "$a" "Left open for the owner: $a in the task's open questions."
      echo "left-open $u $a" ;;
  esac
done
exit "$rc"
