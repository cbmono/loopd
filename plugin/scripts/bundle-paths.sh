#!/usr/bin/env bash
#
# bundle-paths.sh — the one place a bundle's layout is spelled.
#
#   . "$(dirname "$0")/bundle-paths.sh"   sourced: exports AB_*, each RELATIVE to a
#                                         bundle root, so a caller composes "$root/$AB_X"
#   bundle-paths.sh                       prints KEY=value, one per line
#   bundle-paths.sh AB_SCHEMA             prints one value
#
# Exit: 0 ok, 1 no such key. Reasoning: ai-bridge-v3/task-031.

unset CDPATH

AB_DIR=".loopd"
AB_SCHEMA="$AB_DIR/SCHEMA.md"
AB_CONVENTIONS="$AB_DIR/CONVENTIONS.md"
# The detail CONVENTIONS.md points into by heading; seeded from `conventions/`, never at the root.
AB_CONVENTIONS_DIR="$AB_DIR/conventions"
AB_SNAPSHOT="$AB_DIR/SNAPSHOT.json"
# Per clone: the status line's numbers (counts.sh), rewritten on every redraw and read by the pane.
AB_COUNTS="$AB_DIR/counts.json"
AB_METRICS="$AB_DIR/METRICS.json"
# Per clone: metrics.sh's gh reads, one <owner>_<repo>_<n>.json per PR a task names. Ignores itself (a `*` .gitignore).
AB_PR_CACHE="$AB_DIR/.pr-cache"
# Per clone: each reaped tick's own usage, one ticks.tsv row per tick id (tick-reap.sh). Ignores itself (a `*` .gitignore).
AB_TICK_COST="$AB_DIR/.tick-cost"
# Per clone: metrics.sh's run lock (lock/), and the session hook's last attempt and failure
# marker (refresh-state.sh). Ignores itself (a `*` .gitignore).
AB_METRICS_RUN="$AB_DIR/.metrics-run"
# Per clone: the reviewer resolver's detection verdict, one <owner>@<repo> file per repo, 24 h. Ignores itself (a `*` .gitignore).
AB_REVIEWER_CACHE="$AB_DIR/.reviewer-cache"
AB_AWAITING="$AB_DIR/AWAITING.md"
# Per clone: the out-of-tick PR-state read's last attempt (`stamp`) and the background refresh's lock (lib/rerender-awaiting.sh). Ignores itself (a `*` .gitignore).
AB_MERGED_READ="$AB_DIR/.merged-read"
# Per clone: AWAITING.md's stable row ids, `map` (build-awaiting.sh writes, row-ids.sh reads). Ignores itself (a `*` .gitignore).
AB_ROW_IDS="$AB_DIR/.row-ids"
AB_LEDGER="$AB_DIR/log.md"
AB_LEDGER_DIR="$AB_DIR/log"
AB_INDEX="$AB_DIR/index.md"
AB_ROSTER="$AB_DIR/agents/index.md"
# A FILE, not a directory, despite the name — tick-delta.sh writes one fingerprint line
# to it. The key is named in ai-bridge-v3/task-031's criteria, so it is spelled as filed.
AB_STATE_DIR="$AB_DIR/.tick-state"
# A DIRECTORY, unlike the fingerprint above: one file per PR and head (ai-bridge-v3/task-044).
AB_RECEIPTS="$AB_DIR/.tick-receipts"
# Per clone: how deep `answer.sh more` has read each question. Ignores itself (a `*` .gitignore).
AB_ANSWER_DEPTH="$AB_DIR/.answer-depth"
# Per clone: one `<task path>#Q<n>` line per question `answer.sh later` deferred, latest last.
AB_ANSWER_LATER="$AB_DIR/.answer-later"
# Per clone: a stopped role session's `needs`, verbatim, one `<short>-<hash>.txt` per hand-off
# (session-handoff.sh). Agent text never enters a tracked file. Ignores itself (a `*` .gitignore).
AB_HANDOFFS="$AB_DIR/.handoffs"
# Per clone: the call a session stopped on a permission prompt was waiting on, and the allow rule
# that would match it, one `<short>-<hash>.txt` each (prompt_pending.py). Ignores itself.
AB_PROMPTS="$AB_DIR/.prompts"
# Per clone: the /loopd:new-project form in progress. Its directory ignores itself (a `*` .gitignore).
AB_NEW_PROJECT_FORM="$AB_DIR/.new-project/form.json"
# Per clone: the web board's answer queue and its consumed-id ledger (web-queue.sh). Their
# directory ignores itself (a `*` .gitignore), so no bundle needs re-stamping to keep them out.
AB_QUEUE="$AB_DIR/.queue/queue.jsonl"
AB_QUEUE_LEDGER="$AB_DIR/.queue/consumed.jsonl"
AB_MODE_DIR="$AB_DIR/.permission-mode"
AB_BOARD_DIR="$AB_DIR/.board-live"
AB_BOARD_OTHERS="$AB_DIR/.board-others.json"
AB_LOCK="$AB_DIR/.tick-lock"
AB_LOCK_CLAIM="$AB_DIR/.tick-lock.claim"
# Per clone: the last `build-kb-index.sh --check` walk and its errors (kb-sweep-due.sh).
AB_KB_STAMP="$AB_DIR/.kb-check-stamp"
# Per clone: the last `prune-state.sh --apply` run and its `prune:` line (the 24-hour gate).
AB_PRUNE_STAMP="$AB_DIR/.prune-stamp"
# Per clone: one file per PR whose delegated merge merge-queue.sh holds. Ignores itself (a `*` .gitignore).
AB_MERGE_HOLDS="$AB_DIR/.merge-holds"
# Per clone: one file per gate-file PR the tick merged, shown until an update installs it (tick-merge-mark.sh). Ignores itself.
AB_GATE_MERGES="$AB_DIR/.gate-merges"
# Per clone: one file per PR comment the tick posted, named by its id, holding its task (tick-delta.sh own). Ignores itself.
AB_OWN_COMMENTS="$AB_DIR/.own-comments"
# Per clone: one file per transient step-4 hold step4-hold.sh marks. Ignores itself (a `*` .gitignore).
AB_STEP4_HOLDS="$AB_DIR/.step4-holds"
# Per clone: the `claude agents` listing step 4 saves after its sweep (agent-sessions.sh save),
# which merge-hold.sh reads. Its directory ignores itself (a `*` .gitignore).
AB_SESSIONS_SAVED="$AB_DIR/.sessions/listing.json"
# Per clone: the PR facts a tick read first (tick-delta.sh), which its `record` baselines. Ignores itself (a `*` .gitignore).
AB_TICK_START="$AB_DIR/.tick-start"
# Per clone: one file per PR rebase-pr.sh pushed, `<old head> <new head>` per push (park-session.sh advance). Ignores itself.
AB_REBASED="$AB_DIR/.rebased"
# Tracked, and outside knowledge/ on purpose: never KB-synced, sharded or read as a concept doc.
AB_UPSTREAM="$AB_DIR/upstream-proposals.md"
# Tracked: the standing errors validate-bundle.sh --baseline and kb-sweep-due.sh discount (validate-baseline.sh).
AB_VALIDATE_BASELINE="$AB_DIR/validate-baseline.txt"

