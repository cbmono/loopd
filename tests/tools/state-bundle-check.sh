#!/usr/bin/env bash
#
# state-bundle-check.sh <bundle> — the core.state local run: every ported frontmatter reader against its
# plugin/scripts/lib/state-adapters.sh adapter over one plugin/core parse, on each document under the bundle's
# projects/ and knowledge/ (deliverables/ and sources/ left out). Reads in place, writes nothing there, and
# prints counts only, never a value. Exit: 0 · 2 usage, or no Python 3.15 (plugin/scripts/loopd-python).
# Not a `*.test.sh`: it reads a live bundle. Reasoning: loopd-core task-005.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPTS="$REPO/plugin/scripts"
[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: state-bundle-check.sh <bundle>" >&2; exit 2; }
PY="$("$SCRIPTS/loopd-python" 2>/dev/null)" || { echo "state-bundle-check: no Python 3.15" >&2; exit 2; }
PYC="$(mktemp -d "${TMPDIR:-/tmp}/state-bundle-check.XXXXXX")" || exit 2
trap 'rm -rf "$PYC"' EXIT
eval "$(sed -n '/^fn() {/,/^}/p' "$REPO/tests/core-state.test.sh")"
eval "$(fn dispatch-brief.sh bash_block)"
eval "$(fn kb-apply.sh bash_head bash_field | sed 's/bash_head/kb_head/g')"
eval "$(fn ledger.sh bash_head | sed 's/bash_head/ledger_head/g')"
eval "$(fn question-sweep.sh bash_value)"
eval "$(fn reclaim-worktree.sh bash_scalar bash_list_urls)"
eval "$(fn session-handoff.sh bash_val)"
. "$SCRIPTS/lib/state-adapters.sh"
calls=0; div=0; bad=""; docs=0
cmp1() { # <label> <bash out and exit> <core out and exit>
  calls=$((calls+1)); [ "$2" = "$3" ] || { div=$((div+1)); bad="$bad $1"; }
}
while IFS= read -r d; do
  docs=$((docs+1))
  fmb="$(bash_block "$d")"; fm="$(awk 'NR==1 && $0!="---" {exit} /^---$/ {n++; if (n==2) exit; next} n==1' "$d")"
  all="$("$PY" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" state "file:$d" "text:"<(printf '%s' "$fmb") "text:"<(printf '%s' "$fm"))" || { bad="$bad core"; continue; }
  D="$(awk '/^@ /{n++} n==1' <<<"$all")"; T="$(awk '/^@ /{n++} n==2' <<<"$all")"; H="$(awk '/^@ /{n++} n==3' <<<"$all")"
  a="$(bash_block "$d"; echo "|$?")"; b="$(sa_block_strict <<<"$D"; echo "|$?")"; cmp1 block_strict "$a" "$b"
  a="$(ledger_head "$d"; echo "|$?")"; b="$(sa_block_open <<<"$D"; echo "|$?")"; cmp1 block_open "$a" "$b"
  a="$(kb_head "$d"; echo "|$?")"; b="$(sa_kb_block <<<"$D"; echo "|$?")"; cmp1 kb_block "$a" "$b"
  for k in type status provenance; do a="$(bash_field "$d" $k; echo "|$?")"; b="$(sa_kb_field $k <<<"$D"; echo "|$?")"; cmp1 kb_field "$a" "$b"; done
  a="$(bash_value "$d" status; echo "|$?")"; b="$(sa_sweep_field status <<<"$D"; echo "|$?")"; cmp1 sweep "$a" "$b"
  for k in status worktree branch session; do a="$(bash_scalar "$fmb" $k; echo "|$?")"; b="$(sa_reclaim_scalar $k <<<"$T"; echo "|$?")"; cmp1 reclaim_scalar "$a" "$b"; done
  a="$(bash_list_urls "$fmb" pr; echo "|$?")"; b="$(sa_reclaim_urls pr <<<"$T"; echo "|$?")"; cmp1 reclaim_urls "$a" "$b"
  for k in status session assignee; do a="$(bash_val $k; echo "|$?")"; b="$(sa_handoff_val $k <<<"$H"; echo "|$?")"; cmp1 handoff "$a" "$b"; done
done < <(find "$1/projects" "$1/knowledge" -name '*.md' -not -path '*/deliverables/*' -not -path '*/sources/*' 2>/dev/null)
echo "docs=$docs calls=$calls divergences=$div"
[ -z "$bad" ] || printf '%s\n' $bad | sort | uniq -c
