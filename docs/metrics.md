# METRICS.json — the schema

`plugin/scripts/metrics.sh <bundle-root>` writes `.loopd/METRICS.json`. It is the one place a
metric is computed: the `/pane` Metrics view and `metrics-report.sh` read this file and
compute nothing, and neither starts a run — tick step 8 and the session hook do (below). This
page is the contract they code against.

## When it is written

* **Switch:** the board's. Written only where `.loopd/SNAPSHOT.json` exists and `board` in the
  tracked `instance.config.json` is not `false`. There is no metrics switch of its own.
* **Refresh, two callers:** tick step 8's render half (`plugin/tick-steps/step-8-render.md`),
  right after `write-snapshot.sh`; and the session hook's worker, `refresh-state.sh`, at a
  session's Stop, SubagentStop and UserPromptSubmit. The worker starts one detached run when
  the file is absent, or when its `generated_at` is older than the newest full tick in the
  ledger — an `open:` and a `close:` line at one timestamp, the report's stale rule, one
  function (`tick_ledger_last_full`, in `plugin/scripts/lib/tick-ledger.sh`, over the current and
  previous month). So a fresh install fills within one session turn. An IDLE
  tick never runs it.
* **A pane Refresh asks for one run.** Refresh in the `/pane` Metrics view writes one
  plugin-store record per bundle, `loopd.metrics.refresh.<bundle root>` =
  `{ sessionId, at }`, `at` a whole-second UTC timestamp; the newest press wins, and no session
  id means no record. The worker reads only the `loopd_*.json` store files, takes the record
  whose root resolves (`pwd -P`) to its own, and starts one run — before the full-tick check,
  with the same flags — when `generated_at` is older than `at` and `.loopd/.metrics-run/served`
  does not already hold it. It writes `at` to `served` before the run, so a request is served
  once: a failed or future-dated one is not retried on every turn, and one is done once
  `generated_at` is not older than `at` (an overtaken or same-second request included). A failed
  request run writes `exit <n> request <at>` to `failed`. A held lock starts nothing; the next
  look serves it.
* **The status line serves an idle session.** `status-line.sh` starts the worker when
  `METRICS.json` exists, no lock is held and a `loopd_*.json` store file is newer (`-nt`, no
  `jq`) than `served`, which the worker touches on every look — so a press is served within one
  status-line interval, and any other store write starts the worker at most once. Never
  against `METRICS.json`'s mtime: a run ends by replacing it, so a press made during the run
  would look served.
