#!/usr/bin/env bash
#
# metrics.test.sh — plugin/scripts/metrics.sh derives .loopd/METRICS.json from a fixture
# bundle and a stubbed `gh`: one computed value per family, unknown never a 0, the gh cache
# (0 calls once every PR is closed), stale figures kept offline, the tick-cost join, the board
# switch, the atomic write, the key allowlist and wall-time budgets on a fixture sized to a
# real bundle; then metrics-report.sh (/loopd:metrics) on the same fixture.
# Schema: docs/metrics.md. Reasoning: loopd-usage-metrics/task-001, task-003, task-004.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
M="$REPO/plugin/scripts/metrics.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/metrics.XXXXXX")" || { echo "metrics.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
command -v jq >/dev/null 2>&1 || { echo "metrics.test: jq is required" >&2; exit 2; }

export CLAUDE_CONFIG_DIR="$TMP/config" METRICS_NOW=2026-11-01T00:00:00Z

# The host: `pr view <n>` answers $GHFX/view-<n>.json (honouring --jq), else a 404 on stderr;
# `api` answers $GHFX/<commits|reviews|rcomments|icomments>-<n>.json; GH_OFFLINE fails all; $GHFX/err-<n> fails that view.
GHFX="$TMP/ghfx"; mkdir -p "$TMP/bin" "$GHFX"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GHFX/calls"
[ -n "${GH_OFFLINE:-}" ] && { echo "error connecting to api.github.com" >&2; exit 1; }
jqf=""; prev=""; for a in "$@"; do [ "$prev" = --jq ] && jqf="$a"; prev="$a"; done
out() { [ -f "$1" ] || { echo "GraphQL: Could not resolve to a PullRequest" >&2; exit 1; }
        if [ -n "$jqf" ]; then jq -r "$jqf" "$1"; else cat "$1"; fi; exit 0; }
case "$1 $2" in
  "pr view") [ -f "$GHFX/err-$3" ] && { cat "$GHFX/err-$3" >&2; exit 1; }; out "$GHFX/view-$3.json" ;;
  "api graphql") echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'; exit 0 ;;