# The pre-3.0 root spellings, as `<old>:<new>` pairs in the order migrate-bundle.sh moves
# them. One list, so the migration, the un-migrated detector and the harnesses agree on
# what moved without any of them re-deriving it.
AB_MOVES="SCHEMA.md:$AB_SCHEMA CONVENTIONS.md:$AB_CONVENTIONS log.md:$AB_LEDGER \
agents/index.md:$AB_ROSTER AWAITING.md:$AB_AWAITING SNAPSHOT.json:$AB_SNAPSHOT \
index.md:$AB_INDEX .tick-state:$AB_STATE_DIR .board-live:$AB_BOARD_DIR \
.board-others.json:$AB_BOARD_OTHERS"
# The directory a bundle kept its state in before 3.3 — AB_DIR's previous value. Spelled
# here so the detector below, the stamp's refusal and the notice name the same thing.
AB_DIR_BEFORE=".ai-bridge"

export AB_DIR AB_SCHEMA AB_CONVENTIONS AB_CONVENTIONS_DIR AB_SNAPSHOT AB_COUNTS AB_METRICS AB_PR_CACHE AB_TICK_COST AB_METRICS_RUN AB_AWAITING AB_LEDGER AB_LEDGER_DIR AB_INDEX AB_ROSTER
export AB_STATE_DIR AB_RECEIPTS AB_ANSWER_DEPTH AB_ANSWER_LATER AB_HANDOFFS AB_NEW_PROJECT_FORM AB_QUEUE AB_QUEUE_LEDGER AB_MODE_DIR AB_BOARD_DIR AB_BOARD_OTHERS AB_LOCK AB_LOCK_CLAIM AB_KB_STAMP AB_PRUNE_STAMP AB_MERGE_HOLDS AB_GATE_MERGES AB_OWN_COMMENTS AB_STEP4_HOLDS AB_SESSIONS_SAVED AB_TICK_START AB_REBASED AB_UPSTREAM AB_VALIDATE_BASELINE AB_MOVES AB_DIR_BEFORE

