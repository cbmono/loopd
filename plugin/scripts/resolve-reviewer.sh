#!/usr/bin/env bash
#
# resolve-reviewer.sh — which code reviewer a target repo uses.
#
#   Usage: resolve-reviewer.sh [--instance DIR] [--configured] <org>/<repo>
#          resolve-reviewer.sh [--instance DIR] --coderabbit|--required [<org>/<repo>]
#          resolve-reviewer.sh [--instance DIR] --mode|--runnable <org>/<repo>
#          resolve-reviewer.sh --next <login>:<rc>:<req>...
#
# Prints `<kind> <login> <trigger>`, tab-separated: `configured …` from the tracked `reviewers` key (a row per
# listed reviewer, a 4th field its waitMinutes and a 5th its rounds, the 4th `-` if unset), `required <login> -` per
# tracked `requiredReviewers` login where the repo has no entry or a `coderabbit`-only one, `qa qa-reviewer -`
# where CodeRabbit is off, else `coderabbit coderabbitai @coderabbitai review` on repo evidence, else `qa qa-reviewer -`.
# `--required`: those logins, one per line (no repo: `<login> user|app`), 1 none, 2 malformed.
# `--configured`: the entry alone, no network. `--coderabbit`: `on|off <why>`, no repo = the bundle. `--mode`: `all` or
# `first`, the order of a `{"mode", "reviewers"}` entry. `--runnable`: `<login> yes|no <why>` per configured row, a `slack:`
# trigger `no` without this machine's credential; exit 3 where plugin/core cannot run. `--next`: review-next.sh's `rv=`
# states of a `first` list, no config read: `clear|threads|unread|last-round|gone <login>…` or `ask|wait <login>`.
# `requiredReviewers`, `coderabbitUntil`, a list, or an entry's `coderabbit`, `reviewers`, `mode`, `waitMinutes`, `rounds` or `slack:#<channel>` trigger (posted by slack-trigger.sh,
# never commented): plugin/core answers, today from RESOLVE_REVIEWER_TODAY. Exit 0 · 1 none · 2 unknown · 4 usage.
# No --instance: $CLAUDE_PROJECT_DIR, $PWD, a marked worktree's bundle or a parent of $PWD. SCHEMA.md → "Per-machine config overrides".
set -uo pipefail
unset CDPATH

inst=""; repo=""; only=""; cr=""; ask=""; nexts=()
KEYS="requiredReviewers, coderabbitUntil and a reviewers list, coderabbit, waitMinutes or rounds"
usage() { echo "resolve-reviewer: $1 (usage: resolve-reviewer.sh [--instance DIR] [--configured|--coderabbit|--required|--mode|--runnable] <org>/<repo> | --next <state>...)" >&2; exit 4; }
unknown() { echo "resolve-reviewer: unknown: $1" >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage "--instance needs a directory"; inst="$2"; shift 2 ;;
    --configured) only=yes; shift ;;
    --coderabbit) cr=yes; shift ;;
    --mode|--runnable|--required|--next) case "$ask" in ""|"$1") ask="$1" ;; *) ask="$ask+$1" ;; esac
      [ "$1" != --next ] || { shift; nexts=("$@"); break; }; shift ;;
    -h|--help) sed -n '3,21p' "$0"; exit 0 ;;
    -*) usage "unknown flag $1" ;;
    *) [ -z "$repo" ] || usage "one repo at most"; repo="$1"; shift ;;
  esac
done
case "$ask" in *+*) usage "--configured, --coderabbit, --required, --mode, --runnable and --next are exclusive" ;; esac
[ "$(printf '%s\n' "$only" "$cr" "$ask" | grep -c .)" -le 1 ] || usage "--configured, --coderabbit, --required, --mode, --runnable and --next are exclusive"
[ "$ask" != --next ] || [ -z "$repo$inst" ] || usage "--next takes states only"
[ "$ask" = --next ] || { { [ -n "$cr" ] || [ "$ask" = --required ]; } && [ -z "$repo" ]; } || printf '%s' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' \
  || usage "not <org>/<repo>: '$repo'"
command -v jq >/dev/null 2>&1 || unknown "jq is required"

