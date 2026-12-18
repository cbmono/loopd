#!/usr/bin/env bash
#
# reply.sh — apply the owner's typed Needs-you reply line in one call: one commit, one push, one table.
#
#   Usage: reply.sh [--instance DIR] --text-file <file>
#
# Verbs ok/appr, ans/q, prom/prm, mrg, cncl/del, done; ids, a-b, lists, skip N, all, `; ` groups. Ids resolve through
# row-ids.sh (a needs-you-block.sh --extra item's too), writes go through answer.sh and promote.sh --no-publish, mrg
# prints merge-line.sh's line and merges nothing. Only the printed all-at-once line takes each `### Q<n>` recommendation;
# `done N` answers a do row's own Q<n> `done`, typed per row and never in that line.
# A D<n> ok during a live tick is `queued` (web-queue.sh, the next tick applies it); a gate-file review row's ok signs its mark.
# Exit: 0 all applied or queued · 1 some rows refused · 2 usage · 3 some groups not owned, handed back on `fallback:`
#       4 committed, but the push failed. Reasoning: reply-sh-deterministic-reply-dispatcher/task-001, loopd-core/task-054.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/counts.sh" || exit 2
. "$HERE/lib/tick-running.sh" || exit 2
. "$HERE/lib/gate-mark.sh" || exit 2
usage() { sed -n '5p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "reply: python3 is required" >&2; exit 2; }

inst="."; text_file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance)  [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --text-file) [ $# -ge 2 ] || usage; text_file="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$text_file" ] && [ -r "$text_file" ] || usage
inst="$(cd "$inst" 2>/dev/null && pwd -P)" && ab_is_bundle "$inst" || { echo "reply: not an instance root (instance.config.json)" >&2; exit 2; }
root="$(git -C "$inst" rev-parse --show-toplevel 2>/dev/null)" || { echo "reply: $inst is not a git work tree" >&2; exit 2; }
reply="$(tr '\n\r\t' '   ' < "$text_file" | sed -e 's/^ *//' -e 's/ *$//')"
[ -n "$reply" ] || usage

# Restore and signals
T="$(mktemp -d "${TMPDIR:-/tmp}/reply.XXXXXX")" || exit 2
wrote=(); child=""; committed=0
restore() { # <path>... — back to HEAD, staged or not
  [ $# -gt 0 ] || return 0
  git -C "$root" reset -q -- "$@" 2>/dev/null
  git -C "$root" checkout -q -- "$@" 2>/dev/null
}
finish() {
  [ -z "$child" ] || wait "$child" 2>/dev/null
  [ "$committed" = 1 ] || restore ${wrote[@]+"${wrote[@]}"}
  rm -rf "$T"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
run() { "$@" & child=$!; wait "$child"; local rc=$?; child=""; return "$rc"; }
run_in_root() { ( cd "$root" && exec "$@" ) & child=$!; wait "$child"; local rc=$?; child=""; return "$rc"; }

# Parse
gverb=(); gitems=(); gskip=(); notowned=()
parse_group() { # <group>
  local g="$1" v items="" skip="" w mode=item k
  local -a t
  IFS=' ' read -r -a t <<<"$(tr '[:upper:]' '[:lower:]' <<<"$g" | tr ',+' '  ')"
  case "${t[0]-}" in
    ok|appr) v=ok ;; ans|q) v=ans ;; prom|prm) v=prom ;; mrg) v=mrg ;; cncl|del) v=cncl ;; done) v=done ;;
    *) notowned+=("$g"); return ;;
  esac
  for ((k = 1; k < ${#t[@]}; k++)); do
    w="${t[$k]}"
    case "$mode|$w" in
      "item|skip"|"item|not") mode=skip ;;
      "item|n") ;;
      "item|all") items="$items all" ;;
      *) [[ "$w" =~ ^[0-9]+(-[0-9]+)?$ ]] || { notowned+=("$g"); return; }
         if [ "$mode" = skip ]; then skip="$skip $w"; mode=item; else items="$items $w"; fi ;;
    esac
  done
  [ "$mode" = item ] && [ -n "$items" ] || { notowned+=("$g"); return; }
  gverb+=("$v"); gitems+=("${items# }"); gskip+=("${skip# }")
}
rest="$reply"
while [ -n "$rest" ]; do
  g="${rest%%;*}"; [ "$g" = "$rest" ] && rest="" || rest="${rest#*;}"
  g="$(sed -e 's/^ *//' -e 's/ *$//' <<<"$g")"
  [ -z "$g" ] || parse_group "$g"