esac
for a in "$@"; do case "$a" in
  */pulls/*/commits*) n="${a#*/pulls/}"; out "$GHFX/commits-${n%%/*}.json" ;;
  */pulls/*/reviews*) n="${a#*/pulls/}"; out "$GHFX/reviews-${n%%/*}.json" ;;
  */pulls/*/comments*) n="${a#*/pulls/}"; out "$GHFX/rcomments-${n%%/*}.json" ;;
  */issues/*/comments*) n="${a#*/issues/}"; out "$GHFX/icomments-${n%%/*}.json" ;;
esac; done
exit 99
STUB
chmod +x "$TMP/bin/gh"; export GHFX PATH="$TMP/bin:$PATH"
calls() { : > "$GHFX/calls"; }
ncalls() { grep -c . "$GHFX/calls" | tr -d ' '; }
CRB='"user":{"login":"coderabbitai[bot]","type":"Bot"}'
ghpr() { # <n> <state> <created> <merged|null> <last commit> <last review> <x-rows>
  local m=null; [ "$4" = null ] || m="\"$4\""
  jq -n --argjson n "$1" --arg s "$2" --arg c "$3" --argjson m "$m" --arg lc "$5" --arg lr "$6" --argjson x "$7" '
    {number: $n, url: "https://github.com/example-user-007/widget/pull/\($n)", state: $s, createdAt: $c, mergedAt: $m,
     closedAt: $m, mergedBy: {login: "example-user-007"}, author: {login: "example-user-007"}, headRefOid: ("b" * 40),
     commits: [{committedDate: $lc}], reviews: [{submittedAt: $lr}],
     body: ("## Description\n\n| C | ✓ | V |\n|---|---|---|\n" + ("| b | ✗ | later |\n" * $x))}' > "$GHFX/view-$1.json"
  printf '[]\n' > "$GHFX/icomments-$1.json"
}
cr_rounds() { # <n> <rounds> <inline findings> — one CodeRabbit review per commit
  local i=0 c="[" r="["
  while [ "$i" -lt "$2" ]; do i=$((i+1)); sha="$(printf '%040d' "$1$i")"
    c="$c${c#[}{\"sha\":\"$sha\"}"; c="${c%\}}},"; r="$r{$CRB,\"state\":\"COMMENTED\",\"commit_id\":\"$sha\",\"body\":\"One nit.\"},"; done
  printf '%s]\n' "${c%,}" > "$GHFX/commits-$1.json"; printf '%s]\n' "${r%,}" > "$GHFX/reviews-$1.json"
  jq -n --argjson k "$3" "[range(\$k) | {$CRB}]" > "$GHFX/rcomments-$1.json"
}
ghpr 7 MERGED 2026-10-01T03:00:00Z 2026-10-01T09:00:00Z 2026-10-01T05:00:00Z 2026-10-01T07:00:00Z 1; cr_rounds 7 2 3
ghpr 9 MERGED 2026-10-05T00:30:00Z 2026-10-05T02:30:00Z 2026-10-05T01:00:00Z 2026-10-05T02:00:00Z 0; cr_rounds 9 1 0
ghpr 8 OPEN 2026-10-04T00:00:00Z null 2026-10-04T01:00:00Z 2026-10-04T01:00:00Z 0
mkdir -p "$CLAUDE_CONFIG_DIR/plugins/store"
printf '%s\n' '{"loopd.usage.abc12345":{"input":10,"cacheWrite":20,"output":30,"cacheRead":5,"ms":1,"toolErrors":0,"tools":{}},"loopd.usage.abc12345.ended":true}' \
  > "$CLAUDE_CONFIG_DIR/plugins/store/loopd_x.json"

B="$TMP/bundle"; T="$B/projects/alpha/tasks"; U=https://github.com/example-user-007/widget/pull
mkdir -p "$B/.loopd/citations" "$B/.loopd/.merge-holds" "$T"
echo '{}' > "$B/instance.config.json"; echo '{}' > "$B/.loopd/SNAPSHOT.json"
cat > "$B/.loopd/log.md" <<'LOG'
## 2026-10-11 — Project closed: gone (removed)
## 2026-10-01 — Project added: gone
## 2026-10-01 — Project added: alpha
* TICK 2026-10-01T01:00:00Z by example-user-007 open: tick-1 · full walk
* TICK 2026-10-01T01:00:00Z by example-user-007 close: dispatched one, merged widget#9 under yolo · usage tokens=1000 tools=1 ms=10
* TICK 2026-10-01T02:00:00Z by example-user-007 idle — fingerprint unchanged (tick-delta) · tick-2
* TICK 2026-10-01T03:00:00Z by example-user-007 idle — fingerprint unchanged (tick-delta) · tick-3
* TICK 2026-10-01T04:00:00Z by example-user-007 idle — fingerprint unchanged (tick-delta) · tick-4
* TICK 2026-10-01T05:00:00Z by example-user-007 idle — fingerprint unchanged · usage tokens=50 tools=1 ms=1
* TICK 2026-10-01T06:00:00Z by example-user-008 idle — fingerprint unchanged (tick-delta) · tick-9
LOG
mkdir -p "$B/.loopd/.tick-cost"
printf 'tick-1\t500\t9\t90\tx\t0\tfull\trc=1 · x\tinput=3 cache_read=900000 cache_write=40 output=27 turns=12 ctx_start=40000 ctx_end=90000\tversion=4.33.0\ntick-2\t70\t1\t10\tx\t0\tidle\t-\tinput=3 cache_read=900000 cache_write=40 output=27 turns=12 ctx_start=40000 ctx_end=90000\ntick-3\tunknown\tunknown\tunknown\tx\ntick-x\t999\t1\t1\tx\n' > "$B/.loopd/.tick-cost/ticks.tsv"
printf -- '---\ntype: Project\nautonomy: yolo\n---\n' > "$B/projects/alpha/project.md"
cat > "$T/task-001-done.md" <<EOF
---
type: Task
status: "done"
timestamp: "2026-10-01T00:00:00Z"
stall_count: 0
open_questions: [ ]
answered_questions:
  - "2026-10-02T00:00:00Z by example-user-007 · Q1: which? --- this"
  - "2026-10-02T01:00:00Z by example-user-007 · Q2: when? --- now"
  - "2026-10-01T03:00:00Z · Q3: advisor: which cache? [class: none] --- yolo default: D1"
  - "2026-10-01T05:00:00Z · Q4: keep the advisor: labels? --- yes"
---
# Notes

* promoted 2026-10-01T02:00:00Z by example-user-007
* DISPATCH 2026-10-01T04:00:00Z · software-engineer · model opus · effort high · usage tokens=3000 tools=5 ms=3600000
* DISPATCH 2026-10-01T06:00:00Z · software-engineer · model opus · effort high · usage tokens=1000 tools=5 ms=3600000
* TOTAL 2026-10-01T10:00:00Z · rounds=2 · usage tokens=4000 tools=10 ms=7200000 · $U/7
EOF
cat > "$T/task-002-live.md" <<EOF
---
type: Task
status: in-progress
timestamp: 2026-10-03T00:00:00Z
stall_count: 1
pr: [ $U/8 ]
open_questions:
  - "Q1: which region, as advisor: notes say?"
---
# Notes

* DISPATCH 2026-10-04T00:00:00Z · qa-reviewer · model sonnet · usage UNKNOWN
EOF
cat > "$T/task-003-other.md" <<EOF
---
type: Task
status: done
timestamp: 2026-10-05T00:00:00Z
pr: [ $U/9, $U/10 ]
open_questions: [ ]
answered_questions:
  - "2026-10-05T02:00:00Z · Q1: advisor: which cache? [class: none] --- yolo default: D2"
---
# Notes

* DISPATCH 2026-10-05T01:00:00Z · software-engineer · model sonnet · usage tokens=2000 tools=2 ms=1800000
* TOTAL 2026-10-05T03:00:00Z · rounds=1 · usage tokens=2000 tools=2 ms=1800000 · $U/9
EOF
printf 'recorded: 2026-10-01\nKEPT some-finding\n' > "$B/.loopd/citations/widget-pr-7.txt"
printf 'recorded: 2026-10-05\nUNREAD other-finding\n' > "$B/.loopd/citations/widget-pr-9.txt"
printf 'recorded: 2026-10-05\n' > "$B/.loopd/citations/task-099-elsewhere.result.txt"
: > "$B/.loopd/.merge-holds/example-user-007_widget_8"
: > "$B/.loopd/.merge-holds/example-user-007_widget_5"

F="$B/.loopd/METRICS.json"
q() { jq -c "$1" "$F" 2>/dev/null; }

echo "== it writes the file =="
calls; bash "$M" "$B"; ok "exit 0" "$?" 0
ok "schema_version" "$(q .schema_version)" 8
ok "generated_at is UTC and pinned" "$(q .generated_at)" '"2026-11-01T00:00:00Z"'
ok "one object per family" "$(q '[.delegation,.time,.tokens,.idle_tick_spend,.blocked_by_cause,.owner_response,.self_merge,.quality,.kb_efficiency] | map(type) | unique')" '["object"]'
ok "headline holds five strings" "$(q '.headline | map_values(type) | [.delegation_share,.tokens_per_merged_pr,.idle_tick_spend,.top_block_cause,.self_merge_rate] | unique')" '["string"]'
ok "per-task keys are <slug>/<id>" "$(q '.tasks | keys')" '["alpha/task-001-done","alpha/task-002-live","alpha/task-003-other"]'
ok "monthly buckets" "$(q '.periods | keys')" '["2026-10"]'
pv() { jq -r --arg l "$2" '[.pane[].rows[] | select(.label == $l)][0] | .value + (if .stale then " stale" else "" end)' "$1"; }
ok "pane: 34 figures in 11 groups" "$(q '[(.pane | length), ([.pane[].rows[]] | length)]')" '[11,34]'
ok "pane: every value a ready string" "$(q '[.pane[].rows[] | .value | type] | unique')" '["string"]'
ok "pane: a month with no record is source none, drawn —, never 0" "$(pv "$F" "Merged PRs")" "— / 2"
ok "pane: a figure from its family" "$(pv "$F" "Work / oversight")" "6k / 1k"

echo "== work vs oversight: each new pane figure computed here =="
ok "oversight per reflected PR: 1,050 ledger tokens over 2 PRs" "$(pv "$F" "Oversight / reflected PR")" "525"
ok "per tick over tick-cost rows: working 500 (1 of 1), idle 70 (1 of 2)" "$(pv "$F" "Per tick, working / idle")" "500 / 70"
ok "ticks per reflected PR: 6 ticks over 2 PRs" "$(pv "$F" "Ticks per reflected PR")" "3"
ok "work by role, an unmeasured role ?" "$(q '[.pane[0].rows[] | select(.label | startswith("Role ")) | .label + "=" + .value]')" '["Role software-engineer=6k","Role qa-reviewer=?"]'
ok "work by model" "$(q '[.pane[0].rows[] | select(.label | startswith("Model ")) | .label + "=" + .value]')" '["Model opus=4k","Model sonnet=2k"]'
ok "coverage: ticks and dispatches measured of total" "$(pv "$F" "Ticks measured") · $(pv "$F" "Dispatches measured")" "2 of 6 · 3 of 4"
ok "the note is the group's last row, the first a figure" "$(q '.pane[0] | [.label, .rows[0].label, .rows[-1].label, .rows[-1].value]')" '["Work vs oversight","Work share (tokens)","Note","ticks count as oversight"]'

echo "== one computed value per file-sourced family =="
ok "delegation: share of role-agent tokens (6000/7050)" "$(q .delegation.share_role_agents)" 0.851
ok "delegation: per role" "$(q '.delegation.by_role["software-engineer"].tokens')" 6000
ok "late_concern_tasks: an advisor: entry after the first DISPATCH, not before it, not a mention" "$(q .late_concern_tasks)" 1
ok "time: working hours from dispatch ms" "$(q '.tasks["alpha/task-001-done"].working_hours')" 2
ok "time: waiting = created→TOTAL minus working" "$(q '.tasks["alpha/task-001-done"].waiting_hours')" 8
ok "time: working unknown when a dispatch is UNKNOWN" "$(q '.tasks["alpha/task-002-live"].working_hours')" null
ok "tokens: per merged PR from TOTAL lines" "$(q .tokens.merged_prs.per_pr)" 3000
ok "tokens: fix rounds from TOTAL rounds" "$(q .tokens.merged_prs.fix_rounds)" 1
ok "tokens: headline" "$(q .headline.tokens_per_merged_pr)" '"3k"'
ok "idle: five idle ticks, two measured (tick-cost, then ledger)" "$(q '[.idle_tick_spend.idle_ticks, .idle_tick_spend.measured, .idle_tick_spend.tokens_measured]')" '[5,2,120]'
ok "idle: the unmeasured share is reported, not zeroed" "$(q .idle_tick_spend.unmeasured_share)" 0.6
ok "blocked: owner, merge gate (live PR only), stalled" "$(q '.blocked_by_cause.causes | [.owner.tasks, .merge_gate.holds, .stalled_agent.tasks]')" '[1,1,1]'
ok "owner_response: answers counted" "$(q .owner_response.answers)" 2
ok "kb: label and files read" "$(q '[.kb_efficiency.label, .kb_efficiency.citation_files]')" '["estimate",3]'
ok "kb: cited vs not cited" "$(q '[.kb_efficiency.cited.tasks, .kb_efficiency.not_cited.tasks]')" '[1,1]'

echo "== one computed value per gh-backed figure, through pr-quality.sh and review-rounds.sh =="
ok "time: PR open to merge, mean of 6 h and 2 h" "$(q '.time.pr_open_to_merge_hours | [.prs, .mean_hours, .stale]')" '[2,4,false]'
ok "time: a task's PR opened and merged" "$(q '.tasks["alpha/task-001-done"] | [.pr_opened, .pr_merged]')" '["2026-10-01T03:00:00Z","2026-10-01T09:00:00Z"]'
ok "owner: ready PR to merge, owner merges only (last review → merge)" "$(q '.owner_response.ready_pr_to_merge_hours | [.prs, .mean_hours]')" '[1,2]'
ok "self_merge: one of two merged PRs under yolo" "$(q '.self_merge | [.merged_prs, .loop, .rate]')" '[2,1,0.5]'
ok "self_merge: the reason when not" "$(q .self_merge.not_self_merged)" '{"example-user-007/widget#7":"criteria"}'
ok "self_merge: headline" "$(q .headline.self_merge_rate)" '"50% (1 of 2)"'
ok "quality: CodeRabbit findings per PR (pr-quality.sh)" "$(q '.quality | [.cr_findings, .cr_findings_per_pr]')" '[3,1.5]'
ok "quality: fix rounds per PR (review-rounds.sh)" "$(q '.quality | [.fix_rounds, .fix_rounds_per_pr]')" '[1,0.5]'
ok "quality: first-round merge share" "$(q .quality.first_round_merge_share)" 0.5
ok "quality: a 404 is read once and frozen, never stale" "$(q '.quality | [.prs_named, .prs_read, .stale]')" '[4,4,false]'

echo "== the tick-cost join =="
ok "pm ticks: joined on the tick id, unknown kept apart" "$(q '.tokens.pm_ticks | [.ticks, .measured, .unknown, .tokens]')" '[3,2,1,570]'
ok "…this clone's ticks with no row, other clones' excluded" "$(q .tokens.pm_ticks.ticks_without_row)" 1
ok "idle spend from tick-cost" "$(q '.idle_tick_spend.tick_cost | [.ticks, .measured, .unknown, .tokens]')" '[2,1,1,70]'

echo "== block causes with no source read unknown =="
ok "classifier, usage limit, CI flake" "$(q '.blocked_by_cause.causes | [.classifier_block, .usage_limit, .ci_flake]')" '[null,null,null]'

echo "== the gh cache =="
ok "one file per PR named" "$(ls "$B/.loopd/.pr-cache" | tr '\n' ' ')" "example-user-007__widget__10.json example-user-007__widget__7.json example-user-007__widget__8.json example-user-007__widget__9.json "
ok "…in a directory that ignores itself" "$(cat "$B/.loopd/.pr-cache/.gitignore")" "*"
calls; bash "$M" "$B"
ok "a second run re-reads only the open PR" "$(ncalls):$(grep -c 'pr view 8 ' "$GHFX/calls")" "1:1"
cp "$F" "$TMP/online.json"
calls; GH_OFFLINE=1 bash "$M" "$B"; rc=$?
ok "offline: exit 0" "$rc" 0
ok "…the gh figures are the previous file's, marked stale" "$(jq -c '[.self_merge, .quality, .time.pr_open_to_merge_hours] | map(del(.stale))' "$F")" "$(jq -c '[.self_merge, .quality, .time.pr_open_to_merge_hours] | map(del(.stale))' "$TMP/online.json")"
ok "…stale on each" "$(q '[.self_merge.stale, .quality.stale, .time.pr_open_to_merge_hours.stale, .owner_response.ready_pr_to_merge_hours.stale]')" '[true,true,true,true]'
ok "…and in the headline" "$(q .headline.self_merge_rate)" '"50% (1 of 2) (stale)"'
ok "…file figures are not stale" "$(q .time.stale)" false
ok "…pane rows of a stale figure carry stale, after the swap" "$(q '[.pane[].rows[] | select(.stale) | .label]')" '["PR to merge, live","Rate","Review findings per PR","Merged in one round"]'
ok "…and keep the previous value" "$(pv "$F" "Rate")" "50% (1 of 2) stale"
GH_OFFLINE=1 bash "$M" "$B"; ok "offline twice: one stale marker" "$(q .headline.self_merge_rate)" '"50% (1 of 2) (stale)"'
ghpr 8 CLOSED 2026-10-04T00:00:00Z null 2026-10-04T01:00:00Z 2026-10-04T01:00:00Z 0
bash "$M" "$B"; ok "back online: stale cleared" "$(q .self_merge.stale)" false
calls; bash "$M" "$B"
ok "every named PR merged or closed: 0 gh calls" "$(ncalls)" 0
METRICS_GH_MAX_PRS=0 bash "$M" "$B"; ok "a cap of 0 with no PR due is not stale" "$(q .quality.stale)" false
mkdir "$TMP/nogh"; ln -s "$(command -v jq)" "$TMP/nogh/jq"
ok "…not even with gh missing" "$(PATH="$TMP/nogh:/usr/bin:/bin" "$BASH" "$M" "$B"; echo "$?:$(q .quality.stale)")" "0:false"
ok "a PR no task names leaves the cache" "$(printf '{}' > "$B/.loopd/.pr-cache/o__r__1.json"; bash "$M" "$B"; [ -e "$B/.loopd/.pr-cache/o__r__1.json" ] && echo kept || echo pruned)" pruned

echo "== review round: fair reads, qualified merges, local identity, unreadable tick cost =="
N="$TMP/fair"; mkdir -p "$N/.loopd" "$N/projects/p/tasks"; echo '{}' > "$N/instance.config.json"; echo '{}' > "$N/.loopd/SNAPSHOT.json"
printf '* TICK 2026-10-01T01:00:00Z by example-user-007 open: tick-5 · full walk\n' > "$N/.loopd/log.md"
printf -- '---\nstatus: in-review\npr: [ %s/8, %s/11 ]\n---\n' "$U" "$U" > "$N/projects/p/tasks/task-001.md"
ghpr 11 OPEN 2026-10-04T00:00:00Z null 2026-10-04T01:00:00Z 2026-10-04T01:00:00Z 0
calls; err="$(METRICS_GH_MAX_PRS=0 bash "$M" "$N" 2>&1)"
ok "a cap of 0 reads no PR and prints nothing (BSD head refuses -n 0)" "$(ncalls):$err" "0:"
ok "…and marks the unread PRs' figures stale" "$(jq -c '[.self_merge.stale, .quality.stale, .quality.prs_read]' "$N/.loopd/METRICS.json")" '[true,true,0]'
calls; METRICS_GH_MAX_PRS=1 bash "$M" "$N"; first="$(grep -o 'pr view [0-9]*' "$GHFX/calls")"
calls; METRICS_GH_MAX_PRS=1 bash "$M" "$N"; second="$(grep -o 'pr view [0-9]*' "$GHFX/calls")"
ok "at the read cap, the least recently read open PR goes next" "$(printf '%s\n%s\n' "$first" "$second" | sort | tr '\n' ' ')" "pr view 11 pr view 8 "
ok "no identity and no row: ticks without a row is unknown" "$(jq -c .tokens.pm_ticks.ticks_without_row "$N/.loopd/METRICS.json")" null
echo '{"ownerGithubUser": "example-user-007"}' > "$N/instance.config.local.json"; bash "$M" "$N"
ok "…with ownerGithubUser it is counted" "$(jq -c .tokens.pm_ticks.ticks_without_row "$N/.loopd/METRICS.json")" 1
Q="$TMP/qual"; mkdir -p "$Q/.loopd" "$Q/projects/p/tasks"; echo '{}' > "$Q/instance.config.json"; echo '{}' > "$Q/.loopd/SNAPSHOT.json"
printf -- '---\nstatus: done\npr: [ %s/9, https://github.com/example-user-008/widget/pull/9 ]\n---\n' "$U" > "$Q/projects/p/tasks/task-001.md"
printf '* TICK 2026-10-01T01:00:00Z by example-user-007 close: merged widget#9 under yolo\n' > "$Q/.loopd/log.md"
bash "$M" "$Q"; ok "an ambiguous repo name attributes no merge" "$(jq -c '[.self_merge.merged_prs, .self_merge.loop]' "$Q/.loopd/METRICS.json")" '[2,0]'
printf '* TICK 2026-10-01T01:00:00Z by example-user-007 close: merged example-user-008/widget#9 under yolo\n' > "$Q/.loopd/log.md"
printf '* TICK 2026-10-01T01:00:00Z by example-user-007 close: merged github.com/example-user-008/widget#9 under yolo\n' >> "$Q/.loopd/log.md"
bash "$M" "$Q"; ok "an owner-qualified merge attributes only that repo" "$(jq -c '.self_merge.not_self_merged | keys' "$Q/.loopd/METRICS.json")" '["example-user-007/widget#9"]'
cp "$F" "$TMP/tc.json"; chmod 000 "$B/.loopd/.tick-cost/ticks.tsv"
if [ -r "$B/.loopd/.tick-cost/ticks.tsv" ]; then echo "  SKIP  an unreadable tick-cost file (running as root)"
else bash "$M" "$B" 2>/dev/null; ok "an unreadable tick-cost file exits 2" "$?" 2
  ok "…and keeps the previous file" "$(cmp -s "$F" "$TMP/tc.json" && echo kept)" kept; fi
chmod 644 "$B/.loopd/.tick-cost/ticks.tsv"

echo "== main session is unattributed and never summed =="
ok "main session label and figure" "$(q '.delegation.main_session | [.label, .tokens]')" '["unattributed (machine-wide)",60]'
ok "supervision is the ledger alone" "$(q .tokens.supervision)" 1050

echo "== closed projects and the rebuild =="
ok "a removed project keeps its ledger figures" "$(q '.projects.gone | [.state, .open_days]')" '["closed",10]'
cp "$F" "$TMP/first.json"; rm -f "$F"; bash "$M" "$B"
ok "a deleted METRICS.json rebuilds byte-identical" "$(cmp -s "$F" "$TMP/first.json" && echo same)" same

ok "a quoted frontmatter scalar is unquoted" "$(q '.tasks["alpha/task-001-done"] | [.status, .created]')" '["done","2026-10-01T00:00:00Z"]'

echo "== every Project added/closed heading shape parses to its slug =="
S="$TMP/shapes"; mkdir -p "$S/.loopd"; echo '{}' > "$S/instance.config.json"; echo '{}' > "$S/.loopd/SNAPSHOT.json"
for p in widget-refresh widget-export billing-sync flagged yolo; do mkdir -p "$S/projects/$p"; printf -- '---\ntype: Project\n---\n' > "$S/projects/$p/project.md"; done
cat > "$S/.loopd/log.md" <<'LOG'
## 2026-10-10 — Project closed: [Untitled] (see notes)
## 2026-10-09 — Project closed: flagged (shipped behind `--dry-run`, then `yolo`)
## 2026-10-08 — Project closed: Widget export (widget-export)
## 2026-10-07 — Project closed: kept (retained deliverables, 3/3)
## 2026-10-06 — Project closed: `ticked-one` (4/4, four PRs, folder removed)
## 2026-10-06 — Project closed: [Ledger only] (ledger-only)
## 2026-10-05 — Project closed: [Billing sync] (billing-sync)
## 2026-10-04 — Project closed: plain-two (removed)
## 2026-10-03 — Project closed: plain
## 2026-10-03 — Project added: Widget export (widget-export)
## 2026-10-02 — Project added: kept
## 2026-10-02 — Project added: `ticked-one`
## 2026-10-02 — Project added: [Ledger only] (ledger-only)
## 2026-10-02 — Project added: [Billing sync] (billing-sync)
## 2026-10-01 — Project added: Widget refresh (widget-refresh)
## 2026-10-01 — Project added: flagged
## 2026-10-01 — Project added: plain-two
## 2026-10-01 — Project added: plain
LOG
bash "$M" "$S"; ok "exits 0 with a heading that parses to no slug" "$?" 0
sq() { jq -c "$1" "$S/.loopd/METRICS.json"; }
ok "…schema_version" "$(sq .schema_version)" 8
ok "…each slug, state and open_days" "$(sq '.projects | map_values([.state, .open_days])')" \
  '{"billing-sync":["closed",3],"flagged":["closed",8],"kept":["closed",5],"ledger-only":["closed",4],"plain":["closed",2],"plain-two":["closed",3],"ticked-one":["closed",4],"widget-export":["closed",5],"widget-refresh":["live",null]}'
ok "…the slugless heading dropped and counted" "$(sq .dropped_records)" 1
ok "a bundle with every heading parsed drops none" "$(q .dropped_records)" 0

echo "== fix rounds are per merged PR, not per task =="
R="$TMP/rounds"; mkdir -p "$R/.loopd" "$R/projects/p/tasks"; echo '{}' > "$R/instance.config.json"; echo '{}' > "$R/.loopd/SNAPSHOT.json"
grep '^\* TICK' "$B/.loopd/log.md" > "$R/.loopd/log.md"
printf -- '---\nstatus: done\n---\n# Notes\n\n* TOTAL 2026-10-01T10:00:00Z · rounds=3 · usage tokens=10 tools=1 ms=1 · %s/1 %s/2\n' "$U" "$U" > "$R/projects/p/tasks/task-001.md"
bash "$M" "$R"
ok "three rounds over two PRs is one fix round per PR" "$(jq -c '[.tokens.merged_prs.fix_rounds, .tokens.merged_prs.fix_rounds_per_pr]' "$R/.loopd/METRICS.json")" '[2,1]'

echo "== per reflected PR: every merged PR on a TOTAL line, measured or not =="
V="$TMP/reflected"; mkdir -p "$V/.loopd" "$V/projects/p/tasks"; echo '{}' > "$V/instance.config.json"; echo '{}' > "$V/.loopd/SNAPSHOT.json"
grep '^\* TICK' "$B/.loopd/log.md" > "$V/.loopd/log.md"
printf -- '---\nstatus: done\n---\n# Notes\n\n* TOTAL 2026-10-01T10:00:00Z · rounds=1 · usage tokens=10 tools=1 ms=1 · %s/1\n' "$U" > "$V/projects/p/tasks/task-001.md"
printf -- '---\nstatus: done\n---\n# Notes\n\n* TOTAL 2026-10-02T10:00:00Z · rounds=1 · usage UNKNOWN · %s/2 %s/3\n' "$U" "$U" > "$V/projects/p/tasks/task-002.md"
printf -- '---\nstatus: done\npr: [ %s/4 ]\n---\n# Notes\n' "$U" > "$V/projects/p/tasks/task-003.md"
METRICS_GH_MAX_PRS=0 bash "$M" "$V"
vq() { jq -c "$1" "$V/.loopd/METRICS.json"; }
ok "reflected_prs counts the usage-UNKNOWN TOTAL's PRs, not the done task with no TOTAL" "$(vq .tokens.merged_prs.reflected_prs)" 3
ok "…prs still the measured TOTAL lines alone" "$(vq .tokens.merged_prs.prs)" 1
ok "…the same count per project and per month" "$(vq '[.projects.p.merged_prs, ([.periods[].merged_prs] | add)]')" '[3,3]'
ok "oversight and ticks divide by it: 1,050 and 6 over 3" "$(pv "$V/.loopd/METRICS.json" "Oversight / reflected PR") $(pv "$V/.loopd/METRICS.json" "Ticks per reflected PR")" "350 2"
cp "$V/.loopd/METRICS.json" "$TMP/schema4.json"
jq '.schema_version = 4 | .self_merge.merged_prs = 41' "$TMP/schema4.json" > "$V/.loopd/METRICS.json"
GH_OFFLINE=1 bash "$M" "$V"
ok "a schema-4 previous file is kept by the guard" "$(vq .self_merge.merged_prs)" 41
jq '.schema_version = 5 | .self_merge.merged_prs = 42' "$TMP/schema4.json" > "$V/.loopd/METRICS.json"
GH_OFFLINE=1 bash "$M" "$V"
ok "a schema-5 previous file is kept by the guard" "$(vq .self_merge.merged_prs)" 42
jq '.schema_version = 7 | .self_merge.merged_prs = 43' "$TMP/schema4.json" > "$V/.loopd/METRICS.json"
GH_OFFLINE=1 bash "$M" "$V"
ok "a schema-7 previous file is kept by the guard" "$(vq .self_merge.merged_prs)" 43

echo "== an idle ledger with no usage is unknown, never zero =="
I="$TMP/idle"; mkdir -p "$I/.loopd"; echo '{}' > "$I/instance.config.json"; echo '{}' > "$I/.loopd/SNAPSHOT.json"
grep 'example-user-007 idle — fingerprint unchanged (tick-delta)' "$B/.loopd/log.md" > "$I/.loopd/log.md"
bash "$M" "$I"
ok "tokens unknown" "$(jq -c .idle_tick_spend.tokens_measured "$I/.loopd/METRICS.json")" null
ok "headline says unknown" "$(jq -r .headline.idle_tick_spend "$I/.loopd/METRICS.json")" "? (3 idle ticks, none measured)"
ok "pane says unknown, ?" "$(pv "$I/.loopd/METRICS.json" "Measured spend")" "? (0 of 3)"
ok "no merged PR: per merged PR rows ?, never 0" "$(pv "$I/.loopd/METRICS.json" "Oversight / reflected PR") $(pv "$I/.loopd/METRICS.json" "Ticks per reflected PR")" "? ?"
ok "no tick-cost row: per tick ?, never 0" "$(pv "$I/.loopd/METRICS.json" "Per tick, working / idle")" "? / ?"

echo "== work by role and model: top three, the rest one other row =="
W="$TMP/roles"; mkdir -p "$W/.loopd" "$W/projects/p/tasks"; echo '{}' > "$W/instance.config.json"; echo '{}' > "$W/.loopd/SNAPSHOT.json"
grep '^\* TICK' "$B/.loopd/log.md" > "$W/.loopd/log.md"
{ printf -- '---\nstatus: in-progress\n---\n# Notes\n\n'; i=0
  for rm in role-a:m1:5000 role-b:m2:4000 role-c:m3:3000 role-d:m4:2000 role-e:m4:1000; do i=$((i+1)); IFS=: read -r ro mo tk <<< "$rm"
    printf '* DISPATCH 2026-10-0%sT00:00:00Z · %s · model %s · usage tokens=%s tools=1 ms=1\n' "$i" "$ro" "$mo" "$tk"; done
} > "$W/projects/p/tasks/task-001.md"
METRICS_GH_MAX_PRS=0 bash "$M" "$W"
wq() { jq -c "$1" "$W/.loopd/METRICS.json"; }
ok "5 roles: top 3, then other (2k + 1k)" "$(wq '[.pane[0].rows[] | select(.label | startswith("Role ")) | .label + "=" + .value]')" '["Role role-a=5k","Role role-b=4k","Role role-c=3k","Role other=3k"]'
ok "4 models: top 3, then other (m4 is 3k, m3 is 3k: tie by name)" "$(wq '[.pane[0].rows[] | select(.label | startswith("Model ")) | .label + "=" + .value]')" '["Model m1=5k","Model m2=4k","Model m3=3k","Model other=3k"]'
ok "the whole pane block within 40 rows and 16 groups" "$(wq '[([.pane[].rows[]] | length) <= 40, (.pane | length) <= 16]')" '[true,true]'
ok "every pane label within 24 columns" "$(wq '[.pane[].rows[].label | select(length > 24)]')" '[]'

echo "== full history: the flat ledger and every monthly shard =="
X="$TMP/sharded"; mkdir -p "$X/.loopd/log"; echo '{}' > "$X/instance.config.json"; echo '{}' > "$X/.loopd/SNAPSHOT.json"
for fm in log.md:09 log/2026-06.md:06 log/2026-11.md:11; do
  printf '* TICK 2026-%s-02T00:00:00Z by example-user-007 idle — fingerprint unchanged (tick-delta)\n' "${fm#*:}" > "$X/.loopd/${fm%:*}"
done
TICK_LEDGER_NOW=2026-11-01 bash "$M" "$X"
ok "an idle tick from each file, one shard outside the default window" "$(jq -c .idle_tick_spend.idle_ticks "$X/.loopd/METRICS.json")" 3
printf '* TICK 2026-11-03T00:00:00Z by example-user-007 idle — fingerprint unchanged (tick-delta) · tick-p1 · swept: x\n' >> "$X/.loopd/log/2026-11.md"
mkdir -p "$X/.loopd/.tick-cost"; printf 'tick-p1\t0\t0\t0\t2026-11-03T00:00:00Z\t0\tidle\ntick-p2\t0\t0\t0\t2026-11-04T00:00:00Z\t0\tidle\ntick-p2\t0\t0\t0\t2026-11-04T00:00:00Z\t0\tidle\ntick-f\t9\t1\t1\t2026-11-04T00:00:00Z\t0\tfull\n' > "$X/.loopd/.tick-cost/ticks.tsv"
TICK_LEDGER_NOW=2026-11-01 bash "$M" "$X"
ok "idle passes from ticks.tsv rows (tokens 0, idle), once each, a ledger-named one not twice" \
  "$(jq -c '[.idle_tick_spend.idle_ticks, .periods["2026-11"].idle_ticks]' "$X/.loopd/METRICS.json")" '[5,3]'

echo "== mean and median, and a closed project's tasks from git history =="
H="$TMP/history"; HT="$H/projects/old/tasks"; mkdir -p "$H/.loopd/.merge-holds" "$H/projects/live/tasks" "$HT"
echo '{}' > "$H/instance.config.json"; echo '{}' > "$H/.loopd/SNAPSHOT.json"; printf '.loopd/\n' > "$H/.gitignore"
grep '^\* TICK' "$B/.loopd/log.md" > "$H/.loopd/log.md"
for p in live old; do printf -- '---\ntype: Project\n---\n' > "$H/projects/$p/project.md"; done
task() { # <file> <status> <created> <promoted|-> <dispatch> <total|-> <flight tokens> <rounds> <pr n> [role]
  { printf -- '---\ntype: Task\nstatus: %s\ntimestamp: %s\npr: [ %s/%s ]\n' "$2" "$3" "$U" "$9"
    [ "$2" = blocked ] && printf 'open_questions:\n  - "Q1: which?"\n' || printf 'open_questions: [ ]\n'
    printf -- '---\n# Notes\n\n'; [ "$4" = - ] || printf '* promoted %s by example-user-007\n' "$4"
    printf '* DISPATCH %s · %s · model opus · usage tokens=%s tools=1 ms=1\n' "$5" "${10:-software-engineer}" "$7"
    [ "$6" = - ] || printf '* TOTAL %s · rounds=%s · usage tokens=%s tools=1 ms=1 · %s/%s\n' "$6" "$8" "$7" "$U" "$9"; } > "$1"
}
task "$H/projects/live/tasks/task-001-a.md" done 2026-10-01T00:00:00Z 2026-10-01T01:00:00Z 2026-10-01T02:00:00Z 2026-10-01T03:00:00Z 1000 1 101
task "$H/projects/live/tasks/task-002-b.md" blocked 2026-10-01T00:00:00Z - 2026-10-01T02:00:00Z - 100 1 106
task "$HT/task-001-a.md" done 2026-10-02T00:00:00Z 2026-10-02T01:00:00Z 2026-10-02T02:00:00Z 2026-10-02T04:00:00Z 3000 2 102
task "$HT/task-002-b.md" done 2026-10-03T00:00:00Z 2026-10-03T01:00:00Z 2026-10-03T08:00:00Z 2026-10-03T11:00:00Z 2000 1 103
task "$HT/task-003-c.md" done 2026-10-04T00:00:00Z - 2026-10-04T00:00:00Z 2026-10-04T10:00:00Z 2000 1 104
task "$HT/task-004-d.md" blocked 2026-10-05T00:00:00Z - 2026-10-05T00:00:00Z - 500 1 105 qa-reviewer
: > "$H/.loopd/.merge-holds/example-user-007_widget_105"
hg() { git -C "$H" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
hm() { jq -c "$1" "$H/.loopd/METRICS.json"; }
FIN='[.time | .tasks_reflected, .mean_queued_hours, .median_queued_hours, .mean_in_flight_hours, .median_in_flight_hours] + [.tokens.merged_prs | .per_pr, .fix_rounds]'
hg init; hg add -A; hg commit -m open
METRICS_GH_MAX_PRS=0 bash "$M" "$H"; before="$(hm "$FIN")"
ok "queued over 3 tasks (1, 1, 7 h): mean 3, median 1" "$(hm '[.time.mean_queued_hours, .time.median_queued_hours]')" '[3,1]'
ok "in flight over 4 tasks (1, 2, 3, 10 h): mean 4, median 2.5" "$(hm '[.time.mean_in_flight_hours, .time.median_in_flight_hours]')" '[4,2.5]'
ok "pane: one row carries mean / median" "$(pv "$H/.loopd/METRICS.json" "In flight")" "4h / 2.5h"
ok "a median of no values is null, drawn ?" "$(hm '[.time.pr_open_to_merge_hours.median_hours]')$(pv "$H/.loopd/METRICS.json" "PR to merge, live")" '[null]? / ? stale'
ok "named PRs before the close: all six"       "$(hm .quality.prs_named)" 6
ok "live before the close: owner 2, merge gate 1" "$(hm '.blocked_by_cause.causes | [.owner.tasks, .merge_gate.holds]')" '[2,1]'
hg rm -r -q projects/old; hg commit -m 'close old'
bash "$M" "$H"
ok "after the close: every finished-work figure unchanged" "$(hm "$FIN")" "$before"
ok "…read from one closing commit, four task docs" "$(hm '.closed_projects | [.closing_commits, .tasks, .capped, .unknown]')" '[1,4,false,null]'
ok "…the closed tasks are marked from history" "$(hm '[.tasks[] | .from] | group_by(.) | map([.[0], length])')" '[["history",4],["tree",2]]'
ok "…absent from live counts: owner 1, merge gate 0" "$(hm '.blocked_by_cause.causes | [.owner.tasks, .merge_gate.holds]')" '[1,0]'
ok "…the project closed, one live" "$(hm '[.projects.old.state, ([.projects[] | select(.state == "live")] | length)]')" '["closed",1]'
ok "…its dispatches still in delegation" "$(hm '[.delegation.by_role["qa-reviewer"].dispatches, .delegation.role_agent_tokens]')" '[1,8600]'
ok "…and a closed task's PR is never named for a gh read" "$(hm .quality.prs_named)" 2
mkdir -p "$HT"; task "$HT/task-001-retained.md" done 2026-10-02T00:00:00Z 2026-10-02T01:00:00Z 2026-10-02T02:00:00Z 2026-10-02T12:00:00Z 3000 2 102
METRICS_GH_MAX_PRS=0 bash "$M" "$H"
ok "a tree copy wins over history, counted once" "$(hm '[.time.tasks_reflected, .tasks["old/task-001-retained"].in_flight_hours, (.tasks | has("old/task-001-a"))]')" '[4,10,false]'
rm -r "$H/projects/old"; mkdir -p "$HT"; printf -- '---\ntype: Project\n---\n' > "$H/projects/old/project.md"
task "$HT/task-003-c.md" done 2026-10-04T00:00:00Z - 2026-10-04T00:00:00Z 2026-10-04T06:00:00Z 2000 1 104
hg add -A; hg commit -m reopen; hg rm -r -q projects/old; hg commit -m 're-close old'
METRICS_GH_MAX_PRS=0 bash "$M" "$H"
ok "a re-closed slug: the newest removal wins, once" "$(hm '[.tasks["old/task-003-c"].in_flight_hours, .time.tasks_reflected, .closed_projects.closing_commits]')" '[6,4,2]'
CLOSED_TASKS_MAX=1 METRICS_GH_MAX_PRS=0 bash "$M" "$H"
ok "past the cap: the newest closing commits only, marked capped" "$(hm '[.closed_projects.closing_commits, .closed_projects.capped, .time.tasks_reflected]')" '[1,true,2]'
git clone -q --depth 1 "file://$H" "$TMP/shallow" 2>/dev/null; mkdir -p "$TMP/shallow/.loopd"; cp "$H/.loopd/log.md" "$H/.loopd/SNAPSHOT.json" "$TMP/shallow/.loopd/"
METRICS_GH_MAX_PRS=0 bash "$M" "$TMP/shallow"
ok "a shallow clone: closed-project figures unknown" "$(jq -c '.closed_projects | [.closing_commits, .unknown]' "$TMP/shallow/.loopd/METRICS.json")" '[null,"shallow clone"]'
ok "not a git work tree: unknown" "$(q '.closed_projects | [.tasks, .unknown]')" '[null,"not a git work tree"]'
ok "agent-usage.sh series alone counts the closed dispatches" "$(bash "$REPO/plugin/scripts/agent-usage.sh" series --instance "$H" | grep -c 'dispatches 6 (6 measured)')" 1

echo "== the four waits, per task =="
A="$TMP/waits"; AT="$A/projects/p/tasks"; mkdir -p "$A/.loopd" "$AT" "$A/projects/gone/tasks"; echo '{}' > "$A/instance.config.json"; echo '{}' > "$A/.loopd/SNAPSHOT.json"; : > "$A/.loopd/log.md"
printf '.loopd/\n' > "$A/.gitignore"; for p in p gone; do printf -- '---\ntype: Project\n---\n' > "$A/projects/$p/project.md"; done
wpr() { # <n> <state> <created> <head commit> <merged|-> <reviews> <comments> <rollup> — times HH:MM on 2026-10-01, the rest jq
  jq -n "def at(\$t): if \$t == \"-\" then null else \"2026-10-01T\(\$t):00Z\" end;
    def rv(\$l; \$t): {author: {login: \$l}, submittedAt: at(\$t), state: \"APPROVED\"};
    def cm(\$t; \$b): {author: {login: \"example-user-007\"}, createdAt: at(\$t), body: \$b};
    def run(\$n; \$t; \$r): {__typename: \"CheckRun\", name: \$n, workflowName: \"Tests\", status: \"COMPLETED\", conclusion: \$r, startedAt: at(\"00:01\"), completedAt: at(\$t)};
    def busy(\$n): {__typename: \"CheckRun\", name: \$n, workflowName: \"Tests\", status: \"IN_PROGRESS\", conclusion: \"\", startedAt: at(\"00:01\"), completedAt: \"0001-01-01T00:00:00Z\"};
    def ctx(\$n; \$t; \$s): {__typename: \"StatusContext\", context: \$n, state: \$s, startedAt: at(\$t)};
    {number: $1, url: \"$U/$1\", state: \"$2\", createdAt: at(\"$3\"), mergedAt: at(\"$5\"), closedAt: at(\"$5\"), mergedBy: {login: \"example-user-007\"},
     author: {login: \"example-user-007\"}, headRefOid: \"head\", body: \"\",
     commits: [{oid: \"first\", committedDate: at(\"00:30\")}, {oid: \"head\", committedDate: at(\"$4\")}],
     reviews: [$6], comments: [$7], statusCheckRollup: [$8]}" > "$GHFX/view-$1.json"
  printf '[]\n' > "$GHFX/icomments-$1.json"; cr_rounds "$1" 1 0
}
wt() { # <id> <status> <promoted|-> <dispatch|-> <total|-> <depends_on lines|-> <pr field> [PRs on the TOTAL line]
  { printf -- '---\ntype: Task\nstatus: %s\ntimestamp: 2026-10-01T00:00:00Z\n' "$2"; [ "$6" = - ] || printf '%b\n' "$6"
    printf 'pr: [ %s ]\nopen_questions: [ ]\n---\n# Notes\n\n' "$7"; [ "$3" = - ] || printf '* promoted 2026-10-01T%s:00Z by example-user-007\n' "$3"
    [ "$4" = - ] || printf '* DISPATCH 2026-10-01T%s:00Z · software-engineer · model opus · usage UNKNOWN\n' "$4"
    [ "$5" = - ] || printf '* TOTAL 2026-10-01T%s:00Z · rounds=1 · usage UNKNOWN · %s\n' "$5" "${8:-}"; } > "$AT/$1.md"
}
HUMAN='rv("example-user-008"; "08:15")'; GREEN='run("build"; "07:15"; "SUCCESS")'
wpr 21 MERGED 06:30 07:00 10:15 "$HUMAN, rv(\"example-user-007\"; \"09:50\"), rv(\"example-user-008\"; \"11:00\")" '' \
  "$GREEN, ctx(\"deploy\"; \"07:10\"; \"SUCCESS\"), run(\"CodeRabbit\"; \"09:00\"; \"SUCCESS\"), run(\"late\"; \"11:00\"; \"SUCCESS\")"
wpr 22 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN"
wpr 23 CLOSED 06:30 07:00 - "$HUMAN" '' "$GREEN"
wpr 24 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN, run(\"lint\"; \"07:05\"; \"FAILURE\")"
wpr 25 MERGED 06:30 07:00 10:15 '' 'cm("09:00"; "I will approve once green.")' "$GREEN"
wpr 26 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN, busy(\"lint\")"
wpr 27 MERGED 06:30 07:00 10:15 "$HUMAN" '' ''
wpr 28 MERGED 06:30 07:00 10:15 "$HUMAN" '' "run(\"build\"; \"07:15\"; \"FAILURE\"), run(\"build\"; \"08:30\"; \"SUCCESS\")"
wpr 29 MERGED 06:30 07:00 10:15 '' 'cm("08:15"; "PASS\n<!-- okf-verdict v1\nverdict: pass\n-->")' "$GREEN, ctx(\"deploy\"; \"07:10\"; \"SUCCESS\")"
sed -i.bak 's/okf-verdict v1\\nverdict: pass/okf-verdict v1\\nhead_sha: x/' "$GHFX/view-29.json"
wpr 50 MERGED 00:45 04:44 05:53 'rv("example-user-008"; "04:31"), rv("example-user-007"; "04:45")' '' 'run("build"; "04:53"; "SUCCESS")'
wpr 51 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN, ctx(\"deploy\"; \"07:10\"; \"PENDING\")"
wpr 52 OPEN 06:30 07:00 - '' '' "$GREEN"
wt task-001-base done 00:00 01:00 05:00 - ""
wt task-002-main done 02:00 06:00 11:00 'depends_on: [ task-001 ]' "" "$U/21"
wt task-003-block ready 02:00 04:00 - 'depends_on:\n  - "/projects/p/tasks/task-001-base.md" # first' ""
wt task-004-met ready 06:00 08:00 - 'depends_on: [ /projects/p/tasks/task-001-base ]' ""
wt task-005-lost ready 02:00 04:00 - 'depends_on: [ task-001, task-099 ]' ""
wt task-006-dropped cancelled 00:00 - 03:00 - ""
wt task-007-cancelled ready 02:00 04:00 - 'depends_on: [ task-006 ]' ""
wt task-008-unfinished ready 02:00 04:00 - 'depends_on: [\n  task-001,\n  task-003 ]' ""
wt task-009-draft draft - - - 'depends_on: [ task-001 ]' ""
wt task-010-history ready 02:00 - - 'depends_on: [ task-001, /projects/gone/tasks/task-001-old.md ]' ""
cp "$AT/task-001-base.md" "$A/projects/gone/tasks/task-001-old.md"; sed -i.bak 's/TOTAL 2026-10-01T05/TOTAL 2026-10-01T09/' "$A/projects/gone/tasks/task-001-old.md"; rm "$A/projects/gone/tasks/"*.bak
wt task-020-two done 02:00 06:00 11:00 - "$U/21, $U/22, $U/23" "$U/21 $U/22"
wt task-021-onenull done 02:00 06:00 11:00 - "$U/22, $U/24"
wt task-022-unreviewed done 02:00 06:00 11:00 - "$U/25"
wt task-023-running done 02:00 06:00 11:00 - "$U/26"
wt task-024-nochecks done 02:00 06:00 11:00 - "$U/27"
wt task-025-rerun done 02:00 06:00 11:00 - "$U/28"
wt task-026-verdict done 02:00 06:00 11:00 - "$U/29"
wt task-027-pending done 02:00 06:00 11:00 - "$U/51"
wt task-028-closed cancelled 02:00 06:00 - - "$U/23"
wt task-029-earlyreview done 02:00 06:00 11:00 - "$U/50"
wt task-030-open in-review 02:00 06:00 - - "$U/52"
ag() { git -C "$A" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
ag init; ag add -A; ag commit -m open; ag rm -r -q projects/gone; ag commit -m 'close gone'
calls; bash "$M" "$A"; AF="$A/.loopd/METRICS.json"
w() { jq -c --arg t "p/$1" '.tasks[$t] | [.wait_dependency_hours, .wait_ci_hours, .wait_review_hours, .wait_merge_hours, .other_hours]' "$AF"; }
wd() { w "$1" | jq -c '.[0]'; }
ok "four exact values: dependency 3, CI 0.25, review 1, merge 2; other 0.5" "$(w task-002-main)" '[3,0.25,1,2,0.5]'
ok "dependency: a block list, ended by the earlier first dispatch" "$(wd task-003-block)" 2
ok "dependency: done before the promotion is not open: 0" "$(wd task-004-met)" 0
ok "dependency: none listed: 0" "$(wd task-001-base)" 0
ok "dependency: an unresolvable one is null, never the queue time" "$(wd task-005-lost)" null
ok "dependency: a cancelled one is null, its TOTAL line or not" "$(wd task-007-cancelled)" null
ok "dependency: one with no TOTAL is null (a list over three lines)" "$(wd task-008-unfinished)" null
ok "dependency: never promoted is null" "$(wd task-009-draft)" null
ok "dependency: the last of two ends it, one from git history, undispatched" "$(wd task-010-history)" 7
ok "no PR: null for CI, review, merge and other" "$(w task-001-base)" '[0,null,null,null,null]'
ok "the loopd#850 shape: approved at an earlier head, review 0, merge from green" "$(w task-029-earlyreview)" '[0,0.15,0,1,3.98]'
ok "two PRs summed, one named twice, the closed one skipped" "$(w task-020-two)" '[0,0.5,2,4,1]'
ok "one merged PR unmeasured (a failed check) makes the task null" "$(w task-021-onenull)" '[0,null,null,null,null]'
ok "no review: review null, merge from green" "$(w task-022-unreviewed)" '[0,0.25,null,3,null]'
ok "a check still running: null" "$(w task-023-running)" '[0,null,null,null,null]'
ok "an empty rollup: null" "$(w task-024-nochecks)" '[0,null,null,null,null]'
ok "a pending status context: null" "$(w task-027-pending)" '[0,null,null,null,null]'
ok "a failure with a later success: the re-run moves green, a review before it waits 0" "$(w task-025-rerun)" '[0,1.5,0,1.75,0.5]'
ok "an okf-verdict comment by the PR's author is the review" "$(w task-026-verdict)" '[0,0.25,1,2,0.5]'
ok "a closed, unmerged PR and an open one: null" "$(w task-028-closed)$(w task-030-open)" '[0,null,null,null,null][0,null,null,null,null]'

echo "== the waits' cache: one pr view per PR, frozen on the marker =="
ok "one gh pr view per PR with the waits' fields" "$(grep -c -- '--json .*comments,headRefOid,statusCheckRollup' "$GHFX/calls"):$(grep -- '--json .*statusCheckRollup' "$GHFX/calls" | sort | uniq -d | grep -c .)" "12:0"
calls; bash "$M" "$A"; ok "a merged PR with no checks freezes too: only the open PR is read" "$(cat "$GHFX/calls" | cut -d' ' -f1-3)" "pr view 52"
AC="$A/.loopd/.pr-cache/example-user-007__widget__"
for n in 21 22; do jq 'del(.checks_read) | .read_at = "2026-01-01T00:00:00Z"' "${AC}$n.json" > "$TMP/e" && cp "$TMP/e" "${AC}$n.json"; done
rm "${AC}23.json"; calls; METRICS_GH_MAX_PRS=2 bash "$M" "$A"
ok "under the cap: the never-read and the open PR before the thawed ones" "$(grep -o 'pr view [0-9]* ' "$GHFX/calls" | sort | tr -d '\n')" "pr view 23 pr view 52 "
calls; METRICS_GH_MAX_PRS=2 bash "$M" "$A"
ok "…then a thawed one, for one call" "$(cut -d' ' -f1-3 "$GHFX/calls" | sort | tr '\n' ' ')" "pr view 21 pr view 52 "
bash "$M" "$A"; cp "$AF" "$TMP/waits.json"; GH_OFFLINE=1 bash "$M" "$A"
ok "offline: the previous waits, marked stale" "$(jq -c '[(.projects.p.waiting | .stale, (del(.stale) == $o[0])), (.tasks["p/task-002-main"].wait_merge_hours)]' --slurpfile o <(jq -c '.projects.p.waiting | del(.stale)' "$TMP/waits.json") "$AF")" '[true,true,2]'
bash "$M" "$A"

echo "== the waits per project, and their table =="
ok "mean, median and count of each, over the measured tasks" "$(jq -c '.projects.p.waiting | [.dependency, .ci, .review, .merge, .other] | map([.mean_hours, .median_hours, .tasks])' "$AF")" \
  "$(jq -c '[.tasks[] | select(.project == "p")] as $t | ["wait_dependency_hours", "wait_ci_hours", "wait_review_hours", "wait_merge_hours", "other_hours"] | map(. as $k | [$t[][$k] | numbers] | sort
    | [(add / length * 100 | round / 100), (if length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end * 100 | round / 100), length])' "$AF")"
ok "a project with none measured: null, no longest wait" "$(q '.projects.gone.waiting | [.merge.tasks, .merge.mean_hours, .largest]')" '[0,null,null]'
rw() { (cd "$A" && bash "$REPO/plugin/scripts/metrics-report.sh" "$@" 2>&1) | sed -n '/^## Waiting by project/,/^## Tasks/p'; }
ok "one table, one row per project, the highest mean named, never other" "$(rw | grep -c '^## Waiting by project$'):$(rw | grep '^| p |')" \
  "1:| p | 0.71h / 0h (17) | 0.48h / 0.25h (6) | 0.8h / 1h (5) | 2.29h / 2h (6) | 1.3h / 0.5h (5) | merge |"
ok "…? where none is measured" "$(rw | grep '^| gone |')" "| gone | 0h / 0h (1) | ? | ? | ? | ? | none |"
jq '.projects += ([range(0; 30) | {key: "x\(.)", value: {added: null, waiting: null}}] | from_entries)' "$AF" > "$TMP/e" && cp "$TMP/e" "$AF"
ok "…25 rows at most" "$(rw | grep -cE '^\| (p|gone|x[0-9]+) \|'):$(rw | grep -c '7 more projects not shown'):$(rw --project p | grep -c '| merge |$')" "25:1:1"

echo "== the waits: post-merge checks, a PR still settling or unread, a thawed entry that cannot be read =="
A="$TMP/waits2"; AT="$A/projects/p/tasks"; mkdir -p "$A/.loopd" "$AT"; echo '{}' > "$A/instance.config.json"; echo '{}' > "$A/.loopd/SNAPSHOT.json"; : > "$A/.loopd/log.md"
printf -- '---\ntype: Project\n---\n' > "$A/projects/p/project.md"; AF="$A/.loopd/METRICS.json"; AC="$A/.loopd/.pr-cache/example-user-007__widget__"
wpr 53 MERGED 00:00 07:00 10:15 "$HUMAN" '' "$GREEN, run(\"post\"; \"11:00\"; \"FAILURE\")"
wpr 54 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN, busy(\"post\")"
wpr 55 MERGED 00:00 07:00 10:15 "$HUMAN" '' "$GREEN"; wpr 56 MERGED 06:30 07:00 10:15 "$HUMAN" '' "$GREEN"
wpr 60 CLOSED 06:30 07:00 - "$HUMAN" '' "$GREEN, busy(\"post\")"; wt task-046-closed cancelled 02:00 06:00 - - "$U/60"
wt task-040-postfail done 02:00 06:00 11:00 - "$U/53"
wt task-041-settling done 02:00 06:00 11:00 - "$U/54"
wt task-042-oneunread done 02:00 06:00 11:00 'depends_on: [ "task-043", \047task-040\047 ] # quoted, see [a, b]' "$U/22, $U/56"
wt task-043-dep done 00:00 01:00 05:00 'depends_on:\n  - "task-040" # a block' "$U/55"
SOON=2026-10-01T12:00:00Z
calls; METRICS_NOW=$SOON METRICS_GH_MAX_PRS=4 bash "$M" "$A"
ok "a check failing after the merge is ignored: the waits stand" "$(w task-040-postfail)" '[0,0.25,1,2,7]'
ok "a check still running after the merge: null, and not frozen" "$(w task-041-settling):$(jq -c .checks_read "${AC}54.json")" '[0,null,null,null,null]:false'
ok "one PR read and one deferred by the cap: null, never the partial sum" "$(w task-042-oneunread)" '[4,null,null,null,null]'
ok "dependency: quoted entries and a comment with a list in it, then a block list" "$(jq -c '[.tasks["p/task-042-oneunread", "p/task-043-dep"].wait_dependency_hours]' "$AF")" '[4,1]'
jq '.statusCheckRollup[1] |= (.status = "COMPLETED" | .conclusion = "SUCCESS" | .completedAt = "2026-10-01T10:30:00Z")' "$GHFX/view-54.json" > "$TMP/e" && cp "$TMP/e" "$GHFX/view-54.json"
calls; METRICS_NOW=$SOON bash "$M" "$A"
ok "…once it ends after the merge it is ignored, and the entry freezes" "$(w task-041-settling):$(jq -c .checks_read "${AC}54.json")" '[0,0.25,1,2,0.5]:true'
ok "…and the deferred PR read: the sum over both" "$(w task-042-oneunread)" '[4,0.5,2,4,1]'
ok "a closed PR with a check still running settles at once" "$(jq -c .checks_read "${AC}60.json")" true
ok "other above the four waits is still never the named one" "$(jq -c '.projects.p.waiting | [.other.mean_hours > .merge.mean_hours, .largest]' "$AF")" '[true,"merge"]'
for n in 57 58; do jq 'del(.checks_read)' "${AC}55.json" > "${AC}$n.json"; done
echo 'GraphQL: Could not resolve to a PullRequest with the number of 57.' > "$GHFX/err-57"
echo "GraphQL: Could not resolve to a Repository with the name 'example-user-007/widget'." > "$GHFX/err-58"
wt task-044-thawed done 02:00 06:00 11:00 - "$U/57, $U/58"; wpr 59 OPEN 06:30 07:00 - '' '' "$GREEN"; wt task-045-open in-review 02:00 06:00 - - "$U/59"
calls; bash "$M" "$A"
ok "a thawed entry whose PR is gone freezes; a repo that does not resolve is counted; neither is stale" \
  "$(jq -c '[.checks_read, .thaw_failed]' "${AC}57.json" "${AC}58.json" | tr -d '\n'):$(jq -c '.projects.p.waiting.stale' "$AF")" '[true,null][null,1]:false'
GH_OFFLINE=1 bash "$M" "$A"
ok "…a run with no read succeeding counts nothing and is stale" "$(jq -c .thaw_failed "${AC}58.json"):$(jq -c '.projects.p.waiting.stale' "$AF")" "1:true"
bash "$M" "$A"; bash "$M" "$A"; calls; bash "$M" "$A"
ok "…after three failed reads it freezes: no call for either" "$(jq -c .thaw_failed "${AC}58.json"):$(grep -c 'pr view 5[78] ' "$GHFX/calls")" "3:0"

echo "== depends_on: metrics.sh and dispatchable-ready.sh load one grammar, lib/dep-list.awk, and read every form alike =="
A="$TMP/parity"; AT="$A/projects/p/tasks"; mkdir -p "$A/.loopd" "$AT"; echo '{}' > "$A/instance.config.json"; echo '{}' > "$A/.loopd/SNAPSHOT.json"; : > "$A/.loopd/log.md"
printf -- '---\ntype: Project\n---\n' > "$A/projects/p/project.md"; AF="$A/.loopd/METRICS.json"
wt task-001-dep done 00:00 00:30 01:00 - ""; wt 'task-002-a,b' done 00:00 00:30 01:00 - ""
wt task-f1 ready 02:00 04:00 - 'depends_on: [ "task-001", \047task-001-dep\047 ] # see [a, b]' ""
wt task-f2 ready 02:00 04:00 - 'depends_on: [ "task-001, x" ]' ""
wt task-f3 ready 02:00 04:00 - 'depends_on:\n  - task-001 # first\n\n  - "task-001-dep"' ""
wt task-f4 ready 02:00 04:00 - 'depends_on: [ task-001 # c, d ]\n  , task-099 ]' ""
wt task-f5 ready 02:00 04:00 - 'depends_on: [ "a]b" ]' ""
wt task-f6 ready 02:00 04:00 - 'depends_on: [\n  task-001,\n  "task-001-dep" ]' ""
wt task-f7 ready 02:00 04:00 - 'depends_on: task-001' ""
wt task-f8 ready 02:00 04:00 - 'depends_on: [ "/projects/p/tasks/task-002-a,b.md" ]' ""
wt task-f9 ready 02:00 04:00 - 'depends_on:\n  - task-001\nopen_questions:\n  - "Which way?"' ""
printf -- '---\ntype: Task\nstatus: draft\ndepends_on: [ task-001,\n---\n' > "$AT/task-f10.md"
wt task-f11 ready 02:00 04:00 - 'depends_on: task-001' ""
bash "$M" "$A"; DR="$(bash "$REPO/plugin/scripts/dispatchable-ready.sh" --instance "$A")"
PAR="f1:1 f2:0 f3:1 f4:0 f5:0 f6:1 f7:1 f8:1 f11:1 "
ok "dispatchable-ready.sh: met for the resolvable forms only" "$(for f in 1 2 3 4 5 6 7 8 11; do printf 'f%s:%s ' "$f" "$(printf '%s\n' "$DR" | grep -c "/task-f$f.md$")"; done)" "$PAR"
ok "dispatchable-ready.sh: open_questions right after a block depends_on holds the task" "$(printf '%s\n' "$DR" | grep -c '/task-f9.md$')" 0
ok "metrics.sh: a figure for the same forms, null for the rest" "$(for f in 1 2 3 4 5 6 7 8 11; do printf 'f%s:%s ' "$f" "$(jq -r --arg t "p/task-f$f" 'if .tasks[$t].wait_dependency_hours == null then 0 else 1 end' "$AF")"; done)" "$PAR"

echo "== the board switch =="
O="$TMP/off"; mkdir -p "$O/.loopd"; cp "$B/.loopd/log.md" "$O/.loopd/"; echo '{"board": false}' > "$O/instance.config.json"
echo '{}' > "$O/.loopd/SNAPSHOT.json"; bash "$M" "$O"
ok "board: false writes nothing" "$([ -e "$O/.loopd/METRICS.json" ] && echo written || echo none)" none
printf '{ "board":\n false, \n' > "$O/instance.config.json"; bash "$M" "$O"; rc=$?
ok "a config that does not parse but says board false: off, exit 0, nothing written" "$rc|$([ -e "$O/.loopd/METRICS.json" ] && echo written || echo none)" "0|none"
echo '{}' > "$O/instance.config.json"; rm "$O/.loopd/SNAPSHOT.json"; bash "$M" "$O"
ok "no SNAPSHOT.json writes nothing" "$([ -e "$O/.loopd/METRICS.json" ] && echo written || echo none)" none
ok "step 8 runs it beside write-snapshot.sh" "$(grep -c 'scripts/metrics\.sh \.' "$REPO/plugin/tick-steps/step-8-render.md")" 1
ok "only step 8 and the session hook's worker run it (no idle path)" \
  "$(cd "$REPO/plugin" && grep -rlE '(scripts|\$here)/metrics\.sh' --include='*.sh' --include='*.md' --include='*.ts' --include='*.json' . | grep -v '^./scripts/metrics\.sh$' | sort | tr '\n' ' ')" \
  "./scripts/refresh-state.sh ./tick-steps/step-8-render.md "

echo "== the atomic write =="
cp "$F" "$TMP/before.json"; mv "$B/.loopd/log.md" "$TMP/log.md"
bash "$M" "$B" 2>/dev/null; ok "an unreadable ledger exits 2" "$?" 2
ok "…and keeps the previous file" "$(cmp -s "$F" "$TMP/before.json" && echo kept)" kept
ok "…with no temp file left" "$(ls -a "$B/.loopd" | grep -c '^\.METRICS')" 0
mv "$TMP/log.md" "$B/.loopd/log.md"
mkdir "$TMP/nojq"; ln -s "$(command -v dirname)" "$TMP/nojq/dirname"
err="$(PATH="$TMP/nojq" "$BASH" "$M" "$B" 2>&1)"; rc=$?
ok "without jq: exit 2" "$rc" 2
ok "…a named error" "$(printf '%s' "$err" | grep -c 'jq not found')" 1
ok "…and the previous file kept" "$(cmp -s "$F" "$TMP/before.json" && echo kept)" kept
fails_kept() { # <label> — metrics.sh exits 2 and leaves the previous file
  bash "$M" "$B" 2>/dev/null; ok "$1: exit 2" "$?" 2
  ok "$1: previous file kept" "$(cmp -s "$F" "$TMP/before.json" && echo kept)" kept
}
cp "$B/instance.config.json" "$TMP/cfg.json"; echo '{ "board": ' > "$B/instance.config.json"
fails_kept "a config that does not parse"; cp "$TMP/cfg.json" "$B/instance.config.json"
echo '{ not json' > "$CLAUDE_CONFIG_DIR/plugins/store/loopd_broken.json"
fails_kept "a usage store that does not parse"; rm "$CLAUDE_CONFIG_DIR/plugins/store/loopd_broken.json"
chmod 000 "$T/task-003-other.md"
if [ -r "$T/task-003-other.md" ]; then echo "  SKIP  an unreadable task doc (running as root)"
else fails_kept "an unreadable task document"; fi
chmod 644 "$T/task-003-other.md"
bash "$M" "$B"; ok "the normal path still writes after each refusal" "$(cmp -s "$F" "$TMP/before.json" && echo same)" same

echo "== one run at a time =="
RUN="$B/.loopd/.metrics-run"
ok "the run directory ignores itself" "$(cat "$RUN/.gitignore")" '*'
ok "a finished run leaves no lock" "$([ -d "$RUN/lock" ] && echo held || echo free)" free
mkdir "$RUN/lock"; METRICS_LOCK_WAIT=0 fails_kept "a held run lock"
ok "…which the refused run leaves held" "$([ -d "$RUN/lock" ] && echo held || echo free)" held
( sleep 1; rmdir "$RUN/lock" ) & bash "$M" "$B"
ok "a lock released inside the wait: written" "$?:$(cmp -s "$F" "$TMP/before.json" && echo same)" 0:same
wait; mkdir "$RUN/lock"; touch -t 202001010000 "$RUN/lock"; : > "$RUN/failed"
METRICS_LOCK_WAIT=0 bash "$M" "$B"
ok "a lock older than 10 minutes is taken over, and released" "$?:$([ -d "$RUN/lock" ] && echo held || echo free)" 0:free
ok "a written file clears the hook's failure marker" "$([ -e "$RUN/failed" ] && echo marked || echo none)" none
mv "$RUN" "$TMP/run-real"; mkdir -p "$TMP/outside/lock"; touch -t 202001010000 "$TMP/outside/lock"; ln -s "$TMP/outside" "$RUN"
fails_kept "a symlinked run directory"
ok "…and nothing behind the link is written or removed" "$(ls -A "$TMP/outside" | tr '\n' ' ')" "lock "
rm "$RUN"; mv "$TMP/run-real" "$RUN"

echo "== the key allowlist =="
ALLOWED='pm_ticks ticks_without_row unknown tick_cost mean_hours loop rate reasons not_self_merged criteria gated
prs_named prs_read cr_reviewed_prs cr_findings cr_findings_per_pr first_round_merge_share x_rows_per_pr
schema_version generated_at dropped_records headline delegation_share tokens_per_merged_pr idle_tick_spend top_block_cause self_merge_rate
delegation source stale unit role_agent_tokens supervision_tokens share_role_agents by_role by_model dispatches measured tokens main_session label sessions
time tasks_reflected mean_draft_hours mean_queued_hours mean_in_flight_hours median_draft_hours median_queued_hours median_in_flight_hours median_hours mean_working_hours mean_waiting_hours projects_closed mean_project_open_days pr_open_to_merge_hours
supervision role_agents supervision_ticks supervision_ticks_measured merged_prs totals prs reflected_prs per_pr fix_rounds fix_rounds_per_pr
ticks idle_ticks idle_share tokens_measured unmeasured_share blocked_by_cause causes owner merge_gate holds stalled_agent rounds classifier_block usage_limit ci_flake top hours
late_concern_tasks owner_response answers needs_you_to_action_hours ready_pr_to_merge_hours self_merge quality
kb_efficiency citation_files sources_citing pr_records cited not_cited mean_tokens mean_rounds
tasks project status created promoted first_dispatch reflected dispatches_measured tokens_from draft_hours queued_hours in_flight_hours working_hours waiting_hours pr_opened pr_merged stall_count open_questions
projects state added closed open_days tasks_reflected periods ticks_measured tick_tokens dispatch_tokens idle_measured citations
pane rows value closed_projects closing_commits capped from
wait_dependency_hours wait_ci_hours wait_review_hours wait_merge_hours other_hours waiting dependency ci review merge other largest'
extra() { # <json> — keys outside ALLOWED; the keys of a by-id map are data, not fields
  jq -r --arg a "$ALLOWED" '
    def ks(m): if type == "object" then to_entries[] | (if m then empty else .key end),
        (.key as $k | .value | ks($k | IN("tasks", "projects", "periods", "by_role", "by_model", "not_self_merged")))
      elif type == "array" then .[] | ks(false) else empty end;
    ($a | split("\\s+"; null)) as $ok | [ks(false)] | unique | map(select(. as $k | $ok | index([$k]) | not)) | join(" ")' "$1"
}
ok "no key outside the documented set" "$(extra "$F")" ""
printf '%s\n' '{"delegation":{"home path":"/x"},"tasks":{"a/b":{"email":"e"}}}' > "$TMP/bad.json"
ok "…and the check can fail" "$(extra "$TMP/bad.json")" "email home path"
ok "no fixture home path in the file" "$(grep -c "$TMP" "$F")" 0

echo "== guard: wall time on a fixture sized to a real bundle =="
# Sized at refine: 1,093 open lines and 423 citation files. Budget: 5 s (measured ~0.3 s).
G="$TMP/sized"; mkdir -p "$G/.loopd/citations" "$G/projects"; echo '{}' > "$G/instance.config.json"; echo '{}' > "$G/.loopd/SNAPSHOT.json"
awk 'BEGIN { for (i = 0; i < 1100; i++) {
  d = sprintf("2026-%02d-%02dT%02d:00:00Z", 8 + int(i / 300), 1 + i % 28, i % 24)
  printf "* TICK %s by example-user-007 open: tick-%d · full walk\n", d, i
  if (i % 2) printf "* TICK %s by example-user-007 close: walked · usage tokens=%d tools=3 ms=900\n", d, 1000 + i
  else printf "* TICK %s by example-user-007 idle — fingerprint unchanged (tick-delta) · tick-%d\n", d, i } }' > "$G/.loopd/log.md"
for i in $(seq 1 425); do printf 'recorded: 2026-10-01\nKEPT finding-%d\n' "$i" > "$G/.loopd/citations/widget-pr-$i.txt"; done
mkdir -p "$G/.loopd/.pr-cache"
for p in $(seq 1 12); do mkdir -p "$G/projects/p$p/tasks"; for t in 1 2 3 4 5 6; do n=$((p * 10 + t))
  sed "s#/pull/7\$#/pull/$n#" "$T/task-001-done.md" > "$G/projects/p$p/tasks/task-00$t.md"
  jq -n --argjson n "$n" '{v: 1, checks_read: true, pr: {state: "MERGED", created_at: "2026-10-01T00:00:00Z", ready_at: "2026-10-01T01:00:00Z",
    merged_at: "2026-10-01T02:00:00Z"}, quality: {merged_at: "x", x_rows: "0", cr_findings: "\($n % 3)", qa_fail: "-"},
    rounds: {coderabbit: ($n % 2 + 1)}}' > "$G/.loopd/.pr-cache/example-user-007__widget__$n.json"; done; done
calls; TIMEFORMAT=%R; secs="$( { time bash "$M" "$G" >/dev/null 2>&1; } 2>&1 )"
ok "the sized fixture is what was measured" "$(jq -c '[.kb_efficiency.citation_files, .idle_tick_spend.ticks, (.tasks | length), .quality.merged_prs]' "$G/.loopd/METRICS.json")" '[425,1100,72,72]'
ok "…with a warm cache: 0 gh calls" "$(ncalls)" 0
# Budgets, measured 2026-11-26 on an M3 Pro: task-001 5 s (~0.3 s, no gh); task-004 5 s, warm cache (~0.6 s).
ok "metrics.sh within the 5 s warm-cache budget (took ${secs}s)" "$(awk -v s="$secs" 'BEGIN { print (s + 0 <= 5) ? "yes" : "no" }')" yes
ok "no python3 in metrics.sh" "$(grep -c python3 "$M")" 0

echo "== /loopd:metrics: metrics-report.sh reads METRICS.json and computes nothing =="
MR="$REPO/plugin/scripts/metrics-report.sh"
rep() { (cd "$1" && shift && bash "$MR" "$@" 2>&1); }
has() { printf '%s\n' "$1" | grep -cF -- "$2" | tr -d ' '; }
sugg() { printf '%s\n' "$1" | sed -n '/^## Suggested changes/,$p' | grep -E '^[0-9]+\. '; }
bash "$M" "$B"; cp "$F" "$TMP/report-before.json"
STUB="$TMP/stub"; mkdir -p "$STUB"
for t in gh git; do printf '#!/bin/sh\necho called >> "%s/stub-calls"\nexit 1\n' "$TMP" > "$STUB/$t"; chmod +x "$STUB/$t"; done
out="$(cd "$B" && PATH="$STUB:$PATH" bash "$MR" 2>&1)"; rc=$?
ok "with gh and git stubbed to fail: exit 0" "$rc" 0
ok "…neither stub was called" "$([ -e "$TMP/stub-calls" ] && echo called || echo never)" never
ok "…and METRICS.json's bytes are unchanged" "$(cmp -s "$F" "$TMP/report-before.json" && echo same)" same
ok "the headline prints METRICS.json's own string" "$(has "$out" '| 85% role agents | 3k |')" 1
ok "per-project table" "$(has "$out" '| gone | closed | 2026-10-01 | 2026-10-11 | 10d |')" 1
ok "per-task table" "$(has "$out" '| alpha/task-001-done | done | 2026-10-01 | 4k | 2 |')" 1
ok "blocked by cause, counted now" "$(has "$out" '| merge gate | 1 holds |')" 1
ok "source: none prints as named, never 0" "$(has "$out" '| owner response | Needs-you row to action | — source: none |')" 1
ok "unknown prints as named, never 0" "$(has "$out" '| alpha/task-002-live | in-progress | 2026-10-03 | ? unknown |')" 1
ok "KB efficiency is an estimate, not time saved" "$(has "$out" '## KB efficiency — an estimate, not measured time saved')" 1
ok "…and nothing claims time saved" "$(printf '%s\n' "$out" | grep -i 'time saved' | grep -vc 'not \(measured \)\{0,1\}time saved' | tr -d ' ')" 0
ok "a newly logged metric has no backfill" "$(has "$out" 'No backfill: a metric logged for the first time starts empty')" 1
ok "one month: the trend is omitted" "$(has "$out" 'Trend: omitted until three months exist (1 so far).')" 1
ok "one firing rule prints only that one" "$(sugg "$out")" \
  '1. Lengthen the `/loopd:dispatch` gap, or stop the loop between batches: half or more of the ticks found nothing to do. `idle_tick_spend.idle_share` = 83% (rule 1: ≥ 0.5)'
ok "the report is fresh after a full tick" "$(has "$out" '**Stale:**')" 0

V="$TMP/variant"; mkdir -p "$V/.loopd"; echo '{}' > "$V/instance.config.json"; echo '{}' > "$V/.loopd/SNAPSHOT.json"; cp "$B/.loopd/log.md" "$V/.loopd/"
variant() { jq "$1" "$TMP/report-before.json" > "$V/.loopd/METRICS.json"; }
variant '.idle_tick_spend.idle_share = 0.9 | .delegation.share_role_agents = 0.25 | .tokens.merged_prs.fix_rounds_per_pr = 1
  | .blocked_by_cause.causes.owner.tasks = 6 | .time.mean_queued_hours = 48 | .tokens.stale = true'
out="$(rep "$V")"
ok "five rules fire, three print, ties to the lower rule" "$(sugg "$out" | sed 's/.*(rule \([0-9]\).*/\1/' | tr '\n' ' ')" "2 4 6 "
ok "each names its metric and value" "$(sugg "$out" | grep -c '`[a-z_.]*` = [0-9]')" 3
ok "a stale family is marked" "$(has "$out" '| tokens (stale) | supervision / role agents |')" 1
variant '.delegation.share_role_agents = null | .idle_tick_spend.idle_share = {"source": "none"} | .tokens.merged_prs.fix_rounds_per_pr = null'
ok "unknown and source none never fire a rule" "$(has "$(rep "$V")" 'No rule fired on these figures.')" 1
variant '.generated_at = "2026-09-30T00:00:00Z"'
out="$(rep "$V")"
ok "older than the last full tick: stale, recomputed by the next session turn" \
  "$(has "$out" '**Stale:** these figures were generated before the last full tick (2026-10-01T01:00:00Z). The next session turn on this bundle recomputes them; PR figures refresh on the next tick that changes something.')" 1
mkdir -p "$V/.loopd/.metrics-run"; echo 2026-10-01T01:00:00Z > "$V/.loopd/.metrics-run/attempt"
ok "…already attempted for that tick: no session-turn promise" \
  "$(has "$(rep "$V")" 'The recompute for that tick has already been made; they refresh on the next tick that changes something.')$(has "$(rep "$V")" 'next session turn')" 10
echo 'exit 2 close 2026-10-01T01:00:00Z' > "$V/.loopd/.metrics-run/failed"
ok "…and failed: the exit code, no session-turn promise" \
  "$(has "$(rep "$V")" 'The recompute for that tick failed (exit 2) and is not retried on a session turn')$(has "$(rep "$V")" 'next session turn on this bundle recomputes')" 10
echo 2026-09-01T01:00:00Z > "$V/.loopd/.metrics-run/attempt"
ok "…a failure for an older tick still promises the next turn" "$(has "$(rep "$V")" 'The next session turn on this bundle recomputes them')" 1
rm -r "$V/.loopd/.metrics-run"
variant '.generated_at = "2026-10-01T01:30:00Z"'
ok "a later IDLE line is not a refresh" "$(has "$(rep "$V")" '**Stale:**')" 0
variant '.periods = {"2026-08": {"tick_tokens": 1000, "dispatch_tokens": 0, "idle_ticks": 1, "merged_prs": 0},
  "2026-09": {"tick_tokens": 2000, "dispatch_tokens": 5000, "idle_ticks": 2, "merged_prs": 1},
  "2026-10": {"tick_tokens": 3000, "dispatch_tokens": 9000, "idle_ticks": 0, "merged_prs": 2}}'