AB_KEYS="AB_DIR AB_SCHEMA AB_CONVENTIONS AB_CONVENTIONS_DIR AB_SNAPSHOT AB_COUNTS AB_METRICS AB_PR_CACHE AB_TICK_COST AB_METRICS_RUN AB_AWAITING AB_LEDGER AB_LEDGER_DIR AB_INDEX AB_ROSTER \
AB_STATE_DIR AB_RECEIPTS AB_ANSWER_DEPTH AB_ANSWER_LATER AB_HANDOFFS AB_NEW_PROJECT_FORM AB_QUEUE AB_QUEUE_LEDGER AB_MODE_DIR AB_BOARD_DIR AB_BOARD_OTHERS AB_LOCK AB_LOCK_CLAIM AB_KB_STAMP AB_PRUNE_STAMP AB_MERGE_HOLDS AB_GATE_MERGES AB_STEP4_HOLDS AB_SESSIONS_SAVED AB_TICK_START AB_REBASED AB_UPSTREAM"
export AB_KEYS

# Is <root> a bundle, and has it been migrated to the 3.0 layout?
#
# The marker is instance.config.json ALONE. It used to be `SCHEMA.md + instance.config.json`
# in ten scripts and both hooks, and every one of those readers treats "not a bundle" as
# silence — so with SCHEMA.md moved, an un-migrated bundle would read as a switched-off one
# and no reader would say why.
ab_is_bundle() { [ -f "${1:-.}/instance.config.json" ]; }
ab_find_bundle() { # <absolute dir> — the first bundle at or above it, or a linked worktree's `.git/loopd-bundle` one; exit 1 none
  local d="$1" gd cd_ c b
  case "$d" in /*) ;; *) return 1 ;; esac
  while [ -n "$d" ]; do
    if ab_is_bundle "$d"; then printf '%s\n' "$d"; return 0; fi
    if [ -f "$d/.git" ]; then
      gd=""; IFS= read -r gd 2>/dev/null < "$d/.git" || :
      gd="${gd#gitdir:}"; gd="${gd# }"
      case "$gd" in ""|/*) ;; *) gd="$d/$gd" ;; esac
      cd_="$gd"
      if [ -n "$gd" ] && [ -f "$gd/commondir" ]; then
        c=""; IFS= read -r c 2>/dev/null < "$gd/commondir" || :
        case "$c" in "") ;; /*) cd_="$c" ;; *) cd_="$gd/$c" ;; esac
      fi
      b=""; [ -n "$cd_" ] && [ -f "$cd_/loopd-bundle" ] && { IFS= read -r b 2>/dev/null < "$cd_/loopd-bundle" || :; }
      if [ -n "$b" ] && ab_is_bundle "$b"; then printf '%s\n' "$b"; return 0; fi
    fi
    d="${d%/*}"
  done
  return 1
}
ab_rebased() { # <pr url> — its rebase record, bundle-relative
  printf '%s/%s' "$AB_REBASED" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"
}

# A bundle's GROUP — the short name the board, the terminal board and the seeded
# `<group>.code-workspace` all label it by. `group` in its TRACKED instance.config.json
# (a shared fact, so never per-machine), else the directory name minus a bundle prefix.
#
# CONFIG FIRST is the whole point: with the name as the only source, renaming a bundle
# directory renames the bundle everywhere and the KB indexer stops recognising it.
# BOTH PREFIXES, because both exist — the bundle repos were renamed `_ai-bridge-*` ->
# `_loopd-*` while the local directories were not, and the fallback has to stay right on
# either side of that. The list is exported so the two python renderers read it from here
# rather than carrying a third and fourth copy of the literal.
AB_BUNDLE_PREFIXES="_ai-bridge- _loopd-"
export AB_BUNDLE_PREFIXES

ab_group() { # [<bundle root>] — prints the group, always something
  local root="${1:-.}" g name p
  # Parsed, never grepped: a text match takes a NESTED "group" (a `people` entry, say)
  # and disagrees with the board renderers' json read. No python3 => the name fallback.
  g="$(python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
g=d.get("group") if isinstance(d,dict) else None
print(g if isinstance(g,str) else "")' "$root/instance.config.json" 2>/dev/null)"
  if [ -n "$g" ]; then printf '%s\n' "$g"; return 0; fi
  name="$(cd "$root" 2>/dev/null && pwd || printf '%s' "$root")"
  name="${name##*/}"
  for p in $AB_BUNDLE_PREFIXES; do
    case "$name" in "$p"?*) printf '%s\n' "${name#"$p"}"; return 0 ;; esac
  done
  printf '%s\n' "$name"
}

