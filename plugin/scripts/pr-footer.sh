#!/usr/bin/env bash
# pr-footer.sh — sign a role agent's PR body with the resolved `prFooter`, or label the PR.
#   pr-footer.sh <body-file> [--instance <bundle>]   (else the cwd repo's .git/loopd-bundle)
#   pr-footer.sh --label --repo <o>/<r> --pr <n>
# Body: appends the footer after one blank line as the last line, once; a body carrying it
# (or the default) is left byte-identical. Absent/null ⇒ the default; none, empty ⇒ no footer.
# Label: adds `loopd` only when the repo already has that label; never creates one.
# Exit 0 signed, nothing to do, or `footer: unknown` / `label: unknown` on stderr ·
# 2 usage, or a prFooter value it refuses (the file unchanged).
# Rules: plugin/seed/CONVENTIONS.md → "Run the shape reader on your draft"; tests/pr-footer.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "$0")" && pwd)"
DEFAULT='supported by **loopd** :space_invader:'
usage() { echo "usage: pr-footer.sh <body-file> [--instance <bundle>] | --label --repo <o>/<r> --pr <n>" >&2; exit 2; }

body=; inst=; label=0; repo=; pr=
while [ $# -gt 0 ]; do
  case "$1" in
    --label) label=1; shift ;;
    --instance|--repo|--pr)
      [ $# -ge 2 ] || usage
      case "$1" in --instance) inst="$2" ;; --repo) repo="$2" ;; --pr) pr="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) [ -z "$body" ] || usage; body="$1"; shift ;;
  esac
done

if [ "$label" = 1 ]; then
  [ -z "$body" ] && [ -z "$inst" ] || usage
  case "$repo" in */*) ;; *) usage ;; esac
  case "$pr" in ''|*[!0-9]*) usage ;; esac
  out="$(gh api -i "repos/$repo/labels/loopd" 2>/dev/null)"
  status="$(printf '%s\n' "$out" | awk 'NR == 1 { print $2; exit }')"
  case "$status" in
    404) exit 0 ;;
    200)
      name="$(printf '%s\n' "$out" | awk 'f; /^\r?$/ { f = 1 }' | jq -r '.name' 2>/dev/null)"
      if [ "$name" = loopd ] && gh pr edit "$pr" --repo "$repo" --add-label loopd >/dev/null 2>&1; then
        exit 0
      fi ;;
  esac
  echo "label: unknown" >&2
  exit 0
fi

[ -n "$body" ] && [ -z "$repo" ] && [ -z "$pr" ] || usage
[ -f "$body" ] && [ -r "$body" ] && [ -w "$body" ] || { echo "pr-footer: cannot read and write $body" >&2; exit 2; }

if [ -z "$inst" ]; then
  cd_="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" &&
    [ -f "$cd_/loopd-bundle" ] && IFS= read -r inst < "$cd_/loopd-bundle"
fi
[ -n "$inst" ] && [ -f "$inst/instance.config.json" ] || { echo "footer: unknown" >&2; exit 0; }

json="$(bash "$HERE/resolve-config.sh" --instance "$inst" --json prFooter 2>/dev/null)"; rc=$?
case "$rc" in
  0) footer="$(printf '%s' "$json" | python3 -I -c '
import json, re, sys
v = json.loads(sys.stdin.read())
def refuse(why): sys.stderr.write("pr-footer: prFooter refused: %s\n" % why); sys.exit(2)
if not isinstance(v, str): refuse("not a string")
if v.strip() == "" or v.strip().lower() == "none": sys.exit(3)
if "\n" in v or "\r" in v: refuse("it holds a newline")
if len(v) > 120: refuse("over 120 characters")
if re.match(r"(?i)\s|none|[-*+](\s|$)|\d+[.)](\s|$)|#|\||```|~~~", v): refuse("it opens with whitespace, none, a list marker, #, | or a fence")
sys.stdout.write(v + "x")
')"; rc=$?
    case "$rc" in 0) footer="${footer%x}" ;; 3) exit 0 ;; *) exit 2 ;; esac ;;
  1) footer="$DEFAULT" ;;
  *) echo "footer: unknown" >&2; exit 0 ;;
esac

signed="$(FA="$footer" FB="$DEFAULT" awk '
  function rt(s) { sub(/[ \t\r]+$/, "", s); return s }
  BEGIN { a = rt(ENVIRON["FA"]); b = rt(ENVIRON["FB"]) }
  { l = rt($0); if (l == a || l == b) { print "yes"; exit } }' "$body")"
[ -z "$signed" ] || exit 0

new="$(mktemp "${TMPDIR:-/tmp}/pr-footer.XXXXXX")" || { echo "footer: unknown" >&2; exit 0; }
trap 'rm -f "$new"' EXIT
FA="$footer" awk '
  /^[ \t\r]*$/ { held = held $0 "\n"; next }
  { printf "%s%s\n", held, $0; held = ""; n++ }
  END { if (n) printf "\n"; printf "%s\n", ENVIRON["FA"] }' "$body" > "$new" && cat "$new" > "$body"
