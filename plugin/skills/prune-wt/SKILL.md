---
name: prune-wt
disable-model-invocation: true
description: Remove REMOVABLE worktrees, and KEEP (unmerged/pr open) ones whose branch has no PR, with their compose projects' Docker resources, and clear scratch files over 24 h old, after one yes. Each path is re-checked at removal and skipped on any doubt. Refuses while a tick holds the lock.
allowed-tools: Bash(pwd), Bash(ls:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh:*)
---

**Only a human starts this**; no tick or role agent reaches it. It removes through
`prune-wt.sh`, which re-checks each path with `reclaim-worktree.sh`'s guards — never by
piping the printed lines into a shell.

## Preconditions
Run from a control-panel instance root: `ls instance.config.json` in the cwd; if it fails,
tell the user to `cd` into the instance and stop.

## Steps
1. **Preview.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh` and relay its output: the
   pruner's report, a `would remove:` or `skip:` line per candidate, `docker:` lines with
   sizes, a `would clear:` line per scratch directory. It touches nothing. A `refuse:` line: a
   tick holds the lock — relay it and stop; relay a `Reap it with:` line, never run it. No
   `would remove:` or `would clear:` line ⇒ say so and stop.
2. **Ask once.** "Remove these N worktrees with their D Docker resources and clear M scratch
   files?" No clear yes ⇒ stop.
3. **Remove.** `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh --yes` re-runs every check, removes
   what passes, then its Docker resources and scratch. Exit 0 done · 1 refused or failed · 2
   cannot answer.
4. **Report** the `removed:`, `skip:` (one naming a merged PR and a `git worktree remove` is
   a squash-merged worktree for the human to remove; never run it), `pruned:`, `docker:`, `cleared:`, `FAILED:` and summary
   lines. Relay a `docker: reclaim:` hint for the human to run; never run it. Never retry a
   skip another way.

## What it never does
Remove another `KEEP`, one whose PR is open or unreadable, a `RECLAIMABLE`, `STALE` or
`UNREGISTERED` worktree, one a task not `done` or `cancelled` names, or one with a live process (cwd, executable, mapped file or argv inside)
or running container, a non-cache ignored file (a `.env`), uncommitted, untracked or
unpushed work, a `git worktree lock` or a detached HEAD; force a removal; delete a branch;
remove a pulled image, the build cache or a Docker resource another path owns; clear a
scratch file under 24 h old, cited, a symlink, or under `tmp/closed-projects/` or
`tmp/close-project/`.
