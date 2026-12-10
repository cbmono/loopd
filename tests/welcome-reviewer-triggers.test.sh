#!/usr/bin/env bash
#
# welcome-reviewer-triggers.test.sh — /loopd:welcome check warns once per reviewer whose trigger this
# bundle cannot run (a slack: trigger with no credential, an entry resolve-reviewer.sh exits 2 or 3 on)
# and, with --fetch only, where CodeRabbit is off but the default branch still requires a CodeRabbit check
# (classic protection, rulesets or .github/required-checks.txt); it never prints the credential, exits 0,
# and with no `reviewers` key adds no line and no gh call. gh is a PATH stub.
# No Python 3.15: the core rows SKIP by name locally and fail in CI. Exit 0 = all pass.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
WELCOME="$REPO/plugin/scripts/welcome.sh"
command -v jq >/dev/null 2>&1 || { echo "welcome-reviewer-triggers.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/welcome-reviewer-triggers.XXXXXX")" || exit 2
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
unset LOOPD_SLACK_TOKEN

export FIX="$TMP/fix"; mkdir -p "$FIX" "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *branchProtectionRule*) printf '%s\n' "$*" >> "$FIX/calls"
    [ -f "$FIX/fail" ] && { echo "HTTP 403" >&2; exit 1; }
    printf '{"data":{"repository":{"defaultBranchRef":{"name":"%s","branchProtectionRule":{"requiredStatusCheckContexts":%s}}}}}\n' \
      "$(cat "$FIX/branch" 2>/dev/null || echo main)" "$(cat "$FIX/contexts")"; exit 0 ;;
  "api repos/"*"/rules/branches/"*) printf '%s\n' "$*" >> "$FIX/calls"
    [ -f "$FIX/rulesfail" ] && { echo "HTTP 500" >&2; exit 1; }
    cat "$FIX/rules" 2>/dev/null || printf '[]\n'; exit 0 ;;
  *"/contents/.github/required-checks.txt"*) printf '%s\n' "$*" >> "$FIX/calls"
    [ -f "$FIX/declfail" ] && { printf '{"message":"Forbidden"}\n'; echo "gh: Forbidden (HTTP 403)" >&2; exit 1; }
    [ -f "$FIX/declared" ] && { cat "$FIX/declared"; exit 0; }
    printf '{"message":"Not Found"}\n'; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
exit 1
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

B="$TMP/bundle"; mkdir -p "$B"
check() { bash "$WELCOME" check --instance "$B" --style plain "$@" 2>/dev/null; }
cfg() { printf '%s\n' "$1" > "$B/instance.config.json"; rm -f "$FIX/calls"; }

cfg '{"org": "acme"}'
out="$(check)"; rc=$?
ok "no reviewers key: exit 0" "$rc" 0
ok "…no reviewer or branch-protection line" "$(printf '%s\n' "$out" | grep -Ec '^⚠ reviewers? |CodeRabbit is off for|branch protection')" 0
ok "…and no gh call" "$(cat "$FIX/calls" 2>/dev/null | wc -l | tr -d ' ')" 0

cfg '{"reviewers": {"acme/widgets": {"login": "example-user-008"}}}'
out="$(check)"; rc=$?
ok "an entry resolve-reviewer.sh exits 2 on: 1 warning naming the repo" \
  "$(printf '%s\n' "$out" | grep -c '^⚠ reviewers entry for acme/widgets is unresolved')" 1
ok "…exit 0, repairs nothing" "$rc:$(jq -c . "$B/instance.config.json")" '0:{"reviewers":{"acme/widgets":{"login":"example-user-008"}}}'

cfg '{"reviewers": {"acme/widgets": {"login": "example-user-008", "trigger": "@example-user-008 review"}}}'
ok "a runnable @login entry: no reviewer warning" "$(check | grep -c '^⚠ .*reviewer')" 0

if ! "$REPO/plugin/scripts/loopd-python" --no-write >/dev/null 2>&1; then
  need "the slack and CodeRabbit-off rows: no Python 3.15 or newer, and only plugin/core reads them"
  echo; echo "welcome-reviewer-triggers.test: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit
fi

SL='{"login": "example-user-007", "trigger": "slack:#pr-reviews"}'
U='{"login": "example-user-008", "trigger": "@example-user-008 review"}'
cfg "{\"reviewers\": {\"acme/widgets\": [$SL, $U]}}"
out="$(check)"; rc=$?
ok "slack: trigger, no credential: 1 warning" "$(printf '%s\n' "$out" | grep -c '^⚠ reviewer .* cannot be asked here')" 1
ok "…naming the repo and the channel" \
  "$(printf '%s\n' "$out" | grep -c '^⚠ reviewer example-user-007 on acme/widgets cannot be asked here: slack:#pr-reviews')" 1
ok "…exit 0" "$rc" 0
printf '{"slackToken": "xoxb-fixture-not-a-token"}\n' > "$B/instance.config.local.json"
out="$(check)"
ok "with the credential: 0 warnings" "$(printf '%s\n' "$out" | grep -c '^⚠ reviewer .* cannot be asked here')" 0
ok "…and the credential is never printed" "$(printf '%s\n' "$out" | grep -c 'xoxb-fixture')" 0
rm -f "$B/instance.config.local.json"
ok "LOOPD_SLACK_TOKEN counts as the credential" \
  "$(LOOPD_SLACK_TOKEN=xoxb-fixture-env check | grep -c -e '^⚠ reviewer .* cannot be asked here' -e 'xoxb-fixture')" 0
ok "no plugin/core: 1 warning naming the repo" \
  "$(LOOPD_PYTHON="$TMP/none" bash "$WELCOME" check --instance "$B" --style plain 2>/dev/null | grep -c '^⚠ reviewers of acme/widgets cannot be asked here')" 1

