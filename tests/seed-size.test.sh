#!/usr/bin/env bash
#
# seed-size.test.sh — the per-turn instruction cost of `seed/CLAUDE.md`, finally pinned.
#
# The harness-native objective has carried this criterion since 2026-08-23: "the
# per-turn instruction cost stops growing and then falls … Tracked by: that command, at
# each re-audit — not yet by a test, which is the next thing to fix about this
# criterion." Unmeasured, the file grew 17,018 → 22,136 bytes in nine days. This is
# that test.
#
# THE CEILING IS A RATCHET, NOT AN ASPIRATION — the machinery-ceiling lesson applied at
# the size where it works: ONE constant in ONE file that no other PR re-measures, so it
# cannot collide across branches the way the retired 944-line ceiling test did.
# Lowering it is always free. Raising it is a deliberate act: change the number in the
# same commit as the growth and say why in the PR body. The objective's stated target
# is 8,000 bytes; the distance from this ceiling to that target is pinned rules the
# owner has so far chosen to keep always-loaded (pr-body-shape.test.sh and
# session-banner.test.sh name them), so closing it is the owner's call, not a diet's.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SEED="$REPO/plugin/seed/CLAUDE.md"
# 12800 -> 12816 (ai-bridge-v2/task-027). The ratchet's own protocol: raise it in the same
# commit as the growth and say why in the PR body. The growth is 26 bytes on the
# PR-sizing bullet, which now names `maxPrFiles` beside `maxPrLoc` — a second threshold an
# agent has to know before it opens a PR, and one it cannot infer from the first. Set to the
# measured size and not rounded up, so the next byte is the next deliberate act.
# 12816 -> 12980 (ai-bridge-next/task-007). +164 bytes on the "reading the KB" paragraph,
# which the task's criterion 5 replaces: it now carries the three-at-most cap and that a
# superseded row is history, neither of which the old wording said. Same protocol — flagged
# in the PR body, measured not rounded.
# 12980 -> 13452 (ai-bridge-next/task-022). +472 bytes for the one sentence that defines
# what a bare `scripts/<x>.sh` means, plus the shell that resolves it — 46 references in
# the seed pointed at a directory a data-only bundle does not have. Measured, not rounded.
# 13452 -> 13650 (ai-bridge-next/task-031). +198 bytes: the "no AI attribution" invariant
# is replaced by the rule that supersedes it — the trailer stays, the brief carries the
# resolved `commitAttribution`, `none` is the opt-out. Trimmed twice before raising, and
# an invariant an agent must hold before its first commit has to be always-loaded, exactly
# as the prohibition it replaces was. Measured, not rounded; flagged in the PR body.
# 13650 -> 13924 (ai-bridge-2x/task-004). +274 bytes: `/<plugin>:init` is now the one
# command to run after a plugin update — it stamps the seed AND runs the check-and-fix
# pass — and `/<plugin>:welcome` no longer fixes anything. Which command brings a bundle
# up to the installed plugin is something an agent must know before its first stamp, so
# it is always-loaded like the invariants around it. Measured, not rounded; flagged in
# the PR body.
# 13924 -> 13964 (ai-bridge-2x/task-011). +40 bytes: the answer instruction now shows the
# stamped form, `<ISO 8601> by <login> · <entry>`. The human reads this file when they type
# the ` --- ` reply, so the shape their answer lands in has to be here rather than one
# document away; written as the shortest form that still shows the `by`. Measured, not
# rounded; flagged in the PR body.
# 13964 -> 14622 (launcher-verification-contract/task-009). +658 bytes for two rules four
# stamped bundles had each written by hand: don't manufacture a decision out of a side
# effect that is not live yet (§ Ad-hoc requests), and generic browser labels are a Claude
# Code defect — request all the open browsers and let the human pick. Both govern what the
# MAIN THREAD does before it dispatches anything, so neither can live one document away.
# Measured, not rounded; flagged in the PR body.
# 14622 -> 14737 (launcher-verification-contract/task-006). +115 bytes: the rule promoted
# above now names the general rule it is the narrow case of, in CONVENTIONS.md. The link is
# in the seed because the main thread reads this file and not that one, and a rule with no
# route to its general form is re-derived narrowly. Measured, not rounded; flagged in the PR
# body.
# 14737 -> 14938 (dispatch-reporting-defects/task-016). +201 bytes: the `AB="$(ls …)"`
# snippet, which no permission rule can match, is replaced by the one-command-per-call
# shape and the one-line why the task's criterion 4 requires. Measured, not rounded.
# 14938 -> 16102 (dispatch-reporting-defects/task-028). +1,170 bytes, 15 lines: the
# `Needs you:` reply vocabulary and its carve-out — promote and merge are never inferred
# from a glyph. The main thread reads replies, and only this file reaches it on every
# install; the task capped the addition at 20 lines. Measured, not rounded.
# 16102 -> 16264 (blocked-rounds-resume/task-001). +170 bytes, 2 lines: the standing grant
# for the tick's `claude stop` on a recorded round, which the task's criterion 5 requires the
# seed to state where the human reads it. Trimmed from 6 lines first. Measured, not rounded.
# 16264 -> 16402 (fix/blocked-needs-stop-and-husky). +138 bytes, 2 lines: the standing grant
# now names the two other sessions the tick stops — one whose `needs` it filed as a `👉 do`
# hand-off, and a done task's — and the reply carve-out says a number on a `👉 do` row runs
# none of its text (a row can read "merge terraform#866", and the main thread reads replies
# from this file only). Trimmed from 4 added lines first. Measured, not rounded; flagged in
# the PR body.
# 16402 -> 16783 (local-doc-links, 2026-10-29). +381 bytes on "Reporting progress": a local
# file is a markdown link whose target is its ABSOLUTE path, never a bare path, a GitHub URL
# or AWAITING.md's bundle-relative target — the owner had three unopenable or unreadable
# Needs-you lists in a row before the rule was written down. Measured, not rounded.
# 16783 -> 16095 (hygiene/task-005, 2026-11-09). -664 bytes: the generic "Planning & thinking",
# "Parallelism & delegation" and "Compounding engineering" session defaults are deleted; their
# specific forms already sit under the role and brief rules. The ceiling follows the file down.
# 16095 -> 16083 (article-batch-8-hygiene/task-013, 2026-11-10). -12 bytes: the command table
# drops pr-review-request and gains whats-up, answer, prune-wt and a /pane line; .loopd/ paths
# and the cut docs/sharing.md citation are paid for by tighter close-project, new-project and
# two-gates prose. The ceiling is not lowered: the margin is noise.
# 16095 -> 16255 (recommendation-on-every-decision/task-004, 2026-11-17). +160 bytes, 1 line
# on "Reporting progress": a command the human runs is its own line of inline code — a
# bulleted command pasted `-` into the owner's shell. Measured, not rounded.
# 16255 -> 16376 (recommendation-on-every-decision/task-005, 2026-11-17). +121 bytes, 1 line
# on "Reporting progress": a lone merge or close whose verb is the advice carries no
# Recommend: — the owner found "Recommend: merge." redundant. Measured, not rounded.
# 16376 -> 16700 (answer-recording-stays-out-of-main-thread/task-001, 2026-11-18). +324 bytes,
# 4 lines on "Reporting progress": an answer is one answer.sh call, never a hand edit, and a
# conditional grant is answer.sh --grant, never auto-memory — the main thread hand-edited task
# docs with perl and saved a grant to memory. Capped at 400 by the task. Measured, not rounded.
# 16700 -> 15872 (consistent-chat-formatting/task-001, 2026-11-25). -828 bytes: the link,
# command and output-style lines restating the Brief style become pointers to it. Measured.
# 15872 -> 16470 (prefer-tasks-in-open-projects/task-002, 2026-11-28). +598 bytes, 8 lines: the
# /loopd:add-task row and the rule to run open-project-match.sh before suggesting a new project.
# The main thread suggests commands from this file only. Measured, not rounded.
# 16470 -> 16775 (upstream-papercut-fixes/task-011, 2026-11-29). +305 bytes, 4 lines on the
# agent-question rule: a critique concern the installed mode delegates is left to the tick,
# through yolo-default.sh; the owner chose the raise over a cut. Measured, not rounded.
# 16775 -> 16989 (needs-you-prom-verb/task-001, 2026-12-02). +214 bytes, 3 lines: the reply
# token allowed after `Recommend:`, the `3-19` range form, and the rule that a range acts only
# on rows of the typed verb; the owner chose the raise over a cut. Measured, not rounded.
# 16989 -> 17400 (needs-you-prom-verb/task-004, 2026-12-03). +411 bytes, 5 lines: the typed
# all-at-once line takes each row's recommendation, `ans N` included (the owner's Q4 amends the
# never-on-the-owner's-behalf rule), and its numbers map to paths first (Q10). Measured, not rounded.
# 17400 -> 17409 (session-friction/task-005, 2026-12-03). +11 bytes, 0 lines: the session's
# validate command now passes `--baseline`, which the task's criterion 5 places in this file. Measured, not rounded.
# 17409 -> 17506 (pane-and-terminal-same-needs-you/task-002, 2026-12-06). +97 bytes, 1 line: copy
# needs-you-block.sh's all-at-once line unchanged, never compose one; criterion 5 places it here. Measured.
# 17506 -> 17856 (reply-sh-deterministic-reply-dispatcher/task-002, 2026-12-08). +350 bytes: a typed id-list reply goes to reply.sh, each exit named. Measured.
# 17856 -> 17992 (loopd-core/task-011, 2026-12-09). +136 bytes, 2 lines: relay the AWAITING.md queue as needs-you-block.sh prints it, own items under a separate heading (criterion 1). Measured.
# 17992 -> 18193 (yolo-means-yolo/task-007, 2026-12-11). +209 bytes, 2 lines: the allow rules are exact per read-only script of one version, auto mode drops a wildcard path, re-stamp after an update, writing scripts not pre-allowed; criterion 5 places it here. Measured.
# 18193 -> 18276 (yolo-means-yolo/task-008, 2026-12-11). +83 bytes, 1 line: a main-session recovery note is answer.sh --note, never a grant; criterion 5 places it here. Measured.
# 18276 -> 18423 (loopd-core/task-027, 2026-12-11). +147 bytes: a re-stamp drops rules of a gone root or version, and the path recipe resolves the space-free root under CLAUDE_CONFIG_DIR; criteria 3 and 4 place them here. Measured.
# 18423 -> 18446 (loopd-core/task-047, 2026-12-13). +32 bytes on an 18414-byte file: the standing grant names the transport-error stop; criterion 10 (D234) places it here. Measured.
# 18446 -> 18492 (loopd-core/task-054, 2026-12-14). +46 bytes, 0 lines: reply.sh's exit 0 names `queued`, the ok the next tick applies; criterion 8 places it here. Measured.
# 18492 -> 18619 (loopd-core/task-060, 2026-12-15). +127 bytes, 2 lines: Optional (n): rows (ready research, a not_before: hold, a held merge) are uncounted, never chased; criterion 7 places it here. Measured.
CEILING=18619

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-58s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-58s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

size="$(wc -c < "$SEED" | tr -d ' ')"
ok "seed/CLAUDE.md exists"                     "$([ -f "$SEED" ] && echo yes || echo no)" yes
ok "…and is under the ${CEILING}-byte ceiling (is: ${size})" \
   "$([ "$size" -le "$CEILING" ] && echo yes || echo no)" yes

# Non-vacuity: the same comparison, fed a fixture past the ceiling, must FAIL — a check
# that can only pass is not a check.
TMP="$(mktemp -d "${TMPDIR:-/tmp}/seedsize.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
head -c "$((CEILING + 1))" /dev/zero | tr '\0' 'x' > "$TMP/oversized.md"
over="$(wc -c < "$TMP/oversized.md" | tr -d ' ')"
ok "a fixture one byte past the ceiling FAILS the identical check" \
   "$([ "$over" -le "$CEILING" ] && echo yes || echo no)" no

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
