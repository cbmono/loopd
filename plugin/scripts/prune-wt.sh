#!/usr/bin/env bash
#
# prune-wt.sh — behind /loopd:prune-wt, remove what prune-worktrees.sh reports REMOVABLE, or KEEP (unmerged) or
# (pr open) while gh lists no PR for its branch. Without --yes a preview that touches nothing.
#   prune-wt.sh [--yes]                    the bundle in the cwd
#   prune-wt.sh --all-bundles [--yes]      each bundle at $HOME/workspace/*/<AB_BUNDLE_PREFIXES>*, and the cwd's
#   prune-wt.sh --bundle <dir>... [--yes]  those bundles; each runs alone in its own directory, against its own tasks
# Each path is re-checked with reclaim-worktree.sh's guards, the bundle's in-flight task records, live processes and
# running containers; never forced. Then prune-scratch.sh. A bundle whose roots nest in another discovered bundle's
# is named, and refused under --yes; a discovered bundle with an unreadable reposRoot refuses every bundle. Exit: 0
# done · 1 refused (tick lock, overlap) or something failed or could not be read; several bundles: any not 0 · 2
# cannot answer; several bundles: bad usage only. Reasoning: docs/conventions.md invariant 7.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
PRUNER="${PRUNE_WT_PRUNER:-$HERE/prune-worktrees.sh}"
SELF="$(basename "$0")"

fatal()  { printf 'error: %s\n' "$*" >&2; exit 2; }
canon() { [ -n "$1" ] && ( cd "$1" 2>/dev/null && pwd -P ); }

USAGE="usage: $SELF [--all-bundles | --bundle <dir>...] [--yes]"
YES=0; MODE=one; TARGETS=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes) YES=1 ;;
    --all-bundles) [ "$MODE" != some ] || fatal "$USAGE"; MODE=all ;;
    --bundle) [ "$MODE" != all ] && [ "$#" -ge 2 ] && [ -n "$2" ] || fatal "$USAGE"
              MODE=some; TARGETS="$TARGETS$(canon "$2" || printf '%s' "$2")"$'\n'; shift ;;
    -h|--help) sed -n '2,/^set -uo/p' "$0" | sed 's/^# \{0,1\}//; $d'; exit 0 ;;
    *) fatal "$USAGE" ;;
  esac
  shift
done

discover() {
  local p f
  for p in $AB_BUNDLE_PREFIXES; do
    for f in "$HOME"/workspace/*/"$p"*/instance.config.json; do
      [ -f "$f" ] && canon "${f%/*}"
    done
  done | awk '!seen[$0]++'
}

if [ "$MODE" != one ]; then
  if [ "$MODE" = all ]; then
    TARGETS="$(discover)"
    ! ab_is_bundle "." || TARGETS="$TARGETS"$'\n'"$(pwd -P)"
  fi
  TARGETS="$(printf '%s' "$TARGETS" | awk 'NF && !seen[$0]++')"
  [ -n "$TARGETS" ] || { printf 'prune-wt: no bundle at %s/workspace/*/{%s}*.\n' "$HOME" "${AB_BUNDLE_PREFIXES// /,}"; exit 0; }
  n=0; bad=0; FLAG=""; [ "$YES" -eq 0 ] || FLAG=--yes
  while IFS= read -r b; do
    n=$((n + 1)); printf '== bundle: %s ==\n' "$b"
    ( cd "$b" 2>/dev/null || fatal "cannot enter $b"
      PRUNE_WT_PEERS="$TARGETS" bash "$HERE/$SELF" $FLAG </dev/null 2>&1 ) || bad=$((bad + 1))
    printf '\n'
  done <<<"$TARGETS"
  printf 'prune-wt: %d bundles, %d refused or failed.\n' "$n" "$bad"
  [ "$bad" -eq 0 ] || exit 1
  exit 0
fi

ab_is_bundle "." || fatal "run from a control-panel bundle root (no instance.config.json here)."
ROOT="$(pwd -P)"

. "$HERE/lib/prune-lock.sh" || exit 2
refuse_if_locked

