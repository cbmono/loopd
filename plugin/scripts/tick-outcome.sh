#!/usr/bin/env bash
# tick-outcome.sh — the tick's outcome counts from facts: this tick's uncommitted task-doc edits
# (working tree vs HEAD, minus the paths `tick-delta.sh digest` saw dirty at tick open) and, for
# the tasks moved to `done`, their PRs' states in ONE pr-states.sh call (none when that set is empty)
# and, for the MERGED ones, ONE merge-marker.sh read: a marker naming this tick's claimant counts as its own.
#   tick-outcome.sh --tick <ISO of the open line> [--instance DIR]
# Prints ` · facts: dispatched=<n> [<ids>] done=<n> [<ids>] cancelled=<n> merged=<n|unknown> refined=<n> [<ids>]`,
# a merged=<n> above 0 adding ` (tick <n>, attribution unknown <n>)` (no marker is never human),
# and writes it to AB_TICK_START/facts, which `tick-delta.sh record --close` appends itself, and its
# body to AB_TICK_START/outcome.<the lock's claimant>, report-clearance.sh's --outcome-file reference.
# Every count is `unknown` with no digest base from this tick, or when HEAD moved past a task doc.
# Exit 0 written · 2 cannot write the fragment file · 3 usage.
# Reasoning: facts-from-code/task-002, task-007. Verified by tests/tick-outcome.test.sh.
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
prs_of() { # <task doc> -> every URL in its frontmatter `pr:`
  awk 'NR == 1 { next } /^---[[:space:]]*$/ { exit }
       index($0, "pr:") == 1 { on = 1; print substr($0, 4); next }
       on && /^[[:space:]]/ { print; next } on { exit }' "$1" \
    | grep -oE "https?://[^]\"'[:space:],]+" || true
}
id_of() { # projects/<slug>/tasks/<file>.md -> <slug>/task-NNN
  local f="${1##*/}" s="${1#projects/}"; f="${f%.md}"; s="${s%%/*}"
  [[ "$f" =~ ^(task-[0-9]+) ]] && f="${BASH_REMATCH[1]}"
  printf '%s/%s' "$s" "$f"
}
ids() { [ $# -gt 0 ] && { local IFS=,; printf ' [%s]' "$*"; }; return 0; }

command -v git >/dev/null 2>&1 || unknown
now="$(git -C "$inst" rev-parse -q --verify HEAD 2>/dev/null)" || unknown
[ -f "$BASE" ] || unknown
fresh "$BASE" || unknown
was="$(sed -n 's/^head //p' "$BASE" | head -n1)"
[ -n "$was" ] || unknown
if [ "$was" != "$now" ]; then
  moved="$(git -C "$inst" diff --name-only "$was" "$now" -- "$TASK_DOCS" 2>/dev/null)" || unknown
  [ -z "$moved" ] || unknown
fi
changed="$(task_dirt "$inst")" || unknown

disp=(); done_=(); dpaths=(); refd=(); canc=0
while IFS= read -r p; do
  [ -n "$p" ] && [ -f "$inst/$p" ] || continue
  grep -qxF -- "dirty $p" "$BASE" && continue
  ns="$(status_of < "$inst/$p")"
  if head="$(git -C "$inst" show "HEAD:./$p" 2>/dev/null)"; then
    os="$(status_of <<<"$head")"
    if [ "$os" != "$ns" ]; then
      case "$ns" in
        in-progress) [ "$os" = in-review ] || disp+=("$(id_of "$p")") ;;
        done) done_+=("$(id_of "$p")"); dpaths+=("$p") ;;
        cancelled) canc=$((canc + 1)) ;;
      esac
    fi
  else head=""; fi
  comm -13 <(refines <<<"$head" | sort) <(refines < "$inst/$p" | sort) | grep -q . && refd+=("$(id_of "$p")")
done <<<"$changed"

urls=()
while IFS= read -r u; do [ -n "$u" ] && urls+=("$u"); done < <(for p in ${dpaths[@]+"${dpaths[@]}"}; do prs_of "$inst/$p"; done | sort -u)
merged=0
if [ "${#urls[@]}" -gt 0 ]; then
  rows="$(bash "$HERE/pr-states.sh" "${urls[@]}" 2>/dev/null)" \
    && [ "$(grep -c . <<<"$rows")" = "${#urls[@]}" ] \
    && merged="$(awk '$2 == "MERGED"' <<<"$rows" | grep -c . || true)" || merged=unknown
fi
attr=""
if [ "$merged" != unknown ] && [ "$merged" -gt 0 ]; then
  mine=0; c="$(claimant)"
  if [ -n "$c" ] && marks="$(bash "$HERE/merge-marker.sh" read $(awk '$2 == "MERGED" { print $1 }' <<<"$rows") 2>/dev/null)"; then
    mine="$(awk -v c="$c" '$3 == c' <<<"$marks" | grep -c . || true)"
  fi
  attr=" (tick $mine, attribution unknown $((merged - mine)))"
fi

emit "dispatched=${#disp[@]}$(ids ${disp[@]+"${disp[@]}"}) done=${#done_[@]}$(ids ${done_[@]+"${done_[@]}"}) cancelled=$canc merged=$merged$attr refined=${#refd[@]}$(ids ${refd[@]+"${refd[@]}"})"
