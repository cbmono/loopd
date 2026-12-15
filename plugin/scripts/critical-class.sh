#!/usr/bin/env bash
#
# critical-class.sh — which critical classes a loop-merged gate-file PR touches (loopd-core D283, D285).
#   critical-class.sh --repo O/R --pr N --head SHA [--bundle DIR]   one line: classes comma-joined, `-` none, `unknown` a failed read
#   critical-class.sh paths <path>...                               the same line for these paths, offline
#   critical-class.sh map                                           the default map, `<class> TAB <path>`; `-` is non-critical
# Gate paths come from clearance-receipt.sh gate-files, offline; other paths from `gh pr diff --name-only`
# under a 10 s bound, read only when config `criticalClasses` adds a glob. A gate path no map line names is
# critical (availability). Config only adds classes, never removes one. Exit: 0 printed · 2 usage.
# Verified by tests/critical-class.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2

# The default map
MAP="-	plugin/data/verbs.tsv
-	plugin/scripts/design-inputs.sh
-	plugin/scripts/concern-class.sh
-	plugin/scripts/verified-facts.sh
-	plugin/scripts/well-specified.sh
-	plugin/scripts/forge-cache.sh
-	plugin/scripts/forge-pr.sh
-	plugin/scripts/pr-states.sh
-	plugin/scripts/dependent-prs.sh
-	plugin/scripts/plugin-name.sh
-	plugin/scripts/slack-state.sh
-	plugin/scripts/pid_alive.py
-	plugin/scripts/prompt_pending.py
-	plugin/scripts/transport_error.py
-	plugin/scripts/handoff-evidence.py
-	plugin/scripts/lib/critique-receipt.sh
-	plugin/scripts/lib/owner-rule.awk
-	plugin/tick-steps/step-4-advance.md
personal-data	plugin/data/banned-words.txt
personal-data	plugin/scripts/wording-notes.sh
personal-data	plugin/scripts/pr-body-clearance.sh
secrets-auth-gates	plugin/hooks/deny-destructive.sh
secrets-auth-gates	plugin/scripts/owner-gate.sh
secrets-auth-gates	plugin/scripts/task-owner.sh
secrets-auth-gates	plugin/scripts/merge-permit.sh
secrets-auth-gates	plugin/scripts/merge-queue.sh
secrets-auth-gates	plugin/scripts/merge-hold.sh
secrets-auth-gates	plugin/scripts/promote-permit.sh
secrets-auth-gates	plugin/scripts/yolo-default.sh
secrets-auth-gates	plugin/scripts/yolo-keep-guards.sh
secrets-auth-gates	plugin/scripts/yolo-clean.sh
secrets-auth-gates	plugin/scripts/yolo-promote-path.sh
secrets-auth-gates	plugin-yolo/scripts/yolo-promote.sh
secrets-auth-gates	plugin/scripts/required-checks.sh
secrets-auth-gates	plugin/scripts/review-clearance.sh
secrets-auth-gates	plugin/scripts/review-next.sh
secrets-auth-gates	plugin/scripts/pr-verdict-clearance.sh
secrets-auth-gates	plugin/scripts/gate-file-grant.sh
secrets-auth-gates	plugin/scripts/resolve-autonomy.sh
secrets-auth-gates	plugin/scripts/commit-as.sh
secrets-auth-gates	plugin/scripts/decision-stamp.sh
secrets-auth-gates	plugin/scripts/fold-answers.sh
secrets-auth-gates	plugin/scripts/clearance-receipt.sh
secrets-auth-gates	plugin/scripts/owning-project.sh
secrets-auth-gates	plugin/scripts/critical-class.sh
spend	plugin/scripts/resolve-config.sh
spend	plugin/scripts/qa-dispatch.sh
spend	plugin/scripts/stall-counter.sh
spend	plugin/scripts/review-rounds.sh
spend	plugin/scripts/resolve-review-config.sh
spend	plugin/scripts/resolve-reviewer.sh
availability	plugin/.claude-plugin/plugin.json
availability	.claude-plugin/marketplace.json
availability	plugin/scripts/loopd-python
availability	plugin/scripts/core-shim.sh
availability	plugin/scripts/core-shadow.sh
availability	plugin/core/
availability	plugin/scripts/agent-sessions.sh
availability	plugin/scripts/agent-sessions-classify.py
availability	plugin/scripts/session-handoff.sh
availability	plugin/scripts/check-dispatch.sh
availability	plugin/scripts/step4-hold.sh
availability	plugin/scripts/bundle-paths.sh
availability	plugin/scripts/lib/tick-ledger.sh
availability	plugin/scripts/lib/bounded-git.sh
availability	plugin/scripts/lib/core-state.sh
availability	plugin/scripts/lib/state-adapters.sh
availability	plugin-yolo/companion/AUTONOMY.md
availability	tests/prompt-budget.test.sh"

