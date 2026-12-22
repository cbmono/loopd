#!/usr/bin/env bash
#
# merge-permit.sh — may THIS pull request be merged from inside THIS bundle, right now?
# The policy half of `deny-destructive.sh`'s `subagent_merge` rule; the hook owns the
# command SHAPE and this owns the mode, the owning project, the role and the receipt.
#
#   merge-permit.sh --bundle DIR --repo O/R --pr N --head SHA --role <plugin>:project-manager
#
# Exit: 0 permits, silently · 1 refuses, printing one line saying why · 2 usage, which
# also refuses. Every unknown is a refusal — that is the whole design. Step 7 is the one
# host read: each `requiredReviewers` login's pass at --head (review-next.sh --verdict).
# Reasoning: ai-bridge-v3/task-044. Verified by tests/subagent-merge-yolo.test.sh.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
RESOLVE_AUTONOMY="$HERE/resolve-autonomy.sh"
RECEIPT="$HERE/clearance-receipt.sh"
HOLD="$HERE/merge-hold.sh"
DEPS="$HERE/dependent-prs.sh"
OWNER="$HERE/owning-project.sh"
GRANT="$HERE/gate-file-grant.sh"
NEXT="$HERE/review-next.sh"
REVIEWER="$HERE/resolve-reviewer.sh"

# The tick, and nothing else. `review-clearance.sh` exit 0 is precondition 2's first half
# and the qa-reviewer earns one on nearly every reviewed PR, so without this a
# software-engineer in a delegated project could merge its own pull request.
# EXACT `<this plugin>:project-manager`: never `${role##*:}`, which admits any prefix,
# and never the bare name, which any user-level agent file can claim (loopd/task-015).
MERGER_ROLE="project-manager"
# shellcheck source=plugin-name.sh
. "$HERE/plugin-name.sh" 2>/dev/null
MERGER_TYPE="${PLUGIN_NAME:+$PLUGIN_NAME:$MERGER_ROLE}"

refuse() { printf '%s\n' "$1"; exit 1; }

bundle=""; repo=""; pr=""; head=""; role=""
while [ $# -gt 0 ]; do
  # A bare trailing flag leaves one argument, and `shift 2` then FAILS WITHOUT SHIFTING —
  # with no `set -e` that spins this loop forever (resolve-autonomy.sh carries the same guard).
  case "$1" in --*) [ $# -ge 2 ] || { echo "merge-permit: $1 needs a value" >&2; exit 2; } ;; esac
  case "$1" in
    --bundle) bundle="${2:-}"; shift 2 ;;
    --repo)   repo="${2:-}";   shift 2 ;;
    --pr)     pr="${2:-}";     shift 2 ;;
    --head)   head="${2:-}";   shift 2 ;;
    --role)   role="${2:-}";   shift 2 ;;
    *) echo "merge-permit: unexpected argument $1" >&2; exit 2 ;;
  esac
done
[ -n "$bundle" ] && [ -n "$repo" ] && [ -n "$pr" ] && [ -n "$head" ] || {
  echo "merge-permit: --bundle, --repo, --pr and --head are all required" >&2; exit 2; }
[ -f "$bundle/instance.config.json" ] || {
  echo "merge-permit: $bundle is not a bundle root" >&2; exit 2; }
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || refuse "--match-head-commit must be the head's full 40-character lowercase sha"

[ -n "$MERGER_TYPE" ] && [ "$role" = "$MERGER_TYPE" ] || \
  refuse "the merge is delegated to the \`${MERGER_TYPE:-<plugin>:$MERGER_ROLE}\` tick, and this caller is \`${role:-the main thread}\`"

# 1. Is delegated autonomy installed at all, and where is the file that defines the modes?
[ -x "$RESOLVE_AUTONOMY" ] || refuse "resolve-autonomy.sh is missing, so no mode can be resolved"
autonomy_file="$("$RESOLVE_AUTONOMY" --bundle "$bundle" 2>/dev/null)" || autonomy_file=""
[ -n "$autonomy_file" ] && [ -f "$autonomy_file" ] || \
  refuse "no AUTONOMY.md — the yolo companion is not installed, so every project is \`gated\`"

