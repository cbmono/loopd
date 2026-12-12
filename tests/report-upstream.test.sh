#!/usr/bin/env bash
# report-upstream.test.sh — learn-from-pr-reviews/task-005: review-causes.sh queues loopd-generic clusters,
# build-awaiting.sh renders a `report` row per pending fingerprint, scrub-check.sh refuses each class, and
# report-upstream.sh shows the exact text, posts only with the shown hash, dedupes on learning-fp and keeps a weekly cap.
# A gh stub records every write; a write before the shown hash fails the run.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
command -v jq >/dev/null 2>&1 || { echo "report-upstream.test: jq is required" >&2; exit 2; }
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/report-upstream.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
P="$TMP/plugin"; mkdir -p "$P/.claude-plugin"
cp -R "$REPO/plugin/scripts" "$REPO/plugin/data" "$P/"
jq '.repository = "https://github.com/example-user-007/upstream"' "$REPO/plugin/.claude-plugin/plugin.json" > "$P/.claude-plugin/plugin.json"
S="$P/scripts"; UP="$S/report-upstream.sh"; SCRUB="$S/scrub-check.sh"

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in
  "api user --jq .login") echo example-user-008; exit 0 ;;
  "api -X GET search/issues "*) cat "$STUB_DIR/search.json"; exit 0 ;;
  "api repos/"*"/comments -F body=@"*" --jq .html_url") printf '%s\n' "$*" >> "$STUB_DIR/writes"
    echo "https://github.com/example-user-007/upstream/issues/42#issuecomment-1"; exit 0 ;;
  "api repos/"*"/issues -f title="*" --jq .html_url") printf '%s\n' "$*" >> "$STUB_DIR/writes"
    echo "https://github.com/example-user-007/upstream/issues/7"; exit 0 ;;
esac
echo "gh stub: unexpected call: $*" >&2; exit 9
STUB
chmod +x "$TMP/bin/gh"
export STUB_DIR="$TMP" PATH="$TMP/bin:$PATH"
writes() { cat "$TMP/writes" 2>/dev/null | grep -c .; }
search() { if [ -n "${1:-}" ]; then printf '{"total_count":1,"items":[{"number":%s}]}\n' "$1"; else echo '{"total_count":0,"items":[]}'; fi > "$TMP/search.json"; }
search

B="$TMP/b"; L="$B/.loopd/review-ledger"; mkdir -p "$L" "$B/projects/p"
AW="$(bash "$REPO/plugin/scripts/bundle-paths.sh" AB_AWAITING)"; SC="$(bash "$REPO/plugin/scripts/bundle-paths.sh" AB_SCHEMA)"
mkdir -p "$(dirname "$B/$AW")"; : > "$B/$AW"; printf '# S\n' > "$B/$SC"
conf() { local x="${1:-}"; [ -n "$x" ] || x='{}'; jq -n --argjson x "$x" '{org: "acme", defaultRepo: "acme/widgets", people: {jdoe: "Jane Roe"}} + $x' > "$B/instance.config.json"; }
conf
printf -- '---\ntarget_repo: acme/gizmo\n---\n' > "$B/projects/p/project.md"
r() { printf '{"pr":"https://github.com/acme/app/pull/%s","repo":"acme/app","login":"octo-reviewer[bot]","type":"human","role":"human","hash":"h%s","label":"%s","generic":%s,"cause":"%s"}\n' "$@"; }
M="$(date -u +%Y-%m)"
{ r 1 1 tests true "The new branch has no test for the empty input."
  r 2 2 tests true "A guard is asserted in one direction only."
  r 3 3 tests true "The new branch has no test for the empty input."
  r 1 4 docs true "The usage line names a flag the parser no longer takes."
  r 2 5 docs true "The header states an exit code nothing returns."
  r 3 6 docs true "The usage line names a flag the parser no longer takes."
  r 4 7 correctness false "Counts a retried call twice."; } > "$L/$M.jsonl"
causes() { OUT="$(bash "$S/review-causes.sh" --instance "$B" 2>&1)"; RC=$?; }
pending() { cut -f1 "$L/upstream-pending.txt" 2>/dev/null | tr '\n' ' '; }
render() { bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1; grep -c '^\* 👉 \*\*report\*\*' "$B/$AW"; }

