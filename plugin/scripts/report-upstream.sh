#!/usr/bin/env bash
# report-upstream.sh — report one queued loopd-generic review cause to the plugin's own repo, as the operator's gh login.
#   report-upstream.sh [--instance <bundle>] [--shown <hash>] <fingerprint>
# Drafts from the category and the ledger rows' one-line causes alone, runs scrub-check.sh, finds an issue carrying
# `learning-fp:<fingerprint>` and prints the exact text, the target and the login, then `shown: <hash>`; it writes nothing.
# With --shown <that hash> it comments on that issue or opens one, records upstream-reported.txt and drops the pending line.
# upstreamLearnings off posts nothing; upstreamWeeklyCap (1 when absent) bounds posts per ISO week, the row kept.
# Exit 0 shown or posted · 1 scrub refused · 2 `UNKNOWN: <why>` · 3 usage · 4 off or not pending · 5 over the cap
# · 7 the text changed since it was shown. Human-only (deny-destructive.sh). Reasoning: learn-from-pr-reviews/task-005 (D8, D18).
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
MAX_CAUSES=10

usage() { sed -n '3p' "$0" | sed 's/^# *//' >&2; exit 3; }
unknown() { echo "UNKNOWN: $*"; exit 2; }
inst="."; shown=""; fp=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --shown) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9a-f]{64}$ ]] || usage; shown="$2"; shift 2 ;;
    *) [ -z "$fp" ] && [[ "$1" =~ ^[0-9a-f]{12}$ ]] || usage; fp="$1"; shift ;;
  esac
