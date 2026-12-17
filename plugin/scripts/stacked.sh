#!/usr/bin/env bash
# stacked.sh — the online half of opt-in stacked dispatch (`stacked: true`, SCHEMA.md → "Stacked dispatch").
#   record [--instance DIR]   step 4: rewrites $AB_TICK_COST/stackable, `stackable <dep> <head> <epoch>` per dependency
#     `dispatchable-ready.sh --wanted` names: one open PR, every slice opened, mergeable, `required-checks.sh
#     --checks-only` green, no login's latest review CHANGES_REQUESTED, newest okf-verdict (if any) `pass`.
#   confirm <dep> [--instance DIR]   step 3, before a stacked dispatch: 0 only when that judgement holds at its fact's head.
#   follow <pr> --repo O/R --task DOC [--dir CLONE] [--instance DIR]   step 4, an opted-in task whose PR's `## Description`
#     says `Stacked on [..](<url>)`: base moved => rebase-pr.sh --onto it past the last base seen; merged => --onto the
#     default past its head (retarget, new head), once; closed => `status: blocked`, branch and PR named, nothing deleted.
# Exit 0 answered · 1 holds or refused · 2 unknown · 3 usage · 4 rebase-pr.sh exit 3, an agent round. docs/pm-design.md#stacked-dispatch.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
. "$HERE/bundle-paths.sh" || exit 2

usage() { sed -n '3,9p' "$0" >&2; exit 3; }
mode="${1:-}"; [ $# -gt 0 ] && shift
inst="."; arg=""; repo=""; dir="$PWD"; task=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--repo|--dir|--task)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --instance) inst="$2" ;; --repo) repo="$2" ;; --dir) dir="$2" ;; --task) task="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$arg" ] || usage; arg="$1"; shift ;;
  esac
done
root="$(cd "$inst" 2>/dev/null && pwd -P)" && [ -f "$root/instance.config.json" ] || { echo "stacked: no bundle at $inst" >&2; exit 2; }
state="$root/$AB_TICK_COST"; facts="$state/stackable"; seen="$state/stacked-base"
mkdir -p "$state" && { [ -e "$state/.gitignore" ] || printf '*\n' > "$state/.gitignore"; } || exit 2

judge() { # <dep path> — sets J_HEAD and J_WHY (empty when stackable)
  local doc="$root$1" urls slices u m live=0 open="" nopen=0 num nwo mg v
  J_HEAD=""; J_WHY=""
  urls="$(bash "$HERE/fold-answers.sh" --list "$doc" pr 2>/dev/null | awk '{ print $1 }' | grep '/pull/[0-9]')"
  slices="$(bash "$HERE/fold-answers.sh" --list "$doc" pr_criteria 2>/dev/null | grep -c .)"
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    m="$(gh pr view "$u" --json state,headRefOid,mergeable --jq '[.state, .headRefOid, (.mergeable // "UNKNOWN")] | @tsv' 2>/dev/null)" \
      || { J_WHY="PR $u is unreadable"; return; }
    case "${m%%$'\t'*}" in OPEN) open="$u"$'\t'"$m"; nopen=$((nopen + 1)); live=$((live + 1)) ;; MERGED) live=$((live + 1)) ;; esac
  done <<<"$urls"
  [ "$slices" -le "$live" ] || { J_WHY="a pr_criteria slice has no PR yet"; return; }
  [ "$nopen" -eq 1 ] || { J_WHY="$nopen open PRs, not one"; return; }
  IFS=$'\t' read -r u _ J_HEAD mg <<<"$open"
  num="${u##*/pull/}"; num="${num%%[!0-9]*}"; nwo="$(printf '%s' "$u" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')"
  [ "$mg" = MERGEABLE ] || { J_WHY="PR $u is $mg"; return; }
  bash "$HERE/required-checks.sh" "$num" --repo "$nwo" --head "$J_HEAD" --checks-only >/dev/null 2>&1 \
    || { J_WHY="the required checks at $J_HEAD are not all green"; return; }
  v="$(gh api "repos/$nwo/pulls/$num/reviews" --paginate \
       --jq '.[] | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED") | "\(.user.login) \(.state)"' 2>/dev/null)" \
    || { J_WHY="the reviews of $u are unreadable"; return; }
  v="$(awk '{ s[$1] = $2 } END { for (l in s) if (s[l] == "CHANGES_REQUESTED") print l }' <<<"$v" | sort | head -n 1)"
  [ -z "$v" ] || { J_WHY="$v requests changes"; return; }
  v="$(gh api "repos/$nwo/issues/$num/comments" --paginate \
       --jq '.[] | .body // "" | select(contains("<!-- okf-verdict v1")) | ([capture("\nverdict:[ \t]*(?<v>[A-Za-z-]+)").v][0] // "unreadable")' 2>/dev/null)" \
    || { J_WHY="the comments of $u are unreadable"; return; }
  v="$(tail -n 1 <<<"$v")"
  [ -z "$v" ] || [ "$v" = pass ] || J_WHY="its newest QA verdict is $v"
}
put_facts() { printf '%s' "$1" > "$facts.$$" && mv -f "$facts.$$" "$facts" || { rm -f "$facts.$$"; exit 2; }; }