cfg "{\"reviewers\": {\"acme/widgets\": {\"coderabbit\": false, \"reviewers\": [$U]}}}"
printf '["build", "CodeRabbit"]\n' > "$FIX/contexts"
ok "CodeRabbit off, no --fetch: no warning and no gh call" \
  "$(check | grep -c '^⚠ CodeRabbit is off for'):$(cat "$FIX/calls" 2>/dev/null | wc -l | tr -d ' ')" 0:0
ok "…nor on the SessionStart banner path" \
  "$(check --only-problems --banner | grep -c 'CodeRabbit'):$(cat "$FIX/calls" 2>/dev/null | wc -l | tr -d ' ')" 0:0
ok "CodeRabbit off, protection requires its check: 1 warning" \
  "$(check --fetch | grep -c "^⚠ CodeRabbit is off for acme/widgets, but its default branch still requires the check 'CodeRabbit' (from its branch protection rule)")" 1
ok "…graphql variables passed as strings (-f)" "$(grep -c -- '-f o=acme -f n=widgets' "$FIX/calls")" 1
printf '["build"]\n' > "$FIX/contexts"
ok "…not required: 0 warnings" "$(check --fetch | grep -c '^⚠ CodeRabbit is off for')" 0
printf '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"CodeRabbit"}]}}]\n' > "$FIX/rules"
ok "…required by a ruleset: 1 warning naming its source" \
  "$(check --fetch | grep -c "^⚠ CodeRabbit is off for acme/widgets, but its default branch still requires the check 'CodeRabbit' (from a ruleset)")" 1
printf '["CodeRabbit"]\n' > "$FIX/contexts"
ok "…required by both: still 1 warning" "$(check --fetch | grep -c '^⚠ CodeRabbit is off for')" 1
rm -f "$FIX/rules"; printf '["build"]\n' > "$FIX/contexts"
printf '# merge gate\nbuild\n  CodeRabbit  \n' > "$FIX/declared"
ok "…declared but the platform requires checks: the file is not read" \
  "$(check --fetch | grep -c '^⚠ CodeRabbit is off for'):$(grep -c 'required-checks.txt' "$FIX/calls")" 0:0
printf '[]\n' > "$FIX/contexts"
ok "…declared in .github/required-checks.txt, platform empty: 1 warning naming its source" \
  "$(check --fetch | grep -c "^⚠ CodeRabbit is off for acme/widgets, but its default branch still requires the check 'CodeRabbit' (from .github/required-checks.txt)")" 1
ok "…the ref is a parameter, not part of the path" "$(grep -c -- '-X GET .*contents/.github/required-checks.txt -f ref=main$' "$FIX/calls")" 1
printf 'CodeRabbit\033[31m\r%0200d\n' 0 > "$FIX/declared"
out="$(check --fetch)"
ok "…control bytes stripped and the name cut to 120 characters" \
  "$(printf '%s\n' "$out" | grep -c "$(printf '\033')"):$(printf '%s\n' "$out" | grep -c "check 'CodeRabbit\[31m0\{106\}' (from")" 0:1
rm -f "$FIX/declared"
out="$(check --fetch)"
ok "…no declared file (404): neither a warning nor a note" \
  "$(printf '%s\n' "$out" | grep -c -e '^⚠ CodeRabbit is off for' -e 'could not be read')" 0
touch "$FIX/declfail"
ok "…declared file unreadable (403): a partial-read note" "$(check --fetch | grep -c 'part of its required checks could not be read')" 1
rm -f "$FIX/declfail"
printf '["build"]\n' > "$FIX/contexts"
printf '["CodeRabbit"]\n' > "$FIX/contexts"; touch "$FIX/rulesfail"
out="$(check --fetch)"
ok "…rulesets unreadable: classic contexts still warn, plus a note" \
  "$(printf '%s\n' "$out" | grep -c '^⚠ CodeRabbit is off for'):$(printf '%s\n' "$out" | grep -c 'part of its required checks could not be read')" 1:1
rm -f "$FIX/rulesfail"
printf '../../user\n' > "$FIX/branch"; rm -f "$FIX/calls"
out="$(check --fetch)"
ok "…a default branch name outside the gh-safe set: 1 warning, no path built from it" \
  "$(printf '%s\n' "$out" | grep -c 'default branch name is not one welcome passes to gh'):$(grep -c 'rules/branches' "$FIX/calls")" 1:0
rm -f "$FIX/branch"
touch "$FIX/fail"
out="$(check --fetch)"
ok "…protection unreadable: a note, no warning" \
  "$(printf '%s\n' "$out" | grep -c '^⚠ CodeRabbit is off for'):$(printf '%s\n' "$out" | grep -c 'is unknown (gh could not read it)')" 0:1
rm -f "$FIX/fail"
cfg "{\"reviewers\": {\"acme/..\": {\"coderabbit\": false, \"reviewers\": [$U]}}}"
out="$(check --fetch)"
ok "a reviewers key that is not <owner>/<repo>: 1 warning and no gh call" \
  "$(printf '%s\n' "$out" | grep -c 'reviewers key that is not <owner>/<repo>'):$(cat "$FIX/calls" 2>/dev/null | wc -l | tr -d ' ')" 1:0
cfg "{\"reviewers\": {\"acme/widgets\": [$U]}}"
printf '["CodeRabbit"]\n' > "$FIX/contexts"
ok "CodeRabbit on: protection never read" "$(check --fetch >/dev/null; cat "$FIX/calls" 2>/dev/null | wc -l | tr -d ' ')" 0

echo
echo "welcome-reviewer-triggers.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
