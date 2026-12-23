---
name: prune-wt
disable-model-invocation: true
description: Remove REMOVABLE worktrees, and KEEP (unmerged/pr open) ones whose branch has no PR, with their compose projects' Docker resources, and clear scratch files over 24 h old, after one yes — in every bundle on the machine. Each path is re-checked at removal and skipped on any doubt. Refuses a bundle while its tick holds the lock or its roots overlap another's.
allowed-tools: Bash(pwd), Bash(ls:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh:*)
---

**Only a human starts this**; no tick or role agent reaches it. It removes through
`prune-wt.sh`, which re-checks each path with `reclaim-worktree.sh`'s guards — never by
piping the printed lines into a shell.

## Steps
1. **Preview.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh --all-bundles` and relay, per
   `== bundle:` block: `would remove:`, `skip:`, `docker:` and `would clear:` lines. It
   touches nothing. A `refuse:` (a tick lock) or `overlap:` line: that bundle is left alone;
   relay it, and a `Reap it with:` line, never run either. No `would remove:` or
   `would clear:` line anywhere ⇒ say so and stop.
2. **Ask once**, with the counts per bundle: "Remove N worktrees with D Docker resources and
   clear M scratch files (bundle: n, …)?" No clear yes ⇒ stop.
3. **Remove.** `${CLAUDE_PLUGIN_ROOT}/scripts/prune-wt.sh --all-bundles --yes` re-runs every
   check per bundle. Exit 0 done · 1 a bundle refused or failed · 2 bad usage.
4. **Report** the `removed:`, `skip:`, `refuse:`, `pruned:`, `docker:`, `cleared:`, `FAILED:`
   and summary lines. Relay a `docker: reclaim:` hint; never run it. Never retry a skip.

## What it never does
Remove another `KEEP`, one whose PR is open or unreadable, a `RECLAIMABLE`, `STALE` or
`UNREGISTERED` worktree, one a task not `done` or `cancelled` names, or one with a live
process (cwd, executable, mapped file or argv inside) or running container, a non-cache
ignored file (a `.env`), uncommitted, untracked or unpushed work, a `git worktree lock` or a
detached HEAD; force a removal; delete a branch; remove a pulled image, the build cache or
another path's Docker resource; clear a scratch file under 24 h old, cited, a symlink, or
under `tmp/closed-projects/` or `tmp/close-project/`.