report="$(bash "$PRUNER" 2>&1)" || fatal "prune-worktrees.sh failed:
$report"
[ "$YES" -eq 1 ] || printf '%s\n---\n' "$report"

json_string() { [ -f "$1" ] && sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1" | head -n1; }
config_path() {
  local v
  v="$(json_string instance.config.local.json "$1")"
  [ -n "$v" ] || v="$(json_string instance.config.json "$1")"
  printf '%s' "${v/#\~/$HOME}"
}

REPOS_ROOT="$(canon "$(config_path reposRoot)")"
[ -n "$REPOS_ROOT" ] || fatal "reposRoot not found — check instance.config(.local).json."
ROOTS="$(canon "$(config_path worktreeRoot)")
$(canon "$REPOS_ROOT/_wt")"

bundle_roots() { # <bundle> — its canonical reposRoot, worktreeRoot and <reposRoot>/_wt; 1 when reposRoot cannot be read
  ( cd "$1" 2>/dev/null || exit 1
    r="$(canon "$(config_path reposRoot)")"; [ -n "$r" ] || exit 1
    printf '%s\n' "$r"; canon "$(config_path worktreeRoot)"; canon "$r/_wt"; exit 0 )
}
nested() { case "$1/" in "${2%/}"/*) return 0 ;; esac; case "$2/" in "${1%/}"/*) return 0 ;; esac; return 1; }
OVERLAP=""
while IFS= read -r peer; do
  [ -n "$peer" ] && [ "$peer" != "$ROOT" ] || continue
  theirs="$(bundle_roots "$peer")" || {
    OVERLAP="$OVERLAP$peer's reposRoot cannot be read, so an overlap with $ROOT cannot be ruled out"$'\n'; continue; }
  hit=""
  while IFS= read -r m; do
    while IFS= read -r t; do
      [ -n "$m" ] && [ -n "$t" ] && [ -z "$hit" ] && nested "$m" "$t" && hit="$m and $t"
    done <<<"$theirs"
  done <<<"$REPOS_ROOT
$ROOTS"
  [ -z "$hit" ] || OVERLAP="$OVERLAP$ROOT and $peer overlap ($hit), so neither one's guards can see the other's tasks"$'\n'
done <<EOF
$({ discover; printf '%s\n' "${PRUNE_WT_PEERS:-}"; } | awk 'NF && !seen[$0]++')
EOF
if [ -n "$OVERLAP" ] && [ "$YES" -eq 1 ]; then
  printf '%s' "$OVERLAP" | sed 's/^/refuse: /; s/$/. Nothing was removed here./' >&2; exit 1
fi
[ -z "$OVERLAP" ] || printf '%s' "$OVERLAP" | sed 's/^/overlap: /; s/$/; --yes removes nothing here./'

paths_of() { printf '%s\n' "$report" | sed -n "s/^$1  *\(\/.*\)  \[.*\$/\1/p"; }
CANDIDATES="$(paths_of REMOVABLE | sed 's/^/0 /')
$(paths_of 'KEEP (unmerged)' | sed 's/^/1 /')
$(paths_of 'KEEP (pr open)' | sed 's/^/1 /')"
REPORTED_LIVE="$(paths_of 'LIVE PROCESS')"

# Must stay identical to reclaim-worktree.sh G12's list; tests/prune-wt.test.sh compares them.
IGNORE_OK=" node_modules .pnpm-store .pnpm-store-task .bun-cache .venv venv __pycache__ \
.pytest_cache .mypy_cache .ruff_cache .next .nuxt .turbo .cache .gradle tmp temp .DS_Store \
dist build .build out coverage "

# One `ls-files` entry is a known cache: an allowlisted name at any depth below plain,
# visible directory names, and never with a `.env*` component anywhere. Reasoning: G12 in
# reclaim-worktree.sh, whose copy this must stay identical to (tests/prune-wt.test.sh).
ignored_entry_ok() { # <entry>
  local p=${1%/} c
  case "/$p" in */.env*) return 1 ;; esac
  case "$p/" in .husky/_/*) return 0 ;; esac
  while :; do
    c=${p%%/*}
    case "$IGNORE_OK" in *" $c "*) [ -n "$c" ] && return 0 ;; esac
    case "$c" in ""|.*|*[!A-Za-z0-9._@+-]*) return 1 ;; esac
    [ "$c" != "$p" ] || return 1
    p=${p#*/}
  done
}

