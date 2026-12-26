#!/usr/bin/env bash
# sync-clone.sh — fast-forward the local clone of each repo a merged task's `pr:` URLs name, so
# whatever reads the clone's files after a merge reads current code. tick-wanted.sh merged runs it.
#   sync-clone.sh [--instance <bundle>] <task-doc>...
# Fast-forward only, never a reset, stash, checkout or merge commit. Uncommitted changes (an
# untracked file counts), another branch or a detached HEAD, or a default branch holding commits
# origin lacks: nothing moves. The default branch is what origin says it is now.
# Prints one `clone <owner>/<repo>: …` line per repo in every case — what it did, or why it did
# nothing. Always exits 0: a stale clone is reported, never a reason to stop the tick.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/kb-words.sh" && . "$HERE/lib/bounded-git.sh" || { echo "clone: not updated — a helper script is missing"; exit 0; }

root="."; docs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) root="${2:-}"; shift; [ $# -eq 0 ] || shift ;;
    *) docs+=("$1"); shift ;;
  esac
done
[ ${#docs[@]} -gt 0 ] || { echo "clone: not updated — no task document given"; exit 0; }

pr_repos() { # <task-doc> — owner/repo of every pull request URL under the frontmatter's `pr:`
  awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit }
       /^[A-Za-z_]+:/ { on = /^pr:/ } on' "$1" 2>/dev/null \
    | grep -oE 'https?://[^]["[:space:],]+/pull/[0-9]+' \
    | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$#\1#'
}

find_clone() { # <owner/repo> — the directory under reposRoot, its case ignored only when one matches
  local d hit="" n=0
  [ ! -e "$repos/${1##*/}/.git" ] || { printf '%s' "$repos/${1##*/}"; return; }
  for d in "$repos"/*; do
    [ -e "$d/.git" ] && [ "$(kb_repo_norm "${d##*/}")" = "$(kb_repo_norm "${1##*/}")" ] && { hit="$d"; n=$((n + 1)); }
  done
  [ "$n" -ne 1 ] || printf '%s' "$hit"
}

sync_one() { # <owner/repo> — prints one sentence
  local inst url o ls def sha cur dirty old err n
  inst="$(find_clone "$1")"
  [ -n "$inst" ] || { echo "not updated — no clone under reposRoot ('$repos')"; return; }
  # `config --get`, as in reclaim-worktree.sh: `remote get-url` expands insteadOf and hides the repo.
  url="$(git -C "$inst" config --get remote.origin.url 2>/dev/null)"
  url="${url%/}"; url="${url%.git}"; o="${url%/*}"; o="${o##*/}"; o="${o##*:}"
  [ "$(kb_repo_norm "$o/${url##*/}")" = "$(kb_repo_norm "$1")" ] \
    || { echo "not updated — the origin of $inst is another repo"; return; }

  ls="$(bounded_git 20 ls-remote --symref origin HEAD 2>/dev/null)" \
    || { echo "not updated — origin could not be read"; return; }
  def="$(printf '%s\n' "$ls" | sed -n 's#^ref: refs/heads/\(.*\)[[:space:]]HEAD$#\1#p')"
  sha="$(printf '%s\n' "$ls" | sed -n 's#^\([0-9a-f]\{40,\}\)[[:space:]]HEAD$#\1#p')"
  [ -n "$def" ] && [ -n "$sha" ] || { echo "not updated — origin names no default branch"; return; }

  cur="$(git -C "$inst" symbolic-ref --quiet --short HEAD 2>/dev/null)"
  [ "$cur" = "$def" ] \
    || { echo "not updated — $([ -n "$cur" ] && echo "branch $cur" || echo "a detached HEAD") is checked out, not $def"; return; }
  old="$(git -C "$inst" rev-parse --verify --quiet HEAD)" || { echo "not updated — $def has no commit"; return; }
  [ "$old" != "$sha" ] || { echo "already current — $def is at ${sha:0:8}"; return; }
  dirty="$(git --no-optional-locks -C "$inst" status --porcelain 2>/dev/null)" \
    || { echo "not updated — git status failed"; return; }
  [ -z "$dirty" ] || { echo "not updated — uncommitted changes on $def"; return; }

  bounded_git 60 fetch --quiet origin "+refs/heads/$def:refs/remotes/origin/$def" >/dev/null 2>&1 \
    || { echo "not updated — git fetch failed"; return; }
  sha="$(git -C "$inst" rev-parse --verify --quiet "refs/remotes/origin/$def")"
  if ! git -C "$inst" merge-base --is-ancestor "$old" "$sha" 2>/dev/null; then
    echo "not updated — $def cannot be fast-forwarded: it holds commits origin/$def does not"; return
  fi
  n="$(git -C "$inst" rev-list --count "$old..$sha" 2>/dev/null)"
  # No hooks: a repo's post-merge hook (a dependency install) is not this tick's to run.
  if err="$(GIT_TERMINAL_PROMPT=0 git -C "$inst" -c core.hooksPath=/dev/null -c merge.autoStash=false \
              merge --ff-only --quiet "$sha" 2>&1)"; then
    echo "fast-forwarded $def by $n commit(s), ${old:0:8} to ${sha:0:8}"
  else
    echo "not updated — git merge --ff-only failed: $(printf '%s' "$err" | tr -s '[:space:][:cntrl:]' ' ' | cut -c1-200)"
  fi
}

repos="$(bash "$HERE/resolve-config.sh" --instance "$root" reposRoot 2>/dev/null)"
repos="${repos/#\~/$HOME}"

seen=" "
for t in "${docs[@]}"; do
  slugs="$(pr_repos "$t")"
  [ -n "$slugs" ] || { echo "clone: not updated — $(basename "$t") records no pull request URL"; continue; }
  while IFS= read -r slug; do
    key="$(kb_repo_norm "$slug")"
    case "$seen" in *" $key "*) continue ;; esac
    seen="$seen$key "
    echo "clone $slug: $(sync_one "$slug" </dev/null)"
  done <<<"$slugs"
done
exit 0
