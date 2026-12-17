#!/usr/bin/env bash
# dispatchable-ready.sh — the ONE reader of "which `ready` tasks could step 3 dispatch?"
#   Usage: dispatchable-ready.sh [--instance DIR] [--first] [--stacked | --wanted]
# Prints `/projects/<slug>/tasks/<id>.md` per task: `ready`, outside a done project, kind build
# (task, else project, else build), no open_questions, every depends_on (a path, or a bare id: the
# same project's `<id>.md`, else its one file named `<id>-…`, by lib/dep-resolve.awk) done or
# cancelled — unresolvable is unmet — then project-paused.sh and task-owner.sh not 1.
# Their exit 2 COUNTS: doubt never hides work. Cheapest gates first; `--first` stops at one.
# `--stacked` adds `<path> stacked-on <dep>` for a `stacked: true` task (else project) whose one unmet dependency, in its
# target_repo, is in-review with a stacked.sh fact under an hour old; `--wanted`: each such dependency of a ready or draft one.
# Exit 0 answered · 2 cannot read · 3 usage. Tests: tick-delta.test.sh, stacked-dispatch.test.sh.
set -uo pipefail
unset CDPATH

inst="."; first=0; stk=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || exit 3; inst="$2"; shift 2 ;;
    --first) first=1; shift ;;
    --stacked) stk=1; shift ;;
    --wanted) stk=2; shift ;;
    *) echo "Usage: $(basename "$0") [--instance DIR] [--first] [--stacked | --wanted]" >&2; exit 3 ;;
  esac
done
root="$(cd "$inst" 2>/dev/null && pwd)" || exit 2
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
RULE="$(cat "$here/lib/dep-resolve.awk")" || exit 2
facts=""; [ "$stk" -eq 1 ] && . "$here/bundle-paths.sh" 2>/dev/null && facts="$root/$AB_TICK_COST/stackable"

files=()
for f in "$root"/projects/*/project.md "$root"/projects/*/tasks/*.md; do
  [ -f "$f" ] && files+=("$f")
done
[ "${#files[@]}" -gt 0 ] || exit 0

cands="$(awk -v rootlen="${#root}" -v stk="$stk" -v facts="$facts" -v now="$(date +%s)" -v fresh=3600 "$RULE"'
  function flush() {
    if (cur == "") return
    if (isproj) { pkind[slug] = kd; pst[slug] = st; pstk[slug] = sk; prepo[slug] = tr; return }
    status[cur] = st; kindof[cur] = kd; slugof[cur] = slug; nq[cur] = q; depsof[cur] = deps; stkof[cur] = sk; repoof[cur] = tr
  }
  function repo(t) { return repoof[t] != "" ? repoof[t] : prepo[slugof[t]] }
  function add(v,   k) {
    sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v)
    if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
    if (v == "") return
    if (key == "open_questions") q++
    else deps = deps "\t" v
  }
  # Quote-aware: a `,` or `]` inside a quoted entry neither splits nor ends the list.
  function scan(s,   i, c) {
    for (i = 1; i <= length(s); i++) {
      c = substr(s, i, 1)
      if (qt != "") { if (c == qt) qt = ""; buf = buf c; continue }
      if (c == "\"" || c == "\047") { qt = c; buf = buf c }
      else if (c == "]") { add(buf); buf = ""; inlist = 0; return }
      else if (c == ",") { add(buf); buf = "" }
      else if (c == "#" && buf ~ /(^|[[:space:]])$/) { return }
      else buf = buf c
    }
  }
  FNR == 1 {
    flush(); cur = substr(FILENAME, rootlen + 1); isproj = (cur ~ /\/project\.md$/)
    slug = cur; sub(/^\/projects\//, "", slug); sub(/\/.*/, "", slug)
    st = ""; kd = ""; sk = "-"; tr = ""; q = 0; deps = ""; infm = 1; fmdone = 0; inlist = 0; inblock = 0
    if ($0 == "---") next
    # A project.md is read as the fingerprint walk reads it, delimited or not.
    if (!isproj) infm = 0
  }
  fmdone || !infm { next }
  $0 == "---" { fmdone = 1; next }
  inlist { scan($0); next }
  inblock {
    if ($0 ~ /^[[:space:]]*-([[:space:]]|$)/) { v = $0; sub(/^[[:space:]]*-/, "", v); sub(/[[:space:]]+#.*$/, "", v); add(v); next }
    if ($0 ~ /^[[:space:]]*(#.*)?$/) next
    inblock = 0
  }
  /^(status|kind|stacked|target_repo):/ {
    v = $0; sub(/^[a-z_]+:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
    gsub(/["\047]/, "", v); sub(/[[:space:]]+$/, "", v)
    if ($0 ~ /^status:/ && st == "") st = v
    if ($0 ~ /^kind:/ && kd == "") kd = v
    if ($0 ~ /^stacked:/ && sk == "-") sk = v
    if ($0 ~ /^target_repo:/ && tr == "") tr = tolower(v)
    next
  }
  /^(open_questions|depends_on):/ {
    key = $0; sub(/:.*/, "", key)
    v = $0; sub(/^[a-z_]+:[[:space:]]*/, "", v)
    if (substr(v, 1, 1) == "[") { inlist = 1; buf = ""; qt = ""; scan(substr(v, 2)) }
    else if (v == "" || substr(v, 1, 1) == "#") inblock = 1
    else add(v)
  }
  END {
    flush()
    for (i = 1; i < ARGC; i++) { k = substr(ARGV[i], rootlen + 1); if (k ~ /\/tasks\//) known[k] = 1 }
    while (facts != "" && (getline ln < facts) > 0) {
      split(ln, f, " "); if (f[1] == "stackable" && f[4] ~ /^[0-9]+$/ && now - f[4] <= fresh) fact[f[2]] = 1
    }
    for (p in status) {
      if (pst[slugof[p]] == "done" || (status[p] != "ready" && !(stk == 2 && status[p] == "draft"))) continue
      k = kindof[p]; if (k == "") k = pkind[slugof[p]]
      if (k != "" && k != "build") continue
      if (nq[p] > 0 && stk < 2) continue
      ok = 1; um = 0; w = ""; n = split(depsof[p], d, "\t")
      for (i = 2; i <= n; i++) {
        t = dep_resolve(d[i], slugof[p], known)
        if (t ~ /^unresolvable /) { ok = 0; um = 2; w = ""; break }
        if (status[t] != "done" && status[t] != "cancelled") { ok = 0; um++; u = t; if (status[t] == "in-review" && repo(p) == repo(t)) w = w " " t }
      }
      if (ok) { if (stk < 2) print p; continue }
      s = stkof[p]; if (s == "-") s = pstk[slugof[p]]
      if (s != "true") continue
      if (stk == 2) { m = split(w, x, " "); for (i = 1; i <= m; i++) print p " stacked-on " x[i]; continue }
      if (stk && um == 1 && status[u] == "in-review" && repo(p) == repo(u) && (u in fact)) print p " stacked-on " u
    }
  }
' "${files[@]}" | sort)" || exit 2

[ -n "$cands" ] || exit 0
while IFS= read -r line; do
  p="${line%% *}"
  for gate in project-paused.sh task-owner.sh; do
    rc=0
    ( cd "$root" && bash "$here/$gate" "$root$p" >/dev/null 2>&1 ) || rc=$?
    [ "$rc" -eq 1 ] && continue 2
  done
  printf '%s\n' "$line"
  [ "$first" -eq 1 ] && exit 0
done <<EOF
$cands
EOF
exit 0
