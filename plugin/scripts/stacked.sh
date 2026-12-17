#!/usr/bin/env bash
# stacked.sh — the online half of opt-in stacked dispatch (`stacked: true`, SCHEMA.md). Step 4 runs both.
#   stacked.sh record [--instance DIR]   rewrites <bundle>/$AB_TICK_COST/stackable: `stackable <dep> <head> <epoch>`
#     per dependency `dispatchable-ready.sh --wanted` names with one open PR, no unopened slice, not
#     conflicting, `required-checks.sh --checks-only` green, newest APPROVED/CHANGES_REQUESTED not the latter.
#   stacked.sh follow <pr> --repo O/R [--dir CLONE] [--task DOC] [--instance DIR]   a PR whose `## Description`
#     says `Stacked on [..](<pr url>)`: base open and moved => rebase-pr.sh --onto it, a comment when a person
#     reviewed; merged => rebase-pr.sh --onto the default past its head (retargets, CI runs at a new head);
#     closed unmerged => the task back to `status: ready`, branch and PR named, nothing deleted. owner-gate.sh --write first.
# Exit 0 answered · 1 a step failed or holds (stdout says) · 2 unknown · 3 usage. Reasoning: docs/pm-design.md#stacked-dispatch.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
. "$HERE/bundle-paths.sh" || exit 2

usage() { sed -n '3,9p' "$0" >&2; exit 3; }
mode="${1:-}"; [ $# -gt 0 ] && shift
inst="."; pr=""; repo=""; dir="$PWD"; task=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--repo|--dir|--task)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --instance) inst="$2" ;; --repo) repo="$2" ;; --dir) dir="$2" ;; --task) task="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ "$mode" = follow ] && [ -z "$pr" ] || usage; pr="$1"; shift ;;
  esac
done

if [ "$mode" = record ]; then
  root="$(cd "$inst" 2>/dev/null && pwd -P)" || exit 2
  wanted="$(bash "$HERE/dispatchable-ready.sh" --instance "$root" --wanted)" || exit 2
  out="$root/$AB_TICK_COST/stackable"
  mkdir -p "${out%/*}" && { [ -e "${out%/*}/.gitignore" ] || printf '*\n' > "${out%/*}/.gitignore"; } || exit 2
  facts=""
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    doc="$root$dep"; why=""; head=""
    urls="$(bash "$HERE/fold-answers.sh" --list "$doc" pr 2>/dev/null | awk '{ print $1 }' | grep '/pull/[0-9]')"
    slices="$(bash "$HERE/fold-answers.sh" --list "$doc" pr_criteria 2>/dev/null | grep -c .)"
    open=""; nopen=0
    while IFS= read -r u; do
      [ -n "$u" ] || continue
      m="$(gh pr view "$u" --json state,headRefOid,mergeable --jq '[.state, .headRefOid, (.mergeable // "UNKNOWN")] | @tsv' 2>/dev/null)" \
        || { why="PR $u is unreadable"; break; }
      [ "${m%%$'\t'*}" = OPEN ] && { open="$u"$'\t'"$m"; nopen=$((nopen + 1)); }
    done <<<"$urls"
    if [ -z "$why" ]; then
      if [ "$slices" -gt "$(grep -c . <<<"$urls")" ]; then why="a pr_criteria slice has no PR yet"
      elif [ "$nopen" -ne 1 ]; then why="$nopen open PRs, not one"
      else
        IFS=$'\t' read -r u _ head mg <<<"$open"
        num="${u##*/pull/}"; num="${num%%[!0-9]*}"; nwo="$(printf '%s' "$u" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')"
        if [ "$mg" != MERGEABLE ]; then why="PR $u is $mg"
        elif ! bash "$HERE/required-checks.sh" "$num" --repo "$nwo" --head "$head" --checks-only >/dev/null 2>&1; then
          why="the required checks at $head are not all green"
        else
          v="$(gh api "repos/$nwo/pulls/$num/reviews" --paginate --jq '.[] | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED") | .state' 2>/dev/null)" \
            || why="the reviews of $u are unreadable"
          [ -n "$why" ] || [ "$(tail -n 1 <<<"$v")" != CHANGES_REQUESTED ] || why="its newest review requests changes"
        fi
      fi
    fi
    if [ -n "$why" ]; then echo "not stackable $dep: $why"; continue; fi
    facts="${facts}stackable $dep $head $(date +%s)"$'\n'
    echo "stackable $dep $head"
  done <<<"$(printf '%s\n' "$wanted" | awk 'NF == 3 { print $3 }' | sort -u)"
  printf '%s' "$facts" > "$out.$$" && mv -f "$out.$$" "$out" || { rm -f "$out.$$"; exit 2; }
  exit 0
fi