ok "three months: a short trend" "$(has "$(rep "$V")" 'tick tokens 1k → 2k → 3k · dispatch tokens 0 → 5k → 9k')" 1
ok "--since by month, a day selects its month" "$(rep "$V" --since 2026-09-15 | grep -cE '^\| 2026-(08|09|10) ' | tr -d ' ')" 2
ok "…two months: the trend is omitted" "$(has "$(rep "$V" --since 2026-09)" 'omitted until three months exist (2 so far)')" 1
ok "…task rows by month too (a day keeps its whole month)" "$(rep "$B" --since 2026-10-04 | grep -c '^| alpha/' | tr -d ' ')" 3
ok "a future month prints empty tables" "$(has "$(rep "$B" --since 2099-01)" '| none in this selection |')" 2
out="$(rep "$B" --project gone)"
ok "--project narrows projects" "$(printf '%s\n' "$out" | grep -cE '^\| (alpha|gone) \| (live|closed)' | tr -d ' ')" 1
ok "…and tasks (a removed project has none)" "$(printf '%s\n' "$out" | grep -c '^| alpha/' | tr -d ' ')" 0
ok "…and leaves suggestions bundle-wide" "$(sugg "$out" | grep -c 'rule 1')" 1
for bad in "--project nope" "--project ../x" "--since 2026-13" "--since yesterday" "--since" "--verbose"; do
  # shellcheck disable=SC2086
  rep "$B" $bad >/dev/null; ok "invalid input exits 3: $bad" "$?" 3
