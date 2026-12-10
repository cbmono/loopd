#!/usr/bin/env bash
# yolo-keep-guards.sh — the one reader of `yoloKeepGuards`: the guards a bundle keeps human under yolo.
#   yolo-keep-guards.sh [--instance DIR] [--index] [--parsed | <guard>...]
# Reads the tracked instance.config.json at the committed HEAD (--index: the index), never the
# working tree and never instance.config.local.json. No <guard>: prints the list. With guards:
# `keep <guard>` for the first one listed, else `take`; any non-empty list keeps `unclassed`.
# --parsed prints the key's canonical value, `absent` or `unreadable`, for commit-as.sh's guard.
# Legal values: concern-class.sh --list, unclassed, pre-mortem, paraphrase, qa-disagreement.
# Exit: 0 take, or printed · 1 keep · 2 usage · 3 `keep unknown` — an unknown value, a non-list
# or an unreadable HEAD keeps every guard. Reasoning: the companion's AUTONOMY.md, "Questions under".
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
usage() { sed -n '3p' "$0" | sed 's/^# *//' >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "yolo-keep-guards: python3 is required" >&2; exit 2; }

inst="."; rev="HEAD:"; parsed=0; guards=()
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --index) rev=":"; shift ;;
    --parsed) parsed=1; shift ;;
    -*) usage ;;
    *) guards+=("$1"); shift ;;
  esac
done
[ "$parsed" -eq 0 ] || [ "${#guards[@]}" -eq 0 ] || usage
inst="$(cd "$inst" 2>/dev/null && pwd)" || usage
legal="$(bash "$HERE/concern-class.sh" --list) unclassed pre-mortem paraphrase qa-disagreement" || exit 2

got=0; raw="$(git -C "$inst" show "${rev}./instance.config.json" 2>/dev/null)" || got=1
printf '%s' "$raw" | python3 -c '
import json, sys

got, parsed, legal, guards = sys.argv[1] == "0", sys.argv[2] == "1", sys.argv[3].split(), sys.argv[4:]
value, readable = None, got
if got:
    try:
        doc = json.loads(sys.stdin.read())
        readable = isinstance(doc, dict)
        value = doc.get("yoloKeepGuards") if readable else None
    except ValueError:
        readable = False
if parsed:
    if got and not readable:
        print("unreadable")
    else:
        print("absent" if value is None else json.dumps(value, sort_keys=True, ensure_ascii=False))
    sys.exit(0)
if any(g not in legal for g in guards):
    sys.stderr.write("yolo-keep-guards: not a guard: %s\n" % " ".join(g for g in guards if g not in legal))
    sys.exit(2)
if value is None and readable:
    value = []
if not isinstance(value, list) or any(not isinstance(v, str) or v not in legal for v in value):
    print("keep unknown")
    sys.exit(3)
if not guards:
    if value:
        print("\n".join(value))
    sys.exit(0)
for g in guards:
    if g in value or (g == "unclassed" and value):
        print("keep " + g)
        sys.exit(1)
print("take")
' "$got" "$parsed" "$legal" ${guards[@]+"${guards[@]}"}