done
fallback() { # <ans ids>
  local out="" g
  for g in ${notowned[@]+"${notowned[@]}"}; do out="${out:+$out; }$g"; done
  [ -z "${1# }" ] || out="${out:+$out; }ans ${1# }"
  [ -z "$out" ] || echo "fallback: $out"
}
[ ${#gverb[@]} -gt 0 ] || { fallback ""; exit 3; }

# Tick lock: D<n> ok rows only, read once they resolve
lock_path=""; d_refused=""; d_mode=""; me=""
lock_state() { tick_running "$inst"; local st=$?; LOCK_MSG="$(printf '%s' "$TICK_RUNNING_MSG" | head -n1)"; return "$st"; }
d_gate() { # sets d_mode: apply, queue or refused
  local rc
  [ -z "$d_mode" ] || return 0
  lock_state
  case $? in
    0) lock_path=none; d_mode=apply ;;
    5) bash "$HERE/tick-reap.sh" --instance "$inst"; rc=$?
       if [ "$rc" -ne 0 ]; then
         lock_path="reap failed (tick-reap.sh exit $rc)"; d_mode=refused
         d_refused="the closed tick's lock was not released (tick-reap.sh exit $rc); retry the ok rows once it is"
       else lock_path=reaped; d_mode=apply; fi ;;
    1) lock_path="live, queued"; d_mode=queue ;;
    *) lock_path="stale or unreadable"; d_mode=refused
       d_refused="the tick lock is stale or unreadable ($LOCK_MSG); retry the ok rows once it is released" ;;
  esac
}
who() { [ -n "$me" ] || me="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"; printf '%s' "${me:-<unknown>}"; }
queue_ok() { # <target index> — the D<n> line's shown-hash read at the committed HEAD
  local k="$1" rel="${T_path[$1]#/}" h id
  mkdir -p "$T/head/$k"
  if ! git -C "$inst" show "HEAD:./$rel" > "$T/head/$k/project.md" 2>/dev/null ||
     ! h="$(bash "$HERE/fold-answers.sh" --hash "${T_label[$k]}" "$T/head/$k/project.md" 2>/dev/null | head -n1)" || [ -z "$h" ]; then
    T_st[$k]="refused: ${T_label[$k]} is not an unanswered decision in the committed $rel"; return
  fi
  id="ok-$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')"
  if printf '{"type":"ok","id":"%s","task":"%s","q":"%s","shown":"%s"}' "$id" "$rel" "${T_label[$k]}" "$h" |
     bash "$HERE/web-queue.sh" append --ok --from "$(who)" --instance "$inst" > "$T/q.out" 2>&1; then T_st[$k]=queued
  else T_st[$k]="refused: $(tail -n1 "$T/q.out")"; fi
}
d_taken() { # <where> <refusal> — a tick took the lock after the gate: queue the D<n> rows while it is live
  local k st
  lock_path="${lock_path:+$lock_path, }taken before the $1"
  lock_state; st=$?
  [ "$st" = 1 ] || d_refused="$2"
  for k in ${T_id[@]+"${!T_id[@]}"}; do
    [ "${T_verb[$k]}" = ok ] && [ -n "${T_doc[$k]}" ] || continue
    if [ "$st" = 1 ]; then queue_ok "$k"; else T_st[$k]=dref; fi
  done
}
sign_off() { # <target index> — the owner's sign-off on a gate-file PR's AB_GATE_MERGES mark
  local k="$1" f
  f="$(gm_find "$inst/$AB_GATE_MERGES" "${T_path[$k]}")" && gm_read "$f" \
    || { T_st[$k]="refused: no gate-file merge of ${T_path[$k]} is recorded on this clone"; return; }
  if gm_write "$f" "$GM_URL" "$GM_HEAD" "$GM_VER" "$GM_CLASS" "signed-by $(who) $(date -u +%Y-%m-%dT%H:%M:%SZ)"; then T_st[$k]=ok
  else T_st[$k]="refused: the sign-off could not be written"; fi
}