if [ -z "$inst" ]; then
  inst="${CLAUDE_PROJECT_DIR:-}"
  [ -n "$inst" ] && [ -f "$inst/instance.config.json" ] || inst="$PWD"
  if [ ! -f "$inst/instance.config.json" ] && [ -f "$inst/.git" ]; then
    gd=""; IFS= read -r gd 2>/dev/null < "$inst/.git" || gd=""
    gd="${gd#gitdir:}"; gd="${gd# }"
    case "$gd" in ""|/*) ;; *) gd="$inst/$gd" ;; esac
    cd_="$gd"
    if [ -n "$gd" ] && [ -f "$gd/commondir" ]; then
      c=""; IFS= read -r c 2>/dev/null < "$gd/commondir" || c=""
      case "$c" in "") ;; /*) cd_="$c" ;; *) cd_="$gd/$c" ;; esac
    fi
    b=""; [ -n "$cd_" ] && [ -f "$cd_/loopd-bundle" ] && { IFS= read -r b 2>/dev/null < "$cd_/loopd-bundle" || b=""; }
    [ -n "$b" ] && [ -f "$b/instance.config.json" ] && inst="$b"
  fi
  d="$inst"
  while [ ! -f "$inst/instance.config.json" ] && [ -n "$d" ] && [ "$d" != / ]; do
    d="$(dirname "$d")"; [ ! -f "$d/instance.config.json" ] || inst="$d"
  done
fi

self="${BASH_SOURCE[0]:-$0}"
[ -L "$self" ] && self="$(readlink "$self" 2>/dev/null || printf '%s' "$self")"
here="$(cd "$(dirname "$self")" 2>/dev/null && pwd)" && [ -f "$here/bundle-paths.sh" ] \
  || unknown "bundle-paths.sh not found beside this script"

cfg="$inst/instance.config.json"
if [ "$ask" = --next ]; then new=true
elif [ "$ask" = --required ] && [ ! -e "$cfg" ]; then exit 1
else
  [ -r "$cfg" ] || unknown "$cfg is unreadable"
  new="$(jq -rs --arg ask "$ask" '.[0] | objects | (.requiredReviewers | . != null and . != []) as $req
    | if $ask == "--required" then $req else $req or .coderabbitUntil != null or ([.reviewers | objects | .[]
    | type == "array" or (type == "object" and (has("coderabbit") or has("reviewers") or has("mode") or has("waitMinutes") or has("rounds")
        or ((.trigger | type) == "string" and (.trigger | startswith("slack:")))))] | any) end' "$cfg" 2>/dev/null)"
fi
if [ "$new" = true ]; then
  py="$("$here/loopd-python" 2>/dev/null)" || { [ "$ask" != --runnable ] || exit 3; false; } \
    || unknown "only plugin/core reads $KEYS: no Python 3.15 or newer (loopd-python exit $?)"
  [ -f "$here/../core/__main__.py" ] || { [ "$ask" != --runnable ] || exit 3; false; } || unknown "only plugin/core reads $KEYS, and plugin/core is missing"
  set -- --today "${RESOLVE_REVIEWER_TODAY:-$(date -u +%Y-%m-%d)}"
  if [ -n "$cr" ]; then set -- "$@" --coderabbit; elif [ -n "$only" ]; then set -- "$@" --configured
  elif [ "$ask" = --next ]; then set -- --next ${nexts[@]+"${nexts[@]}"}
  elif [ -n "$ask" ]; then set -- "$@" "$ask"; fi
  ans="$("$py" -I -X "pycache_prefix=${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$here/../core" \
    --instance "$inst" reviewer "$@" ${repo:+"$repo"} </dev/null 2>/dev/null)"
  case $? in
    0) printf '%s\n' "$ans"; exit 0 ;;
    1) [ -z "$only$ask" ] || exit 1 ;;
    4) [ "$ask" != --next ] || usage "--next wants two or more <login>:<0-8>:<no|yes|expired|spent|unrunnable>"
       unknown "plugin/core could not read the reviewers, requiredReviewers or coderabbitUntil key in $cfg" ;;
    *) unknown "plugin/core could not read the reviewers, requiredReviewers or coderabbitUntil key in $cfg" ;;
  esac
elif [ "$ask" = --required ]; then
  [ "$new" = false ] && jq -es 'length == 1' "$cfg" >/dev/null 2>&1 || unknown "$cfg is not exactly one JSON object"
  exit 1
elif [ -n "$cr" ]; then
  [ "$new" = false ] || unknown "$cfg is not exactly one JSON object"
  printf 'on\t-\n'; exit 0
else
  ans="$(jq -rs --arg r "$repo" '
    if length != 1 or (.[0] | type) != "object" then error("not exactly one JSON object") else .[0] end
    | (if .reviewers == null then {} else .reviewers end) as $m
    | if ($m | type) != "object" then error("reviewers is not an object") else . end
    | [$m | to_entries[] | select(.value != null and (.key | ascii_downcase) == ($r | ascii_downcase)) | .value]
    | if length > 1 then error("two reviewers entries for \($r)")
      elif length == 0 then "none"
      elif .[0] == "qa" then "qa\tqa-reviewer\t-"
      elif (.[0] | type) == "object"
           and (.[0].login | type) == "string" and (.[0].login | test("\\A[A-Za-z0-9-]+(\\[bot\\])?\\z"; "i"))
           and (.[0].trigger | type) == "string" and (.[0].trigger | test("\\A@[A-Za-z0-9-]+(\\[bot\\])?( [^[:cntrl:]]{1,200})?\\z"))
      then "configured\t\(.[0].login | ascii_downcase | sub("\\[bot\\]$"; ""))\t\(.[0].trigger)"
      else error("malformed reviewers entry for \($r): want \"qa\" or {login, trigger: \"@<login> …\"}") end
  ' "$cfg" 2>&1)" || unknown "$cfg: $ans"
  if [ "$ask" = --mode ]; then printf 'all\n'; exit 0; fi
  if [ "$ask" = --runnable ]; then
    case "$ans" in configured*) printf '%s\tyes\t-\n' "$(printf '%s' "$ans" | cut -f2)"; exit 0 ;; *) exit 1 ;; esac
  fi
  [ "$ans" = none ] || { printf '%s\n' "$ans"; exit 0; }
  [ -z "$only" ] || exit 1
fi

emit() {
  case "$1" in
    coderabbit) printf 'coderabbit\tcoderabbitai\t@coderabbitai review\n' ;;
    *) printf 'qa\tqa-reviewer\t-\n' ;;
  esac
  exit 0
}

. "$here/bundle-paths.sh"
dir="$inst/$AB_REVIEWER_CACHE"
key="$(printf '%s' "$repo" | tr 'A-Z/' 'a-z@')"
now="$(date +%s)"
if [ -f "$dir/$key" ] && read -r at verdict < "$dir/$key"; then
  case "$at" in
    ''|*[!0-9]*) ;;
    *) [ "$at" -le "$now" ] && [ $((now - at)) -lt 86400 ] \
         && case "$verdict" in coderabbit|none) emit "$verdict" ;; esac ;;
  esac
fi

q='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) {
  yaml: object(expression: "HEAD:.coderabbit.yaml") { __typename }
  yml: object(expression: "HEAD:.coderabbit.yml") { __typename }
  pullRequests(first: 20, states: [OPEN, MERGED], orderBy: {field: UPDATED_AT, direction: DESC}) { nodes {
    state mergedAt
    comments(first: 50) { nodes { author { login } } }
    reviews(first: 50) { nodes { author { login } } }
    commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 50) { nodes {
      ... on CheckRun { name } ... on StatusContext { context } } } } } } }
  } } } }'
out="$(gh api graphql -f query="$q" -f owner="${repo%/*}" -f name="${repo#*/}" 2>/dev/null)" \
  || unknown "detection read failed for $repo and no cache under 24 h"
