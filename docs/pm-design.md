# The PM loop — the reasoning behind the steps

`plugin/skills/dispatch/SKILL.md` (the launcher) and
`plugin/agents/project-manager.md` (the tick) carry the **steps**; this file
carries the **why** — the incidents, measurements and rejected alternatives each rule
came from. It was split out on 2026-09-01 because the two step files had grown to
64 KB and 35 KB, and every tick paid for all of it: an agent ingests its own definition
before it reads any state, and the rationale changed what an editor should do, never
what a tick should do. Per the repo's rule ("the story lives in `docs/` in exactly one
place"), the whys were relocated intact, not shortened. Section anchors are stable —
the step files cite them, and they kept citing them across the plugin replatform, which
moved both step files out of a stamped `symlink/.claude/` and into `plugin/`.

---

## The launcher

<a id="launcher-shape"></a>
### Why this shape, and not `/goal` (v2 audit, 2026-08)

The looping **mechanism is already first-party**: a session cron job (`CronCreate`) is
the same primitive `/loop [interval]` uses, and `ScheduleWakeup` the one its dynamic mode
uses. The command is a policy layer over them — the serial guarantee, the instance-root
preconditions, the in-flight check, and what a tick may do — not a hand-rolled loop
engine. Since 2026-10-28 the skill creates that job itself on a bare `/loopd:dispatch`
(one per session, never two), so the human types one command and no `/loop` prefix; a
human's `/loop 10m /loopd:dispatch` is the same job and is honoured, not duplicated.

`/goal` was considered and does **not** fit. It terminates on a condition, while this
loop runs until a human stops it; its evaluator judges only what is in the transcript
and **calls no tools**, so it cannot see whether a PR merged; and it defers evaluation
while background work runs, which is the normal state of a tick that has dispatched
role agents. Wrong shape on all three counts — so the mechanism stays as it is.

<a id="launcher-serial"></a>
### Why serial (do not revert to a fixed interval)

A LIVE tick can take a long time because it dispatches real role agents that
build/test/push, and those agents may share **one clone + one package store**. Before
`.tick-lock` existed, a fixed-interval loop shorter than a tick (e.g. a naive `/loop 15m`)
made ticks **overlap** → concurrent PMs double-dispatch the same task (two PRs for one
slice) and a sibling's package install corrupts an in-flight worktree. So the loop is gated
on **completion**.

**That is no longer an argument against a clock, and the distinction matters because
a clock is now the documented cadence — the session cron a bare `/loopd:dispatch`
creates** (`docs/operations.md` →
"Running the loop on a cadence"). A clock is allowed to *ask*; it is not allowed to
*overlap*. The firing that lands mid-tick is refused by `acquire` before anything is
spawned — one line, exit 1, `--as loop` — so the interval decides how often the loop
**looks**, and the lock decides whether it may **dispatch**. What is still forbidden is
the thing that was always forbidden: dispatching a second tick while one is in flight.

**The guarantee is backed by a lock file, not by a session's memory.** The "one tick at
a time" serialization lives in the session's wakeup chain — and a session's memory of
"I dispatched" does not survive a compaction, a `--resume`, or a human asking "what's
next?". Measured 2026-08-29: two ticks ran concurrently for about 34 minutes for
exactly that reason, doing the same refinement work twice. So step 1 takes `.tick-lock`
immediately before it dispatches, and a second session running `/loopd:dispatch`
against the
same working tree is refused rather than overlapping. The lock catches the mistake; it
does not make two loops a good idea.

**The tick takes it too, because a resume never passes through the launcher.** Waking a
completed tick directly runs no `acquire` at all, so nothing is written and a dispatch
seconds later correctly reports the lock free — measured 2026-08-30, an hour after the
lock merged: a resumed tick and a dispatched tick ran at once, and the human spotted it
before the machinery did. So the tick runs the same acquire in its own Step 0.5
(`--as tick`). That does not move the lock out of the launcher: the launcher's acquire
is still the only one that happens *before* a dispatch exists, and moving it into the
tick alone would re-open the window this closes. Nor does a tick refuse the lock taken
for it — an unclaimed lock is precisely the dispatch it is. Its **own claim** on that
lock is the harder half: since 2026-08-30 the claim records *whose* it is rather than
merely that it exists, because before that a dispatched tick duly stood down on its own
claim and dispatched nothing. Nothing the tick can *read* proves that identity —
`CLAUDE_CODE_SESSION_ID` names the **session**, so every tick one loop session starts
carries the same one — so since 2026-09-06 the launcher **declares** it: one minted
literal per tick, recorded in `.tick-lock` and handed to the tick, which passes it back.
Without a declared id the derived tier still answers and a merely-matching one is exit
**2**, the human's.

**And a tick that finds NO lock is refused (exit 4), not allowed to take one.** No lock
means nobody dispatched it, because the launcher takes one in the same breath as the
spawn — so it was resumed, and a tick is never resumed, without exception. Until
2026-08-30 that tick took a lock of its own and ran, and the next genuine dispatch
stood down instead: exactly one tick ran and it was the wrong one, re-entering a loop
whose state had moved on. Only the tick half of the resume rule has a mechanism, and
this is that mechanism; the rest is a convention nothing can check, because nothing can
see the intent behind a message.

**It is a PER-CLONE lock and it is not a cross-machine one.** `.tick-lock` is a single
gitignored file in a single working tree, so it says nothing about the other human's
clone of a shared bundle — and it must not be read as if it did. What stops two clones
dispatching the same TASK is `scripts/task-owner.sh`, never this file. The lock also
bounds PM ticks only: `maxAgentsInFlight` is the other concurrency limit, untouched, so
a held lock never blocks the role agents a tick dispatches.

**A bundle shared by two humans is different, and is supported.** Each human has their
own clone on their own machine, with their own `reposRoot` and `worktreeRoot`, so two
of the three failure modes cannot arise: there is no shared package store and no shared
working tree. The third — double-dispatch — is what `owner` prevents, since each loop
dispatches only its own human's tasks. What remains is racing pushes to the bundle's
`main`, which is an ordinary git conflict on ordinary git files, not corruption: pull
before you push, which the tick does itself (its steps 0 and 8).

**Diagnosing a suspected overlap: suspect your own second tick first.** Interleaved
writers on one control panel read like another session in the bundle, and usually
aren't — a tick dispatched after misreading step 2's signal produces the same symptoms
from inside one session. Two things that look like evidence and are not: **author
names** (`commit-as.sh` sets the role per commit, so one process batching commits
leaves three roles at the same second), and a **tick's own account of a collision it is
part of** — check `git reflog show main`, which is per-clone and therefore answers
whether `main` actually moved backwards, before reporting corruption.

<a id="launcher-reads-nothing"></a>
### The launcher reads nothing else — the argument

**`instance.config.json` is not an exception, and an earlier draft implied it was.**
That draft kept a precondition telling the launcher to read `reposRoot` and `org` —
values the launcher never uses. The TICK uses them, and the tick reads the config
itself. A precondition the tool contract forbids is worse than a missing one: it reads
as licence to widen `allowed-tools`, which is the whole thing the trim exists to
prevent.

Two reasons, and the second is the one that matters. The human ran a command, not a
briefing, so nothing should scroll before "tick dispatched". And every byte read in the
launcher lands in the **main session's** context — the one context the loop has to
survive on for hours across many ticks — while the tick is a backgrounded agent with
its own context, where a full state read is free and is discarded when it ends. The
launcher's answer is thrown away the moment it dispatches either way, so a state read
there buys nothing and is paid for twice.

**This is not "print less".** Collapsing, quieting or redirecting the output would keep
every token and lose the trail. The work does not belong in the launcher at all.

**Why the tick-lock exception is not a precedent.** It earns the carve-out on the
section's own argument rather than in spite of it: the cost that matters is what lands
in the main session's context, and on the normal path `acquire` lands **nothing** — it
prints not one byte when it takes the lock, and speaks only when it refuses, which is
the one case worth the tokens. Two things make it different from every forbidden
reader: it is a **write** the launcher is the only one able to make (only the launcher
knows "I am dispatching right now" — the tick learns it seconds later, which is the
window that let two ticks overlap), and it returns an exit code rather than content.
Nor did `allowed-tools` grow a reader: it grew by exactly
`Bash(scripts/tick-lock.sh:*)`, one script that touches one gitignored file.

**The other three entries, and why the list closes over a category.** Precondition 1 never
hardcodes a path and never probes `.claude/agents`: the role agents ship in the plugin, so a
bundle has none. The cron step reads and writes the **scheduler**, never this bundle's
state, so it is inside the category rather than an exception to it. The reaper is the one
entry added since, by decision (dispatcher-in-code D1) and not by analogy: a detached tick
notifies nobody, so "has it finished?" moved into one script. What stood here before was an
enumeration of forbidden sources that said it was closed, and it was, and it rotted anyway
the day the expensive reads were a category it had never named — so a further entry is the
regression, not an exception, and the launcher's harness counts the operations.

**The launcher may not clear a caveat it did not raise.** A task's `open_caveats:` comes out
only on evidence about this bundle's state, which is exactly what the category puts out of
the launcher's reach; the tick or subagent that raised it clears it.

**And what the four establish is bounded.** `CONVENTIONS.md` → "A read that could not have
established the answer returns UNKNOWN" is a launcher rule first: the four failures it
records were all made in this context, from reads that returned something. A cwd probe and
an exit code answer their own two questions and nothing about a rollout, a check run, a
region or a workflow.

<a id="launcher-no-publish"></a>
### Why there is no publish grant, and no publish step

`allowed-tools` used to carry one more grant: the publishing tool, added so a tick
could push the board to a hosted page, plus a **step 2c** that finished the job
whenever the tick could not. The grant and the step are both deleted, and the reason is
worth keeping, because it is not "we simplified".

Publishing was **account-scoped**. Exactly one account could ever update a given page,
no share level granted a second human write access, and the page vanished from under
its own owner the moment they switched Claude accounts — which is what actually
happened. So the mechanism could not deliver the one thing it existed for, and a grant
that buys a step that cannot work is a widened tool contract bought for nothing.

The board is now a local file, rendered by the tick with `scripts/build-board.sh
--standalone` into the gitignored `.board-live/board.html` — surfaced with the tick's
report and printed again at every session start by `session-banner.sh`. Rendering needs
`Bash`, which the tick already holds and the launcher deliberately does not, so there
is nothing left for the launcher to do about the board at all: no grant, no step, and
no page body landing in the main session's context. A headless `claude -p` session holds no
artifact tool at all either — measured 2026-09-05 on Claude Code 2.1.261, inventory and tool
search both — so the tick prints `run /loopd:board publish to refresh` and stops there.

<a id="launcher-step-1"></a>
### Step 1 — why the acquire closes a window the tick's own check cannot

The tick's own ledger check (`project-manager.md` Step 0.5) runs *inside* the tick,
after Step 0's `git pull` and its re-derivation, so between the launcher's dispatch and
the tick's ledger entry there is a window of seconds to minutes in which the ledger
truthfully reports nothing running. A second tick dispatched anywhere in that window is
exactly the 34-minute overlap of 2026-08-29. `acquire` closes it by creating the file
with `O_EXCL`, so there is no read-then-write for anything to interleave with.

