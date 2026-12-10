#!/usr/bin/env bash
#
# close-batch.sh — the mechanical half of /<plugin>:close-project for one or more slugs.
#
#   Usage: close-batch.sh state <slug>                   # fresh | marked | committed
#          close-batch.sh preflight <slug>... [-- <path>...]
#          close-batch.sh validate <slug>... [-- <path>...]
#          close-batch.sh commit <slug>... [-- <path>...]    # then moves leftovers: --stray
#   <path>: a dependent projects/*/tasks/*.md or projects/*/phases/*.md, nothing wider.
# Exit: 0 go · 1 refused, named on stdout · 2 usage, or not a bundle root
# Reasoning: session-friction/task-006; tests/close-project-launcher.test.sh drives it.
set -uo pipefail
unset CDPATH
git() { GIT_LITERAL_PATHSPECS=1 command git "$@"; }
here="$(dirname "${BASH_SOURCE[0]:-$0}")"
. "$here/bundle-paths.sh" || exit 2

RUN_DIR="tmp/close-project"
PRE="$RUN_DIR/pre-run.txt"
MODE="$RUN_DIR/mode"

usage() { sed -n '5,8p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
cmd="${1:-}"; [ "$#" -gt 0 ] && shift
case "$cmd" in state|preflight|validate|commit) ;; *) usage ;; esac
ab_is_bundle . || { echo "close-batch: run from a control-panel instance root (instance.config.json)." >&2; exit 2; }

SLUGS=(); EXTRA=()
while [ "$#" -gt 0 ]; do
  [ "$1" = "--" ] && { shift; EXTRA=("$@"); break; }
  case "$1" in -*|.|..|""|*[!A-Za-z0-9._-]*) usage ;; esac
  SLUGS+=("$1"); shift