# Resolve
all_line="$(ab_all_at_once "$inst" 2>/dev/null)"
printed="$(bash "$HERE/needs-you-block.sh" --instance "$inst" --all-line 2>/dev/null)"
aao=0; { [ -n "$all_line" ] && [ "$reply" = "$all_line" ]; } || { [ -n "$printed" ] && [ "$reply" = "$printed" ]; } && aao=1
maxid="$(awk "$(cat "$HERE/lib/row-id.awk")"'{ x = rowid($0); if (x + 0 > m) m = x + 0 } END { print m + 0 }' "$inst/$AB_AWAITING" 2>/dev/null)"
I_text=(); I_verb=(); I_kind=(); I_fixed=()
T_item=(); T_id=(); T_verb=(); T_rv=(); T_path=(); T_label=(); T_st=(); T_extra=(); T_doc=()
seen=" "
in_skip() { # <id> <skip list>
  local s
  for s in $2; do
    case "$s" in
      *-*) [ "$1" -ge "${s%-*}" ] && [ "$1" -le "${s#*-}" ] && return 0 ;;
      *) [ "$1" -eq "$s" ] && return 0 ;;
    esac
  done
  return 1
}
own() { case "$1|$2" in "ok|review"|"ans|answer"|"ans|grant"|"prom|prom"|"mrg|merge"|"done|do") return 0 ;; esac; return 1; }
own_name() { case "$1" in ok) echo review ;; ans) echo answer ;; prom) echo prom ;; mrg) echo merge ;; done) echo do ;; esac; }
target() { # <item> <id> <verb> <row verb> <path> <label> <status>
  T_item+=("$1"); T_id+=("$2"); T_verb+=("$3"); T_rv+=("$4"); T_path+=("$5"); T_label+=("$6"); T_st+=("$7"); T_extra+=(""); T_doc+=("")
}
resolve_item() { # <group index> <item>
  local gi="$1" it="$2" v="${gverb[$1]}" q="$2" out rc ii id rv path label n=0 added=0 sk=0
  ii=${#I_text[@]}; I_text+=("$it"); I_verb+=("$v"); I_kind+=(single); I_fixed+=("")
  if [ "$v" = cncl ]; then
    I_fixed[$ii]="refused: reply.sh writes no cancel; cancel or delete it by hand in its task document"; return
  fi
  if [ "$it" = all ]; then
    case "$v" in prom|mrg|done) I_fixed[$ii]="refused: all never expands to $(own_name "$v") rows; type their ids"; return ;; esac
    q="1-$maxid"
  fi
  case "$q" in *-*) I_kind[$ii]=range ;; esac
  out="$(bash "$HERE/row-ids.sh" resolve --instance "$inst" "$q" 2>"$T/ids.err")"; rc=$?
  if [ "$rc" -eq 2 ]; then
    echo "refused: the ids cannot be resolved ($(head -n1 "$T/ids.err")); nothing written — reprint the list and retry"
    exit 1
  fi
  while IFS=$'\t' read -r id rv path label; do
    [ -n "$id" ] || continue
    case "$id" in stale\ *) I_fixed[$ii]="refused: stale ${id#stale }"; continue ;; esac
    n=$((n + 1))
    in_skip "$id" "${gskip[$gi]}" && { sk=$((sk + 1)); continue; }
    case "$seen" in *" $v:$id "*) added=$((added + 1)); continue ;; esac
    if own "$v" "$rv"; then
      seen="$seen$v:$id "; target "$ii" "$id" "$v" "$rv" "$path" "$label" ""; added=$((added + 1))
    elif [ "$v|$rv" = "mrg|held" ]; then
      target "$ii" "$id" "$v" "$rv" "$path" "$label" "refused: the merge is held; it returns as a merge row once the hold clears"; added=$((added + 1))
    elif [ "${I_kind[$ii]}" = single ]; then
      if [ "$v|$rv" = "ans|unblock" ]; then
        target "$ii" "$id" "$v" "$rv" "$path" "$label" "refused: an unblock row takes a decision in words; use /$PLUGIN_NAME:answer"
      else
        target "$ii" "$id" "$v" "$rv" "$path" "$label" "refused: #$id is a $rv row; $v acts only on $(own_name "$v") rows"
      fi
      added=$((added + 1))
    fi
  done <<<"$out"
  [ "${I_kind[$ii]}" = range ] && [ "$added" -eq 0 ] || return 0
  [ "$n" -eq 0 ] || [ "$sk" -lt "$n" ] || return 0
  if [ "$n" -eq 0 ]; then I_fixed[$ii]="refused: no live row in $it"
  else I_fixed[$ii]="refused: no $(own_name "$v") row in $it"; fi
}
for gi in "${!gverb[@]}"; do
  for it in ${gitems[$gi]}; do resolve_item "$gi" "$it"; done
