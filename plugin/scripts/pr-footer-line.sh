#!/usr/bin/env bash
# pr-footer-line.sh — print the resolved `prFooter` line; the one reader of its value domain.
#   pr-footer-line.sh [--instance <bundle>]   (else the cwd repo's .git/loopd-bundle)
#   pr-footer-line.sh --default               the default line, no bundle read
# Absent/null ⇒ the default; none, empty ⇒ nothing printed, exit 3.
# Exit 0 the line on stdout · 1 unknown (no bundle, an unreadable config) · 2 usage, a
# value it refuses (why on stderr) or a validator that failed · 3 none.
# Callers: pr-footer.sh, adoption-report.sh. Rules: tests/pr-footer.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "$0")" && pwd)"
DEFAULT='supported by **loopd** :space_invader:'

usage() { echo "usage: pr-footer-line.sh [--instance <bundle>] | --default" >&2; exit 2; }
inst=
case "$#:${1-}" in
  0:) ;;
  1:--default) printf '%s\n' "$DEFAULT"; exit 0 ;;
  2:--instance) [ -n "$2" ] || usage; inst="$2" ;;
  *) usage ;;
esac

if [ -z "$inst" ]; then
  cd_="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" &&
    [ -f "$cd_/loopd-bundle" ] && IFS= read -r inst < "$cd_/loopd-bundle"
fi
[ -n "$inst" ] && [ -f "$inst/instance.config.json" ] || exit 1

json="$(bash "$HERE/resolve-config.sh" --instance "$inst" --json prFooter 2>/dev/null)"; rc=$?
case "$rc" in
  0) printf '%s' "$json" | python3 -I -c '
import json, re, sys
v = json.loads(sys.stdin.read())
def refuse(why): sys.stderr.write("pr-footer: prFooter refused: %s\n" % why); sys.exit(2)
if not isinstance(v, str): refuse("not a string")
if v.strip() == "" or v.strip().lower() == "none": sys.exit(3)
if "\n" in v or "\r" in v: refuse("it holds a newline")
if len(v) > 120: refuse("over 120 characters")
if re.match(r"(?i)\s|none|[-*+](\s|$)|\d+[.)](\s|$)|#|\||```|~~~", v): refuse("it opens with whitespace, none, a list marker, #, | or a fence")
sys.stdout.write(v + "\n")
'; rc=$?
    case "$rc" in 0|3) exit "$rc" ;; *) exit 2 ;; esac ;;
  1) printf '%s\n' "$DEFAULT" ;;
  *) exit 1 ;;
esac
