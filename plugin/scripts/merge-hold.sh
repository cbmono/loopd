#!/usr/bin/env bash
#
# merge-hold.sh — does the task's role session, an open hand-off or a late concern hold its PR's merge?
#
#   merge-hold.sh check <task-doc> --head <sha> [--instance DIR] [--record --repo O/R --pr N]
#                       -> clear · role session live · hand-off open · late concern <why> · session unknown
#                          (a hand-off whose every `filed job` only merges a `pr:` PR holds nothing)
#   merge-hold.sh verify --bundle DIR --repo O/R --pr N --head SHA   (merge-permit.sh)
#   merge-hold.sh marks <bundle>   -> `<task> <mark>` per task (agent-sessions.sh save)
#   merge-hold.sh concern <task-doc> -> clear · open Q<n> · owed Q<n> · unrun (step-2-refine-drafts.md)
#   merge-hold.sh owner <task-doc>... [--instance DIR] -> clear · the first task's owner_merges reason
#
# Exit 0 clear · 1 held, verify refuses, or the owner merges · 2 unknown, or usage. The session is read from the
# listing step 4 saves, stale past FRESH_MINUTES or past a resume since. Reasoning:
# docs/pm-design.md#step-4. Verified by tests/awaiting-render.test.sh, tests/subagent-merge-yolo.test.sh.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)" || exit 2
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/critique-receipt.sh" || exit 2
FRESH_MINUTES=30
TERMINAL=" done gone stopped completed cancelled failed error exited "
usage() { sed -n '5,10p' "$0" >&2; exit 2; }

fmval() { # <doc> <key>
  awk 'NR == 1 && $0 != "---" { exit } /^---[[:space:]]*$/ { n++; if (n == 2) exit; next } n == 1' "$1" 2>/dev/null \
    | sed -n "s/^$2:[[:space:]]*//p" | head -n 1 | sed 's/[[:space:]]#.*$//' | tr -d "\"' "
}

mark() { # <task-doc>...
  local f s n out=""
  for f; do
    s="$(fmval "$f" session)"
    n="$(grep -cE '^\* DISPATCH |(woke|resumed) [0-9a-f]{8}|resume launched|dispatched [0-9a-f-]{8,} for hand-off |spawned; session id unresolved' "$f" 2>/dev/null)"
    out="${out:+$out,}${s%%-*}.${n:-0}"
  done
  printf '%s' "${out:--}" | tr -c 'A-Za-z0-9.,-' '-'
}

