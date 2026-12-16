#!/usr/bin/env bash
#
# welcome.sh — the welcome command (plugin skill `/welcome`), in three forms.
#
#   welcome.sh                      reprint the SessionStart banner
#   welcome.sh check  [flags]       report the state of this instance
#   welcome.sh fix    [flags]       the repair pass — run ONLY by /<plugin>:init
#
# `fix` lives inside `/<plugin>:init`: it stamps the bundle, then runs this file's pass with
# `LOOPD_INIT_PASS=1`. Called without that variable, `fix` is a usage error (exit 2).
#
# WHAT THIS IS NOT, because the rejected shape is the one that keeps getting proposed. It
# does NOT load rules into context. `CLAUDE.md` is injected into every turn and the banner
# already fires unprompted, and of the failures this file was written from, not one was
# caused by a rule not being loaded — every one was invisible STATE (a stamp taken from a
# stale template clone that printed `already linked` and changed nothing; config keys left
# uncommitted; an instance configured to call a hook it did not have) or a missing READER.
# Reciting rules costs context every session and enforces nothing.
#
# So the rule for every line this file prints: it is a FACT THAT CAN BE FALSE, with its
# evidence. Never a reminder, never a convention, never "always use the loop". If a line
# would read the same on a healthy instance and a broken one, it does not belong here.
#
# ---------------------------------------------------------------------------------------
# THE ONE LIST, AND WHY IT IS ONE
# ---------------------------------------------------------------------------------------
# `check` and `fix` read `CHECKS` below and nothing else. Two lists drift — the checker
# learns about seven things, the fixer about five, and the gap is silent — so `fix` does
# not know the name of a single check: it walks the same rows, reads the TIER each row
# declares, and dispatches on that. Adding a check is one edit in one place (a row here
# plus its `check_<id>` function), and `assert_no_rogue_fixers` below turns the invariant
# into a refusal rather than a convention.
#
# THE THREE TIERS ARE A RISK CLASSIFICATION, NOT A PRIORITY. Collapsing them is how this
# command becomes dangerous:
#
#   idempotent  re-running the repair on an already-correct instance changes nothing, and
#               the repair has exactly one right answer. `fix` ACTS.
#   ambiguous   whether it is even wrong is a judgement only the human can make. `fix`
#               PRINTS. Measured 2026-08-30: an instance carried an uncommitted
#               `maxPrLoc: 2000 -> 500` that was a deliberate decision by its owner, made
#               minutes earlier and indistinguishable to a checker from drift. A `fix`
#               that "helpfully" reverted it would have destroyed that choice.
#               UNCOMMITTED CONFIG IS A QUESTION, NEVER A DEFECT.
#   human       acting is unsafe even when the diagnosis is right. `fix` PRINTS. The live
#               case is `.tick-lock`: `tick-lock.sh release` is documented as the
#               human's override (`/<plugin>:dispatch`, `SCHEMA.md`), and a `fix` that cleared a
#               lock it judged stale re-opens the double-dispatch that ran two ticks
#               concurrently for 34 minutes on 2026-08-29. A long tick is not a dead one.
#   note        information only: the row never reports a problem, so `fix` has nothing to
#               act on. `fix` PRINTS.
#
# The two SHIP-BLOCKERS are structural, not a promise: there is no `fix_config_uncommitted`
# and no `fix_tick_lock` in this file, the dispatcher calls `fix_<id>` only for a row whose
# declared tier is `idempotent`, and `check` and `fix` both REFUSE TO RUN if either function
# is ever defined (the banner form `exec`s before that point, deliberately — it dispatches
# no repair, and nothing may come between it and the hook). `tests/welcome-command.test.sh` asserts the non-action against a modified
# config and a stale lock — the two files come out byte-identical, unstaged and unremoved.
#
# ---------------------------------------------------------------------------------------
# NEVER WRITES OUTSIDE `fix`, AND NEVER FAILS LOUDLY
# ---------------------------------------------------------------------------------------
# `check` reads. Every unknown — no git, no remote-tracking ref, no python3, no template,
# an instance that is not a checkout — is reported AS a fact ("cannot compare, because X")
# and never as an error and never as a warning. A false alarm trains the human to ignore
# the true one, which is the failure mode this whole file exists to prevent; `check` exits
# 0 on every path except a usage error, because its caller can be a SessionStart hook and a
# non-zero exit there is a failed hook, not a message.
#
# WHICH EMPHASIS SURVIVES DEPENDS ON WHO IS READING, AND IT WAS MEASURED. `check` output is
# read three ways and two of them render different things — Claude Code 2.1.251, probed
# 2026-08-30 by emitting candidates and reading the bytes the terminal received:
#
#   relayed by the model (`/<plugin>:welcome check` in a session)   markdown renders; ANSI DOES NOT.
#       0 of 4 ESC bytes survived the relay and the human was left reading a literal `[1m`.
#       Single newlines and leading indent survive, so the block keeps its shape.
#   a human's terminal (`bash welcome.sh check`)   ANSI renders; markdown does not.
#   inlined into the SessionStart banner (`--banner`)        NEITHER, here. That channel does
#       render ANSI — but `session-banner.sh` owns the weight of every line it prints, so
#       this side stays plain and the banner colours it. Two writers on one line is how a
#       column drifts.
#
# Hence `--style`, resolved below. The SIGIL IS NEVER INSIDE THE EMPHASIS: `⚠ **text**`, not
# `**⚠ text**`, so `^⚠` keeps matching for the banner's filter and for the harness whatever
# the style is.
#
# GENERIC PLUGIN FILE — ships inside this plugin; it reads no org, repo or path literal,
# and no brand literal either: every message below spells the name through `$PLUGIN_NAME`,
# which plugin-name.sh derives. tests/banner-user-channel.test.sh asserts this file carries
# no copy of the brand — its proof that the wrapper prints no banner text of its own, and
# the reason a rename does not reach in here. Verified by tests/welcome-command.test.sh.
#
# EVERY `check_*` AND `fix_*` FUNCTION IS INVOKED INDIRECTLY, by a name built from the row
# in `CHECKS` — which is the whole design, and is exactly what shellcheck cannot see. The
# disable is file-scoped rather than repeated eleven times, and the wiring the linter is
# thereby stopped from checking is checked properly instead, at runtime, by
# `assert_list_is_wired`: a row with no function makes the command refuse to start.
# shellcheck disable=SC2329
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2

# =========================================================================================
# THE LIST. `id|tier|banner`
# =========================================================================================
# `banner` says whether the row is allowed to speak on the SessionStart path. It is a
# COLUMN HERE rather than a second list in the hook, for the same reason `tier` is: the
# hook must not carry the name of a check. Two rows say `no` and both for the banner's own
# "only fire what is true, and never twice" rule —
#
#   template-behind    the banner already prints the VERSION drift line, from the same
#                      helper this row delegates to; the commits-behind fact is the
#                      on-demand half and would otherwise print a second line about the
#                      same clone at every session start.
#   config-layers      the banner's settings table already carries the FROM column, which
#                      IS this fact, laid out better.
#
# Order is execution order, and it is load-bearing for `fix`: pulling the template clone
# must happen before re-stamping from it, or the stamp is taken from the stale tree — the
# exact failure that produced this file.
CHECKS='template-behind|idempotent|no
bundle-unmigrated|human|yes
bundle-unconverted|idempotent|yes
seed-drift|idempotent|no
config-uncommitted|ambiguous|yes
config-layers|ambiguous|no
config-unknown-keys|ambiguous|yes
review-config|ambiguous|yes
output-style|ambiguous|no
bash-edit-diff|ambiguous|no
clean-copy-rule|ambiguous|no
script-rules|idempotent|yes
tick-lock|human|yes
ledger-union|ambiguous|yes
orphan-processes|human|yes
memory-stale|human|no
ts-lsp-binary|human|no
bg-settings-flag|human|no
state-prune|human|no
agent-budget|human|no
python-core|note|no
gate-file-merges|note|no
stray-folders|note|no'

# =========================================================================================
# ARGUMENTS
# =========================================================================================
FORM=""; ROOT=""; TEMPLATE=""; ONLY_PROBLEMS=0; BANNER_ONLY=0; FETCH=0
LIST=0; STYLE=auto

# usage — the three forms and their flags, on stderr so `--help` never pollutes a pipeline.
usage() {
  cat >&2 <<'USAGE'
Usage: welcome.sh [banner]                       reprint the SessionStart banner
       welcome.sh check [--instance DIR] [--template DIR] [--fetch]
                          [--only-problems] [--banner] [--list]
                          [--style auto|markdown|ansi|plain]
The repair pass (fix) runs inside /<plugin>:init, never on its own.
USAGE
}

# The form is the FIRST argument or nothing. Anything else is a flag, and an unrecognised
# flag is fatal here (unlike the banner, which is a hook and must start anyway): this is an
# interactive command, and silently ignoring `--intsance` would report on the wrong root.
case "${1:-}" in
  check)       FORM=check; shift ;;
  fix)         [ -n "${LOOPD_INIT_PASS:-}${AI_BRIDGE_INIT_PASS:-}" ] || { usage; exit 2; }
               FORM=fix; shift ;;
  banner)      FORM=banner; shift ;;
  -h|--help)   usage; exit 0 ;;
  "")          FORM=banner ;;
  -*)          FORM=banner ;;   # `welcome.sh --color=never` — flags belong to the banner
  *)           usage; exit 2 ;;
esac

# Everything left over on the banner path stays in `$@` untouched, including flags this
# file has never heard of: it is the one form that must not grow a second opinion about its
# own options. `"$@"` is also the one array expansion that is safe under `set -u` when it is
# empty, on the bash 3.2 macOS still ships.
if [ "$FORM" != banner ]; then
  while [ $# -gt 0 ]; do
    case "$1" in
      --instance)    [ $# -ge 2 ] || { echo "${PLUGIN_NAME}: --instance needs a directory" >&2; exit 2; }; ROOT="$2"; shift 2 ;;
      --instance=*)  ROOT="${1#--instance=}"; shift ;;
      --template)    [ $# -ge 2 ] || { echo "${PLUGIN_NAME}: --template needs a directory" >&2; exit 2; }; TEMPLATE="$2"; shift 2 ;;
      --template=*)  TEMPLATE="${1#--template=}"; shift ;;
      --only-problems) ONLY_PROBLEMS=1; shift ;;
      --banner)      BANNER_ONLY=1; shift ;;
      --list)        LIST=1; shift ;;
      --style)       [ $# -ge 2 ] || { echo "${PLUGIN_NAME}: --style needs a value" >&2; exit 2; }; STYLE="$2"; shift 2 ;;
      --style=*)     STYLE="${1#--style=}"; shift ;;
      --fetch)       FETCH=1; shift ;;
      -h|--help)     usage; exit 0 ;;
      *)             echo "${PLUGIN_NAME}: unknown argument: $1" >&2; usage; exit 2 ;;
    esac
  done
fi

[ -n "$ROOT" ] || ROOT="${CLAUDE_PROJECT_DIR:-$PWD}"