done

# mrg: relay merge-line.sh
no_read=0
merge_mark() { # <id> — lib/merge-row.awk's mark for that row, or nothing
  awk -v want="$1" "$(cat "$HERE/lib/row-id.awk" "$HERE/lib/merge-row.awk")"'
    function flush() { if (!done && r != "" && rowid(r) == want) { printf "%s", mergemark(r, notes); done = 1 } }
    /^##[[:space:]].*Awaiting you/ { inblk = 1; next }
    inblk && /^##[[:space:]]/      { exit }
    inblk && /^[[:space:]]*\* /    { flush(); r = $0; sub(/^[[:space:]]*/, "", r); notes = ""; next }
    inblk && r != "" && /^[[:space:]]+[^[:space:]]/ { notes = notes (notes == "" ? "" : "\n") $0 }
    END { flush() }' "$inst/$AB_AWAITING"
}
for k in ${T_id[@]+"${!T_id[@]}"}; do
  [ "${T_verb[$k]}" = mrg ] && [ -z "${T_st[$k]}" ] || continue
  mark="$(merge_mark "${T_id[$k]}")"
  if [ -z "$mark" ]; then T_st[$k]="refused: the row withholds its merge command (a warning, a wait or a grant deferral)"; continue; fi
  if [ "$no_read" = 1 ]; then T_st[$k]="refused: an earlier gh read timed out; no merge command"; continue; fi
  IFS=$'\037' read -r _ _ url head <<<"$mark"
  out="$(bash "$HERE/merge-line.sh" "$url" "$head" 2>/dev/null)"; rc=$?
  out="${out#  > }"
  case $rc in
    0) T_st[$k]="ok: $out" ;;
    4) no_read=1; T_st[$k]="refused: $out" ;;
    *) T_st[$k]="refused: ${out:-merge-line.sh exit $rc}" ;;
  esac
done

