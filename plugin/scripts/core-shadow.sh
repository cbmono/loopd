#!/usr/bin/env bash
# core-shadow.sh <instance> <caller> run <python> <pycache> <bash-out> <bash-rc> <verb> [<arg>...]
# core-shadow.sh <instance> <caller> resolver <exit>
# core-shadow.sh <instance> <caller> batch <pycache> <capture prefix> <verb>
# Started detached by core-shim.sh or lib/core-state.sh, never by hand. Each form appends to the day's record,
# <instance>/.loopd/.core-diff/<UTC date>.jsonl, in a directory that ignores itself; a core run is killed after 2 s
# and a non-zero exit appends an `error` line. run: `plugin/core shadow` compares one read-only verb with the bash
# answer in <bash-out>. batch: loopd-python again (exit 3 drops the captures silently), one core parse of each
# document unchanged since its read, each lib/state-adapters.sh adapter over it, one `plugin/core shadow --batch`.
# resolver: appends loopd-python's failed exit, `gate` true for a GATE_FILES <caller>. Writes nothing outside a bundle.
# Exit: 0 · 2 usage. Reasoning: docs/loopd-core-adr.md.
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
bounded() {
  local pid dog x
  "$@" </dev/null 2>/dev/null &
  pid=$!
  ( sleep 2; kill -9 "$pid" 2>/dev/null ) >/dev/null 2>&1 &
  dog=$!
  wait "$pid" 2>/dev/null; x=$?
  kill "$dog" 2>/dev/null
  return "$x"
}
line() { printf '%s,"script":"%s","t":"%s"}\n' "$1" "$(plain "$script")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$dir/$(date -u +%Y-%m-%d).jsonl"; }

case "$what" in
  run)
    [ $# -ge 5 ] || exit 2
    py="$1"; pyc="$2"; out="$3"; rc="$4"; verb="$5"; shift 5
    trap 'rm -f "$out"' EXIT
    ready || exit 0
    bounded "$py" -I -X "pycache_prefix=$pyc" "$HERE/../core" shadow --instance "$inst" --script "$script" \
      --log-dir "$dir" --bash-out "$out" --bash-rc "$rc" "$verb" "$@" >/dev/null; x=$?
    [ "$x" -eq 0 ] || line "{\"k\":\"error\",\"verb\":\"$(plain "$verb")\",\"exit\":$x"
    ;;
  batch)
    [ $# -eq 3 ] || exit 2
    pyc="$1"; cap="$2"; verb="$3"; caps=(); docs=()
    trap 'rm -f "$cap".c.*' EXIT
    py="$("$HERE/loopd-python" 2>/dev/null)"; x=$?
    if [ "$x" -ne 0 ]; then rm -f "$cap".c.*; [ "$x" -eq 3 ] || exec bash "$0" "$inst" "$script" resolver "$x"; exit 0; fi
    ready || exit 0
    for m in "$cap".c.??????; do
      [ -s "$m" ] || continue
      if [ -f "$m.src" ]; then
        src="$(cat "$m.src")"
        [ -f "$src" ] && [ ! "$src" -nt "$m" ] && cp "$src" "$m.in" 2>/dev/null || continue
      fi
      [ -f "$m.in" ] || continue
      caps+=("$m"); docs+=("$(sed -n 2p "$m"):$m.in")
    done
    [ "${#caps[@]}" -gt 0 ] || exit 0
    bounded "$py" -I -X "pycache_prefix=$pyc" "$HERE/../core" state "${docs[@]}" > "$cap.c.dump"; x=$?
    [ "$x" -eq 0 ] || { line "{\"k\":\"error\",\"verb\":\"$(plain "$verb")\",\"exit\":$x"; exit 0; }
    awk '/^@ /{ if (f) close(f); f = substr($0, 3) ".dump"; next } { print > f }' "$cap.c.dump"
    . "$HERE/lib/state-adapters.sh"
    for m in "${caps[@]}"; do
      n=0; a=""; args=()
      while IFS= read -r l; do
        n=$((n+1)); [ "$n" -eq 1 ] && a="$l"; [ "$n" -le 3 ] || args+=("$l")
      done < "$m"
      case "$a" in ''|*[!a-z_]*) a=unknown ;; esac
      "sa_$a" ${args[@]+"${args[@]}"} < "$m.in.dump" > "$m.core" 2>/dev/null; echo "$?" > "$m.crc"
    done
    bounded "$py" -I -X "pycache_prefix=$pyc" "$HERE/../core" shadow --script "$script" --log-dir "$dir" \
      --batch "$verb" "${caps[@]}" >/dev/null; x=$?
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