# WHERE THE SIBLING MACHINERY IS. Beside this file, always — it is the plugin's own
# `scripts/` directory and this script is executing out of it, so `dirname $0` is right by
# construction whether the plugin came from a marketplace cache or a checkout of this repo.
# The hooks are one level up, in the plugin's `hooks/`.
SELF_PATH="${BASH_SOURCE[0]:-$0}"
case "$SELF_PATH" in /*) ;; *) SELF_PATH="$PWD/$SELF_PATH" ;; esac
if [ -L "$SELF_PATH" ]; then
  _t="$(readlink "$SELF_PATH" 2>/dev/null || printf '%s' "$SELF_PATH")"
  case "$_t" in /*) SELF_PATH="$_t" ;; *) SELF_PATH="$(dirname "$SELF_PATH")/$_t" ;; esac
fi
_d="$(dirname "$SELF_PATH")"; if [ -L "$_d" ] && [ ! -f "$(dirname "$_d")/VERSION" ]; then _t="$(readlink "$_d")"; case "$_t" in /*) _d="$_t" ;; *) _d="$(dirname "$_d")/$_t" ;; esac; fi
BIN="$(cd "$_d" && pwd)"
PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$BIN/.." && pwd)}"
HOOKS="$PLUGIN_ROOT/hooks"

# WHERE THE TEMPLATE CHECKOUT IS — the repo AROUND the plugin, when there is one. It is
# used for exactly one thing: comparing this plugin's VERSION against the remote's. A
# plugin installed from a marketplace sits inside a clone of this repo, so it is normally
# there; a plugin vendored some other way has none, and that is reported as "cannot
# compare" rather than guessed at.
#
# NOTE WHAT THIS IS NOT ANY MORE. It used to be the checkout an instance's symlinks
# pointed into, derived from a marker in this file's own path. A
# bundle has no such links, so there is no per-bundle template at all — one plugin per
# machine answers for every bundle on it.
if [ -z "$TEMPLATE" ]; then
  TEMPLATE="$(cd "$BIN/../.." 2>/dev/null && pwd || true)"
  [ -n "$TEMPLATE" ] && [ -f "$TEMPLATE/VERSION" ] || TEMPLATE=""
fi
[ -n "$TEMPLATE" ] && [ -d "$TEMPLATE" ] || TEMPLATE=""

# =========================================================================================
# FORM 1 — THE BANNER. One `exec`, no output of its own, ever.
# =========================================================================================
# IT INVOKES THE HOOK, IT DOES NOT REPRODUCE IT. The banner is `session-banner.sh` and this
# form exists for one reason: a long session scrolls it out of view. Any line printed here
# — a header, a "reprinting…", a blank line — is a way for the two to differ, and the
# moment they differ this form is wrong. `exec` rather than a call so even the exit status
# is the hook's own. `tests/welcome-command.test.sh` asserts the output is BYTE-IDENTICAL
# to the hook's own, in the rendering this run asked the hook for.
#
# IT ASKS FOR THE RENDERING ITS READER CAN SEE, AND THAT IS THE ONLY OPINION IT HAS. When
# stdout is a pipe, this form IS the `/welcome` relay path: the output is relayed by the model
# into an assistant message, which renders markdown and destroys ANSI (measured — 0 of 4 ESC
# bytes reached the reader). So it asks the hook for `--format md`, the hook's third
# rendering, whose only difference from the plain text one is `**…**` on the identity line
# and the two table headers. A terminal gets the bare form and its SGR, exactly as before.
#
# `--no-logo`: relayed through markdown the ship loses its leading space and its colour, so
# the human saw a shifted second copy under the Bash tool's own. Arguments pass through as is.
# THE LADDER IS THE SAME ONE `--style` RESOLVES BELOW, and deliberately: `NO_COLOR` first,
# because it is the READER's opt-out and emphasis on a channel that draws `**bold**` as bold
# is that reader's colour. `--style` has no counterpart here — a caller that wants a specific
# rendering passes the hook's own `--format`, which is why ANY argument leaves this decision
# alone. That is the one form that must not grow a second opinion about its own options: the
# flags belong to the banner, and `bash welcome.sh --format json` must reach it
# unedited.
#
# `CLAUDE_PROJECT_DIR` is exported because it is the only thing the hook reads to decide
# which instance it is describing. This form takes none of our own flags — `--instance` is a
# `check`/`fix` option — so the value is whatever the environment already said, or this
# directory; setting it explicitly is what makes `bash welcome.sh` from an
# instance root print the same thing the hook prints at session start.
if [ "$FORM" = banner ]; then
  hook="$HOOKS/session-banner.sh"
  if [ ! -f "$hook" ]; then
    echo "${PLUGIN_NAME}: the session banner is not where this script expects it ($hook)." >&2
    echo "           That is a broken plugin install, not a bundle problem. Re-install:" >&2
    echo "           /plugin install ${PLUGIN_NAME}@${PLUGIN_MARKETPLACE}, then restart Claude Code." >&2
    exit 2
  fi
  export CLAUDE_PROJECT_DIR="$ROOT"
  if [ $# -eq 0 ]; then
    # `--full` because the two tables are what `welcome` is documented BY: the SessionStart
    # banner drops them to hold 12 lines, and a human who typed the command asked to look.
    if [ -z "${NO_COLOR:-}" ] && [ ! -t 1 ]; then
      exec bash "$hook" --format md --no-logo --full
    fi
    exec bash "$hook" --no-logo --full
  fi
  exec bash "$hook" "$@"
fi

# =========================================================================================
# SHARED PLUMBING FOR THE CHECKS
# =========================================================================================
# A check function prints its lines and RETURNS 1 when it found a problem, 0 otherwise. The
# return code is the only channel that survives the command substitution the runner wraps
# it in, which is why `warn` sets a flag the function returns rather than a global.
#
# THREE LINE KINDS, AND THE DIFFERENCE IS NOT COSMETIC. `--only-problems` — the
# SessionStart path — keeps `warn` and `hint` lines and drops everything else, so the
# banner gains AT MOST TWO LINES PER FAILING CHECK: what is wrong, and the one command
# that addresses it. That bound is the whole reason `hint` exists as its own helper rather
# than as a `note` someone remembered to keep short: the banner has a measured line budget
# (tests/session-banner.test.sh), and a section that can grow with the number of affected
# files would blow it the first time an instance is badly out of date — which is precisely
# when the banner most needs to stay readable. Emit ONE `hint` per check.
# ---------------------------------------------------------------------------------------
# STYLE — which emphasis this run's reader can actually see.
# ---------------------------------------------------------------------------------------
# RESOLVED ONCE, HERE, AND THE ORDER OF THE TESTS IS THE WHOLE OF IT:
#
#   NO_COLOR set and non-empty  -> plain.    The template's one opt-out (print-board.sh,
#                                            session-banner.sh state the same contract), and
#                                            it covers markdown too: bold is not "not colour"
#                                            when the client renders it AS colour, and one
#                                            switch a reader already knows beats a second one.
#   --style markdown|ansi|plain -> as asked. A caller that knows its reader.
#   --banner                    -> plain.    session-banner.sh inlines this block and colours
#                                            it; see the header.
#   stdout is a terminal        -> ansi.     A human ran it by hand.
#   otherwise                   -> markdown. A pipe here is the Bash tool, and what comes out
#                                            of it is relayed into an assistant message. That
#                                            was measured rendering markdown and DESTROYING
#                                            ANSI, so this is the branch `/<plugin>:welcome check`
#                                            actually takes.
#
# `NO_COLOR` IS TESTED BEFORE `--style`, AND THAT ORDER IS THE WHOLE OF THE CONTRACT. It is
# the READER's opt-out, set in their environment; `--style` is the CALLER's guess about that
# reader. A caller cannot consent on the reader's behalf, so `--style ansi` under `NO_COLOR=1`
# is the one combination that has to lose — the alternative is an opt-out that holds only for
# the paths which happen not to pass a style, i.e. one that works until something uses the
# flag. `markdown` loses to it for the same reason `auto` does: the client renders bold AS
# emphasis, so it is not "not colour" (see the first entry above).
#
# AN UNRECOGNISED VALUE IS `auto`, not fatal: `check` can be called from a SessionStart hook,
# and exiting 2 over a spelling mistake in a style name would cost the whole banner.
if [ -n "${NO_COLOR:-}" ]; then STYLE=plain
else
  case "$STYLE" in
    markdown|ansi|plain) ;;
    *) if   [ "$BANNER_ONLY" -eq 1 ]; then STYLE=plain
       elif [ -t 1 ];                 then STYLE=ansi
       else                                STYLE=markdown
       fi ;;
  esac
fi
# The ansi spelling comes from `cli-theme.sh` and nowhere else. `warn` is the one line here
# that carries emphasis and it is a fact that is false for this reader, so it is pink.
_B_ON=""; _B_OFF=""
case "$STYLE" in
  markdown) _B_ON='**'; _B_OFF='**' ;;
  ansi)     # shellcheck source=cli-theme.sh
            . "$(dirname "${BASH_SOURCE[0]:-$0}")/cli-theme.sh" 2>/dev/null
            command -v ab_theme >/dev/null 2>&1 || ab_theme() { :; }
            ab_theme 1 auto
            _B_ON="${T_BOLD:-}${T_PINK:-}"; _B_OFF="${T_OFF:-}" ;;
esac

_warned=0
# warn <text> — a fact that is FALSE here, and the only kind that sets the found-a-problem
# flag its check returns. Survives `--only-problems`.
#
# THE ONE LINE IN THIS FILE THAT CARRIES EMPHASIS, AND THAT IS DELIBERATE. `good` is left
# plain, `note` and `hint` are left plain: a reader scanning `check` is looking for the row
# that is WRONG, and a page where every kind of line has its own decoration gives them
# nothing to find. Emphasis here tracks significance, so it goes on exactly the lines that
# set the found-a-problem flag.
#
# THE SIGIL STAYS OUTSIDE IT. `⚠ **text**`, never `**⚠ text**` — `session-banner.sh` filters
# this block with `grep -e '^⚠'` and the harness pins the same anchor, so the line must start
# with the sigil in every style.
warn() { _warned=1; printf '%s\n' "⚠ ${_B_ON}$*${_B_OFF}"; }
# good <text> — the same fact, true. Dropped by `--only-problems`; never silent otherwise.
good() { printf '%s\n' "✓ $*"; }
# note <text> — indented evidence under the line above it. Dropped by `--only-problems`.
note() { printf '%s\n' "    $*"; }
# hint <text> — the ONE command that addresses the warning above it. Survives
# `--only-problems`; emit at most one per check, which is what bounds the banner section.
hint() { printf '%s\n' "    ↳ $*"; }

# tier_note <tier> — what `fix` does with a row of this tier, said in `fix`'s own output so
# the human is never left to infer why something was reported and not repaired.
tier_note() {
  case "$1" in
    idempotent) printf '%s' "idempotent — repairing it has one right answer and re-running changes nothing" ;;
    ambiguous)  printf '%s' "ambiguous — whether this is even wrong is your call, so fix printed it and did nothing" ;;
    human)      printf '%s' "yours — acting on this is unsafe even when the diagnosis is right, so fix did nothing" ;;
    note)       printf '%s' "information only — there is nothing to repair" ;;
    *)          printf '%s' "unknown tier — treated as print-only" ;;
  esac
}

# fn_of <id> / fixfn_of <id> — the ONLY place a row's id becomes a function name. Both
# forms build the name the same way, which is what makes the one list one list.
fn_of() { printf 'check_%s' "$(printf '%s' "$1" | tr '-' '_')"; }
fixfn_of() { printf 'fix_%s' "$(printf '%s' "$1" | tr '-' '_')"; }

# git_ok <dir> — is this a git checkout we may ask questions of? Every caller treats "no"
# as a reportable fact, never an error.
git_ok() {
  command -v git >/dev/null 2>&1 || return 1
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1
}

# git_root_ok <dir> — git_ok, but only when <dir> is the checkout's own top level.
git_root_ok() {
  command -v git >/dev/null 2>&1 || return 1
  local top want
  top="$(env -u GIT_DIR git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -n "$top" ] || return 1
  top="$(cd -- "$top" 2>/dev/null && pwd -P)" || return 1
  want="$(cd -- "$1" 2>/dev/null && pwd -P)" || return 1
  [ -n "$top" ] && [ -n "$want" ] && [ "$top" = "$want" ]
}

# =========================================================================================
# CHECK 1 — template-behind (idempotent)
# =========================================================================================
# THE FACT: a stamp taken from this template clone would deliver what `origin` has.
#
# TWO EVIDENCE LINES, BECAUSE THE VERSION ALONE CANNOT SEE THIS. `check-template-version.sh`
# compares the `VERSION` file and is deliberately coarse — it detects drift across a bump
# and nothing finer, and its own header says a checkout parked on an old commit whose
# VERSION happens to equal the remote's is invisible to it. That invisible case is exactly
# what was measured twice in one day: stamping at `61535c9` while the default branch was
# three merges ahead reported `ok … (already linked)` for everything and changed nothing —
# output indistinguishable from a real stamp. So this row asks the commit graph too.
#
# THE VERSION VERDICT IS NOT RECOMPUTED HERE. It is delegated verbatim to the shipped
# helper, so there is no second reader of that question to drift from the first.
#
# NO NETWORK UNLESS ASKED. Without `--fetch` the comparison reads the remote-tracking ref
# already on disk, which can only ever UNDER-report — never a false alarm, and never a
# command that waits on a socket.
check_template_behind() {
  _warned=0
  local st here there pname state
  if [ -z "$TEMPLATE" ]; then
    # NO CHECKOUT ⇒ THE PLUGIN INSTALL IS THE SUBJECT, and it is judged by the very helper
    # the banner's Update row reads, so this row and that one can never disagree.
    if [ ! -f "$BIN/check-template-version.sh" ]; then
      good "plugin version: no checkout around this plugin, so drift cannot be judged"
      note "cannot compare VERSION drift: no check-template-version.sh at $BIN"
      return 0
    fi
    if [ "$FETCH" -eq 1 ]; then
      state="$(bash "$BIN/check-template-version.sh" --plugin "$PLUGIN_ROOT" --instance "$ROOT" --state --fetch 2>/dev/null)"
    else
      state="$(bash "$BIN/check-template-version.sh" --plugin "$PLUGIN_ROOT" --instance "$ROOT" --state 2>/dev/null)"
    fi
    IFS="$(printf '\t')" read -r st here there pname <<<"$state"
    case "${st:-}" in
      behind)  warn "plugin ${here} is behind the marketplace, which carries ${there}"
               hint "/${pname:-$PLUGIN_NAME}:update, then /reload-plugins" ;;
      current) good "plugin version: ${here} is what the marketplace's default branch carries" ;;
      *)       good "plugin version: the marketplace could not be read, so drift is not judged"
               note "a plugin installed from a marketplace has one; a vendored copy may not" ;;
    esac
    return "$_warned"
  fi
  if ! git_root_ok "$TEMPLATE"; then
    good "template clone at $TEMPLATE is not a git checkout — nothing to compare it to"
    return 0
  fi

  if [ "$FETCH" -eq 1 ]; then
    # A failed fetch is never a verdict. `GIT_TERMINAL_PROMPT=0` because the failure that
    # must not happen here is not an error, it is a HANG: an expired credential otherwise
    # asks for a username on the human's terminal.
    GIT_TERMINAL_PROMPT=0 git -C "$TEMPLATE" fetch --quiet origin >/dev/null 2>&1 || \
      note "(--fetch could not reach origin; comparing against the ref already on disk)"
  fi

  local ref behind version
  ref="$(git -C "$TEMPLATE" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"
  if [ -z "$ref" ]; then
    good "template clone: no origin/HEAD to compare against, so being behind cannot be seen"
    note "git -C $TEMPLATE remote set-head origin --auto   teaches it the default branch"
  else
    behind="$(git -C "$TEMPLATE" rev-list --count "HEAD..$ref" 2>/dev/null)"
    case "$behind" in
      ''|*[!0-9]*) good "template clone: cannot count commits against $ref, so it is not judged" ;;
      0)           good "template clone is level with $ref — a stamp from here delivers what origin has" ;;
      *)           warn "template clone is $behind commit(s) behind $ref — a stamp from here would be inert"
                   note "it would print 'already linked' for everything and change nothing"
                   hint "git -C $TEMPLATE pull --ff-only" ;;
    esac
  fi

  # The version half, delegated. Its output is multi-line and already written for a human.
  # `--fetch` is NOT passed on even when we were given it: the fetch above already updated
  # the remote-tracking ref this helper reads, so passing it would be a second network
  # round-trip for an answer that is already on disk.
  #
  # AND ITS ABSENCE IS ITSELF REPORTED. Silence here would let a level commit graph print a
  # clean row while the VERSION half of the same question went unasked — the one shape this
  # file exists to prevent, since "no line" and "nothing wrong" would then look identical.
  # A `note`, not a `warn`: a helper this instance never received is not a defect, and the
  # SessionStart path (`--only-problems`) drops it.
  if [ -f "$BIN/check-template-version.sh" ]; then
    version="$(bash "$BIN/check-template-version.sh" --template "$TEMPLATE" --instance "$ROOT" 2>/dev/null)"
    if [ -n "$version" ]; then
      _warned=1
      printf '%s\n' "$version" | sed 's/^/    /'
    fi
  else
    note "cannot compare VERSION drift: no check-template-version.sh at $BIN"
  fi
  return "$_warned"
}

# fix_template_behind — `git pull --ff-only`, and nothing else, ever.
#
# `--ff-only` IS THE IDEMPOTENCE. A merge or a rebase can conflict, and a conflicted
# template clone is a worse state than a stale one: it is stale AND now has a half-written
# working tree that a stamp would ship into every instance at once. Fast-forward or refuse.
# A dirty working tree refuses before the network call for the same reason.
fix_template_behind() {
  [ -n "$TEMPLATE" ] || { note "nothing to pull: no template checkout located"; return 0; }
  git_root_ok "$TEMPLATE" || { note "nothing to pull: $TEMPLATE is not a git checkout"; return 0; }
  if [ -n "$(git -C "$TEMPLATE" status --porcelain 2>/dev/null)" ]; then
    note "NOT pulled: the template checkout has uncommitted changes."
    note "A pull here is only safe when it is a fast-forward onto a clean tree. Deal with"
    note "those changes first: git -C $TEMPLATE status"
    return 0
  fi
  note "running: git -C $TEMPLATE pull --ff-only"
  if GIT_TERMINAL_PROMPT=0 git -C "$TEMPLATE" pull --ff-only 2>&1 | sed 's/^/      /'; then
    return 0
  fi
  note "the pull did not fast-forward — the checkout is unchanged. The supported route is"
  note "/${PLUGIN_NAME}:update, then /reload-plugins."
  return 0
}

# =========================================================================================
# CHECK 2 — bundle-unconverted (idempotent)
# =========================================================================================
# THE FACT: this bundle carries machinery symlinks into a template checkout, and/or seed
# documents this template has changed since the bundle was stamped.
#
# THIS ROW REPLACED `unstamped-machinery`, AND THE QUESTION INVERTED. That check asked
# which of the template's machinery files were NOT linked here, because a stamp was how a
# new machinery file reached a bundle. There is no machinery in a bundle now — it runs
# from the plugin root — so the question worth asking is the opposite one: is anything
# still linked? A LIVE link is as wrong as a dead one, and quieter: it resolves into a
# checkout that `claude plugin update` never touches, so the bundle runs machinery frozen
# at whatever that clone last pulled, with nothing anywhere saying so.
#
# THE OTHER HALF — a seed document a stamp cannot deliver — is CHECK 3 below, and it is a
# separate row on purpose: it has something to say on a healthy bundle, so it stays off the
# banner path while this one, which does not, stays on it.
#
# EMPTY IS AN ANSWER, NOT SILENCE. "No links at all" is the useful answer on most days and
# it prints as a `✓` line.
check_bundle_unconverted() {
  _warned=0
  # A walk of the whole bundle, not a probe list: the set of paths the old installer
  # stamped changed across template versions, so a closed list is wrong for exactly the
  # oldest bundles. `repos/` is excluded because it IS the derived view the stamp
  # maintains, and `find` does not follow symlinks so it cannot descend into a linked
  # repo. `.git` is pruned for speed.
  local l rel n=0 dead=0 shown=""
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    rel="${l#"$ROOT"/}"
    # THE SAME EXCLUSIONS THE SWEEP USES, and they have to be the same or this row warns
    # about something `/<plugin>:init` will never remove: `repos/` is the derived view,
    # and `projects/`, `knowledge/` and `objectives/` are DATA, where no installer ever
    # stamped machinery and a symlink is therefore the human's own.
    case "$rel" in
      repos|repos/*|projects|projects/*|knowledge|knowledge/*|objectives|objectives/*) continue ;;
    esac
    n=$((n + 1))
    [ -e "$l" ] || dead=$((dead + 1))
    [ "$n" -le 12 ] && shown="${shown:+$shown
}    $rel"
  done <<EOF
$(find "$ROOT" -name .git -prune -o -type l -print 2>/dev/null | sort)
EOF

  if [ "$n" -eq 0 ]; then
    good "no symlinks outside repos/ and the data dirs — no machinery, no template link"
    return 0
  fi
  _warned=1
  warn "$n symlink(s) outside repos/ and the data dirs — this bundle has not been converted ($dead already dead)"
  printf '%s\n' "$shown"
  [ "$n" -gt 12 ] && note "… and $((n - 12)) more"
  note "the machinery ships in the plugin now; a link into a checkout is frozen there"
  hint "/${PLUGIN_NAME}:init $ROOT"
  return "$_warned"
}

# check_bundle_unmigrated — plugin-owned files still sitting at the bundle ROOT.
#
# HUMAN TIER, and that is the whole point: the repair MOVES tracked files, which is not an
# idempotent repair this pass may make on its own. It names every file and prints the one
# command. Between a plugin update and the migration every reader looks at a path that is
# not there, and each of them treats absence as an off switch — so an un-migrated bundle
# reads as a switched-off one unless something says otherwise. This is that something.
check_bundle_unmigrated() {
  if ! ab_unmigrated "$ROOT"; then
    good "the 3.0 layout: plugin-owned files are under $AB_DIR/"
    return 0
  fi
  local pair old
  if [ -d "$ROOT/$AB_DIR_BEFORE" ]; then
    warn "this bundle still keeps its state in $AB_DIR_BEFORE/ — this plugin reads $AB_DIR/"
    printf '    %s/ -> %s/\n' "$AB_DIR_BEFORE" "$AB_DIR"
    [ ! -e "$ROOT/$AB_DIR" ] || note "$AB_DIR/ exists too — stamped before the migration; move it aside, the migration stops while it is there"
    note "every reader looks at the new path, and an absent one reads as 'switched off'"
    hint "cd $ROOT && migrate-bundle.sh        # then again with --apply"
    return 1
  fi
  warn "plugin-owned files are still at the bundle root — this bundle predates the 3.0 layout"
  for pair in $AB_MOVES; do
    old="${pair%%:*}"; [ -e "$ROOT/$old" ] && printf '    %s -> %s\n' "$old" "${pair#*:}"
  done
  note "every reader looks at the new path, and an absent one reads as 'switched off'"
  hint "cd $ROOT && migrate-bundle.sh        # then again with --apply"
  return 1
}

# fix_bundle_unconverted — run the bundle installer this plugin ships.
#
# `init-bundle.sh` removes machinery links, seeds-if-absent and retires the managed
# `.gitignore` block. It never removes bundle content and never overwrites a file the
# bundle owns. That is what makes re-running it the idempotent repair rather than a risk.
fix_bundle_unconverted() {
  if [ ! -f "$BIN/init-bundle.sh" ]; then
    note "NOT stamped: $BIN/init-bundle.sh is missing — re-install the plugin"
    return 0
  fi
  # The stamp inherits LOOPD_INIT_PASS and runs no pass — one extra stamp, never a loop.
  note "running: bash $BIN/init-bundle.sh --verbose $ROOT"
  bash "$BIN/init-bundle.sh" --verbose "$ROOT" 2>&1 | sed 's/^/      /'
  return 0
}

# =========================================================================================
# CHECK 3 — seed-drift (idempotent, and deliberately NOT on the banner path)
# =========================================================================================
# THE FACT: this template has changed a seed document since this bundle was stamped, and a
# stamp alone cannot deliver it — `seed/` is copied only where a path is ABSENT.
#
# `banner:no`, AND THAT IS THE WHOLE REASON IT IS ITS OWN ROW. Every bundle edits its
# `instance.config.json` and most edit `CLAUDE.md`, so this row has something to say on a
# perfectly healthy bundle — which on a SessionStart banner is wallpaper, and wallpaper is
# how the lines that matter come to be skipped. It belongs in `check`, where somebody asked.
#
# UNKNOWN IS A NOTE, NEVER A WARNING. "No merge base, so I cannot tell" is the shape every
# other row here reports as a fact; a plugin vendored without its git history would
# otherwise warn about every seed document there is.
check_seed_drift() {
  _warned=0
  if [ ! -f "$BIN/refresh-seeds.sh" ]; then
    note "cannot compare seed drift: no refresh-seeds.sh at $BIN"
    return 0
  fi
  local report drift unknown
  report="$(bash "$BIN/refresh-seeds.sh" "$ROOT" 2>/dev/null || true)"
  drift="$(printf '%s\n' "$report" | grep -E '^  (PORTABLE|DECIDABLE|CONFLICT) ' || true)"
  unknown="$(printf '%s\n' "$report" | grep -cE '^  UNKNOWN ' || true)"
  if [ -n "$drift" ]; then
    _warned=1
    warn "seed documents have drifted from this template — a stamp cannot deliver a seed edit"
    printf '%s\n' "$drift" | sed 's/^  /    /'
    hint "/${PLUGIN_NAME}:init $ROOT   (3-way merges what it can; conflicts stay yours)"
  else
    good "seed documents are in step with this template — nothing to port"
  fi
  if [ "${unknown:-0}" -gt 0 ] 2>/dev/null; then
    note "$unknown seed document(s) differ with no merge base to judge them by"
  fi
  return "$_warned"
}

# fix_seed_drift — the 3-way merge, applied.
#
# NEVER A COPY, AND NEVER OVER A CONFLICT. `refresh-seeds.sh --apply` writes the MERGE
# RESULT of (bundle, old seed, new seed) and reads it back; a hand-diverged file that
# conflicts is left exactly as it is and the conflicted merge is saved beside it as
# `.bak.<epoch>`. That is what makes this the idempotent tier rather than the human one.
fix_seed_drift() {
  if [ ! -f "$BIN/refresh-seeds.sh" ]; then
    note "NOT ported: $BIN/refresh-seeds.sh is missing — re-install the plugin"
    return 0
  fi
  note "running: bash $BIN/refresh-seeds.sh $ROOT --apply"
  bash "$BIN/refresh-seeds.sh" "$ROOT" --apply 2>&1 | sed 's/^/      /'
  return 0
}

# =========================================================================================
# CHECK 4 — config-uncommitted (AMBIGUOUS — SHIP-BLOCKER: never repaired)
# =========================================================================================
# THE FACT: `instance.config.json` / `instance.config.local.json` carry changes git has not
# recorded. That is ALL this says. It is a QUESTION, never a defect.
#
# On 2026-08-30 an instance carried an uncommitted `maxPrLoc: 2000 -> 500` that was a
# deliberate decision by the owner, taken minutes earlier, and completely indistinguishable
# from drift to anything that reads only the file. There is no `fix_config_uncommitted` in
# this file and there must never be one: reverting, staging or rewriting either file would
# have destroyed that choice, silently, while printing a success line.
#
# WHY ONLY TOP-LEVEL KEY NAMES ARE NAMED, AND NO VALUES. This output can land in session
# context. `people` maps humans to commit ADDRESSES — the banner's settings table excludes
# it for exactly this reason — so nothing nested is named and no value is ever printed. The
# scope test is indentation: a top-level key in these files sits at two spaces, `people`
# and `roleTiers` entries at four. It is a heuristic on a file this machinery itself
# writes, and it fails in the safe direction (a reformatted file names fewer keys, never
# more). The exact `git diff` command is printed instead, for a human, in their terminal.
check_config_uncommitted() {
  _warned=0
  if ! git_ok "$ROOT"; then
    good "config changes: this instance is not a git checkout, so nothing can be compared"
    return 0
  fi

  local f st keys n
  for f in instance.config.json instance.config.local.json; do
    if [ ! -f "$ROOT/$f" ]; then
      continue
    fi
    # TRACKED FIRST, AND THAT ORDER IS THE WHOLE CORRECTNESS OF THIS CHECK. `git status
    # --porcelain -- <path>` prints NOTHING for an ignored file no matter how heavily it
    # has been edited, and `instance.config.local.json` is gitignored in every stamped
    # instance — so reading emptiness as "matches git" published a confident, false "no
    # uncommitted change" about the one file most likely to have been hand-edited. Measured
    # on a real instance before this branch existed. Ask git what it TRACKS, then ask what
    # changed; never infer the first from the second.
    if ! git -C "$ROOT" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      if git -C "$ROOT" check-ignore -q -- "$f" 2>/dev/null; then
        good "$f is git-ignored here — per-machine by design, so there is nothing to commit"
      else
        good "$f is untracked — git holds no version of it to differ from"
      fi
      continue
    fi
    st="$(git -C "$ROOT" status --porcelain -- "$f" 2>/dev/null)"
    if [ -z "$st" ]; then
      good "$f matches git — no uncommitted change"
      continue
    fi

    keys="$(git -C "$ROOT" diff HEAD -- "$f" 2>/dev/null \
            | sed -n 's/^[+-]  \("[A-Za-z_$][A-Za-z0-9_$]*"\).*/\1/p' \
            | tr -d '"' | sort -u | tr '\n' ' ' | sed 's/ $//')"
    n="$(printf '%s' "$st" | sed -n '1s/^\(..\).*/\1/p')"
    warn "$f has uncommitted changes${keys:+ (${keys})}"
    note "git status code: '$n' (XY from git status --porcelain)"
    note "THIS IS A QUESTION, NOT A DEFECT — a value here can be a decision somebody made"
    note "minutes ago, and fix will not write, revert or stage this file. You decide:"
    hint "yours, not fix's: git -C $ROOT diff -- $f"
  done
  return "$_warned"
}

