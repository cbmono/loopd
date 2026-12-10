#!/usr/bin/env bash
# ledger-fold.sh — moves a flat tick ledger ($AB_LEDGER) into its monthly shards ($AB_LEDGER_DIR).
#
#   ledger-fold.sh pull <root> [<remote> <branch>] [--stash]   git pull --rebase; the logs merge as a union of lines
#       (lib/union-merge.sh), a modify/delete on the flat ledger alone is folded, an add/add on a .gitattributes
#       becomes the upstream's file plus each line only the replayed commit has, anything else aborted.
#       --stash: dirty tracked paths go to a named stash entry first and come back after
#   ledger-fold.sh migrate <root>   /loopd:init: clean, unlocked, up to date ⇒ split, commit, push
#   ledger-fold.sh heal <root>      the tick: a flat file beside shards is folded and committed
#
# Exit: 0 done or nothing to do · 1 refused or a conflict, nothing changed · 2 usage · 3 pull: a rebase it did not
#       start, left alone · 4 pull refused before rebasing; migrate: not pushed · 5 pull: the stash entry is kept, named
# Month rule and reasoning: bound-loopd-dir-growth/task-004 (D4, D10); the stash: shared-bundle-two-clone-defects/task-002;
# the union: shared-bundle-two-clone-defects/task-003.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-ledger.sh" || exit 2
. "$HERE/lib/sync-report.sh" || exit 2
. "$HERE/lib/union-merge.sh" || exit 2

die() { echo "ledger-fold: $2" >&2; exit "$1"; }
[ $# -ge 2 ] || die 2 "usage: ledger-fold.sh pull|migrate|heal <root> [<remote> <branch>] [--stash]"
VERB="$1"; ROOT="$2"; shift 2
case "$VERB" in pull | migrate | heal) ;; *) die 2 "unknown verb: $VERB" ;; esac
STASH_MODE=""; STASH=""; BASE=""; NONCE=""; SLOCK=""
[ "$VERB" != pull ] || [ "${!#}" != --stash ] || { STASH_MODE=1; set -- "${@:1:$(($# - 1))}"; }
cd "$ROOT" 2>/dev/null || die 2 "no such directory: $ROOT"
[ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$(pwd -P)" ] || die 1 "$ROOT is not the top of a git work tree"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ledger-fold.XXXXXX")" || die 1 "mktemp failed"
trap finish EXIT
: >"$WORK/aside"
union_attrs "$WORK/attributes" || die 1 "could not write $WORK/attributes"
G=(-c core.attributesFile="$WORK/attributes")
trap 'exit 143' TERM; trap 'exit 130' INT; trap 'exit 129' HUP

in_rebase() { [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; }
own_rebase() { case "$(git log -g --format=%gs HEAD 2>/dev/null | grep -m1 ' (start): ')" in "$NONCE (start): "*) ;; *) return 1 ;; esac; }
has_upstream() { git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; }
dirty() { git status --porcelain --untracked-files=no 2>/dev/null; }
changed() { git diff --name-only --no-renames "$@" 2>/dev/null | LC_ALL=C sort -u; }

sync_lock() {
  local pid
  SLOCK="$(git rev-parse --git-path loopd-sync.lock)"
  if ! mkdir "$SLOCK" 2>/dev/null; then
    mkdir "$SLOCK.steal" 2>/dev/null || { SLOCK=""; return 1; }
    pid="$(cat "$SLOCK/pid" 2>/dev/null)"
    case "$pid" in "" | *[!0-9]*) pid="" ;; esac
    if [ -z "$pid" ] || kill -0 "$pid" 2>/dev/null || ! rm -rf "$SLOCK" || ! mkdir "$SLOCK" 2>/dev/null; then
      rmdir "$SLOCK.steal"; SLOCK=""; return 1
    fi
    echo $$ >"$SLOCK/pid"; rmdir "$SLOCK.steal"; return 0
  fi
  echo $$ >"$SLOCK/pid"
}

stash_take() { # <upstream sha>
  local hit s
  [ -z "$(git ls-files -u)" ] || die 4 "the tree holds a conflict — nothing stashed, nothing changed"
  changed HEAD >"$WORK/mine"; changed "HEAD...$1" >"$WORK/theirs"
  hit="$(comm -12 "$WORK/mine" "$WORK/theirs" | union_only "$WORK/attributes")"
  [ -z "$hit" ] || die 4 "uncommitted edits on $(paste -sd, - <<<"$hit" | sed 's/,/, /g'), which the upstream also changed — nothing stashed, nothing changed"
  sync_lock || die 4 "another sync holds $(git rev-parse --git-path loopd-sync.lock) — nothing stashed, nothing changed"
  BASE="$(git rev-parse HEAD)" && s="$(git stash create "$SYNC_STASH_MARK $(date -u +%Y-%m-%dT%H:%M:%SZ)")" && [ -n "$s" ] \
    && git stash store -m "$(git log -1 --format=%s "$s")" "$s" || die 4 "git stash failed — nothing changed"
  STASH="$s"
  git reset --hard --quiet || die 4 "could not set the uncommitted edits aside"
}