# 2. Which project owns this PR? Read from the BUNDLE's task documents — a pull request
# cannot raise the autonomy of the project reviewing it. owning-project.sh is the one resolver.
[ -x "$OWNER" ] || refuse "owning-project.sh is missing, so no owning project can be resolved"
own="$("$OWNER" --bundle "$bundle" --repo "$repo" --pr "$pr" 2>/dev/null)" \
  || refuse "${own:-no owning project resolves for $repo#$pr}"
mode="${own%%$'\t'*}"; owners="${own#*$'\t'}"

# 2b. A slice PR (SCHEMA.md → "Slice PRs"): the committed task's mapping is complete, the PR is
# bound to a slice, the mapping is the one recorded at the first binding, and the body was read
# as that slice against it. A task naming the PR in either copy counts, and either copy carrying
# `pr_criteria:` makes it a slice PR; a task with none passes no hash, exactly as before.
map=()
SLICEMAP="$HERE/slice-map.sh"
tasks="$( { "$OWNER" --bundle "$bundle" --repo "$repo" --pr "$pr" --tasks
             "$OWNER" --bundle "$bundle" --repo "$repo" --pr "$pr" --tasks --committed; } 2>/dev/null | LC_ALL=C sort -u)"
[ -n "$tasks" ] || refuse "no task document names $repo#$pr, so its slice cannot be read"
while IFS= read -r t; do
  [ -n "$t" ] || continue
  [ -x "$SLICEMAP" ] || refuse "slice-map.sh is missing, so the slice of $repo#$pr cannot be read"
  committed_doc="$(git -C "$bundle" show "HEAD:./$t" 2>/dev/null)" || committed_doc=""
  tf="$(mktemp "${TMPDIR:-/tmp}/merge-permit.XXXXXX")" || refuse "cannot read the slice mapping of $t"
  printf '%s\n' "$committed_doc" > "$tf"
  live=3; [ -f "$bundle/$t" ] && { "$SLICEMAP" hash "$bundle/$t" >/dev/null 2>&1; live=$?; }
  "$SLICEMAP" hash "$tf" >/dev/null 2>&1; com=$?
  [ "$live" -ne 3 ] || [ "$com" -ne 3 ] || { rm -f "$tf"; continue; }
  [ "$com" -ne 3 ] || { rm -f "$tf"; refuse "$t splits its criteria across slices, and its committed copy carries no pr_criteria"; }
  [ "$(printf '%s\n' "$tasks" | grep -c .)" -eq 1 ] || { rm -f "$tf"; refuse "$repo#$pr is named by several tasks and $t splits its criteria across slices"; }
  why="$("$SLICEMAP" check "$tf" 2>&1)" || { rm -f "$tf"; refuse "$t: ${why:-its pr_criteria cannot be read}"; }
  slice="$("$SLICEMAP" slice "$tf" "$repo#$pr" 2>&1)" || { rm -f "$tf"; refuse "$t: $slice"; }
  h="$("$SLICEMAP" hash "$tf" 2>/dev/null)"; base="$("$SLICEMAP" baseline "$tf" 2>/dev/null)"; rm -f "$tf"
  [ -n "$h" ] || refuse "$t: its pr_criteria cannot be hashed"
  [ "$base" = "$h" ] || refuse "$t: pr_criteria is $h, and the hash recorded at the first slice binding is ${base:-absent}; the owner merges"
  map=(--map "$h.$slice")
done <<<"$tasks"

