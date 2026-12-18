#!/usr/bin/env bash
#
# awaiting-json.test.sh — AWAITING.json, written by plugin/scripts/build-awaiting.sh beside AWAITING.md:
# its rows and `rendered` against plugin/scripts/needs-you-block.sh's block, the all-at-once field against
# ab_all_at_once (reply.sh's read), where it is not written, a failed write that leaves AWAITING.md
# alone, the `### Q<n>` block hash in an answer row's key, and plugin/scripts/awaiting-core.sh: started by
# plugin/scripts/tick-end.sh record, silent with no interpreter, and (with a Python 3.15, a named SKIP
# without one locally and a failure in CI) the schema check, the shadow record and core.render `on`.
# ok() compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
BA="$SC/build-awaiting.sh"
. "$SC/bundle-paths.sh"
. "$SC/counts.sh"
command -v jq >/dev/null 2>&1 || { echo "awaiting-json.test: jq is required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/awaiting-json.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t"
mkdir -p "$TMPDIR" "$TMP/stub"
unset AWAITING_GH_READ

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-70s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
need() { if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1)); else printf '  SKIP  %s\n' "$1"; fi; }

MH=0123456789abcdef0123456789abcdef01234567
printf '#!/bin/sh\necho "$*" >> "%s/gh.calls"\necho "%s OPEN true false false main main 0"\n' "$TMP" "$MH" > "$TMP/stub/gh"
chmod +x "$TMP/stub/gh"
export PATH="$TMP/stub:$PATH"

