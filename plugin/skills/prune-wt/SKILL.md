---
name: prune-wt
disable-model-invocation: true
description: Remove the worktrees prune-worktrees.sh reports REMOVABLE with the Docker resources their compose projects made, and clear scratch files older than 24 h, after one confirmation. Each path is re-checked at removal and skipped on any doubt; KEEP, RECLAIMABLE and LIVE PROCESS worktrees are never touched. Refuses while a tick holds the lock.
allowed-tools: Bash(pwd), Bash(ls:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh:*)
---

Remove the finished worktrees the pruner reports, after the human says yes once.

**Only a human starts this.** `prune-worktrees.sh` stays report-only, and nothing a tick or a
role agent runs reaches this command. It removes through `prune-wt.sh`, which re-checks every
path with `reclaim-worktree.sh`'s guards — never by piping the printed lines into a shell.

## Preconditions
Run from a control-panel instance root — confirm `instance.config.json` in the cwd with
`ls instance.config.json`; if it fails, tell the user to `cd` into the instance and stop.

## Steps
1. **Preview.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh` and relay its output: the
   pruner's report, a `would remove:` or `skip:` line per REMOVABLE path, `docker:` lines
   with sizes and a `prune-docker:` summary, a `would clear:` line per scratch directory. It
   touches nothing. A `refuse:` line: a tick holds the lock — relay it and stop. When it says the last tick closed, relay its `Reap it with:` line;
   never run it here. No `would remove:` or `would clear:` line ⇒ say so and stop.
2. **Ask once.** "Remove these N worktrees with their D Docker resources and clear M scratch
   files?" No clear yes ⇒ stop.
3. **Remove.** `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh --yes`. It re-runs the pruner
   and every check, removes what still passes, runs `git worktree prune` per repo it removed
   from, removes those worktrees' Docker resources, then clears scratch. Exit 0 done · 1
   refused (the lock) or failed · 2 cannot answer.
4. **Report** the `removed:`, `skip:`, `pruned:`, `docker:`, `prune-docker:`, `cleared:` and
   `prune-scratch:` lines, and any `FAILED:` line with the command it names. Relay a
   `docker: reclaim:` hint as the human's to run; never run it. A skip stays the human's to
   inspect; never retry it another way.

## What it never does
Remove a `KEEP`, `RECLAIMABLE`, `STALE` or `UNREGISTERED` worktree; remove one with a live
process in it, an ignored file that is not a known cache (a `.env`), uncommitted, untracked
or unpushed work, a `git worktree lock` or a detached HEAD; pass a forced-removal flag; delete
a branch; remove a pulled image, the build cache, a running container or a Docker resource
another path owns, or anything of a worktree it skipped; run the reclaim hint; clear a
scratch file under 24 h old, cited, a symlink, or under `tmp/closed-projects/` or
`tmp/close-project/`.
