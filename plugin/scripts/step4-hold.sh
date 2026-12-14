#!/usr/bin/env bash
#
# step4-hold.sh — the one writer of a transient step-4 hold mark, which tick-delta.sh check wakes on.
#
#   Usage: step4-hold.sh set|clear <kind> <key> [--instance <bundle>]
#     unread <owner>/<repo>#<n>   review-next.sh's read failures: due at once, the 2nd set in a row is the human's
#     quota <owner>/<repo>#<n>    a request-review the review-window quota deferred, or a stacked PR whose lower PR is open: due in 60 minutes
#     evidence <task-path>@<id>   a session-handoff.sh --evidence wait: due in 60 minutes
#     draft <task-path>           park-session.sh advance on pending or unknown checks at a draft: due in 60 minutes
#     unknown <task-path>@<short> park-session.sh: `agent-sessions.sh resumable` unknown; as unread, its bound files a `do` entry
#
# Exit 0 · 3 `set unread|unknown` reached STEP4_BOUND (prints `bound: …`; check no longer wakes on it) · 2 unwritable · 4 usage
# · 5 `set` refused: `owner-gate.sh --write` calls the task (or the PR's task) another owner's.
# A mark is `kind key not-before n state`, tab-separated. Reasoning: step-4-advance.md → "What next on a PR".
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 4

STEP4_BOUND=2
RETRY_S=3600
usage() { sed -n '5,10p' "$0" | sed 's/^# *//' >&2; exit 4; }

op="${1:-}"; kind="${2:-}"; key="${3:-}"; [ $# -ge 3 ] && shift 3 || usage
inst=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] && [ -n "$2" ] || usage; inst="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$op" in set|clear) ;; *) usage ;; esac
case "$kind" in
  unread|quota) printf '%s' "$key" | grep -Eqx '[A-Za-z0-9._-]+/[A-Za-z0-9._-]+#[0-9]+' || usage ;;
  evidence) printf '%s' "$key" | grep -Eqx 'projects/[A-Za-z0-9._/-]+\.md@[0-9a-f]{8}-[0-9a-f]{8}' || usage ;;
  draft) printf '%s' "$key" | grep -Eqx 'projects/[A-Za-z0-9._/-]+\.md' || usage ;;
  unknown) printf '%s' "$key" | grep -Eqx 'projects/[A-Za-z0-9._/-]+\.md@[0-9a-f]{8}' || usage ;;
  *) usage ;;
esac
if [ -z "$inst" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "$CLAUDE_PROJECT_DIR/instance.config.json" ]; then inst="$CLAUDE_PROJECT_DIR"
  else inst="$PWD"; while [ "$inst" != / ] && [ ! -f "$inst/instance.config.json" ]; do inst="$(dirname "$inst")"; done; fi
fi
[ -f "$inst/instance.config.json" ] || { echo "step4-hold: no bundle (instance.config.json)" >&2; exit 4; }

if [ "$op" = set ]; then
  bash "$(dirname "${BASH_SOURCE[0]:-$0}")/owner-gate.sh" --instance "$inst" --offline --write "${key%@*}" >/dev/null 2>&1 \
    || { echo "step4-hold: refused — $key is another owner's task" >&2; exit 5; }
fi
dir="$inst/$AB_STEP4_HOLDS"; m="$dir/${kind}_$(printf '%s' "$key" | tr -c 'A-Za-z0-9._-' '_')"
[ "$op" = clear ] && { rm -f "$m" || exit 2; exit 0; }

now="${STEP4_HOLD_NOW:-$(date +%s)}"
case "$now" in ''|*[!0-9]*) echo "step4-hold: STEP4_HOLD_NOW is not an epoch" >&2; exit 4 ;; esac
n=0; [ -f "$m" ] && IFS=$'\t' read -r _ _ _ n _ < "$m"
case "$n" in ''|*[!0-9]*) n=0 ;; esac
n=$((n + 1)); st=live; nb=$((now + RETRY_S)); rc=0
if [ "$kind" = unread ] || [ "$kind" = unknown ]; then
  nb="$now"
  [ "$n" -lt "$STEP4_BOUND" ] || { st=human; rc=3; echo "bound: $kind $n time(s) in a row on $key — the hold is the human's"; }
fi
mkdir -p "$dir" && { [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"; } \
  && printf '%s\t%s\t%s\t%s\t%s\n' "$kind" "$key" "$nb" "$n" "$st" > "$m" \
  || { echo "step4-hold: cannot write $m" >&2; exit 2; }
exit "$rc"