done
ok "an unknown slug is named" "$(has "$(rep "$B" --project nope)" "no project 'nope'")" 1

variant '.tasks = ([range(0; 200)] | map({key: "alpha/task-\(.)", value: {project: "alpha", status: "done", created: "2026-10-01T00:00:00Z"}}) | from_entries)
  | .tasks["alpha/task-x"] = {project: "alpha", status: "a\u001b[2Jb|c", created: "2026-10-02T00:00:00Z"}'
out="$(rep "$V")"
ok "the report is bounded" "$(printf '%s\n' "$out" | awk 'END { print (NR <= 160) ? "yes" : "no (" NR " lines)" }')" yes
ok "…and names what it cut" "$(has "$out" '… 176 more tasks not shown')" 1
ok "…and control characters and pipes never reach it" "$(printf '%s\n' "$out" | grep -c "$(printf '\033')\|a\[2Jb|c" | tr -d ' ')" 0

echo '{"board": false}' > "$V/instance.config.json"
out="$(rep "$V")"; rc=$?
ok "board false: metrics off, exit 0" "$rc" 0
ok "…naming the on switch" "$(has "$out" 'Metrics are off: "board": false in instance.config.json')" 1
printf '{ "board":\n false, \n' > "$V/instance.config.json"; out="$(rep "$V")"; rc=$?
ok "a config that does not parse but says board false: metrics off, exit 0" \
  "$rc$(has "$out" 'Metrics are off: "board": false in instance.config.json')" 01
echo '{ "org": ' > "$V/instance.config.json"; out="$(rep "$V")"; rc=$?
ok "a config that does not parse, no board key, SNAPSHOT.json present: exit 2, named" \
  "$([ -f "$V/.loopd/SNAPSHOT.json" ] && echo on)|$rc|$(has "$out" 'cannot parse instance.config.json')" "on|2|1"
echo '{}' > "$V/instance.config.json"; rm "$V/.loopd/SNAPSHOT.json"; out="$(rep "$V")"; rc=$?
ok "no SNAPSHOT.json with a METRICS.json left behind: off, exit 0, no figures" \
  "$rc$(has "$out" 'Metrics are off: no .loopd/SNAPSHOT.json')$(has "$out" '## ')" 010
echo '{}' > "$V/.loopd/SNAPSHOT.json"
echo '{}' > "$V/instance.config.json"; rm "$V/.loopd/METRICS.json"
echo '{}' > "$V/.loopd/SNAPSHOT.json"; out="$(rep "$V")"; rc=$?
ok "absent METRICS.json, board on: not computed yet, exit 0" "$rc$(has "$out" 'Metrics are not computed yet: no .loopd/METRICS.json. The next session turn on this bundle computes them')$(has "$out" 'Metrics are off')" 010
tk="$(. "$REPO/plugin/scripts/bundle-paths.sh" && ab_last_full_tick "$V/.loopd/log.md")"; mkdir -p "$V/.loopd/.metrics-run"; echo "${tk:-none}" > "$V/.loopd/.metrics-run/attempt"
out="$(rep "$V")"
ok "…already attempted for the newest full tick: the next full tick, not the next turn" \
  "$(has "$out" 'the run for the newest full tick has already been made. The next full tick computes them.')$(has "$out" 'next session turn')" 10
echo "exit 2 close ${tk:-none}" > "$V/.loopd/.metrics-run/failed"; out="$(rep "$V")"
ok "…and failed: the exit code, the next full tick" \
  "$(has "$out" 'the run for the newest full tick failed (exit 2). It is not retried on a session turn; the next full tick computes them.')$(has "$out" 'next session turn on this bundle computes')" 10
rm -r "$V/.loopd/.metrics-run"
rm "$V/.loopd/SNAPSHOT.json"; out="$(rep "$V")"; rc=$?
ok "…and with no SNAPSHOT.json: metrics off, exit 0" "$rc$(has "$out" 'Metrics are off: no .loopd/SNAPSHOT.json. They follow the board switch: that file present turns them on.')" 01
echo '{}' > "$V/.loopd/SNAPSHOT.json"
named() { # <label> <want-substring> — exit 4 with a named error
  out="$(rep "$V")"; ok "$1: exit 4" "$?" 4; ok "…named" "$(has "$out" "metrics-report: .loopd/METRICS.json $2")" 1; }
: > "$V/.loopd/METRICS.json"; named "a zero-byte file" "is empty"
head -c 300 "$TMP/report-before.json" > "$V/.loopd/METRICS.json"; named "a truncated file" "is truncated or not JSON"
variant '.schema_version = 9'; named "an unknown schema" 'has an unknown schema_version 9'
variant 'del(.periods)'; named "a missing section" "is missing a section of schema 8"
variant '.'; out="$(cd "$V" && PATH="$TMP/nojq" "$BASH" "$MR" 2>&1)"; rc=$?
ok "without jq: exit 2 and a named error" "$rc $(has "$out" 'jq not found')" "2 1"
ok "metrics-report.sh never uses python3" "$(grep -c python3 "$MR" | tr -d ' ')" 0

echo "== --window: tokens per merged PR for tasks reflected in [from, to) =="
WB="$TMP/window"; mkdir -p "$WB/.loopd"; echo '{}' > "$WB/instance.config.json"
jq -n '{generated_at: "2026-12-12T07:10:52Z", tasks: {
  "p1/task-001": {project: "p1", reflected: "2026-12-08T15:02:25Z", tokens: 20000000, tokens_from: "total", merged_prs: 40, fix_rounds: 1},
  "p2/task-001": {project: "p2", reflected: "2026-12-12T07:09:59Z", tokens: 7349372, tokens_from: "total", merged_prs: 14, fix_rounds: 3},
  "p1/task-002": {project: "p1", reflected: "2026-12-10T00:00:00Z", tokens: 500, tokens_from: "dispatch", merged_prs: 1, fix_rounds: 0},
  "p1/task-003": {project: "p1", reflected: "2026-12-12T07:10:00Z", tokens: 999, tokens_from: "total", merged_prs: 1, fix_rounds: 0},
  "p1/task-004": {project: "p1", reflected: null, tokens: 999, tokens_from: "total", merged_prs: null, fix_rounds: null},
  "p3/task-001": {project: "p3", reflected: "2026-12-05T00:00:00Z", tokens: 11893467, tokens_from: "total", merged_prs: 32, fix_rounds: 18}}}' \
  > "$WB/.loopd/METRICS.json"