# =========================================================================================
# CHECK 5 — config-layers (ambiguous — nothing to repair, by construction)
# =========================================================================================
# THE FACT: which of the two config files won, per resolved key. A key can be set in the
# tracked file, read by everything, and still not be the one in force — `resolve-config.sh`
# merges `instance.config.local.json` over `instance.config.json` PER LEAF, so the answer
# differs entry by entry inside a map and is invisible in either file alone.
#
# DELEGATED, NEVER RE-DERIVED. `resolve-config.sh --dump` is the one implementation of that
# precedence; a second reader here is exactly the drift that would make this line lie.
#
# KEY NAMES ONLY, NEVER VALUES, AND NEVER `people`. Same boundary as the check above: this
# reaches session context, and that map holds commit addresses.
check_config_layers() {
  _warned=0
  if [ ! -f "$BIN/resolve-config.sh" ] || ! command -v python3 >/dev/null 2>&1; then
    good "config layers: not resolvable here (resolve-config.sh or python3 absent)"
    return 0
  fi
  local dump local_keys tracked_keys tracked_n local_n
  dump="$(bash "$BIN/resolve-config.sh" --instance "$ROOT" --dump 2>/dev/null || true)"
  if [ -z "$dump" ]; then
    good "config layers: nothing resolved (no readable config in $ROOT)"
    return 0
  fi
  # `<source> TAB <key> TAB <entry> TAB <value>`; field 4 is never read here.
  tracked_n="$(printf '%s\n' "$dump" | awk -F'\t' '$1=="tracked" && $2!="people"' | wc -l | tr -d ' ')"
  local_n="$(printf '%s\n' "$dump"   | awk -F'\t' '$1=="local"   && $2!="people"' | wc -l | tr -d ' ')"
  local_keys="$(printf '%s\n' "$dump" | awk -F'\t' '$1=="local" && $2!="people" {print ($3=="" ? $2 : $2 "." $3)}' \
                | sort -u | tr '\n' ' ' | sed 's/ $//')"
  tracked_keys="$(printf '%s\n' "$dump" | awk -F'\t' '$1=="tracked" && $2!="people" {print ($3=="" ? $2 : $2 "." $3)}' \
                  | sort -u | tr '\n' ' ' | sed 's/ $//')"
  # Counted per RESOLVED LEAF, not per top-level key, because that is the granularity the
  # precedence actually works at: a one-line local override moves one entry of `roleTiers`
  # and leaves every other entry tracked, and a per-file count would report that as the
  # whole map having been overridden.
  # BOTH SIDES ARE NAMED, not just the surprising one. "which layer won" has to be
  # answerable FOR EACH KEY, and a list of only the local winners leaves the reader
  # inferring the rest from a count — which is the same half-answer as printing the file
  # and letting them work out what is in force.
  if [ "$local_n" -gt 0 ]; then
    good "config resolves: $((local_n + tracked_n)) keys — $local_n from local, $tracked_n from tracked"
    note "local:   $local_keys"
    [ -n "$tracked_keys" ] && note "tracked: $tracked_keys"
  else
    good "config resolves: $tracked_n keys, all from tracked — no local override is in force"
    [ -n "$tracked_keys" ] && note "tracked: $tracked_keys"
  fi
  # NO TRAILING CAVEAT LINE. "values are not shown here" would read the same on a healthy
  # instance and a broken one, which is this command's own test for a line that does not
  # belong. Why values and `people` stay out is stated above, where the next editor reads it.
  return 0
}

