#!/usr/bin/env bash
# stacked.sh — the online half of opt-in stacked dispatch (`stacked: true`, SCHEMA.md → "Stacked dispatch").
#   record [--instance DIR]   step 4: rewrites $AB_TICK_COST/stackable, `stackable <dep> <head> <epoch>` per dependency
#     `dispatchable-ready.sh --wanted` names with one open PR, every slice opened, mergeable, `required-checks.sh
#     --checks-only` green, no login's latest review CHANGES_REQUESTED, newest okf-verdict (if any) `pass`; else `checked`.
#   confirm <dep> [--cut BRANCH --dir CLONE] [--instance DIR]   step 3: 0 only when that holds at its fact's head; --cut
#     fetches the dependency's branch and cuts BRANCH at that head (kept if it exists), recorded as the first base.
#   follow <pr> --repo O/R --task DOC [--dir CLONE] [--instance DIR]   step 4, an opted-in task whose PR's `## Description`
#     says `Stacked on [..](<url>)`: base moved or rewritten => rebase-pr.sh --onto it past the last base seen; merged =>
#     --onto the default past its head, once; closed => `status: blocked`, branch and PR named under `# Notes`.
# Exit 0 answered · 1 holds or refused · 2 unknown · 3 usage · 4 rebase-pr.sh exit 3, an agent round. docs/pm-design.md#stacked-dispatch.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
. "$HERE/bundle-paths.sh" || exit 2

usage() { sed -n '3,10p' "$0" >&2; exit 3; }
mode="${1:-}"; [ $# -gt 0 ] && shift
inst="."; arg=""; repo=""; dir="$PWD"; task=""; cut=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--repo|--dir|--task|--cut)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --instance) inst="$2" ;; --repo) repo="$2" ;; --dir) dir="$2" ;; --task) task="$2" ;; --cut) cut="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$arg" ] || usage; arg="$1"; shift ;;
  esac
done
root="$(cd "$inst" 2>/dev/null && pwd -P)" && [ -f "$root/instance.config.json" ] || { echo "stacked: no bundle at $inst" >&2; exit 2; }
state="$root/$AB_TICK_COST"; facts="$state/stackable"; seen="$state/stacked-base"
mkdir -p "$state" && { [ -e "$state/.gitignore" ] || printf '*\n' > "$state/.gitignore"; } || exit 2

judge() { # <dep path> — sets J_HEAD, J_REF, J_NWO and J_WHY (empty when stackable)
  local doc="$root$1" urls slices u m live=0 open="" nopen=0 num mg v nwo
  J_HEAD=""; J_REF=""; J_NWO=""; J_WHY=""
  urls="$(bash "$HERE/fold-answers.sh" --list "$doc" pr 2>/dev/null | awk '{ print $1 }' | grep '/pull/[0-9]')"
  slices="$(bash "$HERE/fold-answers.sh" --list "$doc" pr_criteria 2>/dev/null | grep -c .)"
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    m="$(gh pr view "$u" --json state,headRefOid,mergeable,headRefName --jq '[.state, .headRefOid, (.mergeable // "UNKNOWN"), .headRefName] | @tsv' 2>/dev/null)" \
      || { J_WHY="PR $u is unreadable"; return; }
    case "${m%%$'\t'*}" in OPEN) open="$u"$'\t'"$m"; nopen=$((nopen + 1)); live=$((live + 1)) ;; MERGED) live=$((live + 1)) ;; esac
  done <<<"$urls"
  [ "$slices" -le "$live" ] || { J_WHY="a pr_criteria slice has no PR yet"; return; }
  [ "$nopen" -eq 1 ] || { J_WHY="$nopen open PRs, not one"; return; }
  IFS=$'\t' read -r u _ J_HEAD mg J_REF <<<"$open"
  num="${u##*/pull/}"; num="${num%%[!0-9]*}"; nwo="$(printf '%s' "$u" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')"; J_NWO="$nwo"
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
put_facts() { printf '%s\n' "$1" | grep . > "$facts.$$"; [ -f "$facts.$$" ] && mv -f "$facts.$$" "$facts" || { rm -f "$facts.$$"; exit 2; }; }

case "$mode" in
  record)
    [ -z "$arg" ] || usage
    wanted="$(bash "$HERE/dispatchable-ready.sh" --instance "$root" --wanted)" || exit 2
    out=""
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      judge "$dep"
      if [ -n "$J_WHY" ]; then out="${out}checked $dep $(date +%s)"$'\n'; echo "not stackable $dep: $J_WHY"; continue; fi
      out="${out}stackable $dep $J_HEAD $(date +%s)"$'\n'; echo "stackable $dep $J_HEAD"
    done <<<"$(printf '%s\n' "$wanted" | awk 'NF == 3 { print $3 }' | sort -u)"
    put_facts "$out"; exit 0 ;;
  confirm)
    [ -n "$arg" ] || usage
    fh="$(awk -v d="$arg" '$1 == "stackable" && $2 == d { h = $3 } END { print h }' "$facts" 2>/dev/null)"
    judge "$arg"
    [ -n "$J_WHY" ] || [ "$J_HEAD" = "$fh" ] || J_WHY="its head is $J_HEAD, the fact's ${fh:-absent}"
    if [ -z "$J_WHY" ] && [ -n "$cut" ] && ! git -C "$dir" rev-parse -q --verify "refs/heads/$cut" >/dev/null; then
      git -C "$dir" fetch -q origin "+refs/heads/$J_REF:refs/remotes/origin/$J_REF" >/dev/null 2>&1 \
        || { echo "stacked: fetching $J_REF into $dir failed — cannot answer"; exit 2; }
      [ "$(git -C "$dir" rev-parse -q --verify "refs/remotes/origin/$J_REF")" = "$J_HEAD" ] || J_WHY="origin/$J_REF is not at $J_HEAD"
      [ -n "$J_WHY" ] || git -C "$dir" branch "$cut" "$J_HEAD" >/dev/null 2>&1 || { echo "stacked: cannot cut $cut at $J_HEAD"; exit 1; }
      [ -n "$J_WHY" ] || printf '%s base %s\n' "$(printf '%s' "$J_NWO" | tr '[:upper:]' '[:lower:]'):$cut" "$J_HEAD" >> "$seen"
    fi
    [ -n "$J_WHY" ] || { echo "stackable $arg $J_HEAD${cut:+; $cut cut there}"; exit 0; }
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
bm="$(gh pr view "$bnum" --repo "$repo" --json state,headRefName,headRefOid,mergeCommit \
      --jq '[.state, .headRefName, .headRefOid, (.mergeCommit.oid // "-")] | @tsv' 2>/dev/null)" || unknown "base PR $bnum is unreadable"
