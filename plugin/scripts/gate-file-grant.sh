#!/usr/bin/env bash
#
# gate-file-grant.sh — may the loop merge a pull request that edits merge-gate files? The one
# reader of that grant, and the holder of the core it never covers.
#
#   gate-file-grant.sh check  --repo O/R --pr N [--bundle DIR] <gate path the PR changes>...
#   gate-file-grant.sh projects [--bundle DIR]     the projects whose mode holds the grant; 1 when none
#   gate-file-grant.sh core                        the paths no mode's grant covers
#
# `check`: no path is in CORE, owning-project.sh gives the same owners and mode at the bundle's
# committed HEAD as in its working tree, and the AUTONOMY.md resolve-autonomy.sh prints carries
# `merges-gate-files: <mode>` for that mode. No `--bundle`: $CLAUDE_PROJECT_DIR, then the first
# ancestor of $PWD that is a bundle root.
# Exit: 0 granted · 1 refused, one line saying why · 2 usage. Every unknown refuses.
# Reasoning: loopd-orchestration-cost-and-consistency/task-013. Verified by tests/subagent-merge-yolo.test.sh.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
RESOLVE_AUTONOMY="$HERE/resolve-autonomy.sh"
OWNER="$HERE/owning-project.sh"

CORE="
plugin/hooks/deny-destructive.sh
plugin/scripts/merge-permit.sh
plugin/scripts/resolve-autonomy.sh
plugin/scripts/clearance-receipt.sh
plugin/scripts/gate-file-grant.sh
plugin/scripts/owning-project.sh
plugin-yolo/companion/AUTONOMY.md
plugin-yolo/scripts/yolo-promote.sh
plugin/scripts/promote-permit.sh
plugin/scripts/commit-as.sh
plugin/scripts/well-specified.sh
plugin/scripts/yolo-clean.sh
plugin/scripts/yolo-promote-path.sh
plugin/scripts/task-owner.sh
plugin/scripts/yolo-keep-guards.sh
"

refuse() { printf '%s\n' "$1"; exit 1; }
usage() { sed -n '6,8p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

mode="${1:-}"; [ $# -gt 0 ] && shift
case "$mode" in
  check|projects) ;;
  core) [ $# -eq 0 ] || usage; grep . <<<"$CORE"; exit 0 ;;
  *) usage ;;
esac
bundle=""; repo=""; pr=""; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle|--repo|--pr)
      [ $# -ge 2 ] || usage
      case "$1" in --bundle) bundle="$2" ;; --repo) repo="$2" ;; --pr) pr="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ "$mode" = check ] || usage; paths+=("$1"); shift ;;
  esac
done
if [ "$mode" = projects ]; then
  [ -z "$repo$pr" ] || usage
else
  case "$repo" in */*) ;; *) usage ;; esac
  case "$pr" in ''|*[!0-9]*) usage ;; esac
fi
[ "$mode" != check ] || [ "${#paths[@]}" -gt 0 ] || usage

core_hit=""
for p in ${paths[@]+"${paths[@]}"}; do
  grep -qxF -- "$p" <<<"$CORE" && core_hit="${core_hit:+$core_hit }$p"
done
[ -z "$core_hit" ] || refuse "$core_hit decides the merge itself, which no mode delegates"

if [ -z "$bundle" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "${CLAUDE_PROJECT_DIR}/instance.config.json" ]; then
    bundle="$CLAUDE_PROJECT_DIR"
  else
    d="$PWD"
    while [ -n "$d" ] && [ "$d" != "/" ]; do
      [ -f "$d/instance.config.json" ] && { bundle="$d"; break; }
      d="$(dirname "$d")"
    done
  fi
fi
[ -n "$bundle" ] && [ -f "$bundle/instance.config.json" ] || \
  refuse "no bundle root resolves, so no owning project can be read"

[ -x "$RESOLVE_AUTONOMY" ] || refuse "resolve-autonomy.sh is missing, so no mode can be resolved"
autonomy_file="$("$RESOLVE_AUTONOMY" --bundle "$bundle" 2>/dev/null)" || autonomy_file=""
[ -n "$autonomy_file" ] && [ -f "$autonomy_file" ] || \
  refuse "no AUTONOMY.md — the yolo companion is not installed, so every project is \`gated\`"

[ -x "$OWNER" ] || refuse "owning-project.sh is missing, so no owning project can be resolved"
if [ "$mode" = projects ]; then
  granted="$("$OWNER" --bundle "$bundle" --modes --committed 2>/dev/null | while IFS=$'\t' read -r pmode slug; do
    grep -qFx -- "merges-gate-files: $pmode" "$autonomy_file" && printf '%s\n' "$slug"; done)"
  [ -n "$granted" ] || refuse "no project is in a mode $autonomy_file lets merge a gate-file PR"
  printf '%s\n' "$granted"; exit 0
fi
own="$("$OWNER" --bundle "$bundle" --repo "$repo" --pr "$pr" --committed 2>/dev/null)" \
  || refuse "${own:-no owning project resolves for $repo#$pr}"
[ "$("$OWNER" --bundle "$bundle" --repo "$repo" --pr "$pr" 2>/dev/null)" = "$own" ] || \
  refuse "the owners and mode of $repo#$pr in the working tree differ from the bundle's committed HEAD (\`$own\`)"
pmode="${own%%$'\t'*}"; owners="${own#*$'\t'}"

grep -qFx -- "merges-gate-files: $pmode" "$autonomy_file" || \
  refuse "project \`$owners\` is \`$pmode\` at the bundle's committed HEAD, and $autonomy_file does not let that mode merge a gate-file PR"
exit 0
