#!/usr/bin/env bash
#
# promote.sh — promote the named draft tasks to `ready` in one commit authored as the human.
#
#   Usage: promote.sh [--no-publish] <task-doc>...
#
# All or nothing: a task that is not `draft`, has no acceptance_criteria, has any open_questions
# entry (answered but unfolded included) or uncommitted changes refuses the whole call, nothing
# written. Only the `status:` line changes; commit-as.sh re-renders AWAITING.md once for the commit.
# `--no-publish` writes the status lines and stops: no commit, push or rebuild (reply.sh publishes).
# Exit: 0 done · 1 refused, one line per task · 2 usage · 3 a write failed, nothing committed
#       4 committed, but the push failed — nothing forced. Reasoning: session-friction/task-002.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
nopub=0; [ "${1:-}" != --no-publish ] || { nopub=1; shift; }
[ $# -ge 1 ] || { sed -n '5p' "$0" >&2; exit 2; }
case "$1" in -*) sed -n '5p' "$0" >&2; exit 2 ;; esac
command -v python3 >/dev/null 2>&1 || { echo "promote: python3 is required" >&2; exit 2; }

status_of() { awk 'NR==1{if($0!="---")exit;next} $0=="---"{exit} /^status:/{sub(/^status:[ \t]*/,"");gsub(/["\047 \t\r]/,"");print;exit}' "$1"; }

root=""; docs=(); refused=""
for doc in "$@"; do
  task="$(basename "$doc" .md)"
  [ -f "$doc" ] && [ -r "$doc" ] || { refused="${refused}$doc: no task document there"$'\n'; continue; }
  abs="$(cd "$(dirname "$doc")" && pwd -P)/$(basename "$doc")"
  r="$(git -C "$(dirname "$abs")" rev-parse --show-toplevel 2>/dev/null)" || { refused="${refused}$task: not in a git work tree"$'\n'; continue; }
  [ -z "$root" ] || [ "$r" = "$root" ] || { refused="${refused}$task: in another repository than the first task"$'\n'; continue; }
  root="$r"
  st="$(status_of "$abs")"
  [ "$st" = draft ] || { refused="${refused}$task: status is ${st:-unset}, not draft"$'\n'; continue; }
  crit="$(bash "$HERE/fold-answers.sh" --list "$abs" acceptance_criteria 2>/dev/null)" || { refused="${refused}$task: acceptance_criteria unreadable"$'\n'; continue; }
  [ -n "${crit//[[:space:]]/}" ] || { refused="${refused}$task: acceptance_criteria is empty"$'\n'; continue; }
  oq="$(bash "$HERE/fold-answers.sh" --list "$abs" open_questions 2>/dev/null)" || { refused="${refused}$task: open_questions unreadable"$'\n'; continue; }
  [ -z "${oq//[[:space:]]/}" ] || { refused="${refused}$task: open_questions is not empty"$'\n'; continue; }
  [ -z "$(git -C "$root" status --porcelain -- "$abs")" ] || { refused="${refused}$task: has uncommitted changes"$'\n'; continue; }
  case " ${docs[*]-} " in *" $abs "*) continue ;; esac
  docs+=("$abs")
done
if [ -n "$refused" ]; then
  printf 'Nothing promoted:\n%s' "$refused"
  exit 1
fi

python3 - "${docs[@]}" <<'PY' || { git -C "$root" checkout -q -- "${docs[@]}" 2>/dev/null; echo "promote: could not write the status line, nothing committed" >&2; exit 3; }
import os, re, shutil, sys, tempfile
for path in sys.argv[1:]:
    lines = open(path, encoding="utf-8").read().split("\n")
    close = next((i for i in range(1, len(lines)) if lines[i] == "---"), 0)
    st = next((i for i in range(1, close) if re.match(r"status:", lines[i])), None)
    if st is None:
        sys.exit(1)
    lines[st] = "status: ready"
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".promote.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    shutil.copymode(path, tmp)
    os.replace(tmp, path)
PY

n=${#docs[@]}; names=""
for d in "${docs[@]}"; do names="${names:+$names, }$(basename "$d" .md)"; done
[ "$nopub" -eq 0 ] || { echo "promoted $names, not committed (--no-publish)"; exit 0; }
subj="docs: promote $names to ready"
[ ${#subj} -le 72 ] || subj="docs: promote $n tasks to ready"
( cd "$root" && bash "$HERE/commit-as.sh" human "$subj" --stage -- "${docs[@]}" >/dev/null ) || {
  git -C "$root" reset -q -- "${docs[@]}" 2>/dev/null; git -C "$root" checkout -q -- "${docs[@]}" 2>/dev/null
  echo "promote: the commit failed, nothing promoted" >&2; exit 3; }
echo "promoted $names"
bash "$HERE/push-commit.sh" "$root"
case $? in
  0) echo "committed and pushed" ;;
  3) echo "committed; no upstream, so not pushed" ;;
  *) exit 4 ;;
esac
