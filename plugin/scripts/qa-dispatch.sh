#!/usr/bin/env bash
#
# qa-dispatch.sh — the project-manager's record that it sent loopd:qa-reviewer to a PR at a head.
#
#   Usage: qa-dispatch.sh mint|state --repo <o>/<n> --pr <n> --head <sha> [--instance <bundle>]
#          qa-dispatch.sh check --repo <o>/<n> --pr <n> --head <sha> [--nonce <hex>] [--after <ISO>] [--instance <bundle>]
#          qa-dispatch.sh session --repo <o>/<n> --pr <n> --head <sha> --session <full uuid> [--instance <bundle>]
#          qa-dispatch.sh latest --repo <o>/<n> --pr <n> --head <sha> [--instance <bundle>]
#          qa-dispatch.sh owe --repo <o>/<n> --pr <n> --head <sha> --task <task-doc> --url <pr url> [--instance <bundle>]
#
# mint prints a nonce and records its sha256; session appends `<head> <session> <epoch>` beside the records and remembers its profile;
# latest prints the newest session recorded at the head (exit 1 none); owe files one `do` entry per head.
# state: none · live · unknown (no session line, a listing stale or not older than it, another profile not usable here) · gone · spent (the 2nd gone
# at the head). Reasoning: step-4-advance.md.
# check: 0 a record matches (--nonce: its hash; --after: older) · 1 none, or no bundle · 2 usage or unreadable. Threat model: SCHEMA.md → clause 8.
set -uo pipefail
unset CDPATH

ROLE="loopd:qa-reviewer"
usage() { sed -n '5,9p' "$0" | sed 's/^# *//' >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
FRESH_MINUTES=30
TERMINAL=" done gone dead stopped completed cancelled failed error exited "

cmd="${1:-}"; [ $# -gt 0 ] && shift
repo=""; pr=""; head=""; nonce=""; after=""; inst=""; sid=""; task=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --repo|--pr|--head|--nonce|--after|--instance|--session|--task|--url)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in
        --repo) repo="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')" ;;
        --pr) pr="$2" ;; --head) head="$2" ;; --nonce) nonce="$2" ;;
        --after) after="$2" ;; --instance) inst="$2" ;;
        --session) sid="$2" ;; --task) task="$2" ;; --url) url="$2" ;;
      esac
      shift 2 ;;
    *) usage ;;
  esac