echo "== 1. off queues nothing and renders nothing; ask queues each loopd-generic cluster once =="
conf '{"upstreamLearnings":"off"}'; causes
ok "off: exit 0, no queue file" "$RC|$([ -e "$L/upstream-pending.txt" ] && echo yes || echo no)" "0|no"
conf; causes
ok "ask (absent): exit 0, both loopd-generic clusters queued, the org one not" "$RC|$(cut -f2 "$L/upstream-pending.txt" | sort | tr '\n' ' ')" "0|docs tests "
FPD="$(awk -F'\t' '$2 == "docs" { print $1 }' "$L/upstream-pending.txt")"; FPT="$(awk -F'\t' '$2 == "tests" { print $1 }' "$L/upstream-pending.txt")"
ok "…the queued fingerprints are the ones the clusters table prints" \
  "$(awk -F'\t' '$1 == "loopd-generic" { print $5 }' <<<"$OUT" | sort | tr '\n' ' ')" "$(printf '%s\n%s\n' "$FPD" "$FPT" | sort | tr '\n' ' ')"
causes
ok "a second run adds nothing" "$(grep -c . "$L/upstream-pending.txt")|$(grep -c '^== upstream' <<<"$OUT")" "2|0"
ok "one report row per pending fingerprint" "$(render)" 2
ok "…whose command is /loopd:report-upstream <fingerprint>" "$(grep -c "\`/loopd:report-upstream $FPT\`" "$B/$AW")" 1
ok "…a report row, never an answer row a yolo tick could take" "$(grep -c '\*\*answer\*\*' "$B/$AW")" 0
conf '{"upstreamLearnings":"off"}'
ok "off renders no report row" "$(render)" 0
conf

echo "== 2. scrub-check.sh --text-file --instance: one class per row, then a clean pass =="
sc() { printf '%s\n' "$1" > "$TMP/t"; bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?"; }
for c in 'url|See https://x for it.' 'email|Mail ops at a@corp.example now.' 'token|Uses ghp_abcdefghijklmnop1234 here.' \
  'token|Set password: hunter2 there.' 'ticket|Fixes ABC-123 today.' 'hostname|Calls api.example.com directly.' \
  'path|The helper in lib/util is duplicated.' 'login|As @someone said.' 'code|Wrap it in `quotes` here.' \
  'repo|The widgets build differs.' 'repo|The gizmo build differs.' 'org|The Acme team does it.' 'person|Ask Jane Roe.' \
  'person|Ask jdoe first.' 'person|Ask Jane about it.' 'person|As octo-reviewer said.'; do
  ok "${c%%|*}: ${c#*|}" "$(sc "${c#*|}" | tr '\n' ' ')" "${c%%|*} 1 "
done
printf 'A clean line.\n\nAnother one, e.g. a list:\n- item one\n' > "$TMP/t"
ok "clean multi-line text passes" "$(bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?")" 0
ok "stdin still refuses two lines" "$(printf 'One.\nTwo.' | bash "$SCRUB"; echo "$?")" "multiline
1"
printf 'The widgets team.\n' > "$TMP/t"
cp "$B/instance.config.json" "$TMP/conf.keep"; printf '{"org":"acme",\n' > "$B/instance.config.json"
ok "fails closed: a truncated instance.config.json exits 3 naming it" "$(bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?")" \
  "unreadable: instance.config.json does not parse as a JSON object
3"
cp "$TMP/conf.keep" "$B/instance.config.json"; mkdir -p "$TMP/py"; printf '#!/bin/sh\nexit 127\n' > "$TMP/py/python3"; chmod +x "$TMP/py/python3"
ok "fails closed: python3 exiting 127 exits 3 naming resolve-config.sh" "$(PATH="$TMP/py:$PATH" bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?")" \
  "unreadable: resolve-config.sh exited 127 reading org
3"
cp "$L/$M.jsonl" "$TMP/shard.keep"; echo '{"pr":' >> "$L/$M.jsonl"
ok "fails closed: a ledger shard that does not parse exits 3" "$(bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?")" \
  "unreadable: a review ledger shard does not parse
3"
cp "$TMP/shard.keep" "$L/$M.jsonl"
ok "…and the restored bundle refuses the repo word again" "$(bash "$SCRUB" --text-file "$TMP/t" --instance "$B"; echo "$?")" "repo
1"

echo "== 3. report-upstream.sh: show writes nothing, only the shown hash posts =="
: > "$TMP/writes"
OUT="$(bash "$UP" --instance "$B" "$FPT" 2>&1)"; RC=$?
HASH="$(sed -n 's/^shown: //p' <<<"$OUT")"
ok "show: exit 0, a 64-hex hash, no write" "$RC|${#HASH}|$(writes)" "0|64|0"
ok "…names the target and the login it posts as" "$(head -n1 <<<"$OUT")" \
  "report-upstream: will open an issue on example-user-007/upstream as example-user-008"
ok "…the title, each distinct cause once, and the token" \
  "$(grep -c '^Review learning: tests$' <<<"$OUT")|$(grep -c '^- The new branch has no test for the empty input.$' <<<"$OUT")|$(grep -c "^learning-fp:$FPT$" <<<"$OUT")" "1|1|1"
ok "…no other category's cause" "$(grep -c 'usage line' <<<"$OUT")" 0
ok "…and it searched for the token" "$(grep -c "learning-fp:$FPT" "$TMP/calls")" 1
OUT="$(bash "$UP" --instance "$B" --shown "$(printf '%064d' 0)" "$FPT" 2>/dev/null)"; RC=$?
ok "a stale hash: exit 7, no write" "$RC|$(writes)" "7|0"
OUT="$(bash "$UP" --instance "$B" --shown "$HASH" "$FPT" 2>&1)"; RC=$?
ok "the shown hash: exit 0, one issue opened" "$RC|$(writes)|$OUT" "0|1|report-upstream: opened https://github.com/example-user-007/upstream/issues/7"
ok "…the fingerprint leaves the queue and is recorded" "$(pending)|$(cut -f2,4 "$L/upstream-reported.txt")" "$FPD |$FPT	opened"
OUT="$(bash "$UP" --instance "$B" "$FPT" 2>&1)"; RC=$?
ok "a reported fingerprint is no longer queued: exit 4" "$RC" 4
causes
ok "…and review-causes.sh does not queue it again" "$(pending)" "$FPD "

echo "== 4. the weekly cap: over it nothing posts and the row stays =="
search 42
OUT="$(bash "$UP" --instance "$B" "$FPD" 2>&1)"; RC=$?
ok "cap 1 reached this week: exit 5, no write, still pending" "$RC|$(writes)|$(pending)" "5|1|$FPD "
conf '{"upstreamWeeklyCap":2}'
OUT="$(bash "$UP" --instance "$B" "$FPD" 2>&1)"; RC=$?; HASH="$(sed -n 's/^shown: //p' <<<"$OUT")"
ok "cap 2: an issue carrying the token exists, so it shows a comment, no title" \
  "$RC|$(head -n1 <<<"$OUT")|$(grep -c '^--- title ---' <<<"$OUT")|$(writes)" \
  "0|report-upstream: will comment on example-user-007/upstream#42 as example-user-008|0|1"
OUT="$(bash "$UP" --instance "$B" --shown "$HASH" "$FPD" 2>&1)"; RC=$?
ok "…the shown hash comments on #42" "$RC|$(writes)|$(tail -n1 "$TMP/writes" | cut -d' ' -f2)" "0|2|repos/example-user-007/upstream/issues/42/comments"
ok "…and the queue is empty" "$(pending)|$(cut -f4 "$L/upstream-reported.txt" | tr '\n' ' ')" "|opened commented "

echo "== 5. refusals post nothing =="
printf '%s\tstyle\t2026-01-01\n' abcdef012345 >> "$L/upstream-pending.txt"
r 5 8 style true "The widgets naming differs from the rest." >> "$L/$M.jsonl"
conf '{"upstreamWeeklyCap":9}'
OUT="$(bash "$UP" --instance "$B" abcdef012345 2>&1)"; RC=$?
ok "a cause naming a bundle repo: exit 1, the class named, no write" "$RC|$OUT|$(writes)" \
  "1|report-upstream: the scrub check refused the draft (repo), so nothing is posted|2"
conf '{"upstreamLearnings":"off"}'
ok "off: exit 4" "$(bash "$UP" --instance "$B" abcdef012345 >/dev/null 2>&1; echo $?)" 4
printf '{"upstreamLearnings":' > "$B/instance.config.json"
ok "a truncated config: UNKNOWN exit 2, no write" "$(bash "$UP" --instance "$B" abcdef012345; echo "$?")|$(writes)" \
  "UNKNOWN: instance.config.json does not parse as a JSON object
2|2"
conf
ok "usage: exit 3" "$(bash "$UP" --instance "$B" not-a-fp >/dev/null 2>&1; echo $?)|$(bash "$UP" --instance "$B" >/dev/null 2>&1; echo $?)" "3|3"

echo "== 6. classes, the human verb and the docs =="
ok "the three scripts have their class lines" \
  "$(grep -cE '^(review-causes\.sh writing |scrub-check\.sh read-only$|report-upstream\.sh writing )' "$REPO/plugin/data/script-classes.txt")" 3
ok "report-upstream.sh is a human verb's hook" "$(grep -c "^report-upstream	human	report-upstream.sh$" "$REPO/plugin/data/verbs.tsv")" 1
ok "docs/operations.md documents both keys" \
  "$(grep -c 'upstreamLearnings' "$REPO/docs/operations.md" | awk '{ print ($1 > 0) }')|$(grep -c 'upstreamWeeklyCap' "$REPO/docs/operations.md" | awk '{ print ($1 > 0) }')" "1|1"

echo
echo "report-upstream.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
