#!/usr/bin/env bash
# tick-end.sh — step 8's ordering. `close`: tick-outcome.sh, `tick-delta.sh record --close`, a commit by path (knowledge/
# paths through kb-sync.sh when it mounts one), the pull (a still-dirty tree through a stash), a push, one re-pull and retry.
#   tick-end.sh close --tick ISO --summary TEXT [--message MSG] [--tokens N --tools N --duration-ms N] [--dry-run] [--instance DIR] [-- <path>...]
#   tick-end.sh render [--instance DIR] [-- <build-awaiting.sh argument>...] | record [--dry-run] [--instance DIR]
# init-bundle.sh's owed stamp paths (git-path loopd-stamp-owed) join the close. After the pull, close renders AWAITING.md
# --carry (lib/rerender-awaiting.sh rr_owed: its task docs and .merged-read/owed --touched), so a skipped render half
# still moves the page; a failed render is a `partial:` line. `record`, after the render: awaiting-core.sh, detached, then `tick-delta.sh record`. --dry-run closes and commits, never pulls, pushes or records.
# `render`: build-awaiting.sh, write-snapshot.sh --quiet, metrics.sh, then unless `board` is false build-board.sh --standalone and its BOARD: lines.
# close exit: 0 closed, committed, pushed or no remote · 1 record --close refused, nothing written · 2 no close line
#   written · 3 the commit failed, close line written · 4 a pull conflict, rebase aborted, not pushed · 5 the push
#   was rejected twice · 6 the rest landed but a `partial:` line names a step that did not · 9 usage. Every
#   `partial:` line is printed before any exit after the first step.
# The close commits .loopd/review-ledger/ and the untracked drafts its proposed.txt names unless the harvest lock is held;
# after a committed close whose facts name a merge, review-harvest.sh starts detached, never awaited, its exit ignored.
# render exit: 0 always, each failed step a line · record exit: 0 recorded or skipped · 2 not recorded, carry on · 9 usage. Reasoning: loopd-orchestration-cost-and-consistency/task-006, tick-cost-reduction/task-001.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/lib/sync-report.sh" || exit 9

usage() { sed -n '4,5p' "$0" | sed 's/^# *//' >&2; exit 9; }
verb="${1:-}"; [ $# -gt 0 ] && shift
case "$verb" in close|render|record) ;; *) usage ;; esac
inst="."; tick=""; summary=""; summary_set=0; msg=""; dry=0; usage_args=(); paths=(); aw=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--tick|--summary|--message|--tokens|--tools|--duration-ms)
      [ $# -ge 2 ] || { echo "tick-end: $1 needs a value" >&2; exit 9; }
      [ "$verb" = close ] || [ "$1" = --instance ] || usage ;;
  esac
  case "$1" in
    --instance) inst="$2"; shift 2 ;;
    --tick) tick="$2"; shift 2 ;;
    --summary) summary="$2"; summary_set=1; shift 2 ;;
    --message) msg="$2"; shift 2 ;;
    --tokens|--tools|--duration-ms) usage_args+=("$1" "$2"); shift 2 ;;
    --dry-run) [ "$verb" != render ] || usage; dry=1; shift ;;
    --) shift; case "$verb" in close) paths=("$@") ;; render) aw=("$@") ;; *) usage ;; esac; break ;;
    *) usage ;;
  esac
done
[ -d "$inst" ] || { echo "tick-end: no such instance directory: $inst" >&2; exit 9; }
inst="$(cd "$inst" && pwd -P)"

