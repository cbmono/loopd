---
type: Reference
title: OKF Producer Types & Status Reference
description: Custom concept types and the task lifecycle used by this control panel.
timestamp: 2026-06-18T00:00:00Z
---

OKF defines no task/project/objective/agent constructs — they are
producer-defined extensions. This document is the contract for the custom
`type`s and frontmatter fields used in this bundle. All consumers must tolerate
missing optional fields and unknown keys (per the OKF spec).

> **Seed file — copied once, then yours.** `/loopd:init` copied this file into the
> bundle from the `loopd` plugin; the bundle owns it from then on, so your edits stay
> and this copy drifts from the template until `/loopd:init` 3-way merges a
> later template change onto them. Instance-specific values (`<org>`, the clone root, the
> author identity, team routing) live in `instance.config.json` and this instance's
> `CLAUDE.md` — never hardcode them here.

# Validation

`scripts/validate-bundle.sh` enforces this document. Run it after any structural
edit, and always before closing a project:

* every concept document carries `type`, and a `status` from its type's closed enum,
  and a `timestamp`;
* every knowledge document carries a `provenance:` from `machine | mixed | human`;
* every **frontmatter** reference (`objective:`, `project:`, `phase:`, `depends_on:`)
  resolves. Body prose is not checked — a body may cite a closed project as history;
* `artifacts:` may name a deliverable that is not written yet, so it warns.

Two fields the v2 plan asked for and the data rejected: **`id`** (the file path is
already the identifier, so a second one can only drift from it) and renaming
`timestamp` to **`updated`** (OKF names the field `timestamp`; renaming diverges from
the spec this bundle follows). Neither exists in any instance and neither is required.

**Concept documents live only in the schema-defined locations** — `objectives/*.md`
(the directory is optional; a bundle with none is valid),
`projects/*/project.md`, `projects/*/phases/*.md`, `projects/*/tasks/*.md`,
`knowledge/<kind>/*.md`. `index.md`, `log.md`, `knowledge/vocab.md`, `sources/` and
`deliverables/` are navigation and content, and carry no frontmatter by design. (`knowledge/<kind>/` is
a shape, not a list of names — a fifth kind directory is validated the moment it
exists, which is how `knowledge/references/` was already covered.)

# Which document wins

Several documents instruct an agent, and two of them will disagree one day — one was
edited and the other restated it. This table says which one is right, per concern.
Every other document may **restate and point**, never redefine.

| Concern | Authoritative document | What the others may do |
|---|---|---|
| Document shapes, frontmatter, enums, the task lifecycle, and **what a bundle contains** | `plugin/seed/SCHEMA.md` — this file | restate and point: `docs/schema.md`, a skill's precondition, an agent's probe |
| How a role agent behaves in a target repo (branches, commits, PR size, tests, reporting) | `plugin/seed/CONVENTIONS.md` — the core, which wins over its own detail | restate and point: `plugin/seed/conventions/*.md` (the reasons and edge cases, opened by heading), `plugin/seed/CLAUDE.md` § "Conventions for role agents", `plugin/agents/*.md` |
| What one role holds and refuses (tools, scope, exits) | `plugin/agents/*.md`, one file per role | route and point: `plugin/seed/agents/index.md` is the routing reference |
| The tick's steps — what a PM tick does, in which order, and what each step reads | `plugin/tick-steps/*.md` | launch and point: `plugin/skills/dispatch/SKILL.md` is the launcher, `plugin/agents/project-manager.md` the loop |
| A skill's preconditions, arguments and scope | `plugin/skills/*/SKILL.md`, each for itself — except what it asserts about the bundle, which is row 1's | — |
| This instance's own instructions (how work flows here, what the human does) | `plugin/seed/CLAUDE.md`, as this instance has edited it | — |
| Human-facing explanation — why a rule exists | `docs/*.md` in the template repo (cbmono/loopd) | carry the rule and point: the template's `CLAUDE.md`, `.claude/rules/*.md` |
| Prohibitions on editing the template itself | the template's `CLAUDE.md` and `.claude/rules/*.md` | explain: `docs/conventions.md` holds the why, never a second rule |

**On a contradiction, fix the non-authoritative document** — the minimal edit that makes it
restate or point — and **never ask** the human which one is right: this table already
answered. A document no row names has no owner, so add the row before the document;
`tests/authority-table.test.sh` in the template fails on a document outside every row.

# Schema

**Frontmatter lists — the one rule.** A NON-EMPTY `acceptance_criteria`, `open_questions`,
`answered_questions`, `decisions`, `acknowledged_decisions`, `depends_on`, `deliverable_paths`,
`open_caveats` or `advisor_notes` is a YAML block sequence: one quoted entry per line, indented two spaces under its key. An
EMPTY one stays `[ ]` on the key's own line, because a block sequence cannot express empty.
Flow form (`key: [ "a", "b" ]`) still reads correctly forever; it is just no longer written.

```yaml
acceptance_criteria:
  - "<first testable outcome>"
  - "<second testable outcome>"
open_questions: [ ]
```

## type: Objective  (`objectives/<slug>.md`) — an OPTIONAL layer

**Most projects need no objective.** A project is normally self-contained and carries its
own `success_criteria` (below); the next iteration is the next project. An `Objective` is
for a goal that **outlives one project** — several projects serving one measurable end. A
bundle that has no such goal ships **no `objectives/` directory at all**, and nothing
requires one: `/loopd:init <dir> --with-objectives` creates it the day you want the
layer, and an existing `objectives/` is never touched.

```yaml
---
type: Objective
title: <short goal>
description: <one line>
status: active | paused | achieved | dropped
success_criteria: [ "<measurable signal>", ... ]   # optional but expected for `active` objectives — the anchor the human reviewing progress grounds against; an active objective without it has none. MEASURABLE: name the command and today's number, never "faster" or "better"
timestamp: <ISO 8601>
---
```

## type: Project  (`projects/<slug>/project.md`)

```yaml
---
type: Project
title: <project name>
description: <one line>
original_request: "<what the human asked for, verbatim, on one line>"   # optional (older bundles lack it, and `validate-bundle.sh` emits no diagnostic for its absence). WRITTEN ONCE AT CREATION, NEVER REWRITTEN — not by refine, not by any tick step, not by a role agent, not by closeout. `/loopd:new-project` writes it from the owner's one-line description, as a quoted single-line YAML string (a multi-line ask collapsed to one line). Why: `title`, `description` and `# Context` are DERIVED from the ask, and refine bakes answers into `# Context` in place, so the human's own wording otherwise survives nowhere — and on an instance shared by two humans the reviewer must be able to see what was actually asked, not what the loop made of it. Same rule as every other document field: **no customer PII** — it persists for the life of the repo.
kind: build | research                # build = ships code via PRs (default); research = produces in-bundle deliverables
stacked: true                         # optional: its tasks' `stacked:` default (Task below); absent ⇒ off
objective: /objectives/<slug>.md      # optional: link up to the objective it serves, WHEN one exists. Omit it and this project's own `success_criteria` are its anchor — see "Where a project's success is measured" below
success_criteria: [ "<measurable signal>", ... ]   # optional: this project's own measurable success. Same rule as an objective's — name the command and today's number. What the human reviewing progress grounds against when there is no `objective:`
need: <who needs this, and what breaks for them if it never exists>   # THE VALUE GATE, all three keys: should this exist at all. Written on BOTH kinds, always — present is required, filled is not. See "The value gate" below
cost_of_not_doing: <what the need above costs if it never ships>      # the answer that makes "not now" a real option
no_owner: <who is allowed to say no>                                  # NOT the negation of `owner:` — the human who may stop this project. A decision with no owner is a trap
timebox: <N>d | <N>w                  # optional, and absent on almost every project. PERMISSION TO STOP: this project is an experiment, and ending it when the box runs out is the plan, not an admission. A duration measured from this file's `timestamp:`. Inert until something reads it — see "Time-boxed projects" below
continued: <YYYY-MM-DD> <n>           # optional, WRITTEN BY THE HUMAN as the answer to the continue checkpoint: the date they said "continue" and how many tasks were `done` then. Copied from the `AWAITING.md` row, which prints it. Re-arms the question from that point — see "The continue checkpoint" below
non_goals: [ "<what this project deliberately does not do>", ... ]   # optional, PROJECT ONLY — there is no such key on a Task. Short strings, so a role agent does not gold-plate and a reviewer can say "that was ruled out". Not validated, and `/new-project` never asks for it. A decision that recurs across projects belongs in a `Finding` (`knowledge/`) instead, because a project's frontmatter leaves with the project.
decisions: [ "D<n>: <decision> — alternatives: …; why: …; reversible: …", ... ]   # optional, written by refine (step 2): one entry per technical choice `original_request` did not state — technology, topology, data model, consistency or caching, security model, external dependency — and overload behaviour: every queue, buffer, cache, connection pool, retry budget or in-memory map the project adds or changes the load on gets one stating its bound and what happens at it (dropped, refused, delayed, or unbounded on purpose), whatever its reversibility. Naming a file or a function is not one. A recommendation the installed autonomy mode took for an open question (`yolo-default.sh`) is one too, opening `D<n>: yolo default (<task>) [class: <tag|unclassed>]:`. ONLY UNANSWERED entries: each renders one `👀 review` row in AWAITING.md, ending `(recommended: ok)` — the entry is the recommendation — and the owner answers with `answer.sh <project.md> D<n> ok | --text <overturn>`, which appends ` --- <answer>` on the same line — ` --- ok` or ` --- ack` acknowledges, any other answer overturns it. Never hand-edited: `fold-answers.sh --keys decisions acknowledged_decisions` moves and appends. No validator checks the entry text, as with every free-text list. **No customer PII.**
acknowledged_decisions: [ "<ISO 8601> by <login> · <entry verbatim>", ... ]   # flat, not machine-read history, the `answered_questions` of `decisions:`: EVERY answered entry moves here, acknowledged or overturned, with its answer verbatim, so nothing re-folds and nothing is deleted. An overturn is folded into the affected tasks by the same tick and recorded as a fresh `D<n>`. Created on the first move. Read by `qa-reviewer` beside `answered_questions`.
advisor_notes: [ "<ISO 8601> · <the concern, as a question> · saw: <task ids>", ... ]   # optional, PM-managed, BUILD only: the `plan-architect` PROJECT critique's receipts (tick step 2), each ending ` · saw: <task ids>` — one entry per concern, or `<ISO 8601> · advisor: project critique — no concerns · saw: …`, or `<ISO 8601> · advisor: project critique — not run (<reason>) · saw: …`. NOT A GATE, as on a Task. Unlike a Task's, entries STAY after triage: the newest one's `saw:` list is what the rerun rule reads. Triage is one `* <ISO 8601> triage: …` line under the project's `# Notes`; a concern dated after the newest such line is untriaged, which `tick-delta.sh check` reports. Escalation goes to the named tasks' `open_questions`, never to `decisions:`.
target_repo: <org>/<repo>             # BUILD only: default repo for this project's tasks (<org> from instance.config.json). Omit for research.
deliverables: [ "<artifact>", ... ]   # RESEARCH only: what this project produces, e.g. "tech landscape per domain (md)", "exec summary deck (marp)"
autonomy: gated | <mode>              # optional (default gated). gated = the human promotes `ready` AND merges — both gates absolute. Under `yolo` the tick promotes a `yolo-clean` draft through the companion's `yolo-promote.sh`. Only a human writes this line (`commit-as.sh`). Any other value names a delegated-authority mode defined in `AUTONOMY.md`, and is INERT unless that file exists (absent ⇒ gated). See "Delegated authority" below.
clis: [ <name>, ... ]                 # optional: external CLIs/integrations this project's agents may use (e.g. render, supabase). A declaration — agents still verify a CLI works before relying on it. `/new-project` never asks for it — an explicit clis= flag is recorded, on either kind.
browser: off | claude-for-chrome      # optional (default off). claude-for-chrome = agents may drive the browser via the claude-in-chrome tools when present — background role agents included, each with its OWN tab group (not the human's tabs), so navigate explicitly. GRANTING IT GIVES AGENTS READ ACCESS TO EVERY SITE THIS HUMAN IS LOGGED INTO in that browser; browser WRITES ask first unless the project's autonomy delegates them, which is what makes granting it defensible. Absent tools = degrade, don't fail. Writes follow the project's autonomy (AUTONOMY.md). See "Browser access" below.
inputs: later | now                   # optional (default now). later = the human will add input files to `sources/` before work should start: refine skips the project's drafts and AWAITING.md shows one `📥 inputs` row, until `sources/` holds a file other than README.md — then the next tick sets `inputs: now` and refines from them — or the human sets `now`. Gates REFINEMENT only. Read and written only by project-inputs.sh, which checks file PRESENCE, never contents.
owner: <github-username>              # optional: which human's work this project is, on an instance shared by more than one. A GitHub USERNAME, never an email. Absent ⇒ nobody in particular, so it is this clone's — see "Ownership on a shared instance" below. Gates dispatch and makes the project read-only for any other clone's tick; never promotion.
retain: true                          # optional (default absent = false). Closeout KEEPS this project's folder instead of `git rm -r`-ing it. Governs the FOLDER ONLY — not the tasks, not the status: a retained project still ends `status: done` with every task terminal. See "Project & objective completion" below.
deliverable_paths:                    # WRITTEN BY CLOSEOUT, not by hand. Bundle-relative paths, resolved once from each task's `artifacts:` and verified on disk at closeout. `[ ]` means closeout looked and found none.
  - "/projects/<slug>/deliverables/<file>"