# =========================================================================================
# CHECK 6 — config-unknown-keys (ambiguous — a key nothing reads may still be somebody's intent)
# =========================================================================================
# THE FACT: whether either config file carries a top-level key the machinery does not know.
# Nothing else validates config keys, so a retired key sits in the file looking
# authoritative long after its reader was deleted — the published board's URL key
# outlived that feature's deletion in two of three live instances (audit 2026-08-31;
# its literal is banished from this tree by tests/banner-board-line.test.sh, which is
# why it is described rather than named here) — and a
# typo'd key silently configures nothing, the "a config switch is inert until something
# reads it" class the KB records.
#
# THE KNOWN SET IS THE CONFIG SCHEMA — `core/config.schema.json`, read from THIS PLUGIN,
# the one key list (`seed/instance.config.json` is checked against it by
# tests/config-keys-seeded.test.sh). Keys beginning `$` are comments on both sides. A key the
# schema marks `trackedIgnored` (`boardArtifactUrl`: `session-banner.sh` reads it from the
# local layer only) is known in `instance.config.local.json` alone, so a tracked copy, read
# by nothing, is named here.
#
# AMBIGUOUS TIER, NO FIXER, for the `maxPrLoc` reason: deleting a key could delete a
# decision. `fix` prints it and does nothing. No config schema to compare against — a
# hand-copied deployment, a moved checkout — degrades to a reported non-answer, never a
# guess in either direction.
#
# ONE LEVEL DOWN, THE SAME FACT FOR A RETIRED ROLE. `roles` and the role maps are known
# top-level keys, so a retired agent's name inside either one is invisible to the key scan
# above while being exactly the state it exists to name: `roleTiers.advisor` sat in every
# live bundle's per-machine file after the `advisor` was retired (2026-10-08; enabled in no
# bundle, so no dispatch ever read it), looking like a spend decision for an agent nothing
# can dispatch. The retired names live in `RETIRED_ROLES` at the plugin root, which
# `normalise-config.sh` reads too: `resolve-model.sh` still answers for one (an inert key is
# not an error), this row reports each occurrence once, and `/init --normalise-config`
# removes them on the human's yes. Same tier, same no-fixer, same single headline: a retired
# role joins the unknown-key line when there is one and takes the headline when there is not.
# The same row names a bad `roleEffort` entry: a level resolve-effort.sh refuses (the spawn
# then passes none), or a role with no `roleTiers` twin and no plugin agent of that name.
EFFORT_LEVELS="low medium high xhigh max"
check_config_unknown_keys() {
  _warned=0
  if ! command -v jq >/dev/null 2>&1; then
    good "config keys: not resolvable here (jq absent)"
    return 0
  fi
  local schema known localonly f k unknown
  schema="$PLUGIN_ROOT/core/config.schema.json"
  if [ -z "$PLUGIN_ROOT" ] || [ ! -f "$schema" ]; then
    good "config keys: not resolvable here (no config schema to compare against)"
    return 0
  fi
  known="$(jq -r '.keys | to_entries[] | select(.value.trackedIgnored != true) | .key' "$schema" 2>/dev/null)" || known=""
  localonly="$(jq -r '.keys | to_entries[] | select(.value.trackedIgnored == true) | .key' "$schema" 2>/dev/null)" || localonly=""
  if [ -z "$known" ]; then
    good "config keys: not resolvable here (the config schema did not parse)"
    return 0
  fi

  # A file jq cannot parse yields NO keys, and no keys reads exactly like no unknown keys —
  # a false healthy about a corrupt config, the false-zero class this file's own header
  # names as the one to guard. So the parse status is captured per file and an unparseable
  # file gets a non-answer, never a clean bill.
  unknown=""; unparsed=""; fkeys=""; retired=""; effort=""
  local tiers="" agents="" e v l lv
  for f in instance.config.json instance.config.local.json; do
    [ -f "$ROOT/$f" ] || continue
    tiers="$tiers
$(jq -r '(.roleTiers // {}) | if type == "object" then keys[] else empty end' "$ROOT/$f" 2>/dev/null)"
  done
  for e in "$PLUGIN_ROOT"/agents/*.md; do [ -f "$e" ] && agents="$agents ${e##*/}"; done
  for f in instance.config.json instance.config.local.json; do
    [ -f "$ROOT/$f" ] || continue
    fknown="$known"
    if [ "$f" = "instance.config.local.json" ]; then
      fknown="$fknown
$localonly"
    fi
    if ! fkeys="$(jq -r 'keys[]' "$ROOT/$f" 2>/dev/null)"; then
      unparsed="${unparsed:+$unparsed }$f"
      continue
    fi
    while IFS= read -r k; do
      [ -n "$k" ] || continue
      case "$k" in \$*) continue ;; esac
      if ! grep -qFx -- "$k" <<<"$fknown"; then
        unknown="${unknown:+$unknown }$f:$k"
      fi
    done <<EOF
$fkeys
EOF
    # The retired-role scan, one level down. Only a string entry counts — a role-map key, or
    # a `roles` array element — so a malformed value (`"roles": "advisor"`, `"roleTiers":
    # null`) names nothing here rather than guessing; normalise-config.sh skips the same.
    for r in $RETIRED_ROLES; do
      for m in roleTiers roleEffort roleMinutes; do
        if jq -e --arg r "$r" --arg m "$m" '(.[$m] // {}) | type == "object" and has($r)' "$ROOT/$f" >/dev/null 2>&1; then
          retired="${retired:+$retired }$f:$m.$r"
        fi
      done
      if jq -e --arg r "$r" '(.roles // []) | type == "array" and index($r) != null' "$ROOT/$f" >/dev/null 2>&1; then
        retired="${retired:+$retired }$f:roles[$r]"
      fi
    done
    while IFS="$(printf '\t')" read -r e v; do
      [ -n "$e" ] || continue
      lv=""; for l in $EFFORT_LEVELS; do [ "$v" = "$l" ] && lv=1; done
      [ -n "$lv" ] || { effort="${effort:+$effort }$f:roleEffort.$e=$v"; continue; }
      grep -qFx -- "$e" <<<"$tiers" && continue
      case " $RETIRED_ROLES " in *" $e "*) continue ;; esac
      case "$agents " in *" $e.md "*) continue ;; esac
      effort="${effort:+$effort }$f:roleEffort.$e(no roleTiers twin)"
    done <<EOF
$(jq -r '(.roleEffort // {}) | if type == "object" then to_entries[] | select(.value != null) | "\(.key)\t\(.value)" else empty end' "$ROOT/$f" 2>/dev/null)
EOF
  done

  if [ -z "$unknown" ] && [ -z "$retired" ] && [ -z "$effort" ]; then
    # Exactly ONE headline either way — the banner's row count depends on it. A corrupt
    # file is a non-answer about ITS keys, not a clean bill for the instance.
    if [ -n "$unparsed" ]; then
      good "config keys: no answer for $unparsed — not parseable as JSON, so its keys cannot be judged"
    else
      good "config keys: every top-level key is one the machinery knows"
    fi
    return 0
  fi
  if [ -n "$unknown" ]; then
    warn "config carries key(s) nothing reads: $unknown"
    [ -n "$unparsed" ] && note "(and no answer for $unparsed — not parseable as JSON)"
    [ -n "$retired" ] && note "(and names retired role(s) nothing dispatches: $retired — /${PLUGIN_NAME}:init --normalise-config removes them)"
    [ -n "$effort" ] && note "(and roleEffort entries no spawn uses: $effort — levels: $EFFORT_LEVELS)"
    note "a retired or typo'd key looks authoritative and configures nothing; the known set"
    note "is the template seed's key list, plus ownerGithubUser in either file and"
    note "boardArtifactUrl in instance.config.local.json only — nothing reads a tracked one"
    note "THIS IS A QUESTION, NOT A DEFECT — the key may be a decision; fix will not touch it"
    hint "yours, not fix's: edit the file, or compare: jq -r 'keys[]' $ROOT/instance.config.json"
    return "$_warned"
  fi
  if [ -z "$retired" ]; then
    warn "config has roleEffort entries no spawn uses: $effort"
    [ -n "$unparsed" ] && note "(and no answer for $unparsed — not parseable as JSON)"
    note "an unknown level is passed to no spawn, and a role with no roleTiers twin is"
    note "dispatched by nothing; levels are $EFFORT_LEVELS. fix will not touch it"
    hint "yours, not fix's: correct or delete the roleEffort entry in the file named above"
    return "$_warned"
  fi
  # Only retired roles: the headline is theirs, and it is still a report. Nothing errors on
  # the entry, nothing dispatches the role, and `fix` does not touch a config file.
  warn "config names retired role(s) nothing dispatches: $retired"
  [ -n "$effort" ] && note "(and roleEffort entries no spawn uses: $effort — levels: $EFFORT_LEVELS)"
  [ -n "$unparsed" ] && note "(and no answer for $unparsed — not parseable as JSON)"
  note "the agent was retired from the plugin, so the entry is inert — it configures nothing"
  note "and errors nowhere; fix will not touch it, the normaliser removes it on your yes"
  hint "run /${PLUGIN_NAME}:init --normalise-config to remove every retired-role entry"
  return "$_warned"
}