owners() { # <bundle> <repo> <pr> — every task whose frontmatter `pr:` names the PR, as merge-permit.sh reads it
  local re f fm
  re="$(printf '%s' "$2" | sed 's/[.+*?^$|]/\\&/g')"
  for f in "$1"/projects/*/tasks/*.md; do
    [ -f "$f" ] || continue
    fm="$(awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next }
         fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) }
         fm == 1 && inpr { print }' "$f" 2>/dev/null)"
    grep -Eq "/$re/pull/$3([^0-9]|\$)" <<<"$fm" && printf '%s\n' "$f"
  done
}

session_of() { # <task> -> clear | live | unknown
  local sid saved st want
  sid="$(fmval "$1" session)"
  if [ -z "$sid" ]; then
    grep -qE 'spawned; session id unresolved|resume launched; session id unresolved' "$1" && { echo unknown; return; }
    echo clear; return
  fi
  saved="$inst/$AB_SESSIONS_SAVED"
  [ -f "$saved" ] && [ -z "$(find "$saved" -mmin +"$FRESH_MINUTES" 2>/dev/null)" ] || { echo unknown; return; }
  want="$(awk -v k="$(ab_task_key "$1")" '$1 == k { print $2; exit }' "$(dirname "$saved")/marks" 2>/dev/null)"
  [ -n "$want" ] && [ "$want" = "$(mark "$1")" ] || { echo unknown; return; }
  st="$(AB_SESSIONS_LISTING="$saved" bash "$HERE/agent-sessions.sh" states --instance "$inst" "$sid" 2>/dev/null)" || { echo unknown; return; }
  read -r _ st _ <<<"$st"
  case "$st" in working|blocked) echo live ;; *) case "$TERMINAL" in *" $st "*) echo clear ;; *) echo unknown ;; esac ;; esac
}

REF='(pr )?(https://[^/[:space:]]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+|([A-Za-z0-9_.-]+/)?[A-Za-z0-9_.-]+#[0-9]+|#[0-9]+)'
MERGE_JOB="^[[:space:]]*(review and )?merge $REF((,| and|, and| &) $REF)*\.?[[:space:]]*\$"

merge_only() { # <task> <hand-off id> — 0 when every `filed job` line only asks to merge a PR the task's `pr:` lists
  local own jobs j r o n
  own="$(awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next }
              fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) } fm == 1 && inpr' "$1" 2>/dev/null |
         grep -oE 'https://[^/[:space:]]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+' | cut -d/ -f4- | sed 's#/pull/#\##' | tr '[:upper:]' '[:lower:]')"
  jobs="$(sed -n 's/^filed job //p' "$inst/$AB_HANDOFFS/$2.txt" 2>/dev/null)"
  [ -n "$own" ] && [ -n "$jobs" ] || return 1
  while IFS= read -r j; do
    j="$(printf '%s' "$j" | tr '[:upper:]' '[:lower:]')"
    [[ "$j" =~ $MERGE_JOB ]] || return 1
    while IFS= read -r r; do
      r="${r#pr }"; r="$(printf '%s' "$r" | sed -E 's#^https://[^/]+/##; s#/pull/#\##')"
      n="${r##*#}"; o="${r%#*}"
      awk -F'[/#]' -v o="$o" -v n="$n" '$3 == n && (o == "" || o == $1 "/" $2 || o == $2) { f = 1 } END { exit !f }' <<<"$own" || return 1
    done <<<"$(printf '%s\n' "$j" | grep -oE "$REF")"
  done <<<"$jobs"
}

handoff_of() { # <task> -> clear | hand-off; exit 2 unreadable
  local open e id hs t
  open="$(bash "$HERE/fold-answers.sh" --list "$1" open_questions 2>/dev/null)" || return 2
  while IFS= read -r e; do
    case "$e" in *' --- '*|Q[0-9]*': do: deploy '*) continue ;; Q[0-9]*': do: '*'hand-off '*) ;; *) continue ;; esac
    id="$(printf '%s' "$e" | grep -oE 'hand-off [0-9a-f]{8}-[0-9a-f]{8}')"; id="${id%%$'\n'*}"; id="${id#hand-off }"
    [ -n "$id" ] || continue
    hs="$(grep -F "· hand-off $id ·" "$1" | sed -n 's/.* · heads \(.*\)$/\1/p')"; hs="${hs##*$'\n'}"
    for t in $hs; do
      case "$t" in unknown|"$head") merge_only "$1" "$id" && break; echo hand-off; return 0 ;; esac
    done
  done <<<"$open"
  echo clear
}

concern_of() { # <task> -> clear | open Q<n> | owed Q<n> | unrun; exit 2 unreadable
  local open notes q k=0
  if grep -qE '^\* [0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]* early promote:' "$1"; then
    notes="$(bash "$HERE/fold-answers.sh" --list "$1" advisor_notes 2>/dev/null)" || return 2
    printf '%s\n' "$notes" | grep . | grep -qvE "$CRITIQUE_NOT_RUN" || { echo unrun; return 0; }
  fi
  open="$(bash "$HERE/fold-answers.sh" --list "$1" open_questions 2>/dev/null)" || return 2
  for q in $(sed -nE 's/^\* [0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]* late concern (Q[0-9]+)[[:space:]]*$/\1/p' "$1"); do
    k=$((k + 1))
    grep -E "^$q: advisor: " <<<"$open" | awk '{ n = 0; while ((i = index(substr($0, n + 1), " --- ")) > 0) n += i + 4
      if (!(n > 0 && substr($0, n + 1) ~ /[^[:space:]]/)) o = 1 } END { exit !o }' && { echo "open $q"; return 0; }
    [ "$k" = 1 ] && ! grep -qE "for late concern $q[[:space:]]*\$" "$1" && { echo "owed $q"; return 0; }
  done
  echo clear
}

owner_of() { # <task> -> clear | why the owner merges (SCHEMA.md → owner_merges); exit 2 unreadable or no frontmatter
  local v fm vals out=clear
  fm="$(LC_ALL=C awk 'NR == 1 && $0 !~ /^---[[:space:]]*$/ { bad = 1; exit } /^---[[:space:]]*$/ { n++; if (n == 2) exit; next }
             n == 1 { print } END { exit bad }' "$1" 2>/dev/null)" || return 2
  vals="$(LC_ALL=C sed -n 's/^owner_merges:[[:space:]]*/=/p' <<<"$fm")" || return 2
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    v="$(printf '%s' "${v#=}" | LC_ALL=C sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//')"
    case "$v" in
      false|\"false\"|\'false\') ;;
      true|\"true\"|\'true\') out="the task sets owner_merges: true, so the owner merges"; break ;;
      *) out="the task's owner_merges is '$(printf '%.40s' "$v" | LC_ALL=C tr -d '[:cntrl:]')', not true or false, so the owner merges"; break ;;
    esac
  done <<<"$vals"
  echo "$out"
}

