---
name: close-project
disable-model-invocation: true
description: Close one or more completed projects in one batch — final KB consolidation, log the closeout, roll up status, then remove the project folder (git history + KB are the record; no archive) — or, with `retain: true`, freeze and keep it. With no slug it opens a multi-select picker of the projects and asks whether to run `--force` or `--dry-run`. Human-gated; run once a project's tasks are all done/cancelled.
argument-hint: [<project-slug>...]  [--dry-run] [--force]  — no slug opens the picker
allowed-tools: Bash(date:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/commit-as.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/close-project-folder.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/close-batch.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/decision-stamp.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/tick-delta.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/prune-worktrees.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/validate-bundle.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/build-kb-index.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/build-awaiting.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/write-snapshot.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/papercuts.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/resolve-model.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/resolve-effort.sh:*), Bash(grep:*), Bash(git rm:*), Bash(git add:*), Bash(git log:*), Bash(git push:*), Bash(ls:*), Read, Write, Edit, Glob, Agent, AskUserQuestion
---

**Close a completed Project.** This is the human-triggered form of the closeout the
PM only ever *proposes* (it never closes a project autonomously). Use it when a
project's work is finished: it consolidates any remaining knowledge into
`knowledge/`, records the closeout in the log, rolls up status, and **removes the
project folder**. The bundle's `git` history and the KB are the durable record —
there is **no `archive/`**.

**Unless the project carries `retain: true`** (`project.md`), in which case the folder
is **kept** — frozen, pruned of working files, and committed. Retention is
research-shaped: a build project's output is merged PRs that live in the product
repo's history, while a research project's output *is* the folder. Everything else
about closeout is identical, and the project still ends `status: done`. See
`SCHEMA.md` → "Project & objective completion" for the full contract.

**This file is a LAUNCHER and a BRIEF, and the split is the point.** You establish two
preconditions and dispatch; one background agent does steps 1–7 in a context that is
thrown away. Two decisions never leave this thread, and they are named below.

> **Generic plugin file** (ships inside the `loopd` plugin, never copied into a bundle). Reads the
> bundle's own `SCHEMA.md` (see "Project & objective completion") and
> `instance.config.json` — never hardcode org/repo/path literals here.

## Inputs
`$ARGUMENTS` = one or more project slugs (each a `projects/<slug>/` directory name), plus:
- `--dry-run` — report what closeout *would* do; change nothing.
- `--force` — proceed even if some tasks are **not** terminal (records which). Use
  sparingly — normally every task should be `done`/`cancelled` first.

**Split the flags off BEFORE the slug is anything.** `$ARGUMENTS` is whitespace-separated
tokens: every token starting with `--` is a flag, and every token that is left is a
slug. So `alpha --dry-run` is the slug `alpha` plus `--dry-run`, `alpha beta` is two slugs
closed in one batch, and `--dry-run` alone carries no slug at all — that is
precondition 1's "none was given" branch, not a project named `--dry-run`. **Refuse the
rest rather than guessing**: a slug named twice (name it and stop), and
any `--` token that is neither `--dry-run` nor `--force` (name it and stop).

**No slug at all is the PICKER, not an error** — `/loopd:close-project` with nothing
(or with flags only) runs "The no-slug path" below. A slug on the line skips it entirely.

Pass both flags on to the agent verbatim; neither changes what you may look at.

## Preconditions

**Two checks. What the launcher may look at is an ALLOWLIST of two** — see "The launcher
reads nothing else"; anything not on it belongs to the closeout agent. Both checks below
are on it.

1. **A slug.** Take the non-flag tokens of `$ARGUMENTS` (→ "Inputs" — the flags come
   off first, so no `--flag` ever reaches the folder probe as part of a path). If none
   was given, `ls projects/` for the **directory names** and run "The no-slug path" below —
   never open one to judge whether it is closeable. That judgement is the agent's
   step 1, which refuses a project whose tasks are still live.