IFS=$'\t' read -r bstate bref boid moid <<<"$bm"
key="$(lc "$repo"):$href"
last() { awk -v k="$key" -v w="$1" '$1 == k && $2 == w { o = $3 } END { print o }' "$seen" 2>/dev/null; }
note() { printf '%s %s %s\n' "$key" "$1" "$2" >> "$seen"; }
within() { # <sha> <ref> — 0 when <sha> is in <ref>
  local s; s="$(gh api "repos/$repo/compare/$1...$2" --jq .status 2>/dev/null)" || unknown "compare $1...$2 is unreadable"
  case "$s" in ahead|identical) return 0 ;; diverged|behind) return 1 ;; *) unknown "compare $1...$2 answered '$s'" ;; esac
}
rebase() { # <onto> <state> <sha> [<upstream>] — notes <state> <sha> once the rebase is done; a conflict notes nothing
  local o rc=0 sig n
  o="$(bash "$HERE/rebase-pr.sh" "$pr" --repo "$repo" --dir "$dir" --onto "$1" ${4:+--upstream "$4"} 2>&1)" || rc=$?
  case "$rc" in
    0) note "$2" "$3" ;;
    3) echo "stacked: PR $pr conflicts with $1 — an agent round runs rebase-pr.sh $pr --onto $1${4:+ --upstream $4}: ${o##*rebase-pr: }"; exit 4 ;;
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
    lb="$(last base)"; up=""; [ -n "$lb" ] && [ "$lb" != "$boid" ] && within "$lb" "$head" && up="$lb"
    if within "$boid" "$head" && { [ -z "$up" ] || within "$lb" "$boid"; }; then
      note base "$boid"; echo "stacked: PR $pr is current on $bref"; exit 0
    fi
    rebase "$bref" base "$boid" "$up"; echo "stacked: PR $pr follows $bref at $boid" ;;
  MERGED)
    [ "$moid" != - ] || unknown "base PR $bnum names no merge commit"
    if [ "$(last replayed)" = "$boid" ] || within "$moid" "$head"; then
      note replayed "$boid"; echo "stacked: base $blink merged; PR $pr already replayed"; exit 0
    fi
    lb="$(last base)"; up="$boid"
    within "$boid" "$head" || { [ -n "$lb" ] && within "$lb" "$head" && up="$lb"; }
    def="$(gh api "repos/$repo" --jq .default_branch 2>/dev/null)" && [ -n "$def" ] || unknown "the default branch is unreadable"
    rebase "$def" replayed "$boid" "$up"; echo "stacked: base $blink merged; PR $pr is on $def" ;;
  CLOSED)
    [ "$base" = "$bref" ] || { echo "stacked: PR $pr is no longer on $bref, nothing to follow"; exit 0; }
    why="stacked base $blink closed unmerged at $boid; branch $href and $url kept"
    if [ "$(fmv status "$task")" != blocked ]; then
      nl="$(printf '* %s stacked: %s — the owner unblocks it to ready; the resume runs rebase-pr.sh --onto <new base> --upstream %s' \
             "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$why" "$boid")"
      awk -v w="$why" -v nl="$nl" '{ l[NR] = $0 } END {
          for (i = 1; i <= NR; i++) if (l[i] ~ /^# Notes[ \t]*$/) at = i
          if (at) { e = NR + 1; for (i = at + 1; i <= NR; i++) if (l[i] ~ /^# /) { e = i; break }
                    while (e - 1 > at && l[e - 1] ~ /^[ \t]*$/) e-- }
          for (i = 1; i <= NR; i++) {
            if (i == 1 && l[i] == "---") { fm = 1; print l[i]; continue }
            if (fm && l[i] == "---") { if (!lb) print "last_blocker: \"" w "\""; fm = 0 }
            else if (fm && !s && l[i] ~ /^status:/) { print "status: blocked"; s = 1; continue }
            else if (fm && l[i] ~ /^last_blocker:/) { print "last_blocker: \"" w "\""; lb = 1; continue }
            if (at && i == e) print nl
            print l[i]
          }
          if (at && e == NR + 1) print nl
          if (!at) { print ""; print "# Notes"; print ""; print nl } }' "$task" > "$task.$$" \
        && mv -f "$task.$$" "$task" || { rm -f "$task.$$"; echo "stacked: could not write $task"; exit 1; }
    fi
    echo "stacked: $why; $task blocked for the owner" ;;
  *) unknown "base PR $bnum is '$bstate'" ;;
esac
exit 0
