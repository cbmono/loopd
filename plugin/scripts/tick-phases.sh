#!/usr/bin/env bash
# tick-phases.sh — ONE PM tick's own tokens split by phase: each assistant message takes the phase of the
# scripts, commands and files its calls name (PHASES); two or more split evenly, step files only is entry, a
# nearest row only takes the last single-phase message's, none is UNKNOWN. A message's cache write moves to the
# one before it, the first's to first_write=; <phase>.cost = tokens + cached / CACHE_READ_DIV. Children join their
# Agent call's phase by toolUseId; store = phases + first_write + children, transcript = phases + first_write.
# --window: an `idle` row with tokens 0 is an idle pass (`passes=`); `launcher` sums the /loopd:dispatch sessions; `skip`
# counts closes whose facts are all zero; `spend` is ticks.tsv tokens per window-day; `fingerprint` is moved-fingerprint
# spawns by key, `unknown` from before the key; `model` is per-model medians of full
# ticks.tsv rows. turns= is distinct message.id; <phase>.turns= weighs a message 1/n across its n phases, and
# turns_per_day= is a class's turns over the window's days.
#   tick-phases.sh <transcript> [--store-dir <dir>] [--no-split]
#   tick-phases.sh --window <from> <to> --bundle <root> [--projects-dir <dir>] [--store-dir <dir>] [--no-split]
# Every line carries format=FORMAT, so a pre-format window reads as format-less.
# Exit: 0 printed · 1 UNKNOWN (no jq, unreadable, no Tick id) · 3 usage. Reasoning: tick-oversight-cost/task-001.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3

