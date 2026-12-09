#!/usr/bin/env bash
# owner-gate.sh — whose a task, project or PR is for the tick: `mine`, `covered`, `theirs-live` or `theirs-absent`.
#   owner-gate.sh [--instance DIR] [--offline] [--write] <task, project, PR URL or owner/repo#n>...
# Prints `<verdict>\t<owner|->\t<path>` per path; task-owner.sh exit 0 is `mine`, 2 `theirs-live`. Another owner is live
# while origin/<branch>'s ledger, after a bounded fetch, holds their open entry with no close or a `* TICK <ts> by <login>`
# line inside the tracked `ownerLiveMinutes` (absent ⇒ 60); an unknown reads live. `covered`: an absent owner this
# machine's local-only `coverOwners` names. `--offline` fetches for a covered owner only. `--write`, the seam before any
# tick write: an in-flight task's own verdict, else its project's; a PR is the task whose `pr:` names it, any other path
# inside `projects/<slug>/` is that project.md, and anything else is refused.
# Exit: 0 answered (`--write`: every path writable) · 1 `--write` and one is not `mine`/`covered` · 2 usage or not an instance.
# Never clears dispatch (task-owner.sh exit 0 does). Clock: OWNER_GATE_NOW. Reasoning: shared-bundle-two-clone-defects/task-004.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-ledger.sh" || exit 2
. "$HERE/lib/bounded-git.sh" || exit 2

usage() { echo "Usage: $(basename "$0") [--instance DIR] [--offline] [--write] <task, project or PR>..." >&2; exit 2; }
inst="."; offline=0; write=0; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --offline) offline=1; shift ;;
    --write) write=1; shift ;;
    -*) usage ;;
    *) paths+=("$1"); shift ;;
  esac
done
[ "${#paths[@]}" -gt 0 ] || usage
inst="$(cd "$inst" 2>/dev/null && pwd -P)" && ab_is_bundle "$inst" || { echo "owner-gate: not an instance root" >&2; exit 2; }
cd "$inst" || exit 2

now="${OWNER_GATE_NOW:-$(date -u +%s)}"
case "$now" in ''|*[!0-9]*) echo "owner-gate: OWNER_GATE_NOW is not an epoch: $now" >&2; exit 2 ;; esac
mins="$(sed -n 's/.*"ownerLiveMinutes"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' instance.config.json 2>/dev/null | head -n1)"
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; }
cut="$(iso $((now - ${mins:-60} * 60)))"

ledger=""; read_rc=""
origin_ledger() {
  [ -z "$read_rc" ] || return "$read_rc"
  local br
  read_rc=1
  [ -n "$cut" ] && br="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 1
  bounded_git 20 fetch --quiet origin "$br" >/dev/null 2>&1 || return 1
  ledger="$(TICK_LEDGER_NOW="$(iso "$now")" tick_ledger_read "$inst" --at "refs/remotes/origin/$br")" || return 1
  read_rc=0
}

known=""
live() { # <login>
  local who
  who="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$known" in *"|$who=live|"*) return 0 ;; *"|$who=absent|"*) return 1 ;; esac
  if origin_ledger && ! printf '%s\n' "$ledger" | awk -v who="$who" -v cut="$cut" '
      /^\* TICK / && $4 == "by" && tolower($5) == who {
        if ($3 >= cut) recent = 1
        o = index($0, " open: "); c = index($0, " close: ")
        if (c > 0 && (o == 0 || c < o)) closed[$3] = 1; else if (o > 0) opened[$3] = 1
      }
      END { for (t in opened) if (!(t in closed)) recent = 1; exit !recent }'; then
    known="$known|$who=absent|"; return 1
  fi
  known="$known|$who=live|"
}

cover=" $(cat instance.config.local.json 2>/dev/null | tr '\n' ' ' \
  | sed -n 's/.*"coverOwners"[[:space:]]*:[[:space:]]*\[\([^]]*\)\].*/\1/p' | tr -d '"' | tr ',' ' ' | tr '[:upper:]' '[:lower:]') "

