# ADR: loopd-core, a typed Python core for loopd's state

- **Status:** proposed. The owner's approval is a recorded decision before task-003 starts.
- **Base commit:** every "today" figure below was measured at `c118545f` (`origin/main`, 2026-12-07)
  unless it names another source.
- **Merge rule:** every PR that touches `plugin/core/` is a gate-file PR (D11), so the owner
  merges core PRs. Since 2026-12-10 a `yolo` project's loop may merge one, on the terms of
  `AUTONOMY.md` → "A gate-file PR"; it never merges a PR touching the core that section lists.

The `D<n>` numbers are the project's recorded decisions; the `Q<n>` numbers are this ADR's
answered questions. Both live in the project bundle, not in this repo.

## Context

loopd's state handling is bash. The same fact is parsed in many places: 7 `cfg()` wrappers and
33 frontmatter-reader definitions under `plugin/` at the base commit. Surfaces format state on
their own. The core replaces that one verb at a time, behind a flag, without a rewrite.

- **Runtime:** Python 3.15 or newer, standard library only, run as a directory with
  `__main__.py` through the absolute path `plugin/scripts/loopd-python` prints, always with
  `-I`. Never bare `python3`. Bytecode goes to `-X pycache_prefix=${XDG_CACHE_HOME:-$HOME/.cache}/loopd/pycache` (D13).
- **Dev tooling:** pytest, mypy strict and ruff, pinned under `tests/core/` and run inside
  `harness suite` by `tests/core.test.sh` (D12).
- **Hot path:** hooks that run on every tool call stay bash, and the core never runs on one.
  `hooks/agent-control.sh` already reaches bare `python3` through `resolve-config.sh`; that
  caller is outside the core and stays as it is (D1).

## Modules

One package, `plugin/core`. Each module has one job.

| Module | Responsibility | Bash it replaces |
|---|---|---|
| `config` | One schema with defaults for every config key; resolves a key per call; also holds the reviewer registry (task-010). | The 7 `cfg()` wrappers (`hooks/worktree-create.sh`, `continue-checkpoint.sh`, `decision-stamp.sh`, `dispatch-brief.sh`, `kb-migrate.sh`, `kb-sync.sh`, `pr-size.sh`) and the seed's config key list (D15). `resolve-config.sh` stays bash. |
| `state` | One task-document and frontmatter parser plus the status transition table; writes task state into `state.json`. Readers only, no round-trip emitter. | The 33 frontmatter-reader definitions, most in `tick-delta.sh` (4), `write-snapshot.sh` (3), `reclaim-worktree.sh` (3), `validate-bundle.sh` (2) and `kb-apply.sh` (2). |
| `forge` | Every GitHub read: one aliased GraphQL query per tick, pages of 100, `truncated` failing closed (D22). | The `gh` reads in `pr-states.sh`, `review-rounds.sh` and `review-next.sh`. |
| `effects` | One port for git, claude, `gh` and the filesystem, with a replayable fake that records and replays calls for tests (D25). | None directly; every module's side effects go through it. |
| `planner` | Decides a tick's actions from `state.json` and forge facts; logs its plan per tick. | The planning logic in `tick-delta.sh` (1,474 lines). |
| `executor` | Carries out a plan. Has no promote action and never runs a merge (D27). | The model's reflect-a-merge step in `plugin/agents/project-manager.md`, which has no bash twin. |
| `render` | One render function for the Needs-you block, written to `AWAITING.json` as typed rows plus a pre-rendered `rendered` string (D19). | `needs-you-block.sh`, once `core.render` is `on`; until then it wraps it. |
| `metrics` | Computes the core's own figures: divergence counts, planner agreement. | None: `metrics.sh` and `METRICS.json` stay and read these figures (D33). |

## The seam with bash

- **Entry point.** `loopd tick` becomes the one entry point. It shells out to every bash script
  not yet ported. Until it exists, `tick-begin.sh`, `tick-end.sh` and `dispatch-pass.sh` stay
  the entry and the core is reached only through the shim.
- **Cached state.** `loopd export` (`plugin/core export`) writes `.loopd/.core/state.json`
  atomically in a self-ignoring directory, keyed by git `HEAD` plus a content hash of each dirty
  task document (a hash, not an mtime, so an edit inside the same second still moves the key). A
  changed key means a rebuild. It holds task state (task-005, D28) and never config (D14) or PR
  state (D6).
