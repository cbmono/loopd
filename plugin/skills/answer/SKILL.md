---
name: answer
disable-model-invocation: true
description: Answer the PM's pending open_questions interactively — gather the unanswered questions (all projects, one project, or one task), ask them one at a time, then record each through answer.sh (clearing them), then acknowledge or overturn each unanswered D<n> decision. Under a mode that delegates answering it stays the owner's override. Given a blocked task, take your one decision and return it to ready. In-session convenience instead of editing each task file by hand.
argument-hint: "[<project-slug> | projects/<slug> | [--shown <hash>] <task path> [Q<n>] <n | more | later | text> | <project.md> D<n> <ok | --text overturn> | <project.md> D<a>-D<b> ok | --batch-file <path> | <blocked task path> [<decision>]]  omit for every project"
allowed-tools: Bash(pwd), Bash(ls:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/decision-stamp.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh status:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/yolo-default.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/task-owner.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/well-specified.sh --info-only:*), Read, Write, Glob, Grep, AskUserQuestion
---

Answer the Project Manager's pending `open_questions` **interactively**, instead of
opening each `taskX.md` and appending ` --- <answer>` by hand.

## Preconditions
Run from a control-panel instance root — confirm `instance.config.json` in the cwd and
`SCHEMA.md` at the resolved schema path (`AB_SCHEMA`; the root on a legacy layout) with exactly
`ls instance.config.json "$(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh AB_SCHEMA)" 2>/dev/null || ls instance.config.json SCHEMA.md`; if it fails, tell the user to `cd` into the instance and stop. (A bundle
carries no `.claude/agents`; the roles ship in the plugin — `SCHEMA.md` → "Which document
wins", row 1.)

## Scope — `$ARGUMENTS`
- **Empty** ⇒ every project: glob `projects/*/tasks/*.md`.
- **A project** — a slug (`checkout-v2`), a `projects/<slug>` path, or a full path to
  a project directory ⇒ only that project's `tasks/*.md`.
- **A task** — a path that resolves to a file under `projects/*/tasks/` ⇒ exactly
  that one file. A `.md` anywhere else is NOT a task and is rejected like a no-match:
  only task documents carry `open_questions`, and the record step must never
  write answers into an arbitrary file.
- Anything that resolves to no project directory and no task file: say what didn't
  match, list the project slugs that exist, and stop — never fall back to all
  projects on a typo, silently widening what gets edited.

## One answer from the arguments — `[--shown <hash>] <task path> [Q<n>] <n | more | later | text>`
When a task path is followed by more words, run exactly
`${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh [--shown <hash>] <task path> [Q<n>] <the rest>` and relay its
output; skip the steps below. It answers `Q<n>`, else the first open question: a bare
integer records that option's **text** from the `### Q<n>` block (`SCHEMA.md` → "Question
details"), `--text <words>` records the words even when they are a number or `more`, and
any other words are the answer. It moves the entry into `answered_questions`, stamped
`by <login>` from `decision-stamp.sh --self`, commits it as you through `commit-as.sh human`, then pushes it through `push-commit.sh` when the clone has
an upstream, and re-renders `AWAITING.md` and `SNAPSHOT.json` (`lib/rerender-awaiting.sh`, best-effort; `AWAITING.md` is left to the tick, in one stderr line, while a tick runs or its lock is stale; at most once per 5 minutes per clone it first reads the in-review PRs from GitHub, which can hold the answer up to about 12 s) so the answered row leaves `/pane` and `/loopd:whats-up` at once. It bakes nothing into the body: the moved line and the `### Q<n>` block are
the record. `more` prints the next stored depth (1, then 2, then 3) and changes no tracked file.
`later` sends `Q<n>` to the end of the pane's inbox (one line in this clone's untracked
`AB_ANSWER_LATER` file) and changes no tracked file either; only a numbered question can wait.
- **Exit 5** — `more` is past the stored depths: answer the question yourself, here, from
  the task document and its sources, one level deeper than depth 3. Write nothing.
- **Exit 1** — relay its one sentence and stop. **Exit 3** — the move was refused,
  nothing written. **Exit 4** — the answer is recorded, but its commit or push failed: relay the line
  and stop; a rebase it did not start is left alone. **Exit 6** — `more` or `later` could not save
  its record: relay the line and stop. Never force-push, never resolve a rebase for the human.
