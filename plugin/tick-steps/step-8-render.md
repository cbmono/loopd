# Step 8 (render half) — the queue, the snapshot and the board

**Loaded on demand.** The core prompt reads this file on a full tick when `.loopd/AWAITING.md`
or `.loopd/SNAPSHOT.json` exists — the two artifacts this half writes. The
commit-and-sync half of step 8 is in the core and runs every tick, before this one.

   **Refresh the awaiting-you queue — only if it already exists, on every full tick.** If
   `.loopd/AWAITING.md` is present, rewrite it with the renderer, **`noop: true`
   ticks included**: an answer is a commit, the commit makes a full tick that may change
   nothing else, and only a render takes the answered row off the page. Out of tick,
   `answer.sh`, `unblock.sh` and a `commit-as.sh` commit that moves a task `draft → ready`
   already re-render it with `--carry` (`lib/rerender-awaiting.sh`), keeping the rows below
   that only you supply, while no tick runs (a closed tick awaiting the reaper does not
   count), and keep your `Last refreshed:` under their `Updated:`. One refused under a live
   tick is owed to it: `tick-end.sh close` already rendered `--carry` with those paths and
   yours, so this call adds the rows only you supply. **You never format the page,
   and the whole render half is ONE call** from the bundle root — everything after `--` goes to
   `${CLAUDE_PLUGIN_ROOT}/scripts/build-awaiting.sh` unchanged:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/tick-end.sh render -- \
     --trailer <task-path>='<the one sentence that ends that row>' \
     --merge   <task-path>='[<repo>#<n>](<pr-url>)' \
     --note    <task-path>='<one line under that row>' \
     --facts   <task-path>=<verdict>
   ```

   **`--facts`, once per clean `kind: build` draft the page will show as `prom`:** the
   word `${CLAUDE_PLUGIN_ROOT}/scripts/verified-facts.sh <task-path>` printed this tick. It
   is the only point staleness is computed, and only for the paths the section names; the
   script marks the row `unverified` or `stale` and never runs git itself. Without
   `--facts` it marks a missing section only. An unmarked `yolo` build draft's row it marks
   `yolo-clean` itself; the human still promotes it.

   The script owns the structure — the heading and its count, the `* ` marker, the glyph,
   the verb, the link and the ` · ` separator — and reads the task documents, never
   `SNAPSHOT.json` (absent on a boardless instance). It derives every row it can see on
   disk (`prom`, `answer`/`grant`, `unblock`, `close`, and `continue` — the continue
   checkpoint, whose sentence is the script's because it carries the human's answer line;
   `SCHEMA.md` → "The continue checkpoint") and **classifies `grant` against
   `answer` from the `open_questions` entry itself, so you never pick a glyph**. Each
   question's recommendation is the script's too, read from its `### Q<n>` block and kept
   beside a trailer that replaces the question text — never restate it. A block with no
   answer to recommend says `Recommendation: none — <why>`; each `awaiting: no recommendation
   given: <task> Q<n>` line it prints is a block missing both, and your report names that task. You supply
   two things and nothing else: the trailing sentence of each row, which is per-tick prose
   by design, and the `--merge` values. **A `--merge` value is never yours to write**: pass
   exactly what
   `${CLAUDE_PLUGIN_ROOT}/scripts/review-next.sh <pr> --repo <org>/<repo> --head <sha> --merge-row <task-path>`
   printed this tick, unchanged and in order, one argument per line — `--merge`, `--held` and
   `--note` with their values — whatever its exit, and pass none where it printed nothing (exit 1 not
   merge-path or a required check not green, exit 2 unknown). Where a merge row would be, it
   prints `--held` instead while `merge-hold.sh` finds the task's role session live
   (`working`/`blocked`, exit 1), a `Q<n>: do: … hand-off` opened at this head before any merge
   (exit 1), or no fresh saved listing (`session unknown`, exit 2): one `⏸ **held**` row, in the
   merge row's place and count, saying which. It prints `--held` too, with the branch names as a
   `--note`, for a PR whose base is not the default branch (exit 1): `base-open` while an open PR
   has that base as its head, else `base-not-default`; where the same task path also has a
   `--merge` value, the merge row renders and the base hold is one note under it. It prints `--held … threads-waiting` (exit 1), a `--note` per thread, while every open review thread waits on an open `Q<n>` or on its reviewer after a decline. It prints `--merge` only on
   `merge-path`, which needs a live read showing 0 unresolved review threads not authored by
   the PR author, and only once `required-checks.sh --checks-only` finds every required
   check green at the head (or no required set at all); it appends first the reason
   `merge-hold.sh owner` prints for a task whose `owner_merges:` is not `false`, then the
   `##mq1 …`/`##mq2 …` token `merge-queue.sh` prints as a `--note`, then the criteria line
   `pr-body-clearance.sh --tally` prints (`M ✗ criteria: <reason>`, none for an all-`✓` tally,
   `criteria: unknown (…)` when unreadable) as another, then one per line `dependent-prs.sh` prints — `dependent PR <link> will be retargeted on merge` for each open PR based on the head branch where the repo auto-deletes merged heads, `dependent PRs: unknown (…)` when either read fails; the renderer turns that into one
   `> warning:` line under the row (every `--note` is one `  > ` line, in order), and itself never calls `gh`.
   The `--merge` value ends ` · head <sha>`, the head review-next.sh judged; the human's merge
   command is built from it at print time, never by you: `needs-you-block.sh`, which `whats-up.sh` and
   `tick-reap.sh` print unchanged, puts `merge-line.sh`'s line under each merge row; your report names no
   `AWAITING.md` row. Under `yolo` pass `--merge` only
   where step 4 left the merge to the owner. A QA disagreement needs no flag: step 4's
   `qa-disagreement.sh` wrote it as a `Q<n>` entry, which renders as any `answer` row.

   **No `AWAITING.md` ⇒ it writes nothing and exits 0.** **Presence means rewrite, never
   create — for `AWAITING.md` and `SNAPSHOT.json` alike:** `/loopd:init` is their one
   creator — `AWAITING.md` gated by `awaiting` in the tracked config, `SNAPSHOT.json` on a
   clone's first stamp only — and a deleted `SNAPSHOT.json` stays off for good. The idle fast path (step 0.9) never loads
   this file, so the queue is rewritten only on a tick that changed something or could not
   prove otherwise; that idle `noop: true` tick leaves `AWAITING.md` exactly as it is — its
   `IDLE` proves nothing moved since the last full tick's render, and a render there would
   only move `Last refreshed:`. `AWAITING.md` is **derived and gitignored**: rewrite it,
   never stage or commit it.

   The queue holds **only** what a human decision unblocks — never in-flight, next, or
   blocked-but-progressing work. **On a shared instance the script narrows it once more
   itself**, to what *this* clone's human can decide (`task-owner.sh` exit 0); the other
   human's items belong in *their* queue — report them in the tick summary instead.

   **Never invent an item.** Pass a `--trailer` or a `--merge` only for a task you actually
   read this tick; if a state is unclear, leave it off rather than guessing. A `noop: true`
   tick still passes every `--merge` and `--trailer` it would on any other — a render without
   one drops that row. Exit 3 means a task document it could not read or parse: the page is
   left as it was, and its `build-awaiting:` line goes in the tick report verbatim.

   **The snapshot, the metrics and the board come from the same call, and nothing else.**
   `tick-end.sh render` runs, after the queue and in this order, at the very end of the tick:

   - `${CLAUDE_PLUGIN_ROOT}/scripts/write-snapshot.sh --quiet` — the script, never
     hand-assembled JSON (the field allowlist is a data-governance boundary). **No
     `SNAPSHOT.json` ⇒ it writes nothing and exits 0** — the presence rule above.
   - `${CLAUDE_PLUGIN_ROOT}/scripts/metrics.sh .` from the bundle root. It writes
     `.loopd/METRICS.json` only where `SNAPSHOT.json` exists and `board` is not `false`, keeps
     the previous file on any failure, and reads `gh` only for the PRs task docs name that are
     not yet cached as merged or closed (at most 20 a run); offline, it keeps the previous `gh`
     figures marked stale and exits 0. A non-zero exit prints one `metrics: exit <n> — …` line,
     which goes in the tick report; it never stops the tick.
   - The board, which publishes nothing (that path is deleted — `docs/pm-design.md#step-8`).
     It reads the board switch, `lib/board-switch.sh`, the one the installer reads at stamp
     time: `SNAPSHOT.json` present and no leftover `board: false` in the **tracked** config
     (not per-machine overridable). Off ⇒ it skips the rest of this step in silence; on ⇒
     `${CLAUDE_PLUGIN_ROOT}/scripts/build-board.sh --standalone`, from the bundle root, with
     no `--out`: the renderer resolves `AB_BOARD_DIR` itself — today
     `.loopd/.board-live/board.html`, the path `watch-board.sh` writes, `board-serve.sh`
     serves and `/loopd:init` gitignores. No readable snapshot ⇒ nothing is written and no
     line is printed. Otherwise it prints `BOARD: rendered <path>`, the **absolute** path, and
     where `resolve-config.sh --source boardArtifactUrl` names a `local` value (the page this
     clone published; `tracked` is the deleted, account-scoped shape the SessionStart banner
     ignores too) one more: `BOARD: run /loopd:board publish to refresh the published page`.

   Nothing it renders is staged or committed — no tracked `/board.html` either; the bundle's
   board is served locally by `/loopd:board serve` (`board-serve.sh`), which reads the file it
   just wrote. **Report every line it printed, unchanged, and end your report with its
   `BOARD:` lines.** An instance that has never published gets no publish line, which is why
   the absent case is silence rather than an invitation.

   **You cannot publish the board yourself, and that is measured rather than assumed.** On
   Claude Code 2.1.261 a headless `claude -p` session's tool inventory carries no artifact
   tool, and a tool search for one returns nothing — so a tick that tried would fail. The
   publish line is the whole of what the tick can do about it. Do not attempt a publish, and
   do not treat the absence as an error.

   **Say the path, never that it is live.** A rendered file is only as fresh as the
   tick that wrote it; the masthead timestamp says how stale. A human who wants a live
   view runs `/loopd:board serve`, or `${CLAUDE_PLUGIN_ROOT}/scripts/watch-board.sh`.

   **A render is not a state change.** A tick whose only act was refreshing the
   snapshot and the live page still reports `noop: true` (`/loopd:dispatch` step 3).
   Nothing in this step stages, commits or pushes anything.

<!-- end of step 8 -->
