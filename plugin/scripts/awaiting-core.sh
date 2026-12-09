#!/usr/bin/env bash
# awaiting-core.sh <instance> — the core's half of AWAITING.json. Started detached by `tick-end.sh record`,
# after the render, and by nothing a gate script reaches. core.render off, no AWAITING.json, no plugin/core
# or no interpreter (loopd-python exit 3): nothing happens. Otherwise plugin/core checks a copy of the file
# against awaiting.schema.json and renders its rows, and core-shadow.sh records a rendering that differs
# from the stored `rendered`, an invalid document included. on: the core's rendering first replaces
# `rendered` (`renderer: core`), when the file has not changed meanwhile. Never touches AWAITING.md.
#   awaiting-core.sh --stored <AWAITING.json>   prints the stored rendering; exit 0 rows · 1 none · 9 unreadable
# Exit: 0 · 2 usage. Reasoning: docs/loopd-core-adr.md, loopd-core task-006. Tests: tests/awaiting-json.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
SELF=scripts/awaiting-core.sh

stored() {
  python3 -c '
import json, sys
try: d = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError): sys.exit(9)
if not isinstance(d, dict) or not isinstance(d.get("rendered"), str): sys.exit(9)
sys.stdout.write(d["rendered"]); sys.exit(0 if d.get("rows") else 1)' "$1"
}
if [ "${1:-}" = --stored ]; then [ $# -eq 2 ] || exit 2; stored "$2"; exit; fi
[ $# -eq 1 ] || exit 2
inst="$1"; json="$inst/${AB_AWAITING%.md}.json"
ab_is_bundle "$inst" && [ -f "$json" ] && [ -f "$HERE/../core/__main__.py" ] || exit 0
mode="$(bash "$HERE/core-shim.sh" --instance "$inst" --flag render 2>/dev/null)"
case "$mode" in shadow|on) ;; *) exit 0 ;; esac
py="$("$HERE/loopd-python" 2>/dev/null)"; found=$?
if [ "$found" -ne 0 ]; then
  [ "$found" -eq 3 ] || bash "$HERE/core-shadow.sh" "$inst" "$SELF" resolver "$found"
  exit 0
fi
pyc="${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache"
snap="$(mktemp "${TMPDIR:-/tmp}/awaiting-core.XXXXXX" 2>/dev/null)" || exit 0
trap 'rm -f "$snap" "$snap.bash" "$snap.core"' EXIT
cp "$json" "$snap" 2>/dev/null || exit 0
stored "$snap" > "$snap.bash" 2>/dev/null; rc=$?

if [ "$mode" = on ]; then
  "$py" -I -X "pycache_prefix=$pyc" "$HERE/../core" --instance "$inst" render "$snap" > "$snap.core" 2>/dev/null </dev/null &
  pid=$!
  ( sleep 2; kill -9 "$pid" 2>/dev/null ) >/dev/null 2>&1 &
  dog=$!
  wait "$pid" 2>/dev/null; x=$?
  kill "$dog" 2>/dev/null
  case "$x" in
    0|1) python3 - "$json" "$snap" "$snap.core" <<'PY' 2>/dev/null
import json, os, sys
page, snap, core = sys.argv[1:4]
text = open(page, encoding="utf-8").read()
if text == open(snap, encoding="utf-8").read():
    doc = json.loads(text)
    doc["rendered"] = open(core, encoding="utf-8").read()
    doc["renderer"] = "core"
    with open("%s.tmp.%d" % (page, os.getpid()), "w", encoding="utf-8") as f:
        json.dump(doc, f, ensure_ascii=False, indent=1); f.write("\n")
    os.replace(f.name, page)
PY
      ;;
  esac
fi
bash "$HERE/core-shadow.sh" "$inst" "$SELF" run "$py" "$pyc" "$snap.bash" "$rc" render "$snap"
exit 0