if [ "$verb" = render ]; then
  cd "$inst" || exit 9
  . "$HERE/bundle-paths.sh" || exit 9
  step() { local name="$1" out rc; shift; out="$("$@" 2>&1)"; rc=$?
    [ -z "$out" ] || printf '%s\n' "$out"
    [ "$rc" -eq 0 ] || echo "$name: exit $rc${out:+ — $(printf '%s' "$out" | tail -n1)}"; }
  step build-awaiting bash "$HERE/build-awaiting.sh" ${aw[@]+"${aw[@]}"}
  step snapshot bash "$HERE/write-snapshot.sh" --quiet
  out="$(bash "$HERE/metrics.sh" . 2>&1)" || echo "metrics: exit $? — $(printf '%s' "$out" | tail -n1)"
  ! grep -q '"board"[[:space:]]*:[[:space:]]*false' instance.config.json 2>/dev/null || exit 0
  out="$(bash "$HERE/build-board.sh" --standalone 2>&1)" || { echo "BOARD: not rendered — $(printf '%s' "$out" | tail -n1)"; exit 0; }
  grep -q '^build-board: wrote ' <<<"$out" || exit 0
  echo "BOARD: rendered $inst/$AB_BOARD_DIR/board.html"
  src="$(bash "$HERE/resolve-config.sh" --source boardArtifactUrl 2>/dev/null)" || exit 0
  [ "${src%%[[:space:]]*}" != local ] || echo "BOARD: run /loopd:board publish to refresh the published page"
  exit 0
fi

if [ "$verb" = record ]; then
  [ "$dry" -eq 0 ] || { echo "record: skipped (dry run)"; exit 0; }
  nohup bash "$HERE/awaiting-core.sh" "$inst" </dev/null >/dev/null 2>&1 &
  out="$(bash "$HERE/tick-delta.sh" record --instance "$inst" 2>&1)" || { echo "record: not recorded — $(printf '%s' "$out" | tail -n1)"; exit 2; }
  echo "record: fingerprint recorded"; exit 0
fi

[ -n "$tick" ] && [ "$summary_set" -eq 1 ] || usage
partial=(); merged=0; committed=0
harvest() { [ "$committed" -eq 1 ] && [ "$dry" -eq 0 ] && [ "$merged" -gt 0 ] || return 0
  nohup bash "$HERE/review-harvest.sh" --instance "$inst" </dev/null >/dev/null 2>&1 & }
flush() { local p; for p in ${partial[@]+"${partial[@]}"}; do echo "partial: $p"; done; }
bail() { flush; harvest; unpushed_line "$inst"; exit "$1"; }
out="$(bash "$HERE/tick-outcome.sh" --tick "$tick" --instance "$inst" 2>&1)"
case "$out" in " · facts: "*) echo "OUTCOME: ${out# · facts: }"
  merged="$(sed -n 's/.* merged=\([0-9][0-9]*\).*/\1/p' <<<"$out" | head -n1)"; merged="${merged:-0}" ;; *) partial+=("tick-outcome.sh — $(printf '%s' "$out" | tail -n1)") ;; esac

out="$(bash "$HERE/tick-delta.sh" record --close "$summary" --tick "$tick" --instance "$inst" ${usage_args[@]+"${usage_args[@]}"} 2>&1)"; rc=$?
printf '%s\n' "$out"
case "$rc" in 0) ;; 1) bail 1 ;; *) bail 2 ;; esac
ledger="${out##* — commit }"
[ "$ledger" != "$out" ] && [ -n "$ledger" ] || { echo "tick-end: record --close named no ledger file"; bail 2; }
msg="${msg:-chore(tick): close $tick}"

