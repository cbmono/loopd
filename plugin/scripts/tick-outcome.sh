#!/usr/bin/env bash
# tick-outcome.sh — the tick's outcome counts from facts: this tick's task-doc edits, uncommitted
# (working tree vs HEAD) or in a `project-manager` commit since the digest base (parent to commit,
# first parent; another author's counts only a `* DISPATCH` line dated since the open), by task
# id, minus the paths `tick-delta.sh digest` saw dirty at tick open, and, for
# the tasks moved to `done`, their PRs' states in ONE pr-states.sh call (none when that set is empty)
# and, for the MERGED ones, ONE merge-marker.sh read: a marker naming this tick's claimant counts as its own.
#   tick-outcome.sh --tick <ISO of the open line> [--instance DIR]
# Prints ` · facts: dispatched=<n> [<ids>] done=<n> [<ids>] cancelled=<n> merged=<n|unknown> refined=<n> [<ids>]`,
# a merged=<n> above 0 adding ` (tick <n>, attribution unknown <n>)` (no marker is never human),
# and writes it to AB_TICK_START/facts, which `tick-delta.sh record --close` appends itself, and its
# body to AB_TICK_START/outcome.<the lock's claimant>, report-clearance.sh's --outcome-file reference.
# Every count is `unknown` with no digest base from this tick or one HEAD does not descend from;
# a merge commit's counted move makes that one count `unknown`; the tick's own move back to a
# counted move's old status (a rolled-back spawn) retracts that move.
# Exit 0 written · 2 cannot write the fragment file · 3 usage.
# Reasoning: facts-from-code/task-002, task-007; loopd-core/task-087. Verified by tests/tick-outcome.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3
. "$HERE/lib/task-dirt.sh" || exit 3

usage() { echo "Usage: $(basename "$0") --tick <ISO 8601> [--instance DIR]" >&2; exit 3; }
inst="."; tick=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--tick) [ $# -ge 2 ] || usage
      case "$1" in --instance) inst="$2" ;; --tick) tick="$2" ;; esac; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$tick" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || usage
[ -d "$inst" ] || { echo "tick-outcome: no such instance directory: $inst" >&2; exit 3; }
BASE="$inst/$AB_TICK_START/outcome-base"; OUT="$inst/$AB_TICK_START/facts"

claimant() {
  awk '!/^#/ && index($0, "claimant:") == 1 { sub(/^claimant:[[:space:]]*/, ""); print; exit }' "$inst/$AB_LOCK" 2>/dev/null \
    | grep -xE 'tick-[0-9]{8}T[0-9]{6}Z-[0-9a-z]+' || true
}
emit() { # <fragment body>
  local line=" · facts: $1" c ref=""
  c="$(claimant)"; [ -z "$c" ] || ref="${OUT%/*}/outcome.$c"
  { mkdir -p "${OUT%/*}" && { [ -e "${OUT%/*}/.gitignore" ] || printf '*\n' > "${OUT%/*}/.gitignore"; } \
      && printf 'tick %s\n%s\n' "$tick" "$line" > "$OUT.$$" && mv "$OUT.$$" "$OUT" \
      && rm -f "${OUT%/*}"/outcome.tick-* \
      && { [ -z "$ref" ] || { printf '%s\n' "$1" > "$ref.$$" && mv "$ref.$$" "$ref"; }; }; } 2>/dev/null \
    || { rm -f "$OUT.$$" "$ref.$$"; echo "tick-outcome: cannot write $OUT" >&2; exit 2; }
  printf '%s\n' "$line"; exit 0
}
unknown() { emit "dispatched=unknown done=unknown cancelled=unknown merged=unknown refined=unknown"; }

