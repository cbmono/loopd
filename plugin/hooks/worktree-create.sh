#!/usr/bin/env bash
# worktree-create.sh — WorktreeCreate hook. A `task-<n>` name places <worktreeRoot>/<task-id>
# of the task's `target_repo` on its `branch:`. Any other name gets the tree the harness makes
# with no hook: <repo>/.claude/worktrees/<name> on `worktree-<name>` from origin/<default>
# (else the cwd's HEAD), <repo> the main clone of the payload's `cwd`; a '/' becomes '+'.
#   stdout   the absolute path (the only thing the harness reads; empty fails creation)
#   exit 0   printed it; an existing tree on that branch, or the branch alone, is reused
#   exit 1   one stderr line, creation ABORTS: a task id it cannot place, or a missing name,
#            one with '..', a cwd outside git, a tree in the way on another branch, or a
#            `git worktree add` git refuses, its reason quoted: a deleted tree git still
#            registers stays refused until the human prunes it (this hook removes nothing)
# Contract measured in docs/spikes/native-worktrees.md (Claude Code 2.1.270 and 2.1.332).
set -uo pipefail
unset CDPATH

abort() { printf 'worktree-create: %s\n' "$1" >&2; exit 1; }

common() { # <dir> — the absolute .git of the repo <dir> belongs to, or nothing
  local d; d="$(git -C "$1" rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$d" in /*) ;; *) d="$1/$d" ;; esac
  (cd "$d" 2>/dev/null && pwd -P)
}

payload="$(cat)"
name="$(printf '%s' "$payload" | sed -n 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
id="$(printf '%s' "$name" | sed -n 's/^\(task-[0-9][0-9]*\).*/\1/p')"

# --- not a task id: the harness's own tree ------------------------------------
if [ -z "$id" ]; then
  [ -n "$name" ] || abort "the payload names no worktree"
  case "$name" in .|*..*) abort "worktree name '$name' contains '..' or is '.'" ;; esac
  name="${name//\//+}"
  cwd="$(printf '%s' "$payload" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  gc="$( [ -n "$cwd" ] && common "$cwd")" || gc=""
  [ -n "$gc" ] || abort "cwd '$cwd' is not inside a git repository"
  case "$gc" in
    */.git) REPO="${gc%/.git}" ;;
    *) REPO="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || abort "$cwd has no working tree" ;;
  esac
  WT="$REPO/.claude/worktrees/$name"; BR="worktree-$name"
  if [ -e "$WT" ]; then
    phys="$(cd "$WT" 2>/dev/null && pwd -P)" || phys=""
    [ -n "$phys" ] && [ "$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null)" = "$phys" ] &&
      [ "$(common "$WT")" = "$gc" ] || abort "$WT is in the way and is not a worktree of $REPO"
    head="$(git -C "$WT" symbolic-ref --short -q HEAD)"
    [ "$head" = "$BR" ] || abort "$WT is on '${head:-a detached HEAD}', not $BR"
  elif git -C "$REPO" show-ref --verify --quiet "refs/heads/$BR"; then
    err="$(git -C "$REPO" worktree add -q "$WT" "$BR" 2>&1 >/dev/null)" ||
      abort "worktree add on existing branch $BR failed: ${err%%$'\n'*}"
  else
    start="$(git -C "$cwd" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)"
    start="$( { [ -n "$start" ] && git -C "$cwd" rev-parse -q --verify "$start^{commit}"; } ||
      git -C "$cwd" rev-parse -q --verify 'HEAD^{commit}')" || abort "$cwd has no commit to start $BR from"
    err="$(git -C "$REPO" worktree add -q -b "$BR" "$WT" "$start" 2>&1 >/dev/null)" ||
      abort "worktree add -b $BR at $WT failed: ${err%%$'\n'*}"
  fi
  [ -d "$WT" ] || abort "$WT does not exist after worktree add"
  printf '%s\n' "$WT"
  exit 0
fi

BUNDLE="${CLAUDE_PROJECT_DIR:-}"
[ -n "$BUNDLE" ] || BUNDLE="$(printf '%s' "$payload" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
[ -n "$BUNDLE" ] && [ -f "$BUNDLE/instance.config.json" ] || abort "no instance root to read $id from"

set -- "$BUNDLE"/projects/*/tasks/"$id"-*.md
[ "$#" -eq 1 ] && [ -f "$1" ] || abort "$id matches $# task documents, not exactly one"
DOC="$1"

fm="$(awk 'NR==1 && $0!="---" { exit } NR>1 && $0=="---" { exit } NR>1' "$DOC")"
[ -n "$fm" ] || abort "$id has no frontmatter"
field() { printf '%s\n' "$fm" | sed -n "s/^$1:[[:space:]]*//p" | head -1 | sed 's/^"//; s/"$//; s/[[:space:]]*$//'; }

