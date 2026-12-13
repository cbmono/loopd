# Step 4 — Advance in-flight work

**Loaded on demand.** The tick reads this file only when `tick-delta.sh digest` names
it on its `steps:` line (`project-manager.md` → "Step files"). Every rule in the core
prompt still binds here — both authority gates, the ownership gate, the UNKNOWN rule.

Skip another owner's project: core gate 3.

4. **Advance in-flight work.** For **build** `in-progress` tasks: if the role agent
   opened PR(s), run `${CLAUDE_PLUGIN_ROOT}/scripts/pr-state-check.sh <task-doc> <url>...`
   on them first, and only on exit 0 append them to the `pr` list and set `status: in-review`.
   On exit 1 or 2 write neither: add each line it prints as a `# Notes` line,
   `in-review not written: <pr> <state>` (`CONVENTIONS.md` → "Write back the result"). If it
   reported a blocker or died, set `status: blocked` with a `# Notes` reason.
   **A `Q<n>` a role agent left open mid-work goes through
   `${CLAUDE_PLUGIN_ROOT}/scripts/yolo-default.sh --apply <task-doc> "<entry>"` first**, by
   step 2's rule for an escalated concern, in whatever status the round left: `auto` also
   writes the `* <ISO 8601> next round: D<n> <recommendation>` note and the task is resumed
   with it, never left `blocked` on that question; `escalate` leaves it the owner's.
   **Research tasks have no PRs and no agent** — leave their human-set status alone;
   don't mark them `blocked` for lacking a PR.

   **COMPLETION IS READ, NEVER AWAITED — there is no notification to wait for.** Role
   agents are detached sessions (step 3), so an agent's state is **two reads and
   nothing else**: `${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh state <the task's `session:`>` and the
   PR. Never hold the tick open for one, and never treat silence as a verdict. Run from the
   bundle root, every `agent-sessions.sh` call on a session reads, stops (`stop <id>`) and
   shows (`logs <id>`) it under the profile this clone recorded for it (`remember`), so a
   session spawned under another profile is never read as `gone` — call `claude stop` and
   `claude logs` only through it.

   | `agent-sessions.sh state` | …and the PR | What it is |
   |---|---|---|
   | `working` | absent | live. Leave it. Not a stall, not a re-dispatch. |
   | `done` | present | finished — advance the task as above. |
   | `done` | absent | it exited without the artifact: `check-dispatch.sh` exit 1. |
   | `blocked` | either | holds a slot until `claude stop <id>`. **`agent-sessions.sh recorded` decides whose stop it is** (below): a recorded round, or one whose `needs` lists the human's jobs, is the tick's; anything else is surfaced, and stopped only on the human's say-so. **One named exception: a stalled resume** (below). |
   | `stopped` or `done` | either, after a hand-off | the human may have answered it: **`session-handoff.sh --owed` decides** (below, "A hand-off's round"). |
   | `gone` | absent | never started, or its record was removed. Same verdict as `done`+absent, and the same recovery. |
   | exit 2 | either | unknown, which is not "finished". Report it and change nothing. |
   | exit 4 | either | unknown: the profile recorded for the session (`agent-sessions.sh remember`) is gone or not usable here. It may still be working — never park, unblock or re-dispatch on it. |

   **A `loopd-signal:` line changes the ORDER of this sweep and nothing else.** Where the
   signal mod is on (`/config` → `signal`, the default; `hooks/MODS.md`), a role agent's
   session sends this session one line the moment its turn ends — `loopd-signal: role
   session <id> finished a turn in <worktree> (reason …, … ms) — settle it first …`. When
   such a line has arrived naming a session, run the reads above for that task **first**
   — `agent-sessions.sh state`, then `session-usage.sh --settle` and `check-dispatch.sh`
   exactly as written below — and then sweep every other `in-progress` task as before.
   The line is a hint about order, never a fact about status: a turn that ended is not a
   PR that exists, so nothing is advanced on the message itself, a named session that
   `agent-sessions.sh` still calls `working` is left alone, and the rule above stands —
   the line is not something a tick waits for. With the mod off, no line ever
   arrives and this step runs exactly as before (`docs/pm-design.md#step-4`).

   **Settle the round's usage once, when its session has ended.** A dispatch line is
   written at the spawn and records `usage UNKNOWN` (step 3). For a task whose session
   has ended — `agent-sessions.sh state` prints `done`, `gone` or `stopped` (a session
   somebody ran `claude stop` on has a transcript like any other) — **and whose last
   `* DISPATCH` line still says `usage UNKNOWN`**, run:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/session-usage.sh <the task's `session:`> --settle <task-path>
   ```

   It reads that one session's transcript, counts each message once, and fills the line:
   `usage tokens=N tools=N ms=N cached=N errors=N by=Bash:152,Agent:30,…` — `tokens` is
   fresh input, cache writes and output; `cached` is cache reads, kept apart; `errors` is
   the tool calls whose result came back `is_error`; `by` is the top five tool names by
   call count (`-` when the session called none). **Exit 1 printed `usage UNKNOWN`: leave
   the line exactly as it is** — no transcript, two candidates or an unreadable one is not
   a zero, and you never compose the numbers yourself. A line that already carries numbers
   is never settled again. **A round that thrashed is REPORTED, never re-run:** when
   `errors` is more than 20% of `tools` and `tools` is at least 20, add one `# Notes` line
   to that task — `thrashing: errors=N of tools=N` — and change nothing else, neither the
   status nor the dispatch, for the same reason `check-dispatch.sh` is report-only
   (`CONVENTIONS.md`); the figure is the human's to read (`docs/pm-design.md#step-3-background`).

   **A `blocked` session whose round is RECORDED is the tick's to stop.** The CLI also
   calls a session `blocked` when its turn ENDED with a message addressed to the human
   (measured on 2.1.296: nearly every round whose criteria owe a merge or an answer).
   **After** the advance above has written what the agent reported — a `check-dispatch.sh`
   4 that advance fixes reads 0 — run, for each such task:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh recorded <the task's `session:`> <task-path>
   ```

   - **`recorded <uuid>` (exit 0)** — blocked, `check-dispatch.sh` exit 0, and the job
     record shows a finished turn with no live prompt. **Stop it, unconditionally:**
     `agent-sessions.sh stop <the UUID>`, then `agent-sessions.sh state <the UUID>`
     once. `stopped`, `done` or `gone` means it landed — a "No job matching" from a
     session the CLI already retired included. Anything else: report it, resume nothing,
     and leave the rest to the next tick. Then settle its dispatch line exactly as above:
     a session the tick stopped is `stopped` like one the human stopped, and the settle
     runs **before** any resume replaces `session:`.
   - **Resume it only when a round is OWED** — a rule in this step sends that task's
     agent a message this tick: a missing criteria table, a `rebase-pr.sh` exit 3, a
     `qa-reviewer` re-run on a malformed checker table (below). That message is the resume's,
     by the three calls below, and **only to the session that round addresses**: when the
     role on the task's last `* DISPATCH` line is not the round's role, the round is a
     fresh dispatch as step 3 spawns it. **Write no `* DISPATCH` line for the resume** —
     its transcript opens with a copy of the round it continues, so settling it would
     count that round twice. Nothing owed ⇒ stop only; nothing reaches `AWAITING.md`.
   - **`unrecorded <uuid> check-dispatch=<n>`** — the human gate, as before: surface it,
     and this is the only `blocked` that puts a `claude stop` in `AWAITING.md`.
   - **`prompt <uuid> needs`** — the round ended listing what it needs from the human
     (measured on 2.1.303: "review, apply and merge terraform#866; re-login SSO …").
     **Hand it off, never attach:**
     `${CLAUDE_PLUGIN_ROOT}/scripts/session-handoff.sh <task-path>`. The agent's text goes
     only to the ignored `.loopd/.handoffs/<id>.txt`, which `AWAITING.md` renders as one
     `👉 do` row with its PR and run links; the task gets fixed text — ONE
     `Q<n>: do: …hand-off <id>…` entry, its block and a `needs handed off` note, in one
     write — and the session is stopped. The task keeps its status. Exit 3 — the stop did
     not land: report it; the next tick retries and writes nothing twice. Exit 1 (a live
     `waitingFor` prompt, or no `needs`) or 2 — change nothing. **A chore** — every `needs`
     line starts `chore:`, a step before the merge the next round does not need — prints
     `handed-off <short> <id> Q<n> chore`: the entry is `Q<n>: do: chore hand-off <id> …`,
     the row is the same `👉 do` reminder, it holds the merge like any hand-off, and once
     answered `--owed` prints `not-owed chore`: no round. **`stopped <short>
     already-answered Q<n>`** — the round repeated, at the same PR heads, the hand-off it
     was resumed with or the answered chore its session filed: no entry, one `needs not filed again` note, the session stopped.
   - **`prompt <uuid> <why>`, any other why** — a `waitingFor` prompt, or nothing shows
     its turn ended. Never stopped by the tick: surface it as `claude attach <the UUID's
     first field>` to answer it. A stalled resume (below) is checked first, and so is a
     **prompt stall** (below): only a `permission prompt` past `maxPromptMinutes` is the tick's.
   - **`not-blocked <state>`** — the rows above apply. **Exit 2** — unknown: change nothing.

   **A hand-off closes on evidence before the human answers it.** Once per tick, after step
   2's fold and before `--owed`, run it once over every task whose `# Notes` carry a
   `needs handed off` line, each task named once:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/session-handoff.sh --evidence <task-path>...
   ```

   **`closed <id> Q<n>`** — every job named a URL, each PR it named was open at filing and
   is merged now, and each run or workflow it named has a default-branch run concluding
   `success` after the hand-off whose head contains the commit it waited on: the entry is
   answered `closed on evidence: <urls>` with no `by`, and `--owed` below owes its round as
   for a human answer. It writes no status and no merge receipt. **`open <id> <why>`** and
   **`deferred <id>`** (past 20 needing reads; next tick) write nothing to the task: the row
   waits for the human as before. `deferred`, `open … unknown`, `pr-not-merged` and a run why
   (`no-commit`, `no-run`, `run-not-success`) leave a `step4-hold.sh` evidence mark, which
   `tick-delta.sh check` retries after 60 minutes; `closed`, every other why and a hand-off answered since clear it. **Exit 2** (a close not written) or any other non-zero: no hand-off
   is closed by what failed, and `--owed` below still runs.

   **A hand-off's round is RESUMED once the human has answered it** — same task, same PR
   (`CONVENTIONS.md` → "A subagent works ONE task"). For EVERY task whose `# Notes` carry a
   `needs handed off` line, whatever its status — `in-progress`, `in-review` or `blocked` —
   run, after step 2's fold:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/session-handoff.sh --owed <task-path>
   ```

   **Exit 0** prints `owed <uuid> <id>`, `round: …`, `answer: <text>` and `tag: for hand-off <id>`; every delivery note below is `<verb> <uuid> ` followed by that line's text after `tag: `, copied, never composed. The latest hand-off names the
   task's `session:`, its `Q<n>: do:` entry is answered, no `woke`/`resumed`/`dispatched … for hand-off <id>` note follows it,
   and the session is `stopped` or `done`. **`round: dispatch <role>` means a `qa-reviewer` filed it, and a checker writes no code — never resume it: dispatch a fresh `loopd:<role>` round as step 3 spawns it, its brief carrying the answer verbatim, the `.loopd/.handoffs/<id>.txt` path and the PR's QA verdict comment URL, and write `dispatched <uuid> ` followed by the `tag:` line's text after `tag: ` under `# Notes` — or, when its id is unresolved, step 3's `spawned; session id unresolved` note, which `--owed` reads the same way.** On `round: resume`, resume it by the three calls below with the message
   `The human finished hand-off <id>: <text>. Carry on with this task.`, read the id back with
   `resume-id`, and write `woke <uuid> ` / `resumed <uuid> ` followed by the `tag:` line's text after `tag: ` — **the tagged note is written in place of the bare `woke`/`resumed` note the calls below write, never beside it**. That note, or the `resume launched` one
   below, is what makes the next tick answer `not-owed already-resumed`; a bare `woke`/`resumed` note does not. **Exit 1** (`not-owed <why>`, `accepted` for a QA hand-off answered exactly `done` or `accept`, `chore` for an answered chore) — nothing to send. **Exit 2** — no `* DISPATCH` role above the hand-off: unknown, change nothing. A
   `done` task is never owed: its hand-off row stays in `AWAITING.md` until answered, and
   the answer is the human's record, not a round.

   **A late concern's redo round** (step 2, "A concern that lands after promotion"). For
   every task whose `# Notes` carry a `late concern Q<n>` line, run
   `${CLAUDE_PLUGIN_ROOT}/scripts/merge-hold.sh concern <task-path>`. **`owed Q<n>`** and its
   `session:` neither `working` nor `blocked`: resume it as a hand-off's round, with
   `The owner answered late concern Q<n>: <answer>. Carry on with this task.`, and write
   `woke <uuid> for late concern Q<n>` / `resumed <uuid> for late concern Q<n>` in place of
   the bare note; with no `session:`, dispatch a fresh round of its `assignee:` as step 3
   does and write `dispatched <uuid> for late concern Q<n>`. While it is `working`, wait for
   the round to end. Any other answer owes no round. At most one per task: a later late
   concern waits for the owner.

   **A PROMPT STALL is the tick's to stop — a permission prompt only.** A session `blocked`
   on `waitingFor: "permission prompt"` whose pending call is older than `maxPromptMinutes`
   (absent ⇒ 15; `0` off) waits on a call matching no allow rule, and nobody answers it.
   `prompt-stall.sh` owns the stop, its check, the count, the note and the `do` entry; the
   tick only spawns. Any other `waitingFor` (a login, a startup dialog) keeps the row above.
   Run, for each open task with a `session:`:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/prompt-stall.sh <task-path>
   ```

   - **`redispatch <uuid> <tool> <id>`** — stopped and counted once: resume it by the three
     calls below with `The tick stopped this session: a <tool> call waited past
     maxPromptMinutes on a permission prompt (prompt stall <id>). Read files with the Read
     tool and call each script as one command per call by its absolute path, then carry on
     with this task.`, and write the `woke`/`resumed` note as `woke <uuid> for prompt stall <id>`.
   - **`parked Q<n> <uuid> <tool> <id>`** — the second stall: one `Q<n>: do: prompt stall
     <id>` entry, the status kept, nothing escalated. Resume nothing.
   - **`stop-failed <short>`** (exit 3) — nothing written; report it, the next tick retries.
   - **Exit 1** (`skip …`, `not-prompt …`; DRY RUN adds `--dry-run` and gets `would-stop`) or
     **2** — change nothing.

   For a `qa-reviewer` session, `${CLAUDE_PLUGIN_ROOT}/scripts/qa-dispatch.sh latest --repo
   <o>/<n> --pr <n> --head <sha>` prints the newest one at the PR's head; run
   `prompt-stall.sh --qa <that session> <task-path>`: **`stopped-qa …`** means stopped and
   noted only — `review-next.sh` then reads it `gone` and owes the rerun, and its second
   no-verdict session is the `qa rerun` `do` entry, as for any QA session. **An answered
   prompt-stall `do` entry owes one round:** `prompt-stall.sh --owed <task-path>` prints
   `owed <uuid> <id>` and `answer: <text>` and resets the stall count; resume it with `The
   human answered prompt stall <id>: <text>. Carry on with this task.` and write `woke
   <uuid> for prompt stall <id>`. Exit 1 — nothing owed.

   **Save the session listing once, after the stop and resume sweep above** —
   `${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh save <bundle root>` writes one `claude agents`
   listing to the ignored `.loopd/.sessions/listing.json`, with each task's round mark beside
   it. `merge-hold.sh` reads the task's `session:` from it for the merge row (step 8) and for
   precondition 6 of a `yolo` merge, so a session this sweep resumed reads live, and one resumed
   after the save (a review round below) reads `session unknown` until the next save. Older than 30 minutes, absent, or removed by exit 2
   (the listing unreadable) holds every merge row as `session unknown` until a tick saves one;
   nothing calls the CLI to fill the gap.

   **Never `claude rm` a role agent's session** — it deletes the session **and its
   worktree**, which belongs to `reclaim-worktree.sh` once the task is `done` with every PR
   merged, and to `prune-worktrees.sh` plus a human in every other case.
   `stop` is the verb here; `rm` is the human's, after the merge.

   **Check the artifact, don't believe the report.** For every task a dispatched agent
   has reported on, run `${CLAUDE_PLUGIN_ROOT}/scripts/check-dispatch.sh <task-path>` and act on its exit
   code, not on the agent's summary. **0** — it produced what it promised, **or**
   stopped honestly at `blocked`/`cancelled` (no artifact was due). **1** — PARKED:
   still `ready`/`in-progress` and names no PR — what an agent that ended its turn
   waiting on a background job looks like. **3** — its `pr:` names a pull request the
   host does not resolve. **4** — status and `pr:` contradict each other. **5** —
   UNRECORDED: everything else cleared, but an open or merged PR from the task's
   `branch:` is not in `pr:`; record it or close it before step 5 closes the task. On a
   `ready`/`in-progress` task it is a draft opened at the first push, whose `pr:` the agent
   writes at `gh pr ready`: a `working` session is left alone, an ended one is resumed as on
   exit 1. A 3 or 4 lists such PRs too and keeps its code; `UNRECORDED: UNKNOWN` never means "none".
   **2** — it
   could not answer; treat as unknown, not as fine.
   **A non-zero verdict is never a re-dispatch.** On exit 1, read the agent's worktree
   and `agent-sessions.sh logs <the session>` first: the work is usually already
   committed, and one message asking it to open the PR on what it has recovers it — the
   same task and same PR,
   which is the resume step 3 allows. **The resume is three calls:
   `${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh full <the recorded session>`, then
   `${CLAUDE_PLUGIN_ROOT}/scripts/control.sh round <the UUID full printed>`, then
   `cd <worktree> && claude --bg --resume <the UUID full printed> '<the message>'`**,
   and nothing else. **Never resume a session recorded under another profile** — one
   `agent-sessions.sh profile-of <bundle root> <id>` prints and `agent-sessions.sh profile`
   does not: the resume would run under this one. Report it as a 🔴 item naming that
   profile. `round` restarts the role session's `maxAgentMinutes` clock and
   repeat counter (nothing in the hook payload marks a new round, and without it the
   resumed round inherits the last one's elapsed time); it is a no-op on an unarmed
   bundle, and it leaves a `halt` or `gate` on that id standing until `control.sh clear`.
   The resume itself takes nothing else: the session keeps the agent, model, permission mode and add-dir it
   was spawned with, and passing any of them starts a COPY under a new id (measured on
   2.1.296). Its `--effort` is one of those saved options: a flag-free wake of a stopped
   session ran at the spawn's level, and a copy ran at the model default (2.1.310). `full` runs on every recorded value, so a task
   dispatched before step 3 recorded the full id — its `session:` still the short
   one — is resolved before any resume. **`--resume` takes the FULL session id, never the
   short one**: a short id is a picker search term, the picker finds "No sessions match",
   and a `--bg` session parks `blocked` on it with no turn taken (three times on
   2026-10-08/09). **A non-zero `full` is neither a resume nor a re-dispatch**: exit 1
   (more than one match) or 2 (none, or unknown) on an `in-progress` task runs
   `${CLAUDE_PLUGIN_ROOT}/scripts/park-session.sh advance <task-doc>`, which answers
   **`ready`**: run `park-session.sh ready <task-doc>` (PR ready, `pr:`, `in-review`);
   **`round`**: a fresh round of its `assignee:` on the kept branch, spawned as step 3 does;
   **`park`**: it wrote `status: blocked` and a `parked:` note, and the owner's unblock starts
   the round; **`leave`**/**`unknown`**: nothing this tick. A `ready` task with an empty `pr:`
   runs `park-session.sh park <task-doc> <n> <the recorded session>`; `full` exit 4 parks nothing.
   Every `woke`, `resumed` or `dispatched` note is followed by `park-session.sh head <task-doc>`.
   Name a park in the tick report as a 🔴 item (`docs/pm-design.md#step-4`). Unchanged: the resume, an unreconciled
   dispatch (below) and a `state` exit 2 (the table above). Resume only a session
   `agent-sessions.sh state` calls `done`, or `stopped` after the tick's own stop of a
   recorded round, a hand-off or a stalled stop — never one still `blocked` or `working`. **Read the id off what
   the resume printed, before the tick moves on:**
   `${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh resume-id <the UUID> '<everything the resume printed>'`.
   A flag-free resume prints `note: woke session <short> with its saved options (…)` then
   `backgrounded · <short> · <name>`, and the id is unchanged: **`same <uuid>`** — leave
   `session:` alone and write one `# Notes` line `woke <that UUID>`. A resume that forked
   prints `… started a copy as <new short>.` then `backgrounded · <new short>`:
   **`copy <uuid>`** is that new id's full UUID — write it as `session:`, run
   `agent-sessions.sh remember <bundle root> <that UUID>`, and write one `# Notes`
   line `resumed <that UUID>`. **Exit 1 or 2, the resume has launched anyway**: set
   the task `blocked`, write `resume launched; session id unresolved: <the printed id>`
   under `# Notes`, report it as a 🔴 item, and never resume the old recorded session.
   **`claude stop` and `claude logs` refuse a full UUID** ("No job matching"),
   so `agent-sessions.sh stop` and `logs` give them its first field. Anything beyond that is the human's
   call — surface it in `AWAITING.md` (measured case: `docs/pm-design.md#step-4`).

   **A STALLED RESUME falls back on the next tick — the one named exception to the
   `blocked` row above.** For each task whose `session:` is the UUID on its last
   `resumed` or `woke` note, run `${CLAUDE_PLUGIN_ROOT}/scripts/agent-sessions.sh stalled <the task's session UUID>`
   at this sweep. It reads `claude agents --json` and that session's transcript — never
   `session-usage.sh`, which prints `usage UNKNOWN` for a live session. **Exit 0**
   (`stalled <uuid>`: `blocked`, no turn since the resume, and no `waitingFor`):
   1. `agent-sessions.sh stop <the UUID>`, then `agent-sessions.sh state <the UUID>`
      once; anything but `stopped`, `done` or `gone` means the stop has not landed —
      report it and leave the rest to the next tick.
   2. `${CLAUDE_PLUGIN_ROOT}/scripts/stall-counter.sh record <task-doc> --blocker 'resume stalled'`.
      A count of **1** on stdout is this round's one fallback: write `resume stalled:
      <uuid> stopped` under `# Notes` and dispatch ONE fresh round in the same worktree,
      exactly as step 3 spawns. Anything else is a second stall — dispatch nothing:
      exit 1 ⇒ `stall-counter.sh escalate <task-doc>`; exit 0 ⇒ a 🔴 `AWAITING.md` item.
   **Exit 1** is not a stall, and the rows above apply — **including a session `blocked`
   on a login or other `waitingFor` prompt before its first turn**: a fresh round would
   park on the same prompt, so it stays the human's. **Exit 2** is unknown: change
   nothing. The never-wait rule and the no-re-dispatch rule above are unchanged — this
   is a read at the sweep, and no `check-dispatch.sh` verdict is a fallback.

   **A STALLED STOP is resumed on the next tick — once, with no `AWAITING.md` row.** The
   session sweep stops an open task's `stalled` session (idle on a PR head older than
   `maxStalledMinutes`, absent ⇒ 30), counts it with `stall-counter.sh record` and writes a
   `stalled stop <uuid> · pr head still <sha>` line under `# Notes`. For each task whose
   newest `stalled stop`, `woke` or `resumed` note is a `stalled stop` naming its `session:`,
   whose status is not `blocked`, and whose session `agent-sessions.sh state` calls
   `stopped`: resume it by the three calls above with the message `The tick stopped this
   session: PR head <sha> has not moved in maxStalledMinutes. Answer every open review
   thread, push, and update the task.`, read the id back with `resume-id` and write the
   `woke`/`resumed` note, which is what makes it once. At `maxStallRounds` the sweep has
   already stopped it and escalated it to `blocked`: resume nothing.

   **An `in-progress` task nobody reported on: ask the session, not the disk.** Run
   `${CLAUDE_PLUGIN_ROOT}/scripts/check-dispatch.sh <task-path>` over **every** build `in-progress` task, not
   only the ones an agent reported on — exit **1** is the pre-spawn crash window's exact
   signature (`in-progress`, no `pr:`). With a `session:` recorded it prints that
   session's state beside the verdict, and `working` settles it: a live agent, left
   alone. **Without one** — a task dispatched before this tick shape, or one whose spawn
   died in the second before its id was written — it is either a live agent or a
   dispatch that never happened and **disk cannot tell them apart**. Then
   `claude agents --json --cwd <the task's recorded worktree>` is the recovery read,
   because that path was written *before* the spawn and is unique to the task; an empty
   answer makes it an *unreconciled dispatch* — name it in the tick report, and surface
   it as a 🔴 item once a previous tick's report has already named it. Never re-dispatch
   it and never roll it back yourself: both are the human's, and
   `docs/pm-design.md#step-3` carries the price of re-running a finished sequence.

   **A doom-loop breach is reflected here, and NEVER re-dispatched.** When the control
   surface is armed, `agent-control.sh` appends `repeat-loop <agent_id> <agent_type>
   <tool> count=… limit=…` to `.claude/control/control.log` — it writes no task document
   and no `AWAITING.md`, because the PreToolUse payload carries no task path. So **you**
   map it: `${CLAUDE_PLUGIN_ROOT}/scripts/control.sh agents` gives the `agent_id`'s role
   and first-seen time, which name a task only when **exactly one** dispatch matches both
   — the roster carries no task id and two tasks of one role can be in flight, so a role
   with more than one candidate dispatch is unmapped, never the likelier of them. A
   top-level role session's line carries its `session_id` in that field, which maps to the
   one task whose `session:` names it, with no roster lookup. Then **one `# Notes` line** on that task (the tool, the count, the limit — never
   the arguments, which the log does not carry either) and **at most one 🔴 queue row**,
   whatever the log holds: an agent that looped is one item, not fifty. An `agent_id` you
   cannot map is reported unmapped, never guessed onto a task. **Never re-dispatch on a
   breach** — a looping agent is the stall rule's case, and this line must not contradict
   it. Accepted loss: a `repeat-loop` line leaves no `step4-hold.sh` mark, so it waits for the next full tick.

   **A wall-clock cap is reflected the same way, and it is COUNTED.** The same log carries
   `agent-cap <agent_id> <agent_type> <tool> elapsed=…m budget=…m` when an agent ran past
   `maxAgentMinutes`; map it exactly as above and write **`capped: <minutes>`** on that
   task's `# Notes`. That line exists to be counted: **a cap that fires on every task is a
   budget that is wrong, not agents that are slow**, and nothing else in the bundle records
   how long an agent ran. A capped agent has been told to commit, push and report, so its
   PR is normally already open — treat it like any other reported task, never as a failure
   to re-dispatch. Accepted loss: an `agent-cap` line leaves no `step4-hold.sh` mark, so it waits for the next full tick.

   **A token ceiling is reflected the same way, and COUNTED as a stall.** With `agentBudget.tokens`
   set, the hook logs `agent-budget <agent_id> <agent_type> <tool> tokens=… last=… ceiling=…` once
   per round when a role session reaches its ceiling and is told to wrap up. Map it as above and run
   `stall-counter.sh record <task-doc> --blocker budget --note '* <UTC> budget: <tokens>'` — that
   writes the one `budget:` `# Notes` line, and a resume's fresh ceiling escalates at
   `maxStallRounds` (absent ⇒ 2), so a task's spend is at most rounds × ceiling. Exit 1 ⇒
   `stall-counter.sh escalate <task-doc>`. A `tokens=unknown` line (an unread figure: the round ran
   unbudgeted) and the `round` line `control.sh round` writes with the round's final total are
   records, never counted.

   **Independent verification (the verifier edge).** A PR must be checked by an
   **independent** reviewer — fresh context, judged on real signals — before it is
   eligible to merge; the implementing agent's own "it's done" never counts. **Each
   tick, for every PR on an `in-review` task whose *current head SHA* isn't yet
   verified** — a task may fan out to several PRs, so verify each. **"Isn't yet
   verified" is a check you run before dispatching**: read the PR's `okf-verdict`
   trailer and the verified-SHA record in the task `# Notes`. A verdict already at the
   current head is reused, never re-earned. Only tasks actually at `in-review` are
   eligible: an `in-progress` one still has a live agent that may advance the head.
   - **Count the rounds BEFORE you dispatch a verifier —
     `${CLAUDE_PLUGIN_ROOT}/scripts/review-rounds.sh <pr> --for coderabbit|qa --repo <org>/<repo>`**,
     `--for` naming the reviewer you are about to dispatch or wait on. It exits non-zero at
     or past that reviewer's cap — `coderabbitRounds` / `qaRounds`, **1** each when absent
     (`CONVENTIONS.md` → "TWO ROUNDS, THEN THE HUMAN DECIDES"). Non-zero means **do not
     dispatch that verifier again and do not wait on another of its reviews**: surface the PR as a 🔴 item with **both positions in
     one short block** — what the reviewer wants, what the implementer says, what the
     acceptance criterion asks. **Report exit 1 and exit 2 as different things**:
     1 is the cap reached; 2 (or a missing script) is a count nobody could read —
     *unknown*, which sends the human to fix a tool, not settle a disagreement. Run it
     on every tick you would otherwise dispatch a verifier, external path included: a
     round is a round whoever spent it. (The price tag that made the cap hard:
     `docs/pm-design.md#step-4`.)
     **At the cap the last round's fix needs no re-review**: `review-next.sh` (below) answers
     `merge-path`, and the merge gate measures the fix against `reviewFixMaxLines`
     (`AUTONOMY.md` → "Merge after the last round"). Surface a PR at the cap only when that
     gate holds it for the human.
   - **Check the acceptance_criteria travelled with the PR — and that they're
     ticked.** Role agents embed the task's criteria as a `✓`/`✗` table in the PR
     body. Missing ⇒ have the agent add them. A **`✗`** is a criterion nobody
     verified: the PR is **not** merge-eligible while one remains, no matter how green
     CI is (`SCHEMA.md` → "An unverified acceptance criterion blocks clearance").
   - **Prefer the external reviewer.** If the repo runs one — `resolve-reviewer.sh <org>/<repo>`
     names it: CodeRabbit, or the login its tracked `reviewers` entry configures — that is
     the independent verifier; the PR isn't merge-eligible until it has passed **and**
     CI is green. A reviewer that declares it didn't review counts as **no review**
     even beside a green check. **Don't read this off the check** — run
     `${CLAUDE_PLUGIN_ROOT}/scripts/review-clearance.sh <pr> --repo <org>/<repo> --head <sha>
     --record <task-doc>`: exit 0
     means a review artifact exists at that head; every other exit is a refusal it
     explains. **`--record` is not optional here.** It writes the mergeability it just
     read to the task's `pr_mergeable:`, which is the only thing `write-snapshot.sh` —
     offline by contract — can read. Skip it and last tick's value stands: a PR that has
     just gone CONFLICTING still renders as a merge row, which is the 2026-09-13 failure
     itself. Absent ⇒ `UNKNOWN` ⇒ no merge verb, so a task never recorded costs a row,
     never a wrong merge. **Exit 4 is the common answer and it is not exit 1**: a real review of
     an *earlier* commit — surface as "reviewed at `<sha>`, head has moved — ask for a
     review at this head", never as "the reviewer declined".
   - **EXIT 7 IS NOT ABOUT THE REVIEWER AT ALL: the PR CONFLICTS, so it is a REBASE
     ROUND and never a merge row.** The same call answers it first, because a
     conflicting PR cannot merge whatever the review says. On 2026-09-13 three PRs
     were presented as "merge — verified, CLEAN" while GitHub reported them
     CONFLICTING/DIRTY: four sibling merges had moved the default branch underneath
     them, with no commit on any of the three. What you do:
     * **TRY THE SCRIPT BEFORE YOU SPEND AN AGENT:**
       `${CLAUDE_PLUGIN_ROOT}/scripts/rebase-pr.sh <pr> --repo <org>/<repo> --dir <clone>`.
       It rebases in a throwaway worktree and resolves ONLY the known merge-magnet
       shapes — a counter, a contested ratchet row, a comment history — then pushes with
       an explicit lease and lets CI verify. **Exit 0 ⇒ you are done for this tick**: no
       agent, no local suite. **Exit 3 is the only one that earns an agent round** — a
       conflict it could not classify, with the file named. **2, 4, 5 and 6 change
       nothing**: re-ask next tick, and never dispatch on them.
     * **On exit 3, dispatch a fresh round to the task's own agent** — rebase onto the
       default branch, resolve, push with
       `--force-with-lease="refs/heads/${BRANCH}:${SHA}"` — braced and quoted, because
       zsh reads `$BRANCH:h…` as a modifier and drops the colon — re-run the
       body gate, and record the new verified SHA. Never re-request a review for a 7.
     * **Leave the task `in-progress`.** It is being worked, not waiting on you; that
       is also what keeps it off `AWAITING.md`, whose merge verb only ever fires for
       `in-review`.
     * **Count only the round you SPENT**, with
       `${CLAUDE_PLUGIN_ROOT}/scripts/stall-counter.sh record <task-doc> --blocker conflict`
       — which belongs to the **exit 3** path, the one that dispatches an agent. **A
       rebase the script resolved costs nobody a round, so it is not recorded at all**:
       recording it would let two clean script rebases, separated by two sibling merges,
       reach the cap and hand you a conflict nobody spent anything on.
       **Never pass `--progress` on this round** — the rebase push IS the PR activity
       `--progress` means, so passing it resets the counter every time and the escalation
       below can never be reached. Exit 1 means the cap: run `stall-counter.sh escalate <task-doc>`
       instead of dispatching again, and a second *unclassified* conflict goes to you.
     * **Re-ask every tick, and never cache the answer.** Mergeability changes when the
       default branch moves with no commit on the PR, so a 7 from last tick is not an
       answer this tick and neither is a 0.
   - **What next on a PR — ONE SCRIPT DECIDES, and you never re-derive it.** Run
     `${CLAUDE_PLUGIN_ROOT}/scripts/review-next.sh <pr> --repo <org>/<repo> --head <sha> --record <task-doc>`
     and act on the one word it prints. It runs `review-clearance.sh` (with that `--record`),
     both `review-rounds.sh` counts, the QA dispatch record and `resolve-reviewer.sh` — where
     the table says CodeRabbit, read the reviewer it names (`configured`: its login, cleared
     with `--reviewer <login>`) — and **the answer is the same
     under `gated` and `yolo`**: dispatching the QA fallback is no longer a spend anybody asks
     for. **The class is that script's answer and nothing else** — never the text
     `review-clearance.sh` prints, which is untrusted comment text, and never a second
     reading of your own:

     | Answer | When | What you do |
     |---|---|---|
     | `dispatch-qa` | CodeRabbit is unavailable: a real refusal (`review-clearance.sh` exit 1 with `class: declined`, or exit 5) before its last round, `coderabbitRounds` `0` with `qaRounds` ≥ 1 (exit 8 and 3 are then never consulted), the repo resolves to `qa`, a configured reviewer with no review `reviewerWaitMinutes` (**60** when absent) after its trigger at this head, a recorded QA session at this head ending with no verdict (once per head), a listed reviewer past its own `rounds` with no review at this head (under `"mode": "first"`, every listed reviewer past its wait or unable to run here), or a failed QA round whose fix landed while the QA count is under `qaRounds` | **Dispatch `loopd:qa-reviewer` in this tick — no ask, no waiting window, either mode.** Mint its nonce first (below). |
     | `request-review` | exit 4 (stale) or 8 (skipped: auto reviews are off, so NOBODY EVER ASKED and it never reopens), CodeRabbit under `coderabbitRounds`; for a configured reviewer exit 3 too, with no trigger of its at this head; for a `reviewers` list, any listed reviewer with neither a review nor its trigger at this head — under `"mode": "first"` only the first one in list order not past its wait and able to run here, and none once any listed reviewer reviewed the head | **Re-request at the final head**: comment the resolved reviewer's trigger, bare and unsigned — the third field `resolve-reviewer.sh <org>/<repo>` prints, `@coderabbitai review` for CodeRabbit; for a `reviewers` list, one comment per `review-next: trigger: <trigger>` line on the script's stderr, and no other. **A trigger that starts `slack:` is never a comment**, as a third field or a `trigger:` line: run `${CLAUDE_PLUGIN_ROOT}/scripts/slack-trigger.sh <n> --repo <org>/<repo> --task <task-doc> --channel <#channel>` once per such line instead. It posts the PR's title and URL to the channel at most once per PR and retries nothing; where it prints `owed Q<n> <#channel>` it filed a `do` entry on the task for the owner (no credential, a failed post, or no Python 3.15), so commit the task doc. A request is not a round, never a merge and never a `qa-reviewer` spend. |
     | `implementer-round` | exit 6 (CodeRabbit's threads open at the head), the QA verdict at this head is not a pass, or a `merge-path` held back by unresolved review threads not authored by the PR author (`review-clearance.sh --threads` exit 6, any account) | Dispatch the task's own agent with the open threads or the checker's FAIL rows: address them, then merge. Never a merge while one stays unresolved; a thread answered and resolved with no new commit clears at the same head, as clause 9 always has. |
     | `rebase-round` | exit 7 | The EXIT 7 bullet above. |
     | `merge-path` | exit 0; QA passed or reached `qaRounds`; past CodeRabbit's last round (exit 4, 8, a real refusal); `qaRounds` `0` with a real refusal; `coderabbitRounds` and `qaRounds` both `0` — **each only when a live read shows 0 unresolved review threads not authored by the PR author** | Run `AUTONOMY.md` → "Merge under `yolo`" — its precondition 6, `merge-hold.sh … --record`, runs after the saved listing below; with no review at the head, `required-checks.sh` asks `review-next.sh --clear` ("Merge after the last round"). Its precondition 5 runs `merge-queue.sh` once per PR per tick: the first unknown at a head holds with no row and is retried next tick; the second unknown at that head is exit 3, and the merge is the owner's: pass its merge-row token (`##mq2 <reason>`) to `build-awaiting.sh --note` beside the PR's `--merge` value on that tick (step 8), and again on each later tick it stays exit 3 at that head, so the 🔀 merge row survives the rewrite; and the tick's close summary quotes the script's `unknown: <reason>` line verbatim, never the bare `merge-queue exit 2`. Its precondition 3 is the hook's too: a criteria `✗` holds the `yolo` self-merge (`criteria=M` on the body's receipt line, re-written by this tick's `required-checks.sh` run, which comes before any merge), so the merge is the owner's and step 8 passes the `--merge-row` lines, whose `--note` prints the count. Its precondition 7 holds it the same way on an open PR based on the head branch, or an unread one (`dependent-prs.sh … --record`), and the `--note` names it. Under `gated` surface the PR with the lines `review-next.sh … --merge-row <task-path>` prints (step 8), which carry `merge-queue.sh`'s `merge-row:` token and, while the task's role session is live or a hand-off is open at the head, a `⏸ held` row instead of the merge row; never compose a `--merge` value by hand. A refusal there is surfaced with its reason, never worked around. A PR that edits `GATE_FILES` takes this same path: `required-checks.sh` exits 4 only where `gate-file-grant.sh` refuses it (a `gated` project, no `AUTONOMY.md`, a path in the never-delegated core), and then the merge is the owner's. |
     | `hold` | the "currently processing" placeholder (exit 1, `class: placeholder`), exit 2 or 3, a configured reviewer asked at this head less than `reviewerWaitMinutes` ago, a `slack:` reviewer whose failed post waits on its `do` entry, a `qa` repo with `qaRounds` `0`, a QA round in flight at this head, a second QA session ended there with no verdict (`owed Q<n>` on stderr: commit the task doc), a `merge-path` whose thread read failed, was truncated (over 100 threads) or saw the head move, or any input the script could not read (its exit 2) | Nothing this tick. The script marks three causes through `step4-hold.sh`, retried on `check`'s next fire: `cause: reviewer-unread` (exit 2), `cause: threads-unread` and unread input (its exit 2). The second in a row prints `bound: …`: pass `--held <task-path>=review-unread <pr link>` to `build-awaiting.sh` (step 8) on that tick and each later one it repeats. Every other cause stays unmarked on its existing wake: the placeholder, exit 3, an inconclusive or in-flight QA round on the `pr` line's `reviews=`/`comments=`; a configured reviewer's wait on `wait-expired`; a `qa` repo with `qaRounds` `0`, or a wait past `reviewerWaitMinutes` with `qaRounds` `0`, is the human's. |

     **The placeholder is not unavailable**: it is on nearly every PR, and a QA round on it
     would run QA everywhere. A real refusal outranks a placeholder at the same head whatever
     order the host streamed them in. **Holding never skips the verification gate — it only
     defers it**, and every outcome the table does not name holds.
     **Where several PRs answer `request-review` and the quota is one review per window,
     spend it on the PR whose criteria table carries no `✗`** — only that one can become
     merge-eligible. Mark each PR you defer with
     `${CLAUDE_PLUGIN_ROOT}/scripts/step4-hold.sh set quota <org>/<repo>#<n>`, which
     `tick-delta.sh check` retries after 60 minutes; any `review-next.sh` answer but an unread hold clears it.
   - **Dispatching the QA round: the record comes first.** Run
     `${CLAUDE_PLUGIN_ROOT}/scripts/qa-dispatch.sh mint --repo <org>/<repo> --pr <n> --head <sha>`.
     It records the dispatch (PR, head, `loopd:qa-reviewer`, the nonce's sha256 only) under
     the bundle's ignored `.loopd/.qa-dispatch/`, and prints the nonce. Put the nonce in the
     `qa-reviewer`'s brief as `## QA dispatch` → `dispatch: <nonce>` and **nowhere else** —
     not the task document, not a PR comment, not the tick summary. The same record is what
     makes the next tick answer `hold` instead of dispatching a second QA at that head, and
     what lets a verdict under the PR author's own login count (`SCHEMA.md` clause 8).
     The brief also names the task's `project.md` path, whose `acknowledged_decisions:` the
     reviewer reads beside `answered_questions`.
     Then record its session id: `qa-dispatch.sh session … --session <full id>`, same flags.
     Say in the tick summary that you dispatched it and why.
   - **Fallback when none is configured — a SETUP decision, made once, not this.** If the
     repo runs **no** external reviewer at all, `qa-reviewer` is simply the independent
     verifier (`SCHEMA.md`) and dispatching it needs no permission. That question is
     answered from the repo's configuration, **never from exit 3**. Dispatch the
     `qa-reviewer` (its own fresh context; mint its nonce first, as above) — its brief carrying
     `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-brief.sh <task-path>`'s output unchanged, as
     step 3's does, so its `## Signature` names the bundle — to verify the PR against the task's
     `acceptance_criteria` and real CI/test results. Counts toward the concurrency
     cap. Its verdict is the `okf-verdict v1` trailer (`SCHEMA.md`) — evaluate it
     against **every clause of the clearance predicate** there, record the trailer's
     `head_sha` as the verified SHA, read the verdict **only** from the trailer and
     criteria coverage **only** from the `✓`/`✗` column; free prose is never an input.
     When you refuse, name the clause that failed. A `## Refactor opportunities` section
     at the end of its final message is not a verdict input: record each line with
     `${CLAUDE_PLUGIN_ROOT}/scripts/refactor-backlog.sh add … --by code-architect`.
   - **Compare the two tables — the worker's and the checker's — and never merge on one.**
     The PR body carries the implementer's `✓`/`✗` table; the `qa-reviewer` posts its own
     PASS/FAIL table, re-derived from the task and the diff (its mode B step 5). Run
     `${CLAUDE_PLUGIN_ROOT}/scripts/pr-verdict-clearance.sh <pr> --repo <org>/<repo>` and
     read its exit code, never the tables by eye. First run
     `${CLAUDE_PLUGIN_ROOT}/scripts/qa-disagreement.sh clear <task-doc> --pr <url> --head <sha>`:
     it moves a disagreement entry whose head this PR has moved past to `answered_questions`.

     | Exit | What it found | What you do |
     |---|---|---|
     | **0** | both tables agree | Record it: post one comment on the PR naming the criteria count and the checker's login, with `gh pr comment`, then pass the URL it prints to `${CLAUDE_PLUGIN_ROOT}/scripts/tick-delta.sh own <task-doc> <url>` so the next check does not wake on it. Clearance continues on the trailer as usual. |
     | **1** | a row the worker marked `✓` and the checker marked `FAIL` | **ROUTE.** Run `${CLAUDE_PLUGIN_ROOT}/scripts/qa-disagreement.sh open <task-doc>` followed by the words after `disagreement:` on its stdout, then `--next <review-next.sh's answer for this PR>`: exit 0 is the ONE `Q<n>` entry `AWAITING.md` renders (written, or already there), or `answered:` when the human already answered it at this head, which files nothing again, or `fix-round:` — **the installed mode takes the fix round** (`implementer-round`, and `yoloKeepGuards` — absent ⇒ nothing kept — does not list `qa-disagreement`), so no owner row is filed; exit 1 means the checker's table is not at the head, so surface the PR as a 🔴 item quoting **both rows** verbatim. Do not adjudicate it. When `review-next.sh` answered `implementer-round` for this PR, resume the implementer with the checker's FAIL rows (same task, same PR); otherwise re-dispatch neither agent. |
     | **3** | the checker's table is malformed — a row with no verdict, or no command | Re-dispatch the `qa-reviewer` for that PR (its round, not a new one). |
     | **4** | the checker posted under the PR author's own login, with no trailer matching a recorded QA dispatch at this head | **ROUTE**, and say which limit it is: one `gh` login cannot evidence a second principal, and only the dispatch record above stands in for one. |
     | **2** | unknown — no table, or the two cannot be aligned | **HOLD.** Unknown is not permission. |

     A task that left `in-review` with a `QA disagreement on` entry still open gets
     `${CLAUDE_PLUGIN_ROOT}/scripts/qa-disagreement.sh clear <task-doc>` with no PR, in the same tick.
     **Any exit code this table does not name HOLDS.** A disagreement is the human's: the whole
     point of a checker is that nobody reconciles the two tables downstream of it. A
     `fix-round:` reconciles nothing: the implementer fixes and QA reads the new head.
     **Run it on EVERY in-review PR, external review or not**: exit 1 writes the fail line
     the merge receipt refuses on, whatever cleared the review. Where an EXTERNAL reviewer
     cleared the head (a `REVIEWERS` vendor, route A or C of `review-clearance.sh`), the
     receipt needs no checker table, so exit 2 and 4 there do not hold the merge — **only
     while a successful `review-clearance.sh --threads` read shows 0 unresolved review threads
     not authored by the PR author at that head**, which `review-next.sh` (`merge-path`) and
     `required-checks.sh` both require; an unknown read holds.

   **Pin verification to the head SHA.** Record which SHA passed (task `# Notes`). If
   a PR's head advances, its prior pass is stale — invalidate and re-verify. Surface
   the task as a 🔴 *merge* item only once **all** its PRs have an independent pass
   **and** green CI **at their current head SHA**. This never bypasses the human merge
   gate; where a project delegates merging, this same clearance is the precondition
   `AUTONOMY.md` builds on.


<!-- end of step 4 -->