* **The hook's run reads no PR**, a Refresh run included. It sets `METRICS_GH_MAX_PRS=0`: every other figure is
  recomputed, and the `gh` figures of a PR still due a read are the previous file's, marked
  `"stale": true`, until the next full tick reads it (with no previous file, the cache's).
* **One run at a time.** Every run holds `.loopd/.metrics-run/lock`, a directory, so the
  hook's run and step 8's never overlap. A run that finds it held waits `METRICS_LOCK_WAIT`
  seconds (**30** when unset; the hook's run waits 0), then exits 2 and keeps the previous
  file. A lock older than 10 minutes is taken over. `.loopd/.metrics-run/` ignores itself
  (a `*` `.gitignore`), and a symlink in its place is refused.
* **Bounded.** The worker kills a run still going after `REFRESH_STATE_METRICS_MAX` seconds
  (**600** when unset) and marks it failed.
* **One attempt per full tick.** Before it starts a run the worker writes the tick's
  timestamp to `.metrics-run/attempt` (`none` for a ledger with no full tick, or no ledger),
  and it starts no second run for that value, whether the first exited 0 or not — so a run
  that leaves the file stale, a tick stamped ahead of this machine's clock included, is not
  restarted on every turn. A non-zero exit also writes `.metrics-run/failed`,
  `exit <n> close <tick>`, which the next written file removes. Deleting `METRICS.json`
  alone therefore waits for the next full tick; delete `.loopd/.metrics-run/` with it and the
  next session turn recomputes.
* **What a reader shows before the file exists.** The pane: `metrics OFF` only where
  `SNAPSHOT.json` is absent or `board` is `false`; `computing…` while the lock is under 10
  minutes old; `metrics not computed — last run failed (exit <n>)` after a failed hook run;
  otherwise `metrics not computed yet` (`plugin/hooks/MODS.md`). After a Refresh, with or
  without the file: `refresh requested — the next session turn computes it` until `served`
  holds the request, then `computing…` until a file at least as new lands, or the failed
  request run's exit code. The report: "The report"
  below.
* **Atomic:** written to a temp file under `.loopd/` and moved into place. Any failure (no
  `jq`, an unreadable task document, a config or usage store that does not parse, a failed
  `agent-usage.sh series`) prints a `metrics:` error, exits
  2 and leaves the previous file untouched.
* **Derived:** gitignored and recomputed from scratch on every run, so a deleted file is
  rebuilt by the next one.
* **Closed projects, from git history.** `/loopd:close-project` removes a project's folder,
  so its task docs leave `projects/*/tasks/`. `lib/closed-tasks.sh` finds each closing
  commit — one that deletes `projects/<slug>/project.md`, no SHA in the ledger needed — and
  copies the task docs that commit deleted from its parent. Keyed `<slug>/<task id>`: the
  newest removal wins, and a task doc in the tree, a `retain: true` project's included, wins
  over every copy, so no task counts twice. Cost: one `git log` and one `git cat-file
  --batch` a run, over the newest `CLOSED_TASKS_MAX` closing commits (**200** when unset).
  The copies count in the file-sourced figures over finished work — `time` but
  `pr_open_to_merge_hours`, `tokens`, `kb_efficiency`, `periods`, `owner_response.answers` —
  and in `delegation` (`agent-usage.sh series` reads the same copies). They never count in a
  live count (`blocked_by_cause`, a project's `live` state) or in a `gh` read: the `gh`
  figures — `self_merge`, `quality`, `time.pr_open_to_merge_hours` and
  `owner_response.ready_pr_to_merge_hours` — cover live projects' PRs only. Outside a git work tree or in a
  shallow clone, the closed-project figures are unknown and the tree alone is read.
* **`gh`, cached:** only the PRs task documents name (`pr:` and `* TOTAL` lines) are read, one
  `gh pr view` each (its `statusCheckRollup`, `comments` and `headRefOid` feed the waits
  below) plus `pr-quality.sh --pr` and `review-rounds.sh --for coderabbit` once
  merged. Each lands in `.loopd/.pr-cache/<owner>__<repo>__<n>.json` (gitignored, ignores
  itself), keyed by repo plus PR number and **frozen** once the PR is merged or closed and a
  successful read has written `checks_read: true`, so a run whose named PRs are all closed
  makes no `gh` call. A merged PR with a check still running is not marked until it ends, or
  a day after the merge. An entry from before the marker is re-read once, after never-read
  and open PRs: a 404 or a repo that no longer resolves marks it, any other failure counts
  against it (`thaw_failed`) while another read in the run succeeds, and three mark it. An open PR is re-read every run.
  A PR the host answers with a 404 is cached as `MISSING` and never retried. An entry no
  task names is deleted. At most `METRICS_GH_MAX_PRS` (**20** when unset) PRs are read per
  run, least recently read first, so a deferred PR gets the next run's turn; until read it
  counts in `quality.prs_named`, not `prs_read`. `0` reads none, and counts as a failed read
  (next bullet) when a PR was due.
* **Offline:** a failed `gh` read (no `gh`, offline, rate-limited) still exits 0. The `gh`
  figures are the previous file's, each marked `"stale": true`. With no previous file they
  come from the cache, also marked stale.
* **Tick cost:** `tick-reap.sh` appends one row per reaped tick to
  `.loopd/.tick-cost/ticks.tsv` (gitignored, ignores itself): tick id, tokens, tools, ms,
  reap time, `wanted` (the extra fires counted into that tick), `idle` or `full`, and — for a tick `dispatch-pass.sh` spawned — why: the lock's `check: rc=<n> · <check's first line>` (`-` when the lock has none, so a reaped row always has column 8), then `session-usage.sh --detail`'s breakdown from the tick's own transcript (column 9; cache reads are there, never in column 2, which counts children too when the usage store answers), then `version=<plugin.json version>` as the last field (`unknown` when unreadable; a row written before it has none and `tick_cost_version` in `lib/tick-cost.sh` reads it as `unknown`), `unknown` on `usage UNKNOWN` and never 0, the newest 4,320 rows kept. The
  file is per clone, so another clone's ticks are never in it.

## Markers a reader draws

| In the JSON | Means | Draw |
|---|---|---|
| a number | computed from a file record | the number |
| `null` | unknown: the record exists but nothing in it measured this | `?` |
| `{"source": "none"}` in place of a figure, or as a family's `source` | no record holds this yet | `—` |
| `"stale": true` on a family | the previous figure was kept because a read failed | the figure, marked stale |

A `null` is never a zero, and a zero is never a guess. Every family carries `"stale"`. Only
the `gh` figures ever set it `true`: `self_merge`, `quality`,
`time.pr_open_to_merge_hours` and `owner_response.ready_pr_to_merge_hours`, each carrying
its own, and the per-task `wait_ci_hours`, `wait_review_hours`, `wait_merge_hours` and
`other_hours`, kept from the previous file with the project's `waiting.stale` set. A stale `headline.self_merge_rate` ends in ` (stale)`.

## Top level

| Key | Value |
|---|---|
| `schema_version` | `8` (task-006 added `pane`, task-011 the medians and `closed_projects`, task-013 `tokens.merged_prs.reflected_prs` and the per reflected PR rows, 6 `dropped_records`, 7 `late_concern_tasks`, 8 the waits by cause). Bumped only when a key is added, in `metrics.sh`, the pane's `METRICS_VERSION` and `metrics-report.sh`'s together (`tests/metrics-version.test.sh`) |
| `generated_at` | UTC, `YYYY-MM-DDTHH:MM:SSZ` (`METRICS_NOW` pins it for tests) |
| `dropped_records` | an integer: input records with no key (a ledger `Project added`/`closed` heading that names no slug) left out of every keyed map rather than aborting the run. JSON only; the pane and `/loopd:metrics` do not show it |
| `late_concern_tasks` | an integer: tasks, live and from history, with an open `advisor:` entry after a `* DISPATCH` line, or an answered one stamped after their first — a build paused or redone by a critique concern that landed after dispatch. JSON only |
| `headline` | five ready-formatted strings, below |
| `pane` | the `/pane` Metrics view's figures, ready to draw, below |
| `delegation`, `time`, `tokens`, `idle_tick_spend`, `blocked_by_cause`, `owner_response`, `self_merge`, `quality`, `kb_efficiency` | one object per family |
| `closed_projects` | what the git-history read found: `closing_commits` and `tasks` read, `capped` past `CLOSED_TASKS_MAX`, and `unknown` naming why none were read (`not a git work tree`, `shallow clone`), when those three are `null` |
| `tasks` | per-task objects keyed `<project-slug>/<task-id>` (a bare task id repeats across projects) |
| `projects` | per-project objects keyed by project slug, closed projects included |
| `periods` | monthly buckets keyed `YYYY-MM` |

`headline` holds `delegation_share`, `tokens_per_merged_pr`, `idle_tick_spend`,
`top_block_cause` and `self_merge_rate`. Each value is a string a renderer prints as it
stands: `?` is unknown and `—` is no source.

`pane` is an ordered list of groups, `{label, rows: [{label, value, stale?}]}`: at most 38
rows in 11 groups, built after the stale swap, every `value` a ready string. A row whose family (or
figure) is `source: none` is `—`, a `null` figure `?`, never `0`; a row of a stale family
carries `"stale": true`. The groups: Work vs oversight (below), Time (mean / median) (draft, queued, in flight, PR to merge, live — each
`mean / median`, e.g. `1.7h / 0.9h`), Tokens (per merged PR, fix
rounds per PR), Idle ticks (share of ticks, measured spend), Owner response (answers given),
Self-merge (rate), Quality (review findings per PR, merged in one round), Blocked now (owner,
merge gate, stalled agent), KB efficiency, estimate (tasks cited / not, mean tokens cited /
not), Projects (live, closed, mean days open) and This month / last (merged PRs, tick
tokens, as `this / last`, a month with no `periods` bucket `—`). Working vs waiting and ready
PR to owner merge stay in the report.

**Work vs oversight** splits `delegation`'s tokens into role-agent work and PM ticks, every
tick counting as oversight. Its rows, each with its population:

| Row | Value |
|---|---|
| Work share (tokens) | `delegation.share_role_agents` |
| Work / oversight | `role_agent_tokens / supervision_tokens` |
| Oversight / reflected PR | `tokens.supervision` ÷ `tokens.merged_prs.reflected_prs`, every PR on a `* TOTAL` line, its usage measured or `UNKNOWN`; a done task with no TOTAL line is outside it. The numerator sums measured ticks only, so it reads low by the share `Ticks measured` leaves out; no reflected PR is `?` |
| Per tick, working / idle | tick-cost tokens ÷ measured ticks: working over ticks with an `open:` id, idle over idle ticks with an id; none measured is `?` |
| Ticks per reflected PR | `tokens.supervision_ticks` ÷ `tokens.merged_prs.reflected_prs`, the same PRs |
| Role `<name>`, Model `<name>` | `delegation.by_role` and `by_model` tokens, the top 3 each by tokens (ties by name), the rest summed into one `other` row; a label is cut at 24 columns |
| Ticks measured | `supervision_ticks_measured` of `supervision_ticks`, the ledger ticks |
| Dispatches measured | `dispatches_measured` of `dispatches`, summed over `periods` |
| Note | `ticks count as oversight`, always the group's last row |

## Families

* **`delegation`.** The unit is **tokens**: fresh input + cache writes + output, the sum
  `agent-usage.sh` records. `role_agent_tokens` and `supervision_tokens` are
  `agent-usage.sh series`'s dispatch and tick figures. `share_role_agents` is
  role/(role+supervision), with `by_role` and `by_model` coming from the `* DISPATCH`
  lines. `main_session` is the machine's usage store labelled
  `unattributed (machine-wide)`. Its records carry no bundle key, so it is never summed into
  this bundle's figures.
* **`time`.** All values are hours. Per task, `draft_hours` runs from `timestamp:` to
  `promoted`, `queued_hours` from `promoted` to the first `* DISPATCH`, and
  `in_flight_hours` from that dispatch to `* TOTAL`, the reflect after the merge.
  **Working vs waiting:** `working_hours` is the sum of the measured `ms=` on the task's
  dispatch lines, and it is unknown if any dispatch is `usage UNKNOWN`. `waiting_hours` is
  `timestamp:` → `* TOTAL` minus working. Draft, queued and in flight carry a mean
  (`mean_*_hours`) and a median (`median_*_hours`); a median of an even count is the mean of
  the middle two, and of none `null`. `pr_open_to_merge_hours` (`source: gh`) is the
  `mean_hours` and `median_hours` of `createdAt` → `mergedAt` over the merged PRs read —
  **live only**: a closed project's PRs are never read, so its tasks are not in it. Per project, `open_days` runs
  from the ledger's `Project added` heading to its `Project closed` heading. A heading's slug
  is the first of a leading backticked token, a `/projects/<slug>/` path, a trailing `(slug)`,
  the first word and a backticked token in a note that names a project folder, live or in git
  history; failing that, a leading backticked token, else the first word, else the path, else
  the `(slug)`. A heading with none is counted in `dropped_records`.

  **Waiting by cause**, in hours to two decimals, every interval floored at 0, `null` when
  its start or end was not recorded, never 0:

  | Per task | From | To |
  |---|---|---|
  | `wait_dependency_hours` | `promoted` | the earlier of the first `* DISPATCH` and the last `depends_on` entry's `* TOTAL`; 0 when every entry's TOTAL precedes `promoted` or none is listed. Entries are read by `lib/dep-list.awk` and resolve through `lib/dep-resolve.awk` over tree and history tasks; one unresolvable, cancelled or with no TOTAL makes it `null` |
  | `wait_ci_hours` (`gh`) | the head commit's `committedDate` | green: the latest `completedAt` (a `StatusContext`'s `startedAt`) at or before `mergedAt`, over **all checks but a reviewer's** (each `review-clearance.sh --match-check` answers 0 for), required or not; a check that ended after `mergedAt`, failed or not, is left out. A re-run moves the end. A check still running, no checks, or a failure with no later success makes this, review and merge `null` |
  | `wait_review_hours` (`gh`) | green | `reviewed_at`: the latest review by a login other than the PR author, or comment with an `okf-verdict` trailer, at or before `mergedAt`, at any head. Before the head commit: 0. None: `null` |
  | `wait_merge_hours` (`gh`) | the later of green and `reviewed_at` (green alone when review is 0 or `null`) | `mergedAt` |
  | `other_hours` (`gh`) | `createdAt` | `mergedAt`, minus the three waits: draft build plus fix rounds, as every PR opens as a draft |

  A task with several PRs sums each `gh` wait over its unique merged PRs by
  `<owner>/<repo>#<n>`, skips closed-unmerged ones, and is `null` when any merged PR's is
  `null` or a named PR is unread. The `gh` waits are **live only**, as
  `pr_open_to_merge_hours` is.
* **`tokens`.** `supervision` is the ledger ticks' usage and `role_agents` is the dispatches'
  usage, both from `series`. `merged_prs` comes from the `* TOTAL` lines alone: `per_pr` is
  the measured TOTAL tokens divided by the PRs those lines name (`prs`); `reflected_prs` counts
  the PRs on every TOTAL line, measured or not, the same sum `projects` and `periods` give. A
  closed project's tasks come from the history walk, so a `capped` or unread
  `closed_projects` leaves its PRs out of `reflected_prs` while the ledger keeps its ticks. `fix_rounds` counts
  `rounds` past the first. `pm_ticks` (`source: tick-cost`) is the PM ticks' **own** usage:
  the ledger's `open:` and idle tick ids joined to the tick-cost rows. `ticks` joined,
  `measured`, `unknown` (a row saying `unknown`), `tokens` over the measured ones, and
  `ticks_without_row`: this clone's ledger ticks with no row (before the writer, or a lock
  freed without `tick-reap.sh`). This clone is `ownerGithubUser`, else the logins of its
  joined ticks; with neither it is `null`. Another login's ticks are excluded.
* **`idle_tick_spend`.** Covers the ledger's `idle` lines and the idle passes `dispatch-pass.sh` records only in
  `ticks.tsv` (column 7 `idle`, tokens 0, an id no ledger idle line names), as `tick-phases.sh` counts them. `tokens_measured` sums only the
  idle ticks measured: a tick-cost row's tokens first, else the idle line's usage.
  `unmeasured_share` is the share with neither, and those ticks are unknown, never zero.
  `tick_cost` is the idle ticks' tick-cost join alone, shaped as `pm_ticks`.
* **`blocked_by_cause`.** These are counts now, not hours (`hours` is `source: none`).
  `top` names the largest computed cause. A cause with no source is `null` (unknown):

  | Cause | Source |
  |---|---|
  | `owner` | live tasks with an open question or `status: blocked` |
  | `merge_gate` | `.loopd/.merge-holds/` marks for a PR a live task's `pr:` names |
  | `stalled_agent` | live tasks with `stall_count > 0` |
  | `classifier_block` | no source today: a denied command never runs, so nothing records it |
  | `usage_limit` | no source today: the stop ends the tick; a close line may say so in prose only |
  | `ci_flake` | no source today: nothing tells a flaky red from a real one |
* **`owner_response`.** `answers` counts the `answered_questions` entries stamped
  `by <login>`. `ready_pr_to_merge_hours` (`source: gh`) is the mean over PRs the owner
  merged of ready → `mergedAt`, ready being the PR's last activity before the merge: the
  latest of `createdAt`, its last commit and its last review. `needs_you_to_action_hours`
  reads `source: none`.
* **`self_merge`** (`source: gh+ledger`). Over the merged PRs read: `loop` counts those a
  ledger close line names as `merged <owner>/<repo>#<n> under yolo` (or `<repo>#<n>`, counted
  only when no other named PR shares that repo name and number), `owner` the rest, `rate` is
  loop/merged. `not_self_merged` maps each owner merge (`<owner>/<repo>#<n>`) to a reason
  and `reasons` counts them: `gated` (its project's `autonomy:` is not `yolo`),
  `criteria` (its body has a `✗` row), else `unknown`. `gh` cannot tell the loop's merge
  from the owner's — both run under the clone's login — hence the ledger.
* **`quality`** (`source: gh`). Over merged PRs with a cached `pr-quality.sh` row and
  `review-rounds.sh --for coderabbit` count: `cr_findings` (CodeRabbit inline comments,
  per PR it reviewed), `fix_rounds` (CodeRabbit rounds past the first, per PR),
  `first_round_merge_share` (merged after at most one round) and `x_rows_per_pr`.
  `prs_named` and `prs_read` show the cache's coverage. Not split by role or model tier.
* **`kb_efficiency`.** Always `"label": "estimate"`, never measured time saved.
  `citation_files` is the count of `.loopd/citations/` files read, and `pr_records` counts
  the per-PR merge records among them. `cited` and `not_cited` compare reflected tasks on
  tokens, rounds and in-flight hours. A task counts as cited when its `<task-id>.result` or a
  `<repo>-pr-<n>` record of its PRs keeps a citation. `.loopd/citations/` is partly untracked,
  so two clones can differ.

## Per task, per project, per period

* `tasks.<slug>/<id>` holds:
  * stamps: `project`, `from` (`tree`, or `history` for a closed project's), `status`, `created`, `promoted`, `first_dispatch`, `reflected`;
  * dispatches and usage: `dispatches`, `dispatches_measured`, `tokens`, `tokens_from`
    (`total` or `dispatch`);
  * rounds and PRs: `rounds`, `fix_rounds`, `merged_prs`;
  * the time figures above, the four waits and `other_hours`, plus `pr_opened` and `pr_merged`: the earliest `createdAt`
    and latest `mergedAt` of its PRs read through `gh` (`null` when none);
  * `stall_count`, `open_questions` and `cited` (`null` when no citation record names the
    task).
* `projects.<slug>` holds `state` (`live` or `closed`), `added`, `closed`, `open_days`,
  `tasks`, `tasks_reflected`, `dispatches`, `tokens`, `merged_prs` and `waiting`:
  `dependency`, `ci`, `review`, `merge` and `other`, each `{tasks, mean_hours,
  median_hours}` over its measured tasks; `largest`, the wait with the highest mean (`none`
  when it is 0, `null` with none measured, never `other`); and `stale`. A closed project
  whose folder was removed keeps its ledger dates, and its task figures come from git history
  (above); one known only from history is `closed`.
* `periods.<YYYY-MM>` holds:
  * `series`'s `ticks`, `ticks_measured`, `tick_tokens`, `dispatches`,
    `dispatches_measured` and `dispatch_tokens`;
  * `idle_ticks`, `idle_measured`, `merged_prs` (by TOTAL month), `answers` and
    `citations`.

  Buckets are calendar months only. A `--since` filter selects months. A short trend needs
  three months.

**No backfill.** A metric logged for the first time starts empty, so its trend and
`--since` start empty too. Nothing reconstructs it from history.

## Windowed read

`metrics.sh --window <from> <to> <bundle-root>` reads `.loopd/METRICS.json`, writes nothing, takes no lock. It prints `tokens.merged_prs.per_pr`'s
figure for the tasks whose `reflected` is in `[from, to)` (dates as `YYYY-MM-DD[THH:MM[:SS]Z]`):
one `window` line with `reflected=`, `unmeasured=` (no `total` tokens, left out), `tasks=`,
`merged_prs=`, `tokens=`, `tokens_per_merged_pr=` (`-` with no merged PR), `fix_rounds=` and
the file's `generated_at=`, then one `project <slug>` line per project, most tokens first. No
`METRICS.json` is exit 2; run `metrics.sh <bundle-root>` first. Ticks.tsv tokens per window-day
are `tick-phases.sh --window`'s `spend` line.

## The report

`/loopd:metrics` runs `plugin/scripts/metrics-report.sh` from the bundle root and relays its
markdown. The script reads `METRICS.json`, `instance.config.json`, the ledger and the
session hook's `attempt` and `failed` files under `.loopd/.metrics-run/`. It calls no
`gh` or `git`, writes nothing and recomputes nothing. It needs `jq`, never `python3`.

* **Off.** `board: false` prints that metrics are off and names the `board` switch; so does
  no `METRICS.json` with no `SNAPSHOT.json`. Exit 0. A `METRICS.json` left behind after the
  snapshot was removed is still reported, as the pane still draws it: nothing rewrites it
  until the snapshot is back.
* **Not computed.** The board on and no `METRICS.json`. Before the hook has run for the
  newest full tick: the next session turn computes them. After it has: that run was already
  made, or failed with its exit code, and the next full tick computes them. Exit 0.
* **Stale.** The report compares `generated_at` (UTC) with the newest full tick in the ledger:
  an `open:` and a `close:` line at one timestamp. An IDLE line and a reaped tick's close have
  no pair, so they are not a refresh. A close line pulled from another clone counts. Older ⇒
  one line saying the next session turn recomputes them and that PR figures refresh on the
  next tick that changes something; or, once the hook has run for that tick, that the
  recompute was already made, or failed with its exit code, and is not retried on a session
  turn. There is no refresh verb.
* **Named errors.** Without `jq`, or outside a bundle root: exit 2. An empty, truncated,
  non-object or wrong-`schema_version` file: exit 4.
* **Flags.** Invalid input exits 3.
  * `--project <slug>` narrows the project and task tables. A slug not in `projects` exits 3;
    a closed project whose folder was removed is still there. Months stay bundle-wide.
  * `--since <YYYY-MM|YYYY-MM-DD>` (UTC) keeps the months from that one on, and the tasks
    created in them. A day selects its month. A future month prints empty tables.
  * The families and the suggestions are bundle-wide, all time, and ignore both flags.
* **Waiting by project.** One `## Waiting by project` table, one row per project, cells
  `mean / median (n)`, `?` where none is measured, and the longest wait named.
* **Size.** At most 25 projects, 25 tasks (newest first), 24 months and 10 roles. Each
  table names what it cut. Data strings are stripped of control characters and `|`, then
  cut at 40–60 characters.
* **Markers.** `—  source: none` and `? unknown` print as named, never as 0. A family with
  `stale: true` carries `(stale)`. A trend shows the last three months and is omitted until
  three exist. The no-backfill line always prints.

### Suggested changes

A rule fires when its figure is a number past the threshold. A `null` or `source: none`
figure never fires. At most three print. Fewer fire ⇒ fewer print; none ⇒ one line saying
so.

| # | Metric | Fires when | Suggests |
|---|---|---|---|
| 1 | `idle_tick_spend.idle_share` | ≥ 0.5 | a longer `/loopd:dispatch` gap |
| 2 | `delegation.share_role_agents` | < 0.5 | moving work from supervision to role agents |
| 3 | `tokens.merged_prs.fix_rounds_per_pr` | ≥ 1 | tighter criteria before promoting |
| 4 | `blocked_by_cause.causes.owner.tasks` | ≥ 3 | clearing the queue with `/loopd:answer` |
| 5 | `blocked_by_cause.causes.stalled_agent.tasks` | ≥ 2 | looking at stalled tasks first |
| 6 | `time.mean_queued_hours` | ≥ 24 | dispatching sooner after promotion |
| 7 | `kb_efficiency` not-cited ÷ cited mean rounds, both groups ≥ 3 tasks | ≥ 1.25 | citing Findings in more briefs (an estimate) |

**Ranking.** Rules rank by how far past the threshold they are: value ÷ threshold, or
threshold ÷ value for rule 2. The lower rule number wins a tie.