TARGET="$(field target_repo)"
[ -n "$TARGET" ] || abort "$id records no target_repo"

# `worktree:` and `branch:` are written together or not at all (SCHEMA.md): a recorded
# path with no recorded branch cannot be proven to still be this task's tree, and paths
# get recycled. Only the both-absent case falls back.
REC_WT="$(field worktree)"
BRANCH="$(field branch)"
[ -n "$BRANCH" ] || [ -z "$REC_WT" ] || abort "$id records a worktree but no branch"
[ -n "$BRANCH" ] || BRANCH="$id"

HERE="$(cd "$(dirname "$0")" && pwd)"
cfg() { # <key> — the two-file precedence, delegated; grep is the no-python3 fallback.
  local f v
  v="$(bash "$HERE/../scripts/core-shim.sh" --instance "$BUNDLE" --script hooks/worktree-create.sh config "$1" \
    -- bash "$HERE/../scripts/resolve-config.sh" --instance "$BUNDLE" "$1" 2>/dev/null)" && [ -n "$v" ] && {
    printf '%s' "${v/#\~/$HOME}"; return 0; }
  for f in "$BUNDLE/instance.config.local.json" "$BUNDLE/instance.config.json"; do
    [ -f "$f" ] || continue
    v="$(grep -o "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" "$f" 2>/dev/null | head -1 | sed 's/.*:[[:space:]]*"//; s/"$//')"
    [ -n "$v" ] && { printf '%s' "${v/#\~/$HOME}"; return 0; }
  done
  printf ''
}

REPOS_ROOT="$(cfg reposRoot)"
[ -n "$REPOS_ROOT" ] && [ -d "$REPOS_ROOT" ] || abort "reposRoot ('$REPOS_ROOT') is not a directory"
WT_ROOT="$(cfg worktreeRoot)"; [ -n "$WT_ROOT" ] || WT_ROOT="$REPOS_ROOT/_wt"

REPO="$REPOS_ROOT/${TARGET##*/}"
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || abort "$TARGET is not cloned at $REPO"

# The task may already name the tree (the PM writes `worktree:` before dispatch). Honour
# it only inside a configured root: the document is text several agents edit.
WT="$REC_WT"; [ -n "$WT" ] || WT="$WT_ROOT/$id"
case "$WT" in
  /*) ;; *) abort "$id records a relative worktree: '$WT'" ;;
esac
case "$WT" in
  *..*) abort "$id records a worktree containing '..'" ;;
  "$WT_ROOT"/*|"$REPOS_ROOT"/_wt/*) ;;
  *) abort "$id records a worktree outside $WT_ROOT: '$WT'" ;;
esac

if [ -d "$WT" ]; then
  # Reuse only a tree that is STILL this repo's worktree on this branch. The path check
  # above is textual, so a symlink can leave the root without containing '..'.
  phys="$(cd "$WT" 2>/dev/null && pwd -P)" || phys=""
  [ -n "$phys" ] || abort "cannot resolve $WT"
  ok=0
  for r in "$WT_ROOT" "$REPOS_ROOT/_wt"; do
    rp="$(cd "$r" 2>/dev/null && pwd -P)" || continue
    case "$phys" in "$rp"/*) ok=1 ;; esac
  done
  [ "$ok" -eq 1 ] || abort "$WT resolves to '$phys', outside $WT_ROOT"
  c="$(common "$WT")"
  [ -n "$c" ] && [ "$c" = "$(common "$REPO")" ] || abort "$WT is not a worktree of $REPO"
  head="$(git -C "$WT" symbolic-ref --short -q HEAD)"
  [ "$head" = "$BRANCH" ] || abort "$WT is on '${head:-a detached HEAD}', not $BRANCH"
else
  mkdir -p "$(dirname "$WT")" || abort "cannot create $(dirname "$WT")"
  if git -C "$REPO" show-ref --verify --quiet "refs/heads/$BRANCH"; then
    git -C "$REPO" worktree add -q "$WT" "$BRANCH" 2>/dev/null || abort "worktree add on existing branch $BRANCH failed"
  else
    def="$(git -C "$REPO" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"; def="${def#origin/}"
    [ -n "$def" ] || abort "cannot detect the default branch of $REPO"
    git -C "$REPO" worktree add -q "$WT" -b "$BRANCH" "origin/$def" 2>/dev/null || abort "worktree add -b $BRANCH from origin/$def failed"
  fi
fi

# Existence is what the harness validates, and a non-existent path aborts creation there
# with a less useful message than this one.
[ -d "$WT" ] || abort "$WT does not exist after worktree add"
printf '%s\n' "$WT"
