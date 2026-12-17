#!/usr/bin/env bash
#
# prune-scratch.sh [--yes] — clear old files from tmp/, .loopd/tmp/ and .loopd/.tmp/, behind /loopd:prune-wt.
# Old: -mmin and -cmin both past PRUNE_SCRATCH_MINUTES (1440 when unset). Never touched: tmp/closed-projects/,
# tmp/close-project/, a .gitignore, a symlink, a linked scratch directory, a tracked file, a file whose
# bundle-relative path a tracked file names (`kept: N cited, M tracked`). Prints counts and kB per
# directory, never a file name. --yes removes them, keeps the directories (an empty .loopd/.tmp/ goes)
# and re-checks the tick lock just before.
# Exit: 0 done · 1 REFUSED (a tick holds the lock) or a removal failed · 2 cannot answer.
# Reasoning: loopd-core/task-090.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2

fatal() { printf 'error: %s\n' "$*" >&2; exit 2; }
YES=0
case "$#:${1:-}" in
  0:) ;;
  1:--yes) YES=1 ;;
  *) fatal "usage: $(basename "$0") [--yes]" ;;
esac
ab_is_bundle "." || fatal "run from a control-panel bundle root (no instance.config.json here)."
ROOT="$(pwd -P)"
AGE="${PRUNE_SCRATCH_MINUTES:-1440}"
case "$AGE" in ""|*[!0-9]*) fatal "PRUNE_SCRATCH_MINUTES must be a whole number of minutes." ;; esac
. "$HERE/lib/prune-lock.sh" || exit 2
refuse_if_locked

DIRS="tmp .loopd/tmp .loopd/.tmp"
NL=$'\n'
work="$(mktemp -d "${TMPDIR:-/tmp}/prune-scratch.XXXXXX")" && [ -d "$work" ] || fatal "mktemp failed."
trap 'rm -rf "$work"' EXIT

inside() {
  [ -d "$1" ] && [ ! -L "$1" ] && [ ! -L "${1%/*}" ] && [ "$(cd "$1" 2>/dev/null && pwd -P)" = "$ROOT/$1" ]
}
old_files() {
  find -P "$1" \( -path tmp/closed-projects -o -path tmp/close-project \) -prune -o \
    -type f ! -name .gitignore ! -path "*$NL*" -mmin "+$AGE" -cmin "+$AGE" -print 2>/dev/null
}

: > "$work/cand"
for d in $DIRS; do
  [ -e "$d" ] || [ -L "$d" ] || continue
  if ! inside "$d"; then printf 'skip: %s/ — a symlink, or it resolves outside the bundle\n' "$d"; continue; fi
  old_files "$d" >> "$work/cand"
done

: > "$work/cites"; : > "$work/tracked"
if [ -s "$work/cand" ]; then
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  git -C "$ROOT" grep --no-color -h -I -F -e 'tmp/' > "$work/cites" 2>/dev/null
  [ $? -le 1 ] || fatal "cannot read the tracked files, so a cited file cannot be told apart. Nothing was removed."
  git -C "$ROOT" ls-files -z -- $DIRS 2>/dev/null | tr '\0' '\n' > "$work/tracked" \
    || fatal "cannot list the tracked files, so a tracked one cannot be told apart. Nothing was removed."
fi

cited=0; tracked=0
: > "$work/go"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if grep -qxF -- "$f" "$work/tracked"; then tracked=$((tracked + 1)); continue; fi
  if grep -qF -- "$f" "$work/cites"; then cited=$((cited + 1)); continue; fi
  sz="$({ wc -c < "$f"; } 2>/dev/null | tr -d ' ')"
  printf '%s\t%s\n' "${sz:-0}" "$f" >> "$work/go"
done < "$work/cand"

kb() { echo $(( ($1 + 1023) / 1024 )); }
in_dir() { awk -F'\t' -v d="$1/" 'substr($2, 1, length(d)) == d' "$work/go"; }

if [ "$YES" -eq 0 ]; then
  n=0; b=0
  for d in $DIRS; do
    read -r dn db <<EOF
$(in_dir "$d" | awk -F'\t' '{ n++; b += $1 } END { print n + 0, b + 0 }')
EOF
    [ "$dn" -gt 0 ] && printf 'would clear: %s/ — %d files, %d kB\n' "$d" "$dn" "$(kb "$db")"
    n=$((n + dn)); b=$((b + db))
  done
  printf 'prune-scratch: preview — %d files, %d kB would go · kept: %d cited, %d tracked. Nothing was changed.\n' \
    "$n" "$(kb "$b")" "$cited" "$tracked"
  exit 0
fi

lock_free || { printf 'refuse: a tick took the lock mid-run; nothing was cleared. %s\n' "$LOCK_MSG" >&2; exit 1; }
n=0; b=0; failed=0
for d in $DIRS; do
  dn=0; db=0
  while IFS="$(printf '\t')" read -r sz f; do
    [ -n "$f" ] || continue
    [ "$(cd "${f%/*}" 2>/dev/null && pwd -P)" = "$ROOT/${f%/*}" ] || { failed=$((failed + 1)); continue; }
    hit="$(find -P "$f" -maxdepth 0 -type f -mmin "+$AGE" -cmin "+$AGE" -print -delete 2>/dev/null)"; rc=$?
    if [ "$rc" -ne 0 ]; then { [ -e "$f" ] || [ -L "$f" ]; } && failed=$((failed + 1)); continue; fi
    [ -n "$hit" ] || continue
    if [ ! -e "$f" ] && [ ! -L "$f" ]; then dn=$((dn + 1)); db=$((db + sz)); else failed=$((failed + 1)); fi
  done <<EOF
$(in_dir "$d")
EOF
  [ "$dn" -gt 0 ] && printf 'cleared: %s/ — %d files, %d kB\n' "$d" "$dn" "$(kb "$db")"
  n=$((n + dn)); b=$((b + db))
done
if inside .loopd/.tmp && rmdir .loopd/.tmp 2>/dev/null; then printf 'cleared: .loopd/.tmp/ — the empty directory\n'; fi
printf 'prune-scratch: %d files cleared, %d kB, %d failed · kept: %d cited, %d tracked.\n' "$n" "$(kb "$b")" "$failed" "$cited" "$tracked"
[ "$failed" -eq 0 ] || { printf 'FAILED: %d old scratch files are still there.\n' "$failed" >&2; exit 1; }
exit 0