done
case "$cmd" in mint|check|state|latest) ;; session) [[ "$sid" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || usage ;;
  owe) [ -f "$task" ] && [[ "$url" =~ ^https://[^[:space:]]+/pull/[0-9]+$ ]] || usage ;; *) usage ;; esac
printf '%s' "$repo" | grep -Eqx '[a-z0-9._-]+/[a-z0-9._-]+' || usage
printf '%s' "$pr" | grep -Eqx '[0-9]+' || usage
[ -n "$head" ] || usage
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || { echo "qa-dispatch: --head $(printf '%s' "$head" | tr -d '[:cntrl:]') is not a 40-character lowercase hex sha" >&2; exit 2; }

if [ -z "$inst" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "$CLAUDE_PROJECT_DIR/instance.config.json" ]; then
    inst="$CLAUDE_PROJECT_DIR"
  else
    inst="$PWD"
    while [ "$inst" != / ] && [ ! -f "$inst/instance.config.json" ]; do inst="$(dirname "$inst")"; done
  fi
fi
if [ ! -f "$inst/instance.config.json" ]; then
  [ "$cmd" = check ] && exit 1
  [ "$cmd" = state ] && { echo none; exit 0; }
  echo "qa-dispatch: no bundle (instance.config.json) found" >&2; exit 2
fi
dir="$inst/.loopd/.qa-dispatch"; log="$dir/records"; slog="$dir/sessions"

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d' ' -f1
  else sha256sum | cut -d' ' -f1; fi
}

if [ "$cmd" = mint ]; then
  n="$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  [ "${#n}" -eq 32 ] || { echo "qa-dispatch: could not generate a nonce" >&2; exit 2; }
  h="$(printf '%s' "$n" | sha256)"
  [ "${#h}" -eq 64 ] || { echo "qa-dispatch: could not hash the nonce" >&2; exit 2; }
  if ! mkdir -p "$dir" || ! { [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"; }; then
    echo "qa-dispatch: cannot write $dir" >&2; exit 2
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$repo" "$pr" "$head" "$ROLE" "$h" \
    >> "$log" || { echo "qa-dispatch: cannot append to $log" >&2; exit 2; }
  printf '%s\n' "$n"
  exit 0
fi

records_at() { awk -F '\t' -v r="$repo" -v p="$pr" -v h="$head" -v role="$ROLE" \
  '$2 == r && $3 == p && $4 == h && $5 == role { n++ } END { print n + 0 }' "$log"; }

if [ "$cmd" = session ]; then
  [ -r "$log" ] && [ "$(records_at)" -gt 0 ] || { echo "qa-dispatch: no dispatch record for $repo#$pr at $head: mint first" >&2; exit 1; }
  bash "$HERE/agent-sessions.sh" remember "$inst" "$sid" || { echo "qa-dispatch: cannot record the profile of $sid" >&2; exit 2; }
  printf '%s %s %s\n' "$head" "$sid" "$(date +%s)" >> "$slog" || { echo "qa-dispatch: cannot append to $slog" >&2; exit 2; }
  exit 0
fi

if [ "$cmd" = latest ]; then
  [ -e "$slog" ] || exit 1
  [ -r "$slog" ] || { echo "qa-dispatch: $slog is unreadable" >&2; exit 2; }
  s="$(awk -v h="$head" '$1 == h { s = $2 } END { print s }' "$slog")"
  [ -n "$s" ] || exit 1
  echo "$s"; exit 0
fi

if [ "$cmd" = state ]; then
  [ -e "$log" ] || { echo none; exit 0; }
  [ -r "$log" ] || { echo "qa-dispatch: $log is unreadable" >&2; exit 2; }
  n="$(records_at)"
  [ "$n" -gt 0 ] || { echo none; exit 0; }
  m=0; s=""; t=""
  if [ -e "$slog" ]; then
    [ -r "$slog" ] || { echo "qa-dispatch: $slog is unreadable" >&2; exit 2; }
    m="$(awk -v h="$head" '$1 == h { n++ } END { print n + 0 }' "$slog")"
    read -r s t <<<"$(awk -v h="$head" '$1 == h { s = $2; t = $3 } END { print s, t }' "$slog")"
  fi
  unknown() { echo "qa-dispatch: $1" >&2; echo unknown; exit 0; }
  [ "$m" -ge "$n" ] && [ -n "$s" ] || unknown "no session is recorded for the latest dispatch at $head"
  . "$HERE/bundle-paths.sh" || exit 2
  saved="$inst/$AB_SESSIONS_SAVED"
  [ -f "$saved" ] && [ -z "$(find "$saved" -mmin +"$FRESH_MINUTES" 2>/dev/null)" ] \
    || unknown "the saved session listing is absent or older than ${FRESH_MINUTES}m"
  mt="$(stat -c %Y "$saved" 2>/dev/null || stat -f %m "$saved" 2>/dev/null)"
  [[ "$t" =~ ^[0-9]+$ ]] && [[ "$mt" =~ ^[0-9]+$ ]] && [ "$t" -lt "$mt" ] \
    || unknown "session $s was recorded no earlier than the saved listing"
  p="$(bash "$HERE/agent-sessions.sh" profile-of "$inst" "$s" 2>/dev/null)"
  if [ -z "$p" ] || [ "$(cd "$p" 2>/dev/null && pwd -P)" = "$(bash "$HERE/agent-sessions.sh" profile 2>/dev/null)" ]; then
    st="$(AB_SESSIONS_LISTING="$saved" bash "$HERE/agent-sessions.sh" states "$s" 2>/dev/null)" \
      || unknown "the saved session listing is unreadable"
  else
    st="$(AB_SESSIONS_LISTING="" bash "$HERE/agent-sessions.sh" --profile "$p" states "$s" 2>/dev/null)" \
      || unknown "session $s runs under another profile, which is not usable here"
  fi
  read -r _ st _ <<<"$st"
  case "$st" in
    working|blocked) echo live ;;
    *) case "$TERMINAL" in *" $st "*) if [ "$n" -ge 2 ]; then echo spent; else echo gone; fi ;;
         *) unknown "session $s reads ${st:-nothing}" ;; esac ;;
  esac
  exit 0
fi

if [ "$cmd" = owe ]; then
  line="$(grep -F "do: qa rerun $url at $head " "$task" | head -n 1)"
  q="$(printf '%s' "$line" | grep -oE 'Q[0-9]+: do: qa rerun ' | head -n 1)"
  [ -z "$q" ] || { echo "${q%%:*}"; exit 0; }
  qn="$( { bash "$HERE/fold-answers.sh" --list "$task" open_questions; bash "$HERE/fold-answers.sh" --list "$task" answered_questions
           sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$task"; } 2>/dev/null \
        | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
  q="Q$(( ${qn:-0} + 1 ))"
  tmp="$(dirname "$task")/.qa-dispatch.$$.md"
  cp -p "$task" "$tmp" || exit 2
  bash "$HERE/fold-answers.sh" --add "$tmp" "$q: do: qa rerun $url at $head — two loopd:qa-reviewer sessions ended with no verdict at this head, so review-next.sh holds the PR; find why, push a new head, then answer done" >/dev/null \
    || { rm -f "$tmp"; exit 2; }
  python3 - "$tmp" "$q" "$url" "$head" <<'PY' || { rm -f "$tmp"; exit 2; }
import re, sys
path, q, url, head = sys.argv[1:5]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
top, lines = src[:end], src[end:].split("\n")
block = ["", "### " + q, "Recommendation: done", "Options:", "1. done", "Context:",
    "- Depth 1: Two qa-reviewer sessions dispatched to %s at %s ended with no verdict, so the tick dispatches no third one there." % (url, head),
    "- Depth 2: Read why with `claude logs <session>` (the ids are in .loopd/.qa-dispatch/sessions; a session the tick stopped on a permission prompt has its blocked call in .loopd/.prompts/), push a fix as a new head, then answer done.",
    "- Depth 3: A new head owes QA afresh: one dispatch, and one more if that session also ends with no verdict (D158)."]
at = next((i for i, l in enumerate(lines) if re.match(r"## Question details\s*$", l)), None)
if at is None:
    while lines and not lines[-1].strip():
        lines.pop()
    lines.extend(["", "## Question details"] + block + [""])
else:
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = block
out = top + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
  [ "$(bash "$HERE/fold-answers.sh" --list "$tmp" open_questions 2>/dev/null | grep -cF "$q: do: qa rerun ")" = 1 ] \
    && mv -f "$tmp" "$task" || { rm -f "$tmp"; exit 2; }
  echo "$q"
  exit 0
fi

digits() { printf '%s' "$1" | grep -Eqx '[0-9]{4}(-[0-9]{2}){2}T([0-9]{2}:){2}[0-9]{2}Z' && printf '%s' "$1" | tr -cd '0-9'; }
want_h=""
if [ -n "$nonce" ]; then
  printf '%s' "$nonce" | grep -Eqx '[0-9a-f]{32}' || exit 1
  want_h="$(printf '%s' "$nonce" | sha256)"
fi
after_d=""; if [ -n "$after" ]; then after_d="$(digits "$after")" || exit 1; fi
[ -e "$log" ] || exit 1
[ -r "$log" ] || { echo "qa-dispatch: $log is unreadable" >&2; exit 2; }
while IFS=$'\t' read -r at r p h role hash; do
  [ "$r" = "$repo" ] && [ "$p" = "$pr" ] && [ "$h" = "$head" ] && [ "$role" = "$ROLE" ] || continue
  [ -z "$want_h" ] || [ "$hash" = "$want_h" ] || continue
  if [ -n "$after_d" ]; then
    at_d="$(digits "$at")" || continue
    [ "$after_d" -gt "$at_d" ] || continue
  fi
  exit 0
done < "$log"
exit 1