judge() { # <task>... -> the first hold among them: live, hand-off, concern, unknown, else clear
  local f s h c worst=clear
  for f; do
    s="$(session_of "$f")"; h="$(handoff_of "$f")" || h=unknown
    [ "$s" = live ] && { echo live; return; }
    [ "$h" = hand-off ] && worst=hand-off
    c="$(concern_of "$f")" || c=unknown
    case "$worst:$c" in clear:open*|clear:owed*|clear:unrun) worst=concern ;; *:unknown) h=unknown ;; esac
    [ "$worst" = clear ] && [ "$s$h" != clearclear ] && worst=unknown
  done
  echo "$worst"
}

mode="${1:-}"; [ $# -gt 0 ] && shift
tasks=(); head=""; inst=""; record=""; repo=""; pr=""
while [ $# -gt 0 ]; do
  case "$1" in
    --record) record=yes; shift ;;
    --head|--instance|--bundle|--repo|--pr)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --head) head="$2" ;; --instance|--bundle) inst="$2" ;; --repo) repo="$2" ;; --pr) pr="$2" ;; esac
      shift 2 ;;
    -*) usage ;;
    *) tasks+=("$1"); shift ;;
  esac
done

if [ "$mode" = concern ]; then
  [ "${#tasks[@]}" = 1 ] && [ -f "${tasks[0]}" ] || usage
  c="$(concern_of "${tasks[0]}")" || { echo "merge-hold: open_questions or advisor_notes unreadable in ${tasks[0]}" >&2; exit 2; }
  echo "$c"; [ "$c" = clear ]; exit
