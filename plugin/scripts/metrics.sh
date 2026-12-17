#!/usr/bin/env bash
# metrics.sh — derive .loopd/METRICS.json from records the bundle already keeps: the tick
# ledger, task docs (a closed project's from git, lib/closed-tasks.sh), .loopd/citations/, the usage store, tick-reap.sh's AB_TICK_COST and the
# PRs task docs name, read through gh into AB_PR_CACHE (frozen once merged or closed, at most
# METRICS_GH_MAX_PRS reads a run, 20 when unset; 0 reads none and marks a due PR's figures
# stale). Usage: metrics.sh <bundle-root>; `--window <from> <to> <bundle-root>` prints tokens per merged PR for tasks
# reflected in [from, to) from METRICS.json and writes nothing (docs/metrics.md). Written only where SNAPSHOT.json exists and `board`
# is not false; a failed gh read keeps the previous gh figures, marked stale. Atomic. One run a
# root: a mkdir lock in AB_METRICS_RUN, waited on METRICS_LOCK_WAIT seconds (30 when unset),
# taken over after 10 min. METRICS_NOW pins generated_at. Schema: docs/metrics.md.
# Exit: 0 written or switched off · 2 cannot compute (jq missing, unreadable input, lock held) · 3 usage.
# Reasoning: loopd-usage-metrics/task-001, task-004.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-ledger.sh" || exit 2
. "$HERE/lib/closed-tasks.sh" || exit 2

