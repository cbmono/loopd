#!/usr/bin/env bash
# core-shim.sh [--instance DIR] --flag <verb>
# core-shim.sh [--instance DIR] --script <caller> <verb> [<arg>...] -- <bash command>...
# The flag core.<verb> is `resolve-config.sh core <verb>`: off, shadow or on. Absent or null is
# shadow; any other value, or a `core` that is not an object, is off, with one stderr line. off runs the bash command alone. shadow runs it,
# passes its stdout, stderr and exit code through, then starts core-shadow.sh detached. on runs
# plugin/core alone. With no interpreter (loopd-python exit 3) or no plugin/core it runs the bash
# command alone and says nothing. <caller> is relative to the plugin root (scripts/kb-sync.sh).
# forge shadows on recorded fixtures only (D24): its shadow is the bash command alone.
# criteria-owners has no bash twin: criteria-close.sh reads --flag, and absent or shadow runs it as on.
# Exit: the command's own · 2 usage. Reasoning: docs/loopd-core-adr.md. Tests: tests/core.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
CORE="$HERE/../core"

usage() { sed -n '2,3p' "$0" | sed 's/^# //' >&2; exit 2; }
inst="."; script=""; flag_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --script)   [ $# -ge 2 ] || usage; script="$2"; shift 2 ;;
    --flag)     flag_only=1; shift ;;
    -*)         usage ;;
    *)          break ;;
  esac
done
[ $# -ge 1 ] || usage
verb="$1"; shift
case "$verb" in ''|*[!a-z-]*) usage ;; esac

flag() {
  local m v=""
  m="$(bash "$HERE/resolve-config.sh" --instance "$inst" --json core 2>/dev/null)"
  case "$m" in
    ''|'{}') echo shadow; return ;;
    '{'*)    v="$(bash "$HERE/resolve-config.sh" --instance "$inst" --json core "$verb" 2>/dev/null)" ;;
    *)       v=not-an-object ;;
  esac
  case "$v" in
    '')                        echo shadow ;;
    '"off"'|'"shadow"'|'"on"') v="${v#\"}"; echo "${v%\"}" ;;
    *)                         echo "core-shim: core.$verb is not off, shadow or on; reading it as off" >&2; echo off ;;
  esac
}

if [ "$flag_only" -eq 1 ]; then
  [ $# -eq 0 ] || usage
  flag; exit 0
fi

vargs=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do vargs+=("$1"); shift; done
[ "${1:-}" = -- ] && [ $# -ge 2 ] && [ -n "$script" ] || usage
shift

mode="$(flag)"
[ "$mode" != off ] && [ -f "$CORE/__main__.py" ] || exec "$@"
[ "$mode" = on ] || [ "$verb" != forge ] || exec "$@"
py="$("$HERE/loopd-python" 2>/dev/null)"; found=$?
detach() { nohup bash "$HERE/core-shadow.sh" "$inst" "$script" "$@" </dev/null >/dev/null 2>&1 & }
if [ "$found" -ne 0 ]; then
  [ "$found" -eq 3 ] || detach resolver "$found"
  exec "$@"
fi
pyc="${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache"

if [ "$mode" = on ]; then
  exec "$py" -I -X "pycache_prefix=$pyc" "$CORE" --instance "$inst" "$verb" ${vargs[@]+"${vargs[@]}"}
fi

out="$(mktemp "${TMPDIR:-/tmp}/core-shim.XXXXXX" 2>/dev/null)" || exec "$@"
"$@" > "$out"; rc=$?
cat "$out"
detach run "$py" "$pyc" "$out" "$rc" "$verb" ${vargs[@]+"${vargs[@]}"}
exit "$rc"