- **No long-lived server.** Every call is one process that exits. No daemon, no socket.
- **Lock and reaper kept.** The `O_EXCL` tick lock (`tick-lock.sh`, `set -o noclobber`) and
  the reaper (`tick-reap.sh`) stay bash. The reaper closes a dead tick's entry through
  `ledger-close.sh`, not `tick-delta.sh`, so the gate walk from `reply.sh` reaches no PR read.
- **Ledger.** The tick ledger moves to append-only JSONL. Migration of today's
  `.loopd/log/<YYYY-MM>.md` shards:
  1. Closed months stay as written. No converter rewrites them.
  2. From the cut-over month, the writer appends to `.loopd/log/<YYYY-MM>.jsonl`.
  3. `render` writes that month's `.md` from the JSONL, so every reader keeps reading `.md`.
  4. `tick-delta.sh ledger-target` points at the JSONL; a `close:` still joins its open
     line in whichever file holds it.
  5. The close writer is `ledger-close.sh` (`tick-delta.sh record --close` forwards to it). It
     is on the gated walk (`reply.sh` → `tick-reap.sh`), so it stays bash and calls no shim.

## Flags and the shadow contract

Each ported verb has a flag `core.<verb>`: `off`, `shadow` or `on`. Default `shadow`. A bash
shim reads it as `resolve-config.sh core <verb>`, never the core (D9). An unknown value reads
as `off` with one stderr line (D5).

| Value | What runs | Whose output wins |
|---|---|---|
| `off` | bash only | bash |
| `shadow` | bash, then the core detached | bash |
| `on` | the core only | the core |

**Shadow (Q3, D8):**

- The core runs detached after the bash returns, with a 2 s timeout.
- It is never on the caller's path. Bash stdout, stderr and exit code pass through untouched.
- Only read-only verbs are shadowed. `core.state` shadows as one detached batch per script run (D20).

**Divergence record (Q11, D7):** daily files `.loopd/.core-diff/<date>.jsonl` in a
self-ignoring directory, aged out whole by `prune-state.sh`.

- Per day and per verb: a run count and a divergence count, carried on a `run` line per run
  (`runs` and `div` so far that day; the last one is the count).
- Per divergence, a `div` line: the verb, the time, the input hash (argv, stdin and the files
  the core read), the script, the key or path, and both outputs, each truncated to 2 KB.
- A core that exits non-zero, or is killed at 2 s (exit 137), leaves an `error` line and no
  `run` line, so that day counts no run for it.
- The shim forwards no stdin: reading it would take a calling loop's input. The hash covers
  the empty stdin the core gets.

**The 14-day window** counts only days with at least one run for that verb. A day with no run
(flag `off`, no interpreter) does not count toward 14.

**The second bundle.** Each clone writes its own `.loopd/.core-diff/`; it is gitignored and
never pushed. The second bundle's data is read from `<that bundle>/.loopd/.core-diff/` on the
clone that runs it. Which bundle is the second: **UNKNOWN** — no tracked file names it. The
day-14 read (task-013) names it and reads it there.

## `core.config` (Q6, D10)

- It shadows at the `cfg()` wrappers through one bash shim. 4 of the 7 shadow.
  `decision-stamp.sh` and `continue-checkpoint.sh` wait for the one-release condition, because
  the gate scripts reach them (`continue-checkpoint.sh` through `build-awaiting.sh`).
  `pr-size.sh` stays bash because it is classed read-only and the shim is classed writing.
- The key list is `plugin/core/config.schema.json`: type, absent-means value and file per key.
  The seed is checked against it, and `docs/reference.md`'s table is generated from it.
- `resolve-config.sh` stays bash and off the core. 36 files call it, a `PreToolUse` hook among
  them, so no hot-path hook runs Python.
- SC1 counts the shim's callers once the bash `cfg()` definitions are deleted.

## `core.state` (task-005, D20)

- `plugin/core/state.py` parses a task document once: shape, head, body, the first value of each
  key, its continuation lines and its list items. The lifecycle table is data there too, and no
  core transition enters `ready`.
- Each ported reader keeps its name and its quirk in a bash adapter,
  `plugin/scripts/lib/state-adapters.sh`, over that parse. `lib/core-state.sh` captures each
  call's stdout, exit code and document (a file by its path) with shell builtins alone; at the
  script's exit one detached `core-shadow.sh batch` resolves the interpreter, parses every
  captured document still unchanged since its read once, runs the adapters and records one `run`
  line per batch. A changed document is left out, never counted as a divergence.