status: active | paused | done        # paused gates DISPATCH only, never a task rewrite — in-flight work and merges continue; resolved by project-paused.sh.
timestamp: <ISO 8601>
---
```

**The value gate (`need:`, `cost_of_not_doing:`, `no_owner:`) is not `success_criteria`.**
`success_criteria` answer *how will we know it worked*; these three answer *should it exist
at all*. A project can have excellent criteria and no business existing, which is the
failure these record — so they are never merged into `success_criteria`, and refine never
rewrites one as the other. `/loopd:new-project` writes all three keys **on both kinds**, every
time — inferred from the description where it says so, else empty, and never asked unless
passed as `need=` — because they describe no machinery, so the build/research asymmetry does
not reach them, and a speculative research project is where they bite hardest.

**Present is required; filled is not.** An empty value is a legal answer and the honest one
for a prototype — `need:` with nothing after it reads *"nobody yet, this is an experiment"*,
a question asked and answered, where an **absent** key means it was never asked. Prefer the
candid sentence to the blank: `need: nobody yet — an experiment` says more than either.
Nothing validates this. `validate-bundle.sh` emits no diagnostic for a missing one at any
severity, and must not grow one: every project created before these keys existed lacks all
three, so the check would be noise on day one for 100% of them.

**Time-boxed projects (`timebox:`) are allowed to die.** Building a prototype is not
the failure; continuing one is, because each extra month makes stopping look like an
admission that the last one was wasted. A project meant as an experiment says so up front
with `timebox:`, so ending it on time is the plan. The field grants permission to stop.
It is not a label.

* **Grammar:** a positive whole number of days or weeks — `14d`, `6w` (`^[1-9][0-9]*[dw]$`).
  Anything else, empty included, is not a time-box: a reader treats it as absent, and says
  so when the value is non-empty, rather than guessing.
* **Measured from** the project's `timestamp:`, which `/loopd:new-project` writes once at
  creation and which nothing in the machinery re-stamps (the board already reads it as the
  project's creation date). Editing it moves the origin, so on a time-boxed project it is
  edited only to restart the box on purpose. The clock **keeps running through
  `status: paused`**: a pause stops dispatch, not the calendar.
* **A duration, not a date, a boolean or a `kind:` value.** A boolean cannot say *when*, and
  a `kind:` value would cut across build/research. A date names the same deadline but drops
  the size of the box, which is the decision the human actually made.
* **Absent is the default and means nothing changes.** No duration is inferred, and no
  project is time-boxed implicitly. `/loopd:new-project` never asks for one. It records
  one only from an explicit `timebox=` flag.
* **Inert until read, and read by one thing.** No dispatch gate, no filtering and no board
  change. Its one reader is the continue checkpoint below, and only on a bundle that sets
  one of its keys: there, a time-boxed project is asked when its box runs out, sooner than
  the bundle's own threshold. `validate-bundle.sh` does not check it, and
  `write-snapshot.sh` does not carry it into `SNAPSHOT.json`. `tests/timebox-inert.test.sh`
  holds that on an unconfigured bundle.

**The continue checkpoint asks once whether a running project should continue.**
`plugin/scripts/continue-checkpoint.sh` names each active project that has crossed a
threshold, and `build-awaiting.sh` renders one `⏳ **continue**` row for it. Closeout asks only
when every task is terminal, so a project that never finishes was never asked at all.

* **Opt-in.** Two tracked keys, `continueAfterTasks` (tasks `done`) and `continueAfterDays`
  (days since `timestamp:`). **Both absent ⇒ off: no row, ever, and no `timebox:` is read.**
  There is no default. A value that is not a positive whole number counts as absent.
  Measured on one bundle's 16 closed projects: fix-sized ones closed with at most 15 tasks
  done and programmes with at least 24, and none lived past 19.4 days. So `16` and `20` are
  past every closed small project. Measure your own history before copying them.
* **Every active project, and a time-boxed one sooner.** A project is due when either key
  is crossed or its `timebox:` has run out. A label is not needed to be asked. `paused`
  and `done` projects are never asked: a pause already answers it. A project whose tasks
  are all terminal gets the `🏁 close` row instead, once `closeAfterDays` has passed
  ("Closing a finished project after a delay").
* **Report-only.** It never pauses, closes or deprioritises a project, and it rewrites no
  document.
* **Once.** The row stands until the human answers, like every other row. It is one row,
  never repeated. **Yes** = paste the row's `continued: <date> <n>` line into `project.md`.
  That is tracked frontmatter, so both clones of a shared bundle read it. **No** = pause or
  close the project. **Re-armed** by the same thresholds, counted from the answer: days from
  its date, tasks `done` beyond its `<n>`, and the time-box from its date. An unreadable
  `continued:` is no answer, so it asks.
* **Who decides, and whose queue.** The row names `no_owner:`. If that is empty, it names
  the login on the project's **Project added** entry in the root log, then `defaultOwner`.
  The row lands in the queue of the project's `owner:`, through the same `task-owner.sh`
  filter every row takes. So a shared bundle shows it once.
* **A stalled project still gets asked.** The idle fast-path fingerprint carries the due set
  (`tick-delta.sh`), so a project that crosses a threshold makes the next tick a full one.
  `tests/continue-checkpoint.test.sh` holds every point above.

**Two kinds of project.** `kind: build` (default) ships changes to a product repo
as PRs, executed by role agents — the full `draft → ready → dispatch → PR → merge`
loop. `kind: research` produces **deliverables inside this bundle** (markdown,
marp/pptx decks, assets) — strategic/discovery work that has no `target_repo` and
opens no PRs, and is often the **entry point** whose conclusions graduate into
`knowledge/` and spawn new objectives and build projects. Research artifacts live
under `projects/<slug>/deliverables/` (one file per chunk — e.g. per domain/team).
Research tasks are **human-driven**: the PM refines and tracks them but never
dispatches them to role agents (see the lifecycle note).

**Where a project's files live.** `projects/<slug>/` holds `project.md`, `tasks/`,
`phases/`, `log.md`, `index.md`, `sources/` (inputs gathered for the work) and
`deliverables/` (what a human or a later task consumes, on **both** kinds — tracked and
pushed). **`deliverables/local/` is ignored, never pushed** (`/projects/*/deliverables/local/`
in the seed `.gitignore`): customer data, ticket exports, anything PII-adjacent that must
not reach GitHub. `CONVENTIONS.md` → "Where files go" says which file goes where.
A **build** project may also hold **`design.md`** — optional, written by the PM at refine
(`step-2-refine-drafts.md`), never on a research project. Its frontmatter is `type: Design`,
`timestamp:` and `tasks:`; the shape is under `## type: Design` below.

**Retention (`retain: true`) is research-shaped, for a structural reason.** A build
project's real output is merged PRs, which live in the *product repo's* history and
are already linked from `log.md` — the folder is scaffolding around work that lives
elsewhere, so build stays remove-by-default. A research project's output **is** the
folder. The rule is "retain where the artifact actually lives," and the field is the
switch. It governs the folder only: a retained project is still `status: done` with
every task terminal, and it is not reopenable — new work starts as a new project
seeded from the deliverables.

**Where a project's success is measured.** `success_criteria` **on the project** is the
default: self-contained work, measured against itself. `objective:` is the opt-in for a
goal that outlives this project, and a project may carry both. The human reviewing progress
grounds against the **objective's** criteria where there is an `objective:`, against the
**project's own** where there is not; a project carrying neither has **no criteria**, and no
anchor to be honestly reviewed against. Same bar for the
lines either way: **measurable — name the command and today's number.** A line whose purpose
is to move a measured number also names a guard metric — the number that must not get worse
— as a second criterion with its own command and today's value: tail latency, loss or error
rate, memory under load, cost. A line that merely reports a count is not one. When the guard
metric cannot be measured yet, the line is `a measurement exists for <X>`, with one
project body line saying so, instead of a placeholder value. A docs or behaviour criterion
needs no guard metric.

## type: Phase  (`projects/<slug>/phases/<n>-<slug>.md`)

For large projects sliced into sequential stages.

```yaml
---
type: Phase
title: <phase name>
description: <one line>
project: /projects/<slug>/project.md
order: 1                              # sequence within the project
status: not-started | active | done
depends_on:                           # optional
  - "/projects/<slug>/phases/<prev>.md"
exit_criteria: [ "<what must be true to close the phase>", ... ]
timestamp: <ISO 8601>
---
```

## type: Task  (`projects/<slug>/tasks/<id>.md`)

```yaml
---
type: Task
title: <imperative summary>
description: <one line>
original_request: "<what the human asked for, verbatim, on one line>"   # optional (older bundles lack it, and `validate-bundle.sh` emits no diagnostic for its absence). WRITTEN ONCE AT CREATION, NEVER REWRITTEN — not by refine, not by any tick step, not by a role agent. A seed task carries the owner's description `/loopd:new-project` derived it from; a task created later carries what was asked of it, or omits the key. A quoted single-line YAML string (a multi-line ask collapsed to one line). Why: refine rewrites `# Context` in place when it bakes an answer in, so the human's own wording otherwise survives nowhere — and on a shared instance the reviewer must see what was asked, not what refine made of it. Same rule as every other document field: **no customer PII** — it persists for the life of the repo.
kind: build | research                # inherits the project's kind if omitted
not_before: <YYYY-MM-DD>              # optional, RESEARCH only, UTC: until then its Needs-you row reads `not before <date>` and is HIDDEN (under `## Hidden (n)`, id kept, no reply token, printed and counted by no reader but the board), and on the date it shows as the row it would be without the key. Set or clear it with `answer.sh --not-before <task-doc> <YYYY-MM-DD | none>`. Malformed ⇒ ignored, validator warns
status: draft                         # initial state; see lifecycle below
assignee:                             # BUILD: role slug set by PM (software-engineer | devops-engineer | qa-reviewer). RESEARCH: usually empty (human-driven)
owner: <github-username>              # optional: overrides the project's `owner` for this one task, on a shared instance. Absent ⇒ the project's owner; absent there too ⇒ this clone's. See "Ownership on a shared instance". Gates this task's dispatch; the project's owner decides its other writes. Omit the key entirely when the project's owner is right — an empty value reads as absent, and a placeholder would read as a declared owner.
imported: upstream                    # optional, written only by `upstream-import.sh` beside `upstream_issue: <url>`: the task came from a public issue, so `yolo-clean.sh` refuses it whatever the value, `promote-permit.sh` refuses it once any commit carried the line, and only the owner promotes it.
model:                                # optional: override model routing — a tier (light|standard|deep|apex) or any raw model alias (e.g. haiku|sonnet|opus). PM resolves tiers via instance.config.json and passes aliases verbatim.
target_repo: <org>/<repo>             # BUILD only: inherits project default if omitted
objective: /objectives/<slug>.md
phase: /projects/<slug>/phases/<n>-<slug>.md          # optional, links task to its phase
depends_on: # optional; <id> = <id>.md|ONE <id>-*; each entry ends `# <the artifact it builds on>`: a migration, endpoint or field, a file it imports or extends, a ceiling-pinned prompt file or a shared test pin. None, or shared files only, is no edge (validate-bundle.sh warns)
  - "/projects/<slug>/tasks/<id>.md" # <the artifact it builds on>
acceptance_criteria:                  # PM fills/expands during refine
  - "<testable outcome>"
worktree: /abs/path/to/worktree        # optional, BUILD only. MACHINE-READ by the WorktreeCreate hook.
branch:   <branch-name>                # optional, BUILD only. MACHINE-READ. Required whenever `worktree:` is set.
# Both are written by the project-manager AT DISPATCH, and read by
# `plugin/hooks/worktree-create.sh` when a session starts as `claude --worktree <task-id>`:
# the hook places that path, on that branch, in a worktree of `target_repo`. They are
# machine-read — unlike `interfaces:` below — so keep them exact: an absolute path and the
# literal branch name. Absent, the hook falls back to `<worktreeRoot>/<task-id>` on a branch
# named for the task.
#
# Why they exist at all: "**Worktrees.**" below — a scan infers the task, this record does not.
#
# `worktree:` set while `branch:` is absent is a REFUSAL, not a licence to skip the check
# — a recorded path with no recorded branch cannot be proven to still be the worktree this
# task created, and a worktree path can be recycled.
#
# EXACTLY ONE THING DELETES A WORKTREE, AND IT READS THESE FIELDS. `WorktreeRemove` has
# never fired (measured again 2026-09-14 on 2.1.270: 5 sessions, 5 trees, 0 events).
# `prune-worktrees.sh` still only prints `git worktree remove` commands for a human.
# `reclaim-worktree.sh <task-path>` removes ONE recorded path, and only when `status:` is
# `done` and every URL in `pr:` has MERGED — which is why `worktree:` without `branch:`,
# and an empty `pr:`, are both refusals rather than silence.
session: <id>                          # optional, BUILD only. MACHINE-READ by scripts/agent-sessions.sh.
# The `claude --bg` background session running this task's role agent, as its FULL
# 36-character `sessionId` (`agent-sessions.sh full <the id --bg printed>`). Written by the
# project-manager IMMEDIATELY AFTER the spawn, because `--bg` MINTS the id and prints only
# its 8-character first field (`--session-id` is ignored alongside `--bg`, measured on CLI
# 2.1.270) — so it cannot be pre-written the way `worktree:`/`branch:` are, and the window
# it leaves is the ~1 second the spawn takes. Full, because `--resume` reads a short id as
# a picker search term and the session parks; `stop` and `logs` take only the first field.
# A short id from an older dispatch still matches every reader, and is resolved by `full`
# before any resume — never passed to `--resume` itself.
#
# A tick that dies inside that window is still recoverable, and NOT from this field: the
# worktree path was written before the spawn and is unique per task, so
# `claude agents --json --all --cwd <worktree>` finds the orphan, and its `sessionId` is
# the full id to record. That is why the pre-write of the other two fields is the
# load-bearing one.
#
# ONE VALUE: the session working this task NOW. A later round on the same task — a resume
# under a new id, a rebase round, the `qa-reviewer` — REPLACES it, which is correct because
# only one of them is ever live at a time. The rounds stay countable on the `* DISPATCH`
# lines under `# Notes`, which append; this field never becomes a list.
#
# It is read for two things and judges nothing: `agent-sessions.sh in-flight` counts the
# recorded ids that still hold a `maxAgentsInFlight` slot, and `check-dispatch.sh` names
# the state beside a PARKED verdict. A stale id reads as `gone`, which is not an error —
# `claude rm` removes a session record, and a merged task's id is expected to disappear.
#
# A `blocked` session is the TICK's to `claude stop` only when `agent-sessions.sh recorded`
# says so: its turn ended addressing the human and this task already records the round
# (`check-dispatch.sh` exit 0), so nothing is left to send it and the stop frees a slot.
# A session whose job record carries `needs` — the jobs its round left for the human — is
# the tick's too, AFTER `session-handoff.sh` files it as one `Q<n>: do:` hand-off entry; so
# is any session of a `done`/`cancelled` task. With nothing recorded, or a `waitingFor` prompt,
# the stop stays the human's (step 4).
#
# NEVER run `claude rm` on one of these: it deletes a session AND its worktree, while a
# role agent's worktree belongs to `prune-worktrees.sh` and the human who runs it.
#
# THE PROFILE IT RAN UNDER IS NOT IN THIS DOCUMENT. `claude agents` lists only the current
# profile's sessions (`CLAUDE_CONFIG_DIR`, absent `~/.claude`), so the spawn also runs
# `agent-sessions.sh remember <bundle root> <id>`, which writes the resolved profile to this
# clone's ignored `.loopd/.sessions/profiles/<id>` — per clone, because a config directory is
# code `claude` runs and a path on one machine means nothing on another. `tick-spawn.sh` does
# the same for the tick's session. Every read and `claude stop` of the session then runs under
# it. A recorded profile that is gone or not usable here reads UNKNOWN, never `gone`: it holds
# its slot, nothing parks, unblocks or re-dispatches on it, and `AWAITING.md` carries a `do`
# row with the owner's one way out, `agent-sessions.sh forget <bundle root> <id>` once that
# session is over. No record reads the current profile, as before.
interfaces:                           # optional, BUILD-shaped. NOT machine-read.
  consumes: [ "<exact name/signature this task depends on>", ... ]
  produces: [ "<exact name/signature this task exposes>", ... ]
# Why: a dispatched agent sees ONLY its own task file, and a `depends_on` reason names an
# artifact, never its spelling, so two siblings invent two names for one function, route
# or column. Write exact identifiers, never prose; omit the key when a task shares no
# surface with its siblings — an empty block is noise.
open_questions:                       # PM-managed; ONLY still-unanswered questions — including a stopped role session's HAND-OFF, `Q<n>: do: …hand-off <id>…`, which `session-handoff.sh` writes as fixed text (the agent's own words never enter this file; they render from the ignored `.loopd/.handoffs/<id>.txt` as one `👉 do` row in AWAITING.md, on a done task too), answered `done` or with what the resumed round should know; a CHORE, `Q<n>: do: chore hand-off <id> …` (every `needs` line `chore:`, a step before the merge), renders the same row and is answered `done` with no round. Number every entry (Q1, Q2, …), and give each its `### Q<n>` block under "Question details" below. The human answers an entry by appending ` --- <answer>` to it on the same line (e.g. "Q1: Which region should we default to? --- eu-central-1"); the PM treats any text after the ` --- ` delimiter as the answer, folds it into the task (Context / acceptance_criteria / Notes) and MOVES that entry to `answered_questions`, stamped `by <login>` with the human who answered ("Decisions name the human" below) — this list still EMPTIES. A fact-settled question may end with a ` check: <kind> <arg>` predicate the tick's sweep evaluates ("Evidence sweep" below); it never answers one, because that is the signal promotion keys on. (Answering in-session works too.)
  - "Q1: <blocking question for the human>"
  - "Q2: ..."
advisor_notes:                        # optional, PM-managed. Concerns raised by an ADVISORY agent — the `plan-architect` approach critique the PM runs at refine time — that the PM has NOT yet triaged. (The per-tick `advisor` observer, RETIRED on 2026-10-08, also wrote here; its entries stay valid.) DELIBERATELY NOT A GATE: unlike `open_questions` this does NOT block promotion, does NOT put a row in AWAITING.md, and `validate-bundle.sh` adds no check for it — a concern is the loop's problem first, not the human's. On the next tick the PM triages each entry and it leaves this list one of two ways: RESOLVED, moving to `answered_questions` prefixed `advisor:` so the provenance survives; or ESCALATED, copied into `open_questions` prefixed `advisor:` because the PM genuinely cannot decide — and only then does it reach the human and the board. Two PM receipts sit here too and are never concerns: `<ISO 8601> · advisor: approach critique — no concerns` (the critique ran) and `<ISO 8601> · advisor: approach critique — not run (<reason>)`, `<reason>` one of `error` or `no result by step 8` (it did not; tick step 2 allows one re-dispatch while the task is a draft, and deletes the receipt when that retry returns). A concern ending ` · merged: Q<n>` is a duplicate of that question on the same task, marked by `question-dedupe.sh` and by nothing else. Absent means no concern is outstanding, which is the normal state. **No customer PII**, as in every document field.
  - "<ISO 8601> · <the concern, as a question>"
answered_questions:                   # PM-managed answer history: one FLAT LINE per answered entry — the timestamp it was folded in, `by <login>` naming the human whose answer it was ("Decisions name the human" below; an entry the LOOP wrote, an `advisor:` receipt, carries no `by` because no human decided it), then the `open_questions` entry VERBATIM. Question and answer already sit on one line either side of the ` --- ` delimiter, so MOVING the line preserves both with zero new parsing and no nested mapping. A question that became moot moves here too, with the reason as its answer (no second mechanism for "dismissed"). NOT A GATE itself, but a hand-off can close from it: `answered_jobs.py` (run by `session-handoff.sh`, `--evidence` and `tick-delta.sh check`) closes a hand-off job that asks only for a `Q<n>` answered here, which lifts that hand-off's merge hold. The only scripts that parse it are that one, `session-handoff.sh --owed` (a hand-off's answer, which the resumed round is sent), `fold-answers.sh --add` (never re-adding an answered entry) and `tick-delta.sh`, whose `refine owed` names a refined draft with a stamp newer than its last `* <ISO 8601> triage:` or `refine:` line under `# Notes`, and whose `check` names an entry cleared as ` --- yolo default: D<n>` when its project records no such `D<n>` — the approach critique's receipts live in `advisor_notes`, not here — and `validate-bundle.sh` deliberately adds no check for it — a free-text list is neither an enum nor a reference, and a "missing ` --- `" warning is exactly the noise that buries real errors. Absent means no question has been answered yet — `fold-answers.sh` creates the key on the first move, as it does `acknowledged_decisions`, so a scaffold needs no placeholder. It never substitutes for `open_questions` emptying. **No customer PII**: human answers persist for the life of the repo.
  - "<ISO 8601> by <login> · Q1: Which region should we default to? --- eu-central-1"
open_caveats:                         # optional, TICK-WRITTEN. A caveat a tick recorded against a CONCLUSION about this task — "the rollout has not fixed what this is about to be cancelled for". It outranks anything an actor was told (`project-manager.md`'s precedence ladder), and it is **cleared only by evidence**, never by the actor whose conclusion it contradicts wanting to proceed. NOT A PROMOTION GATE: unlike `open_questions` it does NOT block `draft → ready` and puts no row in `AWAITING.md` — a caveat raised on an in-progress task must not stop the human promoting a sibling. It is a **TERMINAL-WRITE** gate instead: `validate-bundle.sh` ERRORS on a task that is `done` or `cancelled` while this list is non-empty, and quotes the caveat text so the reader knows what is being held. Absent ⇒ nothing outstanding, which is the normal state. Clear it in its OWN edit, before the status write, so the record shows the evidence and the conclusion in that order. **No customer PII**, as in every document field.
  - "<ISO 8601> · <the conclusion this contradicts, and the evidence against it>"
# Only `validate-bundle.sh` reads `open_caveats`, and a `caveat:` prefix on `open_questions`
# was rejected: `docs/schema.md` → "Why `open_caveats` stands alone".
pr: [ ]                               # BUILD only: PR URL(s) set by the role agent(s) — a task may fan out to several; a slice PR's entry is "<url> · slice <n>"
pr_criteria: [ ]                      # optional, BUILD only: "<slice id> · <criterion numbers>" per slice PR — "Slice PRs"
stacked: true                         # optional, BUILD only: `true` dispatches it on its one unmet dependency's in-review PR branch — "Slice PRs". Absent ⇒ the project's `stacked:`; absent there, or anything but `true` ⇒ off.
ui: true                              # optional, BUILD only: the task changes a screen a human looks at. Set by the PM at refine; absent ⇒ false. The PR is UI when this is true OR its diff touches the target repo's `uiGlobs` (instance.config.json: `{ "<owner>/<repo>": ["<glob>", ...] }`, absent ⇒ no globs); a UI PR's body names a screenshot path and its author runs `pr-body-clearance.sh --ui` (`conventions/pr-body.md` → "UI evidence: a screenshot per changed screen").
owner_merges: true                    # optional, BUILD only: the owner merges its PRs. `merge-permit.sh` refuses even under `merges-gate-files`; the merge row says why. Absent or `false` ⇒ the mode decides; anything else refuses
deploy: manual | auto                 # optional, BUILD only: overrides the Service doc's `deploy:` — see type: Service
pr_mergeable: MERGEABLE               # PM-OWNED, NEVER HAND-EDITED. `MERGEABLE` | `CONFLICTING` | `UNKNOWN` — the tick's LAST `gh pr view --json mergeable,mergeStateStatus` read, written by `scripts/review-clearance.sh --record <task-doc>` in the same call that made it. Absent ⇒ `UNKNOWN`, which is NOT mergeable: `write-snapshot.sh` is offline by contract, so the board and `AWAITING.md` mint the 🔀 **merge** verb only for `MERGEABLE`, and a `CONFLICTING` in-review task renders as in flight (a rebase round) instead. Not a cache to consult INSTEAD of asking — mergeability changes when the default branch moves with no commit on the PR, so every tick overwrites it.
stall_count: 0                        # PM-OWNED, NEVER HAND-EDITED. Consecutive rounds this task ended on the SAME blocker; absent ⇒ 0. The tick maintains it with `scripts/stall-counter.sh record` after every round, and it resets on progress: a changed blocker, a new commit or review thread on the PR (`--progress`), or a human edit — a task the human puts back in the queue (`draft`/`ready`) at or past the cap starts over.
last_blocker: "<what the last round ended on>"   # PM-OWNED, NEVER HAND-EDITED. The blocker text or failing check the counter is counting, whitespace folded to one line. Absent ⇒ none. It is read by a human here and in `AWAITING.md` and persists for the life of the repo: **no customer PII, and never a secret or an environment value** — the failing check, not the output that failed.
# At `stall_count >= maxStallRounds` (`instance.config.json`, **absent ⇒ 2**) the PM stops
# re-dispatching: `stall-counter.sh escalate` sets `status: blocked`, records the blocker under
# `# Notes`, and emits the one `⛔ **unblock**` line for `AWAITING.md`. Same blocker twice ⇒ the
# human decides, never a fresh agent at the same wall — with `/loopd:answer <task>`, which
# routes a blocked task to `unblock.sh`: it stamps the decision under `# Notes` and sets `stall_count: 0` and `status: ready` in one write.
do_not_repeat: [ "<approach> — <evidence it failed on>", ... ]   # AGENT-OWNED, one line per approach an earlier round of THIS task already tried, at most 200 chars each and capped at 10. Written by the role agent with `scripts/do-not-repeat.sh append` whenever its round ends without a green PR (`CONVENTIONS.md`), and read at the NEXT dispatch: `do-not-repeat.sh brief` prints the block the PM pastes into the dispatch brief verbatim, under a fixed heading. Absent ⇒ nothing has failed yet, which is every first dispatch. The counterpart of `stall_count`: that says how MANY rounds, this says what not to try again. At the cap the script refuses and the PM folds the oldest entries into `# Notes`. It is read by a human here and pasted into a brief: **no customer PII, and never a secret or an environment value** — the failing check, not the output that failed.
artifacts: [ /projects/<slug>/deliverables/<file>, ... ]   # the non-code file(s) this task produces: a RESEARCH task's deliverable, or what a BUILD task hands a human or a later task (a sheet, instructions, an export, a report). Code goes in `pr:`, never here. `CONVENTIONS.md` → "Where files go"
timestamp: <ISO 8601>
---
```

The task **body** uses these conventional headings: `# Context`, `# Notes`
(PM refinement notes), `# Result` (role agent summary, or — for research — a
pointer to the finished deliverable(s) on completion).

### Verified facts

A `kind: build` draft carries one `## Verified facts` section, directly after `# Context`,
before it is promoted. The PM writes it at refine with read-only commands
(`step-2-refine-drafts.md`), once: the tick never rewrites it when the target repo moves.

```markdown
## Verified facts (as of <owner>/<repo>@<40-char sha>)

- <repo-relative path> · <claim>
```

`<owner>/<repo>` is the task's `target_repo`; the sha is the full 40 characters of
`origin/<default>` when the facts were checked. One line per fact, each naming the file it
rests on: the premise (file and symbol), the CI check that proves each criterion, the callers
of each symbol the task changes, the versions it relies on, and whether the access it needs
works — `yes` or `no` only, **never a secret or an environment value**.
`scripts/verified-facts.sh <task>` reads it: `verified` (exit 0, the only clearance),
`missing` (no well-formed heading, a short sha, another repo, no fact line, or a `- ` line
naming no path), `stale` (a path the section names — spaces allowed — changed on the remote's
default branch since the sha; only those paths are compared), `unknown` (no clone, a failed
`ls-remote` or fetch, the sha absent), `research` (no check owed).
AWAITING.md marks the promote row `unverified` or `stale`; it blocks no human promotion.
A stale section is refreshed only by deleting it, so the next refine writes it again.

### Evidence sweep

A question a checkable fact settles ends with one predicate, after the question and before
any answer: ` check: <kind> <arg>`. Three kinds, nothing else:

| Kind | `<arg>` | True when | Evidence cited |
|---|---|---|---|
| `pr-merged` | `https://github.com/<owner>/<repo>/pull/<n>` | GitHub says `MERGED` into that repo's default branch | the URL |
| `file` | `<owner>/<repo>:<path>[=<value>]` | `<owner>/<repo>` is the task's `target_repo` (never the bundle or the KB remote) and the path exists on its default branch's head (and contains a non-empty `<value>` verbatim) | `<owner>/<repo>@<sha>:<path>` |
| `decision` | `D<n>` | the project's `project.md` on the bundle remote's default branch holds `D<n>` in `acknowledged_decisions`, stamped `by <login>` and answered ` --- ok` or ` --- ack` | `<owner>/<repo>@<sha>:projects/<slug>/project.md` |

A question with no predicate is judgement and the sweep never touches it; a `Q<n>: do:`
hand-off never carries one. Every full tick runs `scripts/question-sweep.sh --apply`, which
appends ` · sweep: <kind> <arg> true @ <evidence>` to each entry whose predicate is true.
**It never answers**: the entry stays in `open_questions`, so promotion still waits on the
human, who folds it with ` --- ok` or, where the sweep is wrong, replies with the real
answer. Text an agent wrote — a `Finding`, a PR body, a `# Result`, an unpushed commit, a
decision stamped `<unknown>` or `loopd:…` — is never evidence: any other kind is `refused`.
A predicate that turns true while the bundle is unchanged is seen on the next full tick.

### Question details

Every `Q<n>:` entry in `open_questions` has a block in the task body, under one
`## Question details` section, headed `### Q<n>` with the same label. The PM writes it at
refine time — a role agent blocking on a reserved decision writes its own (`CONVENTIONS.md`
→ "Reserved decisions") — so answering never needs a model call:

```markdown
## Question details

### Q1
Recommendation: <one line, the same text as option 1>
Options:
1. <the recommendation>
2. <alternative>
Context:
- Depth 1: <one sentence>
- Depth 2: <one paragraph>
- Depth 3: <everything the human needs to decide>
```

The frontmatter line stays the flat `Q<n>: …` string and is still what the human answers
(` --- <answer>`) and what `fold-answers.sh` moves. The block is never removed: once its
question is answered it stays as the record. Readers find it by the `### Q<n>` heading
alone. `/loopd:answer <task> [Q<n>] <n | more | later | text>` (`answer.sh`) records option `n`'s
text from it, `more` prints the next depth, counted per clone in the ignored
`.loopd/.answer-depth/`, and `later` sends the question to the end of the pane's inbox,
one line in the ignored `.loopd/.answer-later`. `validate-bundle.sh` **warns** on a `Q<n>:`
question with no block, a block with no options, one with fewer than three depths, or one with no
`Recommendation:` — which **errors** instead on a question the document's `HEAD` copy does not list
yet (a moved document is read from its old path; where git cannot say, it warns); an unlabelled or `advisor:` question is exempt. `AWAITING.md` shows each question's
recommendation beside it — `(no recommendation — <reason>)` for a block whose `Recommendation:` is
`none — <reason>`, `(no recommendation — not given)` for one with neither — and `needs-you-block.sh`
prints it as `Recommend: …`. The published snapshot never
carries any of it.

A block may carry one `Deadline: <ISO 8601>` line (UTC, `YYYY-MM-DDTHH:MM:SSZ`), in the block and
never on the entry line, so the entry's end-anchored `[class: …]` tag is untouched. Refine writes
it only from a deadline the owner gave (tick step 2). `tick-reap.sh` prints
`deadline <task-id> Q<n> <ISO 8601>` once per clone when it is under an hour away or past, and
`/loopd:dispatch`'s loop session pushes it. Nothing is defaulted at the deadline: the
question stays open until the owner answers it.

## type: Design  (`projects/<slug>/design.md`) — optional, build projects only

One Mermaid picture of what a build project will build, written by the PM at refine once
the project's last draft is refined; its presence is the once-only receipt.

```yaml
---
type: Design
title: <project title> — design
timestamp: <ISO 8601>
tasks: [ "<component or edge> → task-NNN", ... ]   # every refined task appears
pre_mortem: "the most likely reason this project fails as designed is …"   # optional: one sentence naming a component or edge on the diagram
inputs_hash: <16 hex>   # what scripts/design-inputs.sh printed at the last write or redraw
---
```

The body is one fenced `mermaid` block (`flowchart` or `graph`) — components as nodes,
integrations as edges, trust boundaries as `subgraph`s — then the sections reading it:
`## In one line` (with `pre_mortem:` repeated as a callout), `## Components` (diagram and
legend), `## Happy path` (a sequence diagram, for a flow across three or more parties),
`## Scope` (new, changed, reused, not built), `## Build order` (more than two tasks or
slices), `## Decisions referenced` and an optional `## Open points`. A node label is 24
characters or fewer; the layout rules are in `step-2-refine-drafts.md`.
**Redrawn** when a task is refined (non-empty `acceptance_criteria`, not `cancelled`) whose
id `tasks:` lacks; `tick-delta.sh check` reports that as a `DELTA` naming the project.
**Redrawn** too when `inputs_hash:` differs from what `design-inputs.sh` prints now — a
decision, a refined task's criteria or an answered question changed (a fold alone does
not); `tick-delta.sh check` reports a `redraw stale` `DELTA`. Absent, never stale.
`validate-bundle.sh` errors on a mapped `task-NNN` with no file under the project's
`tasks/`. `AWAITING.md` links it once per project, on its first promote row; the snapshot
carries its presence and path, never its body. **`pre_mortem:`** is written in the same
refine pass from the diagram and the project's `decisions:`, and rewritten by every redraw —
an unmapped task, a stale `inputs_hash:` or an overturned `D<n>` — and by nothing else. `AWAITING.md` appends it to
the row carrying the link, unquoted, escaped and capped at 200 characters; the board does
not render it. **No internal hostnames, no secrets, no
customer PII** — the board links it.

## type: Agent  (`agents/index.md` lists the roster)

Executable definitions ship in the **`loopd` plugin** (`/plugin install
loopd@loopd`), one per machine — not in the bundle. Dispatch them by their
**namespaced** name, `loopd:<role>`: a bare agent name does NOT resolve (measured
2026-09-02). The roster doc is a human-readable routing reference. So a bundle has **no
`.claude/agents/`**, and a skill's precondition probes `SCHEMA.md` and
`instance.config.json` only — never a directory the roles do not live in.

**`roles` vs `roleTiers` in `instance.config.json`.** The two lists look like they
should share membership and deliberately do not. `roles` is the roster the PM may
dispatch a task to — every agent that can ever be a task's `assignee`. `roleTiers`
is broader: it maps a model tier to ANY agent this instance dispatches, including
ones no task is ever assigned to. `plan-architect` is the worked example — it is
in `roleTiers` and absent from `roles`, because `/plan` and the PM's approach
critique dispatch it directly (as `loopd:plan-architect`: it ships in the plugin
with the role agents, and the bare `roleTiers` key is only the row's name) and no
task is ever assigned to it. The consequence:
`models.apex` prices two agents, `plan-architect` and `qa-reviewer`, and
`plan-architect` appears in no `roles` list, so "what does `apex` cost me?" is
unanswerable from `roles` alone — read `roleTiers`. `explorer` is the second example,
and it is not a loopd agent at all: the row prices Claude Code's built-in Explore
subagent, the read-only harness subagent a role agent delegates a broad repo read to
(`CONVENTIONS.md` → "Reading a product repo"), named in every dispatch brief and used by
the `/loopd:close-project` picker. It takes no task and writes nothing; it only answers
questions. This asymmetry is intentional, not a bug to fix
by adding `plan-architect` to `roles` or deleting either `roleTiers` row; see
`tests/roles-roletiers-asymmetry.test.sh`, which pins it.

**`roleEffort` is the second axis beside `roleTiers`: one entry per `roleTiers` key**, the
reasoning effort (`low|medium|high|xhigh|max`) that agent is spawned at. The seed is
**medium** for the orchestration roles (`project-manager`, `cataloguer`),
**high** for the roles that write code or adjudicate (`software-engineer`,
`devops-engineer`, `qa-reviewer`, `plan-architect`) and `low` for `explorer`. Move a role
up on evidence: its `maxStallRounds` escalations. `scripts/resolve-effort.sh <agent>` is the
one reader; a spawn passes what it prints as `claude --bg --effort` or the Agent tool's
`effort:`, and passes none when it prints nothing. With no entry, an Agent-tool spawn runs at
the agent's frontmatter `effort:` while a `claude --bg` spawn does not read frontmatter
(measured, Claude Code 2.1.310) and runs at the machine's per-model
`modelSettings[<model>].effortLevel`, else the model default — as before this key. A bundle
spawns that way only until its next `/loopd:init`, which seeds the map. A flag-free resume of
a stopped session keeps its spawn's level; a resume that forks a copy does not.

## Knowledge base types  (`knowledge/`)

OKF's native use: curated knowledge about systems and decisions. The `knowledge/`
section is part of this bundle, so its docs cross-link freely to/from objectives,
projects, and tasks. **No customer PII** in any knowledge doc; authoritative
*data* questions route to the owning team (see `knowledge/teams/`), not the KB.

**`provenance:` says whether machinery or a person wrote the document** — required on
every type below but `Backlog`, closed set, enforced by `validate-bundle.sh`:

| Value | Meaning | May a cleanup pass rewrite it? |
|---|---|---|
| `machine` | a role agent wrote it and no person has edited it | yes |
| `mixed` | a role agent wrote it and a person edited it since | `tags` and `status=archived` only, only through `plugin/scripts/kb-apply.sh --human-docs` |
| `human` | a person wrote it, **or who wrote it cannot be resolved** | `tags` and `status=archived` only, only through `plugin/scripts/kb-apply.sh --human-docs` |

A role agent writes `machine`; the in-thread session and a person write `human`; a person
editing a `machine` document sets it to `mixed`. **Ambiguity is `human`**: a wrong `human`
label costs nothing, a wrong `machine` one licenses rewriting what a person wrote.
`migrate-bundle.sh --apply` fills a missing value from git — the file's authors, a
`commit-as.sh` role name being the only one that reads as machine; a commit that only
deleted or renamed the file, or a person's bulk commit (an import, a move, a sweep), is
not an author. When git cannot name one it writes **nothing** and says so, and the
`human` row above is then a person's call, never the script's. `author:` and
`source:` are unrelated and unchanged: a login and a URL, neither of which says which.

### The ledger — why an item changed  (`ledger:`, in the item's own frontmatter)

Any of the five types may carry **one** `ledger:` line, the append-only record of why the item
changed. Frontmatter keeps it out of the body recall reads, and it moves with the file, so a
rename keeps it where `git log --follow` loses everything below 50% similarity.

```yaml
ledger: [ "L12 · 2026-10-01T09:00:00Z · merge · by <login> · items <this-slug>,<absorbed-slug> · <why a human approved it>" ]
```

- **One writer, one reader: `scripts/ledger.sh`.** `append` is the only write and has no
  edit or remove sibling; it refuses a ledger whose ids no longer rise. `show <path|slug>`
  opens that one file — the directory listing is the index.
- **Fields, in order:** `L<n>`, global and monotonic — `max(knowledge/.ledger-floor, every id
  in the KB) + 1`, never reused; a timestamp; a kind (`create edit status merge rename
  supersede`); `by <login>`, the **human** who applied it and never a role, because
  `commit-as.sh` authors commits as the role; the items, this one first — `merge`, `rename`
  and `supersede` must name the other, so a survivor leads to what it absorbed; the reason.
- **Neither git history nor a second store.** A SHA does not order and a rebase rewrites it;
  a separate file can disagree with the items. Writes are serialised by what already
  serialises `knowledge/` — the tick behind `.tick-lock`, then git sync — so there is no
  pull-before-write and no floor-conflict resolution.
- **Not counted** against a Finding's 40 lines — no frontmatter line is.

### The reflection report — a human-typed command applies it

A report is **one draft task document**, written by hand — nothing writes one on a schedule —
and `plugin/scripts/kb-apply.sh`, run by a human in their own terminal, is the one path that
writes a proposal into `knowledge/`.

```text
P1 · supersede · duplicate · status=superseded · keeper · 1234567890-412 · the same claim as keeper, said twice
```

- **One proposal per line**, seven ` · ` fields: the id; a ledger kind (`status edit merge
  rename supersede` — never `create`); the item's slug; **one** `field=value` to write into
  its frontmatter; the other slugs a `merge`/`rename`/`supersede` leads to, or `-`; the
  item's `cksum` fingerprint when the report was written; the reason. The reason keeps any
  ` · ` it carries, so it goes last.
- **The report is a task document** because `AWAITING.md` is derived and rewritten by every
  tick: a row written into that file directly is deleted by the next one. It
  is a `draft` carrying one `open_questions` entry, so it renders as `❓ answer` and never as
  `✅ prom` — **a report is never promoted to `ready`**, which would dispatch an agent and
  make a second apply path. Declining it is `status: cancelled`.
- **Apply writes what the report names and this exclusion set:** the regenerated
  `knowledge/index.md`, one `ledger:` entry per touched item, the report's own `status:
  done`, and **one commit**. Nothing else.
- **The report's own project document is NOT in that set.** It is a bundle document like
  every other, so the tick commits it under the `project-manager` identity; putting it in
  apply's commit would widen a scope whose whole point is that it is closed.
- **A `mixed` or `human` item takes two proposals and no others:** `edit · tags=<value>` and
  `status · status=archived`. The report lists each under `## Human-written docs this report
  changes`, with its `provenance:`, and `kb-apply.sh` applies them only with
  `--human-docs <slug,...>` naming exactly that set, printing the list before its first write.
  This reverses "never a non-`machine` item" (owner decision 2026-10-21): one live instance's
  reflector could reach 40 of 877 items, and a tag or an archive is one frontmatter line the
  `ledger:` records. No `merge`, `rename`, `supersede` or other status, so nothing redirects a
  reader away from what a person wrote. The flag is derivable from the report, so it binds no
  agent: `deny-destructive.sh`'s `kb_apply_human_docs` rule refuses it from any agent session.
- **Refusals cover the whole report, never part of it:** a `mixed`/`human` item outside the
  two proposals above or not named by `--human-docs`, a `--human-docs` set that differs from
  the report's, a `provenance:` absent or outside `machine | mixed | human`, a target field
  held in YAML block form (blank or `#` lines before its items included), an item whose fingerprint has moved since the report was written, a
  report that is not `draft`, two proposals naming one item, a `ledger:` or `provenance:` write, and a tick holding the dispatch lock — which
  narrows the concurrent-writer window with the mechanism the bundle has, and does not close
  it.

- **`scripts/kb-compare.sh <candidate.md>` drafts a proposal's fields** — one candidate Finding,
  before it is appended, against every `type: Finding`. Its key is the content words of
  `title` + `description` + `lesson:` (case, punctuation, order, articles and plurals
  dropped), and **only an equal key is proposed**: one differing word — an interpreter, a
  harness, a calling context — is `append as new`, because a false merge costs more than a
  missed one. A superseded match follows `superseded_by:`; a match not `provenance: machine`
  is `human-authored, review only`, because a merge never applies to one; an empty `lesson:` is `no proposal: unreadable`.
  Its stdout is five fields, `kind · slug · field=value · with · reason`; a report line
  prefixes the id and puts the item's fingerprint before the reason — `P1 · <kind> · <slug> ·
  <field=value> · <with> · <fingerprint> · <reason>`, the fingerprint from
  `cksum <knowledge/<kind-dir>/<slug>.md | awk '{print $1 "-" $2}'` taken as you write the line.

### type: Service  (`knowledge/services/<name>.md`)

```yaml
---
type: Service
title: <service name>
description: <one line>
repo: <org>/<repo>                # owning repo (or monorepo); lowercase, no .git, no URL — validate-bundle.sh warns otherwise
path: services/<name>             # path within a monorepo, if applicable
owner:                            # team / person, optional. FREE TEXT and read by nothing — unrelated to the `owner` that gates the tick on a Project/Task (see "Ownership on a shared instance").
stack: [ <framework>, <orm>, ... ]
runtime: node-<major>
status: active | deprecated
deploy: manual | auto             # optional; absent ⇒ auto. `manual`: a merge ships nothing until a human deploys
provenance: machine | mixed | human  # who wrote it — required on every knowledge type (above)
timestamp: <ISO 8601>
---
```
Body headings: `# Overview`, `# Stack & data`, `# Dependencies`, `# Notes`.

**`timestamp:`** on a Service or Runbook is when it was last checked against its code:
`kb-stale.sh` counts the commits since it (on `path:`, which must name a path in the repo,
else the whole repo; `kbStaleCommits`, absent ⇒ 20), so a review that changes nothing
still sets it.

**`deploy:`** is resolved for a task by `deploy-mode.sh`: the task's own value wins, else the
Service doc `service-doc.sh` matches for its `target_repo` (the task's, else its project's),
else `auto`. A tie between matched docs that disagree is `manual`. Any value but
`manual`/`auto` — an empty one included — is a `validate-bundle.sh` error; omit the key instead. On `manual`, step 5 records the merge as
`merged, not deployed` with a `Q<n>: do: deploy …` entry, and the human's ` --- done` answer
is the deploy's record.

### type: Finding  (`knowledge/findings/<slug>.md`)

A durable learning or architecture decision (ADR-style).

```yaml
---
type: Finding
title: <the statement / decision>
description: <one line>
lesson: <one line — the takeaway the next agent needs; required, and it becomes the index row's summary VERBATIM>
category: decision | learning | gotcha | measurement
tags: [ <tag>, ... ]              # from /knowledge/vocab.md ONLY — never a new word
status: current | superseded | corrected | archived
provenance: machine | mixed | human  # who wrote it — required on every knowledge type (above)
author: <github-login>            # who filed it — optional, and provenance that survives a file move
supersedes: [ <slug>, ... ]       # Findings this one replaces
superseded_by: <slug>             # set together with status: superseded
source:                           # where it came from — a DURABLE URL, or a path that resolves TODAY. Never a bare /projects/... path (below).
timestamp: <ISO 8601>
---
```
Body headings: `# Context`, `# Finding` (or `# Decision`), `# Rationale`,
`# Implications`. Link to the Services/tasks it concerns. **40 body lines — frontmatter is not counted**
(`CONVENTIONS.md` → "Write less"); the history that produced it lives in the task doc.
`build-kb-index.sh --check` prints one WARN count line for Findings with no `tags:` and one
for a `category:` outside the enum above — never the exit status; `--list` names each Finding.

**`lesson:` is the index row.** `build-kb-index.sh` copies it into `knowledge/index.md`
verbatim, so a hand-written summary can no longer drift from the document. Without one the
row falls back to `description:` and `--check` warns.

**`author:` is provenance, and the path never is.** Findings live in **one** folder with
**unique slugs** — there are no per-user folders anywhere in the KB, because five
`deploy-fails-in-a-worktree` files under five logins are five things no agent can cite.
So two people filing the **same slug** is a **real conflict a human resolves**, not a merge
accident: `kb-sync.sh` refuses to auto-resolve anything but the derived index and the
append-only log, and says so.
`build-kb-index.sh` and `validate-bundle.sh` both accept `author:` and warn when it is not
a GitHub login.

#### `source:` is a durable URL, not a path into `projects/`

**A `source:` naming `/projects/<slug>/…` is guaranteed to dangle** — `/close-project`
removes the folder by design, so the population regrows on every close. Write one of these
instead, in this order:

1. **the task's PR URL** — `https://github.com/<org>/<repo>/pull/<n>`. First choice: it
   outlives the bundle's working tree entirely.
2. **a commit-pinned permalink**, when there is no PR — a bundle-only `Finding`, a research
   project, a folder. `https://github.com/<org>/<bundle>/blob/<sha>/projects/<slug>/tasks/<id>.md`
   (`tree` for a folder), `<sha>` being the commit **before** the close. Same shape as
   `projects/CLOSED.md`, and unlike `<sha>:<path>` a browser can open it.
3. **a bundle path** only while it resolves today — `/knowledge/…`, `/log.md`, a live project.

**The reader is `build-kb-index.sh --check`**, whose job is already the KB's own frontmatter
and links — no other machinery reads `source:`, so `validate-bundle.sh`'s "references
machinery follows" is the wrong home for it. **Tokenisation:** the value splits on commas and
whitespace, and every token beginning with `/` must resolve from the bundle root; a URL
carries no such token and is not checked. **A dangling token is a WARN**, and the number is
why: an existing bundle carries **322 dangling of 514**, so an error would fail its `--check`
— and dispatch a cataloguer every tick — until all 322 were rewritten by hand, and a gate
people must silence is a gate that gets deleted. Same call the same checker makes for broken
*body* links, on a **different population**: body prose may cite a closed project as history,
this field may not. The policy above is what makes an error reachable — once the bundles read
zero, the severity can be raised.

**Tags are a closed set.** `/knowledge/vocab.md` lists every allowed tag with its aliases;
ground a lookup by **longest match** over both columns and use the canonical tag.
`build-kb-index.sh --check` refuses a tag that is in neither column — extending the
vocabulary is an edit to that file, in the same change.

#### Superseding a Finding

The move when a Finding stops being true. **Never delete one** — a decision nobody can
find the reversal of gets re-made.

1. On the old Finding: `status: superseded`, `superseded_by: <new-slug>`, and a dated
   section naming the replacement (`## Superseded 2026-09-06 — replaced by [[new-slug]]`,
   one line saying what changed).
2. On the new Finding: `supersedes: [ <old-slug> ]`.
3. Rebuild: `build-kb-index.sh`. Superseded rows render in their own section **below** the
   current ones, as history.

**A superseded Finding is history and is never citable.** `cite-check.sh` reports a
`[[slug]]` naming one as `SUPERSEDED` and drops it, exactly as it drops an unread id — cite
the replacement instead. Both directions of the edge must resolve to a real Finding, and
`--check` counts them and fails on one that dangles.

Who runs it: the `cataloguer`'s closeout pass, and `/close-project` step 2.

### type: Team  (`knowledge/teams/<slug>.md`)

Who owns what. Used to route questions and clarify responsibility boundaries.

```yaml
---
type: Team
title: <team name>
description: <one line>
owns: [ <system/area>, ... ]          # what this team is the authority for
contact:                              # lead / channel, optional — no PII beyond work contact
provenance: machine | mixed | human  # who wrote it — required on every knowledge type (above)
timestamp: <ISO 8601>
---
```
Body headings: `# Responsibilities`, `# Owns`, `# Contact`, `# Notes`.

### type: Runbook  (`knowledge/runbooks/<slug>.md`)

```yaml
---
type: Runbook
title: <procedure>
description: <one line>
applies_to: [ <service or area>, ... ]
provenance: machine | mixed | human  # who wrote it — required on every knowledge type (above)
timestamp: <ISO 8601>
---
```
Body headings: `# When to use`, `# Steps`, `# Verification`, `# References`.

### type: Reference  (`knowledge/references/<slug>.md`)

A durable specification or contract the bundle keeps as reference material —
longer-lived than a `Finding` (which states one decision or learning) and not a
procedure (`Runbook`) or a system description (`Service`).

```yaml
---
type: Reference
title: <what this specifies>
description: <one line>
status: current | superseded
provenance: machine | mixed | human  # who wrote it — required on every knowledge type (above)
timestamp: <ISO 8601>
---
```

This is the fifth knowledge kind, and it is deliberately the **thinnest**: the
`Reference` type already existed for the bundle's own root documents (`SCHEMA.md`,
`AUTONOMY.md`), which sit outside every schema-defined location and are therefore
never validated. `knowledge/references/*.md` **is** a schema-defined location, so
those documents were already being checked for `type`, `timestamp` and dangling
frontmatter references — the one gap was the `status` enum, because `Reference` had
none. Declaring the kind closes exactly that gap and adds no field the live
documents do not already carry. Root documents are unaffected: they are not in a
schema-defined location, so no enum reaches them.

### type: Backlog  (`knowledge/backlog/<repo>.md`)

The refactor backlog: one file per target repo, one line per refactor someone found out of
a task's scope. **A refactor is never part of the PR or project that found it.**

```yaml
---
type: Backlog
repo: <org>/<repo>          # lowercased; the file is named for <repo>
timestamp: <ISO 8601>       # when the file was created
---
```

Below `## Entries`, one line each: `- [ ] DATE | WHERE | WHAT | WHY | FOUND BY` (`[x]` once
closed). `scripts/refactor-backlog.sh` is the only writer, run at the bundle root:

| Verb | What it does |
|---|---|
| `add --repo <org>/<repo> --path <p> --what <t> --why <t> --by <role>` | appends one line under a lock; the tick commits it. Refuses a duplicate (repo + path + what, lowercased, whitespace collapsed, open or closed), a `\|` or newline, an empty field, a field over 200 characters, and an add past **200 open entries** — report that refusal, don't work around it |
| `done --repo <org>/<repo> <id>` | closes one entry; `list` prints each open entry's id |
| `count` | the open total, which `write-snapshot.sh` carries to the board (never `AWAITING.md`) |

Role agents add their own; `plan-architect` and `code-architect` are read-only and list each
under a `## Refactor opportunities` heading in their report, which the PM records. **No
script turns an entry into work**: the owner does, with `/loopd:new-project`, then closes it.
No `provenance:` and no `status:` — each line carries who found it and whether it is open.

# Task lifecycle

```
draft ──│ HUMAN promotes │──► ready ──► in-progress ⇄ in-review ──► done
                                            └─ changes requested ─┘
  research, undispatched: ready / in-progress ──► done (owner: `answer.sh --done`)

  · `HUMAN promotes`; under `yolo` the tick promotes a `yolo-clean` build draft through
    the companion's `yolo-promote.sh` (see "Delegated authority")
  · a `draft` with non-empty open_questions is blocked on a human answer
  · any active state ⇄ blocked     (returns to its prior status when cleared)
  · any state ──► cancelled        (terminal: abandoned / superseded / decided-against)
```

| Status | Meaning | Who sets it |
|---|---|---|
| `draft` | **Initial state.** Refined once `acceptance_criteria` are filled; **awaiting human approval**. Non-empty `open_questions` = blocked on a human answer (don't promote). | Human or PM |
| `ready` | **Approved for execution.** The human sets this — or the loop, on a project whose `autonomy` delegates it (`AUTONOMY.md`). | Human — or the loop where delegated |
| `in-progress` | Dispatched to a role; agent is working (no PR yet, or changes requested). | PM (on dispatch) / role agent |
| `in-review` | PR(s) open, awaiting review/merge. Returns to `in-progress` if review requests changes. | Role agent |
| `blocked` | External / dependency blocker; returns to its prior status when cleared. | Anyone |
| `cancelled` | Abandoned, superseded, or decided-against (terminal). | Human / PM |
| `done` | **All** of the task's PR(s) merged. | PM (reflects merge) / Human |

**Multi-PR tasks.** A task may fan out to several PRs (e.g. one per service); `pr:`
is a list. It stays `in-progress`/`in-review` until **all** its PRs merge, then
`done`. Keep per-PR detail in the `# Result` section.

**Slice PRs.** A task split across PRs records which slice owns which criterion in
`pr_criteria:`, written at split time by refine or the implementer: one entry `<slice id> ·
<criterion numbers>` per slice, the id an integer, every criterion owned exactly once. The tick
binds each PR to the slice its rows own as the quoted `pr:` entry `"<url> · slice <n>"`
(`slice-bind.sh`), and the first binding writes `pr_criteria_hash:`, the mapping the yolo merge
holds to. A slice PR's table holds only its owned rows, each led by its number cell, plus one
line naming the other criteria and the slice or PR each lands in; `pr-body-clearance.sh` counts
`criteria=M` from those rows and refuses a missing or extra row, an unbound PR, and a criterion
with no owner or two. The task stays `in-review` while any slice has no merged PR
(`criteria-close.sh`). A slice built on an earlier slice's branch is a stacked PR: while it is
open, or its round's session is live, the earlier slice stays an owner merge (`AUTONOMY.md`
preconditions 6 and 7). Without `pr_criteria:` a task is one whole table, as before.

**Stacked dispatch** (`stacked: true`, opt-in, `docs/pm-design.md#stacked-dispatch`). A `ready`
task whose one unmet dependency is `in-review` with a `stackable` fact under an hour old
(`stacked.sh record`, step 4; `confirm` re-reads it at dispatch) dispatches on that PR's branch: its
PR's base is that branch, and its `## Description` opens `Stacked on [<repo>#<n>](<url>)`. `stacked.sh
follow` rebases it when the base moves and replays it onto the default branch once when the base
merges. A base closed unmerged blocks it, `last_blocker` naming branch and PR, both kept: the owner's
unblock returns it to `ready` (an agent never writes `ready`) for one resume through `rebase-pr.sh --onto`.

**Independent verification gate.** Before an `in-review` PR is eligible to merge it
must pass an **independent** reviewer — fresh context, judged on real signals
(acceptance criteria actually met, CI actually green), never the implementing agent's
self-report. That reviewer is an external one (e.g. CodeRabbit) when the repo
configures it, else the `qa-reviewer` agent. "An external one" means the command
named by `externalReviewer` in `instance.config.json`, or the CodeRabbit CLI when that
key is unset; absent, unauthenticated and erroring all count as unavailable. This is **in addition to** — not a
replacement for — the human merge authority below.

**A verdict is a structured claim, not prose.** The `qa-reviewer` ends its PR comment
with an `okf-verdict` trailer:

```
<!-- okf-verdict v1
verdict: pass | changes-requested | inconclusive
head_sha: <the 40-char SHA actually reviewed>
reviewer: qa-reviewer
lenses: correctness=done security=done repro=skipped(<why>)
unverified_criteria: none | <criterion>, <criterion>
caveats: none | <what the reviewer could not settle>
dispatch: <the nonce from the brief's `## QA dispatch`; omit when there is none>
-->
```

**Two structured inputs; prose is never one.** A consumer reads the *verdict* from the
trailer and nowhere else, and reads *criteria coverage* from the **`✓`/`✗` column** of the
`acceptance_criteria` table in the PR body (`CONVENTIONS.md` → "The PR body shape";
a `✗` is an unchecked box and is read exactly as one). Both are structured signals, and they
answer different questions — did the reviewer pass it, and did anyone verify each
criterion. **Free prose is never an input**: not the review text around the trailer, not
the PR description, not a commit message. That is the injection boundary — a PR carries
text an attacker can write, so no quantity of it may clear anything. An unchecked box is
read as *state*, never as an argument.

**The mandatory lens set is `correctness`, `security`, `repro`** — the three the
`qa-reviewer` covers: below the `apex` tier by fanning out to parallel lens agents, at
`apex` by adjudicating them itself (its "second opinion" step). **All three must be present** in the
trailer. "Every lens listed is `done`" is not sufficient on its own: a trailer that simply
omits a lens would pass vacuously, which is the exact failure mode this contract exists to
stop. A lens that genuinely didn't apply is `skipped(<reason>)` — never absent.

**The clearance predicate — every clause must hold.** Consumers check **all** of it and
**name the failing clause** when refusing. Never substitute a shorter list; a partial
predicate is how a bad input gets accepted:

1. **A trailer exists and parses** as `okf-verdict v1`. Absent, malformed, or truncated ⇒ not cleared.
2. **`verdict: pass`.** `changes-requested` and `inconclusive` are refusals.
3. **`head_sha` equals the PR's current head.** A verdict for an earlier commit is stale.
4. **All three mandatory lenses are present**, each `done` or `skipped(<reason>)`.
5. **`unverified_criteria: none`.**
6. **`caveats: none`** — a self-declared caveat is disqualifying, not context.
7. **Every acceptance-criteria row in the PR body's table is `✓`.** One `✗` refuses — and
   so does one row the implementer marked `✓` that the checker's own re-derived table
   marks `FAIL` (see below), whoever cleared the review.
8. **`reviewer` is the independent reviewer** — never the implementing agent's own report.
   Under the PR author's own login, only a verdict matching a QA dispatch record counts (below).
9. **No reviewer-authored review thread is still unresolved.** A thread the PR
   author/executor resolved itself does not count unless the reviewer re-acknowledged it
   by re-reviewing the current head without re-raising.

For an **external reviewer** (e.g. CodeRabbit), which emits no trailer, clauses 1–6 are
replaced by: an identity-matched review at the current head, `state` not `DISMISSED`, and
the reviewer's own actionable-comment count **reconciled** against the comments actually
fetched — a truncated fetch looks exactly like a clean review. Clauses 7–9 still apply.
**A reviewer that declares it did not review** — rate-limited, quota exhausted, skipped —
counts as **no review**, even when a green check is published alongside it. That
combination is a refusal, not a pass.

**A green check from a reviewer that declined to review is not verification.** Clearance
requires a review **artifact that evidences a completed review** — a submitted review
object, a body carrying the reviewer's own evidence of having looked, or a parseable
verdict trailer — never a status-check conclusion, which reports only that the integration
ran. **Not-a-refusal is not evidence**, and that distinction is the whole gate: the
reviewer publishes an artifact on nearly every PR *before* it has read anything
("Currently processing new changes in this PR…", quoting the head), so a check that clears
whatever it cannot classify as a refusal clears that too. A refusal is identified by
**language**, never by the commit range it quotes: the refusal comment carries the same
`between <base> and <head>` line a real review carries, at the same head, so the range
cannot tell them apart. Unknown or unreadable reviewer state is **unverified**, never
clearance. `scripts/review-clearance.sh` computes exactly this, and exit 0 is its only
clearance.

**And merge-eligible means MERGEABLE ON THE HOST, which no review can supply.** A PR the
host reports `mergeable: CONFLICTING` or `mergeStateStatus: DIRTY` is never merge-eligible
and never appears under the awaiting-you heading, however green its checks and however
fresh its review: it is a **rebase round** for its own agent, and its task stays
`in-progress`. `review-clearance.sh` asks this **first**, before any artifact, and answers
**exit 7**; an **UNKNOWN** mergeability is **exit 2**, a hold, because the host computes it
lazily. **The value is re-read every tick and never cached** — it changes when the default
branch moves with no commit on the PR, which is how three PRs were presented as merge rows
on 2026-09-13 while GitHub reported all three DIRTY.

**The checker's table is required only where no external reviewer cleared the head, and it
is NOT the implementer's.** External means a `REVIEWERS` vendor login in
`review-clearance.sh` clearing by route A (a review object at the head) or route C (its
own review marker naming the head); a trailer or a `--reviewer` account that is no vendor
is internal. The PR body's `✓`/`✗` table is the *worker's* claim; the
`qa-reviewer` posts a second table as a PR comment, re-derived from the task's
`acceptance_criteria` and the diff, one `PASS`/`FAIL` per criterion with one command or
artifact per row and no partial credit. `scripts/pr-verdict-clearance.sh` reads the two
and is the reader for clause 7: **exit 0** they agree, **1** the worker passed a criterion
the checker failed, **3** the checker's table is malformed, **4** the checker posted under
the author's own login, **2** unknown. Only exit 0 is clearance.

**The identity rule is clause 8's, and on a solo bundle it is a KNOWN LIMIT rather than a
gate.** `pr-verdict-clearance.sh` compares the checker's `login` with the PR author's,
exactly as `review-clearance.sh` does — and where every agent shares one `gh` login, those
are equal by construction, so exit 4 is the answer and the routing to a human *is* the
gate — unless an external reviewer cleared the head, where no checker table is needed, or
**the verdict matches a QA dispatch record**. A second principal needs a second account
(`docs/sharing.md`), and nothing in a comment can evidence one that does not exist.

**The QA dispatch record, and exactly what it stops.** When the project-manager dispatches
`loopd:qa-reviewer` it runs `qa-dispatch.sh mint`, which appends the PR, the head SHA, the
role and the **sha256 of a fresh nonce** to the bundle's ignored `.loopd/.qa-dispatch/records`
and prints the nonce, which goes into the `qa-reviewer`'s brief and nowhere else. The spawned
session's full id goes in a second file beside it (`qa-dispatch.sh session`, `<head> <session> <epoch>`
per line, its profile remembered), so `records` keeps its six fields and the nonce match is unchanged. A verdict
under the PR author's own login counts — in `review-clearance.sh` route B, in
`pr-verdict-clearance.sh` and in `review-rounds.sh`'s QA count alike — only when its
`okf-verdict` trailer names that head, carries `dispatch: <nonce>` hashing to that record,
and was posted after it — in one unedited PR comment that is the only artifact from that
login carrying the nonce, because once posted the nonce is public and the same login can
post or edit another. **That is not a seal:** the same login can delete the QA's comment and
repost the public nonce under its own verdict, and that single unedited carrier clears; only
the PR timeline shows the deletion. It is the same-login limit, stated, not closed. **It stops a verdict nobody dispatched and a trailer the
implementer typed**: every role agent can read and write the bundle, which is why the
record holds a hash and never the nonce. **Out of scope:** a same-uid process that reads
the QA session's own transcript or its command line, or runs `qa-dispatch.sh mint` itself
— a shell on the same account is not a second principal, and nothing on one machine under
one login can make it one.

**A verdict that reports a refusal must carry its trailer, or it classifies as one.** The
fallback reviewer's job on a rate-limited PR is to *say* the hosted reviewer declined —
quoting the words, and the vendor's own sentinel. That prose matches the refusal language
the clearance check looks for, so a verdict read against the reviewer's own account
classifies as a refusal *of itself*: the reviewer disqualified for having reported
accurately. The `okf-verdict v1` trailer above is the guard, and this is its second job —
an artifact carrying a parseable trailer is a review whatever its prose quotes, because a
trailer is a structured claim and prose is never an input (see "Two structured inputs").
Fencing the quoted refusal also works and reads better, but it is not the guarantee:
fences hold only while they stay balanced.

**"Parseable" is load-bearing, and it is not "the string appears somewhere".** A consumer
must require the whole block — the `<!-- okf-verdict v1` marker alone on its line, a `-->`
closing it, and `verdict`, `reviewer` and a `head_sha` **equal to the head being cleared**
— and must accept it only from the account it was told to read. As a substring it is a
nineteen-character bypass that outranks every refusal: this repository's own diffs contain
the string, reviewers quote diffs, and anything that quotes one would otherwise declare
itself reviewed.

**And "not cleared" has more than one shape.** A review that exists but was made at an
*earlier* commit is **stale** by clause 3, not absent and not a refusal — the ordinary
state wherever the reviewer does not re-review every push. Say which one you mean when
you refuse; "the reviewer declined" about a real review of an older head is a false
report that sends the human looking for a quota that was never exhausted.

**One verdict per reviewed head — and a new head needs a new one.** A reviewer posts one
synthesized verdict for the commit it reviewed, never an early `pass` amended later. When
the head advances, clause 3 makes the old verdict stale, so that new head must be
**re-verified** and gets its own trailer (the loop re-dispatches; see the PM's step 4).
This is the normal path out of `changes-requested`: fix, push, get a fresh verdict for the
new commit. **Re-verifying a new head is not the same as the "don't re-review to confirm a
fix" cost rule** — that rule is about paying an *external* reviewer twice for the *same*
diff. A different commit is a different diff, and the merge gate cannot be satisfied by a
verdict for code that is no longer there.

**Why this is a contract and not a convention.** "Approve now, finish the analysis later"
is indistinguishable from a real pass once it is prose: an APPROVE whose own body said two
fanned-out lenses were still outstanding has cleared a money bug here before. Clause 7
carries the same weight for a different reason — role agents mark a row **`✗`**
when they could not actually verify it (the honest state; never mark `✓` for something you
couldn't confirm), because deterministic checks passing is not evidence for a criterion no
deterministic check covers.

**Two human authorities** keep this semi-autonomous. Both are the human's **by default**,
and each is the human's **absolutely** unless a project explicitly delegates it (next
paragraph) — there is no third way for the loop to acquire either:
1. **Promote `draft → ready`** — the only way work enters execution. By default the PM never sets `ready`;
   under `yolo` the top-level tick runs the companion's `yolo-promote.sh`, which `promote-permit.sh`,
   `yolo-clean.sh`, `well-specified.sh` and `commit-as.sh` re-check, and `deny-destructive.sh`'s
   `yolo_promote` refuses it, any `commit-as.sh project-manager` and an agent role's commit of an added
   `ready` to every other session.
   `scripts/promote.sh <task-doc>...` promotes several in one commit as the human; `deny-destructive.sh`'s
   `agent_commits_as_human` refuses it, `answer.sh`, `unblock.sh` and `commit-as.sh human` run directly in any
   session with an `agent_type`, the tick included.
2. **Merge the PR(s)** — by default the PM never merges; it only *reflects* a merge by setting `done`.

**Delegated authority (optional, and off by default).** A project's `autonomy` field
(default `gated`) can hand the merge gate to the loop — replacing the human with a
**machine** anchor, never a self-report. Under `yolo` it hands over promotion too (`AUTONOMY.md` →
"Promotion under `yolo`"). The available modes, their anchors, and
their preconditions live in **`AUTONOMY.md`**, which is also the capability's on/off
switch: **if no such file is found, there are no other modes and every project is `gated`
no matter what its `autonomy` field says.** Read it only when a project's `autonomy` is
something other than `gated` — most ticks never need it. Either way the human opts in per
project at creation; no agent escalates it.

**A PR that edits the merge gate's own files (`GATE_FILES` in `scripts/required-checks.sh`)
follows the mode too**, where `AUTONOMY.md` declares it with a `merges-gate-files: <mode>`
line. `scripts/gate-file-grant.sh` is the one reader: it takes the owning project's
`autonomy` from `project.md`'s frontmatter at the bundle's committed HEAD, through
`scripts/owning-project.sh`, the resolver `merge-permit.sh` shares. **It never covers the
core that decides the merge** — `deny-destructive.sh`, `merge-permit.sh`,
`resolve-autonomy.sh`, `clearance-receipt.sh`, `gate-file-grant.sh`, `owning-project.sh`,
`AUTONOMY.md` and what decides a promotion (`yolo-promote-path.sh`, `yolo-keep-guards.sh`, …) — nor `.github/required-checks.txt` where it is the source. A PR touching
one, a `gated` project, an absent `AUTONOMY.md`, an unresolved bundle and owning projects in
different modes all keep exit 4: the human merges. Each gate-file PR the loop merged shows
one `👀 review` row in `AWAITING.md` until `/loopd:update` installs a different version.

**There are exactly TWO places that file can be, and `scripts/resolve-autonomy.sh` is the
one reader of both.** Nothing else may re-derive this; a second reader is a second answer
to "may the loop merge without a human".

| Order | Where | What makes it count |
|---|---|---|
| 1 | **`<bundle>/AUTONOMY.md`** — the bundle root | The file simply being there. **Root wins outright**, so a bundle that carries its own real file keeps working byte for byte, with or without any companion, and no companion can override what it says. |
| 2 | **`<companion plugin root>/companion/AUTONOMY.md`** — an installed companion plugin | The plugin being **INSTALLED**, read from the installed-plugins registry (`installed_plugins.json`), and installed from the **same marketplace core itself came from**. |

**Location 2 is decided by the registry and NEVER by the plugin cache tree, and that
distinction is the whole of "uninstall turns it off".** The cache keeps every version ever
fetched, uninstalled ones included — measured: 11 stale version directories on a machine
with the companion uninstalled, its `companion/AUTONOMY.md` still sitting on disk in each
one. A resolver that answered from the cache would therefore keep answering *installed*
forever, and the human's merge gate would stay delegated after the human
removed the thing that delegated them, with nothing anywhere saying so. So: **the registry
is the only authority for location 2**, a registry entry naming a directory that is gone
is not a companion (the answer is not "find another cached version"), and **every unknown
resolves to `gated`** — no registry, an unparseable one, a format this reader does not
understand. The safe end of an unknown is the end where the human keeps both gates.
`tests/companion-plugins.test.sh` pins the uninstalled-but-cached case against a fixture
laid out exactly as the real cache is.

**Research tasks (`kind: research`) are human-driven.** Same statuses, but no PRs
and no role-agent dispatch — the human (with Claude in-session) produces the
deliverable. The PM still **refines** them (turns `deliverables` into concrete
`acceptance_criteria`, surfaces `open_questions`) and **tracks/reflects** status,
but **never dispatches** them. The mapping: `ready` = approved to work on now;
`in-progress` = being drafted; `in-review` = a draft deliverable is up for human
review; `done` = the deliverable is **approved** (record paths in `artifacts:` and
point to them from `# Result`). Approval of the deliverable replaces the merge gate.
Undispatched, it gets a `👉 do` row; the owner closes it: `answer.sh --done`.

Everything between `ready` and `done` is the PM's to drive autonomously.

## Decisions name the human

**Every human decision a document records carries `by <login>`, in one form, and it is a
GitHub login — never an address** (`people` maps the two, and an email in a task document
is the no-PII rule broken). Git history knows who authored the bundle commit; the document
a reader opens has to say it too, or a shared bundle's audit trail is a `git log`
archaeology exercise. The four stamps: an `answered_questions` (or `acknowledged_decisions`) entry reads
`<ISO 8601> by <login> · <the entry verbatim>`; a promotion `draft → ready` is stamped by
the **next tick** as one `# Notes` line, `promoted <ISO 8601> by <login>` (the loop's own
promotion writes `promoted <ISO 8601> · yolo-promote.sh`, with no login); a preview
approval is `preview approved <ISO 8601> by <login>` on the same list; and a project
closeout's `log.md` entry, plus **every tick ledger line**, names the login the decision
or the tick ran as (`* TICK <ISO 8601> by <login> …`). `scripts/decision-stamp.sh` is the
one resolver — `--self` for a decision taken in this session, `--author`/`--promotion` for
one that arrived as a commit, which is how a **hand**-promotion and a reply pushed from the
*other* clone attribute to the other human rather than to whoever's loop noticed. It
resolves the git author's email through `people`, and where it cannot it prints
`<unknown>`: the stamp is written anyway, because an omitted stamp is indistinguishable
from a decision nobody made. The loop's own name is `loopd:project-manager` — a colon no
GitHub login can hold — and it never stamps an answer: a sweep note ("Evidence sweep")
answers nothing, and the human's ` --- ok` that folds it is stamped by that human.
**None of this is a gate** — no validator checks it, nothing
blocks on it, and a missing stamp is a later tick's to add.

# Ownership on a shared instance

An instance may be shared by more than one human: each clones the same bundle repo
and runs their own `/loopd:dispatch`, so both see one set of projects and one knowledge base,
and can hand a project or a single task to the other. `owner` is what keeps their two
loops from doing the same work twice — and it is also what lets each clone's **own**
locally rendered board separate their projects from the other's, since every owner but
this one is read from the tracked task documents at this clone's git `HEAD`.

**Two operations, not one chain.** Deciding whether a task is *this clone's* means
first **resolving** who owns it (the four steps below), then **comparing** that owner
against this clone's `ownerGithubUser`. Writing `ownerGithubUser` into the resolution
chain as a third owner source is the mistake to avoid: it reads as though setting it
*assigns* unowned work, when in fact it only answers "who am I?".

**Resolution order — four steps, and every doc naming `owner` states all four:**

1. the task's own `owner:` (`projects/<slug>/tasks/<id>.md`);
2. else the owning project's `owner:` (`projects/<slug>/project.md`) — the normal
   place to set it, since work is usually handed over a project at a time;
3. else **`defaultOwner`** from `instance.config.json` — **tracked**, see below;
4. else nobody: the task is **unowned**, and every clone treats it as its own.

Absence is never an error at any step. With none of the three keys set, step 4 clears
everything, which is exactly how a single-human instance already behaves.

**`defaultOwner` is tracked, and deliberately not overridable per machine.** Step 4 is
a **double-dispatch bug** as soon as a bundle has two clones: an unowned task resolves
to "mine" on clone A *and* "mine" on clone B, so both loops dispatch it — the very
thing ownership exists to prevent. `defaultOwner` closes that by naming, in the file
**both** clones read, who unowned work belongs to; exactly one clone then matches. That
guarantee only holds while both clones agree, so this is the one key here that is read
from the tracked config **only**. A local override would let them disagree and would
reintroduce the bug.

**"This clone's human" is a separate question** — who *you* are, not who owns a task —
and comes from `ownerGithubUser` (`instance.config.local.json`, else
`instance.config.json`). On a shared bundle it belongs in the **local** file: a tracked
value makes both clones claim the same identity, so one would dispatch the other's
work. **Absent from both, this clone has no configured human**: unowned tasks still
clear (step 4), and a task naming an owner is refused, because an unconfigured clone
cannot prove the name is its own.

The value is a **GitHub username**, never an email — public, stable, and it keeps
addresses out of tracked documents, the same no-PII rule that governs every other
field here. Comparison is case-insensitive.

**Not to be confused with `owner:` on a `Service`.** That is a different,
pre-existing field: free text naming the owning *team or person* for a system in the
knowledge base, purely descriptive, and nothing reads it. The dispatch gate reads
`owner` **only** on `Project` and `Task` documents, and a `Service` is neither — so
the two never meet. Don't unify them: one is a routing note about a system, the other
is a machine-compared identity.

**Ownership no longer gates dispatch only: a project owned by another human is
read-only for this clone's tick.** `scripts/task-owner.sh <task-path>` is the resolver, and
**exit 0 is the only clearance**: the loop dispatches a `ready` build task only when it
exits 0. Beyond dispatch, **no tick write lands under `projects/<slug>/` of a project
`task-owner.sh <project.md>` answers exit 1 for**, whether that owner looks live or absent —
refine, answer folds, critiques, `design.md`, holds, reflects, reclaims, the promotion
stamp and the close proposal included. Exit 2 is read-only on **both** clones and a repair
row for both humans. **The unit is the project**: its owner's clone writes every
project-level file; a task owned by another human inside it gates only that human's
dispatch. `scripts/owner-gate.sh --write <task, project or PR>` is the one seam the tick
and its writers (`reclaim-worktree.sh`, `step4-hold.sh`, `rebase-pr.sh`, a PR comment, a
yolo merge) run first; `tick-delta.sh` drops every owed line of such a project, so its work
never wakes this clone. `session-sweep.sh` still stops a session on this machine whatever
task it serves, and skips only the task-document writes.

**What stays open:** promotion (`draft → ready`) by either human; every human-started
command — `answer.sh`, `reply.sh`, `answer.sh --grant`, `answer.sh --note`, `/loopd:add-task`,
`/loopd:close-project`, `/loopd:handoff` and the tick's web queue — because each is the
human's own write; an unowned project (no `owner:`, no `defaultOwner`), as before; and an
in-flight task stays with the clone that dispatched it until it is terminal, then the
project owner's clone takes over. **`coverOwners`** (`instance.config.local.json` only,
"Per-machine config overrides") opens every tick write for a named owner while
`owner-gate.sh` reads them absent — never dispatch, never recovery of a session this machine
cannot list. **Remove it when that owner returns.** A task whose `depends_on` names another
owner's unfinished task is reported as a held dependency every tick — a `held-dep` digest
line and a `⏸ waits` row — and `coverOwners` is the only override.

**Liveness is read only for that cover and for the report.** `owner-gate.sh` reads the
tick ledger at `origin/<branch>` after a bounded fetch: live while it holds an open entry
by that owner with no close, at any age, or a `* TICK <ts> by <login>` line within the
tracked `ownerLiveMinutes` (absent ⇒ 60); no origin, a failed fetch or an unreadable
ledger is live. **Known limit:** a clone that cannot push looks absent to the other.

**The loop still sees and reports the other human's work** — that is the entire
point of sharing. Only `AWAITING.md` narrows: it queues decisions *this* human can
act on. Someone else's tasks appear in the tick report (`theirs` lines) and on the board,
read-only, not in the queue.

**It is not a lock.** Git is not a lock, and neither is this. It stops two loops
double-dispatching the *same* task. It does not stop two loops acting in the same
tick window on tasks they each own, or two humans pushing the control panel at once
— those stay ordinary git conflicts, resolved the ordinary way. Claiming more than
that would be claiming a guarantee the mechanism cannot make.

**Derived files are not shared.** `index.md` (root and per-project) is regenerated
every tick from the documents, so on a shared instance it is gitignored like
`AWAITING.md` and `SNAPSHOT.json` — a derived file two loops rewrite is a merge
conflict on every push, and the documents it summarises are the source of truth.
`knowledge/index.md` stays **tracked**: it is the KB's lookup surface, it changes only
when the KB changes rather than every tick, and an agent told to scan it needs it to exist
in a fresh clone. It is **derived all the same** — `build-kb-index.sh` rebuilds it from
frontmatter and `--check` fails when the two disagree, so it is regenerated and committed,
never hand-edited. **No agent edits it directly** — the `cataloguer` and every role agent
write documents and let the generator write the row; `commit-as.sh` regenerates and stages
it whenever a staged path is under `knowledge/`, and `validate-bundle.sh` warns on a row the
generator would not produce.

## A mounted knowledge base

**Absent a `knowledge` key in `instance.config.json`, nothing here applies but
`knowledgeSources[]`**: `knowledge/` is a plain folder of this bundle's own repo and every
path below stays exactly as it is.

Set, `knowledge: { repo, path, ref? }` mounts an organisation's canonical KB at
`knowledge/`, so several bundles — and people on other harnesses, who read plain markdown
and need no plugin — share one copy.

| | |
|---|---|
| `repo` | `org/name`, cloned over **the same transport and host as this bundle's own `origin`** — SSH bundle, SSH clone. An `http://` origin lends its host but not its scheme: the clone is HTTPS, never plaintext. A full URL is taken verbatim, which is the override. |
| `path` | `/` for the repo root, or `knowledge` for a top-level folder of that name inside a shared repo. |
| `ref` | a **BRANCH** (default `main`). A tag or a SHA is refused **by name**: it checks out a detached HEAD the write path cannot push. A repo with **no commits** is refused by name too — a host reports a default branch for it, but no branch exists — with the command that creates the first one. |

**The mount is a nested clone — not a symlink and not a submodule.** `knowledge/` becomes a
real directory, gitignored in the bundle, so `find knowledge -type f` descends it exactly as
it always did and every reader is unchanged. The clone is **per bundle**: two bundles
pointing at the same KB repo each get their own, so neither can leave the other a dirty tree
or a half-finished rebase. A fresh clone reaches a populated KB with one command,
`scripts/kb-sync.sh mount`. Nothing tracked names a per-machine path.

**One writer per bundle, and it is the tick.** No role agent writes into `knowledge/`: they
return `Finding`s in their result exactly as they do today and the tick commits them through
`kb-sync.sh`, so agents never share one git tree. `commit-as.sh` **refuses** a path under the
mount by name rather than silently committing nothing.

**The write path is one bounded transaction** — `kb-sync.sh commit`: rebase, regenerate
`index.md`, commit, push, **one** retry on a rejected push, then **stop and report**. It
never force-pushes, never leaves a local KB commit unpushed without saying so, and runs
`git rebase --abort` itself on every failure path, so no `.git/rebase-merge` is left for the
next reader. A KB commit is authored as **the human** (name and email from `people[]`) with
the AI as a `Co-Authored-By:` trailer naming the role and the tool — human author, AI
co-author, never the reverse, so `git blame` on a KB file attributes to a person.

**`index.md` is never merged.** On a rebase conflict in it the sync takes neither side and
reruns `build-kb-index.sh`. The KB's log (`log.md`, `log/*.md`) merges as a union of lines,
so two clones' appends both land. A conflict in any other file is a real collision and stops
for a human.

**Reads are bounded and never fatal.** The dispatch tick fast-forwards the mount at its
start and a `SessionStart` hook does the same; both carry an explicit timeout (git has none
of its own and macOS ships no `timeout`), and a failed pull is reported, never fatal.
**A failed network call is reported by CAUSE, and only a call with no recognised cause is
reported as the bound elapsing** — a credential failure named as a timeout invites raising
the bound, which cannot fix it. Git's stderr decides which cause; it is never itself
printed, because remote-influenced text in a line a human and an agent both read is an
injection surface, and the phrases are a fixed vocabulary the sync owns. Nothing here runs
on a terminal, so `GIT_TERMINAL_PROMPT=0` is set: git fails at once instead of blocking on a
username prompt — as are `GIT_ASKPASS` (empty, which also suppresses `core.askPass` and
the `SSH_ASKPASS` fallback) and `SSH_ASKPASS_REQUIRE=never`, because an inherited askpass
spends the whole bound and then reads as elapsed time too. Credential helpers run before
any of that and are untouched, so an HTTPS bundle that has one still authenticates.

**The KB journals shard per month once shared** — `knowledge/log/<YYYY-MM>.md` and
`knowledge/papercuts/<YYYY-MM>.md`; readers take the flat file and the shards both, so an
unmounted bundle keeps `knowledge/papercuts.md`.

**The tick ledger shards per UTC month too** — `.loopd/log/<YYYY-MM>.md`, the PM's, and
**not** a KB artifact. A writer appends to the file `tick-delta.sh ledger-target` prints: the
flat **`.loopd/log.md`** while one exists, else the current month's shard, created bare (no
heading) when missing. A `close:` line goes beside its open line, in whichever file holds
it, even after the month turned, and `record` prints that file for the commit. Readers take
the flat file plus this month's and last month's shards; a full-history reader takes every
shard. No merge driver: two clones appending to one shard rebase exactly as they did on the
flat file.

**`/loopd:init` splits a flat `.loopd/log.md` into its shards** (`ledger-fold.sh migrate`),
only on a clean tracked tree with no tick lock held and after a pull leaves it up to date;
it commits and pushes at once. A line goes to the month of its own ISO timestamp, else of
its `## <date>` heading, else of the nearest dated line before it, else the oldest month,
which also takes the seed header. A fresh bundle starts with this month's bare shard. A
clone still appending to the flat file is folded, never stopped: the tick's pull folds a
modify/delete on `.loopd/log.md` alone, and the tick folds a flat file it finds beside the
shards before it writes; a `* TICK` line already in its shard is not added twice.

**`.loopd/upstream-proposals.md` holds the papercut proposals for loopd PLUGIN surfaces**,
which no project in an instance owns. A surface is a plugin surface only when its name
resolves in the installed plugin (`papercuts.sh classify --surface <s>`); every other
surface is instance-owned and its proposal becomes a `draft` task in its owning project.
`papercuts.sh propose`, `dismiss`, `progress` and `resolve` are the only writers — one
appended line each, never edited; an empty edit, reason or ref, a `|` in it, or a future
`--date` is refused. A plugin root the script cannot verify — `CLAUDE_PLUGIN_ROOT` naming
another tree, or no `VERSION` beside `scripts/` — exits 2 rather than classify:

```
DATE | KIND:NAME | proposal | <concrete edit>
DATE | KIND:NAME | dismissed | <reason>
DATE | KIND:NAME | in-progress | <ref> (proposed <YYYY-MM-DD>)
DATE | KIND:NAME | done | <ref> (proposed <YYYY-MM-DD>)
```

**`progress` and `resolve` move a filed proposal, and nothing runs them automatically**: the
human, or the session that files the fix, runs `papercuts.sh progress --surface <s> --ref
<r>` when the fix is under way and `resolve` when it has landed, and commits the file. The
row names its proposal by date — `(proposed <YYYY-MM-DD>)` — taken from the surface's one
proposal, or from `--proposed <date>`, which is required when the surface has two or more;
two proposals on one surface and date are both kept, and the date names the later. The
proposal row is the only ownership proof, so a surface the fix renamed or deleted still
resolves. `dismiss --proposed <date>` closes a filed proposal as dismissed and ends
`(proposed <date>)` the same way; a bare `dismiss` stays an entry of its own. A row dated
before its proposal, or written after that proposal's `done` or `dismissed` row, is refused.
`papercuts.sh proposals` prints each proposal once — pending, in progress, done or dismissed
— by its latest line in file order, and counts a future-dated, malformed or orphan row
(a `(proposed <date>)` matching no proposal) as malformed.

The file is tracked and committed with `commit-as.sh` — by the PM at the tick, by
`/loopd:close-project` at closeout — and it sits outside `knowledge/` on purpose: never
KB-synced, kept as one file, never read as a concept doc. `papercuts.sh pass` refuses while a
well-formed entry since the last pass names a plugin surface with no `proposal` or bare
`dismissed` row under `## Entries` dated from the entry to the pass — an `in-progress`,
`done` or `dismiss --proposed` row never releases it; a malformed entry is counted on its own and never classified. A `👉 do` row may
point at the file but is never the only record — hand-offs render from the ignored
`.loopd/.handoffs/`.

**`knowledgeSources[]`** mounts read-only corpora through the same script and the same
scheme, at `knowledge-sources/<repo-name>/`; a `path` is checked out sparsely under that
folder, and two entries whose repo names collide are reported rather than mounted over each
other. They are never written, never pushed and never index-regenerated. Sources mount
with or without `knowledge`: absent it, `knowledge/` stays the bundle's own folder,
committed with `commit-as.sh`, and `kb-sync.sh commit` exits 3.

**Migrating an existing bundle** is `scripts/kb-migrate.sh`: one recorded commit pair —
`git mv` into the KB repo, `git rm --cached` plus the `/knowledge/` ignore line here. It
refuses a dirty tree and prints what it moved. A run that stopped part-way is finished by
running it again, and nothing leaves the index until every file is read back from the remote. A clone that pulls that commit before it has
synced sees **no** `knowledge/` at all and one instruction naming the sync command; a sync
that finds a real `knowledge/` folder already there **refuses** and prints the migration
command rather than cloning over it.

## Per-machine config overrides

`instance.config.json` is **tracked**, so every value in it is a statement both clones
read. Some values cannot be shared: an absolute path on one machine, or which human a
clone belongs to. Those go in **`instance.config.local.json`** beside it — gitignored
(`/loopd:init` adds the line), read **first**, and **entirely optional: no local file
means the tracked file answers exactly as it always did.**

**JSON `null` is ABSENCE, not a value.** A key or entry set to `null` in either file reads
exactly as one that is not there: `scripts/resolve-config.sh` prints nothing and exits 1,
and the caller applies the fallback its own document states. So a **local `null` unsets an
inherited key** — `{ "maxAgentsInFlight": null }` in the per-machine file drops back to
whatever the *caller's* documented default is, rather than to the tracked number. Without
this rule the readers would hand `null` on as a value: a `"models": {"deep": null}` once
made `resolve-model.sh` print the literal alias `null` and exit 0.

**This is the one place the overridable set is listed. Don't scatter it.**

| Key | Overridable? | Absent ⇒ |
|---|---|---|
| `ownerGithubUser` | **yes** — who this clone is | no configured human: unowned tasks clear, owned ones refuse |
| `authorEmail` | **yes** — this machine's commit address | `people[ownerGithubUser]`, else the tracked `authorEmail`, else `git config user.email` |
| `reposRoot` | **yes** — an absolute path on this machine | the readers report it as unset and skip; nothing is guessed |
| `worktreeRoot` | **yes** — an absolute path on this machine | `<reposRoot>/_wt`, which is also still swept as the legacy root |
| `boardInstances` | **yes** — a list of paths to sibling instances | just this instance |
| `board` | **no** — one instance, one answer, and `/loopd:init` reads it from the tracked file at stamp time | a leftover: `SNAPSHOT.json` presence is the switch; `false` is off until a stamp converts it, `true` does nothing |
| `boardServe` | **no** — tracked, like `board`, and off whenever `board` is `false` | on: a session starting in the bundle starts `board-serve.sh --detach --auto` if nothing serves, and the server stops a few seconds after the last session on the bundle ends or dies; a server started by hand outlives every session |
| `awaiting` | **no** — one instance, one answer, read from the tracked file by `/loopd:init` and every queue reader; a local-only copy is reported `MISPLACED` | on: `AWAITING.md` is created on any stamp that finds it missing. `false` ⇒ never created, and the banner, status line, `/loopd:whats-up` and `push-state.sh` stay off the queue |
| `boardArtifactUrl` | **local ONLY** — the page **this clone** published with `/loopd:board publish`. Never in the tracked file, and never seeded: publishing is account-scoped, so a shared value is one clone's URL that the other can never write | nothing was published from this machine; the banner prints the `file://` path alone and the tick says nothing about a published page |
| `boardPort` | **local ONLY** — a port is a property of this laptop, and two clones on one machine must not share one | derived from the bundle path, 40000–49999 |
| `models` | **yes**, and **seeded** — which model each tier costs **this human**. `/loopd:init` writes this key into the local file on any stamp that finds it missing, so local is normally the layer in force and the banner reads `local` | the tracked map, which stays as the fallback; absent from **both**, `resolve-model.sh` prints nothing on stdout, **says so on stderr**, and exits 1 |
| `roleTiers` | **yes**, and **seeded** on the same terms — the same bill, per agent. **A partial override replaces only the entries it names**, so moving one agent to a cheaper tier leaves every other agent's tier standing, and the installer never tops a partial map up | as `models` above |
| `roleEffort` | **yes**, and **seeded** on the same terms as `roleTiers` (local first, tracked second, merged per entry) — effort is spend too. An entry may name a plugin agent with no `roleTiers` entry (`failure-analyst`) | no `effort` is passed: `resolve-effort.sh` prints nothing and exits 0. An unknown level exits 1 and `/loopd:welcome check` names it |
| `maxAgentsInFlight` | **yes** — how many agents **this machine** can carry (below) | the tracked value; absent from both, `resolve-max-agents.sh` prints nothing and exits 1, and the caller applies the fallback its own document states |
| `maxRepeatedToolCalls` | **yes** — a doom loop is a spend, and how tolerant a machine is of one is a per-machine call | **off**: `agent-control.sh` hashes, counts and writes nothing, so a bundle that predates the key is unaffected. Set it (the seed ships **3**) and an armed instance refuses one agent's Nth identical tool call with a `deny`, never a kill. **Reach:** enforced by `agent-control.sh` for an in-session subagent (on `agent_id`) and a top-level `claude --bg --agent` role session (on `session_id`), never the PM tick or the owner's own session; a role session's clock and counter restart when step 4 runs `control.sh round` before a resume (`docs/pm-design.md`) |
| `stuckSignature` | **yes** — a shadow counter's cost and noise are a per-machine call, like the doom loop's | **off**: `agent-control.sh` hashes, counts and writes nothing beyond one cache line. `true` (the seed) ⇒ C=18 calls, N=3 repeats, E=8 errors; an object `{calls, repeats, errors}` overrides any of them. An armed instance then writes one `stuck-signature` line per agent or role round to `control.log` and **denies nothing**. Same reach as `maxRepeatedToolCalls`; registered on `PostToolUseFailure` |
| `agentBudget` | **yes** — a round's spend ceiling is a per-machine call, like the time cap's | **off** when absent, `null`, `false` or `tokens: 0`: `agent-control.sh` reads, writes and shows nothing. `{tokens, everyCalls}` (`everyCalls` absent ⇒ 20; no `tokens` ⇒ no ceiling) on an **armed** instance adds one `additionalContext` line every `everyCalls` calls: tokens this round (`session-usage.sh`'s unit, read from the session's own transcript), cost at `hooks/model-prices.json` (`cost unknown` for an unpriced model), elapsed minutes and the ceiling. At or past `tokens` it logs one `agent-budget … tokens= last= ceiling=` line per round and denies every call but the time cap's wrap-up allowlist until `control.sh round`, which logs the round's final total; an unread figure never denies and is re-read next call (one `tokens=unknown` line a round). The ceiling covers the session's own transcript only: its `agent_id` children are neither metered nor denied. **Reach:** a top-level `claude --bg --agent` role session only, never an `agent_id` subagent, the PM tick or the owner's own session; `control.sh round` restarts the round's total. `/loopd:welcome check` notes it when set on an unarmed bundle |
| `core` | **yes**, merged **per verb** — rolling one machine back is flipping its flag | every verb **`shadow`**: `core-shim.sh` runs the bash, whose output wins, then the core detached, recording a difference in `.loopd/.core-diff/<date>.jsonl`. A map `{ "<verb>": "off" \| "shadow" \| "on" }`; `off` runs the bash alone, `on` the core alone, any other value reads as `off` with one stderr line. The seed ships `reviewer: off`. No Python 3.15 or newer (`loopd-python` exit 3) ⇒ the bash alone |
| `maxAgentMinutes` | **yes** — an hour of agent is a spend, and how long one machine tolerates is a per-machine call | **45**, for every role `roleMinutes` does not name: past it an armed instance refuses the agent's next tool call with a `deny` that says to commit, push, open or update the PR and report. `Read`/`Grep`/`Glob`, the subagent handback that delivers its report, a role session's edit of the task document whose `session:` names it, and a shell command made only of `git add\|commit\|push`, `commit-as.sh`, `cd` and `gh pr create\|edit\|view\|checks` stay allowed so that report is accurate; `0` (or anything not a positive integer) is off. **Reach:** enforced by `agent-control.sh` for an in-session subagent (on `agent_id`) and a top-level `claude --bg --agent` role session (on `session_id`), never the PM tick or the owner's own session (`docs/pm-design.md`) |
| `maxIdleMinutes` | **yes** — how long one machine keeps a finished turn resident is a per-machine call | **120**: the tick's `session-sweep.sh` runs `claude stop` on an open task's live, not-`blocked` `claude --bg` session whose last assistant turn is older; the task stays open, the stop keeps it resumable and frees its slot. `0` (or anything not a positive integer) is off |
| `maxStalledMinutes` | **yes** — the same call, sooner, for a turn that finished on a PR nobody is moving | **30**: the same sweep stops such a session as `stalled` before `maxIdleMinutes` — idle, its last assistant turn and its task's newest open PR's head commit both older, no child in flight and no required check pending at that head (a pending reviewer does not exempt it), and not a `qa-reviewer`'s. It runs `stall-counter.sh record` with `pr head still <sha>` (escalated at `maxStallRounds`); below the cap the next tick resumes the session once, with no `AWAITING.md` row. The heads come from `tick-delta.sh`'s one PR read; no read ⇒ never `stalled`. `0` (or anything not a positive integer) is off |
| `maxPromptMinutes` | **yes** — how long a session may sit on a permission prompt is the same per-machine call | **15**: the session sweep stops a role or `qa-reviewer` session `blocked` on a `permission prompt` whose pending call is older. A role session is resumed once; a second stall after the same dispatch is a hand-off. A QA session is only stopped, and `review-next.sh` owes the rerun. `0` (or anything not a positive integer) is off |
| `maxBlockedMinutes` | **yes** — the same per-machine call for a session blocked with no round recorded | **60**: the session sweep stops an open, not-`blocked` task's `blocked` role session, pid or none, with no `waitingFor`, no job `needs` and no open question, whose last assistant turn is older and whose `agent-sessions.sh recorded` answer is `unrecorded … check-dispatch=1\|4\|5`; it writes `blocked stop <uuid> · unrecorded` under `# Notes`, the next tick resumes or re-rounds the task, and at `maxStallRounds` such notes since the last escalation escalate it. `0` (or anything not a positive integer) is off |
| `closeLingerMinutes` | **no** — tracked, like `maxStallRounds` | **10**: `tick-reap.sh` holds a tick whose close is committed while its turn runs or a child is live, for at most this many minutes after the close commit's committer date; then it writes a `not run` receipt per critique in `.loopd/.tick-start/critiques`, releases the lock and stops the session with its children, and `dispatch-pass.sh` runs `tick-end.sh record`. `0` or anything not a positive integer is 10 |
| `maxBgRoundMinutes` | **yes** — the same call for a round that never ends | **240** — overturning stop-leaking-bg-sessions D3's 24 hours on 2026-11-02, when the longest healthy round was ~1h19m and a hung `pty.spawn` round held `busy` 1h50m: the same sweep stops an open task's `busy` session whose current round — its last text user turn, never a `tool_result` — began earlier, and files a `👉 do` hand-off through `session-handoff.sh --busy`. The only bound that stops a `busy` row; `0` (or anything not a positive integer) is off |
| `minFreeDiskGb` | **yes** — how much disk this machine keeps free is a per-machine fact | **no gate**: step 3 dispatches whatever the disk. Set (decimal GB, e.g. `20`), `resource-gate.sh` measures free space on the filesystem holding `worktreeRoot` (absent, `<reposRoot>/_wt`) and step 3 spawns nothing that tick while it is below; a measurement that fails is `UNKNOWN` and allows. Anything not a positive number is no gate |
| `minFreeMemGb` | **yes** — the same call for memory | **no gate**. Set (decimal GB), the same gate on available memory — macOS free + inactive + purgeable pages, Linux MemAvailable, never free pages alone |
| `roleMinutes` | **yes**, merged **per role** like `roleTiers` — a map of role → minutes that replaces `maxAgentMinutes` for the roles it names | `project-manager` **180** (a tick walks the whole bundle and grows with it); every other role `maxAgentMinutes` |
| `defaultOwner` | **no, by design** | step 4 above: unowned, so every clone treats it as its own |
| `people` | **no** — a shared directory of who is who | no lookup; the `authorEmail` chain answers |
| `uiGlobs` | **no** — which paths of a repo are UI is a fact about the repo, and both clones must call the same PR UI | **no globs**: a PR is UI only when its task sets `ui: true`. A map `{ "<owner>/<repo>": ["<glob>", ...] }`; a diff touching one makes the PR UI (`conventions/pr-body.md` → "UI evidence: a screenshot per changed screen") |
| `commitAttribution` | **yes** — the tracked file is where an organisation states its policy; the local file is how one machine departs from it | `claude`: a target-repo commit keeps the `Co-Authored-By: Claude` trailer, because Claude co-authored it, and a PR body the attribution line the harness instructs. `none` drops the trailer, the session URL and the PR line |
| `ticketPrefix` | **no** — it names the organisation's ticket system, a shared fact both clones' PR titles must agree on | **no tag**: a PR title is `<type>: <subject>` with nothing appended. Set (a Jira-shaped key, e.g. `ABC`), titles end `[ABC-<n>]`, or `[ABC-0]` when the task names no ticket. `dispatch-brief.sh` resolves it into the brief's `## PR title`; no agent reads it |
| `coverOwners` | **local ONLY** — covering for an absent colleague is one machine's choice, and a tracked copy would let one clone grant itself the other's work, so `owner-gate.sh` reads it from `instance.config.local.json` alone | **no cover**: another owner's project is read-only for this clone's tick. A list of GitHub logins; while a named owner reads absent (no open tick entry and no tick line within the tracked `ownerLiveMinutes`, absent ⇒ 60) every tick write on their work opens, never dispatch and never recovery of a session this machine cannot list. **Remove it when that owner returns** |
| `slackToken` | **local ONLY** — a credential: `validate-bundle.sh` errors on a tracked copy, and `resolve-config.sh` answers `***` for it in every mode | **the `LOOPD_SLACK_TOKEN` environment variable**, which wins when both are set; neither ⇒ no Slack post, and a `reviewers` entry's `slack:#<channel>` trigger files one `do` entry for the owner instead. A Slack bot token with `chat:write`, read inside `plugin/core`'s effects port and by nothing else: never an argument, a log line, the shadow record or a tracked file |
| `reclaimIgnoreOk` | **yes** — which build output a machine's worktrees produce is a per-machine fact | `reclaim-worktree.sh`'s built-in G12 list alone. An array of path-component names added to it, matched at any depth below plain directories like the built-in ones; a name starting with `.env` is warned about and never added |
| `externalReviewer` | **no, by design** — it names **where this code may be sent**. That is policy, not preference: one clone silently routing diffs to a different reviewer is precisely the disagreement that breaks it, and it breaks in the direction nobody notices | the CodeRabbit CLI |
| `reviewers` | **no, by design** — which reviewer a repo's PRs get is a fact about the repo, and both clones must request the same one; an entry in `instance.config.local.json` is ignored | **`requiredReviewers`, else detection** (`coderabbit`, else `qa`). A map from `<owner>/<repo>` to `{"login", "trigger"}`, `"qa"`, a list with each reviewer's own `waitMinutes` and `rounds`, or `{"coderabbit": <bool>, "mode": "all"\|"first", "reviewers": [ … ]}`; a malformed entry exits 2 from `resolve-reviewer.sh`, never `qa`. A `slack:#<channel>` trigger is posted by `slack-trigger.sh`, never commented. Every form, and what each script does with it: [`docs/reference.md` → "The `reviewers` entry"](https://github.com/cbmono/loopd/blob/main/docs/reference.md#the-reviewers-entry) |
| `requiredReviewers` | **no** — a merge policy both clones must agree on | **`[]`, off**. A list of GitHub logins (an App as `<name>[bot]`; case and `[bot]` ignored) whose review every PR waits for, in each repo with no `reviewers` entry — one holding only `coderabbit` does not count — and ahead of `coderabbitUntil`. **loopd never requests the review**: CODEOWNERS, the host's reviewer request or the reviewer's own automation does. Until each login has reviewed some head, `review-next.sh` answers `hold` (`waiting on review from <login>`) and `required-checks.sh` refuses; past `reviewerWaitMinutes` from the PR's last ready-for-review, else its creation it is one counted `⏸ held` row. A login passes only where its latest `APPROVED`/`CHANGES_REQUESTED` is `APPROVED` at the head, else it holds, a `⏸ held` row past `reviewerWaitMinutes` from the head's push or at 3 heads of change requests. `CHANGES_REQUESTED` at the head, an open thread or a failed `okf-verdict` is an implementer round. No other reviewer is requested or waited for, and `qa-reviewer` is never substituted. A login that is the PR's author holds for the owner. An `APPROVED` carrying an `okf-verdict` trailer is internal: a `yolo` merge needs the checker table, else the owner merges. Only `plugin/core` reads it: a malformed value, or no Python 3.15, exits 2 |
| `coderabbitRounds` | **no** — a merge policy both clones must agree on | **1**: `review-rounds.sh --for coderabbit` refuses another external-reviewer round once one PR has had one. A configured non-CodeRabbit reviewer counts its own rounds against its `rounds`, else this key, else 1 where this is `0` — so `0` skips no such reviewer; a listed reviewer past its cap with no review at the head is replaced by the `qa-reviewer` round, never merged past. Any integer ≥ 0 (`0` runs none); anything else — `true`, `"1"`, `-1`, `1.0` — makes `resolve-review-config.sh` exit 1 naming the key, and `/loopd:welcome check` warns |
| `coderabbitUntil` | **no** — a merge policy both clones must agree on | **never off by date**. A UTC date `YYYY-MM-DD`: on and after it CodeRabbit is off bundle-wide; a repo's `reviewers` entry `"coderabbit": false` turns it off for that repo alone (`{"coderabbit": false}` with no `login` resolves to `qa`), and `"coderabbit": true` keeps it on there past the date. Off: `resolve-reviewer.sh` answers `qa qa-reviewer -` before its detection cache, nothing asks or waits for CodeRabbit, and `qa-reviewer` and the scaffold review run no CodeRabbit CLI (`resolve-reviewer.sh --coderabbit [<org>/<repo>]` prints `on|off <why>`; no repo is the bundle). A CodeRabbit review already at the head still clears and counts, and a PR it reviewed or is processing keeps its state — never on a repo whose entry is `"qa"`, which stays with `qa-reviewer`. Read only by `plugin/core`: either key set with no Python 3.15 or newer is exit 2. A value that is not a date is ignored (on) and `/loopd:welcome check` warns |
| `qaRounds` | **no** — a merge policy both clones must agree on | **1**: `review-rounds.sh --for qa` refuses another `qa-reviewer` round once one PR has had one. Values as `coderabbitRounds`. **`0` is an opt-in to unreviewed merges**: with a CodeRabbit refusal, or with `coderabbitRounds` `0` too, a `yolo` project merges a PR nobody reviewed once its required checks are green — and a refusal is read from comment text, so a misread comment can open such a merge (`AUTONOMY.md` → "Merge after the last round") |
| `reviewFixMaxLines` | **no** — a merge policy both clones must agree on | **300** changed lines (added plus deleted) since the last reviewed commit, in files the PR itself changes at the head or the reviewed commit — files only a base merge brought in count 0; over it a fix holds for the human. Read by `review-next.sh --clear`, which `required-checks.sh` asks (`AUTONOMY.md` → "Merge after the last round"). Values as `coderabbitRounds` |
| `reviewerWaitMinutes` | **no** — a merge policy both clones must agree on | **60** minutes: how long a configured reviewer's trigger at the PR's head waits before `review-next.sh` dispatches `qa-reviewer` instead, a reviewer's own `waitMinutes` winning; for `requiredReviewers`, how long after the PR was last marked ready for review, else created, its missing review becomes a `⏸ held` row. `tick-delta.sh` wakes an idle loop once at the crossing (`wait-expired`). CodeRabbit is never timed out. How each wait is dated: [`docs/reference.md` → "`reviewerWaitMinutes`"](https://github.com/cbmono/loopd/blob/main/docs/reference.md#reviewerwaitminutes). Values as `coderabbitRounds` |
| everything else | no — shared facts (`org`, `group`, `maxPrLoc`, `maxPrFiles`, `continueAfterTasks`, `continueAfterDays`, `closeAfterDays`, `defaultRepo`, `codegraphSkip`, `reviewFixProject`, …) | as documented per key (`continueAfterTasks`/`continueAfterDays`: off; `closeAfterDays`: 5; `reviewFixProject`: nothing proposed) |

**`models`, `roleTiers` and `maxAgentsInFlight` moved into this table on 2026-08-29.** They
are **spend and capacity**, not shared facts: which model a human pays for, and how many
agents one machine can carry. Two clones disagreeing about either breaks nothing, because
each dispatch runs on its own machine against its own worktree — which is this section's
own test for what belongs in the local file. Tracked, they were worse than merely
imprecise: one number was forced on every clone. Measured 2026-08-29, `maxAgentsInFlight`
read **4 / 6 / 10 across three instances on one 11-core machine** — up to 20 concurrent
agents against a measured ceiling near 4.

All three are read by a script rather than by whoever remembered to look:
`scripts/resolve-model.sh <agent>` for the first two, `scripts/resolve-max-agents.sh` for
the cap. Neither script invents a value it cannot find; both print nothing on stdout and
exit 1 instead, and the caller applies its own documented fallback.
`scripts/resolve-effort.sh <agent>` reads `roleEffort` the same way, with `--all` printing
`<role> TAB <from> TAB <level>` (level empty for an unknown one, which a stamp warns about).
`resolve-model.sh --all` answers for every `roleTiers` entry in one call — one row per
role, `<role> TAB <from> TAB <tier> TAB <model>`, the model column empty for a role that
resolves to nothing and exit 1 if any did — which is what `/loopd:init` asks at the end
of a stamp; the same code path as the single call, so the two cannot disagree.

**PR size is TWO numbers, because the reviewer counts the one nobody was counting.**
`maxPrLoc` (**500** when the key is absent) bounds the diff in **lines**; `maxPrFiles`
(**100** when the key is absent) bounds it in **files**. Both are shared facts in the
tracked `instance.config.json`, and **both only ever propose** — a role agent past either
one says so in the PR body as one `⚠️` line and opens the PR anyway, and no reviewer ever
withholds clearance over either (`CONVENTIONS.md` → "PR size is a heuristic, never a gate").

**Why the file count earns its own key rather than being inferred from the line count.**
The two disagree in both directions and each direction has cost a real PR: a `git mv`
sweep is one file per rename and almost no lines, while one generated lockfile is
thousands of lines in a single file. And the file count is the one an external reviewer
enforces: CodeRabbit's free plan **refuses a pull request over 100 files outright**,
before any quota question, offering only "split the PR or upgrade" — measured 2026-09-05
on a 147-file PR that got no review at all while its line count was unremarkable. A PR
past `maxPrFiles` therefore does not get a slow review; it gets **none**, and the merge
gate correctly refuses it forever.

**The `project-manager` reads `maxPrFiles` one step earlier than a role agent does.** When
a task's expected diff is already known to exceed it — a rename sweep, a codemod, a
generated-file refresh — the PM **proposes splitting the task** in its refinement, before
dispatch, because that is the only point at which the split is cheap. It proposes; the
human decides, exactly as with every other refinement, and a task the human leaves whole
is dispatched whole.

**`models` and `roleTiers` (and `roleEffort`) are SEEDED into the local file, and the tracked pair is the
fallback — both halves are load-bearing.** `/loopd:init` writes them into
`instance.config.local.json` on any stamp that finds the key missing, seeded from the
tracked values when present and from the documented defaults (`light→haiku`,
`standard→sonnet`, `deep→opus`, `apex→fable`) when not. That is what makes spend a
per-machine decision in practice rather than only in principle: a tracked map is one
human's choice charged to everyone, and until the local file exists the banner honestly
reports `tracked`.

The tracked keys were **not** removed in the same change, and that is the design.
`resolve-model.sh` with neither layer resolves to nothing, and a caller that ignores its
exit code inherits the session model — for every role at once, with nothing anywhere
saying so. Removing the tracked pair first would open exactly that window on any instance
the seeding step had not yet reached, and **a merge is not a stamp**: an instance is
re-stamped only when somebody runs `/loopd:init`. With both layers present there is no
ordering in which the pair resolves to nothing.

**`maxAgentsInFlight` is deliberately NOT seeded.** It is overridable and per-machine
exactly as the two above are, so the asymmetry is real and is not an oversight: seeding it
was not asked for, and whether it should follow is the owner's call rather than a
consistency argument's. Don't "fix" it in passing — decide it, then change this line.

**Seeding is per KEY and never reconciles.** A key already in the local file is left
exactly as it is — including one explicitly `null` (the documented unset above), and
including a **partial** map, which is merged entry by entry over the tracked one. Topping
a partial map up to the full set would be reconciling a human's edit, which this installer
does not do anywhere.

**And absence is never silent.** `resolve-model.sh` still prints nothing on stdout and
still exits 1 when a role has no tier or a tier has no alias — every caller captures
stdout, and a word printed there becomes a model alias. But it now writes a line to
**stderr** naming the agent, which lookup failed, both files, and the consequence: a
caller that ignores the exit code dispatches on the session model. A caller must surface
that line rather than dispatch on a guess. `/loopd:init` asks the same resolver after
seeding and warns by name about any role that still resolves to nothing.

### `maxAgentsInFlight` bounds an instance, not a machine — a known hole

The seeded default is **4**, and that number is measured, not chosen: on 2026-08-27, nine
concurrent agents drove an 11-core Mac to **load average 36.5**, three times
oversubscribed, and a typecheck took 20-30x its idle time. The mechanism is that `vitest`
forks a worker **per core**, so three agents running unit tests is ~33 processes on 11
cores however the suites are arranged.

**But the cap is per instance and the CPU is per machine.** Three instances on one laptop,
each honouring a cap of 4, can still put **12 agents on 11 cores** and reproduce that
incident exactly. Nothing here prevents it.

This is an **accepted trade, not an oversight**: a machine-scoped cap needs a lock outside
any single bundle, and the owner chose the simpler per-instance number. It is written down
so the next person meeting load average 36 finds a known limitation rather than a mystery.
If you run several instances on one machine, divide the machine's budget between them by
hand — **in each instance's `instance.config.local.json`**, which is what makes that
division per-machine and stops it being pushed to everyone else's clone.

The rule behind the split: **the tracked file holds facts both clones share; the local
file holds facts about this machine and this human.** A key that must be *the same* on
both clones to be correct — `defaultOwner`, `people`, `externalReviewer` — is never
overridable, because an override is exactly the disagreement that breaks it. Spend and
capacity fail that test in the other direction: `models`, `roleTiers` and
`maxAgentsInFlight` are correct *while the clones differ*, so they are overridable.

**`boardArtifactUrl` was TRACKED from 2026-08-26 until 2026-08-29, and was deleted with
the publish path it served. It is back, and the only thing that changed is which file it
lives in.** The constraint that killed it is unchanged and is not a bug anyone can fix:
artifact publishing is **account-scoped** — the update path requires an artifact the
account owns and no share level grants it — so exactly one account can ever publish to a
given URL. **Tracked**, that produced one working board and one **silently dead publish
step** on whichever clone did not own the artifact, and when the owning account was
switched the recorded page disappeared from under its own owner. **Per machine**, the key
says only what *this* clone published, which is the one thing it can be right about: two
humans on one bundle keep two URLs and each publishes their own, exactly as the
account-scoping requires. `session-banner.sh` reads it through `resolve-config.sh` and then
checks the **source**: a value resolving from `tracked` is dropped rather than printed, so
the old shape cannot come back by someone pasting a URL into the wrong file.

**`board` and `awaiting` stay not overridable, and for their own reason** — `/loopd:init`
reads each key from the tracked file at stamp time, and a per-machine override would give
one switch two answers. It gates `boardArtifactUrl` too: `board: false` silences the published row like
every other one.

**Nothing about a shared bundle depends on the published page**, then or now. The
cross-owner view is the *other owners* section that `scripts/build-board.sh` reads from the
tracked task documents at your current git `HEAD`, which is the one thing both clones
genuinely share.

Two constraints survive the override and must be checked against the *effective*
values, not the tracked ones:

* **`worktreeRoot` must never sit inside `reposRoot`** — `reposRoot` is typically a
  synced folder, and sync rewrites files inside a worktree mid-run. If the local file
  sets one, check it against whichever value is actually in force for the other.
* **`reposRoot` must not be the instance directory itself** (`link-repos.sh` refuses
  that, and it reads the override too).

`people` is a map of **GitHub login → commit email**, used by `commit-as.sh` to author
a clone's commits as the human who runs it: `{ "<login>": "<email>", … }`. It exists so
the address is recorded **once**, by whoever knows it, and a second human's local file
is a single line — `{ "ownerGithubUser": "<login>" }`.

**The address is per-instance, not per-person — and that is why the map lives here.**
The same login maps to a *different* address in each group's bundle, because the address
says which entity the work belongs to: one person working three clients commits as a
different address in each of their three instances. That is a business fact about the
instance, not a naming convention, so:

* **never derive it from the login.** No `<login>@<domain>` rule, and specifically not
  `<login>@users.noreply.github.com` — that one was rejected outright, because GitHub
  requires the ID-prefixed `<id>+<login>@…` form for accounts created after 2017-07-18,
  so a derived plain address silently fails to link to the account. Only the instance
  can state its own mapping;
* **never move the address into the local file.** `instance.config.local.json` says
  *which login this clone is*; the address for that login *in this instance* comes from
  the tracked map. Split the other way, two clones of one instance could disagree about
  which entity the work belongs to and git history would silently record both.

Real addresses in a private instance repo are fine — that is where they belong.

# Project & objective completion

A **project** has no lifecycle step of its own until its tasks finish. When
**every** task in a project is terminal (`done` or `cancelled`), the project
becomes a **close candidate**: the PM surfaces it under 🔴 *Awaiting you* and
**proposes** closing it — it **never** closes a project autonomously. Closing
removes work from the queue and deletes the folder, so it is a human call, like
the two task gates.

**Closing a finished project after a delay.** The `🏁 close` row and the tick's close
proposal wait `closeAfterDays` days after the project's last task went terminal, so a
follow-up has time to surface. `scripts/close-delay.sh` answers the day and whether it
has passed; each caller keeps its own closable test.

* **The key.** Tracked, never per-machine. **Absent ⇒ 5**, and so is a value that is not a
  whole number. **Only `0` turns the delay off** — unlike `continueAfterDays`, whose
  `null` is off.
* **The day, from git.** Per task, the newest commit whose version has a terminal
  `status:` and whose predecessor's does not, its committer date (`%ct`) as a UTC day; the
  project's day is its latest task's. A later note on a done task moves nothing, and a
  status reverted then re-set counts from the re-set.
* **Terminal on disk but not at `HEAD`** (untracked or uncommitted) ⇒ today. **No history
  to read** — the bundle is not the top of its own work tree, has no commit, or is a
  shallow clone ⇒ the delay has passed at once.
* **Fails open.** A helper or config read that fails counts every closable project as
  past the delay, which is the behaviour before the key.
* **Who reads it.** `build-awaiting.sh` (the row), `tick-delta.sh` (one `close due
  <project.md>` digest line per project past it, the only ones step 6 acts on, and a
  `close-due` fingerprint line so the day it ends is a DELTA), and `write-snapshot.sh`
  (`closable` = every task terminal; `awaiting_close` = closable and past the delay). The
  pane may show a closable project as done before then. `/loopd:close-project` ignores
  it: the human can close inside the delay.

**Every task that is not terminal at closeout becomes `cancelled`** (a `--force`
closeout is how one gets there), with a one-line reason in the task body. `cancelled`
is the existing terminal status — "abandoned, superseded, or decided-against" — and it
is deliberately reused rather than joined by a "closed-unfinished" sibling: a status
enum that grows a value per closing mode teaches nothing the reason line does not
already say.

On the human's OK (in-session, or via `/close-project <slug>...`), **closeout** runs
in this order — for several slugs as one batch: one `cataloguer` pass, one validation
against the error set taken before the run, one commit per `projects/<slug>`, then one
`kb: closeout` commit for the shared files (`close-batch.sh`), then one plain push by the
closeout agent:

1. **Consolidate knowledge.** A final `cataloguer` pass ensures every durable,
   reusable learning from the project is captured in `knowledge/` (Finding /
   Service / Runbook) and cross-linked. For a **research** project, decide which
   `deliverables` graduate into `knowledge/`. The KB is the distilled record that
   outlives the project.
2. **Record the closeout.** Prepend a dated **Project closed** entry to the root
   `log.md` naming the project, its merged PR(s) as `[<repo>#<n>](url)`, the
   `Finding`(s) it produced (KB links), and — after step 4 — the removing commit
   SHA. This one line is the durable, greppable pointer back into
   `git log -- projects/<slug>/` if the full record is ever needed again.
3. **Roll up.** Set `project.md` `status: done`; drop the project from the active
   `## Projects` list in `index.md` (derived and gitignored — rewritten, never
   committed); update its objective's project list **if it has an `objective:`**
   (a project measured by its own `success_criteria` has nothing to roll up). When
   **all** projects serving an objective are `done`/`cancelled`, likewise
   **propose** the objective `status: achieved` (human-confirmed).
4. **Remove the folder — or keep it, if `retain: true`.** Both outcomes are one
   command, `scripts/close-project-folder.sh <slug> --apply`, so the deletion has a
   fixed, tested scope instead of being improvised from prose.

   **Without `retain:`** — `git rm -r projects/<slug>/`, and the same command appends
   the project's entry to **`projects/CLOSED.md`**, committed in the batch's
   `kb: closeout` commit right after the closing one. Its ignored files (a `.env`,
   `deliverables/local/`) stay through validation; `close-batch.sh commit` then moves them,
   never deletes them, to `tmp/closed-projects/<slug>/<UTC stamp>/`, which nothing prunes. **Git history +
   the KB are the record — there is still no `archive/`; what replaces it is an INDEX,
   not a copy.** The full task→PR→Finding trail stays recoverable via `git`. Reversible
   with `git revert`, but treated as final.

   **`projects/CLOSED.md` is where a closed project's deliverables are found**, and it
   is TRACKED (unlike `index.md` and `SNAPSHOT.json`, which are derived and gitignored):

   * One `## <slug>` stanza per closed project **that had deliverables** — its close
     date, the `pinned:` sha, a one-line outcome, and one `- deliverable:` row per
     declared artifact that existed on disk. A project that shipped nothing adds no
     stanza: this is an index of things to come back to, and `log.md` already records
     every close.
   * **Every link is a GitHub permalink at a commit sha, never a branch path.** The sha
     is HEAD when closeout ran, i.e. the parent of the closing commit — for a removed
     project the last commit that still carried the files — because the closing commit
     is the one that removed them, so a `blob/main` link 404s at exactly the moment it
     is needed.
   * **A retained project keeps its folder and gets a stanza too**, pinned the same way.
     A re-close rewrites that one stanza in place when its stamped deliverables changed
     and leaves the file byte-identical when they did not; a stamp that became empty
     removes the stanza. A deliverable not yet committed at HEAD is left out with a
     warning, so commit it and re-close. The board lists it once, with the projects,
     never also as a Closed row.
   * Each row carries a **one-paste restore command** beside its link, because GitHub
     serves an HTML deliverable as source and `raw.githubusercontent.com` 404s
     unauthenticated on a private repo.
   * **It is written by the closeout, never by hand** — a hand-maintained list rots, and
     that decay is the failure it exists to end. `write-snapshot.sh` parses it into the
     snapshot's top-level `closed` array and the board renders it as a collapsed
     **Closed · N** section, so a closed project stays findable with no folder on disk.

   **With `retain: true`** the folder stays, and is *frozen* first:

   * **`deliverable_paths:` is stamped into `project.md`** — every task's `artifacts:`
     resolved once, each file verified to exist, written back as bundle-relative
     paths. A declared artifact that does not exist is a warning and is left out, the
     same call `validate-bundle.sh` makes. This is what lets the board list a retained
     project's deliverables **without** walking `tasks/`.
   * **Working files are pruned**, by four explicit paths and never by an extension
     sweep: `tmp/` and `temp/` directories (case-insensitive, any depth), `.DS_Store`,
     and **non-markdown** files under `sources/`. `sources/**/*.md` are KEPT, because
     `index.md` cites them by number and those citations must keep resolving.
     `tasks/`, `deliverables/`, `log.md`, `index.md` and `project.md` are kept in
     full — `deliverables/` legitimately holds `.pdf`/`.html`/`.png`, so the walk skips
     that subtree entirely.
   * **The prune is reported**: the command prints what it removed, and the
     **`log.md` closeout entry names the pruned directories**, so a later reader knows
     the folder is deliberately partial rather than damaged. `tmp/`/`temp/` are
     reported as a path and an entry count, never by filename — on the project this
     rule came from they held employee records, and a filename is content.
   * **`index.md` is refreshed as the retained project's front door and COMMITTED.**
     It is the one exception to "the index files are derived, rewritten, never
     staged": the tick now skips done projects, so nothing will ever regenerate it,
     and an uncommitted front door exists on exactly one machine.

   **Why keeping it is affordable.** The reason for removal was never disk — it was
   that a done folder cost context on every PM tick. It no longer does: both readers
   of the tree, `write-snapshot.sh` and the PM's own project loop, stop at a `status:
   done` project's **frontmatter**, before `phases/` or `tasks/` is opened. A retained
   project costs one frontmatter parse.

# Browser access (`browser: claude-for-chrome`)

<!-- tool-mention: mcp__claude-in-chrome__*(1) — five agents are told to read this file and only `qa-reviewer` holds any browser tool, so for most readers the name below states a capability they do not have. It is named once, to explain that the tools are injected rather than configured and that their absence is normal; rule 1 is the route for a reader without them. Enforced by tests/agent-tool-allowlist.test.sh. -->

A project may let its agents **drive a real browser** — read a logged-in page, click
through a flow, screenshot — via **Claude for Chrome**. Opt in per project with
`browser: claude-for-chrome` on `project.md` (default `off`).

**What granting it means, said plainly rather than left to be inferred.** `browser:
claude-for-chrome` gives this project's agents **read access to every site this human is
logged into in that browser** — mail, cloud consoles, admin panels — because the browser
carries their cookies. It is scoped to a project rather than to a session for exactly that
reason, and it is defensible because **browser writes ask first unless the project's
`autonomy` delegates them** (rule 4). A human granting it with `/loopd:new-project`'s
`browser=` flag needs both halves, so the scaffold states them before it writes the key; a
project that opts in records **why** in its `# Context`.