# Is the Needs-you queue on? `awaiting` in the TRACKED config only — never a per-machine
# override, so one switch has one answer. Newlines are flattened first: JSON may put a
# key and its value on different lines, and a line-wise grep reads that `false` as on.
ab_awaiting_on() { # [<bundle root>] — exit 0 on (absent key or file), 1 off
  ! tr '\n' ' ' 2>/dev/null < "${1:-.}/instance.config.json" \
    | grep -q '"awaiting"[[:space:]]*:[[:space:]]*false'
}

# Is the board snapshot behind what write-snapshot.sh reads? Exit 0 when some input — a
# document, or a folder whose listing it walks (a task added or removed moves the folder) —
# is newer than BOTH the snapshot and <stamp>, the last refresh-state.sh attempt, so a
# writer that fails is retried only when an input moves again. A glob and `-nt` alone, no
# process: status-line.sh asks on every redraw. No snapshot ⇒ 1, the board's off switch.
ab_snapshot_stale() { # <root> [<stamp>, default ab_refresh_stamp's]
  local r="${1:-.}" s="${2:-}" f
  [ -f "$r/$AB_SNAPSHOT" ] || return 1
  [ -n "$s" ] || s="${XDG_CACHE_HOME:-$HOME/.cache}/loopd/refresh${r//\//_}"
  for f in "$r/projects" "$r"/projects/* "$r"/projects/*/*.md "$r"/projects/*/tasks \
           "$r"/projects/*/tasks/*.md "$r"/projects/*/phases "$r"/projects/*/phases/*.md \
           "$r/$AB_AWAITING" "$r/instance.config.json" "$r/instance.config.local.json"; do
    [ "$f" -nt "$r/$AB_SNAPSHOT" ] && [ "$f" -nt "$s" ] && return 0
  done
  return 1
}
# The root refresh-state.sh may WRITE: prints its canonical path, or exits 1. Absolute,
# resolved by `cd -P` (never the raw string), holding instance.config.json, a .loopd/ folder
# and SNAPSHOT.json — the board's off switch. Hook and worker both ask it.
ab_board_root() { # <path>
  local r
  case "${1:-}" in /*) ;; *) return 1 ;; esac
  r="$(cd -P -- "$1" 2>/dev/null && pwd -P)" || return 1
  case "$r" in /*) ;; *) return 1 ;; esac
  # A committed .loopd symlink would aim the write at another bundle's board.
  [ -f "$r/instance.config.json" ] && [ -d "$r/$AB_DIR" ] && [ ! -L "$r/$AB_DIR" ] && [ -f "$r/$AB_SNAPSHOT" ] || return 1
  printf '%s\n' "$r"
}
# The per-machine <stamp> above, named from the root's spelling with no process (the
# default above spells the same path inline, so a caller on every redraw forks nothing).
ab_refresh_stamp() { # <root>
  local r="${1:-.}"
  printf '%s/loopd/refresh%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}" "${r//\//_}"
}
# The newest FULL tick in a ledger: an `open:` and a `close:` line at one timestamp, max by
# timestamp. Prints it, or nothing. What metrics-report.sh and refresh-state.sh call stale.
ab_last_full_tick() { # <ledger>
  [ -r "${1:-}" ] || return 0
  awk '
    /^\* TICK / {
      o = index($0, " open: "); c = index($0, " close: ")
      if (c > 0 && (o == 0 || c < o)) closed[$3] = 1; else if (o > 0) opened[$3] = 1
    }
    END { for (t in closed) if ((t in opened) && t > best) best = t; print best }' "$1"
}
# Claude Code's per-project folder for a working directory — a Claude Code internal, spelled
# here once: <config>/projects/<pwd -P, every non-[A-Za-z0-9] -> ->. memory-stale.sh reads
# its memory/, `agent-sessions.sh in-session` its <session>/subagents/.
ab_project_dir() { # <dir> — prints it; exit 1 when <dir> does not resolve
  local r
  r="$(cd -P -- "${1:-.}" 2>/dev/null && pwd -P)" || return 1
  printf '%s/projects/%s\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" "$(printf '%s' "$r" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')"
}

# A task document's one key, whatever spelling reaches it (relative, absolute, symlinked).
ab_task_key() { # <path> -> projects/<p>/tasks/<t>.md; exit 1 when the path has no such suffix
  local r
  ab_task_suffix "$1" && return 0
  case "/$1" in */projects/*) ;; *) return 1 ;; esac
  r="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || return 1
  ab_task_suffix "$r/${1##*/}"
}
ab_task_suffix() { # <path> -> the key read off the spelling alone, no filesystem
  local t="${1##*/}" d="/${1%/*}" p
  p="${d%/tasks}"; [ "$p" != "$d" ] || return 1
  d="${p%/*}"; p="${p##*/}"
  case "$d" in */projects) ;; *) return 1 ;; esac
  case "$p" in ''|.|..) return 1 ;; esac
  case "$t" in ?*.md) ;; *) return 1 ;; esac
  printf 'projects/%s/tasks/%s\n' "$p" "$t"
}

