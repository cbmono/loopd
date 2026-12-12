#!/usr/bin/env bash
# scrub-check.sh — refuse a text that names a repo, org, URL, path, login, code, secret, email, host or ticket.
#   scrub-check.sh [--lines] [--deny <word>]... [--text-file <f>] [--instance <bundle>] < text
# Reads stdin unless --text-file, which may span lines. Prints the first hit's class: multiline, nonascii, url, email,
# token, ticket, hostname, path, login, code, name (a --deny word) or, with --instance, repo, org or person (a word from
# its repos, org or people). A dot between two word characters is a host, file or member (e.g., i.e. and decimals
# excepted). --lines checks each line as one text and prints `ok` or its class per line.
# Exit 0 clean · 1 a hit · 2 usage · 3 `unreadable: <why>`: an --instance config or ledger it cannot read, never a pass.
# Gates every review-label.sh cause (D14) and report-upstream.sh's text. Reasoning: learn-from-pr-reviews/task-002, task-005.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
usage() { sed -n '3p' "$0" | sed 's/^# *//' >&2; exit 2; }
deny=(); lines=0; file=""; inst=""
while [ $# -gt 0 ]; do
  case "$1" in
    --deny) [ $# -ge 2 ] || usage; deny+=("$2"); shift 2 ;;
    --text-file) [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ] || usage; file="$2"; shift 2 ;;
    --instance) [ $# -ge 2 ] && [ -f "$2/instance.config.json" ] || usage; inst="$2"; shift 2 ;;
    --lines) lines=1; shift ;;
    *) usage ;;
  esac
done
if [ -n "$file" ]; then t="$(cat "$file")"; else t="$(cat)"; fi
if [ "$lines" -eq 0 ] && [ -z "$file" ] && [ "$(printf '%s' "$t" | LC_ALL=C tr -d '\n\r\t' | wc -c)" -ne "$(printf '%s' "$t" | LC_ALL=C wc -c)" ]; then
  echo multiline; exit 1