# <phase or nearest> <script, command, agent:<type>, read:<file> or path:<glob>> [<argument it carries>] — keyed rows first, in order.
PHASES='
nearest          read:SCHEMA.md
nearest          path:projects/*/tasks/*.md
nearest          ledger-fold.sh   pull
nearest          resolve-autonomy.sh
nearest          validate-bundle.sh
nearest          role-signature.sh
nearest          sed
nearest          cat
nearest          ls
nearest          grep
nearest          git              show
nearest          git              log
entry            tick-lock.sh     acquire
entry            ledger-fold.sh   heal
entry            tick-delta.sh    check
entry            tick-delta.sh    digest
entry            tick-delta.sh    ledger-target
entry            tick-delta.sh    --idle
entry            web-queue.sh
entry            kb-sync.sh       pull
entry            fold-terminal-answers.sh
entry            decision-stamp.sh --self
entry            git              remote
entry            tick-idle.sh
entry            tick-begin.sh
refine           design-inputs.sh
refine           project-inputs.sh
refine           fold-answers.sh
refine           service-doc.sh
refine           yolo-default.sh
refine           concern-class.sh
refine           decision-stamp.sh --promotion
refine           question-sweep.sh
refine           kb-select.sh
refine           resolve-model.sh  plan-architect
refine           resolve-effort.sh plan-architect
refine           verified-facts.sh
refine           question-dedupe.sh
refine           well-specified.sh
refine           yolo-clean.sh
refine           yolo-promote-path.sh
refine           yolo-promote.sh
refine           refactor-backlog.sh plan-architect
refine           agent:plan-architect
refine           read:step-2-refine-drafts.md
refine           path:projects/*/project.md
refine           path:projects/*/design.md
dispatch-monitor agent-sessions.sh
dispatch-monitor check-dispatch.sh
dispatch-monitor dispatch-brief.sh
dispatch-monitor dispatchable-ready.sh
dispatch-monitor do-not-repeat.sh
dispatch-monitor task-owner.sh
dispatch-monitor owner-gate.sh
dispatch-monitor project-paused.sh
dispatch-monitor resolve-max-agents.sh
dispatch-monitor resource-gate.sh
dispatch-monitor spawn-preflight.sh
dispatch-monitor resolve-model.sh
dispatch-monitor resolve-effort.sh
dispatch-monitor kb-select.sh     --record
dispatch-monitor agent-usage.sh   dispatch
dispatch-monitor control.sh
dispatch-monitor pr-verdict-clearance.sh
dispatch-monitor qa-disagreement.sh
dispatch-monitor qa-dispatch.sh
dispatch-monitor rebase-pr.sh
dispatch-monitor stacked.sh
dispatch-monitor review-clearance.sh
dispatch-monitor review-next.sh   --record
dispatch-monitor resolve-threads.sh --audit
dispatch-monitor review-rounds.sh
dispatch-monitor resolve-reviewer.sh
dispatch-monitor slack-trigger.sh
dispatch-monitor required-checks.sh
dispatch-monitor merge-hold.sh
dispatch-monitor step4-hold.sh
dispatch-monitor merge-queue.sh
dispatch-monitor dependent-prs.sh
dispatch-monitor session-handoff.sh --owed
dispatch-monitor interrupted-round.sh
dispatch-monitor session-usage.sh
dispatch-monitor stall-counter.sh
dispatch-monitor park-session.sh
dispatch-monitor slice-bind.sh
dispatch-monitor worktree-create.sh
dispatch-monitor pr-state-check.sh
dispatch-monitor refactor-backlog.sh code-architect
dispatch-monitor claude           --bg
dispatch-monitor git              worktree
dispatch-monitor gh               pr
dispatch-monitor read:step-3-dispatch.md
dispatch-monitor read:step-4-advance.md
reflect          agent-usage.sh   total
reflect          kb-select.sh     --recorded
reflect          cite-check.sh
reflect          kb-usage.sh
reflect          prune-worktrees.sh
reflect          reclaim-worktree.sh
reflect          reflect-deploy.sh
reflect          criteria-close.sh
reflect          tick-wanted.sh   merged
reflect          session-sweep.sh
reflect          prune-state.sh
reflect          close-delay.sh
reflect          close-project-folder.sh
reflect          kb-stale.sh
reflect          kb-sweep-due.sh
reflect          papercuts.sh
reflect          agent:cataloguer
reflect          read:step-5-reflect-merges.md
reflect          read:step-6-close-projects.md
reflect          read:step-7-knowledge-base.md
render           tick-end.sh
render           tick-delta.sh    --close
render           tick-delta.sh    record
render           commit-as.sh
render           kb-sync.sh       commit
render           build-awaiting.sh
render           build-board.sh
render           write-snapshot.sh
render           watch-board.sh
render           metrics.sh
render           report-clearance.sh
render           merge-line.sh
render           tick-outcome.sh
render           resolve-config.sh --source
render           review-next.sh   --merge-row
render           tick-lock.sh     release
render           git              push
render           read:step-8-render.md
'
PHASE_NAMES="entry refine dispatch-monitor reflect render UNKNOWN"
CACHE_READ_DIV=10
FORMAT=2

usage() { sed -n '10,11p' "$0" >&2; exit 3; }
unknown() { printf 'tick-phases UNKNOWN%s\n' "${1:+ ($1)}"; exit 1; }

cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
store="$cfg/plugins/store"; pdir="$cfg/projects"
command -v jq >/dev/null 2>&1 || unknown "no jq"
TABLE="$(printf '%s\n' "$PHASES" | jq -Rnc '[inputs | [splits(" +")] | map(select(. != ""))
  | select(length >= 2) | {p: .[0], s: .[1], a: .[2]}
  | if (.s | startswith("path:")) then .re = ("(^|/)" + (.s[5:] | gsub("\\."; "\\.") | gsub("\\*"; "[^/]*")) + "$") else . end]')" || exit 3
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickphases.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/none"

# One file in, one object out: {tick, idle, versions, msgs: {id: {i, t, c, w, k: [tool ids], ag: {id: phase}, ph: [phases], r: rule, old}}}.
SCAN='
def words: [scan("(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\\\.|[^\\s\"\u0027\\\\])+") | gsub("[\"\u0027]"; "") | gsub("\\\\(?<c>.)"; "\(.c)")];
def unwrap: until(length == 0 or (.[0] | test("^(bash|sh|zsh|env|exec|command|nohup|time)$") | not);
  .[1:] | until(length == 0 or (.[0] | startswith("-") | not); .[1:]));
def calls: [gsub("<<-?[ \t]*[\"\u0027]?(?<t>[A-Za-z_]+)[\"\u0027]?(?<r>[^\n]*)\n[\\s\\S]*?\n[ \t]*\\k<t>(?=\n|$)"; "\(.r)")
  | gsub("\\\\\n"; " ") | splits("[;&|\n()`]+") | words | map(select(test("^[A-Za-z_]+=") | not)) | unwrap
  | select(length > 0) | {s: (.[0] | sub(".*/"; "")), a: .[1:]}];