# =========================================================================================
# CHECK 6b — review-config (ambiguous): a review-round key the resolver refuses, or a CodeRabbit
# key (`coderabbitUntil`, an entry's `coderabbit`) that is malformed or has no plugin/core to read
# it; per `reviewers` entry, a reviewer `resolve-reviewer.sh --runnable` says cannot run, an entry it
# cannot read, or (`--fetch` only) CodeRabbit off where the default branch still requires a CodeRabbit check;
# a malformed `requiredReviewers`, and (`--fetch` only) a login of it with no read access to a target repo.
# Ambiguous for the `maxPrLoc` reason; `review-rounds.sh` and `review-next.sh` hold meanwhile.
# =========================================================================================
check_review_config() {
  _warned=0
  local err keys out
  if [ ! -f "$BIN/resolve-review-config.sh" ] || ! command -v python3 >/dev/null 2>&1; then
    good "review rounds: not resolvable here (resolve-review-config.sh or python3 absent)"
  elif err="$(bash "$BIN/resolve-review-config.sh" --instance "$ROOT" 2>&1 >/dev/null)"; then
    good "review rounds: coderabbitRounds, qaRounds, reviewFixMaxLines and reviewerWaitMinutes resolve"
  else
    keys="$(printf '%s\n' "$err" | sed -n 's/^resolve-review-config: \([A-Za-z]*\) must be.*/\1/p' | tr '\n' ' ')"
    keys="${keys% }"
    if [ -n "$keys" ]; then warn "review-round config not an integer >= 0: $keys"
    else warn "review-round config could not be read"; fi
  fi
  [ -f "$BIN/resolve-reviewer.sh" ] && [ -f "$ROOT/instance.config.json" ] || return "$_warned"
  if out="$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --coderabbit 2>&1)"; then
    case "$out" in
      *"coderabbitUntil malformed"*)
        warn "coderabbitUntil is not a YYYY-MM-DD date, so it is ignored and CodeRabbit stays on" ;;
      off*) good "CodeRabbit: off for this bundle (${out#off	})" ;;
    esac
  else
    warn "CodeRabbit on or off is unresolved: ${out#resolve-reviewer: unknown: }"
  fi
  check_required_reviewers
  local repo run rc rows login can why trig name
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    run="$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --runnable "$repo" 2>/dev/null)"; rc=$?
    case "$rc" in
      0) rows="$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --configured "$repo" 2>/dev/null)"
         while IFS=$'\t' read -r login can why; do
           [ "$can" = no ] || continue
           trig="$(printf '%s\n' "$rows" | awk -F '\t' -v l="$login" '$1 == "configured" && $2 == l { print $3; exit }')"
           warn "reviewer $login on $repo cannot be asked here: ${trig:-its trigger} — ${why:-no reason given}"
         done <<< "$run" ;;
      1) ;;
      3) warn "reviewers of $repo cannot be asked here: only plugin/core reads that entry, and it cannot run (no Python 3.15 or newer)" ;;
      *) out="$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --configured "$repo" 2>&1 >/dev/null)"
         warn "reviewers entry for $repo is unresolved: ${out#resolve-reviewer: unknown: }" ;;
    esac
    [ "$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --coderabbit "$repo" 2>/dev/null | cut -f1)" = off ] || continue
    if [ "$FETCH" -ne 1 ]; then
      note "$repo: CodeRabbit is off; check --fetch reads whether its branch protection still requires a CodeRabbit check"
      continue
    fi
    if ! safe_nwo "$repo"; then
      warn "CodeRabbit is off for a reviewers key that is not <owner>/<repo> ('$(printf '%s\n' "$repo" | clean_line)'), so its branch protection is not read"
      continue
    fi
    out="$(required_on_default "$repo")"; rc=$?
    case "$rc" in
      1) note "$repo: CodeRabbit is off; whether its branch protection still requires a CodeRabbit check is unknown (gh could not read it)"
         continue ;;
      2) note "$repo: CodeRabbit is off; part of its required checks could not be read (gh), so a CodeRabbit check there may go unseen" ;;
      3) warn "CodeRabbit is off for $repo, but its default branch name is not one welcome passes to gh, so whether it still requires a CodeRabbit check is unknown"
         continue ;;
    esac
    while IFS=$'\t' read -r src name; do
      [ -n "$name" ] || continue
      case "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" in *coderabbit*) ;; *) continue ;; esac
      bash "$BIN/review-clearance.sh" --match-check "$name" >/dev/null 2>&1 || continue
      warn "CodeRabbit is off for $repo, but its default branch still requires the check '$name' (from $src), so its PRs hold for the human"
    done <<< "$(printf '%s\n' "$out" | awk -F '\t' 'NF == 2 && !seen[$2]++')"
  done < <(jq -r '.reviewers | objects | keys[]' "$ROOT/instance.config.json" 2>/dev/null)
  return "$_warned"
}

target_repos() {
  { jq -r '.defaultRepo | strings' "$ROOT/instance.config.json" 2>/dev/null
    awk 'FNR == 1 { fm = 0 } /^---[[:space:]]*$/ { fm++; next } fm == 1 && sub(/^target_repo:[[:space:]]*/, "") { sub(/[[:space:]]+#.*/, ""); gsub(/["\047[:space:]]/, ""); print }' \
      "$ROOT"/projects/*/project.md "$ROOT"/projects/*/tasks/*.md 2>/dev/null
  } | awk -v org="$(jq -r '.org | strings' "$ROOT/instance.config.json" 2>/dev/null)" \
        'NF && $0 != "null" { if ($0 !~ /\//) { if (org == "") next; $0 = org "/" $0 } if (!s[$0]++) print }'
}

check_required_reviewers() { # sets _warned through warn
  local rows rc repo login kind out
  rows="$(bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --required 2>&1)"; rc=$?
  case "$rc" in
    0) ;;
    1) return 0 ;;
    *) warn "requiredReviewers is unresolved, so every PR holds: ${rows#resolve-reviewer: unknown: }"; return 0 ;;
  esac
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --required "$repo" >/dev/null 2>&1; rc=$?
    [ "$rc" -ne 1 ] || note "$(printf '%s\n' "$repo" | clean_line): its reviewers entry overrides requiredReviewers"
  done < <(jq -r '.reviewers | objects | keys[]' "$ROOT/instance.config.json" 2>/dev/null)
  if [ "$FETCH" -ne 1 ]; then
    note "required reviewers: $(printf '%s\n' "$rows" | cut -f1 | tr '\n' ' ')— check --fetch reads whether each can read the target repos"
    return 0
  fi
  while IFS= read -r repo; do
    safe_nwo "$repo" || continue
    bash "$BIN/resolve-reviewer.sh" --instance "$ROOT" --required "$repo" >/dev/null 2>&1 || continue
    while IFS=$'\t' read -r login kind; do
      if [ "$kind" = app ]; then note "required reviewer $login[bot] on $repo: access UNKNOWN (a GitHub App)"; continue; fi
      if out="$(gh api "repos/$repo/collaborators/$login/permission" 2>&1)"; then
        case "$(printf '%s' "$out" | jq -r '.permission // empty' 2>/dev/null)" in
          none) warn "required reviewer $login has no read access to $repo, so its PRs wait forever" ;;
          '')   note "required reviewer $login on $repo: access UNKNOWN (gh gave no permission)" ;;
        esac
      else
        case "$out" in
          *"HTTP 404"*) warn "required reviewer $login has no read access to $repo, so its PRs wait forever" ;;
          *)            note "required reviewer $login on $repo: access UNKNOWN (gh could not read it)" ;;
        esac
      fi
    done <<< "$rows"
  done < <(target_repos)
}

safe_nwo() {
  [[ "$1" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || return 1
  case "/$1/" in */./*|*/../*) return 1 ;; esac
}

clean_line() { LC_ALL=C tr -d '\000-\011\013-\037\177' | cut -c1-120; }

tag_lines() { [ -n "$2" ] && printf '%s\n' "$2" | clean_line | awk -v s="$1" 'NF { print s "\t" $0 }'; return 0; }

required_on_default() {
  command -v gh >/dev/null 2>&1 || return 1
  local owner="${1%%/*}" name="${1#*/}" raw branch classic rules="" declared="" err part=0
  raw="$(gh api graphql -f query='query($o:String!,$n:String!){repository(owner:$o,name:$n){defaultBranchRef{name branchProtectionRule{requiredStatusCheckContexts}}}}' \
    -f o="$owner" -f n="$name" 2>/dev/null)" || return 1
  branch="$(printf '%s' "$raw" | jq -er '.data.repository.defaultBranchRef.name' 2>/dev/null)" || return 1
  [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ && "$branch" != *..* ]] || return 3
  classic="$(printf '%s' "$raw" | jq -r '.data.repository.defaultBranchRef.branchProtectionRule.requiredStatusCheckContexts // [] | .[]' 2>/dev/null)" || return 1
  if ! raw="$(gh api "repos/$owner/$name/rules/branches/$branch" 2>/dev/null)" \
     || ! rules="$(printf '%s' "$raw" | jq -r '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' 2>/dev/null)"; then
    rules=""; part=1
  fi
  if [ -z "$classic$rules" ] && [ "$part" -eq 0 ]; then
    err="$(mktemp "${TMPDIR:-/tmp}/${PLUGIN_NAME}-welcome.XXXXXX")" || return 1
    if raw="$(gh api -X GET -H "Accept: application/vnd.github.raw" "repos/$owner/$name/contents/.github/required-checks.txt" -f ref="$branch" 2>"$err")"; then
      declared="$(printf '%s\n' "$raw" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v -e '^#' -e '^$')"
    elif ! tail -n 1 "$err" | grep -Eq '^gh: .*\(HTTP 404\)$'; then
      part=1
    fi
    rm -f "$err"
  fi
  tag_lines "its branch protection rule" "$classic"
  tag_lines "a ruleset" "$rules"
  tag_lines ".github/required-checks.txt" "$declared"
  return $((part * 2))
}

# =========================================================================================
# CHECK 6b — output-style (AMBIGUOUS — never repaired)
# =========================================================================================
# THE FACT: whether this bundle's own `.claude/settings.json` selects the Brief output
# style the seed ships at `.claude/output-styles/brief.md` — the `Needs you:` contract every
# report in a bundle is written to. Two files, two owners: the style FILE is seed content, so a
# stamp delivers it to a bundle that lacks it (seeds only what is absent); the settings KEY
# is in the seed settings.json, which refresh-seeds.sh merges into a stamped bundle, so one
# stamped before 2026-10-28 lacks it until that merge lands clean, and a key the bundle
# removed stays removed — and without it the style is a file nothing selects. This row says which of
# the two is missing and prints the one-line fix. It writes neither: config files are the
# human's (CHECK 4), and a style selection is a per-bundle choice this script must not make.
# A DIFFERENT style selected on purpose is a choice, not a problem — reported as ✓ with the
# name, never as ⚠. OFF THE BANNER PATH (`no`): a one-time nudge belongs in `check` and in the
# init pass that follows every plugin update, not on every session's first screen. Measured 2026-10-28 on Claude Code 2.1.312: a project-level
# `.claude/output-styles/<name>.md` is loaded; the same file inside a plugin is not.
check_output_style() {
  _warned=0
  local style_file="$ROOT/.claude/output-styles/brief.md" settings="$ROOT/.claude/settings.json" sel=""
  if [ -f "$settings" ] && command -v python3 >/dev/null 2>&1; then
    sel="$(python3 - "$settings" <<'PY' 2>/dev/null
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    v=d.get("outputStyle","")
    print(v if isinstance(v,str) else "")
except Exception:
    print("")
PY
)"
  fi
  if [ ! -f "$style_file" ]; then
    warn "output style: the seed's .claude/output-styles/brief.md is not in this bundle"
    hint "/${PLUGIN_NAME}:init $ROOT   (a stamp seeds what is absent)"
    return "$_warned"
  fi
  case "$sel" in
    Brief)
      good "output style: Brief — .claude/settings.json selects the seed's brief.md"
      return 0 ;;
    "")
      warn "output style: .claude/output-styles/brief.md is here but .claude/settings.json selects no outputStyle"
      hint "add \"outputStyle\": \"Brief\" to $ROOT/.claude/settings.json (a bundle stamped before 2026-10-28 can get it from /${PLUGIN_NAME}:init's seed merge; a CONFLICT, an UNKNOWN base or a key removed by hand needs this edit)"
      return "$_warned" ;;
    *)
      good "output style: $sel — a choice of this bundle's own (the seed's Brief is at .claude/output-styles/brief.md)"
      return 0 ;;
  esac
}