2. **The folder exists.** Confirm `projects/<slug>/` is there, once per slug — N slugs are
   N folder probes and nothing more; if one is not, dispatch the
   agent anyway with `folder absent` for that slug in its brief: it finishes a step 7 an earlier
   closeout handed to the human, or stops and reports. Nothing inside it is read here.

### The launcher reads nothing else — an ALLOWLIST of two, and everything else is the closeout agent

**Everything the launcher may look at — this bundle, git, the GitHub API, the network,
the machine — is exactly these operations:**

1. **The slug** — the non-flag tokens of `$ARGUMENTS`, or `ls projects/` for the directory
   names when there is none: precondition 1 above, and nothing wider.
2. **The folder probe** — that `projects/<slug>/` exists, once per slug, which is
   precondition 2 and the whole of it.

**Anything that is not one of those is the CLOSEOUT AGENT or a SUBAGENT.** That is the
whole rule, and it is a **category**: a launcher may establish that the thing it is about
to dispatch on **exists**, and nothing about what it *is*. A directory name is existence;
anything a document, the history or the host would have to answer is state, and state is
the agent's. So there is no list to keep current and nothing to add to when the world
grows a new kind of source. **And here is the disposal, so you are told what to do and
not only what to stop:** dispatch the agent and let it read — the brief below is every
one of those reads, in a context that is discarded when it ends — or, when a question is
genuinely not the closeout's, hand it to a **background subagent** and let that context
pay. Never here, and never before the agent or instead of it: not the whole thing, not a
summary, not "just to orient".

**The picker lives inside this, and here is how.** `ls projects/` is item 1 — directory
names, nothing more. Every word of state the picker shows a human (how many of a
project's tasks are terminal, how many are still live, whether the closeout keeps the
folder rather than removing it) is read by a **background subagent** and comes back as one
short report, which the picker is rendered from. So the rule was honoured rather than
bent: the launcher still performs exactly the two operations above, and nothing in this
thread opened a project's own documents. That is the disposal the paragraph above already
names, used rather than widened.

**A further entry is the regression, not an exception** — the list closes over a
**category** and not over a count of nouns. **No other reader may be added by analogy.**
An enumeration of forbidden sources is the shape that already failed: it said it was
closed, it was, and it rotted the day the expensive reads were a category it had never
named.

**One contract, three launchers.** `/loopd:dispatch` and `/loopd:new-project` state the
same rule under the same heading (`skills/dispatch/SKILL.md` and
`skills/new-project/SKILL.md` → "The launcher reads nothing else"). They are one contract
in three places; change the shape here and change it there, or a reader learns different
rules from commands that do the same thing. Note what the rule does
**not** rest on: `allowed-tools` is documentation, not enforcement — this launcher's
grants are the closeout's, unchanged by the split, and what closes it is the allowlist
above plus the harness that counts it.

Why: every byte read here lands in the **main session's context** — the one this human is
working in for the rest of the day — while the agent's is disposable.

### What the split buys, measured rather than claimed

**On this bundle, 2026-09-08:** the `ai-bridge-2x` closeout took roughly
**a dozen main-thread tool calls** before the folder step, and `prune-worktrees.sh`
alone returned **29 `REMOVABLE` lines** the main session had no use for. That is what
moves into a context that is thrown away.

## The no-slug path — the picker, and where its state comes from

**Only when `$ARGUMENTS` carries no non-flag token.** `alpha`, `alpha --force` and
`alpha --dry-run` skip every step here and go straight to precondition 2 — the picker adds
nothing to the explicit-slug path and never runs on it.

1. **The names.** `ls projects/` — allowlist item 1, directory names and nothing else.
2. **The state, from a subagent.** Spawn **one background subagent**, on the model
   `${CLAUDE_PLUGIN_ROOT}/scripts/resolve-model.sh explorer` prints, at the `effort:`
   `${CLAUDE_PLUGIN_ROOT}/scripts/resolve-effort.sh explorer` prints (none when empty), and ask it for **one
   short line per project**: the slug, the project's own `status:`, how many of its tasks
   are terminal and how many are not, and whether it carries `retain: true`. It reads the
   documents; you read its report, and nothing else about any project enters this thread.
