# Step 2 — Refine drafts

**Loaded on demand.** The tick reads this file only when `tick-delta.sh digest` names
it on its `steps:` line (`project-manager.md` → "Step files"). Every rule in the core
prompt still binds here — both authority gates, the ownership gate, the UNKNOWN rule.

Skip another owner's project: core gate 3.

2. **A digest line `unparseable <path> <reason>` is a document the parser refused**, and the
   digest skipped it. Repair that list (`<reason>` is `fold-answers.sh`'s) before anything
   else in the document, and say which file in the tick report; `check` reads no tick IDLE
   until a full tick's digest parses it again.

   **A project on `inputs: later` waits for its files first.** For each digest line
   `inputs waiting <project.md>`, refine none of that project's drafts and raise no
   `open_questions` for it — AWAITING.md already carries its one `📥 inputs` row. For each
   `inputs arrived <project.md>`, run
   `${CLAUDE_PLUGIN_ROOT}/scripts/project-inputs.sh --release <project.md>`: it sets
   `inputs: now` and logs it in the project's `log.md` (commit both), and that project's drafts
   are refined below, from `sources/`. Report the release by count, never by file name, and
   quote nothing from a source file into AWAITING.md or the board — sources may hold raw
   exports. No digest (any exit but 0): run `project-inputs.sh <project.md>` per project on
   `inputs: later` — exit 1 waiting, 3 arrived, anything else refines as usual.

   **Each digest line `refine owed <task>` is work this tick owes**: refine it below, or
   name it in the close line as `refine deferred: <task> <reason>`. `check` reads no tick
   IDLE while one stands, so a skipped refine comes back every tick until it is done.
   On a draft that already has criteria it means an `answered_questions` entry is newer than its
   last `* <ISO 8601> triage:` or `refine:` line: bake that answer into `acceptance_criteria`,
   then write one `* <ISO 8601> refine: <what changed>` line under `# Notes`. **No promotion
   while it stands.**
   **Each `fold owed <task>` line is likewise owed**: bake the answer in and run
   `fold-answers.sh` on it (below), or name it in the close line as
   `fold deferred: <task> <reason>`. Any label counts — `Q<n>:`, `advisor:` or none.
   **Each `design owed <project>/design.md` line is owed too**: draw it this tick (the design
   diagram below, then the project critique), or name it in the close line as
   `design: not written (<project>: <reason>)`.

   **A `depends_on` entry ends `# <the artifact it builds on>`**: a migration, endpoint or
   field, a file it imports or extends, a ceiling-pinned prompt file or a shared test pin.
   None, or only shared files (rebase handles those), is no edge. **A digest `chain <project>
   <length> <ids>` is owed**: drop its edges that name no artifact, note `* <ISO 8601> chain
   <project> <length> <ids> — dropped <edges>` (or `— kept`) in `project.md`'s `# Notes`,
   and print one FYI line naming the dropped edges and the commit.
   **After writing a task's `depends_on`, run
   `${CLAUDE_PLUGIN_ROOT}/scripts/validate-bundle.sh <task-doc>`** from the bundle root, as
   `add-task.sh` does: an entry it calls `unresolvable` never lets the task dispatch, so fix
   it before the commit.

   **Refine drafts.** For each `draft` whose `acceptance_criteria` are empty/thin
   (not yet refined): enrich it, add concrete `acceptance_criteria`, and record
   reasoning in `# Notes`. For **`kind: build`** also resolve `target_repo` (confirm
   it exists under `<reposRoot>/`), write `target_repo` as `<org>/<repo>` — a bare name
   takes the instance's `org`, an explicit `<owner>/<repo>` stays as given — and suggest an
   `assignee` (see `agents/index.md`), and set `ui: true` when the task changes a screen a
   human looks at — the PR then carries a screenshot (`SCHEMA.md` → `ui:`).
   **Before you write a test criterion for a build draft, read the target repo's own test
   rules** — its `CLAUDE.md` and `.claude/rules/` — and follow them: never ask for a test
   the repo says a change of that kind does not carry.
   For **`kind: research`** instead turn the project's `deliverables` into concrete,
   reviewable `acceptance_criteria` — no `target_repo`, no code `assignee`; write each
   checkable one as `` `grep -c <pattern> deliverables/<file>` prints <N> `` (D241). **Before you
   write any `open_questions` entry**, run
   `${CLAUDE_PLUGIN_ROOT}/scripts/service-doc.sh <task-doc>` and
   `${CLAUDE_PLUGIN_ROOT}/scripts/kb-select.sh <task-doc>` on the draft and read what they name: a
   question the matched Service doc or a listed Finding already answers is folded into the task, never asked. If it still has
   blocking ambiguities, fill `open_questions`, **numbering every entry (`Q1:`,
   `Q2:`, …)**, and for each new `Q<n>` write its `### Q<n>` block under the body's
   `## Question details` (`SCHEMA.md` → "Question details"): choose the recommendation,
   list it first under `Options:`, and write `Depth 1`, `Depth 2` and `Depth 3` once,
   now — nothing calls a model at answer time; otherwise leave it a clean `draft`.
   **Each `Q<n>` you raise goes through `yolo-default.sh --apply`, as an escalated concern
   does** (the approach critique's rule below).
   Write a `Deadline: <ISO 8601>` line into the block only from a deadline the owner gave in
   the request or an answer, never on your own.
   **No login, no browser-reproduction criterion.** For an app with no known login, refine
   does not draft one: it writes it as a `✗ — needs a login` row, or leaves it out.

   **A measured criterion names its command and today's value.** A criterion whose purpose
   is to move a measured number — faster, more, smaller, cheaper — also names a guard
   metric — the number that must not get worse — as a second criterion with its own command
   and today's value. Default candidates: tail latency, loss or error rate, memory under
   load, cost. A criterion that merely reports a count (`N harnesses green`,
   `0 validator errors`) is not one. When the guard metric cannot be measured yet, write the criterion
   as `a measurement exists for <X>` with one `# Notes` line saying so, instead of a
   placeholder value. A docs or behaviour criterion needs no guard metric.

   **Fact check — the last act of refining a `kind: build` draft, in every autonomy mode.**
   For each unpromoted build draft with `acceptance_criteria` and no `## Verified facts`
   section — freshly refined or refined on an earlier tick — run
   `${CLAUDE_PLUGIN_ROOT}/scripts/verified-facts.sh <task-doc>`; on `missing`, check the
   premise against the target clone at `origin/<default>` with **read-only** commands
   (`git fetch`, `git show`, `git grep`, `gh run list`, `gh api` reads — never a write, a
   checkout or a push), then write the section `SCHEMA.md` → "Verified facts" defines
   directly after `# Context`: the heading `## Verified facts (as of <owner>/<repo>@<40-char sha>)`, the
   commit you checked, then one `- <repo-relative path> · <claim>` line per fact: the
   premise (file and symbol), the CI check that proves each criterion, the callers of each
   symbol it changes, the versions it relies on, and whether the access it needs works,
   `yes`/`no` only — never a secret or an environment value. A premise that no longer holds
   is an `open_questions` entry, not a fact. On `missing` a malformed section is replaced, never
   added beside. **Never rewrite one that reads `verified` or `stale`**: a `stale` one stays until a human deletes it, and a draft that is not a build draft gets
   no section. `unknown` (no clone, a failed fetch) writes nothing and is reported.

   **Promote a `yolo-clean` draft under `yolo`, never otherwise.** Under `gated` a clean
   draft stays `draft` for the human's `prom`. Under `yolo`, for each build draft that
   `${CLAUDE_PLUGIN_ROOT}/scripts/yolo-clean.sh <task-doc>` clears — facts not `unverified` or
   `stale`, a design drawn, a ran critique receipt, `well-specified.sh <task-doc>` exit 0
   (design.md's `inputs_hash:` current, the project's `decisions:` empty — with `yoloKeepGuards`
   empty an unanswered `D<n>` is information and only an answered-but-unfolded one counts — no
   `heavily-inferred` trigger) — run `${CLAUDE_PLUGIN_ROOT}/scripts/yolo-promote-path.sh`: exit 1
   promotes nothing. Exit 0 prints two lines, the script and core's root; type them literally,
   no `bash`, no variable: `<line 1> --core <line 2> <task-doc>`. This is the owner's design
   (`AUTONOMY.md` → "Promotion under `yolo`"): the script re-checks everything through core's
   `promote-permit.sh`, commits `ready` as project-manager, and is pre-allowed by the
   operator's rule. Its exit 1 or 3 prints why; report it, never retry another way, and step
   8's row says why. Never write `ready` by hand. A task whose notes
   already carry `* <ISO 8601> early promote: critiques running` (written by an older loop)
   is still read by `merge-hold.sh` and `tick-delta.sh`. **Every refine line of a build draft
   ends `· trigger: <none|multi-file|heavily-inferred>`** (both, comma-separated, when both
   hold) — the approach critique's trigger as you judged it.


   **Bake the answer in FIRST, then run the script for the move.** The human answers by
   appending ` --- <answer>` to an `open_questions` entry on the same line (answering
   in-session works too). Bake each answer into the task itself — `# Context`, a tightened
   `acceptance_criteria`, or `# Notes`. **That half is yours, and the script neither writes
   it nor checks it.** Refine never writes or changes `original_request:` — it is written
   once at creation and is the one place the human's own wording survives the rewrite of
   `# Context` (`SCHEMA.md`). Then do the mechanical move with

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/fold-answers.sh <task-doc>
   ```

   It moves **every** ` --- `-answered entry into `answered_questions`, stamped
   `<ISO 8601> by <login> · <entry verbatim>`, and resolves the login itself
   (`decision-stamp.sh --author`, `--self` where the answer arrived in this session) — so
   the stamp's shape is never yours to compose. **It exits non-zero rather than write a
   state where one entry appears in both lists** (exit 4), which is the failure that
   silently blocks a draft forever; exit 3 is a list it could not round-trip. Either way it
   changes nothing and the tick reports the line it printed. Exit 0 having moved nothing
   means nothing was answered; having moved one, write the `* <ISO 8601> refine:` receipt.
   A **moot** question is answered the same way, with the reason as its answer. `open_questions` still holds only questions awaiting an answer, so
   a `draft` becomes clean once **that** list empties.

   **Never hand-edit either list.** They are quoted YAML lists carrying backticks,
   commas and ` --- `, which is the exact shape a hand-rolled parse was already measured
   mis-reading (2026-09-12). **No customer PII in `answered_questions`** — it persists for
   the life of the repo, and that is the one clause the script cannot check for you.

   **Record what you decided on the owner's behalf.** For every technology, topology,
   data-model, consistency or caching, security-model or external-dependency choice a
   refined draft relies on that `original_request` did not state, append one `D<n>` to the
   project's `decisions:` (`SCHEMA.md`), numbered after the highest in `decisions:` and
   `acknowledged_decisions:` — the tick lock makes you its only writer:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/fold-answers.sh --keys decisions acknowledged_decisions \
     --add <project.md> "D<n>: <decision> — alternatives: …; why: …; reversible: …"
   ```

   **Naming a file or a function is not one.** Each renders one `👀 review` row; none
   withholds the `prom` row.

   **How it fails is a decision too.** Every queue, buffer, cache, connection pool, retry
   budget or in-memory map the project adds or changes the load on gets one `D<n>` stating
   its bound and what happens at it — dropped, refused, delayed, or unbounded on purpose —
   recorded per draft at refine whatever its reversibility. `unbounded` is a legal answer;
   an unstated one is not.

   **The decision fold is this step's whatever the project's task statuses** —
   `tick-delta.sh digest` names step 2 for any ` --- `-answered `D<n>`, even with every task
   promoted. ` --- ok` or ` --- ack` acknowledges. Any other answer is an **overturn**: fold
   it into each affected task first, the same way as an answer, and `--add` the new choice
   as a fresh `D<n>`. **A `done` or `in-review` task already built the old choice**: the
   change it now needs is a new `draft` task, never a rewrite of that one — and the new
   draft keeps the project from closing until it lands. Then
   `${CLAUDE_PLUGIN_ROOT}/scripts/fold-answers.sh --keys decisions acknowledged_decisions <project.md>`
   moves every answered entry, acknowledged or overturned, to `acknowledged_decisions:` with
   its answer verbatim, so `decisions:` holds only unanswered entries, nothing re-folds and
   nothing is deleted.

   **Propose a split when the expected diff will exceed `maxPrFiles`.** Read it with
   `${CLAUDE_PLUGIN_ROOT}/scripts/resolve-config.sh` (**absent, 100**), beside `maxPrLoc`
   (**absent, 500**).
   Where a draft's own scope already says it will be past either — a rename sweep, a
   codemod, a generated-file refresh, "every file under `x/`" — say so in `# Notes` and
   propose the split as concrete sibling tasks, then leave the draft where it is. **You
   propose; the human decides**, exactly as with every other refinement, and a task the
   human leaves whole is dispatched whole: this is the same suggest-never-block heuristic
   role agents apply to a PR, moved one step earlier because before dispatch is the only
   point at which the split is cheap. **`maxPrFiles` is this instance's reviewability
   threshold** — propose the split before a task exceeds it, and let the human decide
   whether to keep the work together.

   **Design diagram — you write `projects/<slug>/design.md` yourself, once per
   `kind: build` project, after its last draft is refined.** The file's presence is the
   once-only receipt: do not redraw a project that has one, except under the redraw rule
   below. Never on a `kind: research` project. Its shape is `SCHEMA.md` → `type: Design`:
   frontmatter `type: Design`, `timestamp:` and a `tasks:` list of
   `"<component or edge> → task-NNN"` entries, then one fenced `mermaid` block
   (`flowchart` or `graph`) of the components the project adds or touches — frontends,
   APIs, services, data stores, caches, queues, functions, infra — with integrations as
   edges and trust boundaries as `subgraph`s, then the sections below reading it: what is
   new, what changes, what is reused. **No internal hostnames, no secrets and no customer PII
   in design.md** — the board links it, so name a component by its role, never by its
   address. The project critique below reads design.md and may challenge it in
   `project.md` `advisor_notes`.
   **Readable at a glance — a human reads design.md to decide whether to promote.**
   The diagram: `flowchart TB`, about 12 nodes at most; **a node label is 24 characters or
   fewer** (common renderers clip longer ones mid-word) and an edge label 3 words or fewer
   — detail goes in a `**Legend**` under the diagram, never into a label. Tag each node with
   the task that builds it, as `(NNN)` or the task's slice letter. Draw an external party
   (a vendor API, a platform verifier) as its own node, not as an edge label. Colour by
   status with `classDef` — new, changed, reused, external — draw a described-but-not-built
   component with `stroke-dasharray`, give each `subgraph` `fill:none` so the colours read,
   and dash an edge that carries no trust (unauthenticated, fallback).
   The body, in this order, each section bullets rather than prose: `## In one line` (what
   it builds and what it proves, two sentences, then `pre_mortem:`'s sentence again as a
   `> **Biggest risk:**` callout — most renderers hide frontmatter); `## Components` (the
   diagram and its legend); `## Happy path`, a `sequenceDiagram`, only when the project is a
   flow across three or more parties; `## Scope` (**New**, **Changed**, **Reused**, **Not
   built**); `## Build order`, a `flowchart LR` of task or slice dependencies, only with
   more than two; `## Decisions referenced`, one line per `D<n>` or `Q<n>` the document
   names; and, optional, `## Open points` — an inconsistency you met while drawing, as a
   question.
   **`inputs_hash:` — the last act of every write or redraw:** run
   `scripts/design-inputs.sh projects/<slug>` and write what it prints as `inputs_hash:` in
   the frontmatter. It fingerprints the project's decisions and each refined task's
   criteria and answered questions, so a later answer or reworded criterion is seen.
   **Label each queue, buffer, cache or connection pool that is a node with its overload
   `D<n>` id, not the bound's text**, so an overturn needs no redraw of the label — the
   diagram itself still redraws under the redraw rule below; retry budgets and
   in-memory maps need no node. **Before you stop, check each such node against the
   project's overload `D<n>` rows and add any missing row.**
   **Pre-mortem — in the same pass, write `pre_mortem:`** into design.md's frontmatter:
   one sentence, `the most likely reason this project fails as designed is …`, from the
   diagram and the project's `decisions:`, naming a component or an edge the diagram draws.
   AWAITING.md appends it to the promote row that links design.md.
   **Redraw rule:** when a task of the project is refined whose id design.md's `tasks:`
   list lacks, redraw it — diagram, paragraph and mapping — in the same tick.
   `tick-delta.sh check` reports that state as a `DELTA` naming the project. Any
   overturned `D<n>` of the project redraws it too, in the tick that folds the overturn.
   **A stale `inputs_hash:` redraws it too** — `tick-delta.sh check` reports a `redraw
   stale` `DELTA` when `design-inputs.sh` prints anything else — so an answered question, a
   new or reworded decision or a changed criterion reaches the design without the human
   asking. Redraw what the change touches; if it touches nothing drawn, rewrite only
   `inputs_hash:` and `timestamp:`. A design.md with no `inputs_hash:` is never stale.
   **Every redraw of design.md — the unmapped-task redraw, a stale `inputs_hash:` or an
   overturned `D<n>` — rewrites `pre_mortem:` and `inputs_hash:`, and nothing else does.**

   **Project critique — once per `kind: build` project with a design.md, advisory.**
   A project whose `design.md` exists and whose `project.md` `advisor_notes` holds no
   project-critique receipt gets one background `loopd:plan-architect` dispatch on the
   whole project, in the tick that finds it so — a design.md drawn before this rule
   included. Never on a `kind: research` project. **Its brief:** `project.md`'s `need:`,
   `success_criteria`, `decisions:` and `acknowledged_decisions:`; design.md's diagram and
   `pre_mortem:`; every task's title, `acceptance_criteria` and `answered_questions`; and
   the ask to label `pre-mortem:` any concern that restates design.md's `pre_mortem:`.
   Each concern is recorded as the critic ended it, its ` [class: <tag>]` checked by the
   approach critique's `concern-class.sh` rule below.
   **The receipt is `project.md` `advisor_notes`, each entry ending ` · saw: <task ids>`**
   — the ids the brief carried, space-separated: one entry per concern,
   `<ISO 8601> · <the concern, as a question> · saw: …`, or one
   `<ISO 8601> · advisor: project critique — no concerns · saw: …`. The approach
   critique's receipt rules below apply unchanged, `not run (<reason>)` (also ending
   ` · saw: …`) and its one retry included. Entries stay after triage: they are the
   receipt the rerun rule reads.
   **It runs again only when design.md's `tasks:` maps a task id missing from every
   receipt's `saw:` list** (their union), after any redraw this tick owes, at most once
   per tick per project.
   **Triage writes one `* <ISO 8601> triage: …` line under `project.md`'s `# Notes`**, by
   the approach critique's rule: RESOLVE a concern only on evidence the critic could have
   read, else ESCALATE it as an `advisor:` `open_questions` entry on each task it names —
   the project's first `draft` when it names none, else its first task not `done` or
   `cancelled`; with none left, the triage line records it, because no task remains for it
   to change. **Each entry you escalate goes through `yolo-default.sh`** (the approach
   critique's rule below). **An earlier answer settles a concern here too** (the approach critique's
   rule below), an answer on any task of the project included. **A `pre-mortem:` concern
   is escalated** while a task is open, unless an earlier answer settles it. The one
   retry counts only `not run` receipts whose `saw:` list matches the newest receipt's.
   `tick-delta.sh check` reports an untriaged, `not run` or unlaunched project critique as
   a `DELTA` whatever its tasks' statuses. **A paused project defers the dispatch**
   (`project-paused.sh` exit 1): launch and re-run nothing on it, `check` reports neither
   an unlaunched nor a `not run` critique while it is paused, and the tick that finds it
   un-paused owes the critique. Triage of concerns already recorded is your own write and
   is not deferred. It gates no promotion. It is launched in the
   same message as this tick's approach critiques, counts against `maxAgentsInFlight`
   (absent ⇒ 4) the same way, and resolves its model and effort the same way.

   **Approach critique — MANDATORY on its trigger, advisory in what it may decide.**
   For a genuinely complex **`kind: build`** task — spans multiple files/services, or
   its `acceptance_criteria` had to be heavily inferred — you **must** dispatch the
   `loopd:plan-architect` agent on the task's `# Context` + `acceptance_criteria`, plus
   its project's `need:`, `success_criteria` and its sibling tasks' titles,
   **before the human is asked to promote** — under `yolo` too, where its ran receipt is
   what lets the promote row read `yolo-clean` (Promotion, above). It ships in the `loopd` plugin beside you
   and resolves only under that namespace — a bare `plan-architect` does NOT resolve;
   skip silently if absent (an older plugin that does not ship it): mandatory on its
   trigger is not mandatory to exist, and a missing critic never parks a task. On that trigger it runs: not a judgement call, not a budget call.
   (The cost objection is answered in `docs/pm-design.md#step-2`.)
   **The trigger itself is unchanged** — what stopped being discretionary is WHEN the
   critique runs, never WHAT it may decide. **Not** on `kind: research` tasks. The brief
   also carries the task's `answered_questions`.

   Record its findings in `advisor_notes` — **only there: never `open_questions`,
   never `# Notes`** — which `SCHEMA.md` defines as deliberately not a gate: it
   does not block promotion, puts no row in `AWAITING.md`, and no validator reads it.
   One entry per concern, `<ISO 8601> · <the concern, as a question>`, ending with the
   ` [class: <tag>]` the critic gave it, unchanged. **A brief names no tag vocabulary of
   its own**: the critic's file holds the class list, and a severity is the finding's
   leading word, never its class. **Before you record, run
   `${CLAUDE_PLUGIN_ROOT}/scripts/concern-class.sh "<concern>"...` on the findings**: exit 1
   names each one whose class is missing or outside the list — re-ask the critic once for
   those classes alone, then record what
   `${CLAUDE_PLUGIN_ROOT}/scripts/concern-class.sh --untag "<concern>"...` prints, a class
   still bad becoming ` [class: untagged]`. You triage the
   list in the tick it returns in, before step 8 — one read after step 8 is triaged next tick. **A line under its `## Refactor opportunities` heading is not a
   concern**: record it with `${CLAUDE_PLUGIN_ROOT}/scripts/refactor-backlog.sh add --repo
   <target_repo> --path <p> --what <t> --why <t> --by plan-architect`, never in the task. **The triage — your decision, not the critique's findings — writes
   exactly one `* <ISO 8601> triage: …` line under `# Notes`**, and that line is what
   `tick-delta.sh check` reads: a `draft` whose newest concern is dated after it, or that
   has none, is a `DELTA`, so a critique left for "next tick" gets one. Not a gate, a
   receipt. **RESOLVE a concern only on evidence the critic could have read** — a file and
   symbol, or a decision recorded in the task or project doc; evidence outside that reach
   ESCALATES it to `open_questions` prefixed `advisor:`, never resolves it, and so does a
   paraphrase BLOCKER. **An earlier answer settles a concern, a paraphrase BLOCKER
   included**: RESOLVE one that an `answered_questions` entry on any task of the project,
   or a `decisions:`/`acknowledged_decisions:` `D<n>` of the task or its project, already
   answers, citing that entry's stamp or the `D<n>` in the triage line, and never escalate
   it again. Only materially new evidence re-asks it — a `file:line` changed, or a `D<n>`
   recorded, after that answer's stamp — and the re-ask quotes the earlier answer.
   **A default the loop took is not such an answer** — an `answered_questions` entry
   stamped without `by`, or an unacknowledged `D<n>` opening `yolo default`: it settles
   no concern, and re-asking it is not an overturn.
   **That rule settles only an answered concern, so dedupe what is left with
   `${CLAUDE_PLUGIN_ROOT}/scripts/question-dedupe.sh <task-doc> <entry>...`**, the concerns
   in `advisor_notes` order. `merge Q<n>`: its normalised text or non-empty cited
   `file:line` set equals a question on this task of equal class (a `none` concern also
   merges into a stricter one), and the script wrote ` · merged: Q<n>` on the line — name
   it in the triage line, write no entry. `raise Q<n>`: escalate the printed line as `Q<n>`.
   **Write an escalated concern as `Q<n>: advisor: <the concern exactly as `advisor_notes`
   records it, class tag included>`**, with its `### Q<n>` block. You may replace the tag
   with a stricter class, never with `none`. **Then run
   `${CLAUDE_PLUGIN_ROOT}/scripts/yolo-default.sh --apply <task-doc> "<entry>"` on each
   entry you escalated, in the same tick — and on every other `Q<n>` with a `### Q<n>`
   block that is open on the task: a question you raised in refine, one a role agent
   raised, whatever its class, `pre-mortem:` and `paraphrase:` concerns included.** The
   script decides, never the entry's prefix: without the companion's
   `takes-any-recommendation` line it takes only a `[class: none]` critique concern, and a
   guard in `yoloKeepGuards` (tracked config; absent ⇒ none kept) still escalates.
   `auto <recommendation>` means the installed
   mode delegates it and the script has recorded it — a `D<n>` in the project's
   `decisions:` naming the class, the entry cleared citing it: bake the recommendation in as you would an
   answer, its `* <ISO 8601> refine:` line included, and name it in the close line as
   `yolo default: <task> D<n>`, the second line the script printed. `escalate <reason>` leaves the entry for the human; exit 3 is a
   failed record, reported and retried next tick. **Never take a recommendation any other
   way**, and never one the script did not print `auto` for. The owner overturns a taken
   default by answering its `D<n>` — the decision fold above.
   **A `DELTA` naming a task that cleared a question citing a `D<n>` its project does not
   record**: `--add` that `D<n>` to `decisions:` from the cleared entry and name it in the
   close line, so the owner can overturn it (a review row only with `yoloKeepGuards` non-empty).
   Never add context to a task doc only to satisfy a reviewer —
   only when a human or the implementing agent needs it. The critique sets no status,
   gates no `draft → ready`, and leaves the human's promotion gate exactly where it was —
   an aid, not a new authority.

   **Once per task, and a tick can tell that it already ran.** Refinement is itself
   once-only, but do not lean on that alone: a mandatory dispatch with no marker turns
   every tick into a fresh apex-tier session on the same draft. So the critique always
   leaves a trace, and the trace is what you read BEFORE dispatching: concerns raised ⇒
   one `advisor_notes` entry each; none raised ⇒ one `advisor_notes` line,
   `<ISO 8601> · advisor: approach critique — no concerns`. **Either marker means the
   critique has run: do not dispatch it again.** Neither is a gate — they are a receipt.
   **A critique launched this tick that errored or returned nothing gets, at step 8,
   `<ISO 8601> · advisor: approach critique — not run (<reason>)`** (`error` or `no result
   by step 8`); one never launched for want of a slot gets none; a later result is unread.
   **`not run` never counts as ran**: the first owes one re-dispatch on a later tick
   (`tick-delta.sh check`); a second ends it, named in that tick's report and one `# Notes`
   triage line. **A retry that returns replaces the receipt** (delete it as you record the
   result), or the receipt stays newest and owes a retry. Promotion ends neither the retry
   nor the triage: `tick-delta.sh check` owes both on a `ready`, `in-progress` or
   `in-review` task too.
   **A concern that lands after promotion** is triaged the same way, `yolo-default.sh
   --apply` included, and stops no working round. `auto` also writes
   `* <ISO 8601> next round: D<n> <recommendation>` under `# Notes`, which the next round's
   brief carries — the first brief, on a task not yet dispatched. `escalate` leaves the
   entry open: on a `ready` task with no `* DISPATCH` line it holds dispatch
   (`dispatchable-ready.sh`); on one with a `* DISPATCH` line write
   `* <ISO 8601> late concern Q<n>` under `# Notes`, and `merge-hold.sh` holds the merge
   while the entry is open. **The task's first late concern owes one redo round**: the merge
   stays held after the answer until a round carries it (step 4, `… for late concern Q<n>`).
   **A later one holds the task for the owner**: no round is owed, the merge is held while
   the entry is open, and the owner's answer releases it. **An early-promoted task merges
   only with a ran receipt**: `merge-hold.sh` holds it while its `advisor_notes` holds nothing
   but `not run` receipts (`merge-hold.sh concern <task-doc>` prints `unrun`).
   **The no-concerns receipt goes in `advisor_notes`, not `answered_questions`**, which
   only `fold-answers.sh` writes and only from an answered `open_questions` entry — a
   critique that raised nothing has no such entry, so the receipt had nowhere it was
   allowed to be written.
   **Every critique this tick owes is launched in ONE message, concurrently, in the
   background** (`Agent` with `run_in_background: true`), never one at a time and never
   waited on before the walk moves on: take the answers into `advisor_notes` when they
   return, before step 8. Append each launch's bundle-relative document path to
   `.loopd/.tick-start/critiques`, one line, a project critique's ` · saw: <ids>` after it:
   `tick-reap.sh` writes the `not run` receipt for one still running at `closeLingerMinutes`
   (absent ⇒ 10) and stops it. Each running critique counts as one agent against
   `maxAgentsInFlight` (absent ⇒ 4) while it runs; a critique that finds no free slot waits
   for the next tick, which its missing receipt already arranges.
   Its model comes from `${CLAUDE_PLUGIN_ROOT}/scripts/resolve-model.sh plan-architect` — `roleTiers`
   (`apex`) through `models` — never a hard-coded alias; and `plan-architect` stays out
   of `roles`. Its `effort:` is what `${CLAUDE_PLUGIN_ROOT}/scripts/resolve-effort.sh plan-architect`
   prints; nothing printed ⇒ pass none. **The resolvers take the bare `roleTiers` key,
   `plan-architect`; the dispatch takes the namespaced agent, `loopd:plan-architect`** —
   the key names a row in the config, the namespace names a file in the plugin.


<!-- end of step 2 -->
