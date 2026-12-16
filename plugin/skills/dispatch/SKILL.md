---
name: dispatch
disable-model-invocation: true
description: Start the Project Manager loop as a SERIAL, completion-driven loop (one tick at a time) in this control-panel instance repo — bare, it owns its own cadence
argument-hint: "[gap|once|dry-run|stop]  cadence between passes, default 10m (e.g. 30m); once = a single tick, no cadence; dry-run = once, reporting only; stop = end the loop"
allowed-tools: Bash(pwd), Bash(ls:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/tick-reap.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/tick-spawn.sh:*), Bash(${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh:*), ScheduleWakeup, CronCreate, CronList, CronDelete, PushNotification
---

Start the **Project Manager loop**: **SERIAL, one tick at a time.** This file is the steps;
the reasoning is `docs/pm-design.md#launcher-shape` and
`docs/operations.md#running-the-loop-on-a-cadence` — read them before *changing* a rule.

- **A clock is allowed to ASK — it is not allowed to overlap**: a fire that lands mid-tick is
  refused at `acquire` (`docs/pm-design.md#launcher-serial`).
- **`.tick-lock` backs it, not memory**: you mint a per-tick id and hand it to the tick.
  `CONVENTIONS.md` → "A subagent works ONE task", in one line:

  > same task and same PR ⇒ resume; anything else ⇒ dispatch fresh; a tick ⇒ never
- **Your step 1 is unchanged** by the tick's claim: `--as launcher` refuses any live lock,
  claimed or not; the tick's **own claim** on the lock you took is not a conflict.
- **A PER-CLONE lock**: two loops on one clone is the bug. It bounds **PM ticks only**.

## Preconditions

**Two checks. What the launcher may look at is an ALLOWLIST of four** (below).

1. Must run from a **control-panel instance root**:
   `ls instance.config.json "$(${CLAUDE_PLUGIN_ROOT}/scripts/bundle-paths.sh AB_SCHEMA)" 2>/dev/null || ls instance.config.json SCHEMA.md`
   — on failure, tell the user to `cd` into the instance and stop.
2. **Own the cadence — one session cron.** `CronList`. A job whose prompt is `run the
   project-manager agent for one LIVE tick` (an older approach): `CronDelete` it. Then,
   **unless** the argument is `once` or `stop`, or a `/loop` with no interval drives this
   pass: if **no** listed recurring job's prompt names `/loopd:dispatch`, `CronCreate` one —
   `cron` = `*/<gap in minutes> * * * *`, `prompt` = `/loopd:dispatch-pass <gap>`, recurring —
   and print the next-run time it gives. A recurring job already naming `/loopd:dispatch` —
   this skill's, or one a human's `/loop 10m /loopd:dispatch` created — means the cadence is owned: create nothing, say nothing. Created or found, run `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --gap <gap> --mark started` (the pane's footer). **Never two recurring jobs.** The extra fire (step 0's `tick-wanted` line) is a non-recurring job, gone once it fires.

### The launcher reads nothing else — an ALLOWLIST of four, and everything else is a tick

**All the launcher may look at — bundle, git, GitHub, network — is:**

1. **The cwd precondition** — precondition 1 above and nothing wider.
2. **`${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh acquire`** — a write; an exit code.
3. **`${CLAUDE_PLUGIN_ROOT}/scripts/tick-reap.sh`** — has the locked tick finished? It owns
   every read; under the cron it runs inside `dispatch-pass.sh`.
4. **The cron step** — `CronList`, then `CronDelete` on the old job and `CronCreate` when no job of ours is listed, or for step 0's extra fire.

**Anything else is a TICK or a SUBAGENT**: dispatch the tick and let it read
(`project-manager.md` step 0), or hand it to a **background
subagent** and let that context pay — never here, not "just to orient". So you may not clear
an `open_caveats:` entry you did not raise. **No other reader may be added by analogy**;
`tests/` fails when the list grows.

**And what the four you DO have establish is bounded.** `CONVENTIONS.md` → "A read that could not have established the answer returns UNKNOWN" is a launcher rule before it is anyone else's: anything past a cwd probe and an exit code is `UNKNOWN` plus the read that would settle it.

Why: every byte read here lands in the main session's context
(`docs/pm-design.md#launcher-reads-nothing`);
never call `${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh status` before `acquire`.

### Why there is no publish grant, and no publish step

The tick renders the board to `.loopd/.board-live/board.html`; `/loopd:board publish` is the
human's — account-scoped, and a headless session holds no artifact tool
(`docs/pm-design.md#launcher-no-publish`).

## Running it on a cadence: the skill owns one session cron

**`/loopd:dispatch` is the standard way to run this loop in a session — bare.** It is a
loop, not a tick. Its cron fires the mini-prompt `/loopd:dispatch-pass <gap>`:
the pass and its stage table, not this file.

| | |
|---|---|
| **`/loopd:dispatch once`** | one tick, no cadence; step 2 waits for its close. |
| **`/loopd:dispatch dry-run`** | `once`, briefed DRY RUN: steps 1–2 and a report, nothing spawned or written. |
| **`/loopd:dispatch stop`** | `CronDelete` every listed job whose prompt names `/loopd:dispatch` — any of them, or a pending one-shot extra fire — and cancel any pending wakeup; then step 5. |
| **`/loop /loopd:dispatch`** | no interval ⇒ dynamic mode — the model paces its own iterations. Precondition 2 creates no cron under it; step 3 is the cadence. |

**Under the cron (the bare pass that made it, or an older `/loopd:dispatch <gap>` job), or a `/loop` with an interval, steps 0 and 1 are ONE call — the pass**, run with the
Bash tool's longest timeout (a `wanted` fire adds `--extra`):

    ${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --gap <gap> --brief

It runs `tick-reap.sh --quiet --brief` first. Relay it as `dispatch-pass` says; act on its LAST `stage:` line per its
table: `rc=0` from `reap`, `idle` or `spawn` and `reap rc=1` end the pass (a
`tick-wanted` line arms the extra fire); any other line but `acquire rc=1` goes to the human. `deadline` and `Needs you:` lines get step 0's handling. **Skip step 3.** No step-2
wait. Exit 1 from that acquire is a CLEAN SKIP, not an error: end the pass
successfully, nothing put in front of the human. A pass spawns at most one tick per fire.

**A `loopd-signal:` line is a wake only while the loop runs.** `CronList`: with no recurring
job naming `/loopd:dispatch` and no interval `/loop`, print it and end the turn; otherwise run
the pass ONCE with `--extra`.

## How the serial loop works

Parse `$ARGUMENTS`: a trailing `wanted` marks the one-shot extra fire — drop it and pass
`--extra` to step 0's reaper; when that reaper prints no `tick-wanted` line, the marker already cleared: **end the pass after step 0** — no acquire, no spawn; `stop` ⇒ the stop
form, then step 5; `once` ⇒ a single tick (`--as launcher`); `dry-run` ⇒ the same with
`--dry-run`; anything else is the **gap** (default **10m**, whole minutes). Then:

0. **Reap the last tick first — every pass:**

       ${CLAUDE_PLUGIN_ROOT}/scripts/tick-reap.sh --brief

   It releases the lock **only** on a committed ledger close for that tick's minted id, or on
   a dead tick (`docs/pm-design.md#launcher-reaper`).
   - **0** — nothing held, or reaped: relay only its `changed:`, `unpushed:`, `autonomy downgraded:` and `… by name.` lines and the block, by prefix, not stream; go to step 1. Its `ℹ️ **Needs you:**` block is `needs-you-block.sh`'s: relay it unchanged; your own items join it through `needs-you-block.sh --extra <file>`, never under a second heading.
   - **1** — still running: print its line and **end the pass**.
   - **4** — `BLOCKED`. A `blocked` session with a live fork
     or `Agent` child is exit **1**, never 4. Show the human; end the pass.
   - **2** — it cannot tell: report and stop; the lock stays.

   **A `tick-wanted` line** (`… · cron <expr> · in <s>s · extra <n>/24 today`; `capped` arms
   nothing) is not relayed. Arm the extra fire **only when the reaper exited 1** with that line and **only under the cron or a `/loop` with an interval**: if no non-recurring job naming `/loopd:dispatch` is listed — at most one pending — `CronCreate` one with `cron` = the line's `<expr>` (local time, aimed at the running tick's expected close), `prompt` = `/loopd:dispatch-pass <gap> wanted`, not recurring; its own step 0 exits 1 again and re-arms from the new line. The base cron stays one job at its gap. **Under `/loop`'s dynamic mode, shorten the step-3 wakeup instead, on the same condition** (reaper exit 1, a line with a `cron`): `delaySeconds` = `<s>` when shorter than the gap, `prompt` = `/loopd:dispatch <gap> wanted`, so it is counted under the same cap. **`once` and `dry-run` never arm.**

   **A `deadline <task-id> Q<n> <ISO 8601>` line**: send one `PushNotification` per `deadline` line, text `<task-id> Q<n> due <ISO 8601>`, never the question text; with no push, make the line a `do` item of `needs-you-block.sh --extra <file>` instead.

1. **Take the lock, then dispatch — nothing in between.**
   First mint this tick's id:

       ${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh mint

   then

       ${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh acquire --agent project-manager --claimant <id>

   (`acquire --as loop --agent project-manager --claimant <id>` under a `/loop`). One `O_EXCL` call is the check and the write, so
   nothing may sit between the acquire and the spawn (`docs/pm-design.md#launcher-step-1`).
   `.tick-lock` is the only place it lives — you write no file yourself — and `tick-spawn.sh`
   puts the id you minted at step 1, verbatim, in the brief.
   - **0** — yours: **spawn the tick now.**
   - **1** — HELD: do **not** dispatch. Cron: end the pass clean; dynamic `/loop`: step 3,
     `noop: true`; `once`: report and stop.
   - **2** — stale or unreadable: do **not** dispatch or delete; show the human and stop.
     `${CLAUDE_PLUGIN_ROOT}/scripts/tick-lock.sh release` is the human's answer, not yours.
   - **3** — unwritable: report and stop; never dispatch unguarded.

   The tick is a **fresh** detached `claude --bg` session, **never an `Agent`-tool child**:

       ${CLAUDE_PLUGIN_ROOT}/scripts/tick-spawn.sh --tick <id> --gap <gap>

   (`once`: `--gap once`; `dry-run`: `tick-spawn.sh --tick <id> --gap <gap> --dry-run`.) Print
   its `spawned:` line; a `resolve-model:` line means `resolve-model.sh` chose no model: report that line. **Fresh every time — never wake a completed tick with a message.** Exit **1** (lock released) or **3** (refusal): report it.

2. **Wait for it to finish — only under `once` and `dry-run`**, longest timeout:

       ${CLAUDE_PLUGIN_ROOT}/scripts/tick-reap.sh --wait --brief

   Exit **5**: run it again; **1**: budget spent, the next `/loopd:dispatch` reaps it; **4**,
   **2**: step 0's. A wait that printed nothing: print nothing. The `COST:` footer is `agent-usage.sh fmt` over the numbers `session-usage.sh` reads from the ended tick session's transcript, then its `--detail` breakdown (input, cache reads, cache writes, output, turns, context at start and end). There is no model name in it; `usage UNKNOWN` ⇒ print no footer at all. The tick report ONLY. `--brief` keeps it on stderr, unrelayed. After a compaction, step 0 and `.tick-lock` answer what is in flight
   (`project-manager.md` step 0.5, `docs/pm-design.md#launcher-step-2`). There is no step 2b
   (`docs/pm-design.md#launcher-advisor`).

3. **On completion**, end the pass; under a cron or interval `/loop` schedule **nothing**.
   **Only under `/loop`'s dynamic mode**: `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --gap <gap> --mark started`, then `ScheduleWakeup`, `delaySeconds` = the gap,
   `prompt` = `/dispatch <gap>`, always `noop` and `reason` — `noop: true` when nothing was
   reaped or nothing changed; `reason` names what it waits on. A board refresh or a render is not a change (`docs/pm-design.md#launcher-noop`).

4. **When `/dispatch` re-fires**, go to step 0. Query nothing else here.

5. **Stop** on `/loopd:dispatch stop` or when asked: `CronList`, `CronDelete` every job
   whose prompt names `/loopd:dispatch` (a pending one-shot extra fire included), cancel any
   pending wakeup, then run `${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --mark stopped`. **Release nothing**: the next fire's step 0 reaps a live tick.

The tick's guardrails (`skills/dispatch/tick-brief.md`), `AWAITING.md`, the board and
`/loopd:board serve`: `docs/operations.md#what-a-pass-prints-and-what-each-tick-refreshes`;
the lock: `docs/operations.md#one-tick-at-a-time-the-dispatch-lock`.