# Validate each write row before any write
dirty() { [ -n "$(git -C "$root" status --porcelain -- "$1" 2>/dev/null)" ]; }
B_doc=(); B_kind=(); B_ok=()
batch_of() { # <q|d> <doc> — sets BI, that document's batch file index
  local i
  for i in ${B_doc[@]+"${!B_doc[@]}"}; do
    [ "${B_kind[$i]}" = "$1" ] && [ "${B_doc[$i]}" = "$2" ] && { BI=$i; return; }
  done
  BI=${#B_doc[@]}; B_doc+=("$2"); B_kind+=("$1"); B_ok+=(0); : > "$T/b.$BI.tsv"
}
rec_text() { # <doc> <Q<n>>
  bash "$HERE/fold-answers.sh" --block "$2" "$1" 2>/dev/null | python3 -c '
import json, sys
try: r = (json.load(sys.stdin) or {}).get("recommendation", "")
except ValueError: r = ""
print(" ".join(r.split("\n")).replace("\t", " ").replace("\r", " ").strip(), end="")' 2>/dev/null
}
ALLROWS=""
[ "$aao" = 0 ] || ALLROWS="$(bash "$HERE/row-ids.sh" resolve --instance "$inst" "1-$maxid" 2>/dev/null)"
own_row() { awk -F'\t' -v p="$1" -v l="$2" '$2 == "grant" && $3 == p && $4 == l { f = 1 } END { exit !f }' <<<"$ALLROWS"; }
answer_rows() { # <target index>
  local k="$1" doc="$inst${T_path[$1]}" id="${T_id[$1]}" ol e q rec tail n=0
  ol="$(bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null)" || { T_st[$k]="refused: open_questions cannot be read"; return; }
  batch_of q "$doc"; T_doc[$k]=$BI
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in *" --- "*) tail="${e##* --- }"; [ -z "${tail// /}" ] || continue ;; esac
    q=""; [[ "$e" =~ ^(Q[0-9]+): ]] && q="${BASH_REMATCH[1]}"
    if [ "${T_rv[$k]}" = grant ]; then
      [ "$q" = "${T_label[$k]}" ] || continue
    else
      case "$e" in Q[0-9]*': do: deploy '*|Q[0-9]*': do: slack post '*|Q[0-9]*': do: qa rerun '*|Q[0-9]*': do: session unknown '*|Q[0-9]*': do: '*'hand-off '*) continue ;; esac
      if [ -z "$q" ]; then
        T_extra[$k]="${T_extra[$k]}$id"$'\t'"ans"$'\t'"refused: an unnumbered entry takes its answer in words; use /$PLUGIN_NAME:answer"$'\n'; continue
      fi
      own_row "${T_path[$k]}" "$q" && continue
    fi
    rec="$(rec_text "$doc" "$q")"
    if [ -z "$rec" ] || [[ "$rec" =~ ^[Nn]one([^[:alnum:]]|$) ]]; then
      T_extra[$k]="${T_extra[$k]}$id $q"$'\t'"ans"$'\t'"refused: $q has no recommendation; use /$PLUGIN_NAME:answer"$'\n'; continue
    fi
    if [[ "$rec" =~ ^([0-9]+|more|later)$ ]] || [[ "$rec" == *" --- "* ]]; then
      T_extra[$k]="${T_extra[$k]}$id $q"$'\t'"ans"$'\t'"refused: $q's recommendation cannot be recorded as typed; use /$PLUGIN_NAME:answer"$'\n'; continue
    fi
    printf '%s\t%s\t%s\n' "$doc" "$q" "$rec" >> "$T/b.$BI.tsv"; n=$((n + 1))
  done <<<"$ol"
  if [ "$n" -gt 0 ]; then T_st[$k]="pending $n"
  elif [ -n "${T_extra[$k]}" ]; then T_st[$k]=none
  else T_st[$k]="refused: no open question of this row is left on it"; fi
}
done_row() { # <target index> — the do row's own Q<n>: its label, or the entry naming its hand-off id
  local k="$1" doc="$inst${T_path[$1]}" l="${T_label[$1]}" ol q=""
  ol="$(bash "$HERE/fold-answers.sh" --list "$doc" open_questions 2>/dev/null)" || { T_st[$k]="refused: open_questions cannot be read"; return; }
  if [[ "$l" =~ ^Q[0-9]+$ ]]; then q="$(grep -m1 -E "^$l: do: " <<<"$ol" | grep -v ' --- ' | cut -d: -f1)"
  elif [[ "$l" =~ ^[0-9a-f]{8}-[0-9a-f]{8}$ ]]; then q="$(grep -E '^Q[0-9]+: do: ' <<<"$ol" | grep -F "hand-off $l" | grep -v ' --- ' | head -n1 | cut -d: -f1)"
  else T_st[$k]="refused: #${T_id[$k]}'s step is the command in its row; run it"; return
  fi
  [ -n "$q" ] || { T_st[$k]="refused: no open do question of this row is left on it"; return; }
  batch_of q "$doc"; T_doc[$k]=$BI
  printf '%s\t%s\tdone\n' "$doc" "$q" >> "$T/b.$BI.tsv"; T_st[$k]="pending 1"
}
fb_ans=""; pdocs=(); pk=()
for k in ${T_id[@]+"${!T_id[@]}"}; do
  [ -z "${T_st[$k]}" ] || continue
  doc="$inst${T_path[$k]}"
  case "${T_verb[$k]}" in
    ans) [ "$aao" = 1 ] || { T_st[$k]=handed; fb_ans="$fb_ans ${T_id[$k]}"; continue; } ;;
    ok) case "${T_path[$k]}" in
          https://*) if [ "${I_kind[${T_item[$k]}]}" = single ]; then sign_off "$k"; else T_st[$k]=gskip; fi; continue ;;
        esac
        d_gate
        case "$d_mode" in queue) queue_ok "$k"; continue ;; refused) T_st[$k]=dref; continue ;; esac ;;
  esac
  if [ ! -f "$doc" ]; then T_st[$k]="refused: no document at ${T_path[$k]}"; continue; fi
  if dirty "$doc"; then T_st[$k]="refused: ${T_path[$k]#/} has uncommitted changes; commit or discard them first"; continue; fi
  case "${T_verb[$k]}" in
    ok)  batch_of d "$doc"; T_doc[$k]=$BI; printf '%s\t%s\tok\n' "$doc" "${T_label[$k]}" >> "$T/b.$BI.tsv"; T_st[$k]="pending 1" ;;
    ans) answer_rows "$k" ;;
    done) done_row "$k" ;;
  esac