before="$(cksum < "$WB/.loopd/METRICS.json")"
out="$(bash "$M" --window 2026-12-08T15:02:25Z 2026-12-12T07:10:00Z "$WB")"; rc=$?
ok "--window after: 27,349,372 over 54 PRs, from in and to out" "$rc $(head -n1 <<<"$out")" \
  "0 window from=2026-12-08T15:02:25Z to=2026-12-12T07:10:00Z reflected=3 unmeasured=1 tasks=2 merged_prs=54 tokens=27349372 tokens_per_merged_pr=506470 fix_rounds=4 generated_at=2026-12-12T07:10:52Z"
ok "--window: one line per project, largest tokens first" "$(sed -n '2,$p' <<<"$out" | tr '\n' '|')" \
  "project p1 tasks=1 merged_prs=40 tokens=20000000 tokens_per_merged_pr=500000 fix_rounds=1|project p2 tasks=1 merged_prs=14 tokens=7349372 tokens_per_merged_pr=524955 fix_rounds=3|"
ok "--window before: 11,893,467 over 32 PRs" \
  "$(out="$(bash "$M" --window 2026-12-04T22:54:50Z 2026-12-08T15:02:25Z "$WB")"; sed -n 1p <<<"$out" | tr ' ' '\n' | grep -E '^(tasks|merged_prs|tokens_per_merged_pr)=' | tr '\n' ' ')" \
  "tasks=1 merged_prs=32 tokens_per_merged_pr=371671 "
ok "--window: an empty window prints - for the ratio" \
  "$(bash "$M" --window 2026-01-01 2026-01-02 "$WB" | tr ' ' '\n' | grep '^tokens_per_merged_pr=')" "tokens_per_merged_pr=-"
ok "--window writes nothing: METRICS.json unchanged, no run dir" "$(cksum < "$WB/.loopd/METRICS.json") $([ -e "$WB/.loopd/.metrics-run" ] && echo run || echo none)" "$before none"
ok "--window: a bad date is a usage error, exit 3" "$(bash "$M" --window yesterday 2026-01-02 "$WB" >/dev/null 2>&1; echo $?)" 3
rm "$WB/.loopd/METRICS.json"
ok "--window: no METRICS.json is exit 2, never a zero" "$(bash "$M" --window 2026-01-01 2026-01-02 "$WB" 2>/dev/null; echo "rc=$?")" "rc=2"

echo
echo "metrics.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
