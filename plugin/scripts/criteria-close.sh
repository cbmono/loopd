#!/usr/bin/env bash
# criteria-close.sh <task-doc> [--instance <bundle>] — step 5's call before it writes `done`: the core's
# read-only `criteria-owners` resolves the ✗ criteria of the task's merged PRs; prints the status to write.
#   two or more `pr:` URLs, one OPEN or unread → `in-review` · `pr_criteria:` and a slice with no merged PR
#   → `in-review` (a slice with no PR files one `Q<n>: do:`; answered `build` or `done` while it still has
#   none → `ready` once per entry, a `slices to build` Notes line)
#   · an open `criteria owners unknown` do entry → `in-review`, before the core · core.criteria-owners `off`
#   or no Python 3.15 → `done`, one stderr line (a loopd-python exit other than 3 is also recorded through
#   core-shadow.sh resolver) · verb 0 → `done` · 1 → one draft per missing owner
#   (add-task.sh --as project-manager --no-push), then `done`, or `in-review` if add-task.sh fails
#   · a ✗ row naming no owner → one `Q<n>: do:` entry keyed to the merged PR set, `in-review`; answered,
#   the verb's exit decides · anything else, or over MAX_DRAFTS owners → one `Q<n>: do:` entry, then
#   `in-review`; once answered, `done` with one stderr line and no second entry.
# Exit: 0 printed a status · 2 usage, or the Q<n> write failed. Reasoning: loopd-core/task-034, task-037, D401.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
MAX_DRAFTS=8
usage() { sed -n '2p' "$0" >&2; exit 2; }
TASK=""; inst=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$TASK" ] || usage; TASK="$1"; shift ;;
  esac
done
[ -n "$TASK" ] && [ -f "$TASK" ] && [ -r "$TASK" ] || usage
TASK="$(cd "$(dirname "$TASK")" && pwd -P)/$(basename "$TASK")"
slug="$(basename "$(dirname "$(dirname "$TASK")")")"
[ -n "$inst" ] || inst="$(dirname "$(dirname "$(dirname "$(dirname "$TASK")")")")"
pid="$(basename "$TASK" | grep -oE '^task-[0-9]+')" || usage
WORK="$(mktemp -d "${TMPDIR:-/tmp}/criteria-close.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

next_q() {
  local qn
  qn="$( { bash "$HERE/fold-answers.sh" --list "$TASK" open_questions; bash "$HERE/fold-answers.sh" --list "$TASK" answered_questions
           sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$TASK"; } 2>/dev/null \
        | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
  echo "Q$(( ${qn:-0} + 1 ))"
}
file_do() { # <Q<n>> <entry> <depth 1> <depth 2> <notes marker> — one `do` entry, its ### block, a Notes line
  local tmp
  command -v python3 >/dev/null 2>&1 || { echo "criteria-close: python3 is required" >&2; return 1; }
  tmp="$(dirname "$TASK")/.criteria-close.$$.md"
  cp -p "$TASK" "$tmp" || return 1
  bash "$HERE/fold-answers.sh" --add "$tmp" "$2" >/dev/null || { rm -f "$tmp"; return 1; }
  append "$tmp" "$1" "$3" "$4" "$5" || { rm -f "$tmp"; return 1; }
  [ "$(bash "$HERE/fold-answers.sh" --list "$tmp" open_questions 2>/dev/null | grep -cF "$1: do:")" = 1 ] \
    && [ "$(grep -cF "· $5 · $1" "$tmp")" = 1 ] && mv -f "$tmp" "$TASK" || { rm -f "$tmp"; return 1; }
  echo "criteria-close: $1" >&2
}
take() { # <Q<n>> <notes marker> — one Notes line, alone
  local tmp
  command -v python3 >/dev/null 2>&1 || return 1
  tmp="$(dirname "$TASK")/.criteria-close.$$.md"
  cp -p "$TASK" "$tmp" && append "$tmp" "$1" "" "" "$2" && [ "$(grep -cF "· $2 · $1" "$tmp")" = 1 ] \
    && mv -f "$tmp" "$TASK" || { rm -f "$tmp"; return 1; }
}
append() { # <path> <Q<n>> <depth 1, empty: no ### block> <depth 2> <notes marker>
  python3 - "$1" "$2" "$3" "$4" "$5" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" <<'PY'
import re, sys
path, q, d1, d2, mark, now = sys.argv[1:7]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].split("\n")
def append_to(heading, add):
    at = next((i for i, l in enumerate(lines) if re.match(re.escape(heading) + r"\s*$", l)), None)
    if at is None:
        while lines and not lines[-1].strip():
            lines.pop()
        lines.extend(["", heading, ""] + add + [""])
        return
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = add
if d1:
    append_to("## Question details", ["", "### " + q, "Recommendation: done", "Options:", "1. done", "Context:",
        "- Depth 1: " + d1, "- Depth 2: " + d2, "- Depth 3: `criteria-close.sh` runs before step 5 writes done."])
