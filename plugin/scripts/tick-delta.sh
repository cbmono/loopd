#!/usr/bin/env bash
#
# tick-delta.sh — the idle-tick fast-path probe: can this tick skip the full walk?
#
#   Usage: tick-delta.sh check  [--instance DIR] [--gap TEXT]
#          tick-delta.sh record [--instance DIR] [--keep-recorded]
#          tick-delta.sh record --close TEXT [--tick ISO] [--tokens N] [--tools N] [--duration-ms N]
#          tick-delta.sh record --idle [--tick-id ID] [--swept TEXT]
#          tick-delta.sh digest [--instance DIR]
#          tick-delta.sh ledger-target [--instance DIR]
#          tick-delta.sh own <task-doc> <comment-url> [--instance DIR]
#
# `own` records a PR comment the tick itself posted (step 4's agreement comment), keyed by the
# id the POST returned, never by login: one file per id under AB_OWN_COMMENTS naming its task
# and PR. That PR's read leaves those ids out of `comments=` and, with no trigger, the wait start; `record` drops an entry
# whose task is no longer `in-review`. A missing or unreadable set filters nothing: a DELTA.
# `ledger-target` prints, bundle-relative, the file a ledger line is appended to: the flat
# ledger while it exists, else the current UTC month's shard, created bare when missing.
# `record --close TEXT` IS THE LEDGER HALF, AND IT TOUCHES NO FINGERPRINT. It appends
# `* TICK <ts> <by> close: TEXT` BESIDE the tick's own open line rather than rewriting it,
# so the pair at one timestamp is the tick's wall duration. The three usage flags append
# the one fixed form `agent-usage.sh fmt` prints; without them the line closes exactly as
# it always did. Offline — no git, no gh — and a second close for one tick is refused.
# `ledger-close.sh` owns it; `record --close` forwards there, so a gate walk reaches no PR read.
# `--tick <ISO>` names WHICH entry to close, matched exactly; without it a close is taken
# only when exactly one entry is open. Two racing ticks are refused, never guessed —
# guessing closes the other tick's entry under your summary and leaves yours open.
# `record --idle` appends the IDLE tick's one already-closed line, offline too: a tick that
# composed it by hand wrote a root `log.md` the reaper never reads, and held the lock ~70m.
# Both print the ledger file they wrote, for the tick to commit by name. Neither creates a
# ledger in a directory with no `.loopd/`: that is exit 2.
#
# WHY THIS EXISTS. A tick re-derives everything every time — full task walk, a live
# read of every open PR — which is correct and stays the default. But measured on a
# live instance (2026-08-27), three CONSECUTIVE zero-delta ticks each did the whole
# walk at full depth on the dearest model tier, to conclude "nothing changed". The
# comparison that proves "nothing changed" needs no model at all: it is a fingerprint
# a shell can take and diff. So a FULL tick records what it saw (`record`, its last
# act), and the next tick asks first (`check`) — the model ingests one verdict line
# instead of re-reading a world that did not move.
#
# THE PROBE CAN ONLY EVER SKIP WORK IT PROVES UN-OWED. Every doubt — no record yet, no
# `gh`, an unreadable file, a probe error — is exit 2, and exit 2 means the full tick
# runs. The optimisation fails toward the behaviour that was always correct, never
# away from it. And exit 0 is not a licence to skip the LOCK or the LEDGER: the tick's
# step 0/0.5 run before this is consulted, every tick.
#
# WHAT THE FINGERPRINT HOLDS, and why each line is in it:
#
#   head <sha>              the bundle HEAD — a commit from the other human, a folded
#                           answer, a promotion: all move it (step 0 pulled first).
#   dirty <index> <worktree> <path>
#                           each tracked dirty path (`git status --porcelain=v1 -z`) with its
#                           index and working-copy `<mode>:<blob>`, `deleted` when absent, both paths of
#                           a rename: dirt that has not moved since the record is idle, any
#                           change is a DELTA naming the paths. Dirt under projects/ is an
#                           immediate DELTA (an appended answer is exactly this) unless the
#                           record holds the same set its tick's first read saw (AB_TICK_START/dirt): that defers.
#   untracked <blob|unhashed> <path>
#                           each untracked file under projects/ (`ls-files --others -z`, per
#                           file), `unhashed` when it cannot be hashed (unreadable, a symlink).
#                           `record` keeps the set the tick's first read saw (`untracked unread`
#                           when there was none). A new, changed or removed path is a DELTA
#                           that prints a count, never a path.
#   remote/due work         not lines: with an `origin`, a remote HEAD (ls-remote) this HEAD does
#                           not contain is a DELTA (a deferred pull) unless it adds tick-ledger files only, unreadable is exit 2; and
#                           `papercuts.sh due` or `kb-sweep-due.sh --cached` saying due is a DELTA.
#   task <path> <status>    every task's status — a move to/from any status is a delta.
#   theirs <path> <status> <owner>
#                           in place of `task` for an in-flight task `owner-gate.sh --offline` calls neither
#                           `mine` nor `covered`, and for every other task of such a project (its owner): no
#                           session, PR, hold or `unmonitored` fact and no owed line (fold, refine, redraw,
#                           design, critique, reclaim, close due, a decision) for it. A `covered` task keeps
#                           its PR facts and no session fact: this machine cannot list that session.
#   held-dep <task> <dep> <owner>  (digest) a ready task's `depends_on` names another owner's unfinished task.
#   chain <project> <length> <ids>  (digest) its longest `depends_on` path holds more than 3 unfinished tasks, head
#                           first, in a project neither paused nor waiting on inputs: the longest such path holding an
#                           edge no `chain <project>` bullet under project.md's `# Notes` names. Names step 2.
#   held unresolvable <task> <entry> <reason>
#                           (digest) a ready task's `depends_on` entry dep-resolve.sh cannot resolve (`no task`,
#                           `ambiguous: <files>`, `not a task path`): it is unmet, so the task is never dispatched.
#                           <entry> is `malformed` unless it matches [A-Za-z0-9._/-]{1,120}.
#   unresolved-owner <path> a path whose owner task-owner.sh cannot resolve (its exit 2): not `mine`, so nothing
#                           is owed on it, and `check` is a DELTA naming it in either fingerprint, never IDLE.
#   stray folder projects/<slug>/
#                           a folder with no project.md (absent, not unreadable), no tracked file, no
#                           tasks/*.md and no untracked non-ignored file (lib/stray-folder.sh): a closed
#                           project's ignored leftovers. Skipped before the owner is asked; a DELTA
#                           when it appears, IDLE once recorded. Any other project.md-less folder, an
#                           unreadable one, or a git read error, is exit 2. The tick reports it and
#                           never moves the folder.
#   unmonitored <path> <why>  an `in-progress` task with no `session:`, or one not
#                           `working`/`blocked`: step 4 owes its recovery. A DELTA when new; `record`
#                           keeps only the lines the tick's first read saw, and a repeat defers (exit 0).
#   pr <url> <state> <head> <decision> merge=<mergeable>/<mss> threads=<n> reviews=<n>:<id>:<state> comments=<id>:<login> status=<json>
#                           every PR on an `in-progress`/`in-review` task, from the host: a
#                           pushed head, a merge, a close, a review decision, mergeability
#                           (UNKNOWN as-is), its unresolved review threads (a thread resolved
#                           with no new head; paged 100 at a time, PR_PAGES at most, and a read
#                           that stops short is unreadable, never a truncated count), a new
#                           review (a COMMENTED one moves no decision), a
#                           new issue comment (a reviewer's rate-limit reply is one; of the
#                           last 20 the newest that is not the repo's configured trigger,
#                           posted verbatim by an author neither its reviewer nor a Bot, nor an
#                           id `own` recorded), or a
#                           check run's or status context's state (a status's description too:
#                           a rate-limited reviewer still says SUCCESS).
#   session <id> <state> [<status>]  each `session:` on an `in-progress`/`in-review`/`blocked`
#                           task, from ONE `claude agents` listing; `sessions unavailable` when
#                           `claude` is not on PATH, so a clone without the CLI keeps its fast path.
#   qa-session <url> <id> <state>  the qa-reviewer session `qa-dispatch.sh session` recorded last at an
#                           OPEN in-review PR's head, from that same listing (`unknown` under another recorded profile):
#                           one ending with no verdict wakes step 4.
#   due <uuid> <class>      `agent-sessions.sh stop-ids` over that same listing, minus its moving
#                           age: a stop coming due with time alone is a DELTA once per crossing.
#                           `record` keeps its own session ids as `self:`, and `check` drops a
#                           `finished` line for one no task records: the last tick's own exit.
#                           Its `stalled` class reads the `pr` read's heads, which `check` and
#                           `digest` save as `<url> <state> <head> <committed> <required pending>`
#                           under AB_TICK_START/heads: removed before any read and by `record`, so a
#                           tick that fails anywhere leaves none.
#   wait-expired <url> <comment id>
#                           an OPEN PR on an `in-review` task whose repo has a `configured`
#                           reviewer (resolve-reviewer.sh --configured, exit 2 ⇒ exit 2), whose
#                           wait is its waitMinutes, else reviewerWaitMinutes, old with no later review
#                           by that login; a reviewers list asks the PR read once per reviewer.
#                           It starts at the newest of the last 20 comments that is its trigger
#                           (`own` ones too), else the newest not `own`; the id names it: a wait
#                           ending with time alone is a DELTA once per crossing.
#                           Read from the `pr` request; `record` keeps the first read's lines.
#                           A `requiredReviewers` login waits from the PR's last ready-for-review, else its createdAt, and prints
#                           `required:<login>` as the id, with no review of it at any head.
#                           TICK_DELTA_NOW (epoch) overrides the clock. Step 4's review-next.sh decides.
#   web queue               not a line: an unconsumed web-board entry (web-queue.sh pending)
#                           is an immediate DELTA, because the queue is gitignored and moves
#                           nothing above — and the tick's step 0.95 is what consumes it.
#   unparseable <path> <reason>
#                           a document whose `decisions`/`open_questions` fold-answers.sh refused
#                           (exit 3 only): skipped, named on stderr, step 2 named. `record` copies
#                           the digest's set; `check` is a DELTA on it in either fingerprint.
#   decision answered <project.md>
#                           a ` --- `-answered `decisions:` entry, an immediate DELTA: step 2
#                           owes its fold, and a tick whose tasks are all promoted has no draft
#                           to name step 2 otherwise.
#   critique owed <project.md> untriaged|not-run|unlaunched
#                           a build project's design.md critique (step 2), an immediate DELTA
#                           whatever its tasks' statuses. A paused project (project-paused.sh
#                           exit 1) defers the two dispatching kinds, `not-run` and `unlaunched`:
#                           no line until it is un-paused. `untriaged` is a PM write and stays.
#                           A set of `unlaunched` lines alone, recorded from the first read, defers.
#   taken default           not a line: an `answered_questions` entry cleared as
#                           ` --- yolo default: D<n>` whose project records no such `D<n>` is an
#                           immediate DELTA (yolo-default.sh writes both; step 2 owes the record).
#   late critique           not a line: a ready, in-progress or in-review task's untriaged or
#                           `not run` approach critique, an `early promote:` with no receipt, or
#                           the redo round a first late concern owes (merge-hold.sh concern) is an
#                           immediate DELTA: step 2 owes it, and step 4 the redo.
#   merge hold              not a line: a `hold`/`unknown` mark merge-queue.sh keeps under
#                           AB_MERGE_HOLDS for a PR still on an in-flight task is an immediate
#                           DELTA, because a default-branch run finishing moves nothing above.
#   step-4 hold             not a line: a `live` step4-hold.sh mark under AB_STEP4_HOLDS past its
#                           not-before time, its PR open or its task in flight, is an
#                           immediate DELTA and owes step 4 (step4_due); one on no in-flight task is deleted.
#   close-due <project.md>...  the all-terminal projects whose closeAfterDays has passed
#                           (close-delay.sh), printed even when empty: a close coming due with
#                           time alone is a DELTA once per crossing.
#   not-before-held <task>...  the tasks whose `not_before:` date is still ahead, printed even
#                           when empty: the day one ends is a DELTA, so the row and board re-render.
#   queue/snapshot <present|absent>
#                           the two artifacts' presence — a stamp that recreates
#                           AWAITING.md needs one full tick to populate it.
#
# WHAT IT DELIBERATELY DOES NOT SEE, stated rather than discovered: a PR body edit at
# an unchanged head (an unticked box, an edited description) and an edit to a comment
# already posted. Those defer to the next real delta — the same trade the yolo merge
# gate refuses (it re-reads at the moment of merging) but a GATED surface-only tick can
# afford, because nothing is merged on the strength of an idle verdict.
#
# `digest` IS THE SAME WALK, ENRICHED, FOR THE TICK THAT MUST NOW ORIENT. One command
# prints every live project (slug, status, autonomy, owner), every task under them
# (path, status, kind, assignee, dependency/open-question counts, criteria filled or
# not, worktree recorded or not), an `inputs waiting|arrived <project.md>` line for a project
# on `inputs: later` (project-inputs.sh), a `refine owed <task>` line per draft with no
# `acceptance_criteria` and no `open_questions`, or with an `answered_questions` stamp newer
# than its last triage or refine receipt (rebake_owed), outside a paused or inputs-waiting project
# (`check` is a DELTA on one, so a clean tree never idles past it; `record` never writes
# it), a `fold owed <task>` line per draft with a ` --- `-answered `open_questions` entry (any
# label; same `check`/`record` rule), a `resume owed <task>` line per answered hand-off no
# tagged note delivered, folded or not (handoff_owed, on disk; same rule; it names step 4),
# a `blocked stop owed <task>` line per ready or in-progress task outside a paused project whose newest
# stop note is the sweep's `blocked stop` of its `session:` (blocked_owed; same rule; it names step 4),
# a `transport close owed <task>` line per open hand-off whose stored `filed job` lines are
# all the CLI's transport error (close_open; same rule; step 4's --evidence closes it),
# an `answered close owed <task>` line when they ask only for a `Q<n>` answered since
# (answered_jobs.py; same rule, same close),
# a `design owed <project>/design.md` line per non-research
# project with a refined draft, no unrefined one and no design.md (same rule; never paused or
# inputs-waiting), a `close due <project.md>` line per all-terminal project past
# `closeAfterDays` — the only projects step 6 acts on — and every open PR's host facts — so step 1's N
# frontmatter reads and per-PR `gh` round-trips become one read. It changes NOTHING
# about what the tick may act on: the digest is the enumeration, never the judgement,
# and the tick still opens every document it acts on. A `status: done` project is
# skipped at its frontmatter in BOTH walks, exactly as the tick and write-snapshot.sh
# already skip it — nothing in a done project can need a tick. Its LAST line is
# `steps: <path>…`, the tick-step files this tick has work for (2-6 only; step 7's trigger
# is not on disk before the tick runs, so naming it would be a claim this walk cannot
# make). Empty means none; no line at all means an instance that predates the split, and
# the tick then reads every step file. Step 3 is named when dispatchable-ready.sh clears a
# task (no in-flight cap; its exit 2 fails the digest), or a ready build task's open
# questions are all `dispatch refused:` or all answered. Step 4 is named when an in-flight
# task's `pr`, `wait-expired`, `session` or `due` lines differ from the record, a non-human
# merge hold names its PR, or its session needs action; no record, an empty one, an
# `unread` PR or a PR the record lacks owe it too. The digest READS the record for this.
#
# Exit codes — only 0 permits the fast path, and it is never the default:
#   0  IDLE — matches the record; prints ONE `IDLE:` line, which IS the quiet tick's
#      whole report, so it names the next check (`--gap`, else "the next tick").
#      An `unmonitored`, `critique owed … unlaunched` or projects/ dirt set equal to the
#      record's defers until `recorded:` + 3600 s (TICK_DELTA_NOW clock) and the line names
#      it; `record --keep-recorded` (the idle path) keeps `recorded:`. No other owed line
#      defers. Reasoning: tick-cost-reduction/task-003 and task-004 (D2, D4, D14, D15).
#   1  DELTA — something moved; prints `DELTA:` lines naming what. Full tick.
#   2  cannot answer — no record, no `gh`, not a git repo, probe error. Full tick.
#   3  usage.
#
# Every `digest` stderr line also lands in a gitignored reason file under AB_TICK_START,
# truncated at digest start; `record --close` appends it to the close line (`; `-joined,
# instance-relative, 300 characters). `digest` also writes AB_TICK_START/outcome-base (HEAD's sha and
# the task docs dirty at tick open) for tick-outcome.sh, whose AB_TICK_START/facts fragment
# `record --close` appends before the usage suffix when its `tick` line names the entry closed.
#
# `record` writes `.tick-state` (gitignored, per clone — the same class as
# `.tick-lock`) and refuses (exit 2, file untouched) when it cannot compute the full
# fingerprint: a partial record would turn the next check's "match" into a lie.
#
# `record` NEVER READS THE HOST. Its `pr` lines are the ones this tick's FIRST `check` or
# `digest` saved under AB_TICK_START, so a thread an agent the tick woke resolves, or a
# merge a human makes, between that read and `record` is the next tick's DELTA instead of
# its baseline. A PR the tick never read is recorded `unread`, which no host answer matches.
#
# GENERIC PLUGIN FILE — ships inside the `loopd` plugin; no org, repo or path literals.
# Verified by tests/tick-delta.test.sh.
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/critique-receipt.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/tick-ledger.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/bounded-git.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/rebake-owed.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/task-dirt.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/stray-folder.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/not-before.sh" || exit 2