done
[ "${#SLUGS[@]}" -gt 0 ] || usage
for p in ${EXTRA[@]+"${EXTRA[@]}"}; do
  case "$p" in *..*|*[!A-Za-z0-9._/-]*) usage ;; projects/*/tasks/*.md|projects/*/phases/*.md) ;; *) usage ;; esac
done
[ "$cmd" != state ] || [ "${#SLUGS[@]}" -eq 1 ] || usage

SHARED=("$AB_LEDGER" "$AB_LEDGER_DIR" "$AB_DIR/upstream-proposals.md" projects/CLOSED.md objectives knowledge)

# --- the per-slug re-run marker, against HEAD ------------------------------------------
state() { # <slug>
  local s="$1" last st
  last="$(git log -1 --format=%s HEAD -- "projects/$s" 2>/dev/null)"
  st="$(git status --porcelain -- "projects/$s")" || { echo "close-batch: git status failed for projects/$s" >&2; exit 2; }
  if [ "$last" = "chore: close $s project" ] && [ -z "$st" ]; then
    echo committed; return
  fi
  if git diff HEAD -- "$AB_LEDGER" "$AB_LEDGER_DIR" 2>/dev/null \
       | grep -E '^\+' | grep -F 'Project closed' | grep -qE "(^|[^A-Za-z0-9._-])$s([^A-Za-z0-9._-]|$)"; then
    echo marked; return
  fi
  echo fresh
}

dirty() { git status --porcelain --untracked-files=all -- "$@" | cut -c4-; }
known() { local p; for p in "$@"; do git cat-file -e "HEAD:$p" 2>/dev/null || [ -n "$(git ls-files -- "$p")" ] && echo "$p"; done; }

if [ "$cmd" = state ]; then state "${SLUGS[0]}"; exit $?; fi

FOLDERS=(); for s in "${SLUGS[@]}"; do FOLDERS+=("projects/$s"); done
TOUCHED=("${SHARED[@]}" "${FOLDERS[@]}" ${EXTRA[@]+"${EXTRA[@]}"})

case "$cmd" in
preflight)
  fresh=0; rerun=0
  for s in "${SLUGS[@]}"; do
    st="$(state "$s")" || exit 2; echo "$s: $st"
    if [ "$st" = fresh ]; then fresh=$((fresh + 1)); else rerun=$((rerun + 1)); fi
  done
  if [ "$fresh" -gt 0 ] && [ "$rerun" -gt 0 ]; then
    echo "refused: a batch is all fresh or all a re-run — finish the marked slugs first, alone."; exit 1
  fi
  mkdir -p "$RUN_DIR" || exit 2
  if [ "$rerun" -gt 0 ]; then
    [ -s "$PRE" ] || { echo "refused: re-run, but no pre-run error set at $PRE — nothing to compare against."; exit 1; }
    echo rerun > "$MODE"; echo "re-run: comparing against $PRE"; exit 0
  fi
  d="$(dirty "${TOUCHED[@]}")" || { echo "refused: git status failed, so the tree cannot be proven clean."; exit 1; }
  if [ -n "$d" ]; then
    echo "refused: dirty before the run, so a restore could discard work this run did not write:"
    sed 's/^/  /' <<<"$d"; exit 1
  fi
  bash "$here/validate-bundle.sh" --write-baseline "$PRE" >/dev/null || { echo "refused: could not write $PRE"; exit 1; }
  echo fresh > "$MODE"; echo "pre-run error set: $PRE"
  ;;
validate)
  [ -s "$PRE" ] && [ -s "$MODE" ] || { echo "close-batch: no pre-run error set — run preflight first." >&2; exit 2; }
  out="$(bash "$here/validate-bundle.sh" --against "$PRE")"; rc=$?
  printf '%s\n' "$out"
  [ "$rc" -eq 0 ] && exit 0
  [ "$rc" -eq 1 ] || exit 2
  errs="$(grep -A1 '^  ERROR  ' <<<"$out")"
  hit=0
  for s in "${SLUGS[@]}"; do
    grep -qE "projects/$s(/|$)" <<<"$errs" && { echo "refused: a new error names $s"; hit=1; }
  done
  [ "$hit" = 1 ] || echo "refused: a new error, naming none of: ${SLUGS[*]}"
  if [ "$(cat "$MODE")" = fresh ]; then
    paths=(); while IFS= read -r p; do paths+=("$p"); done < <(known "${TOUCHED[@]}")
    [ "${#paths[@]}" -eq 0 ] || git restore --source=HEAD --staged --worktree -- "${paths[@]}" || exit 2
    echo "restored: ${paths[*]:-nothing}"
    left="$(dirty "${TOUCHED[@]}")" || left="(git status failed — check by hand)"
    [ -z "$left" ] || { echo "left untracked (not restored):"; sed 's/^/  /' <<<"$left"; }
  else
    echo "re-run: nothing restored — the earlier run's edits are kept for the human."
  fi
  echo "nothing committed, nothing pushed."; exit 1
  ;;
commit)
  done_=()
  for i in "${!SLUGS[@]}"; do
    s="${SLUGS[i]}"
    st="$(state "$s")" || exit 2
    if [ "$st" = committed ]; then done_+=("$s"); continue; fi
    if ! bash "$here/commit-as.sh" project-manager "chore: close $s project" --stage -- "projects/$s" >/dev/null; then
      echo "refused: commit of $s failed; committed: ${done_[*]:-none}; not committed: ${SLUGS[*]:i}; nothing pushed."; exit 1
    fi
    done_+=("$s"); echo "committed $s: $(git rev-parse --short HEAD)"
  done
  list="$(dirty "${SHARED[@]}" ${EXTRA[@]+"${EXTRA[@]}"})" || { echo "refused: git status failed before the kb: closeout commit; committed: ${done_[*]:-none}; nothing pushed."; exit 1; }
  paths=(); while IFS= read -r p; do [ -n "$p" ] && paths+=("$p"); done <<<"$list"
  if [ "${#paths[@]}" -gt 0 ]; then
    bash "$here/commit-as.sh" project-manager "kb: closeout ${SLUGS[*]}" --stage -- "${paths[@]}" >/dev/null \
      || { echo "refused: the kb: closeout commit failed; committed: ${done_[*]:-none}; nothing pushed."; exit 1; }
    echo "committed kb: closeout: $(git rev-parse --short HEAD)"
  fi
  for s in ${done_[@]+"${done_[@]}"}; do
    [ -d "projects/$s" ] && [ ! -L "projects/$s" ] || continue
    if [ -e "projects/$s/project.md" ] || [ -L "projects/$s/project.md" ]; then continue; fi
    bash "$here/close-project-folder.sh" "$s" --stray --apply 2>&1 \
      || echo "move refused for $s: the commit is kept and projects/$s/ is unchanged — fix the cause, then run close-project-folder.sh $s --stray --apply"
  done
  ;;
esac
exit 0
