#!/usr/bin/env bash
#
# merge-line.sh — the human's merge command for one 🔀 merge row, built here and never by a model:
#   merge-line.sh <pr url> <reviewed head>   -> `gh pr merge <n> --repo <o>/<r> --<method> --match-head-commit <sha>`
#   merge-line.sh --filter                   -> stdin through; a lib/merge-row.awk mark becomes that line
# One bounded `gh api graphql` read of headRefOid, state, the base, the default branch and the repo's merge
# methods; the command prints only when the live head is the head review-next.sh --merge-row stored, the PR is
# OPEN and its base is the default branch, with the first allowed of squash, merge, rebase, else one `  > `
# note. It prints a command and runs none. After a timed-out read, --filter reads no more. Reasoning: docs/conventions.md #3.
# Exit: 0 command · 1 head moved, not open or base not default · 2 head or base unknown, or no merge method · 3 usage · 4 timed out.
set -uo pipefail
unset CDPATH
BOUND_S="${MERGE_LINE_TIMEOUT_S:-10}"

unknown() { echo "  > head unknown — $1; no merge command"; exit "${2:-2}"; }

Q='query($owner:String!,$name:String!,$n:Int!){repository(owner:$owner,name:$name){squashMergeAllowed mergeCommitAllowed rebaseMergeAllowed defaultBranchRef{name} pullRequest(number:$n){headRefOid state baseRefName baseRef{associatedPullRequests(states:OPEN,first:1){totalCount}}}}}'
JQ='.data.repository | [.pullRequest.headRefOid, .pullRequest.state, .squashMergeAllowed, .mergeCommitAllowed, .rebaseMergeAllowed, (.pullRequest.baseRefName // ""), (.defaultBranchRef.name // ""), (.pullRequest.baseRef.associatedPullRequests.totalCount // 0)] | map(tostring) | join(" ")'

one() { # <pr url> <reviewed head>
  local url="$1" want="$2" nwo n out rc t="" live state sq mc rb base def lower m
  [[ "$url" =~ ^https://github\.com/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/pull/([0-9]+)$ ]] \
    || unknown "the row names no github.com pull request URL"
  nwo="${BASH_REMATCH[1]}"; n="${BASH_REMATCH[2]}"
  [[ "$want" =~ ^[0-9a-f]{40}$ ]] || unknown "the row stores no reviewed head"
  [ "${NO_READ:-}" != 1 ] || unknown "an earlier gh read timed out"
  command -v timeout >/dev/null 2>&1 && t=timeout
  [ -n "$t" ] || { command -v gtimeout >/dev/null 2>&1 && t=gtimeout; }
  set -- gh api graphql -f query="$Q" -f owner="${nwo%%/*}" -f name="${nwo#*/}" -F n="$n" --jq "$JQ"
  if [ -n "$t" ]; then
    out="$("$t" "$BOUND_S" "$@" 2>/dev/null </dev/null)"
  else
    out="$(perl -e 'alarm shift; exec @ARGV or exit 127' "$BOUND_S" "$@" 2>/dev/null </dev/null)"
  fi
  rc=$?
  case "$rc" in 0) ;; 124|142) unknown "the gh read timed out after ${BOUND_S} s" 4 ;; *) unknown "the gh read failed (exit $rc)" ;; esac
  read -r live state sq mc rb base def lower _ <<<"$out"
  [[ "${live:-}" =~ ^[0-9a-f]{40}$ ]] || unknown "the gh read returned no head"
  case "${state:-}" in
    OPEN) ;;
    MERGED|CLOSED) echo "  > not open — the PR is $(tr '[:upper:]' '[:lower:]' <<<"$state"); no merge command"; exit 1 ;;
    *) unknown "the gh read returned no state" ;;
  esac
  [ "$live" = "$want" ] || {
    echo "  > head moved — reviewed ${want:0:7}, now ${live:0:7}; no merge command until a tick reviews it"; exit 1; }
  [ -n "${base:-}" ] && [ -n "${def:-}" ] && [[ "${lower:-}" =~ ^[0-9]+$ ]] || { echo "  > base unknown — the gh read returned no base or default branch; no merge command"; exit 2; }
  [ "$base" = "$def" ] || {
    [[ "$base" =~ ^[A-Za-z0-9._/-]+$ ]] || base="(unprintable)"
    [[ "$def" =~ ^[A-Za-z0-9._/-]+$ ]] || def="(unprintable)"
    if [ "$lower" -gt 0 ]; then echo "  > base not default — stack in progress: $base waits for its lower PR; no merge command"
    else echo "  > base not default — retarget to $def and rebase first (base is $base); no merge command"; fi
    exit 1; }
  m=""
  if [[ "${sq:-} ${mc:-} ${rb:-}" =~ ^(true|false)\ (true|false)\ (true|false)$ ]]; then
    if [ "$sq" = true ]; then m=squash; elif [ "$mc" = true ]; then m=merge; elif [ "$rb" = true ]; then m=rebase; fi
  fi
  [ -n "$m" ] || { echo "  > no merge method — the repository allows none of squash, merge, rebase; no merge command"; exit 2; }
  echo "\`gh pr merge $n --repo $nwo --$m --match-head-commit $live\`"
}

case "${1:-}" in
  --filter)
    [ $# -eq 1 ] || { sed -n '3,4p' "$0" >&2; exit 3; }
    NO_READ=0; sep=$'\037'
    while IFS= read -r l || [ -n "$l" ]; do
      case "$l" in
        "${sep}merge${sep}"*)
          l="${l#"${sep}merge${sep}"}"
          ( one "${l%%"$sep"*}" "${l#*"$sep"}" ); [ $? -ne 4 ] || NO_READ=1 ;;
        *) printf '%s\n' "$l" ;;
      esac
    done
    exit 0 ;;
  -*|'') sed -n '3,4p' "$0" >&2; exit 3 ;;
esac
[ $# -eq 2 ] || { sed -n '3,4p' "$0" >&2; exit 3; }
one "$1" "$2"