- **Exit 7** — the block changed since it was shown, nothing written: ask it once from the block it
  printed (step 2), recording with that block's `shown:` hash.

## One decision from the arguments — `<project.md> D<n> <ok | --text overturn>`
Run exactly `${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh <project.md> D<n> ok`, or for an overturn
`Write` it to `<bundle root>/tmp/answer.txt` and run `… answer.sh <project.md> D<n> --text-file <that path>`,
and relay its output. It appends ` --- <answer>` and leaves the entry in `decisions:`, where the
next tick folds it (`SCHEMA.md` → `decisions`). **Exit 1** — already answered, not a decision, or
a tick lock exists: relay its sentence, and on a closed tick the `tick-reap.sh` command it prints. **Exit 3** — an ok-like overturn or uncommitted changes
in `project.md`, nothing written. Exit 4 reads as above.

## Several at once — `<project.md> D<a>-D<b> ok` or `--batch-file <path>`
Run exactly `${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh <the arguments>` and relay its output. A range
acknowledges every unanswered decision in it and lists those it skipped as already answered; an
overturn keeps its own call. A batch file holds one `<doc>` TAB `<Q<n>|D<n>>` TAB `<answer>` [TAB `<hash>`] line per
answer (once a row's hash mismatches, each refused row stands alone and the rest are written: exit 7, one `ok`/`mismatch`/`refused` line per row), across task docs and `project.md` files: `ok` acknowledges a `D<n>`, other text overturns it,
and a bare integer is an option of the `### Q<n>` block when it has one. Every entry is checked before
the first write: one refusal writes nothing and names its line (exit 1 or 3, as for one answer), a
batch holding a `D<n>` is refused whole while a tick lock exists, and the rest is one commit and one push.
A typed reply line (`ok 3; prom 7`) goes to `reply.sh` from the main thread, never from this skill;
`--batch-file` stays the way to record many answers here.

## A blocked task — `<task path> [<decision>]`
When the task's `status:` is `blocked` and no `Q<n>` was given, `answer.sh` hands it to
`unblock.sh`. Run `${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh <task path>` first and relay
its `last_blocker` and escalation note — in the session, never the pane. **Exit 1** — the task
still has open questions, named in its one sentence: ask those through the steps below and stop;
it is unblocked only once they are gone (`answer.sh --first <task path> <answer>` answers the first,
numbered or not). `more`, `later` or a bare number is refused as a decision; pass it with `--text`. With no decision in the arguments, ask for exactly one
with `AskUserQuestion` — what the next agent should do differently, in a line. Then run
`${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh <task path> --text <the decision>`: one `# Notes`
line `- <ISO 8601> by <login>: unblocked — <decision>`, the stall counter reset, `status: ready`,
committed as you. Exit 3 and 4 read as above. It never dispatches: the next tick does.

## Steps
0. **Not during a tick.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh status --instance .`
   (`answer.sh`'s rule, `lib/tick-running.sh`). Exit 0: go on. Exit 5, a closed tick awaiting the
   reaper: say "The last tick closed, but its lock is not reaped yet; reap it, then retry
   /loopd:answer.", print its `Reap it with:` command, and stop. Any other exit: say "A tick is
   running; retry /loopd:answer after it." and stop.
1. **Gather.** Within the scope above, collect every task with a non-empty
   `open_questions` list. For each entry (numbered `Q1:`, `Q2:`, …) record the task path
   + question text. **Every** entry, the ones the installed mode would take
   included: you were asked, so the seed's leave-it-to-the-tick exception does not apply.
   For each entry, whatever its prefix, run `${CLAUDE_PLUGIN_ROOT}/scripts/yolo-default.sh <task path> "<entry>"`
   and note whether it printed `auto` or `escalate no-tick-lock` (delegated).
2. **Ask.** Present them with `AskUserQuestion`, one question per call, in task order so
   the context is clear. **Just before each `Q<n>`, run `answer.sh --show <task path> Q<n>`**
   and take its text, recommendation and options from that output, never step 1's read; keep its
   `shown:` hash. **Show each question's recommendation
   beside it** — the `Recommendation:` line of its `### Q<n>` block (`none — <why>` included), or `no
   recommendation` when the block has none — and offer the block's `Options:` in order, option 1 first and
   labelled `(Recommended)`: picking it takes the recommendation, as `answer.sh … 1` does.
   With no block, propose plausible answers as options where you can; otherwise take free-form. When several options could
   jointly apply, mark that question `multiSelect` so more than one can be picked —
   selections are then recorded as ONE answer (step 3). A **delegated** entry gets one more
   option, last: `leave it to the loop` — it records nothing, and the entry stays open for the
   next tick's `yolo-default.sh`. Any other question skipped is recorded nothing and named in
   the report.
3. **Record.** One `answer.sh` call per answer, in the order asked — **never edit the task
   doc yourself** (no `Edit`, perl or sed):
   - a picked option `k` of the stored `### Q<n>` block: `${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh --shown <hash> <task path> Q<n> <k>`
     (every `Q<n>` record passes `--shown <hash>` first; **exit 7**: re-ask it once from the printed block, then stop);
   - free text, an option you proposed (no stored block), or a `multiSelect` answer joined
     into one line (the picked options' texts, `; `-separated): `Write` it to `<bundle root>/tmp/answer.txt` (gitignored), then
     `… answer.sh --shown <hash> <task path> Q<n> --text-file <that path>` — never as an argument;
   - an unlabelled entry: `answer.sh --first <task path> …` only while it is the task's first
     open entry; otherwise record nothing and name it in the report, to be asked by name.
   `answer.sh` stamps the moved line `by <login>`, commits it as you and pushes; it bakes
   nothing into the body — the next tick re-bakes it into the criteria (`refine owed`).
   **A delegated entry the tick took while you asked** (exit 1, not open): find its line in
   the task's `answered_questions` ending ` --- yolo default: D<n>` and send the answer to that
   `D<n>` (step 4's commands): `ok` when it matches the recommendation, else an overturn.
   **Any other non-zero exit at answer k of N stops here**: report which answers were recorded
   (exit 4: answer k is recorded; relay its line, which says whether the commit or only the push failed) and which were not, and leave the rest
   for a re-ask. Never retry, never edit the doc by hand.
4. **Decisions.** Then list every unanswered `D<n>` in scope: the entries of each in-scope
   `project.md`'s `decisions:` with no text after a final ` --- ` — with a task scope only those
   naming that task's id, with a project or no scope all of them — and only projects for which
   `${CLAUDE_PLUGIN_ROOT}/scripts/task-owner.sh <project.md>` exits 0 (this clone's owner's)
   and `${CLAUDE_PLUGIN_ROOT}/scripts/well-specified.sh --info-only <project.md>` does not
   (under `yolo` with `yoloKeepGuards` empty a `D<n>` is information, asked only when named:
   `<project.md> D<n> <ok | --text overturn>` above). `D<n>: yolo default (…)` entries first.
   Ask each with `AskUserQuestion`: `ok` (Recommended) and `overturn`, taking the overturn's text as free text. A `yolo default (<task>)` entry
   whose concern (the text before ` → `) that task's `answered_questions` already holds
   `by <login>` is flagged as stale and offers `overturn` first. Record each with
   `${CLAUDE_PLUGIN_ROOT}/scripts/answer.sh <project.md> D<n> ok`, or the overturn written
   to `<bundle root>/tmp/answer.txt` and `… answer.sh <project.md> D<n> --text-file <that path>`
   — never by hand. The entry stays in `decisions:`; the next tick folds it. Exits read as step 3.
5. **Report** which tasks became clean (empty `open_questions`). Under `gated` they're
   now promotable by the human; under `yolo` (`AUTONOMY.md`), a later `/loopd:dispatch` tick re-bakes
   the answers and marks a clean **build** task's promote row `yolo-clean` — the human still promotes it. This command
   **only answers questions** — it never promotes,
   dispatches, or merges.
   Name every question left to the loop and every decision acknowledged or overturned.

## Notes
- **Foreground/interactive only** — a background `/loopd:dispatch` tick can't prompt you; it
  parks questions on the 🔴 board, and you clear them here (or with `answer.sh` in a terminal).
- Every answer is committed and pushed by `answer.sh` as you give it; there is nothing left
  to commit.
- No customer PII in answers written to task docs — and note `answered_questions`
  **keeps them for the life of the repo**, so an answer you would not commit is an
  answer to give in person instead.