verdict() { # <path> -> $verdict $owner
  local out rc low
  out="$(bash "$HERE/task-owner.sh" "$1" 2>/dev/null)"; rc=$?
  owner="$(printf '%s\n' "$out" | sed -n '1s/^owner: //p')"
  low="$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')"
  case "$rc" in
    0) verdict=mine ;;
    1) verdict=theirs-live
       [ -n "$owner" ] && [ "$owner" != - ] || return 0
       case "$cover" in *" $low "*) live "$owner" || verdict=covered; return 0 ;; esac
       [ "$offline" = 1 ] || live "$owner" || verdict=theirs-absent ;;
    *) verdict=theirs-live; owner=- ;;
  esac
}

prkey() { # <PR URL, owner/repo/pull/n or owner/repo#n> -> owner/repo/pull/n; 1 when it is no PR shape
  local k="$1" n
  case "$k" in http://*|https://*) k="${k#*://}"; k="${k#*/}" ;; esac
  [[ "$k" =~ ^([^/#?[:space:]]+)/([^/#?[:space:]]+)(/pull/|#)([0-9]+)([/#?].*)?$ ]] || return 1
  [ "${BASH_REMATCH[3]}" = /pull/ ] || [ -z "${BASH_REMATCH[5]}" ] || return 1
  n="${BASH_REMATCH[4]}"; n="${n#"${n%%[!0]*}"}"
  [ -n "$n" ] && [ "${#n}" -le 10 ] || return 1
  printf '%s/%s/pull/%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$n"
}

prtasks() { # <owner/repo/pull/n> -> the task documents whose `pr:` names it
  for f in projects/*/tasks/*.md; do
    [ -f "$f" ] && K="/$1" awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
      /^[A-Za-z_]+:/ { inpr = ($0 ~ /^pr:/) }
      inpr { $0 = tolower($0) " "; k = tolower(ENVIRON["K"])
             while ((i = index($0, k)) > 0) { c = substr($0, i + length(k), 1); if (c !~ /[0-9]/) { found = 1; exit } $0 = substr($0, i + 1) } }
      END { exit !found }' "$f" && printf '%s\n' "$f"
  done
}

unit() { # <path> -> the instance-relative task document, else the project.md of the project it sits in; - outside projects/<slug>/
  local d s slug
  case "$1" in ''|*..*) echo -; return ;; esac
  [ ! -L "$1" ] || { echo -; return; }
  if [ -d "$1" ]; then d="$(cd "$1" 2>/dev/null && pwd -P)"
  elif d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)"; then d="$d/$(basename "$1")"
  else case "$1" in projects/?*) d="$inst/$1" ;; *) d="$1" ;; esac; fi
  case "$d" in "$inst"/projects/?*) s="${d#"$inst"/projects/}" ;; *) echo -; return ;; esac
  slug="${s%%/*}"
  case "${s#"$slug"/}" in tasks/*/*) ;; tasks/?*.md) echo "projects/$s"; return ;; esac
  echo "projects/$slug/project.md"
}

writable() { # <task or project path> -> $verdict $owner of the unit that decides a write
  local st
  st="$(sed -n '2,/^---$/s/^status:[[:space:]]*\([A-Za-z-]*\).*/\1/p' "$1" 2>/dev/null | head -n1)"
  case "$1" in projects/*/tasks/*.md) case "$st" in in-progress|in-review|blocked) verdict "$1"; return ;; esac
    verdict "${1%%/tasks/*}/project.md"; return ;; esac
  verdict "$1"
}

refused=0
for p in "${paths[@]}"; do
  if [ "$write" = 0 ]; then verdict "$p"; printf '%s\t%s\t%s\n' "$verdict" "${owner:--}" "$p"; continue; fi
  ts="$(unit "$p")"
  [ "$ts" != - ] || ! k="$(prkey "$p")" || ts="$(prtasks "$k")"
  [ "$ts" != - ] || { printf 'theirs-live\t-\t%s\n' "$p"; refused=1; continue; }
  [ -n "$ts" ] || { printf 'mine\t-\t%s\n' "$p"; continue; }
  while IFS= read -r t; do
    writable "$t"
    printf '%s\t%s\t%s\n' "$verdict" "${owner:--}" "$t"
    case "$verdict" in mine|covered) ;; *) refused=1 ;; esac
  done <<<"$ts"
done
exit "$refused"