STATE_NAME="$AB_STATE_DIR"

usage() {
  echo "Usage: $(basename "$0") check|record|digest [--instance DIR] [--gap TEXT] [--keep-recorded]" >&2
  echo "       $(basename "$0") record --close TEXT [--tick ISO] [--tokens N] [--tools N] [--duration-ms N]" >&2
  echo "       $(basename "$0") record --idle [--tick-id ID] [--swept TEXT]" >&2
  echo "       $(basename "$0") ledger-target [--instance DIR]" >&2
  echo "       $(basename "$0") own <task-doc> <comment-url> [--instance DIR]" >&2
  exit 3
}

cmd="${1:-}"; [ "$#" -gt 0 ] && shift
case "$cmd" in check|record|digest|ledger-target|own) ;; *) usage ;; esac
own_task=""; own_id=""
if [ "$cmd" = own ]; then
  [ $# -ge 2 ] || usage
  own_task="$1"; own_id="$2"; shift 2
fi

inst="."
gap=""
close=""; close_set=0; tick=""; tokens=""; tools=""; ms=""
idle=0; tick_id=""; swept=""; keep_rec=0
while [ $# -gt 0 ]; do
  case "$1" in
    --idle)
      [ "$cmd" = record ] || { echo "tick-delta: --idle is a \`record\` flag" >&2; exit 3; }
      idle=1; shift ;;
    --keep-recorded)
      [ "$cmd" = record ] || { echo "tick-delta: $1 is a \`record\` flag" >&2; exit 3; }
      keep_rec=1; shift ;;
    --tick-id|--swept)
      [ "$cmd" = record ] || { echo "tick-delta: $1 is a \`record\` flag" >&2; exit 3; }
      [ $# -ge 2 ] || { echo "tick-delta: $1 needs a value" >&2; exit 3; }
      case "$1" in --tick-id) tick_id="$2" ;; --swept) swept="$2" ;; esac
      shift 2 ;;
    --close|--tick|--tokens|--tools|--duration-ms)
      [ "$cmd" = record ] || { echo "tick-delta: $1 is a \`record\` flag" >&2; exit 3; }
      [ $# -ge 2 ] || { echo "tick-delta: $1 needs a value" >&2; exit 3; }
      case "$1" in
        # The FLAG decides the path, never its value: `--close ""` is a usage error.
        --close)       close="$2"; close_set=1 ;;
        --tick)        tick="$2" ;;
        --tokens)      tokens="$2" ;;
        --tools)       tools="$2" ;;
        --duration-ms) ms="$2" ;;
      esac
      shift 2 ;;
    --instance)
      [ $# -ge 2 ] || { echo "tick-delta: --instance needs a directory" >&2; exit 3; }
      inst="$2"; shift 2 ;;
    --gap)
      [ $# -ge 2 ] || { echo "tick-delta: --gap needs an interval, e.g. 10m" >&2; exit 3; }
      # Alnum only: the IDLE line is the whole report, so nothing may add a line to it.
      case "$2" in *[![:alnum:]]*|"") echo "tick-delta: --gap takes an interval like 10m" >&2; exit 3 ;; esac
      gap="$2"; shift 2 ;;
    *) usage ;;
  esac
done
next_check="on the next tick"
[ -n "$gap" ] && next_check="in $gap"
[ -d "$inst" ] || { echo "tick-delta: no such instance directory: $inst" >&2; exit 2; }
if [ "$cmd" = ledger-target ]; then
  target="$(tick_ledger_target "$inst")" && tick_ledger_ensure "$inst" "$target" \
    || { echo "CANNOT ANSWER: no tick ledger to write under $inst ($AB_LEDGER, $AB_LEDGER_DIR/)." >&2; exit 2; }
  printf '%s\n' "$target"
  exit 0
fi
if [ "$cmd" = own ]; then
  own_pr="$(printf '%s' "${own_id%%#*}" | tr 'A-Z' 'a-z')"; own_id="${own_id##*#issuecomment-}"
  case "$own_pr" in https://*/*/*/pull/*) ;; *) own_id="" ;; esac
  case "$own_id" in ''|*[!0-9]*) echo "tick-delta: own takes the comment URL gh printed (<pr-url>#issuecomment-<id>)" >&2; exit 3 ;; esac
  k="$(ab_task_key "$own_task")" && [ -f "$inst/$k" ] \
    || { echo "tick-delta: not a task document under $inst: $own_task" >&2; exit 2; }
  own_task="$k"
  od="$inst/$AB_OWN_COMMENTS"
  mkdir -p "$od" 2>/dev/null && { [ -e "$od/.gitignore" ] || printf '*\n' > "$od/.gitignore"; } 2>/dev/null \
    && printf '%s\n%s\n' "$own_task" "$own_pr" > "$od/$own_id" 2>/dev/null \
    || { echo "tick-delta: cannot write $od/$own_id" >&2; exit 2; }
  bash "$(dirname "${BASH_SOURCE[0]}")/forge-cache.sh" drop --instance "$inst" "$own_pr" 2>/dev/null
  printf '%s\n' "$AB_OWN_COMMENTS/$own_id"
  exit 0
fi
[ "$idle" -eq 1 ] || [ "$close_set" -eq 1 ] || ab_ensure_dir "$inst"
STATE="$inst/$STATE_NAME"

REASON="$inst/$AB_TICK_START/digest-stderr"
SKIPPED="$inst/$AB_TICK_START/unparseable"
HEADS="$inst/$AB_TICK_START/heads"
START="$inst/$AB_TICK_START/pr"
DSTART="$inst/$AB_TICK_START/dirt"
FACTS="$inst/$AB_TICK_START/facts"
OBASE="$inst/$AB_TICK_START/outcome-base"
[ "$cmd" = record ] || rm -f "$HEADS" 2>/dev/null
note() {
  printf '%s\n' "$1" >&2
  [ "$cmd" = digest ] && printf '%s\n' "$1" >> "$REASON" 2>/dev/null
  return 0
}
if [ "$cmd" = digest ]; then
  mkdir -p "$inst/$AB_TICK_START" 2>/dev/null \
    && { [ -e "$inst/$AB_TICK_START/.gitignore" ] || printf '*\n' > "$inst/$AB_TICK_START/.gitignore"; } 2>/dev/null
  : > "$REASON" 2>/dev/null; : > "$SKIPPED" 2>/dev/null
fi
fail2() { note "CANNOT ANSWER: $1 — run the full tick."; exit 2; }

# --- the ledger half ---------------------------------------------------------------------
# Beside the open line, never over it. Everything here is file reads and one insert: a tick
# that cannot reach git or gh must still be able to close its own entry.
if [ "$close_set" -eq 0 ] && { [ -n "$tick" ] || [ -n "$tokens" ] || [ -n "$tools" ] || [ -n "$ms" ]; }; then
  echo "tick-delta: the usage flags go on --close, so they need one" >&2; exit 3
fi
oneline() { printf '%s' "$1" | tr '\n\t' '  ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//'; }
# A cause line the caller turns into its CANNOT ANSWER message (the walk is a subshell).
cause() { printf 'cause: %s\n' "$(oneline "$1")"; }
if [ "$idle" -eq 0 ] && { [ -n "$tick_id" ] || [ -n "$swept" ]; }; then
  echo "tick-delta: --tick-id and --swept go on --idle, so they need it" >&2; exit 3
fi
if [ "$idle" -eq 1 ]; then
  [ "$close_set" -eq 0 ] || { echo "tick-delta: --idle and --close are two different lines" >&2; exit 3; }
  swept="$(oneline "$swept")"
  case "$tick_id" in *[!A-Za-z0-9._-]*) echo "tick-delta: --tick-id takes a minted id, [A-Za-z0-9._-] only" >&2; exit 3 ;; esac
  # The swept text is agent-relayed, and the reaper parses this line: no ledger grammar, no home path.
  case "$swept" in
    *"* TICK"*|*"open:"*|*"close:"*) echo "REFUSED: --swept carries a ledger marker — pass the sweep's own lines only." >&2; exit 1 ;;
    *"~"*|*'$HOME'*|*/Users/*|*/home/*|*"${HOME:-/Users/}"*) echo "REFUSED: a ledger line carries no home path — rewrite the swept text." >&2; exit 1 ;;
  esac
  if [ -n "$tick_id" ]; then
    claimant="$(awk 'index($0, "claimant:") == 1 { sub(/^claimant:[[:space:]]*/, ""); print; exit }' "$inst/$AB_LOCK" 2>/dev/null)"
    [ "$claimant" = "$tick_id" ] || {
      echo "REFUSED: --tick-id $tick_id is not the claimant on $AB_LOCK (${claimant:-none}) — not closing another tick." >&2; exit 1; }
    window="$(tick_ledger_read "$inst")" || fail2 "could not read the tick ledger under $inst"
    if grep -F -- "$tick_id" <<<"$window" | grep -q '^\* TICK '; then
      echo "REFUSED: the tick ledger already has a TICK line for $tick_id — not double-writing." >&2; exit 1
    fi
  fi
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  target="$(tick_ledger_target "$inst" "$ts")" && tick_ledger_ensure "$inst" "$target" \
    || fail2 "no tick ledger to write under $inst ($AB_LEDGER, $AB_LEDGER_DIR/)"
  LOG="$inst/$target"
  [ -w "$LOG" ] || fail2 "no writable $LOG"
  by="$(bash "$(dirname "$0")/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"
  line="* TICK $ts by ${by:-<unknown>} idle — fingerprint unchanged (tick-delta)"
  [ -n "$tick_id" ] && line="$line · $tick_id"
  [ -n "$swept" ] && line="$line · swept: $swept"
  printf '%s\n' "$line" >> "$LOG" || fail2 "cannot append to $LOG"
  echo "idle: $ts — commit $target"
  exit 0
fi
if [ "$close_set" -eq 1 ]; then
  LC="$(dirname "$0")/ledger-close.sh"
  [ -f "$LC" ] || { echo "tick-delta: $LC is missing — the ledger close lives there." >&2; exit 2; }
  exec bash "$LC" "$close" --instance "$inst" ${tick:+--tick "$tick"} ${tokens:+--tokens "$tokens"} \
    ${tools:+--tools "$tools"} ${ms:+--duration-ms "$ms"}
fi

command -v git >/dev/null 2>&1 || fail2 "git not found"
git -C "$inst" rev-parse --verify -q HEAD >/dev/null 2>&1 || fail2 "not a git repo (or no commits)"
if [ "$cmd" = digest ]; then
  rm -f "$OBASE"
  { td="$(task_dirt "$inst")" && { printf 'head %s\n' "$(git -C "$inst" rev-parse --verify -q HEAD)"
      [ -z "$td" ] || sed 's/^/dirty /' <<<"$td"; } > "$OBASE.$$" && mv "$OBASE.$$" "$OBASE"; } 2>/dev/null || rm -f "$OBASE.$$"
fi

LISTING="$(mktemp "${TMPDIR:-/tmp}/tick-delta-sessions.XXXXXX")" || fail2 "mktemp failed"
PERR="$(mktemp "${TMPDIR:-/tmp}/tick-delta-stderr.XXXXXX")" || { rm -f "$LISTING"; fail2 "mktemp failed"; }
DIRTYZ="$(mktemp "${TMPDIR:-/tmp}/tick-delta-dirty.XXXXXX")" || { rm -f "$LISTING" "$PERR"; fail2 "mktemp failed"; }
trap 'rm -f "$LISTING" "$PERR" "$DIRTYZ"' EXIT