[ "$mode" = follow ] || usage
case "$pr" in ''|*[!0-9]*) usage ;; esac
case "$repo" in ?*/?*) ;; *) usage ;; esac
unknown() { echo "stacked: unknown ($1)"; exit 2; }

meta="$(gh pr view "$pr" --repo "$repo" --json state,baseRefName,headRefName,headRefOid,body,url 2>/dev/null)" || unknown "PR $pr is unreadable"
IFS=$'\t' read -r state base href head url <<<"$(jq -r '[.state, .baseRefName, .headRefName, .headRefOid, .url] | @tsv' <<<"$meta")"
[ "$state" = OPEN ] || { echo "stacked: PR $pr is $state, nothing to follow"; exit 0; }
root="$(cd "$inst" 2>/dev/null && pwd -P)" && [ -f "$root/instance.config.json" ] || unknown "no bundle at $inst"
bash "$HERE/owner-gate.sh" --instance "$root" --offline --write "$url" >/dev/null 2>&1 \
  || { echo "stacked: PR $pr is another owner's task (owner-gate.sh --write): hold"; exit 1; }
export CLAUDE_PROJECT_DIR="$root"
blink="$(jq -r '.body // ""' <<<"$meta" | awk '/^## / && n++ { exit } { print }' \
  | grep -oE 'Stacked on \[[^]]*\]\(https://[^)]*/pull/[0-9]+\)' | head -n 1 | sed -E 's/.*\((.*)\)$/\1/')"
[ -n "$blink" ] || { echo "stacked: PR $pr is not stacked"; exit 0; }
bnum="${blink##*/pull/}"
bm="$(gh pr view "$bnum" --repo "$repo" --json state,headRefName,headRefOid --jq '[.state, .headRefName, .headRefOid] | @tsv' 2>/dev/null)" \
  || unknown "base PR $bnum is unreadable"
IFS=$'\t' read -r bstate bref boid <<<"$bm"
holds() { # <sha> — 0 when <sha> is in the PR's head
  local s; s="$(gh api "repos/$repo/compare/$1...$head" --jq .status 2>/dev/null)" || unknown "compare $1...$head is unreadable"
  case "$s" in ahead|identical) return 0 ;; diverged|behind) return 1 ;; *) unknown "compare $1...$head answered '$s'" ;; esac
}
reviewed() {
  [ "$(gh api "repos/$repo/pulls/$pr/reviews" --paginate --jq '.[] | select(.user.type == "User") | .id' 2>/dev/null | grep -c .)" -gt 0 ]
}
rebase() { # <onto> [<upstream>]
  local o; o="$(bash "$HERE/rebase-pr.sh" "$pr" --repo "$repo" --dir "$dir" --onto "$1" ${2:+--upstream "$2"} 2>&1)" \
    || { echo "stacked: rebase of PR $pr onto $1 refused — ${o##*rebase-pr: }"; exit 1; }
  printf '%s\n' "$o"
  case "$o" in *"rebased onto"*) ;; *) return 0 ;; esac
  reviewed || return 0
  sig="$(bash "$HERE/role-signature.sh" project-manager --instance "$inst" 2>/dev/null)" || sig=""
  gh pr comment "$pr" --repo "$repo" --body "Rebased onto \`$1\` and force-pushed with a lease from \`$head\`: the base moved.${sig:+$'\n'$sig}" >/dev/null 2>&1 \
    || echo "stacked: the rebase comment on PR $pr failed to post"
}

case "$bstate" in
  OPEN)
    [ "$base" = "$bref" ] || { echo "stacked: PR $pr is based on $base, not $bref: hold for the owner"; exit 1; }
    holds "$boid" && { echo "stacked: PR $pr is current on $bref"; exit 0; }
    rebase "$bref"; echo "stacked: PR $pr follows $bref at $boid" ;;
  MERGED)
    def="$(gh api "repos/$repo" --jq .default_branch 2>/dev/null)" && [ -n "$def" ] || unknown "the default branch is unreadable"
    if holds "$boid"; then rebase "$def" "$boid"
    elif [ "$base" != "$def" ]; then rebase "$def"
    fi
    echo "stacked: base $blink merged; PR $pr is on $def" ;;
  CLOSED)
    if [ -n "$task" ]; then
      awk 'NR == 1 && $0 == "---" { fm = 1; print; next } fm && $0 == "---" { fm = 0 }
           fm && !done && /^status:/ { print "status: ready"; done = 1; next } { print }' "$task" > "$task.$$" \
        && mv -f "$task.$$" "$task" || { rm -f "$task.$$"; echo "stacked: could not write $task"; exit 1; }
    fi
    echo "stacked: base $blink closed unmerged; ${task:-the task} back to ready, branch $href and $url kept" ;;
  *) unknown "base PR $bnum is '$bstate'" ;;
esac
exit 0
