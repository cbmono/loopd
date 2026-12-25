#!/usr/bin/env bash
# plugin/scripts/merge-queue.sh against a `gh` stub: hold, clear and unknown, loopd's own
# tests.yml, every false clear QA found on #493, the D3 bound under --pr, the reason the mark
# keeps (stripped and bounded), tick-delta.sh's DELTA for a held mark and the merge-row warning
# build-awaiting.sh renders.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/merge-queue.sh"
. "$REPO/plugin/scripts/bundle-paths.sh"
command -v jq >/dev/null 2>&1 || { echo "merge-queue.test: jq is required by the gh stub" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/merge-queue.XXXXXX")" || { echo "merge-queue.test: mktemp -d failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

# The stub answers from $FIX: workflows.json, files/<name> (at.<ref>/<name> instead, when that
# directory exists), runs.<status>.json, jobs.<run id> (a job count, else 1); *.fail breaks a
# call, branch.missing 404s the branch, gone.<b> 404s branch <b>, fail.<b> breaks it. calls logs each URL.
BIN="$TMP/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
[ "$1" = api ] || exit 1; shift
filter="."; url=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -H) shift 2 ;; --paginate) shift ;; *) url="$1"; shift ;; esac
done
printf '%s\n' "$url" >> "$FIX/calls"
case "$url" in
  */actions/workflows) [ -e "$FIX/workflows.fail" ] && { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
                       jq -r "$filter" "$FIX/workflows.json" ;;
  */actions/runs/*/jobs) id="${url%/jobs}"; id="${id##*/}"
                [ -e "$FIX/jobs.fail" ] && { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
                printf '{"total_count":%s}' "$(cat "$FIX/jobs.$id" 2>/dev/null || echo 1)" | jq -r "$filter" ;;
  */branches/*) b="${url##*/branches/}"
                [ -e "$FIX/fail.$b" ] && { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
                [ -e "$FIX/branch.missing" ] || [ -e "$FIX/gone.$b" ] && { echo "gh: Branch not found (HTTP 404)" >&2; exit 1; }; echo '{}' ;;
  */contents/*) f="${url#*/contents/}"; ref="${f#*\?ref=}"; d="$FIX/files"; [ -d "$FIX/at.$ref" ] && d="$FIX/at.$ref"
                f="$d/$(basename "${f%%\?*}")"
                [ -e "$f.fail" ] && { echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
                [ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }; cat "$f" ;;
  */actions/runs\?status=*) st="${url#*status=}"; st="${st%%&*}"
                [ -e "$FIX/runs.fail" ] && { echo "gh: Bad credentials (HTTP 401)" >&2; exit 1; }
                [ -f "$FIX/runs.$st.json" ] || exit 0; jq -r "$filter" "$FIX/runs.$st.json" ;;
  *) exit 1 ;;
esac
EOS
chmod +x "$BIN/gh"

fixture() { # <name> -> sets FIX, a repo with loopd's own tests.yml and no runs
  FIX="$TMP/$1"; mkdir -p "$FIX/files"; export FIX
  cp "$REPO/.github/workflows/tests.yml" "$FIX/files/tests.yml"
  printf '{"workflows":[{"path":".github/workflows/tests.yml","state":"active"}]}\n' > "$FIX/workflows.json"
}
ago() { date -u -v-"$1"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 hours ago" +%Y-%m-%dT%H:%M:%SZ; }
AGO2H="$(ago 2)"
STALE=2026-01-01T00:00:00Z
run() { # <status> <id> <event> <branch> [pr] [file] [head_sha] [head repo] [created_at] [run_started_at, - omits it] -> appends a run
  local f="$FIX/runs.$1.json" pr="[]" c="${9:-$AGO2H}"; local s="${10:-$c}"
  [ -n "${5:-}" ] && pr="[{\"number\":$5,\"base\":{\"ref\":\"main\"}}]"
  [ -f "$f" ] || printf '{"workflow_runs":[]}' > "$f"
  jq --argjson r "{\"id\":$2,\"path\":\".github/workflows/${6:-tests.yml}\",\"event\":\"$3\",\"head_branch\":\"$4\",\"head_sha\":\"${7:-run$2}\",\"status\":\"$1\",\"head_repository\":{\"full_name\":\"${8:-example-org/example-repo}\"},\"created_at\":\"$c\",\"run_started_at\":\"$s\",\"pull_requests\":$pr,\"html_url\":\"https://github.com/example-org/example-repo/actions/runs/$2\"}" \
    '.workflow_runs += [$r] | if $s == "-" then .workflow_runs[-1] |= del(.run_started_at) else . end' --arg s "$s" "$f" > "$f.n" && mv "$f.n" "$f"
}
mq() { PATH="$BIN:$PATH" bash "$SH" example-org/example-repo main "$@" 2>&1; }
rc() { mq "$@" >/dev/null; echo $?; }
grp() { mq | sed -n "s/^hold: group '\([^']*\)'.*/\1/p"; }

echo "== loopd's own tests.yml: group keyed by branch, cancel-in-progress: true =="
fixture own
ok "no run pending is clear (exit 0)"                       "$(rc)" 0
run in_progress 11 pull_request feat-x 5
ok "a PR run in progress is another group: clear"           "$(rc)" 0
run in_progress 12 push main
ok "a main push run in progress holds (exit 1)"             "$(rc)" 1
out="$(mq)"
ok "…naming the group"                                      "$(grep -c "group 'tests-Tests-refs/heads/main'" <<<"$out")" 1
ok "…and the run"                                           "$(grep -c 'run 12 (Tests, in_progress, push on main)' <<<"$out")" 1
ok "…and the merge-row token"                               "$(grep -cx 'merge-row: ##mq1 main tests-Tests-refs/heads/main' <<<"$out")" 1

echo "== queued, waiting and pending hold too =="
for st in queued waiting pending; do
  fixture "$st"; run "$st" 21 push main
  ok "a $st main run holds"                                 "$(rc)" 1
done

echo "== what a push to main does not start never holds =="
fixture other
sed 's/branches: \[main\]/branches: [release]/' "$REPO/.github/workflows/tests.yml" > "$FIX/files/tests.yml"
run in_progress 31 push release
ok "a workflow whose push filter excludes main is clear"    "$(rc)" 0
fixture headref
cat > "$FIX/files/tests.yml" <<'YML'
name: CI
on:
  push:
    branches:
      - main
      - 'release/**'
  pull_request:
jobs:
  build:
    runs-on: ubuntu-latest
    concurrency:
      group: ci-${{ github.head_ref || github.run_id }}
      cancel-in-progress: true
    steps:
      - run: |
          echo "group: not-a-key"
YML
run in_progress 41 push main
run in_progress 42 pull_request feat-y 6
ok "a job-level head_ref || run_id group never collides"    "$(rc)" 0

echo "== unknown: an unevaluable group, a gh failure =="
fixture actor
sed 's/\${{ github.ref }}/${{ github.actor }}/' "$REPO/.github/workflows/tests.yml" > "$FIX/files/tests.yml"
ok "a group expression bash cannot evaluate is exit 2"      "$(rc)" 2
ok "…naming it"                                             "$(mq | grep -c "^unknown: .*github.actor }}' — bash cannot evaluate it")" 1
fixture fnc
sed "s/\${{ github.ref }}/\${{ format('{0}', github.ref) }}/" "$REPO/.github/workflows/tests.yml" > "$FIX/files/tests.yml"
run in_progress 52 push main
ok "format('{0}', github.ref) is evaluated: hold"           "$(rc)$(grp)" 1tests-Tests-refs/heads/main
fixture ghwf; : > "$FIX/workflows.fail"
ok "gh failing to list the workflows is exit 2"             "$(rc)" 2
ok "…with a merge-row token naming the reason"              "$(mq | grep -c '^merge-row: ##mq2 gh could not list the workflows')" 1
fixture ghruns; : > "$FIX/runs.fail"
ok "gh failing to list the runs is exit 2"                  "$(rc)" 2
fixture fork; run in_progress 51 pull_request feat-z
ok "a run whose group needs a missing PR number is unknown" "$(rc)" 2