# --- the dirty set ----------------------------------------------------------------------
blob_at() { # <path> <X> -> the index mode:blob, `deleted` or `unmerged`
  local e
  e="$(git -C "$inst" -c core.quotePath=false ls-files -s -- ":(literal)$1" 2>/dev/null | awk -F'\t' -v p="$1" '$2 == p { split($1, f, " "); if (f[3] == 0) { print f[1] ":" f[2]; exit } }')"
  [ -n "$e" ] && { printf '%s\n' "$e"; return 0; }
  case "$2" in
    D) echo deleted ;;
    U) echo unmerged ;;
    *) git -C "$inst" ls-files -u -- "$1" 2>/dev/null | grep -q . && echo unmerged || echo deleted ;;
  esac
}
dirty_line() { # <XY> <path>
  case "$2" in *$'\n'*|*$'\t'*|'') cause "unparseable dirty row: a path with a newline or tab"; return 1 ;; esac
  local ix wt
  ix="$(blob_at "$2" "${1:0:1}")" || return 1
  if [ -L "$inst/$2" ]; then
    wt="$(readlink "$inst/$2" | tr -d '\n' | git -C "$inst" hash-object --stdin 2>/dev/null)" && [ -n "$wt" ] \
      || { cause "git hash-object failed on $2"; return 1; }
    wt="120000:$wt"
  elif [ -e "$inst/$2" ]; then
    wt="$(git -C "$inst" hash-object -- "$2" 2>/dev/null)" && [ -n "$wt" ] \
      || { cause "git hash-object failed on $2"; return 1; }
    [ -x "$inst/$2" ] && wt="100755:$wt" || wt="100644:$wt"
  else
    wt=deleted
  fi
  printf 'dirty %s %s %s\n' "$ix" "$wt" "$2"
}
dirty_set() {
  local rec xy old
  git -C "$inst" status --porcelain=v1 -z --untracked-files=no > "$DIRTYZ" 2>/dev/null \
    || { cause "git status failed — the tree cannot be judged"; return 1; }
  while IFS= read -r -d '' rec; do
    xy="${rec:0:2}"
    case "$xy" in [\ MADRCTU][\ MADRCTU]) ;; *) cause "unparseable git status row: $(oneline "$rec")"; return 1 ;; esac
    [ "${rec:2:1}" = " " ] && [ ${#rec} -gt 3 ] || { cause "unparseable git status row: $(oneline "$rec")"; return 1; }
    dirty_line "$xy" "${rec:3}" || return 1
    case "$xy" in
      R*|C*) IFS= read -r -d '' old || { cause "a rename row with no source path"; return 1; }
             dirty_line "$xy" "$old" || return 1 ;;
    esac
  done < "$DIRTYZ"
}
name_paths() { # stdin: paths -> at most five, then a count
  awk 'NF && !seen[$0]++ { if (++n <= 5) out = out (n > 1 ? ", " : "") $0 }
       END { printf "%s", out; if (n > 5) printf " (+%d more)", n - 5 }'
}
RETRY_S=3600
iso_at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; }
retry_at() { # <lines now> <the record's lines> -> the epoch a repeat wakes at; 1 wakes now
  local now rec at
  [ -f "$STATE" ] && [ -n "$1" ] || return 1
  [ "$(sort <<<"$2")" = "$(sort <<<"$1")" ] || return 1
  now="${TICK_DELTA_NOW:-$(date +%s)}"
  rec="$(grep -v '^#' "$STATE" | sed -n 's/^recorded: //p' | head -n1)"
  [[ "$rec" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
  at="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$rec" +%s 2>/dev/null || date -u -d "$rec" +%s 2>/dev/null)"
  [[ "$now" =~ ^[0-9]+$ && "$at" =~ ^[0-9]+$ ]] && [ "$at" -le "$now" ] && [ $((now - at)) -lt "$RETRY_S" ] || return 1
  echo $((at + RETRY_S))
}
projects_dirt() { awk '$1 == "dirty" { p = $0; sub(/^dirty [^ ]+ [^ ]+ /, "", p); if (p ~ /^projects\//) print }'; }
DIRTY=""
if [ "$cmd" != digest ]; then
  DIRTY="$(dirty_set)" || {
    why="$(printf '%s\n' "$DIRTY" | sed -n 's/^cause: //p' | tail -n1)"
    fail2 "could not read the dirty set: ${why:-an unnamed git error}"
  }
fi

# --- immediate deltas: a draft or an answer mid-edit is never idle ----------------------
# Checked before any fingerprint; the same dirt a full tick's first read saw and recorded defers.
deferred=""
if [ "$cmd" = check ]; then
  pdl="$(printf '%s\n' "$DIRTY" | projects_dirt)"
  if [ -n "$pdl" ]; then
    [ -e "$START" ] || [ -e "$DSTART" ] || { mkdir -p "$(dirname "$DSTART")" \
      && { [ -e "$(dirname "$DSTART")/.gitignore" ] || printf '*\n' > "$(dirname "$DSTART")/.gitignore"; } \
      && printf '%s\n' "$pdl" > "$DSTART"; } 2>/dev/null
    pd="$(sed 's/^dirty [^ ]* [^ ]* //' <<<"$pdl")"
    if ra="$(retry_at "$pdl" "$(grep -v '^#' "$STATE" 2>/dev/null | projects_dirt)")"; then
      deferred="; tracked files dirty under projects/ ($(name_paths <<<"$pd")), retried at $(iso_at "$ra")"
    else
      echo "DELTA: tracked files are dirty under projects/ ($(name_paths <<<"$pd")) — someone is mid-edit (an appended answer looks exactly like this)."
      exit 1
    fi
  fi
fi

# --- the untracked set under projects/: per file, by path and content -------------------
untracked_set() {
  local p h
  git -C "$inst" ls-files --others --exclude-standard -z -- projects > "$DIRTYZ" 2>/dev/null \
    || { cause "git ls-files failed — the tree cannot be judged"; return 1; }
  while IFS= read -r -d '' p; do
    h=""
    [ -L "$inst/$p" ] || h="$(git -C "$inst" hash-object -- "$p" 2>/dev/null)" || h=""
    p="${p//$'\n'/?}"
    printf 'untracked %s %s\n' "${h:-unhashed}" "${p//$'\t'/?}"
  done < "$DIRTYZ" | LC_ALL=C sort
}
UNTRACKED="$(untracked_set)" || fail2 "could not read the untracked set: $(sed -n 's/^cause: //p' <<<"$UNTRACKED" | tail -n1)"

# --- the walk ---------------------------------------------------------------------------
# One line per fact, deterministic order. The PROBE lines are the fingerprint —
# comparison is line-for-line, so a mismatch can NAME what moved. The DIGEST is the same
# walk with the enrichment the orienting tick needs; the two share one traversal so they
# cannot drift about which documents exist.

fmfirst() { # <file> <key> — the first `key:`'s scalar value
  sed -n "s/^$2:[[:space:]]*\([^[:space:]].*\)/\1/p" "$1" | head -n1
}
# The first `key:` list — `[ ... ]` on one line or across several, or a `- item` block.
# Quote-aware: a `]` or `,` inside a quoted entry neither ends the list nor splits it.
# `text` prints the list up to its closing `]`; `count` prints its number of ELEMENTS.
fmlist() { # <file> <key> <text|count>
  awk -v key="$2" -v mode="$3" '
    function scan(s,   i, c) {
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q != "") { if (c == "\\" && q == "\"") i++; else if (c == q) q = ""; continue }
        if (c == "\"" || c == "\047") { q = c; seen = 1 }
        else if (c == "]") { done = 1; return i - 1 }
        else if (c == ",") { if (seen) n++; seen = 0 }
        else if (c !~ /[[:space:]]/) seen = 1
      }
      return length(s)
    }
    function emit(s) { if (mode == "text") print s }
    state == "" && index($0, key ":") == 1 {
      rest = substr($0, length(key) + 2); sub(/^[[:space:]]+/, "", rest)
      if (substr(rest, 1, 1) == "[") { state = "flow"; rest = substr(rest, 2); emit(substr(rest, 1, scan(rest))) }
      else if (rest == "" || substr(rest, 1, 1) == "#") state = "block"
      else { n = 1; exit }
      if (done) exit
      next
    }
    state == "flow" { if (/^---[[:space:]]*$/) exit; emit(substr($0, 1, scan($0))); if (done) exit; next }
    state == "block" { if (/^[[:space:]]*-([[:space:]]|$)/) { n++; emit($0); next }; if (/^[[:space:]]*$/) next; exit }
    END { if (seen) n++; if (mode == "count") print n + 0 }
  ' "$1"
}
fmcount() { fmlist "$1" "$2" count; } # <file> <key>
# Every PR URL in the first `pr:` — a scalar, `[ … ]` on one line or several, or a `- url`
# block. The block form read as no PR at all, so its task's merge never reached a tick.
fmprs() { # <file>
  { grep -m1 '^pr:' "$1"; fmlist "$1" pr text; } 2>/dev/null \
    | grep -oE 'https://[^]"'"'"'[:space:],]+/pull/[0-9]+' | sort -u || true
}