**How it's wired: it isn't.** The Chrome extension **injects** the
`mcp__claude-in-chrome__*` tools into a live paired session. There is no `mcpServers`
stanza, no `.mcp.json`, nothing in `settings.json` — `claude mcp list` doesn't even show
it. Opting in at the machine level = **install the extension and grant it per-site
permissions**; opting in per project = this field. Nothing to configure in this bundle.

**Rules for agents:**

1. **Availability is not guaranteed — degrade, never fail.** The tools exist only when a
   browser is paired to the session. A cron/headless tick has none. If they're absent,
   fall back to a non-browser route (CLI, API, `gh`, asking the human) and say so; never
   report a task blocked *solely* because the browser wasn't there.
2. **Background role agents can use it — but each gets its own tab group.** The
   connection is inherited by background subagents; the human's open tabs are **not**.
   So always **navigate explicitly** from a URL rather than assuming a page is already
   open, and never assume you can see (or should touch) what the human is looking at.
3. **Browser-first, escalate if stuck.** On a `browser: claude-for-chrome` project, if a
   step needs a browser, try it yourself before handing it back — that's the point of the
   opt-in. Ask the human only when the browser genuinely can't get there (an MFA prompt,
   a permission the extension lacks, a destructive confirmation).
4. **Writes follow the project's `autonomy`, like every other gate.** **Ask first before
   any browser write** — that is the default and the only behaviour unless the project's
   `autonomy` delegates writes (see `AUTONOMY.md`; absent that file, always ask).
   Read-only navigation and screenshots never need permission.
   Two limits are *not* autonomy-specific and hold in **every** mode: an agent
   **doesn't redefine scope**, so a write nobody asked for is never licensed (the same
   rule that stops it inventing code changes); and irreversible actions well outside the
   task — a payment, deleting an account, mailing a customer — are worth one confirmation
   on cost grounds, not permission grounds. When in genuine doubt about blast radius, say
   what you're about to do and continue unless told otherwise.