UNCOMMENT_AWK="$(cat "$HERE/lib/yaml-uncomment.awk")" || exit 2
in_flight_records() { # one "<task>\037<status>\037<worktree>\037<branch>" per task not done or cancelled; 1 if any cannot be read
  local d
  [ -e projects ] || [ -L projects ] || return 0
  [ -d projects ] && [ -r projects ] && [ -x projects ] || return 1
  for d in projects/*; do
    if [ -d "$d" ]; then
      [ -r "$d" ] && [ -x "$d" ] || return 1
      [ ! -e "$d/tasks" ] && [ ! -L "$d/tasks" ] || { [ -d "$d/tasks" ] && [ -r "$d/tasks" ] && [ -x "$d/tasks" ]; } || return 1
    elif [ -L "$d" ] && [ ! -e "$d" ]; then return 1
    fi
  done
  set -- projects/*/tasks/*.md
  [ -e "$1" ] || [ -L "$1" ] || return 0
  for d in "$@"; do [ -r "$d" ] && [ -s "$d" ] || return 1; done
  awk "$UNCOMMENT_AWK"'
    FNR == 1 { bad = bad || fm; fm = ($0 == "---" || $0 == "---\r"); bad = bad || !fm; s = w = b = ""; split("", seen); next }
    !fm { next }
    { sub(/\r$/, "") }
    $0 == "---" { fm = 0; if (s != "done" && s != "cancelled") print FILENAME "\037" s "\037" w "\037" b; next }
    /^(status|worktree|branch):/ {
      k = $0; sub(/:.*/, "", k); v = $0; sub(/^[a-z]+:/, "", v); v = uncomment(v)
      sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
      if (seen[k]++) next
      if (k == "status") s = v; else if (k == "worktree") w = v; else b = v
    }
    END { exit (bad || fm) }' "$@"
}

live_processes_in() { # <worktree> — one line per live process whose cwd, executable, mapped file or argv is inside it; 1 if ps fails
  local wt=$1 pid cmd line ps_all
  if command -v lsof >/dev/null 2>&1; then
    pid=""
    while IFS= read -r line; do
      case "$line" in
        p*) pid=${line#p} ;;
        n"$wt"|n"$wt"/*) [ "$pid" = "$$" ] || printf '%s\n' "$pid" ;;
      esac
    done <<EOF
$(lsof -a -d cwd,txt,mem -n -P -Fpn 2>/dev/null)
EOF
  fi
  ps_all="$(ps -axo pid=,command= 2>/dev/null)" || return 1
  while read -r pid cmd; do
    [ -n "$pid" ] && [ "$pid" != "$$" ] || continue
    case "$cmd" in *"$wt"*) printf '%s\n' "$pid" ;; esac
  done <<EOF
$ps_all
EOF
}

# Sets REPO and BRANCH, or WHY and returns 1. Every refusal leaves the path alone.
check() { # <worktree>
  local wt=$1 r inside=1 common line cur found=1 is_main=1 seen=0 locked=0 prunable=0 detached=0 st
  REPO=""; BRANCH=""; WHY=""; UNSURE=0; MERGED_URL=""
  case "$wt" in *..*) WHY="the path contains '..'"; return 1 ;; esac
  [ -d "$wt" ] || { WHY="it is already gone"; return 1; }
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    case "$wt/" in "$r"/*/) inside=0 ;; esac
  done <<EOF