done
[ -n "$fp" ] || usage
[ -f "$inst/instance.config.json" ] || { echo "report-upstream: not a bundle: $inst" >&2; exit 3; }
inst="$(cd "$inst" && pwd -P)"
command -v jq >/dev/null 2>&1 || unknown "jq is not on PATH"
command -v gh >/dev/null 2>&1 || unknown "gh is not on PATH"
LEDGER="$inst/.loopd/review-ledger"; PENDING="$LEDGER/upstream-pending.txt"; REPORTED="$LEDGER/upstream-reported.txt"
cfg() { # <var> <key>: absent is empty, any other failure is UNKNOWN
  local out rc; out="$(bash "$HERE/resolve-config.sh" --instance "$inst" "$2" 2>/dev/null)"; rc=$?
  [ "$rc" -le 1 ] || unknown "resolve-config.sh exited $rc reading $2"; printf -v "$1" '%s' "$out"; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/report-upstream.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

for f in instance.config.json instance.config.local.json; do
  [ ! -e "$inst/$f" ] || jq -e 'type == "object"' "$inst/$f" >/dev/null 2>&1 || unknown "$f does not parse as a JSON object"
done
cfg learn upstreamLearnings; cfg cap upstreamWeeklyCap
[ "$learn" != off ] || { echo "report-upstream: upstreamLearnings is off, so nothing is reported"; exit 4; }
IFS=$'\t' read -r _ cat since < <(awk -F'\t' -v f="$fp" '$1 == f { print; exit }' "$PENDING" 2>/dev/null)
[[ "${cat:-}" =~ ^[a-z-]+$ ]] && [[ "${since:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] \
  || { echo "report-upstream: $fp is not queued in $PENDING"; exit 4; }
[ -n "$cap" ] || cap=1
[[ "$cap" =~ ^[0-9]+$ ]] || unknown "upstreamWeeklyCap is not a whole number: $cap"
week="$(date -u +%G-W%V)"
used="$(awk -F'\t' -v w="$week" '$5 == w' "$REPORTED" 2>/dev/null | grep -c .)"
[ "$used" -lt "$cap" ] || { echo "report-upstream: over the weekly cap ($used of $cap in $week), so nothing is posted; the row stays for next week"; exit 5; }

for f in "$LEDGER"/[0-9][0-9][0-9][0-9]-[0-9][0-9].jsonl; do
  [ -f "$f" ] || continue; m="${f##*/}"; [[ "${m%.jsonl}" < "${since:0:7}" ]] && continue
  jq -Rc --arg c "$cat" 'fromjson? | objects | select(.generic == true and .label == $c and (.pr | type) == "string")' "$f"
done > "$WORK/rows" 2>/dev/null
prs="$(jq -r .pr "$WORK/rows" | sort -u | grep -c .)"
jq -r '.cause // empty | strings | gsub("[[:cntrl:]]"; " ")' "$WORK/rows" | awk 'NF && !s[$0]++' | head -n "$MAX_CAUSES" > "$WORK/causes"
[ -s "$WORK/causes" ] || unknown "no labelled cause for $cat since $since in $LEDGER"
desc="$(sed -n "s/^$cat: //p" "$HERE/../data/review-taxonomy.txt" | head -n1)"

up="$(jq -r '.repository // empty' "$HERE/../.claude-plugin/plugin.json" 2>/dev/null | sed -E 's#^https://github\.com/##; s#\.git$##; s#/$##')"
[[ "$up" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || unknown "the plugin manifest names no GitHub repository"
gh api -X GET search/issues -f q="repo:$up is:issue in:title,body \"learning-fp:$fp\"" -f per_page=1 > "$WORK/search" 2>/dev/null </dev/null \
  && jq -e '(.items | type) == "array"' "$WORK/search" >/dev/null 2>&1 || unknown "searching $up for learning-fp:$fp failed"
num="$(jq -r '.items[0].number // empty' "$WORK/search")"
login="$(gh api user --jq .login 2>/dev/null </dev/null)"
[[ "$login" =~ ^[A-Za-z0-9-]+$ ]] || unknown "gh has no signed-in login"

{ if [ -n "$num" ]; then
    printf 'Seen again in another installation: %s merged pull requests, category %s.\n' "$prs" "$cat"
  else
    printf 'A review cause recurred on %s merged pull requests in one installation.\n\nCategory: %s, %s\n' "$prs" "$cat" "$desc"
  fi
  printf '\nCauses, as labelled:\n'; sed 's/^/- /' "$WORK/causes"; printf '\nlearning-fp:%s\n' "$fp"
} > "$WORK/body"
title="Review learning: $cat"
{ [ -n "$num" ] || printf '%s\n\n' "$title"; cat "$WORK/body"; } > "$WORK/text"
cls="$(bash "$HERE/scrub-check.sh" --text-file "$WORK/text" --instance "$inst")"; rc=$?
[ "$rc" -ne 1 ] || { echo "report-upstream: the scrub check refused the draft ($cls), so nothing is posted"; exit 1; }
[ "$rc" -eq 0 ] || unknown "the scrub check could not run (exit $rc: $cls), so nothing is posted"
if [ -n "$num" ]; then target="comment on $up#$num"; else target="open an issue on $up"; fi
{ printf 'report-upstream: will %s as %s\n' "$target" "$login"
  [ -n "$num" ] || printf -- '--- title ---\n%s\n' "$title"
  printf -- '--- body ---\n'; cat "$WORK/body"; } > "$WORK/block"
hash="$(sha < "$WORK/block")"
if [ "$shown" != "$hash" ]; then
  if [ -z "$shown" ]; then cat "$WORK/block"; echo "shown: $hash"; exit 0; fi
  { cat "$WORK/block"; echo "shown: $hash"; } >&2
  echo "report-upstream: the text changed since it was shown, so nothing is posted; show it again"; exit 7
fi

if [ -n "$num" ]; then
  url="$(gh api "repos/$up/issues/$num/comments" -F body=@"$WORK/body" --jq .html_url 2>/dev/null </dev/null)"; how=commented
else
  url="$(gh api "repos/$up/issues" -f title="$title" -F body=@"$WORK/body" --jq .html_url 2>/dev/null </dev/null)"; how=opened
fi
[[ "$url" =~ ^https:// ]] || unknown "posting to $up failed; nothing recorded"
printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$fp" "$url" "$how" "$week" >> "$REPORTED" \
  && awk -F'\t' -v f="$fp" '$1 != f' "$PENDING" > "$WORK/pending" && cat "$WORK/pending" > "$PENDING" \
  || { echo "report-upstream: posted $url, but recording it in $LEDGER failed" >&2; exit 2; }
echo "report-upstream: $how $url"
