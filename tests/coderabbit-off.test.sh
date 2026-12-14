#!/usr/bin/env bash
#
# coderabbit-off.test.sh — CodeRabbit turned off per bundle (`coderabbitUntil`, on its date and
# past it) and per repo (a `reviewers` entry's `"coderabbit": false`): resolve-reviewer.sh answers
# qa ahead of a fresh detection cache, review-next.sh never answers request-review and names no
# CodeRabbit wait in its answer, merge row or --clear, a CodeRabbit review at the head still clears
# and counts, a PR CodeRabbit reviewed or is processing keeps its answer, a malformed date is
# ignored and warned, no core is exit 2 and warned, and the CLI prose is gated by the key.
# No Python 3.15: the core rows SKIP by name locally and fail in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-next.sh"
RESOLVE="$REPO/plugin/scripts/resolve-reviewer.sh"
ROUNDS="$REPO/plugin/scripts/review-rounds.sh"
WELCOME="$REPO/plugin/scripts/welcome.sh"
command -v jq >/dev/null 2>&1 || { echo "coderabbit-off.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/coderabbit-off.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-72s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-72s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
need() { # <what is missing> — a named skip locally, a failure in CI
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
  else printf '  SKIP  %s\n' "$1"; fi
}
if ! "$REPO/plugin/scripts/loopd-python" --no-write >/dev/null 2>&1; then
  need "every row: no Python 3.15 or newer, and only plugin/core reads the CodeRabbit keys"
  echo; echo "coderabbit-off.test: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit
fi

REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
export RESOLVE_REVIEWER_TODAY=2027-01-15
H="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
X="1111111111111111111111111111111111111111"
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
case "${1:-} ${2:-}" in
  "pr comment"|"pr review"|"issue comment") printf '%s\n' "$*" >> "$FIX/posts"; exit 0 ;;
esac
if [ "${1:-}" = api ] && [ "${2:-}" != graphql ]; then
  for a in "$@"; do case "$a" in -X|--method|-f|-F|--field|--raw-field|--input) printf '%s\n' "$*" >> "$FIX/posts"; exit 0 ;; esac; done