# 3. Does that mode DELEGATE THE MERGE, per the capability file itself? Nothing in the
# call, the environment or the PR can assert it.
defines_merge=""
if grep -qiE "^#+[[:space:]]*Mode:[[:space:]]*\`?$mode\`?[[:space:]]*$" "$autonomy_file"; then
  grep -qiE "^#+[[:space:]]*Merge under[[:space:]]*\`?$mode\`?[[:space:]]*$" "$autonomy_file" && defines_merge=yes
fi
[ -n "$defines_merge" ] || \
  refuse "project \`$owners\` is \`$mode\`, and $autonomy_file does not define that mode as delegating the merge — the human merges"

# 4. The clearance record, read offline, at this exact head. A line naming a merge with no
# review at this head (last-round, qa-zero, zero-zero) counts only for `yolo`. `--criteria`:
# the PR body's tally carries no ✗ (AUTONOMY.md precondition 3), and an older pass with no count holds.
[ -x "$RECEIPT" ] || refuse "clearance-receipt.sh is missing, so no clearance record can be read"
unrev=(); [ "$mode" = yolo ] && unrev=(--unreviewed)
receipt_err="$("$RECEIPT" verify ${unrev[@]+"${unrev[@]}"} ${map[@]+"${map[@]}"} --criteria --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>&1)" \
  || refuse "${receipt_err:-no clearance record for $repo#$pr at $head}"

# 4b. A receipt naming GATE_FILES paths is the gate-file merge (AUTONOMY.md, "A gate-file PR").
if gate_paths="$("$RECEIPT" gate-files --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>/dev/null)"; then
  [ -x "$GRANT" ] || refuse "gate-file-grant.sh is missing, so the gate-file merge cannot be decided"
  gp=(); while IFS= read -r g; do gp+=("$g"); done <<<"$gate_paths"
  grant_err="$("$GRANT" check --bundle "$bundle" --repo "$repo" --pr "$pr" "${gp[@]}" 2>/dev/null)" \
    || refuse "$repo#$pr edits merge-gate files — ${grant_err:-gate-file-grant.sh could not answer}; the human merges"
fi

# 5. No live role session and no hand-off open at this head (AUTONOMY.md precondition 6).
[ -x "$HOLD" ] || refuse "merge-hold.sh is missing, so no session or hand-off hold can be read"
hold_err="$("$HOLD" verify --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>&1)" \
  || refuse "${hold_err:-no merge-hold.sh line for $repo#$pr at $head}"

# 6. No open PR based on its head branch, and no unknown read of one (AUTONOMY.md precondition 7).
[ -x "$DEPS" ] || refuse "dependent-prs.sh is missing, so no dependent-PR hold can be read"
deps_err="$("$DEPS" verify --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>&1)" \
  || refuse "${deps_err:-no dependent-prs.sh line for $repo#$pr at $head}"

# 7. Each `requiredReviewers` login passed at exactly this head, read from the host now
# (AUTONOMY.md, "Merge under `yolo`", precondition 2). No receipt stands in for it.
[ -x "$REVIEWER" ] && [ -x "$NEXT" ] || refuse "resolve-reviewer.sh or review-next.sh is missing, so no required reviewer can be read"
# The live config and the committed one both count, so an uncommitted edit cannot drop a login.
logins="$(bash "$REVIEWER" --instance "$bundle" --required "$repo" 2>/dev/null)"; rrc=$?
case "$rrc" in 0|1) ;; *) refuse "whether a required reviewer applies to $repo is unreadable (resolve-reviewer.sh exit $rrc)" ;; esac
committed=""
command -v git >/dev/null 2>&1 || refuse "git is not installed, so the committed config cannot be read"
if ! git -C "$bundle" rev-parse --git-dir >/dev/null 2>&1; then
  d="$bundle"
  while [ -n "$d" ] && [ "$d" != / ]; do
    [ ! -e "$d/.git" ] && [ ! -L "$d/.git" ] || refuse "$d/.git is there and git cannot read it, so the committed config cannot be read"
    d="$(dirname "$d")"
  done
