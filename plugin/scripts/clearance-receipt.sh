#!/usr/bin/env bash
#
# clearance-receipt.sh — the merge gate's preconditions, recorded on disk at the head they
# were checked against, so the PreToolUse hook can read them OFFLINE.
#
#   clearance-receipt.sh record <script> [--kind internal|external] [--fail [--at YYYY-MM-DDTHH:MM:SSZ]] --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record required-checks.sh [--gate-files P[,P...]] --required-reviewers L[,L...]|- --rcfg SUM --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh rcfg --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record pr-body-clearance.sh --criteria M [--map H.S] --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record review-next.sh --unreviewed last-round|qa-head|qa-zero|zero-zero --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record review-next.sh --verdict review:<id> --by <login> --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record merge-hold.sh --hold clear|live|hand-off|concern|unknown --mark M --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh record dependent-prs.sh --dependents clear|dependent|unknown --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh verify [--unreviewed] [--criteria] [--map H.S] --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh path   --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh gate-files --repo O/R --pr N --head SHA [--bundle DIR]
#   clearance-receipt.sh verdicts|required-reviewers --repo O/R --pr N --head SHA [--bundle DIR]
#
# Exit: 0 recorded / complete / printed · 1 absent or incomplete · 2 usage, or no bundle.
# `record` never fails a caller: outside a bundle it exits 0 having written nothing.
# An `--unreviewed` line is read only by `verify --unreviewed` (merge-permit.sh, `yolo` only).
# `verify --criteria` also needs the pr-body-clearance.sh pass to carry `criteria=0` (precondition 3).
# `--map H.S`: that pass read the body as slice S against the task's `pr_criteria:` hash H (slice-map.sh).
# `gate-files`: 0 printing the GATE_FILES paths the required-checks.sh pass at this head marks, one
# per line, else 1. `required-reviewers`: 0 printing the logins the required-checks.sh pass names, one per
# line (none for `-`), 1 where it names none (an older line) or `requiredReviewers`/`reviewers` changed since (`rcfg=`).
# `rcfg`: that config's fingerprint now, taken before the logins are resolved; `--rcfg` records it only while it still holds. `verdicts`: 0 printing `verdict=review:<id> by=<login>` per required login that passed at this head, else 1.
# Reasoning: ai-bridge-v3/task-044, loopd-papercuts/task-010, loopd-papercuts/task-005.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2

# What a delegated merge needs, all at the SAME head. A `review-clearance.sh` receipt alone
# is precondition 2's first half and the qa-reviewer earns one on nearly every PR. The
# checker table (CHECKER) is required only where no EXTERNAL reviewer cleared the head —
# a REVIEWERS vendor by route A or C; a line with no kind predates the kinds and is internal.
REQUIRED="review-clearance.sh required-checks.sh pr-body-clearance.sh"
CHECKER="pr-verdict-clearance.sh"
KEEP_DAYS=14

usage() {
  sed -n '5,19p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

mode="${1:-}"; [ $# -gt 0 ] && shift
script=""; kind=""; result=pass; unrev=""; stamp=""; mark=""; crit=""; gate=""; map=""; by=""; rrev=""; rsum=""
case "$mode" in
  record) script="${1:-}"; [ -n "$script" ] || usage; shift ;;
  verify|path|gate-files|verdicts|required-reviewers|rcfg) ;;
  *) usage ;;
esac

