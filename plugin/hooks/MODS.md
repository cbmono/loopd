# The mods — usage, pane, signal

A [mod](https://code.claude.com/docs/en/plugins/mods/overview) is a hooks module Claude Code
runs **inside** every session that loads the plugin. loopd ships three in one module,
`hooks/register.ts`, registered by `hooks/hooks.json` beside the shell hooks. Each is **one
switch in `/config`** (the plugin's `userConfig`, read off `register`'s `options` and from
nowhere else — not a file, not the environment), default **on**; turn one off and it registers
no hook at all, with **no other edits** anywhere. Off is the behaviour core had before the mod
existed, never an error.

| Switch | Default | On | Off |
|---|---|---|---|
| `usage` | on | records what the session spent in the plugin store after every turn | `session-usage.sh` reads the transcript, as before |
| `pane` | on | `/pane` draws this bundle's board, or an inbox, in a pane beside the transcript | the three core renderers are all there is |
| `paneMode` | `operator` | `operator` draws the board from the snapshot; `simple` draws an inbox from the task documents | — |
| `signal` | on | a role agent's session tells the project-manager's session its turn is over, the moment it is | step 4 reads every session exactly as before |

Until 2026-10-28 these were three companion plugins — `loopd-mod-usage`, `loopd-mod-pane`,
`loopd-mod-signal`; `MIGRATION.md` at the repo root says how to uninstall those.

## usage — what the session spent

After every turn it writes one record to the plugin store, keyed by the session:

| Key | Value |
|---|---|
| `loopd.usage.<session id>` | `{ input, output, cacheRead, cacheWrite, requests, turns, ms, model, tools: { <tool name>: <calls> }, toolErrors }` — tokens from each request's usage (`turn.step`), or the turn's totals when a turn's requests carried none; `ms` is the sum of `durationMs` over turns; `toolErrors` counts tool results with `isError` |
| `loopd.usage.<session id>.ended` | `true`, written at `session.end` |

Core's `plugin/scripts/session-usage.sh <session-id>` reads that record **first** and prints the
same `usage tokens=N tools=N ms=N cached=N errors=N by=Name:N,…` line it prints from a
transcript (`tokens` = input + cacheWrite + output; `cached` = cacheRead; `tools` = the sum
over names; `errors` = toolErrors; `by` = the top five names by count, then name). No
record, two records, a corrupt store file, a non-number anywhere or a tool name outside the
line's grammar, and it reads the transcript exactly as before. The one visible thing: in an
interactive session, one dim `● loopd:` line at start saying it is recording. A `claude -p`
or `claude --bg` session gets no line. No store write without a session id — an
unattributable number is worse than none.

## pane — the board in a pane

`/pane` opens a pane drawing this bundle's board beside the transcript (or above the prompt
in a narrow terminal); `/pane` while it is open, or `/pane close`, closes it the way its `×`
does. `paneMode` decides what it draws:

| `paneMode` | Draws | Reads |
|---|---|---|
| `operator` (default) | a `Projects` \| `Metrics` switch over the board below or the Metrics view, with Answer Questions, Refresh and Close Pane | the snapshot, its numbers from `counts.json`, and `org` and the stamped version for its header; `METRICS.json`, its run lock and failure marker while the Metrics view is shown |
| `simple` | an inbox — questions, stuck tasks, progress — and a form to start a project; nothing else | the task documents and the form |

