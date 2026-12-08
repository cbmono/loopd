#!/usr/bin/env bash
# core-shadow.sh <instance> <caller> run <python> <pycache> <bash-out> <bash-rc> <verb> [<arg>...]
# core-shadow.sh <instance> <caller> resolver <exit>
# Started detached by core-shim.sh, never by hand. Both forms append to the day's record,
# <instance>/.loopd/.core-diff/<UTC date>.jsonl, in a directory that ignores itself.
# run: `plugin/core shadow` compares one read-only verb with the bash answer in <bash-out> and
# appends its counts and any divergence; killed after 2 s. A non-zero exit appends an `error` line.
# resolver: appends loopd-python's failed exit, `gate` true when <caller> is a GATE_FILES entry.
# Writes nothing outside a bundle. Exit: 0 · 2 usage. Reasoning: docs/loopd-core-adr.md.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2

[ $# -ge 4 ] || exit 2
inst="$1"; script="$2"; what="$3"; shift 3
dir="$inst/$AB_DIR/.core-diff"

ready() {
  ab_is_bundle "$inst" && [ ! -L "$inst/$AB_DIR" ] && [ ! -L "$dir" ] && mkdir -p "$dir" 2>/dev/null \
    && { [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"; }
}
plain() { printf '%s' "$1" | LC_ALL=C tr -d '\000-\037"\\'; }
line() { printf '%s,"script":"%s","t":"%s"}\n' "$1" "$(plain "$script")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$dir/$(date -u +%Y-%m-%d).jsonl"; }

case "$what" in
  run)
    [ $# -ge 5 ] || exit 2
    py="$1"; pyc="$2"; out="$3"; rc="$4"; verb="$5"; shift 5
    trap 'rm -f "$out"' EXIT
    ready || exit 0
    "$py" -I -X "pycache_prefix=$pyc" "$HERE/../core" shadow --instance "$inst" --script "$script" \
      --log-dir "$dir" --bash-out "$out" --bash-rc "$rc" "$verb" "$@" </dev/null >/dev/null 2>&1 &
    pid=$!; n=0
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n+1)); done
    if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null; fi
    wait "$pid" 2>/dev/null; x=$?
    [ "$x" -eq 0 ] || line "{\"k\":\"error\",\"verb\":\"$(plain "$verb")\",\"exit\":$x"
    ;;
  resolver)
    case "$1" in ''|*[!0-9]*) exit 2 ;; esac
    ready || exit 0
    gate=false
    sed -n '/^GATE_FILES="$/,/^"$/p' "$HERE/required-checks.sh" 2>/dev/null | grep -Fxq "plugin/$script" && gate=true
    line "{\"k\":\"resolver\",\"exit\":$1,\"gate\":$gate"
    ;;
  *) exit 2 ;;
esac
exit 0