**The release discipline**: since tick-as-bg-session/task-002 the tick is a detached
`claude --bg` session, so no notification exists, and the one release signal is a
**committed** ledger close for the lock's minted id, read by `scripts/tick-reap.sh` at
the next fire's reap. A notification was never a sound one anyway — the agent resumes
and the same task-id notifies again (2026-09-09: a mid-flight notification released a
live tick's lock and two ticks overlapped for 26 minutes). A session state alone is not
one either: `blocked` is a finished turn or a live prompt, and `done` with the entry open
is a death. Releasing on anything weaker hands the next tick a dispatch the running one
has not finished. So `/loopd:dispatch stop` releases nothing: a live sibling's lock is never
that session's to delete, and a tick that dies meanwhile is closed as dead by the next reap.

<a id="launcher-reaper"></a>
### Step 0 — the reaper, and why it is the one reader added

Measured in tick-as-bg-session/task-001: an `Agent`-tool tick drew four `agent_summary`
side-queries in a two-minute busy tick, each re-reading its whole transcript — 14.3% of
the tick's input tokens — and its result landed in the human's session. A detached
session draws neither, but it also notifies nobody, so "has it finished?" had to be asked
from the launcher. That question is answered by one script over the one tick the lock
records (its `session:` and minted `claimant:`), never by the launcher reading the
ledger, `AWAITING.md` or the transcript itself. The decisions it carries:

| Ledger, for the minted id | Session | Reaper |
|---|---|---|
| close committed | not `working`, no live child | release; print the close line, Needs-you, `COST:` (`--quiet`: one line, Needs-you only when changed) |
| close committed | `blocked` or `status: idle`, a live child | hold, still finishing — a stop would kill the child — until `closeLingerMinutes` |
| close committed | `working`, turn running | hold — the tick is still pushing and rendering — until `closeLingerMinutes` |
| close committed `closeLingerMinutes` (absent ⇒ 10) ago | any | a `not run` receipt per listed critique, release, `claude stop` it and its children; `dispatch-pass.sh` then runs `tick-end.sh record` |
| close committed | `working`, `status: idle` | `claude stop` it, then release — the turn is over |
| open, or none | `working`, turn running | hold; the fire is dropped, never queued |
| open | `working`, `status: idle` | hold — a full walk may be waiting on background work |
| none, the id nowhere in the ledger, past 120s | `working`, `status: idle` | `claude stop` it, append the `ended with no ledger entry` close, then release |
| open, or none | `blocked`, `waitingFor` set | `BLOCKED`, lock kept — a prompt is a prompt, child or not |
| open, or none | `blocked`, a live child | hold, exit 1 — the turn ended while its forks run |
| open, or none | `blocked`, nothing in flight | `BLOCKED`, lock kept — neither idle nor done |
| open, or none | `blocked`, job record unreadable | hold until the tick's budget, then `BLOCKED` |
| open | ended or gone | write the `close: dead …` line beside it, then release |
| none | ended or gone | append a `close: … ended with no ledger entry` line, then release |
| any | unreadable | `UNKNOWN`, lock kept |

**What a reap prints on exit 0.** In full: the tick's close line, `Needs you:` from
`AWAITING.md`, a `COST:` line, with any `autonomy downgraded: …` lines between `reaped:` and
the close line. Under `--quiet` (the cron form): one `reaped: <id> · idle|full · COST: …` line
(`dead` or `ended` after the verdict when the reaper closed the tick; `facts: …`, the close
line's `tick-outcome.sh` counts, before `COST:` when the close carries them), then the
`autonomy downgraded: …` lines only when that set differs from the last reap's, then
`Needs you:` only when its rows differ from the last block printed — the full close line
stays in the ledger.

**A `working` session can be finished.** A `claude --bg` session does not exit after its
turn; the daemon retires it after about 60 minutes idle, and its row reads `state: working`,
`status: idle` that whole time. Measured 2026-10-31: a tick that committed its close at
18:34 held the lock for three fires (40 minutes) until it was stopped by hand. So a
committed close plus `status: idle` is stopped and reaped; an open entry never is, whatever
the status, because only a committed close says the tick's writes landed.

**A `blocked` tick can still be working.** Measured 2026-11-16 (CLI 2.1.325): a tick whose
turn ended on an API error read `blocked` while its two forks ran, and the reaper advised
`claude stop`. `claude agents --json` carries no child field, so the live-child signal is
the session's job record (`jobs/<id>/state.json`), whose `inFlight.tasks` counts forks,
`Agent` children and background shells. BLOCKED is printed only when that one read says
`blocked` with nothing in flight; when it cannot be read, the hold is bounded by the same
budget `--wait` uses (`roleMinutes project-manager`, else `maxAgentMinutes`, else 45).

**A committed close is held for at most `closeLingerMinutes` (absent ⇒ 10).** Measured on a
shared bundle, 2026-12-07/09: closed ticks held the lock 20 and 74 minutes past their close
commit, every fire printing `closed its entry and is still finishing`, on a turn not yet idle
or a live `Agent` child (the `ms=10984603` tick ran 3 hours before its close and 8 minutes
after it). The clock is the committer date of the commit that adds the close line (the line
itself carries the open time). At the bound the reaper writes `not run (stopped at the
closeLingerMinutes bound)` on each critique `.loopd/.tick-start/critiques` lists with no
`advisor_notes` entry since the spawn, so the one-retry rule caps the relaunches, then
releases and stops the session with its children. Its `reaped:` line says `bound`, and
`dispatch-pass.sh` runs `tick-end.sh record` under the lock it acquires next, so the check can
read `IDLE`. The reaper does not record itself: a gate script runs it to free a closed tick's
lock, and a gate script reaches no core file (`tests/core.test.sh`). A close that is committed and not pushed is
released the same way, and every release prints `unpushed:` while HEAD is ahead of its
upstream. Before the bound the held line names the minutes left.

The dead tick's close is written by the launcher's script and not by a hook in the tick,
because a killed session runs no hook. `once` and `dry-run` wait through the same
script (`--wait`), bounded by the tick's wall-clock budget, so a human who typed them
still gets the result — from the ledger and `AWAITING.md`, never the transcript.

<a id="launcher-step-2"></a>
### Step 2 — after a compaction

The loop is long-lived and its context gets summarised; the in-flight set is answered
from session history, which is exactly what compaction discards. That is what
`.tick-lock` is for. Re-deriving the in-flight set from disk is one of the tick's
opening steps — the `.loopd/log.md` tick ledger (whose open-with-no-close entry is the
only thing on disk that distinguishes "dispatched, waiting" from "never ran"), then the
task documents' own `status:`, then `git log` / `gh pr list`, each outranking anything
anyone remembers. A tick that finds an open entry reports it and holds rather than
re-dispatching, so the failure this protects against — re-dispatching a task sequence
that already finished, the most expensive failure observed in loops of this shape — is
caught one context deeper, where the read is free.

<a id="launcher-advisor"></a>
### Step 2b (retired) — why the advisor's asymmetry mattered

**Retired 2026-10-08.** The `advisor` was a read-only observer dispatched once per tick,
opt-in via `roles` + `roleTiers.advisor`. Measured 2026-10-07: enabled in none of the three
real bundles, four `advisor:` log lines in one of them from an earlier configuration and
none acted on. It failed the "name the architectural reason for this agent" test — same
inputs as the project-manager, read-only, adjudicated by the PM: a second opinion from the
same context. `plugin/agents/advisor.md` and the launcher's step 2b are gone; a bundle that
still names `advisor` in `roles` or `roleTiers` is reported by `/loopd:welcome check`, never
errored; `advisor_notes` and the `advisor:` prefix stay, because the `plan-architect`
approach critique (step 2) writes them too. The reasoning below is kept as recorded, because
it governs the shape of any future observer of this kind.

The owner is one person and the loop parallelises across tasks, so a mechanism that
routes every concern to a human makes the human the bottleneck and the advisor a net
loss. Escalating is the exception the adjudicator must justify to itself, not the
default.

Two consequences worth being explicit about, because the shape is easy to get
backwards. **A cheap model never steers an expensive one**: the advisor has no channel
to `software-engineer` or anyone else, so nothing it says can redirect work in flight —
its only possible outcome is a question a human answers. And **the filter is a deep
model reviewing a light one**, not the reverse, so a false positive costs one cheap
dispatch and none of the human's attention. An observer that can stall the loop is
worse than no observer, which is why an advisor error is ignored and the loop
continues.

<a id="launcher-noop"></a>
### Step 3 — why a render never flips `noop`

The snapshot and the page are derived from documents that did not move, so a tick whose
only act was re-rendering them still reports `noop: true`. Every tick refreshes the
board, so counting it would pin `noop` to `false` forever, retire the streak line, and
hand the human back the scrolling idle loop the streak exists to prevent — consecutive
`noop: true` ticks collapse into one streak line in the terminal, which is the whole
difference between a loop you leave running and one you turn off because it scrolls.

`reason` is one specific sentence about what this tick is waiting on ("holding for
qa-reviewer on #214"), not "waiting".

---

## The tick

<a id="preamble"></a>
### Before Step 0 — the preamble, the gates and the step-file router

Relocated from the prompt on 2026-11-08 (leaner-prompts/task-003): every rule below is
still in `project-manager.md`; these are the reasons that travelled with it.

- **UNKNOWN.** A status you write from a read that could not have answered is the same
  defect one document further on.
- **Instance config.** `org` and `reposRoot` differ per instance. The per-machine override
  set is listed in `SCHEMA.md` alone — don't infer it from anywhere else.
- **Shared instance.** This bundle may be shared by more than one human, each running
  their own loop against their own clone. With no owner key set the single-human case is
  unchanged. Ownership gates step 3, and makes another human's project read-only for the
  whole tick (gate 3): two clones refining, folding and reflecting one project in the same
  window conflicted on every pull (shared-bundle-two-clone-defects, task-004 and task-008).
- **The autonomy resolver.** It resolves the **bundle root first** (a v1-era bundle's own
  file always wins), else an installed **companion plugin** — today `loopd-yolo@loopd`,
  which is the only thing that ships one.
- **Gate 3.** On a single-human instance every task clears and this gate is invisible. It
  is in the core rather than in step 3 for the reason the two above are: a tick that read
  no step file still cannot cross it. `project-paused.sh` has the same disposition.
- **One command per call.** Each of `AB=`, `$(…)`, `~` or a trailing `; echo "EXIT=$?"`
  re-prompts the human on every call.
- **The step-file router.** This prompt is re-sent every tick, and a step nobody is going
  to run is a step nobody should pay to read. The `steps:` line is derived from the same
  walk that prints the enumeration — an unrefined draft (a `refine owed` line), a refined
  draft step 2 still owes (critique, fact check, design.md), or a ` --- `-answered entry
  (on a draft, a `fold owed` line) names step 2, a
  `ready` task `dispatchable-ready.sh` clears (or one held only by `dispatch refused:` or
  answered questions) names step 3, an in-flight task whose PR, session or wait moved since
  the record — or whose session needs action, or an answered hand-off no tagged note
  delivered (a `resume owed` line, folded or not) — names step 4, and so on. The digest fails toward the behaviour that was
  always correct: a tick that skipped a step on a refusal would skip it silently. Step 7
  is never named because whether the knowledge base is owed a pass is not on disk before
  the tick runs — it is known from step 5 having reflected a merge or moved a task to
  `done`, or from `kb-sweep-due.sh` / `papercuts.sh` saying DUE. An IDLE tick skips steps
  1-7 outright, so it never reaches the digest that would name one.

<a id="step-0"></a>
### Step 0 — sync first; a dirty tree waits for the lock; never `--autostash`; conflicts stop the tick

**Steps 0 to 0.9 run as one script, `tick-begin.sh`, and step 8's close, commit and sync as
`tick-end.sh close`** (loopd-orchestration-cost-and-consistency/task-006): the order lived only
in prose and a full tick spent turns re-deriving it. The rules below are what those scripts do;
the prompt keeps the meaning of each exit. Under DRY RUN both open, close and commit the entry
and neither pushes nor records the fingerprint.

**Both halves of the dirty-tree rule are load-bearing, and both were wrong in the first
version of the step.**

*Untracked files are excluded* because they never obstruct a rebase, and an in-progress
project folder or a fresh `sources/` drop would otherwise stop every tick.

*A dirty tree must not stop the tick* because **it is the normal state here, not an
anomaly**: concurrent agents share this one working tree — the reason `commit-as.sh`
demands explicit paths — so a sibling mid-write is routine. Measured on a live shared
instance: `log.md` and a `project.md` were both modified at tick boundary while a
sibling was working. A step that halted on that would halt the loop most of the time.

*And `--autostash` is banned* as the alternative, because it does not fail loudly: when
the rebase succeeds but re-applying the stash conflicts, `git pull --rebase
--autostash` **exits 0** with `HEAD` already moved and the tree left `UU`-conflicted,
and `git rebase --abort` then fails with *fatal: no rebase in progress*. A tick
trusting that exit code parses task documents full of conflict markers and acts on
them.

*What a dirty tree gets instead* (shared-bundle-two-clone-defects/task-002) is
`ledger-fold.sh pull --stash`, because a deferred pull that never ran let one clone drift
25 commits ahead and 19 behind. It refuses before stashing when a dirty path also changed
upstream, creates the entry with `git stash create` and `git stash store`, pulls, and
applies the entry by SHA with `--index` from an EXIT trap, under a lock in the git
directory. A restore that would touch a path the pulled commits changed is not applied:
the entry stays, the tree stays clean, the exit is 5 and the next `tick-begin.sh` names
the entry. `tick-begin.sh` runs it only once it holds the tick lock, so a fire that finds
the lock held never touches the tree. `push-commit.sh` runs it only when no tick is live
(a stale lock or a closed tick awaiting the reaper counts as none); under a live tick it
leaves a dirty tree alone and exits 4, and that tick's `tick-end.sh close` pushes the commit.

**Why the pull runs before Step 0.5 and not after it.** Step 0.5 re-derives the
in-flight set *from disk*, and on a bundle shared by two humans the disk is a stale
mirror until you fetch: a task the other human promoted, answered, or finished is
simply not there yet. Re-deriving first and pulling later would have the tick act on
last hour's world and then discover it.

**Why a conflict stops the tick outright.** Conflicted task documents are contested
state between two humans, and a tick that guesses at a resolution writes a status
nobody chose. Reporting a blocked tick costs one tick; a silently mis-resolved
`status:` costs the trust in every status after it. **The one exception** is a
modify/delete on `.loopd/log.md` and nothing else — one clone's `/loopd:init` split the
flat ledger into monthly shards while another clone appended to it. That is not contested
state: the appended lines are history with a timestamp, and their shard is not in doubt.
`ledger-fold.sh pull` takes the lines in the modified side that the base lacks, appends each
to its month's shard, keeps the flat file deleted and continues the rebase; any other
conflicted path aborts its rebase and the tick stops as before
(bound-loopd-dir-growth/task-004). The `never git clean / never delete
the untracked file` rule exists because on a control panel that file is usually a
sibling agent's half-written project folder, and deleting it destroys work no commit
holds.

**Moved out of the prompt (2026-11-08).** A tick can start on a tree someone else left
mid-conflict (`UU`, `AA`, any `U` line) or mid-rebase. Deferring that as dirt carries an
unmerged index into Step 0.9's ledger append and Step 2's task edits, which the conflict
rule forbids and never reaches on that branch — hence "read the first status for CONFLICT
before you read it for DIRT".

<a id="step-0-5"></a>
### Step 0.5 — the lock, the identity, and the ledger

**Why the tick runs the acquire too, and not only the launcher.** The launcher takes
the lock immediately before it dispatches, which is the only moment anybody knows "I am
dispatching right now" — that window stays the launcher's. But a resume never passes
through the launcher at all: a SendMessage wakes a completed tick directly, so no
acquire runs, nothing is written, and a genuine dispatch seconds later correctly
reports the lock free — because it is. Measured 2026-08-30, an hour after the lock
merged: a resumed tick and a dispatched tick ran at once and the human spotted it
before the machinery did. Whatever makes a tick run must pass the gate, so the tick
runs it too. That the lock is already held by the launcher that spawned the tick is not
a conflict and the script does not treat it as one — an unclaimed lock is precisely the
dispatch it is.

**Why "run it ONCE and never guess".** Until 2026-08-30 the claim recorded only *that*
a tick had claimed, so a second acquire inside one tick — a retry, a re-run of the
step, a resume — read as a different tick, and the tick stood down on its own claim,
dispatching nothing. The claim now records **whose** it is and **where that identity
came from**, and the honest answer under this runtime is often "I cannot tell":
`CLAUDE_CODE_SESSION_ID` is one value per **session**, so every tick one loop session
starts carries it and a match proves nothing. That case is exit 2, not a re-entry and
not an accusation — it is handed to the human.

**Why a tick never takes a lock of its own.** Until 2026-08-30 a tick that found no
lock created one and carried on; the resumed tick then ran and the next genuine
dispatch stood down instead. Exactly one tick ran, and it was the wrong one. A tick is
now the one thing that is never resumed — no exception, no "unless" — and the absence
of a lock is the evidence, because the only thing that takes one before a tick exists
is the launcher.

**Why the ledger entry opens first, not as part of curation.** A tick that dies
mid-flight — compaction, a crash, a killed session — otherwise leaves *no* record that
it ever dispatched, and the next tick cannot tell "dispatched, waiting for a
notification" from "never ran". An `open:` line whose timestamp carries no `close:` line
beside it is exactly that missing signal.

**What the open entry proves, precisely.** It proves a tick started and did not finish.
It does **not** prove the agents it dispatched are still alive — nothing on disk can,
which is why `/loopd:dispatch`'s reaper releases only on a committed `close:` for the
tick's minted id, and closes a dead tick's entry itself. Orient-then-report-then-hold is what turns "there is an open entry" into "these
three tasks claim in-flight, none has a worktree on disk, one has an open PR" — the
difference between a report a human can act on and one that only says something is
wrong. A stale open entry adopted silently miscounts the `maxAgentsInFlight` cap in
both directions. `status: in-progress` on a task is task-scoped and answers a different
question — whether that task was handed out — not whether a tick is done.

**Moved out of the prompt (2026-11-08).**
- Exit 0 with a preceding `re-entered:` line means a second acquire in this tick. Exit 1:
  read the claim as somebody else's. Exit 2: the script printed everything the decision
  needs. A missing script is likely an instance stamped before the lock shipped.
- The id is the brief's because the launcher minted it, took the lock with it and
  recorded it in `.tick-lock`. With no id the fallback is the session's id, which is one
  per *session* and not per tick, so a match there proves nothing and is exit 2, the
  human's. Passed back verbatim, the brief's id is what makes a second acquire in one tick
  a proved re-entry (exit 0). `adopted:` names the launcher's dispatch lock, which its
  reaper releases once the tick's close line is committed.
- The ledger's `open:` and `close:` lines sit as a PAIR, and the open half is never
  rewritten. Re-dispatching a finished task sequence costs a full set of agent runs and
  opens duplicate PRs. The launcher's allowlist of four holds a cwd probe, the tick lock,
  the reaper (`tick-reap.sh`, which reads only the tick it spawned) and a cron step that
  reads and writes the scheduler and not this bundle; everything else is the tick's by
  category.
- Conclusions: "the rollout fixed it" is read from disk like a `status:`. A caveat goes in
  `open_caveats:` rather than being argued in a report nobody re-reads. It is not a
  promotion gate.
- The ledger entry opens at Step 0.9, not here, because an entry written first forces the
  `DELTA` answer the probe exists to give, and the idle fast-path never once runs.

<a id="step-0-9"></a>
### Step 0.9 — why an idle tick may skip, and why the probe can never lie it idle

Measured on a live instance (2026-08-27): three CONSECUTIVE zero-delta ticks each did
the full walk — every task file read, every open PR re-fetched and re-verified at head,
the worktree report, the queue rewrite — on the dearest model tier, to conclude
"nothing changed", and each wrote a ~2.5 KB ledger close saying so. The comparison that
proves "nothing changed" needs no model: it is a fingerprint a shell can take and diff,
which is what `scripts/tick-delta.sh` does. The model ingests one verdict line instead
of a world that did not move.

The safety argument has one load-bearing direction: a false DELTA costs one full tick
(the price that was always paid); a false IDLE would skip owed work. So every doubt —
no record, no `gh`, a probe error, an `in-progress` task with no `session:` or one that
is not `working`/`blocked`, a tracked dirty set that moved since the record or any dirty
file under `projects/`, an untracked file under `projects/` that is new, changed or removed
since the record (each file by path and content, the set the tick read first; a standing
screenshot reads idle), an `origin` HEAD this HEAD does not contain (a pull the
dirty tree deferred; an unreadable remote is no answer), `papercuts.sh due` or
`kb-sweep-due.sh --cached` saying due, an unrefined draft (`refine owed`; 2026-11-17: a
new project's five drafts sat unrefined behind IDLE ticks once the tree went clean), a draft
with an answered question (`fold owed`; 2026-11-18: an in-place `advisor:` answer sat
unfolded behind IDLE ticks), an answered hand-off no tagged note delivered (`resume owed`,
on disk; 2026-12-09: a folded answer sat 2.5 h behind ticks that never loaded step 4), a build project with every draft refined and no design.md
(`design owed`, which needs at least one refined draft and never fires on a paused or
inputs-waiting project; 2026-11-18: a project's design was never drawn behind IDLE ticks) —
resolves to the full tick, and the fingerprint holds
exactly the facts whose movement creates tick work: bundle HEAD, per-task status, each
PR on an `in-progress` or `in-review` task's head SHA, state, review decision,
`mergeable`/`mergeStateStatus` (UNKNOWN as-is: a push costs one extra full tick while the
host computes it), its unresolved review-thread count (a thread resolved with no new head
moves nothing else here; contexts and threads are paged 100 at a time up to ten pages, and
a read that stops short is unreadable with its count and cause named, never a truncated
count), review count with the latest review's id and
state (a COMMENTED review moves no decision), the latest issue comment's id and author
(a reviewer's rate-limit reply is one; a review-thread reply already mints a review; of the
last 20, the newest that is not the repo's configured trigger posted verbatim by an author
neither its reviewer nor a Bot, nor an id step 4 recorded with `tick-delta.sh own` for
its agreement comment, so the tick's own trigger and agreement move nothing; a missing or
unreadable id set filters nothing),
every `statusCheckRollup` check run and status context (a status's description too: a
rate-limited reviewer still reports SUCCESS), the state and status of each role session
recorded on an `in-progress`, `in-review` or `blocked` task and the `stop-ids` due set as
`<uuid> <class>` (both from one `claude agents` listing; `sessions unavailable` where
`claude` is not on PATH; the recording tick's own session, `finished` and recorded by no
task, is dropped), each tracked dirty path with its index and working-copy blob (2026-11-29:
two unrelated uncommitted files made every overnight tick a full walk, because any dirty
tracked file was a DELTA), and
the presence of the two derived artifacts (a stamp that recreates `AWAITING.md` needs one full tick to populate the queue).
Until 2026-11-02 any `in-progress` task was a DELTA, and 12 tick closes that day only
reported agents still working; the due set is what keeps a time-based stop (a session
busy or idle past its bound, step 5) visible once those ticks go IDLE.

Work a tick queues for the next one sits unchanged in both fingerprints, so `check` also
short-circuits on it — never as a fingerprint line, which `record` would capture. Measured
2026-10-25: a task promoted to `ready` and a critique left for "next tick" sat through three
IDLE ticks until an unrelated merge moved HEAD. So a `ready` task `dispatchable-ready.sh`
clears (the banner's reader; a pause or owner gate that cannot answer counts) while
in-flight is under the cap, a `draft` whose newest `advisor_notes` concern postdates its
newest `* <ISO 8601> triage:` line, and one whose newest entry is its only `not run`
receipt, are each a DELTA. The file gates run first, so a
dependency-blocked task forks nothing. Promotion ends that retry: the critique would only
inform a promotion already made.

What the probe deliberately does not see, stated rather than discovered: a PR body edit
at an unchanged head (an unticked criteria box, an edited description) and an edit to a
comment already posted. Those defer to the next real delta. That is the same
trade the yolo merge gate refuses — it re-reads everything at the moment of merging —
but a `gated` surface-only tick can afford it, because nothing is merged, promoted or
dispatched on the strength of an idle verdict; the verdict only ends a tick that would
have ended with the same report at higher cost. The lock and the ledger are untouched:
steps 0 and 0.5 run before the probe is consulted, every tick.

**And the saving has to reach the human, or it is only a saving in tokens.** A
zero-delta tick that skips the walk and still hands back a multi-section report is the
"repeat notification, no new information" the loop's readers stop reading — so the
probe's `IDLE:` line IS the quiet tick's whole report, verbatim, and it names the next
check (`--gap`) because a human otherwise cannot tell a quiet loop from a stopped one.
The same rule reaches `AWAITING.md`: the idle fast path does not rewrite it, since the
`Last refreshed:` line moves on every render and IDLE proves no input moved since the last
full tick's render. Both directions are pinned by `tests/quiet-tick.test.sh` on a fixture
with no dispatchable work. Every full tick does render it, `noop: true` ones included:
until 2026-11-16 those skipped it too, and an answered `👉 do` row in a paused project
stayed on the page through four full ticks whose only change was the answer's commit
(`tests/awaiting-noop-tick.test.sh`).

The record is written by a FULL tick as its last derived act (after the commit, the
sync, the queue and the board), through a temp-file rename so a crash cannot leave a
torn record for the next check to "match" — and `record` refuses to write at all when
it cannot compute the complete fingerprint, because a partial record would turn the
next "match" into a lie. **Its PR lines are not read then.** They are the ones the tick's
first `check` or `digest` saved under `.loopd/.tick-start/` (per clone, self-ignoring),
which `record` consumes: what an agent the tick woke, or a human, does to a PR between
that read and the record is the next tick's DELTA instead of its baseline. On 2026-11-12
a thread resolved two minutes into a tick was baselined by that tick's own record, and
five ticks idled on a merge-ready PR. The first read of a tick wins, so a later one
cannot move the baseline past what the tick acted on, and a PR the tick never read is
recorded `unread`, which no host answer matches. An idle tick leaves the record alone: it just proved it
current, and rewriting it would only move a timestamp nothing judges.

**Moved out of the prompt (2026-11-08).**
- Omit `--gap` and the IDLE line says "on the next tick", which is still a whole report.
- On IDLE, a `ready` task that clears or a `draft` with an untriaged concern is a `DELTA:`
  naming the task. There is no open entry to rewrite: nothing was dispatched, so nothing
  could die mid-dispatch, which is the only thing an open entry is for. No queue,
  snapshot or board is rewritten because each derives from documents the probe just
  proved unchanged. Leaving the old fingerprint record standing would make the next tick
  read a mismatch and walk the whole thing.
- An IDLE report has no sections, no counts, no preamble, and nothing from the Output
  section. The fingerprint is re-recorded after the push because that commit moves bundle
  `HEAD`, which the fingerprint covers.
- On DELTA, step 1 still reads everything itself. Exit 2 means no record yet, no `gh`, or
  the probe errored; the first tick after an upgrade lands there, by design. A missing
  script means the instance was not re-stamped.
- The open line is here rather than in Step 0.5 because the probe reads a tree that append
  would have dirtied, and by now the answer is already `DELTA`. The pair is what makes a
  tick's wall duration readable from the ledger alone.
- `by <login>` is this clone's `ownerGithubUser`. On a bundle two humans share, the ledger
  is one file both loops append to, so a line that does not say whose tick it was is a
  line a reader cannot attribute at all.
- Step 0.95's script exists so none of the web page's queued text reaches the tick's
  context; steps 1–2 then see what it answered like any human answer.

<a id="step-1"></a>
### Step 1 — why one digest replaces the walk, and why the done-project skip is at the frontmatter

The orientation used to be N separate reads — every `project.md`, every task's
frontmatter, one `gh pr view` per open PR — each a model round-trip carrying the tick's
whole context. The facts those reads produce are mechanical, so `tick-delta.sh digest`
(the probe's own walk, enriched) produces them in one command: the model ingests one
block instead of paying a round-trip per file. Two properties keep it honest. The
digest is the **enumeration, never the judgement** — a count of open questions routes
attention; only the document's own text is acted on, and the tick still opens every
document it acts on. And it **fails toward the full walk**: any exit but 0 sends the
tick down the original per-file enumeration, so the digest can only ever collapse reads
that were owed, never narrow what a tick sees — the same direction as the idle probe. A
`tasks/` directory whose `project.md` is missing or unreadable poisons the walk (exit
2) rather than letting its tasks silently vanish, which would be the false-IDLE hole in
another coat. `SCHEMA.md` moved from "read every tick" to consult-on-demand in the same
change: a 56 KB re-read per tick bought nothing a section-level consult does not.

A closed project used to be deleted, so there was nothing to skip; `retain: true`
(SCHEMA.md) keeps a finished research project's folder as a reference surface, and the
only thing that makes that affordable is that the tick and `write-snapshot.sh` both
stop at its `project.md`. A done project costs one frontmatter parse. Filtering its
tasks out *after* reading them costs the full walk and buys nothing — the point is the
read that never happens. Nothing in a done project can need a tick: every task is
terminal, no PR is open, and it is not reopenable (new work starts as a new project).

**Moved out of the prompt (2026-11-08).** `kb-sync.sh pull` is bounded and never fatal,
so a slow or unreachable remote costs the timeout and nothing else. Nothing upstream
oriented the tick; the digest fetches PR state from the host once. A document is opened
the moment the tick acts on it — the draft it refines, the task it dispatches, advances or
reflects, the answer it folds in — and the digest's counts route attention, they decide
nothing. The digest's enumeration per project is slug, status, autonomy and owner; per
task, path, status, kind, assignee, dependency and open-question counts, criteria filled or
not, worktree recorded or not.

<a id="step-2"></a>
### Step 2 — the approach critique's cost objection, answered

This clause used to end "don't run it on every draft (cost)" — and that sentence, next
to a `may`, is why in practice it ran on none. The trigger is the answer: it fires on
complex or heavily-inferred drafts only, so most drafts still get no critique. One apex
read of a spec is cheaper than the review rounds an under-specified criterion actually
costs — measured 2026-08-31 in this bundle's own work, a criterion that enumerated six
cases where it meant a whole class took THREE rounds of external review to converge on
what one adversarial read would have caught before any code existed.

The receipt mechanism (an `advisor_notes` entry, or an `advisor: approach critique — no
concerns` line, also in `advisor_notes`) exists because refinement alone is a weak
guard: a mandatory dispatch with no marker turns every tick into a fresh apex-tier
session on the same draft.

Three rules come from Google's Elephant-Goldfish Model
([google/elephant-goldfish-model](https://github.com/google/elephant-goldfish-model)),
adopted 2026-11-02:

- **Paraphrase first, then the Zero-Decision Rule** (its `comprehension.md` and
  implementation-readiness standard). A critic that cannot restate the document has not
  read it, and its findings are noise; a design choice left to the engineer is exactly
  the six-cases-for-a-class criterion above, caught before the rounds instead of by them.
- **RESOLVE needs evidence the critic could have read** (`egm-resolve`). A PM that
  resolves on context only it holds is overruling the critic with what the critic never
  saw; that is a human's call. Context added only to quiet a reviewer grows the doc and
  informs nobody who acts on it. An answer the brief carried is such evidence, so a concern
  it already settles is resolved, never asked again ([below](#step-2-project)).
- **`not run` is not zero findings** (its synthesizer's failed reviewers). Without a
  receipt of its own, a critique that errored was either re-dispatched every tick or read
  as a concern; one re-dispatch, then a named report, bounds both.

<a id="step-2-project"></a>
### Step 2 — the project critique, and why the task critique sees the project

Added 2026-11-17. The task critique was briefed with one task's `# Context` and criteria,
so it took the project as given; nothing independent read the decomposition. `pre_mortem:`
is the PM's own sentence, and new-project's scaffold review checks the scaffold, not the
split. One project's pre-mortem named the conflict chain its checks would land as, and that
day it happened (hook-count, `docs/reference.md` and seed-ceiling conflicts across four
PRs) — nothing escalated it.

Two briefs now:

- **Task** — its `# Context`, criteria and `answered_questions`, plus the project's `need:`,
  `success_criteria` and the sibling tasks' titles: enough to see a task that does not serve
  the project, without re-reading the whole project per task.
- **Project** — `project.md`'s need, success_criteria, decisions and acknowledged decisions,
  design.md's diagram and `pre_mortem:`, every task's title, criteria and
  `answered_questions`. It runs on the first design.md draw, not at new-project: at creation
  there is often one seed task and no decomposition.

The receipt carries `saw: <task ids>` so a rerun is owed exactly when design.md maps a task
no run ever saw — the union of every receipt's list, not the newest: a rerun briefed with a
partial list otherwise read as unlaunched every tick (reported 2026-11-28). Its entries stay
after triage because they are that receipt. A `pre-mortem:` concern is escalated while a
task is open, since a risk the PM already wrote down and did not act on is the failure this
exists for. Escalation goes to the named tasks' `open_questions`, never `decisions:`, so
`design-inputs.sh` sees no change.

**A pause defers the dispatch, never the triage** (2026-12-02). `tick-delta.sh check`
reported an unlaunched critique on a paused project as a `DELTA` on every tick, and the PM,
told to dispatch nothing new from a paused project, deferred it each time: on one bundle 43
of 46 consecutive overnight ticks ran the full walk for it and changed nothing. `check` now
prints no unlaunched or `not run` line while `project-paused.sh` answers 1, and the tick
that finds the project un-paused owes the critique. An untriaged concern is the PM's own
write, costs no agent, and stays owed; a pause that cannot be read (exit 2) defers nothing.

**An earlier answer settles a concern** — a `pre-mortem:` one and a paraphrase BLOCKER
included. Each rerun asked the owner again what an `answered_questions` entry or a `D<n>`
already answered, so the tasks never became promotable (reported 2026-11-28). Triage now
resolves such a concern citing the answer; only a `file:line` changed, or a `D<n>` recorded,
after the answer's stamp re-asks it, quoting that answer. The briefs carry the answers so
the critic could have read them, which is what RESOLVE requires.

**A mode may take an escalated concern's recommendation.** On a `yolo` project every
escalated concern still parked its task behind a question whose recommended option the owner
then picked (14 across five tasks, 2026-11-28/29). The rule lives in the companion's
`AUTONOMY.md` ("Questions under `yolo`"), declared by one line, `takes-recommendations:
<mode>`; core names no mode and asks `yolo-default.sh`, which answers `auto` or `escalate`
for one entry. **Since 2026-12-10 a second line, `takes-any-recommendation: <mode>`, widens
that to every open question with a recommendation** — any class, any source — on the
owner's decision that yolo means yolo: the class becomes the audit trail in the `D<n>`,
and the tracked, human-only `yoloKeepGuards` list is the per-bundle way back to the old
guards. Without the second line the three choices below hold as written; with it the
first decides only what `yoloKeepGuards` keeps. Three choices keep it from being a
self-report:

- **The critic emits the class**, ` [class: <tag>]` on each concern, and triage may raise it,
  never lower it: the script compares the escalated entry with its `advisor_notes` receipt.
  Anything untagged, unreadable or not `none` escalates — there is no keyword match to miss.
- **A taken default is a `D<n>`**, not an answer: under yolo it is information (no review
  row, not counted by `well-specified.sh`) unless `yoloKeepGuards` is non-empty, and after a
  switch to `gated` it still renders none (three switched projects once made 583 rows), the entry
  is cleared citing it with no human login, and the owner overturns it through the
  decision fold. `tick-delta.sh check` reports a cleared entry whose `D<n>` is
  not recorded.
- **A `D<n>` the loop took is not an answer the human gave**, so it settles no later concern
  and re-asking it is not an overturn; one the owner answered with anything but `ok` is.

Role agents' questions, hand-offs, `pre-mortem:` and paraphrase concerns, and a question
with no recommendation never go through it. It writes only while the tick lock is held.

<a id="step-2-5"></a>
### Step 2.5 — why a promotion is stamped, once

Relocated from the prompt on 2026-11-08. The stamp derives from `git log -1` on the task
file. A hand-promotion is attributed too, which is the whole point: `draft → ready` is a
human authority, it leaves no other record inside the document, and on a shared bundle it
is *either* human's — the promoter's login is the only thing that says whose approval this
was. A later tick must not add a second line. Stamping before dispatch means the document
a briefed agent reads already says who approved it.

<a id="step-3"></a>
### Step 3 — dispatch discipline, priced

**One agent per task.** Nothing can check the resume rule from the outside — the tick
holds it — and handing a second task to an agent that finished its first is how one of
them ended a day carrying 163k tokens across three unrelated jobs.

**Note the check-dispatch obligation at dispatch time** because the completion notice
is exactly what cannot be trusted: on 2026-08-28 two agents reported complete with
their work committed (one pushed) and no PR open.

**Why the cap is resolved per machine** (`instance.config.local.json` first): the cap
is this machine's capacity — three instances on one laptop each honouring a tracked
number is how 20 agents land on 11 cores (`SCHEMA.md`, "Per-machine config
overrides").

**Why the KB lines ride in every dispatch brief**: the instance `CLAUDE.md` states both
expectations, but carrying them in the brief is what makes the role agent act on them —
reuse prior work instead of re-researching, and fill the KB as a byproduct rather than
only via the cataloguer.

<a id="step-3-background"></a>
### Step 3 — why a role agent is a detached session, and what that cost

**The coupling, measured 2026-09-13.** The harness withholds a parent's completion
notification until every background child has stopped, so an `Agent`-tool role agent made
`tick duration = slowest role agent`. Four ticks that day ran **49, 75, 84 and 125
minutes** and each had finished its own work inside about five; three sibling PRs sat
CONFLICTING through it with nothing able to dispatch a rebase, because the launcher
releases the dispatch lock on that notification. `claude --bg` puts the agent outside the
tick's process tree, which is the whole fix — the lock contract, `tick-lock.sh` and the
launcher's release point are untouched.

**The flags, each one a run to find (Claude Code 2.1.270, `docs/spikes/bg-dispatch-probe.sh`).**

| | Measured |
|---|---|
| `claude --bg -p …` | **refused**, exit 1: *"--bg and --print conflict"*. The prompt is positional |
| `claude --bg "…"` | **exit 0 in ~1s**, prints `backgrounded · <8-hex id>`, stdout not held |
| `--session-id <uuid>` beside `--bg` | **ignored**, with a warning — `--bg` mints its own |
| `claude agents --json` `state` | `working` · `blocked` · `done`; `--all` keeps a finished session listed |
| `sessionId` vs the printed id | the id is `sessionId`'s first field, so the readers match either; `session:` records the full one (below) |
| plugin hooks under `--bg` | fire — four `Stop` hooks ran in the probe |
| `claude logs <id>` | a raw **TUI screen dump**, ANSI and all, over 100 KB on one line: `agent-sessions.sh logs` draws it as text and prints a bounded tail |

**Three prices, paid knowingly.**

1. **`session:` is written AFTER the spawn**, because `--bg` mints the id. The window is
   the second the spawn takes, and it is covered from the other side: `worktree:` is
   written *before* it and is unique per task, so `claude agents --json --cwd <worktree>`
   finds an orphan. That is why the pre-spawn write of `worktree:`/`branch:` is the
   load-bearing one and this field is not.
2. **The usage numbers are gone.** They came off the `<task-notification>`, and a detached
   session sends none; `claude agents` carries no cost or token figure. The `* DISPATCH`
   line records `usage UNKNOWN` — the honest answer, and not a zero.
   **Closed since:** the numbers were never gone, only unreported. A top-level session
   writes its own transcript, one file per session id, with a usage block on every
   assistant message; `session-usage.sh` reads that one file after the session ends —
   or, where the usage mod was on in the session (a `/config` switch, default on), its
   plugin-store record first ([`plugin/hooks/MODS.md`](../plugin/hooks/MODS.md))
   — and `agent-usage.sh settle` fills the line (step 4). Two things it must hold: **one
   message, one count** — a transcript repeats a message's usage on each content block's
   line, measured at 2.2 lines per message, so a per-line sum doubles the figure — and
   **UNKNOWN on any doubt**, because the transcript is a Claude Code internal and a
   changed format must read as unknown, never as a smaller number.
   **The settled line says where the calls went and how many failed.** Its grammar is
   `usage tokens=N tools=N ms=N cached=N errors=N by=Bash:152,Agent:30,…`: the first four
   keys keep their place, because `agent-usage.sh total` and `series` match them where they
   are, and the two new ones append. `by` is the top five tool names by count, descending,
   ties by name, each `Name:N` with no space anywhere — `-` when the session called no tool
   — so it sums to `tools` whenever five names cover them; `errors` is the distinct
   `tool_result` blocks flagged `is_error`, counted once per call like everything else.
   Measured on one real tick, 2026-10-07: 236 calls — Bash 152, Agent 30, ScheduleWakeup
   21, Edit 13, Read 6 — and 7 errors on a healthy round. **Thrashing has one threshold,
   stated here and in step 4 and nowhere else:
   `errors` above 20% of `tools` with `tools` at least 20.** The step then writes one
   `# Notes` line, `thrashing: errors=N of tools=N`, and nothing more — no status change and
   no re-dispatch, because a checker that re-ran a round on its own reading would automate
   the loop's most expensive failure, the same reason `check-dispatch.sh` is report-only.
   The number is for the human.
3. **`agent-control.sh` no longer reached a role agent.** It keyed on `agent_id`, which is
   present only on a subagent's tool call, and a `--bg` session is top-level, so operator
   `halt`/`gate`/`steer` applied to nothing the tick dispatched. Keying the hook on the
   recorded `session:` id was *possible* — a background session's `session_id` is its
   own, which was never true of a subagent's — and the bg-role-agent-guards project did
   it (below).

**A fourth price was paid UNknowingly, and is closed.** Both plugin hooks guard on
`$CLAUDE_PROJECT_DIR/instance.config.json`. That held while a role agent was a subagent of
the PM's session, whose project dir is the bundle. A detached session's project dir is the
worktree it was launched in, so `deny-destructive.sh` fired and exited 0 for every role
agent: on 2026-10-04 a `--bg` agent force-pushed a default branch with two `PreToolUse`
events recorded and no refusal. "Hooks fire" had been measured; "the hook denied" never
was, and `tests/deny-baseline.test.sh` pinned the project dir at the bundle on every probe.
The guard now resolves a **linked worktree** to its bundle through `<repo>/.git/loopd-bundle`,
written by `link-repos.sh` on every stamp; the harness carries the worktree-rooted cases in
both directions.

**What that does NOT change, since the bg-role-agent-guards project: the doom-loop and
wall-clock bounds reach top-level `--bg` role sessions too.** That project reverses the
2026-10-04 decision to leave them unbounded. `agent-control.sh` matches a role session on
no `agent_id`, an `agent_type` `<this plugin>:<role>` other than `project-manager`, and a
bundle reached through `.git/loopd-bundle` (so a session launched in a linked worktree, not
in the bundle); its `session_id` stands in for `agent_id`, so `control.sh halt <session>`
reaches it too, and stays until `control.sh clear`, across a resume. Its clock starts at
its first `PreToolUse` and restarts only when step 4 runs `control.sh round <session>`
before a resume: the payload marks no round, and `prompt_id` changes on every wake from
idle, a background task's notification included (QA on loopd#568). The PM tick and the
owner's own session are never matched by these bounds (D1); the tick has one bound of its own,
`maxTickToolCalls` (absent ⇒ off, seeded 160): past that many tool calls `agent-control.sh` denies
everything but `Read`, `Grep`, `Glob` and `tick-end.sh close|record`, so a capped tick still
closes its ledger entry (loopd-orchestration-cost-and-consistency D18). Past the cap a role
session may also edit the task document whose `session:` names it, where it records `pr:`.

**Why the child runs in auto mode, and why it used to run in `bypassPermissions`.**
task-026 measured that a prefix allowlist cannot cover a real tick and that hooks fire
regardless, and a mode that can prompt parks a `--bg` agent in `state: blocked` with nobody
to answer, holding a `maxAgentsInFlight` slot indefinitely. That left
`--permission-mode bypassPermissions` plus `deny-destructive.sh`, and it was the spawn
until 3.3. It collided with the target itself: with auto mode always on in the session
running the tick, the classifier refuses a command that asks for a bypass agent
(`[Create Unsafe Agents]`). One bundle recorded **nine refusals and one success in three
days**, and worked around them by running role agents in-process — the `Agent`-tool
children this design exists to avoid. **Measured 2026-10-05 on 2.1.289**: a `--bg` session
started with `--permission-mode auto` on `sonnet` or `opus` holds auto mode, finishes a
branch-commit-push unprompted, and still has a force-push to a default branch refused by
`deny-destructive.sh`; the same spawn was accepted in the bundle that had refused bypass.
So the child asks for `auto`: the classifier in front, the hook behind it, and no bypass
anywhere. **`haiku` is the exception** — auto mode is unavailable there, the session is
demoted to `default` at once and parks — so a role agent is never spawned on it. An earlier
note in this repo said auto mode "is not honoured for a detached session"; that was this
same haiku effect, measured with the cheapest model.

**The in-session view, and why it asks the process rather than the registry.** Detaching
emptied the in-session agent panel; `agent-sessions.sh view <bundle>` and the status line's
`N working · M idle · K dead` segments replace it with a reader, and change nothing about
the spawn. A row with no live pid is dead whatever its `status`; a live one is working on
`status: busy`, idle on `idle`, and falls back to `state` only when `status` is absent. The status line won over the board because it is the only one of the two inside
the session; the board is a browser page, and live rows would put a worktree path — on
`write-snapshot.sh`'s never-publish list — into a publishable snapshot. Its cost is one
`claude agents --json` (~150 ms), so the answer is cached per bundle for 10 seconds and
shared by every open session. **A row's `state` is not evidence anything runs**: measured
2026-10-04, this bundle's registry held 15 background sessions reading `blocked` with no
`pid` and no process behind any of them — for up to five days — while the live ones all
carried a `pid`. So liveness is a live `pid` (`kill -0`), the registry's state is shown
beside it, never instead of it, and a session is attributed by joining its `cwd` on the
task's pre-spawn `worktree:` — `unattributed` when nothing matches, never guessed.

<a id="step-4"></a>
### Step 4 — verification, priced

**The parked-agent case (check-dispatch exit 1), measured 2026-08-28**: two agents
parked waiting on a background job and both reported as `completed`; the wall-clock
rule missed it (one parked at 16 minutes), the two-round review cap missed it (neither
reached review), and the completion notification *was* the failure. The work was
committed, one branch pushed — one message asking each to open the PR on what it had
recovered it.

**Why a resume passes the full session id, and a stalled one is stopped without the
human.** `claude --bg` prints an 8-character short id, and `--resume` reads anything that
is not a full session id as a picker search term: "No sessions match", and a `--bg`
session cannot answer a picker, so it parks `blocked` with no transcript at all. That
happened three times on 2026-10-08/09, each costing at least one tick cycle. Measured on
CLI 2.1.295: `--resume <short>` parks, and `claude stop`/`logs` take the short id and
refuse the UUID. On 2.1.296 (2026-10-16) a resume **with** the spawn flags printed
`note: background session 72916f90 keeps its own saved options, so the flags you passed
started a copy as 277e00db` — every round after the first ran as a copy, and the
original's process stayed behind in the worktree — while a **flag-free** resume printed
`note: woke session <short> with its saved options (…)` and `backgrounded · <short>`,
kept the id, and reset the row's `startedAt` to the resume time (1792089555834 →
1792141798653). The `--effort` is one of those saved options: on 2.1.310 a flag-free wake of a
stopped session ran at the spawn's level, and a copy ran at the model default. That reset is what keeps `stalled` right on a `woke` session, whose
transcript still holds every earlier round. So the resume carries no flags, and
`agent-sessions.sh resume-id` reads the `backgrounded` line to tell the two apart. `agent-sessions.sh full` refuses on zero or two matches rather
than taking the first, which is what `state` does. **So step 3 records the full id in
`session:` right after the spawn**: a recorded short id was resumed by its short form on
2026-10-14 and 2026-10-15 and parked each time, and only an id that is already full can
never reach `--resume` short. The readers still match either spelling, and step 4 runs
`full` before every resume, so a task dispatched before this still resumes. A resumed session that is `blocked`,
has taken no turn since it started and carries no `waitingFor` cannot be waiting on
anything a human could answer, which is why it alone is stopped without one — a login or
other `waitingFor` prompt would park a fresh round too, so it stays the human's — once per round, and a second
stall goes to `stall-counter.sh`.

**A permission prompt is the one `waitingFor` the tick stops** — a `prompt` class of
`agent-sessions.sh stop-ids`, so the session sweep stops it on any tick, IDLE ones included,
and its crossing is a `due … prompt` fingerprint line. On 4.33.0 a `qa-reviewer` sat 8 hours
on a `F=…; sed -n` read that matched no allow rule, and no tick acted. Measured on CLI
2.1.346: that call prompts in a `--bg` role session whose mode prompts, and the row reads
`"state": "blocked", "waitingFor": "permission prompt"`; under `auto` the classifier allowed
it. A rewritten call — the Read tool, or one script by absolute path matching an exact rule —
ran with no prompt, which is why `dispatch-brief.sh` steers every brief that way. Only that
exact value is matched, so a login or startup dialog keeps the rule above. The age is the
pending call's — a `tool_use` with no `tool_result` at or after `startedAt` and the task's
newest `woke`/`resumed` note, since the row carries no timestamp for its wait. A stop then a
flag-free wake (2.1.346) reset `startedAt` to the wake and wrote a `tool_result` "Tool call
interrupted" for the stopped call, so the woken session's old call is never counted again.
Past `maxPromptMinutes` (absent ⇒ 15) `session-handoff.sh --prompt` stops the session and the
next step 4 resumes it once with the cause named; a second stall after the same `* DISPATCH`
is a hand-off, not an escalation and not a `stall_count` (which any other blocker resets),
because the fix is an allow rule or a rewritten call — the human's either way — and a hand-off
already owns the `do` row, the merge hold and the owed round. The call itself is agent text, so
it goes only to the ignored `.loopd/.prompts/`; the rule it suggests is exact for one simple
command, `/loopd:init` for a loopd read-only script (whose versioned path the next update
changes), and none for a writing one. A task already `blocked` or holding an open hand-off,
another owner's task and a session under another profile are left alone (their `claude
attach` row stays). A QA session is only stopped: `review-next.sh` already bounds its reruns.

**A lost session is parked `blocked`, PR or not.** On 2026-12-09 two tasks lost their
sessions (an account switch, a usage limit) with draft PRs open; step 4 left them
`in-progress` because a PR existed, `build-awaiting.sh` rows only `blocked`, and
`AWAITING.md` read "Nothing needs you". So `park-session.sh park` parks a `ready` or
`in-progress` task with an empty `pr:` whatever its branch holds (an `in-review` task keeps
its review and merge path), writing one note:
`- <read time> parked: agent-sessions.sh full exit <1|2> on <session>[ · <pr url> <draft|open> · checks <pass|fail|pending|unknown>]`
(` · pr unknown` when the list could not be read). The unblock row uses it only while it is
the newest of the task's blockers — after the last `unblocked —` stamp and any stall
escalation — so a later block never shows a stale PR. The owner's unblock is the fresh
round: the tick never re-dispatches a lost session on its own, because an account switch
can bring it back and two agents would push to one branch. That is also why
`park-session.sh recheck` runs before that round: a live session re-parks it as
`session back: <state>`, a merged PR goes `in-review`, a closed one stays `blocked`.

**A gone session on a draft is advanced, not left (task-040).** On 2026-12-12 a fix round
pushed its last commit and ended before `gh pr ready`: the PR was a draft, so `in-review`
could not be written, and `pr:` was recorded, so `park` refused, and every tick repeated
both refusals. The owner's answer to task-040 Q16 supersedes task-019 Q1 and Q12 for an
`in-progress` task in that state. Step 4 now runs `park-session.sh advance <task-doc>`
where it ran `park`, and it prints one answer:

| Answer | When |
|---|---|
| `leave` | not `in-progress`; the session is not terminal (a `blocked` one stays the stop row); `full` resolves (the resume path); an open or owed hand-off; `agent-sessions.sh worker` finds a live process; a dispatch, `woke`, `resumed` or `head:` note newer than the tick lock's `epoch:`; a recorded PR that is not a draft; checks `pending`/`unknown` at a moved head (a `step4-hold.sh` `draft` mark retries in 60 minutes); a dirty, absent or unpushed worktree |
| `park` | no draft, or a draft whose head has not moved: `status: blocked` and the `parked:` note above, naming a recorded draft too, `pr:` kept; also a `round` at `maxStallRounds` (**2** when absent) |
| `round` | checks `fail` at a moved head, a body `pr-body-clearance.sh --head` refuses, or an open review thread; counted first by `stall-counter.sh record --blocker 'session gone on a draft'` |
| `ready` | moved, checks `pass`, the body clears, no open thread, the worktree clean at the PR head. A criteria `✗` does not stop it: the ✗ already holds a `yolo` merge. Gated and `yolo` are identical |
| `unknown` | a read failed: state exit 2 or 4, the PR, the threads, no tick lock |

**Moved is read by sha.** Step 3 and every `woke`/`resumed`/`dispatched` note run
`park-session.sh head <task-doc>`, one `- <time> head: <role> <sha|none>` note (`none`
before the first push). The baseline is the newest note for the `assignee:` role, then
`rebase-pr.sh`'s own pushes, which it records per PR under `.loopd/.rebased/` as
`<old head> <new head>`, so a tick rebase is never a round's work. No note means `park`.
On `ready`, `park-session.sh ready <task-doc>` re-reads the head, checks, body, threads and
worktree, runs `gh pr ready` (skipped on a PR already ready), then `pr-state-check.sh`, then
writes `pr:` (an existing list kept) and `status: in-review` with one `ready:` note in one
write. A `round` is spawned as step 3 spawns, preflight and `maxAgentsInFlight` (**4** when
absent) included. After the owner unblocks a parked task with a recorded draft, `ready` plus
that `pr:` is the expected state, which `check-dispatch.sh` reads as exit 4 until the round
records it.

**A session another profile holds gets one fresh round, never a resume** (loopd-core/task-052).
A launcher that rotates Claude profiles left three tasks `in-progress` or `in-review` for more
than ten ticks: each session was readable under its recorded profile (`done` or `stopped`), the
tick ran under another, the rule said only "never resume it", and nothing reached `AWAITING.md`.
Resuming under the recorded profile was rejected: that round would run on the account the
launcher rotated away from. So every resume in step 4 first asks
`agent-sessions.sh resumable <task-doc>`:

| Answer | When |
|---|---|
| `resume` | `done` or `stopped`, under this profile or with no record |
| `fresh <uuid>` | under another usable profile: `done`, or `stopped` by the tick or by hand (an owner who stops it under the old profile leaves no mark, so a mark is not asked for); `worker` finds no live process; the job record counts no child in flight, or parses with its own `state` `stopped` or `done` and no `inFlight` key, the shape CLI 2.1.345-2.1.346 writes on every stopped job (D260); no `fresh round for` note is pending for it while a session listed under this profile still runs in its `worktree:` |
| `leave <why>` | anything else that was read: `working`, `blocked` (the hand-off path), `gone`, a live worker, a child in flight, a pending fresh round still listed in its worktree |
| `unknown` | a read failed (exit 2), or the recorded profile is not usable here (exit 4, the `forget` row) |

Step 4 hands every answer but `resume` to `park-session.sh fresh`, and `session-handoff.sh
--owed` hands an `unknown` to `park-session.sh unknown`. Each exit-2 `unknown` sets a
`step4-hold.sh` `unknown` mark keyed `<task-path>@<short>`, due at once; the second in a row
(STEP4_BOUND, 2) files one `Q<n>: do: session unknown <uuid>` entry naming the task and
`agent-sessions.sh forget . <uuid>` (D107), never a second for that session. While it is open
`tick-delta.sh` owes the task nothing for that session and `fresh` answers `leave
session-unknown-open`.

On `fresh`, `park-session.sh fresh <task-doc>` first runs `advance`'s gate on an `in-progress`
task with a draft and no hand-off owed: checks pass, the body clears, no thread is open and the
worktree is clean at the PR head, so it answers `ready` and no round is spent on a draft that
only needed `gh pr ready` (D247). Otherwise it counts the round with `stall-counter.sh record
--blocker 'profile mismatch round'`. A count of 1 under the cap writes `fresh round for <uuid>`
under `# Notes` before any spawn and prints the round: the `assignee:`, the recorded worktree
and a `brief:` line naming the prior session and the PR (`pr:`, else the newest open one from
`branch:`), push to that branch, no new branch, no `gh pr create`. That note with no newer
`session:` refuses a second spawn while a session listed under this profile runs in the
worktree. Once none does, the spawn never ran or ended unrecorded: `resumable` answers `fresh`
again and the count decides (D244). Any other count spawns nothing: one `fresh round not
spawned for <uuid>` note names both profiles by short id (D106) and the two ways out, and
`stall-counter.sh escalate` blocks the task with its `unblock` row (D245). The cap is the
counter's own, consecutive rounds on one blocker, so a task that records progress between two
rotations gets a round at each.

A spawn the host refuses (workspace trust under this profile) is `park-session.sh fresh
<task-doc> --refused <file>`, the file holding the entry step 3's table gives for that refusal.
It is filed on that task, the pending note is rewritten in place as `fresh round refused <uuid>
· Q<n>`, the status is kept, the count is given back, and no fresh round is tried on any task
while a host refusal is open in the bundle. An answered hand-off whose session reads `fresh`
takes the same route: `session-handoff.sh --owed` prints `round: dispatch <assignee>` and a
`fresh: <uuid>` line, step 4 runs `park-session.sh fresh` and adds the answer to its brief, and
neither `--owed` nor `tick-delta.sh` calls the round owed while its refusal entry is open or
the task is capped (D246). `qa-dispatch.sh state` reads a QA session under its recorded profile
when that is another usable one, so an ended one answers `gone` or `spent` and no longer holds
the PR as unknown (D248). `build-awaiting.sh` renders the entry and the escalation with no new
code.

**Why a recorded `blocked` is the tick's at once, and an unrecorded one only after `maxBlockedMinutes`.** Measured
2026-10-15 on CLI 2.1.296: a session whose turn ended normally, with a final message
addressed to the human, is also `blocked` — its job record (`~/.claude/jobs/<id>/state.json`)
gains a `suggestedReply`. On one bundle that was nearly every round, so each became an
`AWAITING.md` item until the human ran `claude stop`, and the next round waited on it.
When `check-dispatch.sh` also clears the task, the round's result is already on the
record and nothing can be sent to the session, so stopping it decides nothing — it frees a
slot, and `stop` keeps the conversation resumable. `agent-sessions.sh recorded` answers it
in one read, and refuses on two cases the task document alone cannot see: a `needs` or
`waitingFor` prompt (measured on 2.1.300: a startup dialog), and a job record with no
`suggestedReply`, where a permission refusal mid-round would otherwise be stopped as
finished. The stop and the resume are two decisions: the stop is unconditional, the resume
waits for a round with a message to send, and goes only to the role that round addresses.

An unrecorded `blocked` session stayed the owner's until 2026-12-23, and three tasks
(remove-web-board task-003 and task-005, loopd-core task-094) sat on one for 15+ ticks, each
holding a `maxAgentsInFlight` slot while `check-dispatch.sh` refused its task
(tick-stops-stuck-role-sessions D1-D13). So `stop-ids` gained the `blocked` class: an open,
not-`blocked` task's session, blocked with no `waitingFor`, no job `needs` and no open
question, its newest assistant transcript entry older than `maxBlockedMinutes` (absent ⇒ 60,
`0` off) — `startedAt` is session age, and a woken session keeps its id. The sweep stops it
only when `recorded` answers `unrecorded … check-dispatch=1|4|5` (exit 2 is unknown, and the
host read stays out of the classifier) and `owner-gate.sh --write` allows the note. The cited
sessions carried no `pid` in a listing where no row did, so the class reads no pid; that
listing still makes `stop-ids` exit 3, so every other class reads unknown, not "nothing due".
Repeats are counted by `blocked stop` notes since the last escalation, because
`stall-counter.sh` restarts on a changed blocker and alternating with `resume stalled` never
reached the cap. The next tick resumes an `in-progress` task with a fixed message and sends a
`ready` one through `park-session.sh fresh`; `tick-delta.sh` owes that only while the note
names the task's current `session:`, since step 3's re-dispatch writes no woke note.

**Why a `needs` is handed off, not attached.** Measured 2026-10-21 on 2.1.301–2.1.304: of
five job records carrying `needs`, all five were `blocked` rounds whose `needs` was a list of
jobs for the human — "review, apply and merge terraform#866; re-login SSO and run
sim/simulate.sh, then gh run rerun …", "Merge PR #559 … Then run the backfill" — not a
dialog, and none ended in `?`. Step 4 turned each into `claude attach <id>`, and attaching
showed the human nothing the string did not. So `session-handoff.sh` files it and stops the
session. **The agent's text never enters a tracked file**: a first cut split it into
`do:`/`Q<n>:` entries and redacted credential shapes on the way into git, and review showed
both lossy — no blocklist catches every token shape, and every split rule broke a real job
(`e.g.`, a URL with `;`, "Answer Q1, then merge …"). So the text goes verbatim to the
per-clone, self-ignoring `.loopd/.handoffs/<id>.txt` and renders only in `AWAITING.md`,
escaped so it can draw no link of its own; the task gets ONE fixed-text `Q<n>: do:` entry
with its block, and a note, in one atomic write. A `Q<n>` label because `/loopd:answer` and
the board's queue address an entry only by one — an unlabelled entry fell back to "the
first open question". The id hashes the session's `startedAt` with the text, so a retry
writes nothing twice and the next round's hand-off — a flag-free resume keeps the uuid — is
a new entry. **After the human answers, the round is a RESUME**: same task and same PR is
`CONVENTIONS.md`'s resume case, and `session-handoff.sh --owed` is the one read that says so
from a `stopped` session, which the `recorded` read never reaches. It counts a resume note
only when the note names the hand-off (`for hand-off <id>`): a bare `woke <uuid>` from a CI-fix
resume of the same session read as delivery and swallowed the answer (2026-11-25). `--owed` prints that tag as its `tag:` line, which step 4 copies into the note rather than composing it, so the writer and the reader share one string. **Unless a checker filed it**: a `qa-reviewer` writes no code, so resuming it on "send it back to the implementer" spent a round that changed nothing (loopd#587, 2026-11-17); its answered hand-off is a fresh round of the task's `assignee:`, and `done`/`accept` owes none. **A done task's
hand-off outlives the `done`**: jobs meant for after the merge are the measured case, so
`AWAITING.md` keeps the row until it is answered, and step 5 files a pending `needs` before
it stops the session.
**A hand-off whose evidence is observable closes without the human** (`--evidence`, step 4,
2026-12-03): a PR merged since filing, or a workflow's run on the repo's own default branch,
never a pull request's, concluding `success` after the stamp whose head contains the commit
waited on — a fork's branch named `main` matches `?branch=` too. Its URLs are the
agent's own text, so a PR counts only when the filing read (`filed pr` lines in the store)
saw it open — an agent naming an already-merged PR would otherwise release `merge-hold.sh`
through its answered-entry skip — and a run only when it contains that commit, never any
green run. A ready PR is never evidence; a job with no URL (each `needs` line is filed as a
`filed job` line, since line 1 is folded), a failed or capped read, or more than 10 URLs keeps
it open, and it answers the entry `closed on evidence: <urls>` with no
`by`, so `--owed` resumes the round as for a human answer.
**A round that ends on the CLI's own transport error is no hand-off** (loopd-core task-047,
2026-12-13). A software-engineer round ended with `needs` set to `API unavailable — retry · API
Error: Can't reach the API server — check your internet or DNS (ENOTFOUND)`; it was filed as a
`do` row, the task merged and went `done`, and the row sat in the owner's queue for over a day,
because a `done` task's hand-off waits for the owner by design. `transport_error.py` now reads a
`needs` line as transport only when the WHOLE line starts with the CLI's prefix (`API
unavailable — retry`, `API Error:`) and the text RIGHT AFTER it is a cause (an errno such as
`ENOTFOUND`, `overloaded`, a rate limit, can't reach the API server, `Request timed out`,
`Connection error`, or a 5xx/429 followed by the CLI's JSON body, a reason phrase or nothing):
`needs` is agent-written, so the same tokens in prose or later in the line (a `max_tokens: 512`, a
`:543` port, `503 from staging`) are filed as before (QA round 1, loopd#820), and a 401/403,
`/login` or credit-balance line is the owner's. When every line is one, `session-handoff.sh` writes one `round interrupted` note, stops
the session (the standing grant names this stop, D234) and files nothing; on a `done` task it
only stops. `interrupted-round.sh`, in the same tick and before the listing save so a `yolo`
merge never sees the gap, counts it with `stall-counter.sh` (blocker `transport`, which the
stalled-resume check also records after a `for interrupted round` note, so a long outage ends in
`escalate` rather than a fresh round at count 1) and resumes it once; a `qa-reviewer` round is
left to `review-next.sh`, since a checker resumed on nothing changes nothing. A hand-off filed
before this (its every `filed job` line transport) closes through `--evidence` as `closed:
transport error, no owner job`, which `tick-delta.sh check` wakes step 4 for, reading the
classifier only where a stored text exists (D238) — that is the cleanup for stuck rows; with no
`filed job` line or no stored text it stays the owner's.
**A job that only asks for an answered `Q<n>` is no owner job** (loopd-core task-068,
2026-12-16). A round ended asking the owner to accept Q3, answered eleven minutes earlier, and
the row's only reply was `done`. `answered_jobs.py` reads each `needs` line, and since a wrong
close drops an owner job and lifts the merge hold, only one shape closes: it starts `Q<n>:` or
`answer Q<n>`, is one plain clause (a comma, a semicolon, a bracket, a second sentence, `then`,
`and` … files it) whose every content word is in that answered entry, so `Q6: rotate the key` is
filed unless Q6 was about that key, names no other task, and every `Q<n>` it names has exactly one entry in this
task's `answered_questions`, none reopened and none a `do:` (D339, D342). The one trailing clause
allowed is `then merge PR #<n>` of the task's own `pr:`, because that merge is the gate's (D341).
All lines closing: the entry is written already answered with no `by`, so `--owed` resumes the
round in the same tick (`closed-jobs`, D338). Some closing: the rest is filed, the note says
`closed Q<n>`, and `--owed` appends those answers to the owner's (D346). A `Q<n>` still open is
filed, and `--evidence` closes it once that `Q<n>` is answered (`tick-delta.sh check` says
`answered close owed`, D343). One close per session and `Q<n>`, a forked resume counting as the
same session: a repeat is the owner's, the way back from a wrong close (D340). The agent's own lines stay in `<id>.closed` for an audit. With no `* DISPATCH`
role above it `--owed` could name nobody, so it is filed too.
**Moved from step 4 (task-047, D236), the reasons behind its resume rules:** a resume writes no
`* DISPATCH` line because its transcript opens with a copy of the round it continues, so settling
it would count that round twice; `control.sh round` exists because nothing in the hook payload
marks a new round, and without it the resumed round inherits the last one's elapsed time;
`--resume` takes the full id because a short one is a picker search term — the picker finds "No
sessions match" and a `--bg` session parks `blocked` on it with no turn taken; `stalled` reads the
transcript, never `session-usage.sh`, which prints `usage UNKNOWN` for a live session; a session
`blocked` on a `waitingFor` prompt before its first turn stays the human's because a fresh round
would park on the same prompt; and the stalled-resume check is a read at the sweep, so the
never-wait and no-re-dispatch rules stand. A `needs` hand-off's text goes only to the ignored
store, which `AWAITING.md` renders as one `👉 do` row with its PR and run links.
The tick's grants are `Bash(claude stop *)` and `Bash(claude --bg --resume *)`, written by
`/loopd:init` on the same yes as the spawn grant; a permission rule cannot name one
session, so the scope lives in step 4.
The three `--bg` roles also end a round with a report and put every ask in
`open_questions` (`CONVENTIONS.md` → "A round's final message is a report, not an ask"),
in case the final message is what the CLI reads; that is unmeasured. Nothing in the
plugin predicts the verdict — it is only read, through `agent-sessions.sh state`.

**The two-round cap's price tag**: the pull request the cap comes from ran **eight**
review rounds, was closed unmerged, and with its siblings cost roughly **70% of a
week's account budget**. An unresolved disagreement costs the human one decision; an
unbounded review costs a week, and a cap that is only remembered is the state that
produced the eight.

**Why re-verification is never free**: a verdict already at the current head is reused,
never re-earned — re-reviewing an unchanged head reaches the same verdict by
construction and costs a full reviewer session, the same economics as the role agents'
"one review per PR" rule.

**Why a `loopd-signal:` line orders the sweep and decides nothing.** The signal mod
(`plugin/hooks/register.ts`, a `/config` switch, default on) lets a role agent's session send the
PM session one line the moment its `turn.complete` fires — a detached `--bg` session stays
alive and idle after its brief is answered and never fires `session.end`, measured
2026-10-09 on 2.1.293 (`docs/spikes/mods-in-background-sessions.md`), so that is the
end-of-work moment. Step 4 reads the line as a hint about **order**: settle the named
session first, with the same three reads it always ran, then sweep the rest as before. It
is never a fact about status, for the reason `check-dispatch.sh` is report-only — a turn
that ended is not a PR that exists, and the 2026-08-28 parked agents above had each ended
a turn while their work sat uncommitted. The mod itself reads no task document, decides
no status, submits no prompt and consumes no message; delivery is best-effort
(`isDelivered: false` is normal for a session that is gone or refuses inbound messages, and
the mod stops sending after two) and the store record `loopd.signal.<session id>` is
written before the message so the durable half never depends on it. With the mod off,
no line arrives and step 4 runs exactly as before.

**Why HOLD is the default and the ASK fires only on the spend, measured 2026-08-31 on
four PRs (#85–#88)**: the external reviewer was rate-limited on all four and reviewed
all four properly within the hour, so an automatic `qa-reviewer` fallback would have
bought four deep-tier sessions for nothing. Holding costs nothing and never skips the
verification gate — it only defers it. And **why the exit code is the only classifier**:
the text the clearance script prints quotes untrusted comment text, and a second
reading of the tick's own would re-decide what the script already decided.

**Why a terminal refusal (exit 5) asks rather than falls back silently**: it is a fact
about every future PR, not this one, so working around it per-PR hides a broken
reviewer behind a per-PR fix and the human never learns it needs fixing.

**Superseded on 2026-10-25 by the owner's revised review policy** (configurable-review-rounds
task-002): a REAL refusal — exit 1 with `class: declined`, or exit 5 — before CodeRabbit's
last round now dispatches one `qa-reviewer` in the same tick, with no ask, under `gated`
and `yolo` alike, decided by `scripts/review-next.sh`. The measurement above survives where
it applies: the "currently processing" placeholder still holds, because a QA round on it
would run QA on nearly every PR. Exit 5 is still surfaced for the human to fix the reviewer.

**Amended on 2026-11-19: `merge-path` reads every non-author thread.** A merge row surfaced
on a PR with seven unresolved threads, five from a second review bot that no `REVIEWERS` row
names, because `merge-path` was decided from round counts and clause 9 counts only the
clearing reviewer's threads. Now `review-next.sh` answers `merge-path` only when
`review-clearance.sh --threads` — clause 9's read, counting every account but the PR author —
answers 0; 6 is an `implementer-round` and an unreadable, truncated or moved-head read holds.
`required-checks.sh` asks the same read before a yolo merge. The `--merge` value is
`review-next.sh --merge-row`'s output, so the tick no longer judges eligibility. After the last
round the fixer resolves what it addressed; no re-review is asked. Step 4 still exempts an
externally cleared head from `pr-verdict-clearance.sh` exit 2 and 4 (the owner kept it,
2026-11-20), now only behind that same 0-thread read — the incident's "verdict tables unknown"
read as clear because nothing else stood behind the exemption.

**Amended on 2026-11-20: a live role session or a hand-off at the head holds the merge.** The
same incident's row surfaced while its role agent was mid-round. Liveness exists only in the
`claude agents` CLI, a 20 s-capped call, so step 4 saves ONE listing after its stop and resume
sweep (`agent-sessions.sh save`), with each task's round mark, and `merge-hold.sh` reads it
— a task whose round moved after the save (a resume in a later review round) reads unknown — no CLI call per render and no
tick-carried token, which would fail open the tick it is omitted. `working`/`blocked` hold;
`done`, `gone`, `stopped` and the other terminal words do not, and a task with no session has
nothing to hold. Unknown holds: no listing, one older than 30 minutes (one tick gap at the
documented 10-minute cadence plus a long tick), `dead`, an unrecognised word, an unresolved
spawn. A hand-off holds only when opened at the current head of a PR not yet merged: every hand-off
carries the same fixed text and many are post-merge jobs, so holding on all would deadlock the
merge they wait for — `session-handoff.sh` now stamps each `pr:` URL's head (`merged`,
`unknown`) on its note, and a note from before that holds nothing. The row is replaced by a
`⏸ held` row naming the cause. Under `yolo` the hook cannot read the CLI, so the tick records
the verdict as a receipt line at the head (precondition 6), re-written each tick; the hook
refuses it once older than 30 minutes or once a resume or dispatch note reached the task, which
is what catches a resume at the same head, and re-reads the task's hand-offs itself, offline.
Record and verify read every task naming the PR, so a PR two tasks share is judged once.

**Amended on 2026-11-21: a criteria `✗` prints on the merge row and holds a yolo merge.** The
incident's row also hid a 6 ✓ / 4 ✗ tally. `review-next.sh --merge-row` adds
`pr-body-clearance.sh --tally`'s line as a `--note` — its own parser, never a second regex, and
`criteria: unknown` when nothing readable comes back. Under `yolo` `AUTONOMY.md` precondition 3
was unenforced by script; the body's pass receipt now carries `criteria=M`, any other answer is
a fail line, and `merge-permit.sh` refuses unless it reads `criteria=0`. The hook stays offline
and the line head-keyed: step 4 re-runs the body gate every tick before a merge, so a same-head
body edit is re-read in the tick that would merge.

**Amended on 2026-11-21: an open PR based on the head branch prints on the merge row and holds a
yolo merge.** The same incident had a probe PR based on the head branch, in a repo that
auto-deletes merged heads. GitHub [documents](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/merging-a-pull-request)
that deleting a merged head **retargets** every open PR in the same repository based on it to the
merged PR's base; it does not close them (deleting a branch by hand while a PR is open does). The
incident's probe PR suffered neither: it was closed by hand about 15 hours before its base merged.
So the harm is a retarget, worded so on the row. `dependent-prs.sh` reads the setting and the
open PRs whose base is the head branch, by exact name in this repository only — a fork's head
branch lives in the fork, which no PR here can be based on, and a same-named base elsewhere is a
different branch. `review-next.sh --merge-row` prints one `--note` per dependent, and
`dependent PRs: unknown (…)` when either read fails — a note, so nothing reaches
`merge-queue.sh`'s bound. Under `yolo` both hold (D7, amending D6's failure clause): a self-merge
leaves no row to print an unknown on. Precondition 7 records the verdict at the head each tick and
the hook refuses a line that is missing, not `clear` or older than 30 minutes, which is what
catches a dependent opened at the same head. Branch protection, which can stop the deletion, is
not read: a protected long-lived head warns and holds, failing closed.

**Amended on 2026-12-13: a PR whose base is not the default branch is never `merge-path`.** A
three-PR stack had its lower PR squash-merged while the upper PR still targeted the lower
branch; the tick rendered a merge row for it and `merge-line.sh` printed a pinned command, which
would have merged into the dead stack branch with the task reading as shipped. `review-next.sh`
now checks the base once `decide()` answers `merge-path` (`judge`, in the default mode,
`--merge-row` and `--clear`; `--decide` stays the pure fact table), with two reads only then: the
repo's default branch and the PRs whose head is that base. An open same-repository PR with that
head is a stack in progress, so the answer is `hold` and nothing is routed — a retarget then
would be too early — and a `step4-hold.sh` `quota` mark retries it after 60 minutes, because the
`pr` fingerprint line carries no base. A merged one orphaned the base, so the answer is
`implementer-round`: retarget to the default branch and rebase. Every other base that is not the
default — a release branch, a lower PR closed unmerged — and any head in another repository hold
for the owner: a retarget moves no head, so clearance at that head would carry that branch's
unreviewed commits into the default branch, and `rebase-pr.sh` refuses a fork head. The round is
counted in the script (`stall-counter.sh record --blocker base-not-default`, with `--record`), so
a second one escalates instead of dispatching; it counts the answer, not the dispatch, and errs
toward the human. `--merge-row` prints `--held <task-path>=base-open|base-not-default <link>`
with the branch names as a `--note`; `build-awaiting.sh` renders fixed text for both and never
calls `gh`, and a `--merge` value for the same task path wins, the base hold riding under it as a
note, so a one-task stack still shows its mergeable lower PR. `merge-line.sh` and
`required-checks.sh` (except `--checks-only`) refuse the same base on their own reads. After the
retarget round the existing clearing path applies. Out of scope: GitHub retargets an upper PR
itself when the lower branch is deleted on merge, and the gate is silent there.

The conflict rule that step 4 states without its history: on 2026-09-13 three PRs
were presented as "merge — verified, CLEAN" while GitHub reported them
CONFLICTING/DIRTY: four sibling merges had moved the default branch underneath
them, with no commit on any of the three.

A script rebase is not counted as a stall round because counting it would let two clean
script rebases, separated by two sibling merges, reach the cap and hand the owner a
conflict nobody spent anything on (relocated from step 4 by task-073's byte cut).

<a id="stacked-dispatch"></a>
### Steps 3 and 4 — stacked dispatch, and why it is opt-in

`stacked: true` on a task, else its project, lets step 3 dispatch a `ready` task whose one
unmet dependency is `in-review` and green, on that PR's branch. **Off is the default because
a stack trades waiting for rework the owner did not ask for**: every move of the base's head
is a rebase of the stacked branch, a force-push over a branch a person may have reviewed, and
a CI run spent on a diff that is partly the base's. A base that closes unmerged leaves work
built on code that will not land. On a gated project the owner merges each PR anyway, so the
wait a stack saves is often the owner's own review latency, which a stack does not shorten.
An owner who wants the throughput opts in per project, or per task where one dependency is
slow.

**The green read is offline.** `dispatchable-ready.sh` is read by the session banner and
`tick-delta.sh check`, which never reach the host, so step 4 records one `stackable <dep>
<head> <epoch>` fact per wanted dependency (`stacked.sh record`: one open PR, mergeable,
`required-checks.sh --checks-only` green at its head, newest review not CHANGES_REQUESTED, no
unopened `pr_criteria:` slice; per login, the latest APPROVED or CHANGES_REQUESTED review, and the
newest `okf-verdict` comment, since `qa-reviewer` posts comments) and `--stacked` reads only that
file; absent, or over an hour old, is not dispatchable (D386). A wanted dependency is any
in-review one of a `ready` or `draft` stacked task, other unmet dependencies aside, so the fact
exists before a promotion or a merge in step 5 makes the task a candidate; one that is not
stackable gets a `checked <dep> <epoch>` line, and the digest owes step 4 whenever a wanted
dependency has neither line under an hour, since step 4 is otherwise named only when an
in-flight PR changes. The fact cannot see a push made after it, so step 3 runs `stacked.sh
confirm --cut`: the live judgement at the head the fact names, a fetch, and `branch:` cut at
that head and recorded as the stack's first base, or no dispatch. The banner passes no `--stacked`, so its ready count never
counts a stack. With the key absent every output is byte-identical to before, which the
unedited `tick-delta.test.sh` pins guard (D387).

**Following the base** is `stacked.sh follow`, run before `review-next.sh` on an opted-in task
only. A moved base head is a `rebase-pr.sh --onto` with an explicit lease, past the last base
head `follow` saw (`.loopd/.tick-cost/stacked-base`, keyed by branch), so a rewritten base is not
replayed, and only while that head is still inside ours, so a stack someone else moved is never
replayed twice; a base head inside ours is current only while the last head seen is inside it,
so a base force-pushed back to drop a commit drops it here too. A PR comment says so when a
person reviewed it. A merged base is replayed once, `--upstream` its
head (the last head seen when a rewrite merged unseen), and is done once its merge commit is in ours: the PR is retargeted to the default branch before the push, so CI runs there at a new
head and no clearance earned on the old base counts, and a merge-commit base, whose head stays
in history, is never re-rebased on a later tick. A conflict is exit 4, the rebase round step 4
already spends on `rebase-pr.sh` exit 3; nothing is recorded, so a round that never runs is
retried, and the merge commit or base head inside ours is what marks it done. A base closed unmerged sets `status: blocked`, its
`last_blocker` naming the branch, the PR and the base head, both kept: the loop cannot write
`ready`, because the bundle's commit guard refuses an agent's added `status: ready` (the
two-human-authority guard), so the owner's unblock returns it. The resume runs `rebase-pr.sh
--onto <new base> --upstream <that head>` on the one PR and rewrites its `Stacked on` link (D387,
as amended by task-073's Q6), noted under `# Notes`. `follow` acts on a closed base only while the PR is still based on it.

**Merge order is unchanged.** `review-next.sh` answers `hold` while a PR's base is another
open PR's branch, under `gated` and `yolo` alike, so a stacked PR never merges first. Under
`yolo` the base of an open stacked PR stays an owner merge through `AUTONOMY.md` precondition
7, unchanged (D382): `dependent-prs.sh` holds a PR while an open PR is based on its head and
the repo deletes merged heads, where GitHub would retarget the stack and a squash would carry
the merged commits again. Where merged heads are kept that precondition clears, no host
retarget happens, and `follow` retargets and replays the stack on the next tick.

<a id="step-5"></a>
### Step 5 — why ONE script deletes a worktree, and pruning is still report-only

The scan-based version of worktree removal destroyed three running agents' worktrees
before it was deleted, and the states are genuinely ambiguous — a branch with no
commits of its own is indistinguishable from a live dispatch that hasn't committed yet,
and a detached HEAD's commits are on no branch ref at all.

`reclaim-worktree.sh` is the one exception: record-driven removal of a single path the
task itself named. It was retired with the migration to a `WorktreeCreate` hook
(ai-bridge-v3/task-032) on the expectation that `WorktreeRemove` would reap the tree, and
**it never fired** — measured 2026-09-14 on 2.1.270, 5 sessions, 5 trees, 0 events, and
still 0 since. Report-only therefore cost something real: 42 worktrees registered on one
machine on 2026-10-02, 12 of them stale leftovers from SIGKILLed harness runs, 68 MB. So
the script is back (seed-gaps-and-worktree-cleanup/task-004), with the guards it had plus
two the critique measured as missing — ignored content, and a live process in the tree —
and minus the mtime veto, which cannot fire usefully on this path. The reasoning per guard
is `docs/conventions.md` invariant 7.

**It is not the pruner's flag coming back.** The pruner scans a directory and infers which
worktree is finished; that inference is the incident. Reclaim reads a record the
dispatching PM wrote and removes exactly the one path in it.

`prune-worktrees.sh`'s liveness check (`PRUNE_ACTIVE_MINUTES`, default 120) is a
best-effort backstop: an agent that is thinking, waiting on review, or running a long
command writes nothing for longer than the window and then looks idle. The tick's own
in-flight count is the primary guard, which is why the prune waits for it to be zero.

**A task's own finished session is stopped, and the tree retried, without the human.** On
2026-10-15 reclaim refused two merged tasks' trees because each still held its last
round's idle `claude bg-spare` process (the daemon retires one after ~60 min), and the tick
turned that into a "remove these worktrees" item. A `done` task owns its session as much
as its tree, so step 5 runs `claude stop <short>` on the one session the task records —
`~/.claude/daemon/roster.json` is the readable pid↔session evidence, since `claude agents
--json` rows carry no pid — and reclaim answers exit 4 when that session is all that is
left. Measured 2026-10-16: `stop` on a session with no process prints `stopped <short>`,
exit 0, so it is safe to run unconditionally; on a live one it kills the process and drops
the roster entry. **Since 2026-10-21 the stop does not wait for a roster process**: a done
task's session that was `blocked` with no live worker (task-009 of one bundle, six PRs
merged) stayed `blocked` and became a human `claude stop` item, so step 5 now stops any
done or cancelled task's session that has not ended, through `session-handoff.sh`.
**A dead session no task owns is swept too (2026-10-31).** `view` showed them as
`unattributed` and the status line as `N dead`, and nothing stopped them. `session-sweep.sh`
stops what `agent-sessions.sh dead-ids` selects, and the selection carries the risk: no live
pid on the row **or** in the roster, no task records the session or its `cwd` (a session in a
task's `worktree:` is that task's), a `cwd` under the bundle root — never the shared worktree root, which another bundle's
sessions sit under, and never a row with no `cwd` — older than 10 minutes (the spawn race,
before a row has a pid) or 24 hours when `blocked` (a day to `claude attach`), and no stop at
all when no row carries a `pid`. At most 20 a tick. **Since 2026-11-17 it also selects a dead
session in a worktree only `done` or `cancelled` tasks record** — every QA round left its
`qa-review-*` session there, recorded by no task, and six merged PRs' sessions read `6 dead`
until a human stopped them. Past 10 minutes, with no 24-hour wait: a done task's PRs are
merged, so the round has no work left, and `claude stop` keeps the transcript. A worktree an
open task, or one with no readable `status:`, also records stays that task's. The worktree must sit
under `worktreeRoot` and be gone or still on the done task's `branch:`, since another bundle's
task can hold the same `<worktreeRoot>/<task-id>`; an unreadable task file selects nothing.
**Since 2026-11-02 it also stops what is resident, and runs on every tick.** One bundle
counted 10 rows `state: done` with a live process (6 reaped ticks, ~5 GB) and a role
session idle a day after its PR merged; neither reaper reached them. `stop-ids` adds three
classes: `finished` (terminal, live pid, unrecorded, `cwd` under the bundle root and not
the worktree root — a done task's own row is `session-handoff.sh`'s), `idle` past
`maxIdleMinutes` (absent ⇒ 120) and `busy` past `maxBgRoundMinutes` (absent ⇒ 240; `0`
turns either off), both clocked from the transcript
(`startedAt` counts idle days; a `tool_result` is not a new round) and both only for a
session an open task records. A row with no `kind` or no `state` is never selected — the
human's interactive session carries no `state`. **Since 2026-11-18 a fourth class, `stalled`,
comes first**: an idle session whose last turn and whose newest open PR's head commit are both
older than `maxStalledMinutes` (absent ⇒ 30), with no child in flight, no required check pending
at that head and not a `qa-reviewer`'s. One observed round sat 50 minutes on an unanswered
review thread while five ticks called it working. The heads are `tick-delta.sh`'s own PR read,
saved under `.tick-start/heads` and removed before each read, so a failed read stops nothing
early. The sweep counts each stop with `stall-counter.sh` (`pr head still <sha>`, so a new head
restarts the count), escalates at `maxStallRounds`, and step 4 resumes the session once with no
`AWAITING.md` row: the stop was the whole fix in the observed case, and a do row would have
parked it on the human. A pending reviewer does not exempt it — that was the observed case.
The IDLE fast path runs it too, and
`tick-reap.sh` never does: the launcher's reaper answers only for its own tick. **The core
prompt's step-5 pointer names it, not only the step file** — the first 4.3.0 tick reflected
no merge, never opened `step-5-reflect-merges.md`, and left a reaped tick live (2026-11-02).
Reclaim's allowlist gained ONE path the same day, `.husky/_/` — husky's generated,
self-ignoring hook shim, the one entry holding that tree back (the other 27 ignored paths
were `node_modules`). A path, not the `.husky` component: the rest of `.husky/` is the
human's, and a `.env*` file is refused even inside the shim.
Reclaim never runs `git clean`; the `clean -fdX` it prints for a human is limited to the
named entries, so a `could not lstat` under `node_modules` cannot reach it.

<a id="step-7"></a>
### Step 7 — why an idle tick sweeps the knowledge base

Measured 2026-09-07 across three bundles on one machine: `build-kb-index.sh --check`
reported **35**, **54** and **640** errors. None was on anybody's path. The two existing
cataloguer triggers both hang off work landing — a reflect, or a closeout — so a
`knowledge/` broken by a hand edit or an old seed port stays broken until a human runs the
checker, and nobody runs a checker they have no reason to suspect. The tick that dispatched
nothing is exactly the session with capacity to spend, so the trigger is *idleness*, not a
cadence: no timer to drift, and no cost on a tick that had real work.

**Why a script and not four sentences.** The decision has four conditions (idle, at least
one ERROR, no cataloguer in flight, a slot under `maxAgentsInFlight`) and the loop is
idempotent — a tick re-reads the bundle and has no memory, so a condition it evaluates from
its own reading is one it can evaluate differently next tick. `kb-sweep-due.sh` makes the
answer a single exit code, and `tests/kb-sweep-trigger.test.sh` drives it against fixtures
in all four directions. The alternative shape — the PM running `--check` itself and judging
— is the one this repo has already paid for under "a rule with no reader is not a rule".

**A clean check is cached, because the walk outgrew the tool.** `build-kb-index.sh --check`
forks per file; on 2026-11-02 it took 31–35 s over 379 docs on an idle machine and about
128–155 s with three role agents running, past the Bash tool's 120 s, so the tool
backgrounded it and the tick closed UNKNOWN on a sweep that was due. Every walk is
stamped — one file, `.loopd/.kb-check-stamp`, holding the walk's time, its error count and
its error list, its mtime cut before the walk so a doc edited mid-walk is newer than it.
A clean stamp holds until something changes. One with errors also expires after
`kbSweepIntervalHours` (absent ⇒ 24): a bundle that is never clean (alteos, 67 s a walk,
2026-11-07) used to walk on every eligible tick. Inside the interval the probe exits 1 and
prints `KB SWEEP CACHED: <n> error(s)` for the report, so the errors stay visible without a
walk or a cataloguer; at expiry it walks and dispatches as before. The interval runs on the
epoch inside the stamp, never its mtime, which the change gate owns. Any file or directory
under `knowledge/` newer than the stamp (a deletion moves its directory's mtime) or a newer `build-kb-index.sh`,
`bundle-paths.sh` or `plugin-name.sh` re-walks;
a future-dated stamp is discarded. A file restored with an old mtime (`cp -p`, `rsync -a`)
is not seen and is out of scope. The step also gives the call a 300000 ms Bash timeout: the
PM holds no Monitor, so a backgrounded probe is one it cannot wait for.

**Warnings are deliberately outside the trigger.** The same measurement found 285 warnings
against 35 errors; most are bundle-relative links that resolve to nothing, and chasing them
is a task with its own scope. Errors mean the index and the documents disagree, which is a
defect with one correct fix. A trigger that also fired on warnings would fire on every
bundle, permanently, which is a trigger that means nothing.

<a id="step-8"></a>
### Step 8 — curation, the queue, the board, and the lock

**Three calls, because the render sits between them**: `tick-end.sh close` runs the outcome
count, the close line, the commit by path, the pull (a still-dirty tree through the same
stash), the push and one re-pull and retry; `tick-end.sh render` writes the queue, the snapshot, the
metrics and the board in one call; `tick-end.sh record` takes the fingerprint after them. The render
was five calls, each a turn of its own (tick-cost-reduction/task-001).

**Why the open line is no longer rewritten, and why a script writes the close.** Until
ai-bridge-v3/task-001 step 8 *replaced* the `open:` line with the closed summary, so the
one number the ledger was already carrying — when the tick started — was destroyed at the
moment it became useful, and 136 lines yielded 6 measurable pairs. The close line is now
appended beside the open one at the same timestamp, and the wall duration is the pair.
The three usage numbers ride on it (`subagent_tokens`, `tool_uses`, `duration_ms`, exactly
as the completion notification hands them over) in a form `tick-delta.sh record --close`
composes and the model never types — a number a model formats is a number nobody can sum
later. The tick NAMES the entry it closes (`--tick <its own open timestamp>`) rather than
taking the newest open one: two loops on one `log.md` — the case a missing `.tick-lock`
allows — would otherwise let the first to finish close the second's entry under its own
summary, and an unnamed close is refused when two are open rather than guessed. The same three go on each task per dispatch, and their sum against the merged PR at
reflect time; `agent-usage.sh series` reads those two surfaces and nothing else. **Tokens, never money**:
there is no price table here to maintain and no USD figure anywhere in the feature, so a
reader who wants money converts it with today's prices rather than last quarter's.

**Why the ledger close line is reconstructible, not descriptive**: "Refined two tasks,
dispatched work" is useless to the next tick; "dispatched task-004, task-007; reflected
task-002 merged" is what a successor reads instead of its own memory (see
`/loopd:dispatch` step 2). Since facts-from-code task-002 the ids and counts come from
`tick-outcome.sh`, not the model: it reads this tick's task-doc `status:` edits, uncommitted
and in its own `project-manager` commits since the digest base, skips what was dirty at tick
open, retracts a move the tick rolled back, reads the PRs of tasks moved to `done` in one
`pr-states.sh` call, and leaves a ` · facts:` fragment that `record --close` appends itself —
so a summary cannot forge a count, and a missing base, a base `HEAD` does not descend from or
a move only a merge commit carries prints `unknown`, never 0.

**Why the sync re-checks the tree instead of trusting the commit**: `commit-as.sh`
commits only the paths named — the entire point of the explicit-path rule — so a
sibling agent's edits are still sitting in the tree after the tick commits. "I
committed, therefore it is clean" is false here. And a tick that commits and never
pushes is invisible to the other clone, so on a shared bundle the work only
half-happened — the divergence grows quietly until someone hits a conflict.

**Why `🧰 grant` has a glyph of its own**: an `open_questions` entry that asks for a
tool, an install, a credential or an access grant — an agent hitting a capability gap,
per `CONVENTIONS.md` → "The middle rung NEVER BLOCKS" — reads identically to a question
otherwise, so a request to install a CLI looks like a question the human can dispose of
by typing a sentence, and it sits in the queue while they wait for a question that was
never being asked. The reply mechanism is the same; the glyph changes what the human is
being asked to *do*, not how they answer. A new verb is free; a new marker is not — the
glyph sits *after* the `* ` that `session-banner.sh` greps for.

**Why nothing invents a queue item**: a fabricated row sends the human to approve or
merge something that isn't there, which costs more trust than a missing row costs
time.

**Why the snapshot is written by the script and never hand-assembled**: hand-written
JSON drifts from the field allowlist, and that allowlist is a data-governance boundary,
not a format.

**Why the board renders to a local file** — the publish path's history — is
[#launcher-no-publish](#launcher-no-publish). The render's three load-bearing details:
`--standalone` is required because a file opened straight in a browser needs the
`<!doctype>`/`<html>`/`<head>`/`<body>` wrapper no host supplies any more; the path is
the one `board-serve.sh` already serves and `/loopd:init` already gitignores, so the
tick and the server share one board rather than two; and there is no markup flag to
pass — the kanban page was deleted and the renderer refuses the flag that used to
select it **by name**, so a stale command exits 2 and renders nothing rather than
quietly writing the other page. "Say the path, never that it is live": a rendered file
is only as fresh as the tick that wrote it, and its masthead timestamp is what says how
stale.

**Why a tick releases no lock, in every case.** The only lock a tick can be running
under is the launcher's, printed `adopted:` at Step 0.5, and the launcher's reaper
releases it on the next fire once the tick's close is committed and its turn is over, or
`closeLingerMinutes` (absent ⇒ 10) after the close commit; releasing earlier would free the
lock while the tick is still pushing. A tick that held (exit 1), one handed a claim it could not attribute (exit 2),
and one refused as a resume (exit 4) all release nothing too: that lock belongs to the
tick still running, or to the human the script handed the decision to, and deleting it
re-opens the double-dispatch the lock exists to close. There is no longer a case where
a tick created its own lock — creating one is exactly what Step 0.5 refuses.
`scripts/tick-lock.sh release` stays unconditional and holds no identity, because it is
**the human's override**; it is not the tick's to run at the end of a tick.

**Moved out of the prompt (2026-11-08).**
- A done project was skipped in step 1 and is never curated.
- Without `--tick` the script closes the only open entry and refuses when there are two —
  and two open entries is exactly where guessing closes the other tick's entry under your
  summary. The script owns the `usage …` form; with no numbers the line closes without
  them, as it always did. A ledger line never carries a path under `~`. An IDLE tick has
  no open entry, so the script would correctly refuse.
- The close puts nothing in `AWAITING.md` because no human decision unblocks it, and the
  queue holds only what one does.
- `kb-sync.sh commit` regenerates the index, commits as the human with the tool as
  co-author, pushes and retries once; if it stops, it says so and leaves no rebase behind.
- An idle fast-path tick records the fingerprint too: its probe proved the record current
  *before* its own ledger commit moved `HEAD`.

<a id="output"></a>
### Output — the report shape, and why its order check is only a detector

Relocated from the prompt on 2026-11-08. The first refusal sends the tick back with the
reasons to rewrite. A path the human has to go and find is a step before the step. No
tick prints two cost lines: `tick-reap.sh` is the one producer and `report-clearance.sh` refuses one in the report (`cost`); tokens, never money, because there is no price table anywhere
in this loop and converting is the reader's business. The steps taken and the
alternatives rejected go in the task document, the commit message or a `Finding`.

**The order check is a detector, not the rule.** The rule is dependency. `first`,
`before`, `once` and `after` are the cheap detector for the common case — `first` below
item 1, `before <X>` below the item `<X>` names, `once <X>` or `after <X>` above it,
matched on shared words. An inversion that uses none of the four words clears, and loopd's
tests pin exactly that as a known miss: a clear report is not proof the order is right.
The imperative, why and one-action checks are detectors in the same sense.

---

## The objective layer

<a id="objectives-optional"></a>
### Why `objectives/` is optional, and how to opt in

The 2026-09-01 strategy promised objectives would be "simplified — optional". This is
that, and the reasoning is the owner's, 2026-09-06: *"most of the cases, projects are
kind of self-contained and the objectives of the projects are part of the project MD.
Then we create the next version of a project or the next iteration, so having this
overarching objective seems useless."*

The 2026-09-05 audit agrees from the other side. The one live objective sat `achieved`
on criteria nothing could ground, and the replatform project — nineteen merged PRs —
was linked to no objective at all. A required field that is either unsupportable or
skipped is not measuring anything; it is a form.

So the anchor moved down one level. A project carries its own `success_criteria`
(`SCHEMA.md` → "Where a project's success is measured"), `objective:` stays optional,
and `objectives/` is the **opt-in layer for a goal that outlives one project** — several
projects serving one measurable end. `/loopd:init <dir> --with-objectives` creates
the directory; a plain stamp ships none, and an existing `objectives/` is data the
stamp never touches.

**What did not get weaker is the measurement.** The human reviewing progress grounds the
objective's criteria where there is one, the project's own where there is not, and a
project carrying neither has **"no criteria"** — a finding, never a silent pass.
Deleting the layer without that clause would have deleted the counter-metric with it.