$ROOTS
EOF
  [ "$inside" -eq 0 ] || { WHY="it is not inside worktreeRoot or <reposRoot>/_wt"; return 1; }
  case $'\n'"$REPORTED_LIVE"$'\n' in *$'\n'"$wt"$'\n'*)
    WHY="the report shows a live process in it"; return 1 ;; esac
  common="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
    || { WHY="git cannot read it"; return 1; }
  REPO="$(canon "$(dirname "$common")")"
  [ "$(dirname "$REPO")" = "$REPOS_ROOT" ] || { WHY="its repo $REPO is not under reposRoot"; return 1; }
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) cur="${line#worktree }"; seen=$((seen + 1))
                    if [ "$cur" = "$wt" ]; then found=0; [ "$seen" -gt 1 ] && is_main=0; fi ;;
      "branch "*)   [ "$cur" = "$wt" ] && { BRANCH="${line#branch }"; BRANCH="${BRANCH#refs/heads/}"; } ;;
      detached)              [ "$cur" = "$wt" ] && detached=1 ;;
      locked|"locked "*)     [ "$cur" = "$wt" ] && locked=1 ;;
      prunable|"prunable "*) [ "$cur" = "$wt" ] && prunable=1 ;;
    esac
  done <<EOF
$(git -C "$REPO" worktree list --porcelain 2>/dev/null)
EOF
  [ "$found" -eq 0 ] && [ "$is_main" -eq 0 ] || { WHY="it is not a linked worktree of $REPO"; return 1; }
  [ "$locked" -eq 0 ]   || { WHY="it is locked"; return 1; }
  [ "$prunable" -eq 0 ] || { WHY="git calls it prunable"; return 1; }
  [ "$detached" -eq 0 ] && [ -n "$BRANCH" ] || { WHY="it is at a detached HEAD"; return 1; }
  local recs task tst rw rb id r hit
  recs="$(in_flight_records)" \
    || { WHY="the task records cannot be read (a file or directory unreadable, or a task with no closed frontmatter), so an in-flight task cannot be ruled out"; UNSURE=1; return 1; }
  while IFS=$'\037' read -r task tst rw rb; do
    [ -n "$task" ] || continue
    id="${task##*/task-}"; id="${id%%[!0-9]*}"; id="${id:+task-$id}"
    [ -n "$rb" ] || rb="$id"
    rw="${rw/#\~/$HOME}"; rw="${rw%/}"; hit=1
    if [ -n "$rb" ] && [ "$rb" = "$BRANCH" ]; then hit=0
    elif [ -n "$rw" ]; then
      { [ "$rw" = "$wt" ] || { [ "${rw##*/}" = "${wt##*/}" ] && [ "$(canon "$rw")" = "$wt" ]; }; } && hit=0
    elif [ -n "$id" ]; then
      while IFS= read -r r; do [ -n "$r" ] && [ "$wt" = "$r/$id" ] && hit=0; done <<<"$ROOTS"
    fi
    [ "$hit" -eq 1 ] || { WHY="task $task is ${tst:-<no status>} and names it"; return 1; }
  done <<EOF
$recs
EOF
  st="$(git -C "$wt" status --porcelain 2>/dev/null)" || { WHY="git status fails in it"; return 1; }
  [ -z "$st" ] || { WHY="it has uncommitted or untracked files"; return 1; }
  if [ "$(git -C "$wt" rev-list --count HEAD --not --remotes 2>/dev/null)" != 0 ]; then
    merged_pr "$wt" || { WHY="it has commits no remote holds"; return 1; }
    local url=$URL
    check_contents "$wt" || { WHY="PR $url merged it and no remote holds its commits, but $WHY"; return 1; }
    MERGED_URL=$url; WHY="PR $url merged it and no remote holds its commits"
    return 1
  fi
  check_contents "$wt"
}

merged_pr() { # <worktree> — sets URL to the merged PR of BRANCH whose head is the worktree's HEAD
  local head sha url
  URL=""
  command -v gh >/dev/null 2>&1 || return 1
  head="$(git -C "$1" rev-parse HEAD 2>/dev/null)" || return 1
  while read -r sha url; do [ "$sha" = "$head" ] && URL=$url; done <<EOF
$(cd "$REPO" && gh pr list --head "$BRANCH" --state merged --json url,headRefOid --jq '.[] | .headRefOid + " " + .url' 2>/dev/null)
EOF
  [ -n "$URL" ]
}