case "$mode" in
  record)
    [ -z "$arg" ] || usage
    wanted="$(bash "$HERE/dispatchable-ready.sh" --instance "$root" --wanted)" || exit 2
    out=""
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      judge "$dep"
      if [ -n "$J_WHY" ]; then echo "not stackable $dep: $J_WHY"; continue; fi
      out="${out}stackable $dep $J_HEAD $(date +%s)"$'\n'; echo "stackable $dep $J_HEAD"
    done <<<"$(printf '%s\n' "$wanted" | awk 'NF == 3 { print $3 }' | sort -u)"
    put_facts "$out"; exit 0 ;;
  confirm)
    [ -n "$arg" ] || usage
    fh="$(awk -v d="$arg" '$1 == "stackable" && $2 == d { h = $3 } END { print h }' "$facts" 2>/dev/null)"
    judge "$arg"
    [ -n "$J_WHY" ] || [ "$J_HEAD" = "$fh" ] || J_WHY="its head is $J_HEAD, the fact's ${fh:-absent}"
    [ -n "$J_WHY" ] || { echo "stackable $arg $J_HEAD"; exit 0; }
    put_facts "$(awk -v d="$arg" '!($1 == "stackable" && $2 == d)' "$facts" 2>/dev/null; :)"
    echo "not stackable $arg: $J_WHY"; exit 1 ;;
  follow) ;;
  *) usage ;;
esac