owed="$(cd "$inst" && git rev-parse --path-format=absolute --git-path loopd-stamp-owed 2>/dev/null)" || owed=""
if [ "$dry" -eq 0 ] && [ -s "$owed" ]; then
  while IFS= read -r p; do
    case "$p" in knowledge/*) paths+=("$p") ;; ?*) [ -z "$(git -C "$inst" status --porcelain -- "$p")" ] || paths+=("$p") ;; esac
  done <"$owed"
fi
kb=(); own=("$ledger")
for p in ${paths[@]+"${paths[@]}"}; do
  case "$p" in knowledge/*|./knowledge/*) kb+=("$p") ;; *) [ "$p" = "$ledger" ] || own+=("$p") ;; esac
done
if [ "${#kb[@]}" -gt 0 ]; then
  if [ "$dry" -eq 1 ]; then partial+=("knowledge/ paths left uncommitted (dry run): ${kb[*]}")
  else
    out="$(bash "$HERE/kb-sync.sh" --instance "$inst" commit --message "$msg" --role project-manager -- "${kb[@]}" 2>&1)"; rc=$?
    case "$rc" in
      0) echo "knowledge: committed ${#kb[@]} path(s)" ;;
      3) own+=("${kb[@]}") ;;
      *) partial+=("kb-sync.sh commit exited $rc — $(printf '%s' "$out" | tail -n1)") ;;
    esac
  fi
fi
if [ ! -d "$inst/.loopd/.review-harvest.lock" ]; then
  [ -z "$(git -C "$inst" status --porcelain -- .loopd/review-ledger 2>/dev/null)" ] || own+=(.loopd/review-ledger)
  while IFS= read -r p; do own+=("$p"); done < <(cut -f4 "$inst/.loopd/review-ledger/proposed.txt" 2>/dev/null \
    | grep -E '^projects/[A-Za-z0-9._-]+/tasks/[A-Za-z0-9._-]+\.md$' | sort -u \
    | while IFS= read -r p; do [ "$(git -C "$inst" status --porcelain --untracked-files=all -- "$p" 2>/dev/null | cut -c1-2)" != "??" ] || echo "$p"; done)
fi
out="$( cd "$inst" && bash "$HERE/commit-as.sh" project-manager "$msg" --stage -- "${own[@]}" 2>&1 )" \
  || { echo "tick-end: the commit failed — $(printf '%s' "$out" | tail -n1); $ledger holds the close line, uncommitted"; bail 3; }
echo "committed: ${own[*]}"; committed=1
[ -z "$owed" ] || [ "$dry" -eq 1 ] || rm -f "$owed"

awaiting() {
  local out rc
  out="$( . "$HERE/lib/rerender-awaiting.sh" && cd "$inst" && rr_owed "$inst" "$HERE" ${paths[@]+"${paths[@]}"} 2>&1 )"; rc=$?
  [ "$rc" -eq 0 ] || partial+=("awaiting: carry render exit $rc — $(printf '%s' "$out" | tail -n1)")
}
report() { awaiting; flush; harvest; [ "${#partial[@]}" -eq 0 ] || exit 6; exit 0; }
if [ "$dry" -eq 1 ]; then echo "sync: skipped (dry run) — committed locally, nothing pushed"; report; fi
git -C "$inst" remote get-url origin >/dev/null 2>&1 || report
branch="$(git -C "$inst" symbolic-ref --short HEAD 2>/dev/null)" || { echo "tick-end: HEAD is detached — nothing pushed"; bail 5; }

conflict() {
  local st; st="$(git -C "$inst" status --porcelain --untracked-files=no 2>/dev/null)"
  grep -E '^(U.|.U|AA|DD) ' <<<"$st" | cut -c4- | sed 's/^/conflict: /'
  ! grep -qE '^(U.|.U|AA|DD) ' <<<"$st"
}
pull() {
  out="$(bash "$HERE/ledger-fold.sh" pull "$inst" origin "$branch" --stash 2>&1)"; rc=$?
  case "$rc" in
    0) echo "pull: synced"; [ -z "$out" ] || printf '%s\n' "$out" ;;
    4) echo "pull: refused before rebasing — sync one-way"; printf '%s\n' "$out" | sed 's/^/  /' ;;
    5) echo "pull: the uncommitted edits were not restored"; printf '%s\n' "$out" | sed 's/^/  /'
       partial+=("$(printf '%s' "$out" | tail -n1)") ;;
    *) printf '%s\n' "$out"; echo "stop: the pull stopped (ledger-fold.sh exit $rc) — committed locally, nothing pushed"; bail 4 ;;
  esac
  conflict || { echo "stop: the tree is conflicted after the pull — nothing pushed"; bail 4; }
}
push() { git -C "$inst" push --quiet origin "$branch" >/dev/null 2>&1; }
pull
if ! push; then
  echo "push: rejected — re-pulling once"
  pull
  push || { echo "push: rejected twice — committed locally, nothing pushed; never force"; bail 5; }
fi
echo "push: pushed $branch"
report