check_contents() { # <worktree> — sets WHY and returns 1 on a non-cache ignored file or a live process
  local wt=$1 ignored entry keepers=""
  ignored="$(git -C "$wt" ls-files -o -i --exclude-standard --directory 2>/dev/null)" \
    || { WHY="its ignored content cannot be listed"; return 1; }
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    ignored_entry_ok "$entry" && continue
    keepers="$keepers $entry"
  done <<EOF
$ignored
EOF
  [ -z "$keepers" ] || { WHY="it holds ignored files git would delete without asking:$keepers"; return 1; }
  local live
  live="$(live_processes_in "$wt")" \
    || { WHY="processes cannot be listed, so a live one cannot be ruled out"; UNSURE=1; return 1; }
  [ -z "$live" ] || { WHY="a live process is running in it now"; return 1; }
}

no_pr() { # sets WHY unless gh answers that the branch has no PR at all
  local states
  command -v gh >/dev/null 2>&1 \
    && states="$(cd "$REPO" && gh pr list --head "$BRANCH" --state all --json state --jq '[.[].state]|join(" ")' 2>/dev/null)" \
    || { WHY="its PR state cannot be read, so an open PR cannot be ruled out"; return 1; }
  case "$states" in
    "") return 0 ;;
    *OPEN*) WHY="its branch has an open PR" ;;
    *) WHY="its branch has a PR ($states) the report did not count as finished" ;;
  esac
  return 1
}
candidate_ok() { # <tier> <worktree>
  check "$2" || return 1
  [ "$1" -eq 0 ] || no_pr
}

work="$(mktemp -d "${TMPDIR:-/tmp}/prune-wt.XXXXXX")" && [ -d "$work" ] || fatal "mktemp failed."
trap 'rm -rf "$work"' EXIT
docker_on() { # [--yes] <worktrees, one per line>
  local flag=$1 IFS=$'\n'
  set -f; set -- $2; set +f
  [ "$#" -gt 0 ] || return 0
  PRUNE_DOCKER_INFO="$work/docker-info" bash "$HERE/prune-docker.sh" $flag "$@" 2>&1
}
skip() { printf 'skip: %s — %s\n' "$1" "$2"; skipped=$((skipped + 1)); }

removed=0; would=0; skipped=0; failed=0; lock_lost=0; PRUNE_REPOS=""; PASS=""; GONE=""; SQUASH=""
while IFS= read -r wt; do
  tier=${wt%% *}; wt=${wt#* }
  [ -n "$wt" ] || continue
  if ! candidate_ok "$tier" "$wt"; then
    [ -z "$MERGED_URL" ] || { SQUASH="$SQUASH$wt"$'\t'"$REPO"$'\t'"$WHY"$'\n'; continue; }
    skip "$wt" "$WHY"; [ "$UNSURE" -eq 0 ] || failed=$((failed + 1)); continue
  fi
  PASS="$PASS$wt"$'\t'"$BRANCH"$'\t'"$tier"$'\n'
done <<EOF
$CANDIDATES
EOF

DOCKER_WHY=""
docker="$(docker_on "" "$(printf '%s' "$PASS" | awk -F'\t' '{ print $1 }')")" || {
  printf '%s\n' "$docker" | grep -v '^docker: ' >&2; failed=$((failed + 1))
  DOCKER_WHY="Docker cannot list its resources, so a running container cannot be ruled out"; }

has_resources() { # <listing> <worktree>
  printf '%s\n' "$1" | awk -v w="  [$2]" 'index($0, "docker: would remove: ") == 1 && substr($0, length($0) - length(w) + 1) == w { f = 1 } END { exit !f }'
}
if [ -n "$SQUASH" ]; then
  SQ_WHY=""
  sqdocker="$(docker_on "" "$(printf '%s' "$SQUASH" | awk -F'\t' '{ print $1 }')")" || {
    printf '%s\n' "$sqdocker" | grep -v '^docker: ' >&2; failed=$((failed + 1))
    SQ_WHY="Docker cannot list its resources, so a running container cannot be ruled out"; }
  while IFS=$'\t' read -r wt repo why; do
    [ -n "$wt" ] || continue
    [ -z "$SQ_WHY" ] || { skip "$wt" "$why, but $SQ_WHY"; continue; }
    case $'\n'"$sqdocker" in *$'\n'"docker: running: $wt  ["*) skip "$wt" "$why, but a container from it is running"; continue ;; esac
    cmd="$(printf 'git -C %q worktree remove %q' "$repo" "$wt")"
    ! has_resources "$sqdocker" "$wt" || cmd="$cmd && $(printf '%q --yes %q' "$HERE/prune-docker.sh" "$wt")"
    skip "$wt" "$why; to remove it: $cmd"
  done <<EOF
