#!/usr/bin/env bash
# scrub-check.sh — refuse a text that names a repo, org, URL, path, login or code; reads the text on stdin.
#   scrub-check.sh [--lines] [--deny <word>]... < text
# Each --deny word (a repo, org or login) is refused case-insensitively as a whole word; --lines checks each line as
# one text. Prints the first hit's class: multiline, nonascii, url, path, login, code or name.
# Exit 0 clean · 1 a hit · 2 usage. Gates every review-label.sh cause (D14). Reasoning: learn-from-pr-reviews/task-002.
set -uo pipefail
usage() { echo "usage: scrub-check.sh [--lines] [--deny <word>]... < text" >&2; exit 2; }
deny=(); lines=0
while [ $# -gt 0 ]; do
  case "$1" in
    --deny) [ $# -ge 2 ] || usage; deny+=("$2"); shift 2 ;;
    --lines) lines=1; shift ;;
    *) usage ;;
  esac
done
t="$(cat)"
hit() { echo "$1"; exit 1; }
[ "$lines" -eq 1 ] || [ "$(printf '%s' "$t" | LC_ALL=C tr -d '\n\r\t' | wc -c)" -eq "$(printf '%s' "$t" | LC_ALL=C wc -c)" ] || hit multiline
printf '%s\n' "$t" | LC_ALL=C grep -q '[^ -~]' && hit nonascii
lc="$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')"
grep -Eq '[a-z][a-z0-9+.-]*://|www\.|\b[a-z0-9-]+\.(com|org|net|io|dev|ai|app|de|co|uk|eu)\b' <<<"$lc" && hit url
grep -Eq '[a-z0-9_.-]/[a-z0-9_.-]|(^|[[:space:]])[~.]?/[a-z0-9_]|\b[a-z0-9_-]+\.(sh|py|ts|tsx|js|jsx|md|json|ya?ml|toml|txt|go|rb|rs|java|kt|sql|c|h|cpp|cs|php|lock|env)\b' <<<"$lc" && hit path
grep -Eq '@[a-z0-9]' <<<"$lc" && hit login
grep -Eq '[`{}<>$=\\|]|\(\)|::|->|=>|(^|[[:space:]])--?[a-z]|\b[a-z]+_[a-z0-9_]+\b' <<<"$lc" || grep -Eq '\b[a-z]+[A-Z][A-Za-z]*\b' <<<"$t" && hit code
for w in ${deny[@]+"${deny[@]}"}; do
  w="$(printf '%s' "$w" | tr '[:upper:]' '[:lower:]' | sed 's/\[bot\]$//')"
  [ "${#w}" -ge 2 ] || continue
  awk -v w="$w" 'BEGIN { n = length(w) } { s = $0
    while ((i = index(s, w)) > 0) { b = substr(s, i - 1, 1); a = substr(s, i + n, 1)
      if ((i == 1 || b !~ /[a-z0-9_-]/) && a !~ /[a-z0-9_-]/) { f = 1; exit } s = substr(s, i + 1) } } END { exit !f }' <<<"$lc" && hit name
done
exit 0