stash_drop() { # <sha>
  local n
  n="$(grep -n -m1 "^$1\$" <<<"$(git stash list --format=%H)" | cut -d: -f1)"
  [ -n "$n" ] && [ "$(git rev-parse --verify --quiet "stash@{$((n - 1))}")" = "$1" ] && git stash drop --quiet "stash@{$((n - 1))}" >/dev/null 2>&1
}

finish() {
  local rc=$? why=""
  trap - EXIT; trap '' TERM INT HUP
  if [ -n "$STASH" ]; then
    ! in_rebase || ! own_rebase || git rebase --abort >/dev/null 2>&1
    changed "$BASE" HEAD >"$WORK/moved"
    if in_rebase || [ -n "$(dirty)" ]; then why="the tree is not clean after the pull"
    elif [ -n "$(comm -12 "$WORK/mine" "$WORK/moved" | union_only "$WORK/attributes")" ]; then why="a path with uncommitted edits changed in the pulled commits"
    elif ! git "${G[@]}" stash apply --index --quiet "$STASH" >/dev/null 2>&1; then git reset --hard --quiet; why="git stash apply failed"; fi
    if [ -n "$why" ]; then
      echo "ledger-fold: $why — the uncommitted edits are kept in stash entry $STASH; restore them with: git stash apply --index $STASH" >&2
      rc=5
    else
      stash_drop "$STASH" || echo "ledger-fold: the uncommitted edits are restored, but stash entry $STASH could not be dropped — drop it by hand" >&2
    fi
  fi
  union_put_back "$WORK/aside"
  [ -z "$SLOCK" ] || rm -rf "$SLOCK"
  rm -rf "$WORK"
  exit "$rc"
}