$SQUASH
EOF
fi

while IFS=$'\t' read -r wt BRANCH tier; do
  [ -n "$wt" ] || continue
  [ -z "$DOCKER_WHY" ] || { skip "$wt" "$DOCKER_WHY"; continue; }
  case $'\n'"$docker" in *$'\n'"docker: running: $wt  ["*) skip "$wt" "a container from it is running"; continue ;; esac
  if [ "$YES" -eq 0 ]; then
    tag=""; [ "$tier" -eq 0 ] || tag=" — no PR, every commit on a remote"
    printf 'would remove: %s  [%s]%s\n' "$wt" "$BRANCH" "$tag"; would=$((would + 1)); continue
  fi
  lock_free || { printf 'refuse: a tick took the lock mid-run; stopping. %s\n' "$LOCK_MSG" >&2; failed=$((failed + 1)); lock_lost=1; break; }
  if ! candidate_ok "$tier" "$wt"; then skip "$wt" "$WHY"; [ "$UNSURE" -eq 0 ] || failed=$((failed + 1)); continue; fi
  out="$(git -C "$REPO" worktree remove "$wt" 2>&1)"
  if [ -d "$wt" ] || git -C "$REPO" worktree list --porcelain | grep -qxF "worktree $wt"; then
    printf 'FAILED: %s is still there. %s\n' "$wt" "$out" >&2; failed=$((failed + 1)); continue
  fi
  printf 'removed: %s  [%s] — the branch is kept\n' "$wt" "$BRANCH"; removed=$((removed + 1))
  case $'\n'"$docker" in *"  [$wt]"$'\n'*|*"  [$wt]") GONE="$GONE$wt"$'\n' ;; esac
  case $'\n'"$PRUNE_REPOS"$'\n' in *$'\n'"$REPO"$'\n'*) ;; *) PRUNE_REPOS="$PRUNE_REPOS
$REPO" ;; esac
done <<EOF
$PASS
EOF

while IFS= read -r repo; do
  [ -n "$repo" ] || continue
  git -C "$repo" worktree prune && printf 'pruned: %s\n' "$repo"
done <<EOF
$PRUNE_REPOS
EOF

if [ "$YES" -eq 0 ]; then
  [ -z "$docker" ] || printf '%s\n' "$docker" | grep -v '^docker: running: '
elif [ -n "$GONE" ]; then
  dout="$(docker_on --yes "$GONE")"; drc=$?
  [ -z "$dout" ] || printf '%s\n' "$dout"
  if [ "$drc" -ne 0 ] || ! grep -q '^prune-docker: ' <<<"$dout"; then
    failed=$((failed + 1))
    [ -n "$dout" ] || printf 'FAILED: Docker did not answer the removal call, so the resources its listing found are still there.\n' >&2
    printf 'FAILED: the Docker cleanup did not finish; once the cause is fixed, run any `FAILED: left:` command above, then: %q --yes' "$HERE/prune-docker.sh" >&2
    while IFS= read -r wt; do [ -z "$wt" ] || printf ' %q' "$wt" >&2; done <<<"$GONE"
    printf '\n' >&2
  fi
fi

if [ "$lock_lost" -eq 1 ]; then :
elif [ "$YES" -eq 1 ]; then bash "$HERE/prune-scratch.sh" --yes || failed=$((failed + 1))
else bash "$HERE/prune-scratch.sh" || failed=$((failed + 1)); fi

if [ "$YES" -eq 1 ]; then
  printf 'prune-wt: %d removed, %d skipped, %d failed.\n' "$removed" "$skipped" "$failed"
else
  printf 'prune-wt: preview — %d would go, %d skipped. Nothing was changed.\n' "$would" "$skipped"
fi
[ "$failed" -eq 0 ] || exit 1
exit 0