# =========================================================================================
# CHECK 6b2 — bash-edit-diff (AMBIGUOUS — never repaired; banner:no)
# =========================================================================================
# Reasoning: docs/operations.md → "The Brief output style".
# Merge order: https://code.claude.com/docs/en/settings.md#settings-precedence
check_bash_edit_diff() {
  _warned=0
  local settings="$ROOT/.claude/settings.json" val=""
  if ! command -v python3 >/dev/null 2>&1; then
    good "bash edit diff: not judged (python3 absent)"
    return 0
  fi
  val="$(python3 - "$settings" "$ROOT/.claude/settings.local.json" <<'PY' 2>/dev/null
import json,os,sys
out="unset"
for p in sys.argv[1:]:
    if not os.path.exists(p):
        continue
    try:
        d=json.load(open(p))
    except Exception:
        print("unjudged:"+p+" does not parse as JSON"); sys.exit()
    if not isinstance(d,dict):
        print("unjudged:"+p+" is not a JSON object"); sys.exit()
    if "bashEditDiffEnabled" not in d:
        continue
    v=d["bashEditDiffEnabled"]
    if not isinstance(v,bool):
        print("unjudged:"+p+" sets bashEditDiffEnabled to neither true nor false"); sys.exit()
    out=("true:" if v else "false:")+os.path.basename(p)
print(out)
PY
)"
  case "$val" in
    false:*) good "bash edit diff: off — .claude/${val#false:} sets bashEditDiffEnabled false" ;;
    true:*)  good "bash edit diff: on — a choice of this bundle's own in .claude/${val#true:} (the seed ships false)" ;;
    unset)
      warn "bash edit diff: neither .claude/settings.json nor .claude/settings.local.json sets bashEditDiffEnabled, so a bundle script's task-doc edits print as diffs in auto mode"
      hint "add \"bashEditDiffEnabled\": false to $settings (/${PLUGIN_NAME}:init's seed merge adds it unless it reports CONFLICT or UNKNOWN)" ;;
    unjudged:*) note "bash edit diff: not judged — ${val#unjudged:}" ;;
    *) note "bash edit diff: not judged — the JSON reader gave no answer for $settings" ;;
  esac
  return "$_warned"
}

# =========================================================================================
# CHECK 6c — clean-copy-rule (AMBIGUOUS — never repaired; banner:no)
# =========================================================================================
# THE FACT: whether the bundle's `.claude/settings.json` or `.claude/settings.local.json`
# allows the exact clean-copy command the Brief style runs (seed `brief.md`, step 3).
# Silent where it cannot matter: no `pbcopy` on this machine, or no bundle settings.json.
check_clean_copy_rule() {
  _warned=0
  local rule='Bash(pbcopy < tmp/copy/copy-1.txt)' settings="$ROOT/.claude/settings.json" has=""
  command -v pbcopy >/dev/null 2>&1 || return 0
  [ -f "$settings" ] || return 0
  if ! command -v python3 >/dev/null 2>&1; then
    good "clean-copy rule: not judged (python3 absent)"
    return 0
  fi
  has="$(python3 - "$rule" "$settings" "$ROOT/.claude/settings.local.json" <<'PY' 2>/dev/null
import json,os,sys
rule,files=sys.argv[1],sys.argv[2:]
found=False
for p in files:
    if not os.path.exists(p):
        continue
    try:
        d=json.load(open(p))
    except Exception:
        print("unparseable:"+p); sys.exit()
    perms=d.get("permissions") if isinstance(d,dict) else None
    allow=perms.get("allow") if isinstance(perms,dict) else None
    if isinstance(allow,list) and rule in allow:
        found=True
print("yes" if found else "no")
PY
)"
  case "$has" in
    yes) good "clean-copy rule: $rule is allowed" ;;
    no)
      warn "clean-copy rule: neither .claude/settings.json nor .claude/settings.local.json allows $rule"
      hint "add \"$rule\" to permissions.allow in $settings" ;;
    unparseable:*) note "clean-copy rule: not judged — ${has#unparseable:} does not parse as JSON" ;;
    *) note "clean-copy rule: not judged — the JSON reader gave no answer for $settings" ;;
  esac
  return "$_warned"
}

# =========================================================================================
# CHECK 6d — script-rules (idempotent, no repair here; banner:yes)
# =========================================================================================
# THE FACT: the bundle's settings allow every rule `init-bundle.sh` 1e would write for THIS
# plugin root, and settings.local.json, the one file 1e edits, holds none of the ones it
# replaces. `script-rules.sh` derives both for the stamp and for this row.
# `/<plugin>:update` re-stamps only the bundle it ran in, so every other bundle reads stale at
# its next session start. Never writes; a rule under a gone root is a warn a stamp removes, and
# any other rule that matches nothing is a note. The yolo promotion rule is `yolo-promote-rules.sh`'s
# verdict, the one init 1e' reads, and warns only with an open `autonomy: yolo` project and no `gate` guard.
check_script_rules() {
  local y=0 r=0 yo yrc=0
  _warned=0
  yo="$(bash "$BIN/yolo-promote-rules.sh" --bundle "$ROOT" 2>/dev/null)" || yrc=$?
  if [ "$yrc" = 0 ] && ! printf '%s\n' "$yo" | grep -qE '^(current|blocked)	' && printf '%s\n' "$yo" | grep -qx 'hint	-	-	yes'; then
    warn "script rules: the rule for the installed yolo companion's yolo-promote.sh is absent, so the auto-mode classifier judges each promotion"
    printf '    absent  %s\n' "$(printf '%s\n' "$yo" | awk -F'\t' '$1 == "want" { print $4 }')"
    if printf '%s\n' "$yo" | grep -q '^stale	' && ! printf '%s\n' "$yo" | grep -qE '^(newer|live)	'; then
      hint "run /$PLUGIN_NAME:init $ROOT — it carries the rule you granted for an older version to the installed one"
    else
      hint "run /$PLUGIN_NAME:init --yolo-grant $ROOT to write it into .claude/settings.local.json"
    fi
    y=1
  fi
  _check_script_rules || r=$?
  [ "$y" = 0 ] || return 1
  return "$r"
}
_check_script_rules() {
  _warned=0
  local have local_have out rc ver absent stale n_want n_absent n_stale gone n_gone at
  [ -f "$BIN/script-rules.sh" ] || return 0
  if ! command -v python3 >/dev/null 2>&1; then
    good "script rules: not judged (python3 absent)"
    return 0
  fi
  have="$(python3 - "$ROOT/.claude/settings.json" "$ROOT/.claude/settings.local.json" <<'PY' 2>/dev/null
import json,os,sys
for tag,p in zip("SL",sys.argv[1:]):
    if not os.path.exists(p):
        continue
    try:
        d=json.load(open(p))
    except Exception:
        print("\tunparseable:"+p); sys.exit()
    perms=d.get("permissions") if isinstance(d,dict) else None
    allow=perms.get("allow") if isinstance(perms,dict) else None
    for a in (allow if isinstance(allow,list) else []):
        if isinstance(a,str) and "\n" not in a:
            print(tag+"\t"+a)
PY
)"
  case "$have" in *"	unparseable:"*)
    note "script rules: not judged — ${have##*	unparseable:} does not parse as JSON"
    return 0 ;;
  esac
  local_have="$(printf '%s\n' "$have" | awk -F'\t' '$1 == "L" { print substr($0, 3) }')"
  have="$(printf '%s\n' "$have" | cut -f2-)"
  rc=0; out="$(printf '%s\n' "$local_have" | bash "$BIN/script-rules.sh" "$PLUGIN_ROOT")" || rc=$?
  case "$rc" in 0|5)
    printf '%s\n' "$out" | awk -F'\t' '$1 == "unowned" { if (!($2 in n)) o[++k] = $2; n[$2]++ }
      END { for (i = 1; i <= k; i++) print n[o[i]] "\t" o[i] }' |
      while IFS=$'\t' read -r c p; do
        note "script rules: $c plugin rule(s) under $p/ match nothing: remove from permissions.allow in .claude/settings.local.json"
      done
      gone="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "gone" { n++; p[$2] } END { if (n) { for (k in p) d++; print n "\t" (d == 1 ? k : "") } }')"
      if [ -n "$gone" ]; then
        n_gone="${gone%%	*}"; at="${gone#*	}"
        case "$at" in ""|*[!A-Za-z0-9/._@+-]*) at="" ;; *) at=" under $at/" ;; esac
        warn "script rules: $n_gone plugin rule(s)$at name a root or version that is gone; /${PLUGIN_NAME}:init $ROOT removes them"
      fi ;;
  esac
  [ "$rc" != 4 ] || { good "script rules: none to write — the plugin is not a cache install"; return 0; }
  [ "$rc" = 0 ] || { note "script rules: not judged — script-rules.sh exited $rc (a stamp writes no exact rule either)"; return "$_warned"; }
  ver="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "root" { n = split($2, p, "/"); print p[n]; exit }')"
  if printf '%s\n' "$out" | grep -q '^newer	'; then
    good "script rules: .claude/settings.local.json holds rules for a later ${PLUGIN_NAME} than $ver; a stamp from here keeps them"
    return "$_warned"
  fi
  absent="$(printf '%s\n' "$out" | H="$have" awk -F'\t' '
    BEGIN { n = split(ENVIRON["H"], h, "\n"); for (i = 1; i <= n; i++) got[h[i]] = 1 }
    $1 == "want" && !($2 in got) { print $2 }')"
  stale="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "stale" { print $2 }')"
  n_want="$(printf '%s\n' "$out" | grep -c '^want	')"
  n_absent="$(printf '%s\n' "$absent" | grep -c .)"; n_stale="$(printf '%s\n' "$stale" | grep -c .)"
  if [ "$n_absent" -eq 0 ] && [ "$n_stale" -eq 0 ]; then
    good "script rules: all $n_want read-only script rules for $ver are allowed"
    return "$_warned"
  fi
  warn "script rules: $n_absent of $n_want read-only script rules for $ver are absent and $n_stale stale one(s) remain in .claude/settings.local.json"
  printf '%s\n' "$absent" | awk 'NF { print "    absent  " $0 }'
  printf '%s\n' "$stale" | awk 'NF { print "    stale   " $0 }'
  hint "/${PLUGIN_NAME}:init $ROOT writes them for $ver (/${PLUGIN_NAME}:update does too, after updating the plugin)"
  return "$_warned"
}

# =========================================================================================
# CHECK 7 — tick-lock (HUMAN — SHIP-BLOCKER: never repaired)
# =========================================================================================
# THE FACT: whether an `/<plugin>:dispatch` tick lock is held, claimed, or past its staleness
# threshold. The verdict is `tick-lock.sh status`'s, replayed here — this file has no
# opinion about what stale means and must never grow one, or the two would drift about the
# only question that matters.
#
# THERE IS NO `fix_tick_lock`, AND THERE MUST NEVER BE ONE. `tick-lock.sh release`
# is documented as the HUMAN's override. A tick that dispatched role agents can legitimately
# run long, so "stale" is a threshold, not a death certificate; clearing a lock on that
# evidence re-opens the double-dispatch that ran two ticks concurrently for 34 minutes on
# 2026-08-29, doing the same refinement work twice. Neither `.tick-lock` nor
# `.tick-lock.claim` is written, removed or rewritten anywhere in this file.
#
# `status` IS THE READ-ONLY PROBE and it is the right one to call here — the prohibition in
# `/<plugin>:dispatch` is on a LAUNCHER calling `status` before `acquire`, which would rebuild the
# check-then-write race `acquire` exists to close. This command dispatches nothing.
check_tick_lock() {
  _warned=0
  local sh out rc
  # The plugin's copy, and only that one: a bundle no longer carries a `scripts/`
  # directory, so the old bundle-first lookup could only ever find an unconverted
  # bundle's frozen link.
  sh=""
  [ -f "$BIN/tick-lock.sh" ] && sh="$BIN/tick-lock.sh"
  if [ -z "$sh" ]; then
    good "tick lock: tick-lock.sh is not installed here, so no lock is being kept"
    return 0
  fi

  out="$(bash "$sh" status --instance "$ROOT" 2>&1)"; rc=$?
  case "$rc" in
    0) good "no tick lock held — the next dispatch tick takes it"
       case "$out" in *"$AB_LOCK_CLAIM"*) note "note: a claim file outlived its lock; the next acquire clears it" ;; esac ;;
    1) good "an /${PLUGIN_NAME}:dispatch tick is in flight (this is a live lock, not a fault)"
       printf '%s\n' "$out" | sed -n '1,3p' | sed 's/^/    /'
       case "$out" in *"No tick has claimed it yet"*) note "unclaimed: taken for a dispatch that is starting" ;; esac ;;
    5) good "the last /${PLUGIN_NAME}:dispatch tick FINISHED (its close is committed); its lock waits for the reaper"
       note "$(printf '%s\n' "$out" | sed -n 's/^ *Reap it with: */reap it: /p' | head -1)" ;;
    *) warn "the tick lock needs YOUR decision — this is not repaired for you"
       printf '%s\n' "$out" | sed -n '1,4p' | sed 's/^/    /'
       note "a long tick is not a dead one. If you decide it is dead, YOU release it:"
       hint "yours, not fix's: bash $sh release --instance $ROOT" ;;
  esac
  return "$_warned"
}

# =========================================================================================
# ledger-union (ambiguous)
# =========================================================================================
# The current ledger shard merges as a union of lines, counting the lines ledger-fold.sh
# adds through core.attributesFile (shared-bundle-two-clone-defects/task-009, Q9).
check_ledger_union() {
  _warned=0
  local shard v a
  git_ok "$ROOT" && [ -f "$BIN/lib/union-merge.sh" ] && [ -f "$BIN/lib/tick-ledger.sh" ] || return 0
  . "$BIN/lib/union-merge.sh" && . "$BIN/lib/tick-ledger.sh" || return 0
  shard="$(tick_ledger_target "$ROOT")" && [ "$shard" != "$AB_LEDGER" ] || return 0
  a="$(mktemp "${TMPDIR:-/tmp}/${PLUGIN_NAME}-welcome.XXXXXX")" || return 0
  v="$( (cd "$ROOT" && union_attrs "$a") && git -C "$ROOT" -c core.attributesFile="$a" check-attr merge -- "$shard" | sed 's/.*: //')"
  rm -f "$a"
  [ "$v" = union ] || warn "$shard merges as '${v:-unknown}', not union — a .gitattributes line overrides it; drop that line, then /${PLUGIN_NAME}:update"
  return "$_warned"
}