B="$TMP/b"; J="$B/${AB_AWAITING%.md}.json"; MD="$B/$AB_AWAITING"
mkdir -p "$B/projects/demo/tasks" "$B/$AB_DIR"
printf '{ "org": "demo" }\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "Demo"\nkind: research\nstatus: active\n---\n' > "$B/projects/demo/project.md"
T="$B/projects/demo/tasks"
task() { # <name> <title> <status> [<open_questions>] [<body>]
  printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria: [ "x" ]\nopen_questions: %s\n---\n%s' \
    "$2" "$3" "${4:-[ ]}" "${5:-}" > "$T/$1.md"; }
block() { printf '\n## Question details\n\n### Q1\nRecommendation: %s\nOptions:\n1. blue\n2. red\n' "$1"; }
render() { bash "$BA" --instance "$B" --merge "$T/task-004-d.md=[r#3](https://github.com/o/r/pull/3) · head $MH" \
  --note "$T/task-004-d.md=criteria: 1 ✗" "$@" >/dev/null 2>&1; }
rows() { sed -n '/^## .*Awaiting you/,$p' "$MD"; }
j() { jq -r "$1" "$J" 2>/dev/null; }
idof() { awk -F'\t' -v p="/projects/demo/tasks/$1.md" '$3 == p { print $1 }' "$B/$AB_ROW_IDS/map"; }

task task-001-a Alpha draft; task task-002-b Beta draft; task task-003-c Gamma blocked; task task-004-d Delta in-review
perl -pi -e 's|^status: in-review$|status: in-review\npr: [ "https://github.com/o/r/pull/3" ]|' "$T/task-004-d.md"
task task-005-e Eps draft '[ "Q1: which colour?" ]' "$(block blue)"
task task-006-f Zeta draft '[ "Q1: which size?" ]'
: > "$MD"

echo "== 1. a render writes AWAITING.json beside AWAITING.md: the rows as data, the block as rendered =="
render; rc=$?
ok "the render exits 0 and the file is beside AWAITING.md" "$rc|$([ -f "$J" ] && echo yes)" "0|yes"
bash "$SC/needs-you-block.sh" --instance "$B" > "$TMP/blk" 2>&1
jq -j .rendered "$J" > "$TMP/stored"
ok "rendered is needs-you-block.sh's block, byte for byte" "$(cmp -s "$TMP/blk" "$TMP/stored" && echo same || echo differ)" same
ok "…merge-line.sh's line included, read when the file was written" "$(grep -c "match-head-commit $MH" "$TMP/stored")" 1
ok "one row per page row, each with id, verb and text" \
   "$(j '.rows | length')|$(j '[.rows[] | select((.id | type) == "number" and (.verb | length) > 0 and (.text | length) > 0)] | length')" \
   "$(grep -c '^\* ' "$MD")|$(grep -c '^\* ' "$MD")"
ok "a row's id and task path are the row-id map's" "$(j '.rows[] | select(.verb == "unblock") | "\(.id) \(.task) \(.kind)"')" \
   "$(idof task-003-c) /projects/demo/tasks/task-003-c.md task"
ok "the merge row carries its reply token, PR link, command and note" \
   "$(j '.rows[] | select(.verb == "merge") | [.reply, .link, (.command | test("^`gh pr ")), .note] | join("|")')" \
   "mrg $(idof task-004-d)|https://github.com/o/r/pull/3|true|  > criteria: 1 ✗"
ok "an answer row whose every question carries a recommendation has one; another has none" \
   "$(j '[.rows[] | select(.verb == "answer") | (.recommendation // "none")] | join("|")')" "blue|none"
ok "the link target is rewritten to the file, as the block prints it" "$(j '.rows[0].text' | grep -c "]($B/projects/demo/tasks/")" 1
ok "the all-at-once field is AWAITING.md's line, and ab_all_at_once's (reply.sh's read)" \
   "$(j .all_at_once)|$(j .all_at_once)" "$(sed -n "s/^$AB_ALL_AT_ONCE\`\(.*\)\`$/\1/p" "$MD")|$(ab_all_at_once "$B")"
ok "…with the unblock row and the unrecommended answer left out" "$(j .all_at_once)" \
   "ans $(idof task-005-e); prom $(idof task-001-a) $(idof task-002-b); mrg $(idof task-004-d)"
ok "reply.sh reads the line through ab_all_at_once, never the JSON" \
   "$(grep -c 'ab_all_at_once' "$SC/reply.sh")|$(grep -c 'AWAITING.json\|\.json"' "$SC/reply.sh")" "1|0"

task task-007-g Parked blocked '[ ]' $'\n# Notes\n\n- 2026-12-09T12:00:00Z parked: agent-sessions.sh full exit 2 on abc · https://github.com/o/r/pull/9 draft · checks fail\n'
render
ok "a parked task's unblock row carries the fresh-round recommendation and its /loopd:answer command, no reply (park-session.sh)" \
   "$(j '.rows[] | select(.task | endswith("task-007-g.md")) | "\(.verb)|\(.recommendation)|\(.reply)|\(.command == ("`/loopd:answer " + (.task | ltrimstr("/")) + "`"))"')" \
   "unblock|unblock — fresh round on the kept branch|null|true"
ok "…and stays out of the all-at-once field" "$(j .all_at_once | grep -c "ans .*$(idof task-007-g)")" 0
rm "$T/task-007-g.md"; render

echo "== 2. the all-at-once field is present only when two or more rows qualify =="
mkdir "$TMP/hold"; mv "$T"/task-00[1245]-*.md "$TMP/hold/"; render
ok "no qualifying row (an unblock, an unrecommended answer): no field" "$(j '.rows | length')|$(j 'has("all_at_once")')" "2|false"
mv "$TMP/hold/task-001-a.md" "$T/"; render
ok "one qualifying row: no field" "$(j '[.rows[].verb] | join(" ")')|$(j 'has("all_at_once")')" "unblock answer prom|false"
mv "$TMP/hold/task-002-b.md" "$T/"; render
ok "two: the field" "$(j .all_at_once)" "prom $(idof task-001-a) $(idof task-002-b)"
rm "$T"/*.md; render
ok "no row: rows is empty, rendered is the nothing line" "$(j '.rows | length')|$(j .rendered)" "0|Nothing needs you."
mv "$TMP/hold"/*.md "$T/"; task task-001-a Alpha draft; task task-002-b Beta draft; task task-003-c Gamma blocked
task task-006-f Zeta draft '[ "Q1: which size?" ]'; render

echo "== 3. where it is not written: a preview, an unignored file, a merge row with the gh read off =="
bash "$BA" --instance "$B" --out "$TMP/preview.md" >/dev/null 2>&1; : > "$TMP/preview.md"
bash "$BA" --instance "$B" --out "$TMP/preview.md" >/dev/null 2>&1
ok "an --out preview writes the page and no JSON" "$(grep -c '^\* ' "$TMP/preview.md")|$([ -e "$TMP/preview.json" ] && echo json || echo none)" "5|none"
git -C "$B" init -q; rm -f "$J"
render; ok "a git bundle that does not ignore the file gets none" "$([ -e "$J" ] && echo json || echo none)" none
printf '/%s\n/%s\n' "$AB_AWAITING" "${AB_AWAITING%.md}.json" > "$B/.gitignore"
render; ok "ignored: written" "$([ -e "$J" ] && echo json || echo none)" json
: > "$TMP/gh.calls"
AWAITING_GH_READ=off render
ok "AWAITING_GH_READ=off with a merge row: the JSON is removed and gh is not read" "$([ -e "$J" ] && echo json || echo none)|$(grep -c . "$TMP/gh.calls")" "none|0"
ok "…and AWAITING.md is written all the same" "$(grep -c '^\* ' "$MD")" 6
AWAITING_GH_READ=off bash "$BA" --instance "$B" >/dev/null 2>&1
ok "…a page with no merge row is written with it off" "$([ -e "$J" ] && echo json || echo none)|$(grep -c '\*\*merge\*\*' "$MD")" "json|0"

echo "== 4. a failed JSON write never blocks or changes AWAITING.md =="
render; want="$(rows)"
rm -f "$J"; mkdir "$J"
render; rc=$?
ok "a directory where AWAITING.json goes: the render still exits 0" "$rc" 0
ok "…AWAITING.md carries the same rows" "$([ "$(rows)" = "$want" ] && echo same || echo differ)" same
rmdir "$J"
render; ok "a later render writes it again" "$(j '.rows | length')" 6

echo "== 5. an answer row's key carries its ### Q<n> block's hash =="
old="$(idof task-005-e)"; other="$(idof task-006-f)"; prom="$(idof task-001-a)"
ok "the row carries the hash, and the map keeps four columns" \
   "$(j '.rows[] | select(.task | endswith("task-005-e.md")) | .hash | test("^Q1=[0-9a-f]{64}$")')|$(awk -F'\t' '$1 ~ /^[0-9]+$/ && NF != 4 { n++ } END { print n + 0 }' "$B/$AB_ROW_IDS/map")" "true|0"
render
ok "an unedited block keeps its id over a render" "$(idof task-005-e)" "$old"
task task-005-e Eps draft '[ "Q1: which colour?" ]' "$(block red)"; render
new="$(idof task-005-e)"
ok "an edited block takes a new id" "$([ "$new" != "$old" ] && [ -n "$new" ] && echo new || echo "kept $new")" new
ok "…the typed id for the old block resolves stale, exit 1" "$(cd "$B" && bash "$SC/row-ids.sh" resolve "$old"; echo "rc=$?")" "stale $old
rc=1"
ok "…the new id is live, and no other row moved" "$(cd "$B" && bash "$SC/row-ids.sh" resolve "$new" | cut -f1-2 | tr '\t' ' ')|$(idof task-006-f)|$(idof task-001-a)" "$new answer|$other|$prom"
task task-005-e Eps draft '[ "Q1: which colour, exactly?" ]' "$(block red)"; render
ok "an edited open_questions entry line takes a new id too" "$([ "$(idof task-005-e)" != "$new" ] && echo new || echo kept)" new
new="$(idof task-005-e)"; rm "$B/$AB_ROW_IDS/hashes"; render
ok "a map with no hashes file (an older plugin's) keeps its ids" "$(idof task-005-e)" "$new"
bash "$BA" --instance "$B" --trailer "$T/task-005-e.md=the tick's sentence" >/dev/null 2>&1
ok "a --carry render keeps an unedited row's text" "$(bash "$BA" --instance "$B" --carry >/dev/null 2>&1; grep -c "the tick's sentence" "$MD")" 1
task task-005-e Eps draft '[ "Q1: which colour, exactly?" ]' "$(block green)"
bash "$BA" --instance "$B" --carry >/dev/null 2>&1
ok "…and writes an edited block's row afresh, never old text beside a new id" \
   "$(grep -c "the tick's sentence" "$MD")|$(grep -c 'recommended: green' "$MD")|$([ "$(idof task-005-e)" != "$new" ] && echo new)" "0|1|new"
render

echo "== 6. awaiting-core.sh: started by tick-end.sh record, and silent with no interpreter =="
P="$TMP/plugin"; mkdir -p "$P"
cp -R "$REPO/plugin/scripts" "$REPO/plugin/core" "$REPO/plugin/data" "$REPO/plugin/.claude-plugin" "$REPO/plugin/VERSION" "$P/"
RUN="$P/scripts/awaiting-core.sh"
resolver() { printf '#!/bin/sh\n[ %s -eq 3 ] && echo "install line" >&2\nexit %s\n' "$1" "$1" > "$P/scripts/loopd-python"; chmod +x "$P/scripts/loopd-python"; }
flag() { printf '{ "org": "demo", "core": { "render": "%s" } }\n' "$1" > "$B/instance.config.json"; }
diffdir() { [ -e "$B/$AB_DIR/.core-diff" ] && echo yes || echo no; }
sums() { cksum "$MD" "$J" | cut -d' ' -f1 | tr '\n' ' '; }
cp "$RUN" "$TMP/runner.real"
printf '#!/bin/sh\necho "$1" > "%s/started"\n' "$TMP" > "$RUN"
out="$(bash "$P/scripts/tick-end.sh" record --dry-run --instance "$B" 2>&1)"; sleep 1
ok "a dry run starts no runner" "$([ -e "$TMP/started" ] && echo started || echo none)" none
bash "$P/scripts/tick-end.sh" record --instance "$B" >/dev/null 2>&1
i=0; while [ ! -s "$TMP/started" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
ok "tick-end.sh record starts it on the instance" "$(cat "$TMP/started" 2>/dev/null)" "$(cd "$B" && pwd -P)"
cp "$TMP/runner.real" "$RUN"
before="$(sums)"; bash "$SC/needs-you-block.sh" --instance "$B" > "$TMP/blk5" 2>&1
for m in shadow on; do
  flag "$m"; resolver 3
  bash "$RUN" "$B"; rc=$?
  ok "resolver exit 3, core.render $m: exit 0, nothing recorded, both files untouched" "$rc|$(diffdir)|$(sums)" "0|no|$before"
  bash "$P/scripts/needs-you-block.sh" --instance "$B" > "$TMP/got" 2>&1
  ok "…and needs-you-block.sh prints the bash block" "$(cmp -s "$TMP/got" "$TMP/blk5" && echo same || echo differ)|$(grep -c '^- #' "$TMP/got")" "same|6"
done
flag off; resolver 0
bash "$RUN" "$B"; ok "core.render off: nothing starts" "$?|$(diffdir)" "0|no"
flag shadow; resolver 2
bash "$RUN" "$B"
ok "resolver exit 2: the day's record names it, off a gate path" \
   "$(jq -c -s 'map(select(.k == "resolver")) | .[0] | [.exit, .gate, .script]' "$B/$AB_DIR/.core-diff/"*.jsonl 2>/dev/null)" '[2,false,"scripts/awaiting-core.sh"]'
ok "…and both files are untouched" "$(sums)" "$before"
rm -rf "$B/$AB_DIR/.core-diff"
bash "$RUN"; ok "no instance is a usage error" "$?" 2
bash "$RUN" --stored "$J" > "$TMP/stored"; ok "--stored prints the stored rendering, exit 0 with rows" "$?|$(cmp -s "$TMP/stored" "$TMP/blk5" && echo same)" "0|same"

echo "== 7. the real core: the schema check, the shadow record, core.render on =="
if ! py="$("$SC/loopd-python" --no-write 2>/dev/null)"; then
  need "section 7: no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)"
else
  cp "$SC/loopd-python" "$P/scripts/loopd-python"
  rec() { jq -c -s "$1" "$B/$AB_DIR/.core-diff/"*.jsonl 2>/dev/null; }
  flag shadow; before="$(sums)"
  bash "$RUN" "$B"
  ok "shadow: the core's rendering of the rows agrees with the stored one" "$(rec 'map(select(.k == "run" and .verb == "render")) | last | [.runs, .div]')" "[1,0]"
  ok "…and neither file moved" "$(sums)" "$before"
  cp "$J" "$TMP/good.json"
  jq 'del(.rows[1].text)' "$TMP/good.json" > "$J"; before="$(sums)"
  bash "$RUN" "$B"; rc=$?
  ok "an invalid row (no text): exit 0, named in the record with the core's exit 3" \
     "$rc|$(rec 'map(select(.k == "div")) | last | [.core.rc, (.core.out | test("rows\\[1\\] has no text")), .bash.rc]')" "0|[3,true,0]"
  ok "…AWAITING.md and the JSON are left as they were" "$(sums)" "$before"
  jq '.rows[0].task = 7 | .rows[0].extra = true' "$TMP/good.json" > "$J"
  bash "$RUN" "$B"
  ok "an optional field of the wrong type is not a divergence" "$(rec 'map(select(.k == "run")) | last | [.runs, .div]')" "[3,1]"
  cp "$TMP/good.json" "$J"; flag on
  bash "$RUN" "$B"
  ok "on: the core's rendering replaces rendered, marked renderer core, the same bytes here" \
     "$(j .renderer)|$(jq -j .rendered "$J" | cmp -s - "$TMP/blk5" && echo same)|$(j '.rows | length')" "core|same|6"
  jq '.rendered = "ℹ️ **Needs you:**\n- #1 SENTINEL\n"' "$J" > "$TMP/s.json" && cp "$TMP/s.json" "$J"
  ok "on: needs-you-block.sh prints the stored rendering" "$(bash "$SC/needs-you-block.sh" --instance "$B" 2>&1 | sed -n 2p)" "- #1 SENTINEL"
  jq 'del(.rows[1].verb)' "$TMP/good.json" > "$J"; before="$(sums)"
  bash "$RUN" "$B"
  ok "on, an invalid document: the JSON keeps renderer bash and the bash block prints" \
     "$(sums)|$(j .renderer)|$(bash "$SC/needs-you-block.sh" --instance "$B" 2>&1 | cmp -s - "$TMP/blk5" && echo same)" "$before|bash|same"
fi

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