pr="$arg"
case "$pr" in ''|*[!0-9]*) usage ;; esac
case "$repo" in ?*/?*) ;; *) usage ;; esac
[ -f "$task" ] || usage
unknown() { echo "stacked: unknown ($1)"; exit 2; }
fmv() { awk -v k="$1" 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
  index($0, k ":") == 1 { v = $0; sub(/^[^:]*:[ \t]*/, "", v); sub(/[ \t]+#.*/, "", v); gsub(/["\047 \r]/, "", v); print v; exit }' "$2"; }
opt="$(fmv stacked "$task")"; [ -n "$opt" ] || opt="$(fmv stacked "$(dirname "$(dirname "$task")")/project.md")"
[ "$opt" = true ] || { echo "stacked: $task does not opt in"; exit 0; }

meta="$(gh pr view "$pr" --repo "$repo" --json state,baseRefName,headRefName,headRefOid,body,url 2>/dev/null)" || unknown "PR $pr is unreadable"
IFS=$'\t' read -r st base href head url <<<"$(jq -r '[.state, .baseRefName, .headRefName, .headRefOid, .url] | @tsv' <<<"$meta")"
[ "$st" = OPEN ] || { echo "stacked: PR $pr is $st, nothing to follow"; exit 0; }
bash "$HERE/owner-gate.sh" --instance "$root" --offline --write "$url" >/dev/null 2>&1 \
  || { echo "stacked: PR $pr is another owner's task (owner-gate.sh --write): hold"; exit 1; }
export CLAUDE_PROJECT_DIR="$root"
blink="$(jq -r '.body // ""' <<<"$meta" | awk '/^## / && n++ { exit } { print }' \
  | grep -oE 'Stacked on \[[^]]*\]\(https://[^)]*/pull/[0-9]+\)' | head -n 1 | sed -E 's/.*\((.*)\)$/\1/')"
[ -n "$blink" ] || { echo "stacked: PR $pr is not stacked"; exit 0; }
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
case "$(lc "$blink")" in "https://github.com/$(lc "$repo")/pull/"*) ;; *) unknown "the base $blink is not in $repo" ;; esac
bnum="${blink##*/pull/}"
bm="$(gh pr view "$bnum" --repo "$repo" --json state,headRefName,headRefOid --jq '[.state, .headRefName, .headRefOid] | @tsv' 2>/dev/null)" \
  || unknown "base PR $bnum is unreadable"
IFS=$'\t' read -r bstate bref boid <<<"$bm"
key="$repo#$pr"
last() { awk -v k="$key" -v w="$1" '$1 == k && $2 == w { o = $3 } END { print o }' "$seen" 2>/dev/null; }
note() { printf '%s %s %s\n' "$key" "$1" "$2" >> "$seen"; }
holds() { # <sha> — 0 when <sha> is in the PR's head
  local s; s="$(gh api "repos/$repo/compare/$1...$head" --jq .status 2>/dev/null)" || unknown "compare $1...$head is unreadable"
  case "$s" in ahead|identical) return 0 ;; diverged|behind) return 1 ;; *) unknown "compare $1...$head answered '$s'" ;; esac
}
rebase() { # <onto> [<upstream>]
  local o rc=0 sig n
  o="$(bash "$HERE/rebase-pr.sh" "$pr" --repo "$repo" --dir "$dir" --onto "$1" ${2:+--upstream "$2"} 2>&1)" || rc=$?
  case "$rc" in
    0) ;;
    3) echo "stacked: PR $pr conflicts with $1 — an agent round: ${o##*rebase-pr: }"; exit 4 ;;
    *) echo "stacked: rebase of PR $pr onto $1 refused (rebase-pr.sh exit $rc) — ${o##*rebase-pr: }"; exit 1 ;;
  esac
  printf '%s\n' "$o"
  case "$o" in *"pushed as"*) ;; *) return 0 ;; esac
  n="$(gh api "repos/$repo/pulls/$pr/reviews" --paginate --jq '.[] | select(.user.type == "User") | .id' 2>/dev/null | grep -c .)"
  [ "${n:-0}" -gt 0 ] || return 0
  sig="$(bash "$HERE/role-signature.sh" project-manager --instance "$root" 2>/dev/null)" || sig=""
  gh pr comment "$pr" --repo "$repo" --body "Rebased onto \`$1\` and force-pushed with a lease from \`$head\`: the base moved.${sig:+$'\n'$sig}" >/dev/null 2>&1 \
    || echo "stacked: the rebase comment on PR $pr failed to post"
}

case "$bstate" in
  OPEN)
    [ "$base" = "$bref" ] || { echo "stacked: PR $pr is based on $base, not $bref: hold for the owner"; exit 1; }
    if holds "$boid"; then note base "$boid"; echo "stacked: PR $pr is current on $bref"; exit 0; fi
    rebase "$bref" "$(last base)"; note base "$boid"; echo "stacked: PR $pr follows $bref at $boid" ;;
  MERGED)
    [ "$(last replayed)" != "$boid" ] || { echo "stacked: base $blink merged; PR $pr already replayed"; exit 0; }
    def="$(gh api "repos/$repo" --jq .default_branch 2>/dev/null)" && [ -n "$def" ] || unknown "the default branch is unreadable"
    rebase "$def" "$boid"; note replayed "$boid"; echo "stacked: base $blink merged; PR $pr is on $def" ;;
  CLOSED)
    [ "$base" = "$bref" ] || { echo "stacked: PR $pr is no longer on $bref, nothing to follow"; exit 0; }
    why="stacked base $blink closed unmerged at $boid; branch $href and $url kept"
    if [ "$(fmv status "$task")" != blocked ]; then
      awk -v w="$why" 'NR == 1 && $0 == "---" { fm = 1; print; next }
        fm && $0 == "---" { if (!lb) print "last_blocker: \"" w "\""; fm = 0 }
        fm && !s && /^status:/ { print "status: blocked"; s = 1; next }
        fm && /^last_blocker:/ { print "last_blocker: \"" w "\""; lb = 1; next } { print }' "$task" > "$task.$$" \
        && printf '* %s stacked: %s — the owner unblocks it to ready; the resume runs rebase-pr.sh --onto <new base> --upstream %s\n' \
             "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$why" "$boid" >> "$task.$$" \
        && mv -f "$task.$$" "$task" || { rm -f "$task.$$"; echo "stacked: could not write $task"; exit 1; }
    fi
    echo "stacked: $why; $task blocked for the owner" ;;
  *) unknown "base PR $bnum is '$bstate'" ;;
esac
exit 0