# =========================================================================================
# CHECK 8 — orphan-processes (HUMAN — never repaired)
# =========================================================================================
# THE FACT: processes of YOURS whose parent is gone (`ppid 1`) are still running out of a
# directory under `worktreeRoot`. Nothing on this machine will ever reap them.
#
# WHY THIS ROW EXISTS. Measured 2026-08-31: an agent generating CPU load to reproduce a
# flaky suite left 34 orphans across three batches, every one with `ppid 1`, at ~24% of a
# core each — load average 310, 0% idle. The owner found it in Activity Monitor. The
# machinery that manages those very worktrees never noticed: `prune-worktrees.sh` does look
# for live processes, but only when somebody prunes, and it does not ask whose they are.
# This row is the line that would have printed all 34 at the next session start.
#
# `ppid 1` AND YOUR OWN UID ARE THE WHOLE FILTER, and together they are what make this
# narrow enough to print at all. A live process under a worktree is ordinary — an editor, a
# dev server someone is watching, this session. A live process under a worktree WHOSE PARENT
# IS GONE is nobody's by construction: there is no shell left to press Ctrl-C in. Own-uid,
# because another user's daemon is not this instance's business and its cwd is unreadable
# anyway (measured on the machine that produced the incident: 449 `ppid 1` processes, 200 of
# them other users' with no readable cwd; own-uid alone, 248 candidates and 248 cwds read).
#
# IT NEVER REPORTS ZERO ON A QUESTION IT COULD NOT ASK. Four ways it cannot answer, each
# said out loud instead: no config reader, no worktree root to compare against, no `ps`, or
# no readable cwd (neither `lsof` nor `/proc`, or a restricted one). "None found" is printed
# ONLY after a scan that could have found one, and it carries the two counts that make it
# checkable. Reporting zero on an unanswerable question is the failure this row is written
# against — see `CONVENTIONS.md`, "Anything you background must be reaped".
#
# NO COMMAND LINE IS EVER PRINTED, only `comm`. `check` output lands in session context and
# a full argv can carry a token or a path nobody chose to publish; the executable name is
# enough to recognise a spinner, and the human's own `ps -p` is one hint line away.
#
# TIER `human`, AND THERE IS NO `fix_orphan_processes`. A bounded background job is
# legitimate work and an orphan is not always a mistake — a deliberately detached build has
# `ppid 1` too. Killing a process on this evidence is exactly the class of repair this
# command does not perform.
check_orphan_processes() {
  _warned=0

  # WHERE TO LOOK: `worktreeRoot`, then the legacy `<reposRoot>/_wt`. The same two roots
  # `prune-worktrees.sh` scans and the same documented fallback, so the two readers cannot
  # come to disagree about where worktrees live. Delegated to `resolve-config.sh` for the
  # per-machine precedence rather than re-reading the files here.
  if [ ! -f "$BIN/resolve-config.sh" ] || ! command -v python3 >/dev/null 2>&1; then
    good "orphaned processes: the worktree roots are not resolvable here, so this is UNKNOWN"
    note "resolve-config.sh or python3 is absent — that is not a zero, it is an unasked question"
    return 0
  fi
  local wt repos d c roots=""
  wt="$(bash "$BIN/resolve-config.sh" --instance "$ROOT" worktreeRoot 2>/dev/null)" || wt=""
  repos="$(bash "$BIN/resolve-config.sh" --instance "$ROOT" reposRoot 2>/dev/null)" || repos=""
  # `${HOME:-}` and not `$HOME`: this file runs under `set -u`, and a session with HOME
  # unset would abort the whole check on a tilde nobody wrote.
  wt="${wt/#\~/${HOME:-}}"; repos="${repos/#\~/${HOME:-}}"
  local configured=0 unreachable=""
  for d in "$wt" "${repos:+$repos/_wt}"; do
    [ -n "$d" ] || continue
    configured=$((configured + 1))
    # Canonicalised, because `lsof` reports a resolved cwd and macOS symlinks /tmp and
    # /var — an unresolved prefix match misses every process and the scan becomes a
    # silent no-op that looks exactly like a clean machine.
    c="$(cd "$d" 2>/dev/null && pwd -P)" || c=""
    if [ -z "$c" ]; then unreachable="${unreachable:+$unreachable, }$d"; continue; fi
    case "$roots" in *"|$c|"*) continue ;; esac
    roots="${roots}|$c|"
  done
  if [ -z "$roots" ]; then
    if [ "$configured" -eq 0 ]; then
      good "orphaned processes: this instance names no worktree root, so there is nowhere to scan"
      note "neither worktreeRoot nor reposRoot resolves here — nothing was scanned, and nothing is claimed"
    else
      good "orphaned processes: every configured worktree root is unreadable, so this is UNKNOWN"
      note "could not enter: $unreachable"
    fi
    return 0
  fi

  if ! command -v ps >/dev/null 2>&1; then
    good "orphaned processes: no ps on PATH, so no process can be asked about its parent"
    note "UNKNOWN, not zero — nothing was enumerated"
    return 0
  fi

  # POSIX `ps`: `-u <uid>` selects by effective user, `-o <keyword>=` suppresses the header.
  # `pid`, `ppid`, `etime` and `comm` are all in the POSIX keyword set and behave the same on
  # the BSD `ps` macOS ships and the procps one Linux does. `comm` and NOT `args` — see the
  # header. A uid rather than a name: `ps -o user=` truncates a long login name on macOS.
  local uid pslist
  uid="$(id -u 2>/dev/null)" || uid=""
  if [ -z "$uid" ]; then
    good "orphaned processes: cannot read your own uid, so 'whose process is it' is UNKNOWN"
    return 0
  fi
  pslist="$(ps -u "$uid" -o pid=,ppid=,etime=,comm= 2>/dev/null)" || pslist=""
  if [ -z "$pslist" ]; then
    good "orphaned processes: ps returned nothing for uid $uid, so this is UNKNOWN"
    note "an empty process table is not a result — nothing was scanned"
    return 0
  fi

  # THE CANDIDATES: your processes whose parent is gone. `ppid 1` is what "reparented to
  # launchd/init" looks like from outside, and it is the signature every one of the 34 had.
  local cands pidlist n_cand
  cands="$(printf '%s\n' "$pslist" | awk '$2 == 1 && $1 != 1 {print}')"
  n_cand="$(printf '%s' "$cands" | grep -c . || true)"
  if [ "$n_cand" -eq 0 ]; then
    good "no process of yours has ppid 1 — no orphan exists to be in a worktree"
    return 0
  fi
  pidlist="$(printf '%s\n' "$cands" | awk '{printf "%s%s", sep, $1; sep=","}')"

  # CWD, FROM ONE SOURCE, CHOSEN IN A STATED ORDER. `lsof -d cwd` answers for every pid in
  # a single call (0.19s for 449 pids, measured) and is what `prune-worktrees.sh` already
  # uses; `/proc/<pid>/cwd` is the fallback where lsof is absent. Neither present is an
  # UNANSWERABLE question, not a clean scan.
  local cwds="" pid dir line readable=0
  if command -v lsof >/dev/null 2>&1; then
    pid=""
    while IFS= read -r line; do
      case "$line" in
        p*) pid="${line#p}" ;;
        n*) dir="${line#n}"
            [ -n "$pid" ] || continue
            cwds="${cwds}${pid} ${dir}
"
            readable=$((readable + 1)); pid="" ;;
      esac
    done <<EOF
$(lsof -a -d cwd -n -P -Fpn -p "$pidlist" 2>/dev/null)
EOF
  elif [ -d /proc ]; then
    for pid in $(printf '%s\n' "$cands" | awk '{print $1}'); do
      dir="$(readlink "/proc/$pid/cwd" 2>/dev/null)" || dir=""
      [ -n "$dir" ] || continue
      cwds="${cwds}${pid} ${dir}