3. **The picker.** One `AskUserQuestion` question, **`multiSelect: true`**, one option per
   project: the **slug** as the label and the subagent's line as the description
   (`4/4 tasks terminal`, `2 still live — needs --force`, `retain: true — the folder is
   kept`). **Offer every project the report named.** Filtering the not-yet-closeable ones
   out is a judgement, and the judgement is the closeout agent's step 1 — the picker shows
   the state and lets the human decide against it.
4. **The flags — asked once, applied to every selected project.** A second
   `AskUserQuestion`, single-select, defaulting to a normal run:
   - **normal run** — close them as they are; a project with live tasks will be refused at
     the agent's step 1.
   - **`--dry-run`** — report what closeout *would* do; change nothing.
   - **`--force`** — proceed with tasks still open, **and every non-terminal task is set to
     `cancelled`**. That consequence goes in the option's own description, not after the
     answer: it is destructive, and the human picks it having read it.

   One answer covers the whole selection. Say so where it is asked and again in step 5, so
   nobody picks `--force` for the one project that needs it and gets it on the other two.
5. **Confirm before anything is dispatched.** Repeat the selection back as one line — the
   projects in the order they will run, the flag, and what `--force` will do if it was
   chosen — and get a yes. Then precondition 2 (the folder probe) for each slug, in that
   order. The selection is then one batch, exactly as if it had been typed as slugs.

### Several projects close in ONE batch

**Never fan closeouts out in parallel.** Each one writes the root log, the KB, task
documents and a project folder in **one working tree**, and each one commits — two at once
collide exactly as a closeout and a tick do (below), and race each other's index on top.
So several slugs are **one fresh `loopd:project-manager` carrying the list**, and that one
agent runs **one knowledge pass, one index rebuild, one validation and one push** for all
of them, keeping **one commit per project** (steps 2 and 7 of the brief). This replaced
"one agent per project, in series": each of those paid its own knowledge pass, index
rebuild and validation.

**A pre-flight escalation on ANY slug stops the whole batch before its first write.** The
brief's pre-flight tests every slug before anything is written; a refusal at step 1, either
escalation, or a dirty shared path ends the invocation there with nothing written, and the
report names the slug that stopped it and why. Answer it, then re-invoke with every slug —
an escalation is unanswered until a human answers it, and the projects beside it would be
closed on an assumption nobody made.

## Dispatch the closeout — one background agent for steps 1–7

Spawn **one fresh `loopd:project-manager`**, in the background, briefed with "The
closeout agent's brief" below verbatim, the slugs, and any `--dry-run`/`--force` flag.
Namespace it — a bare agent name does not resolve. **Several projects are one dispatch
carrying the list** (→ "Several projects close in ONE batch"), never several agents. Resolve its model with
`${CLAUDE_PLUGIN_ROOT}/scripts/resolve-model.sh project-manager` and its `effort:` with
`${CLAUDE_PLUGIN_ROOT}/scripts/resolve-effort.sh project-manager` (nothing printed ⇒ none). **Never wake a completed
closeout agent with a message** — dispatch a fresh one.

**A closeout is NOT a tick, and the brief must say so.** It runs once, it is not
idempotent, and it takes **no tick lock** — the tick's entry-time ledger/lock dance is
skipped, because a closeout that adopted the tick's re-entry logic would either deadlock
behind a live tick or re-run a removal that already happened. For the same reason, do not
start a closeout while a tick is in flight: both write the tick ledger, the KB and task
documents in one working tree. Wait for the loop's notification, or stop the loop first.

**Two decisions never leave this thread.** They are the agent's escalation path and never
its call:

- **Step 4** — *all of this objective's projects are terminal — set it `achieved`?*
- **Step 6** — *the source task is `cancelled`, not `done` — is the dependent work still
  viable?*