usage() { sed -n '3,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

class_of() { # <path> -> its default class
  local k p
  while IFS=$'\t' read -r k p; do
    case "$p" in */) [ "${1#"$p"}" != "$1" ] && { echo "$k"; return; } ;; *) [ "$1" = "$p" ] && { echo "$k"; return; } ;; esac
  done <<<"$MAP"
  echo availability
}

added() { # <bundle> -> `<class> TAB <glob>` per config criticalClasses entry
  local j
  j="$(bash "$HERE/resolve-config.sh" --instance "$1" --json criticalClasses 2>/dev/null)" || return 0
  jq -r 'to_entries[] | select(.key | test("^[a-z][a-z0-9-]*$")) | .key as $k
         | (.value | if type == "array" then .[] else empty end) | select(type == "string" and length > 0) | "\($k)\t\(.)"' <<<"$j" 2>/dev/null
}

classify() { # <bundle or empty> <gate paths> <other paths or `!` unread> -> the line
  local p k g out="" globs=""
  [ -z "$1" ] || globs="$(added "$1")"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    k="$(class_of "$p")"; [ "$k" = - ] || out="$out$k"$'\n'
  done <<<"$2"
  [ "$3" != '!' ] || out="${out}unknown"$'\n'
  while IFS=$'\t' read -r k g; do
    [ -n "$g" ] || continue
    while IFS= read -r p; do
      [ -n "$p" ] && [ "$p" != '!' ] && [[ "$p" == $g ]] && out="$out$k"$'\n'
    done <<<"$(printf '%s\n%s' "$2" "$3")"
  done <<<"$globs"
  out="$(printf '%s' "$out" | sed '/^$/d' | LC_ALL=C sort -u | paste -sd, -)"
  printf '%s\n' "${out:--}"
}

case "${1:-}" in
  map) [ $# -eq 1 ] || usage; printf '%s\n' "$MAP"; exit 0 ;;
  paths) shift; classify "" "$(printf '%s\n' "$@")" ""; exit 0 ;;
esac
repo=""; pr=""; head=""; bundle="${CLAUDE_PROJECT_DIR:-$PWD}"
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
    --pr) [ $# -ge 2 ] || usage; pr="$2"; shift 2 ;;
    --head) [ $# -ge 2 ] || usage; head="$2"; shift 2 ;;
    --bundle) [ $# -ge 2 ] || usage; bundle="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ "$pr" =~ ^[0-9]+$ ]] && [ -n "$head" ] || usage
gates="$(bash "$HERE/clearance-receipt.sh" gate-files --bundle "$bundle" --repo "$repo" --pr "$pr" --head "$head" 2>/dev/null)" \
  || { echo unknown; exit 0; }
other=""
if [ -n "$(added "$bundle")" ]; then
  other="$(perl -e 'alarm shift; exec @ARGV or exit 127' 10 gh pr diff "$pr" --repo "$repo" --name-only 2>/dev/null </dev/null)" || other='!'
  [ -n "$other" ] || other='!'
fi
classify "$bundle" "$gates" "$other"
