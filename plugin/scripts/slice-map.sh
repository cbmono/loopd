#!/usr/bin/env bash
#
# slice-map.sh — a task's `pr_criteria:` (which slice PR owns which criterion) and the
# slice each `pr:` entry is bound to. One reader for the gate, the merge permit and the close.
#
#   slice-map.sh check    <task>           0 every criterion has one owner · 1 refused, named · 3 no pr_criteria
#   slice-map.sh owned    <task> <slice>   the slice's criterion numbers, ascending · 1 no such slice
#   slice-map.sh others   <task> <slice>   `<n>\t<slice>\t<url or ->` per criterion another slice owns
#   slice-map.sh slices   <task>           `<slice>\t<url ...>` per slice, the URLs bound to it
#   slice-map.sh slice    <task> <url|O/R#N>  the slice the PR is bound to in pr: · 1 unbound
#   slice-map.sh hash     <task>           the mapping's hash · 3 no pr_criteria
#   slice-map.sh baseline <task>           `pr_criteria_hash:` · 1 none recorded
#   slice-map.sh bind     <task> <url>     binds <url>, already in pr:, to the lowest unbound slice, and on the
#                                          first binding records `pr_criteria_hash:` · 1 refused
#
# Formats (SCHEMA.md → "Slice PRs"): a `pr_criteria:` entry is `<slice id> · <criterion
# numbers>`, the id an integer; a bound `pr:` entry is the one quoted string `<url> · slice <n>`.
# Exit 2 is usage or a malformed field — unknown, never clearance.
set -uo pipefail
unset CDPATH

usage() { sed -n '6,15p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
op="${1:-}"; task="${2:-}"
[ -n "$op" ] && [ -n "$task" ] || usage
[ -f "$task" ] && [ -r "$task" ] || { echo "slice-map: cannot read $task" >&2; exit 2; }

items() { # <key> -> one frontmatter list item per line (block or flow form, quotes honoured)
  LC_ALL=C awk -v k="$1" '
    NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
    /^---[[:space:]]*$/ { exit }
    /^[A-Za-z_][A-Za-z0-9_-]*:/ { on = (index($0, k ":") == 1); if (on) buf = buf substr($0, length(k) + 2) "\n"; next }
    on { buf = buf $0 "\n" }
    function emit(s) {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); sub(/^-([[:space:]]+|$)/, "", s)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      if (s != "" && s != "null" && s != "~") print s
    }
    END {
      q = ""; cur = ""; d = 0; n = length(buf); flow = (buf ~ /^[ \t]*\[/)
      for (i = 1; i <= n; i++) {
        c = substr(buf, i, 1)
        if (q != "") { if (c == q) q = ""; else cur = cur c; continue }
        if (c == "\"" || c == "\047") { q = c; continue }
        if (c == "#" && (i == 1 || substr(buf, i - 1, 1) ~ /[[:space:]]/)) {
          while (i < n && substr(buf, i + 1, 1) != "\n") i++
          continue
        }
        if (flow && c == "[") { d++; continue }
        if (flow && c == "]") { if (--d < 0) break; continue }
        if (c == "," && d > 0) { emit(cur); cur = ""; continue }
        if (c == "\n") {
          if (d <= 0 && substr(buf, i + 1) ~ /^[ \t]*-([ \t]|\n|$)/) { emit(cur); cur = "" } else cur = cur " "
          continue
        }
        cur = cur c
      }
      if (q != "" || d != 0) { printf "slice-map: unbalanced %s in %s:\n", (q != "" ? "quote" : "brackets"), k > "/dev/stderr"; exit 2 }
      emit(cur)
    }' "$task"
}

ncrit() { local out; out="$(items acceptance_criteria)" || exit 2; printf '%s\n' "$out" | grep -c . ; }

# `<slice>\t<n> <n> ...` per entry, numbers ascending; exit 2 on a malformed entry, 3 on none.
map() {
  local raw
  raw="$(items pr_criteria)" || return 2
  [ -n "$raw" ] || return 3
  printf '%s\n' "$raw" | LC_ALL=C awk '
    {
      if (!match($0, /^[0-9]+[[:space:]]*\302\267[[:space:]]*/)) { bad = $0; exit }
      id = $0; sub(/[^0-9].*$/, "", id); rest = substr($0, RLENGTH + 1)
      gsub(/[,[:space:]]+/, " ", rest); gsub(/^ | $/, "", rest)
      if (rest == "" || rest !~ /^[0-9]+( [0-9]+)*$/) { bad = $0; exit }
      if ((id + 0) in seen) { bad = "slice " id " appears twice"; exit }
      seen[id + 0] = 1
      n = split(rest, a, " "); delete s
      for (i = 1; i <= n; i++) s[a[i] + 0] = 1
      out = ""; for (k in s) out = out " " k
      m = split(out, b, " "); for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (b[j] + 0 < b[i] + 0) { t = b[i]; b[i] = b[j]; b[j] = t }
      line = ""; for (i = 1; i <= m; i++) line = line (i > 1 ? " " : "") b[i]
      print (id + 0) "\t" line
    }
    END { if (bad != "") { printf "malformed pr_criteria entry: %s\n", substr(bad, 1, 80) > "/dev/stderr"; exit 2 } }' \
    | sort -n -k1,1
  return "${PIPESTATUS[1]}"
}

# `<url>\t<slice or ->` per pr: entry.
bindings() {
  items pr | LC_ALL=C awk '{
    if (!match($0, /https?:\/\/[^[:space:]]+\/pull\/[0-9]+/)) next
    u = substr($0, RSTART, RLENGTH); rest = substr($0, RSTART + RLENGTH); s = "-"
    if (match(rest, /^[[:space:]]*\302\267[[:space:]]*slice[[:space:]]+[0-9]+[[:space:]]*$/)) { s = rest; gsub(/[^0-9]/, "", s); s = s + 0 }
    print u "\t" s }'
}

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi | cut -c1-16; }