die() { echo "metrics: $2" >&2; exit "$1"; }
if [ "${1:-}" = --window ]; then
  [ "$#" -eq 4 ] || die 3 "usage: metrics.sh --window <from> <to> <bundle-root>"
  ts_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}(:[0-9]{2})?Z)?$'
  [[ $2 =~ $ts_re && $3 =~ $ts_re ]] || die 3 "usage: metrics.sh --window <from> <to> <bundle-root> (dates as YYYY-MM-DD[THH:MM[:SS]Z])"
  [ -f "$4/instance.config.json" ] && [ -d "$4/$AB_DIR" ] || die 3 "not a bundle root: $4"
  command -v jq >/dev/null 2>&1 || die 2 "jq not found"
  jq -er --arg a "$2" --arg b "$3" '
    def s: if test("T[0-9]{2}:[0-9]{2}Z$") then sub("Z$"; ":00Z") else . end;
    def pp($t; $p): if $p == 0 then "-" else $t / $p | round end;
    ($a | s) as $a | ($b | s) as $b
    | [.tasks // {} | .[] | select(.reflected != null and .reflected >= $a and .reflected < $b)] as $r
    | ($r | map(select(.tokens_from == "total"))) as $t
    | def line: (map(.tokens) | add // 0) as $tok | (map(.merged_prs) | add // 0) as $p
        | "tasks=\(length) merged_prs=\($p) tokens=\($tok) tokens_per_merged_pr=\(pp($tok; $p)) fix_rounds=\(map(.fix_rounds // 0) | add // 0)";
    "window from=\($a) to=\($b) reflected=\($r | length) unmeasured=\(($r | length) - ($t | length)) \($t | line) generated_at=\(.generated_at)",
    ($t | group_by(.project) | sort_by(-(map(.tokens) | add)) | .[] | "project \(.[0].project) \(line)")' "$4/$AB_METRICS" \
    || die 2 "cannot read $AB_METRICS — run metrics.sh <bundle-root> first"
  exit 0
fi
[ "$#" -eq 1 ] || die 3 "usage: metrics.sh <bundle-root>"
root="$1"
[ -f "$root/instance.config.json" ] && [ -d "$root/$AB_DIR" ] || die 3 "not a bundle root: $root"
[ -f "$root/$AB_SNAPSHOT" ] || exit 0
command -v jq >/dev/null 2>&1 || die 2 "jq not found — METRICS.json not written, previous file kept"
board="$(jq -r '.board == false' "$root/instance.config.json" 2>/dev/null)" \
  || die 2 "cannot parse instance.config.json — METRICS.json not written, previous file kept"
[ "$board" = true ] && exit 0

now="${METRICS_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
out="$root/$AB_METRICS"
work="$(mktemp -d "${TMPDIR:-/tmp}/metrics.XXXXXX")" || die 2 "mktemp failed"
trap 'rm -rf "$work"' EXIT
run="$root/$AB_METRICS_RUN"; lock="$run/lock"; waited=0
[ ! -L "$run" ] && mkdir -p "$run" && { [ -e "$run/.gitignore" ] || printf '*\n' > "$run/.gitignore"; } \
  || die 2 "cannot write $AB_METRICS_RUN (a symlink is refused) — METRICS.json not written, previous file kept"
until mkdir "$lock" 2>/dev/null; do
  [ -z "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ] || { rmdir "$lock" 2>/dev/null && continue; }
  [ "$waited" -lt "${METRICS_LOCK_WAIT:-30}" ] \
    || die 2 "another run holds $AB_METRICS_RUN/lock — METRICS.json not written, previous file kept"
  sleep 1; waited=$((waited + 1))
done
trap 'rm -rf "$work"; rmdir "$lock" 2>/dev/null' EXIT
rec="$work/rec.ndjson"
shopt -s nullglob
export LC_ALL=C
SCHEMA=8

AWK_LIB='
function san(s) { gsub(/[^A-Za-z0-9._\/:@+-]/, "_", s); return s }
function q(s) { return s == "" ? "null" : "\"" san(s) "\"" }
function nz(s) { return s == "" ? "null" : s + 0 }
function val(s, k,   r) {
  if (match(s, " " k "=[0-9]+")) { r = substr(s, RSTART, RLENGTH); sub(/^ [a-z]+=/, "", r); return r }
  return ""
}
function measured(s) { return val(s, "tokens") != "" && val(s, "tools") != "" && val(s, "ms") != "" }
'

DEP_RULE="$(cat "$HERE/lib/dep-resolve.awk" "$HERE/lib/dep-list.awk")" || die 2 "cannot read lib/dep-resolve.awk or lib/dep-list.awk"

hist="$work/closed"
history="$(closed_tasks "$root" "$hist")" || die 2 "cannot copy closed projects' task docs from git history"
printf '{"k":"hist","state":"%s"}\n' "$history" > "$rec"
bash "$HERE/agent-usage.sh" series --instance "$root" --closed-dir "$hist" > "$work/series.txt" \
  || die 2 "agent-usage.sh series failed — METRICS.json not written, previous file kept"
awk "$AWK_LIB"'
  / · ticks / {
    split($0, p, " · "); m = p[1]
    t = p[2]; sub(/^ticks /, "", t); tn = t + 0; sub(/^[0-9]+ \(/, "", t); tm = t + 0
    d = p[3]; sub(/^dispatches /, "", d); dn = d + 0; sub(/^[0-9]+ \(/, "", d); dm = d + 0
    printf "{\"k\":\"s\",\"month\":%s,\"ticks\":%d,\"ticks_measured\":%d,\"tick_tokens\":%s,\"dispatches\":%d,\"dispatches_measured\":%d,\"dispatch_tokens\":%s}\n",
      q(m), tn, tm, nz(val(" " p[2], "tokens")), dn, dm, nz(val(" " p[3], "tokens"))
  }' "$work/series.txt" >> "$rec" || die 2 "cannot read the series"

ledger="$(tick_ledger_files "$root" --all)" && [ -n "$ledger" ] \
  || die 2 "cannot read the tick ledger ($AB_LEDGER, $AB_LEDGER_DIR/)"
for d in "$root"/projects/*/ "$hist"/*/; do d="${d%/}"; printf '%s\n' "${d##*/}"; done > "$work/known"
tick_ledger_read "$root" --all | awk -v known="$work/known" "$AWK_LIB"'
  function slugof(s,   t, b, w, p, f, lead) {
    if (match(s, /`[^`]+`/)) { t = substr(s, RSTART + 1, RLENGTH - 2); if (t ~ SLUG) { b = t; lead = RSTART == 1 } }
    if (match(s, /\/projects\/[^\/ ]+\//)) { t = substr(s, RSTART + 10, RLENGTH - 11); if (t ~ SLUG) w = t }
    if (match(s, /\([^()]*\)[[:space:]]*$/)) { t = substr(s, RSTART + 1); sub(/\)[[:space:]]*$/, "", t); if (t ~ SLUG) p = t }
    f = s; sub(/[[:space:]].*/, "", f); sub(/[,;:]+$/, "", f); if (f !~ SLUG) f = ""
    if (lead && (b in kn)) return b; if (w != "" && (w in kn)) return w
    if (p != "" && (p in kn)) return p; if (f != "" && (f in kn)) return f
    if (b != "" && (b in kn)) return b
    return lead ? b : (f != "" ? f : (w != "" ? w : p))
  }
  BEGIN { SLUG = "^[A-Za-z0-9][A-Za-z0-9._-]*$"; while ((getline l < known) > 0) kn[l] = 1 }
  /^\* TICK [0-9][0-9][0-9][0-9]-[0-9][0-9]-/ {
    o = index($0, " open: "); c = index($0, " close: ")
    if (o > 0 && (c == 0 || c > o)) {
      id = substr($0, o + 7); sub(/[ ].*/, "", id)
      if (id ~ /^tick-/) printf "{\"k\":\"open\",\"id\":%s,\"login\":%s}\n", q(id), q($5)
      next
    }
    rest = $0; sub(/^\* TICK [^ ]+ /, "", rest); sub(/^by [^ ]+ /, "", rest)
    idle = (rest ~ /^idle/) ? "true" : "false"
    id = (idle == "true" && $NF ~ /^tick-[0-9A-Za-z-]+$/) ? $NF : ""
    if (idle == "true" && match($0, /\(tick-delta\) · tick-[0-9A-Za-z-]+/)) { t = substr($0, RSTART, RLENGTH); sub(/.* /, "", t); printf "{\"k\":\"lid\",\"id\":%s}\n", q(t) }
    printf "{\"k\":\"tick\",\"month\":%s,\"idle\":%s,\"tokens\":%s,\"id\":%s,\"login\":%s}\n", q(substr($3, 1, 7)), idle,
      measured($0) ? val($0, "tokens") : "null", q(id), q($5)
    s = $0
    while (match(s, /merged [A-Za-z0-9._\/-]+#[0-9]+ under yolo/)) {
      m = substr(s, RSTART + 7, RLENGTH - 18); split(m, mm, "#"); ow = ""
      ns = split(mm[1], seg2, "/"); if (ns >= 2) { ow = seg2[ns - 1]; mm[1] = seg2[ns] }
      printf "{\"k\":\"ym\",\"owner\":%s,\"repo\":%s,\"n\":%d}\n", q(ow), q(mm[1]), mm[2]; s = substr(s, RSTART + RLENGTH)
    }
    next
  }
  /^## [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] .* Project (added|closed|re-closed): / {
    ev = ($0 ~ /Project added: /) ? "added" : "closed"
    s = $0; sub(/.* Project (added|closed|re-closed): /, "", s)
    printf "{\"k\":\"proj\",\"slug\":%s,\"event\":\"%s\",\"date\":%s}\n", q(slugof(s)), ev, q($2)
  }' >> "$rec" || die 2 "cannot read the tick ledger ($AB_LEDGER, $AB_LEDGER_DIR/)"

tasks=("$root"/projects/*/tasks/*.md "$hist"/*/tasks/*.md)
if [ "${#tasks[@]}" -gt 0 ]; then
  awk -v hist="$hist/" "$AWK_LIB$DEP_RULE"'
    function bundlepath(f,   n, seg) { n = split(f, seg, "/"); return "/projects/" seg[n - 2] "/tasks/" seg[n] }
    function dl_add(v) { deps = deps "\t" v }
    function urls(s) {
      while (match(s, /https?:\/\/[^ ",\]]+\/pull\/[0-9]+/)) { prf[++npf] = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH) }
    }
    function flush(   i, prs, pf) {
      if (key == "") return
      if (deps != "") { depsof[key] = deps; slugof[key] = proj }
      prs = ""; for (i = 1; i <= npr; i++) prs = prs (i > 1 ? "," : "") q(pr[i])
      pf = ""; for (i = 1; i <= npf; i++) pf = pf (i > 1 ? "," : "") q(prf[i])
      printf "{\"k\":\"t\",\"closed\":%s,\"key\":%s,\"project\":%s,\"status\":%s,\"created\":%s,\"promoted\":%s,\"first_dispatch\":%s,\"total_at\":%s,\"dispatches\":%d,\"dispatches_measured\":%d,\"dispatch_tokens\":%s,\"working_ms\":%s,\"rounds\":%s,\"total_tokens\":%s,\"prs\":[%s],\"pr_field\":[%s],\"stall_count\":%d,\"open_questions\":%d,\"late_concern\":%s}\n",
        (index(file, hist) == 1 ? "true" : "false"), q(key), q(proj), q(status), q(created), q(promoted), q(fd), q(tat), nd, ndm,
        (ndm > 0 ? dtok : "null"), ((nd > 0 && ndm == nd) ? dms : "null"),
        nz(rounds), nz(ttok), prs, pf, stall, oq, ((fd != "" && (oqa || (aqa != "" && aqa > fd))) ? "true" : "false")
    }
    BEGIN { for (i = 1; i < ARGC; i++) known[bundlepath(ARGV[i])] = 1 }
    FNR == 1 {
      flush(); file = FILENAME; deps = ""; dl_state = 0
      n = split(FILENAME, seg, "/"); key = seg[n - 2] "/" seg[n]; sub(/\.md$/, "", key); proj = seg[n - 2]
      fm = 0; list = ""; status = created = promoted = fd = tat = rounds = ttok = ""
      nd = ndm = dtok = dms = stall = oq = npr = npf = oqa = 0; aqa = ""
    }
    fm < 2 && /^---[[:space:]]*$/ { fm++; next }
    fm == 1 && dl_line($0) { next }
    fm == 1 && /^depends_on:/ { list = ""; v = $0; sub(/^depends_on:[[:space:]]*/, "", v); dl_open(v); next }
    fm == 1 {
      if ($0 ~ /^[A-Za-z_]+:/) {
        list = ""; f = $1; sub(/:$/, "", f); v = $0; sub(/^[A-Za-z_]+:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
        if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
        if (f == "status") status = v
        else if (f == "timestamp") created = v
        else if (f == "stall_count") stall = v + 0
        else if (f == "pr") { list = f; urls(v) }
        else if (f == "open_questions" || f == "answered_questions") {
          if (v == "") list = f
          else if (v !~ /^\[[[:space:]]*\]$/ && f == "open_questions") oq = 1 + gsub(/", "/, "&", v)
          if (f == "open_questions" && v ~ /(^\[|, )[[:space:]]*"?Q[0-9]+: advisor: /) oqa = 1
        }
      } else if (list != "" && $0 ~ /^[[:space:]]*- /) {
        if (list == "pr") urls($0)
        else if (list == "open_questions") { oq++; if ($0 ~ /^[[:space:]]*- "?Q[0-9]+: advisor: /) oqa = 1 }
        else {
          if (match($0, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:]+Z by /))
            printf "{\"k\":\"a\",\"month\":%s}\n", q(substr($0, RSTART, 7))
          if ($0 ~ /^[[:space:]]*- "?[0-9-]+T[0-9:]+Z( by [^ ]+)? · Q[0-9]+: advisor: / \
              && match($0, /^[[:space:]]*- "?[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:]+Z/)) {
            ast = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*- "?/, "", ast); if (ast > aqa) aqa = ast
          }
        }
      }
      next
    }
    /^\* promoted [0-9][0-9][0-9][0-9]-/ && promoted == "" { promoted = $3 }
    /^\* DISPATCH [0-9][0-9][0-9][0-9]-/ {
      nd++; if (fd == "" || $3 < fd) fd = $3
      split($0, p, " · "); role = p[2]; model = p[3]; sub(/^model /, "", model)
      t = "null"; ms = "null"
      if (measured($0)) { ndm++; t = val($0, "tokens"); ms = val($0, "ms"); dtok += t; dms += ms }
      printf "{\"k\":\"d\",\"month\":%s,\"role\":%s,\"model\":%s,\"tokens\":%s,\"ms\":%s}\n",
        q(substr($3, 1, 7)), q(role), q(model), t, ms
    }
    /^\* TOTAL [0-9][0-9][0-9][0-9]-/ && tat == "" {
      tat = $3; r = $0; sub(/.* rounds=/, "", r); rounds = r + 0
      if (measured($0)) ttok = val($0, "tokens")
      for (i = 1; i <= NF; i++) if ($i ~ /^https?:\/\/[^ ]+\/pull\/[0-9]+$/) pr[++npr] = $i
    }
    END {
      flush()
      for (k in depsof) {
        n = split(depsof[k], e, "\t"); s = ""
        for (i = 2; i <= n; i++) {
          r = dep_resolve(e[i], slugof[k], known)
          if (r ~ /^unresolvable /) r = ""; else { split(r, seg, "/"); r = seg[3] "/" seg[5]; sub(/\.md$/, "", r) }
          s = s (i > 2 ? "," : "") q(r)
        }
        printf "{\"k\":\"dep\",\"key\":%s,\"deps\":[%s]}\n", q(k), s
      }
    }' "${tasks[@]}" >> "$rec" || die 2 "cannot read the task documents"
fi

cites=("$root/$AB_DIR"/citations/*.txt)
if [ "${#cites[@]}" -gt 0 ]; then
  awk "$AWK_LIB"'
    function flush() { if (src != "") printf "{\"k\":\"c\",\"source\":%s,\"month\":%s,\"kept\":%d}\n", q(src), q(month), kept }
    FNR == 1 { flush(); n = split(FILENAME, seg, "/"); src = seg[n]; sub(/\.txt$/, "", src); kept = 0; month = "" }
    /^recorded: / { month = substr($2, 1, 7) }
    /^KEPT / { kept++ }
    END { flush() }' "${cites[@]}" >> "$rec" || die 2 "cannot read $AB_DIR/citations"
fi

stores=("${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/store/loopd_*.json)
if [ "${#stores[@]}" -gt 0 ]; then
  jq -c '[to_entries[] | select((.key | startswith("loopd.usage.")) and (.key | endswith(".ended") | not))
          | .value | select(type == "object" and ([.input, .cacheWrite, .output] | all(type == "number")))]
         | {k: "store", sessions: length, tokens: (map(.input + .cacheWrite + .output) | add // 0)}' \
    "${stores[@]}" >> "$rec" 2>/dev/null || die 2 "cannot read the usage store — METRICS.json not written, previous file kept"
fi

projs=("$root"/projects/*/project.md)
[ "${#projs[@]}" -eq 0 ] || awk "$AWK_LIB"'
  FNR == 1 { n = split(FILENAME, seg, "/"); slug = seg[n - 1]; fm = 0 }
  /^---[[:space:]]*$/ { fm++; next }
  fm == 1 && /^autonomy:/ { v = $2; gsub(/["\047]/, "", v); printf "{\"k\":\"auto\",\"slug\":%s,\"mode\":%s}\n", q(slug), q(v) }' \
  "${projs[@]}" >> "$rec" || die 2 "cannot read the project documents"

if [ -e "$root/$AB_TICK_COST/ticks.tsv" ]; then
  [ -r "$root/$AB_TICK_COST/ticks.tsv" ] || die 2 "cannot read $AB_TICK_COST/ticks.tsv — METRICS.json not written, previous file kept"
  awk "$AWK_LIB"'
    function num(s) { return s ~ /^[0-9]+$/ ? s : "null" }
    NF >= 4 && $1 ~ /^tick-/ { printf "{\"k\":\"cost\",\"id\":%s,\"tokens\":%s}\n", q($1), num($2) }
    NF >= 7 && $1 ~ /^tick-/ && $7 == "idle" && $2 == "0" { printf "{\"k\":\"pass\",\"id\":%s,\"month\":%s}\n", q($1), q(substr($5, 1, 7)) }' FS='\t' "$root/$AB_TICK_COST/ticks.tsv" >> "$rec" \
    || die 2 "cannot read $AB_TICK_COST/ticks.tsv"
fi

cache="$root/$AB_PR_CACHE"; ghfail=false
mkdir -p "$cache" && { [ -e "$cache/.gitignore" ] || printf '*\n' > "$cache/.gitignore"; } \
  || die 2 "cannot write $AB_PR_CACHE — METRICS.json not written, previous file kept"
jq -r 'select(.k == "t" and (.closed | not)) | (.prs + .pr_field)[]' "$rec" \
  | sed -nE 's#^https?://[^/]+/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)/pull/([0-9]+)$#\1 \2 \3#p' | sort -u > "$work/named"
FROZEN='.v == 1 and (.pr.state == "MISSING" or ((.checks_read == true or (.thaw_failed // 0) >= 3) and (.pr.state == "CLOSED"
  or (.pr.state == "MERGED" and (.quality | type) == "object" and (.rounds.coderabbit | type) == "number"))))'
DUE='"\(if (.pr.state | IN("MERGED", "CLOSED")) and .checks_read != true then 1 else 0 end) \(.read_at // "-" | strings)"'
PRJQ='
def norm: if . == null or . < "1970" then null else . end;
.mergedAt as $m | .headRefOid as $head | (.author.login // "") as $me
| def before: . != null and ($m == null or . <= $m);
  [.statusCheckRollup[]? | (.name // .context) as $n | select($rv | index([$n]) | not)
    | (.__typename == "StatusContext") as $sc
    | {k: [.workflowName // "", $n], r: (if $sc then .state else .conclusion end),
       done: (if $sc then (.state | IN("PENDING", "EXPECTED") | not) else .status == "COMPLETED" end),
       t: (if $sc then .startedAt else .completedAt end | norm)}
    | select((.done | not) or .t == null or (.t | before))] as $c
| def green: if ($c | length) == 0 or any($c[]; (.done | not) or .t == null) then null
    elif any($c[] | select(.r | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not);
      . as $x | any($c[]; .k == $x.k and .r == "SUCCESS" and .t > $x.t and (.t | before)) | not) then null
    else [$c[].t | select(before)] | max end;
  {state, created_at: .createdAt, merged_at: .mergedAt, closed_at: .closedAt,
   merged_by: .mergedBy.login, author: .author.login,
   ready_at: ([.createdAt, .commits[]?.committedDate, .reviews[]?.submittedAt] | map(select(before)) | max),
   committed_at: ([.commits[]? | select(.oid != null and .oid == $head) | .committedDate] | last),
   green_at: green, checks_pending: any($c[]; .done | not),
   reviewed_at: ([(.reviews[]? | (.author.login // "") as $l | select($me != "" and $l != "" and $l != $me) | .submittedAt),
     (.comments[]? | select(.body // "" | test("(^|\\n)[ \\t]*<!--[ \\t]*okf-verdict[ \\t]+v[0-9]+[ \\t\\r]*(\\n|$)")) | .createdAt)]
     | map(select(before)) | max)}'
put() { # <cache file> <jq filter> [jq args] — merged into the entry, atomically
  local f="$1" t; shift
  t="$(mktemp "$f.XXXXXX")" || return 1
  { jq -e objects "$f" 2>/dev/null || echo '{"v":1}'; } | jq "$@" > "$t" 2>/dev/null && mv "$t" "$f" || { rm -f "$t"; return 1; }
}
while read -r o r n; do
  f="$cache/${o}__${r}__$n.json"
  jq -e "$FROZEN" "$f" >/dev/null 2>&1 && continue
  printf '%s %s %s %s\n' "$(jq -r "$DUE" "$f" 2>/dev/null || echo "0 -")" "$o" "$r" "$n"
done < "$work/named" | sort > "$work/unread"
awk -v n="${METRICS_GH_MAX_PRS:-20}" 'NR <= n + 0' "$work/unread" > "$work/due"
[ -s "$work/due" ] || [ ! -s "$work/unread" ] || ghfail=true
EACH='rr="$1"; root="$2"; shift 2; for x; do l="$(bash "$rr" --instance "$root" --configured "$x" 2>/dev/null)"; printf "%s\t%s\t%s\n" "$x" "$?" "$l"; done'
repos=(); while read -r x; do repos+=("$x"); done < <(awk '{print $3 "/" $4}' "$work/due" | sort -u)
: > "$work/reviewers"
[ "${#repos[@]}" -eq 0 ] || bash "$HERE/core-shim.sh" --instance "$root" --script scripts/metrics.sh reviewer --each "${repos[@]}" -- \
  bash -c "$EACH" resolve-reviewer "$HERE/resolve-reviewer.sh" "$root" "${repos[@]}" > "$work/reviewers" 2>/dev/null
: > "$work/seen"; : > "$work/rvchecks"; : > "$work/thawfail"; ghok=false
SETTLED='.checks_read = (.pr.state != "MERGED" or (.pr.checks_pending | not) or (.pr.merged_at // "9999") < ($t | fromdate - 86400 | todate))'
while read -r _ _ o r n; do
  f="$cache/${o}__${r}__$n.json"
  put "$f" --arg t "$now" '.read_at = $t' || { ghfail=true; continue; }
  command -v gh >/dev/null 2>&1 || { ghfail=true; continue; }
  if ! v="$(gh pr view "$n" -R "$o/$r" --json state,createdAt,mergedAt,closedAt,mergedBy,author,commits,reviews,comments,headRefOid,statusCheckRollup 2>"$work/gherr")"; then
    thawed=false; jq -e '.pr.state | IN("MERGED", "CLOSED")' "$f" >/dev/null 2>&1 && thawed=true
    if grep -qE 'Could not resolve to a PullRequest|HTTP 404|Not Found' "$work/gherr"; then
      if $thawed; then put "$f" '.checks_read = true' || ghfail=true
      else put "$f" '.pr = {state: "MISSING"}' || ghfail=true; fi
    elif $thawed; then printf '%s\n' "$f" >> "$work/thawfail"
    else ghfail=true; fi
    continue
  fi
  ghok=true
  while IFS= read -r x; do
    grep -qxF -- "$x" "$work/seen" && continue
    printf '%s\n' "$x" >> "$work/seen"
    bash "$HERE/review-clearance.sh" --match-check "$(jq -r . <<<"$x")" >/dev/null 2>&1 && printf '%s\n' "$x" >> "$work/rvchecks"
  done < <(jq -c '.statusCheckRollup[]? | .name // .context | strings' <<<"$v" 2>/dev/null)
  p="$(jq -c --slurpfile rv "$work/rvchecks" "$PRJQ" <<<"$v" 2>/dev/null)" \
    && put "$f" --argjson p "$p" --arg t "$now" ".pr = \$p | $SETTLED" || { ghfail=true; continue; }
  [ "$(jq -r .pr.state "$f")" = MERGED ] || continue
  RV=(); line="$(K="$o/$r" awk -F '\t' '$1 == ENVIRON["K"] && $2 == 0 && $3 == "configured" { print $4; exit }' "$work/reviewers")"
  [ -z "$line" ] || RV=(--reviewer "$line")
  jq -e '.quality | objects' "$f" >/dev/null 2>&1 \
    || bash "$HERE/pr-quality.sh" --repo "$o/$r" --pr "$n" --cache "$cache" ${RV[@]+"${RV[@]}"} >/dev/null 2>&1 || ghfail=true
  jq -e '.rounds.coderabbit | numbers' "$f" >/dev/null 2>&1 \
    || { bash "$HERE/review-rounds.sh" "$n" --for coderabbit --repo "$o/$r" --instance "$root" --cache "$cache" >/dev/null 2>&1
         [ "$?" -le 1 ] || ghfail=true; }
done < "$work/due"
if $ghok; then while IFS= read -r f; do put "$f" '.thaw_failed = ((.thaw_failed // 0) + 1)' || ghfail=true; done < "$work/thawfail"
elif [ -s "$work/thawfail" ]; then ghfail=true; fi
for f in "$cache"/*__*__*.json; do
  k="${f##*/}"; k="${k%.json}"; grep -qxF "${k//__/ }" "$work/named" || rm -f "$f"
done
while read -r o r n; do
  jq -c --arg ref "$o/$r#$n" '{k: "pr", ref: $ref, pr, quality, rounds}' "$cache/${o}__${r}__$n.json" 2>/dev/null
done < "$work/named" >> "$rec"
printf '{"k":"named","n":%d}\n' "$(grep -c . "$work/named")" >> "$rec"

self="$(jq -r '.ownerGithubUser // empty | strings' "$root/instance.config.local.json" 2>/dev/null)"
[ -n "$self" ] || self="$(jq -r '.ownerGithubUser // empty | strings' "$root/instance.config.json" 2>/dev/null)"
prev="$work/prev.json"
jq -e --argjson v "$SCHEMA" 'objects | select(.schema_version | IN(2, 3, 4, 5, 6, 7, $v))' "$out" > "$prev" 2>/dev/null || : > "$prev"

{ printf '{"k":"holds","names":['
  sep=""; for h in "$root/$AB_MERGE_HOLDS"/*; do printf '%s"%s"' "$sep" "$(basename "$h" | tr -cd 'A-Za-z0-9._-')"; sep=,; done
  printf ']}\n'; } >> "$rec"

read -r -d '' PROG <<'JQ'
def recs(k): [$r[] | select(.k == k)];
def epoch: if . == null then null elif test("^[0-9-]+$") then (. + "T00:00:00Z" | fromdateiso8601) else (try fromdateiso8601 catch null) end;
def r1: . * 10 | round / 10;
def hours(a; b): if a == null or b == null then null else ((b - a) / 3600 | r1) end;
def total: if length == 0 then null else add end;
def prs: map(.merged_prs // empty);
def ratio(a; b): if a == null or b == null or b == 0 then null else (a / b * 1000 | round / 1000) end;
def r2: . * 100 | round / 100;
def mean: if length == 0 then null else (add / length | r1) end;
def med(r): if length == 0 then null else sort | (length / 2 | floor) as $i
  | (if length % 2 == 1 then .[$i] else (.[$i - 1] + .[$i]) / 2 end) | r end;
def median: med(r1);
def gap(a; b): if a == null or b == null then null else [b - a, 0] | max end;
def prwaits: (.created_at | epoch) as $o | (.committed_at | epoch) as $s | (.green_at | epoch) as $g
  | (.reviewed_at | epoch) as $v | (.merged_at | epoch) as $m
  | if $s == null or $g == null or $m == null then null else
      {ci: gap($s; $g), review: (if $v == null then null elif $v < $s then 0 else gap($g; $v) end),
       merge: gap(if $v == null or $v < $s then $g else [$g, $v] | max end; $m)}
      | .other = (if .review == null or $o == null then null else [$m - $o - .ci - .review - .merge, 0] | max end) end;
def waits($all; $k): (map(select(.pr.state != "CLOSED" and .pr.state != "OPEN")) | map(.pr | prwaits | .[$k]?)) as $w
  | if $all != length or ($w | length) == 0 or any($w[]; . == null) then null else $w | add / 3600 | r2 end;
def spread($k): map(.[$k] // empty) | {tasks: length, mean_hours: (if length == 0 then null else add / length | r2 end), median_hours: med(r2)};
def tok: if . == null then "?" elif . >= 1000000 then "\(. / 100000 | round / 10)M" elif . >= 1000 then "\(. / 1000 | round)k" else tostring end;
def pct: if . == null then "?" else "\(. * 100 | round)%" end;
def none: {source: "none"};
def keyed: map(select(.key != null)) | from_entries;
def keyless: {proj: "slug", cost: "id", pr: "ref", auto: "slug", c: "source", t: "key"} as $f
  | [$r[] | select($f[.k] != null and .[$f[.k]] == null)] | length;
def tally(f): group_by(f) | map({key: (.[0] | f // "unset"), value: {dispatches: length,
  measured: (map(select(.tokens != null)) | length), tokens: (map(.tokens // empty) | total)}}) | keyed;
def prsource: split("/") | "\(.[-3])-pr-\(.[-1])";
def prref: split("/") | "\(.[-4])/\(.[-3])#\(.[-1])";
def gh($s; f): {source: "gh", stale: $s} + f;

recs("s") as $s | recs("tick") as $lticks | recs("t") as $tasks | recs("d") as $disp
| (recs("lid") | map({key: .id, value: true}) | keyed) as $LID
| ($lticks + (recs("pass") | map(select($LID[.id] == null)) | unique_by(.id)
    | map({k: "tick", month, idle: true, tokens: null, id, login: null}))) as $ticks
| recs("c") as $cites | recs("a") as $ans | recs("proj") as $proj | recs("store") as $store
| (recs("holds")[0].names // []) as $marks
| (recs("hist")[0].state // "unknown" | split(" ")) as $H
| recs("open") as $opens | recs("ym") as $ym | (recs("named")[0].n // 0) as $named
| (recs("cost") | map({key: .id, value: .tokens}) | keyed) as $CT
| (recs("pr") | map({key: .ref, value: .}) | keyed) as $PR
| (recs("auto") | map({key: .slug, value: .mode}) | keyed) as $AUTO
| ($ym | map(select(.owner != null) | "\(.owner)/\(.repo)#\(.n)") | unique) as $YMQ
| ($ym | map(select(.owner == null) | "\(.repo)#\(.n)") | unique) as $YMB
| ($PR | keys | map(split("/")[1]) | group_by(.) | map({key: .[0], value: length}) | keyed) as $BN
| ($tasks | map(.project as $p | (.prs + .pr_field)[] | {key: prref, value: $p}) | keyed) as $PP
| (recs("dep") | map({key, value: .deps}) | keyed) as $DEP
| ($tasks | map({key, value: (if .status == "cancelled" then null else .total_at | epoch end)}) | keyed) as $ENDED
| def depwait($k; $p; $f): [$DEP[$k] // [] | .[] | if . == null then null else $ENDED[.] end] as $d
    | if $p == null or any($d[]; . == null) then null
      elif all($d[]; . < $p) then 0 else gap($p; [$f // empty, ($d | max)] | min) / 3600 | r2 end;
  def kept($k; $f; v): if $ghfail then $prev[0].tasks[$k][$f] // v else v end;
  def tickcost($l): ($l | map(select(.id != null and (.id as $i | $CT | has($i))))) as $j
    | {ticks: ($j | length), measured: ($j | map(select($CT[.id] != null)) | length),
       unknown: ($j | map(select($CT[.id] == null)) | length), tokens: ($j | map($CT[.id] // empty) | total)};
  ($opens + ($lticks | map(select(.idle and .id != null)))) as $ltk
| (if $self != "" then [$self] else $ltk | map(select(.id as $i | $CT | has($i))) | map(.login) | unique end) as $mine
| ($cites | map({key: .source, value: .kept}) | keyed) as $C
| (if ($s | map(.ticks_measured) | add // 0) == 0 then null else ($s | map(.tick_tokens // 0) | add) end) as $sup
| (if ($s | map(.dispatches_measured) | add // 0) == 0 then null else ($s | map(.dispatch_tokens // 0) | add) end) as $bg
| ($tasks | map(
    (.created | epoch) as $c | (.promoted | epoch) as $p | (.first_dispatch | epoch) as $f | (.total_at | epoch) as $z
    | (if .working_ms == null then null else (.working_ms / 3600000 | r1) end) as $w
    | ([(.key | split("/")[1]) + ".result"] + (.prs | map(prsource)) | map($C[.] // empty)) as $kept
    | .key as $k | ((.prs + .pr_field) | map(prref) | unique) as $refs | ($refs | map($PR[.] // empty | select(.pr != null))) as $read
    | {key: .key, value: {project, from: (if .closed then "history" else "tree" end), status, created, promoted, first_dispatch, reflected: .total_at,
        dispatches, dispatches_measured,
        tokens: (.total_tokens // .dispatch_tokens),
        tokens_from: (if .total_tokens != null then "total" elif .dispatch_tokens != null then "dispatch" else null end),
        rounds, fix_rounds: (if .rounds == null then null else ([.rounds - 1, 0] | max) end),
        merged_prs: (if .total_at == null then null else (.prs | length) end),
        draft_hours: hours($c; $p), queued_hours: hours($p; $f), in_flight_hours: hours($f; $z),
        working_hours: $w,
        waiting_hours: (if $c == null or $z == null or $w == null then null else ([hours($c; $z) - $w, 0] | max | r1) end),
        wait_dependency_hours: depwait($k; $p; $f),
        wait_ci_hours: kept($k; "wait_ci_hours"; $read | waits($refs | length; "ci")),
        wait_review_hours: kept($k; "wait_review_hours"; $read | waits($refs | length; "review")),
        wait_merge_hours: kept($k; "wait_merge_hours"; $read | waits($refs | length; "merge")),
        other_hours: kept($k; "other_hours"; $read | waits($refs | length; "other")),
        pr_opened: ((.prs + .pr_field) | map(prref | $PR[.].pr.created_at // empty) | min),
        pr_merged: ((.prs + .pr_field) | map(prref | $PR[.].pr.merged_at // empty) | max),
        stall_count, open_questions,
        cited: (if ($kept | length) == 0 then null else ($kept | add > 0) end)}}) | keyed) as $T
| ($T | to_entries | map(.value)) as $tv
| ($tv | map(select(.reflected != null))) as $done
| ($done | map(select(.tokens_from == "total"))) as $totals
| ($proj | group_by(.slug) | map({key: .[0].slug, value: {
    added: (map(select(.event == "added") | .date) | min),
    closed: (map(select(.event == "closed") | .date) | max)}}) | keyed) as $L
| ((($L | keys) + ($tv | map(.project))) | unique | map(. as $k
    | ($tv | map(select(.project == $k))) as $pt | ($L[$k] // {}) as $l
    | {key: $k, value: {state: (if $l.closed != null or ($pt | length > 0 and all(.from == "history")) then "closed" else "live" end),
        added: $l.added, closed: $l.closed,
        open_days: (if $l.added == null or $l.closed == null then null else (hours($l.added | epoch; $l.closed | epoch) / 24 | r1) end),
        tasks: ($pt | length), tasks_reflected: ($pt | map(select(.reflected != null)) | length),
        dispatches: ($pt | map(.dispatches) | add // 0),
        tokens: ($pt | map(.tokens // empty) | total),
        merged_prs: ($pt | prs | total),
        waiting: ({dependency: ($pt | spread("wait_dependency_hours")), ci: ($pt | spread("wait_ci_hours")),
            review: ($pt | spread("wait_review_hours")), merge: ($pt | spread("wait_merge_hours"))}
          | .largest = (to_entries | map(select(.value.mean_hours != null)) | sort_by(-.value.mean_hours)
              | if length == 0 then null elif .[0].value.mean_hours == 0 then "none" else .[0].key end)
          | .other = ($pt | spread("other_hours")) | .stale = $ghfail)}}) | keyed) as $P
| ($ticks | map(select(.idle) | if .id != null and $CT[.id] != null then .tokens = $CT[.id] else . end)) as $idle
| ($PR | to_entries | map(.value) | map(select(.pr.state == "MERGED"))
   | map(. + {loop: (.ref as $r | ($r | split("/")[1]) as $b
       | ($YMQ | index([$r]) != null) or (($YMB | index([$b]) != null) and $BN[$b] == 1))})) as $M
| ($M | map(select(.loop | not)) | map({key: .ref, value: (($AUTO[$PP[.ref] // ""] // null) as $a
    | if $a != null and $a != "yolo" then "gated"
      elif ((.quality.x_rows // "0") | tonumber? // 0) > 0 then "criteria" else "unknown" end)}) | keyed) as $NOT
| ($M | map(select((.quality | type) == "object" and (.rounds.coderabbit | type) == "number"))) as $Q
| ($Q | map(.quality.cr_findings | select(. != "-") | tonumber)) as $crf
| ($Q | map([.rounds.coderabbit - 1, 0] | max)) as $qfix
| ($M | map(hours(.pr.created_at | epoch; .pr.merged_at | epoch) // empty)) as $o2m
| ($M | map(select(.loop | not) | hours(.pr.ready_at | epoch; .pr.merged_at | epoch) // empty)) as $r2m
| ($M | map(select(.loop)) | length) as $loops
| ($idle | map(select(.tokens != null))) as $idlem
| ($tasks | map(select((.closed | not) and .status != "done" and .status != "cancelled"))) as $live
| {owner: {tasks: ($live | map(select(.open_questions > 0 or .status == "blocked")) | length)},
   merge_gate: {holds: ($live | map(.pr_field[] | split("/") | "\(.[-4])_\(.[-3])_\(.[-1])") | unique
     | map(select(. as $n | $marks | index([$n]))) | length)},
   stalled_agent: {tasks: ($live | map(select(.stall_count > 0)) | length), rounds: ($live | map(.stall_count) | add // 0)},
   classifier_block: null, usage_limit: null, ci_flake: null} as $causes
| ([{k: "owner", n: $causes.owner.tasks}, {k: "merge_gate", n: $causes.merge_gate.holds},
    {k: "stalled_agent", n: $causes.stalled_agent.tasks}] | max_by(.n)) as $top
| ($totals | map(.merged_prs) | add // 0) as $tprs
| ($done | prs | add // 0) as $rprs
| ($totals | map(.tokens) | total) as $ttok
| (if $tprs == 0 then null else ($ttok / $tprs | round) end) as $perpr
| ($done | map(select(.fix_rounds != null))) as $fixed
| ($fixed | map(.fix_rounds)) as $fix
| (ratio($bg; (if $bg == null or $sup == null then null else $bg + $sup end))) as $share
| (if ($store | length) == 0 then {sessions: null, tokens: null}
   else {sessions: ($store | map(.sessions) | if any(. == null) then null else add end),
         tokens: ($store | map(.tokens) | if any(. == null) then null else add end)} end) as $main
| def grp($v): $done | map(select(.cited == $v)) | {tasks: length, mean_tokens: (map(.tokens // empty) | mean),
    mean_rounds: (map(.rounds // empty) | mean), mean_in_flight_hours: (map(.in_flight_hours // empty) | mean)};
  (($s | map(.month)) + ($ticks | map(.month)) + ($ans | map(.month)) + ($cites | map(.month))
   + ($done | map(.reflected[0:7]))) | map(select(. != null)) | unique as $months
| {
  schema_version: $schema,
  generated_at: $now,
  dropped_records: keyless,
  headline: {
    delegation_share: (if $share == null then "?" else "\($share | pct) role agents" end),
    tokens_per_merged_pr: ($perpr | tok),
    idle_tick_spend: (if ($idle | length) == 0 then "0 idle ticks"
      elif ($idlem | length) == 0 then "? (\($idle | length) idle ticks, none measured)"
      else "\($idlem | map(.tokens) | add | tok) over \($idlem | length) of \($idle | length) idle ticks" end),
    top_block_cause: (if $top.n == 0 then "none now" else "\($top.k) · \($top.n)" end),
    self_merge_rate: ((if ($M | length) == 0 then "?" else "\(ratio($loops; $M | length) | pct) (\($loops) of \($M | length))" end)
      + (if $ghfail then " (stale)" else "" end))},
  delegation: {source: "ledger+dispatch", stale: false, unit: "tokens",
    role_agent_tokens: $bg, supervision_tokens: $sup, share_role_agents: $share,
    by_role: ($disp | tally(.role)), by_model: ($disp | tally(.model)),
    main_session: ({label: "unattributed (machine-wide)"} + $main)},
  time: {source: "task docs+ledger", stale: false, unit: "hours",
    tasks_reflected: ($done | length),
    mean_draft_hours: ($done | map(.draft_hours // empty) | mean),
    median_draft_hours: ($done | map(.draft_hours // empty) | median),
    mean_queued_hours: ($done | map(.queued_hours // empty) | mean),
    median_queued_hours: ($done | map(.queued_hours // empty) | median),
    mean_in_flight_hours: ($done | map(.in_flight_hours // empty) | mean),
    median_in_flight_hours: ($done | map(.in_flight_hours // empty) | median),
    mean_working_hours: ($done | map(.working_hours // empty) | mean),
    mean_waiting_hours: ($done | map(.waiting_hours // empty) | mean),
    projects_closed: ($P | map(select(.state == "closed")) | length),
    mean_project_open_days: ($P | map(.open_days // empty) | mean),
    pr_open_to_merge_hours: gh($ghfail; {prs: ($o2m | length), mean_hours: ($o2m | mean), median_hours: ($o2m | median)})},
  closed_projects: {source: "git history", stale: false,
    closing_commits: (if $H[0] == "read" then $H[1] | tonumber else null end),
    tasks: (if $H[0] == "read" then $H[2] | tonumber else null end),
    capped: (if $H[0] == "read" then $H[3] == "true" else null end),
    unknown: (if $H[0] == "read" then null else $H[1:] | join(" ") end)},
  tokens: {source: "ledger+total", stale: false, unit: "tokens",
    supervision: $sup, role_agents: $bg,
    supervision_ticks: ($s | map(.ticks) | add // 0), supervision_ticks_measured: ($s | map(.ticks_measured) | add // 0),
    merged_prs: {totals: ($totals | length), prs: $tprs, reflected_prs: $rprs, tokens: $ttok, per_pr: $perpr,
      fix_rounds: ($fix | total), fix_rounds_per_pr: (($fixed | map(.merged_prs) | add // 0) as $n | if $n == 0 then null else ($fix | add) / $n | r1 end)},
    pm_ticks: ({source: "tick-cost", ticks_without_row: (if ($mine | length) == 0 then null
      else $ltk | map(select((.login as $l | $mine | index([$l])) and (.id as $i | $CT | has($i) | not))) | length end)}
      + tickcost($ltk))},
  idle_tick_spend: {source: "ledger", stale: false, unit: "tokens",
    ticks: ($ticks | length), idle_ticks: ($idle | length), idle_share: ratio($idle | length; $ticks | length),
    measured: ($idlem | length), tokens_measured: ($idlem | map(.tokens) | total),
    unmeasured_share: (if ($idle | length) == 0 then null else ratio(($idle | length) - ($idlem | length); $idle | length) end),
    tick_cost: tickcost($ticks | map(select(.idle)))},
  blocked_by_cause: {source: "task docs+merge holds", stale: false, unit: "count now",
    causes: $causes, top: (if $top.n == 0 then null else $top.k end), hours: none},
  late_concern_tasks: ($tasks | map(select(.late_concern)) | length),
  owner_response: {source: "answered_questions", stale: false,
    answers: ($ans | length), needs_you_to_action_hours: none,
    ready_pr_to_merge_hours: gh($ghfail; {prs: ($r2m | length), mean_hours: ($r2m | mean)})},
  self_merge: {source: "gh+ledger", stale: $ghfail, merged_prs: ($M | length), loop: $loops,
    owner: (($M | length) - $loops), rate: ratio($loops; $M | length),
    reasons: ($NOT | [.[]] | group_by(.) | map({key: .[0], value: length}) | keyed), not_self_merged: $NOT},
  quality: gh($ghfail; {prs_named: $named, prs_read: ($PR | map(select(.pr != null)) | length), merged_prs: ($Q | length),
    cr_reviewed_prs: ($crf | length), cr_findings: ($crf | total), cr_findings_per_pr: ($crf | mean),
    fix_rounds: ($qfix | total), fix_rounds_per_pr: ($qfix | mean),
    first_round_merge_share: ratio($Q | map(select(.rounds.coderabbit <= 1)) | length; $Q | length),
    x_rows_per_pr: ($Q | map(.quality.x_rows | tonumber? // empty) | mean)}),
  kb_efficiency: {source: "citations+total", stale: false, label: "estimate",
    citation_files: ($cites | length), sources_citing: ($cites | map(select(.kept > 0)) | length),
    pr_records: ($cites | map(select(.source | test("-pr-[0-9]+$"))) | length),
    cited: grp(true), not_cited: grp(false)},
  tasks: $T,
  projects: $P,
  periods: ($months | map(. as $m | ($s | map(select(.month == $m)) | .[0] // {}) as $sm
    | {key: $m, value: {
      ticks: ($sm.ticks // 0), ticks_measured: ($sm.ticks_measured // 0), tick_tokens: $sm.tick_tokens,
      dispatches: ($sm.dispatches // 0), dispatches_measured: ($sm.dispatches_measured // 0), dispatch_tokens: $sm.dispatch_tokens,
      idle_ticks: ($idle | map(select(.month == $m)) | length),
      idle_measured: ($idlem | map(select(.month == $m)) | length),
      merged_prs: ($done | map(select(.reflected[0:7] == $m)) | prs | add // 0),
      answers: ($ans | map(select(.month == $m)) | length),
      citations: ($cites | map(select(.month == $m)) | length)}}) | keyed)
} as $o
| if $ghfail and ($prev | length) > 0 then $prev[0] as $p | def st: if type == "object" then . + {stale: true} else . end;
    $o | .self_merge = ($p.self_merge | st) | .quality = ($p.quality | st)
    | .time.pr_open_to_merge_hours = ($p.time.pr_open_to_merge_hours | st)
    | .owner_response.ready_pr_to_merge_hours = ($p.owner_response.ready_pr_to_merge_hours | st)
    | .headline.self_merge_rate = (($p.headline.self_merge_rate | sub(" \\(stale\\)$"; "")) + " (stale)")
    | .tasks |= with_entries(.key as $k | .value.pr_opened = ($p.tasks[$k].pr_opened // .value.pr_opened)
        | .value.pr_merged = ($p.tasks[$k].pr_merged // .value.pr_merged))
  else $o end
| def cell(f): if type == "object" and .source == "none" then "—" elif . == null then "?" else f end;
  def r($l; $fam; $v): {label: $l, value: (if $fam.source == "none" then "—" else $v end)}
    + (if $fam.stale == true then {stale: true} else {} end);
  def per($a; $b): "\($a) / \($b)";
  def h: cell("\(.)h");
  def n: cell(tostring);
  (($now[0:4] | tonumber) * 12 + ($now[5:7] | tonumber) - 2) as $lm
  | ("\($lm / 12 | floor)-\($lm % 12 + 1 | if . < 10 then "0\(.)" else tostring end)") as $last
  | def month(f): per(.periods[$now[0:7]] // none | cell(f); .periods[$last] // none | cell(f));
  .delegation as $dl | .time as $t | .tokens as $tk | .idle_tick_spend as $it | .owner_response as $or
  | .self_merge as $sm | .quality as $q | .blocked_by_cause as $b | .kb_efficiency as $kb
  | def perpr($a): if $a == null or ($tk.merged_prs.reflected_prs // 0) == 0 then null else $a / $tk.merged_prs.reflected_prs end;
    def tmean: if (.measured // 0) == 0 then null else (.tokens / .measured | round) end;
    def top3($m; $p): $m | to_entries | sort_by([-(.value.tokens // -1), .key])
      | (.[0:3] | map(r("\($p) \(.key)"[0:24]; $dl; .value.tokens | tok)))
        + (.[3:] | if length == 0 then [] else [r("\($p) other"; $dl; map(.value.tokens // empty) | total | tok)] end);
    .pane = [
    {label: "Work vs oversight", rows: ([r("Work share (tokens)"; $dl; $dl.share_role_agents | pct),
      r("Work / oversight"; $dl; per($dl.role_agent_tokens | tok; $dl.supervision_tokens | tok)),
      r("Oversight / reflected PR"; $tk; perpr($tk.supervision) | if . == null then "?" else round | tok end),
      r("Per tick, working / idle"; $tk; per(tickcost($opens) | tmean | tok; $it.tick_cost | tmean | tok)),
      r("Ticks per reflected PR"; $tk; perpr($tk.supervision_ticks) | if . == null then "?" else r1 | n end)]
      + top3($dl.by_role; "Role") + top3($dl.by_model; "Model")
      + [r("Ticks measured"; $tk; "\($tk.supervision_ticks_measured) of \($tk.supervision_ticks)"),
        r("Dispatches measured"; $dl; "\($s | map(.dispatches_measured) | add // 0) of \($s | map(.dispatches) | add // 0)"),
        r("Note"; {}; "ticks count as oversight")])},
    {label: "Time (mean / median)", rows: [r("Draft"; $t; per($t.mean_draft_hours | h; $t.median_draft_hours | h)),
      r("Queued"; $t; per($t.mean_queued_hours | h; $t.median_queued_hours | h)),
      r("In flight"; $t; per($t.mean_in_flight_hours | h; $t.median_in_flight_hours | h)),
      r("PR to merge, live"; $t.pr_open_to_merge_hours;
        per($t.pr_open_to_merge_hours.mean_hours | h; $t.pr_open_to_merge_hours.median_hours | h))]},
    {label: "Tokens", rows: [r("Per merged PR"; $tk; $tk.merged_prs.per_pr | tok),
      r("Fix rounds per PR"; $tk; $tk.merged_prs.fix_rounds_per_pr | n)]},
    {label: "Idle ticks", rows: [r("Share of ticks"; $it; $it.idle_share | pct),
      r("Measured spend"; $it; if $it.idle_ticks == 0 then "0 idle ticks"
        else "\($it.tokens_measured | tok) (\($it.measured) of \($it.idle_ticks))" end)]},
    {label: "Owner response", rows: [r("Answers given"; $or; $or.answers | n)]},
    {label: "Self-merge", rows: [r("Rate"; $sm; if ($sm.merged_prs // 0) == 0 then "?" else "\($sm.rate | pct) (\($sm.loop) of \($sm.merged_prs))" end)]},
    {label: "Quality", rows: [r("Review findings per PR"; $q; $q.cr_findings_per_pr | n),
      r("Merged in one round"; $q; $q.first_round_merge_share | pct)]},
    {label: "Blocked now", rows: [r("Owner"; $b; $b.causes.owner.tasks | n),
      r("Merge gate"; $b; $b.causes.merge_gate.holds | n), r("Stalled agent"; $b; $b.causes.stalled_agent.tasks | n)]},
    {label: "KB efficiency, estimate", rows: [r("Tasks cited / not"; $kb; per($kb.cited.tasks | n; $kb.not_cited.tasks | n)),
      r("Mean tokens cited / not"; $kb; per($kb.cited.mean_tokens | tok; $kb.not_cited.mean_tokens | tok))]},
    {label: "Projects", rows: [r("Live"; {}; .projects | map(select(.state == "live")) | length | n),
      r("Closed"; $t; $t.projects_closed | n), r("Mean days open"; $t; $t.mean_project_open_days | cell("\(.)d"))]},
    {label: "This month / last", rows: [r("Merged PRs"; {}; month(.merged_prs | n)), r("Tick tokens"; {}; month(.tick_tokens | tok))]}]
JQ

tmp="$(mktemp "$root/$AB_DIR/.METRICS.json.XXXXXX")" || die 2 "cannot write under $root/$AB_DIR"
if ! jq -n --slurpfile r "$rec" --slurpfile prev "$prev" --argjson ghfail "$ghfail" --arg self "$self" --arg now "$now" --argjson schema "$SCHEMA" "$PROG" > "$tmp" 2>"$work/err" \
   || ! jq -e '.schema_version' "$tmp" >/dev/null 2>&1; then
  rm -f "$tmp"; die 2 "could not compute ($(head -c 200 "$work/err")) — previous file kept"
fi
mv "$tmp" "$out" || { rm -f "$tmp"; die 2 "cannot replace $out — previous file kept"; }
[ -L "$run" ] || rm -f "$run/failed"