# THE `steps:` LINE. The tick's prompt is split into a core and one file per step under
# `tick-steps/`; a step file is read only when this tick has work for it, and this is where
# that is decided from state the walk already read. Steps 2-6 only: step 7's trigger (a
# merge reflected, or a due sweep) is not on disk before the tick runs, and naming it here
# would be a claim this walk cannot make.
_d="$(dirname "${BASH_SOURCE[0]}")"; if [ -L "$_d" ] && [ ! -f "$(dirname "$_d")/VERSION" ]; then _t="$(readlink "$_d")"; case "$_t" in /*) _d="$_t" ;; *) _d="$(dirname "$_d")/$_t" ;; esac; fi
STEPS_DIR="$(cd "$_d/../tick-steps" 2>/dev/null && pwd || true)"
step2=0 step3=0 step4=0 step5=0 step6=0

# A ` --- `-answered entry inside the open_questions block. The digest's `q=` count says
# how many questions there are and never whether one has been answered, which is the only
# thing that names step 2 on a task that is not a draft.
# Read through fold-answers.sh's parser, the one reader of this shape that round-trips.
# Exit 2 is UNKNOWN, not "no": the caller poisons the fingerprint on it rather than let a
# parser it could not run read as a task with nothing answered.
FOLD="$(dirname "${BASH_SOURCE[0]}")/fold-answers.sh"
DESIGN_INPUTS="$(dirname "${BASH_SOURCE[0]}")/design-inputs.sh"
CKPT="$(dirname "${BASH_SOURCE[0]}")/continue-checkpoint.sh"
CLOSE_DELAY="$(dirname "${BASH_SOURCE[0]}")/close-delay.sh"
OGATE="$(dirname "${BASH_SOURCE[0]}")/owner-gate.sh"
DEPRES="$(dirname "${BASH_SOURCE[0]}")/dep-resolve.sh"
DEPAWK="$(dirname "${BASH_SOURCE[0]}")/lib/dep-resolve.awk"
DEP_SHOWN='^[A-Za-z0-9._/-]{1,120}$'
INPUTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/project-inputs.sh"   # absolute: it runs from the instance root
# `inputs: later` (project-inputs.sh): 1 WAITING keeps the project's drafts from naming step 2
# — refine has nothing to do until its files land — and 3 ARRIVED names step 2, which owes
# the release. The grep is the cheap pre-filter: a project without the key forks nothing,
# and a missing script or any other exit reads as ready, the behaviour before the key.
inputs_state() { # <project.md> -> waiting | arrived | ready
  grep -qE "^inputs:[[:space:]]*[\"']?later" "$1" 2>/dev/null && [ -f "$INPUTS" ] || { echo ready; return; }
  ( cd "$inst" && bash "$INPUTS" "$1" ) >/dev/null 2>&1
  case $? in 1) echo waiting ;; 3) echo arrived ;; *) echo ready ;; esac
}
PAUSED="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/project-paused.sh"
# A project's kind, YAML quotes and leading space off: `kind: "research"` is research. An
# omitted kind prints nothing, which every caller reads as build (the schema's default).
pkind() { fmfirst "$1" kind | tr -d "\"'" | sed 's/^[[:space:]]*//' | grep -oE '^[a-z]+'; }
VFACTS="$(dirname "${BASH_SOURCE[0]}")/verified-facts.sh"
# Asked once per project, and only when it has an unrefined draft. Exit 1 alone is paused:
# a gate that cannot answer counts as active, so the doubt costs a full tick, never a refine.
paused_now() { # reads/sets $held and $prel for the project being walked
  [ -n "$held" ] || { ( cd "$inst" && bash "$PAUSED" "$prel" ) >/dev/null 2>&1; [ $? = 1 ] && held=yes || held=no; }
  [ "$held" = yes ]
}
# A REFINED draft names step 2 only for work step 2 owes it: a critique to triage or re-run,
# a build fact check never written, the project's design.md not yet drawn, or a build draft
# with no critique receipt at all: a critique that found no free slot waits for that.
draft_owes() { # <task> <project dir/> -> 0 owes
  local k; k="$(fmfirst "$1" kind)"; [ -n "$k" ] || k="$(fmfirst "${2}project.md" kind)"
  [ "${k%% *}" != research ] && [ "$(fmcount "$1" advisor_notes)" = 0 ] && return 0
  untriaged "$1"; [ $? = 1 ] || return 0
  rerun_owed "$1"; [ $? = 1 ] || return 0
  bash "$VFACTS" --presence "$1" >/dev/null 2>&1; case $? in 1) return 0 ;; 5) return 1 ;; esac
  [ ! -f "${2}design.md" ]
}
ready_held() { # <task> <project dir/> -> 0 owes step 3
  local k q
  k="$(fmfirst "$1" kind | tr -d "\"'")"; [ -n "$k" ] || k="$(pkind "${2}project.md")"
  case "${k%% *}" in ''|build) ;; *) return 1 ;; esac
  [ "$(fmcount "$1" open_questions)" -gt 0 ] || return 1
  q="$(bash "$FOLD" --list "$1" open_questions 2>/dev/null | grep .)" || return 1
  ! grep -qvF 'dispatch refused:' <<<"$q" || ! grep -qvF -- ' --- ' <<<"$q"
}
keyed() { # <kind> <lines> <key> -> the <kind> lines whose second field is <key> (`due`: starts with it)
  K="$1" V="$3" awk '$1 == ENVIRON["K"] && ($2 == ENVIRON["V"] || (ENVIRON["K"] == "due" && index($2, ENVIRON["V"]) == 1))' <<<"$2"
}
sline() { # <lines> <sid>
  grep -qx 'sessions unavailable' <<<"$1" && { echo 'sessions unavailable'; return; }
  keyed session "$1" "$2"
}
step4_due() { # <pr lines>; stdin `<status> <task> <sid|-> <url>…` -> `<kind> <key>` per live, due step4-hold.sh mark; 1 bad clock
  local prl="$1" lv now m kind key nb st u
  lv="$(cat)"; now="${TICK_DELTA_NOW:-$(date +%s)}"
  case "$now" in ''|*[!0-9]*) return 1 ;; esac
  for m in "$inst/$AB_STEP4_HOLDS"/*; do
    [ -f "$m" ] || continue
    IFS=$'\t' read -r kind key nb _ st < "$m" || continue
    case "$kind" in
      unread|quota)
        u="$(K="/${key%#*}/pull/${key##*#}" awk '{ for (i = 4; i <= NF; i++) if (index(tolower($i) " ", tolower(ENVIRON["K"]) " ")) { print $i; exit } }' <<<"$lv")"
        [ -n "$u" ] || { rm -f "$m"; continue; }
        case "$(keyed pr "$prl" "$u" | awk '{ print $3 }')" in MERGED|CLOSED) continue ;; esac ;;
      evidence|draft|unknown) T="${key%@*}" awk '$2 == ENVIRON["T"] { f = 1 } END { exit !f }' <<<"$lv" || { rm -f "$m"; continue; } ;;
      *) continue ;;
    esac
    [ "$st" = live ] || continue
    case "$nb" in ''|*[!0-9]*) ;; *) [ "$now" -ge "$nb" ] || continue ;; esac
    printf '%s %s\n' "$kind" "$key"
  done
  return 0
}
owes4() { # <the walk's pr, wait-expired, session and due lines>; stdin `<status> <task> <sid|-> <url>…` -> 0 owed
  local now="$1" rec="" st t sid urls u o n m mst mrepo mpr lv
  lv="$(cat)"
  n="$(step4_due "$now" <<<"$lv")" || return 0
  [ -z "$n" ] || return 0
  [ -f "$STATE" ] && rec="$(grep -v '^#' "$STATE" | grep -Ev '^(recorded|self):')"
  while read -r st t sid urls; do
    [ -n "$st" ] || continue
    if [ -z "$rec" ]; then
      [ "$st" != blocked ] || [ "$sid" != - ] && return 0
      continue
    fi
    if [ "$sid" = - ]; then
      [ "$st" = in-progress ] && return 0
    else
      n="$(sline "$now" "$sid")"
      if [ "$st" = in-progress ]; then
        case "$n" in "session $sid working"|"session $sid working "*) ;; *) unknown_open "$inst/$t" "$sid" || return 0 ;; esac
      else
        [ "$n" = "$(sline "$rec" "$sid")" ] || return 0
        case "$n" in "session $sid blocked"|"session $sid blocked "*) return 0 ;; esac
        o="$(grep -oE '(stalled stop|prompt stall stop|blocked stop|woke|resumed) [0-9a-f-]{8,}' "$inst/$t" 2>/dev/null | tail -n1)"
        case "$o" in "stalled stop "*|"prompt stall stop "*|"blocked stop "*) return 0 ;; ?*) case "${o##* }" in "$sid"*) return 0 ;; esac
                                                        case "$sid" in "${o##* }"*) return 0 ;; esac ;; esac
      fi
      [ "$(keyed due "$now" "$sid")" = "$(keyed due "$rec" "$sid")" ] || return 0
    fi
    for u in $urls; do
      o="$(keyed pr "$rec" "$u")"
      [ -n "$o" ] && [ "$o" != "pr $u unread" ] && [ "$o" = "$(keyed pr "$now" "$u")" ] || return 0
      [ "$(keyed wait-expired "$now" "$u")" = "$(keyed wait-expired "$rec" "$u")" ] || return 0
      [ "$(keyed qa-session "$now" "$u")" = "$(keyed qa-session "$rec" "$u")" ] || return 0
      for m in "$inst/$AB_MERGE_HOLDS"/*; do
        [ -f "$m" ] || continue
        IFS=$'\t' read -r _ _ mst mrepo mpr _ < "$m" || continue
        [ "$mst" = human ] && continue
        printf '%s \n' "$u" | grep -qiF "/$mrepo/pull/$mpr " && return 0
      done
    done
  done <<<"$lv"
  return 1
}
stacked_owed() { # -> 0 when a dependency `dispatchable-ready.sh --wanted` names has no stacked.sh line under an hour
  local w; w="$(bash "$DREADY" --instance "$inst" --wanted 2>/dev/null)" && [ -n "$w" ] || return 1
  { cat "$inst/$AB_TICK_COST/stackable" 2>/dev/null; printf '\n--\n'; printf '%s\n' "$w"; } | awk -v now="$(date +%s)" '
    $0 == "--" { d = 1; next } !d { if (now - $NF <= 3600) seen[$2] = 1; next } NF == 3 && !($3 in seen) { o = 1 } END { exit !o }'
}
SESS="$(dirname "${BASH_SOURCE[0]}")/agent-sessions.sh"
SHIM="$(dirname "${BASH_SOURCE[0]}")/core-shim.sh"
FORGE_PR="$(dirname "${BASH_SOURCE[0]}")/forge-pr.sh"
tick_id() { # the claimant of the held tick lock, `-` when none: the forge cache's key
  awk '!/^#/ && index($0, "claimant:") == 1 { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' "$inst/$AB_LOCK" 2>/dev/null \
    | grep -xE 'tick-[0-9]{8}T[0-9]{6}Z-[0-9a-z]+' || echo -
}
RESOLVE_REVIEWER="$(dirname "${BASH_SOURCE[0]}")/resolve-reviewer.sh"
REVIEW_CONFIG="$(dirname "${BASH_SOURCE[0]}")/resolve-review-config.sh"
MHOLD="$(dirname "${BASH_SOURCE[0]}")/merge-hold.sh"
# Only the parser's exit 3 (a list it refused) is 3 here — skip-and-name; anything else is 2.
# No cheap ` --- ` grep first: an answered entry in a list the parser refuses must be named.
answered_open() { # <file> -> 0 answered · 1 not · 2 cannot run · 3 unparseable; reason in $PERR
  local parsed rc
  parsed="$(bash "$FOLD" --list "$1" open_questions 2>"$PERR")"; rc=$?
  case $rc in 0) ;; 3) return 3 ;; *) return 2 ;; esac
  grep -qF -- ' --- ' <<<"$parsed"
}
perr() { sed -n '1s/^fold-answers: //p' "$PERR" 2>/dev/null; }
# `session-handoff.sh --owed` read from disk alone, without the session's state, which step 4
# still asks it for: the latest hand-off names the task's session, its `Q<n>: do:` entry is
# answered in either list, and no delivery note follows it. What `--owed` refuses (a chore,
# a QA `done`/`accept`, no `* DISPATCH` role, a replaced session) is not owed here either.
close_open() { # <task> -> `transport` or `answered`: what closes an open hand-off's stored jobs with no read · 1 nothing
  local h open any=""
  for h in $(grep -oE 'needs handed off [0-9a-f-]+ · hand-off [0-9a-f]{8}-[0-9a-f]{8}' "$1" | awk '{ print $NF }'); do
    [ -f "$inst/$AB_HANDOFFS/$h.txt" ] && any=1
  done
  [ -n "$any" ] || return 1
  open="$(bash "$FOLD" --list "$1" open_questions 2>/dev/null)" || return 1
  PYTHONPATH="$(dirname "${BASH_SOURCE[0]}")" python3 - "$inst/$AB_HANDOFFS" "$open" "$1" <<'PY'
import os, re, sys
from answered_jobs import stored
from transport_error import stored_transport_only
store, open_q, task = sys.argv[1:4]
for e in open_q.splitlines():
    m = re.match(r"Q\d+: do: (?:finish the agent's|chore) hand-off ([0-9a-f]{8}-[0-9a-f]{8})\b", e)
    if not m or " --- " in e:
        continue
    why = "transport" if stored_transport_only(os.path.join(store, m.group(1) + ".txt")) else "answered" if stored(task, store, m.group(1)) else ""
    if why:
        print(why); sys.exit(0)
sys.exit(1)
PY
}
unknown_open() { # <task> <session> -> 0 an unanswered `do: session unknown` entry (park-session.sh) names that session
  grep -qF "do: session unknown ${2:0:8}" "$1" 2>/dev/null \
    && bash "$FOLD" --list "$1" open_questions 2>/dev/null | grep -vF ' --- ' | grep -qF "do: session unknown ${2:0:8}"
}
blocked_owed() { # <task> <status> -> 0 a ready or in-progress task whose newest stop, woke, resumed or fresh round note is a `blocked stop` of its `session:`
  local o sid
  case "$2" in ready|in-progress) grep -qF ' blocked stop ' "$1" || return 1 ;; *) return 1 ;; esac
  sid="$(fmfirst "$1" session | sed 's/#.*$//' | tr -d "\"' \r")"; [ -n "$sid" ] || return 1
  o="$(grep -oE '(stalled stop|prompt stall stop|blocked stop|woke|resumed|fresh round (for|not spawned for)) [0-9a-f-]{8,}' "$1" | tail -n1)"
  case "$o" in "blocked stop "*) ;; *) return 1 ;; esac
  case "${o##* }" in "$sid"*) return 0 ;; esac
  case "$sid" in "${o##* }"*) return 0 ;; esac
  return 1
}
handoff_owed() { # <task> -> 0 owed · 1 not; a list the parser cannot read is owed
  local sid open ans
  case "$(fmfirst "$1" status | tr -d "\"'")" in done|cancelled) return 1 ;; esac
  sid="$(fmfirst "$1" session | sed 's/#.*$//' | tr -d "\"' \r")"; [ -n "$sid" ] || return 1
  open="$(bash "$FOLD" --list "$1" open_questions 2>/dev/null)" || return 0
  ans="$(bash "$FOLD" --list "$1" answered_questions 2>/dev/null)" || return 0
  PYTHONPATH="$(dirname "${BASH_SOURCE[0]}")" python3 - "$1" "$sid" "$open" "$ans" "$(fmfirst "$1" assignee | sed 's/#.*$//' | tr -d "\"' \r")" "$(fmfirst "$1" status | tr -d "\"' \r")" <<'PY'
import re, sys
from answered_jobs import resume_text
path, sid, open_q, answered, assignee, status = sys.argv[1:7]
notes, last = open(path, encoding="utf-8").read().split("\n"), None
def fresh_held():  # the open refusal entry or the cap of a fresh round: nothing to deliver until the owner moves
    if any(" --- " not in e and re.search(r"(^| · )Q\d+: do: session unknown " + sid[:8], e) for e in open_q.splitlines()):
        return "session-unknown-open"
    marks = [m for l in notes for m in re.finditer(r"fresh round (for|refused|not spawned for) ([0-9a-f]{8})[0-9a-f-]{28}(?: · (Q\d+))?", l)]
    if not marks or marks[-1].group(2) != sid.split("-")[0]:
        return ""
    kind, _, qn = marks[-1].groups()
    if kind == "not spawned for" and status == "blocked":
        return "fresh-round-capped"
    if kind == "refused" and qn and any(re.search(r"(^| · )" + qn + ": dispatch refused: ", e) and " --- " not in e for e in open_q.splitlines()):
        return "dispatch-refused-open"
    return ""
if fresh_held():
    sys.exit(1)
for i, l in enumerate(notes):
    m = re.search(r"needs handed off ([0-9a-f-]+) · hand-off ([0-9a-f]{8}-[0-9a-f]{8}) · (Q\d+)", l)
    if m:
        last = (i, m.group(1), m.group(2), m.group(3))
if not last:
    sys.exit(1)
i, uuid, hid, q = last
if uuid.split("-")[0] != sid.split("-")[0]:
    sys.exit(1)
delivered = r"\b(woke|resumed|dispatched) [0-9a-f-]{8,} for hand-off " + re.escape(hid) + r"(?![0-9a-f-])"
if any(re.search(delivered + r"|\bresume launched\b|\bspawned; session id unresolved\b", l) for l in notes[i + 1:]):
    sys.exit(1)
for e in answered.splitlines() + open_q.splitlines():
    body = re.sub(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ", "", e, count=1)
    head, sep, ans = body.rpartition(" --- ")
    if not (body.startswith(q + ": do: ") and hid in body and sep and ans.strip()):
        continue
    if body.startswith(q + ": do: chore "):
        sys.exit(1)
    roles = [m.group(1) for m in (re.match(r"\* DISPATCH \S+ · ([^ ·]+) ·", l) for l in notes[:i]) if m]
    qa = roles and roles[-1] == "qa-reviewer"
    done = ans.strip() in ("done", "accept", "closed: transport error, no owner job") and resume_text(path, hid, ans.strip()) == ans.strip()
    sys.exit(1 if not roles or (qa and (not assignee or done)) else 0)
sys.exit(1)
PY
  [ $? != 1 ]
}

# NO DIRECTORY IS NOT AN EMPTY LINE. `steps:` with nothing after it means "this tick has
# work for no step"; a tick-steps directory the walk cannot find means the opposite, and
# the core's "any digest exit but 0 ⇒ read ALL of them" is the rule that then applies.
steps_line() {
  [ -n "$STEPS_DIR" ] && [ -d "$STEPS_DIR" ] || return 1
  local out=""
  [ "$step2" = 1 ] && out="$out $STEPS_DIR/step-2-refine-drafts.md"
  [ "$step3" = 1 ] && out="$out $STEPS_DIR/step-3-dispatch.md"
  [ "$step4" = 1 ] && out="$out $STEPS_DIR/step-4-advance.md"
  [ "$step5" = 1 ] && out="$out $STEPS_DIR/step-5-reflect-merges.md"
  [ "$step6" = 1 ] && out="$out $STEPS_DIR/step-6-close-projects.md"
  printf 'steps:%s\n' "$out"
}

PR_RE='[A-Z]+ [0-9a-f]+ [A-Z_]+ merge=[A-Z_]+/[A-Z_]+ threads=[0-9]+ reviews=[0-9]+:[^ ]+:([A-Z_]+|-) comments=[^ :]+:[^ :]+ status=\[.*\]'
own_ids() { # <pr url> -> the ids `own` recorded on it, space-separated; nothing at all when any of the set is unreadable
  local d="$inst/$AB_OWN_COMMENTS" u f ids=""
  u="$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
  [ -d "$d" ] || return 0
  [ -r "$d" ] && [ -x "$d" ] || return 0
  for f in "$d"/*; do
    [ -e "$f" ] || continue
    [ -f "$f" ] && [ -r "$f" ] || return 0
    case "${f##*/}" in *[!0-9]*) continue ;; esac
    [ "$(sed -n 2p "$f" 2>/dev/null)" = "$u" ] && ids="$ids ${f##*/}"
  done
  printf '%s' "${ids# }"
}
WCACHE=$'\n'; WAITM=""; WMODES=$'\n'
wait_login() { # <owner>/<repo> -> WROWS (`<login>\t<trigger>\t<waitMinutes>` per configured reviewer, `-\t\t` for none or `qa`; a `slack:#<channel>` trigger as slack-trigger.sh's marker comment), `<login>\trequired\t` per requiredReviewers login), WLOGIN and WTRIG its first, WMODE all|first; 1 unreadable
  local k l rc m
  k="$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
  case "$WCACHE" in *$'\n'"$k"$'\t'*) l="${WCACHE#*$'\n'"$k"$'\t'}"; l="${l%%$'\n'*}" ;;
    *)
      l=-$'\t'$'\t'; rc=1
      if grep -qs '"requiredReviewers"' "$inst/instance.config.json"; then
        l="$(bash "$RESOLVE_REVIEWER" --instance "$inst" --required "$1" 2>"$PERR")"; rc=$?
        case $rc in
          0) l="$(printf '%s\n' "$l" | awk '{ printf "%s%s\trequired\t", (n++ ? "\036" : ""), $1 }')" ;;
          1) l=-$'\t'$'\t' ;;
          *) cause "resolve-reviewer.sh exit $rc for $1: $(head -n1 "$PERR")"; return 1 ;;
        esac
      fi
      if [ "$rc" = 1 ] && grep -qs '"reviewers"' "$inst/instance.config.json"; then
        l="$(bash "$SHIM" --instance "$inst" --script scripts/tick-delta.sh reviewer --configured "$1" -- \
               bash "$RESOLVE_REVIEWER" --instance "$inst" --configured "$1" 2>"$PERR")"; rc=$?
        case $rc in
          0) l="$(printf '%s\n' "$l" | awk -F '\t' '$1 == "configured" { if ($3 ~ /^slack:#/) $3 = "<!-- loopd:slack-trigger " substr($3, 7) " -->"
                 printf "%s%s\t%s\t%s", (n++ ? "\036" : ""), $2, $3, ($4 == "-" ? "" : $4) }')"
             [ -n "$l" ] || l=-$'\t'$'\t' ;;
          1) l=-$'\t'$'\t' ;;
          *) cause "resolve-reviewer.sh exit $rc for $1: $(head -n1 "$PERR")"; return 1 ;;
        esac
      fi
      WCACHE="$WCACHE$k"$'\t'"$l"$'\n' ;;
  esac
  WROWS="$(printf '%s' "$l" | tr '\036' '\n')"
  IFS=$'\t' read -r WLOGIN WTRIG _ <<<"$WROWS"
  WMODE=all
  [ "$WTRIG" != required ] || return 0
  case "$l" in *$'\036'*)
    case "$WMODES" in *$'\n'"$k="*) m="${WMODES#*$'\n'"$k="}"; WMODE="${m%%$'\n'*}" ;;
      *) WMODE="$(bash "$RESOLVE_REVIEWER" --instance "$inst" --mode "$1" 2>"$PERR")" \
           || { cause "resolve-reviewer.sh --mode failed for $1: $(head -n1 "$PERR")"; return 1; }
         WMODES="$WMODES$k=$WMODE"$'\n' ;;
    esac ;;
  esac
}
wait_expired() { # <url> <login> "<comment id> <comment epoch> <review login> <review epoch>" [<wait minutes>] -> appends to $wout
  local cid cat rl rat now w="${4:-}"
  read -r cid cat rl rat <<<"$3"
  case "$cat" in ''|*[!0-9]*)
    case "$cid" in required:*) cause "gh PR query for $1 answered no readable start of the review wait"; return 1 ;; esac
    return 0 ;;
  esac
  case "$cid $rat" in *' '|*' '*[!0-9]*) ;; required:*) return 0 ;; *) [ "$rl" = "$2" ] && [ "$rat" -gt "$cat" ] && return 0 ;; esac
  if [ -z "$w" ] && [ -z "$WAITM" ]; then
    WAITM="$(bash "$REVIEW_CONFIG" --instance "$inst" reviewerWaitMinutes 2>"$PERR")" \
      || { cause "resolve-review-config.sh could not read reviewerWaitMinutes: $(head -n1 "$PERR")"; return 1; }
  fi
  now="${TICK_DELTA_NOW:-$(date +%s)}"
  case "$now" in ''|*[!0-9]*) cause "TICK_DELTA_NOW is not an epoch: $now"; return 1 ;; esac
  [ $((now - cat)) -ge $((${w:-$WAITM} * 60)) ] && wout="${wout}wait-expired $1 $cid"$'\n'
  return 0
}