- The timing guard runs `question-sweep.sh`, a shadowed reader, 20 times off and 20 at shadow on
  `tests/fixtures/bundle/`, and the median may rise 15 percent of the off median at most
  (task-005 Q21: the seam's cost scales with the runner, so 25 ms absolute failed on slow
  runners at 9 to 12 percent); `tick-delta.sh` stays off
  shadow until task-016 (task-005 Q15).
- 11 of the 33 definitions shadow, in 8 scripts: `dispatch-brief.sh`, `do-not-repeat.sh`,
  `kb-apply.sh` (2), `ledger.sh`, `question-sweep.sh`, `reclaim-worktree.sh` (3),
  `session-handoff.sh` and `stall-counter.sh`. Excluded: `agent-usage.sh` `fmt()`, a formatter;
  the 18 in the 12 scripts the gate scripts reach; `deploy-mode.sh`, `kb-stale.sh` and
  `service-doc.sh`, classed read-only.
- `on` reads as `shadow` for `core.state` until the flip: the bash still answers.

## `core.reviewer` (task-010)

- `plugin/core/config.py` answers `resolve-reviewer.sh --configured`: the entry of the tracked
  `reviewers` key for one repo, from the file `config.schema.json` names for that key, on the
  same stdout and exit code (0 entry, 1 none, 2 unknown, 4 usage).
- It keeps the bash rules: keys match case-insensitively (ASCII only), two matches are exit 2,
  a null entry is absence, and only the matched entry is validated.
- Detection, its 24 h cache and the vendor table in `review-clearance.sh` stay bash. Without
  `--configured` and with no entry the core answers `qa` where CodeRabbit is off, else 1, never
  a detection.
- Only `tick-delta.sh` (one call per repo) and `metrics.sh` (one `--each` call for every due
  repo, each answered as `<repo>\t<exit>\t<line>`) shadow it.
- **CodeRabbit off (coderabbit-optional-reviewers task-002, its Q1).** The rule lives in the
  core alone: `coderabbitUntil` and a `reviewers` entry's `coderabbit`. When either is set,
  `resolve-reviewer.sh` — and so its four gate callers — asks the core directly, whatever
  `core.reviewer` says, before the detection cache, passing today as `--today` (`RESOLVE_REVIEWER_TODAY` overrides it). With neither set it never calls the
  core. Set with no Python 3.15 or newer, it exits 2 and `/loopd:welcome check` warns: a gate
  holds rather than silently ignoring the key.
- The seed ships `core.reviewer` as `off`. A bundle stamped before that has no entry, which
  reads `shadow`.

## The interpreter and the gate scripts

**Resolver exits (Q4, D9).**

| `loopd-python` exit | Meaning | Effect |
|---|---|---|
| 0 | interpreter found | the flag decides |
| 3 | no 3.15 or newer, the designed result on a stock macOS | bash only, silent, never a failure, nothing recorded |
| 2 | internal error | bash only; on a gate path it counts toward the kill criterion and resets the one-release condition |

- **Where a clone records it:** the shim appends `{"k":"resolver","exit":2,"gate":true|false,"script":"<caller>"}`
  to that day's `.loopd/.core-diff/<date>.jsonl` on that clone. The daily run counts prove the
  resolver ran.
- **Tests:** `tests/core.test.sh` skips with a named line locally when 3.15, pytest or mypy is
  missing, and fails in CI.

