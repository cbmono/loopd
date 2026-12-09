#!/usr/bin/env bash
#
# resolve-reviewer.test.sh — resolve-reviewer.sh: the tracked `reviewers` entry wins, else
# CodeRabbit only on repo evidence, else qa; unknown is exit 2, never qa. Exit 0 = all pass.
# Every config a case resolves is also asked `--configured` and compared, on stdout and exit
# code, with `plugin/core shadow reviewer` (no Python 3.15: UNKNOWN, a SKIP locally, a failure in CI).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/resolve-reviewer.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/resolve-reviewer.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
command -v jq >/dev/null 2>&1 || { echo "resolve-reviewer.test: jq is required" >&2; exit 2; }
pass=0; fail=0
ok() {
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

export GHFIX="$TMP/ghfix"
mkdir -p "$GHFIX" "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GHFIX/calls"
[ -f "$GHFIX/fail" ] && { echo "HTTP 502" >&2; exit 1; }
cat "$GHFIX/out"
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

I="$TMP/i"
CACHE="$I/.loopd/.reviewer-cache/acme@widget"
TAB="$(printf '\t')"
QA="qa${TAB}qa-reviewer${TAB}-"
CR="coderabbit${TAB}coderabbitai${TAB}@coderabbitai review"
reset() { rm -rf "$I" "$GHFIX"/*; mkdir -p "$I"; local c="${1:-}"; [ -n "$c" ] || c='{}'; printf '%s\n' "$c" > "$I/instance.config.json"; }
py="$("$REPO/plugin/scripts/loopd-python" --no-write 2>/dev/null)" || py=""
LOG="$TMP/log"; mkdir -p "$LOG"
shadowed() { # <repo> — the config in $I through --configured and through the core, into $LOG
  local rc
  [ -n "$py" ] || return 0
  bash "$SH" --instance "$I" --configured "$1" > "$TMP/bash.out" 2>/dev/null; rc=$?
  "$py" -I -X "pycache_prefix=$TMP/pyc" "$REPO/plugin/core" shadow --instance "$I" --script fixtures/resolve-reviewer \
    --log-dir "$LOG" --bash-out "$TMP/bash.out" --bash-rc "$rc" reviewer --configured "$1" </dev/null
  echo "$rc" >> "$TMP/shadowed"
}
res() { local o rc; o="$(bash "$SH" --instance "$I" "${1-acme/widget}" 2>"$TMP/err")"; rc=$?; printf '%s rc=%s' "$o" "$rc"; shadowed "${1-acme/widget}"; }
calls() { [ -f "$GHFIX/calls" ] && wc -l < "$GHFIX/calls" | tr -d ' ' || echo 0; }
days_ago() { jq -nr --argjson d "$1" 'now - $d * 86400 | floor | todate'; }
gql() { # <yaml?> <pr json array>
  jq -n --argjson y "$1" --argjson prs "$2" \
    '{data: {repository: {yaml: (if $y then {__typename: "Blob"} else null end), yml: null, pullRequests: {nodes: $prs}}}}' \
    > "$GHFIX/out"
}
pr() { # <state> <mergedAt|null> <comment login> [<check name>]
  jq -n --arg s "$1" --argjson m "$2" --arg c "$3" --arg k "${4:-}" '{state: $s, mergedAt: $m,
    comments: {nodes: [{author: {login: $c}}]}, reviews: {nodes: []},
    commits: {nodes: [{commit: {statusCheckRollup: (if $k == "" then null else {contexts: {nodes: [{name: $k}]}} end)}}]}}'
}

echo "== the four named cases =="
reset '{"reviewers": {"acme/widget": {"login": "example-user-007", "trigger": "@example-user-007 review"}}}'
ok "a configured reviewer wins, no gh read" "$(res) calls=$(calls)" \
   "configured${TAB}example-user-007${TAB}@example-user-007 review rc=0 calls=0"
reset; gql false "[$(pr OPEN null example-user-008)]"
ok "none configured, no evidence => qa" "$(res)" "$QA rc=0"
reset; gql false "[$(pr OPEN null coderabbitai)]"
ok "CodeRabbit comment on an open PR => coderabbit" "$(res)" "$CR rc=0"
reset; chmod 000 "$I/instance.config.json"
if [ -r "$I/instance.config.json" ]; then ok "unreadable config (skipped: running as root)" skip skip
else ok "unreadable config => exit 2, nothing on stdout" "$(res)" " rc=2"; fi
chmod 644 "$I/instance.config.json"

echo "== contract (D8) =="
reset '{"reviewers": {"acme/widget": "qa"}}'
ok "explicit \"qa\" entry => qa, no gh read" "$(res) calls=$(calls)" "$QA rc=0 calls=0"
reset '{"reviewers": {"Acme/Widget": {"login": "Example-User-007[bot]", "trigger": "@example-user-007 review"}}}'
ok "[bot] dropped, login and repo key matched case-insensitively" "$(res acme/widget)" \
   "configured${TAB}example-user-007${TAB}@example-user-007 review rc=0"
reset '{"reviewers": {"acme/widget": {"login": "example-user-007", "trigger": "@x review"}}}'
ok "output has exactly three tab-separated fields" \
   "$(bash "$SH" --instance "$I" acme/widget | awk -F'\t' '{print NF}')" 3
rm -rf "$TMP/cwd"; mkdir -p "$TMP/cwd"
ok "--instance names the bundle (cwd has no config)" \
   "$(cd "$TMP/cwd" && bash "$SH" --instance "$I" acme/widget >/dev/null 2>&1; echo $?) $(cd "$TMP/cwd" && bash "$SH" acme/widget >/dev/null 2>&1; echo $?)" "0 2"
for bad in '"coderabbit"' '{"login": "example-user-007"}' '{"trigger": "@x review"}' \
           '{"login": "a b", "trigger": "@x review"}' '{"login": "x", "trigger": "a\tb"}' \
           '{"login": "x", "trigger": ""}' '{"login": "x", "trigger": "x review"}' '42'; do
  reset "{\"reviewers\": {\"acme/widget\": $bad}}"
  ok "malformed entry $bad => exit 2" "$(res)" " rc=2"
done
reset '{"reviewers": ["acme/widget"]}'
ok "reviewers not an object => exit 2" "$(res)" " rc=2"
reset '{"reviewers": false}'; gql false '[]'
ok "reviewers false => exit 2, no detection" "$(res) calls=$(calls)" " rc=2 calls=0"
reset; : > "$I/instance.config.json"; gql false '[]'
ok "an empty config => exit 2, no detection" "$(res) calls=$(calls)" " rc=2 calls=0"
reset '{"reviewers": {"acme/widget": "qa"}} {"reviewers": {"acme/widget": "qa"}}'
ok "two JSON objects in the config => exit 2" "$(res)" " rc=2"
reset '{"reviewers": {"acme/widget": {"login": "example-user-007\n", "trigger": "@x review"}}}'
ok "a login ending in a newline => exit 2" "$(res)" " rc=2"
reset '{"reviewers": {"acme/widget": {"login": "x", "trigger": "@x review\n"}}}'
ok "a trigger ending in a newline => exit 2" "$(res)" " rc=2"
reset '{"reviewers": {"acme/widget": "qa", "ACME/widget": "qa"}}'
ok "two entries for one repo => exit 2" "$(res)" " rc=2"
reset '{"reviewers": {"acme/widget": null}}'; gql false '[]'
ok "a null entry is absence => detection" "$(res)" "$QA rc=0"
reset; gql false '[]'
printf '%s\n' '{"reviewers": {"acme/widget": {"login": "example-user-007", "trigger": "@x review"}}}' \
  > "$I/instance.config.local.json"
ok "an instance.config.local.json entry is ignored" "$(res)" "$QA rc=0"
reset
ok "usage: no repo => exit 4" "$(res '')" " rc=4"
ok "usage: not <org>/<repo> => exit 4" "$(res 'acme/widget/x')" " rc=4"

echo "== detection evidence (D2, D9) =="
reset; gql true '[]'
ok "yaml-only, zero PRs => coderabbit" "$(res)" "$CR rc=0"
reset; gql false '[]'
ok "zero PRs, no yaml => qa" "$(res)" "$QA rc=0"
reset; gql false "[$(pr MERGED "\"$(days_ago 3)\"" coderabbitai)]"
ok "CodeRabbit on a PR merged 3 days ago => coderabbit" "$(res)" "$CR rc=0"
reset; gql false "[$(pr MERGED "\"$(days_ago 90)\"" coderabbitai)]"
ok "stale evidence: only a PR merged 90 days ago => qa" "$(res)" "$QA rc=0"
reset; gql false "[$(pr OPEN null example-user-008 CodeRabbit)]"
ok "a CodeRabbit check on an open PR => coderabbit" "$(res)" "$CR rc=0"
reset; gql false "[$(pr OPEN null example-user-008 not-coderabbit)]"
ok "a check merely containing the word is no evidence => qa" "$(res)" "$QA rc=0"
reset; gql false "[$(pr OPEN null 'coderabbitai[bot]')]"
ok "coderabbitai[bot] login normalised => coderabbit" "$(res)" "$CR rc=0"
reset; printf '{"errors":[{"message":"Could not resolve to a Repository"}],"data":{"repository":null}}\n' > "$GHFIX/out"
ok "a payload with no repository => exit 2" "$(res)" " rc=2"
reset; : > "$GHFIX/fail"
ok "a failed read with no cache => exit 2, never qa" "$(res)" " rc=2"
ok "…stderr says unknown" "$(grep -c 'unknown' "$TMP/err" | tr -d ' ')" 1

echo "== detection cache (D4, D9, D13) =="
reset; gql true '[]'; res >/dev/null
ok "a read writes the cache under .loopd/.reviewer-cache" "$(cut -d' ' -f2 "$CACHE")" coderabbit
ok "…in a self-ignoring directory" "$(cat "$I/.loopd/.reviewer-cache/.gitignore")" '*'
ok "…leaving no temp file behind" "$(find "$I/.loopd/.reviewer-cache" -name '.acme@widget.*' | wc -l | tr -d ' ')" 0
: > "$GHFIX/fail"; rm -f "$GHFIX/calls"
ok "cache fresh: answered from it, no gh read" "$(res) calls=$(calls)" "$CR rc=0 calls=0"
printf '%s none\n' "$(( $(date +%s) - 90000 ))" > "$CACHE"
ok "cache stale with a failed read => exit 2" "$(res)" " rc=2"
rm -f "$GHFIX/fail"; gql false '[]'
ok "cache stale with a good read => re-detected" "$(res) $(cut -d' ' -f2 "$CACHE")" "$QA rc=0 none"
printf 'garbage\n' > "$CACHE"; : > "$GHFIX/fail"
ok "an unparseable cache is no cache" "$(res)" " rc=2"
printf '%s coderabbit\n' "$(date +%s)" > "$I/.loopd/.reviewer-cache/acme@widget_x"
ok "a cache key is injective: acme/widget_x's file is not acme/widget's" "$(res acme/widget)" " rc=2"
rm -f "$GHFIX/fail"; gql true '[]'
printf '1 none\n' > "$TMP/linked"; ln -f "$TMP/linked" "$CACHE"
res >/dev/null
ok "the write is an atomic rename: a hard link to the old file is untouched" \
   "$(cat "$TMP/linked") / $(cut -d' ' -f2 "$CACHE")" "1 none / coderabbit"
ok "detection asks for the repo by owner and name" \
   "$(tail -n 1 "$GHFIX/calls" | grep -c 'owner=acme.*name=widget')" 1

echo "== --configured: the entry alone, never the network =="
reset '{"reviewers": {"acme/widget": {"login": "example-user-007", "trigger": "@example-user-007 review"}}}'
cres() { local o rc; o="$(bash "$SH" --configured "$@" 2>/dev/null)"; rc=$?; printf '%s rc=%s' "$o" "$rc"; }
ok "an entry prints it" "$(cres --instance "$I" acme/widget)" "configured${TAB}example-user-007${TAB}@example-user-007 review rc=0"
ok "no entry is exit 1, no gh read" "$(cres --instance "$I" acme/other) calls=$(calls)" " rc=1 calls=0"
ok "no --instance: \$CLAUDE_PROJECT_DIR's bundle" "$(CLAUDE_PROJECT_DIR="$I" cres acme/widget | cut -f1)" configured
git init -q "$TMP/r" && git -C "$TMP/r" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m i
git -C "$TMP/r" worktree add -q "$TMP/w" -b x >/dev/null 2>&1
printf '%s\n' "$I" > "$TMP/r/.git/loopd-bundle"
ok "…or a marked worktree's bundle" "$(cd "$TMP/w" && CLAUDE_PROJECT_DIR= cres acme/widget | cut -f1)" configured
ok "no bundle found -> exit 2" "$(cd "$TMP" && CLAUDE_PROJECT_DIR= cres acme/widget)" " rc=2"

echo "== the cases above, bash --configured against plugin/core shadow reviewer =="
if [ -z "$py" ]; then
  echo "        divergences: UNKNOWN (no Python 3.15 or newer: plugin/scripts/loopd-python exit 3)"
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  no Python 3.15 or newer — required in CI\n'; fail=$((fail+1))
  else printf '  SKIP  no Python 3.15 or newer\n'; fi
else
  rec="$(cat "$LOG"/*.jsonl)"
  echo "        divergences: $(jq -s 'last | .div' <<<"$rec") over $(jq -s 'last | .runs' <<<"$rec") calls"
  jq -c 'select(.k == "div") | {key, bash, core}' <<<"$rec" | sed 's/^/        /'
  ok "every resolved case ran in shadow" "$(jq -s 'last | .runs' <<<"$rec")" "$(grep -c . "$TMP/shadowed")"
  ok "…with exit codes 0, 1, 2 and 4 among them" "$(LC_ALL=C sort -u "$TMP/shadowed" | tr '\n' ' ')" "0 1 2 4 "
  ok "zero divergences" "$(jq -s 'last | .div' <<<"$rec")" 0
  mkdir -p "$TMP/plog"; printf 'qa\tqa-reviewer\t-\n' > "$TMP/bash.out"
  "$py" -I -X "pycache_prefix=$TMP/pyc" "$REPO/plugin/core" shadow --instance "$I" --script planted \
    --log-dir "$TMP/plog" --bash-out "$TMP/bash.out" --bash-rc 0 reviewer --configured acme/widget </dev/null
  ok "a planted difference is counted by the same comparison" "$(cat "$TMP/plog"/*.jsonl 2>/dev/null | jq -s 'last | .div')" 1
fi

echo
echo "resolve-reviewer.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
