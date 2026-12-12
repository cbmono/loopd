#!/usr/bin/env bash
# yolo-promote-rules.sh --bundle DIR — the bundle's settings entries naming yolo-promote.sh, classified. Never writes.
# Out, tab-separated `<class> <file> <companion/core versions or -> <entry>`: first `want` (yolo-promote-path.sh --rule),
# then current · stale (own, older, in settings.local.json allow: the carry's input) · tracked (the same in settings.json)
# · newer (either version newer) · live (older, its core root still in installed_plugins.json) · other (not own)
# · blocked (a deny or ask entry), last `hint ... yes|no`: an open `autonomy: yolo` project and no `gate` guard.
# Own: the want rule but its two version segments, each compared by script-rules.sh's newer().
# Exit 0 printed · 1 no companion script (yolo-promote-path.sh exit 1) · 2 usage · 3 no rule can name the path
# · 4 python3 absent. Read by init-bundle.sh 1e' and welcome.sh check 6d; docs/operations.md -> "Per-instance settings".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
[ $# = 2 ] && [ "$1" = --bundle ] || { echo "usage: yolo-promote-rules.sh --bundle DIR" >&2; exit 2; }
b="$2"
rc=0; want="$(bash "$HERE/yolo-promote-path.sh" --bundle "$b" --rule 2>/dev/null)" || rc=$?
[ "$rc" = 0 ] || exit "$rc"
loc="$(bash "$HERE/yolo-promote-path.sh" --bundle "$b" 2>/dev/null)" || exit 1
command -v python3 >/dev/null 2>&1 || exit 4
script="${loc%%$'\n'*}"; core="${loc#*$'\n'}"; co="${script%/scripts/*}"

entries="$(python3 - "$b" "${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/plugins/installed_plugins.json" <<'PY' 2>/dev/null
import json, os, sys
b, reg = sys.argv[1], sys.argv[2]
for f in (".claude/settings.local.json", ".claude/settings.json"):
    try: d = json.load(open(os.path.join(b, f)))
    except Exception: continue
    p = d.get("permissions") if isinstance(d, dict) else None
    for k in ("allow", "deny", "ask"):
        l = p.get(k) if isinstance(p, dict) else None
        for e in (l if isinstance(l, list) else []):
            if isinstance(e, str) and "yolo-promote.sh" in e and "\n" not in e and "\t" not in e:
                print("%s\t%s\t%s" % (f, k, e))
def paths(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "installPath" and isinstance(v, str): yield v
            else: yield from paths(v)
    elif isinstance(o, list):
        for v in o: yield from paths(v)
try: r = json.load(open(reg))
except Exception: r = {}
for p in paths(r):
    q = os.path.realpath(p) if os.path.isdir(p) else os.path.join(os.path.realpath(os.path.dirname(p)), os.path.basename(p))
    print("reg\t-\t%s" % q)
PY
)"

printf '%s\n' "$entries" | W="$want" CP="${co%/*}" CV="${co##*/}" KP="${core%/*}" KV="${core##*/}" awk -F'\t' '
  function newer(a, b,   x, y, i, n, m) {
    n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
    for (i = 1; i <= n; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0
    return 0 }
  BEGIN { W = ENVIRON["W"]; CP = ENVIRON["CP"]; CV = ENVIRON["CV"]; KP = ENVIRON["KP"]; KV = ENVIRON["KV"]
    print "want\t-\t" CV "/" KV "\t" W }
  $1 == "reg" { reg[$3] = 1; next }
  NF == 3 { f[++n] = $1; k[n] = $2; e[n] = $3 }
  END {
    a = "Bash(" CP "/"; m = "/scripts/yolo-promote.sh --core " KP "/"
    for (i = 1; i <= n; i++) {
      s = e[i]; v = "-"
      if (k[i] != "allow") { print "blocked\t" f[i] "\t-\t" s; continue }
      if (s == W) { print "current\t" f[i] "\t" CV "/" KV "\t" s; continue }
      c = "other"
      if (index(s, a) == 1) {
        r = substr(s, length(a) + 1); j = index(r, "/"); x = substr(r, 1, j - 1); r = substr(r, j)
        if (j > 1 && index(r, m) == 1 && substr(r, length(r) - 2) == " *)") {
          y = substr(r, length(m) + 1); y = substr(y, 1, length(y) - 3)
          if (x ~ /^[A-Za-z0-9._-]+$/ && y ~ /^[A-Za-z0-9._-]+$/) {
            v = x "/" y
            if (newer(x, CV) || newer(y, KV)) c = "newer"
            else if (y != KV && ((KP "/" y) in reg)) c = "live"
            else c = (f[i] == ".claude/settings.local.json") ? "stale" : "tracked"
          }
        }
      }
      print c "\t" f[i] "\t" v "\t" s
    }
  }'

hint=no
if bash "$HERE/yolo-keep-guards.sh" --instance "$b" gate >/dev/null 2>&1; then
  for p in "$b"/projects/*/project.md; do
    [ -f "$p" ] || continue
    awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { ok = y && !d; exit }
      /^autonomy:[[:space:]]*"?yolo"?[[:space:]]*$/ { y = 1 } /^status:[[:space:]]*"?done"?[[:space:]]*$/ { d = 1 }
      END { exit !ok }' "$p" && { hint=yes; break; }
  done
fi
printf 'hint\t-\t-\t%s\n' "$hint"