done
for k in ${T_id[@]+"${!T_id[@]}"}; do
  [ "${T_verb[$k]}" = prom ] && [ -z "${T_st[$k]}" ] || continue
  doc="$inst${T_path[$k]}"
  for i in ${B_doc[@]+"${!B_doc[@]}"}; do
    [ "${B_kind[$i]}" = q ] && [ "${B_doc[$i]}" = "$doc" ] && [ -s "$T/b.$i.tsv" ] || continue
    T_st[$k]="refused: this reply answers a question on it, and an answer folds only at the next tick; promote it after that"
    continue 2
  done
  pdocs+=("$doc"); pk+=("$k")
done

# Write: answers, decisions, promotions last
settle() { # <q|d> <batch index> <ok | refused: why>
  local k
  for k in ${T_id[@]+"${!T_id[@]}"}; do
    [ "${T_doc[$k]}" = "$2" ] && [[ "${T_st[$k]}" == pending* ]] || continue
    case "$1|$3" in
      "q|ok") T_st[$k]="ok (${T_st[$k]#pending } answered)" ;;
      *) T_st[$k]="$3" ;;
    esac
  done
}
write_batches() { # <q|d>
  local kind="$1" i idx=() rc why
  for i in ${B_doc[@]+"${!B_doc[@]}"}; do
    [ "${B_kind[$i]}" = "$kind" ] && [ -s "$T/b.$i.tsv" ] || continue
    idx+=("$i"); wrote+=("${B_doc[$i]}")
  done
  [ ${#idx[@]} -gt 0 ] || return 0
  : > "$T/all.tsv"; for i in "${idx[@]}"; do cat "$T/b.$i.tsv" >> "$T/all.tsv"; done
  run bash "$HERE/answer.sh" --instance "$inst" --no-publish --batch-file "$T/all.tsv" > "$T/out" 2> "$T/err"; rc=$?
  if [ "$rc" -eq 0 ]; then
    for i in "${idx[@]}"; do B_ok[$i]=1; settle "$kind" "$i" ok; done; return 0
  fi
  if [ "$kind" = d ] && ! lock_state; then
    d_taken write "a tick took the lock before the write; retry the ok rows after it"; return 0
  fi
  for i in "${idx[@]}"; do
    run bash "$HERE/answer.sh" --instance "$inst" --no-publish --batch-file "$T/b.$i.tsv" > "$T/out" 2> "$T/err"; rc=$?
    if [ "$rc" -eq 0 ]; then B_ok[$i]=1; settle "$kind" "$i" ok
    else why="$(tail -n1 "$T/out")"; settle "$kind" "$i" "refused: ${why:-answer.sh exit $rc}"; fi
  done
}
write_batches q
[ -n "$d_refused" ] || write_batches d

p_ok=()
if [ ${#pdocs[@]} -gt 0 ]; then
  wrote+=("${pdocs[@]}")
  run bash "$HERE/promote.sh" --no-publish "${pdocs[@]}" > "$T/out" 2> "$T/err"; rc=$?
  case $rc in
    0) for i in "${!pk[@]}"; do T_st[${pk[$i]}]=ok; p_ok+=("${pdocs[$i]}"); done ;;
    1) for i in "${!pk[@]}"; do
         run bash "$HERE/promote.sh" --no-publish "${pdocs[$i]}" > "$T/out" 2> "$T/err"; rc=$?
         if [ "$rc" -eq 0 ]; then T_st[${pk[$i]}]=ok; p_ok+=("${pdocs[$i]}")
         else why="$(sed -n '2s/^[^:]*: //p' "$T/out")"; T_st[${pk[$i]}]="refused: ${why:-promote.sh exit $rc}"; fi
       done ;;
    *) for k in "${pk[@]}"; do T_st[$k]="refused: promote.sh could not write the status line"; done ;;
  esac
fi

# One commit, one push
commit_paths=(); touched=(); d_docs=(); n_ans=0
for i in ${B_doc[@]+"${!B_doc[@]}"}; do
  [ "${B_ok[$i]}" = 1 ] && [ "${B_kind[$i]}" = d ] && d_docs+=("${B_doc[$i]}")
done
if [ ${#d_docs[@]} -gt 0 ] && ! lock_state; then
  restore "${d_docs[@]}"
  for i in "${!B_doc[@]}"; do [ "${B_kind[$i]}" != d ] || B_ok[$i]=0; done
  d_taken commit "a tick took the lock before the commit, so the ok rows were restored; retry them after it"
fi
for i in ${B_doc[@]+"${!B_doc[@]}"}; do
  [ "${B_ok[$i]}" = 1 ] || continue
  commit_paths+=("${B_doc[$i]}"); touched+=("${B_doc[$i]}"); n_ans=$((n_ans + $(grep -c . "$T/b.$i.tsv")))
done
commit_paths+=(${p_ok[@]+"${p_ok[@]}"})
push_failed=0; push_note=""
if [ ${#commit_paths[@]} -gt 0 ]; then
  bash "$HERE/tick-wanted.sh" touch --instance "$inst" --by reply >/dev/null 2>&1
  subj="docs: apply a Needs-you reply ($n_ans answers, ${#p_ok[@]} promotions)"
  tflag=(); [ ${#touched[@]} -eq 0 ] || tflag=(--touched "${touched[@]}")
  if run_in_root bash "$HERE/commit-as.sh" human "$subj" ${tflag[@]+"${tflag[@]}"} --stage -- "${commit_paths[@]}" > "$T/out" 2> "$T/err"; then
    committed=1
    bash "$HERE/push-commit.sh" "$root" 2> "$T/push.err"
    case $? in 0) ;; 3) push_note="push: none — no upstream" ;; *) push_failed=1 ;; esac
  else
    cat "$T/err"
    restore "${wrote[@]}"
    for k in "${!T_id[@]}"; do
      case "${T_verb[$k]}|${T_st[$k]}" in
        ok\|ok) [ -z "${T_doc[$k]}" ] || T_st[$k]=dref ;;
        ans\|ok*|done\|ok*|prom\|ok) T_st[$k]="refused: the commit failed, so nothing was recorded" ;;
      esac
    done
    [ -n "$d_refused" ] || d_refused="the commit failed, so nothing was recorded"
  fi
fi

# The result table
refused=0
emit() { printf '%s\t%s\t%s\n' "$1" "$2" "$3"; case "$3" in refused*) refused=1 ;; esac; }
[ -z "$d_mode" ] || echo "lock: $lock_path"
has_dref() { local k; for k in ${T_id[@]+"${!T_id[@]}"}; do [ "${T_item[$k]}" = "$1" ] && [ "${T_st[$k]}" = dref ] && return 0; done; return 1; }
d_done=0
for ii in "${!I_text[@]}"; do
  v="${I_verb[$ii]}"
  if [ "$d_done" = 0 ] && [ "$v" = ok ] && [ -n "$d_refused" ] && has_dref "$ii"; then
    d_done=1; names=""
    for j in "${!I_text[@]}"; do [ "${I_verb[$j]}" != ok ] || ! has_dref "$j" || names="${names:+$names }${I_text[$j]}"; done
    emit "$names" ok "refused: $d_refused"
  fi
  [ -z "${I_fixed[$ii]}" ] || emit "${I_text[$ii]}" "$v" "${I_fixed[$ii]}"
  okn=0; qn=0; gn=0
  for k in ${T_id[@]+"${!T_id[@]}"}; do
    [ "${T_item[$k]}" = "$ii" ] || continue
    st="${T_st[$k]}"; case "$st" in ""|pending*) st="refused: not written" ;; esac
    case "$st" in
      handed|none|dref) ;;
      gskip) gn=$((gn + 1)) ;;
      ok|queued) if [ "${I_kind[$ii]}" != range ]; then emit "${T_id[$k]}" "$v" "$st"
                 elif [ "$st" = ok ]; then okn=$((okn + 1)); else qn=$((qn + 1)); fi ;;
      *) emit "${T_id[$k]}" "$v" "$st" ;;
    esac
    [ -z "${T_extra[$k]}" ] || { printf '%s' "${T_extra[$k]}"; refused=1; }
  done
  [ "$okn" -eq 0 ] || emit "${I_text[$ii]}" "$v" "ok ($okn rows)"
  [ "$qn" -eq 0 ] || emit "${I_text[$ii]}" "$v" "queued ($qn rows)"
  [ "$gn" -eq 0 ] || emit "${I_text[$ii]}" "$v" "skipped: $gn gate-file review rows; each signs off by its own id"
done
fallback "$fb_ans"
[ -z "$push_note" ] || echo "$push_note"
if [ "$push_failed" = 1 ]; then cat "$T/push.err"; echo "push: failed"; exit 4; fi
[ ${#notowned[@]} -eq 0 ] && [ -z "$fb_ans" ] || exit 3
exit "$refused"