fingerprint() { # <probe|digest>
  local mode="$1"
  printf 'head %s\n' "$(git -C "$inst" rev-parse HEAD)"

  [ -f "$inst/$AB_AWAITING" ]   && printf 'queue present\n'    || printf 'queue absent\n'
  [ -f "$inst/$AB_SNAPSHOT" ] && printf 'snapshot present\n' || printf 'snapshot absent\n'

  local p d pst f st prs live="" nready=0 urls="" rvurls=" " ntask nterm closable="" cdue="" cdv wtp sid sids="" ipsids="" dl redraw mapped b inw rc r rel bad="" held prel ao nref unref why pw poo tov co
  skip() { # <instance-relative path> <reason>
    case "$bad" in *"|$1|"*) return 0 ;; esac
    bad="$bad|$1|"; step2=1
    printf 'unparseable %s %s\n' "$1" "$(oneline "$2")"
    note "unparseable $1 $(oneline "$2")"
    # Written as found, not after the walk: a digest that fails later still hands `record` its set.
    [ "$cmd" = digest ] && printf 'unparseable %s %s\n' "$1" "$(oneline "$2")" >> "$SKIPPED" 2>/dev/null
    return 0
  }
  local ov oo
  whose() { # <instance-relative path> -> $ov verdict, $oo owner; 1 when owner-gate.sh cannot answer
    ov=mine; oo=-
    ab_is_bundle "$inst" || return 0
    local row
    row="$(bash "$OGATE" --instance "$inst" --offline "$1" 2>"$PERR")" \
      || { cause "owner-gate.sh could not answer for $1: $(head -n1 "$PERR")"; return 1; }
    IFS=$'\t' read -r ov oo _ <<<"$row"
    case "$ov" in mine|covered|theirs-live|theirs-absent) ;; *) cause "owner-gate.sh answered no verdict for $1"; return 1 ;; esac
    [ "$ov" = mine ] || [ "$oo" != - ] || printf 'unresolved-owner %s\n' "$1"
  }
  held_deps() { # <task> -> `held-dep <task> <dep> <owner>` per another owner's unfinished dependency, `held unresolvable` per entry dep-resolve.sh cannot resolve
    local e t out rc i=0 es=()
    while IFS= read -r e; do [ -n "$e" ] && es+=("$e"); done <<<"$(fmlist "$1" depends_on text | sed 's/^depends_on://; s/#.*//; s/^[[:space:]]*-//' | tr -d "[]\"'" | tr ', ' '\n\n')"
    [ ${#es[@]} -gt 0 ] || return 0
    out="$(bash "$DEPRES" "$1" "${es[@]}" 2>"$PERR")"; rc=$?
    [ "$rc" -le 1 ] || { cause "dep-resolve.sh could not read ${1#"$inst"/}"; return 1; }
    while IFS= read -r t; do
      e="${es[$i]}"; i=$((i + 1))
      [[ "$e" =~ $DEP_SHOWN ]] || e=malformed
      case "$t" in unresolvable\ *) printf 'held unresolvable %s %s %s\n' "${1#"$inst"/}" "$e" "$(oneline "${t#unresolvable }")"; continue ;; esac
      t="${t#/}"
      case "$(sed -n 's/^status:[[:space:]]*\([A-Za-z-]*\).*/\1/p' "$inst/$t" | head -n1)" in done|cancelled) continue ;; esac
      whose "$t" || return 1
      case "$ov" in mine|covered) ;; *) printf 'held-dep %s %s %s\n' "${1#"$inst"/}" "$t" "$oo" ;; esac
    done <<<"$out"
  }
  chain_input() { # <slug> -> `K <task>` per bundle task, `N <task>` per unfinished one of <slug>, `E <task> <entry>` per its dependency, `C <ids>` per `# Notes` chain bullet
    local f st
    for f in "$inst"/projects/*/tasks/*.md; do [ -f "$f" ] && printf 'K\t%s\n' "${f#"$inst"}"; done
    for f in "$inst/projects/$1/tasks/"*.md; do
      [ -f "$f" ] || continue
      st="$(fmfirst "$f" status | grep -oE '^[A-Za-z-]+')"
      [ "$st" = done ] || [ "$st" = cancelled ] && continue
      printf 'N\t%s\n' "${f#"$inst"}"
      { bash "$FOLD" --list "$f" depends_on 2>/dev/null || true; } | awk -v n="${f#"$inst"}" 'NF { print "E\t" n "\t" $0 }'
    done
    awk -v head="chain $1 " '
      /^# / { notes = ($0 ~ /^# Notes[[:space:]]*$/); next }
      notes && /^\* / && (i = index($0, head)) {
        t = substr($0, i + length(head)); sub(/ — .*/, "", t); sub(/^[0-9]+ /, "", t); print "C\t" t
      }' "$inst/projects/$1/project.md" 2>/dev/null || true
  }
  chain_line() { # <slug> -> `chain <slug> <length> <ids>`: the longest path of more than 3 unfinished tasks holding an edge no `# Notes` chain bullet names
    local slug="$1" c
    c="$(chain_input "$slug" | awk -F '\t' -v slug="$slug" "$(cat "$DEPAWK")"'
      function stem(n,   x) { x = n; sub(/.*\//, "", x); sub(/\.md$/, "", x); return x }
      function all(n,   i, k, d, l, b, bn) {
        if (n in m0) return m0[n]
        if ((n, 0) in busy) return 0
        busy[n, 0] = 1; b = 0; bn = ""
        k = split(deps[n], d, "\t")
        for (i = 2; i <= k; i++) if (d[i] in node) { l = all(d[i]); if (l > b || (l == b && d[i] < bn)) { b = l; bn = d[i] } }
        delete busy[n, 0]; p0[n] = bn; m0[n] = b + 1; return m0[n]
      }
      function fresh(n,   i, k, d, l, s, b, bn, bs) {
        if (n in m1) return m1[n]
        if ((n, 1) in busy) return 0
        busy[n, 1] = 1; b = 0; bn = ""; bs = 0
        k = split(deps[n], d, "\t")
        for (i = 2; i <= k; i++) {
          if (!(d[i] in node)) continue
          if ((stem(d[i]), stem(n)) in judged) { l = fresh(d[i]); s = 1 } else { l = all(d[i]); s = 0 }
          if (l > 0 && (l > b || (l == b && d[i] < bn))) { b = l; bn = d[i]; bs = s }
        }
        delete busy[n, 1]; p1[n] = bn; s1[n] = bs; m1[n] = (b ? b + 1 : 0); return m1[n]
      }
      $1 == "K" { known[$2] = 1; next }
      $1 == "N" { node[$2] = 1; order[++nn] = $2; next }
      $1 == "E" { r = dep_resolve($3, slug, known); if (r !~ /^unresolvable /) deps[$2] = deps[$2] "\t" r; next }
      $1 == "C" { k = split($2, t, " "); for (i = 1; i < k; i++) judged[t[i], t[i + 1]] = 1 }
      END {
        for (i = 1; i <= nn; i++) { l = fresh(order[i]); if (l > top || (l == top && order[i] < tail)) { top = l; tail = order[i] } }
        if (top <= 3) exit
        for (n = tail; n != ""; ) {
          ids = (ids == "" ? stem(n) : stem(n) " " ids)
          if (st) n = p0[n]; else { st = !s1[n]; n = p1[n] }
        }
        print top " " ids
      }')" || { cause "the dependency chain of projects/$slug cannot be read"; return 1; }
    [ -n "$c" ] || return 0
    paused_now && return 0
    printf 'chain %s %s\n' "$slug" "$c"; step2=1
  }
  for d in "$inst"/projects/*/; do
    [ -d "$d" ] || continue
    p="$d/project.md"
    stray_folder "$inst" "$(basename "$d")"; rc=$?
    case $rc in
      0) printf 'stray folder projects/%s/\n' "$(oneline "$(basename "$d")")"; continue ;;
      1) ;;
      *) cause "projects/$(basename "$d")/ cannot be read (the folder, or git ls-files) — it cannot be judged stray or live"; return 1 ;;
    esac
    # A project directory whose project.md is missing or unreadable poisons the walk —
    # its tasks would otherwise silently vanish from the fingerprint, which is the
    # false-IDLE hole this script must never open. (validate-bundle owns the schema
    # error; this probe just refuses to guess around it.)
    [ -f "$p" ] && [ -r "$p" ] || { cause "unreadable projects/$(basename "$d")/project.md"; return 1; }
    pst="$(fmfirst "$p" status)"; pst="${pst:-unset}"
    if [ "$mode" = digest ]; then
      printf 'project %s status=%s autonomy=%s owner=%s\n'         "$(basename "$(dirname "$p")")" "$pst"         "$(fmfirst "$p" autonomy | grep -oE '^[A-Za-z-]+' || printf -- -)"         "$(fmfirst "$p" owner    | grep -oE '^[A-Za-z0-9._-]+' || printf -- -)"
    fi
    # A done project is skipped at its FRONTMATTER, in both walks — the same rule the
    # tick and write-snapshot.sh already apply: nothing in a done project can need a
    # tick, and the point is the read that never happens.
    [ "$pst" = "done" ] && continue
    whose "projects/$(basename "$d")/project.md" || return 1
    pw=1; poo="$oo"; case "$ov" in mine|covered) ;; *) pw=0 ;; esac
    inw="$(inputs_state "$p")"
    [ "$mode" = digest ] && [ "$inw" != ready ] && printf 'inputs %s projects/%s/project.md\n' "$inw" "$(basename "$d")"
    [ "$inw" = arrived ] && [ "$pw" = 1 ] && step2=1
    if [ "$pw" = 1 ] && grep -q '^decisions:' "$p"; then
      dl="$(bash "$FOLD" --list "$p" decisions 2>"$PERR")"; rc=$?
      case $rc in
        0) ;;
        3) skip "projects/$(basename "$d")/project.md" "$(perr)" ;;
        *) cause "fold-answers.sh exit $rc reading decisions in projects/$(basename "$d")/project.md: $(perr)"; return 1 ;;
      esac
      # The text after the FINAL ` --- ` must have content, as fold-answers.sh decides.
      if [ "$rc" = 0 ] && printf '%s\n' "$dl" | awk -F' --- ' 'NF > 1 && $NF ~ /[^[:space:]]/ { f = 1 } END { exit !f }'; then
        printf 'decision answered %s\n' "${p#"$inst"/}"; step2=1
      fi
    fi

    ntask=0; nterm=0; redraw=0; mapped=""; held=""; nref=0; unref=0; prel="projects/$(basename "$d")/project.md"
    if [ "$mode" = digest ] && [ "$pw" = 1 ] && [ "$inw" = ready ]; then chain_line "$(basename "$d")" || return 1; fi
    [ -f "${d}design.md" ] && mapped=" $(fmlist "${d}design.md" tasks text | grep -oE 'task-[0-9]+' | tr '\n' ' ')"
    for f in "$d"tasks/*.md; do
      [ -f "$f" ] || continue
      # An UNREADABLE task file poisons the whole walk rather than degrading to a fake
      # `unset` fact — a record built on a hole would let the next check "match" it.
      [ -r "$f" ] || { cause "unreadable ${f#"$inst"/}"; return 1; }
      st="$(sed -n 's/^status:[[:space:]]*\([A-Za-z-]*\).*/\1/p' "$f" | head -n1)"
      tov=mine
      case "$st" in
        in-progress|in-review|blocked)
          whose "${f#"$inst"/}" || return 1; tov="$ov"
          case "$ov" in mine|covered) ;; *)
            printf 'theirs %s %s %s\n' "${f#"$inst"/}" "$st" "$oo"
            ntask=$((ntask + 1)); continue ;;
          esac ;;
        *) if [ "$pw" = 0 ]; then
             printf 'theirs %s %s %s\n' "${f#"$inst"/}" "${st:-unset}" "$poo"
             [ "$st" = ready ] && nready=1
             ntask=$((ntask + 1)); case "$st" in done|cancelled) nterm=$((nterm + 1)) ;; esac
             continue
           fi ;;
      esac
      if [ "$mode" = digest ]; then
        printf 'task %s status=%s kind=%s assignee=%s deps=%s q=%s crit=%s wt=%s\n'           "${f#"$inst"/}" "${st:-unset}"           "$(fmfirst "$f" kind | grep -oE '^[A-Za-z-]+' || printf -- -)"           "$(fmfirst "$f" assignee | grep -oE '^[A-Za-z0-9._-]+' || printf -- -)"           "$(fmcount "$f" depends_on)" "$(fmcount "$f" open_questions)"           "$([ "$(fmcount "$f" acceptance_criteria)" -gt 0 ] && echo yes || echo no)"           "$([ -n "$(fmfirst "$f" worktree)" ] && echo yes || echo no)"
      else
        printf 'task %s %s\n' "${f#"$inst"/}" "${st:-unset}"
      fi
      if [ -n "$mapped" ] && [ "$st" != cancelled ] && b="$(basename "$f" | grep -oE '^task-[0-9]+')" \
         && [ "${mapped#* "$b" }" = "$mapped" ] && [ "$(fmcount "$f" acceptance_criteria)" -gt 0 ]; then
        redraw=1
      fi
      # An answered question on a draft is owed work too (2026-11-18: an in-place `advisor:`
      # answer sat unfolded behind IDLE ticks). Parsed once here; the digest reuses it below.
      ao=""
      if [ "$cmd" != record ] && { [ "$st" = draft ] || [ "$mode" = digest ]; }; then
        answered_open "$f"; ao=$?
        case $ao in
          0) [ "$st" = draft ] && { printf 'fold owed %s\n' "${f#"$inst"/}"; step2=1; } ;;
          3) skip "${f#"$inst"/}" "$(perr)" ;;
          2) cause "fold-answers.sh could not read open_questions in ${f#"$inst"/}: $(perr)"; return 1 ;;
        esac
      fi
      # An unrefined draft is owed work, so a clean tree cannot idle past it. Never recorded:
      # `check` short-circuits on it, and the refine itself moves HEAD.
      if [ "$st" = draft ] && [ "$inw" != waiting ] && [ "$cmd" != record ]; then
        if [ "$(fmcount "$f" acceptance_criteria)" -gt 0 ]; then
          nref=$((nref + 1))
          [ "$mode" = digest ] && draft_owes "$f" "$d" && step2=1
          if [ "$(fmcount "$f" open_questions)" = 0 ] && { rebake_owed "$f"; [ $? != 1 ]; } && ! paused_now; then
            printf 'refine owed %s\n' "${f#"$inst"/}"; step2=1
          fi
        else
          unref=1
          [ "$(fmcount "$f" open_questions)" = 0 ] && ! paused_now && { printf 'refine owed %s\n' "${f#"$inst"/}"; step2=1; }
        fi
      fi
      if [ "$mode" = digest ]; then
        case "$st" in ready|in-progress|in-review)
          why="$(late_owed "$f")"; case $? in
            0) step2=1; case "$why" in late\ concern*) step4=1 ;; esac ;;
            2) cause "could not read advisor_notes or open_questions in ${f#"$inst"/}"; return 1 ;;
          esac ;;
        esac
      fi
      # Step 5's reclaim retry: nothing else on disk moves while an own-session refusal waits.
      if [ "$st" = "done" ] && wtp="$(fmfirst "$f" worktree)" && [ -n "$wtp" ] && [ -d "$wtp" ] \
         && ! grep -qF 'worktree retained:' "$f"; then
        printf 'reclaim owed %s\n' "${f#"$inst"/}"; step5=1
      fi
      ntask=$((ntask + 1))
      case "${st:-unset}" in done|cancelled) nterm=$((nterm + 1)) ;; esac
      if [ "$mode" = digest ]; then
        case "${st:-unset}" in
          ready)     nready=1; ready_held "$f" "$d" && step3=1
                     [ "$(fmcount "$f" depends_on)" = 0 ] || held_deps "$f" || return 1 ;;
          in-review) step5=1 ;;
        esac
        # An answered hand-off owes its task a resume (step 4), whatever the status.
        [ "$ao" = 0 ] && { step2=1; grep -qF 'needs handed off' "$f" && step4=1; }
      fi
      # Folded at answer time, so `ao` never sees it: owed until a tagged note delivers it.
      if [ "$cmd" != record ] && grep -qF 'needs handed off' "$f" && handoff_owed "$f"; then
        printf 'resume owed %s\n' "${f#"$inst"/}"; step4=1
      fi
      if [ "$cmd" != record ] && grep -qF 'needs handed off' "$f" && co="$(close_open "$f")"; then
        printf '%s close owed %s\n' "$co" "${f#"$inst"/}"; step4=1
      fi
      if [ "$cmd" != record ] && blocked_owed "$f" "$st" && ! paused_now; then
        printf 'blocked stop owed %s\n' "${f#"$inst"/}"; step4=1
      fi
      case "$st" in in-progress|in-review|blocked)
        sid="$(fmfirst "$f" session | sed 's/#.*$//' | tr -d "\"' \r")"
        [ "$tov" = covered ] && sid=""
        case "$sid" in '') ;; *[!A-Za-z0-9-]*) cause "malformed session: on ${f#"$inst"/}"; return 1 ;; *) sids="$sids $sid" ;; esac
        if [ "$st" = in-progress ]; then
          if [ -n "$sid" ]; then unknown_open "$f" "$sid" || ipsids="$ipsids $sid=${f#"$inst"/}"
          elif [ "$tov" != covered ]; then printf 'unmonitored %s no-session\n' "${f#"$inst"/}"; fi
        fi ;;
      esac
      if [ "$st" = "in-review" ] || [ "$st" = "in-progress" ]; then
        prs="$(fmprs "$f")"
        [ -n "$prs" ] && urls="$urls