**The five gate scripts (Q5).** `promote.sh`, `answer.sh`, `add-task.sh`, `unblock.sh` and
`reply.sh` stay off the core **transitively** until the resolver has run with no exit 2 on every
clone for one release. `reply.sh` (loopd#732, re-sequencing 2026-12-08) calls `answer.sh`,
`promote.sh`, `commit-as.sh`, `fold-answers.sh`, `row-ids.sh`, `tick-reap.sh` and
`merge-line.sh`, so their callees are kept off too. That covers every callee they reach: `decision-stamp.sh`, `build-awaiting.sh`
(through `lib/rerender-awaiting.sh`), `validate-bundle.sh`, `write-snapshot.sh` and the rest.
A test walks the five scripts' callees and fails on any call into the shim, `loopd-python` or
`plugin/core`.

## Executor shadow (Q8, D16)

- Shadow is a dry run: the executor writes its planned writes to a JSONL and changes no file.
- Actual actions come from the tick's committed diff and `tick-outcome.sh` facts, never model prose.
- Agreement is per-tick equality per action category.
- The owner rules which misses are caused by judgment, on a weekly sample.

## Forge caching (Q9, D23)

- A per-tick cache in `.loopd/.forge/<tick-id>/` serves non-gate reads inside one tick only.
- Reads from a `GATE_FILES` path bypass it and read live at the PR head.
- A caller outside a tick has no tick id and reads live.
- Forge shadow compares on recorded fixtures only, never live (D24).
- `tick-delta.sh` is the one reader wired (Q4): it reads every PR of the tick in one
  `core-shim.sh … forge lines` call, whose bash half is `forge-pr.sh` (one request per PR, as
  before). `off` and `shadow` run that bash alone; `on` runs the core: one aliased query, one
  follow-up page past 100 threads or status contexts, and past that a `truncated` CAUSE that
  fails the read closed (D22).
- `forge-cache.sh drop` removes a PR's entry on the tick's own comment (`tick-delta.sh own`),
  push (`rebase-pr.sh`, step 4) and merge (`tick-merge-mark.sh`).
- Contract: `tests/forge.test.sh` and `tests/core/test_forge.py` on `tests/fixtures/forge/`.

## Render (Q10, D18)

- task-006 ships under a `core.render` flag in shadow.
- `needs-you-block.sh` stays the printer until `core.render` is `on`.
- `AWAITING.json` is written beside the snapshot's `awaiting_items`, which stays the pane's
  source until then.
- A failed validation or JSON write never blocks or changes `AWAITING.md`.
- `build-awaiting.sh` writes the file after `AWAITING.md`: the rows, the computed
  `all_at_once` and `rendered`, the block `needs-you-block.sh` printed for that page, marked
  `renderer: bash`. The merge-line read and the link rewrite happen at that write.
- Every core call sits in `awaiting-core.sh`, which `tick-end.sh record` starts detached. In
  shadow it validates the rows and records where the core's rendering differs; `on`, it
  replaces `rendered` with the core's and marks it `renderer: core`.
- `needs-you-block.sh` prints `rendered` only from a `renderer: core` file no older than
  `AWAITING.md`; `reply.sh` keeps reading `AWAITING.md`.
- The pane prints the file's block at every mode, whichever renderer wrote it: `shown`, the
  block `needs-you-block.sh` last printed when that is not `rendered` (a session's `--extra`
  items in, answered rows out), else `rendered`. It builds no row text of its own.
- An answer or grant row's key carries its `### Q<n>` block hash (`.row-ids/hashes`), so an
  edited block takes a new id and the old id resolves `stale`.
- The core rebuilds a do-row's hand-off sentence: a reply-token shape in the agent's text is
  dropped, and a bare `#N` links only to the one PR the task's `pr:` records under that number.

## Start budget

**200 ms of core start per tick**, on the caller's path. Shadow adds none, because it is
detached. The command that measures one start, run by task-003's timing test (median of 10):

```sh
"$(plugin/scripts/loopd-python)" -I -X pycache_prefix="${XDG_CACHE_HOME:-$HOME/.cache}/loopd/pycache" plugin/core --version
```

Today: no core exists. A bare `python3.15 -I -c pass` takes 0.01 s (`/usr/bin/time -p`, 6 runs, Python 3.15.2, macOS).

## Config versioning

- `instance.config.json` carries an integer `configVersion`. **Absent means 1.**
- The `config` schema declares the highest version it reads.
- Only a breaking change bumps it: a key renamed, removed, or given a new meaning. An added key
  never bumps it.
- A config newer than the core reads as `off` for every verb, with one stderr line, so bash
  keeps running.
- A bump ships with its mapping in `migrate-bundle.sh`, which fixes only what has one right answer.

## Out of scope

- **Windows.** The core targets macOS and Linux only, the platforms bash and CI already cover.
- A long-lived server, live forge shadow, and config in `state.json`.
- Any change to the promote and merge authorities except through the human-verb registry and
  the delegated yolo merge through `merge-permit.sh`.

## Kill criteria

Any one of these means keep bash. Read every command from the bundle root or a checkout of
`cbmono/loopd` at `origin/main`, as each row says.

| Criterion | Command | Today | Read when |
|---|---|---|---|
| A resolver failure on a gate path | `cat .loopd/.core-diff/*.jsonl \| jq -s '[.[] \| select(.k=="resolver" and .exit==2 and .gate)] \| length'` (bundle) | 0: no gate path calls the core | continuously, on every clone |
| Tick wall time rising after task-005 | the window median below with `c=4` (bundle), once per window | 316,406 ms over 160 full ticks, 2026-12-04 to 12-07, this clone | after the after-window closes |
| Tokens per full tick rising after task-005 | the window median below with `c=2` (bundle), once per window | 116,759 tokens, same rows | same |
| Planner agreement under 95 percent after 14 days, caused by judgment | `jq .headline.planner_agreement .loopd/METRICS.json` (bundle), the key task-009 adds through `metrics.sh` (D33) | UNKNOWN: no planner, no key | day 14 of planner shadow (task-013) |
| Bash plus Python lines under `plugin/` not falling | the line count below (checkout) | 50,967 lines in 175 files, 480 of them Python | after the per-verb `on`-flip and deletion follow-ups, not after task-009 (Q2) |
| The fix share of commits above 27 percent | `echo "$(git log --format=%s origin/main \| grep -cE '^fix') / $(git rev-list --count origin/main)"` (checkout), whole history (Q1) | 241 / 902, 26.7 percent (26.8 at `e3d22ef2`: 240 / 897) | at each task's merge |

The window median, `a` and `b` the window's first and last-plus-one UTC dates:

```sh
awk -F'\t' -v c=4 -v a=2026-12-04 -v b=2026-12-08 '$7=="full" && $5>=a && $5<b {print $c}' \
  .loopd/.tick-cost/ticks.tsv | sort -n \
  | awk '{v[NR]=$1} END {print (NR%2 ? v[(NR+1)/2] : (v[NR/2]+v[NR/2+1])/2), NR}'
```

The line count:

```sh
git ls-files plugin | while IFS= read -r f; do
  case $f in *.sh|*.py) ;; *) head -n1 "$f" | grep -qE '^#!.*(bash|sh|python)' || continue ;; esac
  cat "$f"
done | wc -l
```

**Tick windows (Q12, D17).** Compare 14-day medians before and after.

- **Before:** the 14 days ending at the last release without task-004.
- **After:** the 14 days opening at the release that ships task-005, cut at the next release
  if that comes sooner.
- Windows holding a prompt edit are excluded (task-011 Q10).
- **Guard:** the larger of 5 percent and the before window's day-to-day spread, which is
  (highest daily p50 − lowest daily p50) / window median.
- Today the ledger holds 4 days, not 14. Their spread: daily p50 291,570 to 333,864 ms (13.4
  percent) and 105,030 to 140,021 tokens (30.0 percent). The second bundle's figures: UNKNOWN.

**Success criteria read after the follow-ups (Q2):**

| | Command (checkout) | Today |
|---|---|---|
| SC1 | `git grep -nE '^\s*(function\s+)?cfg\s*\(\)' origin/main -- plugin \| wc -l` | 7 |
| SC2 | `git grep -nE '^\s*(function\s+)?[a-z_]*(fm\|frontmatter)[a-z_]*\s*\(\)' origin/main -- plugin \| wc -l` | 33 |
| SC8 | the window median with `c=2` (bundle) | 116,759 |

## Ownership

| Piece | Task |
|---|---|
| `loopd-python` and CI on 3.15 | task-001 (merged) |
| The flag reader and shadow runner (D2), the effects port and its replayable fake | task-003 |
| The gate-script callee-walk test | task-003, the first task with a core call path |
| Config schema; `loopd-python` into `GATE_FILES`, as the first task to reach it (Q13) | task-004 |
| State parser, readers only, no round-trip emitter; task state in `state.json` | task-005 |
| `AWAITING.json` and `core.render` | task-006 |
| Human-verb registry; the registry file into `GATE_FILES` | task-007 |
| Forge reads and the tick cache | task-008 |
| Planner and metrics | task-009 |
| Reviewer registry, its own task after task-004 | task-010 |
| Output style and display spikes | task-011 |
| Executor dry run | task-012 |
| Day-14 read; live read after task-005 | task-013; task-014 |
| `loopd tick`; the JSONL ledger migration | new draft tasks after task-009 (Q7) |
| One `on`-flip task and one bash-deletion task per verb | drafted when that verb's 14 days pass (Q2) |