fi
lc="$(printf '%s\n' "$t" | tr '[:upper:]' '[:lower:]')"
plain="$(printf '%s\n' "$lc" | sed -E 's/(^|[^a-z0-9])(e\.g|i\.e)\./\1xx/g')"
TLD='com|net|org|io|dev|app|co|de|ai|cloud|internal|local|lan|corp|gov|edu|uk|eu|us|info|biz'
v=()
mark() { local k; while IFS=: read -r k _; do [ -n "${v[k]:-}" ] || v[k]="$1"; done; }
mark nonascii < <(printf '%s\n' "$t" | LC_ALL=C grep -n '[^ -~]')
mark url < <(grep -nE '[a-z][a-z0-9+.-]*://|www\.|([0-9]{1,3}\.){3}[0-9]{1,3}' <<<"$lc")
mark email < <(grep -nE '[a-z0-9._%+-]+@[a-z0-9-]+\.[a-z]' <<<"$lc")
mark token < <(grep -nE '(gh[pousr]_|github_pat_|sk-|xox[abposr]-)[A-Za-z0-9_-]{8,}|AKIA[0-9A-Z]{16}|-----BEGIN|[A-Za-z0-9+_]{32,}' <<<"$t")
mark token < <(grep -nE '(password|passwd|secret|api[_ -]?key|token)[[:space:]]*[:=]' <<<"$lc")
mark ticket < <(grep -nE '(^|[^A-Za-z0-9_-])[A-Z][A-Z0-9]{1,9}-[0-9]+([^A-Za-z0-9_-]|$)|(^|[^&A-Za-z0-9])#[0-9]+' <<<"$t")
mark hostname < <(grep -nE "(^|[^a-z0-9_./-])([a-z0-9-]+\.)+($TLD)([^a-z0-9_-]|$)" <<<"$lc")
mark path < <(grep -nE '[a-z_]\.[a-z0-9_]|[0-9]\.[a-z_]|[a-z0-9_.-]/[a-z0-9_.-]|(^|[[:space:]])[~.]?/[a-z0-9_]' <<<"$plain")
mark login < <(grep -nE '@[a-z0-9]' <<<"$lc")
mark code < <(grep -nE '[`{}<>$=\\|]|\(\)|::|->|=>|(^|[[:space:]])--?[a-z]|[a-z0-9]_[a-z0-9]' <<<"$lc")
mark code < <(grep -nE '[a-z0-9][A-Z]' <<<"$t")
words() { # <class> <word>... — marks each line naming one as a whole word, case-insensitively
  local c="$1"; shift
  mark "$c" < <(DENY="$(for w; do printf '%s\n' "$w" | tr '[:upper:]' '[:lower:]' | sed 's/\[bot\]$//'; done)" awk '
    BEGIN { m = split(ENVIRON["DENY"], w, "\n") }
    { for (j = 1; j <= m; j++) { n = length(w[j]); if (n < 2) continue; s = $0; o = 0
        while ((i = index(s, w[j])) > 0) { b = substr($0, o + i - 1, 1); a = substr($0, o + i + n, 1)
          if ((o + i == 1 || b !~ /[a-z0-9_-]/) && a !~ /[a-z0-9_-]/) { print NR ":"; next }
          o += i; s = substr(s, i + 1) } } }' <<<"$lc")
}
words name ${deny[@]+"${deny[@]}"}
if [ -n "$inst" ]; then
  unreadable() { echo "unreadable: $*"; exit 3; }
  command -v jq >/dev/null 2>&1 || unreadable "jq is not on PATH"
  for f in instance.config.json instance.config.local.json; do
    [ ! -e "$inst/$f" ] || jq -e 'type == "object"' "$inst/$f" >/dev/null 2>&1 || unreadable "$f does not parse as a JSON object"
  done
  cfg() { # [--json] <key> <var>: absent is empty, any other failure exits 3
    local out rc n=$(($# - 1)); out="$(bash "$HERE/resolve-config.sh" --instance "$inst" "${@:1:$n}" 2>/dev/null)"; rc=$?
    [ "$rc" -le 1 ] || unreadable "resolve-config.sh exited $rc reading ${*:1:$n}"; printf -v "${!#}" '%s' "$out"; }
  cfg org org
  cfg defaultRepo dflt
  cfg --json people ppl
  led=""; shards=( "$inst"/.loopd/review-ledger/[0-9]*.jsonl )
  if [ -e "${shards[0]}" ]; then
    led="$(cat "${shards[@]}" | jq -r '(.repo | strings), (.login | strings | "L\t" + .)' 2>/dev/null)" \
      || unreadable "a review ledger shard does not parse"
  fi
  repos=()
  while IFS= read -r r; do [ -n "$r" ] && repos+=("$r" "${r#*/}"); done < <(
    { printf '%s\n%s\n' "$dflt" "$led" | grep -v '^L	'
      cat "$inst"/projects/*/project.md "$inst"/projects/*/tasks/*.md 2>/dev/null | sed -nE 's/^target_repo:[[:space:]]*"?([^"[:space:]]+).*/\1/p'
    } | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' | sort -u)
  words repo ${repos[@]+"${repos[@]}"}
  orgs=(); [ -z "$org" ] || orgs+=("$org")
  for r in ${repos[@]+"${repos[@]}"}; do case "$r" in */*) orgs+=("${r%%/*}") ;; esac; done
  words org ${orgs[@]+"${orgs[@]}"}
  pw="$(printf '%s' "$ppl" | jq -r '.. | (objects | keys[]), strings' 2>/dev/null)" || unreadable "people does not parse"
  people=()
  while IFS= read -r p; do [ -n "$p" ] && people+=("$p"); done < <(
    { printf '%s\n' "$pw"; printf '%s\n' "$led" | sed -n 's/^L	//p'; } \
    | awk '{ print; n = split($0, t, /[^A-Za-z0-9_-]+/); for (i = 1; i <= n; i++) if (length(t[i]) >= 3) print t[i] }' | sort -u)
  words person ${people[@]+"${people[@]}"}
fi
n="$(printf '%s\n' "$t" | wc -l | tr -d ' ')"; rc=0
for ((i = 1; i <= n; i++)); do
  if [ -n "${v[i]:-}" ]; then rc=1; echo "${v[i]}"; [ "$lines" -eq 1 ] || break; elif [ "$lines" -eq 1 ]; then echo ok; fi
done
exit "$rc"