append_to("# Notes", ["* %s · %s · %s" % (now, mark, q)])
out = head + "\n".join(lines)
open(path, "w", encoding="utf-8").write(out if out.endswith("\n") else out + "\n")
PY
}

built() { # -> the first answered `slices without a PR` Q<n> naming a slice still in $nopr, answered build or done, not yet spent
  local qs m q ids a id
  qs="$( { bash "$HERE/fold-answers.sh" --list "$TASK" open_questions; bash "$HERE/fold-answers.sh" --list "$TASK" answered_questions; } 2>/dev/null)"
  while IFS= read -r m; do
    q="${m##* · }"; ids="${m#· slices without a PR · }"; ids="${ids% · Q*}"
    grep -qE "· slices to build · [0-9 ]+ · $q\$" "$TASK" && continue
    a="$(grep -E "(^|· )$q: do: slice " <<<"$qs" | grep -F ' --- ' | tail -n 1)"
    a="$(printf '%s' "${a##* --- }" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//')"
    case "$a" in done|done[!a-z]*|build|build[!a-z]*) ;; *) continue ;; esac
    for id in $ids; do case " $nopr " in *" $id "*) echo "$q"; return 0 ;; esac; done
  done <<<"$(grep -oE '· slices without a PR · [0-9 ]+ · Q[0-9]+$' "$TASK")"
}

# Two or more PRs in `pr:` and no slices: any still OPEN, or a state gh cannot read, holds it in-review.
# A task split across slice PRs (`pr_criteria:`) stays in-review until every slice has a MERGED
# PR, and when a state cannot be read — ahead of every fail-open branch below. A slice with
# no PR at all files one `do` entry, once per slice id: no tick dispatches an in-review task.
fm="$(awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit } { print }' "$TASK")"
prs="$(printf '%s\n' "$fm" | awk '/^pr:/ { on = 1 } on && /^[A-Za-z_]+:/ && !/^pr:/ { exit } on' |
       grep -oE 'https://[^]"[:space:],]+/pull/[0-9]+' | awk '!seen[$0]++' | tr '\n' ' ' | sed 's/ $//')"
bash "$HERE/slice-map.sh" hash "$TASK" >/dev/null 2>&1
sliced=$?
if [ "$sliced" -eq 3 ] && [ "${prs// /}" != "$prs" ]; then
  states="$(bash "$HERE/pr-states.sh" $prs 2>/dev/null)" || { echo "criteria-close: gh cannot read the PR states of pr:" >&2; echo in-review; exit 0; }
  open="$(awk '$2 == "OPEN" { print $1; exit }' <<<"$states")"
  [ -z "$open" ] || { echo "criteria-close: $open in pr: is still open" >&2; echo in-review; exit 0; }