bundle=""; repo=""; pr=""; head=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) bundle="${2:-}"; [ -n "$bundle" ] || usage; shift 2 ;;
    --repo)   repo="${2:-}";   [ -n "$repo" ] || usage; shift 2 ;;
    --pr)     pr="${2:-}";     [ -n "$pr" ] || usage; shift 2 ;;
    --head)   head="${2:-}";   [ -n "$head" ] || usage; shift 2 ;;
    --kind)   [ "$mode" = record ] || usage
              case "${2:-}" in internal|external) kind="$2" ;; *) usage ;; esac; shift 2 ;;
    --fail)   [ "$mode" = record ] || usage; result=fail; shift ;;
    --at)     [ "$mode" = record ] && [ $# -ge 2 ] || usage; stamp="$2"; shift 2 ;;
    --unreviewed)
      case "$mode" in
        record) [ "$script" = review-next.sh ] || usage
                case "${2:-}" in last-round|qa-head|qa-zero|zero-zero) result="$2" ;; *) usage ;; esac; shift 2 ;;
        verify) unrev=yes; shift ;;
        *) usage ;;
      esac ;;
    --verdict) [ "$mode" = record ] && [ "$script" = review-next.sh ] && [[ "${2:-}" =~ ^review:[0-9]+$ ]] || usage
              result=verdict; mark="verdict=$2"; shift 2 ;;
    --by)     [ "$mode" = record ] && [[ "${2:-}" =~ ^[a-z0-9-]+$ ]] || usage; by="by=$2"; shift 2 ;;
    --hold)   [ "$mode" = record ] && [ "$script" = merge-hold.sh ] || usage
              case "${2:-}" in clear|live|hand-off|concern|unknown) result="$2" ;; *) usage ;; esac; shift 2 ;;
    --dependents) [ "$mode" = record ] && [ "$script" = dependent-prs.sh ] || usage
              case "${2:-}" in clear|dependent|unknown) result="$2" ;; *) usage ;; esac; shift 2 ;;
    --criteria)
      case "$mode" in
        record) [ "$script" = pr-body-clearance.sh ] || usage
                case "${2:-}" in ''|*[!0-9]*) usage ;; esac; crit="criteria=$2"; shift 2 ;;
        verify) crit=yes; shift ;;
        *) usage ;;
      esac ;;
    --map)
      case "$mode" in record) [ "$script" = pr-body-clearance.sh ] || usage ;; verify) ;; *) usage ;; esac
      [[ "${2:-}" =~ ^[0-9a-f]+\.[0-9]+$ ]] || usage; map="$2"; shift 2 ;;
    --gate-files)
      [ "$mode" = record ] && [ "$script" = required-checks.sh ] && [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$2" in *[!A-Za-z0-9._/,-]*) usage ;; esac
      gate=" gate-files=$2"; shift 2 ;;
    --required-reviewers)
      [ "$mode" = record ] && [ "$script" = required-checks.sh ] && [[ "${2:-}" =~ ^(-|[a-z0-9-]+(,[a-z0-9-]+)*)$ ]] || usage
      rrev=" required-reviewers=$2"; shift 2 ;;
    --rcfg)   [ "$mode" = record ] && [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; rsum="$2"; shift 2 ;;
    --mark)   [ "$mode" = record ] && [ $# -ge 2 ] || usage; mark="$(printf '%s' "$2" | tr -c 'A-Za-z0-9.,-' '-')"; shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
[ "$script" != merge-hold.sh ] || case "$result" in clear|live|hand-off|concern|unknown) [ -n "$mark" ] ;; *) false ;; esac || usage
[ "$script" != dependent-prs.sh ] || case "$result" in clear|dependent|unknown) ;; *) false ;; esac || usage
{ [ "$result" = verdict ] && [ -n "$by" ]; } || { [ "$result" != verdict ] && [ -z "$by" ]; } || usage