verdict="$(printf '%s' "$out" | jq -r --argjson since "$((now - 30 * 86400))" '
  if (.errors // null) != null or (.data.repository | type) != "object" then error("no repository") else . end
  | .data.repository as $r
  | [$r.pullRequests.nodes[]?
     | select(.state == "OPEN" or (((.mergedAt // "") | fromdateiso8601? // 0) >= $since))
     | ([.comments.nodes[]?, .reviews.nodes[]? | .author.login // "" | ascii_downcase | sub("\\[bot\\]$"; "")]
        | any(. == "coderabbitai"))
       or ([.commits.nodes[]?.commit.statusCheckRollup.contexts.nodes[]? | .name // .context // ""]
        | any(ascii_downcase == "coderabbit"))]
  | if $r.yaml != null or $r.yml != null or any then "coderabbit" else "none" end
' 2>/dev/null)" || unknown "detection read for $repo returned no repository"

if [ ! -L "$dir" ] && mkdir -p "$dir" 2>/dev/null \
   && { [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"; } 2>/dev/null; then
  tmp="$(mktemp "$dir/.$key.XXXXXX" 2>/dev/null)" \
    && printf '%s %s\n' "$now" "$verdict" > "$tmp" && mv -f "$tmp" "$dir/$key" || rm -f "${tmp:-}"
fi
emit "$verdict"