fi
if [ "$sliced" -ne 3 ]; then
  hold() { echo "criteria-close: $1" >&2; echo in-review; exit 0; }
  sl="$(bash "$HERE/slice-map.sh" slices "$TASK" 2>/dev/null)" || hold "pr_criteria cannot be read"
  all="$(cut -f2 <<<"$sl" | tr ' ' '\n' | grep . | sort -u)"
  states=""
  [ -z "$all" ] || states="$(bash "$HERE/pr-states.sh" $all 2>/dev/null)" || hold "gh cannot read the PR states of the slices"
  nopr=""; open=""
  while IFS=$'\t' read -r id urls; do
    [ -n "$urls" ] || { nopr="$nopr $id"; continue; }
    merged=""
    for u in $urls; do grep -qxF "$u MERGED" <<<"$(cut -d' ' -f1,2 <<<"$states")" && merged=yes; done
    [ -n "$merged" ] || open="${open:-$id}"
  done <<<"$sl"
  nopr="${nopr# }"
  if [ -n "$nopr" ]; then
    oq="$(bash "$HERE/fold-answers.sh" --list "$TASK" open_questions 2>/dev/null | grep -vF ' --- ' | grep -oE '^Q[0-9]+:')"
    filed=" $(grep -oE '· slices without a PR · [0-9 ]+ · Q[0-9]+$' "$TASK" | while IFS= read -r m; do
      grep -qxF "${m##* · }:" <<<"$oq" && { m="${m#· slices without a PR · }"; printf '%s ' "${m% · Q*}"; }; done)"
    new=""; for id in $nopr; do case "$filed" in *" $id "*) ;; *) new=yes ;; esac; done
    [ -n "$new" ] || hold "slice $nopr has no PR; its do entry is filed"
    go="$(built)"
    if [ -n "$go" ]; then
      take "$go" "slices to build · $nopr" || { echo "criteria-close: the build note for slice $nopr could not be written" >&2; echo in-review; exit 2; }
      echo "criteria-close: $go answered build: slice $nopr has no PR" >&2; echo ready; exit 0
    fi
    q="$(next_q)"
    file_do "$q" "$q: do: slice $nopr of $pid has no PR, and no tick dispatches an in-review task; answer build and the tick sets status: ready, or drop it from pr_criteria: and answer done" \
      "Slice $nopr of \`pr_criteria:\` has no PR in \`pr:\`, while every recorded PR has merged." \
      "The task stays in-review until every slice has a merged PR, and step 3 dispatches only ready tasks." \
      "slices without a PR · $nopr" || { echo "criteria-close: the do entry for slice $nopr could not be written" >&2; echo in-review; exit 2; }
    hold "slice $nopr has no PR"
  fi
  [ -z "$open" ] || hold "slice $open has no merged PR"
fi
q="$(bash "$HERE/fold-answers.sh" --list "$TASK" open_questions 2>/dev/null |
     grep -E '^Q[0-9]+: do: check the ✗ criteria' | grep -vF ' --- ' | head -n 1 | grep -oE '^Q[0-9]+')"
[ -n "$q" ] && { echo "criteria-close: $q is open" >&2; echo in-review; exit 0; }
if [ "$(bash "$HERE/core-shim.sh" --instance "$inst" --flag criteria-owners 2>/dev/null)" = off ]; then
  echo "criteria-close: core.criteria-owners is off; ✗ owners not checked" >&2; echo done; exit 0
fi
py="$("$HERE/loopd-python" 2>/dev/null)"; found=$?
if [ "$found" -ne 0 ] || [ ! -f "$HERE/../core/__main__.py" ]; then
  [ "$found" -eq 0 ] || [ "$found" -eq 3 ] ||
    bash "$HERE/core-shadow.sh" "$inst" scripts/criteria-close.sh resolver "$found" </dev/null >/dev/null 2>&1
  echo "criteria-close: no Python 3.15 (loopd-python); ✗ owners not checked" >&2; echo done; exit 0
fi
"$py" -I -X "pycache_prefix=${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$HERE/../core" \
  --instance "$inst" criteria-owners "$TASK" </dev/null >"$WORK/owners" 2>/dev/null
rc=$?
san() { tr -d '\000-\037' | sed 's/---*/-/g'; }