assign() { # <file> [<line-numbers file>]
  local fallback
  fallback="$(cd "$AB_LEDGER_DIR" 2>/dev/null && ls [0-9][0-9][0-9][0-9]-[0-9][0-9].md 2>/dev/null | head -1)"
  fallback="${fallback%.md}"
  [ -n "$fallback" ] || fallback="$(_tick_ledger_month)" || return 1
  awk -v fb="$fallback" -v sel="${2:-}" '
    BEGIN { if (sel != "") while ((getline n < sel) > 0) want[n] = 1 }
    function own(s) { return match(s, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z/) ? substr(s, RSTART, 7) : "" }
    { l[NR] = $0; m = own($0)
      if (/^## /) head = ($0 ~ /^## [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) ? substr($0, 4, 7) : ""
      if (m == "" && /^## /) m = head
      if (m == "") m = (head != "") ? head : prev
      if (m != "") { prev = m; if (oldest == "" || m < oldest) oldest = m }
      mon[NR] = m }
    END { if (oldest == "") oldest = fb
      for (i = 1; i <= NR; i++) if (sel == "" || (i in want)) print (mon[i] != "" ? mon[i] : oldest) "\t" l[i] }' "$1"
}

stage() { # <assigned stream file>
  rm -rf "$WORK/new" && mkdir -p "$WORK/new" && : >"$WORK/skipped" && : >"$WORK/touched" || return 1
  awk -F'\t' -v dir="$AB_LEDGER_DIR" -v out="$WORK/new" -v sk="$WORK/skipped" -v tl="$WORK/touched" '
    function open(m,   f, s) { if (m in ready) return; ready[m] = 1; print m >> tl
      f = dir "/" m ".md"
      while ((getline s < f) > 0) { print s > (out "/" m ".md"); if (s ~ /^\* TICK /) seen[m SUBSEP s] = 1 }
      close(f); printf "" >> (out "/" m ".md") }
    { m = $1; s = substr($0, length(m) + 2); open(m)
      if (s ~ /^\* TICK / && (m SUBSEP s) in seen) { print s >> sk; next }
      print s >> (out "/" m ".md") }' "$1"
}

shard() { # <YYYY-MM>
  local p
  p="$(tick_ledger_shard . "$1")" && printf '%s\n' "${p#./}"
}

land() {
  local m f
  mkdir -p "$AB_LEDGER_DIR" || return 1
  while IFS= read -r m; do
    f="$(shard "$m")" && cp "$WORK/new/$m.md" "$f" && cmp -s "$WORK/new/$m.md" "$f" || return 1
  done <"$WORK/touched"
}

lines() { local f; for f; do [ ! -f "$f" ] || awk 1 "$f"; done; }

split_flat() {
  local m
  [ -f "$AB_LEDGER" ] || return 1
  [ -d "$AB_LEDGER_DIR" ] || NEWDIR=1
  cp "$AB_LEDGER" "$WORK/flat" || return 1
  assign "$WORK/flat" >"$WORK/assigned" && stage "$WORK/assigned" || return 1
  lines "$AB_LEDGER_DIR"/[0-9][0-9][0-9][0-9]-[0-9][0-9].md "$WORK/flat" | LC_ALL=C sort >"$WORK/want"
  mkdir -p "$WORK/old"
  while IFS= read -r m; do [ ! -f "$(shard "$m")" ] || cp "$(shard "$m")" "$WORK/old/"; done <"$WORK/touched"
  if land && cmp -s "$WORK/flat" "$AB_LEDGER" && rm -f "$AB_LEDGER" \
    && lines "$AB_LEDGER_DIR"/[0-9][0-9][0-9][0-9]-[0-9][0-9].md "$WORK/skipped" | LC_ALL=C sort | cmp -s - "$WORK/want"; then
    return 0
  fi
  restore "the split did not verify, or the flat file changed under it"
}

restore() { # <why>
  local m
  while IFS= read -r m; do
    if [ -f "$WORK/old/$m.md" ]; then cp "$WORK/old/$m.md" "$(shard "$m")"; else rm -f "$(shard "$m")"; fi
  done <"$WORK/touched"
  [ -z "${NEWDIR:-}" ] || rmdir "$AB_LEDGER_DIR" 2>/dev/null
  [ -f "$AB_LEDGER" ] || cp "$WORK/flat" "$AB_LEDGER"
  touched_paths | tr '\n' '\0' | xargs -0 git reset -q -- "$AB_LEDGER" >/dev/null 2>&1
  echo "ledger-fold: $1 — the ledger is restored unchanged" >&2
  return 1
}

touched_paths() { local m; while IFS= read -r m; do shard "$m"; done <"$WORK/touched"; }

fold_conflict() {
  local mod n
  for n in 2 3; do git cat-file -e ":$n:$AB_LEDGER" 2>/dev/null && mod="$n"; done
  git show ":1:$AB_LEDGER" >"$WORK/base" 2>/dev/null && git show ":$mod:$AB_LEDGER" >"$WORK/mod" 2>/dev/null || return 1
  git -c diff.noprefix=false diff --no-index --no-color --no-ext-diff -U0 -- "$WORK/base" "$WORK/mod" \
    | awk '/^@@ / { split($3, a, ","); c = substr(a[1], 2) + 0; d = (2 in a) ? a[2] + 0 : 1
                    for (i = 0; i < d; i++) print c + i }' >"$WORK/added"
  assign "$WORK/mod" "$WORK/added" >"$WORK/assigned" && stage "$WORK/assigned" && land || return 1
  awk -F'\t' -v dir="$AB_LEDGER_DIR" '{ m = $1; s = substr($0, length(m) + 2); f = dir "/" m ".md"; hit = 0
      while ((getline x < f) > 0) if (x == s) { hit = 1; break }
      close(f); if (!hit) exit 1 }' "$WORK/assigned" || return 1
  git rm --cached --quiet --ignore-unmatch -- "$AB_LEDGER" >/dev/null 2>&1 && rm -f "$AB_LEDGER" || return 1
  [ ! -s "$WORK/touched" ] || touched_paths | tr '\n' '\0' | xargs -0 git add -- || return 1
  echo $(($(wc -l <"$WORK/assigned") - $(wc -l <"$WORK/skipped"))) >>"$WORK/folded"
}

fold_attributes() {
  local st p
  git ls-files -u | awk -F'\t' '{ split($1, a, " "); s[$2] = s[$2] a[3] } END { for (k in s) print s[k] "\t" k }' |
    while IFS=$'\t' read -r st p; do
      case "$st:/$p" in 23:*/.gitattributes) ;; *) continue ;; esac
      { git cat-file blob ":2:$p" | awk 1; git cat-file blob ":3:$p" | awk 'NR == FNR { a[$0]; next } !($0 in a)' <(git cat-file blob ":2:$p") -; } >"$WORK/ga" \
        && cp "$WORK/ga" "$p" && git add -- "$p" || return 1
    done
}

only_ledger_conflict() {
  local u
  u="$(git ls-files -u | awk -F'\t' '{ split($1, a, " "); p[$2] = p[$2] a[3] } END { for (k in p) print p[k] "\t" k }')"
  [ "$u" = "$(printf '12\t%s' "$AB_LEDGER")" ] || [ "$u" = "$(printf '13\t%s' "$AB_LEDGER")" ]
}