fi
if [ "$mode" = owner ]; then
  [ "${#tasks[@]}" -ge 1 ] || usage
  for f in "${tasks[@]}"; do
    case "$f" in /*) ;; *) [ -f "$f" ] || [ -z "$inst" ] || f="$inst/$f" ;; esac
    o="$(owner_of "$f")" || { echo "the task document $f is unreadable, so the owner merges"; exit 2; }
    [ "$o" = clear ] || { echo "$o"; exit 1; }
  done
  echo clear; exit 0
fi
if [ "$mode" = marks ]; then
  [ "${#tasks[@]}" = 1 ] && [ -d "${tasks[0]}" ] || usage
  for f in "${tasks[0]}"/projects/*/tasks/*.md; do [ -f "$f" ] && printf '%s %s\n' "$(ab_task_key "$f")" "$(mark "$f")"; done
  exit 0
fi
[ -n "$head" ] || usage
if ! [[ "$head" =~ ^[0-9a-f]{40}$ ]]; then
  badhead="merge-hold: --head $(printf '%s' "$head" | tr -d '[:cntrl:]') is not a 40-character lowercase hex sha"
  if [ "$mode" = verify ]; then echo "$badhead"; else echo "$badhead" >&2; fi
  exit 2
fi

if [ "$mode" = verify ]; then
  [ -n "$inst" ] && [ -n "$repo" ] && [ -n "$pr" ] || usage
  docs=(); while IFS= read -r f; do [ -n "$f" ] && docs+=("$f"); done <<<"$(owners "$inst" "$repo" "$pr")"
  [ "${#docs[@]}" -ge 1 ] || { echo "no task document names $repo#$pr"; exit 1; }
  rf="$("$HERE/clearance-receipt.sh" path --bundle "$inst" --repo "$repo" --pr "$pr" --head "$head" 2>/dev/null)"
  line="$(awk '$2 == "merge-hold.sh" { l = $0 } END { print l }' "$rf" 2>/dev/null)"
  [ -n "$line" ] || { echo "no merge-hold.sh line for $repo#$pr at $head: run merge-hold.sh check --record first"; exit 1; }
  read -r verdict _ stamp got <<<"$line"
  [ "$verdict" = clear ] || { echo "merge held at $head: $verdict (merge-hold.sh)"; exit 1; }
  cutoff="$(python3 -c 'import datetime as d, sys; print((d.datetime.now(d.timezone.utc) - d.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$FRESH_MINUTES" 2>/dev/null)"
  [ -n "$cutoff" ] && [ ! "$stamp" \< "$cutoff" ] || { echo "the merge-hold.sh line at $head is older than ${FRESH_MINUTES}m: re-run check --record"; exit 1; }
  [ "${got:-}" = "$(mark "${docs[@]}")" ] || { echo "the task's round moved since the merge-hold.sh line at $head: re-run check --record"; exit 1; }
  for f in "${docs[@]}"; do
    h="$(handoff_of "$f")" || { echo "open_questions unreadable in $f"; exit 1; }
    [ "$h" = clear ] || { echo "a hand-off is open at $head in $f"; exit 1; }
    c="$(concern_of "$f")" || { echo "advisor_notes unreadable in $f"; exit 1; }
    [ "$c" = clear ] || { echo "a late concern holds $f: $c"; exit 1; }
  done
  exit 0
fi

[ "$mode" = check ] && [ "${#tasks[@]}" = 1 ] || usage
task="${tasks[0]}"
ab_task_key "$task" >/dev/null || { echo "merge-hold: not a task document path (projects/<p>/tasks/<t>.md): $task" >&2; usage; }
[ -z "$record" ] || { [ -n "$repo" ] && [ -n "$pr" ]; } || usage
case "$task" in /*) ;; *) [ -f "$task" ] || [ -z "$inst" ] || task="$inst/$task" ;; esac
[ -f "$task" ] && [ -r "$task" ] || { echo "merge-hold: no readable task document: $task" >&2; exit 2; }
if [ -z "$inst" ]; then
  case "$task" in */projects/*/tasks/*) inst="${task%/projects/*}" ;; *) inst="$PWD" ;; esac
fi

docs=("$task")
if [ -n "$record" ]; then
  docs=(); while IFS= read -r f; do [ -n "$f" ] && docs+=("$f"); done <<<"$(owners "$inst" "$repo" "$pr")"
  [ "${#docs[@]}" -ge 1 ] || docs=("$task")
fi
v="$(judge "${docs[@]}")"
[ -z "$record" ] || "$HERE/clearance-receipt.sh" record merge-hold.sh --hold "$v" --mark "$(mark "${docs[@]}")" \
  --bundle "$inst" --repo "$repo" --pr "$pr" --head "$head" >/dev/null 2>&1
case "$v" in
  live) echo "role session live"; exit 1 ;;
  hand-off) echo "hand-off open"; exit 1 ;;
  concern) for f in "${docs[@]}"; do c="$(concern_of "$f")"; [ "$c" = clear ] || break; done
           echo "late concern $c"; exit 1 ;;
  unknown) echo "session unknown"; exit 2 ;;
esac
echo clear