# Every AB_* path now has a PARENT DIRECTORY, which the pre-3.0 root spellings did not.
# A writer that skipped this reported "the instance root is not writable" on a perfectly
# writable bundle, so it is the resolver's job rather than each caller's.
ab_ensure_dir() { # <root>
  mkdir -p "${1:-.}/$AB_DIR" 2>/dev/null
}

# THE SEED STAYS FLAT; this is the mapping onto the bundle.
#
# `plugin/seed/` ships `SCHEMA.md` and friends at its top level and keeps `seed-base/`
# where it is. Nesting the seed instead would re-arm the documented gitignore trap — a
# `/.loopd/index.md` line in the seed's own `.gitignore` hides the seed's own file.
ab_seed_dest() { # <seed-relative path> — where the stamp puts it
  local pair
  for pair in $AB_MOVES; do
    [ "$1" = "${pair%%:*}" ] && { printf '%s' "${pair#*:}"; return 0; }
  done
  case "$1" in conventions/*) printf '%s' "$AB_CONVENTIONS_DIR/${1#conventions/}"; return 0 ;; esac
  printf '%s' "$1"
}

# ALSO a bundle still holding its state in $AB_DIR_BEFORE/: the 3.3 rename. Measured
# 2026-10-05 on three bundles — the plugin was updated before the migration, nothing said
# so, and the next stamp seeded an EMPTY $AB_DIR/ beside the real one: two ledgers, the KB
# mount invisible, and migrate-bundle.sh then stopped because its destination existed.
ab_unmigrated() { # <root> — a bundle still carrying plugin files at its root
  local r="${1:-.}" pair
  ab_is_bundle "$r" || return 1
  [ -d "$r/$AB_DIR_BEFORE" ] && return 0
  for pair in $AB_MOVES; do
    [ -e "$r/${pair%%:*}" ] && return 0
  done
  return 1
}

# THE ONE FORM an operator-facing "run this" notice takes, and the reason it is a function:
# its call sites are the inventory tests/printed-commands.test.sh probes, so the script and
# its flags stay separate literal words instead of being welded into a sentence.
ab_say_run() { # <lead> <script> [arg...] — on STDOUT; redirect at the call site
  local lead="$1"; shift
  printf '%s %s\n' "$lead" "$*"
}

ab_unmigrated_notice() { # <root> — names what is still at the root, and the one fix
  local r="${1:-.}" pair old
  if [ -d "$r/$AB_DIR_BEFORE" ]; then
    echo "loopd: this bundle still keeps its state in $AB_DIR_BEFORE/ — this plugin reads $AB_DIR/:" >&2
    echo "             $AB_DIR_BEFORE/ -> $AB_DIR/" >&2
    [ ! -e "$r/$AB_DIR" ] || echo "             $AB_DIR/ exists too — it was stamped before the migration; move it aside first" >&2
    ab_say_run "           Fix it with:" migrate-bundle.sh --layout-only --apply >&2
    return 0
  fi
  echo "loopd: this bundle still has plugin-owned files at its root:" >&2
  for pair in $AB_MOVES; do
    old="${pair%%:*}"; [ -e "$r/$old" ] && echo "             $old -> ${pair#*:}" >&2
  done
  ab_say_run "           Fix it with:" migrate-bundle.sh --layout-only --apply >&2
}

ab_expand() {   # stdin -> stdout, __AB_SCHEMA__ and friends replaced by their values.
  local k; local -a e=()
  for k in $AB_KEYS; do e+=(-e "s|__${k}__|${!k}|g"); done
  sed "${e[@]}"
}

# The plugin's own name rides along: a script that knows the layout can spell its slugs.
# `if [ -r ]`, never `|| true`: bash 3.2 under `set -e` exits on sourcing a missing file.
_pn="$(dirname "${BASH_SOURCE[0]:-$0}")/plugin-name.sh"
if [ -r "$_pn" ]; then . "$_pn"; fi; unset _pn
PLUGIN_NAME="${PLUGIN_NAME:-}" PLUGIN_MARKETPLACE="${PLUGIN_MARKETPLACE:-}"   # set -u callers, helper absent

# Sourced ⇒ stop here. Executed ⇒ answer, so a harness, a doc or a non-bash reader gets
# the same answer as a script does.
(return 0 2>/dev/null) && return 0

if [ "$#" -eq 0 ]; then
  for k in $AB_KEYS; do printf '%s=%s\n' "$k" "${!k}"; done
  exit 0
fi

for k in $AB_KEYS; do
  [ "$k" = "$1" ] || continue
  printf '%s\n' "${!k}"
  exit 0
done

echo "bundle-paths: no such key: $1" >&2
echo "              keys: $AB_KEYS" >&2
exit 1