$prs"
        [ -n "$prs" ] && [ "$st" = in-review ] && rvurls="$rvurls $(printf '%s' "$prs" | tr '\n' ' ') "
      fi
      case "$st" in in-progress|in-review|blocked)
        [ "$st" = blocked ] && prs=""
        live="$live$st ${f#"$inst"/} ${sid:--} $(printf '%s' "$prs" | tr '\n' ' ')"$'\n' ;;
      esac
    done
    [ "$ntask" -gt 0 ] && [ "$ntask" = "$nterm" ] && [ "$pw" = 1 ] && closable="$closable $(basename "$d")"
    [ "$pw" = 1 ] || continue
    [ "$redraw" = 1 ] && { printf 'redraw owed %s\n' "${d#"$inst"/}design.md"; step2=1; }
    # Every draft refined and no design.md is owed work too (2026-11-18: a build project's
    # drafts were refined in one pass, and IDLE ticks never drew its design). Never recorded.
    if [ "$nref" -gt 0 ] && [ "$unref" = 0 ] && [ ! -f "${d}design.md" ] \
       && [ "$(pkind "$p")" != research ] && ! paused_now; then
      printf 'design owed %sdesign.md\n' "${d#"$inst"/}"; step2=1
    fi
    if [ -f "${d}design.md" ] && [ "$(pkind "$p")" != research ]; then
      r="$(project_critique "$p" "$mapped")"; rc=$?
      case $rc in
        0) { [ "$r" != untriaged ] && paused_now; } \
             || { printf 'critique owed projects/%s/project.md %s\n' "$(basename "$d")" "$r"; step2=1; } ;;
        2) cause "could not read advisor_notes in projects/$(basename "$d")/project.md"; return 1 ;;
      esac
    fi
    # Stale inputs: design.md records the design-inputs.sh fingerprint it was drawn from
    # (`inputs_hash:`); an answered question, a decision or a reworded criterion moves it.
    # A design.md without the key predates it and is never reported stale.
    if [ -f "${d}design.md" ] && want="$(fmfirst "${d}design.md" inputs_hash | tr -d "\"' \r")" && [ -n "$want" ]; then
      have="$(bash "$DESIGN_INPUTS" "${d%/}" 2>"$PERR")"; rc=$?
      case $rc in
        0) [ "$have" = "$want" ] || { printf 'redraw stale %s\n' "${d#"$inst"/}design.md"; step2=1; } ;;
        3) r="$(head -n1 "$PERR")"; rel="${r%%$'\t'*}"; skip "${rel#"$inst"/}" "${r#*$'\t'}" ;;
        *) cause "design-inputs.sh exit $rc hashing ${d#"$inst"/}"; return 1 ;;
      esac
    fi
  done
  # `record` reads no open_questions, so it carries the digest's skipped set forward;
  # `check` then refuses IDLE on it without re-parsing a single task.
  if [ "$cmd" = record ] && [ -f "$SKIPPED" ]; then
    grep '^unparseable ' "$SKIPPED" | while IFS= read -r r; do
      rel="${r#unparseable }"; rel="${rel%% *}"
      case "$bad" in *"|$rel|"*) ;; *) printf '%s\n' "$r" ;; esac
    done
  fi

  # The one wall-clock fact: a stalled project's fingerprint never moves, and it is the
  # project the continue checkpoint exists for. Only the DUE SET is printed, so it moves
  # once per crossing rather than once per day.
  if [ -f "$inst/$AB_AWAITING" ] && [ -f "$CKPT" ]; then
    local due; due="$(bash "$CKPT" --instance "$inst" 2>/dev/null)" || { cause "continue-checkpoint.sh failed"; return 1; }
    printf 'checkpoint %s\n' "$(printf '%s\n' "$due" | cut -f1 | grep . | tr '\n' ' ')"
  fi

  # A close comes due with time alone too (closeAfterDays). Its DUE SET is printed even when
  # empty and whether or not AWAITING.md exists, so the tick the delay ends reads DELTA. Only
  # step 6 acts on a `close due` line. A failing close-delay.sh counts the project as due.
  for p in $closable; do
    cdv="$(bash "$CLOSE_DELAY" --instance "$inst" "$p" 2>"$PERR")" \
      || note "close-delay.sh failed for projects/$p: $(head -n1 "$PERR") — counted as due"
    [ "$(printf '%s\n' "$cdv" | cut -f3)" = held ] && continue
    cdue="$cdue projects/$p/project.md"
    [ "$mode" = digest ] && { printf 'close due projects/%s/project.md\n' "$p"; step6=1; }
  done
  printf 'close-due%s\n' "$cdue"

  # A `not_before:` hold ends with time alone as well: its HELD SET, printed even when empty.
  local nbh="" nbf nbd
  for nbf in "$inst"/projects/*/tasks/*.md; do
    [ -f "$nbf" ] && nbd="$(not_before "$nbf")" && [[ "$nbd" > "$(nb_today)" ]] && nbh="$nbh ${nbf#"$inst"/}"
  done
  printf 'not-before-held%s\n' "$nbh"

  # Every open-PR fact comes from the HOST, via gh's own --jq (no local jq needed). A
  # failure on any one PR poisons the whole fingerprint — better no answer than a match
  # built on a hole.
  # Read before the sessions: `stop-ids` takes its PR heads from this read (the `stalled` class).
  local u line host owner repo num hst hsha prout="" heads="" rest wout="" rows="" rv tg wm i wrow asks=()
  for u in $(printf '%s\n' "$urls" | grep . | sort -u); do
    if [ "$cmd" = record ]; then
      line="$(U="$u" awk '$1 == "pr" && $2 == ENVIRON["U"] { print; exit }' "$START" 2>/dev/null)"
      printf '%s\n' "${line#pr "$u" }" | grep -Eqx -- "$PR_RE" || line="pr $u unread"
      prout="$prout$line"$'\n'
      case "$rvurls" in *" $u "*) wout="$wout$(U="$u" awk '$1 == "wait-expired" && $2 == ENVIRON["U"] { print }' "$START" 2>/dev/null)"$'\n' ;; esac
      continue
    fi
    command -v gh >/dev/null 2>&1 || { cause "gh not found, and $u is open"; return 1; }
    IFS=/ read -r host owner repo _ num <<<"${u#https://}"
    case "$num" in ''|*[!0-9]*) cause "bad PR URL $u"; return 1 ;; esac
    if wait_login "$owner/$repo" >/dev/null; then
      while IFS=$'\t' read -r rv tg _; do asks+=("$u" "$rv" "$tg" "$(own_ids "$u")"); done <<<"$WROWS"
    else asks+=("$u" - "" "$(own_ids "$u")"); fi
  done
  if [ "${#asks[@]}" -gt 0 ]; then
    rows="$(bash "$SHIM" --instance "$inst" --script scripts/tick-delta.sh forge lines \
              --caller scripts/tick-delta.sh --tick "$(tick_id)" "${asks[@]}" -- bash "$FORGE_PR" "${asks[@]}" 2>"$PERR")" \
      || { cause "the PR read failed: $(head -n1 "$PERR")"; return 1; }
  fi
  for u in $(printf '%s\n' "$urls" | grep . | sort -u); do
    [ "$cmd" != record ] || break
    line="$(U="$u" awk -F '\t' '$1 == ENVIRON["U"] { sub(/^[^\t]*\t/, ""); print; exit }' <<<"$rows")"
    [ -n "$line" ] || { cause "the PR read answered nothing for $u"; return 1; }
    case "$line" in CAUSE$'\t'*) cause "${line#CAUSE$'\t'}"; return 1 ;; esac
    IFS=/ read -r host owner repo _ num <<<"${u#https://}"
    printf '%s\n' "${line%%$'\t'*}" | grep -Eqx -- "$PR_RE" || { cause "gh PR query for $u answered an unreadable shape"; return 1; }
    read -r hst hsha _ <<<"$line"
    rest="${line#*$'\t'}"
    heads="$heads$u $hst $hsha ${rest%%$'\t'*}"$'\n'
    prout="${prout}pr $u ${line%%$'\t'*}"$'\n'
    case "$hst $rvurls" in "OPEN "*" $u "*)
      wait_login "$owner/$repo" || return 1
      i=0
      while IFS=$'\t' read -r rv tg wm; do
        i=$((i + 1)); [ "$rv" != - ] || continue
        wrow="$(U="$u" I="$i" awk -F '\t' '$1 == ENVIRON["U"] && ++n == ENVIRON["I"] { sub(/^[^\t]*\t/, ""); print; exit }' <<<"$rows")"
        case "$wrow" in ""|CAUSE$'\t'*) cause "the PR read answered no row for $rv on $u"; return 1 ;; esac
        if [ "$WMODE" = first ]; then
          [ "$(printf '%s' "${wrow%%$'\t'*}" | sed -n 's/.* comments=\([^:]*\):.*/\1/p')" != "$(printf '%s' "${wrow##*$'\t'}" | cut -d' ' -f1)" ] || continue
        fi
        wrow="${wrow#*$'\t'}"; wait_expired "$u" "$rv" "${wrow#*$'\t'}" "$wm" || return 1
      done <<<"$WROWS" ;;
    esac
  done
  if [ "$cmd" != record ] && mkdir -p "$(dirname "$HEADS")" 2>/dev/null; then
    { [ -e "$(dirname "$HEADS")/.gitignore" ] || printf '*\n' > "$(dirname "$HEADS")/.gitignore"; } 2>/dev/null
    { printf '%s' "$heads" > "$HEADS.$$" && mv "$HEADS.$$" "$HEADS"; } 2>/dev/null
  fi

  local sess="" dues="" qout="" qmap="" qsids="" qlog="$inst/$AB_DIR/.qa-dispatch/sessions" qs pu pst psha
  if [ -f "$qlog" ]; then
    while read -r _ pu pst psha _; do
      case "$pst $rvurls" in "OPEN "*" $pu "*) ;; *) continue ;; esac
      qs="$(H="$psha" awk '$1 == ENVIRON["H"] { s = $2 } END { print s }' "$qlog" 2>/dev/null)"
      case "$qs" in ''|*[!A-Za-z0-9-]*) continue ;; esac
      qsids="$qsids $qs"; qmap="$qmap$pu $qs"$'\n'
    done <<<"$(printf '%s' "$prout" | grep '^pr ')"
  fi
  if [ -n "$sids$qsids" ]; then
    if command -v claude >/dev/null 2>&1; then
      local states e ss
      bash "$SESS" listing > "$LISTING" 2>/dev/null || { cause "\`claude agents\` listing failed (agent-sessions.sh listing)"; return 1; }
      # shellcheck disable=SC2086
      states="$(AB_SESSIONS_LISTING="$LISTING" bash "$SESS" states --instance "$inst" $sids $qsids 2>/dev/null)" || { cause "agent-sessions.sh states could not read the listing"; return 1; }
      qout="$(printf '%s' "$qmap" | while read -r pu qs; do
                ss="$(awk -v s="$qs" '$1 == s { print $2; exit }' <<<"$states")"
                p="$(bash "$SESS" profile-of "$inst" "$qs" 2>/dev/null)"
                [ -z "$p" ] || [ "$(cd "$p" 2>/dev/null && pwd -P)" = "$(bash "$SESS" profile 2>/dev/null)" ] || ss=unknown
                printf 'qa-session %s %s %s\n' "$pu" "$qs" "$ss"; done)"
      [ -z "$qout" ] || printf '%s\n' "$qout"
      [ -n "$sids" ] || states=""
      sess="$(printf '%s\n' "$states" | awk -v q=" $qsids " 'NF && index(q, " " $1 " ") == 0' | sed 's/^/session /')"
      [ -z "$sids" ] || printf '%s\n' "$sess"
      for e in $ipsids; do
        ss="$(printf '%s\n' "$states" | awk -v s="${e%%=*}" '$1 == s { print $2; exit }')"
        case "$ss" in working|blocked|unknown) ;; *) printf 'unmonitored %s %s\n' "${e#*=}" "${ss:-gone}" ;; esac
      done
      dues="$(AB_SESSIONS_LISTING="$LISTING" bash "$SESS" stop-ids "$inst" 2>/dev/null | awk '{ print "due", $1, $4 }' | sort
              exit "${PIPESTATUS[0]}")" || { cause "agent-sessions.sh stop-ids failed"; return 1; }
      [ -n "$dues" ] && printf '%s\n' "$dues"
    else
      sess="sessions unavailable"
      printf '%s\n' "$sess"
      for e in $ipsids; do printf 'unmonitored %s sessions-unavailable\n' "${e#*=}"; done
    fi
  fi

  printf '%s' "$prout"
  printf '%s' "$wout" | grep . || true

  if [ "$mode" = digest ]; then
    if [ "$nready" = 1 ]; then
      r="$(bash "$DREADY" --instance "$inst" --first --stacked 2>"$PERR")" \
        || { cause "dispatchable-ready.sh could not read the tasks: $(head -n1 "$PERR")"; return 1; }
      [ -n "$r" ] && step3=1
    fi
    owes4 "$prout$wout$sess"$'\n'"$qout"$'\n'"$dues" <<<"$live" && step4=1
    [ "${step4:-0}" = 1 ] || { stacked_owed && step4=1; }
  fi

  # Emitted from INSIDE the walk: the caller reads this function through a command
  # substitution, so a flag set here never survives to the caller's scope.
  [ "$mode" = digest ] && { steps_line || { cause "no tick-steps directory beside the script"; return 1; }; }
  return 0
}