else
  git -C "$bundle" rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 || refuse "the bundle has no readable HEAD, so its committed config cannot be read"
  tracked="$(git -C "$bundle" ls-tree HEAD -- ./instance.config.json 2>/dev/null)" || refuse "the committed config of the bundle is unreadable"
  [ -z "$tracked" ] || committed="$(git -C "$bundle" show HEAD:./instance.config.json 2>/dev/null)" \
    || refuse "the committed config of the bundle is unreadable"
fi
if [ -n "$committed" ]; then
  cdir="$(mktemp -d "${TMPDIR:-/tmp}/merge-permit.XXXXXX")" || refuse "the committed config cannot be read"
  printf '%s\n' "$committed" > "$cdir/instance.config.json"
  more="$(bash "$REVIEWER" --instance "$cdir" --required "$repo" 2>/dev/null)"; crc=$?; rm -rf "$cdir"
  case "$crc" in 0) logins="$(printf '%s\n%s\n' "$logins" "$more" | grep . | LC_ALL=C sort -u)" ;; 1) ;;
    *) refuse "whether the committed config requires a reviewer on $repo is unreadable (resolve-reviewer.sh exit $crc)" ;; esac
fi
[ -n "$logins" ] || exit 0
host_read() { # <api path> -> its pages; exit gh's, 137 past 10 s (SIGKILL: gh ignores SIGALRM)
  local f child dog rc=0
  f="$(mktemp "${TMPDIR:-/tmp}/merge-permit.XXXXXX")" || return 1
  gh api "$1" --paginate >"$f" 2>/dev/null </dev/null & child=$!
  perl -e 'sleep shift; kill 9, shift' 10 "$child" >/dev/null 2>&1 & dog=$!
  wait "$child" || rc=$?
  kill "$dog" 2>/dev/null; wait "$dog" 2>/dev/null
  [ "$rc" = 0 ] && cat "$f"
  rm -f "$f"
  return "$rc"
}
unread() { # <what> <gh exit>
  case "$2" in
    137) refuse "$1 of $repo#$pr did not arrive within 10 s, so no required verdict can be read; the owner merges" ;;
    4) refuse "gh is not authenticated, so $1 of $repo#$pr is unreadable and no required verdict can be read" ;;
    *) refuse "$1 of $repo#$pr is unreadable (gh exit $2), so no required verdict can be read" ;;
  esac
}
command -v gh >/dev/null 2>&1 || refuse "gh is not installed, so no required verdict on $repo#$pr can be read"
pull="$(host_read "repos/$repo/pulls/$pr")" || unread "the pull request" $?
author="$(jq -r '.user.login // "" | ascii_downcase | sub("\\[bot\\]$"; "")' <<<"$pull" 2>/dev/null)"
[ -n "$author" ] || refuse "the author of $repo#$pr is unreadable, so no required verdict can be judged"
revs="$(host_read "repos/$repo/pulls/$pr/reviews?per_page=100")" || unread "the reviews" $?
for l in $logins; do
  [ "$l" != "$author" ] || refuse "required reviewer $l is the author of $repo#$pr, and an author never reviews its own PR; the owner merges"
  v="$(printf '%s' "$revs" | bash "$NEXT" --verdict "$l" "$head" 2>/dev/null)" || refuse "the reviews of $repo#$pr are not review pages"
  IFS=$'\t' read -r vs _ vc _ <<<"$v"
  case "$vs" in
    pass) ;;
    none) refuse "$repo#$pr has no verdict from required reviewer $l; a yolo merge needs its pass at ${head:0:7}" ;;
    older) refuse "the latest verdict of required reviewer $l is on ${vc:0:7}, not the head ${head:0:7}" ;;
    changes) refuse "required reviewer $l requested changes at ${head:0:7}" ;;
    tie) refuse "two verdicts of required reviewer $l share one submitted_at, so neither is its latest" ;;
    *) refuse "the verdict of required reviewer $l is unreadable" ;;
  esac
done

exit 0