5. **The usual data rules still apply.** A logged-in page is the most likely place to
   meet **customer PII** — never copy it into a task doc, `# Result`, PR text, `log.md`,
   any log or console output, or the KB. Describe the shape of what you saw, not the
   records.

**Worktrees.** Build tasks run in git worktrees under the instance's `worktreeRoot`
(`instance.config.json`; absent that key, `<reposRoot>/_wt`, which is also still
swept as the legacy root). It must be outside any synced folder — sync rewrites
files inside a worktree mid-run.

**One script reclaims them, on the terminal case only.**
`scripts/reclaim-worktree.sh <task-path>` removes the single worktree that task recorded,
and exits 0 only when the task is `done` and every URL in its `pr:` has MERGED — a PR
CLOSED-UNMERGED, an empty `pr:`, a dirty or unpushed tree, a detached HEAD, an ignored
file that is not a known cache or build output (plus any `reclaimIgnoreOk` name), or a
live process inside the tree are all refusals. The tick runs it in step 5. `scripts/prune-worktrees.sh` classifies and
reports; it never removes. It scans `worktreeRoot` and the legacy `<reposRoot>/_wt`,
labels each worktree `REMOVABLE` (real branch, merged/closed PR, fully clean tree),
`RECLAIMABLE` (finished, but needs a human eye — either a detached HEAD, whose
commits are on no branch ref so removal destroys them, or a branch left with
untracked scaffolding), `KEEP`, `STALE` or `UNREGISTERED`, and prints the exact
`git worktree remove` commands for a human to run. A branch with no commits of its
own is always `KEEP`, because "already merged" and "dispatched but hasn't committed
yet" are the same git state.

The pruner's own removal path was deleted in v2: it had destroyed three running
agents' worktrees, and no first-party mechanism covers this root (native isolation and its
retention sweep only reach worktrees the harness created, of the *session* repo). It stays
deleted — a SCAN infers which worktree is finished, and that inference is what went wrong.
`reclaim-worktree.sh` is a different object: it never scans, and the task record it reads
was written by the thing that did the dispatching. Anything the pruner reports that no
task record names is still a human job — surface the report, don't automate the delete.