echo "== the cond && x || y ternary: evaluated case-insensitively, anything else unknown =="
tern() { # <name> <group> -> a fixture whose only workflow sets that concurrency group
  fixture "$1"
  printf 'name: CI\non:\n  push:\n    branches: [main]\n  pull_request:\n  pull_request_target:\nconcurrency:\n  group: %s\njobs:\n  b:\n    runs-on: x\n' "$2" > "$FIX/files/tests.yml"
}
IDIOM="grp-\${{ github.event_name == 'pull_request' && github.event.pull_request.number || github.ref }}"
tern idiom "$IDIOM"; run in_progress 101 push main
ok "the idiom under push is grp-refs/heads/main: hold"      "$(rc)$(grp)" 1grp-refs/heads/main
tern idiompr "$IDIOM"; run in_progress 102 pull_request feat-x 5
ok "a pull_request run's PR-number group: clear"            "$(rc)" 0
tern idiomprt "$IDIOM"; run in_progress 103 pull_request_target feat-x 5
ok "a pull_request_target run on main: hold"                "$(rc)$(grp)" 1grp-refs/heads/main
tern case "c-\${{ github.event_name == 'PUSH' && 'p' || 'q' }}"; run in_progress 104 push main
ok "== compares case-insensitively"                         "$(grp)" c-p
tern ne "c-\${{ github.event_name != 'pull_request' && 'p' || 'q' }}"; run in_progress 105 push main
ok "!= takes the middle when it differs"                    "$(grp)" c-p
tern fall "c-\${{ github.event_name == 'push' && github.head_ref || github.ref }}"; run in_progress 106 push main
ok "an empty middle falls through to the right"             "$(grp)" c-refs/heads/main
tern nopr "$IDIOM"; run in_progress 107 pull_request feat-z
ok "a pull_request run with no PR number: unknown"          "$(rc)" 2
tern nobase "c-\${{ github.base_ref == 'main' && 'p' || github.ref }}"; run in_progress 108 pull_request feat-z
ok "a comparison on an unknown base_ref: unknown"           "$(rc)" 2
tern prnum "c-\${{ github.event.pull_request.number == '5.0' && 'main' || github.ref_name }}"; run in_progress 109 pull_request feat-x 5
ok "a comparison on a PR number (GitHub coerces it): unknown" "$(rc)" 2
for e in "github.event_name == 'a&&b' && 'p' || 'q'" "github.event_name == 'a||b' && 'p' || 'q'" \
  "github.event_name = 'push' && 'p' || 'q'" \
  "github.event_name == 'push' && !github.head_ref || 'q'" "'it''s' || github.ref"; do
  tern odd "c-\${{ $e }}"
  ok "unknown: ${e:0:52}"                                   "$(mq | grep -c "^unknown: .* — bash cannot evaluate it")" 1
done
tern paren "c-\${{ (github.event_name == 'push') && 'p' || 'q' }}"; run in_progress 110 push main
ok "a parenthesised comparison is evaluated"                "$(rc)$(grp)" 1c-p