**Both are settled BEFORE the agent writes anything.** The brief's **pre-flight** tests for them
first and, if either fires with no answer in the brief, the agent reports and stops
having written nothing. Answer here, then dispatch a **fresh** agent carrying the answers
— an escalation from the middle of a closeout would strand a half-written tree that the
next tick reads as real work.

**Authority — identical whichever agent runs it.** The closeout agent **never promotes a
task `draft → ready` and never merges a pull request** (`SCHEMA.md` → "Two human
authorities"); running in the background changes neither. It also **never commits as the
human**: the closing commit is authored `project-manager`, as the PM's own closeout step
is, while the log entry still names the human who decided.

## The closeout agent's brief — steps 1 to 7

> **You are the closeout agent.** These seven steps are yours; the launcher that spawned
> you did the two checks in "The launcher reads nothing else" above and nothing else, so
> read what you need from disk rather than from your brief.

> **One batch, every slug in your brief — a single slug is a batch of one, on the same
> path.** Steps 0, 1, 3, 4 and 6 run per slug; step 2's cataloguer pass and index rebuild
> run **once** for the batch; step 7 runs the folder step per slug, then **one** validation,
> the commits and **one** push.

> **`--dry-run` short-circuits every mutation.** Do step 1 (read-only checks),
> then for steps 2–7 *report exactly what you would do* — do **not** dispatch the
> cataloguer, run `build-kb-index.sh` without `--check`, edit
> `log.md`/`index.md`/`project.md`/objective, prune worktrees, rebuild `AWAITING.md`, or
> commit/remove/push anything.
> Only a run without the flag actually changes state. Step 7's
> `${CLAUDE_PLUGIN_ROOT}/scripts/close-project-folder.sh <slug>` **without `--apply`** is the one thing you
> may run: it is report-only by design and prints the exact removal or prune it would
> perform, which is a better dry-run report than a description of one.

> **A re-run finishes step 7 and nothing else.** The marker is per slug, against HEAD:
> `${CLAUDE_PLUGIN_ROOT}/scripts/close-batch.sh state <slug>` prints `committed` (HEAD's last
> commit on `projects/<slug>` is its closing commit), `marked` (the ledger's diff against
> HEAD adds a **Project closed** entry naming it — an earlier run did steps 1–6 and
> stopped at step 7, or at a failed commit) or `fresh`. When no slug is `fresh`, skip steps
> 1–6 and the escalation checks, but still run the pre-flight's `close-batch.sh preflight` line —
> it records the re-run, so a refused `validate` keeps the earlier run's edits — then step
> 7: `--apply` only for a `marked` slug whose folder is not already gone
> with its deletion staged (`git status --porcelain -- projects/<slug>`); a second `--apply`
> on a retained folder only re-confirms the stamp and the stanza. `commit` skips each
> `committed` slug. A batch mixing `fresh` with the rest is refused by the pre-flight: say
> so, and name the slugs to re-run alone. No marker and no folder ⇒ stop and report.

0. **Both escalations, before any write — the pre-flight.** This step is the split's, and steps 1–7 below
   are the closeout as it always was. Read `project.md` and every `tasks/*.md`, the
   project's objective, and — unless the project is `retain: true`, which skips step 6
   entirely — the inbound refs step 6 lists. Then answer two questions: would step 4 ask
   about the objective, and does step 6 find a ref whose source task is not `done`?
   Run `close-project-folder.sh <slug>` (report-only) too: an exit 1 naming a still-OPEN PR a
   project document links is a third escalation.
   **If any fires for ANY slug and your brief carries no answer to it, write nothing —
   report the question, the slug, and stop the whole batch.** The human answers in the
   main thread and dispatches a fresh closeout carrying the answer.
   Neither is ever yours to decide.

   **Last, still before any write**, run the batch pre-flight, naming every slug and, after
   `--`, every dependent task step 6 will edit:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/close-batch.sh preflight <slug>... -- <dependent task>...
   ```

   It refuses (exit 1) while any path the run writes — the ledger, `projects/CLOSED.md`,
   `objectives/`, `knowledge/`, `.loopd/upstream-proposals.md`, a `projects/<slug>` or a
   named dependent — is dirty, because step 7's restore resets them to HEAD and would
   discard work this run did not write: report its lines and stop. Otherwise it records the
   **pre-run error set** with `validate-bundle.sh --write-baseline` into
   `tmp/close-project/pre-run.txt`, which step 7 compares against — never the tracked
   baseline alone. Skip it under `--dry-run`.

1. **Resolve & check.** Confirm `projects/<slug>/` exists (else stop and report).
   Read its `project.md` — including whether it carries `retain: true`, which decides
   step 7 — and every `tasks/*.md`. Unless `--force`, verify **all** tasks are terminal
   (`done` or `cancelled`); if any are still open, **stop** and list the non-terminal
   ones — the project isn't ready to close.

   **Under `--force`, set every non-terminal task to `cancelled`** with a one-line
   reason in its body (`# Notes`: "cancelled at closeout 2026-08-26 — the project was
   closed with this task unfinished"). Use the **existing** terminal status; there is
   no separate "closed unfinished" value and none is to be invented. A project must
   not close leaving tasks in a live status: the folder either goes away or stays as a
   record, and both are lies if a task still reads `in-progress`.

2. **Consolidate knowledge — including the supersede pass.** Dispatch the `cataloguer`
   (subagent) for **one** final pass over every slug in the batch: capture/link any
   remaining durable `Finding`s from these projects, refresh the `Service`/`Runbook` docs it touched, and cross-link them. For a
   **research** project, decide with the user which `deliverables` graduate into
   `knowledge/` and have the cataloguer fold them in. Skip only if the project produced
   nothing durable (trivial/superseded) — say so.

   **It nests under YOU, not under the main session** — you dispatch it, you read its
   report, and the consolidation pass plus every read it makes stays in a context that is
   thrown away with yours.

   **Then supersede what this project made untrue** — brief the cataloguer to run it, per
   `SCHEMA.md` → "Superseding a Finding": every `Finding` the project contradicted gets
   `status: superseded`, `superseded_by:`, a dated section naming the replacement, and
   `supersedes:` on the new one. This is the moment the KB would otherwise keep a stale
   `current` row forever — closeout is when someone last knows which findings the work
   overtook.

   **And brief it to run the papercuts pass** (`cataloguer` step 5): closeout is when
   the project's papercuts are still legible. It returns one proposal per surface, tagged
   `plugin` or `instance`, and one rule routes them: an instance-owned surface becomes a
   `draft` task in its owning project; a loopd plugin surface is written to
   `.loopd/upstream-proposals.md` instead. Create each draft (never `ready`), write each
   plugin row — its concrete edit, or why it no longer reproduces — then mark the pass:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/papercuts.sh propose --surface <s> --edit "<concrete edit>"
   ${CLAUDE_PLUGIN_ROOT}/scripts/papercuts.sh dismiss --surface <s> --reason "<why>"
   ${CLAUDE_PLUGIN_ROOT}/scripts/papercuts.sh pass
   ```

   `pass` checks only the plugin side; the drafts are your duty. **If `pass` exits 1,
   closeout continues without a marker**: step 3's `log.md` entry says `papercuts pass
   refused: <the surfaces it named>`, and the entries stay pending for the tick's next DUE.
   `.loopd/upstream-proposals.md`, when written, goes in step 7's commit by explicit path.

   Skip only if `${CLAUDE_PLUGIN_ROOT}/scripts/papercuts.sh report` finds nothing; say so if you do.

   Finish with the index, which is derived rather than curated:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/build-kb-index.sh
   ${CLAUDE_PLUGIN_ROOT}/scripts/build-kb-index.sh --check
   ```

   **Once for the batch**, after the one cataloguer pass. Zero errors before step 7
   commits; `knowledge/index.md` goes in the `kb: closeout` commit.

3. **Record the closeout.** Get a timestamp (`date -u +%Y-%m-%dT%H:%M:%SZ`) and the
   login closing it (`${CLAUDE_PLUGIN_ROOT}/scripts/decision-stamp.sh --self`). Prepend
   a dated **Project closed** entry per slug at the head of `<ledger>`, the file
   `${CLAUDE_PLUGIN_ROOT}/scripts/tick-delta.sh ledger-target` prints (newest-first), stamped
   `by <login>`, naming the
   project, its merged PR(s) as `[<repo>#<n>](url)`, the `Finding`(s) it produced
   (KB links), a one-line outcome, and `papercuts pass refused: <surfaces>` when step 2's
   `pass` exited 1. **Closing is a human decision and the entry is the
   only place it is ever written down**, so it names the human the same way a promotion
   and a preview approval do (`SCHEMA.md` → "Decisions name the human"); `<unknown>` goes
   in as-is rather than being left out. The login is the human's, never yours — you are
   recording their decision, not making one. (The closing commit SHA is added by step 7's
   commit — reference it as "removed in the closing commit".)

   **For a retained project, say so and name what was pruned** — step 7's command
   prints a ready-made `log.md fragment` line for exactly this: which directories went
   and what was kept. Without it a reader six months out cannot tell a deliberately
   partial folder from a damaged one. Run step 7 first if you want the fragment in
   hand; the entry is committed in step 7's commit either way.

4. **Roll up status.** Set `project.md` `status: done`. Remove the project's bullet
   from the active `## Projects` list in the ROOT `index.md` (derived and gitignored —
   edit it, but it is not part of step 7's commit). **For a retained project, also
   refresh `projects/<slug>/index.md`** — it is that folder's front door, the file that
   makes a retained project findable, and it IS committed (step 7). That is the one
   exception to "the index files are rewritten, never staged": the tick now skips done
   projects, so nothing will ever regenerate it, and an uncommitted front door exists
   on exactly one machine. Update its objective's
   "Projects serving this objective" list to mark it delivered; if **all** of that
   objective's projects are now terminal, **the objective question is the human's** — it
   is the pre-flight's first escalation, answered in the main thread before you started. Set
   `status: achieved` only where that answer says so; never flip it silently, and never
   decide it yourself.

5. **Report leftover worktrees** — **only when no role agents are in flight.** A `done`
   task's own worktree was already reclaimed by step 5's `reclaim-worktree.sh`, so what is
   left here is what no task record names. Run
   `${CLAUDE_PLUGIN_ROOT}/scripts/prune-worktrees.sh`; it classifies and prints `git worktree remove`
   commands but never deletes. Include its `REMOVABLE`/`RECLAIMABLE` lines for this
   project's worktrees in the closing summary so the human can reclaim them; don't
   run the commands yourself. **Report only this project's lines**; the rest of the scan
   is exactly the noise the main thread no longer pays for. If agents are still working (a `--force`
   closeout can reach this step while they are), **skip this step** and say so — a report
   that races a live dispatch recommends deleting it.

6. **Resolve inbound references — before the folder is removed.** **Skip this step
   entirely for a `retain: true` project**: nothing is removed, so nothing dangles, and
   rewriting a `depends_on:` that still resolves would destroy provenance for no
   reason. For every other project:

   Other documents'
   frontmatter may point into this project: a task's or a **phase's** `depends_on:`,
   an `objective:`, a `project:`. Removing the folder leaves those refs dangling, and
   they are machine-read, so the PM can no longer evaluate whether a dependency is
   met. Measured on a live instance: closing one project left **38 dangling
   `depends_on:` refs** across two surviving projects, and nothing noticed until a
   validator was written months later.

   Find every inbound ref — tasks **and** phases:

   ```bash
   grep -rlE '^(depends_on|objective|phase|project):' \
     projects/*/tasks/*.md projects/*/phases/*.md \
     | xargs grep -l "/projects/<slug>/"
   ```

   **Then judge each one on the state of the task it points at — do not assume a
   removed dependency is satisfied.** A project can close with `cancelled` tasks, and
   `--force` closes one with unfinished tasks; silently dropping those refs tells
   downstream automation the work is unblocked when it never completed.

   * **Source task is `done`** → remove the entry from `depends_on:` and record it in
     the dependent task's `# Notes` ("depended on `<slug>/task-007`, completed and
     closed 2026-08-21"). History belongs in prose, where it cannot dangle.
   * **Source task is `cancelled`, or anything other than `done`** → **the human's, and
     you already asked.** The dependent work may no longer be viable, so this is the pre-flight's
     second escalation: act on the answer your brief carries — set the dependent task
     `blocked` with the reason in `# Notes`, or record the explicit replacement
     dependency it names. Never drop it silently, and never decide it yourself.

7. **Remove — or retain — then validate, commit and push.** Unless `--dry-run`, run, for
   each slug in turn,

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/close-project-folder.sh <slug> --apply
   ```

   **When the host refuses that command, hand it to the human.** Only a permission
   denial triggers this — auto mode or a permission rule refused the call, so the
   script never ran; a non-zero exit of the script itself is reported as below. Finish
   steps 3–6 if any is left, write nothing more, and end your report with the command as
   one paste-ready inline-code line, its path absolute (what `${CLAUDE_PLUGIN_ROOT}`
   expands to, never the variable) and single-quoted, since a plugin root can hold a
   space: `'<absolute plugin root>/scripts/close-project-folder.sh' <slug> --apply`.
   Name the bundle root's absolute path as the directory to run it from, and tell the
   human to re-run `/loopd:close-project <slug>` afterwards: that run finds the folder
   gone and finishes this step (validate, commit, `build-awaiting.sh`, snapshot). Add no
   allow rule for the script — a writing script gets none.

   **Do not `git rm` or `rm` the folder by hand.** That one command is the whole
   folder step, and it reads `retain:` from `project.md` to decide which of the two
   outcomes it is. It deletes files, so its scope is fixed in a tested script rather
   than improvised here: without `retain:` it `git rm -r`s the folder and leaves its
   ignored files (a `.env`, `deliverables/local/`) where they are, printing each as a
   `would MOVE` line, so a refused batch restores the project with them; with
   `retain: true` it stamps `deliverable_paths:` into `project.md` (each task's
   `artifacts:`, verified on disk) and prunes only `tmp/`/`temp/`, `.DS_Store` and
   **non-markdown** files under `sources/` — never `deliverables/`, never `tasks/`,
   never `sources/**/*.md`. It also writes the project's stanza into `projects/CLOSED.md`
   — on a retained close too, where a re-close rewrites that one stanza in place only
   when the stamped deliverables changed — which is how a closed project's deliverables
   stay findable. Under `--dry-run`, run it
   **without** `--apply`: it reports the
   exact removal or prune and changes nothing. Keep its `log.md fragment` line for
   step 3's entry.

   **Then validate once, after every slug's folder step and before any commit** —
   validating beforehand cannot see a reference that only dangles once the folder is
   gone, which is the whole failure class step 6 exists to prevent:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/close-batch.sh validate <slug>... -- <dependent task>...
   ```

   It runs `${CLAUDE_PLUGIN_ROOT}/scripts/validate-bundle.sh --against tmp/close-project/pre-run.txt`:
   **no error outside the pre-run set is the gate** — the same comparison for one slug as
   for ten. Refused (exit 1), it names the slug each new error points at and, on a fresh
   run, restores every path it touched with `git restore --staged --worktree`, so no
   project folder stays removed in the index or the working tree; commit nothing, push
   nothing, and report its lines.

   Then commit, one commit per project and one for the shared files:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/close-batch.sh commit <slug>... -- <dependent task>...
   ```

   Each slug gets `${CLAUDE_PLUGIN_ROOT}/scripts/commit-as.sh project-manager "chore: close <slug> project" --stage -- projects/<slug>`
   — that folder only, so `git log -- projects/<slug>/` still finds it — then one
   `kb: closeout <slugs>` commit takes every dirty shared path: `<ledger>`,
   `projects/CLOSED.md`, `objectives/`, `knowledge/`, `.loopd/upstream-proposals.md` and
   the dependents you named. It then moves each committed folder's ignored leftovers to
   `tmp/closed-projects/<slug>/<UTC stamp>/` with `close-project-folder.sh <slug> --stray --apply`
   and prints its `MOVED` lines and count; a refused move is printed and the commit kept —
   report it with the command it names. If commit k fails it stops, names the slugs committed and the
   rest, and nothing is pushed: report it — the re-run marker above finishes the rest.
   **Authored `project-manager`, never `human`**: `human` is the one role
   every guard trusts (it skips the promotion-authority check and the explicit-path requirement), and
   an agent must not commit under it. Step 3's entry still names the human who decided.
   For a **retained** folder, if `git` refuses `projects/<slug>/index.md` because a stale
   `/projects/*/index.md` line is still in this instance's `.gitignore`, force it
   (`git add -f -- projects/<slug>/index.md`) before `commit`, and tell the user to
   re-stamp: an index the tick will never regenerate and git will never carry exists on
   exactly one machine.

   **Then push once** — plain, to the bundle's remote, never forced:

   ```bash
   git push origin HEAD
   ```

   Git refuses a non-fast-forward, and that refusal is the answer: never add `--force`,
   never pull or rebase to get past it — the commits stay local and validated against the
   tree they were made on. Report the refusal and stop. Print each closing commit SHA and
   the `<ledger>` entries. For a removal, remind the user the full record stays
   recoverable via `git log -- projects/<slug>/`; for a retention, that the folder is
   deliberately partial and the log entry says how.

   **Then rebuild the queue — after the folder step, every time:**

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/build-awaiting.sh
   ```

   `AWAITING.md` is derived from the task documents, and the tick rewrites it **only when
   the tick changed something** — so the `🏁 close` row that proposed this very closeout
   stays on the banner through every idle tick that follows, and nothing else ever
   removes it. Measured 2026-10-28: a project closed the evening before was still the
   banner's one item the next morning, and `/loopd:close-project` on it found no folder.
   The script is the one writer of that page (never hand-edit it), it is a no-op where the
   file is absent (the off switch), and the file is gitignored, so it is **not** in the
   commit below.

   **Last, refresh the board's snapshot — after the commit and after the queue rebuild,
   from the bundle root (never under `--dry-run`):**

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/write-snapshot.sh --quiet
   ```

   It copies `AWAITING.md`'s rows, which is why it follows the queue rebuild, and it is
   what takes the closed project off `/pane` without waiting for a tick. It writes nothing
   where `SNAPSHOT.json` is absent (the board's off switch), and a non-zero exit never
   fails the closeout: name it in your report and carry on.

**Report back** — one tight summary: what the cataloguer folded in, the `<ledger>` entries,
the closing commit SHAs, the push, these projects' worktree lines, and anything you skipped. You never
promoted a task and you never merged a pull request; say so if either was ever in
question.

## Notes
- **No archive.** Removal is deliberate, and `git` + the KB already hold the record.
  It used to be justified by tick context too — that argument is spent: both readers of
  the tree stop at a `status: done` project's frontmatter, so a retained folder costs
  one parse. What remains is that a build project's record lives in the product repo's
  history, not here. Recover with
  `git revert <sha>` or `git show <sha>:projects/<slug>/...` if ever needed.
- **The picker is foreground-only** — a background session cannot prompt, so a no-slug
  call there has nothing to ask and stops. With a slug the command runs as it always did.
- This repo commits straight to `main` (see `CLAUDE.md`) — the human gate here is
  *deciding to close*, not a PR.
- No customer PII in the log or any KB doc written during closeout.