fi
filter=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
case "${1:-} ${2:-}" in
  "pr view") src="$FIX/pr_json" ;;
  "api graphql") case "$*" in *coderabbit.yaml*) src="$FIX/detect_json" ;;
                   *) printf '%s' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}' \
                        | "$REAL_JQ" -c --slurpfile p "$FIX/pr_json" '.data.repository.pullRequest.headRefOid //= $p[0].headRefOid'; exit 0 ;; esac ;;
  *) case "${2:-}" in
       repos/acme/widgets) echo '{"default_branch":"main"}' | "$REAL_JQ" -r "$filter"; exit 0 ;;
       */pulls/*/commits*) src="$FIX/commits_json" ;;
       */pulls/*/reviews*) src="$FIX/reviews_json" ;;
       */issues/*/comments*) src="$FIX/comments_json" ;;
       *) echo "stub: unhandled gh $*" >&2; exit 99 ;;
     esac ;;
esac
if [ -n "$filter" ]; then "$REAL_JQ" -r "$filter" "$src"; else cat "$src"; fi
STUB
for cli in coderabbit cr; do printf '#!/bin/sh\necho "%s $*" >> "$FIX/cli"\n' "$cli" > "$TMP/bin/$cli"; done
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"

"$REAL_JQ" -n --arg h "$H" '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h, headRefName:"feat/x",
  headRepository:{name:"widgets"}, headRepositoryOwner:{login:"acme"}, baseRefName:"main",
  isCrossRepository:false, author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", commits:[]}' > "$FIX/pr_json"
"$REAL_JQ" -n '{data:{repository:{yaml:{__typename:"Blob"}, yml:null, pullRequests:{nodes:[]}}}}' > "$FIX/detect_json"
state() { # <none|stale|head|processing> — what CodeRabbit has left on PR 42
  printf '[{"sha":"%s"}]\n' "$H" > "$FIX/commits_json"; printf '[]\n' > "$FIX/reviews_json"; printf '[]\n' > "$FIX/comments_json"
  case "$1" in
    head|stale)
      [ "$1" = head ] && c="$H" || { c="$X"; printf '[{"sha":"%s"},{"sha":"%s"}]\n' "$X" "$H" > "$FIX/commits_json"; }
      "$REAL_JQ" -n --arg c "$c" '[{user:{login:"coderabbitai[bot]"}, state:"COMMENTED", commit_id:$c,
        body:"**Actionable comments posted: 1**\n\nQuote it."}]' > "$FIX/reviews_json" ;;
    processing)
      "$REAL_JQ" -n '[{id:1, user:{login:"coderabbitai[bot]"}, created_at:"2027-01-14T10:00:00Z",
        body:"Currently processing new changes in this PR. This may take a few minutes, please wait..."}]' > "$FIX/comments_json" ;;
  esac
}
count() { [ -f "$1" ] && grep -c -- "${2:-.}" "$1" || echo 0; }
B="$TMP/bundle"
setup() { # <config json> — a fresh bundle whose 24 h detection cache already says coderabbit
  rm -rf "$B" "$FIX/posts" "$FIX/cli"; mkdir -p "$B/.loopd/.reviewer-cache"; printf '%s\n' "$1" > "$B/instance.config.json"
  printf '%s coderabbit\n' "$(date +%s)" > "$B/.loopd/.reviewer-cache/acme@widgets"
}
tick() { # <config json> [flag...] — one review-next.sh run; sets ans, rc, err, posts, cli
  setup "$1"; shift
  ans="$(CLAUDE_PROJECT_DIR="$B" "$SCRIPT" 42 --repo acme/widgets "$@" 2>"$TMP/err")"; rc=$?
  err="$(cat "$TMP/err")"; posts="$(count "$FIX/posts")"; cli="$(count "$FIX/cli")"
}
names_cr() { printf '%s\n%s\n' "$ans" "$err" | grep -ci 'coderabbit' | tr -d ' '; }
resolved() { local r c; r="$(bash "$RESOLVE" --instance "$B" "$@" 2>/dev/null)"; c=$?; printf '%s rc=%s' "$(printf '%s' "$r" | tr '\t' ' ')" "$c"; }

ON_DATE='{"coderabbitUntil": "2027-01-15"}'
PAST='{"coderabbitUntil": "2026-06-30"}'
PER_REPO='{"reviewers": {"acme/widgets": {"coderabbit": false}}}'

echo "== on: neither key, or a date still ahead, answers as today =="
state none
for cfg in '{}' '{"coderabbitUntil": "2027-01-16"}'; do
  setup "$cfg"
  ok "$cfg resolves to coderabbit" "$(resolved acme/widgets)" "coderabbit coderabbitai @coderabbitai review rc=0"
  tick "$cfg"; ok "…review-next.sh holds for CodeRabbit (no artifact)" "$ans rc=$rc" "hold rc=0"
done
state stale
tick '{"coderabbitRounds": 2}'; ok "on, a review below the head, round 1 of 2 -> request-review" "$ans rc=$rc" "request-review rc=0"

for v in ON_DATE PAST PER_REPO; do
  cfg="${!v}"
  echo "== off ($v): $cfg =="
  setup "$cfg"
  ok "resolves to qa ahead of a fresh coderabbit cache entry" "$(resolved acme/widgets)" "qa qa-reviewer - rc=0"
  ok "…--coderabbit says off" "$(resolved --coderabbit acme/widgets | cut -d' ' -f1)" off
  state none; tick "$cfg"
  ok "no CodeRabbit artifact -> dispatch-qa" "$ans rc=$rc" "dispatch-qa rc=0"
  ok "…naming no CodeRabbit wait, posting 0, running the CLI 0 times" "$(names_cr)/$posts/$cli" 0/0/0
  tick "$cfg" --merge-row "projects/p/tasks/task-001.md"
  ok "…--merge-row: no merge row, and no CodeRabbit in it" "$rc/$(names_cr)" 1/0
  tick "$cfg" --clear
  ok "…--clear (the merge gate): holds on the QA round, not CodeRabbit" "$rc/$(names_cr)" 1/0
  state stale; tick "$(printf '%s' "$cfg" | "$REAL_JQ" -c '. + {coderabbitRounds: 2}')"
  ok "a review below the head, round 1 of 2 -> dispatch-qa, never request-review" "$ans rc=$rc" "dispatch-qa rc=0"
  ok "…saying it is not asked, posting 0, running the CLI 0 times" \
    "$(grep -c 'CodeRabbit is off, so its next round is not asked' "$TMP/err")/$posts/$cli" 1/0/0
done

echo "== per repo: another repo keeps CodeRabbit; the bundle date is the scaffold's (no repo) =="
setup "$PER_REPO"
ok "acme/other still resolves to coderabbit" "$(bash "$RESOLVE" --instance "$B" acme/other 2>/dev/null | cut -f1)" coderabbit
ok "…and --coderabbit with no repo is on" "$(resolved --coderabbit)" "on - rc=0"
setup "$PAST"; ok "a past coderabbitUntil: --coderabbit with no repo is off" "$(resolved --coderabbit)" "off coderabbitUntil 2026-06-30 rc=0"
setup '{"coderabbitUntil": "2026-06-30", "reviewers": {"acme/widgets": {"coderabbit": true}}}'
ok "an entry's coderabbit true keeps it on past the date" "$(resolved acme/widgets)" "coderabbit coderabbitai @coderabbitai review rc=0"
setup '{"reviewers": {"acme/widgets": {"login": "example-user-007", "trigger": "@example-user-007 review", "coderabbit": false}}}'
ok "an off entry with a login keeps its configured reviewer" "$(resolved acme/widgets)" "configured example-user-007 @example-user-007 review rc=0"

echo "== off stops asking and waiting, never accepting (Q3) =="
for v in ON_DATE PER_REPO; do
  cfg="${!v}"
  state head; tick "$cfg"
  ok "$v: a CodeRabbit review at the head -> merge-path" "$ans rc=$rc" "merge-path rc=0"
  setup "$cfg"; ok "…and review-rounds.sh counts it" "$("$ROUNDS" 42 --for coderabbit --repo acme/widgets --instance "$B" 2>/dev/null)" 1
  state stale; tick '{}'; today="$ans"; tick "$cfg"
  ok "$v: past the last round (1 of 1) keeps its answer" "$ans rc=$rc" "$today rc=0"
  ok "…which is the last-round path" "$today" merge-path
  state processing; tick '{}'; today="$ans"; tick "$cfg"
  ok "$v: CodeRabbit already processing keeps its answer" "$ans rc=$rc" "$today rc=0"
  ok "…which is a hold" "$today" hold
done
QA_PAST='{"coderabbitUntil": "2026-06-30", "reviewers": {"acme/widgets": "qa"}}'
setup "$QA_PAST"
ok "an explicit \"qa\" entry past the date: --coderabbit is still off (no CLI)" "$(resolved --coderabbit acme/widgets | cut -d' ' -f1)" off
for st in head processing; do
  state "$st"; tick '{"reviewers": {"acme/widgets": "qa"}}'; today="$ans"; tick "$QA_PAST"
  ok "an explicit \"qa\" entry past the date keeps its QA gate ($st)" "$ans rc=$rc" "$today rc=0"
  ok "…which is dispatch-qa" "$today" dispatch-qa
done
ok "review-next.sh --decide refuses cr=off with rk=coderabbit" \
  "$("$SCRIPT" --decide rc=3 crr=1 qar=1 crd=0 qad=0 rk=coderabbit cr=off 2>/dev/null) rc=$?" "hold rc=2"

echo "== a malformed date is ignored and warned; no core is exit 2 and warned (Q1, Q5) =="
state none
for bad in '"soon"' '"2027-02-30"' '20270101'; do
  cfg="{\"coderabbitUntil\": $bad}"; setup "$cfg"
  ok "coderabbitUntil $bad: CodeRabbit stays on" "$(resolved acme/widgets)" "coderabbit coderabbitai @coderabbitai review rc=0"
  ok "…/loopd:welcome check warns" \
    "$(bash "$WELCOME" check --instance "$B" --style plain 2>/dev/null | grep -c '^⚠ coderabbitUntil is not a YYYY-MM-DD date')" 1
done
setup "$ON_DATE"
ok "RESOLVE_REVIEWER_TODAY is the clock: the day before is on" \
  "$(RESOLVE_REVIEWER_TODAY=2027-01-14 bash "$RESOLVE" --instance "$B" --coderabbit 2>/dev/null | cut -f1)" on
for cfg in "$ON_DATE" "$PER_REPO"; do
  setup "$cfg"
  ok "no Python 3.15: resolve-reviewer.sh exits 2" "$(LOOPD_PYTHON=/nonexistent bash "$RESOLVE" --instance "$B" acme/widgets >/dev/null 2>&1; echo $?)" 2
  ok "…--configured too" "$(LOOPD_PYTHON=/nonexistent bash "$RESOLVE" --instance "$B" --configured acme/widgets >/dev/null 2>&1; echo $?)" 2
  ok "…and /loopd:welcome check warns" \
    "$(LOOPD_PYTHON=/nonexistent bash "$WELCOME" check --instance "$B" --style plain 2>/dev/null | grep -c '^⚠ CodeRabbit on or off is unresolved')" 1
done
setup '{}'
ok "no Python 3.15 and neither key: the bash answers alone" \
  "$(LOOPD_PYTHON=/nonexistent bash "$RESOLVE" --instance "$B" acme/widgets 2>/dev/null | cut -f1)" coderabbit
ok "…and --coderabbit is on" "$(LOOPD_PYTHON=/nonexistent bash "$RESOLVE" --instance "$B" --coderabbit 2>/dev/null | tr '\t' ' ')" "on -"

echo "== the CodeRabbit CLI sites are gated by the key (Q2) =="
QA_MD="$REPO/plugin/agents/qa-reviewer.md"; NP_MD="$REPO/plugin/skills/new-project/SKILL.md"
step3d="$(awk '/^   - \*\*d\. Genuinely no integration\*\*/{f=1} f&&/^4\. /{exit} f' "$QA_MD")"
ok "qa-reviewer.md step 3d runs the CLI only when --coderabbit <org>/<repo> prints on" \
  "$(printf '%s' "$step3d" | grep -c 'resolve-reviewer.sh --coderabbit <org>/<repo>` prints `on`')" 1
ok "…and off means no CLI run" "$(printf '%s' "$step3d" | grep -c 'means no CLI run')" 1
ok "the scaffold review tries the CLI only when the bundle's --coderabbit prints on" \
  "$(grep -c 'resolve-reviewer.sh --coderabbit` (no repo' "$NP_MD")" 1
ok "…off counts as none configured" "$(grep -c '`off` counts as$' "$NP_MD")/$(grep -c '^      \*\*none configured\*\*; exit 2' "$NP_MD")" 1/1
ok "…and the skill may run the resolver" \
  "$(grep -m1 '^allowed-tools:' "$NP_MD" | grep -cF 'Bash(${CLAUDE_PLUGIN_ROOT}/scripts/resolve-reviewer.sh:*)')" 1

echo
echo "coderabbit-off.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