B=""
need_map() { M="$(map)"; rc=$?; [ "$rc" -eq 0 ] || exit "$rc"; }

case "$op" in
  check)
    need_map
    n="$(ncrit)" || exit 2
    [ "$n" -gt 0 ] || { echo "slice-map: pr_criteria is set but acceptance_criteria is empty" >&2; exit 1; }
    printf '%s\n' "$M" | LC_ALL=C awk -F'\t' -v n="$n" '
      { m = split($2, a, " "); for (i = 1; i <= m; i++) { k = a[i] + 0; own[k] = own[k] (own[k] == "" ? "" : ", ") "slice " $1; cnt[k]++ } }
      END {
        for (k in own) if (k + 0 < 1 || k + 0 > n + 0) { printf "criterion %d: no such criterion (the task has %d), claimed by %s\n", k, n, own[k]; bad = 1 }
        for (k = 1; k <= n; k++) {
          if (cnt[k] == 0) { printf "criterion %d: no owner in pr_criteria\n", k; bad = 1 }
          else if (cnt[k] > 1) { printf "criterion %d: two owners, %s\n", k, own[k]; bad = 1 }
        }
        exit bad }' >&2 || exit 1
    exit 0 ;;
  owned)
    [ -n "${3:-}" ] || usage
    need_map
    printf '%s\n' "$M" | B="$B" awk -F'\t' -v s="$3" '$1 == s + 0 && s ~ /^[0-9]+$/ { print $2; f = 1 } END { exit !f }' ;;
  others)
    [ -n "${3:-}" ] || usage
    need_map
    B="$(bindings)" || exit 2
    printf '%s\n' "$M" | B="$B" awk -F'\t' -v s="$3" '
      BEGIN { n = split(ENVIRON["B"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, "\t"); if (f[2] != "-" && !(f[2] in u)) u[f[2]] = f[1] } }
      $1 != s + 0 { m = split($2, a, " "); for (i = 1; i <= m; i++) print a[i] "\t" $1 "\t" (($1 in u) ? u[$1] : "-") }' | sort -n -k1,1 ;;
  slices)
    need_map
    B="$(bindings)" || exit 2
    printf '%s\n' "$M" | B="$B" awk -F'\t' '
      BEGIN { n = split(ENVIRON["B"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, "\t"); if (f[2] != "-") u[f[2]] = u[f[2]] (u[f[2]] == "" ? "" : " ") f[1] } }
      { print $1 "\t" u[$1] }' ;;
  slice)
    url="${3:-}"; [ -n "$url" ] || usage
    want="$(printf '%s' "$url" | sed -nE 's#^https?://[^/]+/([^/]+/[^/]+/pull/[0-9]+)$#\1#p; s#^([^/#]+/[^/#]+)\#([0-9]+)$#\1/pull/\2#p')"
    [ -n "$want" ] || usage
    bindings >/dev/null || exit 2
    got="$(bindings | awk -F'\t' -v u="/$want" '$2 != "-" && substr($1, length($1) - length(u) + 1) == u { print $2 }' | sort -u)"
    case "$(printf '%s' "$got" | grep -c .)" in
      1) printf '%s\n' "$got" ;;
      0) echo "slice-map: $want is not bound to a slice in pr: (\`<url> · slice <n>\`)" >&2; exit 1 ;;
      *) echo "slice-map: $want is bound to slices $(printf '%s' "$got" | tr '\n' ' ')in pr:" >&2; exit 1 ;;
    esac ;;
  hash)
    need_map
    printf '%s\n' "$M" | sha ;;
  baseline)
    h="$(LC_ALL=C awk 'NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next } /^---[[:space:]]*$/ { exit }
         /^pr_criteria_hash:/ { v = $0; sub(/^pr_criteria_hash:[[:space:]]*/, "", v); gsub(/["\047[:space:]]/, "", v); print v; exit }' "$task")"
    [ -n "$h" ] || exit 1
    printf '%s\n' "$h" ;;
  bind)
    url="${3:-}"; [ -n "$url" ] || usage
    want="$(printf '%s' "$url" | grep -oE 'https?://[^[:space:]]+/pull/[0-9]+')" || usage
    need_map
    B="$(bindings)" || exit 2
    printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u && $2 != "-" { f = 1 } END { exit !f }' && exit 0
    printf '%s\n' "$B" | awk -F'\t' -v u="$want" '$1 == u { f = 1 } END { exit !f }' \
      || { echo "slice-map: $want is not in the pr: of $task" >&2; exit 1; }
    free="$(printf '%s\n' "$M" | B="$B" awk -F'\t' '
      BEGIN { n = split(ENVIRON["B"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, "\t"); if (f[2] != "-") t[f[2]] = 1 } }
      !($1 in t) { print $1; exit }')"
    [ -n "$free" ] || { echo "slice-map: every slice already has a PR, so $want binds to none" >&2; exit 1; }
    h="$(printf '%s\n' "$M" | sha)"
    tmp="$(dirname "$task")/.slice-map.$$.md"
    entries="$(printf '%s\n' "$B" | awk -F'\t' -v u="$want" -v f="$free" '
      NF { if ($1 == u) { if (!d) print u " \302\267 slice " f; d = 1 } else print ($2 == "-") ? $1 : $1 " \302\267 slice " $2 }')"
    hashed=0; "$0" baseline "$task" >/dev/null && hashed=1
    E="$entries" LC_ALL=C awk -v h="$h" -v hashed="$hashed" '
      function out_pr(   n, i, L) { print "pr:"; n = split(ENVIRON["E"], L, "\n"); for (i = 1; i <= n; i++) if (L[i] != "") print "  - \"" L[i] "\""
                                    if (!hashed) print "pr_criteria_hash: " h; done = 1 }
      NR == 1 { print; fm = ($0 ~ /^---[[:space:]]*$/); next }
      fm && /^---[[:space:]]*$/ { inpr = 0; if (!done) out_pr(); fm = 0; print; next }
      fm && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = 0; if (index($0, "pr:") == 1) { inpr = 1; out_pr(); next } }
      fm && inpr { next }
      { print }' "$task" > "$tmp" || { rm -f "$tmp"; exit 2; }
    cat "$tmp" > "$task" || { rm -f "$tmp"; exit 2; }
    rm -f "$tmp"
    [ "$("$0" slice "$task" "$want" 2>/dev/null)" = "$free" ] || { echo "slice-map: the binding did not land in $task" >&2; exit 2; }
    echo "bound $want to slice $free" ;;
  *) usage ;;
esac