fresh() {
  perl -MTime::Local -e '
    my @s = stat $ARGV[0] or exit 1;
    $ARGV[1] =~ /^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)Z$/ or exit 1;
    exit($s[9] >= timegm($6, $5, $4, $3, $2 - 1, $1) ? 0 : 1)' "$1" "$tick" 2>/dev/null
}
status_of() { # stdin: a task doc -> its frontmatter `status:`
  awk 'NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
       /^---[[:space:]]*$/ { exit }
       index($0, "status:") == 1 { sub(/^status:[[:space:]]*/, ""); sub(/[[:space:]]+#.*/, ""); gsub(/["\047[:space:]]/, ""); print; exit }'
}
refines() { # stdin: a task doc -> its `# Notes` refine lines
  awk '/^# /{ n = ($0 ~ /^# Notes[[:space:]]*$/); next }
       n && /^\* [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^ ]* refine:/'
}
prs_of() { # stdin: a task doc -> every URL in its frontmatter `pr:`
  awk 'NR == 1 { next } /^---[[:space:]]*$/ { exit }
       index($0, "pr:") == 1 { on = 1; print substr($0, 4); next }
       on && /^[[:space:]]/ { print; next } on { exit }' \
    | grep -oE "https?://[^]\"'[:space:],]+" || true
}
id_of() { # projects/<slug>/tasks/<file>.md -> <slug>/task-NNN
  local f="${1##*/}" s="${1#projects/}"; f="${f%.md}"; s="${s%%/*}"
  [[ "$f" =~ ^(task-[0-9]+) ]] && f="${BASH_REMATCH[1]}"
  printf '%s/%s' "$s" "$f"
}

command -v git >/dev/null 2>&1 || unknown
now="$(git -C "$inst" rev-parse -q --verify HEAD 2>/dev/null)" || unknown
[ -f "$BASE" ] || unknown
fresh "$BASE" || unknown
was="$(sed -n 's/^head //p' "$BASE" | head -n1)"
[ -n "$was" ] || unknown
git -C "$inst" merge-base --is-ancestor "$was" "$now" 2>/dev/null || unknown
changed="$(task_dirt "$inst")" || unknown

hits=""; unk=" "; urls=""
hit() { hits="$hits"$'\n'"$1 $(id_of "$2") ${3:--}"; }
undo() { # <path> <old status> <new status>: a move back to where a counted move started retracts it; 1 when none did
  local kept
  kept="$(awk -v i="$(id_of "$1")" -v o="$2" -v n="${3:--}" \
    '$2 == i && $3 == n && ($1 == o || ($1 == "dispatched" && o == "in-progress")) { r = 1; next } { print } END { exit !r }' <<<"$hits")" \
    || return 1
  hits="$kept"
}
move() { # <old status> <new status> -> dispatched|done|cancelled, or nothing
  [ "$1" != "$2" ] || return 0
  case "$2" in
    in-progress) [ "$1" = in-review ] || echo dispatched ;;
    done) echo done ;;
    cancelled) echo cancelled ;;
  esac
}
refined() { comm -13 <(refines <<<"$1" | sort) <(refines <<<"$2" | sort) | grep -q .; }
dispatch_since() { # <old doc> <new doc>: a `* DISPATCH` line dated at or after the tick's open was added
  comm -13 <(grep -E '^\* DISPATCH ' <<<"$1" | sort) <(grep -E '^\* DISPATCH ' <<<"$2" | sort) \
    | awk -v t="$tick" '$3 >= t { f = 1 } END { exit !f }'
}
count() { # <path> <old doc> <new doc> <own|other|merge>
  local os ns k
  os="$(status_of <<<"$2")"; ns="$(status_of <<<"$3")"; k="$(move "$os" "$ns")"
  case "$4" in
    own) [ "$os" = "$ns" ] || ! undo "$1" "$os" "$ns" || k=""
        [ -z "$k" ] || hit "$k" "$1" "$os"
        [ "$k" != done ] || urls="$urls$(prs_of <<<"$3" | awk -v i="$(id_of "$1")" '{ print i, $0 }')"$'\n'
        ! refined "$2" "$3" || hit refined "$1" ;;
    merge) [ -z "$k" ] || unk="$unk$k "
        [ "$k" != done ] || unk="${unk}merged "
        ! refined "$2" "$3" || unk="${unk}refined " ;;
    *) case "$os" in in-review|in-progress) ;; *) ! dispatch_since "$2" "$3" || hit dispatched "$1" "$os" ;; esac ;;
  esac
}

commits="$(git -C "$inst" rev-list --reverse --first-parent "$was..$now" 2>/dev/null)" || unknown
while IFS= read -r c; do
  [ -n "$c" ] || continue
  read -r -a par <<<"$(git -C "$inst" rev-list --parents -n1 "$c" 2>/dev/null)"
  an="$(git -C "$inst" log -1 --format=%an "$c" 2>/dev/null)" || unknown
  if [ "${#par[@]}" -gt 2 ]; then who=merge; elif [ "$an" = project-manager ]; then who=own; else who=other; fi
  paths="$(git -C "$inst" -c core.quotePath=false diff --name-only "$c^1" "$c" -- "$TASK_DOCS" 2>/dev/null)" || unknown
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    grep -qxF -- "dirty $p" "$BASE" && continue
    count "$p" "$(git -C "$inst" show "$c^1:./$p" 2>/dev/null)" "$(git -C "$inst" show "$c:./$p" 2>/dev/null)" "$who"
  done <<<"$paths"
done <<<"$commits"

while IFS= read -r p; do
  [ -n "$p" ] && [ -f "$inst/$p" ] || continue
  grep -qxF -- "dirty $p" "$BASE" && continue
  count "$p" "$(git -C "$inst" show "HEAD:./$p" 2>/dev/null)" "$(cat "$inst/$p")" own
done <<<"$changed"

n_of() { # <kind> -> <n>[ ids], or unknown
  case "$unk" in *" $1 "*) printf unknown; return ;; esac
  local l; l="$(awk -v k="$1" '$1 == k { print $2 }' <<<"$hits" | sort -u)"
  if [ -z "$l" ]; then printf 0; else printf '%s%s' "$(grep -c . <<<"$l" | tr -d ' ')" "${2:+ [$(paste -sd, - <<<"$l")]}"; fi
}

u=(); while IFS= read -r x; do [ -n "$x" ] && u+=("$x"); done < <(awk 'NR == FNR { if ($1 == "done") d[$2] = 1; next } d[$1] { print $2 }' <(printf '%s\n' "$hits") <(printf '%s\n' "$urls") | sort -u)
merged=0; case "$unk" in *" merged "*) merged=unknown ;; esac
if [ "$merged" != unknown ] && [ "${#u[@]}" -gt 0 ]; then
  rows="$(bash "$HERE/pr-states.sh" "${u[@]}" 2>/dev/null)" \
    && [ "$(grep -c . <<<"$rows")" = "${#u[@]}" ] \
    && merged="$(awk '$2 == "MERGED"' <<<"$rows" | grep -c . || true)" || merged=unknown
fi
attr=""
if [ "$merged" != unknown ] && [ "$merged" -gt 0 ]; then
  mine=0; c="$(claimant)"
  if [ -n "$c" ] && marks="$(bash "$HERE/merge-marker.sh" read $(awk '$2 == "MERGED" { print $1 }' <<<"$rows") 2>/dev/null)"; then
    mine="$(awk -v c="$c" '$4 == c' <<<"$marks" | grep -c . || true)"
  fi
  attr=" (tick $mine, attribution unknown $((merged - mine)))"
fi

emit "dispatched=$(n_of dispatched ids) done=$(n_of done ids) cancelled=$(n_of cancelled) merged=$merged$attr refined=$(n_of refined ids)"