# WORK THE LAST TICK QUEUED FOR THIS ONE sits in both fingerprints, so it never reads as a
# change. These are `check` short-circuits, NEVER fingerprint lines:
# `record` must not capture them. Cheapest first; every doubt is a DELTA.
# A draft is untriaged when a concern in `advisor_notes` postdates its newest
# `* <ISO 8601> triage: …` line under `# Notes` (step-2-refine-drafts.md writes it).
untriaged() { # <file> -> 0 untriaged, 1 not, 2 unreadable
  [ "$(fmcount "$1" advisor_notes)" -gt 0 ] || return 1
  local notes con tri
  notes="$(bash "$FOLD" --list "$1" advisor_notes 2>/dev/null)" || return 2
  con="$(printf '%s\n' "$notes" | grep . | grep -vE "$CRITIQUE_RECEIPT" || true)"
  [ -n "$con" ] || return 1
  con="$(printf '%s\n' "$con" | sed 's/[[:space:]].*//' | sort | tail -n1)"
  tri="$(awk '/^# /{n = ($0 ~ /^# Notes[[:space:]]*$/); next}
              n && /^\* [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^ ]* triage:/ {print $2}' "$1" | sort | tail -n1)"
  [ -z "$tri" ] || [[ "$con" > "$tri" ]]
}
# Owed while the only `not run` receipt is the newest entry; a second one ends the retries.
rerun_owed() { # <file> -> 0 owed, 1 not, 2 unreadable
  [ "$(fmcount "$1" advisor_notes)" -gt 0 ] || return 1
  local notes nr rest
  notes="$(bash "$FOLD" --list "$1" advisor_notes 2>/dev/null)" || return 2
  nr="$(printf '%s\n' "$notes" | grep -E "$CRITIQUE_NOT_RUN" || true)"
  [ -n "$nr" ] && [ "$(printf '%s\n' "$nr" | wc -l)" -eq 1 ] || return 1
  rest="$(printf '%s\n' "$notes" | grep . | grep -vE "$CRITIQUE_NOT_RUN" | sed 's/[[:space:]].*//' | sort | tail -n1)"
  [ -z "$rest" ] || [[ "$rest" < "${nr%% *}" ]]
}
late_owed() { # <file> -> prints why; 0 owed, 1 not, 2 unreadable
  local c
  untriaged "$1"; case $? in 0) echo "has an untriaged approach critique — step 2 owes it a triage."; return 0 ;; 2) return 2 ;; esac
  rerun_owed "$1"; case $? in 0) echo "critique not run — re-dispatch owed"; return 0 ;; 2) return 2 ;; esac
  grep -qE '^\* [0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]* early promote:' "$1" && [ "$(fmcount "$1" advisor_notes)" = 0 ] \
    && { echo "was promoted early with no critique receipt — step 2 owes its launch."; return 0; }
  grep -qE '^\* [0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]* late concern Q[0-9]+' "$1" || return 1
  c="$(bash "$MHOLD" concern "$1" 2>/dev/null)"
  case $? in 2) return 2 ;; esac
  case "$c" in owed*) echo "late concern ${c#owed } owes its redo round — step 4 resumes it."; return 0 ;; esac
  return 1
}
project_critique() { # <project.md> <mapped task ids> -> prints why; 0 owed, 1 not, 2 unreadable
  local notes saw id nr
  untriaged "$1"; case $? in 0) echo untriaged; return 0 ;; 2) return 2 ;; esac
  [ "$(fmcount "$1" advisor_notes)" -gt 0 ] || { echo unlaunched; return 0; }
  notes="$(bash "$FOLD" --list "$1" advisor_notes 2>/dev/null)" || return 2
  saw="$(printf '%s\n' "$notes" | grep -F ' · saw: ' | sort | tail -n1)"
  [ -n "$saw" ] || { echo unlaunched; return 0; }
  nr="$(printf '%s\n' "$notes" | S="${saw##* · saw: }" awk -F ' · saw: ' 'NF > 1 && $NF == ENVIRON["S"]' \
        | grep -cE "$CRITIQUE_NOT_RUN")"
  [ "$nr" = 1 ] && grep -qE "$CRITIQUE_NOT_RUN" <<<"$saw" && { echo not-run; return 0; }
  saw=" $(printf '%s\n' "$notes" | grep -F ' · saw: ' | sed 's/.* · saw: //' | grep -oE 'task-[0-9]+' | tr '\n' ' ')"
  for id in $2; do
    case "$saw" in *" $id "*) ;; *) echo unlaunched; return 0 ;; esac
  done
  return 1
}
taken_unrecorded() { # -> the first `<task> D<n>` a cleared entry cites and its project lacks
  local t d p
  grep -lE -- ' --- yolo default: D[0-9]+' "$inst"/projects/*/tasks/*.md 2>/dev/null | while IFS= read -r t; do
    p="${t%/tasks/*}/project.md"
    for d in $(bash "$FOLD" --list "$t" answered_questions 2>/dev/null \
               | sed -nE 's/^[0-9T:Z-]+ · .* --- yolo default: (D[0-9]+)$/\1/p' | sort -u); do
      { bash "$FOLD" --list "$p" decisions; bash "$FOLD" --list "$p" acknowledged_decisions; } 2>/dev/null \
        | grep -E "^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z( by [^ ]+)? · )?$d: " >/dev/null \
        || { echo "${t#"$inst"/} $d"; break; }
    done
  done | head -n1
}
owed_work() {
  local t p cap crc n why
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    untriaged "$inst/$t"; case $? in
      0) echo "DELTA: $t has an untriaged approach critique — step 2 owes it a triage."; exit 1 ;;
      2) fail2 "could not read advisor_notes on $t" ;;
    esac
    rerun_owed "$inst/$t"; case $? in
      0) echo "DELTA: $t critique not run — re-dispatch owed"; exit 1 ;;
      2) fail2 "could not read advisor_notes on $t" ;;
    esac
  done <<EOF
$(printf '%s\n' "$FP" | sed -n 's/^task \(.*\) draft$/\1/p')
EOF
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    why="$(late_owed "$inst/$t")"; case $? in
      0) echo "DELTA: $t $why"; exit 1 ;;
      2) fail2 "could not read advisor_notes or open_questions on $t" ;;
    esac
  done <<EOF
$(printf '%s\n' "$FP" | sed -nE 's/^task (.*) (ready|in-progress|in-review)$/\1/p')
EOF
  grep -q '^task .* ready$' <<<"$FP" || return 0
  p="$(bash "$DREADY" --instance "$inst" --first --stacked 2>/dev/null)" || fail2 "dispatchable-ready.sh could not read the tasks"
  p="${p%% *}"; [ -n "$p" ] || return 0
  crc=0; cap="$(bash "$MAXA" --instance "$inst" 2>/dev/null)" || crc=$?
  [ "$crc" = 1 ] && cap=4
  n="$(bash "$SESS" in-flight "$inst" 2>/dev/null)" || n=""
  if ! [[ "$n" =~ ^[0-9]+$ && "$cap" =~ ^[0-9]+$ ]]; then
    echo "DELTA: ${p#/} is ready and in-flight is unknown — unknown is not a full cap."; exit 1
  fi
  [ "$n" -lt "$cap" ] || return 0
  echo "DELTA: ${p#/} is ready to dispatch ($n of $cap agents in flight) — step 3 owes it."; exit 1
}
# Step 7's two cadences: a due answer is owed work no fingerprint line moves for.
due_work() {
  local d rc
  d="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || fail2 "cannot resolve tick-delta.sh's own directory"
  [ -f "$d/papercuts.sh" ] && [ -f "$d/kb-sweep-due.sh" ] || fail2 "papercuts.sh or kb-sweep-due.sh is missing beside tick-delta.sh"
  ( cd "$inst" && bash "$d/papercuts.sh" due ) >/dev/null 2>&1; rc=$?
  case $rc in 0) echo "DELTA: papercuts.sh says a papercuts pass is due — step 7 owes it."; exit 1 ;; 1) ;; *) fail2 "papercuts.sh due exited $rc" ;; esac
  bash "$d/kb-sweep-due.sh" --cached --instance "$inst" >/dev/null 2>&1; rc=$?
  case $rc in 0) echo "DELTA: kb-sweep-due.sh's stamp says a knowledge sweep is due — step 7 owes it."; exit 1 ;; 1) ;; *) fail2 "kb-sweep-due.sh --cached exited $rc" ;; esac
}
# A dirty tree defers step 0's pull, so HEAD alone cannot see the other clone's commits.
remote_ahead() {
  git -C "$inst" remote get-url origin >/dev/null 2>&1 || return 0
  local ls rsha rc
  ls="$(bounded_git 20 ls-remote --symref origin HEAD 2>/dev/null)" || fail2 "git ls-remote origin failed — the remote cannot be read"
  rsha="$(printf '%s\n' "$ls" | awk -F'\t' '$2 == "HEAD" && $1 ~ /^[0-9a-f]+$/ { print $1; exit }')"
  [ -n "$rsha" ] || fail2 "git ls-remote origin named no HEAD"
  [ "$rsha" = "$(git -C "$inst" rev-parse HEAD)" ] && return 0
  git -C "$inst" merge-base --is-ancestor "$rsha" HEAD >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && return 0
  bounded_git 20 fetch --quiet origin >/dev/null 2>&1 && tick_ledger_only "$inst" "$rsha" && return 0
  echo "DELTA: origin's HEAD ${rsha:0:12} is not in this HEAD — a deferred pull; the full tick owes the sync."; exit 1
}
DREADY="$(dirname "${BASH_SOURCE[0]}")/dispatchable-ready.sh"
MAXA="$(dirname "${BASH_SOURCE[0]}")/resolve-max-agents.sh"

mode=probe; [ "$cmd" = digest ] && mode=digest
FP="$(fingerprint "$mode")" || {
  why="$(printf '%s\n' "$FP" | sed -n 's/^cause: //p' | tail -n1)"
  fail2 "could not complete the fingerprint: ${why:-an unnamed probe error}"
}
[ -n "$DIRTY" ] && FP="$FP"$'\n'"$DIRTY"
if [ "$cmd" = record ]; then
  if [ -f "$START" ]; then UNTRACKED="$(grep '^untracked ' "$START" || true)"
  elif [ -n "$UNTRACKED" ]; then UNTRACKED="untracked unread"; fi
  FP="$(printf '%s\n' "$FP" | S="$START" D="$DSTART" awk 'BEGIN { while ((getline l < ENVIRON["S"]) > 0) if (l ~ /^(unmonitored|critique owed) /) seen[l] = 1
      while ((getline l < ENVIRON["D"]) > 0) seen[l] = 1 }
    function pdirt(p) { if ($1 != "dirty") return 0; p = $0; sub(/^dirty [^ ]+ [^ ]+ /, "", p); return p ~ /^projects\// }
    !(/^(unmonitored|critique owed) / || pdirt()) || ($0 in seen)')"
fi
[ -n "$UNTRACKED" ] && [ "$cmd" != digest ] && FP="$FP"$'\n'"$UNTRACKED"

# The FIRST read of a tick wins and `record` consumes it: a later read replacing it would
# move the baseline past what the tick acted on. Unwritable ⇒ `unread` ⇒ a full next tick.
if [ "$cmd" != record ] && [ ! -e "$START" ]; then
  sd="$(dirname "$START")"
  mkdir -p "$sd" 2>/dev/null && { [ -e "$sd/.gitignore" ] || printf '*\n' > "$sd/.gitignore"; } 2>/dev/null \
    && { { printf '%s\n' "$FP" | grep -E '^(pr|wait-expired|unmonitored|critique owed) '; printf '%s\n' "$UNTRACKED" | grep '^untracked '; } > "$START.$$"; mv "$START.$$" "$START"; } 2>/dev/null
fi

case "$cmd" in
  digest)
    # The enumeration for an orienting tick, nothing more: the record is read only to gate
    # step 4 (no record owes it) and never written, and printing it grants nothing — the
    # tick still opens every document it acts on.
    printf '%s\n' "$FP"
    exit 0
    ;;
  record)
    # Through a temp file BESIDE the target: a crash mid-write must not leave a torn
    # record for the next check to "match".
    tmp="$STATE.tmp.$$"
    {
      printf '# tick-delta fingerprint — written by tick-delta.sh record at the END\n'
      printf '# of a tick, with the PR facts that tick read FIRST. Read by the next `check`; a byte-for-byte match is\n'
      printf '# the idle fast-path. Gitignored, per clone. Delete freely: absence = full tick.\n'
      rat="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      [ "$keep_rec" = 1 ] && [ -f "$STATE" ] && o="$(sed -n 's/^recorded: //p' "$STATE" | head -n1)" && [ -n "$o" ] && rat="$o"
      printf 'recorded: %s\n' "$rat"
      printf 'self: %s\n' "$(printf '%s %s' "${CLAUDE_CODE_SESSION_ID:-}" "$(sed -n 's/^session:[[:space:]]*//p' "$inst/$AB_LOCK" 2>/dev/null)" \
        | tr -cs 'A-Za-z0-9-' ' ' | sed -e 's/^ //' -e 's/ $//')"
      printf '%s\n' "$FP"
    } > "$tmp" || { rm -f "$tmp" 2>/dev/null; fail2 "cannot write $STATE"; }
    mv "$tmp" "$STATE" || { rm -f "$tmp" 2>/dev/null; fail2 "cannot write $STATE"; }
    rm -f "$START" "$DSTART" "$SKIPPED" "$HEADS"
    for f in "$inst/$AB_OWN_COMMENTS"/*; do
      [ -f "$f" ] || continue
      t="$(head -n1 "$f" 2>/dev/null)"
      ab_task_suffix "$t" >/dev/null && [ -f "$inst/$t" ] && [ "$(fmfirst "$inst/$t" status | tr -d "\"'")" = in-review ] || rm -f "$f"
    done
    exit 0
    ;;
  check)
    um="$(printf '%s\n' "$FP" | sed -n 's/^unmonitored //p')"
    if [ -n "$um" ]; then
      n="$(printf '%s\n' "$um" | wc -l | tr -d ' ')"; u1="$(head -n1 <<<"$um")"
      if ra="$(retry_at "$um" "$(sed -n 's/^unmonitored //p' "$STATE" 2>/dev/null)")"; then
        deferred="$deferred; ${u1% *} (${u1##* })$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") has no live session, retried at $(iso_at "$ra")"
      else
        echo "DELTA: ${u1% *} is in-progress with no live session to watch (${u1##* }) — step 4 owes it."
        exit 1
      fi
    fi
    wq=0
    if [ -s "$inst/$AB_QUEUE" ]; then
      wq="$(bash "$(dirname "${BASH_SOURCE[0]}")/web-queue.sh" pending --instance "$inst" 2>/dev/null)" ||
        fail2 "web-queue.sh pending could not read the queue"
    fi
    if [ "${wq:-0}" != 0 ]; then
      echo "DELTA: $wq web board entr$([ "$wq" = 1 ] && echo y || echo ies) waiting in the queue — step 0.95 consumes them."
      exit 1
    fi
    un="$(printf '%s\n' "$FP" | sed -n 's/^unparseable //p' | head -n1)"
    if [ -n "$un" ]; then
      echo "DELTA: ${un%% *} cannot be parsed (${un#* }) — step 2 owes its repair."
      exit 1
    fi
    uo="$(printf '%s\n' "$FP" | sed -n 's/^unresolved-owner //p' | head -n1)"
    if [ -n "$uo" ]; then
      echo "DELTA: $uo has an owner task-owner.sh cannot resolve — nothing is written on it until that is repaired."
      exit 1
    fi
    if grep -q '^decision answered ' <<<"$FP"; then
      echo "DELTA: a project's \`decisions:\` carries an answered entry — step 2 owes its fold."
      exit 1
    fi
    td="$(taken_unrecorded)"
    if [ -n "$td" ]; then
      echo "DELTA: ${td% *} cleared a question citing ${td##* } and its project records no such decision — step 2 owes the record."
      exit 1
    fi
    for m in "$inst/$AB_MERGE_HOLDS"/*; do
      [ -f "$m" ] || continue
      IFS=$'\t' read -r _ _ mst mrepo mpr mwhy < "$m" || continue
      [ "$mst" = human ] && continue
      if grep '^pr ' <<<"$FP" | grep -iF "/$mrepo/pull/$mpr " >/dev/null; then
        echo "DELTA: merge-queue.sh holds the delegated merge of $mrepo#$mpr ($mst${mwhy:+: $mwhy}) — step 4 re-checks it."
        exit 1
      fi
    done
    sd="$(printf '%s\n' "$FP" | awk '$1 == "task" && ($3 == "in-progress" || $3 == "in-review" || $3 == "blocked") { print $3, $2 }' \
          | while read -r ts t; do
              printf '%s %s - %s\n' "$ts" "$t" "$([ "$ts" = blocked ] || fmprs "$inst/$t" | tr '\n' ' ')"
            done | step4_due "$(grep '^pr ' <<<"$FP")")" || fail2 "TICK_DELTA_NOW is not an epoch"
    if [ -n "$sd" ]; then
      echo "DELTA: step4-hold.sh marks a ${sd%% *} hold on $(head -n1 <<<"${sd#* }") — step 4 retries it."
      exit 1
    fi
    fo="$(printf '%s\n' "$FP" | sed -n 's/^fold owed //p')"
    if [ -n "$fo" ]; then
      n="$(printf '%s\n' "$fo" | wc -l | tr -d ' ')"
      echo "DELTA: fold owed $(head -n1 <<<"$fo")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — an answered question; step 2 owes its fold."
      exit 1
    fi
    rs="$(printf '%s\n' "$FP" | sed -n 's/^resume owed //p')"
    if [ -n "$rs" ]; then
      n="$(printf '%s\n' "$rs" | wc -l | tr -d ' ')"
      echo "DELTA: resume owed $(head -n1 <<<"$rs")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — an answered hand-off; step 4 owes its round."
      exit 1
    fi
    bo="$(printf '%s\n' "$FP" | sed -n 's/^blocked stop owed //p')"
    if [ -n "$bo" ]; then
      n="$(printf '%s\n' "$bo" | wc -l | tr -d ' ')"
      echo "DELTA: blocked stop owed $(head -n1 <<<"$bo")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — the sweep stopped a blocked session; step 4 owes its resume or fresh round."
      exit 1
    fi
    tc="$(printf '%s\n' "$FP" | sed -n 's/^transport close owed //p')"
    if [ -n "$tc" ]; then
      n="$(printf '%s\n' "$tc" | wc -l | tr -d ' ')"
      echo "DELTA: transport close owed $(head -n1 <<<"$tc")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — a hand-off that holds only a transport error; step 4's --evidence closes it."
      exit 1
    fi
    tc="$(printf '%s\n' "$FP" | sed -n 's/^answered close owed //p')"
    if [ -n "$tc" ]; then
      n="$(printf '%s\n' "$tc" | wc -l | tr -d ' ')"
      echo "DELTA: answered close owed $(head -n1 <<<"$tc")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — a hand-off that only asks for an answered question; step 4's --evidence closes it."
      exit 1
    fi
    ro="$(printf '%s\n' "$FP" | sed -n 's/^refine owed //p')"
    if [ -n "$ro" ]; then
      n="$(printf '%s\n' "$ro" | wc -l | tr -d ' ')"
      echo "DELTA: refine owed $(head -n1 <<<"$ro")$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — a draft to refine; step 2 owes it."
      exit 1
    fi
    dw="$(printf '%s\n' "$FP" | sed -n 's/^design owed //p')"
    if [ -n "$dw" ]; then
      n="$(printf '%s\n' "$dw" | wc -l | tr -d ' ')"
      echo "DELTA: design owed $(head -n1 <<<"$dw" | sed 's|/design.md$||')$([ "$n" -gt 1 ] && echo " (+$((n - 1)) more)") — every draft is refined; step 2 owes its design.md."
      exit 1
    fi
    if grep -q '^reclaim owed ' <<<"$FP"; then
      echo "DELTA: a done task's worktree is still on disk — step 5 owes its reclaim a retry."
      exit 1
    fi
    rd="$(printf '%s\n' "$FP" | sed -n 's/^redraw owed //p' | head -n1)"
    if [ -n "$rd" ]; then
      echo "DELTA: ${rd%/design.md} has a refined task its $rd does not map — step 2 owes it a redraw."
      exit 1
    fi
    rd="$(printf '%s\n' "$FP" | sed -n 's/^redraw stale //p' | head -n1)"
    if [ -n "$rd" ]; then
      echo "DELTA: ${rd%/design.md} changed what its $rd was drawn from (a decision, a criterion or an answer) — step 2 owes it a redraw."
      exit 1
    fi
    pcs="$(printf '%s\n' "$FP" | sed -n 's/^critique owed //p')"; pc="$(head -n1 <<<"$pcs")"
    if [ -n "$pcs" ] && ! grep -qv ' unlaunched$' <<<"$pcs" \
       && ra="$(retry_at "$pcs" "$(sed -n 's/^critique owed //p' "$STATE" 2>/dev/null)")"; then
      deferred="$deferred; ${pc% *} has a design.md task no project critique saw, retried at $(iso_at "$ra")"
      pc=""
    fi
    case "${pc##* }" in
      untriaged)  echo "DELTA: ${pc% *} has an untriaged project critique — step 2 owes it a triage."; exit 1 ;;
      not-run)    echo "DELTA: ${pc% *} project critique not run — re-dispatch owed"; exit 1 ;;
      unlaunched) echo "DELTA: ${pc% *} has a design.md task no project critique saw — step 2 owes one."; exit 1 ;;
    esac
    [ -f "$STATE" ] || fail2 "no $STATE_NAME record yet (first tick, or an upgrade)"
    OLD="$(grep -v '^#' "$STATE" | grep -Ev '^(recorded|self):' || true)"
    [ -n "$OLD" ] || fail2 "$STATE_NAME is empty or unreadable"
    for id in $(sed -n 's/^self: //p' "$STATE" | head -n1); do
      [ ${#id} -ge 8 ] || continue
      grep -qs -- "^session:.*${id:0:8}" "$inst"/projects/*/tasks/*.md && continue
      FP="$(printf '%s\n' "$FP" | ID="$id" awk '!($1 == "due" && $3 == "finished" && index($2, ENVIRON["ID"]) == 1)')"
    done
    dd="$(diff <(printf '%s\n' "$OLD" | grep '^dirty ') <(printf '%s\n' "$FP" | grep '^dirty ') 2>/dev/null \
          | sed -n 's/^[<>] dirty [^ ]* [^ ]* //p')"
    if [ -n "$dd" ]; then
      echo "DELTA: the tracked dirty set moved since the last full tick ($(name_paths <<<"$dd"))."
      exit 1
    fi
    ud="$(diff <(printf '%s\n' "$OLD" | grep '^untracked ') <(printf '%s\n' "$FP" | grep '^untracked ') 2>/dev/null \
          | sed -n 's/^[<>] untracked [^ ]* //p' | sort -u | grep -c . || true)"
    if [ "${ud:-0}" -gt 0 ]; then
      echo "DELTA: untracked files under projects/ moved since the last full tick ($ud path(s) new, changed or removed) — a draft in the making."
      exit 1
    fi
    un="$(printf '%s\n' "$OLD" | sed -n 's/^unparseable //p' | head -n1)"
    if [ -n "$un" ]; then
      echo "DELTA: ${un%% *} could not be parsed at the last full tick (${un#* }) — step 2 owes its repair."
      exit 1
    fi
    # A merge or close the last tick READ but never reflected: the record already holds it,
    # the host agrees every check after, and the fingerprint never moves again. Unreflected
    # only when none of the task's PRs is still open — one merged of two is still in flight.
    while read -r _ t ts; do
      case "$ts" in in-review|in-progress) ;; *) continue ;; esac
      shut=""; live=0
      for u in $(fmprs "$inst/$t"); do
        ps="$(U="$u" awk '$1 == "pr" && $2 == ENVIRON["U"] { print $3; exit }' <<<"$OLD")"
        case "$ps" in MERGED|CLOSED) shut="$ps" ;; *) live=1 ;; esac
      done
      [ -n "$shut" ] && [ "$live" = 0 ] || continue
      bash "$FOLD" --list "$inst/$t" open_questions 2>/dev/null \
        | grep -E '^Q[0-9]+: do: (check the ✗ criteria|slice [0-9 ]+ of task-[0-9]+ has no PR)' | grep -qvF ' --- ' && continue
      echo "DELTA: $t pr $shut unreflected — the full tick owes it."; exit 1
    done <<EOF
$(printf '%s\n' "$FP" | grep '^task ')
EOF
    if [ "$FP" = "$OLD" ]; then
      owed_work
      due_work
      remote_ahead
      # Reported verbatim as the whole tick, so it names the next check — else a human
      # cannot tell a quiet loop from a stopped one.
      echo "IDLE: fingerprint unchanged since $(sed -n 's/^recorded: //p' "$STATE" | head -n1) — nothing moved$deferred; next check $next_check."
      exit 0
    fi
    moved="$(diff <(printf '%s\n' "$OLD") <(printf '%s\n' "$FP") 2>/dev/null | grep '^[<>]')"
    echo "DELTA: the fingerprint moved — $(awk '{ k = $2; sub(/:$/, "", k); if (k == "") k = "-" } !s[k]++ { n++; if (n <= 3) o = o (n > 1 ? "," : "") k }
      END { print (o == "" ? "unknown" : o) (n > 3 ? ",+" n - 3 : "") }' <<<"$moved")"
    # Named, not just detected: the full tick re-derives everything anyway, so these
    # lines are a hint for the report, never the orientation.
    sed -e 's/^</  was: /' -e 's/^>/  now: /' <<<"$moved" | head -20
    exit 1
    ;;
esac