do_pull() {
  local up
  in_rebase && die 3 "a rebase is already in progress — left alone, nothing pulled"
  git fetch --quiet "$@" >/dev/null 2>"$WORK/err" || { cat "$WORK/err" >&2; die 4 "the fetch failed — nothing changed"; }
  if [ $# -gt 0 ]; then up="$(git rev-parse --verify --quiet FETCH_HEAD)"; else up="$(git rev-parse --verify --quiet '@{u}')"; fi
  [ -n "$up" ] || die 4 "no upstream to pull — nothing changed"
  ! git merge-base --is-ancestor "$up" HEAD 2>/dev/null || return 0
  union_set_aside "$up" "$WORK/aside"
  [ -z "$STASH_MODE" ] || [ -z "$(dirty)" ] || stash_take "$up"
  NONCE="ledger-fold.sh $$.$RANDOM.$(date +%s)"
  : >"$WORK/folded"
  if ! GIT_REFLOG_ACTION="$NONCE" git "${G[@]}" -c merge.renames=false pull --rebase --quiet "$@" >/dev/null 2>"$WORK/err"; then
    in_rebase || { cat "$WORK/err" >&2; die 4 "the pull refused before rebasing — nothing changed"; }
    own_rebase || die 3 "a rebase this command did not start is in progress — left alone"
    while in_rebase; do
      if ! fold_attributes || { [ -n "$(git ls-files -u)" ] && { ! only_ledger_conflict || ! fold_conflict; }; }; then
        cat "$WORK/err" >&2
        git ls-files -u | cut -f2 | sort -u | sed 's/^/ledger-fold: conflict: /' >&2
        git rebase --abort >/dev/null 2>&1
        die 1 "a conflict this script does not fold — its rebase is aborted, nothing changed"
      fi
      if git diff --cached --quiet; then GIT_EDITOR=true git "${G[@]}" -c merge.renames=false rebase --skip >/dev/null 2>&1
      else GIT_EDITOR=true git "${G[@]}" -c merge.renames=false rebase --continue >/dev/null 2>&1; fi
      if in_rebase && [ -z "$(git ls-files -u)" ]; then
        git rebase --abort >/dev/null 2>&1
        die 1 "the rebase stopped with no conflict — aborted, nothing changed"
      fi
    done
  fi
  [ -z "$(git ls-files -u)" ] || die 1 "the tree holds a conflict after the pull — left untouched"
  [ ! -s "$WORK/folded" ] || echo "folded $(awk '{ s += $1 } END { print s }' "$WORK/folded") late line(s) from $(wc -l <"$WORK/folded" | tr -d ' ') commit(s) into $AB_LEDGER_DIR/"
}

commit_split() { # <role> <message>
  local paths=()
  git ls-files --error-unmatch -- "$AB_LEDGER" >/dev/null 2>&1 && paths+=("$AB_LEDGER")
  while IFS= read -r p; do paths+=("$p"); done < <(touched_paths)
  bash "$HERE/commit-as.sh" "$1" "$2" --stage -- "${paths[@]}" >/dev/null
}

case "$VERB" in
  pull) do_pull "$@" ;;
  heal)
    [ -f "$AB_LEDGER" ] && [ -d "$AB_LEDGER_DIR" ] || exit 0
    split_flat || die 1 "could not fold $AB_LEDGER into $AB_LEDGER_DIR/"
    commit_split project-manager "chore: fold a flat tick ledger into its monthly shards" \
      || { restore "the commit failed"; exit 1; }
    echo "folded $AB_LEDGER into $(wc -l <"$WORK/touched" | tr -d ' ') shard(s)" ;;
  migrate)
    [ -f "$AB_LEDGER" ] || exit 0
    [ ! -e "$AB_LOCK" ] || die 1 "the tick lock is held ($AB_LOCK) — not migrating $AB_LEDGER"
    [ -z "$(git status --porcelain --untracked-files=no)" ] || die 1 "tracked files are uncommitted — not migrating $AB_LEDGER"
    if has_upstream; then
      bash "$HERE/ledger-fold.sh" pull . >/dev/null || die 1 "the pull failed — not migrating $AB_LEDGER"
      [ "$(git rev-list --count 'HEAD..@{u}' 2>/dev/null)" = 0 ] || die 1 "the branch is behind its upstream — not migrating $AB_LEDGER"
      [ -f "$AB_LEDGER" ] || { echo "keep $AB_LEDGER_DIR/ (migrated by another clone)"; exit 0; }
    fi
    split_flat || die 1 "could not split $AB_LEDGER"
    commit_split human "chore: split the tick ledger into monthly shards" \
      || { restore "the commit failed"; exit 1; }
    echo "split $AB_LEDGER into $(wc -l <"$WORK/touched" | tr -d ' ') monthly shard(s) and committed it"
    if has_upstream; then bash "$HERE/push-commit.sh" . || exit 4; fi ;;
esac