echo "== a multi-trigger ci.yml: each run is evaluated in its own event =="
ci() { # <name> -> a fixture whose only workflow is that ci.yml
  fixture "$1"; printf '{"workflows":[{"path":".github/workflows/ci.yml","state":"active"}]}\n' > "$FIX/workflows.json"
  cat > "$FIX/files/ci.yml" <<'YML'
name: CI
on:
  push:
    branches: [main]
  pull_request:
  schedule:
    - cron: '0 3 * * *'
  workflow_dispatch:
concurrency:
  group: ${{ github.workflow }}-${{ (github.event_name == 'schedule' || github.event_name == 'workflow_dispatch') && format('{0}-{1}', github.event_name, github.ref) || github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
jobs:
  build:
    runs-on: ubuntu-latest
YML
}
ci ci; ok "no run: clear, one group"                        "$(rc)$(mq | grep -c '^clear: 1 group(s)')" 01
run in_progress 120 pull_request feat-x 5 ci.yml; run in_progress 121 schedule main "" ci.yml
run queued 122 workflow_dispatch main "" ci.yml
ok "a pull_request, a schedule and a dispatch run: clear"   "$(rc)" 0
run in_progress 123 push main "" ci.yml
ok "…and a push run on main holds in CI-refs/heads/main"    "$(rc)$(grp)" 1CI-refs/heads/main
ci cinopr; run in_progress 124 pull_request feat-z "" ci.yml
ok "a pull_request run with no PR number: unknown"          "$(rc)" 2
joins() { # <run group> <event> <branch> [<pr>] -> what a push that joins that literal group answers
  ci "joins-$2"; mkdir -p "$FIX/at.main"; printf 'name: L\non: push\nconcurrency: %s\n' "$1" > "$FIX/at.main/ci.yml"
  run in_progress 125 "$2" "$3" "${4:-}" ci.yml; grp
}
ok "the pull_request run's group is CI-5"                   "$(joins CI-5 pull_request feat-x 5)" CI-5
ok "the schedule run's is CI-schedule-refs/heads/main"      "$(joins CI-schedule-refs/heads/main schedule main)" CI-schedule-refs/heads/main

echo "== operators, format() and an absent event payload on a push =="
n=0
while IFS='~' read -r want e; do
  n=$((n + 1)); tern "val$n" "c-\${{ $e }}"; run in_progress 130 push main
  ok "c-$want: ${e:0:56}"                                   "$(rc)$(grp)" "1c-$want"
done <<'EOS'
q~github.event_name == 'a' && 'p' || github.event_name == 'b' && 'p' || 'q'
x~'x' || github.head_ref && 'y'
y~('x' || github.head_ref) && 'y'
main~github.event_name != 'schedule' && github.event_name != 'release' && github.ref_name || 'q'
push/main/push~format('{0}/{1}/{0}', github.event_name, format('{0}', github.ref_name)) || 'q'
-main~format('{0}-{1}', github.event.pull_request.number, github.ref_name)
main~github.event.issue.number || github.event.inputs.env || github.ref_name
main~github.event_name == 'release' && github.actor || github.ref_name
EOS
tern dispatch "c-\${{ github.event.inputs.env || github.ref_name }}"; run in_progress 131 push feat-d
ok "a push run elsewhere reads the event payload as empty: clear" "$(rc)" 0
run in_progress 132 workflow_dispatch feat-d
ok "a dispatch run's github.event.inputs is unknown, never empty" "$(rc)" 2
tern runid "c-\${{ github.event_name == 'push' && 'p' || format('{0}', github.run_id) == '133' && 'p' || 'q' }}"
run in_progress 133 pull_request feat-x 5
ok "a run's formatted github.run_id compared is unknown, never false" "$(rc)" 2

echo "== a result that is no string, or anything outside the subset: unknown, never a group =="
for e in "github.event_name == 'pull_request' && github.head_ref" "github.event_name == 'push'" \
  "github.event_name == 'push' || 'q'" "format('{0}', github.event_name == 'push')" "fromJSON('[\"a\"]')" \
  "github.ref || fromJSON('1')" "format('{1}', github.ref)" "format('{0:x}', github.ref)" "format('{0', github.ref)" \
  "format('{0}', github.ref" "(github.ref" "github.ref)" "github.ref github.ref" "github.ref ||" "" "'a' 'b'" \
  "github.event.head_commit.id || 'q'" "github.event.ref || 'q'" "github.actor && 'p' || 'q'" "github.actor == 'a' && 'p' || 'q'" \
  "github.event_name == true && 'p' || 'q'" "github.event.pull_request.number == '' && 'p' || 'q'" \
  "format('{0}', github.run_attempt) == '1' && 'p' || 'q'" "format('{0}', github.run_id) == '1' && 'p' || 'q'" "format('{0}-{1}', github.workflow, github.run_attempt)" "github.ref < 'a'" "github['ref']"; do
  tern out "c-\${{ $e }}"
  ok "unknown: ${e:0:56}"                                   "$(rc)$(mq | grep -c "^unknown: .* — bash cannot evaluate it")" 21
done

echo "== a queued or requested run with no jobs, started over an hour ago, is skipped on any branch; any doubt keeps it =="
ghosted() { PATH="$BIN:$PATH" bash "$SH" example-org/example-repo main 2>&1 >/dev/null | grep -c "^merge-queue: skipped run $1 ($2, no jobs, over 1 hour)$"; }
jobcalls() { grep -c '/jobs$' "$FIX/calls"; }
fixture ghost; run queued 81 pull_request pane-gone; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.81"
ok "jobless, branch gone: skipped, clear (exit 0)"          "$(rc)" 0
ok "…named once on stderr, with its run id"                 "$(ghosted 81 queued)" 1
ok "…and not on stdout"                                     "$(PATH="$BIN:$PATH" bash "$SH" example-org/example-repo main 2>/dev/null | grep -c skipped)" 0
echo 1 > "$FIX/jobs.81"
ok "jobs, branch gone: unknown (exit 2)"                    "$(rc)" 2
ok "…naming the run's group as today"                       "$(mq | grep -c "^unknown: run 81 (.github/workflows/tests.yml, queued): its group")" 1
fixture ghostbranch; run queued 82 pull_request pane-here; echo 0 > "$FIX/jobs.82"
ok "jobless, branch present: clear"                         "$(rc)" 0
fixture ghostjobsfail; run queued 83 pull_request pane-gone; : > "$FIX/gone.pane-gone"; : > "$FIX/jobs.fail"
ok "the jobs lookup failing: unknown"                       "$(rc)" 2
fixture ghostbrfail; run queued 84 pull_request pane-gone; : > "$FIX/fail.pane-gone"; echo 0 > "$FIX/jobs.84"
ok "a failing branch lookup is never asked: clear"          "$(rc)" 0
fixture ghostodd; run queued 88 pull_request 'pane?x'; : > "$FIX/gone.pane?x"; echo 0 > "$FIX/jobs.88"
ok "a branch name a URL would mangle: clear"                "$(rc)" 0
fixture ghostfork; run queued 89 pull_request pane-gone "" "" "" someone/fork; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.89"
ok "a run from a fork is a ghost too: clear"                "$(rc)" 0
fixture ghostfresh; run queued 90 pull_request pane-gone "" "" "" "" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.90"
ok "a run queued under an hour ago: unknown"                "$(rc)" 2
fixture ghostdots; run queued 91 pull_request 'a/../b'; mkdir "$FIX/gone.a"; : > "$FIX/b"; echo 0 > "$FIX/jobs.91"
ok "a branch name with ..: clear"                           "$(rc)" 0
fixture ghostboth; printf 'name: CI\non: push\njobs:\n  a:\n    runs-on: x\n    concurrency: ci-${{ github.ref }}\n  b:\n    runs-on: x\n    concurrency: ci-refs/heads/main\n' > "$FIX/files/tests.yml"
run queued 92 pull_request pane-gone; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.92"
ok "a skipped run's other group no longer holds: clear"     "$(rc)" 0
ok "…its jobs asked once for both groups"                   "$(jobcalls)" 1
fixture ghostrunning; run in_progress 85 pull_request pane-gone; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.85"
ok "in progress, jobless, branch gone: unknown"             "$(rc)" 2
fixture ghostcalls; run queued 81 pull_request pane-gone; : > "$FIX/gone.pane-gone"; echo 0 > "$FIX/jobs.81"; rc >/dev/null
ok "the stub logs the ghost's one lookup (jobs, no branch)" "$(grep -c -e '/jobs$' -e '/branches/pane-gone$' "$FIX/calls")" 1
fixture evalcalls; run queued 86 pull_request feat-q 9; run queued 87 push feat-r
ok "every run evaluates: clear"                             "$(rc)" 0
ok "…and no jobs or branch lookup beyond main's"            "$(grep -v '/branches/main$' "$FIX/calls" | grep -c -e '/jobs$' -e '/branches/')" 0
for st in queued requested; do
  fixture "ghostmain$st"; run "$st" 93 push main; echo 0 > "$FIX/jobs.93"
  ok "a jobless $st main run started 2 hours ago: clear"    "$(rc)" 0
  ok "…with no ##mq1 line"                                  "$(mq | grep -c '##mq1')" 0
  ok "…named once on stderr"                                "$(ghosted 93 "$st")" 1
done
for n in 0 1; do
  fixture "ghost404$n"; run queued 94 push main "" gone.yml; echo "$n" > "$FIX/jobs.94"
  ok "a $n-job run whose workflow file 404s: exit $((n * 2))"  "$(rc)" $((n * 2))
  fixture "ghostcall$n"; mkdir "$FIX/at.r95"
  printf 'name: CI\non: push\njobs:\n  call:\n    uses: ./.github/workflows/shared.yml\n' > "$FIX/at.r95/tests.yml"
  run queued 95 push main "" "" r95; echo "$n" > "$FIX/jobs.95"
  ok "a $n-job run calling an unreadable workflow: exit $((n * 2))" "$(rc)" $((n * 2))
done

echo "== real holds stay: a job, under an hour, no start time, a running status, a failed lookup =="
fixture ghostjob; run queued 96 push main
ok "a queued run with a job, started 2 hours ago: hold"     "$(rc)" 1
fixture ghost30m; run queued 96 push main "" "" "" "" "$(date -u -v-30M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '30 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"; echo 0 > "$FIX/jobs.96"
ok "a jobless run started 30 minutes ago: hold"             "$(rc)" 1
fixture ghostnostart; run queued 96 push main "" "" "" "" "" -; echo 0 > "$FIX/jobs.96"
ok "a jobless run with no run_started_at: hold"             "$(rc)" 1
fixture ghostbadstart; run queued 96 push main "" "" "" "" "" 2026-01-01; echo 0 > "$FIX/jobs.96"
ok "a jobless run with a malformed run_started_at: hold"    "$(rc)" 1
for st in in_progress waiting pending; do
  fixture "ghost$st"; run "$st" 96 push main; echo 0 > "$FIX/jobs.96"
  ok "a jobless $st run: hold"                             "$(rc)" 1
done
fixture ghostjobsfailhold; run queued 96 push main; echo 0 > "$FIX/jobs.96"; : > "$FIX/jobs.fail"
ok "the jobs lookup failing on a match: hold"               "$(rc)" 1

echo "== a queued or requested run started over 72 hours ago is skipped; every other run still holds =="
skipped() { PATH="$BIN:$PATH" bash "$SH" example-org/example-repo main 2>&1 >/dev/null | grep -c "^merge-queue: skipped run $1 ($2 since $STALE, over 72 hours)$"; }
for st in queued requested; do
  fixture "stale$st"; run "$st" 301 push main "" "" "" "" "$STALE"
  ok "a stale $st main run: clear (exit 0)"                 "$(rc)" 0
  ok "…with no ##mq1 line"                                  "$(mq | grep -c '##mq1')" 0
  ok "…named once on stderr"                                "$(skipped 301 "$st")" 1
done
fixture stale404; run queued 302 push main "" gone.yml "" "" "$STALE"
ok "a stale queued run whose workflow file 404s: clear"     "$(rc)" 0
ok "…and its file is never fetched"                         "$(grep -c 'gone.yml' "$FIX/calls")" 0
fixture cut48; run queued 310 push main "" "" "" "" "$(ago 48)"
ok "a queued run started 48 hours ago: hold"                "$(rc)" 1
fixture cut73; run queued 311 push main "" "" "" "" "$(ago 73)"; echo 0 > "$FIX/jobs.311"
ok "a queued run started 73 hours ago: clear"               "$(rc)" 0
ok "…named on stderr"                                       "$(PATH="$BIN:$PATH" bash "$SH" example-org/example-repo main 2>&1 >/dev/null | grep -c '^merge-queue: skipped run 311 (queued since .*, over 72 hours)$')" 1
ok "…before any /jobs call"                                 "$(jobcalls)" 0
fixture rerun; run queued 303 push main "" "" "" "" "$STALE" "$AGO2H"
ok "a re-run of an old run, started 2 hours ago: hold"      "$(rc)" 1
fixture nostart; run queued 304 push main "" "" "" "" "$STALE" -
ok "a stale run with no run_started_at: hold"               "$(rc)" 1
fixture badstart; run queued 305 push main "" "" "" "" "$STALE" 2026-01-01
ok "a stale run with a malformed run_started_at: hold"      "$(rc)" 1
for st in in_progress waiting pending; do
  fixture "old$st"; run "$st" 306 push main "" "" "" "" "$STALE"
  ok "$st, started over 72 hours ago: hold"               "$(rc)" 1
done
fixture fresh; run queued 307 push main "" "" "" "" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ok "a queued run created under 24 hours ago: hold"          "$(rc)" 1
for st in in_progress queued; do
  fixture "fixed$st"; printf 'name: Deploy\non: push\nconcurrency: deploy-staging\njobs:\n  d:\n    runs-on: x\n' > "$FIX/files/tests.yml"
  run queued 308 push feat-gone "" "" "" "" "$STALE"; run "$st" 309 push feat-live
  ok "a fixed group: $st on another branch holds"          "$(rc)$(grp)" 1deploy-staging
done

echo "== every false clear the QA review found answers hold or unknown =="
fixture case; run in_progress 71 push MAIN
ok "a group that differs only in case holds (exit 1)"       "$(rc)" 1
trig() { # <name> <on: block> -> a fixture whose only workflow has that trigger, a main run in progress
  fixture "$1"; printf 'name: CI\n%s\nconcurrency: ci-${{ github.ref }}\njobs:\n  b:\n    runs-on: x\n' "$2" > "$FIX/files/tests.yml"
  run in_progress 72 push main
}
trig flow 'on: { push: { branches: [main] } }'
ok "a flow-style on: is unknown (exit 2)"                   "$(rc)" 2
trig scalar $'on:\n  push:\n    branches: main'
ok "a scalar branches: is unknown"                          "$(rc)" 2
trig multiline $'on:\n  push:\n    branches: [main,\n      release]'
ok "a multi-line [ list is unknown"                         "$(rc)" 2
trig anchor $'on:\n  push:\n    branches: &b [main]'
ok "an &anchor is unknown"                                  "$(rc)" 2
trig alias $'on:\n  push:\n    branches:\n      - *b'
ok "an *alias is unknown"                                   "$(rc)" 2
ok "…naming the file and the trigger"                       "$(mq | grep -c '^unknown: .github/workflows/tests.yml: its push trigger cannot be read')" 1
trig quoted $'on:\n  push:\n    branches:\n      - \'main\' # prod\n      - "rel" # x'
ok "a quoted branch with a trailing comment is read: hold"  "$(rc)" 1
trig quotedflow $'on:\n  push:\n    branches: [\'main\'] # prod'
ok "…in a flow list too"                                    "$(rc)" 1
fixture nobranch; : > "$FIX/branch.missing"
ok "a branch the host does not have is unknown"             "$(rc)" 2
fixture norepo; rm -f "$FIX/files/tests.yml"
ok "every workflow 404 at the branch is unknown"            "$(rc)" 2
fixture onegone; printf '{"workflows":[{"path":".github/workflows/tests.yml","state":"active"},{"path":".github/workflows/gone.yml","state":"active"}]}\n' > "$FIX/workflows.json"
ok "one workflow absent at the branch is skipped: clear"    "$(rc)" 0
fixture reusable; printf '  call:\n    uses: ./.github/workflows/shared.yml\n' >> "$FIX/files/tests.yml"
ok "a job calling a local workflow that 404s is unknown"    "$(rc)" 2
ok "…naming the call"                                       "$(mq | grep -c '^unknown: .github/workflows/tests.yml: a job calls ./.github/workflows/shared.yml, which is not readable at main')" 1
fixture ownbranch; mkdir -p "$FIX/at.main"; cp "$FIX/files/tests.yml" "$FIX/at.main/"
printf 'name: Feat\non: push\nconcurrency: tests-Tests-refs/heads/main\njobs:\n  b:\n    runs-on: x\n' > "$FIX/files/feat.yml"
run in_progress 73 push feat-only "" feat.yml
ok "a run of a workflow only on its own branch holds"       "$(rc)" 1
rm -f "$FIX/files/feat.yml"
ok "…and is unknown when its file cannot be read"           "$(rc)" 2
fixture requested; run requested 74 push main
ok "a requested main run holds"                             "$(rc)" 1

echo "== a local reusable workflow: its groups are the calling job's, inputs from with: or a default =="
E=./.github/workflows/env.yml; O=./.github/workflows/other.yml; REMOTE=example-org/example-shared/.github/workflows/x.yml@v1
ENVWF=$'name: Env\non:\n  workflow_call:\n    inputs:\n      env:\n        type: string\n        default: dev\nconcurrency:\n  group: deploy-${{ inputs.env }}\njobs:\n  d:\n    runs-on: x\n'
NODEF="$(printf '%s' "$ENVWF" | sed '/default: dev/d')"
NOCON="$(printf '%s' "$ENVWF" | sed -e '/^concurrency:/d' -e '/group:/d')"
group() { printf '%s' "$ENVWF" | sed "s/group: .*/group: $1/"; }
list() { # <file>... -> the active workflows
  local f p=""; for f in "$@"; do p="$p${p:+,}{\"path\":\".github/workflows/$f\",\"state\":\"active\"}"; done
  printf '{"workflows":[%s]}\n' "$p" > "$FIX/workflows.json"
}
job() { printf '  %s:\n    uses: %s\n' "$1" "$2"; [ $# -lt 3 ] || printf '    with:\n      env: %s\n' "$3"; } # <id> <uses> [<env>]
reuse() { # <name> <caller jobs> [<callee>] [<at.sha>] -> tests.yml (Deploy, on push to main) calling env.yml
  [ -n "${4:-}" ] || { fixture "$1"; list tests.yml env.yml; }
  mkdir -p "$FIX/${4:-files}"
  printf 'name: Deploy\non:\n  push:\n    branches: [main]\njobs:\n%s\n' "$2" > "$FIX/${4:-files}/tests.yml"
  printf '%s\n' "${3:-$ENVWF}" > "$FIX/${4:-files}/env.yml"
}
names() { mq | grep -c "^unknown: .*: job $1 gives input env of $E no plain-string literal, and a concurrency group reads it"; }
reuse lit "$(job a $E prod)"
ok "a with: literal resolves: clear, not unknown (exit 0)"  "$(rc)" 0
run in_progress 201 push main
ok "…and a run of that caller holds in the callee's group"  "$(rc)$(grp)" 1deploy-prod
ok "…its callee read at the run's head_sha"                 "$(grep -c '/contents/.github/workflows/env.yml?ref=run201$' "$FIX/calls" | sed 's/[1-9][0-9]*/n/')" n
reuse joblevel "$(job a $E prod)" "$NOCON"$'\n    concurrency: job-${{ inputs.env }}'; run in_progress 216 push main
ok "a callee's job-level group is read the same way"        "$(rc)$(grp)" 1job-prod
reuse otherlit "$(job a $E prod)"; reuse - "$(job a $E staging)" "" at.s1; run in_progress 202 push main "" "" s1
ok "a run whose call passes another literal: clear"         "$(rc)" 0
reuse evin "$(job a $E prod)" "$(group 'deploy-${{ github.event.inputs.target || inputs.env }}')"; run in_progress 217 push main
ok "github.event.inputs in a callee is no with: input"      "$(rc)$(grp)" 1deploy-prod
reuse dflt "$(job a $E)"; run in_progress 203 push main
ok "no with: takes the callee's literal default"            "$(grp)" deploy-dev
reuse upper "$(job a $E prod | sed 's/env:/ENV:/')"; run in_progress 204 push main
ok "an input name matches caselessly"                       "$(grp)" deploy-prod
for v in '${{ needs.x.outputs.env }}' 1.0 01 True '*e' '&e prod' $'|\n        prod' "'it''s'"; do
  reuse nonlit "$(job a $E "$v")"
  ok "unknown naming the input, with: $(printf '%s' "$v" | tr '\n' ' ' | cut -c1-26)" "$(names a)" 1
done
reuse nodef "$(job a $E)" "$NODEF"
ok "no value and no default: unknown naming the input"      "$(names a)" 1
reuse baddef "$(job a $E)" "$(printf '%s' "$ENVWF" | sed 's/default: dev/default: ${{ github.actor }}/')"
ok "a default that is not a literal: unknown"               "$(names a)" 1
reuse typed "$(job a $E prod)" "$(printf '%s' "$ENVWF" | sed 's/type: string/type: number/')"
ok "an input not typed string: unknown"                     "$(names a)" 1
reuse dup "$(job a $E prod; printf '      env: staging\n')"
ok "an input given twice: unknown"                          "$(names a)" 1
reuse flowwith "$(job a $E; printf '    with: { env: prod }\n')"
ok "a flow-style with: is not read past: unknown"           "$(names a)" 1
reuse owngroup "$(job a $E prod)"; printf 'concurrency: own-${{ inputs.env }}\n' >> "$FIX/files/tests.yml"
ok "inputs.* in the caller's own group stays unknown"       "$(mq | grep -c "^unknown: .*group 'own-\${{ inputs.env }}' — bash cannot evaluate it")" 1
fixture standalone; list env.yml; printf '%s' "$ENVWF" | awk '{ print } /^on:$/ { print "  push:" }' > "$FIX/files/env.yml"
ok "…and in a push + workflow_call file read on its own"    "$(mq | grep -c "^unknown: .github/workflows/env.yml: concurrency group 'deploy-\${{ inputs.env }}'")" 1

echo "== every calling job is read, each with its own with: =="
reuse mixed "$(job a $E prod; job b $REMOTE)"
ok "a local callee, then a remote one: unknown naming it"   "$(mq | grep -c "^unknown: .github/workflows/tests.yml: a job calls $REMOTE, whose concurrency bash does not read")" 1
reuse two "$(job a $E prod; job b $O)"; list tests.yml env.yml other.yml
printf 'on: workflow_call\nconcurrency: other-${{ github.ref_name }}\njobs:\n  d:\n    runs-on: x\n' > "$FIX/files/other.yml"
ok "two local callees: both groups are joined"              "$(mq | grep -c '^clear: 2 group(s)')" 1
rm "$FIX/files/other.yml"
ok "…and the second one unreadable: unknown"                "$(mq | grep -c "^unknown: .*a job calls $O, which is not readable at main")" 1
reuse twice "$(job a $E prod; job b $E staging)"
ok "one callee called twice: each with: is its own group"   "$(mq | grep -c '^clear: 2 group(s)')" 1
reuse - "$(job b $E staging)" "" at.s2; run in_progress 206 push main "" "" s2
ok "…and a run in the second call's group holds"            "$(rc)$(grp)" 1deploy-staging
reuse twicebad "$(job a $E prod; job b $E '${{ matrix.env }}')"
ok "…and a non-literal on the second call: unknown"         "$(names b)" 1
reuse reset "$(job a $E prod; job b $E)"
ok "the next calling job starts with no inputs: its default" "$(mq | grep -c '^clear: 2 group(s)')" 1
reuse leak "$(job a $E prod; job b $E)" "$NODEF"
ok "…or unknown, never the previous job's with:"            "$(names b)" 1
reuse leakfile "$(job a $E prod)" "$NODEF"; list tests.yml second.yml env.yml
printf 'name: Second\non: push\njobs:\n%s\n' "$(job b $E)" > "$FIX/files/second.yml"
ok "…nor the previous file's"                               "$(mq | grep -c "^unknown: .github/workflows/second.yml: job b gives input env")" 1

echo "== a with: value no callee group reads never matters; github.workflow is the caller's =="
reuse q1 "$(job a $E '${{ needs.plan.outputs.env }}'; job b $O $'|\n        x'; job c $E '*e')" "$NOCON"
cp "$FIX/files/env.yml" "$FIX/files/other.yml"; list tests.yml env.yml other.yml; printf 'concurrency: deploy-main\n' >> "$FIX/files/tests.yml"
ok "callees with no concurrency, expression with: values: clear" "$(rc)$(mq | grep -c '^clear: 1 group(s)')" 01
run in_progress 208 push main
ok "…and the caller's literal group still holds"            "$(rc)$(grp)" 1deploy-main
reuse unread "$(job a $E '${{ matrix.env }}')" "$(group 'fixed-${{ github.ref_name }}')"; run in_progress 209 push main
ok "a callee group that reads no input ignores with:"       "$(rc)$(grp)" 1fixed-main
reuse wfname "$(job a $E prod)" "$(group '${{ github.workflow }}-${{ inputs.env }}')"; run in_progress 210 push main
ok "github.workflow in the callee is the caller's name"     "$(grp)" Deploy-prod

echo "== anything but a readable local file, one level deep, is unknown =="
for u in "$REMOTE" ./.github/workflows/../env.yml "$E?ref=x" "$E#x" "$E@main" ./.github/workflows/sub/env.yml ./env.yml; do
  reuse nonlocal "$(job a "$u" prod)"; : > "$FIX/calls"
  ok "not local, unknown before any fetch: ${u:0:40}"       "$(mq | grep -c '^unknown: .*a job calls .*, whose concurrency bash does not read')$(grep -c '/contents/' "$FIX/calls")" 12
done
reuse runremote "$(job a $E prod)"; reuse - "$(job a $REMOTE)" "" at.s3; run in_progress 211 push feat-a "" "" s3
ok "a run calling a remote workflow: unknown naming the run" "$(mq | grep -c "^unknown: run 211 (.github/workflows/tests.yml, in_progress): a job calls $REMOTE, whose")" 1
: > "$FIX/calls"; mq >/dev/null
ok "…fetching only the run's own file at its sha"           "$(grep -c 'ref=s3$' "$FIX/calls")" 1
run in_progress 212 push main
ok "…and a hold found after that run still wins (exit 1)"   "$(rc)$(grp)" 1deploy-prod
reuse nested "$(job a $E prod)" "$ENVWF$(job n $O)"
ok "a callee that calls a workflow itself: unknown"         "$(mq | grep -c "^unknown: .github/workflows/tests.yml: a job calls $E, which calls a workflow itself")" 1
reuse runnested "$(job a $E prod)"; reuse - "$(job a $E prod)" "$ENVWF$(job n $O)" at.s4; run in_progress 213 push feat-a "" "" s4
ok "…and on a run: unknown naming the run"                  "$(mq | grep -c '^unknown: run 213 .*which calls a workflow itself')" 1
rm "$FIX/at.s4/env.yml"
ok "a run whose callee 404s at its sha: unknown"            "$(mq | grep -c "^unknown: run 213 .*a job calls $E, which is not readable at s4")" 1
reuse runfail "$(job a $E prod)"; reuse - "$(job a $E prod)" "" at.s6; : > "$FIX/at.s6/env.yml.fail"; run in_progress 217 push feat-a "" "" s6
ok "a run whose callee read fails: unknown naming the run"  "$(mq | grep -c "^unknown: run 217 .*a job calls $E, which is not readable at s6")" 1
run in_progress 218 push main
ok "…and a hold found after it still wins (exit 1)"         "$(rc)$(grp)" 1deploy-prod
reuse pushfail "$(job a $E prod)"; list tests.yml; : > "$FIX/files/env.yml.fail"
ok "a callee read failing at the branch: unknown"           "$(mq | grep -c "^unknown: .github/workflows/tests.yml: a job calls $E, which is not readable at main")" 1
n=0
for j in $'  d: &d\n    runs-on: x\n    concurrency: deploy-main' $'  d:\n    runs-on: x\n  e: *d' \
  '  d: { runs-on: x, concurrency: deploy-main }' $'  d:\n    <<: *base\n    runs-on: x' $'  d:\n    <<: [*base]\n    runs-on: x'; do
  n=$((n + 1)); reuse opaque "$(job a $E)" "$(printf 'on: workflow_call\njobs:\n%s' "$j")"
  ok "a callee job bash cannot see into: unknown ($n of 5)"   "$(mq | grep -c "^unknown: .*a job calls $E, where a job is an anchor, alias or flow mapping")" 1
done

echo "== each file is read once per path and ref =="
reuse once "$(job a $E prod; job b $E staging)"; cp "$FIX/files/tests.yml" "$FIX/files/second.yml"; list tests.yml second.yml env.yml
reuse - "$(job a $E qa; job b $E uat)" "" at.s5; cp "$FIX/at.s5/tests.yml" "$FIX/at.s5/second.yml"
run in_progress 214 push feat-a "" "" s5; run queued 215 push feat-b "" second.yml s5; : > "$FIX/calls"
ok "two callers, two runs at one sha: clear"                "$(rc)" 0
ok "…no contents URL asked twice, the listing's included"   "$(grep '/contents/' "$FIX/calls" | sort | uniq -d | wc -l | tr -d ' ')" 0
ok "…the callee once at the branch, once at the sha"        "$(grep '/contents/.github/workflows/env.yml?ref=' "$FIX/calls" | sed 's/.*ref=//' | tr '\n' ' ')" "main s5 "

echo "== --pr: a mark per PR and head, and D3's bound of 2 unknowns =="
B="$TMP/bundle"; mkdir -p "$B/projects/demo/tasks" "$B/$AB_DIR"; printf '{}\n' > "$B/instance.config.json"
H1=1111111111111111111111111111111111111111; H2=2222222222222222222222222222222222222222
M="$B/$AB_MERGE_HOLDS/example-org_example-repo_7"
fixture bound; run in_progress 61 push main
ok "a hold with --pr is exit 1"                             "$(rc --pr 7 --head "$H1" --instance "$B")" 1
ok "…and writes a hold mark"                                "$(cut -f3 "$M")" hold
ok "…of five fields: a hold carries no reason"              "$(awk -F'\t' '{ print NF }' "$M")" 5
ok "…in a directory that ignores itself"                    "$(cat "$B/$AB_MERGE_HOLDS/.gitignore")" '*'
rm -f "$FIX/runs.in_progress.json"
ok "clear drops the mark"                                   "$(rc --pr 7 --head "$H1" --instance "$B")$([ -e "$M" ] && echo kept || echo gone)" "0gone"
: > "$FIX/runs.fail"
ok "unknown, tick 1: exit 2"                                "$(rc --pr 7 --head "$H1" --instance "$B")" 2
WHY='gh could not list requested runs of example-org/example-repo'
ok "…and the mark's 6th field is the reason"                "$(cut -f3,6 "$M")" "unknown	$WHY"
ok "…after the five fields every reader takes by position"  "$(cut -f1-5 "$M")" "$H1	1	unknown	example-org/example-repo	7"
out="$(mq --pr 7 --head "$H1" --instance "$B")"; c=$?
ok "unknown, tick 2: exit 3, the merge is the human's"      "$c" 3
ok "…printing the owner's merge-row token"                  "$(grep -cxF "merge-row: ##mq2 $WHY" <<<"$out")" 1
ok "…and the human mark keeps the last reason"              "$(cut -f2,3,6 "$M")" "2	human	$WHY"
out="$(mq --pr 7 --head "$H1" --instance "$B")"; c=$?
ok "…and a re-run at that head stays exit 3"                "$c" 3
ok "…with the token again"                                  "$(grep -cxF "merge-row: ##mq2 $WHY" <<<"$out")" 1
ok "…and no increment"                                      "$(cut -f2,3 "$M")" "2	human"
ok "a new head starts the count again"                      "$(rc --pr 7 --head "$H2" --instance "$B")" 2
ok "usage: --pr without a 40-hex head is exit 4"            "$(rc --pr 7 --head abc --instance "$B")" 4

echo "== the reason is one line, free of control characters, at most 200 characters =="
# A branch name is the one reason input this harness can fill with every byte it wants.
fixture dirty; : > "$FIX/branch.missing"
BR="$(printf 'ma\tin\nx\033[31m\001%0300d' 0)"
out="$(PATH="$BIN:$PATH" bash "$SH" example-org/example-repo "$BR" --pr 7 --head "$H2" --instance "$B" 2>&1)"
WANT="$(printf 'branch ma in x[31m%0300d' 0 | cut -c1-200)"
ok "a tab and a newline become a space, ESC and ^A go"      "$(cut -f6 "$M")" "$WANT"
ok "…cut to 200 characters"                                 "$(cut -f6 "$M" | tr -d '\n' | wc -c | tr -d ' ')" 200
ok "…leaving a one-line mark of six fields"                 "$(wc -l < "$M" | tr -d ' ') $(awk -F'\t' '{ print NF }' "$M")" "1 6"
ok "…and the same reason on the line the tick quotes"       "$(grep -cxF "unknown: $WANT" <<<"$out")" 1
ok "…and in the merge-row token"                            "$(grep -cxF "merge-row: ##mq2 $WANT" <<<"$out")" 1

echo "== tick-delta.sh check: a held mark is a DELTA =="
STUB2="$TMP/bin2"; mkdir -p "$STUB2"
cat > "$STUB2/gh" <<'EOS'
#!/usr/bin/env bash
f="."; while [ $# -gt 0 ]; do [ "$1" = --jq ] && f="$2"; shift; done
jq -r "$f" <<'J'
{"data":{"repository":{"pullRequest":{"state":"OPEN","headRefOid":"abc1234","reviewDecision":null,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewThreads":{"totalCount":0,"nodes":[]},"reviews":{"totalCount":0,"nodes":[]},"comments":{"nodes":[]},"commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}}}}}
J
EOS
chmod +x "$STUB2/gh"
printf -- '---\ntype: Task\nstatus: in-review\npr: ["https://github.com/example-org/example-repo/pull/7"]\n---\n' > "$B/projects/demo/tasks/t1.md"
printf -- '---\ntype: Project\nstatus: active\nautonomy: yolo\n---\n' > "$B/projects/demo/project.md"
printf '/%s\n' "$AB_STATE_DIR" > "$B/.gitignore"
git -C "$B" init -q && git -C "$B" add -A && git -C "$B" -c user.name=t -c user.email=t@example.com commit -qm init
TD() { PATH="$STUB2:$PATH" bash "$REPO/plugin/scripts/tick-delta.sh" "$@" --instance "$B" 2>&1; }
TD digest >/dev/null; TD record >/dev/null
printf '%s\t0\thold\texample-org/example-repo\t7\n' "$H2" > "$M"
ok "a hold mark on an in-review PR is a DELTA"              "$(TD check | grep -c '^DELTA: merge-queue.sh holds the delegated merge of example-org/example-repo#7 (hold)')" 1
printf '%s\t1\tunknown\texample-org/example-repo\t7\tgh could not list the workflows of example-org/example-repo\n' "$H2" > "$M"
ok "an unknown mark's DELTA names its reason"               "$(TD check | grep -cxF 'DELTA: merge-queue.sh holds the delegated merge of example-org/example-repo#7 (unknown: gh could not list the workflows of example-org/example-repo) — step 4 re-checks it.')" 1
printf '%s\t3\thuman\texample-org/example-repo\t7\n' "$H2" > "$M"
ok "a mark handed to the human is not: IDLE"                "$(TD check | cut -c1-5)" "IDLE:"
printf '%s\t1\tunknown\texample-org/example-repo\t8\n' "$H2" > "$M"
ok "a mark for a PR on no in-flight task is not"            "$(TD check | grep -c '^DELTA: merge-queue')" 0

echo "== build-awaiting.sh: one warning line on a human merge row =="
: > "$B/$AB_AWAITING"
L='[example-repo#7](https://github.com/example-org/example-repo/pull/7)'
aw() { # <link>[ <merge-row token>] — the token rides --note, as review-next.sh --merge-row prints it
  local t="${1#"$L"}"
  bash "$REPO/plugin/scripts/build-awaiting.sh" --instance "$B" --merge "$B/projects/demo/tasks/t1.md=$L" \
    ${t:+--note "$B/projects/demo/tasks/t1.md=${t# }"} >/dev/null 2>&1; cat "$B/$AB_AWAITING"; }
out="$(aw "$L ##mq1 main tests-Tests-refs/heads/main")"
ok "exit 1: the in-progress warning"                        "$(grep -cxF '  > warning: a tests-Tests-refs/heads/main run is in progress on main; merging now cancels it' <<<"$out")" 1
ok "…under the merge row, which keeps its link"             "$(awk -v l=" · $L" '/^\* 🔀 \*\*merge\*\*/ { r = substr($0, length($0) - length(l) + 1) == l; getline w; print r (w ~ /^  > warning: /) }' <<<"$out")" 11
out="$(aw "$L ##mq2 gh could not list the workflows of example-org/example-repo")"
ok "exit 2: the unknown warning"                            "$(grep -cxF '  > warning: concurrency unknown: gh could not list the workflows of example-org/example-repo' <<<"$out")" 1
out="$(aw "$L ##mq2 group 'a ##mq1 b c' cannot be evaluated")"
ok "the first token decides, whatever the reason quotes"    "$(grep -cxF "  > warning: concurrency unknown: group 'a ##mq1 b c' cannot be evaluated" <<<"$out")" 1
out="$(aw "$L")"
ok "exit 0: no warning line"                                "$(grep -c 'warning:' <<<"$out")" 0
ok "the warning is not counted as a row"                    "$(aw "$L ##mq2 x" | grep -c '^\* ')" 1

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