if [ "$rc" = 0 ] || [ "$rc" = 1 ]; then
  set_="$(awk -F'\t' '$1 == "ownerless" { print $2; exit }' "$WORK/owners" | tr -d '\000-\037')"
  k="$(awk -F'\t' '$1 == "ownerless"' "$WORK/owners" | grep -c .)"
  if [ "$k" -gt 0 ] && grep -F "· criteria ownerless · $set_ · Q" "$TASK" | grep -qE ' · Q[0-9]+$'; then
    echo "criteria-close: $k ownerless ✗ rows of $set_ were accepted" >&2
  elif [ "$k" -gt 0 ]; then
    list="$(awk -F'\t' '$1 == "ownerless" { print $3 }' "$WORK/owners" | head -n 3 |
            while IFS= read -r r; do r="$(printf '%s' "$r" | san)"; printf '%s\n' "$r"; done | awk 'NR > 1 { printf "; " } { printf "%s", $0 }')"
    [ "$k" -le 3 ] || list="$list; …"
    q="$(next_q)"
    file_do "$q" "$q: do: check the ✗ criteria of $set_: $k name no owner ($list); answer done to accept them, or set status: ready by hand to build the next PR, then answer done" \
      "$set_ merged with $k ✗ criteria naming no task, slice or PR: $list." \
      "The task stays in-review so a planned PR is not lost; accept the rows, or set status: ready to build the next PR." \
      "criteria ownerless · $set_" || { echo in-review; exit 2; }
    echo in-review; exit 0
  fi
fi

who="$(awk -F'\t' '$1 == "missing" { print $2 }' "$WORK/owners" | awk '!seen[$0]++')"
n="$(printf '%s' "$who" | grep -c .)"
if [ "$rc" = 1 ] && [ "$n" = 0 ]; then
  rc=2; printf 'unknown\t-\tcriteria-owners exited 1 with no missing owner\n' >"$WORK/owners"
elif [ "$rc" = 1 ] && [ "$n" -gt "$MAX_DRAFTS" ]; then
  rc=2; printf 'unknown\t-\t%s missing owners, over the %s one close files as drafts\n' "$n" "$MAX_DRAFTS" >"$WORK/owners"
fi

case "$rc" in
  0) echo done; exit 0 ;;
  1)
    while IFS= read -r owner; do
      [ -n "$owner" ] || continue
      lead="$owner"; [ "${owner#slice }" = "$owner" ] || lead="Slice ${owner#slice }"
      awk -F'\t' -v o="$owner" -v lead="$lead" -v pid="$pid" '
        BEGIN { printf "%s of %s: the ✗ criteria its merged PR left to %s.", lead, pid, o }
        $1 == "missing" && $2 == o { printf " (%d) %s.", ++n, $3 }
        END { print "" }' "$WORK/owners" > "$WORK/desc"
      if ! out="$(bash "$HERE/add-task.sh" --instance "$inst" --as project-manager --no-push "$slug" \
                  --text-file "$WORK/desc" 2>&1)"; then
        printf 'criteria-close: add-task.sh failed for %s: %s\n' "$owner" "$out" >&2
        echo in-review; exit 0
      fi
      printf 'criteria-close: filed %s for %s\n' "${out#added }" "$owner" >&2
    done <<EOF
$who
EOF
    echo done; exit 0 ;;
esac

why="$(awk -F'\t' '$1 == "unknown" { print $3; exit }' "$WORK/owners" | san | cut -c1-200)"
[ -n "$why" ] || why="criteria-owners exited $rc"
q="$(grep -oE '· criteria owners unknown · .* · Q[0-9]+$' "$TASK" | head -n 1 | grep -oE 'Q[0-9]+$')"
[ -n "$q" ] && { echo "criteria-close: still unknown after $q was answered ($why)" >&2; echo done; exit 0; }
[ -n "$prs" ] || prs="(no PR in pr:)"
q="$(next_q)"
file_do "$q" "$q: do: check the ✗ criteria of $prs, which criteria-owners could not read ($why); file each owner as a task or accept it, then answer done" \
  "$prs merged, and whether its ✗ criteria have owners could not be read: $why." \
  "The task stays in-review so no deferred criterion is lost; file each owner as a task or accept the row, then answer done." \
  "criteria owners unknown · $prs" || { echo in-review; exit 2; }
echo in-review
