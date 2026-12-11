#!/usr/bin/env bash
# script-rules.sh <plugin-root> — the allow rules init-bundle.sh 1e writes: one exact-version rule
# per read-only script of data/script-classes.txt, on the logical root, or its real path when the
# logical one has whitespace. Reads allow rules on stdin and names the ones 1e replaces or keeps.
# Out: `root<TAB><path>` (exit 0 and 5), then `want|stale|newer<TAB><rule>` and
# `unowned|gone<TAB><root/version path><TAB><rule>` (5 prints only these); `bad<TAB><path>` on 3.
# `gone`: an absolute path with no quote, `~` or `$` whose exact version is absent, or whose
# whole-segment `*` version has no version left; init removes it. Any other foreign rule is `unowned`.
# Exit: 0 printed · 2 usage · 3 the path cannot be named in a rule · 4 not a plugin cache install
# · 5 the list is missing, empty, unparseable or names a script that is not there. Read by
# init-bundle.sh and welcome.sh check; docs/operations.md -> "Per-instance settings".
set -uo pipefail
unset CDPATH

root="${1:-}"
[ -n "$root" ] && [ -d "$root" ] || { echo "usage: script-rules.sh <plugin-root>  (rules on stdin)" >&2; exit 2; }
real="$(cd "$root" 2>/dev/null && pwd -P)"; root="$(cd "$root" 2>/dev/null && pwd)"
case "$root" in *[[:space:]]*) base="$real" ;; *) base="$root" ;; esac
case "$base" in ""|*[[:space:]]*|*[\'\$\&\;\#\*\?\[]*) printf 'bad\t%s\n' "${base:-$root}"; exit 3 ;; esac

. "$(dirname "${BASH_SOURCE[0]:-$0}")/plugin-name.sh"
ab_plugin_name "$base" || exit 4
mk="${base%/*}"
case "${mk##*/}|${mk%/*/*}|$base" in
  *'"'*|*'\'*|*'('*|*')'*) exit 4 ;;
  "$PLUGIN_NAME"\|*/plugins/cache\|*) ;;
  *) exit 4 ;;
esac

printf 'root\t%s\n' "$base"
cls=""
[ -t 0 ] || cls="$(P="$mk/" L="${root%/*}/" R="${real%/*}/" V="${base##*/}" N="$PLUGIN_NAME" awk '
  function newer(a, b,   x, y, i, n, m) {
    n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
    for (i = 1; i <= n; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
    return 0 }
  function own(p) { return p == P || p == L || p == R }
  BEGIN { P = ENVIRON["P"]; L = ENVIRON["L"]; R = ENVIRON["R"]; V = ENVIRON["V"]; N = ENVIRON["N"] }
  index($0, "\t") { next }
  {
    s = $0; if (substr(s, 1, 5) != "Bash(") next
    s = substr(s, 6); b = substr(s, 1, 5) == "bash "; if (b) s = substr(s, 6)
    i = index(s, "/plugins/cache/"); if (!i) next
    n = split(substr(s, i + 15), p, "/"); if (n < 4 || p[2] != N || p[4] != "scripts") next
    pre = substr(s, 1, i + 14) p[1] "/" p[2] "/"
    if (!own(pre)) { print "cand\t" pre p[3] "\t" $0; next }
    if (p[3] == "*" && n == 5 && p[5] == "*)") { print "stale\t" $0; next }
    if (pre != P && pre != R) next
    if (b || p[3] == "" || p[3] ~ /\*/ || p[3] == V || n != 5 || p[5] !~ /^[A-Za-z0-9_.-]+\.sh \*\)$/) next
    print (newer(p[3], V) ? "newer" : "stale") "\t" $0 }')"
gone() {
  local d="${1%/*}" v="${1##*/}"
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *[\'\"~\$]*) return 1 ;; esac
  case "$d" in *\**) return 1 ;; esac
  case "$v" in
    \*) [ ! -d "$d" ] || { [ -r "$d" ] && [ -z "$(find "$d" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)" ]; } ;;
    ""|*\**) return 1 ;;
    *) [ ! -d "$1" ] ;;
  esac
}
extra=""
while IFS=$'\t' read -r p r; do
  [ -n "$p" ] || continue
  if gone "$p"; then c=gone
  else case "$p" in *[[:space:]]*|*\**) ;; *) [ -d "$p" ] && continue ;; esac; c=unowned; fi
  extra="$extra$(printf '%s\t%s\t%s' "$c" "$p" "$r")"$'\n'
done <<EOS
$(printf '%s\n' "$cls" | sed -n 's/^cand	//p')
EOS
extra="${extra%$'\n'}"

list="$base/data/script-classes.txt"
ro="$(bash "$base/scripts/script-classes.sh" read-only "$list" 2>/dev/null)" &&
  wr="$(bash "$base/scripts/script-classes.sh" writing "$list" 2>/dev/null)" &&
  [ -n "$ro" ] &&
  [ "$(printf '%s\n' "$ro" "$wr" | grep -c .)" = "$(grep -c '[^[:space:]]' "$list")" ] ||
  { [ -z "$extra" ] || printf '%s\n' "$extra"; exit 5; }
while IFS= read -r n; do
  case "$n" in "") ;; *[!A-Za-z0-9_.-]*|.*) [ -z "$extra" ] || printf '%s\n' "$extra"; exit 5 ;;
    *) [ -f "$base/scripts/$n" ] || { [ -z "$extra" ] || printf '%s\n' "$extra"; exit 5; } ;; esac
done <<EOS
$ro
$wr
EOS

printf '%s\n' "$ro" | while IFS= read -r n; do printf 'want\tBash(%s/scripts/%s *)\n' "$base" "$n"; done
printf '%s\n' "$cls" | grep -v -e '^cand	' -e '^$'
[ -z "$extra" ] || printf '%s\n' "$extra"
exit 0
