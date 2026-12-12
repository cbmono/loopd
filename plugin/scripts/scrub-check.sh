#!/usr/bin/env bash
# scrub-check.sh — refuse a text that names a repo, org, URL, IP, path, file, login or code; reads the text on stdin.
#   scrub-check.sh [--lines] [--deny <word>]... < text
# Each --deny word (a repo, org or login) is refused case-insensitively as a whole word. A dot between two word
# characters is a host, file or member (e.g., i.e. and decimals excepted). Prints the hit's class: multiline, nonascii,
# url, path, login, code or name; --lines checks each line as one text and prints `ok` or its class per line.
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
if [ "$lines" -eq 0 ] && [ "$(printf '%s' "$t" | LC_ALL=C tr -d '\n\r\t' | wc -c)" -ne "$(printf '%s' "$t" | LC_ALL=C wc -c)" ]; then
  echo multiline; exit 1
fi
lc="$(printf '%s\n' "$t" | tr '[:upper:]' '[:lower:]')"
plain="$(printf '%s\n' "$lc" | sed -E 's/(^|[^a-z0-9])(e\.g|i\.e)\./\1xx/g')"
v=()
mark() { local k; while IFS=: read -r k _; do [ -n "${v[k]:-}" ] || v[k]="$1"; done; }
mark nonascii < <(printf '%s\n' "$t" | LC_ALL=C grep -n '[^ -~]')
mark url < <(grep -nE '[a-z][a-z0-9+.-]*://|www\.|([0-9]{1,3}\.){3}[0-9]{1,3}' <<<"$lc")
mark path < <(grep -nE '[a-z_]\.[a-z0-9_]|[0-9]\.[a-z_]|[a-z0-9_.-]/[a-z0-9_.-]|(^|[[:space:]])[~.]?/[a-z0-9_]' <<<"$plain")
mark login < <(grep -nE '@[a-z0-9]' <<<"$lc")
mark code < <(grep -nE '[`{}<>$=\\|]|\(\)|::|->|=>|(^|[[:space:]])--?[a-z]|[a-z0-9]_[a-z0-9]' <<<"$lc")
mark code < <(grep -nE '[a-z0-9][A-Z]' <<<"$t")
words="$(for w in ${deny[@]+"${deny[@]}"}; do printf '%s\n' "$w" | tr '[:upper:]' '[:lower:]' | sed 's/\[bot\]$//'; done)"
mark name < <(DENY="$words" awk 'BEGIN { m = split(ENVIRON["DENY"], w, "\n") }
  { for (j = 1; j <= m; j++) { n = length(w[j]); if (n < 2) continue; s = $0; o = 0
      while ((i = index(s, w[j])) > 0) { b = substr($0, o + i - 1, 1); a = substr($0, o + i + n, 1)
        if ((o + i == 1 || b !~ /[a-z0-9_-]/) && a !~ /[a-z0-9_-]/) { print NR ":"; next }
        o += i; s = substr(s, i + 1) } } }' <<<"$lc")
n="$(printf '%s\n' "$t" | wc -l | tr -d ' ')"; rc=0
for ((i = 1; i <= n; i++)); do
  if [ -n "${v[i]:-}" ]; then rc=1; echo "${v[i]}"; [ "$lines" -eq 1 ] || break; elif [ "$lines" -eq 1 ]; then echo ok; fi
done
exit "$rc"