# Only a fail line may carry --at: a backdated pass or a forward-dated waiver line clears.
[ -z "$stamp" ] || [ "$result" = fail ] || usage
[ "$mode" != record ] || [ -z "$crit" ] || [ "$result" = pass ] || usage
[ -z "$gate$rrev" ] || [ "$result" = pass ] || usage
[ -z "$rrev" ] || [ -n "$rsum" ] || usage
[ -z "$rsum" ] || [ -n "$rrev" ] || usage
[ "$mode" != record ] || [ -z "$map" ] || [ -n "$crit" ] || usage
case "$repo" in */*) ;; *) usage ;; esac
case "$pr" in ''|*[!0-9]*) usage ;; esac
[ -n "$head" ] || usage
[[ "$head" =~ ^[0-9a-f]{40}$ ]] || { echo "clearance-receipt: --head $(printf '%s' "$head" | tr -d '[:cntrl:]') is not a 40-character lowercase hex sha" >&2; exit 2; }

# The bundle root, in the order a caller can be sure of: the flag, then the session's own
# project dir, then the first ancestor carrying the marker.
if [ -z "$bundle" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "${CLAUDE_PROJECT_DIR}/instance.config.json" ]; then
    bundle="$CLAUDE_PROJECT_DIR"
  else
    d="$PWD"
    while [ -n "$d" ] && [ "$d" != "/" ]; do
      [ -f "$d/instance.config.json" ] && { bundle="$d"; break; }
      d="$(dirname "$d")"
    done
  fi
fi
if [ -z "$bundle" ] || [ ! -f "$bundle/instance.config.json" ]; then
  [ "$mode" = record ] && exit 0
  echo "clearance-receipt: no bundle root — refusing (fail closed)" >&2
  exit 2
fi

safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-'; }
dir="$bundle/$AB_RECEIPTS"
file="$dir/$(safe "$repo")__pr$(safe "$pr")__$(safe "$head")"
rcfg() { local j; j="$(jq -cS '[.requiredReviewers, .reviewers]' "$bundle/instance.config.json" 2>/dev/null)" && [ -n "$j" ] && printf '%s' "$j" | cksum | awk '{ print $1 }'; }

case "$mode" in
  rcfg)
    rcfg
    exit $?
    ;;

  path)
    printf '%s\n' "$file"
    [ -f "$file" ]
    exit $?
    ;;

  gate-files)
    [ -f "$file" ] && grep -qx "head $head" "$file" || exit 1
    awk '$1 == "pass" && $2 == "required-checks.sh" { for (i = 4; i <= NF; i++) if ($i ~ /^gate-files=./) { f = 1; print substr($i, 12) } }
         END { exit !f }' "$file" 2>/dev/null | tr ',' '\n' | grep .
    exit $?
    ;;

  required-reviewers)
    [ -f "$file" ] && grep -qx "head $head" "$file" || exit 1
    read -r v c <<<"$(awk '$1 == "pass" && $2 == "required-checks.sh" { v = "?"; c = "?"; for (i = 4; i <= NF; i++) { if ($i ~ /^required-reviewers=./) v = substr($i, 20); if ($i ~ /^rcfg=./) c = substr($i, 6) } print v, c }' "$file" 2>/dev/null)"
    [[ "${v:-}" =~ ^(-|[a-z0-9-]+(,[a-z0-9-]+)*)$ ]] && [ "${c:-?}" = "$(rcfg)" ] || exit 1
    [ "$v" = - ] || tr ',' '\n' <<<"$v"
    exit 0
    ;;

  verdicts)
    [ -f "$file" ] && grep -qx "head $head" "$file" || exit 1
    awk '$1 == "verdict" && $2 == "review-next.sh" && $4 ~ /^verdict=review:[0-9]+$/ && $5 ~ /^by=[a-z0-9-]+$/ { f = 1; print $4, $5 }
         END { exit !f }' "$file" 2>/dev/null
    exit $?
    ;;

  verify)
    [ -f "$file" ] || { echo "clearance-receipt: no receipt for $repo#$pr at $head" >&2; exit 1; }
    # The head is in the file NAME and again in the file, and both must say this SHA: a
    # receipt earned at an earlier head must not authorise a later one under any spelling.
    grep -qx "head $head" "$file" || {
      echo "clearance-receipt: the receipt for $repo#$pr does not name head $head — refusing" >&2
      exit 1
    }
    # A review-next.sh --clear line stands in for the review pass (qa-head keeps the checker).
    # After the last round, a checker FAIL recorded BEFORE the last-round line counts as
    # addressed; one recorded after it still refuses.
    path=""; at=""
    [ -n "$unrev" ] && read -r path at <<EOF
$(awk '$2 == "review-next.sh" && $1 ~ /^(last-round|qa-head|qa-zero|zero-zero)$/ { print $1, $3 }' "$file" 2>/dev/null | tail -n 1)
EOF
    failed="$(awk -v p="$path" -v t="$at" '$1 == "fail" && !(p == "last-round" && $2 == "pr-verdict-clearance.sh" && $3 < t) { print $2 }' \
      "$file" 2>/dev/null | tr '\n' ' ')"
    [ -z "$failed" ] || {
      echo "clearance-receipt: $repo#$pr at $head failed: ${failed% } — refusing" >&2
      exit 1
    }
    got="$(awk '$1 == "pass" { print $2 }' "$file" 2>/dev/null)"
    need="$REQUIRED"
    if [ "$path" = qa-head ]; then
      need="required-checks.sh pr-body-clearance.sh $CHECKER"
    elif [ -n "$path" ]; then
      need="required-checks.sh pr-body-clearance.sh"
    else
      awk '$1 == "pass" && $2 == "review-clearance.sh" && $4 == "external" { f = 1 } END { exit !f }' \
        "$file" 2>/dev/null || need="$need $CHECKER"
    fi
    missing=""
    for r in $need; do
      grep -qxF -- "$r" <<<"$got" || missing="${missing:+$missing }$r"
    done
    [ -z "$missing" ] || {
      echo "clearance-receipt: $repo#$pr at $head has not passed: $missing" >&2
      exit 1
    }
    if [ -n "$map" ]; then
      got_map="$(awk '$1 == "pass" && $2 == "pr-body-clearance.sh" { c = ""; for (i = 4; i <= NF; i++) if ($i ~ /^map=/) c = substr($i, 5) } END { print c }' "$file" 2>/dev/null)"
      [ "$got_map" = "$map" ] || {
        if [ -z "$got_map" ]; then echo "clearance-receipt: the pr-body-clearance.sh pass at $head carries no pr_criteria hash, so it read no slice: re-run it against the task" >&2
        else echo "clearance-receipt: the pr-body-clearance.sh pass at $head read pr_criteria and slice $got_map, and the committed task says $map: re-run it" >&2; fi
        exit 1; }
    fi
    [ -z "$crit" ] && exit 0
    m="$(awk '$1 == "pass" && $2 == "pr-body-clearance.sh" { c = ""; for (i = 4; i <= NF; i++) if ($i ~ /^criteria=[0-9]+$/) c = substr($i, 10) } END { print c }' "$file" 2>/dev/null)"
    case "$m" in
      0) exit 0 ;;
      '') echo "clearance-receipt: the pr-body-clearance.sh pass at $head carries no criteria count (an older receipt): re-run it" >&2 ;;
      *) echo "clearance-receipt: $repo#$pr at $head has $m ✗ criteria (AUTONOMY.md precondition 3): the owner merges" >&2 ;;
    esac
    exit 1
    ;;

  record)
    mkdir -p "$dir" 2>/dev/null || exit 0
    [ -z "$rrev" ] || [ "$rsum" != "$(rcfg)" ] || rrev="$rrev rcfg=$rsum"
    # A waiver line keeps its FIRST stamp at this head: re-stamping it each tick would waive a
    # FAIL posted after it (AUTONOMY.md, "never one recorded after it").
    case "$result" in last-round|qa-head|qa-zero|zero-zero)
      [ -f "$file" ] && awk -v r="$result" '$1 == r && $2 == "review-next.sh" { f = 1 } END { exit !f }' \
        "$file" 2>/dev/null && exit 0 ;;
    esac
    # verify compares stamps as strings, so anything but this one shape is replaced by now.
    printf '%s' "$stamp" | grep -Eqx '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z' \
      || stamp="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    tmp="$file.$$"
    {
      printf 'repo %s\npr %s\nhead %s\n' "$repo" "$pr" "$head"
      # One line per script AND kind: an internal run at this head cannot erase an external one.
      # A verdict line is replaced only by its own login's next one, and replaces nothing else.
      [ -f "$file" ] && awk '$1 ~ /^(pass|fail|last-round|qa-head|qa-zero|zero-zero|clear|live|hand-off|concern|dependent|unknown|verdict)$/ &&
        ($1 == "verdict" ? !(r == "verdict" && $5 == b) : (r == "verdict" || !($2 == s && ($4 == "external" ? "external" : "internal") == k)))' \
        s="$script" k="${kind:-internal}" r="$result" b="$by" "$file"
      printf '%s %s %s%s\n' "$result" "$script" "$stamp" "${kind:+ $kind}${mark:+ $mark}${by:+ $by}${crit:+ $crit}${map:+ map=$map}$gate$rrev"
    } > "$tmp" 2>/dev/null && mv -f "$tmp" "$file" 2>/dev/null
    rm -f "$tmp" 2>/dev/null
    find "$dir" -type f -mtime "+$KEEP_DAYS" -delete 2>/dev/null
    exit 0
    ;;
esac