def phase($c): [$table[] | . as $r | select($r.s == $c.s and ($r.a == null or ($c.a | index($r.a)) != null))]
  | (map(select(.a != null)) + map(select(.a == null))) | .[0].p;
def file($f; $rd): ($f | tostring) as $f
  | ([$table[] | select(.re != null) | . as $r | select($f | test($r.re)) | .p][0]) as $pp
  | if $pp != null then {p: $pp, o: false, s: false}
    else phase({s: ("read:" + ($f | sub(".*/"; ""))), a: []}) as $rp | {p: $rp, o: ($rd and $rp != "nearest"), s: ($rd and $rp != "nearest")} end;
def tool_phases: if .name == "Bash" then (.input.command // "" | tostring | calls
    | map({p: phase(.), o: true, s: false}, (.a[] | file(.; true))))
  elif .name == "Read" then [file(.input.file_path // ""; true)]
  elif .name == "Edit" or .name == "Write" then [file(.input.file_path // ""; false)]
  elif .name == "Agent" or .name == "Task" then [{p: phase({s: ("agent:" + (.input.subagent_type // "" | tostring | sub("^[^:]*:"; ""))), a: []}), o: true, s: false}]
  else [] end;
def usage_of: (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.output_tokens // 0);
reduce (inputs | fromjson? | select(type == "object")) as $l
  ({tick: null, seen_user: false, idle: false, versions: [], msgs: {}};
   (if $l.type == "user" and (.seen_user | not) then
      .seen_user = true
      | .tick = ([$l.message.content | if type == "string" then . elif type == "array" then (.[] | .text? // empty) else empty end
                 | capture("Tick id: `(?<id>tick-[^`]+)`").id] | .[0])
    else . end)
   | if $l.type == "assistant" and ($l.message.id | type) == "string" then
       $l.message.id as $m
       | (if .msgs[$m] == null then .msgs[$m].i = (.msgs | length) else . end)
       | (if ($l.message.usage | type) == "object" then
            .msgs[$m].t = ($l.message.usage | usage_of) | .msgs[$m].c = ($l.message.usage.cache_read_input_tokens // 0)
            | .msgs[$m].w = ($l.message.usage.cache_creation_input_tokens // 0)
          else . end)
       | reduce ($l.message.content[]? | select(.type == "tool_use")) as $b (.;
           .msgs[$m].k += [$b.id] | .msgs[$m].q += ($b | tool_phases)
           | (if $b.name == "Agent" or $b.name == "Task" then .msgs[$m].ag[$b.id] = ($b | tool_phases[0].p) else . end)
           | if $b.name == "Bash" then
               ($b.input.command // "" | tostring) as $cmd
               | .versions += [$cmd | scan("/([0-9]+\\.[0-9]+\\.[0-9]+[^/ ]*)/scripts/")[0]]
               | .tick as $tk | .idle = (.idle or ([$cmd | calls[]
                   | select(.s == "tick-delta.sh" and (.a | index("record")) and (.a | index("--idle")) and (.a | index($tk)))] | length > 0))
             else . end)
     else . end)
  | .versions |= unique
  | .msgs |= with_entries(.value |= {i: (.i // 0), t: (.t // 0), c: (.c // 0), w: (.w // 0), k: (.k // []), ag: (.ag // {}),
      q: ((.q // []) | map(select(.p != null)))})
  | reduce (.msgs | to_entries | sort_by(.value.i)[]) as $e (.last = null;
      ($e.value.q | map(select(.p != "nearest"))) as $q | ($q | map(.p) | unique) as $P
      | ($q | map(select(.o) | .p) | unique) as $O
      | (if ($P | length) == 1 then {ph: $P, r: (if $O == $P then null else "path" end)}
         elif ($P | length) > 1 and all($q[]; .s) then {ph: ["entry"], r: "entry"}
         elif ($P | length) > 1 then {ph: (if $split then $P else [] end), r: "split"}
         elif .last != null and any($e.value.q[]; .p == "nearest") then {ph: [.last], r: "nearest"}
         else {ph: [], r: null} end) as $res
      | .msgs[$e.key] += $res + {old: (if ($O | length) == 1 then $O[0] else "UNKNOWN" end)} | del(.msgs[$e.key].q)
      | if ($res.ph | length) == 1 then .last = $res.ph[0] else . end)
  | del(.last, .seen_user)
'

scan() { jq -Rn --argjson table "$TABLE" --argjson split "$split" "$SCAN" "$1" 2>/dev/null; }

# <transcript> -> one key=value line for that tick, or exit 1
one() {
  local t="$1" sid dir f a meta row line pd src
  [ -r "$t" ] || unknown "cannot read $t"
  sid="$(basename "$t" .jsonl)"; dir="${t%.jsonl}"; pd="$(dirname "$(dirname "$t")")"
  scan "$t" > "$TMP/parent.json" || unknown "unparseable transcript"
  jq -e '.tick != null' "$TMP/parent.json" >/dev/null || unknown "no Tick id in the first user message"
  : > "$TMP/kids.jsonl"
  shopt -s nullglob
  for f in "$dir"/subagents/agent-*.jsonl; do
    a="$(basename "$f" .jsonl)"; meta="${f%.jsonl}.meta.json"
    jq -c --arg a "$a" --slurpfile s <(scan "$f" || echo null) \
      '{a: $a, id: (.toolUseId // null), fin: (.finished == true), s: $s[0]}' "$meta" 2>/dev/null \
      || jq -nc --arg a "$a" '{a: $a, id: null, fin: false, s: null}'
  done >> "$TMP/kids.jsonl"
  row="$(bash "$HERE/session-usage.sh" "$sid" --store-dir "$store" --projects-dir "$pd" 2>/dev/null \
    | sed -n 's/^usage tokens=\([0-9]*\) .*/\1/p')"
  if [ -z "$row" ]; then src=none; row=UNKNOWN
  elif bash "$HERE/session-usage.sh" "$sid" --store-dir "$store" --projects-dir "$TMP/none" >/dev/null 2>&1; then src=store
  else src=transcript; fi
  line="$(jq -rn --slurpfile p "$TMP/parent.json" --slurpfile k "$TMP/kids.jsonl" \
    --arg sid "$sid" --arg src "$src" --arg row "$row" --arg names "$PHASE_NAMES" \
    --argjson div "$CACHE_READ_DIV" --arg fmt "$FORMAT" '
    $p[0] as $p | ($names | split(" ")) as $names
    | def share($x; $n; $i): ($x - $x % $n) / $n + (if $i == 0 then $x % $n else 0 end);
      def own($m; $t): ($m.ph | sort_by(. as $x | $names | index($x))) as $P | ($P | length) as $n
        | if $n == 0 then [{ph: "UNKNOWN", t: $t, c: $m.c}]
          else [range($n) as $i | {ph: $P[$i], t: share($t; $n; $i), c: share($m.c; $n; $i)}] end;
    ([$p.msgs[] | . as $m | (if ($m.ph | length) == 1 then $m.ph[0] else "UNKNOWN" end) as $mp
       | $m.k[] | {key: ., value: {n: ($m.ag[.] // $mp), o: $m.old}}] | from_entries) as $where
    | ([$k[] | select(.s != null) | .a as $a | .s.msgs[].k[] | {key: ., value: $a}] | from_entries) as $inkid
    | def top($a; $n): ([$k[] | select(.a == $a)][0]) as $c
        | if $c == null or $n > 8 then null elif ($where[$c.id // ""]) != null then $c.a
          else ($inkid[$c.id // ""]) as $up | if $up == null then null else top($up; $n + 1) end end;
      def total($c): [($c.s.msgs // {}) | to_entries[] | select($p.msgs[.key] == null) | .value.t] | add // 0;
    ([$k[] | {a, ok: (.fin and .s != null), top: top(.a; 0), n: total(.)}]) as $kids
    | ($kids | map(select(.ok and .top != null))) as $found
    | ([$found[] | .top as $t | $where[[$k[] | select(.a == $t)][0].id] as $w | {ph: $w.n, o: $w.o, n}]) as $byph
    | ($p.msgs | to_entries | sort_by(.value.i) | map(.value)) as $seq
    | ($seq[0].w // 0) as $first
    | ([$seq[] | (.ph | length) as $n | if $n == 0 then {ph: "UNKNOWN", w: 1} else .ph[] | {ph: ., w: (1 / $n)} end]) as $tw
    | ([range($seq | length) as $j | $seq[$j] as $m | own($m; $m.t - $m.w + ($seq[$j + 1].w // 0))[]]) as $ms
    | ([$seq[] | own(.; .t)[] | select(.ph == "UNKNOWN") | .t] | add // 0) as $unshifted
    | ([$p.msgs[] | select(.old == "UNKNOWN" and (.ph | length) > 0)]) as $mv
    | ($names | map(. as $n | {key: $n, value: {
        t: ([$ms[] | select(.ph == $n) | .t] | add // 0),
        c: ([$ms[] | select(.ph == $n) | .c] | add // 0),
        ch: ([$byph[] | select(.ph == $n) | .n] | add // 0)}}) | from_entries) as $ph
    | ([$ph[] | .t] | add) as $own | ([$ph[] | .ch] | add) as $kidt
    | (if $src == "store" then $own + $first + $kidt else $own + $first end) as $sum
    | "tick=\($p.tick) session=\($sid) idle=\(if $p.idle then 1 else 0 end) turns=\($seq | length) version=\($p.versions | if length == 0 then "-" else join("+") end) "
      + ([$names[] as $n | "\($n).tokens=\($ph[$n].t) \($n).cached=\($ph[$n].c) \($n).cost=\($ph[$n].t + ($ph[$n].c - $ph[$n].c % $div) / $div) \($n).children=\($ph[$n].ch) \($n).turns=\([$tw[] | select(.ph == $n) | .w] | add // 0 | . * 100 | round / 100)"] | join(" "))
      + ([("path", "nearest", "split", "entry") as $r | " moved.\($r)=\([$mv[] | select(.r == $r) | .t] | add // 0)"] | join(""))
      + " moved.write=\($unshifted - $ph.UNKNOWN.t) first_write=\($first)"
      + " moved.agent=\([$byph[] | select(.o == "UNKNOWN" and .ph != "UNKNOWN") | .n] | add // 0)"
      + " children=\($found | length) children_unfound=\(($kids | length) - ($found | length))"
      + " source=\($src) row=\($row) sum=\($sum) reconcile=\(if $row == "UNKNOWN" then "UNKNOWN" elif ($row | tonumber) == $sum then "ok" else "mismatch" end) format=\($fmt)"
  ')" || unknown "cannot combine $t"
  printf '%s\n' "$line"
}

split=true; args=()
for x in "$@"; do if [ "$x" = --no-split ]; then split=false; else args+=("$x"); fi; done
set -- ${args[@]+"${args[@]}"}

if [ "${1:-}" != "--window" ]; then
  t="${1:-}"; [ -n "$t" ] || usage; shift
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in --store-dir) store="$2" ;; *) usage ;; esac; shift 2
  done
  one "$t"; exit 0
fi

[ $# -ge 3 ] || usage
from="$2"; to="$3"; shift 3; bundle=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --bundle) bundle="$2" ;;
    --projects-dir) pdir="$2" ;;
    --store-dir) store="$2" ;;
    *) usage ;;
  esac
  shift 2
done
ts_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}(:[0-9]{2})?Z)?$'
[[ $from =~ $ts_re && $to =~ $ts_re ]] || usage
[[ $from =~ T[0-9]{2}:[0-9]{2}Z$ ]] && from="${from%Z}:00Z"
[[ $to =~ T[0-9]{2}:[0-9]{2}Z$ ]] && to="${to%Z}:00Z"
[ -n "$bundle" ] && [ -d "$bundle" ] || usage
rows="$bundle/$AB_TICK_COST/ticks.tsv"
if [ -e "$rows" ]; then [ -r "$rows" ] || unknown "cannot read $rows"; fi

awk -F'\t' -v a="$from" -v b="$to" 'NF >= 5 && $1 ~ /^tick-/ && $5 >= a && $5 < b && !s[$1]++ { print $1, ($7 == "idle" && $2 == "0" ? "pass" : "") }' \
  "$rows" 2>/dev/null > "$TMP/ticks"
find -H "$pdir" -mindepth 2 -maxdepth 2 -name '*.jsonl' -type f -print0 2>/dev/null \
  | xargs -0 awk 'FNR == 1 { done = 0 }
      !done && /"type"[[:space:]]*:[[:space:]]*"user"/ { done = 1
        if (match($0, /Tick id: `tick-[^`]+`/)) print substr($0, RSTART + 10, RLENGTH - 11) "\t" FILENAME
        nextfile }' > "$TMP/index" 2>/dev/null

: > "$TMP/lines"; covered=0; missed=0
while read -r id kind; do
  [ "$kind" != pass ] || { echo "idle=1 source=pass" >> "$TMP/lines"; covered=$((covered + 1)); continue; }
  hits="$(awk -F'\t' -v id="$id" '$1 == id { print $2 }' "$TMP/index")"
  if [ "$(printf '%s' "$hits" | grep -c .)" -eq 1 ] && l="$(one "$hits")"; then
    printf '%s\n' "$l" >> "$TMP/lines"; covered=$((covered + 1))
  else missed=$((missed + 1)); fi
done < "$TMP/ticks"

days="$(jq -rn --arg a "$from" --arg z "$to" 'def d: if length == 10 then . + "T00:00:00Z" else . end | fromdateiso8601; (($z | d) - ($a | d)) / 86400' 2>/dev/null)" || days=0
awk -v from="$from" -v to="$to" -v cov="$covered" -v miss="$missed" -v names="$PHASE_NAMES" -v fmt="$FORMAT" -v days="${days:-0}" '
  { delete kv; for (i = 1; i <= NF; i++) { j = index($i, "="); kv[substr($i, 1, j - 1)] = substr($i, j + 1) }
    c = kv["idle"] == 1 ? "idle" : "full"; n[c]++; if (kv["source"] != "pass") ver[kv["version"]]++
    for (k in kv) if (k ~ /\.(tokens|cached|cost|children)$/ || k ~ /^moved\./ || k == "children" || k == "children_unfound" || k == "first_write") s[c, k] += kv[k]
    if ("turns" in kv) { s[c, "turns"] += kv["turns"]; nt[c]++ }
    for (k in kv) if (k ~ /\.turns$/) s[c, k] += kv[k]
    src[c, kv["source"]]++; if (kv["reconcile"] == "mismatch") mis[c]++ }
  END {
    v = ""; for (x in ver) v = v (v == "" ? "" : ",") x ":" ver[x]
    printf "window from=%s to=%s ticks=%d covered=%d not_covered=%d versions=%s format=%s\n", from, to, cov + miss, cov, miss, (v == "" ? "-" : v), fmt
    np = split(names, P, " ")
    for (ci = 1; ci <= 2; ci++) { c = ci == 1 ? "full" : "idle"; t = n[c] + 0; out = c " ticks=" t
      tc = 0; for (p = 1; p <= np; p++) { tc += s[c, P[p] ".cost"]; for (f = 1; f <= 4; f++) { m = f == 1 ? "tokens" : f == 2 ? "cached" : f == 3 ? "cost" : "children"; k = P[p] "." m
        out = out " " k "=" s[c, k] + 0 " " k "_mean=" (t ? int(s[c, k] / t + 0.5) : "-") } }
      out = out " turns=" s[c, "turns"] + 0 " turns_mean=" (nt[c] ? sprintf("%.1f", s[c, "turns"] / nt[c]) : "-") " turns_per_day=" (days > 0 ? sprintf("%.1f", s[c, "turns"] / days) : "-")
      for (p = 1; p <= np; p++) out = out " " P[p] ".turns_mean=" (nt[c] ? sprintf("%.1f", s[c, P[p] ".turns"] / nt[c]) : "-")
      out = out " unknown_share=" (tc ? sprintf("%.1f", 100 * s[c, "UNKNOWN.cost"] / tc) : "-") " first_write=" s[c, "first_write"] + 0
      nm = split("path nearest split entry write agent", M, " "); for (i = 1; i <= nm; i++) out = out " moved." M[i] "=" s[c, "moved." M[i]] + 0
      printf "%s children=%d children_unfound=%d store=%d transcript=%d none=%d mismatch=%d passes=%d format=%s\n", out,
        s[c, "children"], s[c, "children_unfound"], src[c, "store"], src[c, "transcript"], src[c, "none"], mis[c], src[c, "pass"], fmt }
  }' "$TMP/lines"

lb="$(cd -P "$bundle" && pwd -P)"
find -H "$pdir" -mindepth 2 -maxdepth 2 -name '*.jsonl' -type f -print0 2>/dev/null \
  | xargs -0 grep -l -F '/loopd:dispatch' 2>/dev/null | grep -vxF -f <(cut -f2 "$TMP/index") > "$TMP/cands"
while IFS= read -r f; do
  jq -Rn --arg b "$lb" --arg a "$from" --arg z "$to" '[inputs | fromjson? | select(type == "object")] as $l
    | select(any($l[]; .type == "user" and .cwd == $b and (.message.content | type) == "string"
        and (.message.content | test("<command-name>/loopd:dispatch</command-name>|^/loopd:dispatch( |$)"))))
    | [$l[] | select(.type == "assistant" and (.message.id | type) == "string" and (.message.usage | type) == "object")
        | {id: .message.id, ts: (.timestamp // "" | tostring | sub("\\.[0-9]+Z$"; "Z")), u: .message.usage}]
    | group_by(.id) | map(.[-1] | select(.ts >= $a and .ts < $z)) | select(length > 0)
    | {t: (map(.u | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.output_tokens // 0)) | add),
       c: (map(.u.cache_read_input_tokens // 0) | add)}' "$f" 2>/dev/null
done < "$TMP/cands" | jq -rs --argjson div "$CACHE_READ_DIV" --arg fmt "$FORMAT" '(map(.t) | add // 0) as $t | (map(.c) | add // 0) as $c
  | "launcher sessions=\(length) tokens=\($t) cached=\($c) cost=\($t + ($c - $c % $div) / $div) format=\($fmt)"'

# The skip baseline: full ticks whose close facts are all numeric, and how many of those are all zero.
cat "$bundle/$AB_LEDGER_DIR"/*.md "$bundle/$AB_LEDGER" 2>/dev/null | awk -v a="$from" -v b="$to" -v fmt="$FORMAT" '
  /^\* TICK [^ ]+ by .* close: .* · facts: / && $3 >= a && $3 < b {
    f = $0; sub(/.* · facts: /, "", f); sub(/ · usage .*/, "", f); num = 1; zero = 1; k = 0
    for (i = split(f, w, " "); i >= 1; i--) if (index(w[i], "=")) { k++; v = substr(w[i], index(w[i], "=") + 1)
      if (v !~ /^[0-9]+$/) num = 0; else if (v + 0) zero = 0 }
    if (k && num) { n++; z += zero } }
  END { printf "skip full_facts=%d all_zero=%d format=%s\n", n, z, fmt }'

# Spend: ticks.tsv tokens (column 2) of the window's rows, per window-day of (to - from).
days="$(jq -rn --arg a "$from" --arg b "$to" 'def e: if test("T") then . else . + "T00:00:00Z" end | fromdateiso8601;
  ($b | e) - ($a | e) | . / 86400')"
awk -F'\t' -v a="$from" -v b="$to" -v d="$days" -v fmt="$FORMAT" 'NF >= 5 && $1 ~ /^tick-/ && $5 >= a && $5 < b && !s[$1]++ {
    n++; if ($2 ~ /^[0-9]+$/) t += $2; else u++ }
  END { printf "spend rows=%d tokens=%.0f unknown=%d days=%.4f tokens_per_day=%s format=%s\n", n, t, u, d,
    (d > 0 ? sprintf("%.0f", t / d) : "-"), fmt }' "$rows" 2>/dev/null

# Fingerprint spawns: ticks.tsv column 8 by its moved key, `unknown` before the key.
awk -F'\t' -v a="$from" -v b="$to" -v fmt="$FORMAT" 'NF >= 8 && $1 ~ /^tick-/ && $5 >= a && $5 < b && !s[$1]++ && $8 ~ /DELTA: the fingerprint moved —/ {
    k = $8; sub(/.*DELTA: the fingerprint moved —/, "", k); sub(/ · .*/, "", k); gsub(/ /, "", k); if (k == "") k = "unknown"
    n[k]++; if ($2 ~ /^[0-9]+$/) t[k] += $2 }
  END { if (!("unknown" in n)) n["unknown"] = 0
    for (k in n) printf "fingerprint key=%s spawns=%d tokens=%.0f format=%s\n", k, n[k], t[k], fmt }' "$rows" 2>/dev/null | sort

# Per model: median ticks.tsv tokens (column 2) and tool calls (column 3) of full rows; the model is the
# transcript first assistant turn's, `unknown` without exactly one transcript.
awk -F'\t' -v a="$from" -v b="$to" '$1 ~ /^tick-/ && $5 >= a && $5 < b && $7 == "full" && $2 ~ /^[0-9]+$/ && !s[$1]++ { print $1, $2, $3 }' \
  "$rows" 2>/dev/null | while read -r id tok tools; do
    hits="$(awk -F'\t' -v id="$id" '$1 == id { print $2 }' "$TMP/index")"; m=unknown
    if [ "$(printf '%s' "$hits" | grep -c .)" -eq 1 ]; then
      m="$(grep -m1 '"type":"assistant"' "$hits" 2>/dev/null | sed -n 's/.*"model":"\([A-Za-z0-9._-]*\)".*/\1/p')"; m="${m:-unknown}"
    fi
    printf '%s %s %s\n' "$m" "$tok" "$tools"
  done | sort -k1,1 | awk -v fmt="$FORMAT" '
    function med(x, n,   i, j, t) { for (i = 2; i <= n; i++) { t = x[i]; for (j = i - 1; j >= 1 && x[j] > t; j--) x[j + 1] = x[j]; x[j + 1] = t }
      return n % 2 ? x[(n + 1) / 2] : int((x[n / 2] + x[n / 2 + 1]) / 2 + 0.5) }
    function out() { if (n) printf "model %s full=%d tokens_median=%d tools_median=%d format=%s\n", m, n, med(T, n), med(C, n), fmt }
    $1 != m { out(); m = $1; n = 0; delete T; delete C }
    { n++; T[n] = $2; C[n] = ($3 ~ /^[0-9]+$/ ? $3 : 0) }
    END { out() }'
