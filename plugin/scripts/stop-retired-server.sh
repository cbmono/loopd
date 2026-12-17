#!/usr/bin/env bash
#
# stop-retired-server.sh — stops a retired board server still running for this bundle.
#
#   Usage: stop-retired-server.sh [BUNDLE]    (default: the current directory)
#
# Signals only the pid the board dir's .serve record names when its root is this bundle and
# the pid's start time and command line (`python3 -`) still match; waits 10 s, never SIGKILL.
# Exits 0 (stopped, or none of this bundle's runs), 3 (a symlinked board dir or record),
# 4 (still running after the wait). Why: docs/operations.md → "The board server is retired".
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2

root="$(cd "${1:-.}" 2>/dev/null && pwd -P)" || exit 0
ab_is_bundle "$root" || exit 0
dir="$root/$AB_BOARD_DIR"
rec="$dir/.serve"

if [ -L "$dir" ] || [ -L "$rec" ]; then
  echo "  refuse  $AB_BOARD_DIR is a symlink — no board server stopped; remove the link by hand"
  exit 3
fi
[ -f "$rec" ] || exit 0

started() { ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }
running() { kill -0 "$1" 2>/dev/null && case "$(ps -o stat= -p "$1" 2>/dev/null)" in *Z*) false ;; esac; }

port="" pid="" owner_root="" start=""
{ read -r port; read -r pid; read -r owner_root; read -r _; read -r start; } 2>/dev/null < "$rec"
case "$pid" in ''|*[!0-9]*) exit 0 ;; esac
[ "$owner_root" = "$root" ] || exit 0
running "$pid" || exit 0
[ -n "$start" ] && [ "$(started "$pid")" = "$start" ] || exit 0
read -r a b c <<<"$(ps -o args= -p "$pid" 2>/dev/null)"
a="$(printf '%s' "${a##*/}" | tr '[:upper:]' '[:lower:]')"
case "$a" in python*) ;; *) exit 0 ;; esac
[ "$b" = - ] && [ -z "$c" ] || exit 0

kill -TERM "$pid" 2>/dev/null || exit 0
i=0
while running "$pid" && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
if running "$pid" && [ "$(started "$pid")" = "$start" ]; then
  echo "  warn  the board server (pid $pid, port ${port:-?}) did not stop within 10 s — left running"
  exit 4
fi
echo "  stopped  the retired board server for this bundle (pid $pid, port ${port:-?})"