"
      readable=$((readable + 1))
    done
  else
    good "orphaned processes: $n_cand of yours have ppid 1, and where they run is UNKNOWN"
    note "no lsof and no /proc, so no process cwd is readable on this machine"
    note "that is why this is not reported as none found"
    return 0
  fi
  if [ "$readable" -eq 0 ]; then
    good "orphaned processes: $n_cand of yours have ppid 1, and where they run is UNKNOWN"
    note "not one cwd was readable (a restricted lsof, or every candidate exited mid-scan)"
    return 0
  fi

  # THE MATCH. A prefix test against each canonical root, and the root itself counts: a
  # process sitting in the root directory of a removed worktree is as unreapable as one
  # inside a live worktree. Collected first and printed once, so the warn line carries the
  # TOTAL — the number the reader acts on — rather than a running count.
  local hits=0 pids_hit="" detail="" matched r
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    pid="${line%% *}"; dir="${line#* }"
    matched=0
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      case "$dir" in "$r"|"$r"/*) matched=1; break ;; esac
    done <<EOF
$(printf '%s\n' "$roots" | tr '|' '\n')
EOF
    [ "$matched" -eq 1 ] || continue
    hits=$((hits + 1))
    pids_hit="${pids_hit:+$pids_hit }$pid"
    # `etime` is field 3 and `comm` is everything after it — a path with a space in it is
    # one field to `$4` and would print truncated.
    [ "$hits" -le 12 ] && detail="${detail}    pid $pid  up $(printf '%s\n' "$cands" \
      | awk -v want="$pid" '$1 == want {e=$3; $1=$2=$3=""; sub(/^ +/, ""); print e "  " $0; exit}')  in $dir
"
  done <<EOF
$cwds
EOF

  if [ "$hits" -eq 0 ]; then
    good "no orphan runs out of a worktree root ($n_cand of your processes have ppid 1, $readable cwds read)"
    return 0
  fi
  warn "$hits orphaned process(es) of yours (ppid 1) run out of a worktree — nothing will reap them"
  printf '%s' "$detail"
  [ "$hits" -gt 12 ] && note "… and $((hits - 12)) more not listed"
  note "a bound on the child is what stops this — $AB_CONVENTIONS → \"Anything you background must be reaped by something that outlives YOU\""
  hint "yours, not fix's: ps -p ${pids_hit%% *} -o command= ; then kill $pids_hit"
  return 1
}

# =========================================================================================
# CHECK 9 — memory-stale (HUMAN — never repaired; banner:no)
# =========================================================================================
# THE FACT: an auto-memory note names a task now done, a closed project or an older plugin version —
# and a session reads it as current. `memory-stale.sh` decides; a note is the human's to edit.
check_memory_stale() {
  _warned=0
  if [ ! -f "$BIN/memory-stale.sh" ]; then
    good "memory notes: memory-stale.sh is not installed here, so this is UNKNOWN"
    return 0
  fi
  local out rc n
  out="$(bash "$BIN/memory-stale.sh" --instance "$ROOT" 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    good "memory notes: not judged"
    note "${out:-UNKNOWN: memory-stale.sh exited $rc}"
    return 0
  fi
  n="$(printf '%s' "$out" | grep -c .)"
  if [ "$n" -eq 0 ]; then
    good "memory notes: none names a done task, a closed project or an older ${PLUGIN_NAME}"
    return 0
  fi
  warn "$n auto-memory note(s) name something no longer true"
  printf '%s\n' "$out" | sed 's/^/    /'
  hint "yours, not fix's: /memory — correct or delete each listed note"
  return 1
}

# =========================================================================================
# CHECK 10 — ts-lsp-binary (HUMAN — never repaired; banner:no)
# =========================================================================================
# THE FACT: the official `typescript-lsp` plugin is enabled, but the program it points
# Claude Code at — `typescript-language-server` — is not on PATH. The plugin configures a
# language server; it installs no binary, so every session starts with "couldn't start".
# Enabled is read from `enabledPlugins` in the user, project and local settings, lowest
# precedence first, so a later `false` turns an earlier `true` off. Installing a global npm
# package is the human's: this row prints the command and runs nothing.
check_ts_lsp_binary() {
  _warned=0
  local cfg="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}" on=""
  if ! command -v python3 >/dev/null 2>&1; then
    good "typescript-lsp: not judged (python3 absent)"
    return 0
  fi
  on="$(python3 - "$cfg/settings.json" "$ROOT/.claude/settings.json" "$ROOT/.claude/settings.local.json" <<'PY' 2>/dev/null
import json,sys
on=False
for p in sys.argv[1:]:
    try:
        d=json.load(open(p))
    except Exception:
        continue
    ep=d.get("enabledPlugins") if isinstance(d,dict) else None
    if not isinstance(ep,dict):
        continue
    for k,v in ep.items():
        if k.split("@",1)[0]=="typescript-lsp" and isinstance(v,bool):
            on=v
print("yes" if on else "no")
PY
)"
  if [ "$on" != yes ]; then
    good "typescript-lsp: not enabled, so no language server to look for"
    return 0
  fi
  if command -v typescript-language-server >/dev/null 2>&1; then
    good "typescript-lsp: enabled, and typescript-language-server is on PATH"
    return 0
  fi
  warn "typescript-lsp: enabled, but typescript-language-server is not on PATH (the plugin installs no binary)"
  hint "yours, not fix's: npm i -g typescript-language-server typescript"
  return 1
}

# =========================================================================================
# CHECK 10b — bg-settings-flag (HUMAN — never repaired; banner:no)
# =========================================================================================
# THE FACT: `claude --help` lists no `--settings`, the flag every role spawn passes to turn
# off Claude Code's background-session worktree guard (task-077). Updating the CLI is the human's.
check_bg_settings_flag() {
  _warned=0
  local help
  if ! command -v claude >/dev/null 2>&1; then
    good "claude --settings: not judged (no claude on PATH)"
    return 0
  fi
  help="$(claude --help 2>/dev/null)"
  if [ -z "$help" ]; then
    good "claude --settings: not judged (claude --help printed nothing)"
    return 0
  fi
  if printf '%s\n' "$help" | grep -qE -- '^[[:space:]]*--settings[[:space:]]'; then
    good "claude --settings: the installed CLI lists the flag"
    return 0
  fi
  warn "claude --settings: the installed CLI has no --settings flag"
  return 1
}

# =========================================================================================
# CHECK 11 — state-prune (HUMAN — never repaired; banner:no)
# =========================================================================================
# THE FACT: the state directory size, what the next prune would remove, its last run, and each
# directory over 1 MB no writer owns. `prune-state.sh` runs dry here; owning a directory is the human's.
check_state_prune() {
  _warned=0
  local kb out rc last big
  kb="$(du -sk "$ROOT/$AB_DIR" 2>/dev/null | awk '{print $1}')"
  if [ ! -f "$BIN/prune-state.sh" ]; then
    good "state prune: prune-state.sh is not installed here, so this is UNKNOWN"
    note "$AB_DIR: ${kb:-UNKNOWN} KB"
    return 0
  fi
  out="$(bash "$BIN/prune-state.sh" "$ROOT" --offline 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    good "state prune: UNKNOWN — prune-state.sh exited $rc"
    note "$AB_DIR: ${kb:-UNKNOWN} KB"
    return 0
  fi
  last="$(awk 'NR == 1 { t = $1 } NR == 2 { print t " — " $0 }' "$ROOT/$AB_PRUNE_STAMP" 2>/dev/null)"
  big="$(printf '%s\n' "$out" | awk '$1 == "unowned" && $NF > 1048576 { b = $NF; sub(/^unowned /, ""); sub(/ [0-9]+$/, ""); print $0 "\t" b }' \
    | while IFS="$(printf '\t')" read -r p b; do [ -d "$ROOT/$p" ] && printf '%s %s bytes\n' "$p" "$b"; done)"
  if [ -z "$big" ]; then
    good "$AB_DIR: ${kb:-UNKNOWN} KB; next $(printf '%s\n' "$out" | grep '^prune: ' | tail -1)"
  else
    warn "$(printf '%s\n' "$big" | grep -c .) unowned director(ies) over 1 MB under $AB_DIR — no writer named, so no prune removes them"
    printf '%s\n' "$big" | sed 's/^/    /'
    note "$AB_DIR: ${kb:-UNKNOWN} KB; next $(printf '%s\n' "$out" | grep '^prune: ' | tail -1)"
  fi
  note "last run: ${last:-none (no stamp)}"
  [ -z "$big" ] && return 0
  hint "yours, not fix's: name each directory's writer before anything removes it"
  return 1
}

# =========================================================================================
# CHECK 12 — agent-budget (HUMAN — never repaired; banner:no)
# =========================================================================================
# THE FACT: `agentBudget` is set but `.claude/control/` is absent, so agent-control.sh exits
# before reading it and no role session is metered. Arming the kill switch is the human's.
check_agent_budget() {
  _warned=0
  local v layers=("$ROOT/instance.config.json")
  command -v jq >/dev/null 2>&1 || { good "agent budget: not judged (jq absent)"; return 0; }
  [ -f "$ROOT/instance.config.local.json" ] && layers=("$ROOT/instance.config.local.json" "${layers[@]}")
  v="$(jq -s -r '[.[] | objects | select(has("agentBudget")) | .agentBudget] | .[0]
       | if type == "object" and .tokens != 0 then "on" else "off" end' "${layers[@]}" 2>/dev/null)" || v=unknown
  case "$v" in
    off) good "agent budget: off" ;;
    on) if [ -d "$ROOT/.claude/control" ]; then good "agent budget: set, and the control surface is armed"; return 0; fi
        warn "agent budget: agentBudget is set but the control surface is not armed, so no role session is metered"
        hint "yours, not fix's: bash $BIN/control.sh arm"
        return 1 ;;
    *) good "agent budget: not judged (config did not parse)" ;;
  esac
  return 0
}

# =========================================================================================
# CHECK 13 — python-core (NOTE — information only; banner:no)
# =========================================================================================
# THE FACT: the Python 3.15 or newer the resolver beside this file finds, or its install line.
# `--no-write`: `check` never writes, so the resolver's cache is left alone.
check_python_core() {
  _warned=0
  local r="$BIN/${PLUGIN_NAME}-python" out rc
  if [ ! -f "$r" ]; then
    good "python 3.15+: ${r##*/} is not installed here, so this is UNKNOWN"
    return 0
  fi
  out="$(bash "$r" --no-write 2>&1)"; rc=$?
  case "$rc" in
    0) good "python 3.15+: $out" ;;
    3) good "python 3.15+: none found"; note "$out" ;;
    *) good "python 3.15+: UNKNOWN — ${r##*/} exited $rc" ;;
  esac
  return 0
}

# gate-file-merges (note): silent unless gate-file-grant.sh grants the merge to a project here.
check_gate_file_merges() {
  _warned=0
  local r="$BIN/gate-file-grant.sh" p
  [ -f "$r" ] || return 0
  p="$(bash "$r" projects --bundle "$ROOT" 2>/dev/null)" || return 0
  good "gate-file merges: the loop merges a gate-file PR of $(printf '%s' "$p" | tr '\n' ' ' | sed 's/ $//') itself, outside the $(bash "$r" core 2>/dev/null | grep -c .) core paths \`${r##*/} core\` lists"
  return 0
}

# stray-folders (note): project.md-less projects/ folders, judged by lib/stray-folder.sh.
check_stray_folders() {
  _warned=0
  local d s p n=0
  . "$BIN/lib/stray-folder.sh" || { good "projects/ folders: UNKNOWN — lib/stray-folder.sh did not load"; return 0; }
  for d in "$ROOT"/projects/*/; do
    [ -d "$d" ] || continue
    s="$(basename "$d")"; p="$d/project.md"
    [ -f "$p" ] && [ -r "$p" ] && continue
    n=$((n + 1))
    if stray_folder "$ROOT" "$s"; then
      warn "stray folder projects/$s/: a closed project's ignored leftovers — move them: cd $ROOT && bash $BIN/close-project-folder.sh $s --stray --apply"
    else
      warn "projects/$s/ has no readable project.md and its work is tracked, untracked or a task document: commit it or restore its project.md — never moved by ${PLUGIN_NAME}"
    fi
  done
  [ "$n" -gt 0 ] || good "projects/ folders: none stray, none without a project.md"
  note "tmp/closed-projects/: $(find "$ROOT/tmp/closed-projects" -mindepth 2 -maxdepth 2 -type d 2>/dev/null | grep -c . | tr -d ' ') moved folder(s), nothing prunes them"
  [ "$n" -eq 0 ]
}

# =========================================================================================
# THE DRIFT GUARD — a refusal, not a convention
# =========================================================================================
# TWO WAYS THE ONE LIST CAN BE WIRED WRONG, AND BOTH ARE FATAL RATHER THAN NOTED.
#
#   1. A `fix_<id>` defined for a row whose declared tier is NOT `idempotent`. That is the
#      exact shape of the two ship-blockers, and it is invisible in review the day somebody
#      adds one — a function beside four other functions, in a file full of them.
#   2. A row with no `check_<id>` at all. Bash would call a command that does not exist,
#      print `command not found` and hand back 127 — which this file's own convention reads
#      as "a problem was found", so an idempotent row added without its checker would go
#      straight to running its REPAIR on the strength of a typo.
#
# So neither is a rule: `check` and `fix` both REFUSE TO RUN, loudly, exit 2. `check` is
# guarded and not only `fix`, because a command that reports on an instance while carrying a
# fixer it must not have should not be trusted to report either. The banner form is already
# gone by here, by design: it repairs nothing, and its whole contract is that nothing comes
# between it and the hook.
assert_list_is_wired() {
  local id tier rogue="" unwired=""
  while IFS='|' read -r id tier _; do
    [ -n "$id" ] || continue
    declare -F "$(fn_of "$id")" >/dev/null 2>&1 || unwired="${unwired:+$unwired, }$id"
    [ "$tier" = idempotent ] && continue
    if declare -F "$(fixfn_of "$id")" >/dev/null 2>&1; then
      rogue="${rogue:+$rogue, }$(fixfn_of "$id") (tier: $tier)"
    fi
  done <<EOF
$CHECKS
EOF
  [ -z "$rogue" ] && [ -z "$unwired" ] && return 0
  if [ -n "$rogue" ]; then
    echo "${PLUGIN_NAME}: REFUSING TO RUN — a repair exists for a tier that must never be repaired:" >&2
    echo "           $rogue" >&2
    echo "           The tier declared in CHECKS is the only dispatch. Delete the function." >&2
  fi
  if [ -n "$unwired" ]; then
    echo "${PLUGIN_NAME}: REFUSING TO RUN — a row in CHECKS has no check function:" >&2
    echo "           $unwired" >&2
    echo "           Add check_<id>, or remove the row. A missing one reads as a problem." >&2
  fi
  exit 2
}
assert_list_is_wired

# A missing list would scan nothing and print a clean bill, so it refuses like the guard above.
RETIRED_ROLES="$(awk -F'\t' '!/^#/ && $1 != "" {print $1}' "$BIN/../RETIRED_ROLES" 2>/dev/null | tr '\n' ' ')"
if [ -z "${RETIRED_ROLES// /}" ]; then
  echo "${PLUGIN_NAME}: REFUSING TO RUN — no retired-role list at $BIN/../RETIRED_ROLES" >&2
  echo "           (missing, unreadable or empty). That is a broken plugin install." >&2
  exit 2
fi

# rows_for <mode> — the one list, filtered. `banner` keeps only the rows that declare
# themselves fit for the SessionStart path. Every consumer below reads THIS list: `check`
# through here, `fix` and `--list` straight off `$CHECKS`. There is no second enumeration
# of checks anywhere in this file, which is the property the harness asserts.
rows_for() {
  if [ "$1" = banner ]; then
    printf '%s\n' "$CHECKS" | awk -F'|' '$3=="yes"'
  else
    printf '%s\n' "$CHECKS"
  fi
}

if [ "$LIST" -eq 1 ]; then
  printf '%s\n' "$CHECKS" | awk -F'|' '{printf "%s\t%s\t%s\n", $1, $2, $3}'
  exit 0
fi

# =========================================================================================
# FORM 2 — check
# =========================================================================================
if [ "$FORM" = check ]; then
  mode=all; [ "$BANNER_ONLY" -eq 1 ] && mode=banner
  header_printed=0
  while IFS='|' read -r id tier _; do
    [ -n "$id" ] || continue
    out="$("$(fn_of "$id")")"; rc=$?
    if [ "$ONLY_PROBLEMS" -eq 1 ]; then
      # THE SessionStart CONTRACT: only fire what is true. A clean instance prints
      # BYTE-NOTHING here, because a block that appears every session becomes wallpaper and
      # wallpaper is how the lines that matter come to be skipped.
      [ "$rc" -eq 0 ] && continue
      if [ "$header_printed" -eq 0 ]; then
        printf '%s\n' "⚠️  ${PLUGIN_NAME} check — state worth a look (/${PLUGIN_NAME}:welcome check for all of it):"
        header_printed=1
      fi
      # The verdict and its one command, nothing else. See `hint` above for the bound.
      printf '%s\n' "$out" | grep -e '^⚠' -e '^    ↳'
      continue
    fi
    [ -n "$out" ] && printf '%s\n' "$out"
  done <<EOF
$(rows_for "$mode")
EOF
  exit 0
fi

# =========================================================================================
# FORM 3 — fix
# =========================================================================================
# THE SAME LIST, THE SAME ORDER, AND NO NAMES. This loop cannot tell you what
# `config-uncommitted` is; it reads the tier the row declares and dispatches on that alone.
# The two ship-blockers therefore hold by construction rather than by care: there is no
# branch here that could be pointed at a config file or a lock file.
echo "${PLUGIN_NAME} fix — acting ONLY on the idempotent tier."
echo "                Config files and tick locks are NEVER written, reverted, staged,"
echo "                cleared or rewritten by this command. They are reported."
echo
while IFS='|' read -r id tier _; do
  [ -n "$id" ] || continue
  printf '%s\n' "── $id [$tier]"
  out="$("$(fn_of "$id")")"; rc=$?
  printf '%s\n' "$out"
  if [ "$rc" -eq 0 ]; then
    echo
    continue
  fi
  if [ "$tier" = idempotent ]; then
    fixfn="$(fixfn_of "$id")"
    if declare -F "$fixfn" >/dev/null 2>&1; then
      "$fixfn"
    else
      note "no repair is implemented for this row — reported only"
    fi
  else
    note "NOT ACTED ON — $(tier_note "$tier")"
  fi
  echo
done <<EOF
$CHECKS
EOF
exit 0
