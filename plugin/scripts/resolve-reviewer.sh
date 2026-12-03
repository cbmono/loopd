#!/usr/bin/env bash
#
# resolve-reviewer.sh — which code reviewer a target repo uses.
#
#   Usage: resolve-reviewer.sh [--instance DIR] [--configured] <org>/<repo>
#
# Prints one tab-separated line `<kind> <login> <trigger>`: `configured …` from the tracked
# `reviewers` key, else `coderabbit coderabbitai @coderabbitai review` on repo evidence, else
# `qa qa-reviewer -`. `--configured` reads the entry alone, never the network: no entry is exit 1.
# Exit 0 resolved · 1 no entry · 2 unknown · 4 usage. No --instance: the bundle of
# $CLAUDE_PROJECT_DIR or $PWD, or of a worktree `link-repos.sh` marked. SCHEMA.md → "Per-machine config overrides".
set -uo pipefail
unset CDPATH

inst=""; repo=""; only=""
usage() { echo "resolve-reviewer: $1 (usage: resolve-reviewer.sh [--instance DIR] [--configured] <org>/<repo>)" >&2; exit 4; }
unknown() { echo "resolve-reviewer: unknown: $1" >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage "--instance needs a directory"; inst="$2"; shift 2 ;;
    --configured) only=yes; shift ;;
    -h|--help) sed -n '3,11p' "$0"; exit 0 ;;
    -*) usage "unknown flag $1" ;;
    *) [ -z "$repo" ] || usage "one repo at most"; repo="$1"; shift ;;
  esac
done
printf '%s' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || usage "not <org>/<repo>: '$repo'"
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
fi

cfg="$inst/instance.config.json"
[ -r "$cfg" ] || unknown "$cfg is unreadable"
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
[ "$ans" = none ] || { printf '%s\n' "$ans"; exit 0; }
[ -z "$only" ] || exit 1

emit() {
  case "$1" in
    coderabbit) printf 'coderabbit\tcoderabbitai\t@coderabbitai review\n' ;;
    *) printf 'qa\tqa-reviewer\t-\n' ;;
  esac
  exit 0
}

self="${BASH_SOURCE[0]:-$0}"
[ -L "$self" ] && self="$(readlink "$self" 2>/dev/null || printf '%s' "$self")"
here="$(cd "$(dirname "$self")" 2>/dev/null && pwd)" && [ -f "$here/bundle-paths.sh" ] \
  || unknown "bundle-paths.sh not found beside this script"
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