`paneMode` is **free text** in `/config`: the manifest declares no `options` list, because
Claude Code 2.1.109 refuses to install a plugin whose `userConfig` carries one ("Unrecognized
key"). So `simple` is read in any case and with surrounding spaces, and **any other value** — a
typo, an empty field — draws `operator`, never an error. `tests/mods.test.sh` keeps every
`userConfig` field to `type`, `title`, `description`, `default`, `sensitive` and `required`.

### operator mode

The **fourth renderer** over the one board contract, `plugin/scripts/write-snapshot.sh` →
`.loopd/SNAPSHOT.json` (`docs/conventions.md` §11 in `cbmono/loopd`). It reads the snapshot
and `.loopd/counts.json`, plus `org` and the stamped version for its header, `.loopd/METRICS.json`
for the Metrics view (below), and never the rest of the bundle, so the snapshot
writer's field allowlist holds here without being re-implemented: nothing this pane shows
is anything those files do not already carry. Its numbers — in progress, in review, sessions by state, need you — come from
`.loopd/counts.json`, which `status-line.sh` writes on every redraw through `counts.sh`, the
one definition, and `hooks/refresh-state.sh` has rewritten after every turn of a session on the
bundle (below); the pane computes none of them, so it agrees with the bar — except where another
owner's task is placed in IN PROGRESS or IN REVIEW: that heading counts only the rows it lists.

| Section | From |
|---|---|
| switch | the pane's first row, in both views: `Projects` and `Metrics`, two plain buttons with no hotkey, the active one led by a peach `▸` and drawn bold peach, the other grey — `▸ Projects    Metrics`, `  Projects  ▸ Metrics`, so neither label moves. `Projects` is the view on every open; pressing the active one does nothing. A blank line under it. The Metrics view is the section below |
| header | the welcome banner's mark (`LOGO_ROWS`, kept once in `register.ts` and read by `session-banner.sh`; pink `#ff7ac2` gate and `◀━`, blue `#5ea2ff` tube); beside row 2 `loopd v<version> · <group> · org: <org>`, the version being counts.json's `plugin_version` (the plugin whose status line wrote the file) when present, else the stamped version; a part it cannot read is left out (neither version ⇒ `loopd`), the group and org are what the width cuts with `…` (dropped whole when under two of their characters would show); beside row 3 a rule to the edge. Under the mark one line, the age at its right (the need-you count is NEEDS YOU's, not the header's): counts.json's `written_at` when the file parses and that is a valid timestamp (the bar rewrites it on every redraw, so it is live), else the snapshot's `generated_at`, which an idle tick leaves old: `just now`, `N min ago`, `N h ago` under 48 h, then `N d ago`; `age unknown` when it is unparseable or in the future. With counts.json absent or unparseable the layout stays, every number from it is `?`, and the info line under the buttons reads `counts unavailable — run /loopd:init` |
| PROJECTS (N) | one line per project, by folder `slug` (never `title`), a blank line between projects; pressing a name copies its slug: `●` active, `○` paused; `✓ … done` in green for a project with `closable` — every task terminal, `awaiting_close` from an older snapshot without it (its close is a NEEDS YOU row once `closeAfterDays` pass — 5 when absent, `0` = at once — not counted here); `✓ … closed` in grey for `status: done` (only a retained folder is in the snapshot). `N need you` counts its `awaiting_items` other than `close`, a run of decisions once (an older snapshot: its tasks' AWAITING verbs), only when N > 0. On your own projects that are not closed, `running` in green after any such count (`N need you · running`) while any of the project's keys in counts.json `task_sessions` is `working` — never for the PM tick, which has no key there, and never when `task_sessions` is absent. Needs-you first, then active, paused, done, snapshot order within each. Under each active project a 10-cell bar and `done/total` off its tasks' `status` (`cancelled` not counted; none, no bar), and `phase_progress` only when it has phases. **Other owners**: a project whose snapshot `mine` is `false` (write-snapshot.sh's `task-owner.sh` verdict — the board's resolution, project `owner:` → tracked `defaultOwner` → unowned is mine; an owner with no `ownerGithubUser` here is not) follows your own after one blank line, one grey line each, no bar: `@<owner>` (only when `owner` is a GitHub login) and `done/total`, `paused` or `done` at the right. `status: done` projects stay last, whoever owns them; no `mine` key is yours |
| IN PROGRESS (N) | N is counts.json's `in_progress` less the tasks its `task_owner` names, the number the status line prints as `N in progress`: one source, `counts.sh`, and one owner rule; `(0)` drawn; a blank line, then `W working · I idle · D dead` from its `sessions`, the bar's three numbers, the dispatch tick named apart off `sessions.tick_working` (the working session `.loopd/.tick-lock` records): `1 working (tick)` when it is the only one, `2 working (1 tick)` beside role sessions. One row per task counts.json's `task_status` names `in-progress` (the task documents, as the count is — never the snapshot's `status`, which a tick writes; with no `task_status`, the snapshot's): `assignee` (a **role**, never a person), `title`, and its session word from `task_sessions` — `working`, `idle`, `dead`, or `—` when none is recorded; a task the snapshot lacks is `<slug> · <task id>`, no role; a task counts.json's `task_owner` names is another owner's (`counts.sh` applies `task-owner.sh`'s four steps: task `owner:`, project `owner:`, tracked `defaultOwner`, else yours; the snapshot's project `mine` only under a counts.json written before `task_owner`) and is not listed and leaves N: after the rows, one grey line `+<n> by @<owner>` per owner, the remainder the status line prints as `(+<n> by @<owner>)`, joined by ` · ` in counts.json's order and wrapped between entries, never cut, `another owner` for an owner that is not a login, absent when there is none; then one row per in-session agent in counts.json's `in_session_agents` — `<type>  <description>` and the word `in-session` — whose count `sessions.in_session` joins `W` (inferred from transcript activity, `agent-sessions.sh in-session`; display only); with no own row and no in-session agent `no task in progress — tick running` while the tick works, and `nothing right now`. Body rows indent 3 columns |
| IN REVIEW (N) | N is counts.json's `in_review`; one row per task `task_status` names `in-review`, placed, named and collapsed by owner as in IN PROGRESS, `assignee` and `title`, plus `PR <pr_mergeable>` when `prs` is non-empty and it is not `MERGEABLE`, else `none`. Drawn at `(0)`; rows indent 3 columns |
| NEEDS YOU (N) | last, next to the buttons. N is counts.json's `need_you`, the queue's rows as `counts.sh` counts them. Under it, `.loopd/AWAITING.json`'s block, drawn rather than printed: its `shown` when present, the block `needs-you-block.sh` last printed in a terminal (a session's `--extra` items in, answered rows out), else its `rendered`, the block `build-awaiting.sh` stored from `needs-you-block.sh` (`renderer: bash`) or `plugin/core` wrote once `core.render` is `on` (`renderer: core`). One source at every `core.render` mode: the terminal's `- #<id>` rows with ask, `Recommend:` and reply token, merge lines, notes and all-at-once line, and no row text built here; a first line equal to the block's own `ℹ️ **Needs you:**` is dropped, as this heading stands for it. Each line is tokenised once in `needs-you-rows.py`'s grammar order, control characters stripped first: no `**` or backticks, escapes undone, a link drawn as its label. A row is a title line (its label, glyph, verb, title cut to the width) and at most three detail lines, an `answer` or `grant` row as many as its question needs (ask, `⚠ N warnings`, `Recommend:`, then the reply token), indented at most 4 columns; the ask arrives as its first clause uncut, a question whole with its options (`needs-you-rows.py`), and a question row is never cut; on any other row the `Recommend:` reason is cut first where that keeps the ask whole, else the ask, then the reason; the `⚠` mark, the `Recommend:` answer and the token never are. A row with no link is drawn the same way, its text as the title, the words past the title line leading the ask, and a URL its lines would cut is drawn whole on its own line under the title. A merge command line follows its row, wrapped and never cut. The all-at-once line follows one empty line, its span drawn in the reply token's colour. A row's label is `<slug>/t<nnn>`, its project and the number in its task's file name, when the JSON's `rows` gives that row a `task` under `projects/<slug>/tasks/`; the project's slug when it is `projects/<slug>/project.md`; else `#<id>` (an `--extra` item, an unsafe path). The label is display only: the reply token keeps `<id>`. The label, glyph and verb columns align by display width, the label column as wide as the widest label, each cut at 16 columns or sooner so its title keeps 8, a task label's `/t<nnn>` never cut; its copy stays whole (Emoji_Presentation, East Asian Wide or a VS16 sequence is 2 columns). After `Optional (n):`, one empty line, a muted `OPTIONAL (n)` and one line per row, its `Recommend:` dropped before its title falls under 8 columns; each URL of its ask follows whole on its own line (the pane draws no hyperlink: Claude Code opens URL text on a ctrl- or alt-click); the fourth on folded with its indented notes into `+N more · /loopd:whats-up`, which a later line follows. Any other line is drawn stripped and wrapped, never dropped. No current `AWAITING.json` (absent, older than `AWAITING.md`, unparseable): a known 0 is a dim `nothing`, anything else one dim line `/loopd:whats-up prints the rows`. `awaiting_items: null` in the snapshot (AWAITING.md unreadable) is unknown: `(?)`. The snapshot's `awaiting_items` feed only the PROJECTS `N need you` counts. Drawn at `(0)`; hidden only with the queue off, which also drops every PROJECTS `N need you` |
| dispatch | one muted line above the buttons, cut to the width, from `.loopd/.tick-cost/dispatch-state` (below): `Dispatch: every <gap> · last pass HH:MM · next ~HH:MM` while the last pass is within twice the gap (`started HH:MM` for a `stage=started` mark); `Dispatch: stopped — no pass since HH:MM (gap <gap>) · /loopd:dispatch` past that or on `stage=stopped`; `Dispatch: never started · /loopd:dispatch` with no file; `record unreadable` for a line of another shape. `lock=held` adds `· tick running since HH:MM` (or `· tick running` with no time), `lock=blocked` `· tick blocked`. HH:MM is local time. The poll redraws it when the text would change, so a dead loop flips to stopped with no file moving. Left out when the Metrics view's figures have no row left |
| buttons | a blank line, a `─` rule of the pane's width, a blank line, the dispatch line, the three buttons (plain, no `[ ]`), a blank line |
| info line | under the buttons, so they never move, starting where they do; the latest of `copied: <ref>`, `copy sent <ref>` (the copy's result did not say), `copy failed: <reason>`, `copy refused: bad ref` or `answer refused: <reason>`, for 10 s after it is set (the poll redraws it away) and until the next re-read; else `answer queued` while an Answer run waits for the session to go idle; else the counts-unavailable hint. Cut to the width |
| METRICS | the Metrics view, in place of everything from the header to NEEDS YOU: the header's mark and brand line, drawn by the same function (the group left out with no snapshot), the age of `METRICS.json`'s own `generated_at` right-aligned under it (the header age rule), any request or `pane block malformed` line, a blank line, `METRICS` bold, a blank line, then `metrics.sh`'s `pane` block (`docs/metrics.md`), first `Work vs oversight` (work share in tokens, work / oversight, oversight per reflected merged PR, tokens per tick working / idle, ticks per reflected merged PR, the top 3 roles and models by work tokens plus `other`, ticks and dispatches measured, and a last `Note` row, `ticks count as oversight`): each group's label, then one row per figure — the label left and the value right, or the value on the next lines, indented 3 and wrapped by word, never cut, when both do not fit. Every other figure within a group — the first, third, … counted afresh from each group's first, the unlabelled headline group alike — sits on a fixed dark slate `#2c2f37` band the pane's width, its value in white `#f5f5f5` whatever the theme, every line of a wrapped figure with it; a group label never does. A value is drawn as `metrics.sh` wrote it: the pane computes and formats nothing; `"stale": true` adds ` · stale`. Under 20 body rows the mark, the age and the blank under them are left out, so Refresh and the figures stay on screen. Past the pane's height (`scroll.bodyRows`, less the tabs, the header and the five lines through the buttons, so Refresh stays on screen) it draws the rows that fit, never a group label alone, then `… N more`. No `pane` key (a schema-2 file): one row per `headline` value — Delegation, Tokens per merged PR, Idle-tick spend, Top block cause, Self-merge rate — its family's `source` `none` drawn `—`, whatever the headline says, and `null`, a missing value or one that is not a string `?`, never 0. A `pane` that is not that shape — not a list, an empty group, a label or value not a string, past 16 groups, 40 rows, 40-column labels or 120-column values — draws the headline under one line, `pane block malformed — next run rewrites`. Neither carries a trend, so none is drawn. Absent is the mark and one line, and one of four: `metrics OFF`, naming the board switch, only where `SNAPSHOT.json` is absent or `board` is `false` (`metrics.sh` writes nothing there); `computing…` while a run holds the lock (below); `metrics not computed — last run failed (exit <n>)` where the session hook's last run left its failure marker; otherwise `metrics not computed yet`, naming that the next session turn computes them. After a Refresh — the file present or not — `refresh requested — the next session turn computes it` until the served marker holds the request, then `computing…` until a file at least as new lands; a failed request run (`exit <n> request <at>`) draws its exit code, under the age as `refresh not computed — last run failed (exit <n>)` while the file is present. A file under a live lock keeps its figures and draws `computing…` in place of its age. The lock counts while its own mtime is under 10 minutes old, the age at which `metrics.sh` takes it over; the pane never reads the ledger to decide. Unreadable, not a JSON object or a `schema_version` other than `2`, `3`, `4` or `5`: the mark and one line. It has its own read state, so it draws while the snapshot is absent or malformed |
| update line | the pane's last line, under the info line when one shows, else under the buttons' blank line: `Update available! Run: /loopd:update, then /reload-plugins` in the mark's pink `#ff7ac2`, the two commands bold, when counts.json's `latest_version` is newer (numeric per field) than its `plugin_version`; absent when equal, older, or either is missing or not `x.y.z`. Too wide, it breaks after `/loopd:update,`, then after `Run:`, never inside a command |

The pane is padded 2 columns left and right; every row is drawn inside that, so width is the
pane's `bodyColumns` (45 when the surface gives none) less 4. The buttons' gap is 1 below 43
columns, so the three labels never pass the padding. An IN PROGRESS or IN REVIEW
row wraps, continuation lines under its text, at most 3 lines, the third cut with `…` (a NEEDS YOU row: its title line and at most 3 detail lines, above); a session
word or `PR` mark stays on the first line. Every other row is one line, its name cut by code
point with `…`. A count and the `running`/`paused`/`done`/`closed`
word are never cut, and a zero count is not drawn (`(0)` on IN PROGRESS, IN REVIEW and NEEDS YOU is); a count counts.json does not give — the file absent, unparseable, or the value `null` — is drawn `?`, never `0`. Colours are a pastel trial palette
(2026-11-11, before the rest of loopd adopts it): rose `#DA627D` needs you, peach `#FCA17D`
the bundle name and PROJECTS, sky `#86BBD8` work, teal `#06969A` a bar's done part, deep
blue `#33658A` the rule, green `#76d6a4` done, grey quiet. The kit's `Button` drops a
`color` prop, so each button's label is a coloured `Text` child in a muted tone: teal
`✎ Answer Questions`, deep blue `↻ Refresh`, plum `#9A348E` `✕ Close Pane`, each leading with
a monochrome symbol, the row indented 2 columns. Hover on a `plain` button was not measured: the kit's test mount draws no frame.

Not drawn on the board, because the snapshot does not carry it: a round number, a session id, a usage
line (the Metrics view draws `METRICS.json`'s ready `pane` block, or its five headline values, and nothing else from it), any question or blocker **text**, any document body, any author
identity (`owner` is in the file for the HTML board's partitioning and is deliberately not
drawn here), any URL. The two things that would make those appear are a field added to the
writer — read its header first — or a second reader of the bundle, which this must never be.

**Untrusted text, untrusted types.** Every string passes one `clean()` for the terminal
medium — every Unicode category-C code point is dropped (so ESC cannot repaint what you
already read and a newline cannot forge a row), whitespace controls become one space — and
every number passes one `toint()`, so a `"tasks": "many"` draws as `0` and never throws.
**A number is never truncated**: a clipped count is a wrong count.

The pane redraws from its two files — three while the Metrics view is shown, which alone
`stat`s `METRICS.json` and its run lock — every **5 seconds**, by `stat` first and `read` only
when a file's mtime moved, and also when an age it shows would change; Refresh re-reads them
and runs nothing; the poll starts when the pane opens — or, after a reload that left the pane
up, on its first draw — and stops when it closes.

**What keeps the files current is outside the mod**, which starts no process. `METRICS.json` is
rewritten by `metrics.sh` at a full tick's step 8 and, when it is absent or older than the newest
full tick, by the worker below: one detached run that reads no PR, one attempt per full tick
— and once per pane Refresh request, which the worker finds in the plugin store and marks
served in `.loopd/.metrics-run/served` before its run; `status-line.sh` starts the worker for
one when a store file is newer than that marker, so an idle session is served
too (`docs/metrics.md` → "When it is written"). The shell
hook `hooks/refresh-state.sh` runs at a session's Stop, SubagentStop and UserPromptSubmit —
the main session, the tick's and every role session (a linked worktree reaches its bundle by
the `loopd-bundle` marker, trusted only when that bundle's `repos/` links the repo back; the
root must resolve, absolute, to a folder holding `instance.config.json`, `.loopd/` and
`SNAPSHOT.json`, which the worker checks again) — and starts `${CLAUDE_PLUGIN_ROOT}/scripts/refresh-state.sh` detached: `counts.json` is
rewritten through `counts.sh` (its `claude agents` cache skipped, as the session's word just
changed), and `SNAPSHOT.json` through `write-snapshot.sh`, its one writer, only when a document
it reads is newer than the snapshot and than the last attempt (`ab_snapshot_stale`, `-nt` with
no process). `status-line.sh` starts the same run for a stale snapshot, which covers a document
edited by hand with no turn. One run per bundle at a time; a burst coalesces in a 2-second
wait. The worker reads no network itself; it starts `${CLAUDE_PLUGIN_ROOT}/scripts/refresh-merged.sh` detached, under
a lock of its own, which reads every `in-review` task's PRs from GitHub in one call (10 s cap) at
most once per 5 minutes per clone and re-renders `AWAITING.md` (NEEDS YOU's rows) without a merge
row whose every PR reads `MERGED`; any failed read keeps every row. Other rows are still rebuilt
by the tick, an answer, an unblock, a promote or a Projects-view Refresh. NEEDS YOU's heading prints
the newer of the snapshot's `awaiting_refreshed_at`, the last tick's render, and `awaiting_updated_at`,
the last out-of-tick render, as an age.

No operator button has a hotkey: the kit draws a Button's `hotkey` as an `a:` hint before
its label (owner, 2026-11-11: no hints), so each is pressed, never keyed.

| Button | Does |
|---|---|
| **Answer Questions** | `$.command.run({ command: 'loopd:answer' })` — runs `/loopd:answer` once in **this** session, as if you had typed it. The engine queues a plugin's command run until the session is idle, so this is idle-only by contract. (Not `$.prompt.submit`: the host refuses a prompt text that begins with `/`, measured on 2.1.293.) A refused run is drawn on the info line as `answer refused: <reason>`, never swallowed. **It is the human pressing a key at their own prompt, not automation**: nothing here runs on a timer, and no message goes to another session. One press, one queued run; a second press while one is queued is ignored and the info line says `answer queued`. |
| **Refresh** | re-read the snapshot and `counts.json` now — and `METRICS.json` while the Metrics view is shown — mtime or not; it runs nothing. In the Metrics view it also writes one plugin-store record, `loopd.metrics.refresh.<bundle root>` = `{ sessionId, at }` (`at` in whole UTC seconds, the newest press winning; no session id, no record and a line saying so), which `refresh-state.sh` serves with one `metrics.sh` run (`docs/metrics.md` → "When it is written"). In the Projects view it writes `loopd.awaiting.refresh.<bundle root>` = `{ sessionId, at }` the same way, which `refresh-state.sh` serves once with `refresh-merged.sh --force`: a `--carry` render of `AWAITING.md` and the snapshot, the PR read still at most once per 5 minutes, refused while a tick holds the lock. The line under the buttons says `refresh requested`, then nothing once served (NEEDS YOU reads `refreshed just now`), `refresh: a tick holds the lock — the tick rebuilds the queue`, or `refresh failed: <reason>` with the last block kept; with the queue off or no `AWAITING.md`, `refresh: the queue is off`, and with no readable `SNAPSHOT.json`, `refresh: no board, so nothing serves it` — no record either way. A later press from another pane on the bundle settles this pane's request with its own marker. Simple mode and the Metrics view request no rebuild. The snapshot is rewritten by each tick, `/loopd:board`, `hooks/refresh-state.sh` after any session's turn on the bundle, and — right after their commit — `answer.sh`, `unblock.sh`, `new-project-file.sh` and the `new-project`, `close-project` and `handoff` skills, so an in-session change needs no tick to show here. |
| **Close Pane** | `$.ui.close({ id: 'loopd-board' })`, the path `/pane close` takes; the poll stops. |
| **Projects**, **Metrics** | switch the view; it runs nothing and reads only what the view draws. `simple` mode has neither |
| a PROJECTS name | `$.ui.copy({ text, surface })` — the pane's **one outward action**: the slug, the snapshot's `slug`, onto the clipboard of the surface the press came from, so you can paste it into the session with your reply. A slug that is not a folder-name shape (empty, `/`, `..`, whitespace) is never copied. |
| a NEEDS YOU label, reply token, the all-at-once span | `$.ui.copy({ text, surface })` — the same action, and only these are buttons, the rest of each line plain text: a `t<nnn>` label copies `<slug>/<task file stem>` (`alpha/task-078-ship-it`), counted or optional, and a project's label its slug, each part a folder-name shape; a `#<id>` label copies nothing. The reply token the block prints at a row's end (`prom 12`) copies itself, only a reply verb with the row's own id; the merge command line under a row copies nothing; any piece of the all-at-once span copies the whole span, only in the reply-verb shape `counts.sh`'s `ab_all_at_once` writes, and the words before it nothing. A token that is no reply copies nothing: `then answer Q<n> done`; an optional row has none. A URL is never in a button, which would take the click that opens it. It only fills the clipboard; nothing is replied. |

Where no surface places the pane (a terminal under the width floor, a `claude -p` run),
`/pane` prints one dim `● loopd:` line with the header counts instead.

### simple mode

For someone who answers questions and does not run the loop. One inbox, top to bottom:

| Section | Shows |
|---|---|
| Questions for you | every unanswered `open_questions` entry across the projects, oldest task first (`docs/operations.md` → "The serve-time fill", the order rule): its task's `timestamp:`, then slug and task id, then `Q<n>` within the task — `board-serve.sh`'s keys; undated last, deferred ones after that. **Only the top one is open** — its code and project, its text, **Recommended: …** (option 1 of its `### Q<n>` block), the other options, a text field, **More** and **Later** — and *n more after this* counts the rest. Every other question is one line: code, project, text. |
| Stuck — you can help | each `status: blocked` task, pink, in the same order (no field records when it became blocked), as one sentence — *Unblock "…" in …: it cannot move until you do.* — and one **Unblock it** button. Never its blocker text, and it opens no card: its open questions are in the section above. |
| Stuck — we're on it | each `in-progress` or `in-review` task with `stall_count` ≥ 1, quiet, never pink: *"…" in …: nothing for you to do, we're on it.* (`last_blocker` is not the test — `stall-counter.sh` keeps it after a reset.) |
| Progress | per project, in creation order (`project.md` `timestamp:`, undated last), a done/total bar over its tasks (`cancelled` not counted); every finished project — `status: done`, or all its tasks done — folds into one green *✓ Finished:* line |
| New project | **New project** (*Start your first project* on an empty bundle); while a form is open it replaces the inbox — below |
| Dispatch | the operator `dispatch` line above **Refresh**, dim, with no tick suffix |

No role, tick, pull request, session, usage, round, worktree or branch is drawn; the kit
test asserts their absence against task documents that carry all of them.

**Rose means you, green means done.** The open question's text and a blocked task's sentence
are drawn `#DA627D`; a sent answer and the finished line `#76d6a4` (Text's `color` prop);
every other line keeps the theme default or `dimColor`, on no background — the pane's one band is
the operator Metrics view's slate `#2c2f37` behind every other figure (the METRICS row above). Operator
text that was white `#f5f5f5` — values, names, the bold brand line — takes the theme's `text` key, so it reads on a light pane.
**A light theme gets a light set.** Where `/theme` names `light`, `light-ansi`, `light-daltonized` or
`custom:<plugin>:loopd-light` (owner, 2026-11-30): rose, green, peach, sky, teal, grey and the update line's pink draw
`#b02a70`, `#18794c`, `#9a3f22`, `#2457c0`, `#04706b`, `#566072` and `#b02a70`, each at least 4.5:1 on white, on
`#F3F3F1` and on its own pastel tint. IN PROGRESS and IN REVIEW take the peach heading, a closed project the green,
Answer the rose, Refresh and Close the grey, and the rules the hairline `#e2e6ed`. A tint is only a background:
behind each status word, the PR mark, the update line's commands and Answer, the whole of each NEEDS YOU item, a
bar's open part (drawn blank), and the Metrics band, which turns `#eef0f4` under the theme's `text`. Any other theme,
`auto` included, or no answer keeps the colours above and no tint. **The desktop app draws theme keys instead,
whatever `/theme` names**: it reads no plugin theme and tells a plugin nothing of its appearance, but paints
`text`, `claude`, `suggestion`, `success`, `error`, `inactive` and `subtle` in its own light or dark palette, so
headings, status words and figures read on either; the Metrics band turns `transparent`, with no tint. The mark keeps its two,
and is drawn there as one `Svg` built from `LOGO_ROWS`' cells, the brand line and rule in a column beside it; every
other surface, or a desktop whose table lacks `Svg`, draws the glyph rows.

**Every button is one slash command** (`$.command.run`, as operator mode's Answer Questions is), and every hotkey is
unique on the screen:

| Key | Button | Runs |
|---|---|---|
| `1`–`9` | an option of the open question | `/loopd:answer <task> Q<n> <n>` |
| — | the text field | `/loopd:answer <task> Q<n> --text <words>` |
| `m` | More | `/loopd:answer <task> Q<n> more` |
| `l` | Later | `/loopd:answer <task> Q<n> later` — the question goes to the end; the next one opens |
| `c` `d` `e` | Unblock it (the first three stuck tasks; the rest by click) | `/loopd:answer <task>`, which routes a blocked task to `unblock.sh` — the blocker is shown in the session, never here |
| `n` | New project | `/loopd:new-project` — opens the form |
| — | the form's text field: a field number, then the text | `/loopd:new-project <n> "<text>"` |
| `y` | Start the project (form) | `/loopd:new-project submit` |
| `x` | Cancel (form) | `/loopd:new-project cancel` — back to the board, nothing saved |
| `r` | Refresh | nothing — re-reads now |

Keys act on the open card only. `answer.sh` and `unblock.sh` do the writing; this pane writes
nothing. A run is a model turn queued until the session is idle, and it resolves when queued,
before the document moves (measured on 2.1.300). While one is being queued the card shows
*Sending your answer to Q<n>…* and has no buttons, so a second `1` runs nothing; once it is
queued the line *✓ Sent your answer to Q<n> · project · task* names it, the answered question
is held out of the inbox until its document's mtime moves, and the next question opens in
the same place — `1` five times answers five questions. A deferred one is held at the end
until the later file moves. If the turn that ran it ends with nothing moved (`answer.sh`
refused), the question comes back with a note. A refused run is drawn. A read that fails is
retried on the next scan.

**The new project form is the skill's, not the pane's.** Five fields — 1 Title, 2 What, 3 For
whom, 4 Done when, 5 Target repo (prefilled with `defaultRepo`) — live in one gitignored file,
`.loopd/.new-project/form.json`, which `plugin/scripts/new-project-form.sh` writes on each run above;
the pane draws it in place of the inbox and writes nothing. A field just typed shows
*· saving…* until the file moves. **Start the project** asks the script to check every field:
one missing redraws the form with a pink *✗* and a plain fix under each, and nothing is
created; complete, the skill creates the project as `kind: build`, `autonomy: yolo`, with the
form's repo as `repo=` and `owner:` the creating clone's login, commits, pushes when the bundle
has an upstream, and removes the form. Field text is data: `autonomy=…` or `--no-ask` typed
into a field is that field's words. Until a new project whose title matches appears the board
shows *Creating "…"…*; then *Created "…".*, plus *Its first questions will appear here*, or,
when the project did not resolve to `yolo`, *It moves only as far as the operator approves.*
A refused run, or a turn that ends with nothing moved, is one line; nothing retries it.

## signal — the turn is over

One module side or the other, told apart by the session's working directory and nothing else:

| Side | Where | When | Writes | Sends |
|---|---|---|---|---|
| **PM** | the cwd holds `instance.config.json` (a bundle root) and the session runs as no agent (`$.session.info().agentType` empty, so a tick `tick-spawn.sh` starts with `--agent` never repoints the key; a lookup that fails writes nothing) | `session.start` | `loopd.pm.<bundle root>` = `{ sessionId, at }` | nothing |
| **role agent** | the cwd is a linked worktree of a repo `link-repos.sh` marked (`<repo>/.git/loopd-bundle` names the bundle) | every `turn.complete` of the **main loop** (a subagent's turn, `agentId` set, is skipped, and so is a turn a `[Cross-session delivery notice]` started) | `loopd.signal.<session id>` = `{ bundle, cwd, at, turns, durationMs, reason, isAborted, delivered }` | **one** line to the session `loopd.pm.<bundle>` names |

The line, exactly one per turn that is not skipped, is the same delivery the `SendMessage` tool makes:

```text
loopd-signal: role session <id> finished a turn in <worktree> (reason <reason>, <ms> ms) — settle it first at step 4 of a /loopd:dispatch tick; this line orders the sweep and decides nothing
```

`turn.complete` is the end-of-work moment for a role agent, not `session.end`: a
`claude --bg` session stays alive and idle after its brief is answered and never fires
`session.end` (measured 2026-10-09 on 2.1.293,
`docs/spikes/mods-in-background-sessions.md` in `cbmono/loopd`). The store record is written
**before** the message, so step 4 can read it whether or not the message lands. Delivery is
best-effort by design: a send to a PM session that is gone or refuses it answers
`isDelivered: false`, and after **two** undelivered sends in one session the role side stops
sending and keeps writing the store: a session that said no is not spammed.

**A PM session that holds inbound messages answers `isDelivered: true`**: delivered means
queued there, never read. The usual cause is two sessions in different permission modes;
`crossSessionInbound: "hold"` does the same. So the record says `delivered: true` for a line
Claude in the PM session has not seen, and the cap of two does not count it. Claude Code then
tells the role session, in a prompt that opens `[Cross-session delivery notice]`: once that the
message is held, and again when it is released, denied or expires. Each notice starts a turn
in an idle role session. That turn sends nothing and leaves the record as the last real turn
wrote it, so the session goes idle again; without that, every notice bought another held line
and another notice, without end (#890, measured on 2.1.346). The held line reaches the PM only
if its user approves it; if not, step 4 settles the session in its normal sweep.

The bundle is resolved the way the plugin's `deny-destructive.sh` hook resolves it, read for
read: `<cwd>/.git` must be a **file** (so a human's main clone, where `.git` is a directory,
is never a role agent), its `gitdir:` names the worktree's git dir, that dir's `commondir`
names the repo's common dir (relative, `../..`, folded lexically — no symlink is resolved),
and `<common>/loopd-bundle` names a directory that must hold `instance.config.json`. Any link
missing ⇒ the hook hands the event on and does nothing: a repo with no marker (a bundle not
re-stamped since the marker shipped, or one outside `reposRoot`) leaves its agents silent,
exactly as it leaves them without a baseline (`docs/conventions.md` §19).

Core's `tick-steps/step-4-advance.md` says what the line is worth: **order, never a
verdict**. A tick that has received one settles that session first with the same three reads
it always ran; a tick that has received none runs as before; and a turn that ended is not a
PR that exists, so nothing is advanced on the message itself.

## What it reads

Only under the session's working directory as `$.session.cwd()` gives it, or along git's
own worktree layout from there — never a parent directory walked, never a path a config
file names. The pane alone looks first in the directory the session started in,
`$.session.root()`, which a Bash `cd` does not move (`status-line.sh`'s `CLAUDE_PROJECT_DIR`),
and uses the cwd only when that holds no `instance.config.json`; `<cwd>` below is whichever
of the two it chose. Every path literal the module spells is in this table; `tests/mods.test.sh` in
`cbmono/loopd` asserts it, and that a module which lists a directory spells its walk as a
quoted glob. The `.loopd/SNAPSHOT.json`, `.loopd/counts.json`, `.loopd/METRICS.json`, `.loopd/.metrics-run`, `.loopd/.answer-later` and
`.loopd/.new-project/form.json` spellings are `AB_SNAPSHOT`, `AB_COUNTS`, `AB_METRICS`, `AB_METRICS_RUN`, `AB_ANSWER_LATER` and
`AB_NEW_PROJECT_FORM` in `plugin/scripts/bundle-paths.sh`; `.loopd/AWAITING.md` is `AB_AWAITING` there and
`.loopd/AWAITING.json` is the file `build-awaiting.sh` writes beside it; `.loopd/.merged-read` is `AB_MERGED_READ`; `.git`, `commondir` and `loopd-bundle`
are git's and `link-repos.sh`'s. Outside the filesystem the pane reads one value: the selected
theme's name, off `$.settings.read()` at each draw, to pick its colour set.

| Path | Mod | Call | Why |
|---|---|---|---|
| `<cwd>/instance.config.json` | pane, signal | `exists` (pane: the start directory's, then the cwd's); pane (`operator`) also `read` on open and Refresh and on the Metrics view's first read of a bundle, and — while the Metrics view is shown — `stat` every poll, `read` when the mtime moved | the cwd is a loopd bundle. Pane: absent ⇒ *not a loopd bundle* and nothing else; its `org` is the header's `org:`; `board` `false` ⇒ *metrics OFF*. Signal: present ⇒ this is the PM side; a `turn.complete` here signals nothing |
| `.loopd/SNAPSHOT.json` | pane (`operator`) | `stat` every poll, `read` when the mtime moved; `exists` while the Metrics view is shown | the board. Absent ⇒ *board OFF* with the `touch` that turns it on (absence is the off switch — conventions 3 and 11) and nothing else. Unparseable ⇒ one line, and the next `write-snapshot.sh` run overwrites it |
| `.loopd/counts.json` | pane (`operator`) | `stat` every poll, `read` when the mtime moved | the four numbers, session totals, per-task session words, per-task `in-progress`/`in-review` status and `task_owner` (each of those tasks that is another owner's, by login) `status-line.sh` writes on every redraw, and `plugin_version`, that plugin's own `VERSION`, for the header, and `latest_version`, the marketplace's as `check-template-version.sh` last read it, for the update line (each omitted unless `x.y.z`). Absent or unparseable ⇒ those numbers draw `?` |
| `.loopd/AWAITING.json` | pane (`operator`) | `stat` every poll, `read` when the mtime moved | NEEDS YOU's lines at every `core.render` mode: its `shown` string, else its `rendered`, drawn line by line, and only from a file no older than `AWAITING.md`; its `rows`' `id` and `task`, for each row's label. Absent, older or unparseable ⇒ no row, one line naming `/loopd:whats-up` |
| `.loopd/AWAITING.md` | pane (`operator`) | `stat` every poll while `AWAITING.json` exists; never read | its mtime alone: a page rewritten after the JSON makes the JSON stale |
| `.loopd/METRICS.json` | pane (`operator`) | `stat` every poll while the Metrics view is shown, `read` when the mtime moved, on Refresh and on switching to the view unread | the `pane` block, else the five `headline` values with each family's `source` and `stale`; `schema_version` and `generated_at` (`docs/metrics.md`); nothing else is drawn. Absent ⇒ one of *metrics OFF*, *computing…*, *last run failed* and *not computed yet* (the METRICS row above); unparseable or a `schema_version` other than `2`, `3`, `4` or `5` ⇒ one line |
| `.loopd/.metrics-run/lock` | pane (`operator`) | `stat` every poll while the Metrics view is shown; never read or listed | the directory a `metrics.sh` run holds. Present with an mtime under 10 minutes old ⇒ *computing…*; absent or older ⇒ no run in flight |
| `.loopd/.metrics-run/served` | pane (`operator`) | after a Refresh in the Metrics view, until a `METRICS.json` at least as new is read: `stat` every poll, `read` when the mtime moved | the request `refresh-state.sh` last served, one timestamp. Not this pane's ⇒ *refresh requested*; this pane's ⇒ *computing…* |
| `.loopd/.metrics-run/failed` | pane (`operator`) | while the Metrics view shows no `METRICS.json` and no live lock: `stat` every poll, `read` when the mtime moved | the session hook's failure marker, `exit <n> close <tick>`: only `<n>`, up to three digits, is drawn. Absent or another shape ⇒ *not computed yet* |
| `.loopd/.merged-read/served` | pane (`operator`) | after a Refresh in the Projects view, until it is served or failed: `stat` every poll, `read` when the mtime moved | the request `refresh-merged.sh --force` served, one timestamp, written once a newer `AWAITING.json` exists. At or after this pane's press (and newer than `failed`) ⇒ the request line goes and NEEDS YOU redraws from the new file; older or another shape ⇒ *refresh requested* |
| `.loopd/.merged-read/failed` | pane (`operator`) | as `served` | `<at> <reason>`, a forced render that did not serve, at or after this pane's press: `tick` ⇒ *refresh: a tick holds the lock — the tick rebuilds the queue*, anything else ⇒ *refresh failed: <reason>*, kept until a newer `AWAITING.json` is read, and the last NEEDS YOU block with it |
| `.loopd/seed-base/VERSION` | pane (`operator`) | `read` on open and Refresh, and on the Metrics view's first read of a bundle | the version `/loopd:init` last stamped (`$AB_DIR/seed-base/VERSION`), shown as the header's `v<version>` when counts.json carries no `plugin_version` — a mod cannot read the plugin's own `VERSION`, so that one arrives through counts.json. Absent or not `x.y.z` ⇒ left out |
| `projects/*/project.md` | pane (`simple`) | `list`, `read` | `title`, `status`, `autonomy` and `timestamp` |
| `projects/*/tasks/*.md` | pane (`simple`) | `list`, `read` | `title`, `status`, `timestamp`, `stall_count`, `open_questions` and the `### Q<n>` blocks. Listed every poll, read when an mtime moved. A list it cannot parse is drawn as *could not read*, never guessed |
| `.loopd/.new-project/form.json` | pane (`simple`) | `stat` every poll, `read` when the mtime moved | the new project form in progress, written by `new-project-form.sh`; absent ⇒ no form open. Its directory carries a `*` `.gitignore`, so it is never tracked |
| `.loopd/.tick-cost/dispatch-state` | pane | `stat` every poll, `read` when the mtime moved | `dispatch-pass.sh`'s one line, `gap=<g> last=<ISO> stage=<s> rc=<n> lock=free\|held[@<ISO>]\|blocked`, written by every pass and by `--mark started\|stopped` (`/loopd:dispatch`), which re-reads the lock through `tick-lock.sh status`. Absent ⇒ *never started*. Its directory carries a `*` `.gitignore`, so it is per clone and never tracked |
| `.loopd/.answer-later` | pane (`simple`) | `stat` every poll, `read` when the mtime moved | the questions `answer.sh later` deferred, one `<task path>#Q<n>` a line; absent ⇒ nothing deferred. Per clone and gitignored, so a deferral on one clone is not one on another |
| `<cwd>/.git` | signal | `stat`, then `read` | a **file** in a linked worktree, naming the gitdir; a directory in a main clone, which stops the walk |
| `<gitdir>/commondir` | signal | `read` | the repo's common git dir, relative to the gitdir; absent ⇒ the gitdir is the common dir |
| `<common>/loopd-bundle` | signal | `read` | the marker `link-repos.sh` writes: the bundle root |
| `<bundle>/instance.config.json` | signal | `exists` | the marker names a real bundle; a marker naming nothing is ignored |

The usage mod reads no file. Simple mode reads the task documents and not the snapshot
because the snapshot carries no question text by design (conventions 11b) and is rewritten
only by a clone that dispatches. The pane is local, never published — it shows what
`AWAITING.md` and `/loopd:answer` already show this clone.

## What it never does

A mod runs with your permissions in every session on the machine, so the lines it does not
cross are the whole design, and `tests/mods.test.sh` in `cbmono/loopd` asserts each on the
source and on what `claude plugin validate` reads out of it:

- **No model call** — nothing here spends the plan.
- **No permission decision** — it never hooks `tool.check`; every event it sees is handed on.
- **No process, no network, no environment** — `$.process`, `$.http` and `$.env` are never called.
- **No write** — `$.fs.write` is never called, and `$.fs.ancestors` (which walks UP from the cwd) is never called either. The reads above are the whole file-system footprint; the plugin store is the only thing it writes, save the clipboard: `$.ui.copy`, on your press, of a slug, a row's `<slug>/<task file stem>`, its reply token or the all-at-once span and nothing else, in one function `tests/mods.test.sh` pins.
- **No decision about a task** — it reads no task document to decide anything, decides no status, re-dispatches nothing. `check-dispatch.sh` is report-only because a checker that acted on its own reading would automate the loop's most expensive failure (`seed/CONVENTIONS.md`); a signal that advanced a task would be that checker.
- **No prompt, no consumption** — `session.receive` passes every message through unchanged: a `loopd-signal:` line reaches Claude in the PM session as plain text, the tick decides what it is worth, and `$.prompt.submit` is never called. Nothing here starts a tick; every button that runs anything is a `$.command.run` the human pressed, and a copy button only copies.
- **No timer-driven run** — the pane's poll reads files; only a press runs a command.
- **More than one message per turn, or any message after two refusals** — never.
- **A store write without a session id** — an unattributable record is worse than none.

## Where the store lives

Claude Code keeps one JSON file per plugin under
`${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/store/`, named `<plugin name>_<marketplace>-<hash>.json`
(`<plugin name>_inline-<hash>.json` for a `--plugin-dir` load), a flat object of key → value;
this plugin's file is `loopd_loopd-….json` once it has written, and `plugin/scripts/session-usage.sh`
reads it by that glob. One `loopd.usage.*` record per session, one `loopd.pm.*` record per
bundle, one `loopd.metrics.refresh.*` and one `loopd.awaiting.refresh.*` record per bundle and one `loopd.signal.*` record per role session, a few hundred bytes each; the 4 MiB
store limit is the vendor's and nothing here prunes.

## Tested with

Claude Code **2.1.332** (`claude plugin validate plugin --strict` passes, `claude plugin test`
166/166 from the plugin root, 2026-11-30). Mods need v2.1.287 or later; `$.session.send` and
the `session.receive` event need v2.1.293; the pane needs v2.1.299, the first release whose
`Text` takes `mono`, which it sets on every row (earlier, the pane does not draw). One event may be hooked once without a matcher per
module (measured on 2.1.312), which is why `session.start` and `turn.complete` are hooked once
in `register` and handed to each mod that is on. The events and methods can change between
releases, so after a CLI update run, from the repo root:

```
claude plugin validate plugin --strict
cd plugin && claude plugin test
```

The kit tests live under `hooks/tests/` — inside the plugin, because `claude plugin test` runs
only what sits under the plugin directory; they are not bash harnesses and `tests/` at the repo
root is where those live. `docs/spikes/mods-in-background-sessions.md` in `cbmono/loopd`
records what was and was not measured about mods in `claude -p` and `claude --bg` sessions —
the shape loopd's role agents run in. Not measured end to end: a real `--bg` role agent's
line arriving in a real PM session, which needs two live sessions and a stamped bundle; the
kit tests pin both halves against the documented shapes.
